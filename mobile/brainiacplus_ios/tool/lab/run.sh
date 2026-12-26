#!/usr/bin/env bash
# Where does PhotoCraft's page draw: Safari of the simulator, Safari of the Mac.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; out="$1"; mkdir -p "$out" /tmp/pc
curl -sSL -o /tmp/pc.zip https://github.com/storytold/photocraft/releases/download/v0.24.6/photocraft-web-0.24.6.zip
echo "70021a1f6c209a2aed6f408faa65baafe6c84981c2ad9200513ebeefaa9348d8  /tmp/pc.zip" | shasum -a 256 -c || exit 1
unzip -q /tmp/pc.zip -d /tmp/pc
node "$here/server.js" /tmp/pc/photocraft-web-0.24.6 > "$out/notes.txt" 2>&1 &
server=$!
sw_vers; system_profiler SPDisplaysDataType | head -20; xcrun simctl list runtimes
site=http://127.0.0.1:9471
open -a Safari "$site/?who=mac-plain"; sleep 40; screencapture -x "$out/mac-plain.png"
open -a Safari "$site/?who=mac-photocraft"; sleep 40; screencapture -x "$out/mac-photocraft.png"
osascript -e 'quit app "Safari"' || true
udid="$(xcrun simctl list devices available --json | jq -r '[.devices[][] | select(.name | startswith("iPad Pro 13-inch"))][0].udid')"
xcrun simctl bootstatus "$udid" -b | tail -1
xcrun simctl openurl "$udid" "$site/test?who=sim"; sleep 25
xcrun simctl openurl "$udid" "$site/test?who=sim2"; sleep 25; xcrun simctl io "$udid" screenshot "$out/sim-test.png"
xcrun simctl openurl "$udid" "$site/?who=sim-photocraft"; sleep 60; xcrun simctl io "$udid" screenshot "$out/sim-photocraft.png"
kill "$server"; cat "$out/notes.txt"
