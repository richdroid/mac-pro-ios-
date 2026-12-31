import SwiftUI
#if canImport(UIKit)
import UIKit

// Home's panorama in UIKit (2026-11-26, after build 80: "smoothness is still very off esp the scroll … the end of the
// scrolling horizontal list looks weird"). WP7's panorama is a ring: past its last section the first one is already
// showing at the right, and a swipe carries on round to it (study §4: "wraps last↔first"); the title, the slowest layer,
// never repeats: across the wrap it "animates out of view in the direction it was previously moving and animates back
// into the scene from the other side" [PA], and the background swings back to its start with it, never cut.
// A SwiftUI scroll can't be a ring (build 80 stopped hard at the last section with a blank stretch after it), and its
// title and background were moved by SwiftUI in every frame of a drag. Here nothing of SwiftUI runs while it moves:
// - a pan follows the finger 1:1; the sections sit in one strip moved by its layer's transform, each section placed on
//   the turn of the ring nearest the screen;
// - let go, the release velocity chooses the section (WP7's pivot rule, as WPPaging: over half a section a second turns
//   one section that way, slower lands on the nearer one, never more than one), and the landing is Core Animation's:
//   0.35 s of ExponentialEase(6) EaseOut [S4] as keyframes on the strip, the title and the background, so no frame of a
//   landing waits on the main thread;
// - a finger put down on a landing catches it where it is on screen.
// The sections, title and background are SwiftUI views hosted once each; they're drawn again only when their data does.

struct PanoGeo: Equatable {
    var sec: CGFloat, count: Int
    var W: CGFloat, H: CGFloat
    var leading: CGFloat
    var trailing: CGFloat = 0
    // The side strip's keep-out box (its clock, Wi-Fi and Back) at the top right: the title and sections are cut out of it
    // while the picture runs on under the strip (warden #52: the title's "fm" ran under the clock, run 153 lfm-home-menu).
    var box: CGSize = .zero
    var sectionsTop: CGFloat
    var titleTop: CGFloat, titleW: CGFloat, titleH: CGFloat
    var titleRate: CGFloat, bgRate: CGFloat, bgSide: CGFloat
    var ring: CGFloat { sec * CGFloat(count) }
    var travel: CGFloat { sec * CGFloat(count - 1) }
}

struct PanoramaStrip: UIViewControllerRepresentable {
    let geo: PanoGeo
    let start: Int
    let background: AnyView
    let title: AnyView
    let sections: [AnyView]
    func makeUIViewController(context: Context) -> PanoramaController {
        let c = PanoramaController()
        c.page = start
        c.update(geo: geo, background: background, title: title, sections: sections)
        return c
    }
    func updateUIViewController(_ c: PanoramaController, context: Context) {
        c.update(geo: geo, background: background, title: title, sections: sections)
    }
}

@MainActor final class PanoramaController: UIViewController, UIGestureRecognizerDelegate {
    private var geo: PanoGeo?
    // Where the panorama is, in points along the ring (unbounded: it runs on past the ring's length round a wrap).
    private var p: CGFloat = 0
    // The section at rest (its index on the ring); set before the first layout from the build's pose.
    var page = 0
    private var bgHost: UIHostingController<AnyView>?
    private var titleHost: UIHostingController<AnyView>?
    private var hosts: [UIHostingController<AnyView>] = []
    private let strip = UIView()
    // The title and the sections end at the side strip's leading edge (only the picture runs on under the strip): "just
    // played" and its tiles ran under the strip's clock and wifi (Richard's home shot, 11-27).
    private let clip = UIView()
    private var pan: UIPanGestureRecognizer!
    private var landing: (to: CGFloat, began: CFTimeInterval, from: CGFloat)?
    private var landingID = 0
    private var startP: CGFloat = 0
    private var releasedAt: CFTimeInterval = 0
    private var caught = false
    private let tick = UISelectionFeedbackGenerator()

    // Home's own, for what moves it from outside (a tile just pinned: StartReveal).
    static weak var shown: PanoramaController?
    func go(to section: Int) {
        guard let g = geo, landing == nil, pan.state == .possible || pan.state == .failed, section < g.count else { return }
        let w = max(g.sec, 1)
        let now = (p / w).rounded()
        var d = CGFloat(section - page).truncatingRemainder(dividingBy: CGFloat(g.count))
        // The shorter way round the ring.
        if d > CGFloat(g.count) / 2 { d -= CGFloat(g.count) } else if d < -CGFloat(g.count) / 2 { d += CGFloat(g.count) }
        guard d != 0 else { return }
        land((now + d) * w, steps: Int(d))
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.clipsToBounds = true
        strip.backgroundColor = .clear
        clip.backgroundColor = .clear
        clip.clipsToBounds = true
        clip.layer.anchorPoint = .zero
        view.addSubview(clip)
        clip.addSubview(strip)
        pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.delegate = self
        pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pan)
        NotificationCenter.default.addObserver(self, selector: #selector(holdEnded), name: PostureHold.ended, object: nil)
        let c = Catch()
        c.down = { [weak self] in self?.catchLanding() }
        c.up = { [weak self] in self?.letGoOfCatch() }
        view.addGestureRecognizer(c)
        // A tap on a section peeking in at the edge brings it in, as WP7's panorama did; it is never a tap on what it shows.
        let tap = UITapGestureRecognizer(target: self, action: #selector(tappedPeek(_:)))
        tap.delegate = self
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
        peekTap = tap
    }
    private var peekTap: UITapGestureRecognizer?
    // Only the section at rest takes touches (Richard, 12-04: "i can scroll on the panes that r shown but im not on"): the
    // others' scrolls and buttons are off, and a touch on them reaches the panorama itself (its pan, the peek's tap).
    private func activate() {
        for (i, h) in hosts.enumerated() { h.view.isUserInteractionEnabled = i == page }
    }
    @objc private func tappedPeek(_ r: UITapGestureRecognizer) {
        guard let g = geo, !StartLayout.shared.editing, landing == nil, pan.state == .possible || pan.state == .failed else { return }
        let x = r.location(in: view).x
        let step: CGFloat = x > g.leading + g.sec ? 1 : (x < g.leading ? -1 : 0)
        guard step != 0 else { return }
        let w = max(g.sec, 1)
        tick.selectionChanged()
        releasedAt = CACurrentMediaTime()
        land(((p / w).rounded() + step) * w, steps: Int(step))
    }

    func update(geo g: PanoGeo, background: AnyView, title: AnyView, sections: [AnyView]) {
        loadViewIfNeeded()
        // Sideways and short, home is Windows 8's hub, never the panorama: a size it is about to be thrown away at is never
        // laid out (run 172: the panorama was laid out at the turned size inside the turn, then replaced).
        if geo != nil, g.W > g.H, g.H < 500 { return }
        // Nor one it only passes through while a fold holds the app at its old size (PostureStill): the still is over it.
        // (Kept and taken when the hold ends, should nothing newer have come by then.)
        if geo != nil, geo != g, PostureHold.shared.frozen != nil { held = { [weak self] in self?.update(geo: g, background: background, title: title, sections: sections) }; return }
        held = nil
        // Made again after launch (a turn back from the sideways hub, a fold): only the section at rest and the one peeking in
        // are made now, the others one at a time once it is on screen (run 172, prof-posture-home: viewIsAppearing laid out
        // all four, 271 ms of the turn's 837 ms layout).
        // At launch too (run 173 review, #32: the launch's first commit spent ~200 ms of main CPU in layAll making all four
        // sections, two of them out of sight, before the first frame).
        let fresh = geo == nil && sections.count > 2
        // Ground first (#32, run 185: black until Home's whole first frame was made, 0.65 s of it on the build's machine, at
        // every opening with no kept picture: the first of a build, the first in a posture). The first Home of a launch that
        // has no picture to open on (LFMLaunch.swift) puts its own ground on the screen in its first frame, and nothing else;
        // the title and the two sections in sight are made in the next turn of the main thread and turn in over it, together,
        // as they did. Windows Phone's order: the panorama's picture, then its title and items.
        let groundFirst = fresh && bgHost == nil && !Self.opened && FirstFrames.launching && !Home.launchedWhole
        Self.opened = true
        let resized = geo.map { $0 != g } ?? true
        if let old = geo, old.sec != g.sec { p = CGFloat(page) * g.sec }
        if geo == nil { p = CGFloat(page) * g.sec }
        geo = g
        if bgHost == nil {
            HomeRest.page = page
            bgHost = newHost(background, in: view)
            titleHost = newHost(groundFirst ? AnyView(Color.clear) : title, in: clip)
            // The background, then the title, then the sections (as home's ZStack was); the two behind take no touches.
            clip.sendSubviewToBack(titleHost!.view); view.sendSubviewToBack(bgHost!.view)
            bgHost?.view.isUserInteractionEnabled = false
            titleHost?.view.isUserInteractionEnabled = false
        } else {
            bgHost?.rootView = background
            if owedTitle != nil { owedTitle = title } else { titleHost?.rootView = title }
        }
        let near: Set<Int> = [page, (page + 1) % max(1, sections.count)]
        while hosts.count < sections.count {
            let i = hosts.count
            if fresh && (groundFirst || !near.contains(i)) { staged[i] = sections[i]; hosts.append(newHost(AnyView(Color.clear), in: strip)) }
            else { hosts.append(newHost(sections[i], in: strip)) }
        }
        if fresh { stageLate = true }
        if groundFirst {
            owedTitle = title
            LaunchLog.mark("home's ground first")
            // After this turn's frame (the ground) has gone to the screen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in self?.fillOverGround() }
        }
        // A fold or a turn (run 134: posture-home 2.3 s, posture-unfold-home 2.4 s with every section made again in one
        // main-thread turn): the section at rest and the one peeking in beside it are made at the new size now; the others,
        // out of sight, keep their old view and size and are made again one per turn after it (drainStaged).
        let stage = resized && !firstGeo && view.window != nil && sections.count > 2
        for (i, s) in sections.enumerated() {
            if (stage && !near.contains(i)) || staged[i] != nil { staged[i] = s } else { hosts[i].rootView = s }
        }
        activate()
        if resized {
            stopLanding()
            layAll(g, "update")
            if !staged.isEmpty, view.window != nil { drainStaged() }
        }
    }
    // The title and the sections in sight, made over the ground (see `groundFirst`).
    private static var opened = false
    private var owedTitle: AnyView?
    private func fillOverGround() {
        guard let t = owedTitle else { return }
        owedTitle = nil
        titleHost?.rootView = t
        var made: [UIView] = [titleHost?.view].compactMap { $0 }
        for i in [page, (page + 1) % max(1, hosts.count)] where i < hosts.count {
            guard let v = staged.removeValue(forKey: i) else { continue }
            let h = hosts[i]
            h.rootView = v
            h.view.layer.anchorPoint = .zero
            if let g = geo { h.view.bounds = CGRect(x: 0, y: 0, width: g.sec, height: max(1, g.H - g.sectionsTop)) }
            made.append(h.view)
        }
        activate()
        apply(p, span: (p, p))
        if view.window != nil { for v in made { v.setNeedsLayout(); v.layoutIfNeeded() } }
        LaunchLog.mark("home made over its ground")
        FilmReady.mark("start-drawn")
    }
    // Made after launch: the first staged section waits until the new home is on screen and the posture's still has gone.
    private var stageLate = false
    private var firstGeo: Bool { laidIn == nil }
    private var staged: [Int: AnyView] = [:]
    private var stageGen = 0
    private func drainStaged() {
        stageGen += 1
        let gen = stageGen
        let first = stageLate ? PostureStill.fade + 0.3 : 0.02
        stageLate = false
        var wait = first
        func next() {
            let w = wait; wait = 0.02
            DispatchQueue.main.asyncAfter(deadline: .now() + w) { [weak self] in
                guard let self, gen == self.stageGen, let g = self.geo else { return }
                // Never under a fold's still (run 173 review, #40: the sections out of sight were made while the still
                // waited for frames on time, and it stood the longer for them): after it has faded.
                #if canImport(UIKit)
                let ps = PostureStill.shared
                if ps.isUp || CACurrentMediaTime() < ps.downAt + 0.05 { wait = 0.1; next(); return }
                #endif
                // (Should the ground's fill not have come yet, it comes now: the sections in sight before any other.)
                self.fillOverGround()
                guard let i = self.staged.keys.sorted(by: { self.ringDistance($0) < self.ringDistance($1) }).first, let v = self.staged.removeValue(forKey: i) else { HitchLog.shared.note("pano staged done"); return }
                let h = self.hosts[i]
                h.rootView = v
                h.view.layer.anchorPoint = .zero
                h.view.bounds = CGRect(x: 0, y: 0, width: g.sec, height: max(1, g.H - g.sectionsTop))
                self.apply(self.p, span: (self.p, self.p))
                if self.view.window != nil { h.view.setNeedsLayout(); h.view.layoutIfNeeded() }
                if !self.staged.isEmpty { next() } else { HitchLog.shared.note("pano staged done") }
            }
        }
        next()
    }
    private func ringDistance(_ i: Int) -> Int { let n = max(1, hosts.count); let d = abs(i - page) % n; return min(d, n - d) }

    // Every part placed for the geometry, and each hosted view laid out at once at its size. Laid out by bounds and position
    // (anchor at the top left): a frame under a transform is undefined.
    private var laidIn: CGSize?
    private var held: (() -> Void)?
    @objc private func holdEnded() { DispatchQueue.main.async { [weak self] in self?.held?() } }
    private var laidGeo: PanoGeo?
    private func layAll(_ g: PanoGeo, _ why: String) {
        // Sized through UIView's own bounds, never the layer's: a hosting view learns its new size only from its view's
        // bounds, so set on the layer a section kept the size it was first drawn at, and after a turn or a fold (home made
        // again mid-turn at a passing size) the title and sections rested 22-42 pt to the left for good (run 94,
        // posture-home-end, posture-home-inner-end; run 89, sized once at its final size, came back whole).
        func lay(_ v: UIView?, _ r: CGRect) {
            guard let v else { return }
            v.layer.anchorPoint = .zero
            v.bounds = CGRect(origin: .zero, size: r.size); v.layer.position = r.origin
        }
        // Laid out already, in the window, for exactly this (the launch lays home out by its first update and again as it
        // appears; run 180: 360 samples of layAll in the stalls): nothing to do again.
        if laidIn == view.bounds.size, laidGeo == g, view.window != nil, why != "update" { return }
        lay(bgHost?.view, CGRect(x: 0, y: 0, width: g.bgSide, height: g.H))
        lay(clip, CGRect(x: 0, y: 0, width: max(1, g.W - g.trailing), height: g.H))
        if g.box.width > 0, g.box.height > 0 {
            let m = (clip.layer.mask as? CAShapeLayer) ?? CAShapeLayer()
            let b = CGRect(x: 0, y: 0, width: max(1, g.W - g.trailing), height: g.H)
            let hole = UIBezierPath(rect: b); hole.append(UIBezierPath(rect: CGRect(x: b.width - g.box.width, y: 0, width: g.box.width, height: g.box.height)))
            m.frame = b; m.path = hole.cgPath; m.fillRule = .evenOdd
            clip.layer.mask = m
        } else { clip.layer.mask = nil }
        lay(titleHost?.view, CGRect(x: g.leading + 10, y: g.titleTop, width: g.titleW + 40, height: g.titleH))
        lay(strip, CGRect(x: 0, y: g.sectionsTop, width: g.ring * 3, height: max(1, g.H - g.sectionsTop)))
        for (i, h) in hosts.enumerated() where staged[i] == nil { h.view.layer.anchorPoint = .zero; h.view.bounds = CGRect(x: 0, y: 0, width: g.sec, height: max(1, g.H - g.sectionsTop)) }
        apply(p, span: (p, p))
        // Laid out at once only at the size it is drawn at, never at a turn's passing size.
        if view.window != nil, abs(view.bounds.width - g.W) < 1, abs(view.bounds.height - g.H) < 1 {
            laidIn = view.bounds.size; laidGeo = g
            let live = hosts.enumerated().filter { staged[$0.offset] == nil }.map { $0.element.view as UIView? }
            for v in ([bgHost?.view, titleHost?.view] + live).compactMap({ $0 }) { v.setNeedsLayout(); v.layoutIfNeeded() }
        }
        HitchLog.shared.note(String(format: "pano %@ view %.0fx%.0f W %.0f H %.0f sec %.0f top %.0f title %.0f p %.0f page %d window %@",
                                    why, view.bounds.width, view.bounds.height, g.W, g.H, g.sec, g.sectionsTop, g.titleTop, p, page,
                                    view.window == nil ? "no" : "yes"))
    }
    // Home made out of sight (under a hub opened deep, a link, a pose) was laid out before it was ever in the window, and
    // came back by Back black under the drag, then with its sections 250 pt up and a turn out of place ("t.fm" over the
    // words, the lower half black; edge-back-pivot-end, edge-back-portrait-end; audit item 1). Laid out again here, in
    // the window and before its first frame, and whenever its view's size isn't the one it was laid out for.
    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        // Never one drawn off screen to warm home up.
        if let w = view.window, w.isKeyWindow || Self.shown == nil { Self.shown = self }
        if let g = geo { layAll(g, "appearing") }
        if !staged.isEmpty { drainStaged() }
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if let g = geo, view.window != nil, laidIn != view.bounds.size { layAll(g, "layout") }
    }

    private func newHost(_ v: AnyView, in parent: UIView) -> UIHostingController<AnyView> {
        let h = UIHostingController(rootView: v)
        h.safeAreaRegions = []
        h.sizingOptions = []
        h.view.backgroundColor = .clear
        h.view.layer.anchorPoint = .zero
        addChild(h)
        parent.addSubview(h.view)
        h.didMove(toParent: self)
        return h
    }

    // MARK: Where everything is for a position

    // The ring position in 0..<ring.
    private func q(_ x: CGFloat) -> CGFloat { guard let g = geo, g.ring > 0 else { return 0 }; let r = x.truncatingRemainder(dividingBy: g.ring); return r < 0 ? r + g.ring : r }
    // The title: the slowest layer across the sections; across the wrap it leaves in the direction it was going and comes
    // back from the other side.
    private func titleX(_ x: CGFloat) -> CGFloat {
        guard let g = geo else { return 0 }
        let q = q(x)
        if q <= g.travel { return -g.titleRate * q }
        let f = (q - g.travel) / max(g.sec, 1)
        let out = -(g.titleW + g.leading + 30)
        if f < 0.5 { let k = f / 0.5; return -g.titleRate * g.travel + (out - (-g.titleRate * g.travel)) * k }
        let k = (f - 0.5) / 0.5
        return g.W + (0 - g.W) * k
    }
    // The background: its own rate across the sections, swung back to its start across the wrap (never cut).
    private func bgX(_ x: CGFloat) -> CGFloat {
        guard let g = geo else { return 0 }
        let q = q(x)
        if q <= g.travel { return -g.bgRate * q }
        let f = (q - g.travel) / max(g.sec, 1)
        return -g.bgRate * g.travel * (1 - f)
    }
    // Each section on the turn of the ring that covers [lo − sec, lo − sec + ring): with the ring at least the screen and
    // two sections wide, every section shows at most once over a landing's whole span.
    private func place(span: (CGFloat, CGFloat)) {
        guard let g = geo else { return }
        let lo = min(span.0, span.1) - g.sec
        // The strip's own origin is a turn of the ring, so its layer moves by less than a ring.
        for (i, h) in hosts.enumerated() {
            var x = CGFloat(i) * g.sec
            let k = ((lo - x) / g.ring).rounded(.up)
            x += k * g.ring
            h.view.layer.position = CGPoint(x: x - base, y: 0)
        }
    }
    private var base: CGFloat = 0
    private func stripX(_ x: CGFloat) -> CGFloat { (geo?.leading ?? 0) - (x - base) }

    private func apply(_ x: CGFloat, span: (CGFloat, CGFloat)) {
        guard let g = geo else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        // Keep the strip's numbers small: its base moves by whole turns of the ring.
        base = (min(span.0, span.1) / g.ring).rounded(.down) * g.ring - g.ring
        place(span: span)
        strip.layer.setAffineTransform(CGAffineTransform(translationX: stripX(x), y: 0))
        titleHost?.view.layer.setAffineTransform(CGAffineTransform(translationX: titleX(x), y: 0))
        bgHost?.view.layer.setAffineTransform(CGAffineTransform(translationX: bgX(x), y: 0))
        CATransaction.commit()
    }

    // MARK: The finger

    @objc private func panned(_ r: UIPanGestureRecognizer) {
        guard let g = geo else { return }
        switch r.state {
        case .began:
            stopLanding()
            startP = p + r.translation(in: view).x
            moving(true)
            TouchTravel.swiped = true
        case .changed:
            p = startP - r.translation(in: view).x
            apply(p, span: (p, p))
        case .ended, .cancelled, .failed:
            p = startP - r.translation(in: view).x
            let v = -r.velocity(in: view).x
            let w = max(g.sec, 1)
            let from = (startP / w).rounded()
            let at = p / w
            var to: CGFloat = abs(v) > 0.5 * w ? (v > 0 ? at.rounded(.down) + 1 : at.rounded(.up) - 1) : at.rounded()
            to = max(from - 1, min(from + 1, to))
            releasedAt = CACurrentMediaTime()
            if to != from { tick.selectionChanged() }
            land(to * w, steps: Int(to - from), drag: (p - startP) / w, v: v / w)
        default: break
        }
    }

    func gestureRecognizer(_ r: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // The peek's tap only off the section at rest (that one's own buttons take their taps).
        guard r === peekTap else { return true }
        guard hosts.indices.contains(page), let v = touch.view else { return true }
        return !v.isDescendant(of: hosts[page].view)
    }
    func gestureRecognizerShouldBegin(_ r: UIGestureRecognizer) -> Bool {
        guard r === pan else { return true }
        // Start's edit state: a drag moves a tile, never the panorama.
        if StartLayout.shared.editing { return false }
        let v = pan.velocity(in: view)
        return abs(v.x) > abs(v.y)
    }
    // The sections' own vertical scrolls wait for the panorama's pan to fail (it does at once on a vertical drag).
    func gestureRecognizer(_ r: UIGestureRecognizer, shouldBeRequiredToFailBy o: UIGestureRecognizer) -> Bool {
        r === pan && o.view is UIScrollView && o is UIPanGestureRecognizer && (o.view?.isDescendant(of: view) ?? false)
    }

    // MARK: Landing

    private func land(_ to: CGFloat, steps: Int = 0, drag: CGFloat = 0, v: CGFloat = 0) {
        guard let g = geo else { return }
        let from = p
        page = Int((q(to) / max(g.sec, 1)).rounded()) % g.count
        activate()
        PanoPage.shared.land(page, duration: abs(to - from) < 0.5 ? 0 : PageLander.duration)
        if abs(to - from) < 0.5 {
            p = to; apply(p, span: (p, p)); rested(steps: steps, drag: drag, v: v); return
        }
        let d = PageLander.duration
        let n = 30
        let ts = (0...n).map { Double($0) / Double(n) }
        let xs = ts.map { from + (to - from) * CGFloat(PageLander.ease($0)) }
        p = to
        apply(to, span: (from, to))
        landingID += 1
        let id = landingID
        landing = (to, CACurrentMediaTime(), from)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.landingID == id, self.landing != nil else { return }
                self.landing = nil
                self.rested(steps: steps, drag: drag, v: v)
            }
        }
        anim(strip.layer, xs.map(stripX), ts, d, jumps: false)
        if let t = titleHost?.view.layer { anim(t, xs.map(titleX), ts, d, jumps: true) }
        if let b = bgHost?.view.layer { anim(b, xs.map(bgX), ts, d, jumps: false) }
        CATransaction.commit()
    }
    private func anim(_ layer: CALayer, _ values: [CGFloat], _ times: [Double], _ d: Double, jumps: Bool) {
        var vs: [CGFloat] = [], ks: [Double] = []
        for (i, v) in values.enumerated() {
            // The title's leap from one side to the other across the wrap: off screen both sides, taken in no time.
            if jumps, let last = vs.last, abs(v - last) > (geo?.W ?? 400) * 0.9 { vs.append(last); ks.append(times[i]); vs.append(v); ks.append(times[i]); continue }
            vs.append(v); ks.append(times[i])
        }
        let a = CAKeyframeAnimation(keyPath: "transform.translation.x")
        a.values = vs.map { NSNumber(value: Double($0)) }
        a.keyTimes = ks.map { NSNumber(value: $0) }
        a.calculationMode = .linear
        a.duration = d
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        layer.add(a, forKey: "land")
    }
    // Where a landing is on screen now, its animations taken off (a finger came down on it).
    private func stopLanding() {
        guard let l = landing else { return }
        landing = nil
        landingID += 1
        if let pres = strip.layer.presentation() {
            let tx = pres.affineTransform().tx
            p = (geo?.leading ?? 0) - tx + base
        } else { p = l.to }
        for layer in [strip.layer, titleHost?.view.layer, bgHost?.view.layer].compactMap({ $0 }) { layer.removeAnimation(forKey: "land") }
        apply(p, span: (p, p))
    }
    private func catchLanding() {
        guard landing != nil else { return }
        stopLanding()
        caught = true
        moving(true)
    }
    // Let go of a caught landing without a drag: it lands again from there.
    private func letGoOfCatch() {
        guard caught else { return }
        caught = false
        guard pan.state == .possible || pan.state == .failed, landing == nil, let g = geo else { return }
        land((p / max(g.sec, 1)).rounded() * g.sec)
    }
    private func rested(steps: Int, drag: CGFloat, v: CGFloat) {
        caught = false
        moving(false)
        // Back on the ring's first turn at rest, so the numbers never grow.
        if let g = geo { let r = q(p); if abs(r - p) > 0.5 { p = r; apply(p, span: (p, p)) }; page = Int((r / max(g.sec, 1)).rounded()) % g.count }
        activate()
        HomeRest.page = page
        let ms = releasedAt > 0 ? (CACurrentMediaTime() - releasedAt) * 1000 : 0
        let line = String(format: "land %d drag %.2f v %.2f settle_ms %.0f pano %d", steps, drag, v, ms, page)
        HitchLog.shared.note(line)
        MotionProbe.shared.note(line)
        releasedAt = 0
    }
    private func moving(_ on: Bool) {
        HomeSwipe.moving = on
        Store.shared.scrolling = on
    }
}

// A finger's touch-down and lift anywhere on the panorama, for catching a landing; it never recognises or delays anything.
private final class Catch: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var down: () -> Void = {}
    var up: () -> Void = {}
    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false; delaysTouchesBegan = false; delaysTouchesEnded = false
        delegate = self
    }
    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent) { down() }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent) { finish(e) }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent) { finish(e) }
    private func finish(_ e: UIEvent) {
        if e.allTouches?.allSatisfy({ $0.phase == .ended || $0.phase == .cancelled }) ?? true { up(); state = .failed }
    }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }
}
#endif
