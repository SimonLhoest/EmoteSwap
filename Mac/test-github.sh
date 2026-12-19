#!/bin/bash
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp ../SharedUI/assets/slots.json "$tmp/Slots.json"
swiftc -D EMOTESWAP_TEST -module-cache-path "${CLANG_MODULE_CACHE_PATH:-${TMPDIR:-/tmp}/EmoteSwapModules}" Sources/{PNG,Storage,Cache,Sizes,Library,SharedLibrary,Publishing,Suggestions,Subscription,GitHub}.swift Tests/GitHubChecks.swift -o "$tmp/run"
"$tmp/run" "$PWD/../Library"
