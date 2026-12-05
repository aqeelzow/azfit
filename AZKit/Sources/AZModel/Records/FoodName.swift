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
    /// The name in Title Case, without its portion ("Lamb Spiedini, 260 g" is "Lamb Spiedini"). Use `name` for
    /// anything stored or sent to Div or the Bridge.
    public var displayName: String { FoodName.title(baseName) }

    /// The whole name with its portion, in Title Case.
    public var fullDisplayName: String { FoodName.title(name) }

    /// The amount after the last ", " when it starts with a digit: "175 g", "1 container", "1.5 servings", "1".
    public var portion: String? { Self.splitPortion(name)?.portion }

    /// The grams when the portion is a gram amount ("260 g", "260g", "12.5 g"), else nil.
    public var gramPortion: Double? {
        guard let portion, let match = portion.wholeMatch(of: /(\d+(?:\.\d+)?)\s*[gG]/), let grams = Double(match.1), grams > 0
        else { return nil }
        return grams
    }

    /// The name without its portion, or the whole name when it has none.
    public var baseName: String { Self.splitPortion(name)?.base ?? name }

    /// "Lamb Spiedini, 260 g": how a gram amount is stored in the name.
    public static func name(base: String, grams: Double) -> String { name(base: base, portion: "\(Food.trim(grams)) g") }

    /// "Coconut Water, 1 container": the name with its portion suffix, or just the name when there is no portion.
    public static func name(base: String, portion: String?) -> String {
        let base = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let portion, !portion.isEmpty else { return base }
        return "\(base), \(portion)"
    }

    private static func splitPortion(_ name: String) -> (base: String, portion: String)? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = name.wholeMatch(of: /(.*\S)\s*,\s*(\d.*)/) else { return nil }
        return (String(match.1), String(match.2).trimmingCharacters(in: .whitespaces))
    }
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
