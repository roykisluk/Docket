// API check against a running Worker with local D1:
//   npx wrangler d1 execute docket --local --file schema.sql   (once)
//   cp .dev.vars.example .dev.vars && npm run dev
//   node --test test/
import { test } from 'node:test'
import assert from 'node:assert/strict'

const BASE = process.env.DOCKET_URL || 'http://localhost:8788'
const TOKEN = process.env.DOCKET_TOKEN || 'example-token-change-me'
const TZ = process.env.DOCKET_TZ || 'Asia/Tokyo' // TIME_ZONE in .dev.vars.example; far from UTC on purpose
const call = async (method, path, body, token = TOKEN) => {
  const r = await fetch(BASE + path, { method, body: body && JSON.stringify(body),
    headers: { authorization: 'Bearer ' + token, 'content-type': 'application/json' } })
  return { status: r.status, body: await r.json() }
}

test('token required', async () => {
  assert.equal((await call('GET', '/api/sync', null, 'wrong')).status, 401)
  assert.equal((await fetch(BASE + '/api/sync')).status, 401)
  assert.equal((await call('GET', '/api/sync')).status, 200)
})

test('patch merges fields, sync returns only newer rows, delete is kept as a tombstone', async () => {
  const id = crypto.randomUUID()
  const { body: { rev: since } } = await call('GET', '/api/sync?since=0')
  assert.equal((await call('PATCH', `/api/tasks/${id}`, { start: null })).status, 400) // new task needs a title
  let r = await call('PATCH', `/api/tasks/${id}`, { title: 'test task', tags: ['paper'], minutes: 45 })
  assert.equal(r.status, 200)
  assert.deepEqual([r.body.title, r.body.tags, r.body.minutes, r.body.start], ['test task', ['paper'], 45, null])
  // date-only on purpose: with the calendar on, a timed start would put a real event in Blocks on every live run
  r = await call('PATCH', `/api/tasks/${id}`, { start: '2026-12-17' })
  assert.deepEqual([r.body.title, r.body.minutes, r.body.start], ['test task', 45, '2026-12-17']) // others untouched
  assert.equal(r.body.cal_etag, undefined) // server-only fields stay out
  const s = await call('GET', `/api/sync?since=${since}`)
  assert.deepEqual(s.body.tasks.map((t) => t.id), [id]) // one row, latest state
  assert.equal(s.body.rev, r.body.rev)
  assert.equal((await call('DELETE', `/api/tasks/${id}`)).body.deleted, 1)
  const after = await call('GET', `/api/sync?since=${s.body.rev}`)
  assert.deepEqual(after.body.tasks.map((t) => [t.id, t.deleted]), [[id, 1]])
})

test('a title can have 5000 characters, not 5001', async () => {
  const id = crypto.randomUUID(), long = 'א'.repeat(5000)
  assert.equal((await call('PATCH', `/api/tasks/${id}`, { title: long })).body.title, long)
  assert.equal((await call('PATCH', `/api/tasks/${id}`, { title: long + 'x' })).status, 400)
  assert.equal((await call('POST', '/api/quick-add', { text: long + 'x' })).status, 400)
  await call('DELETE', `/api/tasks/${id}`)
})

test('refuses fields it does not own or cannot read', async () => {
  const id = crypto.randomUUID()
  for (const bad of [{ title: 'x', rev: 1 }, { title: 'x', cal_etag: 'e' }, { title: 'x', constructor: 1 },
    { title: '' }, { title: 'x', start: '2026-13-45' }, { title: 'x', minutes: 0 }, { title: 'x', tags: 'paper' }])
    assert.equal((await call('PATCH', `/api/tasks/${id}`, bad)).status, 400, JSON.stringify(bad))
  assert.equal((await call('PATCH', '/api/tasks/NOT-A-UUID', { title: 'x' })).status, 400)
  assert.equal((await call('DELETE', `/api/tasks/${id}`)).status, 404)
})

test('a section is a row with kind = section; kind takes only null or section', async () => {
  const id = crypto.randomUUID()
  let r = await call('PATCH', `/api/tasks/${id}`, { title: 'Paper', kind: 'section', pos: 3 })
  assert.deepEqual([r.status, r.body.kind, r.body.pos], [200, 'section', 3])
  r = await call('PATCH', `/api/tasks/${id}`, { kind: null })
  assert.equal(r.body.kind, null)
  assert.equal((await call('PATCH', `/api/tasks/${id}`, { kind: 'folder' })).status, 400)
  const t = await call('PATCH', `/api/tasks/${crypto.randomUUID()}`, { title: 'plain' })
  await call('DELETE', `/api/tasks/${t.body.id}`)
  await call('DELETE', `/api/tasks/${id}`)
  assert.equal(t.body.kind, null) // tasks made without kind are tasks
})

test('quick-add parses a cue line on the days of TIME_ZONE and creates the task', async () => {
  assert.equal((await call('POST', '/api/quick-add', { text: '  ' })).status, 400)
  // a day without a time: no calendar event on live runs (src/worker.test.js covers timed cues and the UTC shift)
  let r = await call('POST', '/api/quick-add', { text: 'quick test tmrw 45m #qa @tests' })
  assert.equal(r.status, 200)
  const { id, title, tags, category, minutes, start } = r.body
  assert.deepEqual([title, tags, category, minutes], ['quick test', ['qa'], 'tests', 45])
  const inZone = (d, o) => new Intl.DateTimeFormat('en-CA', { timeZone: TZ, ...o }).format(d)
  const tomorrow = inZone(Date.now() + 864e5, { year: 'numeric', month: '2-digit', day: '2-digit' })
  assert.equal(start, tomorrow)
  assert.equal((await call('DELETE', `/api/tasks/${id}`)).status, 200)
  r = await call('POST', '/api/quick-add', { text: 'plain line' })
  assert.deepEqual([r.body.title, r.body.start, r.body.minutes], ['plain line', null, 30])
  assert.equal((await call('DELETE', `/api/tasks/${r.body.id}`)).status, 200)
})
