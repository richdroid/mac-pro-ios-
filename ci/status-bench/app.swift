import SwiftUI
import UIKit
import Metal
import QuartzCore
// Off screen, no window, no app: Status's own parts (this copy of the app's sources) drawn, compared and timed.
let out = CommandLine.arguments[1], mode = CommandLine.arguments[2]
nonisolated(unsafe) var draws = 0, drawMs = 0.0, counting = false
extension CALayer { @objc func bench_display() { let t = CACurrentMediaTime(); bench_display(); if counting { draws += 1; drawMs += (CACurrentMediaTime() - t) * 1000 } } }
method_exchangeImplementations(class_getInstanceMethod(CALayer.self, #selector(CALayer.display))!, class_getInstanceMethod(CALayer.self, #selector(CALayer.bench_display))!)
let dev = MTLCopyAllDevices().first!, queue = dev.makeCommandQueue()!
let base = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[3]))) as! [String: Any]
func reading(_ n: Int) -> [String: Any] {
    var m = base
    m["cpu"] = ["total": 8 + (n * 7) % 41, "per": (0..<24).map { 3 + ($0 * 5 + n * 13) % 57 }]
    var mem = m["mem"] as! [String: Any]; mem["used"] = 1.2e10 + Double((n * 11) % 23) * 2e8; m["mem"] = mem
    m["load"] = [0.8 + Double(n % 9) / 4, 1.1, 0.9]
    var net = m["net"] as! [String: Any]; net["rxRate"] = 20000.0 + Double((n * 17) % 61) * 3000; net["txRate"] = 4000.0 + Double((n * 5) % 13) * 900; m["net"] = net
    func h(_ a: Double, _ b: Double, _ p: Double) -> [Double] { (n..<(n + 120)).map { (a + b * abs(sin(Double($0) * p)) * (0.5 + Double(($0 * 7) % 10) / 20)).rounded() } }
    m["hist"] = ["cpu": h(8, 40, 0.7), "mem": h(40, 6, 0.05), "rx": h(20000, 180000, 0.9), "tx": h(4000, 12000, 1.3), "gpu": h(2, 20, 0.3)]
    m["temps"] = (m["temps"] as! [[String: Any]]).enumerated().map { i, t in ["name": t["name"]!, "c": (t["c"] as! NSNumber).doubleValue + Double((n * (i + 3)) % 7) - 3] }
    m["displayOn"] = false
    return m
}
func status(_ n: Int) -> Status { try! JSONDecoder().decode(Status.self, from: JSONSerialization.data(withJSONObject: reading(n))) }
func live(_ n: Int) -> LiveStatus { try! JSONDecoder().decode(LiveStatus.self, from: JSONSerialization.data(withJSONObject: reading(n))) }
nonisolated(unsafe) let live0 = (0..<12).map { live(7 + $0) }
final class Box: ObservableObject { @Published var s: Status; init(_ s: Status) { self.s = s } }
struct Page: View { @ObservedObject var b: Box; let width: CGFloat
    var body: some View { VStack(spacing: 28) { StatusTab(b.s) }.frame(width: width).fixedSize(horizontal: false, vertical: true).background(Color.black).environment(\.colorScheme, .dark) } }
@MainActor final class Host {
    let model = AppModel(), box: Box, view: UIView; let size: CGSize
    init(width: CGFloat, first: Int, liveToo: Bool) {
        model.gotFresh = true
        box = Box(status(first)); model.status = box.s
        if liveToo { model.liveStore.live = live(first) }
        let hc = UIHostingController(rootView: Page(b: box, width: width).environmentObject(model).environmentObject(model.notice).environmentObject(model.liveStore).environmentObject(model.liveStore.display).ignoresSafeArea())
        hc.overrideUserInterfaceStyle = .dark; hc.traitOverrides.displayScale = 3; hc.traitOverrides.userInterfaceStyle = .dark
        size = hc.sizeThatFits(in: CGSize(width: width, height: 9000)); view = hc.view; view.frame = CGRect(origin: .zero, size: size); view.backgroundColor = .black
        keep = hc; settle(12)
    }
    let keep: UIViewController
    func frame() { (view as! any _BenchmarkHost)._renderForTest(interval: 1.0 / 60); view.layoutIfNeeded(); display(view.layer); CATransaction.flush() }
    func display(_ l: CALayer) { l.displayIfNeeded(); l.sublayers?.forEach(display) }
    func settle(_ n: Int) { for _ in 0..<n { frame(); RunLoop.main.run(until: Date().addingTimeInterval(0.004)) } }
    // The tree drawn by Core Animation's own renderer at three pixels a point, at a moment.
    func picture(at time: CFTimeInterval = CACurrentMediaTime()) -> (Data, Int, Int) {
        let k: CGFloat = 3, w = Int(size.width * k), h = min(Int(size.height * k), 8000)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false); d.usage = [.renderTarget, .shaderRead]; d.storageMode = .managed
        let t = dev.makeTexture(descriptor: d)!, host = CALayer(); host.frame = CGRect(x: 0, y: 0, width: w, height: h); host.isGeometryFlipped = false
        let l = view.layer, p = l.position, a = l.anchorPoint, tr = l.transform
        l.anchorPoint = .zero; l.position = .zero; l.transform = CATransform3DMakeScale(k, k, 1); host.addSublayer(l)
        let r = CARenderer(mtlTexture: t, options: [kCARendererMetalCommandQueue: queue]); r.layer = host; r.bounds = host.bounds; CATransaction.flush()
        r.beginFrame(atTime: time, timeStamp: nil); r.addUpdate(r.bounds); r.render(); r.endFrame()
        let b = queue.makeCommandBuffer()!, e = b.makeBlitCommandEncoder()!; e.synchronize(resource: t); e.endEncoding(); b.commit(); b.waitUntilCompleted()
        l.removeFromSuperlayer(); l.anchorPoint = a; l.position = p; l.transform = tr; CATransaction.flush()
        var px = Data(count: w * h * 4); px.withUnsafeMutableBytes { t.getBytes($0.baseAddress!, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0) }
        return (px, w, h)
    }
}
func save(_ p: (Data, Int, Int), _ name: String) { var d = Data(); for v in [p.1, p.2] { withUnsafeBytes(of: UInt32(v)) { d.append(contentsOf: $0) } }; d.append(p.0); try! d.write(to: URL(fileURLWithPath: "\(out)/\(name).bgra")) }
MainActor.assumeIsolated {
    if mode == "still" {
        for (n, w) in [("folded", 360), ("upright", 629), ("pane", 430), ("land", 560)] as [(String, CGFloat)] {
            let h = Host(width: w, first: 5, liveToo: true); save(h.picture(), "still-" + n)
            // And after a reading has come in and everything is at rest again.
            AppModel.arrivedAt = .distantPast
            h.model.liveStore.live = live(6); let end = Date().addingTimeInterval(1.9); while Date() < end { h.settle(1) }; h.settle(80)
            save(h.picture(), "after-" + n); print(n, h.size)
        }
    } else if mode == "roll" {
        AppModel.arrivedAt = .distantPast
        let h = Host(width: 430, first: 5, liveToo: true)
        h.model.liveStore.live = live(6); let t0 = CACurrentMediaTime(); h.frame()
        for i in 0..<40 { h.frame(); if i % 3 == 1 { save(h.picture(at: t0 + Double(i) / 60), String(format: "roll-%02d", i)) } }
    } else if mode == "time" {
        AppModel.arrivedAt = .distantPast
        let h = Host(width: 430, first: 5, liveToo: true); h.model.liveStore.live = live(6); h.settle(80)
        var land = [Double](), rest = [Double](), dn = [Int](), dm = [Double]()
        for n in 7..<19 {
            counting = true; draws = 0; drawMs = 0
            var t = CACurrentMediaTime(); h.model.liveStore.live = live0[n - 7]; h.frame(); land.append((CACurrentMediaTime() - t) * 1000)
            var sum = 0.0; for _ in 0..<59 { let until = CACurrentMediaTime() + 1.0 / 60; t = CACurrentMediaTime(); h.frame(); sum += (CACurrentMediaTime() - t) * 1000; RunLoop.main.run(until: Date().addingTimeInterval(max(0.001, until - CACurrentMediaTime()))) }
            rest.append(sum / 59); dn.append(draws); dm.append(drawMs); counting = false
        }
        func md(_ a: [Double]) -> Double { a.sorted()[a.count / 2] }
        print(String(format: "a live reading: its first frame %.1f ms of main thread; each of the 59 frames after %.2f ms; layers drawn again on the main thread in that second %d, taking %.0f ms", md(land), md(rest), dn.sorted()[dn.count / 2], md(dm)))
        var full = [Double](); for n in 20..<32 { h.settle(60); let s = status(n); let t = CACurrentMediaTime(); h.box.s = s; h.frame(); full.append((CACurrentMediaTime() - t) * 1000) }
        print(String(format: "a whole status: its frame %.1f ms", md(full)))
    }
}
