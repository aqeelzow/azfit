import AZModel
import Foundation
import Testing

@testable import AZMath

@Suite struct WorkoutLengthTests {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    @Test func labelsMinutesAndHours() {
        #expect(WorkoutLength.label(seconds: 52 * 60) == "52 Min")
        #expect(WorkoutLength.label(seconds: 64 * 60) == "1 h 4 Min")
        #expect(WorkoutLength.label(seconds: 120 * 60) == "2 h")
        #expect(WorkoutLength.label(seconds: 10) == "1 Min")
    }

    @Test func subtractsPausesAndIgnoresOpenWorkouts() {
        var workout = Workout(name: "Push", day: "2026-11-23", startedAt: start)
        #expect(WorkoutLength.label(workout) == nil)
        workout.endedAt = start.addingTimeInterval(3600)
        workout.pausedSeconds = 480
        #expect(WorkoutLength.label(workout) == "52 Min")
        #expect(
            WorkoutClock(startedAt: start, pausedTotal: 60, pausedAt: start.addingTimeInterval(100)).pausedTime(
                at: start.addingTimeInterval(130)) == 90)
    }
}
