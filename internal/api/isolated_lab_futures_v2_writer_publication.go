//go:build bitdx_isolated_lab

package api

import (
	"context"
	"errors"
	"net/http"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
)

const FuturesV2WriterPublicationPath = "/internal/v2/futures/publication"

type FuturesV2WriterPublicationStore interface {
	ConsumeWriterPublication(context.Context, w.WriterPublicationRequest) (w.WriterPublicationOutcome, error)
}

// This private, loopback-only lab connector records one durable publication
// row, not an external socket acknowledgement or an external publisher.
func RegisterFuturesV2WriterPublication(mux *http.ServeMux, store FuturesV2WriterPublicationStore, secret, symbol string) error {
	if store == nil || (w.WriterLeaseRequest{Action: "acquire", Symbol: symbol, Owner: "lab", TTLMillis: w.MinWriterLeaseMillis}).Validate() != nil {
		return errors.New("invalid isolated writer publication scope")
	}
	return registerFuturesV2Wallet(mux, FuturesV2WriterPublicationPath, secret,
		func(ctx context.Context, q w.WriterPublicationRequest) (w.WriterPublicationOutcome, error) {
			if e := q.Validate(); e != nil || q.Symbol != symbol {
				return w.WriterPublicationOutcome{}, w.ErrInvalid
			}
			o, e := store.ConsumeWriterPublication(ctx, q)
			if e != nil {
				return w.WriterPublicationOutcome{}, e
			}
			if e = o.Validate(q); e != nil {
				return w.WriterPublicationOutcome{}, e
			}
			return o, nil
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
