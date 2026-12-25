#!/bin/sh
# Launches the debug bundle with its test hooks on, and returns once it takes
# commands, so there's nothing to sleep for:
#
#   CONFIGURATION=debug scripts/bundle.sh
#   scripts/launch-debug.sh <name>            captures and debug.log go to a fresh <name>
#                                             folder in the app's container, printed here
#   scripts/launch-debug.sh <name> --env DAILY_FEED_URL=…    anything more goes to `open`
#   scripts/debug.sh expand
#
# Quits any copy that's running first: two would both draw over the notch.
set -eu
cd "$(dirname "$0")/.."

NAME="${1:?usage: scripts/launch-debug.sh <name> [open options…]}"
shift
# The folder is emptied, so it has to be a plain name inside the container.
case "$NAME" in
    *[!A-Za-z0-9._-]* | .*) echo "launch-debug.sh: <name> is letters, digits, '.', '_' and '-', got '$NAME'" >&2; exit 2 ;;
esac
plist() { /usr/libexec/PlistBuddy -c "Print :$1" Support/Info.plist; }
APP="build/$(plist CFBundleName).app"
EXECUTABLE="$(plist CFBundleExecutable)"
DIR="$HOME/Library/Containers/$(plist CFBundleIdentifier)/Data/tmp/$NAME"
[ -d "$APP" ] || { echo "launch-debug.sh: no $APP. Run CONFIGURATION=debug scripts/bundle.sh" >&2; exit 1; }

# Runs a check every 50 ms until it passes, for up to 10 seconds.
wait_until() {
    tries=0
    until "$@"; do
        tries=$((tries + 1))
        [ "$tries" -lt 200 ] || return 1
        sleep 0.05
    done
}
is_gone() { ! pgrep -x "$EXECUTABLE" >/dev/null; }
# `focus` changes nothing in the app: it logs who has the keyboard.
answers() { scripts/debug.sh focus; grep -q ' focus front=' "$DIR/debug.log" 2>/dev/null; }

pkill -x "$EXECUTABLE" || true
wait_until is_gone || { echo "launch-debug.sh: the running copy didn't quit" >&2; exit 1; }
rm -rf "$DIR"
mkdir -p "$DIR"
open "$APP" --env DAILY_DEBUG=1 --env DAILY_CAPTURE_DIR="$DIR" "$@"
wait_until answers || { echo "launch-debug.sh: $APP doesn't answer. Is it a debug bundle?" >&2; exit 1; }
echo "$DIR"
