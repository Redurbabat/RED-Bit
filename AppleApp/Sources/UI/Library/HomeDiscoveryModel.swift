import Foundation
import Observation

@MainActor @Observable final class HomeDiscoveryModel {
    private(set) var pins: [ShelfCard] = []
    private(set) var history: [QueueEntry] = []
    private(set) var feedTracks: [QueueEntry] = []
    private(set) var collections: [ShelfCard] = []
    private(set) var pinsLoading = false
    private var requestID = UUID()
    private(set) var mixRotation = 0
    private(set) var taste = HomeTasteProfile()
    private(set) var extraTracks: [QueueEntry] = []
    var recommendationTracks: [QueueEntry] { feedTracks + extraTracks }
    private var tasteSession: Int64?
    private var learnedAt: Date?
    private var recentHistory: [QueueEntry] = []
    private var discoveryID = UUID()

    private var exposureKey: String {
        "redbit.home.recommendations.v2." + PageSession.capture().partition
    }

    /// Merkt sich den letzten angebotenen Mix beim bewussten Neuladen, nicht
    /// einzelne Ansichten oder vermeintliche Klicks. Nur IDs und Zeit lokal.
    func rememberMix(_ entries: [QueueEntry], session: Int64) {
        guard tasteSession == session, PageSession.generation() == session else { return }
        taste.priorRecommendations = HomeTasteProfile.exposure(taste.priorRecommendations,
            adding: entries.map(\.id), now: .now)
        UserDefaults.standard.set(taste.priorRecommendations, forKey: exposureKey)
    }

    private func learnTaste(session: Int64?, request: UUID) async {
        guard let session, PageSession.generation() == session else { return }
        if tasteSession == session, let learnedAt, Date().timeIntervalSince(learnedAt) < 60 { return }
        let now = Date()
        let events = await Task.detached(priority: .utility) {
            PlayHistoryLog.shared.events(from: now.addingTimeInterval(-30 * 86400), to: now)
        }.value
        guard !Task.isCancelled, requestID == request, PageSession.generation() == session else { return }
        let signals = events.map { event in
            HomeListeningSignal(entry: .youtube(videoId: event.trackId, title: event.title,
                artist: event.artist, thumbnailUrl: event.art, albumName: event.album),
                start: event.start / 1000, end: event.end / 1000, milliseconds: event.ms, completed: event.completed)
        }
        var profile = HomeTasteProfile.learn(signals, now: now)
        let saved = UserDefaults.standard.dictionary(forKey: exposureKey) as? [String: Double] ?? [:]
        profile.priorRecommendations = HomeTasteProfile.exposure(saved, adding: [], now: now)
        taste = profile; tasteSession = session; learnedAt = now
        var seen: Set<String> = []
        recentHistory = Array(signals.reversed().filter {
            profile.lastHeard[$0.entry.id] != nil && seen.insert($0.entry.id).inserted
        }.prefix(100).map(\.entry))
    }

    /// Zusatzkandidaten aus dem bestehenden Künstlerkatalog und Explore.
    /// Nur bei manuellem Neuladen, höchstens drei sequenzielle Anfragen.
    func discoverMore(session: Int64) async {
        guard tasteSession == session, PageSession.generation() == session,
              NetworkQuality.shared.connected else { return }
        let request = UUID(); discoveryID = request
        var seenArtists: Set<String> = []
        let artists = history.sorted {
            taste.artistAffinity[HomeMixBuilder.artistKey($0), default: 0] >
                taste.artistAffinity[HomeMixBuilder.artistKey($1), default: 0]
        }.compactMap(\.artistId).filter { $0.hasPrefix("UC") && seenArtists.insert($0).inserted }
        var candidates: [QueueEntry] = []
        for id in artists.prefix(2) {
            guard !Task.isCancelled, discoveryID == request, PageSession.generation() == session else { return }
            if let page = try? await InnertubeDetail.shared.browseArtist(browseId: id) {
                candidates += page.songs.prefix(40).map { $0.asEntry(fallbackArt: page.thumbnailUrl) }
            }
        }
        guard !Task.isCancelled, discoveryID == request, PageSession.generation() == session else { return }
        if let explore = try? await InnertubeFeed.shared.explore() {
            candidates += Self.tracks(from: explore.shelves.flatMap(\.items))
        }
        guard !Task.isCancelled, discoveryID == request, PageSession.generation() == session else { return }
        var seen: Set<String> = []
        let valid = candidates.filter { !$0.isVideo && HomeMixBuilder.isYouTubeID($0.id) &&
            seen.insert($0.id).inserted }
        // Eine fehlgeschlagene Anfrage leert den bisherigen Vorrat nicht.
        if !valid.isEmpty { extraTracks = Array(valid.prefix(120)) }
    }

    private static func tracks(from cards: [ShelfCard]) -> [QueueEntry] {
        cards.compactMap { card in
            guard let id = card.videoId, !card.isVideo, HomeMixBuilder.isYouTubeID(id) else { return nil }
            return .youtube(videoId: id, title: card.title, artist: card.subtitle ?? "", thumbnailUrl: card.thumbnailUrl)
        }
    }

    func advanceMix() { mixRotation = (mixRotation + 1) % 1_000_000 }

    func clear() {
        requestID = UUID(); discoveryID = UUID(); pins = []; history = []; feedTracks = []; collections = []; pinsLoading = false; mixRotation = 0
        taste = .init(); extraTracks = []; recentHistory = []; tasteSession = nil; learnedAt = nil
    }

    func seedHistory(excluding videos: Set<String> = []) {
        let summary: [QueueEntry] = ListeningStore.shared.summary(includeGenres: false).songs
            .filter { HomeMixBuilder.isYouTubeID($0.id) && !videos.contains($0.id) }
            .sorted { ($0.last ?? 0) > ($1.last ?? 0) }
            .prefix(100).map {
                .youtube(videoId: $0.id, title: $0.title, artist: $0.artist,
                    thumbnailUrl: $0.art, albumName: $0.album, artistId: $0.artistId, albumId: $0.albumId)
            }
        // Metadaten aus Replay (inkl. Künstler-ID) behalten, die restlichen
        // gehörten Titel aus dem Abspielprotokoll ergänzen.
        let details = Dictionary(summary.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen: Set<String> = []
        history = Array((recentHistory.map { details[$0.id] ?? $0 } + summary)
            .filter { !videos.contains($0.id) && seen.insert($0.id).inserted }.prefix(100))
    }

    func refresh(shelves: [FeedShelf], session: Int64?) async {
        guard session == PageSession.generation() else { clear(); return }
        let request = UUID(); requestID = request
        let cards = shelves.flatMap(\.items)
        feedTracks = Self.tracks(from: cards)
        await learnTaste(session: session, request: request)
        guard !Task.isCancelled, requestID == request, session == PageSession.generation() else { return }
        var collectionIDs: Set<String> = []
        collections = cards.filter { $0.supportsCollectionPeek && collectionIDs.insert($0.id).inserted }
        let videos = Set(cards.filter(\.isVideo).compactMap(\.videoId))
        seedHistory(excluding: videos)
        let ids = Array(PlaylistPinning.pinnedIds().prefix(2))
        pins = ids.map { id in
            cards.first { $0.browseId == id || $0.browseId == "VL\(id)" }
                ?? ShelfCard(title: "Angeheftete Playlist", browseId: id)
        }
        pinsLoading = !ids.isEmpty
        defer { if requestID == request { pinsLoading = false } }
        for (index, id) in ids.enumerated() {
            guard !Task.isCancelled, requestID == request, session == PageSession.generation() else { return }
            if pins[index].thumbnailUrl != nil { continue }
            do {
                let page: DetailPageModel
                if !NetworkQuality.shared.connected,
                   let offline = DetailPageModel.downloadedCopy(browseId: id, from: DownloadStore.shared) {
                    page = offline
                } else { page = try await InnertubeDetail.shared.browse(browseId: id) }
                guard !Task.isCancelled, requestID == request, session == PageSession.generation(), pins.indices.contains(index) else { return }
                pins[index] = ShelfCard(title: page.title, subtitle: page.subtitle, thumbnailUrl: page.thumbnailUrl, browseId: id)
            } catch {
                // Der echte Pin bleibt auch ohne erreichbare Metadaten bedienbar.
            }
        }
    }
}
