#!/bin/bash
# Builds the drag-to-Applications installer: ~/Downloads/Tabbit.dmg
# Usage: scripts/dmg/make-dmg.sh [path/to/Tabbit.app]
# DMG_OUT=path/to/Tabbit.dmg writes it elsewhere; NO_OPEN=1 skips opening it (scripts/release/release.sh uses both).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
APP="${1:-$ROOT/build/DerivedData/Build/Products/Debug/Tabbit.app}"
OUT="${DMG_OUT:-$HOME/Downloads/Tabbit.dmg}"
[ -d "$APP" ] || { echo "No app at $APP. Run 'make build' first."; exit 1; }
rm -f "$OUT"
uv tool run dmgbuild -s "$HERE/dmg-settings.py" -D app="$APP" -D bg="$HERE/background.tiff" Tabbit "$OUT"
echo "Done: $OUT"
[ -n "${NO_OPEN:-}" ] || open "$OUT"
