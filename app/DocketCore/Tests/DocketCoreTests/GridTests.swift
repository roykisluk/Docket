import Foundation
import Testing
@testable import DocketCore

struct GridTests {
    let g = DayGrid(hourHeight: 60)  // 1 pt per minute

    @Test func yAndMinutes() {
        #expect(g.y(minutes: 90) == 90)
        #expect(DayGrid(hourHeight: 48).y(minutes: 60) == 48)
        #expect(DayGrid(hourHeight: 48).minutes(y: 24) == 30)
    }

    @Test func startSnapsToNearestQuarter() {
        #expect(g.start(top: 607, minutes: 30) == 600)   // 10:07 → 10:00
        #expect(g.start(top: 608, minutes: 30) == 615)   // 10:08 → 10:15
        #expect(g.start(top: -40, minutes: 30) == 0)     // above midnight
        #expect(g.start(top: 1430, minutes: 60) == 1380) // the block stays inside the day
    }

    @Test func resizeLength() {
        #expect(g.length(start: 600, bottom: 652) == 45)
        #expect(g.length(start: 600, bottom: 590) == 15)   // never shorter than one step
        #expect(g.length(start: 1380, bottom: 1500) == 60) // never past midnight
    }

    @Test func resizeFromTop() {
        #expect(g.start(end: 660, top: 572) == 570)    // 09:32 → 09:30, end stays 11:00
        #expect(g.start(end: 660, top: 700) == 645)    // never shorter than one step
        #expect(g.start(end: 120, top: -30) == 0)      // never before midnight
    }

    @Test func markedWindow() {
        func w(_ a: Double, _ b: Double) -> [Int] { let r = g.window(from: a, to: b); return [r.start, r.minutes] }
        #expect(w(603, 652) == [600, 45])       // down
        #expect(w(657, 598) == [600, 60])       // up: 11:00 is the end
        #expect(w(604, 604) == [600, 15])       // no movement: the quarter hour under the finger
        #expect(w(611, 611) == [600, 15])
        #expect(w(1410, 1600) == [1410, 30])    // never past midnight, either way
        #expect(w(30, -80) == [0, 30])
        #expect(w(3, -20) == [0, 15])
        #expect(w(1439, 1500) == [1425, 15])
    }

    @Test func zoomStaysInRange() {
        #expect(g.zoomed(2).hourHeight == 120)
        #expect(g.zoomed(10).hourHeight == DayGrid.hourHeights.upperBound)
        #expect(g.zoomed(0.1).hourHeight == DayGrid.hourHeights.lowerBound)
    }

    @Test func minutesOfDate() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Jerusalem")!
        let day = cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 12))!
        let at = cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 9, minute: 30))!
        #expect(DayGrid.minutes(of: at, in: day, calendar: cal) == 570)
        #expect(DayGrid.minutes(of: at.addingTimeInterval(86400), in: day, calendar: cal) == nil)
    }

    @Test func timedStartRoundTrip() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Jerusalem")!
        let day = cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 12))!
        let s = TaskItem.timedStart(day: day, minutes: 9 * 60, calendar: cal)
        #expect(s == "2026-12-17T07:00:00Z")  // 09:00 in Jerusalem (UTC+2)
        let t = TaskItem(title: "x", start: s)
        #expect(t.isTimed && DayGrid.minutes(of: t.startDate!, in: day, calendar: cal) == 540)
        #expect(!TaskItem(title: "x", start: "2026-12-17").isTimed)
    }

    @Test func column() {
        #expect(DayGrid.column(x: 10, width: 300, days: 3) == 0)
        #expect(DayGrid.column(x: 150, width: 300, days: 3) == 1)
        #expect(DayGrid.column(x: 400, width: 300, days: 3) == 2)
        #expect(DayGrid.column(x: -5, width: 300, days: 3) == 0)
    }
}

struct BlockLayoutTests {
    @Test func alone() {
        #expect(BlockLayout.pack([("a", 0, 30)]) == ["a": .init(column: 0, columns: 1)])
    }

    @Test func touchingIsNotOverlapping() {
        let p = BlockLayout.pack([("a", 0, 30), ("b", 30, 60)])
        #expect(p["a"] == .init(column: 0, columns: 1) && p["b"] == .init(column: 0, columns: 1))
    }

    @Test func overlapSharesColumns() {
        // a 9–10, b 9:30–10:30, c 10–11 (reuses a's column), d 12–13 alone
        let p = BlockLayout.pack([("c", 600, 660), ("a", 540, 600), ("d", 720, 780), ("b", 570, 630)])
        #expect(p["a"] == .init(column: 0, columns: 2))
        #expect(p["b"] == .init(column: 1, columns: 2))
        #expect(p["c"] == .init(column: 0, columns: 2))
        #expect(p["d"] == .init(column: 0, columns: 1))
    }

    @Test func threeAtOnce() {
        let p = BlockLayout.pack([("a", 0, 60), ("b", 0, 60), ("c", 30, 45)])
        #expect(p.values.allSatisfy { $0.columns == 3 })
        #expect(Set(p.values.map(\.column)) == [0, 1, 2])
    }
}
