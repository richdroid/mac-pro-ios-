import SwiftUI

// Pin to Start the way the phone did it (Richard, 12-08: "the way you add new tiles is stupid … it should be like … how it
// would act on like the native operating system … there shouldn't be like a button"). On Windows Phone 7 and 8 a thing is
// pinned from its own menu: press and hold it, and the Silverlight Toolkit's ContextMenu opens with "pin to start". The same
// hold works on everything that can be a tile: an artist, an album or a song wherever it is listed or shown, a word of
// home's menu, a live tile in the menu's list of tiles. Open flat, Windows 8.1's flyout menu instead.
//
// WP7's ContextMenu, from the toolkit's own source (PhoneToolkit WindowsPhone71, ContextMenu.cs and Themes/Generic.xaml):
// - the page behind is drawn to a picture that zooms from 1 to 0.94 over 0.42 s (ExponentialEase EaseInOut, exponent 2),
//   a black layer over it 0 → 0.3, and the item held is drawn again over both at its own size and place;
// - the menu is white with black words (dark theme), SemiLight at PhoneFontSizeLarge (32 px), each item padded 25,10, the
//   menu padded 0,18,0,28, the screen's full width, under the item (or over it when there's no room below);
// - it opens in two moves: its 2 px edges grow from the left across the width (ScaleX 0 → 1, 0.3 s, linear), then the menu
//   unfolds from that edge (ScaleY 0 → 1, 0.3 → 0.42 s, linear); it closes at once while the page zooms back (0.42 s);
// - a touch lifted inside the first 0.3 s of the opening chooses nothing.

enum PinItem: Equatable {
    case page(PinRef)
    case tile(TileKind)
    // A row that stands for an album and doesn't open it at a press (history's album played through, which shows and hides
    // its songs): the album's own menu, with "open album" first.
    case album(PinRef)
    @MainActor var pinned: Bool {
        switch self {
        case .page(let p), .album(let p): return StartLayout.shared.isPinned(p)
        case .tile(let k): return StartLayout.shared.has(k)
        }
    }
    @MainActor func toggle() {
        let l = StartLayout.shared
        withAnimation(W8.decelerate(StartGrid.reposition)) {
            switch self {
            case .page(let p), .album(let p): if l.isPinned(p) { l.unpin(p) } else { l.pin(p) }
            case .tile(let k): if l.has(k) { l.remove(k) } else { l.add(k) }
            }
        }
    }
}

extension Route {
    // What a page's tile is: the artist, the album or the song, with the picture it was shown with.
    func pin(seed: ArtRef? = nil) -> PinRef {
        switch self {
        case .artist(let a): return PinRef(kind: .artist, artist: a, album: seed?.album ?? "", image: seed?.url)
        case .album(let a, let l): return PinRef(kind: .album, artist: a, album: l, image: seed?.url)
        case .track(let s): return PinRef(kind: .track, artist: s.artist, album: s.album, title: s.title, image: StandInRule.pinImage(s.image, standIn: s.standIn))
        }
    }
}

@MainActor @Observable final class PinMenu {
    static let shared = PinMenu()
    struct Open {
        let item: PinItem
        let frame: CGRect
        let owner: AnyView
        let w8: Bool
        let at: Date
        var source: UUID? = nil
    }
    private(set) var open: Open?
    // The page behind zoomed out (WP7); cleared on close while the zoom plays back.
    private(set) var zoomed = false
    // The owner drawn over the page until the page has zoomed back.
    private(set) var held: Open?
    // A hold that opened the menu also lifts on the thing held: that lift opens nothing.
    @ObservationIgnored private var swallowUntil = Date.distantPast
    // The press that opened it and how far it had gone then: the same press dragged on is a swipe, and closes it.
    @ObservationIgnored private var openPress: (at: TimeInterval, travel: CGFloat)?
    #if canImport(UIKit)
    // WP7's picture of the page behind (the toolkit draws the page to a bitmap and zooms that): the navigation's view as the
    // render server's snapshot, held item hidden, zoomed on its own layer. Zooming the live NavigationStack with a SwiftUI
    // scale re-laid it out at 382x644 (run 136: the page shrank to the top left, Back jumped, the held copy sat a row off).
    @ObservationIgnored private var picture: UIView?
    #endif
    static let zoom = 0.42
    static let edge = 0.3

    func show(_ item: PinItem, frame: CGRect, owner: AnyView, source: UUID? = nil) {
        guard open == nil, !PushTurn.shared.busy, !StartLayout.shared.editing else { return }
        #if canImport(UIKit)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif
        swallowUntil = Date().addingTimeInterval(1.5)
        let o = Open(item: item, frame: frame, owner: owner, w8: W8.on, at: Date(), source: source)
        let p = TouchClock.shared.press
        openPress = p.fingers > 0 ? (p.at, p.travel) : nil
        open = o
        held = o
        #if canImport(UIKit)
        HitchLog.shared.note("pin menu open " + TouchClock.shared.summary)
        #endif
        guard !o.w8 else { return }
        #if canImport(UIKit)
        // Two frames on, once the held item is hidden in the page and drawn again over it.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 34_000_000)
            guard let self, self.open?.at == o.at else { return }
            self.zoomPicture(in: true)
            withAnimation(Self.zoomCurve) { self.zoomed = true }
        }
        #else
        withAnimation(Self.zoomCurve) { zoomed = true }
        #endif
    }
    func close() {
        guard let o = open else { return }
        open = nil
        openPress = nil
        #if canImport(UIKit)
        HitchLog.shared.note("pin menu close")
        #endif
        if o.w8 { held = nil; return }
        #if canImport(UIKit)
        zoomPicture(in: false)
        #endif
        withAnimation(Self.zoomCurve) { zoomed = false } completion: { [weak self] in
            if self?.open == nil { self?.held = nil }
        }
    }
    // The finger that opened the menu went on moving (a swipe whose start read as a hold): the menu was never meant.
    func pressMoved() {
        guard open != nil, let op = openPress else { return }
        let p = TouchClock.shared.press
        guard p.fingers > 0, p.at == op.at else { openPress = nil; return }
        if p.travel - op.travel > 40 { swallowUntil = .distantPast; close() }
    }
    #if canImport(UIKit)
    private func zoomPicture(in zoomIn: Bool) {
        let timing = UICubicTimingParameters(controlPoint1: CGPoint(x: 0.45, y: 0.05), controlPoint2: CGPoint(x: 0.55, y: 0.95))
        if zoomIn {
            picture?.removeFromSuperview(); picture = nil
            guard let nav = TopBar.navigation(), let win = nav.view.window else { return }
            // The page alone in the picture, never the bar: its Back stays where it is, live, over the zoomed page. Run 137
            // showed a shrunken Back beside the real one; hiding the bar for a picture of the whole stack (2c75454) still
            // drew it in run 139 (hold-song-8/-10), so the picture is now of the page's own view.
            let page = nav.topViewController?.view ?? nav.view!
            // (As it is on the screen, as every push's picture is: asking for a fresh drawing first held the main thread up to
            // 210 ms with the finger still down, run 180 hold-song 52.9.)
            guard let snap = page.snapshotView(afterScreenUpdates: false) else { return }
            let holder = UIView(frame: nav.view.bounds)
            holder.backgroundColor = .black
            holder.isUserInteractionEnabled = false
            holder.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            snap.frame = page === nav.view ? holder.bounds : page.convert(page.bounds, to: nav.view)
            holder.addSubview(snap)
            if nav.navigationBar.superview === nav.view { nav.view.insertSubview(holder, belowSubview: nav.navigationBar) } else { nav.view.addSubview(holder) }
            picture = holder
            // 0.94 about the window's centre (run 130 gate: about the view's own it sat 12 px from the left, 100 from the right).
            let k: CGFloat = 0.94
            let c = nav.view.convert(CGPoint(x: win.bounds.midX, y: win.bounds.midY), from: win)
            let m = snap.center
            let t = CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: (1 - k) * (c.x - m.x), ty: (1 - k) * (c.y - m.y))
            let a = UIViewPropertyAnimator(duration: Self.zoom, timingParameters: timing)
            a.addAnimations { snap.transform = t }
            a.startAnimation()
        } else {
            guard let holder = picture, let snap = holder.subviews.first else { picture?.removeFromSuperview(); picture = nil; return }
            picture = nil
            let a = UIViewPropertyAnimator(duration: Self.zoom, timingParameters: timing)
            a.addAnimations { snap.transform = .identity }
            a.addCompletion { _ in holder.removeFromSuperview() }
            a.startAnimation()
        }
    }
    #endif
    func choose(_ act: () -> Void) {
        guard let o = open, Date().timeIntervalSince(o.at) > Self.edge else { return }
        _ = o
        act()
        close()
    }
    // True once for the lift of the hold that opened the menu (the item's own tap is dropped).
    func swallowsTap() -> Bool {
        if open != nil { return true }
        if Date() < swallowUntil { swallowUntil = .distantPast; return true }
        return false
    }
    // ExponentialEase EaseInOut, exponent 2 (Silverlight's default), as a cubic.
    static var zoomCurve: Animation { .timingCurve(0.45, 0.05, 0.55, 0.95, duration: zoom) }
}

// The hold on anything that can be pinned: the item's own frame, and the item drawn again for the menu's layer.
// Its frame is read from UIKit at the moment of the hold, in the window's own space (a section of home's panorama is a
// hosting view of its own, where SwiftUI's global space is that view's), and never while anything scrolls: a geometry
// reading on every row would have run on every frame of every scroll.
struct PinsToStart<Owner: View>: ViewModifier {
    let item: PinItem
    let owner: () -> Owner
    // A row that opens a page hands in the probe it already has (Opens): open flat that one reading serves the hold too.
    var given: FrameBox? = nil
    @State private var box = FrameBox()
    @State private var me = UUID()
    @Environment(\.w8Section) private var section
    @Environment(\.w8Mode) private var tile
    @Environment(\.paneLayout) private var pane
    func body(content: Content) -> some View {
        // The hold wants the item's frame as it stands unpressed (the menu draws it again at full size). Open flat the press
        // is one scale about the row's centre (W8TiltBody), so the row's own probe, which sits under that scale, gives the
        // same rectangle once the scale is taken out again (FrameBox.rest): no probe of the modifier's own. Folded and
        // upright the press is WP's tilt, a tip toward the finger in perspective: the pressed reading would be the box round a
        // tipped row, the unpressed rectangle can't be had back from it, so the probe stands outside the press, for the row too.
        let shared = given != nil && (section || tile || pane)
        let own = given ?? box
        let frame: () -> CGRect = { shared ? own.rest : own.frame }
        content
            // The toolkit hides the held element in the zoomed picture and draws it again over it at full size: here too, so
            // the word isn't drawn twice (run 130 gate: "library / library / discover" garbled).
            .modifier(HeldHidden(me: me))
            .background { if !shared { FrameProbe(box: own).allowsHitTesting(false).accessibilityHidden(true) } }
            // No .onChanged: a long press that reports its start is active from the touch-down, and in a scroll inside a scroll
            // it held every sideways pan begun on a row (runs 137-144: pivot and hub swipes on list rows never moved the page,
            // the panorama's wrap stopped after one; this .onChanged came in 0ea4ea0, the first commit after run 136, the
            // last run whose hub panned). The window's own touch clock says whether the finger travelled instead.
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                // Never under a scroll or a pivot swipe (run 134 gate, blocker 1: a slow scroll or a pivot swipe opened the
                // menu: the item travels with the finger, so the long press saw no movement). Nor when the item itself has
                // moved since the finger came down (run 136: a hub's side swipe and a pivot's sideback still opened it).
                guard !HomeSwipe.moving, !Store.shared.scrolling, !PagerSwipe.moving, !TouchClock.shared.swiped else { return }
                // Confirmed a beat later, once any queued lift or travel of this press has been read (run 140's slow host:
                // a pan showed the menu 0.6 s).
                let pressed = frame()
                TouchClock.shared.confirmHold {
                    guard !HomeSwipe.moving, !Store.shared.scrolling, !PagerSwipe.moving else { return }
                    let f = frame()
                    guard abs(f.minX - pressed.minX) < 8, abs(f.minY - pressed.minY) < 8 else { return }
                    PinMenu.shared.show(item, frame: f, owner: AnyView(owner()), source: me)
                }
            })
            .accessibilityAction(named: item.pinnedLabel) { item.toggle() }
    }
}
private struct HeldHidden: ViewModifier {
    let me: UUID
    func body(content: Content) -> some View {
        let held = PinMenu.shared.held
        content.opacity(held?.source == me && !(held?.w8 ?? true) ? 0 : 1)
    }
}
@MainActor final class FrameBox {
    // Where the item was as the finger came down; a hold only counts if it is still there (within 8 pt).
    var pressedAt: CGRect?
    var still: Bool {
        defer { pressedAt = nil }
        guard let p = pressedAt else { return true }
        let f = frame
        return abs(f.minX - p.minX) < 8 && abs(f.minY - p.minY) < 8
    }
    #if canImport(UIKit)
    weak var view: UIView?
    var frame: CGRect { view.map { $0.convert($0.bounds, to: nil) } ?? .zero }
    // The frame it has unpressed, for a probe that sits under the open-flat press (one scale about the centre, down to
    // W8.pressScale and back): the read frame with that scale taken out. Not pressed, or scaled by anything else, as read.
    var rest: CGRect {
        guard let v = view else { return .zero }
        let f = v.convert(v.bounds, to: nil), w = v.bounds.width
        guard w > 0, f.width > 0 else { return f }
        let k = f.width / w
        guard k >= W8.pressScale - 0.002, k < 0.9995 else { return f }
        return CGRect(x: f.midX - f.width / k / 2, y: f.midY - f.height / k / 2, width: f.width / k, height: f.height / k)
    }
    #else
    var frame: CGRect { .zero }
    var rest: CGRect { .zero }
    #endif
}
private struct RowBoxKey: EnvironmentKey { static let defaultValue: FrameBox? = nil }
extension EnvironmentValues {
    // The probe of the row a press style is drawn for, when the row has one of its own (Opens): the style reads that one
    // and adds none.
    var rowBox: FrameBox? { get { self[RowBoxKey.self] } set { self[RowBoxKey.self] = newValue } }
}
// A probe is a platform view, about 1.3 ms of main thread for each as its row is made (measured 12-23, built as shipped), so
// a row has as few as will do: open flat one (Opens' own; the press style and the hold read it too), folded and upright two.
// Its box is kept by whoever owns it (@State, or an object in @State), never made in a body: a probe handed a new box is
// updated on every pass of its list, and in a list that grows that was 0.3 ms for every probe already in it each time a
// row was added (60 rows of three probes: 56 ms to add one row, against 10 ms with none).
#if canImport(UIKit)
struct FrameProbe: UIViewRepresentable {
    let box: FrameBox
    func makeUIView(context: Context) -> UIView {
        let v = UIView(); v.isUserInteractionEnabled = false; v.backgroundColor = .clear
        box.view = v
        return v
    }
    func updateUIView(_ v: UIView, context: Context) { box.view = v }
}
#else
struct FrameProbe: View { let box: FrameBox; var body: some View { Color.clear } }
#endif
extension PinItem {
    @MainActor var pinnedLabel: String { pinned ? "Unpin from Start" : "Pin to Start" }
    @MainActor var words: String { pinned ? "unpin from start" : "pin to start" }
    var ref: PinRef? {
        switch self { case .page(let p), .album(let p): return p; case .tile: return nil }
    }
    // A song's menu has "love" (or "unlove") above "pin to start" (fable-audit-1209 fix 7).
    @MainActor var song: (artist: String, title: String)? {
        if case .page(let p) = self, p.kind == .track, Loves.shared.canLove { return (p.artist, p.title) }
        return nil
    }
    // The menu's commands, in order: (WP7's lowercase words, W8's label, what it does).
    @MainActor var commands: [(wp: String, w8: String, act: () -> Void)] {
        var out: [(wp: String, w8: String, act: () -> Void)] = []
        if case .album(let p) = self {
            out.append(("open album", "Open album", { OpenRoute.main?.go(Go(route: .album(p.artist, p.album), zoom: nil)) }))
        }
        if let s = song {
            // What Last.fm says of it (his recent plays carry the flag), unless he changed it here (run 133 gate: "love" on a
            // song already loved).
            // His loved list too: a loved song held in a chart, search or a friend's row said "love" (function-audit-1214 F1).
            let on = Loves.shared.loved(s.artist, s.title, fallback: Loves.known(s.artist, s.title))
            out.append((on ? "unlove" : "love", on ? "Unlove" : "Love", { Loves.shared.toggle(s.artist, s.title, from: on) }))
        }
        out.append((words, pinnedLabel, { self.toggle() }))
        // His tags on it (warden #69): WP7's menu word, then a page of its own.
        if let p = ref, LFMAccount.shared.signedIn || LastFM.shared.mock {
            out.append(("tag", "Tag", { OpenRoute.main?.tagEdit(p) }))
        }
        // Play it in Apple Music, from any artist, album or song's hold (run 140 whole-app review: a lone Apple glyph on
        // Discover's rows; power list: "play in Apple Music anywhere"). WP7's menus hold a thing's commands; the row stays words.
        if let p = ref {
            let what: AppleMusic.What = p.kind == .artist ? .artist : p.kind == .album ? .album : .song
            let title = p.kind == .album ? p.album : p.title
            out.append(("play in apple music", "Play in Apple Music", {
                MusicWay.shared.open(what, artist: p.artist, title: title)
            }))
        }
        return out
    }
}
extension View {
    func pinsToStart<O: View>(_ item: PinItem, box: FrameBox? = nil, @ViewBuilder owner: @escaping () -> O) -> some View {
        modifier(PinsToStart(item: item, owner: owner, given: box))
    }
}

// The menu's layer over the whole window (RootView): WP7's dim, the item again, the menu; open flat W8.1's flyout.
struct PinMenuLayer: View {
    private var menu: PinMenu { PinMenu.shared }
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                if let h = menu.held, !h.w8 {
                    // WP7's fade layer: black, 0 → 0.3 with the zoom.
                    Color.black.opacity(menu.zoomed ? 0.3 : 0)
                        .animation(PinMenu.zoomCurve, value: menu.zoomed)
                        .contentShape(Rectangle())
                        .onTapGesture { menu.close() }
                    h.owner
                        .frame(width: h.frame.width, height: h.frame.height)
                        .position(x: h.frame.midX, y: h.frame.midY)
                        .allowsHitTesting(false)
                }
                if let o = menu.open {
                    if o.w8 {
                        Color.black.opacity(0.001).contentShape(Rectangle()).onTapGesture { menu.close() }
                        W8Flyout(open: o, size: g.size).id(o.at)
                    } else {
                        WP7ContextMenu(open: o, size: g.size).id(o.at)
                    }
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        }
        .ignoresSafeArea()
        .allowsHitTesting(menu.open != nil)
        // What a pin from a page said (StartReveal, below).
        .overlay(alignment: .bottom) { PinToast() }
    }
}

// MARK: - What follows a pin

// On Windows Phone, pinning left the app and showed Start at the new tile (ShellTile.Create); W8.1 stayed where it was. Here:
// pinned from home, home lands on Start with the new tile in view; pinned from a page deeper in, a line at the foot says it is
// done, and home is found at the new tile when he comes back to it.
@MainActor @Observable final class StartReveal {
    static let shared = StartReveal()
    struct Said: Equatable { let name: String; let at: Date }
    private(set) var said: Said?
    // Every Start grid there is (home's, the zoomed-out view's, one drawn to warm home up): the one on screen in a scroll is
    // the one moved.
    private struct Grid { weak var box: FrameBox?; let spots: [String: StartPlacement.Spot]; let w8: Bool }
    @ObservationIgnored private var grids: [Grid] = []
    @ObservationIgnored private var due: String?
    func register(_ b: FrameBox, _ p: StartPlacement, w8: Bool) {
        grids.removeAll { $0.box == nil || $0.box === b }
        grids.append(Grid(box: b, spots: p.spots, w8: w8))
    }
    #if canImport(UIKit)
    private var home: (view: UIView, scroll: UIScrollView, grid: Grid)? {
        for g in grids.reversed() {
            guard let v = g.box?.view, v.window != nil else { continue }
            var up = v.superview
            while let u = up, !(u is UIScrollView) { up = u.superview }
            if let sc = up as? UIScrollView { return (v, sc, g) }
        }
        return nil
    }
    private var homeShowing: Bool { home != nil }
    #else
    private var homeShowing: Bool { false }
    #endif
    func pinned(_ id: String, name: String) {
        tileNote("tile pinned \(id)")
        due = id
        if homeShowing {
            // Once the page behind the menu has zoomed back.
            Task { @MainActor in try? await Task.sleep(nanoseconds: UInt64((PinMenu.zoom + 0.1) * 1_000_000_000)); goToDue() }
        } else {
            let s = Said(name: name, at: Date())
            withAnimation(.linear(duration: W8.fadeIn)) { said = s }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_400_000_000)
                if said == s { withAnimation(.linear(duration: W8.fadeOut)) { said = nil } }
            }
        }
    }
    // Home is on screen again (Back, or the first time): at the tile pinned meanwhile.
    func homeUp() {
        guard due != nil else { return }
        Task { @MainActor in try? await Task.sleep(nanoseconds: 450_000_000); goToDue() }
    }
    private func goToDue() {
        guard let id = due, homeShowing else { return }
        due = nil
        #if canImport(UIKit)
        PanoramaController.shown?.go(to: 0)
        #endif
        show(id, after: 0.1)
    }
    // The scroll Start sits in, moved just far enough for the whole tile (and its badges) to be in view.
    func show(_ id: String, after: Double) {
        #if canImport(UIKit)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(after * 1_000_000_000))
            guard let h = home, let s = h.grid.spots[id] else { return }
            let v = h.view, sc = h.scroll, w8 = h.grid.w8
            let r = v.convert(CGRect(x: s.x, y: s.y, width: s.w, height: s.h), to: sc).insetBy(dx: w8 ? -40 : 0, dy: w8 ? 0 : -14)
            var o = sc.contentOffset
            let i = sc.adjustedContentInset
            if w8 {
                let seen = sc.bounds.width - i.left - i.right
                if r.maxX > o.x + i.left + seen { o.x = r.maxX - seen - i.left } else if r.minX < o.x + i.left { o.x = r.minX - i.left }
                o.x = min(max(o.x, -i.left), max(-i.left, sc.contentSize.width + i.right - sc.bounds.width))
            } else {
                let seen = sc.bounds.height - i.top - i.bottom
                if r.maxY > o.y + i.top + seen { o.y = r.maxY - seen - i.top } else if r.minY < o.y + i.top { o.y = r.minY - i.top }
                o.y = min(max(o.y, -i.top), max(-i.top, sc.contentSize.height + i.bottom - sc.bounds.height))
            }
            guard abs(o.x - sc.contentOffset.x) > 1 || abs(o.y - sc.contentOffset.y) > 1 else { return }
            sc.setContentOffset(o, animated: !UIAccessibilityReduceMotion.on)
        }
        #endif
    }
}

// The same band as the note under a press that failed (PressNote), without its warning buzz: the accent across the foot, one line, gone by itself.
private struct PinToast: View {
    var body: some View {
        Group {
            if let s = StartReveal.shared.said {
                Text("\(s.name.lowercased()) is on start").font(.zune(size: WP.pt(19))).foregroundStyle(.white).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, S.margin).padding(.vertical, 14)
                    .background { Rectangle().fill(S.accent).ignoresSafeArea(edges: [.bottom, .horizontal]) }
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct WP7ContextMenu: View {
    let open: PinMenu.Open
    let size: CGSize
    @State private var sx: CGFloat = 0
    @State private var sy: CGFloat = 0
    // The toolkit's MenuItem: 32 px SemiLight, padded 25,10; the menu padded 0,18,0,28, its 2 px edges above and below.
    private static let itemH: CGFloat = 30 * 1.33 + 20
    var body: some View {
        let cmds = open.item.commands
        let h = 18 + Self.itemH * CGFloat(cmds.count) + 28 + 4
        // Under the item when it fits, else over it (the toolkit's "reversed" opening, growing up from its lower edge).
        let below = open.frame.maxY + h <= size.height - 8
        let y = below ? open.frame.maxY : max(8, open.frame.minY - h)
        VStack(spacing: 0) {
            if below { Rectangle().fill(.white).frame(height: 4) }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(cmds.enumerated()), id: \.offset) { _, c in
                    Button { PinMenu.shared.choose(c.act) } label: {
                        Text(c.wp).font(.zune(size: WP.pt(30), .regular)).foregroundStyle(.black)
                            .lineLimit(1)
                            .padding(.horizontal, 24).padding(.vertical, 10)
                            .frame(maxWidth: .infinity, minHeight: Self.itemH, alignment: .leading)
                            .modifier(FilmAim(name: c.wp.hasSuffix("to start") || c.wp.hasSuffix("from start") ? "menu-pin" : c.wp.hasSuffix("love") ? "menu-love" : ""))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(c.w8)
                }
            }
            .padding(.top, 18).padding(.bottom, 28)
            .background(Color.white)
            .scaleEffect(x: 1, y: sy, anchor: below ? .top : .bottom)
            if !below { Rectangle().fill(.white).frame(height: 4) }
        }
        .frame(width: size.width)
        .scaleEffect(x: sx, y: 1, anchor: .leading)
        .offset(y: y)
        .onAppear {
            withAnimation(.linear(duration: PinMenu.edge)) { sx = 1 }
            withAnimation(.linear(duration: PinMenu.zoom - PinMenu.edge).delay(PinMenu.edge)) { sy = 1 }
        }
    }
}

// Windows 8.1's menu (WinJS.UI.Menu, the light flyout): white, a 2 px grey border, Segoe UI 15 pt commands 20 px in, shown
// on WinJS showPopup (from 50 px below over 367 ms on the decelerate curve, its opacity up over 83 ms).
private struct W8Flyout: View {
    let open: PinMenu.Open
    let size: CGSize
    @State private var shown = false
    var body: some View {
        let cmds = open.item.commands
        let w: CGFloat = 240, h: CGFloat = 20 + 40 * CGFloat(cmds.count)
        let below = open.frame.maxY + 8 + h <= size.height - 12
        let x = min(max(12, open.frame.minX), size.width - w - 12)
        let y = below ? open.frame.maxY + 8 : max(12, open.frame.minY - 8 - h)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(cmds.enumerated()), id: \.offset) { _, c in
                Button { PinMenu.shared.choose(c.act) } label: {
                    Text(c.w8).font(.w8UI(16)).foregroundStyle(.black)
                        .padding(.horizontal, 20)
                        .frame(width: w, height: 40, alignment: .leading)
                        .modifier(FilmAim(name: c.wp.hasSuffix("to start") || c.wp.hasSuffix("from start") ? "menu-pin" : c.wp.hasSuffix("love") ? "menu-love" : ""))
                        .contentShape(Rectangle())
                }
                .buttonStyle(W8Press())
            }
        }
        .padding(.vertical, 10)
        .background(Color.white)
        .overlay(Rectangle().strokeBorder(Color(white: 0.55), lineWidth: 2))
        .offset(x: x, y: y + (shown ? 0 : (below ? 50 : -50)))
        .animation(W8.decelerate(0.367), value: shown)
        .opacity(shown ? 1 : 0)
        .animation(.linear(duration: 0.083), value: shown)
        .onAppear { shown = true }
    }
}

// A pivot or hub page moving under the finger (set by the Pager's scroll phase).
@MainActor enum PagerSwipe { static var moving = false }
