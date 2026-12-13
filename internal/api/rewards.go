package api

import (
	"encoding/json"
	"errors"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/shopspring/decimal"
	"net/http"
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
	Title, Start, End, Deadline, Asset string
	Published                          bool
	Revision                           int
	Tiers                              []rewardTier
}

func (c campaign) valid() bool {
	for _, v := range []string{c.Start, c.End, c.Deadline} {
		if _, err := time.Parse(time.DateOnly, v); err != nil {
			return false
		}
	}
	if c.Start > c.End || c.End > c.Deadline || strings.TrimSpace(c.Title) == "" || len(c.Title) > 160 || len(c.Tiers) < 1 || len(c.Tiers) > 30 || (c.Asset != "USDC" && c.Asset != "USDT") {
		return false
	}
	for i, t := range c.Tiers {
		for _, v := range []decimal.Decimal{t.Min, t.Max, t.Percent, t.Volume} {
			if !v.IsPositive() || v.Exponent() < -6 || v.Exponent() > 12 || v.GreaterThan(decimal.New(1, 12)) {
				return false
			}
		}
		if t.Min.GreaterThan(t.Max) || t.Percent.GreaterThan(decimal.NewFromInt(100)) || (i > 0 && !t.Min.GreaterThan(c.Tiers[i-1].Max)) {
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
		s.read(w, r, true)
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
	err := s.Pool.QueryRow(r.Context(), `INSERT INTO reward_campaign(terms) VALUES ($1)
ON CONFLICT(singleton) DO UPDATE SET terms=excluded.terms,revision=reward_campaign.revision+1 WHERE reward_campaign.revision=$2 RETURNING revision`, data, offer.Revision).Scan(&rev)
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
func (s *Rewards) Public(w http.ResponseWriter, r *http.Request) {
	if r.Method != "GET" {
		writeError(w, 405, "Method not allowed")
		return
	}
	s.read(w, r, false)
}
func (s *Rewards) read(w http.ResponseWriter, r *http.Request, admin bool) {
	w.Header().Set("Cache-Control", "private, no-store")
	var c campaign
	var rev int
	err := s.Pool.QueryRow(r.Context(), "SELECT terms,revision FROM reward_campaign").Scan(&c, &rev)
	if err != nil && !errors.Is(err, pgx.ErrNoRows) {
		writeError(w, 500, "Could not load rewards")
		return
	}
	today := time.Now().UTC().Format(time.DateOnly)
	if rev == 0 || (!admin && (!c.Published || today > c.Deadline)) {
		writeJSON(w, 200, map[string]any{})
		return
	}
	c.Revision = rev
	result := map[string]any{"offer": c, "today": today}
	if claims, ok := s.authenticate(r); ok && !admin && claims.UserID != adminLoginID {
		var joined bool
		var dep, vol decimal.Decimal
		start, _ := time.Parse(time.DateOnly, c.Start)
		end, _ := time.Parse(time.DateOnly, c.End)
		deadline, _ := time.Parse(time.DateOnly, c.Deadline)
		err = s.Pool.QueryRow(r.Context(), rewardSQL, claims.UserID, start, end.AddDate(0, 0, 1), c.Asset, deadline.AddDate(0, 0, 1)).Scan(&joined, &dep, &vol)
		if err != nil {
			writeError(w, 500, "Could not load reward progress")
			return
		}
		result["joined"] = joined
		if joined {
			result["deposit"] = dep
			result["volume"] = vol
			for _, t := range c.Tiers {
				if dep.GreaterThanOrEqual(t.Min) && dep.LessThanOrEqual(t.Max) {
					result["bonus"] = dep.Mul(t.Percent).Shift(-2).Truncate(6)
					result["target"] = t.Volume
					result["unlocked"] = vol.GreaterThanOrEqual(t.Volume)
					break
				}
			}
		}
	}
	writeJSON(w, 200, result)
}

// Use ledger units for deposits and human units for executed trade notional.
// Only count fills after the first confirmed deposit. Exclude self matches.
const rewardSQL = `WITH d AS (
 SELECT min(created_at) first_at,coalesce(sum(amount),0)/1000000::numeric total
 FROM ledger_entries WHERE user_id=$1 AND created_at >= $2 AND created_at < $3
 AND token=$4 AND kind='deposit' AND status='confirmed' AND tx_hash IS NOT NULL
)
SELECT u.created_at >= $2 AND u.created_at < $3,d.total,
 coalesce((SELECT sum(t.price*t.quantity) FROM orders o
 JOIN trades t ON (o.id=t.maker_order_id OR o.id=t.taker_order_id)
 JOIN orders other ON other.id=CASE WHEN o.id=t.maker_order_id THEN t.taker_order_id ELSE t.maker_order_id END
 WHERE o.account_id=$1 AND other.account_id<>$1 AND t.market='FUTURES'
 AND t.executed_at>=d.first_at AND t.executed_at<$5),0)
FROM users u CROSS JOIN d WHERE u.id=$1`
