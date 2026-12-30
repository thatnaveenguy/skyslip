---
name: release
description: How SkySlip releases and hotfixes work. Use when a release, a version bump, merging `dev` into `main`, or a fix that must ship before the rest of `dev` (a hotfix) comes up.
---

# Releasing

- Releasing is merging `dev` into `main`, and I decide when.
- Before the release PR into `main`, run `scripts/whats-new.sh stamp` on `dev`, then `scripts/whats-new.sh check`, `swift test` and `UNIVERSAL=1 scripts/bundle.sh` on a Mac with the latest `dev`. `UNIVERSAL=1` compiles for both Apple silicon and Intel; without it only that Mac's own chip is checked. GitHub checks nothing until the merge.
- If the Release workflow fails, nothing is published. Read why, then fix it on `dev` and merge again, or re-run it if GitHub never found a runner.
- Only merges to `main` that touch what ships (`Sources/`, `Support/`, `Package.swift`, `Package.resolved`, `WHATS_NEW.md`, or the packaging scripts in `scripts/`) publish a release.
- Merge `dev` into `main` with a merge commit, not a squash, so the two don't drift apart and the release still sees each PR's commit message.
- The version bump comes from the commits since the last tag: `[minor]` or `[major]` in a PR's title bumps it further. More in `DEVELOPMENT.md#releases`.

## Hotfixes

A fix that must ship before the rest of `dev` branches from `main` and goes to `main`. Then merge `main` back into `dev`.
