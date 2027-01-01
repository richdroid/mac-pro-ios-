import SwiftUI
#if os(iOS)
import AVKit
import MediaPlayer
import os
#endif

@main
struct TVApp: App {
    @State private var model = TVModel()
    #if os(iOS)
    @UIApplicationDelegateAdaptor(TVPushDelegate.self) private var pushDelegate
    #endif
    @Environment(\.scenePhase) private var phase
    init() {
        // Neither is needed for the first frame, so neither holds it up.
        #if os(iOS)
        // NavTransit watches every push and pop from the first (it holds a page's layout under the edge swipe).
        _ = NavTransit.shared
        // Long-form audio is what lets the AirPlay list move the whole phone's audio, not only this app's.
        DispatchQueue.global(qos: .userInitiated).async {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
        }
        #endif
        Task.detached(priority: .utility) { TVShortcuts.updateAppShortcutParameters() }
        if SwipeLog.on { ImageStore.log = { PicLog.note($0) } }
        // Must be known before launch finishes: the Now Playing card's occasional refresh while the app is closed.
        #if os(iOS)
        TVBackground.register()
        #endif
    }
    var body: some Scene {
        WindowGroup {
            RootView().environment(model).preferredColorScheme(.dark).tint(TVLook.accent)
                // Every second line in one grey that can be read over any wall (TVLook.grey), set once for the whole app:
                // the system's own is half white, which the walls would have to be near black to carry.
                .foregroundStyle(.white, TVLook.grey, .white.opacity(0.3))
                // Once, as the app comes up (initial), then on every change: not also on appear, which started it twice.
                // Inactive (Notification Centre pulled down, the app switcher, a call) keeps polling: stopping there froze
                // the Remote's picture and the Now Playing card the moment he glanced at a notification. Only leaving the
                // app hands over to the background grace (Richard, 2026-11-09: "the notif like for now playing doesnt
                // update automatically").
                .onChange(of: phase, initial: true) { _, p in
                    switch p {
                    case .active:
                        model.start(); TVNotify.shared.share(); WatchFresh.ask()
                        // The hand's haptics readied as the app comes to the front, a moment after its first frame: the
                        // first throw of a launch, from a shelf, built them at the lift (gate 12-23, fix 7).
                        Task { @MainActor in try? await Task.sleep(nanoseconds: 400_000_000); HandFeel.warm() }
                    case .background: model.background()
                    default: break
                    }
                }
                .onOpenURL { u in
                    // What is playing has one home each: a film or show is the Remote's, a song Music's (widgets and the island ask for 2).
                    // 2 is "what's playing" (the island and the Now widget ask for it whatever is on): Music for a song, else the Remote.
                    if u.host == "tab", let t = Int(u.lastPathComponent) { model.tab = t == 2 && (model.videoIsCurrent || model.nowMusic == nil) ? 0 : t }  // 9: Status, Settings pushed
                    // The Now Playing card's next-episode key: the Remote, and that episode's streams as soon as it's
                    // known (a launch from cold has to hear from the TV first; about three seconds at most, then said).
                    if u.host == "next" {
                        model.tab = 0
                        Task {
                            // Worked out afresh from what the TV is playing now, as the Remote's own ⏭ does it: what was
                            // known before the app was put away may be the episode before's. One wait and one answer:
                            // the Remote's key shows its light for this one (`resolvingNext`) rather than starting its own.
                            // (A second tap on the card while this one is still looking is the same ask.)
                            guard !model.resolvingNext else { return }
                            model.resolvingNext = true
                            defer { model.resolvingNext = false }
                            await model.load()
                            NextUp.shared.forgetAll(); NextUp.shared.follow(model.status)
                            for _ in 0..<30 where NextUp.shared.next == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
                            if let n = NextUp.shared.next { Thrower.playEpisode(model, n) }
                            else { model.say("Couldn’t find the next episode") }
                        }
                    }
                }
        }
    }
}

struct RootView: View {
    @Environment(TVModel.self) var model
    // The build's simulator shots ask for screens a launch alone can't reach.
    func poseForShots() {
        #if os(iOS)
        HitchLog.shared.start()
        #endif
        PressPose.start(model)
        guard let pose = UserDefaults.standard.string(forKey: "pose") else { return }
        if pose == "shelf" { return } // the shelf films land a finger on Watch themselves (tv-flick workflow)
        // Words typed into the Apps page's search: the keyboard up, as it is when he types them.
        if pose == "search" { model.tab = 6; SendDraft.shared.wantsFocus = true; SendDraft.shared.focusRequest += 1; SendDraft.shared.text = "Heat"; return }
        // The search tab opened with nothing typed (recent searches and what he's in the middle of), then typed into a key at a
        // time, as a finger does: each keystroke's first results timed in the stand-in Mac's log.
        if pose == "searchempty" { SearchStore.shared.forgetAll(); for t in ["Sample Series", "Heat"] { SearchStore.shared.remember(t) }; SearchStore.show(model, text: ""); return }
        // An app found and opened from the search: the keyboard goes and the Remote comes up, nothing left behind.
        if pose == "searchapp" {
            Task {
                SearchStore.show(model, text: "")
                try? await Task.sleep(nanoseconds: 3_500_000_000)
                SendDraft.shared.text = "netflix"
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if let h = SearchStore.shared.results.top { SearchStore.shared.open(h, model: model, origin: nil) }
            }
            return
        }
        if pose.hasPrefix("searchtype") {
            let words = pose == "searchtype-show" ? "alien s1e2" : pose == "searchtype-slip" ? "haet" : pose == "searchtype-sponge" ? "spongebob" : pose == "searchtype-fargo" ? "fargo" : "heat"
            Task {
                SearchStore.show(model, text: "")
                try? await Task.sleep(nanoseconds: 3_500_000_000)
                for n in 1...words.count {
                    SendDraft.shared.text = String(words.prefix(n))
                    try? await Task.sleep(nanoseconds: 220_000_000)
                }
            }
            return
        }
        // The Remote's search field tapped, then words typed: the Apps page's search, keyboard up, results in.
        if pose == "remotesearch" {
            Task {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                SendDraft.shared.wantsFocus = true; SendDraft.shared.focusRequest += 1; model.tab = 6
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                SendDraft.shared.text = "Heat"
            }
            return
        }
        // Words typed into Watch's own search that find one film: it's shown, under its own name (fewer than eight used to
        // come out as an empty page).
        if pose == "watchsearch" {
            Task { try? await Task.sleep(nanoseconds: 3_000_000_000); let s = BrowseStore.discover("movie"); s.query = "Heat"; s.searchSoon() }
            return
        }
        // Music's whole queue, the system's sheet over the player (12-16: the Music tab is back).
        // Opened at 4 s, closed again 3 s later (the queue film shows both moves; queueopen keeps it open for the still).
        // Gate A on r8: closed at 10 s, the close fell after the film's end and was never seen.
        if pose == "queue" || pose == "queueopen" {
            model.tab = 2
            Task {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                withAnimation(MusicTab.queueSpring) { QueueStore.shared.showing.on = true }
                guard pose == "queue" else { return }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                withAnimation(MusicTab.queueSpring) { QueueStore.shared.showing.on = false }
            }
            return
        }
        // Shown by the views themselves (the episodes over the Remote, a held scrub, the Live Activity), nothing to flick.
        if ["tour", "type", "typeleave", "typeletters", "episodes", "episodesclose", "scrub", "island", "connection", "tvsettings", "tvapps", "settingsnav", "settingsscript", "stremiotile"].contains(pose) { return }
        // The Remote's picture hidden, then shown again, as its held menu does it: filmed, so each change is seen to fade.
        if pose == "mirror" {
            Task {
                try? await Task.sleep(nanoseconds: 7_000_000_000)
                model.setMirror(false)
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                model.setMirror(true)
            }
            return
        }
        // A title's details page: on Watch (Stremio's own home since 11-11), the first show opened through its card's own
        // tap below. It set the Apps tab, gone since 11-20, so the shot was the Remote (the 2026-11-29 audit of TV 328).
        if pose == "details" { model.tab = 3 }
        // Mint's page (the one app page left, through the Remote's All apps) and a Stremio shelf opened as its list (on
        // Watch): pushed by the tab's own page (ShotPages).
        if pose == "browse" { model.tab = 0 }
        if pose == "stremiorow" { model.tab = 3 }
        // A link pasted into the Remote's field: its card comes up, and the flick's own demo throws it.
        if pose == "flick-link" || pose == "flick-link-art" {
            Task { try? await Task.sleep(nanoseconds: 3_000_000_000); model.send("https://www.youtube.com/watch?v=dQw4w9WgXcQ") }
            return
        }
        // The real-data flows (CI's /real scene): each taps through the same code a finger would.
        if pose == "realtap" {
            Task {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                model.tab = 1; model.browsing = .stremio
                for _ in 0..<80 {
                    let cw = BrowseStore.shared(.stremio).rows.first { $0.title == "Continue watching" }
                    if let item = cw?.items.first(where: { $0.id == "tt1234567" || $0.stremioRef?.imdb == "tt1234567" }) { FlickCardButton.tap(model, item, .stremio); return }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }
            return
        }
        if pose == "realsearch" {
            Task {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                model.tab = 6
                try? await Task.sleep(nanoseconds: 800_000_000)
                SendDraft.shared.wantsFocus = true; SendDraft.shared.focusRequest += 1
                try? await Task.sleep(nanoseconds: 800_000_000)
                SendDraft.shared.text = "Heat"
                for _ in 0..<80 {
                    let st = SearchStore.shared
                    if let h = st.results.top ?? st.results.groups.first?.hits.first { try? await Task.sleep(nanoseconds: 1_200_000_000); st.open(h, model: model, origin: nil); return }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }
            return
        }
        if pose == "realseries" {
            Task {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                // A series opens on its episodes: the picker is the page's first step.
                for _ in 0..<80 {
                    if let item = BrowseStore.shared(.stremio).rows.flatMap(\.items).first(where: { $0.id == "tt1234567" || $0.stremioRef?.imdb == "tt1234567" }) {
                        // A card a finger could see: its poster drawn first (as in the pose below).
                        if let u = URL(string: item.art) { _ = await ImageStore.shared.load(u) }
                        FlickCardButton.tap(model, item, .stremio); return
                    }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }
            return
        }
        // ⏭ pressed before the show's next episode is known: the light runs round the key until it throws (r20).
        if pose == "realnext" {
            Task {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                NextUp.shared.forgetAll()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                Transport.pressNext(model)
            }
            return
        }
        // Pause, a few seconds, play: the clock must hold at the pause and carry on from where the TV stopped, not jump.
        if pose == "realclock" {
            Task {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                model.togglePlay(shown: model.shownPlaying(model.staleStatus ? nil : model.status?.session?.playing))
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                model.togglePlay(shown: model.shownPlaying(model.staleStatus ? nil : model.status?.session?.playing))
            }
            return
        }
        if pose == "realpause" {
            Task {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                model.togglePlay(shown: model.shownPlaying(model.staleStatus ? nil : model.status?.session?.playing))
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                model.togglePlay(shown: model.shownPlaying(model.staleStatus ? nil : model.status?.session?.playing))
            }
            return
        }
        // Three quick skips on a film near its end, caught before the TV has confirmed them.
        if pose == "skip" {
            Task {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                for _ in 0..<3 { SeekQueue.shared.add(1, for: model.status?.session, model: model) }
            }
            return
        }
        // "remotepage": nothing opened by itself; the page is opened by "-press nextep@…" and the finger does the rest.
        guard pose != "browse", pose != "stremiorow", pose != "remotepage" else { return }
        Task {
            // Stremio's rows asked for here (no page of its own loads them now), then the first film or show opened as
            // its page, through the card's own tap, as a finger would.
            await BrowseStore.shared(.stremio).load()
            for _ in 0..<40 {
                if let item = BrowseStore.shared(.stremio).rows.flatMap(\.items).first(where: { $0.kind == (["streams", "about", "flickdemo", "flickdemo-stream", "blurbopen"].contains(pose) || pose.hasPrefix("flick-") ? "movie" : "series") }) {
                    // The stream flick goes as he does it most: the best stream found for him, in the hand, thrown.
                    // Through the card's own tap, as a finger would: what's already on goes to the Remote with nothing sent.
                    // "-art" poses: the tile's picture is in memory first, as on his phone, so the page's arrival is judged
                    // with its poster and ground.
                    if pose.hasSuffix("-art"), let u = URL(string: item.art) { _ = await ImageStore.shared.load(u); _ = await ImageStore.shared.band(u); if let h = ImageStore.shared.cached(u) { _ = await ImageStore.shrunk(h, 16) } }
                    // Every pose taps a card a finger could see: its poster drawn first (gate A on r7: the details and flick poses
                    // tapped while Watch's covers were still grey, so the page opened on an empty poster box that the rig, not
                    // the app, had made; sheet-os 17.25 s).
                    else if let u = URL(string: item.art) { _ = await ImageStore.shared.load(u) }
                    // "-pageOfOn YES": the page as it stands after a throw from it, the film on (a tap on its card goes to the Remote).
                    if UserDefaults.standard.bool(forKey: "pageOfOn") { model.flick(FlickTarget(item: item, source: .stremio, ready: true)); return }
                    FlickCardButton.tap(model, item, .stremio, ready: pose == "flickdemo-stream" || pose.hasPrefix("flick-")); return
                }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
    }
    @State private var resets: [Int: Int] = [:]
    // Four tabs, and never a fifth (Richard, 2026-11-20: "never a more thing ever"). Watch leads. Apps is a row on the
    // Remote; the box's figures and Settings are behind the lip's gear. The values are the old ones, so links, widgets and
    // intents land where they did.
    static let railItems = [
        RailItem(value: 3, title: "Watch", symbol: "film"),
        RailItem(value: 0, title: "Remote", symbol: "av.remote"),
        RailItem(value: 2, title: "Music", symbol: "music.note"),
        RailItem(value: 6, title: "Search", symbol: "magnifyingglass"),
    ]
    private var tabBinding: Binding<Int> {
        TabReset.binding(Binding(get: { model.tab }, set: { if $0 != model.tab { Haptic.fire(.tick); SpeedMark.begin("tab \($0)") }; model.tab = $0 })) { t in
            // Back to the tab's own start: anything opened on it closes, and its page goes back to the top. Nothing is
            // rebuilt, so what was loaded, and the choices made on it, stay.
            if t == 1 { model.browsing = nil }
            // The search tab tapped again: the field takes the keyboard, as Apple's own apps do.
            if t == 6 { SendDraft.shared.wantsFocus = true; SendDraft.shared.focusRequest += 1 }
            resets[t, default: 0] += 1
        }
    }
    @ViewBuilder private func tabPage(_ t: Int) -> some View {
        switch t {
        case 3: Page(title: "Watch", tab: 3, accessory: AnyView(WatchFilterKey()), retaps: resets[3, default: 0]) { FilmsTab() }
        case 0: Page(title: "Remote", tab: 0, accessory: AnyView(RemoteHeaderKeys()), retaps: resets[0, default: 0]) { RemoteTab() }
        case 2: Page(title: "Music", tab: 2, retaps: resets[2, default: 0]) { MusicTab() }
        default: Page(title: "Search", tab: 6, retaps: resets[6, default: 0]) { SearchPage() }
        }
    }
    // The Playing tab's glyph, kept here only when it changes (PlayingGlyph below works it out), so a status reading
    // never redraws the whole tab view.
    @State private var playingSymbol = "play.circle"
    var body: some View {
        let _ = SwipeLog.mark("body root")
        PaneReader {
            // The system's own tabs, placed by iOS: down the side strip folded and open in landscape, a bar along the foot
            // open upright (HIG, iPhone Duo, "Vertical controls"; Richard, 2026-11-28: iOS conventions, as in the Mac Pro
            // app). A drag that starts on the bar and leaves it is no second tap (TabReset, TouchTrail), so it doesn't
            // throw Watch to its top.
            TabView(selection: tabBinding) {
                ForEach(Self.railItems) { it in
                    Tab(value: it.value) {
                        tabPage(it.value).environment(\.tabInFront, model.tab == it.value)
                    } label: { it.label }
                }
            }
            // Where iOS put its bars, for the gear: a bar item in the side strip, the lip's key open upright (Page, Lip).
            .readsSideStrip()
            // On the Remote the keyboard is never the app's to make room for, from the root down: the page under the
            // Remote kept taking its height (644 → 374 pt folded) and, mid-move, the Remote was drawn 50 to 80 pt off
            // its place (gate on 624cef2). Every other tab keeps the system's room for its fields.
            .ignoresSafeArea(model.tab == 0 ? .keyboard : [], edges: .bottom)
            .onChange(of: model.tab) { was, t in
                HandFeel.warm()
                #if os(iOS)
                HitchLog.shared.note("tab \(was)→\(t)")
                SpeedMark.end("tab \(t)")
                #endif
                UserDefaults.standard.set(t, forKey: "tab")
                // Opening Playing shows what's on now, not what was on at the last look.
                // The Remote the same: its poll wakes up to 5 s after he gets there, having slept by the tab before.
                if t == 2 || t == 0 { Task { await model.load() } }
                if t == 3 { WatchFresh.ask() }
            }
            // A poster lifted off a shelf, over everything, where his finger has it (Liftable).
            .overlay { HandOverlay() }
        }
        .background { Color.clear.ignoresSafeArea().onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { Hand.shared.screen = $0 } }
        // What follows the status lives in small views of its own, so only they redraw when it changes.
        .background { StatusFollower(playingSymbol: $playingSymbol) }
        // The Mac out of reach is the lip's to say ("Reconnecting…"); a pill here covered every page's title (tv-pass-1122).
        .onAppear { BackFinder.start(); followRequest(); poseForShots(); TabTour.run(UserDefaults.standard.string(forKey: "tourTabs").map { $0.split(separator: ",").compactMap { Int($0) } } ?? [3, 0, 6]) { SpeedMark.begin("tab \($0)"); model.tab = $0 } }
        // Stremio's home, where Continue watching comes from, is asked for at launch, so every page shows the same row.
        .task {
            await BrowseStore.shared(.stremio).loadHome()
            // Watch's films asked for at launch too (the data only, no views), so its first visit is filled (tv-pass-1122).
            await BrowseStore.discover(UserDefaults.standard.string(forKey: "watchKind") ?? "movie").load()
        }
        .onReceive(NotificationCenter.default.publisher(for: FlickRequest.airPlay)) { _ in followRequest() }
    }
    // Control Center and Siri can ask before this view exists, so the request waits in a flag.
    func followRequest() {
        if FlickRequest.wantsRemote { FlickRequest.wantsRemote = false; model.tab = 0 }
        if FlickRequest.wantsAirPlay { FlickRequest.wantsAirPlay = false; model.tab = 0 }
    }
}

extension View {
    // Dimmed and still in its place while the TV sleeps: a key that does nothing then never looks live.
    // On the turn's curve and frame by frame with the pad, the picture and the wall: a bare opacity cut four keys to dim while
    // the film still stood, and lit them before the rest came on (gate A on r31, 2).
    func sleepDim(_ on: Bool) -> some View {
        modifier(TurnOpacity(p: on ? 0.35 : 1)).settledAnimation(PictureTurn.curve, value: on, evenQuiet: true).keysStill(on).accessibilityHidden(on)
    }
    // The TV out of reach: dimmed as the cover comes over the picture, and lit as it goes, on the turn's curve. A bare opacity lit
    // the pad and the keys a frame, and once a third of a second, over a picture still black and saying the TV can't be reached.
    func outDim(_ out: Bool) -> some View {
        modifier(TurnOpacity(p: out ? RemoteTab.dim : 1)).settledAnimation(PictureTurn.curve, value: out, evenQuiet: true).keysOut(out)
    }
}

// Whether the tab a view is on is the one in front: what must stop when he leaves a tab (the TV's live picture, the
// AirPlay search, polling) follows this as well as its appearance.
// (tabInFront lives in TVTheme, beside SettledAnimation, which follows it too.)
// On screen: appeared, on the tab in front. Each on is matched by one off, as onAppear by onDisappear.
private struct OnScreen: ViewModifier {
    @Environment(\.tabInFront) private var front
    @State private var here = false
    let change: (Bool) -> Void
    func body(content: Content) -> some View {
        content
            .onAppear { here = true; if front { change(true) } }
            .onDisappear { here = false; if front { change(false) } }
            .onChange(of: front) { _, f in if here { change(f) } }
    }
}
extension View { func onScreen(_ change: @escaping (Bool) -> Void) -> some View { modifier(OnScreen(change: change)) } }

// Works out what the whole app follows from the status (the Playing tab's glyph, the picture behind every page) without
// RootView itself reading the status.
private struct StatusFollower: View {
    @Environment(TVModel.self) var model
    // An episode's picture can come from the show's lookup (model.ambienceArt reads it): followed here too, so the wall
    // takes the episode's picture when the Remote's picture does.
    @ObservedObject private var nextUp = NextUp.shared
    @Binding var playingSymbol: String
    // A TV for a film or show, a note for Mint, AirPlay for the phone's own sound.
    var symbol: String {
        // Not from the status kept from last time: it flipped to Mint's note on opening and back a second later (r34).
        if model.staleStatus { return playingSymbol }
        if model.otherAirPlay { return "airplayaudio" }
        if model.videoIsCurrent { return "play.tv" }
        if model.nowMusic?.playing == true { return "music.note" }
        return "play.circle"
    }
    var body: some View {
        Color.clear
            .onChange(of: symbol, initial: true) { _, s in if s != playingSymbol { playingSymbol = s } }
            // What's on has changed: where he is in what was on has too.
            .onChange(of: model.status.map(TVModel.faceKey)) { was, _ in if was != nil { WatchFresh.onChanged() } }
            .onChange(of: model.reachable) { _, back in if back { WatchFresh.back() } }
            // The one picture behind every page follows what's on.
            .task(id: model.ambienceArt) {
                await AmbienceStore.shared.show(model.ambienceArt)
                // A film's colour kept after its flick gives way once something else is what's on.
                if model.moodArt != nil, !(model.videoIsCurrent && model.status?.session?.pkg == "com.stremio.one") {
                    model.moodArt = nil; model.mood = nil
                }
            }
            // The build's proof that a turn's parts keep step however long the main thread is held ("-turnStall 900", the
            // films only): once, as the first reading's update is drawn and before its first frame, the main thread is held
            // that many ms, as the keyboard's warm-up held it in r32's kept-old-film-folded (gate A on r32, H2).
            .onChange(of: model.staleStatus) { _, stale in
                guard !stale, Self.turnStall > 0, !Self.stalled else { return }
                Self.stalled = true
                let ms = Self.turnStall
                DispatchQueue.main.async {
                    PicLog.note("probe: main thread held \(ms) ms over the first reading's turn")
                    Thread.sleep(forTimeInterval: Double(ms) / 1000)
                    PicLog.note("probe: main thread let go")
                }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
    }
    private static let turnStall = UserDefaults.standard.integer(forKey: "turnStall")
    @MainActor private static var stalled = false
}
// A short note, where no key and no tab is, and letting every touch through. It sat over the page's foot, on the transport
// folded and on the tab bar upright, across the very keys it was about (gate A on r31, 1). Its places:
// - on every tab but the Remote, in the lip, in its words' place (Lip);
// - on the Remote, the middle of the picture, clear of the name at its top and the bar at its foot;
// - on a page pushed over the Remote (Settings, all apps), which has neither, at the page's foot; over the episodes, at the
//   top right (RemoteCoveredNote);
// - searching folded with the keyboard up, when the lip has stepped aside, on the keyboard's top edge.
struct NoteBubble: View {
    static let curve = Animation.easeInOut(duration: 0.26)
    @Environment(TVModel.self) var model
    var on = true
    var body: some View {
        ZStack {
            if on, let t = model.toast {
                Text(t).font(.subheadline.weight(.semibold)).foregroundStyle(.white).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.85)
                    .padding(.horizontal, 18).padding(.vertical, 11)
                    // Dark enough to be read on any picture, not see-through glass.
                    .background(.black.opacity(0.78), in: Capsule()).overlay { Capsule().strokeBorder(.white.opacity(0.14)) }
                    .id(t).transition(.barTurn)
            }
        }
        .animation(Self.curve, value: model.toast)
        .allowsHitTesting(false)
        // Read out as it is said (TVModel.say).
        .accessibilityHidden(true)
    }
}
// The note over a page on the Remote's own stack, or over the episodes, where the picture it would sit on is covered.
// - Over a pushed page (Settings, Apps on the TV, TV settings, Connection): at the page's foot, in the middle, above
//   whatever the system keeps there (the tab bar open upright is outside the page's safe area). At the top right it began
//   beside "Settings" and dipped below the top of its letters, and a longer name ("Apps on the TV") would have run under
//   it (gate A on r32, M7); the foot of a pushed page has no key of the Remote's and no name.
// - Over the episodes, the top right as before: the transport can still be under the panel's foot. And over a pushed page
//   while one of its fields has the keyboard, which covers the foot (the Remote's tab ignores the keyboard's room).
private struct RemoteCoveredNote: View {
    @Environment(TVModel.self) private var model
    let pushed: Bool
    @ObservedObject private var panel = EpisodesPanel.shared
    var body: some View {
        let typing = model.typingIn != nil
        // Every page opened on the Remote has the lip, which says it.
        let lip = pushed
        ZStack {
            NoteBubble(on: pushed && !typing && !lip).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(.bottom, 12)
            NoteBubble(on: pushed ? typing && !lip : panel.open).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(.top, 4)
        }
        .padding(.horizontal, 20)
    }
}
// What a note is laid over steps out for as long as the note is up, off the note's own number: gone before it comes, back
// only once it has gone (NoteBubble's curve and halves; on a fade of its own it came back through the note's last words).
// Reads the note itself, so a note coming or going works out only this.
private struct UnderNote: ViewModifier {
    @Environment(TVModel.self) private var model
    func body(content: Content) -> some View {
        let up = model.toast != nil
        content.modifier(HalfFade(p: up ? 0 : 1)).animation(NoteBubble.curve, value: up)
    }
}

// What stands for a song, or any one thing, changed for the next in its place on the turn's curve: the old out over the first
// half, the new in over the second, as the words on the Remote's picture are.
// Words that change where they stand (a key's, a row's value, a step of a start): the old gone before the new come, never
// one printed through the other. A crossfade of the two (contentTransition(.opacity)) did that for a tenth of a second
// wherever it stood (gate A on r34, 6).
struct WordsInTurn<Words: View>: View {
    let text: String
    var alignment: Alignment = .leading
    @ViewBuilder let words: (String) -> Words
    var body: some View {
        ZStack(alignment: alignment) { words(text).id(text).transition(.barTurn) }.animation(PictureTurn.curve, value: text)
    }
}
struct TurnInPlace<Content: View>: View {
    let id: String
    var alignment: Alignment = .topLeading
    @ViewBuilder let content: () -> Content
    var body: some View {
        ZStack(alignment: alignment) { content().id(id).transition(.wordsTurn) }
            .settledAnimation(PictureTurn.curve, value: id, evenQuiet: true)
    }
}
// A song's cover, changed as the Remote's picture is (pictureSwap): in the update that brings the song, never by a load of its
// own. The model's turn has waited for it (TVModel.turnHolds).
struct TurnCover: View {
    let url: URL?
    let blank: Color
    var body: some View {
        ZStack {
            Art(url: url) { $0.resizable().scaledToFill() } placeholder: { blank }.id(url).transition(.pictureSwap)
        }
        .settledAnimation(PictureTurn.curve, value: url, evenQuiet: true)
    }
}

// The top of every page. The system's soft edge drew a frosted block behind the clock over scrolled rows, so it's off,
// and each scroll view fades its own top instead: the same fade edge to edge, side bar and panes alike.
private struct TopShade: ViewModifier {
    func body(content: Content) -> some View { content.scrollEdgeEffectHidden(true, for: .top) }
}
// The fade itself, from the very top of the display, so it reaches under the side bar and the clock too.
// `on` false: no fade, for a page at rest at its top, whose first heading would sit in it, grey (tv-pass-1122).
struct TopFade: ViewModifier {
    var on = true
    func body(content: Content) -> some View {
        content.mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(on ? 0 : 1), .black], startPoint: .top, endPoint: .bottom).frame(height: 24)
                    .animation(.easeOut(duration: 0.15), value: on)
                Color.black
            }
            .ignoresSafeArea()
        }
    }
}
extension View {
    func topShade() -> some View { modifier(TopShade()) }
    // On a page's own scroll view (or the group of them), never on a whole stack, whose bar would fade with it.
    func topFade() -> some View { modifier(TopFade()) }
}

// Each tab's frame: the art behind it, its title, and the gear.
struct Page<C: View>: View {
    @Environment(TVModel.self) var model
    @Environment(\.paneLayout) private var panes
    let title: String
    // Which tab this is, so only the one showing answers an ask to push a page.
    var tab = -1
    // One key beside the page's name (Watch's filter).
    var accessory: AnyView? = nil
    var alwaysInline = false
    // The system's bar shown over the page's own heading, for a toolbar item of its own; no title in it.
    var showsBar = false
    // Taps on this tab's button while it's already showing.
    var retaps = 0
    @ViewBuilder let content: () -> C
    @State private var path = NavigationPath()
    // Where Settings sits on this stack, while it's open: the gear tapped on Settings, or on a page under it, pushed a second
    // Settings over the first (audit of 5b7b503).
    @State private var settingsAt: Int?
    func push(_ v: any Hashable) {
        if let r = v as? SettingsRoute, r == .root {
            guard settingsAt == nil else { return }
            settingsAt = path.count + (heldPushes?.count ?? 0)
            SpeedMark.begin("settings")
        } else {
            // A page pushed straight over Settings (a launch's TV settings): Settings isn't seen until Back, so it isn't timed.
            SpeedMark.cancel("settings")
        }
        appendLifting(v)
    }
    // Open upright, a tab under the lip has no system bar on its own page, and every page pushed on it has one (its Back).
    // Shown by the push itself, the bar came in through UIKit's moving bar: 10 pt higher than where it rests for the whole
    // push, the page under it with it, then dropped into place as the push ended, 0.5 s after it began (gate A on r9, C:
    // the title page's top safe area 68 -> 58 -> 68 on every upright open; folded and open flat, where the tab's own page
    // already shows the bar for its gear, one steady value). So the bar is put up, empty, on the tab's own page two frames
    // before the first push, stays up while a page is pushed, and goes once the last page has come off: the push never
    // changes whether the bar is shown. The tab's own page is laid out from the stack's top whether the bar is up or not
    // (liftsBar below), so the empty bar moves nothing on it.
    var liftsBar: Bool { !stripSide && tab != 0 && !barShown }
    // Pushes made while the bar is going up wait behind the first, and all go on in the order they were asked: a second push
    // in those two frames went on at once, ahead of the first, so Settings opened over the page asked for under it (gate A
    // on r10, J: upright, status, connection, TV settings and apps on the TV all showed Settings on top).
    func appendLifting(_ v: any Hashable) {
        if heldPushes != nil { heldPushes?.append(v); return }
        // The Remote: its lip goes up two frames before the first push, so the page arrives under it with Back where it
        // stays, and the push itself changes nothing (remoteLip).
        if tab == 0 {
            guard path.isEmpty, !remoteLip else { path.append(v); return }
            remoteLip = true
            heldPushes = [v]
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 34_000_000)
                let all = heldPushes ?? []
                heldPushes = nil
                for x in all { path.append(x) }
            }
            return
        }
        guard liftsBar, path.isEmpty, !barForPush else { path.append(v); return }
        barForPush = true
        heldPushes = [v]
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 34_000_000)
            let all = heldPushes ?? []
            heldPushes = nil
            for x in all { path.append(x) }
        }
    }
    @State private var heldPushes: [any Hashable]?
    // One for the lip and the pages alike: equal however often it's made again (PagePush.stack).
    var pagePush: PagePush { PagePush(push: { push($0) }, pop: { if !path.isEmpty { path.removeLast() } }, stack: tab) }
    @State private var top = 0
    // Whether a page is pushed over the tab's own: set from PathWatch, so Page redraws only as the first page goes on and the
    // last comes off, never on every push (reading `path` here redrew the whole tab at every move).
    @State private var pushed = false
    // The system's bar up on the tab's own page around a push (appendLifting).
    @State private var barForPush = false
    // The Remote has no lip of its own (Richard, 2026-11-29), and every page opened on it has one, above its Back, as on
    // every other tab: the same title page had Back above the lip from the Remote and under it from Watch (r37; the judge's
    // main reason to hold). Up while a page is pushed. The Remote under it, and a page on its way off, keep the room they
    // had (KeepsRoom), so only the lip and the bar change as it comes and goes.
    @State private var remoteLip = false
    @State private var scrolled = PageScrollY()
    // With the bar shown (Status' gear), the room it takes above the heading where iOS puts its items in the side strip
    // (folded, open flat): taken back, so the heading sits where every other tab's does (gate of 96f5f42: 15 pt lower).
    // Open upright the bar is the top bar the clock already keeps clear, and costs nothing. Measured on the gate's shots:
    // 43 px at 3x (Status' words at 114 px against 71 px). Every attempt to measure it live (insets, an empty stack, the
    // heading's own frame) missed by 9 pt or more by posture, or chased its own move (gates of b01454f to bc5d7cd).
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize
    // The tabs down the side strip (folded, open flat, folded on its side): Settings is the system's bar item there, at
    // the strip's top under the clock, as the Mac Pro app's gear (HIG, iPhone Duo: actions under the status area). Open
    // upright the lip is the page's top bar and keeps the gear at its right end.
    @Environment(\.tabsSide) private var stripSide
    // The Remote has no lip (Richard, 2026-11-29): its gear is the system's bar item in every posture.
    var gearInBar: Bool { stripSide || tab == 0 }
    var barShown: Bool { showsBar || gearInBar }
    var barRoom: CGFloat { barShown && !(hSize == .regular && !panes) ? 43.0 / 3 : 0 }
    // Searching folded with the keyboard up: the lip and the page's name step aside for the results.
    var searchTyping: Bool { tab == 6 && hSize == .compact && model.typingIn != nil }
    // Where Search's page begins on the screen, as last laid out with the lip and name up and with them aside.
    @State private var restTop: CGFloat?
    @State private var typingTop: CGFloat?
    var body: some View {
        // The lip: the TV, along the top of this tab and of every page opened on it. Above the stack, not in it, so a push
        // moves under it and it never redraws; the stack's own bar (Back) sits beneath it, clear of the status area.
        VStack(spacing: 0) {
        // Not on the Remote (Richard, 2026-11-29: "no top strip" there): its picture says what's on, with one pause, and
        // the height goes to the picture and the pad. On every other tab it stays.
        // Searching folded with the keyboard up, the lip steps aside with the name, so the results have the room (12-16
        // designer review: the top result and one row were all that showed); it comes back with the keyboard.
        if tab != 0 {
            Lip(tab: tab, aside: searchTyping).environment(\.pagePush, pagePush)
                .modifier(StepAside(on: searchTyping))
        } else {
            // Over a page opened from the Remote: where a thrown card goes, what became of it, and the way on when it failed,
            // as on every other tab's pages. A tap on it goes back to the Remote.
            Group { if remoteLip { Lip(tab: 0, page: true).environment(\.pagePush, pagePush).transition(.opacity) } }
                .animation(.easeOut(duration: 0.15), value: remoteLip)
        }
            // Its right end in line with the page's under it, the rail's column clear from top to foot.
            
        // The art and the edge setting sit on the stack, not the page. The fade itself is on each scroll view (backToTop).
        NavigationStack(path: $path) {
            content()
                // Searching folded, the field and its list go up into the lip's and the name's room as one piece, and come
                // down as one (RiseAsOne): the page's own layout changes at once, and the whole page is moved from where it
                // was to where it now is.
                .transaction(value: searchTyping) { $0.animation = nil }
                // Nor by the keyboard's own animation, whichever update the new layout comes in: iOS hands the page its new
                // room a moment after the lip and the name have given theirs up, and in that update the field slid to its
                // new place by itself while the page was already drawn back for the whole move. It stood 60 pt low, on the
                // list's first heading (gate A on r34, 4: search-typing-folded 14.627-14.80 s).
                .transaction { if tab == 6, KeyboardMove.on { $0.animation = nil } }
                .modifier(RiseAsOne(p: searchTyping ? 1 : 0, up: searchTyping ? 1 : 0, from: tab == 6 ? (searchTyping ? restTop : typingTop) : nil))
                .animation(.easeOut(duration: 0.25), value: searchTyping)
                // Where the page's top is laid out on the screen in each state, for the other state's move to start from.
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { y in
                    guard tab == 6 else { return }
                    if searchTyping { if typingTop.map({ abs($0 - y) > 0.5 }) ?? true { typingTop = y } }
                    else if restTop.map({ abs($0 - y) > 0.5 }) ?? true { restTop = y }
                }
                // Search too: the keyboard takes no room from the page (its lists keep clear of it by their own margin,
                // SearchKeys). The page made shorter as the keyboard came, inside the keyboard's own animation, the
                // field was drawn up to half the keyboard's height low and eased back on the keyboard's curve while
                // the list stood still (stab films: search-typing folded 11.868-12.04 s, flat 15.068-15.25 s).
                .ignoresSafeArea(tab == 0 || tab == 6 ? .keyboard : [], edges: .bottom)
                .underFlick(warms: alwaysInline)
                // Not the Remote: nothing on it scrolls under the bar, and its last row stands just above it, so the fade took
                // the foot of the lit play key (gate A on r34, open 2).
                .modifier(TabBarFade(on: tab != 0))
                .environment(\.backToTop, top)
                .environment(\.pageScroll, alwaysInline ? nil : scrolled)
                // The page's name, large, drawn by the page and going up with what scrolls under it, so the two never sit
                // on each other. The system's large title stayed put on the Watch tab while the rows ran up under it,
                // "Watch" printed over "Continue watching" (Richard, 2026-11-07: "look at how the watch header interacts
                // with the other text"): it can only follow a scroll view it finds at the page's root, and the pages'
                // own layouts (two panes, overlays) hid it.
                .safeAreaInset(edge: .top, spacing: 0) {
                    // Searching folded with the keyboard up, the name steps aside so the results have the room (one result
                    // showed under "Search" and the field: the 2026-11-29 audit of TV 328). It comes back with the keyboard.
                    // Not the Remote's: its name stays put while typing, so nothing above the picture moves (gate on 772bdd7:
                    // the name coming back drew over the picture as a ghost, a cut rather than a move).
                    // The Remote's name is small (one big picture and a big pad, Richard 2026-11-29; its 66 pt heading cost
                    // the pad, gate on a3b1645): a line with its keys in the side-strip postures, and open upright nothing in
                    // the page at all, the keys sitting in the system's top bar beside the gear.
                    if tab == 0 {
                        if stripSide { CompactHeading(title: title, accessory: accessory) }
                    } else if !alwaysInline {
                        MovingTitle(title: title, scrolled: scrolled, accessory: accessory, aside: searchTyping)
                            .modifier(StepAside(on: searchTyping))
                            .transition(.opacity)
                    }
                }
                // The Remote keeps its room while its lip is up over a page opened on it.
                .modifier(KeepsRoom(on: tab == 0, free: !remoteLip))
                
                // Status' page, heading and all, moved up by the bar's room as one: a move, not a new layout, so nothing
                // under it measures itself again; its foot reaches down as far.
                // Open upright under the lip: from the stack's top with or without the bar (appendLifting), so the empty bar
                // put up for a push moves nothing on the tab's own page.
                .ignoresSafeArea(.container, edges: liftsBar ? .top : [])
                .padding(.bottom, -barRoom)
                .offset(y: -barRoom)
                .toolbar(barShown ? .automatic : barForPush ? .visible : .hidden, for: .navigationBar)
                .toolbar {
                    if tab == 0 && !stripSide && !remoteLip, let accessory {
                        // Open upright the Remote's keys (episodes, speaker, apps, power) ride in the top bar, as drawn,
                        // without the bar's own glass behind them.
                        // Rebuilt when the speaker is known: in the system's top bar the key didn't follow the store and its
                        // place stayed empty (gate B on r2, every upright Remote shot).
                        ToolbarItem(placement: .topBarTrailing) { accessory.id(SpeakerStore.shared.available.map { $0 ? 1 : 2 } ?? 0) }
                            .sharedBackgroundVisibility(.hidden)
                    }
                    // Only while the tab's own page is the top one. The pushed page has its system Back there, and the bar in the
                    // side strip went on drawing this gear over the pushed page until the next redraw of the tab (the first
                    // reading, 1.8 s later): folded, a title page had no Back for 1.8 s, then the gear swapped for it in front
                    // of him (gate A on r8, H, osf 11.735-13.528 s). Changing the root's items as the push starts makes the
                    // bar take the pushed page's at once.
                    if gearInBar && !pushed && !remoteLip {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { model.tick(); push(SettingsRoute.root) } label: { Label("Settings", systemImage: "gearshape") }
                                // Plain, as the lip's gear is: the app's cyan read as a selected tab beside the strip's tabs
                                // (the 2026-11-29 audit of TV 328).
                                .tint(.primary)
                                .accessibilityIdentifier("gear")
                        }
                    }
                }
                // Lets the page push a page of its own when asked from elsewhere (Settings, from a link or tab 9).
                .environment(\.pagePush, pagePush)
                .navigationDestination(for: RowRoute.self) { $0.page.underFlick(barHidden: true).keepsRoomUnderRemoteLip() }
                // A title's page: its poster a card for his hand. Pushed here, so Back is the system's and returns to this
                // tab exactly as he left it.
                .navigationDestination(for: TitleRoute.self) { r in
                    if let t = TitleRoutes.target(r) {
                        #if os(iOS)
                        TitlePage(target: t)
                            // Opened from the Remote, the lip is the tab's, above the stack and this page's Back (remoteLip).
                            .keepsRoomUnderRemoteLip()
                            .holdsWhileMoving("title")
                            .containerBackground(for: .navigation) { TitleGround(art: t.item.art) }
                        #else
                        TitlePage(target: t).holdsWhileMoving("title")
                        #endif
                    }
                }
                .modifier(SettingsPages(tab: tab))
                .environment(\.pagePush, pagePush)
                .environment(\.remoteLip, tab == 0 ? remoteLip : nil)
                .containerBackground(.clear, for: .navigation)
                .toolbarBackground(.hidden, for: .navigationBar)
                .navigationTitle(title)
                // The page draws its own name (MovingTitle); with the bar shown for the gear, the bar draws none.
                .toolbar(removing: .title)
                // Large open as well as folded, so every page's name leads the headings under it, as in the Mac Pro app
                // (Richard, 2026-11-05). Only the Remote, which has no headings and no room to spare, keeps it in the bar.
                // Inline always: the system's title is removed and every page draws its own name (MovingTitle), so .large drew
                // nothing, but a pushed page (inline) came off a large-title bar. Open upright the title page's bar and
                // everything under it dropped 10 pt about 0.5 s after the push (gate A on r8, C: Back 444 -> 474 px in
                // tv-open-show-upright 12.155 -> 12.198 s, the lip and the stack's top unmoved), the bar settling late.
                .navigationBarTitleDisplayMode(.inline)
        }
        }
        // The stack's own frame takes the lip's room at once (RiseAsOne moves what is in it).
        .transaction(value: searchTyping) { $0.animation = nil }
        // For every page on the stack, pushed ones too.
        .environment(\.remoteLip, tab == 0 ? remoteLip : nil)
        .task { await ShotPages.open(tab: tab, model: model) { push($0) } }
        // A note where this page has neither the lip nor the Remote's picture to say it (NoteBubble).
        .overlay { if tab == 0 { RemoteCoveredNote(pushed: pushed) } }
        .overlay(alignment: .bottom) { if tab == 6 { NoteBubble(on: hSize == .compact && model.typingIn != nil).padding(.bottom, 8 + SearchKeys.shared.height) } }
        // The Remote's whole tab ignores the keyboard, not just the Remote under its name: the Remote moved 44 to 61 pt for
        // a frame as the keyboard came (gate on c6da256), so something above it took the keyboard's room.
        .ignoresSafeArea(tab == 0 || tab == 6 ? .keyboard : [], edges: .bottom)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { r in if tab == 0 { TypingLog.note("page at \(Int(r.minY)) \(Int(r.width))x\(Int(r.height))") } }
        .onChange(of: model.titleAsks) { _, _ in
            guard model.tab == tab, let t = model.titleAsk else { return }
            model.titleAsk = nil
            appendLifting(TitleRoutes.add(t, model: model))
        }
        // The lip and the name stepping aside for Search's keyboard (and back) move as one, on one curve (pre-gate on r1:
        // two steps, the field over a header for a frame, then a 47 pt jump).
        .animation(.easeOut(duration: 0.25), value: tab == 6 && hSize == .compact && model.typingIn != nil)
        .topShade()
        .background { PageGround(tab: tab, pushed: pushed) }
        // Over the art too, so the strip round the bars beside or under a flick's page is black like the page's own foot,
        // never a lighter band of the tab's art (open upright, under the tab bar).
        .modifier(UnderFlickGround(warms: alwaysInline))
        // A list opened from the tab closes first; once on the tab's own page, it goes to the top.
        .onChange(of: retaps) { _, _ in if path.isEmpty { top += 1 } else { path = NavigationPath() } }
        // A page opened from a search leaves the keyboard behind.
        .background {
            PathWatch(path: $path) { was, now in
                if pushed != (now > 0) { pushed = now > 0 }
                // The Remote's lip, for a page pushed some other way, and down again as the last page starts to come off.
                if tab == 0, remoteLip != (now > 0) { remoteLip = now > 0 }
                // Pushed some other way (a link by value): the bar stays up from here. The last page off: the bar goes once
                // its move has ended, so the pop doesn't change it either.
                if now > 0, liftsBar, !barForPush { barForPush = true }
                if now == 0, barForPush {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 700_000_000)
                        if path.isEmpty { barForPush = false }
                    }
                }
                if let at = settingsAt, now <= at { settingsAt = nil }
                Keyboard.dismiss()
                PageMoves.count += 1
                #if os(iOS)
                HitchLog.shared.note("\(title) \(now > was ? "push" : "pop") \(was)→\(now)")
                #endif
            }
        }
    }
}

// Whether the Remote's lip is up, for the pages on its stack; nil on every other tab, whose lip is always there.
private struct RemoteLipKey: EnvironmentKey { static let defaultValue: Bool? = nil }
extension EnvironmentValues { var remoteLip: Bool? { get { self[RemoteLipKey.self] } set { self[RemoteLipKey.self] = newValue } } }
// A page that keeps the room it had while the stack's top moves under it. The Remote's lip takes its room from the top of
// the stack as a page is opened, and gives it back as the last one comes off: the Remote under the page, and the page on
// its way off, would be laid out again in other room while he looks at them (a pop "that resizes, re-splits or snaps
// anything", Richard, 11-10). While it is not free the page stays the height it last had, its foot where the room's foot
// is, which doesn't move; so it is drawn exactly where it was.
struct KeepsRoom: ViewModifier {
    let on: Bool
    let free: Bool
    @State private var kept: CGSize?
    func body(content: Content) -> some View {
        if on {
            GeometryReader { g in
                // Only by a lip's and a bar's worth, and only at the width it was kept at: after a fold or a turn it is laid
                // out afresh.
                let held = free ? nil : kept.flatMap { abs($0.width - g.size.width) < 1 && abs($0.height - g.size.height) < 240 ? $0.height : nil }
                content.frame(width: g.size.width, height: held ?? g.size.height)
                    .frame(width: g.size.width, height: g.size.height, alignment: .bottom)
                    .onChange(of: g.size, initial: true) { _, s in if free { kept = s } }
            }
        } else {
            content
        }
    }
}
private struct KeepsRoomUnderRemoteLip: ViewModifier {
    @Environment(\.remoteLip) private var lip
    // A pushed page is free while the lip is up, and held from the moment it goes.
    func body(content: Content) -> some View { content.modifier(KeepsRoom(on: lip != nil, free: lip ?? true)) }
}
extension View { func keepsRoomUnderRemoteLip() -> some View { modifier(KeepsRoomUnderRemoteLip()) } }
// Each push and pop, followed from a view of its own. Read in Page's body, the path worked the whole tab out again at the
// start of every push and pop: Watch and every card on it, under Settings, for about 300 ms as Back was tapped (gate on
// polish-1127), and through Settings' first push.
private struct PathWatch: View {
    @Binding var path: NavigationPath
    let moved: (Int, Int) -> Void
    var body: some View {
        Color.clear.allowsHitTesting(false).accessibilityHidden(true)
            .onChange(of: path) { was, now in moved(was.count, now.count) }
    }
}
// The art behind a tab's stack, and a title page's own picture over it while one is open. Its own view, so a title page
// coming and going redraws this and not the tab.
private struct PageGround: View {
    @Environment(TVModel.self) private var model
    let tab: Int
    // Whether a page is on the tab's own: the last one leaving takes its ground along as it goes. Held until it had gone, the
    // tab came back over the page's dark wall for a quarter of a second (gate A on r33: next-back-folded 22.533-22.778 s).
    let pushed: Bool
    var body: some View {
        let art = pushed ? model.titleGrounds.last(where: { $0.tab == tab })?.art : nil
        ZStack {
            Ambience()
            // A title page open: behind the lip, the page's own plain top colour (TitleGround.base), so lip and page are one ground.
            // The same wash the page's own ground draws, at the same screen rows, so the lip and the page are one ground with
            // no strip or step where the stack begins (gate A on r8, F).
            if let art { TitleGround(art: art).transition(.opacity) }
        }
        .animation(.easeInOut(duration: 0.3), value: art)
    }
}

// Every push and pop on any tab's stack, counted: a throw waiting on its list, or the Remote's unseen build, that sees it
// change since it began knows he has moved on, and lets go.
@MainActor enum PageMoves { static var count = 0 }

// How far a tab's page has scrolled, from whichever of its scroll views moved last.
@Observable final class PageScrollY { var y: CGFloat = 0 }
// For a page that isn't a Page (Settings' lists): its scrolling read into the title's measure, as BackToTop does.
private struct FollowsScroll: ViewModifier {
    let scrolled: PageScrollY
    func body(content: Content) -> some View {
        content.onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
            if abs(scrolled.y - y) > 0.25 { scrolled.y = y }
        }
    }
}
private struct PageScrollKey: EnvironmentKey { static let defaultValue: PageScrollY? = nil }
extension EnvironmentValues { var pageScroll: PageScrollY? { get { self[PageScrollKey.self] } set { self[PageScrollKey.self] = newValue } } }
// A tab's large title, moving up exactly as far as the page under it has scrolled and fading as it goes, as if it were
// the page's first line. Only this redraws as the page scrolls.
// The Remote's name in the side-strip postures: a line, its keys at the end, 50 pt in all (the large name took 66).
private struct CompactHeading: View {
    let title: String
    var accessory: AnyView? = nil
    @Environment(\.paneLayout) private var panes
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title).font(.system(size: 22, weight: .bold)).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let accessory { accessory }
        }
        .frame(minHeight: 44)
        .padding(.leading, panes ? 34 : 20).padding(.trailing, 20).padding(.top, 4).padding(.bottom, 2)
    }
}
private struct MovingTitle: View {
    let title: String
    let scrolled: PageScrollY
    var accessory: AnyView? = nil
    // Out of sight above the page (StepAside): what the display keeps clear is not measured from up there.
    var aside = false
    // What the display already keeps clear above the page: the clock's row open upright; nothing folded or open flat,
    // where the clock is on the side and the name sat 13 pt from the glass (Richard, 2026-11-09, Playing folded: "too
    // close to top edge"). It takes the same air from the top as from the side then, 22 pt to its cap, every tab alike.
    @State private var above: CGFloat = 0
    // Open flat the left pane's content has the display's bare edge 14 pt more air (FoldSplit's outer): the name lines up
    // with it, not 14 pt left of every card under it.
    @Environment(\.paneLayout) private var panes
    var body: some View {
        let y = max(0, scrolled.y)
        HStack(alignment: .center, spacing: 12) {
            PageHeading(title).allowsHitTesting(false)
            if let accessory { accessory.allowsHitTesting(y < 20) }
        }
            .padding(.leading, panes ? 34 : 20).padding(.trailing, 20).padding(.top, max(4, 13 - above)).padding(.bottom, 8)
            .background { Color.clear.ignoresSafeArea(edges: .top).onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { if !aside { above = $0 } } }
            .offset(y: -y)
            .opacity(Double(max(0, 1 - y / 44)))
    }
}
// On each scrolling part of a page: it says when it's moving (ScrollMoving).
private struct SummonsBar: ViewModifier {
    func body(content: Content) -> some View { content.modifier(ScrollMoving()) }
}
// Every scrolling page says when it's moving (BackToTop and SummonsBar carry this): the TV's polled status waits while
// one is, so no row changes height under a page pulled past its end, which snaps the page back in one move instead of
// letting it spring (Richard, 2026-11-08: "it doesnt bounce back naturally its like a sudden move back", in all apps).
// Read from the page's geometry as well as its phase (ScrollWatch, Shared): a List reports no phase, and a page held
// past its end under a still finger stays held whatever the phase says, since a reading landing then is the snap itself.
struct ScrollMoving: ViewModifier {
    @State private var track = Track()
    @MainActor final class Track {
        let watch: ScrollWatch
        init() { let id = UUID(); watch = ScrollWatch("page") { ScrollHold.set(id, moving: $0) } }
    }
    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, g in track.watch.geometry(g) }
            .onScrollPhaseChange { _, phase in track.watch.phase(touching: phase != .idle) }
            .onDisappear { track.watch.stop() }
        #else
        content
        #endif
    }
}
// Which pages are moving right now. Only the polled status waits while any is, and for 4 s at most after it was last
// seen moving: his own presses, and every load they ask for, go straight through (TVModel). A page that has just gone
// idle keeps the hold half a second longer: on his phone the spring back from a pull still snapped (2026-11-09), and a
// reading landing on the phase's first idle moment, while the page is still settling, is the one way left for a row to
// change height under it. The 4 s count from the last motion, not the first: counted from the first, a few flicks down a
// long page and the pull after them used it up, and the reading landed under the pull (the Mac Pro app's CI f7bb947
// found the same there).
@MainActor
enum ScrollHold {
    private static var moving: Set<UUID> = []
    private static var since = Date.distantPast
    private static var settling: Task<Void, Never>?
    static var onRelease: (() -> Void)?
    static var holding: Bool { (!moving.isEmpty || settling != nil) && Date().timeIntervalSince(since) < 4 }
    // A tab left: whatever was moving on it moves no more under his finger, so nothing is held for it. The model puts a
    // held reading on screen itself, in the tab change (TVModel.tab), so the tab he arrives on already shows it.
    static func leave() { moving.removeAll(); settling?.cancel(); settling = nil }
    static func set(_ id: UUID, moving now: Bool) {
        let was = !moving.isEmpty || settling != nil
        if now { moving.insert(id); settling?.cancel(); settling = nil } else { moving.remove(id) }
        if now { since = Date() }
        if was && !now && moving.isEmpty && settling == nil {
            settling = Task {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled else { return }
                settling = nil
                onRelease?()
            }
        }
    }
}
// Search, folded, as its keyboard comes and goes. The lip and the page's name step aside so the results have the room, and
// the field and the list under it take that room. Left to the layout's own animation, the pieces went separately: the list
// (a scroll view, whose new size is applied at once) jumped the name's height in one frame and printed "Recent searches" and
// "Clear" on the field, which was still on its way up by an animation of its own; then both jumped the lip's height when the
// stack's frame caught up (gate A on r32, M3: search-typing-folded 14.597-14.98 s; field 102, 90, 72, 58, 33 pt against the
// list's 137, 92, 92, 92, 67).
// Here the layout changes at once and without animation (the lip and name gone, the stack and everything in it in their new
// places), and in the same update the whole page is drawn back where it was, then brought to rest on one curve, frame by
// frame: one number moves the field and the list, so neither can lead, and a main thread held by the keyboard's arrival
// holds both. How far back is read off the layout itself in that update (where the page is now, against where it was
// laid out in the other state), never added up from the lip's and the name's heights: the stack's own top inset changes
// when the lip leaves it the screen's top, and a sum that missed it would be a jump.
private struct RiseAsOne: ViewModifier, Animatable {
    // Moves to `up` on the page's curve; `up` itself changes at once (1 with the keyboard up, 0 without).
    var p: Double
    let up: Double
    // The page's top on the screen as it was laid out in the state it is leaving; nil when that isn't known (no move).
    let from: CGFloat?
    // The lip and the name: faded out over the first part of the way up, and in over the last part of the way down.
    var fades = false
    var animatableData: Double { get { p } set { p = newValue } }
    func body(content: Content) -> some View {
        let left = CGFloat(abs(up - p)), from = from
        content.visualEffect { c, proxy in
            guard let from, left > 0.001 else { return c.offset(y: 0) }
            let back = from - proxy.frame(in: .global).minY
            // A fold or a turn between the two states: the tops are another posture's, and nothing is moved.
            return c.offset(y: abs(back) < 200 ? back * left : 0)
        }
        .opacity(fades ? max(0, 1 - p * 2.2) : 1)
    }
}
// How far the keyboard stands over the foot of a page that gives it no room of its own (Search): the page's lists keep
// that much clear at their foot, and the note sits that much higher. Taken on the turn after iOS says it: iOS lays the
// window out inside the keyboard's own animation, and whatever changed in that turn moved on the keyboard's curve.
@MainActor @Observable final class SearchKeys {
    static let shared = SearchKeys()
    private(set) var height: CGFloat = 0
    // Known at once, before the page is told its height: the keyboard is up or on its way up, and when iOS last moved it.
    @ObservationIgnored private(set) var up = false
    @ObservationIgnored private(set) var movedAt: CFTimeInterval = 0
    // Up and still: nothing iOS does to it is going on.
    var standing: Bool { up && CACurrentMediaTime() - movedAt > 0.6 }
    @ObservationIgnored private var watching: [NSObjectProtocol] = []
    private init() {
        #if os(iOS)
        let nc = NotificationCenter.default
        watching.append(nc.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { n in
            let r = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
            MainActor.assumeIsolated { SearchKeys.shared.took(r) }
        })
        watching.append(nc.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { SearchKeys.shared.took(nil) }
        })
        #endif
    }
    private func took(_ r: CGRect?) {
        #if os(iOS)
        guard !KeyboardWarm.warming else { return }
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        let screen = window?.screen.bounds.height ?? UIScreen.main.bounds.height
        let h = CGFloat(KeyboardRule.room(top: r.map { Double($0.minY) }, height: Double(r?.height ?? 0), screen: Double(screen), foot: Double(window?.safeAreaInsets.bottom ?? 0)))
        up = h > 1; movedAt = CACurrentMediaTime()
        Task { @MainActor in if abs(self.height - h) > 0.5 { self.height = h; SwipeLog.note("keyboard room \(Int(h))") } }
        #endif
    }
}
// Search's keyboard on its way up or down: nothing in the page is moved by anything but the page's own move (RiseAsOne).
// From the tap on the field, before iOS says anything, until a moment after the keyboard has begun to move.
enum KeyboardMove {
    nonisolated(unsafe) private static var until = Date.distantPast
    static var on: Bool { Date() < until }
    // Counts the times the field took or gave up the keyboard: a wait begun for an earlier one stands down.
    nonisolated(unsafe) static var ask = 0
    static func began(for t: TimeInterval) { until = max(until, Date().addingTimeInterval(t)) }
}
// The lip and Search's name, out of the page's way while the keyboard is up: they give up their room at once, as the page
// takes it, and are carried up ahead of the field and off by the number that moves the field and the list, faded before
// anything could be drawn over anything. All four are one piece. They were taken off the page in the first frame, a transition of
// their own, while the page's move waited for the main thread the keyboard was holding: the lip and the name left a hole
// over a field that hadn't moved (gate A on r33: search-typing-folded 11.045 to 12.40 s). Now nothing changes until the
// page does.
private struct StepAside: ViewModifier {
    let on: Bool
    // Its top on the screen as laid out in each state, as the page keeps its own.
    @State private var rest: CGFloat?
    @State private var away: CGFloat?
    func body(content: Content) -> some View {
        content
            .transaction { if KeyboardMove.on { $0.animation = nil } }
            .modifier(RiseAsOne(p: on ? 1 : 0, up: on ? 1 : 0, from: on ? rest : away, fades: true))
            .animation(.easeOut(duration: 0.25), value: on)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { y in
                if on { if away.map({ abs($0 - y) > 0.5 }) ?? true { away = y } } else if rest.map({ abs($0 - y) > 0.5 }) ?? true { rest = y }
            }
            // At its own height while it hangs there: given none, the page's name was drawn at seven tenths of its size
            // from that frame until it had gone (stab films: search-typing folded 11.868 s on).
            .fixedSize(horizontal: false, vertical: on)
            // No height, and what is in it hangs above: the same foot, so it moves exactly as far as the page under it.
            .frame(height: on ? 0 : nil, alignment: .bottom)
            .transaction(value: on) { $0.animation = nil }
            .allowsHitTesting(!on).accessibilityHidden(on)
    }
}
struct PageHeading: View {
    let title: String
    init(_ t: String) { title = t }
    var body: some View {
        Text(title).font(.largeTitle.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 2).padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }
}
// An action in the page's toolbar: its glyph and its name, so the system can show either (HIG, toolbar items).
struct PageBarAction: View {
    @Environment(TVModel.self) var model
    let title: String, icon: String
    let action: () -> Void
    var body: some View {
        Button { model.tick(); action() } label: { Label(title, systemImage: icon) }
    }
}
private struct BarPage<Actions: View>: ViewModifier {
    let actions: () -> Actions
    func body(content: Content) -> some View {
        content
            // The system's own Back, laid out by iOS the Duo's way: at the top of the side strip folded and open in
            // landscape, in the top bar open in portrait, with the edge swipe (Apple's HIG for iPhone Duo, "Vertical
            // controls"). The page draws its own large heading, so the bar draws no title (each page names itself to
            // the system with toolbar(removing: .title), for Back's history menu). A page's own action (Open on TV)
            // is the system's toolbar item.
            .toolbar(.visible, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItemGroup(placement: .primaryAction) { actions() } }
    }
}
extension View {
    func summonsBar() -> some View { modifier(SummonsBar()) }
    // A page opened from a tab, with its bar. The page draws its own PageHeading at the top of what scrolls.
    func barPage<A: View>(@ViewBuilder actions: @escaping () -> A) -> some View { modifier(BarPage(actions: actions)) }
    func barPage() -> some View { modifier(BarPage(actions: { EmptyView() })) }
}

// Where the Mac is, and what it takes to reach it from away.
struct ConnectionView: View {
    @Environment(TVModel.self) var model
    @Environment(\.paneLayout) private var panes
    @State private var address = ""
    var body: some View {
        // Open flat, the page keeps to the left pane, never one card across the fold (gate 276, fifth pass).
        Group { if panes { FoldSplit { page } right: { Color.clear } } else { page } }
        // The wall behind the whole page, both panes, not only the one holding the card (sixth pass: the right half black).
        .background { Ambience(underLip: true) }
        // No title in the bar: the page draws its own large heading, and the system printed the title above it a second
        // time (c2db3e9's and bff5ee8's runs; emptied from outside, the page's own won). Back over this page reads "Back".
        .navigationTitle("Connection").toolbar(removing: .title).navigationBarTitleDisplayMode(.inline)
        .barPage()
        .onAppear { address = model.address }
    }
    var page: some View {
        // A glass section of the app's own, not a Form's one-row capsule (gate 276).
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                PageHeading("Connection")
                // One row, so its note is its second line rather than a footer under a lone capsule (the designer's cure
                // for one-row sections, 2026-11-11).
                GlassSection(header: "Mac Pro address") {
                    VStack(alignment: .leading, spacing: 3) {
                        TextField("Address", text: $address).autocorrectionDisabled().textInputAutocapitalization(.never).keyboardType(.URL)
                            .submitLabel(.done)
                            .onSubmit { model.address = address.trimmingCharacters(in: .whitespacesAndNewlines); model.start() }
                        Text("Works anywhere with Tailscale on, as long as the Mac is awake and can reach the TV.")
                            .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, GlassCard.inset).padding(.vertical, 12)
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .topShade().topFade()
        .summonsBar()
    }
}

// Type or paste anything: a link opens in the right app, words become a search right here.
struct SendBar: View {
    @Environment(TVModel.self) var model
    @ObservedObject private var draft = SendDraft.shared
    @FocusState private var focused: Bool
    static func isLink(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        return t.contains("://") || t.lowercased().hasPrefix("www.") || (!t.contains(" ") && t.contains(".") && t.contains("/"))
    }
    // On the Remote: the field opens the search where its results are, the Apps page, with the keyboard up. Typed into on
    // the Remote it searched nothing there, and the keyboard squeezed the pad and keys into half circles (Richard,
    // 2026-11-07: "lol when search for whatever").
    var opensSearch = false
    var link: Bool { Self.isLink(draft.text) }
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: link ? "paperplane" : "magnifyingglass").foregroundStyle(.secondary).padding(.leading, 14)
                .contentTransition(.symbolEffect(.replace))
            if opensSearch {
                Button { SearchStore.show(model) } label: {
                    // Always its own words: the last search's words belong to the Search tab, not to this page.
                    Text("Search, or send a link").foregroundStyle(.secondary)
                        .lineLimit(1).frame(maxWidth: .infinity, minHeight: 50, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Search, or send a link")
            } else {
            TextField("Search, or send a link", text: $draft.text, prompt: Text("Search, or send a link").foregroundStyle(TVLook.grey))
                .focused($focused).autocorrectionDisabled().submitLabel(link ? .send : .search)
                .hidesTabBar(while: focused, "send")
                // For the build's shots: whether the field took the keyboard, and when it let it go, in the mock's log,
                // so a search shot with no keyboard can be read (the field never focused, or lost it) rather than guessed.
                .onChange(of: focused) { _, on in
                    if UserDefaults.standard.string(forKey: "pose") != nil { Task { _ = await TVBridge.data(TVBridge.url("/api/tv/applied?what=focus&on=\(on ? 1 : 0)"), timeout: 3) } }
                }
                // Words are already being searched as they're typed, so Return only puts the keyboard away.
                .onSubmit { if link { submit() } else { focused = false } }
                // Asked for from the Remote's field (or a pose): the keyboard comes up once this page is on screen, whether
                // the page is built fresh for it or was built earlier and is only now shown. One task keyed on the request
                // does both; an `onChange` on the request was missed when the page sat built but hidden in its tab
                // (cb0319c's run: no focus at all from the Remote's field, open in portrait).
                .task(id: draft.focusRequest) {
                    guard draft.wantsFocus else { return }
                    // Asked for until the field has it, up to about four seconds, and the request is spent only then: if this
                    // field goes away first (the page rebuilt under the tab change), the next one carries on with it. Open in
                    // portrait the keyboard came up on some runs and not others (three of five missed, from the Remote's
                    // field to the Apps page), the same path his tap takes.
                    for _ in 0..<10 {
                        try? await Task.sleep(nanoseconds: 300_000_000)
                        if Task.isCancelled { return }
                        focused = true
                        try? await Task.sleep(nanoseconds: 120_000_000)
                        if focused { draft.wantsFocus = false; return }
                    }
                    draft.wantsFocus = false
                }
            }
            if draft.text.isEmpty || opensSearch {
                Button {
                    #if canImport(UIKit)
                    // A copied link goes to the TV; copied words are searched here, like typed ones.
                    if let s = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                        if Self.isLink(s) { model.send(s) } else if opensSearch { SearchStore.show(model, text: s) } else { draft.text = s }
                    } else if opensSearch { SearchStore.show(model) } else { focused = true }
                    #endif
                } label: { Image(systemName: "doc.on.clipboard").frame(width: 44, height: 44) }
                .buttonStyle(.plain).foregroundStyle(TVLook.accent).accessibilityLabel("Use what you copied")
            } else if link {
                Button(action: submit) { Image(systemName: "arrow.up.circle.fill").font(.title2).frame(width: 44, height: 44) }
                    .buttonStyle(.plain).foregroundStyle(TVLook.accent).accessibilityLabel("Send to the TV")
            } else {
                Button { draft.text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 44, height: 44) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .frame(height: 50)
        .glassEffect(.regular, in: Capsule())
        // The glyph at the front and the key at the end follow what's typed (search, a link, nothing): the front's symbol
        // replace only runs inside an animation, and the end's key popped from clipboard to x as the first letter went in.
        .animation(.easeOut(duration: 0.2), value: link)
        .animation(.easeOut(duration: 0.2), value: draft.text.isEmpty)
    }
    func submit() { if link { model.send(draft.text); draft.text = "" } }
}

// Under a heading whose rows are the ones kept from last time because the Mac can't be asked for fresh ones: when
// they were last seen, so old rows never pass for now (the rows themselves are dimmed).
struct KeptNote: View {
    let since: Date
    static let ago: RelativeDateTimeFormatter = { let f = RelativeDateTimeFormatter(); f.unitsStyle = .full; return f }()
    var body: some View {
        // Said afresh on each minute since then, so it's never left saying less than is true; under one it's "just now".
        TimelineView(.periodic(from: since, by: 60)) { ctx in
            Text(ctx.date.timeIntervalSince(since) < 60 ? "Last seen just now" : "Last seen " + Self.ago.localizedString(for: since, relativeTo: ctx.date))
                .font(.footnote.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 20)
        }
        .transition(.opacity)
    }
}
struct RowTitle: View {
    let title: String
    init(_ t: String) { title = t }
    var body: some View { Text(title).font(.title3.weight(.bold)).padding(.bottom, 8) }
}

// A row's heading: tap it to see everything in that row as one scrolling list.
struct RowHeader: View {
    @Environment(\.openRow) private var openRow
    @Environment(\.pagePush) private var pagePush
    let title: String
    let route: RowRoute
    var body: some View {
        Group {
            // On a page that was itself pushed by an item (an app's page), the row opens through that page (openRow);
            // elsewhere on the tab's own path, through the tab (Page.appendLifting puts the bar up first, open upright).
            if let openRow { Button { openRow(route) } label: { label } }
            else if pagePush.stack >= 0 { Button { pagePush.push(route) } label: { label } }
            else { NavigationLink(value: route) { label } }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("See all of \(title)")
    }
    var label: some View {
        HStack(spacing: 5) {
            Text(title).font(.title3.weight(.bold))
            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
        }
        .padding(.bottom, 8)
        .contentShape(Rectangle())
    }
}
private struct OpenRowKey: EnvironmentKey { static let defaultValue: ((RowRoute) -> Void)? = nil }
extension EnvironmentValues {
    var openRow: ((RowRoute) -> Void)? { get { self[OpenRowKey.self] } set { self[OpenRowKey.self] = newValue } }
}
// The same frame for every full list: the art behind it and the rows on top.
struct RowList<Content: View>: View {
    @Environment(TVModel.self) var model
    let title: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        List {
            PageHeading(title).listRowBackground(Color.clear).listRowSeparator(.hidden)
            content().listRowBackground(Color.clear)
        }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .summonsBar()
            .topShade().topFade()
            .background { Ambience(underLip: true) }
            .navigationTitle(title).toolbar(removing: .title).navigationBarTitleDisplayMode(.inline)
            .barPage()
    }
}

// MARK: - Remote
struct MirrorView: View {
    @Environment(TVModel.self) var model
    @ObservedObject var store: MirrorStore
    // The show on, for an episode the Mac sends no picture for: its still or poster comes from the show's own lookup.
    @ObservedObject private var nextUp = NextUp.shared
    // Where it always has its place, it carries its own way to hide it, and the bar has no second one.
    var closable = false
    // A playing film is black on any capture of the screen, so its poster stands in, sat on a blurred copy of itself.
    // So does one just flicked, until the TV says it's playing.
    var film: URL? {
        // A throw has its own picture here from the moment it is in hand, under the start's: what is uncovered when it plays is
        // the same picture, and never what was on before it.
        if let st = model.starting, !st.failed, let u = URL(string: model.startArt(st)), st.played ? model.beforeNamed : ImageStore.shared.ready(u) { return u }
        // Mint's song: its cover, sharp on its blur, never the dark box the capture of Mint's screen often was (audit of
        // 5b7b503).
        // Opening, before a fresh reading: the song the kept reading had on (keptSongOn, the terms its name and keys stand
        // on), rather than an empty box and then the TV's glyph for seconds (pre-gate on r1, tour 11.6-14.6 s).
        if model.musicIsCurrent || model.keptSongOn, let m = model.nowMusic, !m.art.isEmpty { return URL(string: m.art) }
        // Opening, before the first fresh reading, the picture is the kept reading's own, worked out from it exactly as a
        // fresh reading's is below, so the picture, its words and the keys are all one reading's. The last picture drawn
        // (keptKey) was taken as the picture whatever the kept reading said: a song's cover with no name over the home
        // screen's row, which the first reading then turned in two steps (gate A on r22, A: folded 7.05-7.557 s, upright
        // 11.44-14.1 s). The kept reading's picture is decoded from its disk copy before the first frame (TVModel.init), so
        // it is still drawn from the first frame (gate A on r7).
        guard model.mirrorLive else { return nil }
        // Including the status kept from last time, on opening, so the first frame is the poster it'll stay, not the last
        // still of the screen swapped for the poster a moment later (r17).
        // Playing or paused: a paused film is as black on a capture as a playing one, and swapping to the capture on pause
        // (and back on play) made the picture jump with every press (r18).
        if model.videoIsCurrent, let s = model.status?.session {
            if let p = model.remoteArt(s) { return URL(string: p) }
            // A Stremio episode the Mac found no poster for: the episode's own still, else the show's poster, as one
            // picture in the same frame and fade as a film's poster (gate A on r7: an empty purple box for 1.6 s, the TV
            // glyph, then the still, each its own view).
            if s.pkg == "com.stremio.one", let u = Self.showPicture(s, nextUp.series) { return URL(string: u) }
        }
        return model.standInNow.flatMap(URL.init(string:))
    }
    // An episode's picture: its still when the show's episodes are known, else the show's poster; kept by the show and
    // episode as the TV names them, so the next time the same episode is on (the next launch, or the Remote coming back
    // to it) it's known from the first reading, before the show is looked up again.
    static func showKey(_ s: TVStatus.Session) -> String { "remote.show." + s.showName + "|" + (s.seasonEpisode.map { "\($0.season).\($0.episode)" } ?? "") }
    // `wide`: only an episode's own still, never its show's poster.
    static func showPicture(_ s: TVStatus.Session, _ series: NextUp.Series?, wide: Bool = false) -> String? {
        let key = showKey(s) + (wide ? "|still" : "")
        if let series, series.title.isEmpty == false, s.isShow(series.title) || TVStatus.Session.sameName(s.showName, series.title) {
            // By the reading's own number: the looked-up show can still be on the episode before for a moment, and that one's
            // still was then drawn, and kept, as this one's.
            let still = NextUp.cached(series.imdb)?.episodes.first(where: { e in s.seasonEpisode.map { n in EpisodeRule.number(e.id).map { $0 == (n.season, n.episode) } ?? false } ?? (e.id == series.current) })?.thumb
            let pic = still.flatMap { $0.isEmpty ? nil : $0 } ?? (series.art.isEmpty || wide ? nil : series.art)
            if let pic {
                if UserDefaults.standard.string(forKey: key) != pic { UserDefaults.standard.set(pic, forKey: key) }
                return pic
            }
        }
        return UserDefaults.standard.string(forKey: key)
    }
    static let keptKey = "remote.lastPicture"
    // The picture drawn, which only moves on to a new one once it's loaded, then fades in over what was there: the
    // flicked poster gives way to the TV's own without a frame of empty glass between. Unset until first drawn.
    @State private var drawn: URL??
    // The black over the picture has finished coming in: only then may what is under it change.
    @State private var blackWhole = false
    private static let blackTurn: UInt64 = 600_000_000
    // Which of the pictures below is up, apart from the poster itself (that's `film`).
    var look: Int {
        if !model.mirrorLive { return 0 }
        if let s = model.starting, !s.played { return 1 }
        return model.filmOnScreen ? 2 : 3
    }
    // A Stremio episode whose show is still being looked up: its picture is a moment away.
    var lookingUp: Bool {
        guard model.videoIsCurrent, let s = model.status?.session, s.pkg == "com.stremio.one", s.seasonEpisode != nil else { return false }
        return nextUp.series == nil
    }
    var body: some View {
        // A new picture already in hand (the model's turn waited for it) is drawn in the frame its reading lands, with the
        // words, times and keys of that reading, rather than a frame or more later from the task below.
        let next = self.film
        // The model's turn ran out of time before this picture came: the reading has landed whole (words, times, keys,
        // wall), so the picture changes with it too, to the title on the app's purple, and the poster fades in over that
        // when it comes. Holding the old picture there drew the film's times and greyed next key under the last show's words
        // on its art (gate A on r10, A: upright 41.633 s, folded 31.115 s).
        let bare = next != nil && next == model.turnBare && drawn != .some(next)
        // Going to the TV's own screen (home after a film): in the frame its reading lands, as the wall, the words and the
        // transport do. Held at the last poster until the task below caught up, the picture turned a frame or two after
        // everything else (gate A on r14, A: film to home, folded 32.507 -> 32.580 s). The model's turn has waited for the
        // live screen's first frame. Only while the show on is looked up does the last picture stay (see the task).
        let toScreen = next == nil && !lookingUp
        // Going black (asleep, off, another input): what was drawn stays until the black over it is whole, so a film goes
        // straight to black, never by way of the TV's home screen (gate A on r31, 2).
        let goingBlack = model.pictureBlack && !blackWhole
        let film = goingBlack ? (drawn ?? next) : bare || toScreen ? nil : next.flatMap { ImageStore.shared.ready($0) ? $0 : nil } ?? (drawn ?? next)
        // What the picture is drawn from, for the build's logs (gate brief r12, A: the folded cold open's cut had no trace).
        let source: String = {
            func name(_ u: URL?) -> String { u.map { $0.lastPathComponent.isEmpty ? $0.absoluteString : $0.lastPathComponent } ?? "none" }
            if bare { return "plain ground (turn ran out) for " + name(next) }
            if let film { return (model.staleStatus ? "kept " : film == next ? "fresh " : "held ") + name(film) + (film != next ? ", waiting for " + name(next) : "") }
            if let s = model.starting, !s.played { return "starting" }
            if model.mirrorLive && model.filmOnScreen && next == nil && !lookingUp { return "no poster" }
            return model.mirrorLive ? "screen" : "off"
        }()
        ZStack {
            Color.black.opacity(0.35).zIndex(-2)
            if bare && !goingBlack {
                // The plain ground, with nothing written on it: the name stands at its top left already, and written again in
                // the middle it was a stand-in card that came and went before the cover (gate A on r33: song-end-folded
                // 12.263-12.735 s).
                Color.black.opacity(0.25).transition(.pictureSwap)
            } else if let film {
                PosterOnBlur(url: film)
                // The kept picture at full strength from the first frame, unless the kept reading is truly old (gate A on r8,
                // note: dimmed 2.9 s, then brightened at once with the transport row).
                // Moved frame by frame with the rest of the face (TurnOpacity), so an old kept face brightens with its keys.
                .modifier(TurnOpacity(p: model.keptOld ? 0.6 : 1))
                .id(film)
                .transition(.pictureSwap)
            } else if let s = model.starting, !s.played {
                // While a flicked film starts, never the TV's own picture under its poster: a launcher still read through
                // PosterOnBlur's first frames (r26). The start's own picture (StartingPicture) is opaque over this.
                Color.black.opacity(0.25).transition(.pictureSwap)
            } else if model.mirrorLive && model.filmOnScreen && self.film == nil && !lookingUp {
                // A film playing with no poster to stand in (YouTube, a stream without art): the stream is stopped for it, and
                // the frame it left was the launcher from before the film, dimmed with a spinner for as long as it played
                // (r32 repisode and ryoutube shots). Nor an empty box (r33: the wall's art is the poster it hasn't got, so
                // that was always blank): the picture of what's on that there is (YouTube's, Stremio's own banner) as a
                // poster is shown, sat on a blurred copy of itself, and nothing claiming to be the TV's screen.
                // Never Stremio's own banner, though: the app doing the work isn't what he's watching (r34: its logo filled the
                // picture for an episode with no poster). YouTube's banner is, near enough. With nothing, the title on the
                // app's purple, as a start with no poster shows it: never the TV glyph (gate A on r7, "never a glyph").
                if model.status?.session?.pkg != "com.stremio.one", let art = model.nowArt.flatMap(URL.init(string:)) {
                    PosterOnBlur(url: art).id(art).transition(.pictureSwap)
                } else { TitleCard(title: model.status?.session?.showName ?? "").transition(.pictureSwap) }
            } else if model.mirrorLive {
                // Also while the poster for what's just come on loads, or while the show is looked up for its picture: the
                // picture that was there stays until the new one fades in over it, never a dark box or a glyph between
                // (gate A on r7: the live picture went to an empty box for 0.1 s before a song's cover, and 1.6 s before an
                // episode's still).
                #if os(iOS)
                // Never an app's own banner as what's on (ambienceArt, not nowArt): Stremio's logo stood in for an episode on its
                // way, over the home screen's still (gate A on r7, ep-arr 13.20 s).
                ScreenPicture(live: model.live, store: store, art: model.ambienceArt).transition(.pictureSwap)
                #else
                if let m = store.image { Image(tv: m).resizable().scaledToFit() }
                #endif
            } else {
                // Never an empty box and never a key asking to be shown (2026-11-20): what is on, sharp, else the TV's glyph.
                Group { if let art = model.nowArt.flatMap(URL.init(string:)) { PosterOnBlur(url: art).id(art) } else { NoPicture() } }
                    .transition(.pictureSwap)
            }
        }
        .aspectRatio(16.0 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: TVLook.card, style: .continuous))
        // The one curve of a change of what's on: the picture, its words, the transport and the wall (PictureTurn.curve).
        // The first fresh reading after opening too (evenQuiet): the kept picture gives way to what's on by this same fade.
        .settledAnimation(PictureTurn.curve, value: film, evenQuiet: true)
        // Every other change of what the picture is (the live screen to a poster's place, hidden and shown again) fades
        // the same way: the live picture cut to the TV glyph the frame a film's status came in, before its poster was
        // known (tv21 posture-remote 9.06 → 9.15 s), and hiding the screen swapped it for the blurred art in one frame.
        .settledAnimation(PictureTurn.curve, value: look, evenQuiet: true)
        .onChange(of: source, initial: true) { was, now in
            PicLog.note("picture \(was == now ? "first" : was) -> \(now)" + PicLog.state(model))
        }
        .task(id: model.pictureBlack) {
            guard model.pictureBlack else { blackWhole = false; return }
            try? await Task.sleep(nanoseconds: Self.blackTurn)
            if !Task.isCancelled { blackWhole = true }
        }
        .task(id: self.film) {
            let next = self.film
            let asked = Date()
            guard let current = drawn else {
                drawn = .some(next)
                if let next, !model.staleStatus { UserDefaults.standard.set(next.absoluteString, forKey: Self.keptKey); ImageStore.shared.keepOnDisk(next) }
                return
            }
            guard next != current else { PictureTurn.shared.set(false); return }
            // Under the black, once it is whole (goingBlack).
            if model.pictureBlack, !blackWhole {
                PictureTurn.shared.set(false)
                try? await Task.sleep(nanoseconds: Self.blackTurn)
                if Task.isCancelled { return }
            }
            // New art on its way: the words on the picture wait for it (HeldWords). Not after a turn that ran out of time: those
            // words have landed with the title card standing in.
            PictureTurn.shared.set(next != nil && next != model.turnBare && ImageStore.shared.cached(next!) == nil)
            // Nothing to draw for a moment while the show on is looked up for its picture: what's there stays (up to 3 s),
            // so the kept picture goes straight to the episode's own, not through the live screen.
            if next == nil, lookingUp, current != nil {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if Task.isCancelled { return }
            }
            // With its tiny copies, so the blur behind a poster is there in its first frame (gate A on r10, note: the dark slab
            // with the poster in its right third).
            if let next, !ImageStore.shared.ready(next) { await ImageStore.shared.prepare(next) }
            if Task.isCancelled { return }
            PicLog.note(String(format: "picture drawn %@ %.0f ms after it was asked for", next?.lastPathComponent ?? "none", Date().timeIntervalSince(asked) * 1000) + PicLog.state(model))
            drawn = .some(next)
            PictureTurn.shared.set(false)
            if !model.staleStatus {
                // What's on has no picture of its own (the live screen): nothing kept, so a cold open never shows an old poster.
                if let next { UserDefaults.standard.set(next.absoluteString, forKey: Self.keptKey); ImageStore.shared.keepOnDisk(next) }
                else { UserDefaults.standard.removeObject(forKey: Self.keptKey) }
            }
        }
        // Where it is, for a flick's screen to move onto it. Nothing moves this view, so the measure moves nothing.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.mirrorSlot = $0 }
        .onScreen { model.mirrorShown($0) }
    }
}
// The Remote's pictures change over each other: the new one fades in on top while the one going stays whole underneath,
// then the old one goes under the new one, which by then covers it. Two opacity transitions
// faded the old one out as the new one came in, so midway the picture was darker than either (gate A on r10, A: episode
// to film 41.782 s (81,47,44), between the orange (207,81,40) and Heat (88,66,70); home to song 57.140 s). A poster on its
// blur lets a little of what is under it through, so the old one can't simply be cut at the end: it fades under.
// The new one fades in over the whole of the turn, as the words, times and bar do (each a plain crossfade on the same curve),
// so nothing leads by a frame: r12 had it whole at 60 %, ahead of the words on episode to film (gate brief r12, A). The old
// one stays whole under it for the first 80 % and fades under only in the last 20 %, by when the new one all but covers it.
private struct SwapIn: ViewModifier, Animatable {
    var p: Double
    var animatableData: Double { get { p } set { p = newValue } }
    func body(content: Content) -> some View { content.opacity(min(1, max(0, p))) }
}
// Seen only over the half of the turn nearest its own end: coming in, the second half; going, the first.
struct HalfFade: ViewModifier, Animatable {
    var p: Double
    var animatableData: Double { get { p } set { p = newValue } }
    func body(content: Content) -> some View { content.opacity(min(1, max(0, 2 * p - 1))) }
}
// The black over the Remote's picture, coming in and going; what is written on it is read off the same number (AfterBlack).
private struct BlackTurn: ViewModifier, Animatable {
    var p: Double
    var animatableData: Double { get { p } set { p = newValue } }
    func body(content: Content) -> some View { content.environment(\.blackTurn, p).opacity(min(1, max(0, p))) }
}
private struct AfterBlack: ViewModifier {
    @Environment(\.blackTurn) private var p
    func body(content: Content) -> some View { content.opacity(min(1, max(0, 2 * p - 1))) }
}
private struct BlackTurnKey: EnvironmentKey { static let defaultValue = 1.0 }
private extension EnvironmentValues { var blackTurn: Double { get { self[BlackTurnKey.self] } set { self[BlackTurnKey.self] = newValue } } }
// The new words: seen from 0.3 of the turn's curve, whole at its end.
private struct WordsIn: ViewModifier, Animatable {
    var p: Double
    var animatableData: Double { get { p } set { p = newValue } }
    func body(content: Content) -> some View { content.opacity(min(1, max(0, (p - 0.3) / 0.7))) }
}
private struct SwapOut: ViewModifier, Animatable {
    var p: Double
    var animatableData: Double { get { p } set { p = newValue } }
    func body(content: Content) -> some View { content.opacity(min(1, p / 0.2)).zIndex(p < 1 ? -1 : 0) }
}
extension AnyTransition {
    // The old out over the turn's first half, the new in over its second (PictureTurn.outHalf / inHalf).
    // Moved frame by frame, as the picture's SwapIn is: a plain opacity ran on by itself while the main thread was stuck
    // after a reading landed, ahead of the picture (gate A on r22, A). One number on the turn's whole curve, from the turn's
    // own start, each half read off it (HalfFade): the second half as a delayed animation of its own began only once the
    // main thread came back from that stall, and the new words came 0.2-0.45 s after the picture had finished turning
    // (r23 remote-cycle-sideways 13.48-13.94 s, kept-old-song-upright 14.53-15.0 s).
    // No animation of its own (gate A on r24, A2): a transition carrying its own animation started its run only once the
    // picture's turn had ended, so the old title stood at full over the finished picture, then a blank card, then the new
    // title 0.1-0.66 s late, on every turn and every open (r24 remote-cycle folded 40.973-41.232 s, upright 29.482 s, flat
    // 8.485-10.178 s). Like the picture's own pictureSwap, it runs on the transaction of the reading that brings it, the same
    // curve from the same start, moved frame by frame, so a stall stops the words where it stops the picture. The old words
    // go over the curve's first half and the new come in over 0.3-1.0 of it: never a blank card between two titles, and
    // never both read at once (the old under 40 % where the new begins).
    static var wordsTurn: AnyTransition {
        .asymmetric(insertion: .modifier(active: WordsIn(p: 0), identity: WordsIn(p: 1)),
                    removal: .modifier(active: HalfFade(p: 0), identity: HalfFade(p: 1)))
    }
    // The bar and its times: strictly out over the first half and in over the second, so two knobs never stand side by side
    // (gate A on r14, A), on the reading's own transaction as the words are.
    static var barTurn: AnyTransition { .modifier(active: HalfFade(p: 0), identity: HalfFade(p: 1)) }
    // What is laid on the pad's dial (Wake, Switch to Google TV): in once the pad's own keys have gone, and out before they come.
    static var padTurn: AnyTransition { .modifier(active: HalfFade(p: 0), identity: HalfFade(p: 1)) }
    // A chip on the title page, with nothing to keep step with: its own curve, the old out over its first 70 % and the new in
    // over its last 70 %, the same eased fade each way. Strict halves left both at nothing at the middle, a bare poster
    // between "Loading…" and "Playing on the TV"; here they cross at about 30 % each, laid over each other in place.
    static var chipTurn: AnyTransition {
        AnyTransition.modifier(active: WordsIn(p: 0), identity: WordsIn(p: 1)).animation(PictureTurn.curve)
    }
    // A plain fade in and out, on whatever curve brings it, moved frame by frame with the picture.
    static var turnFade: AnyTransition { .modifier(active: TurnOpacity(p: 0), identity: TurnOpacity(p: 1)) }
    static var pictureSwap: AnyTransition {
        .asymmetric(insertion: .modifier(active: SwapIn(p: 0), identity: SwapIn(p: 1)),
                    removal: .modifier(active: SwapOut(p: 0), identity: SwapOut(p: 1)))
    }
}
// While the Remote's picture is on its way to new art (loading it, the old one still drawn), the words on it wait too, so a
// title never names a picture that isn't there yet (G-TV-03, "this isnt even whats on tv dude").
// Every change of the Remote's picture, its words and the wall, with the wall clock, in the build's films (-swipeLog YES):
// what the picture was drawn from (kept, fresh, held for a turn, the turn's title card), when, and whether the reading was
// held or quiet then, so a cut or a mismatch in a film can be read off the log (gate brief r12, A).
enum PicLog {
    static func note(_ s: String) {
        guard SwipeLog.on else { return }
        SwipeLog.note(String(format: "pic %.3f ", Date().timeIntervalSince1970) + s)
    }
    // From a view's body, only when what it says there has changed.
    @MainActor private static var said: [String: String] = [:]
    @MainActor static func once(_ key: String, _ s: String) {
        guard SwipeLog.on, said[key] != s else { return }
        said[key] = s
        note(s)
    }
    @MainActor static func state(_ m: TVModel) -> String {
        guard SwipeLog.on else { return "" }
        return " [\(m.staleStatus ? "stale" : "fresh")\(m.turning ? ", turn held" : "")\(PictureTurn.shared.waiting ? ", words waiting" : "")\(SettleQuiet.quiet ? ", quiet" : "")]"
    }
}
@MainActor final class PictureTurn: ObservableObject {
    static let shared = PictureTurn()
    // A change of what's on, one curve for every piece of it: the Remote's picture, the words on it, its transport and the
    // wall behind every page (gate A on r9, A: "one card turn").
    static let curve = Animation.easeInOut(duration: 0.35)
    // Its two halves, for what is never drawn twice over (the words, the bar and its knob): the old goes out over the first,
    // the new comes in over the second.
    static let outHalf = Animation.easeIn(duration: 0.175)
    static let inHalf = Animation.easeOut(duration: 0.175).delay(0.175)
    @Published var waiting = false
    func set(_ w: Bool) { if waiting != w { waiting = w } }
}
// The name and line on the Remote's picture, held at the last ones while the picture waits (PictureTurn), at most 1.5 s.
struct HeldWords: View {
    let title: String
    let line: String?
    @ObservedObject private var turn = PictureTurn.shared
    @State private var shown: [String]?
    @State private var holdOver = false
    var live: [String] { [title, line ?? ""] }
    var body: some View {
        let hold = turn.waiting && !holdOver
        let w = (hold ? shown : nil) ?? live
        // One block of words at a time: the old name and line fade out over the turn's first half and the new ones fade in
        // over its second, so no frame prints both. A plain crossfade of the texts printed "Heat" through "Sample Series"
        // ("Heaple Series") mid-turn (gate A on r14, A: episode to film, folded 24.372 s, upright 50.332 s).
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 1) {
                Text(w[0]).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                // The line alone changing (the next episode of the same show, or its name found): the same, out then in.
                ZStack(alignment: .leading) {
                    if !w[1].isEmpty {
                        Text(w[1]).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                            .id(w[1]).transition(.wordsTurn)
                    }
                }
            }
            .id(w[0])
            .transition(.wordsTurn)
        }
        // On the turn's curve and on the terms the picture turns on (settled, the first reading too), so the words' change
        // is in the picture's own transaction: a plain animation here moved them while the picture cut on a tab's return.
        .settledAnimation(PictureTurn.curve, value: w, evenQuiet: true)
        .onChange(of: live, initial: true) { _, v in if !hold { shown = v } }
        .onChange(of: w) { was, now in PicLog.note("words \(was[0]) -> \(now[0])\(hold ? " (held)" : "")") }
        .task(id: turn.waiting) {
            holdOver = false
            guard turn.waiting else { shown = live; return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if !Task.isCancelled { holdOver = true }
        }
    }
}
// What's on, with no picture of it to be had: its name on the app's purple, as a start with no poster shows it.
struct TitleCard: View {
    let title: String
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x352B4E), Color(hex: 0x16121F)], startPoint: .top, endPoint: .bottom)
            Text(title).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center).lineLimit(2).padding(.horizontal, 24)
        }
    }
}
#if os(iOS)
// The TV's screen itself: the live stream once it has a picture, and until then (or without one) the latest still,
// shown dimmed with the light running round it once it's more than a few seconds old, so an old picture never passes for now.
private struct ScreenPicture: View {
    @Environment(TVModel.self) private var model
    @ObservedObject var live: LiveMirror
    @ObservedObject var store: MirrorStore
    let art: String?
    // Coming back to the Remote, the kept frame is what was on a moment ago and the stream is on its way: it isn't dimmed
    // as old for this long, so the picture never dips and comes back. Only a moment ago, though: a frame from minutes
    // back (the Remote left long since) is dimmed from the first frame, never shown bright as if it were the TV now.
    @State private var shownAt = Date()
    func isOld(_ taken: Date, _ now: Date) -> Bool {
        let age = now.timeIntervalSince(taken)
        return age > 4 && (now.timeIntervalSince(shownAt) > 1.5 || age > 20)
    }
    var body: some View {
        // The stream's own last frame, while it's newer than the latest still: what was on screen when last looked at.
        // Kept on through the moments the stream drops (a film ending, the picture coming back) even when a newer still has
        // come: going live, still, then live again made the picture change twice for one change on the TV (gate A on r8, A:
        // 29.295-29.70 s upright, 35.155-35.485 s folded). The still takes over only if the stream stays away.
        // While the model holds a new reading for its picture (TVModel.turning), what's here stays as it is, at full strength,
        // until the turn lands over it: never dimmed as old, never dropped for a still (gate A on r10, A: the old picture
        // dimmed a frame before the new one, idle to episode 33.442 s, home to song 57.140 s).
        // Not under the cover of a TV that is out: what comes up from under it is marked as old, if it is, from its first frame.
        let freeze = model.turning && !covered
        let held = !live.showing && (live.heldAt.map { $0 > store.at || preferHeld } == true || (freeze && live.heldAt != nil))
        ZStack {
            // The still stays under the live picture until that has faded fully in over it, so the change is one picture
            // over another, never through an empty box (r33 rjoin: the still faded out and the live one cut in after).
            if !held && !liveIn {
                if let m = store.image {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let old = isOld(store.at, ctx.date) && !freeze
                        Image(tv: m).resizable().scaledToFit().opacity(old ? 0.5 : 1)
                            // The light only once the picture has been up a moment: in the half second before a new still
                            // lands (a film ending), it sat stuck at its corner rather than running (Remote gate 3).
                            .overlay { if old && !covered && !live.stalled && ctx.date.timeIntervalSince(shownAt) > 1.5 { LoadingRing(radius: TVLook.card).transition(.opacity) } }
                            .animation(.easeOut(duration: 0.3), value: old)
                    }
                } else {
                    // Nothing yet: what's playing, blurred, with a spinner, rather than an empty box. Once the stream has had 1.5 s
                    // and no picture (a TV asleep, say), the spinner goes: the poster as it is, or a quiet moon with none.
                    // Stalled, the TV glyph alone on the dark, whatever art there is: the art drawn sharp under it read as a
                    // washed-out banner with the glyph stuck on its wordmark, and only when the art beat the stall (r33).
                    ZStack {
                        if live.stalled { NoPicture() }
                        // With no art either, the TV's glyph under the light, never an empty box (gate 3, first arrival).
                        // With no art either, the app's purple under the light: never an empty box, and never the TV glyph for a
                        // picture that is only on its way (gate A on r7, "never a glyph").
                        else if art == nil { TitleCard(title: "").overlay { if !covered { LoadingRing(radius: TVLook.card) } } }
                        else if let u = art.flatMap(URL.init(string:)) {
                            // What's on, sharp on its blur, while the TV's picture comes: the half-dark blur alone read as an
                            // empty box (audit of 5b7b503). The light runs round the picture's edge, as it does round every
                            // card that's loading and round a flick's start (tv-iphone.md ruling 9), not a spinner.
                            PosterOnBlur(url: u).overlay { if !covered { LoadingRing(radius: TVLook.card) } }
                        } else { NoPicture() }
                    }
                    .animation(.easeOut(duration: 0.3), value: live.stalled)
                }
            }
            // One layer throughout, kept frame and live stream alike: swapping one for another faded the picture from
            // nothing. Old the same way a still is, once it's a few seconds old and the stream still isn't back.
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let old = held && !freeze && live.heldAt.map { isOld($0, ctx.date) } == true
                LiveMirrorLayer(mirror: live).modifier(TurnOpacity(p: live.showing || held ? (old ? 0.5 : 1) : 0))
                    .overlay { if old && !covered && !live.stalled { LoadingRing(radius: TVLook.card).transition(.opacity) } }
                    .animation(.easeOut(duration: 0.3), value: old)
            }
        }
        // The live screen over the kept screenshot on the turn's curve, moved frame by frame as the picture's own turns are:
        // a 0.2 s ease-out replaced an old screenshot in about two recorded frames on opening (gate A on r26, note: midturn
        // upright 9.37-9.82 s, cycle upright 9.2 s). The screenshot stays under it until the curve is over (liveIn).
        // Back from out of reach it comes in under the cover, whole at once, and the cover then goes from over it.
        .animation(TVModel.tvOut(model) ? nil : PictureTurn.curve, value: live.showing)
        // Each return to the Remote counts as a showing, the tab being kept rather than shown afresh: the frame kept from a
        // moment ago is up bright at once, not dimmed as old.
        .onScreen { on in if on { shownAt = Date(); liveIn = live.showing } }
        .task(id: heldSince) {
            preferHeld = true
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !Task.isCancelled { preferHeld = false }
        }
        .onChange(of: live.showing) { was, now in if was && !now { heldSince += 1 } }
        .task(id: live.showing) {
            guard live.showing else { liveIn = false; return }
            try? await Task.sleep(nanoseconds: 450_000_000)
            if !Task.isCancelled, live.showing { liveIn = true }
        }
    }
    // Out of reach, the black is over all of this: nothing runs under it, and "Loading" isn't read out beside "Can’t reach the TV".
    private var covered: Bool { TVModel.tvOut(model) }
    // The live picture has been up long enough to have faded in over the still.
    @State private var liveIn = false
    // For 3 s after this picture comes up or the stream drops, the stream's last frame stays rather than a newer still.
    @State private var preferHeld = true
    @State private var heldSince = 0
}
#endif

// A picture that can't be had: a TV, not a moon (an awake TV whose picture can't be had isn't asleep; asleep, the Remote
// lays its own moon over everything).
struct NoPicture: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.25)
            Image(systemName: "tv").font(.system(size: 26, weight: .medium)).foregroundStyle(.white.opacity(0.55))
        }
    }
}

// One arrow or the centre of the D-pad: a press acts at once, holding repeats until you lift.
// Set on pages that scroll. There a key waits to see it's a real press, or starting a scroll on one would press it on the TV.
private struct KeysInScrollKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var keysInScroll: Bool { get { self[KeysInScrollKey.self] } set { self[KeysInScrollKey.self] = newValue } } }
private struct PadKey<Face: View>: View {
    @Environment(TVModel.self) var model
    @Environment(\.keysInScroll) private var inScroll
    @State private var pressed = false
    let key: String
    var longPress = false
    let label: String
    @ViewBuilder let face: (Bool) -> Face
    @GestureState private var touching = false
    @State private var held: Task<Void, Never>?
    @State private var fired = false
    func begin() {
        guard held == nil else { return }
        fired = false
        if !longPress { model.key(key) }
        held = Task {
            try? await Task.sleep(nanoseconds: longPress ? 600_000_000 : 350_000_000)
            if Task.isCancelled { return }
            if longPress { fired = true; model.key(key, long: true); return }
            // Ten seconds is further than any row goes; never run away.
            let started = Date()
            while !Task.isCancelled, Date().timeIntervalSince(started) < 10 {
                model.key(key, repeating: true)
                try? await Task.sleep(nanoseconds: 110_000_000)
            }
        }
    }
    func end(tapped: Bool) {
        held?.cancel(); held = nil
        if tapped && longPress && !fired { model.key(key) }
    }
    var body: some View {
        Group {
            if inScroll {
                face(pressed)
                    .contentShape(Rectangle())
                    .onTapGesture { model.key(key) }
                    .onLongPressGesture(minimumDuration: 0.6, maximumDistance: 12, perform: { if longPress { model.key(key, long: true) } else { model.key(key) } }, onPressingChanged: { pressed = $0 })
            } else {
                face(touching)
                    .contentShape(Rectangle())
                    // Resets by itself if the system takes the touch away, so a key can't get stuck.
                    .gesture(DragGesture(minimumDistance: 0)
                        .updating($touching) { _, state, _ in state = true }
                        .onChanged { _ in begin() }
                        .onEnded { _ in end(tapped: true) })
                    .onChange(of: touching) { _, now in if !now { end(tapped: false) } }
            }
        }
            .onDisappear { end(tapped: false) }
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.key(key) }
    }
}
struct DPad: View {
    // Just the ring, its keys faded out, so something laid on it (the wake button) sits on an empty dial.
    var bare = false
    func arrow(_ icon: String, _ key: String, _ label: String, _ side: CGFloat) -> some View {
        PadKey(key: key, label: label) { down in
            Image(systemName: icon).font(.system(size: side * 0.34, weight: .semibold))
                .frame(width: side, height: side)
                .background(Circle().fill(.white.opacity(down ? 0.2 : 0)))
                .scaleEffect(down ? 0.92 : 1).animation(TVLook.press, value: down)
        }
    }
    var body: some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height), side = d / 3
            ZStack {
                Circle().fill(.ultraThinMaterial).overlay { Circle().strokeBorder(.white.opacity(0.08)) }
                VStack(spacing: 0) {
                    arrow("chevron.up", "up", "Up", side)
                    HStack(spacing: 0) {
                        arrow("chevron.left", "left", "Left", side)
                        PadKey(key: "ok", longPress: true, label: "Select. Hold for a long press.") { down in
                            Circle().fill(.white.opacity(down ? 0.75 : 0.92)).padding(side * 0.1).frame(width: side, height: side)
                                .scaleEffect(down ? 0.92 : 1).animation(TVLook.press, value: down)
                        }
                        arrow("chevron.right", "right", "Right", side)
                    }
                    arrow("chevron.down", "down", "Down", side)
                }
                // Out over the turn's first half, what is laid on the dial in over its second (padTurn): "Wake the TV" was printed
                // across the white centre as the two crossfaded (gate A on r31, 2).
                .modifier(HalfFade(p: bare ? 0 : 1))
            }
            .frame(width: d, height: d)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct GlassKey: View {
    let icon: String, label: String, key: String
    var size: CGFloat = 54
    var body: some View {
        PadKey(key: key, longPress: true, label: label) { down in
            Image(systemName: icon).font(.system(size: size * 0.36, weight: .medium)).frame(width: size, height: size).contentShape(Circle())
                .scaleEffect(down ? 0.92 : 1).animation(TVLook.press, value: down)
        }
        .keyGlass()
    }
}
struct PlayKey: View {
    @Environment(TVModel.self) var model
    var playing: Bool?
    var tint: Color = TVLook.accent
    var size: CGFloat = 68
    var glow = true
    // For a player on this phone rather than the TV.
    var action: (() -> Void)?
    // The TV's own play key says what it pressed the moment it's pressed, not when the TV next reports.
    var shown: Bool? { action == nil ? model.shownPlaying(playing) : playing }
    var asked: Bool { action == nil && model.playAsked != nil }
    var body: some View {
        let playing = shown
        Button {
            if let action { model.tick(); action() }
            else { model.togglePlay(shown: playing) }
        } label: {
            // Not knowing (offline, or nothing reported yet), the one plain play glyph rather than the two-in-one "▶︎II" (r26).
            // One glyph moved by one number on whatever curve brings the change: with a change of what's on, the turn's
            // (Transport.body), so ▶ becomes ⏸ in step with the picture; on a press or the TV's own word alone, a quick one of
            // its own. The symbol's own replace ran on its own clock and came a frame behind every turn (gate A on r20, note
            // 3: folded 20.240 s ⏯ 7 % against the picture's 49 %). The old glyph is gone by the middle and the new one
            // comes in after it, so no frame prints both.
            PlayGlyph(t: playing == true ? 1 : 0, size: size)
                .transaction(value: playing) { t in if t.animation == nil, !t.disablesAnimations { t.animation = .snappy(duration: 0.25) } }
                .frame(width: size, height: size).background(tint, in: Circle())
                // Pressed with the TV in doubt: taken, with nothing claimed. In the key's own face, not its accent: it is on the accent.
                // (Its fade is its own: set on the key, it would have taken the glyph's turn over.)
                .overlay { ZStack { if asked { LoadingRing(radius: size / 2, tint: .white).transition(.opacity).allowsHitTesting(false) } }.animation(.easeOut(duration: 0.15), value: asked) }
                .shadow(color: tint.opacity(glow ? 0.45 : 0), radius: 14, y: 4)
                .transaction(value: glow) { t in if t.animation == nil, !t.disablesAnimations { t.animation = .easeOut(duration: 0.2) } }
        }
        .buttonStyle(PressCard()).accessibilityLabel(playing == true ? "Pause" : playing == false ? "Play" : "Play or pause")
            .accessibilityValue(asked ? "Sent" : "")
    }
}

// ⏯'s glyph: ▶ at 0, ⏸ at 1. The old one shrinks a little and fades out over the first half, the new one grows back in
// over the second.
private struct PlayGlyph: View, Animatable {
    var t: CGFloat
    var size: CGFloat
    var animatableData: CGFloat {
        get { t }
        set { t = newValue }
    }
    var body: some View {
        let out = min(max(1 - 2 * t, 0), 1), into = min(max(2 * t - 1, 0), 1)
        ZStack {
            Image(systemName: "play.fill").opacity(out).scaleEffect(0.7 + 0.3 * out)
            Image(systemName: "pause.fill").opacity(into).scaleEffect(0.7 + 0.3 * into)
        }
        .font(.system(size: size * 0.36, weight: .semibold)).foregroundStyle(.black.opacity(0.85))
    }
}

// A press on a dimmed key with the TV out of reach: the words already stand above it, so it is answered by a touch of the
// hand, the glyph over them, and a look at the TV there and then. It was a press on nothing.
struct OutPresses: View {
    @Environment(TVModel.self) var model
    var body: some View {
        if TVModel.tvOut(model), !model.backSoon { Color.clear.contentShape(Rectangle()).onTapGesture { model.pressedWhileOut() }.accessibilityHidden(true) }
    }
}
struct RemoteTab: View {
    @Environment(TVModel.self) var model
    @Environment(\.horizontalSizeClass) private var size
    // Folded and turned sideways the display is short: the one column stacked the picture, its lines, the pad and the keys
    // in 405 pt and the picture collapsed to a sliver under the pad (836207d's folded-landscape shots). There the Remote
    // lays out as open does, the picture beside the pad.
    @Environment(\.verticalSizeClass) private var vSize
    @Environment(\.paneLayout) private var panes
    @ObservedObject private var nextUp = NextUp.shared
    // Typing is RemoteTyping's (TVTyping.swift), read here only where it is acted on, never to draw: turning it on or off
    // works out the few small views TypingLook changes, not the whole Remote (gate on f244ef2).
    private var typing: Bool { RemoteTyping.shared.on }
    // The layout's own idea of typing: on with the keyboard key, and off only once the keyboard has gone, so the page
    // never lays itself out in the room a keyboard still on its way down leaves (Remote gate 4: for half a second it
    // split into two columns upright, crushed open flat, and came back under the keyboard folded).
    // Typing in place (rework spec 1202, 5.4): typing changes nothing above the keyboard, so there is no typing layout
    // any more. Kept as a constant for the pieces that still ask.
    private var lay: Bool { false }
    // Arriving from a flick's controls, the pad and keys come in during the screen's move onto the picture above them.
    // Read only inside KeysArrive, so the keys coming in redraws them alone, not the whole Remote: as a plain @State it
    // re-laid out both open panes mid-move, the 147–177 ms hitch at +0.72 s (r27).
    @State private var keysGate = KeysGate()
    // The episodes panel is read only by the pieces it hides (UnderEpisodes) and by its own host, never by the Remote's
    // body: observed here, its opening worked the whole Remote out again, the page's subtitle with it, and open upright
    // that subtitle is in the system's top bar, which was rebuilt in the turn that should have started the panel's move:
    // 0.25 s with no frame, then the panel already 95 % in (gate A on r9, E: episodes-upright 15.717 -> 15.968 s).
    // The episodes, over what they're given: a page's whole width or the left column, with a margin the pad's size.
    // Always the same panel, built once and moved (EpisodesPanelHost): a reading never takes it down and builds it again.
    func episodesPanel() -> some View { EpisodesPanelHost() }
    var state: String {
        // Not reaching it is said once, by the red note at the top; "Connecting…" under it contradicted it.
        // Not blanked while the episodes are open: the bar's subtitle changing rebuilt the top bar as the panel began to move.
        if unreachable || !model.reachable { return "" }
        // A start under way, or one that failed: its title from the first frame, kept through a failure, so the line never
        // appears late and pushes the title up (r19).
        if let st = model.starting, !st.played { return ([st.title] + (st.line.map { [String($0.prefix { $0 != "·" }).trimmingCharacters(in: .whitespaces)] } ?? [])).joined(separator: " · ") }
        guard !model.staleStatus, let s = model.status else { return "Connecting…" }
        // Power pressed: what was asked for, as the lip and the picture say it, until the TV agrees.
        if let w = model.powerAsk?.words { return w }
        // The wake button says the rest.
        if s.screen == "asleep" { return "Asleep" }
        // The box is up but the television isn't showing it (HDMI-CEC): that is what's true, not what the box has on.
        if let a = s.away { return a.line }
        // The television has been asked on and isn't lit yet: said, where "Asleep" was a moment ago.
        if s.comingOn { return TVStatus.comingOnLine }
        if s.screen == "screensaver" { return "Screensaver" }
        // What's playing, by name, rather than the app it's playing in. Only while it's what's on, never one left behind.
        if model.videoIsCurrent, let p = s.session, !p.showName.isEmpty {
            // The episodes key beside the name already says "S2 E3": the header has just the show (r26).
            let lined = p.pkg == "com.stremio.one" && p.episodeLine != nil && nextUp.series != nil
            return ([p.showName] + (lined ? [] : Self.detail(p))).joined(separator: " · ")
        }
        // Nothing with a name on: nothing said, rather than which app is in front.
        return ""
    }
    // After the title: which episode, if it's one. "S1 E2". How long is left is the bar's to say, right under the picture.
    static func detail(_ s: TVStatus.Session) -> [String] {
        if let se = s.seasonEpisode { return ["S\(se.season) E\(se.episode)"] }
        var out: [String] = []
        if let ep = s.description.dropFirst().lazy.map(Wording.episode).first(where: { $0.hasPrefix("S") && $0.contains(" E") }) {
            out.append(String(ep.prefix { $0 != "·" }).trimmingCharacters(in: .whitespaces))
        }
        return out
    }
    // Something on with a player, or being started: only then are there keys to play, pause and jump. Kept while the TV
    // can't be reached, dimmed with everything else rather than taken away, so the layout never collapses (r17).
    var session: Bool {
        model.status?.session != nil || model.starting != nil || (unreachable && hadSession)
            || Date().timeIntervalSince(model.startEndedAt) < 12
    }
    @State private var hadSession = false
    var asleep: Bool { !model.staleStatus && model.status?.screen == "asleep" }
    // The television off, or on another input, while the box is awake: treated as asleep is, with its own one key.
    var away: TVStatus.Away? { model.staleStatus ? nil : model.status?.away }
    // The Mac answers but the TV doesn't, or the Mac itself has been out of reach past its grace (~25 s, then the lip says
    // "Reconnecting…"): the keys can't reach it, so they show it, dimmed in their places, the picture dark (11-25 debug:
    // live keys under "Reconnecting…" each answered "The TV didn't get that").
    var unreachable: Bool { TVModel.tvOut(model) }
    // While something plays, where it is and a bar to move it, right under the picture, as on the Playing tab.
    // Hidden, not removed, while a flick's screen moves onto the picture: it carries its own bar, and two showed at once.
    // Its place is kept from the landing on (a start, or a film whose length isn't known yet shows the time it's at), so
    // nothing pops in and the picture never shrinks when the length arrives (r17).
    // One slot of one height for whatever sits under the picture while something is on or starting: the bar, its 40 %
    // stand-in, "Still starting", or the failed line. Whatever changes inside it, nothing around it moves (r18: the pad
    // and keys jumped 40 px the moment playing arrived).
    static let barSlot: CGFloat = 46
    // What's on, as the picture and its words see it (TVModel.faceKey): the bar is one per thing on.
    var barKey: String { model.status.map(TVModel.faceKey) ?? "" }
    @ViewBuilder var progress: some View {
        if session {
            ZStack {
                if let st = model.starting, !st.played, st.failed {
                    StartingNote()
                } else if model.videoIsCurrent, model.starting == nil || model.starting?.played == true, !model.beforeNamed, let s = model.status?.session {
                    // One bar per thing on: a change of what's on crossfades the old bar and times into the new on the turn's
                    // curve, with the words and the picture, rather than the new times and knob snapping in under the old
                    // show's words and art in the turn's first frame (gate brief r11, A: upright 26.273 s, folded 14.157 s).
                    // The old bar and times out, then the new in (wordsTurn), with the words on the picture: crossfaded at
                    // once, two knobs stood side by side mid-turn (gate A on r14, A: episode to film, folded 24.430 s).
                    VideoProgress(session: s, live: !model.staleStatus && !unreachable)
                        .id(barKey)
                        .transition(.barTurn)
                } else if model.starting != nil {
                    // While a flicked start is under way: the bar's place, at 40 %, with "Still starting" after 8 s under it.
                    ProgressPlaceholder().opacity(0.4)
                        .overlay(alignment: .bottom) { StartingNote().offset(y: 4) }
                }
                // Otherwise (connecting, or a session that isn't what's on) the place stays empty: a grey bar there claimed
                // something it didn't know (r33).
                Color.clear
            }
            .settledAnimation(PictureTurn.curve, value: barKey, evenQuiet: true)
            .frame(height: Self.barSlot)
            // A throw's own words and their key stay lit and live over a TV out of reach: they are about that.
            .opacity(model.flickHandoff ? 0 : 1)
            .outDim(unreachable && !ownWords)
            .settledAnimation(.easeOut(duration: 0.2), value: model.starting?.played)
        }
    }
    private var ownWords: Bool { model.starting.map { !$0.played } ?? false }
    // Which episode is on, and the way to the others, is a key beside the page's name (EpisodesKey): a line of its own under
    // the picture kept an empty place across the page whenever no show was on (Richard, 2026-11-29).
    // Asleep or out of reach, the picture is dark with a moon or a cut wire, not the last frame passed off as now.
    var dark: Bool { asleep || unreachable || away != nil }
    static let dim = 0.35
    func picture(closable: Bool) -> some View {
        MirrorView(store: model.mirrorStore, closable: closable && !dark)
            // A start the flick sent: its poster in the picture, with the light lapping its edge, until it plays and the
            // TV's own picture takes over (§2.5a C5). The flick's screen lands on exactly this.
            .overlay { if let s = model.starting { StartingPicture(start: s).transition(.opacity) } }
            .settledAnimation(.easeOut(duration: 0.25), value: model.starting?.played)
            .overlay {
                if dark {
                    ZStack {
                        // Fully black: a faint last frame through it read as the TV still showing something (r26).
                        Color.black
                        VStack(spacing: 8) {
                            // Power held for the TV's own word a second on: "Reaching the TV…", which no key of the pad says.
                            let reaching = unreachable ? nil : model.powerAsk.flatMap { $0.want == nil ? $0.words : nil }
                            Image(systemName: unreachable ? "wifi.slash" : away?.glyph ?? "moon.fill").font(.system(size: 26, weight: .medium)).foregroundStyle(.white.opacity(0.55))
                                // Power pressed is said once, on the pad's own key ("Waking the TV…" in the Wake ring,
                                // "Switching…" on Switch to Google TV), which is always up while this is dark: written under
                                // this glyph as well, the same words stood twice on one screen (gate A on r32, M4). Only
                                // the wait before either is known is written here, under a glyph that stays where it is.
                                .overlay(alignment: .top) {
                                    if let reaching, away == nil || away == .off {
                                        Text(reaching).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                                            .fixedSize().offset(y: 38).transition(.opacity)
                                    }
                                }
                                .animation(.easeOut(duration: 0.15), value: reaching)
                                // A key pressed all the same (OutPresses).
                                .modifier(Nod(on: model.outPresses))
                                // Seen once the picture under it has gone, not through it.
                                .modifier(AfterBlack())
                            // The television on something else: which, in the words Status and the lip use ("On PlayStation 5",
                            // "On another input" when it gives no name). Only ever from a reading that names another input
                            // (TVStatus.away is nil whenever the input isn't known), so nothing here is a guess. A glyph alone
                            // over a live bar said neither where the TV was nor what the bar was of (gate A on r32, M6).
                            if !unreachable, let a = away, a != .off {
                                WordsInTurn(text: reaching ?? a.line, alignment: .center) {
                                    Text($0).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.7)).lineLimit(1).minimumScaleFactor(0.8)
                                }
                                    .padding(.horizontal, 12)
                                    .modifier(AfterBlack())
                            }
                            // Out of reach, said in words where he is looking (whole-app review 12-11: a black box with a
                            // glyph and every key grey said nothing). Asleep or off, the wake key says the rest.
                            // Gone with the glyph, before the picture under them is there to be read through them.
                            if unreachable { Group {
                                // One phrase for out of reach everywhere, in his terms (12-16 reviews: four wordings, two of them plumbing); the
                                // reason is Settings › Connection's.
                                Text(TVModel.unreachedWord)
                                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.85).padding(.horizontal, 12)
                                // The one way on (12-16 reviews: a dead end): Settings, where Connection leads. Only while the Mac
                                // is what's quiet: with the Mac answering, its address is not the fault, and the way on is at the TV.
                                if model.reachable {
                                    Text("Is it on, and on Wi-Fi?")
                                        .font(.footnote).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center).padding(.horizontal, 12)
                                } else {
                                    Button { model.tick(); model.tab = 9 } label: {
                                        Text("Connection settings").font(.footnote.weight(.semibold)).foregroundStyle(TVLook.accent)
                                            .padding(.horizontal, 14).frame(minHeight: 44).contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }.modifier(AfterBlack()) }
                        }
                        // Out of the way of a note: the note is laid over the picture's middle, where these are, and the
                        // glyph showed through "The TV is still on PlayStation 5" (gate A on r32, M2).
                        .modifier(UnderNote())
                    }
                    .clipShape(RoundedRectangle(cornerRadius: TVLook.card, style: .continuous))
                    .transition(.modifier(active: BlackTurn(p: 0), identity: BlackTurn(p: 1)))
                }
            }
            // The one curve of the page's turn, with the keys, the pad and the wall.
            .settledAnimation(PictureTurn.curve, value: dark, evenQuiet: true)
            // What a press came to, over the middle of the picture: no key is there (NoteBubble).
            .overlay { NoteBubble().padding(.horizontal, 14) }
            // One door each way: the eye at the picture's corner hides it, and the one key on the hidden picture shows it.
            // A held menu on the picture offered both a second time (the 2026-11-10 logic pass).
            .opacity(model.flickHandoff ? 0 : 1)
            // Laid out first, at the full width, so the bar or a player coming in under it never shrinks it, and a flick's
            // screen moving onto it lands where it stays.
            .layoutPriority(1)
    }
    // Asleep, one big way to wake it over the pad, which wakes it too.
    var wakeShown: Bool { asleep || away == .off }
    @ViewBuilder var wake: some View {
        // The television off with the box still up is the same key, in the same place: it turns the television on.
        if wakeShown {
            // The same ask as Power's by the Remote's name and the lip's Wake key (TVModel.pressPower): one send, one hold
            // (10 s for the box, 25 s for a television that has to come on, 40 s once it says it is coming), and one way of
            // saying it didn't come, the note "The TV is still asleep". The ring kept a timer, words and a send of its own,
            // so the same failure was said on the ring by one key and as a note by the other (gate B on r31, 8, and r32, P2).
            Button {
                #if os(iOS)
                HitchLog.shared.note("wake pressed")
                #endif
                model.pressPower(.on)
            } label: {
                // The whole ring is the key: the glyph over the words, never cut. "Waking the TV…" with the light running round
                // it from the press until the TV is on, or the note that it isn't.
                let waking = model.powerAsk?.want == .on
                Group {
                    GeometryReader { g in
                        let d = min(g.size.width, g.size.height)
                        VStack(spacing: d * 0.04) {
                            Image(systemName: "power").font(.system(size: max(16, d * 0.16), weight: .semibold))
                            WordsInTurn(text: waking ? "Waking the TV…" : "Wake the TV", alignment: .center) {
                                Text($0).font(.system(size: max(12, min(20, d * 0.12)), weight: .semibold))
                                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
                            }
                        }
                        .padding(d * 0.12)
                        .frame(width: d, height: d)
                        .overlay { if waking { LoadingRing(radius: d / 2) } }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .contentShape(Circle())
                .animation(.easeOut(duration: 0.2), value: waking)
            }
            .buttonStyle(.plain).glassEffect(.regular.interactive(!unreachable), in: Circle()).accessibilityLabel("Wake the TV")
            .outDim(unreachable)
            .transition(.padTurn)
        } else if away != nil, !unreachable {
            TelevisionKey().transition(.padTurn)
        }
    }
    // The two rows of keys, on the Remote's one column: five equal places across exactly the column's width, the keys
    // sized to it (never five fixed keys spread wider than the picture above them, as on his folded phone, 2026-11-11:
    // "look at the controls fucked"), each key over the one below it. The outer keys' edges are the column's edges.
    func keys(_ grid: RemoteGrid, transport: Bool = true) -> some View {
        VStack(spacing: 12) {
            // Power joins the top row like a real remote's, rather than sitting alone under everything.
            HStack(spacing: 0) {
                // While the big wake key is up in the pad's ring, these step back, dimmed in their places: one way to wake the
                // TV on the page, and nothing lit that does nothing (tv-pass-1122).
                // One order everywhere: Back, the keyboard key, Home, Menu (the board's row and the pad's corners).
                GlassKey(icon: "arrow.uturn.backward", label: "Back", key: "back", size: grid.key).sleepDim(wakeShown).slot()
                // Lit while typing; typing begins at its touch-down.
                KeyboardKey(size: grid.key, wants: wantsText)
                .sleepDim(wakeShown)
                .slot()
                GlassKey(icon: "house.fill", label: "Home", key: "home", size: grid.key).sleepDim(wakeShown).slot()
                GlassKey(icon: "line.3.horizontal", label: "Menu", key: "menu", size: grid.key).sleepDim(wakeShown).slot()
            }
            // Typing takes the transport's room, in every posture: folded the keyboard sliced it in half, and upright it sat
            // across the hinge (Remote gate 4).
            // Only with something on to play: idle on the home screen, five transport keys did nothing.
            // The one transport, the same as Playing's, on the top row's five places.
            // Never under Mint's own player, online or dimmed out of reach: one condition in every state (gate, 2026-11-11).
            // Open upright it's under the scrub bar in the picture's pane instead (2026-11-14), so the pad and this one row
            // have the whole lower pane.
            // Its row is always there (open flat and folded sideways too, gate on 05e457f: idle and Mint dropped the keys
            // into its place and the pad slid 20 pt): Mint's own keys while a song is what's on, dimmed and still idle.
            if transport && !lay {
                // One row, Mint's keys or the TV's changing in their places on the turn's curve (Transport.rows).
                Transport(glow: session || musicShown, size: grid.key, playSize: grid.play, idle: !session, playing: songKeys)
                .frame(height: grid.play)
                .opacity(model.flickHandoff ? 0 : 1)
            }
            // No volume here: the TV refuses volume over HDMI, so only its own remote can change it.
        }
        // Five places of a key and a gap each: the first and last keys' edges land on the column's.
        .frame(width: grid.width + grid.gap)
        // Laid out at exactly the column's width, so a column as wide as its room never pushes the keys past its edge
        // (folded sideways and typing upright, Menu and ⏭ sat 13 pt from the right edge, gate 2026-11-11).
        .padding(.horizontal, -grid.gap / 2)
        // The TV's status is never set inside an animation, so the row came and went in one frame as something started
        // or ended on the TV. It fades, like the lines under the picture (the 2026-11-10 motion pass), the first reading's
        // turn included (gate A on r22, A).
        .settledAnimation(PictureTurn.curve, value: session, evenQuiet: true)
    }
    // The pad with volume, across the column's whole width: − and + at the column's two edges (over the first and last
    // keys of the row below) with the pad between them and a slim level bar under it; or, where the column is tall, the
    // pad as wide as the column with − bar + on a row under it. The pad is the ring that fits the height it's given.
    // The pad on its row, as big as the row allows (volume went, 2026-11-24: "idc abt volume in tv app").
    func padRow(_ grid: RemoteGrid) -> some View {
        let d = min(grid.pad, grid.width)
        return pad.frame(width: d, height: d).frame(width: grid.width)
    }
    // The pad, dimmed while the TV can't be reached. Asleep, its keys step back and the wake button sits in the empty ring.
    var pad: some View {
        DPad(bare: asleep || away != nil).outDim(unreachable).keysStill(asleep || away != nil)
            .overlay { wake }
            .settledAnimation(PictureTurn.curve, value: asleep || away != nil, evenQuiet: true)
    }
    // Only when the music is what's on: a song's player beside a film's was two now-playings on one TV.
    // Dimmed and out of reach with every other key while the TV can't be reached (its ▶ stayed bright and live, r32).
    // Not from the status kept from last time: opening, the cached song's player showed under "Connecting…" and went a
    // moment later, the send bar jumping up after it (r34). It comes in with the TV's first answer, if it's on.
    // Opening on a recent kept reading of a song that was on, the song's keys and bar stand from the first frame with the
    // kept cover and its name, as a kept episode's do: the home row under the kept cover read as paused, and the bar and
    // then the keys turned in two more steps once the first reading came (gate A on r20, blocker 2: upright 12.582 and
    // 12.847 s, folded 9.495 and 10.6 s). The first reading then turns only what it changes.
    var musicShown: Bool { (!model.staleStatus && model.musicIsCurrent) || model.keptSongOn }
    // The song's state for its keys, while a song's keys are shown: the kept reading's own word before the first fresh one.
    var songKeys: Bool?? {
        guard musicShown, let m = model.nowMusic else { return nil }
        return .some(model.songShownPlaying(m))
    }
    @ViewBuilder var music: some View {
        if musicShown, let m = model.nowMusic {
            Transport(playing: .some(model.songShownPlaying(m))).outDim(unreachable).transition(.opacity)
        }
    }
    // What hangs under the picture, with its spacing: the bar's place, always there. The picture never changes size as
    // something starts.
    static let underRoom: CGFloat = barSlot + 14
    // Open upright, the transport's keys in the picture's pane: 64 pt (the least a key is), ⏯ a little bigger, on the
    // column's five places, so each sits over the key under it across the fold.
    static let upperKey: CGFloat = 64, upperPlay: CGFloat = 72
    func upperGrid(_ width: CGFloat) -> RemoteGrid {
        var g = RemoteGrid.keys(width, maxKey: Self.upperKey)
        g.play = min(g.play, Self.upperPlay)
        return g
    }
    // The transport's row, Mint's keys while a song is what's on, dimmed and still while nothing is.
    func transportRow(_ grid: RemoteGrid) -> some View {
        // Idle: still there, dimmed and still, so no key ever moves when something starts (tv-pass-1122). One row, Mint's
        // keys or the TV's changing in their places on the turn's curve, ⏯ shared (Transport.rows).
        Transport(size: grid.key, playSize: grid.play, idle: !session, playing: songKeys)
        // A song's keys for a film's (or back) as the picture turns, on its curve: the transport switched over the old picture
        // a frame before anything else moved (gate A on r9, A: remote-cycle 56.205 s).
        .settledAnimation(PictureTurn.curve, value: musicShown, evenQuiet: true)
        .frame(width: grid.width + grid.gap).padding(.horizontal, -grid.gap / 2)
        // Power pressed with the TV on: dimmed in their places from the press, as they will be once it sleeps, and back
        // with the note if it doesn't. The pause key and the bar stood bright under "Turning off…" (gate A on r31 and r32).
        .sleepDim(turningOff)
        .opacity(model.flickHandoff ? 0 : 1).outDim(unreachable)
    }
    // Asked off by Power and not asleep yet.
    var turningOff: Bool { model.powerAsk?.want == .off }
    // Open flat, the left pane: the picture with what's on written on it and the bar at its foot (as in every posture),
    // the transport under it at its width, the apps at the pane's foot; the room over is shared between the gaps, never
    // one band (gate on 528c3f6). The pane ignores the keyboard: typing, the transport and the apps fade where they are
    // and the picture stays put, its bar above the keyboard.
    func side(apps: Bool) -> some View {
        PictureColumn(spacing: 14, lines: nil, leading: panes) {
            picture(closable: true)
                .overlay { pictureWords(bar: true) }
                .overlay(alignment: .bottom) { typeField }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { flatPic = $0; RemoteTyping.shared.pic = $0; logFlat("pic") }
                .columnRole(.picture)
            Spacer(minLength: 0)
            GeometryReader { g in
                transportRow(upperGrid(g.size.width)).frame(width: g.size.width, height: Self.upperPlay)
            }
            // Typing, it steps away in typing's dissolve.
            .frame(height: Self.upperPlay).modifier(AwayWhileTyping())
            .columnRole(.aligned)
            Spacer(minLength: 0)
            if apps, model.status?.apps?.isEmpty == false {
                AppTiles(maxRows: 2, least: AppTiles.widest)
                    .outDim(unreachable).keysStill(lay)
                        // Typing, they go with the pad (gate on 3ddc7a8: tiles showed through the keyboard open flat).
                    .modifier(AwayWhileTyping())
                    .columnRole(.aligned)
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 16)
        .ignoresSafeArea(.keyboard)
    }
    // The pad and the keys, the second column wherever the Remote has two.
    // Its width is the Remote's column: a remote's width at most (380 pt), and open upright, where the picture's pane
    // is above it, the picture's own width, so the keys' edges are the picture's, the bar's and the episode line's. The
    // pad is never wider than the keys under it.
    private var keysColumn: some View {
        GeometryReader { geo in
            // The pad as big as the pane allows over one row of four keys (power is by the page's name, the transport under
            // the picture). The pane ignores the keyboard: typing, the pad fades where it is, and the keys with the type bar
            // over them rise with the keyboard (its height is `kb`, set on the keyboard's own move).
            let grid = RemoteGrid.fit(width: geo.size.width, height: geo.size.height, transport: false)
            VStack(spacing: 14) {
                // Typing, the pad fades where it is (scaled to fit it was a 45 pt miniature, too small to press, gate on
                // c6da256); the type bar and keys rise with the keyboard.
                // Typing in place: the pad and keys stay where they are and the keyboard covers what it covers; the field is
                // on the picture's foot in the other pane (side).
                Group {
                    padRow(grid).frame(maxHeight: .infinity)
                    // Out of reach they dim with the pad, as in one column: open flat they stood lit under a dark picture.
                    keys(grid, transport: false).outDim(unreachable)
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { flatPad = $0; logFlat("pad") }
                #if os(iOS)
                .overlay(alignment: .topLeading) { if TypingLog.on { TypingProbe().frame(width: 1, height: 1) } }
                #endif
                .modifier(AwayWhileTyping())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Typing, the keys still wanted at the top of the pad's pane, as folded sideways.
            .overlay(alignment: .top) {
                TypingKeys(width: geo.size.width - 12).frame(height: TypingKeys.height(geo.size.width - 12)).modifier(ShownWhileTyping())
            }
        }
        .padding(.horizontal, 6).padding(.bottom, 16)
        // Open flat the pane's container slid up to 49 pt for the keyboard's room (round 2's probe): it ignores it.
        .ignoresSafeArea(.keyboard)
        .modifier(KeysArrive(gate: keysGate))
    }
    // Open upright: one column, picture above the fold and the keys under it, in every state, typing included.
    // Read as typing begins and kept while it lasts: the app's pane reading flipped to two panes as the keyboard took the
    // height, and the page went side by side (CI 1180364 and 5767dcc, type-portrait).
    // The posture as PaneReader reads it (a keyboard can't change that any more): the latch kept from before typing had
    // kept the one-column upright board on an open-flat window after a fold (gate on 04a1938: a 60 pt picture).
    var stackedUpright: Bool { size == .regular && !panes }
    // The pane reading as last seen with no keyboard up. The keyboard only ever turns one column into two (it takes
    // height), never two into one, so a change to one column is always taken and a change to two only while not typing
    // (CI d0327e7: going by the keyboard's own notice let the flip through, the notice coming after it).
    @State private var calmPanes = false
    @State private var calmSet = false
    @State private var calmWidth: CGFloat = 0
    @State private var windowWidth: CGFloat = 0
    @State private var windowHeight: CGFloat = 0
    // Where the fold runs across this view open upright, in its own space: the hinge's own region when the system reports
    // it, otherwise the middle of the screen, 40 pt wide (about the crease's width).
    static func crease(in g: GeometryProxy) -> CGRect {
        #if os(iOS)
        let top = g.frame(in: .global).minY
        if #available(iOS 27.1, *), let r = g.reservedRegions(kind: .division, options: .includeInactive).first?.frame, r.width > r.height {
            keepCrease(r.minY + top, r.height)
            return CGRect(x: 0, y: r.minY - 4, width: g.size.width, height: r.height + 8)
        }
        // The hinge's region as last reported on this screen, while the system hasn't reported it yet: it comes a few
        // layouts after the first frame, and the board is only laid out again when something else changes it, so on every
        // cold open the pad was laid out for a guessed crease and stepped 10-19 pt down with the TV's first answer (gate A
        // on r7, co-mont: Back 355 → 374).
        if let k = keptCrease() { return CGRect(x: 0, y: k.minY - top - 4, width: g.size.width, height: k.height + 8) }
        let mid = UIScreen.main.bounds.height / 2 - top
        return CGRect(x: 0, y: mid - 20, width: g.size.width, height: 40)
        #else
        return CGRect(x: 0, y: g.size.height / 2 - 20, width: g.size.width, height: 40)
        #endif
    }
    #if os(iOS)
    // The hinge's band in screen points, by the screen's size, kept between launches.
    static var creaseKey: String { let b = UIScreen.main.bounds; return "remote.crease.\(Int(b.width))x\(Int(b.height))" }
    static var creaseSeen: [Double]?
    static func keepCrease(_ y: CGFloat, _ h: CGFloat) {
        let v = [Double(y), Double(h)]
        guard creaseSeen != v else { return }
        creaseSeen = v
        UserDefaults.standard.set(v, forKey: creaseKey)
    }
    static func keptCrease() -> CGRect? {
        if creaseSeen == nil, let v = UserDefaults.standard.array(forKey: creaseKey) as? [Double], v.count == 2 { creaseSeen = v }
        guard let v = creaseSeen, v.count == 2 else { return nil }
        return CGRect(x: 0, y: v[0], width: 0, height: v[1])
    }
    #endif
    // The Remote's board, folded, folded sideways and open upright (Richard, 2026-11-29: no top strip on the Remote; one
    // full-width picture with what's on written on it, one pause, a much bigger pad). Every piece is one view placed by
    // frame, at rest and while typing, so typing in and out moves things rather than swapping layouts: the picture is one
    // picture that moves and resizes (gate on a1335d5: two pictures crossfaded, tiles drew over it for a frame), the four
    // keys by the pad become the row under the type bar, and the pad, the transport and the apps fade where they are.
    // While typing the page keeps the system's keyboard room, and the switch rides the keyboard's own show and hide
    // (`lay`), so the field and keys rise and fall with it.
    struct BoardFrames {
        var pic = CGRect.zero, pad = CGRect.zero, transport = CGRect.zero, apps = CGRect.zero, field = CGRect.zero
        // Typing's keys, at the top of the pad's place.
        var typeKeys = CGRect.zero
        var keys = Array(repeating: CGRect.zero, count: 4)
        var grid = RemoteGrid.keys(300), appsWidth: CGFloat = 300, appsRows = 1
        func shifted(_ dy: CGFloat) -> BoardFrames {
            var f = self
            f.pic.origin.y += dy; f.pad.origin.y += dy; f.transport.origin.y += dy; f.apps.origin.y += dy; f.field.origin.y += dy
            f.keys = keys.map { $0.offsetBy(dx: 0, dy: dy) }
            return f
        }
        // The four keys' places in a row, left to right: Back, the keyboard key, Home, Menu, so the two on the pad's left
        // go left and the two on its right go right, none crossing another (gate on 528c3f6: the keyboard key ran over Home).
        static func inRow(_ slots: [CGRect]) -> [CGRect] { [slots[0], slots[2], slots[1], slots[3]] }
    }
    // At rest. Folded and open upright: the picture the column's width (above the fold open upright), the pad under it
    // with Back and Home at its top corners and the keyboard key and Menu at its foot, the transport, then a row of apps.
    // Folded sideways: the picture and the apps left, the pad and the transport right. Power is beside the page's name.
    func restFrames(_ W: CGFloat, _ H: CGFloat, crease: CGRect?, beside: Bool, clear: CGFloat? = nil) -> BoardFrames {
        var f = BoardFrames()
        let g: CGFloat = 12, foot: CGFloat = 10
        let n = AppTiles.apps(model.status?.apps).count
        if beside {
            let top: CGFloat = 8
            // Folded sideways the pad's corners would cost it width: the four keys are a row under the transport instead.
            let lw = (W - 40 - 20) / 2, lx: CGFloat = 20, rx = 20 + lw + 20
            let one = AppTiles.plan(width: lw, apps: n, maxRows: 1, least: AppTiles.narrowest)
            let two = AppTiles.plan(width: lw, apps: n, maxRows: 2, least: AppTiles.narrowest)
            let picFull = lw * 9 / 16
            // Two rows of apps where the picture keeps its full width over them (the room left of the pad is tall now the
            // strip has gone); else one.
            let ap = top + picFull + g + two.height + foot <= H ? two : one
            // The picture ends above the keyboard and its keys row, at rest as while typing, so typing changes nothing above
            // the keyboard and the picture stays (rework spec 1202, 5.4: "shrink the sideways picture if it touches").
            let fits = clear.map { max(90, $0 - top) } ?? .infinity
            let picH = max(0, min(picFull, H - top - foot - g - ap.height, fits)), picW = picH * 16 / 9
            f.pic = CGRect(x: lx + (lw - picW) / 2, y: top, width: picW, height: picH)
            f.apps = CGRect(x: lx, y: H - foot - ap.height, width: lw, height: ap.height); f.appsWidth = lw; f.appsRows = ap.rows
            f.grid = RemoteGrid.keys(lw, maxKey: 56); f.grid.play = min(f.grid.play, 64)
            let tp = f.grid.play, kk: CGFloat = 52
            let keysY = H - foot - kk
            f.transport = CGRect(x: rx + (lw - f.grid.width) / 2, y: keysY - g - tp, width: f.grid.width, height: tp)
            let P = max(100, min(lw, f.transport.minY - g - top))
            f.pad = CGRect(x: rx + (lw - P) / 2, y: top, width: P, height: P)
            let step = (lw - kk) / 3
            f.keys = BoardFrames.inRow((0..<4).map { CGRect(x: rx + CGFloat($0) * step, y: keysY, width: kk, height: kk) })
            f.typeKeys = CGRect(x: rx, y: top, width: lw, height: TypingKeys.height(lw))
            return f
        }
        let x0: CGFloat = 20, right: CGFloat = crease == nil ? 14 : 20
        let w = min(W - x0 - right, 640), cx = x0 + (W - x0 - right - w) / 2
        if let c = crease {
            // Open upright the picture goes edge to edge, the page's whole width, and the pad sits lower to make room
            // (Richard, 2026-12-02: "edge to edge", "the pad may sit lower"). The pad, the transport and the keys start
            // under the picture, and under the fold if the picture ends above it. The page's name and its keys are in the
            // system's top bar here (Page), so the whole height under the fold is the pad's: about 280 pt, its keys
            // beside its corners, the transport under it (gate on a3b1645: "about 300 upright").
            // The four keys are bigger than flat's and stand in the columns of the transport's outer two, so all nine read as
            // one set across the page: at 64 pt off the pad's corners they were small circles in two empty bands. A row of
            // their own under the pad, as flat has, would cost the pad: the height under the fold is all spoken for (about
            // 350 pt, a 267 pt pad), and a row of keys would leave it 190.
            let top: CGFloat = 8, k: CGFloat = 76, low: CGFloat = 6
            // The transport as big as folded's, near enough (whole-app review 12-11: 51/60 pt upright against 63/75 folded,
            // the smallest keys in his main posture); the pad gives up about 12 pt for it.
            f.grid = RemoteGrid.keys(w, maxKey: 64); f.grid.play = min(f.grid.play, 72)
            let tp = f.grid.play
            f.pic = CGRect(x: 0, y: top, width: W, height: W * 9 / 16)
            let y0 = max(f.pic.maxY + g, c.maxY + 6)
            f.typeKeys = CGRect(x: cx, y: y0, width: w, height: TypingKeys.height(w))
            let avail = H - low - y0
            let P = max(110, min(w - 2 * (k + 12), avail - g - tp, 320))
            let extra = max(0, avail - (P + g + tp)) / 3
            f.pad = CGRect(x: cx + (w - P) / 2, y: y0 + extra, width: P, height: P)
            f.transport = CGRect(x: cx + (w - f.grid.width) / 2, y: f.pad.maxY + g + extra, width: f.grid.width, height: tp)
            f.apps = CGRect(x: cx, y: f.transport.maxY, width: w, height: 0); f.appsWidth = w; f.appsRows = 0
            let kl = min(f.pad.minX - 12 - k, f.transport.minX + f.grid.key / 2 - k / 2)
            let kr = max(f.pad.maxX + 12, f.transport.maxX - f.grid.key / 2 - k / 2)
            f.keys = [CGRect(x: kl, y: f.pad.minY, width: k, height: k), CGRect(x: kr, y: f.pad.minY, width: k, height: k),
                      CGRect(x: kl, y: f.pad.maxY - k, width: k, height: k), CGRect(x: kr, y: f.pad.maxY - k, width: k, height: k)]
            return f
        }
        // Folded: the picture the column's width, the pad under it as big as the height allows (about 280 pt, gate on
        // a3b1645; it was 212, held to the column's width by Back and Home beside it), the transport under the pad. The four
        // keys sit off the ring's four diagonals, where a round pad leaves its square's corners free, so the pad takes the
        // column's width less a little rather than less two keys. No row of apps here (Richard, 2026-11-29: a much bigger
        // pad); the apps are one key by the page's name (RemoteAppsKey).
        let top: CGFloat = 4, k: CGFloat = 52, kg: CGFloat = 6
        f.grid = RemoteGrid.keys(w, maxKey: 64); f.grid.play = min(f.grid.play, 76)
        let tp = f.grid.play
        f.pic = CGRect(x: cx, y: top, width: w, height: w * 9 / 16)
        let y0 = f.pic.maxY + g
        f.typeKeys = CGRect(x: cx, y: y0, width: w, height: TypingKeys.height(w))
        let avail = H - foot - y0
        // The block the pad and its diagonal keys take: the ring, and each key's far edge past it.
        let reach: CGFloat = (k / 2 + kg) * 0.7071 + k / 2
        let P = max(110, min((w - 2 * reach) / 0.7071, (avail - g - tp - 2 * reach) / 0.7071, 300).rounded(.down))
        let block = max(P, P * 0.7071 + 2 * reach)
        let extra = max(0, avail - (block + g + tp)) / 3
        let mid = CGPoint(x: cx + w / 2, y: y0 + extra + block / 2)
        f.pad = CGRect(x: mid.x - P / 2, y: mid.y - P / 2, width: P, height: P)
        f.transport = CGRect(x: cx + (w - f.grid.width) / 2, y: y0 + extra + block + g + extra, width: f.grid.width, height: tp)
        f.apps = CGRect(x: cx, y: f.transport.maxY, width: w, height: 0); f.appsWidth = w; f.appsRows = 0
        // Back top left, Home top right, the keyboard key bottom left, Menu bottom right.
        let d = (P / 2 + kg + k / 2) * 0.7071
        f.keys = [(-1, -1), (1, -1), (-1, 1), (1, 1)].map { sx, sy in
            CGRect(x: mid.x + CGFloat(sx) * d - k / 2, y: mid.y + CGFloat(sy) * d - k / 2, width: k, height: k)
        }
        return f
    }
    // One of the four keys by the pad: Back, Home, the keyboard key (lit while typing), Menu.
    @ViewBuilder func boardKey(_ i: Int, _ size: CGFloat) -> some View {
        switch i {
        case 0: GlassKey(icon: "arrow.uturn.backward", label: "Back", key: "back", size: size).sleepDim(wakeShown)
        case 1: GlassKey(icon: "house.fill", label: "Home", key: "home", size: size).sleepDim(wakeShown)
        case 2:
            KeyboardKey(size: size, wants: wantsText)
            .sleepDim(wakeShown)
        default: GlassKey(icon: "line.3.horizontal", label: "Menu", key: "menu", size: size).sleepDim(wakeShown)
        }
    }
    // What's on, written on the picture: its name and line at the top, the bar with its times at the foot. Not while typing.
    @ViewBuilder func pictureWords(bar: Bool) -> some View {
        let now = TVNow.read(model)
        // Power pressed, what was asked for is what's written, whatever was on ("Turning off…").
        let asked = model.powerAsk?.words != nil
        // The television off or on another input with a film still up on the box: the film keeps its name on the dark
        // picture, over its bar, which stays (designer review 11-10: a film left paused for the PlayStation keeps its bar
        // and keys, and Play brings the TV back). "On PlayStation 5" in the middle says where the TV is, the name says what
        // the bar is of. The bar alone, with no name, was a live bar of nothing he could see (gate A on r32, M6).
        // With a throw under way it is the thrown film's name, by itself: the bar is of nothing yet, and the film left paused on
        // the box is not what the television is being brought over for (gate B on r33, N7: "Heat" over another film's start).
        let thrown = model.starting.flatMap { $0.failed || ($0.played && !$0.landed) ? nil : $0 }
        let awayFilm = away != nil && thrown == nil && model.videoIsCurrent ? model.status?.session.flatMap { $0.showName.isEmpty ? nil : $0 } : nil
        let awayLine: String? = awayFilm.flatMap { f in f.episodeLine ?? f.seasonEpisode.map { "S\($0.season) E\($0.episode)" } ?? f.channel }
        // Away with nothing the reading names: no bar.
        let bare = away != nil && awayFilm == nil
        let named = (([.video, .music, .starting].contains(now.kind) || asked) && !dark) || awayFilm != nil || (away != nil && thrown != nil)
        ZStack {
            if named {
                // The words change with the picture, not before it: "Heat" and its times were written over the last show's art
                // while Heat's poster loaded (gate A on r8, A: 21.645 s upright, 26.303 s folded). Held while the picture
                // waits for its new art (PictureTurn), at most 1.5 s.
                // Away, the same two lines the film had lit (TVNow's), so going dark changes neither.
                // A start's own step as its line, never the episode line of what was on before it.
                HeldWords(title: awayFilm?.showName ?? now.title,
                          line: awayFilm != nil ? awayLine : asked ? nil : thrown != nil ? now.line : model.status?.session?.episodeLine ?? now.line)
                .skipDim(now.kind == .music)
                .foregroundStyle(.white).shadow(color: .black.opacity(0.5), radius: 4)
                .padding(.horizontal, 14).padding(.top, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(alignment: .top) { LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom).frame(height: 64) }
                // Coming on with what's on (idle to an episode) or going with it, as the words do between two titles: in over
                // the turn's second half, out over its first. A plain fade from the turn's first frame printed the name faintly
                // over the home screen's untouched picture for a frame before the picture began (r17 remote-cycle folded
                // 42.122 s).
                .transition(.wordsTurn)
            }
            if bar && session && !musicShown {
                progress.padding(.horizontal, 14)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .background(alignment: .bottom) { LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom).frame(height: 70) }
                    // Typing, the field takes the bar's place on the picture's foot (gate on 4b26cb8: the title stays).
                    .modifier(AwayWhileTyping())
                    // The television off or on another input: the bar stays under the film's name (awayFilm, above), and
                    // goes only when the reading has no name to put with it. Out and back on the turn's curve, in its place
                    // (nothing under the picture moves for it).
                    // Turning off, dimmed with the transport's keys (transportRow).
                    .modifier(TurnOpacity(p: bare ? 0 : turningOff ? Self.dim : 1))
                    .settledAnimation(PictureTurn.curve, value: bare, evenQuiet: true)
                    .settledAnimation(PictureTurn.curve, value: turningOff, evenQuiet: true)
            }
            // A song gets its bar on the picture's foot too, as a video does (backlog 5; gate B on r2: no bar for a song on
            // the Remote in any posture). Mint can't be moved from here, so it only shows.
            // Opening on an old kept reading, its bar waits for the first fresh one, as a kept episode's does (VideoProgress):
            // an old kept face is the same face for a song and a film (gate A on r22, A).
            if bar && musicShown, !model.keptOld, let m = model.nowMusic, m.duration > 0 {
                MusicProgress(music: model.barMusic(m)).padding(.horizontal, 14).padding(.bottom, 4)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .background(alignment: .bottom) { LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom).frame(height: 70) }
                    .modifier(AwayWhileTyping())
                    .transition(.turnFade)
            }
        }
        // Always the picture's whole size, whatever is in it: with nothing written on it (the home screen) the layer was an
        // empty point in the middle, and the words coming in grew it from there, so the name was drawn inset and cut
        // ("ple Song", "· Episode Two") for a frame or two (gate A on r7, rc-song and real-rc-a).
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: TVLook.card, style: .continuous))
        .allowsHitTesting(bar && session && !musicShown && !bare && !turningOff)
        // On the turn's own curve, as the picture and the bar: on a quicker ease-out the words came up a frame ahead of the
        // picture on idle to episode and home to song (gate brief r12, A). The first reading after opening too (evenQuiet).
        .settledAnimation(PictureTurn.curve, value: named, evenQuiet: true)
        // And a song's bar coming in with the first fresh reading after an old kept one, on the same curve.
        .settledAnimation(PictureTurn.curve, value: model.staleStatus, evenQuiet: true)
    }
    func board(_ g: GeometryProxy, crease: CGRect?, beside: Bool = false) -> some View {
        // The board ignores the keyboard: its size is the screen's, and the keyboard's height (`kb`) is the one input that
        // moves, on the keyboard's own curve. Typing, the page's name steps aside and the board grows upward by `dy`; the
        // pieces that only fade keep exactly their places on screen.
        // The size it lays out from is the tallest it has been at this width: a keyboard only ever takes height, so where
        // the keyboard's room still reaches the Remote (open, the page under it went 635 to 405 pt, gate on c5b8a1a) no
        // piece moves for it. A new width (a fold, a turn) starts afresh.
        let W = g.size.width
        let H = abs(W - tallW) < 1 ? max(g.size.height, tallH) : g.size.height
        let rest = restFrames(W, H, crease: crease, beside: beside, clear: beside ? sidewaysClear(g) : nil)
        let f = rest
        let kbTop = RemoteTyping.shared.keyboardTop
        TypingLog.note("frame typing=\(typing) \(Int(W))x\(Int(H)) kbTop=\(kbTop.isFinite ? Int(kbTop) : -1) pic=\(Int(f.pic.minX)),\(Int(f.pic.minY)) \(Int(f.pic.width))x\(Int(f.pic.height)) pad=\(Int(f.pad.minX)),\(Int(f.pad.minY)) key0=\(Int(f.keys[0].minX)),\(Int(f.keys[0].minY))")
        return ZStack(alignment: .topLeading) {
            // Typing in place (rework spec 1202, 5.4): nothing above the keyboard changes frame. The field fades in on the
            // picture's foot, inside it; the system's keyboard comes up by its own move and covers the pad and transport
            // (the Remote ignores its room); the keys still wanted ride on the keyboard's own toolbar (TypeBar).
            picture(closable: true)
                .overlay { pictureWords(bar: true) }
                // Folded sideways it is sized to end above the keyboard and its keys row (restFrames), so it stays while
                // typing, the field on its top edge (gate on a3b1645: hidden, the picture was lost).
                .frame(width: f.pic.width, height: f.pic.height)
                // The field on the picture itself, at its foot: placed by an anchor from the Remote's root, it hung 45 pt
                // off the picture on the cover display (gate on 3ddc7a8). The one UIKit field moves into whichever is shown.
                .overlay(alignment: .bottom) { typeField }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { RemoteTyping.shared.pic = $0 }
                .position(x: f.pic.midX, y: f.pic.midY)
            Group {
                pad.frame(width: rest.pad.width, height: rest.pad.height).position(x: rest.pad.midX, y: rest.pad.midY)
                transportRow(rest.grid)
                .position(x: rest.transport.midX, y: rest.transport.midY)
                if rest.appsRows > 0 {
                    AppTiles(maxRows: rest.appsRows, least: AppTiles.narrowest, width: rest.appsWidth)
                        .frame(width: rest.apps.width)
                        .outDim(unreachable)
                        .position(x: rest.apps.midX, y: rest.apps.midY)
                }
            }
            // Typing, they step away in the dissolve (RemoteTyping), and the keyboard comes up over the empty place.
            .modifier(AwayWhileTyping())
            .modifier(UnderEpisodes())
            Group {
                ForEach(0..<4, id: \.self) { i in
                    boardKey(i, rest.keys[i].width).frame(width: rest.keys[i].width, height: rest.keys[i].height)
                        .position(x: rest.keys[i].midX, y: rest.keys[i].midY)
                }
            }
            // Typing, the keys by the pad step away with it (opacity only, frames unchanged).
            .modifier(AwayWhileTyping())
            .outDim(unreachable)
            .modifier(UnderEpisodes())
            .modifier(KeysArrive(gate: keysGate))
            // Typing, the keys still wanted (left, right, OK, Back, Done) in the pad's place, at the top of it: under the
            // picture folded and open upright, at the top of the pad's column folded sideways. They never move.
            TypingKeys(width: rest.typeKeys.width)
                .frame(width: rest.typeKeys.width, height: rest.typeKeys.height)
                .position(x: rest.typeKeys.midX, y: rest.typeKeys.midY)
                .modifier(ShownWhileTyping())
        }
        #if os(iOS)
        // The build's check of what is drawn while typing comes and goes: where this spot really is on screen, every frame,
        // and any view above it in mid-move (TypingLog only).
        .overlay(alignment: .topLeading) { if TypingLog.on { TypingProbe().frame(width: 1, height: 1) } }
        #endif
        .frame(width: W, height: H, alignment: .top)
        .onChange(of: g.size, initial: true) { _, s in
            // While typing the height at this width is held: after a fold and an unfold with the keyboard up it grew 14 pt
            // and the pad and keys moved (gate on 6cdebd4). A new width (the fold itself) is always taken.
            if abs(s.width - tallW) >= 1 { tallW = s.width; tallH = s.height } else if !typing { tallH = max(tallH, s.height) }
        }
    }
    // Folded sideways: how far down the board the picture may reach and still end above the keyboard and its keys row,
    // with 8 pt of air (the keyboard's reach as last measured at this screen size, about 60 % of the height before then).
    func sidewaysClear(_ g: GeometryProxy) -> CGFloat {
        #if os(iOS)
        let screen = UIScreen.main.bounds.height
        // Measured on the Duo's folded display sideways: 241 of 466 (the keyboard and its keys row, no suggestions bar).
        let reach = Self.keyboardReach[Self.screenKey] ?? Self.defaultReach(screen)
        return screen - reach - 8 - g.frame(in: .global).minY
        #else
        return .infinity
        #endif
    }
    @State private var tallW: CGFloat = 0
    @State private var tallH: CGFloat = 0
    @State private var onScreenNow = false
    // The TV's own field wants text: the bridge's word, or the build's stand-in ("-tvWantsText YES", after 4 s).
    @State private var fakeWants = false
    var wantsText: Bool { model.status?.text == true || fakeWants }
    // The field, on the picture's foot: in with a 120 ms fade, out the same way. Never moves anything else.
    // The field, on the picture's foot (its top edge folded sideways, where the keyboard's toolbar reaches over the foot):
    // in with a 120 ms fade, out the same way. Never moves anything else. One field for every posture, hosted at the
    // Remote's root and placed by the picture's anchor, so a fold or a turn keeps it, its text and the keyboard (the
    // gate on 6cdebd4 saw the keyboard dropped and asked again at each fold while each posture built its own).
    // The field is at the picture's foot in every posture (folded sideways it sat on the title: gate on 3ddc7a8); the
    // picture there is sized to end above the keyboard's keys row.
    // Always there, so typing takes the keyboard in the same turn (RemoteField): seen only while typing or while the
    // keyboard is still on its way down. The field can't take the keyboard by itself.
    var typeField: some View {
        TypeBar()
            .padding(6)
            // In and out in typing's dissolve (RemoteTyping), with the pad.
            .modifier(ShownWhileTyping())
    }
    // Open flat's frame log line, in the board's form, so MOTION.txt reads it too.
    @State private var flatPic = CGRect.zero
    @State private var flatPad = CGRect.zero
    func logFlat(_ why: String) {
        guard TypingLog.on, size == .regular, !stackedUpright else { return }
        let kbTop = RemoteTyping.shared.keyboardTop
        TypingLog.note("frame typing=\(typing) \(Int(windowWidth))x\(Int(windowHeight)) kbTop=\(kbTop.isFinite ? Int(kbTop) : -1) pic=\(Int(flatPic.minX)),\(Int(flatPic.minY)) \(Int(flatPic.width))x\(Int(flatPic.height)) pad=\(Int(flatPad.minX)),\(Int(flatPad.minY)) key0=\(Int(flatPad.width)),\(Int(flatPad.height)) (\(why))")
    }
    // The build's slow films ("-slowMo YES"): every move four times slower, the keyboard's too (its windows' layers), so
    // a recorder at 6 to 30 fps still catches each step of typing in and out. Never set otherwise.
    static let slow: Double = UserDefaults.standard.bool(forKey: "slowMo") ? 4 : 1
    // How far the keyboard (with its keys row) reaches up from the screen's foot, by screen size, as last seen; folded
    // sideways the picture is sized to end above it (gate on a3b1645: hidden while typing, it was lost).
    // Remembered across launches, so the picture is its final size from the first frame.
    // Round 5: the keyboard has no keys row on it now (48 pt less), so the reach is kept afresh under a new name, and the
    // first guess is the keyboard alone (Duo folded sideways: 193 of 466), so a fresh measure changes nothing.
    static let reachKey = "keyboardReach2"
    static func defaultReach(_ screen: CGFloat) -> CGFloat { (screen * 0.42).rounded() }
    static var keyboardReach: [String: CGFloat] = ((UserDefaults.standard.dictionary(forKey: reachKey) as? [String: Double]) ?? [:]).mapValues { CGFloat($0) }
    static var reachSeen: [String: CGFloat] = [:]
    #if os(iOS)
    static var screenKey: String { let b = UIScreen.main.bounds; return "\(Int(b.width))x\(Int(b.height))" }
    #endif
    #if os(iOS)
    // The keyboard's own move: its duration, on the curve UIKit gives it (close to this cubic).
    static func keyboardSeconds(_ n: Notification) -> Double {
        max((n.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25, 0.2) * slow
    }
    static func keyboardMove(_ n: Notification) -> Animation {
        let d = (n.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        return .timingCurve(0.38, 0.7, 0.125, 1, duration: max(d, 0.2) * slow)
    }
    static func slowWindows() {
        guard slow > 1 else { return }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes { for w in scene.windows { w.layer.speed = Float(1 / slow) } }
    }
    #endif
    // The build's check of a narrower open phone ("-narrow 375"): the upright page laid out at that width.
    static let narrow: CGFloat? = { let v = UserDefaults.standard.double(forKey: "narrow"); return v > 0 ? CGFloat(v) : nil }()
    var body: some View {
        let _ = SwipeLog.mark("body remote")
        Group {
            if stackedUpright {
                // Open upright: the picture's pane above the fold and the keys' pane under it, laid out here rather than by
                // the system's split, which turned the page into two columns side by side as the keyboard came up (Remote
                // gate 3). Typing keeps it one column (calmPanes): the picture above the fold, the pad and its keys under it.
                GeometryReader { g in board(g, crease: Self.crease(in: g)) }
                .overlay { episodesPanel() }
                .frame(maxWidth: Self.narrow)
            } else if size == .regular {
                FoldSplit {
                    // The apps come along when there's room, and step aside when held in portrait.
                    side(apps: panes)
                        // Typing, the keyboard runs under both panes, so this one keeps the system's keyboard room too: the
                        // picture comes down to leave the bar whole above it (gate 2026-11-29: kept full height under the
                        // keyboard, the bar's times were cut). The tiles step aside while typing (side()).
                        .overlay { episodesPanel() }
                } right: { keysColumn }
            } else if vSize == .compact {
                // Folded and turned sideways: the picture beside the pad, as open. Not through FoldSplit, whose split
                // arrangement shows only its first pane on the folded display (54832f8's shot: no pad and no keys at all).
                GeometryReader { g in board(g, crease: nil, beside: true) }.overlay { episodesPanel() }
            } else {
                // Folded: one column (board).
                GeometryReader { g in board(g, crease: nil) }.overlay { episodesPanel() }
            }
        }
        .background { OutPresses() }
        #if os(iOS)
        // Where KeyboardRoom starts from: the Remote's hosts leave the keyboard out of their room.
        .background { KeyboardRoomSpot().frame(width: 1, height: 1).allowsHitTesting(false).accessibilityHidden(true) }
        #endif
        // The Remote ignores the keyboard in every posture: the keyboard's height is read from its notice and moves the
        // field and keys with it (kb), rather than the system squeezing the page under the pieces mid-move.
        // The Remote's foot, read inside the part that ignores the keyboard: read on the outside, the frame still ended at
        // the keyboard's top (CI 89c96cd), so the keyboard's height came out 0 and the field sat under it. Read here it
        // follows a fold or an unfold with the keyboard up as well.
        .background {
            Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { r in
                // The lowest it has reached at this width (a keyboard only ever raises it): after a fold it read the
                // keyboard's top as the foot (644, then 432, then 236 on the cover, gate on c5b8a1a).
                RemoteTyping.shared.remote = r
                TypingLog.note("remote at \(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height))")
            }
        }
        .ignoresSafeArea(.keyboard)
        // Pinned to the top of what holds it: for a frame as the keyboard comes, that room is shorter than the Remote, and
        // centred in it the whole Remote sat about 61 pt lower (gate on 84f44cc, folded and sideways).
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Always a line under the title, blank when there's nothing to say, so "Remote" never moves as a show starts or
        // ends (r33: 7 pt up and down with the subtitle).
        .navigationSubtitle(state.isEmpty ? "\u{00A0}" : state)
        // A posture change starts the size memories afresh (the tallest at a width, the lowest foot).
        .onChange(of: panes) { _, _ in tallW = 0 }
        .onChange(of: vSize) { _, _ in tallW = 0 }
        .onChange(of: panes, initial: true) { _, p in
            // A real change of posture (the window's width changes; a keyboard only takes height) is always taken
            // (Remote gate 4: unfolded with the keyboard up, the page stayed one narrow column across the hinge).
            if !calmSet || !lay || !p || abs(windowWidth - calmWidth) > 1 { calmPanes = p; calmSet = true; calmWidth = windowWidth }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { windowHeight = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            windowWidth = w
            if abs(w - calmWidth) > 1 { calmPanes = panes; calmWidth = w }
        }
        // The build's typing film ("-typeCycle YES"): the keyboard comes and goes every 5 s, as the keyboard key would
        // have it, so typing in and out is filmed in every posture without a tap (Remote gate 3).
        // The build's stand-in for the TV's own field taking focus ("-tvWantsText YES"): wanted at 4 s, let go at 12 s.
        .task {
            guard UserDefaults.standard.bool(forKey: "tvWantsText") else { return }
            // A cancelled sleep returns at once: a Remote rebuilt at launch had it wanted and let go in the same moment
            // (gate on 6cdebd4: no keyboard folded).
            // At "-tvWantsAt" seconds (4 by default): 8 s films the ask with the app settled, as on his phone.
            let at = UserDefaults.standard.double(forKey: "tvWantsAt")
            do { try await Task.sleep(nanoseconds: UInt64((at > 0 ? at : 4) * 1_000_000_000)) } catch { return }
            TypingLog.note("tv asks for text (stand-in)")
            fakeWants = true
            do { try await Task.sleep(nanoseconds: 8_000_000_000) } catch { return }
            fakeWants = false
        }
        // The build's typing poses: "typeleave" types, then leaves the tab at 6 s (the keyboard must go with it, F-TV-13);
        // "typeletters" types a word a letter at a time, each letter's send timed in the log (a letter in 100 ms).
        .task {
            let pose = UserDefaults.standard.string(forKey: "pose") ?? ""
            guard pose == "typeleave" || pose == "typeletters" else { return }
            do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
            RemoteTyping.shared.begin("pose \(pose)")
            if pose == "typeleave" {
                do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
                TypingLog.note("pose: leaving the tab while typing")
                model.tab = 3
            } else {
                do { try await Task.sleep(nanoseconds: 1_500_000_000) } catch { return }
                for ch in "heat" {
                    TypeDraft.shared.text.append(ch)
                    do { try await Task.sleep(nanoseconds: 400_000_000) } catch { return }
                }
            }
        }
        .task {
            guard UserDefaults.standard.bool(forKey: "typeCycle") else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                RemoteTyping.shared.toggle("cycle")
            }
        }
        // Started as the tab comes up, so the first live picture is there by the time it's looked at. It stays on, as
        // he left it, for the next visit.
        .onAppear {
            model.remoteBuilt = true
            // The speaker key's store, loaded here too: open upright the key rides in the system's top bar, where its own
            // task never ran, and the key never came (whole-app review 12-11, every upright Remote shot).
            Task { await SpeakerStore.shared.loadIfDue() }
            #if os(iOS)
            Self.slowWindows()
            if !typing { let model = model; KeyboardWarm.warmSoon(quiet: { !model.staleStatus && !model.turning && model.starting == nil }) } else { RemoteTyping.shared.retake("opened typing") }
            #endif
        }
        // The TV wants text (a search box, a sign-in field has its keyboard up there): the phone's keyboard opens by itself,
        // and goes again by itself when the TV's field does, if it was the TV that opened it (Richard, 12-02).
        .onChange(of: wantsText) { _, w in
            TypingLog.note("tv wants text \(w)")
            if w, !typing, onScreenNow { RemoteTyping.shared.begin("tv wants text", auto: true) }
            // The TV let go: the keyboard it opened goes now (gate on f244ef2: it stayed 1.1 s behind a 1 s wait).
            else if !w, typing, RemoteTyping.shared.auto { RemoteTyping.shared.end("tv let go") }
        }
        .onScreen { on in
            onScreenNow = on
            if on { model.warmMirror(); if wantsText && !typing { RemoteTyping.shared.begin("tv wants text", auto: true) } }
            // Leaving the tab leaves the typing too, so coming back never finds the keyboard already up.
            else {
                RemoteTyping.shared.end("off screen", animated: false); EpisodesPanel.shared.closeNow()
                #if os(iOS)
                // Search, the other tab with a field, keeps the system's room for its keyboard.
                RemoteField.shared.unfocus(); KeyboardRoom.giveBack()
                #endif
            }
            #if os(iOS)
            if on { KeyboardRoom.leaveOut(from: KeyboardRoomSpot.Spot.current, "on screen") }
            #endif
        }
        // The app tiles' banners fetched once, ahead, so the open Remote's tiles never show their stand-ins first.
        .task(id: model.status?.apps?.map(\.pkg) ?? []) {
            for a in AppsTab.watching(model.status?.apps ?? []).prefix(8) where a.hasIcon {
                if let u = model.url("/api/tv/icon?pkg=\(a.pkg)&v=2") { _ = await ImageStore.shared.load(u) }
            }
        }
        .task(id: model.remoteArrival) {
            guard Date().timeIntervalSince(model.remoteArrival) < 1 else { return }
            // The pick's picture flying in the render server: the flick's page went under the still at the pick, so there
            // is nothing of it to sit on the keys, and the keys come up with the rest of the Remote as the still fades off
            // it (gated, they came 0.3 s after the picture had landed: the review of d5d94f4).
            var quiet = Transaction(); quiet.disablesAnimations = true
            withTransaction(quiet) { keysGate.shown = false }
            // Once the flick's title, poster and controls are nearly gone (they fade in 0.12 s from the move's start), so the
            // two never sit on each other, and still early enough that the picture is never alone on the backdrop. Not later
            // than a second if no move comes.
            let arrival = model.remoteArrival
            for _ in 0..<60 where model.remoteMoveAt < arrival { try? await Task.sleep(nanoseconds: 16_000_000) }
            try? await Task.sleep(nanoseconds: 70_000_000)
            withAnimation(.spring(response: 0.45, dampingFraction: 0.88)) { keysGate.shown = true }
        }
    }
}

private extension View {
    // One of a key row's five equal places, the key centred in it.
    func slot() -> some View { frame(maxWidth: .infinity) }
    func columnRole(_ role: PictureColumn.Role) -> some View { layoutValue(key: PictureColumn.RoleKey.self, value: role) }
}

// The Remote's column with the TV's picture at its head. The picture is the size it has with the most under it (the bar and
// the episode line), in every state, so it never shrinks when a show starts or grows when one ends (r32 shots, folded:
// about 266 pt wide with nothing on, 209 with an episode); it's the column's full width whenever that fits. What sits
// under it, and the tiles beside it open, take the picture's width, so their edges line up with it. Whatever height is
// left goes to what can grow (the pad, a spacer), never to the picture.
// The Remote's one column: how wide it is, and the keys sized to it. Five keys and four gaps make exactly the width,
// 54 pt keys at most (a remote's own size) and 40 at least; ⏯ is a quarter bigger, as it always was.
struct RemoteGrid: Equatable {
    var width: CGFloat, key: CGFloat, play: CGFloat
    // The pad's one diameter, when the posture works it out from its height; otherwise a little over half the column.
    var padSet: CGFloat?
    // Volume: − and + either side of the pad (a short column), or on a row of their own under it (a tall one).
    var volBelow = false
    var gap: CGFloat { (width - 5 * key) / 4 }
    var pad: CGFloat { padSet ?? max(110, (width * 0.54).rounded()) }
    // The keys' own room with the transport under them: the two rows (the keys, a gap, the transport with ⏯ bigger).
    var rows: CGFloat { key + 12 + play }
    static let sideGap: CGFloat = 14, volGap: CGFloat = 8, barH: CGFloat = 6
    static var volRoom: CGFloat { 0 }  // volume went (11-24); its room goes to the pad
    // The widest the column ever is, so a wide screen never spreads the keys; the least a key is where five fit.
    static let most: CGFloat = 520, least: CGFloat = 64
    var padWidth: CGFloat { volBelow ? min(pad, width) : max(60, min(pad, width - 2 * key - 2 * Self.sideGap)) }
    // Five keys and four gaps make exactly the width: as big as the width allows (a gap of 8 pt at least), 96 pt at most;
    // the column is 520 pt at most. Thumb-sized, not a remote's 54 pt (Richard, 2026-11-14). 64 pt needs 352 pt; in a
    // narrower column they come down with it, the 8 pt gaps kept, never under 44.
    static func keys(_ width: CGFloat, maxKey: CGFloat = 96) -> RemoteGrid {
        let w = min(max(width, 212), most)
        let k = min(maxKey, max(44, ((w - 32) / 5).rounded(.down)))
        let gap = (w - 5 * k) / 4
        // ⏯ a quarter bigger, but never so big that a gap beside it drops under 8 pt.
        return RemoteGrid(width: w, key: k, play: min((k * 68 / 54).rounded(), k + 2 * max(0, gap - 8)).rounded(.down))
    }
    // Given the height left for the pad and the volume, choose where the volume goes and how big the pad is: the ring
    // as large as fits (100 pt at least, the column's width at most).
    // No volume any more (11-24): the pad takes the whole room, up to the column's width.
    mutating func place(room: CGFloat) {
        volBelow = true
        padSet = max(100, min(width, room).rounded(.down))
    }
    // A column with a height to fill: the keys take what the width gives but leave the pad room (about two and a half
    // keys of it; never under 64 pt for that where the width gives 64), and the pad takes all the rest. The gaps are
    // 14 pt: above the pad, and between the pad and the keys. With the transport, two rows of keys; without, one.
    static func fit(width: CGFloat, height: CGFloat, transport: Bool) -> RemoteGrid {
        var g = keys(width)
        let kH = ((height - 28 - volRoom - (transport ? 12 : 0)) / (transport ? 4.26 : 3.4)).rounded(.down)
        if kH < g.key { g = keys(width, maxKey: max(min(g.key, least), kH)) }
        g.place(room: height - 28 - (transport ? g.rows : g.key))
        return g
    }
    // Folded, one width for everything in the column: the picture, the bar and the episode line under it, the pad's row
    // and both rows of keys share it and its edges (gate 2026-11-14: a 203 pt picture over a 255 pt pad row over 354 pt
    // of keys were three columns). The height is all spoken for (the picture, the two lines under it, the pad, two rows
    // of keys), so it's the widest that still leaves the pad a little over a third of it; never under 280 pt, the
    // picture's width before. Fixed per posture, never by what's on. `under` is the bar and the episode line with the
    // gaps over them; after them a gap, the pad with its level bar, the bar's gap to the keys, and the keys' two rows.
    static let foldedGap: CGFloat = 12
    static func folded(width: CGFloat, height: CGFloat, under: CGFloat) -> RemoteGrid {
        func room(_ w: CGFloat) -> (grid: RemoteGrid, pad: CGFloat) {
            let g = keys(w)
            return (g, height - (g.width * 9 / 16 + under + foldedGap + volRoom + volGap + g.rows))
        }
        var w = min(max(width, 212), most)
        while w > 280, room(w).pad < max(112, w * 0.36) { w -= 2 }
        var (g, r) = room(w)
        g.place(room: r + volRoom)
        return g
    }
}
struct PictureColumn: Layout {
    enum Role { case picture, under, aligned, other }
    struct RoleKey: LayoutValueKey { static let defaultValue = Role.other }
    var spacing: CGFloat = 14
    // The most the lines under the picture take in normal use, spacing included: kept for them while they're away.
    var under: CGFloat = 0
    // Where given, the lines under the picture are this wide (the column's width at most) rather than the picture's
    // width: open upright the picture is as wide as its pane's height lets it be, and the keys under it need the column.
    var lines: CGFloat? = nil
    // Open flat the column starts at the pane's edge, under the page's name, rather than centred 20 pt in from it.
    var leading = false
    private func plan(_ width: CGFloat, _ height: CGFloat?, _ subviews: Subviews) -> (frames: [CGRect], height: CGFloat) {
        let roles = subviews.map { $0[RoleKey.self] }
        let lined: (Int) -> Bool = { roles[$0] == .under || roles[$0] == .aligned }
        func measure(_ i: Int, _ w: CGFloat) -> (lo: CGFloat, hi: CGFloat) {
            let lo = subviews[i].sizeThatFits(ProposedViewSize(width: w, height: 0)).height
            let hi = subviews[i].sizeThatFits(ProposedViewSize(width: w, height: .infinity)).height
            return (lo, max(lo, hi))
        }
        var sizes = subviews.indices.map { roles[$0] == .picture ? (lo: CGFloat(0), hi: CGFloat(0)) : measure($0, width) }
        let shown = subviews.indices.filter { roles[$0] == .picture || sizes[$0].hi > 0 }
        let gaps = spacing * CGFloat(max(0, shown.count - 1))
        func fixed() -> CGFloat { shown.filter { roles[$0] != .picture }.reduce(0) { $0 + sizes[$1].lo } + gaps }
        var pictureH: CGFloat = 0, lineW = width
        if roles.contains(.picture) {
            let underNow = shown.filter { roles[$0] == .under }.reduce(0) { $0 + sizes[$1].lo + spacing }
            let full = width * 9 / 16
            pictureH = height.map { min(full, max(0, $0 - fixed() - max(0, under - underNow))) } ?? full
            lineW = lines.map { min(width, $0) } ?? pictureH * 16 / 9
            for i in subviews.indices where lined(i) { sizes[i] = measure(i, lineW) }
        }
        let room = max(0, (height ?? 0) - fixed() - pictureH)
        let growing = shown.filter { roles[$0] != .picture && sizes[$0].hi > sizes[$0].lo + 0.5 }
        let share = growing.isEmpty ? 0 : room / CGFloat(growing.count)
        var frames = Array(repeating: CGRect.zero, count: subviews.count)
        var y: CGFloat = 0
        for i in shown {
            let h = roles[i] == .picture ? pictureH : sizes[i].lo + (growing.contains(i) ? min(share, sizes[i].hi - sizes[i].lo) : 0)
            let w = roles[i] == .picture ? pictureH * 16 / 9 : lined(i) ? lineW : width
            frames[i] = CGRect(x: leading ? 0 : (width - w) / 2, y: y, width: w, height: h)
            y += h + spacing
        }
        for i in subviews.indices where !shown.contains(i) { frames[i] = CGRect(x: width / 2, y: y, width: 0, height: 0) }
        return (frames, max(0, y - spacing))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 360
        return CGSize(width: width, height: proposal.height ?? plan(width, nil, subviews).height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = plan(bounds.width, bounds.height, subviews).frames
        for (i, f) in frames.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), anchor: .topLeading, proposal: ProposedViewSize(f.size))
        }
    }
}

// The Remote's keys coming in: a slight grow out of a blur on the move's own spring, and a fade so short the pad's white
// centre never sits grey on the way. Nothing in the keys is measured, so the scale moves nothing that's read.
@Observable final class KeysGate { var shown = true }
private struct KeysArrive: ViewModifier {
    let gate: KeysGate
    func body(content: Content) -> some View {
        let shown = gate.shown
        return content
            .opacity(shown ? 1 : 0)
            .animation(.linear(duration: 0.08), value: shown)
            // No blur: a blur over the whole pad and its keys, animated, was most of the hitch as the flick's screen moved
            // onto the Remote (r26). A fade and a slight grow, nothing else.
            .scaleEffect(shown ? 1 : 0.96)
    }
}

// Typing into whatever box is focused on the TV. Each change sends only what's different: new letters as text, and as
// many deletes as letters went. Return is the TV's Enter, and starts afresh for the next box.
// The picture's bounds, wherever the posture puts it: the one typing field is placed on it from the Remote's root.
struct TypePicKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}
// What is being typed, kept outside the field so a fold or a turn (which builds the Remote afresh) keeps the text.
@MainActor @Observable final class TypeDraft {
    static let shared = TypeDraft()
    var text = ""
    // What the TV's box has been sent so far.
    var sent = ""
    // When the oldest letter not yet sent was typed (the build's letter timing).
    @ObservationIgnored var changedAt: Date?
}
struct TypeBar: View {
    @Environment(TVModel.self) var model
    private let look = TypingLook.shared
    private var open: Bool { look.on }
    @Bindable private var draft = TypeDraft.shared
    private var text: String { get { draft.text } nonmutating set { draft.text = newValue } }
    private var sent: String { get { draft.sent } nonmutating set { draft.sent = newValue } }
    @State private var soon: Task<Void, Never>?
    // Only what the TV can type: the bridge drops anything else, so it mustn't count here either.
    static func clean(_ s: String) -> String {
        String(s.replacingOccurrences(of: "‘", with: "'").replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
            .unicodeScalars.filter { $0.value >= 0x20 && $0.value <= 0x7e }.map(Character.init))
    }
    func sync() {
        soon?.cancel(); soon = nil
        let now = Self.clean(text)
        guard now != sent else { return }
        if let t = TypeDraft.shared.changedAt { TypingLog.note(String(format: "letter sent %.0f ms after it was typed", Date().timeIntervalSince(t) * 1000)) }
        TypeDraft.shared.changedAt = nil
        let same = zip(sent, now).prefix { $0 == $1 }.count
        model.type(deleting: sent.count - same, adding: String(now.dropFirst(same)))
        sent = now
    }
    var body: some View {
        HStack(spacing: 4) {
            // The one UIKit field (RemoteField): the keyboard comes and goes when typing says, with its keys row on it.
            #if os(iOS)
            RemoteFieldHost(text: draft.text, typing: open)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.leading, 18)
            #endif
            // Deletes on the TV even what was typed there before this bar.
            Button {
                if text.isEmpty { model.key("del") } else { text.removeLast() }
            } label: { Image(systemName: "delete.left").font(.system(size: 17, weight: .medium)).frame(width: 44, height: 44).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(.secondary).padding(.trailing, 4).accessibilityLabel("Delete on TV")
            // No second way to put the keyboard away here: the lit keyboard key does it, and the keys row's Done.
        }
        .frame(height: 48)
        .glassEffect(.regular, in: Capsule())
        // A short wait gathers fast typing into one send; short enough that a letter reaches the TV within about 100 ms
        // (rework spec 1202, 3.5).
        .onChange(of: draft.text) { _, _ in
            if TypeDraft.shared.changedAt == nil { TypeDraft.shared.changedAt = Date() }
            soon?.cancel()
            soon = Task { try? await Task.sleep(nanoseconds: 50_000_000); if !Task.isCancelled { sync() } }
        }
        // Whatever was typed last goes as typing ends.
        .onChange(of: open) { _, o in if !o { sync() } }
        .onAppear {
            #if os(iOS)
            let f = RemoteField.shared
            f.onEdit = { s in if draft.text != s { draft.text = s } }
            f.onKey = { k in model.key(k) }
            // Sending ends typing and takes the keyboard down (F-TV-13); a TV that wants more text opens it again.
            f.onReturn = { sync(); model.key("enter"); text = ""; sent = ""; RemoteTyping.shared.end("sent") }
            #endif
        }
        // The build's long-text check ("-typeText …"): words in the bar as if typed, without sending them anywhere.
        .task { if let t = UserDefaults.standard.string(forKey: "typeText"), draft.text.isEmpty { text = t; sent = TypeBar.clean(t) } }
    }
}
// The keyboard key, one of the four by the pad: lit while typing or while the TV wants text. Typing begins at the
// touch-down, so the keyboard is asked for a press-length sooner (gate on 6cdebd4: 9 of 11 keyboards over 400 ms). Its own
// view, so typing's change redraws it and not the Remote.
struct KeyboardKey: View {
    @Environment(TVModel.self) var model
    let size: CGFloat
    let wants: Bool
    private let look = TypingLook.shared
    var body: some View {
        Image(systemName: "keyboard").font(.system(size: size * 0.35, weight: .medium)).foregroundStyle(look.on || wants ? AnyShapeStyle(TVLook.accent) : AnyShapeStyle(.primary))
            .frame(width: size, height: size).contentShape(Circle())
            .onLongPressGesture(minimumDuration: 0, maximumDistance: 40, perform: {}, onPressingChanged: { down in
                if down && !RemoteTyping.shared.on { model.tick(); RemoteTyping.shared.begin("key") }
            })
            .keyGlass()
            .accessibilityElement().accessibilityAddTraits(.isButton)
            .accessibilityLabel(look.on ? "Stop typing" : "Type on TV")
            .accessibilityAction { RemoteTyping.shared.toggle("voiceover") }
    }
}
// While typing, the keys still wanted, in the pad's place at its top: left and right (held, they repeat), OK, Back, and
// Done, which puts the keyboard away. Five on the transport's five places (RemoteGrid), so they line up with the keys
// under them; the same order in every posture. They never move: they come and go in typing's dissolve.
struct TypingKeys: View {
    @Environment(TVModel.self) var model
    let width: CGFloat
    static func grid(_ w: CGFloat) -> RemoteGrid { RemoteGrid.keys(w, maxKey: 56) }
    static func height(_ w: CGFloat) -> CGFloat { grid(w).key }
    var body: some View {
        let g = Self.grid(width), k = g.key
        HStack(spacing: g.gap) {
            PadKey(key: "left", label: "Left") { down in face(Image(systemName: "chevron.left"), k, down) }.keyGlass()
            PadKey(key: "right", label: "Right") { down in face(Image(systemName: "chevron.right"), k, down) }.keyGlass()
            PadKey(key: "ok", longPress: true, label: "OK") { down in face(Text("OK"), k, down) }.keyGlass()
            PadKey(key: "back", longPress: true, label: "Back") { down in face(Image(systemName: "arrow.uturn.backward"), k, down) }.keyGlass()
            Button { model.tick(); RemoteTyping.shared.end("done") } label: {
                Image(systemName: "keyboard.chevron.compact.down").font(.system(size: k * 0.34, weight: .semibold)).foregroundStyle(TVLook.accent)
                    .frame(width: k, height: k).contentShape(Circle())
            }
            .buttonStyle(.plain).keyGlass().accessibilityLabel("Done typing")
        }
        .frame(width: g.width)
        .frame(maxWidth: .infinity)
    }
    private func face<V: View>(_ v: V, _ k: CGFloat, _ down: Bool) -> some View {
        v.font(.system(size: k * 0.34, weight: .semibold)).frame(width: k, height: k).contentShape(Circle())
            .scaleEffect(down ? 0.92 : 1).animation(TVLook.press, value: down)
    }
}
#if os(iOS)
// The build's motion probe, restarted whenever typing's look changes (its own view, so the Remote doesn't redraw for it).
struct TypingProbe: View {
    private let look = TypingLook.shared
    var body: some View { MotionProbe(token: (look.on ? 1 : 0) + (look.away ? 2 : 0)) }
}
#endif
// Whole tiles only, as many across as fit, in up to two rows: a row running off the pane cut the last one to "YouTu".
// The flicked film on the Remote's picture while the TV starts it: its poster, the light running round its edge.
// Dimmed if nothing would start.
// A film's poster as the Remote's picture shows it: sat on a blurred copy of itself. The same from the moment a flick
// lands, through its start, to playing, so the picture never changes look on the way (r17: full-bleed, then
// portrait-on-blur, a jump at the start).
struct PosterOnBlur: View {
    let url: URL?
    // The poster at 16 px, stretched: the same softness with no live blur, which redrew the whole picture every frame it
    // moved or the light ran round it.
    @State private var soft: TVImage?
    // A picture as wide as the screen it's in (a video's still, 16:9) fills it; only a poster sits framed on its blur.
    // Framed, a 16:9 still sat inset in a 16:9 box with a blur of itself round it, a letterbox of itself (the review of
    // 9c34a08, the Remote with YouTube on).
    static func isWide(_ image: TVImage) -> Bool { image.size.width > image.size.height * 1.3 }
    var wide: Bool { ImageStore.shared.cached(url).map(Self.isWide) ?? false }
    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
            if wide {
                Color.clear.overlay { Art(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.clear } }.clipped()
            } else {
                // The blur fills the frame at full strength, so the picture reads as the poster's own colour edge to edge: at
                // 70 % over black a dark poster (Heat) was a dark grey slab with the poster in its right third, like a
                // placeholder (gate A on r10 and r11, note: tv-remote-rfilm). The poster's colours and no louder: made richer
                // (saturation 1.3) and stretched from a copy that still had the cover's shapes in it, it was a second, blocky
                // picture beside the first (r37, the Remote with a song). The copy is blurred smooth when it is made, and its
                // light parts brought down so the name and the artist over it can be read (ImageStore.behindCopy).
                if let soft = soft ?? url.flatMap({ ImageStore.shared.small($0, 16) }) {
                    Color.clear.overlay { Image(tv: soft).resizable().interpolation(.high).scaledToFill() }.clipped()
                } else {
                    Color.clear.overlay { Art(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.clear } }
                        .clipped().blur(radius: 40).overlay { Color.black.opacity(0.4) }
                }
                Art(url: url) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .shadow(color: .black.opacity(0.5), radius: 14, y: 6)
                    // Whole, over the bar and its times at the foot: under them its lower part was cut off.
                    .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 46)
                    // At the picture's right, clear of the title in its top-left corner (gate B on r2: a song's square
                    // cover sat under "Sample Song / Sample Artist").
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .task(id: url) {
            guard let url, soft == nil, ImageStore.shared.small(url, 16) == nil else { return }
            await ImageStore.shared.prepare(url)
            soft = ImageStore.shared.small(url, 16)
        }
    }
}
// The wide picture when it is in hand as the start comes on, else the poster, and then the wide one over it as it lands: once.
private struct StartPicture: View {
    let poster: String, wide: String
    @State private var landed: String?
    var body: some View {
        let u = URL(string: wide), have = u.map { ImageStore.shared.ready($0) } ?? false || landed == wide
        ZStack {
            PosterOnBlur(url: URL(string: have ? wide : poster)).id(have).transition(.pictureSwap)
        }
        .animation(PictureTurn.curve, value: have)
        .task(id: wide) { if let u, !ImageStore.shared.ready(u) { await ImageStore.shared.prepare(u); if ImageStore.shared.ready(u) { landed = wide } } }
    }
}
private struct StartingPicture: View {
    @Environment(TVModel.self) var model
    let start: TVModel.Starting
    var body: some View {
        ZStack {
            // Opaque from its first frame, whatever is or isn't loaded yet: nothing under it ever reads through (r26). Before
            // its picture comes, the app's purple with the title on it, never an empty box (the review of 94d0f11).
            LinearGradient(colors: [Color(hex: 0x352B4E), Color(hex: 0x16121F)], startPoint: .top, endPoint: .bottom)
            if start.art.isEmpty {
                Text(start.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center).lineLimit(2).padding(.horizontal, 24)
            }
            // Failed: dimmed to half by black over it, not by fading it, which let the picture under it show through (r19).
            StartPicture(poster: start.art, wide: model.startArt(start))
                .overlay { Color.black.opacity(start.failed ? 0.5 : 0) }
            // Not while the flick's screen is moving onto it: that picture carries its own light, and two drew a second
            // frame lagging beside the moving one (r19).
            if !start.failed && !start.played && !model.flickHandoff { LoadingRing(radius: TVLook.card) }
        }
        .clipShape(RoundedRectangle(cornerRadius: TVLook.card, style: .continuous))
        // Playing: the light finishes, and the picture under it is the TV's own.
        .opacity(start.played ? 0 : 1)
        .settledAnimation(.easeOut(duration: 0.3), value: start.played)
        .allowsHitTesting(false)
        .accessibilityLabel(start.failed ? start.againWhy.map { "\(start.title). \($0)" } ?? "\(start.title) didn’t start" : "\(start.title) is starting")
    }
}
// Under the picture while a start takes long: one quiet line after eight seconds. If it failed, one way on.
struct StartingNote: View {
    @Environment(TVModel.self) var model
    var body: some View {
        if let s = model.starting, !s.played {
            if s.failed {
                // The picture above says it already while the TV is out of reach.
                let says = s.againWhy.map { TVModel.tvOut(model) ? "Try again" : "\($0) · Try again" } ?? (s.tries > 1 ? "None of those started · Choose another" : "That stream didn’t start · Choose another")
                // Never reached the Mac: the stream isn't at fault, so the way on is the same send again.
                Button { model.tick(); if s.againWhy != nil { model.tryAgain() } else { model.chooseAnother() } } label: {
                    Text(says).font(.subheadline.weight(.semibold))
                        // Two lines beside the pad (folded on its side), where one is cut.
                        .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7)
                        .padding(.horizontal, 18).frame(height: 44)
                }
                .buttonStyle(.plain).glassEffect(.regular.interactive(), in: Capsule())
                // Other words, another key: the old one out before the new, never the two printed over each other.
                .id(says).transition(.barTurn)
            } else {
                // What the TV is doing, from the first moment, in the Mac's own steps: a start takes 4 to 20 s, and a poster
                // with a light round it and no word read as nothing happening (Richard, 2026-11-10: "tv app is still slow").
                TimelineView(.periodic(from: s.since, by: 1)) { ctx in
                    let words = StartingWords.line(s, now: ctx.date)
                    // Each step held 1.5 s so it can be read (HeldWord, 12-16).
                    HeldWord(word: words, key: "remote \(s.token ?? "") \(s.title)") { w in
                        WordsInTurn(text: w, alignment: .center) {
                            Text($0).font(.footnote.weight(.medium)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
                        }
                    }
                }
                .frame(height: 18)
            }
        }
    }
}
// The apps as one row at the Remote's foot: the launcher's banners, small, sliding sideways, the row ending in the way to
// all of them. The same row in every posture that hasn't room for the tiles.
enum AppsRoute: Hashable { case all }
// Every app on the TV, opened from the Remote's row.
struct AppsPage: View {
    var body: some View {
        AppsTab()
            .summonsBar().topShade()
            .background { Ambience() }
            .navigationTitle("Apps").toolbar(removing: .title).navigationBarTitleDisplayMode(.inline)
            .barPage()
    }
}
// The TV's apps on the Remote: whole tiles only, as many across as the width takes at `least` wide or more, in as many rows
// as they need up to `maxRows`, and the key to all of them in the place after the last one shown. Never a tile cut by the
// screen's edge or faded out at a row's end (Richard, 2026-11-29, folded: the app in front, YouTube, ring and all, cut
// through its logo by the sliding row's fade before the key to all of them).
struct AppTiles: View {
    @Environment(TVModel.self) var model
    @Environment(\.pagePush) private var pagePush
    var maxRows = 2
    var least: CGFloat = narrowest
    // Given where the page works its rows out from the width (folded, open upright); measured otherwise.
    var width: CGFloat? = nil
    @State private var measured: CGFloat = 0
    static let gap: CGFloat = 8
    // The least a tile is: beside the keys, and in open flat's pane.
    static let narrowest: CGFloat = 76, widest: CGFloat = 104
    static var aspect: CGFloat { TVLook.bannerSize.height / TVLook.bannerSize.width }
    // The apps to watch with, in his order; every app only where none of them is known.
    static func apps(_ all: [TVStatus.App]?) -> [TVStatus.App] {
        let watch = AppsTab.watching(all ?? [])
        return watch.isEmpty ? (all ?? []) : watch
    }
    // The apps for `count` places: his watching apps first, then the music and tool apps, so the rows the watching apps
    // need are whole (folded, six apps and All apps four across left an empty eighth place: the 2026-11-29 audit).
    static func filled(_ all: [TVStatus.App]?, _ count: Int) -> [TVStatus.App] {
        let first = apps(all)
        guard first.count < count, let all else { return Array(first.prefix(count)) }
        let more = AppsTab.listen.compactMap { p in all.first { $0.pkg == p } } + all.filter { AppsTab.tools.contains($0.pkg) }
        let have = Set(first.map(\.pkg))
        return Array((first + more.filter { !have.contains($0.pkg) }).prefix(count))
    }
    struct Plan { var across: Int, rows: Int, tile: CGFloat, tileHeight: CGFloat, height: CGFloat }
    static func plan(width: CGFloat, apps: Int, maxRows: Int, least: CGFloat) -> Plan {
        let n = max(3, Int((width + gap) / (least + gap)))
        let t = max(20, ((width - CGFloat(n - 1) * gap) / CGFloat(n)).rounded(.down))
        // The apps and the key after them, in whole rows.
        let r = max(1, min(maxRows, (apps + n) / n))
        let h = (t * aspect).rounded()
        return Plan(across: n, rows: r, tile: t, tileHeight: h, height: CGFloat(r) * h + CGFloat(r - 1) * gap)
    }
    enum Place: Identifiable {
        case app(TVStatus.App), all
        var id: String { if case .app(let a) = self { return a.id } else { return "all apps" } }
    }
    var body: some View {
        let apps = Self.apps(model.status?.apps)
        let w = width ?? measured
        let p = Self.plan(width: max(w, 1), apps: apps.count, maxRows: maxRows, least: least)
        let places = Self.filled(model.status?.apps, p.across * p.rows - 1).map { Place.app($0) } + [.all]
        VStack(alignment: .leading, spacing: Self.gap) {
            ForEach(0..<p.rows, id: \.self) { row in
                HStack(spacing: Self.gap) {
                    ForEach(places[min(places.count, row * p.across)..<min(places.count, (row + 1) * p.across)]) { place in
                        switch place {
                        case .app(let a): Banner(app: a, browses: false, width: p.tile)
                        case .all: allKey(p.tile, p.tileHeight)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: p.height, alignment: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if abs($0 - measured) > 0.5 { measured = $0 } }
        .opacity(w > 0 ? 1 : 0)
    }
    // The key to every app on the TV: a tile like the rest, so the row ends on a whole shape.
    func allKey(_ t: CGFloat, _ h: CGFloat) -> some View {
        Button { model.tick(); pagePush.push(AppsRoute.all) } label: {
            VStack(spacing: 3) {
                Image(systemName: "square.grid.2x2").font(.system(size: 16, weight: .semibold))
                Text("All apps").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.9)
            }
            .frame(width: t, height: h)
            .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: TVLook.banner, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: TVLook.banner, style: .continuous))
        }
        .buttonStyle(PressCard()).accessibilityLabel("All apps")
    }
}
// Whole tiles in rows: as many across as fit, at most `rows` rows, spread to fill the width. Any that don't fit go out of
// sight rather than being cut at the edge.
struct TileRows<Content: View>: View {
    var tile: CGSize
    var gap: CGFloat
    var rows: Int
    var least = 1
    @ViewBuilder var content: (CGFloat) -> Content
    // The tile width for a row this wide: the launcher's own size where enough of them fit, else at least `least` across,
    // each the same share of the width.
    static func layout(_ w: CGFloat, tile: CGFloat, gap: CGFloat, least: Int) -> (across: Int, width: CGFloat) {
        let fit = max(1, Int((w + gap) / (tile + gap)))
        if fit >= least { return (fit, tile + (w - CGFloat(fit) * tile - CGFloat(fit - 1) * gap) / CGFloat(fit)) }
        return (least, (w - CGFloat(least - 1) * gap) / CGFloat(least))
    }
    var body: some View {
        // The width it's given in this pass, read by the layout, so there's no first frame at the wrong size.
        TileGrid(gap: gap, rows: rows, aspect: tile.height / tile.width) { w in
            Self.layout(w, tile: tile.width, gap: gap, least: least)
        } content: { w in content(w) }
    }
}
// Lays the tiles out from the width it's offered: whole tiles in rows, equal widths, any beyond `rows` rows out of sight.
private struct TileGrid<Content: View>: View {
    var gap: CGFloat, rows: Int, aspect: CGFloat
    var plan: (CGFloat) -> (across: Int, width: CGFloat)
    @ViewBuilder var content: (CGFloat) -> Content
    @State private var width: CGFloat = 0
    var body: some View {
        let p = plan(max(width, 1))
        Grid(width: p.width, across: p.across, gap: gap, rows: rows, aspect: aspect) { content(p.width) }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if abs($0 - width) > 0.5 { width = $0 } }
            .opacity(width > 0 ? 1 : 0)
    }
    private struct Grid: Layout {
        var width: CGFloat, across: Int, gap: CGFloat, rows: Int, aspect: CGFloat
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let n = min(subviews.count, across * rows), r = n == 0 ? 0 : (n + across - 1) / across
            let h = width * aspect
            return CGSize(width: proposal.width ?? CGFloat(across) * width, height: CGFloat(r) * h + CGFloat(max(r - 1, 0)) * gap)
        }
        func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let n = min(subviews.count, across * rows), h = width * aspect
            for (i, v) in subviews.enumerated() {
                let size = ProposedViewSize(width: width, height: h)
                guard i < n else { v.place(at: CGPoint(x: b.minX - 10_000, y: b.minY), anchor: .topLeading, proposal: size); continue }
                v.place(at: CGPoint(x: b.minX + CGFloat(i % across) * (width + gap), y: b.minY + CGFloat(i / across) * (h + gap)), anchor: .topLeading, proposal: size)
            }
        }
    }
}
// The five keys under whatever's playing, the same on the Remote and on Playing: back, ten back, play, ten on, next.
// Stremio's player ignores the media keys, so with it open the jumps go through its seek bar, back is the start of the
// episode and then the one before, and next is the next episode. Five keys always, in the top row's five places: an
// empty place read as a missing button (Richard, 2026-11-05: "no back button here is ridiculous").
struct Transport: View {
    // For the build's recording: ⏭ pressed while the next episode isn't known yet.
    // Whichever ⏭ is up: the next episode's own key when it's known, otherwise the one still working it out.
    @MainActor static func pressNext(_ model: TVModel) {
        if let n = NextUp.shared.next { model.flick(FlickTarget(item: n, source: .stremio, ready: true, chosen: true)) }
        else { NotificationCenter.default.post(name: NextEpisodeKey.press, object: nil) }
    }
    @Environment(TVModel.self) var model
    @ObservedObject private var nextUp = NextUp.shared
    // No glow while typing on the Remote: it would smear through the keyboard just above.
    var glow = true
    var size: CGFloat = 54
    var playSize: CGFloat = 68
    // Said to be playing but already at the end: an old report, shown as stopped there.
    var ended = false
    // Nothing on: the four outer keys dimmed and still in their places (11-22), ⏯ lit and live, since it resumes Mint's
    // last song (Q-TV-18). A half-lit ⏯ that did nothing read as broken (designer audit, 12-09).
    var idle = false
    // Whether what it plays is playing, when that's not the video session's to say (Mint's music).
    var playing: Bool?? = nil
    // A flicked start under way: ⏯ says pause (it's going), ⏭ is dimmed for a film. Failed: everything but holding ⏯ to
    // stop is dimmed, since nothing is on to control (r18).
    var starting: TVModel.Starting? { model.starting.flatMap { $0.played ? nil : $0 } }
    var failed: Bool { starting?.failed == true }
    // An episode on whose next can't be worked out yet: ⏭ stays lit and works it out on the press (r18: dimmed on S2 E3 of 4).
    var episodeOn: Bool { model.status?.session?.seasonEpisode != nil || (starting?.line?.hasPrefix("S") ?? false) }
    // Nothing after this (a film, or the last episode): ⏭ stays in its place, dimmed, so every key keeps its place and
    // play stays in the middle (later list 11-26: spread out as four, play sat off-centre; 11-22 ruling: keys keep fixed
    // places; Richard 11-05: an empty slot reads as a missing button).
    // What's on, as the picture and its words see it (TVModel.faceKey).
    var face: String { model.status.map(TVModel.faceKey) ?? "" }
    var body: some View {
        // Every key's change that comes with a change of what's on (⏭ greying for a film, ⏯'s glyph, the row dimming for
        // the home screen) runs on the turn's curve with the picture and its words: snapped, or on a quicker ease-out, ⏭
        // greyed and the row dimmed a frame or more ahead of everything else (gate A on r14, A: episode to film, folded
        // 24.200 s, upright 50.122 s; film to home, folded 32.507 s).
        // A song giving way to the home screen keeps the face (a paused song is still Mint's), so the row's change of kind
        // counts too: folded, with nothing to put it on the curve, it came in a step ahead of the picture (gate A on r20,
        // note 4: 11.870 s; r21 remote-cycle folded 14.927 s, ⏮ and ⏭ 66-69 % against the picture's 28 %).
        rows.animation(PictureTurn.curve, value: face).animation(PictureTurn.curve, value: playing != nil)
            // For the build's films: the keys' turn logged in the update that draws it, beside the picture's and the wall's.
            .onChange(of: drawnKey) { _, k in KeysDrawn.note(k) }
    }
    private var drawnKey: String {
        let known = knownNext
        return face + (playing != nil ? " song" : idle ? " idle" : "") + (known.next == nil && (known.known || !episodeOn) ? ", next dimmed" : "")
    }
    @ViewBuilder var rows: some View {
        // A song: Music's own five, shuffle, previous, play, next, repeat, in the same five places and sizes (12-16, all
        // three reviews: the same song had ±10 keys here and shuffle and repeat on Music; "No ten-second jumps on a song",
        // 2026-11-20; one transport per app). A video, or nothing on: the TV's five.
        // One row for both, with one ⏯ in the middle: a song's row and a video's row crossfaded as two rows drew two cyan
        // discs at half strength each, so ⏯ itself dimmed mid-turn on song to home (gate A on r20, note 4: upright 13.847 s),
        // and the swapped row came in off the turn's curve (folded, ⏮ and ⏭ ahead of the picture). Now ⏯ stays at full and
        // changes only its glyph, and each outer place changes its key in place, all on the turn's curve (Transport.body).
        let song = playing != nil
        let stremio = !song && (model.status?.session?.pkg == "com.stremio.one" || starting != nil)
        let known = knownNext
        // Nothing follows: a film, or the last episode of a show whose episodes are known. An episode whose next isn't
        // worked out yet keeps ⏭ lit (it works it out on the press).
        let nothingNext = known.next == nil && (known.known || !episodeOn)
        let videoIdle = idle && !song
        HStack(spacing: 0) {
            place(song) { PlayModes(keys: [.shuffle], size: size) } video: {
                Group {
                    if stremio { GlassButton(icon: "backward.end.fill", label: nextUp.previous.map { "Start over, or \($0.subtitle)" } ?? "Start over", size: size) { StremioBack.press(model) } }
                    else { GlassKey(icon: "backward.end.fill", label: "Previous", key: "previous", size: size) }
                }.turnDim(videoIdle)
            }
            place(song) { GlassKey(icon: "backward.end.fill", label: "Previous song", key: "previous", size: size) } video: {
                Group {
                    if stremio { SeekButton(icon: "gobackward.10", label: "Back 10 seconds", step: -1, size: size) } else { GlassKey(icon: "gobackward.10", label: "Rewind", key: "rewind", size: size) }
                }.turnDim(videoIdle)
            }
            playKey(song: song, stremio: stremio).frame(maxWidth: .infinity)
            place(song) { GlassKey(icon: "forward.end.fill", label: "Next song", key: "next", size: size) } video: {
                Group {
                    if stremio { SeekButton(icon: "goforward.10", label: "Forward 10 seconds", step: 1, size: size) } else { GlassKey(icon: "goforward.10", label: "Fast forward", key: "forward", size: size) }
                }.turnDim(videoIdle)
            }
            // Nothing follows: ⏭ in its place, dimmed, as with nothing on, never a hole that reads as a missing key
            // (Richard, 11-05; gate on 5dea295). One key whatever it knows, so nothing NextUp learns later swaps it.
            place(song) { PlayModes(keys: [.repeatMode], size: size) } video: {
                Group {
                    if stremio { NextEpisodeKey(next: known.next, nothing: nothingNext, size: size) }
                    else { GlassKey(icon: "forward.end.fill", label: "Next", key: "next", size: size) }
                }.turnDim(videoIdle)
            }
        }
        // Shuffle and repeat show what Mint says: read here too, not only on Music.
        .task(id: song) { if song { await QueueStore.shared.read() } }
        // Failed: nothing to control but stopping, which is the held ⏯.
        // Connecting on an old kept reading (nothing heard from the TV yet this launch, no start under way): the row, a
        // song's or the TV's, waits at 40 % with the kept picture dimmed over it, rather than a bright ▶ saying it's paused
        // when it may be playing (r33: ▶, then ⏸ a second later).
        // Moved frame by frame (TurnOpacity), as the picture is: a plain opacity ran on by itself while the main thread was
        // stuck after the first reading, and the keys stood full over a picture that hadn't begun to turn (gate A on r22, A:
        // upright 14.230 s, keys 74-78 % with the picture at 0 %; sideways 11.677 s).
        // Not again under a TV that is out: the whole page is dimmed once then (outDim), and twice over this row stood at a seventh
        // beside a pad at a third.
        .modifier(TurnOpacity(p: !TVModel.tvOut(model) && (connecting || (!song && failed)) ? 0.4 : 1))
        .settledAnimation(PictureTurn.curve, value: TVModel.tvOut(model), evenQuiet: true)
        .keysStill(connecting)
        // The first reading's turn too (evenQuiet), on the picture's curve, with ⏯'s glyph turning on the same curve: snapped
        // in that reading's quiet, and held 0.3 s for the glyph, the row went grey to full in one frame while the picture was
        // still the kept one (gate A on r22, A: folded 7.557 -> 7.625 s).
        .settledAnimation(PictureTurn.curve, value: connecting, evenQuiet: true)
        // The outer keys change kind with the app on the TV (Stremio's own seek and episode keys, else the TV's media
        // keys): a crossfade, not a swap, as the status comes in. On the turn's curve, as the rest of what's on changes,
        // the first reading's turn included.
        .settledAnimation(PictureTurn.curve, value: stremio, evenQuiet: true)
    }
    // One of the four outer places: the song's key or the video's, the other faded out in the same place and out of reach.
    func place<A: View, B: View>(_ song: Bool, @ViewBuilder _ a: () -> A, @ViewBuilder video b: () -> B) -> some View {
        ZStack {
            a().modifier(TurnOpacity(p: song ? 1 : 0)).allowsHitTesting(song).accessibilityHidden(!song)
            b().modifier(TurnOpacity(p: song ? 0 : 1)).allowsHitTesting(!song).accessibilityHidden(song)
        }
        .frame(maxWidth: .infinity)
    }
    // ⏯, the one key both rows share.
    func playKey(song: Bool, stremio: Bool) -> some View {
        // Says which it'll do, as on the Playing tab, once the TV's word is fresh.
        // Held, it stops: the flick's own control screen is gone, and Stop went with it to here.
        // A start shows pause from the throw on (r19: the key changed glyph mid-start for no reason). Failed, nothing is
        // playing, so it says play, with the row dimmed, never a dimmed pause over nothing (review of dfd490e); what the
        // TV says is on, if anything, decides it.
        // Dimmed with the row, it doesn't glow; with the TV out of reach it's grey, not a teal key that looks live
        // (later list 11-26).
        let videoIdle = idle && !song
        let shows: Bool? = ended ? false : song ? playing ?? nil : (failed ? (model.status?.session?.playing ?? false) : starting != nil ? true : model.videoPlaying)
        return PlayKey(playing: shows, tint: unreachable ? Color(white: 0.62) : TVLook.accent, size: playSize,
                       glow: glow && !(connecting || unreachable || (!song && failed)))
            // Idle, ⏯ is live only when there is a song of Mint's to carry on with; with none it would send a bare play
            // to whatever holds the TV's media key (gate on 56b9d60), so it waits dimmed with the others.
            .turnDim(videoIdle && model.nowMusic == nil)
            // Idle with a song of Mint's to carry on: ⏯ says it's the music's key (12-16 reviews: a half-lit ⏯ among
            // dead keys, nobody could tell what it would do).
            .overlay(alignment: .topTrailing) {
                Image(systemName: "music.note").font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
                    .frame(width: 22, height: 22).background(.white, in: Circle()).offset(x: 4, y: -4)
                    .modifier(TurnOpacity(p: videoIdle && model.nowMusic != nil && !unreachable ? 1 : 0))
                    .accessibilityHidden(true)
            }
            .accessibilityHint(videoIdle && model.nowMusic != nil ? "Plays the last song in Mint" : "")
            .contextMenu {
                if !song {
                    Button("Stop", systemImage: "stop.fill") {
                        // Held while a flicked film is still starting, it calls the start off too.
                        if model.starting != nil { model.stopStart() }
                        model.key(stremio ? "back" : "stop")
                        Task { try? await Task.sleep(nanoseconds: 1_200_000_000); await model.load() }
                    }
                }
            }
    }
    // The next episode as the show on knows it: NextUp's, only while NextUp is about the show on (or the one being
    // started) and, when the TV names the episode, about that episode. Read this way, ⏭ follows the reading itself and
    // turns in its frame, on its curve: NextUp is worked out a moment after each reading, so ⏭ keyed to it greyed 30 ms
    // after the turn had begun (episode to film), or lit alone ahead of it (idle to episode), as a snap while the rest
    // eased (r16 remote-cycle folded 16.325 s and 47.362 s, upright 38.545 s).
    var knownNext: (known: Bool, next: MediaItem?) {
        guard let s = nextUp.series else { return (false, nil) }
        let session = model.status?.session
        let names = [session?.showName, starting?.title].compactMap { $0 }
        guard names.contains(where: { TVStatus.Session.sameName($0, s.title) }) else { return (false, nil) }
        if starting == nil, let se = session?.seasonEpisode, let m = NextUp.cached(s.imdb),
           let cur = m.episodes.first(where: { $0.id == s.current }), cur.season != se.season || cur.episode != se.episode {
            return (false, nil)
        }
        return (true, nextUp.next)
    }
    // Nothing heard yet this launch, and the kept reading too old to stand for now. A recent kept reading draws the row at
    // full strength with its kept play state (gate A on r8, note: 40 % for 2.9 s on every cold open); a press before the
    // answer goes as one with no known state (togglePlay's stale path).
    // A kept song's keys the same (gate A on r22, A): the old kept face is dimmed whole, picture and keys alike.
    var connecting: Bool { model.keptOld }
    // The Mac or the TV out of reach: nothing this row sends would land.
    var unreachable: Bool { playing == nil && TVModel.tvOut(model) }
}

// Stremio's ⏭: the next episode's own key when it's known; for an episode whose next isn't worked out yet, the light runs
// round the key from the press until the next one is thrown (or it says it couldn't), so the press answers at once (r19:
// up to 2 s with no response); dimmed in its place when nothing follows. One view for all three, so a change between them
// is an opacity on the turn's curve, never a view swapped in on its own a frame from the rest (r16).
struct NextEpisodeKey: View {
    @Environment(TVModel.self) var model
    var next: MediaItem?
    var nothing = false
    var size: CGFloat
    @State private var busy = false
    // Pressed, and that episode on its way.
    var starting: Bool { model.starting.map { s in !s.failed && !s.played && s.line != nil && s.line == next.flatMap { ShelfSend.episodeLine($0) } } ?? false }
    // The build's recording presses it the way a finger does (the realnext pose).
    static let press = Notification.Name("ResolvingNextKey.press")
    var body: some View {
        GlassButton(icon: "forward.end.fill", label: nothing ? "Nothing next" : next.map { "Next episode, \($0.subtitle)" } ?? "Next episode", size: size) { press() }
        // Its own press, or the Now Playing card's next-episode link working the same thing out.
        .overlay { if !nothing, busy || model.resolvingNext || starting { LoadingRing(radius: size / 2).frame(width: size, height: size).transition(.opacity) } }
        .animation(.easeOut(duration: 0.15), value: busy || model.resolvingNext || starting)
        .disabled(nothing)
        .modifier(TurnOpacity(p: nothing ? 0.35 : 1)).keysStill(nothing)
        .onReceive(NotificationCenter.default.publisher(for: Self.press)) { _ in if next == nil, !nothing { go() } }
    }
    func press() {
        HandLog.note("the Next key pressed: \(next.flatMap { ShelfSend.episodeLine($0) } ?? "the next one not known yet")\(nothing ? ", nothing follows" : "")\(busy ? ", looking for it already" : "")\(model.resolvingNext ? ", the card's link is looking" : "")")
        guard !nothing else { HandLog.note("the Next key: nothing done, nothing follows"); return }
        // It starts now, from the source that is playing, and he stays on the Remote. (To have the episode's page come up instead,
        // as before: model.flick(FlickTarget(item: next, source: .stremio, ready: true, chosen: true)), here, in go() and in StremioBack.)
        if let next { Thrower.playEpisode(model, next) } else { go() }
    }
    func go() {
            guard !busy, !model.resolvingNext else { HandLog.note("the Next key: nothing done, it is being looked for already"); return }
            busy = true
            Task {
                NextUp.shared.forget(); NextUp.shared.follow(model.status)
                for _ in 0..<20 where NextUp.shared.next == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
                // Stremio ignores the TV's own skip keys, so with no next episode found there's nothing to send: said so,
                // never a key that does nothing (real-TV test, 2026-11-05).
                if let n = NextUp.shared.next { Thrower.playEpisode(model, n) } else { HandLog.note("the Next key: none found in 2 s"); model.say("Couldn’t find the next episode") }
                busy = false
            }
    }
}

// MARK: - Apps
struct Banner: View {
    @Environment(TVModel.self) var model
    let app: TVStatus.App
    var browses = false
    // Its width where a row fits its tiles to the room (the Remote's tiles, three across); the launcher's own otherwise.
    var width: CGFloat = TVLook.bannerSize.width
    // The press shows at once: the ring goes to the tile pressed and stays until the TV says which app is in front
    // (it took the open's round trip, 0.8 s and the next reading, about two seconds, with nothing on the tile to say
    // the press had landed).
    func open() { model.tick(); model.opening(app.pkg); model.post("open", ["pkg": app.pkg]) }
    var body: some View {
        Button {
            // An app with something to choose from opens that here; the rest go straight to the TV.
            // Stremio's tile is Watch, where its shelves already are (Richard, 2026-11-11).
            if browses, app.pkg == "com.stremio.one" { model.tick(); model.tab = 3 }
            // Mint's tile: Mint on the TV, and Music on the phone, its one home here (12-16 reviews: a second "Mint Music"
            // page beside the Music tab).
            else if browses, app.pkg == MediaSource.mint.pkg { open(); model.tab = 2 }
            else if browses, let s = MediaSource.of(pkg: app.pkg) { model.tick(); model.browsing = s }
            else if browses, app.pkg == "com.mint.letterboxd" { model.tick(); model.tab = 3 }
            else { open() }
        } label: {
            ZStack {
                // Some banners are a white logo on nothing, meant for a dark tile, like YouTube Music's.
                app.wide == true ? Color.black : TVLook.bannerTile
                if app.pkg == MintBanner.pkg { MintBanner() }
                else if app.hasIcon, let u = model.url("/api/tv/icon?pkg=\(app.pkg)&v=2") {
                    Art(url: u) { i in
                        // A banner that came out blank, a white logo flattened onto white, is never shown as it is.
                        if ImageStore.shared.isFlat(u) { BannerFallback(app: app) }
                        else if app.wide == true { i.resizable().scaledToFill() }
                        else {
                            VStack(spacing: 4) { i.resizable().scaledToFit().frame(width: 30, height: 30); Text(app.name).font(.caption.weight(.medium)).lineLimit(1).padding(.horizontal, 8) }
                        }
                    } placeholder: {
                        // Waiting for a wide banner: its brand's colour, never a grey tile over black.
                        if app.wide == true, let c = BannerFallback.brands[app.pkg] { Color(hex: c) } else { TVLook.bannerTile }
                    }
                } else { BannerFallback(app: app) }
            }
            .frame(width: width, height: width * TVLook.bannerSize.height / TVLook.bannerSize.width)
            .clipShape(RoundedRectangle(cornerRadius: TVLook.banner, style: .continuous))
            .overlay { FrontRing(pkg: app.pkg) }
            .overlay(alignment: .topTrailing) { OnTVMark(pkg: app.pkg, small: width < 100) }
            .shotSpot(browses && app.pkg == "com.stremio.one" ? "stremio" : "", pose: "stremiotile")
        }
        .buttonStyle(PressCard()).accessibilityLabel(app.name).accessibilityAddTraits(model.frontApp == app.pkg ? .isSelected : [])
        .contextMenu { if browses { Button("Open on TV", systemImage: "tv") { open() } } }
    }
}
// The ring round the app in front on the TV. A view of its own, so the TV's status changing redraws the rings, not
// every banner and its picture.
private struct FrontRing: View {
    @Environment(TVModel.self) var model
    let pkg: String
    var body: some View {
        let on = model.frontApp == pkg
        RoundedRectangle(cornerRadius: TVLook.banner, style: .continuous).strokeBorder(TVLook.accent, lineWidth: 2.5)
            // Pressed and not yet confirmed: the ring breathes, quietly, until the TV says the app is in front.
            .modifier(RingWaits(on: model.openingApp?.pkg == pkg))
            .opacity(on ? 1 : 0)
            // Settled: coming back to the page, the ring is simply where it is; it only moves in front of him.
            .settledAnimation(.easeOut(duration: 0.15), value: on)
            .accessibilityHidden(true)
    }
}
// The ring's meaning, said on the tile: a small TV in the ring's cyan at its corner, once the TV says this app is in front
// (gate 276: the cyan ring alone had no stated meaning). Not while a press is still waiting for the TV's word.
private struct OnTVMark: View {
    @Environment(TVModel.self) var model
    let pkg: String
    // None on the Remote's smaller tiles (under 100 pt), where the cyan ring says it alone: the mark covered the end of the
    // logo ("YouTu", "stre…", round 1 of tv-remote-1129).
    var small = false
    var body: some View {
        let on = model.frontApp == pkg && model.openingApp?.pkg != pkg
        Image(systemName: "tv.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(.black.opacity(0.85))
            .frame(width: 20, height: 20).background(TVLook.accent, in: Circle())
            .padding(5)
            .opacity(on && !small ? 1 : 0)
            .settledAnimation(.easeOut(duration: 0.15), value: on)
            .accessibilityHidden(true)
    }
}
// Mint's banner, made from Mint's own icon and its name, as YouTube Music's is its mark and its name: the banner Mint
// ships is a play triangle on a dark block beside thin words on mint, which read as home-made beside the real ones
// (gate 276, law 3).
struct MintBanner: View {
    static let pkg = "com.codex.musicwebtv"
    // A thumbnail beside the app's own name: the icon alone, no words too small to read.
    var iconOnly = false
    var body: some View {
        GeometryReader { g in
            let h = g.size.height
            HStack(spacing: h * 0.13) {
                Image("MintIcon").resizable().interpolation(.high).scaledToFit().frame(width: h * (iconOnly ? 0.66 : 0.46), height: h * (iconOnly ? 0.66 : 0.46))
                if !iconOnly { Text("Mint Music").font(.system(size: h * 0.2, weight: .bold)).tracking(-0.2).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.6) }
            }
            .padding(.horizontal, iconOnly ? 0 : h * 0.16)
            .frame(width: g.size.width, height: h)
        }
        .background(Color(hex: 0x263238))
        .accessibilityHidden(true)
    }
}
// The glyph's answer to a press with the TV out: a small nod, by its size alone. The system's own symbol bounce held the whole app
// the first time it was drawn, with the key under the finger lit and stuck: over a second in two films, 52 s in one.
struct Nod: ViewModifier {
    let on: Int
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: 1.0, trigger: on) { c, size in c.scaleEffect(size) } keyframes: { _ in
            CubicKeyframe(still ? 1 : 1.18, duration: 0.14)
            CubicKeyframe(still ? 1 : 0.95, duration: 0.13)
            CubicKeyframe(1, duration: 0.15)
        }
    }
}
private struct RingWaits: ViewModifier {
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    // One view throughout, its strength eased both ways: swapped for another when the TV confirmed, the ring jumped from
    // wherever its breath was (as low as 45 %) to full in one frame.
    @State private var dim = false
    func body(content: Content) -> some View {
        content
            .opacity(dim ? 0.45 : 1)
            .animation(on && !still ? .easeInOut(duration: 0.7).repeatForever(autoreverses: true) : .easeOut(duration: 0.2), value: dim)
            .onChange(of: on, initial: true) { _, now in dim = now && !still }
    }
}
// A banner drawn here, for an app whose own is missing or came out blank: its brand's colour, its mark where it has a
// simple one, and its name in the launcher's weight. Never a white card, never an icon in a grey box.
struct BannerFallback: View {
    let app: TVStatus.App
    var monogram: some View {
        Text(String(app.name.prefix(1)).uppercased()).font(.system(size: 17, weight: .heavy, design: .rounded))
            .frame(width: 34, height: 34).background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
    static let brands: [String: UInt32] = ["com.google.android.youtube.tvmusic": 0x0F0F0F, "flar2.homebutton": 0x1E3A5F, "com.netflix.ninja": 0x141414,
                                           "com.stremio.one": 0x19152C, "com.codex.musicwebtv": 0x1F9E78, "com.mint.letterboxd": 0x202830]
    var body: some View {
        ZStack {
            Self.brands[app.pkg].map { Color(hex: $0) } ?? TVLook.bannerTile
            HStack(spacing: 9) {
                if app.pkg == "com.google.android.youtube.tvmusic" {
                    // YouTube Music's mark: a red disc, a white ring, a play triangle.
                    ZStack {
                        Circle().fill(Color(hex: 0xFF0033))
                        Circle().strokeBorder(.white, lineWidth: 1.8).padding(6)
                        Image(systemName: "play.fill").font(.system(size: 8, weight: .bold)).offset(x: 0.6)
                    }
                    .frame(width: 30, height: 30)
                } else if app.hasIcon, let u = TVBridge.url("/api/tv/icon?pkg=\(app.pkg)&v=2"), !ImageStore.shared.isFlat(u) {
                    // Its own icon beside its name, when it has one with something in it.
                    Art(url: u) { i in
                        i.resizable().scaledToFit().frame(width: 34, height: 34).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    } placeholder: { monogram }
                } else {
                    // No mark of its own: a drawn one, its initial on a lighter disc, so the tile is never words alone.
                    monogram
                }
                Text(app.name).font(.system(size: 15, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
        }
        .accessibilityHidden(true)
    }
}
// A section of the Apps tab: every app in it on the page, in rows that wrap at the width the tab gives it, never a
// sideways row with its fifth tile cut at the edge (gate 276).
struct BannerRow: View {
    let title: String, apps: [TVStatus.App]
    var across: Int
    var width: CGFloat
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RowTitle(title)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(width), spacing: TVLook.gap, alignment: .leading), count: max(across, 1)), alignment: .leading, spacing: TVLook.gap) {
                ForEach(apps) { Banner(app: $0, browses: true, width: width) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    // How many across for this many tiles in this width: as many as fit at the launcher's size (at least two), then
    // fewer if that leaves fewer holes in the last row (six in a row of four would be four and two; it's three and three).
    static func across(_ n: Int, in w: CGFloat) -> Int {
        let fit = max(2, Int((w + TVLook.gap) / (TVLook.bannerSize.width + TVLook.gap)))
        guard n > 0 else { return fit }
        return (2...fit).reversed().min { a, b in
            let ha = (a - n % a) % a + (a > n ? a - n : 0), hb = (b - n % b) % b + (b > n ? b - n : 0)
            return ha != hb ? ha < hb : a > b
        } ?? fit
    }
    static func width(_ across: Int, in w: CGFloat) -> CGFloat { max(40, (w - CGFloat(across - 1) * TVLook.gap) / CGFloat(across)) }
}
struct AppsTab: View {
    @Environment(TVModel.self) var model
    @Environment(\.paneLayout) private var panes
    static let listen = ["com.codex.musicwebtv", "com.google.android.youtube.tvmusic"]
    static let tools: Set<String> = ["com.android.tv.settings", "com.android.vending", "com.cxinventor.file.explorer", "com.esaba.downloader", "flar2.homebutton", "com.macropinch.axe"]
    // Never offered on the phone at all: no games.
    static let hidden: Set<String> = ["com.google.android.play.games"]
    static let watchOrder = ["com.mint.letterboxd", "com.stremio.one", "com.google.android.youtube.tv", "com.google.android.youtube.tvunplugged", "com.netflix.ninja", "com.plexapp.android", "com.apple.atve.androidtv.appletv", "com.amazon.amazonvideo.livingroom", "com.cbs.ott"]
    var all: [TVStatus.App] { (model.status?.apps ?? []).filter { !Self.hidden.contains($0.pkg) } }
    static func watching(_ all: [TVStatus.App]) -> [TVStatus.App] {
        let rest = all.filter { !tools.contains($0.pkg) && !listen.contains($0.pkg) && !hidden.contains($0.pkg) }
        return rest.sorted { (watchOrder.firstIndex(of: $0.pkg) ?? 99) < (watchOrder.firstIndex(of: $1.pkg) ?? 99) }
    }
    var watch: [TVStatus.App] { Self.watching(all) }
    var listen: [TVStatus.App] { Self.listen.compactMap { p in all.first { $0.pkg == p } } }
    var tools: [TVStatus.App] { all.filter { Self.tools.contains($0.pkg) } }
    var away: Bool { TVModel.tvOut(model) }
    // Out of reach, the rows step back under the words for it. They still answer: Stremio's and Mint's open here on the
    // phone, and the rest say the TV didn't get it.
    @ViewBuilder func row(_ title: String, _ apps: [TVStatus.App], across: Int, width: CGFloat) -> some View {
        if !apps.isEmpty { BannerRow(title: title, apps: apps, across: across, width: width).opacity(away ? 0.5 : 1).animation(.easeOut(duration: 0.35), value: away) }
    }
    // The room the rows have, inside the page's 20 pt sides: the whole column folded and open upright, each pane open flat
    // (both panes' tiles take the narrower pane's size, so the same kind of tile is one size on both sides; gate 276).
    @State private var pageWidth: CGFloat = 0
    @State private var leftWidth: CGFloat = 0
    @State private var rightWidth: CGFloat = 0
    // Open flat, the right pane starts its first heading level with "Watch", under the search on the left.
    @State private var barRoom: CGFloat = 0
    func measured(_ w: Binding<CGFloat>) -> some View {
        Color.clear.frame(height: 0).onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if abs($0 - w.wrappedValue) > 0.5 { w.wrappedValue = $0 } }
    }

    // Folded and open upright: Watch as many across as leave no holes; open upright Listen and Tools share one band, two
    // each, rather than two rows of two with half the screen empty beside them.
    @ViewBuilder var rows: some View {
        let w = max(pageWidth - 40, 1)
        let a = BannerRow.across(watch.count, in: w)
        row("Watch", watch, across: a, width: BannerRow.width(a, in: w))
        if w >= 520, !listen.isEmpty, !tools.isEmpty {
            let half = (w - TVLook.gap * 2) / 2
            HStack(alignment: .top, spacing: TVLook.gap * 2) {
                row("Listen", listen, across: 2, width: BannerRow.width(2, in: half)).frame(width: half, alignment: .leading)
                row("Tools", tools, across: 2, width: BannerRow.width(2, in: half)).frame(width: half, alignment: .leading)
            }
        } else {
            let b = BannerRow.across(max(listen.count, tools.count), in: w)
            row("Listen", listen, across: b, width: BannerRow.width(b, in: w))
            row("Tools", tools, across: b, width: BannerRow.width(b, in: w))
        }
    }
    // Open flat: two across each side, at one width.
    // Two across in each pane at one width: the narrower pane's room inside its 20 pt sides, so the right pane's two
    // end where Settings' cards do, and the left's are the same size (fifth pass).
    static let railClear: CGFloat = 66
    var paneTile: CGFloat { BannerRow.width(2, in: max(min(leftWidth - 40, rightWidth - 20 - Self.railClear), 1)) }
    // Before the first answer, the shape of the page instead of a blank one.
    var waiting: some View {
        HStack(spacing: TVLook.gap) {
            ForEach(0..<6, id: \.self) { _ in
                RoundedRectangle(cornerRadius: TVLook.banner, style: .continuous).fill(.white.opacity(0.08)).frame(width: TVLook.bannerSize.width, height: TVLook.bannerSize.height)
            }
        }
        // minWidth 0, so six banners never widen the page they wait on (the cold-entry jump).
        .padding(.horizontal, 20).frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).clipped()
    }
    var body: some View {
        let _ = SwipeLog.mark("body apps")
        content.navigationDestination(item: Binding(get: { model.browsing }, set: { model.browsing = $0 })) { AppBrowse(source: $0).underFlick(barHidden: true) }
            #if os(iOS)
            .onChange(of: model.browsing) { _, b in HitchLog.shared.note(b == nil ? "Apps pop app page" : "Apps push app page") }
            #endif
    }
    @ViewBuilder var content: some View {
        if all.isEmpty {
            ScrollView { VStack(alignment: .leading, spacing: 24) { PageHeading("Apps").padding(.horizontal, 20); waiting }.padding(.vertical, 12) }.backToTop()
        } else if panes {
            FoldSplit {
                ScrollView {
                    // The field opens the one search (the Search tab); a copied link pasted here still goes to the TV.
                    VStack(alignment: .leading, spacing: 26) {
                        // The field as wide as the grid under it, so the column has one right edge (fifth pass).
                        PageHeading("Apps").padding(.horizontal, 20)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if abs($0 - barRoom) > 0.5 { barRoom = $0 } }
                        row("Watch", watch, across: 2, width: paneTile).padding(.horizontal, 20)
                    }
                    .padding(.vertical, 12)
                    .background(alignment: .top) { measured($leftWidth) }
                }
                .backToTop(posed: false)
            } right: {
                // Unfolded, the apps go on across the fold: what he watches with the search on the left, what he listens
                // with and the TV's tools on the right. Only apps on this tab (Richard's choice, 2026-11-10): Continue
                // watching is Watch's and Recently played is Playing's.
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        Color.clear.frame(height: barRoom)
                        row("Listen", listen, across: 2, width: paneTile)
                        row("Tools", tools, across: 2, width: paneTile)
                    }
                    // Inside a tab's page the right pane's room runs about 16 pt under the side bar, where Settings'
                    // does: kept 66 pt clear, so the tiles end 50 pt short of the bar where Settings' cards do (fifth pass, measured).
                    .padding(.leading, 20).padding(.trailing, Self.railClear)
                    .padding(.vertical, 12)
                    .background(alignment: .top) { measured($rightWidth) }
                }
                .backToTop()
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    PageHeading("Apps").padding(.horizontal, 20)
                    rows.padding(.horizontal, 20)
                }
                .padding(.vertical, 12)
                .background(alignment: .top) { measured($pageWidth) }
            }
            .backToTop()
        }
    }
}

// Ten seconds back or on in Stremio. Taps add up while the TV catches up: the button in the direction it's going shows
// how far, in seconds, until the TV's own report has it.
struct SeekButton: View {
    @Environment(TVModel.self) var model
    @ObservedObject private var seeker = SeekQueue.shared
    let icon: String, label: String, step: Int
    var size: CGFloat = 56
    var body: some View {
        let net = Int(seeker.offset(for: model.status?.session) / 1000)
        let mine = step > 0 ? net > 0 : net < 0
        Button { seeker.add(step, for: model.status?.session, model: model) } label: {
            ZStack {
                if mine {
                    Text((net > 0 ? "+" : "−") + "\(abs(net))").font(.system(size: size * 0.3, weight: .semibold).monospacedDigit())
                        .foregroundStyle(TVLook.accent).contentTransition(.numericText(value: Double(net)))
                        .transition(.barTurn)
                } else {
                    Image(systemName: icon).font(.system(size: size * 0.39, weight: .medium)).transition(.barTurn)
                }
            }
            .frame(width: size, height: size).contentShape(Circle())
        }
        // Still on its way after a moment: a ring turning round the key that shows how far, easier to see than anything
        // on a long film's bar.
        .overlay { if mine && seeker.spinning { SpinRing().transition(.opacity) } }
        .buttonStyle(.plain).keyGlass().accessibilityLabel(label)
        .accessibilityValue(mine ? "\(abs(net)) seconds" : "")
        .animation(.easeOut(duration: 0.2), value: mine && seeker.spinning)
        .animation(.snappy(duration: 0.2), value: net)
    }
}

private struct SpinRing: View {
    @State private var turn = false
    var body: some View {
        Circle().trim(from: 0, to: 0.28).stroke(TVLook.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            .padding(1.5)
            .rotationEffect(.degrees(turn ? 360 : 0))
            .onAppear { withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { turn = true } }
            .allowsHitTesting(false)
    }
}

// The bar itself, for songs and films alike. With nothing to show yet, just the empty track. When jumps are on their
// way, the part the TV hasn't confirmed is drawn at half strength, from where it is to where it's going, and once
// that's taken a while a small spinner sits at the head.
struct ProgressTrack: View {
    let fraction: Double?
    var thick: CGFloat = 6
    var fill: AnyShapeStyle = AnyShapeStyle(TVLook.accent)
    var confirmed: Double? = nil
    var spinning = false
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, at = { (f: Double) in w * min(1, max(0, f)) }
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.18)).frame(height: thick)
                if let fraction {
                    if let confirmed, abs(confirmed - fraction) > 0.0005 {
                        Capsule().fill(TVLook.accent.opacity(0.5)).frame(width: max(thick, at(max(confirmed, fraction))), height: thick)
                        Capsule().fill(fill).frame(width: max(thick, at(min(confirmed, fraction))), height: thick)
                    } else {
                        Capsule().fill(fill).frame(width: max(thick, at(fraction)), height: thick)
                    }
                    if spinning {
                        ProgressView().controlSize(.small).tint(.white).scaleEffect(0.7).frame(width: 14, height: 14)
                            .offset(x: min(max(at(fraction) - 7, 0), max(w - 14, 0)))
                            .transition(.opacity)
                    }
                }
            }
            .frame(maxHeight: .infinity)
            .animation(.easeOut(duration: 0.2), value: spinning)
        }
    }
}
// MARK: - Films
struct FilmCard: View {
    @Environment(TVModel.self) var model
    let film: Film
    @State private var place = FrameBox()
    var body: some View {
        Button { guard Date().timeIntervalSince(ShelfHand.shared.handledAt) >= 0.35 else { return }; model.tick(); FlickCardButton.tap(model, film.media, .stremio, origin: place.rect) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Art(url: URL(string: film.poster)) { i in i.resizable().scaledToFill() } placeholder: { Color.white.opacity(0.08) }
                    .frame(width: 118, height: 177).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .measured(place)
                VStack(alignment: .leading, spacing: 1) {
                    Text(film.title).font(.footnote.weight(.semibold)).lineLimit(1)
                    if !film.note.isEmpty { Text(film.note).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                }
                .frame(width: 118, alignment: .leading)
            }
        }.buttonStyle(PressCard(lifts: true)).modifier(RowFlick(item: film.media, source: .stremio, width: 118, place: place)).accessibilityLabel(film.title)
    }
}
struct FilmRow: View {
    let title: String, films: [Film]
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RowHeader(title: title, route: .films(title, films)).padding(.leading, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) { ForEach(films) { FilmCard(film: $0) } }.padding(.horizontal, 20).scrollTargetLayout()
            }
            .rowEdge()
        }
    }
}
struct FilmList: View {
    @Environment(TVModel.self) var model
    let title: String, films: [Film]
    var body: some View {
        RowList(title: title) {
            ForEach(films) { film in
                FlickRowBox(item: film.media, source: .stremio, width: 50, label: { place in AnyView(
                    HStack(spacing: 12) {
                        Art(url: URL(string: film.poster)) { $0.resizable().scaledToFill() } placeholder: { Color.white.opacity(0.08) }
                            .frame(width: 50, height: 75).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .measured(place)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(film.title).font(.body.weight(.semibold)).lineLimit(2)
                            HStack(spacing: 6) {
                                if !film.year.isEmpty { Text(film.year) }
                                if !film.note.isEmpty, film.note != film.year { Text(film.note).lineLimit(1) }
                            }.font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "tv").foregroundStyle(TVLook.accent).accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                ) })
            }
        }
    }
}
// Films and shows to pick from: what's on the TV's own Stremio home, Letterboxd's picks and friends, and Stremio's
// catalogue, popular, top rated, new, by genre and by search. Every card flicks like anywhere else.
struct FilmsTab: View {
    @Environment(TVModel.self) var model
    // Films or shows, kept through unfolding, which rebuilds the layout. The lists themselves live for the app's life.
    @SceneStorage("watchKind") private var kind = "movie"
    var films: BrowseStore { .discover("movie") }
    var shows: BrowseStore { .discover("series") }
    static let genres = ["Action", "Adventure", "Animation", "Comedy", "Crime", "Documentary", "Drama", "Family", "Fantasy", "History", "Horror", "Mystery", "Romance", "Sci-Fi", "Thriller", "War", "Western"]
    @Environment(\.paneLayout) private var panes
    var body: some View {
        let _ = SwipeLog.mark("body films")
        // Films or shows only swaps the rows: the switch itself, the search and the place on the page stay put.
        Group {
            // Unfolded, the rows take turns on each side of the fold, as on an app's own page, rather than running across it.
            if panes {
                FoldSplit { DiscoverColumn(store: kind == "movie" ? films : shows, kind: $kind, part: .left) }
                    right: { DiscoverColumn(store: kind == "movie" ? films : shows, kind: $kind, part: .right) }
            } else {
                DiscoverColumn(store: kind == "movie" ? films : shows, kind: $kind)
            }
        }
    }
}
// Watch's one filter: films or shows, and the genre, in a menu beside the page's name.
struct WatchFilterKey: View {
    @Environment(TVModel.self) var model
    @SceneStorage("watchKind") private var kind = "movie"
    @ObservedObject private var films = BrowseStore.discover("movie")
    @ObservedObject private var shows = BrowseStore.discover("series")
    var store: BrowseStore { kind == "movie" ? films : shows }
    var body: some View {
        Menu {
            Picker("Kind", selection: $kind) { Text("Films").tag("movie"); Text("Shows").tag("series") }
            Picker("Genre", selection: Binding(get: { store.genre }, set: { g in
                let st = store
                st.genre = g
                Task { await st.load(force: true) }
            })) {
                Text("All genres").tag("")
                ForEach(FilmsTab.genres, id: \.self) { Text($0).tag($0) }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease").font(.system(size: 15, weight: .semibold))
                Text((kind == "movie" ? "Films" : "Shows") + (store.genre.isEmpty ? "" : " · " + store.genre)).font(.system(size: 16, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14).frame(height: 44)
            .background(.white.opacity(0.12), in: Capsule())
            .contentShape(Capsule())
        }
        .haptic(.tick, trigger: kind)
        .accessibilityLabel("Filter: " + (kind == "movie" ? "films" : "shows") + (store.genre.isEmpty ? "" : ", " + store.genre))
    }
}
struct DiscoverColumn: View {
    @Environment(TVModel.self) var model
    @ObservedObject var store: BrowseStore
    @Binding var kind: String
    var part = BrowseColumn.Part.all
    // Both lists, so where he is stays put above the switch while the other kind's rows are still coming.
    @ObservedObject private var films = BrowseStore.discover("movie")
    @ObservedObject private var shows = BrowseStore.discover("series")
    @ObservedObject private var home = BrowseStore.shared(.stremio)
    @FocusState private var searchFocused: Bool
    // How wide the column is, for whether a found list is all on screen (then its heading is no door).
    @State private var paneWidth: CGFloat = 0
    static let continueTitle = "Continue watching"
    // Films and shows together, so it sits above the switch and belongs to neither: the page's first row, and its home
    // since it left the Apps tab (Richard's choice, 2026-11-10). Only ever Stremio's own row, the one under a film on
    // Playing and on Stremio's page, so there's one list of where he is everywhere: nothing until that one is in, never a
    // different list that then swaps.
    var continuing: MediaRow? {
        guard store.query.isEmpty else { return nil }
        return home.rows.first { $0.title == Self.continueTitle && !$0.items.isEmpty }.map { model.shelf($0) }
    }
    // What's in Continue watching isn't shown again further down. A row left with fewer than four isn't shown alone, and
    // never under another row's name, which would then say something false ("Top rated" over a friend's pick): what's
    // left of the short ones goes together at the end, as "More to watch", once each, if there are enough of them.
    // Worked out when the lists change, not on every redraw of the column.
    @State private var built: [MediaRow]?
    var rows: [MediaRow] { built ?? computeRows() }
    func computeRows() -> [MediaRow] {
        // What a search found is shown as found, under its own name, however few: regrouped like the shelves, one show
        // found came out as "More to watch".
        // Only once the search has its answer: until then the page stays as it was, not the shelves as they came.
        if !store.query.trimmingCharacters(in: .whitespaces).isEmpty { return store.answered(store.query) ? store.rows : (built ?? []) }
        func key(_ i: MediaItem) -> String { i.stremioRef?.imdb ?? i.id }
        let mine = Set((continuing?.items ?? []).map(key))
        let kept = store.rows.filter { $0.title != Self.continueTitle }.compactMap { r -> MediaRow? in
            let items = r.items.filter { !mine.contains(key($0)) }
            return items.isEmpty ? nil : MediaRow(title: r.title, items: items)
        }
        var out: [MediaRow] = [], spare: [MediaItem] = []
        for r in kept { if r.items.count >= 4 { out.append(r) } else { spare += r.items } }
        var seen = Set(out.flatMap { $0.items.map(key) })
        spare = spare.filter { seen.insert(key($0)).inserted }
        // Always under their own name, never another row's: four or more make "More to watch". Fewer, with full rows on
        // the page, are dropped (a sparse shelf or a false heading are both worse than three fewer cards). With no full
        // row at all, whatever there is shows as "More to watch" rather than an empty page.
        if spare.count >= 4 || (out.isEmpty && !spare.isEmpty) { out.append(MediaRow(title: "More to watch", items: spare)) }
        return out
    }
    // Open on its side the shelves alternate between the panes. Continue watching leads the left one, so it counts as the
    // left's first shelf: with one other shelf that shelf goes right, never a right pane left empty (later list 11-26).
    var shown: [MediaRow] {
        let lead = continuing != nil || waitingForContinue ? 1 : 0
        return part == .all ? rows : rows.enumerated().filter { (($0.offset + lead) % 2 == 0) == (part == .left) }.map(\.element)
    }
    // Continue watching leads, as large cards, about two and a half across: what he throws most nights (brief 3.3).
    var leadWidth: CGFloat { paneWidth < 1 ? 150 : max(132, min(190, (paneWidth - 40 - 20) / 2.5)) }
    func shelf(_ row: MediaRow) -> some View {
        // What a search found is named for what it is ("Films", "Shows", as on the Apps page), not "Results"; and a list
        // short enough to be all on screen has no door to a page of the same few cards.
        let searched = !store.query.trimmingCharacters(in: .whitespaces).isEmpty && row.title == "Results"
        let title = searched ? (kind == "movie" ? "Films" : "Shows") : row.title
        let doorless = searched && 20 + CGFloat(row.items.count) * 124 + CGFloat(max(row.items.count - 1, 0)) * 10 <= max(paneWidth, 1)
        return ShelfRow(row: row, title: title, doorless: doorless, width: row.title == Self.continueTitle ? leadWidth : 124).equatable()
    }
    // Stremio's home not in yet, and there was a Continue watching last time: its room is kept, so it fills in rather than
    // arriving above the films and pushing them down (r18).
    var waitingForContinue: Bool { home.rows.isEmpty && !home.failed && UserDefaults.standard.bool(forKey: "hadContinueWatching") }
    @ViewBuilder var controls: some View {
        // One slot whose insides change, never two views swapped under the same id: as an if/else of a placeholder and a
        // shelf both given this id, the lazy stack kept the placeholder it had built, and Continue watching stayed four
        // grey boxes on every launch after the first (r26–r28: open and open portrait, where "hadContinueWatching" was
        // already set by the folded run; folded's own first launch never showed a placeholder, so it passed).
        if continuing != nil || waitingForContinue {
            VStack(alignment: .leading, spacing: 0) {
                if let continuing {
                    shelf(continuing)
                        // A newer row (the next episode, another title first) turns in place rather than cutting.
                        .settledAnimation(.easeOut(duration: 0.25), value: continuing.items)
                        .opacity(home.keptSince != nil ? 0.55 : 1)
                        // Said only from the real row on screen, so CI fails a pane still showing grey boxes, whatever the
                        // store holds (r28: the store had the rows, the screen didn't, and the check passed).
                        .task { _ = await TVBridge.data(TVBridge.url("/api/tv/applied?what=home&pane=\(part)"), timeout: 3) }
                } else {
                    PlaceholderShelf(cardWidth: leadWidth, cardHeight: MediaCard.height(leadWidth, .stremio), headed: true, title: Self.continueTitle,
                                     wide: UserDefaults.standard.array(forKey: "continueWide") as? [Bool] ?? [])
                }
            }
            .id(Self.continueTitle)
        }
        // Films or shows and the genre are one key beside the page's name (WatchFilterKey), not three rows in the middle
        // of the shelves; searching is the Search tab's (2026-11-20).
        if store.query.isEmpty { RecentRow(kind: kind) }
        // The waiting shelves stay until the rows made from the list are on the page, and fade out where the rows fade in
        // (both on the rows' own animation below). Taken down as the list itself arrived, an update before its rows were
        // worked out (built), they vanished at once and their space stood empty until the rows had faded in (gate A on r32,
        // low: open-realshow-upright 12.293-12.83 s).
        if rows.isEmpty {
            Group {
                if store.failed { ContentUnavailableView(TVModel.unreachedWord, systemImage: "wifi.exclamationmark", description: Text("Pull down to try again.")) }
                else if store.loading || (!store.rows.isEmpty && !computeRows().isEmpty) { VStack(alignment: .leading, spacing: 22) { ForEach(0..<3, id: \.self) { _ in PlaceholderShelf(headed: true) } } }
                else { ContentUnavailableView.search }
            }
            .frame(maxWidth: .infinity)
            .transition(.opacity)
        }
    }
    var body: some View {
        ScrollView {
            // Not lazy: every row is laid out before it can be reached, so the page's height never changes under a fling
            // to its end (2026-11-20: the last row arrived blank and the page crept after the bounce).
            VStack(alignment: .leading, spacing: 24) {
                if part != .right { controls }
                // The Mac can't be asked: the rows are the ones kept from last time, said so and dimmed.
                if part != .right, store.query.isEmpty, let since = store.keptSince ?? home.keptSince { KeptNote(since: since) }
                // Each kind's rows are their own, so switching crossfades the rows alone.
                ForEach(shown, id: \.title) { row in
                    shelf(row)
                    .opacity(store.keptSince != nil ? 0.55 : 1)
                    .id(kind + "/" + row.title)
                    .transition(.opacity)
                }
            }
            .padding(.vertical, 12)
            .animation(.easeInOut(duration: 0.25), value: kind)
            // Typing in the search takes the chips and Recently flicked away and brings the found rows; Continue watching
            // fills in over its waiting shapes; the catalogue's rows arrive. Each a fade, where each was a cut: the lists
            // are set outside any animation (the 2026-11-10 motion pass).
            .animation(.easeOut(duration: 0.25), value: store.query.isEmpty)
            .settledAnimation(.easeOut(duration: 0.25), value: continuing == nil)
            .settledAnimation(.easeOut(duration: 0.25), value: shown.map(\.title))
        }
        // No row snapping here: aligning a row to the scroll view's top as the page first filled in pulled the content up
        // under the large title, which then opened folded on some launches and large on others (r26). Nor a scroll target
        // layout: with one, the page rested with its first row at the top, past the stack's 12 pt top padding, so "Watch"
        // sat 12 pt above every other tab's title, faded, and folded cut off at the screen's top (d7c64e6 tv-3, TV-3).
        .scrollDismissesKeyboard(.immediately)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if abs($0 - paneWidth) > 0.5 { paneWidth = $0 } }
        .settledAnimation(.easeOut(duration: 0.25), value: (store.keptSince ?? home.keptSince) != nil)
        .backToTop(posed: part != .left)
        // Stremio's home, asked for here as well as at launch, and asked again until it's in: open, the launch's own ask
        // could be lost in the relayout of unfolding, and Continue watching sat as grey boxes for good (r26). A failure
        // takes the waiting row away rather than leaving its boxes up.
        .task(id: home.rows.isEmpty) {
            // One pane asks; both share the answer.
            guard part != .right else { return }
            var tries = 0
            while home.rows.isEmpty && !Task.isCancelled && tries < 8 {
                await home.loadHome()
                if !home.rows.isEmpty { break }
                tries += 1
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
        // Whether Stremio's home had a Continue watching, for keeping its room next time before it's in.
        .onChange(of: home.rows.isEmpty || !store.query.isEmpty ? nil : continuing != nil, initial: true) { _, v in
            if let v, part != .right { UserDefaults.standard.set(v, forKey: "hadContinueWatching") }
        }
        // And the shape of its first few cards (a video's is wide, a film's a poster), so the waiting row is drawn in them.
        .onChange(of: home.rows.isEmpty || !store.query.isEmpty ? nil : continuing.map { $0.items.prefix(4).map(\.isYouTube) }, initial: true) { _, w in
            if let w, part != .right { UserDefaults.standard.set(w, forKey: "continueWide") }
        }
        .refreshable { async let lead: Void = home.loadHome(force: true); await store.load(force: true); await lead }
        .task(id: kind) { await store.load() }
        .onChange(of: store.rows, initial: true) { _, _ in built = computeRows() }
        .onChange(of: home.rows) { _, _ in built = computeRows() }
        .onChange(of: store.query) { _, _ in built = computeRows() }
    }
}
// One of Watch's shelves, redrawn only when its own cards, name or size change. The column above it re-runs on every push
// and tab change (its Binding never compares equal), and every card on the page was drawn again with it: 89 card bodies
// and a 556 ms frame as a title page was pushed (CI 8260e0f, open upright).
struct ShelfRow: View, Equatable {
    let row: MediaRow
    let title: String
    let doorless: Bool
    let width: CGFloat
    static func == (a: Self, b: Self) -> Bool { a.width == b.width && a.doorless == b.doorless && a.title == b.title && a.row == b.row }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if doorless { RowTitle(title).padding(.leading, 20) }
            else { RowHeader(title: title, route: .media(MediaRow(title: title, items: row.items), .stremio)).padding(.leading, 20) }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(ShelfPlace.cards(row)) { c in FlickCardButton(item: c.item, source: .stremio, width: width) }
                }
                .padding(.horizontal, 20)
            }
            .rowEdge()
        }
    }
}
// What was last flicked from this phone, newest first. One tap has it in the hand again, episode and best stream
// already chosen, ready to flick.
struct RecentRow: View {
    @Environment(TVModel.self) var model
    @ObservedObject private var recent = RecentFlicks.shared
    // On Watch, only the kind the switch is on (Richard, 2026-11-07: "recently flicked should change based on if i choose
    // show or movie"). Nil elsewhere: everything.
    var kind: String? = nil
    var list: [RecentFlick] {
        guard let kind else { return recent.list }
        return recent.list.filter { ($0.item.stremioRef?.type ?? ($0.item.kind == "series" ? "series" : "movie")) == kind }
    }
    var body: some View {
        // Its own row only with four or more (2026-11-20: two posters in a row made for five).
        if list.count >= 4 {
            VStack(alignment: .leading, spacing: 0) {
                RowTitle("Recently flicked").padding(.leading, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 10) {
                        ForEach(list) { f in FlickCardButton(item: f.item, source: .stremio, width: 124, ready: true) }
                    }
                    .padding(.horizontal, 20)
                }
                .rowEdge()
            }
            .id(kind ?? "all")
            .transition(.opacity)
        }
    }
}
// A row still on its way: a title bar and a few card shapes, breathing.
// The cards are as big as the row's real ones, so nothing moves when it comes.
struct PlaceholderShelf: View {
    var cardWidth: CGFloat = 124
    var cardHeight: CGFloat = MediaCard.height(124, .stremio)
    // Where the row's own heading will be: the height of its line, so the cards start where they will.
    var headed = false
    // The row's own name when it's known (Continue watching), drawn as the real heading draws it, so it doesn't change
    // as the row comes (gate 3: the skeleton, then a different page).
    var title: String? = nil
    // Which cards are wide (a video's, 16:9 the cover's height, as MediaCard draws it), as the row had them last time;
    // empty, four posters. Drawn as four posters whatever the row held, a video's wide card replaced three tall tiles
    // as Continue watching came in (designer gate on polish-1127).
    var wide: [Bool] = []
    @State private var breathe = false
    var shapes: [CGFloat] {
        (wide.isEmpty ? Array(repeating: false, count: 4) : wide).map { MediaCard.cardWidth(cardWidth, .stremio, wide: $0) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: headed ? 8 : 10) {
            Group {
                if let title {
                    HStack(spacing: 5) {
                        Text(title).font(.title3.weight(.bold))
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
                    }
                } else {
                    Capsule().fill(.white.opacity(0.12)).frame(width: 150, height: 16)
                }
            }
                .frame(height: headed ? 25 : 16, alignment: .leading).padding(.leading, 20)
            // Each waiting card in the cover's own waiting look, the light running round it (ruling 9), never a flat grey slab (r20).
            HStack(spacing: 10) { ForEach(Array(shapes.enumerated()), id: \.offset) { _, w in CoverWait().frame(width: w, height: cardHeight).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous)).overlay { LoadingRing(radius: 6) } } }
                .padding(.leading, 20)
                // Faded out at the page's edge, as the real row is (RowEdge), not cut square.
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .mask {
                    HStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .leading, endPoint: .trailing).frame(width: 28)
                    }
                }
        }
        // minWidth 0: four cards are wider than a folded column, and without it their width widened the whole page,
        // which then drew about 90 pt to the left and snapped back once the real row came (the Apps cold-entry jump).
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).clipped()
        // A plain repeating fade rather than a phase animator, which would lay this out at its natural size. The repeating
        // animation is the opacity's alone: put on the whole row, it also eased the cards' widths as the page found its
        // width, and a waiting card was still growing when the real row cut in (gate 2 on chumby-fix-1127).
        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { $0.opacity(breathe ? 1 : 0.5) }
        .onAppear { breathe = true }
        .accessibilityHidden(true)
    }
}

// Where a film or video is, ticking along while it plays. Stremio's can be slid along or tapped to jump there on the TV;
// anything else only shows, as a thin line with nothing to catch a finger.
struct VideoProgress: View {
    @Environment(TVModel.self) var model
    @ObservedObject private var seeker = SeekQueue.shared
    let session: TVStatus.Session
    // False while the picture of the TV is the one kept from last time: then nothing ticks and nothing moves.
    var live = true
    // What the TV is doing, in the middle of the times, while it's still getting the film going.
    var note: String? = nil
    // Dimmed and out of reach until the film is really going; the note stays clear.
    var locked = false
    // Where the time sits with no length to draw a bar for: at the bar's start, on the Remote and on Playing alike, where
    // it stays when the length comes and the bar fades in under it (r35: a lone "1:23" floating mid-page under left-set
    // titles; review of dfd490e: centred on the Remote, left on Playing).
    var alone: HorizontalAlignment = .leading
    @State private var scrub: Double?
    // The spot asked for, shown until the TV is there. A newer one asked for meanwhile goes as soon as this lands.
    @State private var target: Double?
    @State private var seeking = false
    var duration: Double { session.duration ?? 0 }
    var scrubbable: Bool { session.pkg == "com.stremio.one" }
    var canSeek: Bool { scrubbable && session.canSeek == true && duration > 0 && live }
    // Where the TV's last word puts the film now, for the bar and the lip alike: the player's own answer to a jump for a moment
    // after it, else the reading run on. A reading that differs only in its clock is never published (TVModel.onlyTheClock), so
    // it can be an hour old and still be the one to count from.
    @MainActor static func reading(_ session: TVStatus.Session, live: Bool, model: TVModel, at date: Date) -> Double {
        let jumped = SeekQueue.shared.held(for: session, at: date)
        var now = jumped ?? (session.position ?? 0)
        // While a ⏯ press is held, the clock goes by the press, not the TV's last word: paused, it stops where it was
        // pressed (r18: it kept counting 0:05 to 0:08 under a paused key); played, it runs from the press.
        let held = model.playHeld
        let running = held?.playing ?? session.playing
        if jumped == nil, live, let at = session.sampledAt {
            // Frozen at the press: a reading taken after the press, the TV still playing on, is wound back to the press, or
            // the fresh readings the hold asks for carried the clock on under a paused key (r21: 0:04 to 0:07).
            if session.playing, let held, !held.playing { now += held.at.timeIntervalSince1970 * 1000 - at }
            else if running && session.playing { now += max(0, date.timeIntervalSince1970 * 1000 - at) }
            else if running, let h = held { now += max(0, date.timeIntervalSince(h.at) * 1000) }
        }
        return now
    }
    // Where the TV is known to be: the player's own answer to a jump for a moment after it, else the status.
    func confirmed(at date: Date) -> Double {
        var now = Self.reading(session, live: live, model: model, at: date)
        let running = model.playHeld?.playing ?? session.playing
        // Playing, the clock never steps back for a reading a few seconds behind (a stalled report repeating its last spot
        // with a fresh time): it holds where it was. It never runs on past the TV, or a real stall (buffering) would run it
        // ahead and then jump it back (r20). A real jump back (a seek, a restart) is more than 6 s, or asked.
        let key = session.description.joined(separator: "\n")
        if running && live && seeker.held(for: session, at: date) == nil && target == nil && floor.key == key {
            if now < floor.pos && floor.pos - now < 6000 { now = floor.pos }
        }
        floor.key = key; floor.pos = now; floor.at = date
        return max(0, duration > 0 ? min(now, duration) : now)
    }
    // The last spot shown and when, for the no-stepping-back rule. A reference, so writing it from a frame redraws nothing.
    final class ClockFloor { var key = ""; var pos: Double = 0; var at = Date.distantPast }
    @State private var floor = ClockFloor()
    // Ahead of that by any jumps tapped that the TV hasn't confirmed yet.
    func position(at date: Date) -> Double {
        let now = confirmed(at: date) + seeker.offset(for: session)
        return max(0, duration > 0 ? min(now, duration) : now)
    }
    func clock(_ ms: Double) -> String {
        let t = Int(max(0, ms) / 1000)
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
    func seek(to ms: Double) {
        model.tick()
        target = ms
        guard !seeking else { return }
        seeking = true
        Task {
            var sent = ms
            var landed: Double?
            while true {
                do {
                    let d = try await TVBridge.post("player-seek-to", ["ms": Int(sent)], timeout: 60)
                    landed = ((try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["position"] as? NSNumber)?.doubleValue
                } catch {
                    Haptic.fire(.fail)
                    model.say("Couldn’t move there"); landed = nil; break
                }
                guard let t = target, t != sent else { break }
                sent = t
            }
            // Where the player says it landed, taken on as the asked-for spot is let go, so the bar doesn't step back.
            if let landed { seeker.adopt(landed, for: session) } else { await model.load() }
            withAnimation(.snappy) { target = nil; seeking = false }
            if landed != nil { Task { await model.load() } }
        }
    }
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let now = position(at: ctx.date), shown = scrub ?? target ?? now
            // Opening on a recent kept reading (the picture and words already stand at full strength from it), the bar and times
            // stand with them, still, where that reading left them: hidden until the first fresh reading, they came in with
            // it, by a cut folded where a 193 ms main turn after that reading ate their fade (r15 cold-open-folded 7.876 ->
            // 7.983 s; r14 7.503 -> 7.567 s). Nothing ticks or can be dragged until the TV has answered.
            let kept = model.staleStatus && model.keptFresh && !locked
            let known = (live || kept) && session.position != nil
            let ahead = scrub == nil && target == nil && seeker.offset(for: session) != 0
            // No length yet (the real bridge has none for some episodes, or for the first 20 s): only where it's got to, in
            // the middle of the bar's place, never an empty track that looks like a bar and does nothing (r32). Nor before the
            // TV has said where it is (connecting): then the place is empty, not a grey bar claiming one (r33).
            let bar = (duration > 0 || seeking) && (!model.staleStatus || kept)
            // One time label throughout: alone it sits in the middle, and when the length comes it moves to its place under
            // the bar's start as the bar fades in, rather than one fading out as another fades in, two "0:23"s at once (r33).
            VStack(spacing: 0) {
                Group {
                    if scrubbable {
                        ScrubBar(value: known && duration > 0 ? shown : nil, total: duration, enabled: canSeek, knob: canSeek || kept, busy: seeking,
                                 confirmed: ahead && duration > 0 ? confirmed(at: ctx.date) : nil,
                                 scrub: $scrub, tickEvery: 10000, label: clock) { seek(to: $0) }
                            .opacity(locked ? 0.4 : 1).allowsHitTesting(!locked && bar)
                    } else {
                        // The same 28 pt band and the same 6 pt track either way, the track centred in it, and the times
                        // tucked up to 6 pt under the track itself rather than under the finger's room.
                        ProgressTrack(fraction: known && duration > 0 ? shown / duration : nil).frame(height: 28)
                    }
                }
                .opacity(bar ? 1 : 0)
                ZStack {
                    HStack {
                        Spacer()
                        if let said = seeking ? "Moving there on the TV…" : note { WordsInTurn(text: said, alignment: .center) { Text($0).foregroundStyle(TVLook.accent) } }
                        Spacer()
                        Text("-" + clock(duration - shown)).opacity(known && duration > 0 ? (locked ? 0.4 : 1) : 0)
                    }
                    // Where the bar will be while nothing is known yet but the length is (opening on the kept reading), so
                    // the time fades in where it stays rather than sliding down into place as it comes.
                    let placed = bar || (!known && duration > 0)
                    Text(clock(shown))
                        .scaleEffect(placed ? 1 : 1.25, anchor: placed || alone == .leading ? .leading : .center)
                        .frame(maxWidth: .infinity, alignment: placed || alone == .leading ? .leading : .center)
                        // Alone, level with the middle of the bar's place.
                        .offset(y: placed ? 0 : -14)
                        .opacity(known ? (locked ? 0.4 : 1) : 0)
                }
                .font(.caption.monospacedDigit().weight(.medium)).foregroundStyle(.secondary)
                .padding(.top, -5)
            }
            .animation(.snappy(duration: 0.25), value: seeker.pending)
            .animation(.spring(response: 0.5, dampingFraction: 0.88), value: locked)
        }
        // Opening, the bar and times come in with the first reading on the turn's curve, with the picture and the words, even
        // in that reading's quiet (evenQuiet): they cut in at full in one frame on every cold open (gate A on r14, A:
        // cold-open-folded 7.503 -> 7.567 s, cold-open-upright 11.733 -> 11.817 s).
        .settledAnimation(PictureTurn.curve, value: model.staleStatus, evenQuiet: true)
        .settledAnimation(.spring(response: 0.45, dampingFraction: 0.9), value: duration > 0 && !model.staleStatus)
        // The build's shot of a drag along the bar, its bubble up ("-pose scrub"): held at 40 %, never let go.
        // Waits for the film's length (the real bridge's comes about 20 s in) rather than for the TV to allow seeking, which
        // the mock never said, so it was never shown (r18).
        .task(id: scrubbable && duration > 0) { if UserDefaults.standard.string(forKey: "pose") == "scrub", scrubbable, duration > 0, scrub == nil { try? await Task.sleep(nanoseconds: 1_500_000_000); scrub = duration * 0.4 } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Position")
        .accessibilityValue(!live ? "" : duration > 0 ? "\(clock(position(at: Date()))) of \(clock(duration))" : clock(position(at: Date())))
        .accessibilityAdjustableAction { dir in
            guard canSeek else { return }
            seek(to: position(at: Date()) + (dir == .increment ? 30000 : -30000))
        }
    }
}

// Behind every page: what's on the TV, heavily blurred, washed with the colour of wherever you are. An app brings its own
// colour, a picked film or album brings its cover's, and with nothing picked the colour comes from what's playing.
struct Ambience: View {
    @Environment(TVModel.self) var model
    // One picture and colour for every page at once, so a page shows the current one the moment it appears, never
    // whatever it showed last time.
    private var store: AmbienceStore { AmbienceStore.shared }
    @State private var appeared = false
    @Environment(\.tabInFront) private var front
    @Environment(\.self) private var environment
    // A page pushed on a tab, under the lip: its wall is the screen's, from the screen's top (WholeScreenWall).
    var underLip = false
    var tint: Color { model.mood ?? store.band ?? Color(hex: 0x4A1A5C) }
    var body: some View {
        ZStack {
            Color.black
            // The last picture, whole, under the one fading in: two half-faded pictures over black dipped the wall towards
            // black midway through every change (gate A on r9, A: the wall went near-black between two colours). Each picture
            // is laid on its own black, so either one alone covers the wall, and the crossfade is old to new with nothing
            // darker between.
            // Swapped at once, never on the turn's curve: it is the picture already on the wall, and an animated update eased
            // its own change (the picture before that one to this one) as a crossfade, so a turn opened on the picture before
            // the last. Episode to film, the song's navy wall came back under the unchanged episode for 120-290 ms, then
            // Heat's brown: three walls in one turn (gate A on r27, N1: cycle folded 42.643 s, bottom (11,13,23), the song's
            // own (11,13,24), against the episode's (28,18,8) and Heat's (22,17,14); upright 41.50, flat 32.14, sideways 22.58).
            if let under = store.under { layer(under).transaction { $0.animation = nil }.transition(.identity) }
            if let small = store.image {
                layer(small)
                    // A picture cleared (nothing on any more) fades out where it is, in the clearing's own transaction, on the
                    // turn's curve: its removal transition didn't run (r15 remote-cycle-folded 13.46 -> 14.083 s), and a copy
                    // laid over it to fade by itself from its own appearance went in one frame, the wall at its end while the
                    // picture was a quarter turned (gate A on r22, A: sideways 11.677 s).
                    .modifier(TurnOpacity(p: store.faded ? 0 : 1))
                    // A new picture crossfades over the last, in place. Going, it goes at once: the last one is whole under it
                    // (under) when another comes.
                    .id(store.shownID)
                    .transition(.asymmetric(insertion: .modifier(active: TurnOpacity(p: 0), identity: TurnOpacity(p: 1)), removal: .identity))
            }
            // Only the colour eases, and only the colour: an animation on the whole backdrop would grow it from a corner
            // as a page lays out. On the picture's own curve.
            // On the picture's own gate (SettledAnimation, evenQuiet), as the picture, its words and the keys are: gated on
            // the wall's own appearance instead, it ran on another clock from the picture's (gate A on r26, A3 folded:
            // kept-old-film 11.060 s, the wall 72 % and the keys 54 % with the picture at 9 %).
            // The colour brought under the words' ceiling by its own brightness (Soft): a light cover's colour, or Mint's own
            // green, washed the wall so light that the grey second lines over it stood at 2 to 3 to 1 (r37).
            WallTint(c: Self.calm(tint.resolve(in: environment)))
                .settledAnimation(PictureTurn.curve, value: tint, evenQuiet: true)
        }
        // One wall for the whole screen, whichever part of it this page covers (WholeScreenWall).
        .modifier(WholeScreenWall(on: underLip))
        // The picture's fade in and its clearing on the picture's curve, set by the wall itself rather than by a withAnimation
        // in the store: the reading lands as one update, and the wall's parts start with the picture's (gate A on r25, A3).
        // Not held back in a first reading's quiet (evenQuiet), which the picture and the keys aren't either; the same gate as
        // theirs (above).
        .settledAnimation(PictureTurn.curve, value: store.shownID, evenQuiet: true)
        .settledAnimation(PictureTurn.curve, value: store.faded, evenQuiet: true)
        // For the build's films: what the wall shows, logged in the update that draws it, beside the picture's and the keys';
        // and what it shows on the first frame, so a cold open's wall is in the log beside "picture first" (gate A on r26, A4).
        .onChange(of: WallDrawn.key(store, model.mood), initial: true) { _, k in if front { WallDrawn.note(k) } }
        .allowsHitTesting(false)
        // Arriving on a page it's simply there, as it was: nothing eases in as the page appears.
        .transaction { if !appeared { $0.animation = nil } }
        .onAppear { Task { appeared = true } }
        .onDisappear { appeared = false }
        // A tab left is kept under the rail, not taken down: arriving back, it's simply there, as on a first appearance.
        .onChange(of: front) { _, f in if !f { appeared = false } else { Task { appeared = true } } }
    }
}
// The wall laid out over the whole screen from the screen's top, and only the part behind this page shown. A pushed page
// has a wall of its own (so the page it slides over never shows through it), and it begins under the lip: laid out in that
// smaller room, its colours ran from the lip's foot while the tab's own wall behind the lip ran from the screen's top, a
// band of another shade behind the lip that ended in a hard line (r37, open flat, six pages; Richard, 11-03: "block of
// differently layered translucent background in the top right").
// Only on those pages (Ambience.underLip), and only by the lip's own room: anything further down is a page on its way
// somewhere, and is left as it is laid out.
private struct WholeScreenWall: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on {
            GeometryReader { g in
                let y = g.frame(in: .global).minY, up = y > 0 && y <= 220 ? y : 0
                content.frame(width: g.size.width, height: g.size.height + up).offset(y: -up)
            }
            .clipped()
            .ignoresSafeArea()
        } else {
            content.ignoresSafeArea()
        }
    }
}
extension Ambience {
    static func calm(_ c: Color.Resolved) -> Color.Resolved {
        let k = Float(Soft.factor(Double(c.red), Double(c.green), Double(c.blue), cap: Soft.wash))
        guard k < 1 else { return c }
        return Color.Resolved(colorSpace: .sRGB, red: c.red * k, green: c.green * k, blue: c.blue * k, opacity: c.opacity)
    }
}
// The wall's parts move by values worked out frame by frame with everything else on a turn (the picture's SwapIn, the
// words, the transport), never as animations the render server runs by itself: under a main thread stuck for a second, the
// wall's colour and fade ran on to their end while the picture, its words and the transport stood at their start, a frame of
// the home wall under the song's cover and keys (r19 remote-cycle folded 10.852 s; gate B on r18, B3: upright 12.865 s).
// Moved together, a stall holds every part at the same point of the turn and they go on together after it.
struct TurnOpacity: ViewModifier, Animatable {
    var p: Double
    var animatableData: Double { get { p } set { p = newValue } }
    func body(content: Content) -> some View { content.opacity(min(1, max(0, p))) }
}
// One line per change of the transport's keys, however many pages draw them.
@MainActor enum KeysDrawn {
    private static var last = ""
    static func note(_ k: String) {
        guard k != last else { return }
        last = k
        PicLog.note("keys drawn " + k)
    }
}
// One line per change of what the wall shows, however many pages draw it.
@MainActor enum WallDrawn {
    private static var last = ""
    static func key(_ s: AmbienceStore, _ mood: Color?) -> String {
        (s.key.flatMap { URL(string: $0)?.lastPathComponent } ?? "none") + (s.faded ? " faded" : "") + (s.band == nil && mood == nil ? " plain" : "")
    }
    static func note(_ k: String) {
        guard k != last else { return }
        last = k
        PicLog.note("wall drawn " + k)
    }
}
private struct WallTint: View, Animatable {
    var c: Color.Resolved
    // Moved through the sRGB components as drawn, as the pictures' crossfades blend: Color.Resolved's own animatableData
    // moves through linear light, which from a bright colour to a dark one holds the bright side through most of the turn,
    // so the wall read a frame or more behind the picture on episode to film, the orange still to Heat's brown (gate A on
    // r24, note: folded 40.858 s, picture about 98 %, wall about 60 %; r22 47.68 s, 40 % against 20-30 %).
    var animatableData: Color.Resolved.Drawn { get { c.drawn } set { c.drawn = newValue } }
    var body: some View {
        let tint = Color(c)
        LinearGradient(colors: [tint.opacity(0.8), tint.opacity(0.45), .black.opacity(0.75)], startPoint: .topLeading, endPoint: .bottom)
    }
}
extension Color.Resolved {
    typealias Drawn = AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>>
    // Its components as drawn (sRGB), for a colour moved frame by frame through what the pictures' crossfades blend (the
    // wall's tint, the keys' glass).
    var drawn: Drawn {
        get { AnimatablePair(AnimatablePair(Double(red), Double(green)), AnimatablePair(Double(blue), Double(opacity))) }
        set {
            self = Color.Resolved(colorSpace: .sRGB, red: Float(newValue.first.first), green: Float(newValue.first.second),
                                  blue: Float(newValue.second.first), opacity: Float(newValue.second.second))
        }
    }
}
extension Ambience {
    func layer(_ i: TVImage) -> some View {
        Color.black
            .overlay { Image(tv: i).resizable().interpolation(.high).scaledToFill().opacity(0.55) }
            .clipped()
    }
}
// The picture behind every page, held once for the whole app. It changes only when a new one is ready, never to
// nothing while something is on (clearNow, with nothing on the TV, goes to the app's own colour), so coming back to a tab shows exactly what's behind every other tab right now.
// Observed as the model is (Observation, not ObservableObject): its changes on a turn land in the same update as the
// reading's own, the picture's, the words' and the keys'. Published through ObservableObject, the wall turned an update
// apart from them: ahead of the picture on the first reading, when the model's update ran late (kept-old-song-upright r23
// 14.213 s, the wall half turned and the picture, words and keys untouched), and a frame behind it in session (gate A on
// r22, episode to film).
@MainActor @Observable
final class AmbienceStore {
    static let shared = AmbienceStore()
    private(set) var image: TVImage?
    private(set) var band: Color?
    private(set) var key: String?
    // The picture before this one, drawn whole under it while it fades in.
    private(set) var under: TVImage?
    // The picture cleared (nothing on), faded out where it is until the next one takes its place; and which picture is
    // shown, for its fade in.
    private(set) var faded = false
    private(set) var shownID = 0
    // The last few, so going back to something played lately needs no fetching.
    @ObservationIgnored private var recent: [(art: String, image: TVImage, band: Color?)] = []
    @ObservationIgnored private var wanted: String?
    // The last background, kept for the next launch, so the first frame is already the right colour rather than a
    // stand-in that changes a second later (r17: blue-grey, then brown).
    private static let keptFile = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("ambience.png")
    init() {
        #if canImport(UIKit)
        // Only a tiny copy is a wall: one kept whole by an older build is left alone, and the first reading brings its own.
        if let d = try? Data(contentsOf: Self.keptFile), let i = UIImage(data: d), i.size.width * i.scale <= 64 {
            // Under the words' ceiling, as every wall is made now: one kept by an older build was not.
            image = ImageStore.calmed(i, weight: Soft.wallOpacity, cap: Soft.wall, blur: 0)
            key = UserDefaults.standard.string(forKey: "ambienceArt")
            if let c = UserDefaults.standard.array(forKey: "ambienceBand") as? [Double], c.count == 3 { band = Color(red: c[0], green: c[1], blue: c[2]) }
        }
        #endif
    }
    private func keep(_ art: String, _ image: TVImage, _ band: Color?) {
        #if canImport(UIKit)
        UserDefaults.standard.set(art, forKey: "ambienceArt")
        if let band { let c = UIColor(band).cgColor.components ?? []; if c.count >= 3 { UserDefaults.standard.set(Array(c.prefix(3)).map(Double.init), forKey: "ambienceBand") } }
        let file = Self.keptFile
        Task.detached(priority: .utility) { if let d = image.pngData() { try? d.write(to: file, options: .atomic) } }
        #endif
    }
    // Opening: the wall kept from last time is the kept reading's own, as the Remote's picture is (gate A on r22, A): a wall
    // written for another reading than the one kept beside it gave way to the first reading's by a turn of its own. Its
    // picture is in memory by then, decoded before the first frame with its tiny copies (TVModel.init); nothing on, the
    // app's own colour.
    func adoptKept(_ art: String?, nothingOn: Bool) {
        guard art != key else { return }
        guard let art else {
            if nothingOn { image = nil; band = nil; key = nil }
            return
        }
        guard let u = URL(string: art), let small = ImageStore.shared.small(u, 6) else { return }
        image = small; key = art; band = ImageStore.shared.cachedBand(u) ?? Self.average(small) ?? band
    }
    private static func average(_ i: TVImage) -> Color? {
        #if canImport(UIKit)
        guard let cg = i.cgImage else { return nil }
        var px = [UInt8](repeating: 0, count: 8 * 8 * 4)
        guard let c = CGContext(data: &px, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.draw(cg, in: CGRect(x: 0, y: 0, width: 8, height: 8))
        var r = 0.0, g = 0.0, b = 0.0
        for k in stride(from: 0, to: px.count, by: 4) { r += Double(px[k]); g += Double(px[k + 1]); b += Double(px[k + 2]) }
        // As ImageStore.band works it out, so the first reading's own wall is the same colour.
        return ImageStore.bandColor((r / 64 / 255, g / 64 / 255, b / 64 / 255))
        #else
        return nil
        #endif
    }
    // Whether this picture's wall is in hand, to be shown in the frame it's asked for: kept, or its picture ready with its
    // tiny copies (the wall is the picture's 6 px copy, its colour worked out from that in the same frame). Waiting for the
    // colour's own off-thread pass held the wall back from a reading whose picture was in hand (gate A on r26, A5).
    func ready(_ art: String) -> Bool { art == key || recent.contains { $0.art == art } || fromPicture(art) != nil }
    private func fromPicture(_ art: String) -> (art: String, image: TVImage, band: Color?)? {
        guard let u = URL(string: art), ImageStore.shared.ready(u), let small = ImageStore.shared.small(u, 6) else { return nil }
        return (art, small, ImageStore.shared.cachedBand(u) ?? Self.average(small))
    }
    // Made ready without being shown: the model's turn waits on this, then shows it with the picture (showNow).
    func prepare(_ art: String) async {
        guard !ready(art), let u = URL(string: art) else { return }
        await ImageStore.shared.prepare(u)
        guard let small = ImageStore.shared.small(u, 6) else { return }
        let band = await ImageStore.shared.band(u)
        guard !ready(art) else { return }
        recent.insert((art, small, band), at: 0)
        if recent.count > 8 { recent.removeLast() }
    }
    // Nothing on: no picture, the app's own colour, faded on the picture's curve.
    func clearNow() {
        guard (image != nil && !faded) || band != nil else { return }
        PicLog.note("wall cleared")
        wanted = nil
        // No withAnimation here (nor in commit): called from a reading's update, it made SwiftUI apply that update in two
        // (gate A on r25, A3). The wall moves these on the picture's curve by itself (Ambience).
        // The picture stays where it is, faded out, until another takes its place (commit): nothing lets go of it by the
        // clock. Dropped 0.6 s on by a timer, it was cut out whole whenever the main thread was held that long as the
        // reading landed (the keyboard's warm-up, 0.84 s, begun 140 ms after it): the timer ran out before the fade's first
        // frame was drawn, so that frame had the wall at its end and the keys over it darker, while the picture, its words
        // and the keys' own colour were only starting (gate A on r32, H2: kept-old-film-folded 10.298 s, wall 76 %, keys
        // 60 %, picture 3 %; log "wall drawn none plain" 6.479 inside "main turn 1150 ms" 6.497; r26 A3 and r31 the same
        // frame). Upright the warm-up had run before the reading, so the timer fell after the fade and nothing showed.
        under = nil; faded = image != nil; band = nil; key = nil
        // Nor kept for the next launch: it opens on the plain wall it closed on.
        #if canImport(UIKit)
        UserDefaults.standard.removeObject(forKey: "ambienceArt"); UserDefaults.standard.removeObject(forKey: "ambienceBand")
        let file = Self.keptFile
        Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: file) }
        #endif
    }
    // Shown at once, in the caller's frame, if it is in hand; false otherwise (show then fetches it).
    @discardableResult func showNow(_ art: String?) -> Bool {
        guard let art else { return false }
        if art == key { return true }
        let entry: (art: String, image: TVImage, band: Color?)
        if let i = recent.firstIndex(where: { $0.art == art }) { entry = recent.remove(at: i) }
        // Its picture in hand (the Remote's picture is drawn from it in this same update): the wall from it, now.
        else if let e = fromPicture(art) { entry = e }
        else { return false }
        recent.insert(entry, at: 0)
        if recent.count > 8 { recent.removeLast() }
        commit(entry)
        return true
    }
    private func commit(_ entry: (art: String, image: TVImage, band: Color?)) {
        PicLog.note("wall " + (URL(string: entry.art)?.lastPathComponent ?? entry.art))
        wanted = entry.art
        under = faded ? nil : image; image = entry.image; shownID += 1; faded = false; band = entry.band; key = entry.art
        keep(entry.art, entry.image, entry.band)
    }
    func show(_ art: String?) async {
        guard let art, art != key else { return }
        wanted = art
        let hit = recent.firstIndex { $0.art == art }.map { recent.remove(at: $0) }
        var entry = hit ?? fromPicture(art)
        if entry == nil {
            guard let u = URL(string: art) else { return }
            // Shrunk to a few pixels and stretched back: a heavy blur that costs nothing while scrolling. Made off the main
            // thread with the picture itself, or here for one read back from the phone's own disk, which comes without its
            // tiny copies: that one was put up whole, the cover's own windows as sharp blocks behind the pad and its moon as
            // a sliver beside the picture (the pick films, folded and flat).
            await ImageStore.shared.prepare(u)
            guard let small = ImageStore.shared.small(u, 6) else { return }
            entry = (art, small, await ImageStore.shared.band(u))
        }
        guard let entry else { return }
        recent.insert(entry, at: 0)
        if recent.count > 8 { recent.removeLast() }
        // A newer one asked for meanwhile wins.
        guard wanted == art, art != key else { return }
        commit(entry)
    }
}

// Under a show's or stream's page laid over everything, each page steps out of sight and its bar goes, so nothing of it (a
// search pill, chips, a second back) shows beside it. Per page, pushed ones included, never the whole stack: dimming the
// stack took the tab rail with it (r20).
struct UnderFlick: ViewModifier {
    @Environment(TVModel.self) private var model
    // A page pushed over a tab that draws its own large heading: the system's bar stays, for its Back (the Duo's own,
    // 2026-11-08), but carries no title, so the heading isn't printed twice.
    var barHidden = false
    // The Remote's page: drawn, not hidden, while it's built unseen ahead of the first pick (remoteWarming), so its text and
    // pictures are drawn then rather than at the pick.
    var warms = false
    func body(content: Content) -> some View {
        // Not once a pick is on its way to the Remote (flickHandoff): the Remote's tab is up under the flick's page then,
        // and must be drawn there for the picture to land on, while the page's own rail stays beside it.
        let covered = ((model.flickChoosing && model.flickArrived && !model.flickHandoff) || model.flickCovering) && !(warms && model.remoteWarming)
        content
            // Held at its size and safe area while the edge swipe moves it (Shared/Duo.swift HoldsWhileMoving), so a page
            // swiped off, and the one coming back under it, slide whole instead of re-flowing their text as they go
            // (Richard, 2026-11-24: "the elements with text compress in a stupid manner").
            .holdsWhileMoving(warms ? "remote" : barHidden ? "pushed" : "tab")
            .opacity(covered ? 0 : 1)
            // Faded out under a flick's page, it takes no touches either: invisible, it still caught them (opacity alone
            // leaves a view hit-testable).
            .allowsHitTesting(!covered)
            // Black under the side bar too while covered: the strip beside a show's or stream's page showed whatever lay
            // under the faded page, a brown (28,16,10) against the page's near-black (8,5,4) edge, a band (r30).
            .overlay { Color.black.ignoresSafeArea().opacity(covered ? 1 : 0).allowsHitTesting(false) }
            // Covered as the flick's page fades up over it (flickArrived, set with the fade once the page is drawn), slowly
            // at first so the flick is mostly up before the page darkens; uncovered at once.
            .animation(covered ? .easeIn(duration: 0.22) : .easeOut(duration: 0.15), value: covered)
            .modifier(Untitled(on: barHidden))
            #if os(iOS)
            .toolbarVisibility(barHidden ? .visible : .automatic, for: .navigationBar)
            #endif
    }
}
// The black over a whole tab's stack, art included, while a flick's page covers it (the same rule as UnderFlick).
struct UnderFlickGround: ViewModifier {
    @Environment(TVModel.self) private var model
    var warms = false
    func body(content: Content) -> some View {
        let covered = ((model.flickChoosing && model.flickArrived && !model.flickHandoff) || model.flickCovering) && !(warms && model.remoteWarming)
        content
            .overlay { Color.black.ignoresSafeArea().opacity(covered ? 1 : 0).allowsHitTesting(false) }
            .animation(covered ? .easeIn(duration: 0.22) : .easeOut(duration: 0.15), value: covered)
    }
}
// No title drawn in the bar for a page that draws its own heading. The page's own name still reaches the system, for
// Back and the long press on Back (the history menu).
private struct Untitled: ViewModifier {
    let on: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if on { content.toolbar(removing: .title).navigationBarTitleDisplayMode(.inline) } else { content }
    }
}
extension View { func underFlick(barHidden: Bool = false, warms: Bool = false) -> some View { modifier(UnderFlick(barHidden: barHidden, warms: warms)) } }

// On each search or send box: while it has the keyboard, it's the one `typingIn` names, and the tab bar is away.
private struct HidesTabBarWhileTyping: ViewModifier {
    @Environment(TVModel.self) private var model
    let focused: Bool
    let id: String
    func body(content: Content) -> some View {
        content
            .onChange(of: focused, initial: true) { _, on in
                if on { if model.typingIn != id { withAnimation(.easeOut(duration: 0.25)) { model.typingIn = id } } }
                else if model.typingIn == id { withAnimation(.easeOut(duration: 0.25)) { model.typingIn = nil } }
            }
            .onDisappear { if model.typingIn == id { model.typingIn = nil } }
    }
}
extension View {
    func hidesTabBar(while focused: Bool, _ id: String) -> some View { modifier(HidesTabBarWhileTyping(focused: focused, id: id)) }
}

// Open in portrait the tabs are a bar along the foot, and the page ran on through its glass (r24: "Recently played"
// read through it). The page fades out over 18 pt above the bar and is clear behind it. The inset is measured on the
// page itself; read inside a view that ignores the safe area it was always 0, and the fade did nothing (the Chumby's).
// Only where the foot inset is a tab bar's, not just the home indicator's.
// Never the keyboard's inset: counted, it faded out everything above the keyboard, and the Remote's keys were cut to half
// circles while typing folded (d7c64e6 tv-type; Richard, 2026-11-07: "the keys cut to half circles"). Measured on a layer
// that ignores the keyboard, so only a tab bar's foot counts.
// While a keyboard is up there's no fade at all: the tab bar is behind it, and folded a foot read with the keyboard in it
// faded the Remote's keys under its type bar to slivers again (gate 2026-11-29).
struct TabBarFade: ViewModifier {
    // Off for a page that never scrolls under the bar.
    var on = true
    @State private var foot: CGFloat = 0
    @State private var keyboardUp = false
    func body(content: Content) -> some View {
        content
            .background {
                Color.clear.ignoresSafeArea(.keyboard)
                    .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { foot = $0; TypingLog.note("fade foot \(Int($0))") }
            }
            #if os(iOS)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
            #endif
            .mask {
                if on && foot > 40 && !keyboardUp {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 18)
                        Color.clear.frame(height: foot)
                    }
                    .ignoresSafeArea()
                } else {
                    Color.black.ignoresSafeArea()
                }
            }
    }
}

// The build's typing check ("-typeLog YES"): where the typing page put things and where the keyboard is, in the system
// log (category "typing"), so a shot that looks wrong is read, not guessed. Nothing is written otherwise.
enum TypingLog {
    static let on = UserDefaults.standard.bool(forKey: "typeLog")
    #if os(iOS)
    private static let log = Logger(subsystem: "local.macpro.TV", category: "typing")
    #endif
    static func note(_ s: @autoclosure () -> String) {
        #if os(iOS)
        guard on else { return }
        let line = s()
        log.notice("\(line, privacy: .public)")
        #endif
    }
}

// The build's shots of pages under a tab ("-pose browse", "-pose stremiorow"), opened on the tab's own stack as a finger
// would: browse is Mint's page through the Remote's All apps, stremiorow Watch's first shelf as its list. Once a launch.
@MainActor enum ShotPages {
    private static var done = false
    static func open(tab: Int, model: TVModel, push: (any Hashable) -> Void) async {
        guard !done, let pose = UserDefaults.standard.string(forKey: "pose") else { return }
        switch (pose, tab) {
        case ("browse", 0):
            done = true
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            push(AppsRoute.all)
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            model.browsing = .mint
        case ("stremiorow", 3):
            done = true
            await BrowseStore.shared(.stremio).load()
            for _ in 0..<40 {
                if let r = BrowseStore.shared(.stremio).rows.first(where: { !$0.items.isEmpty }) { push(RowRoute.media(r, .stremio)); return }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        default: break
        }
    }
}

// The keys beside the Remote's name. Out of reach, the ones that would send something wait dimmed in their places, as the
// pad and transport do (12-16 reviews: speaker, apps and power stayed lit over "Can't reach the TV").
struct RemoteHeaderKeys: View {
    @Environment(TVModel.self) private var model
    var body: some View {
        let away = TVModel.tvOut(model)
        HStack(spacing: 10) {
            EpisodesKey()
            Group { SpeakerKey(); RemoteAppsKey(); RemotePowerKey() }.sleepDim(away)
        }
        // Asked from here too: in the system's top bar (open upright) the key's own ask didn't come back in time (r2: a gap).
        .task { await SpeakerStore.shared.loadIfDue() }
    }
}
// Power beside the Remote's name, as the speaker key is: the pad's corners keep Back, Home, the keyboard and Menu (Richard,
// 2026-11-29: a much bigger pad), in every posture.
struct RemotePowerKey: View {
    @Environment(TVModel.self) private var model
    @Environment(\.paneLayout) private var panes
    var body: some View {
        let ask = model.powerAsk
        let label: String = {
            if let ask {
                switch ask.want {
                case .off: return "Turning the TV off"
                case .on: return "Waking the TV"
                case .here: return "Switching to Google TV"
                case nil: return "Power, asking the TV"
                }
            }
            switch model.status.map(TVModel.powerWant) {
            case .on: return "Wake the TV"
            case .here: return "Switch to Google TV"
            default: return "Put the TV to sleep"
            }
        }()
        Button { model.pressPower() } label: {
            Image(systemName: "power").font(.system(size: 17, weight: .semibold)).foregroundStyle(ask == nil ? .white : TVLook.accent)
                .frame(width: 44, height: 44).background(.white.opacity(0.12), in: Circle()).contentShape(Circle())
                // The light round it from the press until the TV agrees, as round the pad's Wake key. Inside its edge: the
                // system's top bar cuts what runs past an item.
                .overlay { if ask != nil { LoadingRing(radius: 20).padding(2).transition(.opacity) } }
                .animation(.easeOut(duration: 0.15), value: ask == nil)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// Every app on the TV, beside the Remote's name where the Remote is one column (folded, open upright): the row of apps
// there went to the pad (Richard, 2026-11-29). Beside the pad (folded sideways, open flat) the tiles are still on the page.
struct RemoteAppsKey: View {
    @Environment(TVModel.self) private var model
    @Environment(\.pagePush) private var pagePush
    @Environment(\.paneLayout) private var panes
    @Environment(\.verticalSizeClass) private var vSize
    var body: some View {
        if !panes && vSize != .compact {
            Button { model.tick(); pagePush.push(AppsRoute.all) } label: {
                Image(systemName: "square.grid.2x2").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 44, height: 44).background(.white.opacity(0.12), in: Circle()).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("All apps")
        }
    }
}

// The keyboard loaded once, out of sight, when the Remote first shows: a launch's first keyboard took 1 to 2.7 s to come
// (gate on c5b8a1a), later ones 0.2 to 0.6 s. A field off screen takes and gives back the keyboard in one turn of the run
// loop, so nothing is drawn; its notices are ignored while `warming`.
@MainActor enum KeyboardWarm {
    static var done = false
    static var warming = false
    // Once the Remote's first frames are drawn (it blocked them for 0.25-1.1 s at the tab's appearance), and again a
    // little later if there is no key window yet (open upright the first keyboard of a launch still took 2.2 s, gate on
    // 3ddc7a8).
    // 1.2 s on, not 0.6: the warm holds the app for 0.9-1.9 s on CI, and at 0.6 s it froze the open Remote's first picture
    // as an empty box (round 3, HOLD 6).
    // And never over a change of what's on: it holds the main thread for 0.8 to 1.9 s, and 1.2 s after the tab showed is
    // about when the TV's first reading lands. Folded it began 140 ms after that reading and froze the turn before its
    // first frame (gate A on r32, H2: kept-old-film-folded, "main stuck 842 ms", the stall's stacks all the keyboard's).
    // `quiet` (the Remote's: the first reading is in and no turn is held) and half a second of a still screen are waited
    // for, 8 s at most, so a TV that never answers still gets its keyboard loaded.
    static func warmSoon(tries: Int = 8, quiet: @escaping @MainActor () -> Bool = { true }) {
        guard !done else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            guard !done, !RemoteField.shared.allowFocus else { return }
            #if os(iOS)
            if UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first == nil {
                if tries > 0 { warmSoon(tries: tries - 1, quiet: quiet) }
                return
            }
            #endif
            Task { @MainActor in
                let began = Date()
                while Date().timeIntervalSince(began) < 8, !(quiet() && Stillness.stillFor > 0.5) {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    // He has asked for the keyboard meanwhile: it loads as it comes, and warming now would take it from him.
                    #if os(iOS)
                    if done || RemoteField.shared.allowFocus { return }
                    #endif
                }
                #if os(iOS)
                guard !done, !RemoteField.shared.allowFocus else { return }
                #endif
                warm()
            }
        }
    }
    static func warm() {
        #if os(iOS)
        guard !done, let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
        done = true; warming = true
        let start = Date()
        // The Remote's own kind of field (dark keyboard, its traits, its keys row), so the ask loads nothing new: a plain
        // field warmed the default keyboard, and open upright the TV's first ask still took 1.08 s (round 3, HOLD 4).
        let f = RemoteField(frame: CGRect(x: -400, y: -400, width: 10, height: 10))
        f.warmer = true
        f.alpha = 0
        w.addSubview(f)
        f.becomeFirstResponder()
        f.resignFirstResponder()
        f.warmer = false
        f.removeFromSuperview()
        TypingLog.note("keyboard warmed in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
        Task { try? await Task.sleep(nanoseconds: 400_000_000); warming = false }
        #endif
    }
}

#if os(iOS)
// The build's motion check (TypingLog only): for 1.6 s after typing comes or goes, every display frame, where this spot is
// drawn on screen and which views above it are in mid-move (their drawn place apart from their laid-out one).
struct MotionProbe: UIViewRepresentable {
    let token: Int
    func makeUIView(context: Context) -> ProbeView { ProbeView() }
    func updateUIView(_ v: ProbeView, context: Context) { if v.token != token { v.token = token; v.watch() } }
    final class ProbeView: UIView {
        var token = -1
        private var link: CADisplayLink?
        private var until = Date.distantPast
        private var start = Date()
        func watch() {
            until = Date().addingTimeInterval(1.6); start = Date()
            if link == nil { let l = CADisplayLink(target: self, selector: #selector(tick)); l.add(to: .main, forMode: .common); link = l }
        }
        @objc private func tick() {
            if Date() > until { link?.invalidate(); link = nil; return }
            var moving: [String] = []
            var drawnY: CGFloat = 0
            var v: UIView? = self
            while let cur = v {
                let m = cur.layer, p = m.presentation() ?? m
                drawnY += p.frame.minY - p.bounds.minY
                let dy = p.position.y - m.position.y, db = p.bounds.minY - m.bounds.minY
                if abs(dy) > 0.5 || abs(db) > 0.5 { moving.append("\(type(of: cur))\(abs(dy) > 0.5 ? " dy=\(Int(dy))" : "")\(abs(db) > 0.5 ? " db=\(Int(db))" : "")") }
                v = cur.superview
            }
            let laidY = convert(CGPoint.zero, to: nil).y
            TypingLog.note("tick \(Int(Date().timeIntervalSince(start) * 1000)) laid=\(Int(laidY)) drawn=\(Int(drawnY)) \(moving.joined(separator: ","))")
        }
    }
}
#endif

// A skipped song's name, dimmed from the press until the TV names the next one (TVModel.skipping).
private struct SkipDim: ViewModifier {
    @Environment(TVModel.self) private var model
    let on: Bool
    func body(content: Content) -> some View {
        let dim = on && model.skipping != nil
        content.modifier(TurnOpacity(p: dim ? 0.4 : 1)).animation(.easeOut(duration: dim ? 0.12 : 0.25), value: dim)
    }
}
extension View { func skipDim(_ on: Bool = true) -> some View { modifier(SkipDim(on: on)) } }

// The build's presses ("-press next@9,power@14"): each calls exactly what its key calls, that many seconds after launch.
// Never on his phone: only with the argument.
@MainActor enum PressPose {
    private static var run = false
    // What the system's Back does, asked of the navigation stack that is on screen.
    static func back() -> Bool {
        #if canImport(UIKit)
        func find(_ v: UIViewController?) -> UINavigationController? {
            guard let v else { return nil }
            for c in v.children.reversed() { if let n = find(c) { return n } }
            if let n = v as? UINavigationController, n.viewControllers.count > 1, n.viewIfLoaded?.window != nil { return n }
            return nil
        }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard let n = windows.lazy.compactMap({ find($0.rootViewController) }).first else { return false }
        n.popViewController(animated: true)
        return true
        #else
        return false
        #endif
    }
    static func start(_ model: TVModel) {
        guard !run, let line = UserDefaults.standard.string(forKey: "press") else { return }
        run = true
        for step in line.split(separator: ",") {
            let p = step.split(separator: "@")
            guard p.count == 2, let at = Double(p[1]) else { continue }
            let what = String(p[0])
            Task {
                // "-pressFrom reading": counted from the app's first reading of this launch, not from the launch, so a
                // slow launch can't leave the press outside its film (gate A on r32: queue-add and note-page upright
                // never pressed). The films that need a press before that reading keep the launch's clock.
                if UserDefaults.standard.string(forKey: "pressFrom") == "reading" {
                    for _ in 0..<400 where model.staleStatus || model.status == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
                }
                try? await Task.sleep(nanoseconds: UInt64(at * 1_000_000_000))
                PicLog.note("press \(what)")
                switch what {
                case "next", "previous": model.key(what)
                case "power": model.pressPower()
                case "switch": model.pressPower(.here)
                case "startover": StremioBack.press(model)
                case "settings": model.tab = 9
                case "play": model.togglePlay(shown: model.shownPlaying(model.videoIsCurrent ? model.status?.session?.playing : model.nowMusic.flatMap(model.songPlaying)))
                case "shuffle": QueueStore.shared.setShuffle(!QueueStore.shared.shuffle)
                case "remove": QueueStore.shared.remove(0)
                case "addnext": QueueStore.shared.add(MediaItem(title: "Sample Album", subtitle: "Sample Artist", art: "", id: "sample", kind: "album"), next: true)
                case "setting": NotificationCenter.default.post(name: ManageStore.pressSetting, object: nil)
                // The Remote's next-episode key, and then the system's own Back on the page it opened (warden, 12-23).
                case "nextep": Transport.pressNext(model)
                case "back": PicLog.note(PressPose.back() ? "back: the page popped" : "back: nothing to pop")
                default: break
                }
            }
        }
    }
}

extension View {
    // A transport key with nothing on to control: in its place, dimmed, not pressable, not read out.
    func idleDim(_ idle: Bool) -> some View { opacity(idle ? 0.35 : 1).keysStill(idle).accessibilityHidden(idle) }
    // The same, moved frame by frame with the picture on a turn (TurnOpacity): the transport's keys.
    func turnDim(_ idle: Bool) -> some View { modifier(TurnOpacity(p: idle ? 0.35 : 1)).keysStill(idle).accessibilityHidden(idle) }
}
