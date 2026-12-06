import Foundation
import MediaPlayer
import RedBitShared

// Sperrbildschirm und Kontrollzentrum: Lieblingssong, „Nicht mein Ding“,
// offline speichern, Wiederholen und Zufall.
extension PlaybackController {
    func wireLockScreenFeedback() {
        nowPlaying.onLike = { [weak self] in
            guard let self else { return }
            self.toggleLike()
            self.syncLockScreenFeedback(force: true)
        }
        nowPlaying.onDislike = { [weak self] in self?.dislikeFromLockScreen() }
        nowPlaying.onBookmark = { [weak self] in
            guard let self, let entry = self.current else { return }
            if !DownloadStore.shared.isDownloaded(entry) { _ = self.downloadCurrent() }
            self.syncLockScreenFeedback(force: true)
        }
        nowPlaying.onRepeatMode = { [weak self] type in
            guard let self else { return }
            let wanted: RepeatMode = switch type {
            case .one: .one
            case .all: .all
            default: .off
            }
            // Über cycleRepeat, damit AutoPlay-Titel wie in der App gesichert
            // und zurückgelegt werden.
            for _ in 0..<RepeatMode.allCases.count where self.repeatMode != wanted {
                self.cycleRepeat()
            }
            self.syncLockScreenFeedback(force: true)
        }
        nowPlaying.onShuffleMode = { [weak self] on in
            guard let self else { return }
            if self.shuffleEnabled != on { self.toggleShuffle() }
            self.syncLockScreenFeedback(force: true)
        }
    }

    /// „Nicht mein Ding“: Daumen runter und weiter zum nächsten Song. Ein
    /// zweiter Tipp nimmt die Bewertung zurück und überspringt nicht.
    func dislikeFromLockScreen() {
        guard let videoId = current?.videoId else { return }
        let wasDisliked = LibraryActions.cachedLike(videoId) == "DISLIKE"
        Task { @MainActor [weak self] in
            guard let self else { return }
            let failure = await self.rateTrack(videoId: videoId, status: wasDisliked ? "INDIFFERENT" : "DISLIKE")
            if let failure { self.lastError = failure; return }
            if !wasDisliked, self.current?.videoId == videoId { self.next() }
            self.syncLockScreenFeedback(force: true)
        }
    }

    /// Einmal pro Sekunde oder sofort nach einem Befehl. Der Offline-Zustand
    /// berührt das Dateisystem und wird deshalb nicht im 4-Hz-Takt gelesen.
    func syncLockScreenFeedback(force: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        let changed = lockScreenFeedbackEntryID != current?.id
        guard force || changed || now - lockScreenFeedbackSyncedAt >= 1 else { return }
        lockScreenFeedbackSyncedAt = now
        lockScreenFeedbackEntryID = current?.id
        let rating = current?.videoId.map { LibraryActions.cachedLike($0) }
        let repeatType: MPRepeatType = switch repeatMode {
        case .off: .off
        case .all: .all
        case .one: .one
        }
        nowPlaying.updateFeedback(
            liked: rating == "LIKE",
            disliked: rating == "DISLIKE",
            saved: current.map { DownloadStore.shared.isDownloaded($0) } ?? false,
            repeatType: repeatType,
            shuffle: shuffleEnabled
        )
    }
}
