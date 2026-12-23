import SwiftUI
#if canImport(UIKit)
import UIKit
import CoreText
#endif

// Continuum on the phone postures (folded and upright): the name he tapped flies from its row to the new page's title and
// IS that title (Richard's first tap, warden #35). WinJS's continuum has the name leave its row and the title arrive in one
// 350 ms move (Animations.js continuumForwardIn: 350 ms, cubic-bezier(0.33, 0.18, 0.11, 1)); here one drawing of the name
// makes the whole way at that length and on that curve, so there is never a second title to swap to. The straight path from
// row to title is the app's own (no source: WinJS drops the name 150 px and raises the title from 225 px below).
//
// Until run 182 what flew was a picture of the whole row (cover, rank and bar), which came to rest beside the clock and was
// then swapped for the title; and where the row had been was a black box, or a slab of ground. Now only the word leaves: the
// row stays in the leaving page with the ground closed over its name, and the page's own title is drawn from its first frame
// as nothing (TitleHold) and shown under the flown name, letter on letter, once it is there.

// Where a row draws its name, told by the row (fliesName) to the button that opens it (Opens), in the button's own space:
// said once as the row is laid out, never as it scrolls.
@MainActor final class NameSpot {
    var rect: CGRect = .zero
    var text = ""
    var size: CGFloat = 30
    var weight: Font.Weight = .light
}
private struct NameSpotKey: EnvironmentKey { static let defaultValue: NameSpot? = nil }
extension EnvironmentValues {
    var nameSpot: NameSpot? { get { self[NameSpotKey.self] } set { self[NameSpotKey.self] = newValue } }
}
let opensSpace = "opens-label"
private struct FliesName: ViewModifier {
    let text: String
    let size: CGFloat
    let weight: Font.Weight
    @Environment(\.nameSpot) private var spot
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .named(opensSpace)) } action: { r in
            guard let spot else { return }
            spot.rect = r; spot.text = text; spot.size = size; spot.weight = weight
        }
    }
}
extension View {
    // This text is the name of what its row opens: at a tap it flies to the page's title. `size` is the size it is set at
    // (only to tell one line from two; the size drawn is read from its width).
    func fliesName(_ text: String, size: CGFloat = 30, _ weight: Font.Weight = .light) -> some View {
        modifier(FliesName(text: text, size: size, weight: weight))
    }
}

// The title on its way: the page that opens with this name draws its title as nothing (its place kept) from its very first
// frame, until the flown name is there; then the title is shown under it and the flown one taken off a moment later.
@MainActor @Observable final class TitleHold {
    static let shared = TitleHold()
    private(set) var held: String?
    @ObservationIgnored private var serial = 0
    func hold(_ s: String) {
        serial += 1; held = s.lowercased()
        let id = serial
        // Never kept back for good, whatever became of the push.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { MainActor.assumeIsolated { if self.serial == id { self.release() } } }
    }
    func release() { if held != nil { var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { held = nil } } }
}

// How a page's title is set (HubTitle's own rule, worked out here for the flight): its size stepped down to fit where the
// side strip is beside it, one size where it isn't, running off the edge if it must.
enum TitleFit {
    static let page: CGFloat = 72
    static let lead: CGFloat = S.margin - 3
    // What the side strip takes from a title's room (HubTitle's trailing padding).
    static func pad(strip: CGFloat) -> CGFloat { strip > 0 ? strip + 8 + ClearOfStrip.backOverhang + TitleEdge.fade : 0 }
    static func size(_ text: String, room: CGFloat, strip: CGFloat, k: CGFloat) -> CGFloat {
        let base = page * min(max(k, 0.9), 1.25)
        let least: CGFloat = strip > 0 ? 0.7 : 1
        for s in stride(from: 1.0, through: Double(least) - 0.001, by: -0.05) {
            let f = CGFloat(s)
            if textWidth(text, size: base * f, tracking: -1.5 * f, face: Z.lower()) + lead + S.margin <= room - pad(strip: strip) { return base * f }
        }
        return base
    }
}

#if canImport(UIKit)
@MainActor final class NameFlight {
    struct Source { let rect: CGRect; let text: String; let size: CGFloat; let weight: Font.Weight }
    // WinJS continuumForwardIn: 350 ms on cubic-bezier(0.33, 0.18, 0.11, 1).
    nonisolated static let time = 0.35
    static var curve: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.33, 0.18, 0.11, 1) }

    let source: Source
    private let title: String
    private let box = UIView()
    private let from: UILabel, to: UILabel
    private let strip: CGFloat
    private let titleSize: CGFloat, k0: CGFloat
    private var start = CGPoint.zero
    // How much the page's title differs in size from the one worked out here (1: not at all), known once the page is laid out.
    private var end: CGFloat = 1
    private(set) var goal: CGPoint?
    private(set) var ends: CFTimeInterval = 0
    private weak var win: UIWindow?

    init(_ s: Source, in win: UIWindow) {
        source = s; self.win = win
        title = s.text.lowercased()
        strip = win.safeAreaInsets.right
        let k = UIFontMetrics(forTextStyle: .largeTitle).scaledValue(for: 1)
        titleSize = TitleFit.size(title, room: win.bounds.width - win.safeAreaInsets.left, strip: strip, k: k)
        let base = TitleFit.page * min(max(k, 0.9), 1.25)
        // The size the row really drew its name at (a shrunk line, larger text): its width over the same words at 100 pt.
        let face = Z.name(s.weight)
        let wide = textWidth(s.text, size: 100, face: face)
        let short = s.rect.height < s.size * 1.9
        let oneLine = short || wide * s.size / 100 <= s.rect.width + 2
        let drawn = oneLine && wide > 1 ? min(s.size * 1.6, max(s.size * 0.6, s.rect.width / wide * 100)) : s.size
        // A cut line is as wide as its row allows, not as its words are: then it is set at the size it was given.
        let row = oneLine && drawn < s.size * 0.8 ? s.size : drawn
        k0 = row / titleSize
        let tf = UIFont(name: Z.lower(), size: titleSize) ?? .systemFont(ofSize: titleSize, weight: .light)
        let rf = UIFont(name: face, size: titleSize) ?? .systemFont(ofSize: titleSize, weight: .light)
        // The title as the page draws it (HubTitle.line): lowercase, tracked, white at 0.94.
        to = UILabel()
        to.attributedText = NSAttributedString(string: title, attributes: [.font: tf, .kern: -1.5 * titleSize / base, .foregroundColor: UIColor(white: 1, alpha: 0.94)])
        let tw = ceil((title as NSString).size(withAttributes: [.font: tf, .kern: -1.5 * titleSize / base]).width) + 4
        to.lineBreakMode = .byClipping
        to.frame = CGRect(x: 0, y: 0, width: tw, height: tf.lineHeight)
        to.alpha = 0
        // The name as the row draws it, at the title's size inside the box, which begins scaled down onto the row.
        from = UILabel()
        from.attributedText = NSAttributedString(string: s.text, attributes: [.font: rf, .foregroundColor: UIColor.white])
        from.numberOfLines = oneLine ? 1 : 2
        from.lineBreakMode = oneLine ? .byTruncatingTail : .byWordWrapping
        let up = tf.ascender - rf.ascender
        from.frame = CGRect(x: 0, y: up, width: max(s.rect.width / k0, 10) + (oneLine ? 2 : 0), height: rf.lineHeight)
        if !oneLine { from.frame.size.height = from.sizeThatFits(CGSize(width: from.frame.width, height: rf.lineHeight * 2.2)).height }
        start = CGPoint(x: s.rect.minX, y: s.rect.minY + (short ? max(0, (s.rect.height - rf.lineHeight * k0) / 2) : 0) - up * k0)
        box.isUserInteractionEnabled = false
        box.accessibilityElementsHidden = true
        box.layer.anchorPoint = .zero
        box.bounds = CGRect(x: 0, y: 0, width: tw, height: tf.lineHeight)
        box.layer.position = start
        box.layer.transform = CATransform3DMakeScale(k0, k0, 1)
        box.addSubview(from); box.addSubview(to)
        win.addSubview(box)
    }

    // Where the title's letters begin, from the page's title mark (its whole row, in window points).
    static func letters(_ mark: CGRect) -> CGPoint { CGPoint(x: mark.minX + TitleFit.lead, y: mark.minY) }

    // Off to `p` at `t`: the whole way on continuum's curve, the row's capitals giving way to the title's lowercase on the way.
    func fly(to p: CGPoint, at t: CFTimeInterval) {
        goal = p; ends = t + Self.time
        clip(p)
        move(from: start, k: k0, to: p, at: t, time: Self.time)
        // The row's own lettering gives way to the title's in one frame, both told to the render server for the same instant,
        // 50 ms into the flight (where it moves fastest). Until run 185 the two crossed over 0.13 s "so the word never thins
        // out": two drawings of the name, of different widths, one over the other, and a film step that fell there showed two
        // names (run 185 review, finding 3: "two copies of the tapped name ... a ghost over it"). Windows Phone's own pages
        // cut too (WinJS's snap-in and snap-out opacity).
        let cut = t + Self.time * 0.15
        step(to.layer, shown: true, at: cut)
        step(from.layer, shown: false, at: cut)
    }
    // The page is laid out and its title isn't quite where it was thought to be (a first page at this size): on to the real
    // place from wherever the name has got to, there no sooner than it would have been.
    func aim(_ mark: CGRect, now: CFTimeInterval) {
        let p = Self.letters(mark)
        let r = mark.height / max(1, to.frame.height)
        let was = end
        // One step of the title's own shrinking or more (5 %); less is the difference between two ways of measuring a line.
        end = abs(r - 1) > 0.03 && r > 0.6 && r < 1.5 ? r : 1
        guard let g = goal else { fly(to: p, at: now); return }
        if abs(g.x - p.x) < 0.5, abs(g.y - p.y) < 0.5, end == was { return }
        let l = box.layer.presentation() ?? box.layer
        let k = (l.value(forKeyPath: "transform.scale.x") as? CGFloat) ?? 1
        let left = max(0.15, ends - now)
        goal = p; ends = now + left
        clip(p)
        move(from: l.position, k: k, to: p, at: now, time: left)
    }
    private func move(from a: CGPoint, k: CGFloat, to b: CGPoint, at t: CFTimeInterval, time: Double) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        box.layer.position = b
        box.layer.transform = CATransform3DMakeScale(end, end, 1)
        for (path, x, y) in [("position.x", a.x, b.x), ("position.y", a.y, b.y), ("transform.scale", k, end)] {
            let m = CABasicAnimation(keyPath: path)
            m.fromValue = x; m.toValue = y
            m.beginTime = t; m.duration = time; m.timingFunction = Self.curve
            m.fillMode = .both; m.isRemovedOnCompletion = false
            m.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            box.layer.add(m, forKey: path)
        }
        CATransaction.commit()
    }
    // Unseen until `t` and seen from it on (or the other way round), with nothing between.
    private func step(_ l: CALayer, shown: Bool, at t: CFTimeInterval) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        l.opacity = shown ? 1 : 0
        let now = CACurrentMediaTime()
        if t > now {
            let o = CABasicAnimation(keyPath: "opacity")
            o.fromValue = shown ? 0 : 1; o.toValue = shown ? 0 : 1
            o.beginTime = now; o.duration = t - now
            o.fillMode = .backwards
            l.add(o, forKey: "fade")
        } else { l.removeAnimation(forKey: "fade") }
        CATransaction.commit()
    }
    // A name too long for the page ends where the title does: faded short of the side strip's clock, or off the screen.
    private func clip(_ p: CGPoint) {
        guard strip > 0, let win else { return }
        let end = win.bounds.width - strip - 8 - ClearOfStrip.backOverhang - p.x
        guard to.frame.width > end - TitleEdge.fade, end > 60 else { return }
        let m = CAGradientLayer()
        m.frame = CGRect(x: 0, y: -20, width: end, height: to.frame.height + 40)
        m.startPoint = CGPoint(x: 0, y: 0.5); m.endPoint = CGPoint(x: 1, y: 0.5)
        m.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        m.locations = [0, NSNumber(value: Double((end - TitleEdge.fade) / end)), 1]
        to.layer.mask = m
    }

    // The name lifted out of the leaving page's picture: the page's ground, read from a sliver just left of the name, drawn
    // across its place and faded out at its right end, so the row is left with an empty place and never a box.
    func lift(from still: UIView, in win: UIWindow) {
        let r = source.rect.insetBy(dx: -3, dy: -1)
        let x = r.minX - 4
        guard x >= 0, r.width > 4, r.height > 4,
              let ground = win.resizableSnapshotView(from: CGRect(x: x, y: r.minY, width: 2, height: r.height), afterScreenUpdates: false, withCapInsets: .zero) else { return }
        let wide = CGRect(x: r.minX, y: r.minY, width: r.width + 14, height: r.height)
        ground.frame = still.convert(wide, from: win)
        ground.isUserInteractionEnabled = false
        let m = CAGradientLayer()
        m.frame = ground.bounds
        m.startPoint = CGPoint(x: 0, y: 0.5); m.endPoint = CGPoint(x: 1, y: 0.5)
        m.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        m.locations = [0, NSNumber(value: Double(3 / wide.width)), NSNumber(value: Double((wide.width - 14) / wide.width)), 1]
        ground.layer.mask = m
        still.addSubview(ground)
    }

    // The page's own title shown under the name, then the name taken off: the same letters in the same place.
    func land(at t: CFTimeInterval, page: UIView?) {
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, t - CACurrentMediaTime())) { [self] in
            MainActor.assumeIsolated {
                if let page, let mark = TitleMarkView.find(in: page), let g = goal {
                    let p = Self.letters(mark.convert(mark.bounds, to: nil))
                    HitchLog.shared.note(String(format: "turn title lands off by %.1f, %.1f, size %.2f", p.x - g.x, p.y - g.y, end))
                }
                TitleHold.shared.release()
            }
            // Two turns of the main thread and a few frames on, so the title has been drawn before the name goes; however busy
            // the page is, the two happen in that order.
            DispatchQueue.main.async { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { MainActor.assumeIsolated { self.box.removeFromSuperview() } } }
        }
    }
    func drop() { box.removeFromSuperview(); TitleHold.shared.release() }
}
#endif
