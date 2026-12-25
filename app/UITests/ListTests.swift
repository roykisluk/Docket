import XCTest

/// The list on demo data: add, rename, delete in two taps, the archive collapsed until opened.
final class ListTests: XCTestCase {
    func testAddRenameDeleteArchive() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-clock", "10:00", "-view", "day", "-layout", "side"]
        app.launch()
        let any = { (id: String) in app.descendants(matching: .any)[id].firstMatch }
        XCTAssertTrue(any("add").waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["sync"].label, "Demo data")
        // Day capacity at 10:00: 11:00/30 + 11:15/60 + 15:00/60 ahead (05:00 is over), 12 h until 22:00.
        XCTAssertEqual(any("capacity").label, "2h 30m planned, 12h left today")

        any("add").tap(); any("add").typeText("Buy milk\n")
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Buy milk'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3))

        row.tap()
        let title = any("title")
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        title.tap(); title.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "Buy oat milk\n")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Buy oat milk'")).firstMatch
            .waitForExistence(timeout: 3))

        any("delete").tap()
        XCTAssertTrue(app.buttons["Delete?"].exists)              // first tap only asks
        app.buttons["Delete?"].tap()
        sleep(1)
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'oat milk'")).firstMatch.exists)

        XCTAssertFalse(any("task.d02").exists && any("archive").exists)  // no archive before anything is done
        any("done.d02").tap()
        XCTAssertTrue(any("archive").waitForExistence(timeout: 3))
        sleep(1)
        if any("task.d02").exists { any("archive").tap(); sleep(1) }  // left open by an earlier run (kept per device)
        XCTAssertFalse(any("task.d02").exists)                     // done → archive, collapsed
        any("archive").tap()
        XCTAssertTrue(any("task.d02").waitForExistence(timeout: 3))
    }

    /// A tap on the title opens it for typing in the row; Return saves it.
    func testEditTitleInTheRow() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-clock", "10:00", "-view", "day", "-layout", "side"]
        app.launch()
        let any = { (id: String) in app.descendants(matching: .any)[id].firstMatch }
        XCTAssertTrue(any("task.d05").waitForExistence(timeout: 10))
        any("task.d05").coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 20, dy: 14)).tap()   // on "Book dentist"
        XCTAssertTrue(any("edit.d05").waitForExistence(timeout: 3))
        sleep(1); app.typeText(" now\n")          // the cursor opens at the end
        XCTAssertTrue(any("task.d05").waitForExistence(timeout: 3))
        XCTAssertTrue(any("task.d05").label.hasPrefix("Book dentist now"), any("task.d05").label)
    }

    /// The select button: taps add tasks, one Done (and one Undo) for all of them.
    func testSelectSeveral() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-clock", "10:00", "-view", "day", "-layout", "side"]
        app.launch()
        let any = { (id: String) in app.descendants(matching: .any)[id].firstMatch }
        XCTAssertTrue(any("pick").waitForExistence(timeout: 10))
        any("pick").tap()
        any("task.d01").tap(); any("task.d03").tap()
        XCTAssertEqual(any("picked").label, "2 selected")
        any("doneAll").tap()
        sleep(1)
        XCTAssertTrue(any("probe").label.contains("d01=done") && any("probe").label.contains("d03=done"), any("probe").label)
        any("undo").tap()
        sleep(1)
        XCTAssertTrue(any("probe").label.contains("d01=- ") && any("probe").label.contains("d03=- "), any("probe").label)
    }

    /// Tap-to-place is off unless turned on in ⚙: a selected task stays in the list when a time is tapped.
    /// The workday (10:00-17:00 here) bounds the day's capacity.
    func testTapDoesNotPlaceAndWorkdayCapacity() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-clock", "10:00", "-view", "day", "-layout", "side", "-dayStart", "600", "-dayEnd", "1020"]
        app.launch()
        let any = { (id: String) in app.descendants(matching: .any)[id].firstMatch }
        XCTAssertTrue(any("probe").waitForExistence(timeout: 10))
        XCTAssertEqual(any("capacity").label, "2h 30m planned, 7h left today")
        any("task.d05").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()   // under the title: selects, no typing
        XCTAssertTrue(any("probe").label.contains("sel=d05"))
        any("hour.13").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 120, dy: 20)).tap()   // 13:20, empty
        sleep(1)
        XCTAssertTrue(any("probe").label.contains("d05=- "), any("probe").label)
        XCTAssertTrue(any("probe").label.contains("sel=-"), any("probe").label)
    }

    /// A selected row shows its whole title without opening it for typing, and shrinks when the selection moves on.
    /// The rows below hold still long enough for a double tap to hit one row twice.
    func testSelectedRowShowsTheWholeTitle() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-demoLong", "YES", "-clock", "10:00", "-view", "day", "-layout", "side"]
        app.launch()
        let any = { (id: String) in app.descendants(matching: .any)[id].firstMatch }
        /// On the small line under the title: selects, no typing.
        let under = { (id: String) in any(id).coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 1)).withOffset(CGVector(dx: 0, dy: -8)) }
        XCTAssertTrue(any("task.l1").waitForExistence(timeout: 10))
        for id in ["l1", "l2"] {
            let short = any("task." + id).frame.height
            under("task." + id).tap()
            sleep(1)
            XCTAssertTrue(any("probe").label.contains("sel=\(id)"), any("probe").label)
            XCTAssertFalse(any("edit." + id).exists)
            let full = any("task." + id).frame
            XCTAssertGreaterThan(full.height, short * 3)
            // At least as tall as the field that shows all of it (the field fits a few more words on a line).
            any("task." + id).coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 20, dy: 14)).tap()
            XCTAssertTrue(any("edit." + id).waitForExistence(timeout: 3))
            XCTAssertGreaterThan(full.height, any("edit." + id).frame.height)
            app.typeText("\n")
            sleep(1)
            // Typing scrolled to the title's end. Back until all of d01 is below the header: a sliver counts as hittable too.
            for _ in 0..<6 where !any("task.d01").isHittable || any("task.d01").frame.minY < any("allDay.0").frame.minY {
                any("task." + id).swipeDown(velocity: .slow)
            }
            under("task.d01").tap()
            sleep(1)
            XCTAssertEqual(any("task." + id).frame.height, short, accuracy: 1)
        }

        under("task.l1").tap()
        sleep(1)
        for _ in 0..<6 where !any("task.d03").isHittable { any("task.l1").swipeUp(velocity: .slow) }
        under("task.d03").doubleTap()           // on and off again, not d03 and then the row that moved under the finger
        XCTAssertTrue(any("probe").label.contains("sel=- "), any("probe").label)
        sleep(1)
        XCTAssertLessThan(any("task.l1").frame.height, 100)   // three lines and the small one

        // The long row above goes: the newly selected one is still on the screen.
        for _ in 0..<6 where !any("task.l1").isHittable { app.scrollViews.firstMatch.swipeDown(velocity: .slow) }
        under("task.l1").tap()
        sleep(1)
        for _ in 0..<6 where !any("task.d08").isHittable { app.scrollViews.firstMatch.swipeUp(velocity: .slow) }
        under("task.d03").tap()
        sleep(1)
        XCTAssertTrue(any("probe").label.contains("sel=d03"), any("probe").label)
        XCTAssertTrue(any("task.d03").isHittable)
    }

    /// A long title gets three lines in the list, a short one is no taller than before.
    func testLongTitleShowsThreeLines() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-demoLong", "YES", "-clock", "10:00", "-view", "day", "-layout", "side"]
        app.launch()
        let height = { (id: String) in app.descendants(matching: .any)["task." + id].firstMatch.frame.height }
        XCTAssertTrue(app.descendants(matching: .any)["task.l1"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(height("l1"), 80)      // 88: three lines of 20, the small line, 10 of padding (two lines: 68)
        XCTAssertLessThan(height("l1"), 100)
        XCTAssertLessThan(height("d05"), 52)        // "Book dentist": one line
    }

    /// A tick is saved at once; the row stays while its check is drawn (6 s here), Undo works meanwhile, then it leaves.
    func testTickIsSavedAtOnceAndTheRowLeaves() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-clock", "10:00", "-view", "day", "-layout", "side", "-tick", "6", "-archiveOpen", "NO"]
        app.launch()
        let any = { (id: String) in app.descendants(matching: .any)[id].firstMatch }
        XCTAssertTrue(any("done.d02").waitForExistence(timeout: 10))
        any("done.d02").tap()
        XCTAssertTrue(any("probe").label.contains("d02=done"), any("probe").label)
        XCTAssertEqual(any("done.d02").label, "Mark not done")   // still in the list
        any("undo").tap()
        XCTAssertTrue(any("probe").label.contains("d02=- "), any("probe").label)
        XCTAssertEqual(any("done.d02").label, "Mark done")
        any("done.d02").tap()
        XCTAssertTrue(any("done.d02").waitForNonExistence(timeout: 12))
        XCTAssertTrue(any("probe").label.contains("d02=done"), any("probe").label)
    }

    /// ⚙ > Share the diagnostics log opens the share sheet.
    func testShareTheLog() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES"]
        app.launch()
        app.buttons["Settings"].tap()
        app.buttons["Share the diagnostics log"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 10))
    }
}
