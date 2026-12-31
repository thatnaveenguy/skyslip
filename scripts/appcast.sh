#!/bin/sh
# Writes the Sparkle appcast for one release: the feed the app checks once a day
# (SUFeedURL in Support/Info.plist points at the latest release's copy).
#
#   SPARKLE_PRIVATE_KEY=… scripts/appcast.sh dist/<name>-<version>.zip <version> <build number> > dist/appcast.xml
#
# The zip is signed with the EdDSA private key in $SPARKLE_PRIVATE_KEY, the
# pair of SUPublicEDKey. The app refuses an update whose signature doesn't
# match. The key is passed on stdin, so it never appears in a process list.
set -eu
cd "$(dirname "$0")/.."

ZIP="$1"
VERSION="$2"
BUILD_NUMBER="$3"
: "${SPARKLE_PRIVATE_KEY:?scripts/appcast.sh: SPARKLE_PRIVATE_KEY is not set}"

NAME="$(/usr/libexec/PlistBuddy -c "Print :CFBundleName" Support/Info.plist)"
REPOSITORY="$(/usr/libexec/PlistBuddy -c "Print :DailyRepositoryURL" Support/Info.plist)"
MINIMUM_SYSTEM="$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" Support/Info.plist)"

# sign_update comes with the Sparkle package, so `swift build` must have run.
SIGN_UPDATE=.build/artifacts/sparkle/Sparkle/bin/sign_update
# Prints: sparkle:edSignature="…" length="…"
SIGNATURE="$(printf '%s' "$SPARKLE_PRIVATE_KEY" | "$SIGN_UPDATE" --ed-key-file - "$ZIP")"

# The version's section of WHATS_NEW.md and the few before it, as everyone reads
# this same feed and may have skipped some. The app's update sheet reads them
# from <whatsNew>, with each line's icon, and shows the ones newer than itself.
# 1.0.12 and 1.0.13 show only the first. <description> is for versions up to
# 1.0.11, whose "Check for Updates" shows all of it in Sparkle's window.
NOTES="$(scripts/whats-new.sh recent-notes "$VERSION")"
DESCRIPTION=""
if [ -n "$NOTES" ]; then
    DESCRIPTION="<description sparkle:format=\"markdown\"><![CDATA[$NOTES]]></description>
      <whatsNew><![CDATA[$(scripts/whats-new.sh recent-lines "$VERSION")]]></whatsNew>"
fi

# Only the newest release is listed: the app only ever needs to know about that.
cat <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>$NAME</title>
    <item>
      <title>$NAME $VERSION</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$BUILD_NUMBER</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$MINIMUM_SYSTEM</sparkle:minimumSystemVersion>
      <sparkle:fullReleaseNotesLink>$REPOSITORY/releases/tag/v$VERSION</sparkle:fullReleaseNotesLink>
      $DESCRIPTION
      <enclosure url="$REPOSITORY/releases/download/v$VERSION/$(basename "$ZIP")" $SIGNATURE type="application/octet-stream"/>
    </item>
  </channel>
</rss>
XML
