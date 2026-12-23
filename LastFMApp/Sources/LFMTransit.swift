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
// at rest, handed down as `restSide`, and every reader of the side insets (the pivot, a page, the panorama, the W8 hub,
// the application bar) takes them instead of the live ones while a swipe moves it. A page first seen under the swipe
// (home built deep) takes the window's.
private struct RestSideKey: EnvironmentKey { static let defaultValue: EdgeInsets? = nil }
extension EnvironmentValues {
    var restSide: EdgeInsets? { get { self[RestSideKey.self] } set { self[RestSideKey.self] = newValue } }
}
extension EdgeInsets {
    // These insets with the sides taken from the page's rest, when it is held.
    func sides(_ rest: EdgeInsets?) -> EdgeInsets {
        guard let rest else { return self }
        return EdgeInsets(top: top, leading: rest.leading, bottom: bottom, trailing: rest.trailing)
    }
}

// Held while the edge swipe moves the page (`restSide` set, as the window's insets, a fallback only). Each reader keeps
// the insets it read last at rest (RestInsets) and lays out from those while held: run 93 showed a reading taken from a
// view that ignores the safe area is all zeros, and the window's own insets aren't every reader's (a pane open flat).
struct RestsWhileMoving: ViewModifier {
    let name: String
    private var transit = NavTransit.shared
    // Held on for 0.35 s after the move ends (run 104, edge-back-open: let go the moment the move reported done, every page
    // that reads the sides was rebuilt on the main thread (530-785 ms) right while UIKit finished the slide, so the page
    // vanished in one frame, and the hub took the not-yet-settled insets for six frames, its title 45 pt off, then snapped).
    @State private var grace = false
    init(name: String) { self.name = name }
    func body(content: Content) -> some View {
        let held = transit.active && transit.underFinger
        content
            .environment(\.restSide, held || grace ? Win.insets : nil)
            .onChange(of: held) { _, h in
                guard !h else { return }
                grace = true
                Task { @MainActor in try? await Task.sleep(nanoseconds: 350_000_000); grace = false }
            }
    }
}
@MainActor final class RestInsets {
    private var kept: EdgeInsets?
    // The insets to lay out from: the live ones at rest (kept), the kept ones while held.
    func read(_ live: EdgeInsets, held: EdgeInsets?) -> EdgeInsets {
        guard let held else { kept = live; return live }
        return kept ?? live.sides(held)
    }
}
extension View {
    func restsWhileMoving(_ name: String) -> some View { modifier(RestsWhileMoving(name: name)) }
}

extension Win {
    // The window's safe area: it never moves with a page.
    @MainActor static var insets: EdgeInsets {
        #if canImport(UIKit)
        guard let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return EdgeInsets() }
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
@MainActor @Observable final class BarClock {
    static let shared = BarClock()
    private(set) var tick = 0
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored var kept: (size: CGSize, rect: CGRect?)?
    func sizeChanged() {
        job?.cancel()
        job = Task { @MainActor in
            for wait in [0.35, 0.55] {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
                if Task.isCancelled { return }
                refresh()
            }
        }
    }
    func refresh() {
        let size = Win.bounds.size
        let live = TopBar.liveAcross()
        if kept?.size != size || kept?.rect != live { kept = (size, live); tick += 1 }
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
    static let panelOffset: CGFloat = 364, panel = 0.55
    static func stagger(_ i: Int) -> Double { min(0.333, Double(max(0, i)) * 0.083) }
    static func decelerate(_ d: Double) -> Animation { .timingCurve(0.1, 0.9, 0.2, 1, duration: d) }
    #if canImport(UIKit)
    static var curve: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.1, 0.9, 0.2, 1) }
    #endif
    // Windows 8 while the window is landscape (open flat, folded sideways); WP7/Zune upright and folded.
    @MainActor static var on: Bool { let b = Win.bounds; return b.width > b.height }
}

// WinJS pointerDown / pointerUp: what's pressed sinks to 97.5 % and comes back, 167 ms each on the decelerate curve.
struct W8Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? W8.pressScale : 1)
            .animation(W8.decelerate(W8.press), value: configuration.isPressed)
    }
}

// Windows 8 Start's press (F22, warden #37): the tile tips toward the finger, the side under it in, and sinks at the
// centre to WinJS's 97.5 %. No recogniser per tile (run 118/121: one each cost the pans and crashed): where the finger came
// down is the window's own touch clock, and the tile's frame is read once, at the press, from a plain UIView probe.
// Angle up to ~10° at a corner [recalled from the Windows 8 shell; tune by eye].
struct W8TiltPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { W8TiltBody(label: configuration.label, pressed: configuration.isPressed) }
}
// Where Windows 8's pressable tiles are, for the press drawn in the render server at the tap (PushTurn): the probes of every
// W8TiltPress on screen, weakly held; the smallest one under the finger.
@MainActor enum W8Pressed {
    private static let boxes = NSHashTable<FrameBox>.weakObjects()
    static func add(_ b: FrameBox) { boxes.add(b) }
    static func frame(at p: CGPoint) -> CGRect? {
        #if canImport(UIKit)
        guard Date().timeIntervalSince(TouchClock.shared.lastTouch) < 2 else { return nil }
        return boxes.allObjects.compactMap { b -> CGRect? in let f = b.frame; return f.width > 0 && f.contains(p) ? f : nil }
            .min { $0.width * $0.height < $1.width * $1.height }
        #else
        return nil
        #endif
    }
}
private struct W8TiltBody<L: View>: View {
    let label: L
    let pressed: Bool
    @State private var box = FrameBox()
    @State private var tip = CGVector.zero
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        let on = pressed && !still
        let off = min(1, hypot(tip.dx, tip.dy) / sqrt(2) * 1.25)
        label
            .background(FrameProbe(box: box).allowsHitTesting(false).accessibilityHidden(true))
            .onAppear { W8Pressed.add(box) }
            .scaleEffect(on ? 1 - (1 - off) * (1 - W8.pressScale) : 1)
            .rotation3DEffect(.radians(on ? 0.17 * off : 0), axis: (x: -tip.dy, y: tip.dx, z: 0), perspective: on ? 0.5 : 0)
            .animation(W8.decelerate(W8.press), value: on)
            .onChange(of: pressed) { _, p in
                guard p else { return }
                #if canImport(UIKit)
                let f = box.frame, d = TouchClock.shared.downPoint
                guard f.width > 0, f.height > 0, f.insetBy(dx: -8, dy: -8).contains(d) else { tip = .zero; return }
                tip = CGVector(dx: max(-1, min(1, (d.x - f.midX) / (f.width / 2))), dy: max(-1, min(1, (d.y - f.midY) / (f.height / 2))))
                #endif
            }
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
    // Quiet for a while (0.45 s): what a page holds back below its fold (AfterTurn) is built only now, after its figures'
    // entrance has played, so that build never lands on the entrance's frames.
    private(set) var calm = true
    func busy() { serial += 1; quietNow = false; if quiet { quiet = false }; if arriving { arriving = false }; if calm { calm = false } }
    func arrive(at t: CFTimeInterval) { arrivingAt = t; if !arriving { arriving = true } }
    // Quiet again once this long has passed (the turn's own remaining time), unless another turn began meanwhile.
    func quiet(after s: Double) {
        let id = serial
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { [weak self] in
            // Inside an animation (WinJS fadeIn, 250 ms linear), so what waited fades in rather than cutting in (run 103 gate).
            // Not inside an animation: that made every change in the same update animate, and a whole page dimmed and came
            // back as its lists arrived (run 105, tap-artist-portrait 25.60-25.80 s). AfterTurn's own transition fades in what
            // waited.
            MainActor.assumeIsolated {
                if let self, self.serial == id, !self.quiet { self.quietNow = true; self.quietAt = CACurrentMediaTime(); self.quiet = true }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                MainActor.assumeIsolated {
                    if let self, self.serial == id, self.quiet, !self.calm { self.calm = true }
                }
            }
        }
    }
    // Waits until no page is turning (polled: callers are a page's tasks, never a frame).
    static func settled() async { while !(await MainActor.run { TurnState.shared.quiet }) { try? await Task.sleep(nanoseconds: 50_000_000) } }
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

// WP7's list entrance for what comes after its page is already on screen (run 172 review item 9 and P2: Charts stood as a
// bare header 0.8 s, then its figures and ten rows cut in on one frame). Made while the thing that brought it is new
// (`until`), each part rises 28 pt and fades in over 0.35 s on WP7's ExponentialEase out, 20 ms after the one above it;
// made later (scrolled to, turned to) it is simply there. Decided once, when the part is first made.
// A part taking a ghost's place (rise 0: Charts' rows over its ghost ranks, run 174 review #90) fades in where it stands,
// quicker, so the ghost's fade-out and its fade-in cross and nothing moves.
struct ArrivesLate: ViewModifier {
    let index: Int
    var rise: CGFloat = 28
    @State private var entering: Bool
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var still
    init(until: Date, index: Int, rise: CGFloat = 28) { self.index = index; self.rise = rise; _entering = State(initialValue: Date() < until) }
    func body(content: Content) -> some View {
        let hidden = entering && !shown && !still
        content
            .entranceLayer()
            .opacity(hidden ? Enters.hiddenAlpha : 1)
            .offset(y: hidden ? rise : 0)
            .onAppear {
                guard entering, !shown else { return }
                let a: Animation = rise == 0 ? .linear(duration: 0.22).delay(Double(min(index, 12)) * 0.015)
                                             : .timingCurve(0.17, 1, 0.42, 1, duration: 0.35).delay(Double(min(index, 12)) * 0.02)
                withAnimation(a) { shown = true }
            }
    }
}

// One entrance for a page's figures (run 173 review, #34/#90: folded the artist page landed with its title and six faint
// labels and no figures for 0.5 s, then every figure cut in; Charts stood as a bare header). WP7's list entrance: a figure
// and its label are one part, hidden (its place kept) until both the page has landed and its value is known; then it rises
// 24 pt and fades in over 0.35 s on ExponentialEase(6) out, 30 ms after the part before it. A value that comes later joins
// the entrance from wherever it has got to (a short delay, the same rise), never cut in. A part made long after its page
// landed (scrolled to, a lazy row) is simply there; so is one drawn off screen (warm) or with Reduce Motion.
struct Enters: ViewModifier {
    let index: Int
    let ready: Bool
    @State private var shown: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.offscreen) private var offscreen
    init(index: Int, ready: Bool) {
        self.index = index; self.ready = ready
        let t = TurnState.shared
        _shown = State(initialValue: ready && t.quietNow && CACurrentMediaTime() - t.quietAt > Self.window)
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
        // In once the page is coming in (its turn-in has begun) or has landed.
        let open = t.quiet || t.arriving
        let on = shown || offscreen || (still && ready && open)
        content
            .entranceLayer()
            .opacity(on ? 1 : Self.hiddenAlpha)
            .offset(y: on || still ? 0 : 24)
            .onAppear { decide(open) }
            .onChange(of: ready) { _, _ in decide(open) }
            .onChange(of: open) { _, o in decide(o) }
    }
    private func decide(_ open: Bool) {
        guard !shown, ready, open else { return }
        let t = TurnState.shared
        let now = CACurrentMediaTime()
        // The figures 30 ms apart, then the tide and the songs 50 ms after them in turn (run 179 review #34 U: rank, dates,
        // tide and songs arrived in one frame): a cascade figures -> tide -> songs.
        let i = max(0, index)
        let stagger = i < 8 ? Double(i) * 0.03 : 0.21 + Double(min(i - 7, 4)) * 0.05
        let delay: Double
        if !t.quietNow {
            // Coming in now: with the turn-in, from its first frame, each part 30 ms after the one before (WP7's feather).
            delay = max(0, t.arrivingAt - now) + 0.02 + stagger
        } else {
            let since = now - t.quietAt
            // Landed just now: the staggered entrance; later: a short one, so a late value still rises into its place.
            delay = since < 0.4 ? stagger : min(0.09, Double(max(0, index % 4)) * 0.03)
        }
        withAnimation(.timingCurve(0.17, 1, 0.42, 1, duration: 0.35).delay(delay)) { shown = true }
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
        return !UIAccessibility.isReduceMotionEnabled && UserDefaults.standard.string(forKey: "pushTurn") != "NO"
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
    // Continuum (WinJS's phone set, fable-audit-1209 fix 9): a named thing tapped (an artist, album or song row) lifts out
    // and the page grows in from half size. Set by Opens just before it opens; used once.
    var continuumFrom: CGRect? { didSet { continuumAt = CACurrentMediaTime() } }
    private var continuumAt: CFTimeInterval = 0
    private var continuum: CGRect?
    private var itemShot: UIView?
    // When the turn-out began, if it began at the tap (WP7 folded and upright, not continuum).
    private var outAt: CFTimeInterval?
    // Continuum's whole page-out was run at the tap (not a hold to finish later).
    private var continuumOutAll = false
    // Where the tapped name was flown at the tap (the new page's title as guessed), if it was.
    private var flown: CGRect?
    // Where a page's title lies in the window, by window size: learnt from each page opened and from the pages drawn off
    // screen (OffscreenWarm), so continuum can fly the name to it at the tap, before the page is built.
    static var titleGuess: [String: CGRect] = [:]
    static func sizeKey(_ s: CGSize) -> String { "\(Int(s.width))x\(Int(s.height))" }
    // When the W8 exitPage begun at the tap is over.
    private var exitEnds: CFTimeInterval = 0
    // How soon after the tap the screen first changes (seconds), for the log.
    private var firstMotion: CFTimeInterval?
    // WP7's dark moment between the turn-out and the turn-in (study: ~0.15 s measured; the audit's budget ≤ 0.15 s).
    // Run 100 measured 0.18-0.2 s of black with 0.1 here: the turn-out's ease-in fade leaves the still all but gone for its
    // last ~0.1 s, so that tail is already the dark moment; 0.03 more brings it to ~0.13 s, WP7's measured ~0.15.
    nonisolated static let dark = 0.03

    func forward(_ what: String, waitsForPage: Bool = false, _ move: @escaping () -> Void) { run(what, out: 50, in: -80, waits: waitsForPage, move) }
    func back(_ move: @escaping () -> Void) { run("back", out: -80, in: 50, waits: false, move) }
    // A detail page has its own figures laid out: it may turn in.
    func pageReady() { if busy, readyAt == nil { readyAt = CACurrentMediaTime() } }

    private func run(_ what: String, out: CGFloat, in angle: CGFloat, waits: Bool, _ move: @escaping () -> Void) {
        let enteredAt = CACurrentMediaTime(), enteredAtCPU = ThreadCPU.ms()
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
        guard let snapshot = (pageView ?? win).snapshotView(afterScreenUpdates: false) else { move(); return }
        busy = true
        TurnState.shared.busy()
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
        let bands = W8.on ? [box.bounds] : Self.bands(box.bounds)
        for r in bands {
            let still = bands.count == 1 ? snapshot : (win.resizableSnapshotView(from: r, afterScreenUpdates: false, withCapInsets: .zero) ?? UIView())
            still.layer.anchorPoint = CGPoint(x: 0, y: 0.5)
            if bands.count == 1, let pv = pageView { still.frame = pv.convert(pv.bounds, to: win) } else { still.frame = r }
            still.isUserInteractionEnabled = false
            box.addSubview(still)
        }
        let still = box.subviews.first ?? snapshot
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
        continuum = (what == "page" && !w8) ? tapped : nil
        continuumFrom = nil
        // The tapped row cut from the picture already taken, not a second render-server picture (run 176,
        // tap-artist-portrait: the tap's two pictures were 79 of the 243 samples in its 785 ms stall, waiting on the render
        // server, before the page was even begun).
        if let f = continuum, let shot = Self.piece(of: snapshot, f, in: win) ?? win.resizableSnapshotView(from: f, afterScreenUpdates: false, withCapInsets: .zero) {
            // The tapped row, over the leaving page, ready to lift away.
            shot.frame = f
            shot.isUserInteractionEnabled = false
            win.addSubview(shot)
            itemShot = shot
            // Lifted OUT of the list (run 179 review #35, tap-artist-portrait 18.35-18.45: the row drawn twice, the copy flying
            // while the original turned away with the page): the leaving picture has a hole where the row was from the frame
            // the copy appears, so the row exists once.
            // Run 180 (tap-artist 21.88-21.98): a hole showed black through the turning picture once the copy rose. The row's
            // place is covered with the page's own ground instead, a column from just beside the row stretched across it, so the
            // picture turns away with an empty slot in it, never a black box.
            Self.groundOver(still, f, snapshot: snapshot, in: win)
        } else { continuum = nil }
        if w8 {
            // WinJS runs exitPage at pointer-up, not once the next page is built (run 116 gate: open flat the hub tap sat
            // 1.17 s on the tapped screen). The still fades now over W8's ground colour, not black (two black frames
            // between the pages, tap-artist-open); the page enters over the same colour once it's ready.
            sh.backgroundColor = UIColor(W8Theme.shared.pair.background)
            // Planned 0.2 s after the tap, as the WP7 out is (run 157 review: begun at once, a slow page left 0.35 s of bare
            // violet then landed as a hole); a page ready sooner takes it at once (turn() drops the plan).
            // Later open flat (0.45 s): WinJS's pointerDown has already sunk the tile at the touch, and a page built in that
            // time enters right after its exit with no bare ground at all (run 157 walk-hub-open: 2.5 s of bare violet).
            // Held, not faded, until the page is built (run 165 review A, #38/#34: open flat Start's hero to now playing
            // faded at 0.3-0.45 s and left 3.4 s of bare indigo while the hub was made; the review's ask: keep the old hub
            // on screen until the new one is built, then cross). The screen still answers at the tap: it dims slowly
            // toward 80 % over the wait, a motion that keeps going rather than a dim that stands, and exitPage runs from
            // wherever that is once the page is in (turn()); the page then enters as its exit ends.
            // No dim that stands (run 173 review, #33: open flat a violet tint stood 0.55 s before anything turned): the old
            // page stays whole until the new one is built, then the new one enters over it (turn()), so no bare ground shows.
            exitEnds = .greatestFiniteMagnitude
            outAt = nil
            firstMotion = nil
            // WinJS's pointerDown on the item he tapped, at the tap (run 164 review, blocker 2: open flat nothing changed for
            // ~0.5 s after the tap): the row sinks to 97.5 % over 167 ms on cubic-bezier(0.1, 0.9, 0.2, 1) and stays sunk
            // until the exit fades it with the page.
            // And tips toward the finger as Windows 8 Start's press does (run 176 review, #37/B: no tilt in any frame open flat;
            // the SwiftUI tilt needs main-thread frames, and the main thread is building the page from the lift on). In the
            // render server, so it plays through the build; a Start tile too (its frame from the press probes, W8Pressed).
            let down = TouchClock.shared.downPoint
            if let f = tapped ?? W8Pressed.frame(at: down), let row = Self.piece(of: snapshot, f, in: win) ?? win.resizableSnapshotView(from: f, afterScreenUpdates: false, withCapInsets: .zero) {
                row.frame = still.convert(f, from: win)
                row.isUserInteractionEnabled = false
                // The ground under the pressed thing (run 179 review #37: no press seen open flat; the sunk piece lay over the
                // row still drawn in the picture, so the sink and tilt showed nothing): the original covered by the hub's ground,
                // so the piece visibly sinks and tips away from its place.
                let patch = UIView(frame: row.frame)
                patch.backgroundColor = UIColor(W8Theme.shared.pair.background)
                patch.isUserInteractionEnabled = false
                still.addSubview(patch)
                still.addSubview(row)
                still.bringSubviewToFront(row)
                let a = CABasicAnimation(keyPath: "transform")
                a.fromValue = CATransform3DIdentity
                a.toValue = Self.pressTilt(f, at: down)
                a.beginTime = CACurrentMediaTime() + 0.005; a.duration = 0.167
                a.timingFunction = CAMediaTimingFunction(controlPoints: 0.1, 0.9, 0.2, 1)
                a.fillMode = .both; a.isRemovedOnCompletion = false
                row.layer.add(a, forKey: "pointerDown")
                firstMotion = 0.005
            }
        }
        if !w8 {
            // The screen answers at the tap (run 150 review A1): WP7's turnstile out, or continuum's page out (the tapped
            // row stays whole over it until the page is ready).
            // Planned 0.2 s after the tap (run 157 review: begun at once, a slow page left 0.6-0.8 s of black after it); a page
            // ready sooner takes the turn at once (turn() drops the plan). Either way the screen moves within WP7's 300 ms.
            // Continuum answers at the tap (run 164 review, blocker 2: 0.5-0.6 s before anything moved): the page around the
            // tapped row dims and waits under it, which is never black, so it needn't wait for the page. The turnstile's swing
            // is planned 0.1 s on, so a page built quickly still meets it without a dark wait.
            let at = CACurrentMediaTime() + (continuum == nil ? Self.outDelay : Self.holdDelay)
            outAt = at
            if continuum == nil { turnOut(box, at: at) } else {
                // Continuum runs whole from the touch-up (run 173 review, #33: a dimmed page stood 0.55-0.8 s under the row
                // while the page was built): the page around the row goes (1 → 1.1 and gone, 120 ms), and the name flies to
                // where the new page's title will be (known from the page drawn off screen, or the last one opened at this
                // size) and rests there as the page's title until the page grows in around it.
                Self.continuumOut(box, at: at)
                continuumOutAll = true
                if let item = itemShot, let tw = Self.titleGuess[Self.sizeKey(win.bounds.size)] {
                    flyItem(item, to: tw, at: at + 0.08)
                    flown = tw
                }
            }
            firstMotion = at - CACurrentMediaTime()
            HitchLog.shared.note("turn \(what) out at tap")
        }

        // The first frame that changes after the tap, for the films' tap-to-motion (the "moves at" line below is when the
        // new page itself starts to come in).
        if let m = firstMotion { HitchLog.shared.note(String(format: "turn %@ answers at %.0f ms", what, (CACurrentMediaTime() - started + m) * 1000)) }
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
        if now - moved > 1.0 { turn(nav.topViewController, now); return }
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
        if onTime < 2, now - foundAt < 0.08 { return }
        // A detail page: its own figures first (0.25 s at most), so it turns in whole.
        // 0.35 s at most (open upright his figures came after 0.25 s and the picture showed dashes, run 113); with the
        // turn-out begun at the tap, no longer than WP7's dark moment past it (black ≤ 0.15 s, 12-02 ruling).
        // Continuum waits dimmed under the tapped row, never on black: it takes the page's own figures (0.35 s at most past
        // its first frame) whatever the time (run 164 review, blocker 1: upright the artist page turned in hollow, its plays,
        // rank, tide and songs cut in after it landed).
        let darkLeft = continuum != nil || (outAt.map { now < $0 + Self.outTime + 0.12 } ?? true)
        if waits, readyAt == nil, now - foundAt < 0.35, darkLeft { return }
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
            // WinJS exitPage on the still (117 ms fade, linear), then enterPage on the page: from 100 pt right (left for a
            // Back), the move 1.0 s and the fade 0.17 s on the decelerate curve.
            // The still faded at the tap; the ground colour moves under the page, so the page's slide in from 100 pt never
            // shows what lies behind the stack.
            // The exit planned for later was dropped (the page came first): it runs now, the page enters as it ends.
            // Exit and enter overlap (run 173 review, #38 and A: 0.2 s of bare indigo, the still was taken off the screen the
            // moment its exit was planned, and the page entered only after the exit's time): the old page stays whole UNDER
            // the entering page, which slides in and fades up over it, and fades out beneath it once the page is opaque. The
            // ground colour lies under both, so the only ground ever seen is the slide's last few points at the left edge.
            outAt = nil
            let begin = t0
            // The hub seen leaving first (run 179 review #38 O, tap-artist-open 22.55: gone in one frame under the page's 0.17 s
            // fade): WinJS's exitPage plays 80 ms of its 117 ms before enterPage begins, as Windows 8.1's navigation sequenced
            // them, the page then entering over the last of it.
            let enterAt = begin + 0.08
            var edge: UIView?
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
                    // The hub leaves by its exit while the page enters over it (run 176 review, B: the hub cut to the artist
                    // page with no exit): WinJS exitPage, 117 ms linear, from the tap's press state, beneath the page.
                    Self.exitPage(box, at: begin)
                    // Not faded beneath the page any more (run 174 review: a 1-2 px violet line down the left edge 22.80-23.00,
                    // the ground showing in the slide's last points once the old page had faded): it stays whole under the
                    // entering page and goes when the slide is over, when nothing of it shows.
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
                let strip = edge
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0, enterAt - CACurrentMediaTime()) + W8.enterPageMove) { sh?.removeFromSuperview(); still?.removeFromSuperview(); strip?.removeFromSuperview() }
            } else {
                sh?.removeFromSuperview(); still?.removeFromSuperview()
            }
            if let layer = vc?.view.layer {
                let m = CABasicAnimation(keyPath: "transform.translation.x")
                m.fromValue = (label == "back" ? -1 : 1) * W8.enterPageOffset; m.toValue = 0
                m.beginTime = enterAt; m.duration = W8.enterPageMove
                m.timingFunction = W8.curve; m.fillMode = .backwards
                m.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
                let o = CABasicAnimation(keyPath: "opacity")
                o.fromValue = 0; o.toValue = 1
                o.beginTime = enterAt; o.duration = W8.enterPageFade
                o.timingFunction = W8.curve; o.fillMode = .backwards
                layer.add(m, forKey: "enterPageMove"); layer.add(o, forKey: "enterPageFade")
                if let e = edge {
                    // Moves with the page, fades with it (Back slides from the left: the strip is only for a forward entry).
                    if label == "back" { e.removeFromSuperview() } else {
                        e.layer.add(m.copy() as! CAAnimation, forKey: "enterPageMove"); e.layer.add(o.copy() as! CAAnimation, forKey: "enterPageFade")
                    }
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
        if continuum != nil, let box = still, let v = vc?.view, let win = v.window {
            // WinJS continuum (phone): the page out, scale 1 → 1.1 and faded, 120 ms; the tapped item lifts away (down and
            // faded) over 152 ms; the new page in from half size, 350 ms on cubic-bezier(0.33, 0.18, 0.11, 1), its
            // opacity up with it.
            let ease = CAMediaTimingFunction(controlPoints: 0.33, 0.18, 0.11, 1)
            func anim(_ key: String, _ from: Any, _ to: Any, _ begin: CFTimeInterval, _ d: Double, _ f: CAMediaTimingFunction) -> CABasicAnimation {
                let a = CABasicAnimation(keyPath: key); a.fromValue = from; a.toValue = to
                a.beginTime = begin; a.duration = d; a.timingFunction = f
                a.fillMode = .both; a.isRemovedOnCompletion = false
                a.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
                return a
            }
            // The page around the item went at the tap (A1); else it goes now.
            // Begun at the plan: it waits dimmed; it finishes now (80 ms). Else the whole out runs now (120 ms).
            let itemAt: CFTimeInterval
            let startedOut = outAt ?? t0
            if continuumOutAll, let o = outAt { itemAt = max(t0, o + 0.12) }
            else if outAt != nil { Self.continuumOutFinish(box, at: t0); itemAt = t0 + 0.08 }
            else { Self.continuumOut(box, at: t0); itemAt = t0 + 0.12 }
            outAt = nil
            continuumOutAll = false
            // The tapped item stays whole while the page around it goes (fidelity-audit-1214 F25: it faded with the page, so
            // the eye lost the name), then leaves on its own once the page has gone.
            // Where the new page's title will be, in window points (TitleProbe), if it is on this page.
            // Found in the page's own views (run 164 review, blocker 3: folded the one global probe pointed at another page's
            // title, so the row faded where it was and the page only grew in, an iOS zoom).
            let titleView = TitleMarkView.find(in: v)
            let titleWin: CGRect? = titleView.map { $0.convert($0.bounds, to: nil) }
            if let tw = titleWin { Self.titleGuess[Self.sizeKey(win.bounds.size)] = tw }
            let guessed = flown
            flown = nil
            // Flown at the tap: the page grows in around the name as soon as the page is out, and the title takes over from
            // the name where it rests (or as it arrives, if the page was quicker).
            let flewEnds = flownEnds
            if let item = itemShot, guessed != nil {
                if let tw = titleWin, let g = guessed, abs(tw.minX - g.minX) > 1.5 || abs(tw.minY - g.minY) > 1.5 || abs(tw.height - g.height) > 1.5 {
                    // The guess was off (a first page at this size): the name moves on to the real title from where it is.
                    let f = item.frame
                    let k = max(0.6, min(3.0, tw.height / max(1, f.height)))
                    let pres = item.layer.presentation()
                    let px = (pres?.value(forKeyPath: "transform.translation.x") as? CGFloat) ?? 0
                    let py = (pres?.value(forKeyPath: "transform.translation.y") as? CGFloat) ?? 0
                    let pk = (pres?.value(forKeyPath: "transform.scale") as? CGFloat) ?? 1
                    let fly = CAMediaTimingFunction(controlPoints: 0.33, 0.18, 0.11, 1)
                    item.layer.add(anim("transform.translation.x", px, tw.minX - f.minX, t0, 0.15, fly), forKey: "cItemX")
                    item.layer.add(anim("transform.translation.y", py, tw.minY - f.minY, t0, 0.15, fly), forKey: "cItemY")
                    item.layer.add(anim("transform.scale", pk, k, t0, 0.15, fly), forKey: "cItemK")
                }
            }
            if let item = itemShot, guessed == nil {
                if let tw = titleWin {
                    // The name carried to the title (warden #35, "continuum carrying the name"): the tapped row flies from its
                    // place to the title's, its top-left onto the title's, grown to the title's height, and gives way to the
                    // title as it flips in.
                    let f = item.frame
                    let k = max(0.6, min(3.0, tw.height / max(1, f.height)))
                    item.layer.anchorPoint = .zero; item.layer.position = f.origin
                    let fly = CAMediaTimingFunction(controlPoints: 0.33, 0.18, 0.11, 1)
                    item.layer.add(anim("transform.translation.x", 0, tw.minX - f.minX, itemAt, 0.3, fly), forKey: "cItemX")
                    item.layer.add(anim("transform.translation.y", 0, tw.minY - f.minY, itemAt, 0.3, fly), forKey: "cItemY")
                    item.layer.add(anim("transform.scale", 1, k, itemAt, 0.3, fly), forKey: "cItemK")
                    // It rests there as the title until the page has landed, then gives way (below).
                } else {
                    item.layer.add(anim("transform.translation.y", 0, 40, itemAt, 0.152, CAMediaTimingFunction(name: .easeIn)), forKey: "cItem")
                    item.layer.add(anim("opacity", 1, 0, itemAt, 0.152, CAMediaTimingFunction(name: .linear)), forKey: "cItemFade")
                }
            }
            sh?.removeFromSuperview()
            let begin = guessed != nil ? itemAt : itemAt + 0.152
            // The name at the title's place until the page is at rest, then handed over to the page's own title,
            // upright, fading in where it lay (run 179 review #35, 18.85-18.90: the title flipping in on a slant was drawn
            // through the flown row; "never draw the title until it is upright and alone").
            let reachesTitle = itemShot != nil && (guessed != nil || titleWin != nil)
            // The copy out and the title in over the same 0.12 s from the landing, so the name is never absent (run 180
            // warden: the copy was gone at landing + 0.06 s just as the title began from nothing, a blink of no title).
            let landAt = begin + 0.35
            let handAt = max(landAt, flewEnds)
            let titleAt = reachesTitle ? handAt : begin
            if let item = itemShot, reachesTitle {
                item.layer.add(anim("opacity", 1, 0, handAt, 0.12, CAMediaTimingFunction(name: .linear)), forKey: "cItemFade")
            }
            // The live page grows in from half size (its first frame is already drawn), its figures rising inside it.
            func grow(_ key: String, _ from: Any, _ to: Any) -> CABasicAnimation {
                let a = CABasicAnimation(keyPath: key); a.fromValue = from; a.toValue = to
                a.beginTime = begin; a.duration = 0.35; a.timingFunction = ease
                a.fillMode = .backwards
                a.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
                return a
            }
            // Rising in at full size, never grown from half (run 175 review, #25 folded: the page came as a dim scaled-down
            // rectangle with its edges showing, 16.53-16.67): WP8.1's continuum page-in lifts the page into place as it fades
            // up, so its ground always fills the screen's width and no edge is ever seen.
            v.layer.add(grow("transform.translation.y", 60, 0), forKey: "cIn")
            // Its ground up quickly under the flown name (run 179 review #26 U: the row alone on black 0.35 s): opacity in
            // 0.15 s linear while it rises over 0.35 s, so black between the pages stays under WP's 0.15 s.
            let inFade = grow("opacity", 0, 1)
            inFade.duration = 0.15; inFade.timingFunction = CAMediaTimingFunction(name: .linear)
            v.layer.add(inFade, forKey: "cInFade")
            TurnState.shared.arrive(at: begin)
            // The new page's title as its own layer (fidelity-audit-1214 F25; WinJS phone continuum): it comes in from rotateX
            // 80° to flat about its top edge over the same 350 ms while the page grows, so the eye follows the name from the
            // row to the title. Cut out of the live page (a mask, taken off as it lands) so it isn't drawn twice.
            // Run 178 review (#35, NEW b): efadfd5 hid the title through SwiftUI instead (a state change the busy main thread
            // drew late) and faded the page layer by layer; a slanted title in a dark band with a word fragment under Back
            // showed at every landing (tap-artist-portrait 28.25-28.30, tap-artist 18.20), and the rise still waited on the
            // render server (178: 14.65-15.2 s, 120 of 134 samples in mach_msg). Back to run 176's mask and group fade.
            // The page's own title held out of it (a hole in a mask) until its time, then shown through the hole as the hole
            // fades shut: the title itself, upright, in place, nothing pictured and nothing turning (run 179: the snapshot
            // flipped in on rotateX read as a slanted italic, with a cut of the cover's lettering, "…ons", under Back).
            if let tv = titleView {
                let tr = tv.convert(tv.bounds, to: v).intersection(v.bounds)
                if tr.width > 20, tr.height > 10 {
                    let mask = CALayer(); mask.frame = v.bounds
                    let around = CAShapeLayer(); around.frame = v.bounds
                    let path = UIBezierPath(rect: v.bounds); path.append(UIBezierPath(rect: tr)); path.usesEvenOddFillRule = true
                    around.path = path.cgPath; around.fillRule = .evenOdd; around.fillColor = UIColor.black.cgColor
                    let hole = CALayer(); hole.frame = tr; hole.backgroundColor = UIColor.black.cgColor; hole.opacity = 0
                    mask.addSublayer(around); mask.addSublayer(hole)
                    v.layer.mask = mask
                    hole.add(anim("opacity", 0, 1, titleAt, 0.12, CAMediaTimingFunction(name: .linear)), forKey: "cTitleFade")
                }
            }
            let land = (begin - CACurrentMediaTime()) + 0.35
            let item = itemShot; itemShot = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, land)) { TurnState.shared.quiet(after: 0) }
            // The mask off once the title shows whole through it (the same pixels either way).
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, titleAt + 0.14 - CACurrentMediaTime())) {
                CATransaction.begin(); CATransaction.setDisableActions(true)
                v.layer.mask = nil
                CATransaction.commit()
            }
            CATransaction.commit()
            CATransaction.flush()
            // Its turn-out played whole (0.25 s from the tap) before it goes.
            let outGone = max(0.2, startedOut + Self.outTime + 0.03 - CACurrentMediaTime())
            DispatchQueue.main.asyncAfter(deadline: .now() + outGone) { box.removeFromSuperview() }
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.2, max(itemAt + 0.32, flewEnds + 0.1, reachesTitle ? handAt + 0.14 : 0) - CACurrentMediaTime())) { item?.removeFromSuperview() }
            TurnState.shared.quiet(after: 0.02 + 0.152 + 0.35 + 0.6)
            let ms = (now - started) * 1000
            HitchLog.shared.note(String(format: "turn %@ continuum moves at %.0f ms (ready %@) %@", label, ms, readyAt.map { String(format: "%.0f ms", ($0 - started) * 1000) } ?? "-", costs()))
            MotionProbe.shared.note(String(format: "turn %@ continuum moves %.0f", label, ms))
            continuum = nil
            busy = false
            return
        }
        itemShot?.removeFromSuperview(); itemShot = nil
        if let box = still, outAt == nil { turnOut(box, at: t0) }
        let outStart = outAt ?? t0
        outAt = nil
        let outSpan = Self.outTime + Double(max(0, (still?.subviews.count ?? 1) - 1)) * Z.feather
        // The shade (black) only once the still has gone, so the bars and the page never show between.
        sh?.removeFromSuperview()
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
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, land)) { TurnState.shared.quiet(after: 0) }
        }
        CATransaction.commit()
        CATransaction.flush()
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, outStart + outSpan - CACurrentMediaTime()) + 0.05) { still?.removeFromSuperview() }
        // Quiet once landed (the landing above sets it; this is only the fallback if no picture was made).
        TurnState.shared.quiet(after: 0.02 + Self.outTime + Self.dark + Self.inTime + 0.6)
        let ms = (now - started) * 1000
        HitchLog.shared.note(String(format: "turn %@ moves at %.0f ms (ready %@) %@", label, ms, readyAt.map { String(format: "%.0f ms", ($0 - started) * 1000) } ?? "-", costs()))
        MotionProbe.shared.note(String(format: "turn %@ moves %.0f", label, ms))
        busy = false
    }

    // The tapped name flown to where the page's title will be: its top-left onto the title's, grown to the title's height,
    // 0.3 s on continuum's curve, and held there (no fade) until the title takes over (turn()).
    private var flownEnds: CFTimeInterval = 0
    private func flyItem(_ item: UIView, to tw: CGRect, at t: CFTimeInterval) {
        let f = item.frame
        let k = max(0.6, min(3.0, tw.height / max(1, f.height)))
        item.layer.anchorPoint = .zero; item.layer.position = f.origin
        let fly = CAMediaTimingFunction(controlPoints: 0.33, 0.18, 0.11, 1)
        for (key, path, to) in [("cItemX", "transform.translation.x", tw.minX - f.minX), ("cItemY", "transform.translation.y", tw.minY - f.minY), ("cItemK", "transform.scale", k)] {
            let a = CABasicAnimation(keyPath: path); a.fromValue = path == "transform.scale" ? 1 : 0; a.toValue = to
            a.beginTime = t; a.duration = 0.3; a.timingFunction = fly
            a.fillMode = .both; a.isRemovedOnCompletion = false
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            item.layer.add(a, forKey: key)
        }
        flownEnds = t + 0.3
    }
    // Continuum's page out (WinJS phone): the screen around the tapped item scales 1 → 1.1 and fades, 120 ms.
    nonisolated static let outDelay = 0.1
    nonisolated static let holdDelay = 0.02
    nonisolated static let outDelayW8 = 0.3
    // The W8 hold: begun 0.1 s after the tap (inside WinJS's pointerDown), down to 80 % on the decelerate curve over the
    // continuum hold's time, then held there; the still stays until turn() runs exitPage from it.
    nonisolated static let holdDelayW8 = 0.1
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
    // A hole in a picture where a part of it has been lifted out as its own view (window rect f), so it is never drawn twice.
    // The ground beside a row (a 2 pt column just left of it, else just right), stretched over the row's place in a still.
    static func groundOver(_ still: UIView, _ f: CGRect, snapshot: UIView, in win: UIView) {
        let W = win.bounds.width
        let col: CGRect? = f.minX >= 4 ? CGRect(x: f.minX - 3, y: f.minY, width: 2, height: f.height)
            : f.maxX <= W - 4 ? CGRect(x: f.maxX + 1, y: f.minY, width: 2, height: f.height) : nil
        let r = still.convert(f, from: win).insetBy(dx: -1, dy: -1)
        guard r.width > 2, r.height > 2 else { return }
        guard let col, let patch = piece(of: snapshot, col, in: win) else { cutOut(still, f, from: win); return }
        patch.frame = r
        patch.isUserInteractionEnabled = false
        still.addSubview(patch)
    }
    static func cutOut(_ v: UIView, _ f: CGRect, from win: UIView) {
        let r = v.convert(f, from: win).insetBy(dx: -1, dy: -1)
        guard r.width > 2, r.height > 2 else { return }
        let m = CAShapeLayer()
        let p = UIBezierPath(rect: v.bounds); p.append(UIBezierPath(rect: r)); p.usesEvenOddFillRule = true
        m.frame = v.bounds; m.path = p.cgPath; m.fillRule = .evenOdd
        v.layer.mask = m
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
    // Windows 8 Start's press as one transform: the side under the finger tips in (up to ~10 degrees at a corner, W8TiltPress)
    // and the whole sinks toward WinJS's 97.5 % (most at the centre), with the press's own perspective.
    static func pressTilt(_ f: CGRect, at d: CGPoint) -> CATransform3D {
        let inside = f.insetBy(dx: -8, dy: -8).contains(d)
        let dx = inside ? max(-1, min(1, (d.x - f.midX) / max(1, f.width / 2))) : 0
        let dy = inside ? max(-1, min(1, (d.y - f.midY) / max(1, f.height / 2))) : 0
        let off = min(1, hypot(dx, dy) / sqrt(2) * 1.25)
        let k = 1 - (1 - off) * (1 - W8.pressScale) - 0.01
        var t = CATransform3DIdentity
        t.m34 = -1 / max(400, max(f.width, f.height) * 2)
        if off > 0.01 { t = CATransform3DRotate(t, 0.17 * off, -dy, dx, 0) }
        return CATransform3DScale(t, k, k, 1)
    }
    private static func holdPage(_ v: UIView, at t0: CFTimeInterval) {
        let o = CABasicAnimation(keyPath: "opacity")
        o.fromValue = 1; o.toValue = 0.8
        o.beginTime = t0; o.duration = holdTime
        o.timingFunction = W8.curve
        o.fillMode = .both; o.isRemovedOnCompletion = false
        v.layer.add(o, forKey: "hold")
    }
    // From wherever the hold had brought it (holdPage), so the exit never jumps back to full strength first.
    private static func exitPage(_ v: UIView, at t0: CFTimeInterval) {
        let from = v.layer.animation(forKey: "hold") != nil ? (v.layer.presentation()?.opacity ?? 1) : 1
        v.layer.removeAnimation(forKey: "hold")
        let o = CABasicAnimation(keyPath: "opacity")
        o.fromValue = from; o.toValue = 0
        o.beginTime = t0; o.duration = W8.exitPage
        o.timingFunction = CAMediaTimingFunction(name: .linear)
        o.fillMode = .both; o.isRemovedOnCompletion = false
        v.layer.add(o, forKey: "out")
    }
    // hold: begun before the page is ready, the page around the item only dims (1.04, 35 %) and waits there with the row
    // whole over it; the rest of the out (to 1.1 and gone, 80 ms) once the page is ready (continuumOutFinish).
    // The hold is one slow motion over the wait, not a 120 ms dim that then stands (run 165 review, #33: tapF-fine
    // 30.05-30.70, tapU-fine 22.30-22.80, the dimmed page stood still 0.5-0.65 s and read as a hang). It eases on over
    // holdTime, about as long as a page's first build takes on CI (tap-artist: its 564 ms stall from 18.23 s), so the
    // screen is still moving when the page is ready; a page ready sooner finishes it from wherever it is.
    nonisolated static let holdTime = 0.6
    private static func continuumOut(_ box: UIView, at t0: CFTimeInterval, hold: Bool = false) {
        if !hold {
            // A real turn-out (run 175 review, #25 folded forward: the old page faded out in two frames, 1 → 1.1 in 120 ms):
            // WP's forward turnstile out about the left edge, 0 to 50 degrees over 0.25 s on ExponentialEase(6) in, the fade
            // only in its last frames, while the tapped name flies on its own above it.
            for still in box.subviews {
                let t = CABasicAnimation(keyPath: "transform.rotation.y")
                t.fromValue = 0; t.toValue = 50 * CGFloat.pi / 180
                t.timingFunction = CAMediaTimingFunction(controlPoints: 0.62, 0, 0.84, 0.04)
                let o = CAKeyframeAnimation(keyPath: "opacity")
                o.values = [1, 1, 0]; o.keyTimes = [0, 0.96, 1]
                for a in [t, o] as [CAAnimation] {
                    a.beginTime = t0; a.duration = outTime
                    a.fillMode = .both; a.isRemovedOnCompletion = false
                    a.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
                }
                still.layer.add(t, forKey: "outTurn"); still.layer.add(o, forKey: "outFade")
            }
            return
        }
        let ends: (Double, Double) = hold ? (1.04, 0.35) : (1.1, 0)
        for (key, path, from, to, f) in [("cOut", "transform.scale", 1.0, ends.0, CAMediaTimingFunctionName.easeIn), ("cFade", "opacity", 1.0, ends.1, .linear)] {
            let a = CABasicAnimation(keyPath: path); a.fromValue = from; a.toValue = to
            a.beginTime = t0; a.duration = hold ? holdTime : 0.12
            a.timingFunction = hold ? CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1) : CAMediaTimingFunction(name: f)
            a.fillMode = .both; a.isRemovedOnCompletion = false
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            box.layer.add(a, forKey: key)
        }
    }
    // 120 ms, linear (run 164 review: over 80 ms on the ease-in it read as a cut to black in one frame).
    private static func continuumOutFinish(_ box: UIView, at t0: CFTimeInterval) {
        // From where the hold has got to (it may still be easing on).
        let p = box.layer.presentation()
        let scale = (p?.value(forKeyPath: "transform.scale") as? Double) ?? 1.04
        let fade = Double(p?.opacity ?? 0.35)
        for (key, path, from, to) in [("cOut", "transform.scale", scale, 1.1), ("cFade", "opacity", fade, 0.0)] {
            let a = CABasicAnimation(keyPath: path); a.fromValue = from; a.toValue = to
            a.beginTime = t0; a.duration = 0.12; a.timingFunction = CAMediaTimingFunction(name: .linear)
            a.fillMode = .both; a.isRemovedOnCompletion = false
            box.layer.add(a, forKey: key)
        }
    }
    // A planned out not yet begun is dropped: the turn runs from now, as if no plan had been made.
    private func dropPlannedOut(_ box: UIView?, now: CFTimeInterval) {
        guard let at = outAt, now < at, let box else { return }
        box.layer.removeAnimation(forKey: "cOut"); box.layer.removeAnimation(forKey: "cFade")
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
    func forward(_ what: String, waitsForPage: Bool = false, _ move: @escaping () -> Void) { move() }
    func back(_ move: @escaping () -> Void) { move() }
    func pageReady() {}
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
        #if canImport(UIKit)
        guard MotionProbe.shared.on else { return }
        var line: [String: Any] = [
            "kind": "fresh", "what": what, "ms": (ms * 10).rounded() / 10,
            "at": ISO8601DateFormatter().string(from: Date()),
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
    struct Pair: Identifiable, Hashable { let id: String; let background: Color; let deep: Color; let accent: Color }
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
                .accessibilityLabel("Start colour \(p.id)")
                .accessibilityAddTraits(theme.pairID == p.id ? .isSelected : [])
            }
        }
    }
}

#if canImport(UIKit)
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
    nonisolated static let ended = Notification.Name("posture.hold.ended")
    func hold() { if frozen == nil { frozen = natural } }
}
struct PostureFreeze: ViewModifier {
    func body(content: Content) -> some View {
        let f = PostureHold.shared.frozen
        content.frame(width: f?.width, height: f?.height)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { if PostureHold.shared.frozen == nil, $0.width > 100 { PostureHold.shared.natural = $0 } }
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
    // When the turn's own animation was handed to the system, and when the app was let go to its new size (12-23, below).
    private var turnAt: CFTimeInterval = 0
    private var freed: CFTimeInterval = 0
    private var lastFit = ""
    // The size the still is actually drawn at on screen (its presentation, the system's own turn of the window included),
    // logged at each change (run 179 review: the "fit" lines logged two sizes, the films showed three or four).
    private var lastDrawn = ""

    // Up now, and when it last went (the panorama's sections out of sight are made only after it has faded).
    var isUp: Bool { cover != nil }
    private(set) var downAt: CFTimeInterval = 0
    private var target: CGSize = .zero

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
    func begin(to size: CGSize, _ coordinator: UIViewControllerTransitionCoordinator) {
        guard let win = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
        let old = win.bounds.size
        // A small change (a keyboard, a bar) is no turn.
        guard abs(old.width - size.width) > 40 || abs(old.height - size.height) > 40 else { return }
        target = size
        turnAt = 0; freed = 0
        if cover == nil {
            // The render server's own picture of the screen (no drawing on the main thread).
            guard let snap = win.snapshotView(afterScreenUpdates: false) else { return }
            let c = UIView(frame: win.bounds)
            c.backgroundColor = W8.on ? UIColor(W8Theme.shared.pair.background) : .black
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
            HitchLog.shared.note(String(format: "posture still up %.0fx%.0f to %.0fx%.0f", old.width, old.height, size.width, size.height))
        } else {
            // A second notice for the same fold (the Duo's size, then its quarter turn): the same still, whole again.
            cover?.layer.removeAllAnimations(); cover?.alpha = 1
            if let c = cover { win.bringSubviewToFront(c) }
        }
        PostureHold.shared.hold()
        // Until the window turns: the screen exactly as it is.
        fit(win.bounds.size)
        CATransaction.flush()
        coordinator.animate(alongsideTransition: { [weak self] _ in
            // The turn's own pass: the window has its new bounds now.
            guard let self, let w = self.cover?.window else { return }
            self.fit(w.bounds.size, animated: true)
            self.turnAt = CACurrentMediaTime()
            // The next turn of the main thread, once this one's animations are with the render server.
            DispatchQueue.main.async { [weak self] in CATransaction.flush(); self?.free("turn begun") }
        }, completion: { [weak self] _ in self?.turned() })
        watch()
    }
    // The app laid out at the window's own size, under the still.
    private func free(_ why: String) {
        guard cover != nil, freed == 0 else { return }
        freed = CACurrentMediaTime(); onTime = 0
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { PostureHold.shared.frozen = nil }
        NotificationCenter.default.post(name: PostureHold.ended, object: nil)
        HitchLog.shared.note(String(format: "posture %@, app let go at %.0f ms", why, (freed - began) * 1000))
    }
    // The still life size in the middle of the window at its present shape.
    private func fit(_ size: CGSize, animated: Bool = false) {
        guard let c = cover, let snap = c.subviews.first else { return }
        // Each change of the window under it logged (the films' check that the still has one size: "drawn" below never changes
        // but by the turn itself).
        let said = String(format: "%.0fx%.0f", size.width, size.height)
        if said != lastFit {
            lastFit = said
            HitchLog.shared.note(String(format: "posture still in %@ at %.0f ms", said, (CACurrentMediaTime() - began) * 1000))
        }
        let place = {
            c.frame = CGRect(origin: .zero, size: size)
            snap.center = CGPoint(x: size.width / 2, y: size.height / 2)
        }
        // Inside the turn's animation block the still's place rides the system's own turn.
        if animated { place(); return }
        UIView.performWithoutAnimation {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            c.layer.removeAllAnimations(); snap.layer.removeAllAnimations()
            place()
            CATransaction.commit()
        }
    }
    private func turned() {
        HitchLog.shared.note(String(format: "posture turn done after %.0f ms", (CACurrentMediaTime() - began) * 1000))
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
        if lastTick > 0 { onTime = now - lastTick < period * 1.6 ? onTime + 1 : 0 }
        lastTick = now
        let win = cover?.window
        let sized = win.map { abs($0.bounds.width - target.width) < 2 && abs($0.bounds.height - target.height) < 2 } ?? true
        if let c = cover, let snap = c.subviews.first, let ps = snap.layer.presentation(), let wl = c.window?.layer.presentation() {
            // The still's corners in the screen's space: whatever moves them (this fit, the window's bounds, the system's turn).
            let r = ps.convert(ps.bounds, to: wl)
            let said = String(format: "%.0fx%.0f", r.width, r.height)
            if said != lastDrawn { lastDrawn = said; HitchLog.shared.note(String(format: "posture still drawn %@ at %.0f ms", said, (now - began) * 1000)) }
        }
        // Centred in the window as it now is (the cover follows the window's size; the scale never changes here).
        if let c = cover, let w = win, let snap = c.subviews.first,
           abs(c.bounds.width - w.bounds.width) > 0.5 || abs(c.bounds.height - w.bounds.height) > 0.5
            || abs(snap.center.x - c.bounds.midX) > 0.5 || abs(snap.center.y - c.bounds.midY) > 0.5 { fit(w.bounds.size) }
        // The window at its new size with no turn announced (a change of display brings no animation), or a turn never begun:
        // the app let go now, so it can never be left at its old size.
        if freed == 0, (sized && turnAt == 0 && now - began > 0.05) || now - began > 0.8 { free(sized ? "window at its size" : "no turn came"); return }
        // The fade as soon as the new layout is on screen: three frames on time after the app was let go (the first made, the
        // hub's late second pass, and one more), or a second and a half from then at most.
        guard freed > 0, (sized && onTime >= 3) || now - freed > 1.5 else { return }
        l.invalidate(); link = nil
        guard let c = cover else { return }
        cover = nil
        downAt = now + Self.fade
        HitchLog.shared.note(String(format: "posture fade after %.0f ms (%.0f ms from the app let go) cpu %.0f ms", (now - began) * 1000, (now - freed) * 1000, ThreadCPU.ms() - beganCPU))
        UIView.animate(withDuration: Self.fade, delay: 0, options: [.curveLinear, .allowUserInteraction]) { c.alpha = 0 } completion: { _ in c.removeFromSuperview() }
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
