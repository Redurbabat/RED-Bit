import SwiftUI
import RedBitShared
import UniformTypeIdentifiers
import AVKit
import CoreImage
import CoreImage.CIFilterBuiltins
#if os(iOS)
import UIKit
import AVFAudio
#else
import AppKit
#endif

/// Upstream `MeshGradientBackground`: four luminous radial blobs sampled from
/// the sleeve, blurred into a wash. Not SwiftUI `MeshGradient` — that warps a
/// vertex grid and is what tore the artwork's edges. Blobs drift once on a
/// track change, then rest.
struct MeshBackdrop: View {
    var seed: Int
    var artwork: Data? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Grundfarbe für die ruhige Variante (`legacy_mesh_gradient`).
    @State private var base: Color = .black
    @State private var from = ArtworkPalette.MeshBlobs(base: .black, blobs: Array(repeating: .clear, count: 4))
    @State private var to = ArtworkPalette.MeshBlobs(base: .black, blobs: Array(repeating: .clear, count: 4))
    @State private var fadeStart = Date.distantPast
    @State private var driftStart = Date.distantPast
    @State private var phaseFrom: Double = 0
    @State private var moving = false
    @State private var motionToken = 0

    private var reduceBlur: Bool {
        PlatformSettings.shared.getBoolean(key: "reduce_dynamic_blur", default: false)
    }
    private var reduceAnimation: Bool {
        PlatformSettings.shared.getBoolean(key: "reduce_animation", default: false)
    }

    var body: some View {
        Group {
            if legacyMesh {
                // v1.5's backdrop behind its switch: one static wash, no
                // animated blobs. The colour still follows the artwork; only
                // the motion is gone.
                base
                    .overlay {
                        LinearGradient(
                            colors: [Color.black.opacity(0.10), Color.black.opacity(0.38)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .onAppear { base = ArtworkPalette.meshBlobs(from: artwork, seed: seed).base }
                    .onChange(of: seed) { _, new in
                        base = ArtworkPalette.meshBlobs(from: artwork, seed: new).base
                    }
                    .onChange(of: artwork) { _, data in
                        base = ArtworkPalette.meshBlobs(from: data, seed: seed).base
                    }
            } else {
                animatedMesh
            }
        }
    }

    private var legacyMesh: Bool {
        PlatformSettings.shared.getBoolean(key: "legacy_mesh_gradient", default: false)
    }

    /// Der bewegte Hintergrund als ein einziger Metal-Shader (CoverWash.metal)
    /// statt Canvas plus bildschirmfüllender Unschärfe. Bilder werden nur
    /// gerechnet, solange Farben überblenden oder die Drift nach einem
    /// Liedwechsel läuft (höchstens 30 pro Sekunde); danach ruht die Fläche.
    private var animatedMesh: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !moving)) { timeline in
            let now = timeline.date
            let fade = Self.progress(now, since: fadeStart, duration: 1.4)
            let drift = Self.eased(Self.progress(now, since: driftStart, duration: 8))
            GeometryReader { proxy in
                Rectangle()
                    .fill(Color.black)
                    .colorEffect(ShaderLibrary.coverWash(
                        .float2(proxy.size),
                        .float(Float(phaseFrom + drift * .pi * 0.45)),
                        .float(Float(Self.smooth(fade))),
                        .float(reduceBlur ? 1 : 0),
                        .color(from.base), .color(from.blobs[0]), .color(from.blobs[1]),
                        .color(from.blobs[2]), .color(from.blobs[3]),
                        .color(to.base), .color(to.blobs[0]), .color(to.blobs[1]),
                        .color(to.blobs[2]), .color(to.blobs[3])
                    ))
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear { settle(seed: seed, artwork: artwork, first: true) }
        .onChange(of: seed) { _, new in settle(seed: new, artwork: artwork, first: false) }
        .onChange(of: artwork) { _, data in settle(seed: seed, artwork: data, first: false, drift: false) }
    }

    private func settle(seed: Int, artwork: Data?, first: Bool, drift: Bool = true) {
        let mesh = ArtworkPalette.meshBlobs(from: artwork, seed: seed)
        let now = Date()
        if first || reduceAnimation {
            from = mesh
            to = mesh
            fadeStart = .distantPast
        } else {
            // Die laufende Überblendung wird als neuer Ausgangspunkt
            // übernommen, sobald sie fertig ist; sonst springt nichts, weil
            // der Shader von `from` nach `to` mischt.
            if Self.progress(now, since: fadeStart, duration: 1.4) >= 1 { from = to }
            to = mesh
            fadeStart = now
        }
        // Die Drift ist Bewegung über die ganze Fläche: Sie entfällt beim
        // App-Schalter und bei der System-Einstellung „Bewegung reduzieren“.
        // Der Farbwechsel selbst bewegt nichts und bleibt erhalten.
        var duration = first || reduceAnimation ? 0.0 : 1.5
        if drift, !first, !reduceAnimation, !reduceMotion, !PowerState.shared.lowPower {
            phaseFrom += Self.eased(Self.progress(now, since: driftStart, duration: 8)) * .pi * 0.45
            driftStart = now
            duration = 8.1
        }
        guard duration > 0 else { moving = false; return }
        moving = true
        motionToken += 1
        let token = motionToken
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(duration))
            if token == motionToken { moving = false }
        }
    }

    private static func progress(_ now: Date, since start: Date, duration: Double) -> Double {
        min(1, max(0, now.timeIntervalSince(start) / duration))
    }

    /// Ähnlich `timingCurve(0.4, 0, 0.2, 1)`: zügig los, lang ausklingend.
    private static func eased(_ t: Double) -> Double {
        1 - pow(1 - t, 3)
    }

    private static func smooth(_ t: Double) -> Double { t * t * (3 - 2 * t) }
}
