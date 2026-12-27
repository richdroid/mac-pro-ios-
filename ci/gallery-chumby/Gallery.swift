import SwiftUI
import WidgetKit
// Widgets at real sizes for the cloud build's screenshots. Never shipped. Four screens (-page 0, 1, 2, 3), so nothing sits
// below the capture: the Home Screen widgets, then Your Chumby in each state, then tinted and Lock Screen renders, then
// Your Chumby on a clear Home Screen as his phone draws it.
func card<C: View>(_ w: CGFloat, _ h: CGFloat, sea: Bool = true, @ViewBuilder _ c: () -> C) -> some View {
    c().padding(16).frame(width: w, height: h)
        .environment(\.colorScheme, .dark).foregroundStyle(sea ? ChumbyPalette.ink(true) : .white)
        .background { if sea { SeaFor() } else { Color.white.opacity(0.16) } }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
}
// A Lock Screen accessory at its real size, on a dark wallpaper, flattened as the Lock Screen draws it.
func accessory<C: View>(_ w: CGFloat, _ h: CGFloat, @ViewBuilder _ c: () -> C) -> some View {
    c().frame(width: w, height: h).foregroundStyle(.white).environment(\.widgetRenderingMode, .vibrant).environment(\.colorScheme, .dark)
}
// A clear or tinted Home Screen as the system draws it, at its harshest: every colour to white, keeping only how opaque
// it is. The app can't flatten a render the way the Home Screen does, so the tinted shots looked fine while his phone
// showed a blank white night button (2026-11-05); this shows what's left once the colours are gone.
extension View { func flattened() -> some View { self.colorMultiply(.black).colorInvert() } }
@main struct GalleryApp: App {
    let e = ChumbyProvider.sample
    var off: ChumbyEntry { ChumbyEntry(date: Date()) }
    var skipped: ChumbyEntry {
        var s = ChumbyProvider.sample
        s.skipped = SkippedAlarm(name: "Work", at: (s.nextAt ?? Date()).timeIntervalSince1970, when: "weekday")
        s.nextAt = s.nextAt.map { Calendar.current.date(byAdding: .day, value: 1, to: $0) ?? $0 }
        return s
    }
    var night: ChumbyEntry { var s = skipped; s.sys.night = 1; return s }
    var nightOnly: ChumbyEntry { var s = ChumbyProvider.sample; s.sys.night = 1; return s }
    var playing: ChumbyEntry { var s = ChumbyProvider.sample; s.playing = true; return s }
    var lost: ChumbyEntry { var s = ChumbyEntry(date: Date()); s.lastSeen = Date().addingTimeInterval(-25 * 60); return s }
    func ringCard(_ s: ChumbyRingAttributes.ContentState, stale: Bool = false) -> some View {
        // At its true height (never squeezed by the page: gate, 12-02), with iOS's 160 pt drawn beside it.
        RingLockCard(state: s, stale: stale).frame(width: 370).fixedSize(horizontal: false, vertical: true)
            .background(RingCardLook.sea.opacity(0.82), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(alignment: .topTrailing) { Rectangle().fill(Color.red.opacity(0.8)).frame(width: 3, height: 160).offset(x: 8) }
    }
    // The Dynamic Island, from the widget's own region views (RingIslandCenter, RingCompactTrailing, ...), laid out as iOS
    // lays them: expanded, compact (across the top, and on its side as the Duo shows it open upright, where the trailing
    // region is about 26 pt wide: Richard's 12-03 screenshot, "8:…"), and minimal.
    func island(_ s: ChumbyRingAttributes.ContentState) -> some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                RingOctopus(snoozed: s.snoozed, beat: s.beat).frame(width: 40).padding(.leading, 4)
                RingIslandCenter(state: s, stale: false).frame(maxWidth: .infinity)
                Color.clear.frame(width: 44, height: 1)
            }
            RingIslandBottom(state: s, stale: false)
        }
        .padding(.horizontal, 18).padding(.vertical, 16).frame(width: 370)
        .background(.black, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
    }
    func compact(_ s: ChumbyRingAttributes.ContentState) -> some View {
        HStack(spacing: 0) {
            RingCompactLeading(quiet: s.snoozed, beat: s.beat)
            Spacer(minLength: 126)
            RingCompactTrailing(state: s, stale: false).fixedSize()
        }
        .padding(.horizontal, 12).frame(height: 37).fixedSize()
        .background(.black, in: Capsule())
    }
    // On its side: 37 pt across, the leading region over the trailing one, each in the room the island gives it.
    func side(_ s: ChumbyRingAttributes.ContentState) -> some View {
        VStack(spacing: 0) {
            RingCompactLeading(quiet: s.snoozed).frame(height: 30)
            Spacer(minLength: 44)
            RingCompactTrailing(state: s, stale: false).frame(width: 26, height: 22).clipped()
        }
        .padding(.vertical, 12).frame(width: 37).fixedSize(horizontal: true, vertical: true)
        .background(.black, in: Capsule())
    }
    func minimal(_ s: ChumbyRingAttributes.ContentState) -> some View {
        HStack(spacing: 8) {
            Capsule().fill(.black).frame(width: 126, height: 37)
            RingMinimal(quiet: s.snoozed, beat: s.beat).frame(width: 37, height: 37).background(.black, in: Circle())
        }
    }
    var page: Int { UserDefaults.standard.integer(forKey: "page") }
    var body: some Scene { WindowGroup {
        if UserDefaults.standard.bool(forKey: "sheets") { ChumbySheets() } else {
        VStack(spacing: 14) {
            switch page {
            case 1:
                card(338, 158) { RemoteBody(entry: e) }
                card(338, 158) { RemoteBody(entry: night) }
                card(338, 158) { RemoteBody(entry: playing) }
                card(338, 158) { RemoteBody(entry: lost) }
            case 3:
                // His Home Screen (2026-11-05): a pink clear-mode wallpaper. Day, night (lit button) and night with a skip.
                card(338, 158, sea: false) { RemoteBody(entry: e).flattened() }.environment(\.widgetRenderingMode, .accented)
                card(338, 158, sea: false) { RemoteBody(entry: nightOnly).flattened() }.environment(\.widgetRenderingMode, .accented)
                card(338, 158, sea: false) { RemoteBody(entry: night).flattened() }.environment(\.widgetRenderingMode, .accented)
            case 2:
                // A tinted (clear) Home Screen flattens every colour to one tone over the wallpaper.
                HStack(spacing: 14) {
                    card(158, 158, sea: false) { AlarmBody(family: .systemSmall, entry: e) }.environment(\.widgetRenderingMode, .accented)
                    card(158, 158, sea: false) { AlarmBody(family: .systemSmall, entry: skipped) }.environment(\.widgetRenderingMode, .accented)
                }
                card(338, 158, sea: false) { RemoteBody(entry: e) }.environment(\.widgetRenderingMode, .accented)
                HStack(spacing: 14) {
                    accessory(76, 76) { AlarmBody(family: .accessoryCircular, entry: e) }
                    accessory(170, 76) { AlarmBody(family: .accessoryRectangular, entry: e) }
                }
                HStack(spacing: 14) {
                    accessory(76, 76) { AlarmBody(family: .accessoryCircular, entry: skipped) }
                    accessory(170, 76) { AlarmBody(family: .accessoryRectangular, entry: skipped) }
                }
                accessory(300, 24) { AlarmBody(family: .accessoryInline, entry: e) }
            case 4:
                // The ringing alarm's Lock Screen card as iOS frames it: ringing, snoozed, a Stop that didn't land, an alarm
                // with no name, and one nothing has reached in three minutes.
                ringCard(.init(name: "Work", sound: "Pandora: Today’s Hits", at: Date().timeIntervalSince1970 - 40, snoozed: false))
                ringCard(.init(name: "Work", sound: "Pandora: Today’s Hits", at: Date().timeIntervalSince1970 - 120, snoozed: true, until: Date().timeIntervalSince1970 + 431))
                ringCard(.init(name: "Work", sound: "Pandora: Today’s Hits", at: Date().timeIntervalSince1970 - 40, snoozed: false, problem: "Didn’t stop. Try again."))
                // 12-25: no way to the Chumby answered a Stop; and a card nothing has reached for three minutes, with its Stop.
                ringCard(.init(name: "Work", sound: "Pandora: Today’s Hits", at: Date().timeIntervalSince1970 - 40, snoozed: false, problem: "Can’t reach the Chumby. Stop it there.", working: "Stopping…"))
            case 7:
                // The rest of page 4, so every card is whole on screen: a long name ringing and snoozed, no name, and stale.
                ringCard(.init(name: "Morning shift at the shop", sound: "Pandora: Today’s Hits Radio", at: Date().timeIntervalSince1970 - 40, snoozed: false))
                ringCard(.init(name: "Morning shift at the shop", sound: "Pandora: Today’s Hits Radio", at: Date().timeIntervalSince1970 - 120, snoozed: true, until: Date().timeIntervalSince1970 + 431))
                ringCard(.init(name: "", sound: "Beep", at: Date().timeIntervalSince1970 - 40, snoozed: false))
                ringCard(.init(name: "Work", sound: "Pandora: Today’s Hits", at: Date().timeIntervalSince1970 - 2400, snoozed: false), stale: true)
            case 5:
                // The Dynamic Island in every state, ringing and snoozed: expanded, compact, on its side, minimal.
                let ringing = ChumbyRingAttributes.ContentState(name: "CR Shift: Screener", sound: "Here’s Where The Story Ends Radio", at: Date().timeIntervalSince1970 - 40, snoozed: false)
                let snoozed = ChumbyRingAttributes.ContentState(name: "CR Shift: Screener", sound: "Here’s Where The Story Ends Radio", at: Date().timeIntervalSince1970 - 120, snoozed: true, until: Date().timeIntervalSince1970 + 531)
                let long = ChumbyRingAttributes.ContentState(name: "Work", sound: "Beep", at: Date().timeIntervalSince1970 - 120, snoozed: true, until: Date().timeIntervalSince1970 + 14 * 60 + 5)
                island(ringing)
                island(snoozed)
                HStack(alignment: .top, spacing: 18) {
                    VStack(spacing: 12) { compact(ringing); compact(snoozed); compact(long); minimal(ringing); minimal(snoozed) }
                    side(ringing); side(snoozed); side(long)
                }
            case 6:
                // A press on its way and its answers (RingDesk, 11-18): Stopping… and Snoozing… with the keys dimmed but live,
                // a press the Chumby hasn't confirmed, and the snooze by the Chumby's own time.
                ringCard(.init(name: "Work", sound: "Pandora: Today’s Hits", at: Date().timeIntervalSince1970 - 40, snoozed: false, working: "Stopping…"))
                ringCard(.init(name: "Work", sound: "Pandora: Today’s Hits", at: Date().timeIntervalSince1970 - 40, snoozed: false, working: "Snoozing…"))
                ringCard(.init(name: "Work", sound: "Pandora: Today’s Hits", at: Date().timeIntervalSince1970 - 40, snoozed: false, problem: "Sent. The Chumby hasn’t confirmed yet."))
                ringCard(.init(name: "Work", sound: "Pandora: Today’s Hits", at: Date().timeIntervalSince1970 - 60, snoozed: true, until: Date().timeIntervalSince1970 + 538))
            case 8:
                // 12-12: a press shows on the key pressed at once ("Snoozing…" in its face, the other dimmed), and each key's
                // touch (outlined) reaches to the card's edges, so the lower part of the card is all keys.
                let t = Date().timeIntervalSince1970
                ringCard(.init(name: "CR Shift: Screener", sound: "Here’s Where The Story Ends Radio", at: t - 40, snoozed: false)).environment(\.ringShowReach, true)
                ringCard(.init(name: "CR Shift: Screener", sound: "Here’s Where The Story Ends Radio", at: t - 40, snoozed: false, working: "Snoozing…"))
                ringCard(.init(name: "CR Shift: Screener", sound: "Here’s Where The Story Ends Radio", at: t - 600, snoozed: true, until: t + 431, working: "Stopping…"))
                island(.init(name: "CR Shift: Screener", sound: "Here’s Where The Story Ends Radio", at: t - 40, snoozed: false, working: "Snoozing…")).environment(\.ringShowReach, true)
            case 9:
                // Filmed: a press as it goes on the card and the island, ringing → Snoozing… → snoozed by the Chumby's time.
                RingPressFilm(card: { ringCard($0) }, island: { island($0) })
            case 10:
                // 12-16, filmed: his whole ring as the card and the island get it from the Mac, at its real pace: the octopus
                // beating every 3 s while it rings, Snooze pressed, asleep through the snooze, ringing again, Stop, gone.
                RingOctoFilm(card: { ringCard($0) }, island: { island($0) }, compact: { compact($0) }, minimal: { minimal($0) })
            default:
                HStack(spacing: 14) { card(158, 158) { AlarmBody(family: .systemSmall, entry: e) }; card(158, 158) { AlarmBody(family: .systemSmall, entry: skipped) } }
                HStack(spacing: 14) { card(158, 158) { AlarmBody(family: .systemSmall, entry: lost) }; card(158, 158) { BuddyBody(entry: e) } }
                card(338, 158) { ChumbyStatusBody(family: .systemMedium, entry: e) }
                HStack(spacing: 14) { card(158, 158) { ChumbyStatusBody(family: .systemSmall, entry: e) }; card(158, 158) { ChumbyStatusBody(family: .systemSmall, entry: lost) } }
            }
        }
        .padding(10).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(page >= 4 ? AnyShapeStyle(LinearGradient(colors: [Color(red: 0.16, green: 0.2, blue: 0.34), Color(red: 0.05, green: 0.06, blue: 0.12)], startPoint: .top, endPoint: .bottom)) : page == 3 ? AnyShapeStyle(LinearGradient(colors: [Color(red: 0.86, green: 0.55, blue: 0.72), Color(red: 0.72, green: 0.42, blue: 0.62)], startPoint: .top, endPoint: .bottom)) : page == 2 ? AnyShapeStyle(LinearGradient(colors: [Color(red: 0.12, green: 0.2, blue: 0.35), Color(red: 0.35, green: 0.25, blue: 0.4)], startPoint: .top, endPoint: .bottom)) : AnyShapeStyle(Color(white: 0.8)))
        }
    } }
}

// Page 9: the card and the island through a press, in the time it takes on his Chumby (12-12: the Chumby answers in 4 to 6 s).
struct RingPressFilm<C: View, I: View>: View {
    let card: (ChumbyRingAttributes.ContentState) -> C
    let island: (ChumbyRingAttributes.ContentState) -> I
    @State private var phase = 0
    var state: ChumbyRingAttributes.ContentState {
        let t = Date().timeIntervalSince1970
        switch phase {
        case 1: return .init(name: "CR Shift: Screener", sound: "Here’s Where The Story Ends Radio", at: t - 40, snoozed: false, working: "Snoozing…")
        case 2: return .init(name: "CR Shift: Screener", sound: "Here’s Where The Story Ends Radio", at: t - 46, snoozed: true, until: t + 540)
        case 3: return .init(name: "CR Shift: Screener", sound: "Here’s Where The Story Ends Radio", at: t - 50, snoozed: true, until: t + 536, working: "Stopping…")
        default: return .init(name: "CR Shift: Screener", sound: "Here’s Where The Story Ends Radio", at: t - 40, snoozed: false)
        }
    }
    var body: some View {
        VStack(spacing: 14) { card(state); island(state) }
            .task {
                for (p, wait) in [(0, 2.5), (1, 5.0), (2, 3.5), (3, 4.0), (0, 2.0)] {
                    phase = p
                    try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                }
            }
    }
}

// Page 10 (12-16): the ring from its first second to its end, with the Mac's beats. Each beat is a new state, exactly what a
// beat push is to the card, so what moves here is what iOS animates on his Lock Screen. A caption says each step.
struct RingOctoFilm<C: View, I: View, K: View, M: View>: View {
    let card: (ChumbyRingAttributes.ContentState) -> C
    let island: (ChumbyRingAttributes.ContentState) -> I
    let compact: (ChumbyRingAttributes.ContentState) -> K
    let minimal: (ChumbyRingAttributes.ContentState) -> M
    @State private var s = ChumbyRingAttributes.ContentState(name: "CR Shift: Screener", sound: "Step On Me Radio", at: Date().timeIntervalSince1970, snoozed: false)
    @State private var up = false
    @State private var step = "Waiting for 3:25"
    var body: some View {
        VStack(spacing: 14) {
            Text(step).font(.system(size: 15, weight: .semibold, design: .monospaced)).foregroundStyle(.white.opacity(0.8))
            if up {
                card(s).transition(.opacity)
                island(s).transition(.opacity)
                HStack(spacing: 16) { compact(s); minimal(s) }.transition(.opacity)
            }
            Spacer(minLength: 0)
        }
        .animation(.easeOut(duration: 0.3), value: up)
        .task {
            func wait(_ t: Double) async { try? await Task.sleep(nanoseconds: UInt64(t * 1_000_000_000)) }
            let t0 = Date().timeIntervalSince1970
            await wait(1.5)
            step = "3:25:03  the card starts"; up = true
            await wait(2.5)
            // ringing: beats every 3.5 s (push.js RING_BEAT, 3 s)
            for n in 1...5 { s.beat = n; step = "ringing  beat \(n)"; await wait(3.0) }
            step = "Snooze pressed"; s.working = "Snoozing…"; s.beat = nil
            await wait(2.2)
            step = "snoozed (the Chumby's time)"; s.working = nil; s.snoozed = true; s.until = Date().timeIntervalSince1970 + 540; s.snooze = 9
            await wait(5)
            step = "ringing again"; s.snoozed = false; s.until = nil; s.at = t0
            for n in 1...4 { s.beat = n; await wait(3.0) }
            step = "Stop pressed"; s.working = "Stopping…"; s.beat = nil
            await wait(2.2)
            step = "over: the card ends"; up = false
            await wait(3)
        }
    }
}
