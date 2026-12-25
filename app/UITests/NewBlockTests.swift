import XCTest

/// A new task made on the timeline: a tap on an empty time, or a hold and drag over a window. Demo data, clock pinned at 10:00;
/// 12:15 to 15:00 is empty.
final class NewBlockTests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        launch([])
    }

    func launch(_ more: [String], view: String = "day") {
        app.terminate()
        app.launchArguments = ["-demo", "YES", "-demoSections", "YES", "-clock", "10:00", "-delay", "350", "-view", view, "-layout", "side"] + more
        app.launch()
    }
    func ready() {
        XCTAssertTrue(el("probe").waitForExistence(timeout: 10))
        sleep(1)
    }

    func el(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    /// The state without the scroll offset, which the keyboard and the bar change.
    var probe: String { el("probe").label.split(separator: " ").filter { !$0.hasPrefix("off=") }.joined(separator: " ") }
    /// The probe entry of the task the test added.
    func added() -> String? {
        probe.split(separator: " ").map { $0.split(separator: "=", maxSplits: 1) }.first { $0[0].count > 10 }.map { String($0[1]) }
    }
    /// A time on the grid, `dx` points right of the hour labels.
    func time(_ h: Int, _ m: Int, dx: CGFloat = 60) -> XCUICoordinate {
        let label = el("hour.\(h)").frame
        return app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: label.maxX + dx, dy: label.midY + CGFloat(m) * 56 / 60))
    }
    /// Another empty time, above the keyboard.
    var away: XCUICoordinate { time(10, 20) }
    func drag(_ from: XCUICoordinate, to: XCUICoordinate, end: TimeInterval = 0.3) {
        from.press(forDuration: 0.6, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: end)
        sleep(1)
    }
    var field: XCUIElement { el("edit.draft") }

    func testTapThenTypeThenUndo() {
        ready()
        let before = probe
        time(13, 20).tap()
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        XCTAssertEqual(el("draftTime").label, "13:15–13:45")
        XCTAssertEqual(probe, before, "nothing is saved while typing")
        sleep(1); app.typeText("lunch #home\n")
        sleep(1)
        XCTAssertFalse(field.exists)
        XCTAssertEqual(added(), "13:15/30", probe)
        el("undo").tap()
        sleep(1)
        XCTAssertNil(added(), probe)
        XCTAssertTrue(probe.hasSuffix("undo=0"), probe)
    }

    /// Return on an empty title, a tap elsewhere: no task, no Undo, and that tap opens nothing new.
    func testEmptyTitleLeavesNothing() {
        ready()
        let before = probe
        time(13, 20).tap()
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        sleep(1); app.typeText("\n")
        sleep(1)
        XCTAssertFalse(field.exists)
        for spot in [away, el("section.s2").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))] {
            time(13, 20).tap()
            XCTAssertTrue(field.waitForExistence(timeout: 3))
            sleep(1); spot.tap()
            sleep(1)
            if !field.exists { continue }
            away.tap()   // a section's header keeps its own tap, and the keyboard stays: this one closes it
            sleep(1)
            XCTAssertFalse(field.exists)
        }
        time(13, 20).tap()
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        el("block.d12").tap()    // a block: selected, the draft gone
        sleep(1)
        XCTAssertFalse(field.exists)
        XCTAssertEqual(probe, before.replacingOccurrences(of: "sel=-", with: "sel=d12"))
    }

    /// Words not confirmed: the first tap elsewhere only closes the keyboard, the second drops them. Nothing is saved.
    func testTapsElsewhereDropTypedWords() {
        ready()
        let before = probe
        time(13, 20).tap()
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        sleep(1); app.typeText("half a thought")
        away.tap()
        sleep(1)
        XCTAssertEqual(field.value as? String, "half a thought")
        away.tap()
        sleep(1)
        XCTAssertFalse(field.exists)
        XCTAssertEqual(probe, before)
    }

    func testHoldAndDragMarksAWindow() {
        ready()
        drag(time(13, 0), to: time(14, 15))
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        XCTAssertEqual(el("draftTime").label, "13:00–14:15")
        sleep(1); app.typeText("call the bank\n")
        sleep(1)
        XCTAssertEqual(added(), "13:00/75", probe)
    }

    /// Upwards; the title's own section and length are understood, a clock time in it is not where it goes.
    func testDragUpAndCuesInTheTitle() {
        ready()
        drag(time(14, 0), to: time(12, 45))
        XCTAssertEqual(el("draftTime").label, "12:45–14:00")
        sleep(1); app.typeText("call the bank 20m #talk\n")
        sleep(1)
        XCTAssertEqual(added(), "12:45/20", probe)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'call the bank, 12:45'")).firstMatch.exists)
    }

    /// The window stays in the column it began in.
    func testWindowKeepsItsDay() {
        launch([], view: "3d")
        ready()
        let x = el("dayHead.1").frame.midX - el("hour.13").frame.maxX, x2 = el("dayHead.2").frame.midX - el("hour.13").frame.maxX
        drag(time(13, 0, dx: x), to: time(14, 0, dx: x2))
        XCTAssertTrue(el("draftTime").label.hasSuffix("13:00–14:00"), el("draftTime").label)
        sleep(1); app.typeText("call the bank\n")
        sleep(1)
        XCTAssertEqual(added(), "d1@13:00/60", probe)
    }

    /// Held at the timeline's top edge the hours scroll, and the window grows with them.
    func testWindowScrollsAtTheEdge() {
        ready()
        let tl = el("timeline").frame
        drag(time(14, 0), to: app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: time(14, 0).screenPoint.x, dy: tl.minY + 10)), end: 3)
        let shown = el("draftTime").label
        XCTAssertTrue(shown.hasSuffix("–14:00"), shown)
        XCTAssertLessThan(shown, "06:00", shown)
    }

    /// Scrolling, a day swipe and a pinch that begin on the empty grid still do that, and make nothing.
    func testScrollSwipeAndPinchMakeNothing() {
        ready()
        let before = probe
        func off() -> Int { Int(el("probe").label.split(separator: " ").first { $0.hasPrefix("off=") }!.dropFirst(4))! }
        let start = off()
        time(13, 0).press(forDuration: 0.02, thenDragTo: time(14, 30))
        sleep(1)
        XCTAssertNotEqual(off(), start)
        el("timeline").swipeLeft()
        sleep(1)
        XCTAssertFalse(probe.contains("d12=15:00/60"), probe)
        el("today").tap()
        sleep(1)
        XCTAssertTrue(probe.contains("d12=15:00/60"), probe)
        let hour = { self.el("hour.13").frame.midY - self.el("hour.12").frame.midY }
        let h = hour()
        el("timeline").pinch(withScale: 1.5, velocity: 1)
        sleep(1)
        XCTAssertGreaterThan(hour(), h + 5)
        app.typeKey("0", modifierFlags: .command)   // the zoom is kept per device: back to 56 pt for the other tests
        sleep(1)
        XCTAssertEqual(hour(), 56, accuracy: 0.5)
        XCTAssertFalse(field.exists)
        let tasks = { (s: String) in s.components(separatedBy: " sel=")[0] }
        XCTAssertEqual(tasks(probe), tasks(before))
        XCTAssertTrue(probe.hasSuffix("undo=0"), probe)
    }

    /// A tap on a calendar event does nothing, as before.
    func testTapOnACalendarEventMakesNothing() {
        app.resetAuthorizationStatus(for: .calendar)
        launch(["-calendars", "YES", "-testEvent", "Docket test event"])
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons
            .matching(NSPredicate(format: "label BEGINSWITH 'Allow Full Access'")).firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 10))
        sleep(1); allow.tap()   // a tap while the prompt still slides in is lost
        ready()
        let event = el("bg.Docket test event")
        XCTAssertTrue(event.waitForExistence(timeout: 10))
        event.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        sleep(1)
        XCTAssertFalse(field.exists)
        time(13, 20).tap()
        XCTAssertTrue(field.waitForExistence(timeout: 3))
    }
}
