#!/bin/bash
# La versione della stabile da preparare, su stdout: X.Y.Z, quella del pubspec.
#
# Uso: git ls-remote --tags origin | tool/packaging/stable_version.sh <versione del pubspec>
#
# Si ferma se non è più nuova dell'ultima stabile pubblicata, o se mancano le
# sue note in docs/releases/vX.Y.Z.md. Contano solo i tag stabili (vX.Y.Z).
set -euo pipefail

name="${1:?manca la versione del pubspec}"
name="${name%%+*}"
[[ "$name" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "versione non valida: $name" >&2; exit 1; }

last="$(sed -nE 's#^.*refs/tags/v([0-9]+\.[0-9]+\.[0-9]+)$#\1#p' | sort -V | tail -1)"
if [ -n "$last" ] && [ "$(printf '%s\n%s\n' "$name" "$last" | sort -V | tail -1)" = "$last" ]; then
  echo "la $name non è più nuova della $last già pubblicata: alza version: nel pubspec" >&2
  exit 1
fi
notes="$(cd "$(dirname "$0")/../.." && pwd)/docs/releases/v$name.md"
[ -s "$notes" ] || { echo "mancano le note: docs/releases/v$name.md" >&2; exit 1; }
echo "$name"
