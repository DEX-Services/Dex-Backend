//go:build darwin || linux

package api

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/tls"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"testing"

	"github.com/dex/dex-backend/internal/engineclient"
	wallet "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

func nativeStandardHTTPPartialCancel(t *testing.T, ctx context.Context, admin *pgxpool.Pool, fixture *pgxpool.Config,
	root string, maker repo.StandardV2OwnedRequest, symbol, release string, ep int64, writer string, gen int, token string) {
	t.Helper()
	const intent = "fixture-native-exact-partial-cancel"
	consent := strings.Repeat("7", 64)
	var version, qty, filled, openHold, position int64
	const orderFacts = "SELECT o.version,o.order_qty,o.filled_qty,(o.risk_raw+o.fee_raw+o.opening_raw)::bigint,(SELECT coalesce(sum(position_locked_raw),0)::bigint FROM bitdx_v2_authority.ordinary_position_holds_v1 p WHERE p.user_id=o.user_id) FROM bitdx_v2_authority.ordinary_order_holds_v1 o WHERE o.order_id=$1 AND o.user_id=$2"
	if e := admin.QueryRow(ctx, orderFacts, maker.OrderID, maker.Account).Scan(&version, &qty, &filled, &openHold, &position); e != nil ||
		version != 2 || filled <= 0 || filled >= qty || openHold <= 0 || position <= 0 {
		t.Fatalf("native cancellation needs an actually partially filled order: %d/%d/%d/%d/%d %v", version, qty, filled, openHold, position, e)
	}
	// Independently staged synthetic authority: the callback does not mint
	// intent from the HTTP session or from a caller-selected owner.
	identity, _ := json.Marshal([]any{"futures-v2-cancel-v1", release, ep, symbol, maker.Account, maker.OrderID, version, intent, consent})
	effect := sha256.Sum256(identity)
	cmd := wallet.Command{Version: wallet.Version, Kind: "cancel", EffectID: "cancel-v2-" + hex.EncodeToString(effect[:]),
		Symbol: symbol, UserID: maker.Account, OrderID: maker.OrderID, ExpectedVersion: version}
	wire, _ := json.Marshal(cmd)
	digest := sha256.Sum256(wire)
	if _, e := admin.Exec(ctx, "INSERT INTO bitdx_v2_authority.ordinary_hold_intents_v1(effect_id,release_ref,release_epoch,symbol,user_id,order_id,action,expected_version,command_digest,expires_at,source_ref) VALUES($1,$2,$3,$4,$5,$6,'cancel',$7,$8,clock_timestamp()+interval '1 minute','fixture-native-independent-cancel')",
		cmd.EffectID, release, ep, symbol, maker.Account, maker.OrderID, version, digest[:]); e != nil {
		t.Fatal(e)
	}
	nativeAuthority := os.Getenv("BITDX_NATIVE_OWNED_CANCEL_AUTHORITY") == "1"
	if nativeAuthority {
		if _, e := admin.Exec(ctx, "INSERT INTO bitdx_v2_authority.ordinary_owned_cancel_approvals_v1(intent_id,consent_digest,effect_id,release_ref,release_epoch,symbol,order_id,account_id,expected_version,command_digest,consent_authority_ref,consent_evidence_ref,approved_at,expires_at) VALUES($1,decode($2,'hex'),$3,$4,$5,$6,$7,$8,$9,$10,'fixture-independent-cancel-authority','fixture-verified-signature',clock_timestamp(),clock_timestamp()+interval '1 minute')",
			intent, consent, cmd.EffectID, release, ep, symbol, maker.OrderID, maker.Account, version, digest[:]); e != nil {
			t.Fatal(e)
		}
	}
	body, _ := json.Marshal(tradeCancelRequest{Symbol: symbol, Market: "FUTURES", OrderID: maker.OrderID,
		V2CancelIntentID: intent, V2CancelConsentDigest: consent, V2ExpectedVersion: version})
	activePool := admin
	const ur = "spiffe://fixture.local/cancel-matcher"
	newPrivate := func(pool *pgxpool.Pool) (*httptest.Server, *http.Client) {
		t.Helper()
		g := StandardV2SettlementEndpointGrant{Contract: symbol, Writer: writer, ClientURI: ur, ReleaseRef: release, ReleaseEpoch: ep}
		mux := http.NewServeMux()
		mux.Handle(StandardFuturesV2OwnedCancelResolvePath, nativeOwnedCancelAuthorityEndpoint(t, pool, g, false))
		mux.Handle(StandardFuturesV2OwnedCancelExecutePath, nativeOwnedCancelAuthorityEndpoint(t, pool, g, true))
		f := newNativeSettlementInteropTLS(t, ur)
		srv := httptest.NewUnstartedServer(mux)
		srv.TLS = &tls.Config{MinVersion: tls.VersionTLS13, ClientAuth: tls.RequireAndVerifyClientCert, ClientCAs: f.ca, Certificates: []tls.Certificate{f.server}}
		srv.StartTLS()
		t.Cleanup(srv.Close)
		cl := srv.Client()
		cl.Transport.(*http.Transport).TLSClientConfig.Certificates = []tls.Certificate{f.writer}
		return srv, cl
	}
	var native *httptest.Server
	var nativeClient *http.Client
	if nativeAuthority {
		native, nativeClient = newPrivate(admin)
	}
	callPrivate := func(in StandardFuturesV2CancelInput, path string, lease string, want int) (StandardFuturesV2CancelResult, error) {
		var out StandardFuturesV2CancelResult
		body, _ := json.Marshal(in)
		q, e := http.NewRequestWithContext(ctx, http.MethodPost, native.URL+path, bytes.NewReader(body))
		if e != nil {
			return out, e
		}
		q.Header.Set("Content-Type", "application/json")
		q.Header.Set("X-BitDx-Writer", writer)
		q.Header.Set("X-BitDx-Writer-Epoch", strconv.Itoa(gen))
		q.Header.Set("X-BitDx-Lease-Token", lease)
		resp, e := nativeClient.Do(q)
		if e != nil {
			return out, e
		}
		defer resp.Body.Close()
		if resp.StatusCode != want {
			raw, _ := io.ReadAll(io.LimitReader(resp.Body, 512))
			return out, errors.New("unexpected private owned cancel HTTP " + strconv.Itoa(resp.StatusCode) + " " + string(raw))
		}
		if want == 200 {
			e = json.NewDecoder(resp.Body).Decode(&out)
		}
		return out, e
	}
	walletToken := sha256.Sum256([]byte(token))
	lost := true
	firstCalls := 0
	sink := testCancelSink(func(ctx context.Context, in StandardFuturesV2CancelInput) (StandardFuturesV2CancelResult, error) {
		var out StandardFuturesV2CancelResult
		if in.Command != cmd || in.CommandDigest != hex.EncodeToString(digest[:]) || in.ReleaseRef != release || in.ReleaseEpoch != ep ||
			in.IntentID != intent || in.ConsentDigest != consent {
			return out, repo.ErrStandardV2WriteConflict
		}
		if nativeAuthority {
			if lost {
				if _, e := callPrivate(in, StandardFuturesV2OwnedCancelResolvePath, strings.Repeat("0", 43), 409); e != nil {
					t.Error(e)
					return out, e
				}
			}
			resolved, e := callPrivate(in, StandardFuturesV2OwnedCancelResolvePath, token, 200)
			if e != nil {
				t.Error(e)
				return out, e
			}
			if lost && (resolved.Receipt != (wallet.Receipt{}) || resolved.OpenHoldAfterRaw != openHold || resolved.ReleasedRaw != 0) {
				t.Error("read-only resolver fabricated terminal cancellation")
				return out, errors.New("nonterminal owned proof inconsistent")
			}
			out, e = callPrivate(in, StandardFuturesV2OwnedCancelExecutePath, token, 200)
			if e != nil {
				t.Error(e)
				return out, e
			}
			if out.Receipt.Replayed == lost || out.ReleasedRaw != openHold || out.FilledAfterRaw != filled || out.PositionHoldAfterRaw != position {
				t.Error("native scoped cancellation did not preserve exact partial state")
				return out, errors.New("native scoped cancellation did not preserve exact partial state")
			}
			if lost {
				firstCalls++
				lost = false
				return StandardFuturesV2CancelResult{}, errors.New("synthetic reply lost after scoped cancellation commit")
			}
			return out, nil
		}
		tx, e := activePool.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable})
		if e != nil {
			return out, e
		}
		defer tx.Rollback(ctx)
		var raw []byte
		if e = tx.QueryRow(ctx, "SELECT bitdx_v2_authority.apply_ordinary_order_hold_v1($1,$2,$3,$4,$5,$6,$7,$8)",
			release, ep, symbol, gen, writer, cmd.EffectID, wire, walletToken[:]).Scan(&raw); e != nil {
			return out, e
		}
		if e = json.Unmarshal(raw, &out.Receipt); e != nil {
			return out, e
		}
		if e = tx.QueryRow(ctx, "SELECT generation,wallet_total::bigint,(locked_before-locked_after)::bigint FROM bitdx_v2_authority.ordinary_hold_receipts_v1 WHERE effect_id=$1 AND release_ref=$2 AND release_epoch=$3 AND user_id=$4 AND order_id=$5 AND command_digest=$6",
			cmd.EffectID, release, ep, maker.Account, maker.OrderID, digest[:]).Scan(&out.WriterGeneration, &out.WalletTotalBeforeRaw, &out.ReleasedRaw); e != nil {
			return out, e
		}
		var nowVersion int64
		if e = tx.QueryRow(ctx, orderFacts, maker.OrderID, maker.Account).Scan(&nowVersion, &out.QtyRaw, &out.FilledAfterRaw, &out.OpenHoldAfterRaw, &out.PositionHoldAfterRaw); e != nil {
			return out, e
		}
		if e = tx.QueryRow(ctx, "SELECT \"BI2XUSD\"::bigint FROM public.user_balances WHERE user_id=$1 AND market_type='FUTURES'", maker.Account).Scan(&out.WalletTotalAfterRaw); e != nil {
			return out, e
		}
		if nowVersion != version+1 || out.ReleasedRaw != openHold {
			return out, errors.New("native cancellation custody mismatched")
		}
		if e = tx.Commit(ctx); e != nil {
			return out, e
		}
		if lost {
			if out.Receipt.Replayed {
				return out, errors.New("first attempt was unexpected replay")
			}
			firstCalls++
			lost = false
			return StandardFuturesV2CancelResult{}, errors.New("synthetic reply lost after PostgreSQL commit")
		}
		if !out.Receipt.Replayed {
			return out, errors.New("repeat performed a new mutation")
		}
		out.ReleaseRef, out.ReleaseEpoch, out.Account, out.OrderID = release, ep, maker.Account, maker.OrderID
		out.IntentID, out.ConsentDigest, out.CommandDigest = intent, consent, hex.EncodeToString(digest[:])
		out.FilledBeforeRaw, out.OpenHoldBeforeRaw, out.PositionHoldBeforeRaw = filled, openHold, position
		return out, nil
	})
	conf := StandardFuturesV2CancelConfig{Enabled: true, SymbolsCSV: symbol, ReleaseRef: release, ReleaseEpoch: ep}
	makeHandler := func() func(string, int) {
		t.Helper()
		ts, jwt := newTestTradeServer(t, func(w http.ResponseWriter, r *http.Request) { t.Error("native cancellation routed to V1") })
		var e error
		ts.StandardCancelV2, e = NewStandardFuturesV2CancelGateway(conf, sink)
		if e != nil {
			t.Fatal(e)
		}
		m := http.NewServeMux()
		m.HandleFunc("/trade/cancel", ts.Cancel)
		return func(account string, code int) {
			t.Helper()
			resp := httptest.NewRecorder()
			m.ServeHTTP(resp, sessionRequest(t, jwt, account, http.MethodPost, "/trade/cancel", string(body)))
			if resp.Code != code {
				t.Fatalf("native cancel HTTP %d want %d: %s", resp.Code, code, resp.Body.String())
			}
			if code == 200 {
				var out engineclient.OrderResponse
				if e := json.Unmarshal(resp.Body.Bytes(), &out); e != nil || out.Filled != renderV2CancelFill(filled) || out.OrderID != maker.OrderID || out.Status != "CANCELLED" {
					t.Fatal("wrong native cancellation response", out, e)
				}
			}
		}
	}
	first := makeHandler()
	first("unowned-fixture-account", 409)
	first(maker.Account, 503)
	if firstCalls != 1 {
		t.Fatal("cancel never committed before reply loss")
	}
	pg := os.Getenv("BITDX_LAB_PG_BIN")
	if pg == "" {
		pg = "/Library/PostgreSQL/18/bin"
	}
	restart := exec.CommandContext(ctx, filepath.Join(pg, "pg_ctl"), "-D", filepath.Join(root, "data"), "-l", filepath.Join(root, "postgres.log"), "-m", "fast", "-w", "restart")
	if out, e := restart.CombinedOutput(); e != nil {
		t.Fatalf("disposable PostgreSQL restart failed: %v\n%s", e, out)
	}
	admin.Reset()
	pool, e := pgxpool.NewWithConfig(ctx, fixture.Copy())
	if e != nil {
		t.Fatal(e)
	}
	defer pool.Close()
	activePool = pool
	if nativeAuthority {
		native, nativeClient = newPrivate(pool)
	}

	retry := makeHandler()
	retry(maker.Account, 200)
	retry(maker.Account, 200)
	var n, held, fill, remaining, positionNow int64
	if e = pool.QueryRow(ctx, "SELECT (SELECT count(*) FROM bitdx_v2_authority.ordinary_hold_receipts_v1 WHERE effect_id=$1),coalesce(sum(risk_raw+fee_raw+opening_raw),0),max(filled_qty),max(remaining_qty),(SELECT coalesce(sum(position_locked_raw),0) FROM bitdx_v2_authority.ordinary_position_holds_v1 WHERE user_id=$3) FROM bitdx_v2_authority.ordinary_order_holds_v1 WHERE order_id=$2",
		cmd.EffectID, maker.OrderID, maker.Account).Scan(&n, &held, &fill, &remaining, &positionNow); e != nil || n != 1 || held != 0 || fill != filled || remaining != 0 || positionNow != position || firstCalls != 1 {
		t.Fatalf("native replay changed durable cancellation or position: %d/%d/%d/%d/%d: %v", n, held, fill, remaining, positionNow, e)
	}
	t.Logf("normal HTTP native fixture canceled only the remaining %d quote atoms; filled %d, position hold %d, one receipt after PostgreSQL restart", openHold, filled, position)
}
