import SwiftUI

/// Coverwechsel als 3D-Karussell im Player.
///
/// Das Cover folgt dem Finger seitlich und dreht sich dabei in die Tiefe.
/// Über die Schwelle hinaus losgelassen, schwingt es hinaus, der nächste (oder
/// vorige) Song startet, und das neue Cover dreht sich von der anderen Seite
/// herein. Unter der Schwelle federt es zurück. Unter Reduce Motion wechselt
/// der Song ohne Bewegung.
///
/// Wird außerhalb von `.id(trackID)` angehängt, damit der Zustand den
/// Songwechsel überlebt und das neue Cover hereindrehen kann.
struct CoverCarouselSwipe: ViewModifier {
    let trackID: String?
    let width: CGFloat
    let canNext: Bool
    let canPrevious: Bool
    let onNext: () -> Void
    let onPrevious: () -> Void
    /// Liefert die Richtung eines gerade per Knopf ausgelösten Sprungs
    /// (true = weiter), sonst nil. Dann gleitet das neue Cover ein Stück aus
    /// dieser Richtung herein, ruhig und ohne Zoom (BBT-030). Läuft ein Titel
    /// von selbst aus, bleibt es bei der reinen Überblendung.
    var buttonSkipDirection: () -> Bool? = { nil }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drag: CGFloat = 0
    @State private var horizontal: Bool?
    @State private var swapping = false
    @State private var swapToken = 0

    /// −1 … 1: Anteil der Breite, um den das Cover verschoben ist.
    private var progress: CGFloat {
        guard width > 0 else { return 0 }
        return max(-1.2, min(1.2, drag / width))
    }

    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees(Double(progress) * 48), axis: (x: 0, y: 1, z: 0),
                              anchor: .center, perspective: 0.55)
            .scaleEffect(1 - min(abs(progress), 1) * 0.14)
            .offset(x: drag * 0.85)
            .opacity(swapping ? 0 : 1 - Double(min(abs(progress), 1)) * 0.35)
            .simultaneousGesture(
                DragGesture(minimumDistance: 16)
                    .onChanged { value in
                        if horizontal == nil {
                            horizontal = abs(value.translation.width) > abs(value.translation.height)
                        }
                        guard horizontal == true, !swapping, !reduceMotion else { return }
                        var dx = value.translation.width
                        // Gegen eine Richtung ohne Song: gummiartig bremsen.
                        if (dx < 0 && !canNext) || (dx > 0 && !canPrevious) { dx *= 0.25 }
                        drag = dx
                    }
                    .onEnded { value in
                        defer { horizontal = nil }
                        guard horizontal == true, !swapping else { return }
                        let dx = value.translation.width
                        let flung = abs(value.predictedEndTranslation.width) > width * 0.65
                        let far = abs(dx) > width * 0.28
                        let toNext = dx < 0 && canNext
                        let toPrevious = dx > 0 && canPrevious
                        guard (far || flung), toNext || toPrevious else {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.75)) {
                                drag = 0
                            }
                            return
                        }
                        swap(next: toNext)
                    }
            )
            .onChange(of: trackID) {
                guard swapping else {
                    slideInAfterButtonSkip()
                    return
                }
                // Der Wisch hat den Sprung selbst ausgelöst; die Knopf-Richtung verfällt.
                _ = buttonSkipDirection()
                withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) {
                    swapping = false
                    drag = 0
                }
            }
    }

    private func slideInAfterButtonSkip() {
        guard !reduceMotion, horizontal == nil, let forward = buttonSkipDirection() else { return }
        var instant = Transaction()
        instant.disablesAnimations = true
        // Weiter: von rechts herein; zurück: von links. Nur ein Achtel der
        // Breite, damit es ein Hinweis bleibt und kein Karussell.
        withTransaction(instant) { drag = (forward ? 1 : -1) * width * 0.12 }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) { drag = 0 }
    }

    private func swap(next: Bool) {
        Haptics.play(next ? .skipNext : .skipPrevious)
        if reduceMotion {
            drag = 0
            next ? onNext() : onPrevious()
            return
        }
        swapToken &+= 1
        let token = swapToken
        withAnimation(.easeIn(duration: 0.18)) {
            drag = next ? -width : width
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            guard token == swapToken else { return }
            // Unsichtbar auf die andere Seite setzen; das neue Cover dreht
            // von dort herein, sobald der Songwechsel ankommt.
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                swapping = true
                drag = next ? width * 0.7 : -width * 0.7
            }
            next ? onNext() : onPrevious()
            // Kommt kein Songwechsel (z. B. Ladefehler), das Cover zurückholen.
            try? await Task.sleep(for: .milliseconds(900))
            guard token == swapToken, swapping else { return }
            withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) {
                swapping = false
                drag = 0
            }
        }
    }
}
