import Foundation

/// Übersetzt bekannte englische Regaltitel von YouTube Music ins Deutsche.
///
/// Die Anfrage an YouTube Music bleibt englisch, weil Parser und Erkennung
/// (etwa „Recents“) an den englischen Titeln hängen. Übersetzt wird erst bei
/// der Anzeige; Kennungen und Vergleiche sehen weiter den Originaltext.
enum ShelfTitleTranslation {
    /// Ganze Titel, kleingeschrieben verglichen.
    private static let exact: [String: String] = [
        "quick picks": "Schnellauswahl",
        "listen again": "Nochmal hören",
        "recents": "Zuletzt gespielt",
        "recently played": "Zuletzt gespielt",
        "new releases": "Neuerscheinungen",
        "new albums & singles": "Neue Alben & Singles",
        "albums & singles": "Alben & Singles",
        "albums": "Alben",
        "singles": "Singles",
        "singles & eps": "Singles & EPs",
        "songs": "Songs",
        "top songs": "Top-Songs",
        "videos": "Videos",
        "music videos": "Musikvideos",
        "recommended music videos": "Empfohlene Musikvideos",
        "music videos for you": "Musikvideos für dich",
        "mixed for you": "Für dich gemixt",
        "your mixes": "Deine Mixe",
        "forgotten favorites": "Vergessene Lieblinge",
        "from the community": "Aus der Community",
        "from your library": "Aus deiner Bibliothek",
        "long listening": "Für lange Hörsessions",
        "recommended radios": "Empfohlene Radios",
        "covers and remixes": "Covers und Remixe",
        "live performances": "Live-Auftritte",
        "fans might also like": "Fans gefällt auch",
        "fans also like": "Fans gefällt auch",
        "featured on": "Enthalten in",
        "playlists": "Playlists",
        "latest release": "Neueste Veröffentlichung",
        "trending": "Im Trend",
        "charts": "Charts",
        "top charts": "Top-Charts",
        "moods & genres": "Stimmungen & Genres",
        "keep listening": "Weiterhören",
        "similar to": "Ähnlich wie",
        "more like this": "Mehr davon",
        "because you listened to": "Weil du gehört hast",
        "start radio": "Radio starten",
        "episodes": "Folgen",
        "podcasts": "Podcasts",
    ]

    /// Titelanfänge wie „Similar to Ciwan Haco“: der Rest bleibt stehen.
    private static let prefixes: [(String, String)] = [
        ("similar to ", "Ähnlich wie "),
        ("because you listened to ", "Weil du gehört hast: "),
        ("more from ", "Mehr von "),
        ("fans might also like ", "Fans gefällt auch "),
    ]

    static func translate(_ text: String, locale: Locale) -> String {
        guard locale.language.languageCode?.identifier == "de" else { return text }
        return german(text)
    }

    static func german(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let shouting = trimmed == trimmed.uppercased() && trimmed != lower
        if let hit = exact[lower] {
            return shouting ? hit.uppercased() : hit
        }
        for (english, german) in prefixes where lower.hasPrefix(english) {
            let rest = String(trimmed.dropFirst(english.count))
            return (shouting ? german.uppercased() : german) + rest
        }
        return text
    }
}
