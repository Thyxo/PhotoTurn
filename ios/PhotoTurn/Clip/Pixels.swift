// CGImage ↔ pixels (sRGB), og kortbillederne i Resources/Cards.
import CoreGraphics
import CoreText
import Foundation
import ImageIO

enum Pixels {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Tegn i en w × h stor sRGB-flade (række 0 = øverst), på hvidt (eller sort)
    static func draw(w: Int, h: Int, paper: CGFloat = 1, _ f: (CGContext) -> Void) -> RGBA8 {
        var o = RGBA8(w: w, h: h)
        o.px.withUnsafeMutableBytes { b in
            guard let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            c.setFillColor(CGColor(srgbRed: paper, green: paper, blue: paper, alpha: 1))
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.interpolationQuality = .high
            f(c)
        }
        return o
    }

    static func from(_ i: CGImage, w: Int? = nil, h: Int? = nil, paper: CGFloat = 1) -> RGBA8 {
        let ww = w ?? i.width, hh = h ?? i.height
        return draw(w: ww, h: hh, paper: paper) { $0.draw(i, in: CGRect(x: 0, y: 0, width: ww, height: hh)) }
    }

    static func image(_ b: RGBA8) -> CGImage? {
        guard b.w > 0, b.h > 0, let p = CGDataProvider(data: Data(b.px) as CFData) else { return nil }
        return CGImage(width: b.w, height: b.h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: b.w * 4, space: sRGB,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: p, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// Forsiderne: de 52 kort og kort med et skrevet ord
enum CardArt {
    /// Mappen med AS.png, 10H.png … (sættes af testen; ellers appens egen)
    nonisolated(unsafe) static var folder: URL = (Bundle.main.resourceURL ?? URL(fileURLWithPath: "/")).appendingPathComponent("Cards", isDirectory: true)

    static func pixels(_ code: String, w: Int = 540, h: Int = 754) -> RGBA8? {
        guard let s = CGImageSourceCreateWithURL(folder.appendingPathComponent(code + ".png") as CFURL, nil),
              let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { return nil }
        return Pixels.from(i, w: w, h: h)
    }

    /// Alle 52 i 180 × 251 til genkendelse
    static let library = CardMatch.Library(arts: Card.all.compactMap { c in pixels(c.code, w: 180, h: 251).map { (c.code, $0) } })

    /// Et ellers blankt kort med ordet skrevet med tusch, lidt skråt
    static func word(_ text: String, w: Int = 540, h: Int = 754) -> RGBA8 {
        Pixels.draw(w: w, h: h) { c in
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return }
            // lange ord deles på flere linjer ved mellemrum
            var lines: [String] = []
            for part in t.split(separator: " ").map(String.init) {
                if let l = lines.last, l.count + part.count < 8 { lines[lines.count - 1] = l + " " + part } else { lines.append(part) }
            }
            func line(_ s: String, _ size: CGFloat) -> (CTLine, CGRect) {
                let font = CTFontCreateWithName("MarkerFelt-Thin" as CFString, size, nil)
                let a = NSAttributedString(string: s, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(srgbRed: 0.1, green: 0.1, blue: 0.1, alpha: 1)])
                let l = CTLineCreateWithAttributedString(a)
                return (l, CTLineGetBoundsWithOptions(l, .useGlyphPathBounds))
            }
            var size: CGFloat = 170
            let maxW = CGFloat(w) * 0.8, maxH = CGFloat(h) * 0.7
            while size > 20, (lines.map { line($0, size).1.width }.max() ?? 0) > maxW || size * 1.1 * CGFloat(lines.count) > maxH { size -= 4 }
            c.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
            c.rotate(by: 0.045)
            let step = size * 1.1
            for (k, s) in lines.enumerated() {
                let (l, b) = line(s, size)
                let y = (CGFloat(lines.count - 1) / 2 - CGFloat(k)) * step
                c.textPosition = CGPoint(x: -b.midX, y: y - b.midY)
                CTLineDraw(l, c)
            }
        }
    }
}
