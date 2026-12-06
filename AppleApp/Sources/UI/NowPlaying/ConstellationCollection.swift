import Foundation
import Observation
import SwiftUI
import BitChordShared

/// Ein gesichertes Sternbild aus der Lyrics-Konstellation, pro Titel höchstens einmal.
struct SavedConstellation: Codable, Identifiable, Hashable {
    var id: UUID
    var trackKey: String
    var title: String
    var artist: String
    var savedAt: Date
    var stars: [Star]
}

/// Ein Stern im Sternbild. `x` und `y` liegen normiert im Bereich 0 bis 1.
struct Star: Codable, Hashable {
    var x: Double
    var y: Double
    /// Radius in Punkten, abhängig von der Wortlänge.
    var size: Double
}

extension SavedConstellation {
    /// Höchstens so viele Sterne pro Sternbild, damit Raster und Speicher klein bleiben.
    static let maximumStarCount = 60

    /// Stabile Sternenanordnung aus den Wörtern der Lyrics.
    ///
    /// Gleiche Wörter in gleicher Reihenfolge ergeben immer dieselbe Anordnung. Dafür
    /// wird kein `hashValue` verwendet, weil Swift ihn pro Prozessstart neu zufällig setzt.
    static func makeStars(fromWords words: [String]) -> [Star] {
        words.prefix(maximumStarCount).enumerated().map { index, word in
            let seed = stableHash(word) &+ (UInt64(index) &* 0x9E37_79B9_7F4A_7C15)
            let x = 0.06 + 0.88 * unit(seed)
            let y = 0.08 + 0.84 * unit(seed &+ 1)
            let length = Double(min(word.unicodeScalars.count, 12))
            return Star(x: x, y: y, size: 1.0 + 2.0 * length / 12.0)
        }
    }

    /// FNV-1a über die Unicode-Skalare eines Wortes.
    private static func stableHash(_ word: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for scalar in word.unicodeScalars {
            hash ^= UInt64(scalar.value)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return hash
    }

    /// Deterministische Zahl in 0..<1 (SplitMix64).
    private static func unit(_ seed: UInt64) -> Double {
        var z = seed &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / 9_007_199_254_740_992.0
    }
}

/// Sammlung gesicherter Sternbilder, gespeichert als JSON im Application-Support-Ordner.
@MainActor
@Observable
final class ConstellationCollectionStore {
    static let shared = ConstellationCollectionStore()

    private(set) var items: [SavedConstellation] = []
    private let fileURL: URL

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BitChord", isDirectory: true)
        fileURL = support.appendingPathComponent("constellations.json")
        load()
    }

    /// Sichert das Sternbild eines Titels. Erneutes Speichern ersetzt den alten Eintrag.
    func save(trackKey: String, title: String, artist: String, lines: [LyricLineDto]) {
        let stars = SavedConstellation.makeStars(fromWords: Self.words(from: lines))
        guard !stars.isEmpty else { return }
        let item = SavedConstellation(
            id: UUID(),
            trackKey: trackKey,
            title: title,
            artist: artist,
            savedAt: Date(),
            stars: stars
        )
        items.removeAll { $0.trackKey == trackKey }
        items.insert(item, at: 0)
        try? persist()
    }

    func remove(_ constellation: SavedConstellation) {
        items.removeAll { $0.id == constellation.id }
        try? persist()
    }

    /// Wörter aller Zeilen in Reihenfolge. Zeilen ohne Wortzeiten zählen ihre Leerzeichen-Wörter.
    static func words(from lines: [LyricLineDto]) -> [String] {
        lines.flatMap { line -> [String] in
            let source = line.words.isEmpty
                ? line.text.split(separator: " ").map(String.init)
                : line.words.map(\.text)
            return source
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && $0 != "♪" }
        }
    }

    /// Eine defekte oder fehlende Datei ergibt eine leere Sammlung.
    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([SavedConstellation].self, from: data) else { return }
        items = decoded
    }

    private func persist() throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(items).write(to: fileURL, options: .atomic)
    }
}

/// Statisches Sternbild-Vorschaubild mit Titel und Künstler. Keine Animation.
struct ConstellationThumbnail: View {
    let constellation: SavedConstellation
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Canvas { context, size in
                draw(&context, size: size)
            }
            .aspectRatio(1, contentMode: .fit)
            .background(backgroundColor)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(constellation.title)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                Text(constellation.artist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Constellation of \(constellation.title)"))
    }

    /// Bei Reduce Transparency ohne halbtransparente Flächen.
    private var backgroundColor: Color {
        reduceTransparency ? Color(white: 0.06) : Color.black.opacity(0.55)
    }

    private func tint(_ alpha: Double) -> Color {
        reduceTransparency ? .white : .white.opacity(alpha)
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize) {
        let points = constellation.stars.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        guard !points.isEmpty else { return }

        var path = Path()
        path.move(to: points[0])
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        context.stroke(path, with: .color(tint(0.35)), lineWidth: 1)

        for (star, point) in zip(constellation.stars, points) {
            let r = star.size
            context.fill(
                Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2)),
                with: .color(tint(0.9))
            )
        }
    }
}

/// Raster aller gesicherten Sternbilder mit Löschen per Kontextmenü.
struct ConstellationCollectionView: View {
    @State private var store = ConstellationCollectionStore.shared

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 16)]

    var body: some View {
        Group {
            if store.items.isEmpty {
                EmptyStateView(
                    icon: Image(systemName: "star.circle"),
                    title: "No constellations yet",
                    subtitle: "Open the lyrics constellation for a song and save it."
                )
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 20) {
                        ForEach(store.items) { constellation in
                            ConstellationThumbnail(constellation: constellation)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        store.remove(constellation)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                        }
                    }
                    .padding(24)
                }
            }
        }
        .navigationTitle("Constellations")
    }
}
