import Foundation
import Testing

@testable import AZModel

@Suite struct OnboardingWeighInTests {
    /// 177.1 lb.
    private let reading = WeighIn(day: "2026-11-30", kg: 80.34, source: .health)

    @Test func typedWithoutHealthIsSavedNow() {
        let plan = OnboardingWeighIn.plan(weightKg: 80, health: nil, units: .canadian)
        #expect(plan == .saveNow)
        #expect(plan.savesAtStart)
        #expect(!plan.savesAfterImport(stored: []))
    }

    @Test func leftAsHealthGaveItWaitsForHealth() {
        let plan = OnboardingWeighIn.plan(weightKg: reading.kg, health: reading, units: .canadian)
        #expect(plan == .unlessHealthBringsIt(reading.id))
        #expect(!plan.savesAtStart)
    }

    @Test func retypingTheNumberShownIsNotAChange() throws {
        let retyped = try #require(UnitSystem.canadian.bodyWeightKg(typed: "177.1"))
        #expect(retyped != reading.kg)
        #expect(OnboardingWeighIn.plan(weightKg: retyped, health: reading, units: .canadian) == .unlessHealthBringsIt(reading.id))
        // Switching units after it filled doesn't change it either.
        #expect(!OnboardingWeighIn.plan(weightKg: reading.kg, health: reading, units: .british).savesAtStart)
    }

    @Test func aChangedWeightIsSavedNow() {
        let lessOnePound = reading.kg - 1 / UnitSystem.poundsPerKg
        #expect(OnboardingWeighIn.plan(weightKg: lessOnePound, health: reading, units: .canadian) == .saveNow)
        #expect(OnboardingWeighIn.plan(weightKg: lessOnePound, health: reading, units: .british) == .saveNow)
    }

    @Test func savedAfterImportOnlyWhenHealthsReadingDidntArrive() {
        let plan = OnboardingWeighIn.unlessHealthBringsIt(reading.id)
        #expect(plan.savesAfterImport(stored: []))
        #expect(plan.savesAfterImport(stored: [WeighIn(day: "2026-11-29", kg: 81, source: .health)]))
        #expect(!plan.savesAfterImport(stored: [reading]))
    }
}
