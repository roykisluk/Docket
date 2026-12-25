import Foundation
import Testing
@testable import DocketCore

struct ListGroupsTests {
    @Test func backlogInSections() {
        let rows = [
            TaskItem(id: "s2", title: "Teaching", pos: 10, kind: "section"),
            TaskItem(id: "a", title: "top task", pos: 1),
            TaskItem(id: "s1", title: "Paper", pos: 2, kind: "section"),
            TaskItem(id: "b", title: "in paper", pos: 3),
            TaskItem(id: "c", title: "in teaching", pos: 11),
            TaskItem(id: "d", title: "done", doneAt: 5, pos: 4),
            TaskItem(id: "e", title: "placed", start: "2026-12-17", pos: 5),
            TaskItem(id: "f", title: "deleted", pos: 6, deleted: true),
        ]
        let g = ListGroups.backlog(rows)
        #expect(g.map { $0.header?.id } == [nil, "s1", "s2"])
        #expect(g.map { $0.items.map(\.id) } == [["a"], ["b"], ["c"]])
        #expect(ListGroups.backlog([TaskItem(id: "s", title: "S", kind: "section")]).map { $0.items.count } == [0, 0])
    }

    @Test func sectionByName() {
        let rows = [TaskItem(id: "p", title: "Paper", pos: 1, kind: "section"),
                    TaskItem(id: "h", title: "Home Office", pos: 2, kind: "section"),
                    TaskItem(id: "b", title: "בית", pos: 3, kind: "section"),
                    TaskItem(id: "x", title: "Old", pos: 4, deleted: true, kind: "section"),
                    TaskItem(id: "t", title: "Task", pos: 5)]
        func at(_ name: String) -> String? { ListGroups.header(named: name, in: rows)?.id }
        #expect([at("paper"), at("PAPER"), at("home-office"), at("homeoffice"), at("בית")] == ["p", "p", "h", "h", "b"])
        #expect([at("old"), at("task"), at("pap"), at("-")] == [nil, nil, nil, nil])
    }

    @Test func archiveNewestFirstTimedToo() {
        let rows = [TaskItem(id: "a", title: "a", doneAt: 1), TaskItem(id: "b", title: "b", doneAt: 3, start: "2026-12-17T07:00:00Z"),
                    TaskItem(id: "c", title: "c"), TaskItem(id: "d", title: "d", doneAt: 2, deleted: true)]
        #expect(ListGroups.archive(rows).map(\.id) == ["b", "a"])
    }

    @Test func positions() {
        #expect(ListGroups.pos(between: 1, and: 2) == 1.5)
        #expect(ListGroups.pos(between: 4, and: nil) == 5)
        #expect(ListGroups.pos(between: nil, and: -3) == -4)
        #expect(ListGroups.pos(between: nil, and: nil) == 0)
        #expect(ListGroups.topPos([TaskItem(title: "a", pos: 3), TaskItem(title: "s", pos: -2, kind: "section"),
                                   TaskItem(title: "done", doneAt: 1, pos: -50)]) == -3)
    }

    @Test func rollBackTakesEndedOpenTasksOnly() {
        let cal = Calendar.current
        let now = cal.date(byAdding: .hour, value: 10, to: cal.startOfDay(for: Date()))!
        let yesterday = cal.date(byAdding: .day, value: -1, to: now)!
        let rows = [
            TaskItem(id: "late", title: "yesterday 23:30–00:30", start: TaskItem.timedStart(day: yesterday, minutes: 1410), minutes: 60),
            TaskItem(id: "old", title: "yesterday 09:00", start: TaskItem.timedStart(day: yesterday, minutes: 540)),
            TaskItem(id: "day", title: "yesterday, no time", start: TaskItem.dayString(yesterday)),
            TaskItem(id: "today", title: "today 08:00, missed", start: TaskItem.timedStart(day: now, minutes: 480)),
            TaskItem(id: "todayDay", title: "today, no time", start: TaskItem.dayString(now)),
            TaskItem(id: "done", title: "done yesterday", doneAt: 1, start: TaskItem.timedStart(day: yesterday, minutes: 540)),
            TaskItem(id: "list", title: "in the list", pos: 0),
        ]
        let p = ListGroups.rollBack(rows, now: now)
        #expect(Set(p.keys) == ["old", "day"])              // a block that ran past midnight ended today
        #expect(p.values.allSatisfy { $0["start"] == .null })
        #expect(p.values.compactMap { $0["pos"]?.number }.allSatisfy { $0 < 0 })  // above "in the list"
        let after = rows.map { $0.applying(p[$0.id] ?? [:]) }
        #expect(ListGroups.rollBack(after, now: now).isEmpty)  // idempotent
        #expect(ListGroups.missed(rows[3], now: now) && !ListGroups.missed(rows[4], now: now))
    }

    static func apply(_ rows: [TaskItem], _ p: [String: Patch]) -> [TaskItem] { rows.map { $0.applying(p[$0.id] ?? [:]) } }

    @Test func moveBetweenAndAcrossSections() {
        let rows = [TaskItem(id: "a", title: "a", pos: 1), TaskItem(id: "b", title: "b", pos: 2),
                    TaskItem(id: "s", title: "S", pos: 3, kind: "section"), TaskItem(id: "c", title: "c", pos: 4)]
        var p = ListGroups.move(["a"], after: "b", in: rows)
        #expect(p == ["a": ["pos": .number(2.5)]])
        #expect(ListGroups.order(Self.apply(rows, p)).map(\.id) == ["b", "a", "s", "c"])
        p = ListGroups.move(["a"], after: "s", in: rows)          // under a header: joins that section
        #expect(ListGroups.backlog(Self.apply(rows, p)).map { $0.items.map(\.id) } == [["b"], ["a", "c"]])
        p = ListGroups.move(["c"], after: nil, in: rows)          // the top
        #expect(ListGroups.order(Self.apply(rows, p)).map(\.id) == ["c", "a", "b", "s"])
        p = ListGroups.move(["b"], after: "c", in: rows)          // the end
        #expect(ListGroups.order(Self.apply(rows, p)).map(\.id) == ["a", "s", "c", "b"])
        #expect(ListGroups.move(["a"], after: "a", in: rows).isEmpty)
    }

    @Test func headerMovesWithItsTasks() {
        let rows = [TaskItem(id: "s1", title: "S1", pos: 1, kind: "section"), TaskItem(id: "a", title: "a", pos: 2),
                    TaskItem(id: "b", title: "b", pos: 3), TaskItem(id: "s2", title: "S2", pos: 4, kind: "section"),
                    TaskItem(id: "c", title: "c", pos: 5)]
        let ids = ListGroups.block("s1", in: rows)
        #expect(ids == ["s1", "a", "b"])
        let p = ListGroups.move(ids, after: "c", in: rows)
        #expect(ListGroups.order(Self.apply(rows, p)).map(\.id) == ["s2", "c", "s1", "a", "b"])
        #expect(ListGroups.move(ids, after: "a", in: rows).isEmpty)  // inside its own block
    }

    @Test func renumbersWhenTheGapIsUsedUp() {
        // Web-made rows sit near -1.8e12, where a Double resolves ~0.0002: midpoints run out within a few dozen drops.
        var rows = [TaskItem(id: "a", title: "a", pos: -1.8e12), TaskItem(id: "b", title: "b", pos: -1.8e12 + 0.001),
                    TaskItem(id: "c", title: "c", pos: 5), TaskItem(id: "x", title: "done", doneAt: 1, pos: -1.8e12)]
        var renumbered = false
        for n in 0..<40 {
            let id = n % 2 == 0 ? "c" : "a"   // keep dropping into the gap after "a"/"c"
            let p = ListGroups.move([id], after: id == "c" ? "a" : "c", in: rows)
            if p.count > 1 { renumbered = true; #expect(p["x"] == nil) }  // the archive is left alone
            rows = Self.apply(rows, p)
            let o = ListGroups.order(rows)
            #expect(Set(o.map(\.pos)).count == o.count, "two rows share a pos after drop \(n)")
        }
        #expect(renumbered)
        #expect(ListGroups.order(rows).map(\.pos) == [1, 2, 3] || ListGroups.order(rows).allSatisfy { $0.pos > 0 })
    }

    @Test func nextFreeSlot() {
        let blocks = [(start: 600, minutes: 60), (start: 675, minutes: 30)]
        #expect(ListGroups.nextFree(blocks, from: 590, length: 15) == 660)   // 09:50 → the gap 11:00–11:15
        #expect(ListGroups.nextFree(blocks, from: 590, length: 30) == 705)   // too short for 30: after 11:45, on the 15 line
        #expect(ListGroups.nextFree(blocks, from: 541, length: 15) == 555)
        #expect(ListGroups.nextFree(blocks, from: 1430, length: 30) == nil)
    }

    @Test func capacityCountsOpenBlocksAhead() {
        let cal = Calendar.current, now = cal.date(bySettingHour: 10, minute: 0, second: 0, of: Date())!
        let at = { (m: Int) in TaskItem.timedStart(day: now, minutes: m) }
        let rows = [TaskItem(id: "a", title: "a", start: at(9 * 60 + 30), minutes: 60),       // 30 min left of it
                    TaskItem(id: "b", title: "b", start: at(13 * 60), minutes: 45),
                    TaskItem(id: "c", title: "c", doneAt: 1, start: at(14 * 60), minutes: 60),  // done: not counted
                    TaskItem(id: "d", title: "d", start: at(21 * 60 + 30), minutes: 60)]        // 30 min before 22:00
        let c = ListGroups.capacity(rows, now: now)
        #expect(c.planned == 105 && c.left == 720)
    }

    @Test func gapFillsBetweenNeighbours() {
        let busy = [(9 * 60, 10 * 60), (12 * 60 + 10, 13 * 60)]
        #expect(ListGroups.gap(at: 11 * 60, busy: busy, dayStart: 480, dayEnd: 1080)! == (600, 120))   // 10:00 to 12:00 (12:10 snapped in)
        #expect(ListGroups.gap(at: 8 * 60 + 30, busy: busy, dayStart: 480, dayEnd: 1080)! == (480, 60))  // workday start to 09:00
        #expect(ListGroups.gap(at: 15 * 60, busy: busy, dayStart: 480, dayEnd: 1080)! == (780, 300))   // 13:00 to workday end
        #expect(ListGroups.gap(at: 20 * 60, busy: busy, dayStart: 480, dayEnd: 1080)! == (1080, 360)) // after the workday: to midnight
        #expect(ListGroups.gap(at: 9 * 60 + 30, busy: busy, dayStart: 480, dayEnd: 1080) == nil)       // inside a block
        #expect(ListGroups.gap(at: 600, busy: [(590, 600), (605, 700)], dayStart: 0, dayEnd: 1440) == nil) // under 15 min
    }

    @Test func capacityStartsAtTheWorkday() {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        let now = c.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 6))!
        #expect(ListGroups.capacity([], now: now, dayStart: 9 * 60, dayEnd: 17 * 60, calendar: c).left == 8 * 60)
    }

    /// Shift+click: everything between the two rows as shown, either way round.
    @Test func rangeBetweenTwoRows() {
        let rows = ["a", "b", "c", "d"]
        #expect(ListGroups.range(from: "b", to: "d", in: rows) == ["b", "c", "d"])
        #expect(ListGroups.range(from: "c", to: "a", in: rows) == ["a", "b", "c"])
        #expect(ListGroups.range(from: nil, to: "c", in: rows) == ["c"])
        #expect(ListGroups.range(from: "gone", to: "c", in: rows) == ["c"])
    }
}
