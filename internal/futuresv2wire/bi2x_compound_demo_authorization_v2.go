package futuresv2wire

import (
	"bytes"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"math"
	"time"
)

const (
	BI2XCompoundDemoGrantDomainV2     = "BITDX_SYDNEY_BI2X_COMPOUND_DEMO_GRANT_V2\n"
	BI2XCompoundDemoActionDomainV2    = "BITDX_SYDNEY_BI2X_COMPOUND_DEMO_ACTION_V2\n"
	BI2XCompoundDemoInstructionDomain = "BITDX_SYDNEY_BI2X_COMPOUND_DEMO_INSTRUCTION_V2\n"
	BI2XCompoundExactDemoPolicyV2     = "VOLUNTARY_ISOLATED_LIMIT_GTC_ZERO_EXACT"
)

// Pins live at the separately authenticated demo intake, not in the payload.
// A writer key cannot substitute for either owner or the policy approver.
type BI2XCompoundDemoAuthorityPinsV2 struct {
	ApproverRef string
	LongOwner   string
	ShortOwner  string
	ApproverKey ed25519.PublicKey
	LongKey     ed25519.PublicKey
	ShortKey    ed25519.PublicKey
	RecoveryKey ed25519.PublicKey
	WriterKey   ed25519.PublicKey
}

type BI2XCompoundDemoInstructionV2 struct {
	Kind          string `json:"kind"`
	EffectID      string `json:"effectId"`
	ApprovalRef   string `json:"approvalRef"`
	TradeID       string `json:"tradeId"`
	LongVersion   int64  `json:"longVersion"`
	ShortVersion  int64  `json:"shortVersion"`
	QtyRaw        int64  `json:"qtyRaw"`
	PriceRaw      int64  `json:"priceRaw"`
	LongLimitRaw  int64  `json:"longLimitRaw"`
	ShortLimitRaw int64  `json:"shortLimitRaw"`
	MakerSide     string `json:"makerSide"`
	ClosingFeeRaw int64  `json:"closingFeeRaw"`
}

type BI2XCompoundDemoGrantV2 struct {
	Version            int                           `json:"version"`
	Fixture            string                        `json:"fixture"`
	Policy             string                        `json:"policy"`
	GrantRef           string                        `json:"grantRef"`
	Scope              BI2XResidualScopeV2           `json:"scope"`
	ApproverRef        string                        `json:"approverRef"`
	LongAccount        string                        `json:"longAccount"`
	ShortAccount       string                        `json:"shortAccount"`
	LongLot            string                        `json:"longLot"`
	ShortLot           string                        `json:"shortLot"`
	CustodyApprovalRef string                        `json:"custodyApprovalRef"`
	FundingReceiptRef  string                        `json:"fundingReceiptRef"`
	RecoveryKeySHA256  string                        `json:"recoveryKeySha256"`
	WriterKeySHA256    string                        `json:"writerKeySha256"`
	NotBeforeUnix      int64                         `json:"notBeforeUnix"`
	ExpiresUnix        int64                         `json:"expiresUnix"`
	Slice              BI2XCompoundDemoInstructionV2 `json:"slice"`
	Terminal           BI2XCompoundDemoInstructionV2 `json:"terminal"`
}

// The initial compound approval preauthorizes exact immutable instructions,
// not a future unknown recovery checkpoint. A separate fresh action signed
// after native recovery pins its live scope, command and prior head digests.
type BI2XCompoundDemoActionV2 struct {
	Version           int                 `json:"version"`
	GrantSHA256       string              `json:"grantSha256"`
	InstructionSHA256 string              `json:"instructionSha256"`
	Scope             BI2XResidualScopeV2 `json:"scope"`
	EffectID          string              `json:"effectId"`
	ApproverRef       string              `json:"approverRef"`
	CommandSHA256     string              `json:"commandSha256"`
	CandidateSHA256   string              `json:"candidateSha256"`
	SnapshotSHA256    string              `json:"snapshotSha256"`
	LongHeadSHA256    string              `json:"longHeadSha256"`
	ShortHeadSHA256   string              `json:"shortHeadSha256"`
	NotBeforeUnix     int64               `json:"notBeforeUnix"`
	ExpiresUnix       int64               `json:"expiresUnix"`
}

type BI2XCompoundDemoSignaturesV2 struct {
	Approver []byte
	Long     []byte
	Short    []byte
}

func compoundDemoHex(b []byte) string {
	h := sha256.Sum256(b)
	return hex.EncodeToString(h[:])
}

func compoundDemoPinsOK(p BI2XCompoundDemoAuthorityPinsV2) bool {
	if !validID.MatchString(p.ApproverRef) || !validID.MatchString(p.LongOwner) || !validID.MatchString(p.ShortOwner) ||
		p.ApproverRef == p.LongOwner || p.ApproverRef == p.ShortOwner || p.LongOwner == p.ShortOwner {
		return false
	}
	keys := []ed25519.PublicKey{p.ApproverKey, p.LongKey, p.ShortKey, p.RecoveryKey, p.WriterKey}
	for i, k := range keys {
		if !residualKeyV2(k) {
			return false
		}
		for _, other := range keys[:i] {
			if bytes.Equal(k, other) {
				return false
			}
		}
	}
	return true
}

func compoundDemoTime(now time.Time, opens, expires, maxWindow int64) bool {
	return !now.IsZero() && opens > 0 && expires > opens && expires-opens <= maxWindow &&
		opens <= now.Unix() && expires > now.Unix()
}

func compoundDemoInstructionOK(s BI2XCompoundDemoInstructionV2, terminal bool) bool {
	if !validID.MatchString(s.ApprovalRef) || !validID.MatchString(s.TradeID) ||
		s.LongVersion < 1 || s.LongVersion >= math.MaxInt64 || s.ShortVersion < 1 || s.ShortVersion >= math.MaxInt64 ||
		s.QtyRaw <= 0 || s.PriceRaw <= 0 || s.LongLimitRaw <= 0 || s.ShortLimitRaw <= 0 ||
		s.LongLimitRaw > s.PriceRaw || s.ShortLimitRaw < s.PriceRaw || s.ClosingFeeRaw != 0 ||
		!((s.MakerSide == "LONG" && s.LongLimitRaw == s.PriceRaw) || (s.MakerSide == "SHORT" && s.ShortLimitRaw == s.PriceRaw)) {
		return false
	}
	if terminal {
		return s.Kind == BI2XResidualTerminalV2 && s.LongVersion >= 2 && s.ShortVersion >= 2 &&
			residualIDV2(s.EffectID, "residual-close-")
	}
	return s.Kind == BI2XResidualSliceV2 && residualIDV2(s.EffectID, "partial-posted-")
}

func compoundDemoCheckSignatures(raw []byte, sig BI2XCompoundDemoSignaturesV2, domain string, p BI2XCompoundDemoAuthorityPinsV2) bool {
	wire := append([]byte(domain), raw...)
	return len(sig.Approver) == ed25519.SignatureSize && len(sig.Long) == ed25519.SignatureSize && len(sig.Short) == ed25519.SignatureSize &&
		ed25519.Verify(p.ApproverKey, wire, sig.Approver) && ed25519.Verify(p.LongKey, wire, sig.Long) && ed25519.Verify(p.ShortKey, wire, sig.Short)
}

func BI2XCompoundDemoInstructionSHA256(s BI2XCompoundDemoInstructionV2) string {
	encoded, _ := json.Marshal(s)
	return compoundDemoHex(append([]byte(BI2XCompoundDemoInstructionDomain), encoded...))
}

// Verify... accepts only independent synthetic authority and both owner
// consents over canonical exact bytes. It issues no SQL approval and cannot
// be used to authenticate a production grant or a real customer's wallet.
func VerifyBI2XCompoundDemoGrantV2(raw []byte, sig BI2XCompoundDemoSignaturesV2, p BI2XCompoundDemoAuthorityPinsV2,
	expected BI2XResidualScopeV2, now time.Time) (BI2XCompoundDemoGrantV2, error) {
	var g BI2XCompoundDemoGrantV2
	if !compoundDemoPinsOK(p) || !residualScopeV2(expected) || !residualCanonicalDecodeV2(raw, &g) ||
		g.Version != 2 || g.Fixture != "bitdx_bi2x_shared_fixture" || g.Policy != BI2XCompoundExactDemoPolicyV2 ||
		g.Scope != expected || !validID.MatchString(g.GrantRef) || g.ApproverRef != p.ApproverRef ||
		g.Scope.WriterID == g.ApproverRef || g.Scope.WriterID == p.LongOwner || g.Scope.WriterID == p.ShortOwner ||
		g.LongAccount != p.LongOwner || g.ShortAccount != p.ShortOwner ||
		!validID.MatchString(g.LongLot) || !validID.MatchString(g.ShortLot) || g.LongLot == g.ShortLot ||
		!validID.MatchString(g.CustodyApprovalRef) || !validID.MatchString(g.FundingReceiptRef) ||
		g.RecoveryKeySHA256 != compoundDemoHex(p.RecoveryKey) || g.WriterKeySHA256 != compoundDemoHex(p.WriterKey) ||
		!compoundDemoTime(now, g.NotBeforeUnix, g.ExpiresUnix, 900) ||
		!compoundDemoInstructionOK(g.Slice, false) || !compoundDemoInstructionOK(g.Terminal, true) ||
		g.Slice.ApprovalRef == g.Terminal.ApprovalRef || g.Slice.ApprovalRef == g.GrantRef || g.Terminal.ApprovalRef == g.GrantRef ||
		g.Slice.TradeID == g.Terminal.TradeID || g.Slice.EffectID == g.Terminal.EffectID ||
		g.Terminal.LongVersion != g.Slice.LongVersion+1 || g.Terminal.ShortVersion != g.Slice.ShortVersion+1 {
		return BI2XCompoundDemoGrantV2{}, ErrInvalid
	}
	if !compoundDemoCheckSignatures(raw, sig, BI2XCompoundDemoGrantDomainV2, p) {
		return BI2XCompoundDemoGrantV2{}, ErrConflict
	}
	return g, nil
}

// VerifyBI2XCompoundDemoActionV2 binds one exact command to the native scope
// independently established by the caller. The initial grant alone is not a
// usable terminal command; the new cold-recovery checkpoint/signatures are
// mandatory and validated separately.
func VerifyBI2XCompoundDemoActionV2(grantRaw, actionRaw []byte, grantSig, actionSig BI2XCompoundDemoSignaturesV2,
	p BI2XCompoundDemoAuthorityPinsV2, grantScope, actionScope BI2XResidualScopeV2, now time.Time) (BI2XCompoundDemoActionV2, error) {
	var a BI2XCompoundDemoActionV2
	g, e := VerifyBI2XCompoundDemoGrantV2(grantRaw, grantSig, p, grantScope, now)
	if e != nil {
		return a, e
	}
	if !residualScopeV2(actionScope) || !residualCanonicalDecodeV2(actionRaw, &a) || a.Version != 2 ||
		a.GrantSHA256 != compoundDemoHex(grantRaw) || a.Scope != actionScope || a.ApproverRef != g.ApproverRef ||
		a.Scope.ReleaseRef != g.Scope.ReleaseRef || a.Scope.ReleaseEpoch != g.Scope.ReleaseEpoch ||
		a.Scope.Symbol != g.Scope.Symbol || a.Scope.Asset != g.Scope.Asset ||
		a.Scope.WriterID != g.Scope.WriterID || a.Scope.WriterGeneration != g.Scope.WriterGeneration ||
		!compoundDemoTime(now, a.NotBeforeUnix, a.ExpiresUnix, 120) ||
		a.NotBeforeUnix < g.NotBeforeUnix || a.ExpiresUnix > g.ExpiresUnix ||
		!residualHexV2(a.CommandSHA256) || !residualHexV2(a.CandidateSHA256) || !residualHexV2(a.SnapshotSHA256) ||
		!residualHexV2(a.LongHeadSHA256) || !residualHexV2(a.ShortHeadSHA256) || a.LongHeadSHA256 == a.ShortHeadSHA256 {
		return BI2XCompoundDemoActionV2{}, ErrInvalid
	}
	switch a.EffectID {
	case g.Slice.EffectID:
		if a.InstructionSHA256 != BI2XCompoundDemoInstructionSHA256(g.Slice) || a.Scope != g.Scope {
			return BI2XCompoundDemoActionV2{}, ErrInvalid
		}
	case g.Terminal.EffectID:
		if a.InstructionSHA256 != BI2XCompoundDemoInstructionSHA256(g.Terminal) ||
			a.Scope.CheckpointSequence <= g.Scope.CheckpointSequence || a.Scope.CheckpointRef == g.Scope.CheckpointRef {
			return BI2XCompoundDemoActionV2{}, ErrInvalid
		}
	default:
		return BI2XCompoundDemoActionV2{}, ErrInvalid
	}
	if !compoundDemoCheckSignatures(actionRaw, actionSig, BI2XCompoundDemoActionDomainV2, p) {
		return BI2XCompoundDemoActionV2{}, ErrConflict
	}
	return a, nil
}
