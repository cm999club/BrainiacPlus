#!/bin/bash
# La versione della prossima beta, su stdout: X.Y.Z-beta.N.
#
# Uso: git ls-remote --tags origin | tool/packaging/beta_version.sh <versione del pubspec> <N>
#
# X.Y.Z è la versione che verrà: quella del pubspec se è più nuova dell'ultima
# stabile pubblicata, altrimenti l'ultima stabile con la patch più uno. Così
# una beta è sempre più nuova della stabile da cui nasce e più vecchia della
# stabile che la segue. Contano solo i tag stabili (vX.Y.Z): v2.1.0-beta no.
set -euo pipefail

base="${1:?manca la versione del pubspec}"
number="${2:?manca il numero della build}"
base="${base%%+*}"
[[ "$base" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "versione non valida: $base" >&2; exit 1; }
[[ "$number" =~ ^[0-9]+$ ]] || { echo "numero non valido: $number" >&2; exit 1; }

last="$(sed -nE 's#^.*refs/tags/v([0-9]+\.[0-9]+\.[0-9]+)$#\1#p' | sort -V | tail -1)"
if [ -n "$last" ] && [ "$(printf '%s\n%s\n' "$base" "$last" | sort -V | tail -1)" = "$last" ]; then
  base="${last%.*}.$(( ${last##*.} + 1 ))"
fi
echo "$base-beta.$number"
