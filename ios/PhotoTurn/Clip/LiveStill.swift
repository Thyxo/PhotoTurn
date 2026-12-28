// Stillbilledet i et Live Photo: samme fil med et id, der binder det til videoen (Apples "MakerNote" nr. 17).
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum LiveStill {
    /// Skriv billedet som JPEG med `id`. `date` sættes i billedets egne oplysninger; sted og kamera-id tages ikke med.
    static func write(_ src: URL, id: String, date: Date?, to dst: URL) throws {
        guard let s = CGImageSourceCreateWithURL(src as CFURL, nil), CGImageSourceGetCount(s) > 0 else { throw ClipError.noStill }
        var p = (CGImageSourceCopyPropertiesAtIndex(s, CGImageSourceGetPrimaryImageIndex(s), nil) as? [CFString: Any]) ?? [:]
        p[kCGImagePropertyMakerAppleDictionary] = ["17": id]
        p[kCGImagePropertyGPSDictionary] = nil
        p[kCGImageDestinationLossyCompressionQuality] = 0.95
        if let date {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy:MM:dd HH:mm:ss"
            let t = f.string(from: date)
            var e = (p[kCGImagePropertyExifDictionary] as? [CFString: Any]) ?? [:]
            e[kCGImagePropertyExifDateTimeOriginal] = t
            e[kCGImagePropertyExifDateTimeDigitized] = t
            e[kCGImagePropertyExifSubsecTimeOriginal] = nil
            e[kCGImagePropertyExifSubsecTimeDigitized] = nil
            e[kCGImagePropertyExifOffsetTime] = nil
            e[kCGImagePropertyExifOffsetTimeOriginal] = nil
            e[kCGImagePropertyExifOffsetTimeDigitized] = nil
            p[kCGImagePropertyExifDictionary] = e
            var x = (p[kCGImagePropertyTIFFDictionary] as? [CFString: Any]) ?? [:]
            x[kCGImagePropertyTIFFDateTime] = t
            p[kCGImagePropertyTIFFDictionary] = x
        }
        guard let d = CGImageDestinationCreateWithURL(dst as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw ClipError.noStill }
        CGImageDestinationAddImageFromSource(d, s, CGImageSourceGetPrimaryImageIndex(s), p as CFDictionary)
        guard CGImageDestinationFinalize(d) else { throw ClipError.noStill }
    }

    static func save(_ img: CGImage, to dst: URL) throws {
        guard let d = CGImageDestinationCreateWithURL(dst as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw ClipError.noStill }
        CGImageDestinationAddImage(d, img, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        guard CGImageDestinationFinalize(d) else { throw ClipError.noStill }
    }

    /// Billedet, vendt rigtigt, højst `px` på den lange led
    static func load(_ url: URL, px: Int) -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, CGImageSourceGetPrimaryImageIndex(s), [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: px] as CFDictionary)
    }
}
