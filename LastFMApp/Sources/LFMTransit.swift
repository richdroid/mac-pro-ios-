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
    init(name: String) { self.name = name }
    func body(content: Content) -> some View {
        content.environment(\.restSide, transit.active && transit.underFinger ? Win.insets : nil)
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
    private var inFrom: CGFloat = -80
    private var waits = false
    private var readyAt: CFTimeInterval?
    private weak var found: UIViewController?
    private var foundAt: CFTimeInterval = 0, last: CFTimeInterval = 0, onTime = 0
    private var label = ""
    private var moved: CFTimeInterval = 0
    nonisolated static let pushAfter = 0.16

    func forward(_ what: String, waitsForPage: Bool = false, _ move: @escaping () -> Void) { run(what, out: 50, in: -80, waits: waitsForPage, move) }
    func back(_ move: @escaping () -> Void) { run("back", out: -80, in: 50, waits: false, move) }
    // A detail page has its own figures laid out: it may turn in.
    func pageReady() { if busy, readyAt == nil { readyAt = CACurrentMediaTime() } }

    private func run(_ what: String, out: CGFloat, in angle: CGFloat, waits: Bool, _ move: @escaping () -> Void) {
        guard Self.on, !busy,
              let win = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first,
              let nav = TopBar.navigation(),
              let snap = win.snapshotView(afterScreenUpdates: false) else { move(); return }
        busy = true
        label = what
        let sh = UIView(frame: win.bounds)
        sh.backgroundColor = .black
        sh.isUserInteractionEnabled = true
        snap.frame = win.bounds
        snap.isUserInteractionEnabled = false
        win.addSubview(sh); win.addSubview(snap)
        shade = sh; cover = snap
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let g = CAAnimationGroup()
        let t = CABasicAnimation(keyPath: "transform")
        t.fromValue = CATransform3DIdentity
        t.toValue = Self.turn(out, width: win.bounds.width)
        let o = CABasicAnimation(keyPath: "opacity")
        o.fromValue = 1; o.toValue = 0
        g.animations = [t, o]
        g.duration = Self.outTime
        // ExponentialEase(6) EaseIn, as a cubic.
        g.timingFunction = CAMediaTimingFunction(controlPoints: 0.7, 0, 0.84, 0)
        g.fillMode = .forwards
        g.isRemovedOnCompletion = false
        g.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        snap.layer.add(g, forKey: "out")
        CATransaction.commit()
        // Out to the render server before the push's stall begins.
        CATransaction.flush()
        before = nav.topViewController
        started = CACurrentMediaTime()
        inFrom = angle; self.waits = waits; readyAt = nil; found = nil; onTime = 0; last = 0
        HitchLog.shared.note("turn \(what) out")
        MotionProbe.shared.note("turn \(what) out")
        // The push once the turn-out has had 0.16 s on a free main thread (run 93: pushed at once, the new page's first
        // build stalled the main thread and the turn-out showed one frame of its swing), so its swing is seen; the rest of
        // it runs in the render server through the page's build.
        moved = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pushAfter) { [weak self] in
            self?.moved = CACurrentMediaTime()
            move()
        }
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = CACurrentMediaTime()
        guard let nav = TopBar.navigation() else { turnIn(nil, now); return }
        // Never stuck: whatever is in front turns in, a second after the push at most.
        if moved > 0, now - moved > 1.0 { turnIn(nav.topViewController, now); return }
        guard moved > 0, let top = nav.topViewController, top !== before, top.view.window != nil, nav.transitionCoordinator == nil else { return }
        // The first display frame after the page is in the stack: its first frame is committed (run 93: waiting for two
        // on-time frames on a page still busy drawing held the black to the 1.2 s cap, tap-artist 22.4-23.5 s). The turn-in
        // is the render server's from there, whatever the main thread does next.
        if found !== top { found = top; foundAt = now; return }
        // A detail page: its own figures first (0.25 s at most), so it turns in whole.
        if waits, readyAt == nil, now - foundAt < 0.25 { return }
        // Never before the turn-out has finished.
        guard now - started >= Self.outTime else { return }
        turnIn(top, now)
    }

    private func turnIn(_ vc: UIViewController?, _ now: CFTimeInterval) {
        link?.invalidate(); link = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let layer = vc?.view.layer {
            let w = max(layer.bounds.width, 1)
            let g = CAAnimationGroup()
            let t = CABasicAnimation(keyPath: "transform")
            t.fromValue = Self.turn(inFrom, width: w)
            t.toValue = CATransform3DIdentity
            // WP7 cuts opacity in at once (0.01 s); here over the first frame, so the edge-on page never flashes.
            let o = CAKeyframeAnimation(keyPath: "opacity")
            o.values = [0, 1, 1]
            o.keyTimes = [0, 0.04, 1]
            g.animations = [t, o]
            g.duration = Self.inTime
            // ExponentialEase(6) EaseOut, WP7's landing curve.
            g.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
            g.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            layer.add(g, forKey: "turnIn")
        }
        shade?.removeFromSuperview(); cover?.removeFromSuperview()
        shade = nil; cover = nil
        CATransaction.commit()
        CATransaction.flush()
        let ms = (now - started) * 1000
        HitchLog.shared.note(String(format: "turn %@ in at %.0f ms (ready %@)", label, ms, readyAt.map { String(format: "%.0f ms", ($0 - started) * 1000) } ?? "-"))
        MotionProbe.shared.note(String(format: "turn %@ in %.0f", label, ms))
        busy = false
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
