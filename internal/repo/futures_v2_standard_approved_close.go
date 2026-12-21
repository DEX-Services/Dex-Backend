package repo

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"regexp"
	"strings"
	"time"

	wallet "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

const (
	StandardV2ClosePrepareRole = "bitdx_futures_v2_close_preparer"
	StandardV2CloseExecuteRole = "bitdx_futures_v2_close_executor"
	StandardV2CloseConfirmRole = "bitdx_futures_v2_close_confirmer"
	pairedCloseDomain          = "BITDX_FUTURES_V2_PAIRED_CLOSE_APPROVAL_V1\n"
)

var approvedCloseEffect = regexp.MustCompile("^close-[a-f0-9]{64}$")

type closeScope struct {
	Symbol, Release, Writer, Checkpoint string
	Epoch                               int64
	DrainOnly                           bool
}
type closeLeg struct {
	LotID, Account, OrderID string
	Version, LimitRaw       int64
}
type closePair struct {
	Scope       closeScope
	Long, Short closeLeg
	QtyRaw      int64
	LongMaker   bool
}
type closeApproval struct {
	Version                          int
	Pair                             closePair
	ReleaseEpoch                     int64
	ApprovalRef, FeePolicyRef        string
	LongConsentRef, ShortConsentRef  string
	OrderType, MarginMode, TIF       string
	Voluntary, FullLot, ReduceOnly   bool
	MakerClosingFee, TakerClosingFee int64
	NotBefore, Expires               int64
}
type closeCandidate struct {
	Pair                  closePair
	TradeID, ExecutedAt   string
	PriceRaw, QuantityRaw int64
}

type StandardV2ClosePrepareRequest struct {
	Candidate         []byte `json:"candidate"`
	CandidateDigest   string `json:"candidateDigest"`
	Approval          []byte `json:"approval"`
	ApprovalSignature []byte `json:"approvalSignature"`
}
type StandardV2ClosePrepareReply struct {
	EffectID        string `json:"effectId"`
	EvidenceID      string `json:"evidenceId"`
	CandidateDigest string `json:"candidateDigest"`
	TradeID         string `json:"tradeId"`
}
type StandardV2CloseConfirmRequest struct {
	Symbol            string `json:"symbol"`
	EffectID          string `json:"effectId"`
	Approval          []byte `json:"approval"`
	ApprovalSignature []byte `json:"approvalSignature"`
}
type StandardV2CloseConfirmReply struct {
	State            string `json:"state"`
	EffectID         string `json:"effectId"`
	EvidenceID       string `json:"evidenceId"`
	CandidateDigest  string `json:"candidateDigest"`
	TradeID          string `json:"tradeId"`
	PriceRaw         int64  `json:"priceRaw"`
	QtyRaw           int64  `json:"qtyRaw"`
	ExecutedAt       string `json:"executedAt"`
	WriterGeneration int64  `json:"writerGeneration"`
}
type StandardV2CloseExecuteReply struct {
	Receipt       wallet.Receipt `json:"receipt"`
	CommandDigest string         `json:"commandDigest"`
	WriterEpoch   int64          `json:"writerEpoch"`
}

type StandardV2ApprovedCloseAuthority struct {
	client *standardV2AuthorityClient
	mode   string
	key    ed25519.PublicKey
	held   *BI2XHeldClosePins
}

func NewStandardV2ApprovedCloseAuthority(ctx context.Context, dsn string, scope StandardV2WriteScope, mode string, key ed25519.PublicKey) (*StandardV2ApprovedCloseAuthority, error) {
	var role, proc string
	switch mode {
	case "prepare":
		role, proc = StandardV2ClosePrepareRole, "bitdx_v2_authority.prepare_ordinary_approved_close_v1(text,bigint,text,bigint,text,bytea,bytea,bytea,bytea)"
	case "execute":
		role, proc = StandardV2CloseExecuteRole, "bitdx_v2_authority.execute_ordinary_approved_close_v1(text,bigint,text,bigint,text,bytea,text,bytea)"
	case "confirm":
		role, proc = StandardV2CloseConfirmRole, "bitdx_v2_authority.confirm_ordinary_approved_close_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea)"
	default:
		return nil, ErrStandardV2WriteInvalid
	}
	if mode != "execute" && (len(key) != ed25519.PublicKeySize || bytes.Equal(key, make([]byte, ed25519.PublicKeySize))) {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, scope, role, "paired-close", proc)
	if e != nil {
		return nil, e
	}
	return &StandardV2ApprovedCloseAuthority{client: c, mode: mode, key: append(ed25519.PublicKey(nil), key...)}, nil
}

const (
	BI2XHeldClosePrepareRole = "bitdx_futures_v2_bi2x_close_preparer"
	BI2XHeldCloseExecuteRole = "bitdx_futures_v2_bi2x_close_executor"
	BI2XHeldCloseConfirmRole = "bitdx_futures_v2_bi2x_close_confirmer"
	bi2xHeldClosePrepareProc = "bitdx_v2_authority.prepare_ordinary_bi2x_held_close_v1(text,bigint,text,bigint,text,bytea,bytea,bytea,bytea,text,bytea,bytea)"
	bi2xHeldCloseExecuteProc = "bitdx_v2_authority.execute_ordinary_bi2x_held_close_v1(text,bigint,text,bigint,text,bytea,text,bytea,text,bytea,bytea)"
	bi2xHeldCloseConfirmProc = "bitdx_v2_authority.confirm_ordinary_bi2x_held_close_v1(text,bigint,text,bigint,text,bytea,text,bytea,bytea,text,bytea,bytea)"
)

type BI2XHeldClosePins struct {
	HeldOnly                                       bool
	CheckpointRef, RuntimeDigest, PairSignerDigest string
}

// Independently authorized held dual position closing only. Does not mount a
// user route, provide a default fee, admit a signer or provision a role.
func NewBI2XHeldApprovedCloseAuthority(ctx context.Context, dsn string, scope StandardV2WriteScope, mode string, p BI2XHeldClosePins, key ed25519.PublicKey) (*StandardV2ApprovedCloseAuthority, error) {
	if !p.HeldOnly || scope.SymbolsCSV != BI2XHeldSymbol || !recoveryID.MatchString(p.CheckpointRef) || !recoveryHex(p.RuntimeDigest) || !recoveryHex(p.PairSignerDigest) {
		return nil, ErrStandardV2WriteInvalid
	}
	var role, proc string
	switch mode {
	case "prepare":
		role, proc = BI2XHeldClosePrepareRole, bi2xHeldClosePrepareProc
	case "execute":
		role, proc = BI2XHeldCloseExecuteRole, bi2xHeldCloseExecuteProc
	case "confirm":
		role, proc = BI2XHeldCloseConfirmRole, bi2xHeldCloseConfirmProc
	default:
		return nil, ErrStandardV2WriteInvalid
	}
	h := sha256.Sum256(key)
	if (mode != "execute" || len(key) > 0) && (len(key) != ed25519.PublicKeySize || bytes.Equal(key, make([]byte, ed25519.PublicKeySize)) || hex.EncodeToString(h[:]) != p.PairSignerDigest) {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, scope, role, "bi2x-held-paired-close", proc)
	if e != nil {
		return nil, e
	}
	return &StandardV2ApprovedCloseAuthority{client: c, mode: mode, key: append(ed25519.PublicKey(nil), key...), held: &p}, nil
}

func (s *StandardV2ApprovedCloseAuthority) Close() { s.client.pool.Close() }
func (s *StandardV2ApprovedCloseAuthority) Check(ctx context.Context) error {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, s.client.pool, s.client.role, s.client.proc, pgx.ReadOnly)
	if e != nil {
		return e
	}
	defer tx.Rollback(ctx)
	if tx.Commit(ctx) != nil {
		return ErrStandardV2WriteUnavailable
	}
	return nil
}
func (s *StandardV2ApprovedCloseAuthority) validIdentity(id StandardV2WriteIdentity, mode string) bool {
	return s != nil && s.mode == mode && s.client.symbols[id.Symbol] && ((id.Symbol == BI2XHeldSymbol) == (s.held != nil)) &&
		id.ReleaseRef == s.client.release && id.ReleaseEpoch == s.client.epoch && id.Generation > 0 && id.OrderMode == "LIMIT_GTC" &&
		standardV2WriterID.MatchString(id.WriterID) && standardV2WriterLeaseToken.MatchString(id.LeaseToken)
}
func closeKey(p closePair) string {
	wire, _ := json.Marshal(struct {
		Version                              int
		Release, Contract, LongLot, ShortLot string
		LongVersion, ShortVersion            int64
	}{
		1, p.Scope.Release, p.Scope.Symbol, p.Long.LotID, p.Short.LotID, p.Long.Version, p.Short.Version,
	})
	h := sha256.Sum256(wire)
	return "close-" + hex.EncodeToString(h[:])
}
func (s *StandardV2ApprovedCloseAuthority) checkApproval(id StandardV2WriteIdentity, raw, sig []byte) (closeApproval, error) {
	var a closeApproval
	if len(raw) > 8192 || !ownedCanonical(raw, &a) || len(sig) != ed25519.SignatureSize ||
		a.Version != 1 || a.ReleaseEpoch != id.ReleaseEpoch || a.Pair.Scope.Epoch < 1 || a.Pair.Scope.Epoch > id.Generation ||
		(s.mode == "prepare" && a.Pair.Scope.Epoch != id.Generation) ||
		a.Pair.Scope.Symbol != id.Symbol || a.Pair.Scope.Release != id.ReleaseRef || a.Pair.Scope.Writer != id.WriterID ||
		a.Pair.Scope.DrainOnly || !recoveryID.MatchString(a.Pair.Scope.Checkpoint) ||
		!recoveryID.MatchString(a.ApprovalRef) || !recoveryID.MatchString(a.FeePolicyRef) ||
		!recoveryID.MatchString(a.LongConsentRef) || !recoveryID.MatchString(a.ShortConsentRef) ||
		a.LongConsentRef == a.ShortConsentRef || a.LongConsentRef == a.ApprovalRef || a.ShortConsentRef == a.ApprovalRef ||
		a.OrderType != "LIMIT" || a.MarginMode != "ISOLATED" || a.TIF != "GTC" || !a.Voluntary || !a.FullLot || !a.ReduceOnly ||
		a.MakerClosingFee != 0 || a.TakerClosingFee != 0 || a.NotBefore < 1 || a.Expires <= a.NotBefore || a.Expires-a.NotBefore > 120 ||
		a.Pair.QtyRaw < 1 || a.Pair.Long.LotID == a.Pair.Short.LotID || a.Pair.Long.Account == a.Pair.Short.Account ||
		a.Pair.Long.OrderID == a.Pair.Short.OrderID || a.Pair.Long.LimitRaw > a.Pair.Short.LimitRaw {
		return a, ErrStandardV2WriteInvalid
	}
	for _, l := range []closeLeg{a.Pair.Long, a.Pair.Short} {
		if !recoveryID.MatchString(l.LotID) || !recoveryID.MatchString(l.Account) || !recoveryID.MatchString(l.OrderID) ||
			l.Version != 1 || l.LimitRaw < 1 {
			return a, ErrStandardV2WriteInvalid
		}
	}
	if !ed25519.Verify(s.key, append([]byte(pairedCloseDomain), raw...), sig) {
		return a, ErrStandardV2WriteConflict
	}
	return a, nil
}

func (s *StandardV2ApprovedCloseAuthority) query(ctx context.Context, id StandardV2WriteIdentity, query string, args []any, decode func([]byte) bool) error {
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	mode := pgx.ReadWrite
	if s.mode == "confirm" {
		mode = pgx.ReadOnly
	}
	tx, e := beginStandardV2PrivateRole(ctx, s.client.pool, s.client.role, s.client.proc, mode)
	if e != nil {
		return e
	}
	defer tx.Rollback(ctx)
	h := sha256.Sum256([]byte(id.LeaseToken))
	var raw []byte
	all := append([]any{id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.Generation, id.WriterID, h[:]}, args...)
	if s.held != nil {
		switch s.mode {
		case "prepare":
			query = "SELECT bitdx_v2_authority.prepare_ordinary_bi2x_held_close_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12)"
		case "execute":
			query = "SELECT bitdx_v2_authority.execute_ordinary_bi2x_held_close_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)"
		case "confirm":
			query = "SELECT bitdx_v2_authority.confirm_ordinary_bi2x_held_close_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12)"
		default:
			return ErrStandardV2WriteInvalid
		}
		runtime, _ := hex.DecodeString(s.held.RuntimeDigest)
		signer, _ := hex.DecodeString(s.held.PairSignerDigest)
		all = append(all, s.held.CheckpointRef, runtime, signer)
	}
	e = tx.QueryRow(ctx, query, all...).Scan(&raw)
	if e != nil {
		var pe *pgconn.PgError
		if errors.As(e, &pe) {
			switch pe.Code {
			case "P8701":
				return ErrStandardV2WriteConflict
			case "P8702":
				return ErrStandardV2WriteUnfunded
			case "P8703":
				return ErrStandardV2WriteInvalid
			}
		}
		return ErrStandardV2WriteUnavailable
	}
	if len(raw) == 0 || len(raw) > 8192 || !decode(raw) || tx.Commit(ctx) != nil {
		return ErrStandardV2WriteUnavailable
	}
	return nil
}
func (s *StandardV2ApprovedCloseAuthority) Prepare(ctx context.Context, id StandardV2WriteIdentity, in StandardV2ClosePrepareRequest) (StandardV2ClosePrepareReply, error) {
	var out StandardV2ClosePrepareReply
	if !s.validIdentity(id, "prepare") {
		return out, ErrStandardV2WriteInvalid
	}
	a, e := s.checkApproval(id, in.Approval, in.ApprovalSignature)
	if e != nil {
		return out, e
	}
	var c closeCandidate
	h := sha256.Sum256(in.Candidate)
	digest := hex.EncodeToString(h[:])
	now := time.Now()
	price := a.Pair.Short.LimitRaw
	if a.Pair.LongMaker {
		price = a.Pair.Long.LimitRaw
	}
	if len(in.Candidate) > 8192 || !ownedCanonical(in.Candidate, &c) || c.Pair != a.Pair || c.QuantityRaw != a.Pair.QtyRaw || c.PriceRaw != price ||
		!recoveryID.MatchString(c.TradeID) || !canonicalCloseTime(c.ExecutedAt) || in.CandidateDigest != digest ||
		now.Unix() < a.NotBefore || now.Unix() >= a.Expires {
		return out, ErrStandardV2WriteInvalid
	}
	e = s.query(ctx, id, "SELECT bitdx_v2_authority.prepare_ordinary_approved_close_v1($1,$2,$3,$4,$5,$6,$7,$8,$9)",
		[]any{in.Approval, in.ApprovalSignature, in.Candidate}, func(raw []byte) bool {
			return decodeCanonicalRecovery(raw, &out) && out.EffectID == closeKey(a.Pair) && out.EvidenceID == "approved-close-"+digest &&
				out.CandidateDigest == digest && out.TradeID == c.TradeID
		})
	if e != nil {
		return StandardV2ClosePrepareReply{}, e
	}
	return out, nil
}
func canonicalCloseTime(raw string) bool {
	at, e := time.Parse(time.RFC3339Nano, raw)
	return e == nil && at.UTC().Format(time.RFC3339Nano) == raw
}
func (s *StandardV2ApprovedCloseAuthority) Confirm(ctx context.Context, id StandardV2WriteIdentity, in StandardV2CloseConfirmRequest) (StandardV2CloseConfirmReply, error) {
	var out StandardV2CloseConfirmReply
	if !s.validIdentity(id, "confirm") || in.Symbol != id.Symbol {
		return out, ErrStandardV2WriteInvalid
	}
	a, e := s.checkApproval(id, in.Approval, in.ApprovalSignature)
	if e != nil {
		return out, e
	}
	if in.EffectID != closeKey(a.Pair) {
		return out, ErrStandardV2WriteInvalid
	}
	e = s.query(ctx, id, "SELECT bitdx_v2_authority.confirm_ordinary_approved_close_v1($1,$2,$3,$4,$5,$6,$7,$8,$9)",
		[]any{in.EffectID, in.Approval, in.ApprovalSignature}, func(raw []byte) bool {
			if !decodeCanonicalRecovery(raw, &out) || out.EffectID != in.EffectID {
				return false
			}
			switch out.State {
			case "absent":
				return out.EvidenceID == "" && out.CandidateDigest == "" && out.TradeID == "" && out.PriceRaw == 0 && out.QtyRaw == 0 &&
					out.ExecutedAt == "" && out.WriterGeneration == id.Generation
			case "committed":
				price := a.Pair.Short.LimitRaw
				if a.Pair.LongMaker {
					price = a.Pair.Long.LimitRaw
				}
				return out.EvidenceID == "approved-close-"+out.CandidateDigest && recoveryHex(out.CandidateDigest) && recoveryID.MatchString(out.TradeID) &&
					out.PriceRaw == price && out.QtyRaw == a.Pair.QtyRaw && canonicalCloseTime(out.ExecutedAt) && out.WriterGeneration > 0 && out.WriterGeneration <= id.Generation
			}
			return false
		})
	if e != nil {
		return StandardV2CloseConfirmReply{}, e
	}
	return out, nil
}
func (s *StandardV2ApprovedCloseAuthority) Execute(ctx context.Context, id StandardV2WriteIdentity, in wallet.Command) (StandardV2CloseExecuteReply, error) {
	var out StandardV2CloseExecuteReply
	if !s.validIdentity(id, "execute") || in.Symbol != id.Symbol || in.Kind != "execute" || in.ValidateEnvelope() != nil ||
		!approvedCloseEffect.MatchString(in.EffectID) || in.WindowID != "" || in.IncidentID != "" ||
		!strings.HasPrefix(in.EvidenceID, "approved-close-") || !recoveryHex(strings.TrimPrefix(in.EvidenceID, "approved-close-")) {
		return out, ErrStandardV2WriteInvalid
	}
	raw, _ := json.Marshal(in)
	hash := sha256.Sum256(raw)
	e := s.query(ctx, id, "SELECT bitdx_v2_authority.execute_ordinary_approved_close_v1($1,$2,$3,$4,$5,$6,$7,$8)",
		[]any{in.EffectID, raw}, func(b []byte) bool {
			return decodeCanonicalRecovery(b, &out) && out.WriterEpoch > 0 && out.WriterEpoch <= id.Generation &&
				(out.Receipt.Replayed || out.WriterEpoch == id.Generation) && out.CommandDigest == hex.EncodeToString(hash[:]) &&
				validStandardV2EffectReceipt(in, withoutCloseReplay(out.Receipt)) && out.Receipt.RevenueRaw == 0
		})
	if e != nil {
		return StandardV2CloseExecuteReply{}, e
	}
	return out, nil
}

func withoutCloseReplay(r wallet.Receipt) wallet.Receipt { r.Replayed = false; return r }
