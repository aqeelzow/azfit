// Chat with Div (Div/prompts/jobs/chat.md). Unlike the other jobs, chat gets no snapshot: Div looks things up
// with read tools served by the bridge over MCP (D-021), from a `DivData`.

public struct ChatRequest: Codable, Sendable, Equatable {
    public var message: String
    /// The conversation so far, oldest first.
    public var history: [ChatMessage]
    /// What they're doing right now, when they ask in the middle of a workout (D-041). Optional on the wire: an older
    /// phone doesn't send it and an older bridge ignores it.
    public var workout: WorkoutContext?

    public init(message: String, history: [ChatMessage] = [], workout: WorkoutContext? = nil) {
        self.message = message
        self.history = history
        self.workout = workout
    }
}

/// The exercise in progress as the workout screen shows it. Weights are in the person's unit, as text, so Div can quote
/// them as they are. Anything not known is left out, never filled in.
public struct WorkoutContext: Codable, Sendable, Equatable {
    public var session: String
    public var exercise: String
    /// "kg" or "lb".
    public var liftUnit: String
    public var sets: Int
    public var repMin: Int
    public var repMax: Int
    /// Reps the plan says to leave in reserve.
    public var targetRir: Double
    /// "100 lb". Missing when the plan has no weight for it yet.
    public var plannedLoad: String?
    /// Today's sets of this exercise, in order.
    public var done: [DoneSet]
    /// What's in the weight field for the next set, and where it came from ("your plan", "Div's starting guess").
    public var nextLoad: String?
    public var nextLoadFrom: String?
    public var nextReps: Int?
    /// What the app's coaching (Div) said after the last set.
    public var coaching: String?
    /// The question Div just asked that they answered with "Chat".
    public var question: String?
    /// Seconds of rest left. Missing when no rest is running.
    public var restLeftS: Int?
    /// The exercises still to come, in order.
    public var upNext: [String]

    public struct DoneSet: Codable, Sendable, Equatable {
        /// "100 lb"
        public var load: String
        public var reps: Int
        /// Missing when the person didn't say.
        public var rir: Double?

        public init(load: String, reps: Int, rir: Double? = nil) {
            self.load = load
            self.reps = reps
            self.rir = rir
        }
    }

    public init(
        session: String, exercise: String, liftUnit: String, sets: Int, repMin: Int, repMax: Int, targetRir: Double,
        plannedLoad: String? = nil, done: [DoneSet] = [], nextLoad: String? = nil, nextLoadFrom: String? = nil, nextReps: Int? = nil,
        coaching: String? = nil, question: String? = nil, restLeftS: Int? = nil, upNext: [String] = []
    ) {
        self.session = session
        self.exercise = exercise
        self.liftUnit = liftUnit
        self.sets = sets
        self.repMin = repMin
        self.repMax = repMax
        self.targetRir = targetRir
        self.plannedLoad = plannedLoad
        self.done = done
        self.nextLoad = nextLoad
        self.nextLoadFrom = nextLoadFrom
        self.nextReps = nextReps
        self.coaching = coaching
        self.question = question
        self.restLeftS = restLeftS
        self.upNext = upNext
    }
}

public struct ChatMessage: Codable, Sendable, Equatable {
    public enum Role: String, Codable, Sendable {
        case user
        case div
    }

    public var role: Role
    public var text: String

    public init(role: Role, text: String) {
        self.role = role
        self.text = text
    }
}

/// What Div returns in chat (Div/schemas/chat.json).
public struct ChatOutput: Codable, Sendable, Equatable {
    public var reply: String
    public var changes: [Proposal]
    /// Lasting facts the person shared ("Left shoulder tight overhead"), for "What Div knows".
    public var remember: [String]

    public init(reply: String, changes: [Proposal] = [], remember: [String] = []) {
        self.reply = reply
        self.changes = changes
        self.remember = remember
    }
}

/// The data Div's read tools answer from. Today the bridge builds it from what the phone sends; once sync exists
/// it comes from the bridge's copy of the database (AZStore).
public struct DivData: Codable, Sendable, Equatable {
    /// YYYY-MM-DD. Tools count "the last N days" back from this.
    public var today: String
    public var profile: Profile
    public var memories: [Memory]
    public var plan: [PlannedSession]
    public var weighIns: [WeighIn]
    public var waist: [WaistMeasurement]
    public var days: [FoodDay]
    public var workouts: [Workout]
    public var divLog: [LogEntry]
    /// Exercises Div added that the library doesn't have, so `search_exercises` finds them.
    public var customExercises: [CustomExercise]?

    public struct Profile: Codable, Sendable, Equatable {
        public var name: String?
        public var age: Int
        public var heightCm: Double
        public var goal: Goal
        public var targetRatePctPerWeek: Double
        public var caloriesKcal: Int
        public var proteinGPerKg: Double
        public var calorieFloorKcal: Int
        public var kidneyDisease: Bool
        /// Who set the current targets: "onboarding", "div" or "person".
        public var targetsSetBy: String?
        /// Fat and water the person chose. Missing: fat is a quarter of calories, water about 35 ml per kg.
        public var fatG: Int?
        public var waterMl: Int?
        /// The calories before the current target, when there was one.
        public var previousCaloriesKcal: Int?
        /// The units the person uses: "kg", "lb" or "stone" for body weight, and "kg" or "lb" for lifts. Div writes its
        /// text in these. The JSON numbers keep their kg names.
        public var bodyWeightUnit: String?
        public var liftUnit: String?
    }

    public struct Memory: Codable, Sendable, Equatable {
        public var text: String
        /// "onboarding", "chat" or "learned".
        public var source: String
        public var date: String?
    }

    public struct PlannedSession: Codable, Sendable, Equatable {
        /// Weekday, e.g. "Monday".
        public var day: String
        public var name: String
        public var exercises: [PlannedExercise]
    }

    public struct PlannedExercise: Codable, Sendable, Equatable {
        public var exercise: String
        public var sets: Int
        public var repMin: Int
        public var repMax: Int
        public var loadKg: Double
        public var hitTopOfRangeSessions: Int?
        /// Reps to leave in the tank. Absent from older data: the default, 2.
        public var targetRir: Double?
    }

    public struct WeighIn: Codable, Sendable, Equatable {
        public var date: String
        public var kg: Double
    }

    public struct WaistMeasurement: Codable, Sendable, Equatable {
        public var date: String
        public var cm: Double
    }

    public struct FoodDay: Codable, Sendable, Equatable {
        public var date: String
        /// The person marked the day as fully logged.
        public var complete: Bool
        public var meals: [Meal]
    }

    public struct Meal: Codable, Sendable, Equatable {
        /// The meal's id, for `rename_meal`. Nil in older data.
        public var id: String? = nil
        /// "HH:mm". Nil when the person didn't log a time for it: Div must not guess one.
        public var time: String?
        public var name: String
        public var kcal: Double
        public var proteinG: Double
        public var carbsG: Double
        public var fatG: Double
    }

    public struct Workout: Codable, Sendable, Equatable {
        public var date: String
        public var name: String
        public var sets: [WorkoutSet]
    }

    public struct WorkoutSet: Codable, Sendable, Equatable {
        public var exercise: String
        public var loadKg: Double
        public var reps: Int
        /// Nil when the person didn't record it.
        public var rir: Double?
    }

    public struct LogEntry: Codable, Sendable, Equatable {
        public var date: String
        /// The Div job that made it, e.g. "weekly-review".
        public var job: String
        public var change: String
        public var reason: String
        public var evidence: [String]?
        /// "applied", "proposed" or "undone".
        public var status: String
    }
}
