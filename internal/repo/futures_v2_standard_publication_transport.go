package repo

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"math"
	"regexp"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

const (
	StandardV2PublicationRole = "bitdx_futures_v2_publication_caller"
	standardV2PublicationProc = "bitdx_v2_authority.dispatch_ordinary_publication_v1(text,bigint,text,text,bigint,bytea,text,bigint,text,bytea,text,bytea)"
)

var publicationExternalRef = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9_.:-]{0,199}$`)

type StandardV2PublicationIdentity struct {
	Symbol, ReleaseRef, Destination, GrantToken string
	ReleaseEpoch, GrantEpoch                    int64
}

type StandardV2PublicationRequest struct {
	Operation             string `json:"operation"`
	Symbol                string `json:"symbol"`
	DispatchNo            int64  `json:"dispatchNo,omitempty"`
	EffectID              string `json:"effectId,omitempty"`
	EventDigest           string `json:"eventDigest,omitempty"`
	DestinationReceiptRef string `json:"destinationReceiptRef,omitempty"`
	AttestationDigest     string `json:"attestationDigest,omitempty"`
}

type StandardV2PublicationReply struct {
	Cursor                *int64 `json:"cursor,omitempty"`
	Destination           string `json:"destination,omitempty"`
	DispatchNo            int64  `json:"dispatchNo,omitempty"`
	EffectID              string `json:"effectId,omitempty"`
	EventHex              string `json:"eventHex,omitempty"`
	EventDigest           string `json:"eventDigest,omitempty"`
	Status                string `json:"status,omitempty"`
	DestinationReceiptRef string `json:"destinationReceiptRef,omitempty"`
	GrantEpoch            int64  `json:"grantEpoch,omitempty"`
	Replayed              *bool  `json:"replayed,omitempty"`
}

type standardV2PublicationEvent struct {
	Version             int    `json:"version"`
	Kind                string `json:"kind"`
	ReleaseRef          string `json:"releaseRef"`
	ReleaseEpoch        int64  `json:"releaseEpoch"`
	Symbol              string `json:"symbol"`
	Destination         string `json:"destination"`
	EffectID            string `json:"effectId"`
	EvidenceID          string `json:"evidenceId"`
	TradeID             string `json:"tradeId"`
	CandidateDigest     string `json:"candidateDigest"`
	WalletCommandDigest string `json:"walletCommandDigest"`
	ExecutedAt          string `json:"executedAt"`
	WalletWriter        string `json:"walletWriter"`
	WalletWriterEpoch   int64  `json:"walletWriterEpoch"`
}

type StandardV2PublicationAuthority struct {
	client *standardV2AuthorityClient
}

func NewStandardV2PublicationAuthority(ctx context.Context, dsn string, scope StandardV2WriteScope) (*StandardV2PublicationAuthority, error) {
	c, e := newStandardV2AuthorityClient(ctx, dsn, scope, StandardV2PublicationRole, "publication", standardV2PublicationProc)
	if e != nil {
		return nil, e
	}
	return &StandardV2PublicationAuthority{client: c}, nil
}

func (s *StandardV2PublicationAuthority) Close() { s.client.pool.Close() }

// Check verifies the least-privilege catalog, not any publisher grant,
// delivery verifier or broker. Active scope is checked on every operation.
func (s *StandardV2PublicationAuthority) Check(ctx context.Context) error {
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

func publicationEffect(v string) bool {
	return (strings.HasPrefix(v, "book-") && recoveryHex(strings.TrimPrefix(v, "book-"))) ||
		(strings.HasPrefix(v, "close-") && recoveryHex(strings.TrimPrefix(v, "close-")))
}

func (s *StandardV2PublicationAuthority) Dispatch(ctx context.Context, id StandardV2PublicationIdentity, in StandardV2PublicationRequest) (StandardV2PublicationReply, error) {
	var out StandardV2PublicationReply
	if s == nil || id.ReleaseRef != s.client.release || id.ReleaseEpoch != s.client.epoch || id.Symbol != in.Symbol ||
		!s.client.symbols[in.Symbol] || !recoveryID.MatchString(id.Destination) || id.GrantEpoch < 1 ||
		!standardV2WriterLeaseToken.MatchString(id.GrantToken) {
		return out, ErrStandardV2WriteInvalid
	}
	var dispatchNo, effect, ref any
	var eventHash, attestHash []byte
	switch in.Operation {
	case "read":
		if in.DispatchNo != 0 || in.EffectID != "" || in.EventDigest != "" || in.DestinationReceiptRef != "" || in.AttestationDigest != "" {
			return out, ErrStandardV2WriteInvalid
		}
	case "ack":
		if in.DispatchNo < 1 || !publicationEffect(in.EffectID) || !publicationExternalRef.MatchString(in.DestinationReceiptRef) ||
			!recoveryHex(in.EventDigest) || !recoveryHex(in.AttestationDigest) {
			return out, ErrStandardV2WriteInvalid
		}
		dispatchNo, effect, ref = in.DispatchNo, in.EffectID, in.DestinationReceiptRef
		eventHash, _ = hex.DecodeString(in.EventDigest)
		attestHash, _ = hex.DecodeString(in.AttestationDigest)
	default:
		return out, ErrStandardV2WriteInvalid
	}
	ctx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, s.client.pool, s.client.role, s.client.proc, pgx.ReadWrite)
	if e != nil {
		return out, e
	}
	defer tx.Rollback(ctx)
	token := sha256.Sum256([]byte(id.GrantToken))
	var raw []byte
	query := `SELECT bitdx_v2_authority.dispatch_ordinary_publication_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12)`
	if s.client.role == BI2XHeldPublicationRole && s.client.proc == bi2xHeldPublicationProc {
		query = `SELECT bitdx_v2_authority.dispatch_ordinary_bi2x_held_publication_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12)`
	}
	e = tx.QueryRow(ctx, query,
		id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.Destination, id.GrantEpoch, token[:],
		in.Operation, dispatchNo, effect, eventHash, ref, attestHash).Scan(&raw)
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
	if len(raw) == 0 || len(raw) > 36<<10 || !decodeCanonicalRecovery(raw, &out) || !verifyPublicationResult(id, in, out) || tx.Commit(ctx) != nil {
		return StandardV2PublicationReply{}, ErrStandardV2WriteUnavailable
	}
	return out, nil
}

func verifyPublicationResult(id StandardV2PublicationIdentity, in StandardV2PublicationRequest, out StandardV2PublicationReply) bool {
	if in.Operation == "ack" {
		return out.Cursor == nil && out.Destination == "" && out.DispatchNo == in.DispatchNo && out.EventHex == "" &&
			out.EffectID == in.EffectID && out.EventDigest == in.EventDigest && out.Status == "attestation-recorded" &&
			out.DestinationReceiptRef == in.DestinationReceiptRef && out.Replayed != nil &&
			out.GrantEpoch > 0 && out.GrantEpoch <= id.GrantEpoch && (*out.Replayed || out.GrantEpoch == id.GrantEpoch)
	}
	if in.Operation != "read" || out.Cursor == nil || *out.Cursor < 0 || out.Destination != id.Destination || out.Status != "" ||
		out.DestinationReceiptRef != "" || out.GrantEpoch != 0 || out.Replayed != nil {
		return false
	}
	if out.DispatchNo == 0 {
		return out.EffectID == "" && out.EventHex == "" && out.EventDigest == ""
	}
	if *out.Cursor == math.MaxInt64 || out.DispatchNo != *out.Cursor+1 || !publicationEffect(out.EffectID) ||
		!recoveryHex(out.EventDigest) || len(out.EventHex) == 0 || len(out.EventHex) > 32<<10 {
		return false
	}
	wire, e := hex.DecodeString(out.EventHex)
	hash := sha256.Sum256(wire)
	var v standardV2PublicationEvent
	if e != nil || hex.EncodeToString(wire) != out.EventHex || hex.EncodeToString(hash[:]) != out.EventDigest ||
		!decodeCanonicalRecovery(wire, &v) || v.Version != 1 || v.ReleaseRef != id.ReleaseRef ||
		v.ReleaseEpoch != id.ReleaseEpoch || v.Symbol != id.Symbol || v.Destination != id.Destination || v.EffectID != out.EffectID ||
		!recoveryID.MatchString(v.EvidenceID) || !recoveryID.MatchString(v.TradeID) || !recoveryHex(v.CandidateDigest) ||
		!recoveryHex(v.WalletCommandDigest) || !recoveryID.MatchString(v.WalletWriter) || v.WalletWriterEpoch < 1 {
		return false
	}
	switch v.Kind {
	case "owned-opening-receipt":
		if !strings.HasPrefix(v.EffectID, "book-") {
			return false
		}
	case "owned-closing-receipt":
		if !strings.HasPrefix(v.EffectID, "close-") || v.EvidenceID != "approved-close-"+v.CandidateDigest || !canonicalCloseTime(v.ExecutedAt) {
			return false
		}
	default:
		return false
	}
	_, e = time.Parse(time.RFC3339Nano, v.ExecutedAt)
	return e == nil
}
