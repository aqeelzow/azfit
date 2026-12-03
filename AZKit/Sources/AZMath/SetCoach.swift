import AZModel
import Foundation

/// Div's coaching between sets, worked out on the phone the moment a set is logged (D-041). It applies the rules in
/// Div/prompts/jobs/in-workout.md without a model, so it's instant and works with the Mac off. It's for the rest of
/// today's session only: the session review still sets the plan's loads.
public enum SetCoach {
    /// The exercise in progress.
    public struct Situation: Sendable, Equatable {
        public var exercise: Exercise?
        public var name: String
        public var sets: Int
        public var repMin: Int
        public var repMax: Int
        /// How many reps to leave, from the plan.
        public var targetRIR: Double
        /// Today's sets, in order. A set whose effort the person didn't give has no RIR (D-036).
        public var done: [SessionReport.PerformedSet]
        /// Heaviest load planned for the exercise, when the plan has one.
        public var plannedKg: Double?
        /// The first set's weight was Div's guess, so it may be well off.
        public var startedFromGuess: Bool
        public var units: UnitSystem
        /// The person's "Reps, weight and rest" switch. Off: Div asks before changing the next set (D-009).
        public var mayAdjust: Bool
        /// Questions already asked in this exercise. Each is asked once.
        public var asked: Set<Question.Kind>

        public init(
            exercise: Exercise?, name: String, sets: Int, repMin: Int, repMax: Int, targetRIR: Double = 2,
            done: [SessionReport.PerformedSet], plannedKg: Double? = nil, startedFromGuess: Bool = false, units: UnitSystem,
            mayAdjust: Bool = true, asked: Set<Question.Kind> = []
        ) {
            self.exercise = exercise
            self.name = name
            self.sets = sets
            self.repMin = repMin
            self.repMax = repMax
            self.targetRIR = targetRIR
            self.done = done
            self.plannedKg = plannedKg
            self.startedFromGuess = startedFromGuess
            self.units = units
            self.mayAdjust = mayAdjust
            self.asked = asked
        }

        var step: Double { LiftLoads.step(for: exercise, units: units) }
        var setsLeft: Int { max(sets - done.count, 0) }
        func label(_ kg: Double) -> String { LiftLoads.label(kg, units: units) }
        func number(_ kg: Double) -> String { LiftLoads.text(kg, units: units) }
    }

    /// What Div says after a set, and the next set that goes with it.
    public struct Advice: Sendable, Equatable {
        public var call: InWorkoutOutput.Call
        public var nextLoadKg: Double
        public var nextReps: Int
        /// Rest to add to the usual, when the reps are falling fast.
        public var extraRestS: Int
        /// One short line with the numbers.
        public var message: String
        /// The exercise's sets are all done, so this is about next time.
        public var exerciseDone: Bool
        public var question: Question?
    }

    /// Something only the person knows that would change the call.
    public struct Question: Sendable, Equatable {
        public enum Kind: String, Codable, Sendable { case easy, goUp, goDown, painOrTired }

        public enum Answer: String, Codable, Sendable {
            case yes
            case no
            case goUp
            case drop
            case stay
            case pain
            case tired
            case chat

            public var title: String {
                switch self {
                case .yes: "Yes"
                case .no: "No"
                case .goUp: "Go up"
                case .drop: "Drop"
                case .stay: "Stay"
                case .pain: "Pain"
                case .tired: "Tired"
                case .chat: "Chat"
                }
            }
        }

        public var kind: Kind
        public var text: String

        /// The buttons, "Chat" always last.
        public var answers: [Answer] {
            switch kind {
            case .easy: [.yes, .no, .chat]
            case .goUp: [.goUp, .stay, .chat]
            case .goDown: [.drop, .stay, .chat]
            case .painOrTired: [.pain, .tired, .chat]
            }
        }
    }

    /// RIR saved when the person says a set was easy: the picker's "4+".
    public static let easyRIR = 4.0
    /// This far under the range is falling apart, not just short.
    static let farBelow = 3

    /// The call after the last set in `done`. Nil before the first set.
    public static func advise(_ s: Situation) -> Advice? {
        guard let last = s.done.last else { return nil }
        let call = decide(s, last)
        let question = s.setsLeft > 0 ? question(for: s, last, call) : nil
        // "Reps, weight and rest" off: the weight stays until the person says yes.
        var advice = advice(s, last, call, waiting: !s.mayAdjust)
        advice.question = question
        return advice
    }

    /// The advice once the person answered. "Yes, easy" reads the last set as having 4 or more left, which the caller also
    /// saves on that set. Nil for `chat`, which changes nothing.
    public static func advise(_ s: Situation, answered answer: Question.Answer) -> Advice? {
        guard var last = s.done.last else { return nil }
        switch answer {
        case .chat: return nil
        case .yes:
            var easy = s
            last.rir = easyRIR
            easy.done[easy.done.count - 1] = last
            return advice(easy, last, .raiseLoad, waiting: false)
        case .goUp: return advice(s, last, .raiseLoad, waiting: false)
        case .no, .stay:
            var same = advice(s, last, .keep, waiting: false)
            same.message =
                same.nextLoadKg > 0 ? "Staying at \(s.label(same.nextLoadKg)). Aim for \(same.nextReps)." : "Aim for \(same.nextReps)."
            return same
        case .drop: return advice(s, last, .lowerLoad, waiting: false)
        case .tired:
            var lighter = advice(s, last, .lowerLoad, waiting: false)
            lighter.extraRestS = 60
            lighter.message =
                lighter.nextLoadKg == last.loadKg
                ? "Take an extra minute, then go for \(lighter.nextReps)."
                : "Take an extra minute, then \(s.label(lighter.nextLoadKg)) for \(lighter.nextReps)."
            return lighter
        case .pain:
            return Advice(
                call: .stop, nextLoadKg: last.loadKg, nextReps: last.reps, extraRestS: 0,
                message: "Stop \(s.name) here for today. If the pain is sharp, gets worse or doesn't settle, see a professional.",
                exerciseDone: s.setsLeft == 0, question: nil)
        }
    }

    /// Questions worth a tap in Ask Div, for this exercise.
    public static func suggestions(for exercise: Exercise?) -> [String] {
        let weight = LiftLoads.isBodyweight(exercise) ? "How do I make this harder?" : "Is this weight right?"
        let joint = exercise?.jointStress.first?.replacingOccurrences(of: "_", with: " ")
        return ["Should I go to failure?", weight, joint.map { "My \($0) hurts" } ?? "Something hurts", "What can I do instead?"]
    }

    // MARK: Rules

    private static func decide(_ s: Situation, _ last: SessionReport.PerformedSet) -> InWorkoutOutput.Call {
        let effort = last.rir.map { $0 - s.targetRIR }
        // The reps there would have been stopping where the plan says to.
        let atTarget = Double(last.reps) + (effort ?? 0)

        if isFarBelow(s, last), s.done.count > 1, isFarBelow(s, s.done[s.done.count - 2]) { return .stop }
        if last.reps < s.repMin {
            // Stopped early with plenty left isn't too heavy.
            return effort.map { $0 >= 1 } == true && atTarget >= Double(s.repMin) ? .keep : .lowerLoad
        }
        if last.reps > s.repMax, effort == nil || atTarget > Double(s.repMax) { return .raiseLoad }
        if last.reps >= s.repMax {
            if let effort, effort >= 2 { return .raiseLoad }
            if let effort, effort <= -2 { return .lowerReps }
            // No weight close enough to go up to, so a set with more in it earns reps instead.
            if let effort, effort >= 1, last.loadKg > 0, heavier(s, last) == nil { return .raiseLoad }
            return .keep
        }
        if let effort, effort <= -2 { return .lowerLoad }
        if let effort, effort <= -1 { return .lowerReps }
        // Two or more fewer than the set before at the same weight: the top of the range is out of reach now.
        if effort.map({ $0 < 1 }) != false, dropped(s, last) >= 2 { return .lowerReps }
        return .keep
    }

    private static func isFarBelow(_ s: Situation, _ set: SessionReport.PerformedSet) -> Bool {
        s.repMin - set.reps >= farBelow && (set.rir ?? 0) <= s.targetRIR
    }

    /// Reps lost since the set before, at the same weight.
    private static func dropped(_ s: Situation, _ last: SessionReport.PerformedSet) -> Int {
        guard s.done.count > 1, abs(s.done[s.done.count - 2].loadKg - last.loadKg) < 0.1 else { return 0 }
        return s.done[s.done.count - 2].reps - last.reps
    }

    /// Asked only when the answer would change the call, and once per exercise.
    private static func question(for s: Situation, _ last: SessionReport.PerformedSet, _ call: InWorkoutOutput.Call) -> Question? {
        func ask(_ kind: Question.Kind, _ text: String) -> Question? {
            s.asked.contains(kind) ? nil : Question(kind: kind, text: text)
        }
        let up = heavier(s, last)
        let down = lighter(s, last)
        if call == .lowerLoad, isFarBelow(s, last) || dropped(s, last) >= farBelow {
            let short = last.reps < s.repMin ? "\(last.reps) reps, under \(s.repMin)." : "\(last.reps) reps, down \(dropped(s, last))."
            if let question = ask(.painOrTired, "\(short) Any pain, or just tired?") { return question }
        }
        // With the switch off, a different weight always waits for the person, so this one isn't limited to once.
        if !s.mayAdjust, call == .raiseLoad, let up {
            return Question(kind: .goUp, text: "\(got(s, last)) \(moveUp(s, up, asking: true))")
        }
        if !s.mayAdjust, call == .lowerLoad, let down {
            return Question(kind: .goDown, text: "\(got(s, last)) \(moveDown(s, down, asking: true))")
        }
        guard call == .keep, last.reps >= s.repMax, up != nil || last.loadKg == 0 else { return nil }
        if last.rir == nil { return ask(.easy, "\(got(s, last)) Did that feel easy?") }
        if let rir = last.rir, rir > s.targetRIR, let up {
            return ask(.goUp, "\(got(s, last)) \(moveUp(s, up, asking: true))")
        }
        return nil
    }

    // MARK: The next set

    private static func advice(
        _ s: Situation, _ last: SessionReport.PerformedSet, _ call: InWorkoutOutput.Call, waiting: Bool
    ) -> Advice {
        var out = Advice(
            call: call, nextLoadKg: last.loadKg, nextReps: s.repMax, extraRestS: 0, message: "", exerciseDone: s.setsLeft == 0,
            question: nil)
        let got = got(s, last)
        switch call {
        case .keep:
            let under = last.reps < s.repMin
            out.message =
                under
                ? "\(got) There was more there, so same weight and go for \(s.repMax)."
                : last.loadKg > 0
                    ? "\(got) Stay at \(s.number(last.loadKg)) and aim for \(s.repMax)." : "\(got) Same again, aim for \(s.repMax)."
        case .raiseLoad:
            if let up = heavier(s, last) {
                if !waiting { out.nextLoadKg = up }
                out.nextReps = waiting ? s.repMax : s.repMin == s.repMax ? s.repMax : max(s.repMin, min(s.repMax, last.reps - 1))
                out.message = "\(got) \(moveUp(s, up, asking: false))"
            } else {
                out.call = .keep
                out.nextReps = s.repMax + 2
                out.message =
                    last.loadKg > 0
                    ? "\(got) The next weight up is a big jump, so stay and go for \(out.nextReps)." : "\(got) Go for \(out.nextReps)."
            }
        case .lowerReps:
            out.nextReps = fewerReps(s, last)
            if out.nextReps == s.repMax { out.call = .keep }
            out.message =
                last.loadKg > 0 ? "\(got) Same weight, aim for \(out.nextReps)." : "\(got) Aim for \(out.nextReps) next."
        case .lowerLoad:
            out.extraRestS = dropped(s, last) >= farBelow || isFarBelow(s, last) ? 60 : 0
            if let down = lighter(s, last) {
                if !waiting { out.nextLoadKg = down }
                out.nextReps = s.repMin == s.repMax ? s.repMax : (s.repMin + s.repMax) / 2
                out.message = "\(got) \(moveDown(s, down, asking: false))"
            } else {
                out.call = .lowerReps
                out.nextReps = max(1, min(last.reps, s.repMax))
                out.message = "\(got) Take your rest and aim for \(out.nextReps)."
            }
        case .stop:
            out.nextReps = last.reps
            out.message =
                "Two sets in a row well under \(s.repMin). Stop \(s.name) here for today. If it's pain and it's sharp or doesn't settle, see a professional."
        }
        if out.exerciseDone, call != .stop { out.message = nextTime(s, last, call) }
        return out
    }

    /// After an exercise's last set: what today likely means for next time. The plan isn't touched, the session review
    /// settles it.
    private static func nextTime(_ s: Situation, _ last: SessionReport.PerformedSet, _ call: InWorkoutOutput.Call) -> String {
        let reachedTop = s.done.count >= s.sets && s.done.allSatisfy { $0.reps >= s.repMax && $0.loadKg >= (s.plannedKg ?? 0) - 0.1 }
        if reachedTop, last.loadKg > 0, !LiftLoads.isAssistance(s.exercise) {
            return "\(s.name): every set reached \(s.repMax). That points to more weight next time."
        }
        let finish = "\(s.name): \(short(s, last)) to finish."
        switch call {
        case .raiseLoad: return "\(finish) That points up for next time."
        case .lowerLoad: return last.loadKg > 0 ? "\(finish) Likely a lighter start next time." : "\(finish) Likely fewer reps next time."
        case .keep, .lowerReps, .stop: return "\(finish) Likely the same next time, with \(s.repMax) on every set."
        }
    }

    /// The smallest jump up, or 10% when a guess turned out far too light. Nil when the next weight is more than 20% away
    /// and there are still reps to add first, or nothing is loaded at all.
    private static func heavier(_ s: Situation, _ last: SessionReport.PerformedSet) -> Double? {
        let load = last.loadKg
        if LiftLoads.isAssistance(s.exercise) { return load > 0.1 ? max(0, load - s.step) : nil }
        guard load > 0 else { return nil }
        let smallest = load + s.step
        let farTooLight = s.startedFromGuess && (last.rir ?? 0) >= easyRIR
        if s.step / load > 0.2, last.reps < s.repMax + 2, !farTooLight { return nil }
        let surplus = Double(last.reps) + max(0, (last.rir ?? s.targetRIR) - s.targetRIR) - Double(s.repMax)
        guard s.startedFromGuess, surplus >= 4 else { return smallest }
        return max(smallest, load + LiftLoads.roundedDown(load * 0.1, step: s.step))
    }

    /// 5 to 10% lighter at a weight that exists, at least one step. Nil when that would be more than 20%, so reps come down
    /// instead.
    private static func lighter(_ s: Situation, _ last: SessionReport.PerformedSet) -> Double? {
        let load = last.loadKg
        if LiftLoads.isAssistance(s.exercise) { return load + s.step }
        guard load > 0, s.step / load <= 0.2 else { return nil }
        let share = s.repMin - last.reps >= 2 ? 0.1 : 0.05
        let target = load - max(s.step, LiftLoads.rounded(load * share, step: s.step))
        if let bar = s.exercise.flatMap({ LiftLoads.emptyBar(for: $0, units: s.units) }), target < bar - 0.1 {
            return load > bar + 0.1 ? bar : nil
        }
        return target > 0 ? target : nil
    }

    /// What they can do at the planned effort, usually the last set's reps, and at least the bottom of the range.
    private static func fewerReps(_ s: Situation, _ last: SessionReport.PerformedSet) -> Int {
        let effort = last.rir.map { Int(($0 - s.targetRIR).rounded()) } ?? 0
        return max(s.repMin, min(s.repMax - 1, last.reps + min(effort + 1, 0)))
    }

    // MARK: Words

    /// "You got 12 at 100 lb with 3 left."
    private static func got(_ s: Situation, _ last: SessionReport.PerformedSet) -> String { "You got \(short(s, last))." }

    private static func short(_ s: Situation, _ last: SessionReport.PerformedSet) -> String {
        var text = "\(last.reps)"
        if last.loadKg > 0 {
            text += LiftLoads.isAssistance(s.exercise) ? " with \(s.label(last.loadKg)) of help" : " at \(s.label(last.loadKg))"
        }
        if let rir = last.rir {
            let left = rir >= 4 ? "4 or more left" : rir <= 0 ? "none left" : "\(Int(rir)) left"
            text += text.contains(" with ") ? " and \(left)" : " with \(left)"
        }
        return text
    }

    private static func moveUp(_ s: Situation, _ kg: Double, asking: Bool) -> String {
        if LiftLoads.isAssistance(s.exercise) {
            return asking ? "Ready for \(s.number(kg)) of help?" : "Cut the help to \(s.number(kg))."
        }
        return asking ? "Ready to go up to \(s.number(kg))?" : "Go to \(s.number(kg))."
    }

    private static func moveDown(_ s: Situation, _ kg: Double, asking: Bool) -> String {
        if LiftLoads.isAssistance(s.exercise) {
            return asking ? "Take \(s.number(kg)) of help?" : "Take \(s.number(kg)) of help."
        }
        return asking ? "Drop to \(s.number(kg))?" : "Drop to \(s.number(kg))."
    }
}
