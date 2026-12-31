// One of the system's symbol effects, drawn for the first time in a freshly opened app, and what that costs: a test app of its own
// (ci/tv-evening/effects/run.sh), never part of one that is installed. "-fx bounce": 2.8 s after it is up the effect runs, then
// twice more, 1.7 s apart. With "-warm YES" it has been drawn once before that, 0.8 s after the start, by a copy that nobody
// sees, behind the page's ground: that is use 0. For each use: the longest the main thread had no turn, the longest between two frames, both within 1.2 s,
// and, for a main thread with no turn for 0.1 s, the calls it stood in. Stand and LastTurn are Eyes.swift's own.
import SwiftUI
import UIKit

@main struct EffectsApp: App { var body: some Scene { WindowGroup { Scene1().onAppear { Watch.shared.begin() } } } }
enum Fx: String { case none, scale, bounce, replace, magic, magicbounce, pulse, variable }
let fx = Fx(rawValue: UserDefaults.standard.string(forKey: "fx") ?? "") ?? .none
@Observable @MainActor final class Turns { static let shared = Turns(); var n = 0; var hidden = 0 }
let warm = UserDefaults.standard.bool(forKey: "warm")

struct Scene1: View {
    var n: Int { Turns.shared.n }
    func look(_ n: Int) -> some View { Glyph(n: n).font(.system(size: 40, weight: .medium)).foregroundStyle(.white.opacity(0.7)).frame(width: 90, height: 90) }
    var body: some View {
        ZStack {
            if warm { look(Turns.shared.hidden) }
            LinearGradient(colors: [.indigo, .black], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(spacing: 40) {
                look(n).glassEffect(.regular, in: Circle())
                // Something that changes every time, with no effect on it, so that every turn draws.
                Text("\(fx.rawValue) \(n)").foregroundStyle(.white)
            }
        }
    }
}
struct Glyph: View {
    let n: Int
    var on: Bool { n % 2 == 1 }
    var body: some View {
        switch fx {
        case .none: Image(systemName: "wifi.slash")
        case .scale: Image(systemName: "wifi.slash").keyframeAnimator(initialValue: 1.0, trigger: n) { c, s in c.scaleEffect(s) } keyframes: { _ in
            CubicKeyframe(1.18, duration: 0.14); CubicKeyframe(0.95, duration: 0.13); CubicKeyframe(1, duration: 0.15)
        }
        case .bounce: Image(systemName: "wifi.slash").symbolEffect(.bounce, value: n)
        case .replace: Image(systemName: on ? "pause.fill" : "play.fill").contentTransition(.symbolEffect(.replace))
        case .magic: Image(systemName: on ? "moon.fill" : "sun.max.fill").contentTransition(.symbolEffect(.replace.magic(fallback: .downUp)))
        case .magicbounce: Image(systemName: on ? "moon.fill" : "sun.max.fill").contentTransition(.symbolEffect(.replace.magic(fallback: .downUp))).symbolEffect(.bounce, value: n)
        case .pulse: Image(systemName: "hifispeaker.fill").symbolEffect(.pulse, isActive: on)
        case .variable: Image(systemName: "speaker.wave.2.fill").symbolEffect(.variableColor.iterative, isActive: on)
        }
    }
}

@MainActor final class Watch: NSObject {
    static let shared = Watch()
    private var link: CADisplayLink?, lastFrame = 0.0, frameGap = 0.0, began = false
    // Written by the watching thread, read after it.
    private final class Gaps: @unchecked Sendable {
        private let lock = NSLock(); private var most = 0.0, where_ = ""
        func saw(_ late: Double, _ calls: () -> String) { lock.lock(); if late > most { most = late; if late > 0.1 { where_ = calls() } }; lock.unlock() }
        func take() -> (Double, String) { lock.lock(); defer { most = 0; where_ = ""; lock.unlock() }; return (most, where_) }
    }
    private let gaps = Gaps()
    @objc private func frame(_ l: CADisplayLink) { if lastFrame > 0 { frameGap = max(frameGap, l.timestamp - lastFrame) }; lastFrame = l.timestamp }
    func begin() {
        guard !began else { return }
        began = true
        let l = CADisplayLink(target: self, selector: #selector(frame)); l.add(to: .main, forMode: .common); link = l
        let main = pthread_mach_thread_np(pthread_self()), last = LastTurn(), gaps = self.gaps
        let t = Timer(timeInterval: 0.01, repeats: true) { _ in last.set() }
        RunLoop.main.add(t, forMode: .common)
        let w = Thread {
            let room = UnsafeMutablePointer<UInt>.allocate(capacity: Stand.deep)
            while true {
                let late = Date().timeIntervalSince1970 - last.get()
                gaps.saw(late) { let n = Stand.calls(main, into: room); return Stand.names(room, n) }
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        w.qualityOfService = .userInteractive; w.start()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            var out = ""
            for i in 0...3 {
                _ = gaps.take(); frameGap = 0
                if i > 0 || warm { withAnimation(.easeInOut(duration: 0.3)) { if i == 0 { Turns.shared.hidden += 1 } else { Turns.shared.n += 1 } } }
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                let (late, calls) = gaps.take()
                out += String(format: "use %d main %.3f frame %.3f\n", i, late, frameGap) + (calls.isEmpty ? "" : calls + "\n")
                try? await Task.sleep(nanoseconds: i == 0 ? 800_000_000 : 500_000_000)
            }
            let to = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("effects.txt")
            try? out.write(to: to, atomically: true, encoding: .utf8)
        }
    }
}
