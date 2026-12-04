import SwiftUI
import WidgetKit

// Hörstatistik-Widget: Minuten heute, aktuelle Serie, Song der Woche. Die App
// legt die Werte beim Wechsel in den Hintergrund in der App-Gruppe ab
// (ListeningWidgetPublisher); das Widget liest nur und rechnet nichts. Texte auf
// Deutsch, der Standardsprache der App: Die Erweiterung hat keinen eigenen
// String-Katalog.

struct ListeningStatsEntry: TimelineEntry {
    let date: Date
    let todayMinutes: Int
    let streak: Int
    let weekTitle: String?
    let weekArtist: String?
}

struct ListeningStatsProvider: TimelineProvider {
    private let defaults = UserDefaults(suiteName: "group.com.babat.bbtbit")

    func placeholder(in context: Context) -> ListeningStatsEntry {
        ListeningStatsEntry(date: .now, todayMinutes: 42, streak: 5, weekTitle: "Song der Woche", weekArtist: "RED Bit")
    }

    func getSnapshot(in context: Context, completion: @escaping (ListeningStatsEntry) -> Void) {
        completion(entry(at: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ListeningStatsEntry>) -> Void) {
        // Jetzt und ab Mitternacht: dann gilt der gespeicherte Tageswert nicht
        // mehr und das Widget zeigt 0 Minuten, bis die App neue Werte ablegt.
        let now = Date()
        var entries = [entry(at: now)]
        if let midnight = Calendar.current.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0),
                                                     matchingPolicy: .nextTime) {
            entries.append(entry(at: midnight))
        }
        completion(Timeline(entries: entries, policy: .never))
    }

    private func entry(at date: Date) -> ListeningStatsEntry {
        let storedDay = defaults?.double(forKey: "stats.day") ?? 0
        let today = Calendar.current.startOfDay(for: date).timeIntervalSince1970
        let sameDay = abs(storedDay - today) < 1
        return ListeningStatsEntry(
            date: date,
            todayMinutes: sameDay ? (defaults?.integer(forKey: "stats.todayMinutes") ?? 0) : 0,
            streak: defaults?.integer(forKey: "stats.streak") ?? 0,
            weekTitle: defaults?.string(forKey: "stats.weekTitle"),
            weekArtist: defaults?.string(forKey: "stats.weekArtist")
        )
    }
}

struct ListeningStatsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListeningStatsEntry

    private static let red = Color(red: 0.86, green: 0.14, blue: 0.24)

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: "\(entry.todayMinutes)")
                    .font(.system(size: 40, weight: .heavy, design: .rounded))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                Text(verbatim: "Minuten heute")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.75))
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Image(systemName: "flame.fill").foregroundStyle(Self.red)
                    Text(verbatim: entry.streak == 1 ? "1 Tag in Folge" : "\(entry.streak) Tage in Folge")
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                }
            }
            if family != .systemSmall, let title = entry.weekTitle {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "Song der Woche")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Self.red)
                    Text(verbatim: title)
                        .font(.headline)
                        .lineLimit(2)
                    if let artist = entry.weekArtist {
                        Text(verbatim: artist)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(for: .widget) {
            LinearGradient(
                colors: [Color(red: 0.33, green: 0.04, blue: 0.10), .black],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        .widgetURL(URL(string: "bbtbit://open-replay"))
    }
}

struct RedBitStatsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "RedBitStatsWidget", provider: ListeningStatsProvider()) { entry in
            ListeningStatsWidgetView(entry: entry)
        }
        .configurationDisplayName("Hörstatistik")
        .description("Minuten heute, deine Serie und dein Song der Woche.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
