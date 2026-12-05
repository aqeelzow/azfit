import AZModel
import Foundation

public enum MealMath {
    /// Calories per gram of protein, carbohydrate and fat.
    public static let kcalPerGram = (protein: 4.0, carbs: 4.0, fat: 9.0)

    /// Adds up a meal's items. The app always uses these totals, never a total from the model.
    public static func totals(_ items: [MealItem]) -> MealTotals {
        func sum(_ value: (MealItem) -> Double) -> Double { items.map(value).reduce(0, +) }
        return MealTotals(
            kcal: Int(sum(\.kcal).rounded()),
            proteinG: rounded(sum(\.proteinG)),
            carbsG: rounded(sum(\.carbsG)),
            fatG: rounded(sum(\.fatG)),
            grams: rounded(sum(\.grams), 0)
        )
    }

    /// The calories an item's macros add up to.
    public static func kcalFromMacros(_ item: MealItem) -> Double {
        kcal(proteinG: item.proteinG, carbsG: item.carbsG, fatG: item.fatG)
    }

    public static func kcal(proteinG: Double, carbsG: Double, fatG: Double) -> Double {
        kcalPerGram.protein * proteinG + kcalPerGram.carbs * carbsG + kcalPerGram.fat * fatG
    }

    /// An item after the person edits it. Changing the grams scales the macros and calories to match; macros or calories
    /// typed directly win over that scaling, and changed macros with calories left alone re-derive the calories. A
    /// portion left as it was follows the grams ("120 g"). Nil when the name is empty or a number is negative.
    public static func edited(
        _ item: MealItem, name: String, portion: String, grams: Double, kcal: Double, proteinG: Double, carbsG: Double, fatG: Double
    ) -> MealItem? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, [grams, kcal, proteinG, carbsG, fatG].allSatisfy({ $0 >= 0 && $0 <= maxTypedKcal * 10 }) else {
            return nil
        }
        let text = portion.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = item
        result.name = name
        if grams != item.grams, item.grams > 0 {
            let ratio = grams / item.grams
            result.kcal = item.kcal * ratio
            result.proteinG = item.proteinG * ratio
            result.carbsG = item.carbsG * ratio
            result.fatG = item.fatG * ratio
            result.portion = text == item.portion ? "\(Int(grams.rounded())) g" : text
        } else {
            result.portion = text
        }
        result.grams = grams
        let macrosEdited = [proteinG != item.proteinG, carbsG != item.carbsG, fatG != item.fatG].contains(true)
        if proteinG != item.proteinG { result.proteinG = proteinG }
        if carbsG != item.carbsG { result.carbsG = carbsG }
        if fatG != item.fatG { result.fatG = fatG }
        if kcal != item.kcal {
            result.kcal = kcal
        } else if macrosEdited {
            result.kcal = kcalFromMacros(result)
        }
        return result
    }

    /// A logged meal after the person edits it. `servings` scales the calories, macros and micronutrients (1 bagel to 2);
    /// calories or macros typed directly win over that. A photo estimate's range scales with the calories. Nil when the
    /// name is empty or a number is negative or past what one meal could be. `micros`, when given, replaces the scaled
    /// micronutrients: `.some(nil)` clears them, and a negative value makes the edit nil.
    public static func editedMeal(
        _ meal: Meal, name: String, servings: Double, kcal: Double, proteinG: Double, carbsG: Double, fatG: Double, slot: Meal.Slot,
        at: Date, hasTime: Bool? = nil, micros: [String: Double]?? = nil
    ) -> Meal? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, servings > 0, servings <= 50, kcal <= maxTypedKcal, [kcal, proteinG, carbsG, fatG].allSatisfy({ $0 >= 0 })
        else {
            return nil
        }
        var result = meal
        result.name = name
        result.slot = slot
        result.at = at
        if let hasTime { result.hasTime = hasTime }
        result.kcal = kcal
        result.proteinG = proteinG
        result.carbsG = carbsG
        result.fatG = fatG
        if meal.kcal > 0 {
            result.kcalLow = meal.kcalLow.map { $0 * kcal / meal.kcal }
            result.kcalHigh = meal.kcalHigh.map { $0 * kcal / meal.kcal }
        }
        if let micros {
            guard (micros ?? [:]).values.allSatisfy({ $0 >= 0 }) else { return nil }
            result.micros = micros
        } else {
            result.micros = meal.micros?.mapValues { $0 * servings }
        }
        return result
    }

    /// A meal logged by grams after the person edits the base name and the grams. Calories, macros and micronutrients
    /// scale by newGrams / originalGrams, and the name is stored as "<base name>, <grams> g". Nil when the meal has no
    /// gram portion, or the name or grams are invalid.
    public static func editedGramMeal(
        _ meal: Meal, baseName: String, grams: Double, slot: Meal.Slot, at: Date, hasTime: Bool? = nil,
        micros: [String: Double]?? = nil
    ) -> Meal? {
        guard let original = meal.gramPortion, grams > 0 else { return nil }
        let factor = grams / original
        let scaled = scaled(meal, servings: factor)
        return editedMeal(
            meal, name: Meal.name(base: baseName, grams: grams), servings: factor, kcal: scaled.kcal, proteinG: scaled.proteinG,
            carbsG: scaled.carbsG, fatG: scaled.fatG, slot: slot, at: at, hasTime: hasTime, micros: micros)
    }

    /// What a meal's calories and macros become at `servings` times the logged amount: (kcal, protein, carbs, fat).
    public static func scaled(_ meal: Meal, servings: Double) -> (kcal: Double, proteinG: Double, carbsG: Double, fatG: Double) {
        (meal.kcal * servings, meal.proteinG * servings, meal.carbsG * servings, meal.fatG * servings)
    }

    /// A meal typed in by hand: the calories given, or what the macros add up to when they're left out. Nil when
    /// there's nothing to log, or a number is negative or past what one meal could be.
    public static func typed(kcal: Double?, proteinG: Double?, carbsG: Double?, fatG: Double?) -> MealTotals? {
        let macros = [proteinG, carbsG, fatG].map { $0 ?? 0 }
        guard ([kcal ?? 0] + macros).allSatisfy({ $0 >= 0 && $0 <= maxTypedKcal }) else { return nil }
        let total = kcal ?? self.kcal(proteinG: macros[0], carbsG: macros[1], fatG: macros[2])
        guard total > 0, total <= maxTypedKcal else { return nil }
        return MealTotals(
            kcal: Int(total.rounded()), proteinG: rounded(macros[0]), carbsG: rounded(macros[1]), fatG: rounded(macros[2]), grams: 0)
    }

    /// More than this in one meal is a typo.
    public static let maxTypedKcal = 5000.0
}
