import Testing

@testable import AZModel

@Suite struct SupplementCatalogTests {
    @Test func searchMatchesNamesAliasesAndSubstrings() {
        func names(_ q: String) -> [String] { SupplementCatalog.search(q).map(\.name) }
        #expect(names("creat") == ["Creatine"])
        #expect(names("CREATINE") == ["Creatine"])
        #expect(names("omega 3") == ["Fish Oil"])
        #expect(names("d3") == ["Vitamin D3"])
        #expect(names("mag").first == "Magnesium Glycinate")
        #expect(names("glycinate") == ["Magnesium Glycinate"])
        #expect(names("zzz").isEmpty)
        #expect(names("").count == SupplementCatalog.all.count)
        #expect(names("vitamin").first == "Vitamin D3" && names("vitamin").contains("Vitamin B12"))
    }

    @Test func catalogHasDefaultsAndMappings() {
        #expect(SupplementCatalog.all.count >= 20)
        let d3 = SupplementCatalog.search("d3")[0]
        #expect(d3.amount == 1000 && d3.unit == .iu && d3.micronutrient == .vitaminD)
        #expect(SupplementCatalog.search("creatine")[0].micronutrient == nil)
        #expect(Supplement(name: "X", amount: 1000, unit: .mcg).amountText == "1000 \u{00B5}g")
        #expect(Supplement(name: "X", amount: 1, unit: .scoop).amountText == "1 scoop")
    }
}
