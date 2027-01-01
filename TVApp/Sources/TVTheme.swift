import SwiftUI
import ImageIO
#if canImport(UIKit)
import UIKit
#endif

// An iPhone app first. A few things carry over from the TV's launcher: its cyan, its banner shape, and the soft wall of colour from the art.
enum TVLook {
    static let accent = Color(hex: 0x3FE3E8)
    // "Can't reach the Mac": amber, calm, the same as the Chumby and Mac Pro apps say it. Red is for the TV itself down.
    // A shade lighter than theirs (E59A2E): over this app's walls and cards that one stood at 3.5 to 4.1 to 1 with the walls
    // as dark as they can go and still be the cover's colour; this stands at 4.7 or more (measured, tv-look-1223).
    static let away = Color(hex: 0xFAB857)
    // The grey of second lines and small figures: white at 75 %, which stands at 4.5 to 1 or more on any wall or card the
    // app draws once the walls are under their ceiling (Soft). The system's secondary is about 50 %: 2.0 to 3.3 to 1 over
    // a light cover (r37; Richard, 05-06: "also keep readibility in mind").
    static let grey = Color.white.opacity(0.75)
    static let bannerTile = Color(hex: 0x3A4A52)
    static let bannerSize = CGSize(width: 142, height: 80)
    static let card: CGFloat = 22, banner: CGFloat = 12, gap: CGFloat = 12
    // Every glass card and section: one corner, 25 pt continuous, as the Chumby app's (2026-11-11 audit).
    static let glass: CGFloat = 25
    static let press = Animation.spring(duration: 0.25, bounce: 0.25)
    // A form row in the same glass as the cards, never the system's opaque grey over the living background.
    static var glassRow: some View { Rectangle().fill(.ultraThinMaterial) }
}
extension Color { init(hex: UInt32) { self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) } }
extension View {
    func tvCard(_ radius: CGFloat = TVLook.glass) -> some View {
        background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

// Words over a picture's colours (Richard, 05-06: "also keep readibility in mind"; r37: grey words at 2.0 to 3.3 to 1 over
// a light cover's wall). The walls are made from a cover's tiny copy and its colour; both are brought down by their own
// brightness, to a ceiling under which white, the grey of second lines, the cyan and the amber all stand at 4.5 to 1 or
// more. What is under the ceiling already (a dark cover) is left exactly as it is. Plain numbers on plain bytes, so the
// same lines can be run and measured off the phone.
enum Soft {
    // The ceilings, as relative luminance (WCAG): the wall's colour wash, the wall's picture as drawn (at 55 %), and the
    // blur behind a poster on the Remote, which carries the title and the artist.
    static let wash = 0.05, wall = 0.042, behind = 0.085
    // A shelf card's foot in its cover's colour, and a title page's ground (the cover's live blur at 45 %, measured by
    // the cover's average, so with room for its lighter parts).
    static let band = 0.075, ground = 0.035
    static let groundOpacity = 0.45
    static let wallOpacity = 0.55
    static func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    static func luminance(_ r: Double, _ g: Double, _ b: Double) -> Double { 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b) }
    // By how much a colour (0 to 1 a part, as drawn) is to be multiplied to come under the ceiling: 1 when it is already.
    static func factor(_ r: Double, _ g: Double, _ b: Double, weight: Double = 1, cap: Double) -> Double {
        let l = luminance(r * weight, g * weight, b * weight)
        guard l > cap else { return 1 }
        // Luminance goes roughly as the 2.4th power of what is drawn; one correction lands it on the ceiling.
        var k = pow(cap / l, 1 / 2.4)
        let l2 = luminance(r * weight * k, g * weight * k, b * weight * k)
        if l2 > 0 { k *= pow(cap / l2, 1 / 2.4) }
        return min(1, k)
    }
    // Every pixel of an RGBA picture brought under the ceiling, each by its own brightness.
    static func calm(_ px: inout [UInt8], weight: Double, cap: Double) {
        for i in stride(from: 0, to: px.count - 3, by: 4) {
            let k = factor(Double(px[i]) / 255, Double(px[i + 1]) / 255, Double(px[i + 2]) / 255, weight: weight, cap: cap)
            guard k < 1 else { continue }
            px[i] = UInt8(Double(px[i]) * k); px[i + 1] = UInt8(Double(px[i + 1]) * k); px[i + 2] = UInt8(Double(px[i + 2]) * k)
        }
    }
    // A real blur of an RGBA picture, in place: three box passes each way (near enough a Gaussian), the edges held. On a
    // copy of a few dozen pixels a side it costs nothing, and stretched to the screen it has no shapes or steps left in
    // it. The 16 pt copy stretched as it was kept the cover's shapes as soft blocks (r37, the Remote with a song).
    static func blur(_ px: inout [UInt8], _ w: Int, _ h: Int, radius r: Int) {
        guard r > 0, w > 1, h > 1, px.count >= w * h * 4 else { return }
        var from = px.map(Double.init), to = from
        func pass(_ count: Int, _ lines: Int, _ step: Int, _ lineStep: Int) {
            for line in 0..<lines {
                for c in 0..<3 {
                    let base = line * lineStep + c
                    var sum = 0.0
                    for k in -r...r { sum += from[base + min(max(k, 0), count - 1) * step] }
                    for i in 0..<count {
                        to[base + i * step] = sum / Double(2 * r + 1)
                        sum += from[base + min(i + r + 1, count - 1) * step] - from[base + max(i - r, 0) * step]
                    }
                }
            }
            swap(&from, &to)
        }
        for _ in 0..<3 { pass(w, h, 4, w * 4); pass(h, w, w * 4, 4) }
        for i in 0..<(w * h) { for c in 0..<3 { px[i * 4 + c] = UInt8(min(255, max(0, from[i * 4 + c].rounded()))) } }
    }
}

// A title's wide picture, from its poster's own address: the same picture service has both by the title's number. Where there is
// none (it says so once), the poster it is, whole.
@Observable @MainActor final class WidePicture {
    static let shared = WidePicture()
    private(set) var none: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "noWidePicture") ?? [])
    nonisolated static func address(_ poster: String, imdb: String? = nil) -> String? {
        guard let u = URLComponents(string: poster), let host = u.host else { return nil }
        // The build's stand-in has made-up titles and pictures of its own.
        if host == "127.0.0.1" { return u.path.hasSuffix("/poster.png") ? poster.replacingOccurrences(of: "/poster.png", with: "/still.png") : nil }
        let known = poster.range(of: #"tt\d{6,}"#, options: .regularExpression).map { String(poster[$0]) }
        guard let id = known ?? imdb, id.range(of: #"^tt\d{6,}$"#, options: .regularExpression) != nil else { return nil }
        return "https://images.metahub.space/background/medium/\(id)/img"
    }
    // What to draw for this poster.
    func best(_ poster: String, imdb: String? = nil) -> String {
        guard let w = Self.address(poster, imdb: imdb), !none.contains(w) else { return poster }
        return w
    }
    func missing(_ url: URL) {
        let a = url.absoluteString
        guard a.contains("/background/medium/"), !none.contains(a) else { return }
        none.insert(a); UserDefaults.standard.set(Array(none.suffix(200)), forKey: "noWidePicture")
    }
}
// Pictures stay in memory, so scrolling back never flashes a placeholder.
@MainActor
final class ImageStore {
    static let shared = ImageStore()
    // The build's logs (the app sets it when -swipeLog is on; the widget, which shares this file, never does): how long a
    // picture took to fetch and why a fetch failed.
    nonisolated(unsafe) static var log: (@Sendable (String) -> Void)?
    private let cache: NSCache<NSURL, TVImage> = {
        let c = NSCache<NSURL, TVImage>()
        c.totalCostLimit = 120 << 20
        return c
    }()
    // The pictures drawn last, held firmly (48 MB, some thirty covers): iOS empties an NSCache as the app leaves the screen,
    // and coming back open flat, where the page is laid out anew, every cover on it was blank until it was fetched again.
    private var lately: [URL: (image: TVImage, cost: Int, drawn: Int)] = [:]
    private var draws = 0
    private func drew(_ url: URL, _ i: TVImage) {
        draws += 1
        if let had = lately[url], had.image === i { lately[url]?.drawn = draws; return }
        #if canImport(UIKit)
        let cost = Int(i.size.width * i.size.height * i.scale * i.scale) * 4
        #else
        let cost = 0
        #endif
        lately[url] = (i, cost, draws)
        var held = lately.values.reduce(0) { $0 + $1.cost }
        while held > 48 << 20, lately.count > 1, let old = lately.min(by: { $0.value.drawn < $1.value.drawn }) {
            held -= old.value.cost; lately[old.key] = nil
        }
    }
    // The wall, the cover and the band often ask for the same picture at once; fetch it once.
    private var fetching: [URL: Task<TVImage?, Never>] = [:]
    // A cover's band colour, as Mint tints its items: the picture's average, muted and darkened so white text reads.
    private var bands: [URL: Color] = [:]
    func band(_ url: URL) async -> Color? {
        if let b = bands[url] { return b }
        guard let image = await load(url) else { return nil }
        #if canImport(UIKit)
        let rgb: (Double, Double, Double)? = await Task.detached(priority: .utility) { ImageStore.averageRGB(image) }.value
        guard let rgb else { return nil }
        if let b = bands[url] { return b }
        let color = Self.bandColor(rgb)
        bands[url] = color; averages[url] = rgb
        return color
        #else
        return nil
        #endif
    }
    // The picture's average over an 8 by 8 grid, worked out off the main thread: the one source of a picture's band, the wall's
    // colour included. Measured with the picture as it is made ready (load, prepare), so the wall made from a picture in hand
    // (AmbienceStore.fromPicture) has this same colour in its first frame, never a stand-in worked out another way.
    nonisolated static func averageRGB(_ image: TVImage) -> (Double, Double, Double)? {
        #if canImport(UIKit)
        guard let cg = image.cgImage else { return nil }
        var px = [UInt8](repeating: 0, count: 8 * 8 * 4)
        guard let c = CGContext(data: &px, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.draw(cg, in: CGRect(x: 0, y: 0, width: 8, height: 8))
        var r = 0.0, g = 0.0, b = 0.0
        for i in stride(from: 0, to: px.count, by: 4) { r += Double(px[i]); g += Double(px[i + 1]); b += Double(px[i + 2]) }
        return (r / 64 / 255, g / 64 / 255, b / 64 / 255)
        #else
        return nil
        #endif
    }
    nonisolated static func bandColor(_ rgb: (Double, Double, Double)) -> Color {
        // Its strongest part at 0.42, and then under the ceiling for a card's foot (Soft.band): at 0.42 a grey, green or
        // yellow cover's band carried the card's second line at 3.6 to 1.
        let top = max(rgb.0, rgb.1, rgb.2, 0.01)
        var k = 0.42 / top
        k *= Soft.factor(rgb.0 * k, rgb.1 * k, rgb.2 * k, cap: Soft.band)
        return Color(red: rgb.0 * k, green: rgb.1 * k, blue: rgb.2 * k)
    }
    // A cover's average colour, kept with its band: how strongly a page may draw the cover's blur behind its words and
    // stay under a ceiling (1 for a dark cover, less for a light one); nil until the cover has been measured.
    private var averages: [URL: (Double, Double, Double)] = [:]
    func strength(_ url: URL?, weight: Double, cap: Double) -> Double? {
        guard let url, let a = averages[url] else { return nil }
        return Soft.factor(a.0, a.1, a.2, weight: weight, cap: cap)
    }
    func cachedBand(_ url: URL?) -> Color? { url.flatMap { bands[$0] } }
    // A tiny copy made into what a wall or a poster's surround is drawn from: blurred smooth, then its light parts brought
    // under the ceiling (Soft). Once, as the copy is made; nothing is blurred or dimmed while anything moves.
    nonisolated static func calmed(_ i: TVImage, weight: Double, cap: Double, blur: Int = 6) -> TVImage {
        #if canImport(UIKit)
        guard let cg = i.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return i }
        let w = cg.width, h = cg.height
        guard w > 1, h > 1, w * h <= 160 * 160 else { return i }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let info = CGImageAlphaInfo.noneSkipLast.rawValue
        let drawn = px.withUnsafeMutableBytes { buf -> Bool in
            guard let c = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info) else { return false }
            c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return i }
        // Blurred over a sixth of its side (an eighth behind a poster, which keeps more of the cover's colours); 0 for none.
        if blur > 0 { Soft.blur(&px, w, h, radius: max(1, min(w, h) / blur)) }
        Soft.calm(&px, weight: weight, cap: cap)
        let made = px.withUnsafeMutableBytes { buf -> CGImage? in
            CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info)?.makeImage()
        }
        guard let made else { return i }
        return TVImage(cgImage: made, scale: i.scale, orientation: .up)
        #else
        return i
        #endif
    }
    // The two tiny copies as the walls draw them: the pages' wall (6 pt, drawn at 55 %) and the surround of a poster on the
    // Remote (16 pt, drawn whole).
    nonisolated static func wallCopy(_ i: TVImage) -> TVImage { calmed(i, weight: Soft.wallOpacity, cap: Soft.wall) }
    nonisolated static func behindCopy(_ i: TVImage) -> TVImage { calmed(i, weight: 1, cap: Soft.behind, blur: 8) }
    // Memory only: never a disk read or a decode on the main thread, which is what drawing calls this from (r21: banners
    // read and decoded here, six at a time on the open Remote, froze the throw). The disk copies come in through warm().
    func cached(_ url: URL?) -> TVImage? {
        guard let url else { return nil }
        if let i = cache.object(forKey: url as NSURL) { drew(url, i); return i }
        guard let i = lately[url] else { return nil }
        cache.setObject(i.image, forKey: url as NSURL, cost: i.cost)
        return i.image
    }
    // The apps' banners kept on disk between launches, read and decoded off the main thread at launch, so a cold launch
    // still draws them from its first frames rather than as empty tiles (r20).
    func warm(_ urls: [URL]) {
        let todo = urls.filter { cache.object(forKey: $0 as NSURL) == nil }
        guard !todo.isEmpty else { return }
        Task.detached(priority: .userInitiated) {
            var got: [(URL, TVImage, Bool)] = []
            for u in todo {
                guard let file = Self.bannerFile(u), let d = try? Data(contentsOf: file), let i = Self.decode(d, maxPixels: 1400) else { continue }
                got.append((u, i, FileManager.default.fileExists(atPath: file.path + ".flat")))
            }
            let ready = got
            await MainActor.run {
                for (u, i, flat) in ready where self.cache.object(forKey: u as NSURL) == nil {
                    self.cache.setObject(i, forKey: u as NSURL)
                    if flat { self.flats.insert(u) }
                }
            }
        }
    }
    // Where an app's banner is kept between launches; nil for anything that isn't a banner. The folder is made once.
    nonisolated static let bannerDir: URL? = {
        guard let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("tv-banners", isDirectory: true) else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    nonisolated static func bannerFile(_ url: URL) -> URL? {
        // A picture asked to be kept (the Remote's episode still): kept beside the banners, by its whole address.
        if let dir = bannerDir, kept().contains(url.absoluteString) {
            let name = url.absoluteString.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "_" }.joined()
            return dir.appendingPathComponent("kept-" + String(name.suffix(120)))
        }
        guard url.path.hasSuffix("/icon"), let q = url.query, let dir = bannerDir else { return nil }
        let name = q.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "_" }.joined()
        return dir.appendingPathComponent(name)
    }
    // Pictures kept on disk like the banners, so a cold launch draws them from its first frame: the Remote's episode still
    // (round 3, HOLD 6: open flat, the picture box was empty and dark for about 0.5 s on first open while it was fetched).
    nonisolated static func kept() -> [String] { UserDefaults.standard.stringArray(forKey: "keptPictures") ?? [] }
    static func keep(_ url: URL) {
        var k = kept()
        guard !k.contains(url.absoluteString) else { return }
        k.append(url.absoluteString)
        UserDefaults.standard.set(Array(k.suffix(12)), forKey: "keptPictures")
    }
    func warmKept() { warm(Self.kept().compactMap(URL.init(string:))) }
    // The apps' banners kept on disk, read and decoded now, before the first frame, as the kept picture is (primeNow): the
    // Remote's tiles opened as blank boxes and their icons came in a moment later, open flat and sideways (gate A on r20,
    // note). Small files, decoded to the tiles' size at most; the rest come through warm() as before.
    func primeBanners(_ urls: [URL]) {
        for u in urls.prefix(12) where cached(u) == nil {
            guard let file = Self.bannerFile(u), let d = try? Data(contentsOf: file), let i = Self.decode(d, maxPixels: 1400) else { continue }
            cache.setObject(i, forKey: u as NSURL)
            if FileManager.default.fileExists(atPath: file.path + ".flat") { flats.insert(u) }
        }
    }
    // A picture the next launch must draw on its very first frame (the Remote's last picture, the song's cover): kept on
    // disk by its address, written now from memory if it was fetched before it was asked to be kept (gate A on r7: the
    // kept picture was only an address, fetched after the first draw, so a cold open showed an empty box, a glyph, then
    // the art).
    func keepOnDisk(_ url: URL) {
        Self.keep(url)
        guard let file = Self.bannerFile(url), !FileManager.default.fileExists(atPath: file.path) else { return }
        #if canImport(UIKit)
        if let i = cached(url) {
            struct Box: @unchecked Sendable { let i: TVImage }
            let box = Box(i: i)
            Task.detached(priority: .utility) { if let d = box.i.jpegData(compressionQuality: 0.88) { try? d.write(to: file, options: .atomic) } }
            return
        }
        #endif
        // Not in memory: the fetch writes it, now that it's on the kept list.
        Task { _ = await self.load(url) }
    }
    // One kept picture read and decoded right here, before the first frame is drawn: only for the one or two pictures a
    // cold open shows first (the Remote's, the song's cover), never while scrolling. Its blur's 16 px copy with it.
    func primeNow(_ url: URL) {
        guard cached(url) == nil, Self.kept().contains(url.absoluteString), let file = Self.bannerFile(url),
              let d = try? Data(contentsOf: file), let i = Self.decode(d, maxPixels: 1400) else { return }
        #if canImport(UIKit)
        let scale = i.scale
        cache.setObject(i, forKey: url as NSURL, cost: Int(i.size.width * i.size.height * scale * scale) * 4)
        let sixteen = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { _ in i.draw(in: CGRect(x: 0, y: 0, width: 16, height: 16)) }
        let six = UIGraphicsImageRenderer(size: CGSize(width: 6, height: 6)).image { _ in i.draw(in: CGRect(x: 0, y: 0, width: 6, height: 6)) }
        smalls[url] = [16: Self.behindCopy(sixteen), 6: Self.wallCopy(six)]
        // Its band measured now with its tiny copies, as load and prepare measure it (averageRGB, 8 by 8 of the picture
        // itself): read from disk without it, the wall made from this picture (AmbienceStore.fromPicture, adoptKept) took the
        // 6 px copy's average for its first turn, a stand-in a shade off the band every later turn uses (gate B on r28, code
        // review 5). One 8 by 8 draw, beside the two above, for the one or two pictures a cold open shows first.
        if bands[url] == nil, let t = Self.averageRGB(i) { bands[url] = Self.bandColor(t); averages[url] = t }
        #else
        cache.setObject(i, forKey: url as NSURL)
        #endif
    }
    // Pictures with nothing in them, like a white logo flattened onto white: known as soon as the picture is, so a
    // banner never draws the blank first.
    private var flats: Set<URL> = []
    func isFlat(_ url: URL?) -> Bool { url.map { flats.contains($0) } ?? false }
    // The tiny versions the backdrops stretch (the wall's 16 by 16, the pages' 6 by 6), made with the picture.
    private var smalls: [URL: [Int: TVImage]] = [:]
    func small(_ url: URL, _ side: Int) -> TVImage? { smalls[url]?[side] }
    // In memory with its tiny versions, so a view that shows it draws it whole in its first frame (the Remote's picture
    // and its blur, the wall).
    func ready(_ url: URL) -> Bool { cached(url) != nil && smalls[url]?[16] != nil }
    // Fetched (or read from disk) and its tiny versions made, off the main thread: what the model's turn waits on before
    // a new picture is shown (gate A on r9, A). A picture read from disk had no tiny versions, so the Remote's blur behind
    // a poster was missing for its first frames: a dark grey slab with the poster at its right (r9, 40.845 s).
    func prepare(_ url: URL) async {
        guard let i = await load(url), smalls[url]?[16] == nil else { return }
        async let six = Self.shrunk(i, 6)
        async let sixteen = Self.shrunk(i, 16)
        // Its band with them, so it is known whenever the picture is ready (averageRGB).
        async let tone = Self.measured(i)
        let (a, b, t) = await (six, sixteen, tone)
        if bands[url] == nil, let t { bands[url] = Self.bandColor(t); averages[url] = t }
        var s = smalls[url] ?? [:]
        if s[6] == nil { s[6] = a }
        if s[16] == nil { s[16] = b }
        smalls[url] = s
    }
    // Everything a picture needs is done off the main thread, as it arrives: decoded straight to a size no screen here
    // shows bigger (1400 px, the Remote's picture open at 3x), its tiny versions drawn, and a banner checked for blank.
    // Before, full-size art was kept and shrunk or checked on the main thread while a page waited.
    struct Ready: @unchecked Sendable { let image: TVImage; let six: TVImage?; let sixteen: TVImage?; let flat: Bool; var tone: (Double, Double, Double)? = nil }
    func load(_ url: URL) async -> TVImage? {
        if let i = cached(url) { return i }
        // A banner kept on disk: read and decoded off the main thread, before going to the network.
        if let file = Self.bannerFile(url) {
            let kept = await Task.detached(priority: .userInitiated) { () -> (TVImage, Bool)? in
                guard let d = try? Data(contentsOf: file), let i = Self.decode(d, maxPixels: 1400) else { return nil }
                return (i, FileManager.default.fileExists(atPath: file.path + ".flat"))
            }.value
            if let k = kept {
                // Read meanwhile by the launch's warm(), and maybe on screen already: that copy stays, never a second one
                // swapped in for it (the Remote's tiles dipped to half and came back, gate A on r20, blocker 3).
                if let had = cached(url) { return had }
                cache.setObject(k.0, forKey: url as NSURL)
                if k.1 { flats.insert(url) }
                return k.0
            }
        }
        if let t = fetching[url] { return await t.value }
        let icon = url.path.hasSuffix("/icon")
        let job = Task.detached(priority: .utility) { () -> Ready? in
            // Tried three times: one failed fetch left a cover waiting, its light running, for good (r29: open Watch).
            var got: Data?, gone = false
            let began = Date()
            for wait in [0.0, 0.6, 1.8] {
                if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
                do {
                    // A cover's address is that cover for good; what the Mac itself draws may change under one address.
                    let (d, resp) = try await Self.session.data(for: URLRequest(url: url, cachePolicy: url.path.contains("/api/") ? .useProtocolCachePolicy : .returnCacheDataElseLoad))
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    if code == 200 { got = d; break }
                    // Not there at all: asking again won't bring it.
                    if code == 404 { gone = true; break }
                    if !icon { ImageStore.log?("picture fetch \(url.lastPathComponent) answered \(code)") }
                } catch {
                    // In the build's logs: a poster that took seconds to come (gate brief r12, A: 2.5 s on the cold open).
                    if !icon { ImageStore.log?("picture fetch \(url.lastPathComponent) failed: \(error.localizedDescription)") }
                }
            }
            if !icon, let log = ImageStore.log { log(String(format: "picture fetched %@ in %.0f ms", url.lastPathComponent, Date().timeIntervalSince(began) * 1000)) }
            if gone { await WidePicture.shared.missing(url) }
            guard let d = got, let i = Self.decode(d, maxPixels: 1400) else { return nil }
            if let file = Self.bannerFile(url) { try? d.write(to: file, options: .atomic) }
            #if canImport(UIKit)
            // The same renderer the pages used before, at the screen's own scale, so the stretched blur looks the same.
            func shrink(_ side: Int) -> TVImage {
                let small = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in i.draw(in: CGRect(x: 0, y: 0, width: side, height: side)) }
                return side == 6 ? ImageStore.wallCopy(small) : ImageStore.behindCopy(small)
            }
            // A picture's band with it (never an app's banner, which no wall shows), so it is known whenever the picture is
            // ready (averageRGB).
            return Ready(image: i, six: shrink(6), sixteen: shrink(16), flat: icon && flatPicture(i), tone: icon ? nil : ImageStore.averageRGB(i))
            #else
            return Ready(image: i, six: i, sixteen: i, flat: false)
            #endif
        }
        let t = Task { await job.value?.image }
        fetching[url] = t
        let r = await job.value
        fetching[url] = nil
        guard let r else { return nil }
        // Only the apps' banners are ever blank like that, and checking every poster would cost scrolling.
        if r.flat {
            flats.insert(url)
            if let file = Self.bannerFile(url) { FileManager.default.createFile(atPath: file.path + ".flat", contents: Data()) }
        }
        if bands[url] == nil, let t = r.tone { bands[url] = Self.bandColor(t); averages[url] = t }
        var s: [Int: TVImage] = [:]; s[6] = r.six; s[16] = r.sixteen
        if smalls.count > 400 { smalls.removeAll(keepingCapacity: true) }
        smalls[url] = s
        #if canImport(UIKit)
        let scale = r.image.scale
        #else
        let scale: CGFloat = 1
        #endif
        if let had = cached(url) { return had }
        cache.setObject(r.image, forKey: url as NSURL, cost: Int(r.image.size.width * r.image.size.height * scale * scale) * 4)
        return r.image
    }
    // Pictures on a session of their own: on the shared one they queued behind the app's long requests to the same Mac
    // (a start followed line by line, status), and a row of covers could sit waiting (r29: open Watch, grey for 7 s).
    nonisolated static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.httpMaximumConnectionsPerHost = 8
        c.timeoutIntervalForRequest = 15
        // Covers and stills seen before are kept on the phone: a page opened again draws them with no network at all.
        c.urlCache = URLCache(memoryCapacity: 4 << 20, diskCapacity: 200 << 20, directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("tv-pictures", isDirectory: true))
        return URLSession(configuration: c)
    }()
    // Its average (averageRGB), off the main thread.
    nonisolated static func measured(_ i: TVImage) async -> (Double, Double, Double)? {
        struct Box: @unchecked Sendable { let i: TVImage }
        struct Out: @unchecked Sendable { let v: (Double, Double, Double)? }
        let box = Box(i: i)
        return await Task.detached(priority: .userInitiated) { Out(v: ImageStore.averageRGB(box.i)) }.value.v
    }
    // A picture shrunk to a few pixels a side, off the main thread, for a soft background with no live blur.
    nonisolated static func shrunk(_ i: TVImage, _ side: Int) async -> TVImage? {
        #if canImport(UIKit)
        struct Box: @unchecked Sendable { let i: TVImage }
        let box = Box(i: i)
        return await Task.detached(priority: .userInitiated) { () -> Box in
            let small = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in box.i.draw(in: CGRect(x: 0, y: 0, width: side, height: side)) }
            return Box(i: side == 6 ? ImageStore.wallCopy(small) : ImageStore.behindCopy(small))
        }.value.i
        #else
        return i
        #endif
    }
    // Decoded at no more than `maxPixels` on its longer side, and ready to draw, so the first frame that shows it doesn't
    // decode it on the main thread.
    nonisolated static func decode(_ d: Data, maxPixels: Int) -> TVImage? {
        #if canImport(UIKit)
        guard let src = CGImageSourceCreateWithData(d as CFData, nil) else { return TVImage(data: d) }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: maxPixels]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return TVImage(data: d) }
        // And redrawn here into the screen's own pixel format, so the first frame that shows it hands the bitmap to the
        // screen as it is: decoded but in the file's own format and colour space, a picture shown for the first time was
        // converted on the main thread as the turn that brought it landed, a 206-263 ms frame 0.2 s into every turn to a
        // picture not seen before, 4 of 4, and none for pictures already shown (gate B on r18, B4: remote-cycle folded
        // "10.192 late frame 263 ms", upright "11.075 ... 241 ms"). The turn waits for this (ImageStore.ready).
        let image = TVImage(cgImage: cg)
        return image.preparingForDisplay() ?? image
        #else
        return TVImage(data: d)
        #endif
    }
}

// Whether a picture shows nothing: its brightness hardly varies across a 16 by 16 grid. See-through parts count as the
// black a wide banner sits on. A real logo, however plain, varies by far more than 4 %.
func flatPicture(_ image: TVImage) -> Bool {
    #if canImport(UIKit)
    guard let cg = image.cgImage else { return false }
    let side = 16
    var px = [UInt8](repeating: 0, count: side * side * 4)
    let drawn: Bool = px.withUnsafeMutableBytes { raw in
        guard let c = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        c.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: side, height: side))
        c.interpolationQuality = .medium
        c.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        return true
    }
    guard drawn else { return false }
    var sum = 0.0, squares = 0.0
    for i in stride(from: 0, to: px.count, by: 4) {
        let l = (0.2126 * Double(px[i]) + 0.7152 * Double(px[i + 1]) + 0.0722 * Double(px[i + 2])) / 255
        sum += l; squares += l * l
    }
    let n = Double(side * side), mean = sum / n
    return (squares / n - mean * mean).squareRoot() < 0.04
    #else
    return false
    #endif
}
struct Art<Content: View, Placeholder: View>: View {
    let url: URL?
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: () -> Placeholder
    @State private var loaded: TVImage?
    @State private var fading = false
    var body: some View {
        // The stand-in stays underneath, never faded away, and only the art fades in over it: a stand-in fading out as
        // the art fades in showed the page behind for a few frames.
        let shown = ImageStore.shared.cached(url) ?? loaded
        ZStack {
            if shown == nil || fading { placeholder() }
            if let i = shown { content(Image(tv: i)).transition(.opacity) }
        }
        // Art that arrives after the first frame fades in over its stand-in, which goes only once the fade is done; art
        // already kept is there from the start.
        .task(id: url) {
            guard let url else { return }
            // Kept already, maybe only since this body was drawn: the launch's warm() fills the store off the main thread
            // and the store isn't watched, so a tile drawn a moment before stayed on its stand-in for good (Richard,
            // 11-29: the Remote's six app tiles blank). Take it as is, no fade.
            if let kept = ImageStore.shared.cached(url) { if loaded == nil { loaded = kept }; return }
            let i = await ImageStore.shared.load(url)
            // Art already up (this view's own, or the store's copy it was drawn from meanwhile) is never faded in again over
            // its stand-in: the stand-in came back under it and the tiles dipped to half strength and back with nothing
            // touched (gate A on r20, blocker 3: remote-cycle flat 12.835-13.002 s).
            if loaded != nil { loaded = i; return }
            fading = true
            withAnimation(.easeOut(duration: 0.25)) { loaded = i }
            try? await Task.sleep(nanoseconds: 300_000_000)
            fading = false
        }
    }
}

// The soft wall behind the rows: art really shrunk to a few pixels, then stretched. Cheap, with no live blur.
struct Wall: View {
    let art: String?
    @State private var small: TVImage?
    var body: some View {
        ZStack {
            Color.black
            if let small {
                Color.clear
                    .overlay { Image(tv: small).resizable().interpolation(.high).scaledToFill().opacity(0.55) }
                    .clipped().transition(.opacity)
            }
            LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.26), value: small)
        .task(id: art) {
            guard let art, let u = URL(string: art) else { small = nil; return }
            await ImageStore.shared.prepare(u)
            small = ImageStore.shared.small(u, 16)
        }
    }
}


// When something on screen last started to move (a change of what's on, a panel or Up next opening or closing), so work
// that freezes the main thread for a moment (the Settings pages' prewarm) waits for the screen to sit still first: run
// during the first seconds, it made the cold turn and the upright episodes panel step at 80-117 ms (gate A on r14, A cold
// opens and E: "tv settings / tv manage prewarmed 142-312 ms", late frames of 205-584 ms).
// Counted in frames drawn, not by the wall clock: a frame that comes late adds at most 50 ms, so a main thread stuck for a
// second counts as 50 ms of stillness, not a second of a screen that was never drawn. By the clock, the first reading's turn
// was still being drawn when the prewarm ran on it, after a 1.4 s launch stall (gate A on r18, prewarm; remote-cycle upright
// log 8.44-8.81). The frame clock runs only until the screen has been still long enough for anyone asking (5 s).
@MainActor enum Stillness {
    private(set) static var last = Date()
    private static var counted: TimeInterval = 0
    static func moved() { last = Date(); counted = 0; FrameClock.run() }
    static var stillFor: TimeInterval { FrameClock.run(); return counted }
    #if canImport(UIKit)
    @MainActor private final class FrameClock: NSObject {
        static var shared: FrameClock?
        private var link: CADisplayLink?
        private var previous: CFTimeInterval = 0
        static func run() {
            if shared == nil { shared = FrameClock() }
            shared?.start()
        }
        func start() {
            guard link == nil, Stillness.counted < 5 else { return }
            previous = 0
            let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
            l.add(to: .main, forMode: .common)
            link = l
        }
        @objc func tick(_ l: CADisplayLink) {
            if previous > 0 { Stillness.counted += min(max(l.timestamp - previous, 0), 0.05) }
            previous = l.timestamp
            if Stillness.counted >= 5 { l.invalidate(); link = nil }
        }
    }
    #else
    @MainActor private enum FrameClock { static func run() { Stillness.counted = Date().timeIntervalSince(Stillness.last) } }
    #endif
}

// A moment in which no settled fade runs: the first reading after opening is applied as it is.
@MainActor enum SettleQuiet {
    static var until = Date.distantPast
    static func now() { until = Date().addingTimeInterval(0.15) }
    static var quiet: Bool { Date() < until }
}

// Whether the tab a view is on is the one in front (RootView sets it on each tab under the rail).
private struct TabInFrontKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues { var tabInFront: Bool { get { self[TabInFrontKey.self] } set { self[TabInFrontKey.self] = newValue } } }

// A fade for a change that comes from data (the TV's status, rows arriving), only once the view has been on screen a
// moment. SwiftUI defers a tab's or a covered page's updates until it is shown again, so a change that landed while he
// was elsewhere animated in the tab switch or the pop itself (the row fading in, the pad resizing, the stack crossfading
// as the page arrived); and a page's own load arriving mid-push animated its layout during the slide. Arriving, a page
// is simply there, as Ambience already is; from 0.4 s on (past a push or a tab change) every change fades as before.
struct SettledAnimation<V: Equatable>: ViewModifier {
    let animation: Animation
    let value: V
    // Fades in the first reading after opening too (SettleQuiet): the Remote's picture, which goes from the one kept from
    // last time to what's on by one fade, never a cut (gate brief r11, A: folded cold open 10.707 -> 10.782 s).
    var evenQuiet = false
    // A tab left is kept under the rail rather than taken down, so leaving it counts as going: back, it's simply there.
    @Environment(\.tabInFront) private var front
    @State private var settled = false
    func body(content: Content) -> some View {
        content
            .animation(settled && (evenQuiet || !SettleQuiet.quiet) ? animation : nil, value: value)
            // The Remote's picture and its words (evenQuiet) settle after 0.1 s: a tab's deferred updates land in the frame it
            // comes back, and the first fresh reading of a cold open can land 0.3 s after the first frame, which at 0.4 s
            // changed the kept picture by a cut (gate brief r12, A: folded cold open).
            .task(id: front) { guard front else { settled = false; return }; try? await Task.sleep(nanoseconds: evenQuiet ? 100_000_000 : 400_000_000); if !Task.isCancelled { settled = true } }
            .onDisappear { settled = false }
    }
}
extension View {
    func settledAnimation<V: Equatable>(_ animation: Animation, value: V, evenQuiet: Bool = false) -> some View { modifier(SettledAnimation(animation: animation, value: value, evenQuiet: evenQuiet)) }
}
