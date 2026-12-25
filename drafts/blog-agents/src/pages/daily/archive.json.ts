// /daily/archive.json: every month of the daily AI news, with a link to its
// items. Small and stable, so an agent reads it first, then only the months it
// needs (see /daily/skill.md). The items are at /daily/archive/YYYY-MM.json.
import type { APIRoute } from "astro"
import { getDays } from "../../lib/daily"
import { site, url } from "../../site.js"

const abs = (path: string) => new URL(url(path), site.siteUrl).href

export const GET: APIRoute = async () => {
  const days = await getDays()
  const months = new Map<string, string[]>()
  for (const { date } of days) {
    const month = date.slice(0, 7)
    months.set(month, [...(months.get(month) ?? []), date])
  }
  const body = {
    version: 1,
    // Newest first, like latest.json
    months: [...months].map(([month, dates]) => ({
      month,
      url: abs(`daily/archive/${month}.json`),
      days: dates.length,
      newest: dates[0],
      oldest: dates.at(-1),
    })),
  }
  return new Response(JSON.stringify(body), { headers: { "Content-Type": "application/json; charset=utf-8" } })
}
