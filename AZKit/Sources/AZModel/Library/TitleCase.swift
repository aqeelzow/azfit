/// Title Case for names shown on the Lock Screen: "Lat pulldown" is "Lat Pulldown". A word that already has a capital
/// ("RDL", "EZ-bar") is left as written, and short joining words stay lowercase unless they come first or last.
public enum TitleCase {
    static let minor: Set<String> = [
        "a", "an", "and", "as", "at", "but", "by", "for", "in", "nor", "of", "on", "or", "per", "the", "to", "vs", "via", "with", "x",
    ]

    public static func apply(_ text: String) -> String {
        let words = text.split(separator: " ", omittingEmptySubsequences: false)
        let last = words.lastIndex { !$0.isEmpty }
        let first = words.firstIndex { !$0.isEmpty }
        return words.enumerated().map { index, word -> String in
            let word = String(word)
            if minor.contains(word), index != first, index != last { return word }
            return capitalizeParts(word)
        }
        .joined(separator: " ")
    }

    /// Capitalizes each part split by "-" or "/": "single-arm" is "Single-Arm", "EZ-bar" is "EZ-Bar". A part that
    /// already has a capital is left alone, and a short joining word inside stays lowercase: "Low-to-High".
    private static func capitalizeParts(_ word: String) -> String {
        var result = ""
        var part = ""
        var partIndex = 0
        func flush() {
            if part.contains(where: \.isUppercase) || (partIndex > 0 && minor.contains(part)) {
                result += part
            } else if let letter = part.firstIndex(where: \.isLetter) {
                result += part[..<letter] + part[letter].uppercased() + part[part.index(after: letter)...]
            } else {
                result += part
            }
            part = ""
            partIndex += 1
        }
        for character in word {
            if character == "-" || character == "/" {
                flush()
                result.append(character)
            } else {
                part.append(character)
            }
        }
        flush()
        return result
    }
}
