import Foundation
import Observation

/// Zentraler Energiesparmodus-Zustand für alle Daueranimationen.
///
/// `ProcessInfo.isLowPowerModeEnabled` direkt abzufragen liefert nur den Wert
/// beim Zeichnen; schaltet jemand den Modus um, während eine Ansicht offen ist,
/// läuft sie weiter. Dieses Objekt beobachtet die Systemmeldung, sodass
/// betroffene Ansichten sofort pausieren bzw. wieder anlaufen.
@MainActor
@Observable
final class PowerState {
    static let shared = PowerState()

    private(set) var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    @ObservationIgnored private var observer: NSObjectProtocol?

    private init() {
        observer = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
        }
    }

    /// Bildabstand für die Lyrics-Bühne: 60 statt 30 Bilder pro Sekunde nur
    /// ohne Energiesparmodus.
    var lyricsFrameInterval: Double { lowPower ? 1.0 / 30.0 : 1.0 / 60.0 }
}
