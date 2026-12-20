//go:build bitdx_isolated_lab

package repo

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
)

const f2WriterPublicationDDL = `
CREATE TABLE IF NOT EXISTS public.futures_v2_writer_publication_ready (
 effect_id text PRIMARY KEY REFERENCES public.futures_v2_writer_fenced_effects(effect_id),
 symbol text NOT NULL,
 evidence_id text UNIQUE NOT NULL REFERENCES public.futures_v2_evidence(evidence_id),
 command_hash bytea NOT NULL CHECK(octet_length(command_hash)=32),
 committed_epoch bigint NOT NULL,
 FOREIGN KEY(symbol,committed_epoch) REFERENCES public.futures_v2_writer_lease_epochs(symbol,epoch),
 UNIQUE(effect_id,symbol)
);
CREATE TABLE IF NOT EXISTS public.futures_v2_writer_publication_published (
 effect_id text PRIMARY KEY,
 symbol text NOT NULL,
 published_epoch bigint NOT NULL,
 published_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 FOREIGN KEY(effect_id,symbol) REFERENCES public.futures_v2_writer_publication_ready(effect_id,symbol),
 FOREIGN KEY(symbol,published_epoch) REFERENCES public.futures_v2_writer_lease_epochs(symbol,epoch)
);
DO $body$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['futures_v2_writer_publication_ready','futures_v2_writer_publication_published'] LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid=to_regclass('public.'||t) AND tgname='f2_writer_publication_immutable') THEN
   EXECUTE format('CREATE TRIGGER f2_writer_publication_immutable BEFORE UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.futures_v2_prevent_rewrite()',t);
  END IF;
 END LOOP;
END $body$;
`

func f2AppendWriterPublication(ctx context.Context, tx pgx.Tx, c w.Command, epoch int64, hash [32]byte) error {
	if epoch == 0 || c.Kind != "execute" {
		return nil
	}
	// The same transaction has written the original receipt, execution,
	// wallet state, journal event and fencing epoch. No proof-only
	// proposal or failed fill can make a publishable object.
	tag, e := tx.Exec(ctx, `INSERT INTO futures_v2_writer_publication_ready(effect_id,symbol,evidence_id,command_hash,committed_epoch)
	 SELECT $1,$2,$3,$4,$5 FROM public.futures_v2_book_events b
	 JOIN public.futures_v2_executions x ON x.effect_id=b.effect_id
	 WHERE b.effect_id=$1 AND b.symbol=$2 AND b.command->>'kind'='execute' AND b.command->>'evidenceId'=$3
	   AND x.proof_id=$6 AND x.symbol=$2`, c.EffectID, c.Symbol, c.EvidenceID, hash[:], epoch, f2ProofLabel("execution", c.EvidenceID))
	if e != nil {
		return e
	}
	if tag.RowsAffected() != 1 {
		return w.ErrConflict
	}
	return nil
}

// ConsumeWriterPublication makes the durable, once-per-effect lab
// publication boundary. It does not transmit a socket event, and a result
// must not be reused as an off-database right to publish after handoff.
func (s *FuturesV2Store) ConsumeWriterPublication(ctx context.Context, q w.WriterPublicationRequest) (o w.WriterPublicationOutcome, err error) {
	if q.Validate() != nil || !f2ID.MatchString(q.EffectID) || !f2ID.MatchString(q.EvidenceID) {
		return o, w.ErrInvalid
	}
	err = s.windowTx(ctx, func(tx pgx.Tx) error {
		epoch, e := f2RequireWriterLease(ctx, tx, q.Symbol)
		if e != nil {
			return e
		}
		if epoch < 1 {
			return w.ErrConflict
		}
		var hash, fromReceipt, rawReceipt, rawCommand []byte
		var sourceEpoch int64
		e = tx.QueryRow(ctx, `SELECT p.command_hash,p.committed_epoch,r.request_hash,r.receipt,b.command
		  FROM public.futures_v2_writer_publication_ready p
		  JOIN public.futures_v2_writer_fenced_effects f ON f.effect_id=p.effect_id AND f.symbol=p.symbol AND f.epoch=p.committed_epoch
		  JOIN public.futures_v2_receipts r ON r.effect_id=p.effect_id
		  JOIN public.futures_v2_book_events b ON b.effect_id=p.effect_id AND b.symbol=p.symbol
		  JOIN public.futures_v2_executions x ON x.effect_id=p.effect_id AND x.symbol=p.symbol
		  JOIN public.futures_v2_evidence m ON m.evidence_id=p.evidence_id AND m.kind='matching' AND m.payload->>'symbol'=p.symbol
		  WHERE p.symbol=$1 AND p.effect_id=$2 AND p.evidence_id=$3 AND x.proof_id=$4`,
			q.Symbol, q.EffectID, q.EvidenceID, f2ProofLabel("execution", q.EvidenceID)).Scan(&hash, &sourceEpoch, &fromReceipt, &rawReceipt, &rawCommand)
		if e != nil {
			return e
		}
		var c w.Command
		var r w.Receipt
		if json.Unmarshal(rawCommand, &c) != nil || json.Unmarshal(rawReceipt, &r) != nil ||
			c.ValidateEnvelope() != nil || c.Kind != "execute" || c.Symbol != q.Symbol || c.EffectID != q.EffectID || c.EvidenceID != q.EvidenceID ||
			r.Kind != c.Kind || r.Status != "applied" || r.Replayed || r.Version < 1 || r.EffectID != c.EffectID || r.EvidenceID != c.EvidenceID ||
			r.Symbol != c.Symbol || r.IncidentID != c.IncidentID || r.WindowID != c.WindowID || sourceEpoch < 1 || sourceEpoch > epoch {
			return w.ErrConflict
		}
		canonical, e := json.Marshal(c)
		if e != nil {
			return w.ErrConflict
		}
		digest := sha256.Sum256(canonical)
		if !bytes.Equal(hash, digest[:]) || !bytes.Equal(fromReceipt, digest[:]) {
			return w.ErrConflict
		}
		o = w.WriterPublicationOutcome{Symbol: q.Symbol, EffectID: q.EffectID, EvidenceID: q.EvidenceID, CommandHash: hex.EncodeToString(hash), CommittedEpoch: sourceEpoch}
		e = tx.QueryRow(ctx, `SELECT published_epoch FROM public.futures_v2_writer_publication_published WHERE symbol=$1 AND effect_id=$2`, q.Symbol, q.EffectID).Scan(&o.PublishedEpoch)
		if e == nil {
			if o.PublishedEpoch < sourceEpoch || o.PublishedEpoch > epoch {
				return w.ErrConflict
			}
			o.Replayed = true
		} else {
			if !errors.Is(e, pgx.ErrNoRows) {
				return e
			}
			if _, e = tx.Exec(ctx, `INSERT INTO public.futures_v2_writer_publication_published(effect_id,symbol,published_epoch) VALUES($1,$2,$3)`,
				q.EffectID, q.Symbol, epoch); e != nil {
				return e
			}
			o.PublishedEpoch = epoch
		}
		return f2CheckWriterBeforeCommit(ctx, tx, q.Symbol, epoch)
	})
	if err != nil {
		return w.WriterPublicationOutcome{}, err
	}
	return o, nil
}
