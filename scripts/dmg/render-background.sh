#!/bin/bash
# Renders background.html to background.tiff (1x + 2x) with headless Chrome.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
TMP="$(mktemp -d)"
for s in 1 2; do
  "$CHROME" --headless=new --disable-gpu --hide-scrollbars --allow-file-access-from-files \
    --user-data-dir="$TMP/chrome-$s" --force-device-scale-factor=$s --window-size=660,460 \
    --screenshot="$TMP/bg-$s.png" "file://$HERE/background.html" >/dev/null 2>&1
done
tiffutil -cathidpicheck "$TMP/bg-1.png" "$TMP/bg-2.png" -out "$HERE/background.tiff"
cp "$TMP/bg-2.png" "$HERE/.preview@2x.png"
rm -rf "$TMP"
