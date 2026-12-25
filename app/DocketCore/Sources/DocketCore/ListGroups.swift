import Foundation

/// What goes where in the list: backlog in sections, the archive, and the roll-back of unfinished tasks.
public enum ListGroups {
    public struct Section: Equatable, Sendable {
        public var header: TaskItem?   // nil: the tasks above the first section
        public var items: [TaskItem]
    }

    static func live(_ tasks: some Collection<TaskItem>) -> [TaskItem] { tasks.filter { !$0.deleted } }

    /// Open tasks with no start and every section header, by `pos`; a task belongs to the header above it.
    /// The first section has no header (it may be empty).
    public static func backlog(_ tasks: some Collection<TaskItem>) -> [Section] {
        let rows = live(tasks).filter { $0.isSection || ($0.start == nil && $0.doneAt == nil) }
            .sorted { ($0.pos, $0.id) < ($1.pos, $1.id) }
        var out = [Section(header: nil, items: [])]
        for r in rows {
            if r.isSection { out.append(Section(header: r, items: [])) } else { out[out.count - 1].items.append(r) }
        }
        return out
    }

    /// The section `@name` in the add box means: the first with that title, whatever the case, spaces and signs
    /// ("@home-office" is "Home Office": a cue is one word).
    public static func header(named name: String, in tasks: some Collection<TaskItem>) -> TaskItem? {
        func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let want = key(name)
        return want.isEmpty ? nil : backlog(tasks).lazy.compactMap(\.header).first { key($0.title) == want }
    }

    /// Every done task, timed ones too, newest first.
    public static func archive(_ tasks: some Collection<TaskItem>) -> [TaskItem] {
        live(tasks).filter { !$0.isSection && $0.doneAt != nil }.sorted { ($0.doneAt!, $0.id) > ($1.doneAt!, $1.id) }
    }

    /// The backlog as one list: section headers and their tasks, in order (what a drop position counts in).
    public static func order(_ tasks: some Collection<TaskItem>) -> [TaskItem] {
        backlog(tasks).flatMap { ($0.header.map { [$0] } ?? []) + $0.items }
    }

    /// A section header and the tasks under it.
    public static func block(_ header: String, in tasks: some Collection<TaskItem>) -> [String] {
        guard let s = backlog(tasks).first(where: { $0.header?.id == header }) else { return [header] }
        return [header] + s.items.map(\.id)
    }

    /// New `pos` for `ids` (in that order) dropped right after the backlog row `after` (nil: the top). They need not
    /// be in the backlog now (a block dropped on the list). When the gap has no room left (midpoints run out after
    /// ~11 drops near the web page's `pos ≈ -1.8e12`), every backlog row is renumbered 1…n. A drop after one of the
    /// moved rows changes nothing.
    public static func move(_ ids: [String], after: String?, in tasks: some Collection<TaskItem>) -> [String: Patch] {
        if let after, ids.contains(after) { return [:] }
        let rows = order(tasks).filter { !ids.contains($0.id) }
        let i = after.flatMap { a in rows.firstIndex { $0.id == a }.map { $0 + 1 } } ?? (after == nil ? 0 : rows.count)
        let a = i > 0 ? rows[i - 1].pos : nil, b = i < rows.count ? rows[i].pos : nil
        let k = Double(ids.count)
        let new: [Double] = ids.indices.map { j in
            let j = Double(j)
            switch (a, b) {
            case let (a?, b?): return a + (b - a) * (j + 1) / (k + 1)
            case let (a?, nil): return a + 1 + j
            case let (nil, b?): return b - k + j
            case (nil, nil): return j
            }
        }
        let fits = zip([a ?? -.infinity] + new, new + [b ?? .infinity]).allSatisfy { $0 < $1 }
        if fits { return Dictionary(uniqueKeysWithValues: zip(ids, new.map { ["pos": .number($0)] as Patch })) }
        let all = rows[..<i].map(\.id) + ids + rows[i...].map(\.id)
        let now = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0.pos) })
        var out: [String: Patch] = [:]
        for (n, id) in all.enumerated() where now[id] != Double(n + 1) || ids.contains(id) { out[id] = ["pos": .number(Double(n + 1))] }
        return out
    }

    /// The rows from `a` to `b`, both included, in the order shown (Shift+click). Only `b` when `a` is not shown.
    public static func range(from a: String?, to b: String, in rows: [String]) -> [String] {
        guard let a, let i = rows.firstIndex(of: a), let j = rows.firstIndex(of: b) else { return [b] }
        return Array(rows[min(i, j)...max(i, j)])
    }

    /// A `pos` between two neighbours (nil = no neighbour on that side).
    public static func pos(between a: Double?, and b: Double?) -> Double {
        switch (a, b) {
        case let (a?, b?): (a + b) / 2
        case let (a?, nil): a + 1
        case let (nil, b?): b - 1
        case (nil, nil): 0
        }
    }

    /// `pos` for the top of the backlog: above every open backlog row and section.
    public static func topPos(_ tasks: some Collection<TaskItem>) -> Double {
        (backlog(tasks).flatMap { ($0.header.map { [$0] } ?? []) + $0.items }.map(\.pos).min() ?? 1) - 1
    }

    /// Is the task over: a block that ended before `now`, or a day before `now`'s day.
    public static func ended(_ t: TaskItem, before day: Date, calendar: Calendar = .current) -> Bool {
        guard let s = t.start else { return false }
        let midnight = calendar.startOfDay(for: day)
        if let d = t.startDate { return d.addingTimeInterval(Double(t.minutes) * 60) <= midnight }
        return s < TaskItem.dayString(midnight, calendar: calendar)
    }

    /// Every open task whose block or day ended before today goes back to the top of the backlog.
    /// Idempotent. Run it only on rows the server has just sent (never on a cached copy: a stale device would
    /// undo a reschedule made elsewhere).
    public static func rollBack(_ tasks: some Collection<TaskItem>, now: Date, calendar: Calendar = .current) -> [String: Patch] {
        let old = live(tasks).filter { !$0.isSection && $0.doneAt == nil && ended($0, before: now, calendar: calendar) }
            .sorted { ($0.start!, $0.id) < ($1.start!, $1.id) }
        var top = topPos(tasks)
        var out: [String: Patch] = [:]
        for t in old.reversed() { out[t.id] = ["start": .null, "pos": .number(top)]; top -= 1 }  // oldest ends on top
        return out
    }

    /// A timed block today that ended unfinished (drawn red until tomorrow).
    public static func missed(_ t: TaskItem, now: Date) -> Bool {
        guard t.doneAt == nil, let d = t.startDate else { return false }
        return d.addingTimeInterval(Double(t.minutes) * 60) < now
    }

    /// The free stretch around minute `m` (Option+drag fills it): from the nearest end of a busy range at or before
    /// `m` to the nearest start after it; the workday's start and end are edges too. Snapped inward to
    /// 15-minute lines. nil: `m` is inside a busy range, or the stretch is under 15 minutes.
    public static func gap(at m: Int, busy: [(Int, Int)], dayStart: Int, dayEnd: Int) -> (start: Int, minutes: Int)? {
        if busy.contains(where: { $0.0 <= m && m < $0.1 }) { return nil }
        let walls = [0, dayStart, dayEnd, DayGrid.dayMinutes]   // the workday's edges bound a stretch too
        let lo = (busy.map(\.1) + walls).filter { $0 <= m }.max()!
        let hi = (busy.map(\.0) + walls).filter { $0 > m }.min() ?? DayGrid.dayMinutes
        let s = (lo + 14) / 15 * 15, e = hi / 15 * 15
        return e - s >= 15 ? (s, e - s) : nil
    }

    /// First start on a 15-minute line at or after `from` where `length` minutes fit before `end` without touching
    /// a block (start, minutes). nil: no room.
    public static func nextFree(_ blocks: [(start: Int, minutes: Int)], from: Int, length: Int, end: Int = DayGrid.dayMinutes) -> Int? {
        var s = (from + 14) / 15 * 15
        while s + length <= end {
            guard let hit = blocks.first(where: { $0.start < s + length && s < $0.start + $0.minutes }) else { return s }
            s = (hit.start + hit.minutes + 14) / 15 * 15
        }
        return nil
    }

    /// Today from `now` (or `dayStart`, if later) to `dayEnd` (minutes after midnight): minutes of open blocks still
    /// ahead, and minutes left.
    public static func capacity(_ tasks: some Collection<TaskItem>, now: Date, dayStart: Int = 0, dayEnd: Int = 22 * 60,
                                busy: [(Int, Int)] = [], calendar: Calendar = .current) -> (planned: Int, left: Int) {
        let n = max(DayGrid.minutes(of: now, in: now, calendar: calendar) ?? 0, dayStart)
        let planned = live(tasks).filter { $0.doneAt == nil && !$0.isSection }.reduce(0) { sum, t in
            guard let d = t.startDate, let s = DayGrid.minutes(of: d, in: now, calendar: calendar) else { return sum }
            return sum + max(0, min(s + t.minutes, dayEnd) - max(s, n))
        }
        return (planned, max(0, dayEnd - n - Background.busy(busy, from: n, to: dayEnd)))
    }
}
