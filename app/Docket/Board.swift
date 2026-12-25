import SwiftUI
import DocketCore

/// The tasks (a `Store` synced with the API) and what the screen shows. Debug launch arguments:
/// `-demo YES` (12 bundled tasks, memory only, no network), `-api <url> -token <t>` (another server; own file, never
/// the real one), `-clock HH:MM` (pins the time of day).
@MainActor @Observable final class Board {
    let store: Store
    let calendars = Calendars()
    /// The selected tasks. One: the bar with its title and notes. Several (⌘ or Shift+click, or the list's select
    /// button): a bar for all of them, and a drag of one brings the rest.
    var selection: Set<String> = [] {
        didSet {
            if let e = editing, !selection.contains(e) { editing = nil }
            if draft != nil, !selection.isEmpty { UIResponder.endTyping() }   // a tap elsewhere, for the draft
        }
    }
    /// The one selected task (nil: none, or several).
    var selected: String? {
        get { selection.count == 1 ? selection.first : nil }
        set { selection = newValue.map { [$0] } ?? []; anchor = newValue }
    }
    private var anchor: String?   // where a Shift+click range starts
    var picking = false           // the list's select button: a tap adds or removes a task (no keyboard needed)
    var editing: String?          // the row whose title is being typed in
    /// A new block whose title is still being typed on the timeline. Nothing is saved until Return (see `closeDraft`).
    struct Draft: Equatable { var day: Date, start: Int, minutes = 30 }
    var draft: Draft?
    static let draftID = "draft"  // its id for `TitleField` and `DragController`
    var day: Date          // the first day the timeline shows
    var days = 1           // columns: 1, 3 or 7 days from `day` (set by the view picker)
    var focusAdd = 0       // ⌘N: bumped to put the cursor in the add box
    var cheatsheet = false // the ? button and ⌘?
    private let pinned: Date?
    var now: Date { pinned ?? Date() }

    init() {
        let args = UserDefaults.standard
        let today = Date()
        // `-clock 10:00` pins the time of day (UI tests: the timeline opens at the same place every run).
        pinned = args.string(forKey: "clock").flatMap(Self.minutes).map {
            Calendar.current.date(byAdding: .minute, value: $0, to: Calendar.current.startOfDay(for: today))!
        }
        day = pinned ?? today
        #if DEBUG
        let demo = args.bool(forKey: "demo"), api = args.string(forKey: "api"), tok = args.string(forKey: "token")
        #else
        let demo = false, api: String? = nil, tok: String? = nil
        #endif
        if demo {
            var seed = Self.demo(day: pinned ?? today)
            // `-demoSections YES`: two section headers (off by default: the drag tests tap rows by position).
            if args.bool(forKey: "demoSections") {
                seed += [TaskItem(id: "s1", title: "Paper", minutes: 0, pos: 2.5, kind: "section"),
                         TaskItem(id: "s2", title: "Home", minutes: 0, pos: 4.5, kind: "section")]
            }
            // `-demoLong YES`: a title of 568 characters, and a long Hebrew one.
            if args.bool(forKey: "demoLong") {
                let long = { (s: String) in String(String(repeating: s, count: 20).prefix(567)) + "." }
                seed += [TaskItem(id: "l1", title: long("Repaint the garden shed before the rain, and buy brushes. "), pos: 1.5),
                         TaskItem(id: "l2", title: long("לצבוע את המחסן בגינה לפני הגשם, ולקנות מברשות (brushes). "), pos: 1.7)]
            }
            store = Store(file: nil, send: nil, seed: seed)
        } else if let api, let url = URL(string: api) {
            store = Store(file: Self.folder.appendingPathComponent("test-\(url.host() ?? "")-\(url.port ?? 0).json"),
                          send: Self.transport(url, token: { tok }))
        } else {
            Token.share()
            store = Store(file: Self.folder.appendingPathComponent("tasks.json"),
                          send: Server.url.map { Self.transport($0, token: Token.read) })
        }
        store.now = { [pinned] in pinned ?? Date() }
        #if DEBUG
        // `-cheatsheet YES`: opens it once the window is laid out (screenshots of a window that takes no clicks).
        if args.bool(forKey: "cheatsheet") { Task { try? await Task.sleep(for: .seconds(1)); cheatsheet = true } }
        #endif
    }

    static var folder: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Docket", isDirectory: true)
    }

    static func transport(_ base: URL, token: @escaping @Sendable () -> String?) -> Store.Send {
        { method, path, body in
            var r = URLRequest(url: URL(string: path, relativeTo: base)!)
            r.httpMethod = method
            r.httpBody = body
            r.timeoutInterval = 20
            if let t = token() { r.setValue("Bearer " + t, forHTTPHeaderField: "Authorization") }
            if body != nil { r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
            let (data, resp) = try await URLSession.shared.data(for: r)
            return ((resp as? HTTPURLResponse)?.statusCode ?? 0, data)
        }
    }

    /// Tasks that are not deleted and not section headers.
    var tasks: [TaskItem] { store.tasks.filter { !$0.deleted && !$0.isSection } }
    /// The backlog; a task just marked done keeps its place until its check is drawn.
    var sections: [ListGroups.Section] { ListGroups.backlog(store.tasks.map { ticking($0.id) ? $0.applying(["done_at": .null]) : $0 }) }
    var backlog: [TaskItem] { sections.flatMap(\.items) }
    var archive: [TaskItem] { ListGroups.archive(store.tasks).filter { !ticking($0.id) } }
    /// Calendar events to draw behind the blocks: all but Docket's own (the server writes each block to iCloud).
    var background: [CalEvent] { Background.others(calendars.events, taskIDs: Set(store.tasks.map(\.id))) }
    /// The days the timeline shows, one per column.
    var shown: [Date] { (0..<days).map { Calendar.current.date(byAdding: .day, value: $0, to: day)! } }
    /// Timed tasks of a day, with their start in minutes after midnight.
    func blocks(on d: Date) -> [(task: TaskItem, start: Int)] {
        tasks.compactMap { t in t.startDate.flatMap { DayGrid.minutes(of: $0, in: d) }.map { (t, $0) } }
    }
    /// Tasks dated with no time (`YYYY-MM-DD`) on a day: the all-day row.
    func allDay(on d: Date) -> [TaskItem] {
        let s = TaskItem.dayString(d)
        return tasks.filter { $0.start == s }.sorted { ($0.pos, $0.id) < ($1.pos, $1.id) }
    }
    func task(_ id: String) -> TaskItem? { store.task(id).flatMap { $0.deleted ? nil : $0 } }
    /// Column and start (minutes after midnight) of a block on a shown day.
    func spot(of id: String) -> (day: Int, start: Int)? {
        guard let d = task(id)?.startDate else { return nil }
        for (i, s) in shown.enumerated() { if let m = DayGrid.minutes(of: d, in: s) { return (i, m) } }
        return nil
    }
    func start(of id: String) -> Int? { spot(of: id)?.start }

    // MARK: several at once

    func toggleSelected(_ id: String) {
        editing = nil; anchor = id
        if selection.remove(id) == nil { selection.insert(id) }
    }
    /// Shift+click: every row shown from the last one clicked to this one.
    func extendSelection(to id: String, in rows: [String]) {
        editing = nil
        selection = Set(ListGroups.range(from: anchor, to: id, in: rows))
        if anchor.map(rows.contains) != true { anchor = id }
    }
    var chosen: [TaskItem] { selection.compactMap(task) }
    /// The same change to every selected task, one Undo for all.
    func changeSelected(_ p: Patch, say: String) {
        let ids = chosen.map(\.id)
        selection = []; picking = false
        guard !ids.isEmpty else { return }
        if case .number(let at)? = p["done_at"] { tick(ids.filter { task($0)?.doneAt == nil }, at: Int64(at)) }
        store.change(Dictionary(uniqueKeysWithValues: ids.map { ($0, p) }))
        did("\(ids.count) \(say)")
    }

    // MARK: the check animation

    /// Tasks marked done a moment ago (their `doneAt`). The change itself is saved at once: this only keeps the row
    /// on screen while its check is drawn. An Undo or a second tap changes `doneAt`, which ends it.
    private var ticked: [String: Int64] = [:]
    func ticking(_ id: String) -> Bool { ticked[id].map { $0 == task(id)?.doneAt } ?? false }
    private func tick(_ ids: [String], at: Int64) {
        for id in ids { ticked[id] = at }
        Task {
            try? await Task.sleep(for: .seconds(Self.tickSeconds))
            withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .snappy(duration: 0.25)) {
                for id in ids where ticked[id] == at { ticked[id] = nil }
            }
        }
    }
    /// How long a ticked row stays (`-tick 6`: the UI tests look at it meanwhile).
    private static var tickSeconds: Double { UserDefaults.standard.object(forKey: "tick") == nil ? 0.5 : UserDefaults.standard.double(forKey: "tick") }

    // MARK: the undo toast
    private(set) var toast: String?
    private(set) var toastID = 0
    var canUndo: Bool { store.undoPatch != nil }
    /// Say what just happened, with Undo beside it (the view hides it after a few seconds).
    func did(_ what: String) { toast = what; toastID += 1 }
    func hideToast(_ id: Int) { if id == toastID { toast = nil } }
    func undo() { store.undo(); toast = nil }

    // MARK: settings (per device, ⚙; launch arguments of the same name override them)

    /// Tap a task, then a time (or a day's all-day row) to place it. Off: tasks move by dragging only.
    static var tapPlace: Bool { UserDefaults.standard.bool(forKey: "tapPlace") }
    /// The workday, minutes after midnight: capacity counts within it, the timeline opens at its start (or an hour
    /// before now, if later), and an Option+drag stops at its edges.
    static var dayStart: Int { UserDefaults.standard.object(forKey: "dayStart") == nil ? 8 * 60 : UserDefaults.standard.integer(forKey: "dayStart") }
    static var dayEnd: Int { UserDefaults.standard.object(forKey: "dayEnd") == nil ? 22 * 60 : UserDefaults.standard.integer(forKey: "dayEnd") }

    /// What an Option+drag dropped at minute `m` of day column `column` would fill: the free stretch between the
    /// blocks and calendar events around it. nil: no room there (a plain drop instead).
    func gap(for id: String, column: Int, at m: Int) -> (start: Int, minutes: Int)? {
        let d = shown[min(column, days - 1)]
        let busy = blocks(on: d).filter { $0.task.id != id && $0.task.doneAt == nil }.map { ($0.start, $0.start + $0.task.minutes) }
            + Background.timed(background, on: d).map { ($0.start, $0.end) }
        return ListGroups.gap(at: m, busy: busy, dayStart: Self.dayStart, dayEnd: Self.dayEnd)
    }
    /// Start and length in one change, so one Undo takes both back (an Option+drag fill, a resize from the top).
    func fill(_ id: String, at start: Int, minutes: Int, on d: Date, say: String? = "Filled") {
        store.change(id, ["start": .string(TaskItem.timedStart(day: d, minutes: start)), "minutes": .number(Double(minutes))])
        if let say { did("\(say) \(clock(start))–\(clock(start + minutes))") }
    }

    // MARK: changes

    /// Several tasks go back to back from `minutes`, in the order given.
    func place(_ ids: [String], at minutes: Int, on d: Date) {
        var m = minutes, batch: [String: Patch] = [:]
        for t in ids.compactMap(task) {
            batch[t.id] = ["start": .string(TaskItem.timedStart(day: d, minutes: min(m, DayGrid.dayMinutes - t.minutes)))]
            m += t.minutes
        }
        store.change(batch)
        did("Placed at \(clock(minutes))")
    }
    /// A date with no time: the tasks show in that day's all-day row.
    func setDay(_ ids: [String], _ d: Date) {
        store.change(Dictionary(uniqueKeysWithValues: ids.map { ($0, ["start": .string(TaskItem.dayString(d))] as Patch) }))
        did("Moved to \(d.formatted(.dateTime.weekday(.abbreviated).day()))")
    }
    func backToList(_ id: String) {
        store.change(id, ["start": .null, "pos": .number(ListGroups.topPos(store.tasks))]); did("Back in the list")
    }
    /// Rows (a section header with its tasks, or the selected rows) or a block dropped in the list right after the
    /// backlog row `after` (nil: the top). A block leaves the timeline, a done task is open again: one change, one Undo.
    func drop(_ ids: [String], after: String?) {
        let ts = ids.compactMap(task), placed = ts.filter { $0.start != nil || $0.doneAt != nil }
        guard !ts.isEmpty else { return }
        var batch = ListGroups.move(ids, after: after, in: store.tasks)
        for t in placed { batch[t.id, default: [:]].merge(["start": .null, "done_at": .null]) { $1 } }
        let moved = store.tasks.map { $0.applying(batch[$0.id] ?? [:]) }
        guard !batch.isEmpty, !placed.isEmpty || ListGroups.order(moved).map(\.id) != ListGroups.order(store.tasks).map(\.id) else { return }
        store.change(batch)
        did(placed.isEmpty ? "Moved" : "Back in the list")
    }
    /// "To today": the next free 15 minutes from now.
    func toToday(_ id: String) {
        guard let t = task(id) else { return }
        let today = blocks(on: now).filter { $0.task.id != id && $0.task.doneAt == nil }.map { (start: $0.start, minutes: $0.task.minutes) }
        guard let m = ListGroups.nextFree(today, from: max(DayGrid.minutes(of: now, in: now) ?? 0, Self.dayStart), length: t.minutes) else {
            did("No free time left today"); return
        }
        place([id], at: m, on: now)
    }
    func setLength(_ id: String, _ minutes: Int) { store.change(id, ["minutes": .number(Double(minutes))]) }
    func toggleDone(_ id: String) {
        let done = task(id)?.doneAt == nil, at = (Date().timeIntervalSince1970 * 1000).rounded()
        if done { tick([id], at: Int64(at)) }
        store.change(id, ["done_at": done ? .number(at) : .null])
        did(done ? "Done" : "Not done")
    }
    /// A title the server takes. A longer one is cut, and the toast says so.
    private func fit(_ title: String) -> String {
        guard let cut = TaskItem.fit(title) else { return title }
        did("Title cut to \(TaskItem.titleMax) characters, it had \(title.utf16.count)")
        return cut
    }
    func rename(_ id: String, _ title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty, let old = task(id)?.title, t != old { store.change(id, ["title": .string(fit(t))]) }
    }
    func setNotes(_ id: String, _ notes: String) {
        if let t = task(id), t.notes != notes { store.change(id, ["notes": .string(notes)]) }
    }
    func delete(_ id: String) {
        let section = task(id)?.isSection == true
        store.change(id, ["deleted": .number(1)]); selection.remove(id)
        did(section ? "Section deleted" : "Deleted")
    }
    /// The add box: cues ("tmrw 9 30m #paper @research") set the day, time, length, tags and section. A dated task leaves
    /// the timeline where it is and says where it went, with Undo. It goes right under the section `@` names, else under
    /// the header `section`, else to the top of the list. An `@` no section answers to stays a category, as on the web page.
    /// With a `slot` (a draft on the timeline) the day and time are the slot's; a length typed in the title wins over its length.
    func add(_ text: String, section: String? = nil, slot: Draft? = nil) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let r = CueParser.parse(t, now: now)
        let minutes = r.minutes ?? slot?.minutes ?? 30, at = slot.map { min($0.start, DayGrid.dayMinutes - minutes) }
        let start: JSONValue = slot.map { .string(TaskItem.timedStart(day: $0.day, minutes: at!)) } ?? r.start.map { .string($0.formatted(.iso8601)) } ?? r.date.map { .string(TaskItem.dayString($0)) } ?? .null
        let id = UUID().uuidString.lowercased(), full = r.title.isEmpty ? t : r.title, title = fit(full)
        let named = r.category.flatMap { ListGroups.header(named: $0, in: store.tasks) }
        var batch = (named?.id ?? section).map { ListGroups.move([id], after: $0, in: store.tasks) } ?? [id: ["pos": .number(ListGroups.topPos(store.tasks))]]
        batch[id, default: [:]].merge(["title": .string(title), "tags": .strings(r.tags),
                                       "category": .of(named == nil ? r.category : nil), "minutes": .number(Double(minutes)),
                                       "start": start]) { $1 }
        store.change(batch)
        let day = (slot?.day ?? r.start ?? r.date).map {
            dayName($0, now: now) + ((at ?? r.time.map { $0.h * 60 + $0.m }).map { " " + clock($0) } ?? "")
        }
        let to = [named?.title, day].compactMap { $0 }
        if title == full, !to.isEmpty { did((["Added"] + to).joined(separator: " · ")) }   // a cut title has its own toast
    }
    /// Return in the draft's title saves it; an empty one leaves nothing behind. Typing that ends any other way keeps the
    /// words where they are: the next tap on empty space drops them (`tapAway`).
    func closeDraft(_ text: String, entered: Bool) {
        guard let d = draft else { return }
        if entered || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft = nil }
        if entered { add(text, slot: d) }
    }
    /// A new section at the end of the backlog. (No `minutes`: the server refuses 0.)
    func addSection(_ name: String) {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        store.change(UUID().uuidString.lowercased(), ["title": .string(fit(t)), "kind": .string("section"),
                                                       "pos": .number(ListGroups.pos(between: ListGroups.order(store.tasks).last?.pos, and: nil))])
    }
    func shift(days: Int) { day = Calendar.current.date(byAdding: .day, value: days, to: day)! }

    /// A tap on empty space ends the typing: SwiftUI leaves the keyboard open by itself. True: that was all this tap does.
    /// (Not on the Mac: no keyboard is in the way there, so the click goes on to what it is for.) A draft that is not typed in
    /// any more goes; an empty one goes when its typing ends.
    @discardableResult func tapAway() -> Bool {
        let typing = UIResponder.endTyping()
        if draft != nil {
            if !typing { draft = nil }
            return true
        }
        return typing && !ProcessInfo.processInfo.isMacCatalystApp
    }

    /// One tap on a time in column `column`: opens a new block there (not on a calendar event), or places the selected task.
    func tapSlot(_ minutes: Int, column: Int = 0) {
        if tapAway() { return }
        if selection.isEmpty {
            let d = shown[min(column, days - 1)]
            guard !Background.timed(background, on: d).contains(where: { $0.start < minutes + 15 && minutes < $0.end }) else { return }
            draft = Draft(day: d, start: min(minutes, DayGrid.dayMinutes - 30)); return
        }
        guard Self.tapPlace else { selected = nil; return }
        guard let id = selected, let t = task(id), !t.isSection else { return }
        place([id], at: min(minutes, DayGrid.dayMinutes - t.minutes), on: shown[min(column, days - 1)])
        selected = nil
    }
    /// One tap on a day's all-day row: dates the selected task to that day.
    func tapAllDay(_ column: Int) {
        if tapAway() { return }
        guard Self.tapPlace else { selected = nil; return }
        guard let id = selected, let t = task(id), !t.isSection else { return }
        setDay([id], shown[min(column, days - 1)])
        selected = nil
    }

    static func minutes(_ hhmm: String) -> Int? {
        let p = hhmm.split(separator: ":").compactMap { Int($0) }
        return p.count == 2 ? p[0] * 60 + p[1] : nil
    }

    static func demo(day: Date) -> [TaskItem] {
        let at = { (m: Int) in TaskItem.timedStart(day: day, minutes: m) }
        return [
            TaskItem(id: "d01", title: "Write intro section", notes: "Start from **the gap**, then *one* example.\nSee `fig2`.",
                     tags: ["paper"], category: "research", minutes: 60, pos: 1),
            TaskItem(id: "d02", title: "Reply to co-author", category: "admin", minutes: 15, pos: 2),
            TaskItem(id: "d03", title: "Referee report draft", tags: ["review"], minutes: 90, pos: 3),
            TaskItem(id: "d04", title: "Problem set 5 solutions", category: "teaching", minutes: 45, pos: 4),
            TaskItem(id: "d05", title: "Book dentist", category: "home", minutes: 15, pos: 5),
            TaskItem(id: "d06", title: "Read two papers for section 3", tags: ["paper"], minutes: 30, pos: 6),
            TaskItem(id: "d07", title: "Clean data for figure 2", category: "research", minutes: 60, pos: 7),
            TaskItem(id: "d08", title: "Gym: lower body", category: "health", minutes: 60, pos: 8),
            TaskItem(id: "d09", title: "Early run", category: "health", start: at(5 * 60), minutes: 45),
            TaskItem(id: "d10", title: "Advisor meeting prep", category: "research", start: at(11 * 60), minutes: 30),
            TaskItem(id: "d11", title: "Slides for seminar", tags: ["talk"], start: at(11 * 60 + 15), minutes: 60),
            TaskItem(id: "d12", title: "Grade homework", category: "teaching", start: at(15 * 60), minutes: 60),
            TaskItem(id: "d13", title: "Pay rent", category: "home", start: TaskItem.dayString(day), minutes: 15),
        ]
    }
}

extension UIResponder {
    private static weak var first: UIResponder?
    @objc private func noteFirst() { UIResponder.first = self }

    /// Closes the text field being typed in, whichever view it is in. False: there was none.
    @discardableResult static func endTyping() -> Bool {
        first = nil
        UIApplication.shared.sendAction(#selector(noteFirst), to: nil, from: nil, for: nil)   // nil: the first responder gets it
        return first is UITextInput && first!.resignFirstResponder()
    }
}

/// Eight hues, each as a dark shade (4.5:1 or better against white, both ways) and a light shade (the same
/// against a dark background). Red is left out: it means a missed block.
private let palette = [("#1F5FBF", "#8AB4FF"), ("#1E7A3C", "#6FD38E"), ("#B34700", "#FFA866"), ("#7B3FB5", "#C9A2F2"),
                       ("#0F766E", "#5ED6C8"), ("#B02A6B", "#FF8FC1"), ("#8A5A2B", "#D9A877"), ("#4338CA", "#A5A0FF")]
private func shades(_ s: String) -> (String, String)? {
    s.isEmpty ? nil : palette[s.unicodeScalars.reduce(0) { $0 + Int($1.value) } % palette.count]
}

/// One colour per category (or first tag), as the web page does: text on the page's background.
func hue(_ t: TaskItem) -> Color { hue(label(t)) }

/// The text colour of one `@category` or `#tag`: the dark shade in light mode, the light shade in dark mode.
func hue(_ s: String) -> Color {
    guard let (d, l) = shades(s) else { return .secondary }
    return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(Color(hex: l)) : UIColor(Color(hex: d)) })
}

/// A block's fill: the dark shade in both modes, so its white text stays readable.
func fill(_ t: TaskItem) -> Color { shades(label(t)).map { Color(hex: $0.0) } ?? Color(hex: "#3B6E8F") }   // no label: steel blue (5.5:1)

func label(_ t: TaskItem) -> String { t.category.map { "@" + $0 } ?? t.tags.first.map { "#" + $0 } ?? "" }

/// "Fri 18"; with its month when that is not this one: "Fri 8 Jan".
func dayName(_ d: Date, now: Date) -> String {
    let near = Calendar.current.isDate(d, equalTo: now, toGranularity: .month), f = Date.FormatStyle.dateTime.weekday(.abbreviated).day()
    return d.formatted(near ? f : f.month(.abbreviated))
}
func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }

/// "45m", "2h", "1h 30m".
func span(_ m: Int) -> String { m < 60 ? "\(m)m" : m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m" }
