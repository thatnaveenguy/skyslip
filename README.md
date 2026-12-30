<p align="center">
  <img src="docs/screenshots/icon.png" width="96" alt="SkySlip app icon: a dark screen with the notch at the top and four coloured squares under it">
</p>

<h1 align="center">SkySlip</h1>

<p align="center"><b>Your morning AI news, dropped from the top of the screen.</b><br>
<sub><img src="docs/sections/top-story.svg" width="10" height="10" alt=""> Top story&nbsp;&nbsp;&nbsp;<img src="docs/sections/builders.svg" width="10" height="10" alt=""> Builders&nbsp;&nbsp;&nbsp;<img src="docs/sections/model-launches.svg" width="10" height="10" alt=""> Model launches&nbsp;&nbsp;&nbsp;<img src="docs/sections/product-launches.svg" width="10" height="10" alt=""> Product launches&nbsp;&nbsp;&nbsp;<img src="docs/sections/business.svg" width="10" height="10" alt=""> Business&nbsp;&nbsp;&nbsp;<img src="docs/sections/prompts.svg" width="10" height="10" alt=""> Prompts</sub></p>


<p align="center">
  <img src="docs/notch-demo.svg" width="632" alt="A MacBook's notch growing small wings with the day's section colours and a count, dropping down with the top story, then opening the day as a list, switching to cards, bookmarking the first, flicking through to a prompt card, opening its full prompt, and finding the bookmarked story in Bookmarks">
</p>

<div align="center">
<details>
<summary><b>Watch the full video</b></summary>

https://github.com/user-attachments/assets/7083bf37-7429-4e5b-b630-56eca99e4662

</details>
</div>
</br>

- **Never in your way.** It shows up once each morning with the top story and hides with one click (*Hide for today*).
- **Nothing to set up.** No account, no settings, no API key and no permissions to grant. It opens at login and works offline, from the last day it fetched.
- **Bookmarks.** Bookmark a post and find it long after its week.
- **Curated by AI.** Each morning's picks are gathered and curated by Grok, with every item linking straight to the source.

## Install

You need macOS 14 or later, on Apple silicon or Intel. In Terminal, run:

```sh
curl -fsSL https://github.com/thatnaveenguy/skyslip/releases/latest/download/install.sh | sh
```

It downloads the latest release, checks it against its checksum, puts SkySlip in **Applications** (replacing any copy already there) and opens it.

## RSS

Not on a Mac, or prefer a feed reader? The same news is at [skyslip.thecuriousengineer.dev/rss.xml](https://skyslip.thecuriousengineer.dev/rss.xml).

## Development

How the app gets its news, and how to build, run and release it, is in [DEVELOPMENT.md](DEVELOPMENT.md).
