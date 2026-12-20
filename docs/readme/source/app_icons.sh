#!/usr/bin/env bash
# Rebuilds the app icons from the same cosmic tile as the README icon:
# Linux (linux/assets/icon.png), macOS (AppIcon.appiconset), Windows
# (windows/runner/resources/app_icon.ico), Android
# (adaptive foreground + background, legacy launcher) and the iPhone app
# (mobile/brainiacplus_ios/Resources/AppIcon.png, via iconPath in xtool.yml).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../../.." && pwd)"
out="$(mktemp -d)"
APP_ICON_OUT="$out" NODE_PATH="${NODE_PATH:-$(npm root -g)}" node "$here/render.mjs" \
  icon app-icon-ios app-icon-android-bg app-icon-android-fg app-icon-android-legacy
pngquant --quality 80-95 --speed 1 --force --ext .png "$here/../img/icon.png" || true
cp "$here/../img/icon.png" "$out/icon.png"
python3 - "$repo" "$out" <<'PY'
import sys
from PIL import Image
repo, out = sys.argv[1], sys.argv[2]
def put(src, dst, size, rgb=False):
    im = Image.open(f'{out}/{src}.png').convert('RGBA').resize((size, size), Image.LANCZOS)
    if rgb:
        im = im.convert('RGB')
    im.save(f'{repo}/{dst}', optimize=True)
put('icon', 'linux/assets/icon.png', 512)
for s in (16, 32, 64, 128, 256, 512, 1024):
    put('icon', f'macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{s}.png', s)
Image.open(f'{out}/icon.png').convert('RGBA').save(
    f'{repo}/windows/runner/resources/app_icon.ico',
    sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
dens = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}
for d, k in dens.items():
    put('app-icon-android-fg', f'android/app/src/main/res/mipmap-{d}/ic_launcher_foreground.png', int(108 * k))
    put('app-icon-android-bg', f'android/app/src/main/res/mipmap-{d}/ic_launcher_background.png', int(108 * k), rgb=True)
    put('app-icon-android-legacy', f'android/app/src/main/res/mipmap-{d}/ic_launcher.png', int(48 * k))
put('app-icon-ios', 'mobile/brainiacplus_ios/Resources/AppIcon.png', 1024, rgb=True)
PY
rm -rf "$out"
