import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if os(iOS)
import CoreHaptics
#endif

// The pebble (Richard, 2026-11-20: "i want to be in control of my flick i am flicking the content with my finger thats how it
// should be", "like im flicking a pebble to the tv"). Whatever he picks up is a card under his finger, point for point, from
// the moment it is in his hand; let go moving up fast enough, or above the commit line, it leaves with his own speed and
// direction through the lip at the top of the screen, which is the TV. Let go any other way, it springs home carrying his
// release speed and nothing is sent. Nothing moves the card but his finger, the spring home and the flight after his release.

// Every haptic, decision and flight of the hand, timed, for the build's films (never on his phone: only under a pose or
// -handLog YES). Written to Caches/hand-log.txt, which CI collects beside each film.
// Something done as the next frame begins, once what is drawn in this one is on the screen.
@MainActor final class NextFrame: NSObject {
    private var work: (() -> Void)?
    private init(_ work: @escaping () -> Void) { self.work = work }
    static func then(_ work: @escaping () -> Void) {
        #if os(iOS)
        // The link holds its target until it is stopped, below.
        CADisplayLink(target: NextFrame(work), selector: #selector(tick(_:))).add(to: .main, forMode: .common)
        #else
        DispatchQueue.main.async(execute: work)
        #endif
    }
    #if os(iOS)
    @objc private func tick(_ l: CADisplayLink) { l.invalidate(); let w = work; work = nil; w?() }
    #endif
}

@MainActor enum HandLog {
    static let on = UserDefaults.standard.string(forKey: "pose") != nil || UserDefaults.standard.bool(forKey: "handLog")
    private static let start = Date()
    private static var lines: [String] = []
    private static var pending = false
    private static var file: URL? { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("hand-log.txt") }
    static func note(_ s: String) {
        guard on else { return }
        let t = String(format: "%.3f", Date().timeIntervalSince(start))
        lines.append(t + " " + s)
        // One write at most every half second, never one per line: the log must not cost the carry a frame.
        guard !pending else { return }
        pending = true
        Task { @MainActor in try? await Task.sleep(nanoseconds: 500_000_000); pending = false; flush() }
    }
    // A haptic, with the wall clock it fired at, so the build's films can be lined up with it frame by frame (the chip's
    // and the picture's lines carry the same clock).
    static func haptic(_ s: String) {
        note(String(format: "haptic %@ at %.3f", s, Date().timeIntervalSince1970))
    }
    static func flush() {
        guard let file else { return }
        try? (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}

// The hand's own haptics (Richard, 12-22: "I want to press it and flick it to the TV with haptic feedback, and it really
// feels like I flicked that film to the TV in front of me, like I threw it onto it"):
// - pick-up: a soft tick when a held poster comes into his hand (a page's card is under his finger from the touch and has
//   none, so a touch or a short drag that springs back is felt as nothing);
// - over the commit line and back: a rigid tick, a lighter one;
// - the release: a sharp tap scaled by his speed, then a short rumble that fades out with the flight (Core Haptics);
// - the landing: two taps when the TV shows what he threw (TVModel.feelLanding), never for a throw that failed;
// - a failure: the system's error, with its plain words on the lip.
// Each is in the hand log with the wall clock it fired at (HandLog.haptic).
@MainActor enum HandFeel {
    #if canImport(UIKit)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let note = UINotificationFeedbackGenerator()
    #endif
    #if os(iOS)
    private static var engine: CHHapticEngine?
    private static var running = false
    // Started when a page that throws opens and again at each touch, so the release's pattern plays in its own frame; it
    // stops by itself when idle (auto shutdown), costing nothing while nothing is thrown.
    // The throw is felt through the engine's pattern (a tap and one continuous rumble that fades with the flight): it is
    // handed to the engine once and keeps its own time, where a train of generator taps is timed from the main thread
    // inside the very frames the flight is drawn in (warden, 12-23: the pattern is the default again). The generators'
    // taps are what is played when the engine will not start, and with "-throwTaps YES", so the two can be felt side by
    // side on his phone. Apple's pages say nothing either way about whether a pattern follows Settings > Sounds &
    // Haptics > System Haptics; his phone settles that (one throw of each with the switch off), and if the pattern does
    // ignore it the answer is a switch of our own, not a weaker throw.
    static let usesEngine = !UserDefaults.standard.bool(forKey: "throwTaps")
    private static func readyEngine() {
        guard usesEngine, CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        if engine == nil {
            guard let e = try? CHHapticEngine() else { return }
            e.playsHapticsOnly = true
            e.isAutoShutdownEnabled = true
            e.stoppedHandler = { _ in Task { @MainActor in HandFeel.running = false } }
            e.resetHandler = { Task { @MainActor in HandFeel.running = false; HandFeel.readyEngine() } }
            engine = e
        }
        guard !running, let e = engine else { return }
        e.start { err in Task { @MainActor in HandFeel.running = err == nil } }
    }
    private static func play(_ events: [CHHapticEvent], _ curves: [CHHapticParameterCurve] = []) -> Bool {
        guard running, let e = engine, let p = try? CHHapticPattern(events: events, parameterCurves: curves), let player = try? e.makePlayer(with: p) else { return false }
        return (try? player.start(atTime: CHHapticTimeImmediate)) != nil
    }
    private static func tap(_ t: TimeInterval, _ i: Float, _ s: Float) -> CHHapticEvent {
        CHHapticEvent(eventType: .hapticTransient, parameters: [.init(parameterID: .hapticIntensity, value: i), .init(parameterID: .hapticSharpness, value: s)], relativeTime: t)
    }
    #endif
    // Made and readied before the first touch: created at the first lift, they held the main thread at the pick-up
    // (gate B on r2: the launch's first page flick, 114 ms with nothing drawn right after the lift).
    static func warm() {
        #if canImport(UIKit)
        soft.prepare(); rigid.prepare(); light.prepare(); medium.prepare(); note.prepare()
        #endif
        #if os(iOS)
        readyEngine()
        #endif
    }
    // A finger on a card: the engine is woken now, well before any release.
    static func touched() {
        #if os(iOS)
        readyEngine()
        #endif
        #if canImport(UIKit)
        rigid.prepare(); soft.prepare()
        #endif
    }
    static func pickUp() {
        #if canImport(UIKit)
        soft.impactOccurred(intensity: 0.5); soft.prepare(); rigid.prepare()
        #endif
        HandLog.haptic("pickup soft 0.5")
    }
    static func over(_ up: Bool) {
        #if canImport(UIKit)
        if up { rigid.impactOccurred(intensity: 0.8); rigid.prepare() } else { light.impactOccurred(intensity: 0.5); light.prepare() }
        #endif
        HandLog.haptic("commit-\(up ? "up rigid 0.8" : "down light 0.5")")
    }
    // Let go and thrown: a sharp tap as it leaves his finger, as hard as he threw it, then a rumble that fades out over the
    // flight, so the card is felt going (the flight is `flight` seconds).
    static func release(speed: CGFloat, flight: Double) {
        let k = Float(min(1, max(0, (speed - 300) / 2700)))
        let ti = 0.55 + 0.45 * k, ts = 0.75 + 0.2 * k, ri = 0.3 + 0.35 * k
        let rumble = max(0.12, flight)
        var how = "taps"
        #if os(iOS)
        how = usesEngine ? "engine not running" : "taps asked for"
        // Made only where it can be played: made and thrown away, it was work in the flight's first turn.
        if running {
        let r = CHHapticEvent(eventType: .hapticContinuous, parameters: [.init(parameterID: .hapticIntensity, value: ri), .init(parameterID: .hapticSharpness, value: 0.3)],
                              relativeTime: 0.015, duration: rumble)
        let fade = CHHapticParameterCurve(parameterID: .hapticIntensityControl, controlPoints: [.init(relativeTime: 0, value: 1), .init(relativeTime: rumble * 0.4, value: 0.55), .init(relativeTime: rumble, value: 0)],
                                          relativeTime: 0.015)
        if play([tap(0, ti, ts), r], [fade]) { how = "pattern" }
        }
        #endif
        #if canImport(UIKit)
        if how != "pattern" {
            // The tap as it leaves his finger, as hard as he threw it; then the going, as soft impacts 40 ms apart that
            // die away over the flight.
            rigid.impactOccurred(intensity: CGFloat(ti)); rigid.prepare()
            let n = min(8, max(2, Int(rumble / 0.04)))
            Task { @MainActor in
                for i in 1...n {
                    try? await Task.sleep(nanoseconds: 40_000_000)
                    soft.impactOccurred(intensity: CGFloat(min(1, Double(ri) * 1.5 * (1 - Double(i) / Double(n + 1)))))
                }
                soft.prepare()
            }
            how = "impacts 1+\(n) (\(how))"
        }
        #endif
        HandLog.haptic(String(format: "release %@ tap %.2f/%.2f rumble %.2f over %.3fs (speed %.0f)", how, ti, ts, ri, rumble, speed))
    }
    // The TV shows what he threw: two taps, the second the firmer, like a card caught and set down.
    static func landing(_ why: String) {
        var how = "impact fallback"
        #if os(iOS)
        if play([tap(0, 0.7, 0.4), tap(0.11, 1.0, 0.65)]) { how = "pattern" }
        #endif
        #if canImport(UIKit)
        if how != "pattern" {
            medium.impactOccurred(intensity: 0.7); medium.prepare()
            Task { @MainActor in try? await Task.sleep(nanoseconds: 110_000_000); rigid.impactOccurred(intensity: 1); rigid.prepare() }
        }
        #endif
        HandLog.haptic("landing two-tap \(how) (\(why))")
    }
    // It didn't go, or didn't start: the system's error, never the landing.
    static func failed(_ why: String) {
        #if canImport(UIKit)
        note.notificationOccurred(.error); note.prepare()
        #endif
        HandLog.haptic("fail error (\(why))")
    }
}

// The lip's part in a carry, shared by the whole app: how near the card is (0 at rest, 1 at the lip), whether it is over
// the commit line, where the lip is on the screen, and the picture and colour of what last landed.
@MainActor @Observable final class Hand {
    static let shared = Hand()
    var glow: CGFloat = 0
    var committed = false
    var carrying = false
    @ObservationIgnored var lipFrame: CGRect = .zero
    @ObservationIgnored var screen: CGRect = .zero
    // What just landed: the lip takes its picture and colour for a moment.
    var landed: (title: String, art: String, tint: Color?, at: Date)?
    // A card thrown that is what the TV is already playing: nothing was sent and nothing flew; the lip, which shows what
    // is on, says so for a moment.
    var already: Date?
    func sayAlready() {
        withAnimation(.easeOut(duration: 0.18)) { already = Date() }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if let a = already, Date().timeIntervalSince(a) >= 1.7 { withAnimation(.easeOut(duration: 0.4)) { already = nil } }
        }
    }
    // The card that has come home to its place, by its id: its own copy there comes up under the one in the window's layer,
    // which goes only once that is whole. The two faded through each other, and the picture sank to half and came back
    // (gate A on r34: shelf-already-folded 27.622-27.658 s).
    private(set) var home: String?
    func putDown(_ id: String) {
        guard lifted?.id == id else { return }
        withAnimation(.easeOut(duration: 0.2)) { home = id }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 230_000_000)
            if home == id { settleHome() }
        }
    }
    // Over at once, for a finger that is already on the next one.
    func settleHome() {
        guard let id = home else { return }
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { if lifted?.id == id { lifted = nil }; home = nil }
    }
    // Whether its place is empty: in the hand or in the air, and not home yet.
    func away(_ id: String) -> Bool { lifted?.id == id && home != id }
    // A lifted item (a poster on a shelf, a row): drawn over everything at the finger by HandOverlay.
    var lifted: Lifted? { didSet { if row != lifted?.row { row = lifted?.row } } }
    // The stream row in the hand or in the air, by its key: the tick is on it and nowhere else, and the title page's card
    // stops saying how it is thrown (r33: two rows ticked, and "Flick up to play" under a row he was already carrying).
    // Kept apart from `lifted`, so what reads it is redrawn for a row and never for the page's own card.
    private(set) var row: String?
    // The card a still finger is on, swelling toward the lift (from 0.08 s, in the hand at 0.2 s): the swell is the
    // lesson that resting a finger picks it up (rework spec 1202, 5.2.1).
    var swelling: String?
    // Waits until nothing is held, in the air or on its way home: new rows set under a card take it out of his fingers, and
    // nothing is sent or said. Says whether it had to. Never longer than 20 s, should a lift ever be left without its end.
    @discardableResult func free() async -> Bool {
        guard lifted != nil || swelling != nil else { return false }
        let until = Date().addingTimeInterval(20)
        while Date() < until {
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard lifted == nil, swelling == nil else { continue }
            // And its place filled again: the card fades back into it (0.3 s).
            try? await Task.sleep(nanoseconds: 350_000_000)
            if lifted == nil, swelling == nil { break }
        }
        return true
    }
    static let swellScale: CGFloat = 1.03
    struct Lifted: Equatable {
        let id: String
        let art: String
        let wide: Bool
        let rect: CGRect
        // A page's own carry, drawn here while it's held (the title page's card): inside the navigation stack it was cut
        // off at the page's top edge, under the lip, as he lifted it toward the TV (later list 11-26).
        var carry: Carry? = nil
        // The corner of the card it was lifted from, when it isn't a shelf poster's: the title page's card is rounder, and
        // drawn here at a poster's 8 pt its corners went square the moment it lifted (designer gate on polish-1127).
        var radius: CGFloat? = nil
        // Its name, for a card with no picture (a link): drawn as the page draws it, never left out of the flight.
        var title: String = ""
        // A row lifted as itself (a stream's row on the title page): its own face, at its own size.
        var face: AnyView? = nil
        // What that row turns into as it leaves his hand: the film's card, as the page has it and as the TV catches it.
        var becomes: Becomes? = nil
        var row: String? = nil
        static func == (a: Lifted, b: Lifted) -> Bool { a.id == b.id && a.rect == b.rect && a.carry === b.carry }
    }
    struct Becomes { let art: String; let size: CGSize; let radius: CGFloat }
    let liftCarry = Carry(lifted: true)
    // The kinds of thing a hand can hold (a card, a stream's row), each built once unseen while nothing is going on, and let go:
    // the first of each took the main thread 42 to 171 ms as the finger came down or let go, nine tenths of it SwiftUI making
    // the views' types for the first time (r37's stall stacks).
    private(set) var warming: [Lifted] = []
    @ObservationIgnored private var warmed: Set<String> = []
    func warm(_ kind: String, _ l: Lifted) {
        guard !warmed.contains(kind), lifted == nil, !carrying else { return }
        warmed.insert(kind)
        warming.append(l)
        Task { @MainActor in try? await Task.sleep(nanoseconds: 400_000_000); warming.removeAll { $0.id == l.id } }
    }
    func land(title: String, art: String, tint: Color?) {
        withAnimation(.easeOut(duration: 0.18)) { landed = (title, art, tint, Date()) }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if let l = landed, Date().timeIntervalSince(l.at) >= 1.5 { withAnimation(.easeOut(duration: 0.4)) { landed = nil } }
        }
    }
}

// One card's physics: where it is against its rest, its size and tilt, and what his release means. The title page's card
// and a lifted poster both use it; neither moves except through it.
@MainActor @Observable final class Carry {
    enum Phase { case rest, held, flying, gone, returning }
    var offset: CGSize = .zero
    var scale: CGFloat = 1
    var tilt: Double = 0
    var opacity: Double = 1
    var phase = Phase.rest
    // The page's own card coming back in its place while the thrown one, drawn by the window's layer, is still flying
    // (comeHome): how far in it is, 0 to 1. Nil the rest of the time.
    var homeIn: Double?
    // How far a thrown row has turned into the film's card: 0 in his hand, 1 a moment after it has left it (RowCard).
    var turn: CGFloat = 0
    // Thrown as the film's card: from the flight's first frame that is what is drawn, and no longer the row.
    private(set) var turned = false
    // Out of its place on the page, thrown or lent to a row that is: what it wears waits till it is back (TitlePage.chip), so the
    // flight is the one thing drawn. `backAt`: when it last came back.
    private(set) var away = false
    @ObservationIgnored private(set) var backAt = Date.distantPast
    private func goAway(_ on: Bool) { if away != on { away = on; if !on { backAt = Date() } } }
    // The card a row in the hand flies as, when it isn't the size it rests at: the flight ends with that card off the top.
    @ObservationIgnored var becomes: CGSize?
    // The card's rest, in the window's space, measured where it is drawn.
    @ObservationIgnored var rest: CGRect = .zero
    @ObservationIgnored let lifted: Bool
    @ObservationIgnored private var over = false
    @ObservationIgnored private var downAt = Date()
    @ObservationIgnored private var firstMoveLogged = false
    init(lifted: Bool = false) { self.lifted = lifted }
    private static let holdID = UUID()
    func releaseHold() { ScrollHold.set(Self.holdID, moving: false) }
    var liftScale: CGFloat { lifted ? 1.04 : 1.03 }
    private var restCenter: CGPoint { CGPoint(x: rest.midX, y: rest.midY) }
    private var lipY: CGFloat { let l = Hand.shared.lipFrame; return l.height > 0 ? l.midY : 30 }
    private var screenH: CGFloat { let s = Hand.shared.screen; return s.height > 0 ? s.height : 800 }
    var commitY: CGFloat { restCenter.y - min(ThrowRules.commitShare * screenH, ThrowRules.commitReach * max(0, restCenter.y - lipY)) }
    // 0 at rest, 1 with the card's middle at the lip.
    func progress(_ dy: CGFloat) -> CGFloat {
        let span = max(1, restCenter.y - lipY)
        return min(1, max(0, -dy / span))
    }
    // The finger came down on it: in the hand at once.
    func down(from start: CGFloat = 1) {
        var t = Transaction(); t.disablesAnimations = true
        // From the size it has where it rests (swollen, or 1): never from the size the last flight left it at, which
        // drew the new card small for a frame and grew it under the finger.
        withTransaction(t) { phase = .held; offset = .zero; tilt = 0; opacity = 1; scale = start; homeIn = nil; turn = 0; turned = false; goAway(false) }
        withAnimation(.spring(response: 0.18, dampingFraction: 0.8)) { scale = liftScale }
        over = false; downAt = Date(); firstMoveLogged = false
        Hand.shared.carrying = true
        // The TV's polled status waits while a card is in the hand or in the air, as it does under a moving page: a
        // reading landing mid-flight redrew the app and held the flight 50 ms a frame open flat (gate on 339958b).
        ScrollHold.set(Self.holdID, moving: true)
        HandFeel.touched()
        // A lifted poster came into the hand by a held finger: that is the pick-up, felt now. A page's card is under his
        // finger from the touch and has no pick-up to feel: a touch, or a short slow drag that springs back, is felt as
        // nothing (round 30 brief); what it feels is the commit line and the release.
        if lifted { HandFeel.pickUp() }
        HandLog.note("down rest=\(Int(rest.midX)),\(Int(rest.midY)) commitY=\(Int(commitY)) lipY=\(Int(lipY))")
    }
    // The finger moved: the card's middle moves exactly as far, both ways. Returns whether the commit line was crossed.
    func move(_ d: CGSize, velocity v: CGSize, finger: CGPoint? = nil) {
        guard phase == .held else { return }
        let p = progress(d.height)
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            offset = d
            scale = liftScale * (1 - (1 - ThrowRules.lipScale) * p)
            tilt = max(-ThrowRules.maxTilt, min(ThrowRules.maxTilt, Double(v.width) / 2000 * ThrowRules.maxTilt))
        }
        Hand.shared.glow = p
        let now = restCenter.y + d.height < commitY
        if now != over {
            over = now
            Hand.shared.committed = now
            HandFeel.over(now)
        }
        if HandLog.on {
            if !firstMoveLogged { firstMoveLogged = true; HandLog.note(String(format: "first-move %.3f s after down", Date().timeIntervalSince(downAt))) }
            let c = CGPoint(x: restCenter.x + d.width, y: restCenter.y + d.height)
            if let f = finger { HandLog.note(String(format: "carry card=%.1f,%.1f finger=%.1f,%.1f", c.x, c.y, f.x, f.y)) }
            else { HandLog.note(String(format: "carry card=%.1f,%.1f d=%.1f,%.1f", c.x, c.y, d.width, d.height)) }
        }
    }
    enum Outcome { case thrown, back }
    // What his release means, by the brief's rule.
    // Where the last release was projected to, for the release line in the hand log.
    @ObservationIgnored private var projectedY: CGFloat = 0
    func judge(_ v: CGSize) -> Outcome {
        let y = restCenter.y + offset.height
        let above = y < commitY
        let up = v.height < 0 && abs(v.height) > abs(v.width)
        // Where it was going: only an upward release is carried on; one moving down or sideways is judged where it is.
        projectedY = up ? y + v.height * ThrowRules.projection : y
        // Let go with the card in the lip is a throw, however slowly it got there.
        let lip = Hand.shared.lipFrame
        if lip.height > 0, lip.contains(CGPoint(x: restCenter.x + offset.width, y: y)) { return .thrown }
        // Carried most of the way to the lip and let go there, not pulled back down: his throw, at any speed (round 3's
        // CI: a flick that reached 72 % ended at 323 pt/s and was put back). A page's scroll that met the lift stops
        // well short of that (45 % in round 2's rest-then-scroll film).
        if progress(offset.height) >= ThrowRules.farShare && v.height < ThrowRules.downCancel { return .thrown }
        // The title page's card, flicked: moved a quarter of the way to the lip within 0.45 s of the touch and let go still
        // going up. A quick flick's last-moment speed reads low (round 7: 130-190 pt in 0.14-0.27 s read 97-341 pt/s, and
        // four of twelve page flicks were put back).
        if !lifted, v.height < 0, progress(offset.height) >= 0.25, Date().timeIntervalSince(downAt) < 0.45 { return .thrown }
        // Over the commit line (its haptic has told him it will go) and let go still or still rising: sent. Judged
        // only by speed below, a card held over the line and let go at rest was put back (gate on ce17924, shelf-cold).
        if above && v.height <= 0 { return .thrown }
        guard up, v.height <= -ThrowRules.leastThrow else { return .back }
        // A title page's own card is a flick target and nothing else (no scroll under it): any quick flick up sends it
        // (Richard, 12-03: "i want to press a show and a stream if prompted and flick it to my tv").
        if !lifted { return .thrown }
        if v.height <= -ThrowRules.throwSpeed { return .thrown }
        if projectedY < commitY || above { return .thrown }
        return .back
    }
    // Let go and not thrown: home on a spring that starts at his release speed. Nothing is sent and nothing is said.
    func springHome(_ v: CGSize, then: (() -> Void)? = nil) {
        let o = offset
        let d2 = o.width * o.width + o.height * o.height
        let rel = d2 > 1 ? Double(-(v.width * o.width + v.height * o.height) / d2) : 0
        phase = .returning
        Hand.shared.carrying = false
        withAnimation(.easeOut(duration: 0.2)) { Hand.shared.glow = 0 }
        if over { over = false; Hand.shared.committed = false }
        HandLog.note(String(format: "release back v=%.0f,%.0f y=%.0f projectedY=%.0f commitY=%.0f", v.width, v.height, restCenter.y + o.height, projectedY, commitY))
        withAnimation(.interpolatingSpring(Spring(response: 0.35, dampingRatio: 0.82), initialVelocity: rel)) {
            offset = .zero; scale = 1; tilt = 0
        } completion: { [weak self] in
            guard let self, self.phase == .returning else { return }
            self.phase = .rest
            self.releaseHold()
            then?()
        }
    }
    // Thrown: on along his own line and at his own speed, past the top edge of the screen, toward the TV in front of him
    // (Richard, 12-22: "it really feels like I flicked that film to the TV in front of me, like I threw it onto it"). The
    // flight opens at about his release speed and eases a little as it goes; how long it takes is the distance over that
    // speed (a hard flick is gone in under 0.2 s, a gentle one takes up to 0.45 s), never a fixed time. It keeps his lean
    // (up to 35 degrees off straight up), turns a little the way he threw it, and the lip takes its picture as it passes
    // (`landed`, at the flight's end). It went into the lip's picture slot before (gate on b9269a7), every throw the same
    // 0.22 s.
    // The flight a release at this speed would make, worked out without starting it: the send that leaves in the release
    // tells the TV how long the card takes to go off the top (FlickReceipt: `flight`), so its own card can come up as this
    // one leaves. `fly` flies exactly this.
    typealias Flight = ThrowFlight
    func flightPlan(_ v: CGSize) -> Flight {
        ThrowRules.flight(v: v, center: CGPoint(x: restCenter.x + offset.width, y: restCenter.y + offset.height), offset: offset, card: becomes ?? rest.size, scale: scale, tilt: tilt)
    }
    // His release as the hand takes it: his own, except in the build's fast-throw films (ThrowRules.forcedSpeed), where
    // the simulator's finger can't leave fast enough and the speed is set, said as "forced" in the hand log.
    static func released(_ v: CGSize) -> CGSize {
        let f = ThrowRules.forced(v, to: ThrowRules.forcedSpeed)
        if f != v { HandLog.note(String(format: "release speed forced to %.0f pt/s for this film (the finger left at %.0f)", hypot(f.width, f.height), hypot(v.width, v.height))) }
        return f
    }
    func fly(_ v: CGSize, leaving: (() -> Void)? = nil, landed: @escaping () -> Void) {
        // Planned before the phase changes, from where the card is in his hand.
        let plan = flightPlan(v)
        phase = .flying
        goAway(true)
        // The lip is not told the hand is empty until the card has landed (below): changed in the release's turn, the
        // lip's redraw went into the flight's first frame and the card stood 33-52 ms where he let go, a 34-66 ms frame
        // in every throw (flick CI round 5, the release's own work under 6 ms).
        let wasOver = over
        over = false
        let sp = plan.speed, center = plan.center, lean = plan.lean, to = plan.to, dist = plan.dist, dur = plan.dur, spin = plan.spin
        let end = scale * ThrowRules.endScale
        // And told anyway if the landing never comes (the card's view gone mid-flight).
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64((dur + 0.25) * 1_000_000_000))
            if Hand.shared.carrying, Hand.shared.lifted == nil || self.phase != .held { Hand.shared.carrying = false; if wasOver { Hand.shared.committed = false } }
        }
        HandFeel.release(speed: sp, flight: dur)
        // As the thrown card's last edge goes off the top (on the clock, not waiting for the animation's own
        // callback): the page's card starts coming back in its place then, and not before. From the middle of the flight
        // (r30 to r32) there were two cards at once, the page's half back under "Sending…" while the thrown one was still
        // leaving (gate A on r32, M1; the warden's C1: one object, never a second copy); waiting for the landing's
        // callback and a pause left the place empty 300 ms (gate A on r29).
        // (A frame before the flight's end: the card is over the edge well before, and the drawing can run behind the clock.)
        if let leaving { Task { @MainActor in try? await Task.sleep(nanoseconds: UInt64(max(plan.off, dur - ThrowRules.lastFrame) * 1_000_000_000)); leaving() } }
        HandLog.note(String(format: "release thrown v=%.0f,%.0f y=%.0f projectedY=%.0f commitY=%.0f speed=%.0f lean=%.2f spin=%.1f flight=%.0fpt %.3fs, off the top after %.3fs, its bottom edge at %.0f in the end, at %.3f",
                            v.width, v.height, center.y, projectedY, commitY, sp, lean, spin, dist, dur, plan.off, plan.bottom, Date().timeIntervalSince1970))
        // A row turns into the film's card as it leaves his hand, and only then: under his finger it is the row he picked.
        // One object goes up, the one the TV catches (r33: a grey bar left the phone and a poster came up on the TV).
        if becomes != nil {
            let t = ThrowRules.turnTime(flight: dur)
            HandLog.note(String(format: "row turns into the card over %.3fs of the %.3fs flight", t, dur))
            var cut = Transaction(); cut.disablesAnimations = true
            withTransaction(cut) { turned = true }
            withAnimation(.easeOut(duration: t)) { turn = 1 }
        }
        withAnimation(.timingCurve(ThrowRules.curve.x1, ThrowRules.curve.y1, ThrowRules.curve.x2, ThrowRules.curve.y2, duration: dur)) {
            offset = to; scale = end; tilt = spin
        } completion: { [weak self] in
          // Its last place, past the edge, is on the screen before it is taken away: done in this turn, that frame was never drawn, and
          // the one before it was the last he saw.
          NextFrame.then {
            // (Unless he has it in his hand again by then.)
            guard let self, self.phase != .held else { return }
            FlickMeter.shared.gone()
            Hand.shared.carrying = false
            if wasOver { Hand.shared.committed = false }
            self.phase = .gone
            self.opacity = 0
            HandLog.note(String(format: "gone at %.3f", Date().timeIntervalSince1970))
            withAnimation(.easeOut(duration: 0.3)) { Hand.shared.glow = 0 }
            landed()
            // The poll may land again once the send's own redraw is past.
            Task { @MainActor in try? await Task.sleep(nanoseconds: 300_000_000); self.releaseHold() }
          }
        }
    }
    // Takes over another carry exactly as it is (where it is, its size and tilt), to fly it from the window's layer.
    func adopt(_ o: Carry) {
        rest = o.rest; becomes = nil
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { offset = o.offset; scale = o.scale; tilt = o.tilt; opacity = 1; phase = .held; turn = 0; turned = false }
    }
    // Out of sight where it is, its flight drawn by another carry; back with reappear().
    func hideForFlight() {
        phase = .gone; opacity = 0; goAway(true)
        Hand.shared.carrying = false
        if over { over = false; Hand.shared.committed = false }
        releaseHold()
    }
    // The page's card, while a row thrown as it is in the air: the row has become the card, so its place on the page empties
    // as the row leaves his hand, and it comes back when that card is off the top, as after a throw of its own. One card.
    // `back`: what the page changes for the throw, as the card comes back and not in the flight's first frame.
    func lend(for flight: Double, back: @escaping () -> Void) {
        guard phase == .rest, flight > 0 else { back(); return }
        // Gone in the step the row begins to turn into it, never faded behind it: any fade, however short, stood behind the
        // card going up for a frame, two pictures of one film (gate A on r34, 5: stream-throw-folded 30.387 s).
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { phase = .gone; opacity = 0; goAway(true) }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(flight * 1_000_000_000))
            back()
            reappear(after: 0)
        }
    }
    // Back at its place, unseen, then faded in: the page's card is still the page's after a throw.
    // 0.12 s after it lands (r1 at 0.35 s: still ~0.5 s of empty place; 12-16: at 1.2 s the poster's place stood empty ~1.5-2 s after every throw, the 12-15 HOLD 3);
    // the send's redraw is long past by then (it is made at the release), so the fade in is still seen whole.
    // Past the middle of its flight, the page's own card starts fading back in its place while the window's layer still
    // draws the thrown one going off the top (gate A on r29, nit: ~300 ms of empty page after every throw, r30 CI flick
    // folded 30.198-30.558 s). The flight's own values go on driving the window's copy; the page's draws at rest.
    func comeHome() {
        guard phase == .flying, homeIn == nil else { return }
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { homeIn = 0; goAway(false) }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 16_000_000)
            guard homeIn != nil else { return }
            withAnimation(.easeOut(duration: 0.3)) { homeIn = 1 }
        }
    }
    func reappear(after s: Double = 0.12) {
        // Already coming back (comeHome): it simply stays, now as the page's card at rest.
        if homeIn != nil {
            var t = Transaction(); t.disablesAnimations = true
            // The window's copy let go in the same update, or the page's card stood unseen under it for a frame.
            withTransaction(t) {
                offset = .zero; scale = 1; tilt = 0; opacity = 1; phase = .rest; homeIn = nil; goAway(false)
                if Hand.shared.lifted?.carry === self { Hand.shared.lifted = nil }
            }
            return
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000))
            guard phase == .gone else { return }
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { offset = .zero; scale = 0.94; tilt = 0; opacity = 0; goAway(false) }
            phase = .rest
            // On the next turn, so the fade and settle are drawn rather than folded into the same frame (gate A on r2: the
            // card popped back whole in one frame).
            try? await Task.sleep(nanoseconds: 16_000_000)
            withAnimation(.easeOut(duration: 0.3)) { opacity = 1; scale = 1 }
        }
    }
    // The card's view went with it still in the hand (its row scrolled away, the page closed): at rest, nothing sent.
    func drop() {
        guard phase == .held || phase == .returning else { return }
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { offset = .zero; scale = 1; tilt = 0; opacity = 1; phase = .rest; homeIn = nil; goAway(false) }
        releaseHold()
        Hand.shared.carrying = false
        Hand.shared.glow = 0
        if over { over = false; Hand.shared.committed = false }
        HandLog.note("dropped: no longer in the hand")
    }
    // A start called off (the lip pulled down, Stop held): the card stays where it is. In its place it does not move; in
    // the air its flight ends as any does and it comes back in its place; gone and nothing bringing it back, it comes back
    // there now. Never put somewhere else first.
    func calledOff() {
        HandLog.note("called off: the card \(CallOff.card(resting: phase == .rest, gone: phase == .gone) == .comesBack ? "comes back in its place" : "stays where it is")")
        if CallOff.card(resting: phase == .rest, gone: phase == .gone) == .comesBack { reappear(after: 0) }
    }
    // A throw the TV refused: the card drops back out of the lip to its place.
    func dropBack() {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { offset = CGSize(width: 0, height: -(restCenter.y - lipY)); scale = ThrowRules.lipScale; opacity = 1; phase = .returning; homeIn = nil; goAway(false) }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.78)) { offset = .zero; scale = 1 } completion: { [weak self] in self?.phase = .rest }
        HandLog.note("drop-back")
    }
}

// What a throw sends. The one place a card turns into something on the TV.
@MainActor enum Thrower {
    // A Stremio title at an episode or a film, with the stream the card carries.
    static func sendStream(_ model: TVModel, item: MediaItem, stream: StremioStream, list: [StremioStream], velocity: CGSize, avoid: Set<String> = [], startOver: Bool? = nil,
                           receipt given: [String: Any]?? = nil, again asked: Bool = false, thrownAt: Date = Date(), byHand: Bool = true,
                           picked: Bool = false, switching given2: Bool? = nil) {
        // From the start: his choice on its page, else what he last chose, if it was left again at once. Settled at the throw.
        let startOver = startOver ?? model.leftOver(item)
        // The throw's receipt: the caller's, else the one this release holds.
        let receipt = given ?? FlickAttempt.takeReceipt()
        // The same stream thrown again within two minutes of a throw of it that ended with no answer from the Mac (the
        // title page's way on after "Can't reach the TV" is to flick again): it asks first too.
        let again = asked || model.sameUnheard(item, token: stream.token)
        // Playing on the TV now: nothing to send. Paused, it goes like any throw (gate B on r32, H2): the Mac plays it on
        // if its player is still up, and starts it where he was if it was left behind the home screen. No bare play key
        // from here: that went to whichever app held the media keys.
        // `picked`: he chose this stream himself. Another one than the TV has on takes its place, at the spot he is at
        // (`switch`: gate B on r34, H5); settled at the throw, and the same for its "Try again".
        let switching = given2 ?? model.isOtherStream(item, stream, picked: picked, among: list)
        if !again, !switching, model.isPlayingOnTV(item, .stremio) {
            HandLog.note("send already-on")
            FlickClock.current.mark("already-on"); FlickClock.current.finished()
            if let id = receipt?["id"] as? String { FlickReceipt.drop(id) }
            return
        }
        FlickClock.begin()
        // Kept as it is, for "Try again": the same stream under the same card, with no flight, and asked `again`, so the
        // Mac says how the earlier send went before anything is started (it joins it if it is still starting, answers
        // again if it played, and starts it only if it never arrived or has ended in failure): a film is never started
        // twice by the key (gate B on r32, H3: it sent the plain start again over one that had been taken).
        // Pressed when the throw is no longer young, or after it was said not to have gone through, it is a new throw of his
        // (AgainRule): under a card of its own, and nothing asked about the old one.
        model.resend = { [weak model] how in
            guard let model else { return }
            var card = FlickReceipt.again(receipt)
            let fresh = how == .press && (!AgainRule.maySend(age: Date().timeIntervalSince(thrownAt), startingThere: false) || model.endedLost)
            if fresh, card != nil { card?["id"] = UUID().uuidString }
            Thrower.sendStream(model, item: item, stream: stream, list: list, velocity: .zero, avoid: avoid, startOver: startOver, receipt: .some(card), again: !fresh,
                               thrownAt: fresh ? Date() : thrownAt, byHand: how == .press, switching: switching)
        }
        HandLog.note("send play-stream \(stream.token) \(item.stremioRef?.video ?? item.stremioRef?.imdb ?? item.id)" + (switching ? " (in place of the stream that is on)" : "") + (again ? " (try again: asked how the earlier one went)" : ""))
        if startOver == true, let r = item.stremioRef { ShelfSend.restart = r.imdb + "/" + (r.video ?? "") }
        model.startStream(item: item, stream: stream, list: list, receipt: receipt, velocity: velocity, avoid: avoid, again: again, thrownAt: thrownAt, byHand: byHand, switching: switching)
    }
    // The Remote's own episode keys (next, previous): that episode starts at once, with no page and no card, from the source the
    // show is playing from, and he stays where he is. The lip and the Remote's picture show it as they show any throw.
    static func playEpisode(_ model: TVModel, _ item: MediaItem) {
        HandLog.note("the episode key asks for \(ShelfSend.episodeLine(item) ?? item.title); starting now: \(model.starting.map { "\($0.line ?? $0.title)\($0.failed ? ", failed" : $0.played ? ", played" : "")" } ?? "nothing")")
        guard let r = item.stremioRef, let v = r.video else { model.flick(FlickTarget(item: item, source: .stremio, ready: true, chosen: true)); return }
        // Pressed again while that very one is on its way: it is.
        if let s = model.starting, !s.failed, !s.played, s.title == item.title, s.line == ShelfSend.episodeLine(item) { HandLog.note("the episode key: nothing sent, that one is on its way already"); return }
        let from = model.status?.session?.streamFile.flatMap { f in PlayedStream.source(r.imdb).flatMap { $0.file == f ? $0 : nil } ?? .init(file: f) } ?? PlayedStream.source(r.imdb)
        let receipt = FlickAttempt.receiptFor(item, .stremio, wide: false)
        let send = { (list: [StremioStream]) in
            // Come on by itself meanwhile: nothing to start.
            if model.isPlayingOnTV(item, .stremio) { HandLog.note("the episode key: nothing sent, the TV plays it already"); model.clearStart(); return }
            let left = list.filter { $0.stalled != true }
            let same = from.flatMap { SourceRule.pick($0, from: left.map(\.source)) }.map { left[$0] }
            let s = same ?? TitleState.preferred(list, key: r.imdb + "/" + v) ?? .pick
            HandLog.note("the episode key: S\(EpisodeRule.number(v)?.season ?? 0) E\(EpisodeRule.number(v)?.episode ?? 0) at once, \(same != nil ? "the same source" : s.isPick ? "the Mac picks" : "the best source")")
            sendStream(model, item: item, stream: s, list: list, velocity: .zero, receipt: .some(receipt))
        }
        if let l = StreamCache.shared.inHand(type: r.type, imdb: r.imdb, video: v), !l.isEmpty { send(l); return }
        // Its list isn't in hand: the lip has the episode from the press on, and the list is waited for a moment; then the Mac picks.
        model.beginStart(.init(title: item.title, art: item.art, line: ShelfSend.episodeLine(item)), target: FlickTarget(item: item, source: .stremio), flick: receipt["id"] as? String)
        // "Sending…" for as long as the list may take, unless the TV is the one that is silent (watchReach).
        if !TVModel.tvOut(model) { model.startPhase("start") }
        let lineage = model.startingTarget?.lineage, asked = Date()
        let find = Task { await StreamCache.shared.streams(type: r.type, imdb: r.imdb, video: v) }
        Task { @MainActor in
            final class Found { var list: [StremioStream]?; var done = false }
            let found = Found()
            Task { @MainActor in found.list = await find.value; found.done = true }
            while !found.done, Date().timeIntervalSince(asked) < 4 { try? await Task.sleep(nanoseconds: 50_000_000) }
            guard model.startingTarget?.lineage == lineage, model.startOpen, model.starting?.failed != true else { HandLog.note("the episode key: nothing sent, its start was ended or replaced while its streams were asked for"); return }
            send(found.list ?? [])
        }
    }
    // What a card that isn't a Stremio title sends: a YouTube video where he left it, anything else as it is.
    static func plainTarget(_ item: MediaItem, _ source: MediaSource) -> FlickTarget {
        if item.isYouTube {
            let at = item.resume ?? 0
            return FlickTarget(item: item, source: source, send: ("send", ["text": "https://www.youtube.com/watch?v=\(item.id)" + (at >= 30 ? "&t=\(at)" : "")]), lands: "com.google.android.youtube.tv")
        }
        return FlickTarget(item: item, source: source)
    }
    // Anything else: a YouTube video, a link, a song, a title with no stream list. Sent as it is.
    static func sendPlain(_ model: TVModel, target: FlickTarget, receipt given: [String: Any]?? = nil) {
        let receipt = given ?? FlickAttempt.takeReceipt()
        let item = target.item
        var order: (String, [String: Any])
        if let s = target.send { order = s }
        else if item.isYouTube {
            let at = item.resume ?? 0
            order = ("send", ["text": "https://www.youtube.com/watch?v=\(item.id)" + (at >= 30 ? "&t=\(at)" : "")])
        } else if target.source == .mint {
            order = ("mint-open", ["link": item.id, "title": item.title, "subtitle": item.subtitle, "art": item.art, "kind": item.kind, "play": true])
        } else if let ref = item.stremioRef {
            order = ("stremio-open", item.id.hasPrefix("stremio:") ? ["id": item.id] : ["type": ref.type, "id": ref.imdb])
        } else {
            order = ("film", ["slug": item.slug ?? ""])
        }
        if let receipt { order.1["receipt"] = FlickReceipt.stamped(receipt) }
        // Always tried, never refused on old news of the Mac (back from the background, the tailnet just up again).
        let doubted = TVModel.tvOut(model)
        // Kept for "Try again" after a send that got nowhere: the same thing, with no flight.
        model.resend = { [weak model] _ in if let model { Thrower.sendPlain(model, target: target, receipt: .some(nil)) } }
        HandLog.note("send \(order.0)" + (doubted ? " (the Mac's readings have been failing: tried all the same)" : ""))
        let video = item.isYouTube || target.lands != nil || order.0 == "send"
        let start = { model.beginStart(.init(title: item.title, art: item.art, line: nil, lands: target.lands ?? "", was: model.status?.session.map(TVModel.mark) ?? ""), target: target, flick: receipt?["id"] as? String) }
        // The very same still on its way: it is followed, under the same card, and nothing more is sent (PlainRule).
        if video, let out = model.plainOut {
            if PlainRule.joins(same: out.lineage == target.lineage || !item.id.isEmpty && out.id == item.id, age: Date().timeIntervalSince(out.at)) {
                HandLog.note("the send is still out: nothing more is sent, its answer is waited for")
                start(); model.startPhase("reaching")
                out.lineage = target.lineage; model.sendOut = target.lineage
                return
            }
            model.plainOut = nil; out.line?.cancel()
        }
        FlickClock.begin()
        let song = model.status?.music.map { $0.title + "|" + $0.artist } ?? ""
        // What the TV was playing as this left goes with it: its landing is the TV's own word that something new plays (startSent).
        if video { start() }
        let out = PlainOut(target.lineage, id: item.id)
        if video { model.plainOut = out; model.sendOut = target.lineage }
        // What becomes of this send is said of this throw only, never of one he has made since.
        let owns = { model.plainOut === out && model.startingTarget?.lineage == out.lineage }
        // Its answer is here, or none will come: whether it is still his last throw, and it is out no longer.
        let back = { () -> Bool in
            let mine = owns()
            if model.plainOut === out { model.plainOut = nil; if model.sendOut == out.lineage { model.sendOut = nil } }
            return mine
        }
        if video, doubted { model.startPhase("reaching") }
        let clock = FlickClock.current
        let order0 = order, sentOn = Date()
        // A song or album has no start to follow: a TV that isn't there is said as for any press; known to be out, as soon as for
        // any throw.
        if !video {
            if doubted {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: UInt64(OutRule.sayKnown * 1_000_000_000))
                    guard TVModel.tvOut(model), !model.pressEnded(since: sentOn) else { return }
                    let why = TVModel.unreachedWord
                    HandFeel.failed(why); model.whenLanded { model.say(why) }
                }
            } else { model.watchPress(order0.0) }
        }
        Task { @MainActor in
            do {
                clock.mark("request")
                // One answer, at the end (no line of steps as a stream's start has). Unanswered for 4 s (1.5 s with the
                // Mac already in doubt), the Mac is asked on the side whether it is there (TVBridge.reach, answered at
                // once with no look at the TV): no answer to that either (4 s) and the send is taken as not having got
                // there, inside 10 s, rather than at the request's own minute. A line that fails at once (a connection
                // that died while the app was away) is no verdict either: if the Mac answers on the side, the send goes
                // once more; only its silence there is "can't reach" (12-23: never said on one failed line alone).
                var tries = 0
                while true {
                    tries += 1
                    let line = Task.detached(priority: .userInitiated) { try await TVBridge.post(order0.0, order0.1, timeout: 60) }
                    out.line = line
                    let lost = HeardBox()
                    let probe = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: doubted ? 1_500_000_000 : 4_000_000_000)
                        guard !Task.isCancelled else { return }
                        if video, owns() { model.startPhase("reaching") }
                        let there = await TVBridge.reach(id: nil, imdb: nil) != .none
                        guard !Task.isCancelled, !there else { return }
                        lost.unheard = true
                        line.cancel()
                    }
                    defer { probe.cancel() }
                    let sentAt = Date()
                    do { _ = try await line.value; break } catch {
                        if lost.unheard { throw URLError(.timedOut) }
                        // Failed within a second, so very likely never sent: once more if the Mac is there.
                        if error is URLError, tries == 1, Date().timeIntervalSince(sentAt) < 1 {
                            probe.cancel()
                            if video, owns() { model.startPhase("reaching") }
                            if await TVBridge.reach(id: nil, imdb: nil) != .none { HandLog.note("send \(order0.0): the line failed at once and the Mac is there: sent once more"); continue }
                        }
                        throw error
                    }
                }
                target.sent?()
                // The Mac has passed it on. "Landed" is the TV's own word, never this answer and never a timer; and only
                // for what was thrown, by its name: a song or album in Mint, a video in its app. A title's page opened
                // in Stremio or Letterboxd plays nothing, so nothing is felt for it (gate B on r32, M3).
                if video { if back() { model.startSent() } } else if target.source == .mint { model.songSent(item.title, was: song, what: order0.0) }
                else { HandLog.note("\(order0.0) opened on the TV: nothing plays, no landing to feel") }
                clock.mark("answer"); clock.finished()
            } catch {
                // The line itself failed (no answer of any kind from the Mac), or the Mac could not get it to the TV:
                // each said as what it is.
                if video, !back() { clock.finished(); return }
                let unreached = error is URLError
                let reason = (error as? TVBridge.TVDown)?.reason ?? "tv-refused"
                let why = unreached ? TVModel.unreachedWord : TVModel.downWord(reason)
                HandLog.note("send \(order0.0) failed: \(why)")
                if video { if unreached { model.startUnreached() } else { model.startTVDown(reason) } }
                else if !model.pressEnded(since: sentOn) { HandFeel.failed(why); model.whenLanded { model.say(why) } }
                clock.mark(unreached ? "unreached" : "failed"); clock.finished()
            }
            await model.load()
        }
    }
    // A Stremio title thrown from anywhere but its page: the best stream (the one he used last for it if known), found now
    // if it isn't in hand. A show not at an episode goes at its next one.
    static func sendBest(_ model: TVModel, item: MediaItem, velocity: CGSize) {
        // Taken now, in the release: the stream may be looked for below, after this turn.
        let receipt = FlickAttempt.takeReceipt()
        guard let ref = item.stremioRef else { sendPlain(model, target: FlickTarget(item: item, source: .stremio), receipt: .some(receipt)); return }
        let clock = FlickClock.current
        // The film or episode is known and its list isn't in hand yet: the request leaves now, in the release, with the
        // title alone, and the Mac picks the stream (the one he used last for it, else its best). Waiting for the list
        // here held a cold throw's request 50 ms to 1.5 s after his release (gate on 02d0d86).
        if let v = ref.type == "series" ? ref.video : ref.imdb, (StreamCache.shared.inHand(type: ref.type, imdb: ref.imdb, video: v) ?? []).isEmpty || UserDefaults.standard.bool(forKey: "coldThrow") {
            if model.isPlayingOnTV(item, .stremio) { HandLog.note("send already-on"); if let id = receipt?["id"] as? String { FlickReceipt.drop(id) }; return }
            clock.mark("pick-by-mac")
            sendStream(model, item: item, stream: .pick, list: [], velocity: velocity, receipt: .some(receipt))
            return
        }
        // The lip has the title from the release on, while the stream is looked for: never the TV's old state first.
        // Straight to "Starting…": "Finding the stream…" showed for a frame (gate on b9269a7).
        model.beginStart(.init(title: item.title, art: item.art, line: nil), target: FlickTarget(item: item, source: .stremio), flick: receipt?["id"] as? String)
        let lineage = model.startingTarget?.lineage
        // A newer start (or one called off) owns the lip by the time an answer comes: this one says nothing over it.
        let ours = { model.startingTarget?.lineage == lineage && model.startOpen }
        let thrownAt = Date()
        Task { @MainActor in
            var it = item
            var video: String? = ref.type == "series" ? ref.video : ref.imdb
            if ref.type == "series", video == nil {
                guard let m = await NextUp.meta(ref.imdb), let e = TitleState.resumeEpisode(item: item, meta: m, model: model) else {
                    if ours() { model.failStart("No episode to play") }
                    clock.mark("failed-no-episode"); clock.finished()
                    return
                }
                video = e.id
                it = MediaItem(title: item.title, subtitle: "S\(e.season) E\(e.episode)", art: item.art, id: NextUp.link(ref.imdb, e.id), kind: "series", progress: item.progress)
            }
            guard let v = video else { if ours() { model.failStart("Nothing to play") }; clock.mark("failed-nothing"); clock.finished(); return }
            // The phone went into his pocket while its episode was looked for: never sent long after he let go.
            guard AgainRule.maySend(age: Date().timeIntervalSince(thrownAt), startingThere: false) else { if ours() { model.startLost() }; clock.mark("too-old"); clock.finished(); return }
            let list = UserDefaults.standard.bool(forKey: "coldThrow") ? [] : StreamCache.shared.inHand(type: ref.type, imdb: ref.imdb, video: v) ?? []
            // The episode found, its list not in hand: no lookup here either; the Mac picks (play-stream `pick`).
            if list.isEmpty {
                guard ours() else { clock.mark("called-off"); clock.finished(); return }
                if model.isPlayingOnTV(it, .stremio) { model.clearStart(); return }
                clock.mark("pick-by-mac")
                sendStream(model, item: it, stream: .pick, list: [], velocity: velocity, receipt: .some(receipt))
                return
            }
            guard ours() else { clock.mark("called-off"); clock.finished(); return }
            // The stream he used last for this title, else the best for the screen: played at once (Richard, 12-02: "a
            // flick off a shelf plays the best (last-used) stream at once").
            guard let s = TitleState.preferred(list, key: ref.imdb + "/" + (ref.type == "series" ? v : "")) else {
                model.whenLanded { Hand.shared.lifted = nil }
                model.failStart("No streams found")
                if let id = receipt?["id"] as? String { FlickReceipt.drop(id) }
                clock.mark("failed-no-streams"); clock.finished()
                return
            }
            // The episode he's up to is already on: nothing to start.
            if model.isPlayingOnTV(it, .stremio) { model.clearStart() }
            sendStream(model, item: it, stream: s, list: list, velocity: velocity, receipt: .some(receipt))
        }
    }
}

// Every flick he tries, sent or not, as one line in the Mac's tv-timing.log (its `timing` route): what he touched and
// from where, how it came into his hand or why it didn't, how he let go and what that meant; a throw's line also carries
// each stage of its start (FlickClock). On by default: the hand's own log stays on the phone, and since 11-21 a failed
// flick left no trace on the Mac at all (rework spec 1202, B-14). The TV's half of the gesture is here too: the lift is
// said to it (FlickReceipt) so it can start the likely work, and the throw carries the same receipt.
@MainActor enum FlickAttempt {
    private static var fields: [String: Any] = [:]
    private static var touchAt = 0.0
    private static var receipt: [String: Any]?
    private static func ms() -> Int { Int((CACurrentMediaTime() - touchAt) * 1000) }
    // Seconds since the finger came down, for the feel line's hold.
    static var sinceTouch: Double { CACurrentMediaTime() - touchAt }
    // A finger came down on something that can be thrown. `how`: shelf, row, page.
    static func touched(_ title: String, how: String) {
        touchAt = CACurrentMediaTime()
        fields = ["name": "attempt", "at": FlickClock.now(), "what": String(title.prefix(80)), "how": how]
        receipt = nil
        FlickClock.touched()
    }
    // In his hand, with the receipt the TV is told of now.
    static func lifted(receipt r: [String: Any]?, lands: String?) {
        guard !fields.isEmpty else { return }
        fields["lift"] = ms()
        receipt = r
        if let r { FlickReceipt.lift(r, lands: lands) }
    }
    // Never came into the hand. Only an upward move is logged: sideways is a shelf's scroll, down the page's.
    static func missed(_ why: String, moved d: CGSize) {
        guard !fields.isEmpty, fields["lift"] == nil else { return }
        if why == "moved first", !(d.height < 0 && abs(d.height) > abs(d.width)) { fields = [:]; return }
        fields["lift"] = -1; fields["why"] = why; fields["moved"] = "\(Int(d.width)),\(Int(d.height))"; fields["held"] = ms()
        post()
    }
    // Let go. `outcome`: thrown, back, tap.
    static func released(_ outcome: String, v: CGSize) {
        guard !fields.isEmpty else { return }
        fields["out"] = outcome; fields["vx"] = Int(v.width); fields["vy"] = Int(v.height); fields["held"] = ms()
        if outcome == "thrown" {
            FlickClock.released(fields)
            fields = [:]
            return
        }
        if let id = receipt?["id"] as? String { FlickReceipt.cancel(id) }
        receipt = nil
        post()
    }
    // The throw's receipt, for the send that leaves in this release; taken once.
    static func takeReceipt() -> [String: Any]? {
        guard let r = receipt else { return nil }
        receipt = nil
        if let id = r["id"] as? String { FlickReceipt.thrown(id) }
        let t = FlickReceipt.timed(FlickReceipt.thrown(r, velocity: lastV), flight: lastFlight, speed: hypot(lastV.width, lastV.height))
        lastFlight = 0
        return t
    }
    static var lastV: CGSize = .zero
    // When the card thrown in this release has left the phone, its last edge off the top (Carry.flightPlan: `off`), set beside lastV before the
    // send; 0 for a send with no flight (a key, an accessibility action).
    static var lastFlight: Double = 0
    // When a page's card may be back in its place after that throw: a frame before the thrown one is taken away (Carry.fly).
    static var lastHome: Double = 0
    // The receipt the TV is told for an item: what it is and its shape.
    static func receiptFor(_ item: MediaItem, _ source: MediaSource, wide: Bool, art: String? = nil) -> [String: Any] {
        let kind = source == .mint ? "song" : item.isYouTube ? "video" : item.kind == "link" ? "link" : item.stremioRef?.type == "series" ? "episode" : "film"
        return FlickReceipt.body(id: UUID().uuidString, title: item.title, line: ShelfSend.episodeLine(item) ?? item.subtitle, art: art ?? item.art, kind: kind,
                                 shape: source == .mint ? "square" : wide || item.isYouTube ? "wide" : "poster")
    }
    // One at a time, a second apart at least, twenty waiting at most: a run of scrolls never floods the Mac.
    private static var queue: [[String: Any]] = []
    private static var sending = false
    private static func post() {
        queue.append(fields); fields = [:]
        if queue.count > 20 { queue.removeFirst(queue.count - 20) }
        pump()
    }
    private static func pump() {
        guard !sending, !queue.isEmpty else { return }
        sending = true
        let e = queue.removeFirst()
        Task { @MainActor in
            _ = try? await TVBridge.post("timing", ["events": [e]], timeout: 5)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            sending = false
            pump()
        }
    }
}

// A poster or row inside a scroller: pressed and held still for 0.15 s, it lifts into the hand, and from that frame it is the
// same card as on a title page. Any 10 pt of travel before then is the page's scroll, and it never lifts. Once lifted, the
// scroll views around it are held still until it's let go.
struct Liftable: ViewModifier {
    @Environment(TVModel.self) private var model
    let item: MediaItem
    let source: MediaSource
    // A wide still (an episode row's), rather than a poster.
    var wide = false
    // The picture that lifts, when it isn't the item's own art (an episode's still).
    var art: String? = nil
    // What a throw does, when it isn't the item's own best stream (an episode on its show's page).
    var onThrow: ((CGSize) -> Void)? = nil
    // What letting go where it was does, when it isn't opening the item's page.
    var onTap: (() -> Void)? = nil
    // Where the picture is, when it isn't the whole of the view this is on.
    var rect: (() -> CGRect)? = nil
    // Whether the whole view leaves its place while lifted; a row whose still lifts hides only that still (HiddenInHand).
    var hides = true
    // On a sideways shelf, a drag that starts upward lifts at once, without the hold (the shelf only scrolls sideways, so
    // up can only mean the TV). Lists keep the hold: up there is the page's scroll.
    var quickUp = true
    // Its own name in the hand, when several views carry the same item (a title's stream rows).
    var key: String? = nil
    // Thrown as itself rather than as its item's picture: the row's own face and corner.
    var face: AnyView? = nil
    // What the TV is told its card is, when that isn't what is in the hand: a film thrown by its stream row lands on the
    // TV as the page's own card does (its shape and picture), one film, one card there; the row's face is for the hand
    // only (warden, 12-23: the row told the TV "wide" with a portrait poster).
    var tvWide: Bool? = nil
    var tvArt: String? = nil
    var radius: CGFloat? = nil
    // What a row turns into as it is thrown (the page's card), asked as it lifts.
    var becomes: (() -> Hand.Becomes?)? = nil
    // Whether what it would throw is on the TV already, when the item alone doesn't say (a stream's row: another stream of
    // the film that is on is a throw).
    var alreadyOn: (() -> Bool)? = nil
    @State private var place = FrameBox()
    @State private var far = false
    func body(content: Content) -> some View {
        #if canImport(UIKit)
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { place.rect = $0 }
            .modifier(HiddenWhileLifted(id: hides ? liftID : ""))
            .gesture(LiftRecognizer(quickUp: quickUp, touched: { FlickAttempt.touched(item.title, how: wide ? "row" : "shelf") }, swell: { swell($0) },
                                    missed: { FlickAttempt.missed("moved first", moved: $0) }, began: { began($0) }, moved: { moved($0, $1) }, ended: { ended($0) }))
            .accessibilityAction(named: "Play on the TV") { send(CGSize(width: 0, height: -2000), thrown) }
            // Gone while in the hand: the scrolls it held still move again, and nothing is left floating at the finger.
            .onDisappear {
                guard Hand.shared.lifted?.id == liftID else { return }
                LiftHold.release()
                Hand.shared.liftCarry.drop()
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { Hand.shared.lifted = nil }
            }
        #else
        content
        #endif
    }
    var liftID: String { (key ?? item.id) + (wide ? "#w" : "") }
    // Where the card rests, unswollen: read before the swell, which is a transform its measures may see.
    func restRect() -> CGRect {
        var r = rect?() ?? .zero
        if r.width < 4 { r = place.rect ?? .zero }
        return r
    }
    // A finger resting on it: from 0.08 s it swells, and at 0.2 s it is in the hand at that size (rework spec 1202, 5.2.1).
    func swell(_ on: Bool) {
        if on {
            Hand.shared.settleHome()
            guard Hand.shared.lifted == nil else { return }
            place.atSwell = restRect()
            HandLog.note("swell \(item.title)")
            withAnimation(.easeOut(duration: 0.12)) { Hand.shared.swelling = liftID }
        } else {
            place.atSwell = nil
            if Hand.shared.swelling == liftID { withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { Hand.shared.swelling = nil } }
        }
    }
    func began(_ finger: CGPoint) {
        Hand.shared.settleHome()
        let swollen = Hand.shared.swelling == liftID
        var r = (swollen ? place.atSwell : nil) ?? restRect()
        place.atSwell = nil
        if r.width < 4 { r = restRect() }
        guard r.width > 4, Hand.shared.lifted == nil else {
            HandLog.note("lift refused \(item.title): \(r.width > 4 ? "another in the hand" : "no place")")
            FlickAttempt.missed(r.width > 4 ? "another in the hand" : "no place", moved: .zero)
            return
        }
        far = false
        if source == .stremio, !item.isYouTube { StreamCache.shared.prefetch(item); Prepare.card(item); NextUp.prefetch(item) }
        let c = Hand.shared.liftCarry
        c.rest = r
        let card = becomes?().flatMap { $0.size.width > 4 ? $0 : nil }
        c.becomes = card?.size
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { Hand.shared.lifted = .init(id: liftID, art: art ?? item.art, wide: wide || item.isYouTube, rect: r, radius: radius, title: item.title, face: face, becomes: card, row: face == nil ? nil : key); Hand.shared.swelling = nil }
        c.down(from: swollen ? Hand.swellScale : 1)
        HandLog.note("touch owner=lift \(item.title)")
        FlickAttempt.lifted(receipt: FlickAttempt.receiptFor(item, source, wide: tvWide ?? (wide || item.isYouTube), art: tvArt ?? art), lands: source == .mint ? "mint" : nil)
        FlickMeter.shared.lifted(wide ? "row" : "shelf", hold: FlickAttempt.sinceTouch)
        FlickMeter.shared.tall = card.map { $0.size.height / max(1, r.height) } ?? 1
        // The proof the card starts under the finger: both in the window's space, the overlay's (HandOverlay ignores the
        // safe area and draws in the window's frame).
        HandLog.note(String(format: "pickup finger=%.1f,%.1f card=%.1f,%.1f", finger.x, finger.y, r.midX, r.midY))
    }
    // A card of Continue watching the TV has gone on from while it was in his hand throws what its place says by now.
    var thrown: MediaItem { onThrow == nil ? model.shelfNow(item) : item }
    func send(_ v: CGSize, _ item: MediaItem) {
        if let onThrow { onThrow(v) }
        else if model.isPlayingOnTV(item, source) { HandLog.note("send already-on") }
        else if source == .stremio, !item.isYouTube, item.stremioRef != nil { Thrower.sendBest(model, item: item, velocity: v) }
        else { Thrower.sendPlain(model, target: Thrower.plainTarget(item, source)) }
    }
    func moved(_ d: CGSize, _ v: CGSize) {
        if abs(d.width) > 10 || abs(d.height) > 10 { far = true }
        Hand.shared.liftCarry.move(d, velocity: v)
    }
    func ended(_ given: CGSize) {
        let c = Hand.shared.liftCarry
        guard c.phase == .held, Hand.shared.lifted?.id == liftID else { return }
        let v = Carry.released(given), item = thrown
        // The tap iOS may report with this release is this release, not a second action.
        ShelfHand.shared.handledAt = Date()
        // The shelf's own card comes back into its place with a fade, never a cut (gate on 339958b).
        let down: () -> Void = { withAnimation(.easeOut(duration: 0.3)) { Hand.shared.lifted = nil } }
        // Thrown, and it is what the TV is already playing: nothing to send, so nothing pretends to go (gate 12-23: it
        // flew, the release was felt, the lip said "Sending…" and nothing was sent). The card comes home from his
        // release speed with a tick, and the lip says it is already on. Only for what is playing: a paused one is thrown
        // like anything else (gate B on r32, H2), and the Mac plays it on or brings it back.
        if c.judge(v) == .thrown, alreadyOn?() ?? model.isPlayingOnTV(item, source) {
            HandLog.note("thrown, already on the TV: put back, nothing sent")
            FlickMeter.shared.released("already", speed: Double(hypot(v.width, v.height)), hand: c.rest)
            FlickAttempt.released("already", v: v)
            c.springHome(v) { [liftID] in Hand.shared.putDown(liftID) }
            Haptic.fire(.tick)
            Hand.shared.sayAlready()
            return
        }
        if c.judge(v) == .thrown {
            // The send leaves now, in the touch-up, whatever the drawing does after (rework spec 1202, B-02: sent from the
            // flight's completion, a card whose view went mid-flight, a tab change or an interrupted animation sent
            // nothing and said nothing). What the start shows waits for the landing (TVModel.takeOff), so the flight is
            // still the only thing drawn: sent with its redraw, it froze 8 frames open upright (gate on eb040c7).
            // Each piece of the release timed, for the build's log: a 40-86 ms frame 30-60 ms after every throw's release
            // (gate on 0a3bef5) is found by name, not guessed.
            var t0 = CACurrentMediaTime(), steps: [String] = []
            func step(_ n: String) { let t = CACurrentMediaTime(); steps.append(String(format: "%@ %.1f", n, (t - t0) * 1000)); t0 = t }
            FlickMeter.shared.released("thrown", speed: Double(hypot(v.width, v.height)), hand: c.rest); step("meter")
            FlickAttempt.lastV = v
            let plan = c.flightPlan(v)
            FlickAttempt.lastFlight = plan.off; FlickAttempt.lastHome = max(plan.off, plan.dur - ThrowRules.lastFrame)
            FlickAttempt.released("thrown", v: v); step("attempt")
            model.takeOff(flight: plan.dur); step("takeoff")
            send(v, item); step("send")
            FlickClock.current.mark("sent-in-release")
            let tint = ImageStore.shared.cachedBand(URL(string: item.art)); step("tint")
            // The build's proof of B-02 ("-flickVanish YES"): the landing never reported (as when the card's view goes
            // mid-flight), the card's picture taken away and the tab changed under it. The send above has already gone,
            // and the 300 ms timer must apply the start's state on its own ("landing timer" in the hand log).
            let vanish = UserDefaults.standard.bool(forKey: "flickVanish")
            c.fly(v) { [self, model] in
                if vanish { HandLog.note("vanish: landing callback withheld"); return }
                Hand.shared.land(title: item.title, art: item.art, tint: tint); down(); model.touchedDown(); FlickMeter.shared.landed()
            }
            step("fly")
            HandLog.note("release work ms: " + steps.joined(separator: ", "))
            if vanish {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 60_000_000)
                    let tab = UserDefaults.standard.bool(forKey: "flickVanishTab")
                    HandLog.note("vanish: the card's picture removed\(tab ? " and the tab changed" : "") mid-flight")
                    var t = Transaction(); t.disablesAnimations = true
                    withTransaction(t) { Hand.shared.lifted = nil; if tab { model.tab = 0 } }
                }
            }
        } else {
            // Let go without having moved: put back, and that was a tap.
            let tapped = !far
            FlickMeter.shared.released("back", speed: Double(hypot(v.width, v.height)), hand: c.rest)
            FlickAttempt.released(tapped ? "tap" : "back", v: v)
            if tapped {
                // Back in its own place at once, at the size it has in the hand, and settled there: it goes under the page
                // that opens with everything else on this one. Left in the window's layer until its spring and fade were
                // over, it hung over the new page (gate A on r33: eprow-tap-folded 25.98-26.53 s).
                c.drop()
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { Hand.shared.lifted = nil; Hand.shared.swelling = liftID }
                DispatchQueue.main.async { [liftID] in
                    guard Hand.shared.swelling == liftID else { return }
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { Hand.shared.swelling = nil }
                }
                HandLog.note("lift let go still: tap")
                if let onTap { onTap() } else { FlickCardButton.tap(model, item, source, held: true) }
            } else { c.springHome(v) { [liftID] in Hand.shared.putDown(liftID) } }
        }
    }
}
// The item's own place is empty while it is in the hand. Read here, in a view of its own, so a lift redraws this and not
// every card on the page.
private struct HiddenWhileLifted: ViewModifier {
    let id: String
    func body(content: Content) -> some View {
        content
            .scaleEffect(!id.isEmpty && Hand.shared.swelling == id ? Hand.swellScale : 1)
            .opacity(!id.isEmpty && Hand.shared.away(id) ? 0 : 1)
    }
}
extension View {
    func liftable(_ item: MediaItem, _ source: MediaSource, wide: Bool = false, quickUp: Bool = true, key: String? = nil, face: AnyView? = nil, radius: CGFloat? = nil,
                  tvWide: Bool? = nil, tvArt: String? = nil, becomes: (() -> Hand.Becomes?)? = nil, alreadyOn: (() -> Bool)? = nil, onTap: (() -> Void)? = nil, onThrow: ((CGSize) -> Void)? = nil) -> some View {
        modifier(Liftable(item: item, source: source, wide: wide, onThrow: onThrow, onTap: onTap, quickUp: quickUp, key: key, face: face, tvWide: tvWide, tvArt: tvArt, radius: radius, becomes: becomes, alreadyOn: alreadyOn))
    }
}

#if canImport(UIKit)
// The scroll views a lift holds still, one lift at a time. Freed when the lift ends, and also when the recognizer or the
// lifted view goes first, so a page is never left unable to scroll.
@MainActor enum LiftHold {
    static var held: [UIScrollView] = []
    static func hold(from view: UIView?) {
        release()
        var v = view
        while let s = v { if let sv = s as? UIScrollView, sv.isScrollEnabled { held.append(sv) }; v = s.superview }
        for s in held { s.panGestureRecognizer.isEnabled = false; s.panGestureRecognizer.isEnabled = true; s.isScrollEnabled = false }
    }
    static func release() {
        for s in held { s.isScrollEnabled = true }
        held = []
    }
}
#else
@MainActor enum LiftHold { static func release() {} }
#endif

#if canImport(UIKit)
// The long press, plus the shelf's quick lift: on a shelf that scrolls only sideways, 10 pt of travel upward, within 30° of
// straight up, begins it at once. Any other first 10 pt fails it as before, and the scroll has the touch.
final class LiftPress: UILongPressGestureRecognizer {
    var quickUp = false
    // The finger down (the attempt's start), the swell from 0.08 s while it rests, and a move that took it first.
    var onTouch: (() -> Void)?
    var onSwell: ((Bool) -> Void)?
    var onMissed: ((CGSize) -> Void)?
    private var swellWork: DispatchWorkItem?
    private var swollen = false
    static let swellAfter = 0.08
    // Where the finger came down and where it is, each read off the touch itself in its window's space. The recognizer's
    // own location(in: nil) came back turned half round on the open Duo (CI 7347f14: touch 82,783 read 586,168 on a
    // 669 x 951 window, and a finger going up carried the card down), so it isn't used.
    private(set) var from: CGPoint?
    private(set) var now: CGPoint?
    // The view the touch landed on. The recognizer's own view isn't inside the page's scroll views (SwiftUI puts it
    // elsewhere), so the shelf and the scrolls to hold are found from here.
    private(set) weak var touched: UIView?
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if from == nil, let t = touches.first {
            let p = t.location(in: t.window)
            from = p; now = p; touched = t.view
            samples = []; sample(t, event)
            onTouch?()
            let w = DispatchWorkItem { [weak self] in
                guard let self, self.state == .possible else { return }
                self.swollen = true
                self.onSwell?(true)
            }
            swellWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.swellAfter, execute: w)
            HandLog.note(String(format: "lift touch %.0f,%.0f quickUp=%@ shelf=%@", p.x, p.y, quickUp ? "yes" : "no", Self.onShelf(t.view) ? "yes" : "no"))
        }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if let t = touches.first { now = t.location(in: t.window); sample(t, event) }
        // Ruling R4 (gate on b9269a7): no quick-up lift at all. A thumb's fling starts the same way, and a scroll that sends a
        // film is the worst failure. Only the still hold lifts.
        let was = state
        super.touchesMoved(touches, with: event)
        if was == .possible, state == .failed {
            HandLog.note("lift failed: moved before the hold")
            if let f = from, let n = now { onMissed?(CGSize(width: n.x - f.x, height: n.y - f.y)) }
        }
    }
    // Only a scroll that has begun can keep the lift from beginning (moved first, the touch is the scroll's). The card's
    // own press, and SwiftUI's gestures around it, can't: on the shelf films no lift ever began under a held finger
    // (CI 5226eb3). The tap after a lift is the card's to ignore (ShelfHand.handledAt), and the lift cancels the press's
    // touch as it begins.
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool {
        other is UIPanGestureRecognizer && other.view is UIScrollView
    }
    // The scrolls wait for the quick lift to be ruled out (10 pt, or the hold), so an upward drag on a shelf is the hand's
    // and not the page's. The recognizer's own answer, not a delegate's: SwiftUI's gesture bridge owns the delegate.
    // No quick-up (R4): the scrolls never wait on this one.
    override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool { false }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let t = touches.first { now = t.location(in: t.window); sample(t, event) }
        super.touchesEnded(touches, with: event)
    }
    override func reset() {
        super.reset(); from = nil; now = nil; touched = nil; samples = []
        swellWork?.cancel(); swellWork = nil
        if swollen { swollen = false; onSwell?(false) }
    }
    // The finger's own history, by the touches' timestamps (the event's, coalesced moves included), for the speed at
    // release. Timed by when the action ran, the last two moves of a fast flick came with one time and the speed read a
    // quarter of what it was (CI cc2617a: 238 pt in 0.12 s read as 504 pt/s, and the throw sprang back).
    private var samples: [(t: TimeInterval, p: CGPoint)] = []
    private func sample(_ touch: UITouch, _ event: UIEvent?) {
        for c in event?.coalescedTouches(for: touch) ?? [touch] {
            let p = c.location(in: c.window)
            // Two at one time: the later place stands, never a step of zero time.
            if let l = samples.last, c.timestamp - l.t < 0.0005 { samples[samples.count - 1] = (max(l.t, c.timestamp), p); continue }
            samples.append((c.timestamp, p))
        }
        if let last = samples.last { samples.removeAll { last.t - $0.t > 0.2 } }
    }
    // Over the last 50-80 ms before the finger lifted (or the longest stretch there is, if shorter), and the samples used.
    var releaseVelocity: (v: CGSize, used: String) {
        var samples = samples
        // The lift's own sample, at the last move's place a moment after it, is the finger leaving, not stopping: left out
        // when it comes within 50 ms, as UIKit's own pans do.
        if samples.count >= 3, let l = samples.last, l.p == samples[samples.count - 2].p, l.t - samples[samples.count - 2].t < 0.05 { samples.removeLast() }
        guard let last = samples.last else { return (.zero, "none") }
        let window = samples.filter { last.t - $0.t <= 0.08 }
        guard let first = (window.count >= 2 ? window.first : samples.dropLast().last), last.t - first.t > 0.004 else { return (.zero, "one sample") }
        let dt = CGFloat(last.t - first.t)
        let v = CGSize(width: (last.p.x - first.p.x) / dt, height: (last.p.y - first.p.y) / dt)
        let used = samples.filter { $0.t >= first.t }.map { String(format: "%.0f@%.3f", $0.p.y, $0.t - first.t) }.joined(separator: " ")
        return (v, used)
    }
    // The nearest scroll view around it scrolls sideways and not up and down.
    static func onShelf(_ view: UIView?) -> Bool {
        var v = view
        while let s = v {
            if let sv = s as? UIScrollView { return sv.contentSize.width > sv.bounds.width + 1 && sv.contentSize.height <= sv.bounds.height + 1 }
            v = s.superview
        }
        return false
    }
}

// The press that lifts: the system's long press at 0.15 s with 10 pt of slop, so a finger that moves first was scrolling and
// the scroll has it (on a shelf, unless it moved up: LiftPress). It doesn't cancel the item's own tap (a press let go
// without moving is a tap). Once it begins it holds every scroll view above it still (LiftHold).
struct LiftRecognizer: UIGestureRecognizerRepresentable {
    var quickUp = false
    var touched: () -> Void = {}
    var swell: (Bool) -> Void = { _ in }
    var missed: (CGSize) -> Void = { _ in }
    let began: (CGPoint) -> Void
    let moved: (CGSize, CGSize) -> Void
    let ended: (CGSize) -> Void
    final class Coordinator {
        var start: CGPoint = .zero
        var track = VelocityTrack()
        var lifting = false
        // Torn down mid-lift (the view gone with the card in the hand): the held scrolls move again.
        deinit { if lifting { MainActor.assumeIsolated { LiftHold.release() } } }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> LiftPress {
        let g = LiftPress()
        // A still finger, as iOS's own pick-up: the card swells from 0.08 s and is in the hand at 0.2 s, with under 6 pt
        // of travel. Anything that moves first is the scroll's (ruling R1). 0.38 s was a hold he was never told of: a
        // finger that rested briefly saw nothing and the lift failed silently (rework spec 1202, B-01).
        g.minimumPressDuration = 0.2
        g.allowableMovement = 6
        g.cancelsTouchesInView = true
        g.quickUp = quickUp
        g.onTouch = touched; g.onSwell = swell; g.onMissed = missed
        return g
    }
    func updateUIGestureRecognizer(_ g: LiftPress, context: Context) { g.quickUp = quickUp; g.onTouch = touched; g.onSwell = swell; g.onMissed = missed }
    func handleUIGestureRecognizerAction(_ g: LiftPress, context: Context) {
        let c = context.coordinator
        let p = g.now ?? g.location(in: nil)
        let t = CACurrentMediaTime()
        switch g.state {
        case .began:
            HandLog.note("lift press began")
            // From where the finger came down, so a quick lift's first 10 pt are the card's too, point for point.
            c.start = g.from ?? p; c.track.reset(); c.track.add(p, at: t)
            c.lifting = true
            LiftHold.hold(from: g.touched ?? g.view)
            began(c.start)
            if p != c.start { moved(CGSize(width: p.x - c.start.x, height: p.y - c.start.y), c.track.velocity) }
        case .changed:
            c.track.add(p, at: t)
            moved(CGSize(width: p.x - c.start.x, height: p.y - c.start.y), c.track.velocity)
        case .ended, .cancelled, .failed:
            if g.state != .ended { HandLog.note("lift press \(g.state == .cancelled ? "cancelled" : "failed")") }
            c.track.add(p, at: t)
            c.lifting = false
            LiftHold.release()
            let r = g.releaseVelocity
            if g.state == .ended { HandLog.note(String(format: "release speed %.0f,%.0f from y@s: %@", r.v.width, r.v.height, r.used)) }
            ended(g.state == .ended ? r.v : .zero)
        default: break
        }
    }
}
#endif

// The lifted item, drawn over everything where his finger has it.
struct HandOverlay: View {
    var body: some View {
        let hand = Hand.shared
        ZStack {
            if let l = hand.lifted { HandPiece(l: l, c: l.carry ?? hand.liftCarry, home: hand.home != nil) }
            // Built once, unseen, ahead of the first touch (Hand.warm).
            ForEach(hand.warming, id: \.id) { l in HandPiece(l: l, c: l.carry ?? hand.liftCarry, home: false, warm: true).opacity(0).accessibilityHidden(true) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        // A shelf's poster, once Watch has its pictures: the first lift of a launch had 46 to 118 ms of this in it.
        .task {
            for _ in 0..<10 {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let art = BrowseStore.shared(.stremio).rows.first?.items.first?.art, let u = URL(string: art), ImageStore.shared.cached(u) != nil else { continue }
                Hand.shared.warm("card", .init(id: "warm card", art: art, wide: false, rect: CGRect(x: 0, y: 0, width: 126, height: 189)))
                return
            }
        }
    }
}
struct HandPiece: View {
    let l: Hand.Lifted
    let c: Carry
    let home: Bool
    var warm = false
    var body: some View {
        Group {
            if let f = l.face, let b = l.becomes { RowCard(t: c.turn, thrown: c.turned, row: l.rect.size, rowRadius: l.radius ?? 10, card: b, title: l.title, face: f) }
            else if let f = l.face { f.background(Color(hex: 0x1F1A2E)) }
            else if l.art.isEmpty { CoverFallback(title: l.title, tint: Color(hex: 0x3A3152)) }
            else { Art(url: URL(string: l.art)) { $0.resizable().scaledToFill() } placeholder: { CoverWait() } }
        }
        .modifier(LiftedShape(size: l.becomes == nil ? l.rect.size : nil, radius: l.radius ?? (l.wide ? 10 : 8)))
        #if os(iOS)
        .background { if FlickMeter.on, !warm { FlickMeter.Probe().frame(width: l.rect.width, height: l.rect.height) } }
        #endif
        // Kept through the flight (taken off at the release, the render of it went into the flight's first frame).
        .shadow(color: .black.opacity(c.phase == .gone || home ? 0 : 0.5), radius: 18, y: 10)
        .scaleEffect(c.scale)
        .rotationEffect(.degrees(c.tilt))
        .opacity(c.opacity)
        .position(x: l.rect.midX + c.offset.width, y: l.rect.midY + c.offset.height)
    }
}
// A lifted thing cut to its own size and corner; a row that turns into a card cuts itself (RowCard).
private struct LiftedShape: ViewModifier {
    let size: CGSize?
    let radius: CGFloat
    @ViewBuilder func body(content: Content) -> some View {
        if let size { content.frame(width: size.width, height: size.height).clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous)) } else { content }
    }
}
// A stream's row on its way to being the film's card (the title page's own, its size and its corner). In his hand it is the row,
// to the pixel, with the card already there behind it unseen, so nothing is made as he lets go. Thrown, it is the card from the
// flight's first frame, whole and in its own shape, growing to its size as it goes. (Its shape was opened from the row's: for
// 0.1 s a wide strip of the picture with the row's words still in it, gate on r37, stream-throw-sideways 31.38 to 31.44.)
struct RowCard: View, Animatable {
    var t: CGFloat
    let thrown: Bool
    let row: CGSize
    let rowRadius: CGFloat
    let card: Hand.Becomes
    let title: String
    let face: AnyView
    var animatableData: CGFloat { get { t } set { t = newValue } }
    var body: some View {
        let from = ThrowRules.cardFrom(row: row, card: card.size)
        let shape = RoundedRectangle(cornerRadius: card.radius, style: .continuous)
        ZStack {
            Group {
                if card.art.isEmpty { CoverFallback(title: title, tint: Color(hex: 0x3A3152)) }
                else { Art(url: URL(string: card.art)) { $0.resizable().scaledToFill() } placeholder: { CoverWait() } }
            }
            .frame(width: card.size.width, height: card.size.height)
            .clipShape(shape)
            .overlay { shape.strokeBorder(.white.opacity(0.12)) }
            .scaleEffect(from + (1 - from) * t)
            .opacity(thrown ? 1 : 0)
            face.frame(width: row.width, height: row.height).background(Color(hex: 0x1F1A2E))
                .clipShape(RoundedRectangle(cornerRadius: rowRadius, style: .continuous))
                .opacity(thrown ? 0 : 1)
        }
        // One or the other, never a fade between the two.
        .transaction(value: thrown) { $0.animation = nil }
    }
}
