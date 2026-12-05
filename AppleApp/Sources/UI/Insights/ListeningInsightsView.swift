import SwiftUI

/// Ziel für die Songseite innerhalb der Hörstatistik.
struct InsightSongRoute: Hashable {
    let id: String
}

/// Ziel für die Künstlerseite innerhalb der Hörstatistik.
struct InsightArtistRoute: Hashable {
    let name: String
}

/// Ein ausgewählter Kalendertag.
struct InsightDay: Identifiable {
    let date: Date
    var id: Date { date }
}

/// Die Hörstatistik: alles, was RED Bit über das eigene Hören weiß.
///
/// Kalender eines Jahres, Serien, Wochentage, Tageszeit, Monate mit Top-Song
/// und neu entdeckten Künstlern, Jahresvergleich, meistgespielte Songs und
/// jeder einzelne Abspielvorgang mit Uhrzeit. Zahlen zählen beim Öffnen hoch,
/// Balken wachsen, der Kalender baut sich Woche für Woche auf; unter Reduce
/// Motion steht alles sofort.
struct ListeningInsightsView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var insights = ListeningInsights()
    @State private var loaded = false
    @State private var year = Calendar.current.component(.year, from: Date())
    @State private var selectedDay: InsightDay?
    @State private var shownMinutes = 0
    @State private var shownPlays = 0
    @State private var appeared = false
    @State private var genreTrend = GenreTrend()
    @State private var skippedSongs: [SkippedSong] = []
    @State private var profileImage: Image?
    @State private var discovery: DiscoveryRate?
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize

    private var isWide: Bool {
        #if os(macOS)
        true
        #else
        sizeClass == .regular
        #endif
    }
    @State private var yearOverYear = YearOverYear(thisYear: Calendar.current.component(.year, from: Date()))

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                if loaded && insights.isEmpty {
                    emptyState
                } else {
                    headline
                    PersonaCard(persona: ListeningPersona.from(insights))
                    // Auf breiten Fenstern (Mac, iPad) stehen die Ziele nebeneinander.
                    let goalLayout = isWide && !typeSize.isAccessibilitySize
                        ? AnyLayout(HStackLayout(alignment: .center, spacing: 28))
                        : AnyLayout(VStackLayout(alignment: .leading, spacing: 30))
                    goalLayout {
                        DailyGoalRing(minutesToday: insights.days[Calendar.current.startOfDay(for: Date())] ?? 0)
                        MonthGoalBar(days: insights.days)
                    }
                    InsightSection(title: "Last 7 Days") {
                        WeekRecapView(recap: WeekRecap.load(insights), discovery: discovery)
                    }
                    calendarSection
                    streakSection
                    InsightSection(title: "Weekdays") {
                        InsightBars(values: insights.weekday, labels: Self.weekdayLabels, unit: "min")
                    }
                    InsightSection(title: "Time of Day") {
                        InsightBars(values: insights.hours, labels: Self.hourLabels, unit: "min", height: 90)
                    }
                    monthSection
                    if insights.months.count > 1 {
                        InsightSection(title: "Compare Months") {
                            MonthComparisonView(months: insights.months)
                        }
                    }
                    yearComparison
                    if !genreTrend.isEmpty {
                        InsightSection(title: "Genres over Time") {
                            GenreTrendView(trend: genreTrend)
                        }
                    }
                    InsightSection(title: "Milestones") {
                        MilestoneGrid(milestones: ListeningMilestone.all(from: insights))
                    }
                    artistsSection
                    songsSection
                    if !skippedSongs.isEmpty {
                        InsightSection(title: "Often Skipped") {
                            SkippedSongsList(songs: skippedSongs)
                        }
                    }
                    recentSection
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            // Lesbare Zeilenlänge auf großen Fenstern, mittig.
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("Listening Stats")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    if let profileImage {
                        ShareLink(item: profileImage, preview: SharePreview("My listening profile", image: profileImage)) {
                            Label("Share Profile Card", systemImage: "person.crop.square")
                        }
                    }
                    ShareLink(item: ListeningCSVFile(), preview: SharePreview("All plays (CSV)")) {
                        Label("Export as CSV", systemImage: "tablecells")
                    }
                    .disabled(insights.events.isEmpty)
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
        }
        .navigationDestination(for: InsightSongRoute.self) { route in
            if let track = insights.songs.first(where: { $0.id == route.id }) {
                SongInsightView(track: track)
            }
        }
        .navigationDestination(for: InsightArtistRoute.self) { route in
            if let artist = insights.artists.first(where: { $0.name == route.name }) {
                ArtistInsightView(artist: artist, allSongs: insights.songs)
            }
        }
        .sheet(item: $selectedDay) { day in
            DayDetailSheet(
                day: day.date,
                minutes: insights.days[day.date] ?? 0,
                events: insights.events(on: day.date),
                loggedSince: insights.loggedSince
            )
        }
        .task {
            guard !loaded else { return }
            insights = ListeningInsights.load()
            yearOverYear = YearOverYear.load()
            discovery = DiscoveryRate.load()
            genreTrend = GenreTrend.load()
            skippedSongs = SkipStats.mostSkipped(insights.events)
            if !insights.isEmpty {
                profileImage = ListeningProfileCard.render(ListeningProfileCard(
                    persona: ListeningPersona.from(insights),
                    minutes: Int(insights.totalMinutes.rounded()),
                    topArtist: insights.artists.first?.name,
                    topSong: insights.songs.first?.title
                ))
            }
            if !insights.years.contains(year), let newest = insights.years.first { year = newest }
            loaded = true
            reveal()
        }
    }

    private func reveal() {
        let minutes = Int(insights.totalMinutes.rounded())
        let plays = insights.totalPlays
        if reduceMotion {
            shownMinutes = minutes
            shownPlays = plays
            appeared = true
            return
        }
        withAnimation(.easeOut(duration: 1.4)) {
            shownMinutes = minutes
            shownPlays = plays
        }
        withAnimation(.easeOut(duration: 0.5)) { appeared = true }
    }

    // MARK: - Kopf

    private var headline: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(shownMinutes, format: .number)
                    .font(.system(size: 52, weight: .heavy, design: .rounded))
                    .contentTransition(.numericText(value: Double(shownMinutes)))
                Text("minutes")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                InsightTile(value: shownPlays, label: "Plays")
                InsightTile(value: insights.songs.count, label: "Songs")
                InsightTile(value: insights.longestStreak, label: "Best streak")
            }
        }
        .foregroundStyle(.white)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("Nothing to show yet")
                .font(.title2.weight(.bold))
            Text("Play a few songs. Every play is recorded with its time from now on.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 80)
        .foregroundStyle(.white)
    }

    // MARK: - Kalender

    private var calendarSection: some View {
        InsightSection(title: "Calendar") {
            VStack(alignment: .leading, spacing: 12) {
                if insights.years.count > 1 {
                    Picker("Year", selection: $year) {
                        ForEach(insights.years, id: \.self) { value in
                            Text(String(value)).tag(value)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                InsightCalendar(
                    year: year,
                    days: insights.days,
                    appeared: appeared,
                    reduceMotion: reduceMotion
                ) { day in
                    selectedDay = InsightDay(date: day)
                }
                Text("Tap a day to see what you played.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Serien

    private var streakSection: some View {
        HStack(spacing: 12) {
            InsightTile(value: insights.currentStreak, label: "Days in a row now", symbol: "flame.fill")
            InsightTile(value: insights.longestStreak, label: "Longest streak", symbol: "trophy.fill")
        }
    }

    // MARK: - Monate

    private var yearMonths: [ListeningInsights.MonthRow] {
        let calendar = Calendar.current
        return insights.months.filter { calendar.component(.year, from: $0.date) == year }
    }

    private var monthSection: some View {
        InsightSection(title: "Months") {
            VStack(alignment: .leading, spacing: 14) {
                InsightBars(
                    values: Self.monthValues(yearMonths),
                    labels: Self.monthLabels,
                    unit: "min",
                    height: 100
                )
                ForEach(yearMonths.reversed()) { month in
                    InsightMonthRow(month: month)
                }
            }
        }
    }

    private var yearComparison: some View {
        InsightSection(title: "This Year vs Last Year") {
            InsightYearComparison(
                thisYear: insights.thisYearMinutes,
                lastYear: insights.lastYearMinutes,
                appeared: appeared,
                reduceMotion: reduceMotion
            )
            if !yearOverYear.isEmpty {
                YearOverYearDetails(data: yearOverYear)
                    .padding(.top, 6)
            }
        }
    }

    // MARK: - Songs und Verlauf

    private var songsSection: some View {
        InsightSection(title: "Most Played") {
            LazyVStack(spacing: 10) {
                ForEach(Array(insights.songs.prefix(50).enumerated()), id: \.element.id) { index, track in
                    NavigationLink(value: InsightSongRoute(id: track.id)) {
                        InsightSongRow(rank: index + 1, track: track)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var artistsSection: some View {
        InsightSection(title: "Top Artists") {
            LazyVStack(spacing: 10) {
                ForEach(Array(insights.artists.prefix(20).enumerated()), id: \.element.name) { index, artist in
                    NavigationLink(value: InsightArtistRoute(name: artist.name)) {
                        InsightArtistRow(rank: index + 1, artist: artist)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var recentSection: some View {
        InsightSection(title: "Every Play") {
            if insights.events.isEmpty {
                Text("From now on every play is recorded here with its time.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(insights.events.suffix(100).reversed()) { event in
                        InsightEventRow(event: event, showDate: true)
                    }
                }
            }
        }
    }

    // MARK: - Beschriftungen

    static let weekdayLabels: [String] = {
        let symbols = Calendar.current.veryShortStandaloneWeekdaySymbols
        // Calendar beginnt bei Sonntag; die Statistik bei Montag.
        return Array(symbols[1...]) + [symbols[0]]
    }()

    static let hourLabels: [String] = (0..<24).map { $0 % 6 == 0 ? String($0) : "" }

    static let monthLabels: [String] = Calendar.current.veryShortStandaloneMonthSymbols

    static func monthValues(_ months: [ListeningInsights.MonthRow]) -> [Double] {
        var values = Array(repeating: 0.0, count: 12)
        let calendar = Calendar.current
        for month in months {
            let index = calendar.component(.month, from: month.date) - 1
            if values.indices.contains(index) { values[index] = month.minutes }
        }
        return values
    }
}

// MARK: - Bausteine

struct InsightSection<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
            content()
        }
    }
}

struct InsightTile: View {
    let value: Int
    let label: LocalizedStringKey
    var symbol: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if let symbol {
                    Image(systemName: symbol).foregroundStyle(RedPalette.accent)
                }
                Text(value, format: .number)
                    .font(.title2.weight(.bold).monospacedDigit())
                    .contentTransition(.numericText(value: Double(value)))
            }
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Farben der Statistik: das Rot von RED Bit in Stufen.
enum RedPalette {
    static let accent = Color(red: 0.86, green: 0.14, blue: 0.24)

    /// Farbe einer Kalenderzelle: Stufe 0 (nichts) bis 4 (viel).
    static func level(_ level: Int) -> Color {
        switch level {
        case 0: return .white.opacity(0.06)
        case 1: return accent.opacity(0.30)
        case 2: return accent.opacity(0.55)
        case 3: return accent.opacity(0.80)
        default: return accent
        }
    }
}

/// Balken, die beim Erscheinen von unten wachsen.
struct InsightBars: View {
    let values: [Double]
    let labels: [String]
    let unit: String
    var height: CGFloat = 120
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grown = false

    private var peak: Double { max(values.max() ?? 0, 1) }

    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(values.indices, id: \.self) { index in
                bar(index)
            }
        }
        .frame(height: height + 18)
        .onAppear {
            if reduceMotion {
                grown = true
            } else {
                withAnimation(.spring(response: 0.7, dampingFraction: 0.82).delay(0.1)) { grown = true }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
    }

    private func bar(_ index: Int) -> some View {
        let share: Double = values[index] / peak
        let barHeight: CGFloat = grown ? max(3, height * CGFloat(share)) : 3
        let isPeak: Bool = values[index] >= peak && values[index] > 0
        return VStack(spacing: 4) {
            Spacer(minLength: 0)
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(isPeak ? RedPalette.accent : RedPalette.accent.opacity(0.45))
                .frame(height: barHeight)
            Text(labels.indices.contains(index) ? labels[index] : "")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(height: 12)
        }
        .frame(maxWidth: .infinity)
    }

    private var accessibilityText: String {
        values.indices.map { index in
            let label = labels.indices.contains(index) ? labels[index] : String(index)
            return "\(label): \(Int(values[index].rounded())) \(unit)"
        }
        .joined(separator: ", ")
    }
}

/// Ein Jahr als Kachelfeld, eine Spalte je Woche, Montag oben.
struct InsightCalendar: View {
    let year: Int
    let days: [Date: Double]
    let appeared: Bool
    let reduceMotion: Bool
    let onSelect: (Date) -> Void

    private static let cell: CGFloat = 13
    private static let gap: CGFloat = 3

    var body: some View {
        let weeks = Self.weeks(of: year)
        let peak = max(days.values.max() ?? 0, 1)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: Self.gap) {
                ForEach(weeks.indices, id: \.self) { index in
                    week(weeks[index], index: index, peak: peak)
                }
            }
            .padding(.vertical, 2)
        }
        .defaultScrollAnchor(.trailing)
    }

    private func week(_ dates: [Date?], index: Int, peak: Double) -> some View {
        let delay: Double = reduceMotion ? 0 : Double(index) * 0.012
        return VStack(spacing: Self.gap) {
            ForEach(0..<7, id: \.self) { row in
                cellView(dates[row], peak: peak)
            }
        }
        .opacity(appeared ? 1 : 0)
        .scaleEffect(appeared || reduceMotion ? 1 : 0.6, anchor: .bottom)
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.8).delay(delay), value: appeared)
    }

    @ViewBuilder
    private func cellView(_ date: Date?, peak: Double) -> some View {
        if let date {
            let minutes = days[date] ?? 0
            Button { onSelect(date) } label: {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(RedPalette.level(Self.level(minutes, peak: peak)))
                    .frame(width: Self.cell, height: Self.cell)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(date.formatted(date: .long, time: .omitted)), \(Int(minutes.rounded())) min"))
        } else {
            Color.clear.frame(width: Self.cell, height: Self.cell)
        }
    }

    static func level(_ minutes: Double, peak: Double) -> Int {
        guard minutes >= 1 else { return 0 }
        let share = minutes / peak
        if share < 0.15 { return 1 }
        if share < 0.40 { return 2 }
        if share < 0.70 { return 3 }
        return 4
    }

    /// Wochen des Jahres; Tage außerhalb des Jahres sind nil.
    static func weeks(of year: Int) -> [[Date?]] {
        let calendar = Calendar.current
        guard let first = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let last = calendar.date(from: DateComponents(year: year, month: 12, day: 31)) else { return [] }
        let offset = (calendar.component(.weekday, from: first) + 5) % 7
        guard var cursor = calendar.date(byAdding: .day, value: -offset, to: first) else { return [] }
        var weeks: [[Date?]] = []
        while cursor <= last {
            var week: [Date?] = []
            for _ in 0..<7 {
                let day = calendar.startOfDay(for: cursor)
                week.append(calendar.component(.year, from: day) == year ? day : nil)
                guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
                cursor = next
            }
            weeks.append(week)
        }
        return weeks
    }
}

struct InsightMonthRow: View {
    let month: ListeningInsights.MonthRow

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(month.date.formatted(.dateTime.month(.wide)))
                    .font(.headline)
                Text("\(Int(month.minutes.rounded())) min · \(month.plays) plays")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 120, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                if let top = month.top {
                    Text(top.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(top.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if !month.newArtists.isEmpty {
                    Text("\(month.newArtists.count) new artists: \(month.newArtists.prefix(3).joined(separator: ", "))")
                        .font(.caption)
                        .foregroundStyle(RedPalette.accent)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(12)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct InsightYearComparison: View {
    let thisYear: Double
    let lastYear: Double
    let appeared: Bool
    let reduceMotion: Bool

    var body: some View {
        let peak = max(thisYear, lastYear, 1)
        VStack(alignment: .leading, spacing: 10) {
            row(title: "This year", minutes: thisYear, share: thisYear / peak, highlight: true)
            row(title: "Last year", minutes: lastYear, share: lastYear / peak, highlight: false)
            if lastYear >= 1 {
                let change = Int(((thisYear - lastYear) / lastYear * 100).rounded())
                if change >= 0 {
                    Text("\(change) % more than last year")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(RedPalette.accent)
                } else {
                    Text("\(abs(change)) % less than last year")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func row(title: LocalizedStringKey, minutes: Double, share: Double, highlight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text("\(Int(minutes.rounded())) min").font(.subheadline.monospacedDigit())
            }
            .foregroundStyle(.white)
            GeometryReader { proxy in
                let width: CGFloat = proxy.size.width * CGFloat(appeared || reduceMotion ? share : 0)
                Capsule()
                    .fill(highlight ? RedPalette.accent : .white.opacity(0.3))
                    .frame(width: max(4, width))
                    .animation(reduceMotion ? nil : .spring(response: 0.8, dampingFraction: 0.85), value: appeared)
            }
            .frame(height: 10)
        }
    }
}

struct InsightSongRow: View {
    let rank: Int
    let track: ListeningStore.Track

    var body: some View {
        HStack(spacing: 12) {
            Text("\(rank)")
                .font(.headline.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 28, alignment: .trailing)
            ArtworkView(url: track.art, data: nil, side: 46)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(track.plays)×").font(.subheadline.weight(.bold).monospacedDigit())
                Text("\(Int((track.ms / 60_000).rounded())) min").font(.caption2).foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .foregroundStyle(.white)
        .contentShape(Rectangle())
    }
}

struct InsightEventRow: View {
    let event: PlayEvent
    var showDate = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .trailing, spacing: 1) {
                if showDate {
                    Text(event.startDate.formatted(.dateTime.day().month(.abbreviated)))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text(event.startDate.formatted(date: .omitted, time: .shortened))
                    .font(.caption.monospacedDigit())
            }
            .frame(width: 54, alignment: .trailing)
            ArtworkView(url: event.art, data: nil, side: 36)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title).font(.subheadline).lineLimit(1)
                Text(event.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            badge
        }
        .foregroundStyle(.white)
    }

    @ViewBuilder private var badge: some View {
        if event.completed {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(RedPalette.accent)
                .accessibilityLabel(Text("Played to the end"))
        } else if event.skipped {
            Image(systemName: "forward.fill")
                .foregroundStyle(.secondary)
                .accessibilityLabel(Text("Skipped"))
        } else {
            Text("\(Int((event.ms / 60_000).rounded())) min")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Tag

struct DayDetailSheet: View {
    let day: Date
    let minutes: Double
    let events: [PlayEvent]
    let loggedSince: Date?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        InsightTile(value: Int(minutes.rounded()), label: "Minutes")
                        InsightTile(value: events.count, label: "Plays")
                    }
                    if events.isEmpty {
                        Text(emptyText)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(events) { event in
                                InsightEventRow(event: event)
                            }
                        }
                    }
                }
                .padding(20)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle(day.formatted(date: .complete, time: .omitted))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .presentationDetents([.medium, .large])
    }

    private var emptyText: LocalizedStringKey {
        if let loggedSince, day < Calendar.current.startOfDay(for: loggedSince) {
            return "Single plays with their time are recorded from \(loggedSince.formatted(date: .long, time: .omitted)). For earlier days only the total is known."
        }
        return "Nothing played on this day."
    }
}

// MARK: - Song

struct SongInsightView: View {
    let track: ListeningStore.Track
    @State private var insights: SongInsights?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                header
                if let insights {
                    facts(insights)
                    if insights.perMonth.count > 1 {
                        InsightSection(title: "Plays per Month") {
                            InsightBars(
                                values: insights.perMonth.suffix(12).map { Double($0.plays) },
                                labels: insights.perMonth.suffix(12).map { $0.date.formatted(.dateTime.month(.narrow)) },
                                unit: "plays",
                                height: 100
                            )
                        }
                    }
                    InsightSection(title: "When You Played It") {
                        if insights.events.isEmpty {
                            Text("Plays of this song are recorded here with their time from now on.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            LazyVStack(spacing: 8) {
                                ForEach(insights.events.suffix(60).reversed()) { event in
                                    InsightEventRow(event: event, showDate: true)
                                }
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle(track.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            insights = SongInsights.load(track)
            if reduceMotion {
                appeared = true
            } else {
                withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) { appeared = true }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            ArtworkView(url: track.art, data: nil, side: 110)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: RedPalette.accent.opacity(0.35), radius: 18, y: 8)
                .rotation3DEffect(.degrees(appeared ? 0 : 25), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
                .scaleEffect(appeared ? 1 : 0.85)
            VStack(alignment: .leading, spacing: 4) {
                Text(track.title).font(.title2.weight(.bold)).lineLimit(2)
                Text(track.artist).font(.headline).foregroundStyle(.secondary).lineLimit(1)
                if let album = track.album {
                    Text(album).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
    }

    private func facts(_ insights: SongInsights) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                InsightTile(value: track.plays, label: "Plays", symbol: "play.fill")
                InsightTile(value: Int((track.ms / 60_000).rounded()), label: "Minutes", symbol: "clock.fill")
            }
            HStack(spacing: 12) {
                InsightTile(value: insights.completions, label: "Played to the end", symbol: "checkmark.circle.fill")
                InsightTile(value: insights.skips, label: "Skipped", symbol: "forward.fill")
            }
            VStack(alignment: .leading, spacing: 8) {
                if let first = insights.firstHeard {
                    factLine("First heard", value: first.formatted(date: .long, time: .shortened))
                }
                if let last = insights.lastHeard {
                    factLine("Last heard", value: last.formatted(date: .long, time: .shortened))
                }
                if let hour = insights.favouriteHour {
                    factLine("Favourite time", value: String(format: "%02d:00–%02d:00", hour, (hour + 1) % 24))
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func factLine(_ title: LocalizedStringKey, value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
        .foregroundStyle(.white)
    }
}

// MARK: - Künstler

struct InsightArtistRow: View {
    let rank: Int
    let artist: ListeningStore.NameEntry

    var body: some View {
        HStack(spacing: 12) {
            Text("\(rank)")
                .font(.headline.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 28, alignment: .trailing)
            ArtworkView(url: artist.art, data: nil, side: 46, fallbackInitials: String(artist.name.prefix(1)))
                .clipShape(Circle())
            Text(artist.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(Int((artist.ms / 60_000).rounded())) min").font(.subheadline.weight(.bold).monospacedDigit())
                Text("\(artist.plays)×").font(.caption2).foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .foregroundStyle(.white)
        .contentShape(Rectangle())
    }
}

struct ArtistInsightView: View {
    let artist: ListeningStore.NameEntry
    let allSongs: [ListeningStore.Track]
    @State private var insights: ArtistInsights?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                header
                HStack(spacing: 12) {
                    InsightTile(value: artist.plays, label: "Plays", symbol: "play.fill")
                    InsightTile(value: Int((artist.ms / 60_000).rounded()), label: "Minutes", symbol: "clock.fill")
                }
                if let insights {
                    if let first = insights.firstHeard {
                        HStack {
                            Text("First heard").foregroundStyle(.secondary)
                            Spacer()
                            Text(first.formatted(date: .long, time: .omitted))
                        }
                        .font(.subheadline)
                        .foregroundStyle(.white)
                    }
                    if insights.topFiveMonths > 0 {
                        HStack(spacing: 8) {
                            Image(systemName: "medal.fill").foregroundStyle(RedPalette.accent)
                            if insights.topFiveRun > 1 {
                                Text("In your Top 5 for \(insights.topFiveRun) months in a row")
                            } else {
                                Text("In your Top 5 in \(insights.topFiveMonths) months")
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    }
                    if insights.perMonth.count > 1 {
                        InsightSection(title: "Minutes per Month") {
                            InsightBars(
                                values: insights.perMonth.suffix(12).map { $0.minutes },
                                labels: insights.perMonth.suffix(12).map { $0.date.formatted(.dateTime.month(.narrow)) },
                                unit: "min",
                                height: 100
                            )
                        }
                    }
                    InsightSection(title: "Your Songs") {
                        LazyVStack(spacing: 10) {
                            ForEach(Array(insights.songs.prefix(30).enumerated()), id: \.element.id) { index, track in
                                NavigationLink(value: InsightSongRoute(id: track.id)) {
                                    InsightSongRow(rank: index + 1, track: track)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    if !insights.events.isEmpty {
                        InsightSection(title: "When You Played Them") {
                            LazyVStack(spacing: 8) {
                                ForEach(insights.events.suffix(60).reversed()) { event in
                                    InsightEventRow(event: event, showDate: true)
                                }
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle(artist.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            insights = ArtistInsights.load(artist, songs: allSongs)
            if reduceMotion {
                appeared = true
            } else {
                withAnimation(.spring(response: 0.7, dampingFraction: 0.78)) { appeared = true }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            ArtworkView(url: artist.art, data: nil, side: 110, fallbackInitials: String(artist.name.prefix(1)))
                .clipShape(Circle())
                .shadow(color: RedPalette.accent.opacity(0.4), radius: 20, y: 8)
                .scaleEffect(appeared ? 1 : 0.7)
                .opacity(appeared ? 1 : 0)
            Text(artist.name)
                .font(.title.weight(.heavy))
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .foregroundStyle(.white)
            Spacer(minLength: 0)
        }
    }
}
