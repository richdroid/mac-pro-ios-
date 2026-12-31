import SwiftUI
import CoreImage
import ImageIO
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Small pieces every tab uses
// A failure, at the control it belongs to.
// `dismiss`: for a note that stays until it's put away (one about tonight's alarm must not clear itself while the phone
// is locked), the ✕ that does it, as on a change that didn't reach the Chumby (MarkNote).
struct FailNote: View {
    @Environment(\.colorScheme) private var scheme
    let text: String
    var dismiss: (() -> Void)?
    // With a way to send it again: the words take the whole row (breaking only between words), and Retry and the ✕ share
    // the line under them, as a MarkNote's do when they can't fit beside its title.
    var retry: (() -> Void)?
    // A title over the reason, laid out as a MarkNote is: the title, "·", Retry and the ✕ on one line when they fit,
    // else Retry and the ✕ under the reason.
    var head: String?
    // Under a Pandora station: its words start where the station names do, the warning in the play button's column (a
    // Label at the rows' body size, as PandoraRow is). Laid out as words beside a small icon they started about 16 px left
    // of the names (gate 2 on chumby-fix-1127).
    var station = false
    var body: some View {
        if let head, let retry { titled(head, retry) } else { plain }
    }
    private func titled(_ head: String, _ retry: @escaping () -> Void) -> some View {
        let warn = ChumbyPalette.warn(scheme == .dark)
        let title = HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(warn)
            Text(head).fontWeight(.semibold).foregroundStyle(warn)
        }
        let retryButton = Button("Retry", action: retry).buttonStyle(.borderless).fontWeight(.semibold).foregroundStyle(.tint)
        let reason = Text(text).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
        return ViewThatFits(in: .horizontal) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .center, spacing: 6) {
                    title.fixedSize(); Text("·").foregroundStyle(.secondary); retryButton
                    Spacer(minLength: 8)
                    if let dismiss { closeButton(dismiss) }
                }
                reason
            }
            VStack(alignment: .leading, spacing: 2) {
                title.fixedSize(horizontal: false, vertical: true)
                reason
                HStack(alignment: .center, spacing: 6) {
                    retryButton
                    Spacer(minLength: 8)
                    if let dismiss { closeButton(dismiss) }
                }.padding(.top, 4)
            }
        }
        .font(.subheadline)
    }
    @ViewBuilder private var words: some View {
        if station {
            Label {
                Text(text).font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            } icon: { Image(systemName: "exclamationmark.circle.fill") }
            .font(.body).foregroundStyle(ChumbyPalette.warn(scheme == .dark))
            .accessibilityElement(children: .combine)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.circle.fill")
                Text(text).fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline.weight(.medium)).foregroundStyle(ChumbyPalette.warn(scheme == .dark))
            .accessibilityElement(children: .combine)
        }
    }
    @ViewBuilder private var plain: some View {
        if let retry {
            VStack(alignment: .leading, spacing: 4) {
                words
                HStack(alignment: .center, spacing: 6) {
                    Button("Retry", action: retry).buttonStyle(.borderless).font(.subheadline).fontWeight(.semibold).foregroundStyle(.tint)
                    Spacer(minLength: 8)
                    if let dismiss { closeButton(dismiss) }
                }
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                words
                if let dismiss {
                    Spacer(minLength: 8)
                    Button(action: dismiss) {
                        Image(systemName: "xmark.circle.fill").font(.body).symbolRenderingMode(.palette).foregroundStyle(.white, ChumbyPalette.acc(scheme == .dark))
                            .frame(minWidth: 44, minHeight: 32, alignment: .trailing).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Dismiss")
                }
            }
        }
    }
    // The ✕ as a MarkNote draws it: a 21 pt disc on the trailing margin, a 44 pt target that adds no height.
    private func closeButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill").font(.system(size: 21)).symbolRenderingMode(.palette).foregroundStyle(.white, ChumbyPalette.acc(scheme == .dark))
                .frame(width: 21, height: 21)
                .frame(width: 44, height: 44, alignment: .trailing).contentShape(Rectangle())
                .padding(.vertical, -11.5)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Dismiss")
    }
}
// A change that hasn't reached the Chumby, under the row it belongs to, with a way to send it again.
// The control beside it shows what the Chumby really holds; this says what couldn't be changed, and why.
// The title never gives up its width: when it, "· Retry" and the ✕ fit on one line they share it; when they don't
// (folded), the title has the whole row and Retry and the ✕ take their own line under the reason, so the title breaks
// only between words (11-12: "Could / n't / turn" when the ✕ took its width).
// Under an alarm it is a list row of its own (`noteRow`), so it springs in and out as a row does, the row above never
// moving; sent again, it stays in place saying so ("Trying again…") and only goes once the change lands.
// `open`: a tap on the note (not on Retry or the ✕) does what a tap on its alarm does.
struct MarkNote: View {
    @EnvironmentObject var model: ChumbyModel
    @Environment(\.colorScheme) private var scheme
    let mark: String
    var open: (() -> Void)?
    // Its words come in as its row opens (model.arriving, NoteSteps) and go before the row closes (model.fading), so the
    // rows below never slide over them.
    // The words the title shows, a beat behind the mark: on a swap the old words go out, then the new come in, never
    // drawn over each other.
    @State private var showTrying = false
    @State private var titleOn = true
    var shown: (head: String, why: String, trying: Bool)? {
        switch model.marks[mark] {
        case .failed(let h, let w): return (h, w, false)
        case .retrying(let h, let w): return (h, w, true)
        default: return nil
        }
    }
    var body: some View {
        if let n = shown {
            ViewThatFits(in: .horizontal) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .center, spacing: 6) {
                        title(n.head, n.trying).fixedSize()
                        // Trying, in this form, the dot and Retry give way (their space kept) rather than strand a
                        // dimmed Retry after the shorter words.
                        Group {
                            Text("·").foregroundStyle(.secondary)
                            retry(n.trying)
                        }
                        .opacity(showTrying ? 0 : 1)
                        Spacer(minLength: 8)
                        close
                    }
                    reason(n.why)
                }
                VStack(alignment: .leading, spacing: 2) {
                    title(n.head, n.trying).fixedSize(horizontal: false, vertical: true)
                    reason(n.why)
                    HStack(alignment: .center, spacing: 6) {
                        retry(n.trying)
                        Spacer(minLength: 8)
                        close
                    }
                    .padding(.top, 4)
                }
            }
            .font(.subheadline)
            .contentShape(Rectangle())
            .onTapGesture { open?() }
            .opacity(model.arriving.contains(mark) || model.fading.contains(mark) ? 0 : 1)
            .onAppear { showTrying = n.trying }
            .onChange(of: n.trying) { _, now in
                withAnimation(.easeOut(duration: 0.12)) { titleOn = false }
                Task {
                    try? await Task.sleep(nanoseconds: 130_000_000)
                    showTrying = now
                    withAnimation(.easeIn(duration: 0.15)) { titleOn = true }
                }
            }
            .transition(.identity)
        }
    }
    // The title keeps the failed words' size while trying again ("Trying again…" drawn over them, they hidden), so the
    // layout ViewThatFits chose for the failure holds and nothing re-wraps or moves on Retry.
    private func title(_ head: String, _ trying: Bool) -> some View {
        let t = showTrying
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: t ? "arrow.clockwise.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(t ? Color.secondary : ChumbyPalette.warn(scheme == .dark))
            ZStack(alignment: .topLeading) {
                Text(head).fontWeight(.semibold).foregroundStyle(ChumbyPalette.warn(scheme == .dark)).opacity(t ? 0 : 1)
                Text("Trying again…").fontWeight(.semibold).foregroundStyle(.secondary).lineLimit(1).opacity(t ? 1 : 0)
            }
        }
        .opacity(titleOn ? 1 : 0)
    }
    private func reason(_ why: String) -> some View {
        // No width of its own to ask for: ViewThatFits measures the title's line, and the reason wraps under either.
        Text(why).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
    private func retry(_ trying: Bool) -> some View {
        Button("Retry") { model.retry(mark) }.buttonStyle(.borderless).fontWeight(.semibold).foregroundStyle(.tint)
            .disabled(trying).opacity(trying ? 0.4 : 1)
    }
    // Or let it go: the control beside it already shows what the Chumby holds. A drawn 21 pt disc on the content's
    // trailing margin, its target 44 pt square without making the line any taller.
    private var close: some View {
        Button { model.dismiss(mark) } label: {
            Image(systemName: "xmark.circle.fill").font(.system(size: 21)).symbolRenderingMode(.palette).foregroundStyle(.white, ChumbyPalette.acc(scheme == .dark))
                .frame(width: 21, height: 21)
                .frame(width: 44, height: 44, alignment: .trailing).contentShape(Rectangle())
                .padding(.vertical, -11.5)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Dismiss")
    }
}
extension View {
    // An alarm's MarkNote as its own list row under the alarm's: lined up with the alarm's text column (`lead`: the
    // tile's 44 pt and its 12 pt gap), close under the row, and the separator between the two hidden while it shows.
    func noteRow(lead: CGFloat) -> some View {
        self.padding(.leading, lead)
            .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 12, trailing: 20))
            .listRowSeparator(.hidden, edges: .top)
    }
}
// Instead of a message: once the Chumby has the change, a small bubble rises off the control and pops.
struct LandBubble: View {
    @EnvironmentObject var model: ChumbyModel
    let mark: String
    // The bubble is gone (faded out) by 0.9 s; past 1.2 s its clock stops, instead of ticking until the next redraw.
    @State private var done = false
    var body: some View {
        if case .landed(let at) = model.marks[mark], Date().timeIntervalSince(at) < 1.2 {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: done)) { ctx in
                let p = min(ctx.date.timeIntervalSince(at) / 0.9, 1)
                Circle()
                    .fill(RadialGradient(colors: [.white.opacity(0.95), .white.opacity(0.15), ChumbyPalette.hex(0x79bbff).opacity(0.3)], center: UnitPoint(x: 0.32, y: 0.28), startRadius: 0, endRadius: 8))
                    .overlay(Circle().stroke(.white.opacity(0.7), lineWidth: 1))
                    .frame(width: 11, height: 11)
                    .scaleEffect(p > 0.85 ? 1 + (p - 0.85) * 4 : 0.6 + p * 0.5)
                    .offset(x: 6 * sin(p * 7), y: -34 * p)
                    .opacity(p > 0.85 ? 1 - (p - 0.85) / 0.15 : 1)
            }
            .allowsHitTesting(false)
            .task(id: at) {
                done = false
                try? await Task.sleep(nanoseconds: UInt64(max(0, 1.2 - Date().timeIntervalSince(at)) * 1e9))
                done = true
            }
        }
    }
}
// "3:25 PM", "1 PM", for a note in a sentence (DayPrecedence.short).
func shortTime(_ d: Date) -> String { DayPrecedence.short(d) }
// Hours and minutes the way the Chumby's own alarm rows show them.
func clockParts(_ d: Date) -> (String, String) {
    let c = Calendar.current.dateComponents([.hour, .minute], from: d)
    let h = c.hour ?? 0, m = c.minute ?? 0
    return (String(format: "%d:%02d", h % 12 == 0 ? 12 : h % 12, m), h < 12 ? "AM" : "PM")
}
// How long until it rings, in the app's own units ("In 4 h 50 min", "In 1 day 14 h", as the nap editor and the calendar's
// lead times say it). In the last hour it counts the seconds too, always with its seconds ("In 19 min 0 sec", so the line
// never changes width on the minute), as the hero always has for a nap. iOS's relative style said "4 hr, 50 min" and
// "19 min, 55 sec", in no other screen's words (polish 12-15). `spoken`: the same in full words for VoiceOver.
func untilWords(_ d: Date, from now: Date, spoken: Bool = false) -> String {
    let s = max(Int(d.timeIntervalSince(now).rounded(.up)), 0)
    // Number and unit held together with no-break spaces, as leadText does ("2 h 40 min" never breaks inside).
    func u(_ v: Int, _ short: String, _ one: String) -> String {
        spoken ? "\(v) \(one)\(v == 1 ? "" : "s")" : "\(v)\u{00A0}\(short)"
    }
    let gap = spoken ? " " : "\u{00A0}"
    if s >= 86400 {
        // A day or more away (a skipped tomorrow, a weekend): days and hours, the minutes left out.
        let h = (s + 3599) / 3600
        let days = u(h / 24, h / 24 == 1 ? "day" : "days", "day")
        return "In " + days + (h % 24 > 0 ? gap + u(h % 24, "h", "hour") : "")
    }
    if s >= 3600 {
        let m = (s + 59) / 60
        return "In " + u(m / 60, "h", "hour") + (m % 60 > 0 ? gap + u(m % 60, "min", "minute") : "")
    }
    // Due and not yet read back as ringing (the page redraws on the next reading): the nap row's own words.
    if s == 0 { return "Rings any moment" }
    if s < 60 { return "In " + u(s, "sec", "second") }
    return "In " + u(s / 60, "min", "minute") + gap + u(s % 60, "sec", "second")
}
// The countdown, read each second (its words change by the minute until the last hour).
struct UntilText: View {
    let at: Date
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            Text(untilWords(at, from: ctx.date)).accessibilityLabel(untilWords(at, from: ctx.date, spoken: true))
                .monospacedDigit()
                // A new alarm in the hero: the count turns with the time and day above it, in the same spring, never
                // ahead of them (gate A, 12-15).
                .contentTransition(.numericText())
                .animation(.snappy, value: at)
        }
    }
}
func dayWord(_ d: Date) -> String {
    let cal = Calendar.current
    if cal.isDateInToday(d) { return "Today" }
    if cal.isDateInTomorrow(d) { return "Tomorrow" }
    return d.formatted(.dateTime.weekday(.wide))
}
// What an alarm is called on screen: calendar alarms by their event, an unnamed one by its time.
func alarmLabel(_ a: Alarm) -> String {
    if a.isCalendar { return String(a.name.dropFirst(Alarm.calendarPrefix.count)) }
    return a.name.isEmpty ? "your \(a.clock) \(a.meridiem) alarm" : a.name
}
// The same at the start of a line: his own spelling of a name, a capital only on the app's words for a nameless one.
func alarmLineStart(_ a: Alarm) -> String { AlarmNameLine.starting(name: a.name, label: alarmLabel(a)) }

// One alarm row, the same shape for his own alarms and the calendar's: the kind's tile, the time large, what it is, a line
// about when (or which event), any word about it under that, and the switch alone on the right. Tapped anywhere but the
// switch, it opens.
struct AlarmRow<Notes: View>: View {
    let clock: (String, String)
    let title: String
    let detail: String
    let on: Bool
    var mark: String?
    var tile: AnyView?
    // One line, shrinking a touch before it would wrap: "6:00 PM · 2 h 40 min before" never breaks mid-phrase.
    var oneLine = false
    // When a calendar day's event starts, always whole (12-27: it was the end of the title, where a long name cut it off): first on
    // the line under the name, one line in every posture.
    var starts: String?
    // The switch held still while its change is with the Chumby (the nap's cancel).
    var locked = false
    let tap: () -> Void
    let toggle: Binding<Bool>
    @ViewBuilder var notes: () -> Notes
    var body: some View {
        HStack(spacing: 12) {
            Button(action: tap) {
                HStack(alignment: .top, spacing: 12) {
                    if let tile { tile.padding(.top, 6) }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(clock.0).font(.custom("Trebuchet MS", size: 40)).monospacedDigit()
                            Text(clock.1).font(.custom("Trebuchet MS", size: 18))
                        }
                        .opacity(on ? 1 : 0.5)
                        Text(title).font(.body.weight(.semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true).opacity(on ? 1 : 0.6)
                        if let starts {
                            (Text(starts).fontWeight(.medium) + Text(" · " + detail).foregroundColor(.secondary))
                                .lineLimit(1).minimumScaleFactor(0.85)
                            .font(.subheadline).opacity(on ? 1 : 0.6)
                        } else {
                            Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(oneLine ? 1 : 2).minimumScaleFactor(oneLine ? 0.85 : 1).opacity(on ? 1 : 0.7)
                        }
                        notes()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Toggle("On", isOn: toggle).labelsHidden().disabled(locked)
                .overlay(alignment: .top) { if let mark { LandBubble(mark: mark) } }
        }
        // The divider starts under the row's words (12-27: a calendar day's started at its tile, whose weekday is the first text in it).
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] + (tile == nil ? 0 : 56) }
    }
}
// A glyph and a line under an alarm, lined up with the text above it so the row's divider stays straight.
struct RowNote: View {
    @Environment(\.colorScheme) private var scheme
    let icon: String, text: String
    var color: Color?
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: icon).font(.footnote)
            Text(text).font(.subheadline)
        }
        .foregroundStyle(color ?? ChumbyPalette.warn(scheme == .dark))
    }
}

// MARK: - Ringing
// While an alarm rings or snoozes: its name, and Snooze and Stop large enough to hit half asleep.
struct RingingCard: View {
    @EnvironmentObject var model: ChumbyModel
    @Environment(\.colorScheme) private var scheme
    // On Home: the next alarm's card's own size (`minHeight`), the words on one line over the keys. Taller, it pushed the device's
    // name under the tab bar whenever a ring's page was closed (12-24).
    var slab = false
    var minHeight: CGFloat = 0
    // Everything the card says, taken while the alarm is still there. Once Stop is tapped the card draws only this, so
    // its words never change while it fades.
    struct Shown: Equatable { var ring: Sys.Ringing; var until: Date?; var away: Bool; var seen: Date?; var at: Date? }
    @State private var frozen: Shown?
    // Room for the wave and "Snooze" in the card's type, with the capsule's ends.
    @ScaledMetric(relativeTo: .title3) private var snoozeMin: CGFloat = 136
    @State private var keysWide: CGFloat = 0
    // On Alarms the keys are equally wide, and their labels one size: the widest of all they can say, whatever they say now, so nothing
    // changes size at a press (12-31: at the largest text, folded, Snooze's room left Stop with less than its word).
    @State private var labelsWide: CGFloat = 0
    private var keyWide: CGFloat? { slab || keysWide <= 0 ? nil : (keysWide - 14) / 2 }
    private var labelScale: CGFloat { guard let k = keyWide, labelsWide > k - 16 else { return 1 }; return max(0.5, (k - 16) / labelsWide) }
    private var allLabels: some View {
        ZStack {
            Label("Snooze", systemImage: "water.waves").labelStyle(.titleAndIcon)
            Text("Snoozing…"); Text("Stopping…")
        }
        .font(.custom("Trebuchet MS", size: 20).weight(.bold)).lineLimit(1).fixedSize()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { labelsWide = $0 }
        .hidden().accessibilityHidden(true)
    }
    var live: Shown? { model.sys.ringing.map { Shown(ring: $0, until: model.snoozeEnds, away: model.unreachable, seen: model.seenAt, at: model.ringBegan) } }
    var shown: Shown? { live ?? frozen }
    // The key a press is on its way from: that key says so itself, "Stopping…" or "Snoozing…", and the other dims (12-31; his rule of
    // 12-12). Kept as the card fades, so a Stop that landed never reads "Stop" again on its way out.
    enum Press { case stop, snooze }
    @State private var leavingAs: Press?
    var pressed: Press? {
        guard let w = model.ringWorking else { return nil }
        return model.ringStopping || (w == RingFollow.waitingWords && RingDesk.pressing?.kind == .stop) ? .stop : .snooze
    }
    var body: some View {
        content.modifier(SlotWords())
            .onAppear { frozen = live; leavingAs = pressed }
            .onChange(of: live) { _, s in if let s { frozen = s } }
            .onChange(of: pressed) { _, p in if p != nil || live != nil { leavingAs = p } }
    }
    private func alarmName(_ r: Sys.Ringing) -> String { r.name.hasPrefix(Alarm.calendarPrefix) ? String(r.name.dropFirst(Alarm.calendarPrefix.count)) : r.name }
    func name(_ r: Sys.Ringing) -> String { [alarmName(r), r.sound].filter { !$0.isEmpty }.joined(separator: " · ") }
    // Beside Home's title, on its line: as much as has room, whole, or nothing; never cut (12-31). Snoozed, the alarm's name alone.
    private func beside(_ r: Sys.Ringing, snoozed: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            if !snoozed { Text(name(r)).fixedSize().padding(.leading, 8) }
            Text(alarmName(r)).fixedSize().padding(.leading, 8)
            Color.clear.frame(width: 0, height: 0)
        }
    }
    @ViewBuilder var content: some View {
        if let s = shown, s.away, !RingOne.stopKept(seen: s.seen, now: Date()) {
            // An old reading: what it was doing when last heard from, and no key for a ring long over.
            VStack(spacing: 3) {
                Text("Was \(s.ring.snoozed ? "snoozing" : "ringing")\(s.seen.map { " at " + seenText($0) } ?? "")").font(.custom("Trebuchet MS", size: 22).weight(.bold))
                Text([name(s.ring), model.reachInline].filter { !$0.isEmpty }.joined(separator: " · ")).font(.custom("Trebuchet MS", size: 16)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(slab ? 12 : 16).frame(maxWidth: .infinity, minHeight: slab ? minHeight : nil)
        } else if let s = shown {
            // Nothing answers, and it can still be ringing (12-31): Stop stays, in its place, and is tried for minutes as the
            // page's is. Snooze goes (landing late, it would quiet a ring at a time nobody chose) and its room says the rest, so
            // the card keeps its size and Stop is never moved from under a thumb. (Home's "Can't reach the Mac" stays out for it.)
            let deaf = s.away, was = s.ring.snoozed, snoozed = was && !deaf, failed = model.failed("ring"), working = model.ringWorking
            let press = live == nil ? leavingAs : pressed, stopping = press == .stop, snoozing = press == .snooze
            // (the Chumby holds the press for its panel: too long for a key, so the title says it and the key keeps its word)
            let waiting = working == RingFollow.waitingWords ? working : nil
            let title = deaf ? "Can’t reach the Chumby"
                : waiting ?? (was ? s.until.map { "Snoozed until \($0.formatted(date: .omitted, time: .shortened))" } ?? "Snoozed" : "Ringing")
            // (never that it has stopped, or hasn't, which nobody knows; "Didn't stop" only when the Chumby had answered)
            let rest = RingOne.note(stopping: stopping, snoozing: snoozing, gaveUp: model.ringGaveUp, failed: failed) ?? (was ? s.until.map { "Snoozed until\n" + seenText($0) } ?? "Snoozed" : (s.at ?? s.seen).map { "Rang at\n" + seenText($0) } ?? "")   // (the alarm's own time, as the page and the iPhone's alarm say it; film, 12-31: "Rang at 11:02" of the 11:01)
            VStack(spacing: slab ? 10 : 14) {
                ZStack { (slab ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 0)) : AnyLayout(VStackLayout(spacing: 3))) {
                    // The title cross-fades in place, as the ringing page's line does: the new word is on its way up as the
                    // old one goes, so the card is never without one (gate, 11-20: two blank frames between "Snoozed
                    // until" and "Stopping…").
                    ZStack {
                        // (out of reach it is long: on Alarms, folded, at the largest text size, it was cut to "Can’t reach the Chu…")
                        Text(title).minimumScaleFactor(deaf ? 0.65 : 0.85)
                            .id(deaf ? title : waiting ?? (was ? "s" : "r"))
                            .transition(.ringWord)
                    }
                    .font(.custom("Trebuchet MS", size: slab ? 20 : 24).weight(.bold)).lineLimit(1).layoutPriority(1)
                    if slab, deaf {
                    } else if slab, let failed {
                        // (why the press didn't land, in the name's place: the card keeps its size)
                        Text(failed).font(.custom("Trebuchet MS", size: 14).weight(.medium)).foregroundStyle(ChumbyPalette.warn(scheme == .dark)).lineLimit(1).minimumScaleFactor(0.75).padding(.leading, 8)
                    } else {
                        // (under Alarms' title the whole line, on two if it needs them)
                        Group { if slab { beside(s.ring, snoozed: snoozed).lineLimit(1) } else { Text(name(s.ring)).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center) } }
                            .font(.custom("Trebuchet MS", size: slab ? 15 : 16)).foregroundStyle(ChumbyPalette.quiet(scheme == .dark))
                            // (gone at once: fading, it lay over "Can’t reach the Chumby" for a tenth of a second; film, 12-31)
                            .transition(.asymmetric(insertion: .opacity, removal: .opacity.animation(.linear(duration: 0.01))))
                    }
                }
                // (Home's line changes as one when a Snooze lands: title and name out, then the new line in. Each on its own, "Snoozed
                // until" was drawn through the name on its way; film, 12-31)
                .id(slab && was).transition(.ringLine) }
                // The way back to the full-screen ringing page once it was closed.
                .frame(maxWidth: .infinity).contentShape(Rectangle())
                .onTapGesture { model.ringScreen = true; model.ringHere() }
                .accessibilityAddTraits(.isButton).accessibilityHint("Opens the ringing alarm full screen")
                // Snooze narrows to nothing while Stop widens into the room it leaves. Its glass is its own capsule, sized by
                // the frame, so the glass narrows with it rather than vanishing; the word fades out before the frame reaches
                // it. Never narrower than "Snooze" until it goes.
                HStack(spacing: 0) {
                    Button { model.ringSnooze() } label: {
                        ZStack {
                            if snoozing { Text("Snoozing…").foregroundStyle(ChumbyPalette.ink(scheme == .dark)).lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 8).transition(.ringWord) }
                            else { Label("Snooze", systemImage: "water.waves").labelStyle(.titleAndIcon).lineLimit(1).fixedSize().transition(.ringWord) }
                        }
                            .opacity(snoozed || deaf ? 0 : 1)
                            .animation(.easeOut(duration: 0.07), value: snoozed || deaf)
                            .frame(minWidth: 0, maxWidth: .infinity, minHeight: slab ? 50 : 56)
                            .clipped()
                            .contentShape(Capsule())
                            .glassEffect(.regular.interactive(), in: Capsule())
                            // The glass goes with the word, so it never narrows as an empty blob.
                            .opacity(snoozed || deaf ? 0 : 1)
                            .animation(.easeOut(duration: 0.1), value: snoozed || deaf)
                    }
                    .buttonStyle(.plain).opacity(stopping && !deaf ? 0.45 : 1).accessibilityHidden(deaf)
                    .overlay {
                        Text(rest).font(.custom("Trebuchet MS", size: 15)).foregroundStyle(ChumbyPalette.quiet(scheme == .dark)).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
                            .opacity(deaf ? 1 : 0).animation(.easeOut(duration: 0.15), value: deaf).accessibilityHidden(!deaf)
                    }
                    .frame(minWidth: snoozed ? 0 : keyWide ?? snoozeMin, maxWidth: snoozed ? 0 : keyWide ?? .infinity)
                    .padding(.trailing, snoozed ? 0 : 14)
                    .allowsHitTesting(!snoozed && !deaf && working == nil).accessibilityHidden(snoozed)
                    // The same capsule as Snooze's, in the app's orange: the system's prominent style padded it taller.
                    Button { model.ringOff() } label: {
                        // (the title stays what it is, so the key says what the press is doing)
                        ZStack {
                            if stopping { Text("Stopping…").foregroundStyle(ChumbyPalette.ink(scheme == .dark)).minimumScaleFactor(0.6).padding(.horizontal, 8).transition(.ringWord) } else {
                                // (largest type, folded, on Alarms: the square and the word ran over the key's ends; there the word stands alone, 12-31)
                                ViewThatFits(in: .horizontal) {
                                    Label("Stop", systemImage: "stop.fill").fixedSize().padding(.horizontal, 8)
                                    Text("Stop").minimumScaleFactor(0.7).padding(.horizontal, 8)
                                }.transition(.ringWord)
                            }
                        }
                            .lineLimit(1).foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: slab ? 50 : 56)
                            .contentShape(Capsule())
                            // (pressed, the key's ground goes pale and its word is the card's ink: the whole key dimmed, the word he
                            // reads right after pressing was 1.4 to 1 on the light card; 12-31)
                            .glassEffect(.regular.tint(ChumbyPalette.orange.opacity(stopping ? 0.45 : 1)).interactive(), in: Capsule())
                    }
                    .buttonStyle(.plain).opacity(snoozing && !deaf ? 0.45 : 1).animation(.easeOut(duration: 0.2), value: press)
                }
                .font(.custom("Trebuchet MS", size: 20 * labelScale).weight(.bold))
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { keysWide = $0 }
                .background { if !slab { allLabels } }
                // Stop still takes a press while a Snooze is on its way (a Snooze hit by mistake half asleep must never
                // lock Stop out for the fourteen seconds the Chumby is given); the desk sends it at once.
                .allowsHitTesting(!model.ringStopping)
                if !slab, !deaf, let failed { FailNote(text: failed) }
            }
            .padding(.horizontal, 16).padding(.vertical, slab ? 10 : 16)
            .frame(maxWidth: .infinity, minHeight: slab ? minHeight : nil)
        }
    }
}

extension AnyTransition {
    // A word changing in place on the ringing card, the ringing page and the backup beep's card ("Ringing" to "Stopping…"):
    // the old one is all but gone before the new one can be read, and the line is never blank.
    static var ringWord: AnyTransition {
        .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.16).delay(0.05)), removal: .opacity.animation(.easeOut(duration: 0.08)))
    }
    static var ringLine: AnyTransition {
        .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.16).delay(0.09)), removal: .opacity.animation(.easeOut(duration: 0.08)))
    }
    // Stopped: the card is gone by opacity alone within 0.12 s, before the controls under it start up (ChumbyModel.stopSpring).
    static var ringCard: AnyTransition {
        .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2)), removal: .opacity.animation(.easeOut(duration: 0.2)))
    }
}

// Home's slot at the end of a ring: the old card's words and keys are out in the first tenth of a second, its ground stays under the next
// alarm's card as that comes in, and goes in the last tenth.
private struct SlotLeavingKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var slotLeaving: Bool { get { self[SlotLeavingKey.self] } set { self[SlotLeavingKey.self] = newValue } } }
private struct SlotLeaving: ViewModifier { let on: Bool; func body(content: Content) -> some View { content.environment(\.slotLeaving, on) } }
struct SlotWords: ViewModifier {
    @Environment(\.slotLeaving) private var leaving
    func body(content: Content) -> some View { content.opacity(leaving ? 0 : 1).animation(.easeOut(duration: ChumbyModel.slotMove / 3), value: leaving) }
}
extension AnyTransition {
    static var slotCard: AnyTransition {
        .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2)),
                    removal: .opacity.animation(.easeIn(duration: ChumbyModel.slotMove / 3).delay(ChumbyModel.slotMove * 2 / 3)).combined(with: .modifier(active: SlotLeaving(on: true), identity: SlotLeaving(on: false))))
    }
}

// MARK: - Naps
// A nap is a real alarm he can set and then change (Richard, 2026-11-09: "i should be able to set a nap alarm and edit it
// based on like whatever"). With none set: four lengths, one tap each, and a row for another time or sound, which opens
// the nap's editor. Set, it's an alarm row like his own: when it rings, what it plays, how long is left (the tide in its
// tile), tapped to change, switched off to call it off. It stays the one "Nap" alarm on the Chumby, so the Chumby's helper
// rule still holds: it never turns his other alarms off and is never pinned.
struct NapSection: View {
    @EnvironmentObject var model: ChumbyModel
    @Environment(\.colorScheme) private var scheme
    @AppStorage("napLength") private var napLength = 0
    @AppStorage("napSetAt") private var napSetAt = 0.0
    @State private var sending: Int?
    static let lengths = [10, 20, 30, 60]
    // How far what's there fades before the rows change places: not to nothing, so the card is never drawn empty for a
    // frame as the old rows go and the new ones come (gate, 11-20); faint enough that the two never read as drawn twice.
    static let floor = 0.12
    // Which rows the list holds, and whether they're drawn, while a nap is set or called off (AlarmsTab.napMoves); `due`
    // is the nap's time, kept while its row fades out.
    let row: Bool
    let faded: Bool
    let due: Date?
    // Opens the nap's editor: for the nap set, or a new one.
    let edit: (Alarm?) -> Void
    var body: some View {
        Group {
            if row, let due {
                napRow(due).opacity(faded ? Self.floor : 1)
            } else {
                chips.opacity(faded ? Self.floor : 1)
                Button { edit(nil) } label: {
                    Label("Another time or sound", systemImage: "slider.horizontal.3").font(.body.weight(.semibold))
                        .foregroundStyle(ChumbyPalette.acc(scheme == .dark))
                        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Set a nap with another time or sound")
                .opacity(faded ? Self.floor : 1)
            }
            if let f = model.failed("nap") { FailNote(text: f, dismiss: model.dismissal("nap")) }
        }
    }
    var chips: some View {
        HStack(spacing: 8) {
            ForEach(Self.lengths, id: \.self) { m in
                Button {
                    napLength = m; sending = m
                    Task { await model.nap(m); sending = nil }
                } label: {
                    Group { if sending == m { ProgressView() } else { Text("\(m) min").lineLimit(1).minimumScaleFactor(0.8) } }.frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.bordered).disabled(sending != nil)
                .accessibilityLabel("\(m) minute nap")
            }
        }
        // From the card's inset, not under "10 min" inside its chip.
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }
    // The nap set, as an alarm: the Nap alarm's own sound and length, or the Chumby's own nap (cmd nap), which has none
    // and nothing to change. The time left is said in whole minutes and moves once a minute, so the row never flickers.
    func napRow(_ due: Date) -> some View {
        let nap = model.napAlarm
        // The Chumby's own nap (cmd nap) only while the Chumby says one is set: with neither, the nap is gone and the row is
        // leaving (it read "Set on the Chumby" as it faded after being turned off: gate 12-14).
        let own = nap == nil && model.sys.nap > 0
        let gone = nap == nil && !own
        return TimelineView(.periodic(from: .now, by: 30)) { ctx in
            let left = max(due.timeIntervalSince(ctx.date), 0)
            // Its whole length, from when this phone set it; set elsewhere, an hour stands in, so the tide still falls.
            let set = Date(timeIntervalSince1970: napSetAt)
            let total = set < due && due.timeIntervalSince(set) < 12 * 3600 ? due.timeIntervalSince(set) : 3600
            AlarmRow(clock: clockParts(due), title: "Nap",
                     // The hero above counts the time down to the second; this row says only the sound (never a second, rounded
                     // countdown that disagrees with it), and "Rings any moment" for the last minute.
                     // Turned off: "Turning off…" while the Chumby works (as Stopping… and Snoozing… say, 12-12), "Off" as it leaves.
                     detail: model.napSwitch.cancelling ? "Turning off…" : gone ? "Off" : left < 60 ? "Rings any moment" : own ? "Set on the Chumby" : nap?.soundText ?? "",
                     on: model.napSwitch.shown(napSet: true), mark: "nap",
                     tile: AnyView(NapTile(left: min(left / total, 1))),
                     // Off at the flick, held while the Chumby works (NapSwitch); it was a constant on, so it snapped back.
                     locked: model.napSwitch.cancelling,
                     tap: { if let nap { edit(nap) } },
                     toggle: Binding(get: { model.napSwitch.shown(napSet: model.napDue != nil) }, set: { on in model.switchNap(on) })) { EmptyView() }
        }
        .accessibilityHint(own ? "" : "Opens the nap to change it")
    }
}
// The nap's heading: "Nap" stands still, and ", wake me in" fades away with the chips as a nap is set and back in with
// them when it's called off (it swapped whole in one frame). Timed to NapSection's two moves.
struct NapHead: View {
    let set: Bool
    let color: Color
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "zzz").font(.subheadline.weight(.semibold))
            HStack(spacing: 0) {
                Text("Nap")
                Text(", wake me in").opacity(set ? 0 : 1)
                    .animation(set ? .easeOut(duration: AlarmsTab.napFade) : .easeOut(duration: AlarmsTab.napSettle).delay(AlarmsTab.napFade), value: set)
            }
            .font(.custom("Trebuchet MS", size: 16).weight(.bold))
        }
        .foregroundStyle(color).textCase(nil)
        .accessibilityElement(children: .ignore).accessibilityLabel(set ? "Nap" : "Nap, wake me in")
    }
}
// The nap's tile: zzz on the Chumby's blue, with the time left as a lighter tide that falls as the nap runs down.
struct NapTile: View {
    let left: Double
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let c = ChumbyPalette.sub(scheme == .dark)
        ZStack(alignment: .bottom) {
            c.opacity(0.18)
            GeometryReader { g in
                Rectangle().fill(c.opacity(0.28)).frame(height: g.size.height * left).frame(maxHeight: .infinity, alignment: .bottom)
            }
            Image(systemName: "zzz").font(.system(size: 20, weight: .semibold)).foregroundStyle(c)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 44, height: 48)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: 1))
        .animation(.smooth(duration: 0.6), value: left)
        .accessibilityHidden(true)
    }
}

// MARK: - What woke me
// What this phone saw of each ring for itself, kept: still ringing or snoozing at a moment (and when a snooze rings
// again), and the moment it saw one end. The Chumby's log keeps only when a ring began, so these are how "Woke up to"
// knows where a ring it watched ended, and never counts a song he put on after stopping it.
enum RingSeen {
    struct Mark: Codable, Equatable { enum Kind: String, Codable { case on, snoozed, ended }; var t: Double; var kind: Kind; var until: Double? }
    private static let key = "ringSeen"
    private static let lock = NSLock()
    private static var kept: [Mark]?
    static var marks: [Mark] {
        lock.lock(); defer { lock.unlock() }
        if kept == nil { kept = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Mark].self, from: $0) } ?? [] }
        return kept ?? []
    }
    private static func save(_ m: [Mark]) {
        let now = Date().timeIntervalSince1970
        let m = Array(m.filter { now - $0.t < 21 * 86400 }.suffix(400))
        lock.lock(); kept = m; lock.unlock()
        if let d = try? JSONEncoder().encode(m) { UserDefaults.standard.set(d, forKey: key) }
    }
    // A fresh reading of a ring or a snooze: one mark per stretch of watching, moved on rather than added to.
    static func saw(snoozed: Bool, until: Double?, at t: Double = Date().timeIntervalSince1970) {
        var m = marks
        let kind: Mark.Kind = snoozed ? .snoozed : .on
        if let l = m.last, l.kind == kind, t - l.t < 120, l.until == until || until == nil { m[m.count - 1].t = t; m[m.count - 1].until = until ?? l.until }
        else { m.append(Mark(t: t, kind: kind, until: until)) }
        save(m)
    }
    // When this phone last saw the Chumby ringing or snoozing, by a fresh reading of its own.
    static var lastRang: Date? { marks.last { $0.kind != .ended }.map { Date(timeIntervalSince1970: $0.t) } }
    // A fresh reading with nothing ringing: the ring ended here, but only if this phone was watching just before.
    static func quiet(at t: Double = Date().timeIntervalSince1970) {
        var m = marks
        guard let l = m.last, l.kind != .ended, t - l.t < 90 else { return }
        m.append(Mark(t: t, kind: .ended, until: nil)); save(m)
    }
    // Stopped from the app: the ring ended the moment he tapped.
    static func stopped(at t: Double) {
        var m = marks
        if let l = m.last, l.kind == .ended, abs(l.t - t) < 90 { m[m.count - 1].t = min(l.t, t) } else { m.append(Mark(t: t, kind: .ended, until: nil)) }
        save(m.sorted { $0.t < $1.t })
    }
}
// Songs Pandora played just after an alarm, each with its cover and a way to it in Apple Music.
@MainActor
final class SongArt: ObservableObject {
    static let shared = SongArt()
    struct Found { var image: PlatformImage?; var link: URL?; var tint: Color? }
    @Published var found: [String: Found] = [:]
    private var asked = Set<String>()
    // Named by a hash that's the same every launch (Swift's own hashValue changes each time, so nothing kept was ever found).
    // "cover2-": the covers kept before 12-17 were often another song's (CoverMatch), so none of them is read again.
    private static func file(_ k: String) -> URL {
        var h: UInt64 = 0xcbf29ce484222325
        for b in k.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("chumby-cover2-" + String(h, radix: 16))
    }
    private var links: [String: String] { get { UserDefaults.standard.dictionary(forKey: "songLinks2") as? [String: String] ?? [:] } set { UserDefaults.standard.set(newValue, forKey: "songLinks2") } }
    static func key(_ s: Song) -> String { s.artist + " – " + s.title }
    // Kept under the album too: the same song on another album has another cover.
    static func stored(_ s: Song) -> String { key(s) + " – " + s.album }
    // At launch and on opening Alarms, so the covers are in hand before the row ever scrolls into view.
    // Every song that may belong to a ring is looked up, as which ones do can turn on a song's length.
    func prefetch(_ songs: [Song], _ alarms: [Alarm], _ rings: [Ring] = []) {
        for s in WokeUpTo.candidates(songs, alarms, rings) { look(s) }
    }
    // How long a song runs, from the same lookup as its cover: tells the alarm playing on from a song he put on himself.
    // 0 is kept for a song looked up with no length found, so it isn't asked again.
    @Published private(set) var lengths: [String: Double] = UserDefaults.standard.dictionary(forKey: "songLengths2") as? [String: Double] ?? [:]
    func length(_ s: Song) -> Double? { lengths[Self.stored(s)].flatMap { $0 > 0 ? $0 : nil } }
    private func keepLength(_ k: String, _ secs: Double?) {
        lengths[k] = max(secs ?? 0, 0)
        UserDefaults.standard.set(lengths, forKey: "songLengths2")
    }
    // The song's cover by CoverMatch's rules: each search in turn until one finds Pandora's album. nil: not reached
    // (asked again later); a nil choice: reached, and nothing is this song.
    private static func choose(_ s: Song) async -> CoverMatch.Choice?? {
        var best: CoverMatch.Choice?, reached = false
        for q in CoverMatch.searches(s) {
            guard let u = CoverMatch.url(q.term, q.entity), let d = try? await URLSession.shared.data(from: u).0,
                  let r = try? JSONDecoder().decode(CoverMatch.Results.self, from: d) else { continue }
            reached = true
            if let c = CoverMatch.best(s, r.results), c.fit > (best?.fit ?? .otherRelease) || best == nil { best = c }
            if (best?.fit ?? .otherRelease) >= .album { break }
        }
        return reached ? .some(best) : nil
    }
    func look(_ s: Song) {
        let k = Self.key(s)
        guard !asked.contains(k) else { return }
        asked.insert(k)
        // Kept from before: shown at once, never fetched again.
        let sk = Self.stored(s)
        if let d = try? Data(contentsOf: Self.file(sk)), let i = PlatformImage(data: d) {
            // Its colour is worked out off the main thread (or already in hand); nothing is drawn from it while it isn't.
            found[k] = Found(image: i, link: links[sk].flatMap(URL.init(string:)), tint: Self.tints[sk])
            if Self.tints[sk] == nil {
                Task {
                    guard let c = await Self.tint(sk, d) else { return }
                    var still = Transaction(); still.disablesAnimations = true
                    withTransaction(still) { found[k]?.tint = c }
                }
            }
            return
        }
        Task {
            // Not reached: asked again next time rather than settling on no cover, but shown meanwhile with the octopus tile,
            // so a song never waits off the strip for a lookup that can't happen.
            guard let got = await Self.choose(s) else {
                asked.remove(k)
                if found[k] == nil { withAnimation(.easeOut(duration: 0.2)) { found[k] = Found(image: nil, link: nil, tint: nil) } }
                return
            }
            var f = Found(image: nil, link: nil, tint: nil)
            keepLength(sk, got?.length)
            if let c = got {
                if let link = c.link { links[sk] = link.absoluteString }
                f.link = c.link
                if let au = c.art, let raw = try? await URLSession.shared.data(from: au).0 {
                    // A white frame some covers carry inside the picture (American Teen's) is trimmed, so a cover fills its tile.
                    let img = Self.unframed(raw)
                    try? img.write(to: Self.file(sk), options: .atomic)
                    f.image = PlatformImage(data: img); f.tint = await Self.tint(sk, img)
                }
            }
            // Arriving late, the cover crossfades in rather than cutting.
            withAnimation(.easeOut(duration: 0.2)) { found[k] = f }
        }
    }
    // A cover drawn with an even light frame inside its own square (American Teen's white border, 12-17: on the phone it
    // read as a frame inside the tile's rounded corners) comes back cropped to the picture inside. Only an even frame on
    // all four sides, of one light colour and no more than 6% of the side, is taken off; any other cover is left whole.
    static func unframed(_ d: Data) -> Data {
        guard let src = CGImageSourceCreateWithData(d as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return d }
        let w = img.width, h = img.height
        guard w >= 60, h >= 60, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return d }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let p = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return d }
        func px(_ x: Int, _ y: Int) -> (Int, Int, Int) { let o = (y * w + x) * 4; return (Int(p[o]), Int(p[o + 1]), Int(p[o + 2])) }
        let edge = px(0, 0)
        guard edge.0 > 200, edge.1 > 200, edge.2 > 200 else { return d }
        func near(_ c: (Int, Int, Int)) -> Bool { abs(c.0 - edge.0) < 18 && abs(c.1 - edge.1) < 18 && abs(c.2 - edge.2) < 18 }
        // How deep the frame runs from one side: lines whose every pixel is the frame's colour.
        func depth(_ line: (Int) -> [(Int, Int, Int)], _ count: Int) -> Int {
            var n = 0
            while n < count / 16, line(n).allSatisfy(near) { n += 1 }
            return n
        }
        let top = depth({ y in (0..<w).map { px($0, y) } }, h), bottom = depth({ y in (0..<w).map { px($0, h - 1 - y) } }, h)
        let left = depth({ x in (0..<h).map { px(x, $0) } }, w), right = depth({ x in (0..<h).map { px(w - 1 - x, $0) } }, w)
        let all = [top, bottom, left, right]
        guard let lo = all.min(), let hi = all.max(), lo >= 2, hi - lo <= 2, hi < w / 16 else { return d }
        let cut = hi + 1
        guard let inner = img.cropping(to: CGRect(x: cut, y: cut, width: w - 2 * cut, height: h - 2 * cut)) else { return d }
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { return d }
        CGImageDestinationAddImage(dst, inner, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(dst) ? out as Data : d
    }
    // The cover's average colour, worked out once per cover and never on the main thread: Core Image's render there held
    // it 1.4 s and 0.66 s in one launch of the 12-22 build films (CI 4be9357, CIContext.render under look(_:)), in the
    // turn a page was being pushed. Kept by the cover's own key for the life of the app.
    private static var tints: [String: Color] = [:]
    static func tint(_ key: String, _ d: Data) async -> Color? {
        if let c = tints[key] { return c }
        let c = await Task.detached(priority: .utility) { render(d) }.value
        if let c { tints[key] = c }
        return c
    }
    nonisolated private static func render(_ d: Data) -> Color? {
        guard let i = CIImage(data: d), let f = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: i, kCIInputExtentKey: CIVector(cgRect: i.extent)]), let o = f.outputImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.workingColorSpace: NSNull()]).render(o, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        return Color(red: Double(px[0]) / 255, green: Double(px[1]) / 255, blue: Double(px[2]) / 255)
    }
}
struct WokeUpTo: View {
    @EnvironmentObject var model: ChumbyModel
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var art = SongArt.shared
    @Environment(\.openURL) private var openURL
    @State private var width: CGFloat = 0
    // Every song each ring played, from the ring's start until it ended: stopped, played out, or after its snoozes.
    // Richard, 2026-11-12: "does the woke up to tab account for multiple songs playing over the course of a single
    // alarm". It showed only each ring's first song. Rings come from the Chumby's own log (a once-only calendar alarm
    // leaves the alarm list once it fires: 2026-11-06, "woke up to doesnt work"); the list is the fallback for a Chumby
    // too old to log rings.
    struct Waking: Identifiable, Equatable { let t: Double; let alarm: String; var songs: [Song]; var id: Double { t } }
    static func wakings(_ songs: [Song], _ alarms: [Alarm], _ rings: [Ring], marks: [RingSeen.Mark]? = nil,
                        length: (Song) -> Double? = { _ in nil }, now: Double = Date().timeIntervalSince1970) -> [Waking] {
        let rs = (rings.isEmpty ? listRings(songs, alarms) : rings).sorted { $0.t < $1.t }
        let marks = marks ?? RingSeen.marks
        let byTime = songs.sorted { $0.t < $1.t }
        var out: [Waking] = []
        for (i, r) in rs.enumerated() {
            let next = i + 1 < rs.count ? rs[i + 1].t : .infinity
            let a = alarms.first { $0.name == r.name }
            let plays = min(Double(a?.duration ?? "").flatMap { $0 > 0 ? $0 : nil } ?? 30, 240) * 60
            let snooze = (Double(a?.snooze ?? "").flatMap { $0 > 0 ? $0 : nil } ?? 9) * 60
            let mine = session(byTime, from: r.t, next: min(next, now + 60), plays: plays, snooze: snooze,
                               marks: marks.filter { $0.t >= r.t - 30 && $0.t < next }, length: length)
            guard !mine.isEmpty else { continue }
            let name = r.name.hasPrefix(Alarm.calendarPrefix) ? String(r.name.dropFirst(Alarm.calendarPrefix.count)) : r.name
            out.append(Waking(t: r.t, alarm: name, songs: mine))
        }
        return Array(out.reversed().prefix(8))
    }
    // One ring's songs, oldest first. What the app saw for itself (RingSeen) decides first: a ring it watched end ends
    // there, and one it saw still ringing or snoozing at a moment holds every song up to then. Otherwise the songs tell:
    // one following the last as it finished (its length known) or within a song's length (not) is the alarm still
    // playing; a silence about a snooze long is the re-ring; any other break is the alarm stopped and a song he chose
    // himself, so the ring ends there. Never past the alarm's own length from its last ring, nor into the next ring.
    static func session(_ byTime: [Song], from t0: Double, next: Double, plays: Double, snooze: Double,
                        marks: [RingSeen.Mark], length: (Song) -> Double?) -> [Song] {
        if let end = marks.first(where: { $0.kind == .ended && $0.t > t0 })?.t {
            return dedupe(byTime.filter { $0.t >= t0 - 5 && $0.t < min(end, next) })
        }
        let seen = marks.filter { $0.kind != .ended }.map(\.t).max() ?? 0
        var cap = max(t0 + plays, seen)
        for m in marks where m.kind == .snoozed { if let u = m.until { cap = max(cap, u + plays) } }
        var got: [Song] = []
        for s in byTime where s.t >= t0 - 5 && s.t < next {
            if s.t <= seen { got.append(s); continue }
            guard s.t < cap else { break }
            guard let p = got.last else {
                // The first song: Pandora names it about 12 s into the ring (later when it had to be asked again), or
                // after a snooze pressed before it came. Anything later is music he put on.
                let d = s.t - t0
                guard d <= 180 || (d >= snooze - 30 && d <= snooze + 180) else { break }
                if d > 180 { cap = max(cap, s.t + plays) }
                got.append(s); continue
            }
            let gap = s.t - p.t, l = length(p)
            let flowing = l.map { gap >= $0 - 45 && gap <= $0 + 75 } ?? (gap <= 450)
            // A snooze this phone saw says when it rang again; otherwise it's a silence about a snooze long.
            let reRing = marks.contains { $0.kind == .snoozed && ($0.until.map { s.t >= $0 - 5 && s.t <= $0 + 180 } ?? false) }
                || (gap >= snooze && gap <= snooze + (l ?? 450) + 75)
            if flowing { got.append(s) }
            else if reRing { got.append(s); cap = max(cap, s.t + plays) }
            else { break }
        }
        return dedupe(got)
    }
    // The same song twice in a ring (a Pandora repeat, or a history row logged twice) shows once.
    static func dedupe(_ s: [Song]) -> [Song] {
        var keys = Set<String>()
        return s.filter { keys.insert(SongArt.key($0)).inserted }
    }
    // Every song that may belong to a ring, for looking up covers and lengths before the ring is shown.
    static func candidates(_ songs: [Song], _ alarms: [Alarm], _ rings: [Ring]) -> [Song] {
        let rs = (rings.isEmpty ? listRings(songs, alarms) : rings).sorted { $0.t < $1.t }
        return songs.filter { s in
            guard let i = rs.lastIndex(where: { $0.t <= s.t + 5 }) else { return false }
            return s.t - rs[i].t < 4 * 3600
        }
    }
    // An older Chumby without a ring log: the rings worked out from the alarm list, one for each time an audio alarm
    // came due that a song followed within 45 minutes.
    static func listRings(_ songs: [Song], _ alarms: [Alarm]) -> [Ring] {
        let cal = Calendar.current
        var out: [Ring] = []
        for s in songs.sorted(by: { $0.t < $1.t }) {
            let t = Date(timeIntervalSince1970: s.t)
            var hit: (Date, String)?
            for a in alarms where !a.isPlaceholder && a.type == "audio" {
                var fires: [Date] = []
                if a.when == "once" { if let m = Double(a.time) { fires = [Date(timeIntervalSince1970: m * 60)] } }
                else if let m = Int(a.time) {
                    for back in 0...1 {
                        guard let day = cal.date(byAdding: .day, value: -back, to: t), let f = cal.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: day) else { continue }
                        let w = cal.component(.weekday, from: f) - 1
                        if a.when == "daily" || (a.when == "weekday" && w > 0 && w < 6) || (a.when == "weekend" && (w == 0 || w == 6)) || a.when == Alarm.dayKeys[w] { fires.append(f) }
                    }
                }
                for f in fires where t >= f && t.timeIntervalSince(f) < 45 * 60 { hit = (f, a.name.isEmpty ? alarmLabel(a) : a.name) }
            }
            guard let h = hit, !out.contains(where: { abs($0.t - h.0.timeIntervalSince1970) < 60 }) else { continue }
            out.append(Ring(t: h.0.timeIntervalSince1970, name: h.1))
        }
        return out
    }
    // What's shown: each ring's songs up to the first whose cover hasn't been looked up yet, so a song arrives with its
    // art, never as a blank tile, and a ring only once its first song has. (A song's length comes with its cover, so
    // what joins a ring after it is settled by then.)
    var shown: [Waking] {
        Self.wakings(model.songs, model.state.alarms, model.rings, length: { art.length($0) }).compactMap { w in
            var w = w
            w.songs = Array(w.songs.prefix { art.found[SongArt.key($0)] != nil })
            return w.songs.isEmpty ? nil : w
        }
    }
    var body: some View {
        let list = shown
        if !list.isEmpty {
            // One strip, every song a tile, grouped by ring with its time and alarm over the group (designer, 11-12: the
            // song he wants later is usually the second or third of the morning, so none is hidden behind a tap).
            // Richard, 2026-11-13 (build 281, open portrait): "spacing in what played or whatever is horrific". The covers
            // ran past the card's right edge with 14 pt on the left and none on the right. Now the strip keeps the card's
            // own 20 pt inset on both sides, like every row and heading: it fits whole inside them when it can, and when
            // it can't it scrolls with its covers fading out inside the inset line, never cut by the card's edge.
            let n = CGFloat(list.reduce(0) { $0 + $1.songs.count }), g = CGFloat(list.count)
            let spacing = (n - g) * Self.gap + (g - 1) * Self.groupGap
            let avail = width - 2 * Self.inset
            let fits = width > 0 && n * Self.smallest + spacing <= avail
            let side = fits ? min(Self.largest, (avail - spacing) / n) : Self.peeking(list, avail: avail)
            Section {
                ScrollViewReader { strip in
                ScrollView(.horizontal, showsIndicators: false) {
                    // Not lazy: the card is as tall as its tallest tile always, not the leading group's (a one-song ring
                    // arriving shrank it and cut the captions under its edge, gate 11-12). At most 8 rings.
                    HStack(alignment: .top, spacing: Self.groupGap) {
                        ForEach(list) { w in group(w, side: side).transition(.opacity.combined(with: .scale(scale: 0.92))) }
                    }
                    .onGeometryChange(for: Ends.self) { g in
                        let f = g.frame(in: .named(Self.space))
                        return Ends(start: f.minX >= Self.inset - 1, end: f.maxX <= width - Self.inset + 1)
                    } action: { e in withAnimation(.easeOut(duration: 0.15)) { ends = e } }
                    .padding(.vertical, Self.vertical)
                    .animation(.snappy, value: list.map { $0.songs.map(\.id) })
                    .animation(.snappy, value: side)
                }
                .contentMargins(.horizontal, Self.inset, for: .scrollContent)
                .scrollDisabled(fits)
                // For the build's film: the strip carried to its end and back, as a drag would.
                .task {
                    guard ChumbyModel.pose == "wokescroll" else { return }
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    if let last = shown.last?.id { withAnimation(.smooth(duration: 1.2)) { strip.scrollTo(last, anchor: .trailing) } }
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if let first = shown.first?.id { withAnimation(.smooth(duration: 1.2)) { strip.scrollTo(first, anchor: .leading) } }
                }
                }
                // Which ends have more past them, read from where the covers themselves sit in the strip's visible
                // bounds (the scroll geometry's own sums left the far end faded with the last cover whole on the line:
                // gate on 1075bc4).
                .coordinateSpace(.named(Self.space))
                // The covers are seen only inside the card's insets; on a side with more to scroll to they fade out over
                // the last 28 pt before the inset line, so a cover leaving is a fade, never a cut.
                .mask {
                    HStack(spacing: 0) {
                        Color.clear.frame(width: Self.inset)
                        LinearGradient(colors: [.black.opacity(fits || ends.start ? 1 : 0), .black], startPoint: .leading, endPoint: .trailing).frame(width: Self.fade)
                        Color.black
                        LinearGradient(colors: [.black, .black.opacity(fits || ends.end ? 1 : 0)], startPoint: .leading, endPoint: .trailing).frame(width: Self.fade)
                        Color.clear.frame(width: Self.inset)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .listRowInsets(EdgeInsets())
            } header: { SectionHead(icon: "sunrise.fill", text: "Woke up to") }
        }
    }
    struct Ends: Equatable { var start = true, end = true }
    static let space = "wokeStrip"
    @State private var ends = Ends()
    // One spacing system with the rows and headings around it: the card's 20 pt inset on both sides and 16 pt above and
    // below; 20 pt between rings and 10 pt between a ring's songs; the header 8 pt over its covers, captions 8 pt under.
    static let gap: CGFloat = 10, groupGap: CGFloat = 20, inset: CGFloat = SoloCard.inset, vertical: CGFloat = 16, fade: CGFloat = 28
    // Richard, 12-14: "also woke up to is to small and such". The covers were 92 to 120 pt scrolling (most mornings), with
    // captions at subheadline and footnote; now 132 to 168 pt, and every word a size up.
    static let smallest: CGFloat = 132, largest: CGFloat = 220, peekLargest: CGFloat = 168
    // Scrolling, the cover size (132 to 168 pt) at which the cover met at the inset line shows between a third and
    // two thirds of itself at rest: a real part of a cover that says "more", never a sliver of letters in the fade.
    static func peeking(_ list: [Waking], avail: CGFloat) -> CGFloat {
        for side in stride(from: smallest, through: peekLargest, by: 1) {
            var x: CGFloat = 0
            search: for (gi, w) in list.enumerated() {
                if gi > 0 { x += groupGap - gap }
                for _ in w.songs {
                    if x + side > avail {
                        let shown = (avail - x) / side
                        if shown >= 0.34 && shown <= 0.67 { return side }
                        break search
                    }
                    x += side + gap
                }
            }
        }
        return smallest
    }
    // A ring: when it rang and which alarm, over its songs in the order they played. One cover wide, the alarm's name
    // gives way so the time is never clipped.
    func group(_ w: Waking, side: CGFloat) -> some View {
        // A week or more back, the date too, so two Saturdays never read alike. An unnamed ring is its time alone.
        // Each shorter in turn, so one cover wide the header still says the day whole: "Sat, Nov 7" (gate 11-12).
        let at = Date(timeIntervalSince1970: w.t)
        let dated = Date().timeIntervalSince(at) >= 6 * 86400
        let day = at.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        let when = dated ? day + " · " + at.formatted(.dateTime.hour().minute()) : at.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        let wide = CGFloat(w.songs.count) * side + CGFloat(w.songs.count - 1) * Self.gap
        return VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                if !w.alarm.isEmpty { Text("\(when) · \(w.alarm)").lineLimit(1) }
                Text(when).lineLimit(1)
                if dated { Text(day).lineLimit(1) }
            }
            .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            .frame(width: wide, alignment: .leading)
            .accessibilityLabel(w.alarm.isEmpty ? when : "\(w.alarm), \(when)")
            HStack(alignment: .top, spacing: Self.gap) {
                ForEach(w.songs) { s in
                    tile(s, side: side).transition(.opacity.combined(with: .scale(scale: 0.92)))
                }
            }
        }
    }
    func tile(_ s: Song, side: CGFloat) -> some View {
        let f = art.found[SongArt.key(s)]
        return Button {
            var c = URLComponents(string: "https://music.apple.com/search")!
            c.queryItems = [.init(name: "term", value: s.artist + " " + s.title)]
            if let u = f?.link ?? c.url { openURL(u) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                ZStack {
                    if let i = f?.image { Image(platform: i).resizable().scaledToFill().transition(.opacity) }
                    else if f != nil {
                        // Looked for and none found: the octopus on the Chumby's own blue, never a grey box.
                        ZStack {
                            ChumbyPalette.hex(0x2c5bae)
                            OctopusMark(color: .white.opacity(0.9), eyes: ChumbyPalette.hex(0x2c5bae)).padding(side * 0.23)
                        }
                        .transition(.opacity)
                    } else {
                        // Still on its way (rare, as covers are fetched at launch and kept): a plain tile, no stand-in art.
                        GlassRow().transition(.opacity)
                    }
                }
                .frame(width: side, height: side).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.bottom, 6)
                // Every caption starts 8 pt under its cover, on the covers' one top line, the artist straight under its
                // title (a grid reserving the tallest title's room left a blank line under every one-line title: CI
                // 9fb78de).
                // The title without Pandora's release notes ("(Album Version)", "(2022 Remaster)"). No time under each song
                // after the first (12-17, "weird formatting": every caption but the first ran a line longer, so no two
                // tiles ended alike); the ring's line over the group says when it rang.
                // At most two lines of title and one of artist (12-17 CI on his real ring: "Step On Me (Sped Up Version)"
                // by "The Cardigans, Speed Radio & Kuya Magik" ran six lines and left a blank band under every other tile).
                Text(CoverMatch.shown(s.title)).font(.body.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Text(s.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: side, alignment: .leading)
        }
        .buttonStyle(.plain)
        .onAppear { art.look(s) }
        .accessibilityLabel("\(CoverMatch.shown(s.title)) by \(s.artist). Opens in Apple Music.")
    }
}

// MARK: - Alarms
struct AlarmsTab: View {
    @EnvironmentObject var model: ChumbyModel
    @ObservedObject private var wake = CalendarWake.shared
    @State private var turningOn = false
    @Environment(\.paneLayout) private var wide
    @Environment(\.colorScheme) private var scheme
    @State private var editing: EditTarget?
    @State private var removing: String?
    @State private var posed = false
    @AppStorage("missedDismissed") private var dismissedRaw = ""
    struct EditTarget: Identifiable { let alarm: Alarm?; var nap = false; var id: String { (nap ? "nap-" : "") + (alarm?.key ?? "new") } }
    // Each editor grows out of the row that opened it and shrinks back into it, the iOS zoom, rather than a sheet rising
    // from the foot with no tie to what was tapped (Richard, 2026-11-07: "the animation to edit like the calendar alarm
    // sucks").
    @Namespace private var editNS

    var dismissed: Set<String> { Set(dismissedRaw.split(separator: "\n").map(String.init)) }
    // Why, for what's listed: a ring with no sound wasn't the Chumby being frozen or off (designer, 11-12).
    var missedWhy: String {
        let silent = missed.contains { $0.silent == true }, other = missed.contains { $0.silent != true }
        let these = missed.count == 1 ? "it" : "these"
        if silent && other { return "The Chumby was frozen or off when some came due." }
        if silent { return "The Chumby rang, but no sound came from \(missed.count == 1 ? "it" : "them")." }
        return "The Chumby was frozen or off when \(these) came due."
    }
    var missed: [ChumbyState.Missed] { model.state.missed.filter { Date().timeIntervalSince1970 - $0.at < 86400 && !dismissed.contains($0.id) }.suffix(3).reversed().map { $0 } }
    // A "just this once" standing in for one of these is told on that alarm's row, never listed as an alarm of its own.
    var folded: String? { model.state.justOnce().flatMap { $0.original != nil ? $0.alarm.key : nil } }
    // A one-off whose time is long gone can never ring again and is cleared at the next save; until then it isn't listed
    // as an alarm that's "off" (11-10: yesterday's one-off and its "just this once" sat in his list as two dead rows).
    var mine: [Alarm] { model.state.alarms.filter { !$0.isPlaceholder && $0.name != "Catch-up" && !$0.isCalendar && $0.name != "Nap" && $0.key != folded && !ChumbyState.isExpired($0, chumby: model.state.chumbyNow) }.sorted { $0.localMinutes < $1.localMinutes } }
    // An editor is the system's sheet in every posture, with its Cancel and Save as the sheet's toolbar items.
    func edit(_ a: Alarm?) { editing = EditTarget(alarm: a) }
    // The nap's editor: the nap set, or a new one.
    func editNap(_ a: Alarm?) { editing = EditTarget(alarm: a, nap: true) }
    // A day, or Calendar settings, is a page pushed over Alarms in every posture, with the system's Back and edge swipe
    // (it was swapped into the right pane open flat, with a Done of its own: Richard, 2026-11-23).
    func openDay(_ k: String) { let nav = AlarmsNav.shared; if nav.day != k { nav.day = k }; model.alarmsPage = true }
    func openSettings() { let nav = AlarmsNav.shared; if nav.day != nil { nav.day = nil }; model.alarmsPage = true }
    // Calendar settings' views made once, in the window and never seen (PageWarm), half a second after Alarms first shows
    // (soon enough for a tap just after launch), so the first push costs what every later one does: the first slid in 1.6
    // to 2.4 s late on the build's Release films against about 0.2 s after, the runtime looking up the page's types for the
    // first time (gate 2 on chumby-fix-1127). Not mid-scroll or mid-slide, and not if a page has opened first.
    func prewarmSettings() {
        #if canImport(UIKit)
        guard !PageWarm.asked("settings") else { return }
        let model = self.model
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            for _ in 0..<20 where ScrollHold.holding || NavTransit.shared.active { try? await Task.sleep(nanoseconds: 250_000_000) }
            guard !AlarmsNav.shared.page, model.tab == 2, UIApplication.shared.applicationState == .active else { return }
            PageWarm.run("settings", [AnyView(CalendarWakeSettings().environmentObject(model))])
        }
        #endif
    }

    // For the build's film: a row to bring on screen, so the nap's chip and countdown are filmed, not run below the fold.
    @State private var scrollTo: String?
    // Calendar settings or a day over Alarms is a real push, with the system's own Back and its edge swipe, laid out by
    // iOS the Duo's way (the top of the side strip folded and open in landscape, the top bar open in portrait): Apple's
    // HIG for iPhone Duo, "Vertical controls"; Richard, 2026-11-08: "the back button is retarded and not iphone duo
    // standard". It slides as the system's pages do, whole: the zoom (11-07) resized the page as it went, so its rows
    // re-laid themselves out under the finger (Richard, 2026-11-09: "when u swipe a page off screen the elements
    // compact as u do so … make sure that doesnt occur anywhere"). The zoom stays on the sheets, which aren't swiped off.
    var body: some View {
        ScrollViewReader { proxy in
            page.onChange(of: scrollTo) { _, id in if let id { withAnimation(.smooth(duration: 0.6)) { proxy.scrollTo(id, anchor: .center) } } }
        }
    }
    // Folded, top to bottom as he uses it: what rings next (with Skip), then his own alarms, then the calendar's, then a
    // nap. Open, his own sit under the hero on the left and the calendar's and the nap on the right, always: My alarms
    // first and Calendar under it in every posture (Richard, 2026-11-10). The two kinds never look alike: the calendar's
    // have a coral page-of-a-calendar tile and say which event and how long before it; his own have a blue alarm tile
    // and say when they repeat (Richard, 2026-11-05: "theres little to no distinction between daily alarms and calendar
    // alarms its just super unintuitive"). Night times moved to Tinker, and "Woke up to" to Sounds.
    var page: some View {
        TwoPane {
            // Add alarm is never a loose circle: it's the last row of My alarms (below).
            PageTitle("Alarms")
            if !model.ringSaysAway { ReachRow() }
            PhoneAlertsRow()
            if model.sys.ringing != nil { Section { RingingCard() } }
            else if model.birdsong != nil { Section { BirdsongCard() } }
            Section { glance }
            if !missed.isEmpty {
                Section {
                    ForEach(missed) { m in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                RowNote(icon: "alarm.waves.left.and.right.fill", text: m.silent == true ? "Rang with no sound" : m.rang ? "Rang late" : "Missed")
                                Text([Date(timeIntervalSince1970: m.at).formatted(.dateTime.weekday(.abbreviated).hour().minute()), m.name.hasPrefix(Alarm.calendarPrefix) ? String(m.name.dropFirst(Alarm.calendarPrefix.count)) : m.name].filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer(minLength: 0)
                            // Put away with the mark beside it, never a swipe that slides the row off its card.
                            RowRemove(label: "Dismiss", icon: "xmark.circle.fill") { withAnimation(.snappy) { dismissedRaw = (dismissed.union([m.id])).joined(separator: "\n") } }
                        }
                    }
                } footer: { SectionFoot(missedWhy) }
            }
            yours
            // Open flat, under his alarms; folded and upright, after the nap, so the alarms themselves come first.
            if wide { AlarmRingSettings() }
        } right: {
            // The nap keeps one place, under the calendar's, open or folded, whatever the calendar's doing: it used to
            // cross panes whenever the calendar had nothing listed, so it was never in one place.
            calendar
            nap
            if !wide { AlarmRingSettings() }
            PhoneRingSettings()
        }
        .seaList()
        // A nap set or called off moves anything it touches (the next alarm, the chip) in one spring, never in one frame.
        .animation(.snappy, value: model.napDue)
        .onChange(of: model.napDue) { _, _ in napMoves() }
        // Back on this tab with the rows behind the Chumby (a change that came while it was away): put right at once.
        .onAppear { if napSwap == nil, napRowShown != (model.napDue != nil) { napRows = model.napDue != nil; napFaded = false } }
        .environment(\.openCalendarSettings, { openSettings() })
        .modifier(AlarmsPagePush())
        // Edge to edge (fillCover), with the zoom from its row.
        .fillCover(item: $editing) { t in AlarmEditor(original: t.alarm, nap: t.nap).environmentObject(model).zoomed(from: t.id, in: editNS) }
        // Pulled down, the calendar is read again too, so "Pull down to try again" under Calendar is true.
        .refreshable { await model.loadState(); if wake.rules.enabled, wake.note != nil { await wake.sync() } }
        .onChange(of: model.addAlarm) { _, _ in edit(nil) }
        .onChange(of: model.openAlarm) { _, k in openAsked(k) }
        .onAppear {
            // Coming back from Calendar settings or a day, the plan is already fresh, so Alarms doesn't read the calendar
            // again in the first frame of the slide back.
            if AlarmsNav.shared.returning { AlarmsNav.shared.returning = false } else { wake.refreshPlan() }
            AlertGaps.shared.refresh()
            prewarmSettings()
            openAsked(model.openAlarm)
            guard !posed else { return }
            posed = true
            switch ChumbyModel.pose {
            // A moment late: on the first appearance the posture isn't read yet (PaneReader starts wide), and open
            // upright the pose opened the pane that isn't shown there instead of pushing the page.
            case "calsettings": Task { try? await Task.sleep(nanoseconds: 1_200_000_000); openSettings() }
            case "shifts": Task { try? await Task.sleep(nanoseconds: 1_500_000_000); scrollTo = "shifts" }
            case "whenring", "backup": Task { try? await Task.sleep(nanoseconds: 1_500_000_000); scrollTo = "whenring" }
            // For the build's timings of the push: once the launch has settled, Calendar settings opened, taken back and
            // opened again twice, so the first open and the later ones are each timed in the swipe log.
            case "calpushes":
                Task {
                    try? await Task.sleep(nanoseconds: 7_000_000_000)
                    for i in 0..<3 {
                        SwipeLog.note("push \(i + 1) asked")
                        openSettings()
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        if i < 2 { SwipeLog.note("pop \(i + 1) asked"); model.alarmsPage = false; try? await Task.sleep(nanoseconds: 2_500_000_000) }
                    }
                }
            // A day with a lead of its own and a label (the row then shows no "· usual"); "caldayusual" puts it back on film.
            case "caldaylead", "caldayusual":
                if let w = wake.plan.first {
                    wake.rules.leadOverrides[w.key] = w.ruleLead == 120 ? 90 : 120
                    wake.rules.dayEdits[w.key] = DayEdit(label: "Early start")
                    openDay(w.key)
                }
            case "template": openSettings()
            case "calday", "caldaymissing": if let k = wake.plan.first?.key { openDay(k) }
            case "caldayaside": if let k = wake.plan.first?.key { openDay(k) }
            // The day's row brought on screen; on film, its switch flipped on (the wake rings too) and back off.
            case "calaside", "calasidefilm":
                Task {
                    // By the row's own ForEach identity (its key): an .id inside a List row isn't found by scrollTo.
                    for _ in 0..<40 where wake.plan.first?.standsAside == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    if let k = wake.plan.first?.key { scrollTo = k }
                    guard ChumbyModel.pose == "calasidefilm" else { return }
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if let w = wake.plan.first { withAnimation { wake.setRings(w, true, in: model.state) } }
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if let w = wake.plan.first { withAnimation { wake.setRings(w, false, in: model.state) } }
                }
            // The build's other states of a taken day: brought back, skipped by hand, and an ordinary shift day (Monday's).
            case "caldayback": if let w = wake.plan.first { wake.rules.ringAnyway.insert(w.key); openDay(w.key) }
            case "caldayskipped": if let w = wake.plan.first { wake.rules.skipped.insert(w.key); openDay(w.key) }
            case "calskippedrow":
                Task {
                    if let w = wake.plan.first { wake.rules.skipped.insert(w.key) }
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    if let k = wake.plan.first?.key { scrollTo = k }
                }
            case "caldayplain": if wake.plan.count > 2 { openDay(wake.plan[2].key) }
            case "caldaypast": if let k = wake.plan.first?.key { openDay(k) }
            // On film: the day's page, its switch flipped on (the wake rings too) and off again.
            case "caldayasidefilm":
                Task {
                    for _ in 0..<40 where wake.plan.first?.standsAside == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
                    if let k = wake.plan.first?.key { openDay(k) }
                    try? await Task.sleep(nanoseconds: 3_500_000_000)
                    if let w = wake.plan.first { withAnimation { wake.setRings(w, true, in: model.state) } }
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if let w = wake.plan.first { withAnimation { wake.setRings(w, false, in: model.state) } }
                }
            // The no-work switch in the editor of his omg (the mock's precedence list).
            case "editornowork":
                Task {
                    for _ in 0..<30 where !mine.contains(where: { $0.name == "omg" }) { try? await Task.sleep(nanoseconds: 100_000_000) }
                    edit(mine.first { $0.name == "omg" } ?? Alarm())
                }
            // A day with its own settings: a set time 25 minutes earlier than usual and a label of its own.
            case "caldayedit":
                if let w = wake.plan.first {
                    wake.rules.dayEdits[w.key] = DayEdit(wakeAt: w.wake.addingTimeInterval(-25 * 60).timeIntervalSince1970, label: "Early start")
                    openDay(w.key)
                }
            // A day with its own sound: the mock's radio station and a 15-minute snooze, the other days on the shared set.
            case "caldayown":
                // Once the mock's list (with its radio station) has come in.
                Task {
                    for _ in 0..<30 where model.state.streams.isEmpty { try? await Task.sleep(nanoseconds: 100_000_000) }
                    guard let w = wake.plan.first else { return }
                    var own = Alarm(); own.snooze = "15"
                    var radio = SoundChoice(); radio.kind = "stream"
                    _ = radio.apply(to: &own, state: model.state, stations: model.pandoraStations)
                    wake.rules.dayEdits[w.key] = DayEdit(own: own)
                    openDay(w.key)
                }
            // A calendar day moved for that day alone by "just this once": its own time, 25 minutes later than usual.
            case "calonce": if let w = wake.plan.first { wake.rules.dayEdits[w.key] = DayEdit(wakeAt: w.wake.addingTimeInterval(25 * 60).timeIntervalSince1970) }
            case "editor": edit(mine.first ?? Alarm())
            case "editornew": edit(nil)
            // For the build's film: a new alarm made and saved (the editor saves it itself), the list taking it in.
            case "newalarmdemo": Task { try? await Task.sleep(nanoseconds: 2_500_000_000); edit(nil) }
            // For the build's film (12-25): his first alarm opened, moved seven minutes later and saved (the editor does
            // both itself); its row must show the new time as the editor closes, never the old one first.
            case "editsavedemo": Task { try? await Task.sleep(nanoseconds: 2_500_000_000); if let a = mine.first { edit(a) } }
            // His own alarms and the nap brought on screen, folded, for their shot.
            case "alarmsmine", "napset": Task { try? await Task.sleep(nanoseconds: 1_500_000_000); scrollTo = "nap" }
            // For the build's film (the mock's livenap scene, whose saves answer after 4 s): the nap brought on screen and
            // switched off as he did on 12-14, then flicked again while the Chumby works, which must send nothing more.
            case "napswitch":
                Task {
                    try? await Task.sleep(nanoseconds: 1_500_000_000); scrollTo = "nap"
                    for _ in 0..<50 where model.napAlarm == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
                    try? await Task.sleep(nanoseconds: 3_000_000_000); model.switchNap(false)
                    try? await Task.sleep(nanoseconds: 600_000_000); model.switchNap(false)
                }
            // The nap set (the mock's nap scene) opened in its editor.
            case "napeditor":
                Task {
                    for _ in 0..<30 where model.napAlarm == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
                    editNap(model.napAlarm)
                }
            case "failure":
                Task {
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    if let a = mine.first { model.change(.toggle(a, !a.isOn)) }
                }
            // Opens the alarm's editor, then its "just this once" sheet and the warning that Set would replace the skip
            // already set (the mock's skipped scene), for the shot.
            case "reskip": if let a = mine.first { edit(a) }
            case "alarmsdemo":
                // For the build's film: Settings in and out, then a calendar day and an alarm's editor each in and out (the
                // zoom from their rows), then down to the nap, where a 10-minute nap is started, counts down for a while
                // and is called off, all on screen.
                Task {
                    try? await Task.sleep(nanoseconds: 2_000_000_000); openSettings()
                    try? await Task.sleep(nanoseconds: 2_500_000_000); model.alarmsPage = false
                    try? await Task.sleep(nanoseconds: 1_200_000_000); if let k = wake.plan.first?.key { openDay(k) }
                    try? await Task.sleep(nanoseconds: 2_500_000_000); model.alarmsPage = false
                    try? await Task.sleep(nanoseconds: 1_200_000_000); if let a = mine.first { edit(a) }
                    try? await Task.sleep(nanoseconds: 2_500_000_000); editing = nil
                    try? await Task.sleep(nanoseconds: 1_200_000_000); scrollTo = "nap"
                    try? await Task.sleep(nanoseconds: 1_200_000_000); UserDefaults.standard.set(10, forKey: "napLength"); await model.nap(10)
                    try? await Task.sleep(nanoseconds: 4_500_000_000); await model.cancelNap()
                }
            default: break
            }
        }
    }

    // What rings next, first, so it never has to be worked out from the list: what kind it is, the time, when, and Skip.
    @State private var skipping = false
    @ViewBuilder var glance: some View {
        if !model.stateKnown && model.unreachable {
            // Out of reach, no spinner promising an answer that can't come: the Offline row above says why.
            Text("What rings next shows once the Chumby answers.").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 6)
        } else if !model.stateKnown {
            HStack(spacing: 10) {
                ProgressView()
                VStack(alignment: .leading, spacing: 3) {
                    Text("Reaching the Chumby…").foregroundStyle(.secondary)
                    Text("What rings next shows once it answers.").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 6)
        } else if let n = model.nextRing() {
            // A "just this once" standing behind the Chumby's skip is that alarm moved for one ring, never a skip: the
            // moved time leads, the usual one is said in words, and "Back to 6:45 AM" takes it back (Richard,
            // 2026-11-08: "i dont like that it shows as a skip").
            let moved = model.state.justOnce().flatMap { $0.pinned && $0.alarm.key == n.alarm.key ? $0 : nil }
            let shownAlarm = moved?.original ?? n.alarm
            let fromCalendar = shownAlarm.isCalendar
            let skippedNow = model.state.skipped.map { $0.date > Date() } == true
            VStack(alignment: .leading, spacing: 3) {
                // A plain skip shows here too, with its Undo, so the time below never looks as if the skipped one vanished.
                if moved == nil, let s = model.state.skipped, s.date > Date() {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(clockParts(s.date).0 + " " + clockParts(s.date).1).font(.custom("Trebuchet MS", size: 17).weight(.bold)).strikethrough().foregroundStyle(.secondary)
                        Text("Skipped").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 8)
                        Button("Undo") { Task { await model.unskip() } }
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.tint).buttonStyle(.borderless)
                    }
                    .padding(.bottom, 4)
                }
                // What kind it is, in that kind's colour, the same glyph as its row below.
                SectionHead(icon: fromCalendar ? "calendar" : "alarm.fill",
                            text: (skippedNow && moved == nil ? "Then" : "Next alarm") + " · " + { let k = kindWord(shownAlarm); return k.prefix(1).uppercased() + k.dropFirst() }(),
                            color: fromCalendar ? ChumbyPalette.cal(scheme == .dark) : ChumbyPalette.acc(scheme == .dark))
                // The time opens the alarm it belongs to, as its row below does (Richard, 2026-11-14: "when editing alarms be
                // able to tap to edit"): the largest thing on the page was the one alarm that couldn't be tapped.
                // One target for the whole card (below), never a button that could draw itself dimmed.
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    let c = clockParts(n.at)
                    Text(c.0).font(.custom("Trebuchet MS", size: 52).weight(.bold)).monospacedDigit().contentTransition(.numericText())
                    Text(c.1).font(.custom("Trebuchet MS", size: 22).weight(.bold)).contentTransition(.numericText())
                    Spacer(minLength: 0)
                }
                HStack(alignment: .center, spacing: 10) {
                    // How long until it rings sits under the time, with the day: at the time's right, the card's top
                    // corner, the status bar's clock and Wi-Fi covered it once the page scrolled (gate dd1a, 276).
                    // Moved for one ring, the day line says so in few words ("Monday · Work · just this once"); the
                    // button beside it carries the usual time ("Back to 6:45 AM"), so it isn't said twice. Both lines
                    // keep one pitch, and the button centres on the two as Skip does.
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(dayWord(n.at)) · \((fromCalendar ? CalendarWake.shared.eventLine(name: shownAlarm.name, at: moved?.usual ?? n.at) : nil) ?? alarmLineStart(shownAlarm))" + (moved?.usual != nil ? " · just this once" : ""))
                            .foregroundStyle(.secondary).lineLimit(2).contentTransition(.numericText())
                        UntilText(at: n.at).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if let moved, let u = moved.usual {
                        // Back to the usual: the skip taken back and the one-off removed, in that order (undoJustOnce).
                        Button {
                            skipping = true
                            Task { if let why = await model.undoJustOnce() { model.fail("skip", why) }; skipping = false }
                        } label: {
                            Group { if skipping { ProgressView() } else { Text("Back to \(u.formatted(date: .omitted, time: .shortened))") } }
                                .font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize().frame(minHeight: 30).padding(.horizontal, 4)
                        }
                        .buttonStyle(.glass).disabled(skipping || model.unreachable).opacity(model.unreachable ? 0.45 : 1)
                        .accessibilityLabel("Back to the usual \(u.formatted(date: .omitted, time: .shortened)) alarm")
                    } else if n.alarm.name == "Nap", model.sys.ringing == nil {
                        // A nap isn't skipped, it's called off: the same as the nap row's switch and its editor (Richard,
                        // 2026-11-10: a nap's card says "Cancel nap").
                        Button {
                            skipping = true
                            Task { await model.cancelNap(); skipping = false }
                        } label: {
                            Group { if skipping { ProgressView() } else { GlassKeyLabel(title: "Cancel nap", symbol: "xmark") } }
                                .font(.subheadline.weight(.semibold)).frame(minWidth: 64, minHeight: 30)
                        }
                        .buttonStyle(.glass).disabled(skipping || model.unreachable).opacity(model.unreachable ? 0.45 : 1)
                        .accessibilityLabel("Cancel the nap")
                    } else if model.state.skipKnown && !skippedNow && model.sys.ringing == nil {
                        // The one thing he'd reach for here: let it pass. Only on a Chumby that can skip, and not twice.
                        Button {
                            skipping = true
                            Task { await model.skipNext(); skipping = false }
                        } label: {
                            Group { if skipping { ProgressView() } else { GlassKeyLabel(title: "Skip", symbol: "forward.end.fill") } }
                                .font(.subheadline.weight(.semibold)).frame(minWidth: 64, minHeight: 30)
                        }
                        .buttonStyle(.glass).disabled(skipping || model.unreachable).opacity(model.unreachable ? 0.45 : 1)
                        .accessibilityLabel("Skip the \(clockParts(n.at).0) \(clockParts(n.at).1) alarm")
                    }
                }
                if let f = model.failed("skip") { FailNote(text: f, dismiss: model.dismissal("skip")) }
                // No "just this once" door here: Home's card and the alarm's own editor have it (Richard, 2026-11-10).
            }
            .padding(.vertical, 2)
            // The whole card opens the alarm; Skip, Undo and "Back to" on it keep their own taps.
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { openNext(shownAlarm) }
            .accessibilityAction(named: "Open this alarm") { openNext(shownAlarm) }
            // A nap starting or called off rolls the time over rather than swapping it.
            .animation(.snappy, value: n.at)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    OctopusMark(color: ChumbyPalette.hex(0x2c5bae).opacity(0.7), blink: 0.08).frame(width: 34)
                    Text("No alarm set. Sleep in.").foregroundStyle(.secondary)
                }
                // With the calendar's wake-ups switched off and nothing else set, his usual alarm is one tap away, named,
                // so "nothing set" is never where switching the calendar off quietly leaves him (2026-11-10). Switching
                // on an alarm already in the list is not a new alarm, so nothing else is touched.
                if !wake.rules.enabled, !model.unreachable, let a = model.deviceState.usualAlarm(rings: model.rings) {
                    Button { model.change(.toggle(a, true)) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("Turn on \(a.spoken)", systemImage: "alarm.fill").font(.body.weight(.semibold))
                                .foregroundStyle(ChumbyPalette.acc(scheme == .dark))
                            Text("\(a.clock) \(a.meridiem) · \(a.whenText) · \(a.soundText)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Switches that alarm on")
                    MarkNote(mark: a.key)
                }
            }
        }
    }

    // What the hero's alarm opens: his own in its editor, the nap in the nap's, the calendar's in that day's page (where a
    // calendar alarm is changed). The Chumby's own helpers (the catch-up) have nothing to open.
    func planned(_ a: Alarm) -> PlannedWake? {
        wake.plan.first { CalendarWake.alarmName($0) == a.name && CalendarWake.minutes($0.wake) == a.time } ?? wake.plan.first { CalendarWake.alarmName($0) == a.name }
    }
    // Asked from another page (model.openAlarm): opened once the tab has come in, so the editor isn't lost to the switch.
    func openAsked(_ k: String?) {
        guard let k else { return }
        model.openAlarm = nil
        guard let a = model.state.alarms.first(where: { $0.key == k }) ?? (k == "Nap" ? model.napAlarm : nil) else { return }
        Task { try? await Task.sleep(nanoseconds: 350_000_000); openNext(a) }
    }
    func openNext(_ a: Alarm) {
        if a.name == "Nap" { editNap(model.napAlarm ?? a) }
        // A calendar alarm the plan doesn't hold (not loaded yet, or an old one): the calendar's own page.
        else if a.isCalendar { if let w = planned(a) { openDay(w.key) } else { openSettings() } }
        else if a.name != "Catch-up" && !a.isPlaceholder { edit(a) }
    }
    // What kind of alarm it is, in a few words, for the hero's heading.
    func kindWord(_ a: Alarm) -> String {
        if a.isCalendar { return "from your calendar" }
        if a.name == "Nap" { return "nap" }
        if a.name == "Catch-up" { return "catch-up" }
        switch a.when {
        case "once": return "one time"
        case "daily": return "every day"
        case "weekday": return "weekdays"
        case "weekend": return "weekends"
        default: return a.whenText
        }
    }
    // His own alarms: blue alarm tiles, each saying when it repeats and what it plays.
    var yours: some View {
        Section {
            ForEach(mine, id: \.key) { a in
                AlarmRow(clock: (a.clock, a.meridiem), title: a.name.isEmpty ? "Alarm" : a.name,
                         detail: [a.whenUnlessNamed, a.soundText].filter { !$0.isEmpty }.joined(separator: " · "), on: a.isOn, mark: a.key,
                         tile: AnyView(AlarmTile(calendarDay: nil, on: a.isOn)),
                         tap: { edit(a) },
                         toggle: Binding(get: { a.isOn }, set: { on in
                             // Switching off a "just this once" puts the usual time back, never leaving both quiet.
                             if !on, JustOnce.isOne(a), let j = model.state.justOnce(), j.alarm.key == a.key, j.canUndo {
                                 Task { if let why = await model.undoJustOnce() { model.fail("skip", why) } }
                             } else { model.change(.toggle(a, on)) }
                         })) {
                    // Quiet today because the calendar set today's alarm: said here, where he'd look for why it didn't ring.
                    if let q = model.state.quietToday(a) { RowNote(icon: "calendar", text: q.words(), color: .secondary) }
                    if JustOnce.isOne(a), let j = model.state.justOnce(), j.alarm.key == a.key {
                        if let r = j.replaces { RowNote(icon: "clock.arrow.circlepath", text: "In place of the \(r.date.formatted(date: .omitted, time: .shortened)), just this once", color: .secondary) }
                        else if j.orphan, let u = j.usual { RowNote(icon: "exclamationmark.circle.fill", text: "The usual \(u.formatted(date: .omitted, time: .shortened)) isn’t skipped, so both ring") }
                    }
                    // Its one ring moved or changed, said here on the alarm it belongs to (the one-off isn't listed).
                    if let j = model.state.justOnce(), j.original?.key == a.key {
                        if j.pinned { RowNote(icon: "clock.arrow.circlepath", text: "Just this once: \(chumbyJustDay(j.at)) at \(j.at.formatted(date: .omitted, time: .shortened)), \(j.alarm.soundText)", color: .secondary) }
                        else if j.orphan, let u = j.usual { RowNote(icon: "exclamationmark.circle.fill", text: "Both will ring: \(u.formatted(date: .omitted, time: .shortened)) and the just-this-once ring at \(j.at.formatted(date: .omitted, time: .shortened))") }
                    }
                }
                .zoomSource(a.key, in: editNS)
                MarkNote(mark: a.key, open: { edit(a) }).noteRow(lead: 56)
            }
            // The end of the card: one row, tapped anywhere, as Channels' Add widgets. Nothing floats over the page, so
            // nothing can cover the Nap chips under it (Richard's Alarms shot, 2026-11-05).
            AddRow("Add alarm", note: model.stateKnown && mine.isEmpty ? "None of your own yet" : nil, tiles: !mine.isEmpty) { edit(nil) }
            .accessibilityLabel("Add an alarm")
            .zoomSource("new", in: editNS)
        } header: { SectionHead(icon: "alarm", text: "My alarms", color: ChumbyPalette.acc(scheme == .dark)) } footer: {
            if model.state.pending { SectionFoot("The Chumby is putting your last change in place.") }
        }
    }

    // A nap set or called off is three moves, one after the other, never two sets of rows drawn over each other (the
    // list's own row change crossfaded the chips and the nap's row for about a tenth of a second): what's there fades
    // out to a trace, the rows change places, and what's new fades in. `napRows` is which rows the
    // list holds; until the first change it's as the Chumby said when the tab was first drawn (`napFirst`), so the rows
    // only ever change inside the three moves; its `due` keeps the row's time while the row fades out.
    final class NapFirst { var row: Bool?; var due: Date? }
    @State private var napFirst = NapFirst()
    @State private var napRows: Bool?
    @State private var napFaded = false
    @State private var napSwap: Task<Void, Never>?
    static let napFade = 0.12, napSettle = 0.22
    var napRowShown: Bool {
        if napFirst.row == nil { napFirst.row = model.napDue != nil }
        return napRows ?? napFirst.row ?? false
    }
    var napDueShown: Date? {
        if let d = model.napDue { napFirst.due = d }
        return model.napDue ?? napFirst.due
    }
    func napMoves() {
        guard (model.napDue != nil) != napRowShown || napSwap != nil else { return }
        napSwap?.cancel()
        napSwap = Task { @MainActor in
            withAnimation(.easeOut(duration: Self.napFade)) { napFaded = true }
            try? await Task.sleep(nanoseconds: UInt64(Self.napFade * 1e9))
            guard !Task.isCancelled else { return }
            withAnimation(.snappy(duration: Self.napSettle)) { napRows = model.napDue != nil }
            // The new rows come up as the card takes their size, a frame behind the old ones going: the card is never
            // left standing empty (gate, 11-20: it sat empty for a third of a second while it settled first).
            try? await Task.sleep(nanoseconds: 17_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: Self.napSettle)) { napFaded = false }
            napSwap = nil
        }
    }
    // The heading says what a chip does, so "20 min" reads as a nap that rings in 20 minutes, not a setting; with a nap
    // set, the row says the rest.
    var nap: some View {
        Section { NapSection(row: napRowShown, faded: napFaded, due: napDueShown, edit: editNap).id("nap").zoomSource("nap-" + (model.napAlarm?.key ?? "new"), in: editNS) } header: {
            NapHead(set: model.napDue != nil, color: ChumbyPalette.sub(scheme == .dark))
        }
    }
    // The rule first, said plainly, and changed only as a rule; then the alarms it has set, checked against what the
    // Chumby really holds. A row opens that day, which is also changed only as "how long before".
    var ruleRow: some View {
        Button { openSettings() } label: {
            HStack(spacing: 12) {
                Image(systemName: "calendar.badge.clock").font(.system(size: 22, weight: .semibold)).foregroundStyle(ChumbyPalette.cal(scheme == .dark))
                    .frame(width: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Wakes you \(leadText(wake.rules.workLead)) before work")
                    Text("\(leadText(wake.rules.otherLead)) before anything else").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                NavChevron()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens calendar settings")
        .zoomSource("calendar", in: editNS)
        .listRowBackground(GlassRow())
    }
    var calendar: some View {
        Section {
            if wake.rules.enabled && wake.allowed {
                ruleRow
                if wake.plan.isEmpty { Text("Nothing coming up that needs waking for.").foregroundStyle(.secondary) }
                ForEach(wake.plan) { item in
                    // Only against a recent reading, and never in the build's sample, which has no Chumby behind it.
                    let status = model.stateConfirmed && !CalendarWake.sample ? wake.onDevice(item, in: model.deviceState) : .set
                    // The event's name, then its own time, never cut (11-24, 12-27), and how far ahead the wake is.
                    AlarmRow(clock: clockParts(item.wake), title: WakePlanner.shortTitle(item.shown),
                             detail: item.exact ? "Set for this day · \(leadText(item.lead)) before" : "\(leadText(item.lead)) before",
                             on: !item.skipped && item.standsAside == nil,
                             tile: AnyView(AlarmTile(calendarDay: item.wake, on: !item.skipped && item.standsAside == nil)),
                             oneLine: true, starts: "At \(item.start.formatted(date: .omitted, time: .shortened))",
                             tap: { openDay(item.key) },
                             // A day his own earlier alarm has taken reads as off; switching it on brings the wake back.
                             toggle: Binding(get: { !item.skipped && item.standsAside == nil }, set: { on in model.tick(); wake.setRings(item, on, in: model.state) })) {
                        // What that day does differently, said where the day is.
                        if let j = model.state.justOnce(for: item) {
                            RowNote(icon: "clock.arrow.circlepath", text: "\(j.alarm.soundText) · \(j.at.formatted(date: .omitted, time: .shortened)) (just this once)", color: ChumbyPalette.cal(scheme == .dark))
                        } else if let o = item.own {
                            RowNote(icon: "pencil", text: "\(o.soundText) · \(item.wake.formatted(date: .omitted, time: .shortened)) (just this day)", color: ChumbyPalette.cal(scheme == .dark))
                        } else if item.custom {
                            RowNote(icon: "pencil", text: item.label != nil && !item.exact && wake.rules.leadOverrides[item.key] == nil ? "Label just for this day" : "Just this day", color: ChumbyPalette.cal(scheme == .dark))
                        }
                        if let short = item.shortNight { RowNote(icon: "moon.zzz", text: "Short night: \(short)") }
                        // Ruling 12-04: an earlier alarm of his own takes the day, said plainly; the switch is the one tap.
                        if !item.skipped, let a = item.standsAside {
                            RowNote(icon: "sun.horizon", text: "Skipped · up at \(shortTime(a.at))", color: ChumbyPalette.cal(scheme == .dark))
                        } else if !item.skipped, let a = wake.wouldTake(item, in: model.state) {
                            RowNote(icon: "alarm", text: a.repeats ? "Your \(shortTime(a.at)) stays quiet" : "Rings too, after your \(shortTime(a.at))")
                        } else if !item.skipped, let other = wake.alsoRinging(item, in: model.state) { RowNote(icon: "alarm", text: "Also rings earlier: \(other)") }
                        if status == .missing && !wake.running && !wake.queued {
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                RowNote(icon: "exclamationmark.circle.fill", text: "Not on the Chumby yet")
                                Text("·").foregroundStyle(.secondary)
                                Button("Retry") { Task { await wake.sync() } }.buttonStyle(.borderless).font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                            }
                        }
                        if status == .stillOn && !wake.running && !wake.queued { RowNote(icon: "exclamationmark.circle.fill", text: "Still on the Chumby; it’ll ring") }
                    }
                    .zoomSource(item.key, in: editNS)
                }
            } else if wake.rules.enabled {
                Text("Chumby can’t see your calendar, so these can’t follow it.").foregroundStyle(.secondary)
            } else {
                // Off: the same switch as Calendar settings' (one setting, one look), with what it does on its second line
                // (designer, 11-11). Turning it on asks for the calendar and starts the plan, as the "Turn on" row did.
                // The switch holds what he asked for while the calendar's permission is asked and the plan starts, rather
                // than springing back off under the alert; a refusal lets it go, and the note under the card says why.
                Toggle(isOn: Binding(get: { wake.rules.enabled || turningOn }, set: { on in
                    guard on, !turningOn else { return }
                    turningOn = true
                    Task { await wake.enable(); withAnimation(.snappy) { turningOn = false } }
                })) {
                    TwoLine("Wake me from my calendar", CalendarWake.what)
                }
                .padding(.trailing, 2)
            }
            // Left on the Chumby when the plan stopped wanting them (Calendars turned off, an event gone): they still ring.
            ForEach(model.stateConfirmed && !CalendarWake.sample ? wake.strays(in: model.deviceState) : [], id: \.key) { a in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(a.clock).font(.custom("Trebuchet MS", size: 26)).monospacedDigit()
                        Text(a.meridiem).font(.custom("Trebuchet MS", size: 14))
                        Text(a.whenUnlessNamed).font(.subheadline).foregroundStyle(.secondary).padding(.leading, 6)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        RowNote(icon: "exclamationmark.circle.fill", text: "Old calendar alarm: \(alarmLabel(a))")
                        Text("·").foregroundStyle(.secondary)
                        Button(removing == a.key ? "Removing…" : "Remove") {
                            removing = a.key; model.clearFail("stray")
                            Task { if let why = await model.save(.delete(a)) { model.fail("stray", why) }; removing = nil }
                        }.buttonStyle(.borderless).font(.subheadline.weight(.semibold)).disabled(removing != nil)
                    }
                }
            }
            if let f = model.failed("stray") { FailNote(text: f, dismiss: model.dismissal("stray")) }
            if wake.denied { OpenSettingsButton() }
            // The week's work schedule goes in where its days are listed (12-27: it was inside Calendar settings, under two other cards).
            if ShiftImport.macKnown { ShiftImportRows(place: .card).id("shifts") }
        } header: {
            SectionHead(icon: "calendar", text: "Calendar", color: ChumbyPalette.cal(scheme == .dark))
        } footer: {
            // Only what's wrong or waiting, and what turning it on does. No reassurance (Richard, 2026-11-05: "i dont need
            // this message abt it ringing when my phone isnt on esp not twice").
            if let n = wake.note { SectionFoot(n) }
        }
    }
}
// How every alarm rings (12-27): the alarms' own volume and fade were on Sounds, and what
// this iPhone does when one rings was on Tinker. All of it is on Alarms now, after the alarms themselves.
struct AlarmRingSettings: View {
    @EnvironmentObject var model: ChumbyModel
    static let fades = [(-1, "Chumby default"), (0, "Off"), (5, "5 seconds"), (15, "15 seconds"), (30, "30 seconds"), (60, "1 minute"), (120, "2 minutes"), (300, "5 minutes")]
    var fades: [(Int, String)] { Self.fades.contains { $0.0 == model.state.fade } ? Self.fades : Self.fades + [(model.state.fade, model.state.fade == 1 ? "1 second" : "\(model.state.fade) seconds")] }
    var body: some View {
        // Only once the Chumby has said how loud: a slider at a guessed value would save the guess.
        if model.state.volume >= 0 {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Alarm volume")
                    VolumeSlider(level: model.state.volume, step: 5, label: "Alarm volume", bubble: "alarmVolume", commit: { model.change(.volume($0)) }) { _ in
                        Image(systemName: "alarm.waves.left.and.right.fill").frame(width: 26)
                    }
                }
                .id("whenring")
                MarkNote(mark: "alarmVolume").noteRow(lead: 0)
                MenuRow(title: "Fade in", note: nil, selection: Binding(get: { model.state.fade }, set: { v in if v != model.state.fade { model.change(.fade(v)) } })) {
                    ForEach(fades, id: \.0) { Text($0.1).tag($0.0) }
                }
                MarkNote(mark: "fade").noteRow(lead: 0)
            } header: { SectionHead(icon: "bell", text: "When they ring") }
        }
    }
}
struct PhoneRingSettings: View {
    var body: some View {
        Section { NotifySettings(); BackupAlarmSettings() } header: { SectionHead(icon: "iphone", text: "On this iPhone") }
    }
}
// Every section's heading, in every tab and sheet: a glyph and the words in the quiet sub colour. Colour only where it
// marks an alarm's kind (My alarms in the accent blue, Calendar in coral), so the two kinds can be told apart at a glance.
// The sheets' plain "When" and "Sound" were a third style (designer, 11-11).
struct SectionHead: View {
    let icon: String, text: String
    var color: Color?
    // A wide glyph (the X widget's two bubbles) drawn small enough to sit in its 22 pt box like the moon and the bell.
    var small = false
    @Environment(\.colorScheme) private var scheme
    init(icon: String, text: String, color: Color? = nil, small: Bool = false) { self.icon = icon; self.text = text; self.color = color; self.small = small }
    var body: some View {
        HStack(spacing: 6) {
            // One box for every glyph, so every label starts at the same x and the heading is one height.
            Image(systemName: icon).font(.subheadline.weight(.semibold)).imageScale(small ? .small : .medium).frame(width: 22, height: 20, alignment: .leading)
            Text(text).font(.custom("Trebuchet MS", size: 16).weight(.bold))
        }
        .foregroundStyle(color ?? ChumbyPalette.sub(scheme == .dark)).textCase(nil)
    }
}
// The tile at the head of an alarm row. A calendar alarm's is a little page of a calendar in coral (its weekday over its
// date); his own is the alarm glyph on blue. Dimmed with the row when it's off.
struct AlarmTile: View {
    let calendarDay: Date?
    let on: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Group {
            if let d = calendarDay {
                let c = ChumbyPalette.cal(scheme == .dark)
                VStack(spacing: 0) {
                    Text(d.formatted(.dateTime.weekday(.abbreviated))).font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 16).background(c)
                    Text(d.formatted(.dateTime.day())).font(.custom("Trebuchet MS", size: 22).weight(.bold)).monospacedDigit()
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(c.opacity(0.2))
                }
            } else {
                Image(systemName: "alarm.fill").font(.system(size: 20, weight: .semibold)).foregroundStyle(ChumbyPalette.acc(scheme == .dark))
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(ChumbyPalette.acc(scheme == .dark).opacity(0.18))
            }
        }
        .frame(width: 44, height: 48)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: 1))
        .opacity(on ? 1 : 0.5)
        .accessibilityHidden(true)
    }
}
extension ChumbyModel {
    // His Pandora stations: the list the Chumby found, and any an alarm already plays.
    var pandoraStations: [NamedID] {
        var out = state.pandora
        for a in state.alarms where a.arg == "pandora" && !a.param.isEmpty {
            let p = a.param.components(separatedBy: "##")
            if !out.contains(where: { $0.id == p[0] }) { out.append(NamedID(id: p[0], name: p.count > 1 ? p[1] : a.param_description)) }
        }
        return out
    }
}
// What an alarm plays, as one tag for a picker ("beep:Chime", "stream:<key>", "pandora:<id>", "none"), and set from one.
// The same rules as the editor's Sound section. "" for something set on the Chumby that the phone can't name.
extension Alarm {
    func soundTag(streams: [Stream]) -> String {
        if type == "none" { return "none" }
        if type == "beep" { return "beep:" + (arg.isEmpty ? "Beep" : arg) }
        if arg == "directurl", let s = streams.first(where: { (!$0.id.isEmpty && param.contains($0.id)) || param.contains($0.url.replacingOccurrences(of: "&", with: "&amp;")) }) { return "stream:" + s.key }
        if arg == "pandora" { return "pandora:" + (param.components(separatedBy: "##").first ?? "") }
        return ""
    }
    mutating func setSound(_ tag: String, streams: [Stream], stations: [NamedID]) {
        let parts = tag.split(separator: ":", maxSplits: 1).map(String.init)
        let kind = parts.first ?? "", value = parts.count > 1 ? parts[1] : ""
        func esc(_ v: String) -> String { v.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "<", with: "&lt;") }
        switch kind {
        case "beep": type = "beep"; arg = value; param = ""; param_description = value
        case "none": type = "none"; arg = ""; param = ""; param_description = "None"; duration = "0"
        case "stream":
            guard let s = streams.first(where: { $0.key == value }) else { return }
            type = "audio"; arg = "directurl"; param_description = s.name.isEmpty ? s.url : s.name
            param = "<stream url=\"\(esc(s.url))\" id=\"\(esc(s.id))\" mimetype=\"\(esc(s.mimetype))\" name=\"\(esc(s.name.isEmpty ? s.url : s.name))\" />"
        case "pandora":
            let name = stations.first { $0.id == value }?.name ?? "Pandora"
            type = "audio"; arg = "pandora"; param = value + "##" + name; param_description = name
        default: return
        }
        // Back from Silent, it plays for the editor's usual half hour rather than not at all.
        if kind != "none" && duration == "0" { duration = "30" }
    }
}

// MARK: - Sound
// What an alarm plays, as the editor's pickers hold it, and how it's written into an alarm the way the Chumby reads it.
// Shared by the alarm editor, the calendar alarms' settings and "just this once", so all three offer the same choices.
struct SoundChoice: Equatable {
    var kind = "beep", tone = "Beep", streamIndex = 0, pandoraID = ""
    init() {}
    init(_ a: Alarm, state: ChumbyState, stations: [NamedID]) {
        kind = a.type == "beep" ? "beep" : a.type == "none" ? "none" : a.arg == "directurl" ? "stream" : a.arg == "pandora" ? "pandora" : "keep"
        tone = state.tones.contains(a.arg) ? a.arg : (state.tones.first ?? "Beep")
        if kind == "stream", let k = state.streams.firstIndex(where: { (!$0.id.isEmpty && a.param.contains($0.id)) || a.param.contains($0.url.replacingOccurrences(of: "&", with: "&amp;")) }) { streamIndex = k }
        pandoraID = kind == "pandora" ? (a.param.components(separatedBy: "##").first ?? "") : (stations.first?.id ?? "")
    }
    // Writes the sound into `a`, or says why it can't. "keep" leaves the alarm's own sound as it is.
    func apply(to a: inout Alarm, state: ChumbyState, stations: [NamedID]) -> ChumbyError? {
        switch kind {
        case "beep": a.type = "beep"; a.arg = tone; a.param = ""; a.param_description = tone
        case "none": a.type = "none"; a.arg = ""; a.param = ""; a.param_description = "None"
        case "stream":
            guard state.streams.indices.contains(streamIndex) else { return .message("Add a radio stream on the Sounds tab first.") }
            let s = state.streams[streamIndex]
            func esc(_ v: String) -> String { v.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "<", with: "&lt;") }
            a.type = "audio"; a.arg = "directurl"; a.param_description = s.name.isEmpty ? s.url : s.name
            a.param = "<stream url=\"\(esc(s.url))\" id=\"\(esc(s.id))\" mimetype=\"\(esc(s.mimetype))\" name=\"\(esc(s.name.isEmpty ? s.url : s.name))\" />"
        case "pandora":
            guard !pandoraID.isEmpty else { return .message("Pick a Pandora station first.") }
            let name = stations.first { $0.id == pandoraID }?.name ?? "Pandora"
            a.type = "audio"; a.arg = "pandora"; a.param = pandoraID + "##" + name; a.param_description = name
        default: break
        }
        if kind == "none" { a.duration = "0" } else if a.duration == "0" { a.duration = "30" }
        // The control panel never rings a tone marked to end by itself (Alarm.ringAlarm: "cannot autoDismiss Beep-type
        // alarm!", and nothing plays), so a tone is always written as waiting to be stopped. Music keeps what was chosen.
        if kind == "beep" { a.auto_dismiss = "0" }
        return nil
    }
    // Whether the sound is music (a stream or Pandora), the only kind the Chumby can end by itself.
    var isMusic: Bool { kind == "stream" || kind == "pandora" }
}
// The editor's sound rows: what it plays (with a try on the Chumby for a tone), for how long, and the snooze. `alarm`
// holds the length and snooze; `choice` the sound.
// "Plays for" is one control (Richard, 2026-11-10: "Plays for 30 minutes" beside "Stop on its own: off" read as a
// contradiction). What the Chumby's control panel does, read from Alarm.ringAlarm and stepAlarmSoundContinuous: the sound
// plays for `duration` minutes (-1: until stopped) and then goes quiet, and the alarm screen (Snooze, Stop) stays up until
// he stops it; with auto_dismiss, music plays that long and the alarm then ends by itself, with no screen and no
// snooze, and its "after" action is skipped. So the lengths are the choices, "Until I stop it" is -1, and for music
// only, a second group of lengths "ends by itself" sets auto_dismiss. The same fields and values as before for the same
// choices.
struct SoundRows: View {
    @EnvironmentObject var model: ChumbyModel
    @Binding var choice: SoundChoice
    @Binding var alarm: Alarm
    // Laid under the last row, for a sheet that measures where its rows end (a calendar day's).
    var tail: AnyView? = nil
    // What "Plays" was while its menu closes on a new pick (MenuClose): the rows under it follow `kind`, which changes
    // only once the menu has gone, so the close is never cut short.
    @State private var closing: String?
    var kind: String { closing ?? choice.kind }
    var stations: [NamedID] { model.pandoraStations }
    var body: some View {
        Picker("Plays", selection: $choice.kind.afterMenu($closing).ticking()) {
            Text("Tone").tag("beep"); Text("Radio").tag("stream"); Text("Pandora").tag("pandora"); Text("Silent").tag("none")
            if kind == "keep" { Text("Current").tag("keep") }
        }
        if kind == "beep" {
            Picker("Tone", selection: $choice.tone.ticking()) { ForEach(model.state.tones, id: \.self) { Text($0).tag($0) } }
            // Stop while it sounds, and a wheel while the Chumby is asked (12-23).
            ToneTryRow(tone: choice.tone)
            if let f = model.failed("test") { FailNote(text: f, dismiss: model.dismissal("test")) }
        }
        if kind == "stream" {
            if model.state.streams.isEmpty { Text("Add a radio stream on the Sounds tab first.").foregroundStyle(.secondary) }
            else { Picker("Station", selection: $choice.streamIndex.ticking()) { ForEach(model.state.streams.indices, id: \.self) { i in Text(model.state.streams[i].name.isEmpty ? model.state.streams[i].url : model.state.streams[i].name).tag(i) } } }
        }
        if kind == "pandora" {
            if stations.isEmpty { Text("No Pandora stations on the Chumby yet.").foregroundStyle(.secondary) }
            else { Picker("Station", selection: $choice.pandoraID.ticking()) { ForEach(stations) { Text($0.name).tag($0.id) } } }
        }
        if kind == "keep" { LabeledContent("Plays", value: alarm.soundText) }
        if kind != "none" {
            let music = choice.isMusic || kind == "keep"
            Picker("Plays for", selection: playsFor.ticking()) {
                ForEach(SoundRows.lengths(including: alarm.duration), id: \.0) { Text($0.1).tag($0.0) }
                Text("Until I stop it").tag("-1")
                // Only music can end by itself; the Chumby never rings a tone marked that way.
                if music {
                    Section {
                        ForEach(SoundRows.lengths(including: alarm.duration).filter { $0.0 != "1" }, id: \.0) { Text("\($0.1), ends by itself").tag("auto:" + $0.0) }
                    }
                }
            }
        }
        Picker("Snooze", selection: $alarm.snooze.ticking()) {
            ForEach(SoundRows.snoozes(including: alarm.snooze), id: \.self) { Text("\($0) min").tag($0) }
        }
        .background { tail }
    }
    // The one choice over the alarm's length and whether it ends by itself: "30" plays 30 minutes and waits to be
    // stopped; "auto:30" plays 30 minutes and ends; "-1" plays until stopped.
    var playsFor: Binding<String> {
        Binding(get: {
            let d = alarm.duration
            return alarm.auto_dismiss == "1" && d != "-1" && (choice.isMusic || kind == "keep") ? "auto:" + d : d
        }, set: { v in
            if v.hasPrefix("auto:") { alarm.duration = String(v.dropFirst(5)); alarm.auto_dismiss = "1" }
            else { alarm.duration = v; alarm.auto_dismiss = "0" }
        })
    }
    // The usual lengths, and the alarm's own if it's another (set on the Chumby), so the picker never shows nothing.
    static func lengths(including d: String) -> [(String, String)] {
        let usual = [("1", "1 minute"), ("5", "5 minutes"), ("10", "10 minutes"), ("15", "15 minutes"), ("30", "30 minutes"), ("60", "1 hour"), ("120", "2 hours")]
        guard let m = Int(d), m > 0, !usual.contains(where: { $0.0 == d }) else { return usual }
        return (usual + [(d, m % 60 == 0 ? "\(m / 60) hours" : "\(m) minutes")]).sorted { (Int($0.0) ?? 0) < (Int($1.0) ?? 0) }
    }
    static func snoozes(including s: String) -> [String] {
        let usual = ["1", "3", "5", "9", "10", "15", "20", "30", "60"]
        return usual.contains(s) || Int(s) == nil ? usual : (usual + [s]).sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }
    }
}

// MARK: - The alarm editor
struct AlarmEditor: View {
    @EnvironmentObject var model: ChumbyModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    // The alarm as it was when opened, or nil for a new one. Saved by what it is, never by its place in the list.
    var original: Alarm?
    // The settings every calendar alarm shares: how it sounds and what it does, never when it rings or what it's called,
    // which the calendar decides.
    var calendarTemplate = false
    // The nap: a one-off named "Nap", so the Chumby treats it as its nap (never counted by newest_wins, never pinned). Its
    // name stays "Nap" for that reason, so there's no label; it has no repeat; its time is also set as a length from now.
    var nap = false
    init(original: Alarm? = nil, calendarTemplate: Bool = false, nap: Bool = false) { self.original = original; self.calendarTemplate = calendarTemplate; self.nap = nap }
    var title: String { nap ? "Nap" : calendarTemplate ? "How they ring" : original != nil ? "Edit alarm" : "Add alarm" }
    @AppStorage("napLength") private var napLength = 0
    static let napLengths = [10, 20, 30, 45, 60, 90]
    @State private var alarm = Alarm()
    @State private var time = Date()
    @State private var date = Date()
    @State private var repeatMode = "daily"
    @State private var repeatClosing: String?     // Repeat's old value while its menu closes (MenuClose)
    @State private var day = 1
    @State private var sound = SoundChoice()
    @State private var after = ""
    @State private var confirmDelete = false
    @State private var saving = false
    @State private var problem: String?
    @State private var loaded = false
    @State private var justOnce = false
    // The ring the sheet was opened for, kept for as long as it is up (12-25: asked for again on every pass, the sheet's
    // whole content went, Cancel and Set included, when the Chumby turned unreachable or the ring came within 3 minutes
    // while he was choosing; the sheet's own Set says why it can't be done then).
    @State private var onceDue: Date?
    // His no-work alarm (NoWorkDefault, ruling 12-04): rings on days off, stays quiet on shift days, never takes one.
    @State private var noWork = false
    @FocusState private var labelFocused: Bool
    // The Chumby takes no change to its alarms while one rings or snoozes (a save restarts its alarm panel): said before
    // Save is pressed, not only after.
    var ringingNow: Bool { model.sys.ringing != nil && !model.unreachable && !calendarTemplate }
    // "Work is ringing. Save once it’s stopped."
    var ringingNote: String {
        guard let r = model.sys.ringing else { return "" }
        let n = r.name.hasPrefix(Alarm.calendarPrefix) ? String(r.name.dropFirst(Alarm.calendarPrefix.count)) : r.name
        return "\(n.isEmpty ? "An alarm" : n) is \(r.snoozed ? "snoozed" : "ringing"). Save once it’s stopped."
    }

    var stations: [NamedID] { model.pandoraStations }
    var afterOptions: [(String, String)] {
        var o = [("", "Return to what was on screen"), ("nightmode|on", "Night mode on"), ("nightmode|off", "Night mode off"), ("bright|bright", "Screen bright"), ("bright|dim", "Screen dim"), ("bright|off", "Screen off")]
        for c in model.state.channels { o.append(("profile|" + c.id, "Switch channel to “\(c.name)”")) }
        let cur = alarm.action.isEmpty ? "" : alarm.action + "|" + alarm.action_param
        if !cur.isEmpty && !o.contains(where: { $0.0 == cur }) { o.append((cur, alarm.action == "profile" ? "Switch channel (set on the Chumby)" : cur)) }
        return o
    }
    // A one-off goes to the next time it can still ring, as the Clock app does, so a time already past means tomorrow.
    var onceAt: Date {
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        var when = Calendar.current.date(bySettingHour: c.hour ?? 7, minute: c.minute ?? 0, second: 0, of: date) ?? date
        while when <= Date() { when = Calendar.current.date(byAdding: .day, value: 1, to: when) ?? when.addingTimeInterval(86400) }
        return when
    }
    // What Save would send, or why it can't.
    var draft: Result<Alarm, ChumbyError> {
        var a = alarm
        if nap {
            a.name = "Nap"; a.when = "once"; a.enabled = "1"
            a.time = String(Int((onceAt.timeIntervalSince1970 / 60).rounded()))
        } else if !calendarTemplate {
            let c = Calendar.current.dateComponents([.hour, .minute], from: time)
            if repeatMode == "once" { a.when = "once"; a.time = String(Int((onceAt.timeIntervalSince1970 / 60).rounded())) }
            else { a.when = repeatMode == "day" ? Alarm.dayKeys[day] : repeatMode; a.time = String((c.hour ?? 7) * 60 + (c.minute ?? 0)) }
            a.name = a.name.trimmingCharacters(in: .whitespacesAndNewlines)
            a.enabled = "1"
        }
        if let why = sound.apply(to: &a, state: model.state, stations: stations) { return .failure(why) }
        let parts = after.components(separatedBy: "|")
        a.action = parts.first ?? ""; a.action_param = parts.count > 1 ? parts[1] : ""
        return .success(a)
    }
    var change: AlarmChange? {
        guard !calendarTemplate, case .success(let a) = draft else { return nil }
        if nap { return .setNap(a) }
        return original.map { .replace($0, a) } ?? .add(a)
    }
    // Rick's rule, worked out before Save: a new alarm, or one whose time or label changes, switches the others off.
    var switchesOff: [String] { switchedOffAlarms.map { alarmLabel($0) } }
    private var switchedOffAlarms: [Alarm] {
        guard loaded, let change else { return [] }
        var sending = model.deviceState
        change.apply(&sending)
        return ChumbyState.switchedOff(saved: model.deviceState.alarms, sending: sending.alarms).map { sending.alarms[$0] }
    }
    static func list(_ names: [String]) -> String {
        names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names.last!
    }

    var body: some View {
            // The system's sheet (from Alarms and the calendar's sound row), with Cancel and Save as the system's items,
            // each with a glyph, so on the Duo they take the side bar, Cancel at the top where Back goes and Save under it.
            // As words alone iOS kept them in a row across the top: it sets no title-only item vertically.
            NavigationStack {
                EditorPanes { when } right: { how }
                .seaList().savingStrip(saving).background { SeaBackground().ignoresSafeArea() }
                // The system's own title (its face set once in ChumbyApp.dressBars), never a text item in the bar (ruling 11-09).
                .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { stopTest(); dismiss() } label: { Label("Cancel", systemImage: "xmark") }.disabled(saving)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        if saving { ProgressView() } else { Button { save() } label: { Label("Save", systemImage: "checkmark") }.fontWeight(.semibold).disabled(ringingNow) }
                    }
                }
                .interactiveDismissDisabled(saving)
                .onAppear { if !loaded { load(); loaded = true }; model.editingAlarm = true; posedJustOnce() }
                .onDisappear { model.editingAlarm = false }
                .fillCover(isPresented: $justOnce) { justOnceSheet }
                .onChange(of: justOnce) { _, up in if !up { onceDue = nil } }
            }
    }
    // "Just this once" for this alarm's next ring, presented by the editor itself (the row that opens it sits far down a
    // lazy form, so a sheet of the row's own isn't there until it's been scrolled to).
    @ViewBuilder var justOnceSheet: some View {
        if let original, let due = onceDue ?? { if case .ok(_, let d, _) = model.justOnceOffer(for: original) { return d }; return nil }() {
            JustOnceSheet(original: original, due: due).environmentObject(model)
        }
    }
    // For the shot: the sheet, and in it Set with the Chumby's one skip already on another alarm.
    func posedJustOnce() {
        guard ChumbyModel.pose == "reskip", original != nil else { return }
        Task { try? await Task.sleep(nanoseconds: 1_200_000_000); justOnce = true }
    }
    func finish() { stopTest(); dismiss() }

    // When it rings, with what Save would do above it; then how it sounds and all that follows. One form, or open flat two.
    var when: some View {
            Group {
                // Above everything, beside Save: why it couldn't save, or what saving will do that isn't obvious.
                if problem != nil || ringingNow || !switchesOff.isEmpty || (original.map { !$0.isOn } ?? false) && !calendarTemplate {
                    Section {
                        if let problem { FailNote(text: problem).opacity(saving ? 0.4 : 1) }
                        if ringingNow && problem == nil {
                            // Not a dead end: the ringing page (Snooze, Stop) comes up over this one and leaves what
                            // was typed here as it was.
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                RowNote(icon: "alarm.waves.left.and.right.fill", text: ringingNote)
                                Spacer(minLength: 4)
                                Button("Stop it") { model.ringScreen = true; model.ringHere() }.buttonStyle(.borderless).font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                            }
                        }
                        let off = switchesOff
                        if !off.isEmpty { RowNote(icon: "alarm", text: "Saving turns off \(Self.list(off)).") }
                        if !calendarTemplate && !nap, let o = original, !o.isOn { RowNote(icon: "alarm.fill", text: "Saving turns this alarm on.", color: .secondary) }
                    }
                }
                if nap {
                    // When it rings, as a time or as a length from now; the two always agree.
                    Section {
                        DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute).datePickerStyle(.wheel).labelsHidden().frame(maxWidth: .infinity)
                        // "10 min" … "90 min", never scaled: six across where they fit whole, else three and three.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { ForEach(Self.napLengths, id: \.self) { napChip($0, fixed: true) } }
                            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                                GridRow { ForEach(Self.napLengths.prefix(3), id: \.self) { napChip($0, fixed: false) } }
                                GridRow { ForEach(Self.napLengths.dropFirst(3), id: \.self) { napChip($0, fixed: false) } }
                            }
                        }
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 11, leading: 20, bottom: 0, trailing: 20))
                        // The length is said only when the wheel is at one no chip holds. The air over it and under it is
                        // the same (it was 33 pt over and 19 under).
                        if !Self.napLengths.contains(napMinutes) {
                            Text(napIn).font(.subheadline).foregroundStyle(.secondary).contentTransition(.numericText())
                                .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 11, trailing: 20))
                        }
                    } header: { SectionHead(icon: "timer", text: "Wake me in") } footer: { if nap && original == nil { SectionFoot("Rings once, as your other alarms do, and never turns them off.") } }
                }
                if !calendarTemplate && !nap {
                Section { DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute).datePickerStyle(.wheel).labelsHidden().frame(maxWidth: .infinity) }
                Section {
                    Picker("Repeat", selection: $repeatMode.afterMenu($repeatClosing).ticking()) {
                        Text("Once").tag("once"); Text("Daily").tag("daily"); Text("Weekdays").tag("weekday"); Text("Weekends").tag("weekend"); Text("One day").tag("day")
                    }
                    // The Day and Date rows come and go once Repeat's menu has closed, not under it.
                    let repeatShown = repeatClosing ?? repeatMode
                    if repeatShown == "day" {
                        Picker("Day", selection: $day.ticking()) { ForEach(0..<7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0]).tag($0) } }
                    }
                    if repeatShown == "once" {
                        DatePicker("Date", selection: $date, displayedComponents: .date)
                        Text("Rings \(onceAt.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().hour().minute()))").font(.subheadline).foregroundStyle(.secondary)
                    }
                    // The whole row is the field: tapped on its name, it still starts typing.
                    HStack {
                        Text("Label")
                        TextField("Optional", text: $alarm.name).multilineTextAlignment(.trailing).foregroundStyle(.secondary)
                            .focused($labelFocused).submitLabel(.done)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { labelFocused = true }
                    if repeatShown != "once" {
                        Toggle(isOn: $noWork) { TwoLine("No-work alarm", "Wakes you on days off. Quiet on shift days.") }
                    }
                }
                }
            }
    }
    var how: some View {
            Group {
                Section { SoundRows(choice: $sound, alarm: $alarm) } header: { SectionHead(icon: "music.note", text: "Sound") }
                Section {
                    // No Backup beep switch: the Chumby saves every alarm with backup 0 whatever it's sent (do_save, since
                    // 11-05: the stock beeper killed the alarm panel), so turning it on here came back off after Save.
                    // No note under "Then": Richard, 12-14, of "What the screen does once it stops ringing.": "i dont like the
                    // text at the bottom like just remove that". The same sheet edits naps and his other alarms, so it's gone from both.
                    // The value stays at the right whatever the width (the system's row stacked it under a long label).
                    MenuRow(title: "Then", note: nil, selection: $after) {
                        ForEach(afterOptions, id: \.0) { Text($0.1).tag($0.0) }
                    }
                } header: { SectionHead(icon: "arrow.turn.down.right", text: "Afterwards") }
                // One of his repeating alarms: later or another sound for its next ring only (the Chumby's skip is pinned by name,
                // so it needn't be the next alarm to ring).
                if let original, !calendarTemplate, original.when != "once", original.isOn,
                   let j = model.state.justOnce(), j.original?.key == original.key, j.pinned, let u = j.usual {
                    Section {
                        RowNote(icon: "clock.arrow.circlepath", text: "Rings \(chumbyJustDay(j.at)) at \(j.at.formatted(date: .omitted, time: .shortened)) with \(j.alarm.soundText), then as usual.", color: .secondary)
                        Button("Back to \(u.formatted(date: .omitted, time: .shortened))") {
                            saving = true
                            Task { let why = await model.undoJustOnce(); saving = false; if let why { problem = why } else { finish() } }
                        }.foregroundStyle(.tint).disabled(saving)
                    } header: { SectionHead(icon: "clock.arrow.circlepath", text: "Just this once") }
                } else if let original, !calendarTemplate, original.when != "once", original.isOn {
                    switch model.justOnceOffer(for: original) {
                    case .hidden: EmptyView()
                    case .note(let why): Section { Text(why).font(.subheadline).foregroundStyle(.secondary) } header: { SectionHead(icon: "clock.arrow.circlepath", text: "Just this once") }
                    case .ok(_, let due, let warning):
                        Section {
                            Button { onceDue = due; justOnce = true } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Set this ring’s time or sound").foregroundStyle(.tint)
                                    Text("\(dayWord(due)) at \(due.formatted(date: .omitted, time: .shortened)) only. It repeats as usual after.").font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            if let warning { RowNote(icon: "exclamationmark.circle.fill", text: warning) }
                        } header: { SectionHead(icon: "clock.arrow.circlepath", text: "Just this once") }
                    }
                }
                // A "just this once" goes back to the usual time rather than just going: deleting it alone would leave the
                // usual one skipped, and neither would ring.
                if let original, !calendarTemplate, JustOnce.isOne(original), let j = model.state.justOnce(), j.alarm.key == original.key, j.canUndo { Section {
                    Button(j.original?.setOnce == true ? "Back to the time it’s set for" : "Back to the usual time") {
                        saving = true
                        Task { let why = await model.undoJustOnce(); saving = false; if let why { problem = why } else { finish() } }
                    }.foregroundStyle(.tint).disabled(saving)
                    // The section's only row (the pinned case with its note is the section above), so a solo card.
                    .soloCard(note: j.original?.setOnce == true ? "Your alarm rings at the time it’s set for and this one goes." : "The usual alarm rings again and this one goes.")
                } }
                else if nap, original != nil { Section {
                    // Calling the nap off, from its editor too; it goes without asking, since it was one tap to set.
                    Button("Cancel nap", role: .destructive) { run(.cancelNap) }.foregroundStyle(.red).disabled(saving)
                } }
                else if let original, !calendarTemplate { Section {
                    // The question hangs off the button that asked it, so it points at what was tapped.
                    Button("Delete alarm", role: .destructive) { confirmDelete = true }.foregroundStyle(.red).disabled(saving)
                        .asks("Delete this alarm?", isPresented: $confirmDelete) {
                            Button("Delete alarm", role: .destructive) { run(.delete(original)) }
                        }
                } }
            }
    }
    // Leaving ends a tone still playing. Nothing is sent when none is (12-23: every Cancel and Save sent the Chumby's
    // "quiet the player", tone or no tone).
    func stopTest() { model.quietTone() }
    // The nap's length from now, in whole minutes (rounded up: the Chumby rings on the minute), and the time to match it.
    var napMinutes: Int { max(Int((onceAt.timeIntervalSinceNow / 60).rounded(.up)), 1) }
    var napIn: String {
        let m = napMinutes
        return m >= 60 ? "In \(m / 60) h\(m % 60 > 0 ? " \(m % 60) min" : "")" : "In \(m) min"
    }
    // The Just-this-once "When" chip: outlined in the accent, filled with it when chosen. Six equal columns where they fit
    // whole, else three and three, the same width either way.
    func napChip(_ m: Int, fixed: Bool) -> some View {
        let acc = ChumbyPalette.acc(scheme == .dark)
        let on = napMinutes == m
        return Button { Haptic.fire(.tick); withAnimation(.snappy) { setNapLength(m) } } label: {
            Text("\(m) min").font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1).fixedSize()
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 34)
                .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(acc))
                .background { Capsule().fill(on ? AnyShapeStyle(acc) : AnyShapeStyle(.clear)) }
                .overlay { Capsule().stroke(acc, lineWidth: 1) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("In \(m) minutes")
    }
    func setNapLength(_ m: Int) {
        napLength = m
        time = Date().addingTimeInterval(Double(m) * 60)
        date = time
    }

    func load() {
        if nap {
            if let original { alarm = original } else {
                // A new nap: the last length chosen, a short ring, the Chumby's first tone (as the chips make one).
                alarm = Alarm(); alarm.name = "Nap"; alarm.when = "once"; alarm.duration = "5"
                let tone = model.state.tones.first ?? "Beep"
                alarm.type = "beep"; alarm.arg = tone; alarm.param_description = tone
                alarm.time = String(Int((Date().timeIntervalSince1970 / 60).rounded(.up)) + (NapSection.lengths.contains(napLength) ? napLength : 20))
            }
            time = Date(timeIntervalSince1970: (Double(alarm.time) ?? 0) * 60); date = time
            repeatMode = "once"
            sound = SoundChoice(alarm, state: model.state, stations: stations)
            after = alarm.action.isEmpty ? "" : alarm.action + "|" + alarm.action_param
            return
        }
        if calendarTemplate {
            // The saved set if there is one, else how the first calendar alarm rings now.
            if let t = CalendarWake.shared.sharedSettings(model.state) ?? model.state.alarms.first(where: { $0.isCalendar && !$0.isOwn }) { alarm = t }
        } else if let original { alarm = original }
        // The build's shot of a new alarm being set for a new time, so "Saving turns off …" can be seen.
        if original == nil && !calendarTemplate && ["editornew", "newalarmdemo"].contains(ChumbyModel.pose) { alarm.time = "330"; alarm.when = "weekday" }
        if original == nil && !calendarTemplate && !nap && ChumbyModel.pose == "newalarmdemo" { Task { try? await Task.sleep(nanoseconds: 3_500_000_000); save() } }
        if original != nil && !calendarTemplate && !nap && ChumbyModel.pose == "editsavedemo" {
            Task { try? await Task.sleep(nanoseconds: 2_500_000_000); time = time.addingTimeInterval(7 * 60); try? await Task.sleep(nanoseconds: 1_500_000_000); save() }
        }
        let m = alarm.localMinutes
        time = Calendar.current.date(bySettingHour: m / 60 % 24, minute: m % 60, second: 0, of: Date()) ?? Date()
        if let d = Alarm.dayKeys.firstIndex(of: alarm.when) { day = d; repeatMode = "day" } else { repeatMode = alarm.when }
        if alarm.when == "once" { date = Date(timeIntervalSince1970: (Double(alarm.time) ?? 0) * 60) }
        sound = SoundChoice(alarm, state: model.state, stations: stations)
        after = alarm.action.isEmpty ? "" : alarm.action + "|" + alarm.action_param
        noWork = original.map { CalendarWake.shared.isDefault($0) } ?? false
    }

    // The sheet stays until the Chumby has it; if it can't, it says why here and keeps everything as it was typed.
    func save() {
        switch draft {
        case .failure(let e): problem = e.errorDescription
        case .success(let a):
            if calendarTemplate {
                saving = true
                Task {
                    let why = await model.saveCalendarTemplate(a)
                    saving = false
                    if let why { problem = why } else { finish() }
                }
            } else if let change { run(change) }
        }
    }
    func run(_ c: AlarmChange) {
        saving = true
        // What the note above Save said this turns off: shown before Save, so saving is the user's own say-so for those.
        var shownOff = Set(switchedOffAlarms.map(\.key))
        if case .delete = c { shownOff = [] }
        Task {
            let why = await model.save(c, alsoOff: shownOff)
            saving = false
            if let why { problem = why } else {
                // The no-work mark follows the alarm as saved (its name and repeat), and goes with it when it's deleted.
                if case .delete = c { if let original { CalendarWake.shared.markDefault(was: original, now: nil, on: false) } }
                else if case .success(let a) = draft { CalendarWake.shared.markDefault(was: original, now: a, on: noWork && a.when != "once") }
                finish()
            }
        }
    }
}

// The iOS zoom between a row and what it opens: the row is the source, the sheet or page grows out of it.
extension View {
    @ViewBuilder func zoomSource(_ id: String, in ns: Namespace.ID) -> some View {
        #if os(iOS)
        matchedTransitionSource(id: id, in: ns)
        #else
        self
        #endif
    }
    @ViewBuilder func zoomed(from id: String, in ns: Namespace.ID) -> some View {
        #if os(iOS)
        navigationTransition(.zoom(sourceID: id, in: ns))
        #else
        self
        #endif
    }
}

// A small glass button's word with its symbol: the symbol a size under the word and close beside it. A plain Label
// drew the symbol as large as a heading with a wide gap, so "Skip" read off-centre (Richard, 2026-11-20: "the skip
// button … the text looks off").
struct GlassKeyLabel: View {
    let title: String
    let symbol: String
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).imageScale(.small).font(.footnote.weight(.bold))
            // The app's own face, as Home's Skip is set (gate, 11-20: here it was the system's, beside a Trebuchet time).
            Text(title).font(.custom("Trebuchet MS", size: 16).weight(.bold))
        }
        .padding(.horizontal, 2)
    }
}

// Calendar settings or a day pushed over Alarms, watched here and not by Alarms (see AlarmsNav).
private struct AlarmsPagePush: ViewModifier {
    @ObservedObject private var nav = AlarmsNav.shared
    func body(content: Content) -> some View {
        content.navigationDestination(isPresented: $nav.page) { AlarmsPushed() }
    }
}
// The pushed page as the destination hands it over: a view with nothing stored in it, which makes the page in its own
// body, never the page made in the destination's closure (see PinsPushed: See all froze 1.1 to 21.6 s on its first
// push that way, 12-22). A day's "Change in Calendar settings" still swaps the page in place: the day is watched here.
private struct AlarmsPushed: View {
    @ObservedObject private var nav = AlarmsNav.shared
    var body: some View {
        Group { if let k = nav.day { CalendarDayPage(key: k) } else { CalendarWakeSettings() } }
            .holdsWhileMoving("calendar")
    }
}
