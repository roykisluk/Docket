import XCTest

/// What the three fields that take cues offer while typing: the add box, a section's own field, a new block's title. Demo
/// data with the sections Paper and Home, clock pinned at 10:00.
final class SuggestTests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        launch()
    }

    func launch(view: String = "day", layout: String = "side") {
        app.terminate()
        app.launchArguments = ["-demo", "YES", "-demoSections", "YES", "-clock", "10:00", "-view", view, "-layout", layout, "-collapsed", ""]
        app.launch()
        XCTAssertTrue(el("probe").waitForExistence(timeout: 10))
        sleep(1)
    }

    func el(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    var probe: String { el("probe").label }
    /// The ID and the state of the task the test added.
    func added() -> (id: String, state: String)? {
        probe.split(separator: " ").map { $0.split(separator: "=", maxSplits: 1) }.first { $0[0].count > 10 }.map { (String($0[0]), String($0[1])) }
    }
    /// The task IDs under a section, in order.
    func under(_ section: String) -> [String] {
        let order = probe.split(separator: " ").first { $0.hasPrefix("order=") }!.dropFirst(6).split(separator: ",").map(String.init)
        return Array(order.drop { $0 != section }.dropFirst().prefix { $0 != "s1" && $0 != "s2" })
    }
    func offered(_ i: Int = 0) -> String { el("suggest.\(i)").label.replacingOccurrences(of: "Suggestion: ", with: "") }
    func value(_ id: String) -> String { el(id).value as? String ?? "" }
    func type(_ s: String, in id: String = "add") {
        if id != "edit.draft" { el(id).tap() }
        sleep(1); app.typeText(s)
        sleep(1)
    }
    func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
    /// A time on the grid.
    func time(_ h: Int, _ m: Int, dx: CGFloat = 60) -> XCUICoordinate {
        let label = el("hour.\(h)").frame
        return app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: label.maxX + dx, dy: label.midY + CGFloat(m) * 56 / 60))
    }

    func testPickATag() {
        type("sort notes #pap")
        XCTAssertEqual(offered(), "#paper")
        shot("add-tag")
        el("suggest.0").tap()
        sleep(1)
        XCTAssertEqual(value("add"), "sort notes #paper ")
        XCTAssertFalse(el("suggest.0").exists)
        app.typeText("tom")   // still typing in the field, and the day is not set yet
        sleep(1)
        XCTAssertEqual(offered(), "tomorrow")
        el("suggest.0").tap()
        sleep(1)
        XCTAssertEqual(value("add"), "sort notes #paper tomorrow ")
        app.typeText("\n")
        sleep(1)
        XCTAssertEqual(added()?.state.count, 10, probe)
        XCTAssertEqual(value("add"), "")
    }

    func testPickASectionPutsTheTaskThere() {
        type("fix the tap @")
        XCTAssertEqual([offered(0), offered(1)], ["@Paper", "@Home"])
        shot("add-section")
        app.typeText("ho")
        sleep(1)
        XCTAssertEqual(offered(), "@Home")
        el("suggest.0").tap()
        sleep(1)
        XCTAssertEqual(value("add"), "fix the tap @Home ")
        app.typeText("\n")
        sleep(1)
        XCTAssertEqual(under("s2").first, added()?.id, probe)
    }

    func testPickAnEarlierTask() {
        type("wri")
        XCTAssertEqual(offered(), "Write intro section 1h #paper @research")
        shot("add-earlier")
        el("suggest.0").tap()
        sleep(1)
        XCTAssertEqual(value("add"), "Write intro section 1h #paper @research")
        XCTAssertNil(added(), "nothing is added yet")
        app.typeText("\n")
        sleep(1)
        XCTAssertEqual(added()?.state, "-", probe)
        XCTAssertTrue(el("task.\(added()!.id)").label.contains("60m"), el("task.\(added()!.id)").label)
    }

    /// Return is never a pick.
    func testReturnAddsTheTextAsTyped() {
        type("sort notes #pap")
        XCTAssertTrue(el("suggest.0").exists)
        app.typeText("\n")
        sleep(1)
        XCTAssertTrue(el("task.\(added()!.id)").label.contains("#pap,") || el("task.\(added()!.id)").label.contains("#pap "), el("task.\(added()!.id)").label)
        XCTAssertFalse(el("suggest.0").exists)
    }

    /// A keyboard's own keys. (Escape is not here: the simulator does not deliver it. `.return` never arrives either, "\n" does.)
    func testKeys() {
        type("x #")
        XCTAssertEqual(offered(), "#paper")
        app.typeText("p")
        sleep(1)
        app.typeKey(.tab, modifierFlags: [])
        sleep(1)
        XCTAssertEqual(value("add"), "x #paper ")
        app.typeText("#")
        sleep(1)
        let second = offered(1)
        app.typeKey(.downArrow, modifierFlags: []); app.typeKey(.downArrow, modifierFlags: [])
        sleep(1)
        shot("keys")
        XCTAssertTrue(el("suggest.1").isSelected)
        app.typeKey("\n", modifierFlags: [])
        sleep(1)
        XCTAssertEqual(value("add"), "x #paper \(second) ")
        XCTAssertNil(added(), "Return on a row picks it, and adds nothing")
        app.typeText("y")
        app.typeKey("\n", modifierFlags: [])
        sleep(1)
        XCTAssertNotNil(added(), probe)
    }

    func testSectionsOwnField() {
        el("sectionMenu.s2").tap(); app.buttons["Add a task"].firstMatch.tap()
        XCTAssertTrue(el("addTo.s2").waitForExistence(timeout: 3))
        type("book", in: "addTo.s2")
        XCTAssertEqual(offered(), "Book dentist 15m")   // it is in Home itself
        shot("section-earlier")
        el("suggest.0").tap()
        sleep(1)
        app.typeText(" #re")
        sleep(1)
        XCTAssertEqual(offered(), "#review")
        el("suggest.0").tap()
        sleep(1)
        XCTAssertEqual(value("addTo.s2"), "Book dentist 15m #review ")
        app.typeText("\n")
        sleep(1)
        XCTAssertEqual(under("s2").first, added()?.id, probe)
    }

    /// The list under the timeline: less room, so fewer rows, none of them cut or under the keyboard.
    func testStackedLayout() {
        launch(layout: "stack")
        type("fix the tap @")
        shot("stacked")
        let panel = el("suggestions").frame, keys = app.keyboards.firstMatch
        if keys.exists { XCTAssertLessThanOrEqual(panel.maxY, keys.frame.minY + 1) }
        XCTAssertFalse(panel.intersects(el("add").frame))
        el("suggest.0").tap()
        sleep(1)
        XCTAssertEqual(value("add"), "fix the tap @Paper ")
    }

    func testNewBlock() {
        time(13, 20).tap()
        XCTAssertTrue(el("edit.draft").waitForExistence(timeout: 3))
        type("sort notes #", in: "edit.draft")
        XCTAssertEqual(offered(), "#paper")
        shot("block-tag")
        for i in 0..<2 { XCTAssertTrue(el("suggest.\(i)").isHittable, "\(i)") }
        XCTAssertFalse(el("suggestions").frame.intersects(el("edit.draft").frame))
        el("suggest.0").tap()
        sleep(1)
        XCTAssertEqual(value("edit.draft"), "sort notes #paper ")
        app.typeText("@ho")
        sleep(1)
        app.typeKey(.downArrow, modifierFlags: []); app.typeKey("\n", modifierFlags: [])   // Return on a row: no line break, no task yet
        sleep(1)
        XCTAssertEqual(value("edit.draft"), "sort notes #paper @Home ")
        app.typeText("\n")
        sleep(1)
        XCTAssertFalse(el("edit.draft").exists)
        XCTAssertEqual(added()?.state, "13:15/30", probe)
        XCTAssertEqual(under("s2").first, "d05", "a block is not a row")
    }

    /// The first and the last column of three days, the first and the last hour: the panel stays on the timeline, beside the title.
    func testNewBlockAtTheEdges() {
        func check(_ name: String, _ open: () -> Void) {
            launch(view: "3d")
            open()
            XCTAssertTrue(el("edit.draft").waitForExistence(timeout: 3), name)
            type("x @", in: "edit.draft")
            shot("edge-\(name)")
            let panel = el("suggestions").frame, line = el("timeline").frame, keys = app.keyboards.firstMatch
            XCTAssertTrue(line.insetBy(dx: -1, dy: -1).contains(panel), "\(name): \(panel) in \(line)")
            XCTAssertFalse(panel.intersects(el("edit.draft").frame), name)
            if keys.exists { XCTAssertLessThanOrEqual(panel.maxY, keys.frame.minY + 1, name) }
            el("suggest.0").tap()
            sleep(1)
            XCTAssertEqual(value("edit.draft"), "x @Paper ", name)
        }
        for i in [0, 2] { check("column\(i)") { time(12, 30, dx: el("dayHead.\(i)").frame.midX - el("hour.12").frame.maxX).tap() } }
        check("first-hour") { for _ in 0..<4 { el("timeline").swipeDown() }; sleep(1); time(0, 5).tap() }
        check("last-hour") { for _ in 0..<6 { el("timeline").swipeUp() }; sleep(1); time(23, 35).tap() }
    }
}
