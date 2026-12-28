#!/bin/sh
# Packs build/<name>.app (made by scripts/bundle.sh) into a disk image people
# open and drag onto the Applications link inside it. <name> is CFBundleName in
# Support/Info.plist.
#
#   scripts/dmg.sh                    writes build/<name>.dmg
#   scripts/dmg.sh dist/<file>.dmg    writes it there
#   SIGN_IDENTITY="Developer ID Application: …" scripts/dmg.sh
#                                     also signs the image (then notarize it)
#
# Then it mounts the image and checks the app inside is whole and signed.
set -eu
cd "$(dirname "$0")/.."

NAME="$(/usr/libexec/PlistBuddy -c "Print :CFBundleName" Support/Info.plist)"
APP="build/$NAME.app"
OUT="${1:-build/$NAME.dmg}"
if [ ! -d "$APP" ]; then
    echo "dmg.sh: $APP is missing. Run scripts/bundle.sh first." >&2
    exit 1
fi
mkdir -p "$(dirname "$OUT")"

WORK="$(mktemp -d)"
MOUNT="$WORK/mount"
cleanup() {
    hdiutil detach "$MOUNT" -quiet 2>/dev/null || true
    rm -rf "$WORK"
}
trap cleanup EXIT

# What the window shows: the app and a link to drop it on.
STAGE="$WORK/stage"
mkdir -p "$STAGE"
# ditto, not cp: it keeps the symlinks and extended attributes the signature
# depends on.
ditto "$APP" "$STAGE/$NAME.app"
ln -s /Applications "$STAGE/Applications"

# UDZO is a compressed, read-only image. hdiutil on CI runners now and then
# fails with "Resource busy", so try a few times.
tries=0
until hdiutil create -quiet -volname "$NAME" -srcfolder "$STAGE" -format UDZO -ov "$OUT"; do
    tries=$((tries + 1))
    if [ "$tries" -ge 3 ]; then
        echo "dmg.sh: hdiutil create failed $tries times" >&2
        exit 1
    fi
    sleep 5
done

# Only a Developer ID signature means anything on a disk image. An ad-hoc one
# would not get it past Gatekeeper, so ad-hoc builds leave the image unsigned
# and rely on the app's own signature.
if [ -n "${SIGN_IDENTITY:-}" ]; then
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$OUT"
    codesign --verify --strict "$OUT"
fi

# Open it the way a person would and check what they get.
mkdir -p "$MOUNT"
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$MOUNT" "$OUT"
test -d "$MOUNT/$NAME.app"
test "$(readlink "$MOUNT/Applications")" = /Applications
codesign --verify --deep --strict "$MOUNT/$NAME.app"
hdiutil detach "$MOUNT" -quiet

echo "$OUT"
