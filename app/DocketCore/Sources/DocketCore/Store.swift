import Foundation
import Observation

/// The device's copy of the tasks and the sync with the API (port of `kick()`/`change()` in src/client.js).
/// The server is the truth. A device sends only the fields it changed, one request at a time, in order, then
/// asks for the rows changed since its `rev`. Rows from the server never overwrite a field still unsent here.
@MainActor @Observable public final class Store {
    /// One unsent field: its value, the value it replaced, whether the task is new here, when, and an order number
    /// (so a field changed again while its PATCH is in flight is not taken as sent). `old` is not optional: a nil
    /// optional would come back from the file as "no value", so a replaced `null` would read as a new task.
    public struct Pending: Codable, Equatable, Sendable {
        public var value: JSONValue, old: JSONValue, isNew: Bool, madeAt: Date, seq: Int
    }

    public struct State: Codable, Equatable, Sendable {
        public var tasks: [String: TaskItem] = [:]
        public var rev = 0
        public var pending: [String: [String: Pending]] = [:]
        public var seq = 0
        public init() {}
    }

    /// method, path, JSON body → status, body. Throws when the server cannot be reached.
    public typealias Send = @Sendable (String, String, Data?) async throws -> (Int, Data)

    /// An unsent change older than this, when the device can send again, yields to a newer server value.
    public static let staleAfter: TimeInterval = 600

    public private(set) var state: State
    /// A GET worked in this launch (the roll-back rule and the status line wait for it).
    public private(set) var reached = false
    public private(set) var lastSync: Date?
    public private(set) var error: String?
    public private(set) var needsToken = false
    /// Changes dropped by the old-change rule, for the sync line.
    public private(set) var dropped: [String] = []
    /// One level of undo: the fields' values before the last change (one batch: several rows move together).
    public private(set) var undoPatch: [String: Patch]?
    /// While true (a finger is dragging), server rows are not merged; the sync runs when it turns false.
    public var hold = false { didSet { if !hold && owed { Task { await kick() } } } }
    public var now: () -> Date = Date.init
    /// Each change starts a sync by itself (tests turn this off and call `kick()`).
    @ObservationIgnored public var autoSync = true

    @ObservationIgnored let file: URL?
    @ObservationIgnored public var send: Send?
    @ObservationIgnored var busy = false
    @ObservationIgnored var again = false
    @ObservationIgnored var owed = false
    /// The file is there but could not be read, and is not set aside yet: nothing may write over it.
    @ObservationIgnored private var damaged = false
    // For the log: the request under way, the last failure (offline is noted once, not every 30 s), what a sync moved.
    @ObservationIgnored private var request: StaticString = ""
    @ObservationIgnored private var failure: Int?
    @ObservationIgnored private var moved = (sent: 0, got: 0)

    /// `file` nil: memory only. `send` nil: no network (demo).
    public init(file: URL?, send: Send?, seed: [TaskItem] = []) {
        self.file = file; self.send = send
        state = State()
        for t in seed { state.tasks[t.id] = t }
        guard let file else { return }
        do {
            state = try JSONDecoder().decode(State.self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {   // first launch
        } catch {
            Diagnostics.note("tasks.json not read", error: error)
            damaged = true
            if !clearTheWay(for: file) { Diagnostics.note("damaged tasks.json not kept aside, saving waits") }
        }
        Damaged.clean(file, now: Date())
    }

    public var tasks: Dictionary<String, TaskItem>.Values { state.tasks.values }
    public func task(_ id: String) -> TaskItem? { state.tasks[id] }
    public var unsent: Int { state.pending.count }

    // MARK: changes

    /// Change fields of a task here (a new id creates it: send `title` with it) and queue them for the server.
    public func change(_ id: String, _ p: Patch, undoable: Bool = true) { change([id: p], undoable: undoable) }

    /// Several rows at once, one undo for all of them (undoing a new row deletes it).
    public func change(_ batch: [String: Patch], undoable: Bool = true) {
        if undoable {
            undoPatch = batch.reduce(into: [:]) { u, e in
                if let t = state.tasks[e.key] { u[e.key] = e.value.reduce(into: Patch()) { $0[$1.key] = t[$1.key] } }
                else { u[e.key] = ["deleted": .number(1)] }
            }
            if undoPatch?.isEmpty == true { undoPatch = nil }
        }
        for (id, p) in batch { apply(id, p) }
        save()
        if send != nil && autoSync { Task { await kick() } }
    }

    private func apply(_ id: String, _ p: Patch) {
        let before = state.tasks[id]
        let at = now()
        for (f, v) in p {
            state.seq += 1
            let prev = state.pending[id]?[f]
            state.pending[id, default: [:]][f] = Pending(value: v, old: prev?.old ?? before?[f] ?? .null,
                                                         isNew: prev?.isNew ?? (before == nil), madeAt: at, seq: state.seq)
        }
        state.tasks[id] = (before ?? TaskItem(id: id, title: "")).applying(p)
    }

    public func undo() {
        guard let u = undoPatch else { return }
        undoPatch = nil
        change(u, undoable: false)
    }

    // MARK: sync

    /// Send what is unsent, then fetch what changed. Safe to call any time; a call during a run runs it again.
    public func kick() async {
        guard let send else { return }
        if hold { owed = true; return }
        if busy { again = true; return }
        busy = true; owed = false; moved = (0, 0)
        defer { busy = false; save() }
        do {
            repeat {
                again = false
                if hasStale { try await pull(send) }
                for id in state.pending.keys.sorted() { try await push(id, send) }
                if hold { owed = true; break }
                try await pull(send)
            } while again || !state.pending.isEmpty
            if lastSync == nil || failure != nil || moved.sent + moved.got > 0 {
                Diagnostics.note("sync done", ["sent": moved.sent, "got": moved.got])
            }
            error = nil; needsToken = false; lastSync = now(); failure = nil
        } catch let e as Failure {
            if case .unauthorized = e { needsToken = true }
            error = e.text
            if failure != e.status { Diagnostics.note(request, ["status": e.status]) }
            failure = e.status
        } catch {
            self.error = error.localizedDescription
            let code = (error as NSError).code
            if failure != code { Diagnostics.note(request, error: error) }
            failure = code
        }
    }

    enum Failure: Error {
        case unauthorized, http(Int, String)
        var status: Int { switch self { case .unauthorized: 401; case .http(let c, _): c } }
        var text: String { switch self { case .unauthorized: "token refused"; case .http(let c, let b): "\(c) \(b.prefix(80))" } }
    }

    private func check(_ code: Int, _ data: Data) throws {
        if code == 401 { throw Failure.unauthorized }
        if code != 200 && code != 400 { throw Failure.http(code, String(decoding: data, as: UTF8.self)) }
    }

    private var hasStale: Bool {
        let t = now()
        return state.pending.values.contains { $0.values.contains { t.timeIntervalSince($0.madeAt) > Self.staleAfter } }
    }

    private func push(_ id: String, _ send: Send) async throws {
        guard let sent = state.pending[id], !sent.isEmpty else { state.pending[id] = nil; return }
        let body = try JSONEncoder().encode(sent.mapValues(\.value))
        request = "PATCH /api/tasks failed"
        let (code, data) = try await send("PATCH", "/api/tasks/\(id)", body)
        try check(code, data)
        // Drop the fields that were sent and not changed again meanwhile.
        // shortcut: a 400 drops the change so it cannot block the queue, and says so in the sync line; keep it queued
        // if the client and server rules ever differ on purpose.
        if code == 400 {
            dropped.append("“\((state.tasks[id]?.title ?? id).prefix(40))”: the server refused a change; it is only on this device")
            Diagnostics.note("change refused", id: UUID(uuidString: id), ["status": code, "fields": sent.count])
        } else { moved.sent += 1 }
        for (f, p) in sent where state.pending[id]?[f]?.seq == p.seq { state.pending[id]?[f] = nil }
        if state.pending[id]?.isEmpty == true { state.pending[id] = nil }
        if code == 200, let row = try? JSONDecoder().decode(TaskItem.self, from: data) { merge(row) }
    }

    private func pull(_ send: Send) async throws {
        request = "GET /api/sync failed"
        let (code, data) = try await send("GET", "/api/sync?since=\(state.rev)", nil)
        try check(code, data)
        struct Response: Decodable { var rev: Int; var tasks: [TaskItem] }
        let r = try JSONDecoder().decode(Response.self, from: data)
        if r.rev < state.rev { state.rev = 0; return try await pull(send) }  // the server was reset: fetch everything
        moved.got += r.tasks.count
        let t = now()
        for row in r.tasks {
            // The old-change rule: an unsent field older than `staleAfter` yields if the server's value moved.
            for (f, p) in state.pending[row.id] ?? [:] where t.timeIntervalSince(p.madeAt) > Self.staleAfter {
                if !p.isNew, row[f] != p.old {
                    state.pending[row.id]?[f] = nil
                    dropped.append("“\(row.title.prefix(40))”: an older change to \(f) was dropped; it had changed on another device")
                    Diagnostics.note("older change dropped", id: UUID(uuidString: row.id))
                }
            }
            if state.pending[row.id]?.isEmpty == true { state.pending[row.id] = nil }
            merge(row)
        }
        state.rev = r.rev
        reached = true
        let back = ListGroups.rollBack(state.tasks.values, now: t)
        if !back.isEmpty { change(back, undoable: false) }
        // Sections made by early versions were sent with 0 minutes, which the server refuses, so they are only on the
        // device that made them (0 never comes from the server). Send them again.
        let lost = state.tasks.values.filter { $0.isSection && !$0.deleted && $0.minutes == 0 }
        if !lost.isEmpty {
            change(Dictionary(uniqueKeysWithValues: lost.map { ($0.id, ["title": $0["title"], "kind": $0["kind"], "pos": $0["pos"],
                                                                        "minutes": .number(30)] as Patch) }), undoable: false)
        }
    }

    private func merge(_ row: TaskItem) {
        state.tasks[row.id] = row.applying((state.pending[row.id] ?? [:]).mapValues(\.value))
    }

    public func clearDropped() { dropped = [] }

    /// False while a damaged file is still in its place (tried again at every save).
    private func clearTheWay(for file: URL) -> Bool {
        if damaged, FileManager.default.fileExists(atPath: file.path) {
            guard (try? Damaged.setAside(file, now: Date())) != nil else { return false }
        }
        damaged = false
        return true
    }

    private func save() {
        guard let file, clearTheWay(for: file) else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(state).write(to: file, options: .atomic)
        } catch { Diagnostics.note("tasks.json not saved", error: error) }
    }

    // MARK: status

    /// The sync state in words.
    public var statusLine: String {
        if send == nil { return file == nil ? "Demo data" : "No server set: tasks stay on this device" }
        if needsToken { return "Token needed" }
        let n = unsent
        if let error {
            if !reached && state.tasks.isEmpty { return "Can't reach Docket (\(error)). Trying again every 30 s." }
            return n > 0 ? "Offline: \(n) task\(n == 1 ? "" : "s") not sent yet" : "Offline"
        }
        if !reached { return state.tasks.isEmpty ? "Loading…" : "Syncing…" }
        if n > 0 { return "Sending \(n)…" }
        return lastSync.map { "Synced \($0.formatted(date: .omitted, time: .shortened))" } ?? "Synced"
    }
}
