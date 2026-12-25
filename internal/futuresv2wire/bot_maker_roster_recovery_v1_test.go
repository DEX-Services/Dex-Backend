package futuresv2wire

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestBotMakerRosterPositiveShapeAndMissingChainV1(t *testing.T) {
	h := strings.Repeat("a", 64)
	h2 := strings.Repeat("b", 64)
	scope := BotMakerRosterScopeV1{ReaderApprovalRef: "approval", BotID: "bot", OwnerID: "owner", BotSpecSHA256: h, RootSHA256: h, RosterSHA256: h, ReleaseRef: "rel", ReleaseEpoch: 1, Symbol: "BTC-BI2XUSD", WriterID: "writer", WriterGeneration: 1, LeaseSHA256: h}
	entry := BotMakerRosterEntryV1{OrderID: OwnerModeOrderIDV3(scope.Symbol, scope.ReleaseRef, scope.OwnerID, "client"), ClientID: "client", ChildPlanID: h, CycleBindingSHA256: h, PlanSHA256: h, GrantEvidenceSHA256: h}
	raw := func(v any) json.RawMessage {
		b, e := json.Marshal(v)
		if e != nil {
			t.Fatal(e)
		}
		return b
	}
	f := BotMakerFillV1{PlanSHA256: h2, OutcomeSHA256: h2, EffectID: "effect", TradeID: "trade", ReceiptSHA256: h2, NativeTxSHA256: h2, VersionBefore: 1, VersionAfter: 2, AvailableQtyRaw: 10, QtyRaw: 10, PriceRaw: 100, PostSourceSequence: 3, PostBookSequence: 3, PostSourceSHA256: h2, PostBookSHA256: h2}
	o := BotMakerOrderReadV1{Scope: raw(entry), State: "FILLED", OrderType: "LIMIT", Side: "LONG", PriceRaw: 100, MaxPriceRaw: 100, Leverage: 10, QtyRaw: 10, FilledRaw: 10, OrderVersion: 2, OriginalOutcomeSHA256: h, OriginalTxSHA256: h,
		OriginalPostSourceSequence: 2, OriginalPostBookSequence: 2, OriginalPostSourceSHA256: h, OriginalPostBookSHA256: h, MakerFills: []json.RawMessage{raw(f)}, Terminal: json.RawMessage(`{"kind":"NONE"}`)}
	r := BotMakerRosterReadV1{Version: 1, BotMakerRosterScopeV1: scope, CurrentSourceSequence: 4, CurrentBookSequence: 4, CurrentSourceSHA256: h2, CurrentBookSHA256: h2, ReadExpiresUnix: 10}
	encode := func(q BotMakerOrderReadV1) []byte { r.Orders = []json.RawMessage{raw(q)}; return raw(r) }
	// Shape only. This is deliberately not a signed/native/authority proof.
	if _, e := DecodeBotMakerRosterV1(encode(o)); e != nil {
		t.Fatal(e)
	}
	for name, mut := range map[string]func(*BotMakerOrderReadV1){
		"missing-fill":   func(q *BotMakerOrderReadV1) { q.MakerFills = []json.RawMessage{} },
		"duplicate-fill": func(q *BotMakerOrderReadV1) { q.MakerFills = append(q.MakerFills, q.MakerFills[0]) },
		"wrong-version": func(q *BotMakerOrderReadV1) {
			x := f
			x.VersionBefore = 2
			x.VersionAfter = 3
			q.MakerFills = []json.RawMessage{raw(x)}
		},
		"wrong-remaining": func(q *BotMakerOrderReadV1) { x := f; x.AvailableQtyRaw = 9; q.MakerFills = []json.RawMessage{raw(x)} },
		"wrong-filled":    func(q *BotMakerOrderReadV1) { q.FilledRaw = 9; q.CanceledRaw = 1 },
		"wrong-order":     func(q *BotMakerOrderReadV1) { x := entry; x.ClientID = "other"; q.Scope = raw(x) },
		"inferred-cancel": func(q *BotMakerOrderReadV1) {
			q.State = "CANCELED"
			q.FilledRaw = 0
			q.CanceledRaw = 10
			q.MakerFills = []json.RawMessage{}
		},
	} {
		t.Run(name, func(t *testing.T) {
			q := o
			mut(&q)
			if _, e := DecodeBotMakerRosterV1(encode(q)); e == nil {
				t.Fatal("unproved roster accepted")
			}
		})
	}
	if _, e := VerifyBotMakerRosterV1(BotMakerRosterPinV1{}, BotMakerRosterInputsV1{Reader: encode(o)}, nil, nil, 1); e == nil {
		t.Fatal("unsigned reader considered authority")
	}
}
