import Foundation

/// Ein einzelner Abspielvorgang: welcher Titel, wann, wie lange gehört.
///
/// Replay zählt Minuten und Plays je Monat und Tag zusammen. Für „wann genau lief
/// was“, Songseiten mit Verlauf, den Kalender und Hör-Serien braucht es dagegen
/// jeden Vorgang einzeln. Pausieren und Weiterhören innerhalb von zehn Minuten
/// bleibt derselbe Vorgang.
struct PlayEvent: Codable, Identifiable, Hashable {
    var id: String { "\(trackId)@\(Int64(start))" }
    let trackId: String
    var title: String
    var artist: String
    var album: String?
    var art: String?
    /// Beginn in Millisekunden seit 1970.
    let start: Double
    /// Zuletzt gehörter Moment in Millisekunden seit 1970.
    var end: Double
    /// Tatsächlich gehörte Millisekunden (ohne Pausen).
    var ms: Double
    /// Titellänge in Sekunden; 0, wenn unbekannt.
    var duration: Double

    var startDate: Date { Date(timeIntervalSince1970: start / 1000) }

    /// Bis (fast) zum Ende gehört.
    var completed: Bool {
        duration > 0 ? ms >= duration * 1000 * 0.85 : ms >= 120_000
    }

    /// Nach weniger als 30 Sekunden gewechselt.
    var skipped: Bool { !completed && ms < 30_000 }
}

/// Speichert jeden Abspielvorgang, eine JSON-Datei je Monat unter
/// `listening/plays/JJJJ-MM.json`, neben den Replay-Monatsdateien.
///
/// Wie `ListeningStore` kommen die Proben vom Wiedergabetakt auf dem Hauptthread;
/// das Schreiben läuft gebündelt auf einer Hintergrundschlange. Gelesen wird von
/// der Platte plus dem offenen Monat im Speicher, abgesichert durch eine Sperre,
/// damit Replay auch abseits des Hauptthreads lesen kann.
final class PlayHistoryLog: @unchecked Sendable {
    static let shared = PlayHistoryLog()

    /// Pause bis zu dieser Länge gilt als Weiterhören desselben Vorgangs.
    private static let resumeWindowMs: Double = 10 * 60 * 1000
    /// Kürzere Vorgänge werden nicht gespeichert (Vorhören, Fehlstart).
    private static let minimumMs: Double = 5_000
    private static let writeInterval: TimeInterval = 5

    private let lock = NSLock()
    private let writeQueue = DispatchQueue(label: "com.babat.bbtbit.play-history", qos: .utility)
    private var openMonth: String
    private var openEvents: [PlayEvent]
    private var current: PlayEvent?
    private var writeScheduled = false

    init() {
        let key = ListeningStore.monthKey()
        openMonth = key
        openEvents = Self.readMonth(key)
    }

    // MARK: - Aufnahme

    /// Eine Probe des Wiedergabetakts: `playedMs` seit der letzten Probe.
    func sample(
        id: String, title: String, artist: String, album: String?, art: String?,
        duration: Double, playedMs: Double, at date: Date = Date()
    ) {
        let now = date.timeIntervalSince1970 * 1000
        lock.lock()
        if var running = current, running.trackId == id, now - running.end <= Self.resumeWindowMs {
            running.ms += playedMs
            running.end = now
            running.title = title
            running.artist = artist
            if running.duration <= 0 { running.duration = duration }
            current = running
        } else {
            finishCurrentLocked()
            current = PlayEvent(
                trackId: id, title: title, artist: artist, album: album, art: art,
                start: now - playedMs, end: now, ms: playedMs, duration: duration
            )
        }
        lock.unlock()
        scheduleWrite()
    }

    /// Wiedergabe angehalten. Der Vorgang bleibt offen, damit Weiterhören ihn
    /// fortsetzt; gespeichert wird er trotzdem sofort.
    func stop() {
        scheduleWrite()
    }

    private func finishCurrentLocked() {
        guard let done = current else { return }
        current = nil
        guard done.ms >= Self.minimumMs else { return }
        let month = ListeningStore.monthKey(done.startDate)
        if month != openMonth {
            let previous = (openMonth, openEvents)
            writeQueue.async { Self.writeMonth(previous.0, previous.1) }
            openMonth = month
            openEvents = Self.readMonth(month)
        }
        openEvents.append(done)
    }

    private func scheduleWrite() {
        #if DEBUG
        if ListeningStore.persistenceDisabled { return }
        #endif
        lock.lock()
        guard !writeScheduled else { lock.unlock(); return }
        writeScheduled = true
        lock.unlock()
        writeQueue.asyncAfter(deadline: .now() + Self.writeInterval) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.writeScheduled = false
            let month = self.openMonth
            var events = self.openEvents
            if let running = self.current, running.ms >= Self.minimumMs,
               ListeningStore.monthKey(running.startDate) == month {
                events.append(running)
            }
            self.lock.unlock()
            Self.writeMonth(month, events)
        }
    }

    // MARK: - Lesen

    /// Alle Vorgänge im Zeitraum, älteste zuerst.
    func events(from start: Date, to end: Date) -> [PlayEvent] {
        let lower = start.timeIntervalSince1970 * 1000
        let upper = end.timeIntervalSince1970 * 1000
        return allEvents().filter { $0.start >= lower && $0.start < upper }
    }

    /// Alle gespeicherten Vorgänge, älteste zuerst, einschließlich des laufenden.
    func allEvents() -> [PlayEvent] {
        lock.lock()
        let month = openMonth
        var memory = openEvents
        if let running = current, running.ms >= Self.minimumMs { memory.append(running) }
        lock.unlock()
        var result: [PlayEvent] = []
        for key in Self.monthFiles() where key != month {
            result.append(contentsOf: Self.readMonth(key))
        }
        result.append(contentsOf: memory)
        return result.sorted { $0.start < $1.start }
    }

    /// Alle Vorgänge eines Titels, älteste zuerst.
    func events(forTrack id: String) -> [PlayEvent] {
        allEvents().filter { $0.trackId == id }
    }

    // MARK: - Sicherung

    /// Alle Vorgänge als JSON-Liste, für die Sicherung.
    func exportJSON() -> Data? {
        try? JSONEncoder().encode(allEvents())
    }

    /// Übernimmt Vorgänge aus einer Sicherung. Schon vorhandene (gleicher Titel,
    /// gleicher Beginn) bleiben, nichts wird doppelt gezählt.
    func importJSON(_ data: Data) {
        guard let incoming = try? JSONDecoder().decode([PlayEvent].self, from: data), !incoming.isEmpty else { return }
        let byMonth = Dictionary(grouping: incoming) { ListeningStore.monthKey($0.startDate) }
        lock.lock()
        for (month, events) in byMonth {
            let existing = month == openMonth ? openEvents : Self.readMonth(month)
            let known = Set(existing.map(\.id))
            let merged = (existing + events.filter { !known.contains($0.id) }).sorted { $0.start < $1.start }
            if month == openMonth {
                openEvents = merged
            } else {
                writeQueue.async { Self.writeMonth(month, merged) }
            }
        }
        lock.unlock()
        scheduleWrite()
    }

    // MARK: - Dateien

    private static var folder: URL { ListeningStore.playsFolder }

    private static func readMonth(_ key: String) -> [PlayEvent] {
        let url = folder.appendingPathComponent("\(key).json")
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([PlayEvent].self, from: data)) ?? []
    }

    private static func writeMonth(_ key: String, _ events: [PlayEvent]) {
        guard !events.isEmpty, let data = try? JSONEncoder().encode(events) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent("\(key).json"), options: .atomic)
    }

    private static func monthFiles() -> [String] {
        guard let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else {
            return []
        }
        return urls.filter { $0.pathExtension == "json" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted()
    }
}
