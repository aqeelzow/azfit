import SwiftUI

/// The workout still running, shown above the tab bar once you leave the workout screen: its clock, the exercise up
/// next and the rest timer. Tap it to go back to the workout. The X ends the workout and its timers.
struct WorkoutBar: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @State private var confirmEnd = false

    var body: some View {
        let live = environment.live
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 10) {
                Button {
                    if let id = live.sessionID { router.push(.workout(id)) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "dumbbell.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(AZColor.accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(live.sessionName).font(.az(15, .bold)).lineLimit(1)
                            Text(detail(live)).font(.az(12.5)).foregroundStyle(AZColor.buttonInk.opacity(0.7)).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        if let ends = live.restEnds, ends > context.date {
                            VStack(alignment: .trailing, spacing: 0) {
                                Text("Rest").font(.az(11.5, .semibold)).foregroundStyle(AZColor.buttonInk.opacity(0.7))
                                Text(timerInterval: context.date...ends, countsDown: true)
                                    .font(.az(16, .heavy)).monospacedDigit()
                            }
                        } else {
                            Text(live.startedAt, style: .timer).font(.az(16, .heavy)).monospacedDigit()
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to \(live.sessionName)")

                Button {
                    confirmEnd = true
                } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold))
                        .frame(width: 36, height: 36)
                        .background(AZColor.buttonInk.opacity(0.12), in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("End workout")
            }
            .foregroundStyle(AZColor.buttonInk)
            .padding(.horizontal, 14)
            .frame(height: 62)
            .background(AZColor.button, in: .rect(cornerRadius: 22, style: .continuous))
            .shadow(color: AZColor.navShadow, radius: 14, y: 6)
        }
        .confirmationDialog("End this workout?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("End workout", role: .destructive) { environment.endLiveWorkout() }
            Button("Keep going", role: .cancel) {}
        } message: {
            Text("What you logged is kept. The timers stop.")
        }
    }

    private func detail(_ live: LiveWorkout) -> String {
        if live.exercise.isEmpty { return "\(live.setsDone) of \(live.setsTotal) sets" }
        return "\(live.exercise) · \(live.setsDone) of \(live.setsTotal) sets"
    }
}
