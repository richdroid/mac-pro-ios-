import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// How a page holds still while it moves, and how one page turns into the next (audit of build 92, 2026-11-28; Richard:
// "still issues with resizing and animations and general design in rotation").

// MARK: - The side insets at rest

// Under the edge swipe, UIKit re-insets the sliding page and the page under it in every frame: the side strip's width came
// in a second time, so 20 pt into the drag a page compacted ("9 years · 61 plays a day" onto two lines, "Paper Planes"
// wrapped, the right column 84 pt in; edge-back-pivot 28.2 s, home-swipe 32.6 s). His words, 2026-11-09: "when u swipe a
// page off screen the elements compact as u do so". The shared hold (Duo's HoldsWhileMoving) pads the safe area it read
// at rest on top of what the system still hands down, so it could not stop it. Here a page keeps the side insets it had
// at rest: every reader of the side insets (the pivot, a page, the panorama, the W8 hub, the application bar) takes them
// instead of the live ones while a swipe moves it. A page first seen under the swipe (home built deep) takes the window's.
extension EdgeInsets {
    // These insets with the sides taken from the page's rest, when it is held.
    func sides(_ rest: EdgeInsets?) -> EdgeInsets {
        guard let rest else { return self }
        return EdgeInsets(top: top, leading: rest.leading, bottom: bottom, trailing: rest.trailing)
    }
}

// Whether a finger is moving the page from the edge, asked of UIKit by each reader as it is laid out and never observed.
// It was handed down as a value of the environment: set as the swipe began and unset 0.35 s after it ended, it had every
// reader on both pages worked out again at those two moments, on the phone the swipe's two worst frames (28-31 ms at the
// touch, 26-47 ms once the page had come to rest).
// Held on for 0.35 s after the move ends: let go at once, pages took insets UIKit had not finished settling.
@MainActor final class RestHold {
    static let shared = RestHold()
    private var seen = false
    private var until: CFTimeInterval = 0
    private let readers = NSHashTable<RestInsets>.weakObjects()
    #if canImport(UIKit)
    private weak var nav: UINavigationController?
    private var swiping: Bool {
        if nav?.viewIfLoaded?.window == nil { nav = TopBar.navigation() }
        return nav?.transitionCoordinator?.initiallyInteractive == true
    }
    #else
    private var swiping: Bool { false }
    #endif
    private init() {
        NotificationCenter.default.addObserver(forName: NavTransit.ended, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.ended() }
        }
    }
    // A page is under the finger, or was a moment ago.
    var holding: Bool {
        let now = CACurrentMediaTime(), finger = swiping
        if finger { seen = true; until = now + RestHoldRule.unsaid }
        return RestHoldRule.holds(finger: finger, seen: seen, now: now, until: until)
    }
    func add(_ r: RestInsets) { readers.add(r) }
    // The window has come to a size and nothing is moving: what stands in it is at rest.
    func rest() {
        #if canImport(UIKit)
        guard UIApplication.shared.applicationState == .active, PostureHold.shared.window == nil, !NavTransit.shared.inFlight, !PushTurn.shared.busy, !holding else { return }
        settle()
        #endif
    }
    private func ended() {
        // (A move with no finger in it held nothing: each page's reading is put right, and learnt, as it ends.)
        guard seen else { settle(); return }
        until = CACurrentMediaTime() + RestHoldRule.grace
        DispatchQueue.main.asyncAfter(deadline: .now() + RestHoldRule.grace + 0.02) { [weak self] in MainActor.assumeIsolated { self?.letGo() } }
    }
    private func letGo() {
        // Another swipe begun meanwhile lets go at its own end.
        guard !swiping, CACurrentMediaTime() >= until else { return }
        seen = false
        #if canImport(UIKit)
        HeldInsets.letGo()
        #endif
        settle()
    }
    private func settle() {
        for r in readers.allObjects { r.settle() }
        #if canImport(UIKit)
        HeldInsets.record()
        #endif
    }
}
// How many times a page's readers were asked for its layout (RestInsets.read), for the hitch log's line a second ("laid"):
// at rest and in a move nothing is asked; a number near the frames drawn is a page laid out again in every frame.
enum LaidCount { nonisolated(unsafe) static var n = 0 }
// What a page is laid out from, asked of its reader once and kept: the insets, and how far down the window its foot is. Read off
// the reader itself in every layout, they tied the whole page to its place in the window as well (SwiftUI works the insets out
// from it), so a page dragged by a finger was built again in every frame of the drag, and the one under it too: about sixteen
// times a second upright, 39 frames a second and one of 300 ms (run 256, edge-back-portrait). Now a layout asks only for the
// reader's size. The rest is told by a watcher beside it (`watched`), which lays nothing out, and the page is laid out again
// only for a reading that is truly another.
struct PageReading: Equatable, Sendable {
    var size: CGSize, insets: EdgeInsets, bottom: CGFloat
    init(_ g: GeometryProxy) { size = g.size; insets = g.safeAreaInsets; bottom = g.frame(in: .global).maxY }
    init(size: CGSize, insets: EdgeInsets, bottom: CGFloat) { self.size = size; self.insets = insets; self.bottom = bottom }
    @MainActor var foot: CGFloat {
        let w = Win.bounds
        return w.height > 0 ? max(insets.bottom, w.maxY - bottom) : insets.bottom
    }
    func like(_ o: PageReading) -> Bool {
        same(size, o.size) && zip([insets.top, insets.leading, insets.bottom, insets.trailing, bottom], [o.insets.top, o.insets.leading, o.insets.bottom, o.insets.trailing, o.bottom]).allSatisfy { abs($0 - $1) <= 0.5 }
    }
    func same(_ a: CGSize, _ b: CGSize) -> Bool { abs(a.width - b.width) <= 0.5 && abs(a.height - b.height) <= 0.5 }
}
@MainActor @Observable final class RestInsets {
    @ObservationIgnored private let kind: String?
    @ObservationIgnored private var kept: PageReading?
    // The watcher's last word.
    @ObservationIgnored private var given: PageReading?
    // Kept from a page at rest, not from the first frame of a move.
    @ObservationIgnored private var sure = false
    // Covered by another page: what the system says of it there is no rest of its own.
    @ObservationIgnored private var covered = false
    private var tick = 0
    // What readers of a kind read at rest at a size: a new page of that kind is laid out by it from its first frame. A kind
    // found with two readings at one size is not told either.
    private static var known: [String: PageReading?] = [:]
    // `kind`: a name shared by pages that stand alike in the window; nil, one that may be a pane among others.
    init(_ kind: String? = nil) { self.kind = kind }
    private func key(_ s: CGSize) -> String? { kind.map { "\($0) \(Int(s.width.rounded()))x\(Int(s.height.rounded()))" } }
    // The reading to lay out from: the one kept, for a reader of this size.
    func read(_ g: GeometryProxy) -> PageReading {
        LaidCount.n += 1
        _ = tick
        RestHold.shared.add(self)
        // Through a fold or a turn too, while the page is still laid out in the old shape (PostureHold).
        if PostureHold.shared.window != nil, let kept { return kept }
        let size = g.size
        if RestHold.shared.holding {
            if let kept { return kept }
            // First seen under the finger: the sides are the window's.
            if let k = key(size), let r = Self.known[k], let r { return r }
            var r = PageReading(g)
            r.insets = r.insets.sides(Win.insets)
            return r
        }
        if let kept, kept.same(kept.size, size) { return kept }
        if let k = key(size), let r = Self.known[k], let r { kept = r; sure = true; return r }
        let r = PageReading(g)
        kept = r; sure = false
        return r
    }
    // The watcher saw another reading.
    func watch(_ r: PageReading) {
        given = r
        guard !covered, PostureHold.shared.window == nil, !RestHold.shared.holding else { return }
        // On its way in or back: what is known of it at rest stands until the move is over (RestHold.ended).
        if sure, NavTransit.shared.inFlight { return }
        take(r)
    }
    func cover(_ on: Bool) { covered = on }
    private func take(_ r: PageReading) {
        guard r.size.width > 1, r.size.height > 1 else { return }
        if let kept, kept.like(r) { return }
        kept = r
        tick += 1
    }
    // A move is over: laid out again only if the page came to rest on other insets than it is drawn with.
    func settle() {
        guard !covered, PostureHold.shared.window == nil, let r = given else { return }
        take(r)
        sure = true
        guard let k = key(r.size), r.size.width > 1 else { return }
        if let was = Self.known[k] { if let was, !was.like(r) { Self.known[k] = .some(nil) } } else { Self.known[k] = .some(r) }
    }
}
extension View {
    // The watcher of the reader this is put on.
    func watched(_ rest: RestInsets) -> some View {
        onGeometryChange(for: PageReading.self) { PageReading($0) } action: { rest.watch($0) }
            .onAppear { rest.cover(false) }
            .onDisappear { rest.cover(true) }
    }
}

extension Win {
    // The window's safe area: it never moves with a page.
    @MainActor static var insets: EdgeInsets {
        #if canImport(UIKit)
        guard let w = Win.key else { return EdgeInsets() }
        let i = w.safeAreaInsets
        return EdgeInsets(top: i.top, leading: i.left, bottom: i.bottom, trailing: i.right)
        #else
        return EdgeInsets()
        #endif
    }
}

// MARK: - The bar's place, read at rest

// Where the navigation bar runs (TopBar.across) was read live from UIKit in every body: in a push's first frames the new
// page read it before the bar had settled and its caption and title jumped ~22 pt once it had (tap-artist 17.85 s); after a
// live turn sideways the caption sat where the bar had been (posture-outer-8). The reading is kept per window size and
// taken again only once nothing is moving: 0.35 s and 0.9 s after the window's size changes, and as each move ends. Views
// that read it are told (`tick`), so they lay out again once with the settled place.
//
// 12-23 (run 198): it still jumped, 26 pt for the small capitals and 52 for the rest, on the first page after every launch, and
// after a return it stayed a row low for good. Pages read the bar themselves whenever nothing was kept yet, and that is just
// as a push brings it out of hiding (at a large title's height still) or as the window comes back from the picture the
// system takes of the app in another shape (the bar still a column). Now a page never reads the bar: it is told the place
// known for the size it is laid out at, from the last reading made at rest, this launch or before; with none, what the bar's
// frame says once it is put right (BarRule), else where a bar must be. The bar is read only at rest, and only a reading that
// fits its window is kept.
@MainActor @Observable final class BarClock {
    static let shared = BarClock()
    private(set) var tick = 0
    @ObservationIgnored private var job: Task<Void, Never>?
    // What was read, and what pages were told since the last look at rest: one told something else is told again.
    @ObservationIgnored private var places = BarPlaces()
    @ObservationIgnored private var looked: Set<String> = []
    // (A new name for each reading rule: what an older build kept may be one of the wrong readings above.)
    private static func key(_ s: CGSize) -> String { "barPlace2.\(Int(s.width))x\(Int(s.height))" }
    private static func said(_ r: CGRect?) -> String { r.map { String(format: "across, %.0f to %.0f", $0.minY, $0.maxY) } ?? "on the side" }
    private static var sides: CGFloat { let i = Win.insets; return max(i.leading, i.trailing) }

    // The window the pages are laid out for: through a fold or a turn they keep the old one (PostureHold), so they are told
    // the old one's place, never that of a shape they are not drawn in.
    private static var size: CGSize { PostureHold.shared.window ?? Win.bounds.size }

    func place() -> CGRect? {
        let size = Self.size, k = Self.key(size)
        if looked.insert(k).inserted { recall(k) }
        let first = places.told[k] == nil
        var from = "as last read"
        let r = places.place(k, held: PostureHold.shared.window != nil) {
            if case .across(let f) = reading() { from = "from the bar as it is"; return f }
            from = "worked out"
            return BarRule.workedOut(window: size, sides: Self.sides, top: Win.insets.top)
        }
        if first { note("bar place \(k.dropFirst(10)): \(Self.said(r)) (\(from))") }
        return r
    }
    // What an earlier launch read at this size.
    private func recall(_ k: String) {
        guard let d = UserDefaults.standard.string(forKey: k) else { return }
        let n = d.split(separator: ",").compactMap { Double($0) }
        let r: CGRect? = n.count == 4 ? CGRect(x: n[0], y: n[1], width: n[2], height: n[3]) : nil
        if d == "none" || r != nil { places.remember(k, r) }
    }
    private func note(_ s: String) {
        #if canImport(UIKit)
        HitchLog.shared.note(s)
        #endif
    }
    private func reading() -> BarRule.Reading {
        #if canImport(UIKit)
        guard let b = TopBar.navigation()?.navigationBar, b.window != nil else { return .unsound }
        return BarRule.read(b.convert(b.bounds, to: nil), window: Win.bounds.size, sides: Self.sides)
        #else
        return .side
        #endif
    }
    // The window's size has changed, or the app has come back to the front: read once all is still, and again a little later.
    func sizeChanged() {
        job?.cancel()
        job = Task { @MainActor in
            var good = 0
            for wait in [0.35, 0.55, 0.6, 0.8, 1.0, 1.5] {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
                if Task.isCancelled { return }
                RestHold.shared.rest()
                if refresh() { good += 1 }
                if good == 2 { return }
            }
        }
    }
    // Read at rest; whether it could be.
    @discardableResult func refresh() -> Bool {
        #if canImport(UIKit)
        guard UIApplication.shared.applicationState == .active, PostureHold.shared.frozen == nil, !NavTransit.shared.inFlight, !PushTurn.shared.busy,
              let n = TopBar.navigation(), !n.isNavigationBarHidden, !n.navigationBar.isHidden else { return false }
        let r: CGRect?
        switch reading() {
        case .across(let f): r = f
        case .side: r = nil
        case .unsound:
            let f = n.navigationBar.convert(n.navigationBar.bounds, to: nil)
            note(String(format: "bar place not read: %.0f,%.0f %.0fx%.0f in %.0fx%.0f", f.minX, f.minY, f.width, f.height, Win.bounds.width, Win.bounds.height))
            return false
        }
        let k = Self.key(Win.bounds.size)
        looked.insert(k)
        let (news, wrong) = places.read(k, r)
        if news {
            UserDefaults.standard.set(r.map { "\($0.minX),\($0.minY),\($0.width),\($0.height)" } ?? "none", forKey: k)
            note("bar place \(k.dropFirst(10)): \(Self.said(r)) (read at rest)")
        }
        // Only a page told something else has them lay out again.
        if let wrong {
            tick += 1
            note("bar place moved: pages told \(Self.said(wrong)), now \(Self.said(r))")
        }
        return true
        #else
        return true
        #endif
    }
}

// MARK: - Windows 8's animation library

// Richard, 11-29: "rotation animations r not at all like good compare to windows 8". Where the app is Windows 8 (the hub
// and every page while the window is landscape: open flat, folded sideways) it moves by WinJS's own animation library,
// read from its source (winjs/winjs, release/3.0.0, src/js/WinJS/Animations.js, the library Windows 8.1 apps ran on),
// never by recalled values:
// - enterPage: from 100 px right (flipped for right-to-left), transform 1000 ms and opacity 0→1 170 ms, both
//   cubic-bezier(0.1, 0.9, 0.2, 1); elements 83 ms apart, at most 333 ms (staggerDelay(0, 83, 1, 333)).
// - enterContent: from 40 px right, transform 550 ms, opacity 170 ms, the same curve.
// - exitPage / exitContent: opacity to 0 in 117 ms, linear.
// - pointerDown: scale(0.975) in 167 ms on the curve; pointerUp: back in 167 ms.
// - crossFade: 167 ms linear each way. fadeIn 250 ms linear, fadeOut 167 ms linear.
// - showPanel / hidePanel: 364 px, 550 ms on the curve.
enum W8 {
    static let enterPageOffset: CGFloat = 100
    static let enterPageMove = 1.0, enterPageFade = 0.17
    // WinJS createPeekAnimation: a live tile's peek, 2000 ms on the decelerate curve.
    static let peek = 2.0
    static let enterContentOffset: CGFloat = 40
    static let enterContentMove = 0.55, enterContentFade = 0.17
    static let exitPage = 0.117
    static let crossFade = 0.167, fadeIn = 0.25, fadeOut = 0.167
    static let press = 0.167
    static let pressScale: CGFloat = 0.975
    static let panelOffset = CGFloat(SidePanel.offset), panel = SidePanel.time
    static func stagger(_ i: Int) -> Double { min(0.333, Double(max(0, i)) * 0.083) }
    static func decelerate(_ d: Double) -> Animation { .timingCurve(0.1, 0.9, 0.2, 1, duration: d) }
    #if canImport(UIKit)
    static var curve: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.1, 0.9, 0.2, 1) }
    #endif
    // Windows 8 while the window is landscape (open flat, folded sideways); WP7/Zune upright and folded.
    // While a fold or a turn holds the app in its old shape, by that shape: the window's own is not the one the page is drawn in
    // yet, and a page asked again then was laid out in a mixture of the two, for nothing.
    @MainActor static var on: Bool { let b = PostureHold.shared.window ?? Win.bounds.size; return b.width > b.height }
}

// WinJS pointerDown / pointerUp: what's pressed sinks to 97.5 % and comes back, 167 ms each on the decelerate curve.
struct W8Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { W8TiltBody(label: configuration.label, pressed: configuration.isPressed) }
}

// Windows 8 Start's press (F22, warden #37): the tile sinks to WinJS's 97.5 % in 167 ms, the one press Windows 8.1's own
// library gives (B6). Until run 185 it also tipped toward the finger (up to ~10 degrees at a corner, an angle with no source):
// tipped, the half that went away from him passed behind Start's ground in the same space and was not drawn, so every
// tile tapped open flat lost half of itself until the page left (run 185 review, second review O1 / first review O1, walk-hub-open 85.0,
// 137.67, 181.5). Nothing tips open flat now, here or in the picture PushTurn presses (pointerDown).
struct W8TiltPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { W8TiltBody(label: configuration.label, pressed: configuration.isPressed) }
}
// What Windows 8 can press on screen, weakly held: the smallest one under the finger is the one pressed. Told by the window's
// own touch watcher (TouchClock), so the press shows at the touch and not at the lift (a button in a scroll view learns it is
// pressed late, on a quick tap only as the finger leaves: open flat nothing was ever seen to answer, warden #37), with no
// recogniser per tile (run 118/121: one each cost the pans and crashed). 50 ms after the touch, as WinJS's list does
// (_ItemEventsHandler.js), so a swipe begun on a tile never tips it; a pan lets go at once.
@MainActor @Observable final class W8PressBox {
    // Its own, or the probe of the row it is the press of (W8TiltBody).
    @ObservationIgnored var box = FrameBox()
    var on = false
}
@MainActor enum W8Pressed {
    private static let boxes = NSHashTable<W8PressBox>.weakObjects()
    private static weak var down: W8PressBox?
    private static var serial = 0
    static func add(_ b: W8PressBox) { boxes.add(b) }
    private static func under(_ p: CGPoint) -> W8PressBox? {
        #if canImport(UIKit)
        return boxes.allObjects.compactMap { b -> (W8PressBox, CGFloat)? in
            guard let v = b.box.view, v.window != nil else { return nil }
            let f = b.box.frame; return f.width > 0 && f.contains(p) ? (b, f.width * f.height) : nil
        }.min { $0.1 < $1.1 }?.0
        #else
        return nil
        #endif
    }
    static func touch(_ p: CGPoint) {
        serial += 1
        let id = serial
        guard W8.on else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            MainActor.assumeIsolated {
                guard id == serial, !PushTurn.shared.busy, let b = under(p) else { return }
                down = b; b.on = true
            }
        }
    }
    static func letGo() { serial += 1; if let d = down { d.on = false; down = nil } }
    // The pressed thing's frame, for the press drawn in the render server at the tap (PushTurn).
    static func frame(at p: CGPoint) -> CGRect? {
        guard Date().timeIntervalSince(TouchClock.shared.lastTouch) < 2 else { return nil }
        return under(p)?.box.frame
    }
}
struct W8TiltBody<L: View>: View {
    let label: L
    let pressed: Bool
    @State private var press = W8PressBox()
    @Environment(\.accessibilityReduceMotion) private var still
    // A row that opens a page has its probe on this same label, under this same scale (Opens): read here, not doubled.
    @Environment(\.rowBox) private var given
    var body: some View {
        let down = pressed || press.on
        let on = down && !still
        label
            .background { if given == nil { FrameProbe(box: press.box).allowsHitTesting(false).accessibilityHidden(true) } }
            .onAppear { if let given { press.box = given }; W8Pressed.add(press) }
            // Only the scale, and only it animated (scoped: nothing else of the label rides this animation).
            .animation(W8.decelerate(W8.press)) { $0.scaleEffect(on ? W8.pressScale : 1) }
            // Reduce Motion: nothing sinks; it dims a little while it is held, so a press is still answered.
            .opacity(down && still ? 0.6 : 1)
    }
}

// MARK: - Quiet while a page turns

// Off from a tap until the page has turned in (run 101 gate: the upright push hung 1.65 s after the page was ready, the
// turn-in froze half-way and snapped, the folded turn-out stopped at 15°: all of it the new page's later work on the main
// thread while it turned: its lists below the fold, Last.fm's figures, the pivot's other pages). While it's off a page
// draws only what its turn shows; the rest waits for it (AfterTurn, afterPush, the Pager's builds, Later).
@MainActor @Observable final class TurnState {
    static let shared = TurnState()
    private(set) var quiet = true
    @ObservationIgnored private var serial = 0
    // The same, unobserved (read while a view is made, so its parent isn't made again when a turn begins or lands), and
    // when it last became quiet: a page's figures enter (Enters) once it has landed, as one staggered motion.
    @ObservationIgnored private(set) var quietNow = true
    @ObservationIgnored private(set) var quietAt: CFTimeInterval = 0
    // The page in front has begun to come in (run 174 review, #34: its figures waited for the landing, so every page turned
    // in as a title alone and filled 0.5 s later; folded they cut in on one frame). Its figures enter with the turn-in,
    // from when it begins (`arrivingAt`, a media time that may be a moment ahead), staggered as WP7's feathered list.
    private(set) var arriving = false
    @ObservationIgnored private(set) var arrivingAt: CFTimeInterval = 0
    // The page being opened comes as one (continuum, folded and upright: WinJS continuumForwardIn grows the page from half
    // its size, and nothing in it moves by itself). None of its parts turns in on its own (Enters). They are still not
    // drawn in its first frame, as WinJS's are: that frame is what the page waits for, and with every figure in it the
    // page was ready about 0.28 s later (run 176, tap-artist-portrait: first tap to motion 755 ms against 471), which his
    // "it's just not fast enough" does not allow. They fade in where they stand as the page grows (FeatherIn.plain).
    // Set by PushTurn at the tap, before the page is built; over at the next turn.
    @ObservationIgnored private(set) var whole = false
    func comesWhole() { whole = true }
    // Its parts are simply there, no fade of their own: the page they are in is unseen and fades in with all of them (PushTurn.second).
    @ObservationIgnored private(set) var atOnce = false
    func comesAtOnce() { atOnce = true }
    // The page being opened is not on the screen yet: what changes in it simply changes.
    var unseen: Bool { atOnce && !quietNow }
    // The page being opened will grow from half its size over its own ground, laid full size under it at the tap: until it
    // has landed the page does not draw that ground itself (PageGround), or a half-size copy of the picture would grow
    // inside the picture. Observed by the grounds alone.
    private(set) var grows = false
    func groundLaid() { if !grows { grows = true } }
    func grown() { if grows { grows = false } }
    // Quiet for a while (0.45 s): what a page holds back below its fold (AfterTurn) is built only now, after its figures'
    // entrance has played, so that build never lands on the entrance's frames.
    private(set) var calm = true
    func busy() { serial += 1; quietNow = false; whole = false; atOnce = false; if grows { grows = false }; if quiet { quiet = false }; if arriving { arriving = false }; if calm { calm = false } }
    func arrive(at t: CFTimeInterval) { arrivingAt = t; if !arriving { arriving = true } }
    // Quiet again once this long has passed (the turn's own remaining time), unless another turn began meanwhile.
    // Which turn is under way: a landing asked for later speaks only for the turn it belongs to (TurnQuiet).
    var turn: Int { serial }
    func quiet(after s: Double) {
        let id = serial
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { [weak self] in
            // Inside an animation (WinJS fadeIn, 250 ms linear), so what waited fades in rather than cutting in (run 103 gate).
            // Not inside an animation: that made every change in the same update animate, and a whole page dimmed and came
            // back as its lists arrived (run 105, tap-artist-portrait 25.60-25.80 s). AfterTurn's own transition fades in what
            // waited.
            MainActor.assumeIsolated {
                if let self, TurnQuiet.speaks(for: id, now: self.serial), !self.quiet { self.quietNow = true; self.quietAt = CACurrentMediaTime(); self.quiet = true }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                MainActor.assumeIsolated {
                    if let self, self.serial == id, self.quiet, !self.calm { self.calm = true }
                    #if canImport(UIKit)
                    UnderPage.settle()
                    if let self, self.serial == id { PushTurn.shared.prepareStanding() }
                    #endif
                }
            }
        }
    }
    // Whoever listens for a turn is asked once, at rest, with nothing changed: the first turn after a launch found them all
    // unasked, and drew the page being left again under the first tap (run 258, tap-twice-portrait: the ground under it 266 ms
    // after the first motion, 53 at the second tap).
    func rehearse() {
        guard quiet, quietNow, calm else { return }
        #if canImport(UIKit)
        PushTurn.shared.standIfNone()
        #endif
        quiet = false; quiet = true
        calm = false; calm = true
    }
    // Waits until no page is turning (polled: callers are a page's tasks, never a frame).
    static func settled() async { while !(await MainActor.run { TurnState.shared.quiet }) { try? await Task.sleep(nanoseconds: 50_000_000) } }
}
// An answer, once it is in (PushTurn.soon). Set off the main thread: that thread is making the page meanwhile, and an answer that had
// to wait for it was not in when it was looked for (run 281: "not in 1203 ms after the lift", the page built at 1085).
private final class Said<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var said: T?
    var v: T? { get { lock.withLock { said } } set { lock.withLock { said = newValue } } }
}
// What a page doesn't need for its turn-in, drawn once the turn has landed (and kept from then on).
struct AfterTurn<C: View>: View {
    @ViewBuilder let content: () -> C
    @State private var seen = false
    var body: some View {
        let on = seen || TurnState.shared.calm
        Group { if on { content().transition(.opacity.animation(.linear(duration: W8.fadeIn))) } }
            .onChange(of: on, initial: true) { _, v in if v, !seen { seen = true } }
    }
}

// What a page being opened leaves out of its first frame and builds the moment it has begun to come in (TurnState.arriving):
// the turn then waits for the title and the head alone, so it starts on time from the tap whatever the page still lacks
// (run 217: 519-704 ms from a row's tap to the page, 445-519 ms of it the main thread building the whole page behind a name
// that stood alone). Made at rest (posed, warmed off screen, come back to) it is simply there. Its parts enter as every
// late part does (Enters); what has no entrance of its own fades in (WinJS's 167 ms).
@MainActor final class TurnLatch {
    private var seen: Bool
    // Whether what it lets in fades in by itself: not in a page that is still unseen.
    private(set) var fades = true
    init() { seen = TurnState.shared.quietNow }
    // Read while the page is made: once open it stays open, and no later turn is listened to.
    func open() -> Bool {
        if !seen, TurnState.shared.arriving || TurnState.shared.quiet { seen = true; fades = !TurnState.shared.atOnce }
        return seen
    }
}
struct WithTurn<C: View>: View {
    @ViewBuilder let content: () -> C
    @State private var latch = TurnLatch()
    var body: some View {
        if latch.open() { content().transition(latch.fades ? .opacity.animation(.linear(duration: W8.fadeIn)) : .identity) }
    }
}

// Windows Phone 8's feathered turnstile in, one item of it (the toolkit's TurnstileFeatherEffect.cs, forward in): from -80
// degrees to flat in 350 ms on ExponentialEase(6) out, each item 40 ms after the one before it, unseen until its own turn
// begins, all about an axis a fifth of the item's width to the left of it (CenterOfRotationX -0.2). The page's ground stays
// where it is. (Not carried over: the toolkit also turns every item about the screen's vertical centre; here each about its own.)
struct FeatherIn: ViewModifier {
    let on: Bool
    var delay: Double = 0
    // In a page that comes as one (TurnState.whole): no turn of its own; it fades in where it stands (167 ms, a straight
    // line: WinJS's fade; no source has parts coming into a continuum page, whose content WinJS has from the start).
    var plain = false
    // No fade either (TurnState.atOnce).
    var instant = false
    @Environment(\.accessibilityReduceMotion) private var still
    static let step = Z.featherIn
    func body(content: Content) -> some View {
        let flat = on || still || plain
        content
            .animation(on && !still && !plain ? Z.easeOut(0.35).delay(delay) : nil) {
                $0.rotation3DEffect(.degrees(flat ? 0 : -80), axis: (x: 0, y: 1, z: 0), anchor: UnitPoint(x: -0.2, y: 0.5), perspective: flat ? 0 : 0.55)
            }
            .animation(on && !instant ? .linear(duration: still ? W8.crossFade : plain ? W8.fadeIn : 0.01).delay(still ? 0 : delay) : nil) { $0.opacity(on ? 1 : Enters.hiddenAlpha) }
    }
}

// What comes after its page is already on screen (run 172 review item 9 and P2: Charts stood as a bare header 0.8 s, then its
// figures and ten rows cut in on one frame). Made while the thing that brought it is new (`until`), each part comes in as the
// feathered list does (FeatherIn, 40 ms apart); open flat as WinJS's enterContent (from 40 px right in 550 ms, faded in over
// 170 ms, all together); made later (scrolled to, turned to) it is simply there. Decided once, when the part is first made.
// A part taking a ghost's place (rise 0: Charts' rows over its ghost ranks, run 174 review #90) fades in where it stands
// (WinJS fadeIn, 250 ms linear), so the ghost's fade-out and its fade-in cross and nothing moves.
struct ArrivesLate: ViewModifier {
    let index: Int
    var rise: CGFloat = 28
    @State private var entering: Bool
    @State private var shown = false
    // The posture it is made in, kept, so its structure never changes under it.
    @State private var w8 = W8.on
    @Environment(\.accessibilityReduceMotion) private var still
    init(until: Date, index: Int, rise: CGFloat = 28) { self.index = index; self.rise = rise; _entering = State(initialValue: Date() < until) }
    @ViewBuilder func body(content: Content) -> some View {
        let on = !entering || shown
        Group {
            if rise == 0 || still {
                content.entranceLayer().animation(on ? .linear(duration: still ? W8.crossFade : W8.fadeIn) : nil) { $0.opacity(on ? 1 : Enters.hiddenAlpha) }
            } else if w8 {
                content.entranceLayer()
                    .animation(on ? W8.decelerate(W8.enterContentMove) : nil) { $0.offset(x: on ? 0 : W8.enterContentOffset) }
                    .animation(on ? W8.decelerate(W8.enterContentFade) : nil) { $0.opacity(on ? 1 : Enters.hiddenAlpha) }
            } else {
                // (A list that comes after its page is at rest turned in part by part, a second turnstile after the page's
                // own: it fades in where it stands.)
                content.entranceLayer().modifier(FeatherIn(on: on, delay: 0, plain: true))
            }
        }
        .onAppear { if entering, !shown { shown = true } }
    }
}

// One entrance for a page's figures (run 173 review, #34/#90: folded the artist page landed with its title and six faint
// labels and no figures for 0.5 s, then every figure cut in; Charts stood as a bare header). Windows Phone 8's feathered
// turnstile (FeatherIn): a figure and its label are one part, hidden (its place kept) until both the page is coming in and its
// value is known; then it turns in, 40 ms after the part before it. Open flat the page itself slides in (PushTurn, WinJS
// enterPage), and its parts come up 83 ms apart, 333 ms at most, over 170 ms. A value that comes later joins the entrance from
// wherever it has got to, never cut in. A part made long after its page
// landed (scrolled to, a lazy row) is simply there; so is one drawn off screen (warm) or with Reduce Motion.
struct Enters: ViewModifier {
    let index: Int
    let ready: Bool
    @State private var shown: Bool
    @State private var delay: Double = 0
    // Part of a page that comes as one (continuum): never turned in by itself, faded in as the page grows.
    @State private var plain: Bool
    @State private var instant = false
    @State private var w8 = W8.on
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.offscreen) private var offscreen
    // In a hub's section open flat: the section's place, so its parts come in together (pages, run 185 O5).
    @Environment(\.w8SectionOrder) private var section
    init(index: Int, ready: Bool) {
        self.index = index; self.ready = ready
        let t = TurnState.shared
        _shown = State(initialValue: ready && t.quietNow && CACurrentMediaTime() - t.quietAt > Self.window)
        _plain = State(initialValue: t.whole && !t.quietNow)
    }
    // How long after a page lands its parts still enter (rather than simply being there).
    static let window = 1.5
    // A hidden part is all but transparent, never 0 (run 175 review, #26/#34 upright: the page froze 0.1 s in its grow-in and
    // the tide and songs cut in whole). SwiftUI leaves a fully transparent view out of what it draws, so every figure's text
    // was rasterised for the first time in the frame its entrance began (stall 384 ms in CABackingStoreUpdate under the
    // commit, tap-artist-portrait t 14.67), and a SwiftUI entrance runs on the main thread: the stall ate it. At 0.001 the
    // parts are drawn with the page's first frame, before the turn-in, and the entrance only changes their opacity.
    // Run 176 (lastfm 8bee247) undid it: drawn in the first frame, the hidden parts made the page's first commit the costly
    // one. tap-artist-portrait: the page turned in as an empty box of its ground (film 27.80-28.10) while the main thread
    // spent 17.22-17.9 s in CA layout_and_display (CABackingStoreUpdate, RBLayer display waiting on its workers), and every
    // figure, the tide and the songs came in one frame at 28.20 (their stagger had run out inside the stall); first tap to
    // motion 755 ms against 471, Start -> now playing 1276 against 1027. Hidden is 0 again (SwiftUI leaves it out of the
    // first frame); `entersAlpha` (a launch argument) keeps the 176 value reachable for the probe's comparison.
    static let hiddenAlpha: Double = UserDefaults.standard.object(forKey: "entersAlpha") != nil ? UserDefaults.standard.double(forKey: "entersAlpha") : 0
    // How an entering part is drawn (probe 177's comparison, launch argument `entersIsolate`): 0 in the page's own drawing,
    // 1 its own offscreen layer (drawingGroup), 2 a compositing group. A part in the page's shared drawing makes every frame
    // of its rise and fade redraw that drawing on the main thread (the 650 ms of RBLayer display above).
    static let isolate: Int = UserDefaults.standard.integer(forKey: "entersIsolate")
    func body(content: Content) -> some View {
        let t = TurnState.shared
        // In once the page is coming in (its turn-in, or its growing, has begun) or has landed. A part that is in listens no
        // more: every figure of every page in the stack was asked for its body again at each step of each later turn (four a
        // turn), in the very moment the next page is being built.
        let open = shown || t.quiet || t.arriving
        let on = shown || offscreen || (still && ready && open)
        Group {
            if w8 {
                content.entranceLayer().animation(on ? W8.decelerate(W8.enterPageFade).delay(delay) : nil) { $0.opacity(on ? 1 : Self.hiddenAlpha) }
            } else {
                content.entranceLayer().modifier(FeatherIn(on: on, delay: delay, plain: plain, instant: instant))
            }
        }
            .onAppear { decide(open) }
            .onChange(of: ready) { _, _ in decide(open) }
            .onChange(of: open) { _, o in decide(o) }
    }
    private func decide(_ open: Bool) {
        guard !shown, ready, open else { return }
        let t = TurnState.shared
        let now = CACurrentMediaTime()
        // In a page that comes as one and is still growing: no turn, a fade where it stands, 40 ms after the part before it
        // and none begun later than the grow's end (350 ms: eight steps).
        // Folded and upright a page has one entrance, its own (the turn about its edge, or its growing from the row): its
        // parts take no turn of their own inside it, one after another, as they did (Windows Phone
        // turned the page or feathered its parts, never both). They are there
        // with the page, faded in where they stand as it comes; one whose value comes after the page has landed fades in
        // the same way (250 ms, a straight line).
        if !w8 {
            plain = true
            if t.atOnce, !t.quietNow { instant = true }
            delay = t.quietNow ? 0 : max(0, t.arrivingAt - now) + 0.02
            shown = true
            return
        }
        if plain { plain = false }
        // 40 ms apart, whatever the part (figures, the tide, the songs), as the feathered list; open flat enterPage's 83 ms.
        let i = max(0, index)
        let stagger = w8 ? W8.stagger(section >= 0 ? section : i) : Double(min(i, 16)) * FeatherIn.step
        if !t.quietNow {
            // Coming in now: with the turn-in, from its first frame.
            delay = max(0, t.arrivingAt - now) + 0.02 + stagger
        } else {
            let since = now - t.quietAt
            // Landed just now: the staggered entrance; later: only among the parts that came with it.
            delay = since < 0.4 ? stagger : Double(i % 4) * (w8 ? 0.083 : FeatherIn.step)
        }
        shown = true
    }
}
extension View {
    func enters(_ index: Int, ready: Bool = true) -> some View { modifier(Enters(index: index, ready: ready)) }
    // Fixed for the process (a launch argument), so a part's structure never changes under it.
    @ViewBuilder func entranceLayer() -> some View {
        switch Enters.isolate {
        case 1: drawingGroup()
        case 2: compositingGroup()
        default: self
        }
    }
}
private struct EntranceIndexKey: EnvironmentKey { static let defaultValue = 0 }
extension EnvironmentValues {
    // Where a part stands in its page's entrance (a figure grid's cells count on from it).
    var entranceIndex: Int { get { self[EntranceIndexKey.self] } set { self[EntranceIndexKey.self] = newValue } }
}

// MARK: - The turnstile between pages

// WP7's turnstile as one motion of the render server's (audit items 9-11). The push was a cut to black, ~0.45 s of black and
// a single frame of the turn-in (home-tap 39.0-39.7 s): the turn-out ran in SwiftUI on the main thread, which the new hub's
// first build stalled, and the turn-in began after the stall. Now:
// - the screen as it is (a snapshot, no redraw) turns out about its left edge in Core Animation, 0 to 50 degrees, 0.25 s,
//   WP7's exponential ease in [S4], committed before the push, so it plays through the push's stall;
// - the page is pushed at once under a black shade, without the system's slide;
// - the page turns in, -80 degrees to flat, 0.35 s exponential ease out, on its own layer, once its first frames are on
//   screen on time (and a detail page has laid out its own figures, or 0.35 s at most), never sooner than 0.2 s;
// - Back is the backward turnstile: out 0 to -80 degrees, in 50 to flat [S4]. The edge swipe stays the system's slide.
@MainActor final class PushTurn: NSObject {
    static let shared = PushTurn()
    static var on: Bool {
        #if canImport(UIKit)
        return UserDefaults.standard.string(forKey: "pushTurn") != "NO"
        #else
        return false
        #endif
    }
    private(set) var busy = false
    nonisolated static let outTime = 0.25
    nonisolated static let inTime = 0.35
    #if canImport(UIKit)
    private var cover: UIView?
    private var shade: UIView?
    private var link: CADisplayLink?
    private weak var before: UIViewController?
    private var started: CFTimeInterval = 0
    // When the tap reached run() and the main thread's CPU time then (ThreadCPU): the log's "moves at" gains the main
    // thread's CPU from the tap to the turn and the time the tap's pictures took before `started`.
    private var entered: CFTimeInterval = 0
    private var enteredCPU: Double = 0
    private var enteredHost: (idle: Double, total: Double) = (0, 0)
    // Pushes made in this launch (the films' first vs later visit, run 179 review #33c).
    private var visits = 0
    private var inFrom: CGFloat = -80
    private var waits = false
    private var readyAt: CFTimeInterval?
    private weak var found: UIViewController?
    private var foundAt: CFTimeInterval = 0
    private var lastTick: CFTimeInterval = 0, onTime = 0
    private var label = ""
    private var moved: CFTimeInterval = 0
    private var outAngle: CGFloat = 50
    // This move is Windows 8's (exitPage, then enterPage), not WP7's turnstile.
    private var w8 = false
    // The row tapped, set by Opens just before it opens and used once: what sinks open flat. And its name, where the row says
    // it (fliesName): folded and upright it flies to the page's title (continuum, LFMFlight.swift). A cover with no name on it
    // has none to fly: its page comes by the plain turnstile, as WP's tiles do.
    var continuumName: NameFlight.Source?
    var continuumFrom: CGRect? { didSet { continuumAt = CACurrentMediaTime() } }
    private var continuumAt: CFTimeInterval = 0
    private var flight: NameFlight?
    // The rows that opened the pages now above them by continuum (how deep the stack was when each was tapped), and the one
    // this Back goes back to: Back from such a page is continuum's too (run(), turn()).
    private var opened: [(depth: Int, row: NameFlight.Source)] = []
    private var backRow: NameFlight.Source?
    // When the turn-out began, if it began at the tap (WP7 folded and upright, not continuum).
    private var outAt: CFTimeInterval?
    // Where a page's title lies in the window, by window size: learnt from each page opened and from the pages drawn off
    // screen (OffscreenWarm), so continuum can fly the name to it at the tap, before the page is built.
    // Kept between launches, by build (a new build may set its titles elsewhere): the first row tapped after every launch
    // found no place known and its name stood in its row until the page was built ("name waits for its title", run 217,
    // tap-artist 15.4, back-swipe-slow 13.9: 519 and 704 ms with nothing moving).
    static var titleGuess: [String: CGRect] = keptTitles() { didSet { if titleGuess != oldValue { keepTitles() } } }
    // Until a page has been opened at this size: with the bar across the top the title starts right under Back's row, whatever the
    // page. (Read from a page drawn off screen it was 50 points low: the first title of all came to rest there, stood a third of a
    // second and jumped up; run 260, tap-artist-portrait 31.51 to 31.54.)
    static func titleUnderBar(in win: UIWindow) -> CGRect? {
        guard !W8.on, TopBar.across() != nil else { return nil }
        let y = TopBar.caps(top: win.safeAreaInsets.top, height: PageCaps.height, pushed: true).y + PageCaps.height
        return CGRect(x: win.safeAreaInsets.left, y: y, width: win.bounds.width, height: 0)
    }
    private static let titlesKey = "titlePlace." + (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0")
    private static func keptTitles() -> [String: CGRect] {
        (UserDefaults.standard.dictionary(forKey: titlesKey) as? [String: String] ?? [:]).mapValues { NSCoder.cgRect(for: $0) }.filter { $0.value.width > 1 && $0.value.height > 1 }
    }
    private static func keepTitles() { UserDefaults.standard.set(titleGuess.mapValues { NSCoder.string(for: $0) }, forKey: titlesKey) }
    static func sizeKey(_ s: CGSize) -> String { "\(Int(s.width))x\(Int(s.height))" }
    // When the W8 exitPage begun at the tap is over.
    private var exitEnds: CFTimeInterval = 0
    // How soon after the tap the screen first changes (seconds), for the log.
    private var firstMotion: CFTimeInterval?
    // WP7's dark moment between the turn-out and the turn-in (study: ~0.15 s measured; the audit's budget ≤ 0.15 s).
    // Run 100 measured 0.18-0.2 s of black with 0.1 here: the turn-out's ease-in fade leaves the still all but gone for its
    // last ~0.1 s, so that tail is already the dark moment; 0.03 more brings it to ~0.13 s, WP7's measured ~0.15.
    nonisolated static let dark = 0.03
    // How long after the finger left a turn may still wait for its page's frames to come on time (tick()); own.
    nonisolated static let cap = 0.25

    // `ground`: the ground of the page that opens, when it is known at the tap (a detail page's: PageGround from the row's own
    // cover). It lies under the leaving page from the tap on, so what the turn-out uncovers is the new page's ground and never
    // black (run 185 review, finding 2: the name alone on black for 0.30-0.40 s; his 12-02 ruling allows 0.15 s).
    // `front`: the cover in front on that page, and whether the page is a song's (CoverAhead).
    func forward(_ what: String, waitsForPage: Bool = false, ground: (() -> AnyView)? = nil, front: (ref: ArtRef, song: Bool)? = nil, _ move: @escaping () -> Void) {
        self.front = front
        run(what, out: 50, in: -80, waits: waitsForPage, ground: ground, move)
    }
    private var front: (ref: ArtRef, song: Bool)?
    // The cover that came with the title, while it is on the glass.
    private var ahead: UIView?
    // What the page in front stands on, ready in the window and unseen (prepareStanding): the new page's ground fades in over it at
    // a tap. Uncovered at once it was one colour cut to another as the page he tapped went (run 271, tap-twice 42.05 to 42.08).
    var groundHere: (() -> (() -> AnyView)?)?
    private var standing: UIViewController?
    // The new ground's fade over it. No source (Windows Phone's pages all stand on one ground): own.
    nonisolated static let groundTime = 0.28
    private var groundAt: CFTimeInterval = 0
    func prepareStanding() {
        guard Self.on, !W8.on, !busy, cover == nil, UIApplication.shared.applicationState == .active,
              let win = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
        standing?.view.removeFromSuperview(); standing = nil
        guard let ground = groundHere?() else { return }
        let h = UIHostingController(rootView: ground())
        h.safeAreaRegions = []
        h.view.frame = win.bounds
        h.view.backgroundColor = .black
        h.view.isUserInteractionEnabled = false
        h.view.accessibilityElementsHidden = true
        h.view.isHidden = true
        win.insertSubview(h.view, at: 0)
        standing = h
    }
    // At rest with none ready (the first page after a launch, or after the app was away): the first tap's ground cut in at once (run 272,
    // tap-artist 31.78 to 31.80).
    func standIfNone() { if standing == nil { prepareStanding() } }
    private func fadeGround() {
        guard let l = groundHost?.view.layer, groundAt > 0, CACurrentMediaTime() < groundAt + Self.groundTime else { return }
        let o = CABasicAnimation(keyPath: "opacity")
        o.fromValue = 0; o.toValue = 1
        o.beginTime = groundAt; o.duration = Self.groundTime; o.fillMode = .backwards
        // As one: its black, its picture and its wash each faded by themselves let the picture through the wash, and the ground came up
        // a third too light and dropped back (run 272, tap-twice 77.75 to 77.95).
        // (Asked of the layer alone it was not kept: SwiftUI's own layout after it put it back; run 276, 23.64 and 76.36. As one picture.)
        l.allowsGroupOpacity = true
        l.rasterizationScale = groundHost?.view.window?.screen.scale ?? 3
        l.shouldRasterize = true
        l.add(o, forKey: "groundIn")
        DispatchQueue.main.asyncAfter(deadline: .now() + groundAt + Self.groundTime + 0.05 - CACurrentMediaTime()) { l.shouldRasterize = false }
    }
    // The pages he left by a tap, as they stood, the deepest last: Back shows that picture at once and puts the page itself in its
    // place when it is drawn (the system lays out and draws a page again whole when it comes back into the window: 0.6 to 1.1 s of
    // bare ground, run 271, tap-twice 58.20 to 59.30). The render server's own pictures, nothing of them in the app's memory; the
    // last two, and none once the app has been away or the window has another size.
    private struct Left { let depth: Int; let size: CGSize; let picture: UIView; let frame: CGRect }
    private var lefts: [Left] = []
    private var shown: (picture: UIView, rests: CFTimeInterval, named: Bool)?
    private var hears = false
    private func keep(_ picture: UIView, depth: Int, frame: CGRect, in win: UIWindow) {
        if !hears {
            hears = true
            NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { PushTurn.shared.lefts = []; PushTurn.shared.keysDown(); PushTurn.shared.standing?.view.removeFromSuperview(); PushTurn.shared.standing = nil }
            }
            NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { MainActor.assumeIsolated { PushTurn.shared.standIfNone() } }
            }
        }
        lefts.append(Left(depth: depth, size: win.bounds.size, picture: picture, frame: frame))
        if lefts.count > 2 { lefts.removeFirst(lefts.count - 2) }
    }
    // The rest of a page whose name and cover came before it, as one piece: made whole while it is unseen, then faded in together
    // (the caption, the figures, the tide, the songs and the small label came one after another over 0.9 s: run 271, tap-twice
    // 42.38 to 42.95). Asked at every frame until two have come on time after the page's parts were told to be there.
    private var second: (go: (_ faded: Bool) -> Void, link: CADisplayLink, tells: Bool)?
    // No source: own.
    nonisolated static let figuresWait = 0.6
    private var secondAt: (first: CFTimeInterval, last: CFTimeInterval) = (0, 0), secondTicks = 0, secondOnTime = 0, secondTick: CFTimeInterval = 0
    nonisolated static let secondTime = 0.18
    private func whenDrawn(from first: CFTimeInterval, by last: CFTimeInterval, tells: Bool, _ go: @escaping (_ faded: Bool) -> Void) {
        secondAt = (first, last); secondTicks = 0; secondOnTime = 0; secondTick = CACurrentMediaTime()
        let l = CADisplayLink(target: self, selector: #selector(secondLook(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        second = (go, l, tells)
    }
    @objc private func secondLook(_ l: CADisplayLink) {
        let now = CACurrentMediaTime(), period = max(l.targetTimestamp - l.timestamp, 1.0 / 120)
        secondOnTime = now - secondTick < period * 1.6 ? secondOnTime + 1 : 0
        secondTick = now; secondTicks += 1
        // Its figures not read yet: the rest waits for them a moment longer, or it came in two pieces, the caption and then the figures
        // (run 272, type-search 285.90 and 287.10).
        if readyAt == nil, second?.tells == true, now < secondAt.last + Self.figuresWait { return }
        if now >= secondAt.last + (second?.tells == true ? Self.figuresWait : 0) || (now >= secondAt.first && secondTicks >= 3 && secondOnTime >= 2) { secondNow(faded: true) }
    }
    private func secondNow(faded: Bool) {
        guard let s = second else { return }
        second = nil
        s.link.invalidate()
        uncoverKeys()
        s.go(faded)
    }
    // `ground` on Back: the ground of the page he goes back to. Upright, what the leaving page uncovered was pure black for 0.3 to 0.4 s
    // while that page was laid out (run 207, tap-twice-portrait 59.8-60.1).
    func back(ground: (() -> AnyView)? = nil, _ move: @escaping () -> Void) { run("back", out: -80, in: 50, waits: false, ground: ground, move) }
    // What Last.fm says of a page being opened comes with the page if it is in within this long of the lift; the rest of the page waits for
    // it that long and no longer (figuresWait). Set after the page had come, each answer was a change of its own: the figures, then the
    // listeners, then the songs (run 277, tap-artist and tap-album). Nil: not in by then, or nothing is being opened. No source: own.
    nonisolated static let together = 0.5
    func soon<T: Sendable>(_ t: Task<T, Never>) async -> T? {
        guard busy || second != nil else { return nil }
        let b = Said<T>(), until = liftedAt + Self.together
        Task.detached(priority: .userInitiated) { b.v = await t.value }
        // (Looked at once more after the time is up: the page's own making may have taken all of it.)
        repeat { try? await Task.sleep(nanoseconds: 6_000_000) } while b.v == nil && CACurrentMediaTime() < until && !Task.isCancelled
        HitchLog.shared.note(String(format: "page's Last.fm %@ %.0f ms after the lift", b.v == nil ? "not in" : "in", (CACurrentMediaTime() - liftedAt) * 1000))
        return b.v
    }
    // A detail page has its own figures laid out: it may turn in.
    func pageReady() {
        guard busy || second != nil, readyAt == nil else { return }
        readyAt = CACurrentMediaTime()
        // Its figures are drawn before it is shown.
        secondTicks = 0; secondOnTime = 0
    }

    // The keyboard stands over every window and leaves by its own slide, begun only when the system has let it go: a third of a second after
    // the tap it still stood over the page he had opened (run 277, type-search). The new page's ground, in the keyboard's own
    // place and above it, fades in with the rest of that ground; it is taken away when the keyboard is down, or as the rest of the page
    // comes. Never touched and never the window that is typed in. No source: own.
    private var overKeys: UIWindow?, overHost: UIViewController?
    private func coverKeys(_ ground: () -> AnyView, _ keys: CGRect, in win: UIWindow) {
        keysDown()
        guard let scene = win.windowScene else { return }
        let f = win.convert(keys, from: win.screen.coordinateSpace).intersection(win.bounds)
        guard f.width > 40, f.height > 40, f.minY > 40 else { return }
        let w = UIWindow(windowScene: scene)
        w.frame = f
        w.windowLevel = UIWindow.Level(rawValue: 10_000_001)
        w.isUserInteractionEnabled = false
        w.accessibilityElementsHidden = true
        w.clipsToBounds = true
        w.backgroundColor = .black
        let host = UIHostingController(rootView: ground())
        host.safeAreaRegions = []
        host.view.backgroundColor = .black
        host.view.frame = CGRect(x: -f.minX, y: -f.minY, width: win.bounds.width, height: win.bounds.height)
        w.addSubview(host.view)
        w.isHidden = false
        host.view.layoutIfNeeded()
        let o = CABasicAnimation(keyPath: "opacity"), at = CACurrentMediaTime(), ends = groundAt > 0 ? groundAt + Self.groundTime : at + Continuum.nameOut
        o.fromValue = 0; o.toValue = 1; o.beginTime = at; o.duration = max(0.08, ends - at); o.fillMode = .backwards
        w.layer.allowsGroupOpacity = true
        w.layer.add(o, forKey: "overKeys")
        overKeys = w; overHost = host
        CATransaction.flush()
        HitchLog.shared.note(String(format: "keyboard under the new ground from %.0f ms after the lift", (CACurrentMediaTime() - liftedAt) * 1000))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self, weak w] in if let w, self?.overKeys === w { self?.uncoverKeys() } }
    }
    func keysDown() { overKeys?.isHidden = true; overKeys = nil; overHost = nil }
    private func uncoverKeys() {
        guard let w = overKeys, let host = overHost else { return }
        overKeys = nil; overHost = nil
        UIView.animate(withDuration: Self.secondTime, delay: 0, options: .curveLinear, animations: { w.alpha = 0 }) { _ in w.isHidden = true; _ = host }
    }

    // The new page's ground under the leaving one (see forward), and when the finger left the glass (the touch's own stamp).
    private var groundHost: UIViewController?
    private var liftedAt: CFTimeInterval = 0

    private func run(_ what: String, out: CGFloat, in angle: CGFloat, waits: Bool, ground given: (() -> AnyView)?, _ move: @escaping () -> Void) {
        // Open flat a hub comes over black, as Windows 8's own did (run 179 review #38); its ground is for the phone's turn.
        let ground = what == "hub" && W8.on ? nil : given
        let front = self.front
        self.front = nil; ahead = nil
        let enteredAt = CACurrentMediaTime(), enteredAtCPU = ThreadCPU.ms()
        // The lift that made this tap, if it is the one just seen (else the tap came from code: measured from here).
        liftedAt = TouchClock.shared.liftedAt.flatMap { enteredAt - $0 < 0.5 && enteredAt >= $0 ? $0 : nil } ?? enteredAt
        let name = enteredAt - continuumAt < 0.5 ? continuumName : nil
        continuumName = nil
        if UIAccessibility.isReduceMotionEnabled { crossFade(move); return }
        guard Self.on, !busy,
              let win = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first,
              let nav = TopBar.navigation() else { move(); return }
        // The screen as it is, as the render server's own snapshot (run 104: drawn on the main thread at 3x it cost 735 ms
        // open upright on CI at the tap; the sliver of runs 93-95 was the 3D matrix's interpolation, not the snapshot, which
        // stays as taken after the push).
        // With the strip's Back showing, the page alone, not the window: Back stays where it is through the move (it is the
        // bar's, above the still), and a window picture turned a second Back out with the page (run 174 review: the Back
        // circle drawn twice while the folded page turned out, tap-artist 30.70-30.75).
        let barUp = nav.view.window === win && !nav.navigationBar.isHidden
        let pageView = barUp ? nav.topViewController?.view : nil
        // (Whatever of the last turn still waits to be shown is there now, so the picture taken here has it.)
        secondNow(faded: false)
        guard let snapshot = (pageView ?? win).snapshotView(afterScreenUpdates: false) else { move(); return }
        let sliver = what == "page" && !W8.on ? name.flatMap { NameFlight.sliver($0, in: win) } : nil
        busy = true
        label = what
        // The still hangs from its left edge inside a box that carries the perspective, so its turn is one number (the
        // angle about that edge) and never a whole 3D matrix interpolated: the 0→50° matrix collapsed to an edge-on sliver
        // from its first frame (runs 98, 99: home-tap 23.63-23.77 s), while −80→0° on the page looked right.
        let box = UIView(frame: win.bounds)
        box.isUserInteractionEnabled = true
        var persp = CATransform3DIdentity
        persp.m34 = -1 / (win.bounds.width * 2.2)
        box.layer.sublayerTransform = persp
        // WP's feathered turnstile (fable-audit-1209 fix 9): the screen leaves in bands, top first, each 50 ms after the one
        // above it (Z.feather), every band hinged at the screen's left edge. W8 fades the whole still (one band).
        // (Continuum's page leaves as one too: WinJS grows the whole page to 1.1.)
        // Back from a page a row's name opened (folded and upright) is continuum's way back; from any other, the turnstile's.
        let depth = nav.viewControllers.count
        backRow = what == "back" && !W8.on ? opened.last { $0.depth == depth - 1 }?.row : nil
        opened.removeAll { $0.depth >= (what == "back" ? depth - 1 : depth) }
        if what == "page", !W8.on, let name { opened.append((depth, name)) }
        let bands = W8.on || (what == "page" && name != nil) || backRow != nil ? [box.bounds] : Self.bands(box.bounds)
        for r in bands {
            let still = bands.count == 1 ? snapshot : (win.resizableSnapshotView(from: r, afterScreenUpdates: false, withCapInsets: .zero) ?? UIView())
            still.layer.anchorPoint = CGPoint(x: 0, y: 0.5)
            if bands.count == 1, let pv = pageView { still.frame = pv.convert(pv.bounds, to: win) } else { still.frame = r }
            still.isUserInteractionEnabled = false
            box.addSubview(still)
        }
        let still = box.subviews.first ?? snapshot
        // The picture of the page he goes back to, or this one kept for the way back.
        shown = nil
        let left = what == "back" && !W8.on ? lefts.last { $0.depth == depth - 1 && $0.size == win.bounds.size } : nil
        lefts.removeAll { $0.depth >= (what == "back" ? depth - 1 : depth) }
        if what != "back", !W8.on { keep(snapshot, depth: depth, frame: pageView.map { $0.convert($0.bounds, to: win) } ?? win.bounds, in: win) }
        let sh = UIView(frame: win.bounds)
        sh.backgroundColor = .black
        sh.isUserInteractionEnabled = true
        // Under the navigation bar, so the strip's Back stays through the whole move (run 157 review: Back vanished in every
        // push, ta-f1 22.50-22.95, and came back).
        if nav.view.window === win, !nav.navigationBar.isHidden {
            sh.frame = nav.view.convert(win.bounds, from: win); box.frame = sh.frame
            nav.view.insertSubview(sh, belowSubview: nav.navigationBar); nav.view.insertSubview(box, belowSubview: nav.navigationBar)
        } else {
            win.addSubview(sh); win.addSubview(box)
        }
        shade = sh; cover = box
        if let h = standing {
            standing = nil
            // Under the picture of the page that stood on it, so nothing changes on the glass by it.
            if !W8.on, h.view.bounds.size == win.bounds.size { h.view.frame = sh.bounds; h.view.isHidden = false; sh.addSubview(h.view) } else { h.view.removeFromSuperview() }
        }
        CATransaction.flush()
        before = nav.topViewController
        started = CACurrentMediaTime()
        entered = enteredAt; enteredCPU = enteredAtCPU; enteredHost = HostLoad.ticks()
        visits += 1
        // No page waits for its figures any more (run 173 review, #33: the tap stood 0.6-0.8 s while the artist page's story
        // was read): it turns in as soon as it is built, and its figures enter after it lands (Enters), one staggered motion.
        outAngle = out; inFrom = angle; self.waits = false; readyAt = nil; found = nil
        w8 = W8.on
        let tapped = CACurrentMediaTime() - continuumAt < 0.5 ? continuumFrom : nil
        continuumFrom = nil
        // The tapped name, over the leaving page: the row's own words, drawn where the row had them, with the ground closed
        // over their place in the picture, so the name exists once from the first frame.
        flight = nil
        var lettered: CFTimeInterval = 0
        if what == "page", !w8, let name {
            let f = NameFlight(name, in: win, under: barUp ? nav : nil)
            lettered = CACurrentMediaTime()
            f.lift(from: still, in: win, ground: sliver)
            flight = f
            TitleHold.shared.hold(name.text)
        } else { TitleHold.shared.release() }
        if w8 {
            // The screen he tapped stays whole until the page that comes is built, sinking where he pressed (pointerDown); then
            // exitPage and enterPage follow one another (turn()). Behind both only black, never the Start screen's own colour
            // (run 179 review #38: an indigo band down the left edge of the page as it slid in).
            sh.backgroundColor = .black
            exitEnds = .greatestFiniteMagnitude
            outAt = nil
            firstMotion = nil
            // WinJS's pointerDown on what he tapped, at the tap: to 97.5 % over 167 ms on cubic-bezier(0.1, 0.9, 0.2, 1), and
            // held there until the exit fades it with the page. In the render server, so it plays through the page's build.
            let down = TouchClock.shared.downPoint
            if let f = tapped ?? W8Pressed.frame(at: down), let row = Self.piece(of: snapshot, f, in: win) ?? win.resizableSnapshotView(from: f, afterScreenUpdates: false, withCapInsets: .zero) {
                row.frame = still.convert(f, from: win)
                row.isUserInteractionEnabled = false
                // What it sinks into: on Start its colour; on a page the page's own ground, read from a sliver beside the row and
                // drawn across its place (a flat colour there was a slab on a picture ground).
                if (TopBar.navigation()?.viewControllers.count ?? 1) > 1 { Self.groundOver(still, f, in: win) } else {
                    let patch = UIView(frame: row.frame)
                    patch.backgroundColor = UIColor(W8Theme.shared.pair.background)
                    patch.isUserInteractionEnabled = false
                    still.addSubview(patch)
                }
                still.addSubview(row)
                still.bringSubviewToFront(row)
                // Flat: a scale and nothing else. Run 185, open flat (finding O1, walk-hub-open 82.25-86.25: "Home slides a
                // little left and then sits frozen, half shifted"; 85.0, 137.67, 181.5: half the tile gone): the pressed piece
                // tipped about its middle, and the half that tipped away went through the patch of ground behind it, which
                // then hid it, cut at its middle, until the page came. With no tip there is no depth for the two to cross in.
                let a = CABasicAnimation(keyPath: "transform")
                a.fromValue = CATransform3DIdentity
                a.toValue = CATransform3DMakeScale(W8.pressScale, W8.pressScale, 1)
                a.beginTime = CACurrentMediaTime() + 0.005; a.duration = 0.167
                a.timingFunction = CAMediaTimingFunction(controlPoints: 0.1, 0.9, 0.2, 1)
                a.fillMode = .both; a.isRemovedOnCompletion = false
                row.layer.add(a, forKey: "pointerDown")
                firstMotion = 0.005
            }
        }
        if !w8 {
            // The whole of it is with the render server before the page is built (run 185 review, finding 1: the page was built
            // first on the main thread, 510-612 ms of our own work, and the new page came 826-921 ms after the tap).
            if let f = flight {
                // Continuum (animation-sources A12, A13; WinJS continuumForwardOut, continuumForwardIn; LFMMotionRule.swift).
                // One timeline, T the finger's lift:
                //   T          the page he tapped (a picture of it) grows to 1.1 in 120 ms and is gone; the tapped name, over
                //              it, tips, grows and sinks for 152 ms and is gone;
                //   T+0.12     what the page leaves behind is the new page's own ground (`ground`): no black;
                //   T+0.152    in the frame the name goes, the title is there, 225 px below its place, and comes up to it in
                //              350 ms. One name on the glass at every moment;
                //   as built   the page grows from half its size in 350 ms: with the title if it is built by T+0.152, by
                //              itself when it is later (Continuum.plan; WinJS's page is never late, ours is being built).
                // Windows waits for nothing here and neither does this: the page is built during all of it, behind it.
                if let mark = Self.titleGuess[Self.sizeKey(win.bounds.size)] ?? Self.titleUnderBar(in: win) {
                    let at = CACurrentMediaTime() + 0.01
                    outAt = at
                    continuumOut(box, at: at)
                    f.leave(at: at)
                    let p = NameFlight.letters(mark)
                    f.rise(to: p, at: at + Continuum.nameOut)
                    // And the cover with it (CoverAhead), where the ground it stands on is laid too.
                    if let front, ground != nil, let c = CoverAhead.view(front.ref, at: CoverAhead.place(song: front.song, width: win.bounds.width, left: win.safeAreaInsets.left, foot: p.y + f.line), in: win.bounds.size) {
                        sh.addSubview(c)
                        CoverAhead.grow(c, at: at + Continuum.nameOut)
                        ahead = c
                    }
                    firstMotion = 0.01
                } else {
                    // Where this window's titles stand is not known yet (the first page ever opened at this size, before the
                    // pages drawn off screen have told it): the name stays in its row until the page is built and says, then
                    // the same motion plays whole. A name that left for a place unknown would leave the glass without one.
                    outAt = nil
                    firstMotion = nil
                }
                HitchLog.shared.note("turn \(what) out at tap" + (f.goal == nil ? ", name waits for its title" : ", name leaves, title rises") + (ground != nil ? ", ground under it" : ""))
            } else if let row = backRow {
                // Continuum's way back (WinJS continuumBackwardOut, continuumBackwardIn; Continuum.backPlan, tested). T the press:
                //   T          the page he leaves (a picture of it) shrinks to half in 167 ms and is gone, over the ground of
                //              the page he goes back to;
                //   T+0.167    that page, or as soon after as it is drawn, from 1.25 to its size in 200 ms, and on it the
                //              name of the row he had tapped, down from 100 px above its place and from 80 degrees to flat
                //              in 250 ms; the row draws no name of its own until that one is at rest (NameReturn).
                // At the press, as the way in: nothing waits for the page.
                let at = CACurrentMediaTime() + 0.01
                outAt = at
                continuumOut(box, at: at, back: true)
                if let spot = row.spot { NameReturn.shared.hold(spot) }
                if let left { show(left, in: sh, at: at + Continuum.backOut, row: row) }
                firstMotion = 0.01
                HitchLog.shared.note("turn \(what) out at tap, continuum back" + (ground != nil ? ", ground under it" : ""))
            } else {
                // With no name to carry over (a hub, Back, a cover with no name: the page turns in whole, over WP7's black)
                // the turn-out is timed to END as the page is expected, by how long this kind of page took the last times on this
                // phone: at once when that fits inside the turn-out's own 0.25 s, later by the difference when it doesn't, 0.25 s
                // at most; unknown, the 0.1 s it always was. Begun sooner than that it only ends on black and waits there (his 12-02
                // ruling: 0.15 s of black at most; run 185 review, finding 2); a page ready early takes the turn at once (turn()
                // drops the plan). No source: own.
                // With the ground of the page that comes laid under this one (a hub, Back: run 217, lfm-home-tap 34.7-35.4,
                // 0.6 s of pure black after a tile's tap; Back by the ring 243-429 ms to its first motion), the turn-out
                // uncovers that ground and never black, so it waits for nothing: it begins at the tap.
                let lead = ground != nil ? 0 : min(0.25, max(0, Self.expects(what) - Self.outTime))
                let at = CACurrentMediaTime() + 0.01 + lead
                outAt = at
                turnOut(box, at: at)
                if let left { show(left, in: sh, at: at + Self.outTime + Double(max(0, box.subviews.count - 1)) * Z.feather + Self.dark, row: nil) }
                firstMotion = at - CACurrentMediaTime()
                HitchLog.shared.note("turn \(what) out at tap" + (ground != nil ? ", ground under it" : String(format: ", begins in %.0f ms (page expected at %.0f)", lead * 1000, Self.expects(what) * 1000)))
            }
        }
        // With the render server now, whatever the main thread does next.
        CATransaction.flush()
        let committed = CACurrentMediaTime()
        HitchLog.shared.note(String(format: "turn %@ first motion with the render server %.0f ms after the lift (the tap reached us at %.0f, pictures %.0f, set up %.0f, of it the name's letters %.0f)", what,
                                    (committed - liftedAt) * 1000, (enteredAt - liftedAt) * 1000, (started - enteredAt) * 1000, (committed - started) * 1000, max(0, lettered - started) * 1000))
        // Told only now that a turn is on: the pages that listen (every figure's entrance) are drawn again for it, and that
        // is after the first motion has gone to the render server, not before it.
        TurnState.shared.busy()
        // Continuum's page comes as one: none of its parts turns in by itself (Enters).
        if flight != nil { TurnState.shared.comesWhole() }
        // The new page's ground under the picture of the old one: made after the motion has begun (it is not seen until the
        // turn-out is well on, 0.15 s from now), and with the render server before the page's build begins.
        groundHost = nil
        // Open flat it lies behind exitPage and enterPage (finding O2, tap-artist-open 34.7: one near-black frame of the whole
        // screen where the old page had faded out and the new one not yet in, both over black).
        if let ground {
            let host = UIHostingController(rootView: ground())
            host.safeAreaRegions = []
            host.view.frame = sh.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            host.view.backgroundColor = .black
            host.view.isUserInteractionEnabled = false
            // Over the ground of the page he leaves, under all else.
            sh.insertSubview(host.view, at: sh.subviews.first.map { $0 === box || $0 === ahead || $0 === shown?.picture ? 0 : 1 } ?? 0)
            groundHost = host
            if !w8, sh.subviews.first !== host.view { groundAt = max(CACurrentMediaTime(), (outAt ?? 0) + 0.04) } else { groundAt = 0 }
            host.view.layoutIfNeeded()
            fadeGround()
            // Continuum's page grows over this ground and draws none of its own until it has landed (PageGround).
            if flight != nil { TurnState.shared.groundLaid() }
            CATransaction.flush()
            HitchLog.shared.note(String(format: "turn %@ ground under it %.0f ms after the lift", what, (CACurrentMediaTime() - liftedAt) * 1000))
        }

        // The first frame that changes after the tap, for the films' tap-to-motion (the "moves at" line below is when the
        // new page itself starts to come in). By when it was handed over, not by when this line is reached.
        if let m = firstMotion { HitchLog.shared.note(String(format: "turn %@ answers at %.0f ms", what, (committed - started + m) * 1000)) }
        // A row with no picture in hand comes with the plain place its page will draw there, never a name alone.
        if let f = flight, let p = f.goal, let out = outAt, ahead == nil, let front, ground != nil {
            let c = CoverAhead.stand(front.ref, at: CoverAhead.place(song: front.song, width: win.bounds.width, left: win.safeAreaInsets.left, foot: p.y + f.line), in: win.bounds.size)
            sh.addSubview(c)
            CoverAhead.grow(c, at: out + Continuum.nameOut)
            ahead = c
            CATransaction.flush()
        }
        // The keyboard goes once the page he chose from is on its way and the new one's ground is laid, before that page is built.
        // Letting it go takes the system up to half a second of the main thread the first time: before the ground, the page left black
        // behind it (run 271, type-search 64.15 to 64.47); after the build, it stood over the new page and was cut away (run 267).
        // It is out of sight meanwhile: the new page's ground comes over the keys as it comes under the page (coverKeys).
        if let keys = KeyboardPlace.shared.frame {
            if let ground { coverKeys(ground, keys, in: win) }
            win.endEditing(true)
            CATransaction.flush()
            HitchLog.shared.note(String(format: "turn %@ keyboard let go %.0f ms after the lift", what, (CACurrentMediaTime() - liftedAt) * 1000))
        }
        firstMotion = nil
        HitchLog.shared.note("turn \(what) tap")
        MotionProbe.shared.note("turn \(what) tap")
        // Pushed at once under the still: the page's first build (0.3-0.75 s on CI) stalls the main thread behind a picture
        // of the screen he tapped, and only then does anything move, all of it in the render server: the turn-out of the
        // still (0.25 s), WP7's dark moment (0.1 s), the turn-in (0.35 s). Runs 93-95 turned out first and pushed during
        // it: the stall ate the turn-out (an edge-on sliver) and left 0.5-1.1 s of black.
        moved = CACurrentMediaTime()
        DispatchQueue.main.async { move() }
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = CACurrentMediaTime()
        guard let nav = TopBar.navigation() else { turn(nil, now); return }
        // Never stuck: whatever is in front turns, a second after the push at most.
        // (Behind its own picture it may take longer: nothing is missing meanwhile.)
        if now - moved > (shown == nil ? 1.0 : 2.5) { turn(nav.topViewController, now); return }
        guard let top = nav.topViewController, top !== before, top.view.window != nil, nav.transitionCoordinator == nil else { return }
        // The page in the stack, then two frames on time (0.15 s at most): its first frame drawn and the main thread free, so
        // the turn-out's swing isn't spent on frames that never show (run 109 gate: home → hub showed one turning frame).
        // Two on-time frames before the turn, 80 ms at most (run 113: up to 150 ms cost the home tap 0.19 s; run 114: with
        // none the home turn-out showed one frame and Back froze mid-turn on a still-busy main thread).
        if found !== top { found = top; foundAt = now; lastTick = now; onTime = 0; return }
        // Windows 8 brings the page in right after its exit (run 120 gate: 0.45-0.85 s of bare ground after the fade): the
        // page enters once it's in the stack and one frame has gone by, its late parts fading in after (AfterTurn). That one
        // frame is the page's first layout committed: turned at the tick that found it, the enterPage ran in the render
        // server over a layer with nothing drawn yet while the main thread laid the page out (run 137 tap-artist-open:
        // 0.3 s of bare indigo, then the page already at rest — a cut, no slide).
        // A page that says when its own figures are in waits for them (0.35 s at most) before it enters, so it enters whole
        // rather than as a hole that fills (run 150 review B1: the report's header over a placeholder, then a cut; the
        // album's "your tide" inserting under it). The ground stays W8's colour meanwhile, as Windows 8's own did.
        if w8 {
            // Never more than ~0.12 s of bare ground past the exit for it (run 150 review A2: 0.13-0.25 s of bare violet
            // between exitPage and enterPage): what isn't in by then fades in after, into its held slot.
            if waits, readyAt == nil, now - foundAt < 0.35, now < exitEnds + 0.12 { return }
            if waits, let r = readyAt, now - r < 0.034 { return }
            turn(top, now); return
        }
        let period = max(l.targetTimestamp - l.timestamp, 1.0 / 120)
        onTime = now - lastTick < period * 1.6 ? onTime + 1 : 0
        lastTick = now
        // Counted from the tap, not from when the page was found (run 217, the judge's cause for a row's 704 ms and Back's
        // 243-429 ms: every wait here began after the build, so none of them ever bit): a page found later than `cap` after
        // the finger left turns at the next frame, with what it has.
        let late = now - liftedAt > Self.cap
        if !late, onTime < 2, now - foundAt < 0.08 { return }
        // A detail page: its own figures first (0.25 s at most), so it turns in whole.
        // 0.35 s at most (open upright his figures came after 0.25 s and the picture showed dashes, run 113); with the
        // turn-out begun at the tap, no longer than WP7's dark moment past it (black ≤ 0.15 s, 12-02 ruling).
        let darkLeft = outAt.map { now < $0 + Self.outTime + 0.12 } ?? true
        if waits, readyAt == nil, now - liftedAt < 0.35, darkLeft { return }
        // Its figures drawn before its picture is taken (run 110: the picture had the "–" slots, the figures a frame later).
        if waits, let r = readyAt, now - r < 0.05 { return }
        turn(top, now)
    }

    // The main thread's CPU from the tap to now and the tap's pictures' time (before `started`), for the "moves at" line.
    // Then the wall time from the tap less that CPU (a starved runner or a wait on the render server shows a large gap, the
    // app's own work none), the host's idle share over the same span, and which push of the launch this is (run 179 review
    // #33: runner noise and first-time cost told apart from the app's work).
    private func costs() -> String {
        let cpu = ThreadCPU.ms() - enteredCPU, wall = (CACurrentMediaTime() - entered) * 1000
        return String(format: "cpu %.0f ms, pictures %.0f ms, wall-cpu %.0f ms, host idle %@, visit %d", cpu, (started - entered) * 1000, wall - cpu, HostLoad.idle(since: enteredHost), visits)
    }

    // The still turns out and the page turns in after it, both committed at once to the render server: whatever the main
    // thread does next, the black between them is WP7's 0.1 s.
    private func turn(_ vc: UIViewController?, _ now: CFTimeInterval) {
        link?.invalidate(); link = nil
        let still = cover, sh = shade
        cover = nil; shade = nil
        dropPlannedOut(still, now: CACurrentMediaTime())
        // No picture of the page any more (run 174 review, #34 and #33): the live page itself turns in, on its own layer in
        // the render server, so its figures can rise with the turn-in (Enters, TurnState.arrive) instead of a still of a
        // hollow page turning in and filling 0.5 s after it landed; and the push no longer waits on a render-server
        // snapshot round trip (34 samples, ~110 ms, at tap-artist-portrait's first tap) before it moves.
        let t0 = CACurrentMediaTime() + 0.02
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if w8 {
            // WinJS exitPage on the old page (gone in 117 ms, linear), and at its end enterPage on the new one: from 100 pt right,
            // on a Back too (WinJS's enterPage has the one offset, turned round only for right-to-left), the move 1.0 s and the fade
            // 0.17 s, both on the decelerate curve. (Until run 182 the page entered 80 ms into the exit, a figure with no source.)
            outAt = nil
            var edge: UIView?
            var leaving: UIView?
            if let v = vc?.view, let sup = v.superview {
                if let sh {
                    sh.removeFromSuperview()
                    sh.frame = v.frame
                    sup.insertSubview(sh, belowSubview: v)
                }
                if let box = still, let from = box.superview {
                    let r = sup.convert(box.frame, from: from)
                    box.removeFromSuperview()
                    box.frame = r
                    sup.insertSubview(box, belowSubview: v)
                    leaving = box
                }
                // The page's own ground carried past its leading edge (run 179 review #38 O: an indigo band ~6 % of the width down
                // the left edge through the slide, 22.60-23.0): the page's leftmost column, stretched 120 pt to its left and
                // moving with it, so what the 100 pt slide uncovers is the page's ground, never the shade.
                if let strip = v.resizableSnapshotView(from: CGRect(x: 0, y: 0, width: 2, height: v.bounds.height), afterScreenUpdates: false, withCapInsets: .zero) {
                    strip.frame = CGRect(x: v.frame.minX - 120, y: v.frame.minY, width: 120, height: v.bounds.height)
                    strip.isUserInteractionEnabled = false
                    sup.insertSubview(strip, belowSubview: v)
                    edge = strip
                }
            } else {
                sh?.removeFromSuperview(); still?.removeFromSuperview()
            }
            // Timed from here, after the page's edge was pictured: that picture is the first thing asked of the render server
            // about the new page, and on a busy machine it took longer than the whole exit (run 185, finding O1: the exit and
            // the enter were timed before it, were over by the time they were handed on, and the page cut in with neither).
            // From here nothing stands between the exit's first frame and the enter's last: one move, straight through.
            let begin = CACurrentMediaTime() + 0.02
            let enterAt = begin + W8.exitPage
            if let leaving { Self.exitPage(leaving, at: begin) }
            if vc?.view.superview != nil {
                let strip = edge, host = groundHost
                groundHost = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0, enterAt - CACurrentMediaTime()) + W8.enterPageMove) { sh?.removeFromSuperview(); still?.removeFromSuperview(); strip?.removeFromSuperview(); _ = host }
            } else { groundHost = nil }
            if let layer = vc?.view.layer {
                let m = CABasicAnimation(keyPath: "transform.translation.x")
                m.fromValue = W8.enterPageOffset; m.toValue = 0
                m.beginTime = enterAt; m.duration = W8.enterPageMove
                m.timingFunction = W8.curve; m.fillMode = .backwards
                m.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
                let o = CABasicAnimation(keyPath: "opacity")
                o.fromValue = 0; o.toValue = 1
                o.beginTime = enterAt; o.duration = W8.enterPageFade
                o.timingFunction = W8.curve; o.fillMode = .backwards
                layer.add(m, forKey: "enterPageMove"); layer.add(o, forKey: "enterPageFade")
                // Faded as one picture. A hosting view's layers each take the fade on their own (run 179 tap-artist-open, run 180
                // tap-artist 22.18-22.30: the page's cover shone through its black wash half-way in, then went dark: the ground
                // changed colour as the page came), so for the fade the page is drawn whole first, then blended.
                let group = layer.allowsGroupOpacity
                layer.allowsGroupOpacity = true
                layer.rasterizationScale = vc?.view.window?.screen.scale ?? 3
                layer.shouldRasterize = true
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0, enterAt - CACurrentMediaTime()) + W8.enterPageFade + 0.03) {
                    layer.shouldRasterize = false; layer.allowsGroupOpacity = group
                }
                if let e = edge {
                    // Moves with the page, fades with it.
                    e.layer.add(m.copy() as! CAAnimation, forKey: "enterPageMove"); e.layer.add(o.copy() as! CAAnimation, forKey: "enterPageFade")
                }
            }
            TurnState.shared.arrive(at: enterAt)
            CATransaction.commit()
            CATransaction.flush()
            // Quiet once the page has faded in (its held-back parts then fade in with W8's fadeIn while the slide's slight
            // tail finishes; run 116: the open-flat right pane stayed empty 0.7 s).
            TurnState.shared.quiet(after: max(0, enterAt - CACurrentMediaTime()) + W8.enterPageFade + 0.05)
            let ms = (now - started) * 1000
            HitchLog.shared.note(String(format: "turn %@ w8 moves at %.0f ms (ready %@) %@", label, ms, readyAt.map { String(format: "%.0f ms", ($0 - started) * 1000) } ?? "-", costs()))
            MotionProbe.shared.note(String(format: "turn %@ w8 moves %.0f", label, ms))
            busy = false
            return
        }
        if let f = flight, let box = still, let v = vc?.view, v.window != nil {
            flight = nil
            // Continuum (see run()'s timeline). The out has begun at the tap, or begins now (the title's place was not known).
            if outAt == nil { continuumOut(box, at: t0); f.leave(at: t0) }
            let outStart = outAt ?? t0
            outAt = nil
            // With its cover there already, grown from the moment the title came (CoverAhead), the page is that same page: it grows with
            // the cover from wherever the cover has got to, and when it is built after that has come to rest it fades in over it.
            let cover = ahead
            ahead = nil
            let plan = Continuum.plan(pageReady: cover == nil ? t0 - outStart : 0)
            let begin = outStart + plan.pageAt
            // The title where the page really has it, found in the page's own views.
            if let mark = TitleMarkView.find(in: v) {
                let r = mark.convert(mark.bounds, to: nil)
                Self.titleGuess[Self.sizeKey(win(of: v).bounds.size)] = r
                if let g = f.goal { let p = NameFlight.letters(r); HitchLog.shared.note(String(format: "turn title sent %.1f, %.1f from its place", g.x - p.x, g.y - p.y)) }
                if f.goal == nil { f.rise(to: NameFlight.letters(r), at: outStart + plan.titleAt) }
                f.aim(r, now: CACurrentMediaTime())
            }
            // The ground laid at the tap goes under the page itself, in the page's own place among the views: the page is unseen
            // until `begin` (the ground stands for it, the same picture) and then grows over it from half its size, so nothing
            // black is ever beside it or between them (finding 2 of run 185, and the clock's plate, which shows what lay under
            // it a few frames before). And what grows is the page's words and pictures alone, as WinJS's page grows on its
            // app's ground: while it does the page draws no ground of its own (TurnState.grows, PageGround) and its view's
            // own colour is clear, so no half-size copy of the ground stands inside the ground. Both are back the moment it
            // has landed, the laid ground still under them for a tenth of a second more.
            var clear: UIColor??
            var under: (UIView, UIViewController?)?
            if let sh, let sup = v.superview {
                sh.removeFromSuperview()
                sh.frame = v.frame
                sup.insertSubview(sh, belowSubview: v)
                fadeGround()
                let host = groundHost
                groundHost = nil
                if TurnState.shared.grows { clear = .some(v.backgroundColor); v.backgroundColor = .clear }
                // (Taken off one view and put on another, its motion may have been left behind.)
                if let cover {
                    CoverAhead.grow(cover, at: begin)
                    // Where the page really has it.
                    if let pic = cover.subviews.first, let mark = CoverMarkView.find(in: v) {
                        let r = mark.convert(mark.bounds, to: v), was = pic.frame
                        HitchLog.shared.note(String(format: "turn cover sent %.1f, %.1f from its place, %.1f wider", was.minX - r.minX, was.minY - r.minY, was.width - r.width))
                        if r.width > 20 { pic.frame = r }
                    }
                }
                let stays = begin + Continuum.inTime
                if cover == nil { DispatchQueue.main.asyncAfter(deadline: .now() + max(0, stays - CACurrentMediaTime()) + 0.1) { sh.removeFromSuperview(); _ = host } } else { under = (sh, host) }
            } else { sh?.removeFromSuperview(); groundHost = nil; TurnState.shared.grown() }
            let from = CACurrentMediaTime()
            // With its name and cover there, the rest of it waits unseen until it is whole, and comes as one piece.
            let two = cover != nil
            if two {
                let o = CABasicAnimation(keyPath: "opacity")
                o.fromValue = 0; o.toValue = 0
                o.beginTime = from; o.duration = 5; o.fillMode = .backwards
                v.layer.add(o, forKey: "cIn")
                TurnState.shared.comesAtOnce()
            } else if begin > from {
                let o = CABasicAnimation(keyPath: "opacity")
                o.fromValue = 0; o.toValue = 0
                o.beginTime = from; o.duration = begin - from; o.fillMode = .backwards
                v.layer.add(o, forKey: "cIn")
            }
            // continuumForwardIn's page: from 0.5 to its size, 350 ms on cubic-bezier(0.33, 0.18, 0.11, 1), whole from its first
            // moment. The model stays at rest, so nothing UIKit lays out under it is disturbed.
            let g = CABasicAnimation(keyPath: "transform.scale")
            g.fromValue = Continuum.pageFrom; g.toValue = 1
            g.beginTime = begin; g.duration = Continuum.inTime
            g.timingFunction = CAMediaTimingFunction(controlPoints: Float(Continuum.pageCurve.x1), Float(Continuum.pageCurve.y1), Float(Continuum.pageCurve.x2), Float(Continuum.pageCurve.y2))
            g.fillMode = .backwards
            g.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            v.layer.add(g, forKey: "cGrow")
            TurnState.shared.arrive(at: begin)
            CATransaction.commit()
            CATransaction.flush()
            let cleared = clear
            // (The landing speaks for this turn alone: asked for at its own time, it called the turn after it landed,
            // quiet, and what that one held back was built into its moving frames.)
            let turn = TurnState.shared.turn
            // The page's own title takes over once the title that came and the page are both at rest.
            let lands: (CFTimeInterval) -> Void = { [weak v] rests in
                if f.goal == nil { f.drop() } else { f.land(at: max(outStart + plan.landsAt, rests) + 0.02, page: v) }
                let land = max(0, rests - CACurrentMediaTime())
                DispatchQueue.main.asyncAfter(deadline: .now() + land) { [weak v] in
                    if let was = cleared { v?.backgroundColor = was }
                    if TurnQuiet.speaks(for: turn, now: TurnState.shared.turn) { TurnState.shared.grown() }
                    BarClock.shared.refresh()
                }
                if TurnQuiet.speaks(for: turn, now: TurnState.shared.turn) { TurnState.shared.quiet(after: land) }
            }
            if two {
                let what = label, tapped = started, laid = under
                whenDrawn(from: begin + Continuum.inTime - Self.secondTime, by: from + 0.6, tells: true) { [weak v] faded in
                    TitleHold.shared.releaseCaps()
                    let now = CACurrentMediaTime()
                    if let l = v?.layer, !faded { l.removeAnimation(forKey: "cIn") }
                    if let l = v?.layer, faded {
                        // Faded as one picture: a hosting view's layers each take a fade on their own, and the plain place under the
                        // page's cover showed through both covers half-way (run 271, tap-twice 42.50 to 42.62).
                        let group = l.allowsGroupOpacity
                        l.allowsGroupOpacity = true
                        l.rasterizationScale = v?.window?.screen.scale ?? 3
                        l.shouldRasterize = true
                        let o = CABasicAnimation(keyPath: "opacity")
                        o.fromValue = 0; o.toValue = 1
                        o.beginTime = now; o.duration = Self.secondTime; o.fillMode = .backwards
                        l.add(o, forKey: "cIn")
                        DispatchQueue.main.asyncAfter(deadline: .now() + Self.secondTime + 0.03) { l.shouldRasterize = false; l.allowsGroupOpacity = group }
                    }
                    CATransaction.flush()
                    let rests = max(begin + Continuum.inTime, now + Self.secondTime + 0.03)
                    lands(rests)
                    if let laid { DispatchQueue.main.asyncAfter(deadline: .now() + max(0, rests - now) + 0.1) { laid.0.removeFromSuperview(); _ = laid.1 } }
                    HitchLog.shared.note(String(format: "turn %@ the rest of the page as one at %.0f ms, whole at %.0f ms", what, (now - tapped) * 1000, (now + Self.secondTime - tapped) * 1000))
                }
            } else { lands(begin + Continuum.inTime) }
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, outStart + Continuum.pageOut - CACurrentMediaTime()) + 0.05) { box.removeFromSuperview() }
            TurnState.shared.quiet(after: max(0, begin + Continuum.inTime - CACurrentMediaTime()) + 1.2)
            let ms = (now - started) * 1000
            HitchLog.shared.note(String(format: "turn %@ continuum moves at %.0f ms (ready %@) %@", label, ms, readyAt.map { String(format: "%.0f ms", ($0 - started) * 1000) } ?? "-", costs()))
            if cover != nil { HitchLog.shared.note(String(format: "turn %@ cover in at %.0f ms, with its title; the page built at %.0f ms", label, (begin - started) * 1000, (from - started) * 1000)) }
            else { HitchLog.shared.note(String(format: "turn %@ page in at %.0f ms, %@", label, (begin - started) * 1000, plan.together ? "with its title" : String(format: "%.0f ms after its title began", (plan.pageAt - plan.titleAt) * 1000))) }
            // What the main thread was at from the tap to here, written out while it is still known (films only).
            let tapped = started
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { StallSampler.shared.flush(since: tapped - 0.4) }
            MotionProbe.shared.note(String(format: "turn %@ continuum moves %.0f", label, ms))
            busy = false
            return
        }
        if let s = shown, let box = still, let sh {
            // Its picture is there already, or on its way: the page itself is under it, drawn, and takes its place once both are at rest.
            shown = nil; backRow = nil; outAt = nil
            flight?.drop(); flight = nil
            let host = groundHost
            groundHost = nil
            CATransaction.commit()
            TurnState.shared.arrive(at: CACurrentMediaTime())
            let now2 = CACurrentMediaTime(), swap = max(now2 + 0.04, s.rests + 0.02)
            DispatchQueue.main.asyncAfter(deadline: .now() + swap - now2) {
                MainActor.assumeIsolated { NameReturn.shared.release() }
                // The row's own name is drawn before the picture goes, however busy the page is.
                DispatchQueue.main.async { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    box.removeFromSuperview()
                    UIView.animate(withDuration: Self.swapTime, delay: 0, options: [.curveLinear, .allowUserInteraction]) { sh.alpha = 0 } completion: { _ in sh.removeFromSuperview(); _ = host }
                    BarClock.shared.refresh()
                } }
            }
            TurnState.shared.quiet(after: swap - now2 + 0.05 + Self.swapTime)
            HitchLog.shared.note(String(format: "turn %@ picture back, moves at %.0f ms, at rest at %.0f ms; the page itself drawn at %.0f ms %@", label, (s.rests - (s.named ? Continuum.backNameIn : Self.inTime) - started) * 1000,
                                        (s.rests - started) * 1000, (now - started) * 1000, costs()))
            let tapped = started
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { StallSampler.shared.flush(since: tapped - 0.4) }
            MotionProbe.shared.note(String(format: "turn %@ continuum back moves %.0f", label, (s.rests - (s.named ? Continuum.backNameIn : Self.inTime) - started) * 1000))
            busy = false
            return
        }
        if let row = backRow, let box = still, let v = vc?.view, v.window != nil {
            backRow = nil
            flight?.drop(); flight = nil
            // Continuum's way back (see run()). The out has begun at the press.
            if outAt == nil { continuumOut(box, at: t0, back: true) }
            let outStart = outAt ?? t0
            outAt = nil
            let plan = Continuum.backPlan(pageReady: t0 - outStart)
            let begin = outStart + plan.pageAt
            // The ground of the page he goes back to stays under it until it is at rest, as on every Back.
            let under = groundHost
            groundHost = nil
            if let under, let sh, let sup = v.superview {
                sh.frame = sup.convert(sh.frame, from: sh.superview)
                sup.insertSubview(sh, belowSubview: v)
                groundHost = under; fadeGround(); groundHost = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0, begin - CACurrentMediaTime()) + Continuum.backIn + 0.05) { sh.removeFromSuperview(); _ = under }
            } else if let sh {
                // No ground known for it: the black stays over the bars and the page until the picture has gone.
                under?.view.removeFromSuperview()
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0, begin - CACurrentMediaTime())) { sh.removeFromSuperview() }
            }
            let from = CACurrentMediaTime()
            if begin > from {
                let o = CABasicAnimation(keyPath: "opacity")
                o.fromValue = 0; o.toValue = 0
                o.beginTime = from; o.duration = begin - from; o.fillMode = .backwards
                v.layer.add(o, forKey: "cIn")
            }
            // continuumBackwardIn's page: from 1.25 to its size, 200 ms on cubic-bezier(0.33, 0.18, 0.11, 1), whole from its
            // first moment. The model stays at rest.
            let g = CABasicAnimation(keyPath: "transform.scale")
            g.fromValue = Continuum.backFrom; g.toValue = 1
            g.beginTime = begin; g.duration = Continuum.backIn
            g.timingFunction = CAMediaTimingFunction(controlPoints: Float(Continuum.pageCurve.x1), Float(Continuum.pageCurve.y1), Float(Continuum.pageCurve.x2), Float(Continuum.pageCurve.y2))
            g.fillMode = .backwards
            g.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            v.layer.add(g, forKey: "cGrow")
            // And its item: the row's name, in the page's own view.
            let named = NameBack.play(row, on: v, at: begin)
            TurnState.shared.arrive(at: begin)
            CATransaction.commit()
            CATransaction.flush()
            let land = (begin - CACurrentMediaTime()) + (named ? max(Continuum.backIn, Continuum.backNameIn) : Continuum.backIn)
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, land)) { BarClock.shared.refresh() }
            TurnState.shared.quiet(after: max(0, land))
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, outStart + Continuum.backOut - CACurrentMediaTime()) + 0.05) { box.removeFromSuperview() }
            TurnState.shared.quiet(after: max(0, land) + 0.6)
            let ms = (now - started) * 1000
            HitchLog.shared.note(String(format: "turn %@ continuum back moves at %.0f ms (ready %@) %@", label, ms, readyAt.map { String(format: "%.0f ms", ($0 - started) * 1000) } ?? "-", costs()))
            HitchLog.shared.note(String(format: "turn %@ page in at %.0f ms, %@", label, (begin - started) * 1000, named ? "its row's name coming back" : "no row to come back to"))
            // What the main thread was at from the tap to here, written out while it is still known (films only).
            let tapped = started
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { StallSampler.shared.flush(since: tapped - 0.4) }
            MotionProbe.shared.note(String(format: "turn %@ continuum back moves %.0f", label, ms))
            busy = false
            return
        }
        backRow = nil
        flight?.drop(); flight = nil
        let under = groundHost
        groundHost = nil
        if let box = still, outAt == nil { turnOut(box, at: t0) }
        let outStart = outAt ?? t0
        outAt = nil
        let outSpan = Self.outTime + Double(max(0, (still?.subviews.count ?? 1) - 1)) * Z.feather
        // The shade (black) only once the still has gone, so the bars and the page never show between. With a ground on it (Back), it
        // stays, under the page, until that has turned in over it.
        if let under, let sh, let v = vc?.view, let sup = v.superview {
            sh.frame = sup.convert(sh.frame, from: sh.superview)
            sup.insertSubview(sh, belowSubview: v)
            groundHost = under; fadeGround(); groundHost = nil
            let gone = max(t0, outStart + outSpan + Self.dark) + Self.inTime + 0.05
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, gone - CACurrentMediaTime())) { sh.removeFromSuperview(); _ = under }
        } else { under?.view.removeFromSuperview(); sh?.removeFromSuperview() }
        // The page turns in as a still of its first frame, the live page shown in its place as it lands (run 102 gate: the
        // live page, still busy on the main thread, showed two or three held poses). One picture, drawn now (its first frame
        // is on screen), then nothing of the page's own work can hold the turn.
        // As the render server's snapshot (run 104: drawing it on the main thread cost 793 ms open upright, at the turn).
        if let v = vc?.view, v.window != nil {
            // The live page turns in about its left edge, −80° to flat, 0.35 s on WP7's ExponentialEase(6) out, held edge-on
            // until it begins (run 103 gate: no opacity ramp, the curve's first frames seen). One keyframe per few degrees of
            // the hinge (the whole matrix interpolated between two ends collapsed to a sliver, runs 98-99); the model stays
            // flat, so nothing UIKit lays out under it is disturbed. Its figures rise inside the turn (TurnState.arrive).
            let begin = max(t0, outStart + outSpan + Self.dark)
            let w = v.bounds.width
            let steps = 20
            let k = CAKeyframeAnimation(keyPath: "transform")
            k.values = (0...steps).map { i in NSValue(caTransform3D: Self.turn(inFrom * CGFloat(steps - i) / CGFloat(steps), width: w)) }
            k.calculationMode = .linear
            k.timingFunction = CAMediaTimingFunction(controlPoints: 0.17, 1, 0.42, 1)
            k.beginTime = begin; k.duration = Self.inTime
            k.fillMode = .backwards
            k.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            v.layer.add(k, forKey: "inTurn")
            TurnState.shared.arrive(at: begin)
            let land = (begin - CACurrentMediaTime()) + Self.inTime
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, land)) { BarClock.shared.refresh() }
            TurnState.shared.quiet(after: max(0, land))
        }
        CATransaction.commit()
        CATransaction.flush()
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, outStart + outSpan - CACurrentMediaTime()) + 0.05) { still?.removeFromSuperview() }
        // Quiet once landed (the landing above sets it; this is only the fallback if no picture was made).
        TurnState.shared.quiet(after: 0.02 + Self.outTime + Self.dark + Self.inTime + 0.6)
        let ms = (now - started) * 1000
        Self.learn(label, now - started)
        HitchLog.shared.note(String(format: "turn %@ moves at %.0f ms (ready %@) %@", label, ms, readyAt.map { String(format: "%.0f ms", ($0 - started) * 1000) } ?? "-", costs()))
        MotionProbe.shared.note(String(format: "turn %@ moves %.0f", label, ms))
        busy = false
    }

    // The picture of the page he goes back to, coming as that page would (Continuum's way back, or the turn about its edge) from `t` on.
    nonisolated static let swapTime = 0.12
    private func show(_ l: Left, in sh: UIView, at t: CFTimeInterval, row: NameFlight.Source?) {
        let p = l.picture
        p.removeFromSuperview()
        p.layer.removeAllAnimations()
        p.layer.transform = CATransform3DIdentity
        p.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        sh.addSubview(p)
        p.frame = sh.convert(l.frame, from: nil)
        let now = CACurrentMediaTime(), time: Double
        if let row {
            time = max(Continuum.backIn, Continuum.backNameIn)
            let g = CABasicAnimation(keyPath: "transform.scale")
            g.fromValue = Continuum.backFrom; g.toValue = 1
            g.beginTime = t; g.duration = Continuum.backIn
            g.timingFunction = CAMediaTimingFunction(controlPoints: Float(Continuum.pageCurve.x1), Float(Continuum.pageCurve.y1), Float(Continuum.pageCurve.x2), Float(Continuum.pageCurve.y2))
            g.fillMode = .backwards
            g.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            p.layer.add(g, forKey: "cGrow")
            NameBack.show(row, on: p, at: t)
        } else {
            time = Self.inTime
            let w = l.frame.width, steps = 20
            let k = CAKeyframeAnimation(keyPath: "transform")
            k.values = (0...steps).map { i in NSValue(caTransform3D: Self.turn(inFrom * CGFloat(steps - i) / CGFloat(steps), width: w)) }
            k.calculationMode = .linear
            k.timingFunction = CAMediaTimingFunction(controlPoints: 0.17, 1, 0.42, 1)
            k.beginTime = t; k.duration = Self.inTime
            k.fillMode = .backwards
            k.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            p.layer.add(k, forKey: "inTurn")
        }
        if t > now {
            let o = CABasicAnimation(keyPath: "opacity")
            o.fromValue = 0; o.toValue = 0
            o.beginTime = now; o.duration = t - now; o.fillMode = .backwards
            p.layer.add(o, forKey: "wait")
        }
        shown = (p, t + time, row != nil)
    }

    // How long after a tap a page of this kind ("hub", "back", "page") has been ready to turn in, on this phone: the mean of the
    // last time and all before it, kept between launches. Unknown: 0.35 s, which times the turn-out as it was until run 185.
    private static var ready: [String: Double] = [:]
    static func expects(_ what: String) -> Double {
        if let r = ready[what] { return r }
        let kept = UserDefaults.standard.double(forKey: "turnReady." + what)
        let r = kept > 0.02 ? kept : 0.35
        ready[what] = r
        return r
    }
    private static func learn(_ what: String, _ took: Double) {
        guard took > 0.02, took < 3 else { return }
        let r = ready[what] == nil && UserDefaults.standard.double(forKey: "turnReady." + what) <= 0.02 ? took : expects(what) * 0.5 + took * 0.5
        ready[what] = r
        UserDefaults.standard.set(r, forKey: "turnReady." + what)
    }
    // continuumForwardOut's page (animation-sources A12): the picture of the page he tapped grows to 1.1 about its middle in
    // 120 ms on cubic-bezier(0.3825, 0.0025, 0.8775, -0.1075), whole until its last moment (snap-out), then gone. Handed to
    // the render server as the rule's own sizes a 120th of a second apart (LFMMotionRule.swift).
    private func continuumOut(_ box: UIView, at t0: CFTimeInterval, back: Bool = false) {
        let time = back ? Continuum.backOut : Continuum.pageOut
        let n = Continuum.steps(time)
        let k = CAKeyframeAnimation(keyPath: "transform.scale")
        k.values = (0...n).map { let t = time * Double($0) / Double(n); return back ? Continuum.backLeaving(t) : Continuum.pageLeaving(t) }
        k.calculationMode = .linear
        let o = CAKeyframeAnimation(keyPath: "opacity")
        o.values = [1, 1, 0]; o.keyTimes = [0, 0.999, 1]
        for a in [k, o] as [CAAnimation] {
            a.beginTime = t0; a.duration = time
            a.fillMode = .both; a.isRemovedOnCompletion = false
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        }
        box.layer.add(k, forKey: "cOut"); box.layer.add(o, forKey: "cGone")
    }
    private func win(of v: UIView) -> UIWindow { v.window! }

    // Reduce Motion (#31): nothing turns, flies or slides. The screen he tapped fades into the new page over WinJS's crossFade
    // (167 ms, linear), once that page has been laid out.
    private func crossFade(_ move: @escaping () -> Void) {
        guard !busy, let win = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first,
              let still = win.snapshotView(afterScreenUpdates: false) else { move(); return }
        busy = true
        still.frame = win.bounds
        win.addSubview(still)
        HitchLog.shared.note("turn fades (reduce motion)")
        DispatchQueue.main.async {
            move()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                UIView.animate(withDuration: W8.crossFade, delay: 0, options: [.curveLinear]) { still.alpha = 0 } completion: { _ in still.removeFromSuperview() }
                self.busy = false
            }
        }
    }
    // A part of a picture the render server has already made (a snapshot view), as a view of its own: the same contents,
    // cropped, so no second round trip. Only when the picture's contents are a plain image or surface; else nil and the
    // caller takes its own picture. The kind found is logged once (hitch log "turn piece").
    // Run 178 review (#35, NEW a/b): a7be049 laid the whole CASlotProxy picture under a clipping box at the row instead,
    // and the row showed twice at the tap (a copy above the original, tap-artist-portrait 27.50-27.60, tap-artist
    // 17.70-17.75) and flew to the title as a word fragment in a dark band (28.25, 18.20). Back to b6233de: a slot proxy is
    // taken again as its own picture, as on run 176, where the folded push passed.
    // The kind is named by the Objective-C runtime, not String(describing: type(of:)): on the first tap that asked the Swift runtime
    // whether the picture's metatype conforms to TextOutputStreamable and its kin, a scan of every image's conformances in
    // the simulator (run 178 stalls-tap-artist-portrait t 13.79: 14 of the tap stall's 50 samples in swift_dynamicCast >
    // swift_conformsToProtocol under the tap).
    // The ground beside a row (a 2 pt column just left of it, else just right), drawn across the row's place in a still.
    static func groundOver(_ still: UIView, _ f: CGRect, in win: UIView) {
        let W = win.bounds.width
        let x: CGFloat? = f.minX >= 4 ? f.minX - 3 : f.maxX <= W - 4 ? f.maxX + 1 : nil
        guard let x, f.width > 2, f.height > 2,
              let patch = win.resizableSnapshotView(from: CGRect(x: x, y: f.minY, width: 2, height: f.height), afterScreenUpdates: false, withCapInsets: .zero) else { return }
        patch.frame = still.convert(f, from: win).insetBy(dx: -1, dy: -1)
        patch.isUserInteractionEnabled = false
        still.addSubview(patch)
    }
    private static var pieceSaid = false
    static func piece(of shot: UIView, _ r: CGRect, in win: UIView) -> UIView? {
        let l = shot.layer.contents != nil ? shot.layer : shot.layer.sublayers?.first(where: { $0.contents != nil })
        let obj: AnyObject? = l?.contents.map { $0 as AnyObject }
        let id: CFTypeID? = obj.map { CFGetTypeID($0) }
        let ok = id == CGImage.typeID || id == IOSurfaceGetTypeID()
        if !pieceSaid {
            pieceSaid = true
            let kind = obj.map { String(cString: object_getClassName($0)) } ?? "none"
            HitchLog.shared.note("turn piece " + kind + (ok ? " cropped" : " retaken"))
        }
        guard ok, let l, let c = l.contents else { return nil }
        let b = shot.bounds
        guard b.width > 1, b.height > 1 else { return nil }
        let local = shot.convert(r, from: win)
        let v = UIView(frame: r)
        v.layer.contents = c
        v.layer.contentsScale = l.contentsScale
        v.layer.contentsGravity = .resize
        v.layer.contentsRect = CGRect(x: local.minX / b.width, y: local.minY / b.height, width: local.width / b.width, height: local.height / b.height)
        v.clipsToBounds = true
        return v
    }
    private static func exitPage(_ v: UIView, at t0: CFTimeInterval) {
        let o = CABasicAnimation(keyPath: "opacity")
        o.fromValue = 1; o.toValue = 0
        o.beginTime = t0; o.duration = W8.exitPage
        o.timingFunction = CAMediaTimingFunction(name: .linear)
        o.fillMode = .both; o.isRemovedOnCompletion = false
        v.layer.add(o, forKey: "out")
    }
    // A planned out not yet begun is dropped: the turn runs from now, as if no plan had been made.
    private func dropPlannedOut(_ box: UIView?, now: CFTimeInterval) {
        guard let at = outAt, now < at, let box else { return }
        for v in box.subviews { v.layer.removeAnimation(forKey: "outTurn"); v.layer.removeAnimation(forKey: "outFade"); v.layer.removeAnimation(forKey: "out") }
        outAt = nil
    }

    // The still swings out about its left edge: WP7's turnstile out (ExponentialEase(6) in, 0.25 s), begun at the tap so the
    // screen answers the finger at once (run 150 review A1: 608-622 ms tap to motion while the page was built first); the
    // page turns in once it's built and the out has gone, as WP7's own navigation did.
    private func turnOut(_ box: UIView, at t0: CFTimeInterval) {
        for (i, still) in box.subviews.enumerated() {
          // The swing on WP7's ExponentialEase(6) in; the fade only over its last 30 % (run 102 gate: faded on the same
          // curve, the still was dark before it had turned 10°, and the turn-out read as a dim-out).
          let t = CABasicAnimation(keyPath: "transform.rotation.y")
          t.fromValue = 0
          t.toValue = outAngle * .pi / 180
          t.timingFunction = CAMediaTimingFunction(controlPoints: 0.62, 0, 0.84, 0.04)
          let o = CAKeyframeAnimation(keyPath: "opacity")
          // The fade only over the swing's last frame or so (run 103 gate: over the last 30 % it hid exactly where this
          // curve does its swing, and only 10-15° was seen).
          o.values = [1, 1, 0]
          // 0.96: the large-angle frames (to ~70° of the curve) stay visible (run 130 gate: Back reached only 15-20°).
          o.keyTimes = [0, 0.96, 1]
          for a in [t, o] as [CAAnimation] {
              a.beginTime = t0 + Double(i) * Z.feather; a.duration = Self.outTime
              a.fillMode = .both; a.isRemovedOnCompletion = false
              a.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
          }
          still.layer.add(t, forKey: "outTurn"); still.layer.add(o, forKey: "outFade")
        }
    }

    // The feathered turnstile's bands: the top 30 % (the page's head: small capitals, title, pivot names) as one, then the
    // rest in three, so the head leaves first and the rows follow it, 50 ms apart.
    // One plane since 12-14 (fidelity-audit-1214 F23): each band was a picture of the screen with its slice of the cover
    // behind, so the bands swung as hard-edged slabs of the backdrop. A page's ground isn't a feathered element in WP (the
    // Toolkit's plain turnstile turns the page as one), and a band can't be pictured without its ground, so the page turns
    // whole. `feathered` keeps the old cut for a page with no picture behind it, should one want it.
    static let feathered = false
    static func bands(_ b: CGRect) -> [CGRect] {
        guard feathered else { return [b] }
        let headH = (b.height * 0.3).rounded()
        let rest = b.height - headH
        var out = [CGRect(x: b.minX, y: b.minY, width: b.width, height: headH)]
        for i in 0..<3 { out.append(CGRect(x: b.minX, y: b.minY + headH + rest * CGFloat(i) / 3, width: b.width, height: (rest / 3).rounded(.up))) }
        return out
    }
    // A turn of `degrees` about the left edge, with WP7's perspective (the page's own width as the depth scale).
    static func turn(_ degrees: CGFloat, width w: CGFloat) -> CATransform3D {
        var p = CATransform3DIdentity
        p.m34 = -1 / (w * 2.2)
        let r = CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(w / 2, 0, 0),
                                                       CATransform3DMakeRotation(degrees * .pi / 180, 0, 1, 0)),
                                    CATransform3DMakeTranslation(-w / 2, 0, 0))
        return CATransform3DConcat(r, p)
    }
    #else
    func forward(_ what: String, waitsForPage: Bool = false, ground: (() -> AnyView)? = nil, front: (ref: ArtRef, song: Bool)? = nil, _ move: @escaping () -> Void) { move() }
    func back(_ move: @escaping () -> Void) { move() }
    func pageReady() {}
    func soon<T: Sendable>(_ t: Task<T, Never>) async -> T? { nil }
    #endif
}

// MARK: - Freshness telemetry (study 2026-12-02, item 6)

// How fresh what he sees is, beside the motion episodes in motion.jsonl (kind "fresh"): `launch` (process start → first
// poll answered, ms), `resume` (back in front → first answer), `local` (the phone's own song on screen, ms of our work after
// the system said it changed), `new` (a new scrobble on screen, ms after Last.fm's own time for it), `queue` (an interactive
// call's wait for its slot), `poll` (the gap the adaptive poll chose, s). Budgets to hold builds to: cold launch to fresh
// now playing ≤ 1.5 s, resume ≤ 1.0 s, local ≤ 100 ms, queue p95 ≤ 250 ms.
@MainActor enum Fresh {
    // Queue waits are many (every interactive call): pooled and sent as one line a minute (count, p50, p95, max), so the
    // probe's file isn't written on the main thread for each call.
    private static var waits: [Double] = []
    private static var since = Date()
    static func note(_ what: String, _ ms: Double, _ extra: [String: Any] = [:]) {
        if what == "queue" {
            waits.append(ms)
            guard Date().timeIntervalSince(since) > 60 || waits.count >= 100 else { return }
            let w = waits.sorted(); waits = []; since = Date()
            func q(_ p: Double) -> Double { w[min(w.count - 1, Int(Double(w.count) * p))] }
            emit("queue", q(0.5), ["n": w.count, "p95_ms": (q(0.95) * 10).rounded() / 10, "max_ms": (w.last! * 10).rounded() / 10])
            return
        }
        emit(what, ms, extra)
    }
    private static func emit(_ what: String, _ ms: Double, _ extra: [String: Any]) {
        // (The build's films read the same steps from the launch log.)
        if LaunchLog.on { LaunchLog.mark("fresh \(what) \(Int(ms)) ms" + extra.sorted { $0.key < $1.key }.map { " \($0.key)=\($0.value)" }.joined()) }
        #if canImport(UIKit)
        guard MotionProbe.shared.on else { return }
        var line: [String: Any] = [
            "kind": "fresh", "what": what, "ms": (ms * 10).rounded() / 10,
            "at": Date(),
            "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?",
            "posture": MotionProbe.posture(Win.bounds.size),
        ]
        for (k, v) in extra { line[k] = v }
        MotionProbe.shared.add(line)
        #endif
    }
}

#if canImport(UIKit)
// A back item whose long-press menu is always empty (run 109 gate: a slightly long press on Back raised the system's
// history menu, empty, a grey blob, and nothing went back). Set as each page's back item, so Back only ever goes back.
final class NoMenuBackItem: UIBarButtonItem {
    override var menu: UIMenu? { get { nil } set {} }
}
#endif

// MARK: - Windows 8 colour (Richard, 12-03: "add color to the windows 8 mode btw its terribly drab rn"; "find something
// colourful and fitting")

// Windows 8.1's Start sat on a coloured background with an accent beside it, the tiles in the Windows 8 palette. Here, in
// W8 mode only (open flat, sideways): a background/accent pair he picks (default violet, vivid), an original pattern drawn
// in code in the spirit of 8.1's (soft arcs and ribbons in the accent, not Microsoft's art), tiles that carry no picture
// filled from the W8 tile palette, and the accent on selection, the add-tiles page and the now-playing band. WP7 mode keeps
// black, white and its magenta.
@MainActor @Observable final class W8Theme {
    static let shared = W8Theme()
    struct Pair: Identifiable, Hashable {
        let id: String; let background: Color; let deep: Color; let accent: Color
        // The bar Start is changed with, in the accent itself as Windows 8.1's was (12-24), as dark as white words on it need. Not
        // for the magenta pair: no large pink field (Richard, 12-23).
        var bar: Color {
            switch id {
            case "magenta": return background.mix(with: .black, by: 0.35)
            case "teal": return Color(hex: 0x007F80)
            case "blue": return Color(hex: 0x0077B9)
            case "red": return Color(hex: 0xC93F00)
            case "green": return Color(hex: 0x3B7A00)
            default: return accent
            }
        }
    }
    // Background / accent pairs in Windows 8.1's personalisation manner (the colour values alone).
    static let pairs: [Pair] = [
        // The backgrounds are Windows 8.1's own (its colour strip in imageres.dll, Windows Server 2012 R2's evaluation
        // image from download.microsoft.com, 12-04), each with the 8.1 Start pattern drawn for it (W8Background).
        Pair(id: "violet", background: Color(hex: 0x180052), deep: Color(hex: 0x100038), accent: Color(hex: 0x8C4BFF)),
        Pair(id: "magenta", background: Color(hex: 0x8C005A), deep: Color(hex: 0x5C003B), accent: Color(hex: 0xEA0098)),
        Pair(id: "teal", background: Color(hex: 0x008D8F), deep: Color(hex: 0x005E60), accent: Color(hex: 0x00A8A9)),
        Pair(id: "blue", background: Color(hex: 0x091A45), deep: Color(hex: 0x050F2A), accent: Color(hex: 0x009BF0)),
        Pair(id: "red", background: Color(hex: 0x8D0017), deep: Color(hex: 0x5E000F), accent: Color(hex: 0xD34500)),
        Pair(id: "green", background: Color(hex: 0x003C00), deep: Color(hex: 0x002400), accent: Color(hex: 0x418700)),
    ]
    // The Windows 8 tile palette, for tiles with no picture of their own.
    static let tiles: [Color] = [0xA200FF, 0xFF0097, 0x00ABA9, 0x8CBF26, 0xA05000, 0xE671B8, 0xF09609, 0x1BA1E2, 0xE51400, 0x339933].map { Color(hex: $0) }
    private(set) var pairID: String = UserDefaults.standard.string(forKey: "w8Pair") ?? "violet"
    var pair: Pair { Self.pairs.first { $0.id == pairID } ?? Self.pairs[0] }
    func choose(_ id: String) { pairID = id; UserDefaults.standard.set(id, forKey: "w8Pair") }
    // Each live tile its own colour, spread across the palette (run 113 gate: three reds side by side by hash). Scrobbling
    // is teal, never the red: a status, not an error (run 116 gate; Richard via the coordinator, 12-04).
    static let fixed: [String: Int] = ["profile": 0, "today": 6, "report7": 1, "report30": 7, "charts": 2, "library": 3,
                                        "discover": 7, "rediscover": 4, "history": 9, "scrobbling": 2, "trend": 5, "loved": 1,
                                        "friends": 2, "topArtist": 0, "now": 7]
    static func tile(_ key: String) -> Color {
        if let i = fixed[key] { return tiles[i] }
        let h = key.unicodeScalars.reduce(5381) { ($0 &* 33) &+ Int($1.value) }
        return tiles[abs(h) % tiles.count]
    }
}
extension Color {
    init(hex: Int) { self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255) }
}
// In W8 mode: tiles take the W8 palette and the accent; WP7 mode is untouched.
private struct W8ModeKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var w8Mode: Bool { get { self[W8ModeKey.self] } set { self[W8ModeKey.self] = newValue } } }

// The Start background: the pair's colour, deepening to the right, with a few broad arcs and ribbons of the accent drawn
// over it at low strength. One Canvas, drawn once per size and pair (no motion: the hub's pan moves it as a whole).
struct W8Background: View {
    // Start's own background pans with its tiles (W8Pan); elsewhere (all apps) it stands still.
    var pans = false
    private var theme: W8Theme { W8Theme.shared }
    var body: some View {
        let p = theme.pair
        ZStack(alignment: .bottomLeading) {
            p.background
            #if canImport(UIKit)
            // (-w8BgOff YES: the colour alone, for the build's film that tells the pattern's cost from the rest.)
            if UserDefaults.standard.bool(forKey: "w8BgOff") {
                EmptyView()
            } else if let a = W8Pattern.image(p.id, "a"), let b = W8Pattern.image(p.id, "b") {
                W8PatternLayer(a: a, b: b, pans: pans)
            } else {
                W8Drawn(p: p, pans: pans)
            }
            #else
            W8Drawn(p: p, pans: pans)
            #endif
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(.linear(duration: W8.crossFade), value: theme.pairID)
    }
}
// Windows 8.1's Start background moves with the tiles (Richard, 12-04: "the windows 8.1 backgrounds moved with the
// scrolling on start screen"), slower, as a parallax layer: the whole pattern's width is spread over the whole of the tiles'
// scroll, so its right end comes to the screen's right edge as the tiles reach theirs. Driven by the scroll's own offset in
// every frame, so it moves with the finger, through the fling's inertia, and stops where the tiles stop, at the same rate.
@MainActor enum W8Pan {
    static func offset(strip: CGFloat, view: CGFloat) -> CGFloat {
        guard strip > view else { return 0 }
        let s = PanBar.shared.spot
        let travel = s.content - s.view
        guard travel > 1 else { return 0 }
        return -s.x * min(1, (strip - view) / travel)
    }
}
#if canImport(UIKit)
// Windows 8.1's own Start patterns (Richard, 12-04: "the background doesnt work with this just find something official"):
// the layers in imageres.dll's PNG resources, from Windows Server 2012 R2's evaluation image on download.microsoft.com
// (build 9600, 8.1's Start). Private like his fonts: put in the app at signing (preset-ipa.sh, ship/w8), never in the repo
// or CI, where the drawn pattern stands in.
enum W8Pattern {
    @MainActor private static var kept: [String: UIImage] = [:]
    @MainActor private static var missing: Set<String> = []
    // Decoded, not just opened (run 166 review item 6, posture-home's 3-6 s fold stall): UIImage(contentsOfFile:) leaves a
    // PNG to be decoded by Core Animation inside the frame it first shows in, on the main thread, as Start turns sideways.
    // preparingForDisplay() decodes it here into a plain bitmap Core Animation draws as it is.
    nonisolated static func load(_ k: String) -> UIImage? {
        guard let path = Bundle.main.path(forResource: k, ofType: "png"), let i = UIImage(contentsOfFile: path) else { return nil }
        return i.preparingForDisplay() ?? i
    }
    @MainActor static func image(_ pair: String, _ layer: String) -> UIImage? {
        let k = "w8p-\(pair)-\(layer)"
        if let i = kept[k] { return i }
        guard !missing.contains(k) else { return nil }
        guard let i = load(k) else { missing.insert(k); return nil }
        kept[k] = i
        return i
    }
    // His copy of the patterns is in this build (put in at signing; never in CI).
    @MainActor private static var has: [String: Bool] = [:]
    @MainActor static func bundled(_ pair: String) -> Bool {
        if let h = has[pair] { return h }
        let h = Bundle.main.path(forResource: "w8p-\(pair)-a", ofType: "png") != nil
        has[pair] = h
        return h
    }
    // The chosen pair's layers decoded off the main thread soon after launch, so the first sideways turn finds them ready.
    @MainActor static func warm(_ pair: String) {
        let ks = ["a", "b"].map { "w8p-\(pair)-\($0)" }.filter { kept[$0] == nil && !missing.contains($0) }
        guard !ks.isEmpty else { return }
        Task.detached(priority: .utility) {
            let got = ks.map { ($0, load($0)) }
            await MainActor.run { for (k, i) in got { if let i { kept[k] = kept[k] ?? i } else { missing.insert(k) } } }
        }
    }
}
// Start's background made ready for the window turned sideways before it is (run 166 review item 6): his patterns decoded,
// or the stand-in drawn, off the main thread. Run after launch and whenever the window changes size (a fold, a turn).
enum W8Warm {
    @MainActor static func run() {
        let p = W8Theme.shared.pair
        if W8Pattern.bundled(p.id) { W8Pattern.warm(p.id) } else { W8DrawnCanvas.warm(p, window: Win.bounds.size) }
        symbols()
    }
    // Start's edit symbols looked up once, off the main thread (run 173 #42: start-edit held main 1162 ms, the SF Symbols
    // catalog opened inside the first long press's update for the badges and command bar). Once per launch.
    private static var symbolsWarm = false
    @MainActor private static func symbols() {
        guard !symbolsWarm else { return }
        symbolsWarm = true
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
            let names = ["pin", "pin.slash", "arrow.up.left.and.arrow.down.right", "arrow.down.right.and.arrow.up.left", "chevron.right", "chevron.down"]
            for n in names {
                for w in [UIImage.SymbolWeight.light, .regular, .semibold] {
                    _ = UIImage(systemName: n, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: w))?.preparingForDisplay()
                }
            }
        }
    }
}
// Its two layers, one over the other along the foot (together they make the whole design: the dragon and its swirls, the
// full bank of waves), at the scale 8.1 drew them on a 768 px screen (1750 px wide, a little wider than its 1366 px
// screen), panned with Start (W8Pan): spread over a Start several screens long, that is about a tenth of the tiles' speed,
// as Windows 8's Start was measured (CodeProject 475244, 2012).
private struct W8PatternLayer: View {
    let a: UIImage
    let b: UIImage
    let pans: Bool
    var body: some View {
        GeometryReader { g in
            let k = g.size.height / 768
            let strip = max(a.size.width, b.size.width) * k
            W8PatternStrip(a: a, b: b, k: k).equatable()
                .frame(width: strip, height: g.size.height, alignment: .bottomLeading)
                .modifier(W8PanOffset(on: pans, strip: strip, view: g.size.width))
        }
    }
}
// The two layers, built once: the pan moves them (W8PanOffset) and never asks for them again (run 120 gate: the open-flat
// pans fell from 60 fps to 44-50, the background redrawn at every offset).
private struct W8PatternStrip: View, Equatable {
    let a: UIImage
    let b: UIImage
    let k: CGFloat
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Image(uiImage: b).resizable().frame(width: b.size.width * k, height: b.size.height * k)
            Image(uiImage: a).resizable().frame(width: a.size.width * k, height: a.size.height * k)
        }
    }
    static func == (l: Self, r: Self) -> Bool { l.a === r.a && l.b === r.b && l.k == r.k }
}
#endif
// The one thing the pan changes: the background's offset.
private struct W8PanOffset: ViewModifier {
    let on: Bool
    let strip: CGFloat
    let view: CGFloat
    func body(content: Content) -> some View { content.offset(x: on ? W8Pan.offset(strip: strip, view: view) : 0) }
}
// The stand-in where his copy of the patterns isn't in the build (CI): arcs and ribbons in the pair's colours.
private struct W8Drawn: View {
    let p: W8Theme.Pair
    var pans = false
    var body: some View {
        GeometryReader { g in
            // As wide as a pattern would be (1750 px on a 768 px screen), so it pans as one does.
            let strip = max(g.size.width, g.size.height / 768 * 1750)
            #if canImport(UIKit)
            // Drawn once into a picture and moved as one, as the real patterns are (run 122: a live Canvas under the pan kept
            // the open-flat pans at 35-55 fps in CI, the only place the stand-in shows).
            if let img = W8DrawnCanvas.picture(p, CGSize(width: strip, height: g.size.height)) {
                Image(uiImage: img).resizable().frame(width: strip, height: g.size.height)
                    .modifier(W8PanOffset(on: pans, strip: strip, view: g.size.width))
            }
            #else
            W8DrawnCanvas(p: p).equatable().frame(width: strip, height: g.size.height)
                .modifier(W8PanOffset(on: pans, strip: strip, view: g.size.width))
            #endif
        }
    }
}
private struct W8DrawnCanvas: View, Equatable {
    let p: W8Theme.Pair
    #if canImport(UIKit)
    // Kept per size (the folded and open displays, upright and sideways), drawn by Core Graphics into a plain bitmap.
    // Run 166's posture-home stall (6 s on 165): this was an ImageRenderer drawn on the main thread inside the body at the
    // turn, and its picture is RenderBox's, finished asynchronously, so Core Animation's commit waited on it
    // (RB::ImageProvider::wait_phase, -[_SwiftUIProxyImage finish], CGAccessSessionCreate's mutex under prepare_image:
    // over 1,000 of the stall's 1,780 main-thread samples). A Core Graphics bitmap is complete when it is made and can
    // be made on any thread, so it is also drawn ahead for the other orientation (warm).
    @MainActor private static var kept: [String: UIImage] = [:]
    private static func key(_ p: W8Theme.Pair, _ size: CGSize) -> String { "\(p.id)|\(Int(size.width))x\(Int(size.height))" }
    @MainActor static func picture(_ p: W8Theme.Pair, _ size: CGSize) -> UIImage? {
        guard size.width > 1, size.height > 1 else { return nil }
        let k = key(p, size)
        if let i = kept[k] { return i }
        let i = draw(colours(p), size)
        keep(k, i)
        return i
    }
    @MainActor private static func keep(_ k: String, _ i: UIImage) {
        if kept.count >= 4 { kept.removeAll() }
        kept[k] = i
    }
    // The strip for every window this display can have sideways, drawn off the main thread (sizes as W8Drawn asks them).
    @MainActor static func warm(_ p: W8Theme.Pair, window: CGSize) {
        let h = min(window.width, window.height), w = max(window.width, window.height)
        guard h > 1 else { return }
        let size = CGSize(width: max(w, h / 768 * 1750), height: h)
        let k = key(p, size)
        guard kept[k] == nil else { return }
        let c = colours(p)
        Task.detached(priority: .utility) {
            let i = draw(c, size)
            await MainActor.run { if kept[k] == nil { keep(k, i) } }
        }
    }
    struct Colours: Sendable { let background: CGColor, deep: CGColor, accent: CGColor }
    @MainActor private static func colours(_ p: W8Theme.Pair) -> Colours {
        Colours(background: UIColor(p.background).cgColor, deep: UIColor(p.deep).cgColor, accent: UIColor(p.accent).cgColor)
    }
    // The Canvas below, line for line, in Core Graphics (UIKit's y-down space, as SwiftUI's).
    nonisolated static func draw(_ c: Colours, _ size: CGSize) -> UIImage {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: size, format: f).image { r in
            let g = r.cgContext, w = size.width, h = size.height
            if let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [c.background, c.deep] as CFArray, locations: [0, 1]) {
                g.drawLinearGradient(grad, start: .zero, end: CGPoint(x: w, y: h), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            for i in 0..<5 {
                let rad = h * (0.55 + Double(i) * 0.22)
                let a = CGMutablePath()
                a.addArc(center: CGPoint(x: w * 0.08, y: h * 1.12), radius: rad, startAngle: -88 * .pi / 180, endAngle: -8 * .pi / 180, clockwise: false)
                g.addPath(a)
                g.setStrokeColor(c.accent.copy(alpha: 0.10 + 0.03 * Double(i % 2)) ?? c.accent)
                g.setLineWidth(h * (0.035 + 0.012 * Double(i)))
                g.strokePath()
            }
            let step = h * 0.42
            for i in 0..<max(1, Int(w / step)) {
                let x0 = w * 0.3 + Double(i) * step
                guard x0 < w else { break }
                g.move(to: CGPoint(x: x0, y: h)); g.addLine(to: CGPoint(x: x0 + h * 0.55, y: h * 0.35))
                g.addLine(to: CGPoint(x: x0 + h * 0.55 + h * 0.05, y: h * 0.35)); g.addLine(to: CGPoint(x: x0 + h * 0.05, y: h)); g.closePath()
                g.setFillColor(c.accent.copy(alpha: i % 3 == 0 ? 0.12 : 0.06) ?? c.accent)
                g.fillPath()
            }
        }
    }
    #endif
    var body: some View {
        Canvas { c, size in
            let w = size.width, h = size.height
            c.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: [p.background, p.deep]), startPoint: .zero, endPoint: CGPoint(x: w, y: h)))
            for i in 0..<5 {
                let r = h * (0.55 + Double(i) * 0.22)
                var a = Path()
                a.addArc(center: CGPoint(x: w * 0.08, y: h * 1.12), radius: r, startAngle: .degrees(-88), endAngle: .degrees(-8), clockwise: false)
                c.stroke(a, with: .color(p.accent.opacity(0.10 + 0.03 * Double(i % 2))), lineWidth: h * (0.035 + 0.012 * Double(i)))
            }
            // Ribbons all along the strip, so its pan reads.
            let step = h * 0.42
            for i in 0..<max(1, Int(w / step)) {
                let x0 = w * 0.3 + Double(i) * step
                guard x0 < w else { break }
                var r = Path()
                r.move(to: CGPoint(x: x0, y: h)); r.addLine(to: CGPoint(x: x0 + h * 0.55, y: h * 0.35))
                r.addLine(to: CGPoint(x: x0 + h * 0.55 + h * 0.05, y: h * 0.35)); r.addLine(to: CGPoint(x: x0 + h * 0.05, y: h)); r.closeSubpath()
                c.fill(r, with: .color(p.accent.opacity(i % 3 == 0 ? 0.12 : 0.06)))
            }
        }
    }
}

// The pair picker (W8.1's Personalise in Start): swatches, the chosen one ringed.
struct W8PairPicker: View {
    private var theme: W8Theme { W8Theme.shared }
    var body: some View {
        HStack(spacing: 10) {
            ForEach(W8Theme.pairs) { p in
                Button { withAnimation(.linear(duration: W8.crossFade)) { theme.choose(p.id) } } label: {
                    ZStack(alignment: .bottomTrailing) {
                        Rectangle().fill(p.background)
                        Rectangle().fill(p.accent).frame(width: 16, height: 16)
                    }
                    .frame(width: 40, height: 40)
                    .overlay { Rectangle().strokeBorder(.white, lineWidth: theme.pairID == p.id ? 3 : 0) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(W8Press())
                .modifier(FilmAim(name: "pair-" + p.id))
                .accessibilityLabel("Start colour \(p.id)")
                .accessibilityAddTraits(theme.pairID == p.id ? .isSelected : [])
            }
        }
    }
}

#if canImport(UIKit)
// A trial, for the films alone (-keepUnder YES; off everywhere else): the first frame of a swipe back is long because the system
// takes the page underneath out of the window while another is open, and puts it back, laid out and drawn again whole, in the frame
// the swipe begins (_UINavigationParallaxTransition _animateOrCreatePropertyAnimatorForTransition: in
// nearly every reading of the stall, edge-back-portrait: the app's own stall log (LFMStalls), taken by the app itself in the
// simulator on the build machine). Here that page waits hidden in the window instead, so the swipe only moves it.
@MainActor enum UnderPage {
    static let on = UserDefaults.standard.bool(forKey: "keepUnder")
    private static var box: UIView?
    private static var listens = false
    static func settle() {
        guard on else { return }
        if !listens {
            listens = true
            NotificationCenter.default.addObserver(forName: NavTransit.ended, object: nil, queue: .main) { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { settle() } }
            }
        }
        guard let nav = TopBar.navigation(), nav.transitionCoordinator == nil, !PushTurn.shared.busy, !PostureStill.shared.isUp else { return }
        let all = nav.viewControllers
        let under = all.count > 1 ? all[all.count - 2].viewIfLoaded : nil
        if let b = box, b.subviews.first !== under { b.subviews.forEach { $0.removeFromSuperview() }; b.removeFromSuperview(); box = nil }
        guard box == nil, let under, under.window == nil, under.superview == nil else { return }
        let b = UIView(frame: nav.view.bounds)
        b.isHidden = true
        b.isUserInteractionEnabled = false
        b.accessibilityElementsHidden = true
        nav.view.insertSubview(b, at: 0)
        b.addSubview(under)
        box = b
        HitchLog.shared.note("page underneath kept in the window")
    }
}
// A page title's place, marked in the page's own views (continuum's flight, F25): found by walking the page pushed, so no
// other page's title can stand in for it.
final class TitleMarkView: UIView {
    // The page's topmost title with room on screen, or nil.
    static func find(in root: UIView) -> UIView? {
        var best: (UIView, CGFloat)?
        var stack: [UIView] = [root]
        while let v = stack.popLast() {
            if v is TitleMarkView, !v.isHidden {
                let r = v.convert(v.bounds, to: nil)
                if r.width > 20, r.height > 10, best.map({ r.minY < $0.1 }) ?? true { best = (v, r.minY) }
                continue
            }
            stack.append(contentsOf: v.subviews)
        }
        return best?.0
    }
}
// Where a page's cover in front lies, marked the same way (CoverAhead).
final class CoverMarkView: UIView {
    static func find(in root: UIView) -> UIView? {
        var stack: [UIView] = [root]
        while let v = stack.popLast() {
            if v is CoverMarkView { return v.bounds.width > 20 ? v : nil }
            stack.append(contentsOf: v.subviews)
        }
        return nil
    }
}
struct CoverMark: UIViewRepresentable {
    func makeUIView(context: Context) -> CoverMarkView {
        let v = CoverMarkView(); v.isUserInteractionEnabled = false; v.backgroundColor = .clear
        return v
    }
    func updateUIView(_ v: CoverMarkView, context: Context) {}
}
struct TitleMark: UIViewRepresentable {
    func makeUIView(context: Context) -> TitleMarkView {
        let v = TitleMarkView(); v.isUserInteractionEnabled = false; v.backgroundColor = .clear
        TitleProbe.box.view = v
        return v
    }
    func updateUIView(_ v: TitleMarkView, context: Context) {}
}
#else
struct TitleMark: View { var body: some View { Color.clear } }
#endif

// MARK: - A fold or a turn (#40, proposal P1)
// Run 172: every fold froze 2-3 s, and in the film (posture-home 21.4-22.4) home stood turned and squeezed for a second,
// then Start cut in with a black sliver. Time Profiler (prof-posture-home): inside one 837 ms layout the panorama laid out
// every section (layAll 327 ms, from viewIsAppearing 271) and the new trees resolved their types, all inside the system's
// turn, so the turn itself could not start until it was done, and then the layout cut in.
// Now: the moment the window is told it will change size, a still of the screen as it was is put over it, at its own size
// (never stretched), centred on black, and the app goes on being laid out at the old size while the system turns: the turn
// runs over a picture, at frame rate. When the turn is over the app is laid out at its new size under the still (one
// section of Start first, the rest after: PanoramaController), and once frames come on time again the still cross-fades
// into it (WinJS's crossFade). Never a cut, never a squeeze, never a layout under a moving frame.
@MainActor @Observable final class PostureHold {
    static let shared = PostureHold()
    // The size the app is laid out at while the window turns (nil: the window's own).
    var frozen: CGSize?
    // The size the app is given at rest (the window's less its safe area): what it is held at, so held it is offered the very
    // size it has and lays nothing out again.
    @ObservationIgnored var natural: CGSize?
    // The window it is held for (BarClock: where the bar is, for pages still laid out in the old shape).
    @ObservationIgnored private(set) var window: CGSize?
    // Where in the new window the old shape stands: against the side its strip was on, so the page still runs under a strip
    // of the same width there and is not laid out again for having lost it (set-up, below).
    @ObservationIgnored private(set) var side: Alignment = .center
    nonisolated static let ended = Notification.Name("posture.hold.ended")
    func hold(_ old: CGSize) { if frozen == nil, let n = natural { UnderTurn.shared.begins(); side = strip; frozen = n; window = old } }
    // The strip's side at rest, read as the natural size is.
    @ObservationIgnored var strip: Alignment = .center
    func letGo() { frozen = nil; window = nil }
}
struct PostureFreeze: ViewModifier {
    private struct Rested: Equatable { var size: CGSize, left: Bool, right: Bool }
    func body(content: Content) -> some View {
        let f = PostureHold.shared.frozen
        content.frame(width: f?.width, height: f?.height)
            .onGeometryChange(for: Rested.self) { Rested(size: $0.size, left: $0.safeAreaInsets.leading > 1, right: $0.safeAreaInsets.trailing > 1) } action: { r in
                guard PostureHold.shared.frozen == nil, r.size.width > 100 else { return }
                PostureHold.shared.natural = r.size
                PostureHold.shared.strip = r.right ? .trailing : r.left ? .leading : .center
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: f == nil ? .center : PostureHold.shared.side)
    }
}
#if canImport(UIKit)
@MainActor final class PostureStill: NSObject {
    static let shared = PostureStill()
    private var cover: UIView?
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var onTime = 0
    private var began: CFTimeInterval = 0
    private var beganCPU: Double = 0
    // The still fades into the new layout over 0.2 s, linear (run 176 review, #40: on the ease-out most of the fade fell
    // inside its first 0.1 s and the film showed one mixed frame, a cut; the review's ask, a true 0.2 s cross-fade).
    nonisolated static let fade = 0.2
    // The new page's title and ground, over the old ground after a turn. No source: own.
    nonisolated static let titleIn = 0.1
    // When the turn's own animation was handed to the system, and when the app was let go to its new size (12-23, below).
    private var turnAt: CFTimeInterval = 0
    private var freed: CFTimeInterval = 0
    // How long the turn lasts, by the system's own word; when it said the turn was over; the first frame after the app was let go;
    // and when the page went out of the still (from then to the new page's fade he sees ground alone).
    private var lasts: Double = 0.4, endedAt: CFTimeInterval = 0, firstFrame: CFTimeInterval = 0, bareAt: CFTimeInterval = 0
    // The end of the last long frame since the app was let go: until then the new page was being made, on our main thread.
    private var madeAt: CFTimeInterval = 0
    // Counts the turns: a word from one before is not this one's.
    private var serial = 0
    private var lastFit = ""
    // The size the still is actually drawn at on screen (its presentation, the system's own turn of the window included),
    // logged at each change (run 179 review: the "fit" lines logged two sizes, the films showed three or four).
    private var lastDrawn = ""

    // Up now, and when it last went (the panorama's sections out of sight are made only after it has faded).
    var isUp: Bool { cover != nil }
    private(set) var downAt: CFTimeInterval = 0
    private var target: CGSize = .zero
    // The page is out of the still for this turn (12-23, below).
    private var bare = false

    // Run 173 review (#40): the still stood 1.0-3.7 s. The app was held at its old size until the system's turn reported
    // done (600-2600 ms on CI: "posture release after 1943 ms"), and only then laid out; and the still kept its own size,
    // so a turn showed the old page sideways between black bars, and open upright to flat cropped it. Now the app is laid
    // out at the new size at once, under the still, while the system turns; the still keeps to the screen (a turn's own
    // rotation undone on it, so it fills the turned window exactly, never cropped or letterboxed) or, on a change of
    // display, is scaled to the new window; and it cross-fades into the new layout as soon as that has drawn and frames
    // come on time again (0.1 s at least), not when the turn reports done.
    // Run 174 review (#40): the still was stretched to the new shape, then a skewed frame with black corners, then the old
    // page drawn sideways under the new status items (posture-inner 50.0-52.2). The Duo tells a fold twice: first a new
    // size with no turn (the still was scaled to it, squashed), then a quarter turn (the still was animated from that scale
    // to the turn's inverse, the skew, and left at the inverse, sideways). Now one still at the new shape from the first
    // frame: the old screen scaled to fit the new window whole (one scale for both sides, never stretched), centred on
    // black, upright in the new window, set without animation; a second notice only refits it. It turns with the window,
    // never against it, and cross-fades into the new layout as soon as that has drawn.
    // Run 175 review (#40): every fold showed a small copy of the page in a corner of a black screen for 1-2 s. Two causes:
    // the still was fitted whole (scaled down, black round it), and it was placed in the new window's coordinates while
    // the window still had its old bounds (the system applies them a pass later, and the first fold's main thread then
    // stood 1.3-1.8 s in the scene update), so a 951x669 frame centred in a 669x951 window sat in the top-left corner.
    // Now the still fills the screen as it was until the window turns (no change on screen at all), and in the turn's own
    // pass, when the window has its new bounds, it is scaled to fill the new window (cropped, one scale, never shrunk,
    // never black), then cross-fades once the new layout has drawn. The libraries the first fold loaded (TextInputUI,
    // AutoFillUI, AutoFillCore) were loaded at idle on run 176 (it did not shorten the first fold; removed).
    //
    // 12-23 (#40, #105; run 180: 0.8-2.75 s from the notice to the fade, three sizes on film, a zoom before the turn). Two
    // things changed.
    // One: the order. The system lays the app out at its new size inside the turn's own set-up (prof-posture-home, stall at
    // 55.85 s: 250 of 262 samples in _UIHostingView.layoutSubviews under _rotateWindowToOrientation), so nothing could move
    // until the whole new page was made, and then the turn's 0.3-0.4 s still had to play: the two times added up. Now the app
    // keeps its old size through that set-up (PostureHold, run 173's), so the turn starts at once over the still, and the
    // moment its animation has been handed to the render server the app is laid out at the new size, beneath the still, while
    // the turn plays. The two times overlap. (Run 173 held it until the turn reported done, 0.6-2.6 s; that was the fault.)
    // Two: the size. The still is the screen as it was, life size and centred, from the first frame to the last: a window
    // that turns takes it round with it, so there is no step at all, and what the old shape leaves uncovered in the new one
    // is the page's own ground (Windows Phone's black, Windows 8's colour), not a picture zoomed to cover it.
    //
    // 12-23, later (run 198, both reviews): one turn of three, upright to flat, still squeezed the page: Charts, posture-inner
    // 41.35-42.0. What each frame measures is the window's own shape on its way to 951 x 669, drawn into a screen still
    // upright (0.70 as wide, 1.42 as tall by 41.45), and only 0.25 s after that the system began to turn it. The window's
    // change is one animation, ours to run; the turn round it is the system's; the two begin together unless the system is
    // late, and nothing in the app can see that it is. So no picture of a page can be trusted to a turn: as the window begins
    // to change the page goes out of the still (60 ms, linear; the window is then 2 % on its way) and what turns is the
    // page's ground alone, soft colour that no shape can squeeze; the new layout fades in over that. And the ground is the
    // page's own, one colour of it read from the screen as it was (ground(of:)): Start's indigo stood in bands beside Charts and the
    // artist page turning back upright (88.0-88.7; posture-unfold-page 90.6-91.1), black on the way to flat. A fold, whose
    // window changes in one step with the display, keeps the page in its still as before, on that same ground.
    nonisolated static let leave = 0.06
    func begin(to size: CGSize, _ coordinator: UIViewControllerTransitionCoordinator) {
        PushTurn.shared.keysDown()
        guard let win = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
        let old = win.bounds.size
        // A small change (a keyboard, a bar) is no turn.
        guard abs(old.width - size.width) > 40 || abs(old.height - size.height) > 40 else { return }
        target = size
        turnAt = 0; freed = 0; endedAt = 0; firstFrame = 0; madeAt = 0
        serial += 1
        let id = serial
        lasts = min(1, max(0, coordinator.transitionDuration))
        if cover == nil {
            // The render server's own picture of the screen (no drawing on the main thread).
            guard let snap = win.snapshotView(afterScreenUpdates: false) else { return }
            let c = UIView(frame: win.bounds)
            let t0 = CACurrentMediaTime()
            c.backgroundColor = .black
            let g = Self.ground(of: win)
            g?.frame = c.bounds
            g?.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            if let g { c.addSubview(g) }
            let groundMs = (CACurrentMediaTime() - t0) * 1000
            bare = false
            c.isUserInteractionEnabled = true
            // The cover follows the window's bounds; the tick keeps the still centred in it.
            c.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            snap.bounds = CGRect(origin: .zero, size: old)
            snap.center = CGPoint(x: old.width / 2, y: old.height / 2)
            snap.isUserInteractionEnabled = false
            lastFit = ""; lastDrawn = ""
            c.addSubview(snap)
            win.addSubview(c)
            cover = c
            began = CACurrentMediaTime(); beganCPU = ThreadCPU.ms()
            HitchLog.shared.note(String(format: "posture still up %.0fx%.0f to %.0fx%.0f", old.width, old.height, size.width, size.height)
                                    + (g == nil ? ", no ground of its own" : String(format: ", on one colour of the page's own (%.0f ms)", groundMs)))
        } else {
            // A second notice for the same fold (the Duo's size, then its quarter turn): the same still, whole again.
            cover?.layer.removeAllAnimations(); cover?.alpha = 1
            if let c = cover { win.bringSubviewToFront(c) }
        }
        PostureHold.shared.hold(old)
        // Until the window turns: the screen exactly as it is.
        fit(win.bounds.size)
        // Run 185, both reviews (posture-unfold-page 95.6-96.35, posture-unfold-home 87.9-88.35): turning upright to flat, the
        // still stood squeezed sideways (the round cover an oval, black at both sides) for up to 0.75 s before the turn played.
        // What the frames show is the whole window, already 951 x 669, drawn into the screen while it was still upright:
        // the window's new shape had reached the screen before the system's turn. Two things of ours did that. This method
        // and the turn's own pass each sent what they had changed to the screen at once (CATransaction.flush), outside the
        // one change the system keeps in step with its turn; and the app was let go to its new size in the very next turn of
        // the main thread, where laying it out (0.5-1.8 s on the build's machine) held back everything the system needed
        // from the app to begin: the log's "turn done" came 0.3 s after that layout ended, every time, never during it. So
        // the 12-23 order (lay out while the turn plays) never overlapped anything; it only put the squeeze on screen.
        // Now nothing is sent early, and the app keeps its old size until the turn has played (its completion); the still,
        // life size and centred, goes round with the window, and the new layout is made under it straight after.
        coordinator.animate(alongsideTransition: { [weak self] _ in
            // The turn's own pass: the window has its new bounds now.
            guard let self, let w = self.cover?.window else { return }
            let quarter = TurnRule.quarter(old, w.bounds.size)
            if quarter { self.pageLeaves() }
            self.fit(w.bounds.size, animated: true)
            self.turnAt = CACurrentMediaTime()
            // The new page's ground and title alone are made while the turn plays, beneath the still, so they are there as it ends; what
            // the page holds is made after they are seen (UnderTurn.titles). The whole page made here held the turn itself up (run
            // 271), and made after it left bare ground (run 277). In the next turn of the main thread: the system's own set-up first.
            if quarter {
                DispatchQueue.main.async { [weak self] in
                    guard let self, id == self.serial, self.cover != nil, self.freed == 0 else { return }
                    UnderTurn.shared.titlesFirst(true)
                    self.free("its ground and title first")
                }
            }
        }, completion: { [weak self] c in
            // Called off half-way, the window is back in the shape it had: that is the one to lay the app out for.
            if c.isCancelled, let self, id == self.serial, let w = self.cover?.window { self.target = w.bounds.size }
            self?.turned(id)
        })
        listen()
        watch()
    }
    // Its own animation, begun with the window's: neither its length nor its curve is the turn's.
    private func pageLeaves() {
        guard !bare, let snap = still else { return }
        bare = true; bareAt = CACurrentMediaTime()
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 1; a.toValue = 0; a.duration = Self.leave; a.timingFunction = CAMediaTimingFunction(name: .linear)
        UIView.performWithoutAnimation { snap.alpha = 0 }
        snap.layer.add(a, forKey: "pageLeaves")
        HitchLog.shared.note(String(format: "posture page out of the turn at %.0f ms, its ground turns", (CACurrentMediaTime() - began) * 1000))
    }
    // Where the still's middle belongs in a window of this size: in the middle while the page is out of it and its ground turns;
    // else from the top left corner, where the page it fades into has its own title.
    private func spot(_ w: CGSize) -> CGPoint {
        guard let snap = still, !bare else { return CGPoint(x: w.width / 2, y: w.height / 2) }
        return TurnRule.stands(snap.bounds.size)
    }
    // Where the old page ends inside a larger window it runs out into its ground over its last stretch, never at a hard edge.
    private func soften(_ w: CGSize) {
        guard let snap = still, !bare else { return }
        let b = snap.bounds.size, wide = w.width > b.width + 2, tall = w.height > b.height + 2
        guard wide != tall else {
            // Larger both ways (an unfolding) or not at all: one mask can only run one way; the taller gap is the one seen.
            if wide { mask(snap, down: true) } else { snap.layer.mask = nil }
            return
        }
        mask(snap, down: tall)
    }
    private func mask(_ v: UIView, down: Bool) {
        let m = CAGradientLayer(), run: CGFloat = 90, length = down ? v.bounds.height : v.bounds.width
        guard length > run * 2 else { return }
        m.frame = v.bounds
        m.startPoint = .zero; m.endPoint = down ? CGPoint(x: 0, y: 1) : CGPoint(x: 1, y: 0)
        m.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        m.locations = [0, NSNumber(value: Double((length - run) / length)), 1]
        v.layer.mask = m
    }
    // The still itself, over its ground.
    private var still: UIView? { cover?.subviews.last }
    // One calm colour of the page's own: a point of its left margin, where a page has nothing but its ground, drawn over the whole
    // screen and a third darker, so a tile that happens to stand there never glares. Until run 207 it was the page in twelve
    // patches, drawn on the main thread at the notice (50 to 385 ms, while the system may already have turned the screen): over
    // Home and now playing they stood as blocks of orange and purple.
    private static func ground(of win: UIWindow) -> UIView? {
        let b = win.bounds
        guard let v = win.resizableSnapshotView(from: CGRect(x: 3, y: (b.height * 0.6).rounded(), width: 1, height: 1), afterScreenUpdates: false, withCapInsets: .zero) else { return nil }
        let shade = UIView(frame: v.bounds)
        shade.backgroundColor = UIColor(white: 0, alpha: 0.33)
        shade.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let box = UIView(frame: v.bounds)
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        box.addSubview(v); box.addSubview(shade)
        return box
    }
    // The app laid out at the window's own size, under the still.
    private func free(_ why: String) {
        guard cover != nil, freed == 0 else { return }
        freed = CACurrentMediaTime(); onTime = 0
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { PostureHold.shared.letGo() }
        NotificationCenter.default.post(name: PostureHold.ended, object: nil)
        HitchLog.shared.note(String(format: "posture %@, app let go at %.0f ms", why, (freed - began) * 1000))
    }
    // The still life size at its place in the window at its present shape (spot).
    private func fit(_ size: CGSize, animated: Bool = false) {
        guard let c = cover, let snap = still else { return }
        // Each change of the window under it logged (the films' check that the still has one size: "drawn" below never changes
        // but by the turn itself).
        let said = String(format: "%.0fx%.0f", size.width, size.height)
        if said != lastFit {
            lastFit = said
            HitchLog.shared.note(String(format: "posture still in %@ at %.0f ms", said, (CACurrentMediaTime() - began) * 1000))
        }
        let place = {
            c.frame = CGRect(origin: .zero, size: size)
            snap.center = self.spot(size)
        }
        // Inside the turn's animation block the still's place rides the system's own turn.
        if animated { place(); return }
        UIView.performWithoutAnimation {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            c.layer.removeAllAnimations(); if !self.bare { snap.layer.removeAllAnimations() }
            place()
            self.soften(size)
            CATransaction.commit()
        }
    }
    private func turned(_ id: Int) {
        guard id == serial, cover != nil else { return }
        endedAt = CACurrentMediaTime()
        HitchLog.shared.note(String(format: "posture turn done after %.0f ms", (CACurrentMediaTime() - began) * 1000))
        // In the next turn of the main thread, so the turn's own end is on screen before the layout takes the thread.
        DispatchQueue.main.async { [weak self] in if self?.serial == id { self?.free("turn done") } }
    }
    // The app sent away in the middle of a turn hears no more of it, and no frame comes to end it by: the app is let go and what
    // stands over it is taken off at once, so what is there when it comes back is the page itself.
    private var listens = false
    private func listen() {
        guard !listens else { return }
        listens = true
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PostureStill.shared.end("the app was sent away") }
        }
    }
    private func end(_ why: String) {
        guard let c = cover else { return }
        free(why)
        serial += 1
        link?.invalidate(); link = nil
        cover = nil
        downAt = CACurrentMediaTime()
        c.removeFromSuperview()
        UnderTurn.shared.titlesFirst(false)
        HitchLog.shared.note(String(format: "posture ended after %.0f ms: %@", (CACurrentMediaTime() - began) * 1000, why))
    }
    private func watch() {
        guard cover != nil else { return }
        lastTick = 0; onTime = 0
        link?.invalidate()
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }
    @objc private func tick(_ l: CADisplayLink) {
        let now = CACurrentMediaTime()
        let period = max(l.targetTimestamp - l.timestamp, 1.0 / 120)
        if freed > 0, lastTick > 0, now - max(lastTick, freed) > 0.05 { madeAt = now }
        if lastTick > 0 { onTime = now - lastTick < period * 1.6 ? onTime + 1 : 0 }
        lastTick = now
        let win = cover?.window
        let sized = win.map { abs($0.bounds.width - target.width) < 2 && abs($0.bounds.height - target.height) < 2 } ?? true
        if !bare, let snap = still, let c = cover, let ps = snap.layer.presentation(), let wl = c.window?.layer.presentation() {
            // The still's corners in the screen's space: whatever moves them (this fit, the window's bounds, the system's turn).
            let r = ps.convert(ps.bounds, to: wl)
            let said = String(format: "%.0fx%.0f", r.width, r.height)
            if said != lastDrawn { lastDrawn = said; HitchLog.shared.note(String(format: "posture still drawn %@ at %.0f ms", said, (now - began) * 1000)) }
        }
        if TurnRule.givesUp(since: now - began) { end("the turn never ended"); return }
        // At its place in the window as it now is (the cover follows the window's size; the scale never changes here).
        if let c = cover, let w = win, let snap = still,
           abs(c.bounds.width - w.bounds.width) > 0.5 || abs(c.bounds.height - w.bounds.height) > 0.5
            || abs(snap.center.x - spot(w.bounds.size).x) > 0.5 || abs(snap.center.y - spot(w.bounds.size).y) > 0.5 { fit(w.bounds.size) }
        // The window at its new size with no turn announced (a change of display brings no animation), or a turn never begun:
        // the app let go now, so it can never be left at its old size.
        // (A turn that was begun is let go by its own completion, or by its length should that be late. Run 200, folded: the limit
        // was 1.2 s from the notice, and on now playing the system's set-up alone took 0.8 to 1.2 of them, so the app was laid
        // out in the middle of the turn, and the turn's word waited behind that. It counts from the turn's beginning now.)
        let ran = turnAt > 0 ? now - turnAt : nil
        if freed == 0 {
            if let why = TurnRule.letGo(ended: false, sized: sized, since: now - began, ran: ran, lasts: lasts), endedAt == 0 { free(why) }
            return
        }
        // The fade as soon as the new layout is on screen (the first frame made, the hub's late second pass, and one more) and the
        // turn is over: TurnRule.comesIn. A late word from the system holds nothing up.
        if firstFrame == 0 { firstFrame = now }
        guard TurnRule.comesIn(freed: now - freed, frames: now - firstFrame, onTime: onTime, ended: endedAt > 0, sized: sized, ran: ran, lasts: lasts, quarter: bare) else { return }
        l.invalidate(); link = nil
        guard let c = cover else { return }
        cover = nil
        downAt = now + Self.fade
        if bare {
            let made = max(madeAt, firstFrame)
            HitchLog.shared.note(String(format: "posture empty ground %.0f ms, %.0f of it after the turn's word: the title and ground made in %.0f", (now - bareAt - Self.leave) * 1000,
                                        endedAt > 0 ? (now - endedAt) * 1000 : 0, (made - freed) * 1000) + (endedAt == 0 ? "; the turn's word still not in" : ""))
        }
        // And on his own phone, where no film is: how long from the notice to the new page's fade, and what it was made of.
        if MotionProbe.shared.on {
            let old = still?.bounds.size ?? .zero
            MotionProbe.shared.add(["at": Date(), "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?", "kind": "posture", "screen": MotionProbe.screen,
                                    "from": "\(Int(old.width))x\(Int(old.height))", "to": "\(Int(target.width))x\(Int(target.height))",
                                    "ms": ((now - began) * 1000).rounded(), "turn_ms": ((freed - began) * 1000).rounded(), "made_ms": ((max(madeAt, firstFrame) - freed) * 1000).rounded()])
        }
        HitchLog.shared.note(String(format: "posture fade after %.0f ms (%.0f ms from the app let go) cpu %.0f ms", (now - began) * 1000, (now - freed) * 1000, ThreadCPU.ms() - beganCPU))
        UIView.animate(withDuration: bare ? Self.titleIn : Self.fade, delay: 0, options: [.curveLinear, .allowUserInteraction]) { c.alpha = 0 } completion: { _ in c.removeFromSuperview() }
        // On its way to the screen, then what the page holds.
        CATransaction.flush()
        if UnderTurn.shared.titles {
            let shown = CACurrentMediaTime()
            DispatchQueue.main.async {
                UnderTurn.shared.titlesFirst(false)
                // Twice round: what it holds is laid out by then.
                DispatchQueue.main.async { DispatchQueue.main.async { HitchLog.shared.note(String(format: "posture what the page holds made in %.0f ms, under its title", (CACurrentMediaTime() - shown) * 1000)) } }
            }
        }
        // What the main thread was at through the turn, written out while it is still known (films only): unasked for, the new page's
        // making was in no log (run 271).
        let turned = began
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { StallSampler.shared.flush(since: turned) }
        // The posture he is in now gets its picture of Home for the next opening, if it has none (LFMLaunch.swift).
        LaunchPicture.shared.settle()
        // And its bar read, once all is still.
        BarClock.shared.sizeChanged()
    }
}
// Told before the window changes size: a child of the root hosting controller, which hands viewWillTransition down.
struct PostureWatch: UIViewControllerRepresentable {
    final class Controller: UIViewController {
        override func loadView() { let v = UIView(); v.isUserInteractionEnabled = false; v.backgroundColor = .clear; view = v }
        override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
            super.viewWillTransition(to: size, with: coordinator)
            PostureStill.shared.begin(to: size, coordinator)
        }
    }
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ c: Controller, context: Context) {}
}
#else
struct PostureWatch: View { var body: some View { Color.clear } }
#endif
