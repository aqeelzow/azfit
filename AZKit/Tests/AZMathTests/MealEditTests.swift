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

    private func edit(_ meal: Meal, micros: [String: Double]??) -> Meal? {
        MealMath.editedMeal(
            meal, name: meal.name, servings: 1, kcal: meal.kcal, proteinG: meal.proteinG, carbsG: meal.carbsG, fatG: meal.fatG,
            slot: meal.mealSlot, at: meal.at, micros: micros)
    }

    @Test func microsCanBeAddedToAMealWithNone() {
        var plain = bagel
        plain.micros = nil
        #expect(edit(plain, micros: .some(["iron": 3, "fiber": 1]))?.micros == ["iron": 3, "fiber": 1])
    }

    @Test func oneMicroCanBeEdited() {
        #expect(edit(bagel, micros: .some(["fiber": 5]))?.micros == ["fiber": 5])
    }

    @Test func clearingAllMicrosGivesNil() throws {
        let meal = try #require(edit(bagel, micros: .some(nil)))
        #expect(meal.micros == nil)
    }

    @Test func aNegativeMicroIsRefused() {
        #expect(edit(bagel, micros: .some(["fiber": -1])) == nil)
    }

    @Test func noOverrideStillScalesMicros() {
        let meal = MealMath.editedMeal(
            bagel, name: "Bagel", servings: 3, kcal: 810, proteinG: 30, carbsG: 156, fatG: 6, slot: .lunch, at: bagel.at)
        #expect(meal?.micros == ["fiber": 6])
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

@Suite struct GramPortionTests {
    private func meal(_ name: String) -> Meal {
        Meal(
            day: "2026-12-01", name: name, kcal: 520, proteinG: 40, carbsG: 10, fatG: 30, source: .typed, slot: .dinner, micros: ["iron": 4]
        )
    }

    @Test func parsesGrams() {
        #expect(meal("Lamb Spiedini, 260 g").gramPortion == 260)
        #expect(meal("Lamb Spiedini, 260 g").baseName == "Lamb Spiedini")
        #expect(meal("Lamb Spiedini, 260g").gramPortion == 260)
        #expect(meal("x, 12.5 g").gramPortion == 12.5)
        #expect(meal("Lamb Spiedini, 260 g").displayName == "Lamb Spiedini")
    }

    @Test func otherNamesHaveNoGrams() {
        for name in ["Coconut Water, 1 container", "Protein Bar 40 g", "Chicken, rice and beans", "Hummus, Lemon"] {
            #expect(meal(name).gramPortion == nil)
        }
        for name in ["Protein Bar 40 g", "Chicken, rice and beans", "Hummus, Lemon"] {
            #expect(meal(name).portion == nil)
            #expect(meal(name).baseName == name)
        }
    }

    @Test func otherPortionsMoveOutOfTheTitle() {
        let water = meal("Coconut Water, 1 container")
        #expect(water.portion == "1 container" && water.baseName == "Coconut Water" && water.displayName == "Coconut Water")
        #expect(meal("Ground Bison Pasta, 1").portion == "1")
        #expect(meal("Oats, 1.5 servings").portion == "1.5 servings")
        #expect(meal("Mixed, Nuts, 30 g").baseName == "Mixed, Nuts")
        var logged = water
        logged.hasTime = true
        #expect(logged.detail { _ in "21:18" } == "21:18 · 1 container")
        var pasta = meal("Ground Bison Pasta, 1")
        pasta.hasTime = true
        #expect(pasta.detail { _ in "21:18" } == "21:18 · 1 serving")
        var oats = meal("Oats, 2")
        oats.hasTime = true
        #expect(oats.detail { _ in "8:00" } == "8:00 · 2 servings")
        #expect(Meal.name(base: "Coconut Water", portion: logged.portion) == "Coconut Water, 1 container")
        #expect(Meal.name(base: "Hummus", portion: nil) == "Hummus")
    }

    @Test func detailShowsGramsBetweenTimeAndBrand() {
        var logged = meal("Lamb Spiedini, 260 g")
        logged.hasTime = true
        logged.brand = "Butcher"
        #expect(logged.detail { _ in "21:20" } == "21:20 · 260 g · Butcher")
    }

    @Test func editingGramsScalesAndRenames() throws {
        let logged = meal("Lamb Spiedini, 260 g")
        let halved = try #require(MealMath.editedGramMeal(logged, baseName: "Lamb Skewers", grams: 130, slot: .dinner, at: logged.at))
        #expect(halved.name == "Lamb Skewers, 130 g")
        #expect(halved.kcal == 260 && halved.proteinG == 20 && halved.carbsG == 5 && halved.fatG == 15)
        #expect(halved.micros == ["iron": 2])
        #expect(MealMath.editedGramMeal(meal("Bagel"), baseName: "Bagel", grams: 1, slot: .dinner, at: logged.at) == nil)
    }
}
