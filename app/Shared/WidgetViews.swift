import SwiftUI
import DocketCore

// The widget's views (compiled into the app too, for the `-widgets` gallery). `note` is set when the widget could
// not fetch: it then shows what it last had, or only the note.

/// "11:00".
func hhmm(_ d: Date) -> String { d.formatted(Date.VerbatimFormatStyle(format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)", timeZone: .current, calendar: .current)) }

/// "3 left · until 16:00" (a total in minutes would go stale between two timeline entries).
func leftLine(_ b: [Upcoming.Block], now: Date) -> String {
    "\(b.count) left · until \(hhmm(b.map(\.end).max() ?? now))"
}

/// "Now · until 11:30" or "Next · 11:00".
func whenLine(_ b: Upcoming.Block, now: Date) -> String { b.start <= now ? "Now · until \(hhmm(b.end))" : "Next · \(hhmm(b.start))" }

struct SmallWidget: View {
    let tasks: [TaskItem], now: Date, note: String?
    var body: some View {
        let b = Upcoming.left(tasks, now: now)
        VStack(alignment: .leading, spacing: 4) {
            if let f = b.first {
                Text(whenLine(f, now: now)).font(.caption.weight(.semibold)).foregroundStyle(.tint)
                Text(f.title).font(.headline).lineLimit(3)
                Spacer(minLength: 0)
                Text(leftLine(b, now: now)).font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Docket").font(.caption.weight(.semibold)).foregroundStyle(.tint)
                Text("Nothing left today").font(.headline)
                Spacer(minLength: 0)
            }
            if let note { Text(note).font(.caption2).foregroundStyle(.orange).lineLimit(2) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct MediumWidget: View {
    let tasks: [TaskItem], now: Date, note: String?
    var body: some View {
        let b = Upcoming.left(tasks, now: now)
        VStack(alignment: .leading, spacing: 5) {
            Text(b.isEmpty ? "Nothing left today" : "Today · " + leftLine(b, now: now))
                .font(.caption.weight(.semibold)).foregroundStyle(.tint)
            ForEach(b.prefix(4), id: \.id) { x in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(x.start <= now ? "now" : hhmm(x.start)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .leading)
                    Text(x.title).font(.subheadline.weight(x.id == b.first?.id ? .semibold : .regular)).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let note { Text(note).font(.caption2).foregroundStyle(.orange).lineLimit(1) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Lock screen, rectangular: three short lines.
struct LockWidget: View {
    let tasks: [TaskItem], now: Date, note: String?
    var body: some View {
        let b = Upcoming.left(tasks, now: now)
        VStack(alignment: .leading, spacing: 0) {
            if let f = b.first {
                Text(whenLine(f, now: now)).font(.caption2.weight(.semibold))
                Text(f.title).font(.headline).lineLimit(1)
                Text(note ?? leftLine(b, now: now)).font(.caption2).lineLimit(1)
            } else {
                Text("Docket").font(.caption2.weight(.semibold))
                Text("Nothing left today").font(.headline).lineLimit(1)
                if let note { Text(note).font(.caption2).lineLimit(1) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Under `-widgets YES` (Debug): every widget on the demo tasks, plus the empty and the offline states.
struct WidgetGallery: View {
    let tasks: [TaskItem], now: Date
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                frame(158, 158) { SmallWidget(tasks: tasks, now: now, note: nil) }
                frame(338, 158) { MediumWidget(tasks: tasks, now: now, note: nil) }
                frame(160, 72, padding: 4) { LockWidget(tasks: tasks, now: now, note: nil) }
                frame(158, 158) { SmallWidget(tasks: [], now: now, note: nil) }
                frame(338, 158) { MediumWidget(tasks: tasks, now: now, note: "Offline · from 09:40") }
            }
            .padding()
        }
    }

    /// A widget's frame, with the margins and background the system gives it.
    func frame(_ w: CGFloat, _ h: CGFloat, padding: CGFloat = 16, @ViewBuilder _ content: () -> some View) -> some View {
        content().padding(padding).frame(width: w, height: h).background(.fill.tertiary, in: .rect(cornerRadius: 20))
    }
}
