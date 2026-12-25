// Docket's own events in the iCloud "Blocks" calendar.
// Plain fetch, no CalDAV library: the Blocks URL is fixed (wrangler.toml), so no discovery and no XML library on the hot path.
const ALERT_MIN = 5
const UUID_ICS = /\/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.ics$/

export const calendarOn = (env) => !!(env.BLOCKS_URL && env.ICLOUD_USER && env.ICLOUD_APP_PASSWORD)
export const timed = (start) => typeof start === 'string' && start.includes('T')
// iCloud's GET gives W/"x" where its PUT gave "x"; If-Match compares strongly, so keep and compare the bare "x".
export const strong = (etag) => (etag ? etag.replace(/^W\//, '') : null)

// The iCloud password may only go to iCloud (localhost only in dev, for the fake server in test/).
function guard(env, u) {
  const url = new URL(u)
  const icloud = url.protocol === 'https:' && /(^|\.)icloud\.com$/.test(url.hostname)
  const dev = env.CALDAV_DEV === '1' && url.protocol === 'http:' && url.hostname === 'localhost'
  if (!icloud && !dev) throw new Error('not an iCloud URL: ' + url.hostname)
  return url.href
}

export async function dav(env, method, url, { body, headers = {} } = {}) {
  const r = await fetch(guard(env, url), {
    method, body, redirect: 'manual', signal: AbortSignal.timeout(6000), // a hung iCloud must not hold up a PATCH
    headers: { authorization: 'Basic ' + btoa(env.ICLOUD_USER + ':' + env.ICLOUD_APP_PASSWORD), ...headers },
  })
  return { status: r.status, etag: strong(r.headers.get('etag')), text: await r.text() }
}

export const eventUrl = (env, id) => new URL(id + '.ics', env.BLOCKS_URL).href

// ---------- iCalendar text ----------
const esc = (s) => s.replace(/\\/g, '\\\\').replace(/;/g, '\\;').replace(/,/g, '\\,').replace(/\r?\n/g, '\\n')
const unesc = (s) => s.replace(/\\([\\;,nN])/g, (_, c) => (c === 'n' || c === 'N' ? '\n' : c))
const utc = (ms) => new Date(ms).toISOString().replace(/[-:]/g, '').replace(/\.\d+/, '')

// RFC 5545: lines of at most 75 octets, continued with CRLF + space. Hebrew is 2 octets a letter.
const octets = (c) => (c < 0x80 ? 1 : c < 0x800 ? 2 : c < 0x10000 ? 3 : 4) // an encoder call per letter cost 8 ms at 5000
export function fold(line) {
  const out = []
  let cur = '', n = 0
  for (const ch of line) {
    const b = octets(ch.codePointAt(0))
    if (n + b > (out.length ? 74 : 75)) { out.push(cur); cur = ''; n = 0 }
    cur += ch; n += b
  }
  out.push(cur)
  return out.join('\r\n ')
}

export function eventIcs(task, now = Date.now()) {
  const t0 = Date.parse(task.start)
  return ['BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//Docket//EN', 'BEGIN:VEVENT',
    `UID:${task.id}`, `DTSTAMP:${utc(now)}`, `DTSTART:${utc(t0)}`, `DTEND:${utc(t0 + task.minutes * 60000)}`,
    `SUMMARY:${esc(task.title)}`, `URL:docket://task/${task.id}`,
    'BEGIN:VALARM', 'ACTION:DISPLAY', `DESCRIPTION:${esc(task.title)}`, `TRIGGER:-PT${ALERT_MIN}M`, 'END:VALARM',
    'END:VEVENT', 'END:VCALENDAR', ''].map(fold).join('\r\n')
}

// Offset (ms) of a time zone at a UTC instant, from Intl (no tz database of our own).
const fmts = new Map()
function offset(tz, ms) {
  if (!fmts.has(tz)) fmts.set(tz, new Intl.DateTimeFormat('en-US', { timeZone: tz, hourCycle: 'h23', year: 'numeric',
    month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit' }))
  const p = Object.fromEntries(fmts.get(tz).formatToParts(ms).map((x) => [x.type, x.value]))
  return Date.UTC(p.year, p.month - 1, p.day, p.hour, p.minute, p.second) - ms
}
function zoned(local, tz, home) { // wall-clock ms read as UTC → real UTC ms in tz (unknown tz: home)
  try { offset(tz, 0) } catch { tz = home }
  const guess = local - offset(tz, local)
  return local - offset(tz, guess)
}

// One DTSTART/DTEND value → { ms } or { date: 'YYYY-MM-DD' } for an all-day event.
function when(params, v, home) {
  const m = v.match(/^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})(Z?))?$/)
  if (!m) return null
  if (!m[4]) return { date: `${m[1]}-${m[2]}-${m[3]}` }
  const local = Date.UTC(m[1], m[2] - 1, m[3], m[4], m[5], m[6])
  if (m[7]) return { ms: local }
  return { ms: zoned(local, params.match(/TZID=([^;:]+)/)?.[1]?.replace(/"/g, '') || home, home) }
}
const duration = (v) => {
  const m = v.match(/^P(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$/)
  return m && ((+m[1] || 0) * 10080 + (+m[2] || 0) * 1440 + (+m[3] || 0) * 60 + (+m[4] || 0)) * 60000
}

// The first VEVENT's start, length and title, as Docket fields. null = nothing usable. `home` (TIME_ZONE) is the zone
// of floating times and of unknown TZIDs.
export function readEvent(text, home = 'UTC') {
  const lines = text.replace(/\r?\n[ \t]/g, '').split(/\r?\n/)
  const ev = {}
  let depth = 0, inEvent = false
  for (const l of lines) {
    if (l === 'BEGIN:VEVENT' && !inEvent) { inEvent = true; continue }
    if (!inEvent) continue
    if (l.startsWith('BEGIN:')) depth++
    else if (l.startsWith('END:')) { if (!depth) break; depth-- }
    else if (!depth) {
      const i = l.indexOf(':'), key = l.slice(0, i), name = key.split(';')[0]
      if (!(name in ev)) ev[name] = { params: key, value: l.slice(i + 1) }
    }
  }
  const s = ev.DTSTART && when(ev.DTSTART.params, ev.DTSTART.value, home)
  if (!s) return null
  const out = { title: ev.SUMMARY ? unesc(ev.SUMMARY.value) : undefined }
  if (s.date) return { ...out, start: s.date }
  const e = ev.DTEND && when(ev.DTEND.params, ev.DTEND.value, home)
  const len = e?.ms ? e.ms - s.ms : ev.DURATION ? duration(ev.DURATION.value) : null
  out.start = new Date(s.ms).toISOString().replace(/\.\d+Z$/, 'Z')
  if (len) out.minutes = Math.min(1440, Math.max(5, Math.round(len / 60000)))
  return out
}

// ---------- sync-collection (changes made in Apple Calendar) ----------
// The calendar's current sync token, without listing its members (a first REPORT with no token would list every
// event in the calendar: too much for 10 ms of CPU).
export async function currentToken(env) {
  const r = await dav(env, 'PROPFIND', env.BLOCKS_URL, {
    headers: { depth: '0', 'content-type': 'application/xml; charset=utf-8' },
    body: '<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:sync-token/></d:prop></d:propfind>',
  })
  return r.status === 207 ? r.text.match(/<(?:\w+:)?sync-token[^>]*>([^<]+)</)?.[1]?.trim() ?? null : null
}

export async function changes(env, token) {
  const r = await dav(env, 'REPORT', env.BLOCKS_URL, {
    headers: { depth: '1', 'content-type': 'application/xml; charset=utf-8' },
    body: `<?xml version="1.0" encoding="utf-8"?><d:sync-collection xmlns:d="DAV:"><d:sync-token>${token || ''}</d:sync-token><d:sync-level>1</d:sync-level><d:prop><d:getetag/></d:prop></d:sync-collection>`,
  })
  if (r.status !== 207) return { status: r.status }
  const items = []
  for (const [, block] of r.text.matchAll(/<(?:\w+:)?response\b[^>]*>([\s\S]*?)<\/(?:\w+:)?response>/g)) {
    const href = block.match(/<(?:\w+:)?href[^>]*>([^<]+)</)?.[1]?.trim()
    const id = href && decodeURIComponent(href).match(UUID_ICS)?.[1]
    if (!id) continue // SP's and hand-made events: not ours
    const etag = block.match(/<(?:\w+:)?getetag[^>]*>([^<]+)</)?.[1]?.replace(/&quot;/g, '"').trim()
    items.push({ id, gone: !etag && /\b404\b/.test(block), etag: strong(etag) })
  }
  return { status: 207, items, token: r.text.match(/<(?:\w+:)?sync-token[^>]*>([^<]+)</)?.[1]?.trim() ?? null }
}
