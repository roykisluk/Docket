import SwiftUI
import DocketCore

/// One drag at a time: a task lifted from the list, a block moved, or a block's top or bottom edge resized. Positions are in
/// the root view's coordinate space, `board`; the timeline's frame and scroll offset turn them into minutes.
@MainActor @Observable final class DragController {
    /// `mark`: no task, a window for a new one, pulled open on the empty grid.
    enum Kind { case lift, move, resize, resizeTop, mark }
    /// `list(after:)`: in the list, right after that backlog row (nil: the top). `day`/`allDay`: a column of the
    /// timeline (0 = `Board.day`).
    /// `fill`: Option held over the timeline: the block takes the whole free stretch under the pointer.
    /// `top`: the top edge dragged: a new start, same end.
    enum Landing: Equatable { case list(after: String?), slot(day: Int, minutes: Int), length(Int), allDay(Int),
                              fill(day: Int, start: Int, minutes: Int), top(start: Int, minutes: Int) }
    struct Drag {
        var id: String, kind: Kind, point: CGPoint, grab: CGFloat, landing: Landing?
        var ids: [String] = []   // what moves: the row, the selected rows, or a section header with its tasks
        /// Entered across the bottom (top) edge, e.g. from the list under the timeline: no autoscroll that way until
        /// the finger has left that edge's band, so crossing it on the way in does not scroll.
        var noDown = false, noUp = false
        var option = false   // Option key held (Mac, iPad keyboard)
        var archived = false   // lifted from the archive
    }

    var drag: Drag?
    var position = ScrollPosition(edge: .top)
    /// Points per hour: pinch (or ⌘+ ⌘−) zooms, kept per device. `-hourHeight 56` pins it (the UI tests count on 56).
    var grid = DayGrid(hourHeight: DragController.savedHourHeight) {
        didSet { UserDefaults.standard.set(grid.hourHeight, forKey: "hourHeight") }
    }
    nonisolated static var savedHourHeight: Double {
        let h = UserDefaults.standard.double(forKey: "hourHeight")
        return h == 0 ? 56 : min(max(h, DayGrid.hourHeights.lowerBound), DayGrid.hourHeights.upperBound)
    }
    let topPad: CGFloat = 12   // space above 00:00 inside the timeline's content
    let gutter: CGFloat = 48   // hour labels left of the day columns

    // Geometry, kept up to date by the views.
    var listFrame = CGRect.zero
    /// Frames of the backlog rows on screen (headers too, and the archive's), for the drop position in the list.
    @ObservationIgnored var rowFrames: [String: CGRect] = [:]
    /// Frames of the rows' title texts: a click on one edits it.
    @ObservationIgnored var titleFrames: [String: CGRect] = [:]
    var timelineFrame = CGRect.zero
    var allDayFrame = CGRect.zero
    var offsetY: CGFloat = 0
    var maxOffsetY: CGFloat = 0
    /// A sideways swipe on the timeline in progress: how far the days have followed the finger.
    var swipeDX: CGFloat = 0
    /// Swipes that changed the day, and where the new days slide in from (see `DaySlide`).
    private(set) var slides = 0
    private(set) var slideFrom: CGFloat = 0
    func slideIn(from x: CGFloat) { swipeDX = 0; slideFrom = x; slides += 1 }
    private var timer: Timer?

    /// Content y in the timeline (0 = midnight) under a point in `board`.
    func contentY(_ p: CGPoint) -> CGFloat { p.y - timelineFrame.minY + offsetY - topPad }
    /// Width of one day column, for a timeline (or all-day row) `width` wide.
    func columnWidth(_ width: CGFloat, days: Int) -> CGFloat { (width - gutter - 6) / CGFloat(days) }
    /// The day column under screen x.
    func column(_ x: CGFloat, days: Int) -> Int {
        DayGrid.column(x: x - timelineFrame.minX - gutter, width: timelineFrame.width - gutter - 6, days: days)
    }

    /// Zoom to `hourHeight` × `scale`, keeping the minute `minute` at `viewY` points below the timeline's top.
    func zoom(from base: DayGrid, by scale: Double, minute: Double, viewY: CGFloat) {
        guard drag == nil else { return }
        grid = base.zoomed(scale)
        position.scrollTo(y: max(topPad + CGFloat(minute * grid.hourHeight / 60) - viewY, 0))
    }
    /// ⌘+ ⌘−: zoom around the middle of what is shown.
    func zoom(by scale: Double) {
        let mid = timelineFrame.height / 2
        zoom(from: grid, by: scale, minute: grid.minutes(y: offsetY + mid - topPad), viewY: mid)
    }

    func begin(_ id: String, _ kind: Kind, at p: CGPoint, board: Board) {
        timer?.invalidate()
        var grab = grid.hourHeight / 8   // a lifted task: the finger sits just inside its first quarter hour
        if kind == .move, let s = board.start(of: id) { grab = contentY(p) - grid.y(minutes: s) }
        if kind == .mark { grab = contentY(p) }   // the end that stays, in the content: the grid may scroll under the finger
        let section = board.task(id)?.isSection == true
        let picked = ListGroups.order(board.store.tasks).map(\.id).filter(board.selection.contains)
        drag = Drag(id: id, kind: kind, point: p, grab: grab, landing: nil,
                    ids: section ? ListGroups.block(id, in: board.store.tasks)
                        : kind == .lift && picked.contains(id) ? picked : [id],
                    archived: board.task(id)?.doneAt != nil && listFrame.contains(p))
        board.store.hold = true   // no server rows merged under a finger
        board.selected = kind == .resize || kind == .resizeTop ? id : nil
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        update(p, board: board)
        let t = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick(board: board) }
        }
        RunLoop.main.add(t, forMode: .common)   // .common: a default-mode timer stalls while UIKit tracks a touch
        timer = t
    }

    func update(_ p: CGPoint, board: Board, keys: UIKeyModifierFlags? = nil) {
        if drag?.kind == .mark { return mark(p, board: board) }
        guard var d = drag, let t = board.task(d.id) else { return }
        if let keys { d.option = keys.contains(.alternate) }
        let f = timelineFrame, edge: CGFloat = 48
        if f.contains(p), !f.contains(d.point) {
            if d.point.y >= f.maxY { d.noDown = true }
            if d.point.y <= f.minY { d.noUp = true }
        }
        if p.y < f.maxY - edge { d.noDown = false }
        if p.y > f.minY + edge { d.noUp = false }
        d.point = p
        if d.kind == .resize, let s = board.start(of: d.id) {
            d.landing = .length(grid.length(start: s, bottom: contentY(p)))
        } else if d.kind == .resizeTop, let s = board.start(of: d.id) {
            let end = s + t.minutes, n = grid.start(end: end, top: contentY(p))
            d.landing = .top(start: n, minutes: end - n)
        } else if allDayFrame.contains(p) {
            d.landing = t.isSection || t.doneAt != nil ? nil : .allDay(column(p.x, days: board.days))
        } else if timelineFrame.contains(p), d.option, !t.isSection, d.ids.count == 1, let g = board.gap(
            for: d.id, column: column(p.x, days: board.days), at: Int(grid.minutes(y: contentY(p)))) {
            d.landing = .fill(day: column(p.x, days: board.days), start: g.start, minutes: g.minutes)
        } else if timelineFrame.contains(p) {
            d.landing = t.isSection ? nil : .slot(day: column(p.x, days: board.days),
                                                  minutes: grid.start(top: contentY(p) - d.grab, minutes: t.minutes))
        } else if listFrame.contains(p) {
            // A row lifted from the archive and let go over it stays there; higher up it is open again.
            d.landing = d.archived && p.y >= archiveTop(board) ? nil : .list(after: after(p.y, moving: d.ids, board: board))
        } else {
            d.landing = nil
        }
        drag = d
    }

    /// The window from where the drag began to the finger, in the column it began in.
    private func mark(_ p: CGPoint, board: Board) {
        let w = grid.window(from: drag!.grab, to: contentY(p))
        let i = if case .fill(let i, _, _)? = drag!.landing { i } else { column(p.x, days: board.days) }
        drag!.point = p
        drag!.landing = .fill(day: i, start: w.start, minutes: w.minutes)
    }

    func end(cancelled: Bool, board: Board) {
        timer?.invalidate(); timer = nil
        guard let d = drag else { return }
        drag = nil
        defer { board.store.hold = false }
        guard !cancelled else { return }
        switch d.landing {
        case .slot(let i, let m): board.place(d.ids, at: m, on: board.shown[i])
        case .fill(let i, let s, let m) where d.kind == .mark: board.draft = Board.Draft(day: board.shown[i], start: s, minutes: m)
        case .fill(let i, let s, let m): board.fill(d.id, at: s, minutes: m, on: board.shown[i])
        case .allDay(let i): board.setDay(d.ids, board.shown[i])
        case .length(let m): board.setLength(d.id, m)
        case .top(let s, let m): if let i = board.spot(of: d.id)?.day { board.fill(d.id, at: s, minutes: m, on: board.shown[i], say: nil) }
        case .list(let after): board.drop(d.ids, after: after)
        case nil: break
        }
    }

    /// The backlog row a drop at screen height y goes after: the row before the first one on screen whose middle
    /// is below y (so a row scrolled off the top still counts), or the last one on screen.
    private func after(_ y: CGFloat, moving: [String], board: Board) -> String? {
        let order = ListGroups.order(board.store.tasks).map(\.id).filter { !moving.contains($0) }
        let shown = order.filter { rowFrames[$0] != nil }
        guard let below = shown.first(where: { rowFrames[$0]!.midY >= y }) else { return shown.last ?? order.last }
        let i = order.firstIndex(of: below)!
        return i > 0 ? order[i - 1] : nil
    }

    /// Screen height where the archive begins: its header, or the top of the list once that has scrolled away above it.
    private func archiveTop(_ board: Board) -> CGFloat {
        rowFrames["archive"]?.minY ?? (ListGroups.order(board.store.tasks).contains { rowFrames[$0.id] != nil } ? .infinity : listFrame.minY)
    }

    /// Autoscroll: within 48 pt of the timeline's top or bottom edge the timeline moves, faster nearer the edge.
    private func tick(board: Board) {
        guard let d = drag, timelineFrame.contains(d.point) else { return }   // not from the list under it (stack layout)
        let edge: CGFloat = 48, top = timelineFrame.minY + edge, bottom = timelineFrame.maxY - edge
        let v = d.point.y < top ? -(top - d.point.y) : d.point.y > bottom ? d.point.y - bottom : 0
        guard v != 0, !(v > 0 && d.noDown), !(v < 0 && d.noUp) else { return }
        // A window begun near an edge: scroll only once it is pulled that way.
        if d.kind == .mark, (contentY(d.point) - d.grab) * (v > 0 ? 1 : -1) < 8 { return }
        let y = min(max(offsetY + min(max(v, -edge), edge) / 4, 0), maxOffsetY)
        guard y != offsetY else { return }
        offsetY = y
        position.scrollTo(y: y)
        update(d.point, board: board)
    }
}

/// Hold, then drag: a UIKit long-press recognizer, as UIKit lists do it. A quick swipe fails it (it moved before the
/// hold ended), so the scroll view scrolls; once it has begun, the scroll view cannot. A pointer (mouse, trackpad)
/// needs no hold: the drag starts once it moves 4 pt, and a release before that is a click.
struct HoldDrag: UIGestureRecognizerRepresentable {
    var delay: Double                     // seconds a finger must hold still; 0 = at once
    var began: (CGPoint) -> Void
    var moved: (CGPoint, UIKeyModifierFlags) -> Void   // the keys held (Option: fill the free stretch)
    var ended: (Bool) -> Void             // true = cancelled
    var clicked: (CGPoint, UIKeyModifierFlags) -> Void = { _, _ in }   // a pointer's click, with the keys held

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var delay = 0.35, pointer = false, started = false, origin = CGPoint.zero
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            pointer = touch.type == .indirectPointer || ProcessInfo.processInfo.isMacCatalystApp
            (g as? UILongPressGestureRecognizer)?.minimumPressDuration = pointer ? 0 : delay
            return true
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        let c = Coordinator(); c.delay = delay; return c
    }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let r = UILongPressGestureRecognizer()
        r.delegate = context.coordinator
        r.allowableMovement = 10
        return r
    }

    func updateUIGestureRecognizer(_ r: UILongPressGestureRecognizer, context: Context) {
        context.coordinator.delay = delay
    }

    func handleUIGestureRecognizerAction(_ r: UILongPressGestureRecognizer, context: Context) {
        let c = context.coordinator, p = context.converter.location(in: .named("board"))
        switch r.state {
        case .began:
            c.origin = p; c.started = !c.pointer
            if c.started { began(p) }
        case .changed:
            if !c.started, hypot(p.x - c.origin.x, p.y - c.origin.y) > 4 { c.started = true; began(c.origin) }
            if c.started { moved(p, r.modifierFlags) }
        case .ended:
            if c.started { ended(false) } else { clicked(p, r.modifierFlags) }
        case .cancelled, .failed:
            if c.started { ended(true) }
        default: break
        }
    }
}

/// A sideways finger swipe on a row (never a pointer: there a sideways drag lifts the row onto the timeline).
/// It begins only when the finger moves more sideways than up or down, so vertical scrolling is untouched.
struct SideSwipe: UIGestureRecognizerRepresentable {
    var changed: (CGFloat) -> Void        // sideways distance so far
    var ended: (CGFloat) -> Void          // final distance (0 when cancelled)

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard !ProcessInfo.processInfo.isMacCatalystApp, let p = g as? UIPanGestureRecognizer else { return false }
            let v = p.velocity(in: p.view)
            return abs(v.x) > abs(v.y) * 1.5
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let r = UIPanGestureRecognizer()
        r.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        r.delegate = context.coordinator
        return r
    }

    func handleUIGestureRecognizerAction(_ r: UIPanGestureRecognizer, context: Context) {
        let dx = r.translation(in: r.view).x
        switch r.state {
        case .began, .changed: changed(dx)
        case .ended: ended(dx)
        case .cancelled, .failed: ended(0)
        default: break
        }
    }
}

/// A sideways swipe over the timeline: a finger, or two fingers on a trackpad (Mac, iPad). Never the mouse: there a
/// drag moves blocks. It begins only when the motion is clearly more sideways than up or down, so scrolling the
/// hours is untouched, and a hold-drag of a block has already begun (and so wins) before it could.
struct DaySwipe: UIGestureRecognizerRepresentable {
    var changed: (CGFloat) -> Void                  // sideways distance so far
    var ended: (CGFloat, CGFloat) -> Void           // final distance and speed (0, 0 when cancelled)

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let p = g as? UIPanGestureRecognizer else { return false }
            let v = p.velocity(in: p.view)
            return abs(v.x) > abs(v.y) * 1.5
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let r = UIPanGestureRecognizer()
        r.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        r.allowedScrollTypesMask = .continuous
        r.delegate = context.coordinator
        return r
    }

    func handleUIGestureRecognizerAction(_ r: UIPanGestureRecognizer, context: Context) {
        let dx = r.translation(in: nil).x   // window space: the days move under the finger, the view does not
        switch r.state {
        case .began, .changed: changed(dx)
        case .ended: ended(dx, r.velocity(in: nil).x)
        case .cancelled, .failed: ended(0, 0)
        default: break
        }
    }
}
