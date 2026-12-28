#!/bin/bash
# Mette fra i segreti di GitHub il certificato che firma l'app per Mac. Lo
# lancia il proprietario del progetto, sul suo computer (Linux o Mac):
#
#   tool/packaging/macos/setup_signing_key.sh
#
# La prima volta crea la chiave e la richiesta da portare ad Apple. Il
# certificato «Developer ID Application» lo può creare solo il titolare
# dell'account, dal sito: https://developer.apple.com/account/resources/certificates/add
# Salvato accanto alla chiave, si rilancia lo script.
#
# La chiave resta in ~/.brainiac-keys/ (fuori dal repository) e va conservata
# anche altrove. Su GitHub sta nell'ambiente «mac-signing», che solo il ramo
# main può usare. Rilanciato, non crea una chiave nuova: rimanda quella che c'è.
set -euo pipefail

repo="${BRAINIAC_RELEASE_REPO:-cm999club/BrainiacPlus}"
dir="$HOME/.brainiac-keys"
key="$dir/mac-developer-id.key"
csr="$dir/mac-developer-id.csr"
cer="$dir/mac-developer-id.cer"
p12="$dir/mac-developer-id.p12"
pass="$dir/mac-developer-id.password"

for tool in openssl gh base64 curl; do
  command -v "$tool" >/dev/null || { echo "Manca $tool: installalo e riprova." >&2; exit 1; }
done

umask 077
mkdir -p "$dir"
if [ ! -e "$key" ]; then
  openssl genrsa -out "$key" 2048 2>/dev/null
  openssl req -new -key "$key" -subj "/CN=BrainiacPlus" -out "$csr"
  echo "Chiave creata: $key"
fi
if [ ! -s "$cer" ]; then
  echo "Ora serve il certificato di Apple:"
  echo "  1. apri https://developer.apple.com/account/resources/certificates/add"
  echo "  2. scegli «Developer ID Application» e carica $csr"
  echo "  3. salva il file scaricato come $cer e rilancia questo script."
  exit 0
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
openssl x509 -inform DER -in "$cer" -out "$work/cert.pem"
openssl x509 -in "$work/cert.pem" -noout -subject | grep -q "Developer ID Application" ||
  { echo "$cer non è un certificato «Developer ID Application»." >&2; exit 1; }
if [ "$(openssl x509 -in "$work/cert.pem" -noout -pubkey)" != "$(openssl pkey -in "$key" -pubout)" ]; then
  echo "$cer è di un'altra chiave, non di $key." >&2
  exit 1
fi

# Con l'anello di mezzo di Apple: il Mac che firma potrebbe non averlo.
curl -fsSL -o "$work/g2.cer" https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer
openssl x509 -inform DER -in "$work/g2.cer" -out "$work/g2.pem"
# Il nome basta: «openssl verify» inciampa nelle estensioni proprie di Apple.
if [ "$(openssl x509 -in "$work/cert.pem" -noout -issuer_hash)" != "$(openssl x509 -in "$work/g2.pem" -noout -subject_hash)" ]; then
  echo "Il certificato non viene da «Developer ID G2», quello di oggi: rifallo dal sito di Apple." >&2
  exit 1
fi

[ -s "$pass" ] || openssl rand -hex 24 > "$pass"
# Il Portachiavi legge solo la cifratura di una volta, che OpenSSL 3 chiama «legacy».
legacy=()
options="$(openssl pkcs12 -help 2>&1 || true)"
[[ "$options" != *-legacy* ]] || legacy=(-legacy)
openssl pkcs12 -export ${legacy[@]+"${legacy[@]}"} -inkey "$key" -in "$work/cert.pem" \
  -certfile "$work/g2.pem" -name "BrainiacPlus Developer ID" -passout "file:$pass" -out "$p12"

gh auth status --hostname github.com >/dev/null 2>&1 ||
  { echo "Prima entra in GitHub: gh auth login" >&2; exit 1; }
# L'ambiente, aperto al solo main.
gh api -X PUT "repos/$repo/environments/mac-signing" --input - >/dev/null <<'JSON'
{"deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}}
JSON
policies="repos/$repo/environments/mac-signing/deployment-branch-policies"
if ! gh api "$policies" --jq '.branch_policies[].name' | grep -qx main; then
  gh api -X POST "$policies" -f name=main >/dev/null
fi

# I valori passano da stdin: mai fra gli argomenti di un comando.
base64 < "$p12" | tr -d '\n' |
  gh secret set MAC_DEVELOPER_ID_P12_B64 --env mac-signing --repo "$repo"
tr -d '\n' < "$pass" |
  gh secret set MAC_DEVELOPER_ID_P12_PASSWORD --env mac-signing --repo "$repo"

echo
echo "Fatto. Il certificato vale fino al: $(openssl x509 -in "$work/cert.pem" -noout -enddate | cut -d= -f2)"
echo "Ora copia la cartella $dir in un posto sicuro (un gestore di password, un disco)."
