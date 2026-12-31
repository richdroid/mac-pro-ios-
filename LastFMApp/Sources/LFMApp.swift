import SwiftUI
import Metal
#if canImport(UIKit)
import UIKit
#endif

@main
struct LastFMApp: App {
    @Environment(\.scenePhase) private var phase
    init() {
        LaunchLog.mark("app init")
        // Whatever the history's file refuses, said where it can be read afterwards: the launch log and the frame log of a
        // build's film, and the phone's own motion log (LFMHistoryFile.swift).
        HistoryFile.listen { s in
            LaunchLog.mark(s)
            Task { @MainActor in
                #if canImport(UIKit)
                HitchLog.shared.note(s)
                #endif
                Fresh.note("history refused", 0, ["said": s])
            }
        }
        // Home as he last saw it, for the first frame (LFMLaunch.swift).
        #if canImport(UIKit)
        LaunchPicture.preload()
        LaunchPicture.listen()
        #endif
        _ = FirstFrames.launching
        // The build's mock lives in an evening, so its day is full whatever hour the build runs.
        if LastFM.mockMode { Clock.pinEvening() }
        // The films' typing (-typeDemo, LFMFilmType.swift).
        #if canImport(UIKit)
        FilmType.start()
        #endif
        // The chart and the shelves worked out ahead of the first visit (PagesWarm, LFMCharts.swift).
        PagesWarm.start()
        // What the last launch kept, read for the store.
        Store.preload()
        // The scrobbler's catch-up on background refresh: registered before launch ends, as BGTaskScheduler asks.
        Scrobbler.registerBackground()
        // "Love this song" in this process: the name a song's love is under, for songs not handed to the widget yet.
        PlayingFacts.inApp = { Loves.name($0, $1) }
        // Open flat, Segoe UI rather than Zune's face (F14).
        WP.flat = { Thread.isMainThread ? MainActor.assumeIsolated { W8.on } : false }
        Z.w8Now = { Thread.isMainThread ? MainActor.assumeIsolated { W8.on } : false }
        // The first page with a chart (a Canvas) made SwiftUI load Metal and open the GPU on the main thread, inside that
        // page's push: 693 ms of the first hub's opening in the profile films (MTLCreateSystemDefaultDevice under dyld,
        // RenderBox's shared device). Opened here, off the main thread, while home comes up; later it is only looked up.
        DispatchQueue.global(qos: .utility).async { _ = MTLCreateSystemDefaultDevice() }
        // The launch's steps in the launch log (run 173 review, #32: 2.4 s between "app init" and "root appeared"
        // unexplained). Probe 173's samples: UIKit's accessibility start (CI's simulator runs with it on) 4.6-5.4 s, then
        // didFinishLaunching, the scene, and the first commit, ~1 s of which was home's view tree resolving its types and
        // the panorama laying out all four sections (now only the one at rest and the one peeking in).
        #if canImport(UIKit)
        if LaunchLog.on {
            let nc = NotificationCenter.default
            for (n, what) in [(UIApplication.didFinishLaunchingNotification, "did finish launching"), (UIScene.willConnectNotification, "scene connect"),
                              (UIScene.didActivateNotification, "scene active")] {
                var token: NSObjectProtocol?
                token = nc.addObserver(forName: n, object: nil, queue: .main) { _ in LaunchLog.mark(what); if let token { nc.removeObserver(token) } }
            }
        }
        #endif
    }
    // Home made (`up`) and the app in front, in whichever order the two come at launch: held outside any view, so neither
    // reads a copy from before the other.
    @MainActor private enum Front { static var up = false, active = false }
    @MainActor private func cameForward() {
        Store.shared.start(); Taste.shared.show(); Task { await Taste.shared.refresh() }
        LFMAccount.shared.refresh()
        Loves.shared.resume()
        if LFMAccount.shared.state == .waiting { Task { await LFMAccount.shared.finish() } }
        Scrobbler.shared.start()
        // What was true when he left and may not be now: who is listening, and which days "7 days" are.
        Friends.shared.returned(); ChartsModel.shared.returned()
        Task { await WidgetPush.register() }
        #if canImport(UIKit)
        // Back from the background: the system has had the app in other shapes meanwhile, to photograph it. The bar is read
        // again once all is still, and Home, if it is in front, kept for the next opening.
        BarClock.shared.sizeChanged()
        LaunchPicture.shared.settle()
        #endif
    }
    var body: some Scene {
        WindowGroup {
            LaunchGate(mounted: { Front.up = true; if Front.active { cameForward() } }) { RootView() }
                // A fold or a turn runs over a still of the screen, the app held at its old size until the turn is over, then
                // laid out once and cross-faded in (#40, P1: LFMTransit.swift PostureStill).
                .modifier(PostureFreeze())
                .background { PostureWatch().frame(width: 1, height: 1).allowsHitTesting(false).accessibilityHidden(true) }
                .preferredColorScheme(.dark)
                .onChange(of: phase) { _, p in
                    LaunchLog.mark("phase \(p)")
                    if p == .active {
                        // At launch, after home has been made (LaunchGate): the first frame waits for none of it.
                        Front.active = true
                        if Front.up { cameForward() }
                    } else if p == .background {
                        // (The picture of Home for the next opening is taken by the scene's own word: LaunchPicture.listen.)
                        Front.active = false
                        Store.shared.stop(); Scrobbler.shared.stop()
                        #if canImport(UIKit)
                        MotionProbe.shared.flush()
                        #endif
                    }
                }
                // Heard from the first frame, before home is made; RootView goes there once it is up.
                .onOpenURL { Links.shared.open($0) }
                // Start's sideways background made ready before any turn needs it (run 166 review item 6), and again for
                // each new window size (a fold moves the app to the other display).
                .background { Color.clear.onGeometryChange(for: CGSize.self) { $0.size } action: { _ in W8Warm.run() } }
                .onAppear {
                    LaunchLog.mark("root appeared")
                    #if canImport(UIKit)
                    MemoryBudget.shared.start()
                    HitchLog.shared.start()
                    MotionProbe.shared.start()
                    #endif
                }
        }
    }
}

// Where a push goes: a hub of the menu (with the section it opens on), or an artist, album or track.
enum Hub: String, Hashable, Sendable, CaseIterable {
    case nowPlaying, profile, charts, library, discover, history, scrobbling
    // Its word on home and its name in the small capitals over its pages.
    var word: String {
        switch self {
        case .nowPlaying: return "now playing"
        case .profile: return "profile"
        case .charts: return "charts"
        case .library: return "library"
        case .discover: return "discover"
        case .history: return "history"
        case .scrobbling: return "scrobbling"
        }
    }
    // Home's menu, in Zune HD's order of use: him, the charts and his collection, what's next, what's been, the scrobbler.
    static let menu: [Hub] = [.profile, .charts, .library, .discover, .history, .scrobbling]
}
enum Nav: Hashable, Sendable {
    case hub(Hub, Int?)
    case page(Go)
    case tag(String)
    case report(Int)
    // A report on any stretch he chose (#61): from, to, its name.
    case span(Int, Int, String)
    // A report on the stretch Charts stands on, whichever it is.
    case stretch(Stretch)
    // His tags on an artist, album or song, to add and remove (warden #69).
    case tagEdit(PinRef)
    // WP7's DatePicker page for one end of a chosen stretch (#61, Richard 12-16: "a full-page WP picker").
    case datePick(Bool)
    // An artist's whole biography (warden #84).
    case bio(String)
    // A friend's page (warden #71).
    case friend(String)
    case search
    case weeks
}

// One navigation model (Richard, 2026-11-24: "The back button should work more consistently"; "I want the menus to make
// sense … just make it a Zune app"). Zune HD's home is the root: the song on now as a tile, then the menu as huge words.
// Every hub and every artist, album and track page is pushed on this one stack, so Back is always the system's, in the
// same place for the posture (the Duo's side strip folded and open flat, the top bar open upright), with the edge swipe
// and the long press for history; no tab bar, no hidden bars, no hand-made Back.
struct RootView: View {
    // A build's pose (-hub, -tab) is pushed just after home's first frame, never built under it at launch: home made
    // out of sight under a hub was offered no size until 10 s into a Back swipe and drew black under the drag (run 93,
    // edge-back-pivot). A link at launch already comes after home's first frame.
    @State private var path: [Nav] = []
    @State private var opener = OpenRoute()
    @Namespace private var space
    private var links: Links { Links.shared }
    private var store: Store { Store.shared }
    var body: some View {
        let stack = $path
        // An artist, album or song page, WP7's way (gate on build 83: the zoom read as a cut, with the hub's small capitals
        // left over it): the page in front turns out about its left edge (0.15 s, ease in), the page is pushed with no
        // slide, and turns in from its first on-time frame (TurnstileIn). Black between, WP7's dark moment.
        // Since the build-92 audit (items 9-11) both are PushTurn's (LFMTransit.swift): the screen turns out in Core Animation
        // while the page is pushed under it, and the page turns in whole once its first frames are on screen. A detail page
        // waits (0.35 s at most) for its own figures, so it turns in whole rather than assembling in steps.
        opener.go = { g in
            guard !PushTurn.shared.busy else { return }
            if case .artist(let a) = g.route { ArtistPage.prefetch(a) } else { g.route.ask() }
            // The page's own ground, known from the row he pressed: under the leaving page from the tap (LFMTap.swift).
            let ground = g.route.ground
            PushTurn.shared.forward("page", waitsForPage: true, ground: { AnyView(PageGround(ref: ground, laid: true)) }, front: g.route.front.map { ($0, g.route.isSong) }) {
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { stack.wrappedValue.append(.page(g)) }
            }
        }
        opener.report = { d in
            guard !PushTurn.shared.busy else { return }
            PushTurn.shared.forward("hub", waitsForPage: true, ground: RootView.ground(.report(d))) {
                var tr = Transaction(); tr.disablesAnimations = true
                withTransaction(tr) { stack.wrappedValue.append(.report(d)) }
            }
        }
        opener.span = { f, t, n in
            guard !PushTurn.shared.busy else { return }
            PushTurn.shared.forward("hub", waitsForPage: true, ground: RootView.ground(.span(f, t, n))) {
                var tr = Transaction(); tr.disablesAnimations = true
                withTransaction(tr) { stack.wrappedValue.append(.span(f, t, n)) }
            }
        }
        opener.stretch = { st in
            guard !PushTurn.shared.busy else { return }
            PushTurn.shared.forward("hub", waitsForPage: true, ground: RootView.ground(.stretch(st))) {
                var tr = Transaction(); tr.disablesAnimations = true
                withTransaction(tr) { stack.wrappedValue.append(.stretch(st)) }
            }
        }
        opener.tagEdit = { r in
            guard !PushTurn.shared.busy else { return }
            PushTurn.shared.forward("hub", waitsForPage: true, ground: RootView.ground(.tagEdit(r))) {
                var tr = Transaction(); tr.disablesAnimations = true
                withTransaction(tr) { stack.wrappedValue.append(.tagEdit(r)) }
            }
        }
        opener.datePick = { from in
            guard !PushTurn.shared.busy else { return }
            PushTurn.shared.forward("hub", ground: RootView.ground(.datePick(from))) {
                var tr = Transaction(); tr.disablesAnimations = true
                withTransaction(tr) { stack.wrappedValue.append(.datePick(from)) }
            }
        }
        opener.bio = { a in
            guard !PushTurn.shared.busy else { return }
            PushTurn.shared.forward("hub", waitsForPage: true, ground: RootView.ground(.bio(a))) {
                var tr = Transaction(); tr.disablesAnimations = true
                withTransaction(tr) { stack.wrappedValue.append(.bio(a)) }
            }
        }
        opener.friend = { u in
            guard !PushTurn.shared.busy else { return }
            PushTurn.shared.forward("hub", waitsForPage: true, ground: RootView.ground(.friend(u))) {
                var tr = Transaction(); tr.disablesAnimations = true
                withTransaction(tr) { stack.wrappedValue.append(.friend(u)) }
            }
        }
        OpenRoute.main = opener
        opener.search = {
            guard !PushTurn.shared.busy else { return }
            PushTurn.shared.forward("hub", ground: RootView.ground(.search)) {
                var tr = Transaction(); tr.disablesAnimations = true
                withTransaction(tr) { stack.wrappedValue.append(.search) }
            }
        }
        opener.weeks = {
            guard !PushTurn.shared.busy else { return }
            PushTurn.shared.forward("hub", ground: RootView.ground(.weeks)) {
                var tr = Transaction(); tr.disablesAnimations = true
                withTransaction(tr) { stack.wrappedValue.append(.weeks) }
            }
        }
        opener.tag = { t in
            guard !PushTurn.shared.busy else { return }
            PushTurn.shared.forward("hub", ground: RootView.ground(.tag(t))) {
                var tr = Transaction(); tr.disablesAnimations = true
                withTransaction(tr) { stack.wrappedValue.append(.tag(t)) }
            }
        }
        opener.hub = { h, panel in
            guard !PushTurn.shared.busy else { return }
            PushTurn.shared.forward("hub", ground: RootView.ground(.hub(h, panel))) {
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { stack.wrappedValue.append(.hub(h, panel)) }
            }
        }
        return PaneReader { SidewaysPane {
            NavigationStack(path: $path) {
                HomeView()
                    .navigationDestination(for: Nav.self) { n in
                        Group {
                            switch n {
                            case .hub(let h, let panel): HubView(hub: h, panel: panel)
                            case .page(let g): RoutePage(go: g, space: space)
                            case .tag(let t): TagPage(tag: t)
                            case .report(let d): ReportPage(days: d)
                            case .span(let f, let t, let n): ReportPage(days: 0, span: (f, t, n))
                            case .stretch(let st): ReportPage(days: 0, stretch: st)
                            case .tagEdit(let r): TagEditPage(ref: r)
                            case .datePick(let from): DatePickPage(from: from)
                            case .bio(let a): BioPage(artist: a)
                            case .friend(let u): FriendPage(user: u)
                            case .search: LibrarySearchPage()
                            case .weeks: WeekPicker()
                            }
                        }
                        // The whole page turns in (PushTurn); its parts don't swing again on their own.
                        .environment(\.turnstileArrived, PushTurn.on)
                        // Its scroll place, kept through a fold or a turn under this push's own name (#41); forgotten on Back.
                        .environment(\.pageKeep, "push\(path.lastIndex(of: n) ?? path.count)|\(RootView.name(n))\(n.hashValue)")
                    }
                    .toolbarBackground(.hidden, for: .navigationBar)
            }
            .environment(\.zoomSpace, space)
            .environment(\.openRoute, opener)
            .tint(.white)
        } }
        // WP7's ContextMenu (LFMPin.swift): the page behind, as a picture, zooms to 0.94 while an item's menu is open.
        .overlay { PinMenuLayer() }
        // Windows 8.1's side pane for Start's colour, open flat (StartColourPanel, LFMStartTiles.swift).
        .overlay { StartColourLayer() }
        // WP's progress dots across the top edge while a refresh he asked for takes over half a second (Store.asking).
        .overlay(alignment: .top) { RefreshDots() }
        // ...and while a chart's picture is being made to share (LFMShare.swift).
        .overlay(alignment: .top) { ShareDots() }
        // The short note when something he pressed didn't go through (PressNote, LFMTheme.swift).
        .overlay(alignment: .top) { PressNoteBar() }
        #if canImport(UIKit)
        .background { TouchHook().frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true) }
        #endif
        // The window's size, for the bar's settled place (BarClock): read again once a turn or a fold has settled.
        .background {
            Color.clear.ignoresSafeArea()
                .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in BarClock.shared.sizeChanged() }
        }
        .onAppear {
            NavTransit.shared.onEnd = { BarClock.shared.refresh() }
            armBack()
        }
        .onChange(of: path) { old, p in
            armBack(); PinMenu.shared.close()
            // A page gone by Back takes its kept place with it: opened again, it starts at its top.
            if p.count < old.count { ScrollKeep.forget { ScrollRule.gone($0, now: p.count, left: old.count) } }
        }
        #if canImport(UIKit)
        // The screen in front, for the phone's motion telemetry (LFMMotion.swift).
        .onChange(of: path) { old, p in
            MotionProbe.screen = RootView.name(p.last)
            MotionProbe.shared.note(p.count > old.count ? "push " + MotionProbe.screen : "pop to " + MotionProbe.screen)
        }
        #endif
        .onChange(of: links.go) { _, g in
            guard let g else { return }
            links.go = nil
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { path = g }
        }
        .task {
            // A link that opened the app, or the build's pose.
            let posed = links.go ?? RootView.posed()
            links.go = nil
            guard !posed.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 120_000_000)
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { path = posed }
        }
        .task {
            // The artists' ranks worked out once the launch has settled, so the first artist page opened has its figures at
            // the turn (run 164 review, blocker 1).
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            await Task.detached(priority: .utility) { await HistoryDB.pages.warmRanks() }.value
            if await HubWarm.rest(pushed: true) { HeartTap.warm() }
        }
        .task {
            // The build's poses for the 12-16 pages: tags, a friend, a biography, the date picker, a chosen stretch's report.
            guard ["tags", "friend", "bio", "date", "span", "tag"].contains(Pose.name) else { return }
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            let h = store.hero
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) {
                switch Pose.name {
                case "tags": if let h { path.append(.tagEdit(PinRef(kind: .track, artist: h.artist, album: h.album, title: h.title, image: h.image))) }
                case "friend": path.append(.friend("northwindow"))
                case "tag": path.append(.tag("dream pop"))
                case "bio": path.append(.bio(store.insights.week.first?.name ?? h?.artist ?? ""))
                case "date": path.append(.datePick(true))
                default:
                    let now = Int(Clock.now.timeIntervalSince1970)
                    let r = LocalDay.span(LocalDay.today - 2, LocalDay.today, now: now)
                    path.append(.span(r.from, r.to, "the past 3 days"))
                }
            }
        }
        .task {
            // The build's poses: a page up over its hub.
            guard ["detail", "track", "artist", "album"].contains(Pose.name) else { return }
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard let h = store.hero else { return }
            switch Pose.name {
            case "artist": path.append(.page(Go(route: .artist(store.insights.week.first?.name ?? h.artist), zoom: nil)))
            case "album": path.append(.page(Go(route: .album(h.artist, h.album), zoom: nil)))
            default: path.append(.page(Go(route: .track(h), zoom: nil)))
            }
        }
    }

    // Back, tapped, is WP7's backward turnstile (out 0 to -80 degrees, in 50 to flat [S4]) instead of the system's slide,
    // which left the leaving page groundless with a rounded corner that snapped square (audit item 11). Set on the page in
    // front as each one arrives; the edge swipe and Back's long press are still the system's.
    private func armBack() {
        #if canImport(UIKit)
        let stack = $path
        PushTurn.shared.groundHere = { RootView.ground(stack.wrappedValue.last) }
        Task { @MainActor in
            for wait in [0.05, 0.45, 1.2] {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
                guard let nav0 = TopBar.navigation() else { continue }
                // Every page's back item without the long-press history menu (Back only ever goes back).
                for vc in nav0.viewControllers where !(vc.navigationItem.backBarButtonItem is NoMenuBackItem) {
                    vc.navigationItem.backBarButtonItem = NoMenuBackItem(title: "", style: .plain, target: nil, action: nil)
                }
                if wait > 1 { PushTurn.shared.standIfNone() }
                guard PushTurn.on, let nav = TopBar.navigation(), nav.viewControllers.count > 1, let top = nav.topViewController else { continue }
                if top.navigationItem.backAction != nil { continue }
                top.navigationItem.backAction = UIAction { _ in
                    let to = stack.wrappedValue.dropLast().last
                    PushTurn.shared.back(ground: RootView.ground(to)) {
                        var t = Transaction(); t.disablesAnimations = true
                        withTransaction(t) { if !stack.wrappedValue.isEmpty { stack.wrappedValue.removeLast() } }
                    }
                }
            }
        }
        #endif
    }

    // What a page stands on, for the moment before it is there (a hub opened, Back); nil where it isn't known.
    static func ground(_ n: Nav?) -> (() -> AnyView)? {
        switch n {
        case nil: return W8.on ? { AnyView(W8Background(pans: true)) } : { AnyView(Backdrop(ref: Ground.hubs.pick?.ref)) }
        case .hub(.nowPlaying, _)?: return { AnyView(NowBackdrop(song: Store.shared.shown)) }
        case .page(let g)?: let r = g.route.ground; return { AnyView(PageGround(ref: r)) }
        // The tags' page stands on its thing's picture, a biography on its artist's, the date picker on the hubs' open flat
        // and on Windows Phone's black folded and upright (nil: black is its ground).
        case .tagEdit(let r)?: let a = r.ref; return { AnyView(Backdrop(ref: a)) }
        case .bio(let a)?: let r = GroundKept.shared[GroundKept.artist(a)] ?? ArtistPhotos.shared.photo(a) ?? Seed.art[a] ?? ArtistPage.kept[a]?.cover; return { AnyView(PageGround(ref: r)) }
        case .datePick?: return W8.on ? { AnyView(Backdrop(ref: Ground.hubs.pick?.ref)) } : nil
        default: return { AnyView(Backdrop(ref: Ground.hubs.pick?.ref)) }
        }
    }
    static func name(_ n: Nav?) -> String {
        switch n {
        case nil: return "home"
        case .hub(let h, _)?: return h.rawValue
        case .tag?: return "tag"
        case .report?, .span?, .stretch?: return "report"
        case .tagEdit?: return "tags"
        case .datePick?: return "date"
        case .bio?: return "bio"
        case .friend?: return "friend"
        case .search?: return "search"
        case .weeks?: return "weeks"
        case .page(let g)?:
            switch g.route {
            case .artist: return "artist"
            case .album: return "album"
            case .track: return "track"
            }
        }
    }

    // Where the build opens (-hub name -panel n; the older -tab/-panel pairs map onto the hubs). With neither: home.
    static func posed() -> [Nav] {
        let d = UserDefaults.standard
        // Launch arguments arrive as strings.
        func int(_ k: String) -> Int? { d.string(forKey: k).flatMap { Int($0) } ?? (d.object(forKey: k) as? Int) }
        if let h = d.string(forKey: "hub") {
            if h == "home" { return [] }
            if let hub = Hub(rawValue: h) { return [.hub(hub, int("panel"))] }
            return []
        }
        guard let tab = int("tab") else { return [] }
        let panel = int("panel") ?? 0
        switch tab {
        case 0:
            switch panel {
            case 1: return [.hub(.nowPlaying, nil)]
            case 2: return [.hub(.profile, 1)]
            case 3: return [.hub(.profile, 2)]
            default: return [.hub(.profile, 0)]
            }
        case 1: return [.hub(.charts, nil)]
        case 2: return [.hub(.library, nil)]
        case 3: return [.hub(.discover, nil)]
        default: return []
        }
    }
}

// A hub's page, pushed: its pivot (or page) under the small capitals that name it.
struct HubView: View {
    let hub: Hub
    let panel: Int?
    @Environment(\.offscreen) private var offscreen
    @Environment(\.paneLayout) private var pane
    var body: some View {
        Group {
            switch hub {
            case .nowPlaying: NowPlayingHub(start: panel ?? 0)
            case .profile: ProfileHub(start: panel ?? 0)
            case .charts: ChartsTab(top: 0)
            case .library: LibraryTab(top: 0)
            case .discover: DiscoverHub(start: panel ?? 0)
            case .history: HistoryHub(start: panel ?? 0)
            case .scrobbling: ScrobbleHub(start: panel ?? 0)
            }
        }
        .environment(\.hubName, hub == .nowPlaying ? nil : hub.word)
        .onAppear { if !offscreen { FilmReady.mark("hub-\(hub.rawValue)") } }
        // The pages its rows open, made while it rests, when it is the first thing opened (Home and Charts see to it themselves).
        .task(id: pane) {
            guard !offscreen else { return }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            #if canImport(UIKit)
            if !Task.isCancelled, hub != .charts { await DetailWarm.run(pane: pane) }
            // Then what a fold or a turn will show of it.
            if !Task.isCancelled { await HubWarm.other(hub, pane: pane) }
            #endif
        }
        .background { if hub == .nowPlaying { NowBackdrop(song: Store.shared.shown) } else { Backdrop(ref: Ground.hubs.pick?.ref) } }
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
    }
}
private struct HubNameKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
    // The small capitals over a hub's pivot (WP7's application title): the hub's own name.
    var hubName: String? { get { self[HubNameKey.self] } set { self[HubNameKey.self] = newValue } }
}

// The page in front leaving for an artist, album or song page (WP7's turnstile out: 0 to 50 degrees about the left edge,
// ease in, faded), as a Core Animation animation on the top page's own layer: nothing of SwiftUI's changes at the tap.
@MainActor final class PageLeave {
    static let shared = PageLeave()
    var leaving = false
    nonisolated static let time = 0.15
    #if canImport(UIKit)
    static func turnOut() -> CALayer? {
        guard let v = TopBar.navigation()?.topViewController?.view else { return nil }
        let l = v.layer
        let w = max(l.bounds.width, 1)
        var p = CATransform3DIdentity; p.m34 = -1 / (w * 1.6)
        let turn = CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(w / 2, 0, 0),
                                                          CATransform3DMakeRotation(50 * .pi / 180, 0, 1, 0)),
                                       CATransform3DMakeTranslation(-w / 2, 0, 0))
        let t = CABasicAnimation(keyPath: "transform")
        t.fromValue = CATransform3DIdentity
        t.toValue = CATransform3DConcat(turn, p)
        let o = CABasicAnimation(keyPath: "opacity")
        o.fromValue = 1; o.toValue = 0
        let g = CAAnimationGroup()
        g.animations = [t, o]
        g.duration = time
        g.timingFunction = CAMediaTimingFunction(controlPoints: 0.62, 0, 0.84, 0.04)
        g.fillMode = .forwards
        g.isRemovedOnCompletion = false
        g.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(g, forKey: "leave")
        CATransaction.flush()
        return l
    }
    static func restore(_ l: CALayer?) { l?.removeAnimation(forKey: "leave") }
    #else
    static func turnOut() -> AnyObject? { nil }
    static func restore(_ l: AnyObject?) {}
    #endif
}

// Folded and turned sideways (short and wide) the app is Windows 8's throughout, as Start already is there and every push is
// (W8.on): its hubs and pages too, not WP pivots turned on their side (run 173 review: folded landscape had the W8 Start
// beside a sideways WP now-playing pivot, two languages in one posture). Upright and folded stay WP's.
private struct SidewaysPane<C: View>: View {
    @Environment(\.paneLayout) private var pane
    @State private var sideways = { var r = LiesRule(); r.see(Win.bounds.size); return r.short }()
    @State private var lies = Lies()
    @ViewBuilder let content: () -> C
    var body: some View {
        content()
            .environment(\.paneLayout, pane || sideways)
            .background {
                Color.clear.ignoresSafeArea()
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { s in
                        let short = lies.see(s).short
                        if sideways != short { sideways = short }
                    }
            }
    }
}

// The rule (LiesRule) kept by a view that reads its own size: the same answer in the layout pass that asks, keyboard up or not.
@MainActor final class Lies {
    private var rule = LiesRule()
    func see(_ s: CGSize) -> LiesRule { rule.see(s, window: Win.bounds.size); return rule }
    // A size read inside the safe area, and the whole it is of. The insets are asked for once for each size: asked for in every
    // layout they had Home and now playing worked out again in every frame of a drag, though neither the size nor the answer
    // changed (RestInsets.read says why).
    private static var whole: [CGSize: CGSize] = [:]
    func see(_ g: GeometryProxy) -> LiesRule {
        let s = g.size
        if let w = Self.whole[s] { return see(w) }
        let i = g.safeAreaInsets
        let w = CGSize(width: s.width + i.leading + i.trailing, height: s.height + i.top + i.bottom)
        if s.width > 100, s.height > 100, !RestHold.shared.holding { if Self.whole.count > 60 { Self.whole.removeAll() }; Self.whole[s] = w }
        return see(w)
    }
}
