import XCTest

/// Drag checks on demo data, clock pinned at 10:00 (the timeline opens at 09:00). Debug probe `probe`:
/// `id=HH:MM/minutes` for a block, `id=-` in the list, `id=done`, then `sel=` and `off=` (scroll offset).
/// Demo: d01–d08 in the list (d02, d05: 15 min), d09 05:00, d10 11:00/30, d11 11:15/60, d12 15:00/60.
class DragTests: XCTestCase {
    var app: XCUIApplication!
    var layout: String { "side" }

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-clock", "10:00", "-delay", "350", "-view", "day", "-layout", layout,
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

    /// Screen y of a time on the timeline, from the hour labels (each centred on its line; 56 pt per hour).
    func y(_ h: Int, _ m: Int) -> CGFloat {
        let label = el("hour.\(h)")
        XCTAssertTrue(label.exists, "hour \(h) not on screen")
        return label.frame.midY + CGFloat(m) * 56 / 60
    }
    var timeline: CGRect { el("timeline").frame }

    /// Hold, then drag slowly, then hold at the end so the last position registers.
    func drag(_ from: XCUICoordinate, to: XCUICoordinate, hold: TimeInterval = 0.6, end: TimeInterval = 0.3) {
        from.press(forDuration: hold, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: end)
        sleep(1)
    }

    func testDragInLandsOnAimedSlot() {
        // A lifted task's top sits 7 pt above the finger: aim 7 pt below the 10:15 line.
        drag(centre(el("task.d02")), to: at(timeline.midX, y(10, 15) + 7))
        XCTAssertEqual(state()["d02"], "10:15/15")
        drag(centre(el("task.d05")), to: at(timeline.midX, y(13, 30) + 7))
        XCTAssertEqual(state()["d05"], "13:30/15")
    }

    /// Option held: the task fills the free stretch under the finger, 12:15 (d11 ends) to 15:00 (d12 starts).
    func testOptionDragFillsTheGap() throws {
        XCUIElement.perform(withKeyModifiers: .option) {
            drag(centre(el("task.d05")), to: at(timeline.midX, y(13, 30) + 7))
        }
        XCTAssertEqual(state()["d05"], "12:15/165")
    }

    func testQuickSwipeScrollsAndLiftsNothing() {
        let before = state()
        el("block.d12").swipeDown()    // starts on a block: must scroll, not move it (down: the iPad opens scrolled to the end)
        sleep(1)
        el("task.d03").swipeUp()       // a list row
        sleep(1)
        let after = state()
        for (k, v) in before where k.hasPrefix("d") { XCTAssertEqual(after[k], v, k) }
        XCTAssertNotEqual(after["off"], before["off"], "the timeline did not scroll")
    }

    func testMoveBlock() {
        if layout == "stack" { scrollBlockToMiddle("block.d12") }   // the all-day row shortened the stacked timeline
        let b = el("block.d12")        // 15:00–16:00
        drag(b.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)),
             to: b.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).withOffset(CGVector(dx: 0, dy: 56 * 1.5)))
        XCTAssertEqual(state()["d12"], "16:30/60")
    }

    func testResizeWithGrabber() {
        if layout == "stack" { scrollBlockToMiddle("block.d12") }
        el("block.d12").tap()
        XCTAssertEqual(state()["sel"], "d12")
        let g = el("grabber")
        XCTAssertTrue(g.waitForExistence(timeout: 2))
        drag(centre(g), to: centre(g).withOffset(CGVector(dx: 0, dy: 28)), hold: 0.1)   // +30 min
        XCTAssertEqual(state()["d12"], "15:00/90")
    }

    /// The top grabber moves the start and keeps the end: one step earlier is 30 min longer.
    func testResizeFromTop() {
        if layout == "stack" { scrollBlockToMiddle("block.d12") }
        // The grabber ends 42 pt above the block's top: keep that out of the 48 pt autoscroll band at the timeline's top.
        while el("block.d12").frame.minY < timeline.minY + 110 {
            at(timeline.midX, timeline.midY - 20).press(forDuration: 0.05, thenDragTo: at(timeline.midX, timeline.midY + 20))
            sleep(1)
        }
        el("block.d12").tap()
        let g = el("grabberTop")
        XCTAssertTrue(g.waitForExistence(timeout: 2))
        drag(centre(g), to: centre(g).withOffset(CGVector(dx: 0, dy: -28)), hold: 0.1)   // −30 min
        XCTAssertEqual(state()["d12"], "14:30/90")
    }

    /// A sideways swipe on the timeline moves a day; Today comes back. Off today, d12 shows its stored start.
    func testSwipeDaysAndToday() {
        el("timeline").swipeLeft()
        sleep(1)
        XCTAssertNotEqual(state()["d12"], "15:00/60")
        el("timeline").swipeRight()
        sleep(1)
        XCTAssertEqual(state()["d12"], "15:00/60")
        el("timeline").swipeRight()
        sleep(1)
        XCTAssertNotEqual(state()["d12"], "15:00/60")
        el("today").tap()
        sleep(1)
        XCTAssertEqual(state()["d12"], "15:00/60")
    }

    /// The stacked timeline is short: bring a block away from the bottom edge, where holding autoscrolls.
    func scrollBlockToMiddle(_ id: String) {
        let tl = timeline
        while el(id).frame.maxY > tl.midY + 40 {
            at(tl.midX, tl.midY + 60).press(forDuration: 0.05, thenDragTo: at(tl.midX, tl.midY - 20))
            sleep(1)
        }
    }

    func testDragBlockBackToList() {
        drag(centre(el("block.d10")), to: centre(el("task.d04")))
        XCTAssertEqual(state()["d10"], "-")
    }

    func testBackToListButton() {
        el("block.d12").tap()
        app.buttons["Back to list"].tap()
        sleep(1)
        XCTAssertEqual(state()["d12"], "-")
    }

    func testTapTaskThenTapSlot() {
        el("task.d05").tap()
        XCTAssertEqual(state()["sel"], "d05")
        at(timeline.midX, y(13, 0) + 10).tap()
        sleep(1)
        XCTAssertEqual(state()["d05"], "13:00/15")
        XCTAssertEqual(state()["sel"], "-")
    }

    func testCheckboxStillTaps() {
        el("done.d02").tap()   // d02: still in view under the add box in the stacked layout's short list
        sleep(1)
        XCTAssertEqual(state()["d02"], "done")
    }

    /// 00:00–09:00 is off screen: holding at the timeline's top edge scrolls there, and the task lands up there.
    func testDragToOffscreenHourScrolls() {
        let off = Int(state()["off"]!)!
        drag(centre(el("task.d01")), to: at(timeline.midX, timeline.minY + 12), end: 3)
        let s = state()
        XCTAssertLessThan(Int(s["off"]!)!, off)
        let start = s["d01"]!
        XCTAssertNotEqual(start, "-")
        XCTAssertLessThan(start, "06:00", "landed at \(start)")
    }
}
