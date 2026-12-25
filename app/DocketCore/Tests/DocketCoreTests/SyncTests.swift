import Foundation
import Testing
@testable import DocketCore

/// An in-memory copy of src/worker.js: PATCH merges the fields sent (a new id needs a title), GET /api/sync
/// returns rows with a rev above `since`.
actor FakeServer {
    var rows: [String: (task: TaskItem, rev: Int)] = [:]
    var rev = 0
    var up = true
    var token = true
    var bodies: [String] = []
    var onPatch: (@Sendable () async -> Void)?

    func set(up: Bool) { self.up = up }
    func set(token: Bool) { self.token = token }
    func set(onPatch: (@Sendable () async -> Void)?) { self.onPatch = onPatch }
    func reset() { rows = [:]; rev = 0 }

    func handle(_ method: String, _ path: String, _ body: Data?) async throws -> (Int, Data) {
        guard up else { throw URLError(.notConnectedToInternet) }
        guard token else { return (401, Data()) }
        if method == "GET" {
            let since = Int(path.split(separator: "=").last!)!
            let out = rows.values.filter { $0.rev > since }.sorted { $0.rev < $1.rev }.map(\.task)
            return (200, try JSONSerialization.data(withJSONObject: [
                "rev": rev, "tasks": try out.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) }]))
        }
        let id = String(path.split(separator: "/").last!)
        bodies.append(String(decoding: body!, as: UTF8.self))
        if let hook = onPatch { onPatch = nil; await hook() }
        let p = try JSONDecoder().decode(Patch.self, from: body!)
        if p.isEmpty || p.keys.contains(where: { !TaskItem.fields.contains($0) }) { return (400, Data()) }
        if case .string(let t)? = p["title"], t.isEmpty || t.utf16.count > 5000 { return (400, Data()) }
        if case .number(let m)? = p["minutes"], !(5...1440).contains(m) { return (400, Data()) }
        guard let base = rows[id]?.task ?? (p["title"] != nil ? TaskItem(id: id, title: "") : nil) else { return (400, Data()) }
        rev += 1
        rows[id] = (base.applying(p), rev)
        return (200, try JSONEncoder().encode(rows[id]!.task))
    }

    /// Another device's change, straight into the table.
    func edit(_ id: String, _ p: Patch) { rev += 1; rows[id] = ((rows[id]?.task ?? TaskItem(id: id, title: "")).applying(p), rev) }
    func row(_ id: String) -> TaskItem? { rows[id]?.task }
}

@MainActor func client(_ s: FakeServer, file: URL? = nil, at clock: Date = Date()) -> Store {
    let st = Store(file: file, send: { try await s.handle($0, $1, $2) })
    st.autoSync = false
    st.now = { clock }
    return st
}

let A = "00000000-0000-4000-8000-00000000000a", B = "00000000-0000-4000-8000-00000000000b"

@MainActor struct SyncTests {
    @Test func nullIsSentAsNull() throws {
        let body = String(decoding: try JSONEncoder().encode(["start": JSONValue.null] as Patch), as: UTF8.self)
        #expect(body == #"{"start":null}"#)
        let n = String(decoding: try JSONEncoder().encode(["minutes": JSONValue.number(45)] as Patch), as: UTF8.self)
        #expect(n == #"{"minutes":45}"#)
    }

    @Test func decodesServerRows() throws {
        let json = #"{"id":"x","title":"t","notes":"","tags":["a"],"category":null,"done_at":1700000000000,"start":null,"minutes":45,"pos":-2.5,"rev":9,"deleted":1,"cal_dirty":1}"# // cal_dirty: S1 adds it, read-only
        let t = try JSONDecoder().decode(TaskItem.self, from: Data(json.utf8))
        #expect(t.tags == ["a"] && t.doneAt == 1_700_000_000_000 && t.minutes == 45 && t.pos == -2.5 && t.deleted && t.kind == nil)
    }

    @Test func sendsOnlyChangedFieldsAndOtherDeviceSeesThem() async throws {
        let s = FakeServer(), a = client(s), b = client(s)
        a.change(A, ["title": .string("Write intro"), "minutes": .number(45)])
        await a.kick()
        #expect(a.unsent == 0)
        a.change(A, ["start": .null])
        await a.kick()
        #expect(await s.bodies.last == #"{"start":null}"#)
        await b.kick()
        #expect(b.task(A)?.title == "Write intro" && b.task(A)?.minutes == 45)
    }

    @Test func serverRowNeverOverwritesAnUnsentField() async throws {
        let s = FakeServer(), a = client(s)
        a.change(A, ["title": .string("t")]); await a.kick()
        await s.set(up: false)
        a.change(A, ["minutes": .number(60)]); await a.kick()
        #expect(a.unsent == 1 && a.statusLine == "Offline: 1 task not sent yet")
        await s.edit(A, ["minutes": .number(15), "title": .string("renamed elsewhere")])
        await s.set(up: true)
        await a.kick()
        #expect(a.task(A)?.minutes == 60 && a.task(A)?.title == "renamed elsewhere")  // ours sent last; theirs kept
        #expect(await s.row(A)?.minutes == 60)
    }

    @Test func fieldChangedInFlightWaitsItsTurn() async throws {
        let s = FakeServer(), a = client(s)
        a.change(A, ["title": .string("t")]); await a.kick()
        a.change(A, ["minutes": .number(30)])
        await s.set(onPatch: { await MainActor.run { a.change(A, ["minutes": .number(90)]) } })
        await a.kick()
        #expect(a.unsent == 0)
        #expect(await s.row(A)?.minutes == 90 && a.task(A)?.minutes == 90)
    }

    @Test func refusedChangeIsDropped() async throws {
        let s = FakeServer(), a = client(s)
        a.change(A, ["minutes": .number(30)])  // a new id without a title: the server refuses it
        await a.kick()
        #expect(a.unsent == 0 && a.error == nil)
        #expect(a.dropped.count == 1)          // and it says so
    }

    /// The server counts UTF-16 units, as JavaScript does; a cut never splits a letter or an emoji.
    @Test func titlesFitTheServersLimit() async throws {
        #expect(TaskItem.fit("short") == nil)
        #expect(TaskItem.fit(String(repeating: "א", count: 5000)) == nil)
        #expect(TaskItem.fit(String(repeating: "א", count: 5001)) == String(repeating: "א", count: 5000))
        #expect(TaskItem.fit(String(repeating: "x", count: 4999) + "📌") == String(repeating: "x", count: 4999))
        let s = FakeServer(), a = client(s), t = String(repeating: "📌", count: 3000)
        a.change(A, ["title": .string(t)]); await a.kick()
        // The note names the task without filling the line with its title.
        #expect(await s.row(A) == nil && a.dropped.count == 1 && a.dropped[0].count < 120 && a.dropped[0].contains("refused"))
        a.change(A, ["title": .string(TaskItem.fit(t)!)]); await a.kick()
        #expect(await s.row(A)?.title.utf16.count == 5000)
    }

    /// Early versions sent a section with 0 minutes, which the server refuses: it stayed on the device that made
    /// it. The next sync sends it again, with its name and place.
    @Test func aSectionTheServerRefusedIsSentAgain() async throws {
        let s = FakeServer(), b = client(s)
        let a = Store(file: nil, send: { try await s.handle($0, $1, $2) },
                      seed: [TaskItem(id: A, title: "Paper", minutes: 0, pos: 2.5, kind: "section")])
        a.autoSync = false
        await a.kick(); await b.kick()
        #expect(b.task(A)?.isSection == true && b.task(A)?.title == "Paper" && b.task(A)?.pos == 2.5)
        #expect(a.unsent == 0 && a.dropped.isEmpty)
        let n = await s.bodies.count
        await a.kick()
        #expect(await s.bodies.count == n)     // once
    }

    @Test func unauthorizedAsksForTheTokenAndKeepsChanges() async throws {
        let s = FakeServer(), a = client(s)
        await s.set(token: false)
        a.change(A, ["title": .string("t")]); await a.kick()
        #expect(a.needsToken && a.unsent == 1 && a.statusLine == "Token needed")
        await s.set(token: true); await a.kick()
        #expect(!a.needsToken && a.unsent == 0)
    }

    @Test func serverResetRefetchesEverything() async throws {
        let s = FakeServer(), a = client(s)
        for i in 0..<3 { await s.edit("t\(i)", ["title": .string("x")]) }
        await a.kick()
        #expect(a.state.rev == 3)
        await s.reset(); await s.edit(B, ["title": .string("after reset")])
        await a.kick()
        #expect(a.state.rev == 1 && a.task(B)?.title == "after reset")
    }

    @Test func oldChangeYieldsToANewerServerValue() async throws {
        let t0 = Date(), s = FakeServer()
        var clock = t0
        let a = client(s); a.now = { clock }
        a.change(A, ["title": .string("Draft"), "minutes": .number(30)]); await a.kick()
        await s.set(up: false)
        a.change(A, ["minutes": .number(60), "title": .string("Draft v2")]); await a.kick()
        await s.edit(A, ["minutes": .number(15)])            // another device, meanwhile
        clock = t0.addingTimeInterval(11 * 60)
        await s.set(up: true); await a.kick()
        #expect(a.task(A)?.minutes == 15 && a.task(A)?.title == "Draft v2")  // minutes yielded; title (not touched elsewhere) sent
        #expect(await s.row(A)?.title == "Draft v2")
        #expect(a.dropped.count == 1 && a.dropped[0].contains("minutes"))
    }

    @Test func youngChangeStillWins() async throws {
        let t0 = Date(), s = FakeServer()
        var clock = t0
        let a = client(s); a.now = { clock }
        a.change(A, ["title": .string("Draft")]); await a.kick()
        await s.set(up: false)
        a.change(A, ["minutes": .number(60)]); await a.kick()
        await s.edit(A, ["minutes": .number(15)])
        clock = t0.addingTimeInterval(5 * 60)
        await s.set(up: true); await a.kick()
        #expect(await s.row(A)?.minutes == 60 && a.dropped.isEmpty)
    }

    @Test func unsentEditSurvivesARestart() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("docket-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let s = FakeServer()
        await s.set(up: false)
        let a = client(s, file: file)
        a.change(A, ["title": .string("offline task")]); await a.kick()
        let b = client(s, file: file)  // a new launch reads the file
        #expect(b.task(A)?.title == "offline task" && b.unsent == 1)
        await s.set(up: true); await b.kick()
        #expect(await s.row(A)?.title == "offline task" && b.unsent == 0)
    }

    @Test func oldChangeYieldsAfterARestartToo() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("docket-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let t0 = Date(), s = FakeServer()
        await s.edit(A, ["title": .string("in the backlog")])  // start is null
        let a = client(s, file: file, at: t0); await a.kick()
        await s.set(up: false)
        a.change(A, ["start": .string("2099-01-01T07:00:00Z")]); await a.kick()  // placed offline: replaced a null
        await s.edit(A, ["start": .string("2099-02-01T07:00:00Z")])             // scheduled on another device
        let b = client(s, file: file, at: t0.addingTimeInterval(11 * 60))       // relaunch, later
        await s.set(up: true); await b.kick()
        #expect(await s.row(A)?.start == "2099-02-01T07:00:00Z" && b.task(A)?.start == "2099-02-01T07:00:00Z")
        #expect(b.dropped.count == 1)
    }

    @Test func holdDefersTheMerge() async throws {
        let s = FakeServer(), a = client(s)
        await s.edit(A, ["title": .string("from elsewhere")])
        a.hold = true
        await a.kick()
        #expect(a.task(A) == nil)
        a.hold = false
        await a.kick()
        #expect(a.task(A)?.title == "from elsewhere")
    }

    @Test func undoRestoresTheOldValues() async throws {
        let s = FakeServer(), a = client(s)
        a.change(A, ["title": .string("t"), "start": .string("2099-12-17T07:00:00Z")]); await a.kick()
        a.change(A, ["start": .null, "pos": .number(-1)])
        a.undo(); await a.kick()
        #expect(await s.row(A)?.start == "2099-12-17T07:00:00Z" && a.task(A)?.start == "2099-12-17T07:00:00Z")
        #expect(a.undoPatch == nil)
    }

    @Test func undoANewRowDeletesIt() async throws {
        let s = FakeServer(), a = client(s)
        a.change(A, ["title": .string("new"), "start": .string("2026-12-18T07:00:00Z")]); await a.kick()
        a.undo(); await a.kick()
        #expect(await s.row(A)?.deleted == true && a.task(A)?.deleted == true)
    }

    @Test func undoABatchRestoresEveryRow() async throws {
        let s = FakeServer(), a = client(s)
        a.change(A, ["title": .string("a"), "pos": .number(1)]); a.change(B, ["title": .string("b"), "pos": .number(2)])
        a.change([A: ["pos": .number(3)], B: ["pos": .number(4)]])
        a.undo(); await a.kick()
        let ra = await s.row(A), rb = await s.row(B)
        #expect(ra?.pos == 1 && rb?.pos == 2)
    }

    /// The plan's "done when": a hand-made order and a move between sections survive a sync and show the same on two clients.
    @Test func orderAndSectionsMatchOnTwoClients() async throws {
        let s = FakeServer(), a = client(s), b = client(s)
        let ids = ["t1", "t2", "t3"]
        for (n, id) in ids.enumerated() { a.change(id, ["title": .string(id), "pos": .number(Double(n))]) }
        a.change("sec", ["title": .string("Paper"), "kind": .string("section"), "pos": .number(10)])
        await a.kick(); await b.kick()
        a.change(ListGroups.move(["t1"], after: "sec", in: a.tasks))   // into the section
        b.change(ListGroups.move(["t3"], after: nil, in: b.tasks))     // reorder on the other device
        await a.kick(); await b.kick(); await a.kick()
        let shape = { (st: Store) in ListGroups.backlog(st.tasks).map { [$0.header?.id ?? "-"] + $0.items.map(\.id) } }
        #expect(shape(a) == [["-", "t3", "t2"], ["sec", "t1"]])
        #expect(shape(a) == shape(b))
    }

    @Test func rollBackRunsOnlyOnServerRows() async throws {
        let cal = Calendar.current, today = Date()
        let yesterday = cal.date(byAdding: .day, value: -1, to: today)!
        let yesterday9 = TaskItem.timedStart(day: yesterday, minutes: 540)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("docket-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let s = FakeServer()
        await s.edit(A, ["title": .string("missed yesterday"), "start": .string(yesterday9)])
        await s.edit(B, ["title": .string("moved elsewhere"), "start": .string(yesterday9)])
        let stale = client(s, file: file, at: cal.date(byAdding: .hour, value: 12, to: cal.startOfDay(for: yesterday))!)
        await stale.kick()                                    // this device last synced yesterday at noon…
        #expect(stale.unsent == 0 && stale.task(B)?.start == yesterday9)
        let tomorrow = TaskItem.dayString(cal.date(byAdding: .day, value: 1, to: today)!)
        await s.edit(B, ["start": .string(tomorrow)])         // …and B was moved to tomorrow on another device
        await s.set(up: false)
        let a = client(s, file: file, at: today)              // relaunch today, offline: B looks unfinished here
        await a.kick()
        #expect(a.unsent == 0)                                // nothing rolled back from the cached copy
        await s.set(up: true); await a.kick()
        #expect(await s.row(A)?.start == nil && a.task(A)?.start == nil)
        #expect(await s.row(B)?.start == tomorrow && a.task(B)?.start == tomorrow)
    }
}
