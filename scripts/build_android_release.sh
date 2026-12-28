#!/usr/bin/env bash
# Builds the Android App Bundle for Google Play and refuses to hand over a
# bundle signed with the debug key (Play rejects it, and it would mean the
# upload key was not picked up).
#
# Needs android/key.properties (never committed, see android/.gitignore) and
# the signing block in android/app/build.gradle.kts described in
# docs/superpowers/plans/2026-11-30-store-testing.md.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

props="android/key.properties"
if [[ ! -f "$props" ]]; then
  echo "error: $props manca: crea la chiave di caricamento (vedi docs/superpowers/plans/2026-11-30-store-testing.md)." >&2
  exit 1
fi
store_file="$(sed -n 's/^storeFile=//p' "$props")"
if [[ -z "$store_file" || ! -f "$store_file" ]]; then
  echo "error: storeFile in $props non punta a un file esistente." >&2
  exit 1
fi
if ! grep -q 'key.properties' android/app/build.gradle.kts; then
  echo "error: android/app/build.gradle.kts non legge ancora key.properties: la release sarebbe firmata col debug." >&2
  exit 1
fi

# Il permesso d'installare è solo dell'APK dei tester: Play vieta alle app di
# aggiornarsi da sé (tool/packaging/android/build_tester_apk.sh).
if [[ -e android/app/src/release/AndroidManifest.xml ]]; then
  echo "error: android/app/src/release/AndroidManifest.xml è del pacchetto dei tester: toglilo, Play rifiuterebbe questa build." >&2
  exit 1
fi

version="$(sed -n 's/^version: //p' pubspec.yaml)"
echo "Costruisco BrainiacPlus $version (versionCode = numero dopo il +)…"
flutter build appbundle --release

aab="build/app/outputs/bundle/release/app-release.aab"
if [[ ! -f "$aab" ]]; then
  echo "error: $aab non trovato dopo la build." >&2
  exit 1
fi

# The debug certificate's subject is always "CN=Android Debug".
if keytool -printcert -jarfile "$aab" | grep -q 'CN=Android Debug'; then
  echo "error: $aab è firmato con la chiave di debug: Play lo rifiuterebbe." >&2
  exit 1
fi

echo "Pronto: $aab"
echo "Caricalo in Play Console → Test → Test interno → Crea nuova release."
