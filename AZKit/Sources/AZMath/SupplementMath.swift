import AZModel

/// Turns a supplement's dose into the unit a micronutrient is kept in (`Micronutrient.unit`).
public enum SupplementMath {
    /// Micrograms of vitamin D in one IU (40 IU is 1 µg).
    public static let mcgPerVitaminDIU = 0.025

    /// The dose in `micro`'s own unit, or nil when it can't be told: capsules, tablets, scoops and ml say nothing about
    /// the amount, and vitamin A in IU is ambiguous (retinol and beta-carotene differ), so neither counts.
    public static func amount(of micro: Micronutrient, in amount: Double, unit: SupplementUnit) -> Double? {
        guard amount.isFinite, amount > 0 else { return nil }
        let mcg: Double
        switch unit {
        case .g: mcg = amount * 1_000_000
        case .mg: mcg = amount * 1000
        case .mcg: mcg = amount
        case .iu:
            guard micro == .vitaminD else { return nil }
            mcg = amount * mcgPerVitaminDIU
        case .ml, .capsule, .tablet, .scoop: return nil
        }
        switch micro.unit {
        case "g": return mcg / 1_000_000
        case "mg": return mcg / 1000
        default: return mcg
        }
    }

    /// Whether a unit can count toward `micro`.
    public static func counts(_ micro: Micronutrient, unit: SupplementUnit) -> Bool {
        amount(of: micro, in: 1, unit: unit) != nil
    }

    /// The note for the edit form when the unit can't count, or nil.
    public static func note(for micro: Micronutrient, unit: SupplementUnit) -> String? {
        guard !counts(micro, unit: unit) else { return nil }
        let units = micro == .vitaminD ? "g, mg, \u{00B5}g or IU" : "g, mg or \u{00B5}g"
        return "Set the amount in \(units) to count it toward \(micro.title)."
    }
}
