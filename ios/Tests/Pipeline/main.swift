// Hele vejen på en rigtig Mac (CI): klip → kortet følges → nyt kort → ægte Live Photo, som Apples egen kode godtager.
// pipeline klip.mp4 kortmappe ud-mappe
import AVFoundation
import Foundation
import Photos
import UIKit

setvbuf(stdout, nil, _IONBF, 0)
let a = CommandLine.arguments
let src = URL(fileURLWithPath: a[1]), out = URL(fileURLWithPath: a[3])
CardArt.folder = URL(fileURLWithPath: a[2])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
var t = Date()
func lap(_ s: String) { print(s, String(format: "(%.1f s)", Date().timeIntervalSince(t))); t = Date() }
func need(_ ok: Bool, _ s: String) { print(ok ? "ok:" : "FEJL:", s); if !ok { exit(1) } }

/// Som iPhonens egne: liggende billeder med en drejning, og en kant udenom, der ikke skal ses (gjort sort her)
func phoneClip(_ img: RGBA8, to dst: URL, right: Int, down: Int, seenW: Int, seenH: Int) async throws {
    try? FileManager.default.removeItem(at: dst)
    let w = img.h, h = img.w
    let writer = try AVAssetWriter(outputURL: dst, fileType: .mov)
    var set = ClipVideo.settings(w: w, h: h, mbit: 20)
    set[AVVideoCleanApertureKey] = [AVVideoCleanApertureWidthKey: seenW, AVVideoCleanApertureHeightKey: seenH,
                                    AVVideoCleanApertureHorizontalOffsetKey: right, AVVideoCleanApertureVerticalOffsetKey: down]
    let i = AVAssetWriterInput(mediaType: .video, outputSettings: set)
    i.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(h), ty: 0)
    let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: ClipVideo.bgra)
    writer.add(i)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    let x0 = (w - seenW) / 2 + right, y0 = (h - seenH) / 2 + down
    for n in 0..<8 {
        var o: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, ClipVideo.bgra as CFDictionary, &o)
        let pb = o!
        CVPixelBufferLockBaseAddress(pb, [])
        let d = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(pb)
        for y in 0..<h {
            for x in 0..<w {
                let k = y * row + x * 4, s = (x * img.w + (img.w - 1 - y)) * 4      // vises drejet 90° med uret
                let hide = x < x0 || x >= x0 + seenW || y < y0 || y >= y0 + seenH
                for c in 0..<3 { d[k + 2 - c] = hide ? 0 : img.px[s + c] }
                d[k + 3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        while !i.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
        ad.append(pb, withPresentationTime: CMTime(value: CMTimeValue(n), timescale: 30))
    }
    i.markAsFinished()
    await writer.finishWriting()
    need(writer.status == .completed, "prøveklip med kant \(String(describing: writer.error))")
}

do {
    let clip = out.appendingPathComponent("clip.mov")
    var info = try await ClipVideo.normalize(src, to: clip)
    lap("ind \(info)")
    info.still = 0.5
    do {
        let full = await ClipMaker.frame(clip, at: 0.5)!
        let phone = out.appendingPathComponent("telefon.mov"), ready = out.appendingPathComponent("telefon-klar.mov")
        let sw = full.h - 160, sh = full.w - 120, right = 30, down = 16
        try await phoneClip(full, to: phone, right: right, down: down, seenW: sw, seenH: sh)
        let i = try await ClipVideo.normalize(phone, to: ready)
        need(i.h > i.w && abs(Double(i.w) / Double(i.h) - Double(sh) / Double(sw)) < 0.005 && i.count == 8, "kun det synlige udsnit: \(i)")
        let f = await ClipMaker.frame(ready, at: 0.1)!
        var edge = [Double]()
        for (x, y) in [(1, f.h / 2), (f.w - 2, f.h / 2), (f.w / 2, 1), (f.w / 2, f.h - 2)] { let k = (y * f.w + x) * 4; edge.append(Double(f.px[k]) + Double(f.px[k + 1]) + Double(f.px[k + 2])) }
        need(edge.min()! > 90, "ingen sort stribe \(edge)")
        let fit = StillFit.find(still: full, film: f)
        // drejet: ned i det gemte billede = til venstre, til højre = ned
        let want = StillFit.Box(x: Double(60 - down) / Double(full.w), y: Double(80 + right) / Double(full.h), w: Double(sh) / Double(full.w), h: Double(sw) / Double(full.h))
        let p = fit.place, off = max(abs(p.x - want.x), abs(p.y - want.y), abs(p.w - want.w), abs(p.h - want.h))
        need(off < 0.005, String(format: "filmen ligger på fotoet (%.4f, lighed %.2f)", off, fit.score))
        var diff = 0.0, n = 0.0
        for y in stride(from: 8, to: f.h - 8, by: 9) {
            for x in stride(from: 8, to: f.w - 8, by: 9) {
                let sx = Int((p.x + (Double(x) + 0.5) / Double(f.w) * p.w) * Double(full.w)), sy = Int((p.y + (Double(y) + 0.5) / Double(f.h) * p.h) * Double(full.h))
                for c in 0..<3 { diff += Double(f.px[(y * f.w + x) * 4 + c]) - Double(full.px[(sy * full.w + sx) * 4 + c]); n += 1 }
            }
        }
        need(abs(diff / n) < 3, String(format: "farverne er de samme (%.2f)", diff / n))
        lap("udsnit")
    }
    let track = try await ClipMaker.analyze(clip, info: info) { _ in }
    lap("fulgt: \(track.card ?? "?") \(track.faces.count) billeder fra \(track.faces.first!.frame)")
    need(track.card == "2C", "kortet genkendt")
    need(track.faces.count >= 28 && track.faces.last!.frame >= info.count - 2, "fulgt til enden")
    need(!track.stillShowsFace, "stillbilledet viser bagsiden")
    let maker = try await ClipMaker(clip: clip, track: track)
    lap("analyse")
    let id = UUID().uuidString
    let raw = out.appendingPathComponent("raw.jpg"), still = out.appendingPathComponent("still.jpg")
    try LiveStill.save(await ClipMaker.frame(clip, 15)!, to: raw)
    try LiveStill.write(raw, id: id, date: Date(timeIntervalSince1970: 1_718_360_000), to: still)
    for (name, art) in [("KH", CardArt.pixels("KH")!), ("9D", CardArt.pixels("9D")!), ("ord", CardArt.word("Paris"))] {
        let mov = out.appendingPathComponent(name + ".mov")
        try await maker.make(art, audio: src, id: id, to: mov)
        lap(name)
        let s = await ClipVideo.stillTime(AVURLAsset(url: mov))
        need(s != nil && abs(s! - 0.5) < 0.05, "still-tid \(String(describing: s))")
        let has = try await AVURLAsset(url: mov).loadTracks(withMediaType: .audio).count
        need(has == 1, "lyden er med")
        // farver og plads: uden for kortet er intet ændret; på kortet er trykket det nye korts
        let f = track.faces.last!
        let was = Pixels.from(await ClipMaker.frame(clip, f.frame)!), now = Pixels.from(await ClipMaker.frame(mov, f.frame)!)
        let xs = f.quad.map(\.x), ys = f.quad.map(\.y)
        let bx = Int(xs.min()! - 20)...Int(xs.max()! + 20), by = Int(ys.min()! - 20)...Int(ys.max()! + 20)
        var off = 0.0, n = 0.0, red = 0, dark = 0, white = 0
        for y in stride(from: 0, to: was.h, by: 3) {
            for x in stride(from: 0, to: was.w, by: 3) {
                let k = (y * was.w + x) * 4
                if bx.contains(x) && by.contains(y) {
                    let r = Int(now.px[k]), g = Int(now.px[k + 1]), b = Int(now.px[k + 2])
                    if r > g + 70 && r > b + 50 { red += 1 }
                    if max(r, g, b) < 90 { dark += 1 }
                    if min(r, g, b) > 165 { white += 1 }
                } else { for c in 0..<3 { off += abs(Double(was.px[k + c]) - Double(now.px[k + c])); n += 1 } }
            }
        }
        need(off / n < 3, String(format: "billedet omkring kortet er uændret (%.2f)", off / n))
        print("  rød \(red), mørk \(dark), hvid \(white)")
        need(name == "ord" ? red < white / 40 : red > white / 40, "det rigtige tryk er på kortet")
        let live: PHLivePhoto? = await withCheckedContinuation { c in
            var done = false
            PHLivePhoto.request(withResourceFileURLs: [still, mov], placeholderImage: nil, targetSize: .zero, contentMode: .aspectFit) { l, i in
                print("  svar", l as Any, i)
                if done || (i[PHLivePhotoInfoIsDegradedKey] as? Bool) == true { return }
                done = true
                c.resume(returning: l)
            }
        }
        need(live != nil, "godtaget som Live Photo: \(live?.size ?? .zero)")
    }
    // andet id = ikke et par: så ved vi, at tjekket ovenfor betyder noget
    print("færdig")
} catch { print("FEJL:", error); exit(1) }
