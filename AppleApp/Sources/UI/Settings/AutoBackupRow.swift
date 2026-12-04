import SwiftUI
import UniformTypeIdentifiers

/// Einstellungszeile für die automatische Sicherung (siehe `AutoBackup`).
///
/// Eine eigene Ansicht mit eigenem Ordnerdialog: Mehrere `fileImporter` an
/// derselben Ansicht verdrängen sich in SwiftUI gegenseitig, und die
/// Einstellungsseite hat schon zwei.
struct AutoBackupRow: View {
    @State private var picking = false
    @State private var folder: String? = AutoBackup.folderName
    @State private var last: Date? = AutoBackup.lastBackup
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { picking = true } label: {
                SettingsLine(glyph: .folder, title: "Automatic Backup", subtitle: subtitle) {
                    if folder != nil {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                }
            }
            .buttonStyle(.plain)

            if folder != nil {
                HStack(spacing: 16) {
                    Button("Back Up Now") {
                        failed = !AutoBackup.backupNow()
                        refresh()
                    }
                    Spacer()
                    Button("Turn Off", role: .destructive) {
                        AutoBackup.turnOff()
                        refresh()
                    }
                }
                .font(.subheadline)
                .padding(.leading, 44)
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            failed = !AutoBackup.choose(url)
            refresh()
        }
    }

    private var subtitle: String {
        if failed { return "Could not write to this folder." }
        guard let folder else {
            return "Choose a folder, for example in iCloud Drive. Your listening history then survives deleting the app."
        }
        guard let last else { return folder }
        return "\(folder) · \(last.formatted(date: .abbreviated, time: .shortened))"
    }

    private func refresh() {
        folder = AutoBackup.folderName
        last = AutoBackup.lastBackup
    }
}
