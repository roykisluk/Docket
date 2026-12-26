import SwiftUI
import DocketCore

/// What can be typed, pressed and swiped, on one screen: a popover on the Mac and iPad, a sheet on the iPhone. Only
/// what works on this device is listed. The cues come from the parser, whose tests check each line.
struct Cheatsheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    private let phone = UIDevice.current.userInterfaceIdiom == .phone, mac = ProcessInfo.processInfo.isMacCatalystApp

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Cheatsheet").font(.headline)
                    Spacer()
                    Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 32, height: 32).contentShape(.rect) }
                        .buttonStyle(.plain).keyboardShortcut(.cancelAction)
                        .accessibilityLabel("Close").accessibilityIdentifier("closeHelp")
                }
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 5) {
                    part("Adding a task", CueParser.examples.map { ($0.cue, $0.meaning) })
                    part("Tasks", tasks)
                    if !mac { part("Swipes", [("Row, right", "Done"), ("Row, left", "To today, or delete"), ("Timeline", "Other days")]) }
                    if !phone { part("Keyboard", keys) }
                }
            }
            .padding(16)
        }
        .frame(idealWidth: 400)
        .presentationBackground(Color(uiColor: .secondarySystemBackground))   // the timeline's colours shone through the text
    }

    private var tasks: [(String, String)] {
        [("#  or  @", "Lists your tags, or your sections and categories"),
         ("First letters", "Lists earlier tasks that begin so"),
         (phone ? "Tap a title" : "Click a title", "Type in it"),
         (phone ? "Tap a time" : "Click a time", phone ? "New task there; hold and drag for its length" : "New task there; drag for its length")]
            + (phone ? [] : [("Shift+click", "Select a range"), ("⌘+click", "Add or remove one")])
            + [("Select button", "Pick several, then one Done or Delete"), ("Section, ⋯", "Add a task inside it")]
            + (phone ? [] : [("Option+drag", "Fill the free time there")])
    }
    private let keys = [("⌘N", "New task"), ("Tab  ↓  Esc", "Take, choose or hide a suggestion"), ("⌘T", "Today"), ("⌘[  ⌘]", "Earlier, later"), ("⌘1  ⌘2  ⌘3", "1, 3 or 7 days"),
                        ("⌘+  ⌘−  ⌘0", "Zoom the hours"), ("⌘Z", "Undo"), ("⌘?", "This sheet")]

    @ViewBuilder private func part(_ title: String, _ lines: [(String, String)]) -> some View {
        Text(title).font(.subheadline.weight(.semibold)).padding(.top, 8).accessibilityAddTraits(.isHeader)
        ForEach(lines.indices, id: \.self) { i in
            let what = Text(lines[i].0).font(.callout.weight(.medium)).foregroundStyle(Color.accentColor)
            let does = Text(lines[i].1).font(.callout)
            // Very large text: one under the other, two columns would break words.
            if size.isAccessibilitySize { VStack(alignment: .leading) { what; does } }
            else { GridRow { what.fixedSize(); does.fixedSize(horizontal: false, vertical: true) } }
        }
    }
}
