import Foundation

/// What happens to the weight given in onboarding when Apple Health filled it in. Health's whole history is read in when
/// onboarding finishes, and the reading that filled the box is part of it, so saving the box as well would give two
/// weigh-ins for one weighing. The starting calorie target uses the box either way.
public enum OnboardingWeighIn: Sendable, Equatable {
    /// Save it as today's weigh-in with the rest of onboarding.
    case saveNow
    /// It is Health's reading with this sample ID: save it only if that reading doesn't come in with Health's history.
    case unlessHealthBringsIt(UUID)

    /// `health` is the reading Health gave, when it gave one. Left as Health gave it means it shows the same in the
    /// person's units, so retyping the number shown doesn't count as a change.
    public static func plan(weightKg: Double, health: WeighIn?, units: UnitSystem) -> Self {
        guard let health, units.bodyWeightFields(weightKg) == units.bodyWeightFields(health.kg) else { return .saveNow }
        return .unlessHealthBringsIt(health.id)
    }

    /// Saved with the rest of onboarding.
    public var savesAtStart: Bool { self == .saveNow }

    /// After Health's history is read in, with the weigh-ins now stored: save it after all when Health's reading
    /// isn't among them.
    public func savesAfterImport(stored: [WeighIn]) -> Bool {
        switch self {
        case .saveNow: false
        case .unlessHealthBringsIt(let id): !stored.contains { $0.id == id }
        }
    }
}
