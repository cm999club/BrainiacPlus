#!/bin/bash
# Crea la chiave che firma l'APK dei tester e la mette fra i segreti di GitHub.
# Lo lancia il proprietario del progetto, una volta, sul suo computer:
#
#   tool/packaging/android/setup_tester_key.sh
#
# La chiave resta in ~/.brainiac-keys/ (fuori dal repository) e va conservata
# anche altrove: persa quella, chi ha già l'app deve disinstallarla e
# reinstallarla. È diversa da quella di Google Play apposta: se uscisse da
# GitHub, l'app sul Play Store non c'entrerebbe.
#
# Su GitHub sta nell'ambiente «android-tester», che solo il ramo main può
# usare. Rilanciato, non crea una chiave nuova: rimanda quella che c'è.
set -euo pipefail

repo="${BRAINIAC_RELEASE_REPO:-cm999club/BrainiacPlus}"
dir="$HOME/.brainiac-keys"
store="$dir/android-tester.jks"
pass="$dir/android-tester.password"
alias=brainiac-tester

for tool in keytool openssl gh base64; do
  command -v "$tool" >/dev/null || { echo "Manca $tool: installalo e riprova." >&2; exit 1; }
done
gh auth status --hostname github.com >/dev/null 2>&1 ||
  { echo "Prima entra in GitHub: gh auth login" >&2; exit 1; }

umask 077
mkdir -p "$dir"
if [ -e "$store" ] && [ ! -s "$pass" ]; then
  echo "C'è $store ma non la sua password ($pass): rimettila lì e riprova." >&2
  exit 1
fi
if [ ! -e "$store" ]; then
  openssl rand -hex 24 > "$pass"
  # Un nome neutro: il certificato si legge in ogni APK.
  keytool -genkeypair -keystore "$store" -storetype PKCS12 \
    -alias "$alias" -keyalg RSA -keysize 4096 -validity 36500 \
    -dname "CN=BrainiacPlus Tester" \
    -storepass:file "$pass" -keypass:file "$pass"
  echo "Chiave creata: $store"
else
  echo "Uso la chiave che c'è già: $store"
fi

# L'ambiente, aperto al solo main.
gh api -X PUT "repos/$repo/environments/android-tester" --input - >/dev/null <<'JSON'
{"deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}}
JSON
policies="repos/$repo/environments/android-tester/deployment-branch-policies"
if ! gh api "$policies" --jq '.branch_policies[].name' | grep -qx main; then
  gh api -X POST "$policies" -f name=main >/dev/null
fi

# I valori passano da stdin: mai fra gli argomenti di un comando.
base64 < "$store" | tr -d '\n' |
  gh secret set ANDROID_TESTER_KEYSTORE_B64 --env android-tester --repo "$repo"
tr -d '\n' < "$pass" |
  gh secret set ANDROID_TESTER_KEYSTORE_PASSWORD --env android-tester --repo "$repo"

echo
echo "Fatto. Impronta della chiave, da registrare nella Play Console:"
keytool -list -v -keystore "$store" -alias "$alias" -storepass:file "$pass" |
  sed -n 's/^[[:space:]]*SHA256: /  /p'
echo
echo "Ora copia la cartella $dir in un posto sicuro (un gestore di password, un disco)."
