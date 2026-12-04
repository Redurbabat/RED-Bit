import Foundation
import WidgetKit

/// Legt die Werte für das Hörstatistik-Widget in der App-Gruppe ab: Minuten
/// heute, aktuelle Serie und Song der Woche. Das Widget liest nur diese Schlüssel
/// und rechnet nichts selbst (es hat keinen Zugriff auf die Hördaten der App).
///
/// Aufgerufen beim Wechsel der App in den Hintergrund. Fehlt die App-Gruppe
/// (unsignierte Testinstallation), passiert nichts.
@MainActor
enum ListeningWidgetPublisher {
    static let kind = "RedBitStatsWidget"
    private static let group = "group.com.babat.bbtbit"

    static func publish(now: Date = Date()) {
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil,
              let defaults = UserDefaults(suiteName: group) else { return }
        let calendar = Calendar.current
        let insights = ListeningInsights.load(now: now)
        let today = calendar.startOfDay(for: now)
        let minutes = Int((insights.days[today] ?? 0).rounded())

        // Song der Woche: meiste Wiedergaben der letzten sieben Tage laut
        // Protokoll, sonst der Top-Song des laufenden Monats.
        var weekTitle: String?
        var weekArtist: String?
        if let weekStart = calendar.date(byAdding: .day, value: -7, to: now) {
            let events = PlayHistoryLog.shared.events(from: weekStart, to: now)
            var counts: [String: (count: Int, event: PlayEvent)] = [:]
            for event in events {
                let previous = counts[event.trackId]?.count ?? 0
                counts[event.trackId] = (previous + 1, event)
            }
            let ranked = counts.values.sorted { $0.count > $1.count }
            if let best = ranked.first {
                weekTitle = best.event.title
                weekArtist = best.event.artist
            }
            // Top 3 der Woche für das große Widget: Titel, Künstler, Anzahl.
            let top = ranked.prefix(3).map { ["title": $0.event.title, "artist": $0.event.artist, "plays": String($0.count)] }
            defaults.set(top, forKey: "stats.weekTop")
        }
        if weekTitle == nil, let top = insights.months.last?.top {
            weekTitle = top.title
            weekArtist = top.artist
        }

        defaults.set(minutes, forKey: "stats.todayMinutes")
        defaults.set(today.timeIntervalSince1970, forKey: "stats.day")
        defaults.set(insights.currentStreak, forKey: "stats.streak")
        defaults.set(weekTitle, forKey: "stats.weekTitle")
        defaults.set(weekArtist, forKey: "stats.weekArtist")
        WidgetCenter.shared.reloadTimelines(ofKind: kind)
    }
}
