import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
import QuartzCore
#endif

// Three times off the phone itself, for the Mac's log (12-31): from the app's opening to its first frame that answers a
// touch, the longest frame of See all's slide, and of the first key with a moving icon. The simulator stalls at both; what the phone does was never measured.
// Only lengths of time, nothing of his.

// Where an opening is counted from. iOS may start the app's process long before he opens it (for a push, or ahead of time):
// then it is counted from when it came to the front.
enum OpeningFrom: String {
    case start = "from its start", prepared = "made ready by iOS", waiting = "already running"
    static func pick(process: Date, main: Date, front: Date, prewarmed: Bool) -> (from: OpeningFrom, at: Date) {
        if front.timeIntervalSince(main) > 5 { return (.waiting, front) }
        if prewarmed || main.timeIntervalSince(process) > 10 { return (.prepared, main) }
        return (.start, process)
    }
}
// The display's ticks as the main thread gets them. A frame that comes on time after one that did is a main thread that is free,
// so a touch is answered there.
struct FrameWatch {
    private(set) var last: Double, longest = 0.0, late = 0, freeAt: Double?
    static let onTime = 0.04
    init(at: Double) { last = at }
    private var ticks = 0
    mutating func tick(_ t: Double) {
        let gap = t - last
        ticks += 1; last = t
        if gap > longest { longest = gap }
        if gap > Self.onTime { late += 1 } else if ticks > 1, freeAt == nil { freeAt = t }
    }
}

#if canImport(UIKit)
@MainActor enum Speed {
    private static let main = Date()
    private static var opened: Date?, said = false, pageSaid = false, slides = 0
    private static var ticker: Ticker?, slide: Ticker?, telling = false
    // Something rings, on the Chumby or on this phone: nothing is sent then.
    static var ringing: () -> Bool = { false }
    private static let key = "speedUntold"

    // Called once, as the app is made.
    static func watch() {
        guard !ChumbyNotify.shared.staged else { return }
        _ = main
        let c = NotificationCenter.default
        c.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { front(active: true) } }
        c.addObserver(forName: UIScene.willEnterForegroundNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { front(active: false) } }
    }
    private static var from = OpeningFrom.start
    private static func front(active: Bool) {
        if opened == nil {
            let o = OpeningFrom.pick(process: started() ?? main, main: main, front: Date(), prewarmed: ProcessInfo.processInfo.environment["ActivePrewarm"] == "1")
            opened = o.at; from = o.from
        }
        // (what was left untold by a ring, or by the app being put away, goes with the next opening)
        guard active else { return }
        guard !said, let opened else { tell(); return }
        said = true
        let ring = ringing()
        ticker = Ticker(limit: 10, until: { $0.freeAt != nil }) { w in
            ticker = nil
            keep("opening", w.freeAt == nil ? "no free frame in 10 s" : "\(from.rawValue)\(ring ? ", with a ring" : "")", ms(since: opened))
        }
    }
    // The ringing page has come up: how long after an opening it answers a touch, when it is the opening he made for it.
    static func page() {
        guard !pageSaid, let opened, Date().timeIntervalSince(opened) < 20 else { return }
        pageSaid = true
        ticker = Ticker(limit: 10, until: { $0.freeAt != nil }) { w in ticker = nil; keep("ringing page", w.freeAt == nil ? "no free frame in 10 s" : "answers, after the opening", ms(since: opened)) }
    }
    // See all, asked for: the first three slides of a launch, to where each has landed.
    static func seeAll() {
        guard opened != nil, slides < 3, slide == nil else { return }
        slides += 1
        let n = slides, asked = Date()
        var landed = false
        let o = NotificationCenter.default.addObserver(forName: NavTransit.ended, object: nil, queue: .main) { _ in landed = true }
        slide = Ticker(limit: 3, until: { _ in landed }) { w in
            slide = nil; NotificationCenter.default.removeObserver(o)
            keep("See all \(n)", "landed after \(ms(since: asked)) ms, \(w.late) late, longest frame", Int(w.longest * 1000))
        }
    }

    // The first key, in an opening, whose icon moves (Day/Night at its press; a station's when its play turns to a speaker): iOS makes its
    // icon effects ready at their first use, and the simulator's main thread stood 0.4 to 1.1 s for it. Here, the longest it went
    // without a turn in the second after. An icon that already moved when its page came up is said, for then the wait was there.
    private static var iconSaid = false, iconSeen = false, icon: Ticker?
    static func iconMoves(_ key: String) {
        guard opened != nil, !iconSaid else { return }
        iconSaid = true
        let seen = iconSeen
        icon = Ticker(limit: 1, until: { _ in false }) { w in
            icon = nil; keep("icon", "\(key), \(seen ? "one had moved before" : "the first of this opening"), longest wait in 1 s", Int(w.longest * 1000))
        }
    }
    static func iconWasMoving() { iconSeen = true }

    private static func ms(since d: Date) -> Int { Int(Date().timeIntervalSince(d) * 1000) }
    // Kept until the Mac is told, ten lines at most: never while something rings, and never within 20 s of an opening.
    private static func keep(_ what: String, _ how: String, _ ms: Int) {
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let line = [what, String(format: "%02d:%02d ", c.hour ?? 0, c.minute ?? 0) + how, String(ms)]
        UserDefaults.standard.set(Array(((UserDefaults.standard.array(forKey: key) as? [[String]] ?? []) + [line]).suffix(10)), forKey: key)
        tell()
    }
    private static func tell() {
        guard !telling, UserDefaults.standard.array(forKey: key)?.isEmpty == false else { return }
        telling = true
        Task {
            defer { telling = false }
            repeat { try? await Task.sleep(nanoseconds: 20_000_000_000) } while ringing()
            while !ringing(), let l = (UserDefaults.standard.array(forKey: key) as? [[String]])?.first, l.count == 3 {
                guard await ChumbyRingCard.diag(["from": "speed", "press": l[0], "outcome": l[1], "ms": Int(l[2]) ?? 0]) else { return }
                UserDefaults.standard.set(Array((UserDefaults.standard.array(forKey: key) as? [[String]] ?? []).dropFirst()), forKey: key)
            }
        }
    }
    // When iOS started this process.
    private static func started() -> Date? {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let t = info.kp_proc.p_starttime
        return t.tv_sec > 0 ? Date(timeIntervalSince1970: Double(t.tv_sec) + Double(t.tv_usec) / 1e6) : nil
    }
    // Asked for nothing but the time of each tick, and gone as soon as it has its answer.
    private final class Ticker: NSObject {
        private var w = FrameWatch(at: CACurrentMediaTime()), link: CADisplayLink?
        private let began = CACurrentMediaTime(), limit: Double, until: (FrameWatch) -> Bool, done: (FrameWatch) -> Void
        init(limit: Double, until: @escaping (FrameWatch) -> Bool, done: @escaping (FrameWatch) -> Void) {
            self.limit = limit; self.until = until; self.done = done
            super.init()
            let l = CADisplayLink(target: self, selector: #selector(tick)); link = l; l.add(to: .main, forMode: .common)
        }
        @objc private func tick() {
            let now = CACurrentMediaTime()
            w.tick(now)
            guard until(w) || now - began > limit else { return }
            link?.invalidate(); link = nil
            done(w)
        }
    }
}
#endif

// Says when a station's icon starts to move, for the timing above (Speed.iconMoves).
struct IconTimed: ViewModifier {
    let key: String, moving: Bool
    func body(content: Content) -> some View {
        #if canImport(UIKit)
        content.onAppear { if moving { Speed.iconWasMoving() } }.onChange(of: moving) { _, on in if on { Speed.iconMoves(key) } }
        #else
        content
        #endif
    }
}

// The ringing page's octopus: his rattle's phase carried frame to frame, its reach eased in and out.
final class OctoRattle {
    // This long after the ring goes quiet he is at rest to the last thousandth: his clock stops then, and nothing seen changes (12-31: he
    // was drawn at every frame, still, for as long as a snooze, an end or no answer stood on the page).
    static let settles: TimeInterval = 2
    private var last: TimeInterval?
    private var phase = 0.0, amp = 0.0
    func step(_ t: TimeInterval, on: Bool) -> (phase: Double, amp: Double) {
        guard let was = last else { last = t; amp = on ? 1 : 0; return (phase, amp) }
        let dt = min(max(t - was, 0), 1.0 / 20)
        last = t
        if amp > 0.001 || on { phase = (phase + dt * 2 * .pi / 0.32).truncatingRemainder(dividingBy: 4 * .pi) }
        amp += ((on ? 1 : 0) - amp) * (1 - exp(-dt / 0.25))
        if !on, amp < 0.001 { amp = 0 }
        return (phase, amp)
    }
}
