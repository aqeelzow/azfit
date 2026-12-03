import AZModel
import Foundation

/// What makes two scans a less fair comparison.
public enum ScanDifference: Sendable, Equatable {
    case timeOfDay, light, camera

    /// More than two hours apart in the day, a step and a half of light apart, or different cameras.
    public static func between(_ a: BodyScan, _ b: BodyScan, calendar: Calendar = .current) -> [ScanDifference] {
        var found: [ScanDifference] = []
        func minutes(_ date: Date) -> Int { calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date) }
        let apart = abs(minutes(a.takenAt) - minutes(b.takenAt))
        if min(apart, 24 * 60 - apart) > 120 { found.append(.timeOfDay) }
        if let one = a.conditions.lightEV, let other = b.conditions.lightEV, abs(one - other) > 1.5 { found.append(.light) }
        if a.conditions.camera != b.conditions.camera { found.append(.camera) }
        return found
    }
}
