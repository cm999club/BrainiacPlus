#!/bin/bash
# Installa BrainiacPlus per la sola persona che lo lancia, senza root:
#   app in ~/.local/opt/brainiac_plus, comando ~/.local/bin/brainiac-plus,
#   voce nel menu delle applicazioni.
# Se mancano librerie di sistema dice quali e, se vuoi, le installa col
# gestore dei pacchetti della distro (lì serve la password: sudo).
#   ./install.sh             installa o aggiorna
#   ./install.sh --uninstall toglie l'app (i tuoi dati in ~/.brainiac restano)
set -euo pipefail

src="$(cd "$(dirname "$0")" && pwd)/app"
dest="$HOME/.local/opt/brainiac_plus"
bindir="$HOME/.local/bin"
appid="com.cm999club.brainiac_plus"
apps="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
icons="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/512x512/apps"

if [ "${1:-}" = "--uninstall" ]; then
  rm -rf "$dest" "$bindir/brainiac-plus" "$icons/$appid.png" "$apps/$appid.desktop"
  echo "BrainiacPlus tolta. I tuoi dati (~/.brainiac e ~/.local/share/$appid) sono rimasti."
  exit 0
fi

[ "$(uname -m)" = "x86_64" ] || { echo "Serve un PC x86_64 (Intel o AMD a 64 bit)."; exit 1; }
[ -x "$src/brainiac_plus" ] || { echo "Non trovo app/brainiac_plus accanto a install.sh."; exit 1; }

# --- librerie di sistema ---------------------------------------------------
missing=$( { ldd "$src/brainiac_plus"; for f in "$src"/lib/*.so; do LD_LIBRARY_PATH="$src/lib" ldd "$f"; done; } 2>/dev/null \
  | awk '/not found/{print $1}' | sort -u | grep -v -E '^lib(app|flutter_linux_gtk|webrtc|sqlite3|.*_plugin)\.so$' || true)

pm_cmd=""
if command -v apt-get >/dev/null 2>&1; then
  pm_cmd="sudo apt-get install -y libgtk-3-0 libwebkit2gtk-4.1-0 libsoup-3.0-0 libsecret-1-0 libgcrypt20 libayatana-appindicator3-1 libpulse0 libgbm1 libepoxy0"
elif command -v dnf >/dev/null 2>&1; then
  pm_cmd="sudo dnf install -y gtk3 webkit2gtk4.1 libsoup3 libsecret libgcrypt libayatana-appindicator-gtk3 pulseaudio-libs mesa-libgbm libepoxy"
elif command -v pacman >/dev/null 2>&1; then
  pm_cmd="sudo pacman -S --needed gtk3 webkit2gtk-4.1 libsoup3 libsecret libgcrypt libayatana-appindicator libayatana-indicator ayatana-ido libpulse mesa libepoxy"
elif command -v zypper >/dev/null 2>&1; then
  pm_cmd="sudo zypper install -y libgtk-3-0 libwebkit2gtk-4_1-0 libsoup-3_0-0 libsecret-1-0 libgcrypt20 libayatana-appindicator3-1 libpulse0 libgbm1 libepoxy0"
fi

if [ -n "$missing" ]; then
  echo "Mancano alcune librerie di sistema:"
  echo "$missing" | sed 's/^/  - /'
  if [ -z "$pm_cmd" ]; then
    echo "Installale col gestore dei pacchetti della tua distro (GTK 3, WebKitGTK 4.1,"
    echo "libsoup 3, libsecret, libgcrypt, Ayatana AppIndicator 3, PulseAudio), poi rilancia."
    exit 1
  fi
  echo
  echo "Si installano con:"
  echo "  $pm_cmd"
  if [ -t 0 ]; then
    read -r -p "Le installo adesso? [s/N] " ans
    case "$ans" in s|S|si|sì|y|Y) $pm_cmd ;; *) echo "Va bene: lanciala tu e poi rilancia ./install.sh"; exit 1 ;; esac
  else
    exit 1
  fi
fi

# --- copia -----------------------------------------------------------------
running=""
if pgrep -x brainiac_plus >/dev/null 2>&1; then running=1; fi
mkdir -p "$(dirname "$dest")" "$bindir" "$apps" "$icons"
tmp="$dest.new.$$"
rm -rf "$tmp"
cp -a "$src" "$tmp"
if [ -d "$dest" ]; then rm -rf "$dest.old"; mv "$dest" "$dest.old"; fi
mv "$tmp" "$dest"
rm -rf "$dest.old"

cat > "$bindir/brainiac-plus" <<SH
#!/bin/sh
if [ -z "\${BRAINIAC_WAYLAND:-}" ]; then GDK_BACKEND=x11; export GDK_BACKEND; fi
exec "$dest/brainiac_plus" "\$@"
SH
chmod 0755 "$bindir/brainiac-plus"
install -m 0644 "$dest/icon.png" "$icons/$appid.png"
# Stessa voce che l'app riscrive da sé al primo avvio (LinuxDesktopIntegration):
# scriverla qui la fa comparire nel menu subito.
cat > "$apps/$appid.desktop" <<DESK
[Desktop Entry]
Type=Application
Name=BrainiacPlus
Comment=L'assistente AI che vive nel tuo computer
Exec=env GDK_BACKEND=x11 "$dest/brainiac_plus"
Icon=$dest/icon.png
Terminal=false
Categories=Utility;Development;
StartupWMClass=brainiac_plus
DESK
command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database -q "$apps" || true

echo "BrainiacPlus installata in $dest"
echo "Si apre dal menu delle applicazioni o col comando: brainiac-plus"
case ":$PATH:" in *":$bindir:"*) ;; *) echo "(Nota: $bindir non è nel PATH: dal menu si apre lo stesso.)";; esac
[ -n "$running" ] && echo "BrainiacPlus era aperta: chiudila (Esci) e riaprila per usare la versione nuova."
exit 0
