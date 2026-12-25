import XCTest

/// Background calendars on the simulator: the app itself adds an event 11:00-12:00 today and tomorrow (`-testEvent`,
/// a simulator-only Debug flag), then the test checks it is drawn and that drops still land through it.
final class CalendarTests: XCTestCase {
    var app: XCUIApplication!
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.resetAuthorizationStatus(for: .calendar)
        app.launchArguments = ["-demo", "YES", "-clock", "10:00", "-delay", "350", "-view", "day", "-layout", "side",
                               "-calendars", "YES", "-testEvent", "Docket test event"]
    }

    func launch(answer: String) {
        app.launch()
        let button = springboard.alerts.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", answer)).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), "no calendar prompt")
        // A tap while the prompt is still sliding in is lost on a busy simulator: tap until it is gone.
        for _ in 0..<5 where button.exists { button.tap(); _ = button.waitForNonExistence(timeout: 2) }
        XCTAssertFalse(button.exists, "calendar prompt still open")
        XCTAssertTrue(app.staticTexts["probe"].waitForExistence(timeout: 10))
        sleep(1)
    }

    func state() -> [String: String] {
        Dictionary(uniqueKeysWithValues: app.staticTexts["probe"].label.split(separator: " ").map {
            let kv = $0.split(separator: "=", maxSplits: 1); return (String(kv[0]), String(kv[1]))
        })
    }
    func el(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    func centre(_ e: XCUIElement) -> XCUICoordinate { e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)) }
    func slot(_ h: Int, _ m: Int) -> XCUICoordinate {
        let x = el("timeline").frame.midX, y = el("hour.\(h)").frame.midY + CGFloat(m) * 56 / 60 + 7
        return app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }
    func drag(_ from: XCUICoordinate, to: XCUICoordinate) {
        from.press(forDuration: 0.6, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(1)
    }

    func testEventShowsBehindBlocksAndDropsLandThroughIt() {
        launch(answer: "Allow Full Access")
        let bg = el("bg.Docket test event")
        XCTAssertTrue(bg.waitForExistence(timeout: 10))
        XCTAssertEqual(bg.frame.minY, el("hour.11").frame.midY, accuracy: 3)
        XCTAssertEqual(bg.frame.maxY, el("hour.12").frame.midY, accuracy: 3)
        XCTAssertFalse(el("calendarsOff").exists)
        XCTAssertTrue(el("capacity").label.hasSuffix("11h left today"), el("capacity").label)   // 12 h to 22:00, less the event
        drag(centre(el("task.d02")), to: slot(11, 15))
        XCTAssertEqual(state()["d02"], "11:15/15")
        // A block at the event's time sits beside it, never over it.
        let b = el("block.d02").frame, e = bg.frame
        XCTAssertTrue(b.maxX <= e.minX + 1 || e.maxX <= b.minX + 1, "block \(b) covers event \(e)")
    }

    func testRefusedAppStillWorks() {
        launch(answer: "Don")   // "Don’t Allow" (curly apostrophe)
        XCTAssertTrue(el("calendarsOff").waitForExistence(timeout: 5))
        XCTAssertFalse(el("bg.Docket test event").exists)
        drag(centre(el("task.d02")), to: slot(11, 15))
        XCTAssertEqual(state()["d02"], "11:15/15")
    }

    /// After a swipe to another day its column stands beside the hour labels, in the grid and in the all-day row. With
    /// calendars on: their events arrive while the days slide in, which once left one of the two 68 pt to the side.
    func testSwipeEndsWithTheColumnInPlace() {
        launch(answer: "Allow Full Access")
        XCTAssertTrue(el("bg.Docket test event").waitForExistence(timeout: 10))
        let x = el("hour.12").frame.maxX + 8
        for i in 0..<8 {
            // Away with the button, back to today with a swipe: forward and backward in turn.
            app.buttons[i % 2 == 0 ? "Back" : "Forward"].firstMatch.tap()
            sleep(1)
            if i % 2 == 0 { el("timeline").swipeLeft() } else { el("timeline").swipeRight() }
            XCTAssertTrue(el("block.d12").waitForExistence(timeout: 5), "swipe \(i)")
            sleep(1)
            XCTAssertEqual(el("block.d12").frame.minX, x, accuracy: 3, "grid, swipe \(i)")
            XCTAssertEqual(el("chip.d13").frame.minX, x, accuracy: 3, "all-day row, swipe \(i)")
        }
    }
}
