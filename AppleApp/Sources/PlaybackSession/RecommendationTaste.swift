import Foundation

/// Hörverlauf als Filter für Empfehlungen.
///
/// YouTube liefert die Radio-Reihenfolge nach Ähnlichkeit, weiß aber nicht, was
/// hier ständig übersprungen wird. Diese reine Logik nimmt Songs heraus, die
/// meistens übersprungen werden, und schiebt Künstler, die fast immer
/// übersprungen werden, ans Ende. Alles andere behält die Radio-Reihenfolge.
enum RecommendationTaste {
    /// Ein gespeicherter Abspielvorgang, auf das Nötige reduziert.
    struct Outcome: Equatable {
        let trackId: String
        let artist: String
        let skipped: Bool
    }

    struct Profile: Equatable {
        var skippedTracks: Set<String> = []
        var avoidedArtists: Set<String> = []

        var isEmpty: Bool { skippedTracks.isEmpty && avoidedArtists.isEmpty }
    }

    /// Ein Song gilt als unerwünscht, wenn er mindestens zweimal und in mindestens
    /// der Hälfte der Fälle übersprungen wurde.
    static let trackMinimumSkips = 2
    static let trackSkipShare = 0.5
    /// Ein Künstler rutscht erst ans Ende, wenn er bei mindestens vier Starts zu
    /// drei Vierteln übersprungen wurde. Einzelne Ausreißer reichen nicht.
    static let artistMinimumPlays = 4
    static let artistSkipShare = 0.75

    static func profile(_ outcomes: [Outcome]) -> Profile {
        var tracks: [String: (plays: Int, skips: Int)] = [:]
        var artists: [String: (plays: Int, skips: Int)] = [:]
        for outcome in outcomes {
            let skip = outcome.skipped ? 1 : 0
            let track = tracks[outcome.trackId] ?? (0, 0)
            tracks[outcome.trackId] = (track.plays + 1, track.skips + skip)
            guard let key = artistKey(outcome.artist) else { continue }
            let artist = artists[key] ?? (0, 0)
            artists[key] = (artist.plays + 1, artist.skips + skip)
        }
        var result = Profile()
        for (id, row) in tracks
        where row.skips >= trackMinimumSkips && Double(row.skips) >= Double(row.plays) * trackSkipShare {
            result.skippedTracks.insert(id)
        }
        for (key, row) in artists
        where row.plays >= artistMinimumPlays && Double(row.skips) >= Double(row.plays) * artistSkipShare {
            result.avoidedArtists.insert(key)
        }
        return result
    }

    /// Unerwünschte Songs fallen weg, gemiedene Künstler kommen ans Ende.
    /// Die Reihenfolge innerhalb beider Gruppen bleibt die der Radio-Antwort.
    static func refine<Item>(
        _ items: [Item], profile: Profile,
        id: (Item) -> String, artist: (Item) -> String
    ) -> [Item] {
        guard !profile.isEmpty else { return items }
        var preferred: [Item] = []
        var avoided: [Item] = []
        for item in items where !profile.skippedTracks.contains(id(item)) {
            if let key = artistKey(artist(item)), profile.avoidedArtists.contains(key) {
                avoided.append(item)
            } else {
                preferred.append(item)
            }
        }
        return preferred + avoided
    }

    /// Hauptkünstler in Kleinbuchstaben: „Sezen Aksu & Tarkan“, „sezen aksu feat. x“
    /// und „Sezen Aksu - Topic“ zählen als derselbe Künstler.
    static func artistKey(_ credit: String) -> String? {
        var text = credit.lowercased()
        if let range = text.range(of: " - topic") { text.removeSubrange(range.lowerBound...) }
        for separator in [",", "&", " feat", " ft.", " x ", " with ", "•", "·"] {
            if let range = text.range(of: separator) { text = String(text[..<range.lowerBound]) }
        }
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? nil : key
    }
}
