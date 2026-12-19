#!/bin/bash
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -f "$tmp/run" "$tmp/Slots.json"; rmdir "$tmp"' EXIT
cp ../SharedUI/assets/slots.json "$tmp/Slots.json"
swiftc -D EMOTESWAP_TEST -module-cache-path "${CLANG_MODULE_CACHE_PATH:-${TMPDIR:-/tmp}/EmoteSwapModules}" -O Sources/PNG.swift Sources/Storage.swift Sources/Cache.swift Sources/Sizes.swift Sources/Library.swift Sources/SharedLibrary.swift Sources/Publishing.swift Sources/Suggestions.swift Sources/Subscription.swift Sources/GitHub.swift Tests/Run.swift Tests/Sharing.swift Tests/Approvals.swift Tests/Quality.swift -o "$tmp/run"
"$tmp/run"
