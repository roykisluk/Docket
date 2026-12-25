import Foundation

/// A calendar event drawn behind the blocks (read from EventKit by the app; plain data here so it can be tested).
public struct CalEvent: Equatable, Sendable, Identifiable {
    public var id: String          // EventKit's identifier plus the start (a repeating event's copies share one)
    public var title: String
    public var start: Date
    public var end: Date
    public var allDay: Bool
    public var color: String       // "#RRGGBB"
    public var externalID: String?
    public var url: String?

    public init(id: String, title: String, start: Date, end: Date, allDay: Bool = false, color: String = "#888888",
                externalID: String? = nil, url: String? = nil) {
        (self.id, self.title, self.start, self.end, self.allDay, self.color, self.externalID, self.url) =
            (id, title, start, end, allDay, color, externalID, url)
    }
}

public enum Background {
    /// Events that are not Docket's own blocks: the server writes each block as an event with UID = task id and
    /// URL = docket://task/<id>, and the task itself is drawn already.
    public static func others(_ events: [CalEvent], taskIDs: Set<String>) -> [CalEvent] {
        events.filter { e in
            if let x = e.externalID, taskIDs.contains(x) { return false }
            if let u = e.url, u.hasPrefix("docket://task/") { return false }
            return true
        }
    }

    /// Timed events of `day` as minute ranges after its midnight, cut at the day's edges.
    public static func timed(_ events: [CalEvent], on day: Date, calendar: Calendar = .current) -> [(event: CalEvent, start: Int, end: Int)] {
        let d0 = calendar.startOfDay(for: day), d1 = calendar.date(byAdding: .day, value: 1, to: d0)!
        return events.compactMap { e in
            guard !e.allDay, e.start < d1, e.end > d0 else { return nil }
            let s = Int(max(e.start, d0).timeIntervalSince(d0) / 60), f = Int(min(e.end, d1).timeIntervalSince(d0) / 60)
            return f > s ? (e, s, f) : nil
        }
    }

    /// All-day events that cover `day`.
    public static func allDay(_ events: [CalEvent], on day: Date, calendar: Calendar = .current) -> [CalEvent] {
        let d0 = calendar.startOfDay(for: day)
        return events.filter { $0.allDay && $0.start <= d0 && $0.end > d0 }
    }

    /// Minutes in [from, to) covered by any range (overlaps counted once).
    public static func busy(_ ranges: [(Int, Int)], from: Int, to: Int) -> Int {
        var total = 0, reach = from
        for (s, e) in ranges.sorted(by: { $0.0 < $1.0 }) {
            let a = max(s, reach), b = min(e, to)
            if b > a { total += b - a; reach = b }
        }
        return total
    }
}
