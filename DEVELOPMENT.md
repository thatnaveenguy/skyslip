# Developing SkySlip

What users see is in the [README](README.md). This is how the app gets its news, and how to build, run and release it.

## How it works

<p align="center">
  <img src="docs/how-it-works.svg" width="100%" alt="A daily job picks the day's AI news around 8:45am IST and commits it to this repo, in daily/. A workflow checks it and publishes latest.json, a static file with the last 7 days, to GitHub Pages. SkySlip asks for it at launch, on wake or unlock, every 30 minutes (and every 5 minutes from 8:45am local while waiting for today's edition), sending the last ETag and getting back an empty 304 when nothing changed. Each edition releases at 9:00am local time on its date (or as soon as published East of India), pops once, and keeps the last copy for offline use.">
</p>

- **No API, no token, no server.** The feed is a static file on GitHub Pages ([skyslip.thecuriousengineer.dev/latest.json](https://skyslip.thecuriousengineer.dev/latest.json)), built from [daily/](daily). It holds the last 7 days, newest first. Each item has its headline, gist, @handle and links, and each section its colours, so the app has no copy of them. See [The Daily](#the-daily) for how a day gets there.
- **Cheap to poll, accurate in the morning.** SkySlip sends the last `ETag`, so an unchanged feed is an empty `304`. GitHub Pages can serve the same file under more than one `ETag` (its servers' file times can differ by a second or two), so it remembers up to 4 for the copy it has and sends them all. Once today's edition is fetched it checks every 30 minutes; while waiting for today's edition from 8:45am local onward (with an 8:50am catch-up) it checks every 5 minutes so fresh publishes land promptly. The last good copy is kept inside the app's sandbox container (`~/Library/Containers/com.nobodyme.daily/Data/Library/Application Support/com.nobodyme.daily/`) for offline use. Only `https://` feed and item URLs are accepted and opened.
- **Releases at 9:00 AM local time.** Each day's edition is held (pill, peek and expanded view) until `YYYY-MM-DD 09:00` in the reader's local timezone (`PopPolicy.releasedFeed`). West of India (and in India when published before 9am), today's edition drops right at 9:00 AM; East of India, it releases as soon as published. Before today's edition releases, hovering the notch shows *Yesterday* and the expanded view shows *Showing Monday* with a quiet *Tue · 9:00 AM* or *Tue · soon* cue. If nobody has touched the Mac for 5 minutes at 9:00 AM, the 12-second peek waits (re-checking every minute and on wake/unlock) rather than playing to an empty room.
- **Offers updates, quietly.** [Sparkle](https://sparkle-project.org) checks `appcast.xml` on the latest GitHub Release once a day (`SUFeedURL` in `Support/Info.plist`, a request of about 5 KB), and as soon as the feed names a newer version (`appVersion` in `latest.json`), so a release is noticed at the next feed check, with no polling of its own. Each version is looked for once that way (`UpdateAnnouncement`). A newer version puts an *Update* button in the open panel's top row, beside the bookmark. It opens a sheet with what's new since the installed version, skipped versions included, *Install Update*, *Later* (the button is back the next day) and *Skip This Version* (quiet until the next one), and nothing downloads until someone installs it (about 3.5 MB). With *Automatic Updates* ticked in the right-click menu there's no button: the update downloads in the background, and silently swaps and relaunches once the panel is collapsed and the Mac has been idle for 5 minutes or locked (falling back to install-on-quit). It's off for new installs, and stays on for anyone who had the app when every update was silent. Either way the EdDSA signature is checked against `SUPublicEDKey`, a check nobody asked for never opens a window, and the menu's *Check for Updates* turns into *Update to X* while one is waiting. Only copies in Applications update themselves, so builds run from `build/` are never replaced. The code is in `Sources/Daily/Updates.swift`, `UpdateDriver.swift` (what Sparkle shows, and where) and `UpdateViews.swift`, and in `Sources/DailyCore/UpdateOffer.swift` and `UpdateInstallPolicy.swift`.
- **What's new, when asked.** Automatic updates install without a word, so *What's New in SkySlip* in the right-click menu (and the menu bar icon's menu) is where people see what changed. It opens the panel with the notes over the day, in the view they last used, and Got it, × or Esc puts the day back as it was. Nothing shows by itself. The notes are [WHATS_NEW.md](WHATS_NEW.md), copied into the bundle by `scripts/bundle.sh` and read the first time the menu needs them: no network, no timers, nothing at launch. The app keeps one value, `lastSeenWhatsNew`, the version whose notes it last showed, and lists every version after it up to the one running, so someone who skipped updates sees them all, newest first, up to 10 lines and then a link to every release. With nothing new it shows the running version's notes again. A new install starts from its own version. See [What's new](#whats-new) for writing them.
- **Every shortcut, on ?.** ? in the open day, or *Keyboard Shortcuts* in the right-click menu (and the menu bar icon's), lists every key over the day, in a sheet like What's new's (`CoverSheet`). Esc, × or ? again puts it away, and the day's own keys wait meanwhile. In the search field ? just types. The list is `ShortcutList` in `Sources/DailyCore/ShortcutList.swift`: a key added to `NotchController` goes there too.
- **⌃ twice, from any app.** Tapping Control twice opens the day, or closes it (`ControlTwice` in `Sources/DailyCore/ControlTwice.swift`). It's on by default, and the switch is in the Keyboard Shortcuts sheet, as Dictation can use the same keys. Without a permission macOS tells the app only when a modifier key changes, never about other keys, so ⌃C twice looks the same as two taps. macOS's own count of key presses and clicks tells them apart, but it's brought up to date only every half second, so the day opens up to half a second after the second tap (`checkControlTaps` in `NotchController.swift`). A key pressed just before the taps can count against them, and then nothing opens. While it's on, each ⌘, ⇧, ⌥ or ⌃ pressed in any app wakes the app briefly: about 0.3 ms of CPU for each press or release, measured on a debug build. Switched off, nothing listens.
- **A check always ends.** `FeedDownload` (in `FeedClient.swift`) reads the reply in chunks and finishes or cancels its task every time, since a task left with an unread body stays in memory. A check ends within 60 seconds however slowly the reply trickles in (`FeedClient.deadline`), so it can't hold up the next one, a body past 2 MB is dropped as it downloads, and an error page isn't read.
- **Drag a story out.** A row in List, or a card in Cards, drags out as an ordinary `NSDraggingSession` (`Sources/Daily/DragOut.swift`), so it needs no entitlement. It carries one thing, plain text, the same text the item's Copy icon copies: the whole post (`Feed.Item.copyText`), a prompt card's included. Only a List prompt panel's icon carries just the prompt (`promptText`). So a drop lands as a paste would, in every app. Cards already drag up and down to page, so a card leaves sideways, or when a paging drag carries the pointer past the panel's edge (`DragIntent`). Every Copy icon is also a handle (`dragsOut` in `NotchViews.swift`): dragged in any direction it takes its item out carrying what it copies, and a click still copies. A List prompt's row and its panel's icon can both start the drag on the same event; the icon's text wins (`DragOut.replaceText`). The model keeps the session's source, so rebuilding the views (`renderToken`) can't end a drag, and keys and swipes go to the drag while it lasts. The panel only closes on a click outside, so it stays open through the drag and after the drop.
- **Search the news.** The search box is always at the top of List. A click on it, ⌘F or / in the open day or *Search the News* in the right-click menu opens the search; from Cards it switches to List first. Until then the box is only drawn, with no text field in it, so the day's keys (T, B, V, ? and ←/→) keep working. What's typed searches every day in the cached feed at once, and the bookmarks that have left it (`WeekSearch` in `Sources/DailyCore/WeekSearch.swift`): each word but the small ones ("for", "the") must be in the headline, gist or @handle, ignoring case, accents and hyphens. The closest match comes first, whichever day it's from (`SearchMatch`): the words together, then some of them side by side, then apart; whole words (or their plurals) before parts of words; the headline and @handle before the gist; and the newest among equals. When nothing matches as typed, each word that's nowhere in the news or bookmarks is compared with the words that are, and one wrong, missing, extra or swapped letter is forgiven (`TypoMatch` in `Sources/DailyCore/TypoMatch.swift`): "poteta" finds "poteto", and a line over the results says so. It tries at most three spellings, the likeliest first, and leaves alone words under four letters and any with digits. A search that finds something never runs it. What matched is tinted, and a bookmarked result keeps its filled bookmark lit without the pointer on it. *All sections* at the end of the field opens a menu of the feed's sections (`WeekSearch.sections`), to see only one: all of it until something is typed, then what matches in it. Choosing one opens the search too. Esc clears the section too. Even 30 days are only about 300 items, so it's a plain scan per keystroke, with no network, and nothing at all until someone types or picks a section. The text is folded for comparing once per search (`WeekSearch.Index`) and dropped as it ends. Results are List's own rows (`WeekSearchList`), each with its day over it, at most 20 until *Show more* (75 in Bookmarks; *Show more* doubles the page, and the arrow key for the next item loads more at the end), and keep ⌘1–⌘9, ↑/↓, ⌘C, ⌘D, drag out and the right-click menu; Return opens the one at the top. The field is a real `NSTextField` in the non-activating panel, so accents and input methods work and the app in front stays in front. While the search is open, `NotchController.consumeWhileSearching` sends typing (T, B, V, ?, / and ←/→ included) to the field, handles ⌘A/⌘X/⌘V/⌘Z itself as there's no Edit menu, and keeps Esc (back to the day, or with nothing typed and no section chosen, close it: `NotchModel.escapeSearch`), Return and the arrows. There's no type-to-search: the panel takes keys without the app being active, so stray typing meant for another app would start one. Closing the day, switching to Cards or going to another day ends the search. Opening a result closes the panel but keeps the search, so the next pull-down still has the results, to open more.
- **⌥ opens a post and keeps the panel.** Opening a post puts the panel away. With ⌥ held, by a click (on a card, a List row, a search result or a link), Space, ⌘1–⌘9 or Return in the search, it opens in the background instead (`NSWorkspace.OpenConfiguration.activates` is off) and the panel stays as it was, to open more. Some browsers, such as Brave, come to the front anyway: the panel floats over them and takes the keyboard back (`NotchController.keepKeysWhileOpening`). A held key opens its post once.
- **Bookmarks outlive the feed.** The bookmark beside Copy (on hover in List, where it stays on a bookmarked post, and always on a card), ⌘D or the right-click menu keeps a post, and does the reverse on one that's kept. The feed only holds recent days, so a bookmark is the whole post with its section's name and colours (`Bookmark` in `Sources/DailyCore/Bookmarks.swift`), known by its link. Adding fills the icon and removing drains it, and a bookmarked card has a ribbon at its top (`Sources/Daily/BookmarkLook.swift`). They're in one file, `bookmarks.json`, next to the cached feed: about half a kilobyte each, read when the day first opens, written when one changes, with no timer, no network and no sync. A file that can't be read is renamed (`bookmarks-unreadable-….json`), never written over, and a bookmark that can't be saved isn't shown as kept. The button at the end of the top row, B or *Bookmarks* in the right-click menu shows them: it's the search with its scope set to the bookmarks (`WeekSearch.Scope`), so whatever ends a search leaves it, and Esc goes back to the day in the view it was in. One removed there keeps its row, faded, with *Undo*, until then.
- **Hints that don't dawdle.** Resting on a button for 0.4 s says what it does (`hoverHint` in `Sources/Daily/HoverHint.swift`, instead of `.help`, whose wait can't be set in a supported way). While one hint is up, or for 0.3 s after, the next button's shows at once, without moving. A click, a key or a scroll puts it away. It's a small window of its own, so the panel's edge doesn't cut it off, and it watches the pointer only while that's on a button.
- **A card always holds its story.** A Cards poster is a fixed 420×490 and never scrolls, so a swipe anywhere on it pages. A story card keeps 28pt clear above and below the story. If the story doesn't fit that way at its own size (or its hook runs past 5 lines there), the type steps down, the headline faster than the hook, while the hook can stay at 14pt or more (`StoryType` in `Sources/DailyCore/StoryType.swift`, tried in order by a `ViewThatFits`). Only past that is the hook cut under a fade, with *Show full story* opening a sheet with the whole story, the @handle and every link (`StorySheetType`); a long prompt does the same with *Show full prompt*. A prompt card's headline steps down the same way (`PromptType.headlineSizes`), then its prompt is cut shorter than 7 lines, so *Show full prompt*, the @handle and Copy always stay on the card. The big number behind the card hides on a card that had to give way. The links row keeps to 2 lines on every card: the links that fit, then *+N more*, a menu of the rest (`LinkFold`); a link too long for a line is cut short with "…". The sizes are measured before the `ViewThatFits`, not inside its candidates: measuring lays out a hosting view, and SwiftUI aborts if that happens while it builds them. A card that fits pays for none of this: the first size tried is the one it always had.
- **List and Cards switch without the window moving.** The open panel is one size, room for List and Cards both (`NotchLayout.panelSize`), and only the black shape springs between them. Resizing a window while it's on screen, macOS can show it moved a frame before the content redrawn for it, and as the panel grows from the middle to stay under the notch, that read as the panel jumping sideways. Beside the Cards, the panel is see-through and lets clicks and scrolls through to what's under it (`passClicksOutsideShape`, from the pointer's real position, while the panel is open). Switching builds the new view hidden first and starts the spring on the run loop's next turn, once SwiftUI has drawn it (`NotchModel.switchView(to:)`), as building the List takes tens of milliseconds and would otherwise eat the spring's first frames. A block queued straight from the click isn't enough: it runs before SwiftUI's update. The drop of a story dragged out of the panel goes through beside the Cards too (`DragOut` reports where the drag is).
- **Sandboxed and nothing private.** The app runs inside the macOS App Sandbox (`Support/Daily.entitlements`) with only outbound network access (`network.client`) and Sparkle's updater XPC channels (`Installer.xpc`). Debug hooks, screen-capture helpers and `DAILY_*` overrides are compiled out of release builds (`#if DEBUG`). The notch panel is an ordinary borderless window placed over the notch, above the menu bar. Macs without a notch get the same pill at the top centre. If another app already occupies the physical notch at launch—or the user chooses *Move to Menu Bar* from the right-click menu—SkySlip switches to a monochrome menu bar status item (showing the unread count while unread) and anchors its peek and expanded views beneath it, tearing down its mouse-move monitors while idle. Re-opening the app from Spotlight or Applications opens the expanded view immediately. None of this needs Accessibility or Screen Recording permission.
- **Idle until the pointer reaches the notch.** With nothing showing, macOS watches the notch's edge for the app: a small, clear, click-through window over the hover zone (`HoverTrigger`), which draws nothing. The pointer coming in starts the mouse-move monitors, which show the pill once it rests there and stop a few moves after it's gone (`HoverWatch`). Before, they ran all day, and macOS woke the app for every pointer move anywhere on the Mac. Not every macOS version or display is known to report the pointer to such a window, so the app doesn't take it on trust: after launch, a wake, a screen change or a new edition, the monitors stay on until the pointer has come to the notch once and the window has said so too, and they come back if it ever misses a visit (`HoverProof`). The window only starts them: where the pointer really is decides the rest (`pointerReachedNotch` and `mouseMoved` in `NotchController.swift`).

The diagram is [docs/how-it-works.svg](docs/how-it-works.svg), plain SVG you can edit by hand. It follows the reader's light or dark mode.

## Build and run

Needs Xcode 16+ and macOS 14+.

```sh
git config core.hooksPath .githooks  # once per clone: blocks pushes to merged/closed PR branches
swift test                           # unit tests: feed decoding, paging through days, pop rules, ETag/304, colours
scripts/bundle.sh                    # build/SkySlip.app (for your Mac's chip, Apple silicon or Intel, ad-hoc signed; UNIVERSAL=1 builds both)
open build/SkySlip.app
```

Useful while developing (the `DAILY_*` hooks and `feedURL` overrides are `#if DEBUG` only, so bundle with `CONFIGURATION=debug scripts/bundle.sh` first, and point `DAILY_CAPTURE_DIR` inside the app's sandbox container):

```sh
# Build a debug bundle with test hooks enabled
CONFIGURATION=debug scripts/bundle.sh

# Read a local feed (inside the sandbox container) instead of the live one
open build/SkySlip.app --env DAILY_FEED_URL="file://$HOME/Library/Containers/com.nobodyme.daily/Data/tmp/latest.json"

# Forget what was read, so today pops again
open build/SkySlip.app --args --reset

# Render every state to PNGs (for checks and PR screenshots).
# List's states and the peek are rendered again at the smaller text sizes,
# ending in -text-medium and -text-small. 3a8-list-text-smallest and
# 3a9-list-text-largest show the tip that ⌘− at Small and ⌘+ at Large bring up.
.build/debug/Daily --snapshot /tmp/shots --feed Tests/DailyCoreTests/Fixtures/latest.json

# Re-shoot the README's notch animation (docs/notch-demo.svg) after a change to
# how the pill, peek, List or Cards look. It renders the frames with
# `--snapshot --demo` from one saved day (demo/feed.json), crops
# them and builds the SMIL SVG. Needs ffmpeg and node. keyframes.mjs draws a few
# moments of it in headless Chrome for a look, or for a PR's before and after.
demo/make.sh
node demo/keyframes.mjs docs/notch-demo.svg /tmp/keyframes.png

# Drive and capture the real running app (debug builds only, no Screen Recording needed)
scripts/launch-debug.sh live   # quits any running copy, launches build/SkySlip.app with its hooks on, and returns once it takes commands (no sleep needed)
scripts/debug.sh expand   # also: cards, list, next, prev, older, newer, today, collapse, hover, hide, menubar, notch, capture, refresh
scripts/debug.sh clock:2026-12-01T07:30:00+05:30   # pretend it's this time and re-evaluate the 9:00 AM release gate
scripts/debug.sh key:up   # real key presses (key:down, key:left, key:right, key:t, key:esc, key:space to open the card in front, key:return to open the search result at the top, key:cmd-plus and key:cmd-minus for List's text size, key:cmd-f or key:/ to search the news, key:b for the bookmarks, key:v to switch List and Cards, key:? for every shortcut, key:cmd-d to bookmark, and key:cmd-1 to key:cmd-9 to open a List item; opt- before a key holds ⌥ too, as in key:opt-space and key:opt-cmd-1, which keep the panel open; key:up and key:down step List an item at a time as they step Cards)
scripts/debug.sh cmd:down   # ⌘ pressed alone, as a modifier change: List's ⌘1–⌘9 badges show after a moment, and it captures them (cmd:up releases it)
scripts/debug.sh key-hold:up   # a held key: one press, then 12 repeats at 30 a second, captured halfway (key-hold:up,40 for more)
scripts/debug.sh burst:list   # run a command (here, switch to List) and capture the screen around the panel as fast as it can for 0.8 s, as burstNN-<frame>-<ms>.png: motion, frame by frame
scripts/debug.sh watch:list   # run a command and log every main-thread stall over 20 ms for 0.8 s ("main stalls: 0+34ms"), frames an animation would skip. Time with this, not burst:, whose captures cause stalls of their own
scripts/debug.sh swap-arrows   # the menu's "Natural Arrow Keys" toggle, which swaps what ↑ and ↓ do in Cards and List
scripts/debug.sh text:small   # the menu's List Text Size (also text:medium, text:large)
scripts/debug.sh click:215,190   # a real click, in points from the top-left of the black shape (also for drag:, menu@ and menu-click@; opt-click:215,190 holds ⌥, which keeps the panel open)
scripts/debug.sh drag:340,300,-120   # a real mouse drag on the card (negative is up)
scripts/debug.sh swipe:up   # one hard trackpad swipe with its momentum (also swipe:down, swipe:left and swipe:right for the day, swipe:flick, wheel:up, wheel:down)
scripts/debug.sh menu       # right-click, log and capture the menu, close it (also about, bug-url, windows, quit)
scripts/debug.sh "menu:List Text Size"   # the same, with that item's submenu open
scripts/debug.sh whats-new   # the menu's What's New in …, captured as whats-new.png
scripts/debug.sh shortcuts   # the menu's Keyboard Shortcuts, captured as shortcuts.png
scripts/debug.sh whats-new-seen:0.2.10   # pretend this Mac last read 0.2.10's notes (whats-new-seen:none forgets)
scripts/debug.sh menu@300,230   # right-click that point instead: a story's own menu (Open post, Copy, Share…); it logs the Share services
scripts/debug.sh "menu-click@236,515:Pricing"   # left-click that point (a card's "+N more"), capture the menu it opens and choose that item (↓ and Return)

# The Update button and its sheet, without a check or a real update: run from build/,
# Install does nothing. update:none takes it away
scripts/debug.sh update:9.9.9
scripts/debug.sh update

# Try updates from build/: DAILY_UPDATES=1 turns them on outside Applications,
# DAILY_UPDATE_FEED_URL reads another appcast (Sparkle needs http(s), not file://),
# and DAILY_UPDATE_IDLE_SECONDS shortens the idle wait before silent relaunch
open build/SkySlip.app --env DAILY_DEBUG=1 --env DAILY_CAPTURE_DIR="$HOME/Library/Containers/com.nobodyme.daily/Data/tmp/live" \
  --env DAILY_UPDATES=1 --env DAILY_UPDATE_FEED_URL=http://127.0.0.1:8000/appcast.xml \
  --env DAILY_UPDATE_IDLE_SECONDS=5
scripts/debug.sh check-updates   # the menu's Check for Updates, capturing Sparkle's windows
scripts/debug.sh quit            # quit like the menu does, so a downloaded update installs

# Redraw the app icon (Support/AppIcon.icns and docs/screenshots/icon.png) after changing scripts/make-icon.swift
scripts/make-icon.sh
```

In debug builds, you can also point the app at another feed (while it's quit) with `defaults write ~/Library/Containers/com.nobodyme.daily/Data/Library/Preferences/com.nobodyme.daily.plist feedURL <url>` (release builds always use the built-in HTTPS feed URL).

*Open at Login* is switched on at first launch when SkySlip runs from Applications. Builds run from `build/` leave your login items alone.

## The Daily

The news is in `daily/`, one JSON file per month. A bot adds a day each morning by pushing changes inside `daily/` directly to `main`, following [daily/AGENTS.md](daily/AGENTS.md) (it must only touch `daily/`). When a push lands on `main`, `.github/workflows/daily.yml` checks every day and pushes the built files to the `gh-pages` branch, which GitHub Pages serves at `skyslip.thecuriousengineer.dev`:

- `latest.json`, the last 7 days, for the app. It also names the app's latest release (`appVersion`), so this workflow runs again when the Release workflow finishes.
- `rss.xml`, the last 14 days, for feed readers.
- `index.html`, which sends a visitor to the product page, and `CNAME`, which holds the domain.

A day that fails the checks isn't published, so the last good feed stays up. None of this releases the app: `daily/` isn't among the paths in `.github/workflows/release.yml` that trigger a release.

```sh
node scripts/daily/build.mjs              # check every day
node scripts/daily/build.mjs /tmp/site    # and build the files
node --test scripts/daily/build.test.mjs
```

Versions up to 1.0.9 read `thecuriousengineer.dev/daily/latest.json`. A temporary workflow in the blog's repo copies `latest.json` there while they update to a newer version.

## What's new

[WHATS_NEW.md](WHATS_NEW.md) is the notes people read in the app and at the top of each GitHub release. They're for the people using the app: what changed for them and what to try. A PR adds its line under `## Next` when it adds something people will notice and can try, changes how something they use works, or makes the app faster or easier on the battery. Write a performance gain as what people feel: "List scrolls smoothly, even through a long day", not "fewer re-renders".

```md
## Next

- **Drag a story out.** Drag any row or card into Slack, Notes or Mail. It drops as the post's text. <!-- icon: hand.draw -->
```

- **One line per feature, not per PR.** A bold title of a few words, then a short sentence or two saying what it does and the key or gesture to use. Three PRs polishing one feature make one line. The first line of a version is its biggest change.
- **Write it as you'd tell a friend.** Start with what they can now do, not the feature's name or how it works. One action and one main key per sentence, and leave the other ways to do it to the Keyboard Shortcuts sheet. Name the less familiar keys: "Option (⌥)". "Hold Option (⌥) while you click a post", not "Hold ⌥ while you click, or with Space or ⌘1 to ⌘9".
- **Leave out everything else:** the README and docs, CI, releases, refactors, styling polish, and fixes most people never hit. If someone might not notice it, it doesn't go in. A version with no lines doesn't appear in the app.
- **The icon** is an [SF Symbol](https://developer.apple.com/sf-symbols/) name in the comment, which GitHub doesn't show. Without one the line gets `sparkles`.
- **Only that shape:** headings `## Next` or `## X.Y.Z`, newest first, and `- **Title.** text` lines under them, with `` `code` `` and **bold** inside the text. `swift test` reads the real file and fails on anything else, on a symbol macOS 14 doesn't have, or on a title over 40 or a line over 140 characters.

Before opening the release PR (`dev` into `main`), stamp the lines with the version they'll ship in, and commit that to `dev`:

```sh
scripts/whats-new.sh stamp   # "## Next" becomes "## <next version>", from scripts/next-version.sh
```

`scripts/whats-new.sh check` fails while `## Next` has lines; run it before the release PR, as nothing on GitHub does. The release puts the version's lines at the top of its notes. The appcast gets them with the versions before it, five in all, so people who skipped some see what those brought too. If a release ever goes out unstamped, it stamps its own build and warns. `scripts/whats-new.sh notes <version>` prints a version's lines as they go to GitHub.

## Releases

Pull requests run no app checks on GitHub, so test on a Mac before merging. The checks run on a merge to `main`, and a failure stops the release.

Every merge to `main` that touches what ships (`Sources/`, `Support/`, `Package.swift`, `Package.resolved`, `WHATS_NEW.md`, or the packaging scripts) publishes a new GitHub Release with a universal `SkySlip.app`, as a disk image and a zip, plus `install.sh` for the Terminal install (`curl -fsSL …/releases/latest/download/install.sh | sh`). Patch bumps by default; put `[minor]` or `[major]` in the PR title for bigger bumps. Releases are ad-hoc signed until Developer ID secrets are added. See [docs/RELEASING.md](docs/RELEASING.md).
