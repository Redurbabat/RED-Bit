import SwiftUI

/// Hör-Persönlichkeit aus den eigenen Daten, ähnlich einer Jahresbilanz:
/// Nachteule, Frühaufsteher, Entdecker, treue Seele, tägliches Ritual oder
/// Allrounder. Jede Regel liefert eine Stärke von 0 bis 1; die stärkste gewinnt,
/// unter 0,5 bleibt es beim Allrounder. Rein rechnerisch, ohne Server.
enum ListeningPersona: String, CaseIterable {
    case nightOwl, earlyBird, explorer, loyal, ritual, allRounder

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
        let hourTotal = insights.hours.reduce(0, +)
        guard hourTotal > 0, insights.totalPlays >= 10 else { return .allRounder }
        func share(_ hours: [Int]) -> Double { hours.reduce(0) { $0 + insights.hours[$1] } / hourTotal }

        let topFive = insights.songs.prefix(5).reduce(0) { $0 + $1.plays }
        let distinctArtists = Double(insights.artists.count)
        let scores: [(ListeningPersona, Double)] = [
            (.nightOwl, share([22, 23, 0, 1, 2, 3]) / 0.35),
            (.earlyBird, share([5, 6, 7, 8]) / 0.30),
            (.explorer, distinctArtists / Double(insights.totalPlays) / 0.35),
            (.loyal, Double(topFive) / Double(insights.totalPlays) / 0.35),
            (.ritual, Double(insights.longestStreak) / 21),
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

    static func load(now: Date = Date()) -> YearOverYear {
        let year = Calendar.current.component(.year, from: now)
        var result = YearOverYear(thisYear: year)
        var current: [String: ListeningStore.Track] = [:]
        var previous: [String: ListeningStore.Track] = [:]
        var artistsNow: [String: ListeningStore.NameEntry] = [:]
        var artistsBefore = Set<String>()

        for bucket in ListeningStore.shared.allMonths() {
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

/// Die letzten sieben Tage: Minuten pro Tag, Summe, Vergleich zur Woche davor
/// und der meistgespielte Song der Woche aus dem Abspielprotokoll.
struct WeekRecap {
    var days: [(label: String, minutes: Double)] = []
    var total: Double = 0
    var previous: Double = 0
    var topTitle: String?
    var topArtist: String?
    var topCount = 0

    static func load(_ insights: ListeningInsights, now: Date = Date()) -> WeekRecap {
        var result = WeekRecap()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        for offset in (0..<7).reversed() {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            let minutes = insights.days[day] ?? 0
            result.days.append((symbols[calendar.component(.weekday, from: day) - 1], minutes))
            result.total += minutes
        }
        for offset in 7..<14 {
            if let day = calendar.date(byAdding: .day, value: -offset, to: today) {
                result.previous += insights.days[day] ?? 0
            }
        }
        if let start = calendar.date(byAdding: .day, value: -6, to: today) {
            var counts: [String: (Int, PlayEvent)] = [:]
            for event in insights.events where event.startDate >= start {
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

struct WeekRecapView: View {
    let recap: WeekRecap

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
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text("\(recap.topArtist ?? "") · \(recap.topCount) plays this week")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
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
    @State private var grown = false

    private var progress: Double { minutesToday / Double(max(goal, 1)) }

    var body: some View {
        HStack(spacing: 18) {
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

/// Zwei Monate nebeneinander: Minuten, Wiedergaben, Top-Song und neue
/// Künstler. Standard ist der laufende gegen den vorherigen Monat.
struct MonthComparisonView: View {
    let months: [ListeningInsights.MonthRow]
    @State private var leftKey: String?
    @State private var rightKey: String?

    private var ordered: [ListeningInsights.MonthRow] { months.sorted { $0.key > $1.key } }
    private var left: ListeningInsights.MonthRow? {
        ordered.first { $0.key == leftKey } ?? ordered.dropFirst().first
    }
    private var right: ListeningInsights.MonthRow? {
        ordered.first { $0.key == rightKey } ?? ordered.first
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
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
