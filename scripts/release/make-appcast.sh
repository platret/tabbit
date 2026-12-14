#!/bin/bash
# Writes the Sparkle appcast (the update feed) for one release. release.sh calls it; it also runs on its own.
#
# Usage:
#   scripts/release/make-appcast.sh \
#     --version 0.1.0 --build 1 \
#     --url https://github.com/platret/tabbit/releases/download/v0.1.0/Tabbit.dmg \
#     --sign-output 'sparkle:edSignature="..." length="123"'   (what sign_update prints)
#       or: --signature <base64> --length <bytes> \
#     [--min-macos 14.0] [--notes notes.html] [--link https://...] [--date "RFC 822 date"] \
#     --out build/release/appcast.xml
#
# The feed holds only the newest release: the app reads it from .../releases/latest/download/appcast.xml,
# and Sparkle only needs the newest item to offer an update.
set -euo pipefail

die() { printf 'make-appcast: %s\n' "$*" >&2; exit 1; }

VERSION="" BUILD="" URL="" SIGN_OUTPUT="" SIGNATURE="" LENGTH="" MIN_MACOS="14.0" NOTES="" LINK="" PUBDATE="" OUT=""
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || die "$1 needs a value."
  case "$1" in
    --version) VERSION="$2" ;;
    --build) BUILD="$2" ;;
    --url) URL="$2" ;;
    --sign-output) SIGN_OUTPUT="$2" ;;
    --signature) SIGNATURE="$2" ;;
    --length) LENGTH="$2" ;;
    --min-macos) MIN_MACOS="$2" ;;
    --notes) NOTES="$2" ;;
    --link) LINK="$2" ;;
    --date) PUBDATE="$2" ;;
    --out) OUT="$2" ;;
    *) die "Unknown option $1 (see the top of this script)." ;;
  esac
  shift 2
done

# sign_update prints: sparkle:edSignature="BASE64" length="BYTES"
if [ -n "$SIGN_OUTPUT" ]; then
  SIGNATURE=$(sed -nE 's/.*sparkle:edSignature="([^"]+)".*/\1/p' <<<"$SIGN_OUTPUT")
  LENGTH=$(sed -nE 's/.*[[:space:]]length="([0-9]+)".*/\1/p' <<<"$SIGN_OUTPUT")
fi

[ -n "$VERSION" ] || die "--version is missing."
[[ "$BUILD" =~ ^[0-9]+(\.[0-9]+)*$ ]] || die "--build must be a number like 1 or 1.2 (got '$BUILD')."
[[ "$URL" =~ ^https:// ]] || die "--url must be an https URL (got '$URL')."
[[ "$SIGNATURE" =~ ^[A-Za-z0-9+/]+={0,2}$ ]] || die "No valid EdDSA signature (use --sign-output or --signature)."
[[ "$LENGTH" =~ ^[0-9]+$ ]] && [ "$LENGTH" -gt 0 ] || die "No valid length in bytes (use --sign-output or --length)."
[[ "$MIN_MACOS" =~ ^[0-9]+(\.[0-9]+)*$ ]] || die "--min-macos must look like 14.0 (got '$MIN_MACOS')."
[ -n "$OUT" ] || die "--out is missing."
[ -z "$NOTES" ] || [ -f "$NOTES" ] || die "No notes file at $NOTES."
[ -n "$LINK" ] || LINK="https://github.com/platret/tabbit/releases/tag/v$VERSION"
[ -n "$PUBDATE" ] || PUBDATE=$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')

# Escapes text for XML element content and attribute values.
xml() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g' -e "s/'/\&apos;/g" <<<"$1"; }

DESCRIPTION=""
if [ -n "$NOTES" ]; then
  # CDATA cannot hold "]]>", so split any occurrence across two CDATA sections.
  BODY=$(sed 's/]]>/]]]]><![CDATA[>/g' "$NOTES")
  DESCRIPTION="      <description><![CDATA[
$BODY
      ]]></description>
"
fi

mkdir -p "$(dirname "$OUT")"
TMP="$OUT.tmp.$$"
trap 'rm -f "$TMP"' EXIT
cat >"$TMP" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>Tabbit</title>
    <link>https://github.com/platret/tabbit</link>
    <description>Updates for Tabbit</description>
    <language>en</language>
    <item>
      <title>Tabbit $(xml "$VERSION")</title>
      <pubDate>$(xml "$PUBDATE")</pubDate>
      <link>$(xml "$LINK")</link>
      <sparkle:version>$(xml "$BUILD")</sparkle:version>
      <sparkle:shortVersionString>$(xml "$VERSION")</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$(xml "$MIN_MACOS")</sparkle:minimumSystemVersion>
${DESCRIPTION}      <enclosure url="$(xml "$URL")" length="$LENGTH" type="application/octet-stream" sparkle:edSignature="$SIGNATURE"/>
    </item>
  </channel>
</rss>
XML

xmllint --noout "$TMP" || die "The appcast is not valid XML."
mv "$TMP" "$OUT"
trap - EXIT
echo "Wrote $OUT"
