#!/bin/sh
# Reads WHATS_NEW.md, the notes the app shows from its right-click menu
# ("What's New in …") and the top of each GitHub release.
#
#   scripts/whats-new.sh notes <version>   that version's lines as plain Markdown bullets,
#                                          without the icon comments (for GitHub and Sparkle's own window)
#   scripts/whats-new.sh lines <version>   the same lines with the comments, for the app's update sheet
#   scripts/whats-new.sh stamp [version]   renames "## Next" to "## <version>" and starts an empty
#                                          "## Next" above it. The version defaults to the next
#                                          release's (scripts/next-version.sh). Run it on dev
#                                          before opening the release PR.
#   scripts/whats-new.sh check             fails if "## Next" still has lines: a release PR
#                                          must stamp them first
set -eu
cd "$(dirname "$0")/.."
FILE=WHATS_NEW.md

# The "- " lines under "## <heading>", up to the next heading.
section() {
    awk -v heading="## $1" '
        /^## / { inside = ($0 == heading); next }
        inside && /^- / { print }
    ' "$FILE"
}

strip_comments() {
    sed -e 's/[[:space:]]*<!--.*-->[[:space:]]*$//'
}

case "${1:-}" in
    notes)
        section "${2:?usage: whats-new.sh notes <version>}" | strip_comments
        ;;
    lines)
        section "${2:?usage: whats-new.sh lines <version>}"
        ;;
    stamp)
        version="${2:-$(scripts/next-version.sh)}"
        if [ -z "$(section Next)" ]; then
            echo "whats-new.sh: nothing under ## Next to stamp" >&2
            exit 0
        fi
        if grep -qx "## $version" "$FILE"; then
            echo "whats-new.sh: $FILE already has ## $version; add the lines under ## Next to it by hand" >&2
            exit 1
        fi
        awk -v version="$version" '
            $0 == "## Next" && !done { print; print ""; print "## " version; done = 1; next }
            { print }
        ' "$FILE" > "$FILE.tmp"
        mv "$FILE.tmp" "$FILE"
        echo "whats-new.sh: ## Next is now ## $version" >&2
        ;;
    check)
        if [ -n "$(section Next)" ]; then
            echo "::error file=$FILE::## Next has lines. Run scripts/whats-new.sh stamp on dev and commit it before releasing, so the app and the release show them under their version." >&2
            exit 1
        fi
        ;;
    *)
        echo "usage: whats-new.sh notes <version> | lines <version> | stamp [version] | check" >&2
        exit 2
        ;;
esac
