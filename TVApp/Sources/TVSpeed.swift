import Foundation
import SwiftUI
#if os(iOS)
import UIKit
#endif

// Everything that makes a flick quicker than the TV would be on its own: streams asked for before they're needed, the
// TV made ready while the card is still in the hand, and the start followed as it happens rather than polled for.

// Stream lists, kept for ten minutes. A card's press asks for its list, so by the time the flick screen opens it's
// usually here. Only answers with streams in them are kept, and only one question is ever in flight for a title.
@MainActor
final class StreamCache {
    static let shared = StreamCache()
    private struct Entry { let at: Date; let task: Task<[StremioStream]?, Never> }
    private var entries: [String: Entry] = [:]
    // Lists that have answered, for a page to be laid out with them before it shows.
    private var answered: [String: (at: Date, streams: [StremioStream])] = [:]
    func inHand(type: String, imdb: String, video: String) -> [StremioStream]? {
        guard let a = answered[Self.key(type, imdb, video)], Date().timeIntervalSince(a.at) < Self.fresh else { return nil }
        return a.streams
    }
    private static let fresh: TimeInterval = 600
    // How many streams a title had at its last answer (four when it's never been asked), for its page to hold their room.
    static func keptCount(_ imdb: String) -> Int { (UserDefaults.standard.dictionary(forKey: "streamCounts") as? [String: Int])?[imdb] ?? 4 }
    static func key(_ type: String, _ imdb: String, _ video: String) -> String { "\(type)/\(imdb)/\(video)" }
    func streams(type: String, imdb: String, video: String, again: Bool = false) async -> [StremioStream]? {
        let k = Self.key(type, imdb, video)
        if !again, let e = entries[k], Date().timeIntervalSince(e.at) < Self.fresh {
            if let s = await e.task.value, !s.isEmpty { return s }
        }
        let term = video.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? video
        let address = TVBridge.url("/api/tv/streams?type=\(type)&id=\(imdb)&video=\(term)")
        let task = Task<[StremioStream]?, Never> {
            struct Answer: Decodable { let streams: [StremioStream] }
            guard let d = await TVBridge.data(address, timeout: 25) else { return nil }
            return (try? JSONDecoder().decode(Answer.self, from: d))?.streams.map { $0.sized(for: type) }
        }
        entries[k] = Entry(at: Date(), task: task)
        let s = await task.value
        if let s, !s.isEmpty {
            answered[k] = (Date(), s)
            var counts = UserDefaults.standard.dictionary(forKey: "streamCounts") as? [String: Int] ?? [:]
            if counts[imdb] != s.count { counts[imdb] = s.count; UserDefaults.standard.set(counts.count > 200 ? [imdb: s.count] : counts, forKey: "streamCounts") }
        }
        // Nothing found is worth asking again for next time.
        if s?.isEmpty != false, entries[k]?.task == task { entries[k] = nil }
        return s
    }
    // An episode row under a finger ("tt…:s:e"): its list asked for now, so the tap that follows finds it on its way
    // (an episode's list not asked for ahead took 0.5–1.3 s after the tap, 07:17–07:24Z on 11-11).
    func prefetch(episode video: String) {
        guard let imdb = video.split(separator: ":").first.map(String.init), imdb.hasPrefix("tt"), video.contains(":") else { return }
        let k = Self.key("series", imdb, video)
        if let e = entries[k], Date().timeIntervalSince(e.at) < Self.fresh { return }
        Task { _ = await streams(type: "series", imdb: imdb, video: video) }
    }
    // A list that turned out stale: the next look asks afresh.
    func forget(type: String, imdb: String, video: String) { entries[Self.key(type, imdb, video)] = nil }
    // Pressed on a card: a film, or an episode already named, has a list worth fetching now. A series still to have
    // its episode picked doesn't.
    // When a card was last pressed, for timing press → first stream row on the phone.
    static var pressedAt: Date?
    func prefetch(_ item: MediaItem) {
        Self.pressedAt = Date()
        guard let ref = item.stremioRef, ref.type == "movie" || ref.video != nil else { return }
        // And its link resolved on the TV now (a details page opened, a card pressed, a search's first results): a pick
        // whose link wasn't resolved ahead took 7.5 to 13 s to play, one that was, 3 to 4.5 s (real TV, 2026-11-10).
        Warm.ask(type: ref.type, imdb: ref.imdb, video: ref.video)
        let k = Self.key(ref.type, ref.imdb, ref.video ?? ref.imdb)
        if let e = entries[k], Date().timeIntervalSince(e.at) < Self.fresh { return }
        Task { _ = await streams(type: ref.type, imdb: ref.imdb, video: ref.video ?? ref.imdb) }
    }
}

// A title's link resolved on the TV ahead of a pick, wherever one can begin. Nothing else happens there: the TV isn't
// woken and nothing opens. The Mac does one at a time and never while something plays; here, the same title isn't
// asked for again within ten minutes.
enum Warm {
    @MainActor private static var asked: [String: Date] = [:]
    @MainActor static func ask(type: String, imdb: String, video: String?) {
        guard type == "movie" || video != nil else { return }
        let key = "\(type)/\(imdb)/\(video ?? imdb)"
        if let at = asked[key], Date().timeIntervalSince(at) < 600 { return }
        if asked.count > 60 { asked.removeAll() }
        asked[key] = Date()
        var body: [String: Any] = ["type": type, "imdb": imdb]
        if let video { body["video"] = video }
        Task { _ = try? await TVBridge.post("warm", body, timeout: 15) }
    }
}

// The TV made ready for a stream while the card is still in the hand: woken if it's asleep, and Stremio cleared if it
// has no player open. Harmless if he puts the card down, and the Mac skips both in the start itself if this ran lately.
// With what's coming (type, imdb, video, and the stream's token once it's chosen), the Mac can also warm that stream's
// link on the TV ahead of the throw (§2.5a C6). The same ask isn't repeated within 20 s; a new one (a token now known) is.
enum Prepare {
    @MainActor private static var last = (key: "", at: Date.distantPast)
    // Whether a throw is out and not yet ended (the model's word, set once at its start). No prepare leaves after its
    // own send: readying the TV under a start that is already running could take down the player the throw is bringing
    // up (gate B on r32, M1: the sends log showed prepares after play-stream). Asked when the prepare is armed and again
    // as it is about to leave, since a throw can go in between.
    @MainActor static var thrown: () -> Bool = { false }
    @MainActor static func arm(_ body: [String: Any] = [:]) {
        guard !thrown() else { HandLog.note("prepare not sent: a throw is out"); return }
        let key = body.keys.sorted().map { "\($0)=\(body[$0] ?? "")" }.joined(separator: "&")
        guard key != last.key || Date().timeIntervalSince(last.at) > 20 else { return }
        last = (key, Date())
        Task { @MainActor in
            guard !thrown() else { last = ("", .distantPast); HandLog.note("prepare not sent: a throw went first"); return }
            _ = try? await TVBridge.post("prepare", body, timeout: 20)
        }
    }
    // A card under his finger on a shelf or in a list: the TV readies the stream a throw from here would send (the one he
    // used last for this title, else the best), named by its token when the list is in hand; else the title and the file
    // he used last, and the Mac readies its own pick, the same one its `pick` would play. Never wakes a sleeping box and
    // never touches a TV that is playing (the Mac's rule for every prepare).
    @MainActor static func card(_ item: MediaItem) {
        guard let r = item.stremioRef, !item.isYouTube else { arm(); return }
        var b: [String: Any] = ["type": r.type, "imdb": r.imdb]
        let v = r.type == "series" ? r.video : r.imdb
        if r.type == "series", let v { b["video"] = v }
        let key = r.imdb + "/" + (r.type == "series" ? v ?? "" : "")
        if let v, let list = StreamCache.shared.inHand(type: r.type, imdb: r.imdb, video: v), !list.isEmpty, let s = TitleState.preferred(list, key: key) { b["token"] = s.token }
        else if let f = PlayedStream.file(key) { b["prefer"] = f }
        arm(b)
    }
}

// How long each part of a flick took, on this phone's clock, for the Mac's log (its `timing` route), so real flicks can be
// timed from the bridge: touch, release, request, impact, remote, the phases, playing, answer. One flick at a time, held
// here rather than in the flick screen, which closes long before the TV plays. Sent once, when both the answer and the
// landing on the Remote are in (or 25 s on, whatever there is). Never in the way: a failure is dropped.
@MainActor
final class FlickClock {
    static private(set) var current = FlickClock()
    private var events: [(String, Double)] = []
    private var answered = false, landed = false, sent = false
    private static var touchAt: Double?
    static func now() -> Double { Date().timeIntervalSince1970 * 1000 }
    // The card picked up: kept for the throw that may follow.
    static func touched() { touchAt = now() }
    // The release: a new flick, starting with its touch if there was one. A clock the release itself began a moment ago
    // (FlickAttempt, in the touch-up) is this flick's: the send keeps it rather than starting one late, after a lookup.
    private static var opened: (clock: FlickClock, at: Double)?
    static func begin() {
        if let o = opened, o.clock === current, now() - o.at < 8000 { opened = nil; return }
        opened = nil
        start(nil)
    }
    // Let go toward the TV: the attempt's own line (what, lift, release) opens this flick's clock.
    static func released(_ attempt: [String: Any]) {
        watchBackground()
        start(attempt)
        opened = (current, now())
    }
    private static func start(_ attempt: [String: Any]?) {
        current.flush()
        let c = FlickClock()
        c.attempt = attempt
        if let t = touchAt { c.events.append(("touch", t)) }
        touchAt = nil
        c.mark("release")
        current = c
        Task { [weak c] in
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            c?.flush()
        }
    }
    private var attempt: [String: Any]?
    func mark(_ name: String) { events.append((name, Self.now())) }
    // The answer, or the failure: the line goes now. It waited for the Remote's landing, which nothing reports any more
    // since the flick screen went, so a throw's line sat 25 s and was lost if the app went to the back (gate on 9908bc8).
    func finished(onStage: Bool = false) { answered = true; flush() }
    // The app going to the back sends what this flick has so far, rather than losing it.
    private static var watching = false
    static func watchBackground() {
        #if canImport(UIKit)
        guard !watching else { return }
        watching = true
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { current.flush() }
        }
        #endif
    }
    func remoteLanded() { mark("remote"); landed = true; FlickMeter.shared.landed(); if answered { flush() } }
    func flush() {
        guard !sent, !events.isEmpty else { return }
        sent = true
        var list: [[String: Any]] = events.map { ["name": $0.0, "at": $0.1] }
        if let a = attempt { list.insert(a, at: 0) }
        let body: [String: Any] = ["events": list]
        Task { _ = try? await TVBridge.post("timing", body, timeout: 10) }
    }
}

// Whether Tailscale is what stands between this phone and the Mac: the Mac's address is one only the tailnet reaches (a
// .ts.net name, or an address in Tailscale's own range, 100.64.0.0/10) and no interface of this phone has an address in
// that range now. Read off the phone's own interfaces; when they can't be read, nothing is blamed on Tailscale.
enum Tailnet {
    private static func onTailnet(_ ip: UInt32) -> Bool { ip >> 22 == 0x191 }
    static var up: Bool? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let i = p {
            if let a = i.pointee.ifa_addr, a.pointee.sa_family == sa_family_t(AF_INET), i.pointee.ifa_flags & UInt32(IFF_UP) != 0 {
                let ip = a.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
                if onTailnet(ip) { return true }
            }
            p = i.pointee.ifa_next
        }
        return false
    }
    static func needed(_ address: String) -> Bool {
        guard let host = URL(string: address)?.host?.lowercased() else { return false }
        if host.hasSuffix(".ts.net") { return true }
        let parts = host.split(separator: ".").compactMap { UInt32($0) }
        guard parts.count == 4, parts.allSatisfy({ $0 < 256 }) else { return false }
        return onTailnet(parts[0] << 24 | parts[1] << 16 | parts[2] << 8 | parts[3])
    }
    static var missing: Bool { needed(TVBridge.address) && up == false }
}

// The streams the Mac tried under the last send that failed (the pick and its fallbacks).
// Only those whose player came up and never played (or errored); one that never got a player isn't among them and stays
// his to pick. Nil when the Mac didn't say (an older one).
@MainActor enum TriedStreams { static var last: [String]? }
extension TVBridge {
    // Whether this Mac says "got" as a send arrives (seen once, and kept): then no word within a few seconds means the
    // send never got there. An older Mac's first word comes only after its first look at the TV (0.4 to 1.0 s as a rule,
    // 2.5 s at its slowest on record), so it is given longer.
    // 12-23 (gate B on r32, H1): which kind of Mac this is comes from the Mac itself, in every reading (`got: true` in its
    // status, bridge patch F10), so it is known before the throw and it follows the Mac if its patch is ever taken out
    // again; a "got" heard on a send says so too. Kept between launches for the first throw after opening.
    @MainActor static var saysGot = UserDefaults.standard.bool(forKey: "macSaysGot") { didSet { if saysGot != oldValue { UserDefaults.standard.set(saysGot, forKey: "macSaysGot") } } }
    // How long a send may go without a word before the app looks into it. On a Mac that says "got", silence that long
    // means the send (or its answer) was lost, and it is asked `again`. On an older one silence says nothing (its first
    // word comes after its look at the TV, or after a pick's lookup), so the Mac is asked on the side whether it is up and
    // what it is starting (`reach`, then its status) before anything is concluded.
    @MainActor static var firstWordWithin: Double { 3 }
    // Whether the Mac answers at all, asked on its own short line: `throw-state` is answered at once by a patched Mac
    // (what is starting there, whether this throw arrived) and with a 404 at once by an older one, which is an answer too.
    // Only no answer at all within the time means the Mac can't be reached; nothing else may be said to be that.
    enum Reach: Equatable { case none, old, up(starting: Bool, seen: Bool) }
    static func reach(id: String?, imdb: String?, timeout: TimeInterval = 4) async -> Reach {
        let q = (id ?? "").addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        guard let u = url("/api/tv/throw-state?id=" + q) else { return .none }
        var r = URLRequest(url: u); r.timeoutInterval = timeout; r.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (d, resp) = try? await URLSession.shared.data(for: r), let http = resp as? HTTPURLResponse else { return .none }
        guard http.statusCode == 200, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], j["got"] as? Bool == true else { return .old }
        await MainActor.run { saysGot = true }
        let st = j["starting"] as? [String: Any]
        let ours = st != nil && (imdb == nil || (st?["imdb"] as? String ?? "").isEmpty || st?["imdb"] as? String == imdb)
        return .up(starting: ours || j["flight"] as? Bool == true, seen: j["seen"] as? Bool == true)
    }
    // The ended start's answer heard again (asked `again`, the Mac's line carries `again: true`): what it was, kept, so a
    // "Try again" that hears an old failure knows the earlier start is over and may send afresh, once.
    // `ago`: seconds since that start ended, from a Mac that says (r35).
    struct Reanswer: Error { let was: Error; var ago: Double? = nil }
    // The start of a stream, followed as the Mac reports it: a line as the TV wakes, as Stremio opens, as its player
    // comes up and as the film plays, then the answer. A Mac from before this answers once, at the end, in the old way,
    // and that's taken as it always was. Each line goes to `phase` as it comes; `opened` says which kind of answer it is.
    static func playStream(_ body: [String: Any], timeout: TimeInterval = 60,
                           opened: @escaping @MainActor (Bool) -> Void,
                           phase: @escaping @MainActor (String) -> Void) async throws -> Data {
        guard let u = url("/api/tv/play-stream"), let base = URL(string: address) else { throw URLError(.badURL) }
        var r = URLRequest(url: u); r.httpMethod = "POST"; r.timeoutInterval = timeout
        r.setValue("\(base.scheme ?? "https")://\(base.host ?? "")\(base.port.map { ":\($0)" } ?? "")", forHTTPHeaderField: "Origin")
        r.setValue("1", forHTTPHeaderField: "x-dash"); r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("application/x-ndjson", forHTTPHeaderField: "Accept")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (bytes, resp) = try await URLSession.shared.bytes(for: r)
        let http = resp as? HTTPURLResponse
        let streamed = http?.statusCode == 200 && (http?.value(forHTTPHeaderField: "Content-Type") ?? "").contains("ndjson")
        await opened(streamed)
        if !streamed {
            // The old way: one answer, its meaning in the status.
            var d = Data()
            for try await b in bytes { d.append(b) }
            return try answer(d, code: http?.statusCode)
        }
        for try await line in bytes.lines {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty, let d = text.data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
            // "got": the Mac's first word, written the moment the send arrives (bridge patch 1223) and before it has looked
            // at the TV. It is no step of the start: it only says the send got there, in one trip's time, so a send that got
            // nowhere is known in seconds (TVModel.startStream's watch) rather than at the request's own minute.
            if let p = j["phase"] as? String { if p == "got" { await MainActor.run { saysGot = true } } else { await phase(p) }; continue }
            if j["ok"] as? Bool == true { return d }
            if j["error"] != nil || j["failed"] != nil {
                let said: Error
                // Every stream the Mac tried, kept for the flick to set apart; and a start called off (his own Home, another
                // app, a newer send) is not a failure.
                if j["failed"] as? String == "start" { await MainActor.run { TriedStreams.last = j["tried"] as? [String] }; said = DidNotStart() }
                // Asked `again` about a send the Mac never saw (lost on the way out) while something else is its own: the
                // flick may send it once as itself.
                else if j["error"] as? String == "Stopped", j["unseen"] as? Bool == true { said = Unseen() }
                else if j["error"] as? String == "Stopped", j["over"] as? Bool == true { said = Over() }
                else if j["error"] as? String == "Stopped", j["covered"] != nil { said = Covered() }
                else if j["failed"] as? String == "none" { said = NoStreams() }
                else if j["error"] as? String == "Stopped" { said = CancellationError() }
                else if j["retry"] as? Bool == true { said = Slow() }
                else if j["failed"] as? String == "gone" || j["gone"] as? Bool == true || (j["error"] as? String ?? "").contains("has gone") { said = Gone() }
                // The Mac was reached and the TV was not: its own reason kept (tv-offline, tv-link, tv-slow…).
                else { said = TVDown(reason: j["reason"] as? String ?? "tv-no-answer") }
                // An old answer heard again is marked as that (never an `unseen`, which is about now).
                if j["again"] as? Bool == true, !(said is Unseen) { throw Reanswer(was: said, ago: (j["ago"] as? Double).map { $0 / 1000 }) }
                throw said
            }
        }
        // Cut off before the answer, however tidily the connection was closed: a line lost, and asked about as one.
        throw URLError(.networkConnectionLost)
    }
    // What a whole answer means, as `post` reads it.
    private static func answer(_ d: Data, code: Int?) throws -> Data {
        if code == 409 {
            let retry = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["retry"] as? Bool == true
            throw retry ? Slow() as Error : Gone()
        }
        if code == 422, (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["failed"] as? String == "start" { throw DidNotStart() }
        if code == 502 || code == 504 { throw TVDown(reason: (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["reason"] as? String ?? "tv-no-answer") }
        guard code == 200 else { throw TVIntentError.noAnswer }
        return d
    }
}

// For the build's poses only: every frame that takes longer than 34 ms, with when it was, sent to the stand-in Mac, which
// writes them to a log the build keeps. Stalls come out as numbers rather than being read off a film (r21).
#if os(iOS)
@MainActor
final class HitchLog: NSObject {
    static let shared = HitchLog()
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var hitches: [[String: Any]] = []
    private var flushing: Task<Void, Never>?
    func start() {
        MainTurns.start()
        Timing.start()
        guard link == nil, UserDefaults.standard.string(forKey: "pose") != nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }
    // A check a pose makes that failed, sent with the hitches so the build can say so loudly.
    func assertFailed(_ note: String) {
        guard UserDefaults.standard.string(forKey: "pose") != nil else { return }
        print("ASSERT \(note)")
        Task { _ = try? await TVBridge.post("hitch", ["hitches": [["ms": 0, "at": Date().timeIntervalSince1970 * 1000, "note": note]]], timeout: 5) }
    }
    // What he just did (a tab changed, a page pushed or popped), written between the slow frames with its own time, so the
    // log says which move each stall belongs to. Only in the build's films run with -swipeLog YES; never on the phone.
    func note(_ text: String) {
        guard SwipeLog.on else { return }
        // Into the swipe log in every logged film, with or without a pose: the turn's holds and landings and the first
        // reading went nowhere in the films that set no pose (remote-cycle, cold-open), so the gate brief r12's cold-open cut
        // had no trace.
        SwipeLog.note(text)
        guard link != nil else { return }
        hitches.append(["ms": 0, "at": Date().timeIntervalSince1970 * 1000, "mark": text])
        flushSoon()
    }
    // A mark in any build film (a pose set), with or without -swipeLog: where a page and its safe area are, as they change,
    // so a page that moves after it has settled is read in numbers (gate A on r8, C).
    func mark(_ text: String) {
        guard link != nil else { return }
        hitches.append(["ms": 0, "at": Date().timeIntervalSince1970 * 1000, "mark": text])
        flushSoon()
    }
    private func flushSoon() {
        guard flushing == nil else { return }
        flushing = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard let self else { return }
            let batch = self.hitches; self.hitches = []; self.flushing = nil
            if !batch.isEmpty { _ = try? await TVBridge.post("hitch", ["hitches": batch], timeout: 5) }
        }
    }
    @objc private func tick(_ l: CADisplayLink) {
        defer { last = l.timestamp }
        guard last > 0 else { return }
        let gap = (l.timestamp - last) * 1000
        guard gap > 34 else { return }
        hitches.append(["ms": Int(gap), "at": Date().timeIntervalSince1970 * 1000])
        print("HITCH \(Int(gap)) ms")
        // Beside the flick's steps in the films' main log: a frame the screen really missed, unlike a long turn, which
        // can be many frames' work with no wait between.
        SwipeLog.note("late frame \(Int(gap)) ms")
        flushSoon()
    }
}
#endif

// The build's films only (-swipeLog YES): every main-thread turn over 24 ms, into the swipe log beside the flick's own
// steps (open, fade, covers, move, landed), so a held frame in a film is told apart as a stall or an animation that
// didn't run.
#if os(iOS)
enum MainTurns {
    nonisolated(unsafe) private static var woke: CFAbsoluteTime = 0
    nonisolated(unsafe) private static var started = false
    @MainActor static func start() {
        guard SwipeLog.on, !started else { return }
        started = true
        let o = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { _, a in
            let now = CFAbsoluteTimeGetCurrent()
            if a == .afterWaiting { woke = now }
            else if woke > 0 { if now - woke > 0.024 { SwipeLog.note(String(format: "main turn %.0f ms", (now - woke) * 1000)) }; woke = 0 }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes)
    }
}
#endif

// The method for speed (gate R5, 11-22): only in the build's logged runs (-swipeLog YES), never on his phone.
// - Timing.measure("step") around each suspect piece of main-thread work: "step <name> N ms" in the hitch log (8 ms and
//   over), and while it runs it's what the watchdog names.
// - The watchdog: a thread of its own pings the main thread every 40 ms; a main thread silent for 250 ms or more is logged
//   when it comes back, "main stuck N ms in <step>", the step (or the last body drawn) it was in when it went quiet.
// - Bodies: how many times each big view's body ran, every 2 s ("bodies: remote 12 playing 3 ..."), so a reading or a
//   move that redraws a page it shouldn't shows up as a count.
#if os(iOS)
enum Timing {
    nonisolated(unsafe) private static var label = "idle"
    private static let lock = NSLock()
    static var on: Bool { SwipeLog.on }
    static func set(_ s: String) { lock.lock(); label = s; lock.unlock() }
    static func now() -> String { lock.lock(); defer { lock.unlock() }; return label }
    @MainActor @discardableResult static func measure<T>(_ name: String, _ f: () throws -> T) rethrows -> T {
        guard on else { return try f() }
        let was = now(); set(name)
        let t0 = CACurrentMediaTime()
        defer {
            let ms = (CACurrentMediaTime() - t0) * 1000
            set(was)
            if ms >= 8 { HitchLog.shared.note(String(format: "step %@ %.0f ms", name, ms)) }
        }
        return try f()
    }
    // A body ran: counted, and named as what the main thread is doing until something else is.
    nonisolated(unsafe) private static var bodies: [String: Int] = [:]
    static func body(_ name: String) {
        guard on else { return }
        set("body " + name)
        lock.lock(); bodies[name, default: 0] += 1; lock.unlock()
    }
    @MainActor static func start() {
        guard on, !started else { return }
        started = true
        // The counts, every 2 s, only when something ran.
        Task { @MainActor in
            while true {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                lock.lock(); let b = bodies; bodies = [:]; lock.unlock()
                if !b.isEmpty { HitchLog.shared.note("bodies: " + b.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: " ")) }
            }
        }
        final class Watch: @unchecked Sendable {
            let lock = NSLock()
            var lastPong = CACurrentMediaTime()
            var stuckIn: String?
        }
        let w = Watch()
        let t = Thread {
            while true {
                Thread.sleep(forTimeInterval: 0.04)
                w.lock.lock()
                let gap = CACurrentMediaTime() - w.lastPong
                if gap > 0.25, w.stuckIn == nil { w.stuckIn = Timing.now() }
                w.lock.unlock()
                DispatchQueue.main.async {
                    w.lock.lock()
                    let n = CACurrentMediaTime(), g = n - w.lastPong
                    w.lastPong = n
                    let what = w.stuckIn ?? Timing.now()
                    if g > 0.25 { w.stuckIn = nil }
                    w.lock.unlock()
                    // The main thread is free again: what it names next must have run since. The last body drawn stayed the
                    // label until another ran, so a push's first-build stall read "main stuck 275 ms in body card" with no
                    // card drawn in the move (gate 2 on chumby-fix-1127: no "bodies: card" in any push's window).
                    Timing.set("idle")
                    if g > 0.25 { MainActor.assumeIsolated { HitchLog.shared.note(String(format: "main stuck %.0f ms in %@", g * 1000, what)) } }
                }
            }
        }
        t.name = "main-watchdog"; t.qualityOfService = .userInteractive
        t.start()
    }
    @MainActor private static var started = false
}
// How long a move takes from his finger to its first frame on screen (a title page pushed, a tab changed), for the
// build's logged runs only (-swipeLog YES): "open <name> N ms" in the hitch log, timed to the display's next frame after
// the page appeared, so a slow first build shows as a number (11-25 target: under about 150 ms).
@MainActor
enum SpeedMark {
    private static var started: [String: CFTimeInterval] = [:]
    static func begin(_ name: String) { guard Timing.on else { return }; started[name] = CACurrentMediaTime() }
    static func cancel(_ name: String) { started[name] = nil }
    static func end(_ name: String) {
        guard Timing.on, let t0 = started.removeValue(forKey: name) else { return }
        // The frame after this one: the appearing page's first draw has been committed by then.
        final class Once: NSObject {
            let fire: () -> Void
            init(_ f: @escaping () -> Void) { fire = f }
            @objc func tick(_ l: CADisplayLink) { l.invalidate(); fire() }
        }
        let once = Once { HitchLog.shared.note(String(format: "open %@ %.0f ms", name, (CACurrentMediaTime() - t0) * 1000)) }
        let l = CADisplayLink(target: once, selector: #selector(Once.tick(_:)))
        l.add(to: .main, forMode: .common)
    }
}
#else
enum SpeedMark { static func begin(_ name: String) {}; static func end(_ name: String) {}; static func cancel(_ name: String) {} }
enum Timing {
    static func measure<T>(_ name: String, _ f: () throws -> T) rethrows -> T { try f() }
    static func body(_ name: String) {}
    static func start() {}
}
#endif
