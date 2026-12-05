import AZModel
import Foundation

/// What one meal (a slot's foods) adds up to, for the breakdown sheet.
public struct MealBreakdown: Sendable, Equatable {
    public var kcal: Int
    public var proteinG: Int
    public var carbsG: Int
    public var fatG: Int
    /// Micronutrient totals from the foods that carry them, keyed by `Micronutrient.rawValue`.
    public var micros: [String: Double]
    public var foods: Int
    /// How many of the foods carry micronutrients.
    public var foodsWithMicros: Int

    /// The share of the day's calories, 0...n (nil without a target).
    public func share(ofKcal target: Int?) -> Double? {
        guard let target, target > 0 else { return nil }
        return Double(kcal) / Double(target)
    }
}

extension MealMath {
    /// Totals for the foods of one meal, rounded the way the day's totals are.
    public static func breakdown(_ meals: [Meal]) -> MealBreakdown {
        func sum(_ value: (Meal) -> Double) -> Int { Int(meals.reduce(0) { $0 + value($1) }.rounded()) }
        return MealBreakdown(
            kcal: sum(\.kcal), proteinG: sum(\.proteinG), carbsG: sum(\.carbsG), fatG: sum(\.fatG),
            micros: Micronutrient.total(meals.map(\.micros)), foods: meals.count,
            foodsWithMicros: meals.count { $0.micros != nil })
    }
}
