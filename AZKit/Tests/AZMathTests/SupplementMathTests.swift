import AZModel
import Testing

@testable import AZMath

@Suite struct SupplementMathTests {
    @Test func convertsToTheMicronutrientsOwnUnit() {
        #expect(SupplementMath.amount(of: .vitaminD, in: 1000, unit: .iu) == 25)
        #expect(SupplementMath.amount(of: .vitaminD, in: 40, unit: .iu) == 1)
        #expect(SupplementMath.amount(of: .vitaminD, in: 0.025, unit: .mg) == 25)
        #expect(SupplementMath.amount(of: .vitaminC, in: 1, unit: .g) == 1000)
        #expect(SupplementMath.amount(of: .iron, in: 18, unit: .mg) == 18)
        #expect(SupplementMath.amount(of: .iron, in: 18000, unit: .mcg) == 18)
        #expect(SupplementMath.amount(of: .fiber, in: 5000, unit: .mg) == 5)
        #expect(SupplementMath.amount(of: .vitaminA, in: 1, unit: .mg) == 1000)
    }

    @Test func unitsThatCannotConvertCountNothing() {
        #expect(SupplementMath.amount(of: .vitaminA, in: 5000, unit: .iu) == nil)
        #expect(SupplementMath.amount(of: .iron, in: 100, unit: .iu) == nil)
        #expect(SupplementMath.amount(of: .vitaminD, in: 1, unit: .capsule) == nil)
        #expect(SupplementMath.amount(of: .calcium, in: 1, unit: .tablet) == nil)
        #expect(SupplementMath.amount(of: .fiber, in: 1, unit: .scoop) == nil)
        #expect(SupplementMath.amount(of: .vitaminD, in: 0, unit: .iu) == nil)
        #expect(SupplementMath.note(for: .vitaminD, unit: .capsule)?.contains("Vitamin D") == true)
        #expect(SupplementMath.note(for: .vitaminD, unit: .iu) == nil)
    }
}
