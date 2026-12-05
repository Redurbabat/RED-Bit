import SwiftUI
import Observation

/// Ordner für Playlists. Sie gelten nur auf diesem Gerät: YouTube Music kennt
/// keine Ordner, deshalb bleibt das Konto unverändert. Ein Ordner merkt sich
/// die IDs seiner Playlists; gelöschte Playlists fallen beim Anzeigen heraus.
struct PlaylistFolder: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var playlistIds: [String] = []
}

@MainActor @Observable
final class PlaylistFolderStore {
    static let shared = PlaylistFolderStore()
    private static let key = "redbit.playlist_folders"

    private(set) var folders: [PlaylistFolder] = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode([PlaylistFolder].self, from: data) {
            folders = decoded
        }
    }

    /// Alle Playlist-IDs, die in irgendeinem Ordner liegen.
    var filedIds: Set<String> { Set(folders.flatMap(\.playlistIds)) }

    func save(_ folder: PlaylistFolder) {
        // Eine Playlist liegt in höchstens einem Ordner.
        let members = Set(folder.playlistIds)
        for index in folders.indices where folders[index].id != folder.id {
            folders[index].playlistIds.removeAll { members.contains($0) }
        }
        if let index = folders.firstIndex(where: { $0.id == folder.id }) {
            folders[index] = folder
        } else {
            folders.append(folder)
        }
        persist()
    }

    func delete(_ folder: PlaylistFolder) {
        folders.removeAll { $0.id == folder.id }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(folders) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}

/// Die Ordner über dem Playlist-Raster, je einer aufklappbar.
struct PlaylistFoldersSection: View {
    let cards: [ShelfCard]
    @State private var store = PlaylistFolderStore.shared
    @State private var editing: PlaylistFolder?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Folders")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button {
                    editing = PlaylistFolder(name: "")
                } label: {
                    Label("New Folder", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.bordered)
            }
            ForEach(store.folders) { folder in
                let members = folder.playlistIds.compactMap { id in cards.first { $0.id == id } }
                DisclosureGroup {
                    if members.isEmpty {
                        Text("No playlists in this folder yet.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 180), spacing: 16)], spacing: 20) {
                            ForEach(members) { ShelfCardView(card: $0) }
                        }
                        .padding(.top, 8)
                    }
                } label: {
                    HStack(spacing: 10) {
                        PlaylistMosaic(urls: members.map(\.thumbnailUrl), side: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: folder.name).lineLimit(1)
                            Text(members.count == 1 ? LocalizedStringKey("1 playlist") : LocalizedStringKey("\(members.count) playlists"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Menu {
                            Button("Edit Folder", systemImage: "pencil") { editing = folder }
                            Button("Delete Folder", systemImage: "trash", role: .destructive) { store.delete(folder) }
                        } label: {
                            Image(systemName: "ellipsis")
                                .frame(width: 32, height: 32)
                                .contentShape(Rectangle())
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .accessibilityLabel("Folder Options")
                    }
                }
            }
        }
        .sheet(item: $editing) { folder in
            PlaylistFolderEditor(folder: folder, cards: cards) { store.save($0) }
        }
    }
}

/// Name und Inhalt eines Ordners. Löschen geht über das Ordnermenü; die
/// Playlists selbst bleiben dabei erhalten.
private struct PlaylistFolderEditor: View {
    @State var folder: PlaylistFolder
    let cards: [ShelfCard]
    let onSave: (PlaylistFolder) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Folder Name", text: $folder.name)
                }
                Section("Playlists") {
                    ForEach(cards) { card in
                        let included = folder.playlistIds.contains(card.id)
                        Button {
                            if included {
                                folder.playlistIds.removeAll { $0 == card.id }
                            } else {
                                folder.playlistIds.append(card.id)
                            }
                        } label: {
                            HStack {
                                Text(verbatim: card.title).lineLimit(1)
                                Spacer()
                                Image(systemName: included ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(included ? Color.accentColor : .secondary)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(included ? .isSelected : [])
                    }
                }
            }
            .navigationTitle(folder.name.isEmpty ? String(localized: "New Folder") : folder.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        folder.name = folder.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(folder)
                        dismiss()
                    }
                    .disabled(folder.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #endif
    }
}
