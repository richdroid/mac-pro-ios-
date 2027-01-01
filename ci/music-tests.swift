// The Music card's decisions (Sources/MusicRules.swift), case by case:
//   swiftc -swift-version 5 -parse-as-library Sources/MusicRules.swift ci/music-tests.swift -o /tmp/music-tests && /tmp/music-tests
import Foundation

var n = 0, bad = 0
func check(_ what: String, _ ok: Bool) { n += 1; if !ok { bad += 1 }; print(ok ? "  ok   \(what)" : "  FAIL \(what)") }
let zero = Date(timeIntervalSince1970: 1_000_000)
func at(_ s: Double) -> Date { zero.addingTimeInterval(s) }

@main struct Tests {
    static func main() {
        print("the key")
        check("drawn as pause: pause", MusicRules.word("playpause", drawnPlaying: true) == "pause")
        check("drawn as play: play", MusicRules.word("playpause", drawnPlaying: false) == "play")
        check("next and previous are themselves", MusicRules.word("next", drawnPlaying: true) == "next" && MusicRules.word("previous", drawnPlaying: false) == "previous")
        check("an older Mac's 400: the toggle", MusicRules.fallsBack("pause", code: 400, reason: nil) && MusicRules.fallsBack("play", code: 400, reason: nil))
        check("a 400 for a fault of its own: never a second command", !MusicRules.fallsBack("pause", code: 400, reason: "bridge-error"))
        check("refused, done or unanswered: never a second command", ![200, 409, 500, 502, 503].contains { MusicRules.fallsBack("pause", code: $0, reason: nil) } && !MusicRules.fallsBack("pause", code: nil, reason: nil))
        check("a skip's 400 isn't followed by anything", !MusicRules.fallsBack("next", code: 400, reason: nil))

        print("the volume")
        var v = MusicRules.VolumeClock()
        check("nothing sent: a dated light reading counts", v.trusts(at: 5, full: false, began: at(1)))
        check("nothing sent: an undated light one doesn't (an older Mac has none)", !v.trusts(at: nil, full: false, began: at(1)))
        check("nothing sent: an undated whole one does", v.trusts(at: nil, full: true, began: at(1)))
        v.sent(at(10))
        check("a send under way: nothing the Mac read counts", !v.trusts(at: 9_999_999, full: true, began: at(10.5)))
        // The Mac's clock is 40 s ahead: its times are 50 000 and on for our 10 s.
        v.answered(at: 50_600, at(10.7))
        check("read by the Mac before it had it done, a clock ahead of ours: not counted", !v.trusts(at: 50_400, full: true, began: at(10.6)))
        check("read after: counted, light or whole", v.trusts(at: 50_700, full: false, began: at(10.6)) && v.trusts(at: 50_700, full: true, began: at(10.6)))
        v.sent(at(20)); v.answered(at: -19_000, at(20.5))
        check("a clock far behind ours: the same", v.trusts(at: -18_900, full: false, began: at(20.6)) && !v.trusts(at: -19_200, full: false, began: at(20.4)))
        v.sent(at(30)); v.answered(at: nil, at(31))
        check("an answer with no time, or none: only a reading begun after it", !v.trusts(at: 80_000, full: false, began: at(30.5)) && v.trusts(at: 80_000, full: false, began: at(31.5)))
        check("and an older Mac's whole reading, begun after it", v.trusts(at: nil, full: true, began: at(31.5)) && !v.trusts(at: nil, full: true, began: at(30.5)) && !v.trusts(at: nil, full: false, began: at(31.5)))

        print("where the sound goes")
        func say(_ air: Bool, _ state: String?, _ lost: Bool = false, _ builtin: Bool? = true, _ name: String = "HK Invoke") -> String? { MusicRules.sound(airplay: air, state: state, lost: lost, speaker: name, builtin: builtin)?.text }
        check("connected: nothing to say", say(true, "connected") == nil && say(false, "connected") == nil)
        check("never connected, the Mac's own speakers: no sound", say(true, "off") == MusicRules.mend && MusicRules.notAnswering("HK Invoke") == "HK Invoke isn’t answering")
        check("and it is a warning", MusicRules.sound(airplay: true, state: "off", lost: false, speaker: "HK Invoke", builtin: true)?.warn == true)
        check("let go, the Mac's own speakers: no sound either", say(true, "released") == "No sound: HK Invoke isn’t connected")
        check("not known where it goes: the same", say(true, "off", false, nil) == MusicRules.mend)
        check("never connected, another output he picked: it plays there", say(true, "off", false, false) == "HK Invoke isn’t connected")
        check("let go, another output he picked: nothing to say", say(true, "released", false, false) == nil)
        check("its link dropped", say(true, "connected", true, true) == "No sound: HK Invoke isn’t connected" && say(true, "connected", true, false) == "HK Invoke lost its link")
        func plug(_ state: String?, _ lost: Bool, _ b: Bool?) -> Bool { MusicRules.neverCame(airplay: true, state: state, lost: lost, builtin: b) }
        check("the plug is named only for a speaker that never came", plug("off", false, true) && plug("off", false, nil) && !plug("off", true, true) && !plug("off", false, false) && !plug("released", false, true) && !plug("connecting", false, true) && !plug("retrying", false, true) && !plug("connected", false, true))
        func keep(_ state: String?, _ lost: Bool, _ b: Bool?) -> Bool { MusicRules.playsThere(state: state, lost: lost, builtin: b) }
        check("Keep Playing on Mac only where it would play", !keep("off", false, true) && !keep("off", false, nil) && !keep("released", false, true) && !keep("connected", true, true) && keep("connected", false, true) && keep("connecting", false, true) && keep(nil, false, nil) && keep("off", false, false) && keep("released", false, false))
        check("a speaker with no name", MusicRules.notAnswering("Speaker") == "The speaker isn’t answering" && say(true, "off", false, false, "Speaker") == "The speaker isn’t connected")
        check("Music on the Mac itself does play on its speakers", say(false, "off") == "On the Mac’s speakers" && say(false, "released") == "On the Mac’s speakers")
        check("AirPlay is never said to be on the Mac's speakers", ["off", "released", "connected"].allSatisfy { s in [true, false, nil].allSatisfy { b in [true, false].allSatisfy { l in say(true, s, l, b)?.contains("Mac’s speakers") != true } } })

        print("Playing on …")
        var w = MusicRules.NoticeWatch()
        check("the first look with no music: one left from before goes", w.seen(on: false))
        check("once, not with every reading", !w.seen(on: false) && !w.seen(on: false))
        check("music on: it stays", !w.seen(on: true))
        check("music over: it goes, once", w.seen(on: false) && !w.seen(on: false))

        print("\(n - bad) of \(n)"); exit(bad == 0 ? 0 : 1)
    }
}
