// Den skjulte liste (hold 0,5 sek. på "Bibliotek"): kortet og datoen. Ét tryk på et kort = valgt, og listen lukker.
// Bruges uset, før telefonen vises. Tandhjulet åbner indstillingerne.
import AVKit
import PhotosUI
import SwiftUI

struct Chooser: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var settings = false
    @State private var word = ""
    @FocusState private var typing: Bool

    private let suits: [Suit] = [.spades, .hearts, .clubs, .diamonds]

    var body: some View {
        VStack(spacing: 10) {
            top
            if app.studio.hasClip { place; grid; bottom } else { ClipIntro().frame(maxHeight: .infinity) }
        }
        .padding(.vertical, 8)
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .sheet(isPresented: $settings) { SecretPanel() }
        .onAppear { if case .word(let w)? = app.trick.face { word = w } }
    }

    private var top: some View {
        HStack(spacing: 10) {
            if app.studio.hasClip {
                ClipLoop(url: app.trick.movie)
                    .frame(width: 60, height: 80)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                Text(StudioText.line(app)).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(3)
            }
            Spacer(minLength: 4)
            if app.home.ready {
                Button { app.startPerform() } label: { Image(systemName: "house.fill").font(.system(size: 19)).frame(width: 40, height: 44) }
            }
            Button { settings = true } label: { Image(systemName: "gearshape.fill").font(.system(size: 20)).frame(width: 40, height: 44) }
            Button("Luk") { dismiss() }.font(.system(size: 16, weight: .medium))
        }
        .padding(.horizontal, 14)
    }

    private var title: String {
        guard app.studio.hasClip else { return "Billedet vender sig" }
        return app.trick.face?.label ?? "Kortet fra optagelsen"
    }

    private var place: some View {
        @Bindable var app = app
        return HStack(spacing: 10) {
            Picker("Plads", selection: $app.s.place) {
                Text("Følger").tag("follow")
                Text("Dato").tag("date")
            }
            .pickerStyle(.segmented)
            .onChange(of: app.s.place) { _, _ in app.placeChanged() }
            DatePicker("Dato", selection: Binding(get: { app.s.day }, set: { app.setDay($0) }), in: ...Date(), displayedComponents: .date)
                .labelsHidden()
                .environment(\.locale, Dates.locale)
                .opacity(app.s.place == "date" ? 1 : 0.45)
        }
        .padding(.horizontal, 12)
    }

    // 4 kolonner (kulør) × 13 rækker (A … K): store felter, ét tryk
    private var grid: some View {
        VStack(spacing: 4) {
            ForEach(1...13, id: \.self) { r in
                HStack(spacing: 4) {
                    ForEach(suits, id: \.rawValue) { suit in cell(Card(r, suit)) }
                }
            }
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
    }

    private func cell(_ c: Card) -> some View {
        let on = app.trick.face == .card(c)
        return Button { pick(.card(c)) } label: {
            Text(c.label)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(c.suit.isRed ? Color.red : Color.white)
                .opacity(app.studio.done.contains(c.code) ? 1 : 0.45)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(on ? Color.accentColor.opacity(0.45) : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    private var bottom: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                TextField("Eller et ord på et blankt kort", text: $word)
                    .focused($typing)
                    .submitLabel(.done)
                    .onSubmit { useWord() }
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                if typing { Button("Brug") { useWord() } }
            }
            if app.realMode {
                Button { Task { await app.exportReal() } } label: {
                    Text("Læg i iPhonens Fotos \(Dates.header(app.s.day, fine: true))")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(Color.accentColor.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                if !app.realStatus.isEmpty { Text(app.realStatus).font(.system(size: 13)).foregroundStyle(.secondary) }
            }
        }
        .padding(.horizontal, 10)
    }

    private func useWord() {
        typing = false
        let w = word.trimmingCharacters(in: .whitespacesAndNewlines)
        app.choose(w.isEmpty ? nil : .word(String(w.prefix(40))))
    }

    private func pick(_ f: Face) {
        word = ""
        app.choose(f)
        // i "ægte" skal der også trykkes på knappen, så listen bliver stående
        if !app.realMode { DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { dismiss() } }
    }
}

enum StudioText {
    @MainActor static func line(_ app: AppState) -> String {
        let st = app.studio
        switch st.state {
        case .empty: return "Du skal lave én optagelse"
        case .working(let s, let p): return "\(s) \(Int(p * 100)) %"
        case .failed(let s): return s
        case .ready:
            if let e = st.bakeError { return "Fejl: \(e)" }
            var t = app.trick.movie == nil ? "Laver kortet, vent lidt" : "Klar"
            if app.s.place == "date" { t += ", ligger \(Dates.header(app.s.day, fine: true))" }
            if st.baking { t += ". \(st.bakedCards) af 52 kort er lavet" }
            return t
        }
    }
}

/// Før den første optagelse: hvad skal der til, og vælg den
struct ClipIntro: View {
    @Environment(AppState.self) private var app

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Én optagelse bliver til alle 52 kort").font(.system(size: 22, weight: .bold))
                step(1, "Tag et ganske almindeligt sort kort med få tegn, fx klør 2.")
                step(2, "Slå Live til i Kamera, og hold kortet op med bagsiden mod kameraet. Eller film det som en kort video på højst 5 sekunder.")
                step(3, "Tag billedet, og vend kortet med det samme bagefter. Hold forsiden stille i et halvt sekund.")
                step(4, "Vælg optagelsen her. Appen følger kortet og skifter forsiden ud. Første gang tager det nogle minutter.")
                ClipPicker(title: "Vælg optagelsen")
                switch app.studio.state {
                case .working(let s, let p):
                    ProgressView(value: p) { Text(s).font(.footnote) }
                case .failed(let s):
                    Text(s).font(.footnote).foregroundStyle(.orange)
                    if app.studio.loose != nil { FrameEditorButton() }
                default: EmptyView()
                }
            }
            .padding(20)
        }
    }

    private func step(_ n: Int, _ t: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.system(size: 15, weight: .bold)).frame(width: 26, height: 26).background(Color.accentColor, in: Circle())
            Text(t).font(.system(size: 16)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct ClipPicker: View {
    @Environment(AppState.self) private var app
    var title: String
    @State private var pick: PhotosPickerItem?
    @State private var error = ""

    var body: some View {
        PhotosPicker(selection: $pick, matching: .any(of: [.livePhotos, .videos]), photoLibrary: .shared()) {
            Label(title, systemImage: "livephoto")
        }
        .disabled({ if case .working = app.studio.state { return true } else { return false } }())
        .onChange(of: pick) { _, item in
            guard let item else { return }
            pick = nil
            if let id = item.itemIdentifier, let a = RealPhotos.asset(id: id) {
                error = ""
                Task { await app.use(a) }
            } else { error = "Appen skal have adgang til alle dine fotos (Indstillinger, Apps, Fotos)." }
        }
        if !error.isEmpty { Text(error).font(.footnote).foregroundStyle(.orange) }
    }
}

/// Filmen i ring, uden lyd (kun i de skjulte skærme)
struct ClipLoop: UIViewRepresentable {
    var url: URL?

    final class LoopView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        private var looper: AVPlayerLooper?
        private var url: URL?
        func set(_ u: URL?) {
            guard u != url else { return }
            url = u
            let l = layer as! AVPlayerLayer
            l.videoGravity = .resizeAspectFill
            guard let u else { l.player = nil; looper = nil; return }
            let q = AVQueuePlayer()
            q.isMuted = true
            looper = AVPlayerLooper(player: q, templateItem: AVPlayerItem(url: u))
            l.player = q
            q.play()
        }
    }

    func makeUIView(context: Context) -> LoopView { let v = LoopView(); v.backgroundColor = UIColor(white: 0.12, alpha: 1); return v }
    func updateUIView(_ v: LoopView, context: Context) { v.set(url) }
}
