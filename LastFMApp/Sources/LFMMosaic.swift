import SwiftUI

// Tiles of many covers (Richard, 12-22: "tiles where like there's multiple like flipping images, like a bunch of album covers
// like flipping, but you gotta look at like what Windows Phone and Windows 8 did with that kind of thing, especially Windows
// Phone").
//
// Folded and upright, Windows Phone's: small square pictures over the tile, one of them turning at a time about its
// horizontal axis to another picture (the People and Music + Videos tiles). Microsoft published no figure for those two tiles
// (animation-sources.md A23, A24: "no source found"), so the turn and the cadence here are the Silverlight Toolkit HubTile's
// own (A19, A20), borrowed, and must not be called the People tile's:
// - a turn: RotationX 0 -> 180 degrees in 0.85 s on CubicEase out, the picture changing at 0.185 s (Themes/Generic.xaml);
// - the cadence: the first tick after 2.5 s, then 0.1 to 3.0 s apart in tenths, one picture a tick, picked at random from those
//   not resting; one that has just turned rests three ticks (HubTileService.cs).
//
// Open flat, Windows 8.1's: the collection tile (TileSquarePeekImageCollection, TileWidePeekImageCollection, MSDN hh761491)
// stands still, then the whole face gives way to the next by the tile's own height, WinJS's peek (B7: 2.0 s on
// cubic-bezier(0.1, 0.9, 0.2, 1)). How long a face rests between two is not published (B8, B9): 4 to 8 s here is the app's own.
//
// Nothing moves with Reduce Motion, in the build's stills, during a scroll or a pan, in the edit state, while a page turns,
// or out of sight (TileClock.still, FrameBox.turnable).

#if canImport(UIKit)
extension FrameBox {
    // On screen for the most part (a hub over home takes home's view out of the window), and not a small tile, which has a
    // logo and never turns.
    @MainActor var turnable: Bool {
        guard let v = view, let w = v.window else { return false }
        let f = v.convert(v.bounds, to: w)
        guard f.width > 1, f.height > 1, !(f.width < 100 && abs(f.width - f.height) < 2) else { return false }
        let seen = f.intersection(w.bounds)
        return !seen.isNull && seen.width * seen.height >= 0.6 * f.width * f.height
    }
}
#else
extension FrameBox { @MainActor var turnable: Bool { true } }
#endif

// A line in the build's films' log (-hitchLog): a tile turned, moved, resized or pinned, with its time.
@MainActor func tileNote(_ s: String) {
    #if canImport(UIKit)
    HitchLog.shared.note(s)
    #endif
}

// One clock for every mosaic, so two on one screen never turn together: each tick one picture of one of them.
@MainActor final class MosaicClock {
    static let shared = MosaicClock()
    private struct Member { weak var box: FrameBox?; let tile: String; let cells: Int; let act: () async -> Void }
    private var members: [UUID: Member] = [:]
    private var task: Task<Void, Never>?
    func join(_ id: UUID, tile: String, cells: Int, _ box: FrameBox, _ act: @escaping () async -> Void) {
        members[id] = Member(box: box, tile: tile, cells: cells, act: act)
        if task == nil { task = Task { [weak self] in await self?.run() } }
    }
    func leave(_ id: UUID) { members[id] = nil; if members.isEmpty { task?.cancel(); task = nil } }
    private func run() async {
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        while !Task.isCancelled {
            let w8 = W8.on
            if !TileClock.still {
                // A tile showing its words is left alone. A tile with more pictures comes up the more often: the pick is of a
                // picture, not of a tile.
                let free = members.values.filter { !TileClock.shared.isBusy($0.tile) && $0.box?.turnable == true }
                var pick = Int.random(in: 0..<max(1, free.reduce(0) { $0 + $1.cells }))
                if let m = free.first(where: { pick -= $0.cells; return pick < 0 }) {
                    TileClock.shared.hold(m.tile, w8 ? W8.peek : 0.9)
                    Task { await m.act() }
                }
            }
            let rest = w8 ? W8.peek + Double.random(in: 4...8) : Double(Int.random(in: 1...30)) * 0.1
            try? await Task.sleep(nanoseconds: UInt64(rest * 1_000_000_000))
        }
    }
}

struct FlipMosaic: View {
    // even: squares, three rows on a medium or wide tile, two on a small one; four: two rows; strip: one row of three across a
    // wide tile (two by two on a square one); lead: the first picture two rows by two and always there (a chart's number
    // one), the rest small round it, as W8.1's collection template and WP's People tile gave one picture the most room.
    enum Shape { case even, four, strip, lead }
    let tile: String
    let refs: [ArtRef]
    var shape: Shape = .even
    var px = 140
    struct Cell: Equatable { var front: Int; var back: Int; var angle: Double = 0 }
    @State private var cells: [Cell] = []
    // The cells that turned last (HubTileService's three waiting ticks).
    @State private var resting: [Int] = []
    // Open flat: the next face, and how far up the tile it has come.
    @State private var next: [Int] = []
    @State private var up: CGFloat = 0
    @State private var box = FrameBox()
    @State private var me = UUID()
    @Environment(\.offscreen) private var offscreen
    @Environment(\.w8Mode) private var w8
    // Under the tile's name: only covers the name reads on as they are, picked from the pool; with too few of those, a band.
    @Environment(\.tileFoot) private var foot
    // Which places stand under the name, and which of the pictures it reads on there (nil until their light is known).
    @State private var under: Set<Int> = []
    @State private var dark: Set<Int>?
    private var banded: Bool { foot != nil && (dark?.count ?? 0) < max(1, under.count) }

    var body: some View {
        GeometryReader { g in
            let slots = Self.slots(g.size, refs.count, shape)
            ZStack(alignment: .topLeading) {
                face(slots) { cell($0) }.offset(y: w8 ? -g.size.height * up : 0)
                if w8, next.count == slots.count {
                    face(slots) { picture(next.indices.contains($0) ? next[$0] : $0) }.offset(y: g.size.height * (1 - up))
                }
            }
            .environment(\.tileFoot, nil)
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            .clipped()
            .overlay(alignment: .bottom) {
                // (With the name: gone at once when it goes for the tile's words, back with it. TileStandRule.band.)
                if let foot, let r = refs.first {
                    NowFace.ground(r, playing: true).frame(height: foot.height).opacity(banded && foot.named ? 1 : 0)
                        .animation(foot.named ? .linear(duration: W8.fadeIn) : nil, value: foot.named).allowsHitTesting(false)
                }
            }
            .task(id: Lit(refs: refs, size: g.size)) { await light(slots, g.size) }
            .onAppear { setUp(slots.count) }
            .onChange(of: slots.count) { _, n in setUp(n); join(n) }
            .onChange(of: refs) { old, new in carry(old, new, slots.count); join(slots.count) }
            .task(id: w8) { join(slots.count); await weed(slots.count) }
        }
        .background(FrameProbe(box: box).allowsHitTesting(false))
        .onDisappear { MosaicClock.shared.leave(me) }
        .accessibilityHidden(true)
    }
    private struct Lit: Equatable { let refs: [ArtRef]; let size: CGSize }
    // Reads how light each picture is where the name would lie on it, and puts one it reads on there. Known from the last time for
    // nearly all of them; new ones are asked for once Start has settled.
    private func light(_ slots: [CGRect], _ z: CGSize) async {
        guard let foot, !slots.isEmpty else { return }
        let line = CGRect(x: 0, y: z.height - foot.height, width: foot.width, height: foot.height)
        let at = Set(slots.indices.filter { slots[$0].insetBy(dx: 1, dy: 1).intersects(line) })
        guard let one = at.first.map({ slots[$0] }) else { return }
        let here = TileFoot(width: one.width, height: min(one.height, foot.height))
        if refs.contains(where: { ArtStore.shared.tone($0) == nil }) {
            if !offscreen { try? await Task.sleep(nanoseconds: 1_500_000_000) }
            for r in refs { if Task.isCancelled { return }; _ = await ArtStore.shared.tone(loading: r) }
        }
        if Task.isCancelled { return }
        let ok = Set(refs.indices.filter { here.reads(on: refs[$0], one.size) })
        under = at; dark = ok
        guard ok.count >= at.count, cells.count == slots.count, !cells.contains(where: { $0.angle != 0 }), up == 0 else { return }
        let now = cells.map { $0.front % refs.count }, to = placed(now)
        if to != now { cells = to.map { Cell(front: $0, back: $0) } }
    }
    private func placed(_ want: [Int]) -> [Int] {
        guard foot != nil, let dark, !banded, !refs.isEmpty else { return want }
        return TileToneRule.placed(want, foot: under, reads: dark, count: refs.count, fixed: shape == .lead ? [0] : [])
    }
    private func face<C: View>(_ slots: [CGRect], @ViewBuilder _ c: @escaping (Int) -> C) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(slots.enumerated()), id: \.offset) { i, r in
                c(i).frame(width: r.width, height: r.height).clipped().offset(x: r.minX, y: r.minY)
            }
        }
    }
    private func picture(_ i: Int) -> some View { TileCover(ref: refs[i % max(1, refs.count)], px: px) }
    @ViewBuilder private func cell(_ i: Int) -> some View {
        if !refs.isEmpty {
            let c = i < cells.count ? cells[i] : Cell(front: i, back: i)
            ZStack {
                picture(c.front).modifier(FlipSide(angle: c.angle, back: false))
                // (The stack is always there: a side put in as the turn begins would have no angle to turn from.)
                ZStack {
                    if c.angle != 0 {
                        // Drawn turned over already, so it reads the right way up at 180.
                        picture(c.back).rotation3DEffect(.degrees(180), axis: (x: 1, y: 0, z: 0)).transition(.identity)
                    }
                }
                .modifier(FlipSide(angle: c.angle, back: true))
            }
            .rotation3DEffect(.degrees(c.angle), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
        }
    }

    // Where each picture sits. Fewer than there are pictures, whenever there are enough, so a turn always brings a new one.
    static func slots(_ size: CGSize, _ count: Int, _ shape: Shape) -> [CGRect] {
        guard size.width > 1, size.height > 1, count > 0 else { return [] }
        let small = size.height < 100
        let wide = size.width > size.height * 1.5
        func grid(_ rows: Int, _ cols: Int) -> [CGRect] {
            let w = size.width / CGFloat(cols), h = size.height / CGFloat(rows)
            return (0..<(rows * cols)).map { CGRect(x: CGFloat($0 % cols) * w, y: CGFloat($0 / cols) * h, width: w, height: h) }
        }
        func even(_ most: Int) -> [CGRect] {
            var r = most
            while r > 1 {
                let c = max(1, Int((size.width / (size.height / CGFloat(r))).rounded()))
                if r * c < count { return grid(r, c) }
                r -= 1
            }
            return grid(1, min(count, max(1, Int((size.width / size.height).rounded()))))
        }
        switch shape {
        case .even: return even(small ? 2 : 3)
        case .four: return count >= 4 ? (wide ? even(2) : grid(2, 2)) : even(1)
        case .strip: return wide ? grid(1, min(3, count)) : count >= 4 ? grid(2, 2) : grid(1, 1)
        case .lead:
            let rows = wide ? 2 : 3, cols = wide ? 4 : 3
            guard !small, count > rows * cols - 3 else { return even(2) }
            let w = size.width / CGFloat(cols), h = size.height / CGFloat(rows)
            var out = [CGRect(x: 0, y: 0, width: w * 2, height: h * 2)]
            for r in 0..<rows { for c in 0..<cols where r > 1 || c > 1 { out.append(CGRect(x: CGFloat(c) * w, y: CGFloat(r) * h, width: w, height: h)) } }
            return out
        }
    }
    private func setUp(_ n: Int) {
        guard cells.count != n else { return }
        cells = placed(Array(0..<n)).map { Cell(front: $0, back: $0) }
        resting = []; next = []; up = 0
    }
    // A new song in the list: every picture on the tile stays where it is, only one no longer in the list gives way.
    private func carry(_ old: [ArtRef], _ new: [ArtRef], _ n: Int) {
        guard cells.count == n, !new.isEmpty, !old.isEmpty else { setUp(n); return }
        let at = Dictionary(new.enumerated().map { ($0.element.key, $0.offset) }, uniquingKeysWith: { a, _ in a })
        var used = Set<Int>()
        var out: [Int?] = cells.enumerated().map { i, c in
            if shape == .lead, i == 0 { used.insert(0); return 0 }
            guard let k = at[old[c.front % old.count].key], used.insert(k).inserted else { return nil }
            return k
        }
        for i in out.indices where out[i] == nil {
            let k = new.indices.first { !used.contains($0) } ?? i % new.count
            used.insert(k); out[i] = k
        }
        next = []; up = 0
        // (What is known of the pictures that stay; the rest is read again at once, `light`.)
        let was = Set((dark ?? []).filter { $0 < old.count }.map { old[$0].key })
        if dark != nil { dark = Set(new.indices.filter { was.contains(new[$0].key) }) }
        cells = out.map { Cell(front: $0 ?? 0, back: $0 ?? 0) }
    }
    private func join(_ n: Int) {
        guard !offscreen, n > 0, refs.count > n else { MosaicClock.shared.leave(me); return }
        MosaicClock.shared.join(me, tile: tile, cells: w8 ? 1 : n, box) { if w8 { await cycle(n) } else { await flip(n) } }
    }
    // A cover that can't be had (no address, none found) gives its place to one that can: no stand-in disc is left on a tile
    // while there is a real picture to show.
    private func weed(_ n: Int) async {
        guard !offscreen, n > 0, refs.count > n else { return }
        var spare = Array(refs.indices.dropFirst(n))
        for i in 0..<n {
            guard i < cells.count, cells.count == n else { return }
            let at = cells[i].front % refs.count
            guard await ArtStore.shared.image(refs[at], px: px) == nil else { continue }
            while let k = spare.first {
                spare.removeFirst()
                guard k < refs.count, await ArtStore.shared.image(refs[k], px: px) != nil else { continue }
                if i < cells.count, cells[i].angle == 0, !cells.contains(where: { $0.front == k }) { cells[i] = Cell(front: k, back: k) }
                break
            }
        }
    }
    // One picture turns to one that isn't on the tile, decoded first: it never turns to a stand-in.
    private func flip(_ n: Int) async {
        guard cells.count == n else { return }
        let from = shape == .lead ? 1 : 0
        let free = (from..<max(from, n)).filter { !resting.contains($0) }
        guard let i = free.randomElement() ?? (from..<max(from, n)).randomElement() else { return }
        let shown = Set(cells.map { $0.front % refs.count })
        guard let to = refs.indices.filter({ !shown.contains($0) && (banded || dark == nil || !under.contains(i) || dark!.contains($0)) }).randomElement(), await ArtStore.shared.image(refs[to], px: px) != nil else { return }
        guard i < cells.count, cells.count == n, cells[i].angle == 0, !TileClock.still else { return }
        resting.append(i); if resting.count > min(3, max(0, n - from - 1)) { resting.removeFirst() }
        tileNote("tile flip \(tile) cell \(i)")
        TileClock.shared.hold(tile, 0.9)
        cells[i].back = to
        withAnimation(TileFlip.move) { cells[i].angle = 180 }
        try? await Task.sleep(nanoseconds: 820_000_000)
        guard i < cells.count, cells[i].back == to else { return }
        // At rest the turned cell is the new picture at 0 degrees: the same pixels, swapped without motion.
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { cells[i] = Cell(front: to, back: to) }
    }
    // Open flat: the next pictures come up from below as the ones there leave by the top.
    private func cycle(_ n: Int) async {
        guard cells.count == n, up == 0 else { return }
        let from = shape == .lead ? 1 : 0
        let last = cells[from..<n].map(\.front).max() ?? 0
        let pool = refs.count - from
        guard pool > 0 else { return }
        let to = placed((0..<n).map { $0 < from ? $0 : from + (last - from + 1 + ($0 - from)) % pool })
        for i in Set(to) { _ = await ArtStore.shared.image(refs[i % refs.count], px: px) }
        guard cells.count == n, !TileClock.still else { return }
        tileNote("tile flip \(tile) cycle")
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { next = to }
        try? await Task.sleep(nanoseconds: 34_000_000)
        withAnimation(W8.decelerate(W8.peek)) { up = 1 }
        try? await Task.sleep(nanoseconds: UInt64(W8.peek * 1_000_000_000) + 50_000_000)
        guard cells.count == n else { return }
        withTransaction(t) { cells = to.map { Cell(front: $0, back: $0) }; next = []; up = 0 }
    }
}

// MARK: - A tile that goes round its own things: one picture a side, what it is said on it

// A friend and what they are playing; an album he used to love. Folded and upright the tile flips to its words and back to the next
// one's picture; open flat it peeks to its words and comes back with the next one's
// picture (W8.1's cycle).
struct TileCard: Equatable {
    let ref: ArtRef
    let title: String
    let line: String
    // What follows the line where there is room for it (a wide tile, the peek).
    var more = ""
    // Small, at the top: when.
    var note = ""
    // The friend's own picture, when they have one.
    var face: ArtRef? = nil
}
struct CycleTile: View {
    let id: String
    let name: String
    let icon: String
    let cards: [TileCard]
    // The tile's colour with no card to show (nil: the accent, as an icon tile's is).
    var bare: Color? = nil
    // The card whose picture is on the front, and the one whose words are on the back.
    @State private var a = 0
    @State private var said = 0
    var body: some View {
        if cards.isEmpty {
            LiveTile(id: id, name: name, fill: bare ?? Z.magenta, w8Face: W8Face(icon: icon)) { TileIcon(name: icon, tile: id) } back: { TileIcon(name: icon) }
        } else {
            // The picture and the tile's name; turned over, who and what, on the same picture darkened (LiveTile).
            let front = cards[a % cards.count], words = cards[said % cards.count]
            LiveTile(id: id, name: name, fill: tileColor(front.ref),
                     w8Face: W8Face(icon: icon, header: words.title, body: words.line + (words.more.isEmpty ? "" : "\n" + words.more) + (words.note.isEmpty ? "" : "\n" + words.note), picture: true, backdrop: words.ref),
                     flat: true, turned: { side in turned(side) }) {
                TileCover(ref: front.ref, px: 400)
            } back: {
                CardWords(card: words)
            }
            .task(id: cards.first) { if let c = cards.dropFirst().first { _ = await ArtStore.shared.image(c.ref, px: 400) } }
            .accessibilityLabel("\(name): \(words.title), \(words.line) \(words.more)")
        }
    }
    private func turned(_ side: Int) {
        let n = max(1, cards.count)
        var t = Transaction(); t.disablesAnimations = true
        // The picture changes while the words are up (it is out of sight); the words once they have gone.
        withTransaction(t) { if side == 1 { a = (a + 1) % n } else { said = a } }
        let to = cards[(a + 1) % n].ref
        Task { _ = await ArtStore.shared.image(to, px: 400); _ = await ArtStore.shared.palette(loading: to) }
    }
}
// The back of such a tile on the phone: words from its top, its name at its foot, the first line larger, all full white; a friend's own picture at the foot.
struct CardWords: View {
    let card: TileCard
    var body: some View {
        GeometryReader { g in
            let h = min(g.size.height, g.size.width), a = max(18, min(26, h * 0.133)), b = max(15, min(20, h * 0.095))
            // (A title that is whole on one line leaves two for what is under it; one that takes two, one.)
            let one = TileNames.width(card.title, a) + 20 <= g.size.width
            ViewThatFits(in: .vertical) {
                // Three lines at most, from the tile's top (Windows Phone's flip tile: BackContent, 3 lines, jj662925).
                said(a, b, one ? 1 : 2, under: one ? 2 : 1)
                said(a, b, 1, under: 1)
            }
            .padding(.horizontal, 10).padding(.top, h * 0.045)
            .frame(width: g.size.width, height: max(1, g.size.height - 27), alignment: .topLeading)
            .clipped()
            if let f = card.face {
                ArtView(f, px: 120, corner: 0).frame(width: 28, height: 28).padding(7)
                    .frame(width: g.size.width, height: g.size.height, alignment: .bottomTrailing)
            }
        }
    }
    private func said(_ a: CGFloat, _ b: CGFloat, _ title: Int, under n: Int) -> some View {
        let under = [card.line, card.more, card.note].filter { !$0.isEmpty }.prefix(n)
        return VStack(alignment: .leading, spacing: 1) {
            Text(card.title).font(.zune(size: a)).lineHeight(.exact(points: a * 1.18)).lineLimit(title).fixedSize(horizontal: false, vertical: true)
            // Whole on its line, a shade smaller where it must be ("47 days in a r…" on the folded profile tile, run 237).
            ForEach(Array(under), id: \.self) { Text($0).lineLimit(1).minimumScaleFactor(0.8) }
        }
        .font(.zune(size: b)).lineHeight(.exact(points: b * 1.2))
        .foregroundStyle(.white).multilineTextAlignment(.leading)
    }
}

// A cover as the ground of a tile's words: closer in, so its own lettering (at a cover's edges) never reads through them.
struct BackCover: View {
    let ref: ArtRef
    var body: some View { GeometryReader { g in TileCover(ref: ref, px: 300).environment(\.tileFoot, nil).scaleEffect(1.6).frame(width: g.size.width, height: g.size.height).clipped() } }
}

// Which picture each tile's words stand on: of the ones that go with those words, the first that no other tile has under its own and
// that is not the cover on the now playing tile (five tiles stood on one record's picture at once). A tile keeps the one it has while
// it may; with none free, its first.
@MainActor enum BackPick {
    private static var has: [String: String] = [:]
    static func other(_ id: String, _ refs: [ArtRef]) -> ArtRef? {
        func key(_ r: ArtRef) -> String { r.url ?? r.key }
        let on = Store.shared.shown.map { key($0.art) }
        if let h = has[id], h != on, let r = refs.first(where: { key($0) == h }) { return r }
        let taken = Set(has.filter { $0.key != id }.values)
        let r = refs.first { key($0) != on && !taken.contains(key($0)) } ?? refs.first
        has[id] = r.map(key)
        return r
    }
    // An artist's pictures: their photo, a record of theirs, others he has played lately.
    static func of(_ artist: String, _ record: ArtRef) -> [ArtRef] {
        [ArtistPhotos.shared.tile(artist), record].compactMap { $0 }
            + Store.shared.recent.prefix(150).filter { Names.now($0.artist) == artist && !$0.album.isEmpty }.map(\.art).firstOfEach(6, by: \.key)
    }
}

// That cover with even black over it, as much as it needs for its words and no more (TileShadeRule), never a ramp.
struct BackGround: View {
    let ref: ArtRef
    @State private var known = 0
    var body: some View {
        GeometryReader { g in
            ZStack {
                BackCover(ref: ref)
                Color.black.opacity(known >= 0 ? TileShadeRule.dark(ArtStore.shared.tone(ref), wide: g.size.height > 1 ? Double(g.size.width / g.size.height) : 1) : 0)
            }
        }
        .task(id: ref.key) {
            guard ArtStore.shared.tone(ref) == nil else { return }
            _ = await ArtStore.shared.tone(loading: ref)
            withAnimation(.linear(duration: W8.fadeIn)) { known += 1 }
        }
    }
}

// The words a dropped picture uncovers (HubTile's Semiexpanded state shows the lower 94 of the tile's 173): low in the tile,
// so they are whole part way down as well as all the way; the tile's name at the foot under them, where every tile has it.
struct DropWords: View {
    let title: String
    let line: String
    // What the line says where only one fits (folded, 55 pt of words): the first of these that is whole. The second line
    // stood there cut through the middle of its letters under the picture (run 237, home-tiles).
    var short: [String] = []
    var body: some View {
        GeometryReader { g in
            let room = max(0, g.size.height * 94 / 173 - 27)
            ViewThatFits {
                // Whole on one line, else the first shorter one that is.
                words { Text(line).lineLimit(1).fixedSize() }
                words {
                    ViewThatFits(in: .horizontal) {
                        ForEach(short, id: \.self) { Text($0).lineLimit(1) }
                        Text(short.last ?? line).lineLimit(1).truncationMode(.tail)
                    }
                }
            }
            .padding(.horizontal, 10)
            .frame(width: g.size.width, height: room, alignment: .topLeading)
            .clipped()
            .padding(.bottom, 27)
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }
    private func words(@ViewBuilder _ under: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.zune(size: WP.pt(21))).foregroundStyle(.white).lineLimit(1)
            under().font(.zune(size: 15)).foregroundStyle(.white)
        }
    }
}
