#!/usr/bin/env bash
# Impacchetta il server MCP di BrainiacPlus come estensione di Claude
# Desktop (.mcpb).
#
# Esiste perché la strada del file non regge: su Claude Desktop 2.7032.0
# l'app riscrive claude_desktop_config.json all'avvio e scarta
# mcpServers. I server che le funzionano arrivano dalle Estensioni.
#
# Il pacchetto porta DUE binari, DENTRO, non referenziati dal repo: così
# l'estensione funziona anche se il repository si sposta.
#   brainiac-gateway  il ponte che Claude Desktop lancia: va al gateway
#                     dell'app se è su, altrimenti esegue
#   brainiac-mcp      il server stdio Dart, la riserva (i file, come prima)
# Il prezzo è che è una fotografia — quando uno dei due cambia, si rilancia
# questo script e si reinstalla il .mcpb.
#
# Accanto al pacchetto scrive build/brainiacplus.mcpb.json con la versione del
# manifest ({"version": "1.4.1"}): la pagina Connessioni dà il pacchetto per
# pronto solo se dice 1.4.1 o più. Se la costruzione fallisce, il sidecar di
# prima viene tolto, così un .mcpb vecchio non passa per buono.
#
#   tool/mcpb/build.sh        →  build/brainiacplus.mcpb (+ .mcpb.json)
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
stage="$root/build/mcpb"
out="$root/build/brainiacplus.mcpb"
sidecar="$out.json"

# La versione dichiarata dal manifest: la prima riga "version" (è quella di
# primo livello).
version="$(sed -n 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' \
  "$root/tool/mcpb/manifest.json" | head -n 1)"
if [ -z "$version" ]; then
  echo "✗ nessuna \"version\" in tool/mcpb/manifest.json" >&2
  exit 1
fi

rm -f "$sidecar"
rm -rf "$stage"
mkdir -p "$stage/server"

echo "→ compilo il server"
dart compile exe "$root/tool/brainiac_mcp_server.dart" \
  -o "$stage/server/brainiac-mcp" >/dev/null

echo "→ compilo il gateway"
(cd "$root/gateway" && GOTOOLCHAIN=local go build -trimpath -ldflags "-s -w" \
  -o "$stage/server/brainiac-gateway" ./cmd/brainiac-gateway)

cp "$root/tool/mcpb/manifest.json" "$stage/manifest.json"
cp "$root/linux/assets/icon.png" "$stage/icon.png"

echo "→ valido il manifest"
npx --yes @anthropic-ai/mcpb validate "$stage/manifest.json"

echo "→ impacchetto"
rm -f "$out"
npx --yes @anthropic-ai/mcpb pack "$stage" "$out"

printf '{"version": "%s"}\n' "$version" > "$sidecar"

echo "✓ $out ($version)"
