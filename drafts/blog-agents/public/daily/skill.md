---
name: daily-ai-news
description: Find, recall and summarise items from The Curious Engineer's Daily AI news (also shown in the SkySlip Mac app's notch). Use when someone asks "where did I read about…", "that AI thing I saw in the notch / in my morning news", "what's in today's Daily", "what did I miss this week", "today's prompts", or wants a source link for an AI story they half-remember.
---

# The Daily AI news

The Curious Engineer's Daily is a morning edition of AI news, curated by AI from posts on X: Top story, Builders, Model launches, Product launches, Business, and Prompts of the day. The SkySlip Mac app shows the same editions in the notch, so "I saw it in the notch" means it's here.

Everything is public, static JSON. No account, key or install. Only read; there is nothing to write.

## Where the data is

| What | URL |
| --- | --- |
| Last 7 days, newest first | https://thecuriousengineer.dev/daily/latest.json |
| Every month there is | https://thecuriousengineer.dev/daily/archive.json |
| One month's items, flat | https://thecuriousengineer.dev/daily/archive/YYYY-MM.json |
| A day's page, for people | https://thecuriousengineer.dev/daily/YYYY-MM-DD/ |

Each item has `title` (the headline, or the prompt itself), `gist` (one line on why it matters), `handle` (who posted it on X, without the @), `url` (the X post), `extras` (other links: repo, paper, write-up) and `kind` (`story` or `prompt`). In the archive each item also has `date`, `page` and `section`.

## Finding something half-remembered

1. Turn the description into a few keywords and likely synonyms. People remember the gist, not the headline: "the Chinese model that beat GPT at coding" may be titled with the model's name only.
2. Search `latest.json` first: most recalls are from this week.
3. Not there: read `archive.json`, then the month files, newest first, until something matches or the person's "about when" is passed. Match on `title`, `gist`, `handle` and `extras` labels.
4. Answer with the best match or two, each with the day (e.g. "Thu 10 Dec, Model launches"), the title, the source `url` and the day's `page`. If several fit, list them briefly and ask which one. If none do, say so; don't guess an item that isn't there.

## Other things people ask

- **Today's news:** `latest.json` → `days[0]`. Newest editions appear at 9:00 AM in the reader's time zone.
- **Catch up on a week or a topic:** gather from `latest.json` or the month files and summarise, linking each item.
- **Prompts of the day:** items with `kind: "prompt"`. The `title` is the full prompt, ready to copy or run if asked.

## Rules

- Link the source (`url`) for every item you mention. The gists are machine-written summaries of other people's posts: say so if it matters, and send people to the source for anything exact.
- Fetch only what you need: one month file is enough for most searches.
- Don't make up items, dates or links.
