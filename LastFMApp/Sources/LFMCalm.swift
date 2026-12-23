import SwiftUI

// The ground of an artist's, album's or song's page (the 12-23 ship bar, thing 4: "flat black; the hubs are not"). The
// artist's photo when there is one, as Windows Phone's artist pages and Windows 8's Music app had it (Backdrop). With no
// photo, the page's own cover as calm colour: its broad fields of colour alone, no edge or lettering of it left, so it never
// reads as the cover blown up behind itself (Richard, 11-27: "this doesn't work either") and white words sit on it clearly.
// Baked once from the cover at forty points a side, a few milliseconds at most, so it is in the page's first frame; no filter runs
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
    // Baked ahead of the page, off the main thread: as the finger comes down on a row (Ahead, LFMTap.swift) the ground its
    // page will open on is made from the cover the row already shows, so neither the tap (PushTurn's ground under the leaving
    // page) nor the page's first build bakes it on the main thread. Measured on the Mac (12-23, pages built off screen with a
    // sampler on the main thread): the bake was the largest single piece of our own work in the 1.5 s after an artist's or an
    // album's page was first made. If the tap comes before it is done, `ready` bakes it there as it always did.
    private static var baking: Set<String> = []
    static func ahead(_ ref: ArtRef?) {
        guard let ref, !ref.isPhoto, kept[ref.key] == nil, !baking.contains(ref.key),
              let i = ArtStore.shared.cached(ref, px: 300) ?? ArtStore.shared.cachedNear(ref, px: 300) ?? ArtStore.shared.cached(ref, px: 1000) else { return }
        let k = ref.key
        baking.insert(k)
        Task { @MainActor in
            let b = await Task.detached(priority: .userInitiated, operation: { bake(i) }).value
            baking.remove(k)
            if let b, kept[k] == nil { keep(k, b) }
        }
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
        // Averaged down in halves (one jump would sample, not average), then softened by three passes of a box a quarter of
        // the picture wide, edges held: broad fields with no cell or edge left to see.
        var cur = img
        for n in [160, 80, 40] {
            guard let c = context(n) else { return nil }
            c.draw(cur, in: CGRect(x: 0, y: 0, width: n, height: n))
            guard let i = c.makeImage() else { return nil }
            cur = i
        }
        let n = 40, reach = 5
        guard let c = context(n) else { return nil }
        c.draw(cur, in: CGRect(x: 0, y: 0, width: n, height: n))
        guard let d = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let line = c.bytesPerRow
        var top = 0.0
        for ch in 0..<3 {
            var v = [Double](repeating: 0, count: n * n)
            for y in 0..<n { for x in 0..<n { v[y * n + x] = Double(d[y * line + x * 4 + ch]) } }
            for _ in 0..<3 {
                for across in [true, false] {
                    var out = v
                    for a in 0..<n {
                        for b in 0..<n {
                            var sum = 0.0
                            for o in -reach...reach { let q = min(n - 1, max(0, b + o)); sum += across ? v[a * n + q] : v[q * n + a] }
                            out[across ? a * n + b : b * n + a] = sum / Double(2 * reach + 1)
                        }
                    }
                    v = out
                }
            }
            for y in 0..<n { for x in 0..<n { d[y * line + x * 4 + ch] = UInt8(max(0, min(255, v[y * n + x].rounded()))) } }
        }
        for y in 0..<n { for x in 0..<n {
            let p = y * line + x * 4
            top = max(top, (0.0722 * Double(d[p]) + 0.7152 * Double(d[p + 1]) + 0.2126 * Double(d[p + 2])) / 255)
        } }
        guard let soft = c.makeImage(), let big = context(320) else { return nil }
        big.draw(soft, in: CGRect(x: 0, y: 0, width: 320, height: 320))
        return big.makeImage().map { Bake(image: $0, brightest: top) }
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
                                let k = max(0.36, 1 - 0.28 / max(b.brightest, 0.01))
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
