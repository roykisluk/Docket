import WidgetKit
import SwiftUI
import DocketCore

// The kind ("Docket") never changes: a widget on the home screen is tied to it.

struct Entry: TimelineEntry { let date: Date; let tasks: [TaskItem]; let note: String? }

struct Provider: TimelineProvider {
    static let cache = URL.cachesDirectory.appendingPathComponent("sync.json")

    func placeholder(in context: Context) -> Entry { Entry(date: .now, tasks: [], note: nil) }
    func getSnapshot(in context: Context, completion: @escaping @Sendable (Entry) -> Void) {
        Task { completion(await load().entries[0]) }
    }
    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<Entry>) -> Void) {
        Task { completion(await load()) }
    }

    /// Fetch every task (the widget keeps no sync state), fall back to the last answer; one entry per block boundary.
    func load() async -> Timeline<Entry> {
        let now = Date.now
        var note: String?
        var data: Data?
        if let url = Server.url, let token = Token.read() {
            var r = URLRequest(url: URL(string: "/api/sync?since=0", relativeTo: url)!)
            r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            r.timeoutInterval = 15
            do {
                let (d, resp) = try await URLSession.shared.data(for: r)
                let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if status == 200 { data = d; try? d.write(to: Self.cache) }
                else { note = "Offline"; Diagnostics.note("GET /api/sync failed", ["status": status]) }
            } catch { note = "Offline"; Diagnostics.note("GET /api/sync failed", error: error) }
        } else { note = "Open Docket to sign in"; Diagnostics.note("no token") }
        if data == nil, let d = try? Data(contentsOf: Self.cache) {
            data = d
            let at = (try? Self.cache.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let at, note == "Offline" { note = "Offline · from \(hhmm(at))" }
        }
        var tasks: [TaskItem] = []
        do { if let data { tasks = try Upcoming.tasks(fromSync: data) } } catch { Diagnostics.note("answer not understood", error: error) }
        let entries = Upcoming.boundaries(tasks, now: now).map { Entry(date: $0, tasks: tasks, note: note) }
        return Timeline(entries: entries, policy: .after(now + 30 * 60))
    }
}

struct EntryView: View {
    @Environment(\.widgetFamily) var family
    let e: Entry
    var body: some View {
        switch family {
        case .systemMedium: MediumWidget(tasks: e.tasks, now: e.date, note: e.note)
        case .accessoryRectangular: LockWidget(tasks: e.tasks, now: e.date, note: e.note)
        default: SmallWidget(tasks: e.tasks, now: e.date, note: e.note)
        }
    }
}

@main struct DocketWidget: Widget {
    init() { Diagnostics.start() }
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Docket", provider: Provider()) { e in
            EntryView(e: e).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Docket")
        .description("Your next block and what is left today.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}
