import Foundation

/// A daily total replaces the current amount. An adjustment includes water logged since the editor opened.
public enum WaterEdit: Sendable, Equatable {
    case set(Double)
    case adjust(Double)

    /// The most one day can hold: 10 L. Anything above it is a typo, so it is refused or capped, never saved.
    public static let maxMl = 10_000.0

    public func total(from current: Double) -> Double {
        let raw =
            switch self {
            case .set(let amount): amount
            case .adjust(let amount): current + amount
            }
        return min(WaterEdit.maxMl, max(0, raw))
    }

    /// Stages another tap against the displayed total, including the zero floor after each subtraction.
    public func adjusted(by amount: Double, from original: Double) -> WaterEdit {
        let next = WaterEdit.adjust(amount).total(from: total(from: original))
        switch self {
        case .set: return .set(next)
        case .adjust: return .adjust(next - original)
        }
    }

    /// Text to millilitres. An explicit "ml" or "L" always wins. A bare number of 20 or less is litres ("1.5" is 1500,
    /// "2" is 2000); a larger bare number is millilitres ("250" is 250). Nil for anything that isn't a number or is over 10 L.
    public static func millilitres(_ text: String) -> Double? {
        var number = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let litres = number.hasSuffix("l") && !number.hasSuffix("ml")
        if number.hasSuffix("ml") {
            number.removeLast(2)
        } else if litres {
            number.removeLast()
        }
        number = number.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard number.allSatisfy({ $0.isNumber || $0 == "." }), let value = Double(number) else { return nil }
        let bare = !litres && !text.lowercased().contains("ml")
        let ml = litres || (bare && value <= 20) ? value * 1000 : value
        return ml.isFinite && ml <= maxMl ? ml : nil
    }
}
