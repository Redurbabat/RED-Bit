import Foundation

// Regressionstest für die Rechenregeln der Hörstatistik (ListeningRules.swift):
// Hörtyp, Jahresvergleich und Wochenrückblick.

var failures = 0
func check(_ condition: Bool, _ message: String) {
    if condition { print("ok   \(message)") } else { print("FEHLER \(message)"); failures += 1 }
}

func hours(_ filled: [Int: Double]) -> [Double] {
    (0..<24).map { filled[$0] ?? 0 }
}
let even = Array(repeating: 1.0, count: 24)

// Hörtyp
check(ListeningPersona.pick(hours: hours([23: 50]), totalPlays: 9, topFivePlays: 9, distinctArtists: 1, longestStreak: 0) == .allRounder,
      "unter 10 Wiedergaben bleibt es beim Allrounder")
check(ListeningPersona.pick(hours: [1, 2, 3], totalPlays: 100, topFivePlays: 10, distinctArtists: 10, longestStreak: 0) == .allRounder,
      "kaputte Stundenliste führt nicht zum Absturz")
check(ListeningPersona.pick(hours: hours([23: 40, 0: 20, 14: 10]), totalPlays: 100, topFivePlays: 10, distinctArtists: 10, longestStreak: 2) == .nightOwl,
      "Hören nach 22 Uhr ergibt Nachteule")
check(ListeningPersona.pick(hours: hours([7: 40, 6: 10, 14: 10]), totalPlays: 100, topFivePlays: 10, distinctArtists: 10, longestStreak: 2) == .earlyBird,
      "Hören am Morgen ergibt Frühaufsteher")
check(ListeningPersona.pick(hours: even, totalPlays: 100, topFivePlays: 10, distinctArtists: 40, longestStreak: 0) == .explorer,
      "viele verschiedene Künstler ergeben Entdecker")
check(ListeningPersona.pick(hours: even, totalPlays: 100, topFivePlays: 50, distinctArtists: 5, longestStreak: 0) == .loyal,
      "die halbe Hörzeit auf fünf Songs ergibt treue Seele")
check(ListeningPersona.pick(hours: even, totalPlays: 100, topFivePlays: 10, distinctArtists: 5, longestStreak: 30) == .ritual,
      "30 Tage in Folge ergeben tägliches Ritual")
check(ListeningPersona.pick(hours: hours([12: 30, 13: 30, 14: 40]), totalPlays: 100, topFivePlays: 10, distinctArtists: 10, longestStreak: 3) == .allRounder,
      "ohne klaren Schwerpunkt bleibt es beim Allrounder")

// Jahresvergleich
func track(_ id: String, _ plays: Int) -> ListeningStore.Track {
    .init(id: id, title: "Titel \(id)", artist: "Künstler", art: nil, ms: Double(plays) * 180_000, plays: plays)
}
func artist(_ name: String, _ ms: Double = 1000) -> ListeningStore.NameEntry {
    .init(name: name, art: nil, ms: ms, plays: 1)
}
let months: [ListeningStore.StoredBucket] = [
    .init(month: "2025-03", tracks: [track("A", 5), track("B", 2)], artists: [artist("Xenia")]),
    .init(month: "2026-01", tracks: [track("A", 4), track("B", 9), track("C", 3)], artists: [artist("xenia"), artist("Yara", 5000)]),
    .init(month: "2026-02", tracks: [track("A", 1)], artists: [artist("Zoe", 9000)]),
]
let yoy = YearOverYear.compute(months: months, year: 2026)
check(yoy.topThisYear?.id == "B" && yoy.topThisYear?.plays == 9, "Top-Song dieses Jahr")
check(yoy.topLastYear?.id == "A" && yoy.topLastYear?.plays == 5, "Top-Song letztes Jahr")
check(yoy.riser?.track.id == "B" && yoy.riser?.gained == 7, "Aufsteiger mit Zuwachs gegenüber dem Vorjahr")
check(yoy.newArtists.map(\.name) == ["Zoe", "Yara"], "neue Künstler nach Hörzeit, Groß- und Kleinschreibung egal")
let empty = YearOverYear.compute(months: [], year: 2026)
check(empty.isEmpty && empty.newArtists.isEmpty && empty.riser == nil, "ohne Daten ist der Vergleich leer")
let firstYear = YearOverYear.compute(months: [months[1]], year: 2026)
check(firstYear.newArtists.isEmpty && firstYear.topLastYear == nil, "im ersten Jahr gibt es keine neuen Künstler")

// Wochenrückblick
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "UTC")!
calendar.locale = Locale(identifier: "de_DE")
let now = ISO8601DateFormatter().date(from: "2026-12-05T12:00:00Z")!
let today = calendar.startOfDay(for: now)
func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: -offset, to: today)! }
func event(_ id: String, daysAgo: Int) -> PlayEvent {
    PlayEvent(trackId: id, title: "Titel \(id)", artist: "Künstler", start: (day(daysAgo).timeIntervalSince1970 + 3600) * 1000)
}
let week = WeekRecap.compute(
    days: [day(0): 10, day(6): 20, day(7): 5, day(13): 7, day(14): 99],
    events: [event("a", daysAgo: 0), event("a", daysAgo: 3), event("b", daysAgo: 1),
             event("c", daysAgo: 8), event("c", daysAgo: 9), event("c", daysAgo: 10)],
    now: now, calendar: calendar
)
check(week.days.count == 7, "sieben Tage")
check(week.total == 30, "Summe der letzten sieben Tage")
check(week.previous == 12, "Summe der Woche davor ohne Tag 14")
check(week.days.last?.minutes == 10 && week.days.first?.minutes == 20, "Reihenfolge von alt nach neu")
check(week.days.last?.label == calendar.veryShortStandaloneWeekdaySymbols[calendar.component(.weekday, from: today) - 1],
      "letzter Balken ist heute")
check(week.topTitle == "Titel a" && week.topCount == 2, "Top-Song der Woche ohne ältere Wiedergaben")

// Oft übersprungen
func play(_ id: String, skipped: Bool) -> PlayEvent {
    PlayEvent(trackId: id, title: "Titel \(id)", artist: "Künstler", start: 0, skipped: skipped)
}
let skipEvents = [play("x", skipped: true), play("x", skipped: true), play("x", skipped: true), play("x", skipped: false),
                  play("y", skipped: true), play("y", skipped: true), play("y", skipped: false), play("y", skipped: false),
                  play("z", skipped: true), play("z", skipped: true),
                  play("w", skipped: false), play("w", skipped: false), play("w", skipped: true)]
let skipped = SkipStats.mostSkipped(skipEvents)
check(skipped.map(\.id) == ["x", "y"], "nur Songs ab drei Starts und halb übersprungen, höchster Anteil zuerst")
check(skipped.first?.skips == 3 && skipped.first?.plays == 4, "Sprünge und Starts gezählt")
check(SkipStats.mostSkipped([]).isEmpty, "ohne Wiedergaben keine Liste")

// Entdeckungsquote (Woche 29.11. bis 05.12.2026)
let discoveryMonths: [ListeningStore.StoredBucket] = [
    .init(month: "2026-10", tracks: [track("alt", 1)]),
    .init(month: "2026-11", tracks: [track("nov", 1), track("neu1", 1)], dayTracks: [
        "2026-11-20": [track("nov", 1)],
        "2026-11-30": [track("neu1", 1), track("alt", 1)],
    ]),
    .init(month: "2026-12", tracks: [], dayTracks: [
        "2026-12-04": [track("nov", 1), track("neu2", 1)],
        "2026-12-05": [track("neu1", 1)],
        "2026-12-06": [track("zukunft", 1)],
    ]),
]
let discovery = DiscoveryRate.compute(months: discoveryMonths, now: now, calendar: calendar)
check(discovery.weekSongs == 4, "Songs der Woche ohne doppelte und ohne Zukunft")
check(discovery.newSongs == 2, "neu sind nur Songs ohne frühere Wiedergabe (neu1, neu2)")
check(abs(discovery.share - 0.5) < 0.0001, "Anteil neuer Songs")
check(DiscoveryRate.compute(months: [], now: now, calendar: calendar).share == 0, "ohne Daten keine Quote")

// Doppelte Songs
struct Song { let id: String; let title: String; let artist: String }
let songs = [
    Song(id: "1", title: "Bohemian Rhapsody", artist: "Queen"),
    Song(id: "2", title: "Bohemian Rhapsody (Remastered 2011)", artist: "Queen"),
    Song(id: "3", title: "bohemian rhapsody [Official Video]", artist: "QUEEN"),
    Song(id: "4", title: "Bohemian Rhapsody (Live)", artist: "Queen"),
    Song(id: "5", title: "Café", artist: "Zoë & Band"),
    Song(id: "6", title: "Cafe", artist: "Zoe"),
    Song(id: "7", title: "Shadow (Shadow Remix)", artist: "A"),
    Song(id: "8", title: "Shadow", artist: "A"),
    Song(id: "9", title: "", artist: ""),
    Song(id: "10", title: "", artist: ""),
]
let dupes = DuplicateSongs.groups(songs, title: \.title, artist: \.artist)
check(dupes.map { $0.map(\.id) } == [["1", "2", "3"], ["5", "6"]],
      "Fassungszusätze, Akzente und Mitkünstler zählen nicht, Live und Remix schon")

// Tippfehler-tolerante Bibliothekssuche
check(FuzzyMatch.matches("beatels", in: ["The Beatles"]), "ein vertauschter Buchstabe")
check(FuzzyMatch.matches("Rhapsdy", in: ["Bohemian Rhapsody", nil]), "ein fehlender Buchstabe")
check(FuzzyMatch.matches("bohem rhap", in: ["Bohemian Rhapsody"]), "Wortanfänge")
check(FuzzyMatch.matches("beyonce", in: ["Beyoncé"]), "Akzente egal")
check(FuzzyMatch.matches("queen", in: ["Song", "Queen"]), "zweites Feld")
check(!FuzzyMatch.matches("abc", in: ["abd"]), "kurze Wörter nur exakt")
check(!FuzzyMatch.matches("metallica", in: ["Madonna"]), "keine Zufallstreffer")
check(FuzzyMatch.matches("  ", in: ["x"]), "leere Suche zeigt alles")
check(FuzzyMatch.distance("kitten", "sitting", limit: 5) == 3, "Abstand kitten → sitting")
check(FuzzyMatch.distance("beatels", "beatles", limit: 2) == 1, "Vertauschung kostet 1")

// Nachtlieder (Kalender in UTC, jetzt = 05.12.2026 12:00)
func at(_ id: String, daysAgo: Int, hour: Int) -> PlayEvent {
    let date = calendar.date(byAdding: .hour, value: hour, to: day(daysAgo))!
    return PlayEvent(trackId: id, title: "Titel \(id)", artist: "Künstler", start: date.timeIntervalSince1970 * 1000)
}
let nightEvents = [
    at("eule", daysAgo: 1, hour: 23), at("eule", daysAgo: 2, hour: 1), at("eule", daysAgo: 3, hour: 3),
    at("spaet", daysAgo: 1, hour: 22), at("spaet", daysAgo: 5, hour: 22),
    at("tag", daysAgo: 1, hour: 14), at("tag", daysAgo: 2, hour: 14), at("tag", daysAgo: 3, hour: 4),
    at("einmal", daysAgo: 1, hour: 2),
    at("alt", daysAgo: 120, hour: 23), at("alt", daysAgo: 121, hour: 23),
]
let night = NightSongs.rank(nightEvents, now: now, calendar: calendar)
check(night == ["eule", "spaet"], "nur 22 bis 4 Uhr, mindestens zweimal, nur die letzten 90 Tage")
check(NightSongs.rank([], now: now, calendar: calendar).isEmpty, "ohne Wiedergaben keine Nachtlieder")

// Refrain-Markierungen
func lyric(_ seconds: Double, _ text: String) -> ChorusMarks.Line { .init(ms: seconds * 1000, text: text) }
let chorusLines = [
    lyric(10, "Erste Strophe beginnt hier"), lyric(15, "noch eine Zeile der Strophe"),
    lyric(30, "Das ist der Refrain, oh oh"), lyric(34, "Und er geht so weiter"),
    lyric(50, "Zweite Strophe ganz anders"), lyric(55, "kurz"),
    lyric(70, "das ist der REFRAIN oh oh!"), lyric(74, "und er geht so weiter"),
    lyric(76, "kurz"), lyric(120, "Das ist der Refrain, oh oh"),
]
let marks = ChorusMarks.fractions(chorusLines, durationMs: 200_000)
check(marks == [0.15, 0.35, 0.6], "Blockanfänge wiederholter Zeilen, kurze Zeilen zählen nicht")
check(ChorusMarks.fractions(chorusLines, durationMs: 0).isEmpty, "ohne Dauer keine Marken")
check(ChorusMarks.fractions([lyric(0, "a"), lyric(0, "a")], durationMs: 1000).isEmpty, "ungetimte Lyrics ohne Marken")

// Datenübernahme BitChord → RED Bit (gespeicherte Warteschlange)
let migrationSuite = "redbit.verify.brand-migration"
if let defaults = UserDefaults(suiteName: migrationSuite) {
    defaults.removePersistentDomain(forName: migrationSuite)
    defaults.set("alt", forKey: "bitchord_last_played")
    defaults.set("neu", forKey: "redbit_last_played_previous")
    defaults.set("alt-vorher", forKey: "bitchord_last_played_previous")
    BrandMigration.migrateDefaults(defaults)
    check(defaults.string(forKey: "redbit_last_played") == "alt", "alter Schlüssel wird übernommen")
    check(defaults.string(forKey: "bitchord_last_played") == "alt", "alter Schlüssel bleibt für einen Rückschritt erhalten")
    check(defaults.string(forKey: "redbit_last_played_previous") == "neu", "vorhandener neuer Wert wird nicht überschrieben")

    defaults.removePersistentDomain(forName: migrationSuite)
    defaults.set(true, forKey: "redbit_brand_migration_v2")
    defaults.set("alt", forKey: "bitchord_last_played")
    BrandMigration.run(defaults: defaults)
    check(defaults.object(forKey: "redbit_last_played") == nil, "abgeschlossene Übernahme läuft nicht erneut")
    defaults.removePersistentDomain(forName: migrationSuite)
} else {
    check(false, "Test-Defaults anlegen")
}

if failures > 0 {
    print("\(failures) Prüfung(en) fehlgeschlagen")
    exit(1)
}
print("Hörstatistik-Regeln: alle Prüfungen bestanden")
