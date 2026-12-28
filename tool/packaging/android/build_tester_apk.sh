#!/bin/bash
# Costruisce l'APK dei tester, quello che si aggiorna da GitHub:
#   build/dist/brainiac-plus-android-arm64.apk
#
# Uso: tool/packaging/android/build_tester_apk.sh <X.Y.Z-beta.N> [--allow-debug-key]
#
# Differenze dalla build per Google Play: il manifesto di android/tester/ (il
# permesso d'installare), la define BRAINIAC_ANDROID_TESTER e il versionCode
# ricavato dalla versione. La firma è quella di android/key.properties; con la
# chiave di debug si rifiuta, perché quell'APK non aggiornerebbe nessuno
# (--allow-debug-key serve solo a provare che la build funzioni).
#
# BRAINIAC_COMMIT, se c'è, entra nell'app come negli altri pacchetti.
set -euo pipefail

name="${1:?manca la versione}"
allow_debug="${2:-}"
cd "$(dirname "$0")/../../.."
code="$(tool/packaging/android/version_code.sh "$name")"

# src/release/ esiste solo durante questa build: lasciarlo lì darebbe il
# permesso anche a una build per Play.
overlay="android/app/src/release/AndroidManifest.xml"
if [ -e "$overlay" ]; then
  echo "error: $overlay esiste già: controllalo e toglilo prima." >&2
  exit 1
fi
if [ ! -f android/key.properties ] && [ "$allow_debug" != --allow-debug-key ]; then
  echo "error: manca android/key.properties, la chiave dei tester." >&2
  exit 1
fi
cleanup() {
  rm -f "$overlay"
  rmdir "$(dirname "$overlay")" 2>/dev/null || true
}
trap cleanup EXIT
mkdir -p "$(dirname "$overlay")"
cp android/tester/AndroidManifest.xml "$overlay"

flutter build apk --release --target-platform android-arm64 \
  --build-name="$name" --build-number="$code" \
  --dart-define=BRAINIAC_ANDROID_TESTER=true \
  --dart-define=BRAINIAC_COMMIT="${BRAINIAC_COMMIT:-}"

apk="build/app/outputs/flutter-apk/app-release.apk"
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
tools="$(find "$sdk/build-tools" -mindepth 1 -maxdepth 1 -type d | sort -V | tail -1)"
certs="$("$tools/apksigner" verify --print-certs "$apk")"
if grep -q 'CN=Android Debug' <<<"$certs" && [ "$allow_debug" != --allow-debug-key ]; then
  echo "error: l'APK è firmato con la chiave di debug." >&2
  exit 1
fi
badging="$("$tools/aapt2" dump badging "$apk")"
grep -q "^package: name='com.cm999club.brainiacplus' versionCode='$code' versionName='$name'" <<<"$badging" ||
  { echo "error: id o versione diversi da quelli attesi." >&2; exit 1; }
grep -q "android.permission.REQUEST_INSTALL_PACKAGES" <<<"$badging" ||
  { echo "error: manca il permesso d'installare: non si aggiornerebbe." >&2; exit 1; }

mkdir -p build/dist
cp "$apk" build/dist/brainiac-plus-android-arm64.apk
echo "$certs" | grep 'SHA-256' || true
echo "Pronto: build/dist/brainiac-plus-android-arm64.apk ($name, versionCode $code)"
