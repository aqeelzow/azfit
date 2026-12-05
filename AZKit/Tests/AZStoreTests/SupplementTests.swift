import AZModel
import AZStore
import Foundation
import GRDB
import Testing

@Suite struct SupplementTests {
    // 2026-11-23 is a Monday.
    let monday = "2026-11-23"
    let tuesday = "2026-11-24"

    @Test func dueOnDayFollowsWeekdays() throws {
        let store = try AZStore.inMemory()
        let creatine = Supplement(name: "Creatine", amount: 5, unit: .g)
        let zinc = Supplement(name: "Zinc", amount: 15, unit: .mg, weekdays: [1, 3, 5])
        try store.saveSupplement(creatine)
        try store.saveSupplement(zinc)
        #expect(try store.supplements().count == 2)
        #expect(try store.supplementsDue(on: monday).map(\.supplement.name) == ["Creatine", "Zinc"])
        #expect(try store.supplementsDue(on: tuesday).map(\.supplement.name) == ["Creatine"])
        #expect(try store.supplementsDue(on: monday).allSatisfy { !$0.taken })
    }

    @Test func togglingIsAStatusNotADelete() throws {
        let store = try AZStore.inMemory()
        let creatine = Supplement(name: "Creatine", amount: 5, unit: .g)
        try store.saveSupplement(creatine)
        try store.setTaken(creatine.id, day: monday, taken: true)
        #expect(try store.supplementsDue(on: monday)[0].taken)
        try store.setTaken(creatine.id, day: monday, taken: false)
        #expect(try store.supplementsDue(on: monday)[0].taken == false)
        let logs = try store.all(SupplementLog.self)
        #expect(logs.count == 1 && logs[0].taken == false)
        try store.setTaken(creatine.id, day: monday, taken: true)
        #expect(try store.all(SupplementLog.self).count == 1)
        #expect(try store.supplementsDue(on: monday)[0].taken)
    }

    @Test func removingKeepsHistory() throws {
        let store = try AZStore.inMemory()
        let creatine = Supplement(name: "Creatine", amount: 5, unit: .g)
        try store.saveSupplement(creatine)
        try store.setTaken(creatine.id, day: monday, taken: true)
        try store.setTaken(creatine.id, day: tuesday, taken: true)
        try store.setTaken(creatine.id, day: tuesday, taken: false)
        try store.removeSupplement(creatine.id)
        #expect(try store.supplements().isEmpty)
        #expect(try store.all(Supplement.self).count == 1)
        #expect(try store.supplementsDue(on: monday).map(\.supplement.name) == ["Creatine"])
        #expect(try store.supplementsDue(on: tuesday).isEmpty)
        #expect(try store.supplementsDue(on: "2026-11-25").isEmpty)
    }

    @Test func syncsAndMigrates() throws {
        let phone = try AZStore.inMemory()
        let vitamin = Supplement(name: "Vitamin D3", amount: 1000, unit: .iu, weekdays: [2, 4], micronutrient: .vitaminD)
        try phone.saveSupplement(vitamin)
        try phone.setTaken(vitamin.id, day: tuesday, taken: true)
        let batch = try phone.changes(after: 0)
        #expect(Set(batch.rows.map(\.table)) == ["supplement", "supplement_log"])
        let bridge = try AZStore.inMemory()
        try bridge.apply(batch, from: "phone")
        let copy = try bridge.all(Supplement.self)
        #expect(copy.count == 1 && copy[0].name == vitamin.name && copy[0].weekdays == [2, 4] && copy[0].micronutrient == .vitaminD)
        #expect(try bridge.supplementsDue(on: tuesday).map(\.taken) == [true])
        try phone.setTaken(vitamin.id, day: tuesday, taken: false)
        try bridge.apply(try phone.changes(after: batch.lastSeq), from: "phone")
        #expect(try bridge.supplementsDue(on: tuesday).map(\.taken) == [false])
    }

    @Test func takenSupplementsCountTowardMicronutrients() throws {
        let store = try AZStore.inMemory()
        let d3 = Supplement(name: "Vitamin D3", amount: 1000, unit: .iu, micronutrient: .vitaminD)
        let iron = Supplement(name: "Iron", amount: 18, unit: .mg, micronutrient: .iron)
        let capsules = Supplement(name: "Vitamin D Caps", amount: 1, unit: .capsule, micronutrient: .vitaminD)
        let creatine = Supplement(name: "Creatine", amount: 5, unit: .g)
        for s in [d3, iron, capsules, creatine] { try store.saveSupplement(s) }
        for s in [d3, capsules, creatine] { try store.setTaken(s.id, day: monday, taken: true) }
        let food = try store.food(on: monday)
        #expect(food.micros["vitamin_d"] == 25)
        #expect(food.micros["iron"] == nil)
        #expect(food.supplementsCounted == 1)
        // Removed supplements still count on the day they were taken.
        try store.removeSupplement(d3.id)
        #expect(try store.food(on: monday).micros["vitamin_d"] == 25)
        #expect(try store.food(on: tuesday).micros["vitamin_d"] == nil)
        // Unticked no longer counts.
        try store.setTaken(d3.id, day: monday, taken: false)
        #expect(try store.food(on: monday).micros["vitamin_d"] == nil)
    }

    @Test func takenSupplementsCarryTheTimeTheyWereTicked() throws {
        let store = try AZStore.inMemory()
        let coffee = Supplement(name: "Coffee", amount: 95, unit: .mg, micronutrient: .caffeine)
        try store.saveSupplement(coffee)
        let time = Date(timeIntervalSince1970: 1_800_000_000)
        try store.setTaken(coffee.id, day: monday, taken: true, at: time)
        let food = try store.food(on: monday)
        #expect(food.supplementsTaken == 1 && food.takenSupplements[0].at == time)
        #expect(food.micros["caffeine"] == 95)
    }

    @Test func reminderTimeSyncsAndNullIsLeftOut() throws {
        let phone = try AZStore.inMemory()
        let bridge = try AZStore.inMemory()
        let none = Supplement(name: "Zinc", amount: 15, unit: .mg)
        let timed = Supplement(name: "Creatine", amount: 5, unit: .g, remindMinute: 480)
        try phone.saveSupplement(none)
        try phone.saveSupplement(timed)
        let batch = try phone.changes(after: 0)
        let rows = batch.rows.filter { $0.table == "supplement" }
        #expect(rows.first { $0.id == none.id.uuidString.lowercased() }?.columns?.contains { $0.name == "remind_minute" } == false)
        #expect(rows.first { $0.id == timed.id.uuidString.lowercased() }?.columns?.contains { $0.name == "remind_minute" } == true)
        try bridge.apply(batch, from: "phone")
        let copy = try bridge.supplements()
        #expect(copy.first { $0.name == "Creatine" }?.remindMinute == 480 && copy.first { $0.name == "Zinc" }?.remindMinute == nil)
    }
}
