// node demo/svg.mjs <crop dir> <feed.json> <out.svg>
// Builds the README's notch animation (docs/notch-demo.svg) as a plain SVG: an
// animated clip for the notch, one <image> per state and a pointer, all driven
// by SMIL <animate>, so it plays in WebKit too. (Never HTML in a <foreignObject>:
// WebKit draws that half blank.) make.sh runs it.
//
// <crop dir> holds each state's notch panel from `Daily --snapshot --demo`,
// cropped, at 2x: pill, peek, list, card0… and sheet (the first prompt's full
// prompt), with card0-bookmarked and bookmarks from a plain `--snapshot`. Their
// sizes set the notch's. The story: the pill, the peek, a click on See all,
// List, a click on Cards, a click on the first card's bookmark, ↓ to the next
// card, ↓ held through the day to its first prompt, a click on Show full
// prompt, and one on the bookmark in the top row, for the Bookmarks.
import { execFileSync } from "node:child_process"
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"

const [dir, feedPath, out] = process.argv.slice(2)
// Every size is the app's own, in points, times S: the List (680 pt wide) fits 440 px.
const S = 440 / 680
const MB = 32 * S // the notch's height, and the stand-in menu bar's
const W = 632, H = 448, CX = 316, DUR = 23.6, FPS = 25

// A crop's size in points: its PNG's width and height (from the header), at 2x.
const points = name => {
  const png = readFileSync(join(dir, name + ".png"))
  return [png.readUInt32BE(16) / 2, png.readUInt32BE(20) / 2]
}
const scaled = (name, radius) => [...points(name).map(v => v * S), radius * S]
const sizes = {
  notch: [185 * S, MB, 8 * S], // the MacBook's notch itself
  pill: scaled("pill", 13),
  peek: scaled("peek", 26),
  list: scaled("list", 31),
  cards: scaled("card0", 31),
}
const kindOf = name => (name.startsWith("card") || name === "sheet" ? "cards" : name === "bookmarks" ? "list" : name)

// The cards ↓ flicks past on its way to the day's first prompt.
const feed = JSON.parse(readFileSync(feedPath, "utf8"))
const first = feed.days[0].sections.flatMap(s => s.items).findIndex(item => item.kind === "prompt")
if (first < 3) throw new Error("the day needs a prompt, after at least 3 stories")
const flick = Array.from({ length: first - 2 }, (_, i) => "card" + (i + 2))
const names = ["pill", "peek", "list", "card0", "card1", ...flick, "card" + first, "sheet", "bookmarks"]

// What bookmarking the first card changes on it: the ribbon that drops in from
// its top edge, and the icon that fills. Only those pieces of
// card0-bookmarked go in the file, over card0. Boxes in points: [x, y, width, height].
const CARD_TOP = 78 // the notch, and the row with List | Cards
const changed = (() => {
  const [w, h] = points("card0").map(v => v * 2)
  if (points("card0-bookmarked").join() !== points("card0").join()) throw new Error("card0 and card0-bookmarked differ in size")
  const grey = name => execFileSync("ffmpeg", ["-loglevel", "error", "-i", join(dir, name + ".png"), "-f", "rawvideo", "-pix_fmt", "gray", "-"], { maxBuffer: 1 << 26 })
  const before = grey("card0"), after = grey("card0-bookmarked")
  const box = (top, bottom) => {
    let x0 = w, y0 = h, x1 = -1, y1 = -1
    for (let y = top * 2; y < bottom * 2; y++) for (let x = 0; x < w; x++) if (Math.abs(before[y * w + x] - after[y * w + x]) > 12) {
      x0 = Math.min(x0, x); x1 = Math.max(x1, x); y0 = Math.min(y0, y); y1 = Math.max(y1, y)
    }
    return x1 < 0 ? null : [x0 / 2, y0 / 2, (x1 - x0 + 1) / 2, (y1 - y0 + 1) / 2]
  }
  const ribbon = box(CARD_TOP, CARD_TOP + 60), icon = box(CARD_TOP + 60, h / 2)
  if (box(0, CARD_TOP) || !ribbon || !icon || ribbon[2] > 40 || icon[2] > 40 || icon[3] > 40)
    throw new Error(`bookmarking changes more, or less, than a ribbon and an icon: ${JSON.stringify([ribbon, icon])}`)
  const around = ([x, y, w, h], m) => [Math.floor(x) - m, Math.floor(y) - m, Math.ceil(w) + 2 * m, Math.ceil(h) + 2 * m]
  const [x, , width, height] = around(ribbon, 2)
  return { ribbon: [x, CARD_TOP, width, height], icon: around(icon, 2) }
})()

const clamp = x => Math.max(0, Math.min(1, x))
const easeOut = x => 1 - Math.pow(1 - clamp(x), 4)
const easeInOut = x => { x = clamp(x); return x < 0.5 ? 8 * x ** 4 : 1 - Math.pow(-2 * x + 2, 4) / 2 }
const lerp = (a, b, k) => a + (b - a) * k
const ramp = (t, start, dur) => easeOut((t - start) / dur)

const shape = [[0, "notch"], [1.2, "pill"], [3.6, "peek"], [6.3, "list"], [8.8, "cards"], [18.75, "list"], [21.9, "notch"]]
const GROW = 0.75
// Which picture shows in the notch, and from when: [start, name]
const MARK = 10.4, FLICK = 13.3, STEP = 0.13
const shows = [
  [1.45, "pill"], [3.95, "peek"], [6.55, "list"], [9.05, "card0"], [12.0, "card1"],
  ...flick.map((name, i) => [FLICK + i * STEP, name]),
  [FLICK + flick.length * STEP, "card" + first], [15.8, "sheet"], [19.0, "bookmarks"],
]
const HIDE_ALL = 21.85
// The pointer: [time, x, y] stops, it travels between them. It clicks See all
// (28.6 pt above the peek's bottom), Cards, the first card's bookmark, the
// prompt card's Show full prompt, which sits at (228, 291) while Cards keeps
// its layout, the bookmark at the end of the top row, and last outside the notch.
const SEE_ALL = Math.round((points("peek")[1] - 28.6) * S)
const onCards = (x, y) => [CX - sizes.cards[0] / 2 + x * S, y * S]
const ICON = onCards(changed.icon[0] + changed.icon[2] / 2, changed.icon[1] + changed.icon[3] * 0.7)
const ASIDE = [ICON[0] + 12, ICON[1] + 16] // off the icon, to see it filled
const BOOKMARKS = onCards(points("card0")[0] - 24 - 6, 53)
const path = [
  [4.6, 560, 440], [5.8, 458, SEE_ALL], [6.2, 458, SEE_ALL], [7.4, 330, 35], [9.2, 330, 35], [10.1, ...ICON],
  [10.75, ...ICON], [11.15, ...ASIDE], [14.4, ...ASIDE], [15.2, 228, 291], [17.4, 228, 291], [18.3, ...BOOKMARKS], [20.4, ...BOOKMARKS], [21.4, 62, 402], [23, 62, 402],
]
const clicks = [6.05, 8.65, MARK - 0.05, 15.55, 18.55, 21.65]

function state(t) {
  const s = {}
  let from = sizes.notch, to = sizes.notch, k = 1
  for (let i = 0; i < shape.length; i++) if (t >= shape[i][0]) {
    from = i ? sizes[shape[i - 1][1]] : sizes.notch
    to = sizes[shape[i][1]]
    k = ramp(t, shape[i][0], GROW)
  }
  ;[s.w, s.h, s.r] = from.map((v, j) => lerp(v, to[j], k))
  for (const n of names) { s["o_" + n] = 0; s["y_" + n] = 0 }
  let current = -1
  for (let i = 0; i < shows.length; i++) if (t >= shows[i][0]) current = i
  if (current >= 0 && t < HIDE_ALL + 0.2) {
    const [start, name] = shows[current]
    const quick = flick.includes(name)
    const fade = quick ? 0.08 : name.startsWith("card") || name === "sheet" ? 0.22 : 0.3
    const out = t >= HIDE_ALL ? 1 - ramp(t, HIDE_ALL, 0.15) : 1
    const kin = ramp(t, start, fade)
    if (current > 0) s["o_" + shows[current - 1][1]] = (1 - kin) * out
    s["o_" + name] = kin * out
    if (name.startsWith("card") && name !== "card0") s["y_" + name] = (1 - kin) * 10 * S
  }
  // The app's own drop takes 0.34 s
  s.mark = t >= MARK ? s.o_card0 : 0
  s.ribbon = -(1 - easeOut((t - MARK) / 0.45)) * changed.ribbon[3] * S
  let x = path[0][1], y = path[0][2]
  for (let i = 1; i < path.length; i++) {
    const [t0, x0, y0] = path[i - 1], [t1, x1, y1] = path[i]
    if (t >= t0 && t <= t1) { const e = easeInOut((t - t0) / (t1 - t0)); x = lerp(x0, x1, e); y = lerp(y0, y1, e) }
    else if (t > t1) { x = x1; y = y1 }
  }
  s.px = x; s.py = y
  s.po = ramp(t, path[0][0], 0.3) * (1 - ramp(t, 22.4, 0.4))
  s.ro = 0; s.rs = 0.3
  for (const c of clicks) if (t >= c && t < c + 0.45) { const q = (t - c) / 0.45; s.ro = 0.55 * (1 - q); s.rs = 0.3 + 1.1 * easeOut(q) }
  return s
}

// Sample every frame, then keep only the keyframes needed to redraw each value
// within `eps` by straight lines between them.
const frames = []
for (let f = 0; f <= Math.round(DUR * FPS); f++) frames.push(state(Math.min(f / FPS, DUR - 1e-6)))
frames[frames.length - 1] = frames[0] // seamless loop
const times = frames.map((_, i) => i / (frames.length - 1))

function keys(get, eps) {
  const v = frames.map(get)
  const kept = [0]
  let k = 0
  for (let i = 1; i < v.length - 1; i++) {
    // can we skip i? every point between k and i+1 must sit on the line k→i+1
    let ok = true
    for (let j = k + 1; j <= i; j++) {
      const p = lerp(v[k], v[i + 1], (times[j] - times[k]) / (times[i + 1] - times[k]))
      if (Math.abs(p - v[j]) > eps) { ok = false; break }
    }
    if (!ok) { kept.push(i); k = i }
  }
  kept.push(v.length - 1)
  return kept.map(i => [times[i], v[i]])
}
const fmt = (x, d) => { const s = x.toFixed(d).replace(/\.?0+$/, ""); return s === "-0" ? "0" : s }
const kt = ks => ks.map(([t]) => fmt(t, 4)).join(";")
const anim = (attr, ks, d = 2) => {
  const values = ks.map(([, v]) => fmt(v, d))
  if (values.every(v => v === values[0])) return { static: values[0], el: "" }
  return { static: values[0], el: `<animate attributeName="${attr}" dur="${DUR}s" repeatCount="indefinite" keyTimes="${kt(ks)}" values="${values.join(";")}"/>` }
}
const animT = (type, ks, map) =>
  `<animateTransform attributeName="transform" type="${type}" dur="${DUR}s" repeatCount="indefinite" keyTimes="${kt(ks)}" values="${ks.map(([, v]) => map(v)).join(";")}"/>`

// The notch: a rect whose top edge sits R above the screen, so only its bottom corners show rounded.
const R = 30
const notchX = anim("x", keys(s => CX - s.w / 2, 0.15))
const notchW = anim("width", keys(s => s.w, 0.15))
const notchH = anim("height", keys(s => s.h + R, 0.15))
const notchR = anim("rx", keys(s => s.r, 0.1))
const notchRy = anim("ry", keys(s => s.r, 0.1))

// Each crop as a JPEG at the SVG's 2x. The flick's cards show for a moment
// each, so they're at half that and lower quality.
const jpgDir = mkdtempSync(join(tmpdir(), "notch-demo-"))
const piece = (name, [x, y, w, h]) => {
  const file = join(jpgDir, "piece.jpg")
  execFileSync("ffmpeg", ["-loglevel", "error", "-y", "-i", join(dir, name + ".png"),
    "-vf", `crop=${w * 2}:${h * 2}:${x * 2}:${y * 2}`, "-q:v", "2", file])
  return readFileSync(file).toString("base64")
}
const jpeg = name => {
  const quick = flick.includes(name)
  const width = Math.round(points(name)[0] * 2 * S / (quick ? 2 : 1))
  const file = join(jpgDir, name + ".jpg")
  execFileSync("ffmpeg", ["-loglevel", "error", "-y", "-i", join(dir, name + ".png"),
    "-vf", `scale=${width}:-1:flags=lanczos`, "-q:v", quick ? "8" : "6", file])
  return readFileSync(file)
}

const font = `-apple-system, BlinkMacSystemFont, 'Segoe UI', Helvetica, Arial, sans-serif`
let images = ""
let clips = ""
for (const n of names) {
  const [w, h] = sizes[kindOf(n)]
  const r = { pill: 12, peek: 24, list: 28, cards: 28 }[kindOf(n)] * S * 1.15
  const x = CX - w / 2
  const id = "c" + kindOf(n)
  if (!clips.includes(`id="${id}"`)) clips += `<clipPath id="${id}"><rect x="${fmt(x, 2)}" y="${-R}" width="${fmt(w, 2)}" height="${fmt(h + R, 2)}" rx="${fmt(r, 2)}"/></clipPath>`
  const data = jpeg(n).toString("base64")
  const o = anim("opacity", keys(s => s["o_" + n], 0.004), 3)
  const yk = keys(s => s["y_" + n], 0.05)
  const moves = yk.some(([, v]) => Math.abs(v) > 0.01)
  images += `<g clip-path="url(#${id})"><image x="${fmt(x, 2)}" y="0" width="${fmt(w, 2)}" height="${fmt(h, 2)}" preserveAspectRatio="none" opacity="${o.static}" xlink:href="data:image/jpeg;base64,${data}">${o.el}${moves ? animT("translate", yk, v => "0 " + fmt(v, 2)) : ""}</image></g>`
  if (n === "card0") {
    const mark = anim("opacity", keys(s => s.mark, 0.004), 3)
    const drop = animT("translate", keys(s => s.ribbon, 0.05), v => "0 " + fmt(v, 2))
    const place = ([px, py, pw, ph]) => `x="${fmt(x + px * S, 2)}" y="${fmt(py * S, 2)}" width="${fmt(pw * S, 2)}" height="${fmt(ph * S, 2)}"`
    const image = (box, move) => `<image ${place(box)} preserveAspectRatio="none" xlink:href="data:image/jpeg;base64,${piece("card0-bookmarked", box)}">${move}</image>`
    clips += `<clipPath id="ribbon"><rect ${place(changed.ribbon)}/></clipPath>`
    images += `<g opacity="${mark.static}">${mark.el}${image(changed.icon, "")}<g clip-path="url(#ribbon)">${image(changed.ribbon, drop)}</g></g>`
  }
}

// Pointer position needs x and y at the same keyTimes: union of both.
const pkx = keys(s => s.px, 0.1), pky = keys(s => s.py, 0.1)
const pTimes = [...new Set([...pkx, ...pky].map(([t]) => t))].sort((a, b) => a - b)
const pointerMove = animT("translate", pTimes.map(t => [t, frames[Math.round(t * (frames.length - 1))]]), f => fmt(f.px - 1, 1) + " " + fmt(f.py - 1, 1))
const po = anim("opacity", keys(s => s.po, 0.004), 3)
const ro = anim("opacity", keys(s => s.ro, 0.004), 3)
const rs = keys(s => s.rs, 0.01)

const svg = `<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="${W}" height="${H}" viewBox="0 0 ${W} ${H}">
<title>A MacBook's notch growing small wings with the day's section colours and a count, dropping down with the top story, then opening the day as a list, switching to cards, bookmarking the first, flicking through to a prompt card, opening its full prompt, and finding the bookmarked story in Bookmarks</title>
<defs><linearGradient id="bg" x1="0.41" y1="0" x2="0.59" y2="1"><stop offset="0" stop-color="#1c2633"/><stop offset="1" stop-color="#2a3747"/></linearGradient>
<clipPath id="notch"><rect x="${notchX.static}" y="${-R}" width="${notchW.static}" height="${notchH.static}" rx="${notchR.static}" ry="${notchRy.static}">${notchX.el}${notchW.el}${notchH.el}${notchR.el}${notchRy.el}</rect></clipPath>${clips}</defs>
<rect width="${W}" height="${H}" fill="url(#bg)"/>
<rect width="${W}" height="${fmt(MB, 2)}" fill="#000" fill-opacity="0.25"/>
<g font-family="${font}" font-size="10.5" font-weight="500" fill="#aab4c0"><text x="14" y="14">File&#8194;Edit&#8194;View</text><text x="618" y="14" text-anchor="end">Thu 9:41</text></g>
<g clip-path="url(#notch)"><rect width="${W}" height="${H}" fill="#000"/>${images}</g>
<g opacity="${po.static}">${po.el}${pointerMove}<g transform="translate(1 1)"><circle r="11" fill="#fff" fill-opacity="0.9" opacity="${ro.static}">${ro.el}${animT("scale", rs, v => fmt(v, 3))}</circle></g><path d="M1 1 L1 17.5 L5 13.6 L7.9 20.2 L10.6 19 L7.8 12.6 L13.2 12.6 Z" fill="#000" stroke="#fff" stroke-width="1.4" stroke-linejoin="round"/></g>
</svg>
`
writeFileSync(out, svg)
rmSync(jpgDir, { recursive: true })
console.log(`${out}: ${(svg.length / 1024).toFixed(0)} KB`)
