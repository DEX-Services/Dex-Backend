//go:build bitdx_isolated_lab

package api

import (
	"context"
	"errors"
	"net/http"
	"strconv"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
)

const FuturesV2WriterLeasePath = "/internal/v2/futures/writer-lease"

type FuturesV2WriterLeaseStore interface {
	UpdateWriterLease(context.Context, w.WriterLeaseRequest) (w.WriterLeaseGrant, error)
}

// RegisterFuturesV2WriterLease is explicit private loopback-only synthetic
// harness provisioning. Caller names are audit labels, not proof of authority.
func RegisterFuturesV2WriterLease(mux *http.ServeMux, store FuturesV2WriterLeaseStore, secret, symbol string) error {
	if store == nil || (w.WriterLeaseRequest{Action: "acquire", Symbol: symbol, Owner: "lab", TTLMillis: w.MinWriterLeaseMillis}).Validate() != nil {
		return errors.New("invalid isolated writer lease scope")
	}
	return registerFuturesV2Wallet(mux, FuturesV2WriterLeasePath, secret,
		func(ctx context.Context, q w.WriterLeaseRequest) (w.WriterLeaseGrant, error) {
			if q.Validate() != nil || q.Symbol != symbol {
				return w.WriterLeaseGrant{}, w.ErrInvalid
			}
			g, e := store.UpdateWriterLease(ctx, q)
			if e != nil {
				return w.WriterLeaseGrant{}, e
			}
			p := w.WriterLeaseProof{Owner: g.Owner, Epoch: g.Epoch, LeaseToken: g.LeaseToken}
			if !p.Valid() || g.Symbol != q.Symbol || g.Owner != q.Owner || g.ExpiresAt.IsZero() ||
				(q.Action == "renew" && (g.Epoch != q.Epoch || g.LeaseToken != q.LeaseToken)) {
				return w.WriterLeaseGrant{}, w.ErrUnavailable
			}
			return g, nil
		}, func(err error) FuturesV2ErrorKind {
			switch {
			case errors.Is(err, w.ErrInvalid):
				return FuturesV2Invalid
			case errors.Is(err, w.ErrConflict):
				return FuturesV2Conflict
			default:
				return FuturesV2Unavailable
			}
		})
}

func futuresV2WriterHeaders(r *http.Request) (w.WriterLeaseProof, bool, error) {
	var p w.WriterLeaseProof
	owner, token, epoch := r.Header.Values(w.WriterOwnerHeader), r.Header.Values(w.WriterLeaseTokenHeader), r.Header.Values(w.WriterEpochHeader)
	if len(owner)+len(token)+len(epoch) == 0 {
		return p, false, nil
	}
	if len(owner) != 1 || len(token) != 1 || len(epoch) != 1 {
		return p, false, w.ErrInvalid
	}
	v, e := strconv.ParseInt(epoch[0], 10, 64)
	if e != nil || strconv.FormatInt(v, 10) != epoch[0] {
		return p, false, w.ErrInvalid
	}
	p = w.WriterLeaseProof{Owner: owner[0], LeaseToken: token[0], Epoch: v}
	if !p.Valid() {
		return w.WriterLeaseProof{}, false, w.ErrInvalid
	}
	return p, true, nil
}
