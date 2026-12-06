import Foundation

/// Lokale Sternbewertung eines Titels (1 bis 5 Sterne).
///
/// Die Bewertung ist unabhängig vom YouTube-Like, bleibt nur auf diesem Gerät und
/// übersteht Neustarts. Schlüssel ist die Video-ID des Titels, sonst die ID des
/// Eintrags (lokale Dateien).
@MainActor
@Observable
final class TrackRatingStore {
    static let shared = TrackRatingStore()

    static let range = 1...5

    private(set) var ratings: [String: Int] = [:]
    private let fileURL: URL

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BitChord", isDirectory: true)
        fileURL = support.appendingPathComponent("track-ratings.json")
        load()
    }

    func rating(for key: String) -> Int? {
        ratings[key]
    }

    /// Setzt die Bewertung, `nil` entfernt sie. Werte außerhalb von 1 bis 5 werden ignoriert.
    func setRating(_ rating: Int?, for key: String) {
        guard let rating else {
            guard ratings.removeValue(forKey: key) != nil else { return }
            persist()
            return
        }
        guard Self.range.contains(rating), ratings[key] != rating else { return }
        ratings[key] = rating
        persist()
    }

    /// Eine defekte oder fehlende Datei ergibt eine leere Bewertungsliste, ohne Absturz.
    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: Int].self, from: data) else { return }
        ratings = decoded.filter { Self.range.contains($0.value) }
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(ratings).write(to: fileURL, options: .atomic)
        } catch {
            PlaybackDebugLog.shared.record("track ratings could not be saved: \(error.localizedDescription)")
        }
    }
}
