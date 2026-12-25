# SkySlip

A Mac app that shows the Daily AI news in the notch.

## Priorities

- It lives in the background all day, so keep it light: no work while idle, cheap polling (the feed is checked with an `ETag`, and an unchanged feed is an empty `304`). Warn me about any change that would cost CPU, memory, battery or network, and optimise for it without losing accuracy or reliability.
- It must work on Macs with a notch and without one (the pill sits at the top centre there), on macOS 14 and later, on Apple silicon and Intel.
- Quiet by design: each day's edition releases at 9:00 AM local time on its date (or as soon as published East of India), pops once a day, never over a full-screen app, and never takes focus from what people are doing.

## Names

- **SkySlip is only the packaging name**, and it may change. It's set once, in `CFBundleName` and `CFBundleDisplayName` in `Support/Info.plist`. `scripts/bundle.sh`, the workflows and the app (`Product.name`) read it from there. Never write the product name into code, scripts or workflows. To rename, change those two values, then find and replace the name in the Markdown files and `docs/how-it-works.svg`.
- Everything internal is called `Daily`: the `Daily` and `DailyCore` targets, the `Daily` binary, the bundle id `com.nobodyme.daily`, the `DAILY_*` environment variables.

## The blog

- The app's product page is https://thecuriousengineer.dev/products/skyslip/. It lives in the blog's own repo.
- The app, the README and that page describe the same thing, so they should agree: what the app does and promises, its wording, its views, keys and colours. When you work on anything they cover, compare them. If they've drifted, tell me what differs and suggest a change on whichever side is out of date, the blog included. Suggest blog changes rather than making them.

## The Daily

- The news is in `daily/`, one JSON file per month, written each morning by a bot that follows `daily/AGENTS.md` and pushes only `daily/` changes to `main` (which doesn't trigger a release). Pushing to `main` publishes it to GitHub Pages (`.github/workflows/daily.yml`): the app's feed, https://skyslip.thecuriousengineer.dev/latest.json, and https://skyslip.thecuriousengineer.dev/rss.xml.
- Versions up to 1.0.9 read https://thecuriousengineer.dev/daily/latest.json. A temporary workflow in the blog's repo copies `latest.json` there while they update, so a change to its shape must still work in them (`buildFeed` in `scripts/daily/build.mjs`).

## Docs

- `README.md` is for people using the app: what it does, installing it, using it. Its copy follows the product page. How it works inside, building, debugging and releasing go in `DEVELOPMENT.md`.

## Code

- Hover, clicks outside and timers follow the real pointer and real state, not SwiftUI view events. `NotchRootView` is rebuilt with `.id(renderToken)` after every change, and a rebuilt view reports `onHover(false)` with the pointer still on it. That made the pill flicker under a resting pointer.

## Verifying

- For anything visible, render every state with `.build/debug/Daily --snapshot <dir>` and look at the PNGs.
- Run one copy at a time (`pkill -x Daily` before launching yours; two copies both draw over the notch, and it has no Dock icon so it's not in Force Quit). When you're done, quit yours and relaunch `/Applications/SkySlip.app` if installed, unless I ask you to leave your copy running.

## Branches

- The app is released, so app work goes through `dev`: branch from the latest `dev` (local `dev` could be out of date, so pull it first). Never open a PR against `main` or push to `main`, unless I ask (the daily news bot is the exception, and touches only `daily/`). This is only for this repo: the blog's repo still takes its PRs on `main`.
- Things could be done in parallel: use a worktree unless I say otherwise.
