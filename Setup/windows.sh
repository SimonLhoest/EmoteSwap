#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(cd "$1" && pwd)"
stage="$out/win-setup"
mkdir -p "$stage"
cp Windows/go.mod Windows/go.sum Setup/Windows/main.go Windows/packaging/icon.png "$stage/"
sed -e 's/EmoteSwap.Desktop/EmoteSwap.Setup/g' -e 's/EmoteSwap.exe/EmoteSwapSetup.exe/g' -e 's/EmoteSwap for Windows beta/EmoteSwap Setup/g' Windows/packaging/winres.json > "$stage/setup.json"
cd "$stage"
go-winres make --in setup.json --arch amd64,arm64 --out rsrc
for cpu in amd64 arm64; do
 label=x64
 if [ "$cpu" = arm64 ]; then label=ARM64; fi
 cp "$out/win/$cpu/EmoteSwap.exe" .
 cp "$out/win/$cpu/Third Party Notices.txt" notices.txt
 export GOARCH="$cpu" GOOS=windows CGO_ENABLED=0
 go vet ./...
 go build -trimpath -buildvcs=false -ldflags="-s -w -H=windowsgui" -o "$out/EmoteSwap-2.8.1-Windows-$label-Setup.exe" .
done
