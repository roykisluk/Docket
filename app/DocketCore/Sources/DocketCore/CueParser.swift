import Foundation

/// Port of `src/parse.js` (same rules, same tests): "write intro tmrw 9 30m #paper @research" -> title, start,
/// minutes, tags, category, plus the spans it understood. 24-hour clock, but "tonight 9" is 21:00; a bare number is an
/// hour only right beside a day or after "at" (after "from": a range, or the last word); "9-12" is a start and a length; a
/// time with no day is the next one; only the first day and the first time count.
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
        ("25 dec", "That date. Also: next fri, in 3 days"),
        ("tue 18", "Tuesday at 18:00 (24-hour clock)"),
        ("14:30", "The next 14:30. Also: 5pm, noon"),
        ("tonight", "Today at 20:00. Also: fri evening"),
        ("fri 9-12", "Friday, 9:00 to 12:00"),
        ("45m", "45 minutes long. Also: for 2 hours"),
        ("#paper", "Tag"),
        ("@research", "Under the section Research"),
    ]

    // The patterns of parse.js, letter for letter.
    private static let WD = "(sun(?:day)?|mon(?:day)?|tue(?:s|sday)?|wed(?:nesday)?|thu(?:r|rs|rsday)?|fri(?:day)?|sat(?:urday)?)"
    private static let MON = "(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t|tember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)"
    private static let NTH = "([0-9]{1,2})(?:st|nd|rd|th)?"
    private static let PART = "(morning|afternoon|evening)"
    private static let CLOCK = "(?:([0-9]{1,2})(?::([0-9]{2}))?(?: ?([ap])m)?|noon)"
    private static let NUM = "([0-9]+(?:\\.[0-9]+)?)", FEW = "([0-9]{1,3}(?:\\.[0-9]+)?)", UNIT = "mins?|minutes?|hrs?|hours?"
    /// Whole words, matched against the next few, in small letters.
    private static func re(_ s: String) -> NSRegularExpression { try! NSRegularExpression(pattern: "^(?:" + s + ")(?= |$)") }
    private static let DATE = re("(?:\(WD) )?(?:\(NTH) \(MON)|\(MON) \(NTH))")
    private static let IN = re("in (?:\(FEW)(?:([mh])| ?(\(UNIT)|days?|weeks?))|an? (\(UNIT)|day|week))")
    private static let DAY = re("this \(PART)|\(WD) next week|next week (?:on )?\(WD)|(?:(next|this) )?\(WD)|today|tod|tonight|tmrw|tmr|tomorrow|next week")
    private static let BESIDE = re(PART), LATER = re("in the \(PART)")
    private static let LENGTH = re("for an hour|([0-9]{1,2})h([0-5]?[0-9])m?|\(NUM)(?:([mh])| ?(\(UNIT)))")
    private static let TIME = re("(at |from )?\(CLOCK)"), RANGE = re("(at |from )?\(CLOCK)(?:[-–]| to | until )\(CLOCK)")
    nonisolated(unsafe) private static let tag = /^#([\p{L}\p{N}_-]+)$/
    nonisolated(unsafe) private static let cat = /^@([\p{L}\p{N}_-]+)$/
    private static let week = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    private static let hours = ["morning": 9, "afternoon": 15, "evening": 18]

    /// The match and its groups (nil: not there), as JavaScript's `match`.
    private static func match(_ s: String, _ re: NSRegularExpression) -> [String?]? {
        guard let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } }
    }
    private static func words(_ m: [String?]) -> Int { m[0]!.split(separator: " ").count }

    /// Minutes after midnight; no hour is noon; nil when there is no such time.
    private static func clock(_ h: String?, _ m: String?, _ ap: String?) -> Int? {
        guard let h = h.flatMap({ Int($0) }) else { return 720 }
        let m = m.flatMap { Int($0) } ?? 0
        if m > 59 || (ap != nil && !(1...12).contains(h)) { return nil }
        let n = (ap == nil ? h : h % 12 + (ap == "p" ? 12 : 0)) * 60 + m
        return n <= 1440 ? n : nil
    }

    /// `clear`: a time wherever it stands. `half`: am or pm is not said.
    private typealias Time = (at: Int, length: Int?, words: Int, half: Bool, clear: Bool)

    /// "9", "at 9:30", "9-12", "9 to 11am". nil: not a time.
    private static func time(_ s: String) -> Time? {
        func result(_ m: [String?], _ at: Int, _ length: Int?) -> Time {
            (at, length, words(m), !m[0]!.contains(/[ap]m|noon/),
             m[1] == "at " || (m[1] != nil && length != nil) || m[0]!.contains(/:|[ap]m|noon/))   // not "collect from 3 people"
        }
        if let m = match(s, RANGE), var b = clock(m[5], m[6], m[7]) {
            if b == 0, m[7] != nil { b = 1440 }                                                // "10pm-12am" ends at midnight
            var a = clock(m[2], m[3], m[4] ?? m[7])                                            // "9-11am": the am is for both
            if a == nil || a! >= b { a = clock(m[2], m[3], m[4]) }                             // "11-1pm"
            if let a, b - a >= 5 { return result(m, a, b - a) }                                // the server takes 5 minutes or more
        }
        guard let m = match(s, TIME), let a = clock(m[2], m[3], m[4]), a < 1440 else { return nil }
        return result(m, a, nil)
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

        var out = Result()
        let low = toks.map { $0.s.lowercased() }
        var kind = toks.map { _ in "" }
        // The next words from i on, up to `to` or one that is already understood.
        func rest(_ i: Int, _ to: Int? = nil) -> String {
            var j = i
            while j < to ?? toks.count, j < i + 7, kind[j].isEmpty { j += 1 }
            return low[i..<j].joined(separator: " ")
        }
        // Marks n words from i on as understood, and the small word before them.
        func take(_ i: Int, _ n: Int, _ k: String) {
            if i > 0, kind[i - 1].isEmpty, (k == "dur" ? ["for"] : ["at", "on", "for", "from"]).contains(low[i - 1]) { kind[i - 1] = k }
            for j in i..<(i + n) { kind[j] = k }
        }

        for (i, t) in toks.enumerated() {
            if let m = t.s.wholeMatch(of: tag) { out.tags.append(String(m.1)); kind[i] = "tag" }
            else if let m = t.s.wholeMatch(of: cat) { out.category = String(m.1); kind[i] = "cat" }
        }

        // Dates are Gregorian ("25 dec") whatever calendar the device shows.
        var g = Calendar(identifier: .gregorian); g.timeZone = calendar.timeZone
        func date(_ d: [Int], _ h: Int = 0, _ m: Int = 0) -> Date { g.date(from: DateComponents(year: d[0], month: d[1], day: d[2], hour: h, minute: m))! }
        let c = g.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: now)

        // The day: the first one. `d` is its date, [year, month, day], where a day past the month's end runs on.
        var d = [c.year!, c.month!, c.day!]
        let today = date(d)
        var from = -1, to = -1, hour: Int?, weekday = false, before = true, after: Int?
        for i in toks.indices where out.day == nil {
            let s = rest(i)
            var found: [String?]?
            if let m = match(s, DATE) {
                let month = months.firstIndex(of: String((m[3] ?? m[4])!.prefix(3)))! + 1, day = Int((m[2] ?? m[5])!)!
                // The next year that has it: 29 Feb can be years away, 31 Feb never comes.
                if let year = (d[0]..<d[0] + 9).first(where: { let x = date([$0, month, day]); return day > 0 && g.component(.month, from: x) == month && x >= today }) {
                    d = [year, month, day]; found = m
                }
            }
            if found == nil, let m = match(s, IN) {
                let n = Double(m[1] ?? "1")!, unit = (m[2] ?? m[3] ?? m[4])!.first!
                before = false                                                                 // "read chapter 3 in 2 days"
                if unit == "d" || unit == "w" { d[2] += Int((n * (unit == "w" ? 7 : 1)).rounded()) }
                else { after = Int((n * (unit == "h" ? 60 : 1)).rounded()) }                   // minutes from now
                found = m
            }
            if found == nil, let m = match(s, DAY) {
                if let part = m[1] { hour = hours[part] }
                else if let name = m[2] ?? m[3] ?? m[5] {
                    let w = week.firstIndex(of: String(name.prefix(3)))! - (c.weekday! - 1), next = m[0]!.contains("next")
                    d[2] += next ? w + 7 : (w + 7) % 7
                    weekday = w == 0 && !next
                    before = m[3] == nil
                } else if m[0] == "next week" { d[2] += 7; before = false }
                else if m[0] == "tonight" { hour = 20 }
                else if m[0]!.hasPrefix("tm") || m[0] == "tomorrow" { d[2] += 1 }
                found = m
            }
            if let m = found { out.day = m[0]; from = i; to = i + words(m); take(i, to - i, "when") }
        }

        // Lengths: the last one counts, "2 hours 30 minutes" is one. What the server would refuse is not a length.
        var lengthAt = -1, hoursEnd = -1
        for i in toks.indices {
            guard let m = match(rest(i), LENGTH) else { continue }
            let isHours = (m[4] ?? m[5] ?? "h").first == "h"
            let n = Double(i == hoursEnd && !isHours ? out.minutes! : 0)
                + (m[1] != nil ? Double(m[1]!)! * 60 + Double(m[2]!)! : m[3] != nil ? (Double(m[3]!)! * (isHours ? 60 : 1)).rounded() : 60)
            guard n >= 5, n <= 1440 else { continue }
            out.minutes = Int(n); lengthAt = i; take(i, words(m), "dur")
            hoursEnd = isHours && m[1] == nil ? i + words(m) : -1
        }

        // The time: the first one that is clear or right after the day, else the number right before the day. "at", "on" or
        // "from" may stand between the two.
        if after == nil {
            var part: [String?]?, later = -1
            for i in toks.indices where part == nil { if let m = match(rest(i), LATER) { part = m; take(i, 3, "when"); later = i } }
            if part != nil { /* found */ }
            else if out.day != nil, let m = match(rest(to), BESIDE) { part = m; take(to, 1, "when"); to += 1 }
            else if from > 0, let m = match(rest(from - 1, from), BESIDE) { part = m; from -= 1; take(from, 1, "when") }
            if let part { hour = hours[part[1]!] }
            func between(_ i: Int) -> Bool { low.indices.contains(i) && ["at", "on", "from"].contains(low[i]) }
            if between(from - 1) { from -= 1 }
            var best: Time?, bestAt = -1
            for i in toks.indices {
                guard let t = time(rest(i)) else { continue }
                let last = low[i] == "from" && !kind[(i + t.words)...].contains("")
                if t.clear || last || i == to || (i == to + 1 && between(to)) || i + t.words == later { best = t; bestAt = i; break }
                if before, best == nil, i + t.words == from { best = t; bestAt = i }
            }
            // "tonight 9", "3 in the afternoon"
            if let b = best, (hour ?? 0) >= 15, b.half, (60..<720).contains(b.at), b.at + 720 + (b.length ?? 0) <= 1440 { best!.at += 720 }
            if let best {
                take(bestAt, best.words, "when")
                if let length = best.length, bestAt > lengthAt { out.minutes = length }
            }
            if let at = best?.at ?? hour.map({ $0 * 60 }) { out.time = (at / 60, at % 60) }
        }

        out.title = toks.indices.filter { kind[$0].isEmpty }.map { toks[$0].s }.joined(separator: " ")
        out.spans = toks.indices.filter { !kind[$0].isEmpty }.map { Span(start: toks[$0].start, end: toks[$0].end, kind: kind[$0]) }

        // Resolve to a local date.
        if let after {
            let start = Date(timeIntervalSince1970: ((now.timeIntervalSince1970 / 60).rounded(.down) + Double(after)) * 60)
            out.start = start; out.time = (g.component(.hour, from: start), g.component(.minute, from: start))
        } else if let t = out.time {
            let passed = t.h * 60 + t.m <= c.hour! * 60 + c.minute!
            if passed, out.day == nil { d[2] += 1 }                                            // the next time that hour comes
            if passed, weekday { d[2] += 7 }                                                   // "wed 9" on Wednesday at 10:00: next week
            out.start = date(d, t.h, t.m)
        } else if out.day != nil { out.date = date(d) }
        return out
    }
}
