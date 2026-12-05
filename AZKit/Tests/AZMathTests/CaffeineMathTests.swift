import AZModel
import Foundation
import Testing

@testable import AZMath

@Suite struct CaffeineMathTests {
    let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    var midnight: Date { Date(timeIntervalSince1970: 1_799_971_200) }
    func at(_ hour: Double) -> Date { midnight.addingTimeInterval(hour * 3600) }

    @Test func halvesEveryFiveHours() {
        let intake = CaffeineIntake(at: at(8), mg: 200)
        #expect(abs(CaffeineMath.inBody([intake], at: at(13)) - 100) < 0.001)
        #expect(abs(CaffeineMath.inBody([intake], at: at(18)) - 50) < 0.001)
        #expect(CaffeineMath.inBody([intake], at: at(7)) == 0)
    }

    @Test func clearTimeIsWhenItDropsUnderTheSleepLine() {
        let intake = CaffeineIntake(at: at(8), mg: 200)
        let clear = CaffeineMath.clearTime([intake], at: at(9))
        // 200 mg falls to 50 after two half-lives, 10 hours.
        #expect(abs((clear?.timeIntervalSince(at(18)) ?? 999)) < 1)
        #expect(CaffeineMath.clearTime([intake], at: at(20)) == nil)
    }

    @Test func statusUsesTimedFoodsAndSupplementsAndSkipsUntimed() {
        let timed = Meal(
            day: "d", at: at(8), name: "Latte", kcal: 1, proteinG: 0, carbsG: 0, fatG: 0, source: .typed, micros: ["caffeine": 100])
        let untimed = Meal(
            day: "d", at: at(8), name: "Cola", kcal: 1, proteinG: 0, carbsG: 0, fatG: 0, source: .typed, micros: ["caffeine": 40],
            hasTime: false)
        let pill = Supplement(name: "Caffeine", amount: 100, unit: .mg, micronutrient: .caffeine)
        let capsules = Supplement(name: "Pre", amount: 1, unit: .capsule, micronutrient: .caffeine)
        let status = CaffeineMath.status(
            meals: [timed, untimed],
            supplements: [TakenSupplement(supplement: pill, at: at(8)), TakenSupplement(supplement: capsules, at: at(8))],
            now: at(13))
        #expect(abs(status.inBodyMg - 100) < 0.001)
        #expect(status.untimedFoods == 1 && status.untimed.first?.name == "Cola")
        #expect(status.intakes.count == 2)
        #expect(status.clearAt != nil)
    }

    @Test func seriesRunsEveryTenMinutesFromSixOrFirstIntakeToMidnight() {
        let late = [CaffeineIntake(at: at(9), mg: 100)]
        let s = CaffeineMath.series(late, dayStart: midnight, calendar: cal)
        #expect(s.first?.at == at(6) && s.last?.at == at(24))
        #expect(s.count == 18 * 6 + 1)
        #expect(s.first?.mg == 0)
        let early = CaffeineMath.series([CaffeineIntake(at: at(4), mg: 100)], dayStart: midnight, calendar: cal)
        #expect(early.first?.at == at(4))
        #expect(CaffeineMath.series([], dayStart: midnight, calendar: cal).isEmpty)
    }

    @Test func seriesCarriesInYesterdaysLateIntake() {
        let yesterday = [CaffeineIntake(at: at(-2), mg: 200)]
        let s = CaffeineMath.series([], carryIn: yesterday, dayStart: midnight, calendar: cal)
        #expect(!s.isEmpty)
        #expect(abs((s.first?.mg ?? 0) - 200 * pow(0.5, 8 / 5)) < 0.001)
    }

    @Test func lineReadsAsOneSentenceFragment() {
        let now = at(9)
        let status = CaffeineMath.status(
            meals: [],
            supplements: [TakenSupplement(supplement: Supplement(name: "C", amount: 200, unit: .mg, micronutrient: .caffeine), at: at(8))],
            now: now)
        let line = status.line { _ in "22:40" }
        #expect(line?.hasPrefix("About 175 mg in you now \u{00B7} under 50 mg by") == true)
        #expect(CaffeineMath.status(meals: [], supplements: [], now: now).line { _ in "" } == nil)
    }
}
