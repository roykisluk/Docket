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
            ("25 dec", "That date. Also: next fri, in 3 days", "25/12", nil, [], nil),
            ("tue 18", "Tuesday at 18:00 (24-hour clock)", "22/12 18:00", nil, [], nil),
            ("14:30", "The next 14:30. Also: 5pm, noon", "16/12 14:30", nil, [], nil),
            ("tonight", "Today at 20:00. Also: fri evening", "16/12 20:00", nil, [], nil),
            ("fri 9-12", "Friday, 9:00 to 12:00", "18/12 9:00", 180, [], nil),
            ("45m", "45 minutes long. Also: for 2 hours", nil, 45, [], nil),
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

    /// Every line of the table below, which `src/parse.test.js` holds too (it checks that both are the same).
    @Test func table() throws {
        let f = DateFormatter(); f.calendar = cal; f.timeZone = cal.timeZone; f.locale = Locale(identifier: "en_US_POSIX")
        for line in cueTableText.split(separator: "\n") where !line.hasPrefix("#") {
            let c = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            f.dateFormat = "yyyy-MM-dd HH:mm"
            let r = CueParser.parse(c[1], now: try #require(f.date(from: c[0])), calendar: cal), text = Array(c[1])
            if r.start == nil { f.dateFormat = "yyyy-MM-dd" }
            let when = (r.start ?? r.date).map(f.string) ?? ""
            let understood = r.spans.map { String(text[$0.start..<$0.end]) }.joined(separator: " ")
            let got: [String] = [r.title, when, r.minutes.map { String($0) } ?? "", understood]
            #expect(got == Array(c[2...]), "\(line)")
        }
    }
}

/// clock | text | title | day and time | minutes | the words it understood
private let cueTableText = """

# 1 a time without a day: the next one
2026-12-16 10:00 | x 14:30 | x | 2026-12-16 14:30 | | 14:30
2026-12-16 15:00 | x 14:30 | x | 2026-12-17 14:30 | | 14:30
2026-12-16 14:30 | x 14:30 | x | 2026-12-17 14:30 | | 14:30
2026-12-16 15:00 | x 14:30-16 | x | 2026-12-17 14:30 | 90 | 14:30-16
2026-12-16 15:00 | x today 14:30 | x | 2026-12-16 14:30 | | today 14:30
2026-12-16 23:59 | x 0:15 | x | 2026-12-17 00:15 | | 0:15
2026-12-31 23:59 | x 23:58 | x | 2027-01-01 23:58 | | 23:58
# 2 the day after the time
2026-12-16 10:00 | x 9:00 fri | x | 2026-12-18 09:00 | | 9:00 fri
2026-12-16 10:00 | x 9 fri | x | 2026-12-18 09:00 | | 9 fri
2026-12-16 10:00 | x 9-12 fri | x | 2026-12-18 09:00 | 180 | 9-12 fri
2026-12-16 10:00 | call mom 17:00 about X tomorrow | call mom about X | 2026-12-17 17:00 | | 17:00 tomorrow
2026-12-16 10:00 | x 9 fri 10 | x 9 | 2026-12-18 10:00 | | fri 10
2026-12-16 10:00 | x 9 fri 25 | x 25 | 2026-12-18 09:00 | | 9 fri
2026-12-16 10:00 | x 9:00 fri 3 papers | x 3 papers | 2026-12-18 09:00 | | 9:00 fri
2026-12-16 10:00 | x wed 9 | x | 2026-12-23 09:00 | | wed 9
2026-12-16 10:00 | x 9 wed | x | 2026-12-23 09:00 | | 9 wed
2026-12-16 10:00 | x at 5 | x | 2026-12-17 05:00 | | at 5
2026-12-16 10:00 | section 3 fri | section | 2026-12-18 03:00 | | 3 fri
2026-12-16 10:00 | section 3 fri at 14:30 | section 3 | 2026-12-18 14:30 | | fri at 14:30
2026-12-16 10:00 | x 9 on fri | x | 2026-12-18 09:00 | | 9 on fri
2026-12-16 10:00 | x 9-12 on fri | x | 2026-12-18 09:00 | 180 | 9-12 on fri
2026-12-16 10:00 | x fri at 9 | x | 2026-12-18 09:00 | | fri at 9
2026-12-16 10:00 | chapter 9 for fri | chapter 9 | 2026-12-18 | | for fri
2026-12-16 10:00 | call 5 people on fri | call 5 people | 2026-12-18 | | on fri
# 3 am and pm
2026-12-16 10:00 | x 5pm | x | 2026-12-16 17:00 | | 5pm
2026-12-16 10:00 | x 5 PM | x | 2026-12-16 17:00 | | 5 PM
2026-12-16 10:00 | x 5:30pm fri | x | 2026-12-18 17:30 | | 5:30pm fri
2026-12-16 10:00 | x 9am-1pm | x | 2026-12-17 09:00 | 240 | 9am-1pm
2026-12-16 10:00 | x 9-11am tmrw | x | 2026-12-17 09:00 | 120 | 9-11am tmrw
2026-12-16 10:00 | x 1-3pm | x | 2026-12-16 13:00 | 120 | 1-3pm
2026-12-16 10:00 | x 11-1pm | x | 2026-12-16 11:00 | 120 | 11-1pm
2026-12-16 10:00 | x 10pm-12am | x | 2026-12-16 22:00 | 120 | 10pm-12am
2026-12-16 10:00 | x fri 12am | x | 2026-12-18 00:00 | | fri 12am
2026-12-16 10:00 | x fri 12pm | x | 2026-12-18 12:00 | | fri 12pm
2026-12-16 10:00 | x 13pm | x 13pm | | |
# 4 small words
2026-12-16 10:00 | lunch with Dana at noon on friday for 30 min | lunch with Dana | 2026-12-18 12:00 | 30 | at noon on friday for 30 min
2026-12-16 10:00 | x from 9 to 12 fri | x | 2026-12-18 09:00 | 180 | from 9 to 12 fri
2026-12-16 10:00 | x from 9-12 | x | 2026-12-17 09:00 | 180 | from 9-12
2026-12-16 10:00 | x fri from 9 | x | 2026-12-18 09:00 | | fri from 9
2026-12-16 10:00 | x from 9 on fri with Dana | x with Dana | 2026-12-18 09:00 | | from 9 on fri
2026-12-16 10:00 | x from 9 #paper | x | 2026-12-17 09:00 | | from 9 #paper
2026-12-16 10:00 | collect from 3 people | collect from 3 people | | |
2026-12-16 10:00 | email from 2 students fri | email from 2 students | 2026-12-18 | | fri
2026-12-16 10:00 | x tmrw from 9:30 until 11 | x | 2026-12-17 09:30 | 90 | tmrw from 9:30 until 11
2026-12-16 10:00 | slides for tmrw | slides | 2026-12-17 | | for tmrw
2026-12-16 10:00 | submit by fri | submit by | 2026-12-18 | | fri
2026-12-16 10:00 | meet at the office | meet at the office | | |
2026-12-16 10:00 | wait for Dana on the roof | wait for Dana on the roof | | |
2026-12-16 10:00 | look at 30m video | look at video | | 30 | 30m
# 5 words for a time
2026-12-16 10:00 | x noon | x | 2026-12-16 12:00 | | noon
2026-12-16 10:00 | x noon-2pm | x | 2026-12-16 12:00 | 120 | noon-2pm
2026-12-16 10:00 | x tonight | x | 2026-12-16 20:00 | | tonight
2026-12-16 21:00 | x tonight | x | 2026-12-16 20:00 | | tonight
2026-12-16 10:00 | x tonight 21:30 | x | 2026-12-16 21:30 | | tonight 21:30
2026-12-16 10:00 | x tonight 9 | x | 2026-12-16 21:00 | | tonight 9
2026-12-16 10:00 | x 9 tonight | x | 2026-12-16 21:00 | | 9 tonight
2026-12-16 10:00 | x tonight 9-12 | x | 2026-12-16 21:00 | 180 | tonight 9-12
2026-12-16 10:00 | x tonight 9:30 | x | 2026-12-16 21:30 | | tonight 9:30
2026-12-16 10:00 | x 9 in the evening | x | 2026-12-16 21:00 | | 9 in the evening
2026-12-16 10:00 | x fri evening 8 | x | 2026-12-18 20:00 | | fri evening 8
2026-12-16 10:00 | x tmrw at 3 in the afternoon | x | 2026-12-17 15:00 | | tmrw at 3 in the afternoon
2026-12-16 10:00 | x at 3 in the afternoon fri | x | 2026-12-18 15:00 | | at 3 in the afternoon fri
2026-12-16 10:00 | x fri afternoon 11-13 | x | 2026-12-18 11:00 | 120 | fri afternoon 11-13
2026-12-16 10:00 | x fri evening 8am | x | 2026-12-18 08:00 | | fri evening 8am
2026-12-16 10:00 | x fri morning 8 | x | 2026-12-18 08:00 | | fri morning 8
2026-12-16 10:00 | x tomorrow morning | x | 2026-12-17 09:00 | | tomorrow morning
2026-12-16 10:00 | x afternoon fri | x | 2026-12-18 15:00 | | afternoon fri
2026-12-16 10:00 | x fri evening 19:30 | x | 2026-12-18 19:30 | | fri evening 19:30
2026-12-16 19:00 | x this evening | x | 2026-12-16 18:00 | | this evening
2026-12-16 10:00 | x in the morning | x | 2026-12-17 09:00 | | in the morning
2026-12-16 10:00 | wake at 5 in the morning | wake | 2026-12-17 05:00 | | at 5 in the morning
2026-12-16 10:00 | morning run | morning run | | |
2026-12-16 10:00 | evening class notes fri | evening class notes | 2026-12-18 | | fri
# 6 from now
2026-12-16 10:07 | x in 2 hours | x | 2026-12-16 12:07 | | in 2 hours
2026-12-16 10:07 | x in 30 min | x | 2026-12-16 10:37 | | in 30 min
2026-12-16 10:07 | x in 2h for 45m | x | 2026-12-16 12:07 | 45 | in 2h for 45m
2026-12-31 23:30 | x in an hour | x | 2027-01-01 00:30 | | in an hour
2026-12-16 10:00 | x in 3 days | x | 2026-12-19 | | in 3 days
2026-12-30 10:00 | x in 2 weeks at 9 | x | 2027-01-13 09:00 | | in 2 weeks at 9
2026-12-16 10:00 | read chapter 3 in 2 days | read chapter 3 | 2026-12-18 | | in 2 days
2026-12-16 10:00 | x next fri | x | 2026-12-25 | | next fri
2026-12-16 10:00 | x next sun 9 | x | 2026-12-20 09:00 | | next sun 9
2026-12-20 10:00 | x next sun | x | 2026-12-27 | | next sun
2026-12-19 10:00 | x next sat | x | 2026-12-26 | | next sat
2026-12-16 10:00 | x fri next week | x | 2026-12-25 | | fri next week
2026-12-16 10:00 | x next week fri 9 | x | 2026-12-25 09:00 | | next week fri 9
2026-12-16 10:00 | x next week on wed | x | 2026-12-23 | | next week on wed
2026-12-16 10:00 | x this fri | x | 2026-12-18 | | this fri
2026-12-28 10:00 | x next week | x | 2027-01-04 | | next week
2026-12-16 10:00 | read chapter 3 next week | read chapter 3 | 2026-12-23 | | next week
2026-12-16 10:00 | who I am in all this | who I am in all this | | |
# 7 dates
2026-12-16 10:00 | x 25 dec | x | 2026-12-25 | | 25 dec
2026-12-16 10:00 | x Dec 25 9-12 | x | 2026-12-25 09:00 | 180 | Dec 25 9-12
2026-12-16 10:00 | x 17:00 25th december | x | 2026-12-25 17:00 | | 17:00 25th december
2026-12-16 10:00 | x on 3 jan | x | 2027-01-03 | | on 3 jan
2026-12-16 10:00 | x 16 dec | x | 2026-12-16 | | 16 dec
2026-12-16 10:00 | x 16 dec 9 | x | 2026-12-16 09:00 | | 16 dec 9
2026-12-16 10:00 | x 15 dec | x | 2027-12-15 | | 15 dec
2026-12-16 10:00 | x fri 8 jan | x | 2027-01-08 | | fri 8 jan
2026-12-16 10:00 | x 29 feb | x | 2028-02-29 | | 29 feb
2026-12-16 10:00 | x 31 feb | x 31 feb | | |
2026-12-16 10:00 | x 25/12 | x 25/12 | | |
2026-12-16 10:00 | may need 3 chairs | may need 3 chairs | | |
2027-01-31 10:00 | x tmrw | x | 2027-02-01 | | tmrw
# 8 lengths
2026-12-16 10:00 | x 30 minutes | x | | 30 | 30 minutes
2026-12-16 10:00 | x 2 hours | x | | 120 | 2 hours
2026-12-16 10:00 | x 1h30 | x | | 90 | 1h30
2026-12-16 10:00 | x 1h30m | x | | 90 | 1h30m
2026-12-16 10:00 | x 1.5h | x | | 90 | 1.5h
2026-12-16 10:00 | x 2 hours 30 minutes | x | | 150 | 2 hours 30 minutes
2026-12-16 10:00 | x fri for an hour | x | 2026-12-18 | 60 | fri for an hour
2026-12-16 10:00 | half an hour with Dana | half an hour with Dana | | |
2026-12-16 10:00 | x 2m | x 2m | | |
2026-12-16 10:00 | swim 2000m | swim 2000m | | |
2026-12-16 10:00 | x 99999999999999999999h | x 99999999999999999999h | | |
2026-12-16 10:00 | x 30m fri 9-12 | x | 2026-12-18 09:00 | 180 | 30m fri 9-12
2026-12-16 10:00 | x fri 9-12 30m | x | 2026-12-18 09:00 | 30 | fri 9-12 30m
# 9 titles survive
2026-12-16 10:00 | read chapter 9 | read chapter 9 | | |
2026-12-16 10:00 | buy 2 lamps | buy 2 lamps | | |
2026-12-16 10:00 | version 19.01 | version 19.01 | | |
2026-12-16 10:00 | top 10 papers | top 10 papers | | |
2026-12-16 10:00 | 1/2 of the slides | 1/2 of the slides | | |
2026-12-16 10:00 | sat with Dana | with Dana | 2026-12-19 | | sat
2026-12-16 10:00 | x fri 9 mon 14:30 | x mon 14:30 | 2026-12-18 09:00 | | fri 9
2026-12-16 10:00 | FRI 9 | | 2026-12-18 09:00 | | FRI 9
# 10 letters of more than one unit
2026-12-16 10:00 | 👩‍👩‍👧 פגישה עם דנה 9:00 fri 🎉 | 👩‍👩‍👧 פגישה עם דנה 🎉 | 2026-12-18 09:00 | | 9:00 fri
# summer time: Fri 26 Mar 2027 has no 2:30, Sun 25 Oct 2026 has two 1:30
2027-03-25 10:00 | x tmrw 2:30 | x | 2027-03-26 03:30 | | tmrw 2:30
2027-03-25 10:00 | x 9:00 | x | 2027-03-26 09:00 | | 9:00
2027-03-26 01:30 | x in 2 hours | x | 2027-03-26 04:30 | | in 2 hours
2026-10-24 23:00 | x in 4 hours | x | 2026-10-25 02:00 | | in 4 hours
"""
