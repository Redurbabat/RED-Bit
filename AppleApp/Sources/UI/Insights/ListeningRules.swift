import Foundation

// Reine Rechenregeln der Hörstatistik, ohne SwiftUI. Die Ansichten dazu stehen in
// ListeningPersona.swift; die CI prüft diese Datei mit scripts/listening-rules-verify.

/// Hör-Persönlichkeit aus den eigenen Daten, ähnlich einer Jahresbilanz:
/// Nachteule, Frühaufsteher, Entdecker, treue Seele, tägliches Ritual oder
/// Allrounder. Jede Regel liefert eine Stärke; ab 1 gewinnt die stärkste,
/// ab 0,5 zählt sie noch, darunter bleibt es beim Allrounder.
enum ListeningPersona: String, CaseIterable {
    case nightOwl, earlyBird, explorer, loyal, ritual, allRounder

    /// Die eigentliche Regel, ohne SwiftUI, damit die CI sie prüfen kann.
    static func pick(hours: [Double], totalPlays: Int, topFivePlays: Int,
                     distinctArtists: Int, longestStreak: Int) -> ListeningPersona {
        let hourTotal = hours.reduce(0, +)
        guard hours.count == 24, hourTotal > 0, totalPlays >= 10 else { return .allRounder }
        func share(_ picked: [Int]) -> Double { picked.reduce(0) { $0 + hours[$1] } / hourTotal }

        let scores: [(ListeningPersona, Double)] = [
            (.nightOwl, share([22, 23, 0, 1, 2, 3]) / 0.35),
            (.earlyBird, share([5, 6, 7, 8]) / 0.30),
            (.explorer, Double(distinctArtists) / Double(totalPlays) / 0.35),
            (.loyal, Double(topFivePlays) / Double(totalPlays) / 0.35),
            (.ritual, Double(longestStreak) / 21),
        ]
        guard let best = scores.max(by: { $0.1 < $1.1 }), best.1 >= 1 else {
            // Schwächere Treffer ab halber Stärke zählen noch, sonst Allrounder.
            if let soft = scores.max(by: { $0.1 < $1.1 }), soft.1 >= 0.5 { return soft.0 }
            return .allRounder
        }
        return best.0
    }
}

/// Dieses Jahr gegen das Vorjahr: Top-Song beider Jahre, Aufsteiger und neu
/// entdeckte Künstler (dieses Jahr gehört, vorher nie).
struct YearOverYear {
    var thisYear: Int
    var topThisYear: ListeningStore.Track?
    var topLastYear: ListeningStore.Track?
    var riser: (track: ListeningStore.Track, gained: Int)?
    var newArtists: [ListeningStore.NameEntry] = []

    var isEmpty: Bool { topThisYear == nil && topLastYear == nil }

    static func compute(months: [ListeningStore.StoredBucket], year: Int) -> YearOverYear {
        var result = YearOverYear(thisYear: year)
        var current: [String: ListeningStore.Track] = [:]
        var previous: [String: ListeningStore.Track] = [:]
        var artistsNow: [String: ListeningStore.NameEntry] = [:]
        var artistsBefore = Set<String>()

        for bucket in months {
            guard let bucketYear = Int(bucket.month.prefix(4)) else { continue }
            if bucketYear == year {
                for track in bucket.tracks { current[track.id] = Self.merge(current[track.id], track) }
                for artist in bucket.artists {
                    let key = artist.name.lowercased()
                    if var known = artistsNow[key] {
                        known.ms += artist.ms
                        known.plays += artist.plays
                        if known.art == nil { known.art = artist.art }
                        artistsNow[key] = known
                    } else {
                        artistsNow[key] = artist
                    }
                }
            } else if bucketYear < year {
                if bucketYear == year - 1 {
                    for track in bucket.tracks { previous[track.id] = Self.merge(previous[track.id], track) }
                }
                for artist in bucket.artists { artistsBefore.insert(artist.name.lowercased()) }
            }
        }

        result.topThisYear = current.values.max { $0.plays < $1.plays }
        result.topLastYear = previous.values.max { $0.plays < $1.plays }
        if let rise = current.values
            .map({ ($0, $0.plays - (previous[$0.id]?.plays ?? 0)) })
            .filter({ $0.1 >= 3 && previous[$0.0.id] != nil })
            .max(by: { $0.1 < $1.1 }) {
            result.riser = (rise.0, rise.1)
        }
        // Neue Künstler nur, wenn es überhaupt ältere Daten gibt.
        if !artistsBefore.isEmpty {
            result.newArtists = Array(
                artistsNow.filter { !artistsBefore.contains($0.key) }
                    .values.sorted { $0.ms > $1.ms }
                    .prefix(6)
            )
        }
        return result
    }

    private static func merge(_ known: ListeningStore.Track?, _ track: ListeningStore.Track) -> ListeningStore.Track {
        guard var known else { return track }
        known.plays += track.plays
        known.ms += track.ms
        if known.art == nil { known.art = track.art }
        return known
    }
}

/// Die letzten sieben Tage: Minuten pro Tag, Summe, Vergleich zur Woche davor
/// und der meistgespielte Song der Woche aus dem Abspielprotokoll.
struct WeekRecap {
    var days: [(label: String, minutes: Double)] = []
    var total: Double = 0
    var previous: Double = 0
    var topTitle: String?
    var topArtist: String?
    var topCount = 0

    static func compute(days: [Date: Double], events: [PlayEvent], now: Date,
                        calendar: Calendar = .current) -> WeekRecap {
        var result = WeekRecap()
        let today = calendar.startOfDay(for: now)
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        for offset in (0..<7).reversed() {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            let minutes = days[day] ?? 0
            result.days.append((symbols[calendar.component(.weekday, from: day) - 1], minutes))
            result.total += minutes
        }
        for offset in 7..<14 {
            if let day = calendar.date(byAdding: .day, value: -offset, to: today) {
                result.previous += days[day] ?? 0
            }
        }
        if let start = calendar.date(byAdding: .day, value: -6, to: today) {
            var counts: [String: (Int, PlayEvent)] = [:]
            for event in events where event.startDate >= start {
                counts[event.trackId] = ((counts[event.trackId]?.0 ?? 0) + 1, event)
            }
            if let best = counts.values.max(by: { $0.0 < $1.0 }) {
                result.topTitle = best.1.title
                result.topArtist = best.1.artist
                result.topCount = best.0
            }
        }
        return result
    }
}

/// Ein Song, den du oft überspringst: wie oft gestartet und wie oft nach
/// weniger als 30 Sekunden abgebrochen (`PlayEvent.skipped`).
struct SkippedSong: Identifiable, Equatable {
    var id: String
    var title: String
    var artist: String
    var plays: Int
    var skips: Int

    var share: Double { plays > 0 ? Double(skips) / Double(plays) : 0 }
}

enum SkipStats {
    /// Songs mit mindestens `minimumPlays` Starts, von denen mindestens die
    /// Hälfte übersprungen wurde; zuerst der höchste Anteil, dann die meisten Sprünge.
    static func mostSkipped(_ events: [PlayEvent], minimumPlays: Int = 3, limit: Int = 5) -> [SkippedSong] {
        var rows: [String: SkippedSong] = [:]
        for event in events {
            var row = rows[event.trackId] ?? SkippedSong(id: event.trackId, title: event.title, artist: event.artist, plays: 0, skips: 0)
            row.plays += 1
            if event.skipped { row.skips += 1 }
            rows[event.trackId] = row
        }
        return rows.values
            .filter { $0.plays >= minimumPlays && $0.skips >= 2 && $0.share >= 0.5 }
            .sorted { ($0.share, $0.skips, $1.title) > ($1.share, $1.skips, $0.title) }
            .prefix(limit)
            .map { $0 }
    }
}

/// Entdeckungsquote: wie viele der Songs der letzten sieben Tage du vorher
/// noch nie gehört hattest. Grundlage sind die Monatsdateien mit ihren
/// Tageslisten (`dayTracks`); ältere Monate ohne Tageslisten zählen als
/// Ganzes zur Vorgeschichte.
struct DiscoveryRate: Equatable {
    var weekSongs = 0
    var newSongs = 0

    var share: Double { weekSongs > 0 ? Double(newSongs) / Double(weekSongs) : 0 }

    static func compute(months: [ListeningStore.StoredBucket], now: Date,
                        calendar: Calendar = .current) -> DiscoveryRate {
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -6, to: today) else { return DiscoveryRate() }
        let startKey = key(start, calendar: calendar)
        let todayKey = key(today, calendar: calendar)
        let startMonth = String(startKey.prefix(7))
        var before = Set<String>()
        var week = Set<String>()
        for bucket in months {
            if bucket.month < startMonth {
                bucket.tracks.forEach { before.insert($0.id) }
                continue
            }
            for (day, tracks) in bucket.dayTracks ?? [:] {
                if day < startKey {
                    tracks.forEach { before.insert($0.id) }
                } else if day <= todayKey {
                    tracks.forEach { week.insert($0.id) }
                }
            }
        }
        return DiscoveryRate(weekSongs: week.count, newSongs: week.subtracting(before).count)
    }

    private static func key(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

/// „Deine Nachtlieder“: Songs, die du in den letzten `days` Tagen am häufigsten
/// zwischen 22 und 4 Uhr gestartet hast, mindestens `minimumPlays`-mal.
/// Ergebnis sind Track-IDs, die meisten Nachtstarts zuerst, bei Gleichstand
/// der zuletzt gehörte.
enum NightSongs {
    static func rank(_ events: [PlayEvent], now: Date, days: Int = 90, minimumPlays: Int = 2,
                     limit: Int = 20, calendar: Calendar = .current) -> [String] {
        let earliest = now.addingTimeInterval(-Double(days) * 86_400)
        var counts: [String: (plays: Int, last: Double)] = [:]
        for event in events {
            let date = event.startDate
            guard date >= earliest, date <= now else { continue }
            let hour = calendar.component(.hour, from: date)
            guard hour >= 22 || hour < 4 else { continue }
            let known = counts[event.trackId] ?? (0, 0)
            counts[event.trackId] = (known.plays + 1, max(known.last, event.start))
        }
        return counts
            .filter { $0.value.plays >= minimumPlays }
            .sorted { $0.value.plays != $1.value.plays ? $0.value.plays > $1.value.plays : $0.value.last > $1.value.last }
            .prefix(limit)
            .map(\.key)
    }
}
