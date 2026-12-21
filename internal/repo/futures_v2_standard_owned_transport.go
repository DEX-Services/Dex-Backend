package repo

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"strings"
	"time"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	StandardV2OwnedRole = "bitdx_futures_v2_owned_caller"
	standardV2OwnedProc = "bitdx_v2_authority.dispatch_ordinary_owned_v1(text,bigint,text,bigint,text,bytea,text,text,text,text,text,bigint,bytea,bytea)"
)

type StandardV2OwnedRequest struct {
	Operation     string `json:"operation"`
	Symbol        string `json:"symbol"`
	ApprovalID    string `json:"approvalId,omitempty"`
	OrderID       string `json:"orderId,omitempty"`
	Account       string `json:"account,omitempty"`
	ClientID      string `json:"clientId,omitempty"`
	Version       int64  `json:"version,omitempty"`
	Payload       []byte `json:"payload,omitempty"`
	CheckpointRef string `json:"checkpointRef,omitempty"`
	EffectID      string `json:"effectId,omitempty"`
}
type StandardV2OwnedPreparation struct {
	EffectID        string `json:"effectId"`
	EvidenceID      string `json:"evidenceId"`
	CandidateDigest string `json:"candidateDigest"`
	Replayed        bool   `json:"replayed"`
}

// StandardV2OwnedReceipt binds the reserve to its exact durable command and
// original writer generation, which can precede the caller on exact replay.
type StandardV2OwnedReceipt struct {
	w.Receipt
	CommandDigest string `json:"commandDigest"`
	WriterEpoch   int64  `json:"writerEpoch"`
}

type StandardV2OwnedOpeningConfirmation struct {
	CheckpointRef    string `json:"checkpointRef"`
	EffectID         string `json:"effectId"`
	EvidenceID       string `json:"evidenceId"`
	CandidateDigest  string `json:"candidateDigest"`
	TradeID          string `json:"tradeId"`
	WriterGeneration int64  `json:"writerGeneration"`
}

type StandardV2OwnedCurrent struct {
	CheckpointRef    string `json:"checkpointRef"`
	ReleaseRef       string `json:"releaseRef"`
	ReleaseEpoch     int64  `json:"releaseEpoch"`
	WriterGeneration int64  `json:"writerGeneration"`
}

type standardV2OwnedReadKey struct {
	CheckpointRef string `json:"checkpointRef"`
	OrderID       string `json:"orderId"`
	Account       string `json:"account"`
	ClientID      string `json:"clientId"`
}
type StandardV2OwnedOrderState struct {
	standardV2OwnedReadKey
	Side             string `json:"side"`
	Status           string `json:"status"`
	PriceRaw         int64  `json:"priceRaw"`
	QtyRaw           int64  `json:"qtyRaw"`
	FilledRaw        int64  `json:"filledRaw"`
	HeldRaw          int64  `json:"heldRaw"`
	CreatedNS        int64  `json:"createdNS"`
	Leverage         int64  `json:"leverage"`
	Version          int64  `json:"version"`
	WriterGeneration int64  `json:"writerGeneration"`
	Present          bool   `json:"present"`
}
type StandardV2OwnedPlacementState struct {
	standardV2OwnedReadKey
	Status           string   `json:"status"`
	QtyRaw           int64    `json:"qtyRaw"`
	FilledRaw        int64    `json:"filledRaw"`
	TradeIDs         []string `json:"tradeIds"`
	Version          int64    `json:"version"`
	WriterGeneration int64    `json:"writerGeneration"`
	Present          bool     `json:"present"`
}

type StandardV2OwnedReply struct {
	Current             *StandardV2OwnedCurrent             `json:"current,omitempty"`
	OwnedOrder          *StandardV2OwnedOrderState          `json:"ownedOrder,omitempty"`
	Placement           *StandardV2OwnedPlacementState      `json:"placement,omitempty"`
	OpeningConfirmation *StandardV2OwnedOpeningConfirmation `json:"openingConfirmation,omitempty"`
	Receipt             *StandardV2OwnedReceipt             `json:"receipt,omitempty"`
	Outcome             string                              `json:"outcome,omitempty"`
	OrderID             string                              `json:"orderId,omitempty"`
	Version             int64                               `json:"version,omitempty"`
	Preparation         *StandardV2OwnedPreparation         `json:"preparation,omitempty"`
}

type ownedTransportScope struct {
	Symbol, Release, Writer, Checkpoint string
	Epoch                               int64
	DrainOnly                           bool
}
type ownedTransportLeg struct {
	ID, Account, ClientID, Side         string
	PriceRaw, QtyRaw, FillRaw, Leverage int64
}
type ownedTransportCandidate struct {
	Scope                      ownedTransportScope
	TradeID, Currency          string
	Buyer, Seller              ownedTransportLeg
	MakerOrderID, TakerOrderID string
	PriceRaw, QtyRaw           int64
	ExecutedAt                 string
}
type StandardV2OwnedAuthorityClient struct {
	pool    *pgxpool.Pool
	scope   StandardV2WriteScope
	symbols map[string]bool
}

func NewStandardV2OwnedAuthorityClient(ctx context.Context, dsn string, scope StandardV2WriteScope) (*StandardV2OwnedAuthorityClient, error) {
	c, e := newStandardV2AuthorityClient(ctx, dsn, scope, StandardV2OwnedRole, "owned", standardV2OwnedProc)
	if e != nil {
		return nil, e
	}
	return &StandardV2OwnedAuthorityClient{pool: c.pool, scope: scope, symbols: c.symbols}, nil
}
func (s *StandardV2OwnedAuthorityClient) Close() { s.pool.Close() }
func (s *StandardV2OwnedAuthorityClient) Check(ctx context.Context) error {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, s.pool, StandardV2OwnedRole, standardV2OwnedProc, pgx.ReadOnly)
	if e != nil {
		return e
	}
	defer tx.Rollback(ctx)
	if tx.Commit(ctx) != nil {
		return ErrStandardV2WriteUnavailable
	}
	return nil
}

func ownedOrderHex(symbol, release, account, client string) string {
	b, _ := json.Marshal([4]string{symbol, release, account, client})
	d := sha256.Sum256(b)
	return "v2-" + hex.EncodeToString(d[:])
}
func ownedCanonical(raw []byte, target any) bool {
	if len(raw) == 0 || len(raw) > 16384 || !decodeCanonicalRecovery(raw, target) {
		return false
	}
	actual, _ := json.Marshal(target)
	return bytes.Equal(raw, actual)
}
func (s *StandardV2OwnedAuthorityClient) Dispatch(ctx context.Context, id StandardV2WriteIdentity, in StandardV2OwnedRequest, gate string) (StandardV2OwnedReply, error) {
	var out StandardV2OwnedReply
	if s == nil || !s.symbols[in.Symbol] || in.Symbol != id.Symbol || id.ReleaseRef != s.scope.ReleaseRef || id.ReleaseEpoch != s.scope.Epoch ||
		id.Generation < 1 || id.OrderMode != "LIMIT_GTC" || !standardV2WriterID.MatchString(id.WriterID) || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) {
		return out, ErrStandardV2WriteInvalid
	}
	read := in.Operation == "assertCurrent" || in.Operation == "readOwnedOrder" || in.Operation == "readPlacement"
	if (!read && in.Operation != "confirmOpening" && in.CheckpointRef != "") || (in.Operation != "confirmOpening" && in.EffectID != "") {
		return out, ErrStandardV2WriteInvalid
	}
	var approval, account, client, order any
	var version any
	var payload, gateHash []byte
	var cmd w.Command
	var candidate ownedTransportCandidate
	var commandHash, candidateHash [32]byte
	switch in.Operation {
	case "admit":
		if in.Version != 0 || !recoveryID.MatchString(in.ApprovalID) || !recoveryID.MatchString(in.Account) ||
			!recoveryClientID.MatchString(in.ClientID) || in.OrderID != ownedOrderHex(id.Symbol, id.ReleaseRef, in.Account, in.ClientID) ||
			!standardV2WriterLeaseToken.MatchString(gate) || !ownedCanonical(in.Payload, &cmd) || cmd.ValidateEnvelope() != nil ||
			cmd.Kind != "reserve" || cmd.TimeInForce != "GTC" || cmd.Symbol != id.Symbol || cmd.UserID != in.Account ||
			cmd.OrderID != in.OrderID || cmd.EffectID != "reserve-"+in.OrderID {
			return out, ErrStandardV2WriteInvalid
		}
		approval, account, client, order, payload = in.ApprovalID, in.Account, in.ClientID, in.OrderID, in.Payload
		commandHash = sha256.Sum256(payload)
		d := sha256.Sum256([]byte(gate))
		gateHash = d[:]
	case "seal":
		if in.ApprovalID != "" || gate != "" || len(in.Payload) != 0 || in.Version < 1 || !recoveryID.MatchString(in.Account) ||
			!recoveryClientID.MatchString(in.ClientID) || in.OrderID != ownedOrderHex(id.Symbol, id.ReleaseRef, in.Account, in.ClientID) {
			return out, ErrStandardV2WriteInvalid
		}
		account, client, order, version = in.Account, in.ClientID, in.OrderID, in.Version
	case "prepare":
		if in.ApprovalID != "" || in.Account != "" || in.ClientID != "" || in.OrderID != "" || in.Version != 0 || gate != "" ||
			!ownedCanonical(in.Payload, &candidate) || candidate.Scope.Symbol != id.Symbol || candidate.Scope.Release != id.ReleaseRef ||
			candidate.Scope.Epoch != id.ReleaseEpoch || candidate.Scope.Writer != id.WriterID || candidate.Scope.DrainOnly ||
			!recoveryID.MatchString(candidate.Scope.Checkpoint) || candidate.Currency != "BI2XUSD" {
			return out, ErrStandardV2WriteInvalid
		}
		payload = in.Payload
		candidateHash = sha256.Sum256(payload)
	case "assertCurrent":
		if in.ApprovalID != "" || in.OrderID != "" || in.Account != "" || in.ClientID != "" || in.Version != 0 || gate != "" ||
			len(in.Payload) != 0 || !recoveryID.MatchString(in.CheckpointRef) {
			return out, ErrStandardV2WriteInvalid
		}
		client = in.CheckpointRef
	case "readOwnedOrder", "readPlacement":
		if in.ApprovalID != "" || in.Version != 0 || gate != "" || len(in.Payload) != 0 || !recoveryID.MatchString(in.CheckpointRef) ||
			!recoveryID.MatchString(in.Account) || !recoveryClientID.MatchString(in.ClientID) ||
			in.OrderID != ownedOrderHex(id.Symbol, id.ReleaseRef, in.Account, in.ClientID) {
			return out, ErrStandardV2WriteInvalid
		}
		account, client, order, payload = in.Account, in.ClientID, in.OrderID, []byte(in.CheckpointRef)
	case "confirmOpening":
		if in.ApprovalID != "" || in.Account != "" || in.ClientID != "" || in.OrderID != "" || in.Version != 0 || gate != "" ||
			len(in.Payload) != 0 || !recoveryID.MatchString(in.CheckpointRef) || !strings.HasPrefix(in.EffectID, "book-") || !recoveryHex(strings.TrimPrefix(in.EffectID, "book-")) {
			return out, ErrStandardV2WriteInvalid
		}
		client, order = in.CheckpointRef, in.EffectID
	default:
		return out, ErrStandardV2WriteInvalid
	}
	ctx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, s.pool, StandardV2OwnedRole, standardV2OwnedProc, pgx.ReadWrite)
	if e != nil {
		return out, e
	}
	defer tx.Rollback(ctx)
	lease := sha256.Sum256([]byte(id.LeaseToken))
	var raw []byte
	e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.dispatch_ordinary_owned_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14)`,
		id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.Generation, id.WriterID, lease[:], in.Operation, approval, account, client, order, version, gateHash, payload).Scan(&raw)
	if e != nil {
		var pgErr *pgconn.PgError
		if errors.As(e, &pgErr) {
			switch pgErr.Code {
			case "P8701":
				return out, ErrStandardV2WriteConflict
			case "P8702":
				return out, ErrStandardV2WriteUnfunded
			case "P8703":
				return out, ErrStandardV2WriteInvalid
			}
		}
		return out, ErrStandardV2WriteUnavailable
	}
	if len(raw) == 0 || len(raw) > 16384 || !decodeCanonicalRecovery(raw, &out) {
		return StandardV2OwnedReply{}, ErrStandardV2WriteUnavailable
	}
	if (in.Operation != "confirmOpening" && out.OpeningConfirmation != nil) ||
		(in.Operation != "assertCurrent" && out.Current != nil) ||
		(in.Operation != "readOwnedOrder" && out.OwnedOrder != nil) ||
		(in.Operation != "readPlacement" && out.Placement != nil) {
		return StandardV2OwnedReply{}, ErrStandardV2WriteUnavailable
	}
	if read && (out.Receipt != nil || out.Preparation != nil || out.Outcome != "" || out.OrderID != "" || out.Version != 0) {
		return StandardV2OwnedReply{}, ErrStandardV2WriteUnavailable
	}
	ok := false
	switch in.Operation {
	case "admit":
		r := out.Receipt
		ok = r != nil && out.Outcome == "" && out.OrderID == "" && out.Version == 0 && out.Preparation == nil &&
			r.EffectID == cmd.EffectID && r.Symbol == cmd.Symbol && r.Kind == "reserve" && r.Version == 1 && r.Status == "applied" &&
			r.CommandDigest == hex.EncodeToString(commandHash[:]) && r.WriterEpoch > 0 && r.WriterEpoch <= id.Generation &&
			(r.Replayed || r.WriterEpoch == id.Generation) &&
			r.EvidenceID == "" && r.IncidentID == "" && r.WindowID == "" && r.RevenueRaw == 0 && r.RecoveredProfitRaw == 0 &&
			r.TreasuryRaw == 0 && r.UnfundedRaw == 0
	case "seal":
		ok = out.Receipt == nil && out.Preparation == nil && out.OrderID == in.OrderID && out.Version == in.Version &&
			(out.Outcome == "RESTING" || out.Outcome == "FILLED")
	case "prepare":
		p := out.Preparation
		terms := struct {
			Version                                  int
			Release, Symbol, BuyerOrder, SellerOrder string
			BuyerFilled, SellerFilled                int64
		}{1, id.ReleaseRef, id.Symbol, candidate.Buyer.ID, candidate.Seller.ID, candidate.Buyer.FillRaw, candidate.Seller.FillRaw}
		key, _ := json.Marshal(terms)
		effect := sha256.Sum256(key)
		ok = p != nil && out.Receipt == nil && out.Outcome == "" && out.OrderID == "" && out.Version == 0 &&
			p.CandidateDigest == hex.EncodeToString(candidateHash[:]) && p.EvidenceID == "own-fill-"+p.CandidateDigest &&
			p.EffectID == "book-"+hex.EncodeToString(effect[:])

	case "assertCurrent":
		p := out.Current
		ok = p != nil && p.CheckpointRef == in.CheckpointRef && p.ReleaseRef == id.ReleaseRef && p.ReleaseEpoch == id.ReleaseEpoch && p.WriterGeneration == id.Generation
	case "readOwnedOrder":
		p := out.OwnedOrder
		ok = p != nil && p.standardV2OwnedReadKey == (standardV2OwnedReadKey{in.CheckpointRef, in.OrderID, in.Account, in.ClientID}) &&
			p.WriterGeneration == id.Generation && validStandardOwnedOrderState(*p)
	case "readPlacement":
		p := out.Placement
		ok = p != nil && p.standardV2OwnedReadKey == (standardV2OwnedReadKey{in.CheckpointRef, in.OrderID, in.Account, in.ClientID}) &&
			p.WriterGeneration == id.Generation && validStandardOwnedPlacementState(*p)
	case "confirmOpening":
		p := out.OpeningConfirmation
		ok = p != nil && out.Receipt == nil && out.Outcome == "" && out.OrderID == "" && out.Version == 0 && out.Preparation == nil &&
			p.CheckpointRef == in.CheckpointRef && p.EffectID == in.EffectID && p.WriterGeneration == id.Generation &&
			recoveryID.MatchString(p.TradeID) && recoveryHex(p.CandidateDigest) && p.EvidenceID == "own-fill-"+p.CandidateDigest
	}
	if !ok || tx.Commit(ctx) != nil {
		return StandardV2OwnedReply{}, ErrStandardV2WriteUnavailable
	}
	return out, nil
}

func validStandardOwnedOrderState(p StandardV2OwnedOrderState) bool {
	if !p.Present {
		return p.Side == "" && p.Status == "" && p.PriceRaw == 0 && p.QtyRaw == 0 && p.FilledRaw == 0 && p.HeldRaw == 0 && p.CreatedNS == 0 && p.Leverage == 0 && p.Version == 0
	}
	if p.Side != "LONG" && p.Side != "SHORT" || p.PriceRaw < 1 || p.QtyRaw < 1 || p.FilledRaw < 0 || p.FilledRaw > p.QtyRaw ||
		p.HeldRaw < 0 || p.CreatedNS < 1 || p.Leverage < 1 || p.Leverage > 100 || p.Version < 1 {
		return false
	}
	switch p.Status {
	case "PENDING", "OPEN":
		return p.FilledRaw == 0 && p.HeldRaw > 0
	case "PARTIALLY_FILLED":
		return p.FilledRaw > 0 && p.FilledRaw < p.QtyRaw && p.HeldRaw > 0
	case "FILLED":
		return p.FilledRaw == p.QtyRaw && p.HeldRaw == 0
	case "CANCELLED":
		return p.FilledRaw < p.QtyRaw && p.HeldRaw == 0
	}
	return false
}
func validStandardOwnedPlacementState(p StandardV2OwnedPlacementState) bool {
	if p.TradeIDs == nil || len(p.TradeIDs) > 256 {
		return false
	}
	if !p.Present {
		return p.Status == "" && p.QtyRaw == 0 && p.FilledRaw == 0 && len(p.TradeIDs) == 0 && p.Version == 0
	}
	if p.QtyRaw < 1 || p.FilledRaw < 0 || p.FilledRaw > p.QtyRaw || p.Version < 1 || int64(len(p.TradeIDs)) != p.Version-1 {
		return false
	}
	seen := make(map[string]bool, len(p.TradeIDs))
	for _, id := range p.TradeIDs {
		if !recoveryID.MatchString(id) || seen[id] {
			return false
		}
		seen[id] = true
	}
	switch p.Status {
	case "OPEN":
		return p.FilledRaw == 0 && len(p.TradeIDs) == 0
	case "PARTIALLY_FILLED":
		return p.FilledRaw > 0 && p.FilledRaw < p.QtyRaw && len(p.TradeIDs) > 0
	case "FILLED":
		return p.FilledRaw == p.QtyRaw && len(p.TradeIDs) > 0
	}
	return false
}
