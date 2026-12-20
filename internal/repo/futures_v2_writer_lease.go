//go:build bitdx_isolated_lab

package repo

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"

	w "github.com/dex/dex-backend/internal/futuresv2wire"
	"github.com/jackc/pgx/v5"
)

const f2WriterLeaseDDL = `
CREATE TABLE IF NOT EXISTS public.futures_v2_writer_lease_scopes(
 symbol text PRIMARY KEY CHECK(symbol <> '')
);
CREATE TABLE IF NOT EXISTS public.futures_v2_writer_lease_epochs(
 symbol text NOT NULL REFERENCES public.futures_v2_writer_lease_scopes(symbol),
 epoch bigint NOT NULL CHECK(epoch>0),
 owner text NOT NULL CHECK(owner<>''),
 granted_at timestamptz NOT NULL,
 PRIMARY KEY(symbol,epoch)
);
CREATE TABLE IF NOT EXISTS public.futures_v2_writer_leases(
 symbol text PRIMARY KEY REFERENCES public.futures_v2_writer_lease_scopes(symbol),
 epoch bigint NOT NULL,
 owner text NOT NULL CHECK(owner<>''),
 token_hash bytea NOT NULL CHECK(octet_length(token_hash)=32),
 expires_at timestamptz NOT NULL,
 FOREIGN KEY(symbol,epoch) REFERENCES public.futures_v2_writer_lease_epochs(symbol,epoch) DEFERRABLE INITIALLY DEFERRED
);
CREATE TABLE IF NOT EXISTS public.futures_v2_writer_fenced_effects(
 effect_id text PRIMARY KEY REFERENCES public.futures_v2_receipts(effect_id),
 symbol text NOT NULL,
 epoch bigint NOT NULL,
 FOREIGN KEY(symbol,epoch) REFERENCES public.futures_v2_writer_lease_epochs(symbol,epoch)
);
DO $body$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['futures_v2_writer_lease_scopes','futures_v2_writer_lease_epochs','futures_v2_writer_fenced_effects'] LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid=to_regclass('public.'||t) AND tgname='f2_writer_immutable') THEN
   EXECUTE format('CREATE TRIGGER f2_writer_immutable BEFORE UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.futures_v2_prevent_rewrite()',t);
  END IF;
 END LOOP;
END $body$;
`

// EnableWriterLease is explicit, one-way harness provisioning for one exact
// Futures contract. There is no regular startup or public/remote admin call.
func (s *FuturesV2Store) EnableWriterLease(ctx context.Context, symbol string) error {
	if (w.WriterLeaseRequest{Action: "acquire", Symbol: symbol, Owner: "lab", TTLMillis: w.MinWriterLeaseMillis}).Validate() != nil {
		return w.ErrInvalid
	}
	return s.windowTx(ctx, func(tx pgx.Tx) error {
		_, e := tx.Exec(ctx, "INSERT INTO futures_v2_writer_lease_scopes(symbol) VALUES($1) ON CONFLICT DO NOTHING", symbol)
		return e
	})
}

func (s *FuturesV2Store) UpdateWriterLease(ctx context.Context, q w.WriterLeaseRequest) (g w.WriterLeaseGrant, err error) {
	if e := q.Validate(); e != nil {
		return g, e
	}
	g.Symbol, g.Owner = q.Symbol, q.Owner
	var token string
	if q.Action == "acquire" {
		buf := make([]byte, 32)
		if _, e := rand.Read(buf); e != nil {
			return w.WriterLeaseGrant{}, w.ErrUnavailable
		}
		token = hex.EncodeToString(buf)
	} else {
		token = q.LeaseToken
	}
	hash := sha256.Sum256([]byte(token))
	err = s.windowTx(ctx, func(tx pgx.Tx) error {
		if q.Action == "acquire" {
			e := tx.QueryRow(ctx, `INSERT INTO futures_v2_writer_leases(symbol,epoch,owner,token_hash,expires_at)
			 SELECT symbol,1,$2,$3,clock_timestamp()+($4::bigint*interval '1 millisecond')
			 FROM futures_v2_writer_lease_scopes WHERE symbol=$1
			 ON CONFLICT(symbol) DO UPDATE SET epoch=futures_v2_writer_leases.epoch+1,
			  owner=EXCLUDED.owner,token_hash=EXCLUDED.token_hash,expires_at=clock_timestamp()+($4::bigint*interval '1 millisecond')
			 WHERE futures_v2_writer_leases.expires_at<=clock_timestamp()
			   AND futures_v2_writer_leases.epoch<9223372036854775807
			 RETURNING epoch,expires_at`, q.Symbol, q.Owner, hash[:], q.TTLMillis).Scan(&g.Epoch, &g.ExpiresAt)
			if e != nil {
				return e
			}
			_, e = tx.Exec(ctx, `INSERT INTO futures_v2_writer_lease_epochs(symbol,epoch,owner,granted_at) VALUES($1,$2,$3,clock_timestamp())`,
				q.Symbol, g.Epoch, q.Owner)
			return e
		}
		return tx.QueryRow(ctx, `UPDATE futures_v2_writer_leases
		 SET expires_at=clock_timestamp()+($5::bigint*interval '1 millisecond')
		 WHERE symbol=$1 AND owner=$2 AND token_hash=$3 AND epoch=$4 AND expires_at>clock_timestamp()
		  AND expires_at<clock_timestamp()+($5::bigint*interval '1 millisecond')
		 RETURNING epoch,expires_at`, q.Symbol, q.Owner, hash[:], q.Epoch, q.TTLMillis).Scan(&g.Epoch, &g.ExpiresAt)
	})
	if err != nil {
		return w.WriterLeaseGrant{}, err
	}
	g.LeaseToken, g.ExpiresAt = token, g.ExpiresAt.UTC()
	return
}

// f2RequireWriterLease uses PostgreSQL's clock while holding the same wallet
// mutation serialization lock as the settlement and lease acquire/renew.
// A forged/obsolete proof cannot even read an old protected receipt.
func f2RequireWriterLease(ctx context.Context, tx pgx.Tx, symbol string) (int64, error) {
	p, has := w.WriterLeaseProofFrom(ctx)
	if has && !p.Valid() {
		return 0, w.ErrInvalid
	}
	h := sha256.Sum256([]byte(p.LeaseToken))
	var opted, current bool
	e := tx.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM futures_v2_writer_lease_scopes WHERE symbol=$1),
	 EXISTS(SELECT 1 FROM futures_v2_writer_leases
	  WHERE symbol=$1 AND owner=$2 AND token_hash=$3 AND epoch=$4 AND expires_at>clock_timestamp())`,
		symbol, p.Owner, h[:], p.Epoch).Scan(&opted, &current)
	if e != nil {
		return 0, e
	}
	if opted && (!has || !current) || !opted && has {
		return 0, w.ErrConflict
	}
	if !opted {
		return 0, nil
	}
	return p.Epoch, nil
}

func f2CheckWriterBeforeCommit(ctx context.Context, tx pgx.Tx, symbol string, epoch int64) error {
	if epoch == 0 {
		return nil
	}
	got, e := f2RequireWriterLease(ctx, tx, symbol)
	if e != nil {
		return e
	}
	if got != epoch {
		return w.ErrConflict
	}
	return nil
}

func f2AppendWriterEpoch(ctx context.Context, tx pgx.Tx, c w.Command, epoch int64) error {
	if epoch == 0 {
		return nil
	}
	_, e := tx.Exec(ctx, `INSERT INTO futures_v2_writer_fenced_effects(effect_id,symbol,epoch) VALUES($1,$2,$3)`,
		c.EffectID, c.Symbol, epoch)
	return e
}
