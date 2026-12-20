#!/usr/bin/env bash
# Rebuilds every README graphic: render (Playwright, 2x), social preview
# (1280×640, under GitHub's 1 MB), then pngquant to keep the PNGs light.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
img="$here/../img"
NODE_PATH="${NODE_PATH:-$(npm root -g)}" node "$here/render.mjs" "$@"
python3 -c "
from PIL import Image
im = Image.open('$img/hero.png').convert('RGB').resize((1280, 640), Image.LANCZOS)
im.save('$img/social-preview.png')
# Rounded corners for the README images (they sit on GitHub's light and dark pages).
from PIL import ImageDraw
for n in ['hero', 'features', 'architecture', 'agent-loop', 'privacy']:
    p = '$img/' + n + '.png'
    im = Image.open(p).convert('RGBA')
    mask = Image.new('L', im.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, im.size[0] - 1, im.size[1] - 1), radius=44, fill=255)
    im.putalpha(mask)
    im.save(p)"
pngquant --quality 80-95 --speed 1 --force --ext .png "$img"/*.png || true
