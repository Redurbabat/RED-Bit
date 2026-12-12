import SwiftUI
import AVFoundation
import CoreGraphics

/// Das Sternbild eines Songs als kurzes, teilbares Video (MP4, 1080 × 1920,
/// ohne Ton).
///
/// Die Reise durch den Liedtext wird auf zwölf Sekunden verdichtet: Jedes
/// Bild ist dieselbe Zeichenfläche wie im Player, nur an einer späteren
/// Stelle des Songs. Am Schluss steht zweieinhalb Sekunden die ganze
/// Sternkarte. Ohne Ton, weil die App die Musik nicht weitergeben darf. Alles
/// bleibt auf dem Gerät, bis man teilt.
@MainActor
enum ConstellationVideoExport {
    /// Logische Größe wie ein Telefon; mit Faktor 3 ergibt das 1080 × 1920.
    static let logical = CGSize(width: 360, height: 640)
    static let scale: CGFloat = 3
    static let fps: Int32 = 24
    static let journeySeconds = 12.0
    static let mapSeconds = 2.5

    enum ExportError: Error { case empty, render, writer }

    /// Gleichmäßig verteilte Liedtextzeiten (ms) für die Reise.
    nonisolated static func journeyTimes(words: [ConstellationWord], frames: Int) -> [Int64] {
        guard let first = words.map(\.start).min(), let last = words.map(\.end).max(),
              last > first, frames > 0 else { return [] }
        let span = Double(last - first)
        return (0..<frames).map { index in
            let t = frames == 1 ? 1 : Double(index) / Double(frames - 1)
            return first + Int64(span * t)
        }
    }

    static func export(words: [ConstellationWord], layout: ConstellationLayout, beats: [Double],
                       lineTexts: [String], title: String, artist: String,
                       progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        let journeyFrames = Int(journeySeconds * Double(fps))
        let mapFrames = Int(mapSeconds * Double(fps))
        let times = journeyTimes(words: words, frames: journeyFrames)
        guard !times.isEmpty else { throw ExportError.empty }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("RED-Bit-Sternbild.mp4")
        try? FileManager.default.removeItem(at: url)
        let width = Int(logical.width * scale), height = Int(logical.height * scale)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
            ]
        )
        guard writer.canAdd(input) else { throw ExportError.writer }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? ExportError.writer }
        writer.startSession(atSourceTime: .zero)

        func render(_ ms: Int64, map: Bool) throws -> CGImage {
            let active = ConstellationTimeline.activeIndex(words: words, milliseconds: ms)
            let caption = active.flatMap { index in
                lineTexts.indices.contains(words[index].line) ? lineTexts[words[index].line] : nil
            } ?? ""
            let frame = ConstellationVideoFrame(
                words: words, layout: layout, positionMs: ms, beats: beats,
                caption: map ? "" : caption, title: title, artist: artist, map: map
            )
            .frame(width: logical.width, height: logical.height)
            .environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: frame)
            renderer.scale = scale
            guard let image = renderer.cgImage else { throw ExportError.render }
            return image
        }

        let total = journeyFrames + mapFrames
        var index = 0
        func append(_ image: CGImage) async throws {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(4))
            }
            guard let pool = adaptor.pixelBufferPool else { throw writer.error ?? ExportError.writer }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { throw ExportError.writer }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let context = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer),
                width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) {
                context.setFillColor(CGColor(gray: 0, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: fps))
            index += 1
            if index % 6 == 0 { progress(Double(index) / Double(total)) }
            // Die Oberfläche bleibt bedienbar, während Bild für Bild entsteht.
            await Task.yield()
        }

        for ms in times {
            try Task.checkCancellation()
            try await append(try render(ms, map: false))
        }
        // Die ganze Sternkarte: ein Bild, mehrfach gezeigt.
        let map = try render(times.last ?? 0, map: true)
        for _ in 0..<mapFrames { try await append(map) }

        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? ExportError.writer }
        progress(1)
        return url
    }
}

/// Ein Bild des Sternbild-Videos. Feste Schriftgrößen: ein gerendertes Bild
/// für andere, keine Oberfläche, die mit den Einstellungen wachsen soll.
struct ConstellationVideoFrame: View {
    let words: [ConstellationWord]
    let layout: ConstellationLayout
    let positionMs: Int64
    let beats: [Double]
    let caption: String
    let title: String
    let artist: String
    let map: Bool

    var body: some View {
        ZStack {
            Color.black
            RhythmicConstellationCanvas(
                words: words, layout: layout, positionMs: positionMs,
                audioPosition: Double(positionMs) / 1000, beats: beats,
                historyIndex: nil, overview: map, finale: nil, reduced: false
            )
            VStack(spacing: 6) {
                Text(title.uppercased())
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(2.2)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
                Text(artist)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if !caption.isEmpty {
                    Text(caption)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white.opacity(0.92))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .shadow(color: .black.opacity(0.6), radius: 4)
                }
                Text(verbatim: "RED Bit")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(3)
                    .foregroundStyle(.white.opacity(0.35))
                    .padding(.top, 8)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 34)
        }
    }
}

/// Knopf im Sternbild: erst „Video erstellen“, dann Fortschritt, dann Teilen.
struct ConstellationVideoShareButton: View {
    let words: [ConstellationWord]
    let layout: ConstellationLayout
    let beats: [Double]
    let lineTexts: [String]
    let title: String
    let artist: String
    @State private var progress: Double?
    @State private var videoURL: URL?
    @State private var failed = false
    @State private var job: Task<Void, Never>?

    var body: some View {
        Group {
            if let videoURL {
                ShareLink(item: videoURL) {
                    Image(systemName: "square.and.arrow.up")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Share constellation video")
            } else if let progress {
                ProgressView(value: progress)
                    .progressViewStyle(.circular)
                    .tint(.white)
                    .frame(width: 44, height: 44)
                    .accessibilityLabel("Creating video…")
            } else {
                Button {
                    job = Task { await run() }
                } label: {
                    Image(systemName: failed ? "exclamationmark.triangle" : "film")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(words.isEmpty)
                .accessibilityLabel(failed ? "The video could not be created." : "Share as video")
            }
        }
        .font(.caption)
        .foregroundStyle(.white.opacity(0.6))
        .accessibilityIdentifier("red.lyrics.constellation.video")
        // Neuer Song: altes Video gilt nicht mehr.
        .onChange(of: title) { job?.cancel(); videoURL = nil; progress = nil; failed = false }
        .onDisappear { job?.cancel() }
    }

    private func run() async {
        failed = false
        progress = 0
        do {
            videoURL = try await ConstellationVideoExport.export(
                words: words, layout: layout, beats: beats, lineTexts: lineTexts,
                title: title, artist: artist
            ) { value in progress = value }
            Haptics.play(.select)
        } catch {
            failed = !(error is CancellationError)
        }
        progress = nil
    }
}
