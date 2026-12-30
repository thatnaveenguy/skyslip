// node demo/keyframes.mjs <svg> <out.png> [seconds,…]
// Draws the animation at a few moments in headless Chrome (at 2x) and lays
// them out in a 3-wide grid: for looking it over and for PR before/after
// shots. Default moments: pill, peek, List, Cards, a card
// bookmarked, a prompt card, its sheet, Bookmarks and the notch again.
// It's no stand-in for watching the whole loop on a phone (animations skill).
import { execFileSync, spawn } from "node:child_process"
import { mkdtempSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join, resolve } from "node:path"

const [svg, out, list = "2.5,5,7.5,9.8,11.5,15,17,20.2,23.2"] = process.argv.slice(2)
if (!svg || !out) { console.error("usage: node demo/keyframes.mjs <svg> <out.png> [seconds,…]"); process.exit(2) }
const times = list.split(",").map(Number)
const work = mkdtempSync(join(tmpdir(), "notch-keyframes-"))
const port = 9300 + Math.floor(Math.random() * 500)
const chrome = spawn("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", [
  "--headless=new", `--remote-debugging-port=${port}`, `--user-data-dir=${join(work, "profile")}`,
  "--hide-scrollbars", "--force-color-profile=srgb", "about:blank",
], { stdio: "ignore" })

try {
  const sleep = ms => new Promise(r => setTimeout(r, ms))
  let targets
  for (let i = 0; i < 50 && !targets; i++) {
    try { targets = await (await fetch(`http://127.0.0.1:${port}/json`)).json() } catch { await sleep(200) }
  }
  const ws = new WebSocket(targets.find(t => t.type === "page").webSocketDebuggerUrl)
  await new Promise(r => ws.addEventListener("open", r))
  let id = 0
  const pending = new Map()
  ws.addEventListener("message", e => {
    const msg = JSON.parse(e.data)
    if (pending.has(msg.id)) { pending.get(msg.id)(msg); pending.delete(msg.id) }
  })
  const send = (method, params = {}) => new Promise((ok, fail) => {
    pending.set(++id, m => (m.error ? fail(new Error(JSON.stringify(m.error))) : ok(m.result)))
    ws.send(JSON.stringify({ id, method, params }))
  })

  await send("Emulation.setDeviceMetricsOverride", { width: 632, height: 448, deviceScaleFactor: 2, mobile: false })
  await send("Page.navigate", { url: `file://${resolve(svg)}` })
  await sleep(1500)
  await send("Runtime.evaluate", { expression: "document.documentElement.pauseAnimations()" })
  const shots = []
  for (const [i, t] of times.entries()) {
    await send("Runtime.evaluate", { expression: `document.documentElement.setCurrentTime(${t})` })
    const shot = await send("Page.captureScreenshot", { format: "png" })
    shots.push(join(work, `${i}.png`))
    writeFileSync(shots.at(-1), Buffer.from(shot.data, "base64"))
  }
  ws.close()

  const columns = Math.min(3, shots.length), rows = Math.ceil(shots.length / columns)
  const layout = shots.map((_, i) => `${(i % columns) * 632}_${Math.floor(i / columns) * 448}`).join("|")
  const scale = shots.map((_, i) => `[${i}]scale=632:448[s${i}]`).join(";")
  execFileSync("ffmpeg", ["-loglevel", "error", "-y", ...shots.flatMap(s => ["-i", s]), "-filter_complex",
    `${scale};${shots.map((_, i) => `[s${i}]`).join("")}xstack=inputs=${shots.length}:layout=${layout}:fill=white`, out])
  console.log(`${out}: ${shots.length} moments, ${columns}×${rows}`)
} finally {
  // Wait for Chrome to quit: it writes to its profile until it does.
  if (chrome.exitCode === null) await new Promise(r => { chrome.once("exit", r); chrome.kill() })
  rmSync(work, { recursive: true, force: true, maxRetries: 5 })
}
