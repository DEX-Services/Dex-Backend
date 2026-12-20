package engineclient

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
)

// TradeOrder is the gateway's validated representation of an engine order.
// AccountID is deliberately supplied by Dex-Backend from verified JWT claims,
// never decoded from a browser request body.
type TradeOrder struct {
	AccountID   string
	Symbol      string `json:"symbol"`
	Market      string `json:"market"`
	Side        string `json:"side"`
	Type        string `json:"type"`
	Price       string `json:"price,omitempty"`
	Qty         string `json:"qty"`
	StopPrice   string `json:"stopPrice,omitempty"`
	ReduceOnly  bool   `json:"reduceOnly,omitempty"`
	SlippageBps *int   `json:"slippageBps,omitempty"`
	Leverage    *int   `json:"leverage,omitempty"`
	MarginMode  string `json:"marginMode,omitempty"`
	OptionType  string `json:"optionType,omitempty"`
	Strike      string `json:"strike,omitempty"`
	Expiry      string `json:"expiry,omitempty"`
	// ClientOrderID is the caller-generated stable ID the engine uses to
	// dedupe retries. Empty means a legacy, unprotected submission.
	ClientOrderID string `json:"clientOrderId,omitempty"`
	// Budget is the maximum BI2XUSD to spend, including the opening fee.
	// Futures market orders only; the engine validates it.
	Budget          string `json:"budget,omitempty"`
	SpotMaxPrice    string `json:"spotMaxPrice,omitempty"`
	SpotMaxSpend    string `json:"spotMaxSpend,omitempty"`
	SpotQuoteBudget string `json:"spotQuoteBudget,omitempty"`
}

type SpotBuyQuoteResponse struct {
	Mode       string `json:"mode,omitempty"`
	BestAsk    string `json:"bestAsk"`
	MaxPrice   string `json:"maxPrice"`
	MaxSpend   string `json:"maxSpend"`
	Qty        string `json:"qty"`
	OrderValue string `json:"orderValue"`
	Fee        string `json:"fee"`
	Reserved   string `json:"reserved"`
}

func (c *Client) SpotBuyQuote(ctx context.Context, account, symbol, spend, bps string) (SpotBuyQuoteResponse, error) {
	var result SpotBuyQuoteResponse
	err := c.tradeCall(ctx, http.MethodGet, "/spot-buy-quote", url.Values{
		"account": {account}, "symbol": {symbol}, "maxSpend": {spend}, "slippageBps": {bps},
	}, &result)
	return result, err
}

// SpotBudgetBuyQuote is deliberately versioned separately. An old engine must
// fail closed rather than return a quote for the fixed-quantity market flow.
func (c *Client) SpotBudgetBuyQuote(ctx context.Context, account, symbol, spend string) (SpotBuyQuoteResponse, error) {
	var out SpotBuyQuoteResponse
	err := c.tradeCall(ctx, http.MethodGet, "/spot-budget-buy-quote", url.Values{
		"account": {account}, "symbol": {symbol}, "maxSpend": {spend},
	}, &out)
	return out, err
}

type SpotFeeResponse struct {
	MakerRate string `json:"makerRate"`
	TakerRate string `json:"takerRate"`
}

func (c *Client) SpotFees(ctx context.Context, account string) (SpotFeeResponse, error) {
	var result SpotFeeResponse
	err := c.tradeCall(ctx, http.MethodGet, "/spot-fees", url.Values{"account": {account}}, &result)
	return result, err
}

type FuturesFeeResponse struct {
	Symbol                string `json:"symbol"`
	MakerRate             string `json:"makerRate"`
	TakerRate             string `json:"takerRate"`
	LiquidationRate       string `json:"liquidationRate"`
	MaintenanceMarginRate string `json:"maintenanceMarginRate"`
	IsolatedTriggerPolicy string `json:"isolatedTriggerPolicy"`
}

func (c *Client) FuturesFees(ctx context.Context, account, symbol string) (FuturesFeeResponse, error) {
	var result FuturesFeeResponse
	err := c.tradeCall(ctx, http.MethodGet, "/futures-fees", url.Values{"account": {account}, "symbol": {symbol}}, &result)
	return result, err
}

type OrderResponse struct {
	OrderID string `json:"orderId"`
	Status  string `json:"status"`
	Filled  string `json:"filled"`
	Trades  int    `json:"trades"`
}

type AttachedOrder struct {
	Parent     TradeOrder
	TakeProfit *TradeOrder
	StopLoss   *TradeOrder
}

// AttachedOrderResponse is the payload from the engine's atomic
// POST /attached-order.
type AttachedOrderResponse struct {
	OrderID           string `json:"orderId"`
	Status            string `json:"status"`
	Filled            string `json:"filled"`
	Trades            int    `json:"trades"`
	GroupID           string `json:"groupId,omitempty"`
	TakeProfitID      string `json:"takeProfitId,omitempty"`
	StopLossID        string `json:"stopLossId,omitempty"`
	ProtectionPending bool   `json:"protectionPending,omitempty"`
}

// SubmitAttachedOrder places the entry and its TP/SL legs as one atomic
// engine request. The engine itself only activates and places the legs
// once the entry actually fills, sized to the real fill (not the requested
// quantity), and links them with a shared GroupID so the engine's OCO
// listener can cancel the sibling leg the instant one triggers and resize
// both on partial close/liquidation/reversal. This replaced a prior
// implementation that submitted the entry and each leg as independent,
// unlinked /order calls with no OCO or resize guarantees.
func (c *Client) SubmitAttachedOrder(ctx context.Context, attached AttachedOrder) (AttachedOrderResponse, error) {
	if attached.Parent.SpotQuoteBudget != "" ||
		(attached.TakeProfit != nil && attached.TakeProfit.SpotQuoteBudget != "") ||
		(attached.StopLoss != nil && attached.StopLoss.SpotQuoteBudget != "") {
		return AttachedOrderResponse{}, fmt.Errorf("Spot quote budgets are not supported on attached orders")
	}

	q := url.Values{}
	q.Set("account", attached.Parent.AccountID)
	q.Set("symbol", attached.Parent.Symbol)
	q.Set("market", attached.Parent.Market)
	q.Set("side", attached.Parent.Side)
	q.Set("type", attached.Parent.Type)
	q.Set("price", attached.Parent.Price)
	q.Set("qty", attached.Parent.Qty)
	setOptional(q, "stopPrice", attached.Parent.StopPrice)
	setOptional(q, "spotMaxPrice", attached.Parent.SpotMaxPrice)
	setOptional(q, "spotMaxSpend", attached.Parent.SpotMaxSpend)
	if attached.Parent.ReduceOnly {
		q.Set("reduceOnly", "true")
	}
	if attached.Parent.SlippageBps != nil {
		q.Set("slippageBps", fmt.Sprintf("%d", *attached.Parent.SlippageBps))
	}
	if attached.Parent.Leverage != nil {
		q.Set("leverage", fmt.Sprintf("%d", *attached.Parent.Leverage))
	}
	setOptional(q, "marginMode", attached.Parent.MarginMode)
	setOptional(q, "clientOrderId", attached.Parent.ClientOrderID)
	// TakeProfit is always a LIMIT-style leg on the engine (parseLegSpec's
	// "tp" group only ever reads its Price field into the group's
	// LimitPrice — see attached_order.go — never a StopPrice), while
	// StopLoss is always STOP-style (only its StopPrice is read). The
	// frontend previously sent the TP leg with only a stopPrice set and no
	// price, which correctly maps to nothing here: tpPrice stayed empty, so
	// the engine's parseLegSpec(q, "tp") found no populated field and
	// silently treated the TP leg as absent. The actual fix is at the
	// frontend call site (TradePanel.tsx), which must submit the take-profit
	// leg's target as Price, not StopPrice.
	if attached.TakeProfit != nil {
		q.Set("tpPrice", attached.TakeProfit.Price)
	}
	if attached.StopLoss != nil {
		q.Set("slStopPrice", attached.StopLoss.StopPrice)
	}

	var out AttachedOrderResponse
	err := c.tradeCall(ctx, http.MethodPost, "/attached-order", q, &out)
	return out, err
}

type OrdersResponse struct {
	Orders json.RawMessage `json:"orders"`
}
type OrderHistoryResponse struct {
	Orders     json.RawMessage `json:"orders"`
	NextCursor string          `json:"nextCursor,omitempty"`
}

// HistoryFilter narrows an order-history or fills query. Empty/zero fields
// impose no filter. Shared by OrderHistory and Fills since both endpoints
// accept the same filter shape.
type HistoryFilter struct {
	Symbol string
	Market string
	After  string // RFC3339Nano
	Before string // RFC3339Nano; also the pagination cursor
	Limit  int
}

func (c *Client) OrderHistory(ctx context.Context, accountID string, f HistoryFilter) (OrderHistoryResponse, error) {
	q := url.Values{"account": {accountID}, "limit": {fmt.Sprintf("%d", f.Limit)}}
	setOptional(q, "symbol", f.Symbol)
	setOptional(q, "market", f.Market)
	setOptional(q, "after", f.After)
	setOptional(q, "before", f.Before)
	var out OrderHistoryResponse
	err := c.tradeCall(ctx, http.MethodGet, "/order-history", q, &out)
	return out, err
}

type FillsResponse struct {
	Fills      json.RawMessage `json:"fills"`
	NextCursor string          `json:"nextCursor,omitempty"`
}

func (c *Client) Fills(ctx context.Context, accountID string, f HistoryFilter) (FillsResponse, error) {
	q := url.Values{"account": {accountID}, "limit": {fmt.Sprintf("%d", f.Limit)}}
	setOptional(q, "symbol", f.Symbol)
	setOptional(q, "market", f.Market)
	setOptional(q, "after", f.After)
	setOptional(q, "before", f.Before)
	var out FillsResponse
	err := c.tradeCall(ctx, http.MethodGet, "/fills", q, &out)
	return out, err
}

type FundingHistoryResponse struct {
	Payments   json.RawMessage `json:"payments"`
	NextCursor string          `json:"nextCursor,omitempty"`
}

// FundingHistory returns an account's persisted funding payments — the
// queryable complement to the live WebSocket FUNDING event, so the funding
// tab survives a refresh, reconnect, or login on another device.
func (c *Client) FundingHistory(ctx context.Context, accountID string, f HistoryFilter) (FundingHistoryResponse, error) {
	q := url.Values{"account": {accountID}, "limit": {fmt.Sprintf("%d", f.Limit)}}
	setOptional(q, "symbol", f.Symbol)
	setOptional(q, "after", f.After)
	setOptional(q, "before", f.Before)
	var out FundingHistoryResponse
	err := c.tradeCall(ctx, http.MethodGet, "/funding-history", q, &out)
	return out, err
}

type PnlHistoryResponse struct {
	Entries    json.RawMessage `json:"entries"`
	NextCursor string          `json:"nextCursor,omitempty"`
}

// PnlHistory returns an account's authoritative realized-PnL events (each
// full or partial futures position close, including forced liquidations).
func (c *Client) PnlHistory(ctx context.Context, accountID string, f HistoryFilter) (PnlHistoryResponse, error) {
	q := url.Values{"account": {accountID}, "limit": {fmt.Sprintf("%d", f.Limit)}}
	setOptional(q, "symbol", f.Symbol)
	setOptional(q, "after", f.After)
	setOptional(q, "before", f.Before)
	var out PnlHistoryResponse
	err := c.tradeCall(ctx, http.MethodGet, "/pnl-history", q, &out)
	return out, err
}

type PositionsResponse struct {
	Futures json.RawMessage `json:"futures"`
	Options json.RawMessage `json:"options"`
}

type BalanceResponse struct {
	Account   string `json:"account"`
	Asset     string `json:"asset"`
	Balance   string `json:"balance"`
	Reserved  string `json:"reserved"`
	Available string `json:"available"`
}

// SubmitOrder forwards an account-scoped order using the internal service
// credential. The account is supplied by the calling gateway, not the user.
func (c *Client) SubmitOrder(ctx context.Context, order TradeOrder) (OrderResponse, error) {
	if order.SpotQuoteBudget != "" {
		// Never pass a budget order to /order: older engines don't know the
		// budget field and may treat them as ordinary quantity orders.
		var out OrderResponse
		err := c.tradeCall(ctx, http.MethodPost, "/spot-budget-buy", url.Values{
			"account": {order.AccountID}, "symbol": {order.Symbol},
			"spotQuoteBudget": {order.SpotQuoteBudget}, "clientOrderId": {order.ClientOrderID},
		}, &out)
		if err == nil && (out.OrderID == "" || out.Status == "") {
			err = fmt.Errorf("incomplete budget order response")
		}
		return out, err
	}

	q := url.Values{}
	q.Set("account", order.AccountID)
	q.Set("symbol", order.Symbol)
	q.Set("market", order.Market)
	q.Set("side", order.Side)
	q.Set("type", order.Type)
	q.Set("price", order.Price)
	q.Set("qty", order.Qty)
	setOptional(q, "stopPrice", order.StopPrice)
	if order.ReduceOnly {
		q.Set("reduceOnly", "true")
	}
	if order.SlippageBps != nil {
		q.Set("slippageBps", fmt.Sprintf("%d", *order.SlippageBps))
	}
	if order.Leverage != nil {
		q.Set("leverage", fmt.Sprintf("%d", *order.Leverage))
	}
	setOptional(q, "marginMode", order.MarginMode)
	setOptional(q, "optionType", order.OptionType)
	setOptional(q, "strike", order.Strike)
	setOptional(q, "expiry", order.Expiry)
	setOptional(q, "clientOrderId", order.ClientOrderID)
	setOptional(q, "budget", order.Budget)
	setOptional(q, "spotMaxPrice", order.SpotMaxPrice)
	setOptional(q, "spotMaxSpend", order.SpotMaxSpend)

	var out OrderResponse
	err := c.tradeCall(ctx, http.MethodPost, "/order", q, &out)
	return out, err
}

func (c *Client) CancelOrder(ctx context.Context, accountID, symbol, market, orderID string) (OrderResponse, error) {
	q := url.Values{"account": {accountID}, "symbol": {symbol}, "market": {market}, "order_id": {orderID}}
	var out OrderResponse
	err := c.tradeCall(ctx, http.MethodPost, "/cancel", q, &out)
	return out, err
}

// AmendOrder forwards a conditional edit of one existing order. The response
// is a complete, owner-scoped open-order snapshot from the engine.
func (c *Client) AmendOrder(ctx context.Context, accountID, symbol, market, orderID, version, price, remaining string) (json.RawMessage, error) {
	q := url.Values{
		"account": {accountID}, "symbol": {symbol}, "market": {market}, "order_id": {orderID},
		"version": {version}, "price": {price}, "remaining": {remaining},
	}
	var out json.RawMessage
	err := c.tradeCall(ctx, http.MethodPost, "/amend", q, &out)
	return out, err
}

func (c *Client) Orders(ctx context.Context, accountID string) (OrdersResponse, error) {
	var out OrdersResponse
	err := c.tradeCall(ctx, http.MethodGet, "/orders", url.Values{"account": {accountID}}, &out)
	return out, err
}

func (c *Client) Positions(ctx context.Context, accountID string) (PositionsResponse, error) {
	var out PositionsResponse
	err := c.tradeCall(ctx, http.MethodGet, "/positions", url.Values{"account": {accountID}}, &out)
	return out, err
}

func (c *Client) Balance(ctx context.Context, accountID, asset string) (BalanceResponse, error) {
	var out BalanceResponse
	err := c.tradeCall(ctx, http.MethodGet, "/admin/balance", url.Values{"account": {accountID}, "asset": {asset}}, &out)
	return out, err
}

// BalanceForMarket is Balance with an explicit market pool (e.g. "FUTURES")
// — Phase 6 of ~/.claude/plans/wallet-separation.md: the frontend's
// balances-by-area view needs the live Futures balance, which only exists
// in the engine's own in-memory risk.Ledger, never in Postgres
// user_balances (Spot-only — see LedgerRepo.BalanceFor's doc comment).
// Balance itself stays market-less (defaults to SPOT engine-side) so its
// existing callers are unaffected.
func (c *Client) BalanceForMarket(ctx context.Context, accountID, market, asset string) (BalanceResponse, error) {
	var out BalanceResponse
	err := c.tradeCall(ctx, http.MethodGet, "/admin/balance", url.Values{"account": {accountID}, "asset": {asset}, "market": {market}}, &out)
	return out, err
}

// tickerResponse is a minimal projection of the engine's /ticker payload —
// only the field SpotMidPrice actually needs, not the full set (fees,
// funding rate, 24h stats) the real endpoint returns.
type tickerResponse struct {
	MidPrice string `json:"midPrice"`
}

// SpotMidPrice fetches the current SPOT mid price for symbol (e.g.
// "BI2X-BI2XUSD") as a human-decimal string, same convention as every
// other price figure in this API. Used by the SIP/SWP worker
// (internal/api/sipswp.go) to convert a plan's fixed USD amount into a
// base-asset quantity at execution time — the engine's /ticker is a public
// (non-gated) endpoint, so this goes through tradeCall purely for its
// existing HTTP-client plumbing, not because the secret header is actually
// required here.
func (c *Client) SpotMidPrice(ctx context.Context, symbol string) (string, error) {
	var out tickerResponse
	err := c.tradeCall(ctx, http.MethodGet, "/ticker", url.Values{"symbol": {symbol}, "market": {"SPOT"}}, &out)
	if err != nil {
		return "", err
	}
	if out.MidPrice == "" {
		return "", fmt.Errorf("no mid price available for %s", symbol)
	}
	return out.MidPrice, nil
}

// HaltedSymbol is one entry of the engine's current halt state.
type HaltedSymbol struct {
	Symbol string `json:"symbol"`
	Market string `json:"market"`
	Reason string `json:"reason"`
	Note   string `json:"note"`
}

// HaltedSymbolsResponse is the engine's /admin/halted payload.
type HaltedSymbolsResponse struct {
	Halted []HaltedSymbol `json:"halted"`
}

// HaltedSymbols lists every symbol/market the engine is currently refusing
// orders for. A settlement failure halts a market for EVERY account trading
// it, so this is what makes an outage visible to an admin instead of only
// showing up as every order mysteriously rejecting.
func (c *Client) HaltedSymbols(ctx context.Context) (HaltedSymbolsResponse, error) {
	var out HaltedSymbolsResponse
	err := c.tradeCall(ctx, http.MethodGet, "/admin/halted", url.Values{}, &out)
	return out, err
}

// ResumeSymbol clears a halt, re-enabling trading. The engine's own endpoint
// replies in plain text rather than JSON, so this uses tradeCallRaw.
func (c *Client) ResumeSymbol(ctx context.Context, symbol, market string) error {
	return c.tradeCallRaw(ctx, http.MethodPost, "/admin/resume", url.Values{
		"symbol": {symbol},
		"market": {market},
	})
}

// tradeCallRaw is tradeCall for engine endpoints that return plain text
// instead of JSON. It still surfaces a non-2xx as *Error so the caller can
// preserve the engine's status code.
func (c *Client) tradeCallRaw(ctx context.Context, method, path string, q url.Values) error {
	if !c.Enabled() || c.secret == "" {
		return fmt.Errorf("matching engine gateway is not configured")
	}
	req, err := http.NewRequestWithContext(ctx, method, c.baseURL+path+"?"+q.Encode(), nil)
	if err != nil {
		return err
	}
	req.Header.Set("X-Engine-Secret", c.secret)
	resp, err := c.http.Do(req)
	if err != nil {
		return fmt.Errorf("engine trade request: %w", err)
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		return err
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return &Error{Status: resp.StatusCode, Message: string(body)}
	}
	return nil
}

func (c *Client) tradeCall(ctx context.Context, method, path string, q url.Values, out any) error {
	if !c.Enabled() || c.secret == "" {
		return fmt.Errorf("matching engine gateway is not configured")
	}
	req, err := http.NewRequestWithContext(ctx, method, c.baseURL+path+"?"+q.Encode(), nil)
	if err != nil {
		return err
	}
	req.Header.Set("X-Engine-Secret", c.secret)
	resp, err := c.http.Do(req)
	if err != nil {
		return fmt.Errorf("engine trade request: %w", err)
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		return err
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return &Error{Status: resp.StatusCode, Message: string(body)}
	}
	if err := json.Unmarshal(body, out); err != nil {
		return fmt.Errorf("decode engine response: %w", err)
	}
	return nil
}

func setOptional(q url.Values, key, value string) {
	if value != "" {
		q.Set(key, value)
	}
}

// Error preserves the engine HTTP status so gateway handlers can return a
// meaningful client error without exposing a generic 500 for an order reject.
type Error struct {
	Status  int
	Message string
}

func (e *Error) Error() string { return e.Message }
