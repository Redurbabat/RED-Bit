import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

/// Legt die 50 meistgehörten Songs in die Spotlight-Suche des Systems: Wer dort
/// einen Titel tippt, findet ihn mit „RED Bit“ und spielt ihn mit einem Tippen.
/// Nur Titel, Künstler und Album aus den eigenen Hördaten; nichts verlässt das
/// Gerät. Bei jedem Wechsel in den Hintergrund ersetzt, höchstens einmal am Tag.
@MainActor
enum ListeningSpotlight {
    static let domain = "redbit.top-songs"
    private static let prefix = "song:"
    private static let lastKey = "redbit.spotlight.last_index"

    static func refreshIfDue(now: Date = Date()) {
        let last = UserDefaults.standard.double(forKey: lastKey)
        guard now.timeIntervalSince1970 - last > 24 * 60 * 60 else { return }
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: lastKey)

        let songs = ListeningInsights.load(now: now).songs.prefix(50)
        let items = songs.map { song -> CSSearchableItem in
            let attributes = CSSearchableItemAttributeSet(contentType: .audio)
            attributes.title = song.title
            attributes.artist = song.artist
            attributes.album = song.album
            attributes.contentDescription = [song.artist, song.album].compactMap { $0 }.joined(separator: " · ")
            if let art = song.art { attributes.thumbnailURL = URL(string: art) }
            return CSSearchableItem(uniqueIdentifier: prefix + song.id, domainIdentifier: domain, attributeSet: attributes)
        }
        let index = CSSearchableIndex.default()
        index.deleteSearchableItems(withDomainIdentifiers: [domain]) { _ in
            index.indexSearchableItems(Array(items)) { _ in }
        }
    }

    /// Spielt den Song, den jemand in Spotlight angetippt hat.
    static func handle(_ activity: NSUserActivity, controller: PlaybackController) {
        guard let identifier = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
              identifier.hasPrefix(prefix) else { return }
        let id = String(identifier.dropFirst(prefix.count))
        guard let song = ListeningInsights.load().songs.first(where: { $0.id == id }) else { return }
        let entry = QueueEntry.youtube(
            videoId: song.id, title: song.title, artist: song.artist,
            thumbnailUrl: song.art, albumName: song.album,
            artistId: song.artistId, albumId: song.albumId
        )
        controller.play([entry], at: 0, context: "Spotlight")
    }
}
