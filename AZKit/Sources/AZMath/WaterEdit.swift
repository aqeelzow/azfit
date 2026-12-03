import Foundation

/// A daily total replaces the current amount. An adjustment includes water logged since the editor opened.
public enum WaterEdit: Sendable, Equatable {
    case set(Double)
    case adjust(Double)

    public func total(from current: Double) -> Double {
        switch self {
        case .set(let amount): max(0, amount)
        case .adjust(let amount): max(0, current + amount)
        }
    }

    /// Stages another tap against the displayed total, including the zero floor after each subtraction.
    public func adjusted(by amount: Double, from original: Double) -> WaterEdit {
        let next = WaterEdit.adjust(amount).total(from: total(from: original))
        switch self {
        case .set: return .set(next)
        case .adjust: return .adjust(next - original)
        }
    }

    /// A bare number is millilitres. Both fields also accept an explicit ml or L suffix.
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
        let ml = litres ? value * 1000 : value
        return ml.isFinite ? ml : nil
    }
}
