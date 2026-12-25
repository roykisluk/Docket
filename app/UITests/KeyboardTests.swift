import XCTest

/// The keyboard closes on Return in an empty field, on a tap in empty space and when the list scrolls; such a tap does
/// nothing else, and taps on rows, buttons, blocks and other fields keep working. Demo data, clock pinned at 10:00.
final class KeyboardTests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-demoSections", "YES", "-clock", "10:00", "-view", "3d", "-layout", "side",
                               "-tapPlace", "YES", "-collapsed", "s2"]   // Home shut: empty space under it
        app.launch()
        XCTAssertTrue(el("probe").waitForExistence(timeout: 10))
        sleep(1)
    }

    func el(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    /// The state without the scroll offset, which the keyboard changes.
    var probe: String { el("probe").label.split(separator: " ").filter { !$0.hasPrefix("off=") }.joined(separator: " ") }
    /// Is a text field being typed in.
    var typing: Bool { app.descendants(matching: .any).matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch.exists }
    /// 10:20 in the first column: empty in the demo, above the keyboard.
    var emptyTime: XCUICoordinate {
        el("hour.10").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 40, dy: 20))
    }
    func openAdd(_ text: String = "") {
        el("add").tap()
        XCTAssertTrue(typing)
        if !text.isEmpty { el("add").typeText(text) }
        sleep(1)
    }

    func testReturnOnAnEmptyFieldCloses() {
        openAdd("first one\n")
        XCTAssertTrue(typing, "stays open for the next task")
        app.typeText("\n")
        sleep(1)
        XCTAssertFalse(typing)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
    }

    /// Each tap closes the keyboard, keeps the text and changes nothing else.
    func testTapOnEmptySpaceOnlyCloses() {
        el("task.d02").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()   // selected: a tap on a time would place it
        sleep(1)
        XCTAssertTrue(probe.contains("sel=d02"), probe)
        let before = probe
        let list = el("section.s2").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1)).withOffset(CGVector(dx: 0, dy: 80))
        let header = el("sync").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))   // plain text; a tap within a few points of a button is the button's
        for (name, spot) in [("grid", { self.emptyTime }), ("all-day row", { self.el("allDay.1").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)) }),
                             ("list", { list }), ("header", { header })] {
            openAdd()
            app.typeText("x")
            spot().tap()
            sleep(1)
            XCTAssertFalse(typing, name)
            XCTAssertEqual(probe, before, name)
        }
        XCTAssertEqual(el("add").value as? String, "xxxx")
    }

    func testScrollingTheListCloses() {
        openAdd("half a thought")
        let row = el("task.d02")
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.02, thenDragTo: el("add").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        sleep(1)
        XCTAssertFalse(typing)
        XCTAssertEqual(el("add").value as? String, "half a thought")
    }

    /// With the keyboard open, one tap still ticks, selects, changes the view and moves to another field.
    func testOtherTapsStillWork() {
        openAdd("draft")
        el("done.d01").tap()
        sleep(1)
        XCTAssertTrue(probe.contains("d01=done"), probe)
        el("block.d10").tap()
        sleep(1)
        XCTAssertTrue(probe.contains("sel=d10"), probe)
        el("title").tap()
        app.typeText("!")
        XCTAssertTrue((el("title").value as? String ?? "").contains("!"), "the bar's title takes the typing")
        XCTAssertEqual(el("add").value as? String, "draft")
        app.segmentedControls.firstMatch.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(el("sectionMenu.s1").exists)
        el("today").tap()
        sleep(1)
        XCTAssertTrue(probe.contains("d12=15:00/60"), probe)
    }

    /// The header's own tap does not eat a button's quick second tap.
    func testQuickTapsOnForwardBothCount() {
        app.terminate()
        app.launchArguments = app.launchArguments.map { $0 == "3d" ? "day" : $0 }
        app.launch()
        XCTAssertTrue(el("probe").waitForExistence(timeout: 10))
        app.buttons["Forward"].firstMatch.doubleTap()
        sleep(1)
        app.buttons["Back"].firstMatch.tap()
        sleep(1)
        XCTAssertFalse(probe.contains("d12=15:00/60"), "still tomorrow")
        app.buttons["Back"].firstMatch.tap()
        sleep(1)
        XCTAssertTrue(probe.contains("d12=15:00/60"), probe)
    }

    /// A row's title open for typing: a tap on empty space saves it and does nothing else.
    func testTapAwaySavesARowsTitle() {
        app.terminate()
        app.launchArguments = app.launchArguments.map { $0 == "-tapPlace" ? "-noTapPlace" : $0 }   // with it a tap on a title only selects
        app.launch()
        XCTAssertTrue(el("task.d02").waitForExistence(timeout: 10))
        el("task.d02").coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 20, dy: 14)).tap()
        XCTAssertTrue(el("edit.d02").waitForExistence(timeout: 3))
        sleep(1); app.typeText(" now")
        emptyTime.tap()
        sleep(1)
        XCTAssertFalse(typing)
        XCTAssertTrue(el("task.d02").label.contains(" now"), el("task.d02").label)
        XCTAssertTrue(probe.contains("d02=- "), probe)   // not placed at the time tapped
    }
}
