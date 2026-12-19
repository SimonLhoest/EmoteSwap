#!/bin/bash
# Check signed installer staging using the same validators as the desktop apps.
set -euo pipefail
release="$(cd "$1" && pwd)"
cd "$(dirname "$0")/.."
test -f "$release/Installers/latest.json"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -D EMOTESWAP_TEST -module-cache-path "$work/modules" \
  Mac/Sources/{PNG,Storage,Cache,Sizes,Library,SharedLibrary,Publishing,Suggestions,Subscription,GitHub,AppRelease}.swift \
  Mac/Tests/ReleaseCheck.swift -o "$work/check"
"$work/check" "$release"
(cd Windows && ES_SIGNED_TEST="$release" go test -count=1 -timeout 6m -run '^Test(RealRelease|Update|PublishedGitHubRelease)$' -v)
