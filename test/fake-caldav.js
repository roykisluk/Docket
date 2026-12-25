// A stand-in for an iCloud calendar, for test/calendar.test.js. Behaves as iCloud was seen to in December 2026:
// PUT answers a strong ETag, GET a weak one (W/"…"), If-Match compares strongly, If-None-Match: * on an existing
// event and a stale If-Match give 412, sync-collection reports deletions as 404.
// Run: node test/fake-caldav.js   (port 8797; the address in .dev.vars.example)
// Test-only controls under /_/: state, gets (GETs so far), opaque, edit (as Calendar.app would), delete, fail (next n requests 503), noetag.
import http from 'node:http'

const events = new Map() // name -> { ics, n }
const log = [] // [seq, name]; sync token = seq
let seq = 0, failNext = 0, noEtag = false, gets = 0, opaque = false
const etag = (e) => `"e${e.n}"`
const bump = (name) => log.push([++seq, name])

const server = http.createServer(async (req, res) => {
  let body = ''
  for await (const c of req) body += c
  const url = new URL(req.url, 'http://x')
  const send = (status, text = '', headers = {}) => { res.writeHead(status, headers); res.end(text) }
  if (url.pathname.startsWith('/_/')) {
    const name = url.searchParams.get('id') + '.ics'
    switch (url.pathname) {
      case '/_/state': return send(200, JSON.stringify(Object.fromEntries([...events].map(([k, v]) => [k, v.ics]))))
      case '/_/edit': { const e = events.get(name); if (!e) return send(404); e.ics = body; e.n = ++seq * 1000; bump(name); return send(200) }
      case '/_/delete': events.delete(name); bump(name); return send(200)
      case '/_/gets': return send(200, String(gets))
      case '/_/failleft': return send(200, String(failNext))
      case '/_/fail': failNext = +url.searchParams.get('n'); return send(200)
      case '/_/noetag': noEtag = url.searchParams.get('on') === '1'; return send(200)
      case '/_/opaque': opaque = url.searchParams.get('on') === '1'; return send(200) // GET's ETag never matches
      case '/_/reset': events.clear(); failNext = 0; noEtag = false; opaque = false; return send(200)
    }
  }
  if (req.headers.authorization !== 'Basic ' + btoa('fake:fake')) return send(401)
  if (failNext > 0) { failNext--; return send(503) }
  const name = url.pathname.split('/').pop()
  const e = events.get(name)
  const ifMatch = req.headers['if-match'], ifNone = req.headers['if-none-match']
  if (req.method === 'GET') gets++
  if (req.method === 'GET') return e ? send(200, e.ics, { etag: opaque ? `W/"g${seq}"` : 'W/' + etag(e) }) : send(404)
  if (req.method === 'PROPFIND') return send(207, `<d:multistatus xmlns:d="DAV:"><d:response><d:propstat><d:prop><d:sync-token>tok-${seq}</d:sync-token></d:prop></d:propstat></d:response></d:multistatus>`)
  if (req.method === 'PUT') {
    if (ifNone === '*' && e) return send(412)
    if (ifMatch && (!e || ifMatch !== etag(e))) return send(412)
    const n = ++seq * 1000
    events.set(name, { ics: body, n })
    bump(name)
    return send(e ? 204 : 201, '', noEtag ? {} : { etag: etag({ n }) })
  }
  if (req.method === 'DELETE') {
    if (!e) return send(404)
    if (ifMatch && ifMatch !== etag(e)) return send(412)
    events.delete(name); bump(name)
    return send(204)
  }
  if (req.method === 'REPORT') {
    const since = +(body.match(/<d:sync-token>([^<]*)</)?.[1]?.replace('tok-', '') || 0)
    const names = [...new Set(log.filter(([s]) => s > since).map(([, n]) => n))]
    const items = names.map((n) => events.has(n)
      ? `<d:response><d:href>/cal/${n}</d:href><d:propstat><d:prop><d:getetag>${etag(events.get(n)).replace(/"/g, '&quot;')}</d:getetag></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>`
      : `<d:response><d:href>/cal/${n}</d:href><d:status>HTTP/1.1 404 Not Found</d:status></d:response>`)
    return send(207, `<?xml version="1.0"?><d:multistatus xmlns:d="DAV:">${items.join('')}<d:sync-token>tok-${seq}</d:sync-token></d:multistatus>`)
  }
  send(405)
})
server.listen(8797, () => console.log('fake CalDAV on http://localhost:8797/cal/'))
