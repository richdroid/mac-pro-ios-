// "Started." on the macOS install step is taken back when the Mac's own word says it is no longer true.
//   swiftc -swift-version 5 -parse-as-library Sources/UpgradeLatch.swift ci/upgrade-latch-tests.swift -o /tmp/upgrade-latch-tests && /tmp/upgrade-latch-tests
import Foundation
@main struct Main {
    static func main() {
        var n = 0, bad = 0
        func check(_ what: String, _ ok: Bool) { n += 1; if !ok { bad += 1 }; print(ok ? "  ok   \(what)" : "  FAIL \(what)") }
        typealias L = UpgradeLatch
        check("just pressed, the Mac still says ready: it stands", L.now(phase: "ready", sawUnderWay: false, since: 3) == .stands)
        for p in ["downloading", "installing", "patching", "done"] { check("\(p): it stands", L.now(phase: p, sawUnderWay: p != "downloading", since: 4000) == .stands) }
        check("downloading seen, then ready again: the download failed, taken back", L.now(phase: "ready", sawUnderWay: true, since: 200) == .stopped)
        check("downloading seen, then no room: taken back", L.now(phase: "room", sawUnderWay: true, since: 200) == .stopped)
        check("downloading seen, then idle: taken back", L.now(phase: "idle", sawUnderWay: true, since: 200) == .stopped)
        check("nine minutes and never under way: it still stands (slow to begin)", L.now(phase: "ready", sawUnderWay: false, since: 9 * 60) == .stands)
        check("ten minutes and never under way: taken back, said as never begun", L.now(phase: "ready", sawUnderWay: false, since: 600) == .neverBegan)
        check("each taking back has words; standing has none", L.say(.stands) == nil && L.say(.stopped) != nil && L.say(.neverBegan) != nil && L.say(.stopped) != L.say(.neverBegan))
        print("\(n - bad) of \(n)"); exit(bad == 0 ? 0 : 1)
    }
}
