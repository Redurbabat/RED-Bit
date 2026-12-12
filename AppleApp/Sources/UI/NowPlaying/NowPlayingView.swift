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

/// Full Now Playing (UI spec §3.3). On macOS this *is* the window: traffic
/// lights stay, back / volume / AirPlay live in the real toolbar, and the
/// wash shows through a hidden title. On iPhone it is a swipe-to-dismiss
/// sheet that zooms from the mini player; on iPad a full-screen cover with
/// Music's grabber-plus-swipe dismissal (a sheet can no longer be trusted
/// full-screen — `.page` sizing presented as a floating card on iPadOS 27).
struct NowPlayingView: View {
    @Environment(PlaybackController.self) var controller
    @Environment(AppModel.self) var appModel
    @Environment(PartyStore.self) var party
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Environment(\.locale) var locale
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @Environment(AuthController.self) var auth
    @Environment(ToastCenter.self) private var toast
    // Upstream restores the last expanded-player surface and starts on MAIN
    // for a fresh install. Persisting this here also keeps rotation/reopening
    // from unexpectedly dropping a listener into lyrics.
    @State var pane: PlayerPane = PlayerPane.restored
    #if os(macOS)
    /// The trailing spacer that puts AirPlay as far from the right edge as
    /// Back is from the left.
    @State var trailingInset: CGFloat = 0
    #endif
    @State var lyricsControlsOpen = true
    @State private var artworkHistory = ArtworkTransitionHistory()
    @State var lyricsControlActivity = 0
    @State var lyricsScrubbing = false
    @State var volumeDragging = false
    @State var showOutputDevice = false
    /// The same switch as Settings ▸ Playback ▸ Show Music Videos, flipped
    /// from the pill while the track plays.
    @AppStorage("show_music_videos") var showMusicVideos = false
    /// Das laufende Musikvideo zusätzlich stumm und weichgezeichnet hinter dem
    /// ganzen Player.
    @AppStorage("video_backdrop") var videoBackdropOn = true
    /// Lyrics als Sternbild statt Liste (nur bei zeitlich synchronisierten Lyrics).
    @AppStorage("lyrics_constellation") var lyricsConstellation = false
    @AppStorage("hide_status_bar_in_player") private var hideStatusBarInPlayer = false
    @State var showEqualizerFromDock = false
    @State var showPipeline = false
    @State var showLyricsOffset = false
    @State var showLyricsSources = false
    /// Lyric share-picking, driven from the lyrics header: upstream's header
    /// three-dot becomes the way in (and the way out) of picking lines for a
    /// share card while the lyrics pane is up.
    @State var sharePicking = false
    /// The offset, held here so a change re-renders the lyrics without the sheet
    /// being open. The notification is the signal; this is the value it carries.
    @State var lyricsOffsetMs: Int32 = LyricsOffsetBridge.offsetMs()

    var body: some View {
        // The platform split has to close *inside* a `Group`: a `#if` in a view
        // builder is two statements, and the `.sheet` after it has nothing to
        // attach to. Both branches present the same readout.
        Group {
            #if os(macOS)
            macOSBody
            #else
            iOSBody
            #endif
        }
        .environment(\.artworkTransitionHistory, artworkHistory)
        #if os(iOS)
        .statusBarHidden(hideStatusBarInPlayer)
        #endif
        .sheet(isPresented: $showPipeline) {
            AudioPipelineSheet()
        }
        .sheet(isPresented: $showEqualizerFromDock) {
            NavigationStack {
                EqualizerView().environment(controller)
            }
        }
        .sheet(isPresented: $showOutputDevice) {
            OutputDeviceSheet()
                .environment(controller)
        }
        .sheet(isPresented: $showLyricsOffset) {
            LyricsOffsetSheet()
                .environment(controller)
        }
        .sheet(isPresented: $showLyricsSources) {
            // Upstream's status row opens the per-track provider picker
            // (NowPlayingScreen.kt:1970): the picker is about THIS track's
            // lyric, and the sources settings stay in Settings.
            LyricsProviderSheet()
        }
        // The offset is adjusted *against the track playing*, so the effect has to
        // be visible while the sheet is still open — a control that only took
        // hold on the next track could not be aimed at anything.
        .onReceive(NotificationCenter.default.publisher(for: .lyricsOffsetChanged)) { _ in
            lyricsOffsetMs = LyricsOffsetBridge.offsetMs()
        }
        .onAppear { AppTestEvents.emit(.playerNavigation, .success, .screenDisplayed) }
        .onChange(of: appModel.queueRevealRequested, initial: true) { _, requested in
            if requested {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { pane = .queue }
                appModel.queueRevealRequested = false
            }
        }
        .onChange(of: appModel.lyricsRevealRequested, initial: true) { _, requested in
            if requested {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { pane = .lyrics }
                appModel.lyricsRevealRequested = false
            }
        }
        .onChange(of: pane) { _, value in
            PlatformSettings.shared.putString(key: "last_player_screen", value: value.persistedValue)
            if value == .lyrics {
                lyricsControlsOpen = true
                lyricsControlActivity += 1
            }
        }
        .onChange(of: lyricsConstellation) { _, enabled in
            if enabled { pane = .lyrics }
        }
        .task(id: lyricsControlActivity) {
            while pane == .lyrics, lyricsControlsOpen {
                do {
                    try await Task.sleep(for: .seconds(5))
                } catch {
                    return
                }
                guard !Task.isCancelled, pane == .lyrics, lyricsControlsOpen else { return }
                if lyricsScrubbing { continue }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { lyricsControlsOpen = false }
                return
            }
        }
    }

    /// Upstream uses a cropped, pre-blurred cover behind lyrics and queue, and
    /// throughout landscape / tablet playback. The phone's main player keeps
    /// its seam-aware artwork mesh behind the edge-to-edge sleeve.
    func usesBlurredArtworkBackdrop(width: CGFloat, height: CGFloat) -> Bool {
        pane != .main || PlayerLayout.takesLandscapeShape(width: width, height: height) ||
            width >= PlayerLayout.tabletMinWidth || videoShowing
    }

    /// A music video is on screen. The phone's backdrop is then the blurred
    /// sleeve, as on Mac and iPad: the cover continued under the hero fought
    /// the video for contrast.
    var videoShowing: Bool {
        showMusicVideos && VideoPlayback.shared.showsVideo
    }

    /// A regular-width window: an iPad, or a Max phone on its side. The player
    /// lays out for the room it has, not for the device's name.
    var isIPad: Bool {
        #if os(iOS)
        sizeClass == .regular
        #else
        false
        #endif
    }

    var keepsLyricsPlaybackDeckVisible: Bool {
        #if os(iOS)
        isIPad
        #else
        true
        #endif
    }

    var showsPlaybackStatusLine: Bool { true }

    // iOS only — macOS has its own window-toolbar back button, in
    // `macPlayerToolbar`.
    #if os(iOS)
    @ToolbarContentBuilder
    private var playerToolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            if #available(iOS 26.0, *) {
                Button(role: .close) { dismiss() }
            } else {
                Button("Close", systemImage: "xmark") { dismiss() }
            }
        }
        ToolbarItem(placement: .primaryAction) {
            AirPlayRouteButton()
                .frame(width: 22, height: 22)
                .help("AirPlay")
        }
    }
    #endif

    /// Artist and album on one line, whichever of the two there is.
    ///
    /// One line rather than two because the deck has room for one: a title on
    /// two lines already, and a second line under it pushes the scrubber down and
    /// the deck is supposed to be the same height whatever is playing.
    /// The album, as the tail of the credit line: " — Album", or nothing.
    ///
    /// Kept off [ArtistCreditText]'s links deliberately. The album is named here
    /// rather than linked because the deck has no album destination that the
    /// artist links do not already dominate.
    var albumSuffix: String? {
        let album = controller.current?.albumName ?? ""
        let artist = controller.current?.artist ?? ""
        if album.isEmpty { return nil }
        return artist.isEmpty ? album : " — \(album)"
    }

    /// Upstream `AppSettings.fullBleedArtwork`: the portrait sleeve runs as a
    /// full-bleed banner rather than a card.
    var fullBleedOn: Bool {
        PlatformSettings.shared.getBoolean(key: "full_bleed_artwork", default: true)
    }

    /// Upstream `AppSettings.hideSongStatus`: hides the playback-origin
    /// caption / nerd line under the credits.
    private var hideSongStatus: Bool {
        PlatformSettings.shared.getBoolean(key: "hide_song_status", default: false)
    }

    /// Upstream `AppSettings.legacyMeshGradient`: the backdrop renders a single
    /// static wash instead of animated blobs.
    private var legacyMesh: Bool {
        PlatformSettings.shared.getBoolean(key: "legacy_mesh_gradient", default: false)
    }

    /// The playback-origin caption under the credits: upstream's
    /// `playbackOriginText` ("Playing from …"), falling back to the nerd line
    /// while a lossless lookup is still racing. Nil when hidden or unknown.
    var songStatusLine: String? {
        guard !hideSongStatus else { return nil }
        var parts: [String] = []
        if let source = controller.playbackSourceName { parts.append(String(localized: String.LocalizationValue(source), locale: locale)) }
        if let nerd = controller.nerd {
            parts.append(QualityUpgrade.Format.isLosslessCodec(nerd.codec) ? "Lossless" : nerd.codec)
        }
        if controller.racingLossless { parts.append(String(localized: "Checking for better audio…", locale: locale)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The compact source caption that sits over upstream's full-bleed cover.
    /// Nerd statistics stay in the deck; they are not the origin of playback.
    var playbackOriginCaption: String? {
        guard !hideSongStatus, let current = controller.current else { return nil }
        if controller.resolvedOrigin[current.id] == .substitute,
           let source = controller.playbackSourceName {
            return String(localized: "Playing from \(source)", locale: locale)
        }
        if let context = controller.playbackContext, !context.isEmpty {
            return String(localized: "Playing from \(context)", locale: locale)
        }
        if current.isLocal { return String(localized: "Playing from Local files", locale: locale) }
        if current.source.hasPrefix("yt:") { return String(localized: "Playing from YouTube", locale: locale) }
        guard !current.source.isEmpty else { return nil }
        return String(localized: "Playing from \(current.source)", locale: locale)
    }

    // ---- Shared pieces ------------------------------------------------------

}

/// Which of the three the portrait player is showing.
///
/// Three states, not two, and the third is the important one. Upstream's player
/// has a *main* pane that the artwork fills, and lyrics and queue that replace
/// it; a two-state enum can only ever hold one of the last two at a time and has
/// nowhere to go back to, which is why the artwork has to be a control to close
/// them.
enum PlayerPane {
    case main, lyrics, queue

    static var restored: PlayerPane {
        switch PlatformSettings.shared.getString(key: "last_player_screen", default: "MAIN") {
        case "LYRICS": .lyrics
        case "QUEUE": .queue
        default: .main
        }
    }

    var persistedValue: String {
        switch self {
        case .main: "MAIN"
        case .lyrics: "LYRICS"
        case .queue: "QUEUE"
        }
    }
}

extension View {
    /// Soft shadow so white glyphs stay readable on a bright artwork wash.
    func playerGlyph() -> some View {
        shadow(color: .black.opacity(0.55), radius: 5, y: 1)
    }
}
