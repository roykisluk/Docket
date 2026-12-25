/// Side-by-side columns for overlapping blocks of one day.
public enum BlockLayout {
    public struct Slot: Equatable, Sendable {
        public var column: Int, columns: Int
        public init(column: Int, columns: Int) { self.column = column; self.columns = columns }
    }

    /// Blocks are (id, start, end) in minutes. Each cluster of overlapping blocks gets as many columns as it
    /// needs at its most crowded; every block takes the leftmost column free at its start.
    public static func pack(_ blocks: [(id: String, start: Int, end: Int)]) -> [String: Slot] {
        var out: [String: Slot] = [:]
        var cluster: [String] = [], ends: [Int] = [], clusterEnd = Int.min
        func close() { for id in cluster { out[id]!.columns = ends.count } ; cluster = []; ends = [] }
        for b in blocks.sorted(by: { ($0.start, $0.end, $0.id) < ($1.start, $1.end, $1.id) }) {
            if b.start >= clusterEnd { close() }
            let col = ends.firstIndex { $0 <= b.start } ?? ends.count
            if col == ends.count { ends.append(b.end) } else { ends[col] = b.end }
            out[b.id] = Slot(column: col, columns: 0)
            cluster.append(b.id); clusterEnd = max(clusterEnd, b.end)
        }
        close()
        return out
    }
}
