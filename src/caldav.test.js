import { test } from 'node:test'
import assert from 'node:assert/strict'
import { eventIcs, readEvent, fold, strong } from './caldav.js'

const task = { id: 'a1b2c3d4-0000-4000-8000-000000000001', title: 'Write, review; ship\\now', start: '2026-12-17T07:00:00Z', minutes: 45 }

test('event text: UTC times, end, escaped title, alert 5 min before, docket URL; reads back the same', () => {
  const ics = eventIcs(task, Date.UTC(2026, 11, 16))
  assert.match(ics, /\r\nDTSTART:20261217T070000Z\r\nDTEND:20261217T074500Z\r\n/)
  assert.match(ics, /SUMMARY:Write\\, review\\; ship\\\\now\r\n/)
  assert.match(ics, /TRIGGER:-PT5M/)
  assert.match(ics, /URL:docket:\/\/task\/a1b2c3d4-/)
  assert.equal((ics.match(/BEGIN:VALARM/g) || []).length, 1)
  assert.deepEqual(readEvent(ics), { title: task.title, start: task.start, minutes: 45 })
})

test('long and Hebrew titles fold at 75 octets and unfold back', () => {
  const title = 'משימה ארוכה מאוד – 📌 '.repeat(230)
  const ics = eventIcs({ ...task, title })
  for (const l of ics.split('\r\n')) assert.ok(new TextEncoder().encode(l).length <= 75, l)
  assert.equal(readEvent(ics).title, title)
  assert.equal(fold('x'.repeat(75)), 'x'.repeat(75))
})

test('Calendar.app style: TZID local times, DURATION, all-day, floating; VALARM fields ignored', () => {
  const ev = (lines) => ['BEGIN:VCALENDAR', 'BEGIN:VTIMEZONE', 'TZID:Asia/Jerusalem', 'BEGIN:STANDARD', 'DTSTART:19700101T020000',
    'END:STANDARD', 'END:VTIMEZONE', 'BEGIN:VEVENT', ...lines, 'BEGIN:VALARM', 'DESCRIPTION:alarm', 'TRIGGER:-PT5M', 'END:VALARM',
    'END:VEVENT', 'END:VCALENDAR'].join('\r\n')
  // Israel is UTC+2 in December, UTC+3 in July
  assert.deepEqual(readEvent(ev(['SUMMARY:Moved', 'DTSTART;TZID=Asia/Jerusalem:20261217T100000', 'DTEND;TZID=Asia/Jerusalem:20261217T113000'])),
    { title: 'Moved', start: '2026-12-17T08:00:00Z', minutes: 90 })
  assert.equal(readEvent(ev(['DTSTART;TZID="Asia/Jerusalem":20260715T100000', 'DURATION:PT1H'])).start, '2026-07-15T07:00:00Z')
  assert.equal(readEvent(ev(['DTSTART;TZID=Asia/Jerusalem:20260715T100000', 'DURATION:PT1H'])).minutes, 60)
  assert.deepEqual(readEvent(ev(['SUMMARY:x', 'DTSTART;VALUE=DATE:20261218', 'DTEND;VALUE=DATE:20261219'])), { title: 'x', start: '2026-12-18' })
  assert.equal(readEvent(ev(['DTSTART:20261217T100000', 'DTEND:20261217T103000']), 'Asia/Jerusalem').start, '2026-12-17T08:00:00Z') // floating = home zone
  assert.equal(readEvent(ev(['DTSTART;TZID=Nowhere/Else:20261217T100000']), 'Asia/Jerusalem').start, '2026-12-17T08:00:00Z')
  assert.equal(readEvent('BEGIN:VCALENDAR\r\nEND:VCALENDAR'), null)
})

test('ETags: weak and strong forms compare equal', () => {
  assert.equal(strong('W/"abc"'), '"abc"')
  assert.equal(strong('"abc"'), '"abc"')
  assert.equal(strong(null), null)
})
