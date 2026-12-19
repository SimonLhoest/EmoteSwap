#!/bin/bash
# Run from the Windows source tree using Go 1.27.5 and go-winres 0.3.3.
set -euo pipefail
cd "$(dirname "$0")"
out="${1:-./dist}"
mkdir -p "$out"
go mod verify
if command -v go-winres >/dev/null 2>&1; then
  go-winres make --in packaging/winres.json --arch amd64,arm64 --out rsrc
else
  "$(go env GOPATH)/bin/go-winres" make --in packaging/winres.json --arch amd64,arm64 --out rsrc
fi
go test -count=1 ./...
for arch in amd64 arm64; do
  mkdir -p "$out/$arch"
  GOOS=windows GOARCH="$arch" CGO_ENABLED=0 go vet ./...
  GOOS=windows GOARCH="$arch" CGO_ENABLED=0 go build -trimpath -buildvcs=false -ldflags="-s -w -H=windowsgui" -o "$out/$arch/EmoteSwap.exe" .
done
python3 packaging/package.py "$out"
