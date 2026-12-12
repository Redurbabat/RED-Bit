import SwiftUI
import RedBitShared
import UniformTypeIdentifiers
import AVKit
import CoreImage
import CoreImage.CIFilterBuiltins
#if os(iOS)
import UIKit
import AVFAudio
#else
import AppKit
#endif

// The stage: artwork or lyrics, the side panel, and the playback deck.
extension NowPlayingView {
    /// Takt der Lyrics-Bühne; siehe die Begründung am iPhone-Pfad unten.
    /// 60 Bilder pro Sekunde, im Energiesparmodus 30 (siehe `PowerState`).
    static var lyricsFrameInterval: Double { PowerState.shared.lyricsFrameInterval }

    var desktopLyricsPane: some View {
        TimelineView(.animation(minimumInterval: NowPlayingView.lyricsFrameInterval, paused: !controller.isPlaying)) { timeline in
            if lyricsConstellation, LyricsConstellationView.isAvailable(lines: controller.displayedLyrics) {
                LyricsConstellationView(
                    lines: controller.displayedLyrics,
                    position: controller.livePosition(at: timeline.date),
                    offsetMs: lyricsOffsetMs,
                    onClose: { lyricsConstellation = false },
                    duration: controller.duration,
                    onSave: {
                        guard let current = controller.current else { return }
                        ConstellationCollectionStore.shared.save(
                            trackKey: current.videoId ?? current.id,
                            title: current.title,
                            artist: current.artist,
                            lines: controller.displayedLyrics
                        )
                    }
                )
                .id(controller.current?.id)
            } else {
            LyricsPane(
                lines: controller.displayedLyrics,
                originalLines: controller.lyrics,
                loading: controller.lyricsLoading,
                position: controller.livePosition(at: timeline.date),
                hasTrack: controller.current != nil,
                sourceLabel: controller.lyricsSourceLabel,
                alignmentInProgress: controller.lyricsAligning,
                alignedLocally: controller.lyricsAlignedLocally,
                onChooseSource: { showLyricsSources = true },
                onSeek: { controller.seek(to: $0) },
                translator: controller.lyricsTranslator,
                trackId: controller.current?.id ?? "",
                offsetMs: lyricsOffsetMs,
                sourceVisible: true,
                onChangeSource: { showLyricsSources = true },
                onRevealControls: {},
                onFocusLyrics: {},
                trackTitle: controller.current?.title ?? "",
                trackArtist: controller.current?.artist ?? "",
                artworkData: controller.current?.artworkData,
                artworkUrl: controller.current?.thumbnailUrl
            )
            }
        }
    }

    /// Everything above the deck: the artwork, or whichever panel is open.
    ///
    /// Takes all the height the deck has left, so the artwork is as large as the
    /// window allows on a tall phone and the panels get the full column on a
    /// short one — which is the trade upstream makes, in the opposite direction
    /// from a fixed strip.
    var stage: some View {
        GeometryReader { geo in
            let collapsed = pane != .main
            // The largest square that fits, with the gutters the player keeps.
            // Measured rather than assumed, so a short window shrinks the
            // artwork instead of pushing the deck off the bottom.
            let full = PlayerLayout.portraitArtworkSide(
                stageWidth: geo.size.width,
                stageHeight: geo.size.height,
                maximumSide: isIPad
                    ? min(
                        PlayerLayout.ipadPortraitArtworkMaxSide,
                        geo.size.width * PlayerLayout.ipadPortraitArtworkWidthFraction
                    )
                    : nil
            )
            // Full Bleed remains a phone preference; the iPad keeps its
            // contained sleeve even when the preference is enabled.
            let hero = !isIPad && !collapsed && PlayerLayout.usesFullBleedArtwork(
                width: geo.size.width, preferenceEnabled: fullBleedOn
            )
            // On iPad portrait, the panel takes the whole stage above the
            // pinned transport; it is part of the player page, not a nested sheet.
            VStack(spacing: 0) {
                if pane == .lyrics {
                    lyricsHeader
                } else if pane == .main {
                    if isIPad {
                        artworkStage(side: full, collapsed: false)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    } else {
                        artworkStage(
                            side: hero ? geo.size.width : full,
                            collapsed: false,
                            hero: hero
                        )
                    }
                }
                if collapsed {
                    panel()
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .overlay(alignment: .bottomTrailing) {
                if pane == .lyrics {
                    lyricsToolsButton
                        .padding(.trailing, 20)
                        .padding(.bottom, 12)
                }
            }
            .overlay(alignment: .topTrailing) {
                // Über dem Vollbild-Cover/Video entfällt der schwebende Knopf:
                // Die Bogensteuerung darunter hat denselben Warteschlangen-Knopf,
                // und oben lag er über dem Kopf „Wiedergabe von …“.
                if pane == .main && !(hero && !dynamicTypeSize.isAccessibilitySize) {
                    GlassQueuePortal {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { pane = .queue }
                    }
                    .padding(.trailing, 16)
                    .padding(.top, 10)
                }
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: pane)
            // Additive sleeve swipe, upstream's vertical drag: up past 60pt
            // opens Up Next, down while a panel is up returns to the player.
            // The pane buttons stay the primary control; this never replaces
            // them. A plain `gesture` so an open panel's own scroll wins the
            // touch first.
            .gesture(
                DragGesture(minimumDistance: 30)
                    .onEnded { value in
                        let dy = value.translation.height
                        let dx = value.translation.width
                        // Clearly vertical before it counts.
                        guard abs(dy) > abs(dx) else { return }
                        if dy < -60 && pane == .main {
                            Haptics.play(.expand)
                            pane = .queue
                        } else if dy > 60 && pane != .main {
                            Haptics.play(.tap)
                            pane = .main
                        }
                    }
            )
            .accessibilityHint("Swipe up for Up Next, swipe down to return to the player.")
        }
    }

    /// The artwork sleeve.
    ///
    /// A button exactly when there is somewhere to go back to, which is the whole
    /// point of the collapse: upstream shrinks the artwork into a header when a
    /// panel is up, and the shrunk artwork is the way back to the player. In the
    /// main pane it is not a button, because a big artwork that does nothing when
    /// tapped is a control that lies about being one.
    ///
    /// The card is [SleeveArt] — still art with the canvas over it and the
    /// paused shrink inside a fixed slot — unless full-bleed is on and the
    /// window is one the setting acts on, in which case it is the [HeroArtwork]
    /// banner, edge to edge with its bottom dissolved into the mesh.
    @ViewBuilder
    func artworkStage(side: CGFloat, collapsed: Bool, hero: Bool = false) -> some View {
        if collapsed {
            Button {
                Haptics.play(.tap)
                pane = .main
            } label: {
                SleeveArt(
                    entry: controller.current,
                    canvasURL: controller.canvasURL,
                    fallbackURL: controller.canvasFallbackURL,
                    isPlaying: controller.isPlaying,
                    isBuffering: controller.isBuffering,
                    side: side
                )
                .id(controller.current?.id)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to player")
            .padding(.top, 8)
            .padding(.bottom, 4)
        } else if hero {
            HeroArtwork(
                entry: controller.current,
                canvasURL: controller.canvasURL,
                fallbackURL: controller.canvasFallbackURL,
                isPlaying: controller.isPlaying,
                canvasActive: !VideoPlayback.shared.showsVideo
            )
            .id(controller.current?.id)
            .modifier(coverCarousel(width: side))
            // Hero size is the actual viewport width, independent of the
            // remaining height above the controls.
            .frame(width: side, height: side)
            .overlay(alignment: .top) {
                if let caption = playbackOriginCaption {
                    // Ohne den schwebenden Warteschlangen-Knopf (siehe Stage-
                    // Overlay) steht der Kopf wieder mittig; lange Namen kürzen,
                    // statt aus dem Bild zu laufen.
                    Text(caption)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .shadow(color: .black.opacity(0.55), radius: 5, y: 1)
                        .padding(.horizontal, 24)
                        .padding(.top, 20)
                }
            }
            .accessibilityLabel(controller.current?.title ?? "Nothing playing")
        } else {
            VideoSurface(cornerRadius: 12, announcesLoading: true, presentation: .card) {
                SleeveArt(
                    entry: controller.current,
                    canvasURL: controller.canvasURL,
                    fallbackURL: controller.canvasFallbackURL,
                    isPlaying: controller.isPlaying,
                    isBuffering: controller.isBuffering,
                    canvasActive: !VideoPlayback.shared.showsVideo,
                    side: side,
                    interactiveTilt: true
                )
            }
            .doubleTapLike(
                enabled: auth.signedIn && controller.current?.videoId != nil,
                isLiked: controller.isLiked
            ) {
                controller.toggleLike()
            }
            .id(controller.current?.id)
            .modifier(coverCarousel(width: side))
            .padding(.top, 12)
            .padding(.bottom, 20)
            .accessibilityLabel(controller.current?.title ?? "Nothing playing")
        }
    }

    /// Seitliches Wischen über das Cover wechselt den Song als 3D-Karussell.
    func coverCarousel(width: CGFloat) -> CoverCarouselSwipe {
        let locked = party.state.controlsLocked
        return CoverCarouselSwipe(
            trackID: controller.current?.id,
            width: width,
            canNext: controller.canPlayNext && !locked,
            canPrevious: controller.canPlayPrevious && !locked,
            onNext: { controller.next() },
            onPrevious: { controller.previous() },
            buttonSkipDirection: {
                guard let skip = controller.lastManualSkip,
                      Date().timeIntervalSince(skip.at) < 2 else { return nil }
                controller.lastManualSkip = nil
                return skip.forward
            }
        )
    }

    /// The selected content pane, filling the portrait stage or the requested
    /// portion of a compact landscape layout.
    @ViewBuilder
    func panel(showsQueueCurrentTrackHeader: Bool = true) -> some View {
        switch pane {
        case .main:
            Color.clear
        case .lyrics:
            // Frame-driven, not poll-driven. `controller.position` only moves
            // when the transport tick reads the engine — four times a second —
            // so a word highlight judged against it can only change on those
            // four ticks, and steps in 250 ms jumps. Upstream drives the pane
            // from a frame clock for exactly this reason. The interpolated
            // position is still the engine's measurement; the TimelineView only
            // decides how often we ask where it has got to.
            //
            // Höchstens 60-mal pro Sekunde: Ohne Grenze baute ProMotion die ganze
            // Lyrics-Ansicht bis zu 120-mal pro Sekunde neu. Eine Wortfüllung bleibt
            // bei 60 Hz flüssig, und das Sternbild zeichnet ohnehin mit eigenen 60 Hz.
            TimelineView(.animation(minimumInterval: NowPlayingView.lyricsFrameInterval, paused: !controller.isPlaying)) { timeline in
            if lyricsConstellation, LyricsConstellationView.isAvailable(lines: controller.displayedLyrics) {
                LyricsConstellationView(
                    lines: controller.displayedLyrics,
                    position: controller.livePosition(at: timeline.date),
                    offsetMs: lyricsOffsetMs,
                    onClose: { lyricsConstellation = false },
                    duration: controller.duration,
                    onSave: {
                        guard let current = controller.current else { return }
                        ConstellationCollectionStore.shared.save(
                            trackKey: current.videoId ?? current.id,
                            title: current.title,
                            artist: current.artist,
                            lines: controller.displayedLyrics
                        )
                    }
                )
                .id(controller.current?.id)
            } else {
            LyricsPane(
                lines: controller.displayedLyrics,
                originalLines: controller.lyrics,
                loading: controller.lyricsLoading,
                position: controller.livePosition(at: timeline.date),
                hasTrack: controller.current != nil,
                sourceLabel: controller.lyricsSourceLabel,
                alignmentInProgress: controller.lyricsAligning,
                alignedLocally: controller.lyricsAlignedLocally,
                onChooseSource: { showLyricsSources = true },
                onSeek: { controller.seek(to: $0) },
                translator: controller.lyricsTranslator,
                trackId: controller.current?.id ?? "",
                offsetMs: lyricsOffsetMs,
                sourceVisible: lyricsControlsOpen,
                sharePicking: sharePicking,
                onSharePicking: { sharePicking = $0 },
                onChangeSource: { showLyricsSources = true },
                onRevealControls: { revealLyricsControls() },
                onFocusLyrics: { hideLyricsControls() },
                trackTitle: controller.current?.title ?? "",
                trackArtist: controller.current?.artist ?? "",
                artworkData: controller.current?.artworkData,
                artworkUrl: controller.current?.thumbnailUrl
            )
            }
            }
        case .queue:
            UpNextPane(
                showsCurrentTrackHeader: showsQueueCurrentTrackHeader,
                onOpenLyrics: { pane = .lyrics }
            )
        }
    }

    /// The pinned playback deck: credits, scrubber, transport, volume and actions.
    ///
    /// Measured at its natural height and fixed to the foot, so opening the
    /// lyrics does not shove the transport down. The pane toggles live here
    /// rather than floating over the artwork: they are *which pane* is showing,
    /// which is the same question the rest of this block answers.
    /// The volume row runs edge to edge with the action row's two glyphs on
    /// an upright iPad whose window fills the screen, while neither pane is
    /// open.
    private var volumeSpansActionGlyphs: Bool {
        #if os(iOS)
        guard isIPad, pane == .main,
              let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })
        else { return false }
        let screen = scene.screen.bounds.size
        let window = scene.coordinateSpace.bounds.size
        return screen.width < screen.height && window == screen
        #else
        false
        #endif
    }

    @ViewBuilder
    var deck: some View {
        #if os(iOS)
        if !isIPad && pane == .main && !dynamicTypeSize.isAccessibilitySize {
            radialPortraitDeck
        } else {
            standardDeck
        }
        #else
        standardDeck
        #endif
    }

    #if os(iOS)
    private var radialPortraitDeck: some View {
        VStack(spacing: 4) {
            Text(controller.current?.title ?? AppLanguage.localized("Not Playing"))
                .font(.headline)
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            ArtistCreditText(credit: controller.current?.artist ?? "", font: .subheadline,
                             color: .white.opacity(0.7), suffix: albumSuffix)
            if showsPlaybackStatusLine, let status = songStatusLine {
                Button { showPipeline = true } label: { Text(status) }
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.5))
                    .buttonStyle(.plain)
            }
            ArcPlaybackDeck(onLyrics: { pane = .lyrics }, onQueue: { pane = .queue }, more: moreMenu)
            if !controller.hideVolumeBar {
                deckVolumeRow.padding(.horizontal, 32)
            }
            if controller.lyricsLoading || !controller.displayedLyrics.isEmpty { currentLyricStrip }
        }
        .padding(.top, 10)
        .padding(.bottom, 8)
        // Weicher Übergang statt harter Kante: Der Verlauf beginnt über dem
        // Deck, sodass das ausblendende Video ohne farbigen Streifen ins
        // Dunkle läuft.
        .background(alignment: .top) {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 64)
                Color.black.opacity(0.8)
            }
            .padding(.top, -64)
            // Bis unter den Home-Balken, sonst blieb unten ein farbiger Streifen.
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
        }
    }
    #endif

    private var standardDeck: some View {
        VStack(spacing: 14) {
            // Credits, status and strip live on the main player only. Upstream's
            // queue screen goes Lyrics link straight to the scrubber — the song
            // title and the sung line sitting over the queue is this codebase's
            // invention, and it is what buried the list.
            if pane == .main { creditsRow }
            // The playback-origin caption / nerd line, hidden behind
            // `hide_song_status` exactly as upstream hides it.
            if pane == .main, showsPlaybackStatusLine, let status = songStatusLine {
                Button { showPipeline = true } label: { Text(status) }
                    .buttonStyle(.plain)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
                    .padding(.horizontal, 24)
                    .accessibilityLabel(status)
            }
            // Der Lyrics-Kurztext gehört nur zum Hauptplayer. In der Queue
            // würde er Platz aus der Trackliste nehmen, obwohl der Lyrics-
            // Button bereits den direkten Weg zu den Songtexten bietet.
            // Kein "Lyrics off"-Platzhalter bei fehlenden Songtexten.
            if pane == .main && !isIPad &&
                (controller.lyricsLoading || !controller.displayedLyrics.isEmpty) {
                currentLyricStrip
            }
            positionControls
                .padding(.horizontal, 32)
            playerTransport
            // The volume capsule between transport and toggles, flanked by
            // speaker icons in the hairline style of `ThinSlider`. Gone when
            // `hide_volume_bar` is on, the same as upstream.
            if !controller.hideVolumeBar {
                if volumeSpansActionGlyphs {
                    // Ends at the Lyrics glyph's left edge and Up Next's
                    // right, measured on the same width as the action row.
                    GeometryReader { geometry in
                        volumeRow(hugsGlyphs: true)
                            .padding(.horizontal, actionGlyphInkInset(width: geometry.size.width))
                    }
                    .frame(height: 16)
                } else {
                    deckVolumeRow
                        .padding(.horizontal, 32)
                }
            }
            // Der Werkzeugzugang liegt im vorhandenen Mehr-Menü.
            // Zusätzliche Dock-Zeilen würden die Deck-Höhe vergrößern und
            // Artwork, Songtitel sowie Transport bei jeder Expansion verschieben.
            playerActionRow
        }
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(
            // A scrim rather than a blur: the backdrop is already a mesh, and a
            // material over it muddies the colours the artwork set up. Short
            // enough to read as the foot of the screen rather than a sheet.
            LinearGradient(
                colors: [.clear, .black.opacity(0.30), .black.opacity(0.55)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
        )
    }
}
