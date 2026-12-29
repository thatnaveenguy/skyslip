#!/bin/sh
# Checks the scripts a release gets its version and notes from:
# scripts/next-version.sh and scripts/whats-new.sh. Takes about a second, and
# works in a temporary folder, so it changes nothing here.
#
#   scripts/check-scripts.sh
set -eux
cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# next-version.sh
test "$(printf '' | scripts/next-version.sh next patch)" = 0.1.0
test "$(printf 'v0.1.9\nv0.1.10\n' | scripts/next-version.sh next patch)" = 0.1.11
test "$(printf 'v0.9.4\n' | scripts/next-version.sh next minor)" = 0.10.0
test "$(printf 'v0.9.4\n' | scripts/next-version.sh next major)" = 1.0.0
test "$(echo 'Add a pane [minor] (#3)' | scripts/next-version.sh bump)" = minor
# A marker counts in a commit's title or a merged PR's, not in a description.
REPO="$WORK/next-version"
mkdir -p "$REPO/scripts"
cp scripts/next-version.sh "$REPO/scripts/"
git init -q "$REPO"
commit() { git -C "$REPO" -c user.name=ci -c user.email=ci@localhost -c commit.gpgsign=false commit -q --allow-empty "$@"; }
commit -m 'First'
git -C "$REPO" -c tag.gpgsign=false tag v0.9.4
commit -m 'Merge pull request #1 from a/b' -m 'Fix a typo' -m 'Not a [major] change'
commit -m 'Tidy up' -m 'Not a [major] change either'
test "$("$REPO/scripts/next-version.sh")" = 0.9.5
commit -m 'Merge pull request #2 from a/c' -m 'Add a pane [minor]'
test "$("$REPO/scripts/next-version.sh")" = 0.10.0

# whats-new.sh
NOTES="$WORK/whats-new"
mkdir -p "$NOTES/scripts"
cp scripts/whats-new.sh scripts/next-version.sh "$NOTES/scripts/"
printf '# x\n\n## Next\n\n- **A.** b. <!-- icon: star -->\n\n## 0.1.0\n\n- **C.** d.\n' > "$NOTES/WHATS_NEW.md"
if "$NOTES/scripts/whats-new.sh" check 2>/dev/null; then
    echo "check-scripts.sh: whats-new.sh check passed with lines under ## Next" >&2
    exit 1
fi
"$NOTES/scripts/whats-new.sh" stamp 0.2.0
"$NOTES/scripts/whats-new.sh" check
test "$("$NOTES/scripts/whats-new.sh" notes 0.2.0)" = '- **A.** b.'
test "$("$NOTES/scripts/whats-new.sh" lines 0.2.0)" = '- **A.** b. <!-- icon: star -->'
test "$("$NOTES/scripts/whats-new.sh" notes 0.1.0)" = '- **C.** d.'
