import AZModel
import Foundation
import Testing

@testable import AZMath

@Suite struct SupplementRemindersTests {
    @Test func mapsMondayFirstWeekdaysToCalendars() {
        #expect((1...7).map(SupplementReminders.calendarWeekday) == [2, 3, 4, 5, 6, 7, 1])
    }

    @Test func oneTriggerPerWeekdayAtTheTime() {
        let s = Supplement(name: "Zinc", amount: 15, unit: .mg, weekdays: [1, 7], remindMinute: 8 * 60 + 5)
        let triggers = SupplementReminders.triggers(for: s)
        #expect(triggers.map(\.weekday) == [2, 1])
        #expect(triggers.allSatisfy { $0.hour == 8 && $0.minute == 5 })
        #expect(
            triggers.map(\.identifier) == ["supplement.\(s.id.uuidString.lowercased()).1", "supplement.\(s.id.uuidString.lowercased()).7"])
    }

    @Test func noTriggersWithoutATimeOrWhenRemoved() {
        #expect(SupplementReminders.triggers(for: Supplement(name: "A", amount: 1, unit: .g)).isEmpty)
        #expect(SupplementReminders.triggers(for: Supplement(name: "A", amount: 1, unit: .g, removed: true, remindMinute: 480)).isEmpty)
        #expect(SupplementReminders.triggers(for: Supplement(name: "A", amount: 1, unit: .g, remindMinute: 1440)).isEmpty)
        #expect(SupplementReminders.triggers(for: Supplement(name: "A", amount: 1, unit: .g, remindMinute: 0)).first?.hour == 0)
    }

    @Test func contentNamesTheSupplementAndDose() {
        let content = SupplementReminders.content(for: Supplement(name: "Creatine", amount: 5, unit: .g))
        #expect(content.title == "Time for Creatine" && content.body == "5 g")
    }
}
