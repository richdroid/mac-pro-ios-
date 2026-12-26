import AppIntents
import SwiftUI
import WidgetKit

// The ringing alarm's card: on the Lock Screen and in the Dynamic Island while a Chumby alarm rings or snoozes, with the
// Chumby's own Snooze and Stop (Richard, 2026-11-14: "i should be able to turn an alarm off from my phone"). Started and
// ended by the Mac's push; the keys run ChumbyRingActions in the app. Drawn in the app's own hand: the octopus, Trebuchet,
// the deep sea under white words, the orange of the app's Stop.
enum RingCardLook {
    static let sea = ChumbyPalette.hex(0x061a3f), navy = ChumbyPalette.hex(0x1f2f5c)
    static let soft = Color.white.opacity(0.72), peach = ChumbyPalette.hex(0xffb38f)
    static func face(_ size: CGFloat, bold: Bool = true) -> Font { .custom("Trebuchet MS", size: size).weight(bold ? .bold : .regular) }
    static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
    // "Ringing", "Snoozed", and for a card nothing has reached in three minutes (12-25; it was half an hour), only what is
    // known: when it rang. A snooze with time
    // left says how long, live, in its own line (RingHeadline): "Snoozed · rings again in 4:32".
    // A press on its way is said once, in the key pressed (gate, 12-12): the line over the name says what the Chumby is
    // doing, which is still ringing (or snoozed) until it answers.
    static func headline(_ s: ChumbyRingAttributes.ContentState, stale: Bool) -> String {
        if stale { return "Rang at \(time(s.rang))" }
        if s.birdsong == true { return "Backup beep" }
        if s.snoozed { return "Snoozed" }
        return "Ringing"
    }
    // A snooze still counting down: when it rings again (nil once that time has come, or with no word of it).
    static func again(_ s: ChumbyRingAttributes.ContentState, stale: Bool) -> Date? {
        guard s.snoozed, !stale, let a = s.again, a > Date() else { return nil }
        return a
    }
    // Under the name, whole or not at all (never cut short): the time it's for and what it plays, then the sound alone.
    static func details(_ s: ChumbyRingAttributes.ContentState, stale: Bool) -> [String] {
        // The birdsong: why it plays, in place of a sound (it has none of its own to name).
        if s.birdsong == true, !stale { return ["Your alarm didn’t ring properly", "The alarm didn’t ring"] }
        let at = s.name.isEmpty || stale ? "" : time(s.rang)
        let forms = [[at, s.sound].filter { !$0.isEmpty }.joined(separator: " · "), s.sound, at].filter { !$0.isEmpty }
        // Each form once (a nameless or stale card has only the sound, twice over): ViewThatFits keys them by their words.
        return forms.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }
}

// The octopus: awake and orange-eyed while it rings, eyes shut through a snooze.
// 12-16 (Richard: "i want the notif that it used to have the shaking chumby octopus"): he shook on the app's ringing page
// (OctoRattle, a frame-by-frame swing). A card can't run anything frame by frame: iOS draws it only when its state changes,
// and animates the change on its own timing (ActivityKit ignores animation modifiers in a Live Activity; the spring here
// is for the app's own drawings of the card). So while it rings the Mac sends a beat every 3 s (push.js ringBeat) and at
// each he rocks across from his foot, one side to the other, ±10°. Asleep (snoozed), on a card with no beats, or with
// Reduce Motion, he stands straight. The Always On Lock Screen doesn't animate: there he just leans one way, then the other.
// On the Lock Screen card he is also the way to the ringing page, where he shakes in full (RingOctoLink).
struct RingOctopus: View {
    let snoozed: Bool
    var color: Color = .white
    var beat: Int? = nil
    @Environment(\.accessibilityReduceMotion) private var still
    static let lean: Double = 10
    static func angle(_ beat: Int?, snoozed: Bool, still: Bool) -> Double {
        guard let b = beat, !snoozed, !still else { return 0 }
        return b.isMultiple(of: 2) ? -lean : lean
    }
    var body: some View {
        OctopusMark(color: color, eyes: RingCardLook.navy, blink: snoozed ? 0.08 : 1)
            .rotationEffect(.degrees(Self.angle(beat, snoozed: snoozed, still: still)), anchor: .bottom)
            // the system's own timing on the Lock Screen; in the app's drawings (and the CI films) the same smooth swing
            .animation(.easeInOut(duration: 0.45), value: beat)
    }
}

// How long until a snooze rings again, counting down by itself, in minutes and seconds (never hours: "0:08:51" was cut to
// "8:…" in the island, 12-03). `width` holds it to the room of its longest form, so it never truncates and never jiggles.
struct RingCountdown: View {
    let until: Date
    var width: CGFloat? = nil
    static func text(_ until: Date) -> Text { Text(timerInterval: Date()...max(until, Date()), countsDown: true, showsHours: false) }
    var body: some View {
        // Drawn only while there is time left. (A card can't redraw itself at the end: if the Mac's word that it rings
        // again is late, the clock rests at 0:00 until it comes.)
        if until > Date() {
            // Its own room when there is room for it; offered less (the island on its side), it shrinks rather than cut.
            Self.text(until).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75).multilineTextAlignment(.center)
                .frame(minWidth: 0, idealWidth: width, maxWidth: width)
        }
    }
    // The room "0:00" (or "00:00" for a snooze of ten minutes or more) takes in Trebuchet MS Bold at `size`, measured
    // (its figures are all one width: 25.5 pt and 32.5 pt at 12 pt), with a point spare.
    static func room(_ until: Date, size: CGFloat) -> CGFloat {
        ((until.timeIntervalSinceNow >= 600 ? 2.71 : 2.125) * size + 1).rounded(.up)
    }
}
// The line over the name: what it is doing, and through a snooze the time left on the same line and baseline as its words
// (12-03: the countdown off to the side sat higher than its label, and its seconds were cut).
struct RingHeadline: View {
    let state: ChumbyRingAttributes.ContentState
    let stale: Bool
    var size: CGFloat = 14
    // Ringing's colour: the card's peach, the island's blue.
    var accent: Color = RingCardLook.peach
    var quiet: Bool { state.snoozed || stale }
    var body: some View {
        if let a = RingCardLook.again(state, stale: stale) {
            ViewThatFits(in: .horizontal) {
                line("Snoozed · rings again in ", a)
                line("Rings again in ", a)
                RingCountdown(until: a).font(RingCardLook.face(size)).foregroundStyle(.white)
            }
        } else {
            Text(RingCardLook.headline(state, stale: stale)).font(RingCardLook.face(size))
                .foregroundStyle(quiet ? RingCardLook.soft : accent).lineLimit(1)
        }
    }
    func line(_ words: String, _ a: Date) -> some View {
        (Text(words).foregroundStyle(RingCardLook.soft) + RingCountdown.text(a).foregroundStyle(.white))
            .font(RingCardLook.face(size)).monospacedDigit().lineLimit(1).fixedSize()
    }
}
// The line under the name: the fullest form that fits whole.
struct RingDetail: View {
    let forms: [String]
    var body: some View {
        if !forms.isEmpty {
            ViewThatFits(in: .horizontal) {
                ForEach(forms, id: \.self) { Text($0).lineLimit(1).fixedSize() }
                Color.clear.frame(width: 1, height: 1)
            }
        }
    }
}

// One key's face: the words in white on the app's gel (12-03, Richard: Snooze "isn't in line with aesthetics, not
// whimsical"). Snooze and Stop are one family: the same slab, gloss and rim, Snooze in the octopus's blue, Stop in orange.
struct RingKeyFace<Label: View>: View {
    let gel: (colors: [UInt32], rim: UInt32)
    let height: CGFloat
    let size: CGFloat
    @ViewBuilder let label: () -> Label
    var body: some View {
        HStack(spacing: 8) { label() }
            .font(RingCardLook.face(size)).foregroundStyle(.white)
            .shadow(color: ChumbyPalette.hex(gel.rim).opacity(0.55), radius: 0.5, y: 1)
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            .background { ChumbyGel(colors: gel.colors, rim: gel.rim, shadow: 3) }
            .contentShape(Capsule())
    }
}

// Snooze and Stop, each a whole gel key: Stop in the app's orange, alone once it's snoozed. On the Lock Screen they are
// 54 pt tall across the card's width (12-02: a thumb half asleep, on a locked phone, must land on one).
// 12-12 (Richard: the snooze "was kind of difficult to press"): each key's touch reaches past its face to the card's
// edges and halfway across the gap between them (`reach`), so the whole lower part of the card is the two keys, and a
// press shows on the key pressed at once ("Snoozing…" in its own face), the other dimmed.
struct RingKeys: View {
    let snoozed: Bool
    var height: CGFloat = 54
    var size: CGFloat = 19
    // The card's "Snoozing…" or "Stopping…" while a press waits on the Chumby. The keys stay pressable: a second press
    // joins the first (RingDesk), and a card whose app was ended mid-press must never be left with dead keys.
    var working: String? = nil
    // Room around the faces that still presses them: the card's own margins, given over to the keys.
    var reach = EdgeInsets()
    static let gap: CGFloat = 10
    enum Kind { case snooze, stop }
    var pressed: Kind? { working.map { $0.hasPrefix("Snooz") ? .snooze : .stop } }
    // The CI gallery draws the card in a plain app, where the Lock Screen's intent keys have nothing to run in.
    #if GALLERY
    func key<L: View>(_ intent: some AppIntent, @ViewBuilder _ label: () -> L) -> some View { Button {} label: { label() } }
    #else
    func key<L: View>(_ intent: some AppIntent, @ViewBuilder _ label: () -> L) -> some View { Button(intent: intent) { label() } }
    #endif
    // A face with its reach, all of it the key's touch.
    func reached<V: View>(_ face: V, first: Bool, last: Bool) -> some View {
        face.padding(EdgeInsets(top: reach.top, leading: first ? reach.leading : Self.gap / 2, bottom: reach.bottom, trailing: last ? reach.trailing : Self.gap / 2))
            .contentShape(Rectangle())
            #if GALLERY
            // CI only: each key's whole touch outlined, so the shots show where a thumb lands.
            .overlay { if showReach { Rectangle().strokeBorder(Color.yellow, style: StrokeStyle(lineWidth: 1, dash: [4, 3])).background(Color.yellow.opacity(0.12)) } }
            #endif
    }
    #if GALLERY
    @Environment(\.ringShowReach) private var showReach
    #endif
    // The key not pressed waits: its colour drained rather than darkened, so it reads as waiting, not broken (gate, 12-12).
    func waiting(_ k: Kind) -> Bool { pressed != nil && pressed != k }
    var body: some View {
        HStack(spacing: 0) {
            if !snoozed {
                key(ChumbyRingSnoozeIntent()) {
                    reached(RingKeyFace(gel: ChumbyGel.snooze, height: height, size: size) {
                        if pressed == .snooze { Text(working ?? "Snoozing…") } else {
                            RingSnoozeMark(size: size * 1.05)
                            Text("Snooze")
                        }
                    }.saturation(waiting(.snooze) ? 0.15 : 1).opacity(waiting(.snooze) ? 0.6 : 1), first: true, last: false)
                }
                .buttonStyle(.plain)
            }
            key(ChumbyRingStopIntent()) {
                reached(RingKeyFace(gel: ChumbyGel.stop, height: height, size: size) {
                    if pressed == .stop { Text(working ?? "Stopping…") } else {
                        Image(systemName: "stop.fill").font(.system(size: size * 0.8, weight: .bold))
                        Text("Stop")
                    }
                }.saturation(waiting(.stop) ? 0.15 : 1).opacity(waiting(.stop) ? 0.6 : 1), first: snoozed, last: true)
            }
            .buttonStyle(.plain)
        }
    }
}

#if GALLERY
private struct RingShowReachKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var ringShowReach: Bool { get { self[RingShowReachKey.self] } set { self[RingShowReachKey.self] = newValue } } }
#endif

struct RingLockCard: View {
    let state: ChumbyRingAttributes.ContentState
    let stale: Bool
    // The card's margins (16 at the sides, 14 top and bottom); below the words they belong to the keys' touch (RingKeys.reach).
    static let side: CGFloat = 16, edge: CGFloat = 14
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                RingOctoLink { RingOctopus(snoozed: state.snoozed || stale, beat: stale ? nil : state.beat).frame(width: 52) }
                VStack(alignment: .leading, spacing: 1) {
                    // Through a snooze, the time left on this line, live to the second (12-03).
                    RingHeadline(state: state, stale: stale, size: 14)
                    // The name whole, never an ellipsis, inside the card's 160 pt (gate, 12-02): on one line with the line
                    // under it; a name that needs two lines takes the room of the line under it.
                    ViewThatFits(in: .horizontal) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(state.title).font(RingCardLook.face(22)).foregroundStyle(.white).lineLimit(1).fixedSize()
                            // judged by the name alone: the line under it finds its own fullest form in the room there
                            // (CI a40b22a: measured with it, a snoozed card lost its sound beside the countdown)
                            under.frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(state.title).font(RingCardLook.face(22)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.7)
                            // a press that didn't land is never dropped for room
                            if state.problem != nil { under }
                        }
                    }
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, Self.side).padding(.top, Self.edge)
            // The birdsong has Stop only, as a snooze has: there is nothing to snooze. So has a card nothing has reached for
            // three minutes (12-25): it says when it rang, not that it rings, and Stop still goes to the Chumby, which
            // answers whether anything rings; on "nothing" the card goes.
            RingKeys(snoozed: state.snoozed || state.birdsong == true || stale, working: state.working, reach: EdgeInsets(top: 10, leading: Self.side, bottom: Self.edge, trailing: Self.side))
        }
        // Under everything, the whole card: a touch that misses the keys does nothing (ChumbyRingCardIntent), where iOS
        // would open the app and ask for Face ID.
        .background { RingCardCatch() }
    }
}
extension RingLockCard {
    // Under the name: a press that didn't land, in the warn colour, in place of the time and sound while it stands (so
    // the card stays inside 160 pt: gate, 12-02); else the time and what it plays.
    @ViewBuilder var under: some View {
        if let p = state.problem {
            Label(p, systemImage: "exclamationmark.circle.fill").font(RingCardLook.face(14, bold: false))
                .foregroundStyle(ChumbyPalette.warn(true)).lineLimit(1).minimumScaleFactor(0.8)
        } else {
            RingDetail(forms: RingCardLook.details(state, stale: stale)).font(RingCardLook.face(14, bold: false)).foregroundStyle(RingCardLook.soft)
        }
    }
}
// The octopus on the Lock Screen card opens the app's ringing page, where he shakes in full (12-16). Only the octopus: a
// touch elsewhere off the keys still opens nothing (12-02: near misses asked for Face ID). Opening the app from the Lock
// Screen asks for Face ID, as it must.
struct RingOctoLink<Content: View>: View {
    @ViewBuilder let content: () -> Content
    #if GALLERY || !os(iOS)
    var body: some View { content() }
    #else
    var body: some View {
        if let u = ChumbyRingActivityWidget.opens {
            Link(destination: u) { content().padding(6).contentShape(Rectangle()).padding(-6) }
                .accessibilityLabel("Open the ringing alarm")
        } else { content() }
    }
    #endif
}
struct RingCardCatch: View {
    #if GALLERY
    var body: some View { Color.clear }
    #else
    var body: some View {
        Button(intent: ChumbyRingCardIntent()) { Color.clear.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
    }
    #endif
}

// The Dynamic Island's pieces, one view each, so the CI gallery films these very views (it can't show the real island).
// The whole island is the octopus's blue (11-22); the Stop key keeps its orange.
struct RingIslandCenter: View {
    let state: ChumbyRingAttributes.ContentState
    let stale: Bool
    var body: some View {
        VStack(spacing: 2) {
            RingHeadline(state: state, stale: stale, size: 13, accent: ChumbyPalette.ring)
            Text(state.title).font(RingCardLook.face(18)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center)
        }
    }
}
struct RingIslandBottom: View {
    let state: ChumbyRingAttributes.ContentState
    let stale: Bool
    var body: some View {
        VStack(spacing: 8) {
            if let p = state.problem {
                Text(p).font(RingCardLook.face(13, bold: false)).foregroundStyle(ChumbyPalette.warn(true)).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            RingKeys(snoozed: state.snoozed || state.birdsong == true || stale, height: 44, size: 17, working: state.working, reach: EdgeInsets(top: 4, leading: 0, bottom: 2, trailing: 0))
        }
    }
}
struct RingCompactLeading: View {
    let quiet: Bool
    var beat: Int? = nil
    var body: some View { RingOctopus(snoozed: quiet, color: quiet ? .white : ChumbyPalette.ring, beat: beat).frame(width: 24, height: 22) }
}
// Through a snooze, the time left in minutes and seconds, in a box made for "0:00" (12 pt fits the island on its side, as
// the Duo shows it open upright, where 14 pt in a loose frame was cut to "8:…"); ringing, the alarm's waves.
struct RingCompactTrailing: View {
    let state: ChumbyRingAttributes.ContentState
    let stale: Bool
    static let size: CGFloat = 12
    var body: some View {
        if let a = RingCardLook.again(state, stale: stale) {
            RingCountdown(until: a, width: RingCountdown.room(a, size: Self.size)).font(RingCardLook.face(Self.size)).foregroundStyle(.white)
        } else {
            Image(systemName: "alarm.waves.left.and.right.fill").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(state.snoozed || stale ? RingCardLook.soft : ChumbyPalette.ring)
        }
    }
}
struct RingMinimal: View {
    let quiet: Bool
    var beat: Int? = nil
    var body: some View { RingOctopus(snoozed: quiet, color: quiet ? .white : ChumbyPalette.ring, beat: beat).frame(width: 22, height: 20) }
}

#if os(iOS)
struct ChumbyRingActivityWidget: Widget {
    static let opens = URL(string: "chumbyapp://ring")
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ChumbyRingAttributes.self) { context in
            // No link on the Lock Screen card (12-02): its keys work locked, and any other touch is caught by RingCardCatch.
            RingLockCard(state: context.state, stale: context.isStale)
                .activityBackgroundTint(RingCardLook.sea.opacity(0.82))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let s = context.state, stale = context.isStale, quiet = s.snoozed || stale
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    RingOctopus(snoozed: quiet, beat: stale ? nil : s.beat).frame(width: 40).padding(.leading, 4)
                }
                // The time left sits in the line over the name, on its baseline (12-03): nothing off to the trailing side.
                DynamicIslandExpandedRegion(.center) { RingIslandCenter(state: s, stale: stale) }
                DynamicIslandExpandedRegion(.bottom) { RingIslandBottom(state: s, stale: stale) }
            } compactLeading: {
                RingCompactLeading(quiet: quiet, beat: stale ? nil : s.beat)
            } compactTrailing: {
                RingCompactTrailing(state: s, stale: stale)
            } minimal: {
                RingMinimal(quiet: quiet, beat: stale ? nil : s.beat)
            }
            .keylineTint(ChumbyPalette.ring)
            .widgetURL(Self.opens)
        }
    }
}
#endif
