import SwiftUI

/// Zeigt, wie viel Speicherplatz die lokalen Zwischenspeicher und Modelle belegen.
/// Reine Anzeige: Löschen bleibt bei den Knöpfen unter Speicher in den Einstellungen.
struct StorageOverviewView: View {
    private enum Category: CaseIterable {
        case songCache, downloads, imageCache, aiModels

        var title: LocalizedStringKey {
            switch self {
            case .songCache: "Song Cache"
            case .downloads: "Downloads"
            case .imageCache: "Image Cache"
            case .aiModels: "AI Models"
            }
        }
    }

    /// Nil, solange die Größen berechnet werden.
    @State private var sizes: [Category: Int64]?

    var body: some View {
        Form {
            Section {
                ForEach(Category.allCases, id: \.self) { category in
                    LabeledContent(category.title) {
                        sizeText(sizes?[category])
                    }
                }
                LabeledContent("Total") {
                    sizeText(sizes.map { $0.values.reduce(0, +) })
                }
            } footer: {
                Text("Sizes are calculated when this page opens and can change during playback.")
            }
        }
        .navigationTitle("Storage Overview")
        .task { sizes = await loadSizes() }
    }

    @ViewBuilder
    private func sizeText(_ bytes: Int64?) -> some View {
        if let bytes {
            Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                .monospacedDigit()
        } else {
            ProgressView()
        }
    }

    /// Die Ordner kommen aus den vorhandenen Speicherorten; die Summen werden
    /// außerhalb des Main-Threads gebildet.
    private func loadSizes() async -> [Category: Int64] {
        let songFolder = await StreamFileCache.shared.folder
        let downloadFolder = await MainActor.run { DownloadStore.shared.folder }
        let imageFolder = DiskCache.cachesSubfolder("images")
        let modelFolder = await MainActor.run { AutomixModelStore.defaultDirectory }
        return await Task.detached(priority: .utility) { () -> [Category: Int64] in
            [
                .songCache: storageSize(of: songFolder),
                .downloads: storageSize(of: downloadFolder),
                .imageCache: storageSize(of: imageFolder),
                .aiModels: storageSize(of: modelFolder)
            ]
        }.value
    }
}

/// Belegter Speicher eines Ordners, rekursiv. Fehlt der Ordner, ist die Größe 0.
/// Synchron, damit die Enumeration nicht in einem asynchronen Kontext läuft.
private func storageSize(of folder: URL) -> Int64 {
    let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
    guard let enumerator = FileManager.default.enumerator(
        at: folder,
        includingPropertiesForKeys: keys,
        options: [],
        errorHandler: nil
    ) else { return 0 }
    var total: Int64 = 0
    for case let url as URL in enumerator {
        guard let values = try? url.resourceValues(forKeys: Set(keys)),
              values.isRegularFile == true else { continue }
        total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
    }
    return total
}
