import Foundation
import Observation
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import MediaPlayer
import RedBitShared
#if os(iOS)
// NowPlaying is an iOS 27 SDK framework; Xcode 26 must compile the MediaPlayer fallback.
#if canImport(NowPlaying)
import NowPlaying
#endif
import AVFoundation
#if DEBUG
import Synchronization
#endif
#endif

/// Lock-screen / media-key / Bluetooth controls (spec §3.2 NowPlayingController).
/// iOS 27 uses NowPlaying; older iOS and macOS use MediaPlayer.
@MainActor
final class NowPlayingController {
    private var metadataKey: String?
    private var artwork: MPMediaItemArtwork?
    /// URL that `artwork` was built from — not the in-flight request.
    private var artworkURL: String?
    private var lastRequestedURL: String?
    private var handlers: [Any] = []
#if os(iOS)
    private var modern: AnyObject?
#endif

    init() {
#if os(iOS)
        NowPlayingActivityController.endLegacyActivities()
#if canImport(NowPlaying)
        if #available(iOS 27, *) {
            resetModernModel()
            // iOS 27+: metadata and commands live EXCLUSIVELY on the
            // MediaSession. Publishing this playback through
            // MPNowPlayingInfoCenter / MPRemoteCommandCenter alongside it is
            // undefined behavior per Apple ("Don't mix the Now Playing
            // framework with ... MPNowPlayingInfoCenter and
            // MPRemoteCommandCenter ... for local playback"). No MP handlers here.
            return
        }
#endif
        DispatchQueue.main.async {
            UIApplication.shared.beginReceivingRemoteControlEvents()
        }
#endif
        // MP path: macOS, and iOS versions without the NowPlaying framework.
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        handlers.append(center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.onPlay?() }
            return .success
        })
        center.pauseCommand.isEnabled = true
        handlers.append(center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.onPause?() }
            return .success
        })
        center.togglePlayPauseCommand.isEnabled = true
        handlers.append(center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.onToggle?() }
            return .success
        })
        center.nextTrackCommand.isEnabled = true
        handlers.append(center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.onNext?() }
            return .success
        })
        center.previousTrackCommand.isEnabled = true
        handlers.append(center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.onPrevious?() }
            return .success
        })
        center.changePlaybackPositionCommand.isEnabled = true
        handlers.append(center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else {
                return .commandFailed
            }
            Task { @MainActor [weak self] in self?.onSeek?(position) }
            return .success
        })
        installFeedbackCommands(center)
    }

    /// Sperrbildschirm, Kontrollzentrum, CarPlay und Uhr: Lieblingssong,
    /// „Nicht mein Ding“, offline speichern, Wiederholen und Zufall.
    /// Wo das System sie zeigt, entscheidet iOS; die Befehle selbst gelten
    /// überall, auch für Kopfhörer- und Siri-Befehle.
    private func installFeedbackCommands(_ center: MPRemoteCommandCenter) {
        center.likeCommand.isEnabled = true
        center.likeCommand.localizedTitle = String(localized: "Add to Liked Songs")
        center.likeCommand.localizedShortTitle = String(localized: "Like")
        handlers.append(center.likeCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.onLike?() }
            return .success
        })
        center.dislikeCommand.isEnabled = true
        center.dislikeCommand.localizedTitle = String(localized: "Not for me")
        center.dislikeCommand.localizedShortTitle = String(localized: "Not for me")
        handlers.append(center.dislikeCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.onDislike?() }
            return .success
        })
        center.bookmarkCommand.isEnabled = true
        center.bookmarkCommand.localizedTitle = String(localized: "Save for offline")
        center.bookmarkCommand.localizedShortTitle = String(localized: "Save for offline")
        handlers.append(center.bookmarkCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.onBookmark?() }
            return .success
        })
        center.changeRepeatModeCommand.isEnabled = true
        handlers.append(center.changeRepeatModeCommand.addTarget { [weak self] event in
            guard let type = (event as? MPChangeRepeatModeCommandEvent)?.repeatType else {
                return .commandFailed
            }
            Task { @MainActor [weak self] in self?.onRepeatMode?(type) }
            return .success
        })
        center.changeShuffleModeCommand.isEnabled = true
        handlers.append(center.changeShuffleModeCommand.addTarget { [weak self] event in
            guard let type = (event as? MPChangeShuffleModeCommandEvent)?.shuffleType else {
                return .commandFailed
            }
            Task { @MainActor [weak self] in self?.onShuffleMode?(type != .off) }
            return .success
        })
    }

    /// Hält Herz, Offline-Zustand, Wiederholen und Zufall auf dem
    /// Sperrbildschirm im Gleichstand mit der App.
    func updateFeedback(liked: Bool, disliked: Bool, saved: Bool,
                        repeatType: MPRepeatType, shuffle: Bool) {
#if os(iOS) && canImport(NowPlaying)
        if #available(iOS 27, *), modern != nil { return }
#endif
        let center = MPRemoteCommandCenter.shared()
        if center.likeCommand.isActive != liked {
            center.likeCommand.isActive = liked
            center.likeCommand.localizedTitle = liked
                ? String(localized: "Remove from Liked Songs")
                : String(localized: "Add to Liked Songs")
        }
        if center.dislikeCommand.isActive != disliked { center.dislikeCommand.isActive = disliked }
        if center.bookmarkCommand.isActive != saved {
            center.bookmarkCommand.isActive = saved
            center.bookmarkCommand.localizedTitle = saved
                ? String(localized: "Saved for offline")
                : String(localized: "Save for offline")
        }
        if center.changeRepeatModeCommand.currentRepeatType != repeatType {
            center.changeRepeatModeCommand.currentRepeatType = repeatType
        }
        let shuffleType: MPShuffleType = shuffle ? .items : .off
        if center.changeShuffleModeCommand.currentShuffleType != shuffleType {
            center.changeShuffleModeCommand.currentShuffleType = shuffleType
        }
    }

    var onPlay: (() -> Void)?
#if os(iOS)
    var onPlayAsync: (() async throws -> Void)?
#endif
    var onPause: (() -> Void)?
    var onToggle: (() -> Void)?
    var onNext: (() -> Void)?
    var onPrevious: (() -> Void)?
    var onSeek: ((Double) -> Void)?
    var onLike: (() -> Void)?
    var onDislike: (() -> Void)?
    var onBookmark: (() -> Void)?
    var onRepeatMode: ((MPRepeatType) -> Void)?
    var onShuffleMode: ((Bool) -> Void)?

#if os(iOS)
#if canImport(NowPlaying)
    @available(iOS 27, *)
    private func resetModernModel() {
        let model = ModernNowPlaying()
        model.delegate = self
        modern = model
    }
#endif
#if DEBUG
    func verifyModernObservation() -> [String: Bool] {
#if canImport(NowPlaying)
        if #available(iOS 27, *) { return ModernNowPlaying.verifyObservation() }
#endif
        return [:]
    }
#endif
#endif

    /// Called only for an explicit play intent, after activation and a paused
    /// engine load have succeeded, before engine.play().
    func prepareForPlayback(id: String, title: String, artist: String, albumName: String?, duration: Double,
                            artworkData: Data?, thumbnailUrl: String?, position: Double,
                            canNext: Bool, canPrevious: Bool, canSeek: Bool) {
#if os(iOS) && canImport(NowPlaying)
        if #available(iOS 27, *), let model = modern as? ModernNowPlaying {
            model.prepare(id: id, title: title, artist: artist, albumName: albumName, duration: duration,
                          artworkData: artworkData, thumbnailUrl: thumbnailUrl, position: position,
                          canNext: canNext, canPrevious: canPrevious, canSeek: canSeek)
        }
#endif
    }

    func update(id: String, title: String, artist: String, albumName: String?, duration: Double,
                artworkData: Data?, thumbnailUrl: String?, isPlaying: Bool,
                position: Double? = nil) {
        // iOS 27 publishes exclusively through the MediaSession (see init:
        // mixing in MPNowPlayingInfoCenter yields undefined behavior).
#if os(iOS) && canImport(NowPlaying)
        if #available(iOS 27, *), let model = modern as? ModernNowPlaying {
            model.update(id: id, title: title, artist: artist, albumName: albumName, duration: duration,
                         artworkData: artworkData, thumbnailUrl: thumbnailUrl,
                         isPlaying: isPlaying, position: position)
            return
        }
#endif
        let key = id
        if metadataKey != key {
            metadataKey = key
            artwork = nil
            artworkURL = nil
            lastRequestedURL = nil
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: artist,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(PlatformSettings.shared.getFloat(key: "playback_speed", default: 1)) : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        // QueueEntry.albumName ist optional. Fehlende Albumdaten dürfen
        // weder einen Typfehler noch eine leere System-Metadatenzeile erzeugen.
        if let albumName, !albumName.isEmpty {
            info[MPMediaItemPropertyAlbumTitle] = albumName
        }
        if let position {
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = position
        } else if let old = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyElapsedPlaybackTime] {
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = old
        }
        if lastRequestedURL != thumbnailUrl { lastRequestedURL = nil }
        if let item = artworkFromBytes(artworkData) {
            info[MPMediaItemPropertyArtwork] = item
            artworkURL = thumbnailUrl
            lastRequestedURL = thumbnailUrl
        } else if let artwork, artworkURL == thumbnailUrl {
            info[MPMediaItemPropertyArtwork] = artwork
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
#if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
#endif
        if let thumbnailUrl, !thumbnailUrl.isEmpty, artworkData == nil,
           artworkURL != thumbnailUrl, lastRequestedURL != thumbnailUrl {
            fetchArtwork(
                id: id, url: thumbnailUrl, title: title, artist: artist,
                duration: duration, isPlaying: isPlaying
            )
        }
    }

    func updateCommands(canNext: Bool, canPrevious: Bool, canSeek: Bool) {
#if os(iOS) && canImport(NowPlaying)
        if #available(iOS 27, *), let model = modern as? ModernNowPlaying {
            model.canNext = canNext
            model.canPrevious = canPrevious
            model.canSeek = canSeek
            return
        }
#endif
        let commands = MPRemoteCommandCenter.shared()
        commands.nextTrackCommand.isEnabled = canNext
        commands.previousTrackCommand.isEnabled = canPrevious
        commands.changePlaybackPositionCommand.isEnabled = canSeek
    }

    func update(position: Double) {
#if os(iOS) && canImport(NowPlaying)
        if #available(iOS 27, *), let model = modern as? ModernNowPlaying {
            model.updatePosition(position)
            return
        }
#endif
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = position
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    func updateRate(_ rate: Double, position: Double? = nil) {
#if os(iOS) && canImport(NowPlaying)
        if #available(iOS 27, *), let model = modern as? ModernNowPlaying {
            model.updateRate(rate, position: position)
            return
        }
#endif
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPNowPlayingInfoPropertyPlaybackRate] = rate
        if let position {
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = position
        }
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
#if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = rate > 0 ? .playing : .paused
#endif
    }

    /// Called after audio activation and engine playback have succeeded.
    func playbackDidStart() {
#if os(iOS) && canImport(NowPlaying)
        if #available(iOS 27, *), let model = modern as? ModernNowPlaying {
            model.playbackDidStart()
        }
#endif
        requestPrimaryIfPossible(reason: "playback")
    }

    func requestPrimaryIfPossible(reason: String = "foreground") {
#if os(iOS) && canImport(NowPlaying)
        if #available(iOS 27, *), let model = modern as? ModernNowPlaying {
            model.requestPrimaryIfPossible(reason: reason)
        }
#endif
    }

    func audioSessionUnavailable() {
#if os(iOS) && canImport(NowPlaying)
        if #available(iOS 27, *), let model = modern as? ModernNowPlaying {
            model.suspendClaims()
        }
#endif
    }

    func stop() {
#if os(iOS) && canImport(NowPlaying)
        if #available(iOS 27, *), let model = modern as? ModernNowPlaying {
            model.stop()
            // A suspended framework call can retain the old representation.
            // It must never observe metadata or deliver commands for new play.
            resetModernModel()
            return
        }
#endif
        lastRequestedURL = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
#if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = .stopped
#endif
    }

    private func artworkFromBytes(_ data: Data?) -> MPMediaItemArtwork? {
        guard let data else { return nil }
#if os(iOS)
        guard let image = UIImage(data: data) else { return nil }
        let size = image.size
        let item = MPMediaItemArtwork(boundsSize: size) { _ in image }
        artwork = item
        return item
#else
        guard let image = NSImage(data: data) else { return nil }
        let size = image.size
        let item = MPMediaItemArtwork(boundsSize: size) { requested in
            let canvas = NSImage(size: requested)
            canvas.lockFocus()
            image.draw(in: NSRect(origin: .zero, size: requested))
            canvas.unlockFocus()
            return canvas
        }
        artwork = item
        return item
#endif
    }

    /// Fetch the thumbnail off-main, then publish it. `lastRequestedURL` is
    /// the in-flight cache key so a later track cannot land artwork on this one.
    private func fetchArtwork(
        id: String, url: String, title: String, artist: String, duration: Double, isPlaying: Bool
    ) {
        lastRequestedURL = url
        let sized = SharedArtwork.sized(url, 544) ?? url
        let headers = LocalArtwork.isReference(sized) ? [:] : WebDavBridge.shared.playbackHeaders(fileUrl: sized)
        Task.detached(priority: .utility) { [weak self] in
            guard let data = await ArtworkRequests.shared.data(url: sized, headers: headers),
                  !data.isEmpty else { return }
            await MainActor.run { [weak self] in
                guard let self, self.metadataKey == id, self.lastRequestedURL == url else { return }
                guard let item = self.artworkFromBytes(data) else { return }
                self.artworkURL = url
                var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                info[MPMediaItemPropertyArtwork] = item
                info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
                MPNowPlayingInfoCenter.default().nowPlayingInfo = info
            }
        }
    }
}

#if os(iOS) && canImport(NowPlaying)
/// iOS 27 publishes an explicit media session, including its playback state.
/// Keep it separate from the legacy MediaPlayer path: Apple says not to publish
/// the same local playback through both APIs.
@available(iOS 27, *)
@Observable
@MainActor
private final class ModernNowPlaying: MediaSessionRepresentable {
    let id = "redbit-player-\(UUID().uuidString)"
    weak var delegate: NowPlayingController?
    var title = ""
    var artist = ""
    var albumName = ""
    var duration: Double = 0
    @ObservationIgnored private var playback = NowPlayingPlaybackState()
    // Observe the actual framework value. Getters must not mutate diagnostic
    // state or accidentally make command availability depend on playback.
    private(set) var playbackSnapshot: MediaPlaybackSnapshot?
    var position: Double { playback.position }
    var rate: Double { playback.rate }
    var preparing: Bool { playback.preparing }
    var artworkData: Data?
    var artworkURL: String?
    var canNext = false
    var canPrevious = false
    var canSeek = false
    var contentID: String?
    @ObservationIgnored private var lastSnapshotState: String?
    @ObservationIgnored private lazy var lifecycle = NowPlayingLifecycle(
        makeSession: { [weak self] in
            guard let self else { return nil }
            return ModernNowPlayingSession(MediaSession(self))
        },
        audioReady: { AudioSessionManager.isActive },
        // Control Center makes a foreground app inactive. It is still in the
        // foreground; native selection there must not be treated as background.
        foreground: { UIApplication.shared.applicationState != .background },
        log: { message in
            PlaybackDebugLog.shared.record(message)
            NSLog("[RED Bit] %@", message)
        }
    )

    var content: (any MediaContentRepresentable)? {
        guard let contentID else { return nil }
        let imageData = artworkData
        let imageURL = artworkURL
        let artwork: Artwork? = (imageData != nil || imageURL != nil)
            ? Artwork(id: "\(contentID)|\(imageURL ?? "embedded")") { _ in
                if let imageData { return try ArtworkRepresentation(data: imageData) }
                guard let imageURL
                else { throw ArtworkRepresentation.ArtworkRepresentationError.noRepresentationAvailable }
                let sized = SharedArtwork.sized(imageURL, 544) ?? imageURL
                let headers = LocalArtwork.isReference(sized) ? [:] : WebDavBridge.shared.playbackHeaders(fileUrl: sized)
                guard let data = await ArtworkRequests.shared.data(url: sized, headers: headers)
                else { throw ArtworkRepresentation.ArtworkRepresentationError.noRepresentationAvailable }
                return try ArtworkRepresentation(data: data)
            }
            : nil
        return MusicContent(
            id: contentID, songTitle: title, artistName: artist,
            albumName: albumName, type: .audio,
            duration: duration > 0 ? .finite(duration) : nil,
            artwork: artwork
        )
    }

    private func publishPlayback(_ value: NowPlayingPlaybackState) {
        playback = value
        guard contentID != nil else {
            playbackSnapshot = nil
            return
        }
        let state = value.preparing ? "buffering" : (value.rate > 0 ? "playing" : "paused")
        let snapshot = MediaPlaybackSnapshot(
            state: value.preparing ? .buffering : (value.rate > 0 ? .playing(rate: Float(value.rate)) : .paused),
            elapsedTime: value.position, timestamp: value.timestamp
        )
        if playbackSnapshot != snapshot { playbackSnapshot = snapshot }
        if lastSnapshotState != state {
            lastSnapshotState = state
            record("snapshot published state=\(state) position=\(value.position)")
        }
    }

    var commands: [MediaCommand] {
        return [
            .play { [weak self] in
                guard let self else { throw CancellationError() }
                try await self.performPlay()
            },
            .pause { [weak self] in try self?.perform("pause", action: self?.delegate?.onPause) },
            .next { [weak self] in try self?.perform("next", action: self?.delegate?.onNext) }.enabled(canNext),
            .previous { [weak self] in try self?.perform("previous", action: self?.delegate?.onPrevious) }.enabled(canPrevious),
            .seekToPosition { [weak self] seconds in
                guard let self else { throw CancellationError() }
                try self.perform("seek position=\(seconds)", action: self.delegate?.onSeek.map { seek in { seek(seconds) } })
            }.enabled(canSeek),
        ]
    }

    private func performPlay() async throws {
        guard let contentID, let action = delegate?.onPlayAsync else {
            throw CancellationError()
        }
        record("command received play")
        do {
            try await NowPlayingCommandCompletion.perform(action: action) {
                self.contentID == contentID && self.rate > 0 && !self.preparing
            }
            record("command completed play")
        } catch {
            record("command failed play: \(error)")
            throw error
        }
    }

    private func perform(_ command: String, action: (() -> Void)?) throws {
        guard contentID != nil, let action else {
            record("command rejected \(command): inactive session or missing handler")
            throw CancellationError()
        }
        record("command received \(command)")
        action()
        record("command dispatched \(command)")
    }

    private func record(_ event: String) {
        let message = "Now Playing \(event) session=\(id) content=\(contentID ?? "none") "
            + "rate=\(rate) preparing=\(preparing) appState=\(UIApplication.shared.applicationState.rawValue)"
        PlaybackDebugLog.shared.record(message)
        NSLog("[RED Bit] %@", message)
    }

    func prepare(id: String, title: String, artist: String, albumName: String?, duration: Double,
                 artworkData: Data?, thumbnailUrl: String?, position: Double,
                 canNext: Bool, canPrevious: Bool, canSeek: Bool) {
        update(id: id, title: title, artist: artist, albumName: albumName, duration: duration,
               artworkData: artworkData, thumbnailUrl: thumbnailUrl,
               isPlaying: false, position: position)
        self.canNext = canNext
        self.canPrevious = canPrevious
        self.canSeek = canSeek
        // Ordinary resume keeps the published paused snapshot until playback
        // actually starts. A buffering snapshot is only needed for registration.
        publishPlayback(playback.updating(preparing: !lifecycle.hasSession))
        lifecycle.prepare()
    }

    func playbackDidStart() {
        publishPlayback(playback.updating(preparing: false))
        lifecycle.update(contentID: contentID, playing: rate > 0)
        record("audio playback started")
    }

    func update(id: String, title: String, artist: String, albumName: String?, duration: Double,
                artworkData: Data?, thumbnailUrl: String?, isPlaying: Bool,
                position: Double?) {
        let elapsed = position ?? (contentID == id ? nil : 0)
        contentID = id
        self.title = title
        self.artist = artist
        self.albumName = albumName ?? ""
        self.duration = duration
        self.artworkData = artworkData
        self.artworkURL = thumbnailUrl
        let speed = Double(PlatformSettings.shared.getFloat(key: "playback_speed", default: 1))
        updateRate(isPlaying ? speed : 0, position: elapsed)
    }

    func updateRate(_ rate: Double, position: Double? = nil) {
        let validRate = rate.isFinite ? max(0, rate) : 0
        // One write publishes a consistent state/time pair. Unchanged metadata
        // keeps the original timestamp instead of restarting native progress.
        publishPlayback(playback.updating(rate: validRate, position: position))
        lifecycle.update(contentID: contentID, playing: self.rate > 0)
    }

    func updatePosition(_ position: Double) {
        publishPlayback(playback.updating(position: position))
    }

    func requestPrimaryIfPossible(reason: String) {
        lifecycle.request(reason: reason)
    }

    func suspendClaims() {
        lifecycle.suspend()
    }

    func stop() {
        lifecycle.stop()
        playback = NowPlayingPlaybackState()
        playbackSnapshot = nil
        title = ""
        albumName = ""
        contentID = nil
    }

#if DEBUG
    /// Exercise the actual SDK adapter's observation dependencies, without
    /// creating another media session or touching the user's audio session.
    static func verifyObservation() -> [String: Bool] {
        let model = ModernNowPlaying()
        model.update(id: "observation-fixture", title: "Fixture", artist: "Fixture", albumName: "Fixture Album", duration: 40,
                     artworkData: nil, thumbnailUrl: nil, isPlaying: true, position: 2)
        let snapshotChanged = Mutex(false)
        let commandsChanged = Mutex(false)
        withObservationTracking { _ = model.playbackSnapshot } onChange: {
            snapshotChanged.withLock { $0 = true }
        }
        withObservationTracking { _ = model.commands } onChange: {
            commandsChanged.withLock { $0 = true }
        }
        model.updateRate(0, position: 2)
        var checks = [
            "observation.pauseSnapshot": snapshotChanged.withLock { $0 },
            "observation.pauseKeepsCommands": !commandsChanged.withLock { $0 },
            "observation.pausedValue": model.playbackSnapshot == MediaPlaybackSnapshot(
                state: .paused, elapsedTime: 2, timestamp: model.playback.timestamp)
        ]
        let positionChangedCommands = Mutex(false)
        withObservationTracking { _ = model.commands } onChange: {
            positionChangedCommands.withLock { $0 = true }
        }
        model.updatePosition(3)
        checks["observation.positionKeepsCommands"] = !positionChangedCommands.withLock { $0 }
        let resumedSnapshot = Mutex(false)
        withObservationTracking { _ = model.playbackSnapshot } onChange: {
            resumedSnapshot.withLock { $0 = true }
        }
        model.updateRate(1, position: 3)
        checks["observation.resumeSnapshot"] = resumedSnapshot.withLock { $0 }
        checks["observation.playingValue"] = model.playbackSnapshot == MediaPlaybackSnapshot(
            state: .playing(), elapsedTime: 3, timestamp: model.playback.timestamp)
        checks["observation.noPublication"] = !model.lifecycle.hasSession
        return checks
    }
#endif
}

/// Keep framework-specific observation and errors outside the tested policy.
@available(iOS 27, *)
@MainActor
private final class ModernNowPlayingSession: NowPlayingSessionDriver {
    private let session: MediaSession<ModernNowPlaying>
    private var observing = false
    private var lastEligibility = false
    private var lastApplicationPrimary = false
    private var eligibilityChanged: (@MainActor () -> Void)?

    init(_ session: MediaSession<ModernNowPlaying>) { self.session = session }
    var canBecomeApplicationPrimary: Bool { session.canBecomeApplicationPrimary }
    var isApplicationPrimary: Bool { session.isApplicationPrimary }
    var isSystemPrimary: Bool { session.isSystemPrimary }
    func publish() async throws { try await session.requestToBecomeApplicationPrimary() }
    func promote() async throws { try await session.requestToBecomeSystemPrimary() }

    func classify(_ error: Error) -> NowPlayingClaimFailure {
        switch error as? MediaSessionError {
        case .sessionInvalidated: return .invalidated
        case .invalidState: return .ineligible
        default: return .transient
        }
    }

    func observeEligibility(_ changed: @escaping @MainActor () -> Void) {
        observing = true
        lastEligibility = canBecomeApplicationPrimary
        lastApplicationPrimary = isApplicationPrimary
        eligibilityChanged = changed
        observe()
    }

    func stopObserving() {
        observing = false
        eligibilityChanged = nil
    }

    private func observe() {
        guard observing else { return }
        withObservationTracking {
            _ = session.canBecomeApplicationPrimary
            _ = session.isApplicationPrimary
            _ = session.isSystemPrimary
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.observing else { return }
                let eligible = self.canBecomeApplicationPrimary
                let applicationPrimary = self.isApplicationPrimary
                let message = "Now Playing status session=\(self.session.id) eligible=\(eligible) "
                    + "applicationPrimary=\(applicationPrimary) systemPrimary=\(self.isSystemPrimary)"
                PlaybackDebugLog.shared.record(message)
                NSLog("[RED Bit] %@", message)
                // A superseded uncancellable request can steal application
                // primary from the new session. Recover on that status edge;
                // system prominence changes alone never trigger takeover.
                let needsPublication = eligible && (!self.lastEligibility
                    || (self.lastApplicationPrimary && !applicationPrimary))
                self.lastEligibility = eligible
                self.lastApplicationPrimary = applicationPrimary
                self.observe()
                if needsPublication { self.eligibilityChanged?() }
            }
        }
    }
}
#endif

/// Publishes the widget snapshot into the App Group container
/// (spec §3.2 WidgetStatePublisher / §9): ready-to-play semantics, no
/// position, last-played fallback handled widget-side. Artwork crosses as a
/// file (the spec's "size-capped artwork file"), and the whole publish runs
/// off the main thread — preference writes to a group container can stall on
/// container resolution and must never block the UI.
@MainActor
final class WidgetStatePublisher {
    func publish(entry: QueueEntry?, isPlaying: Bool, canNext: Bool, canPrevious: Bool, isLiked: Bool) {
        guard let entry else { return }
        let group = "group.com.babat.bbtbit"
        // Unprovisioned App Groups hang cfprefsd on write — skip when the
        // container is missing rather than compiling DEBUG out entirely.
        guard FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: group
        ) != nil else { return }
        let title = entry.title
        let artist = entry.artist
        let artwork = entry.artworkData
        let artworkURL = Self.artworkFileURL()
        DispatchQueue.global(qos: .utility).async {
            guard let defaults = UserDefaults(suiteName: group) else { return }
            defaults.set(title, forKey: "widget.title")
            defaults.set(artist, forKey: "widget.artist")
            defaults.set(isPlaying, forKey: "widget.playing")
            defaults.set(canNext, forKey: "widget.canNext")
            defaults.set(canPrevious, forKey: "widget.canPrevious")
            defaults.set(isLiked, forKey: "widget.liked")
            if let artwork {
                if let url = artworkURL {
                    try? artwork.write(to: url, options: .atomic)
                    defaults.set(url.path, forKey: "widget.artworkPath")
                }
            } else {
                defaults.removeObject(forKey: "widget.artworkPath")
            }
        }
    }

    nonisolated private static func artworkFileURL() -> URL? {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: "group.com.babat.bbtbit"
        ) else { return nil }
        return container.appendingPathComponent("widget-artwork.jpg")
    }
}
