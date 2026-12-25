import Foundation
import Testing
@testable import DocketCore

/// A `tasks.json` that cannot be read is moved aside, never written over; the copies are cleaned up by age and number.
@MainActor final class DamagedTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    var file: URL { folder.appending(path: "tasks.json") }
    let t0 = Date()
    let bad = Data(#"{"tasks":{"a":{"title":"half a fi"#.utf8)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try? FileManager.default.removeItem(at: folder)
    }
    var names: [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()) ?? [] }
    var kept: [String] { names.filter { $0.contains(".damaged-") } }
    func put(_ name: String, _ d: Data = Data("x".utf8)) throws { try d.write(to: folder.appending(path: name)) }
    func aged(_ days: Double) -> String { Damaged.name(of: file, at: t0.addingTimeInterval(-days * 86400)) }

    @Test func damagedFileIsKeptByteForByteAndTheAppStillSyncs() async throws {
        let s = FakeServer(); await s.edit(B, ["title": .string("from the server")])
        try bad.write(to: file)
        let a = client(s, file: file)
        a.change(A, ["title": .string("new here")]); await a.kick()
        #expect(a.task(B)?.title == "from the server" && a.unsent == 0)
        #expect(kept.count == 1 && names.count == 2)
        #expect(try Data(contentsOf: folder.appending(path: #require(kept.first))) == bad)
        #expect(client(s, file: file).task(A)?.title == "new here")   // the new file reads back
        #expect(kept.count == 1)                                      // and the next launch keeps nothing more
    }

    @Test func aFileThatMayNotBeReadIsKeptToo() throws {
        try bad.write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        client(FakeServer(), file: file).change(A, ["title": .string("t")])
        #expect(kept.count == 1 && names.count == 2)
        let k = try folder.appending(path: #require(kept.first))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: k.path)
        #expect(try Data(contentsOf: k) == bad)
    }

    /// The name is taken for the next seconds, so the move fails while writing would work: the original stays.
    @Test func nothingIsWrittenOverAFileThatCouldNotBeMoved() async throws {
        try bad.write(to: file)
        let t = Date()
        for i in 0..<4 { try FileManager.default.createDirectory(at: folder.appending(path: Damaged.name(of: file, at: t + Double(i))), withIntermediateDirectories: true) }
        let a = client(FakeServer(), file: file)
        a.change(A, ["title": .string("t")]); await a.kick()
        #expect(try Data(contentsOf: file) == bad && a.unsent == 0)   // it syncs, but does not save
        for n in kept { try FileManager.default.removeItem(at: folder.appending(path: n)) }
        a.change(A, ["title": .string("t2")])                         // the next save tries again
        #expect(kept.count == 1)
        #expect(try Data(contentsOf: folder.appending(path: #require(kept.first))) == bad)
        #expect(client(FakeServer(), file: file).task(A)?.title == "t2")
    }

    @Test func repeatedDamageDoesNotPileUp() throws {
        for d in 1...7 { try put(aged(Double(d))) }
        let newest = (1...4).map { aged(Double($0)) }
        try bad.write(to: file)
        _ = client(FakeServer(), file: file)
        #expect(kept.count == Damaged.most)
        #expect(Set(newest).isSubset(of: kept) && !kept.contains(aged(5)))
    }

    @Test func copiesGoAfterThirtyDays() throws {
        let young = aged(29), old = aged(31)
        try put(young); try put(old)
        _ = client(FakeServer(), file: file)
        #expect(names == [young])
    }

    @Test func missingFileMakesNoCopy() {
        _ = client(FakeServer(), file: file)
        #expect(names.isEmpty)
    }

    @Test func otherFilesAreUntouched() throws {
        let old = aged(400)
        let others = ["diagnostics.log", "test-localhost-8788.json", "tasks 2.json", "tasks.damaged-.json", "tasks.damaged-2020.json",
                      "tasks.damaged-2020-01-01T000000Z.json.bak", "tasks.damaged-2020-01-01T00:00:00Z.json", "copy of " + old,
                      "other.damaged-2020-01-01T000000Z.json"]
        for n in others { try put(n) }
        let dir = folder.appending(path: "tasks.damaged-2020-01-01T000000Z.json")   // the pattern, but a folder
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try put(old)
        _ = client(FakeServer(), file: file)
        #expect(names == (others + [dir.lastPathComponent]).sorted())
    }
}
