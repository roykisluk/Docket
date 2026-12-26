// Docket page: task list left, timeline right. The server is the truth; this page keeps a copy in
// localStorage, sends only the fields it changed (one request at a time, in order) and polls /api/sync.
import 'temporal-polyfill/global'
import { Calendar } from 'fullcalendar'
import timeGridPlugin from 'fullcalendar/timegrid'
import interactionPlugin, { Draggable } from 'fullcalendar/interaction'
import classicThemePlugin from 'fullcalendar/themes/classic'
import 'fullcalendar/skeleton.css'
import 'fullcalendar/themes/classic/theme.css'
import 'fullcalendar/themes/classic/palette.css'
import { parseCue, TITLE_MAX } from './parse.js'
import { suggest } from './suggest.js'

const $ = (s) => document.querySelector(s)
const load = (k, d) => JSON.parse(localStorage.getItem('docket.' + k) ?? 'null') ?? d
const keep = (k, v) => localStorage.setItem('docket.' + k, JSON.stringify(v))
const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c])
const pad = (n) => String(n).padStart(2, '0')
const ymd = (d) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}` // local day
const iso = (d) => d.toISOString().replace(/\.\d{3}Z$/, 'Z') // timed block, UTC

let token = load('token', '')
let tasks = load('tasks', {}) // id -> task, as the server last sent it plus local edits
let rev = load('rev', 0) // sync cursor
let pending = load('pending', {}) // id -> fields changed here and not yet accepted by the server
let delay = load('delay', 350)
document.body.dataset.layout = load('layout', 'side')
// Until one sync has worked on this device, an empty list means "not loaded", not "nothing to do".
let reached = rev > 0 || Object.keys(tasks).length > 0, lastErr = ''
const save = () => { keep('tasks', tasks); keep('rev', rev); keep('pending', pending) }

// ---------- sync ----------
async function call(method, path, body) {
  const r = await fetch(path, {
    method, body: body && JSON.stringify(body),
    headers: { authorization: 'Bearer ' + token, ...(body && { 'content-type': 'application/json' }) },
  })
  if (r.status === 401) { showLogin('The server refused this token. Check it and paste it again.'); throw new Error('unauthorized') }
  if (!r.ok) throw Object.assign(new Error(`${method} ${path}: ${r.status} ${await r.text()}`), { status: r.status })
  return r.json()
}

let busy = false, again = false
async function kick() {
  if (!token) return showLogin()
  if (busy) { again = true; return }
  busy = true
  try {
    do {
      again = false
      for (const id of Object.keys(pending)) {
        const sent = pending[id]
        let row = null
        // ponytail: a change the server refuses (400) is dropped so it cannot block the queue; client and
        // server validate the same fields, so this should not happen. A refused new task stays local only.
        try { row = await call('PATCH', '/api/tasks/' + id, sent) } catch (e) {
          if (e.status !== 400) throw e
          console.warn('refused', id, sent, e)
          $('#refused').hidden = false
          $('#refused').textContent = `“${(tasks[id]?.title ?? id).slice(0, 40)}”: the server refused a change; it is only on this device. Tap to hide.`
        }
        if (pending[id] === sent) { delete pending[id]; if (row) tasks[id] = row } // else a newer local edit waits its turn
      }
      const r = await call('GET', '/api/sync?since=' + rev)
      if (r.rev < rev) { rev = 0; again = true; continue } // server was reset: fetch everything
      for (const t of r.tasks) if (!pending[t.id]) tasks[t.id] = t
      rev = r.rev
    } while (again || Object.keys(pending).length)
    setStatus(''); reached = true; lastErr = ''
  } catch (e) {
    console.warn(e); lastErr = e.message
    setStatus(Object.keys(pending).length ? 'Offline: ' + Object.keys(pending).length + ' change(s) not sent yet' : 'Offline')
  } finally {
    busy = false; save(); render()
  }
}
function setStatus(msg) { $('#sync').hidden = !msg; $('#sync').title = msg; $('#sync').textContent = msg ? '●' : '' }

function change(id, fields) {
  tasks[id] = { ...tasks[id], ...fields }
  pending[id] = { ...pending[id], ...fields } // a new object, so kick() can tell it changed in flight
  save(); render(); kick()
}
const backToList = (id) => change(id, { start: null, pos: -Date.now() })

// ---------- what is where ----------
const live = () => Object.values(tasks).filter((t) => !t.deleted && !t.kind) // sections are the native app's
const timed = (t) => t.start?.length > 10
const overdue = (t) => !t.done_at && !!t.start &&
  (timed(t) ? Date.parse(t.start) + t.minutes * 60000 < Date.now() : t.start < ymd(new Date()))
// One hue per category (or first tag), shared by list chips and timeline blocks.
const label = (t) => t.category ? '@' + t.category : t.tags?.[0] ? '#' + t.tags[0] : ''
const hue = (t) => { const s = label(t); let h = 0; for (const c of s) h += c.charCodeAt(0); return s ? 'h-' + (h % 4) : 'h-none' }

function toEvent(t) {
  const base = { id: t.id, title: t.title, extendedProps: { id: t.id },
    className: t.done_at ? 'done' : overdue(t) ? 'over' : '' }
  if (!timed(t)) return { ...base, start: t.start, allDay: true, durationEditable: false }
  const start = new Date(t.start)
  return { ...base, start, end: new Date(+start + t.minutes * 60000) }
}

// ---------- render ----------
let selected = null
let held = false, owed = false // don't redraw under a finger: a drag in progress would be lost
function render() {
  if (held || document.body.classList.contains('dragging')) { owed = true; return }
  owed = false
  const all = live()
  const row = (t) => `<li class="task${overdue(t) ? ' over' : ''}${t.done_at ? ' done' : ''}${selected === t.id ? ' sel' : ''}" data-id="${t.id}" tabindex="0">
    <button class="box" aria-label="${t.done_at ? 'Mark not done' : 'Mark done'}"></button><span class="ttl">${esc(t.title)}</span>
    ${label(t) ? `<span class="tag ${hue(t)}">${esc(label(t))}</span>` : ''}<span class="min">${overdue(t) ? when(t) : t.minutes + 'm'}</span></li>`
  const over = all.filter(overdue).sort((a, b) => a.start.localeCompare(b.start))
  const back = all.filter((t) => !t.start && !t.done_at).sort((a, b) => a.pos - b.pos)
  const today = new Date().setHours(0, 0, 0, 0)
  const done = all.filter((t) => t.done_at >= today).sort((a, b) => b.done_at - a.done_at)
  const open = $('#list details')?.open
  $('#list').innerHTML = (over.length ? `<h3 class="over">Overdue <b>${over.length}</b></h3><ul>${over.map(row).join('')}</ul>` : '') +
    `<h3>Backlog <b>${back.length}</b></h3><ul>${back.map(row).join('')}</ul>` +
    (back.length ? '' : `<p class="empty">${reached ? 'Nothing waiting. Type a task above.'
      : lastErr ? `Can't reach Docket (${esc(lastErr)}). Trying again every 30 s.` : 'Loading…'}</p>`) +
    (done.length ? `<details${open ? ' open' : ''}><summary><h3>Done today <b>${done.length}</b></h3></summary><ul>${done.map(row).join('')}</ul></details>` : '')
  calendar.refetchEvents()
  if (sheetId && !tasks[sheetId] || tasks[sheetId]?.deleted) hideSheet()
}
const when = (t) => { // an overdue block from today shows its time, older ones their weekday
  const d = timed(t) ? new Date(t.start) : new Date(t.start + 'T12:00')
  return timed(t) && ymd(d) === ymd(new Date()) ? `${pad(d.getHours())}:${pad(d.getMinutes())}` : d.toLocaleDateString('en-GB', { weekday: 'short' })
}

for (const t of ['pointerdown', 'touchstart']) document.addEventListener(t, () => { held = true }, { capture: true, passive: true })
for (const t of ['pointerup', 'touchend', 'touchcancel']) document.addEventListener(t, () => { held = false; if (owed) setTimeout(render) }, { capture: true, passive: true })

// ---------- timeline ----------
const place = (ev) => ({ start: ev.allDay ? ymd(ev.start) : iso(ev.start) })
const DATES = { day: 'numeric', month: 'short' }
const calendar = new Calendar($('#cal'), {
  plugins: [timeGridPlugin, interactionPlugin, classicThemePlugin],
  initialView: load('view', 'timeGridDay'),
  // One compact bar of our own (#bar) replaces FullCalendar's two-row toolbar; Day view drops its date header.
  headerToolbar: false,
  // Several days: the column headers name the weekdays, so the title is dates only and fits a phone.
  views: { timeGridDay: { dayHeaders: false }, timeGrid3: { type: 'timeGrid', duration: { days: 3 }, titleFormat: DATES }, timeGridWeek: { titleFormat: DATES } },
  dayHeaderFormat: { weekday: 'short', day: 'numeric' }, allDayText: 'all day',
  // v7 class names are hashed, so task blocks get a stable class for CSS and tests
  eventClass: (arg) => { const t = tasks[arg.event.extendedProps.id]; return t ? 'blk ' + hue(t) : '' },
  slotHeaderFormat: { hour: '2-digit', minute: '2-digit', hour12: false },
  eventTimeFormat: { hour: '2-digit', minute: '2-digit', hour12: false },
  titleFormat: { weekday: 'short', day: 'numeric', month: 'short' },
  height: '100%', snapDuration: '00:15',
  scrollTime: pad(Math.max(6, new Date().getHours() - 1)) + ':00', nowIndicator: true,
  firstDay: 0, allDaySlot: true, editable: true, droppable: true, dragScroll: true,
  longPressDelay: delay, eventLongPressDelay: delay, selectLongPressDelay: delay,
  events: (_info, ok) => ok(live().filter((t) => t.start).map(toEvent)),
  eventReceive(info) { // a task dropped from the list; our own render draws the block
    const id = info.event.extendedProps.id, fields = place(info.event)
    info.revert(); selected = null; change(id, fields)
  },
  eventDrop(info) { change(info.event.id, place(info.event)) },
  eventResize(info) { change(info.event.id, { minutes: Math.round((info.event.end - info.event.start) / 60000) }) },
  eventDragStart() { document.body.classList.add('dragging') },
  eventDragStop(info) {
    document.body.classList.remove('dragging')
    const r = $('#list').getBoundingClientRect()
    if (ptr.x >= r.left && ptr.x <= r.right && ptr.y >= r.top && ptr.y <= r.bottom) setTimeout(() => backToList(info.event.id))
    else if (owed) setTimeout(render)
  },
  eventClick(info) { selected = null; showSheet(info.event.id) },
  dateClick(info) { // tap a task, then tap a slot
    if (!selected || !tasks[selected]) return
    const id = selected; selected = null
    change(id, { start: info.allDay ? ymd(info.date) : iso(info.date) })
  },
  datesSet(info) {
    keep('view', info.view.type)
    $('#title').textContent = info.view.title
    for (const b of document.querySelectorAll('#bar [data-v]')) b.classList.toggle('on', b.dataset.v === info.view.type)
  },
})

// Last pointer position during a drag: hit-test for "dropped on the list".
const ptr = { x: -1, y: -1 }
const track = (e) => { const p = e.touches ? e.touches[0] || e.changedTouches[0] : e; ptr.x = p.clientX; ptr.y = p.clientY }
for (const t of ['pointermove', 'touchmove', 'touchend', 'mousemove']) document.addEventListener(t, track, { passive: true, capture: true })

let draggable
function makeDraggable() {
  draggable?.destroy()
  draggable = new Draggable($('#list'), {
    itemSelector: '.task:not(.done)', longPressDelay: delay,
    eventData: (el) => {
      const t = tasks[el.dataset.id]
      return { title: t.title, duration: { minutes: t.minutes }, extendedProps: { id: t.id } }
    },
  })
}

// ---------- list taps ----------
function pick(id) {
  selected = selected === id ? null : id
  selected ? showSheet(id) : hideSheet()
  render()
}
$('#list').addEventListener('click', (e) => {
  const li = e.target.closest('.task'); if (!li) return
  const t = tasks[li.dataset.id]
  if (e.target.closest('.box')) return change(t.id, { done_at: t.done_at ? null : Date.now() })
  pick(t.id)
})
$('#list').addEventListener('keydown', (e) => { // keyboard: Enter or Space on a row opens it, like a tap
  if (!e.target.matches('.task') || (e.key !== 'Enter' && e.key !== ' ')) return
  e.preventDefault(); const id = e.target.dataset.id
  pick(id); $(`#list .task[data-id="${id}"]`)?.focus()
})
document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && sheetId) hideSheet() })

// ---------- sheet: actions on one task ----------
let sheetId = null
function showSheet(id) {
  const t = tasks[id]; sheetId = id
  $('#sheet-title').value = t.title
  $('#sheet-hint').hidden = selected !== id
  $('#back').hidden = !t.start || selected === id // picking keeps the bar on one row on a phone; Back is on the block
  $('#sheet').classList.toggle('pick', selected === id)
  $('#done').textContent = t.done_at ? 'Not done' : 'Done'
  $('#del').textContent = 'Delete'
  $('#sheet').hidden = false
}
function hideSheet() {
  sheetId = null; $('#sheet').hidden = true
  if (selected) { selected = null; render() }
}
// A title over the limit is not saved: the browser's own bubble says so and the text stays in its box.
function tooLong(el, title) {
  const n = title.length
  el.setCustomValidity(n > TITLE_MAX ? `Not saved: ${n} characters, a title can have ${TITLE_MAX}` : '')
  return !el.reportValidity()
}
$('#sheet-title').addEventListener('change', (e) => {
  const v = e.target.value.trim()
  if (sheetId && tooLong(e.target, v)) return
  if (sheetId && v && v !== tasks[sheetId].title) change(sheetId, { title: v })
})
$('#sheet-title').addEventListener('keydown', (e) => { if (e.key === 'Enter') e.target.blur() })
$('#back').onclick = () => { backToList(sheetId); hideSheet() }
$('#done').onclick = () => { const t = tasks[sheetId]; change(t.id, { done_at: t.done_at ? null : Date.now() }); hideSheet() }
$('#del').onclick = (e) => { // two taps, so a slip cannot delete
  if (e.target.textContent === 'Delete') return void (e.target.textContent = 'Delete?')
  change(sheetId, { deleted: 1 }); hideSheet()
}
$('#close').onclick = hideSheet

// ---------- bar and settings ----------
$('#delay').value = String(delay)
$('#delay').onchange = (e) => {
  delay = +e.target.value; keep('delay', delay)
  for (const k of ['longPressDelay', 'eventLongPressDelay', 'selectLongPressDelay']) calendar.setOption(k, delay)
  makeDraggable()
}
$('#layout').value = document.body.dataset.layout
$('#layout').onchange = (e) => {
  document.body.dataset.layout = e.target.value; keep('layout', e.target.value)
  setTimeout(() => calendar.updateSize())
}
$('#prev').onclick = () => calendar.prev()
$('#next').onclick = () => calendar.next()
$('#today').onclick = () => calendar.today()
for (const b of document.querySelectorAll('#bar [data-v]')) b.onclick = () => calendar.changeView(b.dataset.v)
$('#gear').onclick = () => { $('.knobs').hidden = !$('.knobs').hidden; setTimeout(() => calendar.updateSize()) }

// ---------- add box: the cue parser colours what it understood; Enter adds the task ----------
const cue = $('#cue'), hl = $('#cue-hl')
function paint() {
  const v = cue.value
  let h = '', i = 0
  for (const sp of parseCue(v).spans.sort((a, b) => a.start - b.start)) {
    h += esc(v.slice(i, sp.start)) + `<mark class="c-${sp.kind}">${esc(v.slice(sp.start, sp.end))}</mark>`; i = sp.end
  }
  hl.innerHTML = h + esc(v.slice(i)); hl.scrollLeft = cue.scrollLeft
}
// What it offers under the box. Enter adds the text as typed, unless an arrow key moved onto a row; Tab takes the first.
const menu = $('#suggest')
let offers = [], on = -1
function offer(list) {
  offers = list; on = -1; menu.hidden = !list.length; cue.setAttribute('aria-expanded', String(!!list.length))
  menu.innerHTML = list.map((s, i) => `<li id="suggest-${i}" role="option" aria-selected="false">${esc(s.label)}</li>`).join('')
  mark()
}
function mark() {
  [...menu.children].forEach((li, i) => li.setAttribute('aria-selected', String(i === on)))
  if (on < 0) cue.removeAttribute('aria-activedescendant'); else cue.setAttribute('aria-activedescendant', 'suggest-' + on)
}
function take(i) { cue.value = offers[i].text; offer([]); paint(); cue.scrollLeft = cue.scrollWidth }
cue.addEventListener('input', () => { paint(); offer(suggest(cue.value, live())) })
cue.addEventListener('blur', () => offer([]))
menu.addEventListener('mousedown', (e) => e.preventDefault()) // the box keeps the cursor
menu.addEventListener('click', (e) => { const li = e.target.closest('li'); if (li) take([...menu.children].indexOf(li)) })
cue.addEventListener('scroll', () => { hl.scrollLeft = cue.scrollLeft })
cue.addEventListener('keydown', (e) => {
  if (offers.length && !e.isComposing && !e.shiftKey && !e.altKey && !e.ctrlKey && !e.metaKey) {
    const step = { ArrowDown: Math.min(on + 1, offers.length - 1), ArrowUp: on < 0 ? undefined : on - 1 }[e.key]
    if (step !== undefined) { e.preventDefault(); on = step; return mark() }
    if (e.key === 'Tab' || (e.key === 'Enter' && on >= 0)) { e.preventDefault(); return take(Math.max(on, 0)) }
    if (e.key === 'Escape') { e.stopPropagation(); return offer([]) }
  }
  if (e.key !== 'Enter' || !cue.value.trim()) return
  const r = parseCue(cue.value)
  if (tooLong(cue, r.title || cue.value.trim())) return
  const start = r.start ? iso(r.start) : r.date ? ymd(r.date) : null
  change(crypto.randomUUID(), { title: r.title || cue.value.trim(), notes: '', tags: r.tags, category: r.category,
    minutes: r.minutes || 30, start, pos: -Date.now(), done_at: null, deleted: 0 })
  if (start) { calendar.gotoDate(r.start || r.date); if (r.start) calendar.scrollToTime(`${pad(Math.max(0, r.start.getHours() - 1))}:00`) }
  cue.value = ''; paint(); offer([])
})

// ---------- token (pasted once per device) ----------
function showLogin(why) {
  token = ''; keep('token', ''); if (why) $('#login-why').textContent = why
  $('#login').hidden = false; $('#token').focus()
}
$('#login').addEventListener('submit', (e) => {
  e.preventDefault()
  token = $('#token').value.trim(); keep('token', token)
  $('#token').value = ''; $('#login-why').textContent = ''; $('#login').hidden = true; kick()
})
$('#refused').addEventListener('click', () => { $('#refused').hidden = true })

makeDraggable(); calendar.render(); render(); kick()
setInterval(() => { if (!document.hidden) kick() }, 30000)
document.addEventListener('visibilitychange', () => { if (!document.hidden) kick() })
window.__cal = calendar // test hook (headless checks)
