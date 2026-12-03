import ActivityKit
import SwiftUI
import WidgetKit

/// The workout on the Lock Screen and in the Dynamic Island. Purple is AZfit's accent (AZColor.accent in the app).
nonisolated struct WorkoutLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            LockScreen(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(Color(red: 0.11, green: 0.10, blue: 0.13))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(context.attributes.sessionName).font(.headline).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.attributes.startedAt, style: .timer)
                        .font(.headline).monospacedDigit().multilineTextAlignment(.trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Detail(state: context.state)
                }
            } compactLeading: {
                // Both sides of the compact island are the same width, so the camera cutout sits in the middle.
                Image(systemName: "dumbbell.fill").foregroundStyle(accent)
                    .frame(width: sideWidth, alignment: .center)
            } compactTrailing: {
                CompactTimer(attributes: context.attributes, state: context.state)
            } minimal: {
                Image(systemName: "dumbbell.fill").foregroundStyle(accent)
            }
        }
    }
}

private let accent = Color(red: 0.486, green: 0.361, blue: 1.0)

private func resting(_ state: WorkoutActivityAttributes.ContentState) -> (start: Date, end: Date)? {
    guard let start = state.restStart, let end = state.restEnds, end > .now else { return nil }
    return (start, end)
}

private struct LockScreen: View {
    let attributes: WorkoutActivityAttributes
    let state: WorkoutActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(attributes.sessionName).font(.headline).foregroundStyle(.white)
                Spacer()
                Text(attributes.startedAt, style: .timer)
                    .font(.title3.bold()).monospacedDigit().foregroundStyle(.white)
            }
            Detail(state: state)
        }
        .padding(16)
    }
}

/// The exercise and either the rest countdown or the sets done.
private struct Detail: View {
    let state: WorkoutActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let rest = resting(state) {
                HStack {
                    Text("Rest").font(.subheadline.bold()).foregroundStyle(.white.opacity(0.7))
                    Spacer()
                    Text(timerInterval: rest.start...rest.end, countsDown: true)
                        .font(.title3.bold()).monospacedDigit().foregroundStyle(accent)
                }
                ProgressView(timerInterval: rest.start...rest.end, countsDown: true)
                    .tint(accent)
            } else {
                Text(state.exercise).font(.subheadline.bold()).foregroundStyle(.white).lineLimit(1)
                Text("\(state.setsDone) of \(state.setsTotal) sets").font(.caption).foregroundStyle(.white.opacity(0.7))
            }
        }
    }
}

/// The width of each side of the compact Dynamic Island, around the camera.
private let sideWidth: CGFloat = 60

private struct CompactTimer: View {
    let attributes: WorkoutActivityAttributes
    let state: WorkoutActivityAttributes.ContentState

    var body: some View {
        if let rest = resting(state) {
            Text(timerInterval: rest.start...rest.end, countsDown: true)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                .frame(width: sideWidth, alignment: .center)
        } else {
            Text(attributes.startedAt, style: .timer)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                .frame(width: sideWidth, alignment: .center)
        }
    }
}
