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

// The lyrics header, the current-line strip, and showing their controls.
extension NowPlayingView {
    /// Compact credits row that stays at the head of the lyrics surface while
    /// the playback deck can independently slide away for focused reading.
    var lyricsHeader: some View {
        HStack(spacing: 12) {
            Button {
                Haptics.play(.tap)
                pane = .main
            } label: {
                SleeveArt(
                    entry: controller.current,
                    canvasURL: controller.canvasURL,
                    fallbackURL: controller.canvasFallbackURL,
                    isPlaying: controller.isPlaying,
                    isBuffering: controller.isBuffering,
                    side: PlayerLayout.sleeveCollapsedSide
                )
                .id(controller.current?.id)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to player")

            VStack(alignment: .leading, spacing: 3) {
                Text(controller.current?.title ?? "Nothing playing")
                    .font(.headline.weight(.semibold))
                    .lineLimit(1)
                ArtistCreditText(
                    credit: controller.current?.artist ?? "",
                    font: .subheadline,
                    color: .white.opacity(0.7)
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if auth.signedIn, controller.current?.videoId != nil {
                GlassCircleButton(
                    icon: controller.isLiked ? .bchHeartFilled : .bchHeart,
                    label: controller.isLiked ? "Remove Like" : "Like"
                ) { controller.toggleLike() }
            }
            if chorusSeekSeconds != nil {
                GlassCircleButton(system: "arrow.uturn.forward", label: "Jump to Chorus") {
                    Haptics.play(.tap)
                    if let seconds = chorusSeekSeconds { controller.seek(to: seconds) }
                }
                .help("Jump to Chorus")
            }
            if controller.displayedLyrics.isEmpty {
                moreMenu
            } else {
                // Upstream 89912638/aa5ff748: with lyrics up the header's
                // three-dot becomes the share entry, since a card quotes *this*
                // lyric — and becomes the way out while lines are picked.
                GlassCircleButton(
                    system: sharePicking ? "xmark" : "square.and.arrow.up",
                    label: sharePicking ? "Stop picking lyrics" : "Share lyrics"
                ) {
                    Haptics.play(.tap)
                    sharePicking.toggle()
                }
                .help(sharePicking ? "Stop picking lyrics" : "Share lyrics")
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 14)
        .foregroundStyle(.white)
    }

    /// One line of the lyric being sung now — or why there is not one.
    ///
    /// A button, because tapping it opens the lyrics. That is the whole
    /// interaction: the strip is a preview of a pane rather than a display of its
    /// own, and a line of text that looks like the lyrics but cannot be reached
    /// by tapping it is the one part of the player a listener would try and fail.
    var currentLyricStrip: some View {
        Button {
            Haptics.play(.expand)
            pane = pane == .lyrics ? .main : .lyrics
        } label: {
            Group {
                if let line = currentLyric {
                    // Upstream's strip carries a small chevron after the sung
                    // line (PlayerLyrics.kt:2741): the strip previews a pane,
                    // and the glyph is the part that says "this opens
                    // something".
                    HStack(spacing: 6) {
                        // In Liedpausen ist die Zeile leer; dann stand nur der
                        // Pfeil allein da. Eine Note sagt „gerade instrumental“.
                        Text(line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "♪ ♪ ♪" : line)
                            .foregroundStyle(.white.opacity(0.92))
                            .multilineTextAlignment(currentLyricIsRightToLeft ? .trailing : .leading)
                            .layoutPriority(1)
                        Image(.bchChevronRight)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 9, height: 9)
                            .foregroundStyle(.white.opacity(0.55))
                            .scaleEffect(x: currentLyricIsRightToLeft ? -1 : 1)
                            .accessibilityHidden(true)
                    }
                    .environment(
                        \.layoutDirection,
                        currentLyricIsRightToLeft ? .rightToLeft : .leftToRight
                    )
                } else if controller.lyricsLoading {
                    Text("Looking for lyrics…")
                        .foregroundStyle(.white.opacity(0.5))
                } else if controller.lyricsUnavailable {
                    Text("No lyrics for this track")
                        .foregroundStyle(.white.opacity(0.5))
                } else {
                    // Nothing has been looked for yet — a track whose lyrics are
                    // off, or a player with nothing loaded. Saying so is better
                    // than an empty gap where the words would be.
                    Text(controller.current == nil ? LocalizedStringKey("") : LocalizedStringKey("Lyrics off"))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
            .truncationMode(.tail)
            // Die nächste Zeile blendet weich über, statt zu springen.
            .contentTransition(.opacity)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: currentLyric)
            .frame(maxWidth: .infinity, alignment: .center)
            .shadow(color: .black.opacity(0.45), radius: 5, y: 1)
            .padding(.horizontal, 24)
            .frame(height: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(currentLyric == nil)
        .accessibilityLabel(
            currentLyric.map { "Now singing: \($0)" }
                ?? (controller.lyricsLoading ? "Looking for lyrics" : "No lyrics")
        )
        .accessibilityHint("Opens the lyrics")
    }

    /// The line at the playhead, from the same set the lyrics pane shows and on
    /// the same adjusted clock — the offset applies to both, since they are
    /// showing the same thing in two sizes.
    private var currentLyric: String? {
        CurrentLyricLine.line(
            in: controller.displayedLyrics,
            at: controller.position,
            offsetMs: lyricsOffsetMs
        )
    }

    /// Where "Jump to Chorus" seeks, in seconds, or nil when the lyrics have no
    /// recognisable chorus. Measured on the same adjusted clock as [currentLyric]
    /// and the tap-to-seek in the lyrics pane: the target gets the offset added
    /// back, as `seekTarget(for:)` does.
    private var chorusSeekSeconds: Double? {
        let lines = controller.displayedLyrics.map { (timeMs: $0.timeMs, text: $0.text) }
        let adjustedNowMs = Int64(controller.position * 1000) - Int64(lyricsOffsetMs)
        guard let start = ChorusLocator.chorusStart(lines: lines, afterMs: adjustedNowMs) else {
            return nil
        }
        return Double(max(0, start + Int64(lyricsOffsetMs))) / 1000.0
    }

    /// Use the first strong letter's direction for the compact preview. Checking
    /// script ranges rather than the device locale keeps mixed-language songs
    /// readable when the app itself is set to another language.
    private var currentLyricIsRightToLeft: Bool {
        guard let currentLyric else { return false }
        for scalar in currentLyric.unicodeScalars {
            let value = scalar.value
            guard CharacterSet.letters.contains(scalar) else { continue }
            return (0x0590...0x08FF).contains(value) ||
                (0xFB1D...0xFDFF).contains(value) ||
                (0xFE70...0xFEFF).contains(value) ||
                (0x1EE00...0x1EEFF).contains(value)
        }
        return false
    }

    func revealLyricsControls() {
        lyricsControlsOpen = true
        lyricsControlActivity += 1
    }

    func hideLyricsControls() {
        lyricsControlsOpen = false
    }
}
