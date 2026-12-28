---
name: raise-pr
description: Checklist for opening, updating and finishing a SkySlip pull request. Use before you commit for a PR, run `gh pr create` or `gh pr edit`, push to a PR branch, or clean up after a PR merges.
---

# Raising a PR

## Before opening it

- `swift test` passes and `scripts/bundle.sh` builds and signs the app, on a Mac. GitHub doesn't check pull requests: it first builds the app on a merge to `main`, as it releases. If you couldn't run them, say so at the top of the PR. Don't start the CI workflow by hand unless I ask.
- If you changed `scripts/next-version.sh` or `scripts/whats-new.sh`, `scripts/check-scripts.sh` passes.
- For anything visible, render every state with `.build/debug/Daily --snapshot <dir>` and look at the PNGs. For behaviour, follow the `verify-behaviour` skill.

## The PR

- Open it against `dev`: `gh pr create --base dev`. Never against `main`, unless I ask.
- When it changes what the app looks like, include before and after screenshots (render both with `--snapshot`).
- Upload screenshots with `gh pr create` or `gh pr edit <n>` and `--attach <file>` (gh 2.99 or later). Reference each one as `![Before](./before.png)` in the `--body-file`, and gh rewrites the link to the uploaded copy (Markdown only, not `<img src>`). `--attach` doesn't work from a cloud session, so run the upload on my Mac. Don't commit the images instead.
- For side-by-side screenshots at a fixed width, read the uploaded URLs back with `gh pr view <n> --json body -q .body`, put them in a `<table>` of `<img src="<url>" width="300">`, and run `gh pr edit <n> --body-file <file>` again.
- Put `[minor]` or `[major]` in the title for a bigger version bump; the release reads every commit since the last tag.
- Never push to a branch whose PR is merged or closed; commits pushed there never reach `dev`. The `.githooks/pre-push` git hook blocks it (enable once per clone with `git config core.hooksPath .githooks`). Branch from the latest `dev`, cherry-pick, and open a new PR.

## What's New

When the PR adds something people will notice and can try, or that makes it feel faster or easier on the battery, add its line under `## Next` in `WHATS_NEW.md` (how: `DEVELOPMENT.md#whats-new`), and suggest an SF Symbol for it.

## After it merges

- Check `gh pr view` before deleting a branch or worktree; `git branch --merged` can be wrong.
- Quit your debug copy (relaunching `/Applications/SkySlip.app` if installed, unless I asked to keep yours running), and remove the worktree once `gh pr view` says merged.
