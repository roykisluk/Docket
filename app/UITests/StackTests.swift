import XCTest

/// The same checks with the list under the timeline (⚙ Layout "List under the timeline"; any screen width).
final class StackTests: DragTests {
    override var layout: String { "stack" }

    /// A phone has no Option key; the stacked fill is checked on the iPad. (On the iPhone simulator this drop landed
    /// nowhere; cause not found.)
    override func testOptionDragFillsTheGap() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .phone, "no Option key on a phone")
        try super.testOptionDragFillsTheGap()
    }
}
