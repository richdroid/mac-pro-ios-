import SwiftUI

// How much the live figures and charts may move. With Reduce Motion or Low Power on, each reading is simply there: no
// roll, no slide, no beat.
enum LiveMotion {
    static var still: Bool {
        #if canImport(UIKit)
        return UIAccessibility.isReduceMotionEnabled || ProcessInfo.processInfo.isLowPowerModeEnabled
        #else
        return false
        #endif
    }
}

#if canImport(UIKit)
import UIKit
import Accelerate

// The roll of a live figure from one reading to the next, drawn once and moved by Core Animation (status-1223).
// SwiftUI's numericText was what Status spent its frames on. Whatever ease it is given (the tiles asked for 0.2 s), it runs
// 0.8 s for one digit and 0.93 s for two, and on every frame of that the whole figure is drawn again on the main thread,
// blur and all: with a reading a second, for as long as Status is in front, and on through a scroll that begins in it. On
// CI's phone 60 to 82 % of the time the main thread was stuck was those redraws and the wait for the display to let go of
// the last one (status-smooth-1202's own logs, read again). Here the figure is drawn once a reading and its digits are layers
// the render server moves: nothing on the main thread between the start and the end.
// The motion is numericText's own, read off it 120 times a second (ci/status-bench/roll-film.swift): each digit that changes goes up, small and
// blurred and gone, as its next comes up from below, past its place and back, one digit after another from the left.
// At rest none of this is there: the figure is the same SwiftUI Text as always.
struct DigitRoll: UIViewRepresentable {
    struct Step: Equatable { var id: Int; var from: String; var to: String }
    var step: Step?
    let font: UIFont
    var color: UIColor = .label
    func makeUIView(context: Context) -> DigitRollView { DigitRollView() }
    func updateUIView(_ v: DigitRollView, context: Context) { v.show(step, font: font, color: color) }
    // How long a roll takes to its end, for the view that puts the plain figure back.
    static func length(_ from: String, _ to: String) -> TimeInterval {
        let all = DigitRollView.changes(from, to)
        return DigitRollView.settle + (all.last.map { DigitRollView.delay($0, of: all) } ?? 0)
    }
}

final class DigitRollView: UIView {
    private var shown: Int?
    private var kept: (text: String, key: String, image: CGImage)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = .clear
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // numericText's curves, measured: a digit leaving and a digit coming. `at` in 120ths of a second, `y` in ems (down is
    // more), the size against its own, and how much shows of the digit sharp, a little blurred and much blurred.
    struct Curve { let at: [Double], y: [Double], size: [Double], shows: [[Double]] }
    static let going = Curve(
        at: [0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 34, 38, 42, 48],
        y: [0, -0.0077, -0.0422, -0.0914, -0.1481, -0.2077, -0.2659, -0.3204, -0.3687, -0.4102, -0.4422, -0.4672, -0.4858, -0.4992, -0.5094, -0.5092, -0.5012, -0.4874, -0.4722, -0.45],
        size: [1, 0.98, 0.92, 0.86, 0.8, 0.72, 0.66, 0.62, 0.58, 0.56, 0.54, 0.52, 0.5, 0.48, 0.46, 0.46, 0.44, 0.44, 0.44, 0.44],
        shows: [[1, 0.818, 0.388, 0.084, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
                [0, 0.157, 0.539, 0.699, 0.471, 0.19, 0.058, 0.007, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
                [0, 0, 0, 0, 0.186, 0.385, 0.419, 0.367, 0.294, 0.223, 0.172, 0.133, 0.102, 0.081, 0.063, 0.048, 0.028, 0.017, 0.008, 0]])
    static let coming = Curve(
        at: [0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 34, 38, 42, 46, 50, 54, 58, 62, 70, 78, 96],
        y: [0.46, 0.4429, 0.4039, 0.3551, 0.2981, 0.2392, 0.1817, 0.1283, 0.0813, 0.0413, 0.0095, -0.0148, -0.032, -0.0429, -0.0483, -0.0493, -0.0424, -0.029, -0.0146, -0.0025, 0.0059, 0.0107, 0.0125, 0.0123, 0.0092, 0.0061, 0],
        size: [0.38, 0.44, 0.5, 0.56, 0.6, 0.66, 0.72, 0.78, 0.82, 0.86, 0.88, 0.91, 0.925, 0.94, 0.955, 0.965, 0.98, 0.99, 1, 1, 1, 1, 1, 1, 1, 1, 1],
        shows: [[0, 0, 0, 0, 0, 0, 0, 0, 0, 0.094, 0.202, 0.33, 0.434, 0.55, 0.651, 0.727, 0.861, 0.933, 0.965, 0.985, 1, 1, 1, 1, 1, 1, 1],
                [0, 0, 0, 0, 0, 0.064, 0.209, 0.434, 0.695, 0.703, 0.667, 0.567, 0.519, 0.415, 0.316, 0.261, 0.125, 0.064, 0.03, 0.012, 0, 0, 0, 0, 0, 0, 0],
                [0, 0.035, 0.119, 0.232, 0.373, 0.432, 0.386, 0.232, 0.03, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]])
    static let settle: TimeInterval = 0.8

    // The places, from the left, where the two texts differ.
    static func changes(_ a: String, _ b: String) -> [Int] {
        let a = Array(a), b = Array(b)
        return (0..<max(a.count, b.count)).filter { $0 >= a.count || $0 >= b.count || a[$0] != b[$0] }
    }
    // Each digit begins a little after the one before: 0.133 s for two, about 0.16 s from first to last for more.
    static func delay(_ place: Int, of all: [Int]) -> TimeInterval {
        guard all.count > 1, let n = all.firstIndex(of: place) else { return 0 }
        return Double(n) * (all.count == 2 ? 0.133 : 0.158 / Double(all.count - 1))
    }

    func show(_ step: DigitRoll.Step?, font: UIFont, color: UIColor) {
        guard step?.id != shown else { return }
        shown = step?.id
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        guard let step else { return }
        let scale = window?.screen.scale ?? max(traitCollection.displayScale, 1)
        let ink = color.resolvedColor(with: traitCollection)
        let key = "\(font.fontName) \(font.pointSize) \(ink) \(scale)"
        let old = picture(step.from, font, ink, scale, key), new = picture(step.to, font, ink, scale, key)
        kept = new.map { (step.to, key, $0) }
        guard let old, let new else { return }
        let a = Array(step.from), b = Array(step.to), changed = Self.changes(step.from, step.to)
        let oldAt = Self.places(step.from, font), newAt = Self.places(step.to, font), begin = CACurrentMediaTime()
        // The digits that stay, in runs, as they are.
        var i = 0
        while i < b.count {
            guard !changed.contains(i) else { i += 1; continue }
            var j = i; while j < b.count, !changed.contains(j) { j += 1 }
            layer.addSublayer(slice(new, newAt[i], newAt[j], scale)); i = j
        }
        for place in changed {
            let at = begin + Self.delay(place, of: changed)
            if place < a.count, a[place] != " " {
                let sharp = slice(old, oldAt[place], oldAt[place + 1], scale)
                move([sharp] + softs(sharp, String(a[place]), font, ink, scale, key), Self.going, em: font.pointSize, from: at)
            }
            if place < b.count, b[place] != " " {
                let sharp = slice(new, newAt[place], newAt[place + 1], scale)
                move([sharp] + softs(sharp, String(b[place]), font, ink, scale, key), Self.coming, em: font.pointSize, from: at)
            }
        }
    }

    private func move(_ set: [CALayer], _ c: Curve, em: CGFloat, from begin: CFTimeInterval) {
        func keys(_ path: String, _ v: [Double]) -> CAKeyframeAnimation {
            let k = CAKeyframeAnimation(keyPath: path)
            k.values = v; k.keyTimes = c.at.map { NSNumber(value: $0 / c.at.last!) }; k.calculationMode = .linear; return k
        }
        for (n, l) in set.enumerated() {
            let g = CAAnimationGroup()
            g.animations = [keys("transform.translation.y", c.y.map { $0 * Double(em) }), keys("transform.scale", c.size), keys("opacity", c.shows[n])]
            g.duration = c.at.last! / 120
            g.beginTime = l.convertTime(begin, from: nil)
            g.fillMode = .both
            g.isRemovedOnCompletion = false
            layer.addSublayer(l)
            l.add(g, forKey: "roll")
        }
    }

    // A piece of a text's picture, from one place to another, as a layer where it stands in the text. From the top of the view,
    // which is the Text's own frame (its height isn't known yet the first time a figure rolls).
    private func slice(_ image: CGImage, _ x0: CGFloat, _ x1: CGFloat, _ scale: CGFloat) -> CALayer {
        let l = CALayer(), w = CGFloat(image.width), h = CGFloat(image.height) / scale
        let left = (x0 * scale).rounded(), right = min((x1 * scale).rounded(), w)
        l.contents = image
        l.contentsScale = scale
        l.contentsRect = CGRect(x: left / w, y: 0, width: max(right - left, 0) / w, height: 1)
        l.frame = CGRect(x: left / scale, y: 0, width: max(right - left, 0) / scale, height: h)
        return l
    }

    // Where each character begins, and where the last ends.
    private static func places(_ s: String, _ font: UIFont) -> [CGFloat] {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font]))
        var at: [CGFloat] = [], n = 0
        for c in s { at.append(CTLineGetOffsetForStringIndex(line, n, nil)); n += String(c).utf16.count }
        at.append(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
        return at
    }

    private func picture(_ s: String, _ font: UIFont, _ color: UIColor, _ scale: CGFloat, _ key: String) -> CGImage? {
        if let k = kept, k.text == s, k.key == key { return k.image }
        let text = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color]), size = text.size()
        guard size.width > 0 else { return nil }
        let f = UIGraphicsImageRendererFormat(); f.scale = scale; f.opaque = false; f.preferredRange = .standard
        return UIGraphicsImageRenderer(size: CGSize(width: size.width.rounded(.up) + 1, height: size.height.rounded(.up)), format: f).image { _ in text.draw(at: .zero) }.cgImage
    }

    // The digit blurred, a little and much, made once for each digit, font and colour, and kept.
    private static let softness: [CGFloat] = [0.054, 0.123]  // ems
    private static var blurred: [String: UIImage] = [:]
    private func softs(_ sharp: CALayer, _ s: String, _ font: UIFont, _ color: UIColor, _ scale: CGFloat, _ key: String) -> [CALayer] {
        Self.softness.map { soft in
            let sigma = font.pointSize * soft, pad = (sigma * 3).rounded(.up), id = "\(s) \(soft) \(key)"
            let image: UIImage
            if let i = Self.blurred[id] { image = i } else {
                let text = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color]), size = text.size()
                let f = UIGraphicsImageRendererFormat(); f.scale = scale; f.opaque = false; f.preferredRange = .standard
                let drawn = UIGraphicsImageRenderer(size: CGSize(width: size.width.rounded(.up) + 2 * pad, height: size.height.rounded(.up) + 2 * pad), format: f).image { _ in text.draw(at: CGPoint(x: pad, y: pad)) }
                image = Self.blur(drawn, sigma * scale) ?? drawn
                if Self.blurred.count > 300 { Self.blurred = [:] }
                Self.blurred[id] = image
            }
            let l = CALayer()
            l.contents = image.cgImage
            l.contentsScale = scale
            l.bounds = CGRect(origin: .zero, size: image.size)
            l.position = CGPoint(x: sharp.frame.minX - pad + image.size.width / 2, y: sharp.frame.minY - pad + image.size.height / 2)
            return l
        }
    }
    // Three box blurs, as near a Gaussian of `sigma` pixels as the eye can tell.
    private static func blur(_ i: UIImage, _ sigma: CGFloat) -> UIImage? {
        guard let cg = i.cgImage, let space = cg.colorSpace else { return nil }
        let w = cg.width, h = cg.height, row = w * 4, side = UInt32(max(Int((sigma * 1.88).rounded()) | 1, 3))
        var a = [UInt8](repeating: 0, count: row * h), b = a
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        a.withUnsafeMutableBytes { p in
            CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: row, space: space, bitmapInfo: info)?.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        a.withUnsafeMutableBytes { p in
            b.withUnsafeMutableBytes { q in
                var x = vImage_Buffer(data: p.baseAddress, height: UInt(h), width: UInt(w), rowBytes: row)
                var y = vImage_Buffer(data: q.baseAddress, height: UInt(h), width: UInt(w), rowBytes: row)
                for _ in 0..<3 {
                    vImageBoxConvolve_ARGB8888(&x, &y, nil, 0, 0, side, side, nil, vImage_Flags(kvImageEdgeExtend))
                    swap(&x, &y)
                }
                // An odd number of passes: the result is in the second buffer, now called x.
                if x.data != p.baseAddress { memcpy(p.baseAddress!, x.data, row * h) }
            }
        }
        return a.withUnsafeMutableBytes { p in
            CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: row, space: space, bitmapInfo: info)?.makeImage().map { UIImage(cgImage: $0, scale: i.scale, orientation: .up) }
        }
    }
}
#endif
