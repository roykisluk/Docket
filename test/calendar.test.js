// Every row of the calendar write model, against test/fake-caldav.js (which behaves as iCloud was seen to).
// Needs, besides the API test setup, `node test/fake-caldav.js` running; .dev.vars.example already points there:
//   BLOCKS_URL=http://localhost:8797/cal/  CALDAV_DEV=1  ICLOUD_USER=fake  ICLOUD_APP_PASSWORD=fake  CAL_PULL_MS=0
// Skipped when the fake is not running (and so always against the live site).
import { test } from 'node:test'
import assert from 'node:assert/strict'

const BASE = process.env.DOCKET_URL || 'http://localhost:8788'
const FAKE = 'http://localhost:8797'
const up = !process.env.DOCKET_URL && await fetch(FAKE + '/_/state').then(() => true, () => false)
const call = async (method, path, body) => {
  const r = await fetch(BASE + path, { method, body: body && JSON.stringify(body),
    headers: { authorization: 'Bearer example-token-change-me', 'content-type': 'application/json' } })
  return r.json()
}
const fake = (path, body) => fetch(FAKE + path, { method: body ? 'POST' : 'GET', body })
const event = async (id) => (await (await fake('/_/state')).json())[id + '.ics']
const sync = () => call('GET', '/api/sync?since=0')
const row = async (id) => (await sync()).tasks.find((t) => t.id === id)
const iso = (ms) => new Date(ms).toISOString().replace(/\.\d+Z$/, 'Z')
const T = '2030-01-15T07:00:00Z' // far future, so "already ended" never applies by accident
const opts = { skip: !up && 'fake CalDAV not running' }

test('drop, move, rename: one event, same file; un-schedule a future block deletes it', opts, async () => {
  const id = crypto.randomUUID()
  let r = await call('PATCH', `/api/tasks/${id}`, { title: 'DOCKET TEST', start: T, minutes: 30 })
  assert.equal(r.cal_dirty, 0)
  const gets = await (await fake('/_/gets')).text()
  await sync()
  assert.equal(await (await fake('/_/gets')).text(), gets, 'a pull reads no event Docket wrote itself')
  assert.match(await event(id), /DTSTART:20300115T070000Z\r\nDTEND:20300115T073000Z/)
  r = await call('PATCH', `/api/tasks/${id}`, { start: '2030-01-15T09:00:00Z', minutes: 60, title: 'DOCKET TEST moved' })
  assert.match(await event(id), /DTSTART:20300115T090000Z\r\nDTEND:20300115T100000Z[\s\S]*SUMMARY:DOCKET TEST moved/)
  await call('PATCH', `/api/tasks/${id}`, { pos: 5 }) // not a calendar field: no write, nothing owed
  assert.equal((await row(id)).cal_dirty, 0)
  r = await call('PATCH', `/api/tasks/${id}`, { start: null })
  assert.equal(r.cal_dirty, 0)
  assert.equal(await event(id), undefined)
  await call('DELETE', `/api/tasks/${id}`)
})

test('done deletes the event, un-done makes it again; a day-only start and a section have none; delete', opts, async () => {
  const id = crypto.randomUUID()
  await call('PATCH', `/api/tasks/${id}`, { title: 'DOCKET TEST', start: T })
  await call('PATCH', `/api/tasks/${id}`, { done_at: Date.now() })
  assert.equal(await event(id), undefined)
  await call('PATCH', `/api/tasks/${id}`, { done_at: null })
  assert.ok(await event(id))
  await call('PATCH', `/api/tasks/${id}`, { start: '2030-01-15' })
  assert.equal(await event(id), undefined)
  await call('PATCH', `/api/tasks/${id}`, { start: T })
  await call('DELETE', `/api/tasks/${id}`)
  assert.equal(await event(id), undefined)
  const sec = crypto.randomUUID()
  await call('PATCH', `/api/tasks/${sec}`, { title: 'DOCKET TEST section', kind: 'section', start: T })
  assert.equal(await event(sec), undefined)
  await call('DELETE', `/api/tasks/${sec}`)
})

test('a block that already ended keeps its event when it goes back to the list; done still deletes', opts, async () => {
  const id = crypto.randomUUID()
  await call('PATCH', `/api/tasks/${id}`, { title: 'DOCKET TEST past', start: iso(Date.now() - 3 * 3600e3), minutes: 60 })
  assert.ok(await event(id))
  const r = await call('PATCH', `/api/tasks/${id}`, { start: null })
  assert.equal(r.cal_dirty, 0)
  assert.ok(await event(id), 'record kept')
  await call('PATCH', `/api/tasks/${id}`, { start: T }) // scheduled again: a fresh event in the same file
  await call('PATCH', `/api/tasks/${id}`, { done_at: Date.now() })
  assert.equal(await event(id), undefined)
  await call('DELETE', `/api/tasks/${id}`)
})

test('412: an event changed in Calendar and moved in Docket before a pull → Docket wins via the weak ETag', opts, async () => {
  const id = crypto.randomUUID()
  await call('PATCH', `/api/tasks/${id}`, { title: 'DOCKET TEST', start: T })
  await fake(`/_/edit?id=${id}`, (await event(id)).replace('SUMMARY:DOCKET TEST', 'SUMMARY:edited elsewhere'))
  const r = await call('PATCH', `/api/tasks/${id}`, { start: '2030-01-15T11:00:00Z' })
  assert.equal(r.cal_dirty, 0)
  assert.match(await event(id), /DTSTART:20300115T110000Z[\s\S]*SUMMARY:DOCKET TEST\r\n/)
  await call('DELETE', `/api/tasks/${id}`)
})

test('Apple Calendar edits come back: move (TZID), rename, delete → list, all-day → that day; no write-back loop', opts, async () => {
  const id = crypto.randomUUID()
  await call('PATCH', `/api/tasks/${id}`, { title: 'DOCKET TEST', start: T })
  const moved = ['BEGIN:VCALENDAR', 'BEGIN:VEVENT', `UID:${id}`, 'SUMMARY:DOCKET TEST renamed',
    'DTSTART;TZID=Asia/Jerusalem:20300115T120000', 'DTEND;TZID=Asia/Jerusalem:20300115T131500', 'END:VEVENT', 'END:VCALENDAR'].join('\r\n')
  await fake(`/_/edit?id=${id}`, moved)
  let t = await row(id)
  assert.deepEqual([t.start, t.minutes, t.title, t.cal_dirty], ['2030-01-15T10:00:00Z', 75, 'DOCKET TEST renamed', 0])
  await sync()
  assert.equal(await event(id), moved, 'Docket did not write the event back')
  await fake(`/_/edit?id=${id}`, moved.replace(/DTSTART.*\r\nDTEND.*/, 'DTSTART;VALUE=DATE:20300116\r\nDTEND;VALUE=DATE:20300117'))
  await sync()
  t = await row(id)
  assert.equal(t.start, '2030-01-16')
  await sync() // the owed delete runs on the next sync
  assert.equal(await event(id), undefined)
  await call('PATCH', `/api/tasks/${id}`, { start: T })
  await fake(`/_/delete?id=${id}`)
  t = await row(id)
  assert.deepEqual([t.start, t.deleted], [null, 0]) // back to the list, never deleted by the calendar
  await call('DELETE', `/api/tasks/${id}`)
})

test('iCloud down: the task change is kept, cal_dirty = 1, the next sync writes the event; a PUT with no ETag', opts, async () => {
  const id = crypto.randomUUID()
  await fake('/_/fail?n=1')
  let r = await call('PATCH', `/api/tasks/${id}`, { title: 'DOCKET TEST', start: T })
  assert.deepEqual([r.start, r.cal_dirty], [T, 1])
  assert.equal(await event(id), undefined)
  assert.equal((await row(id)).cal_dirty, 0)
  assert.ok(await event(id))
  await fake('/_/noetag?on=1')
  r = await call('PATCH', `/api/tasks/${id}`, { minutes: 90 })
  await fake('/_/noetag?on=0')
  assert.equal(r.cal_dirty, 0)
  r = await call('PATCH', `/api/tasks/${id}`, { minutes: 45 }) // the ETag read back after the bare PUT works
  assert.equal(r.cal_dirty, 0)
  assert.match(await event(id), /DTEND:20300115T074500Z/)
  await call('DELETE', `/api/tasks/${id}`)
})

test("if iCloud never takes the GET's ETag, Docket still wins: write with no condition", opts, async () => {
  const id = crypto.randomUUID()
  await call('PATCH', `/api/tasks/${id}`, { title: 'DOCKET TEST', start: T })
  await fake(`/_/edit?id=${id}`, (await event(id)).replace('SUMMARY:DOCKET TEST', 'SUMMARY:edited elsewhere'))
  await fake('/_/opaque?on=1')
  const r = await call('PATCH', `/api/tasks/${id}`, { start: '2030-01-15T12:00:00Z' })
  const d = await call('PATCH', `/api/tasks/${id}`, { title: 'DOCKET TEST 2' })
  await fake(`/_/edit?id=${id}`, await event(id))
  const del = await call('PATCH', `/api/tasks/${id}`, { done_at: Date.now() })
  await fake('/_/opaque?on=0')
  assert.deepEqual([r.cal_dirty, d.cal_dirty, del.cal_dirty], [0, 0, 0])
  assert.equal(await event(id), undefined)
  await call('DELETE', `/api/tasks/${id}`)
})

test('iCloud down during a sync: the first failure stops the other retries and the pull', opts, async () => {
  const ids = [crypto.randomUUID(), crypto.randomUUID()]
  await fake('/_/fail?n=100')
  for (const id of ids) await call('PATCH', `/api/tasks/${id}`, { title: 'DOCKET TEST', start: T })
  await fake('/_/fail?n=5')
  await sync()
  assert.equal(await (await fake('/_/failleft')).text(), '4', 'one call, then stop')
  await fake('/_/fail?n=0')
  assert.deepEqual((await sync()).tasks.filter((t) => ids.includes(t.id)).map((t) => t.cal_dirty), [0, 0])
  for (const id of ids) await call('DELETE', `/api/tasks/${id}`)
})
