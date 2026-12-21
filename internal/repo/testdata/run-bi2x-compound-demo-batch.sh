#!/bin/sh
# Exactly one disposable suite invocation, three serialized, fresh PG
# inventories. No live binding or production state, on any phase or failure.
set -eu
umask 077
dir=$(CDPATH='' cd -- "$(dirname -- "$0")/../../.." && pwd -P)
cd "$dir"
[ "$(uname -s):$(uname -m)" = 'Linux:x86_64' ] && [ "$(id -u)" = 1000 ] || exit 2
case "$dir" in /tmp/bitdx-syd-4d-batch-*) ;; *) exit 2 ;; esac
[ "$(stat -c '%u:%a' "$dir")" = '1000:700' ] || exit 2
: "${BITDX_LAB_PG_BIN:?}" "${BITDX_BI2X_NATIVE_PREBUILT_DIR:?}" "${BITDX_LAB_VERIFIED_KAFKA_BIN:?}" "${BITDX_LAB_VERIFIED_JAVA_HOME:?}"
[ -x "$BITDX_LAB_PG_BIN/postgres" ] && [ -x "$BITDX_BI2X_NATIVE_PREBUILT_DIR/repo.test" ] || exit 2
export BITDX_BI2X_HELD_CANCEL_NATIVE=1 BITDX_BI2X_HELD_CLOSE_NATIVE=1 BITDX_BI2X_HELD_PARTIAL_DENIAL_NATIVE=1
export BITDX_BI2X_HELD_PARTIAL_PREVIEW_NATIVE=1 BITDX_BI2X_PARTIAL_POSTED_AUDIT_NATIVE=1 BITDX_BI2X_RESIDUAL_LINEAGE_NATIVE=1
export BITDX_BI2X_PARTIAL_CASH_PERMITS_NATIVE=1 BITDX_BI2X_NATIVE_RESIDUAL_HEADS_NATIVE=1 BITDX_BI2X_NATIVE_COMPOUND_CONTRACT_NATIVE=1
export BITDX_BI2X_NATIVE_TERMINAL_PERMITS_NATIVE=1
assert_quiet() {
 if pgrep -x 'postgres|java|redis-server' >/dev/null; then
  printf '%s\n' 'Isolated slot occupied; no next phase' >&2
  exit 70
 fi
}
assert_quiet
awk '$1=="MemAvailable:" && $2>=1048576 { ok=1 } END {exit !ok}' /proc/meminfo
printf '%s\n' SYDNEY_4D_COMBINED_ISOLATED_SUITE_ACTUAL_START
status=0
for phase in legacy one_atom_short cash_and_kafka; do
 assert_quiet
 export BITDX_BI2X_SHARED_TEST_PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
 case "$phase" in
 legacy) export BITDX_BI2X_COMPOUND_REAL_DEMO_NATIVE=0 BITDX_BI2X_COMPOUND_TEST_SHORTFALL=0 ;;
 one_atom_short) export BITDX_BI2X_COMPOUND_REAL_DEMO_NATIVE=1 BITDX_BI2X_COMPOUND_TEST_SHORTFALL=1 ;;
 cash_and_kafka) export BITDX_BI2X_COMPOUND_REAL_DEMO_NATIVE=1 BITDX_BI2X_COMPOUND_TEST_SHORTFALL=0 ;;
 esac
 r=0
 printf 'SYDNEY_4D_BATCH_PHASE_START=%s\n' "$phase"
 /bin/sh internal/repo/testdata/run-bi2x-held-shared-native.sh || r=$?
 printf 'SYDNEY_4D_BATCH_PHASE_EXIT=%s:%s\n' "$phase" "$r"
 [ "$r" -eq 0 ] || status=1
 assert_quiet
done
printf '%s\n' SYDNEY_4D_COMBINED_ISOLATED_FIXTURE_TEARDOWN
if [ "$status" -eq 0 ]; then printf '%s\n' SYDNEY_4D_COMBINED_SUITE_PASS; fi
exit "$status"
