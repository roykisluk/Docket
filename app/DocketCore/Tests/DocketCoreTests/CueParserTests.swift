import Foundation
import Testing
@testable import DocketCore

/// Every case of `src/parse.test.js`, same clock: Wed 16 Dec 2026, 10:00, Asia/Jerusalem.
struct CueParserTests {
    let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Jerusalem")!; return c }()
    var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 10))! }

    func p(_ s: String) -> CueParser.Result { CueParser.parse(s, now: now, calendar: cal) }
    /// "17/12 9:00", "18/12" or nil, as the JS test's `at`.
    func at(_ r: CueParser.Result) -> String? {
        if let s = r.start {
            let c = cal.dateComponents([.day, .month, .hour, .minute], from: s)
            return "\(c.day!)/\(c.month!) \(c.hour!):\(String(format: "%02d", c.minute!))"
        }
        if let d = r.date { let c = cal.dateComponents([.day, .month], from: d); return "\(c.day!)/\(c.month!)" }
        return nil
    }

    @Test func cueTable() {
        var r = p("write intro tmrw 9")
        #expect(r.title == "write intro"); #expect(at(r) == "17/12 9:00"); #expect(r.minutes == nil)
        r = p("call bank tue 18 45m")
        #expect(r.title == "call bank"); #expect(at(r) == "22/12 18:00"); #expect(r.minutes == 45)
        r = p("read chapter fri")
        #expect(r.title == "read chapter"); #expect(at(r) == "18/12"); #expect(r.start == nil)
        r = p("seminar prep today 14:30 1.5h")
        #expect(r.title == "seminar prep"); #expect(at(r) == "16/12 14:30"); #expect(r.minutes == 90)
        r = p("fix table 3 #paper @research")
        #expect(r.title == "fix table 3"); #expect(r.tags == ["paper"]); #expect(r.category == "research"); #expect(at(r) == nil)
    }

    /// "fri 9-12": start and length.
    @Test func hourRanges() {
        var r = p("write fri 9-12 #paper")
        #expect(r.title == "write"); #expect(at(r) == "18/12 9:00"); #expect(r.minutes == 180); #expect(r.tags == ["paper"])
        r = p("x tmrw 9:30–11")                          // en dash (iOS smart punctuation)
        #expect(r.title == "x"); #expect(at(r) == "17/12 9:30"); #expect(r.minutes == 90)
        r = p("x 14:30-16")                              // no day word: today, only when the start has minutes
        #expect(r.title == "x"); #expect(at(r) == "16/12 14:30"); #expect(r.minutes == 90)
        r = p("x tmrw 22-24")
        #expect(at(r) == "17/12 22:00"); #expect(r.minutes == 120)
    }

    /// Every line of the cheatsheet, word for word, does what it says. A line changed there must be changed here.
    @Test func cheatsheet() {
        // cue, meaning, then date and time, length, tag, category (Wed 16 Dec, 10:00)
        let lines: [(String, String, String?, Int?, [String], String?)] = [
            ("tmrw", "Tomorrow, no time. Also: today", "17/12", nil, [], nil),
            ("fri", "Friday, no time. Any day, short or full", "18/12", nil, [], nil),
            ("tue 18", "Tuesday at 18:00 (24-hour clock)", "22/12 18:00", nil, [], nil),
            ("14:30", "Today at 14:30", "16/12 14:30", nil, [], nil),
            ("fri 9-12", "Friday, 9:00 to 12:00", "18/12 9:00", 180, [], nil),
            ("45m", "45 minutes long. Also: 1.5h", nil, 45, [], nil),
            ("#paper", "Tag", nil, nil, ["paper"], nil),
            ("@research", "Under the section Research", nil, nil, [], "research"),
        ]
        #expect(CueParser.examples.map { [$0.cue, $0.meaning] } == lines.map { [$0.0, $0.1] })
        for (cue, _, when, minutes, tags, category) in lines {
            let r = p("x " + cue)
            #expect(r.title == "x"); #expect(at(r) == when); #expect(r.minutes == minutes)
            #expect(r.tags == tags); #expect(r.category == category)
        }
        // What the meanings mention in passing.
        #expect(at(p("x today")) == "16/12"); #expect(p("x 1.5h").minutes == 90)
        for (short, full, day) in [("sun", "sunday", 20), ("mon", "monday", 21), ("tue", "tuesday", 22), ("wed", "wednesday", 16),
                                   ("thu", "thursday", 17), ("fri", "friday", 18), ("sat", "saturday", 19)] {
            #expect(at(p("x " + short)) == "\(day)/12"); #expect(at(p("x " + full)) == "\(day)/12")
        }
    }

    @Test func edges() {
        #expect(at(p("x tmrw 6")) == "17/12 6:00")       // 24-hour clock
        #expect(at(p("x wed 9")) == "23/12 9:00")        // same weekday, time passed -> next week
        #expect(at(p("x wed 18")) == "16/12 18:00")
        #expect(p("x tmrw 25").title == "x 25")          // not an hour
        #expect(at(p("x 14:30")) == "16/12 14:30")       // a time with no day word is today
        #expect(p("x #מאמר").tags == ["מאמר"])
        #expect(p("x tmrw fri 9").title == "x fri 9")    // only the first day word counts
        for s in ["read pages 9-12", "x 2026-12-18", "x 9-"] { #expect(p(s).title == s); #expect(at(p(s)) == nil) }
        #expect(p("x fri 12-9").title == "x 12-9")       // ends before it starts: not a time
        #expect(p("x fri 9-25").title == "x 9-25")
        #expect(p("a #b c").spans == [.init(start: 2, end: 4, kind: "tag")])
    }
}
