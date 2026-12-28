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

do {
    let clip = out.appendingPathComponent("clip.mov")
    var info = try await ClipVideo.normalize(src, to: clip)
    lap("ind \(info)")
    info.still = 0.5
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
