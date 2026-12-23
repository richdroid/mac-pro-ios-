import Foundation
import Network

// One idea of how the Mac is being reached, for every screen (12-23). Before this each page kept its own count of misses
// and every one of them ended in "Can’t reach the Mac. Is Tailscale on?": a page whose own reading was slow said it while
// Status was live beside it, and the Mac's dashboard restarting (a 502 or 503 from a Mac that is plainly there) said it
// too. Now the Mac is only out of reach when nothing it runs answers and its door doesn't open either.
enum LinkState: Equatable {
    case live         // the last thing asked was answered
    case waiting      // unanswered, but not for long enough to say anything
    case slow         // the Mac is there and answering, only not this
    case busy         // nothing has answered for a while, but the Mac's door opens: it's on and connected
    case restarting   // the Mac answers for its dashboard: it isn't up yet
    case stranger     // the Mac doesn't take this iPhone for his
    case offline      // this iPhone has no connection of any kind
    case away         // no answer and the door doesn't open

    // What it says on its own line, with the first thing to check where there is one.
    var words: String {
        switch self {
        case .live, .waiting: return "The Mac hasn’t answered yet."
        case .slow: return "The Mac is on, but this is taking it a while."
        case .busy: return "The Mac is on, but too busy to answer."
        case .restarting: return "The Mac dashboard is restarting."
        case .stranger: return "The Mac doesn’t recognise this iPhone. Is Tailscale signed in to your account?"
        case .offline: return "This iPhone is offline."
        case .away: return Phrase.macAway
        }
    }
    // The same, as a label something else follows.
    var short: String {
        switch self {
        case .live, .waiting, .slow: return "Waiting for the Mac"
        case .busy: return "The Mac is too busy to answer"
        case .restarting: return "The Mac dashboard is restarting"
        case .stranger: return "Not recognised by the Mac"
        case .offline: return "This iPhone is offline"
        case .away: return Phrase.macAwayShort
        }
    }
    // Tailscale is worth opening: only when it may be what's wrong.
    var checkTailscale: Bool { self == .away || self == .stranger }
    var symbol: String {
        switch self {
        case .restarting: return "arrow.triangle.2.circlepath"
        case .busy, .slow, .live, .waiting: return "hourglass"
        case .stranger: return "person.crop.circle.badge.questionmark"
        case .offline, .away: return "wifi.exclamationmark"
        }
    }
}

// The reckoning itself, with no clock or network of its own, so ci/link-tests.swift can run every case through it.
struct LinkSense {
    // How long nothing may be said (Richard, 2026-11-12: over Tailscale on cellular the first answers can take many
    // seconds; 8 s said "Can't reach the Mac" of a Mac that was there), and how long a sign counts as news.
    static let after: TimeInterval = 25
    static let news: TimeInterval = 15
    // How long the Mac's door may turn away an iPhone it has let in before without that meaning anything: its dashboard,
    // just restarted, asks Tailscale who he is once a minute, and until it knows it turns everyone away.
    static let doorLearns: TimeInterval = 90
    private(set) var since: Date?
    private(set) var misses = 0
    private(set) var foregroundAt: Date
    private(set) var answeredAt: Date?
    private var reply: (state: LinkState, at: Date)?
    private var door: (open: Bool, at: Date)?
    private var doorAsked: Date?
    private(set) var online = true
    // Whether this Mac has ever let this iPhone in.
    private(set) var known: Bool

    init(now: Date = Date(), known: Bool = false) { foregroundAt = now; self.known = known }

    // Back in front: a run of misses from before it means nothing.
    mutating func cameForward(_ now: Date) { foregroundAt = now; since = nil; misses = 0; reply = nil; door = nil; doorAsked = nil }
    // The Mac answered, whatever it said.
    mutating func answered(_ now: Date) { since = nil; misses = 0; reply = nil; answeredAt = now; known = true }
    // Something at the Mac answered for its dashboard: 502 and 504 (nothing behind the door), 503 (restarting), 403 (who are you).
    mutating func turnedAway(_ code: Int, _ now: Date) {
        if since == nil { since = max(now, foregroundAt) }
        misses += 1
        reply = (code == 403 ? .stranger : .restarting, now)
    }
    // No answer at all, to something asked at `started`.
    mutating func missed(started: Date, _ now: Date) {
        if since == nil { since = max(started, foregroundAt) }
        misses += 1
    }
    mutating func path(online: Bool) { self.online = online }
    // Whether to try the Mac's door now: well before anything would be said, and again every few seconds while it lasts.
    mutating func wantsDoor(_ now: Date) -> Bool {
        guard let s = since, now.timeIntervalSince(s) >= 8, now.timeIntervalSince(doorAsked ?? .distantPast) >= 6 else { return false }
        doorAsked = now; return true
    }
    mutating func doorSaid(open: Bool, _ now: Date) { door = (open, now) }

    var failing: Bool { since != nil }
    // Heard from in the last little while, by anything.
    func heard(_ now: Date) -> Bool { answeredAt.map { now.timeIntervalSince($0) < Self.news } ?? false }
    func state(_ now: Date) -> LinkState {
        guard let s = since else { return .live }
        guard misses >= 2, now.timeIntervalSince(s) >= Self.after, now.timeIntervalSince(foregroundAt) >= Self.after else { return .waiting }
        if let r = reply, now.timeIntervalSince(r.at) < Self.news {
            return r.state == .stranger && known && now.timeIntervalSince(s) < Self.doorLearns ? .restarting : r.state
        }
        if !online { return .offline }
        // Never "Can't reach the Mac" on a guess: the door has been tried, lately, and didn't open.
        guard let d = door, now.timeIntervalSince(d.at) < Self.news else { return .waiting }
        return d.open ? .busy : .away
    }
}

// Whether the Mac counts as out of reach yet, and why, for the model and for each page that reads from it on its own.
@MainActor
final class Reach: ObservableObject {
    static let shared = Reach()
    nonisolated static var after: TimeInterval { LinkSense.after }
    @Published private(set) var state: LinkState = .live
    private static let knownKey = "macKnewThisPhone"
    private var sense = LinkSense(known: UserDefaults.standard.bool(forKey: Reach.knownKey))
    private var timer: Task<Void, Never>?
    // The Mac's address as last asked, for trying its door.
    private var address: URL?
    var failing: Bool { sense.failing }
    var foregroundAt: Date { sense.foregroundAt }
    var heard: Bool { sense.heard(Date()) }

    func cameForward() { sense.cameForward(Date()); settle() }
    func hit() { if !sense.known { UserDefaults.standard.set(true, forKey: Self.knownKey) }; sense.answered(Date()); settle() }
    func turnedAway(_ code: Int) { sense.turnedAway(code, Date()); settle() }
    func missed(started: Date, at url: URL?) { sense.missed(started: started, Date()); if let url { address = url }; settle() }
    func path(online: Bool) { sense.path(online: online); settle() }

    // The state as of now; while something is unanswered, looked at again each second (a run turns into words by time alone).
    private func settle() {
        let s = sense.state(Date())
        if s != state { state = s; note(s) }
        Self.say.set((why, heard))
        guard sense.failing else { timer?.cancel(); timer = nil; return }
        if sense.wantsDoor(Date()), let u = address {
            Task { let open = await Door.opens(u); sense.doorSaid(open: open, Date()); settle() }
        }
        guard timer == nil else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.timer = nil; self.settle()
        }
    }

    // For the log of a build's film (SwipeLog), set by the app.
    var note: (LinkState) -> Void = { _ in }
    // The same, readable from anywhere: a failed press is put into words off the main thread too.
    nonisolated static var last: (why: LinkState, heard: Bool) { say.get() }
    nonisolated private static let say = Word()
    private final class Word: @unchecked Sendable {
        private let lock = NSLock(); private var v: (why: LinkState, heard: Bool) = (.live, false)
        func get() -> (why: LinkState, heard: Bool) { lock.withLock { v } }
        func set(_ n: (why: LinkState, heard: Bool)) { lock.withLock { v = n } }
    }
    // What to say of something that hasn't come: why, if the Mac as a whole is the reason, and that it's only this if not.
    var why: LinkState {
        let s = sense.state(Date())
        return s == .live || (s == .waiting && heard) ? .slow : s
    }
}

// The Mac's own door: a plain connection to its address, nothing asked. It opens as long as the Mac is on and its
// Tailscale is up, whatever its dashboard is doing. (The public link's door is Cloudflare's and always opens, so there
// it says nothing: a link whose Mac is gone counts as away.)
enum Door {
    static func isPublic(_ host: String) -> Bool { host.hasSuffix("trycloudflare.com") }
    static func opens(_ url: URL, within: TimeInterval = 4) async -> Bool {
        guard let host = url.host, !isPublic(host.lowercased()),
              let port = NWEndpoint.Port(rawValue: UInt16(url.port ?? (url.scheme == "http" ? 80 : 443))) else { return false }
        let c = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
        let once = Once()
        return await withCheckedContinuation { k in
            let done: @Sendable (Bool) -> Void = { open in if once.first() { c.cancel(); k.resume(returning: open) } }
            c.stateUpdateHandler = { s in
                switch s {
                case .ready: done(true)
                case .failed, .cancelled: done(false)
                // Refused, or no way there: it won't get better in four seconds.
                case .waiting(let e): if case .posix(let p) = e, [.ECONNREFUSED, .EHOSTUNREACH, .ENETUNREACH, .ENETDOWN].contains(p) { done(false) }
                default: break
                }
            }
            c.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + within) { done(false) }
        }
    }
    private final class Once: @unchecked Sendable {
        private let lock = NSLock(); private var used = false
        func first() -> Bool { lock.lock(); defer { lock.unlock() }; if used { return false }; used = true; return true }
    }
}

// A page's own reading (a history, the processes, a session's screen): its misses, counted from its first, with the
// app's grace after coming back to the front. True once what the page shows can't pass for now; what it says of it is
// Reach's (`why`), so a page's own slow reading never reads as the Mac being gone.
struct MissClock {
    private var since: Date?
    private var count = 0
    mutating func hit() { since = nil; count = 0 }
    // How long it has gone without its reading.
    var running: TimeInterval { since.map { Date().timeIntervalSince($0) } ?? 0 }
    @MainActor mutating func miss() -> Bool {
        let now = Date()
        if since == nil { since = now }
        count += 1
        return count >= 2 && now.timeIntervalSince(since!) >= Reach.after && now.timeIntervalSince(Reach.shared.foregroundAt) >= Reach.after
    }
}

// MARK: - The wire

// Everything the app asks of the Mac goes through here (API.session), so each request ends (its time limit is the whole
// of it, not the wait between two bytes), a dead connection is noticed and replaced, and a press made while the Mac's
// dashboard restarts is sent again only when the first one can't have run.
final class Wire: @unchecked Sendable {
    static let shared = Wire()
    typealias Carry = @Sendable (URLRequest, Int) async throws -> (Data, URLResponse)
    // Told of every answer and every miss, for Reach.
    enum News { case answered, turnedAway(Int), missed(Date, URL?) }
    private let carry: Carry?
    private let tell: (@Sendable (News) async -> Void)?
    private let lock = NSLock()
    // A set of connections, and when it last brought an answer: one silent since an ask began may be dead.
    private final class Lane: @unchecked Sendable {
        let session: URLSession
        private let lock = NSLock(); private var at = Date.distantPast
        init(_ s: URLSession) { session = s }
        var heard: Date { lock.withLock { at } }
        func answered() { lock.withLock { at = Date() } }
    }
    private var lanes: [Lane]
    // Which set is in use, counted up at each change: two readings cut off together ask for one new set, not two.
    private var turn = 0
    // How long an answer is waited for before asking a second time on a new connection.
    let second: TimeInterval
    // The wait between two asks while the Mac's dashboard is restarting.
    let between: TimeInterval

    private let make: @Sendable () -> URLSession

    // `make` is only ever given by ci/link-tests.swift, whose stand-in Mac has a certificate of its own.
    init(second: TimeInterval = 3.5, between: TimeInterval = 1, carry: Carry? = nil, make: (@Sendable () -> URLSession)? = nil, tell: (@Sendable (News) async -> Void)? = nil) {
        self.second = second; self.between = between; self.carry = carry; self.tell = tell; self.make = make ?? { Wire.plain() }
        lanes = carry == nil ? [Lane(self.make()), Lane(self.make())] : []
    }
    private static func plain() -> URLSession {
        let c = URLSessionConfiguration.default
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }
    // The session itself, for the few that need one (a file's download with its progress).
    var session: URLSession { lane(0).session }
    private func lane(_ n: Int) -> Lane { lock.withLock { lanes[n] } }
    private var now: Int { lock.withLock { turn } }

    // New connections from now on: the old ones may be dead (the app was away, or the phone changed networks), and a
    // request sent on a dead one waits out its whole limit. Readings still out on them are dropped, to be asked again
    // at once; a press is left to finish. `after`: the set a failed request went out on; once that has been replaced
    // there is nothing to do (a page's readings cut off together could each drop the others' second try).
    func renew(after: Int? = nil) {
        guard carry == nil else { return }
        lock.lock()
        if let after, after != turn { lock.unlock(); return }
        let old = lanes; lanes = [Lane(make()), Lane(make())]; turn += 1
        lock.unlock()
        old.forEach { drop($0); leave($0) }
    }
    // The second connection answered while the first said nothing to anyone: it takes the first one's place. That may
    // only be a slow answer, and a reading that takes the Mac ten seconds (its updates, the folders) was cut off with it
    // and worked out again, up to three times. So the first is asked for the Mac's pulse, which costs the Mac nothing: it
    // answers, and what's out on it is left to land; it doesn't, and it is dead, its readings dropped to be asked again.
    private func promote(since: Date, _ r: URLRequest) {
        guard carry == nil else { return }
        lock.lock()
        let old = lanes[0]
        guard old.heard < since else { lock.unlock(); return }
        lanes = [lanes[1], Lane(make())]; turn += 1
        lock.unlock()
        guard let u = r.url, let at = URL(string: "/healthz", relativeTo: u) else { leave(old); return }
        var p = URLRequest(url: at); p.timeoutInterval = 4; p.cachePolicy = .reloadIgnoringLocalCacheData
        Task {
            let pulse = Pulse()
            let came = (try? await old.session.data(for: p, delegate: pulse)) != nil
            if !(came && pulse.sameConnection), old.heard < since { drop(old) }
            leave(old)
        }
    }
    // Whether the pulse came over the one connection everything on that lane shares (Tailscale's and the public link's
    // both do). Over a connection of its own it says nothing about the others.
    private final class Pulse: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let lock = NSLock(); private var same = false
        var sameConnection: Bool { lock.withLock { same } }
        func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting m: URLSessionTaskMetrics) {
            guard let t = m.transactionMetrics.last else { return }
            lock.withLock { same = t.isReusedConnection && ["h2", "h3"].contains(t.networkProtocolName ?? "") }
        }
    }
    private func drop(_ l: Lane) {
        l.session.getAllTasks { ts in for t in ts where t is URLSessionDataTask && (t.originalRequest?.httpMethod ?? "GET") == "GET" { t.cancel() } }
    }
    // Not finished off at once: something may have picked the session up a moment ago and not started on it yet.
    private func leave(_ l: Lane) { DispatchQueue.global().asyncAfter(deadline: .now() + 90) { l.session.finishTasksAndInvalidate() } }

    func data(for r: URLRequest) async throws -> (Data, URLResponse) {
        r.httpMethod == nil || r.httpMethod == "GET" ? try await read(r) : try await press(r)
    }
    func upload(for r: URLRequest, fromFile f: URL) async throws -> (Data, URLResponse) { try await session.upload(for: r, fromFile: f) }

    // The quick ones, asked again on a new connection when no answer has come in a few seconds. Never the Mac's slow
    // readings (updates, storage, the checks), which would only be worked out twice.
    static func quick(_ path: String) -> Bool {
        ["/api/status", "/api/live", "/api/mac/music/session", "/api/mac/console", "/api/mac/audio", "/api/clipboard", "/api/term", "/api/alerts", "/api/trend"].contains(path)
    }
    // Check & restart restarts the dashboard itself and says so while it waits (MacCycle.swift): its reading isn't
    // repeated here, or the page would never hear of it.
    static func watches(_ path: String) -> Bool { path == "/api/mac/cycle" }
    // Presses that set something to a value: sent twice, they do what they did once. (A skip, a quit or typed text aren't.)
    static func settles(_ path: String) -> Bool {
        ["/api/mac/audio/volume", "/api/mac/audio/select", "/api/mac/music/volume", "/api/mac/music/lyrics", "/api/mac/music/speaker",
         "/api/mac/screen/session", "/api/mac/alerts/dismiss", "/api/push/token", "/api/push/seen", "/api/clipboard",
         "/api/action/display-on", "/api/action/display-off", "/api/action/app-show", "/api/action/app-hide"].contains(path)
    }
    // Of those, the ones done in an instant: asked a second time on a new connection too. (Never a speaker's: the Mac
    // answers a second one with "still switching the last one".)
    static func instant(_ path: String) -> Bool {
        ["/api/mac/audio/volume", "/api/mac/music/volume", "/api/clipboard", "/api/action/display-on", "/api/action/display-off"].contains(path)
    }
    // The bridge's own "I'm leaving, nothing was run" (server.js, stopGently), which is safe to send again.
    static func notRun(_ code: Int, _ d: Data) -> Bool {
        code == 503 && ((try? JSONSerialization.jsonObject(with: d)) as? [String: Any])?["reason"] as? String == "bridge-restarting"
    }
    // Never left the phone, or was turned away at the door: nothing was run.
    static func neverSent(_ e: Error) -> Bool {
        guard let c = (e as? URLError)?.code else { return false }
        return [.cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet, .secureConnectionFailed, .dataNotAllowed].contains(c)
    }
    // No dashboard behind the door: what Tailscale (or the public link) answers for it while it is down, or its own
    // goodbye. A 502 or 503 with the Mac's words in it is the dashboard itself answering (a sign-in that failed, a list
    // it couldn't read) and is an answer like any other.
    static func noDashboard(_ code: Int, _ d: Data) -> Bool {
        guard [502, 503, 504].contains(code) else { return false }
        return !((try? JSONSerialization.jsonObject(with: d)) is [String: Any]) || notRun(code, d)
    }

    private func read(_ r: URLRequest) async throws -> (Data, URLResponse) {
        let until = Date().addingTimeInterval(r.timeoutInterval), quick = Self.quick(r.url?.path ?? "")
        // The slow readings less often: a dozen of them asking each second would all fall on the dashboard as it wakes.
        let pause = quick ? between : between * 3
        var tries = 0
        while true {
            let started = Date(), sent = now
            tries += 1
            do {
                let (d, resp) = try await lap(r, until: until, second: quick)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                let down = Self.noDashboard(code, d)
                // (A 403 with the dashboard's own reason in it is an answer too: only the door's says nothing.)
                guard down || MacReply.atDoor(code, d) else { await say(.answered); return (d, resp) }
                await say(.turnedAway(code))
                // The dashboard is on its way back: asked again until this reading's own limit, so it lands the moment it is.
                guard down, !Self.watches(r.url?.path ?? ""), Date().addingTimeInterval(pause) < until else { return (d, resp) }
                try await Task.sleep(nanoseconds: UInt64(pause * 1e9))
            } catch let e as URLError {
                try Task.checkCancellation()
                // Dropped with its connection (renew), or cut off with it: once more on a new one, at once.
                if tries < 3, [.cancelled, .networkConnectionLost].contains(e.code), Date().addingTimeInterval(0.5) < until {
                    if e.code != .cancelled { renew(after: sent) }
                    continue
                }
                await say(.missed(started, r.url))
                // Dropped by the app itself each time, not by him leaving: to its page that is a reading that didn't come.
                throw e.code == .cancelled ? URLError(.networkConnectionLost) : e
            }
        }
    }
    private func press(_ r: URLRequest) async throws -> (Data, URLResponse) {
        let began = Date(), until = began.addingTimeInterval(r.timeoutInterval)
        // How long a press waits for the dashboard to be back: long enough for a restart, never so long that he forgets it.
        let patience = began.addingTimeInterval(min(r.timeoutInterval, 15))
        let settles = Self.settles(r.url?.path ?? ""), instant = Self.instant(r.url?.path ?? "")
        while true {
            let started = Date(), sent = now
            do {
                let (d, resp) = try await lap(r, until: until, second: instant)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                guard Self.noDashboard(code, d) else { if MacReply.atDoor(code, d) { await say(.turnedAway(code)) } else { await say(.answered) }; return (d, resp) }
                await say(.turnedAway(code))
                guard Self.notRun(code, d) || settles, Date().addingTimeInterval(between) < patience else { return (d, resp) }
                try await Task.sleep(nanoseconds: UInt64(between * 1e9))
            } catch let e as URLError {
                try Task.checkCancellation()
                if Self.neverSent(e) || (settles && e.code == .networkConnectionLost), e.code != .notConnectedToInternet, Date().addingTimeInterval(between) < min(patience, began.addingTimeInterval(6)) {
                    renew(after: sent)
                    try await Task.sleep(nanoseconds: UInt64(between * 1e9))
                    continue
                }
                await say(.missed(started, r.url)); throw e
            }
        }
    }

    private enum End { case answer(Data, URLResponse, Int), failed(Error, Int), late }
    // One ask, ended by its answer, its failure or the clock, whichever is first; a quick one is asked a second time on a
    // connection of its own when the first says nothing.
    private func lap(_ r: URLRequest, until: Date, second twice: Bool) async throws -> (Data, URLResponse) {
        let left = until.timeIntervalSinceNow
        guard left > 0 else { throw URLError(.timedOut) }
        let wait = second, began = Date()
        return try await withThrowingTaskGroup(of: End.self) { g in
            defer { g.cancelAll() }
            g.addTask { await self.go(r, 0) }
            if twice, wait < left {
                g.addTask {
                    try await Task.sleep(nanoseconds: UInt64(wait * 1e9))
                    return await self.go(r, 1)
                }
            }
            g.addTask { try await Task.sleep(nanoseconds: UInt64(left * 1e9)); return .late }
            var failed: Error?
            while let e = try await g.next() {
                switch e {
                case .answer(let d, let resp, let n):
                    if n == 1 { promote(since: began, r) }
                    return (d, resp)
                case .failed(let why, let n):
                    if twice, wait < left, n == 0, failed == nil, (why as? URLError)?.code == .timedOut { failed = why; continue }
                    throw why
                case .late: throw failed ?? URLError(.timedOut)
                }
            }
            throw failed ?? URLError(.timedOut)
        }
    }
    private func go(_ r: URLRequest, _ n: Int) async -> End {
        do {
            let (d, resp): (Data, URLResponse)
            if let carry { (d, resp) = try await carry(r, n) } else { let l = lane(n); (d, resp) = try await l.session.data(for: r); l.answered() }
            return .answer(d, resp, n)
        } catch { return .failed(error, n) }
    }
    private func say(_ n: News) async {
        if let tell { await tell(n); return }
        guard carry == nil else { return }
        await MainActor.run {
            switch n {
            case .answered: Reach.shared.hit()
            case .turnedAway(let c): Reach.shared.turnedAway(c)
            case .missed(let at, let u): Reach.shared.missed(started: at, at: u)
            }
        }
    }
}

// The phone's own connection: whether it has one, and when it changes (Wi-Fi to cellular, Tailscale switched on), so the
// app asks again at once on a new connection instead of waiting out the old one.
@MainActor
final class PhonePath {
    static let shared = PhonePath()
    private let monitor = NWPathMonitor()
    private var last: String?
    func watch(_ changed: @escaping @MainActor () -> Void) {
        guard last == nil else { return }
        last = ""
        monitor.pathUpdateHandler = { p in
            let online = p.status == .satisfied
            // The connection in use and Tailscale's own (a tunnel). Cellular coming up behind Wi-Fi changes nothing, and
            // every reading out was dropped for it.
            let sign = "\(online)|" + p.availableInterfaces.enumerated().filter { $0.offset == 0 || $0.element.type == .other }.map(\.element.name).joined(separator: ",")
            Task { @MainActor in
                let was = self.last
                self.last = sign
                Reach.shared.path(online: online)
                // The first is only how things stand.
                guard let was, !was.isEmpty, was != sign, online else { return }
                Wire.shared.renew()
                changed()
            }
        }
        monitor.start(queue: .global(qos: .utility))
    }
}
