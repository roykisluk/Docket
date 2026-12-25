import XCTest

/// The backlog: manual order, sections (create, rename, delete, collapse, drag a header with its tasks), a block
/// dropped at a place in the list, undo. Demo with `-demoSections YES`: order d01 d02 s1 d03 d04 s2 d05 d06 d07 d08.
final class SectionTests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-demoSections", "YES", "-clock", "10:00", "-view", "day", "-layout", "side"]
        app.launch()
        XCTAssertTrue(app.staticTexts["probe"].waitForExistence(timeout: 10))
        sleep(1)
        for (s, t) in [("s1", "d03"), ("s2", "d05")] where !el("task.\(t)").exists { el("section.\(s)").tap(); sleep(1) }  // collapse is kept per device
    }

    func state() -> [String: String] {
        Dictionary(uniqueKeysWithValues: app.staticTexts["probe"].label.split(separator: " ").map {
            let kv = $0.split(separator: "=", maxSplits: 1); return (String(kv[0]), String(kv[1]))
        })
    }
    var order: [String] { state()["order"]!.split(separator: ",").map(String.init) }
    func el(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    func point(_ e: XCUIElement, dy: CGFloat) -> XCUICoordinate {
        e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: dy))
    }
    func drag(_ from: XCUIElement, to: XCUICoordinate) {
        from.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.6, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(1)
    }

    func testReorderThenUndo() {
        let before = order
        drag(el("task.d05"), to: point(el("task.d01"), dy: 6))          // onto the top edge of the first row
        XCTAssertEqual(Array(order.prefix(2)), ["d05", "d01"])
        el("undo").tap()
        sleep(1)
        XCTAssertEqual(order, before)
    }

    func testMoveIntoASectionAndDragAHeader() {
        let h = el("section.s2")
        drag(el("task.d01"), to: point(h, dy: h.frame.height + 4))         // just under the "Home" header
        XCTAssertEqual(order, ["d02", "s1", "d03", "d04", "s2", "d01", "d05", "d06", "d07", "d08"])
        // The "Paper" header brings d03 and d04 along, to the end.
        let last = el("task.d08")
        drag(el("section.s1"), to: point(last, dy: last.frame.height - 4))
        XCTAssertEqual(order, ["d02", "s2", "d01", "d05", "d06", "d07", "d08", "s1", "d03", "d04"])
    }

    func testAddIntoASection() {
        el("sectionMenu.s1").tap()
        app.buttons["Add a task"].tap()
        XCTAssertTrue(el("addTo.s1").waitForExistence(timeout: 3))
        sleep(1); app.typeText("new one\n")
        sleep(1)
        XCTAssertEqual(order.count, 11)
        XCTAssertEqual(Array(order.prefix(3)), ["d01", "d02", "s1"])
        XCTAssertEqual(order[4], "d03")                 // the new task sits between the header and d03
    }

    /// "@home" in the add box puts the task right under the section Home; the chip shows the section's own title.
    func testAddToASectionByName() {
        el("add").tap(); el("add").typeText("call the bank @home")
        XCTAssertTrue(el("cues").waitForExistence(timeout: 3))
        XCTAssertTrue(el("cues").label.contains("@Home"), el("cues").label)
        el("add").typeText("\n")
        sleep(1)
        XCTAssertEqual(order.count, 11)
        XCTAssertEqual(order.firstIndex(of: "d05"), order.firstIndex(of: "s2")! + 2, "\(order)")   // the new one is between them
    }

    /// Two selected rows move together, in list order.
    func testDragSeveral() {
        el("pick").tap()
        el("task.d01").tap(); el("task.d02").tap()
        let h = el("section.s2")
        drag(el("task.d01"), to: point(h, dy: h.frame.height + 4))
        XCTAssertEqual(order, ["s1", "d03", "d04", "s2", "d01", "d02", "d05", "d06", "d07", "d08"])
    }

    func testBlockDroppedAtAPlaceInTheList() {
        let row = el("task.d02")
        drag(el("block.d12"), to: point(row, dy: row.frame.height - 4))
        XCTAssertEqual(state()["d12"], "-")
        XCTAssertEqual(Array(order.prefix(3)), ["d01", "d02", "d12"])
    }

    /// Done or not, anything can go back to the list: it is open again, has no time, and stands where it was dropped.
    /// One Undo brings time and done state back together.
    func testDoneBlockBackToASectionThenUndo() {
        el("block.d12").tap()
        app.buttons["Done"].firstMatch.tap()
        sleep(1)
        XCTAssertEqual(state()["d12"], "15:00/60")
        XCTAssertTrue(done("d12"))
        let h = el("section.s2")
        drag(el("block.d12"), to: point(h, dy: h.frame.height + 4))          // under the "Home" header
        XCTAssertEqual(state()["d12"], "-")
        XCTAssertFalse(done("d12"))
        XCTAssertEqual(order.firstIndex(of: "d12"), order.firstIndex(of: "s2")! + 1, "\(order)")
        el("undo").tap()
        sleep(1)
        XCTAssertEqual(state()["d12"], "15:00/60")
        XCTAssertTrue(done("d12"))
        XCTAssertFalse(order.contains("d12"))
        let row = el("task.d02")
        drag(el("block.d12"), to: point(row, dy: row.frame.height - 4))      // the backlog
        XCTAssertEqual(Array(order.prefix(3)), ["d01", "d02", "d12"])
    }

    func testOpenBlockIntoASection() {
        let h = el("section.s1")
        drag(el("block.d12"), to: point(h, dy: h.frame.height + 4))
        XCTAssertEqual(state()["d12"], "-")
        XCTAssertEqual(order.firstIndex(of: "d12"), order.firstIndex(of: "s1")! + 1, "\(order)")
    }

    /// The all-day row's task, done.
    func testDoneAllDayTaskBackToTheList() {
        el("chip.d13").tap()
        app.buttons["Done"].firstMatch.tap()
        sleep(1)
        let row = el("task.d02")
        drag(el("chip.d13"), to: point(row, dy: row.frame.height - 4))
        XCTAssertEqual(Array(order.prefix(3)), ["d01", "d02", "d13"])
        XCTAssertFalse(done("d13"))
    }

    /// An archived row goes back up; let go over the archive itself it stays done.
    func testArchivedRowBackToTheList() {
        app.terminate()
        app.launchArguments += ["-archiveOpen", "YES", "-collapsed", "s2"]
        app.launch()
        XCTAssertTrue(el("done.d02").waitForExistence(timeout: 10))
        el("done.d02").tap(); el("done.d03").tap()
        sleep(2)
        XCTAssertFalse(order.contains("d02") || order.contains("d03"))
        let other = el("task.d03")
        drag(el("task.d02"), to: point(other, dy: 10))                       // archive to archive
        XCTAssertEqual(state()["d02"], "done")
        let row = el("task.d04")
        drag(el("task.d02"), to: point(row, dy: row.frame.height - 4))
        XCTAssertEqual(state()["d02"], "-")
        XCTAssertEqual(order.firstIndex(of: "d02"), order.firstIndex(of: "d04")! + 1, "\(order)")
        el("undo").tap()
        sleep(1)
        XCTAssertEqual(state()["d02"], "done")
    }

    func done(_ id: String) -> Bool { state()["done"]!.split(separator: ",").contains(Substring(id)) }

    func testCollapseCreateRenameDelete() {
        // Collapse is kept per device (and a launch argument would pin it), so check that a tap flips it, twice.
        let shown = el("task.d05").exists
        el("section.s2").tap()
        sleep(1)
        XCTAssertNotEqual(el("task.d05").exists, shown)
        el("section.s2").tap()
        sleep(1)
        XCTAssertEqual(el("task.d05").exists, shown)

        el("newSection").tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.typeText("Reading")
        app.alerts.buttons["Add"].tap()
        sleep(1)
        XCTAssertEqual(order.count, 11)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Reading'")).firstMatch.exists)

        el("sectionMenu.s1").tap()
        app.buttons["Rename"].tap()
        let f2 = app.alerts.textFields.firstMatch
        XCTAssertTrue(f2.waitForExistence(timeout: 3))
        f2.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "Papers")
        app.alerts.buttons["Rename"].tap()
        sleep(1)
        XCTAssertTrue(el("section.s1").label.hasPrefix("Papers"), el("section.s1").label)

        el("sectionMenu.s1").tap()
        app.buttons["Delete section"].tap()
        sleep(1)
        XCTAssertFalse(order.contains("s1"))
        XCTAssertEqual(Array(order.prefix(4)), ["d01", "d02", "d03", "d04"])   // its tasks join the part above
        el("undo").tap()
        sleep(1)
        XCTAssertTrue(order.contains("s1"))
    }
}

/// Swipe on a backlog row (finger only): right = done, left = "To today" (next free 15 min) or Delete.
final class SwipeTests: XCTestCase {
    func testSwipes() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-clock", "10:00", "-view", "day", "-layout", "side"]
        app.launch()
        let probe = app.staticTexts["probe"]
        XCTAssertTrue(probe.waitForExistence(timeout: 10))
        let state = { Dictionary(uniqueKeysWithValues: probe.label.split(separator: " ").map {
            let kv = $0.split(separator: "=", maxSplits: 1); return (String(kv[0]), String(kv[1])) }) }
        let el = { (id: String) in app.descendants(matching: .any)[id].firstMatch }

        let swipe = { (id: String, dx: CGFloat) in
            let c = el(id).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            c.press(forDuration: 0.01, thenDragTo: c.withOffset(CGVector(dx: dx, dy: 0)), withVelocity: .fast, thenHoldForDuration: 0)
        }
        swipe("task.d03", 120)
        sleep(1)
        XCTAssertEqual(state()["d03"], "done")

        swipe("task.d04", -100)
        XCTAssertTrue(el("toToday.d04").waitForExistence(timeout: 2))
        sleep(1)
        // The open buttons leave part of the row (its title) in view, also in the phone's narrow list.
        XCTAssertGreaterThan(el("toToday.d04").frame.minX - (el("add").frame.minX - 14), 60)
        el("toToday.d04").tap()
        sleep(1)
        XCTAssertEqual(state()["d04"], "10:00/45")     // 10:00 is free (d10 starts at 11:00)

        swipe("task.d05", -100)
        XCTAssertTrue(el("swipeDelete.d05").waitForExistence(timeout: 2))
        el("swipeDelete.d05").tap()
        sleep(1)
        XCTAssertNil(state()["d05"])
        el("undo").tap()
        sleep(1)
        XCTAssertEqual(state()["d05"], "-")
    }
}
