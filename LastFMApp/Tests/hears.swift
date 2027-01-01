import SwiftUI
import AppKit

// A chart that comes in the gap between a page being drawn and the page beginning to listen, and one whose word SwiftUI never gives: the
// page must show it (LFMHears.swift; runs 288 and 291, a page left on its empty ranks with its chart there). The page is the smallest that
// stands as Charts' do (what it shows kept apart from it, read as it is drawn, worked out for nothing else), in a window that is never put
// on a screen. What it reads here is not observed at all, which is what a missed word comes to. The same page without Hears is the control:
// it must be left behind, or this test sees nothing.
@MainActor final class Kept {
    var hit: Int? { didSet { serial += 1 } }
    var serial = 0
    var shown: Int?? = .none        // what the page last drew
    var empty = false               // its empty place is up
    let told = Told()
    func put(_ n: Int) { hit = n; told.came("a") }
}
@MainActor struct TestPage: View {
    let kept: Kept, hears: Bool
    // What happens between the page's drawing and its listening.
    let gap: () -> Void
    @State private var drew = Drew()
    @State private var again = 0
    @State private var anew = 0
    var body: some View {
        let _ = again
        let hit = kept.hit
        let _ = { drew.key = "a"; drew.serial = kept.serial; kept.shown = .some(hit) }()
        let page = ZStack {
            if let hit { Text("chart \(hit)") }
            else { Text("empty").onAppear { [drew] in drew.ghost = true; kept.empty = true }.onDisappear { [drew] in drew.ghost = false; kept.empty = false } }
        }
        .id(anew)
        .background { Gap(run: gap) }
        if hears {
            page.modifier(Hears(told: kept.told, drew: drew, now: { ("a", kept.serial, kept.hit != nil) }, again: $again, anew: $anew))
        } else { page }
    }
}
// Worked out after the page that holds it and before anything has appeared.
private struct Gap: View {
    let run: () -> Void
    var body: some View { let _ = run(); Color.clear }
}
@main @MainActor struct HearsTest {
    static func stand(_ hears: Bool, gap: Bool) async -> (shown: Int??, empty: Bool) {
        let k = Kept(); var done = false
        let v = NSHostingView(rootView: TestPage(kept: k, hears: hears) { if gap, !done { done = true; k.put(7) } })
        v.frame = NSRect(x: 0, y: 0, width: 300, height: 400)
        let w = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: true)
        w.contentView = v; v.layoutSubtreeIfNeeded()
        try? await Task.sleep(nanoseconds: 100_000_000)
        if !gap { k.put(7) }
        try? await Task.sleep(nanoseconds: 500_000_000); v.layoutSubtreeIfNeeded()
        try? await Task.sleep(nanoseconds: 100_000_000)
        w.contentView = nil
        return (k.shown, k.empty)
    }
    static func main() async {
        var bad = 0
        for gap in [true, false] {
            let said = gap ? "in the gap before it listened" : "with no word from SwiftUI"
            let c = await stand(false, gap: gap), r = await stand(true, gap: gap)
            if c.shown == .some(.some(7)) { print("FAILED: the control heard of a chart that came \(said); the test sees nothing"); bad += 1 }
            if r.shown != .some(.some(7)) || r.empty { print("FAILED: a chart that came \(said) never reached its page"); bad += 1 }
        }
        if bad > 0 { exit(1) }
        print("a page hears of its chart: in the gap before it listens, and with no word from SwiftUI")
        exit(0)
    }
}
