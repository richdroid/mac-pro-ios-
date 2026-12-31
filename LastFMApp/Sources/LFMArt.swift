import Foundation
import SwiftUI
import ImageIO
import CoreImage
import CryptoKit
#if canImport(UIKit)
import UIKit
#endif

// A cover to show: Last.fm's picture when it has a real one, else the album found on Apple's store by name.
struct ArtRef: Hashable, Sendable {
    let artist: String
    let album: String
    let url: String?
    var key: String { "\(artist.lowercased())|\(album.lowercased())" }
    // An artist's photo (ArtistPhotos), carried as a picture of its own under this album name.
    static let photoAlbum = "#photo"
    var isPhoto: Bool { album == Self.photoAlbum }
}

// The colours a cover gives the page around it.
struct Palette: Sendable, Equatable, Codable {
    var vivid: RGB
    var deep: RGB
    var average: RGB
    struct RGB: Sendable, Hashable, Codable { var r: Double, g: Double, b: Double
        var color: Color { Color(red: r, green: g, blue: b) }
        func scaled(_ k: Double) -> RGB { RGB(r: r * k, g: g * k, b: b * k) }
    }
    // A colour made from a name, for a cover that hasn't come (or never will): the same name, the same colour.
    static func from(name: String) -> Palette {
        let h = Double(name.lowercased().unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value } % 360) / 360
        let v = RGB.hsv(h, 0.55, 0.85), d = RGB.hsv(h, 0.6, 0.28)
        return Palette(vivid: v, deep: d, average: d)
    }
}
extension Palette.RGB {
    static func hsv(_ h: Double, _ s: Double, _ v: Double) -> Self {
        let i = Int(h * 6) % 6, f = h * 6 - Double(Int(h * 6)), p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s)
        switch i { case 0: return .init(r: v, g: t, b: p); case 1: return .init(r: q, g: v, b: p); case 2: return .init(r: p, g: v, b: t)
        case 3: return .init(r: p, g: q, b: v); case 4: return .init(r: t, g: p, b: v); default: return .init(r: v, g: p, b: q) }
    }
}

final class ArtStore: @unchecked Sendable {
    static let shared = ArtStore()
    static let born = Date()
    private let images = NSCache<NSString, CGImageBox>()
    private let lock = NSLock()
    private var palettes: [String: Palette] = [:]
    private var tones: [String: [UInt8]] = [:]
    private var tonesDue = false
    private var gone: Set<String> = []
    private var itunes: [String: String] = [:]   // key → artwork URL, or "" when the store has none
    private var links: [String: String] = [:]    // key → the album on Apple Music
    private var itunesNext = Date.distantPast
    private let dir: URL
    final class CGImageBox { let image: CGImage; init(_ i: CGImage) { image = i } }

    private init() {
        dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("art", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Capped by bytes, not by count (study 2026-12-02, item 2): 400 pictures at up to 1000 px was over 1.5 GB at worst,
        // and build 95 peaked at 476 MB with six memory-pressure exits a day (MetricKit). 60 MB of decoded pictures; the
        // rest come back from the disk cache when asked.
        images.totalCostLimit = 60 * 1024 * 1024
        images.countLimit = 0
        #if canImport(UIKit)
        // Emptied when iOS asks for memory and when the app goes behind others (target: under 50 MB suspended): what's on
        // screen keeps its own picture; the rest is decoded again from disk.
        for n in [UIApplication.didReceiveMemoryWarningNotification, UIApplication.didEnterBackgroundNotification] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: nil) { [weak self] _ in self?.images.removeAllObjects() }
        }
        #endif
        if let d = try? Data(contentsOf: dir.appendingPathComponent("palettes.json")), let p = try? JSONDecoder().decode([String: Palette].self, from: d) { palettes = p }
        if let d = try? Data(contentsOf: dir.appendingPathComponent("tones.json")), let t = try? JSONDecoder().decode([String: Data].self, from: d) { tones = t.mapValues { [UInt8]($0) } }
        if let d = try? Data(contentsOf: dir.appendingPathComponent("itunes.json")), let p = try? JSONDecoder().decode([String: [String]].self, from: d) {
            for (k, v) in p where v.count == 2 { itunes[k] = v[0]; links[k] = v[1].isEmpty ? nil : v[1] }
        }
    }

    // How much of it to keep decoded (MemoryBudget): lowered, what is over goes at once.
    func keep(megabytes: Int) { images.totalCostLimit = megabytes * 1024 * 1024 }

    // Whether it is known that no picture will come for it: no address of its own, and the store asked before and without one.
    func none(_ ref: ArtRef) -> Bool {
        ref.isPhoto || LastFM.shared.mock || lock.withLock { itunes[ref.key]?.isEmpty ?? false }
    }
    // The covers asked for since the app opened that did not come. A page opened from a row whose cover is lost starts on the
    // same colour as the row: each view found out for itself, so the cover flew in grey and then turned (run 277, tap-bare
    // 34.88 to 35.12). It is still asked for again, and forgotten here when it comes.
    func lost(_ ref: ArtRef) -> Bool { lock.withLock { gone.contains(ref.key) } }
    func lost(_ ref: ArtRef, _ is_: Bool) { lock.withLock { if is_ { _ = gone.insert(ref.key) } else { gone.remove(ref.key) } } }
    // Only what's in memory: for a view's first frame, so a cover seen before is there at once, never faded in again.
    func cached(_ ref: ArtRef, px: Int) -> CGImage? { images.object(forKey: "\(ref.key)@\(px)" as NSString)?.image }
    // The largest other size of it already decoded (the sizes the app draws covers at), for a first frame.
    func cachedNear(_ ref: ArtRef, px: Int) -> CGImage? {
        for p in [1000, 700, 600, 500, 400, 300, 220, 160, 156, 80] where p != px { if let c = cached(ref, px: p) { return c } }
        return nil
    }
    func palette(_ ref: ArtRef) -> Palette? { lock.withLock { palettes[ref.key] } }
    // How light the cover is, place by place (TileToneRule): what tells a tile whether its name reads on the picture as it is.
    func tone(_ ref: ArtRef) -> [UInt8]? { lock.withLock { tones[ref.key] } }
    func tone(loading ref: ArtRef) async -> [UInt8]? {
        if let t = tone(ref) { return t }
        _ = await image(ref, px: 96)
        return tone(ref)
    }
    func appleMusic(_ ref: ArtRef) -> URL? { lock.withLock { links[ref.key] }.flatMap(URL.init(string:)) }

    func image(_ ref: ArtRef, px: Int) async -> CGImage? {
        if let c = cached(ref, px: px) { return c }
        guard let data = await bytes(ref, px: px) else { return nil }
        // A hero-sized copy kept under the album too, whichever source it came from, for warm() on the next launch.
        if px >= 900 {
            let byKey = file("album:" + ref.key)
            if !FileManager.default.fileExists(atPath: byKey.path) { try? data.write(to: byKey, options: .atomic) }
        }
        return decode(ref, data, px: px)
    }

    // The hero's cover and backdrop, decoded now from what's on disk (a few milliseconds), for the first frame.
    // Every size the first frame draws of it (the hero's 1000 px and the strip's 156 px; a mosaic tile's own): run 39
    // warmed only the hero's, and the strip, his picture and the mosaic faded in a second after opening.
    func warm(_ ref: ArtRef, px sizes: [Int] = [1000, 156], backdrop: Bool = true) {
        if Self.mockHeld { return }
        let missing = sizes.filter { cached(ref, px: $0) == nil }
        if !missing.isEmpty {
            var data = try? Data(contentsOf: file("album:" + ref.key))
            if data == nil, let u = ref.url, u.hasPrefix("mock://") {
                data = Bundle.main.url(forResource: String(u.dropFirst(7)), withExtension: "jpg", subdirectory: "Mock/art").flatMap { try? Data(contentsOf: $0) }
            }
            if let data { for px in missing { _ = decode(ref, data, px: px) } }
        }
        guard backdrop, cachedBackdrop(ref) == nil else { return }
        // The backdrop as it was blurred last time, from the disk: no Core Image before the first frame.
        if let d = try? Data(contentsOf: file("backdrop2:" + ref.key)), let src = CGImageSourceCreateWithData(d as CFData, nil),
           let b = CGImageSourceCreateImageAtIndex(src, 0, nil).map(Self.ready) {
            images.setObject(CGImageBox(b), forKey: "\(ref.key)@backdrop2" as NSString, cost: b.bytesPerRow * b.height)
        }
    }

    // A picture as Core Animation draws it without work of its own: a plain sRGB, 32-bit BGRA bitmap, decoded here (off
    // the main thread). ImageIO's thumbnails keep the file's own profile (an embedded ICC, Adobe RGB, grey, CMYK) and stay
    // lazily backed; CA then matched and copied each one on the main thread as it committed the frame it first showed in.
    // That was his phone's ColorSync, CGColorSpaceCopyICCData and CGBitmapContextSetData stalls on charts scrolls and
    // album taps (build 85 telemetry, 11-27).
    static let displaySpace = CGColorSpace(name: CGColorSpace.sRGB)!
    static func ready(_ img: CGImage) -> CGImage {
        let w = img.width, h = img.height
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: displaySpace,
                                                 bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return img }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? img
    }

    private func decode(_ ref: ArtRef, _ data: Data, px: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let raw = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: px,
                                                                    kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        let img = Self.ready(raw)
        images.setObject(CGImageBox(img), forKey: "\(ref.key)@\(px)" as NSString, cost: img.bytesPerRow * img.height)
        if palette(ref) == nil, let p = Self.extract(img) {
            let all = lock.withLock { palettes[ref.key] = p; return palettes }
            if let d = try? JSONEncoder().encode(all) { try? d.write(to: dir.appendingPathComponent("palettes.json"), options: .atomic) }
        }
        if tone(ref) == nil, let t = Self.light(img) {
            // Kept, so a tile knows at its first frame; written once for a run of new covers, not at each.
            let due = lock.withLock { tones[ref.key] = t; defer { tonesDue = true }; return !tonesDue }
            if due {
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) { [self] in
                    let all = lock.withLock { tonesDue = false; return tones }
                    if let d = try? JSONEncoder().encode(all.mapValues { Data($0) }) { try? d.write(to: dir.appendingPathComponent("tones.json"), options: .atomic) }
                }
            }
        }
        return img
    }
    private static func light(_ img: CGImage) -> [UInt8]? {
        // Each place by its lighter parts, not its middle: white dots on black have a dark middle, and no word reads on them.
        let cell = 6, n = TileToneRule.side * cell
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let ok: Bool = px.withUnsafeMutableBytes { raw in
            guard let c = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: displaySpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.interpolationQuality = .medium
            c.draw(img, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return nil }
        let all = stride(from: 0, to: px.count, by: 4).map { i in
            UInt8(min(255, NowTileRule.light((Double(px[i]) / 255, Double(px[i + 1]) / 255, Double(px[i + 2]) / 255)) * 255))
        }
        return TileToneRule.grid(all, cell: cell)
    }

    func palette(loading ref: ArtRef) async -> Palette? {
        if let p = palette(ref) { return p }
        _ = await image(ref, px: 96)
        return palette(ref)
    }

    // The build's mock alone: its pictures late, or never there (and so none decoded ahead of the first frame, `warm`).
    static let mockSlowArt = LastFM.shared.mock && UserDefaults.standard.bool(forKey: "mockSlowArt")
    static let mockNoArt = LastFM.shared.mock && UserDefaults.standard.bool(forKey: "mockNoArt")
    static var mockHeld: Bool { mockSlowArt || mockNoArt }

    // The bytes of a cover at about the size it's drawn (Last.fm's original runs to megabytes; a row needs 300 px): from
    // disk if fetched before, else Last.fm, else Apple's store.
    private func bytes(_ ref: ArtRef, px: Int) async -> Data? {
        if let u = ref.url, u.hasPrefix("mock://") {
            // -mockNoArt YES: no picture ever comes; -mockSlowArt YES: each comes after four seconds (a slow line), for the
            // build's films of Start with its pictures on their way.
            if Self.mockNoArt { return nil }
            if Self.mockSlowArt { try? await Task.sleep(nanoseconds: 4_000_000_000) }
            let name = String(u.dropFirst(7))
            return Bundle.main.url(forResource: name, withExtension: "jpg", subdirectory: "Mock/art").flatMap { try? Data(contentsOf: $0) }
        }
        var tries: [String] = []
        if let u = ref.url {
            // The size wanted (300, 770 or the original), then the size it sent.
            let size = px <= 300 ? "300x300" : px <= 770 ? "770x0" : "ar0"
            if let r = u.range(of: #"/i/u/[^/]+/"#, options: .regularExpression) { tries.append(u.replacingCharacters(in: r, with: "/i/u/\(size)/")) }
            tries.append(u)
        }
        for u in tries { if let d = await fetch(u) { return d } }
        if let u = await storeArt(ref), let d = await fetch(px <= 300 ? u.replacingOccurrences(of: "1000x1000bb", with: "300x300bb") : u) { return d }
        // Nothing came (Last.fm or the network gone): this picture as kept at any other size, sharper or softer, before a
        // stand-in (the warden's ten, 7: grey discs with Last.fm down for covers the phone already had).
        return kept(ref)
    }

    // Any copy of a picture on the disk: the other sizes of Last.fm's address, Apple's, then the one kept under the album.
    private func kept(_ ref: ArtRef) -> Data? {
        var tries: [String] = []
        if let u = ref.url {
            if let r = u.range(of: #"/i/u/[^/]+/"#, options: .regularExpression) { for s in ["770x0", "300x300", "ar0"] { tries.append(u.replacingCharacters(in: r, with: "/i/u/\(s)/")) } }
            tries.append(u)
        }
        if let u = lock.withLock({ itunes[ref.key] }), !u.isEmpty { tries += [u, u.replacingOccurrences(of: "1000x1000bb", with: "300x300bb")] }
        tries.append("album:" + ref.key)
        for u in tries { if let d = try? Data(contentsOf: file(u)) { return d } }
        return nil
    }
    private func file(_ url: String) -> URL { dir.appendingPathComponent(SHA256.hash(data: Data(url.utf8)).map { String(format: "%02x", $0) }.joined().prefix(40).description) }
    private func fetch(_ url: String) async -> Data? {
        let f = file(url)
        if let d = try? Data(contentsOf: f) { return d }
        guard let u = URL(string: url), let (d, r) = try? await URLSession.shared.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200, d.count > 512 else { return nil }
        try? d.write(to: f, options: .atomic)
        return d
    }

    // Apple's store, by artist and album, once per album ever, no more than one look every second and a half.
    private func storeArt(_ ref: ArtRef) async -> String? {
        // A photo has its own address; the store's albums are no stand-in for it (the cover is the caller's fallback).
        if ref.isPhoto { return nil }
        let known = lock.withLock { itunes[ref.key] }
        if let known { return known.isEmpty ? nil : known }
        guard !LastFM.shared.mock else { return nil }
        // Its turn is taken when it comes, not booked ahead: rows flung past kept their second and a half each after they
        // had gone, and the covers of the rows he stopped on waited behind all of them.
        while true {
            if Task.isCancelled { return nil }
            guard let wait = lock.withLock({ CoverTurnRule.wait(now: Date(), next: &itunesNext) }) else { break }
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000) + 10_000_000)
        }
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        let term = ref.album.isEmpty ? ref.artist : "\(ref.artist) \(ref.album)"
        c.queryItems = [URLQueryItem(name: "term", value: term), URLQueryItem(name: "entity", value: "album"), URLQueryItem(name: "limit", value: "5")]
        guard let (d, _) = try? await URLSession.shared.data(from: c.url!), let o = try? JSONSerialization.jsonObject(with: d) else { return nil }
        let results = J(o)["results"].array
        let want = ref.artist.lowercased()
        let hit = results.first { $0["artistName"].text.lowercased() == want } ?? results.first { $0["artistName"].text.lowercased().contains(want) || want.contains($0["artistName"].text.lowercased()) }
        let art = hit?["artworkUrl100"].string?.replacingOccurrences(of: "100x100bb", with: "1000x1000bb") ?? ""
        let link = hit?["collectionViewUrl"].string
        let all = lock.withLock {
            itunes[ref.key] = art
            if let link { links[ref.key] = link }
            return itunes.reduce(into: [String: [String]]()) { $0[$1.key] = [$1.value, links[$1.key] ?? ""] }
        }
        if let d = try? JSONEncoder().encode(all) { try? d.write(to: dir.appendingPathComponent("itunes.json"), options: .atomic) }
        return art.isEmpty ? nil : art
    }

    // The cover's colours: the most alive one (saturated, not too dark, not white), a deep one for backgrounds, the mean.
    static func extract(_ img: CGImage) -> Palette? {
        let n = 20
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let ok: Bool = px.withUnsafeMutableBytes { raw in
            guard let c = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.interpolationQuality = .medium
            c.draw(img, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return nil }
        var sum = (0.0, 0.0, 0.0), best: (Double, Palette.RGB)? = nil
        for i in stride(from: 0, to: px.count, by: 4) {
            let r = Double(px[i]) / 255, g = Double(px[i + 1]) / 255, b = Double(px[i + 2]) / 255
            sum.0 += r; sum.1 += g; sum.2 += b
            let mx = max(r, g, b), mn = min(r, g, b)
            let sat = mx == 0 ? 0 : (mx - mn) / mx
            let score = sat * (mx > 0.3 ? 1 : mx / 0.3) * (mx > 0.95 && sat < 0.15 ? 0.2 : 1)
            if score > (best?.0 ?? -1) { best = (score, .init(r: r, g: g, b: b)) }
        }
        let k = Double(n * n)
        let avg = Palette.RGB(r: sum.0 / k, g: sum.1 / k, b: sum.2 / k)
        var vivid = (best?.0 ?? 0) > 0.12 ? best!.1 : avg
        // Lift a dark vivid colour so it reads on the near-black ground.
        let m = max(vivid.r, vivid.g, vivid.b)
        if m < 0.55 && m > 0.01 { vivid = vivid.scaled(0.55 / m) }
        let dm = max(avg.r, avg.g, avg.b, 0.01)
        let deep = vivid.scaled(0.32 / max(vivid.r, vivid.g, vivid.b, 0.01) * min(1, dm * 1.6 + 0.4))
        return Palette(vivid: vivid, deep: deep, average: avg)
    }

    // A softly blurred, slightly richer copy of the cover, small, for the backdrop that fills the screen behind it.
    // Made the first time a cover is blurred (off the main thread), never at launch.
    private lazy var context: CIContext = CIContext(options: [.useSoftwareRenderer: false])
    func backdrop(_ ref: ArtRef) async -> CGImage? {
        if let b = cachedBackdrop(ref) { return b }
        guard let small = await image(ref, px: 160) else { return nil }
        return blurred(ref, small)
    }
    private func blurred(_ ref: ArtRef, _ small: CGImage) -> CGImage? {
        let key = "\(ref.key)@backdrop2" as NSString
        let ci = CIImage(cgImage: small).clampedToExtent()
        let blurred = ci.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 14])
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.35, kCIInputBrightnessKey: -0.04])
            .cropped(to: CIImage(cgImage: small).extent)
        // A bright cover (yellow, white, pastel) made the whole ground too light for the white words over it (gate,
        // run 38: 1.3 : 1). The backdrop's average brightness is capped, keeping its hue, so white always reads.
        let capped = lock.withLock { Self.capped(blurred, context: context) }
        guard let out = lock.withLock({ context.createCGImage(capped, from: capped.extent) }).map(Self.ready) else { return nil }
        images.setObject(CGImageBox(out), forKey: key, cost: out.bytesPerRow * out.height)
        // Kept small on disk for warm() on the next launch.
        let m = NSMutableData()
        if let dest = CGImageDestinationCreateWithData(m, "public.jpeg" as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, out, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            if CGImageDestinationFinalize(dest) { try? (m as Data).write(to: file("backdrop2:" + ref.key), options: .atomic) }
        }
        return out
    }
    // The backdrops' looks baked into the picture, once, off the main thread: a filter on the screen-sized layer (the
    // hubs' desaturation, now playing's duotone) was drawn off screen in every frame a page moved, and only inside the
    // page's own bounds, so the picture stopped short of the foot and the side strip in a hard black band (run 63 gate).
    enum Treat: Hashable, Sendable {
        case muted                       // the hubs' and pages' backdrop: the cover at 0.6 saturation
        case duotone                     // now playing: the cover in one colour, its own (vivid, a little lighter)
        case tinted(Palette.RGB)         // now playing over the artist's photo: the photo in the cover's colour
        var tag: String {
            switch self {
            // (3: a cover's shapes softened away too; the looks kept on disk before are not used. duo 4: its light places held down for the quiet words.)
            case .muted: return "muted3"
            case .duotone: return "duo4"
            case .tinted(let c): return String(format: "duo4-%02x%02x%02x", Int(c.r * 255), Int(c.g * 255), Int(c.b * 255))
            }
        }
    }
    func treatedCached(_ ref: ArtRef, _ t: Treat) -> CGImage? { images.object(forKey: "\(ref.key)@\(t.tag)" as NSString)?.image }
    func treated(_ ref: ArtRef, _ t: Treat) async -> CGImage? {
        if let c = treatedCached(ref, t) { return c }
        let disk = file("treat-\(t.tag):" + ref.key)
        if let d = try? Data(contentsOf: disk), let src = CGImageSourceCreateWithData(d as CFData, nil),
           let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1000] as CFDictionary).map(Self.ready) {
            images.setObject(CGImageBox(img), forKey: "\(ref.key)@\(t.tag)" as NSString, cost: img.bytesPerRow * img.height)
            return img
        }
        guard let big = await image(ref, px: 1000) else { return nil }
        // An artist's photo as it is; a cover without its lettering (Self.calm).
        var ci = ref.isPhoto ? CIImage(cgImage: big) : CIImage(cgImage: calm(ref, big))
        // Out of the lock while it draws: the lock is also the palettes', which the main thread reads.
        let context = lock.withLock { self.context }
        switch t {
        case .muted:
            ci = Self.capped(ci.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.6]), context: context, luma: Self.groundLuma)
        case .duotone, .tinted:
            var v = (palette(ref) ?? Palette.from(name: ref.artist + ref.album)).vivid
            if case .tinted(let given) = t { v = given }
            let c = (r: v.r + (1 - v.r) * 0.15, g: v.g + (1 - v.g) * 0.15, b: v.b + (1 - v.b) * 0.15)
            ci = ci.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: c.r, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: c.g, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: c.b, w: 0)])
            // Now playing's words lie straight on it: a yellow or white cover's colour is held down as well.
            ci = Self.quieted(Self.capped(ci, context: context, luma: Self.groundLuma * 0.85), context: context)
        }
        guard let out = context.createCGImage(ci, from: ci.extent).map(Self.ready) else { return nil }
        images.setObject(CGImageBox(out), forKey: "\(ref.key)@\(t.tag)" as NSString, cost: out.bytesPerRow * out.height)
        let m = NSMutableData()
        if let dest = CGImageDestinationCreateWithData(m, "public.jpeg" as CFString, 1, nil) {
            // (A soft field shows the squares of a JPEG that a photo hides.)
            CGImageDestinationAddImage(dest, out, [kCGImageDestinationLossyCompressionQuality: ref.isPhoto ? 0.85 : 0.96] as CFDictionary)
            if CGImageDestinationFinalize(dest) { try? (m as Data).write(to: disk, options: .atomic) }
        }
        return out
    }
    // A cover for a ground, its title gone (12-23, thing 2: "Tender Horizons" stood readable behind Home's title, "rizons"
    // behind Back on every hub). No blur, which he turned down on 11-25: every stroke thinner than about 4 % of the cover is
    // closed over with what's round it (openings and closings in growing steps, so a letter goes before its neighbours can
    // run together). Then the shapes' own edges: a cover with a hard square in it stood behind Home's title as a purple block
    // with a straight side (run 256, upright), so what is left is softened over a ninth of its side, colour fields with no
    // line anywhere, as an artist's page has them (Calm). Half size (it only ever lies under a wash), once per cover, off the
    // main thread, shared by both looks.
    private func calm(_ ref: ArtRef, _ img: CGImage) -> CGImage {
        let key = "\(ref.key)@calm" as NSString
        if let c = images.object(forKey: key)?.image { return c }
        let side = CGFloat(max(img.width, img.height, 1)), k = min(1, 500 / side)
        let e = CGRect(x: 0, y: 0, width: (CGFloat(img.width) * k).rounded(.down), height: (CGFloat(img.height) * k).rounded(.down))
        // The radii as shares of the picture's side, so a small cover loses its letters and not its shapes.
        let unit = max(e.width, e.height) / 500
        var ci = CIImage(cgImage: img).transformed(by: CGAffineTransform(scaleX: k, y: k)).clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.2 * unit])
        for r in [2.0, 4, 7, 11].map({ $0 * unit }) {
            ci = ci.applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: r])
                .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: r * 2])
                .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: r])
        }
        // (Its own sides held out past themselves, or the softening would darken them.)
        ci = ci.cropped(to: e).clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 56 * unit]).cropped(to: e)
        let context = lock.withLock { self.context }
        guard let out = context.createCGImage(ci, from: e) else { return img }
        images.setObject(CGImageBox(out), forKey: key, cost: out.bytesPerRow * out.height)
        return out
    }
    static let backdropLuma = 0.12
    // A white or pastel cover held down to a mid tone before the page's wash, so white words read on it as on any other.
    static let groundLuma = 0.4
    private static func capped(_ img: CIImage, context: CIContext, luma backdropLuma: Double = backdropLuma) -> CIImage {
        let avg = img.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: img.extent)])
        var px = [UInt8](repeating: 0, count: 4)
        context.render(avg, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        let luma = (0.2126 * Double(px[0]) + 0.7152 * Double(px[1]) + 0.0722 * Double(px[2])) / 255
        guard luma > backdropLuma else { return img }
        let k = CGFloat(backdropLuma / luma)
        return img.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: k, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0)])
    }
    // Its light places held down as well, not only its mean: over a light cover the figures' captions and the names of the pages
    // beside were 2 or 3 to 1 (QuietGroundRule).
    private static func quieted(_ img: CIImage, context: CIContext) -> CIImage {
        let n = 24, e = img.extent
        guard e.width > 1, e.height > 1 else { return img }
        let small = img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: CGFloat(n) / e.height, kCIInputAspectRatioKey: e.height / e.width])
        var px = [UInt8](repeating: 0, count: 4 * n * n)
        context.render(small, toBitmap: &px, rowBytes: 4 * n, bounds: CGRect(x: 0, y: 0, width: n, height: n), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        let values = (0..<n * n).map { i -> Double in
            // As light as a grey of this value.
            let l = NowTileRule.light((Double(px[i * 4]) / 255, Double(px[i * 4 + 1]) / 255, Double(px[i * 4 + 2]) / 255))
            return l <= 0.0031308 ? l * 12.92 : 1.055 * pow(l, 1 / 2.4) - 0.055
        }
        let k = CGFloat(QuietGroundRule.keeps(values))
        guard k < 1 else { return img }
        return img.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: k, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0)])
    }
    func cachedBackdrop(_ ref: ArtRef) -> CGImage? { images.object(forKey: "\(ref.key)@backdrop2" as NSString)?.image }
}

// A backdrop's picture with its look baked in (ArtStore.Treat): drawn plain, no filter. The picture before stays until
// the next is ready; a first one fades in.
struct TreatedArt: View {
    let ref: ArtRef
    let treat: ArtStore.Treat
    @State private var img: CGImage?
    init(_ ref: ArtRef, _ treat: ArtStore.Treat) {
        self.ref = ref; self.treat = treat
        _img = State(initialValue: ArtStore.shared.treatedCached(ref, treat))
    }
    // What the look is laid over for the moment before the baked one is in: a photo in its smallest size; a cover as its
    // fields of colour alone (Calm), or those its name stands for, never its shapes (its 96 px copy had their edges).
    @ViewBuilder private var stand: some View {
        if ref.isPhoto { ArtView(ref, px: 96, corner: 0) }
        else if let c = Calm.ready(ref) { Image(decorative: c.image, scale: 1).resizable().interpolation(.high) }
        else {
            let p = ArtStore.shared.palette(ref) ?? Palette.from(name: ref.artist + ref.album)
            LinearGradient(colors: [p.vivid.color, p.deep.color], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
    @ViewBuilder private var fallback: some View {
        switch treat {
        case .muted: stand.saturation(0.6)
        case .duotone, .tinted:
            let v: Color = {
                if case .tinted(let c) = treat { return c.color }
                return (ArtStore.shared.palette(ref) ?? Palette.from(name: ref.artist + ref.album)).vivid.color
            }()
            stand.grayscale(1).colorMultiply(v.mix(with: .white, by: 0.15))
        }
    }
    var body: some View {
        ZStack {
            if let img { Image(decorative: img, scale: 1).resizable().interpolation(.medium).aspectRatio(contentMode: .fill).transition(.opacity) }
            // Not baked yet (a launch straight into a hub): the cover with the look as a filter for those first frames, so
            // the page never opens on black; the baked one takes over as soon as it's made.
            // Filling its place as the baked one will (run 185, open flat: the hero stood black with the soft cover as a
            // half-height square across its middle, then jumped to the full-height picture).
            else {
                GeometryReader { g in
                    let side = max(g.size.width, g.size.height)
                    fallback.frame(width: side, height: side).frame(width: g.size.width, height: g.size.height).clipped()
                }
                .transition(.opacity)
            }
        }
        .task(id: "\(ref.key)|\(treat.tag)") {
            if let c = ArtStore.shared.treatedCached(ref, treat) { if c !== img { img = c }; return }
            if let i = await ArtStore.shared.treated(ref, treat) { withAnimation(.linear(duration: W8.fadeIn)) { img = i } }
        }
    }
}

struct CoverShape: ViewModifier {
    let round: CGFloat?
    func body(content: Content) -> some View {
        // Square whatever was asked (fidelity-audit-1214 F17: Metro is square everywhere; `round` stays for callers).
        content.clipped().overlay { Rectangle().strokeBorder(.white.opacity(0.08), lineWidth: 0.5) }
    }
}

// A page's covers are read off the main thread and come back together: on a first look at Discover open flat some thirty of
// them started their fades in one turn, 280 to 360 ms of it (12-23, on the Mac, traced; with the covers read beforehand no turn
// was over 100). They go in a few a turn, in the order they came. The first of them waits for nothing.
@MainActor enum ArtTurn {
    // No source: own. About 20 ms of main thread a turn, and thirty covers in within a quarter of a second.
    static let each = 4, gap = 0.030
    private static var waiting: [CheckedContinuation<Void, Never>] = []
    private static var next: CFTimeInterval = 0, left = each, due = false
    static func mine() async {
        // As the app opens its covers are simply there, all at once (ArtView.swap).
        if Date().timeIntervalSince(ArtStore.born) < 0.6 { return }
        let now = CACurrentMediaTime()
        if now >= next, waiting.isEmpty { next = now + gap; left = each }
        if waiting.isEmpty, left > 0 { left -= 1; return }
        await withCheckedContinuation { waiting.append($0); ask() }
    }
    private static func ask() {
        guard !due, !waiting.isEmpty else { return }
        due = true
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.001, next - CACurrentMediaTime())) {
            MainActor.assumeIsolated {
                due = false; next = CACurrentMediaTime() + gap; left = 0
                for _ in 0..<min(each, waiting.count) { waiting.removeFirst().resume() }
                ask()
            }
        }
    }
}

// A cover, square, with a designed stand-in until it comes and if it never does: the album's own colour and a disc.
struct ArtView: View {
    let ref: ArtRef
    var px: Int = 300
    var corner: CGFloat = 8
    @State private var image: CGImage?
    // The picture before, held under a new one while it fades in: a new cover never shows the stand-in between the two
    // (run 39: the grey disc showed through as the hero's cover changed).
    @State private var under: CGImage?
    @State private var turn = 0
    // The one that was asked for and never came.
    @State private var lost: ArtRef?
    // On a tile's face no stand-in is drawn: the tile's own colour and sign stand under it until the picture is here
    // (TileCover, TileStandRule), which is told when it comes and when it goes.
    var stand = true
    var shown: ((Bool) -> Void)? = nil
    init(_ ref: ArtRef, px: Int = 300, corner: CGFloat = 8, stand: Bool = true, shown: ((Bool) -> Void)? = nil) {
        self.ref = ref; self.px = px; self.corner = corner; self.stand = stand; self.shown = shown
        // Its first frame from any size of this picture already decoded (a row's small cover), never the stand-in: an
        // artist page opened on a pink disc that the real cover replaced a moment later (gate on build 83). The full size
        // fades in over it once it's here.
        let known = ArtStore.shared.cached(ref, px: px) ?? ArtStore.shared.cachedNear(ref, px: px)
        _image = State(initialValue: known)
        _lost = State(initialValue: known == nil && ArtStore.shared.lost(ref) ? ref : nil)
    }
    var body: some View {
        ZStack {
            if under == nil, stand { Stand(ref: ref, none: CoverStandRule.named(address: ref.url != nil, none: ref.url == nil && ArtStore.shared.none(ref), failed: lost == ref)) }
            if let under { Image(decorative: under, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill) }
            if let image {
                Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                    .id(turn)
                    .transition(.opacity)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        // Square, as Zune's covers are; a round picture (his own) keeps its shape. Square is a plain bounds clip, never a
        // shape mask (a mask is drawn off screen for every cover in every frame of a scroll or swipe).
        .modifier(CoverShape(round: corner >= 40 ? corner : nil))
        .task(id: ref) {
            let had = image
            if let c = ArtStore.shared.cached(ref, px: px) {
                guard c !== had else { return }
                swap(to: c, from: had)
                return
            }
            // The old picture stays until the new one is here (never blanked to the stand-in on a new ref).
            // (Counted while it is on its way: the launch's kept picture of Home stays until Home's own covers are in, and
            // the warm-ups wait for them. LFMLaunch.swift, ArtWait.)
            let wait = ArtWait.begin()
            let got = await ArtStore.shared.image(ref, px: px)
            // Not all of a page's covers in one turn of the main thread (ArtTurn).
            // (Not one whose row has gone by: after a fling those would stand in line before the covers he is looking at.)
            if got != nil, !Task.isCancelled { await ArtTurn.mine() }
            ArtWait.end(wait)
            // (The wait outlived the view, or its picture is another by now: that one's own task sets it.)
            if Task.isCancelled { return }
            ArtStore.shared.lost(ref, got == nil)
            if let i = got { if lost != nil { lost = nil }; swap(to: i, from: had) }
            else {
                if had != nil { shown?(false) }
                if had != nil || lost != ref { withAnimation(.linear(duration: W8.fadeOut)) { image = nil; lost = ref } }
            }
        }
    }
    // A first picture fades in over the stand-in (a late value: 250 ms, linear; animation-sources A38, B17); a later one
    // fades in over the one before, which is let go after (half a second, the app's own, as the ground turns).
    private func swap(to new: CGImage, from old: CGImage?) {
        shown?(true)
        // In the first moments after opening a picture is simply there: nothing fades in while the app appears.
        if old == nil, Date().timeIntervalSince(ArtStore.born) < 0.6 { image = new; return }
        // The first: one change and nothing after it (the four below, for a picture there never was, were each a pass over all
        // that is on the page).
        if old == nil, under == nil { withAnimation(.linear(duration: W8.fadeIn)) { image = new }; return }
        under = old
        turn += 1
        withAnimation(.linear(duration: old == nil ? W8.fadeIn : 0.5)) { image = new } completion: { under = nil }
    }
    struct Stand: View {
        let ref: ArtRef
        // Whether none will come. Until that is known its place is the plain ground (Windows Phone's chrome): the colour made
        // from a name is not the cover's, and a list whose covers were a moment behind it stood in blues and greens that then
        // turned into other pictures (run 267, tap-artist-portrait 14.80 to 15.20).
        let none: Bool
        var body: some View {
            if none { named } else { Rectangle().fill(S.chrome) }
        }
        private var named: some View {
            let p = Palette.from(name: ref.artist + ref.album)
            return ZStack {
                LinearGradient(colors: [p.vivid.color.opacity(0.85), p.deep.color], startPoint: .topLeading, endPoint: .bottomTrailing)
                // No picture: the name on its own colour, as Windows Phone's music and people tiles stood without one (12-23,
                // thing 7: "never a disc"). Only once it's known there is none to come (no address), so a list whose covers
                // are on their way never flashes names; too small for words, the colour alone.
                if ref.url == nil {
                    GeometryReader { g in
                        if g.size.width >= 60 {
                            Text((ref.album.isEmpty ? ref.artist : ref.album).lowercased()).font(.zune(size: max(12, g.size.width * 0.17), .light)).foregroundStyle(.white.opacity(0.9))
                                .lineLimit(3).minimumScaleFactor(0.6).multilineTextAlignment(.leading)
                                .padding(g.size.width * 0.07)
                                .frame(width: g.size.width, height: g.size.height, alignment: .bottomLeading)
                        }
                    }
                }
            }
        }
    }
}


// Artists' photos (Richard, 2026-11-25: "use whatever is best for artist photos"; Zune HD's artist pages and WP7's music
// hub and now playing set a big photo of the artist behind everything). Last.fm has served no artist pictures since 2019.
// Apple Music's artist artwork needs MusicKit (the App ID's MusicKit service and his "Media & Apple Music" permission) or a
// developer token signed with a MusicKit key, neither of which this build has; Deezer's public catalogue gives a 1000 px
// photo with no key. A name is looked up once, paced; only an exact match (letters and digits, accents and "the" aside)
// with a real picture counts, the most followed if there are several. Nothing found is remembered for two weeks. The
// pictures are kept on disk with the covers (ArtStore). Never in the build's mock (CI): the cover stands in, as it does
// for any artist without a photo.
@MainActor @Observable final class ArtistPhotos {
    static let shared = ArtistPhotos()
    // Bumped when a photo's picture is decoded and its look baked: the backdrops that asked read it again.
    private var baked = 0
    // Name (normalised) → picture address, or "" when there's none.
    @ObservationIgnored private var found: [String: String] = [:]
    @ObservationIgnored private var checked: [String: Double] = [:]
    @ObservationIgnored private var asking: Set<String> = []
    @ObservationIgnored private var next = Date.distantPast
    @ObservationIgnored private let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("artist-photos.json")
    private init() {
        if let d = try? Data(contentsOf: file), let all = try? JSONDecoder().decode([String: [String]].self, from: d) {
            for (k, v) in all where v.count == 2 { found[k] = v[0]; checked[k] = Double(v[1]) ?? 0 }
        }
    }
    private func ref(_ artist: String) -> ArtRef? {
        guard let u = found[Self.norm(artist)], !u.isEmpty else { return nil }
        return ArtRef(artist: artist, album: ArtRef.photoAlbum, url: u)
    }
    // For a view's body: the photo only once it's ready to draw in that look (else nil, and the cover stands in), so a
    // page never opens on a photo still loading. A view that asks is drawn again when one is baked.
    func photo(_ artist: String, _ look: ArtStore.Treat = .muted) -> ArtRef? {
        _ = baked
        guard let r = ref(artist), ArtStore.shared.treatedCached(r, look) != nil else { return nil }
        return r
    }
    // As a plain picture (home's panorama draws it untreated).
    func plain(_ artist: String) -> ArtRef? {
        _ = baked
        guard let r = ref(artist), ArtStore.shared.cached(r, px: 1000) != nil else { return nil }
        return r
    }
    // For a tile: not a photo whose part in sight is all but black (TileStandRule.dull); the cover stands there instead.
    func tile(_ artist: String) -> ArtRef? { plain(artist).flatMap { TileStandRule.dull(ArtStore.shared.tone($0)) ? nil : $0 } }
    // Whether a photo's address is kept for this artist (it may be on the phone, to be read back).
    func known(_ artist: String) -> Bool { ref(artist) != nil }
    // Found (once, paced) and made ready in these looks, off the main thread.
    func prepare(_ artist: String, looks: [ArtStore.Treat] = [.muted]) async {
        await resolve(artist)
        guard let r = ref(artist) else { return }
        let ready = await Task.detached(priority: .utility) { () -> Bool in
            guard await ArtStore.shared.image(r, px: 1000) != nil else { return false }
            for l in looks { _ = await ArtStore.shared.treated(r, l) }
            return true
        }.value
        if ready { baked += 1 }
    }
    // Looked up if it never was (or found nothing over two weeks ago).
    private func resolve(_ artist: String) async {
        let k = Self.norm(artist)
        guard !k.isEmpty, !LastFM.shared.mock, !asking.contains(k) else { return }
        if let f = found[k], !f.isEmpty || Date().timeIntervalSince1970 - (checked[k] ?? 0) < 14 * 86_400 { return }
        asking.insert(k); defer { asking.remove(k) }
        let slot = max(Date(), next); next = slot.addingTimeInterval(0.4)
        let wait = slot.timeIntervalSinceNow
        if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
        var c = URLComponents(string: "https://api.deezer.com/search/artist")!
        c.queryItems = [URLQueryItem(name: "q", value: artist), URLQueryItem(name: "limit", value: "10")]
        guard let (d, r) = try? await URLSession.shared.data(from: c.url!), (r as? HTTPURLResponse)?.statusCode == 200,
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let list = o["data"] as? [[String: Any]] else { return }
        let best = list
            .filter { Self.norm($0["name"] as? String ?? "") == k }
            .compactMap { a -> (String, Int)? in
                guard let u = a["picture_xl"] as? String, u.hasPrefix("https://"), !u.contains("/artist//") else { return nil }
                return (u, a["nb_fan"] as? Int ?? 0)
            }
            .max { $0.1 < $1.1 }
        found[k] = best?.0 ?? ""
        checked[k] = Date().timeIntervalSince1970
        let all = found.reduce(into: [String: [String]]()) { $0[$1.key] = [$1.value, String(checked[$1.key] ?? 0)] }
        if let data = try? JSONEncoder().encode(all) { try? data.write(to: file, options: .atomic) }
    }
    nonisolated static func norm(_ s: String) -> String {
        var t = s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).lowercased()
        t = t.replacingOccurrences(of: "&", with: " and ")
        if t.hasPrefix("the ") { t.removeFirst(4) }
        return String(t.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }
}
