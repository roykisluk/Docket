// What the add box offers while a task is typed: tags after "#", categories after "@", a day word, an earlier task. Its
// Swift twin is app/DocketCore/Sources/DocketCore/Suggest.swift: change them together. Sections are the native app's, so
// here "@" offers categories only.
import { parseCue } from './parse.js'

const MOST = 5
const DAYS = ['today', 'tomorrow', 'tonight', 'sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday']
const fold = (s) => s.toLowerCase().normalize('NFD').replace(/\p{M}/gu, '') // small letters, no accents or vowel points
const words = (s) => fold(s).match(/[\p{L}\p{N}]+/gu) ?? []
const oneLine = (s) => s.trim().split(/\s+/).join(' ')
const isCue = (s) => /^[\p{L}\p{N}_-]+$/u.test(s)
const order = (a, b) => (a < b ? -1 : a > b ? 1 : 0)
const once = (key) => { const seen = new Set(); return (x) => !seen.has(key(x)) && !!seen.add(key(x)) }

// Each name once, the most used first; of two spellings the more used one.
function byUse(names) {
  const n = new Map()
  for (const s of names) n.set(s, (n.get(s) ?? 0) + 1)
  return [...n].sort((a, b) => b[1] - a[1] || order(a[0], b[0])).map(([s]) => s).filter(once((s) => s.toLowerCase()))
}
// Names that begin with what is typed, then those with a later word that does; signs, case and accents do not count.
function matches(names, typed) {
  const want = words(typed).join('')
  const at = (s) => words(s).findIndex((_, i, w) => w.slice(i).join('').startsWith(want))
  return [...names.filter((s) => at(s) === 0), ...names.filter((s) => at(s) > 0)].slice(0, MOST)
}

// `tasks`: the ones not deleted, no sections. Returns [{ label, text }]: the row, and the whole box once it is picked.
export function suggest(text, tasks, now = new Date()) {
  const last = text.match(/\S*$/)[0], head = text.slice(0, text.length - last.length), typed = last.slice(1)
  if (last[0] === '#' || last[0] === '@') {
    if (typed && !isCue(typed)) return []
    const used = last[0] === '#' ? parseCue(head, now).tags.map((s) => s.toLowerCase()) : []
    const names = byUse(tasks.flatMap((t) => (last[0] === '#' ? t.tags ?? [] : t.category ? [t.category] : [])))
      .filter((s) => isCue(s) && s !== typed && !used.includes(s.toLowerCase()))
    return matches(names, typed).map((s) => ({ label: last[0] + s, text: head + last[0] + s + ' ' }))
  }

  const said = parseCue(text, now), word = fold(last)
  const out = said.day || last.length < 3 ? []
    : DAYS.filter((d) => d.startsWith(word) && d !== word).map((d) => ({ label: d, text: head + d + ' ' }))
  if (said.spans.length || words(text).join('').length < 3) return out
  const want = fold(oneLine(text)) + (last ? '' : ' ')
  return [...out, ...tasks.filter((t) => fold(oneLine(t.title)).startsWith(want))
    // Open ones first, in list order, then the last done.
    .sort((a, b) => order(b.done_at ?? Infinity, a.done_at ?? Infinity) || a.pos - b.pos || order(a.id, b.id))
    .map((t) => {
      const title = oneLine(t.title), tags = t.tags ?? [], at = t.category || null
      const length = t.minutes === 30 ? [] : [t.minutes % 60 ? t.minutes + 'm' : t.minutes / 60 + 'h']
      const full = [title, ...length, ...tags.map((s) => '#' + s), ...(at ? ['@' + at] : [])].join(' ')
      // Only what reads back as the same task: not a title with a cue in it ("Friday report").
      const r = parseCue(full, now)
      return full !== oneLine(text) && r.title === title && (r.minutes ?? 30) === t.minutes && r.tags.join() === tags.join()
        && r.category === at && !r.day && !r.time && { title, label: full, text: full }
    })
    .filter(Boolean).filter(once((x) => x.title.toLowerCase())).map(({ label, text }) => ({ label, text }))].slice(0, MOST)
}
