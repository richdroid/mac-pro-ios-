import SwiftUI
import CoreText

// Home, as a Windows Phone 7 panorama (Richard, 2026-11-25: "just make this work as a zune windows phone app", "tiles r
// super important"): the app's name huge and light across the top, wider than the screen, sliding at a slower rate than
// the sections under it; then the sections side by side, each a little narrower than the screen so the next one shows at
// the right: "start", his live tiles (now playing, profile, today, charts, library, discover, rediscover, history,
// scrobbling); "menu", Zune HD's huge lowercase words; "just played" and "on repeat", covers as tiles. Open flat the start
// screen holds the left pane and the rest the right, nothing across the fold.
// Opening anything: everything on the screen turnstiles away about its left edge, 20 ms apart, the tapped one last, and
// the hub turns in. Back is the system's.
// Start lies under every other page. A turn of the phone that gives it another form (the panorama, Windows 8's hub) had it made anew
// inside the turn, unseen, before the page in front: a second of the three the old page was held up (run 272, posture-inner 45.18,
// posture-song-inner 9.95). Under another page it now leaves its old form at the turn and is made in the new one afterwards, at
// rest and in parts, or at once when he goes back to it.
@MainActor @Observable final class UnderTurn {
    static let shared = UnderTurn()
    private(set) var waits = false
    private(set) var stage: WarmStage?
    // Whether another page stands over it, and the form it has.
    @ObservationIgnored private var away = true
    @ObservationIgnored var wide: Bool?
    @ObservationIgnored private var left = false
    @ObservationIgnored private var job: Task<Void, Never>?
    // After a turn the new page is made in two steps: its ground and its title, which are on the screen as the turn ends, and then,
    // under them, what it holds (AfterTitle). Made whole, it left bare ground for as long as that took: 0.5 to 3.4 s (run 277).
    private(set) var titles = false
    func titlesFirst(_ on: Bool) {
        guard titles != on else { return }
        titles = on
        if !on { shownAt = CACurrentMediaTime() }
    }
    // What is out of sight waits until what is in sight has been drawn and has faded in (a second: on a slow phone the drawing is the long
    // part; run 281, posture-inner 117.45 to 119.00, the title alone while the pages beside it were made). No source: own.
    @ObservationIgnored private var shownAt: CFTimeInterval = 0
    var settling: Bool { Self.turning || titles || CACurrentMediaTime() - shownAt < 1 }
    static var turning: Bool {
        #if canImport(UIKit)
        PostureStill.shared.isUp
        #else
        false
        #endif
    }
    // Asked as Start is laid out: nothing of it now, its form being another than the one it had.
    func leaves(_ w: Bool) -> Bool {
        guard waits, let wide, wide != w else { wide = w; return false }
        left = true
        return true
    }
    func begins() {
        guard away else { return }
        job?.cancel()
        waits = true; left = false
        job = Task { [weak self] in
            repeat { try? await Task.sleep(nanoseconds: 100_000_000) } while !Task.isCancelled && (self?.settling ?? false)
            guard let self, !Task.isCancelled else { return }
            guard self.left else { self.waits = false; return }
            #if canImport(UIKit)
            @MainActor func rest() async { var n = 0; while !Task.isCancelled, n < 4 { n = HubWarm.quiet(pushed: true) ? n + 1 : 0; try? await Task.sleep(nanoseconds: 50_000_000) } }
            await rest()
            guard !Task.isCancelled else { return }
            let s = WarmStage()
            self.stage = s; self.waits = false
            for part in 1...6 {
                await rest()
                guard !Task.isCancelled else { return }
                s.shown = part
            }
            s.shown = 99
            HitchLog.shared.note("Start made in its new form, under the page in front")
            #else
            self.waits = false
            #endif
        }
    }
    // In front again: whole, whatever was still to come.
    func front() {
        away = false
        job?.cancel()
        if waits { waits = false }
        if let s = stage, s.shown < 99 { s.shown = 99 }
    }
    func behind() { away = true }
}

// What a page holds, for one made in a turn of the phone: there once its title and ground are on the screen (UnderTurn.titles), faded in
// (WinJS's fadeIn). Made at any other time it is simply there and listens to nothing.
struct AfterTitle<C: View>: View {
    @ViewBuilder let content: () -> C
    @State private var late = UnderTurn.shared.titles
    // Shown once, it stays through every later turn: only a page made anew comes in two steps.
    @State private var shown = false
    var body: some View {
        if !late || shown || !UnderTurn.shared.titles {
            content().transition(late ? .opacity.animation(.linear(duration: W8.fadeIn)) : .identity).onAppear { if late, !shown { shown = true } }
        }
    }
}

struct HomeView: View {
    @Environment(\.paneLayout) private var pane
    @Environment(\.openRoute) private var open
    @Environment(\.offscreen) private var offscreen
    @Environment(\.warmStage) private var stage
    // Sideways and short (folded and turned, under 500 pt tall): WP7's panorama is portrait only (study line 103), and
    // there it drew a giant "ast.fm" cut at the top and left with no tiles (posture-home 24-62 s). Windows 8's hub is
    // the landscape form (audit item 3).
    @State private var short = false
    @State private var lies = Lies()
    private var store: Store { Store.shared }
    var body: some View {
        // Which home is chosen in the same layout pass as the size it is for (run 172, prof-posture-home: chosen a pass later
        // through `short`, a turn laid the panorama out sideways at the new size first, then threw it away for the hub).
        GeometryReader { g in
            let wide = pane || lies.see(g).short
            if !offscreen, UnderTurn.shared.leaves(wide) { Color.clear }
            else if wide {
                // Open flat, the wide screen: a Windows 8 hub, not the phone's panorama (Richard, 11-26 on build 81: "look at
                // a windows 8 metro app").
                MetroHub(go: go)
            } else {
                HomePanorama(go: go)
            }
        }
        .environment(\.warmStage, offscreen ? stage : UnderTurn.shared.stage)
        .opacity(HomeLeave.shared.cleared ? 0 : 1)
        .background {
            Color.clear.ignoresSafeArea()
                .onGeometryChange(for: CGSize.self) { $0.size } action: { s in let now = lies.see(s).short; if short != now { short = now } }
        }
        // Home's entrance plays at launch only. Built any later (opened deep by a link or a build's pose, or made again by a
        // turn of the posture while a hub covers it), home is first seen under a Back, and there it must be whole at rest:
        // its parts waited at -80 degrees for the swipe to end, so the Back showed the bare ground and an edge-on title,
        // then home cut in (gate on build 83, open flat).
        .environment(\.turnstileArrived, Home.launchedWhole || !FirstFrames.launching)
        // Open flat, Windows 8's hub ground: one flat dark colour behind the groups (Xbox Music 8.1's), the imagery carried by
        // the hero (lastfm.md §30.6). Folded and upright the panorama draws its own picture.
        // Open flat and sideways, Windows 8's coloured Start (W8Background); folded and upright WP7's black.
        .background { if pane || short { W8Background(pans: true) } else { Color.black.ignoresSafeArea() } }
        .toolbarBackground(.hidden, for: .navigationBar)
        // Start's edit state: W8's app bar at the foot (sizes, unpin, done).
        // Start's edit bar open flat and sideways only (W8.1's); folded and upright the chosen tile carries WP8's badges.
        .overlay(alignment: .bottom) { if pane || short { StartEditBar() } }
        // 12-06, Richard: "get rid of the bottom thing … the stupid gray bar thing": no mini app bar on Home (HomeMiniBar kept, unused).
        // WP7's progress dots across the top, only while a refresh has taken over half a second.

        .animation(W8.decelerate(StartGrid.reposition), value: StartLayout.shared.editing)
        .onAppear {
            if !offscreen { UnderTurn.shared.front() }
            TileClock.shared.start(); HomeSwipe.moving = false; TouchTravel.swiped = false; StartReveal.shared.homeUp()
            #if canImport(UIKit)
            // Home in front again: a posture with no picture of it yet gets one once it rests (LFMLaunch.swift).
            if !offscreen { LaunchPicture.shared.settle() }
            #endif
        }
        // Back on home finds it as it was: everything flat again (reset once the hub has covered it).
        .onDisappear {
            if !offscreen { UnderTurn.shared.behind() }
            TileClock.shared.stop()
            if StartLayout.shared.editing { StartLayout.shared.end() }
            var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { HomeLeave.shared.chosen = nil; HomeLeave.shared.cleared = false }
        }
        .task(id: store.shown?.id) { if let s = store.shown { NowStats.shared.load(s, full: false) } }
        // What the rediscover tile shows, worked out off the main thread once the screen has settled.
        .task { try? await Task.sleep(nanoseconds: 2_500_000_000); RediscoverModel.shared.appear() }
        // Nothing found for the discover tile yet (its hub never opened): asked for once Home has rested, so it has covers to stand on.
        .task { try? await Task.sleep(nanoseconds: 6_000_000_000); if !Task.isCancelled, DiscoverModel.shared.recs.isEmpty { DiscoverModel.shared.appear() } }
        // The hubs prewarmed once home is at rest: the backdrops a hub and now playing open on, baked for the song shown,
        // so a push's first frame never waits on them (gate on build 71: bare frames after a tile tap).
        .task(id: store.shown?.id) {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let s = store.shown else { return }
            _ = await ArtStore.shared.treated(s.art, .muted)
            let tint = (ArtStore.shared.palette(s.art) ?? Palette.from(name: s.art.artist + s.art.album)).vivid
            if let photo = ArtistPhotos.shared.plain(s.artist) { _ = await ArtStore.shared.treated(photo, .tinted(tint)) }
            else { _ = await ArtStore.shared.treated(s.art, .duotone) }
        }
        // Each hub drawn once, small and unseen, while home rests, and his figures worked out: a hub's first push spent
        // 0.4-0.9 s resolving its view types for the first time (profile runs 10-13: swift_conformsToProtocol and the
        // metadata of every hub under the push), a bare backdrop the whole time. Drawn into a bitmap, nothing of theirs
        // runs; done before the tiles start turning.
        // Per layout (run 165 review A: open flat Start's hero to now playing built its W8 hub cold, 1.8-3.4 s): drawn as the
        // window shows them, the W8 hubs open flat and the pivots folded or upright, again when a fold changes which.
        .task(id: pane) { await HubWarm.run(pane: pane) }
    }

    private func order(_ key: String) -> TurnstileOut { TurnstileOut(index: Home.order(key), count: Home.count) }

    // Since the build-92 audit (item 9): the push is PushTurn's (LFMTransit.swift). Home as it is on screen turns out in
    // Core Animation from the tap, the hub is pushed under it at once, and the hub turns in once its first frames are on
    // screen. The SwiftUI turn-out per part ran on the main thread the hub's build stalled: it showed as a cut to black,
    // ~0.45 s of black and one frame of the turn-in (home-tap 39.0-39.7 s).
    private func go(_ key: String, _ hub: Hub, _ panel: Int?) {
        guard !PushTurn.shared.busy else { return }
        // A swipe begun on a tile or word, or one let go while the panorama still moves, is never a tap (WP7; gate on
        // build 71: a quick flick across the menu open flat opened History).
        if (TouchTravel.swiped && TouchClock.shared.pans) || HomeSwipe.moving { TouchTravel.swiped = false; return }
        open.hub(hub, panel)
    }
}

// Open flat, a Windows 8 hub page (Richard, 2026-11-26 on build 81 open flat: "look at a windows 8 metro app also the way
// this scroll bar is placed is retarded"; study: ~/.claude/design/reference/zune/w8-metro-hub-study.md). One surface that
// pans sideways as a whole: the app's name top left in Light at the page header's place (42 pt Segoe UI Light, its
// baseline 100 px down, 120 px in), then groups side by side from 140 px down, 80 px apart, each under its own 20 pt
// header: start (his live tiles, now playing as the 2x2 hero), menu (the hubs' words in columns), just played and on
// repeat (covers in rows). Everything fits the height, so nothing scrolls up and down and there is no bar down the seam;
// the one scroll bar is Windows 8's own, thin across the foot, shown only while it pans. Sizes from a 768 px tall page,
// scaled to the screen's height.
private struct MetroHub: View {
    let go: (String, Hub, Int?) -> Void
    @State private var rest = RestInsets("home wide")
    // Where the hub is panned: put back at its start on a fold, an unfold or a turn (see below).
    @State private var pan = ScrollPosition(edge: .leading)
    @State private var zoomedOut = false
    // A pinch the way the hub cannot zoom (apart when it is zoomed in, together when it is zoomed out): how far it has
    // swelled for it, and about where (the fingers' middle).
    @State private var swell: CGFloat = 1
    @State private var swellAt: UnitPoint = .center
    // Where each group starts in the hub's content (the zoomed-out view's landing), read off its layout, never observed.
    @State private var spots = ZoomSpots()
    private var store: Store { Store.shared }
    // The pinch (ZoomRule, tested; WinJS SemanticZoom.js 902, 940, 1479-1514). The way it can zoom, it zooms when the
    // fingers lift: together past 0.85 zooms out, apart from the zoomed-out view zooms back in where the hub stood. The
    // other way the view swells to 1.05 (0.95 zoomed out) about the fingers' middle in 333 ms on Windows 8's curve, stays
    // so while the fingers are down, and goes back the same way when they lift; a pinch that has swelled it zooms nothing.
    // Under Reduce Motion nothing swells (C2); the zoom itself still answers.
    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { v in
                guard swell == 1, !Ease.still, !StartLayout.shared.editing, ZoomRule.ask(zoomedOut: zoomedOut, magnification: Double(v.magnification)) == .bounce else { return }
                swellAt = v.startAnchor
                withAnimation(W8.decelerate(ZoomRule.bounceTime)) { swell = CGFloat(ZoomRule.bounced(zoomedOut: zoomedOut)) }
                #if canImport(UIKit)
                HitchLog.shared.note("zoom bounce")
                #endif
            }
            .onEnded { v in
                if swell != 1 { withAnimation(W8.decelerate(ZoomRule.bounceTime)) { swell = 1 }; return }
                guard !StartLayout.shared.editing, ZoomRule.ask(zoomedOut: zoomedOut, magnification: Double(v.magnification)) == .zoom else { return }
                withAnimation(SemanticZoom.curve) { zoomedOut.toggle() }
            }
    }
    var body: some View {
        GeometryReader { out in
            let insets = rest.read(out).insets
            GeometryReader { g in
                let H = max(g.size.height, 1)
                let u = min(1.15, max(0.8, H / 768))
                // Folded and turned (678 × 466 beside the strip) the hub's two sections were squeezed to 60 % to stand whole
                // side by side, and their names cut ("Nadia So…", "first list…", "scrobbling since…" on three lines; run
                // 174 review): there each section keeps its own width, the margins are a third tighter, and the hub pans to
                // the next section, which peeks at the edge as a Windows 8.1 hub's does in a narrow window.
                let compact = H < 500 && g.size.width < 800
                let left = insets.leading + (compact ? 40 : 120) * u
                let headSize = 56 * u
                let m = HomePanorama.metrics(headSize)
                let headTop = 100 * u - m.ascender
                let contentTop = 140 * u
                // In the edit state the bar's height more at the foot, so the last row clears it (W8.1's customise made room
                // too, for its group names; run 124: the bar hid the last tile's name).
                let foot = max(50 * u, insets.bottom + 24) + (StartLayout.shared.editing ? StartEditBar.band : 0)
                let sub = 44 * u
                let rows = H - contentTop - foot - sub
                // Windows 8.1's grid (MSDN hh781198): 150 px medium tiles, 70 px small, 310 wide, so the gutter is 10 px, a
                // fifteenth of the medium tile; three medium rows fill the band (Richard, 12-04: "these tiles look nothing like
                // windows 8").
                let t = max(90, floor(rows * 15 / 47))
                let gap = max(6, (t / 15).rounded())
                // The 8.1 hub's hero: the first section, the screen's full height from its very left edge, no header (study
                // §3); the song on now or last played, his cover.
                // At most 0.42 of the width, and narrow enough that two whole wide columns of Start show beside it at rest
                // (fable-audit-1209 fix 5: the hero took 63 % and Start began at 84 % of the width).
                // And no wider than the cover it shows whole. From the tiles as they are at rest: arranging Start changes
                // neither its width nor where its picture and words stand.
                let tRest = max(90, floor((H - contentTop - max(50 * u, insets.bottom + 24) - sub) * 15 / 47)), gapRest = max(6, (tRest / 15).rounded())
                let heroW = CGFloat(HeroRule.width(screen: Double(g.size.width), u: Double(u), tile: Double(tRest), gap: Double(gapRest)))
                let heroBar: CGFloat = StartLayout.shared.editing ? StartEditBar.band : 0
                // The hero's words and the hub's title stand on one left edge.
                let heroEdge = insets.leading + 40 * u
                ZStack(alignment: .topLeading) {
                    ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 80 * u) {
                            tile("now", .nowPlaying, nil, w: heroW, h: H) {
                                AfterTitle { MetroHero(u: u, edge: heroEdge, rowTop: contentTop + sub, tile: tRest, gap: gapRest, bar: heroBar) }
                            }
                                .modifier(EnterPage(index: 0, u: u))
                                .id("z-hero")
                            VStack(alignment: .leading, spacing: 0) {
                                Color.clear.frame(height: contentTop)
                                // (The groups' names with their items: without them they stood side by side, run 281, posture-home-inner 98.76.)
                                AfterTitle { HStack(alignment: .top, spacing: 80 * u) {
                                    group("start", 1, sub, u, tilesEnter: true) { startTiles(t, gap).modifier(ZoomSize(id: "z-start", spots: spots)) }.id("z-start").modifier(ZoomSpot(id: "z-start", spots: spots))
                                    group("menu", 2, sub, u) {
                                        menuFace(t, gap, u).modifier(ZoomSize(id: "z-menu", spots: spots))
                                    }
                                    .id("z-menu").modifier(ZoomSpot(id: "z-menu", spots: spots))
                                    if !Quickplay.albums(store.recent).isEmpty {
                                        group("just played", 3, sub, u, key: "h-played", opens: (.history, 1)) { covers(t, gap).modifier(ZoomSize(id: "z-played", spots: spots)) }
                                            .id("z-played").modifier(ZoomSpot(id: "z-played", spots: spots))
                                    }
                                    if !store.insights.week.isEmpty {
                                        group("on repeat", 3, sub, u, key: "h-repeat", opens: (.charts, nil)) { artists(t, gap).modifier(ZoomSize(id: "z-repeat", spots: spots)) }
                                            .id("z-repeat").modifier(ZoomSpot(id: "z-repeat", spots: spots))
                                    }
                                } }
                            }
                        }
                        .padding(.trailing, 120 * u)
                        .coordinateSpace(.named("w8hub.content"))
                        .frame(height: H, alignment: .topLeading)
                    }
                    // The hub pans only left of the side strip, clipped there: "profile" in the menu group ran under the
                    // strip's clock and wifi (Richard's open-flat shot, 11-27). The ground still runs under the strip.
                    // Since 12-08 ("the sidebar thing is like stupid"), the hub pans across the whole screen, under the strip
                    // too: only its title (top left) and the strip's own clock and Back share that edge's top.
                    .frame(width: max(1, g.size.width), alignment: .leading)
                    .clipped()
                    // A fold, an unfold or a turn opens the hub afresh at its start, as Windows 8 opens a hub: the pan's
                    // offset from the posture before left a sliver of the hero at the left edge (Richard, 11-27: "when I
                    // fold in app").
                    // Not rebuilt for it any more (it was `.id(width)`: every width a fold animates through built the whole hub
                    // again, part of the 0.6-2.9 s freezes on a fold, audit item 4): the pan is put back at the start once.
                    .scrollPosition($pan)
                    .onChange(of: Int(g.size.width.rounded())) { _, _ in
                        var t = Transaction(); t.disablesAnimations = true
                        withTransaction(t) { pan.scrollTo(edge: .leading) }
                    }
                    // Windows 8's panning indicator instead of the system's bar (study §5): thin, at the foot, only while it pans.
                    .scrollIndicators(.hidden)
                    .onScrollPhaseChange { _, p in
                        HomeSwipe.moving = p != .idle; Store.shared.scrolling = p != .idle
                        PanBar.shared.panning(p != .idle)
                    }
                    .onScrollGeometryChange(for: PanBar.Spot.self) { g in
                        PanBar.Spot(x: g.contentOffset.x, content: g.contentSize.width, view: g.containerSize.width)
                    } action: { _, v in PanBar.shared.spot = v }
                    // Windows 8.1's semantic zoom (fable-audit-1209 fix 14): pinch the hub closed and it zooms (333 ms, SemanticZoom.curve) to
                    // its sections as tiles; a tap pans to that section and zooms back in (the pinch itself is `pinch`, below).
                    .scaleEffect(zoomedOut ? SemanticZoom.factor : 1)
                    .opacity(zoomedOut ? 0 : 1)
                    // The build's film of the zoom (-zoomOut YES; CI's touch tool can't pinch): zoomed out 6 s in, as a pinch would.
                    .task {
                        // -zoomBounce YES: 4 s in, the swell a pinch apart makes, held half a second, and back.
                        if UserDefaults.standard.bool(forKey: "zoomBounce") {
                            try? await Task.sleep(nanoseconds: 4_000_000_000)
                            swellAt = .center
                            withAnimation(W8.decelerate(ZoomRule.bounceTime)) { swell = CGFloat(ZoomRule.bounced(zoomedOut: zoomedOut)) }
                            #if canImport(UIKit)
                            HitchLog.shared.note("zoom bounce")
                            #endif
                            try? await Task.sleep(nanoseconds: 833_000_000)
                            withAnimation(W8.decelerate(ZoomRule.bounceTime)) { swell = 1 }
                        }
                        guard UserDefaults.standard.bool(forKey: "zoomOut") else { return }
                        try? await Task.sleep(nanoseconds: 6_000_000_000)
                        withAnimation(SemanticZoom.curve) { zoomedOut = true }
                    }
                    .overlay {
                        if zoomedOut {
                            SemanticZoom(u: u, left: left, faces: [
                                // The hero drawn in the tile groups' band, the same top and height as theirs (run 175 review, #36: the
                                // tile groups stood half the hero's height and started lower, so the row read as two scales). Every
                                // group is now one band of the hub, scaled as one, so they line up top and foot at full height.
                                SemanticZoom.Face(id: "z-hero", name: store.shown?.nowPlaying == true ? "now playing" : "last played",
                                      size: CGSize(width: heroW, height: 3 * t + 2 * gap), top: contentTop + sub,
                                      view: AnyView(MetroHero(u: u, edge: heroEdge, rowTop: contentTop + sub, tile: tRest, gap: gapRest, bar: heroBar).frame(width: heroW, height: H, alignment: .topLeading)
                                        .offset(y: -(contentTop + sub)).frame(width: heroW, height: 3 * t + 2 * gap, alignment: .topLeading).clipped())),
                                SemanticZoom.Face(id: "z-start", name: "start", size: spots.size["z-start"] ?? CGSize(width: 4 * t + 3 * gap, height: 3 * t + 2 * gap),
                                      top: contentTop + sub, view: AnyView(startTiles(t, gap))),
                                SemanticZoom.Face(id: "z-menu", name: "menu", size: spots.size["z-words"] ?? CGSize(width: 4 * t, height: 3 * t + 2 * gap),
                                      top: contentTop + sub, view: AnyView(words(t, gap, u))),
                                // The menu's list of tiles, its own column zoomed out, so named as one (run 174 review, #36: a fourth
                                // column of small squares had no caption).
                                SemanticZoom.Face(id: "z-tiles", name: "tiles", size: spots.size["z-tiles"] ?? CGSize(width: 2 * t, height: 3 * t + 2 * gap),
                                      top: contentTop + sub, view: AnyView(TileList(w8: true, rows: max(1, Int((t * 3 + gap * 2) / 62)), go: go))),
                            ] + (Quickplay.albums(store.recent).isEmpty ? [] : [
                                SemanticZoom.Face(id: "z-played", name: "just played", size: spots.size["z-played"] ?? CGSize(width: 4 * t + 3 * gap, height: 3 * t + 2 * gap),
                                                  top: contentTop + sub, view: AnyView(covers(t, gap))),
                            ]) + (store.insights.week.isEmpty ? [] : [
                                SemanticZoom.Face(id: "z-repeat", name: "on repeat", size: spots.size["z-repeat"] ?? CGSize(width: 4 * t + 3 * gap, height: 3 * t + 2 * gap),
                                                  top: contentTop + sub, view: AnyView(artists(t, gap))),
                            ])) { picked in
                                let id = picked == "z-tiles" ? "z-menu" : picked
                                withAnimation(SemanticZoom.curve) { zoomedOut = false }
                                // The group lands at the hub's left margin, as 8.1's Start lands a group chosen zoomed out (run 164
                                // review, blocker 10: scrolled to its leading edge, "menu" sat against the screen's edge with
                                // "charts" and "library" clipped). The hero, first, lands at the start.
                                if id == "z-hero" { withAnimation(W8.decelerate(0.367)) { pan.scrollTo(edge: .leading) } }
                                else if let x = spots.x[id] { withAnimation(W8.decelerate(0.367)) { pan.scrollTo(x: max(0, x - left)) } }
                                else { withAnimation(W8.decelerate(0.367)) { proxy.scrollTo(id, anchor: .leading) } }
                            }
                            .transition(.opacity.combined(with: .scale(scale: 1 / SemanticZoom.factor)))
                        }
                    }
                    // Both views swell together about the fingers when a pinch asks for the zoom there is none of.
                    .scaleEffect(swell, anchor: swellAt)
                    .simultaneousGesture(pinch)
                    }
                    PanIndicator(left: left, right: 120 * u, bottom: max(insets.bottom, 0) + 10 * u)
                    // The hub's title stays where it is while the sections pan under it (study §3, the 8.1 Hub).
                    Text(Home.title).font(.zuneLower(size: headSize)).tracking(-0.5)
                        .foregroundStyle(.white).lineLimit(1).fixedSize()
                        .padding(.leading, heroEdge - 2).offset(y: headTop)
                        .allowsHitTesting(false)
                        .accessibilityAddTraits(.isHeader)
                        .modifier(TurnstileOut(index: Home.order("title"), count: Home.count))
                        .modifier(EnterPage(index: 0, u: u))
                }
            }
            .ignoresSafeArea()
        }
        .watched(rest)
    }

    // A group: its header (Windows 8's subheader, 20 pt Light), then its items.
    // A group: its header (Windows 8's subheader, 20 pt Light; one that opens a page carries the chevron), then its items.
    // `tilesEnter`: its tiles enter column by column themselves (StartGrid), so only the header enters with the group.
    private func group<C: View>(_ name: String, _ i: Int, _ sub: CGFloat, _ u: CGFloat, key: String? = nil, opens: (Hub, Int?)? = nil, tilesEnter: Bool = false, @ViewBuilder _ c: @escaping () -> C) -> some View {
        let head = HStack(alignment: .firstTextBaseline, spacing: 8 * u) {
            Text(name).font(.zuneLower(size: 27 * u)).foregroundStyle(.white).lineLimit(1).fixedSize()
            // Windows 8.1's interactive HubSection header carries a chevron after its name (Segoe UI Symbol E26B; SF stand-in).
            if opens != nil { Image(systemName: "chevron.right").font(.system(size: 15 * u, weight: .light)).foregroundStyle(.white.opacity(0.8)) }
        }
        .frame(height: sub, alignment: .topLeading)
        .modifier(TurnstileOut(index: Home.order(key ?? "h-" + (name == "menu" ? "menu" : "start")), count: Home.count))
        .accessibilityAddTraits(.isHeader)
        return VStack(alignment: .leading, spacing: 0) {
            if let o = opens, let key { Button { go(key, o.0, o.1) } label: { head.contentShape(Rectangle()) }.buttonStyle(W8Press()) }
            else { head.modifier(EnterPage(index: tilesEnter ? i : -1, u: u)) }
            WarmPart(i) { c() }.modifier(TurnstileOut(index: key.map { Home.order($0) } ?? -1, count: Home.count))
        }
        .modifier(EnterPage(index: tilesEnter ? -1 : i, u: u))
    }

    private func tile<C: View>(_ key: String, _ hub: Hub, _ panel: Int?, w: CGFloat, h: CGFloat, @ViewBuilder _ c: () -> C) -> some View {
        Button { go(key, hub, panel) } label: { c().frame(width: w, height: h) }
            // Windows 8's press (WinJS pointerDown/pointerUp), not WP7's tilt: this is the W8 hub.
            .buttonStyle(W8Press())
            .modifier(TurnstileOut(index: Home.order(key), count: Home.count))
    }

    // His live tiles in three rows, flowing right in columns (now playing is the hero before them).
    private func startTiles(_ t: CGFloat, _ gap: CGFloat) -> some View {
        // His start (LFMStartTiles.swift) in the hub's three rows of tiles, W8's press; more tiles run on in blocks to the
        // right, as Windows 8's start groups did.
        StartGrid(medium: t, gap: gap, maxRows: 6, blockGap: gap, groupGap: 70 * (t / 150), w8: true, go: go)
    }
    // The menu group: his hubs as words, then the live tiles that aren't hubs, as 8.1's All apps listed apps (small tile,
    // name; press and hold one: "Pin to Start").
    private func menuFace(_ t: CGFloat, _ gap: CGFloat, _ u: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 56 * u) {
            words(t, gap, u).modifier(ZoomSize(id: "z-words", spots: spots))
            TileList(w8: true, rows: max(1, Int((t * 3 + gap * 2) / 62)), go: go).modifier(ZoomSize(id: "z-tiles", spots: spots))
        }
    }
    private func words(_ t: CGFloat, _ gap: CGFloat, _ u: CGFloat) -> some View {
        let size = min(64 * u, floor(t * 0.5))
        let colW = (Hub.menu.map { textWidth($0.word, size: size, tracking: -1.2, weight: -0.4, face: Z.lower()) }.max() ?? 200) + 40 * u
        return LazyHGrid(rows: Array(repeating: GridItem(.fixed(t), spacing: gap, alignment: .topLeading), count: 3), alignment: .top, spacing: 0) {
            ForEach(Hub.menu, id: \.self) { h in
                Button { if PinMenu.shared.swallowsTap() { return }; go("w-" + h.rawValue, h, nil) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(h.word).font(.zuneLower(size: size)).tracking(-1.2).foregroundStyle(.white)
                            .lineLimit(1).fixedSize().padding(.leading, -3)
                        Text(MenuWords.inside(h)).font(.w8UI(16))
                            // What's inside, small and grey, in lowercase as everything Windows Phone's is (the capitals were
                            // Zune HD's, not the phone's: warden, ten things 8).
                            .foregroundStyle(Z.subtle).lineLimit(1)
                    }
                    .frame(width: colW, height: t, alignment: .topLeading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(W8Press())
                .pinsToStart(.tile(h.tile)) {
                    Text(h.word).font(.zuneLower(size: size)).tracking(-1.2).foregroundStyle(.white)
                        .lineLimit(1).fixedSize().padding(.leading, -3)
                        .frame(width: colW, height: t, alignment: .topLeading)
                }
                .modifier(TurnstileOut(index: Home.order("w-" + h.rawValue), count: Home.count))
                .accessibilityLabel(h.word)
            }
        }
    }

    private func covers(_ t: CGFloat, _ gap: CGFloat) -> some View {
        LazyHGrid(rows: Array(repeating: GridItem(.fixed(t), spacing: gap), count: 3), alignment: .top, spacing: gap) {
            ForEach(Quickplay.albums(store.recent).prefix(12)) { e in
                Opens(route: e.route, zoom: "tile|\(e.id)") {
                    CoverTile(ref: e.art, name: e.title, line: when(e.last.map { Date(timeIntervalSince1970: TimeInterval($0)) }), side: t)
                        .zoomSource("tile|\(e.id)")
                }
            }
        }
    }

    private func artists(_ t: CGFloat, _ gap: CGFloat) -> some View {
        LazyHGrid(rows: Array(repeating: GridItem(.fixed(t), spacing: gap), count: 3), alignment: .top, spacing: gap) {
            ForEach(store.insights.week.prefix(12)) { a in
                Opens(route: .artist(a.name), zoom: "tile|a|\(a.name)", seed: ArtRef(artist: a.name, album: a.album, url: a.image)) {
                    CoverTile(ref: ArtRef(artist: a.name, album: a.album, url: a.image), name: a.name, line: "\(number(a.plays)) plays", side: t)
                        .zoomSource("tile|a|\(a.name)")
                }
            }
        }
    }
}

// Windows 8's enterPage (WinJS.UI.Animation.enterPage, study §6): each group slides in from the right, 100 px, eased
// with WinJS's entrance curve (cubic 0.1, 0.9, 0.2, 1), its opacity up in the first sixth of a second, the groups a
// twelfth of a second apart in reading order. Once, at launch onto home open flat; home found again by Back is simply
// there (turnstileArrived, as the phone's turnstile).
struct EnterPage: ViewModifier {
    let index: Int
    let u: CGFloat
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.turnstileArrived) private var arrived
    func body(content: Content) -> some View {
        // A negative index: no entrance of its own (a part inside something that enters).
        let on = shown || still || arrived || index < 0
        // WinJS enterPage (WinJS 3.0 Animations.js, Windows 8.1's library; W8 in LFMTransit.swift): from 100 px right, the
        // move over 1.0 s and the fade over 0.17 s, both on cubic-bezier(0.1, 0.9, 0.2, 1), 83 ms apart (at most 333 ms).
        content
            .offset(x: on ? 0 : W8.enterPageOffset)
            .animation(on && !still ? W8.decelerate(W8.enterPageMove).delay(W8.stagger(index)) : nil, value: on)
            .opacity(on ? 1 : 0)
            .animation(on && !still ? W8.decelerate(W8.enterPageFade).delay(W8.stagger(index)) : nil, value: on)
            .onAppear {
                guard !on else { return }
                // Each move on its own curve and length, from the .animation modifiers above.
                // After the first frame is on screen, at launch too: set in the first frame's own onAppear the change landed
                // with it and every group cut in at once (run 157 home-open-tiles 13.48→13.52).
                FirstFrames.shared.after { shown = true }
            }
    }
}

// The hub's panning indicator: where the screen is along the hub, as a thin bar at the foot, faded in as a pan begins
// and out half a second after it ends. Its own observable, read only by the bar, so a pan redraws the bar and nothing else.
@MainActor @Observable final class PanBar {
    static let shared = PanBar()
    struct Spot: Equatable { var x: CGFloat = 0; var content: CGFloat = 1; var view: CGFloat = 1 }
    var spot = Spot()
    var shown = false
    @ObservationIgnored private var hide: Task<Void, Never>?
    func panning(_ on: Bool) {
        hide?.cancel()
        if on { if !shown { withAnimation(.easeOut(duration: 0.15)) { shown = true } }; return }
        hide = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.3)) { shown = false }
        }
    }
}
private struct PanIndicator: View {
    let left: CGFloat
    let right: CGFloat
    let bottom: CGFloat
    var body: some View {
        GeometryReader { g in
            let b = PanBar.shared
            let track = max(1, g.size.width - left - right)
            let k = min(1, b.spot.view / max(b.spot.content, 1))
            let w = max(24, track * k)
            let travel = max(1, b.spot.content - b.spot.view)
            let f = min(1, max(0, b.spot.x / travel))
            Rectangle().fill(.white.opacity(0.55))
                .frame(width: w, height: 3)
                .offset(x: left + (track - w) * f, y: g.size.height - bottom - 3)
                .opacity(b.shown && k < 1 ? 1 : 0)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

@MainActor enum HubWarm {
    // Hub and layout: open flat a hub is a W8 hub (W8Hub sections), folded and upright a pivot, two different view trees.
    // Run 166's open-flat push still spent 1,963 ms making the now-playing hub (walk-hub-open t 55.63: a quarter of it in
    // swift_conformsToProtocol, SF Symbols read from the catalog) because this drew every hub as a pivot at 390x844 only.
    private static var done: Set<String> = []
    // `tiles` false: a tile's turn is left out of it, for one that waits a turn out rather than ending at it.
    static func quiet(pushed: Bool = false, tiles: Bool = true) -> Bool {
        if tiles, TileClock.moving { return false }
        guard !Store.shared.scrolling, !HomeSwipe.moving, HomeLeave.shared.chosen == nil, !NavTransit.shared.inFlight,
              PostureHold.shared.frozen == nil, !PushTurn.shared.busy,
              TouchClock.shared.fingers == 0, Date().timeIntervalSince(TouchClock.shared.lastTouch) > 1 else { return false }
        // Not while the launch's covers are still on their way (run 185, open flat: "warm hub nowPlaying" took 534 ms of the
        // main thread half a second into Home, and today, library and discover stood as flat squares for 2 s beside it).
        if ArtWait.count > 0, Date().timeIntervalSince(ArtStore.born) < 6 { return false }
        #if canImport(UIKit)
        if let nav = TopBar.navigation(), (!pushed && nav.viewControllers.count > 1) || nav.transitionCoordinator != nil { return false }
        // Never under a fold's still or in the second after its fade (run 178: the fold changes the layout, this task starts
        // again for it, and "warm hub nowPlaying w8" took 473-725 ms of main thread at the first fold: inside the still on
        // posture-home-inner, 10.1 s, whose fade came 2.5 s after the turn; at the fade on posture-home, 15.1 s, and on
        // prof-posture-home, 42.0 s, fade 3.1 s after the turn), then its pages after it.
        if PostureStill.shared.isUp || CACurrentMediaTime() < PostureStill.shared.downAt + 1.0 { return false }
        #endif
        return true
    }
    // Waits (ten seconds at most) until nothing has been touched for a second and nothing moves; false if it never came.
    static func rest(pushed: Bool = false) async -> Bool {
        for _ in 0..<40 {
            if Task.isCancelled { return false }
            if quiet(pushed: pushed) { return true }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return false
    }
    // Start has come in and stands still, its frames on time (late ones count as moving, for the first ten seconds at most): nothing
    // is made beside its coming in. From then on it takes turns with the tiles (TileClock.moving), whose first turn is 2.5 s off.
    // (It stood 2.5 s here too, so the first part and the first tile's turn began together.)
    private static let calmFor = 0.6
    private static func still() async -> Bool {
        let began = Date()
        var calm = began
        while !Task.isCancelled {
            let t = Date()
            try? await Task.sleep(nanoseconds: 100_000_000)
            let now = Date()
            if !quiet() || LaunchHandover.up { calm = now }
            else if now.timeIntervalSince(t) > 0.2, now.timeIntervalSince(began) < 10 { calm = now }
            if now.timeIntervalSince(calm) >= calmFor { return !Task.isCancelled }
        }
        return false
    }
    // Now playing, his most opened (and open flat Start's hero), then the other hubs a tile opens, then his pages, then the home a
    // fold to landscape will show: built for real, off screen, a part at a time (OffscreenWarm). What a tap on Start opens
    // comes before the pages a row in it opens: the first hub made at its tap moved at 798 ms forty seconds in, 326 to 517 ms
    // after (run 267, walk-start-portrait 40.9). (An ImageRenderer makes nothing of a page that lives in a scroll view.)
    static func run(pane: Bool) async {
        #if canImport(UIKit)
        guard await still(), HomeLeave.shared.chosen == nil else { return }
        HitchLog.shared.note("warm begins, Start at rest")
        // No library preload and no effects warm any more (run 176: neither shortened what it was for — the first fold kept
        // its stall, start-edit kept its Metal pipeline compile, 357 of 396 samples — and both ran in the first seconds of
        // every film, where the early taps land: range-custom-portrait's first tap came at 1.0 s, beside "warm libraries
        // 467 ms", and moved at 1135 ms).
        OffscreenWarm.snapshots()
        let key = "\(Hub.nowPlaying.rawValue)|\(pane)"
        // (-noHubWarm YES: without it, for the build's comparison of the first tap with and without.)
        if !done.contains(key), !UserDefaults.standard.bool(forKey: "noHubWarm"), await rest(), HomeLeave.shared.chosen == nil {
            let hub = HubView(hub: .nowPlaying, panel: nil).environment(\.paneLayout, pane)
            if await OffscreenWarm.host("hub nowPlaying\(pane ? " w8" : "")", hub, parts: 4) { done.insert(key) }
        }
        await DetailWarm.run(pane: pane)
        if !Task.isCancelled { await Totals.warm() }
        // Last, folded or upright: the home a fold to landscape will show (Windows 8's hub), so the first fold doesn't
        // resolve its types inside the turn.
        if !pane { await HomeFormWarm.run() }
        // And what a fold or a turn shows of the pages he turns the phone on most, in the other platform's layout: now playing
        // and the artist's, album's and song's pages. Run 217: the first turn of now playing took 2.3 s to make its other
        // layout and the same turn again 1.1 and 1.7; a sixth of the samples of a first fold were types being resolved
        // (swift_conformsToProtocol), which is done once.
        guard !Task.isCancelled, await HomeFormWarm.idle() else { return }
        let b = Win.bounds.size, long = max(b.width, b.height), short = min(b.width, b.height)
        let other = pane ? CGSize(width: short, height: long) : CGSize(width: long, height: short)
        let turned = "\(Hub.nowPlaying.rawValue)|\(!pane)"
        if !done.contains(turned) {
            let hub = HubView(hub: .nowPlaying, panel: nil).environment(\.paneLayout, !pane)
            if await OffscreenWarm.host("hub nowPlaying, the other layout", hub, size: other, parts: 4) { done.insert(turned) }
        }
        guard !Task.isCancelled, await HomeFormWarm.idle() else { return }
        await DetailWarm.run(pane: !pane, size: other)
        #endif
    }
}

extension HubWarm {
    // The hubs that can be made unseen: all they do as they appear is read the phone's own history.
    static let made: [Hub] = [.nowPlaying, .charts, .history, .library]
    // One of them in a layout, once a launch, while nothing is touched. `size`: the window's in the other posture.
    static func make(_ h: Hub, pane: Bool, size: CGSize? = nil, pushed: Bool) async {
        #if canImport(UIKit)
        let key = "\(h.rawValue)|\(pane)"
        guard made.contains(h), !done.contains(key) else { return }
        // (Up to three times: a finger cuts it short.)
        for _ in 0..<3 where !done.contains(key) {
            guard !Task.isCancelled, await rest(pushed: pushed) else { return }
            let hub = HubView(hub: h, panel: nil).environment(\.paneLayout, pane)
            if await OffscreenWarm.host("hub \(h)\(pane ? " w8" : "")\(size == nil ? "" : ", the other layout")", hub, size: size, parts: 4, pushed: pushed) { done.insert(key) }
        }
        #endif
    }
    // What a fold or a turn will show of the hub that is open: its other layout. Made for the
    // first time inside the turn it took 5.4 s, 1.4 of empty ground and 3.9 of the old page, and 1.9 the next time (run 267,
    // posture-inner 30.4 and 89.0). Home sees to its own.
    static func other(_ h: Hub, pane: Bool) async {
        let b = Win.bounds.size, long = max(b.width, b.height), short = min(b.width, b.height)
        let size = pane ? CGSize(width: short, height: long) : CGSize(width: long, height: short)
        await make(h, pane: !pane, size: size, pushed: true)
    }
}

// An artist's, an album's and a song's page built once, off screen, per layout, while the screen rests (#33, run 172:
// tap-artist moved at 808 ms upright and 745 open flat, the push's first build 0.5 s of swift_conformsToProtocol, every
// type of the page resolved for the first time inside the tap). Run from home and from Charts (the films open there).
@MainActor enum DetailWarm {
    private static var done: Set<String> = []
    private static var running = false
    // `size`: the window's in the other posture, for the layout a turn will show.
    static func run(pane: Bool, size: CGSize? = nil) async {
        // (One already under way is waited for, not left to: a page that says its layout again as it opens ends its first asking and
        // makes a second, which found the first still on its way out and went away, and nothing was made ready before the first
        // tap; run 264, tap-twice-portrait: 752 ms, 346 the second time.)
        for _ in 0..<60 where running && !Task.isCancelled { try? await Task.sleep(nanoseconds: 250_000_000) }
        guard !running, !Task.isCancelled else { return }
        running = true; defer { running = false }
        // (Asked at two seconds, a slow launch had no plays yet, and the pages were not made at all before the first tap; run 260,
        // hub-reopen-portrait: 1020 ms, 433 the second time.)
        for _ in 0..<80 where Store.shared.recent.isEmpty && !Task.isCancelled { try? await Task.sleep(nanoseconds: 250_000_000) }
        guard !Task.isCancelled, let s = Store.shared.recent.first else { return }
        let routes: [(String, Route)] = [("artist", .artist(ChartsModel.shared.entries.first(where: { $0.kind == .artists })?.artist ?? s.artist)),
                                          ("album", .album(s.artist, s.album)), ("track", .track(s))]
        // Each asked for up to three times: what a finger or a busy launch had cut short once was never taken up again (run 264,
        // hub-reopen-portrait and any-first-portrait: stopped at the artist's first part, two seconds in).
        for (name, r) in routes.flatMap({ [$0, $0, $0] }) where !done.contains("\(name)|\(pane)") {
            // (Asked for more than once: a launch still busy after ten seconds went without, and the first tap paid for the page's
            // types itself, 250 ms of it; run 258, hub-reopen-portrait.)
            var rested = false
            for _ in 0..<4 where !rested { rested = await HubWarm.rest(pushed: true) }
            guard rested else { return }
            #if canImport(UIKit)
            // Built with his story in it (run 178, stalls-tap-artist-portrait t 13.80, the first tap's 546 ms page build:
            // 38 of 124 samples resolving types, swift_conformsToProtocol and getTypeByMangledName; t 14.34, 236 ms in the
            // arrival: Date.FormatStyle's first use under dyld). The story is read off the main thread and lent to the page
            // only while it is made here, so the figures, tide and songs are made once at rest; it lived one run-loop turn,
            // and its own story came after it was let go, so those parts were first made at his first tap.
            var lent: (() -> Void)?
            let median = LengthFill.shared.median
            switch r {
            case .artist(let a) where ArtistPage.kept[a] == nil:
                let st = await HistoryDB.pages.story(artist: a, median: median)
                if ArtistPage.kept[a] == nil { ArtistPage.kept[a] = (nil, st); lent = { if ArtistPage.kept[a]?.cover == nil { ArtistPage.kept[a] = nil } } }
            case .album(let a, let l) where AlbumPage.kept[a.lowercased() + "|" + l.lowercased()] == nil:
                let k = a.lowercased() + "|" + l.lowercased()
                let st = await HistoryDB.pages.story(artist: a, album: l, median: median)
                if AlbumPage.kept[k] == nil { AlbumPage.kept[k] = st; lent = { AlbumPage.kept[k] = nil } }
            default: break
            }
            // The read may have taken a moment: never built under a touch or a turn that began meanwhile.
            if Task.isCancelled { lent?(); return }
            guard HubWarm.quiet(pushed: true) else { lent?(); continue }
            let page = Group {
                switch r {
                case .artist(let a): ArtistPage(name: a)
                case .album(let a, let l): AlbumPage(artist: a, album: l)
                case .track(let t): TrackPage(s: t)
                }
            }
            let whole = await OffscreenWarm.host("page \(name)\(pane ? " w8" : "")", page.environment(\.paneLayout, pane), title: !pane && size == nil, size: size, parts: 3, pushed: true)
            lent?()
            // A finger came down in the middle of it: left for the next rest.
            guard whole else { if Task.isCancelled { return }; continue }
            #endif
            done.insert("\(name)|\(pane)")
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        #if canImport(UIKit)
        if size == nil, !pane { await TurnWarm.run(ground: Route.artist(s.artist).ground) }
        // "any time", the page the charts open: made for the first time at its tap it took 0.9 s to move, 0.37 after (run 260).
        if size == nil, !done.contains("weeks|\(pane)"), await HubWarm.rest(pushed: true),
           await OffscreenWarm.host("page weeks\(pane ? " w8" : "")", WeekPicker().environment(\.paneLayout, pane), parts: 1, pushed: true) { done.insert("weeks|\(pane)") }
        #endif
    }
}

#if canImport(UIKit)
// The other home, made once off screen at the landscape size (run 176, prof-posture-home: the first fold to landscape spent
// 650 ms of main thread inside the system's turn, 5.12-6.85 s, making Windows 8's hub for the first time, most of it
// resolving its types: swift_conformsToProtocol 174 samples, getTypeByMangledName 116; the repeats don't pay that).
// Only after every other warm, and only when no finger has touched for two seconds, so it never meets a tap.
@MainActor enum HomeFormWarm {
    private static var done = false
    // Nothing moving and no finger for two seconds; waited for up to a quarter of a minute.
    static func idle() async -> Bool {
        for _ in 0..<60 {
            if HubWarm.quiet(), Date().timeIntervalSince(TouchClock.shared.lastTouch) > 2 { break }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return !Task.isCancelled && HubWarm.quiet() && Date().timeIntervalSince(TouchClock.shared.lastTouch) > 2
    }
    static func run() async {
        guard !done, await idle() else { return }
        let b = Win.bounds.size
        let size = CGSize(width: max(b.width, b.height), height: min(b.width, b.height))
        done = await OffscreenWarm.host("home w8", MetroHub(go: { _, _, _ in }).environment(\.paneLayout, true), size: size, parts: 4)
    }
}

// What a tap does before its page is built, done once at rest and unseen (run 258: the first tap's first motion was with the render server
// 350 ms after the lift, the second's 137, all of the difference in what is done for the first time): the turn's listeners asked,
// the page's picture in its box, a name lifted out of it, tipped and grown as a leaving one is, and the ground laid under it. A
// hundredth of its strength, over the very page it is a picture of, for three frames; each part in a turn of the main thread
// of its own, and none once a finger is down.
@MainActor enum TurnWarm {
    private static var done = false
    static func run(ground: ArtRef?) async {
        guard !done, PushTurn.on, await HubWarm.rest(pushed: true),
              let win = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first,
              let page = TopBar.navigation()?.topViewController?.view, page.window === win else { return }
        done = true
        var took: [Double] = []
        func part(_ f: () -> Void) async -> Bool {
            guard !Task.isCancelled, HubWarm.quiet(pushed: true) else { return false }
            let t = CACurrentMediaTime()
            f()
            CATransaction.flush()
            took.append((CACurrentMediaTime() - t) * 1000)
            try? await Task.sleep(nanoseconds: 34_000_000)
            return true
        }
        guard await part({ TurnState.shared.rehearse() }) else { done = false; return }
        // What lies under a finger, asked without one: nothing is pressed. SwiftUI works it out the first time it is asked, 60 of
        // the first touch's 175 ms (run 260).
        guard await part({ for y in [0.45, 0.7] { _ = win.hitTest(CGPoint(x: win.bounds.width * 0.4, y: win.bounds.height * y), with: nil) } }) else { done = false; return }
        let box = UIView(frame: win.bounds)
        box.isUserInteractionEnabled = false
        box.accessibilityElementsHidden = true
        box.alpha = 0.01
        var persp = CATransform3DIdentity
        persp.m34 = -1 / (win.bounds.width * 2.2)
        box.layer.sublayerTransform = persp
        defer { box.removeFromSuperview() }
        var still: UIView?
        guard await part({
            guard let s = page.snapshotView(afterScreenUpdates: false) else { return }
            s.frame = page.convert(page.bounds, to: win)
            box.addSubview(s); still = s
            win.addSubview(box)
        }) else { return }
        guard await part({
            guard let still, let bit = win.resizableSnapshotView(from: CGRect(x: 0, y: win.bounds.midY, width: 2, height: 30), afterScreenUpdates: false, withCapInsets: .zero) else { return }
            bit.frame = CGRect(x: 24, y: win.bounds.midY, width: 120, height: 30)
            let m = CAGradientLayer()
            m.frame = bit.bounds
            m.startPoint = CGPoint(x: 0, y: 0.5); m.endPoint = CGPoint(x: 1, y: 0.5)
            m.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
            bit.layer.mask = m
            still.addSubview(bit)
            let a = CABasicAnimation(keyPath: "transform")
            a.fromValue = CATransform3DIdentity
            a.toValue = CATransform3DScale(CATransform3DMakeRotation(.pi / 5, 1, 0, 0), 1.1, 1.1, 1)
            a.duration = 0.1
            bit.layer.add(a, forKey: "rehearsed")
            still.layer.add(a, forKey: "rehearsed")
        }) else { return }
        box.removeFromSuperview()
        var host: UIViewController?
        _ = await part {
            let h = UIHostingController(rootView: AnyView(PageGround(ref: ground, laid: true).environment(\.offscreen, true)))
            h.safeAreaRegions = []
            h.view.frame = win.bounds
            h.view.isUserInteractionEnabled = false
            h.view.accessibilityElementsHidden = true
            h.view.alpha = 0.01
            win.insertSubview(h.view, at: 0)
            h.view.layoutIfNeeded()
            host = h
        }
        host?.view.removeFromSuperview()
        HitchLog.shared.note("warm turn " + took.map { String(format: "%.0f", $0) }.joined(separator: " ") + " ms")
    }
}

// A view built for real at the window's size in a hosting controller that is never put in the window, then let go: every
// type in it resolved, its UIKit-backed parts made, so the push that shows it later pays none of that. Marked off screen
// (no drifting host, no film marks); its time goes in the hitch log.
@MainActor enum OffscreenWarm {
    // The render server's snapshot path taken once at rest, so the first push and the first fold don't pay its first use
    // (run 174: tap-artist-portrait's first tap waited ~110 ms in each of its two snapshots, repeats ~40 ms; posture-
    // artist's first fold waited 750 ms in the still's).
    private static var snapped = false
    static func snapshots() {
        guard !snapped, let win = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
        snapped = true
        let t0 = CACurrentMediaTime()
        let a = win.snapshotView(afterScreenUpdates: false)
        let b = win.resizableSnapshotView(from: CGRect(x: 0, y: 0, width: 64, height: 64), afterScreenUpdates: false, withCapInsets: .zero)
        // And the letters of a name on its way (their two faces, their sizes measured), the first time any are set: put up and
        // taken down in one breath, so nothing of it is ever drawn.
        NameFlight(.init(rect: CGRect(x: 0, y: 0, width: 80, height: 30), text: "Rotation", size: ListItem.titleSize, weight: .light), in: win).drop()
        for v in [a, b].compactMap({ $0 }) {
            v.alpha = 0.01; v.isUserInteractionEnabled = false; v.frame = CGRect(x: 0, y: 0, width: 2, height: 2)
            win.insertSubview(v, at: 0)
        }
        let ms = (CACurrentMediaTime() - t0) * 1000
        DispatchQueue.main.async { a?.removeFromSuperview(); b?.removeFromSuperview() }
        HitchLog.shared.note(String(format: "warm snapshots %.0f ms", ms))
    }
    // A part at a time (#42: a page built whole held the main thread 100-430 ms on CI, and a finger that came down in it
    // waited it out): first the page's frame, then each of its parts (WarmPart: a hub's sections, a page's head and rest),
    // one turn of the main thread each, with the touches heard in between. The first touch ends it, half built. True when
    // the whole page was made.
    static func host<V: View>(_ name: String, _ v: V, title: Bool = false, size given: CGSize? = nil, parts: Int, pushed: Bool = false) async -> Bool {
        let size = given ?? Win.bounds.size
        guard size.width > 100, size.height > 100,
              let win = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return false }
        // Nothing is made ready when the app already holds this much: what it makes stays with it (run 271, edge-back: 153 MB with
        // Charts open, then the warm-ups of Start on top of it, 190 in all; 142 without them).
        let holds = HitchLog.footprintMB()
        guard holds < MemoryBudget.roomFor else { HitchLog.shared.note(String(format: "warm %@ left out, %.0f MB held", name, holds)); return false }
        TileClock.shared.rests(0.2)
        let stage = WarmStage()
        var t0 = CACurrentMediaTime()
        let h = UIHostingController(rootView: v.environment(\.turnstileArrived, true).environment(\.offscreen, true).environment(\.warmStage, stage)
            .frame(width: size.width, height: size.height))
        h.safeAreaRegions = []
        h.view.frame = CGRect(origin: .zero, size: size)
        // In the window, under everything and all but transparent (run 173: "warm page artist 9 ms", "warm hub nowPlaying
        // w8 3 ms" — a hosting view outside a window builds nothing, so the first tap still spent 0.6 s resolving the
        // page's types): a hosting view only makes its graph, its UIKit-backed parts and its first display list in a window.
        h.view.isUserInteractionEnabled = false
        h.view.accessibilityElementsHidden = true
        h.view.alpha = 0.01
        win.insertSubview(h.view, at: 0)
        defer { h.view.removeFromSuperview() }
        var took: [Double] = []
        for part in 0...parts {
            if part > 0 {
                // Its last part drawn, and any touch that waited behind it heard.
                try? await Task.sleep(nanoseconds: 20_000_000)
                // (A tile turning is waited out between two parts; a finger, or anything else that moves, ends it.)
                for _ in 0..<100 where TileClock.moving && !Task.isCancelled && HubWarm.quiet(pushed: pushed, tiles: false) { try? await Task.sleep(nanoseconds: 50_000_000) }
                guard !Task.isCancelled, HubWarm.quiet(pushed: pushed) else {
                    HitchLog.shared.note("warm \(name) stopped at part \(part) of \(parts)")
                    return false
                }
                TileClock.shared.rests(0.2)
                t0 = CACurrentMediaTime()
                stage.shown = part
            }
            h.view.setNeedsLayout(); h.view.layoutIfNeeded()
            took.append((CACurrentMediaTime() - t0) * 1000)
        }
        // Where a page's title lies at this size, so continuum can fly the tapped name to it before the page is built.
        if title, PushTurn.titleUnderBar(in: win) == nil, let t = TitleMarkView.find(in: h.view), PushTurn.titleGuess[PushTurn.sizeKey(win.bounds.size)] == nil {
            PushTurn.titleGuess[PushTurn.sizeKey(win.bounds.size)] = t.convert(t.bounds, to: nil)
        }
        HitchLog.shared.note(String(format: "warm %@ %.0f ms, longest part %.0f ms (%@)", name, took.reduce(0, +), took.max() ?? 0, took.map { String(format: "%.0f", $0) }.joined(separator: " ")))
        try? await Task.sleep(nanoseconds: 20_000_000)
        return true
    }
}
#endif

// How much of a page being made off screen has been made so far; nil on screen, where every part is there from the start.
@MainActor @Observable final class WarmStage { var shown = 0 }
private struct WarmStageKey: EnvironmentKey { static let defaultValue: WarmStage? = nil }
extension EnvironmentValues { var warmStage: WarmStage? { get { self[WarmStageKey.self] } set { self[WarmStageKey.self] = newValue } } }
// One part of a page (the first is 0): simply its content on screen, and off screen held back until its turn comes.
struct WarmPart<C: View>: View {
    let index: Int
    @ViewBuilder let content: () -> C
    @Environment(\.warmStage) private var stage
    init(_ index: Int, @ViewBuilder _ content: @escaping () -> C) { self.index = index; self.content = content }
    var body: some View { if stage.map({ $0.shown > index }) ?? true { content() } }
}

// The panorama between a finger's touch and its rest (the landing included): a tap let go then is never an opening.
@MainActor enum HomeSwipe { static var moving = false }

// The order things leave home in (top to bottom, left to right), for the turnstile out.
enum Home {
    // The panorama's title (Richard, 11-26 on build 80: "rotation should say last.fm"): plain white, WP7's size.
    static let title = "last.fm"
    static let keys = ["title", "h-start", "now", "profile", "today", "charts", "library", "discover", "rediscover", "history", "scrobbling",
                       "h-menu"] + Hub.menu.map { "w-" + $0.rawValue } + ["h-played", "h-repeat"]
    static var count: Int { keys.count }
    // The app came up on a hub (a build's pose, a link at launch): home is first seen under a Back, never turning in.
    static let launchedDeep = !RootView.posed().isEmpty
    // ...or on the picture of home as it was last seen (LFMLaunch.swift): home is already there, so it never turns in.
    @MainActor static var launchedWhole: Bool {
        #if canImport(UIKit)
        if launchedDeep { return true }
        return LaunchPicture.shown
        #else
        return launchedDeep
        #endif
    }
    static func order(_ k: String) -> Int { keys.firstIndex(of: k) ?? 0 }
}

// The panorama: its title, then its sections on a ring (LFMPanorama.swift, UIKit since build 81): each section lands at
// the left margin by WP7's paging, the last one is followed by the first, and the title slides at a fraction of the
// sections' rate, leaving and coming back round the wrap.
private struct HomePanorama: View {
    let go: (String, Hub, Int?) -> Void
    @Environment(\.openRoute) private var open
    @Environment(\.zoomSpace) private var space
    @Environment(\.turnstileArrived) private var arrived
    @ScaledMetric(relativeTo: .largeTitle) private var k: CGFloat = 1
    @State private var rest = RestInsets("home")
    private var store: Store { Store.shared }
    var body: some View {
        GeometryReader { out in
            let insets = rest.read(out).insets
            GeometryReader { g in
                let side = (leading: insets.leading, trailing: insets.trailing)
                // Home first made under a Back swipe is offered no size for a while (run 93: built 10 s into the drag): it takes
                // the window's, so it is whole under the drag rather than black.
                let small = g.size.width < 200 || g.size.height < 200
                let W = small ? Win.bounds.width : max(g.size.width, 1), H = small ? Win.bounds.height : g.size.height
                // Richard, 12-08: "the way the sidebar thing is like stupid … an entire section of the screen that's just like
                // almost inaccessible … everything's pushed like to accommodate it". The sections take the screen's whole width,
                // under the Duo's side strip too (its clock, camera and Back sit at its top, over the title's row and the
                // headers'; below them it was a dead column): only the title is still fitted clear of the strip (11-27).
                let pw = max(W - side.leading, 1)
                let titleRoom = max(W - side.leading - side.trailing, 1)
                // A section is the screen less WP7's 48 px, so the next one's first tiles show at the right; open upright,
                // no wider than a phone's, so more of the next section shows (never stretched tiles).
                // Open upright (audit item 7): the page less a 56 pt peek, as WP7 showed 48 px of the next section, not 90 % of
                // it with "scrobblin" cut at the screen's edge. The tiles grow with it (and read larger, item 22).
                // (WP7's 48 px of the next section at its physical size, WP.len(48) = 38 pt, since 12-23.)
                let sec = pw > 500 ? pw - 56 : pw - WP.len(48)
                let count = 4
                // WP7's panorama title (study §1): FontSize 187 on a 480 px screen (0.39 of the width), Light, plain white,
                // Margin 10,-76,0,9 in its row under the 32 px tray: the letters' x-height starts 0.18 of the size below
                // the tray and the items begin 0.97 of the size below it. Placed here from the face's own metrics.
                // Richard, 12-14 (fidelity-audit-1214 F8, "true WP size"): PhoneTextHugeStyle, 186.667 px of a 480 px screen,
                // at the face's own spacing, never fitted: wider than the screen and cut by its right edge (under the strip's
                // clock folded, as WP7 drew the tray over its title), sliding slowest as the panorama pans, so its end comes
                // into view only toward the last section. Not grown by Dynamic Type (WP's chrome wasn't).
                // And WP's share of the height, 186.667 of 800: this window is wider for its height than WP's 480 x 800 was,
                // and by the width alone the title and its air took the first 40 % of it (warden, ten things 10; his 11-25
                // "artifically lowered like the interface").
                // Since 12-23, Windows Phone's physical size, one size in every posture (WP.huge, 186.667 px = 149 pt): as a
                // share of the screen it stood 158 pt folded and 222 pt open upright, a fifth larger and half as large again as
                // any Windows Phone's (Richard, 12-23: "elements r too big … doesnt fit WP conventions at all").
                let T0 = WP.huge
                // Folded, the strip's clock stands in the title's row and the title ended under it part way through its last
                // letter: "last.fn" (run 185, every folded still of Home; both reviews). A word cut by the screen's edge
                // reads as going on; one cut by a box in the middle of the screen reads as another word. So where there is
                // a strip the title is fitted to end clear of it, whole, as it is upright (where it fits by itself).
                let wide0 = textWidth(Home.title, size: T0, tracking: 0, weight: -0.4, face: Z.lower())
                let fits = titleRoom - 10 - 16
                let T = side.trailing > 0 && wide0 > fits ? max(96, T0 * fits / max(wide0, 1)) : T0
                let m = Self.metrics(T)
                let across = TopBar.across()
                // Under the status line itself (WP7's title began under its 32 px tray), not under the empty row the system keeps
                // for Back, which home never shows: the window's own inset has no bar in it.
                let tray = min(across?.maxY ?? insets.top, Win.top ?? insets.top)
                // The tallest letters' tops (l, f, t) just under the tray, as WP7's sat under its 32 px tray; folded there is
                // no tray at the top (the status is in the side strip), so they sit 20 pt under the bare edge, where WP7's
                // did (Richard's shot, 11-27: "last.fm" cut off at the top: the x-height was placed and the ascenders rose
                // 8 pt past the screen's top edge). The sections keep WP7's distance under the title's baseline.
                let clear = tray > 0 ? tray + 4 : 20
                let titleTop = clear - (m.ascender - m.glyphTop)
                let baseline = titleTop + m.ascender
                let sectionsTop = baseline + T * 0.79 - m.xHeight
                let titleW = textWidth(Home.title, size: T, tracking: 0, weight: -0.4, face: Z.lower())
                let travel = max(1, sec * CGFloat(count - 1))
                // The layers' rates from their widths (study §2: "the speed relates to the ratio of the content's width to
                // the background's"): each crosses its own overhang once over the panorama's travel. The title, shorter,
                // is the slowest; the background (as tall as the screen, square) next; the sections 1:1.
                let titleRate = max(0.05, (titleW + 10 - titleRoom) / travel)
                let bgRate = max(titleRate + 0.05, min(0.9, (H * 1.02 - pw) / travel))
                // Wide enough for the whole travel at that rate, the side strip included (gate on build 78 and run 79).
                let bgSide = max(H * 1.02, W + bgRate * travel + 40)
                let h = H - sectionsTop
                #if canImport(UIKit)
                // Never built at a size it isn't shown at (home made out of sight under a deep link measured nothing yet):
                // the strip is laid out at its real size from its first frame (audit item 1).
                if W < 200 || H < 200 { Color.black } else {
                PanoramaStrip(
                    geo: PanoGeo(sec: sec, count: count, W: W, H: H, leading: side.leading, trailing: 0,
                                 box: side.trailing > 0 ? CGSize(width: side.trailing + 8, height: StripBox.status) : .zero, sectionsTop: sectionsTop,
                                 titleTop: titleTop, titleW: titleW, titleH: ceil(T * 1.45),
                                 titleRate: titleRate, bgRate: bgRate, bgSide: bgSide),
                    start: max(0, min(count - 1, Int(UserDefaults.standard.string(forKey: "section") ?? "") ?? 0)),
                    background: AnyView(PanoramaBackground(side: bgSide)
                        .modifier(TurnstileOut(index: 0, count: Home.count))),
                    title: AnyView(PanoramaTitle(text: Home.title, size: T)
                        .modifier(TurnstileOut(index: 0, count: Home.count))
                        .turnstile(0).environment(\.turnstileArrived, arrived)),
                    sections: [
                        hosted(section("start", key: "h-start", 0, sec, h, side) { StartTiles(width: sec - S.margin - 12, go: go) }),
                        hosted(section("menu", key: "h-menu", 1, sec, h, side) { MenuWords { go($0, $1, $2) } }),
                        hosted(section("just played", key: "h-played", 2, sec, h, side) {
                            AlbumTiles(title: nil, items: Quickplay.albums(store.recent), width: sec - S.margin - 12)
                        }),
                        hosted(section("on repeat", key: "h-repeat", 3, sec, h, side) {
                            ArtistTiles(title: nil, list: store.insights.week, width: sec - S.margin - 12)
                        }),
                    ])
                .frame(width: W, height: H)
                }
                #else
                Color.black
                #endif
            }
            .ignoresSafeArea(.container, edges: .all)
        }
        .watched(rest)
    }

    // A hosted section keeps what the stack hands down (its own hosting controller doesn't inherit it).
    private func hosted<V: View>(_ v: V) -> AnyView {
        // Hung from its host's top left whatever the host's size: centred, a section laid out for one width in a host still
        // at a turn's passing width rested 40 pt to the left after a turn or a fold (run 93, posture-home-end,
        // posture-home-inner-end), the title (already top-left) in place above it.
        AnyView(v.environment(\.openRoute, open).environment(\.zoomSpace, space).environment(\.paneLayout, false)
            .environment(\.turnstileArrived, arrived).tint(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
    }

    // A section: its name (WP7's panorama header, Semilight 42.667 px, lowercase), then its content, which scrolls on its
    // own under the name.
    private func section<C: View>(_ name: String, key: String, _ i: Int, _ w: CGFloat, _ h: CGFloat, _ side: (leading: CGFloat, trailing: CGFloat), @ViewBuilder _ content: @escaping () -> C) -> some View {
        // The header over its items with WP7's PanoramaItem air under it (its header's bottom margin, ~26 px), so a list
        // scrolled up under it reads as scrolled, not as a word jammed under "menu" (Richard's home shot, 11-27).
        // WP7.5's music+videos hub measured (fidelity-audit-1214 F7): the section header ~67-72 px, the equal of the items
        // under it, not 40 pt (the hierarchy read upside down under Zune HD's menu words); ~30 pt to the items.
        // Start has no name over it (12-25): neither Windows wrote one over the tiles, and it cost a row of them folded. Its tiles
        // begin where the tops of the next section's name do, so panning from one to the other nothing steps up or down.
        let bare = key == "h-start", m = Self.metrics(WP.sectionHeader)
        return VStack(alignment: .leading, spacing: WP.sectionTop) {
            if !bare {
                Text(name).font(.zuneLower(size: WP.sectionHeader)).tracking(-0.8).foregroundStyle(.white)
                    .lineLimit(1).fixedSize()
                    .padding(.leading, S.margin - 2)
                    .modifier(TurnstileOut(index: Home.order(key), count: Home.count))
                    .accessibilityAddTraits(.isHeader)
            }
            let body = AfterTitle { content() }
                // The cover sections leave whole with their names (run 77: "just played" stayed through the leave).
                .modifier(TurnstileOut(index: key == "h-played" || key == "h-repeat" ? Home.order(key) : -1, count: Home.count))
            WPScroll(section: (i, 4)) {
                body
                    .padding(.leading, S.margin)
                    .padding(.bottom, max(S.section, 34))
                    .frame(width: w, alignment: .topLeading)
            }
            // A section's edge is mid-screen (the next section shows past it): no scroll bar there (Richard, 11-26).
            .scrollIndicators(.hidden)
            .onScrollPhaseChange { _, p in Store.shared.scrolling = p != .idle }
        }
        .padding(.top, bare ? max(0, m.ascender - m.glyphTop) : 0)
        .frame(width: w, height: h, alignment: .topLeading)
        .environment(\.pageWidth, w)
        .modifier(Spoken(name: bare ? name : nil))
        .turnstile(min(i, 2) + 1)
    }
}

// A section with no name written keeps it for VoiceOver.
private struct Spoken: ViewModifier {
    let name: String?
    func body(content: Content) -> some View {
        if let name { content.accessibilityElement(children: .contain).accessibilityLabel(name) } else { content }
    }
}

// The panorama's title, the only thing that reads where the panorama is, so a swipe redraws the title and nothing else.
// Plain white (Richard, 11-26: "no color on topmost text saying rotation"; WP7.0's music+videos title was white).
private struct PanoramaTitle: View {
    let text: String
    let size: CGFloat
    var body: some View {
        Text(text)
            .font(.zuneLower(size: size))
            .foregroundStyle(.white)
            .lineLimit(1).fixedSize()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityAddTraits(.isHeader)
    }
}

// How far a title's tallest letters rise over its baseline, for what stands over it (NameFlight).
enum TitleInk { @MainActor static func top(_ size: CGFloat) -> CGFloat { HomePanorama.metrics(size).glyphTop } }

extension HomePanorama {
    // The title face's ascender and x-height at a size, measured once per size.
    @MainActor private static var kept: [CGFloat: (ascender: CGFloat, xHeight: CGFloat, glyphTop: CGFloat)] = [:]
    // glyphTop: how far the title's tallest letters rise over the baseline (their ink, not the face's ascender line).
    @MainActor static func metrics(_ size: CGFloat) -> (ascender: CGFloat, xHeight: CGFloat, glyphTop: CGFloat) {
        if let k = kept[size] { return k }
        #if canImport(UIKit)
        let f = UIFont(name: Z.lower(), size: size) ?? Z.uiFont(size, weight: -0.4)
        let ct = f as CTFont
        var chars = Array("lftdkh".utf16), glyphs = [CGGlyph](repeating: 0, count: chars.count)
        CTFontGetGlyphsForCharacters(ct, &chars, &glyphs, chars.count)
        let ink = CTFontGetBoundingRectsForGlyphs(ct, .horizontal, glyphs, nil, glyphs.count)
        let v = (f.ascender, f.xHeight, ink.height > 1 ? ink.maxY : f.ascender * 0.92)
        #else
        let v = (size * 1.08, size * 0.5, size * 0.75)
        #endif
        kept[size] = v
        return v
    }
}

// The panorama's picture (the ground: one per visit, Ground.hubs), square, as tall as the screen, darkened, sliding at
// its width's rate. A new artist's picture fades in over the old one (1.2 s), never cut.
private struct PanoramaBackground: View {
    let side: CGFloat
    var body: some View {
        // Read here, in its own hosting view, so the ground's change fades in this view's own update.
        let ref = Ground.hubs.pick?.ref
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                Color.black
                GroundDissolve(pick: ref.map { GroundPick(ref: $0, treat: $0.isPhoto ? nil : .muted) }) { p in
                    let ref = p.ref
                    // An artist's photo as it is; a cover (no photo of them found) as every hub's ground has it, its lettering
                    // taken out (ArtStore's .muted): "Tender Horizons" stood behind "last.fm" as a second title (run 182).
                    Group { if ref.isPhoto { ArtView(ref, px: 1000, corner: 0) } else { TreatedArt(ref, .muted) } }
                        .frame(width: side, height: side)
                        .offset(y: (g.size.height - side) / 2)
                }
                // WP7: "dark, soft, low-contrast… a semi-transparent black filter".
                // (The gradient itself, lighter at the top than at the foot, is the app's own: a panorama had a picture or one flat colour.)
                // Darker since 12-04 (Richard's home shot: a busy cover full bleed muddied every word and tile; his phone read the
                // shirt at 88/255 behind the menu): Zune HD's panorama kept its picture well under the text.
                LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .black.opacity(0.72), location: 0.35),
                                       .init(color: .black.opacity(0.88), location: 1)], startPoint: .top, endPoint: .bottom)
                    .frame(width: side, height: g.size.height)
            }
            .frame(width: side, height: g.size.height, alignment: .topLeading)
            .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - The start screen: live tiles

// WP7's start screen, his tiles: two columns of squares with wide ones across both, 12 between, in the accent or a cover.
// Each opens its hub with the turnstile; each tips under the finger; they turn one at a time (TileClock).
struct StartTiles: View {
    let width: CGFloat?
    let go: (String, Hub, Int?) -> Void
    @Environment(\.pageWidth) private var pageWidth
    var body: some View {
        let cw = width ?? max(200, pageWidth - S.margin * 2)
        // Three medium tiles across open upright, two folded: Windows Phone 8's third column on its big screens (GDR3), so a
        // tile is the same size in the hand in both and the first screen is tiles, not two huge ones cut by its foot.
        // Counted from Windows Phone's own tile (173 px, WP.tile = 138 pt) since 12-23: three folded (121 pt) and four open
        // upright (136 pt). Two and three made tiles of 185 pt, a third larger than WP's ("elements r too big").
        let n = CGFloat(WP.columns(cw, gap: S.gap))
        let t = floor((cw - S.gap * (n - 1)) / n)
        // His start, as he has laid it out (LFMStartTiles.swift): WP7's tiles and tilt here.
        StartGrid(medium: t, gap: S.gap, cols: Int(n) * 2, go: go)
        .frame(width: cw, alignment: .leading)
        // WP8: a tap off the tiles ends the edit state (there's no bar folded).
        .background {
            if StartLayout.shared.editing {
                Color.black.opacity(0.001).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onTapGesture { StartLayout.shared.end() }
                    .padding(-400)
            }
        }
    }
}

@MainActor func tileColor(_ ref: ArtRef?) -> Color {
    guard let ref else { return Z.magenta }
    let p = ArtStore.shared.palette(ref) ?? Palette.from(name: ref.artist + ref.album)
    let v = p.vivid
    let l = 0.2126 * v.r + 0.7152 * v.g + 0.0722 * v.b
    return v.scaled(l > 0.42 ? 0.42 / l : 1).color
}

// The words of a tile's back: a figure large and light, a line or two under it, from the tile's top as Windows Phone's flip tile has
// them (BackContent, three lines at most, jj662925); the tile's name stands at its foot (LiveTile).
struct TileWords: View {
    let big: String
    let line: String
    var body: some View {
        // Sized from the tile's own height (set for a 150 pt tile): on the sideways hub's 90 pt tiles the words ran into
        // the tile's name ("scrobbles" over "profile", "83 plays this week" over "charts"; run 94, posture-home 12 s).
        GeometryReader { g in
            let k = min(1, max(0.6, g.size.height / 150))
            VStack(alignment: .leading, spacing: 0) {
                Text(big).font(.zune(size: 40 * k, .light)).monospacedDigit().foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.5)
                if !line.isEmpty { Text(line).font(.zune(size: max(11, 16 * k), .regular)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.8) }
            }
            .padding(.horizontal, 10).padding(.top, g.size.height * 0.045)
            .frame(width: g.size.width, height: max(1, g.size.height - 27), alignment: .topLeading)
            .clipped()
        }
    }
}
// A symbol in the tile's centre, white, as WP7's tile icons are.
struct TileIcon: View {
    let name: String
    // The tile it is the sign of, when its picture may still come (SignWait.awaited).
    var tile = ""
    // Laid over a cover by design (the scrobbling tile): the picture is there, and nothing is waited for.
    var onCover = false
    var body: some View {
        Image(systemName: name).font(.system(size: 38, weight: .light)).foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, 14).modifier(OnItsSign(tile: tile, off: onCover))
    }
}
// Where a tile's name stands at its foot, told to the picture under it: how wide the name is and how tall its line.
struct TileFoot: Equatable {
    var width: CGFloat
    var height: CGFloat
    // Whether the name is up: its band goes and comes with it (a band standing without its name says nothing).
    var named = true
    // Whether the name reads on this cover as it is, the cover filling a tile (or a mosaic's place) of this size.
    @MainActor func reads(on ref: ArtRef, _ z: CGSize) -> Bool {
        guard let t = ArtStore.shared.tone(ref), z.width > 1, z.height > 1 else { return false }
        let m = max(z.width, z.height), dx = (m - z.width) / 2, dy = (m - z.height) / 2
        return TileToneRule.reads(t, x: Double(dx / m)...Double((dx + min(width, z.width)) / m), y: Double((dy + max(0, z.height - height)) / m)...Double((dy + z.height) / m))
    }
}
private struct TileFootKey: EnvironmentKey { static let defaultValue: TileFoot? = nil }
extension EnvironmentValues { var tileFoot: TileFoot? { get { self[TileFootKey.self] } set { self[TileFootKey.self] = newValue } } }
// The ground of a tile's name where its picture is too light for white words: a solid band in the cover's own dark colour, Windows
// 8.1's picture and band (TileSquare310x310ImageAndText). No dark ramp on any tile (12-24): no tile of either Windows had one, and
// a black foot on all of them made the whole of Start smoky.
struct FootBand: View {
    let ref: ArtRef
    // What the name stands on there, and whether the name is up (TileStandRule.band): no band on the tile's own colour, none
    // without the name.
    var on: TileStandRule.Ground = .picture
    var named = true
    let reads: @MainActor () -> Bool
    @State private var known = 0
    var body: some View {
        let show = TileStandRule.band(on, named: named, reads: known >= 0 && reads())
        NowFace.ground(ref, playing: true).opacity(show ? 1 : 0)
            // Gone at once with the name (the tile's words come up over its place); back with it, and in with a picture, as
            // they come: 250 ms, linear.
            .animation(named ? .linear(duration: W8.fadeIn) : nil, value: show)
            .task(id: ref.key) {
                guard ArtStore.shared.tone(ref) == nil || ArtStore.shared.palette(ref) == nil else { return }
                _ = await ArtStore.shared.tone(loading: ref)
                withAnimation(.linear(duration: W8.fadeIn)) { known += 1 }
            }
            .allowsHitTesting(false)
    }
}
// A cover filling the tile (cropped to the tile's shape); under a tile's name, with the name's band where it needs one.
// As a tile's face (its tile tells it its colour and sign, TileSign) it is never the stand-in's colours, never black and never
// empty while the picture is on its way or when none comes (TileStandRule): the picture it had stays until the next is here;
// else the record's cover (`then`), if that is in hand; else the tile's own colour and sign, as a tile with no picture stands,
// with the tile's name on it and no band. The picture fades in over that (ArtView: 250 ms, linear).
struct TileCover: View {
    let ref: ArtRef
    var px = 400
    // The record's cover, for the time another picture of it (the artist's photo, another of their records) is on its way.
    var then: ArtRef? = nil
    @Environment(\.tileFoot) private var foot
    @Environment(\.tileSign) private var sign
    // Whether the picture is there to be seen, and the cover under it.
    @State private var has: Bool
    @State private var hasThen: Bool
    init(ref: ArtRef, px: Int = 400, then: ArtRef? = nil) {
        self.ref = ref; self.px = px; self.then = then == ref ? nil : then
        func inHand(_ r: ArtRef) -> Bool { ArtStore.shared.cached(r, px: px) != nil || ArtStore.shared.cachedNear(r, px: px) != nil }
        _has = State(initialValue: inHand(ref))
        _hasThen = State(initialValue: self.then.map(inHand) ?? false)
    }
    var body: some View {
        GeometryReader { g in
            let side = max(g.size.width, g.size.height)
            // A face under a tile's name; anywhere else (a mosaic's place, the ground of a tile's words) the cover as it ever was.
            let face = foot != nil ? sign : nil
            let on = face == nil ? TileStandRule.Ground.picture : TileStandRule.ground(pictured: has, cover: hasThen, address: ref.url != nil)
            ZStack {
                if let face {
                    face.colour
                    if let then { ArtView(then, px: px, corner: 0, stand: false) { hasThen = $0 }.frame(width: side, height: side) }
                    TileSignFace(sign: face).opacity(on == .sign ? 1 : 0).animation(.linear(duration: W8.fadeIn), value: on == .sign)
                }
                ArtView(ref, px: px, corner: 0, stand: face == nil || on == .name, shown: face == nil ? nil : { has = $0 }).frame(width: side, height: side)
            }
            .frame(width: g.size.width, height: g.size.height).clipped()
            .overlay(alignment: .bottom) {
                if let foot, foot.height > 0 {
                    let lit = on == .cover ? then ?? ref : ref
                    FootBand(ref: lit, on: on, named: foot.named) { foot.reads(on: lit, g.size) }.frame(height: foot.height)
                }
            }
        }
    }
}

// Open flat, the hub's hero: Windows 8.1's first section, the screen's full height from its very left edge, drawn as one
// picture-over-words tile (HeroPanel). The picture is the shown song's own cover, whole, and no other (HeroRule: never its
// artist's photo); the words stand on a solid ground that says whether it is playing, as the now playing tile's does
// (NowFace.ground).
@MainActor @Observable final class HeroPick {
    static let shared = HeroPick()
    // What the panel shows: the song and its ground. (`photo` and `dim` are never set: the panel takes no photo.)
    struct Shown { var song: Scrobble; var photo: ArtRef?; var dim: Double; var ground: Color; var quiet: Double; var playing: Bool }
    private(set) var shown: Shown?
    @ObservationIgnored private var held: HeroRule.Held?
    @ObservationIgnored private var since = Date.distantPast
    @ObservationIgnored private var first = true
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored var measure: (ArtRef) -> Double = { _ in 0 }
    func follow(_ s: Scrobble?) {
        guard let s else { job?.cancel(); shown = nil; held = nil; return }
        let key = Store.key(s.artist, s.title)
        // The same song (it stopped, or its words were corrected): its picture stays.
        if let h = held, h.song == key, job == nil {
            shown?.song = s
            if shown?.playing != s.nowPlaying { let g = Self.ground(s); shown?.ground = g.colour; shown?.quiet = g.quiet; shown?.playing = s.nowPlaying }
            return
        }
        job?.cancel(); job = nil
        // (The cover's colour is read first, for the ground: a quarter second at most, and the panel changes once.)
        let coloured = !s.nowPlaying || ArtStore.shared.palette(s.art) != nil
        let wait = shown == nil ? 0 : HeroRule.wait(known: true, ready: coloured)
        if wait == 0 { set(s, key); return }
        job = Task { [weak self] in
            await withTaskGroup(of: Void.self) { g in
                g.addTask { _ = await ArtStore.shared.palette(loading: s.art) }
                g.addTask { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
                await g.next(); g.cancelAll()
            }
            guard let self, !Task.isCancelled else { return }
            self.job = nil
            self.set(s, key)
        }
    }
    private func set(_ s: Scrobble, _ key: String) {
        first = shown == nil
        held = HeroRule.picture(song: key, held: nil, photoReady: false)
        since = Date()
        let g = Self.ground(s)
        shown = Shown(song: s, photo: nil, dim: 0, ground: g.colour, quiet: g.quiet, playing: s.nowPlaying)
        if first { Task { _ = await ArtStore.shared.palette(loading: s.art); self.late() } }
    }
    // As the app opens nothing is in memory yet: the cover's colour read back within the first second still sets the ground.
    private func late() {
        guard first, let s = shown?.song, Date().timeIntervalSince(since) < HeroRule.settles else { return }
        let g = Self.ground(s)
        shown?.ground = g.colour; shown?.quiet = g.quiet
    }
    // The words' ground: the now playing tile's (playing: the cover's own colour; else Windows Phone's grey), darkened as
    // far as its quiet lines need.
    private static func ground(_ s: Scrobble) -> (colour: Color, quiet: Double) {
        var c = (40.0 / 255, 40.0 / 255, 40.0 / 255)
        if s.nowPlaying {
            let p = ArtStore.shared.palette(s.art)
            let v = p.flatMap { max($0.average.r, $0.average.g, $0.average.b) < 0.08 ? nil : $0.vivid }
            c = NowTileRule.ground(v.map { (Double($0.r), Double($0.g), Double($0.b)) })
        }
        let g = HeroRule.ground(c)
        return (Color(red: g.colour.0, green: g.colour.1, blue: g.colour.2), g.quiet)
    }
}
// A photo filling its box, cut at the sides. (Not on any path now: the panel takes no photo.)
private struct HeroFill: View {
    let ref: ArtRef
    var body: some View {
        GeometryReader { g in
            let side = max(g.size.width, g.size.height)
            ArtView(ref, px: 1000, corner: 0).frame(width: side, height: side)
                .frame(width: g.size.width, height: g.size.height).clipped()
        }
    }
}
private struct MetroHero: View {
    let u: CGFloat
    // The left edge of its words, the top of the first row of tiles, a tile's side and the gap between two as they are at
    // rest, and the bar across the foot while Start is arranged.
    let edge: CGFloat
    let rowTop: CGFloat
    let tile: CGFloat
    let gap: CGFloat
    var bar: CGFloat = 0
    private var store: Store { Store.shared }
    var body: some View {
        GeometryReader { g in
            let place = HeroPlace(u: u, size: g.size, edge: edge, rowTop: rowTop, tile: tile, gap: gap, bar: bar)
            if let now = HeroPick.shared.shown {
                let s = now.song
                HeroPanel(place: place,
                          words: HeroWords(state: store.nowWord(s.nowPlaying), song: s.title, artist: s.artist, album: s.album),
                          ground: now.ground, quiet: now.quiet, dim: now.dim,
                          light: { .w8Light($0) }, regular: { .w8UI($0) },
                          photo: now.photo.map { p in Drifting(key: p.key) { HeroFill(ref: p) }.id(p.key) },
                          cover: now.photo == nil ? ArtView(s.art, px: 600, corner: 0).id(s.art.key) : nil)
                    // A new song's picture, ground and words come together, at once: nothing dissolves through the song before.
                    .transaction { $0.animation = nil }
            } else {
                HeroPanel<EmptyView, EmptyView>(place: place, words: nil, ground: NowFace.grey, light: { .w8Light($0) }, regular: { .w8UI($0) })
                    .overlay { TileIcon(name: "music.note") }
            }
        }
        .onAppear {
            // The title stands on the photo's top, in the middle of its width (the photo is cut at the sides).
            HeroPick.shared.measure = { [rowTop, tile, gap] ref in
                let foot = Double(rowTop + 2 * (tile + gap)), share = min(1, 2 * Double(tile + gap) / max(1, foot)) / 2
                return HeroRule.dim(ArtStore.shared.tone(ref), x: (0.5 - share)...(0.5 + share), y: 0...min(1, Double(rowTop) / max(1, foot)))
            }
            HeroPick.shared.follow(store.shown)
        }
        .onChange(of: store.shown) { _, s in HeroPick.shared.follow(s) }
        .accessibilityElement(children: .combine)
    }
}

// Him: his picture and the tile's name; on the back his name, his count and his streak, on a flat dark ground of the picture's own
// colour (12-24: three lines of words lay on the picture itself).
struct ProfileLiveTile: View {
    private var store: Store { Store.shared }
    var body: some View {
        let p = store.profile
        // (With no picture of him the tile has its sign and its name: a picture with no address stood in with the word "avatar".)
        let me = p.flatMap { p in TileStandRule.picture(p.image).map { ArtRef(artist: p.name, album: "avatar", url: $0) } }
        let days = store.insights.streak ?? 0, row = days > 1 ? "\(number(days)) days in a row" : ""
        LiveTile(id: "profile", name: "profile",
                 w8Face: W8Face(icon: "person", header: p.map { compact($0.playcount) }, body: "scrobbles" + (row.isEmpty ? "" : "\n" + row), picture: me != nil, backdrop: me), flat: true) {
            if let me { TileCover(ref: me, px: 400) } else { TileIcon(name: "person") }
        } back: {
            if let me, let p { CardWords(card: TileCard(ref: me, title: ProfileHead.name, line: "\(compact(p.playcount)) scrobbles", note: row)) }
        }
    }
}

// Today: the covers of what he has played today, four at a time, turning through the rest (FlipMosaic); no count on its face (it
// said "99+" every evening: a tile's count is of what waits to be seen, and nothing here does; 12-24); on the back, the count and the streak. Never a bare number on a colour (12-08).
struct TodayLiveTile: View {
    private var store: Store { Store.shared }
    var body: some View {
        let n = store.today.filter { !$0.nowPlaying }.count
        let covers = Quickplay.albums(store.recent.filter { ($0.date ?? .distantPast) >= store.dayBegan }).map(\.art)
        LiveTile(id: "today", name: "today", fill: tileColor(covers.first ?? store.shown?.art),
                 w8Face: W8Face(icon: "calendar", header: n == 1 ? "1 play today" : "\(number(n)) plays today",
                                body: store.insights.streak.map { "\($0) \($0 == 1 ? "day" : "days") in a row" }, picture: !covers.isEmpty, backdrop: BackPick.other("today", covers))) {
            if covers.isEmpty { TileIcon(name: "calendar") } else { FlipMosaic(tile: "today", refs: covers, shape: .four, px: 160) }
        } back: {
            // Two whole lines, never "47 in / a row" broken across them (run 185, walk-start-portrait; the 12-23 rule: nothing
            // is cut short, a count stands whole on its own line).
            TileWords(big: number(n), line: (n == 1 ? "play today" : "plays today") + (store.insights.streak.map { "\n\($0) \($0 == 1 ? "day" : "days") in a row" } ?? ""))
        }
    }
}

// Charts: the week's chart itself as covers, his number one the big one, numbers two on turning round it.
struct ChartsLiveTile: View {
    private var store: Store { Store.shared }
    var body: some View {
        if let a = store.insights.week.first {
            let covers = Self.covers(store.insights.week)
            LiveTile(id: "charts", name: "charts", fill: tileColor(covers.first),
                     w8Face: W8Face(icon: "chart.bar", header: a.name, body: "no. 1 this week\n\(number(a.plays)) plays", picture: true, backdrop: BackPick.other("charts", Array(covers.prefix(1)) + BackPick.of(a.name, covers[0])))) {
                FlipMosaic(tile: "charts", refs: covers, shape: .lead, px: 200)
            } back: {
                TileWords(big: a.name, line: "no. 1 this week,\n\(number(a.plays)) plays")
            }
        } else if store.recent.count >= 2 {
            let covers = Self.recent(store.recent)
            // The week not worked out yet (the first opening, his history still being read): the records he last played,
            // turning as the week's would, with no place or count claimed. Never a glyph on flat colour while there are
            // covers to show (#63).
            LiveTile(id: "charts", name: "charts", fill: tileColor(covers.first), w8Face: W8Face(icon: "chart.bar", picture: true, backdrop: covers.first)) {
                FlipMosaic(tile: "charts", refs: covers, shape: .lead, px: 200)
            } back: {
                if let c = covers.first { BackCover(ref: c).overlay(Color.black.opacity(0.25)) }
            }
        } else {
            LiveTile(id: "charts", name: "charts", w8Face: W8Face(icon: "chart.bar")) { TileIcon(name: "chart.bar") } back: { TileIcon(name: "chart.bar") }
        }
    }
    // Each record among his latest plays once, newest first.
    static func recent(_ plays: [Scrobble]) -> [ArtRef] {
        plays.filter { !$0.album.isEmpty }.map(\.art).firstOfEach(18, by: \.key)
    }
    static func covers(_ week: [ArtistCount]) -> [ArtRef] {
        var seen = Set<String>()
        return week.map { ArtRef(artist: $0.name, album: $0.album, url: $0.image) }.filter { seen.insert($0.url ?? $0.key).inserted }.prefix(18).map { $0 }
    }
}

// Library: his records as WP's Music + Videos tile showed a collection, small covers three rows deep, one turning at a time.
struct LibraryLiveTile: View {
    private var store: Store { Store.shared }
    var body: some View {
        // His recent albums and the week's, more than the cells so every turn brings a new one.
        let pool = Self.pool(store)
        LiveTile(id: "library", name: "library", fill: tileColor(pool.first),
                 w8Face: W8Face(icon: "square.stack", header: store.profile.map { number($0.artists) }, body: "artists in your library", picture: !pool.isEmpty, backdrop: BackPick.other("library", pool))) {
            if pool.isEmpty { TileIcon(name: "square.stack") } else { FlipMosaic(tile: "library", refs: pool, px: 140) }
        } back: {
            TileWords(big: store.profile.map { number($0.artists) } ?? "–", line: "artists in your library")
        }
    }
    static func pool(_ store: Store) -> [ArtRef] {
        var seen = Set<String>(), out: [ArtRef] = []
        let more = store.insights.week.filter { !$0.album.isEmpty }.map { ArtRef(artist: $0.name, album: $0.album, url: $0.image) }
        for r in Quickplay.albums(store.recent).map(\.art) + more where seen.insert(r.url ?? r.key).inserted { out.append(r) }
        // The one on now is the now tile's: here the others come first.
        if out.count > 10, let i = out.firstIndex(where: { $0.key == store.shown?.art.key }) { out.append(out.remove(at: i)) }
        return Array(out.prefix(24))
    }
}

struct DiscoverLiveTile: View {
    private var picks: [Rec] { DiscoverModel.shared.recs }
    var body: some View {
        if let r = picks.first {
            let covers = picks.map { ArtRef(artist: $0.name, album: $0.album, url: $0.image) }
            LiveTile(id: "discover", name: "discover", motion: .peek, fill: tileColor(covers.first),
                     w8Face: W8Face(icon: "sparkles", header: r.name, body: "for you" + (r.because.first.map { "\nbecause you play \($0)" } ?? ""), picture: true, backdrop: covers.first)) {
                FlipMosaic(tile: "discover", refs: covers, shape: .strip, px: 300)
            } back: {
                DropWords(title: r.name, line: r.because.first.map { "for you, because you play \($0)" } ?? "for you",
                          short: r.because.first.map { ["because you play \($0)", "like \($0)", "for you"] } ?? ["for you"])
            }
        } else {
            LiveTile(id: "discover", name: "discover", w8Face: W8Face(icon: "sparkles")) { TileIcon(name: "sparkles", tile: "discover") } back: { TileIcon(name: "sparkles") }
        }
    }
}

// Rediscover: the albums he used to love, one after another, each with how much and when last.
struct RediscoverLiveTile: View {
    private var model: RediscoverModel { RediscoverModel.shared }
    var body: some View {
        let worked = (model.r.albums.isEmpty ? model.r.songs : model.r.albums).prefix(8)
        let list = worked.isEmpty ? model.tile.prefix(8) : worked
        CycleTile(id: "rediscover", name: "rediscover", icon: "arrow.counterclockwise", cards: list.map { e in
            let year = e.last.map { Calendar.current.component(.year, from: Date(timeIntervalSince1970: TimeInterval($0))) }
            return TileCard(ref: e.art, title: e.title, line: "\(number(e.plays)) plays", note: year.map { "last played \(String($0))" } ?? "")
        }, bare: S.chrome)
    }
}

// History: the covers of the plays before the one on the now tile (so the two never show the same picture); on the back
// the last song played and when.
struct HistoryLiveTile: View {
    private var store: Store { Store.shared }
    var body: some View {
        let last = store.recent.first { !$0.nowPlaying }
        let covers = Quickplay.albums(Array(store.recent.dropFirst())).map(\.art)
        LiveTile(id: "history", name: "history", fill: tileColor(covers.first ?? last?.art),
                 w8Face: W8Face(icon: "clock.arrow.circlepath", header: last?.title, body: last.map { "\($0.artist)\n\(when($0.date))" }, picture: !covers.isEmpty, backdrop: BackPick.other("history", covers))) {
            if covers.isEmpty { TileIcon(name: "clock.arrow.circlepath") } else { FlipMosaic(tile: "history", refs: covers, shape: .four, px: 160) }
        } back: {
            TileWords(big: last.map { $0.title } ?? "–", line: last.map { "\($0.artist) · \(when($0.date))" } ?? "")
        }
    }
}

// The scrobbler: the last song it sent (or, off or not connected, the last one played, its colour gone), the glyph over it,
// and on its back what that means. Never a glyph on flat grey or teal (#63), never red (#80).
struct ScrobbleLiveTile: View {
    private var account: LFMAccount { LFMAccount.shared }
    private var store: Store { Store.shared }
    var body: some View {
        // The same state the scrobbling hub's switch shows (run 136 gate: "scrobbling off" here, "On" there): live only
        // connected with the switch on; connected with it off, off; not connected, says so.
        let connected = account.signedIn, on = connected && Scrobbler.shared.enabled
        let icon = on ? "dot.radiowaves.left.and.right" : connected ? "pause.circle" : "link"
        let sent = on ? Scrobbler.shared.log.first { $0.kind == .scrobbled } : nil
        let waiting = Scrobbler.shared.queue.count
        // On, the song it sent last; else no song in particular: a record the tiles beside it don't show.
        let song = sent.flatMap { n in store.recent.first { $0.artist == n.artist && $0.title == n.title } } ?? store.recent.first { !$0.nowPlaying } ?? store.shown
        let big = on ? (sent.map(\.title) ?? "on") : connected ? "off" : "not connected"
        let line = on ? (waiting > 0 ? "\(waiting) waiting to be sent" : sent.map { "\($0.artist), sent \(when(Date(timeIntervalSince1970: $0.at)))" } ?? "sends what you play here")
            : connected ? "what you play here isn’t sent" : "connect to send what you play here"
        let pic = on ? song?.art : BackPick.other("scrobbling", Quickplay.albums(store.recent).map(\.art)) ?? song?.art
        LiveTile(id: "scrobbling", name: on ? "scrobbling" : connected ? "scrobbling off" : "scrobbling", fill: Color(red: 0, green: 0.45, blue: 0.47),
                 w8Face: W8Face(icon: icon, badge: waiting > 0 ? waiting : nil, header: big, body: line, picture: pic != nil, backdrop: pic)) {
            if let pic {
                ZStack {
                    TileCover(ref: pic, px: 300).environment(\.tileFoot, nil).grayscale(on ? 0 : 1)
                    // (Even, and enough for white words on any cover: 0.55 takes white itself to 4.5:1.)
                    Color.black.opacity(0.56)
                    TileIcon(name: icon, onCover: true)
                }
            } else { TileIcon(name: icon) }
        } back: {
            // Not connected: its sign and that, no more; the page it opens says the rest.
            if !connected { TileIcon(name: icon, onCover: true) }
            TileWords(big: big, line: connected ? line : "")
        }
    }
}

// A span of days drawn as bars (a week's or a month's plays, a picture of it rather than its number): white bars rising
// from the tile's foot over its colour, the latest day brightest, a light figure top left.
struct TileBars: View {
    let values: [Int]
    let figure: String
    // What the figure counts, small under it.
    var label = ""
    @Environment(\.w8Mode) private var w8
    var body: some View {
        GeometryReader { g in
            let k = min(1, max(0.6, g.size.height / 150))
            // On the line the tile's name begins at (LiveTile: 10 in; open flat 19 of 150).
            let lead = w8 ? 19 * g.size.height / 150 : 10 * k
            let top = values.max() ?? 0
            let n = max(values.count, 1)
            let gap: CGFloat = n > 10 ? 2 : 4
            let w = max(1, (g.size.width - lead - 10 * k - gap * CGFloat(n - 1)) / CGFloat(n))
            let room = g.size.height * (label.isEmpty ? 0.5 : 0.36)
            ZStack(alignment: .topLeading) {
                HStack(alignment: .bottom, spacing: gap) {
                    ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                        Rectangle().fill(.white.opacity(i == values.count - 1 ? 0.95 : 0.6))
                            .frame(width: w, height: max(2, top > 0 ? room * CGFloat(v) / CGFloat(top) : 2))
                    }
                }
                .frame(width: g.size.width - lead - 10 * k, height: g.size.height - 30 * k, alignment: .bottomLeading)
                .padding(.leading, lead)
                VStack(alignment: .leading, spacing: 0) {
                    Text(figure).font(.zune(size: 34 * k, .light)).monospacedDigit().lineHeight(.exact(points: 37 * k)).lineLimit(1).minimumScaleFactor(0.5)
                    if !label.isEmpty { Text(label).font(.zune(size: max(14, 15 * k))).lineLimit(1) }
                }
                .foregroundStyle(.white)
                .padding(.leading, lead).padding(.trailing, 10 * k).padding(.top, 6 * k)
            }
        }
    }
}

// MARK: - The menu: Zune HD's huge words

struct MenuWords: View {
    let go: (String, Hub, Int?) -> Void
    @Environment(\.openRoute) private var open
    @Environment(\.pageWidth) private var width
    @ScaledMetric(relativeTo: .largeTitle) private var k: CGFloat = 1
    var body: some View {
        // Zune HD's menu words, the app's own size, at WP's physical scale since 12-23 (51 pt at most; it was 64).
        let want = WP.len(min(64, max(46, width * 0.13))) * min(max(k, 0.9), 1.2)
        // Every word whole within its section: open upright "scrobbling" ran past the menu's edge and was cut mid-screen
        // (run 62). The longest word sets the size; measured once per width.
        let size = Self.fit(want, width)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Hub.menu, id: \.self) { h in
                Button { if PinMenu.shared.swallowsTap() { return }; go("w-" + h.rawValue, h, nil) } label: {
                    // Zune HD's menu: the huge word, and under it, small and grey, what's inside.
                    VStack(alignment: .leading, spacing: 2) {
                        Text(h.word)
                            .font(.zuneLower(size: size)).tracking(-1.2)
                            .foregroundStyle(.white)
                            .lineLimit(1).fixedSize()
                            .padding(.leading, -3)
                        Text(Self.inside(h)).font(.zune(size: WP.pt(17)))
                            // What's inside, small and grey, in lowercase as everything Windows Phone's is (the capitals were
                            // Zune HD's, not the phone's: warden, ten things 8).
                            .foregroundStyle(Z.subtle).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: size * 1.3, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(Tilt())
                // Press and hold a word: its menu, "pin to start" (as the phone's app list pinned an app; 12-08).
                .pinsToStart(.tile(h.tile)) {
                    Text(h.word).font(.zuneLower(size: size)).tracking(-1.2).foregroundStyle(.white)
                        .lineLimit(1).fixedSize().padding(.leading, -3)
                        .frame(maxWidth: .infinity, minHeight: size * 1.3, alignment: .leading)
                }
                .modifier(TurnstileOut(index: Home.order("w-" + h.rawValue), count: Home.count))
                .accessibilityLabel(h.word)
                // Search, a word of its own under the library it looks through: two presses from Start to the keyboard (it
                // was three: library, its "search" row, the box). The same page the library's row opens.
                if h == .library {
                    Button { if PinMenu.shared.swallowsTap() { return }; open.search() } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("search").font(.zuneLower(size: size)).tracking(-1.2).foregroundStyle(.white)
                                .lineLimit(1).fixedSize().padding(.leading, -3)
                            Text("everything you’ve played").font(.zune(size: WP.pt(17))).foregroundStyle(Z.subtle).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, minHeight: size * 1.3, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(Tilt())
                    .modifier(TurnstileOut(index: Home.order("w-" + h.rawValue), count: Home.count))
                    .modifier(FilmAim(name: "menu-search"))
                }
            }
            // Then the live tiles that aren't hubs, as the app list went on past the apps: each pinned from its own menu.
            Text("tiles").font(.zuneLower(size: WP.pt(32))).tracking(-0.6).foregroundStyle(.white.opacity(0.6))
                .padding(.top, 26).padding(.bottom, 12)
                .accessibilityAddTraits(.isHeader)
            TileList(go: go)
        }
    }
}

extension MenuWords {
    @MainActor private static var fitted: [String: CGFloat] = [:]
    @MainActor static func fit(_ want: CGFloat, _ width: CGFloat) -> CGFloat {
        let key = "\(want)|\(width)"
        if let f = fitted[key] { return f }
        let room = width - S.margin * 2 + 3
        let widest = Hub.menu.map { textWidth($0.word, size: want, tracking: -1.2, weight: -0.4, face: Z.lower()) }.max() ?? 0
        let f = width > 0 && widest > room ? max(30, floor(want * room / widest)) : want
        fitted[key] = f
        return f
    }
    static func inside(_ h: Hub) -> String {
        switch h {
        case .profile: return "streak  lately  story  friends"
        case .charts: return "week  month  year  collage"
        case .library: return "artists  albums  songs  loved"
        case .discover: return "for you  songs  rediscover  friends"
        case .history: return "today  all plays"
        case .scrobbling: return "log  settings"
        case .nowPlaying: return "song  artist  album"
        }
    }
}

// MARK: - Cover tiles (Zune's quickplay and hubs)

// Albums as square tiles, two across, each opening its album; the name and when under it are the tile's own label.
struct AlbumTiles: View {
    let title: String?
    let items: [Entry]
    let width: CGFloat?
    @Environment(\.pageWidth) private var pageWidth
    var body: some View {
        let cw = width ?? max(200, pageWidth - S.margin * 2)
        // As many across as stand nearest Windows Phone's own tile (WP.columns): two across were covers of 185 pt folded
        // and 285 pt open upright. Whole rows only, about eight covers.
        let n = WP.flat() ? 2 : WP.columns(cw, gap: S.gap)
        let t = floor((cw - S.gap * CGFloat(n - 1)) / CGFloat(n))
        let shown = CoverTile.whole(items.count, across: n)
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: S.gap) {
                if let title { Text(title).font(.zuneLower(size: WP.pt(40))).tracking(-0.8).foregroundStyle(.white).padding(.leading, -2) }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(t), spacing: S.gap), count: n), alignment: .leading, spacing: S.gap) {
                    ForEach(items.prefix(shown)) { e in
                        Opens(route: e.route, zoom: "tile|\(e.id)") {
                            CoverTile(ref: e.art, name: e.title, line: when(e.last.map { Date(timeIntervalSince1970: TimeInterval($0)) }), side: t)
                                .zoomSource("tile|\(e.id)")
                        }
                    }
                }
            }
            .padding(.horizontal, width == nil ? S.margin : 0)
        }
    }
}
// His week's artists as tiles, the most played first.
struct ArtistTiles: View {
    let title: String?
    let list: [ArtistCount]
    let width: CGFloat?
    @Environment(\.pageWidth) private var pageWidth
    var body: some View {
        let cw = width ?? max(200, pageWidth - S.margin * 2)
        let n = WP.flat() ? 2 : WP.columns(cw, gap: S.gap)
        let t = floor((cw - S.gap * CGFloat(n - 1)) / CGFloat(n))
        let shown = CoverTile.whole(list.count, across: n)
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: S.gap) {
                if let title { Text(title).font(.zuneLower(size: WP.pt(40))).tracking(-0.8).foregroundStyle(.white).padding(.leading, -2) }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(t), spacing: S.gap), count: n), alignment: .leading, spacing: S.gap) {
                    ForEach(list.prefix(shown)) { a in
                        Opens(route: .artist(a.name), zoom: "tile|a|\(a.name)", seed: ArtRef(artist: a.name, album: a.album, url: a.image)) {
                            CoverTile(ref: ArtRef(artist: a.name, album: a.album, url: a.image), name: a.name, line: "\(number(a.plays)) plays", side: t)
                                .zoomSource("tile|a|\(a.name)")
                                .modifier(FilmAim(name: a.name == list.first?.name ? "repeat1" : ""))
                        }
                    }
                }
            }
            .padding(.horizontal, width == nil ? S.margin : 0)
        }
    }
}
// A cover as a WP7 tile: square, edge to edge, its name small at the foot-left, on a band of the cover's own dark colour where the cover is too light for it.
struct CoverTile: View {
    let ref: ArtRef
    let name: String
    let line: String
    let side: CGFloat
    // How many of `count` covers a grid `across` wide shows: about eight, in whole rows (a last row never part filled),
    // all of them when there are fewer than one row.
    static func whole(_ count: Int, across: Int) -> Int {
        let most = across * max(2, Int((8.0 / Double(across)).rounded(.up)))
        let c = min(count, most)
        return c >= across ? c - c % across : c
    }
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ArtView(ref, px: 400, corner: 0).frame(width: side, height: side)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.zune(size: WP.pt(17))).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.leading)
                if !line.isEmpty { Text(line).font(.zune(size: 14)).foregroundStyle(.white).lineLimit(1) }
            }
            .padding(.leading, 10).padding(.bottom, 6).padding(.trailing, 6).padding(.top, 4)
            .frame(width: side, alignment: .leading)
            // On the picture where it is dark enough for them, else on a band of its own colour: never a dark ramp (FootBand).
            .background { GeometryReader { g in FootBand(ref: ref) { TileFoot(width: side, height: g.size.height).reads(on: ref, CGSize(width: side, height: side)) } } }
        }
        .frame(width: side, height: side)
        .clipped()
        .accessibilityElement(children: .combine)
    }
}

// Zune's Quickplay helpers: each album once, in the order last played.
enum Quickplay {
    static func albums(_ recent: [Scrobble]) -> [Entry] {
        var seen = Set<String>(), out: [Entry] = []
        for s in recent where !s.album.isEmpty {
            let k = (s.artist + "|" + s.album).lowercased()
            guard seen.insert(k).inserted else { continue }
            out.append(Entry(kind: .albums, artist: s.artist, album: s.album, track: "", plays: 0, image: s.image, last: s.date.map { Int($0.timeIntervalSince1970) }))
            if out.count == 12 { break }
        }
        return out
    }
}


// MARK: - Windows 8.1's hub page, for every page open flat (fable-audit-1209 fix 3)

// Open flat (and folded sideways) a page is a Windows 8.1 hub, as home is, never a Windows Phone pivot laid in two panes
// (Richard, 12-09: "isn't properly adhering to the Windows 8 aesthetic"). "Laying out an app page" (MSDN hh872191) and
// the 8.1 hub control: the page's name Light 42 pt (56 u) with its baseline 100 u down and 120 u in, no small capitals
// over it; the sections side by side from 140 u down, 80 u apart, each under its own Light 20 pt header; the whole page
// pans sideways as one surface; the foot 50 u. u = height / 768, as MetroHub. Each section scrolls on its own inside its
// column. A strip 24 pt wide at the left edge is left to the system's Back swipe.
struct W8Hub: View {
    let title: String
    let sections: [Panel]
    // Each section's width in u (a list wants more than a column of figures).
    var width: (Int) -> CGFloat = { _ in 480 }
    // The section it opens on (Discover's "friends" from its tile, or the page he was on before unfolding), at the hub's margin.
    var start: Int? = nil
    @State private var rest = RestInsets("hub wide")
    // The strip's foot read again once the push has placed the bar's buttons (read in the first body it was often unread).
    @State private var stripFoot: CGFloat?
    @State private var hubX: CGFloat = 0
    @State private var panFrom: CGFloat?
    // The page's name tapped: every section back to its top and the hub to its start (#48, as the names do folded and upright).
    @State private var toTop = 0
    @State private var place = ScrollPosition(edge: .leading)
    // He has panned the hub himself: it is his from then on, and never placed again.
    @State private var panned = false
    // Made in a turn of the phone: the sections in sight first, the old page being held up for them; the others one after another once
    // the new page is seen (all of them were made inside the turn: run 272, posture-inner 46.13, 1.9 s).
    @State private var made = UnderTurn.turning ? 0 : Int.max
    private func stands(_ i: Int) -> Bool {
        let first = start.flatMap { s in sections.firstIndex { $0.id == s } } ?? 0
        return i < made || (first - 1...first + 2).contains(i)
    }
    // The section the hub opens on (`start`) at the hub's left line, with the widths the sections are laid out at. A section
    // that already stands whole at rest is not scrolled to: the hub stays under its title (stills of 9747637, history-recent
    // and scrobble-settings open flat: two sections that both fit, and the hub sat left of its title).
    private func toStart(_ across: ScrollViewProxy, left: CGFloat, full: CGFloat, trailing: CGFloat, u: CGFloat, compact: Bool) {
        guard !panned, let start, start > 0, sections.contains(where: { $0.id == start }) else { return }
        let gap: CGFloat = (compact ? 56 : 80) * u
        let lead = Array(sections.prefix(2))
        let room: CGFloat = full - left - trailing - 40 * u - 80 * u * CGFloat(max(0, lead.count - 1))
        let want: CGFloat = lead.reduce(CGFloat(0)) { $0 + width($1.id) * u }
        let fit: CGFloat = compact ? 1 : want > room ? max(0.6, room / want) : 1
        var x: CGFloat = left
        var w: CGFloat = 0
        for p in sections {
            let scale: CGFloat = sections.count <= 2 || lead.contains(where: { $0.id == p.id }) ? fit : 1
            w = min(width(p.id) * u * scale, full - left - 40 * u)
            if p.id == start { break }
            x += w + gap
        }
        var t = Transaction(); t.disablesAnimations = true
        if x + w <= full - trailing - 8 {
            withTransaction(t) { place.scrollTo(edge: .leading) }
        } else {
            withTransaction(t) { across.scrollTo("w8s\(start)", anchor: UnitPoint(x: left / max(1, full - w), y: 0)) }
        }
    }
    var body: some View {
        GeometryReader { out in
            let insets = rest.read(out).insets
            GeometryReader { g in
                let H = max(g.size.height, 1)
                let u = min(1.15, max(0.8, H / 768))
                // Folded and turned (678 × 466 beside the strip) the hub's two sections were squeezed to 60 % to stand whole
                // side by side, and their names cut ("Nadia So…", "first list…", "scrobbling since…" on three lines; run
                // 174 review): there each section keeps its own width, the margins are a third tighter, and the hub pans to
                // the next section, which peeks at the edge as a Windows 8.1 hub's does in a narrow window.
                let compact = H < 500 && g.size.width < 800
                let left = insets.leading + (compact ? 40 : 120) * u
                let headSize = 56 * u
                let m = HomePanorama.metrics(headSize)
                let headTop = 100 * u - m.ascender
                let top = 140 * u
                let foot = max(50 * u, insets.bottom + 24)
                let sub = 44 * u
                // Only at a size that is a Windows 8 hub's, wider than tall. In a turn it was made twice at the old upright size and a
                // third time at its own (12-23, the Mac's bench: 418 x 644, 418 x 644, 678 x 466), every section whole each time.
                if g.size.width <= max(50, g.size.height) { Color.clear } else {
                ZStack(alignment: .topLeading) {
                    ScrollViewReader { across in
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: (compact ? 56 : 80) * u) {
                            // Two sections or fewer: both whole on the screen at rest, never the last one's controls cut by
                            // its edge (run 144 whole-app review, blocker 5: scrobbling's "Disconnect" read "Disc").
                            // With more sections, the first two whole at rest and the third peeking (run 150 review B2: now
                            // playing's "song" column cut "Nov 22, 202" at the edge).
                            let lead = Array(sections.prefix(2))
                            let room = g.size.width - left - insets.trailing - 40 * u - 80 * u * CGFloat(max(0, lead.count - 1))
                            let want = lead.reduce(CGFloat(0)) { $0 + width($1.id) * u }
                            let fit: CGFloat = compact ? 1 : want > room ? max(0.6, room / want) : 1
                            ForEach(sections) { p in
                                let scale = sections.count <= 2 || lead.contains(where: { $0.id == p.id }) ? fit : 1
                                let w = min(width(p.id) * u * scale, g.size.width - left - 40 * u)
                                // A section with no header of its own (""): its content's own section names head it, one
                                // header per section as W8.1's hub has (fidelity-audit-1214 F13: "your listening" over "your tide").
                                let hsub = p.header.isEmpty ? 0 : sub
                                VStack(alignment: .leading, spacing: 0) {
                                    if !p.header.isEmpty {
                                        Text(p.header).font(.zuneLower(size: 27 * u)).foregroundStyle(.white).lineLimit(1).fixedSize()
                                            .frame(height: sub, alignment: .topLeading)
                                            .accessibilityAddTraits(.isHeader)
                                            // (" ", a column going on from the one before it: the header's line, empty.)
                                            .accessibilityHidden(p.header == " ")
                                    }
                                    ScrollViewReader { proxy in
                                    ScrollView(.vertical) {
                                        // The pages were written with a 24 pt margin of their own: the section's edge is its column's.
                                        let order = sections.firstIndex { $0.id == p.id } ?? 0
                                        WarmPart(order) { if stands(order) { AfterTitle { p.content } } }.padding(.horizontal, -S.margin).padding(.bottom, foot)
                                            .frame(width: w, alignment: .topLeading)
                                            .overlay(alignment: .top) { Color.clear.frame(height: 1).id("w8.top") }
                                            .overlay(alignment: .bottom) { Color.clear.frame(height: 1).id("w8.foot") }
                                            // A title in the section (a HubTitle) takes the section to its top, as the hub's own does.
                                            .environment(\.pageToTop, { withAnimation(W8.decelerate(W8.enterContentMove)) { proxy.scrollTo("w8.top", anchor: .top) } })
                                    }
                                    .onChange(of: toTop) { _, _ in withAnimation(W8.decelerate(W8.enterContentMove)) { proxy.scrollTo("w8.top", anchor: .top) } }
                                    // A build's pose scrolled to inside its section, as Page does (run 165 review, #61:
                                    // lfm-range-collage-open.png was the same picture as lfm-range-open.png, the collage
                                    // below the section's fold). Never on the phone (Pose.anchor is nil there).
                                    .task {
                                        guard let a = Pose.anchor else { return }
                                        for i in 0..<3 {
                                            try? await Task.sleep(nanoseconds: 2_000_000_000)
                                            // The ask box is the last thing on a page built as it is reached: down to the
                                            // foot first, so it is there to scroll to (it had never been pictured).
                                            if i == 0, a == "ask" { proxy.scrollTo("w8.foot", anchor: .bottom) }
                                            proxy.scrollTo(a, anchor: .top)
                                        }
                                    }
                                    }
                                    .scrollIndicators(.hidden)
                                    .onScrollPhaseChange { _, ph in Store.shared.scrolling = ph != .idle }
                                    .frame(width: w, height: max(1, H - top - hsub))
                                    .environment(\.pageWidth, w + S.margin * 2)
                                    .environment(\.w8Section, true)
                                    .environment(\.w8SectionTop, top + hsub)
                                    .environment(\.w8SectionOrder, sections.firstIndex { $0.id == p.id } ?? 0)
                                }
                                .frame(width: w, alignment: .topLeading)
                                .id("w8s\(p.id)")
                            }
                        }
                        .padding(.leading, left)
                        .padding(.trailing, 120 * u + insets.trailing)
                        .padding(.top, top)
                        .frame(height: H, alignment: .topLeading)
                    }
                    .scrollIndicators(.hidden)
                    .scrollPosition($place)
                    .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, x in hubX = x }
                    .onScrollPhaseChange { old, ph in
                        Store.shared.scrolling = ph != .idle
                        if ph == .tracking || ph == .interacting { panned = true }
                        // "land N" for the films (ci/lfm-sim.sh lands): a hub pans freely, so a pan that came to rest
                        // over 40 pt on is 1, back is -1, none 0 (runs 139-141: no line, so LANDS NONE said nothing).
                        #if canImport(UIKit)
                        HitchLog.shared.note("phase hub \(old) > \(ph) x \(Int(hubX))")
                        #endif
                        if panFrom == nil, ph != .idle { panFrom = hubX }
                        if ph == .idle, let from = panFrom {
                            panFrom = nil
                            let d = hubX - from
                            #if canImport(UIKit)
                            HitchLog.shared.note(String(format: "land %d drag %.0f hub x %.0f", d > 40 ? 1 : d < -40 ? -1 : 0, d, hubX))
                            #endif
                        }
                    }
                    // Nothing drawn under the strip's clock and Back (fable-audit-1209 fix 2's box, here too; run 133: "lately"
                    // and the tide ran under Back open flat).
                    // Open flat the strip is the screen's edge for the hub: its sections fade out before the whole strip column,
                    // not only its top box (run 157 early review: a third section's words under Back and down the strip).
                    .mask { StripMask(width: insets.trailing > 0 ? insets.trailing + 8 : 0, height: insets.trailing > 0 ? 4000 : 0) }
                    .task {
                        guard made < Int.max else { return }
                        while UnderTurn.shared.settling, !Task.isCancelled { try? await Task.sleep(nanoseconds: 50_000_000) }
                        for i in sections.indices where !stands(i) { made = i + 1; try? await Task.sleep(nanoseconds: 60_000_000) }
                        made = .max
                    }
                    .onAppear { toStart(across, left: left, full: g.size.width, trailing: insets.trailing, u: u, compact: compact) }
                    // And again when the hub's left line or width settles after it appeared, until he pans it himself
                    // (stills of 9747637, lately folded sideways: placed once, while the strip's inset still read 0, "lately"
                    // stood 85 pt left of the hub's line, under Back).
                    .onChange(of: left) { _, _ in toStart(across, left: left, full: g.size.width, trailing: insets.trailing, u: u, compact: compact) }
                    .onChange(of: g.size.width) { _, _ in toStart(across, left: left, full: g.size.width, trailing: insets.trailing, u: u, compact: compact) }
                    }
                    // The system's Back swipe starts at the left edge: a strip there the hub never takes.
                    Color.clear.contentShape(Rectangle())
                        .frame(width: insets.leading + 24).frame(maxHeight: .infinity)
                        .accessibilityHidden(true)
                    Text(title.lowercased()).font(.zuneLower(size: headSize)).tracking(-0.5)
                        .foregroundStyle(.white).lineLimit(1).fixedSize()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            #if canImport(UIKit)
                            HitchLog.shared.note("title tapped, to the top")
                            #endif
                            toTop &+= 1
                            withAnimation(W8.decelerate(W8.enterContentMove)) { place.scrollTo(edge: .leading) }
                        }
                        .padding(.leading, left - 2).offset(y: headTop)
                        .accessibilityAddTraits(.isHeader)
                }
                }
            }
            .ignoresSafeArea()
        }
        .watched(rest)
        .environment(\.paneLayout, false)
        .task {
            for wait in [0.05, 0.6, 1.5] {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
                if let f = StripBox.measured, f != stripFoot { stripFoot = f }
            }
        }
    }
}

@MainActor final class ZoomSpots { var x: [String: CGFloat] = [:]; var size: [String: CGSize] = [:] }
// A group's own size in the hub, for its true miniature zoomed out.
private struct ZoomSize: ViewModifier {
    let id: String
    let spots: ZoomSpots
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGSize.self) { $0.size } action: { spots.size[id] = $0 }
    }
}
private struct ZoomSpot: ViewModifier {
    let id: String
    let spots: ZoomSpots
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("w8hub.content")).minX } action: { spots.x[id] = $0 }
    }
}
// The hub zoomed out: each group as a true miniature of itself, its name under it; a tap goes to it.
private struct SemanticZoom: View {
    struct Face { let id: String; let name: String; let size: CGSize; let top: CGFloat; let view: AnyView }
    let u: CGFloat
    let left: CGFloat
    let faces: [Face]
    let go: (String) -> Void
    // WinJS SemanticZoom.js (54-80, 88-102; animation-sources B12): both views scale and cross-fade for 333 ms, ease in-out, the
    // one in front down to 0.65 ("value used by the shell") as the other comes from the same step nearer.
    static let factor: CGFloat = 0.65
    static let curve: Animation = .easeInOut(duration: 0.333)
    // Windows 8.1's zoomed-out Start shows the whole of it: every group as it is, all at one scale, each named under it. One
    // row at the full height ran its last groups off the right edge and left the lower 40 % of the screen empty (run 179,
    // #36); so the groups wrap, in order, into as many rows as let them be drawn largest with every one on the screen.
    // A wide screen takes two rows of three; the rows fill the height under the hub's title.
    static func rows(_ widths: [CGFloat], height: CGFloat, room: CGSize, gap: CGFloat, rowGap: CGFloat, caption: CGFloat) -> (breaks: [Range<Int>], k: CGFloat) {
        let n = widths.count
        guard n > 0, height > 0 else { return ([], 1) }
        var best: (breaks: [Range<Int>], k: CGFloat) = ([0..<n], 0)
        for bits in 0..<(1 << (n - 1)) {
            var rows: [Range<Int>] = [], from = 0
            for i in 1...n where i == n || bits & (1 << (i - 1)) != 0 { rows.append(from..<i); from = i }
            let r = CGFloat(rows.count)
            let band: CGFloat = (room.height - rowGap * (r - 1)) / r
            let tall: CGFloat = (band - caption) / height
            var wide: CGFloat = 1
            for row in rows {
                var sum: CGFloat = 0
                for i in row { sum += widths[i] }
                let clear: CGFloat = room.width - gap * CGFloat(row.count - 1)
                wide = min(wide, clear / max(1, sum))
            }
            let k: CGFloat = min(tall, wide)
            if k > best.k { best = (rows, k) }
        }
        return best
    }
    var body: some View {
        GeometryReader { g in
            // Twice the air under a name that there was: a group's name stood nearer the row below than its own group and read
            // as that row's heading (run 185, semantic-zoom 26 s: 27 pt below it, 37 pt above). The finisher's own figure.
            let gap = 36 * u, rowGap = 44 * u, caption = 38 * u
            let top = 128 * u
            let room = CGSize(width: max(100, g.size.width - left - 88 * u), height: max(100, g.size.height - top - 30 * u))
            let h = max(1, faces.map(\.size.height).max() ?? 1)
            let fit = Self.rows(faces.map(\.size.width), height: h, room: room, gap: gap, rowGap: rowGap, caption: caption)
            VStack(alignment: .leading, spacing: rowGap) {
                ForEach(Array(fit.breaks.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: gap) {
                        ForEach(faces[row], id: \.id) { f in group(f, k: fit.k, slot: h * fit.k, top0: f.top) }
                    }
                }
            }
            .padding(.leading, left).padding(.top, top)
        }
    }
    private func group(_ f: Face, k: CGFloat, slot: CGFloat, top0: CGFloat) -> some View {
        Button { go(f.id) } label: {
            VStack(alignment: .leading, spacing: 4 * u) {
                // A picture of the group as it stands: nothing in it plays its launch entrance. Start's tiles did (EnterPage,
                // column by column from 100 pt to the right, up to a third of a second unseen), whenever Home had not been
                // drawn again since launch and still said "not arrived": the Start group's hole for 0.6 s as he zoomed out
                // (run 185, semantic-zoom; left open by the open builder). The snapshot at :608 says the same of itself.
                f.view
                    .environment(\.turnstileArrived, true)
                    .frame(width: f.size.width, height: f.size.height, alignment: .topLeading)
                    .scaleEffect(k, anchor: .topLeading)
                    .frame(width: f.size.width * k, height: f.size.height * k, alignment: .topLeading)
                    .clipped()
                    .padding(.top, (f.top - top0) * k)
                    .frame(width: f.size.width * k, height: slot, alignment: .topLeading)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                // 8.1's zoomed-out group names: Segoe UI Light, larger than a tile's name, under each group, one baseline.
                Text(f.name).font(.w8UI(24 * u, .light)).foregroundStyle(.white).lineLimit(1).fixedSize().frame(height: 34 * u, alignment: .top)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(W8Press())
    }
}
