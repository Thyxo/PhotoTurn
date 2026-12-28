// Ét billede i fremviseren, som i Fotos: knib for at zoome ind og ud, dobbelttryk, tryk for knapperne.
// Hold fingeren på et Live Photo: det afspilles med Apples egen visning (PHLivePhotoView). Billedet med kortet kan også
// afspilles af appen selv (`freeze`): så bliver kortets forside stående, til fingeren løftes.
import AVFoundation
import PhotosUI
import UIKit

final class PlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

final class ZoomPhotoUIView: UIScrollView, UIScrollViewDelegate, UIGestureRecognizerDelegate, PHLivePhotoViewDelegate {
    struct Clip {
        var movie: URL?
        var live: PHLivePhoto?
        var freeze: Bool
        /// Filmen begynder i det øjeblik, fotoet er taget (sekunder)
        var start: Double = 0
        /// Filmens plads i fotoet (nil = den fylder det)
        var fit: StillFit?
    }

    let content = UIView()
    let baseView = UIImageView()
    private let filmView = PlayerView()
    /// Holder filmen inden for fotoets kant
    private let filmBox = UIView()
    private let liveView = PHLivePhotoView()

    var onTap: () -> Void = {}
    var onZoom: (Bool) -> Void = { _ in }
    var silent = false
    /// Det, der afspilles, når fingeren holdes (nil = et almindeligt foto)
    var clip: Clip? { didSet { if !playing { prepare() } } }
    /// Fingeren holdes på et Live Photo (billedet må ikke flytte sig)
    private(set) var playing = false

    var isZoomed: Bool { zoomScale > 1.01 }

    private var aspect: CGFloat = 1
    private var laidOut: (CGSize, CGFloat) = (.zero, 0)
    private var zoomed = false
    private var player: AVPlayer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 6
        bouncesZoom = true
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        backgroundColor = .clear
        addSubview(content)
        baseView.contentMode = .scaleToFill
        baseView.clipsToBounds = true
        content.addSubview(baseView)
        filmView.playerLayer.videoGravity = .resizeAspectFill
        filmBox.clipsToBounds = true
        filmBox.alpha = 0
        filmBox.isUserInteractionEnabled = false
        filmBox.addSubview(filmView)
        content.addSubview(filmBox)
        liveView.contentMode = .scaleAspectFill
        liveView.clipsToBounds = true
        liveView.isHidden = true
        liveView.isUserInteractionEnabled = false
        liveView.delegate = self
        content.addSubview(liveView)

        let dbl = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
        dbl.numberOfTapsRequired = 2
        addGestureRecognizer(dbl)
        let single = UITapGestureRecognizer(target: self, action: #selector(singleTap(_:)))
        single.require(toFail: dbl)
        addGestureRecognizer(single)
        let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
        press.minimumPressDuration = 0.22
        press.allowableMovement = 14
        press.delegate = self
        addGestureRecognizer(press)
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Indhold

    func set(base: CGImage?, aspect a: CGFloat) {
        if baseView.image?.cgImage !== base { baseView.image = base.map { UIImage(cgImage: $0) } }
        if a != aspect { aspect = a; setNeedsLayout() }
    }

    func resetZoom() {
        if zoomScale != 1 { setZoomScale(1, animated: false) }
        stop(animated: false)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        if laidOut.0 != bounds.size || laidOut.1 != aspect {
            laidOut = (bounds.size, aspect)
            zoomScale = 1
            let a = max(0.05, aspect)
            let w = min(bounds.width, bounds.height * a), h = w / a
            content.transform = .identity
            content.frame = CGRect(x: 0, y: 0, width: w, height: h)
            for v in [baseView, filmBox, liveView] { v.frame = content.bounds }
            layFilm(clip?.fit?.fill)
            contentSize = content.frame.size
            centerContent()
            contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
        }
    }

    /// Bladring og rulning venter, mens et Live Photo spiller
    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        if g === panGestureRecognizer && playing { return false }
        if g is UILongPressGestureRecognizer { return clip != nil }
        return super.gestureRecognizerShouldBegin(g)
    }

    private func centerContent() {
        let s = content.frame.size
        let dx = max(0, (bounds.width - s.width) / 2), dy = max(0, (bounds.height - s.height) / 2)
        let inset = UIEdgeInsets(top: dy, left: dx, bottom: dy, right: dx)
        if contentInset != inset { contentInset = inset }
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerContent()
        let z = zoomScale > 1.01
        if z != zoomed { zoomed = z; onZoom(z) }
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        let z = scale > 1.01
        if z != zoomed { zoomed = z; onZoom(z) }
    }

    // MARK: Tryk

    @objc private func doubleTap(_ g: UITapGestureRecognizer) {
        if zoomScale > 1.01 {
            setZoomScale(1, animated: true)
        } else {
            let p = g.location(in: content)
            let s: CGFloat = 2.5
            let size = CGSize(width: bounds.width / s, height: bounds.height / s)
            zoom(to: CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }
    }

    @objc private func singleTap(_ g: UITapGestureRecognizer) { onTap() }

    // MARK: Hold fingeren på billedet

    private func layFilm(_ b: StillFit.Box?) {
        let s = content.bounds.size
        guard let b else { filmView.transform = .identity; filmView.frame = content.bounds; return }
        // flyttes med en transform: så følger billedet med i overgangen
        let full = clip?.fit?.fill ?? b
        filmView.transform = .identity
        filmView.frame = CGRect(x: full.x * s.width, y: full.y * s.height, width: full.w * s.width, height: full.h * s.height)
        filmView.transform = CGAffineTransform(a: b.w / full.w, b: 0, c: 0, d: b.h / full.h,
                                               tx: (b.x + b.w / 2 - full.x - full.w / 2) * s.width, ty: (b.y + b.h / 2 - full.y - full.h / 2) * s.height)
    }

    private func rewind(_ p: AVPlayer, then: @escaping @Sendable (Bool) -> Void = { _ in }) {
        p.seek(to: CMTime(seconds: clip?.start ?? 0, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: then)
    }

    /// Gør filmen klar på forhånd, så den starter med det samme
    private func prepare() {
        if liveView.livePhoto !== clip?.live { liveView.livePhoto = clip?.live }
        let use = clip.flatMap { $0.freeze || $0.live == nil ? $0.movie : nil }
        if use == nil { player = nil; filmView.playerLayer.player = nil; return }
        if let p = player, (p.currentItem?.asset as? AVURLAsset)?.url == use { return }
        let p = AVPlayer(url: use!)
        p.actionAtItemEnd = .pause          // sidste billede bliver stående
        p.automaticallyWaitsToMinimizeStalling = false
        player = p
        filmView.playerLayer.player = p
        filmBox.alpha = 0
        rewind(p)
    }

    @objc private func pressed(_ g: UILongPressGestureRecognizer) {
        switch g.state {
        case .began: play()
        case .ended, .cancelled, .failed: stop(animated: true)
        default: break
        }
    }

    private func play() {
        guard let clip, !playing else { return }
        playing = true
        // som Fotos: lyden følger lydløs-knappen
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
        if let p = player {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            p.isMuted = silent
            rewind(p) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.playing, self.player === p else { return }
                    // filmen lægges præcist oven på fotoet og glider derfra ud, til den fylder det hele
                    let fit = self.clip?.fit
                    self.layFilm(fit?.place)
                    p.play()
                    UIView.animate(withDuration: 0.12, delay: 0, options: .beginFromCurrentState) { self.filmBox.alpha = 1 }
                    if let fit, fit.fill != fit.place {
                        UIView.animate(withDuration: 0.45, delay: 0.08, options: [.curveEaseInOut, .beginFromCurrentState]) { self.layFilm(fit.fill) }
                    }
                }
            }
        } else if clip.live != nil {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            liveView.isMuted = silent
            liveView.isHidden = false
            liveView.startPlayback(with: .full)
        } else { playing = false }
    }

    private func stop(animated: Bool) {
        guard playing else { return }
        playing = false
        if let p = player {
            UIView.animate(withDuration: animated ? 0.2 : 0, delay: 0, options: .beginFromCurrentState) { self.filmBox.alpha = 0 } completion: { _ in
                if !self.playing { p.pause() }
            }
        }
        if !liveView.isHidden { liveView.stopPlayback() }
        prepare()
    }

    func livePhotoView(_ v: PHLivePhotoView, didEndPlaybackWith style: PHLivePhotoViewPlaybackStyle) { v.isHidden = true }
}
