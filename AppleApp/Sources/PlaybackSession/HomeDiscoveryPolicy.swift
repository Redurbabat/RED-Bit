import Foundation

enum HomeMediaFilter: String, CaseIterable, Identifiable {
    case all, music, videos
    var id: String { rawValue }
    var title: String {
        switch self { case .all: "Alle"; case .music: "Musik"; case .videos: "Videos" }
    }
    func includes(video: Bool) -> Bool {
        switch self { case .all: true; case .music: !video; case .videos: video }
    }
}

enum HomeMixMood: String, CaseIterable, Identifiable {
    case balanced, familiar, curious
    var id: String { rawValue }
    var title: String {
        switch self { case .balanced: "Gemischt"; case .familiar: "Vertraut"; case .curious: "Neugierig" }
    }
}

enum HomeDayPart: String {
    case morning, day, evening, night
    var title: String {
        switch self {
        case .morning: "Dein Morgenmix"
        case .day: "Dein Tagesmix"
        case .evening: "Dein Abendmix"
        case .night: "Dein Nachtmix"
        }
    }
    static func at(_ date: Date, calendar: Calendar = .current) -> HomeDayPart {
        switch calendar.component(.hour, from: date) {
        case 5..<11: .morning
        case 11..<17: .day
        case 17..<23: .evening
        default: .night
        }
    }
}

/// Lokale Signale aus dem bestehenden Abspielprotokoll. Kein Konto- oder
/// Netzwerkzugriff in der Auswahlfunktion.
struct HomeListeningSignal {
    let entry: QueueEntry
    let start: Double
    let end: Double
    let milliseconds: Double
    let completed: Bool
}

struct HomeTasteProfile {
    var artistAffinity: [String: Double] = [:]
    var dayPartAffinity: [HomeDayPart: [String: Double]] = [:]
    var skipCounts: [String: Int] = [:]
    var lastHeard: [String: Double] = [:]
    var heardRecordings: Set<String> = []
    var priorRecommendations: [String: Double] = [:]

    static func learn(_ input: [HomeListeningSignal], now: Date, calendar: Calendar = .current) -> HomeTasteProfile {
        let time = now.timeIntervalSince1970
        let signals = Array(input.filter {
            $0.start.isFinite && $0.end.isFinite && $0.milliseconds.isFinite &&
            $0.start >= time - 30 * 86400 && $0.end <= time && $0.end >= $0.start &&
            $0.milliseconds >= 5000 && HomeMixBuilder.isYouTubeID($0.entry.id)
        }.sorted { $0.start < $1.start }.suffix(1000))
        var profile = HomeTasteProfile()
        for (i, signal) in signals.enumerated() {
            let entry = signal.entry
            profile.lastHeard[entry.id] = max(profile.lastHeard[entry.id] ?? 0, signal.end)
            profile.heardRecordings.insert(HomeMixBuilder.recordingKey(entry))
            let artist = HomeMixBuilder.artistKey(entry)
            let age = max(0, time - signal.end)
            let weight = exp(-age / (14 * 86400))
            // Nur kurze, abgeschlossene Wechsel zählen als negatives Signal.
            // Eine Pause, der laufende Titel oder ein Fehlstart allein nicht.
            let next = i + 1 < signals.count ? signals[i + 1] : nil
            let switched = next.map {
                $0.entry.id != entry.id && $0.start >= signal.end &&
                $0.start - signal.end <= 120
            } ?? false
            if !signal.completed && signal.milliseconds < 30_000 && switched {
                profile.skipCounts[entry.id, default: 0] += 1
                continue
            }
            guard signal.completed || signal.milliseconds >= 30_000, !artist.isEmpty else { continue }
            let minutes = min(8, signal.milliseconds / 60_000)
            let contribution = weight * (minutes + (signal.completed ? 1 : 0))
            profile.artistAffinity[artist, default: 0] += contribution
            let part = HomeDayPart.at(Date(timeIntervalSince1970: signal.start), calendar: calendar)
            profile.dayPartAffinity[part, default: [:]][artist, default: 0] += contribution
        }
        return profile
    }

    func score(_ entry: QueueEntry, now: Date, calendar: Calendar = .current) -> Double {
        let time = now.timeIntervalSince1970
        let artist = HomeMixBuilder.artistKey(entry)
        let affinity = artistAffinity[artist, default: 0]
        let part = HomeDayPart.at(now, calendar: calendar)
        let contextual = dayPartAffinity[part]?[artist] ?? 0
        let contextBonus = min(2.0, log1p(max(0.0, contextual)))
        let taste = min(6, log1p(max(0, affinity)) * 2)
        let skips = Double(min(4, skipCounts[entry.id, default: 0])) * 4
        let recent = Self.decayingPenalty(since: lastHeard[entry.id], time: time,
                                          duration: 259_200.0, strength: 4.0)
        let shown = Self.decayingPenalty(since: priorRecommendations[entry.id], time: time,
                                         duration: 604_800.0, strength: 5.0)
        return taste + contextBonus - skips - recent - shown
    }

    private static func decayingPenalty(since timestamp: Double?, time: Double,
                                        duration: Double, strength: Double) -> Double {
        guard let timestamp, timestamp.isFinite else { return 0 }
        let elapsed: Double = max(0.0, time - timestamp)
        let remaining: Double = max(0.0, 1.0 - elapsed / duration)
        return remaining * strength
    }

    static func exposure(_ old: [String: Double], adding ids: [String], now: Date) -> [String: Double] {
        let time = now.timeIntervalSince1970
        var result = old.filter { HomeMixBuilder.isYouTubeID($0.key) && $0.value.isFinite &&
            $0.value <= time && $0.value >= time - 7 * 86400 }
        for id in ids where HomeMixBuilder.isYouTubeID(id) { result[id] = time }
        let bounded = result.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(300)
        return Dictionary(uniqueKeysWithValues: bounded.map { ($0.key, $0.value) })
    }
}

enum HomeMixBuilder {
    /// Die Mischung bleibt beim Lesen stabil. Nur ein bewusstes Aktualisieren
    /// dreht die Auswahl weiter; ein Timeline-Tick startet keinen neuen Mix.
    static func build(history: [QueueEntry], feed: [QueueEntry], mood: HomeMixMood,
                      date: Date, calendar: Calendar = .current, rotation: Int = 0,
                      limit: Int = 24, taste: HomeTasteProfile = .init()) -> [QueueEntry] {
        guard limit > 0 else { return [] }
        let known = Set(history.map(\.id)).union(taste.lastHeard.keys)
        let knownRecordings = Set(history.map(recordingKey)).union(taste.heardRecordings)
        let seed = "\(calendar.startOfDay(for: date).timeIntervalSince1970)-\(HomeDayPart.at(date, calendar: calendar).rawValue)"
        func ordered(_ entries: [QueueEntry]) -> [QueueEntry] {
            let sorted = entries.sorted {
                let a = stableRank(seed + "|" + $0.id), b = stableRank(seed + "|" + $1.id)
                return a == b ? $0.id < $1.id : a < b
            }
            guard !sorted.isEmpty else { return [] }
            let offset = max(0, rotation) % sorted.count
            return Array(sorted.dropFirst(offset)) + Array(sorted.prefix(offset))
        }
        func unique(_ entries: [QueueEntry]) -> [QueueEntry] {
            var ids: Set<String> = [], recordings: Set<String> = []
            return entries.filter { entry in
                guard !entry.isVideo, entry.source.hasPrefix("yt:"),
                      isYouTubeID(entry.videoId ?? "") else { return false }
                let key = recordingKey(entry)
                guard !ids.contains(entry.id), !recordings.contains(key) else { return false }
                ids.insert(entry.id); recordings.insert(key)
                return true
            }
        }
        var fresh = ordered(unique(feed.filter {
            !known.contains($0.id) && !knownRecordings.contains(recordingKey($0))
        }))
        var familiar = ordered(unique(history))
        // Bekannte Titel aus der allerletzten Hörphase nicht immer zuerst anbieten.
        if familiar.count >= 10 {
            let latest = Set(history.prefix(5).map(\.id))
            familiar = familiar.filter { !latest.contains($0.id) } + familiar.filter { latest.contains($0.id) }
        }
        let freshShare = mood == .curious ? 10 : mood == .balanced ? 7 : 3
        // Basiswerte einmal pro Kandidat berechnen statt bei jedem Vergleich.
        let scores = Dictionary((fresh + familiar).map { ($0.id, taste.score($0, now: date, calendar: calendar)) },
                                uniquingKeysWith: { first, _ in first })
        var artistCounts: [String: Int] = [:]
        var result: [QueueEntry] = []
        var freshCount = 0
        func take(_ pool: inout [QueueEntry]) -> QueueEntry? {
            guard !pool.isEmpty else { return nil }
            // Bei gleicher Eignung gilt die stabile Reihenfolge. Falls möglich,
            // bekommt ein bisher seltener vertretener Künstler den Vortritt.
            let index = pool.indices.min {
                let a = scores[pool[$0].id, default: 0] - 3 * Double(artistCounts[artistKey(pool[$0]), default: 0])
                let b = scores[pool[$1].id, default: 0] - 3 * Double(artistCounts[artistKey(pool[$1]), default: 0])
                return a == b ? $0 < $1 : a > b
            }!
            return pool.remove(at: index)
        }
        while result.count < min(limit, 100) {
            let preferFresh = freshCount * 10 < (result.count + 1) * freshShare
            let useFresh = !fresh.isEmpty && (preferFresh || familiar.isEmpty)
            let entry: QueueEntry?
            if useFresh {
                entry = take(&fresh); freshCount += 1
            } else if mood != .curious {
                entry = take(&familiar)
            } else {
                entry = nil
            }
            guard let entry else { break }
            artistCounts[artistKey(entry), default: 0] += 1
            result.append(entry)
        }
        return result
    }

    static func artistKey(_ entry: QueueEntry) -> String {
        entry.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    static func isYouTubeID(_ id: String) -> Bool {
        id.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil
    }

    private static func stableRank(_ value: String) -> UInt64 {
        value.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
    }

    static func recordingKey(_ entry: QueueEntry) -> String {
        (entry.title + "|" + entry.artist).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}
