// node --test scripts/daily/build.test.mjs
import assert from "node:assert/strict"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"
import test from "node:test"
import { buildFeed, buildRSS, FEED_DAYS, readDays, RSS_DAYS } from "./build.mjs"

const product = { name: "App", productPage: "https://example.com/app/" }

const story = (fields = {}) => ({
  headline: "Tool `/audit` & check > thresholds ]]> safely.",
  hook: "Costs drop with `harness-audit`.",
  body: "Internal notes.",
  links: [
    { label: "The post", url: "https://x.com/alice/status/123" },
    { label: "Same post", url: "https://twitter.com/alice/status/123" },
    { label: "Repo", url: "https://github.com/example/repo?a=1&b=2" },
  ],
  ...fields,
})
const prompt = {
  author: "Bob",
  prompt: "Line one\nwith `cmd`\n\nLine two <tag>",
  why: "Keeps agents concise.",
  links: [{ label: "Bob's post", url: "https://x.com/bob/status/456" }],
}
const day = (date, sections = [{ heading: "Top story", items: [story()] }]) => ({ date, sections })

function read(files) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "daily-"))
  for (const [name, data] of Object.entries(files)) {
    fs.writeFileSync(path.join(dir, name), typeof data === "string" ? data : JSON.stringify(data))
  }
  try {
    return readDays(dir)
  } finally {
    fs.rmSync(dir, { recursive: true })
  }
}

test("days come newest first across months", () => {
  const days = read({
    "2026-11.json": { days: [day("2026-11-29"), day("2026-11-30")] },
    "2026-12.json": { days: [day("2026-12-01")] },
  })
  assert.deepEqual(days.map(d => d.date), ["2026-12-01", "2026-11-30", "2026-11-29"])
})

test("a mistake in a day fails, naming where it is", () => {
  const fails = (data, message) => assert.throws(() => read({ "2026-12.json": data }), message)
  const withItem = item => ({ days: [day("2026-12-01", [{ heading: "Builders", items: [item] }])] })
  fails("{", /isn't valid JSON/)
  fails({ days: [] }, /"days" is not valid/)
  fails({ days: [null] }, /must be an object/)
  fails({ days: [day("2026-11-30")] }, /belongs in 2026-11\.json/)
  fails({ days: [day("2026-12-32")] }, /isn't a YYYY-MM-DD date/)
  fails({ days: [day("2026-12-01"), day("2026-12-01")] }, /appears twice/)
  fails({ days: [day("2026-12-01", [{ heading: "News", items: [story()] }])] }, /News: not one of/)
  fails({ days: [day("2026-12-01", [{ heading: "Builders", items: [] }])] }, /has no items/)
  fails({ days: [day("2026-12-01", [{ heading: "Prompts of the day", items: [prompt] }])] }, /has no stories/)
  fails(withItem(story({ tag: "x" })), /Builders, item 1: unknown field "tag"/)
  fails(withItem(story({ headline: undefined })), /"headline" is missing/)
  fails(withItem(story({ links: [{ label: "Site", url: "https://example.com" }] })), /needs an x\.com post link/)
  fails(withItem(story({ links: [{ label: "Site", url: "http://x.com/a/status/1" }] })), /"url" is not valid/)
  assert.throws(() => read({ "december.json": { days: [day("2026-12-01")] } }), /name month files/)
})

test("the feed has what every released version of the app needs", () => {
  // More days than the feed holds, newest first
  const days = Array.from({ length: FEED_DAYS + 5 }, (_, i) => day(new Date(Date.UTC(2026, 11, 31 - i)).toISOString().slice(0, 10)))
  days[0].sections.push({ heading: "Prompts of the day", items: [prompt] })
  const feed = buildFeed(days, product.productPage)
  assert.equal(feed.version, 1)
  assert.equal(feed.earlier, null)
  assert.deepEqual(feed.days.map(d => d.date), days.slice(0, FEED_DAYS).map(d => d.date))
  assert.ok(feed.days.every(d => d.url === product.productPage))
  const [top, prompts] = feed.days[0].sections
  assert.equal(top.accent, top.shades[0])
  assert.notEqual(prompts.accent, prompts.shades[0])
  assert.deepEqual(top.items[0], {
    kind: "story",
    title: story().headline,
    gist: story().hook,
    handle: "alice",
    url: "https://x.com/alice/status/123",
    extras: [{ label: "Repo", url: "https://github.com/example/repo?a=1&b=2" }],
  })
  assert.equal(prompts.items[0].kind, "prompt")
  assert.equal(prompts.items[0].title, prompt.prompt)
  assert.ok(!JSON.stringify(feed).includes("Internal notes"))
})

test("the feed names the app's latest release only when it knows it", () => {
  const build = version => buildFeed([day("2026-12-01")], product.productPage, version)
  assert.equal(build("1.0.12").appVersion, "1.0.12")
  for (const odd of [undefined, "", "v1.0.12", "1.0", "null"]) assert.ok(!("appVersion" in build(odd)))
})

test("the RSS feed is escaped, and carries each day whole", () => {
  const days = Array.from({ length: 16 }, (_, i) => day(`2026-12-${String(16 - i).padStart(2, "0")}`))
  days[0].sections.push({ heading: "Prompts of the day", items: [prompt] })
  const xml = buildRSS(days, product)
  assert.equal(xml.match(/<item>/g).length, RSS_DAYS)
  assert.ok(xml.includes("<title>App: Tool /audit &amp; check &gt; thresholds ]]&gt; safely — 16 Dec</title>"))
  assert.ok(xml.includes("<description>1 story, 1 prompt — Costs drop with harness-audit.</description>"))
  assert.ok(xml.includes('<guid isPermaLink="false">https://thecuriousengineer.dev/daily/2026-12-16/</guid>'))
  assert.ok(xml.includes("<pubDate>Wed, 16 Dec 2026 03:15:00 GMT</pubDate>"))
  assert.ok(xml.includes(escapeOnce("<p>Line one<br />with <code>cmd</code></p><p>Line two &lt;tag&gt;</p>")))
  assert.ok(!xml.includes("]]>"))
  assert.ok(!xml.includes("Internal notes"))
})

const escapeOnce = html => html.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
