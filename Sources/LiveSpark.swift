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
    // How long a reading's slide takes: a short glide that eases out with the figure's roll, then the line rests until the
    // next reading. It slid for the whole second, linearly, so open upright the charts under the tab bar's glass never
    // stopped moving and the glass was composited again every frame: 0.36 to 0.51 s of late frames a second at rest on
    // the runner, against 0.02 to 0.12 with the charts still (status-smooth-1202, round 1; Debug and Release alike).
    static let glide: TimeInterval = 0.45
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
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ new: [Double], top: Double?, color: UIColor, slide: TimeInterval?) {
        let styled = color != self.color
        if styled {
            self.color = color
            still {
                line.strokeColor = color.cgColor
                fill.fillColor = color.withAlphaComponent(0.18).cgColor
            }
        }
        guard new != values || top != self.top else { return }
        let old = values
        values = new; self.top = top
        // Slid only when the reading is the last one moved along (SparkLine.added), and there's a width to slide across,
        // and only where it can be seen: a chart wholly behind the tab bar's fade (open upright, Download and Upload at the
        // top of Status) is drawn as it comes. Its glide was all of what moved under the bar's glass, and the glass was
        // composited again for every frame of it (gate on bfb4421: four late frames a glide), for a line no one could see.
        if let slide, slide > 0, let k = SparkLine.added(old, new), bounds.width > 0, !behindBar {
            drawn = Array(old.prefix(k)) + new; lead = k
            redraw()
            // Drawn where the old line was (the new samples past the right edge), then slid left by them: the line's
            // place at rest is its end.
            let a = CABasicAnimation(keyPath: "transform.translation.x")
            a.fromValue = CGFloat(k) * step
            a.toValue = 0
            a.duration = slide
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            strip.add(a, forKey: "slide")
        } else {
            drawn = new; lead = 0
            strip.removeAnimation(forKey: "slide")
            redraw()
        }
    }

    // Wholly inside the fade over a tab bar along the foot (TabBarFade: 18 pt above the bar, clear behind it).
    private var behindBar: Bool {
        guard let w = window, w.safeAreaInsets.bottom > 40 else { return false }
        let top = convert(bounds, to: w).minY
        return top >= w.bounds.height - w.safeAreaInsets.bottom - 18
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
#else
// The macOS type-check's stand-in: the SwiftUI chart.
struct LiveSpark: View {
    let values: [Double]
    var top: Double?
    var color: Color = macBlue
    var slide: TimeInterval?
    static let glide: TimeInterval = 0.45
    var body: some View { SparkLine(values: values, top: top, color: color, slide: slide) }
}
#endif
