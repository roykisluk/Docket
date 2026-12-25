import Foundation

/// What the widget shows: today's blocks that have not ended yet (the current one first), and the times at which
/// that answer changes (one widget timeline entry each).
public enum Upcoming {
    public struct Block: Equatable, Sendable {
        public let id: String, title: String, start: Date, end: Date
    }

    /// Today's open blocks that end after `now`, by start. Done, deleted, sections and date-only tasks are left out.
    public static func left(_ tasks: some Collection<TaskItem>, now: Date, calendar: Calendar = .current) -> [Block] {
        tasks.compactMap { t -> Block? in
            guard !t.deleted, !t.isSection, t.doneAt == nil, let s = t.startDate, calendar.isDate(s, inSameDayAs: now) else { return nil }
            let e = s.addingTimeInterval(Double(t.minutes) * 60)
            return e > now ? Block(id: t.id, title: t.title, start: s, end: e) : nil
        }
        .sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    /// `now`, then every later start and end of today's blocks: the widget redraws at each.
    public static func boundaries(_ tasks: some Collection<TaskItem>, now: Date, calendar: Calendar = .current) -> [Date] {
        let later = left(tasks, now: now, calendar: calendar).flatMap { [$0.start, $0.end] }.filter { $0 > now }
        return [now] + Set(later).sorted()
    }

    /// The tasks in a `GET /api/sync` answer.
    public static func tasks(fromSync data: Data) throws -> [TaskItem] {
        struct Page: Decodable { var tasks: [TaskItem] }
        return try JSONDecoder().decode(Page.self, from: data).tasks
    }
}
