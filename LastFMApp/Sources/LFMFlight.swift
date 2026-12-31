import SwiftUI
#if canImport(UIKit)
import UIKit
import CoreText
#endif

// Continuum on the phone postures (folded and upright), as Windows Phone 8.1's own library plays it (animation-sources A12,
// A13; WinJS Animations.js continuumForwardOut and continuumForwardIn; the figures and the rule that times them are in
// LFMMotionRule.swift, tested by ci/lfm-rules-test.sh). The name he tapped leaves its row where it stands: about its left
// foot it tips back to 80 degrees, grows to 1.5 and sinks, 152 ms, and is gone. In that same frame the page's title is
// there, 225 px (of the source's 400 px screen) below its place, tipped and half as large again, and comes up to rest in 350 ms. The
// name is on the glass once at every moment: never both drawings, never neither.
//
// Until 12-23 one drawing of the name flew the straight way from its row to the title's place in 350 ms. That path was the
// app's own; Windows has no such flight (warden's gap 2a). What is kept from it: only the word leaves, the row stays in the
// leaving page with the ground closed over its name, and the page's own title is drawn from its first frame as nothing
// (TitleHold) and shown under the title that came, letter on letter, once it is at rest.

// Where a row draws its name, told by the row (fliesName) to the button that opens it (Opens), in the button's own space:
// said once as the row is laid out, never as it scrolls.
@MainActor final class NameSpot {
    var rect: CGRect = .zero
    var text = ""
    var size: CGFloat = ListItem.titleSize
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
        // On the way back from the page it opened, the name comes down to its row again (NameBack): the row's own drawing
        // of it is not shown until that one is at rest.
        let back = spot.map { NameReturn.shared.spot == ObjectIdentifier($0) } ?? false
        content.opacity(back ? 0 : 1).onGeometryChange(for: CGRect.self) { $0.frame(in: .named(opensSpace)) } action: { r in
            guard let spot else { return }
            spot.rect = r; spot.text = text; spot.size = size; spot.weight = weight
        }
        // (A row used again for another name, as a chart's is: a name of the same width moves nothing.)
        .onChange(of: text) { _, t in spot?.text = t }
        // A row's name is its first line: in a pivot page coming in, the first of the lines that catch up (LFMPager.swift).
        .pivotLine(1)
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
    // The small capitals over the title ("ARTIST") are held with it, and fade in where they stand once the page is at rest. Drawn
    // with the page they grew with it from half its size while the title already stood at its place, so they began under the title
    // and went up through it (run 267, tap-twice-portrait 40.10 to 40.25).
    private(set) var caps = false
    @ObservationIgnored private var serial = 0
    func hold(_ s: String) {
        serial += 1; held = s.lowercased()
        if !caps { var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { caps = true } }
        let id = serial
        // Never kept back for good, whatever became of the push.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { MainActor.assumeIsolated { if self.serial == id { self.release() } } }
    }
    func releaseCaps() { if caps { var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { caps = false } } }
    func release() {
        if held != nil { var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { held = nil } }
        if caps { withAnimation(.linear(duration: W8.fadeIn)) { caps = false } }
    }
}

// The row whose name is on its way back to it (Back from the page it opened; NameBack): that row draws no name of its own
// meanwhile. Never kept back for good, whatever became of the turn.
@MainActor @Observable final class NameReturn {
    static let shared = NameReturn()
    private(set) var spot: ObjectIdentifier?
    @ObservationIgnored private var serial = 0
    func hold(_ s: ObjectIdentifier) {
        serial += 1
        set(s)
        let id = serial
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { MainActor.assumeIsolated { if self.serial == id { self.release() } } }
    }
    func release() { if spot != nil { set(nil) } }
    private func set(_ s: ObjectIdentifier?) { var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { spot = s } }
}

// How a page's title is set (HubTitle's own rule, worked out here for the flight): its size stepped down to fit where the
// side strip is beside it, one size where it isn't, running off the edge if it must.
enum TitleFit {
    // In the page's own measure (PageHead: WP.pt(72)). It was 72 points, a quarter larger than the title it came to be: upright it
    // rose over Back and shrank to its size in one frame as the page came (run 260, tap-twice-portrait 76.32 to 76.35).
    static var page: CGFloat { WP.pt(72) }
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
    struct Source {
        let rect: CGRect; let text: String; let size: CGFloat; let weight: Font.Weight
        // The row that said it, and where it draws its name now (nil once the row is gone): for the way back.
        var spot: ObjectIdentifier? = nil
        var now: (@MainActor () -> CGRect?)? = nil
    }

    let source: Source
    private let title: String
    // The row's own lettering, where the row has it, hung from its left foot; and the title's, in a box at the title's place,
    // hung from its left middle (WinJS: transform-origin "0px 100%" and "0px 50%").
    private let leaver = UIView(), comer = UIView()
    private let from: UILabel, to: UILabel
    private let strip: CGFloat, width: CGFloat
    // How much the page's title differs in size from the one worked out here (1: not at all), known once the page is laid out.
    private var end: CGFloat = 1
    // Where the title's letters begin, once known; when the name begins to leave its row, once told.
    private(set) var goal: CGPoint?
    private(set) var leavesAt: CFTimeInterval?
    // When the title begins to come (the moment the name has left) and when it is at rest.
    var risesAt: CFTimeInterval? { leavesAt.map { $0 + Continuum.nameOut } }
    var ends: CFTimeInterval { (risesAt ?? 0) + Continuum.inTime }

    // `under`: the bar the title passes beneath on its way (Back's), as all that is scrolled on a page does.
    init(_ s: Source, in win: UIWindow, under nav: UINavigationController? = nil) {
        source = s
        title = s.text.lowercased()
        strip = win.safeAreaInsets.right
        width = win.bounds.width
        let k = UIFontMetrics(forTextStyle: .largeTitle).scaledValue(for: 1)
        let titleSize = TitleFit.size(title, room: win.bounds.width - win.safeAreaInsets.left, strip: strip, k: k)
        let base = TitleFit.page * min(max(k, 0.9), 1.25)
        let tf = UIFont(name: Z.lower(), size: titleSize) ?? .systemFont(ofSize: titleSize, weight: .light)
        inkTop = TitleInk.top(titleSize)
        // The title as the page draws it (HubTitle.line): lowercase, tracked, white at 0.94.
        to = UILabel()
        to.font = tf
        to.attributedText = NSAttributedString(string: title, attributes: [.font: tf, .kern: -1.5 * titleSize / base, .foregroundColor: UIColor(white: 1, alpha: 0.94)])
        let tw = ceil((title as NSString).size(withAttributes: [.font: tf, .kern: -1.5 * titleSize / base]).width) + 4
        to.lineBreakMode = .byClipping
        to.layer.anchorPoint = CGPoint(x: 0, y: 0.5)
        to.bounds = CGRect(x: 0, y: 0, width: tw, height: tf.lineHeight)
        to.layer.position = CGPoint(x: 0, y: tf.lineHeight / 2)
        comer.isUserInteractionEnabled = false
        comer.accessibilityElementsHidden = true
        comer.layer.anchorPoint = .zero
        comer.bounds = CGRect(x: 0, y: 0, width: tw, height: tf.lineHeight)
        comer.layer.opacity = 0
        comer.addSubview(to)
        // The name as the row draws it, in the row's own place and size.
        let (label, top) = NameFlight.rowLetters(s)
        from = label
        let size = label.bounds.size
        leaver.isUserInteractionEnabled = false
        leaver.accessibilityElementsHidden = true
        leaver.layer.anchorPoint = CGPoint(x: 0, y: 1)
        leaver.bounds = CGRect(origin: .zero, size: size)
        leaver.layer.position = CGPoint(x: s.rect.minX, y: top + size.height)
        leaver.addSubview(from)
        if let nav, nav.navigationBar.superview === nav.view { nav.view.insertSubview(comer, belowSubview: nav.navigationBar) } else { win.addSubview(comer) }
        win.addSubview(leaver)
    }

    // A row's name as the row draws it, and the top of its first line in the space `s.rect` is in.
    static func rowLetters(_ s: Source) -> (UILabel, CGFloat) {
        // The size the row really drew its name at (a shrunk line, larger text): its width over the same words at 100 pt.
        let face = Z.name(s.weight)
        let wide = textWidth(s.text, size: 100, face: face)
        let short = s.rect.height < s.size * 1.9
        let oneLine = short || wide * s.size / 100 <= s.rect.width + 2
        let drawn = oneLine && wide > 1 ? min(s.size * 1.6, max(s.size * 0.6, s.rect.width / wide * 100)) : s.size
        // A cut line is as wide as its row allows, not as its words are: then it is set at the size it was given.
        let row = oneLine && drawn < s.size * 0.8 ? s.size : drawn
        let rf = UIFont(name: face, size: row) ?? .systemFont(ofSize: row, weight: .light)
        let from = UILabel()
        from.attributedText = NSAttributedString(string: s.text, attributes: [.font: rf, .foregroundColor: UIColor.white])
        from.numberOfLines = oneLine ? 1 : 2
        from.lineBreakMode = oneLine ? .byTruncatingTail : .byWordWrapping
        var size = CGSize(width: max(s.rect.width, 10) + (oneLine ? 2 : 0), height: rf.lineHeight)
        if !oneLine { size.height = from.sizeThatFits(CGSize(width: size.width, height: rf.lineHeight * 2.2)).height }
        from.frame = CGRect(origin: .zero, size: size)
        return (from, s.rect.minY + (short ? max(0, (s.rect.height - rf.lineHeight) / 2) : 0))
    }

    // How far the title's tallest letters rise over its baseline.
    private let inkTop: CGFloat
    // The height of the title's line, for what stands under it.
    var line: CGFloat { to.bounds.height }

    // Where the title's letters begin, from the page's title mark (its whole row, in window points).
    static func letters(_ mark: CGRect) -> CGPoint { CGPoint(x: mark.minX + TitleFit.lead, y: mark.minY) }

    static func pose(_ p: Continuum.Pose) -> NSValue {
        var m = CATransform3DMakeScale(p.sx, p.sy, 1)
        m.m42 = p.dy
        return NSValue(caTransform3D: m)
    }
    // One motion handed whole to the render server: the poses the rule works out, a 120th of a second apart, from `t`.
    private func play(_ layer: CALayer, _ key: String, time: Double, at t: CFTimeInterval, pose: (Double) -> Continuum.Pose) {
        let n = Continuum.steps(time)
        let k = CAKeyframeAnimation(keyPath: "transform")
        k.values = (0...n).map { Self.pose(pose(time * Double($0) / Double(n))) }
        k.calculationMode = .linear
        k.beginTime = t; k.duration = time
        k.fillMode = .both; k.isRemovedOnCompletion = false
        k.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.add(k, forKey: key)
        CATransaction.commit()
    }

    // The name leaves its row at `t` (continuumForwardOut's item): 152 ms, and from then on it is not there.
    func leave(at t: CFTimeInterval) {
        leavesAt = t
        let w = Double(width)
        play(leaver.layer, "leave", time: Continuum.nameOut, at: t) { Continuum.leaving($0, width: w) }
        step(leaver.layer, shown: false, at: t + Continuum.nameOut)
    }
    // The title comes to `p` from `t` on (continuumForwardIn's item): unseen before `t`, whole from it, at rest 350 ms later.
    // `t` is the moment the name has left, so one takes the other's place in a single frame.
    func rise(to p: CGPoint, at t: CFTimeInterval) {
        goal = p
        CATransaction.begin(); CATransaction.setDisableActions(true)
        comer.layer.position = p
        CATransaction.commit()
        clip(p)
        let w = Double(width)
        // Past its place and back, the whole of it, as the source lands it; upright its tops go under Back and come out again (clip).
        let top = Double((to.font?.ascender ?? 0) - inkTop), reach = Double(to.bounds.height) / 2 - top
        HitchLog.shared.note(String(format: "turn title rises %.1f past its place, the source's whole%@", Continuum.past(width: w, reach: reach), comer.superview is UIWindow ? "" : ", under Back"))
        play(to.layer, "rise", time: Continuum.inTime, at: t) { Continuum.coming($0, width: w) }
        step(comer.layer, shown: true, at: t)
    }
    // The page is laid out and its title isn't quite where it was thought to be (a first page at this size), or not quite the
    // size: the title's box glides the difference over what is left of its coming (150 ms at least), so it is never seen to
    // jump. No source: own.
    func aim(_ mark: CGRect, now: CFTimeInterval) {
        guard let g = goal else { return }
        let p = Self.letters(mark)
        let r = mark.height / max(1, to.bounds.height)
        let was = end
        // One step of the title's own shrinking or more (5 %); less is the difference between two ways of measuring a line.
        end = abs(r - 1) > 0.03 && r > 0.6 && r < 1.5 ? r : 1
        if abs(g.x - p.x) < 0.5, abs(g.y - p.y) < 0.5, end == was { return }
        let left = max(0.15, ends - now)
        goal = p
        CATransaction.begin(); CATransaction.setDisableActions(true)
        comer.layer.position = p
        comer.layer.transform = CATransform3DMakeScale(end, end, 1)
        for (path, a, b) in [("position.x", g.x, p.x), ("position.y", g.y, p.y), ("transform.scale", was, end)] where a != b {
            let m = CABasicAnimation(keyPath: path)
            m.fromValue = a; m.toValue = b
            m.beginTime = now; m.duration = left; m.timingFunction = W8.curve
            m.fillMode = .backwards
            comer.layer.add(m, forKey: path)
        }
        CATransaction.commit()
        clip(p)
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
    // A name too long for the page ends where the title does: faded short of the side strip's clock, or off the screen. Cut
    // in the title's box, which does not tip or grow, so the edge stands still while the letters come up through it.
    // Upright, where Back stands over the title: the tops of its letters fade between Back's foot and its middle while they are past
    // their place, so none is ever cut through beside the button.
    private func clip(_ p: CGPoint) {
        if strip <= 0, let bar = TopBar.across() {
            let foot = bar.midY + 22 - p.y, clear = bar.midY - p.y
            guard foot < to.bounds.height else { return }
            let below = CGFloat(Continuum.rise) * width / CGFloat(Continuum.screen) + to.bounds.height * 2
            let m = CAGradientLayer()
            m.frame = CGRect(x: -40, y: clear, width: max(width, to.bounds.width) * CGFloat(Continuum.grown) + 80, height: below - clear)
            m.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor]
            m.locations = [0, NSNumber(value: Double((foot - clear) / (below - clear))), 1]
            comer.layer.mask = m
            return
        }
        guard strip > 0 else { return }
        let end = width - strip - 8 - ClearOfStrip.backOverhang - p.x
        guard to.bounds.width * CGFloat(Continuum.grown) > end - TitleEdge.fade, end > 60 else { comer.layer.mask = nil; return }
        let below = CGFloat(Continuum.rise) * width / CGFloat(Continuum.screen) + to.bounds.height * 2
        let m = CAGradientLayer()
        m.frame = CGRect(x: 0, y: -to.bounds.height, width: end, height: to.bounds.height * 2 + below)
        m.startPoint = CGPoint(x: 0, y: 0.5); m.endPoint = CGPoint(x: 1, y: 0.5)
        m.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        m.locations = [0, NSNumber(value: Double((end - TitleEdge.fade) / end)), 1]
        comer.layer.mask = m
    }

    // The name lifted out of the leaving page's picture: the page's ground, read from a sliver just left of the name, drawn
    // across its place and faded out at its right end, so the row is left with an empty place and never a box.
    // `ground`: that sliver, taken with the page's own picture, before anything of the turn is on the glass. Taken here, after the turn's
    // box had gone to the render server, it waited for that box to be drawn first: 270 of the 306 ms between a first tap and its
    // first motion (run 260, tap-twice-portrait).
    static func sliver(_ s: Source, in win: UIWindow) -> UIView? {
        let r = s.rect.insetBy(dx: -3, dy: -1)
        guard r.minX >= 4, r.width > 4, r.height > 4 else { return nil }
        return win.resizableSnapshotView(from: CGRect(x: r.minX - 4, y: r.minY, width: 2, height: r.height), afterScreenUpdates: false, withCapInsets: .zero)
    }
    func lift(from still: UIView, in win: UIWindow, ground: UIView?) {
        let r = source.rect.insetBy(dx: -3, dy: -1)
        guard let ground else { return }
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

    // The page's own title shown under the one that came, then that one taken off: the same letters in the same place.
    // `t`: when both the title and its page are at rest.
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
            DispatchQueue.main.async { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { MainActor.assumeIsolated { self.leaver.removeFromSuperview(); self.comer.removeFromSuperview() } } }
        }
    }
    func drop() { leaver.removeFromSuperview(); comer.removeFromSuperview(); TitleHold.shared.release() }
}

// The cover of the page that is being opened, in the place that page has it, on the glass before the page is built: it is the
// picture of the row he pressed, in hand at the tap. It comes with the title, grown as the page grows (from half its size about
// the screen's middle, 350 ms), so what the leaving page uncovers is never a ground with a name alone on it (run 267,
// tap-artist-portrait 34.70 to 35.30, type-search-portrait 68.05 to 68.90). It lies over the ground laid at the tap and under
// the page, which draws the same cover in the same place over it.
@MainActor enum CoverAhead {
    // Where PageHead puts it (its three layouts for a page that is not Windows 8's), for a title whose line ends at `foot`.
    static func place(song: Bool, width: CGFloat, left: CGFloat, foot: CGFloat) -> CGRect {
        let side = PageHead<EmptyView>.coverSide(song: song, wide: width - left > 640, width: width - left)
        return CGRect(x: left + S.margin, y: foot + S.head, width: side, height: side)
    }
    static func view(_ ref: ArtRef, at r: CGRect, in size: CGSize) -> UIView? {
        guard let i = ArtStore.shared.cached(ref, px: 1000) ?? ArtStore.shared.cachedNear(ref, px: 1000) else { return nil }
        let box = UIView(frame: CGRect(origin: .zero, size: size))
        box.isUserInteractionEnabled = false
        box.accessibilityElementsHidden = true
        let pic = UIImageView(image: UIImage(cgImage: i))
        pic.contentMode = .scaleAspectFill
        pic.clipsToBounds = true
        pic.frame = r
        box.addSubview(pic)
        return box
    }
    // With no picture of it in hand: the place as the page itself draws it until one is there, or for good.
    private final class Stand: UIView { var host: UIViewController? }
    static func stand(_ ref: ArtRef, at r: CGRect, in size: CGSize) -> UIView {
        let box = Stand(frame: CGRect(origin: .zero, size: size))
        box.isUserInteractionEnabled = false
        box.accessibilityElementsHidden = true
        let h = UIHostingController(rootView: ArtView(ref, px: 1000, corner: 14))
        h.safeAreaRegions = []
        h.view.backgroundColor = .clear
        h.view.frame = r
        box.addSubview(h.view)
        box.host = h
        h.view.layoutIfNeeded()
        return box
    }
    // The page's own growing (PushTurn.turn), and nothing seen of it before `t`.
    static func grow(_ v: UIView, at t: CFTimeInterval) {
        let now = CACurrentMediaTime()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if t > now {
            let o = CABasicAnimation(keyPath: "opacity")
            o.fromValue = 0; o.toValue = 0
            o.beginTime = now; o.duration = t - now; o.fillMode = .backwards
            v.layer.add(o, forKey: "wait")
        }
        if t + Continuum.inTime > now {
            let g = CABasicAnimation(keyPath: "transform.scale")
            g.fromValue = Continuum.pageFrom; g.toValue = 1
            g.beginTime = t; g.duration = Continuum.inTime
            g.timingFunction = CAMediaTimingFunction(controlPoints: Float(Continuum.pageCurve.x1), Float(Continuum.pageCurve.y1), Float(Continuum.pageCurve.x2), Float(Continuum.pageCurve.y2))
            g.fillMode = .backwards
            g.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            v.layer.add(g, forKey: "grow")
        }
        CATransaction.commit()
    }
}

// The way back (WinJS continuumBackwardIn's item; Continuum.backName, tested): on the page he comes back to, the name of the
// row he had tapped comes down to its place from 100 px above it, tipped back 80 degrees about its left middle, flat in
// 250 ms. It is drawn in the page's own view, so it is unseen until the page is and comes from 1.25 with it, as WinJS's
// item is inside its page. The row draws no name of its own meanwhile (NameReturn) and takes over, letter on letter, when
// this one is at rest: one name on the glass at every moment.
@MainActor enum NameBack {
    // False when the row is no longer where a name can come back to (gone, moved off the page, another size of window):
    // then nothing is held and the page comes back as it is.
    static func play(_ s: NameFlight.Source, on page: UIView, at begin: CFTimeInterval) -> Bool {
        guard let spot = s.spot, let rect = s.now?(), let win = page.window, rect.width > 4,
              win.bounds.insetBy(dx: -1, dy: -1).contains(rect) else { NameReturn.shared.release(); return false }
        NameReturn.shared.hold(spot)
        let box = put(s, rect, on: page, win, at: begin)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, begin - CACurrentMediaTime()) + Continuum.backNameIn + 0.02) {
            MainActor.assumeIsolated { NameReturn.shared.release() }
            // The row's own name is drawn before this one goes, however busy the page is (as the title's landing).
            DispatchQueue.main.async { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { MainActor.assumeIsolated { box.removeFromSuperview() } } }
        }
        return true
    }
    // The same on the picture of that page, whose row had its name lifted out of it as he left: where the name stood then.
    static func show(_ s: NameFlight.Source, on picture: UIView, at begin: CFTimeInterval) {
        guard let win = picture.window, s.rect.width > 4 else { return }
        _ = put(s, s.rect, on: picture, win, at: begin)
    }
    private static func put(_ s: NameFlight.Source, _ rect: CGRect, on page: UIView, _ win: UIWindow, at begin: CFTimeInterval) -> UIView {
        let here = NameFlight.Source(rect: rect, text: s.text, size: s.size, weight: s.weight)
        let (label, top) = NameFlight.rowLetters(here)
        let size = label.bounds.size
        let box = UIView()
        box.isUserInteractionEnabled = false
        box.accessibilityElementsHidden = true
        box.layer.anchorPoint = CGPoint(x: 0, y: 0.5)
        box.layer.zPosition = 1000
        box.bounds = CGRect(origin: .zero, size: size)
        // The row's place is the window's; the page's own, at rest, whatever is moving it.
        let o = page.convert(CGPoint(x: rect.minX, y: top), from: nil)
        box.layer.position = CGPoint(x: o.x, y: o.y + size.height / 2)
        box.addSubview(label)
        let time = Continuum.backNameIn, n = Continuum.steps(time), w = Double(win.bounds.width)
        let k = CAKeyframeAnimation(keyPath: "transform")
        k.values = (0...n).map { NameFlight.pose(Continuum.backName(time * Double($0) / Double(n), width: w)) }
        k.calculationMode = .linear
        k.beginTime = begin; k.duration = time
        k.fillMode = .both; k.isRemovedOnCompletion = false
        k.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        page.addSubview(box)
        box.layer.add(k, forKey: "back")
        CATransaction.commit()
        return box
    }
}
#endif
