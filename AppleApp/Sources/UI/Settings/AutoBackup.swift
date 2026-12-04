import Foundation

/// Automatische Sicherung von Einstellungen und Hördaten in einen Ordner, den der
/// Nutzer einmal wählt, etwa in iCloud Drive.
///
/// Hördaten liegen sonst nur im App-Container und gehen verloren, wenn die App
/// gelöscht wird (so geschehen am 11.11.2026). Ein Ordner außerhalb der App
/// überlebt das. Geschrieben wird dieselbe Datei wie beim manuellen Export, beim
/// Wechsel in den Hintergrund und höchstens alle sechs Stunden.
///
/// Nach einer Neuinstallation ist die Ordnerwahl weg (sie liegt in den
/// UserDefaults); die Datei bleibt und lässt sich über „Daten importieren“
/// zurückholen.
@MainActor
enum AutoBackup {
    private static let bookmarkKey = "redbit.autobackup.bookmark"
    private static let lastKey = "redbit.autobackup.last"
    private static let interval: TimeInterval = 6 * 60 * 60
    static let fileName = "RED-Bit-Sicherung.json"

    static var isOn: Bool { UserDefaults.standard.data(forKey: bookmarkKey) != nil }

    static var folderName: String? { resolvedFolder()?.lastPathComponent }

    static var lastBackup: Date? {
        let stamp = UserDefaults.standard.double(forKey: lastKey)
        return stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
    }

    /// Merkt sich den gewählten Ordner und sichert sofort einmal.
    @discardableResult
    static func choose(_ url: URL) -> Bool {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? url.bookmarkData() else { return false }
        UserDefaults.standard.set(data, forKey: bookmarkKey)
        return backupNow()
    }

    static func turnOff() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        UserDefaults.standard.removeObject(forKey: lastKey)
    }

    /// Beim Wechsel in den Hintergrund: sichern, wenn die letzte Sicherung älter
    /// als sechs Stunden ist.
    static func backupIfDue() {
        guard isOn else { return }
        if let last = lastBackup, Date().timeIntervalSince(last) < interval { return }
        backupNow()
    }

    @discardableResult
    static func backupNow() -> Bool {
        guard let folder = resolvedFolder() else { return false }
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        let data = Data(RedBitBackup.exportText().utf8)
        let target = folder.appendingPathComponent(fileName)
        var written = false
        var coordinationError: NSError?
        // Koordiniert schreiben, damit iCloud Drive die Datei nicht mitten im
        // Hochladen ersetzt bekommt.
        NSFileCoordinator().coordinate(writingItemAt: target, options: .forReplacing, error: &coordinationError) { url in
            written = (try? data.write(to: url, options: .atomic)) != nil
        }
        if written {
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastKey)
        }
        return written
    }

    private static func resolvedFolder() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil,
                                 bookmarkDataIsStale: &stale) else { return nil }
        if stale, let fresh = try? url.bookmarkData() {
            UserDefaults.standard.set(fresh, forKey: bookmarkKey)
        }
        return url
    }
}
