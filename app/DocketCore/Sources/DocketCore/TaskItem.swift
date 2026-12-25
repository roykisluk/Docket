import Foundation

/// One JSON value of a PATCH body. A body is `[field: JSONValue]` and must be able to say `"start": null`
/// (synthesized Codable leaves nil optionals out, so back-to-list would send `{}`).
public enum JSONValue: Codable, Equatable, Sendable {
    case null, number(Double), string(String), strings([String])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else { self = .strings(try c.decode([String].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .number(let n): if n == n.rounded(), abs(n) < 9e15 { try c.encode(Int64(n)) } else { try c.encode(n) }
        case .string(let s): try c.encode(s)
        case .strings(let a): try c.encode(a)
        }
    }

    public static func of(_ s: String?) -> JSONValue { s.map { .string($0) } ?? .null }
    var string: String? { if case .string(let s) = self { s } else { nil } }
    var number: Double? { if case .number(let n) = self { n } else { nil } }
}

public typealias Patch = [String: JSONValue]

/// One row of `tasks` in the API's shape (`schema.sql`). `start`: nil = backlog, `YYYY-MM-DD` = that local day,
/// `YYYY-MM-DDTHH:MM:SSZ` (UTC) = a timed block. `kind == "section"`: a backlog section header (title = name).
public struct TaskItem: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var notes: String
    public var tags: [String]
    public var category: String?
    public var doneAt: Int64?
    public var start: String?
    public var minutes: Int
    public var pos: Double
    public var deleted: Bool
    public var kind: String?

    /// The fields a client may write, as the server's `FIELDS`.
    public static let fields = ["title", "notes", "tags", "category", "done_at", "start", "minutes", "pos", "deleted", "kind"]

    /// The server's limit on a title, in UTF-16 units (`TITLE_MAX` in src/parse.js).
    public static let titleMax = 5000
    /// A title over the limit, cut to it between two characters; nil when it fits.
    public static func fit(_ title: String) -> String? {
        guard title.utf16.count > titleMax else { return nil }
        var n = 0
        return String(title.prefix { n += $0.utf16.count; return n <= titleMax })
    }

    enum CodingKeys: String, CodingKey {
        case id, title, notes, tags, category, start, minutes, pos, deleted, kind
        case doneAt = "done_at"
    }

    public init(id: String = UUID().uuidString.lowercased(), title: String, notes: String = "", tags: [String] = [],
                category: String? = nil, doneAt: Int64? = nil, start: String? = nil, minutes: Int = 30, pos: Double = 0,
                deleted: Bool = false, kind: String? = nil) {
        self.id = id; self.title = title; self.notes = notes; self.tags = tags; self.category = category
        self.doneAt = doneAt; self.start = start; self.minutes = minutes; self.pos = pos
        self.deleted = deleted; self.kind = kind
    }

    // The server sends every column; a Worker older than `kind` leaves that one out, so all have defaults.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        category = try c.decodeIfPresent(String.self, forKey: .category)
        doneAt = try c.decodeIfPresent(Int64.self, forKey: .doneAt)
        start = try c.decodeIfPresent(String.self, forKey: .start)
        minutes = try c.decodeIfPresent(Int.self, forKey: .minutes) ?? 30
        pos = try c.decodeIfPresent(Double.self, forKey: .pos) ?? 0
        deleted = (try c.decodeIfPresent(Int.self, forKey: .deleted) ?? 0) != 0
        kind = try c.decodeIfPresent(String.self, forKey: .kind)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(title, forKey: .title); try c.encode(notes, forKey: .notes)
        try c.encode(tags, forKey: .tags); try c.encode(category, forKey: .category); try c.encode(doneAt, forKey: .doneAt)
        try c.encode(start, forKey: .start); try c.encode(minutes, forKey: .minutes); try c.encode(pos, forKey: .pos)
        try c.encode(deleted ? 1 : 0, forKey: .deleted); try c.encode(kind, forKey: .kind)
    }

    /// A field's value as it goes over the wire.
    public subscript(field: String) -> JSONValue {
        get {
            switch field {
            case "title": .string(title)
            case "notes": .string(notes)
            case "tags": .strings(tags)
            case "category": .of(category)
            case "done_at": doneAt.map { .number(Double($0)) } ?? .null
            case "start": .of(start)
            case "minutes": .number(Double(minutes))
            case "pos": .number(pos)
            case "deleted": .number(deleted ? 1 : 0)
            case "kind": .of(kind)
            default: .null
            }
        }
        set {
            switch field {
            case "title": title = newValue.string ?? title
            case "notes": notes = newValue.string ?? ""
            case "tags": if case .strings(let a) = newValue { tags = a }
            case "category": category = newValue.string
            case "done_at": doneAt = newValue.number.map { Int64($0) }
            case "start": start = newValue.string
            case "minutes": minutes = newValue.number.map { Int($0) } ?? minutes
            case "pos": pos = newValue.number ?? pos
            case "deleted": deleted = newValue.number == 1
            case "kind": kind = newValue.string
            default: break
            }
        }
    }

    public func applying(_ p: Patch) -> TaskItem { var t = self; for (k, v) in p { t[k] = v }; return t }

    public var isSection: Bool { kind == "section" }
    public var isTimed: Bool { (start?.count ?? 0) > 10 }
    /// The block's start, for a timed task.
    public var startDate: Date? { isTimed ? start.flatMap { try? Date($0, strategy: .iso8601) } : nil }

    /// A timed start string for `minutes` after local midnight of `day`.
    public static func timedStart(day: Date, minutes: Int, calendar: Calendar = .current) -> String {
        let date = calendar.date(byAdding: .minute, value: minutes, to: calendar.startOfDay(for: day))!
        return date.formatted(.iso8601)
    }

    /// The `YYYY-MM-DD` of a local day.
    public static func dayString(_ day: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
}
