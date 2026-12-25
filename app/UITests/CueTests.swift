import XCTest

/// Cues and notes on demo data, clock pinned at 10:00: cues in the add box, notes, the filter, keyboard shortcuts.
final class CueTests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-clock", "10:00", "-view", "day", "-layout", "side"]
        app.launch()
        XCTAssertTrue(any("add").waitForExistence(timeout: 10))
    }

    func any(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    func state() -> [String: String] {
        Dictionary(uniqueKeysWithValues: app.staticTexts["probe"].label.split(separator: " ").map {
            let kv = $0.split(separator: "=", maxSplits: 1); return (String(kv[0]), String(kv[1]))
        })
    }
    /// The probe entry of the one task the test added (demo ids are d01…d13).
    func added() -> String? {
        state().first { k, _ in k.count > 10 }?.value
    }

    /// The "Added · …" toast's text ("" when none).
    func toast() -> String {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Added · '")).firstMatch.label
    }

    func testCueLinePlacesTheBlock() {
        any("add").tap(); any("add").typeText("write intro tmrw 9 30m #paper @research")
        XCTAssertTrue(any("cues").waitForExistence(timeout: 3))
        for s in ["09:00", "30m", "#paper", "@research"] { XCTAssertTrue(any("cues").label.contains(s), s) }
        any("add").typeText("\n")
        sleep(1)
        // The timeline stays on today; a toast says where the task went.
        XCTAssertTrue(added()?.contains("T") == true, app.staticTexts["probe"].label)   // raw start: tomorrow is not shown
        XCTAssertTrue(toast().hasSuffix(" 09:00"), toast())
        XCTAssertEqual(state()["d10"], "11:00/30")   // today's blocks still shown
        XCTAssertFalse(any("cues").exists)
    }

    /// "tod 13-15": a start and a length.
    func testHourRange() {
        any("add").tap(); any("add").typeText("write tod 13-15\n")
        sleep(1)
        XCTAssertEqual(added(), "13:00/120", app.staticTexts["probe"].label)
    }

    func testAddedToastUndoRemovesIt() {
        any("add").tap(); any("add").typeText("call bank tmrw 14\n")
        XCTAssertTrue(any("undo").waitForExistence(timeout: 2))
        any("undo").tap()
        sleep(1)
        XCTAssertNil(added(), app.staticTexts["probe"].label)
    }

    /// Enter leaves the cursor in the box: the second task is typed with no tap.
    func testAddBoxKeepsFocus() {
        any("add").tap(); any("add").typeText("first one\n")
        any("add").typeText("second one\n")
        sleep(1)
        let titles = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'second one'"))
        XCTAssertTrue(titles.firstMatch.exists)
    }

    func testDayOnlyCueGoesToTheAllDayRow() {
        any("add").tap(); any("add").typeText("read chapter tmrw\n")
        sleep(1)
        XCTAssertEqual(added()?.count, 10, app.staticTexts["probe"].label)   // YYYY-MM-DD, not shown: the timeline stays on today
        XCTAssertFalse(toast().isEmpty)
    }

    func testNotesShowFormatted() {
        any("task.d01").tap()
        any("notes").tap()
        let shown = any("notesText")
        XCTAssertTrue(shown.waitForExistence(timeout: 3))
        XCTAssertTrue(shown.label.contains("the gap"))
        XCTAssertFalse(shown.label.contains("**"))   // markdown drawn, not shown raw
        any("notesMode").tap()
        let editor = any("notesEditor")
        XCTAssertTrue(editor.waitForExistence(timeout: 3))
        sleep(1); app.typeText(" Then **done**")   // Edit puts the cursor at the end
        any("notesDone").tap()
        sleep(1)
        any("notes").tap()
        XCTAssertTrue(any("notesText").waitForExistence(timeout: 3))
        XCTAssertTrue(any("notesText").label.hasSuffix("Then done"), any("notesText").label)
        any("notesDone").tap()
    }

    /// An empty note opens in the editor and stays there while typing (it flipped to preview on the first letter).
    func testTypingIntoAnEmptyNote() {
        any("task.d02").tap()
        any("notes").tap()
        XCTAssertTrue(any("notesEditor").waitForExistence(timeout: 3))
        sleep(1); app.typeText("**Bold** start")
        any("notesDone").tap()
        sleep(1)
        any("notes").tap()
        XCTAssertTrue(any("notesText").waitForExistence(timeout: 3))
        XCTAssertEqual(any("notesText").label, "Bold start")
        any("notesDone").tap()
    }

    func testFilterShowsOneLabel() {
        if any("filter").label != "Filter" { any("filter").tap(); app.buttons["All tasks"].firstMatch.tap(); sleep(1) }  // kept per device
        XCTAssertTrue(any("task.d02").exists)
        any("filter").tap()
        app.buttons["#paper"].firstMatch.tap()
        sleep(1)
        XCTAssertTrue(any("task.d01").exists)
        XCTAssertTrue(any("task.d06").exists)
        XCTAssertFalse(any("task.d02").exists)
        any("filter").tap()
        app.buttons["All tasks"].firstMatch.tap()
        sleep(1)
        XCTAssertTrue(any("task.d02").exists)
    }

    /// The ? button opens the cheatsheet, its ✕ closes it. While typing on a phone the button makes room.
    /// (⌘? and Esc: not here, the simulator does not deliver them. On the Mac ⌘? is in the Help menu.)
    func testCheatsheet() {
        any("help").tap()
        XCTAssertTrue(app.staticTexts["fri 9-12"].waitForExistence(timeout: 3))
        any("closeHelp").tap()
        XCTAssertTrue(app.staticTexts["fri 9-12"].waitForNonExistence(timeout: 3))
        any("add").tap(); any("add").typeText("x")
        if app.frame.width < 500 { XCTAssertFalse(any("help").exists) }
    }

    func testKeyboardShortcuts() {
        // `-view` as a launch argument pins the setting (the argument domain wins), so ⌘1/⌘2 could not change it.
        app.terminate()
        app.launchArguments = ["-demo", "YES", "-clock", "10:00", "-layout", "side"]
        app.launch()
        XCTAssertTrue(any("add").waitForExistence(timeout: 10))
        app.typeKey("1", modifierFlags: .command)
        sleep(1)
        app.typeKey("]", modifierFlags: .command)
        sleep(1)
        XCTAssertTrue(state()["d12"]?.hasPrefix("20") == true, app.staticTexts["probe"].label)   // tomorrow: today's block is not shown (raw start)
        app.typeKey("t", modifierFlags: .command)
        sleep(1)
        XCTAssertEqual(state()["d12"], "15:00/60")
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(any("dayHead.2").waitForExistence(timeout: 3))
        app.typeKey("1", modifierFlags: .command)
        sleep(1)
        XCTAssertFalse(any("dayHead.2").exists)
        app.typeKey("n", modifierFlags: .command)
        sleep(1)
        app.typeText("from the keyboard\n")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'from the keyboard'")).firstMatch
            .waitForExistence(timeout: 3))
    }
}
