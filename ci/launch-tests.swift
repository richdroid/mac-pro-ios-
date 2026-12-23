// What may be said of an app he asked the Mac to open (Sources/AppOpening.swift), case by case:
//   swiftc -swift-version 5 -parse-as-library Sources/AppOpening.swift ci/launch-tests.swift -o /tmp/launch-tests && /tmp/launch-tests
import Foundation

var n = 0, bad = 0
func check(_ what: String, _ ok: Bool) { n += 1; if !ok { bad += 1 }; print(ok ? "  ok   \(what)" : "  FAIL \(what)") }
typealias L = AppOpening.Listed
let finder = L(name: "Finder", bundle: "com.apple.finder", pid: 10), code = L(name: "Code", bundle: "com.microsoft.VSCode", pid: 20)
func opens(_ name: String, before: Set<Int>?, _ lists: [L]...) -> Bool {
    var o = AppOpening(name, before: before)
    return lists.contains { o.isIn($0) }
}

@main struct Tests {
    static func main() {
        let safari = L(name: "Safari", bundle: "com.apple.Safari", pid: 30)
        check("listed by its own name: open", opens("Safari", before: [10], [finder, safari]))
        check("it was open already: the Mac lists it, so it is", opens("Safari", before: [10, 30], [finder, safari]))
        check("never listed: not open, however long", !opens("Safari", before: [10], [finder], [finder], [finder]))
        check("listed under part of its name, new since the press: open", opens("Visual Studio Code", before: [10], [finder, code]))
        check("listed under part of its name, but open before: not his", !opens("Visual Studio Code", before: [10, 20], [finder, code]))
        check("another app that opens meanwhile isn't his", !opens("Safari", before: [10], [finder, L(name: "Notes", bundle: "com.apple.Notes", pid: 41)]))
        check("nor one whose name only holds his letters", !opens("Xcode", before: [10], [finder, code]))
        check("nor one whose name holds his whole", !opens("Music", before: [10], [finder, L(name: "Music Decoy", bundle: "x.decoy", pid: 42)]))
        print("nothing known of what was open before")
        check("a look-alike long open doesn't pass for his", !opens("Visual Studio Code", before: nil, [finder, code], [finder, code]))
        check("one that comes after the first list does", opens("Visual Studio Code", before: nil, [finder], [finder, code]))
        check("its own name is enough at once", opens("Safari", before: nil, [finder, safari]))
        print("names")
        check("a version's number isn't its name", opens("iTerm", before: [], [L(name: "iTerm2", bundle: "com.googlecode.iterm2", pid: 1)]))
        check("zoom.us is listed as that", opens("zoom.us", before: [], [L(name: "zoom.us", bundle: "us.zoom.xos", pid: 1)]))
        check("by its bundle's own name, when new", opens("Tailscale", before: [], [L(name: "IPN", bundle: "io.tailscale.ipn.macsys.Tailscale", pid: 1)]))
        check("a name with no letters at all matches nothing", !opens("Safari", before: [], [L(name: "–", bundle: "", pid: 1)]))
        print("words")
        let o = AppOpening("Safari", before: nil)
        check("only an app the Mac lists is open", o.words(.open) == "Safari is open" && [.refused("the Mac said no"), .refused(nil), .unlisted, .unheard].allSatisfy { !o.words($0).contains("is open") })
        print("\(n - bad) of \(n)"); exit(bad == 0 ? 0 : 1)
    }
}
