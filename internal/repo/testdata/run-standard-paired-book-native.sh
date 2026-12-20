#!/bin/sh
# Standard native whole-lot proof test; nothing here enables live trading.
# BITDX_STANDARD_PAIRED_TREASURY=1 funds the BTC pocket with the real disposable Treasury adapter.
set -eu
umask 077
base=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
matcher=${1:-"$base/../matching-engine"}
p=$(mktemp -d /tmp/bitdx-v2-book-probe-XXXXXXXX)
trap 'rm -rf "$p"' EXIT
trap 'exit 1' INT TERM HUP
export GOTOOLCHAIN=local GOPROXY=off GOSUMDB=off
(cd "$matcher"; go test -race -c -o "$p/matcher-book-probe" ./cmd/engine)
chmod 700 "$p/matcher-book-probe"
BITDX_STANDARD_SETTLEMENT_ENDPOINT_TEST=1 BITDX_STANDARD_PAIRED_CLOSE_PROBE="$p/matcher-book-probe" \
 BITDX_STANDARD_ORDINARY_TEST_PORT="${BITDX_STANDARD_ORDINARY_TEST_PORT:-56550}" \
 /bin/sh "$base/internal/repo/testdata/run-standard-ordinary-admin-native.sh"
