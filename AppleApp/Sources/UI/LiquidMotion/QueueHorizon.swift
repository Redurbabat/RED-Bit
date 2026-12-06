import SwiftUI

/// Dreidimensionales Queue-Karussell; verwendet ausschließlich die bestehende Queue.
struct QueueHorizon: View {
    let entries: [QueueEntry]
    let onSelect: (Int) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(PartyStore.self) private var party
    /// Fortlaufende Fokusposition ohne Umbruch. Daraus entsteht je Karte eine
    /// „Runde“; wechselt sie, blendet die Karte am anderen Rand neu ein, statt
    /// quer durch das Karussell zu fliegen (vor allem bei kurzen Queues sichtbar).
    @State private var focusVirtual = 0
    @GestureState private var dragOffset: CGFloat = 0

    private var focusedIndex: Int { entries.isEmpty ? 0 : wrapped(focusVirtual, count: entries.count) }

    private struct Slot: Hashable {
        let index: Int
        let lap: Int
    }

    // Kompakt: Das Karussell teilt sich den Platz mit der Warteschlange darunter.
    // In voller Größe ließ es auf dem iPhone kaum eine Zeile der Liste übrig.
    private let cardWidth: CGFloat = 122
    private let cardHeight: CGFloat = 150
    private let artSide: CGFloat = 104
    private let step: CGFloat = 100

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("ON THE HORIZON")
                .font(.caption.weight(.semibold))
                .tracking(1.4)
                .foregroundStyle(.white.opacity(0.82))
                .padding(.horizontal, 4)

            if !entries.isEmpty {
                if reduceMotion {
                    accessibleStrip
                } else {
                    // Wischen blättert, ein Tipp auf die mittlere Karte spielt sie.
                    // Die frühere Knopfzeile darunter kostete eine ganze Zeile
                    // der Warteschlange; VoiceOver blättert über die Anpassen-Aktion.
                    carousel
                }
            }
        }
        .onChange(of: entries.count) { _, count in
            focusVirtual = min(focusedIndex, max(0, count - 1))
        }
    }

    private var accessibleStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            // Faul: Eine lange Warteschlange baute sonst jede Karte samt Cover sofort auf.
            LazyHStack(spacing: 12) {
                ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                    card(entry, index: index)
                }
            }
            .padding(.horizontal, 8)
        }
    }

    private var carousel: some View {
        GeometryReader { geometry in
            let availableWidth = geometry.size.width
            let visibleStep = min(step, max(76, (availableWidth - cardWidth) * 0.44))
            ZStack {
                ForEach(slots, id: \.self) { slot in
                    carouselItem(index: slot.index, visibleStep: visibleStep)
                }
            }
            .frame(width: availableWidth, height: geometry.size.height)
            .contentShape(Rectangle())
            // Gleichzeitig statt vorrangig: Das Karussell liegt jetzt in der
            // scrollbaren Warteschlange. Nur waagerechte Züge blättern, senkrechte
            // gehören der Liste.
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .updating($dragOffset) { value, state, _ in
                        guard abs(value.translation.width) > abs(value.translation.height) else { return }
                        state = value.translation.width
                    }
                    .onEnded { value in
                        guard abs(value.translation.width) > abs(value.translation.height) else { return }
                        let projected = value.predictedEndTranslation.width
                        let shift = Int((projected / visibleStep).rounded())
                        guard shift != 0 else { return }
                        focus(focusedIndex - shift)
                    }
            )
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Nächste Titel")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: focus(focusedIndex + 1)
                case .decrement: focus(focusedIndex - 1)
                @unknown default: break
                }
            }
        }
        .frame(height: cardHeight + 30)
    }

    /// Keep the SwiftUI type-checker away from a nested ForEach + 3D transform.
    @ViewBuilder
    private func carouselItem(index: Int, visibleStep: CGFloat) -> some View {
        let relative: CGFloat = CGFloat(relativeIndex(index, count: entries.count))
            + dragOffset / visibleStep
        let distance: CGFloat = abs(relative)
        if distance < 2.4 {
            let scale: CGFloat = max(0.74, 1 - distance * 0.14)
            let angle: Angle = .degrees(Double(-relative * 32))
            // Flachere Bahn: Bei 24° sanken die äußeren Karten unter das
            // Karussell und lagen über der Überschrift darunter.
            let theta = Double(relative) * 15 * .pi / 180
            let radius = max(visibleStep * 2.1, 130)
            let xOffset: CGFloat = sin(theta) * radius
            let yOffset: CGFloat = (1 - cos(theta)) * radius
            let alpha: Double = Double(max(0.12, 1 - distance * 0.30))
            card(entries[index], index: index)
                // Die Karte in der Mitte bekommt einen hellen Rand, der beim
                // Wegziehen verblasst: So ist klar, welche ein Tipp spielt.
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(.white.opacity(0.55 * Double(max(0, 1 - distance))), lineWidth: 1.4)
                        .allowsHitTesting(false)
                }
                .scaleEffect(scale)
                .rotation3DEffect(angle, axis: (x: 0, y: 1, z: 0), perspective: 0.55)
                // Leichter als zuvor (9°): Stärker geneigt waren die Titel der
                // Nachbarkarten schief abgeschnitten.
                .rotationEffect(.degrees(Double(relative) * 4))
                .offset(x: xOffset, y: yOffset)
                .opacity(alpha)
                .zIndex(10 - Double(distance))
        }
    }

    private func card(_ entry: QueueEntry, index: Int) -> some View {
        Button {
            if !reduceMotion && focusedIndex != index {
                focus(index)
            } else {
                onSelect(index)
            }
        } label: {
            VStack(spacing: 7) {
                cover(entry)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                Text(entry.title)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .foregroundStyle(.white)
            }
            .padding(9)
            .frame(width: cardWidth, height: cardHeight)
            .background {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .environment(\.colorScheme, .dark)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(.white.opacity(0.20), lineWidth: 0.8)
            }
        }
        .buttonStyle(.plain)
        .disabled(party.state.controlsLocked)
        .accessibilityLabel("\(entry.title), \(entry.artist)")
        .accessibilityHint(
            reduceMotion || focusedIndex == index
                ? "Doppeltippen, um den Titel abzuspielen"
                : "Doppeltippen, um diesen Titel im Karussell zu fokussieren"
        )
    }

    /// Musikvideos haben Bilder im Querformat; quadratisch beschnitten blieben
    /// Logos und halbe Gesichter übrig. Sie liegen deshalb ganz im Bild, über
    /// einer unscharfen Fassung ihrer selbst, die das Quadrat füllt.
    @ViewBuilder
    private func cover(_ entry: QueueEntry) -> some View {
        if entry.isVideo && entry.artworkData == nil {
            ZStack {
                ArtworkView(entry: entry, side: artSide)
                    .blur(radius: 14)
                    .opacity(0.75)
                ArtworkView(url: entry.thumbnailUrl, data: nil, fill: true)
                    .frame(width: artSide, height: artSide * 9 / 16)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
            }
            .frame(width: artSide, height: artSide)
            .clipped()
        } else {
            ArtworkView(entry: entry, side: artSide)
        }
    }

    private func focus(_ index: Int) {
        guard !entries.isEmpty else { return }
        let target = wrapped(index, count: entries.count)
        withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.84)) {
            focusVirtual += relativeIndex(target, count: entries.count)
        }
    }

    private var slots: [Slot] {
        let count = entries.count
        guard count > 0 else { return [] }
        return entries.indices.map { index in
            let position = focusVirtual + relativeIndex(index, count: count)
            return Slot(index: index, lap: (position - index) / count)
        }
    }

    private func relativeIndex(_ index: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let forward = wrapped(index - focusedIndex, count: count)
        return forward > count / 2 ? forward - count : forward
    }

    private func wrapped(_ index: Int, count: Int) -> Int {
        ((index % count) + count) % count
    }
}
