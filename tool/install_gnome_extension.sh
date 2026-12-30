#!/usr/bin/env bash
# Installa l'estensione GNOME di BrainiacPlus per l'utente corrente:
# l'icona nella barra in alto che al clic apre il Centro di controllo.
#
#   tool/install_gnome_extension.sh            installa e accende
#   tool/install_gnome_extension.sh --remove   spegne e toglie
#
# Non chiede permessi di root: scrive solo in
# ~/.local/share/gnome-shell/extensions/. Serve un'app che parla con
# l'estensione (linux/runner/shell_panel.cc): con un'app più vecchia
# l'estensione non mostra niente e resta l'icona della tray.
set -euo pipefail

UUID="brainiacplus@cm999club.com"
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$REPO/linux/gnome-extension/$UUID"
ICON="$REPO/linux/assets/icon.png"
DEST="${XDG_DATA_HOME:-$HOME/.local/share}/gnome-shell/extensions/$UUID"

if [[ "${1:-}" == "--remove" ]]; then
  gnome-extensions disable "$UUID" 2>/dev/null || true
  if [[ -d "$DEST" ]]; then
    rm -r -- "$DEST"
  fi
  echo "Estensione tolta. L'icona della tray di BrainiacPlus torna da sola."
  exit 0
fi

if ! command -v gnome-shell >/dev/null; then
  echo "GNOME Shell non c'è su questa macchina: l'estensione non serve." >&2
  exit 1
fi

mkdir -p "$DEST"
install -m 0644 "$SRC/metadata.json" "$SRC/extension.js" "$SRC/core.js" \
  "$SRC/core_paint.js" "$SRC/core_panel.js" "$SRC/hands.js" "$SRC/agent_marks.js" \
  "$SRC/stylesheet.css" \
  "$SRC"/core-{brain,idle,greet,think,divine}.png "$ICON" "$DEST/"
echo "Copiata in $DEST"

# Appena copiata, la shell non la conosce ancora (su Wayland la legge solo
# all'accesso): in quel caso la si segna accesa nelle impostazioni.
if ! gnome-extensions enable "$UUID" 2>/dev/null; then
  current="$(gsettings get org.gnome.shell enabled-extensions)"
  if [[ "$current" != *"'$UUID'"* ]]; then
    if [[ "$current" == "@as []" || "$current" == "[]" ]]; then
      next="['$UUID']"
    else
      next="${current%]}, '$UUID']"
    fi
    gsettings set org.gnome.shell enabled-extensions "$next"
  fi
fi

echo "Accesa. Su Wayland compare dopo che esci dalla sessione e rientri;"
echo "su X11 basta Alt+F2, «r», Invio."
