import AZModel
import Foundation
import Testing

@testable import AZMath

@Suite struct MealEditTests {
    private let bagel = Meal(
        day: "2026-12-01", name: "Bagel", kcal: 270, kcalLow: 240, kcalHigh: 300, proteinG: 10, carbsG: 52, fatG: 2, source: .barcode,
        slot: .breakfast, micros: ["fiber": 2])

    @Test func twoServingsDoubleTheMeal() throws {
        let scaled = MealMath.scaled(bagel, servings: 2)
        let meal = try #require(
            MealMath.editedMeal(
                bagel, name: "Bagel", servings: 2, kcal: scaled.kcal, proteinG: scaled.proteinG, carbsG: scaled.carbsG,
                fatG: scaled.fatG, slot: .lunch, at: bagel.at))
        #expect(meal.kcal == 540 && meal.proteinG == 20 && meal.carbsG == 104 && meal.fatG == 4)
        #expect(meal.kcalLow == 480 && meal.kcalHigh == 600)
        #expect(meal.micros == ["fiber": 4])
        #expect(meal.slot == .lunch && meal.id == bagel.id)
    }

    @Test func anEmptyNameOrNegativeNumberIsRefused() {
        #expect(
            MealMath.editedMeal(bagel, name: " ", servings: 1, kcal: 270, proteinG: 10, carbsG: 52, fatG: 2, slot: .lunch, at: .now)
                == nil)
        #expect(
            MealMath.editedMeal(bagel, name: "Bagel", servings: 1, kcal: -1, proteinG: 10, carbsG: 52, fatG: 2, slot: .lunch, at: .now)
                == nil)
    }
}
