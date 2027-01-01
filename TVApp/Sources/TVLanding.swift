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
        // About this throw, and heard long after it (the phone was in a pocket): nothing is felt for it. The start is over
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
            // It did play, some time in the last half minute; whether it plays now is the TV's to say. The phone out of his
            // pocket 40 s on, over a film he had already stopped, felt it land (gate B on r34, H1). Also for a status that
            // names no token, or a stream the Mac picked, where which film it was isn't said.
            guard let t, let token, !token.isEmpty else { return .readFirst }
            return t == token ? .readFirst : .ignore
        }
    }
}

// One failure, one instruction. While the lip says why a throw failed and has "Try again", the page under it gives him nothing else
// to do ("Flick again in a moment." stood beside that key for 6.7 s, warden on r37). It adds only the one cause the lip doesn't
// know, as a fact: Tailscale, when this phone has no way onto the Mac's network now.
enum FailWords {
    static func page(unreached: Bool, tailscaleMissing: Bool) -> String? { unreached && tailscaleMissing ? "This phone isn’t on Tailscale." : nil }
    // Something refused: by the TV, or only because it isn't there. It isn't while a reading says so or fails, or once that has
    // been said and nothing has been heard of it since: one state, one wording, not a second one for the next press.
    static func unreached(missing: Bool, saidAt: Double?, heardAt: Double) -> Bool { missing || (saidAt ?? -.infinity) > heardAt }
}
// What may still be sent for a throw after its first send. The first leaves in the release, and is him. Anything after it
// (the line lost, a list gone stale, the Mac asked how it went) is the phone's own doing, and only while the throw is
// young: he threw a film, locked the phone, watched it and stopped it, and the phone, opened hours later, must not put it
// on again (gate B on r33, N2). The Mac holds the same rule on its side, at 120 s (`againAge`).
enum AgainRule {
    static let limit = 100.0
    // `age`: seconds since he let go. `startingThere`: the Mac says it is starting this very thing now: asking joins that.
    static func maySend(age: Double, startingThere: Bool) -> Bool { startingThere || (age >= 0 && age <= limit) }
    // The Mac's answer to `again` is about a start that ended up to two minutes ago. Which one, his last act tells (he let
    // go, or pressed "Try again"): one that ended after it is that act's own, and has had its turn; one that ended before
    // it is an earlier throw of the same film, and this one never got there. A throw of his is never lost to an old
    // answer, and a film he has stopped is never put on again by one (gate B on r34, H1: every throw counted as "by hand",
    // and a film he had stopped started again when he opened the app).
    // `ago`: seconds since that start ended, as the Mac says (nil from a Mac before r35: `endedAt` from its status, which
    // has it for 30 s, then nothing). `sinceAct`: seconds since his act. `pressed`: the act was a press of "Try again".
    static func endedBeforeAct(ago: Double?, endedAt: Double?, act: Double, now: Double, pressed: Bool) -> Bool {
        if let ago { return ago > now - act }
        if let endedAt { return endedAt < act }
        // Over 30 s ago, then: before an act younger than that. Older, it can't be told, and only a press decides it.
        return now - act < 30 || pressed
    }
    enum OldYes: Equatable { case land, sendAsNew, end }
    // An old yes. Playing now, it landed (`switching`: he asked for another stream of the film that is on, so the film
    // playing says nothing unless the answer is this act's own).
    static func oldYes(playsNow: Bool, endedBeforeAct: Bool, switching: Bool) -> OldYes {
        if playsNow, !(switching && endedBeforeAct) { return .land }
        return endedBeforeAct ? .sendAsNew : .end
    }
}

// A video or a link goes with one answer at its end, and the Mac holds it while it looks for the TV. Thrown or asked for again
// in that time it is not sent a second time: both would be opened, the second over the first, from its start.
enum PlainRule {
    // The Mac gives a send up after some 25 s; one older than this is a line that will never answer.
    static let limit = 30.0
    // `same`: the one still out is this very video.
    static func joins(same: Bool, age: Double) -> Bool { same && age >= 0 && age <= limit }
}

// Which episode the TV has on. The reading's own season and episode, when it has them, and nothing else: the show's list is
// looked up a moment after each reading, so it still names the episode before (gate B on r34, H2: the page said "S1 E2 ·
// Playing on the TV" over S1 E3, and a flick there threw the first over the second).
enum EpisodeRule {
    typealias Number = (season: Int, episode: Int)
    // `said`: the reading's. `asked`: the episode in question, by the show's list or its own id. `listed`: whether the
    // looked-up episode is that one, nil when the show hasn't been looked up.
    static func isOn(said: Number?, asked: Number?, listed: Bool?) -> Bool {
        if let said, let asked { return said == asked }
        return listed ?? false
    }
    // "tt1234567:2:15" is S2 E15.
    static func number(_ id: String) -> Number? {
        let p = id.split(separator: ":")
        guard p.count == 3, let s = Int(p[1]), let e = Int(p[2]) else { return nil }
        return (s, e)
    }
    // Whether a start's line ("S1 E12") is this episode: the whole of it, never "S1 E1" inside "S1 E12".
    static func line(_ line: String, is n: Number) -> Bool {
        let own = line.prefix { $0 != "·" }.trimmingCharacters(in: .whitespaces)
        return own == "S\(n.season) E\(n.episode)"
    }
}

// What is said of a throw that got no answer, once the TV answers again.
enum FailureRule {
    // How long the words and their key stand.
    static let standsFor: TimeInterval = 20
    enum Words: Equatable { case same, neverArrived, didNotStart }
    // `reach`: the words are "Can’t reach the TV". `readSince`: a reading has come in since. `startingThere`: the Mac is
    // starting something (it may be this: followed, not judged). `endedThere`: its last start ended after this throw.
    static func words(reach: Bool, readSince: Bool, startingThere: Bool, endedThere: Bool) -> Words {
        guard reach, readSince, !startingThere else { return .same }
        return endedThere ? .didNotStart : .neverArrived
    }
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

// A key the Mac says came too late is a fact about the line, not about that key: on a bad stretch every other key of a
// quick run is late, and a note for each stood one over the other for as long as keys were pressed. Said once per stretch; a
// stretch ends when no key has been late for a while.
struct LateNotes {
    static let quiet = 10.0
    private(set) var last: Double?
    // `now`: seconds, running. Whether this late key is said.
    mutating func say(at now: Double) -> Bool {
        defer { last = now }
        guard let last else { return true }
        return now - last > Self.quiet
    }
}
// What is said of an edit to Mint's queue, or of typed words, that didn't go through. The Mac answering no is a fact; a line
// that failed or ran out of time says nothing about whether it got there, and "didn’t get that" over an edit the TV had
// taken was a lie (the list then showed it done).
enum LostWords {
    enum End: Equatable { case refused, unknown }
    // `status`: the Mac's answer, nil when none came.
    static func end(status: Int?) -> End { status == nil ? .unknown : .refused }
    // `mint`: an edit to Mint's queue; else something sent to the TV.
    static func words(_ e: End, mint: Bool) -> String {
        switch e {
        case .refused: return mint ? "Mint didn’t get that" : "The TV didn’t get that"
        case .unknown: return mint ? "That may not have reached Mint" : "That may not have reached the TV"
        }
    }
}

// What a finger that moved on the lip meant while a start is under way: pulled down, the start is called off; a thumb that only
// rolled pressed it; anything else, let go of, is nothing.
enum LipPull {
    case callOff, press, nothing
    static func of(_ t: CGSize) -> LipPull { t.height > 36 && t.height > abs(t.width) ? .callOff : hypot(t.width, t.height) < 30 ? .press : .nothing }
}
// A start called off by him (the lip pulled down, Stop held). The card is not moved to be moved back: where it rests it
// stays, and only one that is gone, with nothing bringing it back, comes back in its place. What the chip says is said in
// the step it is called off. Once the TV has been told to play it, the stop is behind that and the film may still come
// up, so the chip says the stop is going rather than "Flick up to play" as if nothing had left; the TV's reading has the
// last word either way.
enum CallOff {
    enum Card: Equatable { case stays, comesBack }
    static func card(resting: Bool, gone: Bool) -> Card { !resting && gone ? .comesBack : .stays }
    static let word = "Stopping…"
    // `phase`: the start's step as the Mac names it. From the link's leaving on, Stremio has it and the film may come up
    // (the bridge's own linkIsOut, and what follows it).
    static func mayHaveStarted(phase: String?) -> Bool { ["sent", "player", "retry", "again", "covered", "playing", "passed"].contains(phase ?? "") }
}

// Up next opening in one column. From the page's top the words are below the fold and the list comes at once. From
// further down the words are on the screen where the list will travel: they go first, and only then does the list come,
// so two texts never stand in one place at part strength.
enum QueueOpen {
    static let wordsOut = 0.1
    static func wordsFirst(atTop: Bool) -> Bool { !atTop }
}

// A queue row swiped to the left. The row is under the finger: as far as the finger has gone, measured on the screen.
// Not in the row's own space: that moves with the row. Let go far enough or fast enough it is removed, once; part
// way it rests open on Remove; else shut. The lift that ends a swipe is not a tap on the row.
enum SwipeRule {
    enum End: Equatable { case remove, open, shut }
    static let far = -190.0, fast = -300.0, part = -44.0, stop = -300.0
    static func sideways(dx: Double, dy: Double) -> Bool { abs(dx) > abs(dy) * 1.6 }
    static func follow(base: Double, travel: Double) -> Double { min(0, max(base + travel, stop)) }
    static func end(x: Double, predicted: Double) -> End { x < far || predicted < fast ? .remove : x < part ? .open : .shut }
    static func tapCounts(since swipeEnded: Double) -> Bool { swipeEnded > 0.35 }
}

// The keyboard over a page that gives it no room of its own: how much of the page's foot it covers, above what the
// screen keeps clear there anyway. `top`: the keyboard's top edge on the screen, nil with none; `foot`: the screen's own
// clear band at its foot.
enum KeyboardRule {
    static func room(top: Double?, height: Double, screen: Double, foot: Double) -> Double {
        guard let top, height > 0, top < screen - 1 else { return 0 }
        return max(0, screen - top - foot)
    }
}

// When a reading in hand may still stand for what the TV is doing now.
enum ReachRule {
    // A TV that stops answering is held off for a few seconds only over something heard just before. Over a reading from
    // hours ago it held yesterday's film up as playing, with live keys, for 8 s after coming back to the app.
    static let blipWithin: TimeInterval = 30
    static func holdsBlip(sinceOnline: TimeInterval) -> Bool { sinceOnline < blipWithin }
    // Back after this long with no word, the reading in hand is the one kept from last time, as on a fresh launch.
    static let keptAfter: TimeInterval = 600
    static func readsAsKept(sinceHeard: TimeInterval) -> Bool { sinceHeard >= keptAfter }
}

// The TV off, or gone from the network, and he throws or presses all the same: what is said, and when. Told by one thing alone,
// whether the TV has been heard from since he let go (a step of the start, or a reading asked for after it); a yes from the Mac
// says nothing about the TV behind it.
enum OutRule {
    // Known to be out of reach as he let go: a moment for it to be back after all, and it is said. Not known: "Reaching the
    // TV…" where "Sending…" stood, and only a long silence is said to be one.
    static let sayKnown = 1.4, reaching = 1.8, giveUp = 8.0
    enum Step: Equatable { case wait, reaching, out }
    static func start(elapsed: Double, known: Bool, heard: Bool) -> Step {
        if heard { return .wait }
        if elapsed >= (known ? sayKnown : giveUp) { return .out }
        return elapsed >= reaching ? .reaching : .wait
    }
    // A step of a start that needs the TV itself: the Mac's own ("got", "start") and the phone's ("reaching") say nothing of it,
    // and waking is a TV that has been asked and hasn't come on yet.
    static func tookIt(_ phase: String) -> Bool { ["awake", "opening", "sent", "player", "playing"].contains(phase) }
    // A press nothing has been heard after. Told at `press` only on word against it since: a reading asked for after the press
    // that failed, or one that says the TV isn't there. A reading merely still out is a slow one far more often than a TV that
    // has gone: nothing is said and nothing taken back until `silence`, counted
    // from the last sign of the TV, which is the press or an older reading that has come back since with the TV on it.
    static let press = 1.75, silence = 4.0
    static func pressLost(since: Double, quiet: Double, against: Bool) -> Bool { since >= press && (against || quiet >= silence) }
    // A press: whether the play key may show it at once. Not while the TV is in doubt: a reading missed, one that says the TV
    // isn't there, or one still not back after this long.
    static let slow = 1.5
    static func doubted(missed: Bool, offline: Bool, asking: Double?) -> Bool { missed || offline || (asking ?? 0) > slow }
}

// The TV's own screen on the Remote: when it is fetched and drawn, and when a reading waits for its first picture.
enum ScreenRule {
    // Not under a film's poster, and not while the TV is out: the picture is covered then, and it was decoded and drawn under
    // the cover all the while. `returning`: a reading that has the TV back is waiting for it.
    static func runs(on: Bool, film: Bool, out: Bool, returning: Bool) -> Bool { on && (returning || (!film && !out)) }
    // A reading that turns the picture to the TV's screen, from a poster or from the cover of a TV that was out, lands with the
    // screen's first picture in hand. Never for a TV that is asleep or on another input: there is none to wait for.
    static func waits(screen: Bool, black: Bool, fromScreen: Bool, out: Bool, showing: Bool) -> Bool {
        screen && !black && (!fromScreen || out) && !showing
    }
    // The most a reading is held for its picture, counted from the first one that wanted it: a ceiling, never a wait. Opening, every
    // page waits on that reading, so it is held for less; not when it is the one that has the TV back.
    static func hold(opening: Bool, back: Bool) -> Double { opening && !back ? 0.6 : 1.2 }
    // What there is to show of the TV back from out of reach: its live screen, or once the time is up the last picture kept of it,
    // marked as old; never black, never nothing. Not a still of now: that takes the Mac over two seconds, on the live screen's own Wi-Fi.
    enum Seen: Equatable { case wait, present, kept }
    static func seen(live: Bool, spent: Double, most: Double) -> Seen { live ? .present : spent >= most ? .kept : .wait }
    // How soon the Remote in front looks again: with the TV out, soon, so what he sees come back is the TV and not the next look at it.
    // On the other pages it is their words and keys that wait for it.
    static func look(out: Bool, remote: Bool = true) -> Double { !out || !remote ? 1 : 0.2 }
}

// The source an episode played from, found again in the next one's list: the same release from the same add-on, else the
// same add-on at the same size, else none (the best is taken, as for any episode).
enum SourceRule {
    struct Source: Codable, Equatable {
        var addon = "", quality = "", hdr = "", file = ""
        // What two episodes of one release share: the file's name from its size on ("1080p.WEB-DL.x264-GRP").
        var release: String {
            for line in file.split(separator: "\n") {
                if let r = line.range(of: #"(?i)(2160|1440|1080|720|576|480)p.*$"#, options: .regularExpression) {
                    let s = line[r].lowercased().trimmingCharacters(in: .whitespaces)
                    // The size alone names no release.
                    if s.count > 6 { return s }
                }
            }
            return ""
        }
    }
    static func closeness(_ now: Source, _ it: Source) -> Int {
        let same = !now.addon.isEmpty && now.addon == it.addon
        if !now.release.isEmpty, now.release == it.release { return same ? 4 : 3 }
        guard same, !now.quality.isEmpty, now.quality == it.quality else { return 0 }
        return now.hdr == it.hdr ? 2 : 1
    }
    // The place in the list, nil when nothing there is the same source. The first of equals.
    static func pick(_ now: Source, from list: [Source]) -> Int? {
        let near = list.enumerated().map { ($0.offset, closeness(now, $0.element)) }.filter { $0.1 > 0 }
        return near.max { ($0.1, -$0.0) < ($1.1, -$1.0) }?.0
    }
}

// How long is left, for the lip. Never a count of seconds: under a minute it is the last minute, and it stands until the next
// thing's line takes its place. `past`: seconds since the end; with nothing after it by then, no time is said.
enum LeftRule {
    static let stands = 15.0
    static func words(left: Double, past: Double) -> String? {
        guard left > 0 || past < stands else { return nil }
        return "\(max(1, Int((left / 60).rounded(.up)))) min left"
    }
}

// Whether a show's page goes over to the episode the TV has gone on to. One he chose leads until it has been on (`played`): then
// the page goes on with the TV, as it does when he has chosen nothing. Never from under a throw on its way, nor once he has
// ticked another stream for the episode he is looking at.
enum FollowRule {
    // Not under his hand: the list of episodes open, the card held, the page moving under a finger. Done once he has let go.
    static func may(listOpen: Bool, held: Bool, moving: Bool) -> Bool { !listOpen && !held && !moving }
    static func follows(picked: Bool, played: Bool, throwing: Bool, ticked: Bool) -> Bool { !throwing && !ticked && (!picked || played) }
}

// An episode stopped at its very end, with another to come: not a pause.
enum EndRule {
    static func between(episode: Bool, playing: Bool, at: Double, length: Double) -> Bool { episode && !playing && length > 0 && at >= length - 1500 }
}

// Where a film or an episode that has gone from the TV was left: what was last read of it, and no further. A reading is not
// counted on to the moment its end was noticed: with the phone away while it played and the TV stopped meanwhile, that was
// hours, and a third in was taken for played to its end.
enum SpotRule {
    typealias Number = (season: Int, episode: Int)
    // Until when it is known to have run. The next episode on by itself says when this one ended: then, however long ago it was read.
    static func till(heard: Date, was: Number?, now: Number?, nowBegan: Date?) -> Date {
        guard let was, let now, let nowBegan, now == (was.season, was.episode + 1) || now == (was.season + 1, 1) else { return heard }
        return max(heard, nowBegan)
    }
    // Continue watching has come again since. It is news only where it says something else than it did as the film was left, and
    // for the first minutes only where it is further on: it is written now and then, and may still say an earlier minute of the
    // very same evening. Later on it is what knows of a film watched elsewhere.
    // A word refused is asked again once those minutes are over. Not so a word from the last minutes of what was seen to its end:
    // the list may never say more of it than that.
    // `refused`: that word, the first one seen after the end, whenever it came. After the ten minutes another one is news: he went
    // back to the ending on purpose.
    static func takes(listed: Double, was: Double?, refused: Double?, left: Double, since: TimeInterval) -> Bool {
        listed != was && (credits(listed, left) ? since > 600 && refused != nil && listed != refused : listed > left || since > 600)
    }
    static func credits(_ listed: Double, _ left: Double) -> Bool { left >= 0.97 && listed >= 0.9 }
    // Whether it goes on from there: said on its page and sent, both by this. Under it is from the top, and from 97 % on over again.
    static func resumes(_ p: Double) -> Bool { p > 0.01 && p < 0.97 }
}

// Where an open list of episodes stands, when its page is laid out anew (folded, opened, turned, or by iOS in another size while the
// app is away): a new scroll begins at its top, and the list stood at the season's first episode.
enum ListPlace {
    // The row under the held header. `at`: how far the page is scrolled; `start`: where the rows begin in it; `held`: the header's
    // room. Nil: the page is at its top still, the header not held.
    static func row(at: CGFloat, start: CGFloat, held: CGFloat, height: CGFloat, count: Int) -> Int? {
        guard count > 0, height > 0, at > 1, at + held > start - height / 2 else { return nil }
        return min(count - 1, max(0, Int(((at + held - start) / height).rounded())))
    }
    static func offset(row: Int, start: CGFloat, held: CGFloat, height: CGFloat) -> CGFloat { start + CGFloat(row) * height - held }
}

// A show's card in Continue watching, once the TV has been read on a later episode than the one it names: it says that one, as the
// lip does. The list is written later than the TV goes on, and its card said "S2 E9" beside a lip on S2 E10; thrown, it started
// the ended one over.
enum AheadRule {
    // `changed`: the list has said something else of the show since. For ten minutes it may be an earlier save of the same
    // evening, and a word from an episode's last minutes never says he went back to it.
    static func listWins(listed: EpisodeRule.Number, progress: Double?, changed: Bool, ahead: EpisodeRule.Number, since: TimeInterval) -> Bool {
        listed >= ahead || (changed && since > 600 && (progress ?? 0) < 0.9)
    }
}

// Which of a show's episodes he has watched, from what is known on this phone: where Stremio's Continue watching says he is
// (everything before it), and what the TV was seen to play. An episode passed over by a throw, or by a change seen on the TV
// as it was made, was not watched, and nor was the one left part-way for it: a throw of E11 ticked E10, which he had never
// opened, and E9 a third in.
struct WatchedRecord: Codable, Equatable {
    // Where he is, and the furthest place he has been. Season and episode as one number, in order.
    private(set) var at: Int?, top = 0
    // Passed over or left part-way: from each first one up to, and without, its last.
    private(set) var gaps: [[Int]] = []
    // Seen to run to their end.
    private(set) var done: Set<Int> = []
    // What Continue watching last said, and the places this phone knows of by itself: its word for one of those is no news.
    private var listed: Int?, known: [Int] = []
    static let end = 0.9
    static func key(_ season: Int, _ episode: Int) -> Int { season * 10_000 + episode }

    func seen(_ season: Int, _ episode: Int) -> Bool {
        let k = Self.key(season, episode)
        return season > 0 && (done.contains(k) || (k < top && !gaps.contains { $0[0] <= k && k < $0[1] }))
    }
    // Continue watching's word. He goes on at the TV with the phone away, and it says so later: all up to there was watched.
    mutating func list(_ k: Int, progress: Double) {
        if progress >= Self.end { done.insert(k) }
        guard k != listed else { return }
        listed = k
        if !known.contains(k) { go(to: k, jumped: false) }
    }
    // `jumped`: thrown from here, or seen to change on the TV from one reading to the next.
    mutating func go(to k: Int, jumped: Bool) {
        if jumped { known = [k] + known.filter { $0 != k }.prefix(11) }
        guard k != at else { return }
        defer { at = k; top = max(top, k) }
        if jumped {
            if k > top { gaps.append([top, k]) }
        } else if let from = at, k > from {
            gaps = gaps.flatMap { g in [[g[0], min(g[1], from)], [max(g[0], k), g[1]]].filter { $0[0] < $0[1] } }
        }
    }
    mutating func finish(_ k: Int) { done.insert(k) }
}
