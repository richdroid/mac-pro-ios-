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
    @MainActor var pinned: Bool {
        switch self {
        case .page(let p): return StartLayout.shared.isPinned(p)
        case .tile(let k): return StartLayout.shared.has(k)
        }
    }
    @MainActor func toggle() {
        let l = StartLayout.shared
        withAnimation(W8.decelerate(StartGrid.reposition)) {
            switch self {
            case .page(let p): if l.isPinned(p) { l.unpin(p) } else { l.pin(p) }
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
        case .track(let s): return PinRef(kind: .track, artist: s.artist, album: s.album, title: s.title, image: s.image)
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
    static let zoom = 0.42
    static let edge = 0.3

    func show(_ item: PinItem, frame: CGRect, owner: AnyView, source: UUID? = nil) {
        guard open == nil, !PushTurn.shared.busy, !StartLayout.shared.editing else { return }
        #if canImport(UIKit)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif
        swallowUntil = Date().addingTimeInterval(1.5)
        let o = Open(item: item, frame: frame, owner: owner, w8: W8.on, at: Date(), source: source)
        open = o
        held = o
        #if canImport(UIKit)
        HitchLog.shared.note("pin menu open")
        #endif
        if !o.w8 { withAnimation(Self.zoomCurve) { zoomed = true } }
    }
    func close() {
        guard let o = open else { return }
        open = nil
        #if canImport(UIKit)
        HitchLog.shared.note("pin menu close")
        #endif
        if o.w8 { held = nil; return }
        withAnimation(Self.zoomCurve) { zoomed = false } completion: { [weak self] in
            if self?.open == nil { self?.held = nil }
        }
    }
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
    @State private var box = FrameBox()
    @State private var me = UUID()
    func body(content: Content) -> some View {
        content
            // The toolkit hides the held element in the zoomed picture and draws it again over it at full size: here too, so
            // the word isn't drawn twice (run 130 gate: "library / library / discover" garbled).
            .modifier(HeldHidden(me: me))
            .background(FrameProbe(box: box).allowsHitTesting(false).accessibilityHidden(true))
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                // Never under a scroll or a pivot swipe (run 134 gate, blocker 1: a slow scroll or a pivot swipe opened the
                // menu: the item travels with the finger, so the long press saw no movement).
                guard !HomeSwipe.moving, !Store.shared.scrolling, !PagerSwipe.moving, TouchClock.shared.held() else { return }
                PinMenu.shared.show(item, frame: box.frame, owner: AnyView(owner()), source: me)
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
    #if canImport(UIKit)
    weak var view: UIView?
    var frame: CGRect { view.map { $0.convert($0.bounds, to: nil) } ?? .zero }
    #else
    var frame: CGRect { .zero }
    #endif
}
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
    // A song's menu has "love" (or "unlove") above "pin to start" (fable-audit-1209 fix 7).
    @MainActor var song: (artist: String, title: String)? {
        if case .page(let p) = self, p.kind == .track, Loves.shared.canLove { return (p.artist, p.title) }
        return nil
    }
    // The menu's commands, in order: (WP7's lowercase words, W8's label, what it does).
    @MainActor var commands: [(wp: String, w8: String, act: () -> Void)] {
        var out: [(wp: String, w8: String, act: () -> Void)] = []
        if let s = song {
            // What Last.fm says of it (his recent plays carry the flag), unless he changed it here (run 133 gate: "love" on a
            // song already loved).
            let known = Store.shared.recent.first { Store.key($0.artist, $0.title) == Store.key(s.artist, s.title) }?.loved ?? false
            let on = Loves.shared.loved(s.artist, s.title, fallback: known)
            out.append((on ? "unlove" : "love", on ? "Unlove" : "Love", { Loves.shared.toggle(s.artist, s.title, from: on) }))
        }
        out.append((words, pinnedLabel, { self.toggle() }))
        return out
    }
}
extension View {
    func pinsToStart<O: View>(_ item: PinItem, @ViewBuilder owner: @escaping () -> O) -> some View {
        modifier(PinsToStart(item: item, owner: owner))
    }
}

// The page behind the menu zoomed to 0.94 (read here alone, so the menu redraws nothing else).
struct PinZoom: ViewModifier {
    @State private var frame: CGRect = .zero
    func body(content: Content) -> some View {
        // About the window's centre, not the view's (run 130 gate: the zoomed page sat 12 px from the left, 100 from the right).
        let w = Win.bounds
        let anchor = frame.width > 0 && frame.height > 0
            ? UnitPoint(x: (w.midX - frame.minX) / frame.width, y: (w.midY - frame.minY) / frame.height) : .center
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            .scaleEffect(PinMenu.shared.zoomed ? 0.94 : 1, anchor: anchor)
            .animation(PinMenu.zoomCurve, value: PinMenu.shared.zoomed)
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
                        Text(c.wp).font(.zune(size: 30, .regular)).foregroundStyle(.black)
                            .lineLimit(1)
                            .padding(.horizontal, 24).padding(.vertical, 10)
                            .frame(maxWidth: .infinity, minHeight: Self.itemH, alignment: .leading)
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
