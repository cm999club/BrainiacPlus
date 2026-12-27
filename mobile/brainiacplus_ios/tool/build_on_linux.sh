#!/usr/bin/env bash
# Compiles the iPad app on Linux with xtool, on-device model included.
#
# Package.swift leaves MLX out because mlx-swift, read on Linux, turns into
# its GPU-less Linux variant. Here a copy of the app gets copies of MLX whose
# manifests keep the Apple variant. Nothing in the repository changes, and
# nothing is signed or sent. MLX's Metal shaders and the icon catalog are
# missing from the result: pack_for_store.py adds them.
#
#   tool/build_on_linux.sh <new or reusable work folder>
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
work=${1:?where to work: a folder outside the repository}
mkdir -p "$work"
work=$(cd "$work" && pwd)
case "$work/" in "$here"/*) echo "choose a folder outside the app" >&2; exit 2 ;; esac

# The versions live in one place, project.yml.
version() {
  awk -v name="  $1:" '$0 == name {in_it = 1; next}
    in_it && /exactVersion:/ {print $2; exit}' "$here/project.yml"
}

fetch() { # name, version
  local dir=$work/$1
  if [ "$(cat "$dir/.version" 2>/dev/null)" != "$2" ]; then
    [ ! -e "$dir" ] || { echo "$dir holds another version: remove it first" >&2; exit 2; }
    git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$2" --recurse-submodules --shallow-submodules \
      "https://github.com/ml-explore/$1" "$dir"
    echo "$2" > "$dir/.version"
  fi
}

fetch mlx-swift "$(version mlx-swift)"
fetch mlx-swift-lm "$(version mlx-swift-lm)"
mkdir -p "$work/app"
for part in Sources Tests Resources Package.swift xtool.yml; do
  rm -rf "${work:?}/app/$part"
  cp -a "$here/$part" "$work/app/$part"
done

python3 - "$work" <<'P'
import pathlib, re, sys
work = pathlib.Path(sys.argv[1])

def edit(name, *changes):
    path = work / name / "Package.swift"
    original = path.with_suffix(".original")
    text = original.read_text() if original.exists() else path.read_text()
    if name != "app" and not original.exists():
        original.write_text(text)
    for pattern, new, times in changes:
        text, done = re.subn(pattern, lambda _: new, text, flags=re.M)
        if done != times:
            sys.exit(f"{name}/Package.swift changed: {pattern!r} found {done} times, not {times}")
    path.write_text(text)

edit("mlx-swift",
     (r"^#if os\(Linux\)$", "#if false", 2),
     (r'^        "mlx/mlx/backend/metal/kernels",$',
      '        "mlx/mlx/backend/metal/kernels",\n        "mlx-generated/metal",', 1))
edit("mlx-swift-lm",
     (r'^        \.package\(url: "https://github\.com/ml-explore/mlx-swift", .*\),$',
      '        .package(path: "../mlx-swift"),', 1))
edit("app",
     (r"^    targets: \[$",
      '    dependencies: [\n        .package(path: "../mlx-swift"),\n'
      '        .package(path: "../mlx-swift-lm"),\n    ],\n    targets: [', 1),
     (r'^            dependencies: \["BrainiacLink"\],\n            // Le copertine',
      '            dependencies: [\n                "BrainiacLink",\n'
      '                .product(name: "MLX", package: "mlx-swift"),\n'
      '                .product(name: "MLXLLM", package: "mlx-swift-lm"),\n'
      '                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),\n'
      '            ],\n            // Le copertine', 1))
P

cd "$work/app"
[ -z "${ONLY_PREPARE:-}" ] || { echo "$work/app is ready"; exit 0; }
nice -n 10 xtool dev build -c release
ls -d "$work"/app/xtool/*.app
