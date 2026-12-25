#!/bin/sh
# Redraws the app icon from scripts/make-icon.swift:
#   Support/AppIcon.icns      the icon scripts/bundle.sh puts in the app
#   docs/screenshots/icon.png the README's copy
# Both are committed, so building the app doesn't need this. Run it after
# changing the drawing.
set -eu
cd "$(dirname "$0")/.."

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
swift scripts/make-icon.swift "$TMP/AppIcon.iconset"
iconutil -c icns "$TMP/AppIcon.iconset" -o Support/AppIcon.icns
swift scripts/make-icon.swift --png docs/screenshots/icon.png 256
echo Support/AppIcon.icns
echo docs/screenshots/icon.png
