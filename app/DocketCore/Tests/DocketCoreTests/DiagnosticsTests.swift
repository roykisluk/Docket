import XCTest
@testable import DocketCore

final class DiagnosticsTests: XCTestCase {
  let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)/diagnostics.log")
  override func setUp() { Diagnostics.open(file) }
  override func tearDown() { Diagnostics.open(nil); Diagnostics.flush() }
  var text: String { Diagnostics.flush(); return (try? String(contentsOf: file, encoding: .utf8)) ?? "" }

  func testAnErrorsTextStaysOut() {
    let secret = "Dentist, token abc123, /private/letter.pdf"
    Diagnostics.note("save failed", ["status": 500], error: NSError(domain: "Test", code: 7, userInfo: [
      NSLocalizedDescriptionKey: secret, NSFilePathErrorKey: secret, NSURLErrorFailingURLStringErrorKey: secret]))
    enum Odd: Error { case with(String) }
    Diagnostics.note("odd", error: Odd.with(secret))
    XCTAssertTrue(text.contains(" save failed status=500 error=Test:7\n"), text)
    XCTAssertEqual(text.split(separator: "\n").count, 2)
    for word in ["Dentist", "abc123", "letter"] { XCTAssertFalse(text.contains(word), text) }
  }

  func testOldLinesAreDropped() throws {
    for i in 0..<100 { Diagnostics.append(Data("line \(i)\n".utf8), to: file, cap: 200) }
    let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
    XCTAssertLessThanOrEqual(lines.joined(separator: "\n").utf8.count, 200)
    XCTAssertEqual(lines.last, "line 99")
    XCTAssertTrue(lines.allSatisfy { $0.hasPrefix("line ") }, "a cut line was kept")
  }

  func testCrashFrames() {
    let json = #"{"callStacks":[{"threadAttributed":false,"callStackRootFrames":[{"binaryName":"no"}]},{"threadAttributed":true,"callStackRootFrames":[{"binaryName":"App","offsetIntoBinaryTextSegment":12,"subFrames":[{"binaryName":"UIKit","offsetIntoBinaryTextSegment":34}]}]}]}"#
    XCTAssertEqual(Diagnostics.frames(Data(json.utf8)), "App+0xc UIKit+0x22")
    XCTAssertEqual(Diagnostics.frames(Data("{}".utf8)), "")
  }

  /// What `Store` writes: refused changes, failed requests, files that cannot be read or saved, syncs. Never a task's words.
  @MainActor func testTheStoresLinesHoldNoTaskText() async throws {
    let secret: Patch = ["title": .string("Dentist"), "notes": .string("abc123"), "tags": .strings(["letter"]), "category": .string("clinic")]
    let s = FakeServer(), a = client(s)
    a.change(A, secret); await a.kick()
    a.change(B, secret.merging(["kind": .string("section"), "minutes": .number(0)]) { $1 }); await a.kick()  // refused
    await s.set(up: false); await a.kick(); await a.kick()       // offline: one line, not one per try
    await s.set(up: true); await s.set(token: false); await a.kick()
    await s.set(token: true); await a.kick()
    let folder = file.deletingLastPathComponent(), broken = folder.appending(path: "tasks.json")
    Diagnostics.flush()
    try Data(#"{"title":"Dentist"}"#.utf8).write(to: broken)
    _ = client(s, file: broken)
    client(s, file: file.appending(path: "Dentist/tasks.json")).change(A, secret)  // a folder that cannot be made
    _ = client(s, file: folder.appending(path: "none.json"))     // no file yet: nothing to say

    let lines = text.split(separator: "\n").map { $0.split(separator: " ", maxSplits: 1)[1] }
    XCTAssertEqual(lines.first, "sync done sent=1 got=1")
    XCTAssertEqual(lines.filter { $0 == "change refused id=\(B) status=400 fields=6" }.count, 1, text)
    XCTAssertEqual(lines.filter { $0 == "GET /api/sync failed error=NSURLErrorDomain:-1009" }.count, 1, text)
    XCTAssertEqual(lines.filter { $0 == "GET /api/sync failed status=401" }.count, 1, text)
    XCTAssertEqual(lines.filter { $0.hasPrefix("tasks.json not read error=") }.count, 2, text)  // the broken file, and that folder
    XCTAssertEqual(lines.filter { $0.hasPrefix("tasks.json not saved error=") }.count, 1, text)
    XCTAssertEqual(lines.filter { $0 == "damaged tasks.json kept aside" }.count, 1, text)
    for word in ["Dentist", "abc123", "letter", "clinic", "Bearer", "http"] { XCTAssertFalse(text.contains(word), text) }
  }
}
