import SwiftUI
import WidgetKit

/// One entry: the snapshot the app wrote, and the moment it's drawn for.
struct SnapshotEntry: TimelineEntry {
    var date: Date
    var snapshot: WidgetSnapshot?

    /// Whether the app wrote the snapshot today. Otherwise the numbers are yesterday's.
    var isCurrent: Bool { snapshot.map { Calendar.current.isDate($0.date, inSameDayAs: date) } ?? false }

    var target: Int? { snapshot?.caloriesTarget }
    var eaten: Int { isCurrent ? snapshot?.caloriesEaten ?? 0 : 0 }
    var left: Int? { target.map { $0 - eaten } }
    var fraction: Double {
        guard let target, target > 0 else { return 0 }
        return min(1, Double(eaten) / Double(target))
    }

    enum Workout {
        case unknown
        case rest
        case planned(String)
        case done(String)
    }

    var workout: Workout {
        guard isCurrent, let snapshot else { return .unknown }
        guard let name = snapshot.sessionName else { return .rest }
        return snapshot.workoutDone ? .done(name) : .planned(name)
    }

    var next: (name: String, date: Date?)? {
        guard let snapshot, let name = snapshot.nextSessionName else { return nil }
        // Once the day moves on, "next" may be today.
        if let when = snapshot.nextSessionDate, when < Calendar.current.startOfDay(for: date) { return nil }
        return (name, snapshot.nextSessionDate)
    }

    /// "Thu"
    var nextText: String? {
        guard let next else { return nil }
        guard let day = next.date else { return next.name }
        return "\(next.name), \(day.formatted(.dateTime.weekday(.abbreviated)))"
    }
}

/// Reads the snapshot and redraws at midnight, so a new day starts with nothing eaten.
struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry { SnapshotEntry(date: .now, snapshot: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(SnapshotEntry(date: .now, snapshot: context.isPreview ? .sample : WidgetSnapshot.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let snapshot = WidgetSnapshot.load()
        let midnight = Calendar.current.startOfDay(for: .now).addingTimeInterval(24 * 3600)
        let entries = [SnapshotEntry(date: .now, snapshot: snapshot), SnapshotEntry(date: midnight, snapshot: snapshot)]
        completion(Timeline(entries: entries, policy: .after(midnight)))
    }
}

extension WidgetSnapshot {
    static let sample = WidgetSnapshot(
        date: .now, caloriesTarget: 3100, caloriesEaten: 1243, proteinTarget: 180, proteinEaten: 96, sessionName: "Legs",
        workoutDone: false, nextSessionName: "Push", nextSessionDate: Calendar.current.date(byAdding: .day, value: 1, to: .now),
        weightText: "176.4 lb")

    static let sampleDone = WidgetSnapshot(
        date: .now, caloriesTarget: 3100, caloriesEaten: 2650, proteinTarget: 180, proteinEaten: 171, sessionName: "Legs",
        workoutDone: true, nextSessionName: "Push", nextSessionDate: Calendar.current.date(byAdding: .day, value: 1, to: .now),
        weightText: "176.4 lb")

    static let sampleRest = WidgetSnapshot(
        date: .now, caloriesTarget: 3100, caloriesEaten: 0, proteinTarget: 180, proteinEaten: 0, sessionName: nil, workoutDone: false,
        nextSessionName: "Pull", nextSessionDate: Calendar.current.date(byAdding: .day, value: 2, to: .now), weightText: nil)
}

/// The home screen is always dark, like the app's own screens in dark mode. Lock Screen families keep the system's look.
struct HomeBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .environment(\.colorScheme, .dark)
            .containerBackground(for: .widget) { AZColor.background }
    }
}

/// Lock Screen families need a container background too, or iOS shows "Please adopt containerBackground API"
/// instead of the widget. Clear keeps the system's Lock Screen look. Home screen families get `HomeBackground`.
struct LockBackground: ViewModifier {
    @Environment(\.widgetFamily) private var family

    func body(content: Content) -> some View {
        switch family {
        case .systemSmall, .systemMedium, .systemLarge, .systemExtraLarge: content
        default: content.containerBackground(for: .widget) { Color.clear }
        }
    }
}

/// A thin bar. `widgetAccentable` lets tinted mode colour the fill.
struct WidgetBar: View {
    var value: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(AZColor.track)
                Capsule().fill(AZColor.accent).frame(width: max(6, proxy.size.width * value)).widgetAccentable()
            }
        }
        .frame(height: 6)
    }
}
