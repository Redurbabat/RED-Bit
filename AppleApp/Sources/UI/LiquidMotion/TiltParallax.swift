import SwiftUI
#if os(iOS)
import CoreMotion
#endif

/// Leichte Tiefe beim Neigen des iPhones (Plan Stufe 4, Sternbild-Parallax).
///
/// Die Ebene verschiebt sich um wenige Punkte gegen die Neigung und kippt um
/// höchstens 3°, während Kopfzeile und Bedienung stehen bleiben; so wirkt sie,
/// als läge sie tiefer im Gerät. Nur Verschieben und Drehen der fertigen Ebene,
/// kein Neuzeichnen. Unter Reduce Motion und im Energiesparmodus aus, auf dem Mac
/// ohne Wirkung.
struct TiltParallax: ViewModifier {
    var depth: CGFloat = 12
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        #if os(iOS)
        if reduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled {
            content
        } else {
            TiltParallaxLayer(depth: depth) { content }
        }
        #else
        content
        #endif
    }
}

#if os(iOS)
private struct TiltParallaxLayer<Content: View>: View {
    let depth: CGFloat
    @ViewBuilder var content: () -> Content
    private var tilt = DeviceTilt.shared

    init(depth: CGFloat, @ViewBuilder content: @escaping () -> Content) {
        self.depth = depth
        self.content = content
    }

    var body: some View {
        let dx: CGFloat = CGFloat(tilt.x) * depth
        let dy: CGFloat = CGFloat(tilt.y) * depth
        content()
            .offset(x: -dx, y: -dy)
            .rotation3DEffect(.degrees(tilt.y * 3), axis: (x: 1, y: 0, z: 0), perspective: 0.4)
            .rotation3DEffect(.degrees(-tilt.x * 3), axis: (x: 0, y: 1, z: 0), perspective: 0.4)
            .onAppear { tilt.start() }
            .onDisappear { tilt.stop() }
    }
}

/// Neigung des Geräts relativ zur Haltung beim Start, je Achse -1 bis 1.
/// Die Sensoren laufen nur, solange mindestens eine Ansicht sie braucht.
@MainActor
@Observable
final class DeviceTilt {
    static let shared = DeviceTilt()

    private(set) var x: Double = 0
    private(set) var y: Double = 0

    @ObservationIgnored private let manager = CMMotionManager()
    @ObservationIgnored private var users = 0
    @ObservationIgnored private var baseline: (x: Double, y: Double)?

    func start() {
        users += 1
        guard users == 1, manager.isDeviceMotionAvailable else { return }
        baseline = nil
        manager.deviceMotionUpdateInterval = 1.0 / 30.0
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let gravity = motion?.gravity else { return }
            MainActor.assumeIsolated {
                self?.update(x: gravity.x, y: gravity.y)
            }
        }
    }

    func stop() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        manager.stopDeviceMotionUpdates()
        x = 0
        y = 0
    }

    private func update(x rawX: Double, y rawY: Double) {
        guard let base = baseline else {
            baseline = (rawX, rawY)
            return
        }
        // Halbe Erdschwere Neigung reicht für den vollen Ausschlag; leicht
        // geglättet, damit Zittern der Hand nicht wackelt.
        let targetX = max(-1, min(1, (rawX - base.x) * 2))
        let targetY = max(-1, min(1, (rawY - base.y) * 2))
        x += (targetX - x) * 0.25
        y += (targetY - y) * 0.25
    }
}
#endif

extension View {
    /// Leichte Tiefe beim Neigen des Geräts; siehe `TiltParallax`.
    func tiltParallax(depth: CGFloat = 12) -> some View {
        modifier(TiltParallax(depth: depth))
    }
}
