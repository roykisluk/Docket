import SwiftUI
import DocketCore

/// The shown days (1, 3 or 7 columns), 00:00 to 24:00, opened one hour before now (never before the workday starts). Tasks
/// dated with no time sit in the all-day row above, outside the scroll view.
struct Timeline: View {
    let board: Board, drag: DragController, delay: Double
    @State private var width: CGFloat = 300
    @AppStorage("dayStart") private var dayStart = 8 * 60
    @AppStorage("dayEnd") private var dayEnd = 22 * 60
    /// A pinch in progress: the grid it started from, and the minute under the fingers with its height in the view.
    @State private var pinch: (base: DayGrid, minute: Double, viewY: CGFloat)?
    private var grid: DayGrid { drag.grid }
    private var gutter: CGFloat { drag.gutter }
    private var cw: CGFloat { drag.columnWidth(width, days: board.days) }
    private func x(_ column: Int) -> CGFloat { gutter + CGFloat(column) * cw }

    var body: some View {
        VStack(spacing: 0) {
            AllDayRow(board: board, drag: drag, delay: delay)
            if board.calendars.refused {
                Link("Calendars off. Turn on in Settings", destination: URL(string: UIApplication.openSettingsURLString)!)
                    .font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity).padding(.vertical, 2).accessibilityIdentifier("calendarsOff")
            }
            Divider()
            scroll
        }
    }

    private var scroll: some View {
        ScrollView(.vertical) {
            ZStack(alignment: .topLeading) {
                hours
                empty
                // The days follow a sideways swipe; the hour labels stay.
                ZStack(alignment: .topLeading) {
                    offHours
                    columnLines
                    background
                    nowLine
                    blocks
                    landing
                    draft
                }
                .modifier(DaySlide(drag: drag))
            }
            .frame(maxWidth: .infinity, minHeight: drag.topPad * 2 + grid.y(minutes: DayGrid.dayMinutes), alignment: .topLeading)
            .contentShape(.rect)
            // Pinch to zoom the hours, around the fingers.
            .simultaneousGesture(MagnifyGesture()
                .onChanged { v in
                    if drag.drag?.kind == .mark { drag.end(cancelled: true, board: board) }   // the first finger held still before the second came
                    if pinch == nil {
                        let y = v.startLocation.y   // content space: 0 is the top of the scroll content
                        pinch = (grid, grid.minutes(y: y - drag.topPad), y - drag.offsetY)
                    }
                    if let p = pinch { drag.zoom(from: p.base, by: v.magnification, minute: p.minute, viewY: p.viewY) }
                }
                .onEnded { _ in pinch = nil })
            // Swipe sideways: the next or previous day (3 days, a week: by that many).
            .gesture(DaySwipe(changed: { dx in if drag.drag == nil { drag.swipeDX = dx } }, ended: { swiped($0, $1) }))
        }
        .scrollPosition(Bindable(drag).position)
        .onScrollGeometryChange(for: [CGFloat].self) { [$0.contentOffset.y, $0.contentSize.height - $0.containerSize.height] } action: { _, v in
            if drag.drag == nil { drag.offsetY = v[0] }   // during a drag the autoscroll owns it
            drag.maxOffsetY = max(v[1], 0)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("board")) } action: { drag.timelineFrame = $0; width = $0.width }
        .onAppear {
            let now = DayGrid.minutes(of: board.now, in: board.day) ?? 0
            drag.position.scrollTo(y: grid.y(minutes: max(dayStart, now - 60)) + drag.topPad - 10)   // the first hour label whole, not half under the all-day row
        }
        .accessibilityIdentifier("timeline")
    }

    /// Past 70 pt, or flicked: move by the days shown, then let the new days slide in from the side it went.
    private func swiped(_ dx: CGFloat, _ speed: CGFloat) {
        guard drag.drag == nil, abs(dx) > 70 || abs(speed) > 600 else {
            withAnimation(.snappy(duration: 0.2)) { drag.swipeDX = 0 }; return
        }
        let forward = abs(speed) > 600 ? speed < 0 : dx < 0   // a flick goes the way it was flicked
        board.shift(days: forward ? board.days : -board.days)
        drag.slideIn(from: forward ? width * 0.3 : -width * 0.3)
    }

    /// The grid itself, under the blocks, so a press on a block never reaches it: a tap adds a task at that time (or places
    /// the selected one), a hold and drag (pointer: a drag) marks the window of a new one.
    private var empty: some View {
        Color.clear.frame(height: drag.topPad * 2 + grid.y(minutes: DayGrid.dayMinutes)).contentShape(.rect)
            .onTapGesture(coordinateSpace: .named("board")) { tapped($0) }
            .gesture(HoldDrag(delay: delay,
                              began: { drag.begin(Board.draftID, .mark, at: $0, board: board) },
                              moved: { drag.update($0, board: board, keys: $1) },
                              ended: { drag.end(cancelled: $0, board: board) },
                              clicked: { p, _ in tapped(p) }))
    }

    private func tapped(_ p: CGPoint) {
        board.tapSlot(grid.start(top: drag.contentY(p) - grid.hourHeight / 8, minutes: 15), column: drag.column(p.x, days: board.days))
    }

    private var hours: some View {
        ForEach(0...24, id: \.self) { h in
            HStack(spacing: 6) {
                Text(clock(h * 60 % (24 * 60))).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: gutter - 8, alignment: .trailing)
                    .accessibilityIdentifier("hour.\(h)")
                Rectangle().fill(.separator).frame(height: 0.5)
            }
            .frame(height: 14)
            .offset(y: drag.topPad + grid.y(minutes: h * 60) - 7)
        }
    }

    /// Before and after the workday: a faint grey band.
    private var offHours: some View {
        ForEach([(0, dayStart), (dayEnd, DayGrid.dayMinutes)].filter { $0.1 > $0.0 }, id: \.0) { s, e in
            Rectangle().fill(Color.secondary.opacity(0.07))
                .frame(width: max(width - gutter, 0), height: grid.y(minutes: e - s))
                .offset(x: gutter, y: drag.topPad + grid.y(minutes: s))
                .allowsHitTesting(false)
        }
    }

    /// Thin lines between day columns.
    private var columnLines: some View {
        ForEach(1..<max(board.days, 1), id: \.self) { i in
            Rectangle().fill(.separator).frame(width: 0.5, height: grid.y(minutes: DayGrid.dayMinutes))
                .offset(x: x(i) - 1, y: drag.topPad)
                .allowsHitTesting(false)
        }
    }

    /// Shortest length a block or event is laid out with: what its 16 pt minimum height covers, so a short one
    /// does not hide the one after it.
    private var shortest: Int { max(1, Int((16 / grid.hourHeight * 60).rounded(.up))) }

    /// Columns for one day: the tasks' blocks and the calendar events share them, so one never hides the other.
    /// Events are keyed `ev:<id>`.
    private func slots(_ d: Date) -> [String: BlockLayout.Slot] {
        let blocks = board.blocks(on: d).map { ($0.task.id, $0.start, $0.start + $0.task.minutes) }
        let events = Background.timed(board.background, on: d).map { ("ev:" + $0.event.id, $0.start, $0.end) }
        return BlockLayout.pack((blocks + events).map { (id: $0.0, start: $0.1, end: max($0.2, $0.1 + shortest)) })
    }

    /// Calendar events, faint in their calendar's colour, in their own column beside any block at the same time;
    /// taps and drops go through them.
    private var background: some View {
        ForEach(Array(board.shown.enumerated()), id: \.offset) { i, d in
            let lay = slots(d)
            ForEach(Background.timed(board.background, on: d), id: \.event.id) { e in
                let s = lay["ev:" + e.event.id] ?? .init(column: 0, columns: 1)
                let colW = cw / CGFloat(max(s.columns, 1))
                RoundedRectangle(cornerRadius: 4).fill(Color(hex: e.event.color).opacity(0.18))
                    .overlay(alignment: .leading) { Rectangle().fill(Color(hex: e.event.color)).frame(width: 2) }
                    .overlay(alignment: .topLeading) {
                        Text(e.event.title).font(.caption2).foregroundStyle(.secondary).lineLimit(1).padding(.leading, 5).padding(.top, 1)
                    }
                    .clipShape(.rect(cornerRadius: 4))
                    .frame(width: colW - 2, height: max(grid.y(minutes: e.end - e.start) - 1, 8))
                    .offset(x: x(i) + CGFloat(s.column) * colW, y: drag.topPad + grid.y(minutes: e.start))
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("bg.\(e.event.title)")
            }
        }
    }

    private var nowLine: some View {
        ForEach(Array(board.shown.enumerated()), id: \.offset) { i, d in
            if let m = DayGrid.minutes(of: board.now, in: d) {
                Rectangle().fill(.red).frame(width: board.days == 1 ? width - gutter : cw, height: 1.5)
                    .offset(x: x(i), y: drag.topPad + grid.y(minutes: m))
                    .allowsHitTesting(false)
            }
        }
    }

    private struct Placed: Identifiable { var task: TaskItem; var start: Int; var minutes: Int; var frame: CGRect; var id: String { task.id } }

    /// Where each block goes: its day's column; overlapping ones of one day side by side; a block being resized
    /// shows its new length.
    private var placed: [Placed] {
        var out: [Placed] = []
        for (i, d) in board.shown.enumerated() {
            let items = board.blocks(on: d)
            let lay = slots(d)
            for b in items {
                let s = lay[b.task.id] ?? .init(column: 0, columns: 1)
                let colW = cw / CGFloat(s.columns)
                var start = b.start, minutes = b.task.minutes
                if let d = drag.drag, d.id == b.task.id {
                    switch d.landing {
                    case .length(let m): minutes = m
                    case .top(let s, let m): start = s; minutes = m
                    default: break
                    }
                }
                let frame = CGRect(x: x(i) + CGFloat(s.column) * colW, y: drag.topPad + grid.y(minutes: start) + 1,
                                   width: colW - 2, height: max(grid.y(minutes: minutes) - 2, 16))
                out.append(Placed(task: b.task, start: start, minutes: minutes, frame: frame))
            }
        }
        return out
    }

    private var blocks: some View {
        ForEach(placed) { p in
            BlockView(board: board, drag: drag, task: p.task, start: p.start, minutes: p.minutes, delay: delay, narrow: p.frame.width < 80,
                      tall: p.frame.height >= 40)
                .frame(width: p.frame.width, height: p.frame.height)
                .offset(x: p.frame.minX, y: p.frame.minY)
        }
    }

    /// Column, start and length of the landing outline: a plain drop keeps the task's length, a fill takes the stretch.
    private static func outline(_ l: DragController.Landing?, _ t: TaskItem?) -> (Int, Int, Int)? {
        switch l {
        case .slot(let i, let m): (i, m, t?.minutes ?? 30)
        case .fill(let i, let s, let m): (i, s, m)
        default: nil
        }
    }

    /// Dashed outline with the time where the dragged task would land; a window being marked is filled and shows its end too.
    @ViewBuilder private var landing: some View {
        if let d = drag.drag, let (i, m, len) = Self.outline(d.landing, board.task(d.id)) {
            let new = d.kind == .mark, color = board.task(d.id).map { hue($0) } ?? Color.accentColor
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                .foregroundStyle(color)
                .background(color.opacity(new ? 0.15 : 0), in: .rect(cornerRadius: 6))
                .overlay(alignment: .topLeading) {
                    Text(new ? "\(clock(m))–\(clock(m + len))" : clock(m)).font(.caption.weight(.semibold).monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.6).padding(new ? 2 : 4)
                        .accessibilityIdentifier("landing")
                }
                .frame(width: cw, height: grid.y(minutes: len))
                .offset(x: x(i), y: drag.topPad + grid.y(minutes: m))
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder private var draft: some View {
        if let d = board.draft, let i = board.shown.firstIndex(where: { Calendar.current.isDate($0, inSameDayAs: d.day) }) {
            let w = max(cw - 2, min(150, width - gutter - 8))
            DraftView(board: board, slot: d, height: grid.y(minutes: d.minutes) - 2)
                .frame(width: w)
                .offset(x: min(x(i), x(board.days) - w), y: drag.topPad + grid.y(minutes: d.start) + 1)
        }
    }
}

/// The new block's title, open for typing at its time. As wide as its day, but never too narrow to type in.
private struct DraftView: View {
    let board: Board, slot: Board.Draft, height: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text((board.days > 1 ? slot.day.formatted(.dateTime.weekday(.abbreviated).day()) + "  " : "")
                 + "\(clock(slot.start))–\(clock(slot.start + slot.minutes))")
                .font(.caption2.monospacedDigit()).accessibilityIdentifier("draftTime")
            TitleField(board: board, id: Board.draftID, title: "")   // last: the grid scrolls just this far above the keyboard
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
        .background(Color(hex: "#3B6E8F"), in: .rect(cornerRadius: 6))   // a block with no label
        .foregroundStyle(.white).tint(.white)
        .contentShape(.rect)
        .onTapGesture {}   // beside its words: not a tap on the empty grid
        .background { Button("Cancel") { board.draft = nil }.keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false).accessibilityHidden(true) }
    }
}

/// The days under a sideways swipe: they follow the finger, then the new days slide in and rest at 0. The slide is a
/// keyframe animation, not `swipeDX` set to the side and then to 0 `withAnimation`: a view could miss that second write.
private struct DaySlide: ViewModifier {
    let drag: DragController
    func body(content: Content) -> some View {
        let dx = drag.swipeDX, from = drag.slideFrom
        content.keyframeAnimator(initialValue: CGFloat(0), trigger: drag.slides) { $0.offset(x: dx + $1) } keyframes: { _ in
            MoveKeyframe(from)
            LinearKeyframe(0, duration: 0.22, timingCurve: .easeOut)   // a spring would stop 0.3 pt short
        }
    }
}

/// Above the timeline: per shown day, its date (3 days, Week) and its tasks dated with no time, as chips. A drop
/// here dates a task to that day; a chip drags to a time, to another day, or back to the list.
struct AllDayRow: View {
    let board: Board, drag: DragController, delay: Double
    @State private var width: CGFloat = 300

    var body: some View {
        let cw = drag.columnWidth(width, days: board.days)
        HStack(alignment: .top, spacing: 0) {
            Text("all-day").font(.caption2).foregroundStyle(.secondary)
                .frame(width: drag.gutter - 8, alignment: .trailing).padding(.trailing, 8).padding(.top, 6)
            ForEach(Array(board.shown.enumerated()), id: \.offset) { i, d in
                VStack(alignment: .leading, spacing: 2) {
                    if board.days > 1 {
                        Text(d.formatted(.dateTime.weekday(.abbreviated).day()))
                            .font(.caption2.weight(Calendar.current.isDate(d, inSameDayAs: board.now) ? .bold : .regular))
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .accessibilityIdentifier("dayHead.\(i)")
                    }
                    ForEach(Background.allDay(board.background, on: d)) { e in
                        Text(e.title).font(.caption2).lineLimit(1).padding(.horizontal, 4).padding(.vertical, 1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(hex: e.color).opacity(0.18), in: .rect(cornerRadius: 4))
                            .foregroundStyle(.secondary).allowsHitTesting(false)
                            .accessibilityIdentifier("bg.\(e.title)")
                    }
                    ForEach(board.allDay(on: d)) { chip($0) }
                }
                .padding(.vertical, 3).padding(.horizontal, 1)
                .frame(width: cw, alignment: .topLeading)
                .frame(minHeight: 28, alignment: .top)
                .background(dropping(i) ? Color.accentColor.opacity(0.15) : .clear)
                .contentShape(.rect)
                .onTapGesture { board.tapAllDay(i) }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("allDay.\(i)")
                .modifier(DaySlide(drag: drag))
            }
            Spacer(minLength: 0)
        }
        // Take the width offered, never the content's: the columns are computed from `width`, so a row sized by its
        // content measured itself 6 pt narrower each pass and never settled (iPhone 15, 3 days: launch watchdog, 2026-12-20).
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("board")) } action: { drag.allDayFrame = $0; width = $0.width }
    }

    private func dropping(_ i: Int) -> Bool {
        if let d = drag.drag, case .allDay(let j) = d.landing { return i == j }
        return false
    }

    private func chip(_ t: TaskItem) -> some View {
        Text(t.title).font(.caption2.weight(.semibold)).lineLimit(1)
            .padding(.horizontal, 4).padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill(t).opacity(t.doneAt == nil || board.ticking(t.id) ? 1 : 0.35), in: .rect(cornerRadius: 4))
            .foregroundStyle(.white)
            .overlay(alignment: .trailing) { Tick(on: board.ticking(t.id)).font(.caption2.weight(.heavy)).padding(.trailing, 4) }
            .overlay { if board.selection.contains(t.id) { RoundedRectangle(cornerRadius: 4).strokeBorder(.primary, lineWidth: 2) } }
            .contentShape(.rect)
            .onTapGesture { board.selected = board.selected == t.id ? nil : t.id }
            .gesture(HoldDrag(delay: delay,
                              began: { drag.begin(t.id, .lift, at: $0, board: board) },
                              moved: { drag.update($0, board: board, keys: $1) },
                              ended: { drag.end(cancelled: $0, board: board) },
                              clicked: { _, _ in board.selected = board.selected == t.id ? nil : t.id }))
            .opacity(drag.drag?.id == t.id ? 0.35 : 1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(t.title)
            .accessibilityIdentifier("chip.\(t.id)")
            .accessibilityAddTraits(.isButton)
    }
}

struct BlockView: View {
    let board: Board, drag: DragController, task: TaskItem, start: Int, minutes: Int, delay: Double, narrow: Bool
    var tall = true   // room for a grabber on each edge; a short block keeps only the bottom one, so it can still be held
    @GestureState private var pressing = false
    private var selected: Bool { board.selected == task.id }
    private var missed: Bool { ListGroups.missed(task, now: board.now) }

    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            // A block that ended today unfinished is red until tomorrow's roll-back.
            .fill(missed ? Color(hex: "#C0262D") : fill(task).opacity(task.doneAt == nil || board.ticking(task.id) ? 1 : 0.35))
            // Missed: hatched, as on the web page, so it does not rest on the red alone.
            .overlay { if missed { Hatch().stroke(.white.opacity(0.3), lineWidth: 3) } }
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 0) {
                    // A narrow column (3 days on a phone, Week): the title gets every line the block has.
                    Text(task.title).font(.caption.weight(.semibold)).strikethrough(task.doneAt != nil)
                        .minimumScaleFactor(narrow ? 0.75 : 1)
                    if minutes >= 45 && !narrow { Text("\(clock(start))–\(clock(start + minutes))").font(.caption2) }
                }
                .foregroundStyle(.white).padding(.horizontal, 5).padding(.vertical, 2)
            }
            .overlay(alignment: .trailing) { Tick(on: board.ticking(task.id)).font((tall ? Font.title3 : .caption).weight(.heavy)).padding(.trailing, 6) }
            .clipShape(.rect(cornerRadius: 6))
            .overlay { if selected { RoundedRectangle(cornerRadius: 6).strokeBorder(.primary, lineWidth: 2) } }
            .contentShape(.rect)
            .onTapGesture { board.selected = selected ? nil : task.id }
            .gesture(HoldDrag(delay: delay,
                              began: { drag.begin(task.id, .move, at: $0, board: board) },
                              moved: { drag.update($0, board: board, keys: $1) },
                              ended: { drag.end(cancelled: $0, board: board) },
                              clicked: { _, _ in board.selected = selected ? nil : task.id }))
            .opacity(drag.drag?.id == task.id && drag.drag?.kind == .move ? 0.35 : 1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(task.title), \(clock(start))–\(clock(start + minutes))")
            .accessibilityIdentifier("block.\(task.id)")
            .accessibilityAddTraits(.isButton)
            .overlay(alignment: .bottom) { if selected { grabber(.resize) } }
            .overlay(alignment: .top) { if selected && tall { grabber(.resizeTop) } }
    }

    /// Resize handles on the selected block, on its bottom edge (length) and top edge (start, same end): 44 pt
    /// targets, no hold, so they win over the scroll view.
    private func grabber(_ kind: DragController.Kind) -> some View {
        Capsule().fill(.primary).frame(width: 28, height: 5)
            .frame(width: 44, height: 28)
            .contentShape(.rect)
            .offset(y: kind == .resize ? 14 : -14)
            // A SwiftUI drag here, not HoldDrag: the UIKit recognizer never fired on this handle (log, 2026-12-16).
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("board"))
                .updating($pressing) { _, s, _ in s = true }
                .onChanged { v in
                    if drag.drag == nil { drag.begin(task.id, kind, at: v.startLocation, board: board) }
                    drag.update(v.location, board: board)
                }
                .onEnded { _ in drag.end(cancelled: false, board: board) })
            // SwiftUI skips onEnded when the touch is cancelled; the gesture state still resets, so end it here.
            .onChange(of: pressing) { _, now in
                if !now, drag.drag?.kind == kind { drag.end(cancelled: true, board: board) }
            }
            .accessibilityElement()
            .accessibilityLabel(kind == .resize ? "Resize end" : "Resize start")
            .accessibilityIdentifier(kind == .resize ? "grabber" : "grabberTop")
    }
}

/// Diagonal stripes, 10 pt apart, for a missed block.
struct Hatch: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        var x = r.minX - r.height
        while x < r.maxX { p.move(to: CGPoint(x: x, y: r.maxY)); p.addLine(to: CGPoint(x: x + r.height, y: r.minY)); x += 10 }
        return p
    }
}
