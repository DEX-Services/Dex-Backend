package repo

import (
	"bytes"
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

const (
	StandardV2GatewayIssuerRole = "bitdx_futures_v2_gateway_issuer"
	standardV2GatewayIssuerProc = "bitdx_v2_authority.issue_ordinary_gateway_ticket_v1(text,bigint,text,text,text,bigint,text,text,text,bytea,bytea)"
)

// StandardV2GatewayIssuer is an unmounted backend adapter. Its caller must
// authenticate the independent gateway workload; ordinary user login cannot
// substitute for the immutable independently verified account consent in SQL.
type StandardV2GatewayIssuer struct {
	client            *standardV2AuthorityClient
	issuerRef, keyRef string
	issuerEpoch       int64
	key               [32]byte
}

type StandardV2GatewayIssueRequest struct {
	Symbol, IntentID, Account, ClientID, ConsentDigest string
}

type StandardV2GatewayIssuedTicket struct {
	ApprovalID, OrderID, CommandDigest, GatewayTicket string
	Command                                           []byte
	ExpiresAt                                         time.Time
	IssuerEpoch                                       int64
	Replayed                                          bool
}

type gatewayIssueRow struct {
	ApprovalID    string    `json:"approvalId"`
	OrderID       string    `json:"orderId"`
	CommandHex    string    `json:"commandHex"`
	CommandDigest string    `json:"commandDigest"`
	ExpiresAt     time.Time `json:"expiresAt"`
	IssuerEpoch   int64     `json:"issuerEpoch"`
	Replayed      *bool     `json:"replayed"`
}

func NewStandardV2GatewayIssuer(ctx context.Context, dsn string, scope StandardV2WriteScope, issuer, keyRef string, epoch int64, key []byte) (*StandardV2GatewayIssuer, error) {
	if !recoveryID.MatchString(issuer) || !recoveryID.MatchString(keyRef) || epoch < 1 ||
		len(key) != 32 || bytes.Equal(key, make([]byte, 32)) {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, scope, StandardV2GatewayIssuerRole, "gateway-issuer", standardV2GatewayIssuerProc)
	if e != nil {
		return nil, e
	}
	ret := &StandardV2GatewayIssuer{client: c, issuerRef: issuer, keyRef: keyRef, issuerEpoch: epoch}
	copy(ret.key[:], key)
	return ret, nil
}

func (s *StandardV2GatewayIssuer) Close() { s.client.pool.Close() }

func (s *StandardV2GatewayIssuer) Check(ctx context.Context) error {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, s.client.pool, StandardV2GatewayIssuerRole, standardV2GatewayIssuerProc, pgx.ReadOnly)
	if e != nil {
		return e
	}
	defer tx.Rollback(ctx)
	if tx.Commit(ctx) != nil {
		return ErrStandardV2WriteUnavailable
	}
	return nil
}

func (s *StandardV2GatewayIssuer) Issue(ctx context.Context, in StandardV2GatewayIssueRequest) (StandardV2GatewayIssuedTicket, error) {
	var out StandardV2GatewayIssuedTicket
	if s == nil || !s.client.symbols[in.Symbol] || !recoveryID.MatchString(in.IntentID) ||
		!recoveryID.MatchString(in.Account) || !recoveryClientID.MatchString(in.ClientID) || !recoveryHex(in.ConsentDigest) {
		return out, ErrStandardV2WriteInvalid
	}
	// A pinned secret makes exact retries reconstruct the same unlogged token.
	// No raw ticket or key is persisted in or passed to PostgreSQL.
	data, _ := json.Marshal([]any{"bitdx-ordinary-gateway-ticket-v1", s.client.release, s.client.epoch, in.Symbol,
		s.issuerRef, s.keyRef, s.issuerEpoch, in.IntentID, in.Account, in.ClientID, in.ConsentDigest})
	mac := hmac.New(sha256.New, s.key[:])
	_, _ = mac.Write(data)
	ticket := base64.RawURLEncoding.EncodeToString(mac.Sum(nil))
	ticketHash := sha256.Sum256([]byte(ticket))
	consentHash, _ := hex.DecodeString(in.ConsentDigest)
	ctx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, s.client.pool, StandardV2GatewayIssuerRole, standardV2GatewayIssuerProc, pgx.ReadWrite)
	if e != nil {
		return out, e
	}
	defer tx.Rollback(ctx)
	var raw []byte
	e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.issue_ordinary_gateway_ticket_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)`,
		s.client.release, s.client.epoch, in.Symbol, s.issuerRef, s.keyRef, s.issuerEpoch,
		in.IntentID, in.Account, in.ClientID, consentHash, ticketHash[:]).Scan(&raw)
	if e != nil {
		var pe *pgconn.PgError
		if errors.As(e, &pe) {
			switch pe.Code {
			case "P8701":
				return out, ErrStandardV2WriteConflict
			case "P8703":
				return out, ErrStandardV2WriteInvalid
			}
		}
		return out, ErrStandardV2WriteUnavailable
	}
	var r gatewayIssueRow
	if len(raw) == 0 || len(raw) > 10<<10 || !decodeCanonicalRecovery(raw, &r) {
		return out, ErrStandardV2WriteUnavailable
	}
	wire, e := hex.DecodeString(r.CommandHex)
	expectedOrder := ownedOrderHex(in.Symbol, s.client.release, in.Account, in.ClientID)
	approvalIdentity, _ := json.Marshal([]any{s.client.release, s.client.epoch, in.Symbol, in.IntentID, in.Account, in.ClientID})
	approvalHash := sha256.Sum256(approvalIdentity)
	commandHash := sha256.Sum256(wire)
	var command w.Command
	if e != nil || hex.EncodeToString(wire) != r.CommandHex || !ownedCanonical(wire, &command) || command.ValidateEnvelope() != nil ||
		r.ApprovalID != "gwi-"+hex.EncodeToString(approvalHash[:]) || r.OrderID != expectedOrder || r.CommandDigest != hex.EncodeToString(commandHash[:]) ||
		r.IssuerEpoch != s.issuerEpoch || r.ExpiresAt.IsZero() || r.Replayed == nil ||
		command.Kind != "reserve" || command.EffectID != "reserve-"+expectedOrder || command.OrderID != expectedOrder ||
		command.Symbol != in.Symbol || command.UserID != in.Account || command.TimeInForce != "GTC" || tx.Commit(ctx) != nil {
		return out, ErrStandardV2WriteUnavailable
	}
	return StandardV2GatewayIssuedTicket{r.ApprovalID, r.OrderID, r.CommandDigest, ticket, wire, r.ExpiresAt, r.IssuerEpoch, *r.Replayed}, nil
}
