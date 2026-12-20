//go:build bitdx_isolated_lab

package futuresv2wire

type WriterPublicationRequest struct {
	Symbol     string `json:"symbol"`
	EffectID   string `json:"effectId"`
	EvidenceID string `json:"evidenceId"`
}

func (q WriterPublicationRequest) Validate() error {
	if !validSymbol.MatchString(q.Symbol) || !validID.MatchString(q.EffectID) ||
		!validID.MatchString(q.EvidenceID) {
		return ErrInvalid
	}
	return nil
}

type WriterPublicationOutcome struct {
	Symbol         string `json:"symbol"`
	EffectID       string `json:"effectId"`
	EvidenceID     string `json:"evidenceId"`
	CommandHash    string `json:"commandHash"`
	CommittedEpoch int64  `json:"committedEpoch"`
	PublishedEpoch int64  `json:"publishedEpoch"`
	Replayed       bool   `json:"replayed"`
}

func (o WriterPublicationOutcome) Validate(q WriterPublicationRequest) error {
	if o.Symbol != q.Symbol || o.EffectID != q.EffectID || o.EvidenceID != q.EvidenceID ||
		o.CommittedEpoch < 1 || o.PublishedEpoch < o.CommittedEpoch || !writerToken.MatchString(o.CommandHash) {
		return ErrUnavailable
	}
	return nil
}
