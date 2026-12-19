#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
out="$(cd "$1" && pwd)"
dest="$out/EmoteSwap Setup.app/Contents"
mkdir -p "$dest/MacOS" "$dest/Resources"
cp Mac/Info.plist "$dest/Info.plist"
plutil -replace CFBundleIdentifier -string local.emoteswap.setup "$dest/Info.plist"
plutil -replace CFBundleName -string 'EmoteSwap Setup' "$dest/Info.plist"
plutil -replace CFBundleExecutable -string Setup "$dest/Info.plist"
cp Mac/Resources/EmoteSwap.icns "$dest/Resources/"
codesign --verify --strict --all-architectures "$out/EmoteSwap.app"
ditto "$out/EmoteSwap.app" "$dest/Resources/EmoteSwap.app"
for cpu in arm64 x86_64; do
 swiftc -O -target "$cpu-apple-macosx14.0" Setup/Mac.swift -o "$out/Setup-$cpu"
done
lipo -create "$out/Setup-arm64" "$out/Setup-x86_64" -output "$dest/MacOS/Setup"
codesign --force --sign - "$out/EmoteSwap Setup.app"
codesign --verify --deep --strict --all-architectures "$out/EmoteSwap Setup.app"
# Sign and notarize the finished wrapper separately before release.
