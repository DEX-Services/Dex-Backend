package repo

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"math"
	"math/big"
	"regexp"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

const (
	StandardV3AtomicExitRole = "bitdx_futures_v2_atomic_exit_executor"
	standardV3AtomicExitProc = "bitdx_v2_authority.execute_atomic_v3_exit_v1(text,bigint,text,text,bigint,bytea,bytea,bytea,text,bytea,bytea,bytea)"
	StandardV3AtomicExitMode = "ATOMIC_EXIT_V3"
)

// Exact canonical ordered JSON for the separately admitted exit action.
// A whole close is NOT an opening order intent or a sequential GTC trade.
type AtomicV3ExitLeg struct {
	OwnerID          string `json:"ownerId"`
	OrderID          string `json:"orderId"`
	LotID            string `json:"lotId"`
	Side             string `json:"side"`
	Version          int64  `json:"version"`
	QtyRaw           int64  `json:"qtyRaw"`
	RiskRaw          int64  `json:"riskRaw"`
	FeeRaw           int64  `json:"feeRaw"`
	EntryNotionalRaw int64  `json:"entryNotionalRaw"`
	CustodyRef       string `json:"custodyRef"`
	CustodyVersion   int64  `json:"custodyVersion"`
	CustodySHA256    string `json:"custodySha256"`
	PolicyRef        string `json:"policyRef"`
	PolicySHA256     string `json:"policySha256"`
	InstructionRef   string `json:"instructionRef"`
	LimitRaw         int64  `json:"limitRaw"`
}
type AtomicV3ExitClearing struct {
	OwnerID       string `json:"ownerId"`
	CustodyRef    string `json:"custodyRef"`
	Version       int64  `json:"version"`
	CustodySHA256 string `json:"custodySha256"`
	FundedRaw     int64  `json:"fundedRaw"`
	PrincipalRaw  int64  `json:"principalRaw"`
	SurplusRaw    int64  `json:"surplusRaw"`
}
type AtomicV3ExitPlan struct {
	Version             int                   `json:"version"`
	ActionRef           string                `json:"actionRef"`
	EffectID            string                `json:"effectId"`
	Kind                string                `json:"kind"`
	ReleaseRef          string                `json:"releaseRef"`
	ReleaseEpoch        int64                 `json:"releaseEpoch"`
	Symbol              string                `json:"symbol"`
	WriterID            string                `json:"writerId"`
	WriterGeneration    int64                 `json:"writerGeneration"`
	ApprovalRef         string                `json:"approvalRef"`
	ApprovalSHA256      string                `json:"approvalSha256"`
	CheckpointRef       string                `json:"checkpointRef"`
	SourceSequence      int64                 `json:"sourceSequence"`
	BookSequence        int64                 `json:"bookSequence"`
	SourceSHA256        string                `json:"sourceSha256"`
	BookSHA256          string                `json:"bookSha256"`
	ObservedUnix        int64                 `json:"observedUnix"`
	ExpiresUnix         int64                 `json:"expiresUnix"`
	First               AtomicV3ExitLeg       `json:"first"`
	Second              *AtomicV3ExitLeg      `json:"second"`
	Clearing            *AtomicV3ExitClearing `json:"clearing"`
	PriceRaw            int64                 `json:"priceRaw"`
	MakerSide           string                `json:"makerSide"`
	TradeID             string                `json:"tradeId"`
	MatchEvidenceRef    string                `json:"matchEvidenceRef"`
	MatchEvidenceSHA256 string                `json:"matchEvidenceSha256"`
	CloseQtyRaw         int64                 `json:"closeQtyRaw,omitempty"` // Nonfinal paired partial only. Old canonical whole/cancel bytes unchanged.
}

func atomicV3ExitDigest(s string) bool {
	if len(s) != 64 || s != strings.ToLower(s) {
		return false
	}
	_, err := hex.DecodeString(s)
	return err == nil
}

var atomicV3ExitIDPattern = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$`)

func atomicV3ExitID(s string) bool { return atomicV3ExitIDPattern.MatchString(s) }
func atomicV3ExitSymbol(s string) bool {
	switch s {
	case "BTC-BI2XUSD", "ETH-BI2XUSD", "AVAX-BI2XUSD", "LINK-BI2XUSD", "SOL-BI2XUSD", "DOGE-BI2XUSD", "TAO-BI2XUSD", "ADA-BI2XUSD", "XRP-BI2XUSD":
		return true
	}
	return false
}
func atomicV3ExitValidLeg(l AtomicV3ExitLeg) bool {
	return atomicV3ExitID(l.OwnerID) && atomicV3ExitID(l.OrderID) && (l.Side == "LONG" || l.Side == "SHORT") && l.Version > 0 && l.Version < math.MaxInt64 && l.QtyRaw > 0 && l.RiskRaw > 0 && l.FeeRaw >= 0 && l.FeeRaw <= math.MaxInt64-l.RiskRaw &&
		atomicV3ExitID(l.CustodyRef) && l.CustodyVersion > 0 && l.CustodyVersion < math.MaxInt64 && atomicV3ExitDigest(l.CustodySHA256) && atomicV3ExitID(l.PolicyRef) && atomicV3ExitDigest(l.PolicySHA256)
}

// Encoding only; independently signed authority and actual native CAS are
// checked by the protected role. No client self-approval.
func EncodeAtomicV3ExitPlan(p AtomicV3ExitPlan) ([]byte, error) {
	if p.Version != 3 || !atomicV3ExitID(p.ActionRef) || !atomicV3ExitID(p.EffectID) || !strings.HasPrefix(p.ActionRef, "exit-") || !strings.HasPrefix(p.EffectID, "exit-") ||
		!atomicV3ExitID(p.ReleaseRef) || p.ReleaseEpoch < 1 || !atomicV3ExitSymbol(p.Symbol) || !standardV2WriterID.MatchString(p.WriterID) || p.WriterGeneration < 1 ||
		!atomicV3ExitID(p.ApprovalRef) || !atomicV3ExitDigest(p.ApprovalSHA256) || !atomicV3ExitID(p.CheckpointRef) || p.SourceSequence < 1 || p.BookSequence < 1 ||
		!atomicV3ExitDigest(p.SourceSHA256) || !atomicV3ExitDigest(p.BookSHA256) || p.ObservedUnix < 1 || p.ExpiresUnix <= p.ObservedUnix || p.ExpiresUnix > 999999999999 || !atomicV3ExitValidLeg(p.First) {
		return nil, ErrStandardV2WriteInvalid
	}
	switch p.Kind {
	case "CANCEL":
		if p.CloseQtyRaw != 0 || p.Second != nil || p.Clearing != nil || p.PriceRaw != 0 || p.MakerSide != "" || p.TradeID != "" || p.MatchEvidenceRef != "" || p.MatchEvidenceSHA256 != "" || p.First.LotID != "" || p.First.EntryNotionalRaw != 0 || p.First.InstructionRef != "" || p.First.LimitRaw != 0 {
			return nil, ErrStandardV2WriteInvalid
		}
	case "WHOLE_PAIRED_CLOSE", "PARTIAL_PAIRED_CLOSE":
		if p.Second == nil || p.Clearing == nil || !atomicV3ExitValidLeg(*p.Second) || p.First.Side != "LONG" || p.Second.Side != "SHORT" ||
			p.First.OwnerID == p.Second.OwnerID || p.First.OrderID == p.Second.OrderID || p.First.QtyRaw != p.Second.QtyRaw || !atomicV3ExitID(p.First.LotID) || !atomicV3ExitID(p.Second.LotID) || p.First.LotID == p.Second.LotID ||
			p.First.EntryNotionalRaw <= 0 || p.Second.EntryNotionalRaw <= 0 || !atomicV3ExitID(p.First.InstructionRef) || !atomicV3ExitID(p.Second.InstructionRef) || p.First.InstructionRef == p.Second.InstructionRef ||
			p.PriceRaw <= 0 || p.First.LimitRaw <= 0 || p.Second.LimitRaw <= 0 || p.First.LimitRaw > p.PriceRaw || p.Second.LimitRaw < p.PriceRaw || !atomicV3ExitID(p.TradeID) || !atomicV3ExitID(p.MatchEvidenceRef) || !atomicV3ExitDigest(p.MatchEvidenceSHA256) ||
			(p.MakerSide != "LONG" && p.MakerSide != "SHORT") || (p.MakerSide == "LONG" && p.First.LimitRaw != p.PriceRaw) || (p.MakerSide == "SHORT" && p.Second.LimitRaw != p.PriceRaw) {
			return nil, ErrStandardV2WriteInvalid
		}
		if p.Kind == "WHOLE_PAIRED_CLOSE" && p.CloseQtyRaw != 0 {
			return nil, ErrStandardV2WriteInvalid
		}
		if p.Kind == "PARTIAL_PAIRED_CLOSE" {
			if _, _, _, ok := atomicV3ExitAllocatedLegs(p); !ok {
				return nil, ErrStandardV2WriteInvalid
			}
		}
		c := p.Clearing
		if !atomicV3ExitID(c.OwnerID) || c.OwnerID == p.First.OwnerID || c.OwnerID == p.Second.OwnerID || !atomicV3ExitID(c.CustodyRef) || c.CustodyRef == p.First.CustodyRef || c.CustodyRef == p.Second.CustodyRef ||
			c.Version < 1 || c.Version == math.MaxInt64 || !atomicV3ExitDigest(c.CustodySHA256) || c.FundedRaw <= 0 || c.PrincipalRaw < 0 || c.PrincipalRaw > c.FundedRaw || c.SurplusRaw < 0 ||
			c.SurplusRaw > math.MaxInt64-c.PrincipalRaw || (c.SurplusRaw > 0 && c.PrincipalRaw != c.FundedRaw) {
			return nil, ErrStandardV2WriteInvalid
		}
	default:
		return nil, ErrStandardV2WriteInvalid
	}
	raw, e := json.Marshal(p)
	if e != nil || len(raw) > 16384 {
		return nil, ErrStandardV2WriteInvalid
	}
	return raw, nil
}

// The original stored response is PostgreSQL's exact UTF8 JSONB text,
// not a re-marshaled substitute. Fields represent native atom arithmetic.
type AtomicV3ExitReceipt struct {
	Version            int                          `json:"version"`
	Kind               string                       `json:"kind"`
	ActionRef          string                       `json:"actionRef"`
	EffectID           string                       `json:"effectId"`
	PlanSHA256         string                       `json:"planSha256"`
	Status             string                       `json:"status"`
	WriterGeneration   int64                        `json:"writerGeneration"`
	DecisionUnix       int64                        `json:"decisionUnix"`
	QtyRaw             int64                        `json:"qtyRaw"`
	CanceledOrderID    string                       `json:"canceledOrderId"`
	CanceledVersion    int64                        `json:"canceledVersion"`
	CancelHeldReleased int64                        `json:"cancelHeldReleased"`
	LongLotID          string                       `json:"longLotId"`
	ShortLotID         string                       `json:"shortLotId"`
	TradeID            string                       `json:"tradeId"`
	LongPnLRaw         int64                        `json:"longPnlRaw"`
	ShortPnLRaw        int64                        `json:"shortPnlRaw"`
	LongHeldReleased   int64                        `json:"longHeldReleased"`
	ShortHeldReleased  int64                        `json:"shortHeldReleased"`
	PoolPrincipalAfter int64                        `json:"poolPrincipalAfter"`
	PoolSurplusAfter   int64                        `json:"poolSurplusAfter"`
	PoolVersionAfter   int64                        `json:"poolVersionAfter"`
	ExecutionFeeRaw    int64                        `json:"executionFeeRaw"`
	Slice              *AtomicV3PartialSliceReceipt `json:"slice,omitempty"`
}
type AtomicV3PartialLegReceipt struct {
	LotVersionBefore int64 `json:"lotVersionBefore"`
	LotVersionAfter  int64 `json:"lotVersionAfter"`
	QuantityBefore   int64 `json:"quantityBefore"`
	QuantityClosed   int64 `json:"quantityClosed"`
	QuantityAfter    int64 `json:"quantityAfter"`
	BasisBefore      int64 `json:"basisBefore"`
	BasisReleased    int64 `json:"basisReleased"`
	BasisAfter       int64 `json:"basisAfter"`
	RiskBefore       int64 `json:"riskBefore"`
	RiskReleased     int64 `json:"riskReleased"`
	RiskAfter        int64 `json:"riskAfter"`
	FeeBefore        int64 `json:"feeBefore"`
	FeeReleased      int64 `json:"feeReleased"`
	FeeAfter         int64 `json:"feeAfter"`
}
type AtomicV3PartialSliceReceipt struct {
	Long  AtomicV3PartialLegReceipt `json:"long"`
	Short AtomicV3PartialLegReceipt `json:"short"`
}

// Existing tagged lab allocation, not its old custody authority: exact
// proportional floor from CURRENT residual, never original-price
// recomputation. Final whole-close takes all of the stored residue.
func atomicV3PartialAllocation(l AtomicV3ExitLeg, q int64) (AtomicV3ExitLeg, AtomicV3PartialLegReceipt, bool) {
	var proof AtomicV3PartialLegReceipt
	if q <= 0 || q >= l.QtyRaw || l.Version == math.MaxInt64 || l.EntryNotionalRaw <= 0 || l.RiskRaw <= 0 || l.FeeRaw < 0 {
		return l, proof, false
	}
	r := l
	floor := func(v int64) int64 {
		return new(big.Int).Quo(new(big.Int).Mul(big.NewInt(v), big.NewInt(q)), big.NewInt(l.QtyRaw)).Int64()
	}
	r.QtyRaw = q
	r.EntryNotionalRaw = floor(l.EntryNotionalRaw)
	r.RiskRaw = floor(l.RiskRaw)
	r.FeeRaw = floor(l.FeeRaw)
	if r.EntryNotionalRaw <= 0 || r.EntryNotionalRaw >= l.EntryNotionalRaw || r.RiskRaw <= 0 || r.RiskRaw >= l.RiskRaw || r.FeeRaw < 0 || r.FeeRaw > l.FeeRaw {
		return l, proof, false
	}
	proof = AtomicV3PartialLegReceipt{l.Version, l.Version + 1, l.QtyRaw, q, l.QtyRaw - q, l.EntryNotionalRaw, r.EntryNotionalRaw, l.EntryNotionalRaw - r.EntryNotionalRaw, l.RiskRaw, r.RiskRaw, l.RiskRaw - r.RiskRaw, l.FeeRaw, r.FeeRaw, l.FeeRaw - r.FeeRaw}
	return r, proof, true
}
func atomicV3ExitAllocatedLegs(p AtomicV3ExitPlan) (AtomicV3ExitLeg, AtomicV3ExitLeg, *AtomicV3PartialSliceReceipt, bool) {
	var zero AtomicV3ExitLeg
	if p.Second == nil || p.Clearing == nil || p.First.QtyRaw != p.Second.QtyRaw {
		return zero, zero, nil, false
	}
	if p.Kind == "WHOLE_PAIRED_CLOSE" && p.CloseQtyRaw == 0 {
		return p.First, *p.Second, nil, true
	}
	if p.Kind != "PARTIAL_PAIRED_CLOSE" {
		return zero, zero, nil, false
	}
	a, ap, ok := atomicV3PartialAllocation(p.First, p.CloseQtyRaw)
	if !ok {
		return zero, zero, nil, false
	}
	b, bp, ok := atomicV3PartialAllocation(*p.Second, p.CloseQtyRaw)
	if !ok {
		return zero, zero, nil, false
	}
	return a, b, &AtomicV3PartialSliceReceipt{Long: ap, Short: bp}, true
}

func atomicV3WholeCloseMath(p AtomicV3ExitPlan) (long, short, principal, surplus int64, ok bool) {
	a, b, _, valid := atomicV3ExitAllocatedLegs(p)
	if !valid {
		return
	}
	n := new(big.Int).Quo(new(big.Int).Mul(big.NewInt(a.QtyRaw), big.NewInt(p.PriceRaw)), big.NewInt(10000000000))
	if n.Sign() <= 0 {
		return
	}
	l := new(big.Int).Sub(n, big.NewInt(a.EntryNotionalRaw))
	s := new(big.Int).Sub(big.NewInt(b.EntryNotionalRaw), n)
	if !l.IsInt64() || !s.IsInt64() || l.Cmp(big.NewInt(-a.RiskRaw)) < 0 || s.Cmp(big.NewInt(-b.RiskRaw)) < 0 {
		return
	}
	net := new(big.Int).Add(l, s)
	c := p.Clearing
	pr := big.NewInt(c.PrincipalRaw)
	su := big.NewInt(c.SurplusRaw)
	available := new(big.Int).Add(pr, su)
	if net.Cmp(available) > 0 {
		return
	}
	if net.Sign() >= 0 {
		if net.Cmp(su) <= 0 {
			su.Sub(su, net)
		} else {
			pr.Sub(pr, new(big.Int).Sub(net, su))
			su.SetInt64(0)
		}
	} else {
		gain := new(big.Int).Neg(net)
		room := new(big.Int).Sub(big.NewInt(c.FundedRaw), pr)
		if gain.Cmp(room) <= 0 {
			pr.Add(pr, gain)
		} else {
			pr.Add(pr, room)
			su.Add(su, new(big.Int).Sub(gain, room))
		}
	}
	if pr.Sign() < 0 || su.Sign() < 0 || !pr.IsInt64() || !su.IsInt64() || !new(big.Int).Add(pr, su).IsInt64() {
		return
	}
	return l.Int64(), s.Int64(), pr.Int64(), su.Int64(), true
}
func decodeAtomicV3ExitReceipt(raw, planBytes []byte, p AtomicV3ExitPlan) (AtomicV3ExitReceipt, error) {
	var r AtomicV3ExitReceipt
	if len(raw) == 0 || len(raw) > 8192 {
		return r, ErrStandardV2WriteConflict
	}
	d := json.NewDecoder(bytes.NewReader(raw))
	d.DisallowUnknownFields()
	if d.Decode(&r) != nil || d.Decode(new(any)) != io.EOF {
		return AtomicV3ExitReceipt{}, ErrStandardV2WriteConflict
	}
	var fields map[string]json.RawMessage
	count := 23
	if p.Kind == "PARTIAL_PAIRED_CLOSE" {
		count++
	}
	if json.Unmarshal(raw, &fields) != nil || len(fields) != count {
		return AtomicV3ExitReceipt{}, ErrStandardV2WriteConflict
	}
	// PostgreSQL JSONB source is unique-key data; explicitly match its complete
	// known roster including expected zero-valued fields.
	shape, _ := json.Marshal(AtomicV3ExitReceipt{})
	var expected map[string]json.RawMessage
	_ = json.Unmarshal(shape, &expected)
	for k := range expected {
		if v, ok := fields[k]; !ok || bytes.Equal(v, []byte("null")) {
			return AtomicV3ExitReceipt{}, ErrStandardV2WriteConflict
		}
	}
	if p.Kind == "PARTIAL_PAIRED_CLOSE" {
		var outer map[string]json.RawMessage
		if r.Slice == nil || json.Unmarshal(fields["slice"], &outer) != nil || len(outer) != 2 {
			return AtomicV3ExitReceipt{}, ErrStandardV2WriteConflict
		}
		shape, _ := json.Marshal(AtomicV3PartialLegReceipt{})
		var wanted map[string]json.RawMessage
		_ = json.Unmarshal(shape, &wanted)
		for _, key := range []string{"long", "short"} {
			var got map[string]json.RawMessage
			if json.Unmarshal(outer[key], &got) != nil || len(got) != len(wanted) {
				return AtomicV3ExitReceipt{}, ErrStandardV2WriteConflict
			}
			for k := range wanted {
				if val, ok := got[k]; !ok || bytes.Equal(val, []byte("null")) {
					return AtomicV3ExitReceipt{}, ErrStandardV2WriteConflict
				}
			}
		}
	} else if _, ok := fields["slice"]; ok {
		return AtomicV3ExitReceipt{}, ErrStandardV2WriteConflict
	}
	qty := p.First.QtyRaw
	if p.Kind == "PARTIAL_PAIRED_CLOSE" {
		qty = p.CloseQtyRaw
	}
	h := sha256.Sum256(planBytes)
	if r.Version != 3 || r.Kind != p.Kind || r.ActionRef != p.ActionRef || r.EffectID != p.EffectID || r.PlanSHA256 != hex.EncodeToString(h[:]) || r.Status != "COMMITTED" ||
		r.WriterGeneration != p.WriterGeneration || r.DecisionUnix < p.ObservedUnix || r.DecisionUnix >= p.ExpiresUnix || r.QtyRaw != qty || r.ExecutionFeeRaw != 0 {
		return AtomicV3ExitReceipt{}, ErrStandardV2WriteConflict
	}
	if p.Kind == "CANCEL" {
		if r.CanceledOrderID != p.First.OrderID || r.CanceledVersion != p.First.Version+1 || r.CancelHeldReleased != p.First.RiskRaw+p.First.FeeRaw ||
			r.LongLotID != "" || r.ShortLotID != "" || r.TradeID != "" || r.LongPnLRaw != 0 || r.ShortPnLRaw != 0 || r.LongHeldReleased != 0 || r.ShortHeldReleased != 0 || r.PoolPrincipalAfter != 0 || r.PoolSurplusAfter != 0 || r.PoolVersionAfter != 0 {
			return AtomicV3ExitReceipt{}, ErrStandardV2WriteConflict
		}
	} else {
		a, b, slice, allocated := atomicV3ExitAllocatedLegs(p)
		if !allocated || (slice == nil) != (r.Slice == nil) || (slice != nil && *slice != *r.Slice) {
			return AtomicV3ExitReceipt{}, ErrStandardV2WriteConflict
		}
		l, s, pr, su, ok := atomicV3WholeCloseMath(p)
		if !ok || r.CanceledOrderID != "" || r.CanceledVersion != 0 || r.CancelHeldReleased != 0 || r.LongLotID != p.First.LotID || r.ShortLotID != p.Second.LotID || r.TradeID != p.TradeID ||
			r.LongPnLRaw != l || r.ShortPnLRaw != s || r.LongHeldReleased != a.RiskRaw+a.FeeRaw || r.ShortHeldReleased != b.RiskRaw+b.FeeRaw ||
			r.PoolPrincipalAfter != pr || r.PoolSurplusAfter != su || r.PoolVersionAfter != p.Clearing.Version+1 {
			return AtomicV3ExitReceipt{}, ErrStandardV2WriteConflict
		}
	}
	return r, nil
}

type AtomicV3ExitPins struct {
	Plan     AtomicV3SignerPins
	Clearing map[string]AtomicV3SignerPin
	Match    AtomicV3SignerPin
}
type AtomicV3ExitProof struct {
	FirstSignature, SecondSignature, PolicySignature, ClearingSignature, MatchSignature []byte
	CheckpointManifest, CheckpointSignature                                             []byte
}
type atomicV3ExitProofRow struct {
	Role      string `json:"role"`
	OwnerID   string `json:"ownerId"`
	SignerRef string `json:"signerRef"`
	KeySHA256 string `json:"keySha256"`
	Signature []byte `json:"signature"`
}
type atomicV3ExitVerified struct {
	plan                                                   AtomicV3ExitPlan
	raw, proof                                             []byte
	checkpointKey, checkpointManifest, checkpointSignature [32]byte
}

func cloneAtomicV3ExitPins(p AtomicV3ExitPins) (AtomicV3ExitPins, bool) {
	q, ok := cloneAtomicV3Pins(p.Plan)
	if !ok || len(p.Clearing) > 9 {
		return AtomicV3ExitPins{}, false
	}
	out := AtomicV3ExitPins{Plan: q, Clearing: make(map[string]AtomicV3SignerPin, len(p.Clearing))}
	keys := map[string]bool{string(q.Policy.PublicKey): true, string(q.Checkpoint.PublicKey): true}
	refs := map[string]bool{q.Policy.Ref: true, q.Checkpoint.Ref: true}
	for _, pin := range q.Owners {
		keys[string(pin.PublicKey)] = true
		refs[pin.Ref] = true
	}
	if p.Match.Ref != "" || len(p.Match.PublicKey) > 0 {
		if !atomicV3ExitID(p.Match.Ref) || len(p.Match.PublicKey) != ed25519.PublicKeySize || bytes.Equal(p.Match.PublicKey, make([]byte, 32)) || keys[string(p.Match.PublicKey)] || refs[p.Match.Ref] {
			return AtomicV3ExitPins{}, false
		}
		out.Match = AtomicV3SignerPin{Ref: p.Match.Ref, PublicKey: append(ed25519.PublicKey(nil), p.Match.PublicKey...)}
		keys[string(p.Match.PublicKey)] = true
		refs[p.Match.Ref] = true
	}
	for id, pin := range p.Clearing {
		if !atomicV3ExitID(id) || !atomicV3ExitID(pin.Ref) || len(pin.PublicKey) != ed25519.PublicKeySize || bytes.Equal(pin.PublicKey, make([]byte, 32)) || keys[string(pin.PublicKey)] || refs[pin.Ref] {
			return AtomicV3ExitPins{}, false
		}
		if _, ok := q.Owners[id]; ok {
			return AtomicV3ExitPins{}, false
		}
		keys[string(pin.PublicKey)] = true
		refs[pin.Ref] = true
		out.Clearing[id] = AtomicV3SignerPin{Ref: pin.Ref, PublicKey: append(ed25519.PublicKey(nil), pin.PublicKey...)}
	}
	return out, true
}
func verifyAtomicV3ExitProof(pins AtomicV3ExitPins, p AtomicV3ExitPlan, proof AtomicV3ExitProof) (atomicV3ExitVerified, error) {
	var out atomicV3ExitVerified
	raw, err := EncodeAtomicV3ExitPlan(p)
	if err != nil {
		return out, err
	}
	// Snapshot original canonical plan and bounded signatures before DB await.
	// Caller-owned inputs must not be concurrently modified during capture.
	var owned AtomicV3ExitPlan
	if json.Unmarshal(raw, &owned) != nil {
		return out, ErrStandardV2WriteInvalid
	}
	p = owned
	if len(proof.CheckpointManifest) == 0 || len(proof.CheckpointManifest) > 8192 || len(proof.CheckpointSignature) != ed25519.SignatureSize {
		return out, ErrStandardV2WriteInvalid
	}
	cmRaw := append([]byte(nil), proof.CheckpointManifest...)
	cmSig := append([]byte(nil), proof.CheckpointSignature...)
	var cm AtomicV3CheckpointManifest
	if json.Unmarshal(cmRaw, &cm) != nil {
		return out, ErrStandardV2WriteInvalid
	}
	canonical, err := json.Marshal(cm)
	if err != nil || !bytes.Equal(canonical, cmRaw) || cm.Version != 3 || cm.CheckpointRef != p.CheckpointRef || cm.ReleaseRef != p.ReleaseRef || cm.ReleaseEpoch != p.ReleaseEpoch || cm.Symbol != p.Symbol ||
		cm.WriterID != p.WriterID || cm.WriterGeneration != p.WriterGeneration || cm.SourceSequence != p.SourceSequence || cm.BookSequence != p.BookSequence || cm.SourceSHA256 != p.SourceSHA256 || cm.BookSHA256 != p.BookSHA256 ||
		cm.ObservedUnix < 1 || cm.ObservedUnix > p.ObservedUnix || cm.ExpiresUnix < p.ExpiresUnix || cm.ExpiresUnix > 999999999999 || len(pins.Plan.Checkpoint.PublicKey) != ed25519.PublicKeySize ||
		!ed25519.Verify(pins.Plan.Checkpoint.PublicKey, append([]byte("BITDX_FUTURES_V3_CHECKPOINT_V1\n"), cmRaw...), cmSig) {
		return out, ErrStandardV2WriteConflict
	}
	rows := make([]atomicV3ExitProofRow, 0, 5)
	add := func(role, owner string, pin AtomicV3SignerPin, sig []byte) bool {
		if len(pin.PublicKey) != ed25519.PublicKeySize || len(sig) != ed25519.SignatureSize {
			return false
		}
		copySig := append([]byte(nil), sig...)
		if !ed25519.Verify(pin.PublicKey, append([]byte("BITDX_FUTURES_V3_EXIT_V1/"+role+"\n"), raw...), copySig) {
			return false
		}
		h := sha256.Sum256(pin.PublicKey)
		rows = append(rows, atomicV3ExitProofRow{role, owner, pin.Ref, hex.EncodeToString(h[:]), copySig})
		return true
	}
	if p.Kind == "CANCEL" {
		if len(proof.SecondSignature) != 0 || len(proof.ClearingSignature) != 0 || len(proof.MatchSignature) != 0 || !add("OWNER", p.First.OwnerID, pins.Plan.Owners[p.First.OwnerID], proof.FirstSignature) || !add("POLICY", "", pins.Plan.Policy, proof.PolicySignature) {
			return out, ErrStandardV2WriteConflict
		}
	} else {
		if !add("LONG", p.First.OwnerID, pins.Plan.Owners[p.First.OwnerID], proof.FirstSignature) || !add("SHORT", p.Second.OwnerID, pins.Plan.Owners[p.Second.OwnerID], proof.SecondSignature) ||
			!add("POLICY", "", pins.Plan.Policy, proof.PolicySignature) || !add("CLEARING", p.Clearing.OwnerID, pins.Clearing[p.Clearing.OwnerID], proof.ClearingSignature) || !add("MATCH", "", pins.Match, proof.MatchSignature) {
			return out, ErrStandardV2WriteConflict
		}
	}
	proofRaw, err := json.Marshal(rows)
	if err != nil {
		return out, ErrStandardV2WriteInvalid
	}
	return atomicV3ExitVerified{plan: p, raw: raw, proof: proofRaw, checkpointKey: sha256.Sum256(pins.Plan.Checkpoint.PublicKey), checkpointManifest: sha256.Sum256(cmRaw), checkpointSignature: sha256.Sum256(cmSig)}, nil
}

type StandardV3AtomicExitExecutor struct {
	client *standardV2AuthorityClient
	pins   AtomicV3ExitPins
}
type AtomicV3ExitResult struct {
	Receipt  AtomicV3ExitReceipt
	Original []byte
}

func NewStandardV3AtomicExitExecutor(ctx context.Context, dsn string, scope StandardV2WriteScope, pins AtomicV3ExitPins) (*StandardV3AtomicExitExecutor, error) {
	if ctx == nil || ctx.Err() != nil {
		return nil, ErrStandardV2WriteInvalid
	}
	p, ok := cloneAtomicV3ExitPins(pins)
	if !ok {
		return nil, ErrStandardV2WriteInvalid
	}
	c, e := newStandardV2AuthorityClient(ctx, dsn, scope, StandardV3AtomicExitRole, "dedicated-atomic-exit-v3", standardV3AtomicExitProc)
	if e != nil {
		return nil, e
	}
	return &StandardV3AtomicExitExecutor{c, p}, nil
}
func (s *StandardV3AtomicExitExecutor) Close() {
	if s != nil && s.client != nil {
		s.client.pool.Close()
	}
}
func (s *StandardV3AtomicExitExecutor) Execute(ctx context.Context, id StandardV2WriteIdentity, p AtomicV3ExitPlan, proof AtomicV3ExitProof) (AtomicV3ExitResult, error) {
	var zero AtomicV3ExitResult
	if ctx == nil || ctx.Err() != nil || s == nil || s.client == nil || id.OrderMode != StandardV3AtomicExitMode || id.ReleaseRef != s.client.release || id.ReleaseEpoch != s.client.epoch ||
		!s.client.symbols[id.Symbol] || p.Symbol != id.Symbol || p.ReleaseRef != id.ReleaseRef || p.ReleaseEpoch != id.ReleaseEpoch || id.Generation < 1 || p.WriterGeneration > id.Generation ||
		!standardV2WriterID.MatchString(id.WriterID) || !standardV2WriterLeaseToken.MatchString(id.LeaseToken) {
		return zero, ErrStandardV2WriteInvalid
	}
	v, e := verifyAtomicV3ExitProof(s.pins, p, proof)
	if e != nil {
		return zero, e
	}
	ctx, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	tx, e := beginStandardV2PrivateRole(ctx, s.client.pool, s.client.role, s.client.proc, pgx.ReadWrite)
	if e != nil {
		return zero, e
	}
	defer tx.Rollback(ctx)
	lease := sha256.Sum256([]byte(id.LeaseToken))
	var raw []byte
	e = tx.QueryRow(ctx, `SELECT bitdx_v2_authority.execute_atomic_v3_exit_v1($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12)`,
		id.ReleaseRef, id.ReleaseEpoch, id.Symbol, id.WriterID, id.Generation, lease[:], v.raw, v.proof, s.pins.Plan.Checkpoint.Ref, v.checkpointKey[:], v.checkpointManifest[:], v.checkpointSignature[:]).Scan(&raw)
	if e != nil {
		var pe *pgconn.PgError
		if errors.As(e, &pe) {
			switch pe.Code {
			case "P8701":
				return zero, ErrStandardV2WriteConflict
			case "P8702":
				return zero, ErrStandardV2WriteUnfunded
			case "P8703":
				return zero, ErrStandardV2WriteInvalid
			}
		}
		return zero, ErrStandardV2WriteUnavailable
	}
	r, e := decodeAtomicV3ExitReceipt(raw, v.raw, v.plan)
	if e != nil {
		return zero, e
	}
	if tx.Commit(ctx) != nil {
		return zero, ErrStandardV2WriteUnavailable
	}
	return AtomicV3ExitResult{r, append([]byte(nil), raw...)}, nil
}
