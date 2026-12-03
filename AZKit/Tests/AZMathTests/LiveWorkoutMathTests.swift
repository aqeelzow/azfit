import AZModel
import Foundation
import Testing

@testable import AZMath

private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

@Suite struct WorkoutClockTests {
    @Test func runsFromTheStartWithoutPauses() {
        let clock = WorkoutClock(startedAt: start)
        #expect(clock.elapsed(at: at(125)) == 125)
        #expect(clock.countsFrom == start)
        #expect(clock.elapsed(at: at(-5)) == 0)
    }

    @Test func pausingFreezesAndResumingSkipsThePause() {
        var clock = WorkoutClock(startedAt: start)
        clock.pause(at: at(60))
        #expect(clock.isPaused)
        #expect(clock.elapsed(at: at(60)) == 60)
        #expect(clock.elapsed(at: at(500)) == 60)
        // A second pause keeps the first one's start.
        clock.pause(at: at(90))
        let span = clock.resume(at: at(100))
        #expect(span == 40)
        #expect(!clock.isPaused)
        #expect(clock.elapsed(at: at(130)) == 90)
        #expect(clock.countsFrom == at(40))
        #expect(clock.startedAt == start)
    }

    @Test func pausesAddUpAndResumingARunningClockDoesNothing() {
        var clock = WorkoutClock(startedAt: start)
        #expect(clock.resume(at: at(10)) == 0)
        clock.pause(at: at(10))
        clock.resume(at: at(20))
        clock.pause(at: at(50))
        clock.resume(at: at(80))
        #expect(clock.pausedTotal == 40)
        #expect(clock.elapsed(at: at(100)) == 60)
    }

    @Test func survivesEncoding() throws {
        var clock = WorkoutClock(startedAt: start, pausedTotal: 30)
        clock.pause(at: at(200))
        let decoded = try JSONDecoder().decode(WorkoutClock.self, from: JSONEncoder().encode(clock))
        #expect(decoded == clock)
    }
}

@Suite struct RestClockTests {
    @Test func countsDownAndStopsAtTheEnd() {
        #expect(RestClock.left(ends: at(90), at: at(30)) == 60)
        #expect(RestClock.left(ends: at(90), at: at(90)) == nil)
        #expect(RestClock.left(ends: at(90), at: at(200)) == nil)
        #expect(RestClock.left(ends: nil, at: at(0)) == nil)
    }

    @Test func freezesWhilePaused() {
        #expect(RestClock.left(ends: at(90), at: at(500), pausedAt: at(60)) == 30)
        #expect(RestClock.fractionLeft(ends: at(90), length: 90, at: at(500), pausedAt: at(45)) == 0.5)
        #expect(RestClock.fractionLeft(ends: at(90), length: 90, at: at(100)) == 0)
        #expect(RestClock.fractionLeft(ends: at(90), length: 0, at: at(0)) == 0)
    }
}

@Suite struct WorkoutProgressTests {
    let push = [
        WorkoutProgress.Exercise(done: 4, total: 4), .init(done: 1, total: 4), .init(done: 0, total: 3), .init(done: 0, total: 5),
    ]

    @Test func findsTheExerciseInProgress() throws {
        let progress = WorkoutProgress(exercises: push)
        #expect(progress.current == 1)
        let next = try #require(progress.nextSet)
        #expect(next.number == 2 && next.of == 4)
        #expect(progress.setsDone == 5)
        #expect(progress.setsTotal == 16)
        #expect(!progress.isFinished)
    }

    @Test func segmentsFollowTheSets() {
        let segments = WorkoutProgress(exercises: push).segments()
        #expect(segments.count == 4)
        #expect(abs(segments.map(\.width).reduce(0, +) - 1) < 0.000_1)
        #expect(abs(segments[0].width - 0.25) < 0.000_1)
        #expect(segments[0].filled == 1)
        #expect(segments[1].filled == 0.25)
        #expect(segments[1].isCurrent)
        #expect(segments.filter(\.isCurrent).count == 1)
    }

    @Test func aOneSetExerciseStillShows() {
        let segments = WorkoutProgress(exercises: [.init(done: 0, total: 30), .init(done: 0, total: 1)]).segments(minimumWidth: 0.1)
        #expect(segments[1].width > 0.09)
    }

    @Test func extraSetsDontOverfill() {
        let progress = WorkoutProgress(exercises: [.init(done: 6, total: 4), .init(done: 0, total: 2)])
        #expect(progress.setsDone == 4)
        #expect(progress.segments()[0].filled == 1)
        #expect(progress.current == 1)
    }

    @Test func theChosenExerciseWins() throws {
        let progress = WorkoutProgress(exercises: push, current: 3)
        #expect(progress.current == 3)
        #expect(try #require(progress.nextSet).number == 1)
    }

    @Test func emptyExercisesAreDropped() {
        let progress = WorkoutProgress(exercises: [.init(done: 0, total: 0), .init(done: 1, total: 3)], current: 1)
        #expect(progress.exercises.count == 1)
        #expect(progress.current == 0)
    }

    @Test func finishedHasNoNextSet() {
        let progress = WorkoutProgress(exercises: [.init(done: 3, total: 3)])
        #expect(progress.isFinished)
        #expect(progress.current == nil)
        #expect(progress.nextSet == nil)
        #expect(progress.fraction == 1)
    }

    @Test func totalsOnlyMakeOneSegment() {
        let progress = WorkoutProgress(setsDone: 5, setsTotal: 16)
        #expect(progress.segments().count == 1)
        #expect(progress.fraction == 5.0 / 16)
        #expect(WorkoutProgress(setsDone: 0, setsTotal: 0).segments().isEmpty)
    }

    @Test func oneOfSixteenFillsAboutAFifteenth() {
        let progress = WorkoutProgress(exercises: [.init(done: 1, total: 4), .init(done: 0, total: 4), .init(done: 0, total: 8)])
        let filled = progress.segments().reduce(0) { $0 + $1.width * $1.filled }
        #expect(abs(filled - 1.0 / 16) < 0.001)
        #expect(progress.fraction == 1.0 / 16)
    }
}

@Suite struct TitleCaseTests {
    @Test(arguments: [
        ("Lat pulldown", "Lat Pulldown"),
        ("pull", "Pull"),
        ("RDL", "RDL"),
        ("single-leg RDL", "Single-Leg RDL"),
        ("EZ-bar curl", "EZ-Bar Curl"),
        ("farmer's walk", "Farmer's Walk"),
        ("rest of the day", "Rest of the Day"),
        ("the end of", "The End Of"),
        ("push/pull day", "Push/Pull Day"),
        ("3 x 10 squats", "3 x 10 Squats"),
        ("Upper body A", "Upper Body A"),
        ("", ""),
    ])
    func names(_ input: String, _ expected: String) {
        #expect(TitleCase.apply(input) == expected)
    }
}

@Suite struct LoggedSetSummaryTests {
    private let workout = UUID()
    private func set(_ exercise: String, _ load: Double, _ reps: Int, _ rir: Double?, _ position: Int = 0) -> LoggedSet {
        LoggedSet(workoutID: workout, exerciseID: exercise, position: position, loadKg: load, reps: reps, rir: rir)
    }

    @Test func groupsInFirstLoggedOrder() {
        let sets = [set("row", 60, 8, 1), set("press", 40, 8, 2), set("row", 62.5, 7, 0)]
        let groups = LoggedSetSummary.group(sets)
        #expect(groups.map(\.exerciseID) == ["row", "press"])
        #expect(groups[0].sets.count == 2)
    }

    @Test func bestSetAndChangeVsLast() {
        let sets = [set("row", 60, 8, 1), set("row", 70, 8, 0)]
        let last = [set("row", 60, 8, 0)]
        let group = LoggedSetSummary.group(sets, previous: ["row": last])[0]
        #expect(group.best.loadKg == 70)
        #expect((group.changeKg ?? 0) > 0)
        #expect(LoggedSetSummary.group(sets)[0].changeKg == nil)
    }

    @Test func effortFromRIR() {
        #expect(LoggedSetSummary.effort(rir: nil) == nil)
        #expect(LoggedSetSummary.effort(rir: 0) == 0)
        #expect(LoggedSetSummary.effort(rir: 2) == 2)
        #expect(LoggedSetSummary.effort(rir: 6) == 4)
    }

    @Test func barFractionIsRelativeWithAMinimum() {
        let strong = set("row", 100, 10, 0)
        let weak = set("row", 10, 1, 0)
        let group = LoggedSetSummary.group([strong, weak])[0]
        #expect(group.barFraction(strong) == 1)
        #expect(group.barFraction(weak) == 0.18)
    }
}
