import SwiftUI

// Start's now playing tile, built again on 12-24 (the old one was called particularly bad): it cut
// the cover to a strip, laid a dark ramp over it and stood the song, a dim artist and the tile's name on that. Windows Phone's
// own: Nokia Music's wide tile (2013) has the cover whole and square at the left and the song and artist on a flat ground at the
// right; Windows 8.1's TileWide310x150SmallImageAndText02 says the same. So here nothing is written on the cover but Windows
// Phone's round mark on the medium and small tiles, the song and artist are full white on a ground dark enough for them
// (NowTileRule, 4.5:1), and the ground, the name and the mark each say whether it is playing.
struct NowFace: Equatable {
    var key: String
    var title: String
    var artist: String
    var art: ArtRef
    var playing: Bool
    // Whether it has a picture, and the ground its words stand on: known at once when the cover has been seen, else as it comes.
    var pictured: Bool
    var ground: Color
    static let grey = Color(red: 40 / 255, green: 40 / 255, blue: 40 / 255)

    @MainActor init(_ s: Scrobble) {
        key = Store.key(s.artist, s.title); title = s.title; artist = s.artist; art = s.art; playing = s.nowPlaying
        pictured = s.art.url != nil || ArtStore.shared.cachedNear(s.art, px: 0) != nil
        ground = Self.ground(s.art, playing: s.nowPlaying, pictured: pictured)
    }
    // Playing: the cover's own colour, darkened for white words. Last played: Windows Phone's grey for a tile with nothing new.
    // No picture, or one that is all but black: the neutral dark (a palette lifts a near-black's faint tint into a lavender).
    static func ground(_ art: ArtRef, playing: Bool, pictured: Bool = true) -> Color {
        guard playing else { return grey }
        let p = pictured ? ArtStore.shared.palette(art) : nil
        let v = p.flatMap { max($0.average.r, $0.average.g, $0.average.b) < 0.08 ? nil : $0.vivid }
        let c = NowTileRule.ground(v.map { ($0.r, $0.g, $0.b) })
        return Color(red: c.0, green: c.1, blue: c.2)
    }
    var name: String { playing ? "now playing" : "last played" }
    var cover: String { "\(art.key)|\(art.url ?? "")" }
    // What the tile is told about by: the song, whether it is on, and its picture's address.
    var id: String { "\(key)|\(playing)|\(art.key)|\(art.url ?? "")" }
}

struct NowLiveTile: View {
    var size: TileSize = .wide
    private enum Side: Equatable {
        case face(NowFace), words(NowFace)
        // A view of its own for each: the side that has come round is drawn with its own cover from its first frame, never the old
        // cover fading into it. (A face by its cover: the next song of the same record keeps the very same picture.)
        var id: String { switch self { case .face(let f): return "f|\(f.playing)|\(f.cover)"; case .words(let f): return "w|" + f.id } }
    }
    @Environment(\.w8Mode) private var w8
    @State private var up: Side?
    @State private var next: Side?
    // A turn under way: how far the tile has turned about its middle (Windows Phone) or risen (Windows 8.1), and which side shows.
    @State private var angle: Double = 0
    @State private var risen = false
    @State private var turning = false
    @State private var box = FrameBox()
    @State private var stamp = UUID()
    private var clock: TileClock { TileClock.shared }
    private var live: NowFace? {
        // The build's picture of a Start where nothing was ever played.
        if UserDefaults.standard.string(forKey: "mockNow") == "none" { return nil }
        return Store.shared.shown.map { NowFace($0) }
    }
    var body: some View {
        let now = live
        GeometryReader { g in
            let front = up ?? now.map { .face($0) }
            ZStack {
                if w8 {
                    side(front, g.size).id(front?.id).offset(y: risen ? -g.size.height : 0)
                    if let next { side(next, g.size).id(next.id).offset(y: risen ? 0 : g.size.height) }
                } else {
                    ZStack {
                        side(front, g.size).id(front?.id).modifier(FlipSide(angle: angle, back: false))
                        if let next { side(next, g.size).id(next.id).rotation3DEffect(.degrees(180), axis: (x: 1, y: 0, z: 0)).modifier(FlipSide(angle: angle, back: true)) }
                    }
                    .rotation3DEffect(.degrees(angle), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .clipShape(Rectangle())
        .background(FrameProbe(box: box).allowsHitTesting(false).accessibilityHidden(true))
        .onAppear { clock.join("now", box, stamp) }
        .onDisappear { clock.leave("now", stamp) }
        .task(id: now?.id) { await follow(now) }
        .onChange(of: clock.turn("now").count) { _, _ in Task { await showWords() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(now.map { "\($0.playing ? "Now playing" : "Last played"): \($0.title) by \($0.artist)" } ?? "Now playing")
    }

    // MARK: Its moves

    // A new song, or the music stopping: the tile turns once to it, its cover and its ground's colour already in hand, never to a
    // stand-in. Out of sight, under a scroll or a page, or with Reduce Motion it is simply there.
    private func follow(_ now: NowFace?) async {
        guard var f = now else { set(nil); return }
        f.pictured = await ArtStore.shared.image(f.art, px: 600) != nil
        if f.pictured { _ = await ArtStore.shared.palette(loading: f.art) }
        f.ground = NowFace.ground(f.art, playing: f.playing, pictured: f.pictured)
        if Task.isCancelled { return }
        // (One turn at a time: the medium tile's words may be up.)
        for _ in 0..<80 where turning { try? await Task.sleep(nanoseconds: 100_000_000); if Task.isCancelled { return } }
        let was: NowFace? = { if case .face(let w)? = up { return w }; return nil }()
        // (-tileBacks YES: the build's still of the tiles' backs, this one's with them.)
        guard let was else { set(size == .medium && f.pictured && UserDefaults.standard.bool(forKey: "tileBacks") ? .words(f) : .face(f)); return }
        if was.key == f.key, was.playing == f.playing { if was != f { withAnimation(.linear(duration: W8.fadeIn)) { up = .face(f) } }; return }
        // The next song of the same record: its cover stands still, and only the words on the tile change.
        if NowTileRule.stands(was: was.cover, now: f.cover, wasPlaying: was.playing, playing: f.playing, pictured: f.pictured) {
            withAnimation(.linear(duration: W8.fadeIn)) { up = .face(f) }
            tileNote("tile now keeps its cover")
            return
        }
        if TileClock.still || !box.turnable || !clock.settled { set(.face(f)); return }
        // Its own task: another song coming on in the middle of it never leaves it half turned.
        Task { await turn(to: .face(f)) }
    }
    // The medium tile, on the clock's tick as every live tile: its words for 2.5 s, then the cover again.
    private func showWords() async {
        guard size == .medium, !turning, case .face(let f)? = up, f.pictured else { return }
        await turn(to: .words(f))
        turning = true
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        turning = false
        await turn(to: .face(f))
    }
    private func set(_ s: Side?) {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { up = s; next = nil; angle = 0; risen = false }
    }
    // Every tile's flip (TileFlip); open flat, WinJS's peek (2 s, one tile's height).
    private func turn(to s: Side) async {
        turning = true
        clock.hold("now", w8 ? W8.peek : 1)
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { next = s }
        // A turn of the run loop, so the new side stands ready before anything moves.
        try? await Task.sleep(nanoseconds: 40_000_000)
        tileNote("tile now turns")
        if w8 {
            withAnimation(.timingCurve(0.1, 0.9, 0.2, 1, duration: W8.peek)) { risen = true }
            try? await Task.sleep(nanoseconds: UInt64((W8.peek + 0.05) * 1_000_000_000))
        } else {
            withAnimation(TileFlip.move) { angle = 180 }
            try? await Task.sleep(nanoseconds: 820_000_000)
        }
        set(s)
        turning = false
    }

    // MARK: Its sides

    @ViewBuilder private func side(_ s: Side?, _ z: CGSize) -> some View {
        let small = size == .small
        switch s {
        case nil:
            // Nothing ever played: Windows Phone's plain tile, its glyph and its name.
            ZStack(alignment: .bottomLeading) {
                NowFace.grey
                Image(systemName: "headphones").font(.system(size: small ? 24 : 38, weight: .light)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, small ? 0 : 14)
                if !small { name("now playing", z, inset: 19) }
            }
        case .words(let f):
            words(f, z, onCover: f.pictured)
        case .face(let f):
            if small {
                ZStack(alignment: .topTrailing) {
                    if f.pictured { cover(f, px: 300, sign: 24, lift: 0) } else {
                        f.ground
                        Image(systemName: "headphones").font(.system(size: 24, weight: .light)).foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if f.playing { mark(z.height * 0.37).padding(z.height * 0.045) }
                }
            } else if !f.pictured { words(f, z) }
            else if size == .medium {
                ZStack(alignment: .topTrailing) {
                    // Its cover on its way: the song, the artist and the tile's name stand there, and the cover fades in over them.
                    words(f, z)
                    cover(f, px: 600, sign: nil)
                    if f.playing { mark(max(24, z.height * 0.176)).padding(z.height * 0.045) }
                }
            }
            else if size == .large { large(f, z) }
            else { wide(f, z) }
        }
    }
    // The cover in its place. On its way (a slow line), the words' own ground and Windows Phone's headphones stand there, as on the
    // tile with nothing played, never the stand-in's colours or an empty square; the cover fades in over them (TileCover,
    // TileStandRule). `sign` nil: nothing of its own under it (the medium tile's words are).
    private func cover(_ f: NowFace, px: Int, sign: CGFloat? = 38, lift: CGFloat = 14) -> some View {
        TileCover(ref: f.art, px: px).environment(\.tileFoot, TileFoot(width: 0, height: 0))
            .environment(\.tileSign, TileSign(icon: sign == nil ? nil : "headphones", colour: sign == nil ? .clear : f.ground, point: sign ?? 0, lift: lift))
    }
    // The cover whole at the left, touching the tile's edges; the song and its artist beside it, the name on the line every tile's
    // name stands on.
    private func wide(_ f: NowFace, _ z: CGSize) -> some View {
        let h = z.height, u = h / 150
        return HStack(spacing: 0) {
            cover(f, px: 600).frame(width: h, height: h)
            ZStack(alignment: .topLeading) {
                f.ground
                Group {
                    if w8 {
                        // C's header, 26.67 px on 32 px lines, two of them; a longer name on W8.1's 20 px lines, never cut at its second word.
                        ViewThatFits(in: .vertical) {
                            said(f, .w8Light(26.67 * u), 32 * u, .w8UI(14.67 * u), 20 * u, lines: nil)
                            said(f, .w8UI(18 * u), 23 * u, .w8UI(14.67 * u), 20 * u, lines: nil)
                            said(f, .w8UI(18 * u), 23 * u, .w8UI(14.67 * u), 20 * u, lines: 3)
                        }
                        .padding(.top, 12 * u)
                    } else {
                        let a = max(18, h * 0.133), b = max(15, h * 0.095)
                        ViewThatFits(in: .vertical) {
                            said(f, .zune(size: a), a * 1.18, .zune(size: b), b * 1.18, lines: nil, artistLines: 2)
                            said(f, .zune(size: a), a * 1.18, .zune(size: b), b * 1.18, lines: 3)
                            said(f, .zune(size: a), a * 1.18, .zune(size: b), b * 1.18, lines: 2)
                        }
                        .padding(.top, h * 0.045)
                    }
                }
                .padding(.horizontal, w8 ? 10 * u : 10)
                // Down to the name's line, no further.
                .frame(width: max(1, z.width - h), height: max(1, h - (w8 ? 28 * u : 27)), alignment: .topLeading)
                .clipped()
                name(Store.shared.nowWord(f.playing), z)
                if w8, f.playing { playing(14 * u).padding(.trailing, 10 * u).padding(.bottom, 9 * u).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing) }
            }
        }
    }
    // Windows 8.1's TileSquare310x310ImageAndText02: the picture and a band of the ground under it.
    private func large(_ f: NowFace, _ z: CGSize) -> some View {
        let u = z.width / 310, band = w8 ? 50 * u : max(56, 50 * u), side = w8 ? 20 * u : 12
        return VStack(spacing: 0) {
            cover(f, px: 1000).frame(width: z.width, height: z.width).frame(width: z.width, height: max(1, z.height - band), alignment: .top).clipped()
            HStack(spacing: S.gap) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(f.title).font(w8 ? .w8UI(14.67 * u) : .zune(size: 18)).contentTransition(.opacity).lineLimit(1)
                    Text(f.artist).font(w8 ? .w8UI(14.67 * u) : .zune(size: 15)).contentTransition(.opacity).lineLimit(1)
                }
                .foregroundStyle(.white)
                Spacer(minLength: 0)
                if f.playing { playing(w8 ? 14 * u : 16) }
            }
            .padding(.horizontal, side)
            .frame(width: z.width, height: band).background(f.ground)
        }
    }
    // The words have the whole tile: with no picture on the flat ground, and on the medium tile's other side on its cover
    // darkened, as every tile's back is (LiveTile).
    private func words(_ f: NowFace, _ z: CGSize, onCover: Bool = false) -> some View {
        let h = min(z.width, z.height), u = h / 150, narrow = size == .medium
        let a = narrow ? max(18, h * 0.133) : max(22, min(34, h * 0.19)), b = max(15, min(20, h * 0.095))
        return ZStack(alignment: .topLeading) {
            f.ground
            if onCover { BackGround(ref: f.art) }
            Group {
                if w8 {
                    ViewThatFits(in: .vertical) {
                        said(f, .w8Light(26.67 * u), 32 * u, .w8UI(14.67 * u), 20 * u, lines: nil)
                        said(f, .w8UI(18 * u), 23 * u, .w8UI(14.67 * u), 20 * u, lines: 3)
                    }
                    .padding(.top, 12 * u)
                } else if narrow {
                    // Three lines at most, as every tile's back (jj662925): two of the song and one of the artist, a long name a size
                    // smaller before it is cut.
                    let t = TileNames.width(f.title, a) > (z.width - 20) * 1.85 ? b : a
                    said(f, .zune(size: t), t * 1.18, .zune(size: b), b * 1.18, lines: 2).padding(.top, h * 0.045)
                } else {
                    ViewThatFits(in: .vertical) {
                        said(f, .zune(size: a, .light), a * 1.18, .zune(size: b), b * 1.18, lines: 3, artistLines: 2)
                        said(f, .zune(size: a, .light), a * 1.18, .zune(size: b), b * 1.18, lines: 3)
                        said(f, .zune(size: a, .light), a * 1.18, .zune(size: b), b * 1.18, lines: 2)
                    }
                    .padding(.top, h * 0.045)
                }
            }
            .padding(.leading, w8 ? 20 * u : 10).padding(.trailing, w8 ? 10 * u : 10)
            .frame(width: z.width, height: max(1, z.height - (w8 ? 28 * u : 27)), alignment: .topLeading)
            .clipped()
            name(Store.shared.nowWord(f.playing), z, inset: 19)
            if w8, f.playing { playing(14 * u).padding(.trailing, 10 * u).padding(.bottom, 9 * u).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing) }
        }
    }
    // The song, and under it the artist, both full white: the song is larger, and that is the whole order of the two.
    private func said(_ f: NowFace, _ big: Font, _ pitch: CGFloat, _ small: Font, _ under: CGFloat, lines: Int?, artistLines: Int = 1) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(f.title).font(big).contentTransition(.opacity).lineHeight(.exact(points: pitch)).lineLimit(lines).fixedSize(horizontal: false, vertical: true)
            Text(f.artist).font(small).contentTransition(.opacity).lineHeight(.exact(points: under)).lineLimit(artistLines).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.white).multilineTextAlignment(.leading)
    }
    // As every tile's name (LiveTile): the same style on the same line.
    private func name(_ t: String, _ z: CGSize, inset: CGFloat = 10) -> some View {
        let u = min(z.width, z.height) / (size == .large ? 310 : 150)
        return Text(t).font(w8 ? .w8UI(14.67 * u) : .zune(size: WP.pt(17), .regular)).foregroundStyle(.white).lineLimit(1)
            .padding(.leading, w8 ? inset * u : 10).padding(.bottom, w8 ? 7.5 * u : 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }
    // Windows Phone's count badge, a black circle at the top right, with Windows 8.1's "playing" in it.
    private func mark(_ d: CGFloat) -> some View {
        Circle().fill(.black).frame(width: d, height: d).overlay { playing(d * 0.44) }
    }
    private func playing(_ d: CGFloat) -> some View {
        Image(systemName: "play.fill").resizable().scaledToFit().frame(width: d, height: d).foregroundStyle(.white).offset(x: d * 0.06)
    }
}
