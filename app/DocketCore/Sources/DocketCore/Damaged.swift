import Foundation

/// A data file that cannot be read is moved aside under a dated name in its own folder
/// (`tasks.damaged-2026-12-24T053000Z.json`) before a save can write over it. Kept 30 days, at most 5.
enum Damaged {
    static let days = 30, most = 5
    private static let stamp = Date.ISO8601FormatStyle(timeSeparator: .omitted, timeZone: .gmt)

    /// Moved, not copied: no disk space needed, and the same damage cannot be kept twice. Throws when the name is taken.
    static func setAside(_ file: URL, now: Date) throws {
        try FileManager.default.moveItem(at: file, to: file.deletingLastPathComponent().appending(path: name(of: file, at: now)))
        Diagnostics.note("damaged tasks.json kept aside")
    }

    /// Deletes what is too old or too many. Only regular files with exactly this name pattern.
    static func clean(_ file: URL, now: Date) {
        let fm = FileManager.default
        let all = (try? fm.contentsOfDirectory(at: file.deletingLastPathComponent(), includingPropertiesForKeys: [.isRegularFileKey])) ?? []
        let ours = all.compactMap { u in date(u.lastPathComponent, of: file).map { (url: u, date: $0) } }
            .filter { (try? $0.url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
            .sorted { $0.date > $1.date }
        for (i, f) in ours.enumerated() where i >= most || now.timeIntervalSince(f.date) > Double(days) * 86400 {
            do { try fm.removeItem(at: f.url); Diagnostics.note("old damaged tasks.json deleted") }
            catch { Diagnostics.note("old damaged tasks.json not deleted", error: error) }
        }
    }

    static func name(of file: URL, at d: Date) -> String {
        "\(file.deletingPathExtension().lastPathComponent).damaged-\(d.formatted(stamp)).json"
    }

    /// The date in a name this file wrote; nil for every other name.
    private static func date(_ s: String, of file: URL) -> Date? {
        guard let from = s.range(of: ".damaged-")?.upperBound, s.hasSuffix(".json"),
              let d = try? stamp.parse(String(s[from...].dropLast(5))), name(of: file, at: d) == s else { return nil }
        return d
    }
}
