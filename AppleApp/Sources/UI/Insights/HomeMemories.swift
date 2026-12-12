import SwiftUI

/// Erinnerungen aus den eigenen Hördaten für die Startseite:
/// „Vor einem Jahr“ und „Lange nicht gehört“.
///
/// „Vor einem Jahr“ nimmt die Wiedergaben genau dieses Tages vor einem Jahr aus
/// dem Abspielprotokoll, wenn es so weit zurückreicht; sonst die meistgehörten
/// Songs desselben Monats im Vorjahr aus den Replay-Monatsdateien.
/// „Lange nicht gehört“ sind Songs mit mindestens fünf Wiedergaben, die seit
/// mindestens 60 Tagen nicht mehr liefen.
struct HomeMemories {
    /// Einstellung „Hörerinnerungen ausblenden“ (Darstellung).
    static let hiddenKey = "redbit.home.hide_memories"
    /// Blendet das Regal „Neu von deinen Künstlern“ auf der Startseite aus.
    static let hideNewReleasesKey = "redbit.home.hide_new_releases"
    /// Wird vom Fokus-Filter gesetzt: ruhige Startseite ohne Erinnerungen,
    /// neue Veröffentlichungen und Videos, Mixe auf „Vertraut“.
    static let focusCalmKey = "redbit.focus.calm_home"
    /// Eigene Reihen über statt unter dem Tagesmix.
    static let personalFirstKey = "redbit.home.personal_first"

    var yearAgoTitle: LocalizedStringKey = "A Year Ago"
    var yearAgo: [ListeningStore.Track] = []
    var forgotten: [ListeningStore.Track] = []
    /// „Deine Nachtlieder“: was du zwischen 22 und 4 Uhr am häufigsten startest.
    var nightSongs: [ListeningStore.Track] = []
    /// „Mehr davon“: deine Top-Künstler der letzten zwei Monate mit deinen
    /// meistgehörten Songs von ihnen.
    var artistMixes: [ArtistMix] = []

    struct ArtistMix: Identifiable {
        let artist: ListeningStore.NameEntry
        let tracks: [ListeningStore.Track]
        var id: String { artist.name }
    }

    /// Für die Begrüßungszeile: Minuten heute und aktuelle Serie.
    var todayMinutes = 0
    var streak = 0

    var isEmpty: Bool { yearAgo.isEmpty && forgotten.isEmpty && artistMixes.isEmpty && nightSongs.isEmpty }

    static func load(now: Date = Date()) -> HomeMemories {
        var result = HomeMemories()
        let calendar = Calendar.current
        guard let lastYear = calendar.date(byAdding: .year, value: -1, to: now) else { return result }

        // Genau dieser Tag vor einem Jahr, aus dem Protokoll.
        let dayStart = calendar.startOfDay(for: lastYear)
        if let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) {
            let events = PlayHistoryLog.shared.events(from: dayStart, to: dayEnd)
            if !events.isEmpty {
                var seen = Set<String>()
                result.yearAgo = events.compactMap { event in
                    guard seen.insert(event.trackId).inserted else { return nil }
                    return ListeningStore.Track(
                        id: event.trackId, title: event.title, artist: event.artist, album: event.album,
                        albumId: nil, artistId: nil, art: event.art, ms: event.ms, plays: 1,
                        last: event.end
                    )
                }
                result.yearAgoTitle = "On This Day Last Year"
            }
        }

        let months = ListeningStore.shared.allMonths()
        // Sonst: derselbe Monat im Vorjahr.
        if result.yearAgo.isEmpty {
            let key = ListeningStore.monthKey(lastYear)
            if let bucket = months.first(where: { $0.month == key }) {
                result.yearAgo = Array(bucket.tracks.sorted { $0.plays > $1.plays }.prefix(12))
                result.yearAgoTitle = "This Month Last Year"
            }
        }

        // Über alle Monate zusammengezählt, dann die lange nicht gespielten.
        var totals: [String: ListeningStore.Track] = [:]
        for bucket in months {
            for track in bucket.tracks {
                if var known = totals[track.id] {
                    known.plays += track.plays
                    known.ms += track.ms
                    known.last = max(known.last ?? 0, track.last ?? 0)
                    if known.art == nil { known.art = track.art }
                    totals[track.id] = known
                } else {
                    totals[track.id] = track
                }
            }
        }
        // Mehr davon: Top-Künstler der letzten zwei Monate.
        let recentKeys = Set([0, -1].compactMap { offset in
            calendar.date(byAdding: .month, value: offset, to: now).map { ListeningStore.monthKey($0) }
        })
        var recentArtists: [String: ListeningStore.NameEntry] = [:]
        for bucket in months where recentKeys.contains(bucket.month) {
            for artist in bucket.artists {
                let key = artist.name.lowercased()
                if var known = recentArtists[key] {
                    known.ms += artist.ms
                    known.plays += artist.plays
                    if known.art == nil { known.art = artist.art }
                    recentArtists[key] = known
                } else {
                    recentArtists[key] = artist
                }
            }
        }
        let allTracks = Array(totals.values)
        result.artistMixes = recentArtists.values
            .sorted { $0.ms > $1.ms }
            .prefix(8)
            .compactMap { artist in
                let key = artist.name.lowercased()
                let tracks = allTracks
                    .filter { ListeningStore.primaryArtist($0.artist)?.lowercased() == key }
                    .sorted { $0.plays > $1.plays }
                guard tracks.count >= 2 else { return nil }
                return ArtistMix(artist: artist, tracks: Array(tracks.prefix(20)))
            }

        let insights = ListeningInsights.load(now: now)
        result.todayMinutes = Int((insights.days[calendar.startOfDay(for: now)] ?? 0).rounded())
        result.streak = insights.currentStreak

        // Nachtlieder aus dem Abspielprotokoll; Titel und Cover vom letzten Start.
        let history = PlayHistoryLog.shared.allEvents()
        var latest: [String: PlayEvent] = [:]
        for event in history { latest[event.trackId] = event }
        result.nightSongs = NightSongs.rank(history, now: now).compactMap { id in
            guard let event = latest[id] else { return nil }
            return ListeningStore.Track(
                id: id, title: event.title, artist: event.artist, album: event.album,
                albumId: nil, artistId: nil, art: event.art, ms: event.ms, plays: 1, last: event.end
            )
        }

        let cutoff = (now.timeIntervalSince1970 - 60 * 24 * 60 * 60) * 1000
        result.forgotten = Array(
            totals.values
                .filter { $0.plays >= 5 && ($0.last ?? 0) > 0 && ($0.last ?? 0) < cutoff }
                .sorted { $0.plays > $1.plays }
                .prefix(12)
        )
        return result
    }
}

/// Die beiden Reihen auf der Startseite. Tippen spielt den Song, „Alle“ spielt
/// die ganze Reihe. Leere Reihen erscheinen nicht.
struct HomeMemoriesSection: View {
    @Environment(PlaybackController.self) private var controller
    @Environment(AppModel.self) private var appModel
    @State private var memories = HomeMemories()

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            if memories.streak > 0 || memories.todayMinutes > 0 {
                statusChip
            }
            if !memories.yearAgo.isEmpty {
                row(title: memories.yearAgoTitle, symbol: "clock.arrow.circlepath", tracks: memories.yearAgo)
            }
            if !memories.artistMixes.isEmpty {
                mixRow
            }
            if !memories.forgotten.isEmpty {
                row(title: "Long Time No Hear", symbol: "heart.text.square", tracks: memories.forgotten)
            }
            if memories.nightSongs.count >= 3 {
                row(title: "Your Night Songs", symbol: "moon.stars.fill", tracks: memories.nightSongs)
            }
        }
        .task {
            memories = HomeMemories.load()
            // Cover vorladen, damit beim Wischen durch die Reihen keine leeren
            // Kästen aufblitzen. Nacheinander und niedrig priorisiert.
            // Dieselbe Größe wie ArtworkView sie anfragt, sonst trifft der Cache nicht.
            let scale = Double(PlatformScale.current)
            let cards = (memories.yearAgo + memories.forgotten + memories.nightSongs).compactMap(\.art)
                .compactMap { SharedArtwork.sized($0, Int((132 * scale).rounded())) }
            let artists = memories.artistMixes.compactMap { $0.artist.art ?? $0.tracks.first?.art }
                .compactMap { SharedArtwork.sized($0, Int((104 * scale).rounded())) }
            for url in (cards + artists).prefix(40) {
                guard !Task.isCancelled else { return }
                if ArtworkCache.shared.get(url) == nil {
                    _ = await ArtworkCache.shared.load(url)
                }
            }
        }
    }

    /// Kleine Zeile mit Serie und Minuten heute; Tippen öffnet die Hörstatistik.
    private var statusChip: some View {
        Button { appModel.replayPresented = true } label: {
            HStack(spacing: 14) {
                if memories.streak > 0 {
                    Label {
                        Text("Day \(memories.streak) in a row")
                    } icon: {
                        Image(systemName: "flame.fill").foregroundStyle(RedPalette.accent)
                    }
                }
                Label {
                    Text("\(memories.todayMinutes) min today")
                } icon: {
                    Image(systemName: "headphones")
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.white.opacity(0.07), in: Capsule())
        }
        .buttonStyle(.plain)
        .contentTransition(.numericText())
    }

    private func row(title: LocalizedStringKey, symbol: String, tracks: [ListeningStore.Track]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(title, systemImage: symbol)
                    .font(.title3.weight(.bold))
                Spacer()
                Button("Play All") { play(tracks, at: 0) }
                    .font(.subheadline.weight(.semibold))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                        Button { play(tracks, at: index) } label: {
                            card(track)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("\(track.title), \(track.artist)"))
                    }
                }
            }
        }
    }

    /// Runde Karten je Künstler; Tippen mischt deine Songs von ihm, danach
    /// führt das Autoplay mit verwandter Musik weiter.
    /// Großes Banner für deinen Top-Künstler der letzten Wochen: Foto über die
    /// ganze Breite, Name unten links, Tippen startet seinen Mix.
    @ViewBuilder
    private var artistBanner: some View {
        if let mix = memories.artistMixes.first {
            Button { playMix(mix) } label: {
                ZStack(alignment: .bottomLeading) {
                    ArtworkView(url: mix.artist.art ?? mix.tracks.first?.art, data: nil, side: nil, fill: true,
                                fallbackInitials: String(mix.artist.name.prefix(1)))
                        .frame(height: 170)
                        .clipped()
                    LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Your artist right now")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.8))
                        Text(verbatim: mix.artist.name)
                            .font(.title2.weight(.heavy))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    .padding(14)
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(14)
                }
                .frame(height: 170)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(CardPressStyle())
            .accessibilityLabel(Text("Mix: \(mix.artist.name)"))
        }
    }

    private var mixRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            artistBanner
            Label("More Like This", systemImage: "sparkles")
                .font(.title3.weight(.bold))
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(memories.artistMixes) { mix in
                        Button { playMix(mix) } label: {
                            VStack(spacing: 6) {
                                ArtworkView(url: mix.artist.art ?? mix.tracks.first?.art, data: nil, side: 104,
                                            fallbackInitials: String(mix.artist.name.prefix(1)))
                                    .clipShape(Circle())
                                Text(mix.artist.name)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text("\(mix.tracks.count) songs")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 110)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Mix: \(mix.artist.name)"))
                    }
                }
            }
        }
    }

    private func playMix(_ mix: HomeMemories.ArtistMix) {
        let entries = mix.tracks.shuffled().map { song in
            QueueEntry.youtube(
                videoId: song.id, title: song.title, artist: song.artist,
                thumbnailUrl: song.art, albumName: song.album,
                artistId: song.artistId, albumId: song.albumId
            )
        }
        controller.play(entries, at: 0, context: "Mix: \(mix.artist.name)")
    }

    private func card(_ track: ListeningStore.Track) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ArtworkView(url: track.art, data: nil, side: 132)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: 132, alignment: .leading)
    }

    private func play(_ tracks: [ListeningStore.Track], at index: Int) {
        let entries = tracks.map { song in
            QueueEntry.youtube(
                videoId: song.id, title: song.title, artist: song.artist,
                thumbnailUrl: song.art, albumName: song.album,
                artistId: song.artistId, albumId: song.albumId
            )
        }
        controller.play(entries, at: index)
    }
}

/// „Neu von deinen Künstlern“: die neueste Veröffentlichung deiner
/// meistgehörten Künstler der letzten drei Monate, wenn sie aus diesem Jahr ist
/// (im Januar zählt auch das Vorjahr). Liest die Künstlerseiten nacheinander,
/// höchstens sechs, und merkt sich das Ergebnis für den Tag.
struct NewFromYourArtistsShelf: View {
    @State private var cards: [ShelfCard] = []

    @MainActor private static var cache: (day: String, cards: [ShelfCard])?

    var body: some View {
        Group {
            if !cards.isEmpty {
                ShelfCarousel(
                    shelf: FeedShelf(title: String(localized: "New from Your Artists"), items: cards),
                    records: cards.contains { $0.browseId?.hasPrefix("MPRE") == true }
                )
            }
        }
        .task { await load() }
    }

    @MainActor
    private func load() async {
        let today = ListeningStore.monthKey(Date()) + "-\(Calendar.current.component(.day, from: Date()))"
        if let cached = Self.cache, cached.day == today {
            cards = cached.cards
            return
        }
        let calendar = Calendar.current
        let now = Date()
        let recentKeys = Set((-2...0).compactMap { offset in
            calendar.date(byAdding: .month, value: offset, to: now).map { ListeningStore.monthKey($0) }
        })
        let months = ListeningStore.shared.allMonths().filter { recentKeys.contains($0.month) }
        var totals: [String: (id: String, ms: Double)] = [:]
        for bucket in months {
            for artist in bucket.artists {
                guard let id = artist.id, id.hasPrefix("UC") else { continue }
                totals[id, default: (id, 0)].ms += artist.ms
            }
        }
        let top = totals.values.sorted { $0.ms > $1.ms }.prefix(6).map(\.id)
        let year = calendar.component(.year, from: now)
        var years = ["\(year)"]
        if calendar.component(.month, from: now) == 1 { years.append("\(year - 1)") }

        var found: [ShelfCard] = []
        for id in top {
            guard !Task.isCancelled else { return }
            guard let page = try? await InnertubeDetail.shared.browseArtist(browseId: id) else { continue }
            let latest = page.sections.first {
                $0.title.localizedCaseInsensitiveContains("latest release") && !$0.items.isEmpty
            } ?? page.sections.first {
                ($0.title.localizedCaseInsensitiveContains("albums") || $0.title.localizedCaseInsensitiveContains("singles"))
                    && !$0.items.isEmpty
            }
            guard let card = latest?.items.first,
                  let subtitle = card.subtitle,
                  years.contains(where: { subtitle.contains($0) })
            else { continue }
            found.append(card)
        }
        let unique = found.uniquedByID()
        Self.cache = (today, unique)
        withAnimation(.easeOut(duration: 0.3)) { cards = unique }
    }
}
