import Foundation

/// Port of `src/parse.js` (same rules, same tests): "write intro tmrw 9 30m #paper @research" -> title, start,
/// minutes, tags, category, plus the spans it understood. 24-hour clock; a bare number is an hour only right after a
/// day word; only the first day word counts; "9-12" is a start and a length.
public enum CueParser {
    public struct Span: Equatable, Sendable {
        public let start: Int, end: Int, kind: String   // character offsets; kind: tag, cat, dur, when
    }

    public struct Result: Equatable, Sendable {
        public var title = ""
        public var tags: [String] = []
        public var category: String?
        public var minutes: Int?
        public var day: String?
        public var time: (h: Int, m: Int)?
        public var start: Date?   // a timed block
        public var date: Date?    // a day with no time (local midnight)
        public var spans: [Span] = []

        public static func == (a: Result, b: Result) -> Bool {
            a.title == b.title && a.tags == b.tags && a.category == b.category && a.minutes == b.minutes
                && a.day == b.day && a.time?.h == b.time?.h && a.time?.m == b.time?.m && a.start == b.start
                && a.date == b.date && a.spans == b.spans
        }
    }

    /// The cheatsheet's lines (? in the app). `CueParserTests.cheatsheet` holds each one to what the parser does.
    public static let examples: [(cue: String, meaning: String)] = [
        ("tmrw", "Tomorrow, no time. Also: today"),
        ("fri", "Friday, no time. Any day, short or full"),
        ("tue 18", "Tuesday at 18:00 (24-hour clock)"),
        ("14:30", "Today at 14:30"),
        ("fri 9-12", "Friday, 9:00 to 12:00"),
        ("45m", "45 minutes long. Also: 1.5h"),
        ("#paper", "Tag"),
        ("@research", "Under the section Research"),
    ]

    nonisolated(unsafe) private static let dayWord = /^(?i)(today|tod|tmrw|tmr|tomorrow|sun(day)?|mon(day)?|tue(s|sday)?|wed(nesday)?|thu(r|rs|rsday)?|fri(day)?|sat(urday)?)$/
    nonisolated(unsafe) private static let tag = /^#([\p{L}\p{N}_-]+)$/
    nonisolated(unsafe) private static let cat = /^@([\p{L}\p{N}_-]+)$/
    nonisolated(unsafe) private static let dur = /^(?i)(\d+(?:\.\d+)?)(m|min|mins|h|hr|hrs)$/
    nonisolated(unsafe) private static let hour = /^(\d{1,2})(?::(\d{2}))?$/
    private static let week = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

    /// "9", "9:30", "9-12", "9:30–12": the start (minutes after midnight), and the length of a range. nil: not a time.
    private static func times(_ s: String) -> (start: Int, length: Int?)? {
        let ends = s.split(omittingEmptySubsequences: false) { $0 == "-" || $0 == "–" }.map { p -> Int? in
            guard let hm = p.wholeMatch(of: hour), let h = Int(hm.1) else { return nil }
            let m = hm.2.flatMap { Int($0) } ?? 0
            return m < 60 && h * 60 + m <= 1440 ? h * 60 + m : nil
        }
        guard ends.count <= 2, let first = ends.first, let a = first, a < 1440 else { return nil }
        guard ends.count == 2 else { return (a, nil) }
        guard let b = ends[1], b - a >= 5 else { return nil }   // the server takes 5 minutes or more
        return (a, b - a)
    }

    public static func parse(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> Result {
        // Tokens with character offsets.
        var toks: [(s: String, start: Int, end: Int)] = []
        var i = 0, cur = "", curStart = 0
        for ch in text {
            if ch.isWhitespace { if !cur.isEmpty { toks.append((cur, curStart, i)); cur = "" } }
            else { if cur.isEmpty { curStart = i }; cur.append(ch) }
            i += 1
        }
        if !cur.isEmpty { toks.append((cur, curStart, i)) }

        var out = Result(), keep: [String] = []
        func mark(_ k: Int, _ kind: String) { out.spans.append(Span(start: toks[k].start, end: toks[k].end, kind: kind)) }
        func at(_ t: (start: Int, length: Int?), _ k: Int) {
            out.time = (t.start / 60, t.start % 60); out.minutes = t.length ?? out.minutes; mark(k, "when")
        }
        var k = 0
        while k < toks.count {
            defer { k += 1 }
            let s = toks[k].s
            if let m = s.wholeMatch(of: tag) { out.tags.append(String(m.1)); mark(k, "tag") }
            else if let m = s.wholeMatch(of: cat) { out.category = String(m.1); mark(k, "cat") }
            else if let m = s.wholeMatch(of: dur), let n = Double(m.1) {
                out.minutes = Int((n * (m.2.lowercased().hasPrefix("h") ? 60 : 1)).rounded()); mark(k, "dur")
            } else if s.wholeMatch(of: dayWord) != nil, out.day == nil {
                out.day = s.lowercased(); mark(k, "when")
                if k + 1 < toks.count, let t = times(toks[k + 1].s) { at(t, k + 1); k += 1 }
            } else if s.prefix(3).contains(":"), out.time == nil, let t = times(s) {
                at(t, k)
            } else { keep.append(s) }
        }
        out.title = keep.joined(separator: " ")

        // Resolve to a local date.
        guard out.day != nil || out.time != nil else { return out }
        var d = calendar.startOfDay(for: now)
        if let day = out.day {
            if ["tmrw", "tmr", "tomorrow"].contains(day) { d = calendar.date(byAdding: .day, value: 1, to: d)! }
            else if let w = week.firstIndex(of: String(day.prefix(3))) {
                var add = (w - (calendar.component(.weekday, from: d) - 1) + 7) % 7
                let nowMin = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
                if add == 0, let t = out.time, t.h * 60 + t.m <= nowMin { add = 7 }  // "wed 9" on Wednesday at 10:00: next week
                d = calendar.date(byAdding: .day, value: add, to: d)!
            }
        }
        if let t = out.time { out.start = calendar.date(bySettingHour: t.h, minute: t.m, second: 0, of: d) } else { out.date = d }
        return out
    }
}
