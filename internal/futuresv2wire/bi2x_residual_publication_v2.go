package futuresv2wire

import (
	"bytes"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"io"
	"math"
	"regexp"
	"strings"
)

// Distinct wire lineage for a future committed BI2X slice or final re-close.
// These verifiers grant no custody, recovery, or publisher role and are not
// mounted. Their caller must independently pin the actual native checkpoint,
// durable receipt and destination. Preview effects are never accepted.
const (
	BI2XResidualSliceV2          = "PARTIAL_SLICE"
	BI2XResidualTerminalV2       = "TERMINAL_RESIDUAL_CLOSE"
	BI2XResidualRecoveryDomainV2 = "BITDX_BI2X_COMMITTED_RESIDUAL_RECOVERY_V2\n"
	BI2XResidualObserverDomainV2 = "BITDX_BI2X_COMMITTED_RESIDUAL_OBSERVER_V2\n"
)

var (
	residualClusterV2 = regexp.MustCompile(`^[A-Za-z0-9_-]{12,80}$`)
	residualTopicV2   = regexp.MustCompile(`^bitdx-v2-execution-bi2x-[a-z0-9][a-z0-9-]{1,74}$`)
)

type BI2XResidualScopeV2 struct {
	ReleaseRef         string `json:"releaseRef"`
	ReleaseEpoch       int64  `json:"releaseEpoch"`
	Symbol             string `json:"symbol"`
	Asset              string `json:"asset"`
	WriterID           string `json:"writerId"`
	WriterGeneration   int64  `json:"writerGeneration"`
	CheckpointRef      string `json:"checkpointRef"`
	CheckpointSequence int64  `json:"checkpointSequence"`
}

type BI2XResidualLegV2 struct {
	LotID           string `json:"lotId"`
	OpeningEffectID string `json:"openingEffectId"`
	VersionFrom     int64  `json:"versionFrom"`
	VersionTo       int64  `json:"versionTo"`
	ChainBefore     string `json:"chainBefore"`
	ChainAfter      string `json:"chainAfter"`
}

type BI2XResidualRecoveryV2 struct {
	Version         int                 `json:"version"`
	Kind            string              `json:"kind"`
	Scope           BI2XResidualScopeV2 `json:"scope"`
	EffectID        string              `json:"effectId"`
	TradeID         string              `json:"tradeId"`
	SignerRef       string              `json:"signerRef"`
	CandidateSHA256 string              `json:"candidateSha256"`
	CommandSHA256   string              `json:"commandSha256"`
	ApprovalSHA256  string              `json:"approvalSha256"`
	ReceiptSHA256   string              `json:"receiptSha256"`
	CashHeadSHA256  string              `json:"cashHeadSha256"`
	Long            BI2XResidualLegV2   `json:"long"`
	Short           BI2XResidualLegV2   `json:"short"`
}

type BI2XResidualObservationV2 struct {
	Version        int                 `json:"version"`
	Scope          BI2XResidualScopeV2 `json:"scope"`
	Kind           string              `json:"kind"`
	EffectID       string              `json:"effectId"`
	TradeID        string              `json:"tradeId"`
	ReceiptSHA256  string              `json:"receiptSha256"`
	EventSHA256    string              `json:"eventSha256"`
	ObserverRef    string              `json:"observerRef"`
	DestinationRef string              `json:"destinationRef"`
	ClusterID      string              `json:"clusterId"`
	Topic          string              `json:"topic"`
	Partition      int                 `json:"partition"`
	Offset         int64               `json:"offset"`
	DispatchNo     int64               `json:"dispatchNo"`
}

type BI2XResidualRecoveryPinsV2 struct {
	Scope         BI2XResidualScopeV2
	SignerRef     string
	SignerKey     ed25519.PublicKey
	ReceiptSHA256 string
}

type BI2XResidualObserverPinsV2 struct {
	Recovery                                      BI2XResidualRecoveryPinsV2
	ObserverRef, DestinationRef, ClusterID, Topic string
	ObserverKey                                   ed25519.PublicKey
	DispatchNo                                    int64
}

func residualHexV2(s string) bool {
	x, e := hex.DecodeString(s)
	return e == nil && len(x) == sha256.Size && s == strings.ToLower(s) && !bytes.Equal(x, make([]byte, sha256.Size))
}

func residualIDV2(id, prefix string) bool {
	return strings.HasPrefix(id, prefix) && residualHexV2(id[len(prefix):])
}

func residualKeyV2(k ed25519.PublicKey) bool {
	return len(k) == ed25519.PublicKeySize && !bytes.Equal(k, make([]byte, ed25519.PublicKeySize))
}

func residualScopeV2(p BI2XResidualScopeV2) bool {
	return p.Symbol == "BI2X-BI2XUSD" && p.Asset == "BI2XUSD" &&
		validID.MatchString(p.ReleaseRef) && p.ReleaseEpoch > 0 && validID.MatchString(p.WriterID) &&
		p.WriterGeneration > 0 && validID.MatchString(p.CheckpointRef) && p.CheckpointSequence > 0
}

func residualScopeLegV2(l BI2XResidualLegV2, terminal bool) bool {
	return validID.MatchString(l.LotID) && residualIDV2(l.OpeningEffectID, "book-") &&
		l.VersionFrom > 0 && l.VersionFrom < math.MaxInt64 && l.VersionTo == l.VersionFrom+1 &&
		(!terminal || l.VersionFrom >= 2) &&
		residualHexV2(l.ChainBefore) && residualHexV2(l.ChainAfter) && l.ChainBefore != l.ChainAfter
}

// Exact canonical bytes eliminate omitted, duplicated, appended and alternate
// JSON encodings from the signed contract. All wire identifiers are ASCII.
func residualCanonicalDecodeV2(raw []byte, out any) bool {
	if len(raw) == 0 || len(raw) > 8192 {
		return false
	}
	d := json.NewDecoder(bytes.NewReader(raw))
	d.DisallowUnknownFields()
	if d.Decode(out) != nil || d.Decode(new(any)) != io.EOF {
		return false
	}
	canonical, e := json.Marshal(out)
	return e == nil && bytes.Equal(raw, canonical)
}

// VerifyBI2XResidualRecoveryV2 verifies the independent signature over a
// typed committed receipt plus exact, pre-established native recovery context.
// It does not create that context, sign anything or infer a durable receipt
// from the caller's bytes. No preview, unsigned observation or legacy effect
// is accepted as this new proof.
func VerifyBI2XResidualRecoveryV2(raw, sig []byte, p BI2XResidualRecoveryPinsV2) (BI2XResidualRecoveryV2, error) {
	var v BI2XResidualRecoveryV2
	if len(sig) != ed25519.SignatureSize || !residualKeyV2(p.SignerKey) ||
		!residualScopeV2(p.Scope) || !validID.MatchString(p.SignerRef) || !residualHexV2(p.ReceiptSHA256) ||
		!residualCanonicalDecodeV2(raw, &v) || v.Version != 2 || v.Scope != p.Scope || v.SignerRef != p.SignerRef ||
		v.ReceiptSHA256 != p.ReceiptSHA256 || !validID.MatchString(v.TradeID) {
		return BI2XResidualRecoveryV2{}, ErrInvalid
	}
	terminal := v.Kind == BI2XResidualTerminalV2
	if (!terminal && (v.Kind != BI2XResidualSliceV2 || !residualIDV2(v.EffectID, "partial-posted-"))) ||
		(terminal && !residualIDV2(v.EffectID, "residual-close-")) ||
		!residualHexV2(v.CandidateSHA256) || !residualHexV2(v.CommandSHA256) ||
		!residualHexV2(v.ApprovalSHA256) || !residualHexV2(v.CashHeadSHA256) ||
		!residualScopeLegV2(v.Long, terminal) || !residualScopeLegV2(v.Short, terminal) ||
		v.Long.LotID == v.Short.LotID || v.Long.ChainAfter == v.Short.ChainAfter {
		return BI2XResidualRecoveryV2{}, ErrInvalid
	}
	if !ed25519.Verify(p.SignerKey, append([]byte(BI2XResidualRecoveryDomainV2), raw...), sig) {
		return BI2XResidualRecoveryV2{}, ErrConflict
	}
	return v, nil
}

// VerifyBI2XResidualObservationV2 connects the signed committed event to a
// distinct pinned observer and an exact dispatched destination. The caller
// persists one receipt by logical effect identity; the function does not
// touch the broker, choose an offset, or accept an ordinary broker ACK.
func VerifyBI2XResidualObservationV2(raw, sig, observed, observedSignature []byte, p BI2XResidualObserverPinsV2) (BI2XResidualObservationV2, error) {
	var o BI2XResidualObservationV2
	v, e := VerifyBI2XResidualRecoveryV2(raw, sig, p.Recovery)
	if e != nil {
		return o, e
	}
	h := sha256.Sum256(raw)
	if !residualKeyV2(p.ObserverKey) || bytes.Equal(p.Recovery.SignerKey, p.ObserverKey) ||
		!validID.MatchString(p.ObserverRef) || p.ObserverRef == p.Recovery.SignerRef ||
		!validID.MatchString(p.DestinationRef) || !residualClusterV2.MatchString(p.ClusterID) || !residualTopicV2.MatchString(p.Topic) ||
		p.DispatchNo < 1 || p.DispatchNo > 999999999999999999 || len(observedSignature) != ed25519.SignatureSize ||
		!residualCanonicalDecodeV2(observed, &o) || o.Version != 2 || o.Scope != v.Scope || o.Kind != v.Kind ||
		o.EffectID != v.EffectID || o.TradeID != v.TradeID || o.ReceiptSHA256 != v.ReceiptSHA256 ||
		o.EventSHA256 != hex.EncodeToString(h[:]) || o.ObserverRef != p.ObserverRef ||
		o.DestinationRef != p.DestinationRef || o.ClusterID != p.ClusterID || o.Topic != p.Topic ||
		o.Partition != 0 || o.Offset < 0 || o.Offset > 999999999999999999 || o.DispatchNo != p.DispatchNo {
		return BI2XResidualObservationV2{}, ErrInvalid
	}
	if !ed25519.Verify(p.ObserverKey, append([]byte(BI2XResidualObserverDomainV2), observed...), observedSignature) {
		return BI2XResidualObservationV2{}, ErrConflict
	}
	return o, nil
}
