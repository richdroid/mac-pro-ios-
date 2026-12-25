import Foundation
import SwiftUI
import CryptoKit
import Security
import MediaPlayer
import BackgroundTasks
import AuthenticationServices
import WidgetKit

// Scrobbling his Apple Music listening from the phone, the way Marvis does (Richard, 2026-11-24: "add marvis like last fm
// scrobbling functionality like background and otherwise"). Two ways in:
// - Live, while the app is open: the system music player says what's on and when it plays or pauses; a song is scrobbled
//   once it has played half its length or four minutes (whichever comes first) and is longer than 30 s, stamped with
//   the moment it began; "now playing" is sent as each song starts.
// - Catch-up, for what played while the app was closed: the library keeps each song's play count and when it was last
//   played. On opening and on a background refresh, songs whose count rose since the last look are scrobbled, stamped
//   back from when they were last played. Songs played outside the library (radio, songs not added) can't be seen this
//   way; that's iOS, and the log says nothing about what it can't see.
// Everything sent is first checked against what Last.fm already has around that moment (another scrobbler, a second
// device), so nothing is counted twice. A log of every decision is kept on the phone.
// Writing to Last.fm needs the app's shared secret (baked at signing from ~/.local/state/mac-dash/ship/lastfm-secret,
// never in the repo) and his approval once in Safari; the session key that gives is kept in the Keychain.

// MARK: - Signed calls

enum LFMSecret {
    static var secret: String? { (Bundle.main.infoDictionary?["LastFMSecret"] as? String).flatMap { $0.isEmpty ? nil : $0 } }
    static var key: String? { LastFM.shared.key }
}

enum SessionKeychain {
    private static let service = "local.macpro.LastFM.session"
    static func read() -> (key: String, name: String)? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecReturnAttributes as String: true, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? [String: Any],
              let data = d[kSecValueData as String] as? Data, let key = String(data: data, encoding: .utf8),
              let name = d[kSecAttrAccount as String] as? String else { return nil }
        return (key, name)
    }
    static func write(key: String, name: String) {
        clear()
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: name,
                                kSecValueData as String: Data(key.utf8), kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        SecItemAdd(q as CFDictionary, nil)
    }
    static func clear() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
    }
}

// Last.fm's signed methods: every parameter but `format` sorted by name, joined name-then-value, the secret appended, MD5.
// Sent as a form POST (writes) or a GET (auth.getToken, auth.getSession).
enum LFMSigned {
    static func sign(_ p: [String: String], secret: String) -> String {
        let base = ScrobbleRules.signatureBase(p, secret: secret)
        return Insecure.MD5.hash(data: Data(base.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static func call(_ method: String, _ params: [String: String], post: Bool) async throws -> J {
        guard let key = LFMSecret.key, let secret = LFMSecret.secret else { throw LFMError.noKey }
        var p = params
        p["method"] = method; p["api_key"] = key
        p["api_sig"] = sign(p, secret: secret)
        p["format"] = "json"
        var req: URLRequest
        if post {
            req = URLRequest(url: URL(string: "https://ws.audioscrobbler.com/2.0/")!)
            req.httpMethod = "POST"
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.httpBody = form(p).data(using: .utf8)
        } else {
            var c = URLComponents(string: "https://ws.audioscrobbler.com/2.0/")!
            c.queryItems = p.map { URLQueryItem(name: $0.key, value: $0.value) }
            req = URLRequest(url: c.url!)
        }
        req.timeoutInterval = 20
        let (data, resp) = try await URLSession.shared.data(for: req)
        let j = J(try? JSONSerialization.jsonObject(with: data))
        if let e = j["error"].int { throw LFMError.api(e, j["message"].text) }
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw LFMError.http((resp as? HTTPURLResponse)?.statusCode ?? 0) }
        return j
    }
    private static func form(_ p: [String: String]) -> String { ScrobbleRules.form(p) }
}

// MARK: - His account (web auth)

@MainActor @Observable final class LFMAccount: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = LFMAccount()
    enum State: Equatable { case noSecret, signedOut, waiting, signedIn(String) }
    private(set) var state: State = .signedOut
    private(set) var problem: String?
    // A press that is out asking Last.fm: connecting (before Safari opens), then finishing. Its button says so at once.
    private(set) var busy = false
    @ObservationIgnored private var token: String?
    @ObservationIgnored private var web: ASWebAuthenticationSession?

    override init() {
        super.init()
        refresh()
    }
    func refresh() {
        if let mock = Self.mockState { state = mock; return }
        if LFMSecret.secret == nil || LFMSecret.key == nil { state = .noSecret; return }
        if let s = SessionKeychain.read() { state = .signedIn(s.name); shareSigner() } else if state != .waiting { state = .signedOut }
    }
    // The widget's heart and the "love this song" Shortcut sign their own calls (warden #69/#70): handed what that takes.
    func shareSigner() {
        guard let k = LFMSecret.key, let sec = LFMSecret.secret, let s = SessionKeychain.read() else { return }
        LastFMSigner(key: k, secret: sec, session: s.key).write()
    }
    // The build's shots of each state (-scrobbleState waiting|connected|signedout); the default build has no secret.
    static var mockState: State? {
        guard LastFM.shared.mock else { return nil }
        switch UserDefaults.standard.string(forKey: "scrobbleState") ?? "" {
        case "connected": return .signedIn(LastFM.shared.user)
        case "signedout": return .signedOut
        default: return .noSecret
        }
    }
    var sessionKey: String? { SessionKeychain.read()?.key }
    var signedIn: Bool { if case .signedIn = state { return true }; return false }

    // auth.getToken, his approval on last.fm in Safari, then auth.getSession for the key that lets the app write.
    func connect() {
        guard state != .noSecret, !busy else { return }
        problem = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                let j = try await LFMSigned.call("auth.gettoken", [:], post: false)
                guard let t = j["token"].string, let key = LFMSecret.key else { throw LFMError.shape }
                token = t
                state = .waiting
                let url = URL(string: "https://www.last.fm/api/auth/?api_key=\(key)&token=\(t)")!
                let s = ASWebAuthenticationSession(url: url, callbackURLScheme: LinkScheme.scheme) { [weak self] _, _ in
                    // Approved or closed: either way, ask for the session; if he didn't approve, it says so.
                    Task { @MainActor in await self?.finish() }
                }
                s.presentationContextProvider = self
                s.prefersEphemeralWebBrowserSession = false
                web = s
                if !s.start() { throw LFMError.shape }
            } catch {
                problem = Net.shared.online ? "Last.fm didn't answer. Try again in a moment." : "You're offline. Try again once you're connected."
                state = .signedOut
                refresh()
            }
        }
    }
    // Also tried on coming back to the app while waiting (he may approve in Safari itself).
    func finish() async {
        // Once at a time: Safari's own callback and the app coming back to the front both ask, and the second found the token
        // already spent and wrote "couldn't finish" over a connection that had just been made.
        guard let t = token, !finishing else { return }
        finishing = true; busy = true
        defer { finishing = false; busy = false }
        do {
            let j = try await LFMSigned.call("auth.getsession", ["token": t], post: false)
            guard let key = j["session"]["key"].string, let name = j["session"]["name"].string else { throw LFMError.shape }
            SessionKeychain.write(key: key, name: name)
            token = nil
            state = .signedIn(name)
            shareSigner()
            // Last.fm had ended the connection by itself: what he played until he connected again is his, and goes. Connected
            // for the first time, or after he disconnected: nothing from before is sent.
            if UserDefaults.standard.string(forKey: Self.endedKey) == name { UserDefaults.standard.removeObject(forKey: Self.endedKey); Scrobbler.shared.start() }
            else { Scrobbler.shared.connected() }
        } catch LFMError.api(14, _) {
            problem = "Not approved yet. Tap Connect and choose Yes, allow access."
            state = .signedOut
        } catch {
            problem = "Couldn't finish connecting. Try again."
            state = .signedOut
        }
    }
    @ObservationIgnored private var finishing = false
    // `byHim`: his own press on "disconnect". Otherwise Last.fm said the session is over (9), and whose it was is kept, so
    // connecting again carries on where it stopped.
    func signOut(byHim: Bool = false) {
        if byHim { UserDefaults.standard.removeObject(forKey: Self.endedKey) }
        else if let s = SessionKeychain.read() { UserDefaults.standard.set(s.name, forKey: Self.endedKey) }
        SessionKeychain.clear()
        Loves.shared.signedOut()
        LastFMSigner.clear()
        state = .signedOut
    }
    static let endedKey = "scrobble.ended"
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
        }
    }
}

// MARK: - The log

struct ScrobbleNote: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case scrobbled, nowPlaying, duplicate, tooShort, ignored, queued, failed }
    var id = UUID()
    let at: Double              // when the note was made
    let played: Double          // when the song began
    let artist: String
    let title: String
    let album: String
    var kind: Kind
    var how: String             // "live" or "caught up"
    var detail: String? = nil
}

// PendingScrobble and the rules: LFMScrobbleRules.swift.

// MARK: - The scrobbler

@MainActor @Observable final class Scrobbler {
    static let shared = Scrobbler()
    static let refreshID = "local.macpro.LastFM.scrobble"

    // His switch (Settings in the scrobbling hub). On by default once he has connected.
    var enabled: Bool {
        // Switched on again: nothing played while it was off is sent (function-audit-1214 S2: catch-up scrobbled every play
        // of the switched-off days), as connected() starts from the counts as they stand.
        didSet { UserDefaults.standard.set(enabled, forKey: "scrobble.on"); if enabled, !oldValue { connected() } else if !enabled { stop() } }
    }
    private(set) var log: [ScrobbleNote] = []
    private(set) var queue: [PendingScrobble] = []
    // As last known until iOS answers: asking it is a trip to another process (run 180: 145 of the 163 samples in
    // Scrobbler.init, on the main thread as the app opened, up to 60 ms each launch), so it is asked off the main thread.
    private(set) var library = MPMediaLibraryAuthorizationStatus(rawValue: UserDefaults.standard.integer(forKey: "scrobble.library")) ?? .notDetermined {
        didSet { if library != oldValue { UserDefaults.standard.set(library.rawValue, forKey: "scrobble.library") } }
    }
    private nonisolated static func permission() async -> MPMediaLibraryAuthorizationStatus { MPMediaLibrary.authorizationStatus() }
    // The log and the counts, written in order off the main thread (FileLane, LFMScrobbleRules.swift); the queue never waits for it.
    @ObservationIgnored private let lane = FileLane("scrobble.files")
    @ObservationIgnored private var fronted = false
    private(set) var lastCatchUp: Date?
    private(set) var sending = false
    @ObservationIgnored private var catching = false
    // The song the system player has on, as the scrobbler tracks it.
    private(set) var live: Live?

    // The rules for it (LivePlay): LFMScrobbleRules.swift.
    typealias Live = LivePlay

    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var player: MPMusicPlayerController?
    private let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    private var logFile: URL { dir.appendingPathComponent(LastFM.shared.mock ? "scrobble-log-mock.json" : "scrobble-log.json") }
    private var queueFile: URL { dir.appendingPathComponent("scrobble-queue.json") }
    private var countsFile: URL { dir.appendingPathComponent("scrobble-counts.json") }

    init() {
        enabled = UserDefaults.standard.object(forKey: "scrobble.on") as? Bool ?? true
        if let d = try? Data(contentsOf: logFile), let l = try? JSONDecoder().decode([ScrobbleNote].self, from: d) { log = l }
        if let d = try? Data(contentsOf: queueFile), let q = try? JSONDecoder().decode([PendingScrobble].self, from: d) { queue = q }
        lastCatchUp = UserDefaults.standard.object(forKey: "scrobble.caught") as? Date
        if LastFM.shared.mock, case .signedIn = LFMAccount.mockState { log = Self.mockLog(); lastCatchUp = Clock.now.addingTimeInterval(-240) }
        // The build's shot of the queue (-mockQueue YES): three plays waiting, Last.fm away for a while.
        if LastFM.shared.mock, UserDefaults.standard.bool(forKey: "mockQueue"), let first = log.first {
            let now = Int(Clock.now.timeIntervalSince1970)
            queue = (0..<3).map { k in PendingScrobble(artist: first.artist, title: k == 0 ? first.title : "\(first.title) (\(["live", "demo"][k - 1]))", album: first.album,
                                                       albumArtist: first.artist, started: now - 3600 + k * 240, duration: 210, how: "caught up", item: UInt64(900 + k)) }
            retryAt = Clock.now.addingTimeInterval(600)
        }
    }

    var ready: Bool { enabled && LFMAccount.shared.signedIn && !LastFM.shared.mock }

    // MARK: Lifecycle

    // Registered once, before the app finishes launching (BGTaskScheduler's rule).
    nonisolated static func registerBackground() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshID, using: nil) { task in
            guard let task = task as? BGAppRefreshTask else { task.setTaskCompleted(success: false); return }
            // iOS is always told it is over, once: a question still out when the time ran out answered too late, and an
            // app that overruns is ended and given fewer refreshes.
            let over = OnceFlag()
            let work = Task { @MainActor in
                // The next one asked for first: iOS ending this one half way must not be the last there ever is.
                Scrobbler.shared.schedule()
                await Scrobbler.shared.catchUp()
                await Scrobbler.shared.flush()
                Scrobbler.shared.glance()
                Scrobbler.shared.lane.drain(); WidgetLane.drain()
                // What was just sent shows on the Home Screen now, not at the widgets' next half-hourly reload (12-09).
                WidgetCenter.shared.reloadAllTimelines()
                if over.first() { task.setTaskCompleted(success: true) }
            }
            task.expirationHandler = { work.cancel(); if over.first() { task.setTaskCompleted(success: false) } }
        }
    }
    func schedule() {
        guard ready else { return }
        let r = BGAppRefreshTaskRequest(identifier: Self.refreshID)
        r.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(r)
    }

    // The app came to the front.
    func start() {
        fronted = true
        Task {
            let s = await Self.permission()
            if s != library { library = s }
            // Gone to the back while iOS answered: stop() has already closed the watch, so none is begun.
            guard fronted, ready, s == .authorized else { return }
            // Waiting only because the phone had no network last time (no failure of Last.fm's is counted then): tried at once.
            if failures == 0 { retryAt = nil; UserDefaults.standard.removeObject(forKey: "scrobble.retryAt") }
            watch()
            await catchUp()
            await flush()
        }
    }
    // The app went to the back: what's played so far is counted where it stands, and a refresh is asked for.
    func stop() {
        fronted = false
        if var l = live { l.pause(at: Date()); l.lapsed = true; live = l }
        ticker?.cancel(); ticker = nil
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        player?.endGeneratingPlaybackNotifications()
        player = nil
        schedule()
        // The app may be closed from here on: what the lane still holds is written before it is.
        lane.drain()
    }
    func connected() {
        UserDefaults.standard.removeObject(forKey: LFMAccount.endedKey)
        // Nothing from before he connected is sent: the library's counts as they stand now are the starting point.
        Task {
            await snapshotCounts()
            markCaughtUp(Date())
            start()
        }
    }
    func askLibrary() {
        MPMediaLibrary.requestAuthorization { s in
            Task { @MainActor in
                Scrobbler.shared.library = s
                if s == .authorized { Scrobbler.shared.connected() }
            }
        }
    }

    // MARK: Live

    private func watch() {
        guard player == nil else { return }
        let p = MPMusicPlayerController.systemMusicPlayer
        player = p
        p.beginGeneratingPlaybackNotifications()
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: .MPMusicPlayerControllerNowPlayingItemDidChange, object: p, queue: .main) { _ in
            MainActor.assumeIsolated { Scrobbler.shared.itemChanged() }
        })
        observers.append(nc.addObserver(forName: .MPMusicPlayerControllerPlaybackStateDidChange, object: p, queue: .main) { _ in
            MainActor.assumeIsolated { Scrobbler.shared.stateChanged() }
        })
        itemChanged()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                self?.tick()
                // What waits goes when the hub says it will ("trying again at 9:41"), not with the next song that counts.
                if let self, ScrobbleRules.due(self.queue, retryAt: self.retryAt, now: Date()) { await self.flush() }
            }
        }
    }

    private func itemChanged() {
        guard let p = player else { return }
        // The same song announced again without starting over (a resume, a route change): nothing ends.
        // A catalog or radio song may have no library ID (0): then it's the same only with the same title (function-audit-1214
        // S12: a skip in the first seconds kept the old title, and the next song was scrobbled under it).
        if let l = live, let it = p.nowPlayingItem, l.isSame(item: it.persistentID, title: it.title, position: p.currentPlaybackTime) { stateChanged(); return }
        // The song that was on ends here: it was sent already if it counted.
        if let l = live, !l.sent {
            if l.counts { enqueue(l, how: "live"); Task { await flush() } }
            // One that played on in the back isn't "skipped": catch-up sends it if it finished (S10).
            else if ready, let why = l.skipNote(at: Date()) {
                note(ScrobbleNote(at: Date().timeIntervalSince1970, played: l.started.timeIntervalSince1970, artist: l.artist, title: l.title, album: l.album,
                                  kind: .tooShort, how: "live", detail: why))
            }
            // It went on in the back for a part the app never heard, and has ended with the app in front: if it finished, the
            // library knows it in a moment, and it is sent now rather than the next time he opens the app.
            else if l.lapsed { Task { try? await Task.sleep(nanoseconds: 5_000_000_000); if fronted { await catchUp(); await flush() } } }
        }
        guard let it = p.nowPlayingItem, let title = it.title, let artist = it.artist ?? it.albumArtist else { live = nil; handOff(); Store.shared.clearLocal(); return }
        let playing = p.playbackState == .playing
        live = Live(item: it.persistentID, artist: artist, title: title, album: it.albumTitle ?? "", albumArtist: it.albumArtist ?? "",
                    duration: ScrobbleRules.seconds(it.playbackDuration), started: Date().addingTimeInterval(-ScrobbleRules.seconds(p.currentPlaybackTime)),
                    since: playing ? Date() : nil, position: p.currentPlaybackTime, base: it.playCount)
        if playing { nowPlaying() }
        handOff(item: it)
        // On screen now, before any round trip (study 2026-12-02, item 1).
        if let l = live { Store.shared.local(artist: l.artist, title: l.title, album: l.album, playing: playing, started: l.started, duration: l.duration) }
    }
    private func stateChanged() {
        guard let p = player, var l = live else { return }
        if p.playbackState == .playing {
            l.resume(at: Date())
            live = l
            nowPlaying()
        } else {
            l.pause(at: Date())
            live = l
        }
        handOff(item: p.nowPlayingItem)
        Store.shared.local(artist: l.artist, title: l.title, album: l.album, playing: p.playbackState == .playing, started: l.started, duration: l.duration)
    }
    private func tick() {
        guard let p = player, var l = live else { return }
        switch l.step(position: p.currentPlaybackTime, playing: p.playbackState == .playing, now: Date()) {
        case .none:
            live = l
        case .counted:
            live = l
            enqueue(l, how: "live")
            Task { await flush() }
        case .restarted(let old):
            if !old.sent, old.counts { enqueue(old, how: "live") }
            live = l
            nowPlaying()
        }
    }
    private func nowPlaying() {
        guard ready, var l = live, let sk = LFMAccount.shared.sessionKey else { return }
        guard l.announceDue(at: Date()) else { return }
        l.announced = Date(); live = l
        var p = ["artist": l.artist, "track": l.title, "sk": sk]
        if !l.album.isEmpty { p["album"] = l.album }
        if l.duration > 0 { p["duration"] = "\(Int(l.duration))" }
        Task { [l, p] in
            if (try? await LFMSigned.call("track.updatenowplaying", p, post: true)) != nil {
                self.note(ScrobbleNote(at: Date().timeIntervalSince1970, played: l.started.timeIntervalSince1970, artist: l.artist, title: l.title, album: l.album, kind: .nowPlaying, how: "live"))
            }
        }
    }

    private func enqueue(_ l: Live, how: String) {
        let p = PendingScrobble(artist: l.artist, title: l.title, album: l.album, albumArtist: l.albumArtist, started: Int(l.started.timeIntervalSince1970),
                                duration: l.duration > 0 ? Int(l.duration) : nil, how: how, item: l.item)
        guard !ScrobbleRules.queued(queue, item: p.item, started: p.started) else { return }
        queue.append(p)
        saveQueue()
        // This play is in the counts now: the next catch-up never finds it again, whatever a pause or a seek did to the
        // library's last-played time (function-audit-1214 S1: a paused song was scrobbled live and again by catch-up).
        if how == "live" {
            // (After the queue, which is on disk by now: closed between the two, the play is in the queue and catch-up, finding
            // its count risen, sees it there.)
            let (item, base, url) = (l.item, l.base, countsFile)
            lane.step { PlayCounts.countLive(item, base: base, url) }
        }
    }

    // MARK: Catch-up from the library

    private nonisolated static func readLibrary() -> [LibraryPlay] {
        (MPMediaQuery.songs().items ?? []).compactMap { it in
            guard it.playCount > 0, let t = it.title, let a = it.artist ?? it.albumArtist else { return nil }
            return LibraryPlay(id: it.persistentID, plays: it.playCount, last: it.lastPlayedDate, artist: a, title: t,
                               album: it.albumTitle ?? "", albumArtist: it.albumArtist ?? "", duration: ScrobbleRules.seconds(it.playbackDuration))
        }
    }
    private func snapshotCounts() async {
        guard await Self.permission() == .authorized else { return }
        let items = await Task.detached(priority: .utility) { Self.readLibrary() }.value
        saveCounts(Dictionary(items.map { ($0.id, $0.plays) }) { a, _ in a })
    }
    private func saveCounts(_ c: [UInt64: Int]) { let url = countsFile; lane.step { PlayCounts.write(c, url) } }
    private func markCaughtUp(_ d: Date) { lastCatchUp = d; UserDefaults.standard.set(d, forKey: "scrobble.caught") }

    // Songs whose play count rose since the last look: one scrobble per new play, the newest stamped back from when it
    // was last played by its length, earlier ones a length apart before it. Last.fm takes nothing older than 14 days.
    func catchUp() async {
        // One look at a time: two begun together (coming forward, a lapsed watch, iOS's refresh) read the same counts.
        guard ready, !catching else { return }
        catching = true
        defer { catching = false }
        guard await Self.permission() == .authorized else { return }
        // Read after everything the lane was given, so a play counted live a moment ago is in it.
        let url = countsFile
        let before = await lane.value { PlayCounts.read(url) }
        guard !before.isEmpty else { await snapshotCounts(); markCaughtUp(Date()); return }
        let items = await Task.detached(priority: .utility) { Self.readLibrary() }.value
        // iOS hasn't opened the library yet (just after a restart): not an answer. Kept as one, it emptied the counts, and the
        // next look took a fresh start: everything played since the last was never sent.
        guard !items.isEmpty else { return }
        // Not twice what the live watch already queued or sent.
        let sent = log.filter { $0.kind == .scrobbled || $0.kind == .duplicate }.map { (artist: $0.artist, title: $0.title, started: Int($0.played)) }
        let found = ScrobbleRules.caughtUp(items, before: before, now: Date(), queue: queue, sent: sent)
        queue.append(contentsOf: found)
        saveQueue()
        saveCounts(ScrobbleRules.counts(kept: before, read: items))
        markCaughtUp(Date())
    }

    // MARK: Sending

    // What's waiting, checked against Last.fm's own list around those moments, sent fifty at a time.
    func flush() async {
        guard ready, !sending, !queue.isEmpty, LFMAccount.shared.sessionKey != nil else { return }
        // Backing off after a failure (function-audit-1214 S4): every live scrobble asked again 5 s later.
        if let r = retryAt, r > Date() { return }
        sending = true
        defer { sending = false }
        // Every batch in this one go (S3: only the first 50 went per trigger), oldest first, while each makes progress.
        while ready, let sk = LFMAccount.shared.sessionKey {
            let batch = ScrobbleRules.batch(queue, now: Int(Date().timeIntervalSince1970))
            guard !batch.isEmpty, await send(batch, sk) else { break }
            sentFrom = ScrobbleRules.recheckFrom(batch, current: sentFrom)
        }
        // Backdated plays (catch-up) land behind newer ones the phone already keeps: that stretch is read again so the
        // history, streak and charts have them (function-audit-1214 S5).
        if let from = sentFrom { sentFrom = nil; Task { await HistorySync.shared.recheck(since: from - 1) } }
    }
    @ObservationIgnored private var sentFrom: Int?
    // When a failed send is tried again (shown in the log's "waiting" list), observed so the line updates.
    private(set) var retryAt: Date? = UserDefaults.standard.object(forKey: "scrobble.retryAt") as? Date
    // "send now" (warden #96): the back-off waived, everything waiting sent at once. True once nothing that may go is left:
    // Last.fm took it (or said it has it), never merely asked.
    func sendNow() async -> Bool {
        if LastFM.shared.mock { return await mockSend() }
        // A send already under way is waited for, not mistaken for one that failed.
        var waits = 0
        while sending, waits < 150 { try? await Task.sleep(nanoseconds: 200_000_000); waits += 1 }
        retryAt = nil; UserDefaults.standard.removeObject(forKey: "scrobble.retryAt")
        await flush()
        return ScrobbleRules.batch(queue, now: Int(Date().timeIntervalSince1970)).isEmpty
    }
    // The build's film of it: a second's wait, then taken, or (-mockSendFail YES) not.
    private func mockSend() async -> Bool {
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        if UserDefaults.standard.bool(forKey: "mockSendFail") { retryAt = Clock.now.addingTimeInterval(600); return false }
        let now = Clock.now.timeIntervalSince1970
        for p in queue.sorted(by: { $0.started < $1.started }) {
            log.insert(ScrobbleNote(at: now, played: Double(p.started), artist: p.artist, title: p.title, album: p.album, kind: .scrobbled, how: p.how), at: 0)
        }
        queue = []; retryAt = nil
        return true
    }
    @ObservationIgnored private var failures = UserDefaults.standard.integer(forKey: "scrobble.failures")
    private func failed(_ e: Error) {
        if let u = e as? URLError, ScrobbleRules.phoneSide(u.code.rawValue) {
            // No network: a minute, however many times (and at once when the app is next opened).
            retryAt = Date().addingTimeInterval(ScrobbleRules.phoneWait)
        } else {
            failures += 1
            retryAt = Date().addingTimeInterval(ScrobbleRules.backoff(attempt: failures))
        }
        UserDefaults.standard.set(failures, forKey: "scrobble.failures"); UserDefaults.standard.set(retryAt, forKey: "scrobble.retryAt")
    }
    private func succeeded() {
        guard failures > 0 || retryAt != nil else { return }
        failures = 0; retryAt = nil
        UserDefaults.standard.removeObject(forKey: "scrobble.failures"); UserDefaults.standard.removeObject(forKey: "scrobble.retryAt")
    }
    private static func key(_ p: PendingScrobble) -> String { "\(p.item)|\(p.started)" }

    // One call's worth, checked against Last.fm's own list around those moments first. True when the queue moved on.
    private func send(_ batch: [PendingScrobble], _ sk: String) async -> Bool {
        let lo = (batch.map(\.started).min() ?? 0) - 900, hi = (batch.map(\.started).max() ?? 0) + 900
        // What Last.fm already has then (another scrobbler, a second device): never counted twice. All of it: fifty plays caught
        // up can span days, and only the newest two hundred of those days were looked at, so the oldest went out unseen.
        var there: [(artist: String, title: String, uts: Int)] = []
        var page = 1, pages = 1
        while page <= pages, page <= 20 {
            do {
                let j = try await LastFM.shared.call("user.getrecenttracks", ["from": "\(lo)", "to": "\(hi)", "limit": "200", "page": "\(page)"], keep: false)
                there += j["recenttracks"]["track"].array.compactMap { t in
                    guard let u = t["date"]["uts"].int else { return nil }
                    return (t["artist"]["#text"].string ?? t["artist"].text, t["name"].text, u)
                }
                pages = j["recenttracks"]["@attr"]["totalPages"].int ?? 1
                page += 1
            } catch {
                let code: Int? = { if case LFMError.api(let c, _) = error { return c }; return nil }()
                guard !ScrobbleRules.waitsForTheLook(apiCode: code) else { failed(error); return false }
                break
            }
        }
        var out: [PendingScrobble] = []
        for p in batch {
            if ScrobbleRules.alreadyThere(p, there) {
                note(ScrobbleNote(at: Date().timeIntervalSince1970, played: Double(p.started), artist: p.artist, title: p.title, album: p.album, kind: .duplicate, how: p.how, detail: "Already on Last.fm"))
            } else { out.append(p) }
        }
        var done = Set(batch.map(Self.key))
        var held: [String: Int] = [:]
        if !out.isEmpty {
            do {
                try await scrobble(out, sk, held: &held)
                succeeded()
            } catch {
                let code: Int? = { if case LFMError.api(let c, _) = error { return c }; return nil }()
                switch ScrobbleRules.failure(apiCode: code) {
                case .reauth:
                    // The session was revoked on last.fm: connect again; nothing is lost from the queue.
                    LFMAccount.shared.signOut()
                    return false
                case .retry:
                    // Offline, Last.fm away or busy, rate-limited: kept, tried again after a growing wait.
                    failed(error)
                    return false
                case .isolate:
                    // One bad scrobble fails the whole call: each alone, and only the one Last.fm refuses is let go.
                    for (i, p) in out.enumerated() {
                        do { try await scrobble([p], sk, held: &held); succeeded() }
                        catch {
                            let c: Int? = { if case LFMError.api(let c, _) = error { return c }; return nil }()
                            if ScrobbleRules.failure(apiCode: c) == .isolate {
                                note(ScrobbleNote(at: Date().timeIntervalSince1970, played: Double(p.started), artist: p.artist, title: p.title, album: p.album, kind: .failed, how: p.how, detail: "Not taken by Last.fm"))
                            } else {
                                // Last.fm away again: this one and the rest stay queued.
                                for q in out[i...] { done.remove(Self.key(q)) }
                                if c == 9 { LFMAccount.shared.signOut() } else { failed(error) }
                                break
                            }
                        }
                    }
                }
            }
        }
        // Held for tomorrow (the daily limit): kept, with the time it may go again.
        for (k, until) in held {
            done.remove(k)
            if let i = queue.firstIndex(where: { Self.key($0) == k }) { queue[i].notBefore = until }
        }
        if !done.isEmpty || !held.isEmpty {
            queue.removeAll { done.contains(Self.key($0)) }
            saveQueue()
            // A new scrobble changes his figures: the store's next look picks it up.
            WidgetCenter.shared.reloadTimelines(ofKind: "now")
        }
        return !done.isEmpty
    }
    private func scrobble(_ send: [PendingScrobble], _ sk: String, held: inout [String: Int]) async throws {
        var params = ["sk": sk]
        for (i, p) in send.enumerated() {
            params["artist[\(i)]"] = p.artist; params["track[\(i)]"] = p.title; params["timestamp[\(i)]"] = "\(p.started)"
            if !p.album.isEmpty { params["album[\(i)]"] = p.album }
            if !p.albumArtist.isEmpty, p.albumArtist != p.artist { params["albumArtist[\(i)]"] = p.albumArtist }
            if let d = p.duration { params["duration[\(i)]"] = "\(d)" }
        }
        let j = try await LFMSigned.call("track.scrobble", params, post: true)
        let results = j["scrobbles"]["scrobble"].array
        let now = Int(Date().timeIntervalSince1970)
        for (i, p) in send.enumerated() {
            let r = i < results.count ? results[i] : J(nil)
            let code = r["ignoredMessage"]["code"].int ?? 0
            if code == 0 {
                note(ScrobbleNote(at: Date().timeIntervalSince1970, played: Double(p.started), artist: p.artist, title: p.title, album: p.album, kind: .scrobbled, how: p.how))
            } else {
                let v = ScrobbleRules.ignored(code, now: now)
                if let u = v.keepUntil { held[Self.key(p)] = u }
                note(ScrobbleNote(at: Date().timeIntervalSince1970, played: Double(p.started), artist: p.artist, title: p.title, album: p.album, kind: .ignored, how: p.how, detail: v.why))
            }
        }
    }

    // Two plays of one song closer than this are one play: half its length, at least 90 s. A live scrobble and the
    // library's later count of the same play land seconds apart; the same song played twice in a row lands a length apart.
    nonisolated static func window(_ duration: Int?) -> Int { ScrobbleRules.window(duration) }
    nonisolated static func norm(_ s: String) -> String { ScrobbleRules.norm(s) }

    private func note(_ n: ScrobbleNote) {
        // Last.fm has it now: the app shows it now, not at the next 12 s poll.
        if n.kind == .nowPlaying || n.kind == .scrobbled { Task { await Store.shared.refresh() } }
        log.insert(n, at: 0)
        if log.count > 400 { log.removeLast(log.count - 400) }
        let all = log
        lane.write(logFile) { try? JSONEncoder().encode(all) }
    }
    // Written there and then, before anything else says its plays are dealt with (FileLane, LFMScrobbleRules.swift).
    private func saveQueue() { if let d = try? JSONEncoder().encode(queue) { try? d.write(to: queueFile, options: .atomic) } }

    // What the log says today.
    var todayCount: Int {
        let start = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        return log.filter { $0.kind == .scrobbled && $0.at >= start }.count
    }

    // MARK: The widget's song

    // The song the system player has on, handed to the now-playing widget (the Keychain group the signing gives both),
    // with its cover small and his figures with it once known.
    private func handOff(item: MPMediaItem? = nil) {
        guard let l = live else {
            WidgetLane.run { PlayingFacts.clear(); return true }; return
        }
        handOff(l, item: item, playing: player?.playbackState == .playing)
    }
    private func handOff(_ l: Live, item: MPMediaItem?, playing: Bool) {
        var f = PlayingFacts(at: Date().timeIntervalSince1970, title: l.title, artist: l.artist, album: l.album, started: l.started.timeIntervalSince1970,
                             duration: l.duration, playing: playing)
        // The widget's own heart first, so its newer word is never written over with an older one.
        Loves.shared.absorb()
        f.loved = Loves.shared.loved(l.artist, l.title, fallback: Loves.known(l.artist, l.title))
        f.lovedAt = Loves.shared.pressed(l.artist, l.title)
        // The name that love is under, for the widget's heart and "Love this song": the heart shown is that love, so what
        // they send must reach it (an artist with more than one spelling on Last.fm; nearly always nil).
        let under = Loves.name(l.artist, l.title)
        f.loveArtist = under.lowercased() == l.artist.lowercased() ? nil : under
        if let art = item?.artwork?.image(at: CGSize(width: 240, height: 240)) {
            f.cover = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 240)).jpegData(withCompressionQuality: 0.72) { _ in art.draw(in: CGRect(x: 0, y: 0, width: 240, height: 240)) }
        }
        let base = f
        WidgetLane.run {
            // The same song still on (a pause, a resume): the figures already known stay with it.
            var f = base
            if let was = PlayingFacts.read(), was.title == f.title, was.artist == f.artist { f.listeners = was.listeners; f.scrobbles = was.scrobbles; f.yours = was.yours }
            return f.write()
        }
        // Last.fm's figures for it: everyone's listeners and his plays.
        Task {
            guard let j = try? await LastFM.shared.call("track.getinfo", ["artist": l.artist, "track": l.title, "autocorrect": "1"], fresh: 3600) else { return }
            // Into what is there now, never the copy taken before the wait: a heart pressed meanwhile (here or on the widget)
            // stays as pressed, and another song that has come on keeps its own figures.
            let listeners = j["track"]["listeners"].int, everyone = j["track"]["playcount"].int, yours = j["track"]["userplaycount"].int
            WidgetLane.run {
                guard var g = PlayingFacts.read(), g.title == base.title, g.artist == base.artist else { return false }
                g.listeners = listeners; g.scrobbles = everyone; g.yours = yours
                return g.write()
            }
        }
    }

    // A background refresh: the song on at this moment, for the now-playing widget, which otherwise shows the last song the
    // app itself saw until he opens it. Nothing on: what was on is over.
    func glance() {
        guard !fronted, library == .authorized else { return }
        let p = MPMusicPlayerController.systemMusicPlayer
        guard p.playbackState == .playing, let it = p.nowPlayingItem, let title = it.title, let artist = it.artist ?? it.albumArtist else {
            WidgetLane.run { if PlayingFacts.read() != nil { PlayingFacts.clear() }; return false }
            return
        }
        handOff(Live(item: it.persistentID, artist: artist, title: title, album: it.albumTitle ?? "", albumArtist: it.albumArtist ?? "",
                     duration: ScrobbleRules.seconds(it.playbackDuration), started: Date().addingTimeInterval(-ScrobbleRules.seconds(p.currentPlaybackTime)), since: Date()), item: it, playing: true)
    }

    // MARK: The build's log

    private static func mockLog() -> [ScrobbleNote] {
        let now = Clock.now.timeIntervalSince1970
        let songs = Array(Store.shared.recent.prefix(14))
        var out: [ScrobbleNote] = []
        for (i, s) in songs.enumerated() {
            let kind: ScrobbleNote.Kind = i == 3 ? .duplicate : i == 7 ? .tooShort : i == 10 ? .ignored : .scrobbled
            let detail: String? = i == 3 ? "Already on Last.fm" : i == 7 ? "Skipped before half way" : i == 10 ? "Too old for Last.fm" : nil
            let played = s.date?.timeIntervalSince1970 ?? now - Double(i) * 220
            out.append(ScrobbleNote(at: played + 200, played: played, artist: s.artist, title: s.title, album: s.album, kind: kind,
                                    how: i % 4 == 2 ? "caught up" : "live", detail: detail))
        }
        if let first = songs.first {
            out.insert(ScrobbleNote(at: now, played: now - 40, artist: first.artist, title: first.title, album: first.album, kind: .nowPlaying, how: "live"), at: 0)
        }
        return out
    }
}
