import SwiftUI
import CoreGraphics
#if canImport(UIKit)
import UIKit
import LinkPresentation
import Photos
import UniformTypeIdentifiers
#endif

// Sharing a chart. Two keys, each beside what it shares and each one press: the ranked chart of the stretch and kind he is on ("share"
// after "report"), and its collage in the size chosen (on the collage's own heading line).
// The picture is made at the press, off the main thread, and never before: until 12-31 the collage was drawn at 2,000 px after every
// stretch landed on and every kind chosen, for a key only open flat had.
// The key answers in the frame of the touch and stays pressed until the system's sheet is up; past 0.3 s the running dots stand across
// the top; a second press does nothing; a picture that fails, or isn't made in 5 s, turns the word to "retry" for 6 s.
@MainActor @Observable final class ChartShare {
    static let chart = ChartShare("chart"), collage = ChartShare("collage")
    // The keys there are, for the sheet to hang by after the page was laid out again (ShareSheet.Hung).
    @ObservationIgnored let keys = NSHashTable<FrameBox>.weakObjects()
    enum Phase { case idle, working, failed }
    private(set) var phase = Phase.idle
    private(set) var slow = false
    let name: String
    @ObservationIgnored private var turn = 0
    // The picture is there and the system has been asked for its sheet: the first one takes the system a moment (run 283: 5 s on a cold
    // machine), and that is no failure to make a picture.
    @ObservationIgnored private var made = false
    init(_ name: String) { self.name = name }

    struct Made: Sendable { let file: URL; let title: String }
    func press(from box: FrameBox, _ make: @escaping @Sendable () async -> Made?) {
        #if canImport(UIKit)
        guard Self.chart.phase != .working, Self.collage.phase != .working, ShareSheet.free else { return }
        turn += 1
        let me = turn, began = CACurrentMediaTime()
        phase = .working; made = false
        LaunchLog.mark("share \(name) pressed")
        Task { try? await Task.sleep(nanoseconds: 300_000_000); if turn == me, phase == .working { slow = true } }
        Task { try? await Task.sleep(nanoseconds: 5_000_000_000); if turn == me, phase == .working, !made { fail("not made in 5 s") } }
        Task {
            let picture = await Task.detached(priority: .userInitiated) { await make() }.value
            // (Given up on meanwhile: a sheet never opens by itself over what he has gone on to.)
            guard turn == me, phase == .working else { return }
            guard let picture else { fail("no picture"); return }
            made = true
            LaunchLog.mark(String(format: "share %@ made in %.0f ms, %d bytes", name, (CACurrentMediaTime() - began) * 1000,
                                  (try? FileManager.default.attributesOfItem(atPath: picture.file.path)[.size] as? Int) ?? 0))
            // Up: the key is let go, the dots go.
            let up = ShareSheet.show(picture, from: box, or: keys) { [weak self] in
                guard let self, self.turn == me else { return }
                self.phase = .idle; self.slow = false
                LaunchLog.mark(String(format: "share %@ sheet up at %.0f ms", self.name, (CACurrentMediaTime() - began) * 1000))
            }
            if !up { fail("no window to show it in"); return }
            // (A sheet the system never says is up doesn't keep the key.)
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            if turn == me, phase == .working { phase = .idle; slow = false; LaunchLog.mark("share \(name): no word of the sheet in 15 s") }
        }
        #endif
    }
    private func fail(_ why: String) {
        turn += 1
        let me = turn
        phase = .failed; slow = false
        LaunchLog.mark("share \(name) failed: \(why)")
        Task { try? await Task.sleep(nanoseconds: 6_000_000_000); if turn == me, phase == .failed { phase = .idle } }
    }
}

// The dots of a share that takes a moment, across the top of the page as a refresh's are (RefreshDots, LFMLove.swift).
struct ShareDots: View {
    var body: some View {
        // At the display's very top edge: under the safe area they ran through the tops of the pivot's names.
        VStack(spacing: 0) {
            if ChartShare.chart.slow || ChartShare.collage.slow {
                WPDots(wait: 0).padding(.top, 4)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.linear(duration: DotsFade.hidden))))
            }
            Spacer(minLength: 0)
        }
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
    }
}

// The key's look: Windows Phone's pressed button (white ground, dark word) from the touch until the sheet is up. The box keeps its
// width whichever word is in it.
private struct ShareWord: View {
    let share: ChartShare
    let height: CGFloat
    let side: CGFloat
    let box: FrameBox
    let ready: Bool
    let press: () -> Void
    var body: some View {
        Button(action: press) {
            // (The style draws the word: it changes with the press.)
            Text("share")
        }
        .buttonStyle(Look(phase: share.phase, height: height, side: height < 44 ? 12 : side, ready: ready))
        .background(FrameProbe(box: box).allowsHitTesting(false).accessibilityHidden(true))
        .onAppear { share.keys.add(box) }
        .accessibilityLabel(share.phase == .failed ? "Share, try again" : share.phase == .working ? "Share, getting the picture ready" : "Share")
    }
    private struct Look: ButtonStyle {
        let phase: ChartShare.Phase
        let height: CGFloat
        let side: CGFloat
        let ready: Bool
        func makeBody(configuration c: Configuration) -> some View { LookBody(look: self, pressed: c.isPressed) }
    }
    private struct LookBody: View {
        let look: Look
        let pressed: Bool
        // The finger on it, told by its own recogniser: in a scroll the button's own pressed state comes late, and at a quick tap not
        // before the lift (TiltBody). A pan lets it go at once.
        @State private var touching = false
        var body: some View {
            let phase = look.phase, height = look.height
            let down = (pressed || touching) && look.ready || phase == .working
            ZStack {
                Text("share").opacity(phase == .failed ? 0 : 1)
                Text("retry").foregroundStyle(down ? AnyShapeStyle(.black) : AnyShapeStyle(Z.magenta.mix(with: .white, by: 0.3))).opacity(phase == .failed ? 1 : 0)
            }
            .font(RowWord.font(height)).foregroundStyle(down ? .black : look.ready ? .white : S.soft).lineLimit(1).fixedSize()
            .padding(.horizontal, look.side).frame(height: height)
            .background(.white.opacity(down ? 1 : 0))
            .wpButton()
            .padding(.vertical, max(0, (44 - height) / 2)).contentShape(Rectangle()).padding(.vertical, min(0, (height - 44) / 2))
            .transaction { $0.animation = nil }
            #if canImport(UIKit)
            .gesture(TouchDown(down: { _ in touching = true }, moved: { touching = false }, up: { touching = false }))
            #endif
        }
    }
}

// "share" after "report": the ranked chart. Hidden on "world" as "report" is; with no rows, dimmed.
// Whether there are rows is told to it (`some`), never read here: it stands in a ViewThatFits, and once in eleven launches (run 283,
// share-fails) a key that had read "not counted yet" there was never told that the chart had come, and stayed dead.
// What is shared is read at the press. A chart still being counted is waited for, as its picture is.
struct ChartShareKey: View {
    var world = false
    var some = true
    var height: CGFloat = 48
    var side: CGFloat = 24
    @State private var box = FrameBox()
    var body: some View {
        ShareWord(share: .chart, height: height, side: side, box: box, ready: some) {
            let m = ChartsModel.shared, p = m.period, kind = m.kind, stretch = p.name
            guard !m.known(empty: p, kind) else { return }
            #if canImport(UIKit)
            ChartShare.chart.press(from: box) {
                guard let hit = await m.counted(p, kind), !hit.entries.isEmpty else { return nil }
                return await SharePicture.ranked(await SharePosed.rows(Array(hit.entries.prefix(10))), hit.summary, kind: kind, stretch: stretch)
            }
            #endif
        }
        .modifier(FilmAim(name: "share-chart"))
        .opacity(world ? 0 : 1).allowsHitTesting(!world).accessibilityHidden(world)
    }
}
// (-shareRows N, -shareLong YES: the films' picture of fewer rows, or of names too long for a line. Nothing on his phone sets them.)
@MainActor private enum SharePosed {
    static func rows(_ e: [Entry]) -> [Entry] {
        guard LaunchLog.on else { return e }
        let n = UserDefaults.standard.integer(forKey: "shareRows"), long = UserDefaults.standard.bool(forKey: "shareLong")
        return (n > 0 ? Array(e.prefix(n)) : e).enumerated().map { i, x in
            !long || i % 2 == 1 ? x : Entry(kind: x.kind, artist: x.artist + " and the Orchestra of the Northern Lighthouses", album: x.album + (i == 0 ? ", Remastered" : " (The Complete Recordings, Remastered Anniversary Edition)"),
                                            track: x.track, plays: i == 0 ? 123_456 : x.plays, image: x.image, rank: x.rank)
        }
    }
}
// The collage's own.
struct CollageShareKey: View {
    let p: Period
    @State private var box = FrameBox()
    private var m: ChartsModel { ChartsModel.shared }
    var body: some View {
        ShareWord(share: .collage, height: 34, side: 12, box: box, ready: true) {
            let face = m.face(p)
            guard let hit = m.kept(p, face.kind).hit, !hit.cells.isEmpty else { return }
            let n = min(CollagePick.size(hit, face.size), max(3, Int(Double(hit.cells.count).squareRoot())))
            let cells = Array(hit.cells.prefix(n * n)), kind = face.kind, stretch = p.name
            #if canImport(UIKit)
            ChartShare.collage.press(from: box) { await SharePicture.collage(cells, n, kind: kind, stretch: stretch) }
            #endif
        }
        .modifier(CollageAim(face: m.face(p)))
    }
}
private struct CollageAim: ViewModifier {
    let face: StretchFace
    func body(content: Content) -> some View {
        if LaunchLog.on { content.modifier(FilmAim(name: face.front ? "share-collage" : "")) } else { content }
    }
}

#if canImport(UIKit)
// The pictures, as files other apps take: made off the main thread, one of each kept, in a folder of their own.
enum SharePicture {
    // (-shareSlow N, -shareFail N: the films' picture that takes N seconds, or doesn't come the first N times. Nothing on his phone sets them.)
    private static let slow = LaunchLog.on ? UserDefaults.standard.double(forKey: "shareSlow") : 0
    @MainActor private static var fails = LaunchLog.on ? UserDefaults.standard.integer(forKey: "shareFail") : 0

    // The sheet's name line, "Top albums · 7 days", and the file's.
    private static func title(_ k: Kind, _ stretch: String) -> String { "Top \(k.noun) · \(stretch)" }
    private static func keep(_ data: Data, _ name: String, _ type: String) -> URL? {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("share", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // The one before goes a while after it was made: an app it was handed to may still be reading it.
        for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            let at = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if Date().timeIntervalSince(at) > 3600 { try? FileManager.default.removeItem(at: f) }
        }
        let clean = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let url = dir.appendingPathComponent(clean + "." + type)
        do { try data.write(to: url, options: .atomic); return url } catch { return nil }
    }
    @MainActor private static func posed() async -> Bool {
        if slow > 0 { try? await Task.sleep(nanoseconds: UInt64(slow * 1_000_000_000)) }
        if fails > 0 { fails -= 1; return false }
        return true
    }
    // The covers, those that haven't come waited for two seconds together and no longer.
    private static func covers(_ refs: [ArtRef], px: Int, wait: Double) async -> [CGImage?] {
        let got = Covers(refs.count)
        let work = Task {
            await withTaskGroup(of: Void.self) { g in
                for (i, r) in refs.enumerated() { g.addTask { if let c = await ArtStore.shared.image(r, px: px) { got.put(i, c) } } }
            }
            got.done()
        }
        let until = Date().addingTimeInterval(wait)
        while !got.whole, Date() < until { try? await Task.sleep(nanoseconds: 15_000_000) }
        work.cancel()
        return got.all
    }
    private final class Covers: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [CGImage?]
        private var ended = false
        init(_ n: Int) { kept = Array(repeating: nil, count: n) }
        func put(_ i: Int, _ c: CGImage) { lock.withLock { kept[i] = c } }
        func done() { lock.withLock { ended = true } }
        var whole: Bool { lock.withLock { ended } }
        var all: [CGImage?] { lock.withLock { kept } }
    }
    private static func plain(_ e: Entry) -> UIColor { let c = Palette.from(name: e.artist + e.album).vivid; return UIColor(red: c.r, green: c.g, blue: c.b, alpha: 1) }

    // MARK: The ranked chart, 360 pt wide at three pixels a point: the app's name small, "top albums" large, the stretch, the first ten with
    // their covers, plays and bars, and the stretch's two figures at the foot. Its measures are the designer's (12-31).
    static func ranked(_ rows: [Entry], _ sum: ChartSummary?, kind: Kind, stretch: String) async -> ChartShare.Made? {
        guard await posed(), !rows.isEmpty else { return nil }
        let art = await covers(rows.map(\.art), px: 156, wait: 2)
        let W: CGFloat = 360, side: CGFloat = 20, first: CGFloat = 118, row: CGFloat = 32
        let foot = 11 as CGFloat
        let size = CGSize(width: W, height: 170 + row * CGFloat(rows.count))
        let white = UIColor.white, soft = UIColor(white: 1, alpha: 0.6)
        func line(_ s: String, _ font: UIFont, _ c: UIColor) -> NSAttributedString { NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: c]) }
        let light = UIFont(name: Z.lower(), size: 40) ?? Z.uiFont(40, weight: -0.4)
        let f = UIGraphicsImageRendererFormat(); f.scale = 3; f.opaque = true; f.preferredRange = .standard
        let data = UIGraphicsImageRenderer(size: size, format: f).pngData { ctx in
            let g = ctx.cgContext
            UIColor(red: 16 / 255, green: 16 / 255, blue: 16 / 255, alpha: 1).setFill(); g.fill(CGRect(origin: .zero, size: size))
            g.interpolationQuality = .high
            // (Headed as Start is: its title's word, white, lowercase.)
            line("last.fm", Z.uiFont(13, weight: 0), white).draw(at: CGPoint(x: side, y: 22))
            // (A light face's own side bearing at 40 pt: its first stroke stands on the margin.)
            line("top \(kind.noun)", light, white).draw(at: CGPoint(x: side - 2, y: 32))
            cut(stretch.lowercased(), 20, 20, soft, W - side * 2).draw(at: CGPoint(x: side, y: 81))
            let most = CGFloat(max(rows.map(\.plays).max() ?? 1, 1))
            let nameX = side + 22 + 8 + 26 + 10
            for (i, e) in rows.enumerated() {
                let y = first + row * CGFloat(i)
                let rank = line("\(i + 1)", Z.uiFont(15, weight: -0.4), soft), rs = rank.size()
                let mid = y + 14
                rank.draw(at: CGPoint(x: side + 22 - rs.width, y: mid - rs.height / 2))
                let cover = CGRect(x: side + 30, y: y + 1, width: 26, height: 26)
                if let c = art[i] {
                    // Filled, as the app's covers are: a picture that isn't square is cut to one, never pressed into it.
                    g.saveGState(); g.clip(to: cover)
                    let k = max(cover.width / CGFloat(c.width), cover.height / CGFloat(c.height)), w = CGFloat(c.width) * k, h = CGFloat(c.height) * k
                    UIImage(cgImage: c).draw(in: CGRect(x: cover.midX - w / 2, y: cover.midY - h / 2, width: w, height: h))
                    g.restoreGState()
                } else { plain(e).setFill(); g.fill(cover) }
                let plays = line(number(e.plays), Z.uiFont(13, weight: 0), white), ps = plays.size()
                plays.draw(at: CGPoint(x: W - side - ps.width, y: mid - ps.height / 2))
                let room = W - side - ps.width - 10 - nameX
                let name = cut(e.title, 14, 12, white, room), ns = name.size()
                if kind == .artists { name.draw(at: CGPoint(x: nameX, y: mid - 1 - ns.height / 2)) }
                else {
                    let by = cut(e.artist, 10, 10, soft, room), bs = by.size()
                    let close = 1.5 as CGFloat, top = mid - 1 - (ns.height + bs.height - close) / 2
                    name.draw(at: CGPoint(x: nameX, y: top)); by.draw(at: CGPoint(x: nameX, y: top + ns.height - close))
                }
                let tint = ArtStore.shared.palette(e.art)?.vivid ?? Palette.from(name: e.artist + e.album).vivid
                UIColor(red: tint.r, green: tint.g, blue: tint.b, alpha: 1).setFill()
                g.fill(CGRect(x: nameX, y: y + 28, width: max(2, (W - side - nameX) * CGFloat(e.plays) / most), height: 2))
            }
            if let sum {
                let hours = sum.secs.map { " · " + duration($0) } ?? ""
                line("\(number(sum.plays)) \(sum.plays == 1 ? "play" : "plays")" + hours, Z.uiFont(foot, weight: 0), soft)
                    .draw(at: CGPoint(x: side, y: first + row * CGFloat(rows.count) + 14))
            }
        }
        let t = title(kind, stretch)
        return keep(data, t, "png").map { ChartShare.Made(file: $0, title: t) }
    }
    // One line that fits: a step smaller where it must, and no further than `least`; past that its end is let go for "…".
    private static func cut(_ s: String, _ size: CGFloat, _ least: CGFloat, _ colour: UIColor, _ room: CGFloat) -> NSAttributedString {
        func at(_ t: String, _ z: CGFloat) -> NSAttributedString { NSAttributedString(string: t, attributes: [.font: Z.uiFont(z, weight: 0), .foregroundColor: colour]) }
        var z = size
        while z >= least { let a = at(s, z); if a.size().width <= room { return a }; z -= 0.5 }
        var lo = 0, hi = s.count
        while lo < hi { let mid = (lo + hi + 1) / 2; if at(trimmed(s, mid), least).size().width <= room { lo = mid } else { hi = mid - 1 } }
        return at(trimmed(s, lo), least)
    }
    private static func trimmed(_ s: String, _ n: Int) -> String { String(s.prefix(n)).trimmingCharacters(in: .whitespaces) + "…" }

    // MARK: The collage: the covers edge to edge, 2,000 px, no words.
    static func collage(_ cells: [Entry], _ n: Int, kind: Kind, stretch: String) async -> ChartShare.Made? {
        guard await posed(), !cells.isEmpty, n > 0 else { return nil }
        let side = 2000, art = await covers(cells.map(\.art), px: 700, wait: 2)
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true; f.preferredRange = .standard
        // (Its edges on whole pixels, the last of a row to the very edge: at 6 and 7 across a cell is not a whole number of them.)
        func edge(_ i: Int) -> CGFloat { CGFloat(i * side / n) }
        let data = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: f).jpegData(withCompressionQuality: 0.92) { ctx in
            let g = ctx.cgContext
            UIColor(red: 0.035, green: 0.035, blue: 0.045, alpha: 1).setFill(); g.fill(CGRect(x: 0, y: 0, width: side, height: side))
            g.interpolationQuality = .high
            for (i, e) in cells.enumerated() {
                let r = CGRect(x: edge(i % n), y: edge(i / n), width: edge(i % n + 1) - edge(i % n), height: edge(i / n + 1) - edge(i / n))
                guard let c = art[i] else { plain(e).setFill(); g.fill(r); continue }
                g.saveGState(); g.clip(to: r)
                let k = max(r.width / CGFloat(c.width), r.height / CGFloat(c.height)), w = CGFloat(c.width) * k, h = CGFloat(c.height) * k
                UIImage(cgImage: c).draw(in: CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h))
                g.restoreGState()
            }
        }
        let t = title(kind, stretch)
        return keep(data, "Collage · " + t, "jpg").map { ChartShare.Made(file: $0, title: t) }
    }
}

// The system's share sheet, over whatever is in front, with the picture as a file: every app that takes a picture takes it, and "Save
// Image" is among its actions.
@MainActor enum ShareSheet {
    private static weak var up: UIActivityViewController?
    private static var hung: Hung?
    // Where the sheet hangs: at the key it was asked from, or at the same key of the page as it was laid out again, or in the middle.
    private final class Hung: NSObject, UIPopoverPresentationControllerDelegate {
        weak var over: UIView?
        weak var sheet: UIActivityViewController?
        let box: FrameBox, keys: NSHashTable<FrameBox>
        private var task: Task<Void, Never>?
        // Where it was last hung (the popover's own sourceRect doesn't read back as it was set).
        private var last = CGRect.zero
        init(over: UIView, by box: FrameBox, or keys: NSHashTable<FrameBox>, sheet: UIActivityViewController) { self.over = over; self.box = box; self.keys = keys; self.sheet = sheet }
        private func key() -> CGRect? {
            guard let over, let win = over.window else { return nil }
            for b in [box] + keys.allObjects {
                guard let v = b.view, v.window === win else { continue }
                let r = v.convert(v.bounds, to: over)
                if r.width > 10, r.height > 10, over.bounds.contains(CGPoint(x: r.midX, y: r.midY)) { return r }
            }
            return nil
        }
        private var want: CGRect {
            if let k = key() { return k }
            let b = over?.bounds ?? .zero
            return CGRect(x: b.midX, y: b.midY, width: 1, height: 1)
        }
        func place() -> CGRect { last = want; return last }
        var said: String { key().map { "the key, \(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "the middle" }
        func popoverPresentationController(_ p: UIPopoverPresentationController, willRepositionPopoverTo rect: UnsafeMutablePointer<CGRect>, in view: AutoreleasingUnsafeMutablePointer<UIView>) {
            if let over { view.pointee = over }
            rect.pointee = place()
            // The page is laid out for the new shape only when the turn is over (PostureFreeze): hung again once its key is there.
            task?.cancel()
            task = Task { @MainActor [weak self, weak p] in
                for _ in 0..<12 {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    guard !Task.isCancelled, let self, let p, self.sheet?.presentingViewController != nil else { return }
                    let r = self.want
                    if abs(r.midX - self.last.midX) + abs(r.midY - self.last.midY) > 1 { self.last = r; p.sourceRect = r; p.containerView?.setNeedsLayout(); LaunchLog.mark("share sheet hangs again at \(self.said)") }
                }
            }
        }
    }
    private static func front() -> UIViewController? {
        let w = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        var c = w?.rootViewController
        while let n = c?.presentedViewController, !n.isBeingDismissed { c = n }
        return c
    }
    // None up already, and nothing on its way in or out over which UIKit would drop a new one.
    static var free: Bool { up == nil || up?.presentingViewController == nil }
    static func show(_ m: ChartShare.Made, from box: FrameBox, or keys: NSHashTable<FrameBox>, _ shown: @escaping () -> Void) -> Bool {
        guard let c = front(), c.viewIfLoaded?.window != nil else { return false }
        let s = UIActivityViewController(activityItems: [Item(m)], applicationActivities: nil)
        // Where the window is wide the system shows it as a popover, which must know what it stands by (it ends the app that doesn't say).
        // It hangs in the page's own view, which is there as long as the sheet is, at the key's place; never in the key's, which is
        // made anew when the phone is folded or turned under the sheet.
        let h = Hung(over: c.view, by: box, or: keys, sheet: s)
        if let pop = s.popoverPresentationController {
            pop.sourceView = c.view
            pop.sourceRect = h.place()
            pop.delegate = h
            LaunchLog.mark("share sheet hangs at \(h.said)")
        } else { LaunchLog.mark("share sheet: no popover here") }
        hung = h
        s.completionWithItemsHandler = { [weak s] type, done, _, error in
            LaunchLog.mark("share sheet closed: \(type?.rawValue ?? "nothing chosen"), done \(done)\(error == nil ? "" : ", an error")")
            guard type == .saveToCameraRoll else { return }
            let may = PHPhotoLibrary.authorizationStatus(for: .addOnly)
            // (Refused once, iOS doesn't ask again: "Save Image" did nothing and said nothing.)
            let refused = may == .denied || may == .restricted
            guard refused || !done else { return }
            // Said when the sheet has gone down, never under it, and for as long as its words take to read.
            Task { @MainActor in
                for _ in 0..<30 where s?.presentingViewController != nil { try? await Task.sleep(nanoseconds: 100_000_000) }
                PressNote.show(refused ? "The picture wasn’t saved. Allow photos for Rotation in the iPhone’s settings." : "The picture wasn’t saved. Try again.", for: refused ? 7 : 4.5)
            }
        }
        up = s
        c.present(s, animated: true, completion: shown)
        return true
    }
    private final class Item: NSObject, UIActivityItemSource {
        let made: ChartShare.Made
        init(_ m: ChartShare.Made) { made = m }
        private var type: UTType { UTType(filenameExtension: made.file.pathExtension) ?? .image }
        func activityViewControllerPlaceholderItem(_ c: UIActivityViewController) -> Any { made.file }
        func activityViewController(_ c: UIActivityViewController, itemForActivityType t: UIActivity.ActivityType?) -> Any? { made.file }
        func activityViewController(_ c: UIActivityViewController, dataTypeIdentifierForActivityType t: UIActivity.ActivityType?) -> String { type.identifier }
        func activityViewController(_ c: UIActivityViewController, subjectForActivityType t: UIActivity.ActivityType?) -> String { made.title }
        func activityViewControllerLinkMetadata(_ c: UIActivityViewController) -> LPLinkMetadata? {
            let d = LPLinkMetadata(); d.title = made.title
            d.iconProvider = NSItemProvider(contentsOf: made.file)
            return d
        }
    }
}
#endif
