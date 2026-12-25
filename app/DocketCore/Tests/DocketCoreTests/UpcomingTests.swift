import Foundation
import Testing
@testable import DocketCore

struct UpcomingTests {
    let cal = Calendar.current
    var day: Date { cal.startOfDay(for: Date()) }
    func at(_ m: Int) -> Date { day.addingTimeInterval(Double(m) * 60) }
    func block(_ id: String, _ m: Int, _ len: Int = 30, done: Bool = false) -> TaskItem {
        TaskItem(id: id, title: id, doneAt: done ? 1 : nil, start: TaskItem.timedStart(day: day, minutes: m), minutes: len)
    }

    @Test func leftKeepsTodaysOpenBlocksNotYetEnded() {
        let tomorrow = TaskItem(id: "tmrw", title: "tmrw", start: TaskItem.timedStart(day: day.addingTimeInterval(86400), minutes: 600))
        let tasks = [block("past", 480), block("now", 590, 60), block("later", 900), block("done", 700, done: true),
                     TaskItem(id: "dated", title: "dated", start: TaskItem.dayString(day)), TaskItem(id: "list", title: "list"),
                     TaskItem(id: "sec", title: "sec", start: TaskItem.timedStart(day: day, minutes: 800), kind: "section"),
                     { var t = block("gone", 800); t.deleted = true; return t }(), tomorrow]
        #expect(Upcoming.left(tasks, now: at(600)).map(\.id) == ["now", "later"])
        #expect(Upcoming.left(tasks, now: at(650)).map(\.id) == ["later"])   // a block ending exactly now is over
        #expect(Upcoming.left(tasks, now: at(931)).isEmpty)
    }

    @Test func boundariesAreNowThenEachLaterStartAndEnd() {
        let tasks = [block("a", 590, 60), block("b", 650, 30), block("c", 480)]
        #expect(Upcoming.boundaries(tasks, now: at(600)) == [at(600), at(650), at(680)])
        #expect(Upcoming.boundaries([], now: at(600)) == [at(600)])
    }

    @Test func decodesASyncAnswer() throws {
        let json = #"{"rev":7,"tasks":[{"id":"x","title":"T","start":"2026-12-17T08:00:00Z","minutes":45,"deleted":0,"cal_dirty":1}]}"#
        let t = try Upcoming.tasks(fromSync: Data(json.utf8))
        #expect(t.map(\.id) == ["x"]); #expect(t[0].minutes == 45)
    }
}
