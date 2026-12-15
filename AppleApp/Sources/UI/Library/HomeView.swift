import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import RedBitShared
import UniformTypeIdentifiers

/// Home tab — upstream's "Play" tab: signed out it leads with the sign-in
/// banner over the anonymous home feed (FEmusic_home + new releases),
/// skeleton while loading, retry on error. Local music lives in Library.
struct HomeView: View {
    @AppStorage(HomeMemories.hiddenKey) private var hideMemories = false
    @AppStorage(HomeMemories.hideNewReleasesKey) private var hideNewReleases = false
    @AppStorage(HomeMemories.focusCalmKey) private var focusCalm = false
    @AppStorage(HomeMemories.personalFirstKey) private var personalFirst = false
    @Bindable var feed: FeedLoader
    @Environment(PlaybackController.self) private var controller
    @Environment(AuthController.self) private var auth
    @Environment(ToastCenter.self) private var toast
    /// An externally owned scroll position, when the caller survives the view:
    /// the Mac sidebar recreates this view on every row switch, and the feed
    /// is a singleton while the reader's place in it was not (upstream hoists
    /// `homeListState` outside its tab switch for the same reason).
    var scrollPosition: Binding<ScrollPosition>? = nil
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("hide_recents") private var hideRecents = false
    @AppStorage("hide_home_videos") private var hideHomeVideos = false
    @AppStorage("redbit.home.media_filter") private var mediaFilterRaw = HomeMediaFilter.all.rawValue
    @AppStorage("redbit.home.mix_mood") private var mixMoodRaw = HomeMixMood.balanced.rawValue
    @State private var discovery = HomeDiscoveryModel()
    @State private var musicPreferences = HomeMusicPreferences()
    @State private var musicEstimates: [String: HomeMusicTags] = [:]
    @State private var filterPartition: String?
    @State private var musicFilterPresented = false
    @State private var scanningMusic = false
    @State private var scanRequest = UUID()

    private struct MusicScanKey: Hashable {
        let partition: String?
        let ids: [String]
        let enabled: Bool
    }
    private var musicPreferenceBinding: Binding<HomeMusicPreferences> {
        let partition = filterPartition
        return Binding(get: { musicPreferences }, set: { value in
            guard let partition, partition == filterPartition, partition == PageSession.capture().partition else { return }
            musicPreferences = value
            persistMusicPreferences(value)
        })
    }
    private var musicFilter: HomeMusicFilter { musicPreferences.filter }
    private func musicIncludes(_ id: String) -> Bool {
        musicFilter.includes(musicPreferences.tags(for: id, estimates: musicEstimates))
    }
    private func preferencesKey(_ partition: String) -> String { "redbit.home.music_filter.v1." + partition }
    private func restoreMusicPreferences() {
        musicFilterPresented = false
        scanRequest = UUID(); scanningMusic = false; musicEstimates = [:]
        let partition = PageSession.capture().partition
        filterPartition = partition
        musicPreferences = HomeMusicPreferences.load(UserDefaults.standard.data(forKey: preferencesKey(partition)))
    }
    private func persistMusicPreferences(_ value: HomeMusicPreferences) {
        guard let partition = filterPartition, partition == PageSession.capture().partition else { return }
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: preferencesKey(partition))
        }
    }
    private func musicCandidates(_ shelves: [FeedShelf]) -> [QueueEntry] {
        let feedEntries = shelves.flatMap(\.items).compactMap { card -> QueueEntry? in
            guard let id = card.videoId, HomeMixBuilder.isYouTubeID(id) else { return nil }
            return .youtube(videoId: id, title: card.title, artist: card.subtitle ?? "", thumbnailUrl: card.thumbnailUrl, isVideo: card.isVideo)
        }
        var seen: Set<String> = []
        return Array((discovery.history + discovery.recommendationTracks + feedEntries)
            .filter { seen.insert($0.id).inserted }.prefix(250))
    }
    private func estimateMusic(_ candidates: [QueueEntry]) async {
        let generation = PageSession.generation()
        let request = UUID(); scanRequest = request; scanningMusic = true
        let worker = Task.detached(priority: .utility) {
            var values: [String: HomeMusicTags] = [:]
            for entry in candidates {
                if Task.isCancelled { break }
                var tags = HomeMusicTags()
                if let sample = OfflineLyricsStore.shared.cachedTextForLanguage(id: entry.id) {
                    if let language = HomeMusicLanguage.fromLyrics(sample) { tags.languages.insert(language) }
                }
                if ArtistFacts.genresEnabled {
                    tags.genres = HomeMusicGenre.fromArtistTags(await ArtistFacts.shared.genresFor(entry.artist))
                }
                if !tags.languages.isEmpty || !tags.genres.isEmpty { values[entry.id] = tags }
            }
            return values
        }
        let estimates = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard scanRequest == request, PageSession.generation() == generation else { return }
        scanningMusic = false
        guard !Task.isCancelled else { return }
        musicEstimates = estimates
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Regale, die schon hereingeglitten sind. Ein Regal, das beim Scrollen neu
    /// aufgebaut wird, erscheint dann sofort statt erneut zu gleiten.
    @State private var arrivedShelves: Set<String> = []
    /// Farbe des laufenden Covers für den Schimmer oben auf der Startseite.
    @State private var nowPlayingAccent: Color?

    private var mediaFilter: HomeMediaFilter { HomeMediaFilter(rawValue: mediaFilterRaw) ?? .all }
    private var mixMood: Binding<HomeMixMood> {
        Binding(get: { HomeMixMood(rawValue: mixMoodRaw) ?? .balanced }, set: { mixMoodRaw = $0.rawValue })
    }

    /// Aus den eigenen Hördaten: Erinnerungen und neue Veröffentlichungen.
    /// Ausblendbar und wahlweise über dem Tagesmix (Einstellungen → Darstellung).
    @ViewBuilder
    private var personalRows: some View {
        if !hideMemories && !focusCalm {
            HomeMemoriesSection()
        }
        if !hideNewReleases && !focusCalm {
            NewFromYourArtistsShelf()
        }
    }

    var body: some View {
        PageStack {
            content
                // Ein leichter Schimmer in der Farbe des laufenden Covers hinter
                // dem Seitenkopf; ohne Titel bleibt die Seite neutral.
                .background(alignment: .top) {
                    LinearGradient(
                        colors: [(nowPlayingAccent ?? .clear).opacity(0.28), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 360)
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: nowPlayingAccent)
                }
                .task(id: controller.current?.id) {
                    let entry = controller.current
                    guard let entry else { nowPlayingAccent = nil; return }
                    let accent = await ArtworkPalette.accent(
                        data: entry.artworkData, url: entry.thumbnailUrl, seed: entry.id.hashValue)
                    guard !Task.isCancelled else { return }
                    nowPlayingAccent = accent
                }
                .navigationTitle("Listen Now")
                #if os(iOS)
                .toolbarBackground(.visible, for: .navigationBar)
                #endif
                .toolbar {
                    #if os(iOS)
                    // Upstream FrostedTopBar's root-page leading RedBit logo.
                    TopBarLeadingItems()
                    ToolbarItem(placement: .topBarTrailing) { TopBarAccountButton() }
                    #endif
                }
                .refreshable { await refreshRecommendations() }
                // Zurück in die App: Ist der Feed älter als FeedLoader.freshness,
                // kommen frische Empfehlungen und Neuheiten statt der alten.
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active else { return }
                    Task { await loadFeed(force: false) }
                }
                .task(id: auth.sessionEpoch) {
                    restoreMusicPreferences()
                    discovery.clear(); discovery.seedHistory()
                    await loadFeed(force: false)
                    if case .failed = feed.phase {
                        await discovery.refresh(shelves: [], session: PageSession.generation())
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: PlaylistPinning.didChange)) { _ in
                    if case .loaded(let shelves) = feed.phase {
                        Task { await discovery.refresh(shelves: shelves, session: feed.sessionGeneration) }
                    }
                }
                .onChange(of: NetworkQuality.shared.pathChanges) { oldValue, newValue in
                    guard newValue != oldValue, NetworkQuality.shared.connected else { return }
                    if case .failed = feed.phase {
                        Task { await loadFeed(force: true) }
                    }
                }
                .onAppear {
                    // Upstream's onHomeShown refetches only when a play has
                    // been registered since the feed was fetched
                    // (MainViewModel.kt:1478-1494): re-fetching otherwise
                    // would rearrange the page under whoever is reading it,
                    // and a NavigationStack root's onAppear fires on every
                    // pop back as well. "A play since" reads here as "the
                    // current track is not the one the feed loaded under".
                    if case .loaded = feed.phase,
                       feed.loadedDuringTrackId != controller.current?.id {
                        Task { await loadFeed(force: true) }
                    }
                }
                .onChange(of: feed.refreshError) { _, message in
                    // A refresh that failed over content leaves the content
                    // up, as upstream does — but silently. The toast is the
                    // difference between "nothing happened" and "this feed is
                    // from this morning".
                    if let message { toast.show(message) }
                }
        }
    }

    /// Every Home load goes through here so the loader knows what was playing
    /// when it finished — the staleness mark the onAppear check reads.
    private func loadFeed(force: Bool) async {
        await feed.load(force: force, epoch: auth.sessionEpoch)
        feed.noteLoaded(duringTrackId: controller.current?.id)
    }

    /// Nur beim bewussten Aktualisieren: Auswahl rotieren und bei kleinem
    /// Kandidatenpool höchstens zwei weitere vorhandene Feed-Seiten laden.
    /// Keine neuen Dienste, kein Eingriff in Wiedergabe oder Layout.
    private func refreshRecommendations() async {
        let generation = PageSession.generation()
        let epoch = auth.sessionEpoch
        let mood = focusCalm ? HomeMixMood.familiar : (HomeMixMood(rawValue: mixMoodRaw) ?? .balanced)
        discovery.rememberMix(HomeMixBuilder.build(history: discovery.history, feed: discovery.recommendationTracks,
            mood: mood, date: .now, rotation: discovery.mixRotation, taste: discovery.taste)
            .filter { musicIncludes($0.id) }, session: generation)
        await loadFeed(force: true)
        guard !Task.isCancelled, PageSession.generation() == generation, auth.sessionEpoch == epoch else { return }
        discovery.seedHistory()
        discovery.advanceMix()
        for _ in 0..<2 {
            guard !Task.isCancelled, PageSession.generation() == generation,
                  auth.sessionEpoch == epoch, feed.sessionGeneration == generation,
                  feed.refreshError == nil, feed.canLoadMore,
                  case .loaded(let shelves) = feed.phase else { break }
            let heard = Set(discovery.history.map(\.id))
            let candidates = Set(shelves.flatMap(\.items).compactMap { card -> String? in
                guard !card.isVideo, let id = card.videoId,
                      HomeMixBuilder.isYouTubeID(id), !heard.contains(id) else { return nil }
                return id
            })
            guard candidates.count < 48 else { break }
            await feed.loadMore()
        }
        guard !Task.isCancelled, PageSession.generation() == generation, auth.sessionEpoch == epoch else { return }
        await discovery.discoverMore(session: generation)
    }

    @ViewBuilder
    private var content: some View {
        switch feed.phase {
        case .loading:
            homeScroll(shelves: [], loading: true)
        case .failed(let message):
            homeScroll(shelves: [], failure: message)
        case .loaded(let shelves):
            homeScroll(shelves: shelves)
                .task(id: shelves.hashValue) {
                    await discovery.refresh(shelves: shelves, session: feed.sessionGeneration)
                }
        }
    }

    private func filtered(_ shelves: [FeedShelf]) -> [FeedShelf] {
        shelves.compactMap { shelf in
            if hideRecents && isRecentsShelf(shelf) { return nil }
            let cards = shelf.items.filter { card in
                (!(hideHomeVideos || focusCalm) || !card.isVideo) && mediaFilter.includes(video: card.isVideo)
                    && (!musicFilter.isActive || (card.videoId != nil && musicIncludes(card.id)))
            }
            return cards.isEmpty ? nil : FeedShelf(title: shelf.title, items: cards, subtitle: shelf.subtitle)
        }
    }

    private func homeScroll(shelves: [FeedShelf], loading: Bool = false, failure: String? = nil) -> some View {
        let visible = filtered(shelves)
        let candidates = musicCandidates(shelves)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                HStack(spacing: 10) {
                    Picker("Inhalt", selection: $mediaFilterRaw) {
                        ForEach(HomeMediaFilter.allCases) { Text(LocalizedStringKey($0.title)).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("red.home.filter")
                    HomeMusicFilterButton(active: musicFilter.isActive) { musicFilterPresented = true }
                }
                if musicFilter.isActive {
                    Text(musicFilter.summary).font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("home.music.activeSummary")
                    Text("Nur zugeordnete Titel. Deine aktuelle Wiedergabe bleibt unverändert.")
                        .font(.caption).foregroundStyle(.secondary)
                    if scanningMusic { ProgressView("Musikdaten prüfen …") }
                }
                if !auth.signedIn { SignInBanner { auth.loginPresented = true } }
                if mediaFilter != .videos {
                    if personalFirst && !musicFilter.isActive { personalRows }
                    TimelineView(.periodic(from: .now, by: 60)) { timeline in
                        let mood = focusCalm ? HomeMixMood.familiar : (HomeMixMood(rawValue: mixMoodRaw) ?? .balanced)
                        let title = HomeDayPart.at(timeline.date).title
                        let entries = HomeMixBuilder.build(history: discovery.history.filter { musicIncludes($0.id) },
                            feed: discovery.recommendationTracks.filter { musicIncludes($0.id) }, mood: mood, date: timeline.date, rotation: discovery.mixRotation, taste: discovery.taste)
                        VStack(alignment: .leading, spacing: 26) {
                            if !musicFilter.isActive { HomeDiscoveryDashboard(model: discovery, mix: entries, mixTitle: title) }
                            HomeDayMixSection(entries: entries, title: title, mood: mixMood)
                        }
                    }
                    if !personalFirst && !musicFilter.isActive { personalRows }
                }
                if loading {
                    // Platzhalter in Regalform statt Drehscheibe: Die Seite
                    // springt nicht, wenn die echten Regale ankommen.
                    HomeShelfSkeleton()
                } else if let failure {
                    EmptyStateView(icon: Image(.bchMusicNote), title: "Your feed couldn't load", subtitle: failure,
                        buttonTitle: "Retry") { Task { await loadFeed(force: true) } }
                } else if visible.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(mediaFilter == .videos && hideHomeVideos ? "Videos sind in deinen Einstellungen ausgeblendet."
                            : (musicFilter.isActive ? "Keine passend zugeordneten Titel. Öffne den Musikfilter, um Titel zuzuordnen." : "Für diesen Filter sind noch keine Inhalte geladen."))
                            .font(.subheadline).foregroundStyle(.secondary)
                        if feed.canLoadMore, !(mediaFilter == .videos && hideHomeVideos) {
                            Button("Weitere Inhalte laden") { Task { await feed.loadMore() } }
                                .frame(minHeight: 44).disabled(feed.loadingMore)
                        }
                    }
                }
                ForEach(Array(visible.enumerated()), id: \.element.id) { index, shelf in
                    Group {
                        if index == 0, isRecentsShelf(shelf) { RecentShelf(shelf: shelf) }
                        else {
                            // Nur das erste Album-Regal wird zum Plattenregal; alle
                            // weiteren bleiben schlanke Kartenreihen.
                            ShelfCarousel(shelf: shelf, preferTrack: true,
                                records: shelf.id == firstRecordsShelfID(in: visible))
                        }
                    }
                    .onAppear {
                        if !musicFilter.isActive, shelf.id == visible.last?.id { Task { await feed.loadMore() } }
                    }
                    .modifier(ShelfArrival(index: index,
                                           alreadyShown: arrivedShelves.contains(shelf.id),
                                           reduceMotion: reduceMotion) {
                        arrivedShelves.insert(shelf.id)
                    })
                }
                if feed.loadingMore { ProgressView().frame(maxWidth: .infinity, minHeight: 44) }
                if !visible.isEmpty, feed.canLoadMore {
                    Button("Weitere Inhalte laden") { Task { await feed.loadMore() } }
                        .frame(maxWidth: .infinity, minHeight: 44).disabled(feed.loadingMore)
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 20)
        }
        .sheet(isPresented: $musicFilterPresented) {
            HomeMusicFilterSheet(preferences: musicPreferenceBinding, tracks: candidates, estimates: musicEstimates, scanning: scanningMusic)
        }
        .task(id: MusicScanKey(partition: filterPartition, ids: candidates.map(\.id),
                               enabled: musicFilterPresented || musicFilter.isActive)) {
            guard filterPartition != nil, musicFilterPresented || musicFilter.isActive else { return }
            await estimateMusic(candidates)
        }
        .modifier(ExternalScrollPosition(position: scrollPosition))
        #if os(iOS)
        .modifier(DockScrollDirectionObserver())
        #endif
        .task(id: "\(mediaFilterRaw)-\(hideHomeVideos)-\(focusCalm)-\(hideRecents)-\(feed.canLoadMore)") {
            // Bei einem leeren Filter begrenzt vorblättern; weitere Seiten
            // bleiben bewusst über den sichtbaren Ladebutton erreichbar.
            for _ in 0..<3 {
                guard !musicFilter.isActive, !Task.isCancelled, !(mediaFilter == .videos && hideHomeVideos), case .loaded(let current) = feed.phase,
                      filtered(current).isEmpty, feed.canLoadMore, !feed.loadingMore else { return }
                await feed.loadMore()
            }
        }
    }

    /// Upstream's `RECENTS_TITLE` — the first shelf is a recents rail when the
    /// service titles it so, matched case-insensitively like upstream.
    private func isRecentsShelf(_ shelf: FeedShelf) -> Bool {
        let title = shelf.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Accept the earlier Apple bridge title as well as upstream's canonical
        // "Recents" so the feed keeps the four-row treatment.
        return title == "recents" || title == "recently played"
    }

    /// Das erste Regal mit Alben (Browse-IDs „MPRE…“) bekommt das Plattenregal.
    private func firstRecordsShelfID(in shelves: [FeedShelf]) -> FeedShelf.ID? {
        shelves.first { shelf in
            !isRecentsShelf(shelf) && shelf.items.contains { $0.browseId?.hasPrefix("MPRE") == true }
        }?.id
    }
}

/// Regale gleiten beim ersten Erscheinen gestaffelt von unten herein: jedes
/// 60 ms nach dem vorigen, ab dem sechsten ohne weitere Verzögerung, damit
/// Nachladen beim Scrollen nicht wartet. Unter Reduce Motion sofort sichtbar.
private struct ShelfArrival: ViewModifier {
    let index: Int
    let alreadyShown: Bool
    let reduceMotion: Bool
    let markShown: () -> Void
    @State private var shown = false

    func body(content: Content) -> some View {
        let visible: Bool = alreadyShown || shown || reduceMotion
        content
            .opacity(visible ? 1 : 0)
            .offset(y: visible ? 0 : 22)
            .onAppear {
                guard !alreadyShown, !reduceMotion, !shown else { return }
                let delay: Double = Double(min(index, 5)) * 0.06
                withAnimation(.spring(response: 0.5, dampingFraction: 0.86).delay(delay)) {
                    shown = true
                }
                // Erst nach der Bewegung merken: sonst wäre das Regal sofort sichtbar
                // und die Animation fiele aus.
                DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.6) { markShown() }
            }
    }
}

private enum RecentShelfLayout {
    static let columnSpacing: CGFloat = 12

    static func columnWidth(viewportWidth: CGFloat) -> CGFloat {
        min(viewportWidth * 0.88, 400)
    }

    static func placeholderCount(availableWidth: CGFloat, itemWidth: CGFloat, spacing: CGFloat) -> Int {
        max(1, Int(ceil((availableWidth + spacing) / (itemWidth + spacing))))
    }
}

/// Upstream's `RecentShelf`: the first Home shelf when titled "Recents".
/// LIST mode is a horizontal rail of two columns × four track rows;
/// GRID mode is the ordinary card carousel. The choice persists in
/// `home_recents_view_type` like upstream's `homeRecentsViewType`.
struct RecentShelf: View {
    let shelf: FeedShelf
    @Environment(PlaybackController.self) private var controller

    /// LIST or GRID, persisted. Read off `PlatformSettings` rather than
    /// `@AppStorage` so the value is the same store the Android side reads.
    @State private var viewType: String = PlatformSettings.shared.getString(
        key: "home_recents_view_type", default: "LIST"
    )
    /// The grid row's own width, measured — the hero tile's height hangs off
    /// it, and a GeometryReader cannot supply that: its ideal height is ten
    /// points, and the heroes drew straight through the shelf below.
    @State private var gridWidth: CGFloat = 0

    private var isList: Bool { viewType.uppercased() == "LIST" }

    /// Upstream's hero width: 70% of the row, capped at 320.
    private var heroSide: CGFloat {
        guard gridWidth > 0 else { return 240 }
        return min(gridWidth * 0.70, 320)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Recents").font(.title2.weight(.bold)).lineLimit(1)
                    if let subtitle = shelf.subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Menu {
                    Button("Liste", systemImage: "list.bullet") { selectView("LIST") }
                    Button("Raster", systemImage: "square.grid.2x2") { selectView("GRID") }
                    Button("Depth Ribbon", systemImage: "square.stack.3d.up") { selectView("RIBBON") }
                } label: {
                    Image(systemName: viewType == "RIBBON" ? "square.stack.3d.up" : "square.grid.2x2")
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel("Ansicht auswählen")
            }
            if isList {
                GeometryReader { geometry in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(Array(shelf.items.chunked(4).enumerated()), id: \.offset) { _, column in
                                VStack(spacing: 0) {
                                    ForEach(column) { card in
                                        RecentTrackRow(card: card)
                                    }
                                }
                                // Upstream's trackColumnWidth is 88% of the
                                // viewport, capped at 400 points.
                                .frame(width: RecentShelfLayout.columnWidth(viewportWidth: geometry.size.width), alignment: .leading)
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 2)
                    }
                }
                .frame(height: 4 * 56 + 4)
                .padding(.horizontal, -24)
            } else if viewType == "RIBBON" {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 6) {
                        ForEach(shelf.items) { card in
                            HeroCard(card: card, preferTrack: true, side: 184)
                                .modifier(RecentRibbonTransform())
                        }
                    }
                    .padding(.vertical, 18)
                }
                .frame(height: 242)
            } else {
                // Upstream's Recents GRID mode is the hero treatment: the
                // same 0.92-ratio scrim-caption tiles as Home's first shelf.
                // The row's height is the tile's height, nothing extra — the
                // caption is inside the tile.
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(shelf.items) { card in
                            HeroCard(card: card, preferTrack: true, side: heroSide)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(height: heroSide * 0.92 + 4)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
            }
        }
    }
    private func selectView(_ type: String) {
        viewType = type
        PlatformSettings.shared.putString(key: "home_recents_view_type", value: type)
    }

}

/// One recent track: 48pt sleeve, title/artist, overflow menu. Matches
/// upstream's `RecentTrackRow` (artwork + two lines + more button), with the
/// now-playing accent the other shelf cards carry.
private struct RecentTrackRow: View {
    let card: ShelfCard
    @Environment(PlaybackController.self) private var controller

    /// Whether this row is the track loaded in the player right now.
    private var isCurrentTrack: Bool {
        guard let videoId = card.videoId, !videoId.isEmpty else { return false }
        return controller.current?.id == videoId
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                if let videoId = card.videoId, !videoId.isEmpty {
                    controller.playRadio(QueueEntry.youtube(
                        videoId: videoId, title: card.title, artist: card.subtitle ?? "",
                        thumbnailUrl: card.thumbnailUrl
                    ), context: "Recents")
                }
            } label: {
                HStack(spacing: 12) {
                    ArtworkView(url: card.thumbnailUrl, data: nil, side: 48)
                        .clipShape(.rect(cornerRadius: 7, style: .continuous))
                        .modifier(NowPlayingCardAccent(
                            isCurrent: isCurrentTrack,
                            isPlaying: controller.isPlaying
                        ))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(card.title)
                            .font(.body.weight(.medium))
                            .foregroundStyle(isCurrentTrack ? Theme.accent : .primary)
                            .lineLimit(1)
                        if let subtitle = card.subtitle, !subtitle.isEmpty {
                            Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .shelfCardContextMenu(card)

            Menu { ShelfCardActionButtons(card: card) } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            #if os(macOS)
            // Without this the Mac draws a boxed pop-up button with a chevron.
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            #endif
            .tint(.gray)
            .accessibilityLabel("More actions for \(card.title)")
        }
        .padding(.vertical, 4)
    }
}

private extension Array {
    /// Splits into consecutive runs of `size`, like Kotlin's `chunked`.
    func chunked(_ size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        var out: [[Element]] = []
        var index = startIndex
        while index < endIndex {
            let end = self.index(index, offsetBy: size, limitedBy: endIndex) ?? endIndex
            out.append(Array(self[index..<end]))
            index = end
        }
        return out
    }
}


private struct RecentRibbonTransform: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content.scrollTransition(.interactive, axis: .horizontal) { view, phase in
                view
                    .rotation3DEffect(.degrees(Double(phase.value) * -30), axis: (0, 1, 0), perspective: 0.75)
                    .rotationEffect(.degrees(Double(phase.value) * 5))
                    .offset(y: abs(phase.value) * 24)
                    .scaleEffect(1 - abs(phase.value) * 0.14)
                    .opacity(1 - abs(phase.value) * 0.25)
            }
        }
    }
}

/// Graue Platzhalter-Regale, solange der Feed lädt. Pulsieren leicht;
/// unter „Bewegung reduzieren“ stehen sie still.
struct HomeShelfSkeleton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 10) {
                    RoundedRectangle(cornerRadius: 5).frame(width: 150, height: 18)
                    RoundedRectangle(cornerRadius: 4).frame(width: 96, height: 12).opacity(0.6)
                    HStack(spacing: 14) {
                        ForEach(0..<3, id: \.self) { _ in
                            VStack(alignment: .leading, spacing: 6) {
                                RoundedRectangle(cornerRadius: 12)
                                    .frame(width: Theme.Metrics.shelfCard, height: Theme.Metrics.shelfCard)
                                RoundedRectangle(cornerRadius: 4).frame(width: 110, height: 12)
                                RoundedRectangle(cornerRadius: 4).frame(width: 70, height: 10).opacity(0.6)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .clipped()
                }
            }
        }
        .foregroundStyle(Color.primary.opacity(dim ? 0.06 : 0.11))
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { dim = true }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Dein Feed wird geladen …"))
    }
}
