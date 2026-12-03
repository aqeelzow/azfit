import Foundation

/// An exercise Div added because it isn't in the library: a name, the muscles it mainly works and its equipment. It
/// is synced like the rest of the person's data, and `Library.adding(_:)` puts it next to the shipped exercises.
public struct CustomExercise: Codable, Sendable, Equatable, Identifiable {
    /// "custom_" and the name as a slug. Plans and logged sets refer to the exercise by this.
    public var id: String
    public var name: String
    /// Library muscle IDs that get a full set. May be empty when Div didn't know.
    public var primaryMuscles: [String]
    /// A library equipment ID ("dumbbell", "cable") or "other".
    public var equipment: String
    public var createdAt: Date

    public init(id: String, name: String, primaryMuscles: [String] = [], equipment: String = "other", createdAt: Date = .now) {
        self.id = id
        self.name = name
        self.primaryMuscles = primaryMuscles
        self.equipment = equipment
        self.createdAt = createdAt
    }

    /// "Standing cable curl" to "custom_standing_cable_curl".
    public static func slug(_ name: String) -> String {
        "custom_" + ExerciseNames.tokens(name).joined(separator: "_")
    }

    /// The library entry for it: Title Case name, full credit to the main muscles, a middling fatigue cost, no joint flags.
    public var exercise: Exercise {
        Exercise(
            id: id, name: TitleCase.apply(name), pattern: primaryMuscles.count == 1 ? "isolation" : "custom",
            equipment: equipment, fatigueCost: 3, jointStress: [],
            muscles: Dictionary(primaryMuscles.map { ($0, 1.0) }, uniquingKeysWith: { first, _ in first }))
    }

    /// Why a custom exercise can't be made, or nil. `library` supplies the muscle and equipment IDs that exist.
    public static func problem(name: String, muscles: [String], equipment: String?, library: Library = .standard) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.count > 60 { return "An exercise name is 1 to 60 characters." }
        if ExerciseNames.tokens(trimmed).isEmpty { return "\"\(name)\" has no letters." }
        if muscles.count > 4 { return "Name at most 4 main muscles." }
        if let unknown = muscles.first(where: { library.muscle($0) == nil }) { return "\"\(unknown)\" isn't a muscle in the library." }
        if let equipment, normalizedEquipment(equipment, library: library) == nil {
            return "\"\(equipment)\" isn't equipment in the library (or \"other\")."
        }
        return nil
    }

    /// "EZ bar" to "ez_bar" when the library has it, "other" stays, anything else nil.
    public static func normalizedEquipment(_ text: String, library: Library = .standard) -> String? {
        let id = text.lowercased().trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "[ -]+", with: "_", options: .regularExpression)
        return id == "other" || library.exercises.contains { $0.equipment == id } ? id : nil
    }
}

extension Library {
    /// This library with `custom` exercises after the shipped ones. A custom ID that is already here is skipped.
    public func adding(_ custom: [CustomExercise]) -> Library {
        guard !custom.isEmpty else { return self }
        var copy = self
        let known = Set(exercises.map(\.id))
        copy.exercises += custom.map(\.exercise).filter { !known.contains($0.id) }
        return copy
    }

    /// Exercises whose names fit `query`, best first (all its words, then most words shared), for Div's search tool.
    public func search(_ query: String, muscle: String? = nil, limit: Int = 10) -> [Exercise] {
        let pool = muscle.map { m in exercises.filter { $0.muscles[m, default: 0] > 0 } } ?? exercises
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let muscle else { return [] }
            let share = { (e: Exercise) in -(e.muscles[muscle] ?? 0) }
            return Array(pool.sorted { (share($0), $0.name) < (share($1), $1.name) }.prefix(limit))
        }
        return ExerciseNames.search(query, among: pool.map(\.name), limit: limit).map { pool[$0] }
    }
}
