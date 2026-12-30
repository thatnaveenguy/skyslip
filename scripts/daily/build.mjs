// Checks the Daily's data (daily/YYYY-MM.json) and builds what the app and feed
// readers fetch from it. Plain Node, nothing to install.
//
//   node scripts/daily/build.mjs          checks every day
//   node scripts/daily/build.mjs <dir>    also writes the site into <dir>:
//     latest.json   the last 30 days, which the app polls, and $APP_VERSION, the
//                   app's latest release, when it's set
//     rss.xml       the last 14 days, for feed readers
//     index.html    sends a visitor on to the product page
//     CNAME, .nojekyll   for GitHub Pages
//
// daily/AGENTS.md is the contract for whoever writes the days.
import fs from "node:fs"
import path from "node:path"
import { fileURLToPath } from "node:url"

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..")

/** Where GitHub Pages serves <dir>. The app has it too: `Preferences.defaultFeedURL`. */
export const HOST = "skyslip.thecuriousengineer.dev"
/** How many days the app can page back through. */
export const FEED_DAYS = 30
export const RSS_DAYS = 14

export const PROMPTS = "Prompts of the day"

/**
 * The sections, in the order they appear. Each has four shades (base, lighter,
 * deeper, then palest or deepest; Cards cycles a long section through them), the
 * text colour that reads on all of them at 4.5:1 or more, and an accent for small
 * marks where the base shade would be lost: Prompts' near-black teal, as a dot.
 */
export const SECTIONS = {
  "Top story": { shades: ["#2C47D8", "#4C63DE", "#2339AD", "#1B2C86"], ink: "#FFFFFF" },
  Builders: { shades: ["#F06A24", "#F59A5C", "#F06A24", "#FBBF8A"], ink: "#1E0D03" },
  "Model launches": { shades: ["#5D2E86", "#754D98", "#4A256B", "#3A1D53"], ink: "#FFFFFF" },
  "Product launches": { shades: ["#F3C53A", "#F7D675", "#DBB134", "#F9E29D"], ink: "#231A00" },
  Business: { shades: ["#34475E", "#526376", "#2A394B", "#202C3A"], ink: "#FFFFFF" },
  [PROMPTS]: { shades: ["#102625", "#102726", "#0E2020", "#0D1C1C"], ink: "#FFFFFF", accent: "#0F766E" },
}

/** An X post's URL: the first group is the handle, the second the post's id. */
const X_POST = /^https:\/\/(?:x|twitter)\.com\/([A-Za-z0-9_]+)\/status\/(\d+)/

// MARK: Checks

const isText = value => typeof value === "string" && value.length > 0
const isString = value => typeof value === "string"
const isHTTPS = value => {
  try {
    const url = new URL(value)
    return value.startsWith("https://") && !url.username && !url.password
  } catch {
    return false
  }
}

const STORY = { headline: [isText, true], hook: [isString], body: [isString], links: [Array.isArray, true] }
const PROMPT = {
  author: [isText, true],
  name: [isString],
  credit: [isString],
  likes: [value => Number.isInteger(value) && value >= 0],
  setup: [isString],
  prompt: [isText, true],
  why: [isString],
  links: [Array.isArray, true],
}

/** Fails on a field that's missing, wrong, or not in `fields` (a typo would otherwise vanish). */
function checkFields(value, fields, where) {
  if (value === null || typeof value !== "object" || Array.isArray(value)) throw new Error(`${where}: must be an object`)
  for (const key of Object.keys(value)) {
    if (!Object.hasOwn(fields, key)) throw new Error(`${where}: unknown field "${key}"`)
  }
  for (const [key, [valid, required]] of Object.entries(fields)) {
    if (value[key] === undefined ? required : !valid(value[key])) {
      throw new Error(`${where}: "${key}" is ${value[key] === undefined ? "missing" : "not valid"}`)
    }
  }
}

function checkDay(day, month, where) {
  checkFields(day, { date: [isText, true], source: [isString], sections: [Array.isArray, true] }, where)
  const at = new Date(`${day.date}T12:00:00Z`)
  if (!/^\d{4}-\d{2}-\d{2}$/.test(day.date) || Number.isNaN(at.valueOf()) || at.toISOString().slice(0, 10) !== day.date) {
    throw new Error(`${where}: "${day.date}" isn't a YYYY-MM-DD date`)
  }
  if (!day.date.startsWith(`${month}-`)) throw new Error(`${where}: belongs in ${day.date.slice(0, 7)}.json`)

  const seen = new Set()
  for (const section of day.sections) {
    checkFields(section, { heading: [isText, true], items: [Array.isArray, true] }, `${where}, a section`)
    const { heading, items } = section
    const here = `${where}, ${heading}`
    if (!Object.hasOwn(SECTIONS, heading)) throw new Error(`${here}: not one of ${Object.keys(SECTIONS).join(", ")}`)
    if (seen.has(heading)) throw new Error(`${here}: appears twice`)
    seen.add(heading)
    if (items.length === 0) throw new Error(`${here}: has no items, so leave the section out`)
    items.forEach((item, i) => {
      const spot = `${here}, item ${i + 1}`
      checkFields(item, heading === PROMPTS ? PROMPT : STORY, spot)
      for (const link of item.links) {
        checkFields(link, { label: [isText, true], url: [isHTTPS, true] }, `${spot}, a link`)
      }
      if (!item.links.some(link => X_POST.test(link.url))) {
        throw new Error(`${spot}: needs an x.com post link (https://x.com/<user>/status/<id>)`)
      }
    })
  }
  if (![...seen].some(heading => heading !== PROMPTS)) throw new Error(`${where}: has no stories`)
}

/** Every day in `dir`, checked, newest first. */
export function readDays(dir) {
  const days = []
  for (const file of fs.readdirSync(dir).filter(name => name.endsWith(".json"))) {
    const month = file.slice(0, -5)
    if (!/^\d{4}-\d{2}$/.test(month)) throw new Error(`${file}: name month files YYYY-MM.json`)
    let data
    try {
      data = JSON.parse(fs.readFileSync(path.join(dir, file), "utf8"))
    } catch (error) {
      throw new Error(`${file}: isn't valid JSON (${error.message})`)
    }
    checkFields(data, { days: [value => Array.isArray(value) && value.length > 0, true] }, file)
    for (const day of data.days) {
      checkDay(day, month, `${file}, ${day?.date}`)
      if (days.some(other => other.date === day.date)) throw new Error(`${file}, ${day.date}: appears twice`)
      days.push(day)
    }
  }
  if (days.length === 0) throw new Error(`${dir}: no days`)
  return days.sort((a, b) => b.date.localeCompare(a.date))
}

// MARK: The app's feed

/** An item as people see it. The first X post is what it opens; its other links follow the @handle. */
function entry(item) {
  const post = item.links.find(link => X_POST.test(link.url))
  const [, handle, id] = post.url.match(X_POST)
  const extras = item.links.filter(link => link !== post && link.url.match(X_POST)?.[2] !== id)
  const isPrompt = "prompt" in item
  return {
    kind: isPrompt ? "prompt" : "story",
    title: isPrompt ? item.prompt : item.headline,
    gist: isPrompt ? item.why : item.hook,
    handle,
    url: post.url,
    extras,
  }
}

/**
 * latest.json. Add fields freely; bump `version` only for a change that would
 * break a reader. Versions up to 1.0.9 refuse a day without a `url`, which its
 * title opens, and they read `earlier` as the day before these on the blog. The
 * blog has no days any more, so `url` is the product page and `earlier` is null.
 * `appVersion` tells the app there's an update, so only name a version people can
 * already download. Left out when it isn't X.Y.Z: the news never waits for it.
 */
export function buildFeed(days, productPage, appVersion) {
  return {
    version: 1,
    ...(/^\d+\.\d+\.\d+$/.test(appVersion ?? "") && { appVersion }),
    days: days.slice(0, FEED_DAYS).map(day => ({
      date: day.date,
      url: productPage,
      sections: day.sections.map(({ heading, items }) => {
        const { shades, ink, accent = shades[0] } = SECTIONS[heading]
        return { heading, shades, ink, accent, items: items.map(entry) }
      }),
    })),
    earlier: null,
  }
}

// MARK: RSS

const escape = text =>
  text
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;")

/** Splits on `backticks`, the one formatting the Daily allows: odd parts are code. */
const codeSpans = text => text.split(/`([^`]+)`/)
const plain = text => codeSpans(text).join("")
const inline = text => codeSpans(text).map((part, i) => (i % 2 ? `<code>${escape(part)}</code>` : escape(part))).join("")

/** Cut to `length` without splitting a word. */
function prune(text, length) {
  if (text.length <= length) return text
  return `${text.slice(0, length + 1).replace(/\s+\S*$/, "").slice(0, length).replace(/[\s.,;:]+$/, "")}…`
}

function itemHTML(item) {
  const link = (url, label) => `<a href="${escape(url)}">${label}</a>`
  const extras = item.extras.map(extra => ` · ${link(extra.url, escape(extra.label))}`).join("")
  const source = `<small>${link(item.url, `@${escape(item.handle)}`)}${extras}</small>`
  const strong = text => link(item.url, `<strong>${inline(text)}</strong>`)
  if (item.kind === "story") {
    return `<li><p>${strong(item.title)}${item.gist ? ` ${inline(item.gist)}` : ""}<br />${source}</p></li>`
  }
  const paragraphs = item.title
    .replace(/\r\n?/g, "\n")
    .split(/\n\s*\n/)
    .map(paragraph => `<p>${inline(paragraph.trim()).replace(/\n/g, "<br />")}</p>`)
  return `<li><p>${item.gist ? `${strong(item.gist)}<br />` : ""}${source}</p><blockquote>${paragraphs.join("")}</blockquote></li>`
}

const count = (n, one, many) => (n ? `${n} ${n === 1 ? one : many}` : "")

function rssItem(day, name) {
  const sections = day.sections.map(({ heading, items }) => ({ heading, items: items.map(entry) }))
  const items = sections.flatMap(section => section.items)
  const stories = items.filter(item => item.kind === "story")
  const [lead] = stories
  const date = new Intl.DateTimeFormat("en-GB", { timeZone: "UTC", day: "numeric", month: "short" }).format(
    new Date(`${day.date}T12:00:00Z`),
  )
  const counts = [count(stories.length, "story", "stories"), count(items.length - stories.length, "prompt", "prompts")]
  const summary = `${counts.filter(Boolean).join(", ")} — ${plain(lead.gist || lead.title)}`
  // Section names are <h4>: most readers draw that at body size in bold, like a label.
  const content = sections.map(s => `<h4>${escape(s.heading)}</h4><ul>${s.items.map(itemHTML).join("")}</ul>`).join("")
  return [
    "<item>",
    `<title>${escape(`${name}: ${plain(lead.title).trim().replace(/\.$/, "")} — ${date}`)}</title>`,
    `<link>${escape(lead.url)}</link>`,
    // The day's old page on the blog. It's only an id now, kept so people who
    // subscribed there don't get the last two weeks again as new.
    `<guid isPermaLink="false">https://thecuriousengineer.dev/daily/${day.date}/</guid>`,
    `<description>${escape(prune(summary, 280))}</description>`,
    // Around when a day is published, 8:45 AM IST
    `<pubDate>${new Date(`${day.date}T08:45:00+05:30`).toUTCString()}</pubDate>`,
    `<content:encoded>${escape(content)}</content:encoded>`,
    "</item>",
  ].join("")
}

export function buildRSS(days, { name, productPage }) {
  return [
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/" xmlns:atom="http://www.w3.org/2005/Atom"><channel>',
    `<title>${escape(name)}</title>`,
    "<description>Daily AI news, curated by AI from X each morning.</description>",
    `<link>${escape(productPage)}</link>`,
    `<atom:link href="https://${HOST}/rss.xml" rel="self" type="application/rss+xml"/>`,
    "<language>en</language>",
    ...days.slice(0, RSS_DAYS).map(day => rssItem(day, name)),
    "</channel></rss>\n",
  ].join("")
}

// MARK: The site

/** The product's name and page, from Info.plist, the one place they're set. */
export function readProduct() {
  const plist = fs.readFileSync(path.join(ROOT, "Support/Info.plist"), "utf8")
  const value = key => {
    const match = plist.match(new RegExp(`<key>${key}</key>\\s*<string>([^<]+)</string>`))
    if (!match) throw new Error(`Support/Info.plist: no ${key}`)
    return match[1]
  }
  return { name: value("CFBundleName"), productPage: value("DailyProductPageURL") }
}

export function writeSite(out, days, product, appVersion) {
  const page = escape(product.productPage)
  const files = {
    "latest.json": JSON.stringify(buildFeed(days, product.productPage, appVersion)),
    "rss.xml": buildRSS(days, product),
    "index.html":
      `<!doctype html><html lang="en"><meta charset="utf-8"><title>${escape(product.name)}</title>` +
      `<meta http-equiv="refresh" content="0; url=${page}"><link rel="canonical" href="${page}">` +
      `<a href="${page}">${escape(product.name)}</a></html>\n`,
    CNAME: `${HOST}\n`,
    ".nojekyll": "",
  }
  fs.mkdirSync(out, { recursive: true })
  for (const [name, text] of Object.entries(files)) fs.writeFileSync(path.join(out, name), text)
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    const days = readDays(path.join(ROOT, "daily"))
    console.log(`${days.length} days are fine, the newest ${days[0].date}`)
    const out = process.argv[2]
    if (out) writeSite(path.resolve(out), days, readProduct(), process.env.APP_VERSION)
  } catch (error) {
    console.error(process.env.GITHUB_ACTIONS ? `::error::${error.message}` : error.message)
    process.exit(1)
  }
}
