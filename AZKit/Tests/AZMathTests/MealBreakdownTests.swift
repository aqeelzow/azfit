import AZModel
import Foundation
import Testing

@testable import AZMath

@Suite struct MealBreakdownTests {
    @Test func addsUpOnlyThisMealsFoods() {
        let bagel = Meal(
            day: "2026-12-01", name: "Bagel", kcal: 270, kcalLow: 240, kcalHigh: 300, proteinG: 10, carbsG: 52, fatG: 2,
            source: .barcode, slot: .breakfast, micros: ["fiber": 2])
        let egg = Meal(
            day: "2026-12-01", name: "Egg", kcal: 80, kcalLow: 70, kcalHigh: 90, proteinG: 6, carbsG: 1, fatG: 5, source: .typed,
            slot: .breakfast, micros: nil)
        let total = MealMath.breakdown([bagel, egg])
        #expect(total.kcal == 350 && total.proteinG == 16 && total.carbsG == 53 && total.fatG == 7)
        #expect(total.micros == ["fiber": 2])
        #expect(total.foods == 2 && total.foodsWithMicros == 1)
        #expect(total.share(ofKcal: 2000) == 0.175)
        #expect(total.share(ofKcal: nil) == nil)
    }
}
