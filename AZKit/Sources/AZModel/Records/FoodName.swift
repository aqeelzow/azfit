import Foundation

/// Title Case for food and meal names: "grilled chicken breast with rice" is "Grilled Chicken Breast with Rice".
/// Brands already written with capitals stay as written, and an amount ("150 g", "1 cup (240 ml)") keeps its units.
public enum FoodName {
    static let units: Set<String> = [
        "g", "kg", "mg", "ml", "l", "oz", "lb", "lbs", "kcal", "cal", "tbsp", "tsp", "cup", "cups", "serving", "servings",
    ]

    public static func title(_ name: String) -> String {
        let name = calmed(name)
        let original = name.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        var titled = TitleCase.apply(name).split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard titled.count == original.count else { return TitleCase.apply(name) }
        for (index, word) in original.enumerated() {
            let hasDigit = word.contains(where: \.isNumber)
            let bare = word.trimmingCharacters(in: CharacterSet(charactersIn: "(),.;:"))
            let afterNumber = index > 0 && original[index - 1].contains(where: \.isNumber)
            if hasDigit {
                titled[index] = word
            } else if afterNumber && units.contains(bare.lowercased()) {
                titled[index] = word.lowercased()
            }
        }
        return titled.joined(separator: " ")
    }

    /// A name that is mostly capitals ("EVERYTHING FLAVOUR BAGELS", as barcode databases write them) is lowercased so
    /// Title Case can fix it. In a name that isn't all capitals, short words in capitals ("BBQ", "PB") stay as written.
    static func calmed(_ name: String) -> String {
        let letters = name.filter(\.isLetter)
        guard letters.count >= 3 else { return name }
        let upper = letters.filter(\.isUppercase).count
        guard Double(upper) / Double(letters.count) > 0.7 else { return name }
        let allCaps = upper == letters.count
        return name.split(separator: " ", omittingEmptySubsequences: false).map { word -> String in
            let wordLetters = word.filter(\.isLetter)
            guard !wordLetters.isEmpty, wordLetters.allSatisfy(\.isUppercase) else { return String(word) }
            return !allCaps && (2...3).contains(wordLetters.count) ? String(word) : word.lowercased()
        }
        .joined(separator: " ")
    }
}

extension Meal {
    /// The name in Title Case, for meals saved before names were stored that way.
    public var displayName: String { FoodName.title(name) }
}

extension Food {
    public var displayName: String { FoodName.title(name) }
}

extension CustomFood {
    public var displayName: String { FoodName.title(name) }
}

extension MealItem {
    public var displayName: String { FoodName.title(name) }
}

extension MealEstimate {
    public var displayName: String { FoodName.title(mealName) }
}

extension Day {
    /// "Today", "Yesterday", or "Tue, Dec 1".
    public static func label(_ day: String, today: String, calendar: Calendar = .current) -> String {
        if day == today { return "Today" }
        if day == adding(-1, to: today, calendar: calendar) { return "Yesterday" }
        guard let date = date(day, calendar: calendar) else { return day }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().locale(Locale(identifier: "en_US")))
    }
}
