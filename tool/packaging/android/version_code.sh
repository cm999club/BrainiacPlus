#!/bin/bash
# Il versionCode dell'APK dei tester, su stdout, da una versione X.Y.Z-beta.N o
# X.Y.Z.
#
# Android installa solo un numero più alto: qui segue lo stesso ordine di
# isNewerVersion (app_update.dart), con la stabile dopo tutte le sue beta.
# 2.2.2-beta.47 → 202020047, 2.2.2 → 202029999.
set -euo pipefail

name="${1:?manca la versione}"
[[ "$name" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)(-beta\.([0-9]+))?$ ]] ||
  { echo "versione non valida: $name" >&2; exit 1; }
major=$((10#${BASH_REMATCH[1]})) minor=$((10#${BASH_REMATCH[2]}))
patch=$((10#${BASH_REMATCH[3]})) beta=$((10#${BASH_REMATCH[5]:-9999}))
# Il tetto di Android è 2100000000.
if (( major > 20 || minor > 99 || patch > 99 )) ||
  { [ -n "${BASH_REMATCH[4]}" ] && (( beta > 9998 )); }; then
  echo "versione troppo grande per un versionCode: $name" >&2
  exit 1
fi
echo $(( major * 100000000 + minor * 1000000 + patch * 10000 + beta ))
