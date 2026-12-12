import Foundation

/// Tippfehler-tolerantes Filtern für die eigene Bibliothek.
///
/// Erst gilt der normale Teiltext-Vergleich (ohne Groß- und Kleinschreibung
/// und Akzente). Findet der nichts, darf jedes Suchwort ab vier Buchstaben um
/// einen Buchstaben vom Anfang eines Wortes im Text abweichen, ab acht
/// Buchstaben um zwei. „Beatels“ findet so „Beatles“, „Rhapsdy“ findet „Rhapsody“.
///
/// Nur Foundation, damit die CI die Regel ohne SwiftUI prüfen kann.
enum FuzzyMatch {
    static func matches(_ query: String, in fields: [String?]) -> Bool {
        let needle = fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !needle.isEmpty else { return true }
        let haystacks = fields.compactMap { $0 }.map(fold)
        if haystacks.contains(where: { $0.contains(needle) }) { return true }
        let words = haystacks.flatMap(split)
        let queryWords = split(needle)
        guard !queryWords.isEmpty else { return false }
        return queryWords.allSatisfy { queryWord in
            words.contains { word in
                if word.hasPrefix(queryWord) { return true }
                let allowed = queryWord.count >= 8 ? 2 : (queryWord.count >= 4 ? 1 : 0)
                guard allowed > 0 else { return false }
                // Mit dem Wortanfang gleicher Länge vergleichen, damit auch
                // halb getippte Wörter passen.
                let candidate = String(word.prefix(queryWord.count + allowed))
                return distance(queryWord, candidate, limit: allowed) <= allowed
                    || distance(queryWord, String(word.prefix(queryWord.count)), limit: allowed) <= allowed
            }
        }
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    private static func split(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    /// Abstand nach Damerau-Levenshtein (eingeschränkt): Einfügen, Löschen,
    /// Ersetzen und das Vertauschen zweier Nachbarbuchstaben kosten je 1.
    /// `limit` spart nur die Rechnung bei sehr unterschiedlich langen Wörtern.
    static func distance(_ a: String, _ b: String, limit: Int) -> Int {
        let a = Array(a), b = Array(b)
        if abs(a.count - b.count) > limit { return limit + 1 }
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var beforePrevious = Array(repeating: 0, count: b.count + 1)
        var previous = Array(0...b.count)
        var current = Array(repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                var value = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    value = min(value, beforePrevious[j - 2] + 1)
                }
                current[j] = value
            }
            (beforePrevious, previous, current) = (previous, current, beforePrevious)
        }
        return previous[b.count]
    }
}
