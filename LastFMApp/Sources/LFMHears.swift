import SwiftUI
import Combine

// How a page hears that what it shows has come, when what it shows is kept apart from it. SwiftUI's own word of a change (Observation) is
// given once to each page that read the thing before, and a page that missed it stood on its empty ranks for as long as it was open, the
// chart there all the while (Charts, runs 288 and 291: three launches of some thirty). While every page was worked out with every other,
// the next working out made a missed word good; a page that is worked out for its own things alone has no next one. So the page is told a
// second way, in the same moment, and as it begins to listen it reads what came before it did. Nothing here asks by the clock while nothing
// happens: a look a second after something came, for a page still behind, and another two seconds on that only says so in the log.
@MainActor final class Told {
    // 0: it has just come. 1 and 2: the looks after it.
    struct Word { let key: String?; let look: Int; var late: Bool { look > 0 } }
    let word = PassthroughSubject<Word, Never>()
    // What belongs to `key` has just been put in its place (nil: any page's may have changed).
    func came(_ key: String) { word.send(Word(key: key, look: 0)); look(key) }
    func look(_ key: String? = nil) {
        Task { [word] in
            try? await Task.sleep(nanoseconds: 1_200_000_000); word.send(Word(key: key, look: 1))
            try? await Task.sleep(nanoseconds: 2_000_000_000); word.send(Word(key: key, look: 2))
        }
    }
}
// What a page last drew: whose, which (`serial`, one more for each thing put there), and whether the place it keeps for it is still up.
@MainActor final class Drew {
    var key = "", serial = -1, ghost = false
    nonisolated init() {}
}
struct Hears: ViewModifier {
    let told: Told
    let drew: Drew
    // What the page should be showing now: whose, which, and whether anything is there.
    let now: @MainActor () -> (key: String, serial: Int, there: Bool)
    // One more, and the page reads everything afresh; one more in `anew`, and what it shows is made anew.
    @Binding var again: Int
    @Binding var anew: Int
    // The films' control: told nothing as a thing comes, so the looks after it show how often SwiftUI's own word is missed, and how.
    var netOnly = false
    // What a look found, and whether it is a fault.
    var log: @MainActor (String, Bool) -> Void = { _, _ in }
    private func behind(_ n: (key: String, serial: Int, there: Bool)) -> Bool { drew.key != n.key || drew.serial != n.serial }
    func body(content: Content) -> some View {
        content
            .onReceive(told.word) { w in
                let n = now()
                guard w.key == nil || w.key == n.key else { return }
                let old = behind(n), empty = drew.ghost && n.there
                switch w.look {
                case 0: if old, !netOnly { again += 1 }
                case 1:
                    if old { again += 1; log("what came hadn't reached it, read again", true) }
                    else if empty { anew += 1; log("still on its empty place, made anew", true) }
                default: if old || empty { log("LEFT BEHIND", true) } else if n.there { log("shows what came", false) }
                }
            }
            // (It listens from before this is said: what came between its drawing and its listening is read here.)
            .onAppear { if !netOnly, behind(now()) { again += 1; log("it came before the page listened", true) } }
    }
}
