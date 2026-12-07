#!/bin/bash
# Writes build/appcast.xml for one release.
#   scripts/make-appcast.sh <version> <build-number> <dmg> <download-url> <signature-attributes>
# <signature-attributes> is the output of Sparkle's sign_update: sparkle:edSignature="…" length="…"
set -euo pipefail
VERSION="$1"; BUILD="$2"; DMG="$3"; URL="$4"; SIGNATURE="$5"
case "$URL" in https://*) ;; *) echo "The download address must be https." >&2; exit 1;; esac
cat > "$(dirname "$DMG")/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Article Card</title>
    <item>
      <title>Version $VERSION</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <enclosure url="$URL" type="application/octet-stream" $SIGNATURE />
    </item>
  </channel>
</rss>
XML
echo "Wrote $(dirname "$DMG")/appcast.xml"
