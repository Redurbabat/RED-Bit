import Foundation

/// Findet Songs, die in der Bibliothek mehrfach vorkommen: gleicher Titel und
/// gleicher Künstler, unabhängig von Groß- und Kleinschreibung, Akzenten und
/// Zusätzen wie „(Official Video)“ oder „[Remastered 2011]“.
///
/// Nur Foundation, damit die CI die Regel ohne SwiftUI prüfen kann.
enum DuplicateSongs {
    /// Wörter, an denen ein Klammerzusatz als bloße Fassungsangabe erkannt wird.
    private static let noiseWords: Set<String> = [
        "official", "video", "audio", "lyric", "lyrics", "remaster", "remastered",
        "visualizer", "hd", "4k", "explicit", "clean",
    ]

    /// Vergleichsschlüssel aus Titel und Künstler.
    static func key(title: String, artist: String) -> String {
        "\(normalized(stripNoise(title)))|\(normalized(primaryArtist(artist)))"
    }

    /// Gruppen mit mindestens zwei Einträgen, größte Gruppe zuerst, sonst nach Titel.
    static func groups<Item>(_ items: [Item], title: (Item) -> String, artist: (Item) -> String) -> [[Item]] {
        var order: [String] = []
        var buckets: [String: [Item]] = [:]
        for item in items {
            let key = key(title: title(item), artist: artist(item))
            guard !key.hasPrefix("|") else { continue }
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(item)
        }
        return order
            .compactMap { buckets[$0] }
            .filter { $0.count > 1 }
            .enumerated()
            .sorted { lhs, rhs in
                lhs.element.count != rhs.element.count ? lhs.element.count > rhs.element.count : lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Entfernt Klammerzusätze, die nur die Fassung beschreiben. Andere
    /// Klammern wie „(Live)“ oder „(Acoustic)“ bleiben Teil des Titels.
    private static func stripNoise(_ title: String) -> String {
        let pairs: [Character: Character] = ["(": ")", "[": "]"]
        var result = ""
        var rest = Substring(title)
        while let index = rest.firstIndex(where: { pairs[$0] != nil }) {
            result += rest[..<index]
            let close = pairs[rest[index]]!
            let afterOpen = rest.index(after: index)
            guard let closeIndex = rest[afterOpen...].firstIndex(of: close) else {
                rest = rest[index...]
                break
            }
            let words = normalized(String(rest[afterOpen..<closeIndex])).split(separator: " ")
            if !words.contains(where: { noiseWords.contains(String($0)) }) {
                result += rest[index...closeIndex]
            }
            rest = rest[rest.index(after: closeIndex)...]
        }
        return result + rest
    }

    /// Erster Künstler einer Aufzählung, damit „A & B“ und „A, B“ zu „A“ passen.
    private static func primaryArtist(_ artist: String) -> String {
        var first = artist
        for separator in [",", " & ", " feat. ", " ft. ", " x ", " und ", " and ", " • "] {
            if let range = first.range(of: separator, options: .caseInsensitive) {
                first = String(first[..<range.lowerBound])
            }
        }
        return first
    }
}
