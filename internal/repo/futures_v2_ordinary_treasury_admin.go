//go:build bitdx_isolated_lab

package repo

import (
	"context"
	"errors"
	"regexp"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
)

// Only explicitly scoped synthetic wallet personas may supply or receive
// isolated admin Treasury allocations. These aren't trading-wallet roles.
const (
	OrdinaryTreasuryWalletRole = "isolated-v2-ordinary-treasury"
	OrdinaryCustodyWalletRole  = "isolated-v2-ordinary-custody"
)

var ordinaryTreasuryRequestID = regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$`)

// f2OrdinaryTreasuryAllocationDDL records the immutable, balanced funding
// transfer. It is deliberately independent of fee income, trading receipts,
// reserves and bankruptcy. No field supplied by a browser selects an account.
const f2OrdinaryTreasuryAllocationDDL = `
CREATE TABLE IF NOT EXISTS public.futures_v2_ordinary_treasury_allocations (
 request_id uuid PRIMARY KEY,
 symbol text NOT NULL UNIQUE REFERENCES public.futures_v2_ordinary_clearing(symbol),
 actor text NOT NULL CHECK(btrim(actor)<>''),
 source_user_id text NOT NULL REFERENCES public.users(id),
 custody_user_id text NOT NULL UNIQUE REFERENCES public.users(id),
 source_ref text NOT NULL UNIQUE REFERENCES public.futures_v2_ordinary_clearing(source_ref),
 amount_raw bigint NOT NULL CHECK(amount_raw>0),
 source_total_delta_raw bigint NOT NULL,
 custody_total_delta_raw bigint NOT NULL,
 custody_locked_delta_raw bigint NOT NULL,
 created_at timestamptz NOT NULL,
 CHECK(source_user_id<>custody_user_id),
 CHECK(source_total_delta_raw = -amount_raw AND custody_total_delta_raw=amount_raw AND custody_locked_delta_raw=amount_raw)
);
CREATE OR REPLACE FUNCTION public.f2_ordinary_treasury_allocation_validate() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,public AS $f$
BEGIN
 IF NOT EXISTS(
  SELECT 1 FROM public.futures_v2_ordinary_clearing p
  WHERE p.symbol=NEW.symbol AND p.user_id=NEW.custody_user_id AND p.source_ref=NEW.source_ref
   AND p.initial_raw=NEW.amount_raw AND p.remaining_raw=NEW.amount_raw AND p.surplus_raw=0 AND p.version=1
   AND p.accept_surplus AND p.hold_excess_liability
 ) THEN
  RAISE EXCEPTION 'ordinary Treasury audit is not bound to its initial custody' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $f$;
DO $body$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='public.futures_v2_ordinary_treasury_allocations'::regclass
   AND tgname='f2_ordinary_treasury_allocation_validate') THEN
  CREATE TRIGGER f2_ordinary_treasury_allocation_validate BEFORE INSERT ON public.futures_v2_ordinary_treasury_allocations
  FOR EACH ROW EXECUTE FUNCTION public.f2_ordinary_treasury_allocation_validate();
 END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='public.futures_v2_ordinary_treasury_allocations'::regclass
   AND tgname='f2_ordinary_treasury_allocations_immutable') THEN
  CREATE TRIGGER f2_ordinary_treasury_allocations_immutable BEFORE UPDATE OR DELETE ON public.futures_v2_ordinary_treasury_allocations
  FOR EACH ROW EXECUTE FUNCTION public.futures_v2_prevent_rewrite();
 END IF;
END $body$;
`

type OrdinaryTreasuryGrant struct {
	Symbol, CustodyOwner string
	MaxRaw               int64
}

type OrdinaryTreasuryAllocationReceipt struct {
	RequestID, Symbol string
	AmountRaw         int64
	Replayed          bool
}

// IsolatedOrdinaryTreasuryAllocator is opt-in. The caller supplies trusted
// synthetic configuration, not web request parameters, and the store has
// already verified the owner-only, TCP-disabled disposable PostgreSQL pool.
type IsolatedOrdinaryTreasuryAllocator struct {
	store  *FuturesV2Store
	source string
	grants map[string]OrdinaryTreasuryGrant
}

func NewIsolatedOrdinaryTreasuryAllocator(store *FuturesV2Store, source string, grants []OrdinaryTreasuryGrant) (*IsolatedOrdinaryTreasuryAllocator, error) {
	if store == nil || !f2ID.MatchString(source) || !store.allowed[source] ||
		len(grants) == 0 || len(grants) > MaxOrdinaryClearingAdminSymbols {
		return nil, w.ErrInvalid
	}
	out := &IsolatedOrdinaryTreasuryAllocator{store: store, source: source, grants: make(map[string]OrdinaryTreasuryGrant, len(grants))}
	owners := map[string]bool{source: true}
	for _, grant := range grants {
		if !f2ID.MatchString(grant.Symbol) || !f2ID.MatchString(grant.CustodyOwner) || grant.MaxRaw <= 0 ||
			!store.allowed[grant.CustodyOwner] || owners[grant.CustodyOwner] || out.grants[grant.Symbol].Symbol != "" {
			return nil, w.ErrInvalid
		}
		owners[grant.CustodyOwner] = true
		out.grants[grant.Symbol] = grant
	}
	return out, nil
}

func (a *IsolatedOrdinaryTreasuryAllocator) AllocateOrdinaryClearingFromTreasury(ctx context.Context, requestID, actor, symbol string, amount int64) (OrdinaryTreasuryAllocationReceipt, error) {
	var out OrdinaryTreasuryAllocationReceipt
	grant, ok := a.grants[symbol]
	if !f2ID.MatchString(symbol) || !ordinaryTreasuryRequestID.MatchString(requestID) || actor != "admin" || amount <= 0 {
		return out, w.ErrInvalid
	}
	// Shared with all tagged wallet execution, window and recovery changes.
	// Together with row locks, this serializes request replay and concurrent
	// debits from the same Treasury even across different contracts.
	err := a.store.windowTx(ctx, func(tx pgx.Tx) error {
		var priorActor, priorSource, priorCustodian string
		e := tx.QueryRow(ctx, `SELECT request_id::text,symbol,actor,source_user_id,custody_user_id,amount_raw
		 FROM public.futures_v2_ordinary_treasury_allocations WHERE request_id=$1::uuid`, requestID).
			Scan(&out.RequestID, &out.Symbol, &priorActor, &priorSource, &priorCustodian, &out.AmountRaw)
		if e == nil {
			if !ok || out.Symbol != symbol || out.AmountRaw != amount || priorActor != actor || priorSource != a.source || priorCustodian != grant.CustodyOwner {
				return w.ErrConflict
			}
			out.Replayed = true
			return nil
		}
		if !errors.Is(e, pgx.ErrNoRows) {
			return e
		}
		if !ok {
			return w.ErrInvalid
		}
		if amount > grant.MaxRaw {
			return w.ErrConflict
		}
		sourceRef := "ordinary-treasury:" + requestID
		var occupied bool
		if e = tx.QueryRow(ctx, `SELECT EXISTS(
		   SELECT 1 FROM public.futures_v2_ordinary_clearing WHERE symbol=$1 OR source_ref=$2)
		 OR EXISTS(SELECT 1 FROM public.futures_v2_evidence WHERE kind IN ('funding','window-funding') AND payload->>'sourceRef'=$2)`,
			symbol, sourceRef).Scan(&occupied); e != nil {
			return e
		}
		if occupied {
			return w.ErrConflict
		}
		if e = f2CheckOrdinaryTreasuryAccount(ctx, tx, a.source, OrdinaryTreasuryWalletRole); e != nil {
			return e
		}
		if e = f2CheckOrdinaryTreasuryAccount(ctx, tx, grant.CustodyOwner, OrdinaryCustodyWalletRole); e != nil {
			return e
		}
		// The source's Treasury balance must already exist, be fully
		// spendable, and contain enough cash. No new funds are minted.
		tag, e := tx.Exec(ctx, `UPDATE public.user_balances SET "BI2XUSD"="BI2XUSD"-$2::bigint,updated_at=clock_timestamp()
		 WHERE market_type='FUTURES' AND user_id=$1 AND "BI2XUSD_locked"=0 AND "BI2XUSD">=$2::bigint`, a.source, amount)
		if e != nil {
			return e
		}
		if tag.RowsAffected() != 1 {
			return w.ErrUnfunded
		}
		// An existing custody balance must be untouched (zero) before the
		// first allocation. Success credits and locks the entire transfer.
		tag, e = tx.Exec(ctx, `UPDATE public.user_balances SET "BI2XUSD"=$2::bigint,"BI2XUSD_locked"=$2::bigint,updated_at=clock_timestamp()
		 WHERE market_type='FUTURES' AND user_id=$1 AND "BI2XUSD"=0 AND "BI2XUSD_locked"=0`, grant.CustodyOwner, amount)
		if e != nil {
			return e
		}
		if tag.RowsAffected() != 1 {
			return w.ErrConflict
		}
		_, e = tx.Exec(ctx, `INSERT INTO public.futures_v2_ordinary_clearing(symbol,user_id,source_ref,initial_raw,remaining_raw,
		 accept_surplus,hold_excess_liability,version,allocated_at) VALUES($1,$2,$3,$4,$4,true,true,1,clock_timestamp())`,
			symbol, grant.CustodyOwner, sourceRef, amount)
		if e != nil {
			return e
		}
		_, e = tx.Exec(ctx, `INSERT INTO public.futures_v2_ordinary_treasury_allocations(request_id,symbol,actor,source_user_id,custody_user_id,source_ref,
		 amount_raw,source_total_delta_raw,custody_total_delta_raw,custody_locked_delta_raw,created_at)
		 VALUES($1::uuid,$2,$3,$4,$5,$6,$7::bigint,-$7::bigint,$7::bigint,$7::bigint,clock_timestamp())`,
			requestID, symbol, actor, a.source, grant.CustodyOwner, sourceRef, amount)
		if e != nil {
			return e
		}
		out = OrdinaryTreasuryAllocationReceipt{RequestID: requestID, Symbol: symbol, AmountRaw: amount}
		return nil
	})
	if err != nil {
		return OrdinaryTreasuryAllocationReceipt{}, err
	}
	return out, nil
}

func f2CheckOrdinaryTreasuryAccount(ctx context.Context, tx pgx.Tx, owner, role string) error {
	if e := f2OrdinaryCheckLegacyOwner(ctx, tx, owner); e != nil {
		return e
	}
	var actual string
	if e := tx.QueryRow(ctx, `SELECT wallet_type FROM public.users WHERE id=$1 FOR UPDATE`, owner).Scan(&actual); e != nil {
		return e
	}
	if actual != role {
		return w.ErrConflict
	}
	var encumbered bool
	if e := tx.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM public.futures_v2_orders WHERE user_id=$1 AND
	 (state='OPEN' OR qty_raw>0 OR risk_raw>0 OR fee_raw>0 OR opening_raw>0))
	 OR EXISTS(SELECT 1 FROM public.futures_v2_lots WHERE user_id=$1 AND (qty_raw>0 OR risk_raw>0 OR fee_raw>0))
	 OR EXISTS(SELECT 1 FROM public.futures_v2_incidents WHERE state='PENDING' AND (debtor_user_id=$1 OR beneficiary_user_id=$1))
	 OR EXISTS(SELECT 1 FROM public.futures_v2_funding WHERE user_id=$1 AND remaining_raw>0)
	 OR EXISTS(SELECT 1 FROM public.futures_v2_window_funds WHERE user_id=$1 AND remaining_raw>0)
	 OR EXISTS(SELECT 1 FROM public.futures_v2_ordinary_clearing WHERE user_id=$1)`, owner).Scan(&encumbered); e != nil {
		return e
	}
	if encumbered {
		return w.ErrConflict
	}
	return nil
}
