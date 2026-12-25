import XCTest

/// 3 days view and the all-day row, on demo data, clock pinned at 10:00. Probe forms (see BoardView): `HH:MM/m` in the
/// first column, `dN@HH:MM/m` in column N, `allN` in column N's all-day row. Demo d13 is dated today with no time.
final class WeekTests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-clock", "10:00", "-delay", "350", "-view", "3d", "-layout", "side",
                                "-tapPlace", "YES"]
        app.launch()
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
    func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }
    func y(_ h: Int, _ m: Int) -> CGFloat { el("hour.\(h)").frame.midY + CGFloat(m) * 56 / 60 }
    /// Middle of day column `i`, from its date label.
    func col(_ i: Int) -> CGFloat { el("dayHead.\(i)").frame.midX }
    func drag(_ from: XCUICoordinate, to: XCUICoordinate, hold: TimeInterval = 0.6) {
        from.press(forDuration: hold, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(1)
    }

    func testThreeColumnsWithDates() {
        for i in 0..<3 { XCTAssertTrue(el("dayHead.\(i)").exists, "column \(i)") }
        XCTAssertFalse(el("dayHead.3").exists)
        XCTAssertEqual(state()["d13"], "all0")
        XCTAssertEqual(state()["d12"], "15:00/60")
    }

    func testDragIntoSecondDay() {
        drag(centre(el("task.d02")), to: at(col(1), y(10, 15) + 7))
        XCTAssertEqual(state()["d02"], "d1@10:15/15")
    }

    func testListRowToAllDayRow() {
        drag(centre(el("task.d05")), to: centre(el("allDay.2")))
        XCTAssertEqual(state()["d05"], "all2")
    }

    func testChipToTimeThenBackToList() {
        drag(centre(el("chip.d13")), to: at(col(0), y(13, 0) + 7))
        XCTAssertEqual(state()["d13"], "13:00/15")
        drag(centre(el("block.d13")), to: centre(el("allDay.1")))
        XCTAssertEqual(state()["d13"], "all1")
        drag(centre(el("chip.d13")), to: centre(el("task.d04")))
        XCTAssertEqual(state()["d13"], "-")
    }

    /// A block in the third column moves and resizes from its own start (not from the first column's).
    func testMoveAndResizeInThirdColumn() {
        let b = el("block.d12")   // 15:00–16:00, first column
        let from = b.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        drag(from, to: at(col(2), from.screenPoint.y))
        XCTAssertEqual(state()["d12"], "d2@15:00/60")
        el("block.d12").tap()
        let g = el("grabber")
        XCTAssertTrue(g.waitForExistence(timeout: 2))
        drag(centre(g), to: centre(g).withOffset(CGVector(dx: 0, dy: 28)), hold: 0.1)   // +30 min
        XCTAssertEqual(state()["d12"], "d2@15:00/90")
    }

    /// Week: 7 columns where there is room (iPad), 3 on a phone-width screen.
    func testWeekColumns() {
        app.terminate()
        app.launchArguments[app.launchArguments.firstIndex(of: "3d")!] = "week"
        app.launch()
        XCTAssertTrue(el("dayHead.2").waitForExistence(timeout: 10))
        XCTAssertEqual(el("dayHead.6").exists, UIDevice.current.userInterfaceIdiom == .pad)
        XCTAssertFalse(el("dayHead.7").exists)
    }

    func testTapTaskThenTapAllDay() {
        el("task.d05").tap()
        el("allDay.1").tap()
        sleep(1)
        XCTAssertEqual(state()["d05"], "all1")
    }
}
