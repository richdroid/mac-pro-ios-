import Foundation
import CoreGraphics

// The throw's arithmetic, run on its own (warden, 12-23, call 5b): TVApp/Sources/TVThrow.swift and TVLanding.swift compiled with this
// file alone, on the Mac that builds the app.   swiftc -swift-version 5 TVApp/Sources/TVThrow.swift TVApp/Sources/TVLanding.swift TVApp/Sources/TVShared.swift ci/throw-tests/main.swift -o /tmp/throw-tests
// What it proves: the flight's length over 400 to 4,000 pt/s (never longer when he throws faster, held to 0.16 and
// 0.45 s, the whole card past the top edge, worked out the same every time it is asked), and the finger's speed as the
// sampler reads it at 2,000 pt/s. What it cannot: his own thumb, and how the flight is drawn.
var failed = 0, passed = 0
func check(_ ok: Bool, _ what: String) { if ok { passed += 1 } else { failed += 1; print("FAIL " + what) } }
func near(_ a: Double, _ b: Double, _ tol: Double) -> Bool { abs(a - b) <= tol }
// From the release to the card taken away: the flight, and the frame its last place is on the screen.
func whole(_ f: ThrowFlight) -> Double { f.dur + ThrowRules.lastFrame }

// The card where a throw leaves it: screens and rests as in the four postures (points).
struct Case { let name: String; let screen: CGSize; let card: CGSize; let center: CGPoint; let scale: CGFloat }
let cases = [
    Case(name: "folded, page card", screen: CGSize(width: 420, height: 912), card: CGSize(width: 187, height: 280), center: CGPoint(x: 210, y: 300), scale: 0.9),
    Case(name: "upright open, page card low", screen: CGSize(width: 884, height: 1200), card: CGSize(width: 260, height: 390), center: CGPoint(x: 442, y: 760), scale: 0.95),
    // As logged in r34's films: the page's card let go at the lip's height, and a shelf's poster from the foot of the screen.
    Case(name: "upright, flick-upright", screen: CGSize(width: 669, height: 951), card: CGSize(width: 260, height: 390), center: CGPoint(x: 334, y: 113), scale: 0.72),
    Case(name: "upright, shelf-throw", screen: CGSize(width: 669, height: 951), card: CGSize(width: 126, height: 189), center: CGPoint(x: 82, y: 514), scale: 0.93),
    Case(name: "upright, a big card thrown low", screen: CGSize(width: 669, height: 951), card: CGSize(width: 368, height: 552), center: CGPoint(x: 334, y: 700), scale: 1.03),
    Case(name: "flat, shelf poster", screen: CGSize(width: 1200, height: 884), card: CGSize(width: 120, height: 180), center: CGPoint(x: 300, y: 420), scale: 1.0),
    Case(name: "sideways, stream row", screen: CGSize(width: 912, height: 420), card: CGSize(width: 380, height: 64), center: CGPoint(x: 456, y: 250), scale: 1.0),
    Case(name: "in the lip already", screen: CGSize(width: 420, height: 912), card: CGSize(width: 187, height: 280), center: CGPoint(x: 210, y: 40), scale: 0.7),
]
for c in cases {
    var last = Double.infinity
    var sawMin = false, sawMax = false
    for speed in stride(from: 400.0, through: 4000.0, by: 50.0) {
        let v = CGSize(width: 0, height: -speed)
        let off = CGSize(width: 0, height: -120)
        let f = ThrowRules.flight(v: v, center: c.center, offset: off, card: c.card, scale: c.scale, tilt: 0, top: 0)
        check(f.dur <= last + 1e-12, "\(c.name): a faster throw is never a longer flight (\(speed) pt/s: \(f.dur) after \(last))")
        last = f.dur
        check(whole(f) >= ThrowRules.flightMin - 1e-12 && whole(f) <= ThrowRules.flightMax + 1e-12, "\(c.name): \(speed) pt/s flies \(f.dur) s, outside 0.16 to 0.45")
        if near(whole(f), ThrowRules.flightMin, 1e-12) { sawMin = true }
        if near(whole(f), ThrowRules.flightMax, 1e-12) { sawMax = true }
        let way = c.center.y + ThrowRules.halfHeight(c.card, scale: c.scale * ThrowRules.endScale, tilt: 0)
        // The distance over his speed (never under the floor), opened at 1.3 times its average, then held to the limits.
        let want = min(ThrowRules.flightMax, max(ThrowRules.flightMin, 1.3 * Double(max(40, f.dist - ThrowRules.clear(CGFloat(speed), way: way) + 16)) / max(speed, Double(ThrowRules.floorSpeed))))
        check(near(whole(f), want, 1e-9), "\(c.name): \(speed) pt/s takes the distance over the speed (\(whole(f)) against \(want))")
        check(Double(f.speed) == speed, "\(c.name): the speed kept is the one he let go at")
        // The whole card is past the display's top at the end, by its own numbers, and is said to be.
        let endY = c.center.y + (f.to.height - off.height)
        let edge = endY + ThrowRules.halfHeight(c.card, scale: c.scale * ThrowRules.endScale, tilt: f.spin)
        check(edge < 0 && abs(edge - f.bottom) < 0.01, "\(c.name): \(speed) pt/s ends with the card off the top (its bottom edge at \(edge), said \(f.bottom))")
        // Told gone when it goes: its edge at the top at that moment, a hair before the end, and moving.
        let k = ThrowRules.along(f.off / f.dur)
        let then = c.center.y + (f.to.height - off.height) * k + ThrowRules.halfHeight(c.card, scale: c.scale * (1 - (1 - ThrowRules.endScale) * k), tilt: f.spin * k)
        check(abs(then) < 0.5 && f.off <= f.dur && f.off > f.dur * 0.4, "\(c.name): \(speed) pt/s is off the top when the TV is told it is (\(then) pt at \(f.off) of \(f.dur) s)")
        let pace = Double(f.dist) * (ThrowRules.along(min(1, f.off / f.dur + 0.01)) - ThrowRules.along(f.off / f.dur - 0.01)) / 0.02 / f.dur
        check(pace > 150, "\(c.name): \(speed) pt/s, still moving as it goes (\(pace) pt/s)")
        // A frame held just before the end (r37's stood 37 and 39 ms, then the card was taken away): what stands in it is past the
        // edge already. (50 ms at the speeds his thumb and the films' finger have let go at, 250 to 1,300 pt/s; two
        // frames at any.)
        func edgeAt(_ t: Double) -> CGFloat {
            let k = ThrowRules.along(max(0, t) / f.dur)
            return c.center.y + (f.to.height - off.height) * k + ThrowRules.halfHeight(c.card, scale: c.scale * (1 - (1 - ThrowRules.endScale) * k), tilt: 0)
        }
        check(edgeAt(f.dur - 0.034) < 0, "\(c.name): \(speed) pt/s, two frames before the end the card is over the edge (\(edgeAt(f.dur - 0.034)))")
        if speed <= 1500 && whole(f) > 0.2 { check(edgeAt(f.dur - 0.05) < 0, "\(c.name): \(speed) pt/s, and 50 ms before it (\(edgeAt(f.dur - 0.05)))") }
        // No slower than r37's flight anywhere on the screen: 16 pt past the edge in the same time to its being taken away.
        let was = whole(f), rise = c.center.y + ThrowRules.halfHeight(c.card, scale: c.scale * ThrowRules.endScale, tilt: 0) + 16
        for i in 1...8 {
            let t = f.dur * Double(i) / 8, k = ThrowRules.along(t / was)
            let then = c.center.y - max(40, rise) * k + ThrowRules.halfHeight(c.card, scale: c.scale * (1 - (1 - ThrowRules.endScale) * k), tilt: 0)
            check(edgeAt(t) <= then + 0.01, "\(c.name): \(speed) pt/s, never behind r37's flight (\(edgeAt(t)) against \(then) at \(t) s)")
        }
        // To the old edge (82, the root view's top under the upright bar), the same throw stops in sight, and shows as that.
        let old = ThrowRules.flight(v: v, center: c.center, offset: off, card: c.card, scale: c.scale, tilt: 0, top: 82)
        // (Not the hardest throws: they are flown farther past the edge than 82 pt.)
        if ThrowRules.clear(CGFloat(speed), way: way) < 82 { check(old.bottom > 0, "\(c.name): flown to 82, the card's bottom edge is still on the screen (\(old.bottom))") }
        // Asked twice, the same answer: what the send tells the TV (asked in the release) is what the hand then flies.
        let again = ThrowRules.flight(v: v, center: c.center, offset: off, card: c.card, scale: c.scale, tilt: 0, top: 0)
        check(again == f, "\(c.name): the same release gives the same flight")
    }
    print(String(format: "%@: 400 pt/s %.3f s, 1100 %.3f, 2000 %.3f, 2400 %.3f, 4000 %.3f", c.name,
                 ThrowRules.flight(v: CGSize(width: 0, height: -400), center: c.center, offset: .zero, card: c.card, scale: c.scale, tilt: 0, top: 0).dur,
                 ThrowRules.flight(v: CGSize(width: 0, height: -1100), center: c.center, offset: .zero, card: c.card, scale: c.scale, tilt: 0, top: 0).dur,
                 ThrowRules.flight(v: CGSize(width: 0, height: -2000), center: c.center, offset: .zero, card: c.card, scale: c.scale, tilt: 0, top: 0).dur,
                 ThrowRules.flight(v: CGSize(width: 0, height: -2400), center: c.center, offset: .zero, card: c.card, scale: c.scale, tilt: 0, top: 0).dur,
                 ThrowRules.flight(v: CGSize(width: 0, height: -4000), center: c.center, offset: .zero, card: c.card, scale: c.scale, tilt: 0, top: 0).dur) + (sawMin ? " (reaches the 0.16 floor)" : "") + (sawMax ? " (reaches the 0.45 cap)" : ""))
}
// Under the floor speed every throw flies as the floor's: a card let go nearly still still leaves briskly.
do {
    let c = cases[1]
    let slow = ThrowRules.flight(v: CGSize(width: 0, height: -400), center: c.center, offset: .zero, card: c.card, scale: c.scale, tilt: 0, top: 0)
    let floor = ThrowRules.flight(v: CGSize(width: 0, height: -ThrowRules.floorSpeed), center: c.center, offset: .zero, card: c.card, scale: c.scale, tilt: 0, top: 0)
    check(slow.dur == floor.dur, "400 pt/s flies as the floor speed does")
}
// The lean: his own line, never more than 35 degrees, and the card still clears the top.
for lean in [-2.0, -0.7, -0.3, 0.0, 0.3, 0.7, 2.0] {
    let c = cases[0], speed = 2000.0
    let v = CGSize(width: lean * speed / (1 + lean * lean).squareRoot(), height: -speed / (1 + lean * lean).squareRoot())
    let f = ThrowRules.flight(v: v, center: c.center, offset: .zero, card: c.card, scale: c.scale, tilt: 0, top: 0)
    check(abs(f.lean) <= ThrowRules.maxLean + 1e-9, "lean \(lean) is held to 35 degrees (\(f.lean))")
    check(near(Double(f.lean), max(-0.7, min(0.7, lean)), 1e-6), "lean \(lean) is his own line up to the limit (\(f.lean))")
    check(abs(f.spin) <= ThrowRules.maxSpin, "the turn is held to 14 degrees")
    check(f.bottom < 0, "leaning \(lean) and turned \(f.spin) degrees, the whole card is off the top (\(f.bottom))")
    check(whole(f) >= ThrowRules.flightMin - 1e-12 && whole(f) <= ThrowRules.flightMax + 1e-12, "a leaning throw is held to the same limits")
}
// A release not going up (still, sideways, down) is flown straight up.
for v in [CGSize.zero, CGSize(width: 900, height: 0), CGSize(width: 0, height: 300), CGSize(width: 100, height: -40)] {
    check(ThrowRules.flight(v: v, center: cases[0].center, offset: .zero, card: cases[0].card, scale: 1, tilt: 0, top: 0).lean == 0, "a release at \(v) has no lean")
}

// The finger's speed as the sampler reads it. Made-up touches, straight up at 2,000 pt/s.
func track(hz: Double, speed: Double, for seconds: Double, then extra: [(Double, CGPoint)] = []) -> VelocityTrack {
    var t = VelocityTrack(), n = Int((seconds * hz).rounded())
    for i in 0...n { let at = Double(i) / hz; t.add(CGPoint(x: 200, y: 700 - speed * at), at: 10 + at) }
    let end = 10 + Double(n) / hz, y = 700 - speed * Double(n) / hz
    for (dt, d) in extra { t.add(CGPoint(x: 200 + d.x, y: y + d.y), at: end + dt) }
    return t
}
for hz in [60.0, 120.0, 240.0] {
    let v = track(hz: hz, speed: 2000, for: 0.15).velocity
    check(near(Double(v.height), -2000, 20) && abs(v.width) < 1, "\(Int(hz)) Hz touches at 2,000 pt/s read as 2,000 (\(v.height))")
}
for speed in [400.0, 1100.0, 2400.0, 4000.0] {
    let v = track(hz: 120, speed: speed, for: 0.12).velocity
    check(near(Double(v.height), -speed, speed * 0.01), "120 Hz touches at \(Int(speed)) pt/s read as that (\(v.height))")
}
do {
    // A short flick: 50 ms of travel is enough to be read at its speed.
    let v = track(hz: 120, speed: 2000, for: 0.05).velocity
    check(near(Double(v.height), -2000, 20), "a 50 ms flick at 2,000 pt/s reads as 2,000 (\(v.height))")
    // One touch, or two inside 8 ms, say nothing (no speed made up from a single sample).
    var one = VelocityTrack(); one.add(CGPoint(x: 0, y: 0), at: 1)
    check(one.velocity == .zero, "one touch has no speed")
    one.add(CGPoint(x: 0, y: -40), at: 1.004)
    check(one.velocity == .zero, "two touches 4 ms apart have no speed")
    // Thrown, then held still for a tenth of a second before the lift: that is a card let go still.
    let held = track(hz: 120, speed: 2000, for: 0.1, then: (1...12).map { (Double($0) / 120, CGPoint.zero) }).velocity
    check(abs(held.height) < 1, "moved at 2,000 pt/s then held still 100 ms reads as still (\(held.height))")
    // Only the last 80 ms count: slow for a while, then fast, reads fast.
    var t = VelocityTrack()
    for i in 0...24 { t.add(CGPoint(x: 0, y: 700 - 100 * Double(i) / 120), at: Double(i) / 120) }
    for i in 1...12 { t.add(CGPoint(x: 0, y: 680 - 2000 * Double(i) / 120), at: 0.2 + Double(i) / 120) }
    check(near(Double(t.velocity.height), -2000, 260), "slow, then 100 ms at 2,000 pt/s reads near 2,000 (\(t.velocity.height))")
    t.reset(); check(t.velocity == .zero, "reset forgets")
}
// The build's forced speed: along his own line, only for a release going up, and off when not asked for.
do {
    let f = ThrowRules.forced(CGSize(width: 30, height: -300), to: 2400)
    check(near(Double(hypot(f.width, f.height)), 2400, 0.001) && near(Double(f.width / f.height), 30.0 / -300.0, 1e-9), "forced to 2,400 pt/s along its own line")
    check(ThrowRules.forced(CGSize(width: 30, height: -300), to: 0) == CGSize(width: 30, height: -300), "no forcing unless asked")
    check(ThrowRules.forced(CGSize(width: 0, height: 200), to: 2400) == CGSize(width: 0, height: 200), "a release going down is left alone")
    check(ThrowRules.forced(.zero, to: 2400) == .zero, "a tap is left alone")
    check(ThrowRules.forcedSpeed == 0, "never forced outside the build's films")
}
// The landing (round 34): on the Mac's word when that word is about this throw, never on one that isn't. Times in ms.
do {
    let thrown = 1_000_000.0
    func says(_ w: LandRule.Word, _ t: String? = "s0") -> LandRule.Verdict { LandRule.judge(w, token: t, since: thrown, now: thrown + 4000) }
    check(says(.line) == .land, "the throw's own line: it lands on the word")
    check(says(.line, "") == .land, "and when the Mac picked the stream")
    check(says(.reading) == .land, "a reading that names it lands it")
    check(says(.again(stepped: true)) == .land, "joined a start still running: its word is this throw's")
    check(says(.again(stepped: false)) == .readFirst, "an old answer said again: the TV is asked before anything is felt")
    check(says(.lastStart(token: "s0", at: thrown + 3200, startingNow: false)) == .readFirst, "the Mac's status: this start did play, some time in the last half minute; whether it does now is the TV's to say")
    check(says(.lastStart(token: "s0", at: thrown - 5000, startingNow: false)) == .ignore, "the film before it, under the same token, is not this one")
    check(says(.lastStart(token: "s0", at: thrown - 5000, startingNow: true)) == .ignore, "nor while this one is starting")
    check(says(.lastStart(token: "s0", at: thrown + 1, startingNow: true)) == .ignore, "nothing has landed while the Mac says it is starting")
    check(says(.lastStart(token: "s1", at: thrown + 3200, startingNow: false)) == .ignore, "another stream's ending is not this one's")
    check(says(.lastStart(token: "s0", at: nil, startingNow: false)) == .ignore, "an ending with no time says nothing about when")
    check(says(.lastStart(token: nil, at: thrown + 3200, startingNow: false)) == .readFirst, "an ending with no token: the TV is asked")
    check(says(.lastStart(token: "s4", at: thrown + 3200, startingNow: false), "") == .readFirst, "a pick's ending names a token this phone never had: the TV is asked")
}
// Heard long after the throw (the phone back out of a pocket): never a landing.
do {
    let thrown = 1_000_000.0, hours = thrown + 3 * 3_600_000
    let words: [LandRule.Word] = [.line, .reading, .again(stepped: true), .again(stepped: false), .lastStart(token: "s0", at: thrown + 3200, startingNow: false)]
    for w in words { check(LandRule.judge(w, token: "s0", since: thrown, now: hours) == .old, "three hours on, \(w) is old news") }
    check(LandRule.judge(.line, token: "s0", since: thrown, now: thrown + 95_000) == .land, "the slowest start there is still lands")
    check(LandRule.judge(.lastStart(token: "s1", at: thrown + 3200, startingNow: false), token: "s0", since: thrown, now: hours) == .ignore, "another's ending stays another's")
}
// What the phone may send for a throw after its first send.
do {
    check(AgainRule.maySend(age: 0, startingThere: false) && AgainRule.maySend(age: 100, startingThere: false), "a young throw is asked about, and sent again if it was lost")
    check(!AgainRule.maySend(age: 100.5, startingThere: false) && !AgainRule.maySend(age: 3 * 3600, startingThere: false), "an old one never starts anything")
    check(AgainRule.maySend(age: 3 * 3600, startingThere: true), "unless the Mac is starting that very thing now: it is joined")
    check(!AgainRule.maySend(age: -5, startingThere: false), "a clock set back is no proof of youth")
    check(AgainRule.oldYes(playsNow: true, endedBeforeAct: false, switching: false) == .land, "an old yes over a film that plays: it landed")
    check(AgainRule.oldYes(playsNow: false, endedBeforeAct: true, switching: false) == .sendAsNew, "an earlier start's answer: this throw is a start of its own")
    check(AgainRule.oldYes(playsNow: false, endedBeforeAct: false, switching: false) == .end, "this throw's own start, and he has left it: over, and nothing felt")
    check(AgainRule.oldYes(playsNow: true, endedBeforeAct: true, switching: true) == .sendAsNew, "another stream asked for, an earlier start's answer: the film playing is the old stream")
    // Which start an old answer is of, by the Mac's word for when, its status, or nothing.
    func before(ago: Double? = nil, at: Double? = nil, act: Double, pressed: Bool = false) -> Bool { AgainRule.endedBeforeAct(ago: ago, endedAt: at, act: 1000 - act, now: 1000, pressed: pressed) }
    check(!before(ago: 37, act: 40) && before(ago: 60, act: 5), "by the Mac's own word for how long ago")
    check(!before(at: 970, act: 40) && before(at: 950, act: 5), "by its status")
    check(before(act: 5) && !before(act: 40) && before(act: 40, pressed: true), "by neither: over 30 s ago, so before a young act; a press is never refused")
}
// The episode the TV has on, and a start's line.
do {
    check(EpisodeRule.isOn(said: (1, 3), asked: (1, 3), listed: false), "the reading's own number decides")
    check(!EpisodeRule.isOn(said: (1, 3), asked: (1, 2), listed: true), "over the looked-up series")
    check(EpisodeRule.isOn(said: nil, asked: (1, 2), listed: true) && !EpisodeRule.isOn(said: nil, asked: (1, 2), listed: nil), "which is all there is without one")
    check(EpisodeRule.line("S1 E12", is: (1, 12)) && !EpisodeRule.line("S1 E12", is: (1, 1)) && EpisodeRule.line("S1 E2 · Pilot", is: (1, 2)), "a start's line is the whole of its number")
    check(EpisodeRule.number("tt1:2:15").map { $0 == (2, 15) } == true && EpisodeRule.number("tt1") == nil, "S2 E15 out of its id")
}
// The prepare: none from the release until the start has ended.
do {
    func may(out: Bool, failed: Bool = false, unheard: Bool = false, clear: Bool = false) -> Bool { PrepareRule.mayLeave(out: out, failed: failed, unheard: unheard, clearSince: clear) }
    check(may(out: false), "nothing thrown: a card under his finger is readied")
    check(!may(out: true), "a throw is out: none leaves")
    check(may(out: true, failed: true), "the start has failed by the Mac's word: the next stream is readied")
    check(may(out: false, failed: false), "it has landed or was called off: the next may go")
    check(!may(out: true, failed: true, unheard: true), "the phone gave up without the Mac's word: the start may be running")
    check(!may(out: false, unheard: true), "and still when the page has put the failed start away")
    check(may(out: false, unheard: true, clear: true), "a reading since says nothing is starting: the next may go")
}
// A thrown row turns into the film's card early in the flight, whatever the flight is.
for d in [ThrowRules.flightMin, 0.25, 0.35, ThrowRules.flightMax] {
    let t = ThrowRules.turnTime(flight: d)
    check(t <= d * 0.5 && t >= 0.06, "a \(d) s flight: the row is the card by half way (\(t) s)")
}
// A throw that failed with "Try again" on the lip: the page says nothing to do beside it.
check(FailWords.page(unreached: false, tailscaleMissing: false) == nil && FailWords.page(unreached: true, tailscaleMissing: false) == nil && FailWords.page(unreached: false, tailscaleMissing: true) == nil,
      "one failure, one instruction: the lip's")
check(FailWords.unreached(missing: true, saidAt: nil, heardAt: 50) && FailWords.unreached(missing: false, saidAt: 60, heardAt: 50), "a press refused by a TV that is gone, or said to be a moment ago: the same words as before")
check(!FailWords.unreached(missing: false, saidAt: nil, heardAt: 50) && !FailWords.unreached(missing: false, saidAt: 40, heardAt: 50), "a TV heard from since, or never missed: it refused, and that is what is said")
if let w = FailWords.page(unreached: true, tailscaleMissing: true) { check(!["flick", "again", "check", "try"].contains { w.lowercased().contains($0) }, "the page's one word beside it is a fact, not another thing to do (\(w))") } else { check(false, "Tailscale missing is said") }
// A thrown row is the card from its first frame, in the card's own shape: taller than the row was, at least half its size, never over it.
for (row, card) in [(CGSize(width: 387, height: 60), CGSize(width: 169, height: 254)), (CGSize(width: 340, height: 60), CGSize(width: 187, height: 280)), (CGSize(width: 600, height: 60), CGSize(width: 260, height: 390)),
                    (CGSize(width: 340, height: 60), CGSize(width: 180, height: 101)), (CGSize(width: 340, height: 60), .zero)] {
    let k = ThrowRules.cardFrom(row: row, card: card)
    check(k >= 0.5 && k <= 1 && (card.height == 0 || k == 1 || card.height * k >= row.height * 1.6 - 0.01), "a \(Int(row.width)) pt row leaves as a card \(k) of its size")
}
// A key's line (12-25): the first press after hours in a pocket goes on a dead connection, fails at once, and was said lost.
do {
    func again(_ code: Int?, tries: Int = 1, repeating: Bool = false, waited: Double = 0.05) -> Bool { KeyRule.again(code, tries: tries, repeating: repeating, waited: waited) }
    check(again(URLError.networkConnectionLost.rawValue), "a key whose line was lost at once goes once more")
    check(again(URLError.cannotConnectToHost.rawValue) && again(URLError.notConnectedToInternet.rawValue) && again(URLError.secureConnectionFailed.rawValue), "and one that never left")
    check(!again(URLError.networkConnectionLost.rawValue, tries: 2), "once only")
    check(!again(URLError.timedOut.rawValue), "never after waiting out its ten seconds")
    check(!again(URLError.networkConnectionLost.rawValue, waited: 2.5), "nor seconds after the press")
    check(!again(URLError.networkConnectionLost.rawValue, repeating: true), "nor a held key's repeats")
    check(!again(nil) && !again(URLError.cancelled.rawValue) && !again(URLError.badURL.rawValue), "nor for anything else")
    func took(_ status: Int?, _ body: String?) -> Bool { KeyRule.took(status: status, body: body.map { Data($0.utf8) }) }
    check(took(200, #"{"ok":true}"#) && took(200, #"{"ok":true,"dup":true}"#), "played, or played already under that number: taken")
    check(!took(200, #"{"ok":false,"late":true}"#), "too late for its place in the order: not taken, and said")
    check(took(200, "") && took(200, nil) && took(200, #"{"ok":true,"r":"x"}"#), "a plain 200 is a yes")
    check(!took(502, #"{"error":"The TV did not answer"}"#) && !took(nil, nil), "anything but a 200 is not")
}
// The key's carry itself (KeyLine.carry, the loop TVModel.key and .post run), against a stand-in line and a stand-in Mac
// that plays each number once, as the bridge does.
do {
    final class Mac { var played: [Int] = [], seen = Set<Int>(); func take(_ n: Int) -> String { if seen.insert(n).inserted { played.append(n); return #"{"ok":true}"# }; return #"{"ok":true,"dup":true}"# } }
    // `lines`: what each send in turn meets. dead: fails at once, the Mac never had it. cut: the Mac had it, the answer was lost.
    // slow: ten seconds and no answer. fine: answered. late: answered as too late.
    func carry(_ lines: [String], repeating: Bool = false, mac: Mac = Mac(), number: Int = 7) async -> (KeyLine.Outcome, Mac, Double) {
        var now = 0.0, at = 0, paused = 0.0
        let o = await KeyLine.carry(repeating: repeating, clock: { now }, pause: { now += $0; paused += $0 }) {
            let l = at < lines.count ? lines[at] : "dead"; at += 1
            switch l {
            case "dead": now += 0.02; return .failed(code: URLError.networkConnectionLost.rawValue)
            case "cut": now += 0.05; _ = mac.take(number); return .failed(code: URLError.networkConnectionLost.rawValue)
            case "slow": now += repeating ? 3 : 10; return .failed(code: URLError.timedOut.rawValue)
            case "late": now += 0.4; return .answered(status: 200, body: Data(#"{"ok":false,"late":true}"#.utf8))
            case "down": now += 0.1; return .answered(status: 502, body: Data(#"{"error":"The TV did not answer"}"#.utf8))
            default: now += 0.1; return .answered(status: 200, body: Data(mac.take(number).utf8))
            }
        }
        return (o, mac, paused)
    }
    var (o, mac, paused) = await carry(["dead", "fine"])
    check(o.took && o.sends == 2 && mac.played == [7] && paused == KeyRule.pause, "the first line dead at once, the second fine: one key played, 0.3 s on")
    (o, mac, _) = await carry(["cut", "fine"])
    check(o.took && o.sends == 2 && mac.played == [7], "the Mac had it and the answer was lost: sent again, still played once")
    (o, mac, _) = await carry(["fine"])
    check(o.took && o.sends == 1 && mac.played == [7], "a good line: one send")
    (o, mac, _) = await carry(["slow", "fine"])
    check(!o.took && o.unanswered && o.sends == 1 && mac.played.isEmpty, "ten seconds and no answer: never a second key")
    (o, mac, _) = await carry(["dead", "slow", "fine"])
    check(!o.took && o.unanswered && o.sends == 2, "dead, then slow: no third")
    (o, mac, _) = await carry(["dead", "dead", "fine"])
    check(!o.took && !o.unanswered && o.unheard && o.sends == 2 && mac.played.isEmpty, "dead twice: given up, said, never a third")
    (o, mac, _) = await carry(["dead", "fine"], repeating: true)
    check(!o.took && o.sends == 1 && mac.played.isEmpty, "a held key's repeat on a dead line: never sent again")
    (o, mac, _) = await carry(["slow", "fine"], repeating: true)
    check(!o.took && o.sends == 1, "nor after its three seconds")
    (o, mac, _) = await carry(["late"])
    check(!o.took && o.late && o.sends == 1 && !o.unheard, "too late by the Mac's word: not taken, and known as late")
    (o, mac, _) = await carry(["down"])
    check(!o.took && !o.late && o.status == 502 && o.sends == 1, "the TV down: not taken, not sent again, not called late")
    (o, mac, _) = await carry(["dead", "late"])
    check(!o.took && o.late && o.sends == 2, "the second send answered as late: late")
    // Two keys, each on a dead first line, as a quick double press after a pocket: both played, once each, in order.
    let both = Mac()
    _ = await carry(["dead", "fine"], mac: both, number: 1); _ = await carry(["cut", "fine"], mac: both, number: 2)
    check(both.played == [1, 2], "two presses on a dead line: each played once")
}
// The late note: once for a stretch of bad line.
do {
    var n = LateNotes()
    check(n.say(at: 100), "the first late key is said")
    check(!n.say(at: 100.4) && !n.say(at: 103) && !n.say(at: 112.9), "the ones after it, each within ten seconds of the last, are not")
    check(n.say(at: 123.5), "quiet for over ten seconds, then late again: a new stretch, said")
    check(!n.say(at: 124), "and once again only")
    var m = LateNotes(); _ = m.say(at: 5)
    check(!m.say(at: 15), "ten seconds exactly is still the stretch")
}
// An edit or typed words that didn't go through: no answer is not a no.
do {
    check(LostWords.end(status: nil) == .unknown && LostWords.end(status: 502) == .refused && LostWords.end(status: 409) == .refused, "no answer: unknown; any answer but yes: refused")
    check(LostWords.words(.refused, mint: true) == "Mint didn’t get that" && LostWords.words(.refused, mint: false) == "The TV didn’t get that", "a no is said as a no")
    check(LostWords.words(.unknown, mint: true) == "That may not have reached Mint" && LostWords.words(.unknown, mint: false) == "That may not have reached the TV", "unknown is said as unknown")
    check(![true, false].contains { LostWords.words(.unknown, mint: $0).contains("didn’t") }, "never \"didn’t\" over something that may have got there")
}
// A start called off: the card is not moved to be moved back, and the chip does not go early.
do {
    check(CallOff.card(resting: true, gone: false) == .stays && CallOff.card(resting: false, gone: false) == .stays, "called off with the card resting or still in the hand: it stays where it is")
    check(CallOff.card(resting: false, gone: true) == .comesBack && CallOff.card(resting: true, gone: true) == .stays, "only a card that is gone comes back")
    check(![nil, "", "got", "reaching", "waking", "awake", "opening"].contains { CallOff.mayHaveStarted(phase: $0) }, "before the link has gone nothing can come up")
    check(["sent", "player", "retry", "again", "covered", "playing", "passed"].allSatisfy { CallOff.mayHaveStarted(phase: $0) }, "from the link on it may, and the chip says so")
    check(CallOff.word != "Flick up to play" && !CallOff.word.isEmpty, "then the chip does not say nothing has left")
}
// What a reading in hand may still say.
do {
    check(ReachRule.holdsBlip(sinceOnline: 1) && ReachRule.holdsBlip(sinceOnline: 12), "the TV quiet for a reading or two after being heard: held off")
    check(!ReachRule.holdsBlip(sinceOnline: 9 * 3600) && !ReachRule.holdsBlip(sinceOnline: 30), "back after hours to a TV that does not answer: said at once")
    check(!ReachRule.readsAsKept(sinceHeard: 5) && !ReachRule.readsAsKept(sinceHeard: 599), "a glance away: the reading still stands")
    check(ReachRule.readsAsKept(sinceHeard: 600) && ReachRule.readsAsKept(sinceHeard: 9 * 3600), "back after hours: the reading is only the one kept from last time")
}
// The apps stay on the phone while the TV is away.
do {
    func read(_ s: String) -> TVStatus { TVStatus.read(Data(s.utf8))! }
    let on = read(#"{"online":true,"apps":[{"pkg":"a.b","name":"A","hasIcon":false}]}"#)
    var off = read(#"{"online":false}"#); off.keepApps(of: on)
    check(off.apps == on.apps && !off.online, "out of reach: the apps last heard of stay")
    var empty = read(#"{"online":true}"#); empty.keepApps(of: on)
    check(empty.apps == nil, "a TV that answers has the last word on its apps")
}
// What he has watched (WatchedRecord): only what was seen or said, never what a throw passed over.
do {
    let k = WatchedRecord.key
    func ticks(_ r: WatchedRecord, _ season: Int = 2) -> [Int] { (1...16).filter { r.seen(season, $0) } }
    var r = WatchedRecord()
    r.list(k(2, 9), progress: 0.34)
    check(ticks(r) == Array(1...8) && r.seen(1, 16) && !r.seen(0, 1), "Continue watching at S2 E9: all before it, no special")
    r.go(to: k(2, 11), jumped: true)
    check(ticks(r) == Array(1...8), "E11 thrown over E9 a third in: neither E9 nor E10")
    r.list(k(2, 9), progress: 0.34); r.list(k(2, 11), progress: 0.02)
    check(ticks(r) == Array(1...8), "Continue watching repeating the old place, then saying the throw: no news")
    r.go(to: k(2, 9), jumped: true); r.go(to: k(2, 11), jumped: true)
    check(ticks(r) == Array(1...8), "a late reading of the episode before the throw: nothing")
    r.finish(k(2, 11)); r.go(to: k(2, 12), jumped: true)
    check(ticks(r) == Array(1...8) + [11], "E11 to its end, then E12 by itself: E11")
    r.list(k(2, 14), progress: 0.1)
    check(ticks(r) == Array(1...8) + [11, 12, 13], "gone on at the TV to E14 with the phone away: up to there")
    r.go(to: k(2, 9), jumped: true); r.finish(k(2, 9)); r.go(to: k(2, 10), jumped: true)
    check(ticks(r) == Array(1...9) + [11, 12, 13], "back to E9 and through it: E9 too, and no later tick lost")
    r.go(to: k(2, 11), jumped: false)
    check(ticks(r) == Array(1...13), "through E10 with the phone away")
    var n = WatchedRecord()
    n.go(to: k(2, 11), jumped: true)
    check(ticks(n).isEmpty && ticks(n, 1).isEmpty, "a show never seen here, thrown at S2 E11: nothing before it")
    var e = WatchedRecord()
    e.list(k(1, 3), progress: 0.95)
    check(ticks(e, 1) == [1, 2, 3], "all but done counts")
    let back = try? JSONDecoder().decode(WatchedRecord.self, from: JSONEncoder().encode(r))
    check(back == r, "kept and read back the same")
}
// The two ways a tick could be wrong or missing, as he lives them.
do {
    let k = WatchedRecord.key
    func ticks(_ r: WatchedRecord) -> [Int] { (1...16).filter { r.seen(2, $0) } }
    var away = WatchedRecord()
    away.list(k(2, 9), progress: 0.34); away.list(k(2, 12), progress: 0.12)
    check(ticks(away) == Array(1...11), "three episodes watched at the TV with the phone away: E9 to E11 ticked, E12 not")
    var next = WatchedRecord()
    next.list(k(2, 9), progress: 0.34); next.go(to: k(2, 9), jumped: true)
    next.go(to: k(2, 10), jumped: true); next.list(k(2, 9), progress: 0.4); next.list(k(2, 10), progress: 0.01)
    check(ticks(next) == Array(1...8), "Next episode pressed ten minutes into one: not ticked")
}
// The TV off, or gone, and he throws or presses all the same (OutRule).
do {
    typealias R = OutRule
    var said: Double?, t = 0.0
    while t < 12 { if said == nil, R.start(elapsed: t, known: true, heard: false) == .out { said = t }; t += 0.1 }
    check((said ?? 99) < 2, "a throw at a TV known to be out: said within 2 s of his letting go")
    check(R.start(elapsed: 1.9, known: false, heard: false) == .reaching, "not known: \"Reaching the TV…\" within 2 s")
    check(R.start(elapsed: 7.9, known: false, heard: false) == .reaching && R.start(elapsed: 8, known: false, heard: false) == .out, "not known: 8 s of silence is a failure")
    check([0, 1.5, 9, 60].allSatisfy { R.start(elapsed: $0, known: true, heard: true) == .wait && R.start(elapsed: $0, known: false, heard: true) == .wait }, "heard from: the start is the TV's own")
    // A press, walked in twentieths of a second as the app does it: readings asked one after the other, each `takes` long, one
    // already on its way at the press. When it is said, if ever; nil: the TV was heard from first.
    func told(takes: Double, inFlight: Double, comes: String) -> Double? {
        var t = 0.0, quietFrom = 0.0, against = false, asked = -inFlight
        while t < 30 {
            if t >= asked + takes, comes != "nothing" {
                if comes == "online" { if asked > 0 { return nil }; quietFrom = t } else if asked > 0 { against = true }
                asked = max(t, 0.3)
            }
            if R.pressLost(since: t, quiet: t - quietFrom, against: against) { return t }
            t += 0.05
        }
        return nil
    }
    for takes in [0.05, 0.4, 1.3, 2.5, 3.3, 3.6] {
        for part in stride(from: 0.0, through: 1, by: 0.1) {
            check(told(takes: takes, inFlight: takes * part, comes: "online") == nil, "a well TV whose readings take \(takes) s is never said not to answer (\(part))")
        }
    }
    for comes in ["failed", "off"] {
        let s = told(takes: 0.1, inFlight: 0, comes: comes) ?? 99
        check(s >= R.press - 0.01 && s < 2, "a reading since the press that \(comes == "off" ? "says the TV is off" : "failed"): said within 2 s")
    }
    let hush = told(takes: 99, inFlight: 0.5, comes: "nothing") ?? 99
    check(hush >= 4 && hush < 4.2, "no word of any kind: said at 4 s, not before")
    check(!R.pressLost(since: 1, quiet: 1, against: true), "never inside the first second and a half")
    check(!R.doubted(missed: false, offline: false, asking: nil) && !R.doubted(missed: false, offline: false, asking: 0.6), "a TV that answers is not in doubt")
    check(R.doubted(missed: true, offline: false, asking: nil) && R.doubted(missed: false, offline: true, asking: nil) && R.doubted(missed: false, offline: false, asking: 2), "a missed reading, an offline one or one not back: in doubt")
}
// The next episode's source: the one playing (SourceRule).
do {
    typealias S = SourceRule.Source
    let now = S(addon: "A", quality: "1080p", hdr: "", file: "Sample.Show.S02E12.1080p.WEB-DL.x264-GRP.mkv")
    let same = S(addon: "A", quality: "1080p", hdr: "", file: "Sample.Show.S02E13.1080p.WEB-DL.x264-GRP.mkv")
    let other = S(addon: "A", quality: "1080p", hdr: "", file: "Sample.Show.S02E13.1080p.BluRay.x265-ZZZ.mkv")
    let big = S(addon: "A", quality: "4K", hdr: "HDR", file: "Sample.Show.S02E13.2160p.WEB-DL.HDR-GRP.mkv")
    let elsewhere = S(addon: "B", quality: "1080p", hdr: "", file: same.file)
    check(SourceRule.pick(now, from: [big, other, elsewhere, same]) == 3, "the same release from the same add-on first")
    check(SourceRule.pick(now, from: [big, other, elsewhere]) == 2, "then the same release from another")
    check(SourceRule.pick(now, from: [big, other]) == 1, "then the same add-on at the same size")
    check(SourceRule.pick(now, from: [big]) == nil && SourceRule.pick(now, from: []) == nil, "else none: the best is taken")
    check(SourceRule.pick(now, from: [other, other]) == 0, "the first of equals")
    check(SourceRule.pick(S(file: "no size in it"), from: [S(file: "nor here"), big]) == nil, "a file that names no release is like no other")
}
// How long is left (LeftRule): never seconds.
do {
    typealias L = LeftRule
    check(L.words(left: 2460, past: 0) == "41 min left" && L.words(left: 61, past: 0) == "2 min left", "minutes, rounded up as the cards'")
    check([60, 59, 12, 1, 0.4].allSatisfy { L.words(left: $0, past: 0) == "1 min left" }, "the last minute stays the last minute")
    check(L.words(left: 0, past: 6) == "1 min left" && L.words(left: 0, past: 20) == nil, "ended: it stands until the next line, and not for ever")
    check(stride(from: 0.0, through: 7200, by: 0.5).allSatisfy { !(L.words(left: $0, past: 0) ?? "").contains(":") }, "no clock at any moment")
}
// An episode's end, the next about to come on by itself (EndRule): not a pause.
do {
    let e = EndRule.between
    check(e(true, false, 2_700_000, 2_700_000) && e(true, false, 2_699_000, 2_700_000), "stopped at its end: its keys stand")
    check(!e(true, false, 2_690_000, 2_700_000), "paused ten seconds from the end: a pause")
    check(!e(true, true, 2_700_000, 2_700_000) && !e(false, false, 6_000_000, 6_000_000) && !e(true, false, 0, 0), "playing, a film, or no length known: as the TV says")
}
// The TV's own screen (ScreenRule): never fetched under the cover of a TV that is out, and there when it comes back.
do {
    let runs = ScreenRule.runs, waits = ScreenRule.waits
    check(runs(true, false, false, false), "a well TV on its home screen: live")
    check(!runs(true, false, true, false) && !runs(true, true, false, false), "the TV out, or a film's poster up: not fetched")
    check(runs(true, false, true, true) && runs(true, true, true, true), "the TV back and its reading waiting: started before the page turns")
    check([true, false].allSatisfy { a in [true, false].allSatisfy { b in [true, false].allSatisfy { c in !runs(false, a, b, c) } } }, "the picture hidden by him: never")
    check(waits(true, false, true, true, false), "back on the home screen it left: waits for the first picture")
    check(!waits(true, false, true, true, true), "that picture in hand: lands")
    check(!waits(true, false, true, false, false), "a well TV, home to home: nothing waits")
    check(waits(true, false, false, false, false), "a film to the home screen: waits, as before")
    check(!waits(false, false, true, true, false) && !waits(true, true, true, true, false), "back on a film, or asleep: no screen to wait for")
    // How long, and what for.
    let seen = ScreenRule.seen, most = ScreenRule.hold(opening: false, back: true)
    check(most == 1.2 && ScreenRule.hold(opening: true, back: true) == 1.2 && ScreenRule.hold(opening: true, back: false) == 0.6, "1.2 s at most, 0.6 s on opening unless the TV is back with it")
    check(seen(true, 0, most) == .present && seen(true, 9, most) == .present, "the live screen in hand: at once, no waiting out the time")
    check([0, 0.6, 1.19].allSatisfy { seen(false, $0, most) == .wait } && seen(false, 1.2, most) == .kept, "none by then: the kept picture, never a longer wait")
    check(ScreenRule.look(out: true) <= 0.2 && ScreenRule.look(out: false) == 1, "out of reach it is looked for more often than a TV that is there")
}
// The page goes along with the TV once his hand is off it, never under it.
for open in [false, true] { for held in [false, true] { for moving in [false, true] {
    check(FollowRule.may(listOpen: open, held: held, moving: moving) == !(open || held || moving), "follow: list \(open), card \(held), moving \(moving)")
} } }
for (x, y, want) in [(0.0, 80.0, LipPull.callOff), (10, 40, .callOff), (0, 37, .callOff), (0, 36, .nothing), (6, 14, .press), (17, 17, .press), (-12, -8, .press), (0, -80, .nothing), (90, 40, .nothing), (60, 0, .nothing)] {
    check(LipPull.of(CGSize(width: x, height: y)) == want, "a finger on the lip, \(x) across and \(y) down: \(want)")
}
print("\(passed) checks passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
