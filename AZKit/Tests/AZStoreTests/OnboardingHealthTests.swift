import AZModel
import Foundation
import Testing

@testable import AZStore

/// Onboarding when Apple Health filled in the weight: Health's reading is the weigh-in, and the target is the same.
@Suite struct OnboardingHealthTests {
    private let today = "2026-12-02"

    @Test func withoutTheWeighInTheTargetIsTheSame() throws {
        let typed = try AZStore.inMemory()
        try typed.start(person(), weightKg: 82, today: today)
        let fromHealth = try AZStore.inMemory()
        try fromHealth.start(person(), weightKg: 82, today: today, savesWeighIn: false)

        #expect(try typed.all(WeighIn.self).map(\.kg) == [82])
        #expect(try fromHealth.all(WeighIn.self).isEmpty)
        let targets = try typed.all(NutritionTarget.self).map { [$0.kcal, Int($0.proteinGPerKg * 100)] }
        #expect(!targets.isEmpty)
        #expect(try fromHealth.all(NutritionTarget.self).map { [$0.kcal, Int($0.proteinGPerKg * 100)] } == targets)
    }

    @Test func healthsHistoryGivesOneWeighIn() throws {
        let store = try AZStore.inMemory()
        let reading = WeighIn(day: "2026-11-30", kg: 82, source: .health)
        let plan = OnboardingWeighIn.plan(weightKg: 82, health: reading, units: .canadian)
        try store.start(person(), weightKg: 82, today: today, savesWeighIn: plan.savesAtStart)
        try store.importWeighIns([WeighIn(day: "2026-11-20", kg: 83, source: .health), reading])

        #expect(!plan.savesAfterImport(stored: try store.all(WeighIn.self)))
        #expect(try store.all(WeighIn.self).count == 2)
    }
}
