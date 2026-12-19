#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
driver="$PWD/integration/Bridge.swift"
tmp=$(mktemp -d)
trap 'rm -f "$tmp/peer" "$tmp/owner"; rmdir "$tmp"' EXIT
go test -c -o "$tmp/peer" .
cd "${EMOTESWAP_MAC_SOURCE:-../Mac}"
swiftc -D EMOTESWAP_TEST -module-cache-path "${CLANG_MODULE_CACHE_PATH:-${TMPDIR:-/tmp}/EmoteSwapModules}" -O Sources/{PNG,Storage,Cache,Sizes,Library,SharedLibrary,Publishing,Suggestions,Subscription,GitHub}.swift "$driver" -o "$tmp/owner"
"$tmp/owner" "$tmp/peer"
