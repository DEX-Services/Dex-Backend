//go:build bitdx_isolated_lab

package repo

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"math"
	"math/big"
	"sort"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
)

const defaultWindowCapRaw int64 = 20_000_000
const maxWindowMembers = 5000

type WindowCap struct {
	Symbol    string `json:"symbol"`
	Version   int64  `json:"version"`
	CapRaw    int64  `json:"capRaw"`
	ChangedBy string `json:"changedBy"`
}

type WindowRisk struct {
	Symbol         string `json:"symbol"`
	Enabled        bool   `json:"enabled"`
	Restricted     bool   `json:"restricted"`
	PendingWindows int64  `json:"pendingWindows"`
}

func (s *FuturesV2Store) GetWindowCap(ctx context.Context, symbol string) (WindowCap, error) {
	if !f2ID.MatchString(symbol) {
		return WindowCap{}, w.ErrInvalid
	}
	c, e := f2GetWindowCap(ctx, s.pool, symbol)
	if e != nil {
		return WindowCap{}, f2MapError(e)
	}
	return c, nil
}

type f2WindowReader interface {
	QueryRow(context.Context, string, ...any) pgx.Row
}

func f2GetWindowCap(ctx context.Context, q f2WindowReader, symbol string) (WindowCap, error) {
	v := WindowCap{Symbol: symbol, Version: 1, CapRaw: defaultWindowCapRaw, ChangedBy: "system-default"}
	e := q.QueryRow(ctx, `SELECT version,cap_raw,actor FROM futures_v2_window_caps WHERE symbol=$1 ORDER BY version DESC LIMIT 1`, symbol).Scan(&v.Version, &v.CapRaw, &v.ChangedBy)
	if errors.Is(e, pgx.ErrNoRows) {
		e = nil
	}
	return v, e
}

// UpdateWindowCap receives the identity of an already authenticated admin from
// the Admin boundary. Its append/CAS is shared with opening the window; no
// existing window can be edited. This does not enable recovery for a symbol.
func (s *FuturesV2Store) UpdateWindowCap(ctx context.Context, symbol, actor string, expectedVersion, capRaw int64) (out WindowCap, err error) {
	if !f2ID.MatchString(symbol) || !f2ID.MatchString(actor) || actor == "system-default" || expectedVersion < 1 || expectedVersion == math.MaxInt64 || capRaw < 0 || capRaw > f2Rate {
		return out, w.ErrInvalid
	}
	err = s.windowTx(ctx, func(tx pgx.Tx) error {
		v, e := f2GetWindowCap(ctx, tx, symbol)
		if e != nil {
			return e
		}
		if v.Version != expectedVersion {
			return w.ErrConflict
		}
		_, e = tx.Exec(ctx, `INSERT INTO futures_v2_window_caps(symbol,version,cap_raw,actor)VALUES($1,$2,$3,$4)`, symbol, v.Version+1, capRaw, actor)
		if e == nil {
			out = WindowCap{Symbol: symbol, Version: v.Version + 1, CapRaw: capRaw, ChangedBy: actor}
		}
		return e
	})
	if err != nil {
		return WindowCap{}, err
	}
	return out, nil
}

func (s *FuturesV2Store) windowTx(ctx context.Context, fn func(pgx.Tx) error) (err error) {
	defer func() {
		if err != nil {
			err = f2MapError(err)
		}
	}()
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx)
	if _, err = tx.Exec(ctx, `SELECT pg_advisory_xact_lock(4518702111102)`); err != nil {
		return err
	}
	if err = fn(tx); err != nil {
		return err
	}
	return tx.Commit(ctx)
}

func f2WindowRisk(ctx context.Context, q f2WindowReader, symbol string) (WindowRisk, error) {
	v := WindowRisk{Symbol: symbol}
	e := q.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM futures_v2_window_scopes WHERE symbol=$1),
  (SELECT count(*) FROM futures_v2_windows x WHERE x.symbol=$1 AND x.state<>'APPLIED'
    AND EXISTS(SELECT 1 FROM futures_v2_window_losses l WHERE l.window_id=x.window_id))`, symbol).Scan(&v.Enabled, &v.PendingWindows)
	if e != nil {
		return WindowRisk{}, e
	}
	v.Restricted = v.Enabled && v.PendingWindows > 0
	return v, nil
}

func (s *FuturesV2Store) GetWindowRisk(ctx context.Context, symbol string) (WindowRisk, error) {
	if !f2ID.MatchString(symbol) {
		return WindowRisk{}, w.ErrInvalid
	}
	v, e := f2WindowRisk(ctx, s.pool, symbol)
	if e != nil {
		return WindowRisk{}, f2MapError(e)
	}
	return v, nil
}

// RestrictedWindowInfo identifies exactly one pending, opted-in market
// window. This snapshot authorizes nothing by itself; wallet writes verify
// the same identity/revision again under the cash-and-lot transaction lock.
type RestrictedWindowInfo struct {
	Symbol, WindowID string
	Version          int64
}

func f2RestrictedWindow(ctx context.Context, q f2WindowReader, symbol string) (RestrictedWindowInfo, error) {
	v := RestrictedWindowInfo{Symbol: symbol}
	e := q.QueryRow(ctx, `WITH live_scope AS (
	 SELECT x.window_id,x.version FROM futures_v2_windows x
	 WHERE x.symbol=$1 AND x.state IN ('OPEN','SEALED')
	 AND EXISTS(SELECT 1 FROM futures_v2_window_losses l JOIN futures_v2_incidents i USING(incident_id)
	  WHERE l.window_id=x.window_id AND i.state='PENDING')
	 LIMIT 2)
	SELECT window_id,version FROM live_scope WHERE (SELECT count(*) FROM live_scope)=1`, symbol).
		Scan(&v.WindowID, &v.Version)
	if e != nil {
		return RestrictedWindowInfo{}, f2MapError(e)
	}
	return v, nil
}

func (s *FuturesV2Store) GetRestrictedWindow(ctx context.Context, symbol string) (RestrictedWindowInfo, error) {
	if !f2ID.MatchString(symbol) {
		return RestrictedWindowInfo{}, w.ErrInvalid
	}
	return f2RestrictedWindow(ctx, s.pool, symbol)
}

func f2RejectLegacyWindowRecovery(ctx context.Context, tx pgx.Tx, symbol string) error {
	var enabled bool
	e := tx.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM futures_v2_window_scopes WHERE symbol=$1)`, symbol).Scan(&enabled)
	if e != nil {
		return e
	}
	if enabled {
		return w.ErrConflict
	}
	return nil
}

// EnableWindowScope is a local fixture authority, not an HTTP/public/admin
// activation command. Do not retrofit pending old per-incident liabilities.
func (s *FuturesV2Store) EnableWindowScope(ctx context.Context, symbol string) error {
	if !f2ID.MatchString(symbol) {
		return w.ErrInvalid
	}
	return s.windowTx(ctx, func(tx pgx.Tx) error {
		var pending bool
		e := tx.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM futures_v2_incidents WHERE symbol=$1 AND state='PENDING')`, symbol).Scan(&pending)
		if e != nil || pending {
			if e != nil {
				return e
			}
			return w.ErrConflict
		}
		_, e = tx.Exec(ctx, `INSERT INTO futures_v2_window_scopes(symbol)VALUES($1)`, symbol)
		return e
	})
}

func (s *FuturesV2Store) OpenWindow(ctx context.Context, id, symbol string, first, through int64) error {
	if !f2ID.MatchString(id) || !f2ID.MatchString(symbol) || first < 1 || through < first {
		return w.ErrInvalid
	}
	return s.windowTx(ctx, func(tx pgx.Tx) error {
		var enabled, overlap bool
		e := tx.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM futures_v2_window_scopes WHERE symbol=$1),
 EXISTS(SELECT 1 FROM futures_v2_windows WHERE symbol=$1 AND first_seq<=$3 AND through_seq>=$2)`, symbol, first, through).Scan(&enabled, &overlap)
		if e != nil {
			return e
		}
		if !enabled || overlap {
			return w.ErrConflict
		}
		c, e := f2GetWindowCap(ctx, tx, symbol)
		if e != nil {
			return e
		}
		_, e = tx.Exec(ctx, `INSERT INTO futures_v2_windows(window_id,symbol,first_seq,through_seq,cap_version,cap_raw,state,version)
 VALUES($1,$2,$3,$4,$5,$6,'OPEN',1)`, id, symbol, first, through, c.Version, c.CapRaw)
		return e
	})
}

type f2Window struct {
	ID, Symbol, State                        string
	First, Through, CapVersion, Cap, Version int64
	Hash                                     []byte
}

func f2LoadWindow(ctx context.Context, tx pgx.Tx, id string) (a f2Window, e error) {
	a.ID = id
	e = tx.QueryRow(ctx, `SELECT symbol,first_seq,through_seq,cap_version,cap_raw,state,version,manifest_hash FROM futures_v2_windows WHERE window_id=$1 FOR UPDATE`, id).
		Scan(&a.Symbol, &a.First, &a.Through, &a.CapVersion, &a.Cap, &a.State, &a.Version, &a.Hash)
	return
}

type f2WindowLoss struct {
	Incident, Evidence, Debtor, Payee, Symbol, State string
	Seq, Loss, Version                               int64
	Proof                                            f2Historical
}
type f2WindowFund struct {
	ID, Owner, Kind        string
	Seq, Funded, Remaining int64
	PostSeal               bool
	Proof                  f2WindowFundingProof
	FinalizedNet           f2WindowNetProof
	net                    int64
	take                   int64
}
type f2WindowFundingProof struct {
	WindowID                string `json:"windowId"`
	Symbol                  string `json:"symbol"`
	Account                 string `json:"account"`
	Kind                    string `json:"kind"`
	SourceRef               string `json:"sourceRef"`
	NetProofID              string `json:"netProofId,omitempty"`
	Sequence                int64  `json:"sequence"`
	FundedRaw               int64  `json:"fundedRaw"`
	PendingPositiveRealized bool   `json:"pendingPositiveRealized"`
	NotYetCredited          bool   `json:"notYetCredited"`
	IndependentlyExecuted   bool   `json:"independentlyExecuted"`
	TreasuryAllocation      bool   `json:"treasuryAllocation"`
	PostSealAllocation      bool   `json:"postSealAllocation,omitempty"`
}

// The one immutable finalized net per account includes the effects of losses,
// fees and funding across the entire authorized window, not just profitable
// postings. The lab's fixture signer is NOT a live clearing proof issuer.
type f2WindowNetProof struct {
	WindowID                                    string `json:"windowId"`
	Symbol                                      string `json:"symbol"`
	Account                                     string `json:"account"`
	First, Through                              int64
	CreditRaw, LossRaw, FeeRaw, FundingDebitRaw int64
	Finalized                                   bool
}

func (s *FuturesV2Store) windowManifest(ctx context.Context, tx pgx.Tx, a f2Window) ([]f2WindowLoss, []f2WindowFund, []byte, error) {
	return s.readWindowManifest(ctx, tx, a, true)
}

// A repeatable-read restricted snapshot independently verifies the same
// proofs without taking row locks or changing a window.
func (s *FuturesV2Store) readWindowManifest(ctx context.Context, tx pgx.Tx, a f2Window, writer bool) ([]f2WindowLoss, []f2WindowFund, []byte, error) {
	var lockLosses, lockFunds string
	if writer {
		lockLosses, lockFunds = " FOR UPDATE OF i", " FOR UPDATE"
	}
	var losses []f2WindowLoss
	var funds []f2WindowFund
	q, e := tx.Query(ctx, `SELECT l.incident_id,l.evidence_id,l.event_seq,i.debtor_user_id,i.beneficiary_user_id,i.symbol,i.state,i.loss_raw,i.version
 FROM futures_v2_window_losses l JOIN futures_v2_incidents i USING(incident_id) WHERE l.window_id=$1
 ORDER BY l.event_seq,l.incident_id LIMIT $2`+lockLosses, a.ID, maxWindowMembers+1)
	if e != nil {
		return nil, nil, nil, e
	}
	for q.Next() {
		var x f2WindowLoss
		if e = q.Scan(&x.Incident, &x.Evidence, &x.Seq, &x.Debtor, &x.Payee, &x.Symbol, &x.State, &x.Loss, &x.Version); e != nil {
			q.Close()
			return nil, nil, nil, e
		}
		losses = append(losses, x)
	}
	q.Close()
	if e = q.Err(); e != nil {
		return nil, nil, nil, e
	}
	if len(losses) == 0 || len(losses) > maxWindowMembers {
		return nil, nil, nil, w.ErrConflict
	}
	affected := map[string]bool{}
	gapScope, e := f2GapEnabled(ctx, tx, a.Symbol)
	if e != nil {
		return nil, nil, nil, e
	}
	for i := range losses {
		x := &losses[i]
		if e = f2Evidence(ctx, tx, x.Evidence, "historical-deficit", &x.Proof); e != nil {
			return nil, nil, nil, e
		}
		h := x.Proof
		if x.Symbol != a.Symbol || x.State != "PENDING" || x.Version < 1 || x.Version == math.MaxInt64 || x.Seq < a.First || x.Seq > a.Through ||
			h.Symbol != a.Symbol || h.WindowID != a.ID || h.EventSequence != x.Seq || h.IncidentID != x.Incident || h.Debtor != x.Debtor || h.Beneficiary != x.Payee ||
			!h.Committed || !f2ID.MatchString(h.ExecutedFillID) || h.QtyRaw <= 0 || h.PriceRaw <= 0 || h.RiskRaw <= 0 || h.EntryNotionalRaw <= 0 ||
			(h.Side != "LONG" && h.Side != "SHORT") || !s.allowed[x.Debtor] || !s.allowed[x.Payee] || x.Debtor == x.Payee {
			return nil, nil, nil, w.ErrConflict
		}
		notional, e := f2MulDiv(h.QtyRaw, h.PriceRaw, f2NotionalDen, false)
		if e != nil {
			return nil, nil, nil, e
		}
		pnl := notional - h.EntryNotionalRaw
		if h.Side == "SHORT" {
			pnl = -pnl
		}
		if pnl >= 0 || -pnl <= h.RiskRaw || -pnl-h.RiskRaw != x.Loss {
			return nil, nil, nil, w.ErrConflict
		}
		if gapScope {
			if e = f2VerifyGapOrigin(ctx, tx, *x); e != nil {
				return nil, nil, nil, e
			}
		}
		affected[x.Debtor] = true
		affected[x.Payee] = true
	}
	q, e = tx.Query(ctx, `SELECT source_id,user_id,kind,event_seq,funded_raw,remaining_raw,post_seal FROM futures_v2_window_funds
 WHERE window_id=$1 ORDER BY (kind='treasury'),event_seq,source_id LIMIT $2`+lockFunds, a.ID, maxWindowMembers+1)
	if e != nil {
		return nil, nil, nil, e
	}
	for q.Next() {
		var x f2WindowFund
		if e = q.Scan(&x.ID, &x.Owner, &x.Kind, &x.Seq, &x.Funded, &x.Remaining, &x.PostSeal); e != nil {
			q.Close()
			return nil, nil, nil, e
		}
		funds = append(funds, x)
	}
	q.Close()
	if e = q.Err(); e != nil {
		return nil, nil, nil, e
	}
	if len(funds) > maxWindowMembers {
		return nil, nil, nil, w.ErrConflict
	}
	ownerKind := map[string]string{}
	netID := map[string]string{}
	var initialFunds []f2WindowFund
	for i := range funds {
		x := &funds[i]
		if e = f2Evidence(ctx, tx, x.ID, "window-funding", &x.Proof); e != nil {
			return nil, nil, nil, e
		}
		p := x.Proof
		blocked, err := f2DedicatedClearingOwner(ctx, tx, x.Owner)
		if err != nil {
			return nil, nil, nil, err
		}
		if blocked {
			return nil, nil, nil, w.ErrConflict
		}
		if (!x.PostSeal && (x.Seq < a.First || x.Seq > a.Through)) || (x.PostSeal && (x.Seq <= a.Through || x.Kind != "treasury")) ||
			p.PostSealAllocation != x.PostSeal || p.Sequence != x.Seq || p.WindowID != a.ID || p.Symbol != a.Symbol ||
			p.Account != x.Owner || p.Kind != x.Kind || p.FundedRaw != x.Funded || x.Remaining != x.Funded || x.Funded <= 0 ||
			!s.allowed[x.Owner] || affected[x.Owner] || !f2ID.MatchString(p.SourceRef) || ownerKind[x.Owner] != "" && ownerKind[x.Owner] != x.Kind {
			return nil, nil, nil, w.ErrConflict
		}
		if (x.Kind == "profit" && (!p.PendingPositiveRealized || !p.NotYetCredited || !p.IndependentlyExecuted || p.TreasuryAllocation)) ||
			(x.Kind == "treasury" && (!p.TreasuryAllocation || p.PendingPositiveRealized || p.NotYetCredited || p.IndependentlyExecuted)) {
			return nil, nil, nil, w.ErrConflict
		}
		if x.Kind == "profit" {
			if !f2ID.MatchString(p.NetProofID) || netID[x.Owner] != "" && netID[x.Owner] != p.NetProofID {
				return nil, nil, nil, w.ErrConflict
			}
			netID[x.Owner] = p.NetProofID
			var n f2WindowNetProof
			if e = f2Evidence(ctx, tx, p.NetProofID, "window-net", &n); e != nil {
				return nil, nil, nil, e
			}
			if !n.Finalized || n.WindowID != a.ID || n.Symbol != a.Symbol || n.Account != x.Owner || n.First != a.First || n.Through != a.Through || n.CreditRaw < 0 {
				return nil, nil, nil, w.ErrConflict
			}
			debits, e := f2Sum(n.LossRaw, n.FeeRaw, n.FundingDebitRaw)
			if e != nil {
				return nil, nil, nil, e
			}
			x.FinalizedNet = n
			x.net = max(0, n.CreditRaw-debits)
		} else if p.NetProofID != "" {
			return nil, nil, nil, w.ErrConflict
		}
		ownerKind[x.Owner] = x.Kind
		if !x.PostSeal {
			initialFunds = append(initialFunds, *x)
		}
	}
	body, e := json.Marshal(struct {
		ID, Symbol                      string
		First, Through, CapVersion, Cap int64
		Losses                          []f2WindowLoss
		Funds                           []f2WindowFund
	}{a.ID, a.Symbol, a.First, a.Through, a.CapVersion, a.Cap, losses, initialFunds})
	if e != nil {
		return nil, nil, nil, e
	}
	hash := sha256.Sum256(body)
	return losses, funds, hash[:], nil
}

// SealWindow is only a trusted local connector. A production issuer must prove
// that ordered executed fills and the complete independently funded set are
// included (not just hash a selectively supplied list). The executable HTTP
// command cannot provide, add or choose those evidence rows.
func (s *FuturesV2Store) SealWindow(ctx context.Context, id string) error {
	if !f2ID.MatchString(id) {
		return w.ErrInvalid
	}
	return s.windowTx(ctx, func(tx pgx.Tx) error {
		a, e := f2LoadWindow(ctx, tx, id)
		if e != nil {
			return e
		}
		if a.State != "OPEN" || a.Version != 1 {
			return w.ErrConflict
		}
		_, _, h, e := s.windowManifest(ctx, tx, a)
		if e != nil {
			return e
		}
		_, e = tx.Exec(ctx, `UPDATE futures_v2_windows SET state='SEALED',version=version+1,manifest_hash=$2 WHERE window_id=$1`, id, h)
		return e
	})
}

type f2ProRata struct {
	owner     string
	cap, used int64
	rem       *big.Int
}

func f2WindowAlloc(funds []f2WindowFund, loss, rate int64) (profit, treasury, shortfall int64, err error) {
	group := map[string]int64{}
	net := map[string]int64{}
	for _, x := range funds {
		if x.Kind != "profit" {
			continue
		}
		if n, ok := net[x.Owner]; ok && n != x.net {
			err = w.ErrConflict
			return
		}
		net[x.Owner] = x.net
		group[x.Owner], err = f2Sum(group[x.Owner], x.Funded)
		if err != nil {
			return
		}
	}
	var sum int64
	var shares []f2ProRata
	for owner, g := range group {
		c, e := f2MulDiv(net[owner], rate, f2Rate, false)
		if e != nil {
			err = e
			return
		}
		c = min(g, c)
		sum, err = f2Sum(sum, c)
		if err != nil {
			return
		}
		if c > 0 {
			shares = append(shares, f2ProRata{owner: owner, cap: c})
		}
	}
	profit = min(loss, sum)
	var left int64 = profit
	if profit > 0 {
		for i := range shares {
			x := &shares[i]
			product := new(big.Int).Mul(big.NewInt(profit), big.NewInt(x.cap))
			x.rem = new(big.Int)
			q := new(big.Int)
			q.QuoRem(product, big.NewInt(sum), x.rem)
			x.used = q.Int64()
			left -= x.used
		}
		sort.Slice(shares, func(i, j int) bool {
			if c := shares[i].rem.Cmp(shares[j].rem); c != 0 {
				return c > 0
			}
			return shares[i].owner < shares[j].owner
		})
		for i := 0; left > 0 && i < len(shares); i++ {
			if shares[i].used < shares[i].cap {
				shares[i].used++
				left--
			}
		}
		if left != 0 {
			err = w.ErrConflict
			return
		}
	}
	alloc := map[string]int64{}
	for _, x := range shares {
		alloc[x.owner] = x.used
	}
	shortfall = loss - profit
	for i := range funds {
		x := &funds[i]
		if x.Kind == "profit" {
			x.take = min(x.Funded, alloc[x.Owner])
			alloc[x.Owner] -= x.take
		} else {
			x.take = min(x.Funded, shortfall)
			shortfall -= x.take
			treasury += x.take
		}
	}
	return
}

func (s *FuturesV2Store) recoverWindow(ctx context.Context, tx pgx.Tx, c w.Command, r *w.Receipt) error {
	a, e := f2LoadWindow(ctx, tx, c.WindowID)
	if e != nil {
		return e
	}
	if a.Symbol != c.Symbol || a.State != "SEALED" || a.Version != c.ExpectedVersion {
		return w.ErrConflict
	}
	losses, funds, hash, e := s.windowManifest(ctx, tx, a)
	if e != nil {
		return e
	}
	if !bytes.Equal(hash, a.Hash) {
		return w.ErrConflict
	}
	var total int64
	for _, x := range losses {
		total, e = f2Sum(total, x.Loss)
		if e != nil {
			return e
		}
	}
	profit, treasury, shortfall, e := f2WindowAlloc(funds, total, a.Cap)
	if e != nil {
		return e
	}
	if shortfall > 0 {
		r.UnfundedRaw = shortfall
		return w.ErrUnfunded
	}
	for _, x := range funds {
		// Even a zero contribution's atomically released pending-credit
		// escrow retires that exact funding source; cannot requalify later.
		if e = f2Claim(ctx, tx, f2ProofLabel("funding", x.Proof.SourceRef), c.EffectID, c.Symbol); e != nil {
			return e
		}
		if e = s.wallet(ctx, tx, x.Owner, -x.take, -x.Funded, "window-"+x.Kind, x.ID); e != nil {
			return e
		}
		if _, e = tx.Exec(ctx, `UPDATE futures_v2_window_funds SET remaining_raw=0 WHERE source_id=$1`, x.ID); e != nil {
			return e
		}
	}
	for _, x := range losses {
		if e = f2Claim(ctx, tx, f2ProofLabel("historical", x.Proof.ExecutedFillID), c.EffectID, c.Symbol); e != nil {
			return e
		}
		if e = s.wallet(ctx, tx, x.Payee, x.Loss, 0, "window-historical-benefit", x.Proof.ExecutedFillID); e != nil {
			return e
		}
		if _, e = tx.Exec(ctx, `UPDATE futures_v2_incidents SET state='APPLIED',version=version+1 WHERE incident_id=$1`, x.Incident); e != nil {
			return e
		}
	}
	if _, e = tx.Exec(ctx, `UPDATE futures_v2_windows SET state='APPLIED',version=version+1 WHERE window_id=$1`, a.ID); e != nil {
		return e
	}
	r.Version = a.Version + 1
	r.RecoveredProfitRaw = profit
	r.TreasuryRaw = treasury
	return nil
}
