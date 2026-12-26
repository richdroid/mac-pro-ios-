// SwiftUI's numericText filmed 120 times a second off screen, for the curves in Sources/RollingDigits.swift.
import SwiftUI
import AppKit
import ObjectiveC
final class S: ObservableObject { @Published var t: String; init(_ t: String) { self.t = t } }
struct W: View { @ObservedObject var s: S; let size: CGFloat; let weight: Font.Weight
    var body: some View { Text(s.t).font(.system(size: size, weight: weight).monospacedDigit()).foregroundStyle(.white).contentTransition(.numericText()).animation(.easeOut(duration: 0.2), value: s.t).frame(width: size * 4, height: size * 3, alignment: .center) } }
// Each 120th of a second: the raw picture (one byte a pixel, white on black) of the figure at k times its size.
@MainActor func film(_ name: String, _ from: String, _ to: String, size: CGFloat, weight: Font.Weight, k: CGFloat, n: Int) {
    let s = S(from), h = NSHostingView(rootView: W(s: s, size: size, weight: weight)); let w = size * 4, hh = size * 3; h.frame = NSRect(x: 0, y: 0, width: w, height: hh); h.wantsLayer = true; h.layoutSubtreeIfNeeded()
    func scale(_ l: CALayer) { l.contentsScale = k; l.sublayers?.forEach(scale) }
    func d(_ l: CALayer) { l.setNeedsDisplay(); l.displayIfNeeded(); l.sublayers?.forEach(d) }
    for _ in 0..<5 { h._renderForTest(interval: 1.0/60); CATransaction.flush() }
    let W = Int(w * k), H = Int(hh * k); var out = Data()
    s.t = to
    for _ in 0..<n {
        h._renderForTest(interval: 1.0/120)
        let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.scaleBy(x: k, y: k); if h.isFlipped { ctx.translateBy(x: 0, y: hh); ctx.scaleBy(x: 1, y: -1) }
        if let l = h.layer { scale(l); d(l); l.render(in: ctx) }
        out.append(Data(bytes: ctx.data!, count: W * H))
    }
    try? out.write(to: URL(fileURLWithPath: "/tmp/\(name).raw")); print(name, W, H, n)
}
MainActor.assumeIsolated {
    film("in", "", "8", size: 26, weight: .semibold, k: 4, n: 130)
    film("out", "8", "", size: 26, weight: .semibold, k: 4, n: 130)
    film("swap", "8", "1", size: 26, weight: .semibold, k: 4, n: 130)
    film("swap13", "8", "1", size: 13, weight: .regular, k: 8, n: 130)
    film("swap17", "8", "1", size: 17, weight: .semibold, k: 6, n: 130)
    film("three", "111", "888", size: 26, weight: .semibold, k: 4, n: 150)
    film("load", "Load 1.11", "Load 8.88", size: 13, weight: .regular, k: 6, n: 150)
    film("shrink", "100", "99", size: 26, weight: .semibold, k: 4, n: 150)
    film("grow", "99", "100", size: 26, weight: .semibold, k: 4, n: 150)
}
