import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Consistent pointer feedback for cards across the Mac library and feeds.
struct MacCardHoverLift: ViewModifier {
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .onHover { hovering = $0 }
            .scaleEffect(hovering && !reduceMotion ? 1.03 : 1)
            .shadow(color: .black.opacity(hovering ? 0.20 : 0), radius: hovering ? 12 : 0, y: hovering ? 5 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
        #else
        content
        #endif
    }
}

/// Loads one Home/Explore feed off the shared bridge, including signed-in
/// continuation paging (upstream `moreHome`).
@MainActor @Observable
final class FeedLoader {
    enum Source { case home, explore }
    enum Phase { case loading, loaded([FeedShelf]), failed(String) }
    static let home = FeedLoader(.home)
    static let explore = FeedLoader(.explore)
    private(set) var phase: Phase = .loading
    private(set) var loadingMore = false
    private(set) var refreshError: String?
    /// The track that was playing when this feed last finished loading, kept
    /// by the view that owns the controller. Upstream's `homeStale`: a play
    /// registered since the fetch means the page may be out of date — and
    /// nothing else does, because re-fetching otherwise would rearrange the
    /// page under whoever is reading it.
    private(set) var loadedDuringTrackId: String?
    private var continuation: String?
    var canLoadMore: Bool { loadTask == nil && continuation?.isEmpty == false }
    var sessionGeneration: Int64? { context?.generation }
    private var loadedEpoch: Int?
    /// Zeitpunkt der letzten vollständigen Antwort. Die App läuft durch die
    /// Wiedergabe oft tagelang im Hintergrund weiter; ohne Ablauf blieben
    /// Empfehlungen und Neuheiten bis zum manuellen Aktualisieren alt.
    private var loadedAt: Date?
    /// Nach dieser Zeit lädt ein normaler Aufruf (Erscheinen, App aktiv) neu.
    static let freshness: TimeInterval = 30 * 60
    private var context: PageContext?
    private var loadTask: Task<Void, Never>?
    private var requestID = UUID()
    private var pagingRequestID: UUID?
    private let source: Source
    private var pageName: String { source == .home ? "home" : "explore" }

    init(_ source: Source) { self.source = source }
    func load() async { await load(force: true, epoch: loadedEpoch) }

    /// Records what was playing when a load finished; see [loadedDuringTrackId].
    func noteLoaded(duringTrackId: String?) {
        loadedDuringTrackId = duringTrackId
    }

    func load(force: Bool, epoch: Int?) async {
        let current = PageSession.capture()
        if let loadTask, context == current { await loadTask.value; return }
        let stale = loadedAt.map { Date().timeIntervalSince($0) > Self.freshness } ?? false
        if !force, !stale, context == current, loadedEpoch == epoch, case .loaded = phase { return }
        if context != current {
            loadTask?.cancel(); loadTask = nil
            phase = .loading; continuation = nil
        }
        context = current
        let id = UUID(); requestID = id
        pagingRequestID = nil; loadingMore = false
        let task = Task { await self.fetch(epoch: epoch, context: current, id: id) }
        loadTask = task
        await task.value
        if requestID == id { loadTask = nil }
    }

    private func fetch(epoch: Int?, context: PageContext, id: UUID) async {
        let probe = AppTestEvents.begin(.homeFeed)
        refreshError = nil
        continuation = nil
        do {
            let started = ContinuousClock.now
            var first = true
            for try await result in InnertubeFeed.shared.progressive(home: source == .home) {
                guard requestID == id, PageSession.generation() == context.generation, !Task.isCancelled else { return }
                if !result.shelves.isEmpty {
                    phase = .loaded(result.shelves)
                    Task { await LaunchReadiness.shared.contentAppeared() }
                    if first {
                        PlaybackDebugLog.shared.record("\(pageName) first content: \(started.duration(to: .now))")
                        first = false
                    }
                }
                continuation = result.continuation
                loadedEpoch = epoch

            }
            guard requestID == id, PageSession.generation() == context.generation, !Task.isCancelled else { return }
            loadedEpoch = epoch
            loadedAt = Date()
            if first { phase = .loaded([]) }
            AppTestEvents.finish(probe, .success, first ? .emptyResponse : .responseReceived)
        } catch {
            guard requestID == id, PageSession.generation() == context.generation, !Task.isCancelled else { return }
            continuation = nil
            AppTestEvents.finish(probe, .failure, .requestFailed)
            // A refused session is not a load failure the reader can retry: say
            // so once, and let the auth state (and every screen) follow.
            AuthController.reportIfSessionExpired(error)
            if case .loaded = phase { refreshError = UserFacingRequestError.message(error) }
            else { phase = .failed(UserFacingRequestError.message(error)) }
        }
    }

    func loadMore() async {
        guard loadTask == nil, let context, PageSession.generation() == context.generation,
              let token = continuation, !token.isEmpty, !loadingMore else { return }
        let id = requestID
        let pageID = UUID(); pagingRequestID = pageID
        let probe = AppTestEvents.begin(.feedPaging)
        loadingMore = true; refreshError = nil
        defer {
            if pagingRequestID == pageID { pagingRequestID = nil; loadingMore = false }
        }
        do {
            let result = source == .home ? try await InnertubeFeed.shared.moreHome(token: token)
                : try await InnertubeFeed.shared.moreExplore(token: token)
            guard requestID == id, PageSession.generation() == context.generation, !Task.isCancelled else { return }
            continuation = result.continuation
            if case .loaded(let existing) = phase {
                phase = .loaded(FeedShelfMerge.append(result.shelves, to: existing))
                AppTestEvents.finish(probe, .success, .responseReceived)
            }
        } catch {
            guard requestID == id, PageSession.generation() == context.generation, !Task.isCancelled else { return }
            AuthController.reportIfSessionExpired(error)
            refreshError = UserFacingRequestError.message(error)
            AppTestEvents.finish(probe, .failure, .requestFailed)
        }
    }
}

/// Shared shelf heading: bold headline over a subtitle, with an optional
/// "Show all" chevron link. One shape for Home, Explore and Library so the
/// headings line up across tabs. `onShowAll` is only ever set on Library,
/// whose rows stop at five cards rather than running the shelf's whole
/// length — Home and Explore never pass it.
struct FeedSectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var onShowAll: (() -> Void)? = nil
    /// Redaktioneller Stil der Künstlerseite: zentrierte Serifenschrift kursiv
    /// mit „SEE ALL“-Kapsel unter dem Titel.
    var editorial = false
    @Environment(\.locale) private var locale

    /// Titel kommen von YouTube Music auf Englisch. Bekannte Regalnamen
    /// erscheinen bei deutscher App-Sprache übersetzt; alles andere bleibt.
    private var shownTitle: String { ShelfTitleTranslation.translate(title, locale: locale) }
    private var shownSubtitle: String? { subtitle.map { ShelfTitleTranslation.translate($0, locale: locale) } }

    var body: some View {
        if editorial {
            editorialBody
        } else {
            standardBody
        }
    }

    private var editorialBody: some View {
        VStack(spacing: 8) {
            Text(shownTitle)
                .font(.custom("SnellRoundhand", size: 34, relativeTo: .largeTitle))
                .multilineTextAlignment(.center)
                .lineLimit(2)
            if let subtitle = shownSubtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let onShowAll {
                Button(action: onShowAll) {
                    HStack(spacing: 4) {
                        Text("Show all")
                            .textCase(.uppercase)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.8)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(.thinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.18)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show all \(shownTitle)")
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var standardBody: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(shownTitle)
                    .font(.headline)
                    .lineLimit(2)
                if let subtitle = shownSubtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let onShowAll {
                Button(action: onShowAll) {
                    HStack(spacing: 2) {
                        Text("Show all")
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                    }
                    .font(.callout)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .accessibilityLabel("Show all \(shownTitle)")
            }
        }
    }
}

/// Upstream's shelf carousel: bold heading over a horizontal run of cards.
/// Cards are tappable — a track card plays immediately, an album/playlist/artist
/// card navigates to its detail page (spec parity with upstream's two-row cards).
struct ShelfCarousel: View {
    let shelf: FeedShelf
    /// The cards to draw, when the caller has already taken some of them for
    /// itself — a promoted "latest release" leaves the rest of its shelf here.
    var items: [ShelfCard]? = nil
    /// Flips which end of a card that has *both* ids wins. See
    /// [ShelfCardView] for why the two orders are not interchangeable.
    var preferTrack: Bool = false
    var onShowAll: (() -> Void)? = nil
    /// The side padding of the page the shelf sits in; see [ShelfScroller].
    var inset: CGFloat = 24
    /// Karussell-Stil der Künstlerseite: kippende Karten, redaktionelle Überschrift
    /// und Seitenpunkte. Aus, wo ein Regal keine Schiene sein soll.
    var rail = false
    var records = false
    @Environment(PlaybackController.self) private var controller
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var activeDot = 0
    /// The shelf's own width, measured: an inspector or a split view narrows it
    /// without changing the window.
    @State private var width: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            FeedSectionHeader(title: shelf.title, subtitle: shelf.subtitle, onShowAll: onShowAll, editorial: rail)
            // Kein Umschalter je Regal mehr: Wer die Platten zeigt, entscheidet
            // die Seite, damit nicht jedes Regal gleich aussieht.
            if records {
                MusicCollectionShowcase(items: items ?? shelf.items, preferTrack: preferTrack)
                    .padding(.horizontal, inset)
            } else {
            ShelfScroller(inset: inset, onProgress: rail ? { updateDot($0) } : nil) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach((items ?? shelf.items).uniquedByID()) { card in
                        ShelfCardView(card: card, artworkSide: cardSide,
                                      artworkAspectRatio: shelfArtworkAspectRatio,
                                      preferTrack: preferTrack, horizon: rail)
                            .modifier(HorizonRailMotion(enabled: rail))
                    }
                }
                .padding(.vertical, rail ? 14 : 2)
            }
            }
            if rail, !records, dotCount > 1 {
                HorizonRailDots(count: dotCount, active: min(activeDot, dotCount - 1))
                    .frame(maxWidth: .infinity)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private var dotCount: Int { min((items ?? shelf.items).count, 5) }

    // Eine gemeinsame Bildform hält Titel und Untertitel auf derselben Höhe.
    // Gemischte Regale folgen den quadratischen Karten der Apple-Referenz;
    // reine Videoregale behalten ihr breites Vorschaubild.
    private var shelfArtworkAspectRatio: CGFloat {
        let cards = items ?? shelf.items
        return !cards.isEmpty && cards.allSatisfy(\.isVideo) ? 16.0 / 9.0 : 1
    }

    private func updateDot(_ progress: Double) {
        let target = Int((progress * Double(max(dotCount - 1, 0))).rounded())
        if target != activeDot { activeDot = target }
    }

    /// A wide shelf shows four sleeves across, sized to the room it has rather
    /// than staying phone-sized. The sleeve *is* the card's width, so it is
    /// computed here instead of framing a fixed sleeve into a narrower slot,
    /// which is what let artwork spill over its neighbour.
    private var cardSide: CGFloat {
        guard sizeClass == .regular, width > 0 else { return Theme.Metrics.shelfCard }
        let quarter = (width - 3 * 14) / 4
        return min(240, max(Theme.Metrics.shelfCard, quarter.rounded(.down)))
    }
}

/// The horizontal run every shelf sits in.
///
/// - **Edge to edge.** The run escapes its parent's side padding and puts it
///   back as a content margin, so cards scroll out to the window edge instead
///   of being sliced off at an invisible line 24 points in.
/// - **Snaps** to a card's leading edge, so a shelf never rests on half a card.
/// - **Pages on hover** (macOS, iPad with a pointer): chevrons at each end
///   move one screenful, the way Music's shelves do. A trackpad swipe still works.
struct ShelfScroller<Content: View>: View {
    var inset: CGFloat = 24
    /// Scrollfortschritt 0 bis 1, für Seitenpunkte. Nur gesetzt, wo sie gezeigt werden.
    var onProgress: ((Double) -> Void)? = nil
    @ViewBuilder var content: Content

    @State private var position = ScrollPosition(edge: .leading)
    @State private var offset: CGFloat = 0
    @State private var viewport: CGFloat = 0
    @State private var extent: CGFloat = 0
    @State private var hovering = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            content.scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .contentMargins(.horizontal, inset, for: .scrollContent)
        .scrollPosition($position)
        .onScrollGeometryChange(for: [CGFloat].self) { geometry in
            [geometry.contentOffset.x, geometry.containerSize.width, geometry.contentSize.width]
        } action: { _, value in
            offset = value[0]; viewport = value[1]; extent = value[2]
            if let onProgress {
                let span = max(value[2] - value[1] + 2 * inset, 1)
                onProgress(Double(min(max((value[0] + inset) / span, 0), 1)))
            }
        }
        .padding(.horizontal, -inset)
        .overlay(alignment: .leading) { pager(forward: false) }
        .overlay(alignment: .trailing) { pager(forward: true) }
        .onHover { hovering = $0 }
    }

    @ViewBuilder
    private func pager(forward: Bool) -> some View {
        let canPage = forward ? offset + viewport < extent - 1 : offset > -inset + 1
        if hovering, canPage {
            Button {
                let page = max(viewport - inset * 3, 120)
                let target = forward
                    ? min(offset + page, extent - viewport)
                    : max(offset - page, -inset)
                withAnimation(.smooth(duration: 0.35)) { position.scrollTo(x: target) }
            } label: {
                Image(systemName: forward ? "chevron.right" : "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(width: 34, height: 34)
                    .background(.regularMaterial, in: .circle)
                    .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 8)
            .help(forward ? "Next" : "Previous")
            .accessibilityLabel(forward ? "Scroll shelf forward" : "Scroll shelf back")
            .transition(.opacity)
        }
    }
}

/// The tap behaviour every shelf card shares: a track card starts its radio,
/// a collection card opens its detail page — `preferTrack` decides which end
/// of a card carrying both ids wins. The buffering spinner rides on the card
/// that is loading in, wherever that card is drawn.
struct ShelfCardTap<Content: View>: View {
    let card: ShelfCard
    var preferTrack: Bool = false

    @ViewBuilder var content: Content
    @Environment(PlaybackController.self) private var controller

    var body: some View {
        Group {
            if preferTrack, let videoId = card.videoId, !videoId.isEmpty {
                trackButton(videoId)
            } else if let browseId = card.browseId, !browseId.isEmpty {
                NativeCardZoomLink(id: browseId) {
                    DetailView(browseId: browseId, initialTitle: card.title)
                } label: {
                    content
                }
                .buttonStyle(CardPressStyle())
            } else if let videoId = card.videoId, !videoId.isEmpty {
                trackButton(videoId)
            } else {
                content
            }
        }
        .modifier(QueueCardDragSource(card: card, preferTrack: preferTrack))
        .modifier(CollectionPeekAccess(card: card))
    }

    private func trackButton(_ videoId: String) -> some View {
        Button {
            controller.playRadio(QueueEntry.youtube(
                videoId: videoId, title: card.title, artist: card.subtitle ?? "",
                thumbnailUrl: card.thumbnailUrl, isVideo: card.isVideo
            ))
        } label: {
            content
                .overlay(alignment: .topLeading) {
                    if controller.current?.id == videoId && controller.isBuffering {
                        ProgressView()
                            .controlSize(.small)
                            .padding(8)
                    }
                }
        }
        .buttonStyle(CardPressStyle())
    }
}

/// Sieht aus wie `.plain`, gibt aber beim Drücken nach: Die Karte sinkt leicht
/// ein und federt beim Loslassen zurück. Unter „Bewegung reduzieren“ dimmt sie
/// nur kurz, ohne Größenänderung.
struct CardPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed && reduceMotion ? 0.7 : 1)
            .animation(
                reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.62),
                value: configuration.isPressed
            )
    }
}

/// The now-playing accent a shelf card shows when this card is the track
/// playing: the bars sit on a black pill at the artwork's foot, upstream's
/// search-badge style, and the caller tints the title. Nothing moves for a
/// paused current track — the tint alone says which card it is.
struct NowPlayingCardAccent: ViewModifier {
    let isCurrent: Bool
    let isPlaying: Bool

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomLeading) {
                if isCurrent, isPlaying {
                    PlayingBars(color: .white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 5)
                        .background(.black.opacity(0.52), in: Capsule())
                        .padding(6)
                }
            }
    }
}

struct ShelfCardView: View {
    let card: ShelfCard
    /// The sleeve's side, and with it the card's width. A carousel on a wide
    /// window passes a larger one; everywhere else this is the phone size.
    var artworkSide: CGFloat = Theme.Metrics.shelfCard
    var artworkAspectRatio: CGFloat? = nil
    @Environment(PlaybackController.self) private var controller
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    /// Whether the pointer is over the card. A card is a target, not just a
    /// picture, and on the Mac that has to show before the click.
    @State private var hovering = false

    var body: some View {
        ShelfCardTap(card: card, preferTrack: preferTrack) {
            cardContent
        }
    }

    /// Which end of a card carrying *both* a video id and a browse id wins.
    ///
    /// The two orders are not interchangeable, and upstream uses both. The
    /// default is browse-id-first — the card is a shelf of albums and
    /// playlists, and a browse id is what the shelf meant. Where a shelf is a
    /// list of things to *start* rather than to read about — Home's shelves
    /// (MainActivity.kt:3092) and a mood or genre category's playlists — the
    /// caller passes `preferTrack` and the videoId wins.
    var preferTrack: Bool = false

    /// Eingefasste Künstlerkarte aus der Videoreferenz; andere Regale bleiben gleich.
    var horizon = false

    /// Whether this card's collection is in `pinned_playlists`. Read live so a
    /// pin toggled from a detail page or menu shows without a feed reload.
    private var isPinned: Bool {
        guard let browseId = card.browseId, !browseId.isEmpty else { return false }
        return PlaylistPinning.pinnedIds().contains(browseId)
    }

    private var cardContent: some View {
        VStack(alignment: horizon ? .center : .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                ArtworkView(
                    url: card.thumbnailUrl, data: nil, side: horizon ? artworkSide - 16 : artworkSide,
                    fill: card.isVideo
                )
                    // Das Regal bestimmt die gemeinsame Form; einzeln verwendete
                    // Videokarten behalten ihren bisherigen 16:9-Fallback.
                    .frame(width: horizon ? artworkSide - 16 : artworkSide,
                           height: (horizon ? artworkSide - 16 : artworkSide)
                            / (artworkAspectRatio ?? (card.isVideo ? 16.0 / 9.0 : 1)))
                    .clipShape(.rect(cornerRadius: 10, style: .continuous))
                    .shadow(color: .black.opacity(0.15), radius: 5, y: 2)
                    .modifier(NowPlayingCardAccent(
                        isCurrent: isCurrentTrack,
                        isPlaying: controller.isPlaying
                    ))
                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(6)
                        .background(.thinMaterial, in: Circle())
                        .padding(6)
                        .accessibilityLabel("Pinned")
                }
            }
            Text(card.title)
                .font(horizon ? .caption.weight(.semibold) : .callout.weight(.semibold))
                .textCase(horizon ? .uppercase : nil)
                .tracking(horizon ? 0.4 : 0)
                .foregroundStyle(isCurrentTrack ? Theme.accent : .primary)
                .lineLimit(horizon ? 2 : 1)
                .multilineTextAlignment(horizon ? .center : .leading)
            if let subtitle = card.subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(horizon ? .system(.caption2, design: .serif) : .caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, horizon ? 8 : 0)
        .frame(width: artworkSide, alignment: horizon ? .center : .leading)
        .background {
            if horizon {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(reduceTransparency ? AnyShapeStyle(Theme.Materials.opaque) : AnyShapeStyle(.thinMaterial))
                    .overlay {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
                    }
            }
        }
        // The highlight reaches past the card's own bounds so the sleeve and the
        // two lines under it read as one target.
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(hovering ? Color.primary.opacity(0.06) : .clear)
                .padding(-6)
        }
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .modifier(MacCardHoverLift())
        .shelfCardContextMenu(card)
    }

    /// Whether this card is the track loaded in the player right now.
    private var isCurrentTrack: Bool {
        guard let videoId = card.videoId, !videoId.isEmpty else { return false }
        return controller.current?.id == videoId
    }
}

/// Attaches an externally owned scroll position when the caller supplies one,
/// so a view that gets recreated — the Mac sidebar rebuilds its detail on
/// every row switch — reopens where the reader left it. Without one the
/// scroll is the view's own business, as on iOS where the TabView keeps every
/// tab alive.
struct ExternalScrollPosition: ViewModifier {
    let position: Binding<ScrollPosition>?

    func body(content: Content) -> some View {
        if let position {
            content.scrollPosition(position)
        } else {
            content
        }
    }
}

/// Navigation destination for detail drill-down from any shelf.
enum BrowseDestination: Hashable, Identifiable {
    case detail(browseId: String, title: String)
    var id: String {
        switch self {
        case .detail(let browseId, _): browseId
        }
    }
}

/// Upstream's `SignInBanner`. Opens the in-app Google login WebView — never
/// the system browser, which would put the session in Safari instead of here.
struct SignInBanner: View {
    var onSignIn: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "person.crop.circle")
                .font(.title2)
                .foregroundStyle(.secondary)
                .decorative()
            VStack(alignment: .leading, spacing: 2) {
                Text("Sign in to YouTube Music")
                    .font(.headline)
                Text("Personalized recommendations and your library, on every device.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Button("Sign In", action: onSignIn)
                .buttonStyle(.bordered)
        }
        .padding(16)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 14, style: .continuous))
    }
}

/// Upstream `feedSkeleton()` — shimmer shelves while the feed loads.
struct FeedSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 10) {
                    SkeletonBlock(height: 22, cornerRadius: 6)
                        .frame(width: 140)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(0..<5, id: \.self) { _ in
                                VStack(alignment: .leading, spacing: 8) {
                                    SkeletonBlock(height: 160, cornerRadius: 10)
                                    SkeletonBlock(height: 14, cornerRadius: 4)
                                        .frame(width: 120)
                                    SkeletonBlock(height: 12, cornerRadius: 4)
                                        .frame(width: 80)
                                }
                                .frame(width: 160)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
    }
}

/// Upstream's hero card: the artwork runs the whole tile and the caption is
/// drawn over a black scrim at its foot, rather than sitting under the
/// artwork as a caption row. Nearly square (0.92) with 18pt corners, at
/// min(70% of the shelf's width, 320) — the shape of upstream's
/// `HERO_CARD_RATIO`/`HERO_CARD_WIDTH` and the caption-over-scrim of
/// HomeScreen.kt's hero.
struct HeroCard: View {
    let card: ShelfCard
    var preferTrack: Bool = false
    /// The tile's width; the height follows at the 0.92 ratio.
    let side: CGFloat
    @Environment(PlaybackController.self) private var controller
    @State private var hovering = false
    private var tileHeight: CGFloat { card.isVideo ? side * 9 / 16 : side * 0.92 }

    /// Whether this card is the track loaded in the player right now.
    private var isCurrentTrack: Bool {
        guard let videoId = card.videoId, !videoId.isEmpty else { return false }
        return controller.current?.id == videoId
    }

    var body: some View {
        ShelfCardTap(card: card, preferTrack: preferTrack) {
            ZStack(alignment: .bottom) {
                ArtworkView(url: card.thumbnailUrl, data: nil, side: side, fill: card.isVideo)
                    .frame(width: side, height: tileHeight)
                LinearGradient(
                    colors: [.clear, .black.opacity(0.10), .black.opacity(0.72)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(isCurrentTrack ? Theme.accent : .white)
                        .lineLimit(1)
                    if let subtitle = card.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(1)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: side, height: tileHeight)
            // Over the scrim, not under it: the pill sits on the darkest part
            // of the tile, and the gradient would grey it out from beneath.
            .modifier(NowPlayingCardAccent(
                isCurrent: isCurrentTrack,
                isPlaying: controller.isPlaying
            ))
            .clipShape(.rect(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.15), radius: 5, y: 2)
            // The highlight reaches past the tile so the whole card reads as
            // one target, matching ShelfCardView's hover.
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(hovering ? Color.primary.opacity(0.06) : .clear)
                    .padding(-6)
            }
            .contentShape(.rect)
            .onHover { hovering = $0 }
            .modifier(MacCardHoverLift())
            .shelfCardContextMenu(card)
        }
    }
}
