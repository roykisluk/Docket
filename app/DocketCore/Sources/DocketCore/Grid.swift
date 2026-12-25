import Foundation

/// Position math of the timeline: content y (points from midnight's line) ↔ minutes of the day.
public struct DayGrid: Equatable, Sendable {
    public var hourHeight: Double
    public var step = 15                       // snap, minutes
    public static let dayMinutes = 24 * 60

    public init(hourHeight: Double) { self.hourHeight = hourHeight }

    public func y(minutes: Int) -> Double { Double(minutes) * hourHeight / 60 }
    public func minutes(y: Double) -> Double { y / hourHeight * 60 }

    /// Start of a block whose top is at content y `top`, snapped to the nearest step and kept inside the day.
    public func start(top: Double, minutes length: Int) -> Int {
        let m = Int((minutes(y: top) / Double(step)).rounded()) * step
        return min(max(m, 0), Self.dayMinutes - length)
    }

    /// Length of a block starting at `start` whose bottom edge is dragged to content y `bottom`.
    public func length(start: Int, bottom: Double) -> Int {
        let end = Int((minutes(y: bottom) / Double(step)).rounded()) * step
        return min(max(end - start, step), Self.dayMinutes - start)
    }

    /// New start of a block ending at `end` whose top edge is dragged to content y `top`: snapped, at least one step
    /// long, never before midnight.
    public func start(end: Int, top: Double) -> Int {
        let m = Int((minutes(y: top) / Double(step)).rounded()) * step
        return min(max(m, 0), end - step)
    }

    /// The window marked by a drag from content y `a` to `b`, up or down: snapped, at least one step long, inside the day.
    public func window(from a: Double, to b: Double) -> (start: Int, minutes: Int) {
        let s = start(top: a, minutes: step)
        if b >= y(minutes: s) { return (s, length(start: s, bottom: b)) }
        let end = max(s, step), n = start(end: end, top: b)
        return (n, end - n)
    }

    /// Zoom: the hour height a pinch may set, in points.
    public static let hourHeights: ClosedRange<Double> = 24...168
    /// `hourHeight` times `scale`, kept inside `hourHeights`.
    public func zoomed(_ scale: Double) -> DayGrid {
        var g = self
        g.hourHeight = min(max(hourHeight * scale, Self.hourHeights.lowerBound), Self.hourHeights.upperBound)
        return g
    }

    /// Minutes after local midnight of `date` in `day`'s day, or nil if `date` is on another day.
    public static func minutes(of date: Date, in day: Date, calendar: Calendar = .current) -> Int? {
        guard calendar.isDate(date, inSameDayAs: day) else { return nil }
        return Int(date.timeIntervalSince(calendar.startOfDay(for: day)) / 60)
    }

    /// Which of `days` equal columns of width `width` holds x (clamped).
    public static func column(x: Double, width: Double, days: Int) -> Int {
        min(max(Int(x / (width / Double(days))), 0), days - 1)
    }
}
