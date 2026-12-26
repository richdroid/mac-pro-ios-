import SwiftUI
#if canImport(UIKit)
import UIKit

// Home's kept picture giving way to the live Home at an opening. It faded away whole: every tile that had something new on it
// changed in the same fifth of a second, one set of words through another (run 217, launch-home 37.3: the song's tile, "today"
// and two more). Now only what is the same is let go that way, unseen; each tile that has changed keeps its old face and turns
// to its new one as his live tiles always do, one after another from the top: Windows Phone's flip (WP7's HubTile, 0.85 s on
// CubicEase out), Windows 8.1's slide up (WinJS's peek curve). Under a finger, a scroll, or a page on its way nothing turns: the
// tile he is touching waits for the finger, and a Home that moves is live at once.
@MainActor final class LaunchHandover {
    // The picture, or old faces of tiles, still over the live Home: no tile moves by itself under it (TileClock.still).
    private(set) static var up = false
    static func begin() { up = true }
    static func end() { up = false }

    private struct Tile { let id: String; let rect: CGRect; let box: FrameBox; let view: UIView; let old: UIView }
    private let cover: UIView
    private let home: UIView
    private var tiles: [Tile] = []
    private let done: () -> Void
    private var link: CADisplayLink?
    private var next: CFTimeInterval = 0
    private var turned: [Tile] = []
    private let began = CACurrentMediaTime()
    private static var now: LaunchHandover?
    // No source for how far apart (WP's own ticks are 0.1 to 3 s): own, so one is well under way before the next begins.
    private static let apart = 0.24

    // `cover` holds the picture (its first view), over the whole window.
    static func run(_ cover: UIView, picture: CGImage, fade: Double, done: @escaping () -> Void) {
        func leave(_ why: String) {
            LaunchLog.mark("tiles handed over: " + why)
            UIView.animate(withDuration: fade, delay: 0, options: [.curveLinear, .allowUserInteraction]) { cover.alpha = 0 } completion: { _ in done() }
        }
        // The picture fades to Start as it now is, and that is all (before, the tiles that had changed were each turned over
        // from the picture, a door's turn beside the tiles' own, one after another while the app was still loading; and
        // Start was drawn a second time on the main thread to find them). What follows is kept for the films' comparison
        // only (-handoverTurns YES).
        guard UserDefaults.standard.bool(forKey: "handoverTurns") else { leave("faded to Start as it is"); return }
        guard !UIAccessibility.isReduceMotionEnabled, cover.window != nil, let nav = TopBar.navigation(), nav.viewControllers.count == 1,
              let home = nav.topViewController?.view, let win = home.window else { leave("at once"); return }
        if TouchClock.shared.fingers > 0 || moving { leave("at once, he has it"); return }
        let bounds = win.bounds
        let places = TileClock.shared.places().filter { bounds.insetBy(dx: -1, dy: -1).intersects($0.rect) && $0.rect.width > 40 && $0.rect.height > 40 }
            .sorted { abs($0.rect.minY - $1.rect.minY) > 8 ? $0.rect.minY < $1.rect.minY : $0.rect.minX < $1.rect.minX }
        // What is on the live Home now against the picture, both a quarter of the size.
        let small = CGSize(width: (bounds.width / 4).rounded(), height: (bounds.height / 4).rounded())
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        let live = UIGraphicsImageRenderer(size: bounds.size, format: f).image { _ in home.drawHierarchy(in: home.convert(home.bounds, to: nil), afterScreenUpdates: false) }.cgImage
        guard let a = pixels(picture, small), let b = live.flatMap({ pixels($0, small) }) else { leave("at once, not compared"); return }
        let w = Int(small.width)
        let changed = places.filter { HandoverRule.changed(a, b, width: w, x: Int($0.rect.minX / 4), y: Int($0.rect.minY / 4), w: Int($0.rect.width / 4), h: Int($0.rect.height / 4)) }
        LaunchLog.mark("tiles handed over: \(changed.count) of \(places.count) have changed (\(changed.map(\.id).joined(separator: " ")))")
        guard !changed.isEmpty else { leave("nothing new"); return }
        let me = LaunchHandover(cover, home, done)
        for p in changed {
            guard let new = home.resizableSnapshotView(from: home.convert(p.rect, from: nil), afterScreenUpdates: false, withCapInsets: .zero) else { continue }
            let v = UIView(frame: cover.convert(p.rect, from: nil))
            v.isUserInteractionEnabled = false
            // What shows round a tile as it turns is the ground beside it.
            v.backgroundColor = ground(a, w, Int(small.height), p.rect)
            var persp = CATransform3DIdentity; persp.m34 = -1 / 900
            v.layer.sublayerTransform = persp
            let old = UIView(frame: v.bounds)
            old.layer.contents = picture
            old.layer.contentsRect = CGRect(x: p.rect.minX / bounds.width, y: p.rect.minY / bounds.height, width: p.rect.width / bounds.width, height: p.rect.height / bounds.height)
            old.layer.isDoubleSided = false
            new.frame = v.bounds; new.layer.isDoubleSided = false; new.isHidden = true
            v.addSubview(new); v.addSubview(old)
            cover.addSubview(v)
            me.tiles.append(Tile(id: p.id, rect: p.rect, box: p.box, view: v, old: old))
        }
        // All that has not changed: gone under the same picture of itself.
        UIView.animate(withDuration: fade, delay: 0, options: [.curveLinear, .allowUserInteraction]) { cover.subviews.first?.alpha = 0 }
        me.next = CACurrentMediaTime() + fade + 0.1
        now = me
        let l = CADisplayLink(target: me, selector: #selector(tick))
        l.add(to: .main, forMode: .common)
        me.link = l
    }
    private init(_ cover: UIView, _ home: UIView, _ done: @escaping () -> Void) { self.cover = cover; self.home = home; self.done = done }

    private static var moving: Bool { Store.shared.scrolling || HomeSwipe.moving || PushTurn.shared.busy || HomeLeave.shared.chosen != nil || StartLayout.shared.editing || PostureStill.shared.isUp || PinMenu.shared.open != nil }
    @objc private func tick() {
        // Home has moved, turned, been left or gone to the back: the old faces go at once, all of them.
        let gone = (TopBar.navigation()?.viewControllers.count ?? 1) > 1 || UIApplication.shared.applicationState == .background
        // (By its middle, a few points allowed: a pressed tile tilts.)
        let shifted = (tiles + turned).contains { let r = $0.box.frame; return abs(r.midX - $0.rect.midX) > 5 || abs(r.midY - $0.rect.midY) > 5 }
        if gone || shifted || Self.moving || cover.window == nil || CACurrentMediaTime() - began > 8 { finish("let go"); return }
        guard !tiles.isEmpty else { if turned.isEmpty { finish("done") }; return }
        guard CACurrentMediaTime() >= next else { return }
        // Not the one under his finger.
        let held = TouchClock.shared.fingers > 0 ? TouchClock.shared.downPoint : nil
        guard let i = tiles.firstIndex(where: { t in held.map { !t.rect.insetBy(dx: -6, dy: -6).contains($0) } ?? true }) else { return }
        let t = tiles.remove(at: i)
        next = CACurrentMediaTime() + Self.apart
        turned.append(t)
        turn(t) { [weak self] in t.view.removeFromSuperview(); self?.turned.removeAll { $0.id == t.id } }
        HitchLog.shared.note("tile flip \(t.id) handed over")
    }
    private func turn(_ t: Tile, _ then: @escaping () -> Void) {
        guard let new = t.view.subviews.first else { then(); return }
        new.isHidden = false
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { then() } }
        func move(_ v: UIView, _ key: String, _ from: Double, _ to: Double, _ d: Double, _ c: CAMediaTimingFunction) {
            let a = CABasicAnimation(keyPath: key)
            a.fromValue = from; a.toValue = to; a.duration = d; a.timingFunction = c
            a.fillMode = .both; a.isRemovedOnCompletion = false
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            v.layer.add(a, forKey: "handover")
        }
        if W8.on {
            t.view.clipsToBounds = true
            t.view.layer.sublayerTransform = CATransform3DIdentity
            let h = Double(t.view.bounds.height)
            move(t.old, "transform.translation.y", 0, -h, W8.peek / 2, W8.curve)
            move(new, "transform.translation.y", h, 0, W8.peek / 2, W8.curve)
        } else {
            let c = CAMediaTimingFunction(controlPoints: 0.215, 0.61, 0.355, 1)
            move(t.old, "transform.rotation.x", 0, -Double.pi, 0.85, c)
            move(new, "transform.rotation.x", Double.pi, 0, 0.85, c)
        }
        CATransaction.commit()
    }
    private func finish(_ why: String) {
        link?.invalidate(); link = nil
        LaunchLog.mark("tiles handed over: \(why)" + (tiles.isEmpty ? "" : ", \(tiles.count) not turned"))
        Self.now = nil
        done()
    }

    // MARK: Pixels
    private static func pixels(_ i: CGImage, _ s: CGSize) -> [UInt8]? {
        let w = Int(s.width), h = Int(s.height)
        guard w > 0, h > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: ArtStore.displaySpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.interpolationQuality = .medium
        c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.data.map { Array(UnsafeBufferPointer(start: $0.assumingMemoryBound(to: UInt8.self), count: w * h * 4)) }
    }
    private static func ground(_ a: [UInt8], _ w: Int, _ h: Int, _ r: CGRect) -> UIColor {
        let x = min(w - 1, max(0, Int(r.minX / 4) - 1)), y = min(h - 1, max(0, Int(r.midY / 4))), k = (y * w + x) * 4
        return UIColor(red: CGFloat(a[k]) / 255, green: CGFloat(a[k + 1]) / 255, blue: CGFloat(a[k + 2]) / 255, alpha: 1)
    }
}
#else
@MainActor enum LaunchHandover { static let up = false }
#endif
