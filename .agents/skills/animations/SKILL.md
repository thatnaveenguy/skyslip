---
name: animations
description: Rules for SkySlip's demos (GIFs, videos and animated SVGs in its README, docs or PRs) and for the scripts and files that make them. Use whenever you make, change or check an animation or demo, or add a script, feed or other file for one.
---

# Animations for the README, docs and PRs

## Where demo files go

- **Everything that makes a demo goes in `demo/`**: its scripts, the feed or data it's shot from, and any other source. It's committed, so the next person can make the demo again rather than rebuild the tooling. Keep it out of `scripts/`, which is for building and releasing the app. Run demo scripts from the repo root, and document a new one next to `demo/make.sh` in DEVELOPMENT.md.
- **Small animations the README or docs embed go in `docs/`**, like `docs/notch-demo.svg`, under the size limit below.
- **Videos are never committed**: launch videos, a video for a feature, screen recordings, raw captures. Keep them outside the repo, in `content/videos`, next to the main checkout's folder (`code/`).

## Making them

- The README's notch animation, `docs/notch-demo.svg`, is built by `demo/make.sh` from the app's own renders. Re-run it, rather than editing the SVG, whenever the pill, peek, List or Cards look different (DEVELOPMENT.md has how).
- Animate an SVG with SMIL (`<animate>`) over plain SVG shapes and `<image>`s rather than making a GIF.
- Never wrap HTML in a `<foreignObject>`: WebKit draws that half blank or in the wrong place.
- Keep them small, under about 1 MB, and tell me the size: everything committed stays in the repo's history.
- They must work on a phone too, not only on desktop. Check them in the iPhone simulator's Safari (it's WebKit, like the GitHub app): open the page on GitHub, in light and dark, and watch the whole loop.
