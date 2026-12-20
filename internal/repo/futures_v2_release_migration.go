//go:build bitdx_isolated_lab

package repo

import (
	"context"
	"errors"
	"fmt"
	"slices"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

var ErrFuturesV2ReleaseOff = errors.New("no eligible Futures V2 release admission")
var ErrFuturesV2DrainIncomplete = errors.New("Futures V2 drain or settlement proof incomplete")

const futuresReleaseDDL = `
CREATE TABLE IF NOT EXISTS public.futures_v2_release_manifest (
 id text PRIMARY KEY, revision bigint NOT NULL CHECK(revision>0),
 symbol text NOT NULL, policy_id text NOT NULL REFERENCES public.futures_v2_policies,
 operator text NOT NULL, approval_ref text NOT NULL, policy_epoch bigint NOT NULL CHECK(policy_epoch>0), expires_at timestamptz NOT NULL, legacy_generation bigint NOT NULL CHECK(legacy_generation>0),
 state text NOT NULL CHECK(state IN ('ACTIVE','DRAINING','OFF')),
 mode text NOT NULL CHECK(mode='ISOLATED_LIMIT'), created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS public.futures_v2_release_members (
 manifest_id text NOT NULL REFERENCES public.futures_v2_release_manifest,
 user_id text NOT NULL REFERENCES public.users(id),
 eligibility text NOT NULL CHECK (eligibility IN ('ELIGIBLE','LEGACY')),
 reason text NOT NULL, PRIMARY KEY(manifest_id,user_id)
);
CREATE TABLE IF NOT EXISTS public.futures_v2_release_audit (
 manifest_id text NOT NULL REFERENCES public.futures_v2_release_manifest,
 revision bigint NOT NULL, actor text NOT NULL, action text NOT NULL, reason text NOT NULL,
 occurred_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY(manifest_id,revision)
);
CREATE OR REPLACE FUNCTION public.futures_v2_release_immutable() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'Futures V2 release history is immutable' USING ERRCODE='23514'; END $$;
CREATE OR REPLACE FUNCTION public.futures_v2_release_progress() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Futures V2 manifests cannot be deleted' USING ERRCODE='23514'; END IF;
 IF NEW.revision<>OLD.revision+1 OR
    (to_jsonb(NEW)-'state'-'revision')<>(to_jsonb(OLD)-'state'-'revision') OR
    NOT ((OLD.state='ACTIVE' AND NEW.state='DRAINING') OR (OLD.state='DRAINING' AND NEW.state='OFF'))
 THEN RAISE EXCEPTION 'invalid Futures V2 release transition' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
DO $$ BEGIN
 IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid='public.futures_v2_release_members'::regclass AND tgname='release_immutable') THEN
  CREATE TRIGGER release_immutable BEFORE UPDATE OR DELETE ON public.futures_v2_release_members FOR EACH ROW EXECUTE FUNCTION public.futures_v2_release_immutable();
  CREATE TRIGGER release_immutable BEFORE UPDATE OR DELETE ON public.futures_v2_release_audit FOR EACH ROW EXECUTE FUNCTION public.futures_v2_release_immutable();
  CREATE TRIGGER release_progress BEFORE UPDATE OR DELETE ON public.futures_v2_release_manifest FOR EACH ROW EXECUTE FUNCTION public.futures_v2_release_progress();
 END IF;
END $$;
`

// FuturesV2ReleasePlan is intentionally closed scope. Enabled must be an
// explicit opt-in; the installed schema alone never enables anyone.
type FuturesV2ReleasePlan struct {
	Enabled                                                   bool
	ManifestID, Symbol, PolicyID, Mode, Operator, ApprovalRef string
	LegacyGeneration                                          int64
	PolicyEpoch                                               int64
	ExpiresAt                                                 time.Time
	Accounts                                                  []string
}
type FuturesV2ReleaseOutcome struct {
	ManifestID              string
	Revision                int64
	Eligible, Grandfathered []string
}

// FuturesV2DrainProof must attest the recovered matcher journal and remaining
// in-flight native proofs under this transaction. A nil verifier cannot roll
// back. Returning nil must mean all effects are reconciled and the matcher is
// quiesced, NOT merely that the process responded to health checks.
type FuturesV2DrainProof func(context.Context, pgx.Tx, string) error

func InstallFuturesV2ReleaseRehearsal(ctx context.Context, pool *pgxpool.Pool) error {
	if err := InstallFuturesV2LabSchema(ctx, pool); err != nil {
		return err
	}
	tx, err := pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx)
	if err = lockFuturesRelease(ctx, tx); err != nil {
		return err
	}
	if _, err = tx.Exec(ctx, futuresReleaseDDL, pgx.QueryExecModeSimpleProtocol); err != nil {
		return err
	}
	return tx.Commit(ctx)
}
func lockFuturesRelease(ctx context.Context, tx pgx.Tx) error {
	// Same order as V2 wallet store. Hold through financial commit.
	_, err := tx.Exec(ctx, `SELECT pg_advisory_xact_lock(4518702111102)`)
	return err
}
func releaseID(s string) bool { return f2ID.MatchString(s) }

// freezeLegacyEvidence pins the actual same-database legacy projections for
// this check. The caller must previously fence any independent engine writer;
// an SQL snapshot cannot see plans held in memory or another database.
func freezeLegacyEvidence(ctx context.Context, tx pgx.Tx, generation int64) error {
	if _, err := tx.Exec(ctx, `LOCK TABLE public.attachment_outbox, public.client_order_reservations, public.engine_state_meta,
	 public.engine_state_orders,public.engine_state_positions,public.engine_state_reservations,public.settlement_journal IN SHARE MODE NOWAIT`); err != nil {
		return err
	}
	var g int64
	var flushed bool
	if err := tx.QueryRow(ctx, `SELECT generation,last_flush_at IS NOT NULL AND last_flush_at>=tracking_since FROM public.engine_state_meta WHERE id=1`).Scan(&g, &flushed); err != nil {
		return err
	}
	if !flushed || g != generation {
		return ErrFuturesV2ReleaseOff
	}
	// Missing owner or instrument on an open position cannot be safely
	// attributed. This must block the whole proof rather than enroll someone.
	var bad bool
	if err := tx.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM public.engine_state_positions WHERE NOT closed AND
	 (COALESCE(pos_json->>'AccountID','')='' OR COALESCE(pos_json->>'Symbol','')=''))`).Scan(&bad); err != nil {
		return err
	}
	if bad {
		return ErrFuturesV2ReleaseOff
	}
	return nil
}
func legacyReleaseBlock(ctx context.Context, tx pgx.Tx, user string) (string, error) {
	var reason string
	err := tx.QueryRow(ctx, `SELECT CASE
	 WHEN EXISTS(SELECT 1 FROM public.engine_state_orders WHERE account_id=$1 AND market='FUTURES' AND open) THEN 'legacy-open-order'
	 WHEN EXISTS(SELECT 1 FROM public.engine_state_positions WHERE NOT closed AND pos_json->>'AccountID'=$1) THEN 'legacy-open-position'
	 WHEN EXISTS(SELECT 1 FROM public.engine_state_reservations WHERE account_id=$1 AND market='FUTURES'
	         AND (amount !~ '^0([.]0+)?$')) THEN 'legacy-reservation'
	 WHEN EXISTS(SELECT 1 FROM public.settlement_journal WHERE state IN ('pending','blocked') AND ($1=ANY(account_ids) OR cardinality(account_ids)=0)) THEN 'legacy-unsettled'
	 WHEN EXISTS(SELECT 1 FROM public.client_order_reservations WHERE account_id=$1 AND state='pending') THEN 'legacy-in-flight'
	 WHEN EXISTS(SELECT 1 FROM public.attachment_outbox WHERE account_id=$1 AND state<>'done') THEN 'legacy-protection-in-flight'
	 ELSE '' END`, user).Scan(&reason)
	return reason, err
}
func noUnattributedCash(ctx context.Context, tx pgx.Tx, user string) (bool, error) {
	var actual, good bool
	err := tx.QueryRow(ctx, `SELECT true,"BI2XUSD_locked"=
	  COALESCE((SELECT sum(risk_raw::numeric+fee_raw+opening_raw) FROM public.futures_v2_orders WHERE user_id=$1),0)
	 +COALESCE((SELECT sum(risk_raw::numeric+fee_raw) FROM public.futures_v2_lots WHERE user_id=$1),0)
	 +COALESCE((SELECT sum(remaining_raw::numeric) FROM public.futures_v2_funding WHERE user_id=$1),0)
 +COALESCE((SELECT sum(remaining_raw::numeric) FROM public.futures_v2_window_funds WHERE user_id=$1),0)
 +COALESCE((SELECT sum(remaining_raw::numeric+surplus_raw) FROM public.futures_v2_ordinary_clearing WHERE user_id=$1),0)
	 AND "BI2XUSD">="BI2XUSD_locked" AND "BI2XUSD_locked">=0
	 FROM public.user_balances WHERE user_id=$1 AND market_type='FUTURES' FOR UPDATE`, user).Scan(&actual, &good)
	if errors.Is(err, pgx.ErrNoRows) {
		return false, nil
	}
	return actual && good, err
}

// ActivateFuturesV2ReleaseRehearsal records a manifest and its immutable
// classification against existing rows; it never converts a legacy order,
// position, lock, or effect. The approval ref stands for a separate verified
// rehearsal decision; this API is not an approval verifier or production switch.
func ActivateFuturesV2ReleaseRehearsal(ctx context.Context, pool *pgxpool.Pool, p FuturesV2ReleasePlan) (out FuturesV2ReleaseOutcome, err error) {
	if !p.Enabled || p.Mode != "ISOLATED_LIMIT" || !releaseID(p.ManifestID) || !releaseID(p.PolicyID) || !releaseID(p.Symbol) ||
		!releaseID(p.Operator) || !releaseID(p.ApprovalRef) || p.LegacyGeneration < 1 || p.PolicyEpoch < 1 || !p.ExpiresAt.After(time.Now()) || len(p.Accounts) == 0 || len(p.Accounts) > 200 {
		return out, ErrFuturesV2ReleaseOff
	}
	if err = ValidateFuturesV2LabPool(ctx, pool); err != nil {
		return out, err
	}
	accounts := slices.Clone(p.Accounts)
	slices.Sort(accounts)
	if len(slices.Compact(slices.Clone(accounts))) != len(accounts) {
		return out, ErrFuturesV2ReleaseOff
	}
	tx, err := pool.Begin(ctx)
	if err != nil {
		return out, err
	}
	defer tx.Rollback(ctx)
	if err = lockFuturesRelease(ctx, tx); err != nil {
		return out, err
	}
	if err = freezeLegacyEvidence(ctx, tx, p.LegacyGeneration); err != nil {
		return out, err
	}
	var unresolved bool
	if err = tx.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM public.futures_v2_evidence e
       WHERE e.kind='matching' AND COALESCE(e.payload->>'symbol','') IN ($1,'') AND NOT EXISTS
        (SELECT 1 FROM public.futures_v2_executions x WHERE x.proof_id='execution:'||e.evidence_id AND x.symbol=$1))`, p.Symbol).Scan(&unresolved); err != nil {
		return out, err
	}
	if unresolved {
		return out, ErrFuturesV2ReleaseOff
	}

	var symbol, owner string
	if err = tx.QueryRow(ctx, `SELECT symbol,COALESCE(account_id,'') FROM public.futures_v2_policies WHERE policy_id=$1`, p.PolicyID).Scan(&symbol, &owner); err != nil {
		return out, err
	}
	if p.Symbol != symbol || (owner != "" && (len(accounts) != 1 || accounts[0] != owner)) {
		return out, ErrFuturesV2ReleaseOff
	}
	if _, err = tx.Exec(ctx, `INSERT INTO public.futures_v2_release_manifest(id,revision,symbol,policy_id,operator,approval_ref,legacy_generation,state,mode,policy_epoch,expires_at)
	 VALUES($1,1,$2,$3,$4,$5,$6,'ACTIVE',$7,$8,$9)`, p.ManifestID, p.Symbol, p.PolicyID, p.Operator, p.ApprovalRef, p.LegacyGeneration, p.Mode, p.PolicyEpoch, p.ExpiresAt); err != nil {
		return out, err
	}
	out = FuturesV2ReleaseOutcome{ManifestID: p.ManifestID, Revision: 1}
	for _, u := range accounts {
		if !releaseID(u) {
			return FuturesV2ReleaseOutcome{}, ErrFuturesV2ReleaseOff
		}
		reason, e := legacyReleaseBlock(ctx, tx, u)
		if e != nil {
			return FuturesV2ReleaseOutcome{}, e
		}
		if reason == "" {
			var owned bool
			e = tx.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM public.futures_v2_orders WHERE user_id=$1 AND (qty_raw>0 OR risk_raw>0 OR fee_raw>0 OR opening_raw>0))
             OR EXISTS(SELECT 1 FROM public.futures_v2_lots WHERE user_id=$1 AND (qty_raw>0 OR risk_raw>0 OR fee_raw>0))
             OR EXISTS(SELECT 1 FROM public.futures_v2_funding WHERE user_id=$1 AND remaining_raw>0)
             OR EXISTS(SELECT 1 FROM public.futures_v2_window_funds WHERE user_id=$1 AND remaining_raw>0)
             OR EXISTS(SELECT 1 FROM public.futures_v2_ordinary_clearing WHERE user_id=$1)
             OR EXISTS(SELECT 1 FROM public.futures_v2_incidents WHERE state='PENDING' AND (debtor_user_id=$1 OR beneficiary_user_id=$1))`, u).Scan(&owned)
			if e != nil {
				return FuturesV2ReleaseOutcome{}, e
			}
			if owned {
				reason = "existing-v2-custody-or-incident"
			}
		}
		if reason == "" {
			ok, e := noUnattributedCash(ctx, tx, u)
			if e != nil {
				return FuturesV2ReleaseOutcome{}, e
			}
			if !ok {
				reason = "wallet-unattributed-lock-or-missing"
			}
		}
		var duplicate bool
		if e = tx.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM public.futures_v2_release_members a
		 JOIN public.futures_v2_release_manifest m ON m.id=a.manifest_id WHERE a.user_id=$1 AND a.eligibility='ELIGIBLE' AND m.state<>'OFF')`, u).Scan(&duplicate); e != nil {
			return FuturesV2ReleaseOutcome{}, e
		}
		var lastEpoch int64
		if e = tx.QueryRow(ctx, `SELECT COALESCE(max(m.policy_epoch),0) FROM public.futures_v2_release_members a JOIN public.futures_v2_release_manifest m ON m.id=a.manifest_id WHERE a.user_id=$1 AND m.symbol=$2 AND a.eligibility='ELIGIBLE'`, u, p.Symbol).Scan(&lastEpoch); e != nil {
			return FuturesV2ReleaseOutcome{}, e
		}
		if duplicate || (reason == "" && p.PolicyEpoch <= lastEpoch) {
			return FuturesV2ReleaseOutcome{}, ErrFuturesV2ReleaseOff
		}
		state := "ELIGIBLE"
		if reason != "" {
			state = "LEGACY"
			out.Grandfathered = append(out.Grandfathered, u)
		} else {
			out.Eligible = append(out.Eligible, u)
			reason = "flat-verified-wallet-and-legacy-snapshot"
		}
		if _, err = tx.Exec(ctx, `INSERT INTO public.futures_v2_release_members VALUES($1,$2,$3,$4)`, p.ManifestID, u, state, reason); err != nil {
			return FuturesV2ReleaseOutcome{}, err
		}
	}
	if len(out.Eligible) == 0 {
		return FuturesV2ReleaseOutcome{}, ErrFuturesV2ReleaseOff
	}
	var unexpired bool
	if err = tx.QueryRow(ctx, `SELECT expires_at>clock_timestamp() FROM public.futures_v2_release_manifest WHERE id=$1`, p.ManifestID).Scan(&unexpired); err != nil {
		return FuturesV2ReleaseOutcome{}, err
	}
	if !unexpired {
		return FuturesV2ReleaseOutcome{}, ErrFuturesV2ReleaseOff
	}
	if _, err = tx.Exec(ctx, `INSERT INTO public.futures_v2_release_audit(manifest_id,revision,actor,action,reason) VALUES($1,1,$2,'ACTIVATE',$3)`, p.ManifestID, p.Operator, p.ApprovalRef); err != nil {
		return FuturesV2ReleaseOutcome{}, err
	}
	if err = tx.Commit(ctx); err != nil {
		return FuturesV2ReleaseOutcome{}, err
	}
	return out, nil
}

// RequireFuturesV2ReleaseAdmission checks fresh snapshots, not cached
// configuration. Call in the SAME transaction as any new V2 reservation.
// Never call this to deny legacy reducing, V2 cancel, or settlement while
// draining. The tagged historical lab store does not opt into this by default.
func RequireFuturesV2ReleaseAdmission(ctx context.Context, tx pgx.Tx, user, symbol, policy string) error {
	if err := lockFuturesRelease(ctx, tx); err != nil {
		return err
	}
	var generation int64
	err := tx.QueryRow(ctx, `SELECT m.legacy_generation FROM public.futures_v2_release_manifest m
	 JOIN public.futures_v2_release_members a ON a.manifest_id=m.id
	 WHERE m.state='ACTIVE' AND m.expires_at>clock_timestamp() AND m.mode='ISOLATED_LIMIT' AND a.eligibility='ELIGIBLE'
	 AND a.user_id=$1 AND m.symbol=$2 AND m.policy_id=$3`, user, symbol, policy).Scan(&generation)
	if err != nil {
		return fmt.Errorf("%w: manifest not active or unverifiable", ErrFuturesV2ReleaseOff)
	}
	if err = freezeLegacyEvidence(ctx, tx, generation); err != nil {
		return err
	}
	reason, err := legacyReleaseBlock(ctx, tx, user)
	if err != nil {
		return err
	}
	if reason != "" {
		return ErrFuturesV2ReleaseOff
	}
	ok, err := noUnattributedCash(ctx, tx, user)
	if err != nil {
		return err
	}
	if !ok {
		return ErrFuturesV2ReleaseOff
	}
	return nil
}

// AdvanceFuturesV2ReleaseRehearsal starts a drain (nil proof allowed) or
// deactivates a previously draining manifest. Deactivation leaves receipts,
// executed orders, audit and immutable proof history untouched.
func AdvanceFuturesV2ReleaseRehearsal(ctx context.Context, pool *pgxpool.Pool, manifest string, expected int64, operator, reason string, finish bool, proof FuturesV2DrainProof) error {
	if !releaseID(manifest) || !releaseID(operator) || expected < 1 || expected >= 9223372036854775807 || strings.TrimSpace(reason) == "" || len(reason) > 400 {
		return ErrFuturesV2ReleaseOff
	}
	if err := ValidateFuturesV2LabPool(ctx, pool); err != nil {
		return err
	}
	tx, err := pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx)
	if err = lockFuturesRelease(ctx, tx); err != nil {
		return err
	}
	before, after, action := "ACTIVE", "DRAINING", "DRAIN"
	if finish {
		before, after, action = "DRAINING", "OFF", "DEACTIVATE"
		if proof == nil {
			return ErrFuturesV2DrainIncomplete
		}
		var busy bool
		err = tx.QueryRow(ctx, `WITH owners AS (SELECT user_id FROM public.futures_v2_release_members WHERE manifest_id=$1 AND eligibility='ELIGIBLE')
		SELECT EXISTS(SELECT 1 FROM public.futures_v2_orders WHERE user_id IN(SELECT user_id FROM owners) AND (state='OPEN' OR qty_raw>0 OR risk_raw>0 OR fee_raw>0 OR opening_raw>0))
		  OR EXISTS(SELECT 1 FROM public.futures_v2_lots WHERE user_id IN(SELECT user_id FROM owners) AND (qty_raw>0 OR risk_raw>0 OR fee_raw>0 OR entry_notional_raw>0))
		  OR EXISTS(SELECT 1 FROM public.futures_v2_funding WHERE user_id IN(SELECT user_id FROM owners) AND remaining_raw>0)
          OR EXISTS(SELECT 1 FROM public.futures_v2_window_funds WHERE user_id IN(SELECT user_id FROM owners) AND remaining_raw>0)
          OR EXISTS(SELECT 1 FROM public.futures_v2_ordinary_clearing WHERE user_id IN(SELECT user_id FROM owners) AND (remaining_raw>0 OR surplus_raw>0))
		  OR EXISTS(SELECT 1 FROM public.futures_v2_incidents WHERE state='PENDING' AND
		       (debtor_user_id IN(SELECT user_id FROM owners) OR beneficiary_user_id IN(SELECT user_id FROM owners)))
          OR EXISTS(SELECT 1 FROM public.futures_v2_evidence e
            JOIN public.futures_v2_release_manifest m ON m.id=$1 AND (COALESCE(e.payload->>'symbol','') IN (m.symbol,''))
            WHERE e.kind='matching' AND NOT EXISTS(SELECT 1 FROM public.futures_v2_executions x WHERE x.proof_id='execution:'||e.evidence_id AND x.symbol=m.symbol))
          OR EXISTS(SELECT 1 FROM public.futures_v2_receipts r
             JOIN public.futures_v2_release_manifest m ON m.id=$1 AND r.receipt->>'symbol'=m.symbol
             WHERE r.receipt->>'kind' IN ('reserve','cancel','execute','recover','release-unused')
              AND NOT EXISTS(SELECT 1 FROM public.futures_v2_book_events b WHERE b.effect_id=r.effect_id AND b.symbol=m.symbol))
          OR EXISTS(SELECT 1 FROM public.futures_v2_book_events b
             JOIN public.futures_v2_release_manifest m ON m.id=$1 AND b.symbol=m.symbol
             JOIN public.futures_v2_receipts r ON r.effect_id=b.effect_id
             WHERE COALESCE(r.receipt->>'symbol','')<>b.symbol)`, manifest).Scan(&busy)
		if err != nil {
			return err
		}
		if busy {
			return ErrFuturesV2DrainIncomplete
		}
		if err = proof(ctx, tx, manifest); err != nil {
			return fmt.Errorf("%w: matcher not reconciled", ErrFuturesV2DrainIncomplete)
		}
	}
	tag, err := tx.Exec(ctx, `UPDATE public.futures_v2_release_manifest SET state=$4,revision=revision+1 WHERE id=$1 AND revision=$2 AND state=$3`, manifest, expected, before, after)
	if err != nil {
		return err
	}
	if tag.RowsAffected() != 1 {
		return ErrFuturesV2ReleaseOff
	}
	if _, err = tx.Exec(ctx, `INSERT INTO public.futures_v2_release_audit(manifest_id,revision,actor,action,reason) VALUES($1,$2,$3,$4,$5)`, manifest, expected+1, operator, action, reason); err != nil {
		return err
	}
	return tx.Commit(ctx)
}
