#!/bin/bash
# Builds a signed, notarised Tabbit.dmg and its Sparkle update feed, ready for a GitHub release:
#   build/release/Tabbit.dmg and build/release/appcast.xml
#
# Needs, once (docs/RELEASING.md has the details):
#   1. A "Developer ID Application" certificate in your keychain:
#      Xcode › Settings › Accounts › (your team) › Manage Certificates… › + › Developer ID Application
#   2. Notary credentials saved in the keychain as the profile "tabbit". If they are missing, this script
#      asks for them (your Apple ID and an app-specific password from account.apple.com) and saves them.
#   3. Tabbit's update signing key (Sparkle EdDSA) in your login keychain. If it is missing, this script
#      offers to make it. Back it up: without it, installed copies cannot verify future updates.
#
# Usage: make release            (or scripts/release/release.sh)
#        NOTARY_PROFILE=name make release     to use another saved notarytool profile
#        SPARKLE_ACCOUNT=name make release    to use another Sparkle key account (default: ed25519)
#        ALLOW_EXISTING_TAG=1 make release    to rebuild a version whose tag is already on GitHub
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$ROOT/build/release"
DERIVED="$ROOT/build/ReleaseDerivedData"
PROFILE="${NOTARY_PROFILE:-tabbit}"
SPARKLE_ACCOUNT="${SPARKLE_ACCOUNT:-ed25519}"
REPO="platret/tabbit"
FEED_URL="https://github.com/$REPO/releases/latest/download/appcast.xml"

step() { printf '\n\033[1;38;5;208m==> %s\033[0m\n' "$*"; }
ok() { printf '    \033[32m✓\033[0m %s\n' "$*"; }
warn() { printf '    \033[33m!\033[0m %s\n' "$*"; }
die() { printf '\n\033[1;31mStopped: %s\033[0m\n' "$*" >&2; exit 1; }

# Submits a file to Apple's notary service and waits. Prints Apple's log and stops if it is not accepted.
notarize() {
  local file="$1" result="$OUT/notary-$(basename "$1").plist" status id
  xcrun notarytool submit "$file" --keychain-profile "$PROFILE" --wait --output-format plist >"$result" || true
  status=$(/usr/libexec/PlistBuddy -c "Print :status" "$result" 2>/dev/null || echo "no answer")
  if [ "$status" != "Accepted" ]; then
    id=$(/usr/libexec/PlistBuddy -c "Print :id" "$result" 2>/dev/null || true)
    [ -n "$id" ] && xcrun notarytool log "$id" --keychain-profile "$PROFILE" || cat "$result"
    die "Apple did not accept $(basename "$file") (status: $status). The log above says why."
  fi
  ok "Apple accepted $(basename "$file")"
}

# Prints the public update key from the keychain, or nothing if there is none (or it cannot be read).
sparkle_public_key() {
  local key
  key=$("$SPARKLE_BIN/generate_keys" --account "$SPARKLE_ACCOUNT" -p 2>/dev/null | tail -n1 | tr -d '[:space:]') || true
  # An EdDSA (ed25519) public key is 32 bytes: 44 base64 characters ending in "=".
  [[ "$key" =~ ^[A-Za-z0-9+/]{43}=$ ]] && printf '%s' "$key" || true
}

plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2>/dev/null || true; }

step "Checking the tools"
# Checked up front: a missing tool should stop the run before the long build and notarisation, not after.
for tool in xcodegen uv xmllint curl; do
  command -v "$tool" >/dev/null 2>&1 || case "$tool" in
    xcodegen|uv) die "$tool is missing. Install it with: brew install $tool" ;;
    *) die "$tool is missing." ;;
  esac
done
uv tool run dmgbuild --help >/dev/null 2>&1 || die "uv could not run dmgbuild (it makes the installer). Check your connection and try: uv tool run dmgbuild --help"
command -v gh >/dev/null 2>&1 || warn "gh is not installed (brew install gh). You need it to publish the release at the end."
ok "xcodegen, uv (dmgbuild), xmllint and curl are here"

step "Checking the version"
VERSION=$(sed -nE 's/^ *MARKETING_VERSION: *"?([^"]+)"?.*/\1/p' "$ROOT/project.yml" | head -1)
BUILD=$(sed -nE 's/^ *CURRENT_PROJECT_VERSION: *"?([^"]+)"?.*/\1/p' "$ROOT/project.yml" | head -1)
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "MARKETING_VERSION in project.yml should look like 1.2.3 (found '$VERSION')."
[[ "$BUILD" =~ ^[0-9]+$ ]] || die "CURRENT_PROJECT_VERSION in project.yml should be a whole number (found '$BUILD')."
TAG="v$VERSION"
ok "Version $VERSION, build $BUILD"
echo "    Sparkle decides what is newer by the build number (CURRENT_PROJECT_VERSION), so raise it for every release."

if [ -n "$(git -C "$ROOT" status --porcelain)" ]; then
  warn "You have uncommitted changes. They go into this build but not into the $TAG tag."
fi

set +e
git -C "$ROOT" ls-remote --exit-code --tags origin "refs/tags/$TAG" >/dev/null 2>&1
TAG_STATUS=$?
set -e
case "$TAG_STATUS" in
  0)
    [ "${ALLOW_EXISTING_TAG:-}" = 1 ] || die "Tag $TAG is already on GitHub. Raise MARKETING_VERSION and CURRENT_PROJECT_VERSION in project.yml,
  or run with ALLOW_EXISTING_TAG=1 to rebuild this version on purpose."
    warn "Tag $TAG is already on GitHub (ALLOW_EXISTING_TAG=1, carrying on)" ;;
  2) ok "Tag $TAG is new" ;;
  *) die "Could not reach the GitHub repo to check tags (git ls-remote origin). Check your connection." ;;
esac

# Installed copies only update if this build number is higher than the one they have.
if PUBLISHED_FEED=$(curl -fsSL --max-time 20 "$FEED_URL" 2>/dev/null); then
  PUBLISHED_BUILD=$(sed -nE 's/.*<sparkle:version>([^<]+)<\/sparkle:version>.*/\1/p' <<<"$PUBLISHED_FEED" | head -1)
  if [ -n "$PUBLISHED_BUILD" ]; then
    if [ "$PUBLISHED_BUILD" = "$BUILD" ]; then
      [ "${ALLOW_EXISTING_TAG:-}" = 1 ] || die "Build $BUILD is already published, so nobody would get this update. Raise CURRENT_PROJECT_VERSION in project.yml."
      warn "Build $BUILD is already published (ALLOW_EXISTING_TAG=1, carrying on)"
    elif [ "$(printf '%s\n%s\n' "$PUBLISHED_BUILD" "$BUILD" | sort -V | tail -1)" != "$BUILD" ]; then
      die "Build $BUILD is lower than the published build $PUBLISHED_BUILD. Raise CURRENT_PROJECT_VERSION in project.yml."
    else
      ok "Build $BUILD is newer than the published build $PUBLISHED_BUILD"
    fi
  fi
else
  ok "No published update feed found (expected before the first release)"
fi

step "Finding your Developer ID certificate"
IDENTITY_LINE=$(security find-identity -v -p codesigning | grep -m1 '"Developer ID Application:' || true)
[ -n "$IDENTITY_LINE" ] || die "No 'Developer ID Application' certificate in your keychain.
  Make one in Xcode › Settings › Accounts › (your team) › Manage Certificates… › + › Developer ID Application,
  then run this again."
IDENTITY_SHA=$(awk '{print $2}' <<<"$IDENTITY_LINE")
IDENTITY_NAME=$(sed -E 's/.*"(Developer ID Application:[^"]*)".*/\1/' <<<"$IDENTITY_LINE")
TEAM=$(sed -E 's/.*\(([A-Z0-9]{10})\)$/\1/' <<<"$IDENTITY_NAME")
[[ "$TEAM" =~ ^[A-Z0-9]{10}$ ]] || die "Could not read the team ID from '$IDENTITY_NAME'."
ok "$IDENTITY_NAME"

step "Checking notary credentials (keychain profile '$PROFILE')"
if ! xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1; then
  [ -t 0 ] || die "No notary credentials saved as '$PROFILE'. Run this script in Terminal so it can ask for them."
  echo "    None saved yet. notarytool will now ask for your Apple ID email and an app-specific password."
  echo "    Make the password at https://account.apple.com › Sign-In and Security › App-Specific Passwords."
  xcrun notarytool store-credentials "$PROFILE" --team-id "$TEAM"
  xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 || die "The saved credentials did not work."
fi
ok "Notary credentials work"

step "Preparing the project"
rm -rf "$OUT"
mkdir -p "$OUT"
(cd "$ROOT" && xcodegen generate --quiet)
xcodebuild -resolvePackageDependencies -project "$ROOT/Tabbit.xcodeproj" -scheme Tabbit \
  -derivedDataPath "$DERIVED" -quiet
SPARKLE_BIN="$DERIVED/SourcePackages/artifacts/sparkle/Sparkle/bin"
if [ ! -x "$SPARKLE_BIN/sign_update" ]; then
  # The artifacts folder layout can differ between Xcode versions; look for the tool instead.
  FOUND=$(find "$DERIVED/SourcePackages/artifacts" -type f -name sign_update -path '*/bin/*' 2>/dev/null | head -1 || true)
  [ -n "$FOUND" ] || die "Sparkle's tools (generate_keys, sign_update) are missing from $DERIVED/SourcePackages/artifacts.
  Package resolution may have failed; run 'make release' again, or delete build/ReleaseDerivedData and retry."
  SPARKLE_BIN=$(dirname "$FOUND")
fi
for tool in generate_keys sign_update; do
  [ -x "$SPARKLE_BIN/$tool" ] || die "Sparkle's $tool is missing from $SPARKLE_BIN."
done
ok "Packages resolved, Sparkle tools in $SPARKLE_BIN"

step "Finding Tabbit's update signing key"
SPARKLE_KEY=$(sparkle_public_key)
if [ -z "$SPARKLE_KEY" ] && [ -n "${PUBLISHED_BUILD:-}" ]; then
  # A release is out, so installed copies trust only the key it was signed with. A new key would break their updates.
  die "No update signing key found in your keychain (Sparkle account '$SPARKLE_ACCOUNT'), but Tabbit is already
  released, so a new key would break updates for everyone who has it. Import your backup of the key:
    \"$SPARKLE_BIN/generate_keys\" --account $SPARKLE_ACCOUNT -f <backup-file>
  (or set SPARKLE_ACCOUNT to the account it is saved under), then run this again."
fi
if [ -z "$SPARKLE_KEY" ]; then
  [ -t 0 ] || die "No update signing key found in your keychain (Sparkle account '$SPARKLE_ACCOUNT').
  Run this script in Terminal so it can make one, or import your backup with:
    \"$SPARKLE_BIN/generate_keys\" --account $SPARKLE_ACCOUNT -f <backup-file>"
  echo "    No update signing key yet. This makes one and keeps it in your login keychain."
  echo "    Every update is signed with it, so Tabbit only installs updates that really come from you."
  echo "    (Already have one on another Mac? Press Ctrl-C and import it instead; docs/RELEASING.md says how.)"
  read -r -p "    Press Return to make the key, or Ctrl-C to stop. " _
  "$SPARKLE_BIN/generate_keys" --account "$SPARKLE_ACCOUNT" >/dev/null
  SPARKLE_KEY=$(sparkle_public_key)
  [ -n "$SPARKLE_KEY" ] || die "The key was not saved. If macOS asked for keychain access, allow it and run this again."
  ok "Update signing key made"
  echo
  printf '    \033[1;33mBack it up now, once:\033[0m\n'
  echo "      \"$SPARKLE_BIN/generate_keys\" --account $SPARKLE_ACCOUNT -x ~/Desktop/tabbit-update-key.txt"
  echo "    Put that file in your password manager, then delete it. If this key is lost, copies of Tabbit"
  echo "    that people already have cannot check future updates, and they would have to reinstall by hand."
fi
ok "Update key $SPARKLE_KEY"

step "Building Tabbit $VERSION ($BUILD, Release)"
xcodebuild -project "$ROOT/Tabbit.xcodeproj" -scheme Tabbit -configuration Release \
  -derivedDataPath "$DERIVED" -destination 'generic/platform=macOS' \
  -archivePath "$OUT/Tabbit.xcarchive" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Developer ID Application" DEVELOPMENT_TEAM="$TEAM" \
  OTHER_CODE_SIGN_FLAGS="--timestamp" \
  SPARKLE_PUBLIC_KEY="$SPARKLE_KEY" \
  -quiet archive
ok "Archive built"

step "Signing with your Developer ID"
cat >"$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Developer ID Application</string>
  <key>teamID</key><string>$TEAM</string>
</dict>
</plist>
PLIST
xcodebuild -exportArchive -archivePath "$OUT/Tabbit.xcarchive" -exportOptionsPlist "$OUT/ExportOptions.plist" \
  -exportPath "$OUT/export" -quiet
APP="$OUT/export/Tabbit.app"
[ -d "$APP" ] || die "Export made no Tabbit.app."

codesign --verify --deep --strict "$APP" || die "The signature does not verify."
grep -q "flags=.*runtime" <<<"$(codesign -dv "$APP" 2>&1)" || die "Hardened runtime is off; Apple will not notarise it."
# Every bundled framework must carry your team's signature, or macOS refuses to load it at launch.
while IFS= read -r -d '' code; do
  grep -q "TeamIdentifier=$TEAM" <<<"$(codesign -dv "$code" 2>&1)" || die "$(basename "$code") is not signed by team $TEAM."
done < <(find "$APP/Contents/Frameworks" -maxdepth 1 -name "*.framework" -print0; printf '%s\0' "$APP")
ok "Signed by team $TEAM, hardened runtime on, frameworks match"

# Without the right key and feed in the app, installed copies could never update.
INFO="$APP/Contents/Info.plist"
[ "$(plist "$INFO" SUPublicEDKey)" = "$SPARKLE_KEY" ] || die "The app's SUPublicEDKey is '$(plist "$INFO" SUPublicEDKey)', not the update key."
[ -n "$(plist "$INFO" SUFeedURL)" ] || die "The app has no SUFeedURL, so it would never find updates."
[ "$(plist "$INFO" CFBundleShortVersionString)" = "$VERSION" ] || die "The app's version is not $VERSION."
[ "$(plist "$INFO" CFBundleVersion)" = "$BUILD" ] || die "The app's build number is not $BUILD."
ok "Update key and feed are in the app ($(plist "$INFO" SUFeedURL))"

step "Notarising the app (Apple checks it; usually 1-5 minutes)"
ditto -c -k --keepParent "$APP" "$OUT/Tabbit-app.zip"
notarize "$OUT/Tabbit-app.zip"
xcrun stapler staple -q "$APP"
ok "Ticket stapled to Tabbit.app"

step "Making the installer"
DMG="$OUT/Tabbit.dmg"
DMG_OUT="$DMG" NO_OPEN=1 "$ROOT/scripts/dmg/make-dmg.sh" "$APP"
codesign --sign "$IDENTITY_SHA" --timestamp "$DMG"
ok "Tabbit.dmg signed"

step "Notarising the installer"
notarize "$DMG"
xcrun stapler staple -q "$DMG"
ok "Ticket stapled to Tabbit.dmg"

step "Final check, the way a downloaded copy is checked"
spctl -a -t open --context context:primary-signature "$DMG" || die "Gatekeeper rejects the DMG."
spctl -a -t exec "$APP" || die "Gatekeeper rejects the app."
ok "Gatekeeper accepts both"
rm -f "$OUT/Tabbit-app.zip"

# The DMG must not change after this point: the signature covers its exact bytes.
step "Signing the update and writing the feed"
SIGN_LINE=$("$SPARKLE_BIN/sign_update" --account "$SPARKLE_ACCOUNT" "$DMG") || die "sign_update could not sign Tabbit.dmg."
SIGNATURE=$(sed -nE 's/.*sparkle:edSignature="([^"]+)".*/\1/p' <<<"$SIGN_LINE")
LENGTH=$(sed -nE 's/.*[[:space:]]length="([0-9]+)".*/\1/p' <<<"$SIGN_LINE")
[ -n "$SIGNATURE" ] || die "sign_update printed no signature: $SIGN_LINE"
[ "$LENGTH" = "$(stat -f%z "$DMG")" ] || die "sign_update's length ($LENGTH) does not match Tabbit.dmg."
"$SPARKLE_BIN/sign_update" --account "$SPARKLE_ACCOUNT" --verify "$DMG" "$SIGNATURE" >/dev/null 2>&1 \
  || die "The update signature does not verify with your key."
ok "Update signed"

NOTES="$ROOT/scripts/release/notes/$VERSION.html"
NOTES_ARGS=()
if [ -f "$NOTES" ]; then
  NOTES_ARGS=(--notes "$NOTES")
else
  warn "No release notes at scripts/release/notes/$VERSION.html, so the update window shows none."
fi
APPCAST="$OUT/appcast.xml"
"$ROOT/scripts/release/make-appcast.sh" \
  --version "$VERSION" --build "$BUILD" \
  --url "https://github.com/$REPO/releases/download/$TAG/Tabbit.dmg" \
  --link "https://github.com/$REPO/releases/tag/$TAG" \
  --sign-output "$SIGN_LINE" --min-macos 14.0 \
  ${NOTES_ARGS[@]+"${NOTES_ARGS[@]}"} \
  --out "$APPCAST" >/dev/null
ok "appcast.xml written"

SHA=$(shasum -a 256 "$DMG" | cut -d' ' -f1)
printf '\n\033[1;32mDone: Tabbit %s (build %s)\033[0m\n' "$VERSION" "$BUILD"
echo "    Size     $(du -h "$DMG" | cut -f1 | tr -d ' ')"
echo "    sha256   $SHA"
echo "    DMG      $DMG"
echo "    Feed     $APPCAST"
# The GitHub release body: the version's notes (when there are any), then a short footer on what Tabbit is.
# The update window inside the app keeps the notes alone (appcast above).
{ [ -f "$NOTES" ] && cat "$NOTES"; cat "$ROOT/scripts/release/github-release-footer.html"; } > "$OUT/github-notes.html"
echo
echo "Next, in this order (the website links to the latest release, so it goes live last):"
echo "  1. Commit, then push only the tag (pushing main would deploy the website now):"
echo "       git tag $TAG && git push origin $TAG"
echo "  2. Publish the release with both files (not as a draft or prerelease):"
echo "       gh release create $TAG \"$DMG\" \"$APPCAST\" --verify-tag --title \"Tabbit $VERSION\" \\"
echo "         --notes-file build/release/github-notes.html"
echo "  3. Point the cask in your platret/homebrew-tap clone at this release, then commit and push the tap:"
echo "       scripts/release/update-cask.sh $VERSION $SHA <homebrew-tap-clone>/Casks/tabbit.rb"
echo "  4. Push main: git push origin main"
echo "  Installed copies find the update the next time they start."
echo "  For the next release, raise MARKETING_VERSION and CURRENT_PROJECT_VERSION in project.yml."
