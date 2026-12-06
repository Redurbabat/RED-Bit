import SwiftUI
import Observation
import BitChordShared

/// Ein lokaler Ordner, der Konto-Playlists auf diesem Gerät gruppiert. Der
/// YouTube-Konto bleibt unverändert: eine Playlist wird nur in dieser
/// Bibliothek einsortiert.
struct PlaylistFolder: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var playlistIds: [String]
}

/// Hält die Ordner als JSON in den Einstellungen. Beschädigte Daten ergeben
/// eine leere Liste statt eines Absturzes.
@MainActor
@Observable
final class PlaylistFolderStore {
    static let shared = PlaylistFolderStore()

    private static let settingsKey = "playlist_folders"

    private(set) var folders: [PlaylistFolder] = []

    private init() {
        folders = Self.decode(PlatformSettings.shared.getString(key: Self.settingsKey, default: ""))
    }

    /// Legt einen Ordner an. Ein leerer oder nur aus Leerzeichen bestehender
    /// Name wird abgelehnt und ergibt nil.
    @discardableResult
    func create(name: String) -> PlaylistFolder? {
        guard let cleaned = Self.cleaned(name) else { return nil }
        let folder = PlaylistFolder(id: UUID(), name: cleaned, playlistIds: [])
        folders.append(folder)
        persist()
        return folder
    }

    /// Benennt einen Ordner um. Ein leerer Name wird abgelehnt.
    @discardableResult
    func rename(_ folder: PlaylistFolder, to name: String) -> Bool {
        guard let cleaned = Self.cleaned(name),
              let index = folders.firstIndex(where: { $0.id == folder.id }) else { return false }
        folders[index].name = cleaned
        persist()
        return true
    }

    /// Löscht einen Ordner. Seine Playlists kehren ins Haupt-Raster zurück.
    func delete(_ folder: PlaylistFolder) {
        folders.removeAll { $0.id == folder.id }
        persist()
    }

    /// Ordnet eine Playlist einem Ordner zu oder nimmt sie heraus. Eine
    /// Playlist liegt höchstens in einem Ordner.
    func setMembership(playlistId: String, folderId: UUID, isMember: Bool) {
        guard let index = folders.firstIndex(where: { $0.id == folderId }) else { return }
        if isMember {
            for other in folders.indices where other != index {
                folders[other].playlistIds.removeAll { $0 == playlistId }
            }
            if !folders[index].playlistIds.contains(playlistId) {
                folders[index].playlistIds.append(playlistId)
            }
        } else {
            folders[index].playlistIds.removeAll { $0 == playlistId }
        }
        persist()
    }

    func folderId(containing playlistId: String) -> UUID? {
        folders.first { $0.playlistIds.contains(playlistId) }?.id
    }

    private func persist() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(folders),
              let text = String(data: data, encoding: .utf8) else { return }
        PlatformSettings.shared.putString(key: Self.settingsKey, value: text)
    }

    private static func decode(_ text: String) -> [PlaylistFolder] {
        guard !text.isEmpty, let data = text.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([PlaylistFolder].self, from: data) else { return [] }
        return decoded
    }

    private static func cleaned(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Die Anzahl einer Playlist-Gruppe mit ausgeschriebenen Katalogschlüsseln,
/// damit Singular und Plural jeweils übersetzt werden.
struct PlaylistCountText: View {
    let count: Int

    var body: some View {
        if count == 1 {
            Text("1 playlist")
        } else {
            Text("\(count) playlists")
        }
    }
}

/// Die Ordner-Kachel im Playlists-Raster: Ordnersymbol, Name und Anzahl.
struct PlaylistFolderTile: View {
    let folder: PlaylistFolder

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "folder.fill")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
                .frame(maxWidth: .infinity)
                .frame(height: 160)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(folder.name)
                .font(.callout.weight(.semibold))
                .lineLimit(1)
            PlaylistCountText(count: folder.playlistIds.count)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: 160, alignment: .leading)
        .contentShape(.rect)
    }
}

/// Die Playlists eines Ordners im Raster der Shelf-Karten. Über das Menü
/// lassen sich Ordner umbenennen und löschen; „Playlists bearbeiten“ zeigt alle
/// Konto-Playlists mit Häkchen.
struct PlaylistFolderDetailView: View {
    let folderId: UUID
    /// Alle Playlists des Kontos, wie der Playlists-Shelf sie liefert.
    let playlists: [ShelfCard]
    @State private var folderStore = PlaylistFolderStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showEditPlaylists = false
    @State private var showRename = false
    @State private var renameText = ""
    @State private var showDeleteConfirmation = false

    private var folder: PlaylistFolder? {
        folderStore.folders.first { $0.id == folderId }
    }

    private var members: [ShelfCard] {
        guard let folder else { return [] }
        return playlists.filter { card in
            guard let browseId = card.browseId else { return false }
            return folder.playlistIds.contains(browseId)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Button("Edit Playlists", systemImage: "checklist") {
                    showEditPlaylists = true
                }
                .buttonStyle(.bordered)
                if members.isEmpty {
                    EmptyStateView(
                        icon: Image(systemName: "folder"),
                        title: "This folder is empty",
                        subtitle: "Use Edit Playlists to add playlists.",
                        buttonTitle: nil, action: nil
                    )
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 180), spacing: 16)], spacing: 20) {
                        ForEach(members) { card in
                            ShelfCardView(card: card)
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        .navigationTitle(folder?.name ?? "")
        .toolbar {
            if folder != nil {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Rename Folder", systemImage: "pencil") {
                            renameText = folder?.name ?? ""
                            showRename = true
                        }
                        Button("Delete Folder", systemImage: "trash", role: .destructive) {
                            showDeleteConfirmation = true
                        }
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                    }
                }
            }
        }
        .alert("Rename Folder", isPresented: $showRename) {
            TextField("Folder name", text: $renameText)
            Button("Rename") {
                if let folder { folderStore.rename(folder, to: renameText) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete Folder?", isPresented: $showDeleteConfirmation, titleVisibility: .visible) {
            Button("Delete Folder", role: .destructive) {
                if let folder {
                    folderStore.delete(folder)
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The playlists stay and return to the overview.")
        }
        .sheet(isPresented: $showEditPlaylists) {
            PlaylistFolderMembershipSheet(folderId: folderId, playlists: playlists)
        }
    }
}

/// Hakt die Konto-Playlists an, die zu einem Ordner gehören. Playlists ohne
/// Browse-Kennung lassen sich nicht einsortieren und fehlen hier.
struct PlaylistFolderMembershipSheet: View {
    let folderId: UUID
    let playlists: [ShelfCard]
    @State private var folderStore = PlaylistFolderStore.shared
    @Environment(\.dismiss) private var dismiss

    private var filable: [ShelfCard] {
        playlists.filter { $0.browseId?.isEmpty == false }
    }

    var body: some View {
        NavigationStack {
            List(filable) { card in
                let browseId = card.browseId ?? ""
                let isMember = folderStore.folders.first { $0.id == folderId }?
                    .playlistIds.contains(browseId) ?? false
                Button {
                    folderStore.setMembership(playlistId: browseId, folderId: folderId, isMember: !isMember)
                } label: {
                    HStack(spacing: 12) {
                        Text(card.title)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Image(systemName: isMember ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isMember ? Color.accentColor : Color.secondary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isMember ? .isSelected : [])
            }
            .navigationTitle("Edit Playlists")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
