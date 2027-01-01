
// The app's model, as far as a key asks it: the TV has answered and the page is about to turn.
@Observable final class TVModel { var backSoon = false }
// What a key inside sees, dimmed at one or two levels round it.
final class Seen { var v: [String: Bool] = [:] }
let seen = Seen()
struct Key: View {
    @Environment(\.keysStill) var still
    let name: String
    var body: some View { let _ = (seen.v[name] = still); Color.red.frame(width: 10, height: 10) }
}
struct Page: View {
    let out: Bool, asleep: Bool
    var body: some View {
        VStack {
            HStack { Key(name: "row").keysStill(asleep); Key(name: "beside") }.keysStill(out)
            Key(name: "free")
        }
    }
}
var bad = 0
MainActor.assumeIsolated {
    for (out, asleep, row, beside) in [(false, false, false, false), (true, false, true, true), (false, true, true, false), (true, true, true, true)] {
        seen.v = [:]
        let h = NSHostingView(rootView: Page(out: out, asleep: asleep)); h.frame.size = CGSize(width: 100, height: 100); h.layoutSubtreeIfNeeded()
        if seen.v != ["row": row, "beside": beside, "free": false] { bad += 1; print("FAILED: out \(out), asleep \(asleep): \(seen.v)") }
    }
    // Out of reach, and in the moment before the page turns back: its press is taken by then, and its glass still doesn't light.
    for (out, soon) in [(false, false), (true, false), (true, true)] {
        seen.v = [:]
        let m = TVModel(); m.backSoon = soon
        let h = NSHostingView(rootView: Key(name: "key").keysOut(out).environment(m)); h.frame.size = CGSize(width: 100, height: 100); h.layoutSubtreeIfNeeded()
        if seen.v != ["key": out] { bad += 1; print("FAILED: out \(out), back soon \(soon): \(seen.v)") }
    }
}
exit(bad == 0 ? 0 : 1)
