// Prøv hele kortskiftet på et klip (Linux/macOS): se scripts/flip-demo.py
// flip klip.rgba B H antal kortmappe nyt-kort ud.rgba gt-ud.json
import Foundation

let a = CommandLine.arguments
let W = Int(a[2])!, H = Int(a[3])!, N = Int(a[4])!
let fh = FileHandle(forReadingAtPath: a[1])!
func frame(_ i: Int) -> RGBA8 {
    let f = FileHandle(forReadingAtPath: a[1])!
    f.seek(toFileOffset: UInt64(i * W * H * 4))
    return RGBA8(w: W, h: H, px: [UInt8](f.readData(ofLength: W * H * 4)))
}
var arts: [(name: String, art: RGBA8)] = []
for f in try! FileManager.default.contentsOfDirectory(atPath: a[5]).sorted() where f.hasSuffix(".rgba") {
    let p = f.dropLast(5).split(separator: "_")
    arts.append((String(p[0]), RGBA8(w: Int(p[1])!, h: Int(p[2])!, px: [UInt8](FileManager.default.contents(atPath: a[5] + "/" + f)!))))
}
let lib = CardMatch.Library(arts: arts)
var t = Date()
func lap(_ s: String) { print(s, String(format: "%.1f s", Date().timeIntervalSince(t))); t = Date() }
FlipTrack.debug = ProcessInfo.processInfo.environment["DEBUG"] != nil
CardMatch.debug = ProcessInfo.processInfo.environment["MDEBUG"] != nil
var plan = FlipPlan(count: N)
var anchor: FlipTrack.Anchor?
for i in plan.anchorFrames { if let c = FlipTrack.anchor(frame(i), frame: i, library: lib), c.score > anchor?.score ?? 0 { anchor = c }; if (anchor?.score ?? 0) > 0.9 { break } }
guard let anchor else { print("intet kort"); exit(1) }
lap("anker \(anchor.frame) \(anchor.name ?? "?") \(anchor.score)")
let cam = FlipCamera(w: W, h: H)
func par<T>(_ n: Int, _ f: @escaping (Int) -> T) -> [T] {
    var o = [T?](repeating: nil, count: n); let l = NSLock()
    DispatchQueue.concurrentPerform(iterations: n) { i in let v = f(i); l.lock(); o[i] = v; l.unlock() }
    return o.map { $0! }
}
let planes = par(N) { CardMatch.plane(frame($0), maxSide: 480) }
lap("små billeder")
let poses = FlipTrack.track(planes: planes, cam: cam, anchor: anchor)
lap("fulgt \(poses.count) billeder, \(poses.keys.min()!)-\(poses.keys.max()!)")
let keys = poses.keys.sorted()
let faces = FlipTrack.smooth(par(keys.count) { FlipTrack.polish(frame(keys[$0]), frame: keys[$0], pose: poses[keys[$0]]!, cam: cam, anchor: anchor) }.compactMap { $0 })
lap("hjørner")
try! JSONEncoder().encode(faces.map { [Double($0.frame), $0.score] + $0.quad.flatMap { [$0.x, $0.y] } }).write(to: URL(fileURLWithPath: a[8]))
var swaps = par(faces.count) { i in FaceSwap(image: frame(faces[i].frame), face: faces[i], anchor: anchor, maxHeight: 640,
    before: i > 0 ? faces[i - 1] : nil, after: i + 1 < faces.count ? faces[i + 1] : nil) }.compactMap { $0 }
FaceSwap.calibrate(&swaps)
lap("analyse \(swaps.count)")
let art = arts.first { $0.name == a[6] }!.art
let ov = par(swaps.count) { swaps[$0].render(art) }
lap("tegnet")
FileManager.default.createFile(atPath: a[7], contents: nil)
let o = FileHandle(forWritingAtPath: a[7])!
let at = Dictionary(uniqueKeysWithValues: swaps.indices.map { (swaps[$0].frame, $0) })
for i in 0..<N {
    var im = frame(i)
    if let k = at[i] { FaceSwap.lay(ov[k].0, at: ov[k].1, on: &im) }
    o.write(Data(im.px))
}
