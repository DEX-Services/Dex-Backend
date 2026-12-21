package repo

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

func TestNativeV1WalletRetirementSourceCountsPreserveUnknown(t *testing.T) {
	if os.Getenv("BITDX_WALLET_RETIREMENT_NATIVE") != "1" {
		t.Skip("separate disposable PG18 fixture only")
	}
	work := os.Getenv("BITDX_WALLET_RETIREMENT_TEST_DIR")
	resolved, e := filepath.EvalSymlinks(work)
	st, se := os.Lstat(work)
	if e != nil || se != nil || resolved != work || filepath.Dir(work) != "/tmp" ||
		!strings.HasPrefix(filepath.Base(work), "bitdx-v1-wallet-count-native-") || !st.IsDir() || st.Mode().Perm() != 0700 {
		t.Fatal("not the exact isolated fixture")
	}
	const db = "bitdx_v1_wallet_retirement_fixture"
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	readDSN := os.Getenv("DEX_V1_WALLET_RETIREMENT_READER_DSN")
	ownerDSN := os.Getenv("DEX_V1_WALLET_RETIREMENT_OWNER_DSN")
	parse := func(txt, user, host string, secure bool) *pgxpool.Config {
		t.Helper()
		c, e := pgxpool.ParseConfig(txt)
		if e != nil || c.ConnConfig.Database != db || c.ConnConfig.User != user || c.ConnConfig.Host != host ||
			len(c.ConnConfig.Fallbacks) != 0 || (secure && (c.ConnConfig.TLSConfig == nil || c.ConnConfig.TLSConfig.InsecureSkipVerify ||
			c.ConnConfig.TLSConfig.ServerName != "127.0.0.1" || (len(c.ConnConfig.TLSConfig.Certificates) == 0 && c.ConnConfig.TLSConfig.GetClientCertificate == nil))) {
			t.Fatal("connection escaped isolated scope")
		}
		return c
	}
	owner := parse(ownerDSN, "bitdx_fixture_owner", work, false)
	reader := parse(readDSN, V1WalletRetirementReaderRole, "127.0.0.1", true)
	if owner.ConnConfig.Port != reader.ConnConfig.Port {
		t.Fatal("fixture ports differ")
	}
	admin, e := pgxpool.NewWithConfig(ctx, owner)
	if e != nil {
		t.Fatal(e)
	}
	defer admin.Close()
	rpool, e := pgxpool.NewWithConfig(ctx, reader)
	if e != nil {
		t.Fatal(e)
	}
	defer rpool.Close()
	var actual string
	if e = admin.QueryRow(ctx, "SELECT current_setting('data_directory')").Scan(&actual); e != nil || actual != filepath.Join(work, "data") {
		t.Fatal("not the isolated owned PG data directory")
	}
	do := func(statement string, args ...any) {
		t.Helper()
		if _, e := admin.Exec(ctx, statement, args...); e != nil {
			t.Fatal(e)
		}
	}
	stamp := time.Now().UTC().Truncate(time.Microsecond).Add(-time.Minute)
	do(`INSERT INTO public.user_balances(user_id,market_type,updated_at,"BI2XUSD","BI2XUSD_locked","USDC","USDC_locked") VALUES
  ('fixture-fut-user-not-for-export','FUTURES',$1,100000000,20000000,0,0),
  ('fixture-fut-other-not-for-export','FUTURES',$1,200000000,0,30,-1),
  ('fixture-spot-not-for-export','SPOT',$1,99,10,0,0),
  ('fixture-unknown-not-for-export','UNRECOGNIZED',$1,2,1,0,0)`, stamp)
	do("INSERT INTO public.internal_idempotency_keys VALUES ('/internal/settlement/fill','fixture-order-key-not-for-export',$1,$2),"+
		"('/internal/settlement/fill','fixture-other-key-not-for-export','opaque fixture receipt',$2),"+
		"('/internal/balance/lock','fixture-lock-not-for-export','fixture combined market',$2),"+
		"('/internal/balance/unlock','fixture-unlock-not-for-export','fixture combined market',$2),"+
		"('/internal/balance/spot-settle','fixture-unrelated-spot','not in scope',$2)", strings.Repeat("a", 64), stamp)

	pub, priv, e := ed25519.GenerateKey(rand.Reader)
	if e != nil {
		t.Fatal(e)
	}
	pins, _ := json.Marshal(v1WalletCountPins{Version: 1, PublicKey: pub})
	pinDigest := bi2xInspectionSHA(pins)
	f := V1WalletRetirementCountFence{Version: 1, Source: "wallet", Release: "fixture-independent-retirement-release",
		Database: db, TLSName: "127.0.0.1", Reader: V1WalletRetirementReaderRole, Fence: strings.Repeat("c", 64), EngineCheckpointHead: strings.Repeat("d", 64),
		ReleaseEpoch: 5, LegacyGeneration: 12, FencedUnix: time.Now().Unix() - 5, Expires: time.Now().Unix() + 60,
		WalletWriterStopped: true, Symbols: append([]string(nil), v1WalletCountContracts...)}
	sign := func(v V1WalletRetirementCountFence) V1WalletRetirementSignedCountFence {
		return V1WalletRetirementSignedCountFence{Fence: v, Signature: ed25519.Sign(priv, V1WalletRetirementFenceSigningBytes(v))}
	}
	p := func(x string) *string { return &x }
	obs := v1WalletCountObservation{FuturesWalletRows: 2, UnknownMarketTypeWalletRows: 1, LastWalletBalanceUpdateUS: stamp.UnixMicro(),
		HistoricalUnattributedFillCompletionReceipts: 2, HistoricalUnattributedLockCompletionReceipts: 1, HistoricalUnattributedUnlockCompletionReceipts: 1,
		UnknownFillCompletionFingerprintRows: 1, LastScopedCompletionReceiptUS: stamp.UnixMicro(),
		Assets: []v1WalletAssetObservation{{Asset: "BI2X", ObservedLockedRaw: p("0")},
			{Asset: "BI2XUSD", NonzeroCashCells: 2, PositiveLockedCells: 1, ObservedLockedRaw: p("20000000")},
			{Asset: "BTC", ObservedLockedRaw: p("0")}, {Asset: "USDC", NonzeroCashCells: 1, InvalidCashOrLockCells: 1}, {Asset: "USDT", ObservedLockedRaw: p("0")}}}
	finish := func(v V1WalletRetirementCountFence, o v1WalletCountObservation) V1WalletRetirementSignedCountFence {
		v.ExpectedSourceHead = v1WalletRetirementSourceHead(v, o)
		return sign(v)
	}
	export := func(sf V1WalletRetirementSignedCountFence) V1WalletRetirementCountExport {
		t.Helper()
		got, e := ExportV1WalletRetirementCounts(ctx, readDSN, pins, pinDigest, sf)
		if e != nil || got.CanRetire || got.NativeWalletWriterGenerationKnown || !got.WalletSourceOnly || !got.Unsigned || len(got.Rows) != 10 ||
			got.ExternallyApprovedEngineCheckpointHead != f.EngineCheckpointHead || got.LegacyGeneration != f.LegacyGeneration || got.ExpectedAndVerifiedWalletCountHead != sf.Fence.ExpectedSourceHead {
			t.Fatal("exact bounded aggregate source refused or overclaimed", e)
		}
		for j, row := range got.Rows {
			if row.Symbol != f.Symbols[j] || row.ActiveOrderHolds != nil || row.ActivePositionHolds != nil || row.CashWalletRows != nil || row.PendingWalletPostings != nil {
				t.Fatal("invented contract wallet attribution")
			}
		}
		b, e := json.Marshal(got)
		if e != nil {
			t.Fatal(e)
		}
		if bytes.Contains(b, []byte("not-for-export")) || bytes.Contains(b, []byte("opaque fixture receipt")) ||
			!bytes.Contains(b, []byte(`"pendingWalletPostings":null`)) {
			t.Fatal("raw identity leaked, or unknown was not null")
		}
		return got
	}
	deny := func(sf V1WalletRetirementSignedCountFence, why string) {
		t.Helper()
		o, e := ExportV1WalletRetirementCounts(ctx, readDSN, pins, pinDigest, sf)
		if !errors.Is(e, errV1WalletRetirementCount) || len(o.Rows) != 0 {
			t.Fatalf("disallowed source case %s exported a result", why)
		}
	}
	original := finish(f, obs)
	nonzero := export(original)
	a := nonzero.UnattributedWalletSource
	if a.Assets[1].ObservedLockedRaw == nil || *a.Assets[1].ObservedLockedRaw != "20000000" || a.Assets[3].ObservedLockedRaw != nil ||
		a.UnknownMarketTypeWalletRows != 1 || a.HistoricalUnattributedFillCompletionReceipts != 2 || a.UnknownFillCompletionFingerprintRows != 1 {
		t.Fatal("unattributed cash, asset and receipt types merged")
	}
	if _, e = rpool.Exec(ctx, "SELECT user_id FROM public.user_balances"); e == nil {
		t.Fatal("aggregate role can read raw wallet IDs")
	}
	if _, e = rpool.Exec(ctx, "UPDATE public.user_balances SET updated_at=updated_at WHERE false"); e == nil {
		t.Fatal("aggregate role can write wallets")
	}
	changed := original
	changed.Fence.LegacyGeneration++
	deny(changed, "altered generation signature")
	wrongScope := original.Fence
	wrongScope.Symbols = append([]string(nil), wrongScope.Symbols[:9]...)
	deny(sign(wrongScope), "missing tenth Futures contract")
	fExpired := original.Fence
	fExpired.FencedUnix = time.Now().Unix() - 90
	fExpired.Expires = time.Now().Unix() - 5
	deny(sign(fExpired), "expired fence")

	do(`UPDATE public.user_balances SET "BI2XUSD_locked"=0 WHERE user_id='fixture-fut-user-not-for-export'`)
	deny(original, "changed wallet count head")
	obs.Assets[1].ObservedLockedRaw = p("0")
	obs.Assets[1].PositiveLockedCells = 0
	zero := finish(f, obs)
	got := export(zero)
	if got.UnattributedWalletSource.Assets[1].ObservedLockedRaw == nil || *got.UnattributedWalletSource.Assets[1].ObservedLockedRaw != "0" {
		t.Fatal("observed known-asset zero erased or converted to retirement")
	}
	do("GRANT SELECT ON public.user_balances TO bitdx_v1_wallet_retirement_reader")
	deny(zero, "overbroad live role")
	do("REVOKE SELECT ON public.user_balances FROM bitdx_v1_wallet_retirement_reader")
	_ = export(zero)
	do("REVOKE SELECT ON public.internal_idempotency_keys FROM bitdx_v1_wallet_retirement_owner")
	deny(zero, "missing exact canonical source authority")
	t.Log("V1_WALLET_RETIREMENT_NATIVE_COUNTS_PASS nonzero and known aggregate zero, null all ten, historical receipts unattributed, exact pinned head/signature, no raw rows")
}
