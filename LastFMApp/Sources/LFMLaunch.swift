import SwiftUI
#if canImport(UIKit)
import UIKit
import ImageIO

// Something real on screen in the app's first frame (#32: "never black"). Home's own first frame costs the launch most of its
// time (the views made, their types resolved, the panorama laid out: about a second of main thread on CI, a few hundred ms
// on his phone), and until it was done the screen was the launch screen's black. Now the first frame is Home as he last
// saw it: a picture taken as he leaves, kept one per window size, so the posture he opens in gets its own.
// Home is made under it in the next turn of the main thread and the picture fades (WinJS's crossFade, 167 ms) as soon as
// Home has drawn; its turnstile entrance is left out then, as Home is already there. A size with no picture yet (the first
// launch of a build, a posture never used) opens on Home's own ground alone, made first (PanoramaController, "ground
// first"; open flat, the Windows 8 ground from LaunchGate), and the title and the tiles come in over it: the platforms'
// own order, and never a black screen while they are made.
@MainActor final class LaunchPicture {
    static let shared = LaunchPicture()
    // A picture was shown at this launch: Home comes in whole under it.
    private(set) static var shown = false
    nonisolated private static let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("launch", isDirectory: true)
    // One per window size and per build: a picture of another build's Home (its layout as it then was) would be a first frame
    // that jumps as the real one fades in; the first launch of a new build opens with the entrance instead.
    nonisolated private static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    // And one arrangement of Start: rearranged and then left from a page, or in another posture, the picture still showed the old
    // one, and at the next opening each tile's place turned from whatever had stood there: tiles twice over, others cut in two
    // (run 237, home-now-large-open). A Start with no picture of itself opens with the entrance.
    private static func file(_ s: CGSize) -> URL { dir.appendingPathComponent("\(at(s))\(StartLayout.shared.arrangement(flat: s.width > s.height))-b\(build)\(whole)") }
    nonisolated private static func at(_ s: CGSize) -> String { "\(Int(s.width.rounded()))x\(Int(s.height.rounded()))-" }
    // Only pictures taken whole (HomePictureRule, 12-23) have this in their names: one an older rule kept, by this build or
    // another, is never shown and is let go with the rest.
    nonisolated private static let whole = "-whole.jpg"
    nonisolated private static func decode(_ u: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(u as CFURL, nil), let raw = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return ArtStore.ready(raw)
    }

    // The newest picture decoded while the app starts (it is nearly always the one wanted), off the main thread.
    private final class Box: @unchecked Sendable { var url: URL?; var image: CGImage? }
    nonisolated private static let box = Box()
    nonisolated private static let early = DispatchWorkItem(qos: .userInteractive) {
        let every = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        // Other builds' pictures are let go.
        let all = every.filter { $0.lastPathComponent.hasSuffix("-b\(build)\(whole)") }
        for u in every where !all.contains(u) { try? FileManager.default.removeItem(at: u) }
        func when(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        guard let u = all.max(by: { when($0) < when($1) }) else { return }
        box.image = decode(u); box.url = u
    }
    nonisolated static func preload() { DispatchQueue.global(qos: .userInteractive).async(execute: early) }

    private var kept: (size: CGSize, image: CGImage?)?
    // The picture for this window size, or nil.
    func image(_ size: CGSize) -> CGImage? {
        if let k = kept, k.size == size { return k.image }
        let u = Self.file(size)
        Self.early.wait()
        let img = Self.box.url?.lastPathComponent == u.lastPathComponent ? Self.box.image : Self.decode(u)
        kept = (size, img)
        if img != nil { Self.shown = true }
        return img
    }
    func letGo() { kept = nil; Self.box.image = nil }

    // MARK: Taking it

    // With Home in front and at rest at its start: the panorama on its first section (or the W8 hub at its left), nothing
    // scrolled, not editing, no fold under way. Anywhere else, the last picture stays.
    // Run 185 (both reviews): upright, his main posture, no picture was ever kept ("first frame: no picture yet" on every
    // launch; folded it worked once in 59). It was taken at one moment only, after the app had gone to the back, where the
    // system may refuse to draw, behind eleven conditions that said nothing when one of them refused. Now:
    // - taken as he leaves, while the app is still on the screen (scene inactive), and again in the back only if that failed;
    // - taken once by itself when Home has come to rest in a posture that has no picture yet (the first opening of a build,
    //   the first time in a posture), so the second opening has one however he left;
    // - whatever refuses says so in the launch log ("picture not taken: ...").
    // Run 198, open flat: twelve openings of twelve began on flat coloured tiles with white signs and a black panel. The one
    // picture had been taken at the first look at rest after the first launch, before anything had loaded (nothing was "on its
    // way", as nothing had been asked for yet), and a size that had a picture never got another. Now a picture is taken
    // only of a Home that is whole (HomePictureRule), each launch takes its own once Home rests, and leaving takes it again.
    // Leaving itself is heard from the scene (listen), and says so in the log the moment it is heard: on that film the app was
    // left and neither "kept" nor "not taken" was written, which only a picture still being written when the app was closed,
    // or a change of phase that never came, can do. So the writing now goes ahead of other work too.
    private var tookAt: (file: URL, when: CFTimeInterval)?
    // The sizes this launch has kept a picture for, and the last refusal said (each said once in a row).
    private var done: Set<String> = []
    private var refused = ""
    private static var listening = false
    static var up = false
    static func listen() {
        guard !listening else { return }
        listening = true
        for (n, what) in [(UIScene.willDeactivateNotification, "leaving"), (UIScene.didEnterBackgroundNotification, "in the back")] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: nil) { _ in
                guard Thread.isMainThread else { return }
                MainActor.assumeIsolated { LaunchLog.mark("scene \(what)"); if up { shared.take(what) } }
            }
        }
    }
    // What still keeps Home from being whole, or nil.
    static func lacking() -> String? {
        HomePictureRule.refusal(songKnown: Store.shared.shown != nil, covers: ArtWait.young(HomePictureRule.cover), signs: SignWait.young, sinceCover: ArtWait.sinceLast)
    }
    @discardableResult func take(_ why: String) -> Bool {
        func no(_ what: String) -> Bool {
            let line = "picture not taken (\(why)): \(what)"
            if line != refused { refused = line; LaunchLog.mark(line) }
            return false
        }
        let wins = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).filter { !$0.isHidden && $0.bounds.width > 200 }
        guard let win = wins.first(where: \.isKeyWindow) ?? wins.max(by: { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }) else { return no("no window") }
        // Just taken at this size (leaving: inactive, then the back): once is enough.
        if let t = tookAt, t.file == Self.file(win.bounds.size), CACurrentMediaTime() - t.when < 20 { LaunchLog.mark("picture as just taken (\(why))"); return true }
        guard let nav = TopBar.navigation() else { return no("no navigation") }
        guard nav.viewControllers.count == 1 else { return no("a page is open (\(nav.viewControllers.count) deep)") }
        guard nav.presentedViewController == nil, nav.transitionCoordinator == nil else { return no("a page is on its way") }
        guard let home = nav.topViewController?.view else { return no("no home") }
        if StartLayout.shared.editing { return no("start is being edited") }
        // (Left within a second of arranging: the picture caught a tile part way to its place.)
        if Date().timeIntervalSince(StartLayout.shared.endedAt) < 1 { return no("start's tiles are still coming to their places") }
        if LaunchHandover.up { return no("the last picture is still over it") }
        if PostureStill.shared.isUp { return no("a fold is under way") }
        if HomeSwipe.moving { return no("home is moving") }
        if PushTurn.shared.busy { return no("a page is turning") }
        if PinMenu.shared.open != nil { return no("a menu is open") }
        // The panorama's own section (upright and folded); the Windows 8 hub, wider than tall, is one strip, and whether it
        // is at its left is read from its scroll below (run 185 O4: no picture of it was ever kept).
        if win.bounds.width <= win.bounds.height, HomeRest.page != 0 { return no("home rests on section \(HomeRest.page)") }
        if let s = Self.scrolled(home, win) { return no("scrolled, \(s)") }
        if let l = Self.lacking() { return no(l) }
        let size = win.bounds.size
        let f = UIGraphicsImageRendererFormat(); f.opaque = true; f.scale = win.screen.scale
        let ok = OkBox()
        let img = UIGraphicsImageRenderer(size: size, format: f).image { _ in ok.v = win.drawHierarchy(in: win.bounds, afterScreenUpdates: false) }
        guard ok.v, let cg = img.cgImage else { return no("the system would not draw the window") }
        let file = Self.file(size)
        tookAt = (file, CACurrentMediaTime())
        done.insert(file.lastPathComponent); refused = ""
        LaunchLog.mark("picture taken (\(why)), being kept")
        let task = UIApplication.shared.beginBackgroundTask(withName: "launch picture")
        DispatchQueue.global(qos: .userInitiated).async {
            // A picture that came out black is no picture (the system may refuse to draw once the app is in the back).
            if let p = ArtStore.extract(cg), max(p.average.r, p.average.g, p.average.b) > 0.01, let d = UIImage(cgImage: cg).jpegData(compressionQuality: 0.88) {
                try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
                try? d.write(to: file, options: .atomic)
                // This size's pictures of other arrangements are let go.
                for u in (try? FileManager.default.contentsOfDirectory(at: Self.dir, includingPropertiesForKeys: nil)) ?? []
                where u.lastPathComponent.hasPrefix(Self.at(size)) && u.lastPathComponent != file.lastPathComponent { try? FileManager.default.removeItem(at: u) }
                LaunchLog.mark("picture kept \(Int(size.width))x\(Int(size.height)) \(d.count / 1024) KB (\(why))")
            } else {
                LaunchLog.mark("picture not taken (\(why)): it came out black")
                DispatchQueue.main.async { self.tookAt = nil; self.done.remove(file.lastPathComponent) }
            }
            DispatchQueue.main.async { UIApplication.shared.endBackgroundTask(task) }
        }
        return true
    }
    private final class OkBox { var v = false }
    // The first scroll under the middle left of the screen that is not at its start, named; nil when all are. Each way is
    // looked at only if the scroll can move that way: a list that only scrolls up and down was read as scrolled sideways
    // whenever it had an inset at its left and no offset to match.
    private static func scrolled(_ v: UIView, _ win: UIWindow) -> String? {
        if let s = v as? UIScrollView, !s.isHidden, s.convert(s.bounds, to: win).contains(CGPoint(x: win.bounds.width * 0.3, y: win.bounds.height * 0.75)) {
            let o = s.contentOffset, i = s.adjustedContentInset
            let tall = s.contentSize.height + i.top + i.bottom > s.bounds.height + 1, wide = s.contentSize.width + i.left + i.right > s.bounds.width + 1
            if tall, o.y + i.top > 2 { return String(format: "%.0f down", o.y + i.top) }
            if wide, o.x + i.left > 2 { return String(format: "%.0f across", o.x + i.left) }
        }
        for c in v.subviews { if let s = scrolled(c, win) { return s } }
        return nil
    }

    // Home has come to rest (the launch is over, a fold has ended, Back has come home, he is back in the app): once this
    // launch has none of this window size, one is taken when Home is whole and nothing has been touched for a while. One
    // drawing of the window, once per posture and launch.
    private var settling = false
    func settle() {
        guard !settling else { return }
        settling = true
        Task { @MainActor in
            defer { settling = false }
            for _ in 0..<40 {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard UIApplication.shared.applicationState == .active,
                      let win = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
                if done.contains(Self.file(win.bounds.size).lastPathComponent) { return }
                // On a page: asked again as Home comes back.
                if let nav = TopBar.navigation(), nav.viewControllers.count > 1 { return }
                // Not under his finger, nor in the first moments after one.
                if TouchClock.shared.fingers == 0, Date().timeIntervalSince(TouchClock.shared.lastTouch) > 2, take("home at rest") { return }
            }
        }
    }
}

// Where Home's panorama rests, for the picture (PanoramaController sets it).
@MainActor enum HomeRest { static var page = 0 }

// A page owed at launch (a widget's link, a build's pose) is pushed just after Home's first frame (RootView: Home made
// under a page at launch was offered no size). Run 185 showed what that looked like: Home for up to 0.6 s, then the page,
// and open flat the page growing out of the top left corner over black for 0.3 s (friends-walk-open 22.30,
// range-preset-open 9.9). The launch's first frame now stays over all of it until the page is in the stack and every
// view from it up to the stack is drawn at its own size; then it lets go and the page is there whole.
@MainActor enum DeepLaunch {
    // Calls back once the page is whole on the screen (1.5 s at most), with how long it took and whether it was seen
    // on its way to its size.
    static func whole(_ done: @escaping (_ ms: Int, _ grew: Bool, _ found: Bool) -> Void) {
        let t0 = CACurrentMediaTime()
        Task { @MainActor in
            var steady = 0, grew = false, found = false
            // (And never given up while the main thread was held: on a slow machine the time ran out in one long turn of it, before
            // the page had been made, and it was seen growing after all; run 263, pivot-now.)
            var looks = 0
            while CACurrentMediaTime() - t0 < 1.5 || looks < 30, steady < 3 {
                looks += 1
                try? await Task.sleep(nanoseconds: 16_000_000)
                guard let nav = TopBar.navigation(), nav.viewControllers.count > 1, nav.transitionCoordinator == nil,
                      let v = nav.topViewController?.view, v.window != nil, v.bounds.width > 100 else { continue }
                found = true
                if settled(v, upTo: nav.view) { steady += 1 } else { grew = true; steady = 0 }
            }
            done(Int((CACurrentMediaTime() - t0) * 1000), grew, found)
        }
    }
    // Each view from the page up to the stack, and the page's own first layers, shown at the size it has (its
    // presentation), not on the way to it.
    private static func settled(_ v: UIView, upTo top: UIView) -> Bool {
        func at(_ l: CALayer) -> Bool {
            guard let p = l.presentation() else { return true }
            return abs(p.bounds.width - l.bounds.width) <= 1 && abs(p.bounds.height - l.bounds.height) <= 1
        }
        var u: UIView? = v
        while let x = u {
            if !at(x.layer) { return false }
            if x === top { break }
            u = x.superview
        }
        for a in v.layer.sublayers ?? [] {
            if !at(a) { return false }
            for b in a.sublayers ?? [] where !at(b) { return false }
        }
        return true
    }
}
#endif

// Covers on their way to the screen (ArtView counts them). While any is, the launch's kept picture of Home stays up
// (LaunchGate: it showed Home whole, and the live Home under it had flat squares where its covers were still coming), and
// the warm-ups wait (HubWarm.quiet).
@MainActor enum ArtWait {
    private static var coming = Coming()
    // (One that has not come in half a minute is not waited for: it can never hold anything up for good.)
    static var count: Int { young(HomePictureRule.cover) }
    static func young(_ s: Double) -> Int { coming.count(CACurrentMediaTime(), within: s) }
    static var sinceLast: Double { CACurrentMediaTime() - coming.lastEnd }
    static func begin() -> Int { coming.begin(CACurrentMediaTime()) }
    static func end(_ id: Int) { coming.end(id, CACurrentMediaTime()) }
}

// The tiles (and the panel beside them) that show their sign because no picture is there: for the launch's picture of Home. One
// that has stood on its sign for a while has none to come (HomePictureRule.sign), and stands in no picture's way.
@MainActor enum SignWait {
    private static var on = Coming()
    static var young: Int { on.count(CACurrentMediaTime(), within: HomePictureRule.sign) + awaited }
    static func begin(_ tile: String) -> Int { let i = on.begin(CACurrentMediaTime()); if !tile.isEmpty { tiles[i] = tile }; return i }
    static func end(_ id: Int) { on.end(id, CACurrentMediaTime()); tiles[id] = nil }
    // Discover and rediscover have their covers worked out, minutes after a first opening: however long they have stood on their
    // signs, a picture of Home with them so is not kept while the covers may still come. One was (run 256, upright), and every
    // opening after it began on a flat pink square and a grey one, though both tiles had their covers by then.
    private static var tiles: [Int: String] = [:]
    static var awaited: Int {
        let now = CACurrentMediaTime()
        return tiles.filter { on.age($0.key, now) >= HomePictureRule.sign && mayCome($0.value) }.count
    }
    private static func mayCome(_ tile: String) -> Bool {
        switch tile {
        case "discover": let m = DiscoverModel.shared; return m.recs.isEmpty && !m.failed && m.day != LocalDay.today
        case "rediscover": let m = RediscoverModel.shared; return m.tile.isEmpty && m.day != LocalDay.today
        default: return false
        }
    }
}
struct OnItsSign: ViewModifier {
    var tile = ""
    var off = false
    @State private var id: Int?
    @Environment(\.offscreen) private var offscreen
    func body(content: Content) -> some View {
        // Only while it is on the screen: a tile below the fold, whose sign may be its design, kept the opening's picture up for its
        // whole 3 s in 31 launches of 42 (run 207), and is in no picture of the screen.
        content.onGeometryChange(for: Bool.self) { g in
                let f = g.frame(in: .global), b = Win.bounds
                return f.width > 1 && f.maxY > 1 && f.minY < b.height - 1 && f.minX < b.width - 1 && f.maxX > 1
            } action: { seen in
                if seen { if id == nil, !offscreen, !off { id = SignWait.begin(tile) } } else if let i = id { SignWait.end(i); id = nil }
            }
            .onDisappear { if let i = id { SignWait.end(i); id = nil } }
    }
}

#if canImport(UIKit)
// The kept picture of Home, fading into the live one in the render server: faded by SwiftUI on the main thread, just as Home's tiles set
// off, it was seen to cut from one set of faces to another (run 207, launch-home-portrait 64.4-69.2).
private struct LaunchCover: UIViewRepresentable {
    // No source: own (the fold's, PostureStill.fade).
    static let fade = 0.2
    let image: CGImage
    let going: Bool
    let gone: () -> Void
    func makeUIView(context: Context) -> UIView {
        let v = UIView(), i = UIImageView(image: UIImage(cgImage: image))
        i.contentMode = .scaleToFill
        i.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        i.frame = v.bounds
        v.addSubview(i)
        v.isUserInteractionEnabled = false
        LaunchHandover.begin()
        return v
    }
    // Gone, however it went: his tiles may move by themselves.
    static func dismantleUIView(_ v: UIView, coordinator: ()) { LaunchHandover.end() }
    func updateUIView(_ v: UIView, context: Context) {
        guard going, v.tag == 0 else { return }
        v.tag = 1
        // (In the turn after this update: the live Home is drawn and pictured there.)
        let gone = gone, image = image
        DispatchQueue.main.async { LaunchHandover.run(v, picture: image, fade: Self.fade, done: gone) }
    }
    func sizeThatFits(_ p: ProposedViewSize, uiView: UIView, context: Context) -> CGSize? { p.replacingUnspecifiedDimensions() }
}
#endif

#if canImport(UIKit)
// What the app first stands on has its size from its first frame. The system opens an app inside an animation of its own, and a view
// that is given its first size meanwhile is animated to it from nothing: the whole of Start grew out of the top left corner for a
// third of a second (run 263, launch-home-open 14.07 to 14.40). For the launch's first seconds every such growth is taken off
// before it is drawn.
@MainActor enum FirstSize {
    private static var watch: CFRunLoopObserver?
    private static var until: CFTimeInterval = 0
    private static var took = 0
    static func hold(for seconds: Double) {
        until = CACurrentMediaTime() + seconds
        lay()
        guard watch == nil else { return }
        // Just before what the turn has changed is sent to the screen.
        let o = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity([.beforeWaiting, .exit]).rawValue, true, 1_999_000) { _, _ in
            MainActor.assumeIsolated { turn() }
        }
        watch = o
        CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes)
    }
    private static var window: UIWindow? { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first { $0.isKeyWindow } ?? ($0 as? UIWindowScene)?.windows.first }.first }
    private static func lay() { if let w = window { UIView.performWithoutAnimation { w.layoutIfNeeded() } } }
    private static func turn() {
        lay()
        if let w = window { look(w.layer, 0) }
        if CACurrentMediaTime() > until, let o = watch {
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), o, .commonModes)
            watch = nil
            LaunchLog.mark("first sizes: \(took) growths taken off")
        }
    }
    // Through what is as large as a page, and no further.
    private static func look(_ l: CALayer, _ depth: Int) {
        if grows(l) { took += 1; still(l, 0); return }
        guard depth < 60 else { return }
        for s in l.sublayers ?? [] where !s.isHidden && s.bounds.width > 200 && s.bounds.height > 200 { look(s, depth + 1) }
    }
    // On its way from next to nothing to a page's size.
    private static func grows(_ l: CALayer) -> Bool {
        guard l.bounds.width > 200, l.bounds.height > 200, let keys = l.animationKeys() else { return false }
        for k in keys where k.hasPrefix("bounds") {
            guard let a = l.animation(forKey: k) as? CABasicAnimation, let from = a.fromValue as? NSValue else { continue }
            let s = a.keyPath == "bounds" ? from.cgRectValue.size : a.keyPath == "bounds.size" ? from.cgSizeValue : nil
            guard let s else { continue }
            let start = a.isAdditive ? CGSize(width: l.bounds.width + s.width, height: l.bounds.height + s.height) : s
            if start.width < l.bounds.width * 0.1 || start.height < l.bounds.height * 0.1 { return true }
        }
        return false
    }
    // It and all that was laid out with it, where they are to be.
    private static func still(_ l: CALayer, _ depth: Int) {
        for k in l.animationKeys() ?? [] where k.hasPrefix("bounds") || k.hasPrefix("position") { l.removeAnimation(forKey: k) }
        guard depth < 24 else { return }
        for s in l.sublayers ?? [] { still(s, depth + 1) }
    }
}
#endif

// The app's content, made in the turn after the first frame has gone to the screen; the picture over it until it has drawn.
struct LaunchGate<C: View>: View {
    let mounted: @MainActor () -> Void
    @ViewBuilder let content: () -> C
    @State private var up = false
    @State private var over = true
    // The picture is on its way out (LaunchCover).
    @State private var going = false
    // A page is owed at this launch (DeepLaunch): the first frame stays over Home until the page is whole.
    @State private var deep = false
    var body: some View {
        ZStack {
            if up { content() }
            if over { picture.transition(.opacity).allowsHitTesting(!up || deep) }
        }
        .onAppear {
            guard !up else { return }
            // The first frame's transaction is this one: committed when it ends, then Home is made.
            DispatchQueue.main.async { make() }
        }
    }
    @ViewBuilder private var picture: some View {
        #if canImport(UIKit)
        ZStack {
        // On the way to a page nothing of Home is shown: black under the picture (or alone, with none).
        if deep || Home.launchedDeep { Color.black.ignoresSafeArea() }
        if !Home.launchedDeep {
            GeometryReader { g in
                let s = CGSize(width: g.size.width + g.safeAreaInsets.leading + g.safeAreaInsets.trailing, height: g.size.height + g.safeAreaInsets.top + g.safeAreaInsets.bottom)
                if let i = LaunchPicture.shared.image(s) {
                    LaunchCover(image: i, going: going) { over = false; LaunchPicture.shared.letGo() }.frame(width: s.width, height: s.height)
                        .offset(x: -g.safeAreaInsets.leading, y: -g.safeAreaInsets.top)
                } else if s.width > s.height {
                    // No picture of the Windows 8 home yet (run 185 O4: black until the whole hub was made): its own ground
                    // in the first frame, the same one the hub then stands on, and its groups enter over it (EnterPage).
                    // Upright and folded the panorama does the same itself (PanoramaController, "ground first").
                    W8Background(pans: true)
                }
            }
            .accessibilityHidden(true)
        }
        }
        #endif
    }
    private func make() {
        #if canImport(UIKit)
        let pictured = LaunchPicture.shown
        LaunchLog.mark(pictured ? "first frame: home as last seen" : "first frame: no picture yet")
        #endif
        var t = Transaction(); t.disablesAnimations = true
        #if canImport(UIKit)
        // Read before RootView is made (it takes the link up and clears it).
        let owed = Home.launchedDeep || Links.shared.go != nil
        withTransaction(t) { up = true; deep = owed }
        #else
        withTransaction(t) { up = true }
        #endif
        mounted()
        #if canImport(UIKit)
        FirstSize.hold(for: 4)
        LaunchPicture.up = true
        if owed {
            DeepLaunch.whole { ms, grew, found in
                LaunchLog.mark("page whole after \(ms) ms" + (found ? "" : " (none found)") + (grew ? ", seen growing under the first frame" : "") + ": first frame lets go")
                withAnimation(.linear(duration: W8.crossFade)) { over = false } completion: { LaunchPicture.shared.letGo() }
            }
            return
        }
        // A posture with no picture yet gets one once Home has come to rest (LaunchPicture.settle).
        LaunchPicture.shared.settle()
        guard pictured else { withTransaction(t) { over = false }; return }
        FirstFrames.shared.after {
            // Home has drawn; its covers too before the picture goes (3 s at most, and never once he has touched it: the touch goes
            // through to the live Home): the picture showed them all, and the live Home's came in as flat squares for a moment
            // under it (run 185). Run 200, folded, still 0.8 s of them (launch-home 10.2-11.0): it waited for covers already asked
            // for, 1.2 s at most, and not for the tiles still to learn which cover is theirs. It goes by the same rule as the
            // picture is taken by now (HomePictureRule): Home whole, and no fade under way.
            Task { @MainActor in
                let t0 = CACurrentMediaTime()
                var lacks = LaunchPicture.lacking()
                while lacks != nil, CACurrentMediaTime() - t0 < HomePictureRule.stays, TouchClock.shared.fingers == 0 {
                    try? await Task.sleep(nanoseconds: 33_000_000)
                    lacks = LaunchPicture.lacking()
                }
                LaunchLog.mark(String(format: "home drawn, picture fades (%@ after %.0f ms)", lacks.map { "still " + $0 } ?? "whole", (CACurrentMediaTime() - t0) * 1000))
                going = true
                FilmReady.mark("start-drawn")
                // (The picture may have left with its window's size, turned as it opened: nothing of it then says that it has gone.)
                try? await Task.sleep(nanoseconds: 9_000_000_000)
                if over { over = false; LaunchPicture.shared.letGo() }
            }
        }
        #else
        over = false
        #endif
    }
}
