import Foundation
import Testing
@testable import DocketCore

/// Every case of `src/suggest.test.js`, same clock: Wed 16 Dec 2026, 10:00, Asia/Jerusalem. Then sections, which only the app has.
struct SuggestTests {
    let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Jerusalem")!; return c }()
    var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 10))! }
    func offer(_ text: String, _ tasks: [TaskItem], inside: String? = nil, dated: Bool = false) -> [String] {
        Suggest.items(for: text, in: tasks, inside: inside, dated: dated, now: now, calendar: cal).map(\.text)
    }

    @Test func theTable() {
        func cells(_ l: Substring) -> [String] { l.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) } }
        let lines = Self.table.split(separator: "\n").filter { !$0.hasPrefix("# ") || $0.hasPrefix("# |") }
        let tasks = lines.filter { $0.hasPrefix("+") }.enumerated().map { i, l in
            let c = cells(l.dropFirst())
            return TaskItem(id: String(UnicodeScalar(UInt8(97 + i))), title: c[0], tags: c[1].split(separator: " ").map(String.init),
                            category: c[2].isEmpty ? nil : c[2], doneAt: Int64(c[4]), minutes: Int(c[3])!, pos: Double(i))
        }
        #expect(tasks.count == 15)
        for l in lines where !l.hasPrefix("+") {
            let text = String(l[..<l.firstIndex(of: "|")!].dropLast())
            #expect(offer(text, tasks).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ; ") == cells(l)[1], "\(l)")
        }
    }

    let list = [
        TaskItem(id: "t0", title: "Loose end", category: "admin", pos: 1),
        TaskItem(id: "s1", title: "Home repairs", pos: 2, kind: "section"),
        TaskItem(id: "t1", title: "Fix the tap", tags: ["tools"], minutes: 45, pos: 3),
        TaskItem(id: "t2", title: "Fix the lamp", category: "repairs", pos: 4),
        TaskItem(id: "s2", title: "Admin", pos: 5, kind: "section"),
        TaskItem(id: "t3", title: "Fix the form", doneAt: 9, start: "2026-12-10", pos: 6),
        TaskItem(id: "s3", title: "\u{1F389}", pos: 7, kind: "section"),
        TaskItem(id: "t4", title: "Fix the party", category: "fun", pos: 8),
        TaskItem(id: "s4", title: "home-repairs", pos: 9, kind: "section"),        // the first one of that name wins
        TaskItem(id: "s5", title: "\u{5D1}\u{5D9}\u{5EA} \u{5E1}\u{5E4}\u{5E8}", pos: 10, kind: "section"),
        TaskItem(id: "x1", title: "Fix the gone", tags: ["gone"], category: "gone", pos: 11, deleted: true),
    ]

    /// Sections in list order, then the categories that are not one; each picked name finds its own section.
    @Test func sections() {
        let hebrew = "\u{5D1}\u{5D9}\u{5EA}-\u{5E1}\u{5E4}\u{5E8}"
        #expect(offer("x @", list) == ["x @Home-repairs ", "x @Admin ", "x @\(hebrew) ", "x @fun ", "x @repairs "])
        #expect(Suggest.items(for: "x @ho", in: list).map(\.label) == ["@Home repairs"])
        #expect(offer("x @rep", list) == ["x @repairs ", "x @Home-repairs "])
        #expect(offer("x @HOMER", list) == ["x @Home-repairs "])
        #expect(offer("x @homerepairs", list) == [])
        #expect(offer("x @admin", list) == [])
        for (cue, id) in [("Home-repairs", "s1"), ("Admin", "s2"), (hebrew, "s5")] { #expect(ListGroups.header(named: cue, in: list)?.id == id) }
        #expect(offer("x #", list) == ["x #tools "])   // none of a deleted task
    }

    /// An earlier task brings its section, else its category.
    @Test func earlierTasks() {
        #expect(offer("fix", list) == ["Fix the tap 45m #tools @Home-repairs", "Fix the lamp @Home-repairs", "Fix the party @fun", "Fix the form @Admin"])
        #expect(offer("loose", list) == ["Loose end @admin"])
    }

    /// In a section's own add field its name goes without saying.
    @Test func insideASection() {
        #expect(offer("fix", list, inside: "s1") == ["Fix the tap 45m #tools", "Fix the lamp @repairs", "Fix the party @fun", "Fix the form @Admin"])
        #expect(offer("loose", list, inside: "s2") == ["Loose end"])
        #expect(offer("x @", list, inside: "s2").contains("x @Admin ") == false)
    }

    /// A new block on the timeline has its day.
    @Test func datedOffersNoDays() {
        #expect(offer("x tom", list) == ["x tomorrow "])
        #expect(offer("x tom", list, dated: true) == [])
        #expect(offer("fix the t", list, dated: true) == ["Fix the tap 45m #tools @Home-repairs"])
    }

    static let table = """

# tasks: title | tags | category | minutes | done
+ Write intro section | paper | research | 60 |
+ Read two papers | paper reading-list | | 30 |
+ Referee report | review | | 90 |
+ Book dentist | | home | 15 |
+ Write to the bank | | home admin | 30 |
+ Résumé update | Résumé | | 30 | 5
+ Water the plants | | home | 30 | 1
+ water the plants | garden | home | 10 | 2
+ Water bill | | | 75 | 3
+ Friday report | | | 30 |
+ Swim 45m | | sport | 30 |
+ Collect 3 parcels at 9 | | | 30 |
+ לקנות חלב | קניות | בית | 30 |
+ לִקְנוֹת לֶחֶם | קניות | בית | 30 | 4
+ Tomato soup | cooking | | 30 |
# text | what is offered, as it fills the box
# tags: the most used first, then by name
x # | x #paper ; x #קניות ; x #Résumé ; x #cooking ; x #garden
# | #paper ; #קניות ; #Résumé ; #cooking ; #garden
x #p | x #paper
x #P | x #paper
x #re | x #Résumé ; x #reading-list ; x #review
x #li | x #reading-list
x #readingl | x #reading-list
x #reading-l | x #reading-list
x #ק | x #קניות
x #paper |
x #paper # | x #paper #קניות ; x #paper #Résumé ; x #paper #cooking ; x #paper #garden ; x #paper #reading-list
x #zzz |
x #pa! |
c#p |
x tmrw 9 #g | x tmrw 9 #garden
# categories; "home admin" is two words, so no cue
x @ | x @home ; x @בית ; x @research ; x @sport
x @H | x @home
x @home |
x @adm |
x @ב | x @בית
# days
x tom | x tomorrow
x TOM | x tomorrow
x ton | x tonight
x toda | x today
x wedn | x wednesday
next satu | next saturday
x to |
x tomorrow |
x fri |
x fri tom |
x in 3 days tom |
x 9:00 tom | x 9:00 tomorrow
x tomorrow morn |
x tonic |
# earlier tasks: open ones, then the last done; one of each; never one that reads as a cue
wri | Write intro section 1h #paper @research
write | Write intro section 1h #paper @research
write  i | Write intro section 1h #paper @research
wr |
intro |
write intro section | Write intro section 1h #paper @research
Write intro section 1h #paper @research |
wat | Water bill 75m ; water the plants 10m #garden @home
water t | water the plants 10m #garden @home
water  |  Water bill 75m ; water the plants 10m #garden @home
resu | Résumé update #Résumé
fri |
swi |
col |
write #paper |
לקנ | לקנות חלב #קניות @בית ; לִקְנוֹת לֶחֶם #קניות @בית
tom | tomorrow ; Tomato soup #cooking
"""
}
