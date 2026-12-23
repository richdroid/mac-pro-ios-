// The reachability reckoning (Sources/MacReach.swift) and the wire under it, case by case, with no Mac and no phone:
// (With a port, against the stand-in Mac's troubles, ci/mock-link.js, as the app would meet them: `/tmp/link-tests 9103`.)
//   swiftc -swift-version 5 -parse-as-library Shared/Phrases.swift Sources/MacReach.swift ci/link-tests.swift -o /tmp/link-tests && /tmp/link-tests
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
    static func main() async {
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

        print("the door")
        t.check("a port nothing listens on: shut, at once", await { let b = Date(); let o = await Door.opens(URL(string: "http://127.0.0.1:9")!); return !o && Date().timeIntervalSince(b) < 3 }())
        t.end()
    }
}
