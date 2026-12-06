import Foundation

/// Ausgewertete Hördaten für die Hörstatistik: Tage, Wochentage, Tageszeit,
/// Monate, Serien, Jahresvergleich, Songs und das Abspielprotokoll.
///
/// Quellen: die Replay-Monatsdateien (`ListeningStore`, Minuten und Plays je
/// Monat und Tag, auch rückwirkend) und das Abspielprotokoll (`PlayHistoryLog`,
/// jeder Vorgang mit Uhrzeit, erst ab seiner Einführung).
struct ListeningInsights {
    struct MonthRow: Identifiable {
        let key: String
        let date: Date
        let minutes: Double
        let plays: Int
        let top: ListeningStore.Track?
        let newArtists: [String]
        var id: String { key }
    }

    /// Minuten je Kalendertag (Tagesbeginn als Schlüssel).
    var days: [Date: Double] = [:]
    /// Minuten je Wochentag, Montag zuerst.
    var weekday: [Double] = Array(repeating: 0, count: 7)
    /// Minuten je Stunde 0–23.
    var hours: [Double] = Array(repeating: 0, count: 24)
    var months: [MonthRow] = []
    /// Alle Songs über alle Monate, meistgespielt zuerst.
    var songs: [ListeningStore.Track] = []
    /// Alle Künstler über alle Monate, meistgehört zuerst.
    var artists: [ListeningStore.NameEntry] = []
    var totalMinutes: Double = 0
    var totalPlays: Int = 0
    var thisYearMinutes: Double = 0
    var lastYearMinutes: Double = 0
    var currentStreak: Int = 0
    var longestStreak: Int = 0
    /// Jeder Abspielvorgang mit Uhrzeit, älteste zuerst.
    var events: [PlayEvent] = []

    var isEmpty: Bool { totalMinutes < 1 && events.isEmpty }

    /// Die Jahre, aus denen Hördaten vorliegen, neueste zuerst.
    var years: [Int] {
        let calendar = Calendar.current
        let set = Set(days.keys.map { calendar.component(.year, from: $0) })
        return set.sorted(by: >)
    }

    /// Seit wann einzelne Vorgänge mit Uhrzeit aufgezeichnet werden.
    var loggedSince: Date? { events.first?.startDate }

    func events(on day: Date) -> [PlayEvent] {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        let lower = start.timeIntervalSince1970 * 1000
        let upper = end.timeIntervalSince1970 * 1000
        return events.filter { $0.start >= lower && $0.start < upper }
    }

    static func load(now: Date = Date()) -> ListeningInsights {
        var result = ListeningInsights()
        let calendar = Calendar.current
        let thisYear = calendar.component(.year, from: now)
        var songs: [String: ListeningStore.Track] = [:]
        var artistTotals: [String: ListeningStore.NameEntry] = [:]
        var seenArtists = Set<String>()

        let buckets = ListeningStore.shared.allMonths().sorted { $0.month < $1.month }
        for bucket in buckets {
            guard let monthDate = monthDate(bucket.month) else { continue }
            let year = calendar.component(.year, from: monthDate)
            var monthMs: Double = 0
            for (day, ms) in bucket.days {
                var parts = calendar.dateComponents([.year, .month], from: monthDate)
                parts.day = day
                guard let date = calendar.date(from: parts) else { continue }
                let minutes = ms / 60_000
                result.days[calendar.startOfDay(for: date), default: 0] += minutes
                let weekdayIndex = (calendar.component(.weekday, from: date) + 5) % 7
                result.weekday[weekdayIndex] += minutes
                monthMs += ms
            }
            for hour in 0..<min(24, bucket.hours.count) {
                result.hours[hour] += bucket.hours[hour] / 60_000
            }
            let monthPlays = bucket.tracks.reduce(0) { $0 + $1.plays }
            let top = bucket.tracks.max { lhs, rhs in
                lhs.plays == rhs.plays ? lhs.ms < rhs.ms : lhs.plays < rhs.plays
            }
            for artist in bucket.artists {
                let key = artist.name.lowercased()
                if var known = artistTotals[key] {
                    known.ms += artist.ms
                    known.plays += artist.plays
                    if known.art == nil { known.art = artist.art }
                    if known.id == nil { known.id = artist.id }
                    artistTotals[key] = known
                } else {
                    artistTotals[key] = artist
                }
            }
            var fresh: [String] = []
            for artist in bucket.artists.sorted(by: { $0.ms > $1.ms }) {
                let key = artist.name.lowercased()
                if seenArtists.insert(key).inserted { fresh.append(artist.name) }
            }
            result.months.append(MonthRow(
                key: bucket.month, date: monthDate, minutes: monthMs / 60_000,
                plays: monthPlays, top: top, newArtists: fresh
            ))
            if year == thisYear { result.thisYearMinutes += monthMs / 60_000 }
            if year == thisYear - 1 { result.lastYearMinutes += monthMs / 60_000 }
            result.totalMinutes += monthMs / 60_000
            for track in bucket.tracks {
                if var known = songs[track.id] {
                    known.plays += track.plays
                    known.ms += track.ms
                    known.last = max(known.last ?? 0, track.last ?? 0)
                    if known.art == nil { known.art = track.art }
                    songs[track.id] = known
                } else {
                    songs[track.id] = track
                }
            }
        }

        result.songs = songs.values.sorted { lhs, rhs in
            lhs.plays == rhs.plays ? lhs.ms > rhs.ms : lhs.plays > rhs.plays
        }
        result.totalPlays = result.songs.reduce(0) { $0 + $1.plays }
        result.artists = artistTotals.values.sorted { lhs, rhs in
            lhs.ms == rhs.ms ? lhs.plays > rhs.plays : lhs.ms > rhs.ms
        }
        let runs = Self.streaks(in: result.days, now: now)
        result.currentStreak = runs.current
        result.longestStreak = runs.longest
        result.events = PlayHistoryLog.shared.allEvents()
        return result
    }

    /// Längste Serie und aktuelle Serie von Tagen mit mindestens einer Minute.
    /// Die aktuelle Serie zählt bis gestern zurück, wenn heute noch nichts lief.
    static func streaks(in days: [Date: Double], now: Date) -> (current: Int, longest: Int) {
        let calendar = Calendar.current
        let active = Set(days.filter { $0.value >= 1 }.keys.map { calendar.startOfDay(for: $0) })
        var longest = 0
        var run = 0
        var previous: Date?
        for day in active.sorted() {
            if let previous, calendar.date(byAdding: .day, value: 1, to: previous) == day {
                run += 1
            } else {
                run = 1
            }
            longest = max(longest, run)
            previous = day
        }
        var current = 0
        var cursor = calendar.startOfDay(for: now)
        if !active.contains(cursor), let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor) {
            cursor = yesterday
        }
        while active.contains(cursor) {
            current += 1
            guard let before = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = before
        }
        return (current, longest)
    }

    static func monthDate(_ key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        var components = DateComponents()
        components.year = parts[0]
        components.month = parts[1]
        components.day = 1
        return Calendar.current.date(from: components)
    }
}

/// Auswertung eines einzelnen Songs über alle Monate und das Protokoll.
struct SongInsights {
    let track: ListeningStore.Track
    /// Plays je Monat, älteste zuerst.
    var perMonth: [(key: String, date: Date, plays: Int)] = []
    var events: [PlayEvent] = []
    var firstHeard: Date?
    var lastHeard: Date?
    /// Häufigste Stunde laut Protokoll.
    var favouriteHour: Int?
    var completions: Int = 0
    var skips: Int = 0

    static func load(_ track: ListeningStore.Track) -> SongInsights {
        var result = SongInsights(track: track)
        var firstMonth: Date?
        for bucket in ListeningStore.shared.allMonths().sorted(by: { $0.month < $1.month }) {
            guard let date = ListeningInsights.monthDate(bucket.month),
                  let row = bucket.tracks.first(where: { $0.id == track.id }) else { continue }
            result.perMonth.append((key: bucket.month, date: date, plays: row.plays))
            if firstMonth == nil, row.ms > 0 { firstMonth = date }
        }
        result.events = PlayHistoryLog.shared.events(forTrack: track.id)
        result.firstHeard = result.events.first?.startDate ?? firstMonth
        let lastFromLog = result.events.last.map { Date(timeIntervalSince1970: $0.end / 1000) }
        let lastFromStore = track.last.map { Date(timeIntervalSince1970: $0 / 1000) }
        result.lastHeard = [lastFromLog, lastFromStore].compactMap { $0 }.max()
        var hourCounts = Array(repeating: 0, count: 24)
        for event in result.events {
            hourCounts[Calendar.current.component(.hour, from: event.startDate)] += 1
            if event.completed { result.completions += 1 }
            if event.skipped { result.skips += 1 }
        }
        if let peak = hourCounts.max(), peak > 0 {
            result.favouriteHour = hourCounts.firstIndex(of: peak)
        }
        return result
    }
}

/// Auswertung eines Künstlers über alle Monate und das Protokoll.
struct ArtistInsights {
    let artist: ListeningStore.NameEntry
    /// Seine Songs, meistgespielt zuerst.
    var songs: [ListeningStore.Track] = []
    /// Minuten je Monat, älteste zuerst.
    var perMonth: [(key: String, date: Date, minutes: Double)] = []
    var events: [PlayEvent] = []
    var firstHeard: Date?
    /// In wie vielen Monaten der Künstler unter deinen Top 5 war, und wie viele
    /// Monate davon zuletzt am Stück.
    var topFiveMonths = 0
    var topFiveRun = 0

    static func load(_ artist: ListeningStore.NameEntry, songs allSongs: [ListeningStore.Track]) -> ArtistInsights {
        var result = ArtistInsights(artist: artist)
        let key = artist.name.lowercased()
        result.songs = allSongs.filter { track in
            ListeningStore.primaryArtist(track.artist)?.lowercased() == key
        }
        var run = 0
        for bucket in ListeningStore.shared.allMonths().sorted(by: { $0.month < $1.month }) {
            let topFive = bucket.artists.sorted { $0.ms > $1.ms }.prefix(5)
            if topFive.contains(where: { $0.name.lowercased() == key }) {
                result.topFiveMonths += 1
                run += 1
            } else {
                run = 0
            }
            result.topFiveRun = run
            guard let date = ListeningInsights.monthDate(bucket.month),
                  let row = bucket.artists.first(where: { $0.name.lowercased() == key }) else { continue }
            result.perMonth.append((key: bucket.month, date: date, minutes: row.ms / 60_000))
        }
        result.events = PlayHistoryLog.shared.allEvents().filter { event in
            ListeningStore.primaryArtist(event.artist)?.lowercased() == key
        }
        result.firstHeard = result.events.first?.startDate ?? result.perMonth.first?.date
        return result
    }
}
