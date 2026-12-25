import Foundation
import Testing
@testable import DocketCore

struct BackgroundTests {
    let cal = Calendar.current
    var day: Date { cal.startOfDay(for: Date()) }
    func at(_ m: Int, _ d: Date? = nil) -> Date { (d ?? day).addingTimeInterval(Double(m) * 60) }

    @Test func skipsDocketsOwnEventsByUIDOrURL() {
        let ev = [CalEvent(id: "1", title: "uid", start: at(600), end: at(660), externalID: "task-a"),
                  CalEvent(id: "2", title: "url", start: at(600), end: at(660), url: "docket://task/task-b"),
                  CalEvent(id: "3", title: "other", start: at(600), end: at(660), externalID: "not-a-task")]
        #expect(Background.others(ev, taskIDs: ["task-a"]).map(\.title) == ["other"])
        #expect(Background.others(ev, taskIDs: []).map(\.title) == ["uid", "other"])
    }

    @Test func timedEventsAreCutAtMidnightAndAllDayGoesToTheRow() {
        let tomorrow = cal.date(byAdding: .day, value: 1, to: day)!
        let ev = [CalEvent(id: "late", title: "late", start: at(23 * 60), end: at(25 * 60)),       // crosses midnight
                  CalEvent(id: "ad", title: "holiday", start: day, end: tomorrow, allDay: true),
                  CalEvent(id: "x", title: "x", start: at(600), end: at(630))]
        #expect(Background.timed(ev, on: day).map { "\($0.event.id) \($0.start)-\($0.end)" } == ["late 1380-1440", "x 600-630"])
        #expect(Background.timed(ev, on: tomorrow).map { "\($0.event.id) \($0.start)-\($0.end)" } == ["late 0-60"])
        #expect(Background.allDay(ev, on: day).map(\.id) == ["ad"])
        #expect(Background.allDay(ev, on: tomorrow).isEmpty)
    }

    @Test func busyCountsOverlapsOnce() {
        #expect(Background.busy([(600, 660), (630, 720), (900, 930), (100, 200)], from: 610, to: 920) == 130)
    }

    @Test func capacitySubtractsEventsAhead() {
        let now = at(600)
        let c = ListGroups.capacity([], now: now, busy: [(540, 660), (630, 690), (1300, 1400)])
        #expect(c.left == 720 - 90 - 20)
    }
}
