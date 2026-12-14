package api

import (
	"encoding/json"
	"errors"
	"github.com/dex/dex-backend/internal/repo"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/shopspring/decimal"
	"net/http"
	"regexp"
	"strings"
	"time"
)

type Rewards struct {
	*Server
	Pool *pgxpool.Pool
}
type rewardTier struct {
	Min, Max, Percent, Volume decimal.Decimal
}
type campaign struct {
	Title, Start, End, ID, Asset string
	TradeDays, ClaimDays         int
	Published                    bool
	Revision                     int
	Tiers                        []rewardTier
}

func (c campaign) live(today string) bool {
	return c.Published && today >= c.Start && today <= c.End && c.valid()
}

func (c campaign) valid() bool {
	for _, v := range []string{c.Start, c.End} {
		if _, err := time.Parse(time.DateOnly, v); err != nil {
			return false
		}
	}
	if c.Start > c.End || !regexp.MustCompile("^[a-z0-9-]{1,48}$").MatchString(c.ID) || c.TradeDays < 1 || c.TradeDays > 365 || c.ClaimDays < 1 || c.ClaimDays > 365 || strings.TrimSpace(c.Title) == "" || len(c.Title) > 160 || len(c.Tiers) < 1 || len(c.Tiers) > 30 || (c.Asset != "USDC" && c.Asset != "USDT") {
		return false
	}
	for i, t := range c.Tiers {
		for _, v := range []decimal.Decimal{t.Min, t.Max, t.Percent, t.Volume} {
			if !v.IsPositive() || v.Exponent() < -6 || v.Exponent() > 12 || v.GreaterThan(decimal.New(1, 12)) {
				return false
			}
		}
		if t.Min.Mul(t.Percent).Shift(-2).Truncate(6).IsZero() || t.Min.GreaterThan(t.Max) || t.Percent.GreaterThan(decimal.NewFromInt(100)) || (i > 0 && !t.Min.GreaterThan(c.Tiers[i-1].Max)) {
			return false
		}
	}
	return true
}

func (s *Rewards) Admin(w http.ResponseWriter, r *http.Request) {
	c, ok := s.authenticate(r)
	if !ok || c.UserID != adminLoginID {
		writeError(w, 403, "Admin access required")
		return
	}
	if r.Method == "GET" {
		s.Public(w, r)
		return
	}
	if r.Method != "POST" {
		writeError(w, 405, "Method not allowed")
		return
	}
	var offer campaign
	if json.NewDecoder(http.MaxBytesReader(w, r.Body, 16384)).Decode(&offer) != nil || !offer.valid() {
		writeError(w, 400, "Check dates and positive tier values. Use ascending, non-overlapping ranges and percentages up to 100.")
		return
	}
	data, _ := json.Marshal(offer)
	var rev int
	var err error
	if offer.Revision == 0 {
		err = s.Pool.QueryRow(r.Context(), `INSERT INTO reward_campaigns(campaign_id,terms) VALUES ($1,$2) ON CONFLICT DO NOTHING RETURNING revision`, offer.ID, data).Scan(&rev)
	} else {
		err = s.Pool.QueryRow(r.Context(), `UPDATE reward_campaigns SET terms=$2,revision=revision+1 WHERE campaign_id=$1 AND revision=$3 RETURNING revision`, offer.ID, data, offer.Revision).Scan(&rev)
	}
	if errors.Is(err, pgx.ErrNoRows) {
		writeError(w, 409, "Offer changed. Reload before editing.")
		return
	}
	if err != nil {
		writeError(w, 500, "Could not save offer")
		return
	}
	offer.Revision = rev
	writeJSON(w, 200, offer)
}

type rewardAction struct {
	Action, ID string
	Revision   int
	Tier       *int
}
type participation struct {
	Offer                       campaign
	Tier                        int
	Activated, TradeBy          time.Time
	Completed, ClaimBy, Claimed *time.Time
	Deposit, Volume, Bonus      decimal.Decimal
	Status                      string
}

func (p *participation) status(now time.Time) {
	p.TradeBy = p.Activated.Add(time.Duration(p.Offer.TradeDays) * 24 * time.Hour)
	switch {
	case p.Claimed != nil:
		p.Status = "Claimed"
	case p.Completed != nil:
		end := p.Completed.Add(time.Duration(p.Offer.ClaimDays) * 24 * time.Hour)
		p.ClaimBy = &end
		p.Status = "Ready to claim"
		if !now.Before(end) {
			p.Status = "Voucher expired"
		}
	case !now.Before(p.TradeBy):
		p.Status = "Trading expired"
	case p.Deposit.IsZero():
		p.Status = "Awaiting deposit"
	default:
		p.Status = "Trading"
	}
}

const fillSQL = `WITH running AS (
 SELECT t.executed_at,sum(t.price*t.quantity) OVER (ORDER BY t.executed_at,t.id) total
 FROM orders o JOIN trades t ON o.id=t.maker_order_id OR o.id=t.taker_order_id
 LEFT JOIN orders other ON other.id=CASE WHEN o.id=t.maker_order_id THEN t.taker_order_id ELSE t.maker_order_id END
 WHERE o.account_id=$1 AND (other.id IS NULL OR other.account_id<>$1) AND t.market='FUTURES'
 AND t.executed_at >= $2 AND t.executed_at < $3 AND t.executed_at <= clock_timestamp()
)
SELECT coalesce(max(total),0),min(executed_at) FILTER(WHERE total >= $4::numeric) FROM running`

func (p *participation) progress(r *http.Request, tx pgx.Tx, uid string, now time.Time) error {
	p.status(now)
	if p.Claimed != nil {
		return nil
	}
	t := p.Offer.Tiers[p.Tier]
	var at time.Time
	err := tx.QueryRow(r.Context(), `SELECT created_at,amount FROM ledger_entries WHERE user_id=$1 AND kind='deposit' AND status='confirmed' AND token=$2 AND tx_hash IS NOT NULL AND created_at >= $3 AND created_at < $4 AND amount BETWEEN $5 AND $6 ORDER BY created_at,id LIMIT 1`, uid, p.Offer.Asset, p.Activated, p.TradeBy, t.Min.Shift(6), t.Max.Shift(6)).Scan(&at, &p.Deposit)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil
	}
	if err != nil {
		return err
	}
	p.Deposit = p.Deposit.Shift(-6)
	p.Bonus = p.Deposit.Mul(t.Percent).Shift(-2).Truncate(6)
	err = tx.QueryRow(r.Context(), fillSQL, uid, at, p.TradeBy, t.Volume).Scan(&p.Volume, &p.Completed)
	p.status(now)
	return err
}

func (s *Rewards) Public(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "private, no-store")
	ctx := r.Context()
	fail := func() { writeError(w, 500, "Could not process rewards") }
	var a rewardAction
	if r.Method == "POST" {
		if !strings.HasPrefix(r.Header.Get("Content-Type"), "application/json") || json.NewDecoder(http.MaxBytesReader(w, r.Body, 1024)).Decode(&a) != nil || (a.Action != "activate" && a.Action != "claim") {
			writeError(w, 400, "Invalid request")
			return
		}
	} else if r.Method != "GET" {
		writeError(w, 405, "Method not allowed")
		return
	}
	tx, err := s.Pool.Begin(ctx)
	if err != nil {
		fail()
		return
	}
	defer tx.Rollback(ctx)
	admin := r.URL.Path == "/admin/rewards"
	now := time.Now().UTC()
	today := now.Format(time.DateOnly)
	catalog, err := tx.Query(ctx, `SELECT terms,revision FROM reward_campaigns ORDER BY terms->>'End',campaign_id FOR SHARE`)
	if err != nil {
		fail()
		return
	}
	offers := []campaign{}
	var c campaign
	for catalog.Next() {
		var current campaign
		if catalog.Scan(&current, &current.Revision) != nil {
			catalog.Close()
			fail()
			return
		}
		if admin || current.live(today) {
			offers = append(offers, current)
			if current.ID == a.ID {
				c = current
			}
		}
	}
	if catalog.Err() != nil {
		fail()
		return
	}
	res := map[string]any{"offers": offers}
	if len(offers) > 0 {
		res["offer"] = offers[0]
	}
	if admin {
		writeJSON(w, 200, res)
		return
	}
	claims, ok := s.authenticate(r)
	if !ok || claims.UserID == adminLoginID {
		if a.Action != "" {
			writeError(w, 401, "Sign in to your wallet")
			return
		}
		writeJSON(w, 200, res)
		return
	}
	uid := claims.UserID
	var joined time.Time
	if tx.QueryRow(ctx, "SELECT created_at FROM users WHERE id=$1", uid).Scan(&joined) != nil {
		fail()
		return
	}
	signup := joined.UTC().Format(time.DateOnly)
	eligible := map[string]bool{}
	for _, o := range offers {
		eligible[o.ID] = signup >= o.Start && signup <= o.End
	}
	res["eligible"] = eligible
	if len(offers) > 0 {
		res["joined"] = eligible[offers[0].ID]
	}
	if a.Action == "activate" {
		if !eligible[a.ID] || c.ID != a.ID || c.Revision != a.Revision || a.Tier == nil || *a.Tier < 0 || *a.Tier >= len(c.Tiers) {
			writeError(w, 409, "Offer unavailable or changed. Refresh rewards.")
			return
		}
		tag, err := tx.Exec(ctx, `INSERT INTO reward_activations(user_id,campaign_id,terms,tier) VALUES($1,$2,$3,$4) ON CONFLICT DO NOTHING`, uid, c.ID, c, *a.Tier)
		if err != nil {
			fail()
			return
		}
		if tag.RowsAffected() != 1 {
			writeError(w, 409, "Already activated")
			return
		}
	}
	rows, err := tx.Query(ctx, `SELECT terms,tier,activated_at,claimed_at,coalesce(bonus_raw,0)/1000000::numeric FROM reward_activations WHERE user_id=$1 ORDER BY activated_at DESC`, uid)
	if err != nil {
		fail()
		return
	}
	list := []participation{}
	for rows.Next() {
		var p participation
		if rows.Scan(&p.Offer, &p.Tier, &p.Activated, &p.Claimed, &p.Bonus) != nil || p.Tier < 0 || p.Tier >= len(p.Offer.Tiers) {
			rows.Close()
			fail()
			return
		}
		list = append(list, p)
	}
	if rows.Err() != nil {
		fail()
		return
	}
	claimed := false
	for i := range list {
		p := &list[i]
		if err = p.progress(r, tx, uid, now); err != nil {
			fail()
			return
		}
		if a.Action == "claim" && p.Offer.ID == a.ID && p.Status == "Ready to claim" {
			raw := p.Bonus.Shift(6)
			err = tx.QueryRow(ctx, `UPDATE reward_activations SET claimed_at=clock_timestamp(),bonus_raw=$3 WHERE user_id=$1 AND campaign_id=$2 AND claimed_at IS NULL AND clock_timestamp()<$4 RETURNING claimed_at`, uid, a.ID, raw, p.ClaimBy).Scan(&p.Claimed)
			if errors.Is(err, pgx.ErrNoRows) {
				break
			}
			if err != nil {
				fail()
				return
			}
			if err := repo.NewLedgerRepo(s.Pool).CreditRewardTx(ctx, tx, uid, raw.String()); err != nil {
				fail()
				return
			}
			p.status(now)
			claimed = true
		}
	}
	if a.Action == "claim" && !claimed {
		writeError(w, 409, "Voucher unavailable, expired or already claimed")
		return
	}
	res["entries"] = list
	if tx.Commit(ctx) != nil {
		fail()
		return
	}
	writeJSON(w, 200, res)
}
