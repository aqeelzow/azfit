import Foundation

/// What a supplement is measured in.
public enum SupplementUnit: String, Codable, Sendable, CaseIterable, Equatable {
    case g, mg, mcg, iu, ml, capsule, tablet, scoop

    /// How the unit is shown after an amount ("µg", "IU", "capsules").
    public func label(for amount: Double) -> String {
        let one = amount == 1
        switch self {
        case .g: return "g"
        case .mg: return "mg"
        case .mcg: return "\u{00B5}g"
        case .iu: return "IU"
        case .ml: return "ml"
        case .capsule: return one ? "capsule" : "capsules"
        case .tablet: return one ? "tablet" : "tablets"
        case .scoop: return one ? "scoop" : "scoops"
        }
    }

    /// The name in a picker.
    public var pickerName: String {
        switch self {
        case .capsule: "Capsule"
        case .tablet: "Tablet"
        case .scoop: "Scoop"
        default: label(for: 2)
        }
    }
}

/// Something the person takes on set weekdays. Removing one marks it removed so later days stop listing it, while
/// days where it was ticked still do (never delete what the person logged).
public struct Supplement: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var amount: Double
    public var unit: SupplementUnit
    /// 1 is Monday, 7 is Sunday (as `PlannedSession.weekday`). Sorted, no repeats.
    public var weekdays: [Int]
    public var createdAt: Date
    public var removed: Bool
    /// The micronutrient it counts toward on the Eat page ("Counts As"), when it is one nutrient. Nil: none.
    public var micronutrient: Micronutrient?
    /// When to remind the person to take it, in minutes after midnight (8:00 is 480), on its weekdays. Nil: no reminder.
    public var remindMinute: Int?

    public init(
        id: UUID = UUID(), name: String, amount: Double, unit: SupplementUnit, weekdays: Set<Int> = Set(1...7),
        createdAt: Date = .now, removed: Bool = false, micronutrient: Micronutrient? = nil, remindMinute: Int? = nil
    ) {
        self.remindMinute = remindMinute
        self.id = id
        self.name = name
        self.amount = amount
        self.unit = unit
        self.weekdays = Self.normalized(weekdays)
        self.createdAt = createdAt
        self.removed = removed
        self.micronutrient = micronutrient
    }

    public static func normalized(_ weekdays: some Sequence<Int>) -> [Int] {
        Array(Set(weekdays.filter { (1...7).contains($0) })).sorted()
    }

    public var everyDay: Bool { weekdays.count == 7 }

    /// "5 g", "1000 IU", "1 scoop", "2.5 g".
    public var amountText: String {
        let number = amount == amount.rounded() ? String(Int(amount)) : String(amount)
        return "\(number) \(unit.label(for: amount))"
    }
}

/// Whether a supplement was taken on a day. Unticking sets `taken` to false: the row stays.
public struct SupplementLog: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var supplementID: UUID
    public var day: String
    public var taken: Bool
    public var at: Date

    public init(id: UUID = UUID(), supplementID: UUID, day: String, taken: Bool = true, at: Date = .now) {
        self.id = id
        self.supplementID = supplementID
        self.day = day
        self.taken = taken
        self.at = at
    }
}

/// A supplement ticked as taken on a day, with when it was ticked.
public struct TakenSupplement: Sendable, Equatable {
    public var supplement: Supplement
    public var at: Date

    public init(supplement: Supplement, at: Date) {
        self.supplement = supplement
        self.at = at
    }
}

/// A common supplement with a sensible default dose.
public struct SupplementSuggestion: Sendable, Equatable, Identifiable {
    public var name: String
    public var amount: Double
    public var unit: SupplementUnit
    public var aliases: [String]
    /// The micronutrient it counts as, for single-nutrient supplements.
    public var micronutrient: Micronutrient?
    public var id: String { name }

    public init(
        _ name: String, _ amount: Double, _ unit: SupplementUnit, aliases: [String] = [], counts micronutrient: Micronutrient? = nil
    ) {
        self.micronutrient = micronutrient
        self.name = name
        self.amount = amount
        self.unit = unit
        self.aliases = aliases
    }
}

public enum SupplementCatalog {
    public static let all: [SupplementSuggestion] = [
        .init("Creatine", 5, .g, aliases: ["creatine monohydrate"]),
        .init("Vitamin D3", 1000, .iu, aliases: ["d3", "vitamin d", "vit d"], counts: .vitaminD),
        .init("Fish Oil", 1000, .mg, aliases: ["omega 3", "omega-3", "omega3", "epa", "dha"]),
        .init("Magnesium Glycinate", 200, .mg, aliases: ["mag", "magnesium"], counts: .magnesium),
        .init("Zinc", 15, .mg),
        .init("Potassium", 99, .mg, counts: .potassium),
        .init("Multivitamin", 1, .tablet, aliases: ["multi", "vitamins"]),
        .init("Electrolytes", 1, .scoop, aliases: ["electrolyte", "salts"]),
        .init("Vitamin C", 500, .mg, aliases: ["vit c", "ascorbic acid"], counts: .vitaminC),
        .init("Vitamin B12", 1000, .mcg, aliases: ["b12", "cobalamin"]),
        .init("Iron", 18, .mg, aliases: ["ferrous"], counts: .iron),
        .init("Calcium", 500, .mg, counts: .calcium),
        .init("Ashwagandha", 600, .mg),
        .init("Melatonin", 3, .mg, aliases: ["sleep"]),
        .init("Probiotic", 1, .capsule, aliases: ["probiotics"]),
        .init("Collagen", 10, .g, aliases: ["collagen peptides"]),
        .init("Caffeine", 200, .mg, aliases: ["caffeine pill"], counts: .caffeine),
        .init("Coffee", 95, .mg, aliases: ["cup of coffee", "caffeine"], counts: .caffeine),
        .init("Protein Powder", 1, .scoop, aliases: ["whey", "protein"]),
        .init("Beta-Alanine", 3, .g, aliases: ["beta alanine"]),
        .init("Citrulline", 6, .g, aliases: ["l-citrulline", "citrulline malate"]),
        .init("Psyllium Husk", 5, .g, aliases: ["psyllium", "fiber", "fibre"], counts: .fiber),
    ]

    /// Suggestions matching `query`, case-insensitive, by name or alias. Prefix matches come before substring ones.
    /// An empty query returns everything.
    public static func search(_ query: String) -> [SupplementSuggestion] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return all }
        var prefix: [SupplementSuggestion] = []
        var substring: [SupplementSuggestion] = []
        for item in all {
            let names = ([item.name] + item.aliases).map { $0.lowercased() }
            if names.contains(where: { $0.hasPrefix(q) || $0.split(separator: " ").contains { $0.hasPrefix(q) } }) {
                prefix.append(item)
            } else if names.contains(where: { $0.contains(q) }) {
                substring.append(item)
            }
        }
        return prefix + substring
    }
}
