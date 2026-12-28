// Billedet med kortet, som fremviseren ser det: hvilket kort er valgt, og hvilken film hører til.
// Stillbilledet er det samme for alle kort (bagsiden), så et kortvalg ændrer aldrig noget, tilskueren kan se.
import Photos
import SwiftUI

@MainActor @Observable
final class Trick {
    /// Valgt forside (nil = kortet fra optagelsen)
    private(set) var face: Face?
    /// Filmen er klar
    private(set) var movie: URL?
    /// Samme som et Live Photo (når appen skal opføre sig præcis som iPhonen)
    @ObservationIgnored private(set) var live: PHLivePhoto?

    private static let key = "phototurn.face"

    init() { face = UserDefaults.standard.string(forKey: Self.key).flatMap(Face.init(stored:)) }

    func set(_ f: Face?) {
        face = f
        UserDefaults.standard.set(f?.stored, forKey: Self.key)
    }

    /// Find filmen til det valgte kort. Er den ikke lavet endnu, er der ingen film, til den er.
    func refresh(_ studio: Studio) {
        let url = !studio.hasClip ? nil : (face == nil ? Studio.clip : studio.movie(face))
        guard url != movie || (url != nil && live == nil) else { return }
        movie = url
        live = nil
        guard let url, face != nil else { return }
        PHLivePhoto.request(withResourceFileURLs: [Studio.still, url], placeholderImage: nil, targetSize: .zero, contentMode: .aspectFit) { [weak self] l, _ in
            guard let l else { return }
            Task { @MainActor in if self?.movie == url { self?.live = l } }
        }
    }

    /// Alle film er lavet om
    func forget() { movie = nil; live = nil }
}
