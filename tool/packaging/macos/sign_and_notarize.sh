#!/bin/bash
# Firma BrainiacPlus.app col certificato «Developer ID», la fa controllare da
# Apple (notarizzazione) e ne fa lo zip da scaricare, che si apre con un
# doppio clic. Gira solo su un Mac: lo lancia il workflow beta-release.
#
#   tool/packaging/macos/sign_and_notarize.sh <BrainiacPlus.app> <uscita.zip>
#
# Certificato e chiave arrivano dall'ambiente (setup_signing_key.sh) e
# vivono in un portachiavi a parte, tolto alla fine anche se qualcosa va male.
set -euo pipefail

app="${1:?quale app?}"
out="${2:?dove scrivere lo zip?}"
: "${MAC_DEVELOPER_ID_P12_B64:?}" "${MAC_DEVELOPER_ID_P12_PASSWORD:?}"
: "${ASC_KEY_P8:?}" "${ASC_KEY_ID:?}" "${ASC_ISSUER_ID:?}"
here="$(cd "$(dirname "$0")/../../.." && pwd)"

umask 077
work="$(mktemp -d)"
keychain="$work/signing.keychain-db"
before="$(security list-keychains -d user | sed 's/^[[:space:]]*"//; s/"$//')"
clean() {
  # shellcheck disable=SC2086 # i portachiavi del Mac non hanno spazi nel nome
  security list-keychains -d user -s $before || true
  security delete-keychain "$keychain" 2>/dev/null || true
  rm -rf "$work"
}
trap clean EXIT

lock="$(openssl rand -hex 24)"
security create-keychain -p "$lock" "$keychain"
security set-keychain-settings -lut 7200 "$keychain"
security unlock-keychain -p "$lock" "$keychain"
base64 -D <<<"$MAC_DEVELOPER_ID_P12_B64" > "$work/id.p12"
security import "$work/id.p12" -k "$keychain" -f pkcs12 \
  -P "$MAC_DEVELOPER_ID_P12_PASSWORD" -T /usr/bin/codesign >/dev/null
rm -f "$work/id.p12"
security set-key-partition-list -S apple-tool:,apple: -s -k "$lock" "$keychain" >/dev/null
# shellcheck disable=SC2086
security list-keychains -d user -s "$keychain" $before

who="$(security find-identity -v -p codesigning "$keychain" |
  awk '/Developer ID Application/ {print $2; exit}')"
[ -n "$who" ] || { echo "Nel portachiavi non c'è un «Developer ID Application» valido." >&2; exit 1; }

# Dall'interno verso l'esterno: ogni firma copre quello che contiene.
sign() {
  codesign --force --timestamp --options runtime --keychain "$keychain" --sign "$who" "$@"
}
while IFS= read -r -d '' part; do
  sign "$part"
done < <(find "$app/Contents/Frameworks" -maxdepth 1 \( -name '*.framework' -o -name '*.dylib' \) -print0)
# Apple vuole nella firma un XML senza commenti e senza permessi spenti.
plutil -convert xml1 -o "$work/app.entitlements" "$here/macos/Runner/Release.entitlements"
sandbox=':com.apple.security.app-sandbox'
if [ "$(/usr/libexec/PlistBuddy -c "Print $sandbox" "$work/app.entitlements" 2>/dev/null)" = false ]; then
  /usr/libexec/PlistBuddy -c "Delete $sandbox" "$work/app.entitlements"
fi
sign --entitlements "$work/app.entitlements" "$app"
codesign --verify --deep --strict --verbose=2 "$app"

printf '%s\n' "$ASC_KEY_P8" > "$work/key.p8"
ask=(--key "$work/key.p8" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
ditto -c -k --keepParent "$app" "$work/app.zip"
xcrun notarytool submit "$work/app.zip" "${ask[@]}" \
  --wait --timeout 45m --output-format json > "$work/answer.json" || true
field() { plutil -extract "$1" raw -o - "$work/answer.json" 2>/dev/null || true; }
echo "Apple: $(field status)"
if [ "$(field status)" != Accepted ]; then
  cat "$work/answer.json" >&2
  id="$(field id)"
  [ -z "$id" ] || xcrun notarytool log "$id" "${ask[@]}" >&2 || true
  exit 1
fi

# Il sì di Apple viaggia dentro l'app: si apre anche senza rete.
xcrun stapler staple "$app"
spctl --assess --type execute --verbose=2 "$app"
ditto -c -k --keepParent "$app" "$out"
echo "Pronto: $out"
