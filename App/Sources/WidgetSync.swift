import AZModel
import AZStore
import Foundation
import WidgetKit

/// Writes what the widgets show, and tells them to redraw. The one place the widget snapshot is made.
@MainActor
enum WidgetSync {
    private static var last: WidgetSnapshot?

    static func update(_ environment: AppEnvironment) {
        let store = environment.store
        let today = Day.string(.now)
        let food = try? store.food(on: today)
        let sessions = (try? store.weekSessions(today: today)) ?? []
        let planned = sessions.first { $0.day == today }
        let finished = environment.finishedToday
        let next = (try? store.sessionsAhead(today: today))?.first { $0.day > today }
        let weight = (try? store.weight(today: today))?.latestKg
        let snapshot = WidgetSnapshot(
            date: .now, caloriesTarget: food?.targetKcal, caloriesEaten: food?.eatenKcal ?? 0, proteinTarget: food?.targets?.protein,
            proteinEaten: food?.eaten.protein ?? 0, sessionName: (finished ?? planned)?.session.name, workoutDone: finished != nil,
            nextSessionName: next?.session.name, nextSessionDate: next.flatMap { Day.date($0.day) },
            weightText: weight.map { environment.units.bodyWeight($0) })
        var same = snapshot
        same.date = last?.date ?? snapshot.date
        guard same != last else { return }
        last = snapshot
        snapshot.save()
        WidgetCenter.shared.reloadAllTimelines()
    }
}

extension AppEnvironment {
    /// The session done today, whatever day it was planned for (Home's "Done today" card).
    var finishedToday: SessionPreview? {
        (try? store.weekSessions(today: today))?.first { session in
            guard session.done else { return false }
            return session.day == today || (try? store.loggedWorkout(sessionID: session.session.id, today: today))?.workout.day == today
        }
    }
}
