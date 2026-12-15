import Foundation
import RedBitShared

/// Speichert gefundene Liedtexte auf dem Gerät, damit sie beim nächsten Mal
/// sofort und auch ohne Internet da sind.
///
/// Eine JSON-Datei je Song unter Application Support/Lyrics. Höchstens
/// `limit` Dateien; die am längsten nicht gelesenen fallen zuerst weg. Der
/// Speicher ist nur ein Vorrat: Ein frischer Fund aus dem Netz ersetzt ihn.
final class OfflineLyricsStore: @unchecked Sendable {
    static let shared = OfflineLyricsStore()
    static let limit = 800

    struct Entry: Codable {
        var label: String
        var lines: [Line]
    }

    struct Word: Codable {
        var startMs: Int64
        var endMs: Int64
        var text: String
    }

    struct Line: Codable {
        var timeMs: Int64
        var text: String
        var words: [Word]
        var sungUntilMs: Int64?
        var end: Bool
        var background: [Line]?

        init(_ line: LyricLineDto) {
            timeMs = line.timeMs
            text = line.text
            words = line.words.map { Word(startMs: $0.startMs, endMs: $0.endMs, text: $0.text) }
            sungUntilMs = line.sungUntilMs?.int64Value
            end = line.alignment == .end
            background = line.background.map { [Line($0)] }
        }

        func model() -> LyricLineDto {
            LyricLineDto(
                timeMs: timeMs,
                text: text,
                words: words.map { LyricWordDto(startMs: $0.startMs, endMs: $0.endMs, text: $0.text) },
                sungUntilMs: sungUntilMs.map { KotlinLong(value: $0) },
                background: background?.first?.model(),
                alignment: end ? LyricAlignment.end : LyricAlignment.start
            )
        }
    }

    private let queue = DispatchQueue(label: "red.lyrics.offline", qos: .utility)
    private let folder: URL

    init(folder: URL? = nil) {
        self.folder = folder ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lyrics", isDirectory: true)
    }

    private func url(for id: String) -> URL {
        // Dateinamen ohne Schrägstriche und Doppelpunkte (lokale Pfade als IDs).
        let safe = id.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" ? String($0) : "_" }.joined()
        return folder.appendingPathComponent(String(safe.prefix(120)) + ".json")
    }

    /// Read original cached text for local classification without updating LRU
    /// timestamps, converting to Kotlin objects or fetching a new lyric.
    func cachedTextForLanguage(id: String) -> String? {
        guard let data = try? Data(contentsOf: url(for: id)),
              let entry = try? JSONDecoder().decode(Entry.self, from: data) else { return nil }
        return entry.lines.prefix(160).map(\.text).joined(separator: " ")
    }

    /// Liest gespeicherte Zeilen; `nil`, wenn es keine gibt.
    func load(id: String) -> (label: String, lines: [LyricLineDto])? {
        let file = url(for: id)
        guard let data = try? Data(contentsOf: file),
              let entry = try? JSONDecoder().decode(Entry.self, from: data),
              !entry.lines.isEmpty else { return nil }
        // Zuletzt gelesen: zählt für das Aufräumen.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return (entry.label, entry.lines.map { $0.model() })
    }

    func save(id: String, label: String, lines: [LyricLineDto]) {
        guard !id.isEmpty, !lines.isEmpty else { return }
        let entry = Entry(label: label, lines: lines.map(Line.init))
        let file = url(for: id)
        let folder = self.folder
        queue.async {
            guard let data = try? JSONEncoder().encode(entry) else { return }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
            Self.prune(folder)
        }
    }

    func clear() {
        let folder = self.folder
        queue.async { try? FileManager.default.removeItem(at: folder) }
    }

    private static func prune(_ folder: URL) {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys), files.count > limit else { return }
        let dated = files.map { url in
            (url, (try? url.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast)
        }.sorted { $0.1 < $1.1 }
        for (url, _) in dated.prefix(files.count - limit) {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
