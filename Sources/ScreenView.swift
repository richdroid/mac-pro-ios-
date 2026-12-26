import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// What the phone sends for a Mac's keys. These are what this Mac's Screen Sharing answers to.
enum MacKey {
    static let command: UInt32 = 0xffeb, option: UInt32 = 0xffe9, control: UInt32 = 0xffe3, shift: UInt32 = 0xffe1
    static let esc: UInt32 = 0xff1b, tab: UInt32 = 0xff09, returnKey: UInt32 = 0xff0d, delete: UInt32 = 0xff08
    static let left: UInt32 = 0xff51, up: UInt32 = 0xff52, right: UInt32 = 0xff53, down: UInt32 = 0xff54
    static let space: UInt32 = 0x20, f4: UInt32 = 0xffc1, f11: UInt32 = 0xffc8
    static let modifiers: Set<UInt32> = [command, option, control, shift]
    // What each key types with ⇧, as printed on a MacBook's keys: the symbols over the numbers and punctuation, capitals
    // over the letters. Sent as the symbol itself with ⇧ held, as every VNC client does, so @ arrives as @ (Richard,
    // 2026-11-07: "the keyboard should have the ability to use special characters and such like @").
    static let shifted: [UInt32: UInt32] = {
        var m: [UInt32: UInt32] = [:]
        for (a, b) in zip("`1234567890-=[]\\;',./".unicodeScalars, "~!@#$%^&*()_+{}|:\"<>?".unicodeScalars) { m[a.value] = b.value }
        for c in UnicodeScalar("a").value...UnicodeScalar("z").value { m[c] = c - 32 }
        return m
    }()
}

// A Mac trackpad's own gestures, as the phone's surfaces recognise them.
enum MacSwipe { case up, down, left, right, back, forward, launchpad, desktop, notifications }

// The Mac's screen as a small MacBook, shaped by how the Duo is held (the system gives the posture, never the angle):
//  - Laptop (partly folded, the crease across): the picture on the lid, set on the hinge; below it a function row, a
//    full Mac keyboard and a trackpad. Only while the hinge is partly open: open flat or fully unfolded upright, the
//    Screen is the folded portrait one, scaled up (Richard, 2026-11-25).
//  - Closed: the picture whole under the camera, then the function row, a row of modifiers and arrows, the trackpad.
//  - Book (the crease down the middle): picture and keys on the left page, the right page all trackpad.
//  - Landscape, closed or open flat: the picture pinned to the top, its dock in the black under it.
// The picture is never cropped and never letterboxed inside its own space: the space is the Mac's shape, and what's
// left goes to the controls. Every part keeps its identity across postures and moves there in one spring.
struct RemoteScreenView: View {
    let model: AppModel
    init(model: AppModel) {
        self.model = model
        observed = model.screen
        _keys = StateObject(wrappedValue: MacKeyboard(screen: model.screen))
    }
    private var screen: RemoteScreen { model.screen }
    @ObservedObject private var observed: RemoteScreen
    @StateObject private var keys: MacKeyboard
    @Environment(\.scenePhase) private var scene
    @State private var signingIn = false
    @State private var zoom: CGFloat = 1
    // The picture fills the space it's given, the sides cropped and the view following the pointer, rather than fitting
    // whole with black bands above and below (Richard, 2026-11-06: "i told u to fill the top screen"). Fit is a tap away.
    @AppStorage("screenFill") private var filling = true
    // Only where there's a trackpad: where the picture itself is touched to click and drag, a filled (zoomed) picture
    // would take a finger as a pan instead, so it fits whole there.
    @State private var padLayout = false
    @State private var zoomBase: CGFloat = 1
    @State private var pan = CGSize.zero
    @State private var panBase = CGSize.zero
    @State private var canvasSize = CGSize.zero
    @State private var typing = false
    @State private var keyboardHeight: CGFloat = 0
    // How the parts move to a new plan: the posture's spring, or, while the system keyboard comes or goes, the keyboard's
    // own duration and curve, so the row riding on it moves with it (Richard, 2026-11-10: "when i select keyboard in
    // folded portrait from the toolbar theres a weird animation").
    @State private var planMotion = RemoteScreenView.posture
    // Landscape, the keys over the picture fade away after a moment (showControls) and come back at a touch.
    @State private var controlsShown = true
    @State private var controlsHide: Task<Void, Never>?
    @State private var loginPassword = ""
    @State private var loggingIn = false
    @State private var loginFail: String?
    @State private var copyState = ClipState.idle
    @State private var pasteState = ClipState.idle
    @State private var clipClear: [Bool: Task<Void, Never>] = [:]
    // Checked without reading the clipboard, so no paste prompt appears just for opening the screen.
    @State private var phoneHasText = true
    @AppStorage("screenGesturesSeen") private var gesturesSeen = false
    @AppStorage("screenRightClickLearned") private var rightClickLearned = false
    // The pad's right-click tip: how many Screen sessions have shown it, and whether this one still does. It shows for his
    // first three sessions only, goes after a few seconds or at the first touch of the pad, and never again once two
    // fingers have tapped (Richard, 2026-11-09: "this message shouldnt be persistent the right click thing").
    @AppStorage("screenPadTipSessions") private var padTipSessions = 0
    @State private var padTip = false
    @State private var padTipAsked = false
    @State private var rate = (frames: 0, updates: 0)
    final class RegionSeen {
    var since: [String: Date] = [:]
    // Whether the display's size has just changed (it turned), for the layout pass that first sees it.
    private var area = CGSize.zero
    func turned(_ now: CGSize) -> Bool {
        defer { area = now }
        return area != .zero && (abs(area.width - now.width) > 1 || abs(area.height - now.height) > 1)
    }
}

// Touch bookkeeping that changes on every sample, kept out of SwiftUI's state so a moving finger never rebuilds the view.
    @State private var pad = TrackpadBox()
    // The build's way to shoot a posture the simulator can't fold into.
    @State private var postureOverride = UserDefaults.standard.string(forKey: "screenPosture")
    // The Duo's hinge, from its own API (iOS 27.1 onHingeChange): partly open is the laptop or book posture, fully open is
    // flat. Nil where there's no hinge or the system doesn't say, and the fold region decides as before (Richard,
    // 2026-11-07: "use the iphone duo api").
    @State private var hingeFolded: Bool?
    @State private var shownAt = Date()
    // The display has been its real size long enough for changes of plan to be moves rather than the opening layout.
    @State private var settled = false
    @State private var placed = false
    // When each region over the open display was first reported, and a tick to look again once it has lasted.
    @State private var regionSeen = RegionSeen()
    @State private var regionTick = 0
    // What's on the Mac (ScreenSmart.swift): the app in front, its windows, the open apps.
    @StateObject private var front = MacFront()
    @State private var showPanel = false
    // The picture keeps to the front window after a switch or Zoom In, until he pinches, pans or fits.
    @State private var followWindow = false
    // A finger on the picture has the Mac's mouse button down (directDrag).
    @State private var dragPressed = false
    @State private var followWant: String?
    // What the Mac didn't do, over the picture for a moment, in the clipboard key's own words-on-red.
    @State private var askNote: String?
    @State private var askCount = 0
    @State private var followed = CGRect.zero
    // The Pencil: once one has touched the Screen, the dock offers Write (Scribble types into the Mac's focused field).
    @AppStorage("screenPencilSeen") private var pencilSeen = false
    @AppStorage("screenLastFront") private var lastFront = ""
    @AppStorage("screenLastFrontName") private var lastFrontName = ""

    @State private var writing = false

    enum ClipState: Equatable {
        case idle, working, done, failed(String)
        var failed: Bool { if case .failed = self { return true }; return false }
    }
    static let posture = Animation.spring(duration: 0.35, bounce: 0)

    var body: some View {
        // The whole display: the cover has no side bar of its own, so the picture gets that room too. The system
        // keyboard slides over the controls rather than squeezing them.
        GeometryReader { full in
            let _ = regionTick
            let (f, force) = effectiveFold(fold(full), full.size)
            let insets = ScreenInsets.current
            let p = Self.plan(area: full.size, fold: f, aspect: aspect, top: insets.top, bottom: insets.bottom,
                              keyboard: keyboardHeight, force: force)
            let _ = RegionLog.note("plan \(p.kind) top \(Int(insets.top)) picture \(p.picture.debugDescription) fnRow \(p.fnRow.debugDescription) tools \(p.tools.count) \(p.tools.first?.debugDescription ?? "") dock \(p.dock.debugDescription) cores \(f.cores.map(\.debugDescription)) keyboard \(Int(typing ? keyboardHeight : 0))")
            stage(p, area: full.size)
                // A change of posture puts the system keyboard away: it was left up over the open display, covering the
                // only key that hides it (Richard, 2026-11-10: "when i open mac screen flat the interface is fucked and the
                // ios keyboard doesnt go away"). He brings it back with the keyboard key when he wants to type.
                // Not while the Screen is still finding its posture as it opens (the hinge's first reading can land then).
                .onChange(of: p.kind) { _, k in
                    guard Date().timeIntervalSince(shownAt) > 1 else { return }
                    RegionLog.note("posture \(k), keyboard put away: \(typing)")
                    if typing { typing = false }
                }
        }
        .ignoresSafeArea()
        .background(Color.black.ignoresSafeArea())
        .modifier(HingeReader(folded: $hingeFolded))
        .toolbar(.hidden, for: .navigationBar)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        // A swipe up from the foot brings the keys back before the system takes it.
        #if os(iOS)
        .defersSystemGestures(on: .bottom)
        #endif
        .onAppear {
            RegionLog.note("screen shown, pose \(model.pose)")
            showControls(for: 5)
            shownAt = Date()
            screen.heldModifiers = []
            showPadTip()
            switch model.pose {
            case "screen", "screenkeys", "transitions", "screenhint", "screenfold", "screenpadtip": screen.showSample()
            case "screentyping": screen.showSample(); typing = true
            // The build's film of the keyboard key pressed, as the toolbar's key does it: up at 4 s, away at 7 s, twice.
            case "screenkbfilm":
                screen.showSample()
                Task { for _ in 0..<4 { try? await Task.sleep(nanoseconds: (typing ? 3 : 4) * 1_000_000_000); typing.toggle() } }
            case "screenzoomed":
                screen.showSample()
                Task { try? await Task.sleep(nanoseconds: 1_500_000_000); zoom = 2.2; pan = clampedPan(.zero) }
            case "screenmodlock": screen.showSample(); keys.demoLatches()
            case "screenshift": screen.showSample(); keys.demoShift()
            case "screencursor":
                screen.showSample()
                pad.lastTouch = .greatestFiniteMagnitude
                Task { try? await Task.sleep(nanoseconds: 1_500_000_000); screen.moveCoalesced(to: CGPoint(x: screen.size.width * 0.42, y: screen.size.height * 0.38)) }
            case "screentrace": screen.showSample(); ScreenTrace.write()
            case "screenpinch": screen.showSample(); pinchDemo()
            case "screenclip":
                screen.showSample()
                copyState = .done; pasteState = .failed("Couldn’t reach the Mac")
            case "screenclipnone":
                screen.showSample()
                copyState = .failed("Nothing new was copied on the Mac")
            case "screenlogin": screen.showNeedsLogin()
            // The app's panel open over its button, the switcher filled from the stand-in Mac.
            case "screenpanel":
                screen.showSample()
                Task {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    for _ in 0..<24 where !settled || front.now == nil { try? await Task.sleep(nanoseconds: 250_000_000) }
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    front.loadTerminal(model.api)
                    showPanel = true
                }
            // Zoom In on the window in front, then followed as the Mac reports it.
            case "screensmart":
                screen.showSample()
                Task {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    for _ in 0..<40 where front.now?.frontWindow == nil { try? await Task.sleep(nanoseconds: 250_000_000) }
                    RegionLog.note("pose screensmart: front window \(front.now?.frontWindow.map { "\($0.app)" } ?? "none")")
                    if let w = front.now?.frontWindow { followWindow = true; zoomTo(w) }
                }
            // A Pencil's path, through the same calls a real one makes (TouchSurface's pencil handling): tap, press and
            // drag, long press. The simulator has no Pencil; the log says what reached the Mac.
            case "screenpencil":
                screen.showSample(); pencilSeen = true
                Task { try? await Task.sleep(nanoseconds: 2_500_000_000); NotificationCenter.default.post(name: TouchSurface.pencilDemo, object: nil) }
            case "screenwrite": screen.showSample(); pencilSeen = true; writing = true
            default: screen.open(base: model.api.base)
            }
            front.start(model.api)
            if model.pose == "screenfold" { foldDemo() }
            keepAwake(true)
            checkPhoneClipboard()
            ScreenHaptics.prepare()
        }
        #if canImport(UIKit)
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in checkPhoneClipboard() }
        // The layout follows the keyboard itself, not the key that asked for it: the row rides up as the keyboard rises
        // and comes down as it goes, on the keyboard's own timing. It flipped with the key before, so the row sprang down
        // ahead of the keyboard going away. Only this screen's own typing counts (a sheet's field has its own keyboard).
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { n in
            guard let end = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let screenHeight = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen.bounds.height }.first ?? end.maxY
            let height = max(0, screenHeight - end.minY)
            guard typing || height == 0 else { return }
            followKeyboard(n, to: height)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { n in
            followKeyboard(n, to: 0)
        }
        #endif
        .onDisappear {
            keys.releaseAll()
            screen.close()
            front.stop()
            keepAwake(false)
            loginPassword = ""
        }
        .onChange(of: scene) { _, p in
            if p == .background { keys.releaseAll(); screen.enteredBackground(); front.stop() }
            if p == .active { screen.enteredForeground(); checkPhoneClipboard(); front.start(model.api) }
        }
        .onChange(of: front.now) { _, n in frontChanged(n) }
        .sheet(isPresented: $signingIn) {
            LoginSheet { u, p in
                screen.fillLogin(username: u, password: p)
                return nil
            }
        }
    }
    var aspect: CGFloat { screen.size.width > 0 ? screen.size.height / screen.size.width : 0.625 }
    #if canImport(UIKit)
    // The keyboard's own move: its duration, on a curve close to the system's (iOS's keyboard curve isn't public), for
    // the plan change it causes; the posture's spring again once it's done.
    func followKeyboard(_ n: Notification, to height: CGFloat) {
        guard abs(height - keyboardHeight) > 0.5 else { return }
        let d = (n.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double).flatMap { $0 > 0 ? $0 : nil } ?? 0.25
        let motion = Animation.timingCurve(0.38, 0.7, 0.125, 1, duration: d)
        planMotion = motion
        withAnimation(motion) { keyboardHeight = height }
        Task { try? await Task.sleep(nanoseconds: UInt64((d + 0.1) * 1e9)); planMotion = Self.posture }
    }
    #endif

    // Where the hinge runs, in this view's own space, and whether the Duo is partly folded there (the region is active)
    // or open flat. With it, what covers the display right now: the outer camera (always, on the cover) and the inner
    // one while it's in use, as the system's occlusion regions, their margins already included.
    // `cores` are the same regions without their margins: the camera itself, which is what the tools beside it keep
    // clear of where a region runs the whole side.
    struct Fold { var crease: CGRect?; var folded = false; var covered: [CGRect] = []; var cores: [CGRect] = [] }
    func fold(_ g: GeometryProxy) -> Fold {
        #if os(iOS)
        if #available(iOS 27.1, *) {
            let occ = g.reservedRegions(kind: .occlusion)
            RegionLog.note("display \(Int(g.size.width))x\(Int(g.size.height)) occlusion " + occ.map { "\($0.frame.debugDescription) margins t\(Int($0.margins.top)) l\(Int($0.margins.leading)) b\(Int($0.margins.bottom)) r\(Int($0.margins.trailing)) active \($0.isActive)" }.joined(separator: " | ")
                           + " inactive-too \(g.reservedRegions(kind: .occlusion, options: .includeInactive).map(\.frame.debugDescription))")
            var covered = occ.map(\.frame)
            var cores = occ.map { r -> CGRect in
                let m = r.margins
                return CGRect(x: r.frame.minX + m.leading, y: r.frame.minY + m.top,
                              width: max(r.frame.width - m.leading - m.trailing, 1), height: max(r.frame.height - m.top - m.bottom, 1))
            }
            // The cover's camera is always there, but the system only says where a moment after the Screen has opened,
            // and the tools' row started under the picture and then moved up beside the camera. Where it was is kept, by
            // the cover's size, and used until the system says.
            let w = g.size.width, h = g.size.height
            if w > 1, w < 600, h > w {
                let key = "screenCoverCamera \(Int(w))x\(Int(h))"
                if covered.isEmpty, let saved = UserDefaults.standard.array(forKey: key) as? [[Double]] {
                    let rects = saved.filter { $0.count == 4 }.map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) }
                    covered = Array(rects.prefix(rects.count / 2)); cores = Array(rects.suffix(rects.count / 2))
                } else if !covered.isEmpty, covered.count == cores.count {
                    let all = (covered + cores).map { [Double($0.minX), Double($0.minY), Double($0.width), Double($0.height)] }
                    if (UserDefaults.standard.array(forKey: key) as? [[Double]]) != all { UserDefaults.standard.set(all, forKey: key) }
                }
            }
            // The open display: as the Screen opens, the system briefly reports a region over its top corner (144 x 82
            // upright, 84 x 124 lying sideways) that's gone a moment later, and the picture shrank around it and grew
            // back, 669 → 525 → 669 pt across (the designer's third review). A region there only counts once it has
            // lasted a second; the inner camera, when it's in use, still gets its room.
            if w >= 600, h >= 600 {
                let now = Date()
                let keys = occ.map { "\(Int($0.frame.minX)),\(Int($0.frame.minY)),\(Int($0.frame.width)),\(Int($0.frame.height))" }
                regionSeen.since = regionSeen.since.filter { keys.contains($0.key) }
                var lasting: [Int] = []
                for (i, k) in keys.enumerated() {
                    let first = regionSeen.since[k] ?? now
                    regionSeen.since[k] = first
                    if now.timeIntervalSince(first) >= 1 { lasting.append(i) }
                    else { DispatchQueue.main.asyncAfter(deadline: .now() + 1.05) { regionTick &+= 1 } }
                }
                covered = lasting.map { covered[$0] }; cores = lasting.map { cores[$0] }
            }
            // The hinge, likewise late as the Screen opens: until it came, open flat showed one capsule lying across the
            // fold for a third of a second, then split into two (the designer's third review). Where it runs is kept, by
            // the display's size, and used until the system says.
            var crease = g.reservedRegions(kind: .division, options: .includeInactive).first?.frame
            if w >= 600, h >= 600 {
                let key = "screenCrease \(Int(w))x\(Int(h))"
                if let c = crease {
                    let v = [Double(c.minX), Double(c.minY), Double(c.width), Double(c.height)]
                    if (UserDefaults.standard.array(forKey: key) as? [Double]) != v { UserDefaults.standard.set(v, forKey: key) }
                } else if let v = UserDefaults.standard.array(forKey: key) as? [Double], v.count == 4 {
                    crease = CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
                } else if w > h {
                    // Never told yet (the first open flat sideways after an install): the Duo's hinge runs down the
                    // display's middle, so that's where it's taken to be until the system says. A timed fallback showed
                    // one capsule across the fold for half a second and then split it (the designer's sixth review).
                    crease = CGRect(x: (w / 2 - 20).rounded(), y: 0, width: 40, height: h)
                }
            }
            return Fold(crease: crease,
                        folded: hingeFolded ?? !g.reservedRegions(kind: .division).isEmpty,
                        covered: covered, cores: cores)
        }
        #endif
        return Fold()
    }
    // Only for the build's shots and film: a posture made up in whatever display the simulator has.
    func effectiveFold(_ f: Fold, _ area: CGSize) -> (Fold, ScreenPlan.Kind?) {
        switch postureOverride {
        // Only where the display could really fold that way: the outer display has no hinge, so there it's left as it is.
        case "laptop" where area.height >= 600: return (Fold(crease: CGRect(x: 0, y: (area.height * 0.478).rounded(), width: area.width, height: 40), folded: true, covered: f.covered, cores: f.cores), nil)
        case "book" where area.width >= 600: return (Fold(crease: CGRect(x: (area.width * 0.478).rounded(), y: 0, width: 40, height: area.height), folded: true, covered: f.covered, cores: f.cores), nil)
        case "closedLandscape": return (Fold(covered: f.covered, cores: f.cores), .closedLandscape)
        default: return (f, nil)
        }
    }
    func foldDemo() {
        Task {
            for next in ["laptop", "", "book", ""] {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                withAnimation(Self.posture) { postureOverride = next.isEmpty ? nil : next }
            }
        }
    }

    // MARK: The plan
    // Every part's place for a display size and posture, worked out in one go, so a change of posture is one change of
    // value that every part springs to together.
    static func plan(area: CGSize, fold: Fold, aspect: CGFloat, top: CGFloat, bottom: CGFloat, keyboard: CGFloat, force: ScreenPlan.Kind? = nil) -> ScreenPlan {
        let w = area.width, h = area.height, air: CGFloat = 6, side: CGFloat = 10
        func fitWidth(_ width: CGFloat, maxHeight: CGFloat) -> CGSize {
            let ph = width * aspect
            return ph <= maxHeight ? CGSize(width: width, height: ph) : CGSize(width: maxHeight / aspect, height: maxHeight)
        }
        // The picture's space with the camera kept out of it (Apple's HIG for iPhone Duo: the outer camera's region "is
        // always present"). The cheapest cut that clears each region covering the space: the column beside the camera
        // on the cover, black left where it was, rather than the Mac's desktop under the ring.
        func clear(_ space: CGRect) -> CGRect {
            var r = space
            for o in fold.covered where o.intersects(r) {
                let cuts = [CGRect(x: o.maxX, y: r.minY, width: r.maxX - o.maxX, height: r.height),
                            CGRect(x: r.minX, y: r.minY, width: o.minX - r.minX, height: r.height),
                            CGRect(x: r.minX, y: o.maxY, width: r.width, height: r.maxY - o.maxY),
                            CGRect(x: r.minX, y: r.minY, width: r.width, height: o.minY - r.minY)]
                if let best = cuts.filter({ $0.width >= 1 && $0.height >= 1 }).max(by: { $0.width * $0.height < $1.width * $1.height }) { r = best }
            }
            return r
        }
        func clearOf(_ space: CGRect, _ regions: [CGRect]) -> CGRect {
            var r = space
            for o in regions where o.intersects(r) {
                let cuts = [CGRect(x: o.maxX, y: r.minY, width: r.maxX - o.maxX, height: r.height),
                            CGRect(x: r.minX, y: r.minY, width: o.minX - r.minX, height: r.height)]
                if let best = cuts.filter({ $0.width >= 1 }).max(by: { $0.width < $1.width }) { r = best }
            }
            return r
        }
        // A picture fitted whole into a space, against its top, centred across it.
        func fitted(in space: CGRect) -> CGRect {
            let pic = fitWidth(max(space.width, 1), maxHeight: max(space.height, 1))
            return CGRect(x: space.minX + (space.width - pic.width) / 2, y: space.minY, width: pic.width, height: pic.height)
        }
        let kind: ScreenPlan.Kind
        if let force { kind = force }
        else if fold.folded, let c = fold.crease { kind = c.width >= c.height ? .laptop : .book }
        else if w > h { kind = w >= 800 ? .flatLandscape : .closedLandscape }
        // Upright and not half folded (open flat, or fully unfolded and held up), the Screen is the folded portrait one:
        // picture on top, the tools, the modifiers and the trackpad. The keyboard-and-trackpad laptop is only for the
        // laptop posture itself, the hinge partly open (Richard, 2026-11-25).
        else { kind = .closed }
        var p = ScreenPlan(kind: kind)
        switch kind {
        case .laptop:
            // The lid: the picture as wide as the display, set down on the hinge, the camera in the black above it.
            // With a real hinge the lid ends at it. Flat open there's none, and an imagined one at mid-height left black above
            // and below the picture (Richard, 2026-11-07: "still doesnt fill display"): the deck is laid from the foot up and
            // the picture takes everything above it, from the top of the display.
            // Only a hinge that's actually bent: lying flat, the inactive crease still reports, and the picture stopped at it
            // as if half open (2026-11-07: "it should react to how its folded").
            let real = fold.folded ? fold.crease.flatMap { $0.width >= $0.height ? $0 : nil } : nil
            let padWanted = macPad(keys: w - side * 2, room: .infinity).height, kbWanted: CGFloat = 190
            let deckTop = h - bottom - 8 - padWanted - 10 - kbWanted - 8 - 32 - 8
            let c = real ?? CGRect(x: 0, y: max(deckTop - 2, h * 0.4), width: w, height: 0)
            // The whole lid is the picture's space, filled edge to edge (the picture follows the pointer), never a fitted
            // picture with black above it (Richard, 2026-11-06: "fill the top screen").
            // From the very top in the laptop posture too: the band above was the status bar, and he holds the Duo folded
            // like a MacBook with the lid as the screen (2026-11-07: "its a folding phone", "be smarter its an iPhone Duo").
            let lidTop: CGFloat = 0
            p.picture = clear(CGRect(x: 0, y: lidTop, width: w, height: max(c.minY - (real == nil ? 0 : air) - lidTop, 1)))
            // The base: function row, the keyboard, and a trackpad centred under it like a MacBook's.
            let y0 = c.maxY + 8, base = h - bottom - 8 - y0
            p.fnRow = CGRect(x: side, y: y0, width: w - side * 2, height: 32)
            let kbHeight = min(190, base - 32 - 8 - 10 - 110)
            if kbHeight >= 130 {
                p.keyboard = CGRect(x: side, y: p.fnRow.maxY + 8, width: w - side * 2, height: kbHeight)
            } else {
                p.modRow = CGRect(x: side, y: p.fnRow.maxY + 6, width: w - side * 2, height: 40)
            }
            let above = max(p.keyboard.maxY, p.modRow.maxY, p.fnRow.maxY) + 10
            // A MacBook's trackpad, centred under the keys with palm rest either side: as wide as the keys was "way too
            // wide" (Richard, 2026-11-07), and the 16:10 pad at a fixed 72 % before it too small for gestures (2026-11-06),
            // so it's a MacBook's own share of the keys and as tall as that shape allows.
            let pad = macPad(keys: w - side * 2, room: max(h - bottom - 8 - above, 60))
            p.trackpad = CGRect(x: ((w - pad.width) / 2).rounded(), y: above, width: pad.width, height: pad.height)
            // Typing on the iPhone's keyboard: the Mac's keys and trackpad step aside rather than sit under it, the
            // function row (with the keyboard's own hide key) rides on top of it, and flat open the picture takes the
            // room above (it covered the trackpad and half the keys before, 2026-11-07).
            if keyboard > 0 {
                let fnY = max(h - keyboard - 8 - 32, (real?.maxY ?? 0) + 8)
                p.fnRow = CGRect(x: side, y: fnY, width: w - side * 2, height: 32)
                p.keyboard = .zero; p.modRow = .zero; p.trackpad = .zero
                if real == nil { p.picture = clear(CGRect(x: 0, y: 0, width: w, height: max(fnY - 8, 1))) }
            }
        case .closed:
            // The picture fills the width, as in build 204. Cutting it short of the camera's column left a black band down
            // the side with the row still under it (CI 836207d–1fa038d), smaller than what he has; the camera is only kept
            // clear when the tools can take that column instead (below).
            let pic = fitWidth(w, maxHeight: h * 0.5)
            p.picture = CGRect(x: (w - pic.width) / 2, y: top, width: pic.width, height: pic.height)
            p.fnRow = CGRect(x: side, y: p.picture.maxY + 8, width: w - side * 2, height: 32)
            p.modRow = CGRect(x: side, y: p.fnRow.maxY + 6, width: w - side * 2, height: 40)
            p.trackpad = CGRect(x: side, y: p.modRow.maxY + 10, width: w - side * 2, height: max(h - bottom - 8 - p.modRow.maxY - 10, 60))
            // Typing: the system keyboard comes up over the trackpad, the modifiers and arrows ride on top of it with the
            // function row above them, and the picture fits in what's left. The modifiers sat half under the keyboard
            // before, where it was taller than the room under the picture (2026-11-07).
            if keyboard > 0 {
                p.modRow.origin.y = h - keyboard - 46
                p.fnRow.origin.y = p.modRow.minY - 6 - 32
                let room = fitWidth(w, maxHeight: max(p.fnRow.minY - 8 - top, 60))
                p.picture = CGRect(x: (w - room.width) / 2, y: top, width: room.width, height: room.height)
                p.trackpad = .zero
            }
            // The cover's camera beside the picture: the function row's tools go up the side under it instead, Done at the
            // top, as the system's own side bar puts Back (Apple's HIG for iPhone Duo, "Vertical controls"), and the
            // picture takes the row's height back, filled to the camera's column with nothing black beside it. A column
            // can't hold every tool (a display without the camera, or too short while typing), the row stays as above.
            let lid = CGRect(x: 0, y: top, width: w, height: h * 0.5)
            if let o = fold.covered.first(where: { $0.intersects(lid) }) {
                let right = o.midX >= w / 2
                let colX = right ? o.minX : side, colW = right ? w - side / 2 - o.minX : o.maxX - side
                // The picture keeps the row's place under it: the modifiers stay where they were, or ride on the keyboard.
                let foot = keyboard > 0 ? p.modRow.minY - 6 : fitWidth(w, maxHeight: h * 0.5).height + top + 8 + 32
                // Clear of the display's rounded corner at the top. Where the camera leaves too few places beside the row's
                // height, the picture and its column grow down together, never past 70 % of the display (or into the
                // keys riding on the keyboard).
                let limit = keyboard > 0 ? foot : max(foot, top + h * 0.7)
                let col = CGRect(x: colX, y: top + 20, width: colW, height: max(limit - top - 20, 0))
                // A region that runs most of the side (the system's own side column on the cover) is kept clear of only
                // where the camera itself is, as the system's Back sits in that column under it; a small one, margins and all.
                let avoid = fold.covered.indices.map { i -> CGRect in
                    let r = fold.covered[i], core = i < fold.cores.count ? fold.cores[i] : r
                    return r.height > h * 0.4 && core.height <= h * 0.4 ? core.insetBy(dx: 0, dy: -6) : r
                }
                if let slots = Self.toolSlots(in: col, avoiding: avoid, count: ScreenTool.allCases.count), let last = slots.last {
                    let bottomY = max(foot, last.maxY)
                    p.tools = slots
                    p.fnRow = .zero
                    p.picture = CGRect(x: right ? 0 : o.maxX, y: top, width: right ? o.minX : w - o.maxX, height: bottomY - top)
                    if keyboard == 0 {
                        p.modRow.origin.y = p.picture.maxY + 6
                        p.trackpad = CGRect(x: side, y: p.modRow.maxY + 10, width: w - side * 2, height: max(h - bottom - 8 - p.modRow.maxY - 10, 60))
                    }
                }
                // The column can't hold the tools (the cover's is 84 pt wide, for eleven of them), so the picture ran the
                // full width with the camera's hole sitting on the Mac's top right corner, over whatever was there.
                // Instead the tools' row goes up beside the camera, in line with it, as a MacBook has its camera in the
                // bezel above the screen, and the picture starts under it at its full width: nothing of the Mac is under
                // the hole, no black band is left, and the trackpad gives up 34 pt, not the picture.
                if p.tools.isEmpty, let i = fold.covered.firstIndex(where: { $0.intersects(lid) }) {
                    let cam = i < fold.cores.count ? fold.cores[i] : o
                    let rowRight = right ? cam.minX - 6 : w - side, rowLeft = right ? side : cam.maxX + 6
                    if cam.minY >= top, cam.maxY < h * 0.2, rowRight - rowLeft >= 340 {
                        p.fnRow = CGRect(x: rowLeft, y: max(cam.midY - 16, top + 4), width: rowRight - rowLeft, height: 32)
                        let under = max(cam.maxY, p.fnRow.maxY) + 8
                        if keyboard > 0 {
                            let room = fitWidth(w, maxHeight: max(p.modRow.minY - 8 - under, 60))
                            p.picture = CGRect(x: (w - room.width) / 2, y: under, width: room.width, height: room.height)
                        } else {
                            p.picture = CGRect(x: (w - pic.width) / 2, y: under, width: pic.width, height: pic.height)
                            p.modRow.origin.y = p.picture.maxY + 6
                            p.trackpad = CGRect(x: side, y: p.modRow.maxY + 10, width: w - side * 2, height: max(h - bottom - 8 - p.modRow.maxY - 10, 60))
                        }
                    }
                }
            }
        case .book:
            // A MacBook opened across the fold: the left page is the screen alone, as large as the page allows; the right
            // page is the base, the function row, the full keyboard and a 16:10 trackpad centred under it. Both pages keep
            // one outer margin on every side, and neither has a dead band. Without a crease there's no book, only the closed
            // layout.
            guard let c = fold.crease else {
                return plan(area: area, fold: Fold(), aspect: aspect, top: top, bottom: bottom, keyboard: keyboard, force: .closed)
            }
            let head = top + side, foot = h - bottom - side, tall = max(foot - head, 1)
            // The base on the right page, stacked: function row, keyboard, trackpad.
            let left = c.maxX + air + side, width = max(w - side - left, 1)
            let fn: CGFloat = 32, gap: CGFloat = 8, padGap: CGFloat = 12
            // Five rows of keys at 34 pt with their gaps, shrinking to 30 pt rows before giving up the full keyboard.
            let kbFull: CGFloat = 190, kbMin: CGFloat = 170
            var padW = (width * 0.62).rounded(), padH = (padW * 10 / 16).rounded()
            let minPadH: CGFloat = 110
            var kbH = min(kbFull, tall - fn - gap - padGap - padH)
            if kbH < kbMin {
                // Smaller trackpad first, down to its floor, so the keyboard keeps its rows.
                padH = max(minPadH, tall - fn - gap - padGap - kbMin)
                padW = min(width, (padH * 16 / 10).rounded())
                kbH = min(kbFull, tall - fn - gap - padGap - padH)
            }
            var deck: CGFloat
            if kbH >= kbMin {
                // Room left grows the trackpad only up to about 72 % of the keyboard's width, so it reads as a MacBook's and
                // never outweighs the keys; anything more becomes even margin above and below the deck.
                let spare = tall - fn - gap - kbH - padGap - padH
                let capW = (width * 0.72).rounded()
                if spare > 0 { padH = min(padH + spare, (capW * 10 / 16).rounded()); padW = (padH * 16 / 10).rounded() }
                deck = fn + gap + kbH + padGap + padH
                let y0 = head + max(tall - deck, 0) / 2
                p.fnRow = CGRect(x: left, y: y0, width: width, height: fn)
                p.keyboard = CGRect(x: left, y: p.fnRow.maxY + gap, width: width, height: kbH)
                // As wide as the keys and down to the margin: gestures need the room more than the pad needs MacBook
                // proportions (2026-11-06).
                p.trackpad = CGRect(x: left, y: p.keyboard.maxY + padGap, width: width, height: max(foot - p.keyboard.maxY - padGap, padH))
            } else {
                // Too short for the full keyboard: the modifier and arrow row, and the trackpad takes the rest.
                let mod: CGFloat = 40
                padH = min(tall - fn - gap - mod - padGap, (width * 10 / 16).rounded())
                padW = (padH * 16 / 10).rounded()
                deck = fn + gap + mod + padGap + padH
                let y0 = head + max(tall - deck, 0) / 2
                p.fnRow = CGRect(x: left, y: y0, width: width, height: fn)
                p.modRow = CGRect(x: left, y: p.fnRow.maxY + gap, width: width, height: mod)
                p.trackpad = CGRect(x: left, y: p.modRow.maxY + padGap, width: width, height: max(foot - p.modRow.maxY - padGap, 60))
            }
            // The screen on the left page, level with the base: its top on the function row's, its edge the same margin
            // from the display's bare edge as the deck keeps on its right (it floated centred, its top below the keys and
            // nearer the edge, 2026-11-08). Fitted whole to the page inside that margin, whichever way it binds.
            let page = clear(CGRect(x: side, y: p.fnRow.minY, width: max(c.minX - air - side * 2, 1), height: max(foot - p.fnRow.minY, 1)))
            let pic = fitWidth(page.width, maxHeight: page.height)
            p.picture = CGRect(x: page.minX, y: page.minY, width: pic.width, height: pic.height)
        case .closedLandscape, .flatLandscape:
            // The dock lives in the black under the picture, never over the Mac's own Dock.
            let dock: CGFloat = 52
            if keyboard > 0 {
                // Typing: the dock (with the key that hides the keyboard) rides on top of the system keyboard and the
                // picture fits whole above it. The dock stayed at the foot under the keyboard, so nothing could put the
                // keyboard away, and it covered the picture's lower part (Richard, 2026-11-10, open flat).
                let dockY = max(h - keyboard - dock - 4, 0)
                p.picture = fitted(in: clear(CGRect(x: 0, y: 0, width: w, height: max(dockY - 4, 1))))
                p.dock = CGRect(x: 0, y: dockY, width: w, height: dock)
                p.crease = kind == .flatLandscape ? fold.crease : nil
                return p
            }
            // Open flat too, the picture is fitted in the space above the dock, never under it (it took the display's whole
            // height there, and where that left under 56 pt the dock lay over the Mac's own bottom edge). Whole, against
            // the top, centred across; the dock centred in what's left under it.
            // The Mac's picture has the whole display, centred (Richard, 2026-12-03: "I'd prefer full screen on the Mac
            // when in this view"); the keys float over its foot and fade away (dock, showControls).
            // Where the band the Mac's shape leaves under it holds the keys (open flat 76 pt, folded sideways 95), the
            // picture sits against the top and the keys stay in the band, covering nothing and never straddling the
            // picture's edge (11-11 "look at the bar"); only where it can't do they float over the foot and fade.
            // The keys keep clear of the cover's camera as the picture does.
            let space = clear(CGRect(x: 0, y: 0, width: w, height: h))
            let whole = fitted(in: space)
            let band = space.maxY - whole.maxY
            if band >= dock + 12 {
                p.picture = whole
                // The band runs the display's whole width, kept clear of the camera itself, not of the side column the
                // system reserves the length of the cover (gate 12-09: on its side the arrows and return stopped 84 pt
                // short of the right edge, beside an empty column, out of the thumb's reach). As the upright tools
                // column does (cores, above).
                let row = CGRect(x: 0, y: whole.maxY + (band - dock) / 2, width: w, height: dock)
                p.dock = clearOf(row, fold.cores.map { $0.insetBy(dx: -6, dy: -6) })
            } else {
                p.picture = whole.offsetBy(dx: 0, dy: max((space.height - whole.height) / 2, 0))
                p.dock = clear(CGRect(x: space.minX, y: max(h - dock - 10, 0), width: space.width, height: dock))
                p.dockOverlay = true
            }
            p.crease = kind == .flatLandscape ? fold.crease : nil
        }
        return p
    }

    // Places for the Screen's tools down a side column, top first, two to a row where it's wide enough, every row clear of
    // the regions covering the display. Nil when they don't all fit.
    static func toolSlots(in col: CGRect, avoiding covered: [CGRect], count: Int) -> [CGRect]? {
        let size: CGFloat = 34, gap: CGFloat = 6
        guard col.width >= size, col.height >= size else { return nil }
        let perRow = max(1, min(2, Int((col.width + gap) / (size + gap))))
        let rowW = CGFloat(perRow) * size + CGFloat(perRow - 1) * gap
        let x0 = (col.minX + (col.width - rowW) / 2).rounded()
        var slots: [CGRect] = [], y = col.minY
        while y + size <= col.maxY, slots.count < count {
            let row = CGRect(x: x0, y: y, width: rowW, height: size)
            if let hit = covered.first(where: { $0.intersects(row) }) { y = hit.maxY + gap; continue }
            for i in 0..<perRow where slots.count < count {
                slots.append(CGRect(x: x0 + CGFloat(i) * (size + gap), y: y, width: size, height: size))
            }
            y += size + gap
        }
        return slots.count == count ? slots : nil
    }

    // The trackpad under the keys: 72 % of their width, 1.56 wide to 1 high, or as tall as the base has room for. A MacBook
    // Pro 14's own share (54 %) left it "a bit small" on a phone (Richard, 2026-11-10), with palm rest he has no palms
    // for; the deck's full width was "way too wide" (2026-11-07). Open upright the picture gives up the height it takes.
    static func macPad(keys: CGFloat, room: CGFloat) -> CGSize {
        let w = (keys * 0.72).rounded(), hgt = (w / 1.56).rounded()
        return CGSize(width: w, height: min(hgt, max(room, 60)))
    }

    @ViewBuilder func stage(_ p: ScreenPlan, area: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            // The picture's space is seen from the first layout with a real size: the picture already held, or the
            // waiting sign, where both will stay. Only the controls around it wait to be placed (it waited too, and a
            // quick picture left half a second of bare black, the designer's fourth review).
            place(canvas(always: p.kind != .flatLandscape && p.kind != .closedLandscape), p.picture)
            Group {
                // Where there's a trackpad, the picture is one too: a finger glides the pointer, taps click, two fingers scroll
                // and pinch zooms, so the whole screen is the control surface, not only the pad (Richard, 2026-11-06: "more
                // integrated control").
                if p.kind == .laptop || p.kind == .book || p.kind == .closed { place(pictureSurface, p.picture) }
                // The first-use card sits over the picture's touch surface, so its Got it can be pressed: under it, the picture
                // took the tap as a click on the Mac and the card could never be put away.
                if showHint, screen.hasPicture { place(gestureHint, p.picture) }
                place(functionRow(tight: p.fnRow.width > 0 && p.fnRow.width < 400, atTop: p.fnRow.minY < p.picture.minY, anchored: p.fnRow.width > 1), p.fnRow)
                // Folded beside the camera, the same tools down the side, each in its own place.
                ForEach(Array(zip(ScreenTool.allCases, p.tools)), id: \.0) { t, r in
                    tool(t, anchored: true).frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
                }
                place(MacKeyboardView(keys: keys), p.keyboard)
                place(modifierRow, p.modRow)
                place(trackpad, p.trackpad)
                if p.dockOverlay { controlsReveal(area, crease: p.crease) }
                place(dock(p.dock.width, crease: p.crease.map { $0.offsetBy(dx: -p.dock.minX, dy: 0) }, anchored: p.dock.width > 1, overlay: p.dockOverlay), p.dock)
            }
            .opacity(placed ? 1 : 0)
            // The one field the system keyboard types into, wherever its button is.
            KeyCatcher(active: $typing, onText: typeText, onDelete: { keys.tap(MacKey.delete) })
                .frame(width: 1, height: 1).opacity(0.01)
        }
        .frame(width: area.width, height: area.height, alignment: .topLeading)
        .overlayPreferenceValue(PanelAnchorKey.self) { panelHost($0, plan: p) }
        // Not while the Screen is opening: its first layout is of an empty display (0 × 0, then the real size a moment
        // later, then the camera's and hinge's regions), and moving from that one to the real one grew every part out of
        // the top-left corner. The parts are simply put in place until the display has been its real size for a moment.
        // And only for what's meant to move: the system keyboard coming or going, and a change of posture. The camera's
        // region reaching the plan a second after opening, or the Mac's picture changing shape, re-places the parts
        // without a glide (the tools' row flew up the cover on every open, the designer's second review).
        // Nor when the display itself turned (open flat, landscape to upright and back): the parts slid over each other
        // for a third of a second after the turn (the designer's fourth review). The new plan is simply there.
        .animation(settled && !regionSeen.turned(area) ? planMotion : nil, value: PlanMove(kind: p.kind, keyboard: keyboardHeight > 0))
        // Nothing of the controls is seen in the opening's first layouts (an empty display, then one without its
        // regions): they appear once the plan has held still for a moment (the opacity inside, above).
        .task(id: p) {
            guard area.width > 1, area.height > 1, !settled else { return }
            // Open flat sideways, not before the hinge is known: the dock splits about it (the 0.6 s below still shows
            // everything on a display that has none).
            if p.kind == .flatLandscape, p.crease == nil { return }
            if !placed {
                try? await Task.sleep(nanoseconds: 120_000_000)
                guard !Task.isCancelled else { return }
                placed = true
            }
            try? await Task.sleep(nanoseconds: 700_000_000)
            if !Task.isCancelled { settled = true }
        }
        // Never left unseen or unmoving by a plan that keeps changing: both are on within a second and a half regardless.
        .task {
            try? await Task.sleep(nanoseconds: 600_000_000); placed = true
            try? await Task.sleep(nanoseconds: 900_000_000); settled = true
        }
    }
    struct PlanMove: Equatable { var kind: ScreenPlan.Kind; var keyboard: Bool }
    func place<V: View>(_ v: V, _ r: CGRect) -> some View {
        Placed(content: v, rect: r)
    }

    // MARK: The function row
    // Where a MacBook's function keys are: the Mac's own shortcuts on the left, this screen's tools and Done on the right.
    // `tight`: beside the cover's camera the row is 370 pt, not 446, so its gaps and its keys' least width come in a little.
    // `atTop`: the row is above the picture, so what a tool says (the clipboard's message) goes under it, not off the display.
    func functionRow(tight: Bool, atTop: Bool = false, anchored: Bool = false) -> some View {
        HStack(spacing: tight ? 3 : 5) {
            ForEach([ScreenTool.app, .terminal, .key1, .key2, .key3], id: \.self) { tool($0, tight: tight, anchored: anchored) }
            Spacer(minLength: tight ? 2 : 6)
            ForEach([ScreenTool.keyboard, .copy, .paste, .aux, .fit, .done], id: \.self) { tool($0, below: atTop) }
        }
    }
    var showsFit: Bool { zoomed || fillZoom > 1.01 }
    @ViewBuilder func tool(_ t: ScreenTool, tight: Bool = false, below: Bool = false, anchored: Bool = false) -> some View {
        switch t {
        case .key1, .key2, .key3:
            let i = t == .key1 ? 0 : t == .key2 ? 1 : 2, ks = context.keys
            // An app with fewer keys (the Console has none) leaves the place empty rather than a key that does nothing.
            if i < ks.count { let k = ks[i]; fnKey(k.label, k.icon, k.a11y, tight: tight) { keys.tap(k.sym, with: k.mods) } }
        case .app: appButton(side: nil, tight: tight, anchored: anchored)
        // Terminal, opened on the Mac. A window glyph here sent App Exposé, which he read as Terminal and got every window
        // instead (Richard, 2026-11-07: "terminal button works like show all windows button"). App Exposé is still
        // three fingers down.
        case .terminal: fnKey("", "apple.terminal", "Open Terminal", tight: tight) { openTerminal() }
        case .keyboard: toolButton(typing ? "keyboard.chevron.compact.down" : "keyboard", typing ? "Hide keyboard" : "Dictate or type", on: typing, compact: true) { typing.toggle() }
        case .copy: clipButton(paste: false, compact: true, below: below)
        case .paste: clipButton(paste: true, compact: true, below: below)
        case .aux:
            if pencilSeen { toolButton("pencil.and.scribble", writing ? "Stop writing" : "Write with Pencil", on: writing, compact: true) { writing.toggle() } }
            else { toolButton("magnifyingglass", "Spotlight", compact: true) { keys.tap(MacKey.space, with: [MacKey.command]) } }
        case .fit: if showsFit { toolButton(fitIcon, fitLabel, compact: true) { fitScreen() } }
        case .done: toolButton("xmark", "Done", on: true, compact: true) { model.screenOpen = false }
        }
    }
    func fnKey(_ label: String, _ icon: String?, _ a11y: String, tight: Bool = false, action: @escaping () -> Void) -> some View {
        Button { tick(.light); action() } label: {
            Group {
                if let icon { Image(systemName: icon).font(.system(size: 13, weight: .semibold)) }
                else { Text(label).font(.system(size: 12, weight: .semibold)) }
            }
            .frame(minWidth: tight ? 27 : 30, maxWidth: 44, minHeight: 32).contentShape(Rectangle())
        }
        .buttonStyle(MacKeyStyle()).accessibilityLabel(a11y)
    }
    // The Mac opens it by name; a Mac that can't (an older dashboard) gets it through Spotlight, as he'd type it.
    func openTerminal() {
        let api = model.api
        Task {
            // The new window, zoomed to once the Mac has it in front (followSoon).
            do { try await api.action("app-open", ["name": "Terminal"]); followSoon("com.apple.Terminal") } catch {
                keys.tap(MacKey.space, with: [MacKey.command])
                try? await Task.sleep(nanoseconds: 450_000_000)
                typeText("Terminal\n")
            }
        }
    }
    // The build's check of a pinch on the picture: two fingers spreading from the middle to 1.8 times, then let go, so the
    // shot shows the picture zoomed in and staying there (pose "screenpinch").
    func pinchDemo() {
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            let c = CGPoint(x: canvasSize.width * 0.35, y: canvasSize.height * 0.4)
            pinch(.began, 1, c)
            for i in 1...20 { pinch(.changed, 1 + 0.8 * CGFloat(i) / 20, c); try? await Task.sleep(nanoseconds: 16_000_000) }
            pinch(.ended, 1.8, c)
        }
    }
    // A tool has a key's face, the size of the row it sits in: the same plate as the keys beside it, in every posture.
    // There were three faces in one bar (plated keys, bare glyphs, a grey circle for Done) and a fourth, dark circles,
    // folded (the designer's third review: "the bar is one family"). `on` (Done, the keyboard while it's up) is a
    // brighter plate of the same shape.
    // `side`: the dock's own size for a tool, so everything in it is one height (its tools were 44 pt beside 40 pt keys).
    func toolButton(_ icon: String, _ a11y: String, on: Bool = false, tint: Color = .white, compact: Bool = false, side given: CGFloat? = nil, action: @escaping () -> Void) -> some View {
        let side: CGFloat = given ?? (compact ? 32 : 44)
        return Button { tick(.light); action() } label: {
            Image(systemName: icon).font(.system(size: compact ? 14 : 15, weight: .semibold))
                .frame(width: side, height: side)
                .contentShape(Rectangle())
        }
        .buttonStyle(ToolPlateStyle(on: on)).foregroundStyle(tint).accessibilityLabel(a11y).accessibilityAddTraits(on ? .isSelected : [])
    }
    var zoomed: Bool { zoom > 1.01 }
    // The zoom that fills the space: the Mac's picture covers it edge to edge, cropped along one side.
    var fillZoom: CGFloat {
        guard padLayout, screen.size.width > 0, screen.size.height > 0, canvasSize.width > 0, fit > 0 else { return 1 }
        return max(1, max(canvasSize.width / screen.size.width, canvasSize.height / screen.size.height) / fit)
    }
    // Filled again whenever the space or the Mac's picture changes size, with the pointer kept in view.
    func applyFill() {
        // Zoomed to a window, the window decides the zoom (zoomTo), not the fill.
        if followWindow { pan = clampedPan(pan); return }
        guard filling else { pan = clampedPan(pan); return }
        if abs(zoom - fillZoom) > 0.001 { zoom = fillZoom }
        pan = clampedPan(pan)
        keepPointerInView()
    }
    // Fill and fit, in turn: the button shows whichever isn't on now.
    func fitScreen() {
        followWindow = false
        withAnimation(Motion.quick) {
            if filling || zoom > fillZoom + 0.01 { filling = false; zoom = 1; pan = .zero }
            else { filling = true; applyFill() }
        }
    }
    var fitIcon: String { zoomed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right" }
    var fitLabel: String { zoomed ? "Fit the whole screen" : "Fill the space" }

    // MARK: Clipboard
    // Copy and Paste carry text between the two clipboards. Done is a tick on the button itself, for a moment; a failure
    // says why, right at the button.
    func clipButton(paste: Bool, compact: Bool = false, side: CGFloat? = nil, below: Bool = false) -> some View {
        let state = paste ? pasteState : copyState
        let icon: String
        switch state {
        case .done: icon = "checkmark"
        case .failed: icon = "exclamationmark.triangle"
        default: icon = paste ? "doc.on.clipboard" : "doc.on.doc"
        }
        // Nothing on this iPhone's clipboard isn't a failure: Paste just sits dimmed until there is.
        let empty = paste && !phoneHasText
        return toolButton(icon, paste ? "Paste the iPhone’s clipboard on the Mac" : "Copy from the Mac to the iPhone",
                          tint: state == .done ? macBlue : state.failed ? .red : .white, compact: compact, side: side) {
            if paste { pasteFromPhone() } else { copyToPhone() }
        }
        .disabled(empty)
        .opacity(state == .working || empty ? 0.45 : 1)
        .contentTransition(.symbolEffect(.replace))
        .animation(Motion.quick, value: state)
        // Centred above its button, nudged in only as far as it takes to stay 12 pt clear of the display's edges.
        .overlay(alignment: below ? .bottom : .top) {
            if case .failed(let message) = state {
                EdgeClamped {
                    Text(message).font(.caption.weight(.medium)).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Color.red.opacity(0.9), in: Capsule())
                        .fixedSize()
                }
                .offset(y: below ? 40 : -48)
                .transition(.opacity)
                .allowsHitTesting(false)
            }
        }
    }
    func setClip(_ paste: Bool, _ state: ClipState) {
        if paste { pasteState = state } else { copyState = state }
        clipClear[paste]?.cancel()
        guard state != .working, state != .idle, model.pose != "screenclip" else { return }
        let wait: UInt64 = state == .done ? 1_400_000_000 : 3_500_000_000
        clipClear[paste] = Task {
            try? await Task.sleep(nanoseconds: wait)
            if !Task.isCancelled { if paste { pasteState = .idle } else { copyState = .idle } }
        }
    }
    // ⌘C on the Mac, then what it copied onto this iPhone.
    func copyToPhone() {
        guard copyState != .working else { return }
        setClip(false, .working)
        let api = model.api
        Task {
            let before: (text: String, count: Int?)
            do { before = try await api.clipboardState() } catch { setClip(false, .failed("Couldn’t reach the Mac")); return }
            screen.key(0x63, with: [MacKey.command])
            // The Mac takes a moment to copy. A copy is the Mac's clipboard changing, by its own count, which rises even
            // when the same text is copied again: with nothing selected it stays as it was, and handing that over said
            // "done" for a copy that never happened. (A bridge that doesn't send the count yet: any text is handed over,
            // as before.)
            var text: String?
            for _ in 0..<8 {
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard let now = try? await api.clipboardState() else { continue }
                if now.text != before.text || (now.count != nil && now.count != before.count) { text = now.text; break }
            }
            if text == nil, before.count == nil { text = before.text }
            guard let text, !text.isEmpty else { setClip(false, .failed("Nothing new was copied on the Mac")); return }
            #if canImport(UIKit)
            UIPasteboard.general.string = text
            #endif
            tick(.light)
            setClip(false, .done)
        }
    }
    func checkPhoneClipboard() {
        #if canImport(UIKit)
        phoneHasText = UIPasteboard.general.hasStrings || model.pose == "screenclip"
        #endif
    }
    // This iPhone's clipboard onto the Mac's, then ⌘V.
    func pasteFromPhone() {
        guard pasteState != .working else { return }
        #if canImport(UIKit)
        guard UIPasteboard.general.hasStrings else { phoneHasText = false; return }
        guard let text = UIPasteboard.general.string, !text.isEmpty else { setClip(true, .failed("Paste wasn’t allowed")); return }
        #else
        let text = ""
        #endif
        setClip(true, .working)
        let api = model.api
        Task {
            do {
                try await api.setClipboard(text)
                screen.key(0x76, with: [MacKey.command])
                tick(.light)
                setClip(true, .done)
            } catch { setClip(true, .failed("Couldn’t reach the Mac")) }
        }
    }

    // MARK: The picture
    // Scale that fits the Mac in the space, before any zoom. The space is the Mac's own shape, so this fills it.
    var fit: CGFloat {
        guard screen.size.width > 0, canvasSize.width > 0 else { return 1 }
        return min(canvasSize.width / screen.size.width, canvasSize.height / screen.size.height)
    }
    func macPoint(_ p: CGPoint) -> CGPoint {
        let s = fit * zoom
        guard s > 0 else { return .zero }
        return CGPoint(x: (p.x - canvasSize.width / 2 - pan.width) / s + screen.size.width / 2,
                       y: (p.y - canvasSize.height / 2 - pan.height) / s + screen.size.height / 2)
    }
    func viewPoint(_ m: CGPoint) -> CGPoint {
        let s = fit * zoom
        return CGPoint(x: (m.x - screen.size.width / 2) * s + canvasSize.width / 2 + pan.width,
                       y: (m.y - screen.size.height / 2) * s + canvasSize.height / 2 + pan.height)
    }
    func clampedPan(_ p: CGSize) -> CGSize {
        let overW = max(0, screen.size.width * fit * zoom - canvasSize.width) / 2
        let overH = max(0, screen.size.height * fit * zoom - canvasSize.height) / 2
        return CGSize(width: max(-overW, min(overW, p.width)), height: max(-overH, min(overH, p.height)))
    }
    // Measured only for the build's shot: how many pictures reach the display, and how many the Mac sent, each second.
    // The frame-rate badge is for the build's shots and debug builds only: its words are plumbing (2026-11-13).
    var measuring: Bool {
        #if DEBUG
        return model.pose == "screenfps" || UserDefaults.standard.bool(forKey: "showFPS")
        #else
        return model.pose == "screenfps"
        #endif
    }
    var showHint: Bool { model.pose == "screenhint" || (model.pose.isEmpty && !gesturesSeen) }

    // `always`: the pointer stays in view, as on a laptop, where there's a trackpad. Touched directly, it shows for a
    // moment after each touch.
    func canvas(always: Bool) -> some View {
        Color.black
            .overlay {
                // Drawn from the space it's actually given, not from a remembered size, so a new posture never leaves it
                // blank. The layer takes each new picture on the next display refresh.
                GeometryReader { geo in
                    if screen.hasPicture, screen.size.width > 0, geo.size.width > 0 {
                        let f = min(geo.size.width / screen.size.width, geo.size.height / screen.size.height)
                        ScreenLayer(screen: screen, onRate: measuring ? { frames, updates in rate = (frames, updates) } : nil)
                            .frame(width: screen.size.width * f, height: screen.size.height * f)
                            .scaleEffect(zoom)
                            .offset(pan)
                            .position(x: geo.size.width / 2, y: geo.size.height / 2)
                            .allowsHitTesting(false)
                    }
                }
            }
            .overlay {
                // The Mac's own pointer, drawn here at once rather than waiting for it to come back in the picture.
                if screen.hasPicture, observed.pictureShown {
                    CursorOverlay(screen: screen, pad: pad,
                                  map: CursorMap(scale: fit * zoom, pan: pan, canvas: canvasSize, mac: screen.size, always: always),
                                  image: observed.cursorImage, hotspot: observed.cursorHotspot)
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                TouchSurface(
                    mode: .picture,
                    onTap: { p in
                        // Where the finger is, worked out before anything moves: zoomed in, bump() used to slide the
                        // view back to the old pointer first, so the click landed somewhere else and the view jumped.
                        let m = macPoint(p)
                        bump(follow: false)
                        screen.click(x: Int(m.x), y: Int(m.y))
                        keys.consume()
                        tick(.light)
                    },
                    onTwoFingerTap: { p in
                        let m = macPoint(p)
                        bump(follow: false)
                        learnedRightClick()
                        screen.click(x: Int(m.x), y: Int(m.y), right: true)
                        keys.consume()
                        tick(.medium)
                    },
                    onSmartZoom: { p in smartZoom(around: p) },
                    onLongPress: { p in
                        let m = macPoint(p)
                        bump(follow: false)
                        screen.click(x: Int(m.x), y: Int(m.y), right: true)
                        keys.consume()
                        tick(.medium)
                    },
                    onDrag: { phase, location, delta in directDrag(phase, location, delta) },
                    onScroll: { d, step in scroll(d, step, onPicture: true) },
                    onPinch: { phase, scale, center in pinch(phase, scale, center) },
                    onSwipe: { swipe($0) },
                    onPencil: { pencil($0, $1) },
                    onPencilMove: { pencilPoint($0) },
                    onPencilSecondary: { pencilSecondary($0) },
                    writing: writing,
                    onWrite: { scribbled($0) }
                )
            }
            .overlay { status }
            .overlay(alignment: .top) {
                if let askNote {
                    Text(askNote).font(.caption.weight(.medium)).foregroundStyle(.white).multilineTextAlignment(.center)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Color.red.opacity(0.9), in: Capsule())
                        .padding(.horizontal, 12)
                        // Under "Reconnecting…" when both are up.
                        .padding(.top, screen.phase == .reconnecting && screen.slowReconnect ? 50 : 10)
                        .transition(.opacity).allowsHitTesting(false)
                        .accessibilityIdentifier("screen.note")
                }
            }
            .overlay(alignment: .topLeading) { if measuring { rateBadge } }
            .clipped()
            // Following a window, a new posture zooms to it again in its new space.
            .onGeometryChange(for: CGSize.self) { $0.size } action: { canvasSize = $0; applyFill(); if followWindow, let w = front.now?.frontWindow { zoomTo(w) } }
            .onChange(of: always, initial: true) { _, a in
                padLayout = a
                if !a, filling, zoom > 1.001 { zoom = 1; pan = .zero } else { applyFill() }
            }
            .onChange(of: screen.size) { _, _ in applyFill() }
    }
    var rateBadge: some View {
        let rtt = observed.pingRTT.map { " · \(Int($0.rounded())) ms" } ?? ""
        let t = screen.timings
        let f = { (v: Double?) in v.map { String(format: "%.1f s", $0) } ?? "–" }
        let first = t.map { " · \($0.video ? "video" : "\($0.deep ? 32 : 16)-bit"), in \(f($0.signedIn)), first \(f($0.firstPixels)), whole \(f($0.firstPicture)), \($0.firstBytes / 1024) KB" } ?? ""
        return Text("\(rate.frames) fps shown · \(rate.updates) sent by the Mac · \(RemoteScreen.pipeline) in flight\(rtt) · \(observed.movesPerSecond) moves/s\(first)")
            .font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.black.opacity(0.7), in: Capsule())
            .padding(8)
            .allowsHitTesting(false)
    }
    // A finger on the picture: moves the view when zoomed in, and otherwise holds the mouse down and drags, from where
    // the finger first landed.
    func directDrag(_ phase: TouchPhase, _ location: CGPoint, _ delta: CGSize) {
        if zoom > 1.001 {
            if phase == .began { followWindow = false }
            if phase == .changed { pan = clampedPan(CGSize(width: pan.width + delta.width, height: pan.height + delta.height)) }
            // A drag that began before the picture was zoomed (a second finger, or the view following a window) still
            // lets go of the Mac's mouse button when the finger lifts.
            if phase == .ended, dragPressed { dragPressed = false; screen.hold(false); keys.consume() }
            return
        }
        switch phase {
        case .began:
            dragPressed = true
            let m = macPoint(location); bump(follow: false); screen.move(to: m); screen.hold(true); tick(.light)
        case .changed:
            let m = macPoint(location); bump(follow: false); screen.moveCoalesced(to: m)
        case .ended:
            dragPressed = false; screen.hold(false); keys.consume()
        }
    }
    func pinch(_ phase: TouchPhase, _ scale: CGFloat, _ center: CGPoint) {
        switch phase {
        case .began: zoomBase = zoom; panBase = pan; followWindow = false
        case .changed:
            let next = max(1, min(8, zoomBase * scale))
            // The spot between the fingers stays where it is.
            let cx = center.x - canvasSize.width / 2, cy = center.y - canvasSize.height / 2
            let k = next / zoomBase
            zoom = next
            pan = clampedPan(CGSize(width: cx - (cx - panBase.width) * k, height: cy - (cy - panBase.height) * k))
        case .ended:
            // Let go near the fill, it settles on it; pinched out to the whole screen, the fill is off until asked for.
            if abs(zoom - fillZoom) < 0.08 { withAnimation(Motion.quick) { filling = true; zoom = fillZoom; pan = clampedPan(pan) } }
            else if zoom < fillZoom { filling = false; if zoom < 1.05 { withAnimation(Motion.quick) { zoom = 1; pan = .zero } } }
        }
    }
    // Two fingers tapped twice on the picture: in on that spot, or back out, as smart zoom does on a Mac.
    func smartZoom(around p: CGPoint) {
        tick(.light)
        withAnimation(Motion.quick) {
            if zoom > max(1, filling ? fillZoom : 1) + 0.05 {
                zoom = filling ? fillZoom : 1; pan = clampedPan(filling ? pan : .zero)
            } else if let w = front.now?.windows.first(where: { macRect($0).contains(macPoint(p)) }) {
                // On a window: in to that window, as a Mac's smart zoom fits what's under the fingers.
                followWindow = false
                zoomTo(w)
                return
            } else {
                let next: CGFloat = 2.2
                let cx = p.x - canvasSize.width / 2, cy = p.y - canvasSize.height / 2
                let k = next / zoom
                let target = CGSize(width: cx - (cx - pan.width) * k, height: cy - (cy - pan.height) * k)
                zoom = next
                pan = clampedPan(target)
            }
        }
    }
    // Two fingers move the page with them, in points and with their phases, as a Mac's own trackpad sends them: 1:1,
    // rubber-banding at the ends, swiping between pages, and gliding on as momentum after a flick. On the picture exactly
    // as far as the fingers went over it; on the trackpad about as far as a Mac's own, which adds its own acceleration.
    func scroll(_ d: CGSize, _ step: ScrollStep, onPicture: Bool) {
        // On the picture the fingers are where the scroll is: the view stays put (it slid to the old pointer).
        bump(follow: !onPicture)
        let perPoint = onPicture ? 1 / max(fit * zoom, 0.05) : max(screen.size.width, 1) / max(pad.width, 1) * 0.9
        let k = Double(perPoint) * (MacPrefs.naturalScroll ? 1 : -1)
        let dx = Double(d.width) * k, dy = Double(d.height) * k
        switch step {
        case .began: screen.pixelScroll(dx: dx, dy: dy, phase: .began, momentum: .none)
        case .changed: screen.pixelScroll(dx: dx, dy: dy, phase: .changed, momentum: .none)
        case .ended: screen.pixelScroll(dx: 0, dy: 0, phase: .ended, momentum: .none); keys.used()
        case .momentumBegan: screen.pixelScroll(dx: dx, dy: dy, phase: .none, momentum: .began)
        case .momentum: screen.pixelScroll(dx: dx, dy: dy, phase: .none, momentum: .changed)
        case .momentumEnded: screen.pixelScroll(dx: 0, dy: 0, phase: .none, momentum: .ended); keys.consume()
        }
        if step == .ended { keys.consume() }
    }
    // Three fingers, four, and two in from the edge: the Mac's own gestures, as its keyboard shortcuts.
    func swipe(_ s: MacSwipe) {
        bump(); tick(.medium)
        switch s {
        case .up: keys.tap(MacKey.up, with: [MacKey.control])
        case .down: keys.tap(MacKey.down, with: [MacKey.control])
        // Fingers to the left bring in the space on the right, as on the Mac.
        case .left: keys.tap(MacKey.right, with: [MacKey.control])
        case .right: keys.tap(MacKey.left, with: [MacKey.control])
        case .back: keys.tap(0x5b, with: [MacKey.command])
        case .forward: keys.tap(0x5d, with: [MacKey.command])
        case .desktop: keys.tap(MacKey.f11)
        case .notifications: askMac("notification-center", orSay: "The Mac didn’t open Notification Centre")
        case .launchpad:
            // Launchpad (Apps on Tahoe) has no shortcut a remote key reaches, so the Mac opens it; F4 if it can't.
            let api = model.api
            Task {
                do { try await api.action("show-apps") } catch { screen.key(MacKey.f4) }
            }
        }
    }
    // One finger on the trackpad, as GestureClassifier reads it.
    func track(_ o: GestureClassifier.Out) {
        switch o {
        case .move(let d):
            bump()
            screen.moveCoalesced(to: CGPoint(x: screen.cursor.x + d.width, y: screen.cursor.y + d.height))
        case .button(let down):
            bump(); screen.hold(down)
            if !down { keys.consume() }
        case .rightClick:
            bump(); learnedRightClick(); screen.clickHere(right: true); keys.consume()
        case .haptic(let h): tick(h)
        }
    }
    // A touch: the pointer shows (where it isn't always shown), and comes back into view if zoomed in.
    // `follow: false` where the finger itself is on the picture (open flat, on its side): the pointer goes to the finger.
    func bump(follow: Bool = true) {
        pad.lastTouch = Date().timeIntervalSinceReferenceDate
        if follow { keepPointerInView() }
    }
    // Zoomed or filling, the view slides so the pointer stays at least 40 pt inside it.
    func keepPointerInView() {
        guard zoom > 1.001 else { return }
        let at = viewPoint(screen.cursor), margin: CGFloat = 40
        var next = pan
        if at.x < margin { next.width += margin - at.x }
        if at.x > canvasSize.width - margin { next.width -= at.x - (canvasSize.width - margin) }
        if at.y < margin { next.height += margin - at.y }
        if at.y > canvasSize.height - margin { next.height -= at.y - (canvasSize.height - margin) }
        let clamped = clampedPan(next)
        if abs(clamped.width - pan.width) > 0.5 || abs(clamped.height - pan.height) > 0.5 { pan = clamped }
    }
    func tick(_ style: ScreenHaptic) { ScreenHaptics.play(style) }
    func learnedRightClick() {
        if padTip, model.pose != "screenpadtip" { withAnimation(Motion.fade) { padTip = false } }
        if !rightClickLearned, model.pose.isEmpty { withAnimation(Motion.fade) { rightClickLearned = true } }
    }
    // Once per Screen session, for the first three: up for 4 s, then it fades. The build's "screenpadtip" pose holds it up
    // for its shot; every other pose shows the pad clean.
    func showPadTip() {
        guard !padTipAsked else { return }
        padTipAsked = true
        if model.pose == "screenpadtip" { padTip = true; return }
        guard model.pose.isEmpty, !rightClickLearned, padTipSessions < 3 else { return }
        padTipSessions += 1
        padTip = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            withAnimation(.easeOut(duration: 0.6)) { padTip = false }
        }
    }
    // The first touch of the pad means he's found it: the tip makes way. Read on every sample, so it only writes once.
    func padTouched() { if padTip, model.pose.isEmpty { withAnimation(Motion.fade) { padTip = false } } }

    // MARK: First use
    // Once, the first time the screen opens: what the fingers do, in the Mac's own words. Gone for good on Got it.
    var gestureHint: some View {
        let rows: [(String, String, String)] = [
            ("hand.draw", "Two fingers", "Scroll"),
            ("hand.tap", "Tap with two fingers", "Right click"),
            ("hand.point.up.left", "Tap, then drag", "Drag"),
            ("hand.point.down", "Press and hold, then move", "Click and drag"),
            ("rectangle.3.group", "Three or four fingers up", "Mission Control"),
            ("macwindow", "Three or four fingers down", "App Exposé"),
            ("rectangle.split.3x1", "Three or four fingers sideways", "Switch spaces"),
            ("arrow.left.arrow.right", "Two fingers sideways", "Back and forward"),
            ("bell", "Two fingers in from the right edge", "Notification Centre"),
            ("square.grid.3x3", "Thumb and three fingers together", "Launchpad"),
            ("menubar.dock.rectangle", "Thumb and three fingers apart", "Show the desktop"),
            ("plus.magnifyingglass", "Pinch, or double-tap with two fingers", "Zoom"),
        ]
        let columns = canvasSize.width >= 600 ? 2 : 1
        let grid = LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18, alignment: .leading), count: columns), alignment: .leading, spacing: 8) {
                ForEach(rows.indices, id: \.self) { i in
                    let (icon, gesture, does) = rows[i]
                    HStack(spacing: 10) {
                        Image(systemName: icon).font(.system(size: 15, weight: .medium)).foregroundStyle(macBlue).frame(width: 22)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(does).font(.footnote.weight(.semibold)).foregroundStyle(.white)
                            Text(gesture).font(.caption).foregroundStyle(.white.opacity(0.65))
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        return VStack(alignment: .leading, spacing: 12) {
            Text("Trackpad gestures").font(.headline).foregroundStyle(.white)
            // Folded, the half display is shorter than the list: the rows scroll and Got it stays at the card's foot.
            ViewThatFits(in: .vertical) {
                grid
                ScrollView { grid }.scrollIndicators(.visible)
            }
            Button {
                withAnimation(Motion.quick) { gesturesSeen = true }
            } label: {
                Text("Got it").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(.borderedProminent).tint(macBlue)
        }
        .padding(16)
        .frame(maxWidth: columns == 2 ? 620 : 340)
        // A dark layer over the glass, so the picture behind only part of the card doesn't show as a patch of other blur.
        .background(Color(white: 0.07).opacity(0.82), in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
        .padding(10)
        .frame(maxHeight: max(canvasSize.height, 1))
        .transition(.opacity)
    }

    // MARK: Trackpad and keys
    var pictureSurface: some View {
        TouchSurface(
            mode: .trackpad,
            macWidth: screen.size.width,
            edgeBack: !observed.pixelScrollAvailable,
            onTrack: { track($0) },
            onScroll: { d, step in scroll(d, step, onPicture: false) },
            onPinch: { phase, scale, center in pinch(phase, scale, center) },
            onSwipe: { swipe($0) },
            // The Pencil points where it touches even here, where a finger is a trackpad's.
            onPencil: { pencil($0, $1) },
            onPencilMove: { pencilPoint($0) },
            onPencilSecondary: { pencilSecondary($0) },
            writing: writing,
            onWrite: { scribbled($0) }
        )
        .accessibilityLabel("The Mac's screen, used as a trackpad")
    }
    var trackpad: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return TouchSurface(
            mode: .trackpad,
            macWidth: screen.size.width,
            edgeBack: !observed.pixelScrollAvailable,
            onTrack: { padTouched(); track($0) },
            onScroll: { d, step in padTouched(); scroll(d, step, onPicture: false) },
            // Pinching the trackpad zooms around the pointer.
            onPinch: { phase, scale, _ in pinch(phase, scale, viewPoint(screen.cursor)) },
            onSwipe: { swipe($0) }
        )
        .background(Color.clear.glassEffect(.regular.tint(.white.opacity(0.04)), in: shape))
        // Until the first right click, the trackpad says how, quietly, in its middle (Richard, 2026-11-07: "idk how u do
        // right clicking"), but only for a moment at the start of his first few sessions (showPadTip), never as a fixture.
        // It goes for good the first time two fingers tap, here or on the picture.
        .overlay {
            if padTip, !rightClickLearned || model.pose == "screenpadtip", !showHint {
                VStack(spacing: 6) {
                    Image(systemName: "hand.tap").font(.system(size: 20, weight: .regular))
                    Text("Tap with two fingers to right-click").font(.footnote.weight(.medium)).multilineTextAlignment(.center)
                }
                .foregroundStyle(.white.opacity(0.42))
                .padding(12)
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        // A hairline of light along its top edge, as on the aluminium.
        .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom), lineWidth: 1).allowsHitTesting(false))
        .clipShape(shape)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pad.width = $0 }
        .accessibilityLabel("Trackpad")
    }
    // ⌃ ⌥ ⌘ ⇧ and the arrows, where there's no room for the whole keyboard.
    var modifierRow: some View {
        HStack(spacing: 5) {
            MacKeyCap(label: "⌃", sym: MacKey.control, keys: keys, a11y: "Control", size: 16)
            MacKeyCap(label: "⌥", sym: MacKey.option, keys: keys, a11y: "Option", size: 16)
            MacKeyCap(label: "⌘", sym: MacKey.command, keys: keys, a11y: "Command", size: 16)
            MacKeyCap(label: "⇧", sym: MacKey.shift, keys: keys, a11y: "Shift", size: 16)
            Color.clear.frame(width: 4, height: 1)
            MacKeyCap(label: "", icon: "arrow.left", sym: MacKey.left, keys: keys, a11y: "Left arrow")
            MacKeyCap(label: "", icon: "arrow.up", sym: MacKey.up, keys: keys, a11y: "Up arrow")
            MacKeyCap(label: "", icon: "arrow.down", sym: MacKey.down, keys: keys, a11y: "Down arrow")
            MacKeyCap(label: "", icon: "arrow.right", sym: MacKey.right, keys: keys, a11y: "Right arrow")
        }
    }
    func typeText(_ text: String) {
        for scalar in text.unicodeScalars {
            if scalar == "\n" { keys.tap(MacKey.returnKey); continue }
            keys.tap(scalar.value < 256 ? scalar.value : 0x0100_0000 | scalar.value)
        }
    }
    func keyButton(_ label: String, icon: String? = nil, _ a11y: String, action: @escaping () -> Void) -> some View {
        Button { tick(.light); action() } label: {
            Group {
                if let icon { Image(systemName: icon).font(.system(size: 15, weight: .semibold)) }
                else { Text(label).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8) }
            }
            .frame(minWidth: 40, minHeight: 40).contentShape(Rectangle())
        }
        .buttonStyle(MacKeyStyle()).accessibilityLabel(a11y)
    }
    // Landscape (open flat and folded sideways), the Mac's picture has the whole display and the keys are a slim overlay
    // that fades away a few seconds after the last touch, and comes back with a tap or a swipe up at the foot (Richard,
    // 2026-12-03, Mac Pro 331: "still looks retarded, the bottom controls ... I'd prefer full screen on the Mac when in
    // this view"). Fewer keys, the app in front's own, drawn as glyphs on one sheet of glass the way the system's bars
    // are, not a wall of grey key plates. Where the hinge crosses, the left capsule is the app's (its button, its keys,
    // return) and the right one this screen's (keyboard, clipboard, close), each on its own page, nothing on the crease.
    static let dockKey: CGFloat = 44
    var controlsVisible: Bool { controlsShown || typing || showPanel || model.pose == "screenkeys" || model.pose == "screenpanel" || model.pose == "screenwrite" }
    // Where the thumbs are (Richard, 2026-12-09: "the bar when in landscape mode"; 11-20: return "always within thumb
    // reach"). Held in two hands, open flat or on its side, each thumb reaches only its own edge, and return and the
    // arrows sat in the middle of the display, beside the hinge, out of reach of both. Now the app's side is at the left
    // edge (its button and its own keys: esc, ⌃C, Tab, Back, Undo…), and the keys he presses most, the arrows and
    // return, are at the right edge under the right thumb, with this screen's tools (keyboard, clipboard, close) just
    // inside them. Each capsule is as wide as its keys: the app button no longer stretches to fill the page, which left
    // a dead gap beside it and dropped the app's name for want of room it was wasting (CI cc44cb0).
    @ViewBuilder func dock(_ width: CGFloat, crease: CGRect?, anchored: Bool = false, overlay: Bool = false) -> some View {
        let visible = !overlay || controlsVisible
        Group {
            if let crease, crease.minX > 0, crease.maxX < width {
                // Each side on its own page, 12 pt in from the display's edge and clear of the fold.
                HStack(spacing: 0) {
                    ViewThatFits(in: .horizontal) {
                        ForEach(Self.leftLevels.indices, id: \.self) { i in appCapsule(Self.leftLevels[i], anchored: anchored) }
                    }
                    .padding(.leading, 12)
                    .frame(width: max(0, crease.minX - 12), alignment: .leading)
                    Color.clear.frame(width: crease.width + 24, height: 1)
                    ViewThatFits(in: .horizontal) {
                        rightCluster(sideArrows: true)
                        rightCluster(sideArrows: false)
                    }
                    .padding(.trailing, 12)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .frame(width: width)
            } else {
                ViewThatFits(in: .horizontal) {
                    ForEach(Self.rowLevels.indices, id: \.self) { i in
                        let l = Self.rowLevels[i]
                        HStack(spacing: 12) {
                            appCapsule(l, anchored: anchored)
                            Spacer(minLength: 0)
                            rightCluster(sideArrows: l.sideArrows)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .frame(width: width)
            }
        }
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .animation(.easeInOut(duration: 0.25), value: visible)
        // Any touch on the keys keeps them up for a while longer.
        .simultaneousGesture(TapGesture().onEnded { showControls() })
    }
    func capsule<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 0) { content() }
            .padding(.horizontal, 6)
            .frame(height: Self.dockKey + 4)
            .glassEffect(.regular, in: Capsule())
            .fixedSize(horizontal: true, vertical: false)
    }
    // What gives way where there's less room, the app's own keys last (gate on ee77ed3: folded sideways a terminal lost
    // ↑ ↓): the app's name (its glyph and chevron stay), then ← → while typing, then ⌘, then the app's last keys.
    struct DockLevel { var name = true; var sideArrows = true; var command = true; var keys = 5 }
    static let leftLevels = [DockLevel(), DockLevel(name: false), DockLevel(name: false, command: false),
                             DockLevel(name: false, command: false, keys: 2), DockLevel(name: false, command: false, keys: 1)]
    static let rowLevels = [DockLevel(), DockLevel(name: false), DockLevel(name: false, sideArrows: false),
                            DockLevel(name: false, sideArrows: false, command: false),
                            DockLevel(name: false, sideArrows: false, command: false, keys: 2),
                            DockLevel(name: false, sideArrows: false, command: false, keys: 1)]
    // The arrows of the app's keys go to the right thumb with return; a shortcut on an arrow (Finder's ⌘↑) stays the app's.
    static func isArrow(_ k: ScreenContext.Key) -> Bool {
        k.mods.isEmpty && [MacKey.up, MacKey.down, MacKey.left, MacKey.right].contains(k.sym)
    }
    // The build's stills of each app's keys name that app too (screenFakeFront), not the stand-in Mac's Terminal.
    var posedFrontName: String? {
        guard !model.pose.isEmpty, let b = UserDefaults.standard.string(forKey: "screenFakeFront") else { return nil }
        return ["com.apple.Safari": "Safari", "com.apple.finder": "Finder", "com.apple.TextEdit": "TextEdit", "local.macpro.console": "MacPro Console"][b]
    }
    // The keyboard really up, not the key that asked for it: its height changes inside the keyboard's own animation
    // (followKeyboard), so ⌘ and ← → come and go with the keyboard. Keyed to the key, they swapped half a second ahead of
    // it both ways, in one frame (gate 12-09, kb-open f070–f081).
    var keyboardUp: Bool { keyboardHeight > 0 }
    // The app's side, at the left edge: its button (glyph and name), its own keys, and ⌘ while typing.
    // Keys without a modifier (esc, Tab) repeat while held, as on the keyboard (11-07).
    func appCapsule(_ l: DockLevel, anchored: Bool) -> some View {
        let k = Self.dockKey, own = context.keys.filter { !Self.isArrow($0) }
        return capsule {
            namedAppButton(posedFrontName ?? front.now?.front?.name ?? lastFrontName, anchored: anchored, showName: l.name)
            ForEach(Array(own.prefix(l.keys).enumerated()), id: \.offset) { _, c in
                if c.mods.isEmpty {
                    MacKeyCap(label: c.label, icon: c.icon, sym: c.sym, keys: keys, a11y: c.a11y, size: c.icon == nil ? 15 : 17, glass: true)
                        .frame(width: c.icon == nil ? k + 6 : k, height: k)
                        .simultaneousGesture(TapGesture().onEnded { showControls() })
                } else {
                    glyphKey(c.label, icon: c.icon, c.a11y) { keys.tap(c.sym, with: c.mods) }
                }
            }
            if keyboardUp, l.command {
                MacKeyCap(label: "⌘", sym: MacKey.command, keys: keys, a11y: "Command", size: 16, glass: true).frame(width: k, height: k)
            }
        }
    }
    // The right thumb's: this screen's tools, then at the very edge the arrows and return. Return, except where nothing
    // takes keys (the MacPro Console); ← and → join while typing.
    func rightCluster(sideArrows: Bool) -> some View {
        let k = Self.dockKey
        let arrows = context.keys.filter(Self.isArrow).map { ($0.sym, $0.icon ?? "", $0.a11y) }
        let nav = (keyboardUp && sideArrows ? [(MacKey.left, "arrow.left", "Left arrow")] : []) + arrows
            + (keyboardUp && sideArrows ? [(MacKey.right, "arrow.right", "Right arrow")] : [])
        return HStack(spacing: 8) {
            capsule { dockTools() }
            if context != .console {
                capsule {
                    ForEach(nav, id: \.0) { key in
                        MacKeyCap(label: "", icon: key.1, sym: key.0, keys: keys, a11y: key.2, size: 17, glass: true)
                            .frame(width: k, height: k)
                            .simultaneousGesture(TapGesture().onEnded { showControls() })
                    }
                    MacKeyCap(label: "", icon: "return", sym: MacKey.returnKey, keys: keys, a11y: "Return", size: 17, glass: true)
                        .frame(width: k, height: k)
                        .simultaneousGesture(TapGesture().onEnded { showControls() })
                }
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
    // This screen's side: Fit while zoomed, the keyboard, Write once a Pencil has been used, the clipboard, close.
    @ViewBuilder func dockTools(compact: Bool = false, spread: Bool = false) -> some View {
        if showsFit { glyphKey("", icon: fitIcon, fitLabel) { fitScreen() } }
        glyphKey("", icon: typing ? "keyboard.chevron.compact.down" : "keyboard", typing ? "Hide keyboard" : "Show keyboard", on: typing) { typing.toggle() }
        if pencilSeen { glyphKey("", icon: "pencil.and.scribble", writing ? "Stop writing" : "Write with Pencil", on: writing) { writing.toggle() } }
        Menu {
            Button { copyToPhone() } label: { Label("Copy from the Mac", systemImage: "doc.on.doc") }
            Button { pasteFromPhone() } label: { Label("Paste on the Mac", systemImage: "doc.on.clipboard") }.disabled(!phoneHasText)
        } label: {
            Image(systemName: clipIcon).font(.system(size: 17, weight: .medium))
                .frame(width: Self.dockKey, height: Self.dockKey).contentShape(Rectangle())
        }
        .foregroundStyle(.white).accessibilityLabel("Clipboard").accessibilityIdentifier("screen.clipboard")
        glyphKey("", icon: "xmark", "Done") { model.screenOpen = false }
    }
    // The clipboard key says how the last copy or paste went, for a moment.
    var clipIcon: String {
        if copyState == .done || pasteState == .done { return "checkmark" }
        if copyState.failed || pasteState.failed { return "exclamationmark.triangle" }
        return "doc.on.clipboard"
    }
    // A key on the glass: its glyph or word in white, a soft light under the finger, 44 pt.
    func glyphKey(_ label: String, icon: String? = nil, _ a11y: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button { tick(.light); showControls(); action() } label: {
            Group {
                if let icon { Image(systemName: icon).font(.system(size: 17, weight: .medium)) }
                else { Text(label).font(.system(size: 15, weight: .semibold)).lineLimit(1).fixedSize() }
            }
            .frame(minWidth: Self.dockKey, minHeight: Self.dockKey).padding(.horizontal, icon == nil ? 4 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(GlassKeyStyle(on: on)).accessibilityLabel(a11y)
    }
    // Up now, and away again a few seconds after the last touch (not while typing or with the panel open).
    func showControls(for seconds: Double = 4) {
        if !controlsShown { withAnimation(.easeInOut(duration: 0.2)) { controlsShown = true } }
        controlsHide?.cancel()
        controlsHide = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
            guard !Task.isCancelled else { return }
            if typing || showPanel { showControls(for: seconds); return }
            withAnimation(.easeInOut(duration: 0.35)) { controlsShown = false }
        }
    }
    // The foot of the display, while the keys are away: a tap or a swipe up brings them back. A short line shows where.
    @ViewBuilder func controlsReveal(_ area: CGSize, crease: CGRect? = nil) -> some View {
        if !controlsVisible {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                // Never on the fold: at the foot of the left page, where the app's keys come back.
                let left = crease.map { $0.height > $0.width ? $0.minX : area.width } ?? area.width
                Capsule().fill(.white.opacity(0.35)).frame(width: 40, height: 4).padding(.bottom, 8)
                    .frame(width: left, alignment: .bottom).frame(minHeight: 30, alignment: .bottom)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { showControls() }
                    .gesture(DragGesture(minimumDistance: 8).onEnded { v in if v.translation.height < -6 { showControls() } })
                    .accessibilityLabel("Show the keys").accessibilityAddTraits(.isButton)
            }
            .frame(width: area.width, height: area.height)
            .transition(.opacity)
        }
    }

    // Watching doesn't count as touching, so keep the iPhone's display on while the Mac's screen is open.
    private func keepAwake(_ on: Bool) {
        #if canImport(UIKit)
        UIApplication.shared.isIdleTimerDisabled = on
        #endif
    }

    @ViewBuilder private var status: some View {
        switch screen.phase {
        // One waiting sign from the first moment to the picture: "Connecting…" over a thin line that fills as the first
        // picture arrives. A spinner that turned into a bar halfway through was two waits in a row (the designer's third
        // review). Signed in, the picture not here yet, the same sign stays until the picture is: it used to vanish at
        // sign-in and leave plain black for the half second to three that the first picture takes.
        // Until the picture is actually drawn, not only arrived: between the two the space was black with only the
        // pointer on it (the designer's fifth review). Signed in and still waiting after 4 s, it says what for: the Mac
        // is asked for its whole screen until it sends it, and nothing patchy is shown meanwhile.
        case let ph where ph == .connecting || ((ph == .idle || ph == .connected) && !observed.pictureShown):
            TimelineView(.periodic(from: .now, by: 0.12)) { ctx in
                let part = screen.phase != .connected ? 0 : min(max(screen.firstPictureProgress ?? 0, 0), 1)
                let long = screen.phase == .connected && ctx.date.timeIntervalSince(shownAt) > 4
                VStack(spacing: 10) {
                    // The display asleep, the bridge says so, and once said the wait names it until the picture is drawn,
                    // ahead of "Waiting…", so the line never flips back.
                    let waking = screen.macWaking
                    Text(waking ? "Waking the Mac…" : long ? "Waiting for the Mac’s screen…" : "Connecting…").font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.85))
                        .contentTransition(.opacity).animation(Motion.fade, value: long).animation(Motion.fade, value: waking)
                    ProgressView(value: part).tint(.white).frame(width: 150)
                        .animation(Motion.quick, value: part)
                }
            }
        case .reconnecting where screen.slowReconnect:
            VStack {
                Label("Reconnecting…", systemImage: "arrow.triangle.2.circlepath").font(.footnote.weight(.medium)).foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 6).glassEffect(.regular, in: Capsule()).padding(.top, 10)
                Spacer()
            }
            .allowsHitTesting(false)
        case .needsLogin: loginCard
        case .failed(let m):
            VStack(spacing: 10) {
                Text(m).foregroundStyle(.white)
                Button("Try Again") { screen.connect(base: model.api.base) }.buttonStyle(.borderedProminent)
            }.padding()
        default: EmptyView()
        }
    }
}

// MARK: - What's on the Mac (Richard, 2026-12-02: "it should be optimized for touch but smart")
extension RemoteScreenView {
    // The last app seen in front, so the keys are right from the first frame rather than swapping a second in.
    var context: ScreenContext {
        // The build's stills of each app's keys (launch argument screenFakeFront, only with a pose).
        if !model.pose.isEmpty, let fake = UserDefaults.standard.string(forKey: "screenFakeFront") { return ScreenContext(bundle: fake) }
        return ScreenContext(bundle: front.now?.front?.bundle ?? (lastFront.isEmpty ? nil : lastFront))
    }
    // The app in front, as the button that opens its panel: the app's own glyph with the pop-up mark, so the dock says
    // which app it's in and that the key opens something. Only the button on show (`anchored`) is where the panel hangs:
    // the parts of other postures are in the view at no size, and a popover on each of them presented none.
    func appButton(side: CGFloat?, tight: Bool = false, anchored: Bool = false, named: Bool = false) -> some View {
        let name = front.now?.front?.name ?? ""
        // The last app seen in front names the button from the first frame, so it doesn't read "Mac" and then change width.
        if named { return AnyView(namedAppButton(name.isEmpty ? lastFrontName : name, anchored: anchored)) }
        return AnyView(Button {
            tick(.light)
            if context == .terminal { front.loadTerminal(model.api) }
            withAnimation(Motion.quick) { showPanel = true }
        } label: {
            HStack(spacing: 2) {
                Image(systemName: name.isEmpty ? "macwindow" : AppsTab.symbol(name)).font(.system(size: side == nil ? 13 : 15, weight: .semibold))
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 7, weight: .bold)).opacity(0.75)
            }
            .frame(width: side, height: side)
            .frame(minWidth: side == nil ? (tight ? 34 : 38) : nil, maxWidth: side == nil ? 48 : nil, minHeight: side == nil ? 32 : nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(ToolPlateStyle(on: showPanel)).foregroundStyle(.white)
        .accessibilityLabel(name.isEmpty ? "Apps and windows" : "\(name): apps and windows")
        .accessibilityIdentifier(anchored ? "screen.app" : "screen.app.hidden")
        .anchorPreference(key: PanelAnchorKey.self, value: .bounds) { anchored ? $0 : nil })
    }
    // On the glass overlay: the app's glyph and its name, so which app the keys are for is plain, and a tap opens its panel.
    func namedAppButton(_ name: String, anchored: Bool, showName: Bool = true) -> some View {
        Button {
            tick(.light); showControls()
            if context == .terminal { front.loadTerminal(model.api) }
            withAnimation(Motion.quick) { showPanel = true }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: name.isEmpty ? "macwindow" : AppsTab.symbol(name)).font(.system(size: 16, weight: .medium))
                if showName { Text(name.isEmpty ? "Mac" : name).font(.system(size: 15, weight: .semibold)).lineLimit(1) }
                Image(systemName: "chevron.up").font(.system(size: 10, weight: .bold)).opacity(0.7)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: Self.dockKey)
            .contentShape(Rectangle())
        }
        .buttonStyle(GlassKeyStyle(on: showPanel))
        .accessibilityLabel(name.isEmpty ? "Apps and windows" : "\(name): apps and windows")
        .accessibilityIdentifier(anchored ? "screen.app" : "screen.app.hidden")
        .anchorPreference(key: PanelAnchorKey.self, value: .bounds) { anchored ? $0 : nil }
    }
    // The panel, a glass card inside the picture's own pane, at the app button's side of it: never across the fold,
    // never over the keys or its own button (designer gate, round 3: the system popover crossed the fold upright, half
    // open and in the book, and ran off the display open flat). A tap outside it puts it away.
    func panelHost(_ a: Anchor<CGRect>?, plan p: ScreenPlan) -> some View {
        GeometryReader { g in
            let button = a.map { g[$0] } ?? CGRect(x: 20, y: g.size.height - 40, width: 1, height: 1)
            let region = Self.panelRegion(plan: p, area: g.size, top: ScreenInsets.current.top, button: button)
            let below = button.minY >= region.maxY - 1 - 8
            let width = min(356, region.width)
            let x = min(max(button.minX, region.minX), region.maxX - width) - region.minX
            ZStack(alignment: below ? .bottomLeading : .topLeading) {
                if showPanel {
                    Color.black.opacity(0.28)
                        .frame(width: g.size.width, height: g.size.height)
                        .position(x: g.size.width / 2, y: g.size.height / 2)
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation(Motion.quick) { showPanel = false } }
                        .accessibilityLabel("Close the panel")
                        .transition(.opacity)
                    ScreenPanel(snapshot: front.now, terminal: front.terminal, width: width, maxHeight: region.height,
                                pencil: pencilSeen || p.kind == .flatLandscape || p.kind == .closedLandscape) { act in
                        withAnimation(Motion.quick) { showPanel = false }
                        panelAction(act)
                    }
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .environment(\.colorScheme, .dark)
                    .padding(.leading, x)
                    .frame(width: region.width, height: region.height, alignment: below ? .bottomLeading : .topLeading)
                    .position(x: region.midX, y: region.midY)
                    .transition(.scale(scale: 0.92, anchor: below ? .bottomLeading : .topLeading).combined(with: .opacity))
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
    }
    // The pane the panel lives in (coordinator's ruling on the round-4 regate): from the app button's edge to the far edge
    // of the display, on the button's side of the fold, so it is as tall as the posture allows: folded and folded sideways
    // the whole height past the button, the book's whole left page, open flat the left pane down to the dock's top.
    // Half open (the laptop) it stays in the picture above the fold.
    static func panelRegion(plan p: ScreenPlan, area: CGSize, top: CGFloat, button: CGRect) -> CGRect {
        let m: CGFloat = 10
        var r: CGRect
        if p.kind == .laptop {
            r = p.picture.insetBy(dx: m, dy: m)
        } else if p.kind == .book, let c = p.crease {
            // The book's whole left page, the picture's page, whichever side the button is on.
            return CGRect(x: m, y: max(top, 0) + m, width: max(c.minX - m * 2, 40), height: max(area.height - max(top, 0) - m * 2, 40))
        } else {
            let below = button.midY > area.height / 2
            let y0 = below ? max(top, 0) + m : button.maxY + 8
            let y1 = below ? button.minY - 8 : area.height - m
            r = CGRect(x: m, y: y0, width: area.width - m * 2, height: max(y1 - y0, 0))
        }
        if let c = p.crease, c.height > c.width, c.minX > r.minX, c.maxX < r.maxX {
            if button.midX < c.midX { r = CGRect(x: r.minX, y: r.minY, width: c.minX - m - r.minX, height: r.height) }
            else { r = CGRect(x: c.maxX + m, y: r.minY, width: r.maxX - c.maxX - m, height: r.height) }
        }
        return r.width > 40 && r.height > 40 ? r : p.picture
    }
    func panelAction(_ a: ScreenPanel.Action) {
        tick(.light)
        logAfter("\(a)")
        switch a {
        case .zoomWindow: if let w = front.now?.frontWindow { followWindow = true; zoomTo(w) }
        // Terminal's new window comes from the Mac (the old ones hidden, never a pile); elsewhere ⌘N.
        case .newWindow:
            if context == .terminal { openTerminal() } else { keys.tap(0x6e, with: [MacKey.command]); followSoon(front.now?.front?.bundle) }
        case .minimise: keys.tap(0x6d, with: [MacKey.command]); front.soon(model.api)
        case .fullScreen: keys.tap(0x66, with: [MacKey.command, MacKey.control]); followSoon(front.now?.front?.bundle)
        case .closeWindow: keys.tap(0x77, with: [MacKey.command]); front.soon(model.api)
        case .hideRest: hideRest()
        case .showAll: askMac("show-all", orSay: "The Mac didn’t show the hidden apps")
        case .showTerminal(let id): askMac("terminal-show", ["id": id], follow: "com.apple.Terminal", orSay: "The Mac didn’t show that window")
        case .activate(let app): askMac("app-activate", ["bundle": app.bundle], follow: app.bundle, orSay: "The Mac didn’t switch to \(app.name)")
        case .spotlight: keys.tap(MacKey.space, with: [MacKey.command])
        case .missionControl: keys.tap(MacKey.up, with: [MacKey.control])
        case .desktop: keys.tap(MacKey.f11)
        case .signIn: signingIn = true
        }
    }
    // What the Mac did, in the pose log: the action, then what the bridge reports a moment later.
    func logAfter(_ what: String) {
        RegionLog.note("action \(what): before front \(front.now?.front?.bundle ?? "none"), windows \(front.now?.windows.count ?? 0), terminal hidden \(front.terminal.filter { !$0.visible }.count)")
        let api = model.api
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            front.loadTerminal(api)
            try? await Task.sleep(nanoseconds: 700_000_000)
            RegionLog.note("after \(what): front \(front.now?.front?.bundle ?? "none"), windows \(front.now?.windows.count ?? 0), terminal hidden \(front.terminal.filter { !$0.visible }.count) of \(front.terminal.count)")
        }
    }
    // Every other app hidden, and Terminal's other windows: the clutter goes, nothing is closed.
    func hideRest() {
        tick(.medium)
        askMac("hide-others", orSay: "The Mac didn’t hide the other apps")
    }
    // One of the Screen's own requests to the Mac (audit 12-22: all five swallowed their errors). Refused, unanswered, or
    // an app that never comes to the front: the picture stops waiting to follow it and a short line says so.
    func askMac(_ name: String, _ body: [String: Any] = [:], follow: String? = nil, orSay why: String) {
        let api = model.api
        if let follow { followSoon(follow) }
        askNote = nil
        askCount += 1
        let ask = askCount
        Task {
            do { try await api.action(name, body) } catch {
                if let follow, followWant == follow { followWant = nil }
                if ask == askCount { sayAsk(why) }
                return
            }
            front.soon(api)
            guard let follow else { return }
            // The Mac's reading of what's in front comes every 2 s; given 6 s to agree.
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard ask == askCount, followWant == follow, front.now != nil else { return }
            // Already in front, so no reading changed: it's what he asked for, and the picture goes to its window.
            if front.now?.front?.bundle == follow { frontChanged(front.now); followWant = nil }
            else { followWant = nil; sayAsk(why) }
        }
    }
    func sayAsk(_ text: String) {
        RegionLog.note("ask failed: \(text)")
        tick(.medium)
        withAnimation(Motion.quick) { askNote = text }
        #if canImport(UIKit)
        UIAccessibility.post(notification: .announcement, argument: text)
        #endif
        Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if askNote == text { withAnimation(Motion.quick) { askNote = nil } }
        }
    }
    // The picture zooms to the app's window once the Mac says it's in front, and keeps to it while it moves.
    func followSoon(_ bundle: String?) {
        followWant = bundle
        front.soon(model.api)
    }
    // A window's frame in the picture's own pixels (the Mac's points times its scale).
    func macRect(_ w: MacWindows.Win) -> CGRect {
        let k = screen.size.width / max(CGFloat(front.now?.display?.w ?? Double(screen.size.width)), 1)
        return CGRect(x: w.x * k, y: w.y * k, width: w.w * k, height: w.h * k)
    }
    // The window fills the picture's space, centred, a hair of the desktop round it; never past 8 times.
    func zoomTo(_ w: MacWindows.Win) {
        let r = macRect(w)
        guard fit > 0, r.width > 1, r.height > 1, canvasSize.width > 0 else { return }
        followed = r
        let next = max(1, min(8, min(canvasSize.width / (r.width * fit * 1.03), canvasSize.height / (r.height * fit * 1.03))))
        let s = fit * next
        let target = CGSize(width: -(r.midX - screen.size.width / 2) * s, height: -(r.midY - screen.size.height / 2) * s)
        RegionLog.note("zoom to window \(w.app) \(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height)) at \(String(format: "%.2f", next))")
        withAnimation(Motion.quick) { zoom = next; pan = clampedPan(target) }
        // Where the pointer is a trackpad's, it comes along into the window.
        if padLayout, !r.contains(screen.cursor) { screen.move(to: CGPoint(x: r.midX, y: r.midY)) }
    }
    func frontChanged(_ now: MacWindows?) {
        if let b = now?.front?.bundle, b != lastFront { lastFront = b }
        if let n = now?.front?.name, n != lastFrontName { lastFrontName = n }
        guard let now, let w = now.frontWindow else { return }
        if let want = followWant, now.front?.bundle == want {
            followWant = nil; followWindow = true; zoomTo(w)
        } else if followWindow, followWant == nil, macRect(w) != followed {
            zoomTo(w)
        }
    }
    // MARK: Apple Pencil (USB-C), open flat (Richard, 2026-12-02: "he has an Apple Pencil")
    // The tip is the mouse, where it touches: a tap clicks, a press and drag drags or selects, a hold right-clicks.
    // Fingers keep scroll, pinch and the gestures.
    func pencil(_ phase: TouchPhase, _ p: CGPoint) {
        if !pencilSeen { pencilSeen = true }
        let m = macPoint(p)
        RegionLog.note("pencil \(phase) \(Int(m.x)),\(Int(m.y))")
        switch phase {
        // The tip is where it touches: the view never slides under it (bump's follow is for the trackpad's pointer).
        case .began: bump(follow: false); screen.move(to: m); screen.hold(true); tick(.light)
        case .changed: bump(follow: false); screen.moveCoalesced(to: m)
        case .ended: screen.move(to: m); screen.hold(false); keys.consume()
        }
    }
    // The tip landing: the Mac's pointer goes there at once, before the tap, drag or hold is known.
    func pencilPoint(_ p: CGPoint) {
        if !pencilSeen { pencilSeen = true }
        let m = macPoint(p)
        RegionLog.note("pencil down \(Int(m.x)),\(Int(m.y))")
        bump(follow: false); screen.move(to: m)
    }
    // A long press with the Pencil: a right-click where it's held.
    func pencilSecondary(_ p: CGPoint) {
        let m = macPoint(p)
        bump(follow: false); learnedRightClick()
        screen.click(x: Int(m.x), y: Int(m.y), right: true)
        RegionLog.note("pencil right-click \(Int(m.x)),\(Int(m.y))")
        keys.consume(); tick(.medium)
    }
    func scribbled(_ text: String) {
        RegionLog.note("pencil wrote \(text.count) characters")
        typeText(text)
    }
}

extension RemoteScreenView {
    // The screen can't be shown until the Mac is logged in, so logging in happens right here, then it connects.
    var loginCard: some View {
        // Compact, so it fits the picture's space on the closed Duo without being cut off.
        VStack(alignment: .leading, spacing: 10) {
            Label("Log in to see the Mac’s screen", systemImage: "lock.fill").font(.headline).foregroundStyle(.white).lineLimit(2)
            SecureField("Mac password", text: $loginPassword)
                .textContentType(.password)
                .submitLabel(.go).onSubmit(logIn)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Button(action: logIn) {
                Group { if loggingIn { ProgressView() } else { Text("Log in") } }.frame(maxWidth: .infinity, minHeight: 24)
            }
            // Never a black hole while there's nothing typed yet: the same blue, softened, and the tap does nothing.
            .buttonStyle(.borderedProminent).tint(macBlue)
            .opacity(loginPassword.isEmpty ? 0.5 : 1)
            .allowsHitTesting(!loginPassword.isEmpty && !loggingIn)
            if let loginFail { FailText(loginFail) }
        }
        .padding(16)
        .frame(maxWidth: 340)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
        .padding(8)
    }
    func logIn() {
        guard !loginPassword.isEmpty, !loggingIn else { return }
        let p = loginPassword; loginPassword = ""
        loggingIn = true; loginFail = nil
        Task {
            let e = await model.runSealed("mac-login", secret: p)
            loggingIn = false
            if let e { loginFail = e } else { screen.connect(base: model.api.base) }
        }
    }
}

// Where each part of the screen goes, for one size and posture.
struct ScreenPlan: Equatable {
    enum Kind: Equatable { case laptop, closed, book, closedLandscape, flatLandscape }
    var kind: Kind
    var picture = CGRect.zero
    var fnRow = CGRect.zero
    var keyboard = CGRect.zero
    var modRow = CGRect.zero
    var trackpad = CGRect.zero
    var dock = CGRect.zero
    // The keys float over the picture's foot and fade (landscape where the band under the picture is too short).
    var dockOverlay = false
    var crease: CGRect?
    // Folded beside the camera: one place per tool down the side, in ScreenTool's order, in place of the function row.
    var tools: [CGRect] = []
}
// The function row's tools, in the order they go down the side column folded: Done first, at the top, then this
// screen's own tools, then the Mac's shortcuts. Fill/Fit last, since it's there only when the picture can change.
// The app button (`app`) holds what the Mac's own shortcuts were (Spotlight, Mission Control, signing in) with the app
// switcher and the window's actions; `key1`…`key3` are the keys of the app in front (ScreenContext); `aux` is Write
// once a Pencil has been used (Scribble), Spotlight before (Richard, 2026-12-02: "it should be optimized for touch but smart").
enum ScreenTool: CaseIterable { case done, keyboard, copy, paste, aux, key1, key2, terminal, key3, app, fit }

// The window's own insets (the camera at the top, the home bar at the foot), which the screen's plan keeps clear of
// itself, since the view runs edge to edge.
enum ScreenInsets {
    @MainActor static var current: (top: CGFloat, bottom: CGFloat) {
        #if os(iOS)
        let w = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        return (w?.safeAreaInsets.top ?? 0, w?.safeAreaInsets.bottom ?? 0)
        #else
        return (0, 0)
        #endif
    }
}

// Touch bookkeeping that changes on every sample: kept in a box, not in SwiftUI state, so nothing rebuilds per touch.
final class TrackpadBox {
    var width: CGFloat = 1
    // When a finger last touched, for showing the pointer a moment after a direct touch.
    var lastTouch: Double = 0
}

enum ScreenHaptic { case light, medium, soft }
// One of each feedback, made once and kept warm, so a tick lands with the touch, not after it.
enum ScreenHaptics {
    #if canImport(UIKit)
    @MainActor static let light = UIImpactFeedbackGenerator(style: .light)
    @MainActor static let medium = UIImpactFeedbackGenerator(style: .medium)
    @MainActor static let soft = UIImpactFeedbackGenerator(style: .soft)
    #endif
    @MainActor static func prepare() {
        #if canImport(UIKit)
        light.prepare(); medium.prepare(); soft.prepare()
        #endif
    }
    @MainActor static func play(_ h: ScreenHaptic) {
        #if canImport(UIKit)
        guard MacPrefs.haptics else { return }
        switch h {
        case .light: light.impactOccurred(); light.prepare()
        case .medium: medium.impactOccurred(); medium.prepare()
        case .soft: soft.impactOccurred(intensity: 0.5); soft.prepare()
        }
        #endif
    }
}

// MARK: - Keys
// The phone's Mac keyboard, as a Mac's keys behave: each key goes down when the finger lands and up when it lifts, so
// the Mac repeats a held key itself. Modifiers: a tap holds one for the next key, click or scroll; a quick second tap
// locks it until tapped again; held while something else is pressed, it's a chord. They reach the Mac through the
// screen's heldModifiers, which it presses around every key, click and scroll.
@MainActor final class MacKeyboard: ObservableObject {
    enum Latch: Equatable { case once, locked, held }
    @Published private(set) var latched: [UInt32: Latch] = [:]
    let screen: RemoteScreen
    private var pressing: [UInt32: (was: Latch?, used: Bool)] = [:]
    private var tapped: [UInt32: Date] = [:]
    private var keyMods: [UInt32: (mods: [UInt32], sent: UInt32)] = [:]
    // A held key types again and again, as a Mac's does: after 0.42 s, about 18 a second, until the finger lifts (Richard,
    // 2026-11-07: "i should be able to press a key and have it repeat ... like delete key"). The Mac's Screen Sharing
    // doesn't repeat a key held from afar, so the phone does, as the key going up and down again under the held modifiers.
    private var repeats: [UInt32: Task<Void, Never>] = [:]
    static let repeatDelay: UInt64 = 420_000_000, repeatEvery: UInt64 = 55_000_000
    // ⌘ held down by ⌘Tab while the app switcher is open; let go when he's done browsing.
    private var switching = false
    private var switcherClose: Task<Void, Never>?
    init(screen: RemoteScreen) { self.screen = screen }
    var shifted: Bool { latched[MacKey.shift] != nil }

    private func sync() { screen.heldModifiers = latched.keys.sorted().filter { !(switching && $0 == MacKey.command) } }
    func press(_ sym: UInt32) {
        if MacKey.modifiers.contains(sym) {
            let was = latched[sym]
            if was == nil { latched[sym] = .held; sync() }
            pressing[sym] = (was, false)
            return
        }
        used()
        if switching, sym != MacKey.tab { closeSwitcher() }
        let mods = screen.heldModifiers
        // ⇧ alone gives the key's upper symbol; with ⌘, ⌥ or ⌃ too it's a shortcut, which goes by the key itself.
        let shortcut = mods.contains { $0 == MacKey.command || $0 == MacKey.option || $0 == MacKey.control }
        let sent = mods.contains(MacKey.shift) && !shortcut ? MacKey.shifted[sym] ?? sym : sym
        for m in mods { screen.keyDown(m) }
        screen.keyDown(sent)
        keyMods[sym] = (mods, sent)
        repeats[sym]?.cancel()
        repeats[sym] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.repeatDelay)
            while !Task.isCancelled {
                guard let self, self.keyMods[sym] != nil else { return }
                self.screen.keyUp(sent); self.screen.keyDown(sent)
                try? await Task.sleep(nanoseconds: Self.repeatEvery)
            }
        }
    }
    func release(_ sym: UInt32) {
        if MacKey.modifiers.contains(sym) { releaseModifier(sym); return }
        repeats.removeValue(forKey: sym)?.cancel()
        guard let held = keyMods.removeValue(forKey: sym) else { return }
        screen.keyUp(held.sent)
        for m in held.mods.reversed() { screen.keyUp(m) }
        consume()
    }
    private func releaseModifier(_ m: UInt32) {
        guard let p = pressing.removeValue(forKey: m) else { return }
        if p.used {
            // A chord: it was held while something else was pressed.
            latched[m] = p.was; sync(); return
        }
        switch p.was {
        case nil:
            latched[m] = .once; tapped[m] = Date()
        case .once:
            if let t = tapped[m], Date().timeIntervalSince(t) < 0.4 { latched[m] = .locked } else { off(m) }
        case .locked, .held:
            off(m)
        }
        sync()
    }
    private func off(_ m: UInt32) {
        latched[m] = nil
        if m == MacKey.command, switching { closeSwitcher() }
        sync()
    }
    // A key or shortcut from a button, pressed and let go at once, with what's latched and the shortcut's own modifiers.
    func tap(_ sym: UInt32, with extra: [UInt32] = []) {
        used()
        if switching { closeSwitcher() }
        screen.key(sym, with: screen.heldModifiers + extra.filter { !screen.heldModifiers.contains($0) })
        consume()
    }
    // Something else was pressed while a modifier is held: that modifier is now a chord.
    func used() { for k in pressing.keys { pressing[k]?.used = true } }
    // A one-use modifier is used up by the key, click or scroll it went with.
    func consume() {
        for (m, l) in latched where l == .once && pressing[m] == nil { latched[m] = nil }
        sync()
    }
    // ⌘Tab with ⌘ kept down, so another tap goes on to the next app; a moment's pause, or any other key, picks it.
    func switchApps() {
        if !switching {
            switching = true
            screen.keyDown(MacKey.command)
            sync()
        }
        screen.key(MacKey.tab)
        switcherClose?.cancel()
        switcherClose = Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if !Task.isCancelled { closeSwitcher() }
        }
    }
    private func closeSwitcher() {
        guard switching else { return }
        switching = false
        switcherClose?.cancel()
        screen.keyUp(MacKey.command)
        if latched[MacKey.command] == .once { latched[MacKey.command] = nil }
        sync()
    }
    // Nothing stays down on the Mac once the screen goes away.
    func releaseAll() {
        for t in repeats.values { t.cancel() }
        repeats = [:]
        for (_, held) in keyMods { screen.keyUp(held.sent); for m in held.mods.reversed() { screen.keyUp(m) } }
        keyMods = [:]; pressing = [:]
        closeSwitcher()
        latched = [:]; sync()
    }
    // For the build's shot: ⌘ locked and ⇧ held for one key.
    func demoLatches() { latched = [MacKey.command: .locked, MacKey.shift: .once]; sync() }
    // For the build's shot of the symbols: ⇧ held for one key.
    func demoShift() { latched = [MacKey.shift: .once]; sync() }
}

// One key: down on touch-down, up on lift, and up if the touch is cancelled or the key goes away.
struct MacKeyCap: View {
    let label: String
    var icon: String? = nil
    let sym: UInt32
    @ObservedObject var keys: MacKeyboard
    let a11y: String
    var size: CGFloat = 13
    // The symbol ⇧ gives, printed over the key's own as on a MacBook; with ⇧ on it's the one that reads.
    var alt: String? = nil
    // On the landscape overlay's glass: no plate, a soft capsule of light while held (it still repeats when held).
    var glass = false
    @GestureState private var pressing = false
    var body: some View {
        let latch = keys.latched[sym]
        let lit = latch != nil && MacKey.modifiers.contains(sym)
        Group {
            if let icon { Image(systemName: icon).font(.system(size: size, weight: .semibold)) }
            else if let alt {
                let up = keys.shifted
                VStack(spacing: 0) {
                    Text(alt).font(.system(size: up ? size : size * 0.72, weight: .semibold)).opacity(up ? 1 : 0.55)
                    Text(label).font(.system(size: up ? size * 0.72 : size, weight: .semibold)).opacity(up ? 0.55 : 1)
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                .animation(Motion.fade, value: up)
            }
            else { Text(keys.shifted && label.count == 1 ? label.uppercased() : label).font(.system(size: size, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(lit ? .black : .white)
        .background {
            if glass { Capsule().fill(lit ? Color.white.opacity(latch == .locked ? 1 : 0.82) : Color.white.opacity(pressing ? 0.22 : 0)) }
            else { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(lit ? Color.white.opacity(latch == .locked ? 1 : 0.82) : Color.white.opacity(pressing ? 0.3 : 0.12)) }
        }
        // Locked shows a small light, as Caps Lock does.
        .overlay(alignment: .bottom) { if latch == .locked { Capsule().fill(macBlue).frame(width: 10, height: 3).padding(.bottom, 3) } }
        .scaleEffect(pressing ? 0.94 : 1)
        .animation(Motion.press, value: pressing)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).updating($pressing) { _, s, _ in s = true })
        .onChange(of: pressing) { _, down in
            if down { ScreenHaptics.play(.light); keys.press(sym) } else { keys.release(sym) }
        }
        .onDisappear { if pressing { keys.release(sym) } }
        .accessibilityLabel(a11y).accessibilityAddTraits(.isButton)
    }
}

// A Mac's keyboard in five rows, every key where a MacBook has it.
struct MacKeyboardView: View {
    @ObservedObject var keys: MacKeyboard
    struct K { var label: String; var sym: UInt32; var weight: CGFloat = 1; var icon: String? = nil; var a11y: String? = nil }
    // The printed upper symbol for a key that has one besides its capital.
    static func alt(_ sym: UInt32) -> String? {
        guard let up = MacKey.shifted[sym], !(0x61...0x7a).contains(sym), let u = UnicodeScalar(up) else { return nil }
        return String(Character(u))
    }
    static func chars(_ s: String) -> [K] { s.map { K(label: String($0), sym: $0.unicodeScalars.first!.value) } }
    static let rows: [[K]] = [
        chars("`1234567890-=") + [K(label: "", sym: MacKey.delete, weight: 1.5, icon: "delete.left", a11y: "Delete")],
        [K(label: "tab", sym: MacKey.tab, weight: 1.5, a11y: "Tab")] + chars("qwertyuiop[]\\"),
        chars("asdfghjkl;'") + [K(label: "return", sym: MacKey.returnKey, weight: 1.75, a11y: "Return")],
        [K(label: "⇧", sym: MacKey.shift, weight: 2.25, a11y: "Shift")] + chars("zxcvbnm,./") + [K(label: "⇧", sym: MacKey.shift, weight: 2.25, a11y: "Shift")],
    ]
    var body: some View {
        GeometryReader { g in
            let gap: CGFloat = 5, rowHeight = max((g.size.height - gap * 4) / 5, 0)
            VStack(spacing: gap) {
                ForEach(Self.rows.indices, id: \.self) { i in row(Self.rows[i], width: g.size.width, gap: gap).frame(height: rowHeight) }
                bottomRow(width: g.size.width, gap: gap).frame(height: rowHeight)
            }
        }
    }
    func cap(_ k: K, width: CGFloat) -> some View {
        MacKeyCap(label: k.label, icon: k.icon, sym: k.sym, keys: keys, a11y: k.a11y ?? k.label, size: k.label.count > 1 ? 11 : 15,
                  alt: k.icon == nil && k.label.count == 1 ? Self.alt(k.sym) : nil)
            .frame(width: max(width, 0))
    }
    func row(_ ks: [K], width: CGFloat, gap: CGFloat) -> some View {
        let unit = max((width - gap * CGFloat(ks.count - 1)) / ks.reduce(0) { $0 + $1.weight }, 0)
        return HStack(spacing: gap) { ForEach(ks.indices, id: \.self) { j in cap(ks[j], width: unit * ks[j].weight) } }
    }
    // ⌃ ⌥ ⌘ space ⌘ ⌥, then the arrows as an inverted T with ↑ and ↓ halved.
    func bottomRow(width: CGFloat, gap: CGFloat) -> some View {
        let ks = [K(label: "⌃", sym: MacKey.control, a11y: "Control"), K(label: "⌥", sym: MacKey.option, a11y: "Option"),
                  K(label: "⌘", sym: MacKey.command, weight: 1.25, a11y: "Command"), K(label: "", sym: MacKey.space, weight: 5, a11y: "Space"),
                  K(label: "⌘", sym: MacKey.command, weight: 1.25, a11y: "Command"), K(label: "⌥", sym: MacKey.option, a11y: "Option")]
        let total = ks.reduce(0) { $0 + $1.weight } + 3
        let unit = max((width - gap * CGFloat(ks.count + 2)) / total, 0)
        return HStack(spacing: gap) {
            ForEach(ks.indices, id: \.self) { j in cap(ks[j], width: unit * ks[j].weight) }
            cap(K(label: "", sym: MacKey.left, icon: "arrowtriangle.left.fill", a11y: "Left arrow"), width: unit)
            VStack(spacing: 2) {
                cap(K(label: "", sym: MacKey.up, icon: "arrowtriangle.up.fill", a11y: "Up arrow"), width: unit)
                cap(K(label: "", sym: MacKey.down, icon: "arrowtriangle.down.fill", a11y: "Down arrow"), width: unit)
            }
            cap(K(label: "", sym: MacKey.right, icon: "arrowtriangle.right.fill", a11y: "Right arrow"), width: unit)
        }
    }
}

// The app's own tools beside the keys: the keys' plate and corner, the glyph keeping its own colour.
struct ToolPlateStyle: ButtonStyle {
    var on = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.white.opacity(configuration.isPressed ? 0.3 : on ? 0.24 : 0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}
// A key drawn on the overlay's glass: no plate of its own, a soft light under the finger, a filled one while on.
struct GlassKeyStyle: ButtonStyle {
    var on = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .background(Color.white.opacity(configuration.isPressed ? 0.22 : on ? 0.18 : 0), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}
struct MacKeyStyle: ButtonStyle {
    var on = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(on ? .black : .white)
            // The same corner as the keyboard's keys (MacKeyCap) and the tools', so the row is one family.
            .background(on ? Color.white : Color.white.opacity(configuration.isPressed ? 0.28 : 0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

enum TouchPhase { case began, changed, ended }
// Two fingers' scroll, with the phases a Mac's trackpad sends: the fingers' own, then the glide's.
enum ScrollStep: Equatable { case began, changed, ended, momentumBegan, momentum, momentumEnded }

// MARK: - The trackpad's one finger
// One finger on the trackpad as a Mac reads it: the pointer, with a Mac's acceleration; a tap clicks, holding the
// button up a moment in case a drag follows (tap, then drag); a still press clicks and holds, with a firmer tick;
// two fingers tapped together right-click at once. A thumb resting at the pad's edge doesn't count as a finger. Pure:
// touches and times in, what to send out, so the build can run scripted touches through it and check the result.
struct GestureClassifier {
    enum Out: Equatable { case move(CGSize), button(down: Bool), rightClick, haptic(ScreenHaptic) }
    struct Touch { var start: CGPoint; var at: CGPoint; var began: Double; var moved: CGFloat = 0; var palm: Bool? }
    private(set) var touches: [Int: Touch] = [:]
    var pad = CGSize(width: 400, height: 250)
    var macWidth: CGFloat = 1680
    private var gestureBegan: Double = 0
    private var maxFingers = 0
    private var gestureMoved: CGFloat = 0
    private var pendingUp: Double?
    private var follower: Int?
    private var holding = false
    private var pressed = false
    // A drag begun by tap-and-a-half, and, after its finger lifts, how long it waits for the finger to come back and carry
    // on (a Mac's own drag "without drag lock": a moment to reposition, then the button goes up).
    private var tapDrag = false
    private var grace: Double?
    static let dragGrace = 0.6

    private var samples: [(t: Double, p: CGPoint)] = []
    static let tapWindow = 0.28, pressDelay = 0.35, edge: CGFloat = 16

    // Fingers known to be fingers; a touch at the edge waits 150 ms (or until it moves) to be judged.
    var fingers: Int { touches.values.filter { $0.palm == false }.count }
    var palms: Int { touches.values.filter { $0.palm == true }.count }
    var undecided: Int { touches.values.filter { $0.palm == nil }.count }
    var idle: Bool { touches.isEmpty && pendingUp == nil && !holding && grace == nil }

    static func smoothstep(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }
    // Mac pixels per point of finger travel, for a finger moving at v points a second: slow is precise enough for a
    // 3-pixel window edge, a flick crosses the screen. macOS's own curve rises from the first easy moves, not only at a
    // flick: the smoothstep it was left ordinary moves (200 to 500 pt/s) at 0.5 to 0.8 of their slow gain's double,
    // which read as a pointer that drags behind the finger (Richard, 2026-11-10: "trackpad behavior is still off").
    // A power curve now: 0.4 at a crawl, about 1 at 300 pt/s, 1.9 at 800, 2.8 from 1440 up.
    static func gain(speed v: CGFloat, macWidth: CGFloat, padWidth: CGFloat) -> CGFloat {
        let k = macWidth / max(padWidth, 1) * 0.55
        let x = min(max((v - 40) / 1400, 0), 1)
        return k * (0.4 + 2.4 * pow(x, 0.8))
    }

    mutating func began(_ id: Int, at p: CGPoint, t: Double) -> [Out] {
        if touches.isEmpty { gestureBegan = t; maxFingers = 0; gestureMoved = 0; samples = [] }
        // Back on the pad within the moment a lifted tap-drag waits: the same drag carries on, button still down.
        if grace != nil { grace = nil }
        let atEdge = p.y > pad.height - Self.edge || p.x < Self.edge || p.x > pad.width - Self.edge
        touches[id] = Touch(start: p, at: p, began: t, palm: atEdge ? nil : false)
        if pendingUp != nil, follower == nil { follower = id }
        maxFingers = max(maxFingers, fingers)
        return []
    }
    mutating func moved(_ id: Int, to p: CGPoint, t: Double) -> [Out] {
        guard var touch = touches[id] else { return [] }
        let d = CGSize(width: p.x - touch.at.x, height: p.y - touch.at.y)
        touch.at = p
        touch.moved = max(touch.moved, hypot(p.x - touch.start.x, p.y - touch.start.y))
        if touch.palm == nil, touch.moved > 6 { touch.palm = false }
        touches[id] = touch
        gestureMoved = max(gestureMoved, touch.moved)
        maxFingers = max(maxFingers, fingers)
        // Only one finger moves the pointer; two or more are a scroll or a gesture, which the recognisers have.
        guard touch.palm == false, fingers == 1 else { samples = []; return [] }
        // A finger that landed while a tap's button was still held, and moves: that's a drag with the same press.
        if follower == id, pendingUp != nil, touch.moved > 4 { pendingUp = nil; holding = true; tapDrag = true }
        samples.append((t, p))
        if samples.count > 4 { samples.removeFirst() }
        let g = Self.gain(speed: speed(), macWidth: macWidth, padWidth: pad.width)
        return [.move(CGSize(width: d.width * g, height: d.height * g))]
    }
    // Finger speed in points a second, over the last three intervals.
    private func speed() -> CGFloat {
        guard let a = samples.first, let b = samples.last, b.t > a.t else { return 0 }
        return hypot(b.p.x - a.p.x, b.p.y - a.p.y) / CGFloat(b.t - a.t)
    }
    mutating func ended(_ id: Int, t: Double) -> [Out] {
        guard let touch = touches.removeValue(forKey: id) else { return [] }
        guard touches.isEmpty else { return [] }
        defer { follower = nil; samples = [] }
        if holding {
            // A tap-and-a-half drag lifted: held a moment for the finger to come back, as a Mac's drag does. A plain tap in
            // that moment ends it there, as on a Mac.
            if tapDrag, !pressed {
                if touch.moved > 4 { grace = t + Self.dragGrace; return [] }
                holding = false; tapDrag = false
                return [.button(down: false)]
            }
            holding = false
            if pressed { pressed = false; return [.button(down: false), .haptic(.soft)] }
            return [.button(down: false)]
        }

        let quick = t - gestureBegan < 0.25
        if maxFingers == 2, quick, gestureMoved < 8 { return [.rightClick, .haptic(.medium)] }
        if maxFingers <= 1, touch.palm != true, quick, gestureMoved < 6 {
            if pendingUp != nil {
                // A second tap in time: the first click's up, then a whole second click, which the Mac counts as a double.
                pendingUp = nil
                return [.button(down: false), .button(down: true), .button(down: false), .haptic(.light)]
            }
            pendingUp = t + Self.tapWindow
            return [.button(down: true), .haptic(.light)]
        }
        return []
    }
    mutating func cancelled(_ id: Int) -> [Out] {
        touches.removeValue(forKey: id)
        guard touches.isEmpty else { return [] }
        follower = nil; samples = []; grace = nil; tapDrag = false
        if holding { holding = false; pressed = false; return [.button(down: false)] }
        return []
    }
    mutating func tick(t: Double) -> [Out] {
        var out: [Out] = []
        for (id, var touch) in touches where touch.palm == nil && t - touch.began >= 0.15 {
            touch.palm = touch.moved < 6
            touches[id] = touch
        }
        maxFingers = max(maxFingers, fingers)
        // A finger that landed inside the tap's window and is still down is the drag's own: its click waits for it, however
        // long it takes to start moving (it used to be let go at the window's end, and the drag never began).
        if let due = pendingUp, t >= due, !holding, follower == nil || touches[follower!] == nil || touches[follower!]?.palm == true { pendingUp = nil; follower = nil; out.append(.button(down: false)) }
        // The lifted drag's moment is up with no finger back: the button goes up where the pointer is.
        if let g = grace, t >= g, touches.isEmpty { grace = nil; holding = false; tapDrag = false; out.append(.button(down: false)) }

        let still = touches.values.filter { $0.palm == false }
        if !holding, pendingUp == nil, maxFingers <= 1, still.count == 1, let only = still.first, only.moved < 4, t - only.began >= Self.pressDelay {
            // Press to click: held still, the button goes down with a firmer tick, and moving now drags.
            holding = true; pressed = true
            out += [.button(down: true), .haptic(.medium)]
        }
        return out
    }
}

// MARK: - Two to five fingers
// What several fingers mean, settled by how many came down and where: two scroll (mostly one axis, as on a Mac), or from
// an edge go back, forward or to Notification Centre; three or four swipe once; four pinched in or spread out are
// Launchpad and the desktop. A finger that lands a moment late still counts, until the hand has really moved. Pure:
// fingers, positions and movement in, scrolls and swipes out, so the build can run scripted hands through it.
struct MultiFingerClassifier {
    enum Out: Equatable { case scroll(CGSize, ScrollStep), swipe(MacSwipe), glide(CGPoint), pinch }
    enum Mode: Equatable { case none, scroll, edge(back: Bool), three, four }
    // Two fingers are a scroll or a pinch, decided by their first few points and held until they lift, as on a MacBook:
    // no zoom mid-scroll, no scroll mid-pinch, never both (Richard, 2026-11-10: "touchpad behavior is still fucked
    // particularly as it relates to scrolling vs pinching screen"; both ran at once, whichever passed its own bar).
    enum Two: Equatable { case undecided, scroll, pinch }
    private(set) var mode = Mode.none
    private(set) var fingers = 0
    private(set) var two = Two.undecided
    private var travel = CGPoint.zero
    private var fired = false
    private var startSpread: CGFloat = 0
    private var twoSpread: CGFloat = 0
    private var axis = 0                 // 0 not yet, 1 sideways, 2 up and down, 3 both
    private(set) var scrolling = false
    // Whether the left edge goes back (only while smooth scrolling can't carry the swipe between pages itself).
    var edgeBack = false
    static let edge: CGFloat = 22
    var pinchLocked: Bool { two == .pinch }

    mutating func began() { mode = .none; fingers = 0; travel = .zero; fired = false; axis = 0; scrolling = false }
    // A new hand on the glass: scroll or pinch is open again. Kept apart from began(), because a pinch can be settled by
    // the pinch alone before the fingers' middle has moved far enough for a pan to begin.
    mutating func newHand() { two = .undecided; twoSpread = 0 }
    // The pinch itself saw the fingers part or close before any scroll was decided.
    mutating func lockPinch() { if two == .undecided { two = .pinch } }
    // `count` is real fingers (less a resting thumb); `touches` all of them; `spread` their mean distance from their centre.
    mutating func changed(count: Int, touches: Int, at: CGPoint, width: CGFloat, delta: CGSize, spread: CGFloat, pinching: Bool) -> [Out] {
        travel.x += delta.width; travel.y += delta.height
        settle(count: count, at: at, width: width, spread: spread)
        var out: [Out] = []
        step(delta, touches: touches, spread: spread, pinching: pinching, into: &out)
        return out
    }
    mutating func ended(velocity: CGPoint, completed: Bool, pinching: Bool) -> [Out] {
        var out: [Out] = []
        if scrolling {
            scrolling = false
            out.append(.scroll(.zero, .ended))
            // A flick glides on, along the axis it was locked to.
            if mode == .scroll, completed, !pinching {
                var v = velocity
                if axis == 1 { v.y = 0 } else if axis == 2 { v.x = 0 }
                if hypot(v.x, v.y) > 180 { out.append(.glide(v)) }
            }
        }
        mode = .none; fingers = 0
        return out
    }
    private mutating func settle(count: Int, at: CGPoint, width: CGFloat, spread: CGFloat) {
        fingers = max(fingers, count)
        let moved = hypot(travel.x, travel.y)
        switch mode {
        case .none:
            guard fingers >= 2 else { return }
            if fingers >= 4 { mode = .four; startSpread = spread }
            else if fingers == 3 { mode = .three }
            else if at.x > width - Self.edge { mode = .edge(back: false) }
            else if at.x < Self.edge, edgeBack { mode = .edge(back: true) }
            else { mode = .scroll }
        case .scroll, .edge:
            if fingers >= 3, moved < 36, !scrolling { mode = fingers >= 4 ? .four : .three; if fingers >= 4 { startSpread = spread } }
        case .three:
            if fingers >= 4, !fired, moved < 36 { mode = .four; startSpread = spread }
        case .four: break
        }
    }
    private func locked(_ d: CGSize) -> CGSize {
        axis == 1 ? CGSize(width: d.width, height: 0) : axis == 2 ? CGSize(width: 0, height: d.height) : d
    }
    private mutating func step(_ d: CGSize, touches: Int, spread: CGFloat, pinching: Bool, into out: inout [Out]) {
        switch mode {
        case .scroll:
            var d = d
            if two == .undecided {
                // Each finger's own way: a pinch moves them apart or together (the spread) while their middle stays; a
                // scroll moves the middle while the spread stays. Whichever shows first decides, from about 8 pt.
                if twoSpread <= 0 { twoSpread = spread }
                let moved = hypot(travel.x, travel.y), spreadMoved = abs(spread - twoSpread)
                if spreadMoved >= 6, spreadMoved > moved * 0.75 { two = .pinch; out.append(.pinch); return }
                guard moved >= 8 else { return }
                two = .scroll
                // The points it took to decide aren't lost: the scroll begins with all of them.
                d = CGSize(width: travel.x, height: travel.y)
            }
            guard two == .scroll else { return }
            if axis == 0, hypot(travel.x, travel.y) > 10 {
                axis = abs(travel.x) > abs(travel.y) * 1.7 ? 1 : abs(travel.y) > abs(travel.x) * 1.7 ? 2 : 3
            }
            if scrolling { out.append(.scroll(locked(d), .changed)) } else { scrolling = true; out.append(.scroll(locked(d), .began)) }
        case .edge(let back):
            // Sideways from the edge, inwards, is the edge's gesture; anything else was a scroll that began near it.
            let inward = back ? travel.x : -travel.x
            if abs(travel.y) > 24 && abs(travel.y) > abs(travel.x) || inward < -20 {
                mode = .scroll
                step(CGSize(width: travel.x, height: travel.y), touches: touches, spread: spread, pinching: pinching, into: &out)
            } else if !fired, inward > 64 {
                fired = true
                out.append(.swipe(back ? .back : edgeBack ? .forward : .notifications))
            }
        case .three:
            swipeOnce(into: &out)
        case .four:
            guard !fired, startSpread > 0, touches >= 4 else { return }
            let s = spread / startSpread
            if s < 0.72 { fired = true; out.append(.swipe(.launchpad)) }
            else if s > 1.38 { fired = true; out.append(.swipe(.desktop)) }
            // Four fingers moving together, not spreading, swipe as three do.
            else if (0.85...1.15).contains(s) { swipeOnce(into: &out) }
        case .none: break
        }
    }
    private mutating func swipeOnce(into out: inout [Out]) {
        guard !fired, hypot(travel.x, travel.y) > 44 else { return }
        fired = true
        if abs(travel.y) >= abs(travel.x) { out.append(.swipe(travel.y < 0 ? .up : .down)) }
        else { out.append(.swipe(travel.x < 0 ? .left : .right)) }
    }
}

// A flick's glide: slows as a scroll view does and stops under 30 pt a second. Pure, so the build can run it.
struct Glide {
    var velocity: CGPoint
    mutating func step(_ dt: Double) -> CGSize? {
        let decay = CGFloat(pow(0.998, dt * 1000))
        velocity.x *= decay; velocity.y *= decay
        if hypot(velocity.x, velocity.y) < 30 { return nil }
        return CGSize(width: velocity.x * CGFloat(dt), height: velocity.y * CGFloat(dt))
    }
}

// The build's check of the trackpad: scripted touches through GestureClassifier, one JSON line per thing it sends,
// written where the build collects it. Gestures can't be filmed; this is how they're seen.
enum ScreenTrace {
    struct Step { var t: Double; var kind: String; var id = 0; var p = CGPoint.zero }
    static let scripts: [(String, [Step])] = [
        ("tap", [Step(t: 0, kind: "down", p: CGPoint(x: 200, y: 120)), Step(t: 0.1, kind: "up")] + ticks(0.15, 0.6)),
        ("tap-then-drag", [Step(t: 0, kind: "down", p: CGPoint(x: 200, y: 120)), Step(t: 0.1, kind: "up"),
                           Step(t: 0.2, kind: "down", id: 1, p: CGPoint(x: 200, y: 120))]
            + (1...10).map { Step(t: 0.2 + Double($0) * 0.02, kind: "move", id: 1, p: CGPoint(x: 200 + CGFloat($0) * 4, y: 120)) }
            + [Step(t: 0.5, kind: "up", id: 1)] + ticks(0.55, 0.9)),
        ("double-tap", [Step(t: 0, kind: "down", p: CGPoint(x: 200, y: 120)), Step(t: 0.08, kind: "up"),
                        Step(t: 0.18, kind: "down", id: 1, p: CGPoint(x: 201, y: 121)), Step(t: 0.26, kind: "up", id: 1)] + ticks(0.3, 0.7)),
        ("two-finger-tap", [Step(t: 0, kind: "down", p: CGPoint(x: 180, y: 120)), Step(t: 0.01, kind: "down", id: 1, p: CGPoint(x: 230, y: 120)),
                            Step(t: 0.12, kind: "up"), Step(t: 0.13, kind: "up", id: 1)] + ticks(0.15, 0.5)),
        ("thumb-at-edge-and-pointer", [Step(t: 0, kind: "down", id: 9, p: CGPoint(x: 220, y: 245)), Step(t: 0.05, kind: "down", p: CGPoint(x: 150, y: 100))]
            + (1...10).map { Step(t: 0.2 + Double($0) * 0.016, kind: "move", p: CGPoint(x: 150 + CGFloat($0) * 6, y: 100)) }
            + ticks(0.16, 0.2) + [Step(t: 0.5, kind: "up"), Step(t: 0.6, kind: "up", id: 9)] + ticks(0.65, 1.0)),
        // Tap-and-a-half drag, lifted at the pad's edge and carried on: the button stays down through the moment between.
        ("tap-drag-lift-and-carry-on", [Step(t: 0, kind: "down", p: CGPoint(x: 200, y: 120)), Step(t: 0.1, kind: "up"),
                                        Step(t: 0.2, kind: "down", id: 1, p: CGPoint(x: 200, y: 120))]
            + (1...10).map { Step(t: 0.2 + Double($0) * 0.02, kind: "move", id: 1, p: CGPoint(x: 200 + CGFloat($0) * 8, y: 120)) }
            + [Step(t: 0.45, kind: "up", id: 1)] + ticks(0.5, 0.6)
            + [Step(t: 0.65, kind: "down", id: 2, p: CGPoint(x: 150, y: 120))]
            + (1...6).map { Step(t: 0.65 + Double($0) * 0.02, kind: "move", id: 2, p: CGPoint(x: 150 + CGFloat($0) * 8, y: 120)) }
            + [Step(t: 0.85, kind: "up", id: 2)] + ticks(0.9, 1.6)),
        // The finger lands in time but waits past the tap window before moving: still a drag.
        ("tap-drag-slow-start", [Step(t: 0, kind: "down", p: CGPoint(x: 200, y: 120)), Step(t: 0.1, kind: "up"),
                                 Step(t: 0.2, kind: "down", id: 1, p: CGPoint(x: 200, y: 120))] + ticks(0.25, 0.55)
            + (1...8).map { Step(t: 0.6 + Double($0) * 0.016, kind: "move", id: 1, p: CGPoint(x: 200 + CGFloat($0) * 6, y: 120)) }
            + [Step(t: 0.8, kind: "up", id: 1)] + ticks(0.85, 1.6)),
        // A thumb that rests at the edge right after a tap is a palm, not the drag's finger: the click lets go.
        ("tap-then-edge-rest", [Step(t: 0, kind: "down", p: CGPoint(x: 200, y: 120)), Step(t: 0.1, kind: "up"),
                                Step(t: 0.2, kind: "down", id: 1, p: CGPoint(x: 220, y: 245))] + ticks(0.25, 0.7)
            + [Step(t: 0.8, kind: "up", id: 1)] + ticks(0.85, 1.2)),
        ("press-to-click-and-drag", [Step(t: 0, kind: "down", p: CGPoint(x: 200, y: 120))] + ticks(0.05, 0.45)
            + (1...8).map { Step(t: 0.45 + Double($0) * 0.02, kind: "move", p: CGPoint(x: 200, y: 120 + CGFloat($0) * 5)) }
            + [Step(t: 0.7, kind: "up")]),
    ]
    static func ticks(_ from: Double, _ to: Double) -> [Step] {
        stride(from: from, through: to, by: 0.05).map { Step(t: $0, kind: "tick") }
    }
    static func run() -> [String] {
        var lines: [String] = []
        for (name, steps) in scripts {
            var c = GestureClassifier()
            c.pad = CGSize(width: 446, height: 250); c.macWidth = 1680
            for s in steps.sorted(by: { $0.t < $1.t }) {
                let outs: [GestureClassifier.Out]
                switch s.kind {
                case "down": outs = c.began(s.id, at: s.p, t: s.t)
                case "move": outs = c.moved(s.id, to: s.p, t: s.t)
                case "up": outs = c.ended(s.id, t: s.t)
                default: outs = c.tick(t: s.t)
                }
                for o in outs { lines.append(#"{"case":"\#(name)","t":\#(Int(s.t * 1000)),"out":"\#(describe(o))"}"#) }
            }
        }
        // The pointer's curve: Mac pixels per point at ten speeds, on a 446 pt pad driving a 1680 px Mac.
        for v in [0, 30, 60, 150, 300, 500, 800, 1100, 1500, 2500] as [CGFloat] {
            lines.append(#"{"case":"pointer-curve","speed":\#(Int(v)),"gain":\#(String(format: "%.3f", GestureClassifier.gain(speed: v, macWidth: 1680, padWidth: 446)))}"#)
        }
        lines += runHands()
        return lines
    }

    // MARK: Several fingers
    // Scripted hands through MultiFingerClassifier and Glide, as the touch surface feeds them, each with what a Mac would
    // have to do for it to pass. A line with "pass":false is a failure the build reports.
    struct Hand { var t: Double; var count: Int; var at = CGPoint(x: 223, y: 125); var delta = CGSize.zero; var spread: CGFloat = 60; var touches: Int? = nil }
    struct HandScript { var name: String; var hands: [Hand]; var release: CGPoint = .zero; var landAfter: Int? = nil; var check: ([String]) -> (Bool, String) }
    static func strokes(_ n: Int, count: Int, from t0: Double = 0, d: CGSize, at: CGPoint = CGPoint(x: 223, y: 125), spread: (Int) -> CGFloat = { _ in 60 }, touches: Int? = nil) -> [Hand] {
        (0..<n).map { Hand(t: t0 + Double($0) * 0.016, count: count, at: at, delta: d, spread: spread($0), touches: touches) }
    }
    static func count(_ outs: [String], _ prefix: String) -> Int { outs.filter { $0.hasPrefix(prefix) }.count }
    static let handScripts: [HandScript] = [
        HandScript(name: "two-finger-scroll", hands: strokes(12, count: 2, d: CGSize(width: 1, height: -6)), release: CGPoint(x: 0, y: -60)) { o in
            let changed = o.filter { $0.hasPrefix("scroll changed") }
            let ok = o.first?.hasPrefix("scroll began") == true && o.last?.hasPrefix("scroll ended") == true && changed.count >= 10
                && changed.allSatisfy { $0.hasPrefix("scroll changed 0.0 ") }
                && count(o, "momentum") == 0 && count(o, "swipe") == 0
            return (ok, "began, changed, ended; locked to up and down; no glide from a slow lift")
        },
        HandScript(name: "scroll-momentum", hands: strokes(10, count: 2, d: CGSize(width: 0, height: -14)), release: CGPoint(x: 0, y: -1400)) { o in
            let ended = o.lastIndex { $0.hasPrefix("scroll ended") } ?? -1, began = o.firstIndex(of: "momentum began") ?? -1
            let ok = ended >= 0 && began > ended && count(o, "momentum changed") >= 20 && o.last?.hasPrefix("momentum ended") == true
            return (ok, "scroll ended, then momentum began, changed, ended, as the Mac's own glide")
        },
        HandScript(name: "momentum-finger-lands", hands: strokes(10, count: 2, d: CGSize(width: 0, height: -14)), release: CGPoint(x: 0, y: -1400), landAfter: 8) { o in
            let ok = count(o, "momentum changed") == 8 && o.last?.hasPrefix("momentum ended") == true
            return (ok, "a finger landing mid-glide ends the momentum at once")
        },
        HandScript(name: "three-up", hands: strokes(10, count: 3, d: CGSize(width: 0, height: -8))) { o in
            (o == ["swipe up"], "three fingers up: Mission Control, exactly once, no scroll")
        },
        HandScript(name: "three-sideways", hands: strokes(10, count: 3, d: CGSize(width: -8, height: 1))) { o in
            (o == ["swipe left"], "three fingers sideways: switch space, exactly once")
        },
        HandScript(name: "four-swipe", hands: strokes(10, count: 4, d: CGSize(width: 9, height: 0))) { o in
            (o == ["swipe right"], "four fingers together sideways swipe as three, exactly once")
        },
        HandScript(name: "four-spread", hands: strokes(10, count: 4, d: .zero, spread: { 60 + CGFloat($0) * 4 })) { o in
            (o == ["swipe desktop"], "thumb and three fingers spreading: show the desktop, exactly once")
        },
        HandScript(name: "right-edge-in", hands: strokes(10, count: 2, d: CGSize(width: -9, height: 0), at: CGPoint(x: 438, y: 125))) { o in
            (o == ["swipe notifications"], "two fingers in from the right edge: Notification Centre, exactly once, no scroll")
        },
        // Richard, 2026-11-10: scrolling and pinching got mixed up. A scroll whose fingers drift apart stays a scroll, a
        // pinch whose fingers drift sideways stays a pinch, and neither turns into the other halfway.
        HandScript(name: "scroll-fingers-drifting-apart", hands: strokes(14, count: 2, d: CGSize(width: 0, height: -7), spread: { 60 + CGFloat($0) * 0.9 })) { o in
            let ok = o.first?.hasPrefix("scroll began") == true && o.last?.hasPrefix("scroll ended") == true && count(o, "pinch") == 0
                && count(o, "scroll changed") >= 11
            return (ok, "two fingers moving up while slowly parting: a scroll from start to end, never a zoom")
        },
        HandScript(name: "pinch-drifting-sideways", hands: strokes(14, count: 2, d: CGSize(width: 1.2, height: 0.4), spread: { 60 + CGFloat($0) * 3 })) { o in
            (o == ["pinch"], "two fingers spreading while drifting sideways: a zoom from start to end, no scroll at all")
        },
        HandScript(name: "pinch-then-move-together", hands: strokes(4, count: 2, d: .zero, spread: { 60 + CGFloat($0) * 4 })
                   + strokes(10, count: 2, from: 0.07, d: CGSize(width: 0, height: -9), spread: { _ in 72 })) { o in
            (o == ["pinch"], "a pinch that turns into fingers moving together stays a pinch until they lift")
        },
        HandScript(name: "resting-thumb-and-finger", hands: strokes(12, count: 1, d: CGSize(width: 5, height: -3), touches: 2)) { o in
            (o.isEmpty, "a resting thumb plus one moving finger is the pointer, never a scroll or a swipe")
        },
    ]
    static func describe(_ o: MultiFingerClassifier.Out) -> String {
        switch o {
        case .scroll(let d, let step): return String(format: "scroll \(step == .began ? "began" : step == .ended ? "ended" : "changed") %.1f %.1f", d.width, d.height)
        case .swipe(let s): return "swipe \(s)"
        case .glide(let v): return String(format: "glide %.0f %.0f", v.x, v.y)
        case .pinch: return "pinch"
        }
    }
    static func runHands() -> [String] {
        var lines: [String] = []
        for script in handScripts {
            var c = MultiFingerClassifier()
            var outs: [String] = []
            c.began()
            var events: [MultiFingerClassifier.Out] = []
            for h in script.hands {
                events += c.changed(count: h.count, touches: h.touches ?? h.count, at: h.at, width: 446, delta: h.delta, spread: h.spread, pinching: false)
            }
            events += c.ended(velocity: script.release, completed: true, pinching: false)
            for e in events {
                if case .glide(let v) = e {
                    // As the touch surface does: momentum begins, steps at 60 Hz until it stops or a finger lands.
                    outs.append("momentum began")
                    var g = Glide(velocity: v), n = 0
                    while let d = g.step(1.0 / 60) {
                        if let land = script.landAfter, n >= land { break }
                        outs.append(String(format: "momentum changed %.1f %.1f", d.width, d.height)); n += 1
                    }
                    outs.append(String(format: "momentum ended after %.2f s", Double(n) / 60))
                } else { outs.append(describe(e)) }
            }
            for line in outs { lines.append(#"{"case":"\#(script.name)","out":"\#(line)"}"#) }
            let (pass, what) = script.check(outs)
            lines.append(#"{"case":"\#(script.name)","assert":"\#(what)","pass":\#(pass)}"#)
        }
        return lines
    }
    static func describe(_ o: GestureClassifier.Out) -> String {
        switch o {
        case .move(let d): return String(format: "move %.1f %.1f", d.width, d.height)
        case .button(let down): return down ? "button down" : "button up"
        case .rightClick: return "right click"
        case .haptic(let h): return "haptic \(h)"
        }
    }
    static func write() {
        guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        try? (run().joined(separator: "\n") + "\n").write(to: dir.appendingPathComponent("screen-input-trace.jsonl"), atomically: true, encoding: .utf8)
    }
}

// Where the pointer is drawn: the picture's scale and offset in its space, and whether it's always shown.
struct CursorMap: Equatable {
    var scale: CGFloat
    var pan: CGSize
    var canvas: CGSize
    var mac: CGSize
    var always: Bool
    func point(_ m: CGPoint) -> CGPoint {
        CGPoint(x: (m.x - mac.width / 2) * scale + canvas.width / 2 + pan.width,
                y: (m.y - mac.height / 2) * scale + canvas.height / 2 + pan.height)
    }
}

#if os(iOS)
// The Mac's picture, as a plain layer: each new picture is set on it at the next display refresh, never through
// SwiftUI, so a scrolling page on the Mac moves as smoothly as the Mac sends it.
struct ScreenLayer: UIViewRepresentable {
    let screen: RemoteScreen
    var onRate: ((Int, Int) -> Void)?
    func makeUIView(context: Context) -> LayerView {
        let v = LayerView()
        v.screen = screen; v.onRate = onRate
        return v
    }
    func updateUIView(_ v: LayerView, context: Context) { v.screen = screen; v.onRate = onRate }
    static func dismantleUIView(_ v: LayerView, coordinator: ()) { v.stop() }

    final class LayerView: UIView {
        weak var screen: RemoteScreen?
        var onRate: ((Int, Int) -> Void)?
        private var link: CADisplayLink?
        private var shown = ScreenLayerMark()
        private var frames = 0, since: CFTimeInterval = 0, updatesThen = 0
        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .black
            // Never stretched: while the display turns, the layer's frame can lag the picture's shape for a moment, and
            // the Mac's picture was drawn squeezed (the designer's fourth review).
            layer.contentsGravity = .resizeAspect
            layer.minificationFilter = .linear
            layer.magnificationFilter = .linear
        }
        required init?(coder: NSCoder) { return nil }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { start() } else { stop() }
        }
        func start() {
            guard link == nil else { return }
            let l = CADisplayLink(target: Ticker(self), selector: #selector(Ticker.tick(_:)))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            l.add(to: .main, forMode: .common)
            link = l
            since = CACurrentMediaTime()
        }
        func stop() { link?.invalidate(); link = nil }
        func tick() {
            guard let screen else { return }
            if let image = screen.newerPicture(than: &shown) {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.contents = image
                CATransaction.commit()
                frames += 1
                screen.layerShowedPicture()
            }
            guard let onRate else { return }
            let now = CACurrentMediaTime()
            if now - since >= 1 {
                let updates = screen.updates
                onRate(Int((Double(frames) / (now - since)).rounded()), Int((Double(max(0, updates - updatesThen)) / (now - since)).rounded()))
                frames = 0; since = now; updatesThen = updates
            }
        }
    }
    // A display link holds its target, so it holds this rather than the view.
    final class Ticker: NSObject {
        weak var view: LayerView?
        init(_ view: LayerView) { self.view = view }
        @objc func tick(_ link: CADisplayLink) { view?.tick() }
    }
}

// The Mac's pointer, drawn on the phone where the phone has just put it: the Mac's own cursor image (an I-beam over
// text, a hand over a link) when the Mac sends it, a standard arrow until then, so there's never no pointer. It moves
// on the screen's cursorChanged, a layer move with no SwiftUI rebuild.
struct CursorOverlay: UIViewRepresentable {
    let screen: RemoteScreen
    let pad: TrackpadBox
    var map: CursorMap
    var image: CGImage?
    var hotspot: CGPoint
    func makeUIView(context: Context) -> CursorView {
        let v = CursorView()
        v.isUserInteractionEnabled = false
        v.pad = pad
        screen.cursorChanged = { [weak v] p in v?.place(p) }
        return v
    }
    func updateUIView(_ v: CursorView, context: Context) {
        v.map = map; v.image = image; v.hotspot = hotspot
        v.place(screen.cursor)
        screen.cursorChanged = { [weak v] p in v?.place(p) }
    }
    static func dismantleUIView(_ v: CursorView, coordinator: ()) { v.stop() }

    final class CursorView: UIView {
        var map = CursorMap(scale: 1, pan: .zero, canvas: .zero, mac: .zero, always: true)
        var image: CGImage? { didSet { if image !== oldValue { setImage() } } }
        var hotspot = CGPoint.zero
        weak var pad: TrackpadBox?
        private let pointer = CALayer()
        private var hideTimer: Timer?
        // The Mac's own arrow, black with its white edge, for when the Mac hasn't sent its pointer's picture yet (it only
        // sends one when the shape changes). Drawn, not a symbol: a white SF arrow wasn't the Mac's (Richard, 2026-11-07:
        // "i want the mac cursor maybe bigger but not that monstrosity").
        static let arrowSize = CGSize(width: 19, height: 28), arrowHot = CGPoint(x: 2.5, y: 2.5)
        private static let arrow: CGImage? = {
            let f = UIGraphicsImageRendererFormat(); f.scale = 3
            return UIGraphicsImageRenderer(size: arrowSize, format: f).image { ctx in
                let k: CGFloat = 1.12
                let pts: [CGPoint] = [(2, 2), (2, 19.5), (6.4, 15.3), (9.4, 22.4), (12.3, 21.2), (9.4, 14.3), (15.4, 14.3)].map { CGPoint(x: $0.0 * k, y: $0.1 * k) }
                let path = UIBezierPath(); path.move(to: pts[0]); pts.dropFirst().forEach { path.addLine(to: $0) }; path.close()
                path.lineJoinStyle = .round
                UIColor.white.setStroke(); path.lineWidth = 2.6; path.stroke()
                UIColor.black.setFill(); path.fill()
            }.cgImage
        }()
        override init(frame: CGRect) {
            super.init(frame: frame)
            pointer.shadowColor = UIColor.black.cgColor
            pointer.shadowOpacity = 0.55; pointer.shadowRadius = 1.5; pointer.shadowOffset = CGSize(width: 0, height: 1)
            pointer.magnificationFilter = .linear
            layer.addSublayer(pointer)
            setImage()
        }
        required init?(coder: NSCoder) { return nil }
        private func setImage() {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            pointer.contents = image ?? Self.arrow
            CATransaction.commit()
        }
        // Mac pixels to points for the pointer: the picture's own scale, half again larger, between 0.55 and 1.
        var pointerScale: CGFloat { min(1, max(0.55, map.scale * 1.5)) }
        func place(_ m: CGPoint) {
            let at = map.point(m)
            let size: CGSize, hot: CGPoint
            if let image {
                // The Mac's cursor at the picture's scale, but never larger than it is on the Mac itself (one Mac pixel to a
                // point), and never more than a normal arrow: zoomed or filled, it grew with the picture, and the Mac's
                // shake-to-find made it huge (Richard, 2026-11-06: "a huge cursor looks like shit").
                // In proportion to the picture, as the Mac draws it, but half again larger so it reads on a phone, and
                // never more than the Mac's own size: an oversized one (shake-to-find) is brought back to a normal arrow's.
                let side = CGFloat(max(image.width, image.height, 1))
                let k = pointerScale * (side > 48 ? 26 / side : 1)
                size = CGSize(width: CGFloat(image.width) * k, height: CGFloat(image.height) * k)
                hot = CGPoint(x: hotspot.x * k, y: hotspot.y * k)
            } else {
                let k = pointerScale
                size = CGSize(width: Self.arrowSize.width * k, height: Self.arrowSize.height * k); hot = CGPoint(x: Self.arrowHot.x * k, y: Self.arrowHot.y * k)
            }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            pointer.frame = CGRect(x: at.x - hot.x, y: at.y - hot.y, width: size.width, height: size.height)
            CATransaction.commit()
            show()
        }
        // Always there beside a trackpad; touched directly, it fades a moment after the last touch.
        private func show() {
            if pointer.opacity < 1 { pointer.opacity = 1 }
            hideTimer?.invalidate()
            guard !map.always else { return }
            let last = pad?.lastTouch ?? 0
            let left = max(0.05, 1.5 - (Date().timeIntervalSinceReferenceDate - last))
            hideTimer = Timer.scheduledTimer(withTimeInterval: left, repeats: false) { [weak self] _ in
                guard let self else { return }
                if Date().timeIntervalSinceReferenceDate - (self.pad?.lastTouch ?? 0) >= 1.45 { self.pointer.opacity = 0 }
            }
        }
        func stop() { hideTimer?.invalidate() }
    }
}

// The picture and the trackpad, each read as a Mac's trackpad would be, which SwiftUI's own gestures can't do.
//  - On the picture: a tap clicks there, two fingers right-click, a held finger right-clicks, a finger drags (from where
//    it landed), two fingers scroll and pinch, three and four are the Mac's gestures.
//  - On the trackpad: one finger is GestureClassifier's (pointer, taps, drags, press to click), read from the raw
//    touches with no dead zone; two to five fingers scroll, pinch and swipe.
struct TouchSurface: UIViewRepresentable {
    enum Mode { case picture, trackpad }
    var mode: Mode
    var macWidth: CGFloat = 0
    // Two fingers in from the left edge go back, from the right forward, only while scrolling can't carry the swipe
    // between pages itself; with smooth scrolling, the right edge brings in Notification Centre, as on a Mac.
    var edgeBack = true
    var onTap: (CGPoint) -> Void = { _ in }
    var onTwoFingerTap: (CGPoint) -> Void = { _ in }
    var onSmartZoom: (CGPoint) -> Void = { _ in }
    var onLongPress: (CGPoint) -> Void = { _ in }
    var onDrag: (TouchPhase, CGPoint, CGSize) -> Void = { _, _, _ in }
    var onTrack: (GestureClassifier.Out) -> Void = { _ in }
    var onScroll: (CGSize, ScrollStep) -> Void
    var onPinch: (TouchPhase, CGFloat, CGPoint) -> Void
    var onSwipe: (MacSwipe) -> Void
    // The Apple Pencil (USB-C: no hover, pressure or barrel gestures), told from a finger by its touch type: the tip is
    // the pointer, where it lands (`onPencilMove`); a tap clicks there, a press and drag drags or selects (`onPencil`), a
    // long press right-clicks (`onPencilSecondary`), and with `writing` Scribble types. Fingers keep everything else.
    // Nil: a Pencil is a finger, as on the trackpad.
    var onPencil: ((TouchPhase, CGPoint) -> Void)? = nil
    var onPencilMove: ((CGPoint) -> Void)? = nil
    var onPencilSecondary: ((CGPoint) -> Void)? = nil
    var writing = false
    var onWrite: ((String) -> Void)? = nil
    static let pencilDemo = Notification.Name("ScreenPencilDemo")

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> TouchView {
        let v = TouchView()
        v.backgroundColor = .clear
        v.isMultipleTouchEnabled = true
        let c = context.coordinator
        v.coordinator = c
        var recognizers: [UIGestureRecognizer] = []
        if mode == .picture {
            let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tap(_:)))
            let two = UITapGestureRecognizer(target: c, action: #selector(Coordinator.twoTap(_:)))
            two.numberOfTouchesRequired = 2
            let twoTwice = UITapGestureRecognizer(target: c, action: #selector(Coordinator.smartZoom(_:)))
            twoTwice.numberOfTouchesRequired = 2; twoTwice.numberOfTapsRequired = 2
            // On the picture a two-finger tap waits a moment to tell a right click from smart zoom.
            two.require(toFail: twoTwice)
            let long = UILongPressGestureRecognizer(target: c, action: #selector(Coordinator.long(_:)))
            long.minimumPressDuration = 0.55
            long.allowableMovement = 6
            let drag = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.drag(_:)))
            drag.minimumNumberOfTouches = 1; drag.maximumNumberOfTouches = 1
            recognizers += [tap, two, twoTwice, long, drag]
        }
        let multi = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.multi(_:)))
        multi.minimumNumberOfTouches = 2; multi.maximumNumberOfTouches = 5
        let pinch = UIPinchGestureRecognizer(target: c, action: #selector(Coordinator.pinch(_:)))
        multi.delegate = c; pinch.delegate = c
        c.multiG = multi; c.pinchG = pinch
        // On the trackpad a lift goes straight to the one-finger reading, not held back while these decide.
        if mode == .trackpad { multi.delaysTouchesEnded = false; pinch.delaysTouchesEnded = false }
        recognizers += [multi, pinch]
        if onPencil != nil {
            // The Pencil goes its own way (raw touches below): the finger gestures never see it.
            for g in recognizers { g.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)] }
            v.addSubview(c.field)
            c.field.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
            c.field.alpha = 0.02
            c.field.onText = { [weak c] t in c?.parent.onWrite?(t) }
            NotificationCenter.default.addObserver(c, selector: #selector(Coordinator.demo), name: Self.pencilDemo, object: nil)
        }
        for g in recognizers { v.addGestureRecognizer(g) }
        c.view = v
        return v
    }
    func updateUIView(_ uiView: TouchView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.setWriting(onPencil != nil && writing)
    }
    static func dismantleUIView(_ uiView: TouchView, coordinator: Coordinator) { coordinator.stopGlide(); coordinator.stopTicking() }

    final class TouchView: UIView {
        weak var coordinator: Coordinator?
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            coordinator?.raw(.began, touches, event, in: self)
            super.touchesBegan(touches, with: event)
        }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            coordinator?.raw(.moved, touches, event, in: self)
            super.touchesMoved(touches, with: event)
        }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            coordinator?.raw(.ended, touches, event, in: self)
            super.touchesEnded(touches, with: event)
        }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            coordinator?.raw(.cancelled, touches, event, in: self)
            super.touchesCancelled(touches, with: event)
        }
        // Three fingers here are the Mac's gestures, not the system's undo and copy.
        override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: TouchSurface
        private var classifier = GestureClassifier()
        // Every surface, so a touch on either stops a glide started on the other.
        private static let all = NSHashTable<Coordinator>.weakObjects()
        static func touched() { for c in all.allObjects { c.stopGlide() } }
        init(_ parent: TouchSurface) { self.parent = parent; super.init(); Self.all.add(self) }
        // Two fingers can pinch and scroll at once, and whichever is really happening wins by distance.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            (g is UIPinchGestureRecognizer && other is UIPanGestureRecognizer) || (g is UIPanGestureRecognizer && other is UIPinchGestureRecognizer)
        }

        // MARK: Raw touches
        enum Raw { case began, moved, ended, cancelled }
        func raw(_ phase: Raw, _ touches: Set<UITouch>, _ event: UIEvent?, in v: UIView) {
            if phase == .began {
                // A finger coming down stops a glide at once, as it does on a Mac, and warms the feedback for the touch.
                Self.touched()
                ScreenHaptics.prepare()
                longFired = false
            }
            var touches = touches
            if parent.onPencil != nil {
                let pencils = touches.filter { $0.type == .pencil }
                if !pencils.isEmpty { pencilTouches(phase, pencils, event, in: v); touches.subtract(pencils) }
                if touches.isEmpty { return }
            }
            guard parent.mode == .trackpad else { return }
            classifier.pad = v.bounds.size
            classifier.macWidth = max(parent.macWidth, 1)
            for t in touches {
                let id = ObjectIdentifier(t).hashValue
                switch phase {
                case .began: emit(classifier.began(id, at: t.location(in: v), t: t.timestamp))
                case .moved:
                    // Every sample the display took, not only the last, so a quick finger moves the pointer smoothly.
                    for s in event?.coalescedTouches(for: t) ?? [t] {
                        emit(classifier.moved(id, to: s.location(in: v), t: s.timestamp))
                    }
                case .ended: emit(classifier.ended(id, t: t.timestamp))
                case .cancelled: emit(classifier.cancelled(id))
                }
            }
            if classifier.idle { stopTicking() } else { startTicking() }
        }
        private func emit(_ outs: [GestureClassifier.Out]) { for o in outs { parent.onTrack(o) } }
        private var ticker: CADisplayLink?
        private func startTicking() {
            guard ticker == nil else { return }
            let l = CADisplayLink(target: self, selector: #selector(ticked(_:)))
            l.add(to: .main, forMode: .common)
            ticker = l
        }
        func stopTicking() { ticker?.invalidate(); ticker = nil }
        @objc private func ticked(_ l: CADisplayLink) {
            emit(classifier.tick(t: CACurrentMediaTime()))
            if classifier.idle { stopTicking() }
        }

        // MARK: The Pencil
        weak var view: UIView?
        let field = ScribbleField(frame: .zero)
        private var scribble: UIIndirectScribbleInteraction<TouchSurface.Coordinator>?
        private var pencilStart: (at: CGPoint, t: TimeInterval)?
        private var pencilDown = false
        private var pencilLong = false
        private var pencilTimer: Timer?
        static let pencilSlop: CGFloat = 4, pencilHold: TimeInterval = 0.5
        func pencilTouches(_ phase: Raw, _ ts: Set<UITouch>, _ event: UIEvent?, in v: UIView) {
            guard let t = ts.first else { return }
            pencilEvent(phase, at: t.location(in: v), t: t.timestamp, samples: (event?.coalescedTouches(for: t) ?? [t]).map { $0.location(in: v) })
        }
        // A Pencil touch, told apart as a tap, a drag or a hold. The build's Pencil comes through here too.
        func pencilEvent(_ phase: Raw, at: CGPoint, t: TimeInterval, samples: [CGPoint]) {
            // Writing, the strokes are Scribble's; only a tap (to put the caret in a field) reaches the Mac.
            if parent.writing {
                switch phase {
                case .began: pencilStart = (at, t)
                case .ended:
                    if let s = pencilStart, hypot(at.x - s.at.x, at.y - s.at.y) < 8, t - s.t < 0.35 {
                        parent.onPencilMove?(s.at); parent.onPencil?(.began, s.at); parent.onPencil?(.ended, s.at)
                    }
                    pencilStart = nil
                case .moved: break
                case .cancelled: pencilStart = nil
                }
                return
            }
            switch phase {
            case .began:
                // The pointer goes where the tip lands at once; the button waits to see a tap, a drag or a hold.
                pencilStart = (at, t); pencilDown = false; pencilLong = false
                parent.onPencilMove?(at)
                pencilTimer?.invalidate()
                pencilTimer = Timer.scheduledTimer(withTimeInterval: Self.pencilHold, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, let s = self.pencilStart, !self.pencilDown else { return }
                        self.pencilLong = true
                        self.parent.onPencilSecondary?(s.at)
                    }
                }
            case .moved:
                guard let s = pencilStart, !pencilLong else { return }
                if !pencilDown {
                    guard hypot(at.x - s.at.x, at.y - s.at.y) > Self.pencilSlop else { return }
                    pencilTimer?.invalidate()
                    pencilDown = true
                    parent.onPencil?(.began, s.at)
                }
                for c in samples { parent.onPencil?(.changed, c) }
            case .ended, .cancelled:
                pencilTimer?.invalidate()
                if pencilDown { parent.onPencil?(.ended, at) }
                else if phase == .ended, !pencilLong, let s = pencilStart { parent.onPencil?(.began, s.at); parent.onPencil?(.ended, s.at) }
                pencilStart = nil; pencilDown = false; pencilLong = false
            }
        }
        func setWriting(_ on: Bool) {
            guard let v = view else { return }
            if on, scribble == nil {
                let s = UIIndirectScribbleInteraction(delegate: self)
                v.addInteraction(s); scribble = s
            } else if !on, let s = scribble {
                v.removeInteraction(s); scribble = nil
                if field.isFirstResponder { field.resignFirstResponder() }
            }
        }
        // The build's Pencil (pose "screenpencil"), through pencilEvent's own rules and timer: a tap, a press and drag,
        // a long press (the hold's timer decides it, as with a real tip).
        @objc func demo() {
            guard let v = view, v.bounds.width > 1, let w = v.window,
                  w.hitTest(v.convert(CGPoint(x: v.bounds.midX, y: v.bounds.midY), to: w), with: nil) === v else { return }
            let b = v.bounds
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: b.width * x, y: b.height * y) }
            func now() -> TimeInterval { CACurrentMediaTime() }
            Task { @MainActor in
                pencilEvent(.began, at: at(0.3, 0.35), t: now(), samples: [])
                try? await Task.sleep(nanoseconds: 80_000_000)
                pencilEvent(.ended, at: at(0.3, 0.35), t: now(), samples: [])
                try? await Task.sleep(nanoseconds: 900_000_000)
                pencilEvent(.began, at: at(0.4, 0.4), t: now(), samples: [])
                for i in 1...30 {
                    let p = at(0.4 + 0.2 * CGFloat(i) / 30, 0.4 + 0.15 * CGFloat(i) / 30)
                    pencilEvent(.moved, at: p, t: now(), samples: [p])
                    try? await Task.sleep(nanoseconds: 33_000_000)
                }
                pencilEvent(.ended, at: at(0.6, 0.55), t: now(), samples: [])
                try? await Task.sleep(nanoseconds: 900_000_000)
                pencilEvent(.began, at: at(0.55, 0.3), t: now(), samples: [])
                try? await Task.sleep(nanoseconds: UInt64((Self.pencilHold + 0.3) * 1e9))
                pencilEvent(.ended, at: at(0.55, 0.3), t: now(), samples: [])
            }
        }

        // MARK: The picture's own gestures
        private var longFired = false
        private var ignoringDrag = false
        @objc func tap(_ g: UITapGestureRecognizer) { if g.state == .ended { parent.onTap(g.location(in: g.view)) } }
        @objc func twoTap(_ g: UITapGestureRecognizer) { if g.state == .ended { parent.onTwoFingerTap(g.location(in: g.view)) } }
        @objc func smartZoom(_ g: UITapGestureRecognizer) { if g.state == .ended { parent.onSmartZoom(g.location(in: g.view)) } }
        @objc func long(_ g: UILongPressGestureRecognizer) { if g.state == .began { longFired = true; parent.onLongPress(g.location(in: g.view)) } }
        @objc func drag(_ g: UIPanGestureRecognizer) {
            let t = g.translation(in: g.view)
            g.setTranslation(.zero, in: g.view)
            let at = g.location(in: g.view), delta = CGSize(width: t.x, height: t.y)
            switch g.state {
            case .began:
                // A held finger already right-clicked; moving it after doesn't also drag.
                ignoringDrag = longFired
                guard !ignoringDrag else { return }
                // The press goes down where the finger first landed, not where it had got to once the pan began.
                let start = CGPoint(x: at.x - t.x, y: at.y - t.y)
                parent.onDrag(.began, start, .zero); parent.onDrag(.changed, at, delta)
            case .changed: if !ignoringDrag { parent.onDrag(.changed, at, delta) }
            case .ended, .cancelled, .failed:
                if !ignoringDrag { parent.onDrag(.ended, at, .zero) }
                ignoringDrag = false
            default: break
            }
        }

        // MARK: Two to five fingers
        // What they mean is settled by how many came down and where: two scroll, or (from an edge) go back, forward or to
        // Notification Centre; three or four swipe; four pinch. A finger that lands a moment late still counts, until the
        // hand has really moved. A thumb resting at the trackpad's edge isn't one of them.
        // The two-to-five-finger rules live in MultiFingerClassifier, pure, so the build can run them; this feeds it.
        private var multiC = MultiFingerClassifier()
        private var pinching = false
        // The pinch's scale when it was decided, so the zoom starts from the fingers as they were then.
        private var pinchBase: CGFloat = 1
        weak var multiG: UIGestureRecognizer?
        weak var pinchG: UIGestureRecognizer?
        static func active(_ g: UIGestureRecognizer?) -> Bool { g?.state == .began || g?.state == .changed }

        private func spread(_ g: UIGestureRecognizer) -> CGFloat {
            let n = g.numberOfTouches
            guard n > 1, let v = g.view else { return 0 }
            var points: [CGPoint] = []
            for i in 0..<n { points.append(g.location(ofTouch: i, in: v)) }
            let cx = points.reduce(0) { $0 + $1.x } / CGFloat(n), cy = points.reduce(0) { $0 + $1.y } / CGFloat(n)
            return points.reduce(0) { $0 + hypot($1.x - cx, $1.y - cy) } / CGFloat(n)
        }
        // Touches that are really fingers: on the trackpad, less any resting thumb.
        private func count(_ g: UIGestureRecognizer) -> Int {
            parent.mode == .trackpad ? g.numberOfTouches - classifier.palms - classifier.undecided : g.numberOfTouches
        }
        @objc func multi(_ g: UIPanGestureRecognizer) {
            multiC.edgeBack = parent.edgeBack
            switch g.state {
            case .began, .changed:
                if g.state == .began {
                    stopGlide()
                    // A new hand unless its pinch is already under way (that pinch stays a pinch).
                    if !Self.active(pinchG) { multiC.newHand() }
                    multiC.began()
                }
                let t = g.translation(in: g.view)
                g.setTranslation(.zero, in: g.view)
                apply(multiC.changed(count: count(g), touches: g.numberOfTouches, at: g.location(in: g.view), width: g.view?.bounds.width ?? 0,
                                     delta: CGSize(width: t.x, height: t.y), spread: spread(g), pinching: pinching))
            case .ended, .cancelled, .failed:
                apply(multiC.ended(velocity: g.velocity(in: g.view), completed: g.state == .ended, pinching: pinching))
            default: break
            }
        }
        private func apply(_ outs: [MultiFingerClassifier.Out]) {
            for o in outs {
                switch o {
                case .scroll(let d, let step): parent.onScroll(d, step)
                case .swipe(let s): parent.onSwipe(s)
                case .glide(let v): glide(v)
                case .pinch: stopGlide()
                }
            }
        }

        // MARK: Momentum
        // After a flick the page keeps going and slows as a scroll view does, sent as the Mac's own momentum, until a
        // finger touches down again.
        private var link: CADisplayLink?
        private var coast = Glide(velocity: .zero)
        private var last: CFTimeInterval = 0
        private var gliding = false
        private func glide(_ v: CGPoint) {
            stopGlide()
            coast = Glide(velocity: v)
            last = CACurrentMediaTime()
            gliding = true
            parent.onScroll(.zero, .momentumBegan)
            let l = CADisplayLink(target: self, selector: #selector(glideTick(_:)))
            l.add(to: .main, forMode: .common)
            link = l
        }
        @objc private func glideTick(_ l: CADisplayLink) {
            let now = CACurrentMediaTime()
            let dt = max(0, min(now - last, 0.05)); last = now
            guard let d = coast.step(dt) else { stopGlide(); return }
            parent.onScroll(d, .momentum)
        }
        func stopGlide() {
            link?.invalidate(); link = nil
            if gliding { gliding = false; parent.onScroll(.zero, .momentumEnded) }
        }

        @objc func pinch(_ g: UIPinchGestureRecognizer) {
            let at = g.location(in: g.view)
            // Three or more fingers are a gesture of their own, never a zoom.
            if g.numberOfTouches > 2 || multiC.fingers >= 3 {
                if pinching { pinching = false; parent.onPinch(.ended, g.scale / max(pinchBase, 0.01), at) }
                return
            }
            // Zooms only once the two fingers' first points have made this a pinch (MultiFingerClassifier.two), and from
            // the scale it had then, so the zoom starts where the fingers are, without a jump; a scroll never zooms.
            switch g.state {
            case .began, .changed:
                if g.state == .began, !Self.active(multiG) { multiC.newHand() }
                // Before the fingers' middle has moved enough for a scroll to start, a clear parting or closing is a pinch.
                if multiC.two == .undecided, !Self.active(multiG), abs(g.scale - 1) >= 0.08 { multiC.lockPinch() }
                guard multiC.pinchLocked else { return }
                if !pinching { pinching = true; pinchBase = g.scale; stopGlide(); parent.onPinch(.began, 1, at) }
                parent.onPinch(.changed, g.scale / max(pinchBase, 0.01), at)
            case .ended, .cancelled, .failed:
                if pinching { parent.onPinch(.ended, g.scale / max(pinchBase, 0.01), at) }
                pinching = false; pinchBase = 1
            default: break
            }
        }
    }
}

// Types straight into the Mac as each key is pressed, with nothing to compose first.
extension TouchSurface.Coordinator: UIIndirectScribbleInteractionDelegate {
    // Scribble over the whole picture, into the one field, while Write is on.
    typealias ElementIdentifier = String
    func indirectScribbleInteraction(_ interaction: any UIInteraction, requestElementsIn rect: CGRect, completion: @escaping ([String]) -> Void) {
        completion(parent.writing ? ["mac"] : [])
    }
    func indirectScribbleInteraction(_ interaction: any UIInteraction, isElementFocused elementIdentifier: String) -> Bool { field.isFirstResponder }
    func indirectScribbleInteraction(_ interaction: any UIInteraction, frameForElement elementIdentifier: String) -> CGRect { view?.bounds ?? .zero }
    func indirectScribbleInteraction(_ interaction: any UIInteraction, focusElementIfNeeded elementIdentifier: String, referencePoint focusReferencePoint: CGPoint, completion: @escaping ((any UIResponder & UITextInput)?) -> Void) {
        if !field.isFirstResponder { field.becomeFirstResponder() }
        completion(field)
    }
}

struct KeyCatcher: UIViewRepresentable {
    @Binding var active: Bool
    var onText: (String) -> Void
    var onDelete: () -> Void
    final class Field: UIView, UIKeyInput {
        var onText: ((String) -> Void)?
        var onDelete: (() -> Void)?
        // Told when the keyboard goes for any reason (the system, the app leaving, the view rebuilt), so the toggle and the
        // layout follow it and nothing brings it back unasked.
        var onResign: (() -> Void)?
        // Asked for, but not yet in a window to take it: taken the moment it is.
        var wantsFocus = false
        override func resignFirstResponder() -> Bool {
            let done = super.resignFirstResponder()
            if done { wantsFocus = false; onResign?() }
            return done
        }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if wantsFocus, window != nil, !isFirstResponder, becomeFirstResponder() { wantsFocus = false }
        }
        var hasText: Bool { true }
        override var canBecomeFirstResponder: Bool { true }
        // While typing, three fingers are still the Mac's gestures, not the system's undo.
        override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }
        func insertText(_ text: String) { onText?(text) }
        func deleteBackward() { onDelete?() }
        var autocorrectionType: UITextAutocorrectionType = .no
        var autocapitalizationType: UITextAutocapitalizationType = .none
        var spellCheckingType: UITextSpellCheckingType = .no
        var smartQuotesType: UITextSmartQuotesType = .no
        var smartDashesType: UITextSmartDashesType = .no
        var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    }
    final class Coordinator { var wanted = false }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> Field { Field() }
    func updateUIView(_ v: Field, context: Context) {
        v.onText = onText
        v.onDelete = onDelete
        let binding = $active
        v.onResign = { DispatchQueue.main.async { if binding.wrappedValue { binding.wrappedValue = false } } }
        // Only a change of what he asked for moves the keyboard. Asserted on every redraw before, a keyboard the system
        // had put away came straight back up by itself.
        let was = context.coordinator.wanted
        context.coordinator.wanted = active
        guard was != active else { return }
        DispatchQueue.main.async {
            if active, !v.isFirstResponder { v.wantsFocus = !v.becomeFirstResponder() }
            if !active { v.wantsFocus = false; if v.isFirstResponder { _ = v.resignFirstResponder() } }
        }
    }
}
#else
struct ScreenLayer: View {
    let screen: RemoteScreen
    var onRate: ((Int, Int) -> Void)?
    var body: some View { Color.black }
}
struct CursorOverlay: View {
    let screen: RemoteScreen
    let pad: TrackpadBox
    var map: CursorMap
    var image: CGImage?
    var hotspot: CGPoint
    var body: some View { Color.clear }
}
struct TouchSurface: View {
    enum Mode { case picture, trackpad }
    var mode: Mode
    var macWidth: CGFloat = 0
    var edgeBack = true
    var onTap: (CGPoint) -> Void = { _ in }
    var onTwoFingerTap: (CGPoint) -> Void = { _ in }
    var onSmartZoom: (CGPoint) -> Void = { _ in }
    var onLongPress: (CGPoint) -> Void = { _ in }
    var onDrag: (TouchPhase, CGPoint, CGSize) -> Void = { _, _, _ in }
    var onTrack: (GestureClassifier.Out) -> Void = { _ in }
    var onScroll: (CGSize, ScrollStep) -> Void
    var onPinch: (TouchPhase, CGFloat, CGPoint) -> Void
    var onSwipe: (MacSwipe) -> Void
    // The Apple Pencil (USB-C: no hover, pressure or barrel gestures), told from a finger by its touch type: the tip is
    // the pointer, where it lands (`onPencilMove`); a tap clicks there, a press and drag drags or selects (`onPencil`), a
    // long press right-clicks (`onPencilSecondary`), and with `writing` Scribble types. Fingers keep everything else.
    // Nil: a Pencil is a finger, as on the trackpad.
    var onPencil: ((TouchPhase, CGPoint) -> Void)? = nil
    var onPencilMove: ((CGPoint) -> Void)? = nil
    var onPencilSecondary: ((CGPoint) -> Void)? = nil
    var writing = false
    var onWrite: ((String) -> Void)? = nil
    static let pencilDemo = Notification.Name("ScreenPencilDemo")
    var body: some View { Color.clear }
}
struct KeyCatcher: View {
    @Binding var active: Bool
    var onText: (String) -> Void
    var onDelete: () -> Void
    var body: some View { Color.clear }
}
#endif

// Shifted sideways just enough to keep its whole width on the display, with a 12 pt margin.
struct EdgeClamped<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var shift: CGFloat = 0
    var body: some View {
        content
            .fixedSize()
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { f in
                let width = EdgeClamped.displayWidth, base = f.minX - shift
                let want = base < 12 ? 12 - base : (base + f.width > width - 12 ? width - 12 - (base + f.width) : 0)
                if abs(want - shift) > 0.5 { shift = want }
            }
            .offset(x: shift)
    }
    @MainActor static var displayWidth: CGFloat {
        #if os(iOS)
        return UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.bounds.width ?? 400
        #else
        return 10_000
        #endif
    }
}

// For the build's shots only: what the display's reserved regions are and what the Screen made of them, each change once,
// to Caches/regions.txt, which the build collects (the cover's camera region couldn't be seen from a picture alone).
@MainActor enum RegionLog {
    static var last = ""
    static func note(_ line: String) {
        guard line != last, !(UserDefaults.standard.string(forKey: "pose") ?? "").isEmpty else { return }
        last = line
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("regions.txt")
        // The wall clock, so a film's waits can be read against the build's own launch times (sim.log).
        let t = Date().timeIntervalSince1970
        let data = Data((String(format: "%02d:%02d:%05.2f ", Int(t / 3600) % 24, Int(t / 60) % 60, t.truncatingRemainder(dividingBy: 60)) + line + "\n").utf8)
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(data); try? h.close() } else { try? data.write(to: url) }
    }
}

// Reads the Duo's hinge and says whether it's partly open, so the Screen's posture follows the hinge itself, at once.
struct HingeReader: ViewModifier {
    @Binding var folded: Bool?
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 27.1, *) {
            content.onHingeChange { _, new in
                let now: Bool? = new.hinge.map { $0.status == .partiallyOpen }
                if folded != now { withAnimation(RemoteScreenView.posture) { folded = now } }
            }
        } else { content }
        #else
        content
        #endif
    }
}

// A part of the Screen at its place in the plan. A part the plan puts away (the trackpad, the Mac's keys and the
// modifier row under the system keyboard; the function row when the tools go up the side) fades where it was, under
// whatever covers it, and comes back the same way. Its place was a zero rect at the top-left corner, so it shrank into
// that corner as it went and grew out of it as it came back (the "weird animation" of the keyboard key, 2026-11-10).
struct Placed<V: View>: View {
    let content: V
    let rect: CGRect
    @State private var last: CGRect?
    var body: some View {
        let shown = !rect.isEmpty
        let r = shown ? rect : (last ?? rect)
        content.frame(width: max(r.width, 0), height: max(r.height, 0))
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(shown)
            .position(x: r.midX, y: r.midY)
            .onChange(of: rect, initial: true) { _, n in if !n.isEmpty { last = n } }
    }
}
