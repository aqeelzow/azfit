import SwiftUI
import WidgetKit

// MARK: Calories left

struct CaloriesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.azfit.app.widgets.calories", provider: SnapshotProvider()) { entry in
            CaloriesView(entry: entry)
        }
        .configurationDisplayName("Calories left")
        .description("What's left of today's calories.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private struct CaloriesView: View {
    var entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    private var leftText: String { entry.left?.formatted(.number.grouping(.automatic)) ?? "-" }
    private var eatenText: String { entry.eaten.formatted(.number.grouping(.automatic)) }
    private var targetText: String { entry.target?.formatted(.number.grouping(.automatic)) ?? "-" }

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: entry.fraction) {
                Text("kcal")
            } currentValueLabel: {
                Text(leftText).minimumScaleFactor(0.5)
            }
            .gaugeStyle(.accessoryCircular)
            .widgetURL(WidgetLink.eat).modifier(LockBackground())
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text("\(leftText) kcal left").font(.headline).widgetAccentable()
                Text("\(eatenText) of \(targetText) eaten").font(.caption)
                ProgressView(value: entry.fraction)
            }
            .widgetURL(WidgetLink.eat).modifier(LockBackground())
        case .accessoryInline:
            Text("\(leftText) kcal left").widgetURL(WidgetLink.eat).modifier(LockBackground())
        default:
            VStack(alignment: .leading, spacing: 0) {
                Label("Food", systemImage: "fork.knife").font(.caption.weight(.semibold)).foregroundStyle(AZColor.muted)
                Spacer(minLength: 0)
                Text(leftText)
                    .font(.system(size: 40, weight: .heavy)).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                Text(entry.target == nil ? "No target yet" : "kcal Left")
                    .font(.footnote).foregroundStyle(AZColor.muted).padding(.bottom, 10)
                WidgetBar(value: entry.fraction)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(WidgetLink.eat)
            .modifier(HomeBackground())
        }
    }
}

// MARK: Today's workout

struct WorkoutWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.azfit.app.widgets.workout", provider: SnapshotProvider()) { entry in
            WorkoutView(entry: entry)
        }
        .configurationDisplayName("Today's workout")
        .description("Today's session, and what's next.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

extension SnapshotEntry {
    var workoutTitle: String {
        switch workout {
        case .unknown: "Open AZfit"
        case .rest: "Rest day"
        case .planned(let name), .done(let name): name
        }
    }

    var workoutDone: Bool {
        if case .done = workout { return true }
        return false
    }

    var workoutIcon: String {
        switch workout {
        case .unknown: "dumbbell"
        case .rest: "moon.zzz"
        case .planned: "dumbbell.fill"
        case .done: "checkmark"
        }
    }

    var workoutDetail: String {
        switch workout {
        case .unknown: "Tap to see today"
        case .done: nextText.map { "Done. Next: \($0)" } ?? "Done Today"
        case .rest, .planned: nextText.map { "Next: \($0)" } ?? "Nothing else planned"
        }
    }
}

private struct WorkoutView: View {
    var entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: entry.workoutIcon).font(.title2.weight(.semibold)).widgetAccentable()
            }
            .widgetURL(WidgetLink.train).modifier(LockBackground())
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Label(entry.workoutTitle, systemImage: entry.workoutIcon).font(.headline).widgetAccentable()
                Text(entry.workoutDetail).font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(WidgetLink.train).modifier(LockBackground())
        case .accessoryInline:
            Label(entry.workoutDone ? "\(entry.workoutTitle) done" : entry.workoutTitle, systemImage: entry.workoutIcon)
                .widgetURL(WidgetLink.train).modifier(LockBackground())
        default:
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    Image(systemName: entry.workoutIcon).foregroundStyle(AZColor.divInk).widgetAccentable()
                    Text(entry.workoutDone ? "Done Today" : "Today").foregroundStyle(AZColor.divInk)
                }
                .font(.caption.weight(.semibold))
                Spacer(minLength: 0)
                Text(entry.workoutTitle)
                    .font(.system(size: 30, weight: .heavy)).minimumScaleFactor(0.5).lineLimit(2)
                Text(entry.workoutDetail).font(.footnote).foregroundStyle(AZColor.muted).lineLimit(2).padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(WidgetLink.train)
            .modifier(HomeBackground())
        }
    }
}

// MARK: Today (medium)

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.azfit.app.widgets.today", provider: SnapshotProvider()) { entry in
            TodayView(entry: entry)
        }
        .configurationDisplayName("Today")
        .description("Calories left and today's workout.")
        .supportedFamilies([.systemMedium])
    }
}

private struct TodayView: View {
    var entry: SnapshotEntry

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Link(destination: WidgetLink.eat) {
                VStack(alignment: .leading, spacing: 0) {
                    Label("Food", systemImage: "fork.knife").font(.caption.weight(.semibold)).foregroundStyle(AZColor.muted)
                    Spacer(minLength: 0)
                    Text(entry.left?.formatted(.number.grouping(.automatic)) ?? "-")
                        .font(.system(size: 38, weight: .heavy)).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                    Text(entry.target == nil ? "No target yet" : "kcal Left")
                        .font(.footnote).foregroundStyle(AZColor.muted).padding(.bottom, 10)
                    WidgetBar(value: entry.fraction)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            Rectangle().fill(AZColor.hairline).frame(width: 1)
            Link(destination: WidgetLink.train) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 5) {
                        Image(systemName: entry.workoutIcon).widgetAccentable()
                        Text(entry.workoutDone ? "Done Today" : "Today")
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(AZColor.divInk)
                    Spacer(minLength: 0)
                    Text(entry.workoutTitle)
                        .font(.system(size: 28, weight: .heavy)).minimumScaleFactor(0.5).lineLimit(2)
                    Text(entry.workoutDetail).font(.footnote).foregroundStyle(AZColor.muted).lineLimit(2).padding(.top, 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .modifier(HomeBackground())
    }
}

// MARK: Previews

#Preview("Calories", as: .systemSmall) {
    CaloriesWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
}

#Preview("Calories circular", as: .accessoryCircular) {
    CaloriesWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
}

#Preview("Calories rectangular", as: .accessoryRectangular) {
    CaloriesWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
}

#Preview("Calories inline", as: .accessoryInline) {
    CaloriesWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
}

#Preview("Workout", as: .systemSmall) {
    WorkoutWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
    SnapshotEntry(date: .now, snapshot: .sampleDone)
    SnapshotEntry(date: .now, snapshot: .sampleRest)
}

#Preview("Workout rectangular", as: .accessoryRectangular) {
    WorkoutWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
    SnapshotEntry(date: .now, snapshot: .sampleDone)
}

#Preview("Workout circular", as: .accessoryCircular) {
    WorkoutWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .sampleDone)
}

#Preview("Workout inline", as: .accessoryInline) {
    WorkoutWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
}

#Preview("Today", as: .systemMedium) {
    TodayWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .sample)
    SnapshotEntry(date: .now, snapshot: .sampleRest)
}
