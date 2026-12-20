#!/usr/bin/env bash
# Gate Go del gateway: formato, vet, test con race, vulnerabilità note.
set -euo pipefail
cd "$(dirname "$0")"
export GOTOOLCHAIN=local

unformatted="$(gofmt -l .)"
if [ -n "$unformatted" ]; then
  echo "gofmt rifiuta questi file:" >&2
  echo "$unformatted" >&2
  exit 1
fi
go vet ./...
# Il gateway deve compilare anche per Windows e macOS (porting, 2026-12-18):
# un syscall solo unix fuori da un file con tag di build si vede qui.
GOOS=windows GOARCH=amd64 go vet ./...
GOOS=darwin GOARCH=arm64 go vet ./...
go test -race ./...
go run golang.org/x/vuln/cmd/govulncheck@v1.10.0 ./...
