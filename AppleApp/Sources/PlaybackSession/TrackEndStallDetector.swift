import Foundation

/// Erkennt einen Song, der kurz vor seinem Ende stehen bleibt, ohne dass die
/// Engine das Songende meldet.
///
/// Die Engine meldet das natürliche Ende erst, wenn der Decoder „fertig“ ist
/// und der Ausgabepuffer leer ist. Bei manchen Streams endet der Decoder ein
/// paar Millisekunden vor der gemeldeten Dauer und wartet danach auf Daten, die
/// nie kommen. Die Wiedergabe gilt dann weiter als „spielt“, die Position
/// steht still und der nächste Song startet nie. Diagnose vom 05.12.:
/// 152,689 s von 152,701 s, 19 Messungen ohne Fortschritt.
///
/// Der Detektor ist reine Logik ohne Engine, damit er ohne Apple-Build
/// geprüft werden kann (`scripts/test-track-end-stall.swift`).
struct TrackEndStallDetector {
    /// So nah am Ende muss die Position stehen. Weiter vorne ist ein Stillstand
    /// ein Netzwerkproblem, das die Stream-Wiederherstellung behandelt.
    static let endWindow: Double = 1.5
    /// So lange muss die Position stillstehen, bevor das Ende ausgelöst wird.
    static let stallSeconds: Double = 2.5
    /// Kleinere Bewegungen zählen nicht als Fortschritt.
    static let minimumProgress: Double = 0.02

    private var key: UInt64?
    private var lastPosition: Double = -1
    private var stillSince: Double?
    private var fired = false

    /// Liefert `true` genau einmal pro Song, wenn er am Ende hängt.
    /// - Parameters:
    ///   - generation: wechselt mit jedem geladenen Song
    ///   - eligible: spielt, puffert nicht und keine Überblendung läuft
    ///   - now: monotone Zeit in Sekunden
    mutating func observe(generation: UInt64, position: Double, duration: Double,
                          eligible: Bool, now: Double) -> Bool {
        if key != generation {
            key = generation
            lastPosition = position
            stillSince = nil
            fired = false
            return false
        }
        defer { lastPosition = position }
        guard eligible, !fired, duration > 0, position.isFinite,
              position >= duration - Self.endWindow else {
            stillSince = nil
            // Zurückgespult oder derselbe Song noch einmal (Wiederholen):
            // ein neues Ende darf wieder erkannt werden.
            if duration > 0, position < duration - Self.endWindow { fired = false }
            return false
        }
        if abs(position - lastPosition) >= Self.minimumProgress {
            stillSince = nil
            return false
        }
        guard let since = stillSince else {
            stillSince = now
            return false
        }
        guard now - since >= Self.stallSeconds else { return false }
        fired = true
        return true
    }
}
