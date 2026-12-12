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

// Position, volume and transport controls, the More menu, and nerd stats.
extension NowPlayingView {
    /// Fortschritt und Zeiten in einer eigenen kleinen Ansicht: Nur sie liest
    /// die laufende Position, damit nicht der ganze Player bei jedem Takt neu
    /// berechnet wird.
    var positionControls: some View {
        PlayerPositionControls(scrubbing: $lyricsScrubbing, controlActivity: $lyricsControlActivity)
    }

    /// The iOS volume row: upstream `VolumeRow` in the hairline capsule style
    /// of `ThinSlider`, bound to the controller's volume with the system
    /// speaker icons either side. The hardware buttons route through the same
    /// system volume this writes, so the two never disagree.
    var deckVolumeRow: some View { volumeRow(hugsGlyphs: false) }

    /// `hugsGlyphs` pins the speakers to the row's outer edges, so its ends are
    /// the speakers' own rather than their 16pt frames'.
    func volumeRow(hugsGlyphs: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: controller.volume == 0 ? "speaker.slash.fill" : "speaker.fill")
                .scaledFont(size: 12, weight: .semibold)
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 16, height: 16, alignment: hugsGlyphs ? .leading : .center)
                .playerGlyph()
            GeometryReader { geo in
                let w = max(geo.size.width, 1)
                let x = w * min(max(controller.volume, 0), 1)
                ZStack(alignment: .leading) {
                    let trackHeight: CGFloat = volumeDragging ? 10 : 6
                    Capsule()
                        .fill(.white.opacity(0.22))
                        .frame(height: trackHeight)
                    Capsule()
                        .fill(.white.opacity(0.75))
                        .frame(width: max(trackHeight, x), height: trackHeight)
                    Circle()
                        .fill(.white)
                        .frame(width: 10, height: 10)
                        .offset(x: min(max(0, x - 5), w - 10))
                        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                }
                .frame(height: geo.size.height)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            volumeDragging = true
                            controller.volume = min(max(0, g.location.x / w), 1)
                        }
                        .onEnded { _ in volumeDragging = false }
                )
            }
            .frame(height: 14)
            Image(systemName: "speaker.wave.3.fill")
                .scaledFont(size: 12, weight: .semibold)
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 16, height: 16, alignment: hugsGlyphs ? .trailing : .center)
                .playerGlyph()
        }
        .accessibilityElement()
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int(controller.volume * 100)) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: controller.volume = min(1, controller.volume + 0.1)
            case .decrement: controller.volume = max(0, controller.volume - 0.1)
            default: break
            }
        }
    }

    /// Music's order: shuffle · previous · play-in-circle · next · repeat.
    /// Play sits on a white disc so it never disappears into a bright wash.
    /// The transport row.
    ///
    /// Every control carries an explicit `accessibilityLabel` as well as a
    /// `.help()`. The help text is macOS-only, so on iOS these were unlabelled
    /// template images and VoiceOver announced the asset name — "bch shuffle,
    /// button" — rather than what the button does. The labels are the same
    /// strings, so the two platforms say the same thing.
    /// Transport: skip, play, skip — and nothing else.
    ///
    /// Shuffle and repeat are not here. They live in the queue-modes pill
    /// (`queueModesPill`), which is their single home on every platform and
    /// pane; repeating them beside the playback keys put the same two switches
    /// on screen twice with nothing saying they are the same switch.
    var playerTransport: some View {
        HStack(spacing: 14) {
            Button {
                Haptics.play(.skipPrevious)
                controller.previous()
            } label: {
                Image(.bchPrevious)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 53, height: 53)
                    .scaleEffect(y: 0.85)
                    .playerGlyph()
            }
            .buttonStyle(.plain)
            .disabled(!controller.canPlayPrevious)
            .help("Previous")
            .accessibilityLabel("Previous track")

            Button {
                Haptics.play(controller.isPlaying || controller.isBuffering ? .pause : .resume)
                controller.togglePlayPause()
            } label: {
                ZStack {
                    if controller.isBuffering {
                        ProgressView()
                            .controlSize(.regular)
                            .tint(.white)
                            .frame(width: 38, height: 38)
                            .accessibilityHidden(true)
                        Image(systemName: "pause.fill")
                            .font(.system(size: 17, weight: .semibold))
                    } else {
                        Image(controller.isPlaying ? .bchTransportPause : .bchTransportPlay)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 74, height: 74)
                            .playerGlyph()
                    }
                }
                .frame(width: 92, height: 92)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(controller.current == nil && !controller.isBuffering)
            .help(controller.isPlaying || controller.isBuffering ? "Pause" : "Play")
            .accessibilityLabel(controller.isPlaying || controller.isBuffering ? "Pause" : "Play")
            .accessibilityIdentifier("bbt.nowPlaying.play")

            Button {
                Haptics.play(.skipNext)
                controller.next()
            } label: {
                Image(.bchNext)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 53, height: 53)
                    .scaleEffect(y: 0.85)
                    .playerGlyph()
            }
            .buttonStyle(.plain)
            .disabled(!controller.canPlayNext)
            .help("Next")
            .accessibilityLabel("Next track")
        }
        .foregroundStyle(.white)
    }

    var repeatLabel: String {
        switch controller.repeatMode {
        case .one: "Repeat one"
        case .all: "Repeat all"
        case .off: "Repeat off"
        }
    }

    var moreMenu: some View {
        Menu {
            if let current = controller.current {
                SongActionButtons(entry: current, showSleepTimer: true, showDebugLog: true, showSoundOptions: true)
            }
            // The output route and live pipeline have their own player control;
            // this menu follows the upstream track-action list.
            if !controller.displayedLyrics.isEmpty {
                Divider()
                Button("Lyrics Offset…") { showLyricsOffset = true }
                lyricsDisplayPicker
            }
            // Alle bisherigen Infinity-Dock-Aktionen bleiben erreichbar,
            // ohne die Transportsteuerung durch zusätzliche Reihen zu verdrängen.
            if controller.current != nil {
                Section("Music tools") {
                    #if os(iOS)
                    Toggle("Mix with Other Apps", isOn: Binding(
                        get: { controller.mixWithOtherAudio },
                        set: { controller.setMixWithOtherAudio($0) }
                    ))
                    Toggle("Music Videos", isOn: $showMusicVideos)
                    #endif
                    Button(party.inParty ? LocalizedStringKey("People listening") : LocalizedStringKey("Listen Together")) {
                        if party.inParty { appModel.partyMembersPresented = true }
                        else { appModel.listenTogetherPresented = true }
                    }
                    Button {
                        pane = .lyrics
                    } label: {
                        Label("Lyrics", systemImage: "text.quote")
                    }
                    Button {
                        pane = .queue
                    } label: {
                        Label("Queue", systemImage: "list.bullet")
                    }
                }
                Section("Audio tools") {
                    Button {
                        showOutputDevice = true
                    } label: {
                        Label("Audio output", systemImage: "headphones")
                    }
                    Button {
                        showEqualizerFromDock = true
                    } label: {
                        Label("Equalizer", systemImage: "slider.horizontal.3")
                    }
                    Button {
                        showPipeline = true
                    } label: {
                        Label("Audio pipeline", systemImage: "waveform.path")
                    }
                    Button {
                        controller.toggleAutomix()
                    } label: {
                        Label(
                            controller.automixEnabled ? "Disable Automix" : "Enable Automix",
                            systemImage: "arrow.triangle.2.circlepath"
                        )
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(.white.opacity(0.14), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("More")
        .accessibilityLabel("More player tools")
        // Der bestehende Live-Screenshot-Marker bleibt nach dem Entfernen
        // des Dock-Regals beim neuen Zugang zu den Player-Werkzeugen.
    }

    var lyricsDisplayPicker: some View {
        Picker("Lyrics Display", selection: $lyricsConstellation) {
            Text("List").tag(false)
            Text("Constellation").tag(true)
        }
        .accessibilityIdentifier("bbt.lyrics.display")
    }

    static func timestamp(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        let mins = total / 60
        let secs = total % 60
        let hours = mins / 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, mins % 60, secs)
            : String(format: "%d:%02d", mins, secs)
    }

    func nerdLine(_ nerd: NerdStatsRec) -> String {
        var parts = [nerd.codec]
        if nerd.kbps > 0 { parts.append("\(nerd.kbps) kbps") }
        if nerd.bitDepth > 0 { parts.append("\(nerd.bitDepth)-bit") }
        if nerd.sampleRate > 0 { parts.append("\(nerd.sampleRate) Hz") }
        if nerd.channels > 0 { parts.append("\(nerd.channels) ch") }
        if let source = controller.playbackSourceName { parts.append(source) }
        if controller.racingLossless { parts.append("Upgrading Quality") }
        if let gain = nerd.loudnessGainDb, gain != 0 {
            parts.append(String(format: "%+.1f dB", gain))
        }
        if let tier = controller.analysisTier, !tier.isEmpty { parts.append(tier) }
        if let sources = controller.analysisSources, !sources.isEmpty { parts.append(sources) }
        if let conf = controller.analysisConfidence { parts.append(String(format: "%.0f%% mix", conf * 100)) }
        if controller.smartMixInProgress { parts.append("Automix") }
        // Only when the transition actually cued the track somewhere other than
        // the top — which is now the minority of transitions, so a non-nil value
        // is the interesting one.
        if let cue = controller.automixCueSeconds, cue > 0.05 {
            parts.append(String(format: "in at %@", QueueEntry.formatDuration(cue)))
        }
        return parts.joined(separator: " · ")
    }
}

/// Der Positionsbalken des Players samt Zeiten und Automix-Anzeige.
struct PlayerPositionControls: View {
    @Environment(PlaybackController.self) private var controller
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Binding var scrubbing: Bool
    @Binding var controlActivity: Int
    /// Coverfarbe, leicht in den gespielten Teil gemischt.
    @State private var accent: Color?
    /// Refrain-Anfänge als Anteil der Dauer, aus den getimten Lyrics.
    @State private var chorus: [Double] = []

    private var fill: Color {
        guard let accent, !reduceTransparency else { return .white }
        return Color.white.mix(with: accent, by: 0.35)
    }

    private var remainingLabel: String {
        guard controller.duration > 0 else { return "-0:00" }
        return "-\(NowPlayingView.timestamp(max(0, controller.duration - controller.position)))"
    }

    /// In den letzten zehn Sekunden: was als Nächstes kommt.
    private var upcoming: QueueEntry? {
        guard controller.duration > 20, controller.duration - controller.position <= 10 else { return nil }
        return controller.upNextEntry
    }

    var body: some View {
        VStack(spacing: 6) {
            ThinSlider(
                value: controller.position,
                maximum: controller.duration,
                mixing: controller.smartMixInProgress,
                transitionWindow: controller.smartTransitionWindow.flatMap { w in
                    w.end > w.start ? w.start...w.end : nil
                },
                fill: fill,
                onEditingChanged: { controller.seek(to: $0) },
                onDraggingChanged: { dragging in
                    scrubbing = dragging
                    if !dragging { controlActivity += 1 }
                }
            )
            .tint(.white)
            .animation(.easeInOut(duration: 0.6), value: accent)
            // Kleine Punkte über dem Balken: hier beginnt ein wiederholter Teil
            // (meist der Refrain). Nur Anzeige, Tippen geht an den Balken.
            .overlay(alignment: .topLeading) {
                if !chorus.isEmpty {
                    GeometryReader { proxy in
                        ForEach(Array(chorus.enumerated()), id: \.offset) { _, fraction in
                            Circle()
                                .fill(.white.opacity(0.55))
                                .frame(width: 4, height: 4)
                                .position(x: proxy.size.width * fraction, y: -3)
                        }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.3), value: chorus)
            .overlay(alignment: .top) {
                if let next = upcoming {
                    Text("Up next: \(next.title)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.35), in: Capsule())
                        .offset(y: -24)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeOut(duration: 0.35), value: upcoming?.id)
            // Zeitangaben und Automix-Status teilen sich eine feste Zeile.
            // Ein eintreffendes Übergangsfenster darf den Seek-/Transportblock
            // nicht mehr durch eine zusätzliche Zeile verschieben.
            HStack(spacing: 8) {
                Text(NowPlayingView.timestamp(controller.position))
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                if controller.automixEnabled, controller.smartTransitionWindow != nil || controller.smartMixInProgress {
                    let window = controller.smartTransitionWindow ?? TransitionWindow(start: 0, end: 0)
                    AutomixWeave(
                        start: window.start, end: window.end,
                        position: controller.position,
                        tier: controller.analysisTier,
                        reason: controller.transitionReason,
                        isMixing: controller.smartMixInProgress
                    )
                    .frame(maxWidth: 200)
                }
                Spacer(minLength: 0)
                Text(remainingLabel)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .frame(minHeight: 44)
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(.white.opacity(0.7))
            .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
        }
        .task(id: "\(controller.current?.id ?? "")-\(controller.lyrics.count)-\(controller.duration.isFinite ? Int(controller.duration) : 0)") {
            let lines = controller.lyrics.filter { !$0.text.isEmpty }.map {
                ChorusMarks.Line(ms: Double($0.timeMs), text: $0.text)
            }
            chorus = ChorusMarks.fractions(lines, durationMs: controller.duration * 1000)
        }
        .task(id: controller.current?.id) {
            let entry = controller.current
            accent = await ArtworkPalette.accent(
                data: entry?.artworkData, url: entry?.thumbnailUrl, seed: entry?.id.hashValue ?? 0
            )
        }
    }
}
