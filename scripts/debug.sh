#!/bin/sh
# Sends a test command to the app, launched with DAILY_DEBUG=1 (see DebugHooks.swift).
#   scripts/debug.sh expand|collapse|list|cards|next|prev|older|newer|today|hover|hide|menubar|notch|capture|refresh
#   scripts/debug.sh swap-arrows   (the menu's "Natural Arrow Keys" toggle, which swaps ↑ and ↓ in Cards and List)
#   scripts/debug.sh clock:<ISO 8601>   (pretend it's this time, for the 9:00 AM release gate)
#   scripts/debug.sh text:large|text:medium|text:small   (the menu's List Text Size)
#   scripts/debug.sh key:up|key:down|key:left|key:right|key:t|key:esc|key:return|key:space|key:cmd-plus|key:cmd-minus|key:cmd-f|key:cmd-1 … key:cmd-9|key:cmd-d|key:b
#   scripts/debug.sh focus   (logs the app in front, whether the panel is key, and whether the search field has the caret)
#   scripts/debug.sh cmd:down|cmd:up   (⌘ pressed alone, or released: List's ⌘1–⌘9 badges; cmd:down captures them)
#   scripts/debug.sh key-hold:up[,<repeats>]   (a held key: one press, then its repeats, 30 a second)
#   scripts/debug.sh burst:<command>   (runs the command and captures the panel's part of the screen as fast as it can for 0.8 s)
#   scripts/debug.sh watch:<command>   (runs the command and logs main-thread stalls over 20 ms for 0.8 s)
#   scripts/debug.sh click:<x>,<y>   (points from the black shape's top-left; opt-click:<x>,<y> holds ⌥)
#   scripts/debug.sh drag:<x>,<y>,<dy>[,<ms>]   (a mouse drag; negative dy is up)
#   scripts/debug.sh swipe:up|swipe:down|swipe:left|swipe:right|swipe:flick|wheel:up|wheel:down
#   scripts/debug.sh menu|menu:<item>|about|bug-url   (menu:<item> opens that item's submenu too)
#   scripts/debug.sh menu@<x>,<y>[:<item>]   (right-clicks that point, from the black shape's top-left: a story's own menu)
#   scripts/debug.sh menu-click@<x>,<y>[:<item>]   (left-clicks that point, for a menu a button opens such as "+3 more"; :<item> chooses that item with ↓ and Return)
#   scripts/debug.sh check-updates|windows|quit
#   scripts/debug.sh update:<version>|update|update:none   (pretend that version is ready, open its sheet, take it away)
#   scripts/debug.sh shortcuts   (the menu's Keyboard Shortcuts)
#   scripts/debug.sh whats-new   (the menu's What's New in …)
#   scripts/debug.sh whats-new-seen:<version>|whats-new-seen:none   (pretend this Mac last read that version's notes)
set -eu
# Compiled once and kept in .build: `swift -` compiled this again for every
# command, which took far longer than sending it. Built again when this file changes.
POST="$(dirname "$0")/../.build/debug-post"
if [ ! -x "$POST" ] || [ "$0" -nt "$POST" ]; then
    mkdir -p "$(dirname "$POST")"
    # Under its own name first, so two runs at once can't use half a file.
    swiftc -o "$POST.$$" - <<'SWIFT'
import Foundation
DistributedNotificationCenter.default().postNotificationName(
    Notification.Name("com.nobodyme.daily.debug"), object: CommandLine.arguments[1], userInfo: nil, deliverImmediately: true)
SWIFT
    mv -f "$POST.$$" "$POST"
fi
"$POST" "$1"
