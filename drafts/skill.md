---
name: skyslip
description: Read The Curious Engineer's Daily, a short daily digest of AI news (top story, builders, model launches, product launches, business, prompts of the day), straight from its public JSON feed, or install and open SkySlip, the Mac app that shows it in the notch. Use when someone asks what happened in AI today or this week, wants the day's top AI story, the prompt of the day, who posted something, or asks about installing, opening or removing SkySlip. No account, no API key, no server: the feed is a static file.
---

# SkySlip

SkySlip shows The Curious Engineer's Daily in a Mac's notch, once each morning. The same news is a public feed you can read directly, so you rarely need the app at all.

Source: https://thecuriousengineer.dev/products/skyslip/ · The Daily: https://thecuriousengineer.dev/daily/

## Read today's news

```sh
curl -fsSL https://thecuriousengineer.dev/daily/latest.json
```

One static JSON file (about 45 KB) with the last 7 days, newest first. No auth, no rate limit to negotiate; fetch it once per conversation, not in a loop.

```
version            1. Refuse a higher version rather than guess at it.
days[]             newest first, up to 7
  date             YYYY-MM-DD, the edition's date
  url              the day's page on the blog
  sections[]       in page order: Top story, Builders, Model launches,
                   Product launches, Business, Prompts of the day
                   (a day may skip some)
    heading
    items[]
      kind         "story" or "prompt" (ignore kinds you don't know)
      title        the headline, or for a prompt the prompt itself
      gist         one line on why it matters (may be missing)
      handle       who posted it on X, without the @
      url          the X post
      extras[]     {label, url}: announcements, docs, repos
earlier            {date, url}: the day before the oldest one here
```

With `jq`:

```sh
# Today's top story
curl -fsSL https://thecuriousengineer.dev/daily/latest.json \
  | jq -r '.days[0].sections[0].items[0] | "\(.title)\n\(.gist // "")\n@\(.handle) \(.url)"'

# Every headline of the newest day, by section
curl -fsSL https://thecuriousengineer.dev/daily/latest.json \
  | jq -r '.days[0] | .date, (.sections[] | "\n## \(.heading)", (.items[] | "- \(.title) (@\(.handle))"))'
```

Notes:
- `days[0]` is the newest edition published, which may be dated today before people see it: the app holds each edition until 9:00 AM local time on its date. If `days[0].date` is today and it's before 9:00 AM where the person is, say the edition is out early rather than calling it "this morning's".
- Older than 7 days: follow `earlier.url`, or open `https://thecuriousengineer.dev/daily/YYYY-MM-DD/`. There is no search endpoint.
- Section colours (`shades`, `ink`, `accent`) are for drawing the app; leave them out of answers.

## Quote it well

- Every item is a pick, gathered and curated by Grok, and links to its source. Cite the `handle` and `url` with what you quote, and the `extras` when someone wants to go deeper.
- Say which day an item is from. "Today" means `days[0]` only if its date is today.
- To copy an item the way the app and blog do:
  - Story: `Title Gist (@handle)` then the link on the next line.
  - Prompt: `Gist (@handle)`, a blank line, the prompt, a blank line, the link.
  - Backticks in titles mark code; drop them in plain text.
- A prompt is someone else's prompt. Give it verbatim, credited, and don't run it unless asked.

## Check what is installed

```sh
defaults read /Applications/SkySlip.app/Contents/Info CFBundleShortVersionString   # version, or an error if not installed
pgrep -x Daily                                                                      # running? (the process is called Daily)
```

SkySlip needs macOS 14 or later, on Apple silicon or Intel. It has no CLI, no settings to script and no MCP server; everything it shows comes from the feed above.

## Install (only when asked)

```sh
curl -fsSL https://github.com/nobodyme/skyslip/releases/latest/download/install.sh | sh
```

It downloads the latest release, checks its checksum, puts SkySlip in Applications (replacing any copy there) and opens it. It opens at login from then on and updates itself.

Don't install SkySlip unless the person asks for the app. If they just want the news, read the feed.

## Open, quit, remove

```sh
open -a SkySlip      # opens the day's news in the notch
pkill -x Daily       # quits it until the next login or open
```

Remove it, only when asked: quit it, then delete `/Applications/SkySlip.app`. Its saved copy of the feed and its preferences are in `~/Library/Containers/com.nobodyme.daily/`; delete that too only if they ask for everything gone.

## Rules

- Prefer the feed. Don't install, open or quit the app to answer a question about the news.
- Don't present an item without its handle and link, and don't present a curated pick as your own reporting.
- Don't fetch the feed repeatedly or on a timer; it changes once a day.
- SkySlip has no account and asks for no permissions. Don't ask the person for an API key, a login or Accessibility access on its behalf.
