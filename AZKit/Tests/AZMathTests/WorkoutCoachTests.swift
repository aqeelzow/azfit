import AZModel
import Foundation
import Testing

@testable import AZMath

private let library = Library.standard
private func lift(_ id: String) throws -> Exercise { try #require(library.exercise(id)) }
private func lb(_ pounds: Double) -> Double { UnitSystem.canadian.loadKg(pounds) }

@Suite struct LiftLoadsTests {
    @Test func stepsFollowTheUnitAndTheEquipment() throws {
        #expect(LiftLoads.step(for: try lift("barbell_bench_press"), units: .british) == 2.5)
        #expect(LiftLoads.step(for: try lift("dumbbell_curl"), units: .british) == 2)
        #expect(abs(LiftLoads.step(for: try lift("dumbbell_curl"), units: .canadian) - lb(5)) < 0.001)
    }

    @Test func plannedKgShowsAsALoadableWeight() throws {
        let bench = try lift("barbell_bench_press")
        #expect(LiftLoads.label(LiftLoads.shown(50, for: bench, units: .canadian), units: .canadian) == "110 lb")
        #expect(LiftLoads.label(LiftLoads.shown(lb(101), for: bench, units: .canadian), units: .canadian) == "101 lb")
        #expect(LiftLoads.label(LiftLoads.shown(22, for: try lift("dumbbell_curl"), units: .canadian), units: .canadian) == "50 lb")
        #expect(LiftLoads.label(LiftLoads.shown(22, for: try lift("dumbbell_curl"), units: .british), units: .british) == "22 kg")
    }
}

@Suite struct StartingWeightTests {
    let sam = StartingWeight.Person(bodyWeightKg: 80, sex: .male)

    func fill(
        _ id: String, index: Int = 0, coached: Double? = nil, planned: Double? = nil, previous: [Double] = [],
        person: StartingWeight.Person? = nil, units: UnitSystem = .canadian
    ) throws -> StartingWeight.Fill {
        StartingWeight.fill(
            try lift(id), index: index, repMax: 8, coachedKg: coached, plannedKg: planned, previousKg: previous, person: person ?? sam,
            units: units)
    }

    @Test func coachingThenThePlanThenLastTimeThenAGuess() throws {
        #expect(try fill("barbell_bench_press", coached: 50, planned: 60, previous: [70]).source == .coaching)
        #expect(try fill("barbell_bench_press", planned: lb(135), previous: [70]).source == .planned)
        #expect(try fill("barbell_bench_press", index: 1, previous: [70, 72.5]).loadKg == 72.5)
        #expect(try fill("barbell_bench_press", index: 3, previous: [70, 72.5]).loadKg == 72.5)
        #expect(try fill("barbell_bench_press").source == .bodyWeight)
    }

    @Test func bodyweightExercisesFillZero() throws {
        #expect(try fill("pull_up") == StartingWeight.Fill(loadKg: 0, source: .noWeightNeeded))
    }

    @Test func aRelatedLiftBeatsBodyWeightAndErrsLight() throws {
        let person = StartingWeight.Person(bodyWeightKg: 80, sex: .male, lifts: ["barbell_bench_press": 100, "back_squat": 150])
        let guess = try fill("incline_barbell_press", person: person)
        #expect(guess.source == .relatedLift(try lift("barbell_bench_press").name))
        // A 100 kg bench means about 85 kg on the incline, so 8 reps with 2 left is about 64 kg. The guess is under that.
        let kg = try #require(guess.loadKg)
        #expect(kg > 45 && kg < 60)
    }

    @Test func guessesAreWeightsThatExist() throws {
        for exercise in library.exercises {
            for units in UnitSystem.allCases {
                let guess = StartingWeight.guess(exercise, reps: 10, person: sam, units: units)
                guard let kg = guess.loadKg, kg > 0 else { continue }
                let bar = LiftLoads.emptyBar(for: exercise, units: units)
                let step = LiftLoads.step(for: exercise, units: units)
                let steps = kg / step
                #expect(abs(steps - steps.rounded()) < 0.001, "\(exercise.id) \(kg)")
                #expect(kg >= (bar ?? step) - 0.001, "\(exercise.id)")
            }
        }
    }

    @Test func everyLoadedExerciseHasAShareAndNoneIsSpare() {
        let loaded = library.exercises.filter { !LiftLoads.isBodyweight($0) && !LiftLoads.isAssistance($0) }.map(\.id)
        #expect(Set(loaded) == Set(StartingWeight.shares.keys))
    }

    @Test func lighterForWomenAndWhenSexIsUnknown() throws {
        let woman = StartingWeight.Person(bodyWeightKg: 80, sex: .female)
        let unknown = StartingWeight.Person(bodyWeightKg: 80)
        let his = try #require(try fill("leg_press").loadKg)
        #expect(try #require(try fill("leg_press", person: woman).loadKg) < his)
        #expect(try fill("leg_press", person: unknown) == (try fill("leg_press", person: woman)))
    }

    @Test func emptyWithAReasonWhenNothingIsSensible() throws {
        #expect(try fill("barbell_bench_press", person: .init()).loadKg == nil)
        #expect(try fill("assisted_pull_up").loadKg == nil)
        // The bar alone is too much to assume for a light person's first press.
        let light = try fill("overhead_press", person: .init(bodyWeightKg: 48, sex: .female))
        #expect(light == .init(loadKg: nil, source: .unknown("The empty bar may be heavy. Start with a lighter one.")))
    }
}

@Suite struct SetCoachTests {
    func situation(
        id: String = "barbell_bench_press", range: ClosedRange<Int> = 6...8, sets: Int = 3, _ done: [(Double, Int, Double?)],
        planned: Double? = nil, guess: Bool = false, units: UnitSystem = .canadian, mayAdjust: Bool = true,
        asked: Set<SetCoach.Question.Kind> = []
    ) throws -> SetCoach.Situation {
        let exercise = try lift(id)
        return SetCoach.Situation(
            exercise: exercise, name: exercise.name, sets: sets, repMin: range.lowerBound, repMax: range.upperBound,
            done: done.map { .init(loadKg: units.loadKg($0.0), reps: $0.1, rir: $0.2) }, plannedKg: planned, startedFromGuess: guess,
            units: units, mayAdjust: mayAdjust, asked: asked)
    }

    func advise(_ s: SetCoach.Situation) throws -> SetCoach.Advice { try #require(SetCoach.advise(s)) }
    func next(_ a: SetCoach.Advice, _ units: UnitSystem = .canadian) -> Double { (units.loadValue(a.nextLoadKg) * 100).rounded() / 100 }

    @Test func theExercisesOwnTargetSetsWhatCountsAsEasy() throws {
        // 7 reps with 1 left: on target at RIR 1, but one rep over the effort aimed for at RIR 0.
        var s = try situation([(100, 7, 1)])
        let atTwo = try advise(s)
        s.targetRIR = 1
        let atOne = try advise(s)
        s.targetRIR = 0
        let atZero = try advise(s)
        #expect(atTwo.message != atOne.message || atOne.message != atZero.message || atTwo.call != atZero.call)
        // Four left on the last rep of the range is easy at any target under 4.
        var easy = try situation([(100, 8, 3)], units: .british)
        easy.targetRIR = 3
        #expect(try advise(easy).call == .keep)
        easy.targetRIR = 1
        #expect(try advise(easy).call == .raiseLoad)
    }

    @Test func nothingBeforeTheFirstSet() throws {
        #expect(SetCoach.advise(try situation([])) == nil)
    }

    @Test func aboveTheRangeGoesUpWithTheNumbers() throws {
        let a = try advise(try situation(range: 8...10, [(100, 12, 3)]))
        #expect(a.call == .raiseLoad && next(a) == 105)
        #expect(a.message == "You got 12 at 100 lb with 3 left. Go to 105.")
        #expect(a.question == nil)
    }

    @Test func topOfTheRangeWithPlentyLeftGoesUp() throws {
        let a = try advise(try situation([(100, 8, 4)], units: .british))
        #expect(a.call == .raiseLoad && next(a, .british) == 102.5)
    }

    @Test func onTargetStays() throws {
        let a = try advise(try situation([(100, 7, 2)]))
        #expect(a.call == .keep && next(a) == 100 && a.nextReps == 8 && a.question == nil)
    }

    @Test func belowTheRangeDrops5To10Percent() throws {
        let short = try advise(try situation([(100, 5, 2)]))
        #expect(short.call == .lowerLoad && next(short) == 95)
        let shorter = try advise(try situation(range: 8...10, [(100, 6, 0)]))
        #expect(next(shorter) == 90)
    }

    @Test func tooHardInRangeDrops() throws {
        #expect(try advise(try situation([(100, 6, 0)])).call == .lowerLoad)
        let fewer = try advise(try situation([(100, 8, 2), (100, 6, 1)]))
        #expect(fewer.call == .lowerReps && next(fewer) == 100 && fewer.nextReps == 6)
        // All 8, but to failure: the weight is right, so it's reps that come down.
        #expect(try advise(try situation([(100, 8, 0)])).call == .lowerReps)
    }

    @Test func noRIRJudgesOnRepsOnly() throws {
        #expect(try advise(try situation([(100, 9, nil)])).call == .raiseLoad)
        #expect(try advise(try situation([(100, 7, nil)])).call == .keep)
        #expect(try advise(try situation([(100, 5, nil)])).call == .lowerLoad)
        #expect(try !advise(try situation([(100, 9, nil)])).message.contains("left"))
    }

    @Test func stoppingEarlyWithPlentyLeftIsNotTooHeavy() throws {
        let a = try advise(try situation([(100, 5, 4)]))
        #expect(a.call == .keep && next(a) == 100)
    }

    @Test func twoSetsFarBelowInARowStops() throws {
        let a = try advise(try situation(range: 8...10, [(100, 5, 0), (90, 5, 0)]))
        #expect(a.call == .stop && a.message.contains("Two sets in a row") && a.question == nil)
    }

    @Test func lastSetSpeaksAboutNextTimeAndAsksNothing() throws {
        let all = try advise(try situation([(100, 8, 2), (100, 8, 2), (100, 8, 2)], planned: lb(100)))
        #expect(all.exerciseDone && all.question == nil && all.message.contains("more weight next time"))
        let short = try advise(try situation([(100, 8, 2), (100, 6, 1), (100, 4, 0)]))
        #expect(short.message.contains("lighter start next time"))
    }

    @Test func lightDumbbellsAddRepsBeforeABigJump() throws {
        let a = try advise(try situation(id: "dumbbell_lateral_raise", range: 12...15, [(10, 15, 4)]))
        #expect(next(a) == 10 && a.nextReps == 17)
        #expect(try advise(try situation(id: "dumbbell_lateral_raise", range: 12...15, [(10, 15, 3)])).nextReps == 17)
        // A guess with 4 or more left was too light, so it moves now.
        #expect(next(try advise(try situation(id: "dumbbell_lateral_raise", range: 12...15, [(10, 15, 4)], guess: true))) == 15)
        // At 17 the jump is the only way on.
        #expect(next(try advise(try situation(id: "dumbbell_lateral_raise", range: 12...15, [(10, 17, 4)]))) == 15)
        let short = try advise(try situation(id: "dumbbell_lateral_raise", range: 12...15, [(10, 10, 1)]))
        #expect(short.call == .lowerReps && next(short) == 10)
    }

    @Test func bodyweightChangesReps() throws {
        let a = try advise(try situation(id: "push_up", range: 8...12, [(0, 14, 3)]))
        #expect(a.nextLoadKg == 0 && a.nextReps == 14 && !a.message.contains("0 lb"))
        #expect(try advise(try situation(id: "push_up", range: 8...12, [(0, 6, 1)])).nextLoadKg == 0)
    }

    @Test func assistanceWorksBackwards() throws {
        let up = try advise(try situation(id: "assisted_pull_up", range: 6...8, [(60, 10, 3)]))
        #expect(next(up) == 55 && up.message.contains("Cut the help to 55"))
        #expect(next(try advise(try situation(id: "assisted_pull_up", range: 6...8, [(60, 4, 0)]))) == 65)
    }

    @Test func neverBelowTheEmptyBar() throws {
        #expect(next(try advise(try situation([(45, 5, 0)]))) == 45)
        #expect(next(try advise(try situation(range: 8...10, [(50, 5, 0)]))) == 45)
    }

    @Test func aGuessThatWasFarTooLightMovesFaster() throws {
        #expect(next(try advise(try situation([(100, 12, 4)], guess: true))) == 110)
        #expect(next(try advise(try situation([(100, 12, 4)]))) == 105)
    }

    // MARK: Questions

    @Test func easyIsAskedOnlyWhenItWouldChangeTheCall() throws {
        let s = try situation([(100, 8, nil)])
        let q = try #require(try advise(s).question)
        #expect(q.kind == .easy && q.answers == [.yes, .no, .chat])
        #expect(try advise(try situation([(100, 7, nil)])).question == nil)
        #expect(try advise(try situation([(100, 8, 2)])).question == nil)
        #expect(try advise(try situation([(100, 8, nil)], asked: [.easy])).question == nil)
        let yes = try #require(SetCoach.advise(s, answered: .yes))
        #expect(yes.call == .raiseLoad && next(yes) == 105)
        let no = try #require(SetCoach.advise(s, answered: .no))
        #expect(next(no) == 100)
        #expect(SetCoach.advise(s, answered: .chat) == nil)
    }

    @Test func goUpIsAskedWhenItIsClose() throws {
        let s = try situation([(100, 8, 3)])
        let a = try advise(s)
        #expect(next(a) == 100 && a.question?.kind == .goUp && a.question?.text.contains("Ready to go up to 105?") == true)
        #expect(next(try #require(SetCoach.advise(s, answered: .goUp))) == 105)
        #expect(next(try #require(SetCoach.advise(s, answered: .stay))) == 100)
    }

    @Test func painOrTiredAfterACollapse() throws {
        let s = try situation(range: 8...10, [(100, 5, 0)])
        #expect(try advise(s).question?.answers == [.pain, .tired, .chat])
        let pain = try #require(SetCoach.advise(s, answered: .pain))
        #expect(pain.call == .stop && pain.message.contains("see a professional"))
        let tired = try #require(SetCoach.advise(s, answered: .tired))
        #expect(next(tired) == 90 && tired.extraRestS == 60)
    }

    @Test func withTheSwitchOffDivAsksFirst() throws {
        let up = try advise(try situation(range: 8...10, [(100, 12, 3)], mayAdjust: false, asked: [.goUp]))
        #expect(next(up) == 100 && up.question?.kind == .goUp)
        let down = try advise(try situation([(100, 5, 2)], mayAdjust: false))
        #expect(next(down) == 100 && down.question?.answers == [.drop, .stay, .chat])
    }

    @Test func suggestionsFitTheExercise() throws {
        #expect(
            SetCoach.suggestions(for: try lift("overhead_press")) == [
                "Should I go to failure?", "Is this weight right?", "My shoulder hurts", "What can I do instead?",
            ])
        #expect(SetCoach.suggestions(for: try lift("push_up")).contains("How do I make this harder?"))
    }

    @Test func copyHasNoExclamationsOrLongDashes() throws {
        for reps in 1...14 {
            for rir in [nil, 0, 1, 2, 3, 4.0] {
                for sets in [1, 3] {
                    let a = try advise(try situation(sets: sets, [(100, reps, rir)]))
                    let text = a.message + (a.question?.text ?? "")
                    #expect(!text.contains("!") && !text.contains("\u{2014}") && !text.isEmpty)
                }
            }
        }
    }

    /// The same situations Div's in-workout evals use, where code and Div should agree.
    @Test func agreesWithTheInWorkoutEvals() throws {
        for (name, allowed) in [
            ("below-range", [InWorkoutOutput.Call.lowerLoad]), ("on-track", [.keep]), ("reps-dropping", [.lowerReps, .lowerLoad]),
            ("too-easy", [.raiseLoad, .keep]),
        ] {
            let r = try fixture("in-workout", name, key: "request", as: InWorkoutRequest.self)
            let a = try advise(
                SetCoach.Situation(
                    exercise: library.exercise(named: r.exercise), name: r.exercise, sets: r.prescribed.sets, repMin: r.prescribed.repMin,
                    repMax: r.prescribed.repMax, targetRIR: r.prescribed.rir, done: r.done, plannedKg: r.prescribed.loadKg, units: .british)
            )
            #expect(allowed.contains(a.call), "\(name)")
        }
    }
}
