# BI2X held opening inspection (unmounted; no financial effects)

Matcher ABI `1cff40da97f6ab8d275e2d9c1215505ddb5f3674`: one exact scoped
review of a noncrossing Isolated Limit GTC order up to 50×. The proposed
wallet migration creates one immutable review table and one separately scoped
serializable read-only function. It creates no roles/grants, and does not
bootstrap or start a service. The dedicated inspector must be granted only
this one READ contract separately; it cannot use the held writer or stock
roles. Matching process and wallet startup remain unchanged.

An independently authorized producer must stage a new exact immutable review
connected to one current exact owned approval. Store the signed native mark,
signed intent, complete candidate and signed checkpoint sequence; no admission
backfill or fallback for old rows. The live independently pinned mark and
intent public keys must differ from each other and from the recovery signer.
The inspector checks the current native lease, BI2X-only custody and current
signed canonical snapshot in a single read-only transaction and does not expose
the snapshot bytes to the caller. The exact native mark must be fresh for
at most four seconds and describe the original BI2X/BI2XUSD captured value.
The matcher independently checks that signature against its real protected source.

The envelope merely reports `ready` for the inspected read, not placement,
reserved cash, liquidity or an admission capability. The current implementation
refuses equal/crossed quotes, unresolved/unsealed state, foreign scope, expired
marks, and already existing admissions. The confirmation path returns a conflict;
no atomic candidate-bound reserve plus immutable original RESTING seal yet exists.
Never turn a timeout into evidence of absence or derive the original
proof from mutable market data. Before any future financial operation the
wallet needs a serializable boundary that reasserts the exact current head,
authority, no crossing and no unresolved state and atomically seals the exact
resting placement with immutable mark/candidate proof. No such active operation
is authorized by this migration.
