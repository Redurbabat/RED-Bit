import SwiftUI
import os
#if os(iOS)
import UIKit
#endif

/// Messbasis für „flüssig“ (Plan Stufe 0): Bilder pro Sekunde und Hänger am
/// Gerät, statt zu raten.
///
/// Ein Hänger ist ein Bild, das länger als 50 ms auf sich warten ließ. Jeder
/// Hänger setzt zusätzlich eine Signpost-Marke „Hitch“, die Instruments auf dem
/// Mac neben den übrigen Spuren zeigt. Die Anzeige aktualisiert sich zweimal pro
/// Sekunde, damit sie selbst nichts verlangsamt.
@MainActor
@Observable
final class FrameRateMeter {
    static let shared = FrameRateMeter()

    private(set) var framesPerSecond: Int = 0
    private(set) var hitches: Int = 0
    private(set) var worstMs: Int = 0

    #if os(iOS)
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var lastTimestamp: CFTimeInterval = 0
    @ObservationIgnored private var windowStart: CFTimeInterval = 0
    @ObservationIgnored private var framesInWindow = 0
    @ObservationIgnored private var worstInWindow: CFTimeInterval = 0
    #endif

    private static let signposter = OSSignposter(
        subsystem: Bundle.main.bundleIdentifier ?? "com.babat.bbtbit",
        category: "Smoothness"
    )

    func setRunning(_ running: Bool) {
        #if os(iOS)
        link?.invalidate()
        link = nil
        guard running else { return }
        lastTimestamp = 0
        windowStart = 0
        framesInWindow = 0
        worstInWindow = 0
        hitches = 0
        let link = CADisplayLink(target: FrameRateLinkTarget(meter: self), selector: #selector(FrameRateLinkTarget.tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        #else
        _ = running
        #endif
    }

    #if os(iOS)
    fileprivate func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        defer { lastTimestamp = now }
        guard lastTimestamp > 0 else { windowStart = now; return }
        let gap = now - lastTimestamp
        framesInWindow += 1
        worstInWindow = max(worstInWindow, gap)
        if gap > 0.050 {
            hitches += 1
            Self.signposter.emitEvent("Hitch", "\(Int(gap * 1000)) ms")
        }
        let elapsed = now - windowStart
        guard elapsed >= 0.5 else { return }
        framesPerSecond = Int((Double(framesInWindow) / elapsed).rounded())
        worstMs = Int((worstInWindow * 1000).rounded())
        framesInWindow = 0
        worstInWindow = 0
        windowStart = now
    }
    #endif
}

#if os(iOS)
/// Hält den Display-Link, ohne ihn an den Messer zu binden (CADisplayLink hält
/// sein Ziel stark).
private final class FrameRateLinkTarget: NSObject {
    weak var meter: FrameRateMeter?
    init(meter: FrameRateMeter) { self.meter = meter }
    @MainActor @objc func tick(_ link: CADisplayLink) { meter?.tick(link) }
}
#endif

/// Das kleine Etikett oben links: Bilder pro Sekunde, schlechtestes Bild der
/// letzten halben Sekunde und gezählte Hänger. Nur sichtbar, wenn in den
/// Einstellungen unter Leistung eingeschaltet.
struct FrameRateHUD: View {
    @AppStorage("redbit.debug.fps_hud") private var enabled = false
    private var meter = FrameRateMeter.shared

    var body: some View {
        Group {
            if enabled {
                HStack(spacing: 8) {
                    Text("\(meter.framesPerSecond) fps")
                        .foregroundStyle(meter.framesPerSecond >= 55 ? .green : .orange)
                    Text("\(meter.worstMs) ms")
                        .foregroundStyle(meter.worstMs > 50 ? .red : .white.opacity(0.8))
                    Text("⚠︎ \(meter.hitches)")
                        .foregroundStyle(meter.hitches > 0 ? .red : .white.opacity(0.6))
                }
                .font(.caption2.monospacedDigit().weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.black.opacity(0.7), in: Capsule())
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .padding(.leading, 8)
            }
        }
        .onAppear { meter.setRunning(enabled) }
        .onChange(of: enabled) { _, on in meter.setRunning(on) }
    }
}
