import SwiftUI

// The ground of an artist's, album's or song's page (the 12-23 ship bar, thing 4: "flat black; the hubs are not"). The
// artist's photo when there is one, as Windows Phone's artist pages and Windows 8's Music app had it (Backdrop). With no
// photo, the page's own cover as calm colour: its broad fields of colour alone, no edge or lettering of it left, so it never
// reads as the cover blown up behind itself (Richard, 11-27: "this doesn't work either") and white words sit on it clearly.
// Baked once from ten by ten averages of the cover, about a millisecond, so it is in the page's first frame; no filter runs
// while the page moves.
@MainActor enum Calm {
    struct Bake { let image: CGImage; let brightest: Double }
    private static var kept: [String: Bake] = [:]
    private static var order: [String] = []
    static func ready(_ ref: ArtRef) -> Bake? {
        if let b = kept[ref.key] { return b }
        guard let i = ArtStore.shared.cached(ref, px: 300) ?? ArtStore.shared.cachedNear(ref, px: 300) ?? ArtStore.shared.cached(ref, px: 1000), let b = bake(i) else { return nil }
        keep(ref.key, b)
        return b
    }
    static func make(_ ref: ArtRef) async -> Bake? {
        if let b = ready(ref) { return b }
        guard ref.url != nil, let i = await ArtStore.shared.image(ref, px: 300) else { return nil }
        guard let b = await Task.detached(priority: .userInitiated, operation: { bake(i) }).value else { return nil }
        keep(ref.key, b)
        return b
    }
    private static func keep(_ k: String, _ b: Bake) {
        if kept[k] == nil { order.append(k) }
        kept[k] = b
        if order.count > 24 { kept[order.removeFirst()] = nil }
    }
    private nonisolated static func context(_ n: Int) -> CGContext? {
        let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        c?.interpolationQuality = .high
        return c
    }
    private nonisolated static func bake(_ img: CGImage) -> Bake? {
        // Averaged down in halves (one jump to ten cells would sample, not average), then back up in small steps, each step
        // smoothing the last: broad soft fields.
        var cur = img
        for n in [80, 40, 20, 10] {
            guard let c = context(n) else { return nil }
            c.draw(cur, in: CGRect(x: 0, y: 0, width: n, height: n))
            guard let i = c.makeImage() else { return nil }
            cur = i
        }
        var top = 0.0
        if let c = context(10) {
            c.draw(cur, in: CGRect(x: 0, y: 0, width: 10, height: 10))
            if let d = c.data?.assumingMemoryBound(to: UInt8.self) {
                for i in 0..<100 { top = max(top, (0.0722 * Double(d[i * 4]) + 0.7152 * Double(d[i * 4 + 1]) + 0.2126 * Double(d[i * 4 + 2])) / 255) }
            }
        }
        for n in [24, 60, 160, 400] {
            guard let c = context(n) else { return nil }
            // A little past the edges each time, so the edge cells never frame the picture.
            let over = CGFloat(n) * 0.06
            c.draw(cur, in: CGRect(x: -over, y: -over, width: CGFloat(n) + 2 * over, height: CGFloat(n) + 2 * over))
            guard let i = c.makeImage() else { return nil }
            cur = i
        }
        return Bake(image: cur, brightest: top)
    }
}

struct PageGround: View {
    let ref: ArtRef?
    @State private var bake: Calm.Bake?
    init(ref: ArtRef?) {
        self.ref = ref
        _bake = State(initialValue: ref.flatMap { $0.isPhoto ? nil : Calm.ready($0) })
    }
    var body: some View {
        if let ref, ref.isPhoto { Backdrop(ref: ref, moving: false, dim: 0.12) }
        else {
            ScreenBleed { g in
                ZStack(alignment: .topLeading) {
                    // Until the cover is here, the colours its name would have had it stand in with, as dark as the ground is.
                    let p = Palette.from(name: (ref?.artist ?? "") + (ref?.album ?? ""))
                    LinearGradient(colors: [p.deep.color.opacity(0.6), .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                    if let b = bake {
                        let side = max(g.width, g.height) * 1.04
                        Image(decorative: b.image, scale: 1).resizable().interpolation(.high)
                            .frame(width: side, height: side).position(x: g.width / 2, y: g.height / 2)
                            .overlay {
                                // As much black as its brightest field needs for white words and the subtle grey over it.
                                let k = max(0.42, 1 - 0.17 / max(b.brightest, 0.01))
                                LinearGradient(stops: [.init(color: .black.opacity(min(0.9, k + 0.1)), location: 0), .init(color: .black.opacity(k), location: 0.28),
                                                       .init(color: .black.opacity(k), location: 0.6), .init(color: .black.opacity(min(0.94, k + 0.16)), location: 1)],
                                               startPoint: .top, endPoint: .bottom)
                            }
                            .transition(.opacity)
                    }
                }
                .background(Color.black)
            }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
            .task(id: ref?.key) {
                guard let ref, bake == nil, let b = await Calm.make(ref) else { return }
                withAnimation(.linear(duration: W8.fadeIn)) { bake = b }
            }
        }
    }
}
