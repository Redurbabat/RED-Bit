import SwiftUI
import RedBitShared

/// Das laufende Musikvideo als stummer, weichgezeichneter Hintergrund hinter
/// dem ganzen Player. Derselbe stumme `AVPlayer` wie die Videokarte, also
/// kein zweiter Decoder und kein zweiter Ton.
///
/// Unter „Transparenz reduzieren“ (System oder App) nur ein ruhiges,
/// abgedunkeltes Bild ohne Weichzeichner; unter Reduce Motion bleibt es,
/// weil das Video ohnehin schon läuft.
struct MusicVideoBackdrop: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var reduceBlur: Bool {
        PlatformSettings.shared.getBoolean(key: "reduce_dynamic_blur", default: false)
    }

    var body: some View {
        let plain = reduceTransparency || reduceBlur
        VideoLayerView(player: VideoPlayback.shared.player, gravity: .resizeAspectFill,
                       registersPictureInPicture: false)
            .scaleEffect(plain ? 1 : 1.15)
            .blur(radius: plain ? 0 : 36, opaque: true)
            .overlay(Color.black.opacity(plain ? 0.62 : 0.42))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
