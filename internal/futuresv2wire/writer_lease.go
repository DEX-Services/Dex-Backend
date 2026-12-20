//go:build bitdx_isolated_lab

package futuresv2wire

import (
	"context"
	"regexp"
	"time"
)

const (
	WriterOwnerHeader            = "X-BitDx-Writer"
	WriterLeaseTokenHeader       = "X-BitDx-Lease-Token"
	WriterEpochHeader            = "X-BitDx-Writer-Epoch"
	MinWriterLeaseMillis   int64 = 250
	MaxWriterLeaseMillis   int64 = 15_000
)

var writerOwner = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9:_-]{0,100}$`)
var writerToken = regexp.MustCompile(`^[0-9a-f]{64}$`)

type WriterLeaseProof struct {
	Owner      string
	LeaseToken string
	Epoch      int64
}

func (p WriterLeaseProof) Valid() bool {
	return writerOwner.MatchString(p.Owner) && writerToken.MatchString(p.LeaseToken) && p.Epoch > 0
}

type WriterLeaseRequest struct {
	Action     string `json:"action"`
	Symbol     string `json:"symbol"`
	Owner      string `json:"owner"`
	TTLMillis  int64  `json:"ttlMillis"`
	Epoch      int64  `json:"epoch,omitempty"`
	LeaseToken string `json:"leaseToken,omitempty"`
}

func (q WriterLeaseRequest) Validate() error {
	if !validSymbol.MatchString(q.Symbol) || !writerOwner.MatchString(q.Owner) ||
		q.TTLMillis < MinWriterLeaseMillis || q.TTLMillis > MaxWriterLeaseMillis {
		return ErrInvalid
	}
	if q.Action == "acquire" && q.Epoch == 0 && q.LeaseToken == "" {
		return nil
	}
	if q.Action == "renew" && (WriterLeaseProof{q.Owner, q.LeaseToken, q.Epoch}).Valid() {
		return nil
	}
	return ErrInvalid
}

type WriterLeaseGrant struct {
	Symbol     string    `json:"symbol"`
	Owner      string    `json:"owner"`
	Epoch      int64     `json:"epoch"`
	LeaseToken string    `json:"leaseToken"`
	ExpiresAt  time.Time `json:"expiresAt"`
}

type writerLeaseProofKey struct{}

func WithWriterLeaseProof(ctx context.Context, p WriterLeaseProof) context.Context {
	return context.WithValue(ctx, writerLeaseProofKey{}, p)
}
func WriterLeaseProofFrom(ctx context.Context) (WriterLeaseProof, bool) {
	p, ok := ctx.Value(writerLeaseProofKey{}).(WriterLeaseProof)
	return p, ok
}
