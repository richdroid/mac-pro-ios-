import Combine
import Foundation
import SwiftUI

@MainActor
final class LiveStore: ObservableObject {
    @Published var live: LiveStatus? { didSet { display.set(live?.displayOn) } }
    // The display's state alone, published only when it changes: the Display key watches this, so its row isn't worked
    // out again with every reading.
    let display = DisplayState()
}
@MainActor
final class DisplayState: ObservableObject {
    @Published private(set) var on: Bool?
    func set(_ v: Bool?) { if v != on { on = v } }
}

// What the pushed pages show from the status, kept apart from it: Version History its app's entry, a session's page its
// session. Each is set only when it changed, so a page watching these never redraws for a reading (the status itself is
// republished with every one; Version History redrew once a second under live readings, 2.4 % late frames vs 0.2 %).
@MainActor
final class SeedStore: ObservableObject {
    @Published private(set) var seed: Status.SeedStatus?
    func set(_ s: Status.SeedStatus?) { if s != seed { seed = s } }
}
@MainActor
final class SessionStore: ObservableObject {
    @Published private(set) var sessions: [Status.Session] = []
    func set(_ s: [Status.Session]) { if s != sessions { sessions = s } }
}

// The Mac's status, kept apart from the model (gate 3, 2026-11-11). On the model, every landing published to the whole
// app: the root, every tab's frame and the Status page were worked out again on the main thread, a 60 to 180 ms late frame
// each time, and in the first frames of a pull's spring when held readings landed as it ended. Only each tab's frame takes
// it (Screen, and only while its tab is the one in front) and the pages that ask for it.
@MainActor
final class StatusStore: ObservableObject {
    @Published var status: Status?
    // This landing adds or takes away a row: whoever takes it on screen does so in one animated move.
    var moves = false
}

// Whether what's on screen is only the last the Mac sent, and why: kept apart from the model the way the status is (resize
// regate, 2026-11-11). On the model, the "Can't reach the Mac" card arriving redrew the root and every view in the app,
// and froze the phone 1.4 s just as it came. Only the views that say or dim for it watch this.
@MainActor
final class NoticeStore: ObservableObject {
    @Published var problem: String?
    // Why (LinkState): what the card offers with it. Tailscale is only worth opening when it may be the reason.
    var why: LinkState = .away
    @Published var unreadable = false
    @Published var problemPutAway = false
    @Published var needsSignIn = false
}

// When the Mac last answered. Kept apart from the model so the beat on each refresh redraws only the chip that shows it.
@MainActor
final class Pulse: ObservableObject {
    @Published var lastFresh: Date?
    @Published var beats = 0
}

// Which page is open over each tab. Apart from the model, and watched only by the stacks (StackPages): on the model,
// closing a page published to the whole app, so every tab was worked out and laid out again on the main thread before
// the pop could move. That was the wait between Back lighting and the page moving (Richard's recording, 2026-11-10:
// lit at 14.15, moving at 14.285; CI 1b744be: root, the tab's stack and both of Status's panes redrawn inside every pop).
@MainActor
final class NavStore: ObservableObject {
    @Published var history: HistoryMetric?  // kept here, not in a view, so unfolding doesn't close it
    @Published var processes: ProcessSort?
    @Published var sessionScreen: Status.Session?  // a session's own screen, on the Claude tab's stack
    @Published var appHistory: String?  // the package (TV.ipa) whose Version History is open on the Apps tab's stack
    @Published var macPage: MacPage?  // Everything on the Mac, or Restart the Mac, on the Control tab's stack
    @Published var settingsOpen = false  // Settings, behind the gear in every tab's bar
    @Published var settingsTab = 0  // the tab whose stack Settings is pushed on (the one the gear was tapped on)
    // Settings asked for at launch (an old link, widget or saved tab 9): set by the model before the first draw, and held
    // here as navigation state, not by any one view. Every Status stack the layouts build reads it and shows Settings; a
    // stack being taken down as the posture settles never clears it. Only his own act does: Back from Settings (a touch
    // on the screen just before the stack let it go, TouchClock), Status tapped again, or a link to another page
    // (12-21 gates A and B round 2: lifecycle-held, folded and open flat both landed on Status). Round 3: each Status stack
    // starts with Settings already on its path (NavigationStack(path:)), never pushed after it drew: pushed from the root's
    // task it never showed in any posture (CI 6d7ccad tab9, tab9-portrait, tab9-open on Status).
    @Published var settingsAtLaunch = false { didSet { Self.atLaunch = settingsAtLaunch } }
    // The same, for a Status stack being built (its first path is read in its init, before it draws).
    static var atLaunch = false
    func settingsShown(on tab: Int) -> Bool { (settingsOpen && settingsTab == tab) || (tab == 0 && settingsAtLaunch) }
    // Status's own page (Everything, macOS & updates…), kept apart from Control's, so a page opened on one tab never turns
    // up on the other's stack too, and re-tapping either tab only closes its own. (The Dashboard's stacks went with
    // flatten 12-22: no door on the Dashboard pushed them.)
    @Published var statusPage: MacPage?
}

// A reading for a page that is already drawn waits out a push, pop or edge swipe in flight, as the status does (`parks`):
// landing mid-slide it redrew the moving page on the main thread the slide needs, and sprang its rows about as it went.
// 2 s at most, so a page held under the finger never goes without its readings. A page's first reading never waits:
// it would arrive after the slide, into a page that had come in empty.
extension NavTransit {
    func atRest() async {
        let began = Date()
        while moving(), !Task.isCancelled, Date().timeIntervalSince(began) < 2 { try? await Task.sleep(nanoseconds: 30_000_000) }
    }
}

@MainActor
final class AppModel: ObservableObject {
    let nav = NavStore()
    let liveStore = LiveStore()
    let seedStore = SeedStore()
    let sessionStore = SessionStore()
    let pulse = Pulse()
    let statusStore = StatusStore()
    let notice = NoticeStore()
    let screen = RemoteScreen()
    @Published var screenOpen = false { didSet { screen.paused = !screenOpen } }
    // The Screen opens in place, with no slide up from the foot: its parts appear where they belong as the slide was
    // ending, so the open flat dock rose the last 49 pt into place (the designer's fourth review), and Status went
    // under it piece by piece. Closing still slides away.
    func openScreen() {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { screenOpen = true }
    }
    @Published var signingIn = false
    // Claude's sign-in sheet (ClaudeSignIn.swift): from its push, the Status banner, the Claude tab or macproapp://claude/signin.
    @Published var claudeSignIn = false
    // Opened from the card or the push, where he has already said "sign in": the sheet starts by itself (one tap).
    var claudeSignInGo = false
    var status: Status? {
        get { statusStore.status }
        set { statusStore.status = newValue; seedStore.set(newValue?.iosApps); sessionStore.set(newValue?.claude.sessions ?? []) }
    }
    // What stands between the app and the Mac, once something has for 25 s and never in the first 25 s back in front
    // (MacReach.swift): "Can't reach the Mac" only when nothing there answers and its door doesn't open; its dashboard
    // restarting, or the Mac being too busy, are said as that (2026-11-10, of the TV app: "cant reach the mac is
    // tailscale on keeps happening").
    var problem: String? { get { notice.problem } set { notice.problem = newValue } }
    // The Mac answered, but with a status this build can't read (the bridge changes daily; one renamed field was
    // enough). It's reachable, so not `problem`; but nothing on screen is live, and the app says so instead of freezing
    // every tab under a chip that read "Live" (audit, 2026-11-10).
    var unreadable: Bool { get { notice.unreadable } set { notice.unreadable = newValue } }
    // The unreachable card put away with its ✕ (a note that stays can be dismissed). The Mac is still away, and the chips
    // and dimmed keys go on saying so; the card returns with the next run of misses, or the next launch.
    var problemPutAway: Bool { get { notice.problemPutAway } set { notice.problemPutAway = newValue } }
    private var unread = 0
    // The Mac wants its access code. Shown as a row at the top of each tab; the sheet only opens by itself when there's
    // no address at all, so pressing Cancel is respected.
    var needsSignIn: Bool { get { notice.needsSignIn } set { notice.needsSignIn = newValue } }
    @Published var signInSheet = false
    @Published var apiSetup = false      // the Admin key row in the Usage card; here, so leaving the tab doesn't lose it
    @Published var gotFresh = false      // the Mac has answered at least once since launch, not just the cache
    private var posedSheet = false
    // The open pages, by their old names: read and set through the model, published only by `nav`.
    // History, processes and the Mac's pages open on the stack of the tab in front: the Dashboard's own, or else Status's
    // and Control's.
    var history: HistoryMetric? { get { nav.history } set { nav.history = newValue } }
    var processes: ProcessSort? { get { nav.processes } set { nav.processes = newValue } }
    var sessionScreen: Status.Session? { get { nav.sessionScreen } set { nav.sessionScreen = newValue } }
    var appHistory: String? { get { nav.appHistory } set { nav.appHistory = newValue } }
    // The Mac's pages open on Status's own stack from Status (its chip, Fans & heat, Storage), else on Control's.
    var macPage: MacPage? { get { tab == 0 ? nav.statusPage : nav.macPage } set { if tab == 0 { nav.statusPage = newValue } else { nav.macPage = newValue } } }
    // A page asked for before its tab has been on screen (a launch straight onto a page: a notification tapped, the
    // build's -openHistory) is pushed once the tab has drawn. Pushed at once, the tab underneath was never drawn until
    // Back first showed it, and it arrived late and in pieces, open flat a pane at a time (designer, CI 1b744be).
    private var tabSince = Date()
    private var drawnAt: Date?
    func whenDrawn(_ push: @escaping @MainActor () -> Void) {
        func wait() -> TimeInterval { drawnAt.map { max($0, tabSince).addingTimeInterval(0.6).timeIntervalSinceNow } ?? 1 }
        if wait() <= 0 { push(); return }
        Task { @MainActor in
            while wait() > 0 { try? await Task.sleep(nanoseconds: 50_000_000) }
            push()
        }
    }
    private var posedHistory = false
    private var posedSession = false
    private var pendingSession: String?
    private var lastData: Data?
    // The last status the Mac sent and when it was asked for, kept even while a scroll holds it back from the screen: what
    // a press is judged by, since `status` can be one from before it (gate B 12-23 N4).
    private(set) var latest: (status: Status, asked: Date)?
    // The Mac's status, only if it was asked for after `since`; nil while it hasn't answered.
    func reading(since: Date) async -> Status? {
        await refresh()
        guard let l = latest, l.asked > since else { return nil }
        return l.status
    }
    // The tab chosen to open on in Settings, or else the one last used.
    // 9 was the Settings tab until 2026-11-13; it's behind the gear on Status now, and a 9 from an old link, widget or the
    // last tab used opens it there.
    // 4 was the macOS tab until 2026-11-28; it's a page on Status now (its row), and a 4 from an old link, a saved tab or
    // a page that still says "the macOS tab" opens that page on Status.
    @Published var tab = AppModel.firstTab == 3 ? 2 : AppModel.firstTab == 9 || AppModel.firstTab == 4 ? 0 : AppModel.firstTab {
        didSet {
            if tab == 9 { tab = 0; nav.settingsTab = 0; nav.settingsOpen = true }
            if tab == 4 { tab = 0; nav.statusPage = .macos }
            if tab != oldValue {
                tabSince = Date(); Self.arrivedAt = Date()
                UserDefaults.standard.set(tab, forKey: "lastTab"); UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.leftAtKey)
            }
        }
    }
    // When a tab last came to the front: figures don't roll for the moment after (they're simply there as he arrives).
    static var arrivedAt = Date.distantPast
    static var justArrived: Bool { Date().timeIntervalSince(arrivedAt) < 1.5 }
    // Counts each ask for the usage, which lives on the Claude tab: the Claude tab scrolls to it.
    @Published var usageAsked = AppModel.firstTab == 3 ? 1 : 0
    var usageShown = 0
    // The music controls asked for (12-02: a "Playing on HK Invoke" notification tapped, macproapp://music): the Dashboard
    // opens scrolled to its Music section, from a cold launch too.
    @Published var musicAsked = 0
    var musicShown = 0
    // Left a moment ago (under 30 minutes) and started afresh by iOS, the app opens where he left it, whatever "Open on"
    // says: that setting is for a new visit, and a relaunch behind his back read as the app jumping to another tab
    // (Richard, 2026-11-21: "everytime i go back to the app it inexplicably goes to another tab").
    static let leftAtKey = "leftAt"
    private static let firstTab: Int = {
        let d = UserDefaults.standard, start = d.object(forKey: "startTab") == nil ? -1 : d.integer(forKey: "startTab")
        // The build's shots name their tab (-tab N).
        if d.volatileDomain(forName: UserDefaults.argumentDomain)["tab"] != nil { return d.integer(forKey: "tab") }
        // Where he was is kept under its own key, written by the model as the tab changes ("tab" can be shadowed by a
        // launch argument, and was written from a view).
        let justLeft = Date().timeIntervalSince1970 - d.double(forKey: leftAtKey) < 30 * 60
        let last = d.object(forKey: "lastTab") == nil ? d.integer(forKey: "tab") : d.integer(forKey: "lastTab")
        let first = start >= 0 && !justLeft ? start : last
        try? "start \(start) leftAt \(d.double(forKey: leftAtKey)) now \(Date().timeIntervalSince1970) lastTab \(String(describing: d.object(forKey: "lastTab"))) tab \(d.integer(forKey: "tab")) -> \(first)\n".write(to: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("launch-log.txt"), atomically: true, encoding: .utf8)
        return first
    }()
    // A tab by number, from a link or the widget. 3 was the Usage tab, which is now part of Claude.
    func show(tab t: Int) {
        if t == 3 { tab = 2; usageAsked += 1 } else { tab = t }
    }
    // The macOS page, on Status's stack (its row there), from a link, Handoff or another page.
    func showMacOS() {
        if nav.settingsTab == 0 { nav.settingsOpen = false }
        nav.settingsAtLaunch = false
        nav.history = nil; nav.processes = nil
        tab = 0; nav.statusPage = .macos
    }
    // Kept in the Keychain too, so a reinstall finds it (SavedAddress).
    @Published var address: String { didSet { SavedAddress.save(address); liveStore.live = nil; lastData = nil; IconCache.api = api } }

    var api: API { API(base: URL(string: address) ?? URL(string: "https://invalid.invalid")!) }
    private var loops: [Task<Void, Never>] = []
    private var linkWatch: Any?

    // The Mac bakes its address into the build when it collects it, so it never has to live in the source.
    init() {
        address = SavedAddress.value
        // On first launch too, so a baked-in address (or one the Keychain kept) is in both stores from then on. Not for the
        // build's shots, launched with their own address.
        if UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["address"] == nil { SavedAddress.save(address) }
        needsSignIn = address.isEmpty
        signInSheet = address.isEmpty
        // Usage was a tab of its own until 2026-11-07; a start tab set to it opens on Claude, where it now lives.
        if UserDefaults.standard.integer(forKey: "startTab") == 3 { UserDefaults.standard.set(2, forKey: "startTab") }
        if UserDefaults.standard.integer(forKey: "startTab") == 9 { UserDefaults.standard.set(0, forKey: "startTab") }
        if UserDefaults.standard.integer(forKey: "startTab") == 4 { UserDefaults.standard.set(0, forKey: "startTab") }
        // Settings at launch is pushed by Status's stack once it is on screen (StackPages): pushed from here, before the
        // window drew, it came up a black page without its bar (CI 42052bf tab9). No timer (12-21: the 4 s one ran out
        // before open flat's stack settled, CI 529b347 tab9-open on Status): it stays asked for until he leaves Settings
        // himself, so every Status stack the open layouts build again pushes it.
        nav.settingsAtLaunch = Self.firstTab == 9
        let h = UserDefaults.standard.string(forKey: "openHistory").flatMap(HistoryMetric.named)
        let p = UserDefaults.standard.string(forKey: "openProcesses").flatMap(ProcessSort.init(rawValue:))
        // The build's shots of the Control tab's pushed pages (health, a fix under way, back from a restart, the checks).
        let page: MacPage? = ["health", "healthmemory", "healthbad", "healthone", "healthprograms", "healthprograms2", "healthprogramsforce", "healthfixing", "healthback", "healthstuck"].contains(pose) || pose == "didntconfirm" ? .health : ["restart", "restartred"].contains(pose) ? .restart : MacPage.consolePosed(pose) ?? (Self.firstTab == 4 ? .macos : nil)
        if Self.reopen { history = h; processes = p; reopenForShots() }
        else if h != nil || p != nil || page != nil { whenDrawn { [weak self] in self?.history = h; self?.processes = p; self?.macPage = page } }
        Reach.shared.note = { SwipeLog.note("link: \($0)") }
        linkWatch = Reach.shared.$state.removeDuplicates().dropFirst().sink { [weak self] s in self?.link(s) }
        // The phone changed networks, or Tailscale came on: asked again at once, on new connections (Wire).
        PhonePath.shared.watch { [weak self] in guard let self, !self.loops.isEmpty else { return }; self.start() }
        // The build's shot of the unreachable card, as it is said now.
        if pose == "unreachable" { problem = Phrase.macAway }
        // The build's shot of the Connection sheet.
        if pose.hasPrefix("signin") { signInSheet = true }
        // Show the last known state at once; fresh numbers replace it moments later.
        if let d = try? Data(contentsOf: Self.cacheFile) { status = try? JSONDecoder().decode(Status.self, from: d) }
        seedStore.set(status?.iosApps); sessionStore.set(status?.claude.sessions ?? [])
        IconCache.api = api
        // How old those numbers are, so being offline never passes them off as live.
        pulse.lastFresh = (try? FileManager.default.attributesOfItem(atPath: Self.cacheFile.path)[.modificationDate]) as? Date
    }

    // The Dashboard's Console and its tiles from the Mac's pages, read once as the Mac first answers, in the background,
    // so the tab opens whole: read only when it opened, the Console card said "Looking at the Mac…" and four tiles
    // arrived a second late, moving the Claude tile down a row (CI 68b580c).
    private func prefetchDashboard() {
        let api = api
        Task { await ConsoleRemote.shared.refresh(self) }
        Task { await ConsoleSummary.shared.readAll(api) }
        Task { if let r = try? await api.macHealth() { HealthSummary.shared.set(r) } }
        // What the Mac is playing, read as the app opens: the Dashboard's card arrives with it.
        if MacMusicStore.shared.available, MacConsole.pose.isEmpty { Task { await MacMusicStore.shared.read(self) } }
    }
    // What's on screen is only the last the Mac sent: it can't be reached, or won't answer without its code.
    var stale: Bool { problem != nil || needsSignIn || unreadable }

    var pose: String { UserDefaults.standard.string(forKey: "pose") ?? "" }

    // How this phone is reaching the Mac, for the chip under its picture.
    var route: String {
        guard let host = URL(string: address)?.host?.lowercased() else { return "not set" }
        if host.hasSuffix(".ts.net") || host.hasPrefix("100.") { return "Tailscale" }
        if let p = status.flatMap({ URL(string: $0.publicUrl)?.host?.lowercased() }), p == host { return "public link" }
        if host.hasSuffix("trycloudflare.com") { return "public link" }
        return "local network"
    }

    // A session's page, from its row: its text read ahead for a moment at most, so the page arrives drawn.
    // For the build's shots of a page's first open beside its second (-reopen YES, never on the phone): the page the
    // launch asked for is pushed as a tap would push it 12 s in (its first open since launch, once a cold launch has
    // drawn the tab), closed at 18 s and pushed again at 19.5 s, so the two can be compared pixel for pixel (Richard, 2026-11-10: "certain elements open with the
    // text too close to edge but correct themselves on subsequent presses").
    static let reopen = UserDefaults.standard.bool(forKey: "reopen")
    private func reopenForShots() {
        let h = history, p = processes
        history = nil; processes = nil
        Task { @MainActor in
            @MainActor func push() {
                if let h { tab = 0; history = h }
                else if let p { tab = 0; processes = p }
                else if pose.hasPrefix("session") { tab = 2; openSession(key: "chumby") }
                else if pose.hasPrefix("versions") { tab = 1; appHistory = "TV.ipa" }
            }
            try? await Task.sleep(nanoseconds: 12_000_000_000); push()
            try? await Task.sleep(nanoseconds: 6_000_000_000); history = nil; processes = nil; sessionScreen = nil; appHistory = nil
            try? await Task.sleep(nanoseconds: 1_500_000_000); push()
        }
    }
    func open(session s: Status.Session) {
        guard let key = s.key else { return }
        Task { await TermCache.warm(api, key, within: 0.15); whenDrawn { self.sessionScreen = s } }
    }
    // A session's own page lives on the Claude tab, wherever it was asked for from.
    // Its text is asked for first, for a moment at most, so the page arrives drawn.
    func openSession(key: String) {
        tab = 2
        guard let s = status?.claude.sessions.first(where: { $0.key == key }) else { pendingSession = key; return }
        pendingSession = nil
        Task { await TermCache.warm(api, key, within: 0.15); whenDrawn { self.sessionScreen = s } }
    }

    private func openPending() {
        if let key = pendingSession, let s = status?.claude.sessions.first(where: { $0.key == key }) {
            pendingSession = nil
            Task { await TermCache.warm(api, key, within: 0.15); whenDrawn { self.sessionScreen = s } }
        }
    }

    private static var cacheFile: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("status.json") }

    // What came in while a page was moving, put on screen the moment it settles.
    private var heldStatus: Status?
    private var heldLive: LiveStatus?
    // Live figures missed in a row (not read, or not answered), since the last that landed.
    private var liveMisses = 0
    // Only a settled page with something already on it is worth protecting: never the first reading, nor while a page is
    // open over a tab (a history waits on its chart; designer HOLD, 2026-11-08: the first status parked at launch left
    // the history in portrait on an empty chart).
    // Nor while a page slides on or off: a reading landing then redrew the tab mid-slide, on the main thread the slide
    // needs, and changed the figures of a page still arriving. It lands as the move ends (NavTransit.onEnd).
    private var parks: Bool {
        if NavTransit.shared.active, status != nil, pendingSession == nil { return true }
        return ScrollHold.holding && status != nil && history == nil && processes == nil && sessionScreen == nil && pendingSession == nil
    }
    private func apply(_ fresh: Status) {
        // An app opening or quitting on the Mac, or one of his apps coming or going, slides its row in or out with the list's
        // own animation; put in at once, the rows under it jumped a row's height in one frame (designer, CI 836207d: the
        // foot of Apps went 90→76 between two frames as TextEdit came and went, the page at rest at its end).
        // The same for anything that adds or takes away a row or a card: an alert arriving or going at the top of Status (the
        // whole page under it moved down a row in one frame), a session, a sensor, a top process.
        func rows(_ s: Status?) -> [String] { Self.rows(s) }
        statusStore.moves = status != nil && rows(status) != rows(fresh)
        if statusStore.moves { withAnimation(Motion.quick) { status = fresh } } else { status = fresh }
        statusStore.moves = false
        afterApply(fresh)
    }
    // What adds or takes away a row or a card, for telling a landing that moves the page from one that only changes figures.
    static func rows(_ s: Status?) -> [String] {
            guard let s else { return [] }
            var r: [String] = s.apps.filter { $0.mem != nil }.map { "\($0.pid)" }
            r += (s.iosApps?.apps ?? []).map { $0.id }
            r += (s.alerts ?? []).filter { $0.dismissed != true }.map { "alert:" + $0.id }
            r += s.claude.sessions.map { "session:" + $0.id }
            r += (s.temps ?? []).map { "temp:" + $0.name }
            r.append("procs:\(s.procs.count)")
            r.append("health:\(s.healthBad ?? -1)")
            return r
    }
    private func afterApply(_ fresh: Status) {
        IconCache.prefetch(fresh, api: api)
        AppInfoView.prefetch(fresh, api: api)
        openPending()
        // Status's histories read ahead, so a tile opens onto a drawn chart.
        if tab == 0 { let api = api; Task { await TrendCache.prefetch(api, fresh) } }
        // Status's health chip, from a Mac whose status doesn't count its parts yet: read from its Health now and then.
        if tab == 0, fresh.healthBad == nil, pose != "checking" { HealthSummary.shared.refresh(api) }
        AlertWatch.shared.sawInForeground(fresh.alerts ?? [])
        // The live figures have missed five times running and a full status has just come: the tiles take the status,
        // which is the newer of the two. They held the last live reading for as long as only the live figures failed,
        // an old number under a "Live" chip (the note in refreshLive said it was dropped; nothing dropped it).
        if liveMisses >= 5, liveStore.live != nil { SwipeLog.note("live dropped: status is newer"); liveStore.live = nil; heldLive = nil }
    }
    private func releaseHeld() {
        if let s = heldStatus { heldStatus = nil; SwipeLog.note("held status landed"); apply(s) }
        if let l = heldLive { heldLive = nil; if liveStore.live != l { SwipeLog.note("held live landed"); liveStore.live = l } }
    }

    func start() {
        if drawnAt == nil { drawnAt = Date() }
        stop()
        // Not into a slide: a scroll that comes to rest while a page is pushed or popped leaves what it held to the
        // slide's own end (onEnd, below). It landed mid-slide, the one path that didn't honour `parks`.
        ScrollHold.onRelease = { [weak self] in
            guard !NavTransit.shared.active else { return }
            self?.releaseHeld()
        }
        // What waited for a slide lands as it ends, simply there: figures rolling into place on a page that has only just
        // arrived read as the page still settling (Richard's recording, 2026-11-10).
        NavTransit.shared.onEnd = { [weak self] in
            guard !ScrollHold.holding else { return }
            var still = Transaction(); still.disablesAnimations = true
            withTransaction(still) { self?.releaseHeld() }
        }
        loops = [
            // Everything, every 10 seconds; the live numbers every second in between. While the Mac can't be reached it's
            // asked every 3 s at most: the live numbers stop then, and only this brings the app back, which took up to a
            // minute after Tailscale came on with "Everything else" set to a minute (audit, 2026-11-10).
            Task { [weak self] in
                while !Task.isCancelled {
                    let began = Date()
                    var asked = true
                    if self?.screenOpen != true { asked = await self?.refreshUnlessOut() ?? true }
                    // Asked again every 2 s while it isn't answering, said or not (as the Chumby's app does, 2026-11-12);
                    // and in a second when it stood down for another ask, so it never waits a whole interval on that one.
                    let wait = !asked ? 1 : Reach.shared.state == .restarting ? min(MacPrefs.fullEvery, 1) : self?.problem != nil || Reach.shared.failing ? min(MacPrefs.fullEvery, 2) : MacPrefs.fullEvery
                    try? await Task.sleep(nanoseconds: Self.rest(wait, since: began))
                }
            },
            // On the beat: the wait is what's left of the interval once the answer is in. A wait after each answer made
            // "every second" every 1.4 to 2 s, the Mac taking 0.4 to 1 s to answer (responsiveness pass, 2026-12-09).
            Task { [weak self] in while !Task.isCancelled { let began = Date(); if self?.screenOpen != true { await self?.refreshLive() }; try? await Task.sleep(nanoseconds: Self.rest(MacPrefs.liveEvery, since: began)) } },
        ]
    }
    // An ask cancelled with its loop no longer counts as out: the next loop's first ask goes at once.
    func stop() { loops.forEach { $0.cancel() }; loops = []; statusOutAt = nil }
    var running: Bool { !loops.isEmpty }
    // What's left of an interval begun at `since`, never under a fifth of it, so a slow answer never sets off a burst.
    nonisolated static func rest(_ every: Double, since: Date) -> UInt64 {
        UInt64(max(every * 0.2, every - Date().timeIntervalSince(since)) * 1e9)
    }
    // What the link says, as it changes (Reach): the card at the top of every tab, with why. The last readings stay on
    // screen through it and after: blanked, the tiles fell back to the older full status (2026-11-12).
    private func link(_ s: LinkState) {
        guard pose != "unreachable" else { return }
        switch s {
        case .live:
            // Anything the Mac answered puts it back within reach. Its readings being late is a matter for the readings.
            guard problemMeant != nil, notice.why != .slow else { return }
            showProblem(nil)
            Task { await refresh() }
        case .waiting, .slow: break
        case .busy, .restarting, .stranger, .offline, .away: say(s, s.words)
        }
    }
    private func say(_ s: LinkState, _ words: String) {
        guard problemMeant != words else { return }
        // A new run of misses says it again, whatever was put away before; a change of reason within one doesn't.
        if problem == nil { problemPutAway = false }
        notice.why = s
        // The card arrives in one animated move, as it leaves: put in at once, the whole page under it dropped by the
        // card's height in one frame, and rose again when the Mac answered.
        showProblem(words)
    }
    // The card at the top of every tab comes and goes only with the page at rest (12-25): put in the moment the link
    // changed, it moved the page by its own height under a finger that was scrolling it, or in the middle of a push or
    // a pop. It waits for the scroll or the slide to end, 2 s at most, then makes its one animated move as before. What
    // it will say is the latest asked for: a card asked for and taken back while it waited never shows.
    private var problemWaits: (words: String?, task: Task<Void, Never>)?
    // What the card says, or is about to.
    private var problemMeant: String? { problemWaits.map(\.words) ?? problem }
    private static var pageMoving: Bool { ScrollHold.holding || NavTransit.shared.moving() }
    private func showProblem(_ words: String?) {
        if let w = problemWaits { problemWaits = (words, w.task); return }
        guard problem != words else { return }
        guard Self.pageMoving else { withAnimation(Motion.quick) { problem = words }; return }
        let task = Task { @MainActor [weak self] in
            let began = Date()
            while Self.pageMoving, Date().timeIntervalSince(began) < 2 { try? await Task.sleep(nanoseconds: 30_000_000) }
            guard let self, let w = self.problemWaits else { return }
            self.problemWaits = nil
            if self.problem != w.words { withAnimation(Motion.quick) { self.problem = w.words } }
        }
        problemWaits = (words, task)
    }
    // The Mac is there (its live figures or another page's reading land) but the full status hasn't come for a minute:
    // what's on screen is not now, and no longer passes for it.
    private var statusMisses = MissClock()
    private func statusMissed() {
        if statusMisses.miss(), statusMisses.running >= 60, Reach.shared.why == .slow, problem == nil { say(.slow, "The Mac is on, but its readings are late.") }
    }

    func refreshLive() async {
        // Only the live views watch this, so the other tabs and lists stay still.
        // Also while the Mac counts as away: its live figures are the quickest sign it's back (a 6 s ask, every second),
        // where the full status could sit 25 s on a request sent while the link was down.
        // Status, or a history opened from the Dashboard (its own stack), whose figure is the live one too.
        guard tab == 0, !address.isEmpty else { return }
        // A reading that failed to come back drops the last one, so the tiles fall back to the full status
        // rather than holding an old number over newer ones.
        // Missed once, the last reading stays: it's dropped only when the Mac counts as unreachable (missed).
        // (Wire tells Reach of each answer and each miss.)
        let l: LiveStatus
        do { l = try await api.live() }
        catch {
            // An answer this build can't read is the Mac there, as it is for the full status. It counted as a miss, once
            // a second, so a Mac whose live figures the app couldn't read was "unreachable" 8 s after every full reading
            // and back again at the next, for as long as that lasted (CI 1b744be against a stand-in Mac with no live
            // figures: the red card on and off every 10 s; the brief's "cause unproven" flash).
            if Task.isCancelled { return }
            SwipeLog.note(error is DecodingError ? "live unread" : "live missed: \(error)")
            liveMisses += 1
            return
        }
        liveMisses = 0
        // Not while a page is moving under his finger: a row changing height mid-bounce snaps the page back.
        if parks { heldLive = l; return }
        // What was held is older than this: dropped, so a hold that ran out by itself (ScrollHold's 4 s) never puts an
        // old figure back over this one when the page is finally let go.
        heldLive = nil
        if liveStore.live != l { SwipeLog.note("live landed"); liveStore.live = l }
    }

    // The loop's ask and a tab's arrival ask stand down for one already out: one request, one landing (gate, 12-09: two
    // landings 10 ms apart). An action's own refresh always asks, so what it changed is read after it.
    // Only for an ask under 2 s old: one that hangs (a link going down) never holds the rest, and one cancelled with its
    // loop (start() runs twice as the app opens) never holds the new loop's first ask (12-09 regate: the first status
    // landed at 13 to 21 s, the new loop standing down for the old one and then waiting its 10 s).
    private var statusOutAt: Date?
    @discardableResult func refreshUnlessOut() async -> Bool {
        if let at = statusOutAt, Date().timeIntervalSince(at) < 2 { return false }
        let mine = Date(); statusOutAt = mine
        defer { if statusOutAt == mine { statusOutAt = nil } }
        await refresh()
        return true
    }
    func refresh() async {
        if address.isEmpty { if !needsSignIn { needsSignIn = true }; return }
        let asked = Date(), sent = asked
        do {
            let data = try await api.statusData()
            // It answered: reachable, whatever it said. Fresh only once what it said has been read (below). The Live dot
            // beats for it, but not under his finger: the beat is an animation in the top row, worked out each frame
            // while the page scrolls (status-smooth-1129); the next answer at rest beats it.
            // (Readings that land while the page moves wait for it to settle; see `parks`.)
            statusMisses.hit()
            if problemMeant != nil, pose != "unreachable" { showProblem(nil) }
            if needsSignIn { withAnimation(Motion.quick) { needsSignIn = false } }
            func markFresh() { unread = 0; pulse.lastFresh = pose == "unreachable" ? Date().addingTimeInterval(-25) : Date(); if !ScrollHold.holding { pulse.beats &+= 1 }; if !gotFresh { gotFresh = true; prefetchDashboard() }; if unreadable != (pose == "unreadable") { withAnimation(Motion.quick) { unreadable = pose == "unreadable" } } }
            // The build's shot of the Admin key row, in place well before the picture is taken.
            if pose == "api-sheet", !posedSheet {
                posedSheet = true
                Task { try? await Task.sleep(nanoseconds: 1_500_000_000); apiSetup = true }
            }
            // The same answer as last time changes nothing on screen, so nothing is redrawn for it.
            if data == lastData, status != nil { if let l = latest { latest = (l.status, asked) }; markFresh(); openPending(); return }
            let file = Self.cacheFile
            let asked = CFAbsoluteTimeGetCurrent()
            let decoded = try await Task.detached(priority: .userInitiated) {
                let s = try JSONDecoder().decode(Status.self, from: data)
                try? data.write(to: file, options: .atomic)
                return s
            }.value
            if SwipeLog.on { SwipeLog.note(String(format: "status read off main %.0f ms", (CFAbsoluteTimeGetCurrent() - asked) * 1000)) }
            lastData = data
            markFresh()
            var fresh = decoded
            Self.applyPose(pose, to: &fresh)
            latest = (fresh, sent)
            // The build's shot of a session's own page, opened as from the Claude tab.
            // (Also "sessionstale", its screen no longer coming, and "sessionfail", a message that didn't get through.)
            // Once: taken back with Back in the build's film, the page stays closed.
            if pose.hasPrefix("session"), sessionScreen == nil, !posedSession, !Self.reopen { posedSession = true; pendingSession = "chumby"; tab = 2 }
            // The build's shot of an app's Version History, opened as from the Apps tab.
            if ["versions", "versionsfilm", "versionsupdate"].contains(pose), !posedHistory, !Self.reopen {
                posedHistory = true; tab = 1
                // "versionsupdate": an app with a newer build ready over the air, so the page's Update shows.
                let file = pose == "versionsupdate" ? "Chumby.ipa" : "TV.ipa"
                whenDrawn { self.appHistory = file }
            }
            // An app he added himself, its page opened as from the Apps tab: one the Mac found no history for in public
            // ("ipainfo"), one whose GitHub releases it found ("ipahistory"), and one from an older Mac that knows
            // nothing of the page's details ("ipaold", the stand-in answers 404).
            if ["ipainfo", "ipahistory", "ipaold", "ipaupdate", "ipamissing", "ipafirst"].contains(pose), !posedHistory, !Self.reopen {
                posedHistory = true; tab = 1
                let file = ["ipahistory", "ipamissing"].contains(pose) ? "Pebble.ipa" : pose == "ipaold" ? "Kite.ipa" : "Lantern.ipa"
                // "ipafirst": opened 6 s after the Apps tab, as his tap would, for the film of a first-ever open.
                if pose == "ipafirst" { Task { try? await Task.sleep(nanoseconds: 6_000_000_000); self.appHistory = file } }
                else { whenDrawn { self.appHistory = file } }
            }
            if parks { SwipeLog.note("status held"); heldStatus = fresh; return }
            SwipeLog.note("status landed")
            // The newer of the two: a status still held from a hold that ran out is dropped (as the live figures, above).
            heldStatus = nil
            let t0 = CFAbsoluteTimeGetCurrent()
            apply(fresh)
            if SwipeLog.on { SwipeLog.note(String(format: "status applied %.0f ms", (CFAbsoluteTimeGetCurrent() - t0) * 1000)) }
        } catch APIError.signInNeeded {
            if !needsSignIn { withAnimation(Motion.quick) { needsSignIn = true } }
            lastData = nil
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
        } catch is DecodingError {
            // The Mac answered with something this build can't read: it's there, the last status stands, and the app
            // says that's what it is showing.
            // Said only when the next reading can't be read either: the bridge sends a half-made status for a moment as it
            // restarts, and one of those is not a version the app can't read.
            lastData = nil
            unread += 1
            if unread >= 2, !unreadable { withAnimation(Motion.quick) { unreadable = true } }
        } catch {
            lastData = nil
            SwipeLog.note("status missed: \(error)")
            statusMissed()
        }
    }

    // States the build's screenshots need that the sample Mac doesn't have. Only with a pose; never on the phone.
    static func applyPose(_ pose: String, to s: inout Status) {
        switch pose {
        case "alerts", "alertsdismiss":
            s.alerts = Status.Alert.samples
            // The CPU as hot as its alert says, so the tile under the banner agrees with it (designer, 2026-11-11).
            s.temps = (s.temps ?? []).map { $0.name == "CPU" ? Status.Temp(name: "CPU", c: 96) : $0 }
            // And the disk as full as its alert says: 21 GB free, the tile's bar red.
            s.disk = Status.Disk(total: s.disk.total, used: s.disk.total - 21 * 1_073_741_824, free: 21 * 1_073_741_824)
        // Two parts of the Mac needing a look, as its bridge will count them: Status's chip says so and opens Health.
        case "needslook": s.healthBad = 2
        // Everything's Programs card posed: Status's chip counts it, as the Mac would.
        // (After a quit, the Mac's next count, as its fresh check after the quit gives it.)
        case "healthprograms", "healthprograms2", "healthprogramsforce": s.healthBad = pose == "healthprograms2" || StuckQuit.shared.gone.isEmpty ? 1 : 0
        // Before the Mac has said anything about itself: the chip is grey "Checking".
        case "checking": s.alerts = nil; s.healthBad = nil
        case "api-none": s.apiUsage = Status.APIUsage(configured: false)
        case "api-refused": s.apiUsage = Status.APIUsage(configured: true, error: "Couldn’t read API usage: the Admin key was refused")
        case "api-live", "api-sheet": s.apiUsage = .sample
        case "api-estimate": s.apiUsage = .estimateSample
        case "longlog": s.upgrade = Status.Upgrade.longSample
        // The macOS tab's log while a check runs, and when the last step failed: the log shows in both (designer, 2026-11-11).
        // The nightly install given up on, as the Mac said it on 2026-12-02: Status's row and the macOS page name the version
        // and the count (no dash: "upgrade-…" poses open the Upgrade page itself).
        case "upgradeblocked": s.upgrade = Status.Upgrade.longSample(ending: "2026-12-02 03:30:36 STATUS BLOCKED: macOS Tahoe 26.7.3-25G342 failed 4 times", status: "2026-12-02 03:30:36 BLOCKED: macOS Tahoe 26.7.3-25G342 failed 4 times")
        case "upgradefail": s.upgrade = Status.Upgrade.longSample(ending: "[03:41:12] Root patch step failed: the KDK didn’t match this build.", status: "FAILED: root patch")
        // Away from home with two of his apps rebuilt and signed for this iPhone: both install over the air, with the card
        // to install them together ("otaoffer" also has the offer sheet up, as the app opens).
        // Every one of his apps already at the Mac's build: the Updates section says so.
        case "uptodate":
            if let seed = s.iosApps {
                let apps = seed.apps.map { a in
                    a.own ? Status.SeedApp(file: a.file, name: a.name, version: a.version, build: a.build, phoneBuild: a.build, installedAt: a.installedAt, expires: a.expires, state: "current", message: "", own: true, ota: a.ota, icon: a.icon) : a
                }
                s.iosApps = Status.SeedStatus(reachable: seed.reachable, via: seed.via, checkedAt: seed.checkedAt, seeding: "", fetch: seed.fetch, apps: apps)
            }
        // His three apps from TestFlight, as the Mac reports them since 2026-11-10: quiet rows, Mac Pro with a newer
        // build waiting in TestFlight, and one app he added himself with an update the Mac signed for this iPhone.
        case "testflight", "testflighttip":
            let mine = Int(OTAInstaller.thisBuild) ?? 12
            func tf(_ file: String, _ name: String, _ phone: String, _ tf: String, _ id: String) -> Status.SeedApp {
                Status.SeedApp(file: file, name: name, version: "1.0", build: tf, phoneBuild: phone, installedAt: 1, expires: 0, state: "testflight", message: "", own: true,
                               ota: "itms-beta://beta.itunes.apple.com/v1/app/\(id)", notes: tf != phone ? ["Pages you swipe away slide off whole"] : nil,
                               builtAt: Date().timeIntervalSince1970 * 1000 - 3_600_000, icon: "/ios/icon/\(file)", tfBuild: tf)
            }
            let added = Status.SeedApp(file: "Delta.ipa", name: "Delta", version: "1.6", build: "107", phoneBuild: "106", installedAt: 1, expires: Date().timeIntervalSince1970 * 1000 + 20 * 86_400_000, state: "waiting", message: "", own: true,
                                       ota: "itms-services://?action=download-manifest&url=https%3A%2F%2Fmac-pro.example.ts.net%2Fota%2FDelta.plist", notes: ["Smoother scrolling in the library"], builtAt: Date().timeIntervalSince1970 * 1000 - 7_200_000, icon: nil)
            s.iosApps = Status.SeedStatus(reachable: false, via: "", checkedAt: 1, seeding: "", fetch: nil,
                                          apps: [tf("MacPro.ipa", "Mac Pro", "\(mine)", "\(mine + 1)", "6740000001"), tf("TV.ipa", "TV Remote", "204", "204", "6740000002"), tf("Chumby.ipa", "Chumby", "12", "12", "6740000003"), added])
            if pose == "testflighttip" { UserDefaults.standard.removeObject(forKey: "tfAutoTipDone") } else { UserDefaults.standard.set(true, forKey: "tfAutoTipDone") }
        // Apps he added himself, served by the Mac beside his own: the Apps tab lists them, each opens its details.
        case "ipainfo", "ipahistory", "ipaold", "ipaapps", "ipaupdate", "ipamissing", "ipafirst":
            let now = Date().timeIntervalSince1970 * 1000
            func added(_ file: String, _ name: String, _ v: String, _ b: String, _ days: Double) -> Status.SeedApp {
                Status.SeedApp(file: file, name: name, version: v, build: b, phoneBuild: b, installedAt: now - 2 * 86_400_000, expires: now + days * 86_400_000, state: "current", message: "", own: true, ota: nil, icon: "/ios/icon/\(file)")
            }
            if let seed = s.iosApps {
                s.iosApps = Status.SeedStatus(reachable: seed.reachable, via: seed.via, checkedAt: seed.checkedAt, seeding: "", fetch: seed.fetch,
                                              apps: seed.apps + [added("Lantern.ipa", "Lantern", "2.1.0", "24", 361), added("Pebble.ipa", "Pebble", "1.6", "160", 340), added("Kite.ipa", "Kite", "3.2", "3.2", 22)])
            }
            // "ipaupdate": a newer Lantern signed for this iPhone, its Update in the page's header; "ipamissing": Pebble
            // not on the phone, so nothing on the page may say it is.
            if let seed = s.iosApps, pose == "ipaupdate" || pose == "ipamissing" {
                s.iosApps = Status.SeedStatus(reachable: pose == "ipamissing", via: seed.via, checkedAt: seed.checkedAt, seeding: "", fetch: seed.fetch, apps: seed.apps.map { a in
                    if pose == "ipaupdate", a.file == "Lantern.ipa" {
                        return Status.SeedApp(file: a.file, name: a.name, version: "2.2.0", build: "25", phoneBuild: "24", installedAt: a.installedAt, expires: a.expires, state: "waiting", message: "", own: true,
                                              ota: "itms-services://?action=download-manifest&url=https%3A%2F%2Fmac-pro.example.ts.net%2Fota%2FLantern.plist", icon: a.icon)
                    }
                    if pose == "ipamissing", a.file == "Pebble.ipa" {
                        return Status.SeedApp(file: a.file, name: a.name, version: a.version, build: a.build, phoneBuild: "", installedAt: 0, expires: 0, state: "missing", message: "", own: true, ota: nil, icon: a.icon)
                    }
                    return a
                })
            }
        case "otaready", "otaoffer", "otasent", "otahome", "versionsupdate":
            let mine = Int(OTAInstaller.thisBuild) ?? 12
            func link(_ n: String) -> String { "itms-services://?action=download-manifest&url=https%3A%2F%2Fmac-pro.example.ts.net%2Fota%2F\(n).plist" }
            let apps = [
                Status.SeedApp(file: "MacPro.ipa", name: "Mac Pro", version: "1.0", build: "\(mine + 1)", phoneBuild: "\(mine)", installedAt: 1, expires: 4102444800000, state: "waiting", message: "", own: true, ota: link("MacPro"),
                               notes: ["Screen: the posture follows the Duo's own hinge, partly open as a laptop, fully open flat", "Screen: symbols on the keys and @ reaches the Mac, held keys repeat, a MacBook-shaped trackpad", "Updates have their own place at the top of Apps, with a count on the tab", "Status: the Display key follows the Mac's display every second"],
                               builtAt: Date().timeIntervalSince1970 * 1000 - 3_600_000, icon: "/ios/icon/MacPro.ipa"),
                Status.SeedApp(file: "Chumby.ipa", name: "Chumby", version: "1.0", build: "12", phoneBuild: "11", installedAt: 1, expires: 4102444800000, state: "waiting", message: "", own: true, ota: link("Chumby"),
                               notes: ["A calendar day can have its own sound and snooze", "The next alarm can ring later or with another sound just this once"],
                               builtAt: Date().timeIntervalSince1970 * 1000 - 90_000_000, icon: "/ios/icon/Chumby.ipa"),
            ]
            // The offer sheet's own pose: four apps he added, never his own three, which TestFlight updates and which never
            // show an update path here (R-MP-07; designer gate, 2026-11-19). Four, so the sheet is taller than the screen on
            // its side and its scroll shows.
            let offered = pose != "otaoffer" ? apps : [("Delta", "1.6", "107", "Smoother scrolling in the library"), ("Lantern", "2.1.1", "25", "Reads the night sky offline"),
                                                      ("Pebble", "1.7", "161", "Widgets for the lock screen"), ("Kite", "3.3", "33", "Faster sync over cellular")].enumerated().map { i, a in
                Status.SeedApp(file: a.0 + ".ipa", name: a.0, version: a.1, build: a.2, phoneBuild: String((Int(a.2) ?? 2) - 1), installedAt: 1, expires: Date().timeIntervalSince1970 * 1000 + 200 * 86_400_000, state: "waiting", message: "", own: true,
                               ota: link(a.0), notes: [a.3], builtAt: Date().timeIntervalSince1970 * 1000 - Double(i + 1) * 3_600_000, icon: nil)
            }
            s.iosApps = Status.SeedStatus(reachable: false, via: "", checkedAt: 1, seeding: "", fetch: nil, apps: offered + (s.iosApps?.apps ?? []).filter { !$0.own })
            // "otasent": Chumby's update already sent to this iPhone over the air, as after he tapped it at work.
            // "otahome": away, with Chumby's new build not yet signed for this iPhone: its capsule dimmed, "on home Wi-Fi".
            if pose == "otahome", let seed = s.iosApps {
                s.iosApps = Status.SeedStatus(reachable: false, via: "", checkedAt: 1, seeding: "", fetch: nil, apps: seed.apps.map { a in
                    a.file == "Chumby.ipa" ? Status.SeedApp(file: a.file, name: a.name, version: a.version, build: a.build, phoneBuild: "", installedAt: a.installedAt, expires: a.expires, state: "waiting", message: "", own: true, ota: nil, notes: a.notes, builtAt: a.builtAt, icon: a.icon) : a
                })
            }
            if pose == "otasent" { UserDefaults.standard.set(["Chumby.ipa": "12"], forKey: "otaOpened") }
            else { UserDefaults.standard.removeObject(forKey: "otaOpened") }
        default: break
        }
    }

    // Nil when it worked, or what went wrong in plain words: the Mac out of reach reads the way it does everywhere, never
    // as the system's "The request timed out."
    func run(_ name: String, _ body: [String: Any] = [:]) async -> String? {
        do { try await api.action(name, body); await refreshed(within: 3); return nil }
        catch { return Self.say(error) }
    }
    // The status read again after a press, for up to `seconds`: the Mac has already said the press is done, so a slow
    // reading never keeps its key waiting (it lands by itself when it comes).
    private func refreshed(within seconds: Double) async {
        final class Landed { var yet = false }
        let landed = Landed(), until = Date().addingTimeInterval(seconds)
        Task { await refresh(); landed.yet = true }
        while !landed.yet, Date() < until { try? await Task.sleep(nanoseconds: 50_000_000) }
    }
    // The macOS update check, the same from both of its rows. The Mac's yes only says it was asked (its launchctl starts
    // nothing while a check already runs), so "checking" is said when its log moves and "checked" when its status line is
    // written anew; neither within 20 s, that is what's said.
    enum UpdateCheck {
        case idle, asking, asked, running, installing, checked, quiet
        var words: String {
            switch self {
            case .idle: return "Check for updates"
            case .asking: return "Asking the Mac…"
            case .asked: return "Asked. Waiting for the Mac to start…"
            case .running: return "The Mac is checking now"
            case .installing: return "The Mac is installing an update"
            case .checked: return "The Mac has just checked"
            case .quiet: return "Asked, but nothing new has started. A check may already be running."
            }
        }
        var waiting: Bool { self == .asking || self == .asked || self == .running }
    }
    func runUpdateCheck(_ show: (UpdateCheck) -> Void) async -> String? {
        show(.asking)
        let pressed = Date()
        // What its log and status line say now, from a reading no older than a few seconds, so an old one isn't taken for news.
        if (latest?.asked ?? .distantPast) < pressed.addingTimeInterval(-15) { await refresh() }
        var before = (latest?.status ?? status)?.upgrade
        do { try await api.action("upgrade-run") } catch { show(.idle); return "The check didn’t start: " + Self.say(error) }
        let asked = Date()
        show(.asked)
        var heard = false, running = false
        // A check that installs something can take the Mac away for a while; the page itself says that then.
        while Date().timeIntervalSince(asked) < 180 {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if let now = await reading(since: asked)?.upgrade {
                heard = true
                // With nothing known from before the press, its first word is what the next ones are held against.
                guard let was = before else { before = now; continue }
                if now.status != was.status { show(now.status.lowercased().contains("installing") ? .installing : .checked); break }
                if !running, now.log != was.log { running = true; show(.running) }
            }
            if !running, Date().timeIntervalSince(asked) > 20 {
                guard heard else { show(.idle); return "The Mac was asked at \(pressed.formatted(date: .omitted, time: .shortened)), but hasn’t answered since." }
                show(.quiet); break
            }
        }
        try? await Task.sleep(nanoseconds: 6_000_000_000)
        show(.idle)
        return nil
    }
    // An app asked to quit. The Mac's yes only says it was asked, so what happened is read from its list of open apps,
    // from readings asked for after the press: gone, still there after about 9 s, or no such reading came.
    enum QuitResult {
        case gone, running, unheard, refused(String)
        func words(_ name: String) -> String? {
            switch self {
            case .gone: return nil
            case .running: return "\(name) is still running."
            case .unheard: return "The Mac was asked to quit \(name), but hasn’t answered since."
            case .refused(let why): return "\(name) didn’t quit: " + why
            }
        }
    }
    func quitApp(_ a: Status.App, force: Bool = false) async -> QuitResult {
        // With no answer it may have been asked all the same: its list says (it read "Didn't quit" of an app that had gone).
        do { try await api.action(force ? "app-kill" : "app-quit", ["pid": a.pid]) } catch { if !MacReply.unheard(error) { return .refused(Self.brief(error) ?? "the Mac said no") } }
        let asked = Date()
        var heard = false
        for _ in 0..<9 {
            // A Mac that says nothing at all is given about 20 s, as an app being opened is: nine full waits kept every
            // Quit spinning and dimmed for two minutes.
            if !heard, Date().timeIntervalSince(asked) > 20 { break }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard let now = await reading(since: asked) else { continue }
            heard = true
            if !now.apps.contains(where: { $0.pid == a.pid && $0.mem != nil }) { return .gone }
        }
        return heard ? .running : .unheard
    }
    func runSealed(_ name: String, secret: String, extra: [String: Any] = [:]) async -> String? {
        do { try await api.sendSealed(name, secret: secret, extra: extra); await refreshed(within: 3); return nil }
        catch { return Self.say(error) }
    }
    // Why, in a few words for a line on a row; nil when the Mac only said no.
    nonisolated static func brief(_ error: Error) -> String? {
        if MacFiles.unreachable(error), let u = error as? URLError { let l = Reach.last; return MacReply.missedBriefly(u.code, why: l.why, heard: l.heard) }
        if case APIError.status = error { return nil }
        let t = say(error)
        return t.hasSuffix(".") ? String(t.dropLast()) : t
    }
    // Never the system's own words ("The data couldn’t be read because it is missing."): what failed, and what to do.
    // "Can’t reach the Mac" only when that is what's known: a press that timed out against a Mac that answered something
    // else a moment ago says it wasn't answered in time.
    nonisolated static func say(_ error: Error) -> String {
        if MacFiles.unreachable(error), let u = error as? URLError {
            let l = Reach.last
            return MacReply.missed(u.code, why: l.why, heard: l.heard)
        }
        if error is DecodingError { return APIError.badResponse.localizedDescription }
        if let u = error as? URLError {
            switch u.code {
            case .cancelled: return "Stopped before the Mac answered. Try again."
            case .badServerResponse, .cannotParseResponse, .zeroByteResource: return "The Mac’s answer was cut off. Try again in a moment."
            case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid, .clientCertificateRejected:
                return "The Mac’s secure link wasn’t trusted. Check that Tailscale is on and signed in, then try again."
            default: return "Couldn’t talk to the Mac. Check Tailscale, then try again."
            }
        }
        return error.localizedDescription
    }
}

enum Format {
    static func bytes(_ b: Double) -> String { String(format: b < 17_179_869_184 ? "%.1f GB" : "%.0f GB", b / 1_073_741_824) }
    static func memory(_ b: Double) -> String { b < 1_073_741_824 ? "\(Int(b / 1_048_576)) MB" : String(format: "%.1f GB", b / 1_073_741_824) }
    static func rate(_ b: Double) -> String {
        if b < 1024 { return "\(Int(b)) B/s" }
        if b < 1_048_576 { return "\(Int(b / 1024)) KB/s" }
        return String(format: "%.1f MB/s", b / 1_048_576)
    }
    static func count(_ n: Int) -> String {
        let d = Double(n)
        if d >= 1e9 { return String(format: "%.1fB", d / 1e9) }
        if d >= 1e6 { return String(format: "%.1fM", d / 1e6) }
        if d >= 1e3 { return "\(n / 1000)K" }
        return "\(n)"
    }
    static func span(_ seconds: Double) -> String {
        let s = Int(max(0, seconds)), d = s / 86400, h = s % 86400 / 3600, m = s % 3600 / 60
        if d > 0 { return "\(d)d \(h)h" }
        return h > 0 ? "\(h)h \(m)m" : (m > 0 ? "\(m)m" : "under 1m")
    }
    // How old a reading is, only once that's worth saying (half an hour): a fresh one needs no "updated just now".
    static func staleAge(ms: Double) -> String? {
        let s = Date().timeIntervalSince1970 - ms / 1000
        return s < 1800 ? nil : span(s) + " ago"
    }
    // The app's one way to say when: "Today, 3:30 AM", "Yesterday, 3:30 AM", "Oct 30, 5:37 PM" (with the year when it
    // isn't this one). Never a raw stamp (Richard, 2026-11-13: "Patched October 30, 2026 @ 17:37:28").
    static func when(_ d: Date) -> String {
        let cal = Calendar.current, time = d.formatted(date: .omitted, time: .shortened)
        if cal.isDateInToday(d) { return "Today, \(time)" }
        if cal.isDateInYesterday(d) { return "Yesterday, \(time)" }
        let sameYear = cal.component(.year, from: d) == cal.component(.year, from: Date())
        let day = sameYear ? d.formatted(.dateTime.month(.abbreviated).day()) : d.formatted(.dateTime.month(.abbreviated).day().year())
        return "\(day), \(time)"
    }
    // OCLP's own stamp ("October 30, 2026 @ 17:37:28"), or the update service's ("2026-11-12 03:30:48").
    static func stamp(_ t: String) -> Date? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        for fmt in ["MMMM d, yyyy '@' HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "MMMM d, yyyy 'at' HH:mm:ss"] { f.dateFormat = fmt; if let d = f.date(from: t.trimmingCharacters(in: .whitespaces)) { return d } }
        return nil
    }
    static func ago(ms: Double) -> String {
        let s = Date().timeIntervalSince1970 - ms / 1000
        return s < 60 ? "just now" : span(s) + " ago"
    }
}

// What's being typed outlives the layout: unfolding rebuilds the tabs.
@MainActor
final class Drafts: ObservableObject {
    static let shared = Drafts()
    @Published var typed = ""
    @Published var macPassword = ""
}
