// Cue line parser. Its Swift twin is app/DocketCore/Sources/DocketCore/CueParser.swift: change them together.
// "write intro tmrw 9 30m #paper @research" -> title, start, minutes, tags, category, plus spans to colour.
// Rules: 24-hour clock; a bare number is an hour only right after a day word; "9-12" is a start and
// a length.
const DAY = /^(today|tod|tmrw|tmr|tomorrow|sun(day)?|mon(day)?|tue(s|sday)?|wed(nesday)?|thu(r|rs|rsday)?|fri(day)?|sat(urday)?)$/i
const WEEK = ['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat']

// "9", "9:30", "9-12", "9:30–12" -> { time: [h, m], minutes: length or null }; null when it is not a time.
const times = (s = '') => {
  const [a, b, more] = s.split(/[-–]/).map((p) => {
    const m = p.match(/^(\d{1,2})(?::(\d{2}))?$/), n = m && m[1] * 60 + +(m[2] || 0)
    return m && +(m[2] || 0) < 60 && n <= 1440 ? n : NaN
  })
  if (!(a < 1440) || more !== undefined) return null
  if (b !== undefined && !(b - a >= 5)) return null // the server takes 5 minutes or more
  return { time: [Math.floor(a / 60), a % 60], minutes: b === undefined ? null : b - a }
}

export const TITLE_MAX = 5000 // the Worker refuses longer; the page says so. Same number in TaskItem.swift.

export function parseCue(text, now = new Date()) {
  const toks = [...text.matchAll(/\S+/g)].map((m) => ({ s: m[0], start: m.index, end: m.index + m[0].length }))
  const out = { title: '', tags: [], category: null, minutes: null, day: null, time: null, spans: [] }
  const keep = []
  const mark = (t, kind) => out.spans.push({ start: t.start, end: t.end, kind })
  for (let i = 0; i < toks.length; i++) {
    const t = toks[i], s = t.s
    let m
    if ((m = s.match(/^#([\p{L}\p{N}_-]+)$/u))) { out.tags.push(m[1]); mark(t, 'tag') }
    else if ((m = s.match(/^@([\p{L}\p{N}_-]+)$/u))) { out.category = m[1]; mark(t, 'cat') }
    else if ((m = s.match(/^(\d+(?:\.\d+)?)(m|min|mins|h|hr|hrs)$/i))) { out.minutes = Math.round(m[1] * (/^h/i.test(m[2]) ? 60 : 1)); mark(t, 'dur') }
    else if (DAY.test(s) && out.day === null) {
      out.day = s.toLowerCase(); mark(t, 'when')
      const n = toks[i + 1], hm = times(n?.s)
      if (hm) { out.time = hm.time; out.minutes = hm.minutes ?? out.minutes; mark(n, 'when'); i++ }
    } else if (/^\d{1,2}:/.test(s) && !out.time && (m = times(s))) { out.time = m.time; out.minutes = m.minutes ?? out.minutes; mark(t, 'when') }
    else keep.push(s)
  }
  out.title = keep.join(' ')
  // resolve to a date (local time of the device)
  if (out.day || out.time) {
    const d = new Date(now.getFullYear(), now.getMonth(), now.getDate())
    const w = out.day ? WEEK.indexOf(out.day.slice(0, 3)) : -1 // no day word: today, not Sunday
    if (/^(tmrw|tmr|tomorrow)$/.test(out.day)) d.setDate(d.getDate() + 1)
    else if (w >= 0) {
      let add = (w - d.getDay() + 7) % 7
      const passed = out.time && out.time[0] * 60 + out.time[1] <= now.getHours() * 60 + now.getMinutes()
      if (add === 0 && passed) add = 7 // "wed 9" said on Wednesday at 10:00 means next Wednesday
      d.setDate(d.getDate() + add)
    }
    if (out.time) { d.setHours(out.time[0], out.time[1]); out.start = d } else out.date = d
  }
  return out
}
