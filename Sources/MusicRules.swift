import Foundation

// The Music card's small decisions, apart from the card so ci/music-tests.swift can run each one (12-23).
enum MusicRules {
    // What the key asks the Mac for: play or pause as it was drawn, never "the other one", so a press on a card a moment
    // behind the music can't do the opposite of what it showed.
    static func word(_ key: String, drawnPlaying: Bool) -> String { key == "playpause" ? (drawnPlaying ? "pause" : "play") : key }
    // A Mac from before 12-23 knows only the toggle and answers 400 ("Unknown command."), having done nothing. A 400 for a
    // fault of its own may have come after it did something: that one is never followed by the toggle.
    static func fallsBack(_ word: String, code: Int?, reason: String?) -> Bool {
        ["play", "pause"].contains(word) && code == 400 && reason != "bridge-error"
    }

    // Whether a volume the Mac read is newer than the last one sent from here. The Mac dates its readings and its answers
    // to a send by one clock, its own, and only those two are ever compared: the phone's may be off by more than the moment
    // in question. Without a date (an older bridge, or a send whose answer had none), a whole reading begun here after it.
    struct VolumeClock {
        private(set) var sentAt = Date.distantPast
        private(set) var sending = false
        private var done: Double?
        mutating func sent(_ now: Date) { sentAt = now; sending = true; done = nil }
        // `at`: when the Mac had it done, as it says (ms); nil when it didn't say, or didn't answer.
        mutating func answered(at: Double?, _ now: Date) { sentAt = now; sending = false; done = at }
        func trusts(at: Double?, full: Bool, began: Date) -> Bool {
            guard !sending else { return false }
            if let at { if let done { return at >= done }; return began > sentAt }
            return full && began > sentAt
        }
    }

    // What the line says of where a playing session's sound goes, only when that is news; and whether something is wrong.
    // AirPlay is never heard from the Mac's own speakers (the receiver plays silence there), so with the speaker not
    // connected and those chosen there is no sound at all; "On the Mac's speakers" said there was. Another output he picked
    // plays, and Music on the Mac itself does play there.
    static func sound(airplay: Bool, state: String?, lost: Bool, speaker: String, builtin: Bool?) -> (text: String, warn: Bool)? {
        let name = speaker == "Speaker" ? "The speaker" : speaker
        let off = state == "off" || state == "released"
        guard airplay else { return off || lost ? ("On the Mac’s speakers", false) : nil }
        guard off || lost else { return nil }
        // Never came, for all the Mac's tries: why is the card's larger line (`notAnswering`), and what it does to him and
        // what brings it back are the small one under it.
        if neverCame(airplay: airplay, state: state, lost: lost, builtin: builtin) { return (mend, true) }
        if builtin == true { return ("No sound: \(name == "The speaker" ? "the speaker" : name) isn’t connected", true) }
        if lost { return ("\(name) lost its link", true) }
        // He let it go and another output plays: the speaker's own key says it was let go.
        if state == "released", builtin == false { return nil }
        return ("\(name) isn’t connected", true)
    }

    static func neverCame(airplay: Bool, state: String?, lost: Bool, builtin: Bool?) -> Bool { airplay && state == "off" && !lost && builtin != false }
    // The reason first and larger, what to do under it: "Unplug it for 10 seconds" stood over it, in the artist's place, an
    // order with no reason (12-31).
    static func notAnswering(_ speaker: String) -> String { "\(speaker == "Speaker" ? "The speaker" : speaker) isn’t answering" }
    static let mend = "No sound. Unplug it for 10 seconds"

    // Whether Keep Playing on Mac has anywhere to play. Since 12-30 the Mac never plays a song on its own speakers and
    // refuses one that would: with the speaker gone and no other output picked, the key could only end in that refusal.
    static func playsThere(state: String?, lost: Bool, builtin: Bool?) -> Bool { builtin == false || !(state == "off" || state == "released" || lost) }

    // "Playing on HK Invoke" stays on the Lock Screen for hours unless something takes it off. Once per session: when he
    // ends it, or when it is first seen to be over (also at the first look, for one left from before).
    struct NoticeWatch {
        private var cleared = false
        // True when it should be put away now.
        mutating func seen(on: Bool) -> Bool {
            if on { cleared = false; return false }
            defer { cleared = true }
            return !cleared
        }
    }
    static let notice = "music-session"
}
