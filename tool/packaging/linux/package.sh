#!/bin/bash
# Impacchetta il bundle release di Linux per chi non ha il sorgente:
#   - brainiac-plus_<versione>_amd64.deb  (Ubuntu 22.04+, Debian 12+, Mint, Pop!_OS, Zorin)
#   - brainiac-plus-<versione>-linux-x64.tar.gz  (ogni altra distro: install.sh dentro)
#
# Uso: tool/packaging/linux/package.sh [bundle] [cartella-di-uscita]
# BRAINIAC_BUILD_NAME=2.2.1-beta.57 cambia la versione (canale beta).
# Il bundle viene da `flutter build linux --release` e deve avere il gateway
# in libexec/ (una release senza gateway non parte: lo vuole linux/CMakeLists.txt).
# Per girare su più distro conviene costruirlo su una glibc vecchia
# (Ubuntu 22.04: glibc 2.35); vedi README.md accanto.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../../.." && pwd)"
bundle="${1:-$repo/build/linux/x64/release/bundle}"
out="${2:-$repo/build/dist}"

[ -x "$bundle/brainiac_plus" ] || { echo "manca $bundle/brainiac_plus" >&2; exit 1; }
[ -x "$bundle/libexec/brainiac-gateway" ] || { echo "manca il gateway in $bundle/libexec" >&2; exit 1; }

full="$(sed -n 's/^version: *//p' "$repo/pubspec.yaml" | head -1)"   # 2.1.0+19
# Una beta ha una versione sua, la stessa data a `flutter build --build-name`.
version="${BRAINIAC_BUILD_NAME:-${full%%+*}}"
build="${full#*+}"
# In Debian la tilde viene prima di tutto: 2.2.0 < 2.2.1~beta.57 < 2.2.1. Col
# trattino la beta risulterebbe più nuova della stabile che la segue, e apt
# rifiuterebbe di installarla.
debver="${version//-/\~}-${build}"
appid="com.cm999club.brainiac_plus"
mkdir -p "$out"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# ---------- .deb ----------
root="$work/deb"
mkdir -p "$root/DEBIAN" "$root/opt/brainiac-plus" "$root/usr/bin" \
  "$root/usr/share/applications" "$root/usr/share/icons/hicolor/512x512/apps"
cp -a "$bundle/." "$root/opt/brainiac-plus/"
install -m 0755 "$here/brainiac-plus.sh" "$root/usr/bin/brainiac-plus"
sed "s#@EXEC@#/usr/bin/brainiac-plus#; s#@ICON@#$appid#" "$here/brainiac-plus.desktop.in" \
  > "$root/usr/share/applications/$appid.desktop"
install -m 0644 "$bundle/icon.png" "$root/usr/share/icons/hicolor/512x512/apps/$appid.png"
size="$(du -sk "$root" | cut -f1)"
sed "s#@VERSION@#$debver#; s#@SIZE@#$size#" "$here/control.in" > "$root/DEBIAN/control"
install -m 0755 "$here/postinst" "$root/DEBIAN/postinst"
install -m 0755 "$here/postrm" "$root/DEBIAN/postrm"
find "$root" -type d -exec chmod 0755 {} +
deb="$out/brainiac-plus_${debver}_amd64.deb"
dpkg-deb --root-owner-group -Zxz --build "$root" "$deb" >/dev/null

# ---------- .tar.gz ----------
name="brainiac-plus-${version}-linux-x64"
tdir="$work/$name"
mkdir -p "$tdir/app"
cp -a "$bundle/." "$tdir/app/"
install -m 0755 "$here/install.sh" "$tdir/install.sh"
install -m 0644 "$here/LEGGIMI.txt" "$tdir/LEGGIMI.txt"
tgz="$out/$name.tar.gz"
tar -C "$work" -czf "$tgz" "$name"

( cd "$out" && sha256sum "$(basename "$deb")" "$(basename "$tgz")" > SHA256SUMS )
ls -la "$out"
