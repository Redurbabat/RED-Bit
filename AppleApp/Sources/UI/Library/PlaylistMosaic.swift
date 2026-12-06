import SwiftUI

/// Automatisches Cover für Playlists ohne eigenes Bild: vier verschiedene
/// Songcover als 2×2-Raster, bei weniger als vier das erste Cover, ohne Cover
/// das Listensymbol.
struct PlaylistMosaic: View {
    let urls: [String?]
    var side: CGFloat = 44

    /// Die ersten vier unterschiedlichen Coveradressen in Playlist-Reihenfolge.
    private var distinct: [String] {
        var seen = Set<String>()
        return urls.compactMap { $0 }.filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(4).map { $0 }
    }

    var body: some View {
        let covers = distinct
        Group {
            if covers.count >= 4 {
                let half = side / 2
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        ArtworkView(url: covers[0], data: nil, side: half)
                        ArtworkView(url: covers[1], data: nil, side: half)
                    }
                    HStack(spacing: 0) {
                        ArtworkView(url: covers[2], data: nil, side: half)
                        ArtworkView(url: covers[3], data: nil, side: half)
                    }
                }
            } else if let first = covers.first {
                ArtworkView(url: first, data: nil, side: side)
            } else {
                Image(systemName: "music.note.list")
                    .font(.system(size: side * 0.4))
                    .foregroundStyle(.secondary)
                    .frame(width: side, height: side)
                    .background(.quaternary)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * 0.14, style: .continuous))
        .accessibilityHidden(true)
    }
}
