import AZModel
import Foundation

/// The smoothed trend weight: each weigh-in moves the trend 10% of the way towards it (an EWMA, alpha 0.1).
/// The first weigh-in starts the trend, and so does the first one after a long gap (see `series`).
public enum WeightTrend {
    public static let alpha = 0.1
    /// A weigh-in this many days after the one before it starts the trend afresh.
    public static let restartAfterDays = 30

    /// One weigh-in on the trend. `segment` counts the restarts: points in different segments are not comparable.
    public struct Point: Sendable, Equatable {
        public var day: String
        public var kg: Double
        public var trendKg: Double
        public var segment: Int
    }

    /// The trend over weigh-ins oldest first, as `day` ("yyyy-MM-dd") and kg. Exact duplicates (same day, same kg) count
    /// once, and a reading more than `restartsAfterDays` days after the previous one seeds a fresh trend (a new
    /// segment) instead of decaying from an old weight.
    public static func series(
        _ readings: [(day: String, kg: Double)], restartsAfterDays: Int = restartAfterDays, alpha: Double = alpha
    ) -> [Point] {
        var out: [Point] = []
        var seen = Set<String>()
        var segment = 0
        var previousDay: Date?
        for reading in readings {
            guard seen.insert("\(reading.day)|\(reading.kg)").inserted else { continue }
            let date = Day.date(reading.day)
            if let date, let previousDay, let gap = Calendar.current.dateComponents([.day], from: previousDay, to: date).day,
                gap > restartsAfterDays
            {
                segment += 1
            }
            previousDay = date ?? previousDay
            var trend = reading.kg
            if let last = out.last, last.segment == segment { trend = last.trendKg + alpha * (reading.kg - last.trendKg) }
            out.append(Point(day: reading.day, kg: reading.kg, trendKg: rounded(trend, 2), segment: segment))
        }
        return out
    }

    public static func trend(_ weights: [Double], alpha: Double = alpha) -> [Double] {
        var out: [Double] = []
        out.reserveCapacity(weights.count)
        for w in weights {
            out.append(out.last.map { $0 + alpha * (w - $0) } ?? w)
        }
        return out.map { rounded($0, 2) }
    }

    /// Weekly change of the trend between its first and last value, over `days`.
    public static func weeklyRateKg(_ trend: [Double], days: Int) -> Double? {
        guard let first = trend.first, let last = trend.last, days > 0 else { return nil }
        return rounded((last - first) / Double(days) * 7, 2)
    }
}
