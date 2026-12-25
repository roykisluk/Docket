import XCTest

/// The widget's views in the app's `-widgets` gallery, on the demo tasks (blocks 11:00-11:30, 11:15-12:15,
/// 15:00-16:00; 05:00 already over).
final class WidgetTests: XCTestCase {
    func gallery(at clock: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-widgets", "YES", "-clock", clock]
        app.launch()
        return app
    }
    func has(_ app: XCUIApplication, _ text: String, count: Int = 1) {
        let q = app.staticTexts.matching(NSPredicate(format: "label == %@", text))
        XCTAssertTrue(q.firstMatch.waitForExistence(timeout: 10), text)
        XCTAssertEqual(q.count, count, text)
    }

    func testNextBlockAndWhatIsLeft() {
        let app = gallery(at: "10:00")
        has(app, "Next · 11:00", count: 2)                  // small + lock
        has(app, "Advisor meeting prep", count: 4)          // small, both medium, lock
        has(app, "3 left · until 16:00", count: 2)               // small + lock
        has(app, "Today · 3 left · until 16:00", count: 2)       // medium, and medium offline
        has(app, "15:00", count: 2)                         // a row in each medium
        has(app, "Nothing left today")                      // the empty small widget
        has(app, "Offline · from 09:40")
        XCTAssertFalse(app.staticTexts["Early run"].exists) // ended at 05:45
    }

    func testCurrentBlock() {
        let app = gallery(at: "11:20")
        has(app, "Now · until 11:30", count: 2)
        has(app, "3 left · until 16:00", count: 2)
    }

    func testDayOver() {
        let app = gallery(at: "16:00")
        has(app, "Nothing left today", count: 5)            // small, lock, both medium, the empty small
    }
}
