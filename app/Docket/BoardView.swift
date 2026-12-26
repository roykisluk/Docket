import SwiftUI
import WidgetKit
import DocketCore

@main struct DocketApp: App {
    @State private var board: Board   // here, not in the view: the Help menu opens the cheatsheet on it
    init() { Diagnostics.start(); _board = State(initialValue: Board()) }
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "widgets") {   // `-widgets YES`: the widget's views on the demo tasks
                let now = Board.minutes(UserDefaults.standard.string(forKey: "clock") ?? "10:00").map {
                    Calendar.current.startOfDay(for: .now).addingTimeInterval(Double($0) * 60) } ?? .now
                WidgetGallery(tasks: Board.demo(day: now), now: now)
            } else { BoardView(board: board) }
            #else
            BoardView(board: board)
            #endif
        }
            .commands {
                CommandGroup(replacing: .newItem) {}   // ⌘N adds a task, not a window (Mac)
                // Where a Mac shows ⌘? (not a hidden button like the other shortcuts, so it can be found in the menu).
                CommandGroup(replacing: .help) { Button("Cheatsheet") { board.cheatsheet.toggle() }.keyboardShortcut("?") }
            }
    }
}

/// The one screen: list left, timeline right (or the list under the timeline on a phone, ⚙), bar for the selection.
struct BoardView: View {
    let board: Board
    @State private var drag = DragController()
    @AppStorage("delay") private var delayMs = 350
    @AppStorage("layout") private var layout = "side"
    @AppStorage("view") private var view = "day"   // day, 3d or week, per device
    @AppStorage("tapPlace") private var tapPlace = false
    @AppStorage("dayStart") private var dayStart = 8 * 60
    @AppStorage("dayEnd") private var dayEnd = 22 * 60
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if layout == "stack" {
                VStack(spacing: 0) {
                    timeline
                    Divider()
                    list.containerRelativeFrame(.vertical) { h, _ in width == .compact ? 230 : h * 0.35 }
                }
            } else {
                HStack(spacing: 0) {
                    list.containerRelativeFrame(.horizontal) { w, _ in width == .compact ? w * 0.42 : min(340, w * 0.34) }
                    Divider().ignoresSafeArea(edges: .bottom)   // as far down as the hours beside it
                    timeline
                }
            }
            if let msg = board.toast { toast(msg) }
            if board.selection.count > 1 || (board.picking && !board.selection.isEmpty) { PickBar(board: board) }
            else if board.selected != nil { TaskBar(board: board) }
        }
        // ⌘Z on a Mac or iPad keyboard.
        .background { Button("Undo") { board.undo() }.keyboardShortcut("z").opacity(0).allowsHitTesting(false).disabled(!board.canUndo) }
        .background { shortcuts }
        .overlay(alignment: .topLeading) { lifted }
        .coordinateSpace(.named("board"))
        .overlay(alignment: .bottomTrailing) { probe }
        // Sync when the app comes forward and every 30 s while it is.
        .task {
            while !Task.isCancelled {
                if phase == .active { await board.store.kick() }
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .onChange(of: phase) { _, p in
            if p == .background { WidgetCenter.shared.reloadAllTimelines() }   // the widget shows what was just planned
            if p == .active { Task { await board.store.kick(); await board.calendars.show(board.shown, now: board.now) } } }
        .task(id: board.shown) { await board.calendars.show(board.shown, now: board.now) }
        .sheet(isPresented: Binding(get: { board.store.needsToken }, set: { _ in })) { TokenSheet(board: board) }
        .onChange(of: columns, initial: true) { board.days = $1 }
    }

    /// Mac and iPad keyboard: ⌘N new task, ⌘T today, ⌘[ ⌘] back and forward, ⌘1 ⌘2 ⌘3 the views, ⌘+ ⌘− ⌘0 zoom,
    /// (⌘? is in the Help menu; `Cheatsheet` lists them all.)
    /// (Not ⌘← ⌘→: those move the cursor in a text field.)
    private var shortcuts: some View {
        Group {
            Button("New task") { board.focusAdd += 1 }.keyboardShortcut("n")
            Button("Today") { goToday() }.keyboardShortcut("t")
            Button("Back") { board.shift(days: -board.days) }.keyboardShortcut("[")
            Button("Forward") { board.shift(days: board.days) }.keyboardShortcut("]")
            Button("Day") { view = "day" }.keyboardShortcut("1")
            Button("3 days") { view = "3d" }.keyboardShortcut("2")
            Button("Week") { view = "week" }.keyboardShortcut("3")
            Button("Zoom in") { drag.zoom(by: 1.25) }.keyboardShortcut("=")
            Button("Zoom in") { drag.zoom(by: 1.25) }.keyboardShortcut("+")
            Button("Zoom out") { drag.zoom(by: 0.8) }.keyboardShortcut("-")
            Button("Actual size") { drag.zoom(by: 56 / drag.grid.hourHeight) }.keyboardShortcut("0")
        }
        .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }

    /// Today in the first column, and the timeline scrolled to an hour before now (never before the workday starts).
    private func goToday() {
        board.day = board.now
        let now = DayGrid.minutes(of: board.now, in: board.now) ?? 0
        withAnimation { drag.position.scrollTo(y: drag.grid.y(minutes: max(dayStart, now - 60)) + drag.topPad - 10) }
    }

    /// Week needs room: on a phone-width screen it shows 3 days (7 columns would be ~25 pt each).
    private var columns: Int { view == "day" ? 1 : view == "week" && width != .compact ? 7 : 3 }

    /// What just happened, with Undo, for five seconds.
    private func toast(_ msg: String) -> some View {
        HStack {
            Text(msg).font(.subheadline)
            Spacer()
            if board.canUndo { Button("Undo") { board.undo() }.font(.subheadline.weight(.semibold)).accessibilityIdentifier("undo") }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.bar)
        .task(id: board.toastID) { [id = board.toastID] in
            try? await Task.sleep(for: .seconds(5))
            board.hideToast(id)
        }
    }

    /// Today: minutes of open blocks still ahead against the minutes left until 22:00.
    @ViewBuilder private var capacity: some View {
        if Calendar.current.isDate(board.day, inSameDayAs: board.now) {
            let c = ListGroups.capacity(board.store.tasks, now: board.now, dayStart: dayStart, dayEnd: dayEnd,
                                        busy: Background.timed(board.background, on: board.now).map { ($0.start, $0.end) })
            Text("\(span(c.planned)) of \(span(c.left)) left")
                .font(.caption.monospacedDigit()).foregroundStyle(c.planned > c.left ? Color.red : .secondary)
                .lineLimit(1).minimumScaleFactor(0.7)
                .accessibilityLabel("\(span(c.planned)) planned, \(span(c.left)) left today")
                .help("Planned from now to the end of the workday, and the time left in it")
                .accessibilityIdentifier("capacity")
        }
    }

    private var list: some View { TaskList(board: board, drag: drag, delay: Double(delayMs) / 1000) }
    private var timeline: some View { Timeline(board: board, drag: drag, delay: Double(delayMs) / 1000) }

    private var header: some View {
        HStack {
            if width != .compact { Text("Docket").font(.headline) }   // a phone needs the room for the date and view
            Button { board.shift(days: -board.days) } label: { Image(systemName: "chevron.left") }.accessibilityLabel("Back")
            Button { goToday() } label: {
                Text(board.days == 1 ? board.day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
                     : (board.day..<board.shown.last!).formatted(.interval.day().month(.abbreviated)))
                    .lineLimit(1).fixedSize()
            }
            .accessibilityHint("Go to today")
            Button { board.shift(days: board.days) } label: { Image(systemName: "chevron.right") }.accessibilityLabel("Forward")
            Button("Today") { goToday() }
                .buttonStyle(.bordered).controlSize(.small).fixedSize()
                .accessibilityIdentifier("today")
            // One click per view (Week needs room: not on a phone, where a stored "week" shows as 3 days).
            Picker("View", selection: Binding(get: { width == .compact && view == "week" ? "3d" : view }, set: { view = $0 })) {
                Text("1d").tag("day")
                Text("3d").tag("3d")
                if width != .compact { Text("7d").tag("week") }
            }
            .pickerStyle(.segmented).fixedSize()
            .accessibilityIdentifier("viewPicker")
            capacity
            Spacer()
            SyncLine(store: board.store)
            Menu {
                // `.menu` inside a menu is a submenu: only the name and the value show here.
                Picker("Hold before a drag", selection: $delayMs) {
                    ForEach([200, 350, 500, 1000], id: \.self) { Text("\($0) ms").tag($0) }
                }
                .pickerStyle(.menu)
                Picker("Layout", selection: $layout) {
                    Text("Side by side").tag("side")
                    Text("List under the timeline").tag("stack")
                }
                Toggle("Tap a task, then a time", isOn: $tapPlace)
                Picker("Workday starts", selection: $dayStart) {
                    ForEach(Array(stride(from: 5 * 60, through: 12 * 60, by: 30)), id: \.self) { Text(clock($0)).tag($0) }
                }
                .pickerStyle(.menu)
                Picker("Workday ends", selection: $dayEnd) {
                    ForEach(Array(stride(from: 14 * 60, through: 24 * 60, by: 30)), id: \.self) { Text(clock($0)).tag($0) }
                }
                .pickerStyle(.menu)
                Divider()
                ShareLink("Share the diagnostics log", item: Diagnostics.file)
            } label: { Image(systemName: "gearshape").padding(6) }
                .accessibilityLabel("Settings")
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .contentShape(.rect).onTapGesture { board.tapAway() }   // not on a button
    }

    /// The task under the finger while it is dragged (not while resizing: the block itself grows).
    @ViewBuilder private var lifted: some View {
        if let d = drag.drag, d.kind != .resize, d.kind != .resizeTop, let t = board.task(d.id) {
            Text(d.ids.count > 1 && !t.isSection ? "\(d.ids.count) tasks" : t.title)
                .font(.subheadline.weight(.medium)).lineLimit(1)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(fill(t).opacity(0.95), in: .rect(cornerRadius: 8))
                .foregroundStyle(.white)
                .shadow(radius: 6, y: 3)
                .frame(maxWidth: 220)
                .fixedSize()
                .position(x: d.point.x + 40, y: d.point.y - 6)
                .allowsHitTesting(false)
        }
    }

    /// Debug only: what the UI tests read. Each task as `id=HH:MM/minutes`, `id=-` (list) or `id=done`, then the
    /// selection and the timeline's scroll offset; `done=` lists the done tasks, blocks too.
    @ViewBuilder private var probe: some View {
        #if DEBUG
        // Other shown days: `dN@HH:MM/minutes` (N = column); dated with no time: `allN`, or the date when not shown.
        let tasks = board.tasks.sorted { $0.id < $1.id }.map { t in
            let s = if let p = board.spot(of: t.id) { (p.day == 0 ? "" : "d\(p.day)@") + "\(clock(p.start))/\(t.minutes)" }
                else if t.doneAt != nil { "done" }
                else if let i = board.shown.firstIndex(where: { TaskItem.dayString($0) == t.start }) { "all\(i)" }
                else { t.start ?? "-" }
            return "\(t.id)=\(s)"
        }
        let order = ListGroups.order(board.store.tasks).map(\.id).joined(separator: ",")
        let state = (tasks + ["sel=\(board.selected ?? "-")", "off=\(Int(drag.offsetY))", "order=\(order)",
                              "done=-,\(board.tasks.filter { $0.doneAt != nil }.map(\.id).sorted().joined(separator: ","))",
                              "undo=\(board.canUndo ? 1 : 0)"]).joined(separator: " ")
        Text("probe")
            .font(.system(size: 2)).opacity(0.02).allowsHitTesting(false)
            .accessibilityIdentifier("probe")
            .accessibilityLabel(state)
            // For checks of the Mac app from outside: `defaults read <bundle ID> probe`.
            .onChange(of: state, initial: true) { UserDefaults.standard.set($1, forKey: "probe") }
        #endif
    }
}

struct TaskList: View {
    let board: Board, drag: DragController, delay: Double
    @State private var newTitle = ""
    @FocusState private var adding: Bool
    @State private var addingTo: String?                          // the section whose own add field is open
    @State private var sectionTask = ""
    @FocusState private var addingInside: Bool
    @AppStorage("filter") private var filter = ""                 // "#tag" or "@category", per device; "" = all
    @AppStorage("archiveOpen") private var archiveOpen = false   // per device, collapsed at first
    @AppStorage("collapsed") private var collapsed = ""          // section ids, comma-separated, per device
    @State private var naming: String?                            // "new" or a section id: the name alert is open
    @State private var name = ""
    @State private var swipeID: String?                           // a row being swiped sideways
    @State private var swipeDX: CGFloat = 0
    @State private var openID: String?                            // a row swiped left: its two buttons show
    @State private var tall: Set<String> = []                     // rows showing their whole title (see `shrink`)
    @Environment(\.horizontalSizeClass) private var width
    /// The swiped-open buttons: icons only on a phone, where words covered the whole row.
    private var shelf: CGFloat { width == .compact ? 96 : 168 }

    /// What an empty backlog means: nothing to do, or nothing loaded yet.
    private var empty: some View {
        Text(board.store.reached || !board.store.tasks.isEmpty || board.store.send == nil
             ? "Nothing waiting. Add a task above." : board.store.statusLine)
            .font(.subheadline).foregroundStyle(.secondary).padding(14)
    }

    private var dropAfter: String?? {
        if let d = drag.drag, case .list(let after) = d.landing { return .some(after) }
        return .none
    }

    /// The one selected row shows its whole title (not while the select button collects several).
    private var whole: String? { board.picking ? nil : board.selected }

    /// The row selected before shrinks only once a double click is over, and never during a drag: shrinking at once
    /// moves the rows below it, so the second click (or the drop) would hit another one.
    private func shrink(_ rows: ScrollViewProxy) async {
        guard drag.drag == nil else { return }
        let now = whole
        if let now { tall.insert(now) }
        guard tall.contains(where: { $0 != now }) else { return }
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }
        let before = now.flatMap { drag.rowFrames[$0]?.minY }
        tall = now.map { [$0] } ?? []
        // A long row gone from above can take this one off the screen: then bring its top back.
        try? await Task.sleep(for: .milliseconds(20))   // the frames after the change
        guard let now, let before, !Task.isCancelled, before >= drag.listFrame.minY else { return }
        if (drag.rowFrames[now]?.minY ?? -.infinity) < drag.listFrame.minY { rows.scrollTo(now, anchor: .top) }
    }

    var body: some View {
        ScrollViewReader { rows in
            scroll.task(id: [whole, drag.drag?.id]) { await shrink(rows) }
                // On the list, not on the ? button: that one can be scrolled away when ⌘? is pressed. Beside the list's
                // middle: at its top the popover stuck out above the Mac window. The add box stays in view.
                .popover(isPresented: Bindable(board).cheatsheet, attachmentAnchor: .point(.trailing), arrowEdge: .leading) { Cheatsheet() }
        }
    }

    private var scroll: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        TextField("Add a task", text: $newTitle)
                            .font(.body).submitLabel(.done)
                            .padding(.leading, 14).padding(.vertical, 10)
                            .focused($adding)
                            .onChange(of: board.focusAdd) { adding = true }
                            .accessibilityIdentifier("add")
                        if width != .compact || newTitle.isEmpty {   // on a phone the text gets the whole line
                            Button { board.cheatsheet = true } label: {
                                Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
                                    .padding(.trailing, 10).frame(width: 40, height: 40, alignment: .trailing).contentShape(.rect)   // ends 14 pt from the edge
                            }
                            .buttonStyle(.plain).padding(.trailing, 4)
                            .accessibilityLabel("Cheatsheet").accessibilityIdentifier("help")
                        }
                    }
                    cues(newTitle)
                }
                .modifier(Completing(board: board, text: $newTitle, typing: $adding, visible: drag.listFrame) {
                    // Stays open for the next task; Return on an empty line closes it.
                    adding = !newTitle.trimmingCharacters(in: .whitespaces).isEmpty; board.add(newTitle); newTitle = ""
                })
                let sections = board.sections
                HStack {
                    Text("Backlog  \(board.backlog.count)").lineLimit(1)
                    Spacer()
                    Button { board.picking.toggle(); board.selected = nil } label: {
                        Image(systemName: board.picking ? "checkmark.circle.fill" : "checkmark.circle")
                    }
                    .accessibilityLabel(board.picking ? "Stop selecting" : "Select tasks").accessibilityIdentifier("pick")
                    filterMenu
                    Button { name = ""; naming = "new" } label: { Image(systemName: "plus.rectangle.on.rectangle") }
                        .accessibilityLabel("New section").accessibilityIdentifier("newSection")
                }
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 4)
                .contentShape(.rect)   // else the layer behind takes the taps just beside these small buttons
                .overlay(alignment: .bottom) { if dropAfter == .some(nil) { line } }
                if board.backlog.isEmpty && sections.count == 1 { empty }
                ForEach(sections, id: \.header?.id) { s in
                    if let h = s.header {
                        header(h, s.items)
                        if addingTo == h.id { addField(h) }
                    }
                    if !isCollapsed(s.header?.id) { ForEach(s.items.filter(shows)) { row($0) } }
                }
                let archive = board.archive
                if !archive.isEmpty {
                    Button { archiveOpen.toggle() } label: {
                        HStack(spacing: 6) {
                            chevron(open: archiveOpen)
                            Text("Archive  \(archive.count)")
                        }
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 14).padding(.top, 18).padding(.bottom, 4)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("board")) } action: { drag.rowFrames["archive"] = $0 }
                    .onDisappear { drag.rowFrames["archive"] = nil }
                    .accessibilityIdentifier("archive")
                    if archiveOpen { ForEach(archive.filter(shows)) { row($0) } }
                }
            }
            .padding(.bottom, 40)
            // Empty space, down to the bottom of a short list. A layer behind the rows, not a gesture around them: around
            // them, a double tap on a row lost its second tap.
            .frame(minHeight: drag.listFrame.height, alignment: .top)
            .background { Color.clear.contentShape(.rect).onTapGesture { board.tapAway() } }
        }
        .scrollDismissesKeyboard(.immediately)
        .background(drag.drag?.kind == .move && dropAfter != nil ? Color.accentColor.opacity(0.12) : .clear)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("board")) } action: { drag.listFrame = $0 }
        .alert(naming == "new" ? "New section" : "Rename section", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: $name).accessibilityIdentifier("sectionName")
            Button("Cancel", role: .cancel) {}
            Button(naming == "new" ? "Add" : "Rename") {
                if naming == "new" { board.addSection(name) } else if let id = naming { board.rename(id, name) }
            }
        }
    }

    /// Show only the tasks with one tag or category. Labels come from the tasks themselves.
    private func shows(_ t: TaskItem) -> Bool { filter.isEmpty || labels(t).contains(filter) }
    private func labels(_ t: TaskItem) -> [String] { t.tags.map { "#" + $0 } + (t.category.map { ["@" + $0] } ?? []) }

    private var filterMenu: some View {
        let all = Set(board.tasks.flatMap(labels)).sorted()
        return Menu {
            Picker("Show", selection: $filter) {
                Text("All tasks").tag("")
                ForEach(all, id: \.self) { Text($0).tag($0) }
            }
        } label: {
            if filter.isEmpty { Image(systemName: "line.3.horizontal.decrease.circle") }
            else { Text(filter + " ✕").foregroundStyle(hue(filter)) }
        }
        .accessibilityLabel(filter.isEmpty ? "Filter" : "Showing \(filter)").accessibilityIdentifier("filter")
    }

    /// What the add box understood, as chips (only while it understood something).
    @ViewBuilder private func cues(_ text: String) -> some View {
        let r = CueParser.parse(text, now: board.now)
        let when = (r.start ?? r.date).map { d in
            dayName(d, now: board.now) + (r.time.map { " " + clock($0.h * 60 + $0.m) } ?? "")
        }
        let chips = [when.map { ($0, Color.accentColor) }, r.minutes.map { (span($0), Color.secondary) }].compactMap { $0 }
            + r.tags.map { ("#" + $0, hue("#" + $0)) }
            + (r.category.map { [("@" + (ListGroups.header(named: $0, in: board.store.tasks)?.title ?? $0), hue("@" + $0))] } ?? [])
        if !chips.isEmpty {
            // One line that scrolls sideways: in the phone's narrow list a squeezed chip wrapped letter by letter.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(chips.indices, id: \.self) { i in
                        Text(chips[i].0).font(.caption.weight(.medium)).foregroundStyle(chips[i].1).fixedSize()
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(chips[i].1.opacity(0.12), in: .capsule)
                    }
                }
                .padding(.horizontal, 14)
            }
            .padding(.bottom, 6)
            .accessibilityElement(children: .combine).accessibilityIdentifier("cues")
        }
    }

    private func isCollapsed(_ id: String?) -> Bool { id.map { collapsed.split(separator: ",").contains(Substring($0)) } ?? false }
    private func toggleCollapsed(_ id: String) {
        var ids = collapsed.split(separator: ",").map(String.init)
        if let i = ids.firstIndex(of: id) { ids.remove(at: i) } else { ids.append(id) }
        collapsed = ids.joined(separator: ",")
    }

    /// Where a dragged row would go.
    private var line: some View { Rectangle().fill(Color.accentColor).frame(height: 2).padding(.horizontal, 10) }

    /// Keeps the drop position up to date: frames of the backlog rows on screen.
    private func tracked(_ v: some View, _ id: String) -> some View {
        v.onGeometryChange(for: CGRect.self) { $0.frame(in: .named("board")) } action: { drag.rowFrames[id] = $0 }
            .onDisappear { drag.rowFrames[id] = nil }
            .overlay(alignment: .bottom) { if dropAfter == .some(id) { line } }
    }

    private func openAdd(_ id: String) {
        if isCollapsed(id) { toggleCollapsed(id) }
        sectionTask = ""; addingTo = id
    }

    /// A section's own add field, under its header; it stays open for the next task. Enter on an empty line closes it.
    private func addField(_ h: TaskItem) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                TextField("Add to \(h.title)", text: $sectionTask)
                    .font(.subheadline).submitLabel(.done).focused($addingInside)
                    .onAppear { addingInside = true }
                    .accessibilityIdentifier("addTo.\(h.id)")
                Button { addingTo = nil } label: { Image(systemName: "xmark").font(.caption).padding(.trailing, 6).frame(width: 36, height: 36, alignment: .trailing).contentShape(.rect) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Close")
            }
            .padding(.leading, 34).padding(.trailing, 8)
            cues(sectionTask)
        }
        .modifier(Completing(board: board, text: $sectionTask, typing: $addingInside, visible: drag.listFrame, inside: h.id) {
            if sectionTask.trimmingCharacters(in: .whitespaces).isEmpty { addingTo = nil; return }
            board.add(sectionTask, section: h.id); sectionTask = ""; addingInside = true
        })
    }

    private func chevron(open: Bool) -> some View {
        Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption2).frame(width: 14, alignment: .leading)
    }

    private func header(_ h: TaskItem, _ items: [TaskItem]) -> some View {
        let shut = isCollapsed(h.id)
        return tracked(HStack(spacing: 6) {
            HStack(spacing: 6) {
                chevron(open: !shut)
                Text(h.title).font(.subheadline.weight(.semibold)).lineLimit(1).layoutPriority(1)
                // The minutes only where there is room: on a phone they cut the name short.
                Text(width == .compact ? "\(items.count)" : "\(items.count) · \(span(items.reduce(0) { $0 + $1.minutes }))")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .contentShape(.rect)
            .onTapGesture { toggleCollapsed(h.id) }
            .gesture(HoldDrag(delay: delay,
                              began: { drag.begin(h.id, .lift, at: $0, board: board) },
                              moved: { drag.update($0, board: board, keys: $1) },
                              ended: { drag.end(cancelled: $0, board: board) },
                              clicked: { _, _ in toggleCollapsed(h.id) }))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("section.\(h.id)")
            .accessibilityAddTraits(.isButton)
            if width != .compact {   // on a phone it would cut the name short: there it is in the menu
                // 36 pt to touch. Not on the Mac: it draws a border 8 pt higher than the label, so the box came out twice as
                // high as the menu's beside it (24 pt, sized by the system).
                let mac = ProcessInfo.processInfo.isMacCatalystApp
                Button { openAdd(h.id) } label: { Image(systemName: "plus").frame(width: mac ? nil : 36, height: mac ? 16 : 36).contentShape(.rect) }
                    .accessibilityLabel("Add to \(h.title)").accessibilityIdentifier("sectionAdd.\(h.id)")
            }
            Menu {
                Button("Add a task") { openAdd(h.id) }
                Button("Rename") { name = h.title; naming = h.id }
                Button("Delete section", role: .destructive) { board.delete(h.id) }
            } label: { Image(systemName: "ellipsis").padding(.trailing, 6).frame(width: 36, height: 36, alignment: .trailing).contentShape(.rect) }
                .accessibilityLabel("Section options").accessibilityIdentifier("sectionMenu.\(h.id)")
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.top, 8)
        .opacity(drag.drag?.ids.contains(h.id) == true ? 0.35 : 1), h.id)
    }

    /// A tap or click on a row: Shift selects the range, ⌘ (or the select button) adds or removes it, the title text
    /// opens for typing, the rest of the row selects it. With tap-to-place on, a tap on the title only selects.
    private func tapped(_ t: TaskItem, at p: CGPoint, keys: UIKeyModifierFlags = []) {
        if openID != nil { openID = nil; return }
        if keys.contains(.shift) {
            board.extendSelection(to: t.id, in: board.sections.filter { !isCollapsed($0.header?.id) }.flatMap { $0.items.filter(shows) }.map(\.id))
        } else if board.picking || keys.contains(.command) {
            board.toggleSelected(t.id)
        } else if t.doneAt == nil, !Board.tapPlace, drag.titleFrames[t.id]?.contains(p) == true {
            board.selected = t.id; board.editing = t.id
        } else {
            board.selected = board.selected == t.id ? nil : t.id
        }
    }

    private let rowPad: CGFloat = 5   // above and below a row's words, one line or more

    private func row(_ t: TaskItem) -> some View {
        let ticking = board.ticking(t.id), done = ticking || t.doneAt != nil   // while ticking, `t` still reads as open
        // The circle stays put when the row grows. The words start 4 pt inside its 44 pt touch area, which stays on top.
        let v = HStack(alignment: .top, spacing: -4) {
            Button { board.toggleDone(t.id) } label: {
                Text(" ").font(.subheadline).frame(width: 20)   // as high as the title's first line: the circle sits in its middle
                    .overlay {
                        Image(systemName: ticking ? "circle.fill" : done ? "checkmark.circle.fill" : "circle")
                            .font(.title3).foregroundStyle(done ? Color.accentColor : .secondary).fixedSize()
                            .overlay { Tick(on: ticking).font(.caption2.weight(.bold)) }
                    }
                    .padding(.leading, 14).padding(.top, rowPad)
                    .frame(width: 44, height: 44, alignment: .topLeading).contentShape(.rect)
            }
            .buttonStyle(.plain).zIndex(1)
            .accessibilityIdentifier("done.\(t.id)")
            .accessibilityLabel(done ? "Mark not done" : "Mark done")
            words(t)
        }
        .padding(.trailing, 6)
        .background(board.selection.contains(t.id) ? Color.accentColor.opacity(0.14) : .clear)
        .opacity(drag.drag?.ids.contains(t.id) == true ? 0.35 : 1)
        .geometryGroup()   // moves as one piece when a ticked row above it leaves
        return Group { if t.doneAt == nil { tracked(swipeable(v, t), t.id) } else { v } }
    }

    /// A row's title and small line: gestures on them, or the title open for typing.
    @ViewBuilder private func words(_ t: TaskItem) -> some View {
        if board.editing == t.id {
            // No row gestures while typing: the hold-drag would take the clicks that move the cursor.
            VStack(alignment: .leading, spacing: 2) { TitleField(board: board, id: t.id, title: t.title); details(t) }
                .padding(.vertical, rowPad).frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(t.title).font(.subheadline).strikethrough(t.doneAt != nil)
                    .lineLimit(whole == t.id || tall.contains(t.id) ? nil : 3)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("board")) } action: { drag.titleFrames[t.id] = $0 }
                details(t)
            }
            .padding(.vertical, rowPad).frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
            .contentShape(.rect)
            .onTapGesture(coordinateSpace: .named("board")) { tapped(t, at: $0) }
            .gesture(HoldDrag(delay: delay,
                              began: { drag.begin(t.id, .lift, at: $0, board: board) },
                              moved: { drag.update($0, board: board, keys: $1) },
                              ended: { drag.end(cancelled: $0, board: board) },
                              clicked: { tapped(t, at: $0, keys: $1) }))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("task.\(t.id)")
            .accessibilityAddTraits(board.selection.contains(t.id) ? [.isButton, .isSelected] : .isButton)
        }
    }

    /// The small line under a title: label and length.
    private func details(_ t: TaskItem) -> some View {
        HStack(spacing: 6) {
            if !label(t).isEmpty { Text(label(t)).foregroundStyle(hue(t)) }
            Text("\(t.minutes)m").foregroundStyle(.secondary)
        }
        .font(.caption)
    }

    private func shelfLabel(_ title: String, _ icon: String) -> some View {
        Group { if width == .compact { Label(title, systemImage: icon).labelStyle(.iconOnly) } else { Text(title) } }
    }

    /// Swipe right: done. Swipe left: "To today" and Delete (both with undo).
    private func swipeable(_ v: some View, _ t: TaskItem) -> some View {
        let dx = swipeID == t.id ? swipeDX : openID == t.id ? -shelf : 0
        return v
            .background(Color(uiColor: .systemBackground))
            .offset(x: dx)
            .background(alignment: dx > 0 ? .leading : .trailing) {
                if dx > 0 {
                    Image(systemName: "checkmark").font(.headline).foregroundStyle(.white)
                        .padding(.leading, 18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .background(dx > 80 ? Color.green : Color.green.opacity(0.5))
                } else if dx < 0 {
                    HStack(spacing: 0) {
                        Button { openID = nil; board.toToday(t.id) } label: { shelfLabel("To today", "calendar.badge.clock") }
                            .frame(width: shelf / 2).frame(maxHeight: .infinity).background(Color.blue)
                            .accessibilityIdentifier("toToday.\(t.id)")
                        Button { openID = nil; board.delete(t.id) } label: { shelfLabel("Delete", "trash") }
                            .frame(width: shelf / 2).frame(maxHeight: .infinity).background(Color.red)
                            .accessibilityIdentifier("swipeDelete.\(t.id)")
                    }
                    .font(.footnote.weight(.semibold)).foregroundStyle(.white).buttonStyle(.plain)
                }
            }
            .gesture(SideSwipe(changed: { d in
                swipeID = t.id; swipeDX = d + (openID == t.id ? -shelf : 0)
                if openID != t.id { openID = nil }
            }, ended: { d in
                let total = d + (openID == t.id ? -shelf : 0)
                swipeID = nil; swipeDX = 0
                if total > 80 { openID = nil; board.toggleDone(t.id) } else { openID = total < -60 ? t.id : nil }
            }))
            .animation(.snappy(duration: 0.2), value: dx)
    }
}

/// The white check that draws itself on a task just marked done. Reduce Motion: it is simply there.
struct Tick: View {
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            if on { Image(systemName: "checkmark").transition(.asymmetric(insertion: still ? .identity : Self.draw, removal: .identity)) }
        }
        .foregroundStyle(.white)
        .animation(.default, value: on)
        .allowsHitTesting(false)
    }

    private static var draw: AnyTransition {
        if #available(iOS 26, *) { AnyTransition(.symbolEffect(.drawOn, options: .speed(1.5))) } else { AnyTransition(.symbolEffect(.appear)) }
    }
}

/// A row's title while it is typed in. Saved once, when it closes (Return, a click elsewhere, the bar's ✕), and only
/// if it was changed, so a poll cannot rewrite the text being typed nor an unchanged close undo a newer synced title.
/// With `Board.draftID` it is the title of a new block on the timeline: only Return saves that one, and it takes cues.
struct TitleField: View {
    let board: Board, id: String
    let time: Text?, visible: CGRect   // a new block's: the line above its title, and the timeline as it shows on the screen
    @State private var text: String
    @State private var opened: String
    @FocusState private var typing: Bool

    init(board: Board, id: String, title: String, time: Text? = nil, visible: CGRect = .zero) {
        self.board = board; self.id = id; self.time = time; self.visible = visible
        _text = State(initialValue: title); _opened = State(initialValue: title)
    }

    var body: some View {
        if let time {
            VStack(alignment: .leading, spacing: 1) {
                time.font(.caption2.monospacedDigit()).accessibilityIdentifier("draftTime")
                field   // last: the grid scrolls just this far above the keyboard
            }
            .modifier(Completing(board: board, text: $text, typing: $typing, visible: visible, dated: true, cancel: { board.draft = nil }) { close(text, entered: true) })
        } else { field.onSubmit { close(text, entered: true) } }
    }

    private var field: some View {
        TextField("Title", text: $text, prompt: id == Board.draftID ? Text("New task").foregroundStyle(.white.opacity(0.8)) : nil, axis: .vertical)
            .font(.subheadline).submitLabel(.done).focused($typing)
            .onAppear { typing = true }
            .onChange(of: text) { old, new in
                guard new.contains(where: \.isNewline) else { return }   // Return in a field that wraps types a line break
                text = new.count == old.count + 1 ? new.filter { !$0.isNewline } : new.split(whereSeparator: \.isNewline).joined(separator: " ")
                close(text, entered: true)
            }
            .onChange(of: typing) { if !typing { close(text, entered: false) } }
            .onDisappear { if id == Board.draftID { board.draft = nil } else if text != opened { board.rename(id, text) } }
            .accessibilityIdentifier("edit.\(id)")
    }

    private func close(_ text: String, entered: Bool) {
        if id == Board.draftID { board.closeDraft(text, entered: entered) } else if board.editing == id { board.editing = nil }
    }
}

/// The bar for several selected tasks. No second tap on Delete: one Undo brings them all back.
struct PickBar: View {
    let board: Board

    var body: some View {
        HStack(spacing: 12) {
            Text("\(board.chosen.count) selected").font(.subheadline.weight(.semibold)).accessibilityIdentifier("picked")
            Spacer()
            Button("Done") { board.changeSelected(["done_at": .number((Date().timeIntervalSince1970 * 1000).rounded())], say: "done") }
                .accessibilityIdentifier("doneAll")
            Button("Delete", role: .destructive) { board.changeSelected(["deleted": .number(1)], say: "deleted") }
                .accessibilityIdentifier("deleteAll")
            Button { board.selection = []; board.picking = false } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.bar)
    }
}

struct TaskBar: View {
    let board: Board
    @State private var title = ""
    @State private var sure = false   // Delete takes two taps
    @State private var notesOpen = false

    var body: some View {
        if let id = board.selected, let t = board.task(id) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    TextField("Title", text: $title)
                        .font(.subheadline.weight(.semibold)).lineLimit(1)
                        .onSubmit { board.rename(id, title) }
                        .onAppear { title = t.title }
                        .onChange(of: id) { title = t.title; sure = false }
                        .onChange(of: t.title) { _, new in title = new }
                        .accessibilityIdentifier("title")
                    Text(t.startDate.flatMap { DayGrid.minutes(of: $0, in: $0) }.map { "\(clock($0))–\(clock($0 + t.minutes))" }
                         ?? (Board.tapPlace ? "Tap a time to place it" : "Drag it to a time"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { notesOpen = true } label: { Image(systemName: t.notes.isEmpty ? "note.text.badge.plus" : "note.text") }
                    .accessibilityLabel("Notes").accessibilityIdentifier("notes")
                if t.start != nil {
                    Button { board.backToList(id); board.selected = nil } label: { Image(systemName: "arrow.uturn.left") }
                        .accessibilityLabel("Back to list")
                }
                Button(t.doneAt == nil ? "Done" : "Not done") { board.toggleDone(id) }
                Button(sure ? "Delete?" : "Delete", role: .destructive) {
                    if sure { board.delete(id) } else { sure = true }
                }
                .accessibilityIdentifier("delete")
                // While the row itself is typed in, that field saves; this one still holds the old title.
                Button { if board.editing != id { board.rename(id, title) }; board.selected = nil } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.bar)
            .sheet(isPresented: $notesOpen) { NotesSheet(board: board, id: id, text: t.notes, opened: t.notes) }
        }
    }
}

/// A task's notes: markdown shown with inline formatting (bold, italic, code, links; line breaks kept), edited as
/// raw text. Saved once, on Done or when the sheet closes, so a poll never rewrites what is being typed.
struct NotesSheet: View {
    let board: Board, id: String
    @State var text: String
    let opened: String   // the note as the sheet opened: an unchanged close must not write back over a newer synced note
    @State private var editing: Bool
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss

    /// An empty note opens in the editor; deciding that from the live text flipped to preview on the first letter.
    init(board: Board, id: String, text: String, opened: String) {
        self.board = board; self.id = id; self.opened = opened
        _text = State(initialValue: text); _editing = State(initialValue: text.isEmpty)
    }

    var body: some View {
        NavigationStack {
            Group {
                if editing {
                    TextEditor(text: $text).font(.body.monospaced()).padding(.horizontal, 10)
                        .focused($typing).onAppear { typing = true }
                        .accessibilityIdentifier("notesEditor")
                } else {
                    ScrollView {
                        Text((try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                             ?? AttributedString(text))
                            .frame(maxWidth: .infinity, alignment: .leading).padding(16).textSelection(.enabled)
                            .accessibilityIdentifier("notesText")
                    }
                }
            }
            .navigationTitle(board.task(id)?.title ?? "Notes").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !text.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(editing ? "Preview" : "Edit") { editing.toggle() }.accessibilityIdentifier("notesMode")
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("notesDone") }
            }
        }
        .onDisappear { if text != opened { board.setNotes(id, text) } }
    }
}

/// The sync state in words; a tap on a dropped-change note clears it.
struct SyncLine: View {
    let store: Store

    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(store.statusLine).accessibilityIdentifier("sync")
            ForEach(store.dropped, id: \.self) { Text($0).foregroundStyle(.orange).onTapGesture { store.clearDropped() } }
        }
        .font(.caption).foregroundStyle(store.error == nil ? Color.secondary : Color.orange)
        .lineLimit(2).multilineTextAlignment(.trailing)
    }
}

/// Asked once per iPhone/iPad (and whenever the server refuses the token).
struct TokenSheet: View {
    let board: Board
    @State private var token = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Docket token").font(.title2.weight(.semibold))
            Text("On the Mac: pbcopy < ~/.config/docket/token, then paste it here.")
                .font(.subheadline).foregroundStyle(.secondary)
            SecureField("Token", text: $token).textFieldStyle(.roundedBorder).accessibilityIdentifier("token")
            if let problem { Text("Not signed in: \(problem)").font(.subheadline).foregroundStyle(.orange).accessibilityIdentifier("tokenProblem") }
            Button("Save") {
                Token.save(token)
                Task { await board.store.kick(); problem = board.store.needsToken ? board.store.error : nil }
            }
            .buttonStyle(.borderedProminent).disabled(token.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(24)
        .onAppear { if Token.read() != nil { problem = board.store.error } }   // a saved token the server no longer takes
        .interactiveDismissDisabled()
    }
}
