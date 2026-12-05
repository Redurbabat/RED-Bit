import SwiftUI

/// Bewegte Bausteine für den Jahresrückblick (Replay-Stories).
///
/// Jeder Baustein spielt seine Bewegung beim Erscheinen einmal ab. Unter Reduce
/// Motion steht sofort das Endbild: dieselben Inhalte, ohne Bewegung.

/// Eine Zahl, die von null hochzählt.
struct StoryCountUp: View {
    let target: Int
    var size: CGFloat = 96
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var value = 0

    var body: some View {
        Text(value, format: .number)
            .font(.system(size: size, weight: .heavy, design: .rounded))
            .monospacedDigit()
            .contentTransition(.numericText(value: Double(value)))
            .minimumScaleFactor(0.4)
            .lineLimit(1)
            .foregroundStyle(.white)
            .onAppear {
                if reduceMotion {
                    value = target
                } else {
                    withAnimation(.easeOut(duration: 1.8)) { value = target }
                }
            }
            .accessibilityLabel(Text(target, format: .number))
    }
}

/// Cover der meistgehörten Songs regnen von oben ins Bild und bleiben leicht
/// gedreht liegen, wie hingeworfene Platten.
struct StoryCoverRain: View {
    let arts: [String?]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var landed = false

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                ForEach(Array(arts.prefix(9).enumerated()), id: \.offset) { index, art in
                    cover(art, index: index, size: proxy.size)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .onAppear {
            if reduceMotion {
                landed = true
            } else {
                withAnimation(.spring(response: 0.9, dampingFraction: 0.72)) { landed = true }
            }
        }
        .accessibilityHidden(true)
    }

    private func cover(_ art: String?, index: Int, size: CGSize) -> some View {
        let side: CGFloat = min(size.width, size.height) * 0.36
        let spot = Self.spot(index)
        let x: CGFloat = size.width * spot.x
        let y: CGFloat = size.height * spot.y
        let angle: Double = Double(spot.angle)
        let delay: Double = reduceMotion ? 0 : Double(index) * 0.11
        return ArtworkView(url: art, data: nil, side: side)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(0.45), radius: 14, y: 8)
            .rotationEffect(.degrees(landed ? angle : angle * 3))
            .position(x: x, y: landed ? y : -side)
            .opacity(landed ? 1 : 0)
            .animation(reduceMotion ? nil : .spring(response: 0.8, dampingFraction: 0.7).delay(delay), value: landed)
            .zIndex(Double(9 - index))
    }

    /// Feste Plätze, damit das Bild bei jedem Öffnen gleich aussieht.
    private static func spot(_ index: Int) -> (x: CGFloat, y: CGFloat, angle: CGFloat) {
        let spots: [(CGFloat, CGFloat, CGFloat)] = [
            (0.50, 0.48, -4), (0.24, 0.30, -12), (0.77, 0.28, 10),
            (0.22, 0.68, 9), (0.78, 0.70, -8), (0.50, 0.17, 6),
            (0.50, 0.82, -6), (0.10, 0.48, 14), (0.90, 0.49, -13),
        ]
        let spot = spots[index % spots.count]
        return (spot.0, spot.1, spot.2)
    }
}

/// Die Top 5 bauen sich nacheinander in 3D auf: jedes Cover klappt aus der
/// Tiefe nach vorn, Platz 1 zuletzt und am größten.
struct StoryTopFive: View {
    let songs: [ListeningStore.Track]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(songs.prefix(5).enumerated().reversed()), id: \.element.id) { index, song in
                row(song, rank: index + 1)
            }
        }
        .onAppear {
            if reduceMotion {
                shown = true
            } else {
                withAnimation(.spring(response: 0.6, dampingFraction: 0.75)) { shown = true }
            }
        }
    }

    private func row(_ song: ListeningStore.Track, rank: Int) -> some View {
        let side: CGFloat = rank == 1 ? 64 : 48
        // Platz 5 kommt zuerst, Platz 1 zuletzt.
        let delay: Double = reduceMotion ? 0 : Double(5 - rank) * 0.22
        return HStack(spacing: 12) {
            Text("\(rank)")
                .font(.system(size: rank == 1 ? 34 : 24, weight: .heavy, design: .rounded))
                .frame(width: 34, alignment: .trailing)
            ArtworkView(url: song.art, data: nil, side: side)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: song.title)
                    .font(rank == 1 ? Font.title3.weight(.bold) : Font.headline)
                    .lineLimit(1)
                Text(verbatim: song.artist).font(.subheadline).opacity(0.75).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        // VoiceOver: eine Zeile pro Platz, Platz 1 zuerst, obwohl er unten steht.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Rank \(rank): \(song.title) by \(song.artist)"))
        .accessibilitySortPriority(Double(6 - rank))
        .rotation3DEffect(.degrees(shown ? 0 : -80), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.5)
        .opacity(shown ? 1 : 0)
        .animation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.72).delay(delay), value: shown)
    }
}

/// Ein großer Name, der aus der Unschärfe nach vorn kommt und leicht leuchtet.
struct StoryHeroName: View {
    let name: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        Text(verbatim: name)
            .font(.system(size: 44, weight: .heavy, design: .rounded))
            .multilineTextAlignment(.leading)
            .minimumScaleFactor(0.5)
            .lineLimit(3)
            .foregroundStyle(.white)
            .accessibilityAddTraits(.isHeader)
            .shadow(color: RedPalette.accent.opacity(shown ? 0.8 : 0), radius: 24)
            .scaleEffect(shown ? 1 : 1.6, anchor: .leading)
            .blur(radius: shown ? 0 : 18)
            .opacity(shown ? 1 : 0)
            .onAppear {
                if reduceMotion {
                    shown = true
                } else {
                    withAnimation(.spring(response: 0.9, dampingFraction: 0.8)) { shown = true }
                }
            }
    }
}
