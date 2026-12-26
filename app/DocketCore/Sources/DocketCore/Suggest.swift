import Foundation

/// What an add field offers while a task is typed: tags after `#`, sections and categories after `@`, a day word, an
/// earlier task. Twin of `src/suggest.js` (which knows no sections): same rules, same cases in both test files.
public enum Suggest {
    public struct Item: Equatable, Sendable {
        public let label: String   // what the row shows
        public let text: String    // the whole field once it is picked
    }

    private static let most = 5
    private static let days = ["today", "tomorrow", "tonight", "sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

    /// `inside`: the section whose own add field this is. `dated`: the day is already chosen (a new block on the timeline).
    public static func items(for text: String, in tasks: some Collection<TaskItem>, inside: String? = nil, dated: Bool = false,
                             now: Date = Date(), calendar: Calendar = .current) -> [Item] {
        let cut = text.lastIndex(where: \.isWhitespace).map { text.index(after: $0) } ?? text.startIndex
        let head = String(text[..<cut]), last = String(text[cut...]), typed = String(last.dropFirst())
        let live = ListGroups.live(tasks).filter { !$0.isSection }, headers = ListGroups.backlog(tasks).compactMap(\.header)
        func section(_ name: String) -> String? { ListGroups.header(named: name, in: headers)?.id }

        if last.first == "#" {
            guard typed.isEmpty || isCue(typed) else { return [] }
            let used = CueParser.parse(head, now: now, calendar: calendar).tags.map { $0.lowercased() }
            let names = byUse(live.flatMap(\.tags)).filter { isCue($0) && $0 != typed && !used.contains($0.lowercased()) }
            return matches(names, typed) { $0 }.map { Item(label: "#" + $0, text: head + "#" + $0 + " ") }
        }
        if last.first == "@" {
            guard typed.isEmpty || isCue(typed) else { return [] }
            let sections = headers.compactMap { h in
                h.id == inside || h.id == section(typed) ? nil : cue(h, headers).map { (name: h.title, cue: $0) }
            }
            let categories = byUse(live.compactMap(\.category)).filter { isCue($0) && $0 != typed && section($0) == nil }
            return matches(sections + categories.map { (name: $0, cue: $0) }, typed) { $0.name }
                .map { Item(label: "@" + $0.name, text: head + "@" + $0.cue + " ") }
        }

        let said = CueParser.parse(text, now: now, calendar: calendar)
        var out: [Item] = []
        if !dated, said.day == nil, last.count >= 3 {
            let word = fold(last)
            out = days.filter { $0.hasPrefix(word) && $0 != word }.map { Item(label: $0, text: head + $0 + " ") }
        }
        // ponytail: reads every title on each letter; keep an index if a list of many thousands ever feels slow.
        let want = fold(oneLine(text)) + (last.isEmpty ? " " : "")
        guard said.spans.isEmpty, words(text).joined().count >= 3 else { return out }
        var seen = Set<String>()
        // Open ones first, in list order, then the last done.
        for t in live.filter({ fold(oneLine($0.title)).hasPrefix(want) })
            .sorted(by: { ($1.doneAt ?? .max, $0.pos, $0.id) < ($0.doneAt ?? .max, $1.pos, $1.id) }) where out.count < most {
            // Its section is the header above its `pos`, also for a task that is done or on the timeline.
            let home = headers.last { ($0.pos, $0.id) < (t.pos, t.id) }
            var at = home?.id == inside ? t.category : home.flatMap { cue($0, headers) } ?? t.category
            if let name = at, let inside, section(name) == inside { at = nil }
            let title = oneLine(t.title)
            let length = t.minutes == 30 ? [] : [t.minutes % 60 == 0 ? "\(t.minutes / 60)h" : "\(t.minutes)m"]
            let full = ([title] + length + t.tags.map { "#" + $0 } + (at.map { ["@" + $0] } ?? [])).joined(separator: " ")
            // Only what reads back as the same task: not a title with a cue in it ("Friday report").
            let r = CueParser.parse(full, now: now, calendar: calendar)
            if full != oneLine(text), r.title == title, r.minutes ?? 30 == t.minutes, r.tags == t.tags, r.category == at, r.day == nil, r.time == nil,
               seen.insert(title.lowercased()).inserted { out.append(Item(label: full, text: full)) }
        }
        return out
    }

    /// The section as one word that `@` finds again: "Home repairs" is "Home-repairs". nil: there is none (only signs, or
    /// a section above it has the same name).
    private static func cue(_ h: TaskItem, _ headers: [TaskItem]) -> String? {
        let s = h.title.split { !$0.isLetter && !$0.isNumber }.joined(separator: "-")
        return isCue(s) && ListGroups.header(named: s, in: headers)?.id == h.id ? s : nil
    }
    private static func isCue(_ s: String) -> Bool { CueParser.parse("#" + s).tags == [s] }

    /// Names that begin with what is typed, then those with a later word that does; signs, case and accents do not count.
    private static func matches<T>(_ all: [T], _ typed: String, _ name: (T) -> String) -> [T] {
        let want = words(typed).joined()
        let at = all.map { x in let w = words(name(x)); return w.indices.first { w[$0...].joined().hasPrefix(want) } }
        return Array((all.indices.filter { at[$0] == 0 } + all.indices.filter { at[$0] ?? 0 > 0 }).map { all[$0] }.prefix(most))
    }

    /// Each name once, the most used first; of two spellings the more used one.
    private static func byUse(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return Dictionary(names.map { ($0, 1) }, uniquingKeysWith: +).sorted { ($1.value, $0.key) < ($0.value, $1.key) }
            .map(\.key).filter { seen.insert($0.lowercased()).inserted }
    }

    private static func words(_ s: String) -> [Substring] { fold(s).split { !$0.isLetter && !$0.isNumber } }
    private static func oneLine(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    /// Small letters with no accents or vowel points.
    private static func fold(_ s: String) -> String {
        String(String.UnicodeScalarView(s.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars.filter {
            ![.nonspacingMark, .spacingMark, .enclosingMark].contains($0.properties.generalCategory)
        }))
    }
}
