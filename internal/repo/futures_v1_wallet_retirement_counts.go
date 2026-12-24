package repo

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"math/big"
	"slices"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

const V1WalletRetirementReaderRole = "bitdx_v1_wallet_retirement_reader"
const v1WalletRetirementProc = "bitdx_v1_wallet_retirement.observe_wallet_counts_v1()"

var errV1WalletRetirementCount = errors.New("independent read-only wallet retirement source proof unavailable")
var v1WalletCountContracts = []string{"ADA-BI2XUSD", "AVAX-BI2XUSD", "BI2X-BI2XUSD", "BTC-BI2XUSD", "DOGE-BI2XUSD", "ETH-BI2XUSD", "LINK-BI2XUSD", "SOL-BI2XUSD", "TAO-BI2XUSD", "XRP-BI2XUSD"}
var v1WalletCountAssets = []string{"BI2X", "BI2XUSD", "BTC", "USDC", "USDT"}

type V1WalletRetirementCountFence struct {
	Version                                                                                     int
	Source, Release, Database, TLSName, Reader, Fence, EngineCheckpointHead, ExpectedSourceHead string
	ReleaseEpoch, LegacyGeneration, FencedUnix, Expires                                         int64
	WalletWriterStopped                                                                         bool
	Symbols                                                                                     []string
}
type V1WalletRetirementSignedCountFence struct {
	Fence     V1WalletRetirementCountFence
	Signature []byte
}
type v1WalletCountPins struct {
	Version   int
	PublicKey []byte
}

// Null is intentional. The legacy wallet does not store authoritative V1
// contract-scoped orders, positions, cash, or pending wallet postings.
type v1WalletCountRow struct {
	Symbol                string `json:"symbol"`
	ActiveOrderHolds      *int64 `json:"activeOrderHolds"`
	ActivePositionHolds   *int64 `json:"activePositionHolds"`
	CashWalletRows        *int64 `json:"cashWalletRows"`
	PendingWalletPostings *int64 `json:"pendingWalletPostings"`
}
type v1WalletAssetObservation struct {
	Asset                  string  `json:"asset"`
	NonzeroCashCells       int64   `json:"nonzeroCashCells"`
	PositiveLockedCells    int64   `json:"positiveLockedCells"`
	InvalidCashOrLockCells int64   `json:"invalidCashOrLockCells"`
	ObservedLockedRaw      *string `json:"observedLockedRaw"`
}
type v1WalletCountObservation struct {
	FuturesWalletRows                              int64                      `json:"futuresWalletRows"`
	UnknownMarketTypeWalletRows                    int64                      `json:"unknownMarketTypeWalletRows"`
	LastWalletBalanceUpdateUS                      int64                      `json:"lastWalletBalanceUpdateUS"`
	MissingFuturesWalletUpdateRows                 int64                      `json:"missingFuturesWalletUpdateRows"`
	Assets                                         []v1WalletAssetObservation `json:"assets"`
	HistoricalUnattributedFillCompletionReceipts   int64                      `json:"historicalUnattributedFillCompletionReceipts"`
	HistoricalUnattributedLockCompletionReceipts   int64                      `json:"historicalUnattributedLockCompletionReceipts"`
	HistoricalUnattributedUnlockCompletionReceipts int64                      `json:"historicalUnattributedUnlockCompletionReceipts"`
	UnknownFillCompletionFingerprintRows           int64                      `json:"unknownFillCompletionFingerprintRows"`
	LastScopedCompletionReceiptUS                  int64                      `json:"lastScopedCompletionReceiptUS"`
}

type V1WalletRetirementCountExport struct {
	Version                                                                    int
	Source, Release, Fence                                                     string
	ReleaseEpoch, LegacyGeneration, ObservedUnix                               int64
	ExternallyApprovedEngineCheckpointHead, ExpectedAndVerifiedWalletCountHead string
	Rows                                                                       []v1WalletCountRow
	UnattributedWalletSource                                                   v1WalletCountObservation
	Unsigned, WalletSourceOnly, NativeWalletWriterGenerationKnown, CanRetire   bool
	UnverifiedSources                                                          []string
}

func V1WalletRetirementFenceSigningBytes(f V1WalletRetirementCountFence) []byte {
	b, _ := json.Marshal(f)
	return append([]byte("BITDX_FUTURES_V1_WALLET_RETIREMENT_COUNT_FENCE_V1\n"), b...)
}

func v1WalletRetirementSourceHead(f V1WalletRetirementCountFence, o v1WalletCountObservation) string {
	b, _ := json.Marshal(struct {
		Release, Fence, EngineCheckpointHead string
		ReleaseEpoch, LegacyGeneration       int64
		Symbols                              []string
		Observation                          v1WalletCountObservation
	}{f.Release, f.Fence, f.EngineCheckpointHead, f.ReleaseEpoch, f.LegacyGeneration, f.Symbols, o})
	h := sha256.Sum256(append([]byte("BITDX_FUTURES_V1_WALLET_RETIREMENT_COUNT_HEAD_V1\n"), b...))
	return hex.EncodeToString(h[:])
}
func validateV1WalletCountFence(pins []byte, expectedPin string, s V1WalletRetirementSignedCountFence, now time.Time) bool {
	var p v1WalletCountPins
	h := sha256.Sum256(pins)
	f := s.Fence
	if expectedPin != hex.EncodeToString(h[:]) || !decodeCanonicalRecovery(pins, &p) || p.Version != 1 ||
		len(p.PublicKey) != ed25519.PublicKeySize || bytes.Equal(p.PublicKey, make([]byte, ed25519.PublicKeySize)) {
		return false
	}
	return f.Version == 1 && f.Source == "wallet" && recoveryID.MatchString(f.Release) && recoveryID.MatchString(f.Database) &&
		recoveryID.MatchString(f.TLSName) && f.Reader == V1WalletRetirementReaderRole && recoveryHex(f.Fence) && recoveryHex(f.EngineCheckpointHead) &&
		recoveryHex(f.ExpectedSourceHead) && f.ReleaseEpoch > 0 && f.LegacyGeneration > 0 && f.WalletWriterStopped && f.FencedUnix > 0 &&
		f.FencedUnix <= now.Unix() && now.Unix() < f.Expires && f.Expires-f.FencedUnix <= 300 && slices.Equal(f.Symbols, v1WalletCountContracts) &&
		ed25519.Verify(ed25519.PublicKey(p.PublicKey), V1WalletRetirementFenceSigningBytes(f), s.Signature)
}

func validV1WalletCountObservation(o v1WalletCountObservation, f V1WalletRetirementCountFence) bool {
	if o.FuturesWalletRows < 0 || o.UnknownMarketTypeWalletRows < 0 || o.MissingFuturesWalletUpdateRows < 0 || o.MissingFuturesWalletUpdateRows > o.FuturesWalletRows ||
		o.LastWalletBalanceUpdateUS < 0 || o.LastWalletBalanceUpdateUS/1000000 > f.FencedUnix ||
		o.HistoricalUnattributedFillCompletionReceipts < 0 || o.HistoricalUnattributedLockCompletionReceipts < 0 || o.HistoricalUnattributedUnlockCompletionReceipts < 0 ||
		o.UnknownFillCompletionFingerprintRows < 0 || o.UnknownFillCompletionFingerprintRows > o.HistoricalUnattributedFillCompletionReceipts ||
		o.LastScopedCompletionReceiptUS < 0 || o.LastScopedCompletionReceiptUS/1000000 > f.FencedUnix || len(o.Assets) != len(v1WalletCountAssets) {
		return false
	}
	for j, a := range o.Assets {
		if a.Asset != v1WalletCountAssets[j] || a.NonzeroCashCells < 0 || a.PositiveLockedCells < 0 || a.InvalidCashOrLockCells < 0 ||
			a.NonzeroCashCells > o.FuturesWalletRows || a.PositiveLockedCells > o.FuturesWalletRows || a.InvalidCashOrLockCells > o.FuturesWalletRows {
			return false
		}
		if a.InvalidCashOrLockCells > 0 {
			if a.ObservedLockedRaw != nil {
				return false
			}
			continue
		}
		if a.ObservedLockedRaw == nil || len(*a.ObservedLockedRaw) > 62 {
			return false
		}
		n, ok := new(big.Int).SetString(*a.ObservedLockedRaw, 10)
		if !ok || n.Sign() < 0 || n.String() != *a.ObservedLockedRaw || (n.Sign() == 0) != (a.PositiveLockedCells == 0) {
			return false
		}
	}
	return true
}

const v1WalletRetirementAccessCheck = `
SELECT current_setting('transaction_isolation')='serializable' AND current_setting('transaction_read_only')='on'
 AND current_database()=$1 AND current_user::text=$2 AND session_user=current_user
 AND NOT (r.rolsuper OR r.rolbypassrls OR r.rolreplication OR r.rolcreatedb OR r.rolcreaterole)
 AND owner.rolname='bitdx_v1_wallet_retirement_owner' AND NOT owner.rolcanlogin AND p.proowner=n.nspowner
 AND n.nspname='bitdx_v1_wallet_retirement' AND p.prosecdef AND p.prokind='f' AND NOT pg_has_role(r.oid,p.proowner,'MEMBER')
 AND EXISTS(SELECT 1 FROM unnest(p.proconfig) cfg WHERE replace(cfg,' ','')='search_path=pg_catalog,bitdx_v1_wallet_retirement,pg_temp')
 AND has_function_privilege(r.oid,p.oid,'EXECUTE')
 AND NOT EXISTS(SELECT FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE a.grantee=0 AND a.privilege_type='EXECUTE')
 AND NOT has_database_privilege(r.oid,(SELECT oid FROM pg_database WHERE datname=current_database()),'TEMP')
 AND NOT EXISTS(SELECT FROM pg_namespace sn WHERE sn.nspname NOT LIKE 'pg_%' AND sn.nspname<>'information_schema'
    AND has_schema_privilege(r.oid,sn.oid,'CREATE'))
 AND NOT EXISTS(SELECT FROM pg_proc extra WHERE extra.pronamespace=n.oid AND extra.oid<>p.oid
    AND has_function_privilege(r.oid,extra.oid,'EXECUTE'))
 AND NOT EXISTS(SELECT FROM pg_class c JOIN pg_namespace sn ON sn.oid=c.relnamespace
    WHERE sn.nspname NOT LIKE 'pg_%' AND sn.nspname<>'information_schema' AND c.relkind IN('r','p','v','m','f')
    AND (has_any_column_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE') OR has_table_privilege(r.oid,c.oid,'DELETE,TRUNCATE,TRIGGER,REFERENCES')))
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace JOIN pg_roles owner ON owner.oid=p.proowner
 JOIN pg_roles r ON r.rolname=current_user WHERE p.oid=to_regprocedure($3)
`

func oneV1WalletRetirementCount(ctx context.Context, pool *pgxpool.Pool, f V1WalletRetirementCountFence) (v1WalletCountObservation, error) {
	var o v1WalletCountObservation
	tx, e := pool.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.Serializable, AccessMode: pgx.ReadOnly})
	if e != nil {
		return o, errV1WalletRetirementCount
	}
	defer tx.Rollback(ctx)
	var ok bool
	e = tx.QueryRow(ctx, v1WalletRetirementAccessCheck, f.Database, f.Reader, v1WalletRetirementProc).Scan(&ok)
	if e != nil || !ok {
		return o, errV1WalletRetirementCount
	}
	var raw []byte
	var stamp time.Time
	e = tx.QueryRow(ctx, "SELECT bitdx_v1_wallet_retirement.observe_wallet_counts_v1(), clock_timestamp()").Scan(&raw, &stamp)
	if e != nil || len(raw) < 1 || len(raw) > 16384 || stamp.Unix() < f.FencedUnix || stamp.Unix() >= f.Expires ||
		!decodeCanonicalRecovery(raw, &o) || !validV1WalletCountObservation(o, f) || v1WalletRetirementSourceHead(f, o) != f.ExpectedSourceHead || tx.Commit(ctx) != nil {
		return v1WalletCountObservation{}, errV1WalletRetirementCount
	}
	return o, nil
}

// ExportV1WalletRetirementCounts inspects two short read-only snapshots, never
// signs a result, freezes a writer, mutates a database, or certifies retirement.
// The legacy wallet has no canonical all-contract generation. The signed fence
// binds the approved external generation and engine checkpoint, not an
// assertion that this collector observed a wallet-native writer stop.
func ExportV1WalletRetirementCounts(ctx context.Context, dsn string, pins []byte, expectedPin string, s V1WalletRetirementSignedCountFence) (V1WalletRetirementCountExport, error) {
	var z V1WalletRetirementCountExport
	if ctx == nil || !validateV1WalletCountFence(pins, expectedPin, s, time.Now().UTC()) {
		return z, errV1WalletRetirementCount
	}
	f := s.Fence
	c, e := pgxpool.ParseConfig(dsn)
	if e != nil {
		return z, errV1WalletRetirementCount
	}
	x := c.ConnConfig
	if x.User != f.Reader || x.Database != f.Database || x.TLSConfig == nil || x.TLSConfig.InsecureSkipVerify || x.TLSConfig.ServerName != f.TLSName ||
		(len(x.TLSConfig.Certificates) == 0 && x.TLSConfig.GetClientCertificate == nil) || len(x.Fallbacks) != 0 || strings.HasPrefix(x.Host, "/") ||
		strings.Contains(x.Database, "bitdx_wallet_v2_") || strings.Contains(x.Database, "bitdx_isolated_lab_") {
		return z, errV1WalletRetirementCount
	}
	c.MinConns = 0
	c.MaxConns = 1
	x.ConnectTimeout = 3 * time.Second
	ctx, cancel := context.WithTimeout(ctx, 6*time.Second)
	defer cancel()
	pool, e := pgxpool.NewWithConfig(ctx, c)
	if e != nil {
		return z, errV1WalletRetirementCount
	}
	defer pool.Close()
	first, e := oneV1WalletRetirementCount(ctx, pool, f)
	if e != nil {
		return z, e
	}
	second, e := oneV1WalletRetirementCount(ctx, pool, f)
	a, _ := json.Marshal(first)
	b, _ := json.Marshal(second)
	now := time.Now().UTC()
	if e != nil || !bytes.Equal(a, b) || !validateV1WalletCountFence(pins, expectedPin, s, now) {
		return z, errV1WalletRetirementCount
	}

	rows := make([]v1WalletCountRow, len(v1WalletCountContracts))
	for j, market := range v1WalletCountContracts {
		rows[j].Symbol = market
	}
	return V1WalletRetirementCountExport{
		Version: 1, Source: "wallet", Release: f.Release, Fence: f.Fence, ReleaseEpoch: f.ReleaseEpoch, LegacyGeneration: f.LegacyGeneration,
		ObservedUnix: now.Unix(), ExternallyApprovedEngineCheckpointHead: f.EngineCheckpointHead, ExpectedAndVerifiedWalletCountHead: f.ExpectedSourceHead,
		Rows: rows, UnattributedWalletSource: second, Unsigned: true, WalletSourceOnly: true,
		NativeWalletWriterGenerationKnown: false, CanRetire: false,
		UnverifiedSources: v1WalletRetirementUnverifiedSources(),
	}, nil
}

func v1WalletRetirementUnverifiedSources() []string {
	return []string{"wallet-native V1 writer generation and stop", "per-contract V1 order and position holds", "per-contract V1 vs V2 cash attribution", "pending wallet postings and nonjournaled effects", "Kafka and broker receiver", "runtime retirement approval"}
}
