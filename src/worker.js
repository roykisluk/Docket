// Docket API: tasks in D1, sync by rev cursor; each timed block is an event in iCloud Blocks (src/caldav.js).
// Static files in web/ are served before this runs; only /api/* reaches the code below.
import { parseCue, TITLE_MAX } from './parse.js'
import { calendarOn, timed, dav, eventUrl, eventIcs, readEvent, changes, currentToken } from './caldav.js'
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/
const str = (max) => (v) => typeof v === 'string' && v.length <= max
const intIn = (lo, hi) => (v) => Number.isInteger(v) && v >= lo && v <= hi
const orNull = (f) => (v) => v === null || f(v)
// The only fields a client may write. rev, cal_etag and cal_dirty belong to the server.
const FIELDS = {
  title: (v) => str(TITLE_MAX)(v) && v.trim() !== '',
  notes: str(100_000),
  tags: (v) => Array.isArray(v) && v.length <= 50 && v.every(str(100)),
  category: orNull(str(100)),
  done_at: orNull(intIn(0, 8.64e15)),
  start: orNull((v) => /^\d{4}-\d{2}-\d{2}(T\d{2}:\d{2}:\d{2}Z)?$/.test(v) && !isNaN(Date.parse(v))),
  minutes: intIn(5, 24 * 60),
  pos: Number.isFinite,
  deleted: (v) => v === 0 || v === 1,
  kind: (v) => v === null || v === 'section',
}
// The user's wall clock (TIME_ZONE in wrangler.toml). parseCue reads the runtime's local clock (UTC on the Worker), so
// hand it a `now` whose local fields show that zone's wall time, then turn the block's wall time back into UTC.
const tzOffset = (ms, tz) => {
  const p = Object.fromEntries(new Intl.DateTimeFormat('en-US', { timeZone: tz, hourCycle: 'h23',
    year: 'numeric', month: 'numeric', day: 'numeric', hour: 'numeric', minute: 'numeric' })
    .formatToParts(ms).map((x) => [x.type, +x.value]))
  return Date.UTC(p.year, p.month - 1, p.day, p.hour, p.minute) - Math.floor(ms / 60000) * 60000
}
const pad = (n) => String(n).padStart(2, '0')
export function quickAdd(text, nowMs = Date.now(), tz = 'UTC') {
  const local = (ms) => new Date(ms).getTimezoneOffset() * 60000 // the runtime's own offset (0 on the Worker)
  const wall = nowMs + tzOffset(nowMs, tz)
  const r = parseCue(text, new Date(wall + local(wall)))
  let start = null
  // "in 2 hours" is counted from the real clock: the shifted one is an hour off across a summer time change.
  if (r.after !== undefined) start = new Date((Math.floor(nowMs / 60000) + r.after) * 60000).toISOString().replace(/\.\d{3}Z$/, 'Z')
  else if (r.start) {
    const w = r.start.getTime() - r.start.getTimezoneOffset() * 60000 // the zone's wall time, as if UTC
    start = new Date(w - tzOffset(w - tzOffset(w, tz), tz)).toISOString().replace(/\.\d{3}Z$/, 'Z')
  }
  else if (r.date) start = `${r.date.getFullYear()}-${pad(r.date.getMonth() + 1)}-${pad(r.date.getDate())}`
  return { title: r.title || text.trim(), notes: '', tags: r.tags, category: r.category, minutes: r.minutes || 30,
    start, pos: -nowMs, done_at: null, deleted: 0 }
}
const NEXT_REV = '(SELECT COALESCE(MAX(rev), 0) + 1 FROM tasks)' // rows are never removed, so MAX only grows

const json = (body, status = 200) => Response.json(body, { status })
const out = (row) => row && { ...row, tags: JSON.parse(row.tags), cal_etag: undefined } // cal_dirty is read-only for clients
const CAL_FIELDS = ['start', 'minutes', 'title', 'done_at', 'deleted', 'kind'] // a change here may owe a calendar write

async function authorized(req, env) {
  const got = new TextEncoder().encode(req.headers.get('authorization') || '')
  const want = new TextEncoder().encode('Bearer ' + env.API_TOKEN)
  return !!env.API_TOKEN && got.byteLength === want.byteLength && crypto.subtle.timingSafeEqual(got, want)
}

// Merge only the fields sent into the row (last write wins per field); a new id creates the task.
async function patch(env, id, body) {
  const keys = Object.keys(body)
  if (!keys.length) return json({ error: 'no fields' }, 400)
  for (const k of keys) if (!Object.hasOwn(FIELDS, k) || !FIELDS[k](body[k])) return json({ error: 'bad field: ' + k }, 400)
  const sets = keys.map((k) => k + ' = ?')
  const vals = keys.map((k) => (k === 'tags' ? JSON.stringify(body[k]) : body[k]))
  const cal = calendarOn(env) && keys.some((k) => CAL_FIELDS.includes(k))
  if (cal) {
    sets.push('cal_dirty = 1')
    // An open block that already ended and goes back to the list keeps its event, as a record.
    if ('start' in body && !timed(body.start)) {
      sets.push(`cal_etag = CASE WHEN done_at IS NULL AND deleted = 0 AND start LIKE '%T%'
        AND unixepoch(start) * 1000 + minutes * 60000 <= ? THEN NULL ELSE cal_etag END`)
      vals.push(Date.now())
    }
  }
  let row = await env.DB.prepare(`UPDATE tasks SET ${sets.join(', ')}, rev = ${NEXT_REV} WHERE id = ? RETURNING *`)
    .bind(...vals, id).first()
  if (!row) {
    if (!('title' in body)) return json({ error: 'new task needs a title' }, 400)
    row = await env.DB.prepare(`INSERT INTO tasks (id, ${keys.join(', ')}, cal_dirty, rev) VALUES (?, ${keys.map(() => '?').join(', ')}, ?, ${NEXT_REV}) RETURNING *`)
      .bind(id, ...keys.map((k) => (k === 'tags' ? JSON.stringify(body[k]) : body[k])), cal ? 1 : 0).first()
  }
  return json(out(cal ? await reconcile(env, row) : row))
}

// The one rule: an event exists exactly when the task is open, not deleted, a task (not a section) and has a timed
// start. Writes or deletes <Blocks>/<id>.ics to match; on any failure cal_dirty stays 1 and /api/sync retries.
async function reconcile(env, t) {
  const want = !t.deleted && t.done_at == null && t.kind == null && timed(t.start)
  const url = eventUrl(env, t.id)
  let etag = t.cal_etag
  try {
    if (want) {
      const body = eventIcs(t)
      const put = (cond) => dav(env, 'PUT', url, { body, headers: { 'content-type': 'text/calendar; charset=utf-8', ...cond } })
      let r = await put(etag ? { 'if-match': etag } : { 'if-none-match': '*' })
      if (r.status === 412 || r.status === 404) { // changed or deleted in Calendar, or made by a reply we never got: Docket wins
        const cur = await dav(env, 'GET', url)
        r = await put(cur.status === 200 && cur.etag ? { 'if-match': cur.etag } : { 'if-none-match': '*' })
        // If iCloud never takes the ETag its GET gives (weak vs strong, unconfirmed), write with no condition.
        if (r.status === 412) r = await put({})
      }
      if (r.status >= 300) throw new Error('PUT ' + r.status)
      etag = r.etag || (await dav(env, 'GET', url)).etag // a server that rewrites the event may send no ETag
      if (!etag) throw new Error('no ETag')
    } else if (etag) {
      let r = await dav(env, 'DELETE', url, { headers: { 'if-match': etag } })
      if (r.status === 412) {
        const cur = await dav(env, 'GET', url)
        r = cur.status === 200 ? await dav(env, 'DELETE', url, { headers: { 'if-match': cur.etag } }) : cur
        if (r.status === 412) r = await dav(env, 'DELETE', url)
      }
      if (r.status >= 300 && r.status !== 404) throw new Error('DELETE ' + r.status)
      etag = null
    }
    // ponytail: two writers racing can store a stale ETag; the next write's 412 path reads the current one.
    return await env.DB.prepare(`UPDATE tasks SET cal_etag = ?, cal_dirty = CASE WHEN rev = ? THEN 0 ELSE 1 END,
      rev = ${NEXT_REV} WHERE id = ? RETURNING *`).bind(etag, t.rev, t.id).first()
  } catch (e) {
    console.log('calendar write failed', t.id, String(e))
    return t
  }
}

// Changes made in Apple Calendar, at most once a minute (sync-collection with the token in meta).
async function pull(env) {
  const m = Object.fromEntries((await env.DB.prepare("SELECT k, v FROM meta WHERE k IN ('cal_token', 'cal_pulled')").all())
    .results.map((r) => [r.k, r.v]))
  if (Date.now() - (+m.cal_pulled || 0) < +(env.CAL_PULL_MS ?? 60_000)) return // CAL_PULL_MS: tests only
  const setMeta = (k, v) => env.DB.prepare('INSERT OR REPLACE INTO meta (k, v) VALUES (?, ?)').bind(k, v).run()
  await setMeta('cal_pulled', String(Date.now()))
  if (!m.cal_token) { // first pull, or the token went stale: start from now
    const tok = await currentToken(env)
    return tok && setMeta('cal_token', tok)
  }
  const c = await changes(env, m.cal_token)
  if (c.status >= 400 && c.status < 500) return setMeta('cal_token', '') // stale token (iCloud's status unconfirmed)
  if (c.status !== 207) return
  const rows = new Map()
  for (let i = 0; i < c.items.length; i += 90) { // D1 takes at most 100 bound values
    const ids = c.items.slice(i, i + 90).map((x) => x.id)
    const { results } = await env.DB.prepare(`SELECT id, cal_etag FROM tasks WHERE cal_dirty = 0 AND cal_etag IS NOT NULL
      AND id IN (${ids.map(() => '?').join(',')})`).bind(...ids).all()
    for (const r of results) rows.set(r.id, r.cal_etag)
  }
  const back = (id, etag) => env.DB.prepare(`UPDATE tasks SET start = NULL, cal_etag = NULL, rev = ${NEXT_REV}
    WHERE id = ? AND cal_etag = ? AND cal_dirty = 0`).bind(id, etag).run() // deleted in Calendar: back to the list
  let gets = 0, complete = true
  for (const it of c.items) {
    const mine = rows.get(it.id)
    if (!mine || it.etag === mine) continue // not a live Docket event, or Docket's own write
    if (it.gone) { await back(it.id, mine); continue }
    if (gets++ >= 15) { complete = false; continue } // sub-request budget; the rest come with the next pull
    const g = await dav(env, 'GET', eventUrl(env, it.id))
    if (g.status === 404) { await back(it.id, mine); continue }
    const ev = g.status === 200 && readEvent(g.text, env.TIME_ZONE)
    if (!ev) continue
    // An event made all-day in Calendar puts the task on that day; the rule then deletes the event (cal_dirty = 1).
    await env.DB.prepare(`UPDATE tasks SET start = ?, minutes = COALESCE(?, minutes), title = COALESCE(?, title),
      cal_etag = ?, cal_dirty = ?, rev = ${NEXT_REV} WHERE id = ? AND cal_etag = ? AND cal_dirty = 0`)
      .bind(ev.start, ev.minutes ?? null, ev.title?.trim() || null, g.etag || it.etag, timed(ev.start) ? 0 : 1, it.id, mine).run()
  }
  if (complete && c.token) await setMeta('cal_token', c.token)
}

async function calendarSync(env) {
  try {
    const { results } = await env.DB.prepare('SELECT * FROM tasks WHERE cal_dirty = 1 ORDER BY rev LIMIT 5').all()
    for (const t of results) if ((await reconcile(env, t)) === t) return // iCloud failing: no more calls this sync
    await pull(env)
  } catch (e) {
    console.log('calendar sync failed', String(e))
  }
}

async function api(req, env, url) {
  if (!(await authorized(req, env))) return json({ error: 'unauthorized' }, 401)
  const p = url.pathname
  if (p === '/api/sync' && req.method === 'GET') {
    const since = Math.max(0, parseInt(url.searchParams.get('since')) || 0)
    if (calendarOn(env)) await calendarSync(env)
    const [{ results }, top] = await env.DB.batch([
      env.DB.prepare('SELECT * FROM tasks WHERE rev > ? ORDER BY rev').bind(since),
      env.DB.prepare('SELECT COALESCE(MAX(rev), 0) AS rev FROM tasks'),
    ])
    return json({ rev: top.results[0].rev, tasks: results.map(out) })
  }
  if (p === '/api/quick-add' && req.method === 'POST') { // a cue line, as typed in the add box (for scripts and other apps)
    let body
    try { body = await req.json() } catch { return json({ error: 'bad json' }, 400) }
    if (typeof body?.text !== 'string' || !body.text.trim()) return json({ error: 'text required' }, 400)
    return patch(env, crypto.randomUUID(), quickAdd(body.text, Date.now(), env.TIME_ZONE))
  }
  const m = p.match(/^\/api\/tasks\/([^/]+)$/)
  if (m && !UUID.test(m[1])) return json({ error: 'id must be a lowercase uuid' }, 400)
  if (m && req.method === 'PATCH') {
    let body
    try { body = await req.json() } catch { return json({ error: 'bad json' }, 400) }
    if (!body || typeof body !== 'object' || Array.isArray(body)) return json({ error: 'body must be an object' }, 400)
    return patch(env, m[1], body)
  }
  if (m && req.method === 'DELETE') {
    const cal = calendarOn(env)
    const row = await env.DB.prepare(`UPDATE tasks SET deleted = 1, cal_dirty = ?, rev = ${NEXT_REV} WHERE id = ? RETURNING *`)
      .bind(cal ? 1 : 0, m[1]).first()
    return row ? json(out(cal ? await reconcile(env, row) : row)) : json({ error: 'not found' }, 404)
  }
  return json({ error: 'not found' }, 404)
}

export default {
  async fetch(req, env) {
    const url = new URL(req.url)
    if (url.pathname.startsWith('/api/')) return api(req, env, url)
    return new Response('Not found', { status: 404 })
  },
}
