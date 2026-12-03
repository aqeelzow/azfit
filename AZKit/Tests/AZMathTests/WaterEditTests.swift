import AZMath
import Testing

@Suite struct WaterEditTests {
    @Test func parsesBothUnitsAndPlainMillilitres() {
        for text in ["1.5 L", "1,5l", " 1500 mL ", "1500"] { #expect(WaterEdit.millilitres(text) == 1500) }
        #expect(WaterEdit.millilitres("0 L") == 0)
        #expect(WaterEdit.millilitres(".375 L") == 375)
        for text in ["", "ml", "1..5 L", "-100", "10 oz", "NaN", "inf", "1e9", "1 5"] {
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
}
