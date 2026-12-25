// Cue line parser. Its Swift twin is app/DocketCore/Sources/DocketCore/CueParser.swift: change them together, the
// patterns are the same letter for letter.
// "write intro tmrw 9 30m #paper @research" -> title, start, minutes, tags, category, plus spans to colour.
// Rules: 24-hour clock, but "tonight 9" is 21:00; a bare number is an hour only right beside a day or after "at" (after
// "from": a range, or the last word); "9-12" is a start and a length; a time with no day is the next one; only the first
// day and the first time count.
const WD = '(sun(?:day)?|mon(?:day)?|tue(?:s|sday)?|wed(?:nesday)?|thu(?:r|rs|rsday)?|fri(?:day)?|sat(?:urday)?)'
const MON = '(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t|tember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)'
const NTH = '([0-9]{1,2})(?:st|nd|rd|th)?'
const PART = '(morning|afternoon|evening)'
const CLOCK = '(?:([0-9]{1,2})(?::([0-9]{2}))?(?: ?([ap])m)?|noon)'
const NUM = '([0-9]+(?:\\.[0-9]+)?)', FEW = '([0-9]{1,3}(?:\\.[0-9]+)?)', UNIT = 'mins?|minutes?|hrs?|hours?'
const re = (s) => new RegExp('^(?:' + s + ')(?= |$)') // whole words, matched against the next few, in small letters
const DATE = re(`(?:${WD} )?(?:${NTH} ${MON}|${MON} ${NTH})`)
const IN = re(`in (?:${FEW}(?:([mh])| ?(${UNIT}|days?|weeks?))|an? (${UNIT}|day|week))`)
const DAY = re(`this ${PART}|${WD} next week|next week (?:on )?${WD}|(?:(next|this) )?${WD}|today|tod|tonight|tmrw|tmr|tomorrow|next week`)
const BESIDE = re(PART), LATER = re(`in the ${PART}`)
const LENGTH = re(`for an hour|([0-9]{1,2})h([0-5]?[0-9])m?|${NUM}(?:([mh])| ?(${UNIT}))`)
const TIME = re(`(at |from )?${CLOCK}`), RANGE = re(`(at |from )?${CLOCK}(?:[-–]| to | until )${CLOCK}`)
const WEEK = ['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat']
const MONTHS = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec']
const HOUR = { morning: 9, afternoon: 15, evening: 18 }

// Minutes after midnight; no hour is noon; NaN when there is no such time.
const clock = (h, m = 0, ap) => {
  if (h === undefined) return 720
  if (m > 59 || (ap && (h < 1 || h > 12))) return NaN
  const n = (ap ? (h % 12) + (ap === 'p' ? 12 : 0) : +h) * 60 + +m
  return n <= 1440 ? n : NaN
}
// "9", "at 9:30", "9-12", "9 to 11am" -> { at, length or null, words, clear: a time wherever it stands, half: am or pm is
// not said }, or null.
const time = (s) => {
  const res = (m, at, length) => ({ at, length, words: m[0].split(' ').length, half: !/[ap]m|noon/.test(m[0]),
    clear: m[1] === 'at ' || !!(m[1] && length) || /:|[ap]m|noon/.test(m[0]) }) // not "collect from 3 people"
  let m = s.match(RANGE)
  if (m) {
    let b = clock(m[5], m[6], m[7])
    if (b === 0 && m[7]) b = 1440 // "10pm-12am" ends at midnight
    let a = clock(m[2], m[3], m[4] ?? m[7]) // "9-11am": the am is for both
    if (!(a < b)) a = clock(m[2], m[3], m[4]) // "11-1pm"
    if (b - a >= 5) return res(m, a, b - a) // the server takes 5 minutes or more
  }
  m = s.match(TIME)
  const a = m && clock(m[2], m[3], m[4])
  return m && a < 1440 ? res(m, a, null) : null
}

export const TITLE_MAX = 5000 // the Worker refuses longer; the page says so. Same number in TaskItem.swift.

export function parseCue(text, now = new Date()) {
  const toks = [...text.matchAll(/\S+/g)].map((m) => ({ s: m[0], start: m.index, end: m.index + m[0].length }))
  const low = toks.map((t) => t.s.toLowerCase()), kind = toks.map(() => '')
  const out = { title: '', tags: [], category: null, minutes: null, day: null, time: null, spans: [] }
  // The next words from i on, up to `to` or one that is already understood.
  const rest = (i, to = toks.length) => {
    let j = i
    while (j < to && j < i + 7 && !kind[j]) j++
    return low.slice(i, j).join(' ')
  }
  // Marks n words from i on as understood, and the small word before them.
  const take = (i, n, k) => {
    if (i && !kind[i - 1] && (k === 'dur' ? ['for'] : ['at', 'on', 'for', 'from']).includes(low[i - 1])) kind[i - 1] = k
    kind.fill(k, i, i + n)
  }
  const words = (m) => m[0].split(' ').length

  toks.forEach(({ s }, i) => {
    let m
    if ((m = s.match(/^#([\p{L}\p{N}_-]+)$/u))) { out.tags.push(m[1]); kind[i] = 'tag' }
    else if ((m = s.match(/^@([\p{L}\p{N}_-]+)$/u))) { out.category = m[1]; kind[i] = 'cat' }
  })

  // The day: the first one. `d` is its date, [year, month, day], where a day past the month's end runs on.
  const d = [now.getFullYear(), now.getMonth(), now.getDate()], today = new Date(...d)
  let from = -1, to = -1, hour = null, weekday = false, before = true
  for (let i = 0; i < toks.length && !out.day; i++) {
    const s = rest(i)
    let m
    if ((m = s.match(DATE))) {
      const month = MONTHS.indexOf((m[3] || m[4]).slice(0, 3)), day = +(m[2] || m[5])
      // The next year that has it: 29 Feb can be years away, 31 Feb never comes.
      const year = [...Array(9).keys()].map((k) => d[0] + k)
        .find((y) => { const x = new Date(y, month, day); return day > 0 && x.getMonth() === month && x >= today })
      if (year === undefined) m = null
      else d.splice(0, 3, year, month, day)
    }
    if (!m && (m = s.match(IN))) {
      const n = +(m[1] ?? 1), unit = (m[2] || m[3] || m[4])[0]
      before = false // "read chapter 3 in 2 days"
      if (unit === 'd' || unit === 'w') d[2] += Math.round(n * (unit === 'w' ? 7 : 1))
      else out.after = Math.round(n * (unit === 'h' ? 60 : 1)) // minutes from now; the Worker counts them itself
    }
    if (!m && (m = s.match(DAY))) {
      if (m[1]) hour = HOUR[m[1]]
      else if (m[2] || m[3] || m[5]) {
        const w = WEEK.indexOf((m[2] || m[3] || m[5]).slice(0, 3)) - today.getDay(), next = m[0].includes('next')
        d[2] += next ? w + 7 : (w + 7) % 7
        weekday = w === 0 && !next
        before = !m[3]
      } else if (m[0] === 'next week') { d[2] += 7; before = false }
      else if (m[0] === 'tonight') hour = 20
      else if (m[0][1] === 'm' || m[0] === 'tomorrow') d[2]++
    }
    if (m) { out.day = m[0]; from = i; to = i + words(m); take(i, to - i, 'when') }
  }

  // Lengths: the last one counts, "2 hours 30 minutes" is one. What the server would refuse is not a length.
  let lengthAt = -1, hoursEnd = -1
  for (let i = 0; i < toks.length; i++) {
    const m = rest(i).match(LENGTH)
    if (!m) continue
    const hours = (m[4] || m[5] || 'h')[0] === 'h'
    const n = (i === hoursEnd && !hours ? out.minutes : 0)
      + Math.round(m[1] ? m[1] * 60 + +m[2] : m[3] ? m[3] * (hours ? 60 : 1) : 60)
    if (n < 5 || n > 1440) continue
    out.minutes = n; lengthAt = i; take(i, words(m), 'dur')
    hoursEnd = hours && !m[1] ? i + words(m) : -1
  }

  // The time: the first one that is clear or right after the day, else the number right before the day. "at", "on" or
  // "from" may stand between the two.
  if (out.after === undefined) {
    let i, m, later = -1
    for (i = 0; i < toks.length && !m; i++) if ((m = rest(i).match(LATER))) { take(i, 3, 'when'); later = i }
    if (m) { /* found */ }
    else if (out.day && (m = rest(to).match(BESIDE))) { take(to, 1, 'when'); to++ }
    else if (from > 0 && (m = rest(from - 1, from).match(BESIDE))) { from--; take(from, 1, 'when') }
    if (m) hour = HOUR[m[1]]
    const between = (i) => ['at', 'on', 'from'].includes(low[i])
    if (between(from - 1)) from--
    let best = null
    for (i = 0; i < toks.length; i++) {
      const t = time(rest(i))
      if (!t) continue
      const last = low[i] === 'from' && kind.slice(i + t.words).every(Boolean)
      if (t.clear || last || i === to || (i === to + 1 && between(to)) || i + t.words === later) { best = { ...t, i }; break }
      if (before && i + t.words === from) best ??= { ...t, i }
    }
    if (best) {
      // "tonight 9", "3 in the afternoon"
      if (hour >= 15 && best.half && best.at >= 60 && best.at < 720 && best.at + 720 + best.length <= 1440) best.at += 720
      take(best.i, best.words, 'when')
      if (best.length && best.i > lengthAt) out.minutes = best.length
    }
    const at = best ? best.at : hour === null ? null : hour * 60
    if (at !== null) out.time = [Math.floor(at / 60), at % 60]
  }

  out.title = toks.filter((_, i) => !kind[i]).map((t) => t.s).join(' ')
  out.spans = toks.map((t, i) => ({ start: t.start, end: t.end, kind: kind[i] })).filter((s) => s.kind)

  // Resolve to a date (local time of the device).
  if (out.after !== undefined) {
    out.start = new Date((Math.floor(now / 60000) + out.after) * 60000)
    out.time = [out.start.getHours(), out.start.getMinutes()]
  } else if (out.time) {
    const passed = out.time[0] * 60 + out.time[1] <= now.getHours() * 60 + now.getMinutes()
    if (passed && !out.day) d[2]++ // the next time that hour comes
    if (passed && weekday) d[2] += 7 // "wed 9" said on Wednesday at 10:00 means next Wednesday
    out.start = new Date(...d, ...out.time)
  } else if (out.day) out.date = new Date(...d)
  return out
}
