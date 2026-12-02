import AppIntents
import SwiftUI
import WidgetKit

// The ringing alarm's card: on the Lock Screen and in the Dynamic Island while a Chumby alarm rings or snoozes, with the
// Chumby's own Snooze and Stop (Richard, 2026-11-14: "i should be able to turn an alarm off from my phone"). Started and
// ended by the Mac's push; the keys run ChumbyRingActions in the app. Drawn in the app's own hand: the octopus, Trebuchet,
// the deep sea under white words, the orange of the app's Stop.
enum RingCardLook {
    static let sea = ChumbyPalette.hex(0x061a3f), navy = ChumbyPalette.hex(0x1f2f5c)
    static let soft = Color.white.opacity(0.72)
    static func face(_ size: CGFloat, bold: Bool = true) -> Font { .custom("Trebuchet MS", size: size).weight(bold ? .bold : .regular) }
    static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
    // "Ringing", "Snoozed until 2:49 PM", and for a card nothing has reached in a long while, only what is known.
    // Each time is said once: a snooze's end is the countdown beside it, and a stale card's time is its headline.
    static func headline(_ s: ChumbyRingAttributes.ContentState, stale: Bool) -> String {
        if stale { return "Rang at \(time(s.rang))" }
        if let w = s.working { return w }
        // The countdown beside it is a length, never a clock time: "Snoozed" over a bare "7:02" read as 7:02 (gate, 11-17).
        if s.snoozed { return s.until.map { Date(timeIntervalSince1970: $0) > Date() } == true ? "Snoozed, rings in" : "Snoozed" }
        return "Ringing"
    }
    // Under the name, whole or not at all (never cut short): the time it's for and what it plays, then the sound alone.
    static func details(_ s: ChumbyRingAttributes.ContentState, stale: Bool) -> [String] {
        let at = s.name.isEmpty || stale ? "" : time(s.rang)
        let forms = [[at, s.sound].filter { !$0.isEmpty }.joined(separator: " · "), s.sound, at].filter { !$0.isEmpty }
        // Each form once (a nameless or stale card has only the sound, twice over): ViewThatFits keys them by their words.
        return forms.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }
}

// The octopus: awake and orange-eyed while it rings, eyes shut through a snooze.
struct RingOctopus: View {
    let snoozed: Bool
    var color: Color = .white
    var body: some View { OctopusMark(color: color, eyes: RingCardLook.navy, blink: snoozed ? 0.08 : 1) }
}

// How long until a snooze rings again, counting down by itself.
struct RingCountdown: View {
    let until: Date
    var body: some View {
        // Drawn only while there is time left. (A card can't redraw itself at the end: if the Mac's word that it rings
        // again is late, the clock rests at 0:00 until it comes.)
        if until > Date() {
            Text(timerInterval: Date()...until, countsDown: true).monospacedDigit().multilineTextAlignment(.trailing)
        }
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

// Snooze and Stop, each a whole capsule: Stop in the app's orange, alone once it's snoozed. On the Lock Screen they are
// 54 pt tall across the card's width (12-02: a thumb half asleep, on a locked phone, must land on one).
struct RingKeys: View {
    let snoozed: Bool
    var height: CGFloat = 54
    var size: CGFloat = 19
    // A key pressed and not yet answered: both dim, so the press is seen to have landed. They stay pressable: a second
    // press joins the first (RingDesk), and a card whose app was ended mid-press must never be left with dead keys.
    var working = false
    var body: some View { keys.opacity(working ? 0.45 : 1) }
    // The CI gallery draws the card in a plain app, where the Lock Screen's intent keys have nothing to run in.
    #if GALLERY
    func key<L: View>(_ intent: some AppIntent, @ViewBuilder _ label: () -> L) -> some View { Button {} label: { label() } }
    #else
    func key<L: View>(_ intent: some AppIntent, @ViewBuilder _ label: () -> L) -> some View { Button(intent: intent) { label() } }
    #endif
    var keys: some View {
        HStack(spacing: 10) {
            if !snoozed {
                key(ChumbyRingSnoozeIntent()) {
                    Label("Snooze", systemImage: "water.waves").font(RingCardLook.face(size)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: height)
                        .background(Color.white.opacity(0.2), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            key(ChumbyRingStopIntent()) {
                Label("Stop", systemImage: "stop.fill").font(RingCardLook.face(size)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: height)
                    .background(ChumbyPalette.orange, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }
}

struct RingLockCard: View {
    let state: ChumbyRingAttributes.ContentState
    let stale: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                RingOctopus(snoozed: state.snoozed || stale).frame(width: 44)
                VStack(alignment: .leading, spacing: 1) {
                    Text(RingCardLook.headline(state, stale: stale)).font(RingCardLook.face(14))
                        .foregroundStyle(state.snoozed || stale ? RingCardLook.soft : ChumbyPalette.hex(0xffb38f))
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
                            if state.problem != nil, !stale { under }
                        }
                    }
                }
                Spacer(minLength: 4)
                if state.snoozed, !stale, let again = state.again {
                    RingCountdown(until: again).font(RingCardLook.face(22)).foregroundStyle(.white).frame(maxWidth: 76)
                }
            }
            // A card nothing has reached in half an hour can't say what the Chumby is doing: no keys that may do nothing.
            if !stale { RingKeys(snoozed: state.snoozed, working: state.working != nil) }
        }
        // The card's 160 pt: the taller keys take the room from the edges.
        .padding(.horizontal, 16).padding(.vertical, 14)
        // Under everything, the whole card: a touch that misses the keys does nothing (ChumbyRingCardIntent), where iOS
        // would open the app and ask for Face ID.
        .background { RingCardCatch() }
    }
}
extension RingLockCard {
    // Under the name: a press that didn't land, in the warn colour, in place of the time and sound while it stands (so
    // the card stays inside 160 pt: gate, 12-02); else the time and what it plays.
    @ViewBuilder var under: some View {
        if let p = state.problem, !stale {
            Label(p, systemImage: "exclamationmark.circle.fill").font(RingCardLook.face(14, bold: false))
                .foregroundStyle(ChumbyPalette.warn(true)).lineLimit(1).minimumScaleFactor(0.8)
        } else {
            RingDetail(forms: RingCardLook.details(state, stale: stale)).font(RingCardLook.face(14, bold: false)).foregroundStyle(RingCardLook.soft)
        }
    }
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
            let s = context.state, quiet = s.snoozed || context.isStale
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    RingOctopus(snoozed: quiet).frame(width: 40).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 1) {
                        Text(RingCardLook.headline(s, stale: context.isStale)).font(RingCardLook.face(13))
                            .foregroundStyle(quiet ? RingCardLook.soft : ChumbyPalette.hex(0xffb38f)).lineLimit(1)
                        Text(s.title).font(RingCardLook.face(18)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if s.snoozed, !context.isStale, let again = s.again {
                        RingCountdown(until: again).font(RingCardLook.face(17)).foregroundStyle(.white).frame(maxWidth: 60).padding(.trailing, 4)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        if let p = s.problem, !context.isStale {
                            Text(p).font(RingCardLook.face(13, bold: false)).foregroundStyle(ChumbyPalette.warn(true)).fixedSize(horizontal: false, vertical: true)
                        }
                        if !context.isStale { RingKeys(snoozed: s.snoozed, height: 42, size: 17, working: s.working != nil) }
                    }
                    .padding(.top, 4)
                }
            } compactLeading: {
                RingOctopus(snoozed: quiet, color: quiet ? .white : ChumbyPalette.ring).frame(width: 24, height: 22)
            } compactTrailing: {
                if s.snoozed, !context.isStale, let again = s.again {
                    RingCountdown(until: again).font(RingCardLook.face(14)).foregroundStyle(.white).frame(maxWidth: 44)
                } else {
                    Image(systemName: "alarm.waves.left.and.right.fill").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(quiet ? RingCardLook.soft : ChumbyPalette.ring)
                }
            } minimal: {
                RingOctopus(snoozed: quiet, color: quiet ? .white : ChumbyPalette.ring).frame(width: 22, height: 20)
            }
            .keylineTint(ChumbyPalette.ring)
            .widgetURL(Self.opens)
        }
    }
}
#endif
