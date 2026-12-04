import AZModel
import Foundation
import GRDB
import Testing

@testable import AZStore

/// A food can be logged without a time (D-052): the flag, its migration, older peers, sync and what Div reads.
@Suite struct MealTimeTests {
    func store() throws -> AZStore {
        let store = try AZStore.inMemory()
        try store.start(person(), weightKg: 82, today: "2026-11-23")
        return store
    }

    func meal(_ name: String = "Oats", hasTime: Bool = true) -> Meal {
        Meal(
            day: "2026-11-25", at: Date(timeIntervalSince1970: 1_790_000_000), name: name, kcal: 400, proteinG: 20, carbsG: 50, fatG: 9,
            source: .typed, slot: .breakfast, hasTime: hasTime)
    }

    @Test func theMigrationKeepsEveryEarlierFoodTimed() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v12 discarded sets")
        try queue.write { db in
            try db.execute(
                sql: """
                    INSERT INTO meal (id, day, at, name, kcal, protein_g, carbs_g, fat_g, source, is_favorite, removed)
                    VALUES ('3f2a1c9e-0000-4000-8000-000000000001', '2026-11-25', '2026-11-25T08:00:00Z', 'Old', 300, 10, 40, 8, 'typed', 0, 0)
                    """)
        }
        let store = try AZStore(writer: queue)
        #expect(try store.meals(on: "2026-11-25").map(\.hasTime) == [true])
    }

    @Test func aFoodFromAnOlderPeerDecodesAsHavingATime() throws {
        let encoder = JSONEncoder()
        let newer = try encoder.encode(meal(hasTime: false))
        var object = try #require(try JSONSerialization.jsonObject(with: newer) as? [String: Any])
        #expect(object["hasTime"] as? Bool == false)
        object["hasTime"] = nil
        let older = try JSONSerialization.data(withJSONObject: object)
        #expect(try JSONDecoder().decode(Meal.self, from: older).hasTime)
        #expect(try JSONDecoder().decode(Meal.self, from: newer).hasTime == false)
    }

    @Test func theSettingDecidesAtTheOneLoggingPoint() throws {
        let store = try store()
        try store.logMeal(meal("Off"), hasTime: false)
        try store.logMeal(meal("On", hasTime: false), hasTime: true)
        try store.logMeal(meal("Kept", hasTime: false))
        let byName = Dictionary(uniqueKeysWithValues: try store.meals(on: "2026-11-25").map { ($0.name, $0.hasTime) })
        #expect(byName == ["Off": false, "On": true, "Kept": false])
    }

    @Test func aFoodWithoutATimeSyncsAndATimedOneStaysReadableByAnOlderPeer() throws {
        let phone = try store()
        let peer = try AZStore.inMemory()
        let untimed = meal("Untimed", hasTime: false)
        let timed = meal("Timed")
        try phone.logMeal(untimed)
        try phone.logMeal(timed)
        let batch = try phone.changes(after: 0)
        try peer.apply(batch, from: "phone")
        #expect(try peer.meals(on: "2026-11-25").first { $0.id == untimed.id }?.hasTime == false)
        #expect(try peer.meals(on: "2026-11-25").first { $0.id == timed.id }?.hasTime == true)
        // The order key travels either way.
        #expect(try peer.meals(on: "2026-11-25").allSatisfy { $0.at == untimed.at })
        // A timed food carries no has_time column, so a peer from before it still takes the row.
        let mealRows = batch.rows.filter { $0.table == "meal" }
        let columns = { (id: UUID) in mealRows.first { $0.id == id.uuidString.lowercased() }?.columns?.map(\.name) ?? [] }
        #expect(!columns(timed.id).contains("has_time"))
        #expect(columns(untimed.id).contains("has_time"))
    }

    @Test func aRowWithoutTheColumnBringsTheTimeBack() throws {
        let phone = try store()
        let peer = try AZStore.inMemory()
        let food = meal(hasTime: false)
        try phone.logMeal(food)
        try peer.apply(try phone.changes(after: 0), from: "phone")
        // Editing it to have a time sends a row without the column.
        let seq = try phone.lastSeq()
        var edited = food
        edited.hasTime = true
        try phone.updateMeal(edited)
        try peer.apply(try phone.changes(after: seq), from: "phone")
        #expect(try peer.meals(on: "2026-11-25").first?.hasTime == true)
    }

    @Test func divIsNeverGivenAMadeUpTime() throws {
        let store = try store()
        try store.logMeal(meal("Untimed", hasTime: false))
        try store.logMeal(meal("Timed"))
        let meals = try #require(try store.divData(today: "2026-11-25")?.days.first?.meals)
        #expect(meals.first { $0.name == "Untimed" }?.time == nil)
        #expect(meals.first { $0.name == "Timed" }?.time != nil)
        let json = try String(decoding: JSONEncoder().encode(meals.first { $0.name == "Untimed" }), as: UTF8.self)
        #expect(!json.contains("\"time\""))
    }

    @Test func theRowShowsNoTimeAndNoStraySeparator() {
        let clock: (Date) -> String = { _ in "8:00 AM" }
        var food = meal()
        #expect(food.detail(time: clock) == "8:00 AM")
        food.kcalLow = 360
        food.kcalHigh = 440
        #expect(food.detail(time: clock) == "8:00 AM · estimate ±10%")
        food.hasTime = false
        #expect(food.detail(time: clock) == "estimate ±10%")
        food.kcalLow = nil
        #expect(food.detail(time: clock) == "")
    }

    @Test func theBrandFollowsTheTimeAndLeadsWithoutOne() throws {
        let clock: (Date) -> String = { _ in "2:35 PM" }
        var food = meal()
        food.brand = "Vita Coco"
        #expect(food.detail(time: clock) == "2:35 PM \u{00B7} Vita Coco")
        food.kcalLow = 360
        food.kcalHigh = 440
        #expect(food.detail(time: clock) == "2:35 PM \u{00B7} Vita Coco \u{00B7} estimate \u{00B1}10%")
        food.hasTime = false
        #expect(food.detail(time: clock) == "Vita Coco \u{00B7} estimate \u{00B1}10%")
        let logged = Food(
            id: "x", name: "Coconut Water", brand: "  Vita Coco ",
            serving: .init(label: "1 container", nutrients: .init(kcal: 60, proteinG: 0, carbsG: 15, fatG: 0)),
            origin: .database
        )
        .meal(1, .servings, day: "2026-11-24", slot: .snacks)
        #expect(logged?.brand == "Vita Coco")
        let store = try AZStore.inMemory()
        try store.logMeal(try #require(logged))
        let bridge = try AZStore.inMemory()
        try bridge.apply(try store.changes(after: 0), from: "phone")
        #expect(try bridge.meals(on: "2026-11-24").first?.brand == "Vita Coco")
    }
}
