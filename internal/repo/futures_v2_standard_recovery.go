package repo

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"regexp"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	StandardV2RecoveryRole = "bitdx_futures_v2_recovery_caller"
	standardV2RecoveryProc = "bitdx_v2_authority.read_ordinary_recovery_snapshot_v1(text,bigint,text,text,bigint,bytea,bigint,text)"
)

var recoveryID = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$`)
var recoveryClientID = regexp.MustCompile(`^[A-Za-z0-9._:-]{1,64}$`)

// RecoveryManifest is signed by the independently approved checkpoint
// authority, not by the caller or this reader. JSON uses the declared order.
type RecoveryManifest struct {
	Version               int       `json:"version"`
	Symbol                string    `json:"symbol"`
	ReleaseRef            string    `json:"releaseRef"`
	ReleaseEpoch          int64     `json:"releaseEpoch"`
	Writer                string    `json:"writer"`
	Generation            int64     `json:"generation"`
	CheckpointRef         string    `json:"checkpointRef"`
	Sequence              int64     `json:"sequence"`
	ApprovalRef           string    `json:"approvalRef"`
	Product               string    `json:"product"`
	Currency              string    `json:"currency"`
	IssuedAt              time.Time `json:"issuedAt"`
	ExpiresAt             time.Time `json:"expiresAt"`
	SnapshotSHA256        string    `json:"snapshotSHA256"`
	V1Drained             bool      `json:"v1Drained"`
	V1Orders              int64     `json:"v1Orders"`
	V1Positions           int64     `json:"v1Positions"`
	V1OrderLocks          int64     `json:"v1OrderLocks"`
	V1CashLocks           int64     `json:"v1CashLocks"`
	V1UnreconciledEffects int64     `json:"v1UnreconciledEffects"`
}

type StandardV2RecoveryRequest struct {
	Symbol          string `json:"symbol"`
	CheckpointRef   string `json:"checkpointRef"`
	MinimumSequence int64  `json:"minimumSequence"`
}

// Byte fields are base64 in JSON to preserve the exact independently signed
// bytes. Public/private UI endpoints must never proxy this recovery envelope.
type StandardV2RecoveryReply struct {
	Sequence  int64  `json:"sequence"`
	Snapshot  []byte `json:"snapshot"`
	Manifest  []byte `json:"manifest"`
	Signature []byte `json:"signature"`
}

type ownedRecoveryOrder struct {
	ID, Account, ClientID, Side                              string
	PriceRaw, QtyRaw, FilledRaw, HeldRaw, CreatedNS, Version int64
	Leverage                                                 int64
}
type ownedRecoveryPosition struct {
	ID, Account, Side                               string
	QtyRaw, EntryPriceRaw, RiskRaw, FeeRaw, Version int64
}
type ownedRecoveryEffect struct{ ID, Kind, Digest string }
type ownedRecoveryEvent struct{ EffectID, TradeID, CandidateDigest string }
type canonicalRecoveryView struct {
	Symbol, ReleaseRef string
	ReleaseEpoch       int64
	Orders             []ownedRecoveryOrder
	Positions          []ownedRecoveryPosition
	Effects            []ownedRecoveryEffect
	Outbox             []ownedRecoveryEvent
	CustodyReconciled  bool
	UnresolvedEffects  int64
}

type StandardV2RecoveryReader struct {
	pool     *pgxpool.Pool
	scope    StandardV2WriteScope
	symbols  map[string]bool
	verifier ed25519.PublicKey
}

func NewStandardV2RecoveryReader(ctx context.Context, dsn string, scope StandardV2WriteScope, verifier ed25519.PublicKey) (*StandardV2RecoveryReader, error) {
	names, err := ParseOrdinaryClearingAdminScope(scope.SymbolsCSV)
	if err != nil || scope.Epoch < 1 || !recoveryID.MatchString(scope.ReleaseRef) ||
		len(verifier) != ed25519.PublicKeySize || bytes.Equal(verifier, make([]byte, ed25519.PublicKeySize)) {
		return nil, ErrStandardV2WriteInvalid
	}
	c, err := pgxpool.ParseConfig(dsn)
	if err != nil {
		return nil, ErrStandardV2WriteInvalid
	}
	link, secure := c.ConnConfig, c.ConnConfig.TLSConfig
	if link.User != StandardV2RecoveryRole || secure == nil || secure.InsecureSkipVerify || secure.ServerName == "" ||
		len(link.Fallbacks) != 0 || strings.HasPrefix(link.Host, "/") || strings.HasPrefix(link.Database, "bitdx_wallet_v2_") ||
		strings.HasPrefix(link.Database, "bitdx_isolated_lab_") {
		return nil, ErrStandardV2WriteInvalid
	}
	c.MinConns, c.MaxConns, link.ConnectTimeout = 0, 2, 2*time.Second
	p, err := pgxpool.NewWithConfig(ctx, c)
	if err != nil {
		return nil, ErrStandardV2WriteUnavailable
	}
	s := &StandardV2RecoveryReader{pool: p, scope: scope, symbols: make(map[string]bool, len(names)), verifier: append(ed25519.PublicKey(nil), verifier...)}
	for _, n := range names {
		s.symbols[n] = true
	}
	return s, nil
}
func (s *StandardV2RecoveryReader) Close() { s.pool.Close() }

func (s *StandardV2RecoveryReader) begin(ctx context.Context) (pgx.Tx, error) {
	return beginStandardV2PrivateRole(ctx, s.pool, StandardV2RecoveryRole, standardV2RecoveryProc, pgx.ReadOnly)
}

func beginStandardV2PrivateRole(ctx context.Context, pool *pgxpool.Pool, role, procedure string, mode pgx.TxAccessMode) (pgx.Tx, error) {
	tx, err := pool.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable, AccessMode: mode})
	if err != nil {
		return nil, ErrStandardV2WriteUnavailable
	}
	var ok bool
	err = tx.QueryRow(ctx, `SELECT
	   current_user::text=$1 AND session_user::text=$1
	   AND NOT (r.rolsuper OR r.rolcreaterole OR r.rolcreatedb OR r.rolreplication OR r.rolbypassrls)
	   AND owner.rolname=$2 AND NOT owner.rolcanlogin AND p.proowner=n.nspowner AND n.nspname=$3
	   AND p.prosecdef AND p.prokind='f' AND NOT pg_has_role(r.oid,p.proowner,'MEMBER')
	   AND EXISTS(SELECT 1 FROM unnest(p.proconfig) cfg WHERE replace(cfg,' ','')='search_path=pg_catalog,bitdx_v2_authority,pg_temp')
	   AND has_function_privilege(r.oid,p.oid,'EXECUTE')
	   AND NOT EXISTS(SELECT FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE a.grantee=0 AND a.privilege_type='EXECUTE')
	   AND NOT has_database_privilege(r.oid,(SELECT oid FROM pg_database WHERE datname=current_database()),'TEMP')
	   AND NOT EXISTS(SELECT FROM pg_namespace sn WHERE sn.nspname NOT LIKE 'pg_%' AND sn.nspname<>'information_schema'
	       AND has_schema_privilege(r.oid,sn.oid,'CREATE'))
	   AND NOT EXISTS(SELECT FROM pg_proc extra WHERE extra.pronamespace=n.oid AND extra.oid<>p.oid
	       AND has_function_privilege(r.oid,extra.oid,'EXECUTE'))
	   AND NOT EXISTS(SELECT FROM pg_class c JOIN pg_namespace sn ON sn.oid=c.relnamespace
	       WHERE sn.nspname NOT LIKE 'pg_%' AND sn.nspname<>'information_schema' AND c.relkind IN('r','p','v','m','f')
	      AND (has_any_column_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE') OR has_table_privilege(r.oid,c.oid,'DELETE,TRUNCATE,TRIGGER')))
	 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace JOIN pg_roles owner ON owner.oid=p.proowner
	 JOIN pg_roles r ON r.rolname=current_user WHERE p.oid=to_regprocedure($4)`,
		role, ordinaryStandardAuthority, standardWriteSchema, procedure).Scan(&ok)
	if err != nil || !ok {
		_ = tx.Rollback(ctx)
		return nil, ErrStandardV2WriteUnavailable
	}
	return tx, nil
}

// Check validates only the read-only role and installed procedure, not a live
// writer, checkpoint, custody, or authorization to restore a trading book.
func (s *StandardV2RecoveryReader) Check(ctx context.Context) error {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	tx, err := s.begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx)
	if tx.Commit(ctx) != nil {
		return ErrStandardV2WriteUnavailable
	}
	return nil
}

func (s *StandardV2RecoveryReader) Read(ctx context.Context, id StandardV2WriteIdentity, r StandardV2RecoveryRequest) (StandardV2RecoveryReply, error) {
	var out StandardV2RecoveryReply
	if s == nil || !s.symbols[r.Symbol] || r.Symbol != id.Symbol || id.ReleaseRef != s.scope.ReleaseRef ||
		id.ReleaseEpoch != s.scope.Epoch || id.Generation < 1 || id.OrderMode != "LIMIT_GTC" ||
		!standardV2WriterID.MatchString(id.WriterID) || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) ||
		r.MinimumSequence < 1 || !recoveryID.MatchString(r.CheckpointRef) {
		return out, ErrStandardV2WriteInvalid
	}
	ctx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	tx, err := s.begin(ctx)
	if err != nil {
		return out, err
	}
	defer tx.Rollback(ctx)
	h := sha256.Sum256([]byte(id.LeaseToken))
	var raw string
	var observed, lease time.Time
	err = tx.QueryRow(ctx, `SELECT snapshot,manifest,signature,sequence_no,observed_at,lease_until
	 FROM bitdx_v2_authority.read_ordinary_recovery_snapshot_v1($1,$2,$3,$4,$5,$6,$7,$8)`,
		id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.Generation, h[:], r.MinimumSequence, r.CheckpointRef).
		Scan(&raw, &out.Manifest, &out.Signature, &out.Sequence, &observed, &lease)
	if err != nil {
		var p *pgconn.PgError
		if errors.As(err, &p) && p.Code == "P8701" {
			return StandardV2RecoveryReply{}, ErrStandardV2WriteConflict
		}
		return StandardV2RecoveryReply{}, ErrStandardV2WriteUnavailable
	}
	out.Snapshot = []byte(raw)
	if !verifyOrdinaryRecovery(s.verifier, id, r, out, observed, lease) || tx.Commit(ctx) != nil {
		return StandardV2RecoveryReply{}, ErrStandardV2WriteConflict
	}
	return out, nil
}

func decodeCanonicalRecovery(raw []byte, out any) bool {
	d := json.NewDecoder(bytes.NewReader(raw))
	d.DisallowUnknownFields()
	return d.Decode(out) == nil && d.Decode(new(any)) == io.EOF
}

func recoveryHex(s string) bool {
	b, e := hex.DecodeString(s)
	return e == nil && len(b) == sha256.Size && strings.ToLower(s) == s && !bytes.Equal(b, make([]byte, sha256.Size))
}

func verifyOrdinaryRecovery(verifier ed25519.PublicKey, id StandardV2WriteIdentity, r StandardV2RecoveryRequest,
	out StandardV2RecoveryReply, observed, lease time.Time) bool {
	var m RecoveryManifest
	if len(out.Manifest) == 0 || len(out.Manifest) > 8192 || len(out.Signature) != ed25519.SignatureSize ||
		len(out.Snapshot) == 0 || len(out.Snapshot) > 1<<20 || out.Sequence < r.MinimumSequence || !lease.After(observed) ||
		!ed25519.Verify(verifier, out.Manifest, out.Signature) || !decodeCanonicalRecovery(out.Manifest, &m) {
		return false
	}
	canonical, _ := json.Marshal(m)
	digest := sha256.Sum256(out.Snapshot)
	if !bytes.Equal(canonical, out.Manifest) || m.Version != 1 || m.Symbol != id.Symbol || m.ReleaseRef != id.ReleaseRef ||
		m.ReleaseEpoch != id.ReleaseEpoch || m.Writer != id.WriterID || m.Generation != id.Generation || m.CheckpointRef != r.CheckpointRef ||
		m.Sequence != out.Sequence || !recoveryID.MatchString(m.ApprovalRef) || m.Product != "LIMIT_GTC" || m.Currency != "BI2XUSD" ||
		m.IssuedAt.IsZero() || m.IssuedAt.After(observed) || !m.ExpiresAt.After(observed) || m.ExpiresAt.Sub(m.IssuedAt) > 15*time.Minute ||
		!m.V1Drained || m.V1Orders != 0 || m.V1Positions != 0 || m.V1OrderLocks != 0 || m.V1CashLocks != 0 || m.V1UnreconciledEffects != 0 ||
		m.SnapshotSHA256 != hex.EncodeToString(digest[:]) {
		return false
	}
	var snap canonicalRecoveryView
	if !decodeCanonicalRecovery(out.Snapshot, &snap) || snap.Symbol != m.Symbol || snap.ReleaseRef != m.ReleaseRef ||
		snap.ReleaseEpoch != m.ReleaseEpoch || !snap.CustodyReconciled || snap.UnresolvedEffects != 0 ||
		snap.Orders == nil || snap.Positions == nil || snap.Effects == nil || snap.Outbox == nil ||
		len(snap.Orders) > 512 || len(snap.Positions) > 1024 || len(snap.Effects) > 2048 || len(snap.Outbox) > 2048 {
		return false
	}
	var bid, ask, lastNS int64
	var priorOrder string
	ids := make(map[string]bool, len(snap.Orders)+len(snap.Positions))
	for _, o := range snap.Orders {
		raw, _ := json.Marshal([4]string{m.Symbol, m.ReleaseRef, o.Account, o.ClientID})
		want := sha256.Sum256(raw)
		if o.ID != "v2-"+hex.EncodeToString(want[:]) || ids[o.ID] || !recoveryID.MatchString(o.Account) ||
			!recoveryClientID.MatchString(o.ClientID) || o.QtyRaw <= 0 || o.FilledRaw < 0 || o.FilledRaw >= o.QtyRaw ||
			o.HeldRaw <= 0 || o.Version < 1 || o.CreatedNS <= 0 || o.CreatedNS < lastNS || (o.CreatedNS == lastNS && o.ID <= priorOrder) ||
			o.PriceRaw <= 0 || o.Leverage < 1 || o.Leverage > 100 {
			return false
		}
		ids[o.ID] = true
		lastNS, priorOrder = o.CreatedNS, o.ID
		if o.Side == "LONG" {
			bid = max(bid, o.PriceRaw)
		} else if o.Side == "SHORT" {
			if ask == 0 || o.PriceRaw < ask {
				ask = o.PriceRaw
			}
		} else {
			return false
		}
	}
	if ask > 0 && bid >= ask {
		return false
	}
	for _, p := range snap.Positions {
		if ids[p.ID] || !recoveryID.MatchString(p.ID) || !recoveryID.MatchString(p.Account) || (p.Side != "LONG" && p.Side != "SHORT") ||
			p.QtyRaw <= 0 || p.EntryPriceRaw <= 0 || p.RiskRaw <= 0 || p.FeeRaw < 0 || p.Version < 1 {
			return false
		}
		ids[p.ID] = true
	}
	kinds := make(map[string]string, len(snap.Effects))
	wantEvents := 0
	for _, e := range snap.Effects {
		if !recoveryID.MatchString(e.ID) || !recoveryHex(e.Digest) || kinds[e.ID] != "" {
			return false
		}
		switch e.Kind {
		case "reserve", "cancel":
		case "opening", "closing":
			wantEvents++
		default:
			return false
		}
		kinds[e.ID] = e.Kind
	}
	if len(snap.Outbox) != wantEvents {
		return false
	}
	trades := make(map[string]bool, len(snap.Outbox))
	for _, e := range snap.Outbox {
		k := kinds[e.EffectID]
		if (k != "opening" && k != "closing") || !recoveryID.MatchString(e.TradeID) || trades[e.TradeID] || !recoveryHex(e.CandidateDigest) {
			return false
		}
		delete(kinds, e.EffectID)
		trades[e.TradeID] = true
	}
	return true
}
