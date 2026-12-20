// node demo/svg.mjs <crop dir> <feed.json> <out.svg>
// Builds the README's notch animation (docs/notch-demo.svg) as a plain SVG: an
// animated clip for the notch, one <image> per state and a pointer, all driven
// by SMIL <animate>, so it plays in WebKit too. (Never HTML in a <foreignObject>:
// WebKit draws that half blank.) make.sh runs it.
//
// <crop dir> holds each state's notch panel from `Daily --snapshot --demo`,
// cropped, at 2x: pill, peek, list, card0… and sheet (the first prompt's full
// prompt). Their sizes set the notch's. The story: the pill, the peek, a click
// on See all, List, a click on Cards, ↓ to the next card, ↓ held through the
// day to its first prompt, and a click on Show full prompt.
import { execFileSync } from "node:child_process"
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"

const [dir, feedPath, out] = process.argv.slice(2)
// Every size is the app's own, in points, times S: the List (680 pt wide) fits 440 px.
const S = 440 / 680
const MB = 32 * S // the notch's height, and the stand-in menu bar's
const W = 632, H = 448, CX = 316, DUR = 21.5, FPS = 25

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
const kindOf = name => (name.startsWith("card") || name === "sheet" ? "cards" : name)

// The cards ↓ flicks past on its way to the day's first prompt.
const feed = JSON.parse(readFileSync(feedPath, "utf8"))
const first = feed.days[0].sections.flatMap(s => s.items).findIndex(item => item.kind === "prompt")
if (first < 3) throw new Error("the day needs a prompt, after at least 3 stories")
const flick = Array.from({ length: first - 2 }, (_, i) => "card" + (i + 2))
const names = ["pill", "peek", "list", "card0", "card1", ...flick, "card" + first, "sheet"]

const clamp = x => Math.max(0, Math.min(1, x))
const easeOut = x => 1 - Math.pow(1 - clamp(x), 4)
const easeInOut = x => { x = clamp(x); return x < 0.5 ? 8 * x ** 4 : 1 - Math.pow(-2 * x + 2, 4) / 2 }
const lerp = (a, b, k) => a + (b - a) * k
const ramp = (t, start, dur, ease = easeOut) => ease((t - start) / dur)

const shape = [[0, "notch"], [1.2, "pill"], [3.6, "peek"], [6.3, "list"], [8.8, "cards"], [19.3, "notch"]]
const GROW = 0.75
// Which picture shows in the notch, and from when: [start, name]
const FLICK = 12.3, STEP = 0.13
const shows = [
  [1.45, "pill"], [3.95, "peek"], [6.55, "list"], [9.05, "card0"], [10.9, "card1"],
  ...flick.map((name, i) => [FLICK + i * STEP, name]),
  [FLICK + flick.length * STEP, "card" + first], [15.0, "sheet"],
]
const HIDE_ALL = 19.25
// The pointer: [time, x, y] stops, it travels between them. It clicks See all
// (28.6 pt above the peek's bottom), Cards, and the prompt card's Show full
// prompt, which sits at (228, 291) while Cards keeps its layout.
const SEE_ALL = Math.round((points("peek")[1] - 28.6) * S)
const path = [
  [4.6, 560, 440], [5.8, 458, SEE_ALL], [6.2, 458, SEE_ALL], [7.4, 330, 35], [8.6, 330, 35], [10.6, 330, 35],
  [13.6, 330, 35], [14.4, 228, 291], [14.9, 228, 291], [17.6, 228, 291], [18.8, 95, 402], [20.4, 95, 402],
]
const clicks = [6.05, 8.65, 14.75, 19.05]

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
  let x = path[0][1], y = path[0][2]
  for (let i = 1; i < path.length; i++) {
    const [t0, x0, y0] = path[i - 1], [t1, x1, y1] = path[i]
    if (t >= t0 && t <= t1) { const e = easeInOut((t - t0) / (t1 - t0)); x = lerp(x0, x1, e); y = lerp(y0, y1, e) }
    else if (t > t1) { x = x1; y = y1 }
  }
  s.px = x; s.py = y
  s.po = ramp(t, path[0][0], 0.3) * (1 - ramp(t, 19.9, 0.4))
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
const anim = (attr, ks, d = 2, map = v => fmt(v, d)) => {
  if (ks.every(([, v]) => map(v) === map(ks[0][1]))) return { static: map(ks[0][1]), el: "" }
  return { static: map(ks[0][1]), el: `<animate attributeName="${attr}" dur="${DUR}s" repeatCount="indefinite" keyTimes="${kt(ks)}" values="${ks.map(([, v]) => map(v)).join(";")}"/>` }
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
}

// Pointer position needs x and y at the same keyTimes: union of both.
const pkx = keys(s => s.px, 0.1), pky = keys(s => s.py, 0.1)
const pTimes = [...new Set([...pkx, ...pky].map(([t]) => t))].sort((a, b) => a - b)
const pIdx = pTimes.map(t => Math.round(t * (frames.length - 1)))
const pointerMove = `<animateTransform attributeName="transform" type="translate" dur="${DUR}s" repeatCount="indefinite" keyTimes="${pTimes.map(t => fmt(t, 4)).join(";")}" values="${pIdx.map(i => fmt(frames[i].px - 1, 1) + " " + fmt(frames[i].py - 1, 1)).join(";")}"/>`
const po = anim("opacity", keys(s => s.po, 0.004), 3)
const ro = anim("opacity", keys(s => s.ro, 0.004), 3)
const rs = keys(s => s.rs, 0.01)

const svg = `<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="${W}" height="${H}" viewBox="0 0 ${W} ${H}">
<title>A MacBook's notch growing small wings with the day's section colours and a count, dropping down with the top story, then opening the day as a list, switching to cards, flicking through to a prompt card and opening its full prompt</title>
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
