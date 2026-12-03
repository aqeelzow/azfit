import AZMath
import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// The workout on the Lock Screen and in the Dynamic Island (D-043): Div's tile, the session and exercise, a big clock,
/// a bar with one segment per exercise, and Pause and X buttons. While resting, the clock is the rest countdown.
nonisolated struct WorkoutLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            let shown = Shown(context.attributes, context.state, isStale: context.isStale)
            Card(shown: shown, size: .lockScreen)
                .padding(16)
                .activityBackgroundTint(cardBackground)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let shown = Shown(context.attributes, context.state, isStale: context.isStale)
            return DynamicIsland {
                // All in the bottom region: the leading and trailing ones sit beside the camera, and their corners cut
                // into text.
                DynamicIslandExpandedRegion(.bottom) {
                    Card(shown: shown, size: .island)
                        .padding(.horizontal, 8)
                        .padding(.top, 4)
                        .padding(.bottom, 6)
                }
            } compactLeading: {
                CompactProgress(shown: shown)
                    .frame(width: sideWidth)
            } compactTrailing: {
                CompactClock(shown: shown)
                    .frame(width: sideWidth)
            } minimal: {
                MinimalProgress(shown: shown)
            }
            .keylineTint(accent)
        }
    }
}

/// AZColor.accent's dark value: the card is always dark.
private let accent = Color(red: 0x8E / 255, green: 0x72 / 255, blue: 0xFF / 255)
private let cardBackground = Color(red: 0x16 / 255, green: 0x14 / 255, blue: 0x1A / 255)
private let secondary = Color.white.opacity(0.62)
private let track = Color.white.opacity(0.16)
/// Each side of the compact Dynamic Island is the same width, so the camera sits in the middle.
private let sideWidth: CGFloat = 60

/// What the activity shows, worked out from its state.
private struct Shown {
    let workoutID: UUID?
    let name: String
    let exercise: String
    let progress: WorkoutProgress
    let pausedAt: Date?
    /// Where the workout clock counts up from, past the pauses.
    let clockFrom: Date
    /// The rest, while one is running. Never one that's over: the activity goes stale when it ends and is redrawn.
    let rest: ClosedRange<Date>?

    init(_ attributes: WorkoutActivityAttributes, _ state: WorkoutActivityAttributes.ContentState, isStale: Bool) {
        workoutID = state.workoutID
        name = TitleCase.apply(attributes.sessionName)
        exercise = TitleCase.apply(state.exercise.isEmpty ? attributes.sessionName : state.exercise)
        if let done = state.exerciseDone, let totals = state.exerciseTotals, done.count == totals.count, !totals.isEmpty {
            progress = WorkoutProgress(
                exercises: zip(done, totals).map { WorkoutProgress.Exercise(done: $0, total: $1) }, current: state.currentExercise)
            hasExercises = true
        } else {
            progress = WorkoutProgress(setsDone: state.setsDone, setsTotal: state.setsTotal)
            hasExercises = false
        }
        pausedAt = state.pausedAt
        clockFrom = state.clockStart(attributes.startedAt)
        if let ends = state.restEnds, !isStale, RestClock.left(ends: ends, at: .now, pausedAt: state.pausedAt) != nil {
            let start = min(state.restStart ?? ends.addingTimeInterval(-150), ends)
            rest = start...ends
        } else {
            rest = nil
        }
    }

    var isPaused: Bool { pausedAt != nil }
    var isResting: Bool { rest != nil }
    /// Each exercise's sets are known, not only the totals.
    let hasExercises: Bool

    /// The workout clock's range. It counts up from the start, so the end only has to be far enough away.
    var clockRange: ClosedRange<Date> { clockFrom...clockFrom.addingTimeInterval(24 * 3600) }

    /// Above the exercise: the session, or what's happening.
    var status: String { isPaused ? "Paused" : isResting ? "Rest" : name }

    /// Under the bar on the left. Without each exercise's sets, the sets done move here.
    var setLabel: String {
        guard hasExercises else { return setsLabel }
        guard let next = progress.nextSet else { return progress.isFinished ? "All Sets Done" : "" }
        return isResting ? "Next: Set \(next.number) of \(next.of)" : "Set \(next.number) of \(next.of)"
    }

    var setsLabel: String { "\(progress.setsDone) of \(progress.setsTotal) Sets" }
}

private enum CardSize {
    case lockScreen, island

    var tile: CGFloat { self == .lockScreen ? 44 : 38 }
    var clock: CGFloat { self == .lockScreen ? 34 : 28 }
    var clockWidth: CGFloat { self == .lockScreen ? 126 : 104 }
    var button: CGFloat { 44 }
    var spacing: CGFloat { self == .lockScreen ? 14 : 10 }
}

/// The Lock Screen card, and the expanded Dynamic Island.
private struct Card: View {
    let shown: Shown
    let size: CardSize

    var body: some View {
        VStack(spacing: size.spacing) {
            HStack(spacing: 12) {
                DivAvatar(size: size.tile, mood: shown.isPaused ? .side : shown.isResting ? .rest : .curious, cornerRatio: 0.28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(shown.status)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(shown.isPaused || shown.isResting ? accent : secondary)
                    Text(shown.exercise)
                        .font(.headline)
                        .foregroundStyle(.white)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                BigClock(shown: shown, size: size)
            }
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 7) {
                    ProgressBar(shown: shown)
                    HStack {
                        Text(shown.setLabel)
                        Spacer(minLength: 8)
                        if shown.hasExercises { Text(shown.setsLabel) }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(secondary)
                    .lineLimit(1)
                }
                Buttons(shown: shown, size: size.button)
            }
        }
    }
}

/// The workout clock, or the rest countdown in the accent color. It stands still while paused.
private struct BigClock: View {
    let shown: Shown
    let size: CardSize

    var body: some View {
        Group {
            if let rest = shown.rest {
                Text(timerInterval: rest, pauseTime: shown.pausedAt, countsDown: true)
                    .foregroundStyle(accent)
            } else {
                Text(timerInterval: shown.clockRange, pauseTime: shown.pausedAt, countsDown: false)
                    .foregroundStyle(.white)
            }
        }
        .font(.system(size: size.clock, weight: .semibold, design: .rounded).monospacedDigit())
        .opacity(shown.isPaused ? 0.55 : 1)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .multilineTextAlignment(.trailing)
        // A system timer takes all the width it's offered.
        .frame(width: size.clockWidth, alignment: .trailing)
    }
}

/// One segment per exercise, filled by its sets done. Always set progress, also while resting: the big clock shows the rest.
private struct ProgressBar: View {
    let shown: Shown
    let height: CGFloat = 10

    var body: some View {
        GeometryReader { geo in
            let segments = shown.progress.segments()
            let gap: CGFloat = segments.count > 1 ? 4 : 0
            let room = max(0, geo.size.width - gap * CGFloat(max(segments.count - 1, 0)))
            HStack(spacing: gap) {
                if segments.isEmpty {
                    Segment(filled: 0, fill: accent)
                }
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    Segment(filled: segment.filled, fill: shown.isPaused ? .white.opacity(0.5) : accent)
                        .frame(width: room * segment.width)
                }
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("\(shown.progress.setsDone) of \(shown.progress.setsTotal) sets done")
    }
}

private struct Segment: View {
    let filled: Double
    let fill: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                track
                fill.frame(width: geo.size.width * min(max(filled, 0), 1))
            }
        }
        .clipShape(.rect(cornerRadius: 5, style: .continuous))
    }
}

/// Pause or Resume, and X: while resting it cancels the rest timer; otherwise it opens the app to ask "End this
/// workout?", so a stray tap on the Lock Screen can't end it.
private struct Buttons: View {
    let shown: Shown
    let size: CGFloat
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        HStack(spacing: 8) {
            Button(intent: PauseWorkoutIntent(workoutID: shown.workoutID, pause: !shown.isPaused)) {
                Image(systemName: shown.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(dimmed ? accent : .white)
                    .frame(width: size, height: size)
                    .background(dimmed ? track : accent, in: .rect(cornerRadius: 13, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(shown.isPaused ? "Resume Workout" : "Pause Workout")

            if shown.isResting {
                Button(intent: CancelRestIntent(workoutID: shown.workoutID)) { close }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Cancel Rest Timer")
            } else {
                Link(destination: WorkoutLink.endWorkout) { close }
                    .accessibilityLabel("End Workout")
            }
        }
    }

    private var close: some View {
        Image(systemName: "xmark")
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(track, in: .rect(cornerRadius: 13, style: .continuous))
    }
}

/// Left of the camera: sets done over a small bar, or the pause sign.
private struct CompactProgress: View {
    let shown: Shown

    var body: some View {
        if shown.isPaused {
            Image(systemName: "pause.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(accent)
                .accessibilityLabel("Paused")
        } else {
            VStack(spacing: 3) {
                Text("\(shown.progress.setsDone)/\(shown.progress.setsTotal)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                MiniBar(fraction: shown.progress.fraction).frame(width: 30)
            }
            .accessibilityElement()
            .accessibilityLabel("\(shown.progress.setsDone) of \(shown.progress.setsTotal) sets done")
        }
    }
}

/// Right of the camera: the rest countdown, or the workout clock.
private struct CompactClock: View {
    let shown: Shown

    var body: some View {
        Group {
            if let rest = shown.rest {
                Text(timerInterval: rest, pauseTime: shown.pausedAt, countsDown: true).foregroundStyle(accent)
            } else {
                Text(timerInterval: shown.clockRange, pauseTime: shown.pausedAt, countsDown: false)
                    .foregroundStyle(shown.isPaused ? secondary : .white)
            }
        }
        .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .multilineTextAlignment(.center)
    }
}

/// When another activity shares the island: a timer ring. While resting it drains with the rest, otherwise it fills
/// with the sets done.
private struct MinimalProgress: View {
    let shown: Shown

    var body: some View {
        ZStack {
            if let rest = shown.rest, !shown.isPaused {
                ProgressView(timerInterval: rest, countsDown: true) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
                .progressViewStyle(.circular)
                .tint(accent)
            } else {
                Circle().stroke(track, lineWidth: 2.5)
                Circle().trim(from: 0, to: min(max(shown.progress.fraction, 0), 1))
                    .stroke(accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Image(systemName: shown.isPaused ? "pause.fill" : shown.rest != nil ? "timer" : "dumbbell.fill")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(accent)
        }
        .frame(width: 22, height: 22)
        .accessibilityElement()
        .accessibilityLabel(
            shown.isPaused
                ? "Paused" : shown.rest != nil ? "Resting" : "\(shown.progress.setsDone) of \(shown.progress.setsTotal) sets done")
    }
}

private struct MiniBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                track
                accent.frame(width: geo.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 4)
        .clipShape(.rect(cornerRadius: 2, style: .continuous))
    }
}
