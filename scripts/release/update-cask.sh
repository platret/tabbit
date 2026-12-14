#!/usr/bin/env bash
# Point the Homebrew cask at a new release.
#
#   scripts/release/update-cask.sh VERSION SHA256 [cask-path]
#
# VERSION  release version, e.g. 0.1.0 (a leading "v" is dropped)
# SHA256   SHA-256 of the release Tabbit.dmg (64 hex characters), as printed by release.sh
#          or by: shasum -a 256 build/release/Tabbit.dmg
# cask     defaults to packaging/homebrew-tap/Casks/tabbit.rb
#
# Rewrites only the `version` and `sha256` lines (and drops the placeholder comment).
# The file is replaced only if every check passes.
set -euo pipefail

usage() {
  echo "usage: $0 VERSION SHA256 [cask-path]" >&2
  exit 64
}

[[ $# -ge 2 && $# -le 3 ]] || usage

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
VERSION="${1#v}"
SHA="$(printf '%s' "$2" | tr '[:upper:]' '[:lower:]')"
CASK="${3:-$ROOT/packaging/homebrew-tap/Casks/tabbit.rb}"

if ! [[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,3}([-.+][0-9A-Za-z.]+)?$ ]]; then
  echo "error: '$1' does not look like a version (expected something like 0.1.0)" >&2
  exit 65
fi

if ! [[ "$SHA" =~ ^[0-9a-f]{64}$ ]]; then
  echo "error: '$2' is not a SHA-256 (expected 64 hex characters)" >&2
  exit 65
fi

if [[ "$SHA" =~ ^0{64}$ ]]; then
  echo "error: that is the all-zero placeholder, not a real checksum" >&2
  exit 65
fi

if [[ ! -f "$CASK" ]]; then
  echo "error: cask not found: $CASK" >&2
  exit 66
fi

# Exactly one version line and one sha256 line, so the rewrite cannot touch anything else.
version_lines=$(grep -cE '^  version "[^"]*"$' "$CASK" || true)
sha_lines=$(grep -cE '^  sha256 "[^"]*"$' "$CASK" || true)
if [[ "$version_lines" != 1 || "$sha_lines" != 1 ]]; then
  echo "error: expected one 'version' and one 'sha256' line in $CASK (found $version_lines and $sha_lines)" >&2
  exit 65
fi

TMP="$(mktemp "${CASK}.XXXXXX")"
trap 'rm -f "$TMP"' EXIT

awk -v version="$VERSION" -v sha="$SHA" '
  /^  # PLACEHOLDER: replace with the real SHA-256/ { skip = 1; next }
  skip && /^  #/ { next }
  { skip = 0 }
  /^  version "[^"]*"$/ { print "  version \"" version "\""; next }
  /^  sha256 "[^"]*"$/  { print "  sha256 \"" sha "\""; next }
  { print }
' "$CASK" >"$TMP"

# Check the result before replacing the original.
grep -qxF "  version \"$VERSION\"" "$TMP" || { echo "error: version was not written" >&2; exit 70; }
grep -qxF "  sha256 \"$SHA\"" "$TMP" || { echo "error: sha256 was not written" >&2; exit 70; }
if grep -q 'PLACEHOLDER' "$TMP"; then
  echo "error: placeholder comment is still present" >&2
  exit 70
fi
if command -v ruby >/dev/null 2>&1; then
  ruby -c "$TMP" >/dev/null || { echo "error: the updated cask is not valid Ruby" >&2; exit 70; }
fi

chmod "$(stat -f '%Lp' "$CASK" 2>/dev/null || echo 644)" "$TMP"
mv "$TMP" "$CASK"
trap - EXIT

echo "Updated $CASK"
echo "  version $VERSION"
echo "  sha256  $SHA"
if command -v brew >/dev/null 2>&1; then
  echo "Check it with: brew style \"$CASK\""
fi
