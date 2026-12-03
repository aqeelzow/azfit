import Foundation

/// Round tick values for a chart axis.
public enum ChartAxis {
    /// About `count` evenly spaced round values (1, 2, 2.5, 5 times a power of ten) inside `low...high`, lowest first.
    public static func ticks(low: Double, high: Double, count: Int = 3) -> [Double] {
        guard high > low, count > 0, low.isFinite, high.isFinite else { return [] }
        let rough = (high - low) / Double(count + 1)
        let magnitude = pow(10, floor(log10(rough)))
        let step = [1.0, 2, 2.5, 5, 10].map { $0 * magnitude }.first { $0 >= rough } ?? 10 * magnitude
        var tick = (low / step).rounded(.up) * step
        var out: [Double] = []
        while tick <= high + step * 1e-9, out.count < 10 {
            out.append((tick / step).rounded() * step)
            tick += step
        }
        return out
    }
}
