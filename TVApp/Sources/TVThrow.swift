import Foundation
import CoreGraphics

// The throw's own arithmetic, with nothing of the screen in it (no SwiftUI, no UIKit), so it can be run on its own:
// ci/throw-tests/main.swift compiles this file alone and checks the flight over 400 to 4,000 pt/s and the finger's
// speed as the sampler reads it (warden, 12-23). The hand (TVHand.swift) draws what this works out.

enum ThrowRules {
    // An upward release at least this fast throws from anywhere (mostly up: sideways or down never throws by speed).
    static let throwSpeed: CGFloat = 500
    // How far ahead a release is projected, in seconds of its own speed, for where it would have gone: a flick let go
    // moving up just short of the line passes it (CI 7c991a4: released 13 pt short at 638 pt/s, and put back).
    static let projection: CGFloat = 0.2
    // Above the commit line, a release moving down faster than this is put back.
    static let downCancel: CGFloat = 200
    // Out of the lip, a release must be moving up at least this fast to throw: a card lifted by a resting finger and
    // carried up slowly is a page's scroll that met the lift, and a scroll must never send a film (gate on 02d0d86: a
    // 0.25 s rest then a slow scroll sent at 127 pt/s). In the lip, any release throws.
    static let leastThrow: CGFloat = 350
    static let farShare: CGFloat = 0.6
    // The commit line: this share of the screen's height above the card's rest, but never more than this share of the
    // way to the lip, so a card resting low on the page can still reach it (the line sat at or above the lip for them).
    // 0.24: at 0.3 the line sat 250 pt over a card resting low open upright, and a carry 13 pt short was put back (gate on
    // b9269a7).
    static let commitShare: CGFloat = 0.24
    static let commitReach: CGFloat = 0.55
    // The flight: at least this fast (a card let go still, over the line, still leaves briskly), and between these long,
    // the distance to the top edge over his speed between (round 30: was a fixed 0.22 s at most into the lip). From the release
    // to the card taken away: the last frame of it is `lastFrame`.
    static let floorSpeed: CGFloat = 1100
    static let flightMin: Double = 0.16
    static let flightMax: Double = 0.45
    // How far off straight up it may lean (tan 35 degrees), and how far it may turn on the way.
    static let maxLean: CGFloat = 0.7
    static let maxSpin: Double = 14
    // The size at the lip, against 1 at rest.
    static let lipScale: CGFloat = 0.7
    // What a thrown card shrinks to as it lands: the lip's own picture.
    static let lipPicture = CGSize(width: 64, height: 40)
    static let maxTilt: Double = 6
    // How long a thrown row takes to turn into the film's card: over before the flight is half gone, so what goes up the
    // screen and off its top is the card.
    // The size a thrown row is the card at in its first frame, of the card's own: taller than the row it was, never under half.
    static func cardFrom(row: CGSize, card: CGSize) -> CGFloat { card.height > 1 ? min(1, max(0.5, row.height * 1.6 / card.height)) : 1 }
    static func turnTime(flight: Double) -> Double { min(0.16, max(0.06, flight * 0.45)) }
}

// A flight as worked out for one release: where the card ends (its offset), how long it takes, its lean and turn, how far
// it goes, the speed he let go at, and where it left from.
// `off`: the moment its bottom edge passes the top of the screen, which is when it has left the phone and what the TV is
// told; the card flies on a little beyond it (`dur`), so it is still moving as it goes. `bottom`: that edge at the end.
struct ThrowFlight: Equatable { let to: CGSize; let dur: Double; let lean: CGFloat; let spin: Double; let dist: CGFloat; let speed: CGFloat; let center: CGPoint; let off: Double; let bottom: CGFloat }

extension ThrowRules {
    // The flight a release at `v` makes from where the card is (`center`, in the window; `offset` from its rest; `card`
    // its size at rest, drawn at `scale` and `tilt`), until the whole card is past the top of the display. Worked out without
    // starting it: the send that leaves in the release tells the TV when the card is gone (FlickReceipt: `flight`), and the
    // hand then flies exactly this (Carry.fly).
    // `top` is the display's own edge, 0 in the window, in every posture. It was the top of the app's root view, which open
    // upright sits under an 82 pt bar: every upright throw stopped with its last 40 pt showing beside the clock, hung there
    // and vanished (gate A on r34). A parameter only so a test can fly it to that edge again.
    static func flight(v: CGSize, center: CGPoint, offset: CGSize, card: CGSize, scale: CGFloat, tilt: Double, top: CGFloat = 0) -> ThrowFlight {
        let sp = sqrt(v.width * v.width + v.height * v.height)
        // His line: straight up when let go nearly still or not going up, else his own lean, at most 35 degrees.
        var lean: CGFloat = 0
        if sp >= 120, v.height < -60 { lean = max(-maxLean, min(maxLean, v.width / -v.height)) }
        let spin = max(-maxSpin, min(maxSpin, tilt + Double(v.width) / 1500 * maxSpin))
        // Until the whole card, turned and at the size it has by then, is past the display's top edge, and its margin more.
        let way = center.y - top + halfHeight(card, scale: scale * endScale, tilt: spin)
        let rise = max(40, way + clear(sp, way: way))
        let to = CGSize(width: offset.width + lean * rise, height: offset.height - rise)
        let dist = rise * sqrt(1 + lean * lean)
        // Timed as if it ended just past the edge (`timedBy`): the way beyond that is flown within the same time, never added to it.
        let timed = max(40, way + timedBy) * sqrt(1 + lean * lean)
        let speed = max(sp, floorSpeed)
        // The curve opens at 1.3 times its average speed: started at his speed, it takes 1.3 x distance / speed.
        let dur = min(flightMax, max(flightMin, Double(1.3 * timed / speed))) - lastFrame
        // Its bottom edge along the way (it shrinks and turns on the same curve it rises on), against the display's edge.
        func bottom(_ k: Double) -> CGFloat {
            center.y - rise * k + halfHeight(card, scale: scale * (1 - (1 - endScale) * k), tilt: tilt + (spin - tilt) * k)
        }
        var a = 0.0, b = 1.0
        for _ in 0..<30 { let m = (a + b) / 2; if bottom(along(m)) > 0 { a = m } else { b = m } }
        return ThrowFlight(to: to, dur: dur, lean: lean, spin: spin, dist: dist, speed: sp, center: center, off: b * dur, bottom: bottom(1))
    }
    // How far past the edge the card's bottom ends: far enough that it is over the edge 50 ms before the flight is. At 16 it went
    // over in the flight's last 34 ms, and a frame held there (the simulator's run to 76 ms) stood with 6 to 17 pt of the card at
    // the top, which then vanished instead of leaving (warden on r37: flick-upright 34.468, flick-covered-upright 35.763).
    // Farther for a hard throw or a long way, which cover more in the same two frames.
    static let clearBy: CGFloat = 60
    static func clear(_ speed: CGFloat, way: CGFloat) -> CGFloat { max(clearBy, speed * 0.03, way * 0.08) }
    static let timedBy: CGFloat = 16
    // The flight's own last frame, on the screen before the card is taken away (Carry.fly): out of the flight's time, not after it.
    static let lastFrame = 1.0 / 60
    // The size it ends at, against its size as he let go.
    static let endScale: CGFloat = 0.9
    // Half the height of a card as it stands, turned.
    static func halfHeight(_ card: CGSize, scale: CGFloat, tilt: Double) -> CGFloat {
        let r = abs(tilt) * .pi / 180
        return (card.height * cos(r) + card.width * sin(r)) * scale / 2
    }
    // The flight's curve, as Carry.fly draws it (SwiftUI's timingCurve of the same four numbers): how far along it is at a
    // share of its time.
    static let curve = (x1: 0.25, y1: 0.325, x2: 0.7, y2: 0.88)
    static func along(_ time: Double) -> Double {
        func at(_ t: Double, _ p: Double, _ q: Double) -> Double { 3 * (1 - t) * (1 - t) * t * p + 3 * (1 - t) * t * t * q + t * t * t }
        var a = 0.0, b = 1.0
        for _ in 0..<30 { let m = (a + b) / 2; if at(m, curve.x1, curve.x2) < time { a = m } else { b = m } }
        return at((a + b) / 2, curve.y1, curve.y2)
    }
    // The build's fast-throw films only ("-throwSpeed 2400", under a pose; never on his phone): the simulator's finger
    // lets go at 200 to 400 pt/s whatever path it is given, so the fast flight went unseen in three postures of four
    // (gates on r32). An upward release is given this speed along its own line; anything else is left as it was.
    static let forcedSpeed: CGFloat = UserDefaults.standard.string(forKey: "pose") != nil ? CGFloat(UserDefaults.standard.double(forKey: "throwSpeed")) : 0
    static func forced(_ v: CGSize, to speed: CGFloat) -> CGSize {
        guard speed > 0, v.height < -20 else { return v }
        let sp = sqrt(v.width * v.width + v.height * v.height)
        return CGSize(width: v.width / sp * speed, height: v.height / sp * speed)
    }
}

// A card in a velocity sampler's terms: the speed of the last ~70 ms of a finger's travel, for a recogniser that has no
// velocity of its own (the long press that lifts a poster).
struct VelocityTrack {
    private var samples: [(t: Double, p: CGPoint)] = []
    mutating func add(_ p: CGPoint, at t: Double) {
        samples.append((t, p))
        samples.removeAll { t - $0.t > 0.12 }
    }
    var velocity: CGSize {
        guard let last = samples.last, let first = samples.first(where: { last.t - $0.t <= 0.08 }), last.t - first.t > 0.008 else { return .zero }
        let dt = CGFloat(last.t - first.t)
        return CGSize(width: (last.p.x - first.p.x) / dt, height: (last.p.y - first.p.y) / dt)
    }
    mutating func reset() { samples.removeAll() }
}
