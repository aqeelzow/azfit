import AZMath
import Testing

@Suite struct WaterEditTests {
    @Test func parsesBothUnitsAndPlainMillilitres() {
        for text in ["1.5 L", "1,5l", " 1500 mL ", "1500"] { #expect(WaterEdit.millilitres(text) == 1500) }
        #expect(WaterEdit.millilitres("0 L") == 0)
        #expect(WaterEdit.millilitres(".375 L") == 375)
        // A bare number of 20 or less is litres, a larger one is ml, and a unit always wins.
        for (text, ml) in [(String, Double)]([
            ("1.5", 1500.0), ("2", 2000), ("10", 10_000), ("0.5", 500), ("21", 21), ("250", 250), ("1.5 ml", 1.5), ("2 ml", 2),
            ("10 L", 10_000), ("9999", 9999),
        ]) {
            #expect(WaterEdit.millilitres(text) == ml)
        }
        for text in ["", "ml", "1..5 L", "-100", "10 oz", "NaN", "inf", "1e9", "1 5", "100 L", "500 L", "10001 ml", "20"] {
            #expect(WaterEdit.millilitres(text) == nil)
        }
    }

    @Test func stagesTapsInOrderAndPreservesTheKindOfEdit() {
        let empty = WaterEdit.adjust(0).adjusted(by: -750, from: 250)
        #expect(empty.total(from: 250) == 0)
        let relative = empty.adjusted(by: 100, from: 250)
        #expect(relative.total(from: 250) == 100)
        #expect(relative.total(from: 500) == 350)
        let absolute = WaterEdit.set(1500).adjusted(by: -100, from: 250)
        #expect(absolute.total(from: 500) == 1400)
    }

    @Test func neverGoesBelowZeroOrAboveTenLitres() {
        #expect(WaterEdit.adjust(-500).total(from: 200) == 0)
        #expect(WaterEdit.set(-5).total(from: 200) == 0)
        #expect(WaterEdit.set(100_000).total(from: 200) == WaterEdit.maxMl)
        #expect(WaterEdit.adjust(9000).total(from: 8000) == WaterEdit.maxMl)
        #expect(WaterEdit.adjust(0).adjusted(by: 99_999, from: 250).total(from: 250) == WaterEdit.maxMl)
    }
}
