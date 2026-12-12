import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Das ganze Bild im Quadrat: vorne vollständig (`scaledToFit`), dahinter
/// dasselbe Bild füllend und weichgezeichnet. Ein quadratisches Cover sieht
/// genauso aus wie bisher; nur breite Bilder zeigen das Band.
struct FullFrameArtwork: View {
    let image: PlatformImage

    var body: some View {
        // Beide Ebenen hängen als Overlay an einer leeren Fläche: so bestimmt
        // der Cover-Rahmen die Größe und nicht das füllende Hintergrundbild.
        Color.clear
            .overlay {
                picture.scaledToFill()
                    .blur(radius: 26, opaque: true)
                    .overlay(Color.black.opacity(0.22))
            }
            .overlay {
                picture.scaledToFit()
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
            }
            .clipped()
    }

    /// Die volle 16:9-Fassung eines YouTube-Videobilds (`hq720.jpg`, 1280×720),
    /// statt der 4:3-Vorschau mit schwarzen Balken. Nil für alles andere.
    static func videoURL(_ url: String) -> String? {
        guard let parts = URLComponents(string: url), let host = parts.host,
              host == "ytimg.com" || host.hasSuffix(".ytimg.com") else { return nil }
        let path = parts.path.split(separator: "/")
        guard path.count >= 3, path[0] == "vi" || path[0] == "vi_webp" else { return nil }
        if path.last == "hq720.jpg" { return url }
        return "https://i.ytimg.com/vi/\(path[1])/hq720.jpg"
    }

    private var picture: Image {
        #if os(iOS)
        Image(uiImage: image).resizable()
        #else
        Image(nsImage: image).resizable()
        #endif
    }

    /// Videobilder tragen oft eingebrannte schwarze Balken: die 4:3-Vorschau
    /// rund um ein 16:9-Video, oder ein Breitbild-Video in einem 16:9-Rahmen.
    /// Ganz gezeigt stünden die Balken mit im Bild. Abgeschnitten werden nur
    /// fast schwarze Ränder, die oben und unten (oder links und rechts) etwa
    /// gleich breit sind; ein dunkles Albumcover bleibt so unberührt.
    static func trimmingLetterbox(_ image: PlatformImage) -> PlatformImage {
        if let done = trimmed.object(forKey: image) { return done }
        let result = computeTrim(image)
        trimmed.setObject(result, forKey: image)
        return result
    }

    /// Ergebnis je Bildobjekt, damit der Zuschnitt nicht bei jedem Neuzeichnen läuft.
    private static let trimmed: NSCache<PlatformImage, PlatformImage> = {
        let cache = NSCache<PlatformImage, PlatformImage>()
        cache.countLimit = 24
        return cache
    }()

    private static func computeTrim(_ image: PlatformImage) -> PlatformImage {
        guard let cg = cgImage(image), cg.width >= 32, cg.height >= 32 else { return image }
        let rows = darkEdges(cg, alongHeight: true)
        let columns = darkEdges(cg, alongHeight: false)
        let width = CGFloat(cg.width), height = CGFloat(cg.height)
        var rect = CGRect(x: 0, y: 0, width: width, height: height)
        if let rows {
            rect.origin.y = CGFloat(rows.start) * height
            rect.size.height = CGFloat(rows.end - rows.start) * height
        }
        if let columns {
            rect.origin.x = CGFloat(columns.start) * width
            rect.size.width = CGFloat(columns.end - columns.start) * width
        }
        rect = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard rect.size != CGSize(width: width, height: height),
              let cropped = cg.cropping(to: rect) else { return image }
        #if os(iOS)
        return UIImage(cgImage: cropped, scale: image.scale, orientation: image.imageOrientation)
        #else
        return NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height))
        #endif
    }

    /// Anteil (0…1) des hellen Inhalts entlang einer Achse, oder nil, wenn kein
    /// symmetrischer dunkler Rand da ist.
    private static func darkEdges(_ cg: CGImage, alongHeight: Bool) -> (start: Double, end: Double)? {
        let steps = 180, across = 12
        let width = alongHeight ? across : steps
        let height = alongHeight ? steps : across
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .medium
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        // Helligster Wert je Zeile (bzw. Spalte); die Bitmap liegt im Speicher
        // von oben nach unten.
        func brightest(_ index: Int) -> Int {
            var value = 0
            for other in 0..<across {
                let x = alongHeight ? other : index
                let y = alongHeight ? index : other
                let offset = (y * width + x) * 4
                value = max(value, Int(pixels[offset]), Int(pixels[offset + 1]), Int(pixels[offset + 2]))
            }
            return value
        }
        let threshold = 28
        var lead = 0
        while lead < steps / 2, brightest(lead) < threshold { lead += 1 }
        var trail = 0
        while trail < steps / 2, brightest(steps - 1 - trail) < threshold { trail += 1 }
        // Mindestens 3 % je Seite, höchstens ein Drittel, und beide Seiten fast gleich.
        let minimum = steps * 3 / 100
        guard lead >= minimum, trail >= minimum, lead < steps / 3, trail < steps / 3,
              abs(lead - trail) <= steps * 4 / 100 else { return nil }
        // Eine Zeile Sicherheitsabstand, damit kein dunkler Saum stehen bleibt.
        let start = Double(min(lead + 1, steps / 3)) / Double(steps)
        let end = Double(steps - min(trail + 1, steps / 3)) / Double(steps)
        return (start, end)
    }

    /// 120×90 und kleiner: YouTubes Ersatzbild für eine fehlende Fassung.
    static func isPlaceholder(_ image: PlatformImage) -> Bool {
        guard let cg = cgImage(image) else { return false }
        return cg.width <= 120 && cg.height <= 90
    }

    private static func cgImage(_ image: PlatformImage) -> CGImage? {
        #if os(iOS)
        image.cgImage
        #else
        image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #endif
    }
}
