import SwiftUI
import AVFoundation
import CoreGraphics

/// Der Rückblick als kurzes, teilbares Video (MP4, 1080 × 1920, ohne Ton).
///
/// Jede Seite wird einmal mit `ImageRenderer` zu einem Bild gerendert; die
/// Bewegung (langsames Heranzoomen, weiche Überblendung zur nächsten Seite)
/// entsteht danach mit Core Graphics Bild für Bild. So bleibt der Export auch
/// auf älteren Geräten in wenigen Sekunden fertig. Ohne Musik, weil die App
/// die Titel nicht weitergeben darf. Alles bleibt auf dem Gerät, bis man teilt.
@MainActor
enum ReplayVideoExport {
    nonisolated static let size = CGSize(width: 1080, height: 1920)
    nonisolated private static let fps: Int32 = 30
    nonisolated private static let secondsPerSlide = 3.0
    nonisolated private static let crossfade = 0.5

    enum ExportError: Error { case render, writer }

    static func export(model: ReplayModel, progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        let covers = await loadCovers(model)
        var slides: [CGImage] = []
        for kind in ReplayVideoSlide.Kind.allCases where kind.isAvailable(in: model.summary) {
            let view = ReplayVideoSlide(kind: kind, model: model, covers: covers)
                .frame(width: size.width, height: size.height)
                .environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            guard let image = renderer.cgImage else { throw ExportError.render }
            slides.append(image)
            progress(0.2 * Double(slides.count) / Double(ReplayVideoSlide.Kind.allCases.count))
        }
        guard !slides.isEmpty else { throw ExportError.render }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("RED-Bit-Replay.mp4")
        try? FileManager.default.removeItem(at: url)
        let frozen = slides
        try await Task.detached(priority: .userInitiated) {
            try await ReplayVideoExport.encode(slides: frozen, to: url) { value in
                Task { @MainActor in progress(0.2 + 0.8 * value) }
            }
        }.value
        progress(1)
        return url
    }

    private static func loadCovers(_ model: ReplayModel) async -> [String: PlatformImage] {
        var result: [String: PlatformImage] = [:]
        var urls = model.summary.songs.prefix(5).compactMap(\.art)
        if let artist = model.summary.artists.first,
           let art = model.summary.songs.first(where: { $0.artist == artist.name })?.art {
            urls.append(art)
        }
        for url in urls where result[url] == nil {
            if let image = await ArtworkCache.shared.load(url) { result[url] = image }
        }
        return result
    }

    nonisolated private static func encode(
        slides: [CGImage], to url: URL, progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let width = Int(size.width), height = Int(size.height)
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

        let framesPerSlide = Int(secondsPerSlide * Double(fps))
        let fadeFrames = Int(crossfade * Double(fps))
        let total = framesPerSlide * slides.count
        let space = CGColorSpaceCreateDeviceRGB()

        for frame in 0..<total {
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
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) {
                context.setFillColor(CGColor(gray: 0, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                context.interpolationQuality = .high
                let index = frame / framesPerSlide
                let local = frame % framesPerSlide
                draw(slides[index], local: local, of: framesPerSlide, alpha: 1, in: context)
                // Die letzten Bilder einer Seite blenden schon die nächste ein.
                let fadeStart = framesPerSlide - fadeFrames
                if local >= fadeStart, index + 1 < slides.count {
                    let t = Double(local - fadeStart) / Double(fadeFrames)
                    draw(slides[index + 1], local: 0, of: framesPerSlide,
                         alpha: t * t * (3 - 2 * t), in: context)
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps))
            if frame % 15 == 0 { progress(Double(frame) / Double(total)) }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? ExportError.writer }
    }

    /// Zeichnet eine Seite, langsam von 100 % auf 106 % gezoomt.
    nonisolated private static func draw(_ image: CGImage, local: Int, of frames: Int,
                                         alpha: Double, in context: CGContext) {
        let scale = 1 + 0.06 * Double(local) / Double(max(frames - 1, 1))
        let w = size.width * scale, h = size.height * scale
        let rect = CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
        context.saveGState()
        context.setAlpha(CGFloat(alpha))
        context.draw(image, in: rect)
        context.restoreGState()
    }
}

/// Eine Seite des Rückblick-Videos, für 1080 × 1920 gesetzt. Feste
/// Schriftgrößen wie beim Poster: Es ist ein gerendertes Bild für andere, keine
/// Oberfläche, deren Text mit den Einstellungen des Absenders wachsen soll.
struct ReplayVideoSlide: View {
    enum Kind: CaseIterable {
        case intro, minutes, topSong, topArtist, topFive, summary

        func isAvailable(in summary: ReplaySummary) -> Bool {
            switch self {
            case .topSong, .topFive: !summary.songs.isEmpty
            case .topArtist: !summary.artists.isEmpty
            default: true
            }
        }
    }

    let kind: Kind
    let model: ReplayModel
    let covers: [String: PlatformImage]

    private static let red = Color(red: 0.86, green: 0.14, blue: 0.24)

    private var heroCover: PlatformImage? {
        switch kind {
        case .topArtist:
            let name = model.summary.artists.first?.name
            return model.summary.songs.first { $0.artist == name }?.art.flatMap { covers[$0] }
        default:
            return model.summary.songs.first?.art.flatMap { covers[$0] }
        }
    }

    var body: some View {
        ZStack {
            background
            VStack(alignment: .leading, spacing: 28) {
                Text(verbatim: "RED BIT REPLAY")
                    .font(.system(size: 34, weight: .heavy))
                    .tracking(4)
                    .foregroundStyle(Self.red)
                Text(verbatim: model.summary.label)
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                Spacer(minLength: 0)
                content
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 90)
            .padding(.vertical, 140)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .foregroundStyle(.white)
    }

    private var background: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.33, green: 0.04, blue: 0.10), .black],
                           startPoint: .top, endPoint: .bottom)
            if let cover = heroCover {
                Self.image(cover)
                    .resizable()
                    .scaledToFill()
                    .frame(width: ReplayVideoExport.size.width, height: ReplayVideoExport.size.height)
                    .blur(radius: 80)
                    .opacity(0.55)
                    .clipped()
            }
            LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.75)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    @ViewBuilder
    private var content: some View {
        let s = model.summary
        switch kind {
        case .intro:
            VStack(alignment: .leading, spacing: 24) {
                Text("Your year in music")
                    .font(.system(size: 110, weight: .heavy))
                    .minimumScaleFactor(0.5)
                Text(verbatim: model.holder)
                    .font(.system(size: 56, weight: .bold))
                    .foregroundStyle(.white.opacity(0.8))
            }
        case .minutes:
            VStack(alignment: .leading, spacing: 16) {
                Text("You listened to")
                    .font(.system(size: 56, weight: .semibold))
                Text(verbatim: ReplayModel.grouped(s.minutes))
                    .font(.system(size: 220, weight: .heavy, design: .rounded))
                    .minimumScaleFactor(0.4)
                    .lineLimit(1)
                    .foregroundStyle(Self.red)
                Text("minutes of music")
                    .font(.system(size: 56, weight: .semibold))
            }
        case .topSong:
            if let song = s.songs.first {
                VStack(alignment: .leading, spacing: 30) {
                    Text("Your top song")
                        .font(.system(size: 52, weight: .bold))
                        .foregroundStyle(Self.red)
                    cover(song.art, side: 760)
                    Text(verbatim: song.title)
                        .font(.system(size: 76, weight: .heavy))
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                    Text(verbatim: song.artist)
                        .font(.system(size: 48, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                    Text("Played \(song.plays) times")
                        .font(.system(size: 40))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
        case .topArtist:
            if let artist = s.artists.first {
                VStack(alignment: .leading, spacing: 24) {
                    Text("Your top artist")
                        .font(.system(size: 52, weight: .bold))
                        .foregroundStyle(Self.red)
                    Text(verbatim: artist.name)
                        .font(.system(size: 130, weight: .heavy))
                        .lineLimit(3)
                        .minimumScaleFactor(0.4)
                    Text(verbatim: ReplayModel.formatListening(artist.ms))
                        .font(.system(size: 48, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                }
            }
        case .topFive:
            VStack(alignment: .leading, spacing: 34) {
                Text("Your top 5")
                    .font(.system(size: 52, weight: .bold))
                    .foregroundStyle(Self.red)
                ForEach(Array(s.songs.prefix(5).enumerated()), id: \.offset) { index, song in
                    HStack(spacing: 30) {
                        Text(verbatim: "\(index + 1)")
                            .font(.system(size: 64, weight: .heavy, design: .rounded))
                            .frame(width: 70, alignment: .leading)
                        cover(song.art, side: 150)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: song.title)
                                .font(.system(size: 44, weight: .bold))
                                .lineLimit(1)
                            Text(verbatim: song.artist)
                                .font(.system(size: 34))
                                .foregroundStyle(.white.opacity(0.7))
                                .lineLimit(1)
                        }
                    }
                }
            }
        case .summary:
            VStack(alignment: .leading, spacing: 22) {
                Text("\(s.distinctSongs) songs")
                    .font(.system(size: 96, weight: .heavy))
                Text("\(s.distinctArtists) artists")
                    .font(.system(size: 96, weight: .heavy))
                Text("\(s.totalPlays) plays")
                    .font(.system(size: 96, weight: .heavy))
                    .foregroundStyle(Self.red)
                Text("Made with RED Bit")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.top, 30)
            }
        }
    }

    @ViewBuilder
    private func cover(_ url: String?, side: CGFloat) -> some View {
        Group {
            if let url, let image = covers[url] {
                Self.image(image).resizable().scaledToFill()
            } else {
                Self.red.opacity(0.4)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * 0.06, style: .continuous))
    }

    private static func image(_ image: PlatformImage) -> Image {
        #if os(iOS)
        Image(uiImage: image)
        #else
        Image(nsImage: image)
        #endif
    }
}

/// Knopf im Teilen-Blatt: erstellt das Video und bietet es dann zum Teilen an.
struct ReplayVideoShareButton: View {
    let model: ReplayModel
    @State private var progress: Double?
    @State private var videoURL: URL?
    @State private var failed = false

    var body: some View {
        VStack(spacing: 8) {
            if let videoURL {
                ShareLink(item: videoURL) {
                    Label("Share video", systemImage: "play.rectangle.fill")
                }
                .buttonStyle(.borderedProminent)
            } else if let progress {
                ProgressView(value: progress) {
                    Text("Creating video…")
                }
                .frame(maxWidth: 240)
            } else {
                Button {
                    Task { await run() }
                } label: {
                    Label("Create video", systemImage: "film")
                }
                .buttonStyle(.bordered)
            }
            if failed {
                Text("The video could not be created.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func run() async {
        failed = false
        progress = 0
        do {
            videoURL = try await ReplayVideoExport.export(model: model) { value in
                progress = value
            }
        } catch {
            failed = true
        }
        progress = nil
    }
}
