import AZModel
import Foundation

/// A logged food that adds no micronutrients, and why.
public struct FoodGap: Sendable, Equatable, Identifiable {
    public var meal: Meal
    public var reason: String
    public var id: UUID { meal.id }
}

/// A taken supplement that adds no micronutrients, and why.
public struct SupplementGap: Sendable, Equatable, Identifiable {
    public var supplement: Supplement
    public var reason: String
    public var id: UUID { supplement.id }
}

/// What does and doesn't feed a day's micronutrient totals.
public struct MicroCoverage: Sendable, Equatable {
    public var foods: Int
    public var foodGaps: [FoodGap]
    public var supplementsTaken: Int
    public var supplementGaps: [SupplementGap]

    public var foodsCounted: Int { foods - foodGaps.count }
    public var supplementsCounted: Int { supplementsTaken - supplementGaps.count }
    public var hasGaps: Bool { !foodGaps.isEmpty || !supplementGaps.isEmpty }

    /// "6/7 foods · 1/2 supplements". A part with nothing is left out; nil when both are.
    public var note: String? {
        let parts = [
            foods == 0 ? nil : "\(foodsCounted)/\(foods) foods",
            supplementsTaken == 0 ? nil : "\(supplementsCounted)/\(supplementsTaken) supplements",
        ]
        let text = parts.compactMap { $0 }.joined(separator: " \u{00B7} ")
        return text.isEmpty ? nil : text
    }

    /// A short line on what does count.
    public static let countsSummary =
        "Foods from search, a barcode, the database or a label you filled in count. So do supplements with a Counts As nutrient "
        + "and an amount in g, mg or \u{00B5}g (IU for vitamin D)."
}

extension MealMath {
    /// What counts toward the day's micronutrients and what doesn't, for the note on Eat and its sheet.
    public static func coverage(meals: [Meal], supplements: [Supplement]) -> MicroCoverage {
        MicroCoverage(
            foods: meals.count,
            foodGaps: meals.compactMap { meal in whyNoMicros(meal).map { FoodGap(meal: meal, reason: $0) } },
            supplementsTaken: supplements.count,
            supplementGaps: supplements.compactMap { s in SupplementMath.whyNotCounted(s).map { SupplementGap(supplement: s, reason: $0) } }
        )
    }

    /// Why a food has no micronutrients, or nil when it has some.
    public static func whyNoMicros(_ meal: Meal) -> String? {
        guard meal.micros == nil else { return nil }
        switch meal.source {
        case .typed: return "Quick add"
        case .photo: return "Photo estimate"
        case .barcode, .favorite: return "No label data"
        }
    }
}
