package futuresv2wire

import (
	"encoding/json"
	"testing"
)

func feeReceiptFixtureDigestV1(s string) string {
	return ownerModeDigestV3([]byte("synthetic-only-" + s))
}
func feeFixtureJSONBLikeV1(t *testing.T, v any) []byte {
	t.Helper()
	// Synthetic whitespace/key-order-agnostic original bytes. This is not
	// an assertion that PostgreSQL actually produced or committed them.
	raw, e := json.MarshalIndent(v, "", " ")
	if e != nil {
		t.Fatal(e)
	}
	return raw
}
func feeTestPolicyV1(t OwnerFeeTermsV1, order, ref, side, termsSHA string, ceiling int64) OwnerFeeLegPolicyV1 {
	return OwnerFeeLegPolicyV1{OrderID: order, OwnerID: t.OwnerID, CustodyRef: ref, Side: side, PolicyRef: t.PolicyRef, PolicySHA256: t.PolicySHA256, TermsSHA256: termsSHA,
		LimitPriceRaw: ceiling, CeilingRaw: ceiling, Leverage: 10, PositionReserveRateRaw8: 2000000}
}
func feeTestLegReceiptV1(rawPlanSHA, role string, f OwnerModeFillV3, alloc OwnerFeeAllocationV1, n OwnerFeeNativeLegProofV1) OwnerFeeLegReceiptV1 {
	p, b, a := n.Policy, n.Before, n.After
	return OwnerFeeLegReceiptV1{Version: 1, Lane: OwnerFeeLaneV1, OuterPlanSHA256: rawPlanSHA, EffectID: f.Effect.EffectID, Role: role, TermsSHA256: p.TermsSHA256,
		OrderID: p.OrderID, OwnerID: p.OwnerID, CustodyRef: p.CustodyRef, QtyRaw: f.QtyRaw, PriceRaw: f.PriceRaw,
		OrderVersionBefore: b.OrderVersion, OrderVersionAfter: a.OrderVersion, CustodyVersionBefore: b.CustodyVersion, CustodyVersionAfter: a.CustodyVersion,
		CustodySHA256Before: b.CustodySHA256, CustodySHA256After: a.CustodySHA256, TotalBeforeRaw: b.TotalRaw, TotalAfterRaw: a.TotalRaw, HeldBeforeRaw: b.HeldRaw, HeldAfterRaw: a.HeldRaw,
		RemainingBeforeRaw: b.RemainingRaw, RemainingAfterRaw: a.RemainingRaw, CeilingRaw: p.CeilingRaw, Leverage: p.Leverage, PositionReserveRateRaw8: p.PositionReserveRateRaw8,
		RiskBeforeRaw: b.RiskRaw, RiskAfterRaw: a.RiskRaw, PositionFeeBeforeRaw: b.PositionFeeRaw, PositionFeeAfterRaw: a.PositionFeeRaw, OpeningBeforeRaw: b.OpeningRaw, OpeningAfterRaw: a.OpeningRaw,
		LotID: n.LotID, LotVersionAfter: n.LotVersionAfter, LotEntryNotionalRaw: n.LotEntryNotionalRaw, LotRiskRaw: n.LotRiskRaw, LotFeeRaw: n.LotFeeRaw,
		NotionalRaw: alloc.NotionalRaw, EffectiveRateRaw8: alloc.EffectiveRateRaw8, FeeRaw: alloc.FeeRaw, ReferralRaw: alloc.ReferralRaw, TreasuryRaw: alloc.TreasuryRaw}
}

type feeConservationFixtureV1 struct {
	rawPlan        []byte
	inner          OwnerModePlanV3
	plan           OwnerFeePlanV1
	maker, taker   OwnerFeeTermsV1
	legs, postings [][]byte
	proofs         []OwnerFeeNativeLegProofV1
	postingPins    []string
	heads, tails   []OwnerFeeRecipientHeadV1
}

func feeMakeConservationFixtureV1(t *testing.T) feeConservationFixtureV1 {
	t.Helper()
	p := modeFixturePlanV3(t)
	p.Intent.QtyRaw = 300000000
	p.Intent.MaxPriceRaw = 10000000000
	p.Intent.LimitPriceRaw = p.Intent.MaxPriceRaw
	p.MatchableQtyRaw = 100000000
	p.Fills[0].QtyRaw = p.MatchableQtyRaw
	p.Fills[0].PriceRaw = p.Intent.MaxPriceRaw
	p.Fills[0].MakerAvailableQtyRaw = 100000000
	modeFixtureBindIntentV3(t, &p)
	inner, e := EncodeOwnerModePlanV3(p)
	if e != nil {
		t.Fatal(e)
	}
	taker := feeTermsFixtureV1(p, p.Intent.OwnerID, p.Intent.PolicyRef, p.Intent.PolicySHA256)
	maker := feeTermsFixtureV1(p, p.Fills[0].MakerOwnerID, "maker-policy", p.Fills[0].MakerPolicySHA256)
	tr, e := EncodeOwnerFeeTermsV1(taker)
	if e != nil {
		t.Fatal(e)
	}
	mr, e := EncodeOwnerFeeTermsV1(maker)
	if e != nil {
		t.Fatal(e)
	}
	f := p.Fills[0]
	ma, ok := maker.Allocation("MAKER", f.QtyRaw, f.PriceRaw)
	ta, tOK := taker.Allocation("TAKER", f.QtyRaw, f.PriceRaw)
	if !ok || !tOK || ma != (OwnerFeeAllocationV1{100000000, 22500, 22500, 7499, 15001}) || ta != (OwnerFeeAllocationV1{100000000, 45000, 45000, 14998, 30002}) {
		t.Fatal(ma, ta)
	}
	fp := OwnerFeePlanV1{1, OwnerFeeLaneV1, inner, ownerModeDigestV3(inner), tr, ownerModeDigestV3(tr), 135000, []OwnerFeeFillV1{{f.Effect.EffectID, mr, ownerModeDigestV3(mr), ma, ta}}}
	raw, e := EncodeOwnerFeePlanV1(fp)
	if e != nil {
		t.Fatal(e)
	}
	info := feeConservationFixtureV1{rawPlan: raw, inner: p, plan: fp, maker: maker, taker: taker}
	mp := feeTestPolicyV1(maker, f.MakerOrderID, "maker-custody", f.MakerSide, fp.Fills[0].MakerTermsSHA256, p.Intent.MaxPriceRaw)
	tp := feeTestPolicyV1(taker, p.Intent.OrderID, p.Intent.CustodyRef, p.Intent.Side, fp.TakerTermsSHA256, p.Intent.MaxPriceRaw)
	info.proofs = []OwnerFeeNativeLegProofV1{
		{Policy: mp, Before: OwnerFeeLegStateV1{f.MakerOrderVersion, f.MakerCustodyVersion, f.MakerCustodySHA256, "50000000", "12045000", 100000000, 10000000, 2000000, 45000},
			After: OwnerFeeLegStateV1{f.MakerOrderVersion + 1, f.MakerCustodyVersion + 1, feeReceiptFixtureDigestV1("maker-after"), "49977500", "12000000", 0, 0, 0, 0},
			LotID: f.TradeID + ":" + f.MakerSide, LotVersionAfter: 1, LotEntryNotionalRaw: 100000000, LotRiskRaw: 10000000, LotFeeRaw: 2000000},
		{Policy: tp, Before: OwnerFeeLegStateV1{1, p.Intent.CustodyVersion + 1, feeReceiptFixtureDigestV1("taker-after-reserve"), "100000000", "36135000", 300000000, 30000000, 6000000, 135000},
			After: OwnerFeeLegStateV1{2, p.Intent.CustodyVersion + 2, feeReceiptFixtureDigestV1("taker-after-fill"), "99955000", "36090000", 200000000, 20000000, 4000000, 90000},
			LotID: f.TradeID + ":" + p.Intent.Side, LotVersionAfter: 1, LotEntryNotionalRaw: 100000000, LotRiskRaw: 10000000, LotFeeRaw: 2000000},
	}
	for k, x := range []struct {
		role string
		a    OwnerFeeAllocationV1
	}{{"MAKER", ma}, {"TAKER", ta}} {
		r := feeTestLegReceiptV1(ownerModeDigestV3(raw), x.role, f, x.a, info.proofs[k])
		b := feeFixtureJSONBLikeV1(t, r)
		info.legs = append(info.legs, b)
		info.proofs[k].OriginalSHA256 = ownerModeDigestV3(b)
	}
	info.heads = []OwnerFeeRecipientHeadV1{{*maker.Referral, "100"}, {maker.Treasury, "200"}}
	// Both legs share each recipient. The second actual posting starts at
	// the first posting's actual after head, not the terms' original head.
	current := map[string]OwnerFeeRecipientHeadV1{}
	for _, h := range info.heads {
		current[h.Recipient.RecipientID] = h
	}
	for k, x := range []struct {
		role, kind string
		recipient  OwnerFeeRecipientV1
		credit     int64
		after      string
	}{
		{"MAKER", "REFERRAL", *maker.Referral, 7499, "7599"},
		{"MAKER", "TREASURY", maker.Treasury, 15001, "15201"},
		{"TAKER", "REFERRAL", *taker.Referral, 14998, "22597"},
		{"TAKER", "TREASURY", taker.Treasury, 30002, "45203"},
	} {
		old := current[x.recipient.RecipientID]
		id := old.Recipient
		afterSHA := feeReceiptFixtureDigestV1("posting-" + bigIndexFeeV1(k))
		r := OwnerFeeRecipientPostingV1{1, OwnerFeeLaneV1, ownerModeDigestV3(raw), f.Effect.EffectID, x.role, x.kind, id.RecipientID, id.CustodyRef, id.ApprovalRef, id.ApprovalSHA256, id.CustodyVersion, id.CustodyVersion + 1, id.CustodySHA256, afterSHA, old.CreditedRaw, x.after, x.credit}
		b := feeFixtureJSONBLikeV1(t, r)
		info.postings = append(info.postings, b)
		info.postingPins = append(info.postingPins, ownerModeDigestV3(b))
		id.CustodyVersion++
		id.CustodySHA256 = afterSHA
		current[id.RecipientID] = OwnerFeeRecipientHeadV1{id, x.after}
	}
	info.tails = []OwnerFeeRecipientHeadV1{current[maker.Referral.RecipientID], current[maker.Treasury.RecipientID]}
	return info
}
func bigIndexFeeV1(k int) string { return []string{"one", "two", "three", "four"}[k] }
func (f feeConservationFixtureV1) verify() bool {
	return VerifyOwnerFeeFillReceiptConservationV1(f.rawPlan, f.legs, f.proofs, f.postings, f.postingPins, f.heads, f.tails)
}

func TestFeeOriginalLegReceiptConservationV1(t *testing.T) {
	f := feeMakeConservationFixtureV1(t)
	if !f.verify() {
		t.Fatal("exact before/after component and shared recipient chain refused")
	}
	// A one-atom execution escrow shortfall cannot use released position
	// risk or position bankruptcy fees, even if all current balances match.
	f.proofs[0].Before.OpeningRaw = 22499
	f.proofs[0].Before.HeldRaw = "12022499"
	r := feeTestLegReceiptV1(ownerModeDigestV3(f.rawPlan), "MAKER", f.inner.Fills[0], f.plan.Fills[0].MakerAllocation, f.proofs[0])
	f.legs[0] = feeFixtureJSONBLikeV1(t, r)
	f.proofs[0].OriginalSHA256 = ownerModeDigestV3(f.legs[0])
	if f.verify() {
		t.Fatal("one missing execution-fee atom borrowed")
	}
	f = feeMakeConservationFixtureV1(t)
	// Tamper with actual fee debit while retaining a matching raw hash.
	f.proofs[1].After.TotalRaw = "99955001"
	r = feeTestLegReceiptV1(ownerModeDigestV3(f.rawPlan), "TAKER", f.inner.Fills[0], f.plan.Fills[0].TakerAllocation, f.proofs[1])
	f.legs[1] = feeFixtureJSONBLikeV1(t, r)
	f.proofs[1].OriginalSHA256 = ownerModeDigestV3(f.legs[1])
	if f.verify() {
		t.Fatal("one atom missing from actual payer debit")
	}
}
func TestFeeOriginalRecipientChainV1(t *testing.T) {
	f := feeMakeConservationFixtureV1(t)
	// Reuse original prehead instead of actual prior credit head, while
	// keeping receipt SHA exact. Repeated recipient cannot double credit.
	var r OwnerFeeRecipientPostingV1
	if json.Unmarshal(f.postings[2], &r) != nil {
		t.Fatal("bad fixture")
	}
	h := f.heads[0]
	r.CustodyVersionBefore = h.Recipient.CustodyVersion
	r.CustodyVersionAfter = r.CustodyVersionBefore + 1
	r.CustodySHA256Before = h.Recipient.CustodySHA256
	r.CreditedBeforeRaw = h.CreditedRaw
	r.CreditedAfterRaw = "15098"
	f.postings[2] = feeFixtureJSONBLikeV1(t, r)
	f.postingPins[2] = ownerModeDigestV3(f.postings[2])
	if f.verify() {
		t.Fatal("repeated recipient reused initial prehead")
	}
	f = feeMakeConservationFixtureV1(t)
	if json.Unmarshal(f.postings[3], &r) != nil {
		t.Fatal("bad fixture")
	}
	r.CreditRaw++
	r.CreditedAfterRaw = "45204"
	f.postings[3] = feeFixtureJSONBLikeV1(t, r)
	f.postingPins[3] = ownerModeDigestV3(f.postings[3])
	f.tails[1].CreditedRaw = "45204"
	if f.verify() {
		t.Fatal("one uncollected treasury atom accepted")
	}
	f = feeMakeConservationFixtureV1(t)
	f.postingPins[1] = f.postingPins[0]
	if f.verify() {
		t.Fatal("duplicate original posting identity accepted")
	}
}
func TestFeeOrderOnlyReserveCancelNoRevenueV1(t *testing.T) {
	f := feeMakeConservationFixtureV1(t)
	p := f.proofs[1].Policy
	before := OwnerFeeLegStateV1{0, 2, feeReceiptFixtureDigestV1("pre-reserve"), "100000000", "0", 0, 0, 0, 0}
	reserved := OwnerFeeLegStateV1{1, 3, feeReceiptFixtureDigestV1("reserved"), "100000000", "36135000", 300000000, 30000000, 6000000, 135000}
	if !CheckOwnerFeeOrderOnlyV1("reserve", 300000000, f.taker, p, before, reserved, 0, 0, 0) {
		t.Fatal("reserve exact components refused")
	}
	canceled := OwnerFeeLegStateV1{2, 4, feeReceiptFixtureDigestV1("canceled"), "100000000", "0", 0, 0, 0, 0}
	if !CheckOwnerFeeOrderOnlyV1("cancel", 300000000, f.taker, p, reserved, canceled, 0, 0, 0) {
		t.Fatal("cancel exact unused release refused")
	}
	if CheckOwnerFeeOrderOnlyV1("cancel", 300000000, f.taker, p, reserved, canceled, 1, 0, 1) {
		t.Fatal("cancel revenue")
	}
	reserved.OpeningRaw--
	reserved.HeldRaw = "36134999"
	if CheckOwnerFeeOrderOnlyV1("reserve", 300000000, f.taker, p, before, reserved, 0, 0, 0) {
		t.Fatal("one atom short reserve")
	}
}
