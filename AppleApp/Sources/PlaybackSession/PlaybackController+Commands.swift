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

// Sleep timer, downloads, AutoMix and Autoplay toggles, and Last.fm.
extension PlaybackController {
    func sleepRemaining(_ deadline: ContinuousClock.Instant) -> Double {
        let parts = ContinuousClock.now.duration(to: deadline).components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }

    func startSleep(minutes: Int) { armSleep(seconds: Double(max(0, minutes)) * 60) }

    /// Gewählte Ausblenddauer des Schlaf-Timers in Sekunden (0 = aus). Standard 30 s.
    var sleepFadeSeconds: Int {
        get { Int(PlatformSettings.shared.getInt(key: "sleep_fade_seconds", default: 30)) }
        set { PlatformSettings.shared.putInt(key: "sleep_fade_seconds", value: Int32(max(0, newValue))) }
    }

    func armSleep(seconds: Double) {
        cancelSleep()
        let deadline = ContinuousClock.now.advanced(by: .seconds(max(0, seconds)))
        sleepDeadline = deadline; sleepSecondsRemaining = Int(seconds.rounded(.up))
        sleepDurationSeconds = max(0, seconds)
        let engine = self.engine
        // Das Ausblenden endet mit dem Timer: nie länger als die Gesamtlaufzeit.
        let fadeWindow = min(Double(sleepFadeSeconds), max(0, seconds))
        sleepTask = Task.detached(priority: .userInitiated) { [weak self, engine] in
            var displayedSeconds = -1
            while !Task.isCancelled {
                let parts = ContinuousClock.now.duration(to: deadline).components
                let remaining = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
                guard !Task.isCancelled else { return }
                if remaining <= 0 {
                    // Output muting does not wait behind a busy UI actor.
                    try? engine.pause()
                    try? engine.setSleepGain(gain: 1)
                    await MainActor.run { [weak self] in
                        guard let self, self.sleepDeadline == deadline else { return }
                        self.sleepDeadline = nil; self.sleepSecondsRemaining = nil; self.sleepDurationSeconds = nil; self.sleepTask = nil
                        self.pausePlayback(releaseAudioSession: true)
                        self.debugLog.record("sleep deadline expired; output paused and gain restored")
                    }
                    return
                }
                // Bei „Aus“ (fadeWindow 0) bleibt die Verstärkung 1 bis zum Ablauf.
                let gain = fadeWindow > 0 ? Float(min(1, remaining / fadeWindow)) : 1
                try? engine.setSleepGain(gain: gain)
                await MainActor.run { [weak self] in
                    guard let self, self.sleepDeadline == deadline else { return }
                    self.dolbyRenderer?.volume = self.targetOutputGain * gain
                }
                let whole = Int(remaining.rounded(.up))
                if whole != displayedSeconds {
                    displayedSeconds = whole
                    Task { @MainActor [weak self] in
                        guard let self, self.sleepDeadline == deadline else { return }
                        self.sleepSecondsRemaining = whole
                    }
                }
                try? await Task.sleep(for: .milliseconds(100), clock: .continuous)
            }
        }
    }

    func startSleepAfterTrack() {
        cancelSleep()
        sleepAfterTrack = true
        queueNextRevision &+= 1
        try? engine.holdTrackEnd(hold: true)
        debugLog.record("sleep armed after effective track end")
    }

    func cancelSleep() {
        sleepTask?.cancel(); sleepTask = nil
        sleepDeadline = nil; sleepSecondsRemaining = nil
        sleepDurationSeconds = nil
        sleepAfterTrack = false
        try? engine.setSleepGain(gain: 1)
        dolbyRenderer?.volume = targetOutputGain
        try? engine.holdTrackEnd(hold: false)
        syncEngineQueueNext()
    }

    func downloadCurrent() -> DownloadStore.RequestResult? {
        guard let current else { return nil }
        return DownloadStore.shared.download(current)
    }

    func playQueueItem(at index: Int) {
        loadCurrent(index)
    }

    func clearUpcoming() {
        guard playingIndex + 1 < queue.count else { return }
        let removed = queue[(playingIndex + 1)...]
        removed.forEach { QualityUpgrade.forget($0.id) }
        queue.removeSubrange((playingIndex + 1)...)
        queueEditRevision &+= 1
        autoplayRefresh.invalidate()
        persistSession()
        syncEngineQueueNext()
        // Im Original wird eine geleerte Autoplay-Queue wieder aufgefüllt,
        // solange die Einstellung aktiv ist und Repeat-All nicht greift.
        if effectiveAutoplayEnabled, repeatMode != .all { maybeAutoplay(force: true) }
    }

    func toggleAutoplay() {
        let party = PartyStore.shared.state
        if party.inParty {
            // Original: Die Party-Einstellung wird vom Server geteilt.
            // Ein gesperrtes Mitglied ändert die lokale Vorgabe nicht.
            guard party.canControl else { return }
            if PartyCoordinator.shared.setAutoplay(enabled: !party.playback.autoplayEnabled) {
                autoplayRefresh.invalidate()
            }
            return
        }
        autoplayEnabled.toggle()
        AppSettings.shared.setAutoplay(value: autoplayEnabled)
        if !autoplayEnabled {
            autoplayRefresh.invalidate()
            // RedBit entfernt beim Abschalten alle noch nicht gehörten
            // automatischen Titel, nicht die manuell hinzugefügte Queue.
            let before = queue.count
            queue = queue.enumerated().filter {
                $0.offset <= playingIndex || !$0.element.fromAutoplay
            }.map(\.element)
            if queue.count != before {
                queueEditRevision &+= 1
                persistSession()
                syncEngineQueueNext()
            }
            // Upstream clears the stash when AutoPlay is switched off mid-loop
            // so ending ALL later does not resurrect dropped suggestions.
            repeatAllStash = []
            repeatAllStashSeed = nil
        } else if repeatMode != .all {
            maybeAutoplay(force: true)
        }
    }

    func toggleAutomix() {
        setAutomixEnabled(!automixEnabled)
    }

    func setAutomixEnabled(_ enabled: Bool) {
        guard automixEnabled != enabled else { return }
        automixEnabled = enabled
        AppSettings.shared.setSmartFadeEnabled(value: enabled)
        Task { [weak self] in
            guard let self else { return }
            await reloadAutomixModels(playbackStarted: self.started)
            if self.automixEnabled { self.syncEngineQueueNext() }
        }
        if !enabled {
            try? engine.cancelAutomixProcessing()
        }
        syncSkipMixEnabled()
        refreshPlaybackRegions()
        syncEngineQueueNext()
        applyListOrder()
    }

    /// Updated by Settings' "Mix on Skip" control.
    func setAutomixOnSkipEnabled(_ enabled: Bool) {
        guard automixOnSkipEnabled != enabled else { return }
        automixOnSkipEnabled = enabled
        PlatformSettings.shared.putBoolean(key: "automix_on_skip", value: enabled)
        syncSkipMixEnabled()
    }

    func syncSkipMixEnabled() {
        let enabled = automixEnabled
            && automixOnSkipEnabled
            && !PartyStore.shared.inParty
            && repeatMode != .one
        engine.setSkipMixEnabled(enabled: enabled)
    }

    func authoriseLastFm() {
        ScrobbleBridge.shared.lastFmAuthUrl(callback: AuthAdapter { ok, message in
            guard ok, let message else { return }
            let parts = message.split(separator: "\n", maxSplits: 1).map(String.init)
            guard parts.count == 2, let url = URL(string: parts[0]) else { return }
            #if os(macOS)
            NSWorkspace.shared.open(url)
            #else
            UIApplication.shared.open(url)
            #endif
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                ScrobbleBridge.shared.lastFmComplete(token: parts[1], callback: AuthAdapter { _, _ in })
            }
        })
    }

    // ---- Engine bridge ------------------------------------------------------
}
