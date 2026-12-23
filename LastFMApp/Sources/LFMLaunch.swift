import SwiftUI
#if canImport(UIKit)
import UIKit
import ImageIO

// Something real on screen in the app's first frame (#32: "never black"). Home's own first frame costs the launch most of its
// time (the views made, their types resolved, the panorama laid out: about a second of main thread on CI, a few hundred ms
// on his phone), and until it was done the screen was the launch screen's black. Now the first frame is Home as he last
// saw it: a picture taken as the app goes to the back, kept one per window size, so the posture he opens in gets its own.
// Home is made under it in the next turn of the main thread and the picture fades (WinJS's crossFade, 167 ms) as soon as
// Home has drawn; its turnstile entrance is left out then, as Home is already there. A size with no picture yet (the first
// launch, a posture never used) opens as before, entrance and all.
@MainActor final class LaunchPicture {
    static let shared = LaunchPicture()
    // A picture was shown at this launch: Home comes in whole under it.
    private(set) static var shown = false
    nonisolated private static let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("launch", isDirectory: true)
    nonisolated private static func file(_ s: CGSize) -> URL { dir.appendingPathComponent("\(Int(s.width.rounded()))x\(Int(s.height.rounded())).jpg") }
    nonisolated private static func decode(_ u: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(u as CFURL, nil), let raw = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return ArtStore.ready(raw)
    }

    // The newest picture decoded while the app starts (it is nearly always the one wanted), off the main thread.
    private final class Box: @unchecked Sendable { var url: URL?; var image: CGImage? }
    nonisolated private static let box = Box()
    nonisolated private static let early = DispatchWorkItem(qos: .userInteractive) {
        let all = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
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

    // As the app goes to the back with Home in front and at rest at its start: the panorama on its first section (or the
    // W8 hub at its left), nothing scrolled, not editing, no fold under way. Left anywhere else, the last picture stays.
    func take() {
        guard let win = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first, win.bounds.width > 200,
              let nav = TopBar.navigation(), nav.viewControllers.count == 1, nav.presentedViewController == nil, nav.transitionCoordinator == nil,
              let home = nav.topViewController?.view, !StartLayout.shared.editing, !PostureStill.shared.isUp, !HomeSwipe.moving, PushTurn.shared.busy == false, PinMenu.shared.open == nil,
              HomeRest.page == 0, Self.atStart(home, win) else { return }
        let size = win.bounds.size
        let f = UIGraphicsImageRendererFormat(); f.opaque = true; f.scale = win.screen.scale
        let ok = OkBox()
        let img = UIGraphicsImageRenderer(size: size, format: f).image { _ in ok.v = win.drawHierarchy(in: win.bounds, afterScreenUpdates: false) }
        guard ok.v, let cg = img.cgImage else { return }
        let task = UIApplication.shared.beginBackgroundTask(withName: "launch picture")
        DispatchQueue.global(qos: .utility).async {
            // A picture that came out black is no picture (the system may refuse to draw once the app is in the back).
            if let p = ArtStore.extract(cg), max(p.average.r, p.average.g, p.average.b) > 0.01, let d = UIImage(cgImage: cg).jpegData(compressionQuality: 0.88) {
                try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
                try? d.write(to: Self.file(size), options: .atomic)
                LaunchLog.mark("picture kept \(Int(size.width))x\(Int(size.height)) \(d.count / 1024) KB")
            }
            DispatchQueue.main.async { UIApplication.shared.endBackgroundTask(task) }
        }
    }
    private final class OkBox { var v = false }
    // Every scroll that covers the middle or the left of the screen is at its top left.
    private static func atStart(_ v: UIView, _ win: UIWindow) -> Bool {
        if let s = v as? UIScrollView, s.convert(s.bounds, to: win).contains(CGPoint(x: win.bounds.width * 0.3, y: win.bounds.height * 0.75)) {
            let o = s.contentOffset, i = s.adjustedContentInset
            if o.y + i.top > 2 || o.x + i.left > 2 { return false }
        }
        return v.subviews.allSatisfy { atStart($0, win) }
    }
}

// Where Home's panorama rests, for the picture (PanoramaController sets it).
@MainActor enum HomeRest { static var page = 0 }
#endif

// The app's content, made in the turn after the first frame has gone to the screen; the picture over it until it has drawn.
struct LaunchGate<C: View>: View {
    let mounted: @MainActor () -> Void
    @ViewBuilder let content: () -> C
    @State private var up = false
    @State private var over = true
    var body: some View {
        ZStack {
            if up { content() }
            if over { picture.transition(.opacity).allowsHitTesting(!up) }
        }
        .onAppear {
            guard !up else { return }
            // The first frame's transaction is this one: committed when it ends, then Home is made.
            DispatchQueue.main.async { make() }
        }
    }
    @ViewBuilder private var picture: some View {
        #if canImport(UIKit)
        if !Home.launchedDeep {
            GeometryReader { g in
                let s = CGSize(width: g.size.width + g.safeAreaInsets.leading + g.safeAreaInsets.trailing, height: g.size.height + g.safeAreaInsets.top + g.safeAreaInsets.bottom)
                if let i = LaunchPicture.shared.image(s) {
                    Image(decorative: i, scale: 1).resizable().interpolation(.none).frame(width: s.width, height: s.height)
                        .offset(x: -g.safeAreaInsets.leading, y: -g.safeAreaInsets.top)
                }
            }
            .accessibilityHidden(true)
        }
        #endif
    }
    private func make() {
        #if canImport(UIKit)
        let pictured = LaunchPicture.shown
        LaunchLog.mark(pictured ? "first frame: home as last seen" : "first frame: no picture yet")
        #endif
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { up = true }
        mounted()
        #if canImport(UIKit)
        guard pictured else { withTransaction(t) { over = false }; return }
        FirstFrames.shared.after {
            LaunchLog.mark("home drawn, picture fades")
            withAnimation(.linear(duration: W8.crossFade)) { over = false } completion: { LaunchPicture.shared.letGo() }
        }
        #else
        over = false
        #endif
    }
}
