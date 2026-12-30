#!/bin/sh
# Rebuilds docs/notch-demo.svg, the animation at the top of the README, from
# the app's own renders, so it shows what people get when they install it.
#
#   demo/make.sh [feed]
#
# 1. Renders the animation's frames with `Daily --snapshot <dir> --demo`, from
#    feed.json by default: Thu 10 Dec 2026, kept here because the live feed
#    only has recent days. Two more come from a plain `--snapshot`: the first card
#    bookmarked, and Bookmarks.
# 2. Finds each frame's black notch panel (bbox.swift) and crops it.
# 3. Builds the SVG (svg.mjs): the crops as JPEGs, an animated clip for the
#    notch and a pointer, all driven by SMIL, so it plays in WebKit too.
#
# Needs ffmpeg and node. Then check it on a phone, as the animations skill says.
set -eu
cd "$(dirname "$0")/.."
HERE=demo
FEED=${1:-$HERE/feed.json}
WORK=$(mktemp -d "${TMPDIR:-/tmp}/notch-demo.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

swift build -q --product Daily
.build/debug/Daily --snapshot "$WORK/png" --feed "$FEED" --demo >/dev/null
.build/debug/Daily --snapshot "$WORK/all" --feed "$FEED" >/dev/null
cp "$WORK/all/8b-cards-bookmarked.png" "$WORK/png/card0-bookmarked.png"
cp "$WORK/all/8c-bookmarks.png" "$WORK/png/bookmarks.png"
swiftc -O -o "$WORK/bbox" "$HERE/bbox.swift"

mkdir -p "$WORK/crop"
"$WORK/bbox" "$WORK"/png/*.png | while read -r name x y w h; do
    ffmpeg -loglevel error -y -i "$WORK/png/$name" -vf "crop=$w:$h:$x:$y" "$WORK/crop/$name"
done

node "$HERE/svg.mjs" "$WORK/crop" "$FEED" docs/notch-demo.svg
