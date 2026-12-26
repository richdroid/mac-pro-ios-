// The reachability reckoning (Sources/MacReach.swift) and the wire under it, case by case, with no Mac and no phone:
// (With a port, against the stand-in Mac's troubles, ci/mock-link.js, as the app would meet them: `/tmp/link-tests 9103`.)
// (With `lanes`, the wire's own connections against ci/wire-stand.js: `node ci/wire-stand.js & /tmp/link-tests lanes`.)
//   swiftc -swift-version 5 -parse-as-library Shared/Phrases.swift Sources/MacReach.swift Sources/MacReply.swift ci/link-tests.swift -o /tmp/link-tests && /tmp/link-tests
import Foundation

final class Tally: @unchecked Sendable {
    private let lock = NSLock(); private var n = 0, bad = 0
    func check(_ what: String, _ ok: Bool) { lock.lock(); n += 1; if !ok { bad += 1 }; lock.unlock(); print(ok ? "  ok   \(what)" : "  FAIL \(what)") }
    func end() -> Never { print("\(n - bad) of \(n)"); exit(bad == 0 ? 0 : 1) }
}
let t = Tally()
let zero = Date(timeIntervalSince1970: 1_000_000)
func at(_ s: Double) -> Date { zero.addingTimeInterval(s) }

final class Log: @unchecked Sendable {
    private let lock = NSLock(); private var a: [String] = []
    func add(_ s: String) { lock.lock(); a.append(s); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return a }
    func count(_ s: String) -> Int { all.filter { $0 == s }.count }
}
func request(_ path: String, post: Bool = false, within: Double) -> URLRequest {
    var r = URLRequest(url: URL(string: "https://mac.example" + path)!); r.httpMethod = post ? "POST" : "GET"; r.timeoutInterval = within; return r
}
func reply(_ code: Int, _ body: String = "{}") -> (Data, URLResponse) {
    (Data(body.utf8), HTTPURLResponse(url: URL(string: "https://mac.example")!, statusCode: code, httpVersion: nil, headerFields: nil)!)
}
func wire(_ log: Log, second: Double = 0.15, _ carry: @escaping Wire.Carry) -> Wire {
    Wire(second: second, between: 0.05, carry: carry, tell: { n in
        switch n { case .answered: log.add("answered"); case .turnedAway(let c): log.add("turned \(c)"); case .missed: log.add("missed") }
    })
}

@main struct Tests {
    // The app's own two loops for a minute against one of the stand-in Mac's troubles: the states Reach goes through, each
    // with its second, and the longest stretch without an answer.
    @MainActor static func meet(_ port: Int, _ seconds: Double) async {
        let from = Date(), base = "http://127.0.0.1:\(port)"
        var said: [String] = [], landed: [Double] = [0]
        var now: Double { Date().timeIntervalSince(from) }
        let watch = Reach.shared.$state.sink { v in said.append(String(format: "%.0f s %@", Date().timeIntervalSince(from), "\(v)")) }
        func loop(_ path: String, _ within: Double, _ every: Double) async {
            while now < seconds {
                let began = now
                var r = URLRequest(url: URL(string: base + path)!); r.timeoutInterval = within
                if let (_, resp) = try? await Wire.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 { landed.append(now) }
                try? await Task.sleep(nanoseconds: UInt64(max(0.2, every - (now - began)) * 1e9))
            }
        }
        async let a: Void = loop("/api/live", 6, 1); async let b: Void = loop("/api/status", 12, 2)
        _ = await (a, b)
        watch.cancel()
        let gap = zip(landed.sorted(), landed.sorted().dropFirst()).map { $1 - $0 }.max() ?? 0
        print("\(port): " + said.joined(separator: ", ") + String(format: "; %d answers, longest gap %.1f s", landed.count - 1, gap))
    }
    // The real connections, against a stand-in Mac that speaks as Tailscale does (HTTP/2, everything on one connection).
    final class Trust: NSObject, URLSessionDelegate {
        func urlSession(_ s: URLSession, didReceive c: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            c.protectionSpace.host == "127.0.0.1" ? (.useCredential, c.protectionSpace.serverTrust.map { URLCredential(trust: $0) }) : (.performDefaultHandling, nil)
        }
    }
    static func lanes() async {
        func stand(_ port: Int, _ log: Log) -> (Wire, (String, Double) -> URLRequest) {
            let w = Wire(second: 0.6, between: 0.05, make: { let c = URLSessionConfiguration.ephemeral; c.urlCache = nil; return URLSession(configuration: c, delegate: Trust(), delegateQueue: nil) },
                         tell: { n in if case .missed = n { log.add("missed") } })
            return (w, { p, t in var r = URLRequest(url: URL(string: "https://127.0.0.1:\(port)" + p)!); r.timeoutInterval = t; r.cachePolicy = .reloadIgnoringLocalCacheData; return r })
        }
        func asked(_ w: Wire, _ r: URLRequest) async -> Int { (try? await w.data(for: r)).flatMap { String(data: $0.0, encoding: .utf8) }.flatMap(Int.init) ?? -1 }
        // 9131: the first look at the status is slow, and a reading that takes the Mac 6 s is out beside it.
        var log = Log()
        var (w, r) = stand(9131, log)
        var from = Date()
        let slow = Task { [w, r] in try? await w.data(for: r("/api/mac/storage", 20)) }
        try? await Task.sleep(nanoseconds: 100_000_000)
        let quick = try? await w.data(for: r("/api/status", 10))
        t.check("the first connection slow: the second one answers", quick != nil && Date().timeIntervalSince(from) < 3)
        let kept = await slow.value
        t.check("the slow reading beside it still lands", kept != nil && log.all.isEmpty)
        t.check("and the Mac worked it out once, not again", await asked(w, r("/count?/api/mac/storage", 5)) == 1)
        // 9132: the first connection is dead: nothing on it is ever answered.
        log = Log(); (w, r) = stand(9132, log); from = Date()
        let stuck = Task { [w, r] in try? await w.data(for: r("/api/mac/storage", 20)) }
        try? await Task.sleep(nanoseconds: 100_000_000)
        let live = try? await w.data(for: r("/api/status", 10))
        t.check("a dead first connection: the second one answers", live != nil && Date().timeIntervalSince(from) < 3)
        let again = await stuck.value
        t.check("and the reading stuck on it is asked again well before its limit", again != nil && Date().timeIntervalSince(from) < 8 && log.all.isEmpty)
        // 9133: cut off with six readings out.
        log = Log(); (w, r) = stand(9133, log)
        let six = await withTaskGroup(of: Bool.self) { [w, r] g in
            for i in 0..<6 { g.addTask { (try? await w.data(for: r("/api/slow/\(i)", 10))) != nil } }
            return await g.reduce(into: 0) { $0 += $1 ? 1 : 0 }
        }
        t.check("cut off with six readings out: all six land, none a miss", six == 6 && log.all.isEmpty)
        var most = 0
        for i in 0..<6 { most = max(most, await asked(w, r("/count?/api/slow/\(i)", 5))) }
        t.check("each asked twice at most", most == 2)
        t.end()
    }
    static func main() async {
        if CommandLine.arguments.dropFirst().first == "lanes" { await lanes() }
        if let port = CommandLine.arguments.dropFirst().first.flatMap(Int.init) { await meet(port, CommandLine.arguments.dropFirst(2).first.flatMap(Double.init) ?? 62); return }
        print("what is said, and when")
        var s = LinkSense(now: zero)
        t.check("nothing asked: live", s.state(at(1)) == .live)
        s.missed(started: at(0), at(12)); s.missed(started: at(14), at(24))
        t.check("24 s of misses: nothing said yet", s.state(at(24)) == .waiting)
        t.check("the door is wanted well before anything is said", s.wantsDoor(at(9)))
        t.check("and not again within six seconds", !s.wantsDoor(at(12)))
        t.check("25 s of misses, the door not tried: still nothing (never a guess)", s.state(at(30)) == .waiting)
        s.doorSaid(open: false, at(28))
        t.check("the door shut: can't reach the Mac", s.state(at(30)) == .away)
        s.doorSaid(open: true, at(31))
        t.check("the door opens: on, but busy", s.state(at(32)) == .busy)
        t.check("a door tried long ago is no proof", s.state(at(60)) == .waiting)
        s.answered(at(61))
        t.check("one answer: live at once", s.state(at(61)) == .live && !s.failing)

        s = LinkSense(now: zero)
        s.missed(started: at(0), at(26)); s.doorSaid(open: false, at(26))
        t.check("one miss alone, however long, says nothing", s.state(at(27)) == .waiting)

        s = LinkSense(now: zero)
        for i in 0..<40 { s.turnedAway(502, at(Double(i))) }
        t.check("40 s of 502: the dashboard is restarting, never away", s.state(at(40)) == .restarting)
        s.doorSaid(open: false, at(40))
        t.check("and a door that didn't open a moment ago doesn't change it", s.state(at(41)) == .restarting)
        t.check("20 s of 502: nothing said (a restart takes seconds)", { var q = LinkSense(now: zero); for i in 0..<20 { q.turnedAway(502, at(Double(i))) }; return q.state(at(20)) == .waiting }())

        s = LinkSense(now: zero)
        for i in 0..<30 { s.turnedAway(403, at(Double(i))) }
        t.check("30 s of 403: this iPhone isn't recognised", s.state(at(30)) == .stranger)

        s = LinkSense(now: zero, known: true)
        for i in 0..<40 { s.turnedAway(403, at(Double(i))) }
        t.check("40 s of 403 to an iPhone it has let in before: its dashboard has just restarted", s.state(at(40)) == .restarting)
        for i in 40..<95 { s.turnedAway(403, at(Double(i))) }
        t.check("95 s of it: not recognised after all", s.state(at(95)) == .stranger)
        t.check("one answer, and the Mac knows this iPhone", { var q = LinkSense(now: zero); q.answered(at(1)); return q.known }())

        s = LinkSense(now: zero); s.path(online: false)
        s.missed(started: at(0), at(1)); s.missed(started: at(2), at(3)); s.missed(started: at(26), at(26))
        t.check("no connection on the phone: offline, not the Mac's fault", s.state(at(26)) == .offline)

        s = LinkSense(now: zero)
        s.missed(started: at(0), at(12)); s.missed(started: at(14), at(26)); s.doorSaid(open: false, at(26))
        s.cameForward(at(600))
        t.check("back in front: a clean slate", s.state(at(600)) == .live)
        s.missed(started: at(580), at(612)); s.missed(started: at(614), at(624)); s.doorSaid(open: false, at(624))
        t.check("24 s after coming back: nothing said, whenever the ask began", s.state(at(624)) == .waiting)
        s.missed(started: at(625), at(626))
        t.check("26 s after: said", s.state(at(626)) == .away)
        t.check("heard lately", { var q = LinkSense(now: zero); q.answered(at(5)); return q.heard(at(15)) && !q.heard(at(25)) }())
        t.check("only away or a stranger sends him to Tailscale", LinkState.away.checkTailscale && LinkState.stranger.checkTailscale && !LinkState.restarting.checkTailscale && !LinkState.busy.checkTailscale && !LinkState.offline.checkTailscale)
        t.check("only away says it can't reach the Mac", [LinkState.live, .waiting, .slow, .busy, .restarting, .stranger, .offline].allSatisfy { !$0.words.contains("reach") && !$0.short.contains("reach") })

        print("the wire: readings")
        var log = Log()
        var w = wire(log) { _, _ in try await Task.sleep(nanoseconds: 60_000_000_000); return reply(200) }
        var began = Date()
        do { _ = try await w.data(for: request("/api/mac/storage", within: 0.4)); t.check("a silent Mac ends in a failure", false) }
        catch { t.check("a request never outlives its limit", (error as? URLError)?.code == .timedOut && Date().timeIntervalSince(began) < 1.5) }
        t.check("and is one miss", log.all == ["missed"])

        log = Log(); let l1 = log
        w = wire(log) { _, n in l1.add("ask \(n)"); if n == 0 { try await Task.sleep(nanoseconds: 60_000_000_000) }; return reply(200, #"{"a":1}"#) }
        began = Date()
        let got = try? await w.data(for: request("/api/status", within: 5))
        t.check("a dead connection: the second one answers", got != nil && Date().timeIntervalSince(began) < 1 && log.count("ask 1") == 1)
        log = Log(); let l2 = log
        w = wire(log) { _, n in l2.add("ask \(n)"); try await Task.sleep(nanoseconds: 400_000_000); return reply(200) }
        _ = try? await w.data(for: request("/api/mac/storage", within: 5))
        t.check("a slow reading that's always slow is asked once", log.count("ask 0") == 1 && log.count("ask 1") == 0)

        log = Log(); let l3 = log
        w = wire(log) { _, _ in l3.add("ask"); return l3.count("ask") < 4 ? reply(502, "") : reply(200) }
        let back = try? await w.data(for: request("/api/status", within: 5))
        t.check("restarting: asked again until it's back", (back?.1 as? HTTPURLResponse)?.statusCode == 200 && log.count("turned 502") == 3 && log.count("missed") == 0)
        log = Log(); let l4 = log
        w = wire(log) { _, _ in l4.add("ask"); return reply(503, #"{"error":"the build list could not be read"}"#) }
        let own = try? await w.data(for: request("/api/ios-history", within: 1))
        t.check("a 503 with the dashboard's own words is an answer", (own?.1 as? HTTPURLResponse)?.statusCode == 503 && log.count("ask") == 1 && log.count("answered") == 1)
        log = Log(); let l5 = log
        w = wire(log) { _, _ in l5.add("ask"); if l5.count("ask") == 1 { throw URLError(.networkConnectionLost) }; return reply(200) }
        let cut = try? await w.data(for: request("/api/procs", within: 5))
        t.check("a reading cut off is asked again at once, and is no miss", cut != nil && log.count("missed") == 0)

        print("the wire: presses")
        log = Log(); let p1 = log
        w = wire(log) { _, _ in p1.add("ask"); return p1.count("ask") < 3 ? reply(503, #"{"error":"The Mac’s bridge is restarting.","reason":"bridge-restarting"}"#) : reply(200) }
        let skip = try? await w.data(for: request("/api/mac/music/control", post: true, within: 5))
        t.check("a skip while it restarts: sent until taken, once", (skip?.1 as? HTTPURLResponse)?.statusCode == 200 && log.count("ask") == 3)
        log = Log(); let p2 = log
        w = wire(log) { _, _ in p2.add("ask"); return reply(502, "") }
        let maybe = try? await w.data(for: request("/api/mac/music/control", post: true, within: 5))
        t.check("a skip cut off by a bare 502 may have run: never sent twice", (maybe?.1 as? HTTPURLResponse)?.statusCode == 502 && log.count("ask") == 1)
        log = Log(); let p3 = log
        w = wire(log) { _, _ in p3.add("ask"); return p3.count("ask") < 3 ? reply(502, "") : reply(200) }
        let vol = try? await w.data(for: request("/api/mac/audio/volume", post: true, within: 5))
        t.check("a volume cut off by one is: it only sets", (vol?.1 as? HTTPURLResponse)?.statusCode == 200 && log.count("ask") == 3)
        log = Log(); let p4 = log
        w = wire(log) { _, _ in p4.add("ask"); try await Task.sleep(nanoseconds: 60_000_000_000); return reply(200) }
        _ = try? await w.data(for: request("/api/action/app-quit", post: true, within: 0.4))
        t.check("a press with no answer is sent once", log.count("ask") == 1 && log.count("missed") == 1)
        log = Log(); let p5 = log
        w = wire(log) { _, _ in p5.add("ask"); if p5.count("ask") < 3 { throw URLError(.cannotConnectToHost) }; return reply(200) }
        let door = try? await w.data(for: request("/api/action/app-quit", post: true, within: 5))
        t.check("one that never left the phone is sent again", door != nil && log.count("ask") == 3)
        log = Log(); let p6 = log
        w = wire(log) { _, _ in p6.add("ask"); return reply(502, #"{"ok":false,"say":"That code didn’t work."}"#) }
        let sign = try? await w.data(for: request("/api/claude/login/start", post: true, within: 5))
        t.check("a 502 with the Mac's own words is its answer", sign != nil && log.count("ask") == 1 && log.count("answered") == 1)
        log = Log()
        w = wire(log) { _, _ in try await Task.sleep(nanoseconds: 60_000_000_000); return reply(200) }
        let w7 = w, left = Task { try await w7.data(for: request("/api/status", within: 30)) }
        try? await Task.sleep(nanoseconds: 100_000_000); left.cancel(); _ = try? await left.value
        try? await Task.sleep(nanoseconds: 50_000_000)
        t.check("leaving a page is no miss", log.all.isEmpty)

        log = Log(); let p7 = log
        w = wire(log) { _, _ in p7.add("ask"); return reply(403, #"{"error":"Needs admin: run it on the Mac."}"#) }
        _ = try? await w.data(for: request("/api/mac/startup/action", post: true, within: 5))
        t.check("a 403 with its reason is the Mac's answer, not a stranger's", log.count("answered") == 1 && log.count("turned 403") == 0)
        log = Log()
        w = wire(log) { _, _ in reply(403, "Open this through Tailscale, signed in as the Mac owner.") }
        _ = try? await w.data(for: request("/api/status", within: 5))
        t.check("the door's own 403 isn't an answer", log.all == ["turned 403"])

        print("refusals")
        func d(_ s: String) -> Data { Data(s.utf8) }
        t.check("a 404 with nothing said: an older Mac", MacReply.older(404, d("")) && MacReply.older(404, d("Not here. Sessions are in the Mac Pro app now.")) && MacReply.older(404, d(#"{"error":"unknown action"}"#)))
        t.check("a 404 that says why isn't", !MacReply.older(404, d(#"{"ok":false,"say":"That isn’t on the Mac any more."}"#)) && !MacReply.older(404, d(#"{"error":"Only through Tailscale."}"#)) && !MacReply.older(500, d("")))
        func said(_ code: Int, _ b: String) -> String { APIError.reply(code, d(b)).localizedDescription }
        t.check("a file gone, in the Mac's words", said(404, #"{"ok":false,"say":"That isn’t on the Mac any more."}"#) == "That isn’t on the Mac any more.")
        t.check("a speaker no longer paired", said(404, #"{"ok":false,"say":"That speaker isn’t paired with the Mac any more."}"#) == "That speaker isn’t paired with the Mac any more.")
        t.check("a folder deleted is known to be gone", { if case .gone(let w) = APIError.reply(404, d(#"{"error":"That folder isn’t there any more.","gone":true}"#)) { return w == "That folder isn’t there any more." }; return false }())
        t.check("a 403 with its reason", said(403, #"{"error":"Needs admin: run it on the Mac.","command":"x"}"#) == "Needs admin: run it on the Mac.")
        t.check("the door's 403: never a stranger before Reach says so", { let w = said(403, "Open this through Tailscale"); return w.contains("restarts") && !w.contains("recognise") }())
        t.check("and then it is", APIError.door(.stranger).contains("recognise"))
        t.check("an unknown action", said(404, #"{"error":"unknown action"}"#).hasPrefix("The Mac can’t do that yet"))
        t.check("a dashboard on its way back", said(502, "") == APIError.say(502) && said(503, #"{"error":"x","reason":"bridge-restarting"}"#) == APIError.say(503))

        print("a press that failed, in words")
        let unsent: [URLError.Code] = [.cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .secureConnectionFailed], lost: [URLError.Code] = [.timedOut, .networkConnectionLost]
        let undecided: [LinkState] = [.live, .waiting, .slow, .busy, .restarting]
        t.check("never \"can't reach the Mac\" while Reach hasn't said it", (unsent + lost).allSatisfy { c in undecided.allSatisfy { w in [true, false].allSatisfy { h in !MacReply.missed(c, why: w, heard: h).contains("reach") && !MacReply.missedBriefly(c, why: w, heard: h).contains("reach") } } })
        t.check("and it is said once Reach has", MacReply.missed(.cannotConnectToHost, why: .away, heard: false) == Phrase.macAway && MacReply.missedBriefly(.timedOut, why: .away, heard: false) == "can’t reach the Mac")
        t.check("one that never left says so", MacReply.missed(.cannotConnectToHost, why: .waiting, heard: false) == MacReply.unsentWords)
        t.check("one with no answer is never called not done", lost.allSatisfy { MacReply.missed($0, why: .waiting, heard: false).hasPrefix("The Mac didn’t answer") && MacReply.unheard(URLError($0)) } && unsent.allSatisfy { !MacReply.unheard(URLError($0)) })
        t.check("a bare 502 may have run too; a refusal didn't", MacReply.unheard(APIError.status(502)) && !MacReply.unheard(APIError.status(404)) && !MacReply.unheard(APIError.message("no")))
        t.check("the phone's own connection", MacReply.missed(.notConnectedToInternet, why: .live, heard: true) == LinkState.offline.words)

        print("the door")
        t.check("a port nothing listens on: shut, at once", await { let b = Date(); let o = await Door.opens(URL(string: "http://127.0.0.1:9")!); return !o && Date().timeIntervalSince(b) < 3 }())
        t.end()
    }
}
