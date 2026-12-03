import AZMath
import SwiftUI

/// The workout still running, shown above the tab bar once you leave the workout screen: its clock, the exercise up
/// next and the rest timer, with Pause and X. Tap it to go back to the workout. While resting the X stops the rest
/// timer; otherwise it asks before ending the workout (D-043).
struct WorkoutBar: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @State private var confirmEnd = false

    var body: some View {
        let live = environment.live
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let resting = live.restLeft(at: context.date) != nil
            HStack(spacing: 8) {
                Button {
                    if let id = live.sessionID { router.push(.workout(id)) }
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(status(live, resting: resting))
                                .font(.az(15, .bold))
                                .foregroundStyle(live.isPaused || resting ? AZColor.accent : AZColor.buttonInk)
                            detail(live, resting: resting).font(.az(12.5)).foregroundStyle(AZColor.buttonInk.opacity(0.7))
                        }
                        .lineLimit(1)
                        Spacer(minLength: 4)
                        clock(live, resting: resting)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to \(live.sessionName)")

                Button {
                    live.togglePause()
                } label: {
                    Image(systemName: live.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(AZColor.accent, in: .rect(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(live.isPaused ? "Resume Workout" : "Pause Workout")

                Button {
                    if resting { live.cancelRest() } else { confirmEnd = true }
                } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                        .frame(width: 44, height: 44)
                        .background(AZColor.buttonInk.opacity(0.12), in: .rect(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(resting ? "Cancel Rest Timer" : "End Workout")
            }
            .foregroundStyle(AZColor.buttonInk)
            .padding(.leading, 16)
            .padding(.trailing, 9)
            .frame(height: 62)
            .background(AZColor.button, in: .rect(cornerRadius: 22, style: .continuous))
            .shadow(color: AZColor.navShadow, radius: 14, y: 6)
        }
        .endWorkoutConfirmation(isPresented: $confirmEnd) { environment.endLiveWorkout() }
    }

    /// The rest countdown in the accent color, or the workout clock. Both stand still while paused.
    @ViewBuilder
    private func clock(_ live: LiveWorkout, resting: Bool) -> some View {
        Group {
            if resting, let ends = live.restEnds {
                Text(timerInterval: ends.addingTimeInterval(-max(live.restLength, 1))...ends, pauseTime: live.pausedAt, countsDown: true)
                    .foregroundStyle(AZColor.accent)
            } else {
                Text(
                    timerInterval: live.clockStart...live.clockStart.addingTimeInterval(24 * 3600), pauseTime: live.pausedAt,
                    countsDown: false
                )
                .opacity(live.isPaused ? 0.55 : 1)
            }
        }
        .font(.az(16, .heavy)).monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .multilineTextAlignment(.trailing)
        // A system timer takes all the width it's offered.
        .frame(width: 60, alignment: .trailing)
    }

    private func status(_ live: LiveWorkout, resting: Bool) -> String {
        live.isPaused ? "Paused" : resting ? "Rest" : TitleCase.apply(live.sessionName)
    }

    /// The exercise and the set up next. The exercise is what gets cut short, never the set.
    private func detail(_ live: LiveWorkout, resting: Bool) -> some View {
        let progress = live.workoutProgress
        let exercise = TitleCase.apply(live.exercise)
        var sets = "\(progress.setsDone) of \(progress.setsTotal) Sets"
        if !live.exercises.isEmpty, let next = progress.nextSet {
            sets = resting ? "Next: Set \(next.number) of \(next.of)" : "Set \(next.number) of \(next.of)"
        }
        return HStack(spacing: 0) {
            if !exercise.isEmpty { Text(exercise + " · ").truncationMode(.tail) }
            Text(sets).fixedSize()
        }
        .lineLimit(1)
    }
}

extension View {
    /// "End this workout?", from the bar's X or the Live Activity's.
    func endWorkoutConfirmation(isPresented: Binding<Bool>, end: @escaping () -> Void) -> some View {
        confirmationDialog("End this workout?", isPresented: isPresented, titleVisibility: .visible) {
            Button("End Workout", role: .destructive, action: end)
            Button("Keep Going", role: .cancel) {}
        } message: {
            Text("What you logged is kept. The timers stop.")
        }
    }
}
