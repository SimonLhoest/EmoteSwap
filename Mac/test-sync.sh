#!/bin/bash
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
app="$work/EmoteSwapSyncTest.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/* "$app/Contents/Resources/"
cp ../SharedUI/assets/slots.json "$app/Contents/Resources/Slots.json"
sed -e 's@local.emoteswap.mac@local.emoteswap.scheduled-test@' -e 's@<string>EmoteSwap</string>@<string>EmoteSwapSyncTest</string>@' Info.plist > "$app/Contents/Info.plist"
sed '/^@main struct EmoteSwap/,$d' Sources/App.swift > "$work/Views.swift"
sed '/^@main struct Test/,$d' Tests/Run.swift > "$work/Fixture.swift"
swiftc -D EMOTESWAP_TEST -module-cache-path "${CLANG_MODULE_CACHE_PATH:-${TMPDIR:-/tmp}/EmoteSwapModules}" \
    Sources/{PNG,Storage,Cache,Sizes,Library,SharedLibrary,Publishing,Suggestions,Subscription,GitHub,AppRelease,Model,SyncModel,ApprovalModel,LibraryViews,ReviewViews,Shortcut}.swift \
    "$work/Views.swift" "$work/Fixture.swift" Tests/ScheduledSync.swift -o "$app/Contents/MacOS/EmoteSwapSyncTest"
codesign --force --sign - "$app"
"$app/Contents/MacOS/EmoteSwapSyncTest"
