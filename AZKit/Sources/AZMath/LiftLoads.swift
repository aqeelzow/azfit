import AZModel
import Foundation

/// The weights a person can actually pick: plates, dumbbells and pins, in their own unit. Everything is in kg here.
public enum LiftLoads {
    /// The smallest normal jump for an exercise: 5 lb, or 2.5 kg (2 kg for dumbbells).
    public static func step(for exercise: Exercise?, units: UnitSystem) -> Double {
        if units.liftLoad == .lb { return units.loadKg(5) }
        return isHandheld(exercise) ? 2 : 2.5
    }

    /// The empty bar, when the exercise uses one that has to be lifted. Nil for everything else.
    public static func emptyBar(for exercise: Exercise, units: UnitSystem) -> Double? {
        // One end of the bar stays on the floor, so people count the plates alone.
        if ["landmine_press", "t_bar_row"].contains(exercise.id) { return nil }
        switch exercise.equipment {
        case "barbell", "trap_bar": return units.liftLoad == .lb ? units.loadKg(45) : 20
        case "ez_bar": return units.liftLoad == .lb ? units.loadKg(15) : 7.5
        default: return nil
        }
    }

    /// The weight helps instead of loading, so more of it is easier.
    public static func isAssistance(_ exercise: Exercise?) -> Bool { exercise?.id == "assisted_pull_up" }

    public static func isBodyweight(_ exercise: Exercise?) -> Bool { exercise?.equipment == "bodyweight" }

    /// Two dumbbells, with the weight of one logged.
    public static func isPerHand(_ exercise: Exercise?) -> Bool {
        guard let exercise, exercise.equipment == "dumbbell" else { return false }
        let one = [
            "goblet_squat", "dumbbell_pullover", "overhead_dumbbell_extension", "dumbbell_row", "single_leg_rdl", "suitcase_carry",
            "dumbbell_kickback",
        ]
        return !one.contains(exercise.id)
    }

    /// A planned load as the person would load it. The plan is kept in kg, so in pounds it can land between plates (50 kg
    /// is 110.2 lb): that goes to the nearest 2.5 lb, or 5 lb for dumbbells. A whole number of pounds is left alone.
    public static func shown(_ kg: Double, for exercise: Exercise?, units: UnitSystem) -> Double {
        guard units.liftLoad == .lb, kg > 0 else { return kg }
        let pounds = units.loadValue(kg)
        if abs(pounds - pounds.rounded()) < 0.02 { return units.loadKg(pounds.rounded()) }
        let step = isHandheld(exercise) ? 5.0 : 2.5
        return units.loadKg(max(step, (pounds / step).rounded() * step))
    }

    /// The number to show in a weight field, without a conversion's leftovers: 45.36 kg is "100".
    public static func text(_ kg: Double, units: UnitSystem) -> String {
        let value = (units.loadValue(kg) / 0.25).rounded() * 0.25
        return value == value.rounded() ? String(Int(value)) : String(format: "%g", value)
    }

    /// "100 lb"
    public static func label(_ kg: Double, units: UnitSystem) -> String {
        "\(text(kg, units: units)) \(units.liftLoad == .lb ? "lb" : "kg")"
    }

    static func roundedDown(_ kg: Double, step: Double) -> Double { (kg / step + 1e-6).rounded(.down) * step }
    static func rounded(_ kg: Double, step: Double) -> Double { (kg / step).rounded() * step }

    private static func isHandheld(_ exercise: Exercise?) -> Bool {
        exercise?.equipment == "dumbbell" || exercise?.equipment == "kettlebell"
    }
}
