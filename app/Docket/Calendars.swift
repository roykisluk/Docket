import EventKit
import SwiftUI
import DocketCore

/// Every calendar on the device, read-only, as a background behind the blocks. Docket never writes to EventKit
/// (the server writes Blocks over CalDAV); the one exception is the simulator-only test event below.
/// Asked for only in real-data builds, or with `-calendars YES` (so the test runs never meet the prompt).
@MainActor @Observable final class Calendars {
    private(set) var events: [CalEvent] = []
    private(set) var refused = false
    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var range: (Date, Date)?
    @ObservationIgnored private var watching: NSObjectProtocol?
    private let enabled: Bool

    init() {
        let args = UserDefaults.standard
        #if DEBUG
        enabled = args.bool(forKey: "calendars") || (!args.bool(forKey: "demo") && args.string(forKey: "api") == nil)
        #else
        enabled = true
        #endif
    }

    /// Reads the events of `days` (asking for access the first time), and again whenever a calendar changes.
    func show(_ days: [Date], now: Date) async {
        guard enabled, let first = days.first, let last = days.last else { return }
        range = (Calendar.current.startOfDay(for: first),
                 Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: last))!)
        if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
            do { _ = try await store.requestFullAccessToEvents() } catch { Diagnostics.note("calendar access request failed", error: error) }
            store.reset()   // a store made before the grant may see no calendars (first CalendarTests run on a fresh iPad sim)
        }
        let access = EKEventStore.authorizationStatus(for: .event)
        if access != .fullAccess, !refused { Diagnostics.note("calendars refused", ["access": access.rawValue]) }
        refused = access != .fullAccess
        guard !refused else { events = []; return }
        #if DEBUG && targetEnvironment(simulator)
        if let title = UserDefaults.standard.string(forKey: "testEvent") { addTestEvent(title, now: now) }
        #endif
        if watching == nil {
            watching = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.read() }
            }
        }
        read()
    }

    private func read() {
        guard let (a, b) = range, !refused else { return }
        events = store.events(matching: store.predicateForEvents(withStart: a, end: b, calendars: nil)).map { e in
            CalEvent(id: "\(e.eventIdentifier ?? "")@\(e.startDate.timeIntervalSince1970)", title: e.title ?? "",
                     start: e.startDate, end: e.endDate, allDay: e.isAllDay, color: Self.hex(e.calendar.cgColor),
                     externalID: e.calendarItemExternalIdentifier, url: e.url?.absoluteString)
        }
    }

    private static func hex(_ c: CGColor?) -> String {
        guard let c = c?.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil),
              let p = c.components, p.count >= 3 else { return "#888888" }
        return String(format: "#%02X%02X%02X", Int(p[0] * 255), Int(p[1] * 255), Int(p[2] * 255))
    }

    #if DEBUG && targetEnvironment(simulator)
    /// `-testEvent <title>`: an event 11:00-12:00 today and tomorrow in the simulator's default calendar (the UI test's fixture).
    private func addTestEvent(_ title: String, now: Date) {
        let d0 = Calendar.current.startOfDay(for: now)
        let old = store.events(matching: store.predicateForEvents(withStart: d0.addingTimeInterval(-86400), end: d0.addingTimeInterval(2 * 86400), calendars: nil))
        for e in old where e.title == title { try? store.remove(e, span: .thisEvent) }
        guard let cal = store.defaultCalendarForNewEvents else { return }
        for h in [11.0, 35] {
            let e = EKEvent(eventStore: store)
            (e.title, e.calendar, e.startDate, e.endDate) = (title, cal, d0.addingTimeInterval(h * 3600), d0.addingTimeInterval((h + 1) * 3600))
            try? store.save(e, span: .thisEvent)
        }
    }
    #endif
}

extension Color {
    init(hex: String) {
        let v = Int(hex.dropFirst(), radix: 16) ?? 0x888888
        self.init(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
}
