import AVFoundation
import CoreImage
import ImageIO
let a = CommandLine.arguments
let asset = AVURLAsset(url: URL(fileURLWithPath: a[1]))
guard let ref = CIImage(contentsOf: URL(fileURLWithPath: a[2])) else { print("orient noref", a[1]); exit(0) }
let off = Double(a[3]) ?? -1
let ctx = CIContext()
let n = 24
func small(_ i: CIImage) -> [Double] {
    let e = i.extent
    let s = i.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
        .transformed(by: CGAffineTransform(scaleX: CGFloat(n) / e.width, y: CGFloat(n) / e.height))
    var buf = [UInt8](repeating: 0, count: n * n * 4)
    ctx.render(s, toBitmap: &buf, rowBytes: n * 4, bounds: CGRect(x: 0, y: 0, width: n, height: n), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
    return stride(from: 0, to: buf.count, by: 4).map { Double(buf[$0]) + Double(buf[$0 + 1]) + Double(buf[$0 + 2]) }
}
func dist(_ x: [Double], _ y: [Double]) -> Double { zip(x, y).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) } }
let sem = DispatchSemaphore(value: 0)
Task {
    defer { sem.signal() }
    do {
        let dur = try await asset.load(.duration).seconds
        let t = off < 0 ? max(0, dur - 0.4) : min(off, max(0, dur - 0.1))
        let gen = AVAssetImageGenerator(asset: asset)
        // As the composition below sees it (it applies the track's own turn first): compared this way, the turned
        // films came out upside down (gate on 04a1938).
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 2)
        gen.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 2)
        let (cg, _) = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600))
        let frame = CIImage(cgImage: cg)
        let r = small(ref)
        let opts: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
        let scores = opts.map { dist(small(frame.oriented($0)), r) }
        let best = opts[scores.firstIndex(of: scores.min()!)!]
        print("orient", a[1], best.rawValue, scores.map { Int($0 / 1000) })
        // Always written out, so the turn is in the pixels, not a flag a reader may ignore.
        let track = try await asset.loadTracks(withMediaType: .video)[0]
        let size = try await track.load(.naturalSize)
        let comp = AVMutableVideoComposition(asset: asset) { req in
            let o = req.sourceImage.oriented(best)
            req.finish(with: o.transformed(by: CGAffineTransform(translationX: -o.extent.minX, y: -o.extent.minY)), context: nil)
        }
        _ = size
        comp.renderSize = frame.oriented(best).extent.size
        let ex = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality)!
        ex.videoComposition = comp
        ex.outputURL = URL(fileURLWithPath: a[4]); ex.outputFileType = .mp4
        await ex.export()
        print("orient done", a[1], ex.status.rawValue, ex.error.map { "\($0)" } ?? "")
    } catch { print("orient failed", a[1], error) }
}
sem.wait()
