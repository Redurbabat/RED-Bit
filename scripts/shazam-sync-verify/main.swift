import Foundation

@main
struct ShazamSyncChecks {
    static func main() {
        let id = "12345678901234567890ab"
        precondition(ShazamSyncIdentity.playlistID(id) == id)
        precondition(ShazamSyncIdentity.playlistID("spotify:playlist:" + id) == id)
        precondition(ShazamSyncIdentity.playlistID("https://open.spotify.com/intl-de/playlist/" + id + "?si=abc") == id)
        precondition(ShazamSyncIdentity.playlistID("https://evil.example/playlist/" + id) == nil)
        precondition(ShazamSyncIdentity.playlistID("https://open.spotify.com/track/" + id) == nil)
        precondition(ShazamSyncIdentity.playlistID("https://open.spotify.com.evil.example/playlist/" + id) == nil)
        let first = ShazamSyncIdentity.trackID(title: "  Song  Name ", artist: "ARTIST", durationMs: 182000)
        let same = ShazamSyncIdentity.trackID(title: "song name", artist: "artist", durationMs: 182999)
        precondition(first == same)
        precondition(first != ShazamSyncIdentity.trackID(title: "song name", artist: "artist", durationMs: 190000))
        precondition(first != ShazamSyncIdentity.trackID(title: "song name", artist: "other artist", durationMs: 182000))
        precondition(ShazamSyncIdentity.trackID(title: "ab", artist: "c", durationMs: 0) != ShazamSyncIdentity.trackID(title: "a", artist: "bc", durationMs: 0))
        print("10 Shazam-Identitaetspruefungen bestanden")
    }
}