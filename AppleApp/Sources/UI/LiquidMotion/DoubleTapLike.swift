import SwiftUI

/// Doppeltippen aufs Cover liked den Song, mit einem Herz, das kurz aufspringt
/// und verfliegt. Ist der Song schon geliked, bleibt es beim Herz (wie in
/// Foto-Apps: Doppeltippen nimmt das Like nicht zurück). Unter Reduce Motion
/// blendet das Herz nur ein und aus.
struct DoubleTapLike: ViewModifier {
    var enabled: Bool
    var isLiked: Bool
    var like: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var burst = 0
    @State private var visible = false

    func body(content: Content) -> some View {
        content
            .overlay {
                Image(systemName: "heart.fill")
                    .font(.system(size: 96, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
                    .scaleEffect(visible ? 1 : (reduceMotion ? 1 : 0.4))
                    .opacity(visible ? 0.95 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .simultaneousGesture(
                TapGesture(count: 2).onEnded {
                    guard enabled else { return }
                    // Das Liken selbst gibt die Haptik; schon geliked nur ein Tippen.
                    if isLiked { Haptics.play(.tap) } else { like() }
                    burst += 1
                    let token = burst
                    withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.55)) {
                        visible = true
                    }
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(650))
                        guard token == burst else { return }
                        withAnimation(.easeOut(duration: 0.35)) { visible = false }
                    }
                }
            )
            .accessibilityAction(named: Text("Like")) {
                if enabled && !isLiked { like() }
            }
    }
}

extension View {
    /// Doppeltippen = Like mit Herz-Effekt; siehe `DoubleTapLike`.
    func doubleTapLike(enabled: Bool, isLiked: Bool, like: @escaping () -> Void) -> some View {
        modifier(DoubleTapLike(enabled: enabled, isLiked: isLiked, like: like))
    }
}
