#!/bin/bash
set -euo pipefail
identity=$(python3 "$(dirname "$0")/publisher.py")
cd "$1"
kind="$2"
case "$kind" in
 App) app=EmoteSwap.app ;;
 Setup) app='EmoteSwap Setup.app'; xcrun stapler validate "$app/Contents/Resources/EmoteSwap.app" ;;
 *) exit 2 ;;
esac
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
test "$version" = 2.8.1
if [ ! -e "$kind.id" ]; then
 codesign --force --options runtime --timestamp --sign "$identity" "$app"
 codesign --verify --strict --deep --all-architectures "$app"
 ditto -c -k --keepParent "$app" "$kind-submission.zip"
 xcrun notarytool submit "$kind-submission.zip" --keychain-profile EmoteSwap --output-format json > "$kind-submit.json"
 python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["id"])' "$kind-submit.json" > "$kind.id"
fi
id=$(cat "$kind.id")
echo "Checking $kind submission $id"
xcrun notarytool wait "$id" --keychain-profile EmoteSwap --output-format json > "$kind-status.json"
cat "$kind-status.json"
python3 -c 'import sys,json;sys.exit(json.load(open(sys.argv[1]))["status"]!="Accepted")' "$kind-status.json"
xcrun stapler staple "$app"
xcrun stapler validate "$app"
codesign --verify --strict --deep --all-architectures "$app"
spctl --assess -t execute -vv "$app"
ditto -c -k --keepParent "$app" "EmoteSwap-$version-Mac-$kind.zip"
