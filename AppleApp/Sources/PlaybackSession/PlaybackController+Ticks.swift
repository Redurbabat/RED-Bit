import Foundation
import RedBitShared
import os
#if os(iOS)
import UIKit
#if DEBUG
import AVFoundation
#endif
#else
import AppKit
#endif

// The periodic ticks: sleep, history, scrobbling, listening and widgets.
extension PlaybackController {
    func tickSleep() {
        let mixFinished: Bool
        if smartMixInProgress, let request = automixPreviewRequest, request.incoming.id == current?.id {
            mixFinished = position >= request.incomingWindow.blendStart + request.fade * request.rate
        } else {
            mixFinished = mixFadeUntil.map { isPlaying && Date() >= $0 } ?? false
        }
        if mixFinished {
            self.mixFadeUntil = nil
            smartMixInProgress = false
            automixPreviewRequest = queuedAutomixPreviewRequest
            queuedAutomixPreviewRequest = nil
            // An upgrade that arrived during the ramp was shelved so it would
            // not cut the blend. The new song is on its own now.
            if let entry = current, QualityUpgrade.shelvedFor(entry.id) != nil {
                lookForBetterCopy(entry, codec: "", kbps: nerd?.kbps ?? 0)
            }
        }
    }

    /// Startet den nächsten Song, wenn der laufende kurz vor dem Ende hängen
    /// bleibt und die Engine kein Songende meldet. Ohne diesen Wächter steht
    /// die Musik am Ende jedes betroffenen Songs still, obwohl „spielt“
    /// angezeigt wird.
    func tickTrackEndStall() {
        var key = Hasher()
        key.combine(playGeneration)
        key.combine(current?.id)
        key.combine(loadedSourcePath)
        let eligible = state == .playing && dolbyRenderer == nil
            && !smartMixInProgress && mixFadeUntil == nil
        let now = ProcessInfo.processInfo.systemUptime
        guard trackEndStall.observe(generation: UInt64(bitPattern: Int64(key.finalize())),
                                    position: playbackPosition,
                                    duration: duration, eligible: eligible, now: now) else { return }
        let source = loadedSourcePath ?? ""
        debugLog.record(String(format: "track end stalled at %.3f of %.3fs; advancing", playbackPosition, duration))
        handleTrackEnded(.natural, source: source)
    }

    func tickHistory() {
        guard let id = historyVideoID, !ListeningPrivacy.isActive else { return }
        PlaybackTrackerBridge.shared.onProgress(
            videoId: id,
            positionSeconds: Int64(position)
        )
    }

    func tickScrobble() {
        guard let current, duration > 0, !ListeningPrivacy.isActive else { return }
        let minDur = Double(PlatformSettings.shared.getInt(key: "scrobble_min_duration", default: 30))
        let pct = Double(PlatformSettings.shared.getFloat(key: "scrobble_delay_percent", default: 0.5))
        let maxDelay = Double(PlatformSettings.shared.getInt(key: "scrobble_delay_seconds", default: 180))
        let threshold = min(max(duration * pct, minDur), maxDelay)
        if !scrobbleArmed, position >= minDur {
            scrobbleArmed = true
        }
        if scrobbleArmed, !scrobbleSent, position >= threshold {
            ScrobbleBridge.shared.scrobble(
                artist: scrobbleArtist(for: current), title: current.title, album: current.albumName,
                durationSec: Swift.Int32(duration)
            )
            scrobbleSent = true
        }
    }

    func tickListening() {
        guard let current, !ListeningPrivacy.isActive else { return }
        ListeningStore.shared.onSample(
            id: current.id, title: current.title, artist: current.artist,
            album: current.albumName, albumId: current.albumId, artistId: current.artistId,
            art: current.thumbnailUrl, duration: duration
        )
    }

    func pollWidgetCommands() {
        guard let defaults = UserDefaults(suiteName: "group.com.babat.bbtbit"),
              let cmd = defaults.string(forKey: "widget.command") else { return }
        defaults.removeObject(forKey: "widget.command")
        switch cmd {
        case "toggle": togglePlayPause()
        case "next": next()
        case "previous": previous()
        case "like": toggleLike()
        default: break
        }
    }

    func pauseForBackground() {
        if isPlaying || isBuffering { pausePlayback() }
    }
}
