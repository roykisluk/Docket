import XCTest

/// The app against a real Worker (`npm run dev`, local D1). Runs only when the runner gets the server:
///   TEST_RUNNER_DOCKET_API=http://localhost:8788 TEST_RUNNER_DOCKET_TOKEN=example-token-change-me xcodebuild … test
/// The test plays "another device" with URLSession: what the app does reaches the server, and the reverse.
final class ServerTests: XCTestCase {
    var api = "", token = ""

    func call(_ method: String, _ path: String, _ body: [String: Any]? = nil) throws -> [String: Any] {
        var r = URLRequest(url: URL(string: api + path)!)
        r.httpMethod = method
        r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        var out: Data?
        let done = expectation(description: path)
        URLSession.shared.dataTask(with: r) { d, _, _ in out = d; done.fulfill() }.resume()
        wait(for: [done], timeout: 10)
        return try JSONSerialization.jsonObject(with: out ?? Data()) as? [String: Any] ?? [:]
    }

    func rows() throws -> [[String: Any]] { try call("GET", "/api/sync?since=0")["tasks"] as? [[String: Any]] ?? [] }

    func testAppAndServerSeeEachOther() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["DOCKET_API"] != nil, "no server given (TEST_RUNNER_DOCKET_API)")
        api = env["DOCKET_API"]!; token = env["DOCKET_TOKEN"] ?? ""
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-api", api, "-token", token, "-clock", "10:00", "-view", "day", "-layout", "side",
                               "-tapPlace", "YES"]
        app.launch()
        let any = { (id: String) in app.descendants(matching: .any)[id].firstMatch }
        XCTAssertTrue(any("add").waitForExistence(timeout: 10))

        // App → server: a task added here, then placed at 22:00 with tap-tap (an hour no other block of these tests uses).
        let mine = "from the app \(UUID().uuidString.prefix(6))"
        any("add").tap(); any("add").typeText(mine + "\n")
        app.typeText("\n")   // Return in the empty field closes the keyboard, else the tap on the time only does that
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", mine)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        row.tap()
        XCTAssertTrue(app.staticTexts["probe"].label.contains("sel=") && !app.staticTexts["probe"].label.contains("sel=-"), "row selected")
        let tl = any("timeline").frame, hour22 = any("hour.22")
        if !hour22.isHittable { any("timeline").swipeUp() }
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: tl.midX, dy: hour22.frame.midY + 10)).tap()
        sleep(3)
        XCTAssertTrue(app.staticTexts["probe"].label.contains("sel=-"), "placed: \(app.staticTexts["probe"].label.suffix(60)) tapped y \(hour22.frame.midY + 10) in \(tl)")
        let sent = try XCTUnwrap(try rows().first { $0["title"] as? String == mine })
        XCTAssertTrue((sent["start"] as? String ?? "").contains("T"), "placed on the server: \(sent)")

        // Server → app: another device adds a task; the app shows it after a sync (coming forward runs one).
        let theirs = "from elsewhere \(UUID().uuidString.prefix(6))"
        _ = try call("PATCH", "/api/tasks/\(UUID().uuidString.lowercased())", ["title": theirs, "notes": "**bold** x"])
        XCUIDevice.shared.press(.home); sleep(1); app.activate()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", theirs)).firstMatch
            .waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["sync"].label.hasPrefix("Synced"), app.staticTexts["sync"].label)
        // A note written elsewhere shows formatted here.
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", theirs)).firstMatch.tap()
        any("notes").tap()
        XCTAssertTrue(any("notesText").waitForExistence(timeout: 3))
        XCTAssertEqual(any("notesText").label, "bold x")
        any("notesDone").tap()
        for r in try rows() where [mine, theirs].contains(r["title"] as? String ?? "") {   // leave the table as found
            _ = try call("DELETE", "/api/tasks/\(r["id"]!)")
        }
    }
}
