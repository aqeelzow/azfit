import AZModel
import AZStore
import Foundation
import Testing

@Suite struct WaterLogTests {
    let day = "2026-11-24"
    let nextDay = "2026-11-25"

    @Test func settingAPastDayAppendsOnlyTheDifferenceAndSyncs() throws {
        let phone = try AZStore.inMemory()
        try phone.logWater(ml: 500, day: day)
        try phone.logWater(day: nextDay)
        let saved = try phone.all(WaterLog.self)
        let seq = try phone.lastSeq()
        let at = Date(timeIntervalSince1970: 1_795_500_000)
        try phone.editWater(.set(1500), on: day, at: at)
        try phone.editWater(.adjust(-750), on: day, at: at)
        try phone.editWater(.set(100), on: day, at: at)
        try phone.editWater(.adjust(-500), on: day, at: at)
        try phone.editWater(.set(0), on: day, at: at)
        try phone.editWater(.adjust(-100), on: day, at: at)
        let rows = try phone.all(WaterLog.self)
        #expect(saved.allSatisfy(rows.contains))
        let edits = rows.filter { $0.at == at }
        #expect(edits.map(\.ml).sorted() == [-750, -650, -100, 1000])
        #expect(edits.allSatisfy { $0.day == day && !$0.removed })
        #expect(try phone.changes(after: seq).rows.map(\.table) == Array(repeating: "water_log", count: 4))
        #expect(try phone.water(on: day) == 0)
        #expect(try phone.water(on: nextDay) == 250)

        let bridge = try AZStore.inMemory()
        let batch = try phone.changes(after: 0)
        try bridge.apply(batch, from: "phone")
        try bridge.apply(batch, from: "phone")
        #expect(try bridge.water(on: day) == 0)
        #expect(try bridge.water(on: nextDay) == 250)
        #expect(try bridge.all(WaterLog.self).count == rows.count)
    }

    @Test func takeBackAfterASubtractionClampsAndTheNextGlassStillCounts() throws {
        let store = try AZStore.inMemory()
        try store.logWater(ml: 500, day: day, at: .distantPast)
        let original = try #require(try store.all(WaterLog.self).first)
        try store.editWater(.set(100), on: day)
        try store.removeLastWater(on: day)
        #expect(try store.water(on: day) == 0)
        #expect(try store.all(WaterLog.self).contains { $0.id == original.id && $0.removed })
        try store.logWater(day: day)
        #expect(try store.water(on: day) == 250)
        try store.removeLastWater(on: day)
        #expect(try store.water(on: day) == 0)
    }

    @Test func anAbsurdTotalIsCappedAndMinusAfterACorrectionStopsAtZero() throws {
        let store = try AZStore.inMemory()
        try store.editWater(.set(100_000), on: day)
        #expect(try store.water(on: day) == 10_000)
        try store.editWater(.set(300), on: day)
        try store.editWater(.adjust(-250), on: day)
        try store.editWater(.adjust(-250), on: day)
        #expect(try store.water(on: day) == 0)
        try store.removeLastWater(on: day)
        #expect(try store.water(on: day) == 0)
    }
}
