import Foundation

/// Privatmodus: Solange er läuft, zählt RED Bit nichts von dem, was gerade läuft.
/// Keine Hörstatistik, kein Abspielprotokoll, kein Scrobbeln und kein
/// YouTube-Verlauf. Er endet von selbst nach `duration`, damit niemand
/// tagelang vergisst, dass er an ist.
enum ListeningPrivacy {
    static let untilKey = "redbit.private_listening_until"
    static let duration: TimeInterval = 6 * 3600

    static var isActive: Bool { activeUntil.map { $0 > Date() } ?? false }

    static var activeUntil: Date? {
        let stamp = UserDefaults.standard.double(forKey: untilKey)
        return stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
    }

    static func set(_ active: Bool, now: Date = Date()) {
        if active {
            UserDefaults.standard.set(now.addingTimeInterval(duration).timeIntervalSince1970, forKey: untilKey)
        } else {
            UserDefaults.standard.removeObject(forKey: untilKey)
        }
    }
}
