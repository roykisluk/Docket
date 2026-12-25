// End-to-end check of the web page: two devices against one Worker, Mac (mouse) and iPhone (emulated touch).
// Adds a task, drags it, moves it, sends it back, ticks it, deletes it; each step must show on the other device.
// Needs puppeteer-core (not a dependency: `npm i --no-save puppeteer-core`) and Chrome for Testing at CHROME
// (default: the puppeteer cache path below). Takes ~2-3 min (30 s polls).
//   node scripts/e2e.mjs                                                    # local wrangler dev, test token
//   node scripts/e2e.mjs https://docket.example.com/ ~/.config/docket/token  # live (leaves one deleted row)
import puppeteer from 'puppeteer-core'
import { readFileSync } from 'node:fs'
const BASE = process.argv[2] || 'http://localhost:8788/'
const TOKEN = process.argv[3] ? readFileSync(process.argv[3], 'utf8').trim() : 'example-token-change-me'
const NAME = 'e2e check ' + Date.now()
const browser = await puppeteer.launch({ headless: true, executablePath: process.env.CHROME || process.env.HOME +
  '/.cache/puppeteer/chrome/mac_arm-148.0.7778.97/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing' })
const t0 = Date.now(), log = (...a) => console.log(((Date.now() - t0) / 1000).toFixed(1) + 's', ...a)
const errors = []
async function device(viewport) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  p.on('pageerror', (e) => errors.push(e.message)); p.on('console', (m) => m.type() === 'error' && errors.push(m.text()))
  await p.setViewport(viewport)
  await p.goto(BASE); await p.waitForSelector('#login:not([hidden])')
  await p.type('#token', TOKEN); await p.keyboard.press('Enter')
  await p.waitForFunction(() => document.querySelector('#login').hidden)
  return p
}
const state = (p) => p.evaluate((n) => Object.values(JSON.parse(localStorage['docket.tasks'])).find((t) => t.title === n), NAME)
const until = async (what, f, ms = 45000) => { const end = Date.now() + ms
  while (Date.now() < end) { if (await f()) return log('ok:', what); await new Promise((r) => setTimeout(r, 500)) }
  throw new Error('timeout: ' + what) }
const center = async (p, sel) => p.$eval(sel, (e) => { const r = e.getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2] })

const mac = await device({ width: 1280, height: 800 })
const phone = await device({ width: 390, height: 844, isMobile: true, hasTouch: true, deviceScaleFactor: 3 })
log('both logged in')

// 1. add on the Mac -> appears on the phone within a poll
await mac.type('#cue', NAME + ' 45m #e2e'); await mac.keyboard.press('Enter')
await until('mac sent it', async () => (await mac.evaluate(() => localStorage['docket.pending'])) === '{}')
await until('phone lists it', () => phone.evaluate((n) => [...document.querySelectorAll('#list .ttl')].some((e) => e.textContent === n), NAME))

// 2. phone: long-press drag onto the timeline -> a block on the Mac
const li = `#list .task[data-id="${(await state(phone)).id}"]`
const [x0, y0] = await center(phone, li)
const cal = await phone.$eval('#cal', (e) => { const r = e.getBoundingClientRect(); return [r.x + r.width / 2, r.y + 300] })
await phone.touchscreen.touchStart(x0, y0); await new Promise((r) => setTimeout(r, 600))
for (let i = 1; i <= 12; i++) { await phone.touchscreen.touchMove(x0 + (cal[0] - x0) * i / 12, y0 + (cal[1] - y0) * i / 12); await new Promise((r) => setTimeout(r, 30)) }
await phone.touchscreen.touchEnd()
const placed = await state(phone)
if (!placed.start || placed.start.length <= 10) throw new Error('phone drag did not place a timed block: ' + placed.start)
const count = () => phone.$$eval('#cal .blk', (b, n) => b.filter((e) => e.textContent.includes(n)).length, NAME)
log('phone placed at', placed.start, 'blocks right away:', await count())
await new Promise((r) => setTimeout(r, 1000)); const c = await count(); log('blocks after 1 s:', c)
if (c !== 1) throw new Error('expected one block on the phone, got ' + c)
await until('mac shows the block', () => mac.evaluate((n) => [...document.querySelectorAll('#cal .blk')].some((e) => e.textContent.includes(n)), NAME))

// 3. mac: move the block down by mouse -> new time on the phone
const blk = await mac.evaluateHandle((n) => [...document.querySelectorAll('#cal .blk')].find((e) => e.textContent.includes(n)), NAME)
await blk.evaluate((e) => e.scrollIntoView({ block: 'center' }))
const b = await blk.boundingBox(); log('mac block box', JSON.stringify(b))
await mac.mouse.move(b.x + b.width / 2, b.y + 8); await mac.mouse.down()
for (let i = 1; i <= 10; i++) { await mac.mouse.move(b.x + b.width / 2, b.y + 8 + i * 8); await new Promise((r) => setTimeout(r, 30)) }
await mac.mouse.up(); await new Promise((r) => setTimeout(r, 300))
const moved = await state(mac)
if (moved.start === placed.start) throw new Error('mac move did not change start')
log('mac moved to', moved.start)
await until('phone sees the move', async () => (await state(phone)).start === moved.start)

// 4. phone: tap the block -> Back to list; mac: tick done
const pb = await phone.evaluateHandle((n) => [...document.querySelectorAll('#cal .blk')].find((e) => e.textContent.includes(n)), NAME)
const pbb = await pb.boundingBox(); await phone.touchscreen.tap(pbb.x + pbb.width / 2, pbb.y + pbb.height / 2)
await phone.waitForSelector('#sheet:not([hidden]) #back:not([hidden])'); await phone.tap('#back')
if ((await state(phone)).start !== null) throw new Error('back to list failed')
await until('mac sees it back in the list', async () => (await state(mac)).start === null)
await mac.click(`#list .task[data-id="${moved.id}"] .box`)
await until('phone sees it done', async () => !!(await state(phone)).done_at)

// 5. clean up: delete from the phone (two taps)
await phone.$eval('#list details', (d) => { d.open = true })
await phone.tap(`#list .task[data-id="${moved.id}"] .ttl`)
await phone.waitForSelector('#sheet:not([hidden])'); await phone.tap('#del'); await phone.tap('#del')
await until('mac sees it deleted', async () => (await state(mac)).deleted === 1)
console.log(errors.length ? 'PAGE ERRORS:\n' + errors.join('\n') : 'no page errors')
await browser.close()
