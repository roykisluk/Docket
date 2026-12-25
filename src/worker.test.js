// quickAdd's time zone shift, with fixed clocks (the API test checks the endpoint against a running Worker).
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { quickAdd } from './worker.js'

test('quick-add reads cues on the clock of TIME_ZONE, whatever the runtime clock', () => {
  const TZ = 'Asia/Jerusalem'
  const at = (iso) => Date.parse(iso)
  // 22:30 UTC on Thu 17 Dec is 00:30 Fri 18 Dec in Jerusalem: "tmrw" is Sat 19, 09:00 IST = 07:00 UTC
  assert.equal(quickAdd('x tmrw 9', at('2026-12-17T22:30:00Z'), TZ).start, '2026-12-19T07:00:00Z')
  assert.equal(quickAdd('x tmrw', at('2026-12-17T22:30:00Z'), TZ).start, '2026-12-19')
  // summer time (+3): 18:00 today
  assert.equal(quickAdd('x 18:00', at('2026-07-01T10:00:00Z'), TZ).start, '2026-07-01T15:00:00Z')
  // a time alone is the next one: 23:50 in Jerusalem is 21:50 UTC
  assert.equal(quickAdd('x 23:55', at('2026-12-17T21:50:00Z'), TZ).start, '2026-12-17T21:55:00Z')
  assert.equal(quickAdd('x 23:45', at('2026-12-17T21:50:00Z'), TZ).start, '2026-12-18T21:45:00Z')
  assert.equal(quickAdd('x 9:00', at('2026-12-31T21:50:00Z'), TZ).start, '2027-01-01T07:00:00Z')
  // from now, over midnight, and over the night of 26 Mar 2027 when 2:00 becomes 3:00
  assert.equal(quickAdd('x in 2 hours', at('2026-12-31T21:50:30Z'), TZ).start, '2026-12-31T23:50:00Z')
  assert.equal(quickAdd('x in 2 hours', at('2027-03-25T23:30:00Z'), TZ).start, '2027-03-26T01:30:00Z')
  assert.equal(quickAdd('x in 3 days', at('2026-12-31T22:30:00Z'), TZ).start, '2027-01-04')
  const r = quickAdd('  read paper 1h #lit @research', at('2026-12-17T10:00:00Z'), TZ)
  assert.deepEqual([r.title, r.tags, r.category, r.minutes, r.start], ['read paper', ['lit'], 'research', 60, null])
})
