import AZModel
import Foundation
import Testing

@testable import AZMath

@Suite struct MicroCoverageTests {
    func meal(_ name: String, _ source: Meal.Source, micros: [String: Double]?) -> Meal {
        Meal(day: "2026-12-01", name: name, kcal: 100, proteinG: 1, carbsG: 1, fatG: 1, source: source, micros: micros)
    }

    @Test func listsFoodsWithoutMicrosAndWhy() {
        let meals = [
            meal("Oats", .barcode, micros: ["fiber": 3]), meal("Toast", .typed, micros: nil), meal("Plate", .photo, micros: nil),
            meal("Bar", .barcode, micros: nil),
        ]
        let coverage = MealMath.coverage(meals: meals, supplements: [])
        #expect(coverage.foodGaps.map(\.reason) == ["Quick add", "Photo estimate", "No label data"])
        #expect(coverage.note == "1/4 foods")
        #expect(coverage.hasGaps)
    }

    @Test func listsSupplementsThatDontCount() {
        let d3 = Supplement(name: "D3", amount: 1000, unit: .iu, micronutrient: .vitaminD)
        let caps = Supplement(name: "Caps", amount: 1, unit: .capsule, micronutrient: .iron)
        let none = Supplement(name: "Creatine", amount: 5, unit: .g)
        let vitA = Supplement(name: "A", amount: 5000, unit: .iu, micronutrient: .vitaminA)
        let coverage = MealMath.coverage(meals: [meal("Oats", .barcode, micros: ["fiber": 3])], supplements: [d3, caps, none, vitA])
        #expect(coverage.supplementGaps.map(\.supplement.name) == ["Caps", "Creatine", "A"])
        #expect(coverage.supplementGaps[0].reason.contains("capsules"))
        #expect(coverage.supplementGaps[1].reason == "No Counts As set")
        #expect(coverage.supplementGaps[2].reason.contains("IU"))
        #expect(coverage.note == "1/1 foods \u{00B7} 1/4 supplements")
    }

    @Test func leavesOutEmptyParts() {
        #expect(MealMath.coverage(meals: [], supplements: []).note == nil)
        let s = Supplement(name: "Iron", amount: 18, unit: .mg, micronutrient: .iron)
        #expect(MealMath.coverage(meals: [], supplements: [s]).note == "1/1 supplements")
    }

    @Test func caffeineJoinsTheShortListOnlyWhenPresent() {
        #expect(!Micronutrient.defaultList(including: [:]).contains(.caffeine))
        #expect(Micronutrient.defaultList(including: ["caffeine": 95]).contains(.caffeine))
        #expect(Micronutrient.caffeine.unit == "mg" && Micronutrient.caffeine.dailyValue == 400 && Micronutrient.caffeine.isLimit)
        #expect(Micronutrient.caffeine.perGram == 1000)
    }
}
