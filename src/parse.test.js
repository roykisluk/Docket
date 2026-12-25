// node --test src/   (TZ fixed so local dates are stable)
process.env.TZ = 'Asia/Jerusalem'
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { parseCue } from './parse.js'

const now = new Date(2026, 11, 16, 10, 0) // Wed 16 Dec 2026, 10:00
const at = (o) => (o.start ? `${o.start.getDate()}/${o.start.getMonth() + 1} ${o.start.getHours()}:${String(o.start.getMinutes()).padStart(2, '0')}` : o.date ? `${o.date.getDate()}/${o.date.getMonth() + 1}` : null)

test('cue table', () => {
  let r = parseCue('write intro tmrw 9', now)
  assert.equal(r.title, 'write intro'); assert.equal(at(r), '17/12 9:00'); assert.equal(r.minutes, null)
  r = parseCue('call bank tue 18 45m', now)
  assert.equal(r.title, 'call bank'); assert.equal(at(r), '22/12 18:00'); assert.equal(r.minutes, 45)
  r = parseCue('read chapter fri', now)
  assert.equal(r.title, 'read chapter'); assert.equal(at(r), '18/12'); assert.equal(r.start, undefined)
  r = parseCue('seminar prep today 14:30 1.5h', now)
  assert.equal(r.title, 'seminar prep'); assert.equal(at(r), '16/12 14:30'); assert.equal(r.minutes, 90)
  r = parseCue('fix table 3 #paper @research', now)
  assert.equal(r.title, 'fix table 3'); assert.deepEqual(r.tags, ['paper']); assert.equal(r.category, 'research'); assert.equal(at(r), null)
})

test('edges', () => {
  assert.equal(at(parseCue('x tmrw 6', now)), '17/12 6:00') // 24-hour clock
  assert.equal(at(parseCue('x wed 9', now)), '23/12 9:00') // same weekday, time passed -> next week
  assert.equal(at(parseCue('x wed 18', now)), '16/12 18:00')
  assert.equal(parseCue('x tmrw 25', now).title, 'x 25') // not an hour
  assert.equal(at(parseCue('x 14:30', now)), '16/12 14:30') // a time with no day word is today
  assert.deepEqual(parseCue('x #מאמר', now).tags, ['מאמר'])
  assert.equal(parseCue('x tmrw fri 9', now).title, 'x fri 9') // only the first day word counts
  // a range of hours: start and length
  let r = parseCue('write fri 9-12 #paper', now)
  assert.deepEqual([r.title, at(r), r.minutes, r.tags], ['write', '18/12 9:00', 180, ['paper']])
  r = parseCue('x tmrw 9:30–11', now) // en dash (iOS smart punctuation)
  assert.deepEqual([r.title, at(r), r.minutes], ['x', '17/12 9:30', 90])
  r = parseCue('x 14:30-16', now) // no day word: today, only when the start has minutes
  assert.deepEqual([r.title, at(r), r.minutes], ['x', '16/12 14:30', 90])
  assert.deepEqual([parseCue('x tmrw 22-24', now).minutes, at(parseCue('x tmrw 22-24', now))], [120, '17/12 22:00'])
  for (const s of ['read pages 9-12', 'x 2026-12-18', 'x 9-']) assert.deepEqual([parseCue(s, now).title, at(parseCue(s, now))], [s, null])
  assert.equal(parseCue('x fri 12-9', now).title, 'x 12-9') // ends before it starts: not a time
  assert.equal(parseCue('x fri 9-25', now).title, 'x 9-25')
  assert.deepEqual(parseCue('a #b c', now).spans, [{ start: 2, end: 4, kind: 'tag' }])
})
