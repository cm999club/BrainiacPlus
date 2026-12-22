#!/bin/bash
# Costruisce la release Linux dentro il Dockerfile accanto e ne fa i pacchetti.
# Flutter e Go vengono dalla macchina (montati in sola lettura):
#   FLUTTER_ROOT=~/flutter GO_ROOT=/usr/local/go tool/packaging/linux/build-in-docker.sh
# Il sorgente è una copia pulita dell'HEAD (git archive), non la cartella di
# lavoro: niente build/ né file non salvati nel pacchetto.
# BRAINIAC_BUILD_NAME=2.2.1-beta.57 costruisce una beta con quella versione.
# Uscita: build/dist/ (.deb, .tar.gz, SHA256SUMS).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../../.." && pwd)"
flutter_root="${FLUTTER_ROOT:-$(dirname "$(dirname "$(readlink -f "$(command -v flutter)")")")}"
go_root="${GO_ROOT:-$(go env GOROOT)}"
work="$repo/build/docker-release"
rm -rf "$work/src"; mkdir -p "$work/src"
git -C "$repo" archive HEAD | tar -x -C "$work/src"
docker build -t brainiac-linux-build "$here"
docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp/home \
  -e BRAINIAC_BUILD_NAME="${BRAINIAC_BUILD_NAME:-}" \
  -e BRAINIAC_COMMIT="$(git -C "$repo" rev-parse HEAD)" \
  -v "$flutter_root:/opt/flutter" -v "$go_root:/opt/go:ro" -v "$work/src:/src" \
  -w /src brainiac-linux-build bash -c '
    set -e
    mkdir -p "$HOME"
    export PATH=/opt/flutter/bin:/opt/go/bin:$PATH GOTOOLCHAIN=local
    git config --global --add safe.directory "*"
    flutter pub get
    flutter build linux --release ${BRAINIAC_BUILD_NAME:+--build-name="$BRAINIAC_BUILD_NAME"} \
      --dart-define=BRAINIAC_COMMIT="$BRAINIAC_COMMIT"'
"$here/package.sh" "$work/src/build/linux/x64/release/bundle" "$repo/build/dist"
