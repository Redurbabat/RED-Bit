import SwiftUI

/// One isolated circular control beside the existing segmented media picker.
struct HomeMusicFilterButton: View {
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(active ? Color.accentColor : Color.primary)
                .frame(width: 44, height: 44)
                .chromeGlass(in: Circle())
                .overlay(alignment: .topTrailing) {
                    if active {
                        Circle().fill(Color.accentColor).frame(width: 8, height: 8)
                            .offset(x: -3, y: 3)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Musikfilter")
        .accessibilityValue(active ? "Aktiv" : "Alle")
        .accessibilityIdentifier("red.home.musicFilter")
    }
}

struct HomeMusicFilterSheet: View {
    @Binding var preferences: HomeMusicPreferences
    let tracks: [QueueEntry]
    let estimates: [String: HomeMusicTags]
    let scanning: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Sprache") {
                    Button { preferences.filter.languages = [] } label: {
                        selection("Alle", selected: preferences.filter.languages.isEmpty)
                    }
                    ForEach(HomeMusicLanguage.allCases) { option in
                        Button {
                            if preferences.filter.languages.contains(option) {
                                preferences.filter.languages.remove(option)
                            } else { preferences.filter.languages.insert(option) }
                        } label: { selection(option.title, selected: preferences.filter.languages.contains(option)) }
                        .accessibilityIdentifier("home.music.language." + option.rawValue)
                    }
                }
                Section("Musikrichtung") {
                    Button { preferences.filter.genres = [] } label: {
                        selection("Alle", selected: preferences.filter.genres.isEmpty)
                    }
                    ForEach(HomeMusicGenre.allCases) { option in
                        Button {
                            if preferences.filter.genres.contains(option) {
                                preferences.filter.genres.remove(option)
                            } else { preferences.filter.genres.insert(option) }
                        } label: { selection(option.title, selected: preferences.filter.genres.contains(option)) }
                        .accessibilityIdentifier("home.music.genre." + option.rawValue)
                    }
                }
                Section {
                    Text("Mehrfachauswahl möglich. Sprache und Musikrichtung werden kombiniert. Unbekannte Titel bleiben ausgeblendet. Sprachhinweise stammen aus gespeicherten Songtexten; Genres aus vorhandenen Künstler-Tags. Beides kann ungenau sein. Kurmandschi, Sorani und Türkisch werden zusätzlich anhand lokaler Sprachmerkmale geschätzt. Unsichere oder fehlende Angaben kannst du selbst zuordnen.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if scanning { ProgressView("Vorhandene Musikdaten prüfen …") }
                }
                Section("Titel zuordnen") {
                    TextField("Titel oder Künstler", text: $query)
                    let matches = tracks.filter { query.isEmpty || ($0.title + " " + $0.artist).localizedCaseInsensitiveContains(query) }
                    ForEach(Array(matches.prefix(100))) { entry in
                        VStack(alignment: .leading, spacing: 7) {
                            Text(entry.title).font(.body).lineLimit(2)
                            Text(entry.artist).font(.caption).foregroundStyle(.secondary)
                            let tags = preferences.tags(for: entry.id, estimates: estimates) ?? .init()
                            Menu {
                                Button("Automatisch") {
                                    var value = preferences.overrides[entry.id] ?? .init()
                                    value.languages = nil; save(value, id: entry.id)
                                }
                                Button("Unbekannt") {
                                    var value = preferences.overrides[entry.id] ?? .init()
                                    value.languages = []; save(value, id: entry.id)
                                }
                                ForEach(HomeMusicLanguage.allCases) { option in
                                    Button {
                                        var value = preferences.overrides[entry.id] ?? .init()
                                        var selected = tags.languages
                                        if selected.contains(option) { selected.remove(option) } else { selected.insert(option) }
                                        value.languages = selected; save(value, id: entry.id)
                                    } label: { selection(option.title, selected: tags.languages.contains(option)) }
                                }
                            } label: {
                                Label(tags.languages.isEmpty ? "Sprache zuordnen" : HomeMusicLanguage.allCases.filter { tags.languages.contains($0) }.map(\.title).joined(separator: ", "), systemImage: "globe")
                            }
                            Menu {
                                Button("Automatisch") {
                                    var value = preferences.overrides[entry.id] ?? .init()
                                    value.genres = nil; save(value, id: entry.id)
                                }
                                Button("Unbekannt") {
                                    var value = preferences.overrides[entry.id] ?? .init()
                                    value.genres = []; save(value, id: entry.id)
                                }
                                ForEach(HomeMusicGenre.allCases) { option in
                                    Button {
                                        var value = preferences.overrides[entry.id] ?? .init()
                                        var selected = tags.genres
                                        if selected.contains(option) { selected.remove(option) } else { selected.insert(option) }
                                        value.genres = selected; save(value, id: entry.id)
                                    } label: { selection(option.title, selected: tags.genres.contains(option)) }
                                }
                            } label: {
                                Label(tags.genres.isEmpty ? "Musikrichtung zuordnen" : HomeMusicGenre.allCases.filter { tags.genres.contains($0) }.map(\.title).joined(separator: ", "), systemImage: "music.note")
                            }
                            .padding(.bottom, 4)
                        }
                    }
                    if matches.isEmpty { Text("Keine geladenen Titel.").foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("Musikfilter")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Zurücksetzen") { preferences.filter = .init() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 580)
        #endif
    }

    private func selection(_ title: String, selected: Bool) -> some View {
        HStack {
            Text(title).foregroundStyle(.primary)
            Spacer()
            if selected { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
        }
        .contentShape(Rectangle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func save(_ value: HomeMusicClassification, id: String) {
        if value.languages == nil && value.genres == nil {
            preferences.overrides.removeValue(forKey: id)
        } else { preferences.overrides[id] = value }
    }
}
