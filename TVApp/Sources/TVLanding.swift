import Foundation

// When a throw has landed, and when a prepare may leave: the two decisions of a start, with nothing of the app in them,
// so they can be run on their own (ci/throw-tests/main.swift compiles this file and TVThrow.swift alone).

// The landing is the moment the TV plays what he threw: the two taps, the chip and the lip, together. Round 33 felt it
// 0.72 s after the Mac had said so, because it waited for the next reading of the TV to name the film (and 1.65 s where
// the TV named it otherwise). The Mac's word on the throw's own line is about that throw and nothing else (one request,
// one start, said when Stremio's player is seen playing it), so the landing is on that word. Every other word is weaker,
// and has to show that it is about this throw first: never earlier than the truth, never for something else.
enum LandRule {
    enum Word: Equatable {
        // "playing", or a plain yes, on the line of the send itself.
        case line
        // The same on a send that asked how an earlier one went (`again`). With a step of the start heard on it first, it
        // has joined a start that is still running, and is as good as the throw's own line. With none, it is the old
        // answer said once more, up to two minutes after: true then, and he may have stopped the film since.
        case again(stepped: Bool)
        // The Mac's status naming the last start that ended: its token, when it ended (the Mac's clock, ms), and whether
        // the Mac says something is starting now. Tokens are places in a list (s0, s1), so the film before this one can
        // have the same: only an ending after this throw, with nothing starting, is this throw's.
        case lastStart(token: String?, at: Double?, startingNow: Bool)
        // The TV's own reading, matched by name to what was thrown, and taken after the throw.
        case reading
    }
    enum Verdict: Equatable {
        // It plays: felt and shown now.
        case land
        // It played: the TV is read at once, and the landing waits for a reading that names it.
        case readFirst
        // Not about this throw.
        case ignore
        // About this throw, and heard long after it (the phone was in his pocket): nothing is felt for it. The start is over
        // and what the TV shows now is what is said.
        case old
    }
    static let oldAfter = 120_000.0
    // `token`: what this throw sent ("" when the Mac picks); `since`: when he let go; `now` (all ms).
    static func judge(_ w: Word, token: String?, since: Double, now: Double) -> Verdict {
        let v = judge(w, token: token, since: since)
        return v != .ignore && now - since > oldAfter ? .old : v
    }
    private static func judge(_ w: Word, token: String?, since: Double) -> Verdict {
        switch w {
        case .line, .reading: return .land
        case .again(let stepped): return stepped ? .land : .readFirst
        case .lastStart(let t, let at, let startingNow):
            guard !startingNow, let at, at >= since else { return .ignore }
            // A status that names no token, or a throw whose stream the Mac picked: it ended after this throw and nothing
            // is starting, but which film it was isn't said, so the TV is asked.
            guard let t, let token, !token.isEmpty else { return .readFirst }
            return t == token ? .land : .ignore
        }
    }
}

// What may still be sent for a throw after its first send. The first leaves in the release, and is him. Anything after it
// (the line lost, a list gone stale, the Mac asked how it went) is the phone's own doing, and only while the throw is
// young: he threw a film, locked the phone, watched it and stopped it, and the phone, opened hours later, must not put it
// on again (gate B on r33, N2). The Mac holds the same rule on its side, at 120 s (`againAge`).
enum AgainRule {
    static let limit = 100.0
    // `age`: seconds since he let go. `startingThere`: the Mac says it is starting this very thing now: asking joins that.
    static func maySend(age: Double, startingThere: Bool) -> Bool { startingThere || (age >= 0 && age <= limit) }
    // The Mac's answer to `again` is an old yes: that start did play, up to two minutes ago. It counts only if the TV shows
    // it playing now. If not, he has left it since: a throw or a press of his is a new start; a retry of the phone's own
    // ends there, with nothing felt.
    enum OldYes: Equatable { case land, sendAsNew, end }
    static func oldYes(playsNow: Bool, byHand: Bool) -> OldYes { playsNow ? .land : byHand ? .sendAsNew : .end }
}

// A prepare readies the TV for a throw to come (its player cleared, a link resolved). Under a start that is running it
// could take down the very player the throw is bringing up, so none leaves from the release until the start has ended.
enum PrepareRule {
    // `out`: a throw has gone and its start has not ended. `failed`: it ended without playing. `unheard`: that ending was
    // the phone's own conclusion (no word from the Mac), so the start may be running on the TV all the same; then a
    // reading taken after it has to say that nothing is starting (`clearSince`) before another prepare goes.
    static func mayLeave(out: Bool, failed: Bool, unheard: Bool, clearSince: Bool) -> Bool {
        if unheard { return clearSince }
        return !out || failed
    }
}
