package repo

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"regexp"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

const (
	StandardV2OpeningResolverRole = "bitdx_futures_v2_opening_resolver"
	standardOpeningResolverProc   = "bitdx_v2_authority.resolve_ordinary_opening_ticket_v1(text,bigint,text,bigint,text,bytea,bytea,text,text,text,bigint,bigint,bigint)"
)

var StandardV2OpeningOpaqueTicket = regexp.MustCompile("^[A-Za-z0-9_-]{43}$")
var resolvedOpeningApproval = regexp.MustCompile("^gwi-[a-f0-9]{64}$")

type StandardV2OpeningResolveRequest struct {
	Symbol        string `json:"symbol"`
	Account       string `json:"account"`
	ClientID      string `json:"clientId"`
	Side          string `json:"side"`
	LimitPriceRaw int64  `json:"limitPriceRaw"`
	QtyRaw        int64  `json:"qtyRaw"`
	Leverage      int64  `json:"leverage"`
}
type StandardV2OpeningResolveReply struct {
	Symbol        string    `json:"symbol"`
	Account       string    `json:"account"`
	ClientID      string    `json:"clientId"`
	ReleaseRef    string    `json:"releaseRef"`
	ReleaseEpoch  int64     `json:"releaseEpoch"`
	ApprovalID    string    `json:"approvalId"`
	OrderID       string    `json:"orderId"`
	Command       []byte    `json:"command"`
	CommandDigest string    `json:"commandDigest"`
	ExpiresAt     time.Time `json:"expiresAt"`
}

type StandardV2OpeningResolver struct{ client *standardV2AuthorityClient }

func NewStandardV2OpeningResolver(ctx context.Context, dsn string, scope StandardV2WriteScope) (*StandardV2OpeningResolver, error) {
	c, e := newStandardV2AuthorityClient(ctx, dsn, scope, StandardV2OpeningResolverRole, "opening-resolver", standardOpeningResolverProc)
	if e != nil {
		return nil, e
	}
	return &StandardV2OpeningResolver{client: c}, nil
}

func (s *StandardV2OpeningResolver) Close() { s.client.pool.Close() }

func (s *StandardV2OpeningResolver) begin(ctx context.Context) (pgx.Tx, error) {
	return beginStandardV2PrivateRole(ctx, s.client.pool, StandardV2OpeningResolverRole, standardOpeningResolverProc, pgx.ReadOnly)
}

func (s *StandardV2OpeningResolver) Check(ctx context.Context) error {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	tx, e := s.begin(ctx)
	if e != nil {
		return e
	}
	defer tx.Rollback(ctx)
	if tx.Commit(ctx) != nil {
		return ErrStandardV2WriteUnavailable
	}
	return nil
}

// Resolve accepts no monetary authority or wallet approver from HTTP. It
// projects committed gateway issuance only; owning a response cannot replace
// admission, which must reverify current consent, expiry and writer at COMMIT.
func (s *StandardV2OpeningResolver) Resolve(ctx context.Context, id StandardV2WriteIdentity, in StandardV2OpeningResolveRequest, ticket string) (StandardV2OpeningResolveReply, error) {
	var out StandardV2OpeningResolveReply
	if s == nil || !s.client.symbols[in.Symbol] || in.Symbol != id.Symbol || id.ReleaseRef != s.client.release || id.ReleaseEpoch != s.client.epoch ||
		id.OrderMode != "LIMIT_GTC" || id.Generation < 1 || !standardV2WriterID.MatchString(id.WriterID) ||
		!standardV2WriterLeaseToken.MatchString(id.LeaseToken) || !StandardV2OpeningOpaqueTicket.MatchString(ticket) ||
		!recoveryID.MatchString(in.Account) || !recoveryClientID.MatchString(in.ClientID) || (in.Side != "LONG" && in.Side != "SHORT") ||
		in.LimitPriceRaw <= 0 || in.QtyRaw <= 0 || in.Leverage < 1 || in.Leverage > 100 {
		return out, ErrStandardV2WriteInvalid
	}
	ctx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	tx, e := s.begin(ctx)
	if e != nil {
		return out, e
	}
	defer tx.Rollback(ctx)
	lease, h := sha256.Sum256([]byte(id.LeaseToken)), sha256.Sum256([]byte(ticket))
	var raw []byte
	e = tx.QueryRow(ctx, "SELECT bitdx_v2_authority.resolve_ordinary_opening_ticket_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13)",
		id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.Generation, id.WriterID, lease[:], h[:], in.Account, in.ClientID, in.Side,
		in.LimitPriceRaw, in.QtyRaw, in.Leverage).Scan(&raw)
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
	var proof struct {
		ApprovalID    string    `json:"approvalId"`
		OrderID       string    `json:"orderId"`
		CommandHex    string    `json:"commandHex"`
		CommandDigest string    `json:"commandDigest"`
		ExpiresAt     time.Time `json:"expiresAt"`
	}
	if len(raw) == 0 || len(raw) > 10<<10 || !decodeCanonicalRecovery(raw, &proof) {
		return out, ErrStandardV2WriteUnavailable
	}
	wire, e := hex.DecodeString(proof.CommandHex)
	commandSHA := sha256.Sum256(wire)
	order := ownedOrderHex(id.Symbol, id.ReleaseRef, in.Account, in.ClientID)
	var command w.Command
	if e != nil || !ownedCanonical(wire, &command) || command.ValidateEnvelope() != nil || !resolvedOpeningApproval.MatchString(proof.ApprovalID) ||
		proof.OrderID != order || proof.CommandDigest != hex.EncodeToString(commandSHA[:]) || !proof.ExpiresAt.After(time.Now()) ||
		command.Kind != "reserve" || command.TimeInForce != "GTC" || command.EffectID != "reserve-"+order || command.OrderID != order ||
		command.Symbol != id.Symbol || command.UserID != in.Account || command.Side != in.Side || command.LimitPriceRaw != in.LimitPriceRaw ||
		command.QtyRaw != in.QtyRaw || command.Leverage != in.Leverage || tx.Commit(ctx) != nil {
		return out, ErrStandardV2WriteUnavailable
	}
	return StandardV2OpeningResolveReply{Symbol: in.Symbol, Account: in.Account, ClientID: in.ClientID, ReleaseRef: id.ReleaseRef,
		ReleaseEpoch: id.ReleaseEpoch, ApprovalID: proof.ApprovalID, OrderID: proof.OrderID, Command: wire, CommandDigest: proof.CommandDigest, ExpiresAt: proof.ExpiresAt.UTC()}, nil
}
