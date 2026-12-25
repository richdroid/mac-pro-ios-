import Foundation
import CryptoKit
import CoreGraphics

// Last.fm's JSON is loose: numbers come as strings, a list of one comes as a bare object, text hides under "#text" and
// attributes under "@attr". J reads it the forgiving way, so a reply that changes shape never crashes a screen.
struct J {
    let v: Any?
    init(_ v: Any?) { self.v = v }
    subscript(_ k: String) -> J { J((v as? [String: Any])?[k]) }
    subscript(_ i: Int) -> J { let a = array; return i < a.count ? a[i] : J(nil) }
    var string: String? {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        if let d = v as? [String: Any], let t = d["#text"] { return J(t).string }
        return nil
    }
    var text: String { string ?? "" }
    var int: Int? { if let n = v as? NSNumber { return n.intValue }; return string.flatMap { Int($0) } }
    var bool: Bool { if let b = v as? Bool { return b }; return ["1", "true"].contains(string ?? "") }
    // A list of one arrives as the object itself.
    var array: [J] {
        if let a = v as? [Any] { return a.map(J.init) }
        if v is [String: Any] { return [self] }
        return []
    }
    var exists: Bool { v != nil && !(v is NSNull) }
}

// One clock for the whole app. In the build's mock it's evening, so the shots show a lived-in day whatever hour CI runs.
enum Clock {
    static let launched = Date()
    static var offset: TimeInterval = 0
    static var now: Date { Date().addingTimeInterval(offset) }
    static func pinEvening() {
        let cal = Calendar.current
        var c = cal.dateComponents([.year, .month, .day], from: Date())
        c.hour = 21; c.minute = 40
        if let evening = cal.date(from: c) { offset = evening.timeIntervalSince(Date()) }
    }
}

// Replies kept on disk, so every screen opens on the last thing it showed, at once, and asks again behind it.
enum DiskCache {
    static let dir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("lastfm", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    static func key(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined().prefix(32).description }
    static func url(_ k: String) -> URL { dir.appendingPathComponent(key(k)) }
    static func read(_ k: String) -> (Data, Date)? {
        let u = url(k)
        guard let d = try? Data(contentsOf: u) else { return nil }
        let when = (try? FileManager.default.attributesOfItem(atPath: u.path)[.modificationDate] as? Date) ?? .distantPast
        return (d, when)
    }
    static func write(_ k: String, _ d: Data) { try? d.write(to: url(k), options: .atomic) }
}

enum LFMError: Error { case noKey, http(Int), api(Int, String), shape }

// Which calls go first (study 2026-12-02, item 5: one queue in arrival order put his tap's call ten slots, 2.2 s, behind
// the history read and the length fill). Interactive: the screen in front, a tap, a refresh: out within one slot.
// Background: the history pages, lengths, discover's seeds, friends: only in slots the interactive lane leaves free, and
// never within a second of a touch.
enum Lane: Sendable { case interactive, background }
// When a finger last came down (MotionProbe's watcher), for the background lane.
final class TouchClock: @unchecked Sendable {
    static let shared = TouchClock()
    private let lock = NSLock()
    private var last = Date.distantPast
    private var down = 0
    // The current (or last) press, in the touches' own hardware times (ProcessInfo uptime) and the finger's travel on the
    // glass in window points: a hold is a finger still on the glass for half a second, whatever the content under it did
    // (run 134 gate: a slow scroll or a pivot swipe carried the item with the finger and opened the pin menu; a tap queued
    // behind a busy main thread read as a hold and began Start's edit state).
    private var downAt: TimeInterval = 0
    private var upAt: TimeInterval?
    private var origin = CGPoint.zero
    // Where the finger came down, in window points (W8 Start's tile tilt reads it at the press).
    var downPoint: CGPoint { lock.lock(); defer { lock.unlock() }; return origin }
    private var travel: CGFloat = 0
    // The longest the main thread went without a turn while this press was down (and how late its first touch came in):
    // on a busy main thread a tap's lift or a pan's travel sits queued while the clock runs, and the press reads as a hold
    // (run 140's slow host: taps began Start's edit state, a pan showed the pin menu). A press measured across a stall of
    // more than 0.3 s is never trusted as a hold: he holds again, rather than a tap or a pan doing the wrong thing.
    private var gap: TimeInterval = 0
    private var beatAt: TimeInterval = 0
    private var beat: Timer?
    static let stallLimit: TimeInterval = 0.3
    func touched(at t: TimeInterval = ProcessInfo.processInfo.systemUptime, _ p: CGPoint = .zero) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock(); last = Date()
        // A lift never seen (the watcher reset mid-touch) never leaves a finger counted for good.
        if down > 0, t - downAt > 20 { down = 0 }
        let first = down == 0
        if first { downAt = t; upAt = nil; origin = p; travel = 0; gap = max(0, now - t); beatAt = now } else { travel = .infinity }
        down += 1; lock.unlock()
        if first, Thread.isMainThread { startBeat(); MainActor.assumeIsolated { W8Pressed.touch(p); Ahead.touch(p) } }
    }
    // A main-run-loop tick every 50 ms while a finger is down, timing the main thread's turns.
    private func startBeat() {
        beat?.invalidate()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] tm in
            guard let self else { tm.invalidate(); return }
            let now = ProcessInfo.processInfo.systemUptime
            self.lock.lock()
            self.gap = max(self.gap, now - self.beatAt); self.beatAt = now
            let done = self.down == 0
            self.lock.unlock()
            if done { tm.invalidate() }
        }
        RunLoop.main.add(timer, forMode: .common)
        beat = timer
    }
    func moved(_ p: CGPoint) {
        lock.lock(); travel = max(travel, hypot(p.x - origin.x, p.y - origin.y)); let far = travel > 8; lock.unlock()
        // A pan, not a press: what was pressed comes up at once.
        if far, Thread.isMainThread { MainActor.assumeIsolated { W8Pressed.letGo() } }
    }
    func lifted(at t: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock(); down = max(0, down - 1)
        if down == 0 { upAt = t; gap = max(gap, now - beatAt, now - t) }
        lock.unlock()
        if Thread.isMainThread { MainActor.assumeIsolated { W8Pressed.letGo() } }
    }
    // A real hold: one finger, still on the glass (or lifted) at least `minimum` after it came down, moved under 10 pt, timed
    // on a main thread that kept up (no stall over 0.3 s while it was down, nor since the last tick).
    func held(_ minimum: TimeInterval = 0.5) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        let end = upAt ?? now
        let g = upAt == nil ? max(gap, now - beatAt) : gap
        // Lifted, the press's length is the touches' own timestamps, true whatever the main thread did meanwhile, so a stall
        // no longer turns a real hold into a tap (run 157 start-edit-open: a 1.16 s hold opened the tile). Still down, the
        // main thread must have kept up, or a late tick would read a tap in progress as a hold.
        if upAt != nil { return downAt > 0 && end - downAt >= minimum && travel < 8 }
        return downAt > 0 && end - downAt >= minimum && travel < 8 && g <= Self.stallLimit
    }
    // A hold confirmed once the main thread has caught up: checked now, and again a beat later (0.12 s, then one more turn of
    // the main queue) with whatever touches UIKit delivered meanwhile; the same press must still be a still hold.
    @MainActor func confirmHold(_ minimum: TimeInterval = 0.5, _ go: @escaping @MainActor () -> Void) {
        guard held(minimum) else { return }
        let at = press.at
        lock.lock(); let taken = tapped == at; if !taken { confirming = at }; lock.unlock()
        guard !taken else { return }
        // 0.2 s more for any travel of this press to be read (run 153 home-open-pan 101.9 s: a slow drag that had gone 8 pt at
        // 0.66 s opened the menu, then went on; WP7's Hold came at about a second anyway).
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.confirmTime) {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.lock.lock(); let taken = self.tapped == at; if self.confirming == at { self.confirming = 0 }; self.lock.unlock()
                    // Its lift was already taken as the tap (liftIsHolds): no menu after the page has opened.
                    guard !taken, self.press.at == at, self.held(minimum) else { return }
                    go()
                }
            }
        }
    }
    // Whether the lift of this press is a hold's (the tap opens nothing) or the tap itself. Run 185, second review (O2,
    // press-artist-open 14.9 s: a 0.51 s press on a row, then no page and no menu for 17 s; press-tile-open 62.0 s: 0.87 s
    // on a tile, no page and no edit state): every tap asked `held()`, which says hold from half a second by the touch's
    // own times, while the hold itself comes from SwiftUI's long press 0.2 s later still, or never when the main thread was
    // behind; between the two nothing answered. Now one rule, by the touch's own times: a lift before the hold was due to
    // show (0.5 s + the 0.2 s it is confirmed over) is the tap, and the hold still waiting is dropped; from then on the
    // lift is the hold's, if a hold is in fact on its way; a press no hold ever claimed is a tap however long it was.
    private var confirming: TimeInterval = 0
    private var tapped: TimeInterval = 0
    static let confirmTime: TimeInterval = 0.2
    @MainActor func liftIsHolds(_ minimum: TimeInterval = 0.5) -> Bool {
        lock.lock(); let waits = confirming == downAt && downAt > 0; lock.unlock()
        if waits, held(minimum + Self.confirmTime) { return true }
        lock.lock(); tapped = downAt; lock.unlock()
        return false
    }
    // Fingers on the glass now (counted by MotionProbe's watcher; 0 where it doesn't run).
    var fingers: Int { lock.lock(); defer { lock.unlock() }; return down }
    // The current press (its down time, as its identity) and how far its finger has gone, for a menu that a press opened
    // and the same press then dragged away (run 136: a swipe left the pin menu up).
    var press: (at: TimeInterval, travel: CGFloat, fingers: Int) { lock.lock(); defer { lock.unlock() }; return (downAt, travel, down) }
    // The last press travelled over 12 pt on the glass: a pan or a swipe, never a tap, whatever the content under it did
    // (run 140's slow host: a pan pushed an album; its travel was queued behind the stall and the lift read as a tap).
    var swiped: Bool { lock.lock(); defer { lock.unlock() }; return travel > 12 }
    // For the hitch log at a hold: how long the press has been down, how far it went, how many fingers.
    var summary: String {
        lock.lock(); defer { lock.unlock() }
        let end = upAt ?? ProcessInfo.processInfo.systemUptime
        return String(format: "press %.2f s travel %.0f fingers %d stall %.2f s%@", end - downAt, travel.isFinite ? travel : -1, down, gap, upAt == nil ? "" : " lifted")
    }
    var lastTouch: Date { lock.lock(); defer { lock.unlock() }; return last }
    // When the last finger left the glass, by the touch's own stamp (the same clock as CACurrentMediaTime); nil while one is down.
    // A tap's first motion is timed from it (PushTurn's "first motion ... after the lift").
    var liftedAt: TimeInterval? { lock.lock(); defer { lock.unlock() }; return down == 0 ? upAt : nil }
}

// The Last.fm API, gently: bursts of up to 6 then 4.5 a second (its limit is 5 a second over five minutes), each reply
// kept on disk for as long as it can't have changed.
actor LastFM {
    static let shared = LastFM()
    nonisolated let key: String?
    nonisolated let user: String
    nonisolated let mock: Bool
    private var inFlight: [String: Task<J, Error>] = [:]
    private var inFlightAt: [String: Date] = [:]

    // The key and his name are baked in at signing (preset-ipa.sh); a build without them, or -mock YES, is the mock.
    private static func baked(_ k: String) -> String? { (Bundle.main.infoDictionary?[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
    static var mockMode: Bool { UserDefaults.standard.bool(forKey: "mock") || baked("LastFMKey") == nil || baked("LastFMUser") == nil }

    init() {
        let k = Self.baked("LastFMKey"), u = Self.baked("LastFMUser")
        mock = Self.mockMode
        key = mock ? nil : k
        user = mock ? MockLastFM.catalogName : (u ?? "")
    }

    nonisolated func cacheKey(_ method: String, _ params: [String: String]) -> String {
        let p = params.merging(["user": user]) { a, _ in a }
        return method + "?" + p.keys.sorted().map { "\($0)=\(p[$0]!)" }.joined(separator: "&") + (mock ? "#mock" : "")
    }

    // What was last kept for this call, however old, without waiting: for a screen's first frame.
    nonisolated func kept(_ method: String, _ params: [String: String] = [:]) -> (J, Date)? {
        guard let (d, when) = DiskCache.read(cacheKey(method, params)), let o = try? JSONSerialization.jsonObject(with: d) else { return nil }
        return (J(o), when)
    }

    // A fresh reply, unless the kept one is younger than `fresh` seconds. Calls already on their way are shared.
    // `keep: false` for replies that go straight into the history database (a thousand pages need no second copy).
    // `keptOnly`: the kept reply of any age, at once, or nothing; never the network (a page's first frame shows what it
    // showed last time, and the fresh answer replaces it in place; Richard, 12-09: "it doesn't update fast enough").
    func call(_ method: String, _ params: [String: String] = [:], fresh: TimeInterval = 0, keep: Bool = true, lane: Lane = .interactive, keptOnly: Bool = false) async throws -> J {
        let ck = cacheKey(method, params)
        if keptOnly {
            guard !UserDefaults.standard.bool(forKey: "mockDown"), let (d, _) = DiskCache.read(ck), let o = try? JSONSerialization.jsonObject(with: d) else { throw LFMError.shape }
            return J(o)
        }
        // (-mockDown YES: nothing kept either, so the build can shoot each screen's note for Last.fm gone.)
        if fresh > 0, Self.held != method, !UserDefaults.standard.bool(forKey: "mockDown"), let (d, when) = DiskCache.read(ck), Date().timeIntervalSince(when) < fresh, let o = try? JSONSerialization.jsonObject(with: d) { return J(o) }
        do {
            // (One asked long ago is not joined: it was out when the app was put away, and coming back would wait on it.)
            if let t = inFlight[ck], Date().timeIntervalSince(inFlightAt[ck] ?? .distantPast) < 8 { return try await t.value }
            let t = Task { try await self.fetch(method, params, keep ? ck : nil, lane: lane) }
            let at = Date()
            inFlight[ck] = t; inFlightAt[ck] = at
            defer { if inFlightAt[ck] == at { inFlight[ck] = nil; inFlightAt[ck] = nil } }
            return try await t.value
        } catch {
            // Last.fm gone or busy: what it said last time, however old, for a caller that takes a kept answer at all (`fresh`),
            // so a page shows its real lists and pictures rather than its empty state (the warden's ten, 7). A caller that asks
            // for the truth now (fresh 0: what is on, a love just sent, the scrobbler's look before it sends) still hears that
            // it failed.
            if fresh > 0, !Self.bare, let (d, _) = DiskCache.read(ck), let o = try? JSONSerialization.jsonObject(with: d) { return J(o) }
            throw error
        }
    }
    // The build's two ways of Last.fm being gone: -mockDown YES with nothing kept either (each screen's own note), and
    // -mockAway YES with everything it had kept (what he would really see).
    static var bare: Bool { UserDefaults.standard.bool(forKey: "mockDown") }
    // The films' held question (-mockHold artist.getinfo; the mock alone, never set on the phone): see fetch.
    static let held = UserDefaults.standard.string(forKey: "mockHold")
    static var away: Bool { bare || UserDefaults.standard.bool(forKey: "mockAway") }

    private var waitingInteractive = 0
    // Last.fm allows 5 calls a second averaged over five minutes, so a burst is fine: a bucket of 6 that refills at 4.5 a
    // second. A screen's first calls all go out at once (Richard, 12-04: "the updating takes a bit"; build 116 on his phone:
    // interactive calls queued a median 127 ms, p95 441 ms, behind a fixed 0.22 s spacing); background work only takes
    // from the top half of the bucket, never while an interactive call waits, and never within a second of a touch.
    private static let burst = 6.0, rate = 4.5
    private var tokens = LastFM.burst
    private var tokensAt = Date()
    private func refill() {
        let now = Date()
        tokens = min(Self.burst, tokens + now.timeIntervalSince(tokensAt) * Self.rate)
        tokensAt = now
    }
    private func wait(_ lane: Lane) async {
        switch lane {
        case .interactive:
            waitingInteractive += 1
            while true {
                refill()
                if tokens >= 1 { tokens -= 1; break }
                try? await Task.sleep(nanoseconds: UInt64(max(0.01, (1 - tokens) / Self.rate) * 1_000_000_000))
            }
            waitingInteractive -= 1
        case .background:
            while true {
                refill()
                let now = Date()
                let free = TouchClock.shared.lastTouch.addingTimeInterval(1.0)
                if waitingInteractive == 0, now >= free, tokens >= Self.burst / 2 { tokens -= 1; return }
                let need = max((Self.burst / 2 - tokens) / Self.rate, free.timeIntervalSince(now))
                try? await Task.sleep(nanoseconds: UInt64(max(0.05, need) * 1_000_000_000))
            }
        }
    }

    private func fetch(_ method: String, _ params: [String: String], _ ck: String?, retry: Bool = true, lane: Lane = .interactive) async throws -> J {
        if mock {
            // About a real reply's wait, or a slow one (-mockSyncSlow YES) so the build can film the history arriving: slow
            // enough that the read lasts the whole film (at 90 ms the reading card was gone by the first frame, run 32).
            try? await Task.sleep(nanoseconds: UserDefaults.standard.bool(forKey: "mockSyncSlow") ? 400_000_000 : 12_000_000)
            // One question held (-mockHold artist.getinfo): asked afresh and answered 25 s late, so the build can film a page
            // left waiting, the app left and come back to, and its dots running again.
            if Self.held == method { try? await Task.sleep(nanoseconds: 25_000_000_000) }
            // Last.fm gone (-mockDown YES): every call fails, so the build can shoot the app's notes for it.
            if Self.away { throw LFMError.http(503) }
            let o = MockLastFM.shared.respond(method, params)
            if let ck, let d = try? JSONSerialization.data(withJSONObject: o) { DiskCache.write(ck, d) }
            return J(o)
        }
        guard let key else { throw LFMError.noKey }
        // What's on now and his newest plays go straight out: they waited in the one queue behind every other call (a
        // hub's burst of info and chart calls, the history read's pages), so new plays showed late ("updating is too
        // slow", Richard 11-27). One every 12 s beside a queue paced at 4.5 a second stays under Last.fm's 5.
        let urgent = method == "user.getrecenttracks" && params["page"] == nil && params["from"] == nil && params["user"] == nil
        let asked = Date()
        if !urgent { await wait(lane) }
        if lane == .interactive, !urgent {
            let ms = Date().timeIntervalSince(asked) * 1000
            Task { @MainActor in Fresh.note("queue", ms, ["method": method]) }
        }
        var c = URLComponents(string: "https://ws.audioscrobbler.com/2.0/")!
        var q = [URLQueryItem(name: "method", value: method), URLQueryItem(name: "api_key", value: key), URLQueryItem(name: "format", value: "json")]
        // His own numbers ride along: plays on a user.* call, his play count and love on an info call.
        if method.hasPrefix("user."), params["user"] == nil { q.append(URLQueryItem(name: "user", value: user)) }
        else if method.hasSuffix(".getinfo"), params["username"] == nil { q.append(URLQueryItem(name: "username", value: user)) }
        q += params.map { URLQueryItem(name: $0.key, value: $0.value) }
        c.queryItems = q
        var req = URLRequest(url: c.url!)
        req.timeoutInterval = 15
        // The app keeps its own copies (DiskCache, for exactly as long as each can't have changed): never an older reply
        // from the URL cache in place of a fresh one.
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let o = try? JSONSerialization.jsonObject(with: data)
        let j = J(o)
        if let e = j["error"].int {
            // 29: too many requests. Once more after a breath.
            // Rate-limited: the whole queue backs off (the bucket emptied below zero, so every call waits ~1 s more), then this
            // one is asked once more; a screen keeps what it had meanwhile (12-10: "back off, keep the cache").
            if e == 29 { tokens = min(tokens, -4) }
            if e == 29 && retry { try await Task.sleep(nanoseconds: 1_200_000_000); return try await fetch(method, params, ck, retry: false, lane: lane) }
            throw LFMError.api(e, j["message"].text)
        }
        guard code == 200, o != nil else { throw LFMError.http(code) }
        if let ck { DiskCache.write(ck, data) }
        return j
    }
}
