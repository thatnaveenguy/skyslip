---
name: raise-pr
description: Checklist for opening, updating and finishing a SkySlip pull request. Use before you commit for a PR, run `gh pr create` or `gh pr edit`, push to a PR branch, or clean up after a PR merges.
---

# Raising a PR

## Before opening it

- `swift test` passes and `scripts/bundle.sh` builds and signs the app.
- For anything visible, render every state with `.build/debug/Daily --snapshot <dir>` and look at the PNGs. For behaviour, follow the `verify-behaviour` skill.

## The PR

- Open it against `dev`: `gh pr create --base dev`. Never against `main`, unless I ask.
- When it changes what the app looks like, include before and after screenshots (render both with `--snapshot`).
- Upload screenshots with `gh pr create` or `gh pr edit <n>` and `--attach <file>` (gh 2.99 or later). Reference each one as `![Before](./before.png)` in the `--body-file`, and gh rewrites the link to the uploaded copy (Markdown only, not `<img src>`).
- For side-by-side screenshots at a fixed width, read the uploaded URLs back with `gh pr view <n> --json body -q .body`, put them in a `<table>` of `<img src="<url>" width="300">`, and run `gh pr edit <n> --body-file <file>` again.
- Never commit screenshots to a branch (such as `pr-assets/*`) to host them.
- Put `[minor]` or `[major]` in the title for a bigger version bump; the release reads every commit since the last tag.
- Never push to a branch whose PR is merged or closed; commits pushed there never reach `dev`. The `.githooks/pre-push` git hook blocks it (enable once per clone with `git config core.hooksPath .githooks`). Branch from the latest `dev`, cherry-pick, and open a new PR.

## What's New

When the PR adds something people will notice and can try, add its line under `## Next` in `WHATS_NEW.md` (how: `DEVELOPMENT.md#whats-new`), and suggest an SF Symbol for it.

- The notes are user-facing only: say what changed for them and what to try.
- Speed and battery gains go in, written as what people feel.
- Never docs, README, CI, refactors, polish or small fixes people may not notice.
- One line per feature: a follow-up PR edits the line rather than adding another.

## After it merges

- Check `gh pr view` before deleting a branch or worktree; `git branch --merged` can be wrong.
- Quit your debug copy (relaunching `/Applications/SkySlip.app` if installed, unless I asked to keep yours running), and remove the worktree once `gh pr view` says merged.
