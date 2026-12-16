import Foundation

enum ShazamSyncIdentity {
    static func playlistID(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        func valid(_ id: String) -> Bool {
            id.utf8.count == 22 && id.utf8.allSatisfy {
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
            }
        }
        if valid(value) { return value }
        let prefix = "spotify:playlist:"
        if value.hasPrefix(prefix) {
            let id = String(value.dropFirst(prefix.count))
            return valid(id) ? id : nil
        }
        guard let url = URLComponents(string: value), url.scheme == "https",
              url.host?.lowercased() == "open.spotify.com",
              url.user == nil, url.password == nil, url.port == nil else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        let path = parts.first?.hasPrefix("intl-") == true ? Array(parts.dropFirst()) : parts
        guard path.count == 2, path[0] == "playlist", valid(path[1]) else { return nil }
        return path[1]
    }

    static func trackID(title: String, artist: String, durationMs: Int64) -> String {
        func normalize(_ s: String) -> String {
            s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                .lowercased().precomposedStringWithCanonicalMapping
        }
        let fields = [normalize(title), normalize(artist), String(max(0, durationMs) / 1000)]
        let key = fields.map { "\($0.utf8.count):\($0)" }.joined()
        return "shazam:" + Data(key.utf8).base64EncodedString()
    }
}
