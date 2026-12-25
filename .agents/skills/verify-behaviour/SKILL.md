---
name: verify-behaviour
description: How to check SkySlip's behaviour in the real running app (hover, popping, timers, keys, clicks outside, menus). Use when a change affects behaviour rather than only looks, or when debugging how the running app acts.
---

# Verifying behaviour

Snapshots aren't enough for hover, popping, timers, menus or keys.

1. Build a debug bundle: `CONFIGURATION=debug scripts/bundle.sh`.
2. Launch it with `scripts/launch-debug.sh <dir>`. It quits any other copy first (two would both draw over the notch, and it has no Dock icon so it's not in Force Quit) and returns once the app takes commands, so don't `sleep` after it.
3. Its captures and `debug.log` are in the folder it prints, `~/Library/Containers/com.nobodyme.daily/Data/tmp/<dir>`.
4. Drive view, layout and key flows with `scripts/debug.sh` and read `<dir>/debug.log`, which logs every state change.
5. **For real pointer input (hover, clicks outside, right-click menus, sweeps):**
   - `scripts/debug.sh` (`NSApp.postEvent`) skips WindowServer, and `CGEvent.post` from *inside* `Daily` is silently dropped because `Daily` is App-Sandboxed and ad-hoc re-signed each build. Don't use either to judge WindowServer routing, global monitors, hover or menu tracking.
   - Instead, check from an external shell process whether this host has permission: `CGPreflightPostEventAccess()` and `AXIsProcessTrusted()`.
   - When true, drive the real pointer from a standalone Swift CLI using `CGEvent.post(tap: .cghidEventTap)` (locating `Daily`'s panel and pop-up menu windows with `CGWindowListCopyWindowInfo`). For continuous sweeps (e.g. menu tracking or 120 Hz trackpad cadence), use `QOS_CLASS_USER_INTERACTIVE` and `mach_wait_until`—`usleep` timer coalescing leaves gaps that mask starvation bugs.
   - If the shell doesn't have permission, ask me to grant it (or fall back to computer use, checking that it reproduces the bug on unfixed code first).
6. **Validate the harness before trusting a pass:**
   - Reproduce the bug with the fix off first (a same-binary A/B toggle is best). If the unfixed build looks fine, debug the harness before trusting the fix.
   - When an action silently does nothing, check `debug.log`, `CGSessionCopyCurrentDictionary()` (`CGSSessionScreenIsLocked`), `NSWorkspace.shared.frontmostApplication`, and `panel.isOnActiveSpace` before moving on.
7. When you're done, quit your debug copy and relaunch `/Applications/SkySlip.app` if installed, unless I ask you to leave your copy running.

More flags (local feed, forgetting what was read, updates) are in `DEVELOPMENT.md#build-and-run`.
