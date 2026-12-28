// Indstillinger (tandhjulet i den skjulte liste): optagelsen, hvor billedet vises, hjemmeskærm, relæ og bibliotek.
import SwiftUI

struct SecretPanel: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var before = Settings()
    @State private var relayText = ""
    @State private var askRemove = false

    var body: some View {
        @Bindable var app = app
        let st = app.studio
        NavigationStack {
            Form {
                Section {
                    if st.hasClip {
                        HStack(alignment: .top, spacing: 12) {
                            ClipLoop(url: app.trick.movie).frame(width: 105, height: 140).clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 6) {
                                Text(app.trick.face?.label ?? "Kortet fra optagelsen").font(.headline)
                                Text(StudioText.line(app)).font(.subheadline).foregroundStyle(.secondary)
                                if let t = st.track {
                                    Text("Fulgt i \(t.faces.count) billeder\(t.card.flatMap { Card(code: $0) }.map { ", genkendt som \($0.label)" } ?? "")")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                                if !st.note.isEmpty { Text(st.note).font(.footnote).foregroundStyle(.orange) }
                            }
                        }
                        FrameEditorButton()
                    } else { Text(StudioText.line(app)).foregroundStyle(.secondary) }
                    ClipPicker(title: st.hasClip ? "Vælg en ny optagelse" : "Vælg optagelsen")
                    if st.hasClip { Button("Slet optagelsen i appen", role: .destructive) { askRemove = true } }
                } header: { Text("Optagelsen") } footer: {
                    Text("Et Live Photo eller en kort video, hvor du vender ét kort. Sorte kort med få tegn, fx klør 2, giver det pæneste resultat.")
                }
                .confirmationDialog("Slet optagelsen og de færdige kort i appen?", isPresented: $askRemove, titleVisibility: .visible) {
                    Button("Slet", role: .destructive) { Task { await app.removeClip() } }
                }

                Section {
                    Picker("Vis i", selection: $app.s.output) {
                        Text("Denne app").tag("fake")
                        Text("Ægte Fotos").tag("real")
                    }
                    .pickerStyle(.segmented)
                    if app.realMode {
                        if !RealPhotos.added.isEmpty {
                            Button("Fjern dem igen fra Fotos") { Task { await app.removeReal() } }
                        }
                        if !app.realStatus.isEmpty { Text(app.realStatus).font(.footnote).foregroundStyle(.secondary) }
                    }
                } header: { Text("Hvor vises billedet?") } footer: {
                    Text(app.realMode
                         ? "Et ægte Live Photo lægges i iPhonens egen Fotos på den dato, der er valgt. iOS spørger, når du fjerner det igen."
                         : "Appen viser dine egne fotos. Følger: billedet ligger dér, hvor tilskueren bladrer hen. Dato: det ligger på den valgte dag.")
                }

                Section("Når fingeren holdes på billedet") {
                    Toggle("Kortet bliver stående", isOn: $app.s.hold)
                    Toggle("Lyd fra optagelsen", isOn: $app.s.sound)
                    Toggle("Vibration, når et kort er klar", isOn: $app.s.haptics)
                }

                Section {
                    if app.home.ready {
                        Button { dismiss(); app.startPerform() } label: { Label("Vis hjemmeskærmen", systemImage: "house.fill") }
                    }
                    NavigationLink { HomeSetupView() } label: {
                        Label(app.home.ready ? "Hjemmeskærm: sat op" : "Sæt din egen hjemmeskærm op", systemImage: "iphone")
                    }
                    Toggle("Start i hjemmeskærmen", isOn: $app.s.homeOnStart).disabled(!app.home.ready)
                } header: { Text("Falsk hjemmeskærm") } footer: {
                    Text("Første swipe vælger værdien, næste swipe kuløren, og et tryk på Fotos åbner appen. 3 tryk på et tomt sted åbner den skjulte liste.")
                }

                Section {
                    HStack {
                        TextField("Rum", text: $app.s.room).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Circle().fill(relayColor).frame(width: 10, height: 10)
                        Text(relayLabel).font(.footnote).foregroundStyle(.secondary)
                    }
                    Toggle("Google-søgning og SecretKeys", isOn: $app.s.listenGoogle)
                    Toggle("Tal fra låseskærmen (dato)", isOn: $app.s.listenLock)
                    Toggle("Navn fra Noter+ (ord på kortet)", isOn: $app.s.listenForce)
                    Toggle("Kort fra dine andre apps", isOn: $app.s.listenCard)
                    HStack {
                        TextField("hjerter konge 14. juni 2024", text: $relayText).autocorrectionDisabled()
                        Button("Send") { let t = relayText; Task { await app.relayTest(t) } }.buttonStyle(.borderless).disabled(relayText.isEmpty)
                    }
                    if !app.status.isEmpty { Text(app.status).font(.footnote).foregroundStyle(.secondary) }
                } header: { Text("Fra dine andre apps") } footer: {
                    Text("Skriver tilskueren et kort, en dato eller begge dele, flytter billedet sig selv derhen.")
                }

                Section {
                    Picker("Fotos i appen", selection: $app.s.library) {
                        Text("Alle mine egne").tag("own")
                        Text("Lånte og mine nyeste").tag("mixed")
                    }
                    if app.s.library == "mixed" {
                        Stepper("Emner: \(Dates.number(app.s.itemCount))", value: $app.s.itemCount, in: 300...20000, step: 100)
                        Stepper("Mine nyeste: \(app.s.realCount)", value: $app.s.realCount, in: 0...300, step: 6)
                        Button("Bland de lånte billeder igen") { app.reshuffle() }
                    }
                    if !RealPhotos.shared.authorized {
                        Button("Giv adgang til fotos") { Task { await app.requestPhotos() } }
                    } else if RealPhotos.shared.limited {
                        Text("Appen har kun adgang til nogle af dine fotos. Vælg alle i Indstillinger.").font(.footnote).foregroundStyle(.orange)
                    }
                } header: { Text("Bibliotek") }

                Section {
                    slider("Lys", $app.s.brightness, 0.7...1.3)
                    slider("Blødhed", $app.s.softness, 0...2.5)
                    slider("Korn", $app.s.noise, 0...2.5)
                } header: { Text("Det nye kort") } footer: {
                    Text("Lys, farve og skarphed måles på dit eget kort. Ændrer du noget her, laves alle kort igen.")
                }
            }
            .navigationTitle("Indstillinger")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Færdig") { dismiss() } } }
        }
        .onAppear { before = app.s }
        .onDisappear { apply() }
    }

    private func apply() {
        let a = before, b = app.s
        if a.room != b.room { app.connectRelay() }
        if a.library != b.library || a.itemCount != b.itemCount || a.realCount != b.realCount { app.libraryChanged() }
        if a.brightness != b.brightness || a.softness != b.softness || a.noise != b.noise { app.lookChanged() }
        before = b
    }

    private func slider(_ title: String, _ v: Binding<Double>, _ r: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(title): \(Int((v.wrappedValue * 100).rounded())) %").font(.subheadline)
            Slider(value: v, in: r)
        }
    }

    private var relayColor: Color {
        switch app.relayStatus { case "online": return .green; case "connecting": return .orange; case "offline": return .red; default: return .gray }
    }
    private var relayLabel: String {
        switch app.relayStatus { case "online": return "Forbundet"; case "connecting": return "Forbinder"; case "offline": return "Offline"; default: return "Fra" }
    }
}
