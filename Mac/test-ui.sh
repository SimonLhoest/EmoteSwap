#!/bin/bash
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-${TMPDIR:-/tmp}/EmoteSwapModules}"

mkdir -p "$work"/WindowChecks.app/Contents/MacOS "$work"/WindowChecks.app/Contents/Resources
cp Resources/* ../SharedUI/assets/{app.js,app.html,brand.png} "$work"/WindowChecks.app/Contents/Resources/
cp ../SharedUI/assets/slots.json "$work"/WindowChecks.app/Contents/Resources/Slots.json
sed -e 's@local.emoteswap.mac@local.emoteswap.visualtest24@' -e 's@<string>EmoteSwap</string>@<string>WindowChecks</string>@' Info.plist > "$work"/WindowChecks.app/Contents/Info.plist
sed '/^@main struct EmoteSwap/,$d' Sources/App.swift > "$work"/PreviewBody.swift
sed '/^@main struct Test/,$d' Tests/Run.swift > "$work"/ExampleFile.swift
swiftc -D EMOTESWAP_TEST -module-cache-path "$CLANG_MODULE_CACHE_PATH" -target "$(uname -m)-apple-macosx14.0" Sources/{PNG,Storage,Cache,Sizes,Library,SharedLibrary,Publishing,Suggestions,Subscription,GitHub,AppRelease,Model,SyncModel,ApprovalModel,LibraryViews,ReviewViews,Shortcut,Desktop}.swift "$work"/PreviewBody.swift "$work"/ExampleFile.swift Tests/DesktopChecks.swift -o "$work"/WindowChecks.app/Contents/MacOS/WindowChecks

codesign --force --sign - "$work"/WindowChecks.app
cd "$work"
./WindowChecks.app/Contents/MacOS/WindowChecks
if [[ -n "${EMOTESWAP_TEST_SCREENSHOTS:-}" ]]; then
  mkdir -p "$EMOTESWAP_TEST_SCREENSHOTS"
  cp mac-*.png "$EMOTESWAP_TEST_SCREENSHOTS/"
fi
