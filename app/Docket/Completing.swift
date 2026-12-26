import SwiftUI
import DocketCore

/// On a field that takes cues: what `Suggest` offers for it, a panel over whatever is below, so nothing moves, or above the
/// field where the keyboard or the edge leaves more room. Return adds the text as typed, unless an arrow key moved onto a row.
struct Completing: ViewModifier {
    let board: Board
    @Binding var text: String
    let typing: FocusState<Bool>.Binding
    let visible: CGRect                    // the list or timeline as it shows on the screen, in "board"
    var inside: String?                    // the section whose own add field this is
    var dated = false                      // a new block on the timeline: its day is chosen
    var cancel: (() -> Void)?              // Escape with no panel open
    let submit: () -> Void                 // Return, not on a row
    @State private var at: Int?            // the row the arrow keys are on
    @State private var quiet: String?      // no panel for this text: Escape was pressed, or it was just picked
    @State private var frame = CGRect.zero
    @ScaledMetric private var row: CGFloat = ProcessInfo.processInfo.isMacCatalystApp ? 30 : 44

    func body(content: Content) -> some View {
        let all = typing.wrappedValue && text != quiet ? Suggest.items(for: text, in: board.store.tasks, inside: inside, dated: dated, now: board.now) : []
        let below = visible.maxY - frame.maxY - 8, above = frame.minY - visible.minY - 8
        let up = below < row * CGFloat(all.count) && above > below
        let items = all.prefix(max(1, Int((up ? above : below) / row)))
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("board")) } action: { frame = $0 }
            .overlay(alignment: .topLeading) {
                if !items.isEmpty { panel(Array(items)).offset(y: up ? -row * CGFloat(items.count) - 4 : frame.height + 4) }
            }
            // Escape: a key command, so it comes before any key press. One button for both its jobs.
            .background {
                if !items.isEmpty || cancel != nil {
                    Button("Cancel") { if items.isEmpty { cancel?() } else { quiet = text } }
                        .keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .onKeyPress(keys: [.tab, .escape, .downArrow, .upArrow]) { press in
                guard !items.isEmpty, press.modifiers.isEmpty else { return .ignored }
                switch press.key {
                case .tab: pick(items[at ?? 0])
                case .escape: quiet = text
                case .downArrow: at = min((at ?? -1) + 1, items.count - 1)
                default: guard let i = at else { return .ignored }; at = i > 0 ? i - 1 : nil
                }
                return .handled
            }
            // Not a key press: a field that wraps submits even when the press was taken.
            .onSubmit { if let at, at < items.count { pick(items[at]); typing.wrappedValue = true } else { submit() } }
            .onChange(of: text) { at = nil }
            .zIndex(1)   // over the rows after it
    }

    private func pick(_ s: Suggest.Item) { text = s.text; quiet = s.text }

    private func panel(_ items: [Suggest.Item]) -> some View {
        // As wide as the field, but a narrow block gets room for words; then moved in from the edge.
        let w = min(max(frame.width - 16, 220), visible.width - 16)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(items.indices, id: \.self) { i in
                Button { pick(items[i]) } label: {
                    Text(items[i].label).font(.subheadline).lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.leading)
                        .foregroundStyle("#@".contains(items[i].label.first!) ? hue(items[i].label) : .primary)
                        .padding(.horizontal, 10).frame(width: w, height: row, alignment: .leading)
                        .background(at == i ? Color.accentColor.opacity(0.18) : .clear)
                        .overlay(alignment: .top) { if i > 0 { Divider() } }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Suggestion: \(items[i].label)").accessibilityIdentifier("suggest.\(i)")
                .accessibilityAddTraits(at == i ? .isSelected : [])
            }
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 10))
        .clipShape(.rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator) }
        .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
        .fixedSize()
        .offset(x: min(max(8, visible.minX + 8 - frame.minX), visible.maxX - 8 - w - frame.minX))
        .accessibilityElement(children: .contain).accessibilityIdentifier("suggestions")
    }
}
