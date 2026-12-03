import Foundation

/// Deterministic matching of the exercise names Div writes ("Standing DB Bicep Curl") to names in a list (the
/// library, the plan). Pure: same input, same answer. Case, punctuation, hyphens, plurals and common abbreviations
/// don't matter; a filler word like "standing" is dropped only when that makes the name match exactly one entry.
public enum ExerciseNames {
    /// Words that add nothing to which exercise it is. Modifiers that change the lift (incline, seated in a name
    /// that exists, single-arm) are never in here.
    static let fillers: Set<String> = ["standing", "seated", "free", "the", "a", "an", "with", "using", "bicep", "tricep", "exercise"]

    static let abbreviations: [String: [String]] = [
        "db": ["dumbbell"], "dbs": ["dumbbell"], "dumbell": ["dumbbell"], "bb": ["barbell"], "kb": ["kettlebell"],
        "sa": ["one", "arm"], "oh": ["overhead"], "ohp": ["overhead", "press"], "rdl": ["romanian", "deadlift"],
        "sldl": ["stiff", "leg", "deadlift"], "dl": ["deadlift"], "ezbar": ["ez", "bar"], "bw": ["bodyweight"],
        "single": ["one"], "calves": ["calf"],
    ]

    /// The words of a name, lowercased, without punctuation, abbreviations spelled out, plurals made singular.
    static func tokens(_ name: String) -> [String] {
        let cleaned = name.lowercased().unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : (scalar == "'" || scalar == "\u{2019}" ? "\0" : " ")
        }
        let words = String(cleaned).replacingOccurrences(of: "\0", with: "").split(separator: " ").map(String.init)
        var out: [String] = []
        for (index, word) in words.enumerated() {
            if let spelled = abbreviations[word] ?? abbreviations[singular(word)] {
                out.append(contentsOf: spelled)
            } else if word == "ez" {
                // "EZ curl" and "EZ-bar curl" are the same lift.
                out.append(contentsOf: index + 1 < words.count && words[index + 1] == "bar" ? ["ez"] : ["ez", "bar"])
            } else {
                out.append(singular(word))
            }
        }
        return out
    }

    private static func singular(_ word: String) -> String {
        guard word.count > 2, word.hasSuffix("s"), !word.hasSuffix("ss"), !word.hasSuffix("us") else { return word }
        if word.hasSuffix("ies") { return String(word.dropLast(3)) + "y" }
        if ["ches", "shes", "xes", "sses"].contains(where: word.hasSuffix) { return String(word.dropLast(2)) }
        return String(word.dropLast())
    }

    /// The comparison form: words joined without spaces, so "push-up", "pushup" and "push up" are one.
    static func key(_ tokens: [String]) -> String { tokens.joined() }

    /// The index of the name in `names` that `query` means, or nil when none does or it could be several.
    /// 1. The same name once case, punctuation, plurals and abbreviations are set aside.
    /// 2. The query without filler words, when that is exactly one name and the full query is none.
    /// 3. The query against names with their filler words left out ("overhead press" for "Standing overhead press"),
    ///    when exactly one name fits.
    public static func match(_ query: String, among names: [String]) -> Int? {
        let wanted = tokens(query)
        guard !wanted.isEmpty else { return nil }
        let keys = names.map { key(tokens($0)) }
        if let exact = keys.firstIndex(of: key(wanted)) { return exact }

        let stripped = wanted.filter { !fillers.contains($0) }
        if !stripped.isEmpty, stripped.count < wanted.count {
            let hits = keys.indices.filter { keys[$0] == key(stripped) }
            if hits.count == 1 { return hits[0] }
        }
        let bare = names.map { key(tokens($0).filter { !fillers.contains($0) }) }
        let hits = bare.indices.filter { bare[$0] == key(stripped.isEmpty ? wanted : stripped) }
        return hits.count == 1 ? hits[0] : nil
    }

    /// Up to `limit` indices of names that contain every word of `query` first, then those sharing the most words.
    /// Ties keep the order of `names`. Nothing for a query with no words.
    public static func search(_ query: String, among names: [String], limit: Int = 10) -> [Int] {
        let wanted = Set(tokens(query).filter { !fillers.contains($0) })
        guard !wanted.isEmpty else { return [] }
        let scored = names.enumerated().compactMap { index, name -> (index: Int, shared: Int, rank: [Int])? in
            let words = tokens(name)
            let shared = wanted.intersection(words).count
            // All the query's words first, then the most shared, then the shortest name (the least extra), then the list order.
            return shared == 0 ? nil : (index, shared, [shared == wanted.count ? 0 : 1, -shared, words.count, index])
        }
        return scored.sorted { $0.rank.lexicographicallyPrecedes($1.rank) }.prefix(limit).map(\.index)
    }
}
