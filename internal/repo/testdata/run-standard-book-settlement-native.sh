#!/bin/sh
# Private cross-repo matcher/Book → mTLS → disposable PostgreSQL verification.
# Usage: sh internal/repo/testdata/run-standard-book-settlement-native.sh [matcher-checkout]
# Optional lab settings follow run-standard-ordinary-admin-native.sh.
# Does not build live services or use an existing backend/matcher configuration.
set -eu
umask 077
base=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
matcher=${1:-"$base/../matching-engine"}
book=
client=
cleanup() {
  [ -z "$book" ] || rm -rf "$book"
  [ -z "$client" ] || rm -rf "$client"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
book=$(mktemp -d /tmp/bitdx-v2-book-probe-XXXXXXXX)
client=$(mktemp -d /tmp/bitdx-v2-match-probe-XXXXXXXX)
export GOTOOLCHAIN=local GOPROXY=off GOSUMDB=off
(
  cd "$matcher"
  go test -race -c -o "$book/matcher-book-probe" ./cmd/engine
  go test -c -o "$client/matcher-wallet-probe" ./internal/futuresv2wallet
)
chmod 700 "$book/matcher-book-probe" "$client/matcher-wallet-probe"
BITDX_STANDARD_SETTLEMENT_ENDPOINT_TEST=1 \
  BITDX_STANDARD_BOOK_WALLET_PROBE="$book/matcher-book-probe" \
  BITDX_STANDARD_MATCHER_INTEROP_BIN="$client/matcher-wallet-probe" \
  /bin/sh "$base/internal/repo/testdata/run-standard-ordinary-admin-native.sh"
