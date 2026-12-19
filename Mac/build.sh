#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="${1:-EmoteSwap.app}"
temporary=$(mktemp -d)
trap 'rm -f "$temporary/arm64" "$temporary/x86_64"; rmdir "$temporary"' EXIT
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp ../SharedUI/assets/{app.html,app.js,brand.png} "$app/Contents/Resources/"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)
sed -E -i '' "s/ · [0-9.]+<br>Local changes/ · $version<br>Local changes/" "$app/Contents/Resources/app.html"
cp Resources/* "$app/Contents/Resources/"
cp ../SharedUI/assets/slots.json "$app/Contents/Resources/Slots.json"
for cpu in arm64 x86_64; do
    swiftc -O -whole-module-optimization -module-cache-path "${CLANG_MODULE_CACHE_PATH:-${TMPDIR:-/tmp}/EmoteSwapModules}" -target "$cpu-apple-macosx14.0" Sources/*.swift -o "$temporary/$cpu"
done
xcrun lipo -create "$temporary/arm64" "$temporary/x86_64" -output "$app/Contents/MacOS/EmoteSwap"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
