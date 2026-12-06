import SwiftUI

/// Kompakter Status für das tatsächlich von der Engine geplante Automix-Fenster.
///
/// Im Hauptplayer keine zweite, wie ein Seek-Regler wirkende Leiste: Der
/// Fortschritt ist nur während eines laufenden Mixes eine Zahl. Die Details
/// liegen in einer eigenen Ansicht und verändern nicht die Höhe des Decks.
/// Diese View liest ausschließlich Engine-Werte und verändert keine Mischung.
struct AutomixWeave: View {
    @Environment(PlaybackController.self) private var controller
    @Environment(\.liquidDesignSample) private var isDesignSample
    let start: Double
    let end: Double
    let position: Double
    let tier: String?
    let reason: String?
    let isMixing: Bool

    @State private var showsDetails = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var progress: Double {
        if isDesignSample {
            guard end > start else { return 0 }
            return min(1, max(0, (position - start) / (end - start)))
        }
        if let request = controller.automixPreviewRequest {
            if controller.smartMixInProgress, controller.current?.id == request.incoming.id {
                return min(1, max(0, (position - request.incomingWindow.blendStart) / (request.fade * request.rate)))
            }
            if controller.current?.id == request.outgoing.id {
                return min(1, max(0, (position - request.outgoingWindow.blendStart) / request.fade))
            }
            if controller.current?.id == request.incoming.id {
                return min(1, max(0, (position - request.incomingWindow.blendStart) / (request.fade * request.rate)))
            }
        }
        guard end > start, controller.duration > 0 else { return 0 }
        return min(1, max(0, (position / controller.duration - start) / (end - start)))
    }

    private var mixing: Bool { isMixing || (!isDesignSample && controller.hasActiveAutomixOverlap) }

    var body: some View {
        Button {
            showsDetails = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "waveform.path")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
                // Der Status muss neben zwei Zeitangaben auch bei großer
                // Schrift passen. Das native Fitting wählt bei Platzmangel
                // eine kurze, aber weiterhin echte Fortschrittsangabe.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        Text(mixing ? "Automix running" : "Automix")
                            .fixedSize(horizontal: true, vertical: false)
                        if mixing {
                            Text("\(Int((progress * 100).rounded())) %")
                                .monospacedDigit()
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    Text(mixing ? "\(Int((progress * 100).rounded())) %" : "Mix")
                        .monospacedDigit()
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            // Leichte, flache Kapsel: Die schwarze 44-pt-Pille wirkte zwischen
            // den Zeitangaben wie ein Fremdkörper. Die Trefferfläche bleibt 44 pt.
            .background {
                Capsule()
                    .fill(reduceTransparency ? Color.black.opacity(0.85) : Color.white.opacity(0.12))
            }
            .overlay {
                Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.5)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mixing ? Text("Automix transition running") : Text("Automix transition planned"))
        .accessibilityValue(mixing ? Text("\(Int((progress * 100).rounded())) %") : Text("Planned transition"))
        .accessibilityHint("Open real Automix transition details")
        .accessibilityIdentifier("bbt.automix.status")
        .sheet(isPresented: $showsDetails) {
            NavigationStack {
                ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Label(
                        mixing ? "Transition running" : "Next transition",
                        systemImage: "waveform.path"
                    )
                    .font(.headline)

                    if let request = controller.automixPreviewRequest,
                       request.outgoing.id == controller.current?.id || request.incoming.id == controller.current?.id {
                        AutomixWaveformPreview(request: request)
                            .id(request.id)
                    }

                    AutomixLightBridge(current: controller.automixPreviewRequest?.outgoing ?? controller.current,
                        next: controller.automixPreviewRequest?.incoming ?? (controller.queue.indices.contains(controller.playingIndex + 1)
                            ? controller.queue[controller.playingIndex + 1] : nil),
                        progress: progress, isMixing: mixing)

                    LabeledContent("Time window", value: String(format: "%.1f–%.1f s",
                        controller.automixPreviewRequest?.outgoingWindow.blendStart ?? start * controller.duration,
                        controller.automixPreviewRequest?.outgoingWindow.blendEnd ?? end * controller.duration))
                    if mixing {
                        LabeledContent("Progress", value: "\(Int((progress * 100).rounded())) %")
                    }
                    if let tier, !tier.isEmpty {
                        LabeledContent("Analysis", value: tier)
                    }
                    if let reason, !reason.isEmpty {
                        Text(reason)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(24)
                }
                .navigationTitle("Automix")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showsDetails = false }
                            .accessibilityIdentifier("bbt.automix.details.done")
                    }
                }
            }
            #if os(iOS)
            .presentationDetents([.medium, .large])
            #else
            .frame(minWidth: 340, minHeight: 280)
            #endif
        }
    }
}
