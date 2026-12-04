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
    var weekTop: [(title: String, artist: String, plays: Int)] = []
}

struct ListeningStatsProvider: TimelineProvider {
    private let defaults = UserDefaults(suiteName: "group.com.babat.bbtbit")

    func placeholder(in context: Context) -> ListeningStatsEntry {
        ListeningStatsEntry(date: .now, todayMinutes: 42, streak: 5, weekTitle: "Song der Woche", weekArtist: "RED Bit",
                            weekTop: [("Song der Woche", "RED Bit", 12), ("Zweiter Platz", "RED Bit", 8), ("Dritter Platz", "RED Bit", 5)])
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
            weekArtist: defaults?.string(forKey: "stats.weekArtist"),
            weekTop: (defaults?.array(forKey: "stats.weekTop") as? [[String: String]] ?? []).map {
                (title: $0["title"] ?? "", artist: $0["artist"] ?? "", plays: Int($0["plays"] ?? "") ?? 0)
            }
        )
    }
}

struct ListeningStatsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListeningStatsEntry

    private static let red = Color(red: 0.86, green: 0.14, blue: 0.24)

    var body: some View {
        switch family {
        #if os(iOS)
        case .accessoryCircular:
            Gauge(value: Double(min(entry.todayMinutes, 60)), in: 0...60) {
                Image(systemName: "music.note")
            } currentValueLabel: {
                Text(verbatim: "\(entry.todayMinutes)")
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .containerBackground(for: .widget) { Color.clear }
            .widgetURL(URL(string: "bbtbit://open-replay"))
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(entry.todayMinutes) Min. heute")
                    .font(.headline)
                Text(verbatim: entry.streak == 1 ? "1 Tag in Folge" : "\(entry.streak) Tage in Folge")
                    .font(.caption)
                if let title = entry.weekTitle {
                    Text(verbatim: title).font(.caption).lineLimit(1)
                }
            }
            .containerBackground(for: .widget) { Color.clear }
            .widgetURL(URL(string: "bbtbit://open-replay"))
        #endif
        case .systemLarge:
            large
        default:
            standard
        }
    }

    /// Groß: Kopf mit Minuten und Serie, darunter die Top 3 der Woche.
    private var large: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: "\(entry.todayMinutes)")
                    .font(.system(size: 44, weight: .heavy, design: .rounded))
                Text(verbatim: "Minuten heute")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.75))
                Spacer()
                Image(systemName: "flame.fill").foregroundStyle(Self.red)
                Text(verbatim: "\(entry.streak)").font(.headline)
            }
            Text(verbatim: "Top 3 der Woche")
                .font(.caption.weight(.bold))
                .foregroundStyle(Self.red)
            if entry.weekTop.isEmpty {
                Text(verbatim: "Hör ein paar Songs, dann erscheinen sie hier.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
            }
            ForEach(Array(entry.weekTop.enumerated()), id: \.offset) { index, song in
                HStack(spacing: 12) {
                    Text(verbatim: "\(index + 1)")
                        .font(.system(size: 28, weight: .heavy, design: .rounded))
                        .foregroundStyle(index == 0 ? Self.red : .white.opacity(0.6))
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: song.title).font(.headline).lineLimit(1)
                        Text(verbatim: song.artist).font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    }
                    Spacer()
                    Text(verbatim: "\(song.plays)×").font(.subheadline.monospacedDigit())
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(for: .widget) { Self.backdrop }
        .widgetURL(URL(string: "bbtbit://open-replay"))
    }

    private static var backdrop: some View {
        LinearGradient(
            colors: [Color(red: 0.33, green: 0.04, blue: 0.10), .black],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var standard: some View {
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
        .containerBackground(for: .widget) { Self.backdrop }
        .widgetURL(URL(string: "bbtbit://open-replay"))
    }
}

struct RedBitStatsWidget: Widget {
    /// Sperrbildschirm-Formen gibt es nur auf dem iPhone.
    private static var families: [WidgetFamily] {
        #if os(iOS)
        [.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular]
        #else
        [.systemSmall, .systemMedium, .systemLarge]
        #endif
    }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "RedBitStatsWidget", provider: ListeningStatsProvider()) { entry in
            ListeningStatsWidgetView(entry: entry)
        }
        .configurationDisplayName("Hörstatistik")
        .description("Minuten heute, deine Serie und deine Top-Songs der Woche – auch auf dem Sperrbildschirm.")
        .supportedFamilies(Self.families)
    }
}
