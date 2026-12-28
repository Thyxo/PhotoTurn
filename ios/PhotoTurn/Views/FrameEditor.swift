// Sæt kortets fire hjørner i hånden i ét billede fra optagelsen (hvis kortet ikke blev fundet, eller sidder skævt).
// Derfra følger appen selv kortet frem og tilbage. En lup viser hjørnet forstørret, mens der trækkes.
import SwiftUI

struct FrameEditorButton: View {
    @State private var open = false
    var body: some View {
        Button("Sæt kortets hjørner selv") { open = true }
            .sheet(isPresented: $open) { FrameEditor() }
    }
}

struct FrameEditor: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var frame = 0.0
    @State private var image: CGImage?
    @State private var pts: [P2] = []          // 0…1 i billedet
    @State private var active: Int?

    private var info: ClipInfo? { app.studio.track?.info ?? app.studio.loose }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                GeometryReader { geo in canvas(geo.size) }
                if let info, info.count > 1 {
                    Slider(value: $frame, in: 0...Double(info.count - 1), step: 1).padding(.horizontal, 20)
                }
                Text("Find et billede, hvor forsiden ses tydeligt, og træk hjørnerne på plads.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 20)
            }
            .padding(.bottom, 8)
            .navigationTitle("Kortets hjørner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuller") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Følg kortet") { save() }.disabled(image == nil) }
            }
        }
        .interactiveDismissDisabled()
        .onAppear {
            guard let info else { return }
            if let t = app.studio.track {
                frame = Double(t.anchor)
                pts = t.anchorQuad.map { P2($0.x / Double(info.w), $0.y / Double(info.h)) }
            } else {
                frame = Double(info.count * 4 / 5)
                pts = Quad.centered(imageW: Double(info.w), imageH: Double(info.h)).points
            }
        }
        .task(id: Int(frame)) {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let n = Int(frame)
            let i = await Task.detached(priority: .userInitiated) { await ClipMaker.frame(Studio.clip, n) }.value
            guard !Task.isCancelled, Int(frame) == n else { return }
            image = i
            if let t = app.studio.track, let info, let f = t.faces.first(where: { $0.frame == n }) {
                pts = f.quad.map { P2($0.x / Double(info.w), $0.y / Double(info.h)) }
            }
        }
    }

    private func save() {
        guard let info, let q = Quad.sorted(pts) else { return }
        let w = Double(info.w), h = Double(info.h), n = Int(frame)
        let p = q.portrait(w: w, h: h).points.map { P2($0.x * w, $0.y * h) }
        dismiss()
        Task { await app.redo(frame: n, quad: p) }
    }

    private func canvas(_ size: CGSize) -> some View {
        let a = info.map { CGFloat($0.w) / CGFloat(max(1, $0.h)) } ?? 0.75
        let w = min(size.width, size.height * a), h = w / a
        let ox = (size.width - w) / 2, oy = (size.height - h) / 2
        return ZStack(alignment: .topLeading) {
            Color.black
            if let image {
                Image(decorative: image, scale: 1).resizable().frame(width: w, height: h).offset(x: ox, y: oy)
                if pts.count == 4 {
                    Path { p in
                        p.move(to: CGPoint(x: ox + pts[0].x * w, y: oy + pts[0].y * h))
                        for i in 1..<4 { p.addLine(to: CGPoint(x: ox + pts[i].x * w, y: oy + pts[i].y * h)) }
                        p.closeSubpath()
                    }
                    .stroke(Color.green, lineWidth: 1.5)
                    ForEach(0..<4, id: \.self) { i in
                        Circle()
                            .fill(Color.green.opacity(active == i ? 0.25 : 0.12))
                            .overlay(Circle().stroke(Color.green, lineWidth: 2))
                            .frame(width: 44, height: 44)
                            .position(x: ox + pts[i].x * w, y: oy + pts[i].y * h)
                            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("lærred"))
                                .onChanged { v in
                                    active = i
                                    pts[i] = P2(min(1, max(0, Double((v.location.x - ox) / w))), min(1, max(0, Double((v.location.y - oy) / h))))
                                }
                                .onEnded { _ in active = nil })
                    }
                    if let i = active {
                        loupe(image, p: pts[i], w: w, h: h)
                            .position(x: min(size.width - 60, max(60, ox + pts[i].x * w)), y: max(60, oy + pts[i].y * h - 95))
                            .allowsHitTesting(false)
                    }
                }
            } else { ProgressView().frame(width: size.width, height: size.height) }
        }
        .coordinateSpace(name: "lærred")
    }

    /// Forstørret udsnit omkring punktet
    private func loupe(_ img: CGImage, p: P2, w: CGFloat, h: CGFloat) -> some View {
        let z: CGFloat = 4, d: CGFloat = 110
        return Image(decorative: img, scale: 1).resizable()
            .frame(width: w * z, height: h * z)
            .offset(x: d / 2 - CGFloat(p.x) * w * z, y: d / 2 - CGFloat(p.y) * h * z)
            .frame(width: d, height: d, alignment: .topLeading)
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.white, lineWidth: 2))
            .overlay(Image(systemName: "plus").foregroundStyle(.green))
    }
}
