import Foundation
import Testing

@testable import AZModel

@Suite struct FoodNameTests {
    @Test func titleCasesAMealName() {
        #expect(FoodName.title("grilled chicken breast with rice") == "Grilled Chicken Breast with Rice")
    }

    @Test func leavesBrandsAndAmountsAlone() {
        #expect(FoodName.title("KIND bar") == "KIND Bar")
        #expect(FoodName.title("greek yogurt, 150 g") == "Greek Yogurt, 150 g")
        #expect(FoodName.title("oat milk, 1 cup (240 ml)") == "Oat Milk, 1 cup (240 ml)")
    }

    @Test func displayNamesTitleCaseOlderRows() {
        let meal = Meal(day: "2026-12-01", name: "chicken wrap", kcal: 500, proteinG: 30, carbsG: 50, fatG: 15, source: .typed)
        #expect(meal.displayName == "Chicken Wrap")
        #expect(
            MealItem(name: "brown rice", portion: "1 cup", grams: 150, kcal: 200, proteinG: 4, carbsG: 40, fatG: 1).displayName
                == "Brown Rice")
    }

    @Test func lowersNamesWrittenInCapitals() {
        #expect(FoodName.title("EVERYTHING FLAVOUR BAGELS") == "Everything Flavour Bagels")
        #expect(FoodName.title("EVERYTHING FLAVOUR BAGELS, 1 BAGEL (90 G)") == "Everything Flavour Bagels, 1 Bagel (90 g)")
        #expect(FoodName.title("BBQ CHICKEN Wrap") == "BBQ Chicken Wrap")
        #expect(FoodName.title("BBQ CHICKEN WRAP") == "Bbq Chicken Wrap")
    }

    @Test func labelsADay() {
        #expect(Day.label("2026-12-02", today: "2026-12-02") == "Today")
        #expect(Day.label("2026-12-01", today: "2026-12-02") == "Yesterday")
        #expect(Day.label("2026-11-24", today: "2026-12-02") == "Tue, Nov 24")
    }
}
