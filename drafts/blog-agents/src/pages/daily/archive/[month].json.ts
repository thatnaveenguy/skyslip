// /daily/archive/YYYY-MM.json: one month of the daily AI news, every item with
// its date and section, for search. No colours (latest.json has those for apps):
// one flat list keeps it small and easy to scan or grep.
import type { APIRoute, GetStaticPaths } from "astro"
import { type Day, entries, getDays } from "../../../lib/daily"
import { site, url } from "../../../site.js"

export const getStaticPaths = (async () => {
  const days = await getDays()
  const months = [...new Set(days.map(d => d.date.slice(0, 7)))]
  return months.map(month => ({ params: { month }, props: { days: days.filter(d => d.date.startsWith(`${month}-`)) } }))
}) satisfies GetStaticPaths

const page = (date: string) => new URL(url(`daily/${date}/`), site.siteUrl).href

export const GET: APIRoute = async ({ params, props }) => {
  const days = props.days as Day[]
  const body = {
    version: 1,
    month: params.month,
    // Newest first; each item carries its day, so a match says where it was read
    items: days.flatMap(day =>
      entries(day).map(({ heading, kind, title, gist, handle, url, extras }) => ({
        date: day.date,
        page: page(day.date),
        section: heading,
        kind,
        title,
        gist,
        handle,
        url,
        extras,
      })),
    ),
  }
  return new Response(JSON.stringify(body), { headers: { "Content-Type": "application/json; charset=utf-8" } })
}
