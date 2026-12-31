#!/bin/sh
# Reads WHATS_NEW.md, the notes the app shows from its right-click menu
# ("What's New in …") and the top of each GitHub release.
#
#   scripts/whats-new.sh notes <version>   that version's lines as plain Markdown bullets,
#                                          without the icon comments (for GitHub)
#   scripts/whats-new.sh recent-notes <version>   that version's section and the ones before it, newest
#                                          first with their "## X.Y.Z" headings, 5 in all, for people
#                                          who skipped versions (Sparkle's own window)
#   scripts/whats-new.sh recent-lines <version>   the same with the comments, for the app's update sheet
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

# The newest 5 sections with lines, from version $1 down, with their headings.
recent() {
    awk -v version="$1" -v limit=5 '
        # Whether version a is newer than b, part by part: 1.0.10 is newer than 1.0.9.
        function newer(a, b,    x, y, i) {
            split(a, x, "."); split(b, y, ".")
            for (i = 1; i <= 3; i++) if (x[i] + 0 != y[i] + 0) return x[i] + 0 > y[i] + 0
            return 0
        }
        /^## / { heading = $0; inside = $2 ~ /^[0-9]/ && !newer($2, version); next }
        inside && /^- / {
            if (heading != "") {
                if (++count > limit) exit
                print (count > 1 ? "\n" : "") heading "\n"
                heading = ""
            }
            print
        }
    ' "$FILE"
}

strip_comments() {
    sed -e 's/[[:space:]]*<!--.*-->[[:space:]]*$//'
}

case "${1:-}" in
    notes)
        section "${2:?usage: whats-new.sh notes <version>}" | strip_comments
        ;;
    recent-notes)
        recent "${2:?usage: whats-new.sh recent-notes <version>}" | strip_comments
        ;;
    recent-lines)
        recent "${2:?usage: whats-new.sh recent-lines <version>}"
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
        echo "usage: whats-new.sh notes <version> | recent-notes <version> | recent-lines <version> | stamp [version] | check" >&2
        exit 2
        ;;
esac
