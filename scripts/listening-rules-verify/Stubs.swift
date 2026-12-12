import Foundation

// Minimale Nachbildung der App-Typen, die ListeningRules.swift braucht.
// Felder wie in AppleApp/Sources/PlaybackSession/ListeningStore.swift und PlayHistoryLog.swift.
final class ListeningStore {
    struct Track {
        var id: String
        var title: String
        var artist: String
        var art: String?
        var ms: Double
        var plays: Int
    }

    struct NameEntry {
        var name: String
        var art: String?
        var ms: Double
        var plays: Int
    }

    struct StoredBucket {
        var month: String
        var tracks: [Track] = []
        var artists: [NameEntry] = []
        var dayTracks: [String: [Track]]? = nil
    }
}

struct PlayEvent {
    let trackId: String
    var title: String
    var artist: String
    let start: Double
    var skipped: Bool = false

    var startDate: Date { Date(timeIntervalSince1970: start / 1000) }
}
