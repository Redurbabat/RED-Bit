// Prüft den Cover-Zuschnitt im Originalformat (FullFrameArtwork) ohne Netzwerk.
import AppKit
typealias PlatformImage = NSImage

var failures = 0
func check(_ ok: Bool, _ label: String) { print(ok ? "PASS" : "FAIL", label); if !ok { failures += 1 } }
func px(_ i: NSImage) -> (Int, Int) { let c = i.cgImage(forProposedRect: nil, context: nil, hints: nil)!; return (c.width, c.height) }

func canvas(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> NSImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(ctx); return NSImage(cgImage: ctx.makeImage()!, size: .zero)
}
let darkTopCover = canvas(600, 600) { c in
    c.setFillColor(NSColor.orange.cgColor); c.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
    c.setFillColor(NSColor.black.cgColor); c.fill(CGRect(x: 0, y: 450, width: 600, height: 150))
}
check(px(FullFrameArtwork.trimmingLetterbox(darkTopCover)) == (600, 600), "Cover mit dunklem Streifen nur oben bleibt ganz")
let black = canvas(300, 300) { c in c.setFillColor(NSColor.black.cgColor); c.fill(CGRect(x: 0, y: 0, width: 300, height: 300)) }
check(px(FullFrameArtwork.trimmingLetterbox(black)) == (300, 300), "Ganz schwarzes Cover bleibt ganz")
let pillar = canvas(640, 360) { c in
    c.setFillColor(NSColor.black.cgColor); c.fill(CGRect(x: 0, y: 0, width: 640, height: 360))
    c.setFillColor(NSColor.systemTeal.cgColor); c.fill(CGRect(x: 80, y: 0, width: 480, height: 360))
}
let pillarTrim = px(FullFrameArtwork.trimmingLetterbox(pillar))
check(pillarTrim.1 == 360 && (476...484).contains(pillarTrim.0), "Seitliche Balken (4:3 im 16:9-Rahmen) werden entfernt \(pillarTrim)")
// Ein echtes 4:3-Bild ohne Balken (hell) bleibt ganz.
let bright = NSImage(size: NSSize(width: 400, height: 300))
bright.lockFocus(); NSColor.systemYellow.setFill(); NSRect(x: 0, y: 0, width: 400, height: 300).fill(); bright.unlockFocus()
let brightCG = NSImage(cgImage: bright.cgImage(forProposedRect: nil, context: nil, hints: nil)!, size: .zero)
check(px(FullFrameArtwork.trimmingLetterbox(brightCG)).1 == px(brightCG).1, "Helles 4:3-Bild ohne Balken bleibt ganz")
let letterbox = canvas(480, 360) { c in
    c.setFillColor(NSColor.black.cgColor); c.fill(CGRect(x: 0, y: 0, width: 480, height: 360))
    c.setFillColor(NSColor.systemPink.cgColor); c.fill(CGRect(x: 0, y: 45, width: 480, height: 270))
}
let letterboxTrim = px(FullFrameArtwork.trimmingLetterbox(letterbox))
check(letterboxTrim.0 == 480 && (264...270).contains(letterboxTrim.1), "4:3-Vorschau mit Balken oben und unten wird zum 16:9-Bild \(letterboxTrim)")
let tiny = canvas(120, 90) { c in c.setFillColor(NSColor.gray.cgColor); c.fill(CGRect(x: 0, y: 0, width: 120, height: 90)) }
check(FullFrameArtwork.isPlaceholder(tiny), "120×90 gilt als YouTube-Platzhalter")
check(!FullFrameArtwork.isPlaceholder(letterbox), "480×360 ist kein Platzhalter")
check(FullFrameArtwork.videoURL("https://i.ytimg.com/vi/abcDEF12345/hqdefault.jpg?sqp=x&rs=y") == "https://i.ytimg.com/vi/abcDEF12345/hq720.jpg", "hqdefault wird zur 16:9-Fassung")
check(FullFrameArtwork.videoURL("https://i.ytimg.com/vi/abcDEF12345/hq720.jpg?sqp=x") == "https://i.ytimg.com/vi/abcDEF12345/hq720.jpg?sqp=x", "Vorhandenes hq720 bleibt samt Signatur")
check(FullFrameArtwork.videoURL("https://lh3.googleusercontent.com/abc=w544-h544") == nil, "Quadratische YouTube-Music-Cover bleiben unberührt")
check(FullFrameArtwork.videoURL("https://evil.example/vi/x/hqdefault.jpg") == nil, "Fremde Hosts werden nicht umgeschrieben")
print(failures == 0 ? "PASS Cover im Originalformat" : "FAIL \(failures) Prüfungen")
exit(failures == 0 ? 0 : 1)
