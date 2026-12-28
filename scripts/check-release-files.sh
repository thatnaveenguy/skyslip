#!/bin/sh
# Checks what a release attaches next to its zip, before it's published: the
# install script, and the appcast installed copies read.
#
#   scripts/check-release-files.sh <zip> <install.sh>
#   SPARKLE_PRIVATE_KEY=… scripts/check-release-files.sh <zip> <install.sh> <appcast.xml>
#
# The key is the one that signed the zip (scripts/appcast.sh).
set -eu
cd "$(dirname "$0")/.."

ZIP="$1"
INSTALL="$2"
APPCAST="${3:-}"

fail() { echo "check-release-files.sh: $1" >&2; exit 1; }

# Valid sh, every placeholder filled in, and the checksum it checks the
# download against is the zip's.
sh -n "$INSTALL" || fail "$INSTALL isn't valid sh"
if grep -n '@[A-Z_]*@' "$INSTALL"; then fail "$INSTALL has a placeholder that wasn't filled in"; fi
grep -q "ZIP_SHA256='$(shasum -a 256 "$ZIP" | cut -d ' ' -f 1)'" "$INSTALL" || fail "$INSTALL has another zip's checksum"
# No variable runs straight into a non-ASCII character ("$VERSION…"): in a
# UTF-8 locale macOS sh reads that character as part of the name, and set -u
# stops the script on an "unbound variable". Write ${VERSION}.
perl -ne 'if (/\$[A-Za-z_]\w*[^\x00-\x7f]/) { print "$ARGV:$.: $_"; $bad = 1 } END { exit $bad }' "$INSTALL" ||
    fail "$INSTALL has a variable running into a non-ASCII character"

[ -n "$APPCAST" ] || exit 0

# Valid XML, and its signature is the zip's.
: "${SPARKLE_PRIVATE_KEY:?check-release-files.sh: SPARKLE_PRIVATE_KEY is not set}"
xmllint --noout "$APPCAST" || fail "$APPCAST isn't valid XML"
SIGNATURE="$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' "$APPCAST")"
[ -n "$SIGNATURE" ] || fail "$APPCAST has no signature"
# sign_update comes with the Sparkle package, so `swift build` must have run.
printf '%s' "$SPARKLE_PRIVATE_KEY" |
    .build/artifacts/sparkle/Sparkle/bin/sign_update --verify "$ZIP" "$SIGNATURE" --ed-key-file - ||
    fail "$APPCAST's signature doesn't match $ZIP"
