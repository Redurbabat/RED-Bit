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

enum HomeMixBuilder {
    /// Die Mischung bleibt beim Lesen stabil. Nur ein bewusstes Aktualisieren
    /// dreht die Auswahl weiter; ein Timeline-Tick startet keinen neuen Mix.
    static func build(history: [QueueEntry], feed: [QueueEntry], mood: HomeMixMood,
                      date: Date, calendar: Calendar = .current, rotation: Int = 0,
                      limit: Int = 24) -> [QueueEntry] {
        guard limit > 0 else { return [] }
        let known = Set(history.map(\.id))
        let knownRecordings = Set(history.map(recordingKey))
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
        var artistCounts: [String: Int] = [:]
        var result: [QueueEntry] = []
        var freshCount = 0
        func take(_ pool: inout [QueueEntry]) -> QueueEntry? {
            guard !pool.isEmpty else { return nil }
            // Bei gleicher Eignung gilt die stabile Reihenfolge. Falls möglich,
            // bekommt ein bisher seltener vertretener Künstler den Vortritt.
            let index = pool.indices.min {
                let a = artistCounts[artistKey(pool[$0]), default: 0]
                let b = artistCounts[artistKey(pool[$1]), default: 0]
                return a == b ? $0 < $1 : a < b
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

    private static func artistKey(_ entry: QueueEntry) -> String {
        entry.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    static func isYouTubeID(_ id: String) -> Bool {
        id.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil
    }

    private static func stableRank(_ value: String) -> UInt64 {
        value.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
    }

    private static func recordingKey(_ entry: QueueEntry) -> String {
        (entry.title + "|" + entry.artist).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}
