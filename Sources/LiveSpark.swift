import SwiftUI

// Status's live charts under the tiles' figures, drawn and slid by Core Animation rather than SwiftUI (status-smooth-1129).
// The SwiftUI chart (Shared/Gauges.swift SparkLine) slid along by animating its shape's data over 1 s, restarted with every
// 1 s reading: all four charts' paths were worked out again on the main thread for every frame, the tiles' row with them,
// for as long as Status was in front (Richard, 2026-11-29: "fix the status page stutter"; CI 91cd3da: 0.4 to 1 s of late
// frames each second at rest, every frame of the runner's 120 late between readings). Here the line is two shape layers
// built once per reading, and the slide is a layer animation the render server runs: nothing on the main thread per frame.
// The look is the SwiftUI chart's: the same line, fill and slide, the same scale. The widgets keep the SwiftUI one.
#if os(iOS)
import UIKit

struct LiveSpark: UIViewRepresentable {
    let values: [Double]
    var top: Double?
    var color: Color = macBlue
    // As SparkLine's: a reading that adds samples at the right end slides the line along by them over this long; nil, drawn
    // as it comes (mid-slide, on arriving).
    var slide: TimeInterval?
    func makeUIView(context: Context) -> LiveSparkView { LiveSparkView() }
    func updateUIView(_ v: LiveSparkView, context: Context) { v.set(values, top: top, color: UIColor(color), slide: slide) }
}

final class LiveSparkView: UIView {
    private let strip = CALayer()
    private let fill = CAShapeLayer()
    private let line = CAShapeLayer()
    private var values: [Double] = []
    private var top: Double?
    private var color: UIColor?
    // What's drawn: the samples that went off the left end in the last slide (`lead` of them), then the reading's own.
    private var drawn: [Double] = []
    private var lead = 0
    private var drawnSize = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isOpaque = false
        backgroundColor = .clear
        clipsToBounds = true
        line.fillColor = nil
        line.lineWidth = 2
        line.lineCap = .round
        line.lineJoin = .round
        strip.addSublayer(fill)
        strip.addSublayer(line)
        layer.addSublayer(strip)
        // Kept as a picture between readings. A shape layer's line is worked out again by the render server on every frame
        // that redraws the page, moved or not: 120 samples of round-joined line and its fill, four charts, for each frame
        // of a scroll (off-screen bench, status-1223: 5.7 of 6 ms of the frame's processor time; kept, 0.6). It is the same
        // picture to within 2 of 255 where the line's edge meets its fill.
        layer.shouldRasterize = true
        // A layer keeps the colour it was given: light or dark, or more contrast, is worked out again as it changes.
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (v: LiveSparkView, _: UITraitCollection) in v.paint() }
    }
    private func paint() {
        guard let c = color?.resolvedColor(with: traitCollection) else { return }
        still {
            line.strokeColor = c.cgColor
            fill.fillColor = c.withAlphaComponent(0.18).cgColor
        }
    }
    // At the display's own scale, or the picture would be drawn at one and stretched.
    private func atScale() { layer.rasterizationScale = window?.screen.scale ?? max(traitCollection.displayScale, 1) }
    override func didMoveToWindow() { super.didMoveToWindow(); atScale() }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ new: [Double], top: Double?, color: UIColor, slide: TimeInterval?) {
        let styled = color != self.color
        if styled {
            self.color = color
            paint()
        }
        guard new != values || top != self.top else { return }
        let old = values
        values = new; self.top = top
        // Slid only when the reading is the last one moved along (SparkLine.added), and there's a width to slide across.
        if let slide, slide > 0, let k = SparkLine.added(old, new), bounds.width > 0 {
            drawn = Array(old.prefix(k)) + new; lead = k
            redraw()
            // Drawn where the old line was (the new samples past the right edge), then slid left by them: the line's
            // place at rest is its end.
            strip.add(Self.slide(by: CGFloat(k) * step, over: slide, scale: window?.screen.scale ?? traitCollection.displayScale), forKey: "slide")
        } else {
            drawn = new; lead = 0
            strip.removeAnimation(forKey: "slide")
            redraw()
        }
    }

    // The slide, a whole pixel at a time. The Mac keeps 120 samples a line, so a second's slide is 3 to 7 pixels: run as a
    // plain animation it was worked out again on every one of the display's 120 frames a second, for as long as Status was
    // in front, each a twentieth of a pixel on, and everything over the charts with it (the page's fades, the tab bar's
    // glass open upright). Stepped by pixels it is the same travel at the same even pace, drawn only when it can be seen to
    // move. A line of few samples goes too fast for that and runs as it did.
    static func slide(by distance: CGFloat, over seconds: TimeInterval, scale: CGFloat) -> CAAnimation {
        let pixels = max(1, Int((distance * max(scale, 1)).rounded(.up)))
        guard Double(pixels) / seconds <= 40 else {
            let a = CABasicAnimation(keyPath: "transform.translation.x")
            a.fromValue = distance
            a.toValue = 0
            a.duration = seconds
            a.timingFunction = CAMediaTimingFunction(name: .linear)
            return a
        }
        let a = CAKeyframeAnimation(keyPath: "transform.translation.x")
        a.calculationMode = .discrete
        // Drawn where the old line was, then a pixel left at a time; the last pixel is the line's own place, at the end.
        a.values = (0..<pixels).map { min(distance, CGFloat(pixels - $0) / max(scale, 1)) }
        a.keyTimes = (0...pixels).map { NSNumber(value: Double($0) / Double(pixels)) }
        a.duration = seconds
        return a
    }

    // The distance between two samples: the chart's width over the reading's own samples (the lead ones are off the left).
    private var step: CGFloat { bounds.width / CGFloat(max(drawn.count - lead - 1, 1)) }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != drawnSize else { return }
        // A new width (a turn, the fold) lands the slide under way at once: it was set out in the old width's steps.
        strip.removeAnimation(forKey: "slide")
        redraw()
    }

    private func still(_ change: () -> Void) {
        CATransaction.begin(); CATransaction.setDisableActions(true); change(); CATransaction.commit()
    }

    // SparkPath's points, at their places at rest: sample i at (i - lead) steps from the left, the top `hi`, 8 % kept clear
    // at the top and 1.5 pt from the edge, as the SwiftUI chart draws them.
    private func redraw() {
        let r = bounds
        drawnSize = r.size
        atScale()
        let now = Array(drawn.dropFirst(lead))
        let hi = max(top ?? now.max() ?? 1, 0.0001)
        let step = self.step
        let path = CGMutablePath()
        var first = CGPoint.zero, last = CGPoint.zero
        if drawn.count > 1 {
            for (i, v) in drawn.enumerated() {
                let p = CGPoint(x: CGFloat(i - lead) * step, y: r.height * (1 - CGFloat(min(v / hi, 1))) * 0.92 + 1.5)
                if i == 0 { path.move(to: p); first = p } else { path.addLine(to: p) }
                last = p
            }
        }
        let area = path.mutableCopy() ?? CGMutablePath()
        if drawn.count > 1 {
            area.addLine(to: CGPoint(x: last.x, y: r.height))
            area.addLine(to: CGPoint(x: first.x, y: r.height))
            area.closeSubpath()
        }
        still {
            strip.frame = r
            fill.frame = strip.bounds; line.frame = strip.bounds
            line.path = path
            fill.path = area
        }
    }
}

// Status's temperature dials: ArcGauge's ticks, the same paths in the same colours, kept as a picture between readings as
// the charts are. Eight dials' ticks, each worked out again for every frame of a scroll, were most of what was left of the
// page's drawing once the charts were kept (off-screen bench, status-1223: 1.9 ms of a frame's processor time, 0.35 kept).
struct LiveDial<Center: View>: View {
    let gauge: ArcGauge<Center>
    init(_ gauge: ArcGauge<Center>) { self.gauge = gauge }
    var body: some View {
        ZStack {
            LiveTicks(groups: gauge.groups(lit: gauge.lit).map { ($0.color, $0.indices) }, ticks: gauge.ticks, length: gauge.length, width: gauge.width, sweep: gauge.sweep)
                .allowsHitTesting(false)
            gauge.center
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
private struct LiveTicks: UIViewRepresentable {
    let groups: [(color: Color, indices: [Int])]
    let ticks: Int
    let length: CGFloat, width: CGFloat
    let sweep: Double
    func makeUIView(context: Context) -> LiveTicksView { LiveTicksView() }
    func updateUIView(_ v: LiveTicksView, context: Context) {
        v.set(groups) { [ticks, length, width, sweep] indices, rect in
            Ticks(indices: indices, ticks: ticks, length: length, sweep: sweep).path(in: rect).strokedPath(StrokeStyle(lineWidth: width, lineCap: .round)).cgPath
        }
    }
}
final class LiveTicksView: UIView {
    private var groups: [(color: Color, indices: [Int])] = []
    private var path: (([Int], CGRect) -> CGPath)?
    private var drawnSize = CGSize.zero
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = .clear
        layer.shouldRasterize = true
        // The ticks' colours are kept in their layers: drawn again as light, dark or contrast changes, not at the next
        // reading that moves a tick.
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (v: LiveTicksView, _: UITraitCollection) in v.redraw() }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func atScale() { layer.rasterizationScale = window?.screen.scale ?? max(traitCollection.displayScale, 1) }
    override func didMoveToWindow() { super.didMoveToWindow(); atScale() }
    func set(_ new: [(color: Color, indices: [Int])], path: @escaping ([Int], CGRect) -> CGPath) {
        self.path = path
        // The same ticks in the same colours: nothing to draw, so the picture is kept.
        guard new.count != groups.count || !zip(new, groups).allSatisfy({ $0.color == $1.color && $0.indices == $1.indices }) else { return }
        groups = new
        redraw()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != drawnSize { redraw() }
    }
    private func redraw() {
        drawnSize = bounds.size
        guard let path, bounds.width > 0 else { return }
        atScale()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        while (layer.sublayers?.count ?? 0) > groups.count { layer.sublayers?.last?.removeFromSuperlayer() }
        while (layer.sublayers?.count ?? 0) < groups.count { layer.addSublayer(CAShapeLayer()) }
        for case let (l as CAShapeLayer, g) in zip(layer.sublayers ?? [], groups) {
            l.frame = bounds
            l.path = path(g.indices, bounds)
            l.fillColor = UIColor(g.color).resolvedColor(with: traitCollection).cgColor
        }
        CATransaction.commit()
    }
}
#else
// The macOS type-check's stand-in: the SwiftUI chart.
struct LiveSpark: View {
    let values: [Double]
    var top: Double?
    var color: Color = macBlue
    var slide: TimeInterval?
    var body: some View { SparkLine(values: values, top: top, color: color, slide: slide) }
}
struct LiveDial<Center: View>: View {
    let gauge: ArcGauge<Center>
    init(_ gauge: ArcGauge<Center>) { self.gauge = gauge }
    var body: some View { gauge }
}
#endif
