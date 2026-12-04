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
    var yearAgoTitle: LocalizedStringKey = "A Year Ago"
    var yearAgo: [ListeningStore.Track] = []
    var forgotten: [ListeningStore.Track] = []

    var isEmpty: Bool { yearAgo.isEmpty && forgotten.isEmpty }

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
    @State private var memories = HomeMemories()

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            if !memories.yearAgo.isEmpty {
                row(title: memories.yearAgoTitle, symbol: "clock.arrow.circlepath", tracks: memories.yearAgo)
            }
            if !memories.forgotten.isEmpty {
                row(title: "Long Time No Hear", symbol: "heart.text.square", tracks: memories.forgotten)
            }
        }
        .task { memories = HomeMemories.load() }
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
