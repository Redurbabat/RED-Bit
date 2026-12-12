import SwiftUI

// Texte, Symbole und Ansichten der Hörstatistik. Die Rechenregeln stehen in
// ListeningRules.swift, damit die CI sie ohne SwiftUI prüfen kann.

extension YearOverYear {
    static func load(now: Date = Date()) -> YearOverYear {
        compute(months: ListeningStore.shared.allMonths(), year: Calendar.current.component(.year, from: now))
    }
}

extension DiscoveryRate {
    static func load(now: Date = Date()) -> DiscoveryRate {
        compute(months: ListeningStore.shared.allMonths(), now: now)
    }
}

extension WeekRecap {
    static func load(_ insights: ListeningInsights, now: Date = Date()) -> WeekRecap {
        compute(days: insights.days, events: insights.events, now: now)
    }
}

/// Titel, Beschreibung und Symbol der Hör-Persönlichkeit.
extension ListeningPersona {
    var title: LocalizedStringKey {
        switch self {
        case .nightOwl: "Night Owl"
        case .earlyBird: "Early Bird"
        case .explorer: "Explorer"
        case .loyal: "Loyal Soul"
        case .ritual: "Daily Ritual"
        case .allRounder: "All-Rounder"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .nightOwl: "Your music comes alive after 10 pm."
        case .earlyBird: "You start the day with music, often before 9 am."
        case .explorer: "You keep finding new artists."
        case .loyal: "You know what you love and play it again and again."
        case .ritual: "Music is part of every day for you."
        case .allRounder: "A bit of everything, at any time of day."
        }
    }

    var symbol: String {
        switch self {
        case .nightOwl: "moon.stars.fill"
        case .earlyBird: "sunrise.fill"
        case .explorer: "safari.fill"
        case .loyal: "heart.fill"
        case .ritual: "flame.fill"
        case .allRounder: "circle.hexagongrid.fill"
        }
    }

    static func from(_ insights: ListeningInsights) -> ListeningPersona {
        pick(
            hours: insights.hours,
            totalPlays: insights.totalPlays,
            topFivePlays: insights.songs.prefix(5).reduce(0) { $0 + $1.plays },
            distinctArtists: insights.artists.count,
            longestStreak: insights.longestStreak
        )
    }
}

/// Karte oben in der Hörstatistik: Persönlichkeit mit Symbol, das beim
/// Erscheinen sanft aufspringt (unter Reduce Motion ruhig).
struct PersonaCard: View {
    let persona: ListeningPersona
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: persona.symbol)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 64, height: 64)
                .background(RedPalette.accent.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .scaleEffect(shown || reduceMotion ? 1 : 0.6)
                .rotationEffect(.degrees(shown || reduceMotion ? 0 : -12))
            VStack(alignment: .leading, spacing: 4) {
                Text("Your listening type")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(RedPalette.accent)
                Text(persona.title)
                    .font(.title2.weight(.heavy))
                    .foregroundStyle(.white)
                Text(persona.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.6).delay(0.15)) {
                shown = true
            }
        }
    }
}

/// Ergänzt den Minutenvergleich um Top-Songs, Aufsteiger und neue Künstler.
struct YearOverYearDetails: View {
    let data: YearOverYear

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let top = data.topThisYear {
                line(label: "Top song this year", track: top)
            }
            if let top = data.topLastYear {
                line(label: "Top song last year", track: top)
            }
            if let riser = data.riser {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Biggest climber")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(RedPalette.accent)
                    Text(verbatim: "\(riser.track.title) – \(riser.track.artist)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text("\(riser.gained) more plays than last year")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if !data.newArtists.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("New to you this year")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(RedPalette.accent)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 12) {
                            ForEach(data.newArtists, id: \.name) { artist in
                                VStack(spacing: 4) {
                                    ArtworkView(url: artist.art, data: nil, side: 64,
                                                fallbackInitials: String(artist.name.prefix(1)))
                                        .clipShape(Circle())
                                    Text(verbatim: artist.name)
                                        .font(.caption)
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                }
                                .frame(width: 72)
                            }
                        }
                    }
                }
            }
        }
    }

    private func line(label: LocalizedStringKey, track: ListeningStore.Track) -> some View {
        HStack(spacing: 10) {
            ArtworkView(url: track.art, data: nil, side: 44)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(RedPalette.accent)
                Text(verbatim: track.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(verbatim: track.artist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

/// Meilensteine als Abzeichen: Minuten, Wiedergaben eines Songs, Künstler und
/// Serien. Erreichte leuchten rot, offene zeigen, wie weit es noch ist.
struct ListeningMilestone: Identifiable {
    let id: String
    let title: LocalizedStringKey
    let symbol: String
    let progress: Double

    var reached: Bool { progress >= 1 }

    static func all(from insights: ListeningInsights) -> [ListeningMilestone] {
        let minutes = insights.totalMinutes
        let topPlays = Double(insights.songs.map(\.plays).max() ?? 0)
        let artists = Double(insights.artists.count)
        let streak = Double(insights.longestStreak)
        return [
            .init(id: "m100", title: "100 minutes", symbol: "clock.fill", progress: minutes / 100),
            .init(id: "m1000", title: "1,000 minutes", symbol: "clock.badge.checkmark.fill", progress: minutes / 1_000),
            .init(id: "m10000", title: "10,000 minutes", symbol: "crown.fill", progress: minutes / 10_000),
            .init(id: "p50", title: "One song 50 times", symbol: "repeat", progress: topPlays / 50),
            .init(id: "p100", title: "One song 100 times", symbol: "repeat.circle.fill", progress: topPlays / 100),
            .init(id: "a50", title: "50 artists", symbol: "person.3.fill", progress: artists / 50),
            .init(id: "s7", title: "7 days in a row", symbol: "flame", progress: streak / 7),
            .init(id: "s30", title: "30 days in a row", symbol: "flame.fill", progress: streak / 30),
        ]
    }
}

struct MilestoneGrid: View {
    let milestones: [ListeningMilestone]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 12)], spacing: 12) {
            ForEach(milestones) { milestone in
                VStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .stroke(.white.opacity(0.12), lineWidth: 5)
                        Circle()
                            .trim(from: 0, to: min(1, milestone.progress))
                            .stroke(RedPalette.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Image(systemName: milestone.symbol)
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(milestone.reached ? RedPalette.accent : .white.opacity(0.45))
                    }
                    .frame(width: 60, height: 60)
                    Text(milestone.title)
                        .font(.caption.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(milestone.reached ? AnyShapeStyle(Color.white) : AnyShapeStyle(.secondary))
                        .lineLimit(2)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(milestone.title))
                .accessibilityValue(milestone.reached
                    ? Text("Reached")
                    : Text("\(Int(min(1, milestone.progress) * 100)) percent"))
            }
        }
    }
}

struct WeekRecapView: View {
    let recap: WeekRecap
    var discovery: DiscoveryRate? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(Int(recap.total.rounded())) min")
                    .font(.title2.weight(.heavy))
                    .foregroundStyle(.white)
                if recap.previous >= 1 {
                    let change = Int(((recap.total - recap.previous) / recap.previous * 100).rounded())
                    if change >= 0 {
                        Text("+\(change) % vs. last week")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(RedPalette.accent)
                    } else {
                        Text("\(change) % vs. last week")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            InsightBars(values: recap.days.map(\.minutes), labels: recap.days.map(\.label), unit: "min", height: 90)
            if let title = recap.topTitle {
                HStack(spacing: 8) {
                    Image(systemName: "trophy.fill").foregroundStyle(RedPalette.accent)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        Text("\(recap.topArtist ?? "") · \(recap.topCount) plays this week")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if let discovery, discovery.weekSongs > 0 {
                HStack(spacing: 8) {
                    Image(systemName: "sparkle.magnifyingglass").foregroundStyle(RedPalette.accent)
                        .accessibilityHidden(true)
                    Text("\(Int((discovery.share * 100).rounded())) % new: \(discovery.newSongs) of \(discovery.weekSongs) songs heard for the first time")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Tagesziel als Ring wie bei der Aktivität: Minuten heute gegen ein selbst
/// gewähltes Ziel (Standard 30 Minuten, in 5er-Schritten von 5 bis 240).
struct DailyGoalRing: View {
    let minutesToday: Double
    @AppStorage("redbit.stats.daily_goal") private var goal = 30
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var grown = false

    private var progress: Double { minutesToday / Double(max(goal, 1)) }

    var body: some View {
        // Bei sehr großer Schrift steht der Text unter dem Ring statt daneben.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            : AnyLayout(HStackLayout(spacing: 18))
        layout {
            ZStack {
                Circle().stroke(RedPalette.accent.opacity(0.18), lineWidth: 12)
                Circle()
                    .trim(from: 0, to: grown || reduceMotion ? min(1, progress) : 0)
                    .stroke(RedPalette.accent, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                // Über 100 % läuft eine zweite, hellere Runde.
                if progress > 1 {
                    Circle()
                        .trim(from: 0, to: grown || reduceMotion ? min(1, progress - 1) : 0)
                        .stroke(Color(red: 1, green: 0.45, blue: 0.5),
                                style: StrokeStyle(lineWidth: 12, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Image(systemName: progress >= 1 ? "checkmark" : "headphones")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 76, height: 76)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Daily Goal")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(RedPalette.accent)
                Text("\(Int(minutesToday.rounded())) of \(goal) min")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Stepper(value: $goal, in: 5...240, step: 5) {
                    Text("Change goal")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityValue(Text("\(goal) min"))
            }
        }
        .padding(16)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(response: 1.0, dampingFraction: 0.8).delay(0.2)) {
                grown = true
            }
        }
    }
}

/// Monatsziel in Stunden als Balken: Hörzeit im laufenden Monat gegen ein
/// selbst gewähltes Ziel (Standard 20 Stunden, 5 bis 300 in 5er-Schritten).
struct MonthGoalBar: View {
    let days: [Date: Double]
    @AppStorage("redbit.stats.month_goal_hours") private var goal = 20
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grown = false

    private var minutesThisMonth: Double {
        let calendar = Calendar.current
        let now = Date()
        return days.reduce(0) { sum, entry in
            calendar.isDate(entry.key, equalTo: now, toGranularity: .month) ? sum + entry.value : sum
        }
    }

    var body: some View {
        let hours = minutesThisMonth / 60
        let progress = min(1, hours / Double(max(goal, 1)))
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Monthly Goal")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(RedPalette.accent)
                Spacer(minLength: 8)
                Text("\(Int(hours.rounded())) of \(goal) h")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(RedPalette.accent.opacity(0.18))
                    Capsule().fill(RedPalette.accent)
                        .frame(width: proxy.size.width * (grown || reduceMotion ? progress : 0))
                }
            }
            .frame(height: 10)
            .accessibilityHidden(true)
            Stepper(value: $goal, in: 5...300, step: 5) {
                Text("Change goal")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityValue(Text("\(goal) h"))
        }
        .accessibilityElement(children: .contain)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.spring(response: 0.8, dampingFraction: 0.8).delay(0.1)) { grown = true }
        }
    }
}

/// Zwei Monate nebeneinander: Minuten, Wiedergaben, Top-Song und neue
/// Künstler. Standard ist der laufende gegen den vorherigen Monat.
struct MonthComparisonView: View {
    let months: [ListeningInsights.MonthRow]
    @State private var leftKey: String?
    @State private var rightKey: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var ordered: [ListeningInsights.MonthRow] { months.sorted { $0.key > $1.key } }
    private var left: ListeningInsights.MonthRow? {
        ordered.first { $0.key == leftKey } ?? ordered.dropFirst().first
    }
    private var right: ListeningInsights.MonthRow? {
        ordered.first { $0.key == rightKey } ?? ordered.first
    }

    var body: some View {
        // Bei sehr großer Schrift untereinander, sonst nebeneinander.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            column(left, selection: $leftKey)
            column(right, selection: $rightKey)
        }
    }

    private func column(_ month: ListeningInsights.MonthRow?, selection: Binding<String?>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Menu {
                ForEach(ordered) { row in
                    Button {
                        selection.wrappedValue = row.key
                    } label: {
                        Text(row.date.formatted(.dateTime.month(.wide).year()))
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(month?.date.formatted(.dateTime.month(.abbreviated).year()) ?? "–")
                        .font(.subheadline.weight(.bold))
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                }
                .foregroundStyle(RedPalette.accent)
            }
            if let month {
                Text("\(Int(month.minutes.rounded())) min")
                    .font(.title3.weight(.heavy))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                Text("\(month.plays) plays")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let top = month.top {
                    Text(verbatim: top.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                }
                if !month.newArtists.isEmpty {
                    Text("\(month.newArtists.count) new artists")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .animation(.snappy, value: month?.key)
    }
}

/// Genre-Verlauf: Anteil der vier stärksten Genres je Monat (letzte 12), als
/// gestapelte Säulen. Nur sichtbar, wenn Replay Genres kennt (Last.fm-Schlüssel
/// in den Einstellungen und Genres eingeschaltet).
struct GenreTrend {
    struct Month: Identifiable {
        let key: String
        let date: Date
        let shares: [Double]
        var id: String { key }
    }

    var genres: [String] = []
    var months: [Month] = []

    var isEmpty: Bool { genres.isEmpty || months.count < 2 }

    @MainActor
    static func load() -> GenreTrend {
        let store = ListeningStore.shared
        guard ArtistFacts.genresEnabled, !store.knownGenres.isEmpty else { return GenreTrend() }
        let buckets = store.allMonths().sorted { $0.month < $1.month }.suffix(12)
        var perMonth: [(String, [String: Double])] = []
        var overall: [String: Double] = [:]
        for bucket in buckets {
            var ms: [String: Double] = [:]
            for artist in bucket.artists {
                for genre in store.knownGenres[artist.name] ?? [] {
                    ms[genre, default: 0] += artist.ms
                    overall[genre, default: 0] += artist.ms
                }
            }
            perMonth.append((bucket.month, ms))
        }
        let top = overall.sorted { $0.value > $1.value }.prefix(4).map(\.key)
        guard !top.isEmpty else { return GenreTrend() }
        var result = GenreTrend(genres: top)
        for (key, ms) in perMonth {
            guard let date = ListeningInsights.monthDate(key) else { continue }
            let total = top.reduce(0) { $0 + (ms[$1] ?? 0) }
            let shares = top.map { total > 0 ? (ms[$0] ?? 0) / total : 0 }
            result.months.append(Month(key: key, date: date, shares: shares))
        }
        return result
    }
}

struct GenreTrendView: View {
    let trend: GenreTrend

    private static let colors: [Color] = [
        RedPalette.accent,
        Color(red: 1, green: 0.55, blue: 0.4),
        Color(red: 0.55, green: 0.45, blue: 1),
        Color(red: 0.35, green: 0.8, blue: 0.75),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(trend.months) { month in
                    VStack(spacing: 4) {
                        VStack(spacing: 0) {
                            ForEach(Array(Array(month.shares.enumerated()).reversed()), id: \.offset) { index, share in
                                Self.colors[index % Self.colors.count]
                                    .frame(height: max(0, 110 * share))
                            }
                        }
                        .frame(height: 110, alignment: .bottom)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        Text(month.date.formatted(.dateTime.month(.narrow)))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            HStack(spacing: 12) {
                ForEach(Array(trend.genres.enumerated()), id: \.offset) { index, genre in
                    HStack(spacing: 4) {
                        Circle().fill(Self.colors[index % Self.colors.count]).frame(width: 8, height: 8)
                        Text(verbatim: genre.capitalized)
                            .font(.caption)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Genre trend"))
        .accessibilityValue(Text(verbatim: trend.genres.joined(separator: ", ")))
    }
}

/// Songs, die du oft nach wenigen Sekunden überspringst. Ein Hinweis, welche
/// Titel du vielleicht aus Playlists oder Mixen nehmen möchtest.
struct SkippedSongsList: View {
    let songs: [SkippedSong]

    var body: some View {
        VStack(spacing: 10) {
            ForEach(songs) { song in
                HStack(spacing: 12) {
                    Image(systemName: "forward.end.fill")
                        .font(.subheadline)
                        .foregroundStyle(RedPalette.accent)
                        .frame(width: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(song.artist)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Text("\(song.skips) of \(song.plays) skipped")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            Text("Skipped means stopped within the first 30 seconds.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Profilkarte zum Teilen: Hörtyp, Minuten, Top-Künstler und Top-Song als ein
/// Bild im Hochformat (4:5, 1080 × 1350 Pixel). Nur aus den eigenen Daten,
/// ohne Cover aus dem Netz, damit das Rendern sofort und offline geht.
struct ListeningProfileCard: View {
    let persona: ListeningPersona
    let minutes: Int
    let topArtist: String?
    let topSong: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 12) {
                Image(systemName: "waveform")
                    .font(.system(size: 18, weight: .bold))
                Text(verbatim: "RED Bit")
                    .font(.system(size: 18, weight: .heavy))
            }
            .foregroundStyle(.white.opacity(0.85))
            Spacer(minLength: 0)
            Image(systemName: persona.symbol)
                .font(.system(size: 54, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 96, height: 96)
                .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                Text("Your listening type")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                Text(persona.title)
                    .font(.system(size: 40, weight: .heavy))
                    .foregroundStyle(.white)
                Text(persona.detail)
                    .font(.system(size: 17))
                    .foregroundStyle(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 14) {
                profileLine(Text("Minutes listened"), Text(minutes.formatted()))
                if let topArtist { profileLine(Text("Top artist"), Text(verbatim: topArtist)) }
                if let topSong { profileLine(Text("Top song"), Text(verbatim: topSong)) }
            }
            .padding(18)
            .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .padding(30)
        .frame(width: 360, height: 450, alignment: .topLeading)
        .background(
            LinearGradient(colors: [RedPalette.accent, Color(red: 0.32, green: 0.02, blue: 0.08)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        )
    }

    private func profileLine(_ label: Text, _ value: Text) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            label
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
            value
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
    }

    /// Rendert die Karte als Bild in dreifacher Auflösung (1080 × 1350 Pixel).
    @MainActor
    static func render(_ card: ListeningProfileCard) -> Image? {
        let renderer = ImageRenderer(content: card.environment(\.colorScheme, .dark))
        renderer.scale = 3
        guard let image = renderer.cgImage else { return nil }
        return Image(decorative: image, scale: 3)
    }
}
