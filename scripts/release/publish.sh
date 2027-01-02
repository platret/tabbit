#!/bin/bash
# Puts out what `make release` built, in the order that never leaves a dead link: the tag, the GitHub release with both
# files, the Homebrew cask, and main last (pushing main deploys the website, which links to the latest release).
#
# Safe to run again after a failure: a step that is already done is skipped.
#
# Usage: make publish            (asks once before anything goes out)
#        YES=1 make publish      does not ask
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$ROOT/build/release"
REPO="platret/tabbit"
TAP_URL="${TAP_URL:-https://github.com/platret/homebrew-tap.git}"
CASK="packaging/homebrew-tap/Casks/tabbit.rb"
DMG="$OUT/Tabbit.dmg"
APPCAST="$OUT/appcast.xml"
NOTES="$OUT/github-notes.html"

step() { printf '\n\033[1;38;5;208m==> %s\033[0m\n' "$*"; }
ok() { printf '    \033[32m✓\033[0m %s\n' "$*"; }
die() { printf '\n\033[1;31mStopped: %s\033[0m\n' "$*" >&2; exit 1; }
repo() { git -C "$ROOT" "$@"; }
feed() { sed -nE "s/.*<sparkle:$1>([^<]+)<.*/\1/p" "$APPCAST" | head -1; }

step "Checking what was built"
command -v gh >/dev/null 2>&1 || die "gh is missing. Install it with: brew install gh"
for file in "$DMG" "$APPCAST" "$NOTES"; do
  [ -f "$file" ] || die "$(basename "$file") is missing from build/release. Run make release first."
done
[ -f "$OUT/commit" ] || die "This build had uncommitted changes, so no commit matches it. Commit them and run make release again."
COMMIT=$(cat "$OUT/commit")
VERSION=$(repo show "$COMMIT:project.yml" | sed -nE 's/^ *MARKETING_VERSION: *"?([^"]+)"?.*/\1/p' | head -1)
BUILD=$(repo show "$COMMIT:project.yml" | sed -nE 's/^ *CURRENT_PROJECT_VERSION: *"?([^"]+)"?.*/\1/p' | head -1)
TAG="v$VERSION"
[ "$(feed shortVersionString)" = "$VERSION" ] && [ "$(feed version)" = "$BUILD" ] \
  || die "appcast.xml is for $(feed shortVersionString) ($(feed version)), not $VERSION ($BUILD). Run make release again."
grep -q "length=\"$(wc -c <"$DMG" | tr -d ' ')\"" "$APPCAST" || die "Tabbit.dmg changed after it was signed. Run make release again."
SHA=$(shasum -a 256 "$DMG" | cut -d' ' -f1)
ok "Tabbit $VERSION (build $BUILD), commit ${COMMIT:0:7}"

step "Checking main"
[ "$(repo branch --show-current)" = main ] || die "You are not on main."
[ -z "$(repo status --porcelain)" ] || die "You have uncommitted changes."
repo diff --quiet "$COMMIT" HEAD -- . ":!$CASK" || die "main changed since the build. Run make release again."
repo fetch --quiet origin main
repo merge-base --is-ancestor FETCH_HEAD HEAD || die "GitHub's main has commits you don't have. Pull them and run make release again."
TAGGED=$(repo ls-remote origin "refs/tags/$TAG" "refs/tags/$TAG^{}" | tail -1 | cut -f1)
[ -z "$TAGGED" ] || [ "$TAGGED" = "$COMMIT" ] || die "Tag $TAG is already on GitHub, on another commit."
ok "main is ready"

if [ "${YES:-}" != 1 ]; then
  [ -t 0 ] || die "Run this in Terminal so it can ask, or set YES=1."
  read -r -p "    Publish Tabbit $VERSION to everyone now? Type yes: " ANSWER
  [ "$ANSWER" = yes ] || die "Nothing was published."
fi

step "Tag"
if [ -n "$TAGGED" ]; then
  ok "$TAG is already on GitHub"
else
  repo push --quiet origin "$COMMIT:refs/tags/$TAG"
  ok "$TAG pushed"
fi

step "GitHub release"
if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  ok "Release $TAG is already there"
else
  gh release create "$TAG" "$DMG" "$APPCAST" --repo "$REPO" --verify-tag --title "Tabbit $VERSION" --notes-file "$NOTES"
  ok "Release published"
fi
# A rebuilt DMG would not match the one people download, and the cask below names this one.
mkdir -p "$OUT/published"
gh release download "$TAG" --repo "$REPO" --pattern Tabbit.dmg --dir "$OUT/published" --clobber
[ "$(shasum -a 256 "$OUT/published/Tabbit.dmg" | cut -d' ' -f1)" = "$SHA" ] || die "The DMG on GitHub is not the one in build/release."
ok "The DMG on GitHub is the one built here"

step "Homebrew"
rm -rf "$OUT/homebrew-tap"
git clone --quiet --depth 1 "$TAP_URL" "$OUT/homebrew-tap"
"$ROOT/scripts/release/update-cask.sh" "$VERSION" "$SHA" "$OUT/homebrew-tap/Casks/tabbit.rb" >/dev/null
if git -C "$OUT/homebrew-tap" diff --quiet; then
  ok "The cask is already at $VERSION"
else
  git -C "$OUT/homebrew-tap" commit --quiet -am "Tabbit $VERSION"
  git -C "$OUT/homebrew-tap" push --quiet
  ok "The cask is at $VERSION"
fi

step "main and the website"
"$ROOT/scripts/release/update-cask.sh" "$VERSION" "$SHA" >/dev/null
repo diff --quiet || repo commit --quiet -m "Homebrew: cask points at $VERSION" -- "$CASK"
repo push --quiet origin main
ok "main pushed, the website deploys now"

printf '\n\033[1;32mTabbit %s is out: https://github.com/%s/releases/tag/%s\033[0m\n' "$VERSION" "$REPO" "$TAG"
