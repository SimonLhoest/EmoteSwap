#!/bin/bash
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp ../SharedUI/assets/slots.json "$tmp/Slots.json"
sed '/^@main struct Test/,$d' Tests/Run.swift > "$tmp/Fixture.swift"
swiftc -D EMOTESWAP_TEST -module-cache-path "${CLANG_MODULE_CACHE_PATH:-${TMPDIR:-/tmp}/EmoteSwapModules}" Sources/{PNG,Storage,Cache,Sizes,Library,SharedLibrary,Publishing,Suggestions,Subscription,GitHub}.swift "$tmp/Fixture.swift" Tests/GitHubLifecycle.swift Tests/GitHubChecks.swift -o "$tmp/run"
"$tmp/run" "$PWD/../Library"
