import AZModel
import Foundation
import Testing

@testable import AZStore

@Suite struct FoodNameStoreTests {
    @Test func loggedMealsAreSavedInTitleCase() throws {
        let store = try AZStore.inMemory()
        try store.logMeal(
            Meal(day: "2026-12-01", name: "grilled chicken breast with rice", kcal: 600, proteinG: 50, carbsG: 60, fatG: 12, source: .photo)
        )
        #expect(try store.all(Meal.self).map(\.name) == ["Grilled Chicken Breast with Rice"])
    }

    @Test func customFoodsAreSavedInTitleCase() throws {
        let store = try AZStore.inMemory()
        try store.saveCustomFood(
            CustomFood(name: "protein pancakes", brand: "my brand", servingLabel: "1 stack", kcal: 300, proteinG: 30, carbsG: 30, fatG: 5))
        let saved = try #require(try store.customFoods().first)
        #expect(saved.name == "Protein Pancakes")
        #expect(saved.brand == "my brand")
    }
}

@Suite struct MealEditStoreTests {
    @Test func aRemovedMealComesBackAndAnEditPersists() throws {
        let store = try AZStore.inMemory()
        var meal = Meal(day: "2026-12-01", name: "Bagel", kcal: 270, proteinG: 10, carbsG: 52, fatG: 2, source: .typed)
        try store.logMeal(meal)
        try store.removeMeal(meal.id)
        #expect(try store.meals(on: "2026-12-01").isEmpty)
        try store.restoreMeal(meal.id)
        #expect(try store.meals(on: "2026-12-01").count == 1)
        meal.kcal = 540
        meal.name = "EVERYTHING BAGELS"
        try store.updateMeal(meal)
        let saved = try #require(try store.meals(on: "2026-12-01").first)
        #expect(saved.kcal == 540 && saved.name == "Everything Bagels")
    }
}
