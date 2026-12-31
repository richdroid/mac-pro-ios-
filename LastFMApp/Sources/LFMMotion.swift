import Foundation
#if canImport(UIKit)
import UIKit
import QuartzCore
#if canImport(MetricKit)
import MetricKit
#endif

// Motion telemetry on his own phone (2026-11-26, after build 80: "smoothness is still very off esp the scroll"). The CI
// simulator's frame numbers never matched what he felt on the device, so the device measures itself: every touch
// opens an episode (a tap, a sideways swipe, a vertical scroll), timed by a display link from touch-down until the
// motion it started has had time to finish (a landing, a push's turnstile, a list's deceleration). Each episode is
// one line: its kind, the screen, the posture, the display's rate, how many frames were due and how many came, the
// longest gap and the hitch time per second, the finger's phase and the motion after it apart. Lines go to the Mac's
// bridge in small batches (POST /api/lastfm/motion, the address the app already uses for Claude's pieces); while the
// bridge can't take them they wait on disk. Nothing runs between touches: the link exists only inside an episode.
// MetricKit's daily animation and hang figures go the same way when the system hands them over.
@MainActor final class MotionProbe: NSObject {
    static let shared = MotionProbe()

    // The screen in front (RootView names it from the navigation path).
    static var screen = "home"

    private var link: CADisplayLink?
    private var watcher: TouchWatcher?
    private var ep: Episode?
    private var started = false

    private static let bridge: URL? = {
        var a = (UserDefaults.standard.string(forKey: "address") ?? "").trimmingCharacters(in: .whitespaces)
        if a.isEmpty { a = (Bundle.main.object(forInfoDictionaryKey: "DefaultAddress") as? String ?? "").trimmingCharacters(in: .whitespaces) }
        guard !a.isEmpty else { return nil }
        if !a.contains("://") { a = "https://" + a }
        while a.hasSuffix("/") { a.removeLast() }
        return URL(string: a + "/api/lastfm/motion")
    }()
    private static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    private static let outbox = MotionOutbox(bridge: bridge, device: ["model": model, "os": UIDevice.current.systemVersion, "build": build])

    // On only with a bridge to send to, never on the mock or in the build's films (-motion NO switches it off).
    // (-motionFile YES beside -launchLog: the build's own check of the recorder, its lines written to Caches/motion.txt and sent nowhere.)
    private static let toFile = LaunchLog.on && UserDefaults.standard.bool(forKey: "motionFile")
    var on: Bool { Self.toFile || Self.bridge != nil && !LastFM.shared.mock && UserDefaults.standard.object(forKey: "motion") as? String != "NO" }

    // Once the window exists: the touch watcher on it, MetricKit's subscriber, the batch left from last time.
    func start() {
        guard !started, on else { return }
        guard let win = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.start() }
            return
        }
        started = true
        let w = TouchWatcher(target: nil, action: nil)
        w.probe = self
        win.addGestureRecognizer(w)
        watcher = w
        #if canImport(MetricKit)
        MXMetricManager.shared.add(MetricSink.shared)
        #endif
        StallSampler.shared.start()
        // An episode the app leaves mid-way (home button, a call, the lock) measures the app asleep, not a hitch: build
        // 85's "vscroll home worst 85,779 ms" was one. It is thrown away, not sent.
        for n in [UIApplication.willResignActiveNotification, UIApplication.didEnterBackgroundNotification] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { MotionProbe.shared.discard() }
            }
        }
        Self.outbox.begin()
    }
    func discard() {
        guard ep != nil else { return }
        ep = nil
        stopLink()
    }

    // MARK: Episodes

    struct Phase {
        var frames = 0, missed = 0, late = 0
        var worst: Double = 0, hitch: Double = 0, span: Double = 0
        mutating func add(gap: Double, interval: Double) {
            frames += 1; span += gap
            worst = max(worst, gap)
            if gap > interval * 1.5 {
                late += 1
                missed += max(1, Int((gap / interval).rounded()) - 1)
                hitch += gap - interval
            }
        }
        var json: [String: Any] {
            ["frames": frames, "missed": missed, "late": late, "worst_ms": round1(worst * 1000), "hitch_ms": round1(hitch * 1000),
             "dur_ms": round1(span * 1000)]
        }
    }
    final class Episode {
        let began: CFTimeInterval
        let screen: String
        var screenEnd: String
        var lifted: CFTimeInterval?
        var until: CFTimeInterval
        var start = CGPoint.zero, travel = CGPoint.zero, maxTravel: CGFloat = 0
        var drag = Phase(), after = Phase()
        var last: CFTimeInterval = 0
        // The first tick's time against the touch (below 0: it is of a frame before the finger came down), and from the touch to the
        // first frame after it.
        var stamp: Double?, first: Double?
        // The longest frame that began after the touch: `worst` as it always was, less the one the first tick's old time makes.
        var worstSince = 0.0
        var interval: Double = 1.0 / 60
        var intervals: [Double: Int] = [:]
        var notes: [String] = []
        var stalls: [[String: Any]] = []
        var touches = 1
        // Each late frame: when, how long, and how much of it the main thread was working (little: the display or the system
        // was late, not the app; run on his phone, where no profiler is).
        var gaps: [[String: Any]] = []
        var cpu = ThreadCPU.ms()
        init(at t: CFTimeInterval, screen: String) { began = t; until = t + 30; self.screen = screen; screenEnd = screen }
        var kind: String {
            if maxTravel < 10 { return "tap" }
            return abs(travel.x) >= abs(travel.y) ? "hswipe" : "vscroll"
        }
    }

    fileprivate func touchBegan(at p: CGPoint) {
        let now = CACurrentMediaTime()
        if let e = ep {
            // A second touch inside an episode's tail (a flick then a flick): the old one ends, a new one begins.
            if e.lifted != nil { close(now) } else { e.touches += 1; return }
        }
        let e = Episode(at: now, screen: Self.screen)
        e.start = p
        ep = e
        if link == nil {
            let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
            let maxFPS = Float(UIScreen.main.maximumFramesPerSecond)
            l.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, maxFPS), maximum: maxFPS, preferred: maxFPS)
            l.add(to: .main, forMode: .common)
            link = l
        }
        StallSampler.beat = CACurrentMediaTime()
        StallSampler.armed = true
    }
    fileprivate func touchMoved(to p: CGPoint) {
        guard let e = ep, e.lifted == nil else { return }
        e.travel = CGPoint(x: p.x - e.start.x, y: p.y - e.start.y)
        e.maxTravel = max(e.maxTravel, hypot(e.travel.x, e.travel.y))
    }
    fileprivate func touchEnded(at p: CGPoint?) {
        guard let e = ep, e.lifted == nil else { return }
        if e.touches > 1 { e.touches -= 1; return }
        if let p { touchMoved(to: p) }
        let now = CACurrentMediaTime()
        e.lifted = now
        // How long the motion a touch starts can run: a tap's push (turn-out, push, turn-in ≈ 0.7 s, plus a stall), a
        // swipe's landing (0.35 s), a list's deceleration (up to ~2 s).
        switch e.kind {
        case "tap": e.until = now + 1.4
        case "hswipe": e.until = now + 0.9
        default: e.until = now + 2.2
        }
    }

    // A pivot's or the panorama's landing, a push, a back: named in the episode it falls in.
    func note(_ s: String) {
        guard let e = ep else { return }
        e.notes.append(String(format: "%.0f ", (CACurrentMediaTime() - e.began) * 1000) + s)
    }
    nonisolated static func stall(_ ms: Double, at t: CFTimeInterval, frames: [String]) {
        Task { @MainActor in shared.ep?.stalls.append(["at_ms": round1((t - (shared.ep?.began ?? t)) * 1000), "ms": round1(ms), "stack": Array(frames.prefix(18))]) }
    }

    @objc private func tick(_ l: CADisplayLink) {
        guard let e = ep else { stopLink(); return }
        let now = l.timestamp
        let interval = max(l.targetTimestamp - l.timestamp, 1.0 / 240)
        StallSampler.beat = now
        // A gap of more than 8 s with the app not active is a suspension the notifications missed (Control Centre,
        // a banner pulled down): drop the episode.
        if e.last > 0, now - e.last > 8, UIApplication.shared.applicationState != .active { discard(); return }
        let cpu = ThreadCPU.ms()
        // The link is made at the touch, and its first tick can carry the time of a frame before it: the first frame then has the wait of a
        // still screen in it. Every figure is counted as it always was, so two builds are compared by one measure; what is new is
        // said beside them (stamp_ms, first_ms, worst_since_ms).
        if e.stamp == nil { e.stamp = now - e.began }
        if e.first == nil, now >= e.began { e.first = now - e.began }
        if e.last > 0 {
            let gap = now - e.last
            if e.last >= e.began { e.worstSince = max(e.worstSince, gap) }
            if gap > e.interval * 1.5, e.gaps.count < 8 {
                e.gaps.append(["at_ms": round1((e.last - e.began) * 1000), "ms": round1(gap * 1000), "work_ms": round1(cpu - e.cpu), "down": e.lifted == nil])
            }
            if let lifted = e.lifted, now > lifted { e.after.add(gap: gap, interval: e.interval) } else { e.drag.add(gap: gap, interval: e.interval) }
        }
        e.cpu = cpu
        e.interval = interval
        let key = (1 / interval).rounded()
        e.intervals[key, default: 0] += 1
        e.last = now
        if now >= e.until { close(now) }
    }

    private func close(_ now: CFTimeInterval) {
        guard let e = ep else { return }
        ep = nil
        e.screenEnd = Self.screen
        stopLink()
        let all = e.drag.frames + e.after.frames
        guard all > 2 else { return }
        let span = e.drag.span + e.after.span
        let hitch = e.drag.hitch + e.after.hitch
        let rate = e.intervals.max { $0.value < $1.value }?.key ?? 60
        let size = Win.bounds.size
        var line: [String: Any] = [
            "at": Date(),
            "build": Self.build,
            "kind": e.kind,
            "screen": e.screen,
            "posture": Self.posture(size),
            "size": "\(Int(size.width))x\(Int(size.height))",
            "fps": Int(rate),
            "max_fps": UIScreen.main.maximumFramesPerSecond,
            "dur_ms": round1(span * 1000),
            "expected": Int((span * rate).rounded()),
            "delivered": all,
            "missed": e.drag.missed + e.after.missed,
            "worst_ms": round1(max(e.drag.worst, e.after.worst) * 1000),
            "hitch_ms_per_s": span > 0 ? round1(hitch * 1000 / span) : 0,
            "drag": e.drag.json, "after": e.after.json,
            "dx": Int(e.travel.x), "dy": Int(e.travel.y),
            "rates": Dictionary(uniqueKeysWithValues: e.intervals.map { ("\(Int($0.key))", $0.value) }),
            "lpm": ProcessInfo.processInfo.isLowPowerModeEnabled,
            "thermal": ProcessInfo.processInfo.thermalState.rawValue,
        ]
        if e.screenEnd != e.screen { line["screen_end"] = e.screenEnd }
        if let s = e.stamp { line["stamp_ms"] = round1(s * 1000) }
        if let f = e.first { line["first_ms"] = round1(f * 1000) }
        line["worst_since_ms"] = round1(e.worstSince * 1000)
        if !e.notes.isEmpty { line["notes"] = e.notes }
        if !e.stalls.isEmpty { line["stalls"] = e.stalls }
        if !e.gaps.isEmpty { line["gaps"] = e.gaps }
        add(line)
    }
    private func stopLink() {
        link?.invalidate(); link = nil
        StallSampler.armed = StallSampler.always
    }

    static func posture(_ s: CGSize) -> String {
        if s.width < 500 { return s.width < s.height ? "folded" : "folded-land" }
        return s.height >= s.width ? "upright" : "flat"
    }

    // MARK: Sending

    // Handed over and forgotten: nothing of it is worked out, written or sent on the main thread (MotionOutbox). `at` may be a Date.
    func add(_ line: [String: Any]) {
        guard Self.toFile else { Self.outbox.add(line); return }
        var line = line; line["at"] = nil
        guard JSONSerialization.isValidJSONObject(line), let d = try? JSONSerialization.data(withJSONObject: line, options: .sortedKeys) else { return }
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("motion.txt")
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(d + Data("\n".utf8)); try? h.close() } else { try? (d + Data("\n".utf8)).write(to: url) }
    }
    // The app is leaving the front: what is waiting goes now.
    func flush() { Self.outbox.flush() }
    private static let model: String = {
        var s = utsname(); uname(&s)
        return withUnsafeBytes(of: &s.machine) { b in String(decoding: b.prefix { $0 != 0 }, as: UTF8.self) }
    }()
}

private func round1(_ v: Double) -> Double { (v * 10).rounded() / 10 }

// The measured lines on their way to the Mac, on a queue of their own. Until 12-24 the main thread encoded and rewrote every
// waiting line as an episode closed, and an episode closes as the next touch comes down: on his own phone (builds 85 to 215,
// 1,130 episodes) 49 to 60 % of the drags that closed one began with a late frame, against 9 to 28 % of the others, and the
// frame was longer the more lines were waiting (14 ms with few, 24 to 36 ms once the Mac had been out of reach for a while).
// The measuring was a part of the jank it measured. Now a line is encoded here and added to the end of the file; the file is
// written anew only after a batch has gone.
final class MotionOutbox: @unchecked Sendable {
    private struct Handed: @unchecked Sendable { let line: [String: Any] }
    private let q = DispatchQueue(label: "rotation.motion.outbox", qos: .utility)
    private let bridge: URL?
    private let device: Data
    private let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("motion-pending.jsonl")
    private var lines: [Data] = []
    private var loaded = false, due = false, sending = false
    private let clock = ISO8601DateFormatter()
    private let most = 3000
    // Bytes per batch. The bridge refuses a body over 2 MB by dropping the connection, and from 11-28 05:12Z (build 85's
    // first MetricKit delivery) every batch of 200 lines was over it, so nothing from 86 to 92 ever arrived: the same
    // head batch was sent and refused at each flush. Batches are now cut by size, halved after each refusal, and a
    // single line the bridge still refuses is dropped rather than blocking everything behind it.
    private var budget = 256 * 1024
    private var refusals = 0

    init(bridge: URL?, device: [String: Any]) {
        self.bridge = bridge
        self.device = (try? JSONSerialization.data(withJSONObject: device)) ?? Data("{}".utf8)
    }
    // What was left from last time, sent a few seconds in.
    func begin() { q.async { [self] in load(); soon(5) } }
    func flush() { q.async { [self] in load(); send() } }
    func add(_ line: [String: Any]) {
        let h = Handed(line: line)
        q.async { [self] in
            var line = h.line
            if let d = line["at"] as? Date { line["at"] = clock.string(from: d) }
            // No one line may outweigh a batch: a MetricKit payload is cut, an episode's stall stacks are thinned.
            if let p = line["payload"] as? String, p.utf8.count > 60_000 { line["payload"] = String(p.prefix(60_000)); line["payload_cut"] = true }
            if let st = line["stalls"] as? [[String: Any]], st.count > 8 { line["stalls"] = Array(st.sorted { ($0["ms"] as? Double ?? 0) > ($1["ms"] as? Double ?? 0) }.prefix(8)); line["stalls_cut"] = st.count }
            // A line JSON can't hold (a figure that is no number) is refused here: written, it is an exception no `try?` catches.
            guard JSONSerialization.isValidJSONObject(line), let d = try? JSONSerialization.data(withJSONObject: line) else { return }
            load()
            lines.append(d)
            if lines.count > most { lines.removeFirst(lines.count - most + 200); rewrite() }
            else if let w = try? FileHandle(forWritingTo: file) { w.seekToEndOfFile(); w.write(d + Data("\n".utf8)); try? w.close() }
            else { rewrite() }
            soon(lines.count >= 12 ? 1 : 20)
        }
    }
    private func load() {
        guard !loaded else { return }
        loaded = true
        if let d = try? Data(contentsOf: file) { lines = d.split(separator: UInt8(ascii: "\n")).map { Data($0) }.filter { (try? JSONSerialization.jsonObject(with: $0)) != nil } }
    }
    private func rewrite() { try? lines.reduce(into: Data()) { $0.append($1); $0.append(UInt8(ascii: "\n")) }.write(to: file, options: .atomic) }
    private func soon(_ s: Double) {
        guard !due, !sending, !lines.isEmpty else { return }
        due = true
        q.asyncAfter(deadline: .now() + s) { [self] in due = false; send() }
    }
    private func send() {
        guard let bridge, !lines.isEmpty, !sending else { return }
        // Never while a finger is on the glass or a motion is being timed.
        if StallSampler.armed { soon(0.5); return }
        // Lines from the head until the byte budget is spent (always at least one).
        var n = 0, bytes = 0
        while n < lines.count, n < 200, n == 0 || bytes + lines[n].count <= budget { bytes += lines[n].count + 1; n += 1 }
        var body = Data("{\"device\":".utf8) + device + Data(",\"episodes\":[".utf8)
        for (i, l) in lines.prefix(n).enumerated() { if i > 0 { body.append(UInt8(ascii: ",")) }; body.append(l) }
        body.append(Data("]}".utf8))
        let size = body.count
        var r = URLRequest(url: bridge); r.httpMethod = "POST"; r.timeoutInterval = 20
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = body
        sending = true
        URLSession.shared.dataTask(with: r) { [self] _, resp, _ in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            q.async { [self] in
                sending = false
                if code == 200 {
                    refusals = 0; budget = min(256 * 1024, budget * 2)
                    lines.removeFirst(min(n, lines.count)); rewrite()
                    soon(2)
                } else if (400..<500).contains(code) || (code == 0 && size > 64 * 1024) {
                    // Refused (4xx), or the connection dropped under a big body (the old bridge's 2 MB cut): send less next
                    // time. A lone line refused three times over is dropped so it can't hold the queue.
                    refusals += 1; budget = max(16 * 1024, budget / 2)
                    if n == 1, refusals >= 3 { lines.removeFirst(); refusals = 0; rewrite() }
                    soon(3)
                }
                // Out of reach: the next line asks again.
            }
        }.resume()
    }
}

// Watches every touch on the window without ever taking part: it never recognises, cancels or delays anything, and is
// allowed alongside every other recogniser.
private final class TouchWatcher: UIGestureRecognizer, UIGestureRecognizerDelegate {
    weak var probe: MotionProbe?
    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if let t = touches.first { let p = t.location(in: view); MainActor.assumeIsolated { probe?.touchBegan(at: p) } }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if let t = touches.first { let p = t.location(in: view); MainActor.assumeIsolated { probe?.touchMoved(to: p) } }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        let p = touches.first?.location(in: view)
        MainActor.assumeIsolated { for _ in touches { probe?.touchEnded(at: p) } }
        if event.allTouches?.allSatisfy({ $0.phase == .ended || $0.phase == .cancelled }) ?? true { state = .failed }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        MainActor.assumeIsolated { for _ in touches { probe?.touchEnded(at: nil) } }
        if event.allTouches?.allSatisfy({ $0.phase == .ended || $0.phase == .cancelled }) ?? true { state = .failed }
    }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy o: UIGestureRecognizer) -> Bool { false }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRequireFailureOf o: UIGestureRecognizer) -> Bool { false }
}

#if canImport(MetricKit)
// MetricKit's figures (scroll hitch ratio, hangs), as the system delivers them (about once a day), sent with the episodes.
final class MetricSink: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = MetricSink()
    func didReceive(_ payloads: [MXMetricPayload]) {
        for p in payloads { send("metrickit", p.jsonRepresentation()) }
    }
    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for p in payloads { send("metrickit-diagnostic", p.jsonRepresentation()) }
    }
    private func send(_ kind: String, _ d: Data) {
        let line: [String: Any] = ["kind": kind, "at": ISO8601DateFormatter().string(from: Date()), "payload": String(String(decoding: d, as: UTF8.self).prefix(80_000))]
        Task { @MainActor in MotionProbe.shared.add(line) }
    }
}
#endif
#endif
