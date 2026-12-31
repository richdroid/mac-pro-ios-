import SwiftUI
#if os(iOS)
import ActivityKit
#endif
#if canImport(UIKit)
import UIKit
#endif

// A ringing alarm, on the phone (Richard, 2026-11-14: "i feel like i should be able to turn an alarm off from my phone
// like could u have a notif go off that the alarm is ringing with details make it beautiful and full screen chumby
// esque"). Three places, one alarm:
//  - the notification (ChumbyPush.swift) and the Lock Screen card (ChumbyRingActivity.swift), both raised by the Mac's
//    push the moment it sees the Chumby ring;
//  - this file's page, full screen in the app: the time, the alarm, Snooze, and a Stop that is slid, never tapped, so a
//    thumb half asleep can't end the alarm by brushing it.
// Stop and Snooze everywhere are the Chumby's own (cmd ringoff / ringsnooze: the panel's stop and snooze).

// MARK: - The card's link to the Mac
enum RingLink {
    // What the Mac's push says is ringing ("ring" in the notification), or nil for none.
    static func state(_ any: Any?) -> ChumbyRingAttributes.ContentState? {
        guard let d = any as? [String: Any], d["over"] == nil, let name = d["name"] as? String else { return nil }
        return .init(name: name, sound: d["sound"] as? String ?? "", at: (d["at"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970,
                     snoozed: (d["snoozed"] as? NSNumber)?.boolValue ?? false, until: (d["until"] as? NSNumber)?.doubleValue,
                     snooze: (d["snooze"] as? NSNumber)?.intValue,
                     // 12-23: the Mac says it is the backup birdsong; kept, or the card went back to "Ringing" with a Snooze
                     birdsong: (d["birdsong"] as? NSNumber)?.boolValue == true ? true : nil)
    }
    static func fromMac(_ any: Any?) async {
        // 12-25: every trace of the ring this is about, and of no other (RingTidy): an end takes the card and "Alarm
        // ringing" with it; the quiet line for a ring that ended without him stays, nothing does for one he stopped.
        if let w = RingTidy.word(any) {
            if w.kind == .snoozed, let d = any as? [String: Any], let s = state(d["now"] ?? d) { await ChumbyRingCard.show(s) }
            await ChumbyRingCard.tidy(w)
            return
        }
        guard let s = state(any) else { return }
        await ChumbyRingCard.show(s)
    }
    static func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }

    #if os(iOS)
    @MainActor private static var started = false
    @MainActor private static var heard = Set<String>()
    // Two kinds of token go to the Mac: the one that lets it start a card on this phone when an alarm rings, and each
    // card's own, which lets it change the card (snoozed, ringing again) and end it.
    @MainActor static func start() {
        guard !started, !ChumbyNotify.shared.staged else { return }
        started = true
        Task { for await t in Activity<ChumbyRingAttributes>.pushToStartTokenUpdates { oweStart(t) } }
        Task { for await a in Activity<ChumbyRingAttributes>.activityUpdates { listen(a) } }
        for a in Activity<ChumbyRingAttributes>.activities { listen(a) }
        reconcile()
    }
    // What the Mac needs to reach this phone's cards, owed until it has it (RingPost, 12-25): the address that starts one,
    // and each card's own. Taken again from the cards themselves at every wake and opening, so one whose first sending was
    // lost with the app is sent all the same.
    @MainActor private static func oweStart(_ t: Data) { RingPost.shared.owe("start", ["kind": "ring-start", "token": hex(t), "sound": ChumbyNotify.ringSound, "ends": 1]) }
    @MainActor private static func oweCard(_ a: Activity<ChumbyRingAttributes>, _ t: Data) {
        // A scheduled card's token goes as its own kind with its ring's second, so the Mac keeps it for that ring
        // rather than ending it as a card left over (and a Mac too old to know the kind leaves it alone). iOS hands a
        // scheduled card its token only once it has come up (12-03: none reached the Mac while it waited).
        if isPlanned(a) {
            RingPost.shared.owe("card:" + a.id, ["kind": "ring-card-planned", "id": a.id, "token": hex(t), "at": Int(a.content.state.at), "sound": ChumbyNotify.ringSound, "ends": 1]) {
                reported.insert(a.id)
                if a.activityState != .pending { await tidy() }
            }
        } else { RingPost.shared.owe("card:" + a.id, ["kind": "ring-activity", "id": a.id, "token": hex(t), "sound": ChumbyNotify.ringSound, "ends": 1]) }
    }
    @MainActor static func reconcile() {
        guard started else { return }
        if let t = Activity<ChumbyRingAttributes>.pushToStartToken { oweStart(t) }
        for a in Activity<ChumbyRingAttributes>.activities where a.activityState != .ended && a.activityState != .dismissed { listen(a); if let t = a.pushToken { oweCard(a, t) } }
    }
    @MainActor static func listen(_ a: Activity<ChumbyRingAttributes>) {
        guard a.activityState == .active || a.activityState == .stale || a.activityState == .pending, heard.insert(a.id).inserted else { return }
        let planned = isPlanned(a)
        arrived.append(a.id)
        Task {
            // One ring, one card (tidy). A card the Mac started beside the phone's own planned one waits a moment first, for
            // the planned card's token to reach the Mac, so the one he saw come up at the second is the one that stays.
            // (The planned card itself is tidied once its token has gone, below.)
            if a.activityState != .pending, !planned {
                if live.contains(where: { isPlanned($0) && !reported.contains($0.id) }) { try? await Task.sleep(nanoseconds: 3_000_000_000) }
                await tidy()
            }
            for await t in a.pushTokenUpdates { oweCard(a, t) }
        }
        Task {
            // Gone from the phone: nothing is owed for it any more.
            for await s in a.activityStateUpdates where s == .ended || s == .dismissed { RingPost.shared.drop("card:" + a.id); break }
        }
    }
    // The cards showing (a scheduled one still waiting isn't).
    @MainActor static var live: [Activity<ChumbyRingAttributes>] { Activity<ChumbyRingAttributes>.activities.filter { $0.activityState == .active || $0.activityState == .stale } }
    // The order cards reached this app, and the planned cards whose token the Mac has.
    @MainActor private static var arrived: [String] = []
    @MainActor private static var reported = Set<String>()
    // One ring, one card, decided once for all of them: the phone's planned card for this ring when the Mac can reach it
    // (its token went), else the newest card. Before 12-03 each new card ended every other, so a phone woken with two
    // (its planned card and the Mac's) ended both, and a card came and went as the alarm began.
    @MainActor static func tidy() async {
        let cards = live.filter { heard.contains($0.id) }
        guard cards.count > 1 else { return }
        let order = { (x: Activity<ChumbyRingAttributes>) in arrived.lastIndex(of: x.id) ?? -1 }
        guard let newest = cards.max(by: { order($0) < order($1) }) else { return }
        let keep = cards.filter { isPlanned($0) && reported.contains($0.id) && abs($0.content.state.at - newest.content.state.at) < 120 }.max(by: { order($0) < order($1) }) ?? newest
        for x in cards where x.id != keep.id { await x.end(nil, dismissalPolicy: .immediate) }
    }
    // One to one (Richard, 11-30): the next ring's card, scheduled by the phone to come up at the Chumby's own second
    // with its alert and its locked Stop and Snooze, instead of 1 to 4 s later from the Mac. Only one is ever waiting (iOS
    // counts a scheduled card against the app's cards). The one waiting is kept while it is still the next ring's, and
    // ended otherwise (skipped, moved, deleted). A new one can only be asked for with the app in front.
    static let planPrefix = "plan-"
    static func isPlanned(_ a: Activity<ChumbyRingAttributes>) -> Bool { a.attributes.id.hasPrefix(planPrefix) }
    // "plan-<the ring's minute>-<the second it comes up>": a card can't be moved once asked for, so its second is in its name.
    static func planID(_ s: RingSchedule.Slot) -> String { planPrefix + String(Int(s.at.timeIntervalSince1970)) + "-" + String(Int(s.fire.timeIntervalSince1970)) }
    // The waiting card is still right for `s`: the same ring, coming up within two seconds of its second (the Chumby's clock
    // read a little differently since is no reason to end a card the app may not be able to ask for again).
    static func fits(_ a: Activity<ChumbyRingAttributes>, _ s: RingSchedule.Slot) -> Bool {
        let p = a.attributes.id.dropFirst(planPrefix.count).split(separator: "-").compactMap { Double($0) }
        guard let ring = p.first, Int(ring) == Int(s.at.timeIntervalSince1970) else { return false }
        // a card planned before 12-03 came up on the minute itself
        return abs((p.count > 1 ? p[1] : ring) - s.fire.timeIntervalSince1970) <= 2
    }
    @MainActor static var waiting: [Activity<ChumbyRingAttributes>] { Activity<ChumbyRingAttributes>.activities.filter { $0.activityState == .pending } }
    // The second of the card waiting now, if any.
    @MainActor static var waitingAt: Date? { waiting.first.map { Date(timeIntervalSince1970: $0.content.state.at) } }
    // The waiting card of a ring the Chumby won't make after all (RingPlanner.drop).
    @MainActor static func endWaiting(at seconds: [Double]) async {
        let minutes = Set(seconds.map { Int($0 / 60) })
        for a in waiting where minutes.contains(Int(a.content.state.at / 60)) { await a.end(nil, dismissalPolicy: .immediate) }
    }
    // The card for `slot` (nil: none wanted), and its id when one is waiting for it.
    @MainActor static func schedule(_ slot: RingSchedule.Slot?, front: Bool) async -> String? {
        // (one whose ring is beginning is never taken away here: RingSchedule.beginning, RingPlanner.apply)
        var kept: Activity<ChumbyRingAttributes>?
        for a in waiting {
            if let slot, kept == nil, fits(a, slot), a.content.state.name == BackupPlan.shown(slot.name), a.content.state.sound == slot.sound { kept = a }
            else { await a.end(nil, dismissalPolicy: .immediate) }
        }
        if let kept { return kept.id }
        guard let slot, front, slot.fire > Date().addingTimeInterval(RingSchedule.lead), ActivityAuthorizationInfo().areActivitiesEnabled else { return nil }
        let state = ChumbyRingAttributes.ContentState(name: BackupPlan.shown(slot.name), sound: slot.sound, at: slot.at.timeIntervalSince1970, snoozed: false)
        let w = RingSchedule.words(slot)
        let alert = AlertConfiguration(title: LocalizedStringResource(stringLiteral: w.title), body: LocalizedStringResource(stringLiteral: w.body), sound: .default)
        do {
            let a = try Activity.request(attributes: ChumbyRingAttributes(id: planID(slot)), content: ActivityContent(state: state, staleDate: slot.fire.addingTimeInterval(RingTidy.holds)),
                                         pushType: .token, style: .standard, alertConfiguration: alert, start: slot.fire)
            listen(a)
            return a.id
        } catch {
            await ChumbyRingCard.diag(["from": "plan", "press": "card for \(w.title)", "outcome": "refused: \(error.localizedDescription)", "ms": 0])
            return nil
        }
    }
    // The app in front through a ring with no card (the Mac's push never came, or cards were only just allowed): the app
    // puts one up itself, so the Lock Screen has it once the phone is put down.
    @MainActor static func ensure(_ s: ChumbyRingAttributes.ContentState) {
        guard !ChumbyNotify.shared.staged, ChumbyNotify.shared.enabled, ChumbyRingCard.all.isEmpty, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let content = ActivityContent(state: s, staleDate: RingTidy.stale(until: s.snoozed ? s.again : nil, now: Date()))
        if let made = try? Activity.request(attributes: ChumbyRingAttributes(id: String(Int(s.at))), content: content, pushType: .token) { listen(made) }
    }
    #else
    @MainActor static func start() {}
    @MainActor static func reconcile() {}
    @MainActor static func ensure(_ s: ChumbyRingAttributes.ContentState) {}
    @MainActor static var waitingAt: Date? { nil }
    @MainActor static func endWaiting(at seconds: [Double]) async {}
    @MainActor static func schedule(_ slot: RingSchedule.Slot?, front: Bool) async -> String? { nil }
    #endif
}

// MARK: - The ringing page
// Put up over whatever is showing (a tab, an alarm's editor, a picker): it is presented from the frontmost page itself,
// since a cover hung on the app's root can't come up while another cover is. `model.ringScreen` says whether it should be
// up; this makes it so, and is asked again whenever the app comes forward.
@MainActor enum RingPresenter {
    #if canImport(UIKit)
    private static weak var shown: UIViewController?
    // Up and still: its slide up over, and not yet on its way out. Only then does the page see the fold (RingFoldRule).
    private static var settled = false
    static var atRest: Bool { shown != nil && settled }
    static var up: Bool { shown != nil }
    private static func uncover(_ model: ChumbyModel?) { if shown == nil, model?.ringCover == true { model?.ringCover = false } }
    static func sync(_ model: ChumbyModel) {
        if !model.ringScreen {
            settled = false
            // `ringCover` goes only once the page is off the display, so the tabs under it stay still until they are
            // whole in view (and by a clock, should the page have gone by another road and no word of it come).
            if let s = shown, !s.isBeingDismissed, s.presentingViewController != nil {
                s.dismiss(animated: true) { [weak model] in uncover(model) }
            }
            shown = nil
            Task { @MainActor [weak model] in
                try? await Task.sleep(nanoseconds: 900_000_000)
                uncover(model)
            }
            return
        }
        guard shown == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.keyWindow, var top = window.rootViewController else { return }
        // The frontmost page; an alert is never presented from (the page under it is).
        while let next = top.presentedViewController, !next.isBeingDismissed, !(next is UIAlertController) { top = next }
        guard top.presentedViewController == nil else { return }
        let host = UIHostingController(rootView: RingScreen().environmentObject(model))
        host.modalPresentationStyle = .fullScreen
        shown = host
        settled = false
        // Covered from the moment the page has come to rest over the tabs (while it slides up they still show).
        top.present(host, animated: true) { [weak host, weak model] in
            guard let host, shown === host else { return }
            settled = true
            if model?.ringCover == false { model?.ringCover = true }
        }
    }
    #else
    static var atRest: Bool { false }
    static var up: Bool { false }
    static func sync(_ model: ChumbyModel) {}
    #endif
}

#if canImport(UIKit)
// The app opened, for "is he here" (RingOne.Door), by iOS's own word of it: SwiftUI's can skip the background when the app is
// put to sleep at once, and a view "appears" again whenever the ringing page over it closes (12-30, on film: the page that
// had given way to the iPhone's alarm came back three seconds later and put the alarm off, with nobody there).
@MainActor enum RingDoor {
    private static var door = RingOne.Door(), watching = false
    static func watch(_ opened: @escaping @MainActor () -> Void) {
        guard !watching else { return }
        watching = true
        let c = NotificationCenter.default
        _ = c.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { door.left() } }
        _ = c.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { if door.active() { opened() } } }
        if UIApplication.shared.applicationState == .active, door.active() { opened() }
    }
}
// Any touch in the app, for "is he here" (RingOne): it only looks, and never takes a touch from anything. With the page
// down it waits for the finger to lift, and for what it pressed: the page sliding up under a thumb on Home's Stop could take
// the press away with it.
final class HandWatch: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private let touched: () -> Void
    private static weak var on: UIWindow?
    static func install(_ touched: @escaping () -> Void) {
        guard on == nil, let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
        on = w
        w.addGestureRecognizer(HandWatch(touched))
    }
    private init(_ touched: @escaping () -> Void) {
        self.touched = touched
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false; delaysTouchesBegan = false; delaysTouchesEnded = false
        delegate = self
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { if RingPresenter.up { touched() } }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { lifted() }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { lifted() }
    private func lifted() {
        state = .failed
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [touched] in touched() }
    }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
}
#endif

// Where the Duo's fold crosses this page, in the page's own space: nil folded, or on a phone with no fold. Read at
// rest; while the page slides up or away it can't see the fold, and goes by what a page of its size last read at rest,
// or by where the Duo's hinge is (RingFoldRule), so it is laid out in its place from its first frame to its last.
struct RingFold: Equatable {
    var crease: CGRect?
    #if os(iOS)
    @MainActor static func read(_ g: GeometryProxy) -> RingFold {
        if #available(iOS 27.1, *) {
            let systems = !g.reservedRegions(kind: .division).isEmpty
            let read = systems ? nil : g.reservedRegions(kind: .division, options: .includeInactive).first?.frame
            let key = "\(Int(g.size.width))x\(Int(g.size.height))", rest = RingPresenter.atRest
            if let k = RingFoldRule.keep(read: read, systems: systems, atRest: rest), RingFoldSeen.bySize[key] != k { RingFoldSeen.bySize[key] = k }
            let i = g.safeAreaInsets
            let guess = RingFoldRule.guess(size: g.size, top: i.top, bottom: i.bottom, leading: i.leading, trailing: i.trailing)
            return RingFold(crease: RingFoldRule.use(read: read, systems: systems, atRest: rest, kept: RingFoldSeen.bySize[key], guess: guess))
        }
        return RingFold()
    }
    #else
    @MainActor static func read(_ g: GeometryProxy) -> RingFold { RingFold() }
    #endif
}
// What the ringing page read of the fold at rest, by its size, kept across launches: the first ring after a launch
// opens in its place too.
@MainActor enum RingFoldSeen {
    private static let key = "ringFoldSeen"
    static var bySize: [String: RingFoldRule.Kept] = load() { didSet { save() } }
    private static func load() -> [String: RingFoldRule.Kept] {
        guard let raw = UserDefaults.standard.dictionary(forKey: key) as? [String: [Double]] else { return [:] }
        return raw.compactMapValues { (v: [Double]) -> RingFoldRule.Kept? in
            if v.count == 4 { return .crease(CGRect(x: v[0], y: v[1], width: v[2], height: v[3])) }
            return v.isEmpty ? .plain : nil
        }
    }
    private static func save() {
        UserDefaults.standard.set(bySize.mapValues { k -> [Double] in
            if case .crease(let c) = k { return [Double(c.minX), Double(c.minY), Double(c.width), Double(c.height)] }
            return []
        }, forKey: key)
    }
}

struct RingScreen: View {
    @EnvironmentObject var model: ChumbyModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    // Everything the page says, kept while the alarm is there, so its words hold still as it closes.
    struct Shown: Equatable { var name: String; var sound: String; var snoozed: Bool; var until: Date?; var at: Date? }
    @State private var frozen: Shown?
    @State private var rattle = OctoRattle()
    @State private var sawRing = false
    @State private var stopping = false
    @State private var snoozing = false
    @State private var nothing = false
    // How the ring ended ("Stopped on the Chumby"), said in the status line's place for a moment before the page goes: it
    // used to go in silence the instant the line went empty (12-25).
    @State private var ending: String?
    @State private var endedAt = Date.distantPast
    // The Chumby's readings as the page opened: one more is the first it has heard since.
    @State private var readingsAtOpen: Int?
    // "Can't reach the Chumby. Stop it there." was said of the Stop on its way: when it lands after all, the page says so.
    @State private var saidCannot = false

    var live: Shown? {
        guard let r = model.sys.ringing else { return nil }
        // When it began: the Chumby's own note of its newest ring, when that is this alarm's.
        let at = model.state.rang.flatMap { $0.name == r.name && Date().timeIntervalSince1970 - $0.t < 7200 ? Date(timeIntervalSince1970: $0.t) : nil } ?? model.ringHint?.rang
        return Shown(name: r.name, sound: r.sound, snoozed: r.snoozed, until: model.snoozeEnds, at: at)
    }
    var hinted: Shown? { model.ringHint.map { Shown(name: $0.name, sound: $0.sound, snoozed: $0.snoozed, until: $0.again, at: $0.rang) } }
    var shown: Shown? { live ?? frozen ?? hinted }
    var dark: Bool { scheme == .dark }
    // Out of reach: the page says so and offers no key that can't land (as the small card does).
    var away: Bool { model.unreachable && !stopping && !over }
    // Nothing to do here any more: over, or nothing was ringing.
    var over: Bool { nothing || ending != nil }
    var failure: String? { ChumbyModel.pose == "ringfail" ? "Didn’t stop. \(ChumbyWords.notAnswering)." : ending == nil ? model.failed("ring") : nil }
    func close() { model.ringHint = nil; model.ringScreen = false }
    func leave() {
        guard ending == nil else { return }
        // A backup beep took over from the ring: Home's card for it has the Stop, so the page is out of the way at once.
        if model.birdsong != nil { close(); return }
        endedAt = Date()
        withAnimation(.easeOut(duration: 0.2)) { ending = RingEndWords.say(model.ringEnds, name: frozen?.name, stoppedHere: RingDesk.confirmed(RingDesk.stoppedKey), now: Date()) }
        if ending == RingEndWords.unknown { Task { await model.askRingEnds() } }
        Task {
            try? await Task.sleep(nanoseconds: UInt64(RingEndWords.shown * 1_000_000_000))
            // (ringing again meanwhile: the words above are gone and the page is a ringing page)
            if ending != nil { close() }
        }
    }

    var status: String {
        if let ending { return ending }
        if nothing { return "Nothing is ringing now" }
        // (or, once the Chumby says it holds the Stop for its panel, that it is waiting)
        if stopping { return model.ringWorking == RingFollow.waitingWords ? RingFollow.waitingWords : "Stopping…" }
        // A press from here, the card or the notification, until the Chumby confirms it (the same words everywhere).
        if let w = model.ringWorking { return w }
        if away { return model.reachWords }
        guard let s = shown else { return "Reaching the Chumby…" }
        if s.snoozed { return s.until.map { "Snoozed until \($0.formatted(date: .omitted, time: .shortened))" } ?? "Snoozed" }
        return "Ringing"
    }
    // Through a snooze with time left, when it rings again: the status line counts it down to the second (12-03, Richard:
    // only the minute showed until the snooze lapsed), with the clock time it ends after it.
    var again: Date? {
        guard !over, !stopping, model.ringWorking == nil, !away, let s = shown, s.snoozed, let u = s.until, u > Date() else { return nil }
        return u
    }
    var title: String {
        guard let s = shown else { return "" }
        let n = s.name.hasPrefix(Alarm.calendarPrefix) ? String(s.name.dropFirst(Alarm.calendarPrefix.count)) : s.name
        return n.isEmpty ? "Alarm" : n
    }
    // "2:40 PM alarm · Pandora: Today's Hits"
    var detail: String {
        guard let s = shown else { return "" }
        return [s.at.map { "\($0.formatted(date: .omitted, time: .shortened)) alarm" } ?? "", s.sound].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    var snoozeLength: String? {
        guard let r = model.sys.ringing, let m = model.state.alarms.first(where: { $0.name == r.name })?.snooze, Int(m) != nil else { return nil }
        return "\(m) min"
    }

    var body: some View {
        NavigationStack {
            GeometryReader { g in
                let fold = RingFold.read(g).crease
                // Half the crease and a little air on each side of it, as the app's two panes keep (never less than 24).
                let air: CGFloat = fold.map { min(max(24, min($0.width, $0.height) / 2 + 4), 40) } ?? 0
                Group {
                    if let c = fold, c.width >= c.height {
                        // Open and upright (how he holds it): the fold runs across. The clock has the upper half and the
                        // keys the lower, one column of one width, gathered at the fold from either side (centred in their
                        // halves, the two floated apart over a band of bare sea), nothing on the crease.
                        let top = max(c.midY - air, 0), column = min(g.size.width - 40, 500)
                        VStack(spacing: 0) {
                            face(big: min(column * 0.24, top * 0.3, 128)).frame(width: column)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).frame(height: top)
                            Color.clear.frame(height: air * 2)
                            keys.frame(width: column).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        }
                    } else if let c = fold {
                        // Open flat: the fold runs down. The clock left of it, the keys right of it.
                        let left = max(c.midX - air, 0)
                        HStack(spacing: 0) {
                            face(big: min(g.size.height * 0.26, left * 0.24, 104)).frame(maxWidth: .infinity, maxHeight: .infinity).frame(width: left)
                            Color.clear.frame(width: air * 2)
                            keys.frame(maxWidth: 420).frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    } else if g.size.width > g.size.height {
                        // Folded and on its side.
                        HStack(spacing: 24) {
                            face(big: min(g.size.height * 0.24, 88)).frame(maxWidth: .infinity)
                            keys.frame(maxWidth: 400).frame(maxWidth: .infinity)
                        }
                    } else {
                        // Folded and upright: the clock over the keys, the keys in the thumb's reach.
                        VStack(spacing: 0) {
                            Spacer(minLength: 8)
                            face(big: min(g.size.width * 0.24, g.size.height * 0.15, 104))
                            Spacer(minLength: 16)
                            keys.frame(maxWidth: 460)
                        }
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 20)
                .frame(width: g.size.width, height: g.size.height)
            }
            .background { SeaBackground().ignoresSafeArea() }
            .font(.custom("Trebuchet MS", size: 16))
            .foregroundStyle(ChumbyPalette.ink(dark))
            // The way out without touching the alarm is the system's own item. One key, so the bar stays across the top
            // (the app's ruling for a page with a single close button), never a side column holding one glyph.
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button { close() } label: { Label("Close", systemImage: "xmark") } }
            }
        }
        .tint(ChumbyPalette.acc(dark))
        .onAppear {
            if readingsAtOpen == nil { readingsAtOpen = model.ringReadings }
            if let l = live { sawRing = true; frozen = l }
        }
        // Gone by any road (closed here, or the page under it put away): the model is told, so it can come up again.
        .onDisappear { if model.ringScreen { model.ringHint = nil; model.ringScreen = false } }
        .onChange(of: live) { _, l in
            if let l { sawRing = true; nothing = false; if ending != nil { ending = nil; stopping = false }; frozen = l }
            // Over (stopped on the Chumby, by the card or Siri, or played out): the page has nothing left to offer. It says
            // how it ended, then goes.
            else if sawRing && !stopping { leave() }
        }
        .onChange(of: model.ringCannot) { _, c in if c != nil { saidCannot = true } }
        // How it ended came a moment after the page had begun to go: its last words say it.
        .onChange(of: model.ringEnds) { _, e in
            guard ending == RingEndWords.unknown, Date().timeIntervalSince(endedAt) < RingEndWords.refined else { return }
            withAnimation(.easeOut(duration: 0.2)) { ending = RingEndWords.say(e, name: frozen?.name, stoppedHere: nil, now: Date()) }
        }
        // Opened from a tap, and the first reading taken since says nothing is ringing (stopped on the Chumby meanwhile,
        // or an old notification): said, then out of the way. Decided by a reading, never by a clock: on a slow link the
        // page waits, saying it is reaching the Chumby, with the keys there to be used.
        .onChange(of: model.ringReadings) { _, n in
            guard n > (readingsAtOpen ?? n), model.sys.ringing == nil, !sawRing, !stopping, !over, ChumbyModel.pose.isEmpty else { return }
            withAnimation(.snappy) { nothing = true }
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if model.sys.ringing == nil { close() }
            }
        }
        // For the build's film: the ringing page itself, snoozed and then stopped, on a stand-in that answers as the Chumby does.
        .task {
            guard ChumbyModel.pose == "ringpagedemo" else { return }
            try? await Task.sleep(nanoseconds: 5_000_000_000); snooze()
            try? await Task.sleep(nanoseconds: 5_000_000_000); stop()
        }
        // For the build's film of a Stop the Chumby holds for its panel (-pose ringpagestop): Stop alone, 5 s in.
        .task {
            guard ChumbyModel.pose == "ringpagestop" else { return }
            try? await Task.sleep(nanoseconds: 5_000_000_000); stop()
        }
        .task(id: model.sys.ringing != nil) {
            // Still going twenty seconds on with no card on the Lock Screen: the app puts one there.
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            if !Task.isCancelled, let r = model.sys.ringing, !model.unreachable, let s = live {
                let m = model.state.alarms.first { $0.name == r.name }.flatMap { Int($0.snooze) }
                RingLink.ensure(.init(name: title == "Alarm" ? "" : title, sound: r.sound, at: (s.at ?? Date()).timeIntervalSince1970, snoozed: r.snoozed, until: s.until?.timeIntervalSince1970, snooze: m))
            }
        }
    }

    // The clock and the alarm, on the app's own card, so every word has the same ground under it whatever the sea is
    // doing behind (bare on the light sea, the orange and the grey lines fell to about 2.5:1 over its coral and mint).
    func face(big: CGFloat) -> some View {
        let quiet = shown?.snoozed == true || over || away
        return VStack(spacing: 4) {
            // He rattles while it rings and sleeps through a snooze.
            // His rattle dies away over a quarter second when the alarm is snoozed or stopped, and his eyes close with
            // it: before, he stopped dead at whatever angle he had reached and snapped upright in one frame.
            TimelineView(.animation(paused: still)) { ctx in
                let m = rattle.step(ctx.date.timeIntervalSinceReferenceDate, on: !(quiet || still))
                OctopusMark(color: ChumbyPalette.oct(dark), blink: 0.08 + 0.92 * m.amp)
                    .frame(width: big * 0.8)
                    .rotationEffect(.degrees(sin(m.phase) * 7 * m.amp), anchor: .bottom)
                    .offset(y: -3 * abs(sin(m.phase / 2)) * m.amp)
            }
            .frame(height: big * 0.7)
            .accessibilityHidden(true)
            .padding(.bottom, 8)
            // One line that changes hands: the old words are gone before the new ones come. A Stop or Snooze the Chumby
            // didn't take is said here, in the line's own place, so the page never grows past the display.
            ZStack {
                if let f = failure, !stopping || model.ringCannot != nil {
                    // (on one line folded too, a little smaller: on two, the card grew and everything under it moved; film, 12-25)
                    ViewThatFits(in: .horizontal) {
                        Label(f, systemImage: "exclamationmark.circle.fill").font(.custom("Trebuchet MS", size: 17).weight(.bold)).lineLimit(1).fixedSize()
                        Label(f, systemImage: "exclamationmark.circle.fill").font(.custom("Trebuchet MS", size: 15).weight(.bold)).lineLimit(1).fixedSize()
                        Label(f, systemImage: "exclamationmark.circle.fill").font(.custom("Trebuchet MS", size: 17).weight(.bold))
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }
                        .foregroundStyle(ChumbyPalette.warn(dark))
                        .id("failure")
                        .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.12)), removal: .opacity.animation(.easeOut(duration: 0.1))))
                } else {
                    // The word cross-fades in place: the new one is on its way up as the old one goes, so the line is
                    // never blank (gate, 11-20: it stood empty for two frames as a Snooze was confirmed).
                    statusLine.id(status)
                        .font(.custom("Trebuchet MS", size: 20).weight(.bold))
                        .foregroundStyle(quiet || stopping || shown == nil ? ChumbyPalette.sub(dark) : ChumbyPalette.warn(dark))
                        .transition(.ringWord)
                }
            }
            .animation(.easeOut(duration: 0.2), value: status)
            .animation(.easeOut(duration: 0.2), value: failure)
            // The time now, large: the first thing wanted on waking.
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let c = clockParts(ctx.date)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(c.0).font(.custom("Trebuchet MS", size: big).weight(.bold)).monospacedDigit().contentTransition(.numericText())
                    Text(c.1).font(.custom("Trebuchet MS", size: big * 0.3).weight(.bold))
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                .accessibilityElement(children: .combine)
            }
            // The alarm's two lines keep their room while the first reading is on its way (the page opened with no word
            // of the ring yet): the card is its full size from the start, so nothing on it moves when they arrive. Before,
            // the card grew under "Reaching the Chumby…" as it left, and those words crossed the clock for three frames
            // (film, 11-20).
            let reaching = shown == nil && !over && !away
            if shown != nil || reaching {
                Text(reaching ? " " : title).font(.custom("Trebuchet MS", size: 26).weight(.bold)).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8)
                    .contentTransition(.opacity)
                if reaching || !detail.isEmpty {
                    Text(reaching ? " " : detail).font(.custom("Trebuchet MS", size: 17)).foregroundStyle(ChumbyPalette.sub(dark)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 22)
        .frame(maxWidth: .infinity)
        .card()
        // One piece: when the page makes room (the Snooze key leaving as a snooze is confirmed) the card and every
        // line on it move together. Without it each line found its own way, and for five frames the old status stood
        // at the old height over the new one, with the alarm's name drawn twice (film, 11-20, folded).
        .geometryGroup()
    }

    // "Snoozed · rings again in 4:32" ticking, then "until 3:34 PM" when it fits; else the status in words. The time left is
    // in the line's own text, on its baseline, in the ink colour so it reads first.
    @ViewBuilder var statusLine: some View {
        if let u = again {
            let left = Text(timerInterval: Date()...max(u, Date()), countsDown: true, showsHours: false).foregroundStyle(ChumbyPalette.ink(dark))
            let until = u.formatted(date: .omitted, time: .shortened)
            ViewThatFits(in: .horizontal) {
                (Text("Snoozed · rings again in ") + left + Text(" · \(until)")).monospacedDigit().lineLimit(1).fixedSize()
                (Text("Snoozed · rings again in ") + left).monospacedDigit().lineLimit(1).fixedSize()
                (Text("Rings again in ") + left).monospacedDigit().lineLimit(1)
            }
            .accessibilityElement(children: .combine)
        } else {
            Text(status)
        }
    }

    @ViewBuilder var keys: some View {
        let snoozed = shown?.snoozed == true
        VStack(spacing: 14) {
            // Nothing answering: Stop stays (it is tried for minutes, and says so), Snooze goes and keeps its room, so Stop is
            // never moved from under a thumb. A Snooze that lands late would quiet a ring at a time nobody chose.
            let deaf = model.unreachable
            if !snoozed {
                Button { snooze() } label: {
                    // The mark and the word are one piece: when the snooze's length arrives beside them they move over
                    // together (as a Label, the word jumped and the symbol slid across it; film, 11-20).
                    HStack(spacing: 8) {
                        // Snooze is the octopus's nap: him asleep with his "z", the card's own mark, on the
                        // same gel as Stop in the octopus's blue (12-03, Richard: "not whimsical or anything").
                        HStack(spacing: 8) { RingSnoozeMark(size: 24); Text("Snooze") }.geometryGroup()
                        // Its room is kept while the first reading is on its way, as the card's lines are.
                        if let m = snoozeLength ?? (model.sys.ringing == nil ? "9 min" : nil) {
                            Text(m).fontWeight(.regular).foregroundStyle(.white.opacity(0.8)).opacity(snoozeLength == nil ? 0 : 1).transition(.opacity)
                        }
                    }
                    .geometryGroup()
                    .animation(ChumbyModel.ringSpring, value: snoozeLength)
                    .accessibilityElement(children: .combine)
                    .font(.custom("Trebuchet MS", size: 22).weight(.bold))
                    .foregroundStyle(.white)
                    .shadow(color: ChumbyPalette.hex(ChumbyGel.snooze.rim).opacity(0.5), radius: 1, y: 1)
                    .frame(maxWidth: .infinity, minHeight: 68)
                    .background { ChumbyGel(colors: ChumbyGel.snooze.colors, rim: ChumbyGel.snooze.rim) }
                    .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                }
                .buttonStyle(GelPress(enabled: !(snoozing || stopping)))
                .disabled(snoozing || stopping)
                .opacity(deaf ? 0 : model.ringWorking != nil && !model.ringStopping ? 0.45 : 1).allowsHitTesting(!deaf).accessibilityHidden(deaf)   // a Snooze on its way, whatever its words by now
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
            // "Stop" in every state, as every other place says it: stopping a snoozed alarm ends it for good.
            SlideToStop(busy: stopping || model.ringStopping) { stop() }
        }
        // Over, the keys fade where they are and keep their room: folded, the card slid down over them as they went (film, 12-25).
        .opacity(over ? 0 : 1).allowsHitTesting(!over).accessibilityHidden(over)
        .animation(ChumbyModel.ringSpring, value: snoozed)
        .animation(.snappy, value: over)
        .animation(.snappy, value: model.unreachable)
    }

    func stop() {
        guard !stopping else { return }
        // For the build's logs: which side of the press a late frame is on.
        SwipeLog.mark("ring page: Stop pressed")
        withAnimation(.easeOut(duration: 0.2)) { stopping = true }
        saidCannot = false
        Task {
            // "Stopping…" is held long enough to be read, however quickly the Chumby answers.
            async let held: Void? = try? await Task.sleep(nanoseconds: 600_000_000)
            let ok = await model.ringOffTask().value
            _ = await held
            // Taken: the page goes with the key still at the far end (springing it back as the page leaves read as a
            // Stop undone). Not taken: the key returns, ready to slide again, and the status line says why.
            // (after "Can't reach the Chumby. Stop it there." it says it did stop first: the page went on those words, film 12-25)
            if ok, saidCannot { leave() } else if ok { close() } else {
                withAnimation(.easeOut(duration: 0.2)) { stopping = false }
                if live == nil, sawRing { leave() }   // over by another road while the Stop was on its way
            }
        }
    }
    func snooze() {
        guard !snoozing else { return }
        SwipeLog.mark("ring page: Snooze pressed")
        snoozing = true
        Task { _ = await model.ringSnoozeTask().value; snoozing = false }
    }
}

// Stop, slid: the gel slab of Home's Skip in the app's orange, with a white key that is dragged to its far end. A tap
// does nothing, a slide let go short springs back, and only the whole run (or a decided flick toward it) stops the
// alarm. One haptic, the thunk as it lands (ChumbyModel.ringOffTask gives it).
struct SlideToStop: View {
    var busy = false
    let done: () -> Void
    // Let go short of the end, or the touch taken away by the system, the key springs back by itself (the gesture's own
    // reset): set back in the gesture's ending, it was at the start in one frame (film, 11-20).
    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.32, dampingFraction: 0.7))) private var pull: CGFloat = 0
    @State private var landed = false
    @State private var from: CGFloat = 0
    static let height: CGFloat = 76, key: CGFloat = 60, inset: CGFloat = 8
    var body: some View {
        GeometryReader { g in
            let run = max(g.size.width - Self.key - Self.inset * 2, 1)
            // A Stop on its way that wasn't slid here (pressed on the Lock Screen or Home's card, with this page up) takes
            // the key across all the same: the bar never says "Slide to stop" under a card that says "Stopping…".
            let k = landed || busy ? 1 : max(min(max(pull / run, 0), 1), from)
            ZStack(alignment: .leading) {
                ChumbyGel(colors: ChumbyGel.stop.colors, rim: ChumbyGel.stop.rim)
                // The words go as the key crosses, by their own colour and their shadow's, never by the opacity of the two
                // together: that is drawn off screen first, with a shader of its own, and the first frame to need it
                // (the key's first move, or a Stop pressed elsewhere landing here) held the main thread 1.56 s while it
                // was built (stopqueued-open-log 7.00 to 8.56, 12-23), "Stopping…" not yet on the page.
                let words = max(0, 1 - Double(k) * 1.8)
                Text("Slide to stop").font(.custom("Trebuchet MS", size: 20).weight(.bold)).foregroundStyle(.white.opacity(words))
                    .shadow(color: .black.opacity(0.18 * words), radius: 1, y: 1)
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .padding(.leading, Self.key + Self.inset * 2).padding(.trailing, 16)
                    .frame(maxWidth: .infinity)
                RoundedRectangle(cornerRadius: 19, style: .continuous).fill(.white)
                    .shadow(color: ChumbyPalette.hex(0x9c2c08).opacity(0.35), radius: 3, y: 2)
                    .overlay {
                        // Landed, it holds the stop mark (the status line says "Stopping…"); a spinner here left the
                        // page with one turning on the key.
                        Image(systemName: k > 0.02 ? "stop.fill" : "chevron.right.2").font(.system(size: 22, weight: .heavy)).foregroundStyle(ChumbyPalette.orange)
                    }
                    .frame(width: Self.key, height: Self.key)
                    .padding(.leading, Self.inset)
                    .modifier(KeyRun(k: k, run: run))
            }
            .animation(.spring(response: 0.22, dampingFraction: 0.8), value: busy)
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .gesture(
                DragGesture(minimumDistance: 4)
                    .updating($pull) { v, pull, _ in if !landed && !busy { pull = v.translation.width } }
                    .onEnded { v in
                        guard !landed, !busy else { return }
                        // The whole run, or a flick already past halfway that would carry it there.
                        let far = v.translation.width / run, carried = v.predictedEndTranslation.width / run
                        if far >= 0.8 || (far >= 0.45 && carried >= 1) {
                            // Held where the finger left it, then on to the end: not back to the start and out again.
                            var keep = Transaction(); keep.disablesAnimations = true
                            withTransaction(keep) { from = min(max(far, 0), 1) }
                            withAnimation(.spring(response: 0.22, dampingFraction: 0.8)) { landed = true }
                            done()
                        }
                    }
            )
        }
        .frame(height: Self.height)
        // Back from a Stop the Chumby didn't take: the key returns to its start, ready to be slid again.
        .onChange(of: busy) { _, b in if !b { withAnimation(.spring(response: 0.32, dampingFraction: 0.7)) { landed = false; from = 0 } } }
        .accessibilityElement()
        .accessibilityLabel("Stop the alarm")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if !busy { done() } }
    }
}

// The key's place on its bar, never past either end. Let go at speed, the spring takes the finger's own speed on with it: the
// key shot off the end of the bar, over the page, and came back a quarter of a second later (film a-in-front 117.5, 12-29).
struct KeyRun: GeometryEffect {
    var k: CGFloat
    let run: CGFloat
    var animatableData: CGFloat { get { k } set { k = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: min(max(k, 0), 1) * run, y: 0)) }
}

// The ringing page's octopus: his rattle's phase carried frame to frame, its reach eased in and out.
final class OctoRattle {
    private var last: TimeInterval?
    private var phase = 0.0, amp = 0.0
    func step(_ t: TimeInterval, on: Bool) -> (phase: Double, amp: Double) {
        guard let was = last else { last = t; amp = on ? 1 : 0; return (phase, amp) }
        let dt = min(max(t - was, 0), 1.0 / 20)
        last = t
        if amp > 0.001 || on { phase = (phase + dt * 2 * .pi / 0.32).truncatingRemainder(dividingBy: 4 * .pi) }
        amp += ((on ? 1 : 0) - amp) * (1 - exp(-dt / 0.25))
        if !on, amp < 0.001 { amp = 0 }
        return (phase, amp)
    }
}

// For the build's films (12-03): real cards in the simulator's own Dynamic Island, which the gallery can only draw. With
// "-pose ringislandfilm": a ringing card at once (compact once the CI puts the app behind Settings), its alert at 10 s
// (the island opens by itself: expanded), a snoozed card beside it at 20 s (two cards: one compact, one minimal) and its
// alert at 26 s. The app is kept awake for it in the background. Nothing reaches a Mac or a Chumby: a pose is staged.
@MainActor enum RingIslandPose {
    static func run() {
        #if os(iOS)
        guard ChumbyModel.pose == "ringislandfilm", ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        #if canImport(UIKit)
        let awake = UIApplication.shared.beginBackgroundTask(withName: "ringislandfilm", expirationHandler: nil)
        #endif
        Task {
            let now = Date()
            let name = "CR Shift: Screener", sound = "Here’s Where The Story Ends Radio"
            let ringing = ChumbyRingAttributes.ContentState(name: name, sound: sound, at: now.timeIntervalSince1970, snoozed: false)
            let snoozed = ChumbyRingAttributes.ContentState(name: name, sound: sound, at: now.timeIntervalSince1970 - 60, snoozed: true, until: now.timeIntervalSince1970 + 20 + 531)
            func alert(_ t: String) -> AlertConfiguration { AlertConfiguration(title: LocalizedStringResource(stringLiteral: t), body: LocalizedStringResource(stringLiteral: name), sound: .default) }
            let one = try? Activity.request(attributes: ChumbyRingAttributes(id: "pose-0"), content: ActivityContent(state: ringing, staleDate: nil), pushType: nil)
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            await one?.update(ActivityContent(state: ringing, staleDate: nil), alertConfiguration: alert("Alarm ringing"))
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            let two = try? Activity.request(attributes: ChumbyRingAttributes(id: "pose-1"), content: ActivityContent(state: snoozed, staleDate: nil), pushType: nil)
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            await two?.update(ActivityContent(state: snoozed, staleDate: nil), alertConfiguration: alert("Snoozed"))
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            #if canImport(UIKit)
            UIApplication.shared.endBackgroundTask(awake)
            #endif
        }
        #endif
    }
}

// For the build's films (12-12): a real ringing card on the simulator's Lock Screen whose keys run the real intents
// against the stand-in Chumby ("-pose ringpress -address …/liveringing"), so CI can press Snooze on the card itself and
// film it going "Snoozing…" then snoozed. Kept awake two minutes. Nothing reaches a Mac.
@MainActor enum RingPressPose {
    static func run() {
        #if os(iOS)
        guard ChumbyModel.pose == "ringpress" else { return }
        // Said in the app's log (CI keeps it), so a card that never shows is told apart from one iOS refused (gate, 12-12).
        print("ringpress: activities enabled \(ActivityAuthorizationInfo().areActivitiesEnabled)")
        #if canImport(UIKit)
        let awake = UIApplication.shared.beginBackgroundTask(withName: "ringpress", expirationHandler: nil)
        #endif
        Task {
            let now = Date()
            let ringing = ChumbyRingAttributes.ContentState(name: "CR Shift: Screener", sound: "Here’s Where The Story Ends Radio", at: now.timeIntervalSince1970, snoozed: false, snooze: 9)
            do { let a = try Activity.request(attributes: ChumbyRingAttributes(id: "pose-press"), content: ActivityContent(state: ringing, staleDate: nil), pushType: nil); print("ringpress: card \(a.id) \(a.activityState)") }
            catch { print("ringpress: card refused: \(error)") }
            try? await Task.sleep(nanoseconds: 120_000_000_000)
            #if canImport(UIKit)
            UIApplication.shared.endBackgroundTask(awake)
            #endif
        }
        #endif
    }
}

// For the build (12-13, "Snooze and Stop must land first time"): the card's own two keys' intents run as iOS runs them
// from the Lock Screen, against the ringing stand-in ("-pose ringkeys -address …/liveringing", or …/liveslow, which
// answers in 5.5 s as his Chumby does while it rings): Snooze, the same Snooze again 2 s on (it must send nothing), then
// Stop. Each press is noted with how it ended, how long it took and what the card then says, in Caches/ringkeys.txt.
@MainActor enum RingKeysPose {
    static func run() {
        #if os(iOS)
        guard ChumbyModel.pose == "ringkeys" else { return }
        #if canImport(UIKit)
        let awake = UIApplication.shared.beginBackgroundTask(withName: "ringkeys", expirationHandler: nil)
        #endif
        Task {
            var notes: [String] = []
            func note(_ s: String) {
                notes.append(s); print("ringkeys: " + s)
                if let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first { try? (notes.joined(separator: "\n") + "\n").write(to: dir.appendingPathComponent("ringkeys.txt"), atomically: true, encoding: .utf8) }
            }
            func card() -> String {
                guard let s = ChumbyRingCard.all.first?.content.state else { return "no card" }
                return "card: " + (s.working ?? (s.problem ?? (s.snoozed ? "snoozed until \(s.again.map { $0.formatted(date: .omitted, time: .standard) } ?? "?")" : "ringing")))
            }
            func out() -> String { ChumbyRingActions.lastOut.map { String(describing: $0) } ?? "nothing" }
            note("activities enabled \(ActivityAuthorizationInfo().areActivitiesEnabled), routes \(chumbyRoutes(nil).map(\.absoluteString))")
            // every card left from an earlier round goes first, so each round presses one card (gate 12-13)
            for a in Activity<ChumbyRingAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
            note("cards left from before: ended; now \(ChumbyRingCard.all.count)")
            let now = Date()
            let ringing = ChumbyRingAttributes.ContentState(name: "CR Shift: Screener", sound: "Here’s Where The Story Ends Radio", at: now.timeIntervalSince1970, snoozed: false, snooze: 9)
            do { _ = try Activity.request(attributes: ChumbyRingAttributes(id: "pose-keys"), content: ActivityContent(state: ringing, staleDate: nil), pushType: nil); note("card up: " + card()) }
            catch { note("card refused: \(error.localizedDescription)") }
            // past the launch's first readings of the stand-in (the app stays in front: behind Settings iOS suspended it
            // within 30 s, mid-press, on the first CI run)
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            // Where a press waits, should one never answer (CI 12-13: the Snooze reached the stand-in and was
            // taken, and its intent hadn't answered 90 s on): every 5 s the step it is in is noted.
            var step = "", stepAt = Date()
            func at(_ s: String) { step = s; stepAt = Date(); note("· " + s) }
            let dog = Task { while !Task.isCancelled { try? await Task.sleep(nanoseconds: 5_000_000_000); if !step.isEmpty { note("  still in \(step), \(Int(Date().timeIntervalSince(stepAt))) s") } } }
            if chumbyRoutes(nil).first?.path == "/liveringing" {
                // the Snooze's own steps, one by one (ChumbyRingActions.snooze)
                at("card says Snoozing…"); await ChumbyRingCard.change { $0.working = "Snoozing…"; $0.problem = nil }
                at("press to the Chumby"); let o = await RingDesk.shared.press(.snooze); note("  -> \(o) (\(await RingDesk.shared.lastHow))")
                at("card shows the snooze"); await ChumbyRingCard.change { $0.working = nil; $0.snoozed = true }
                at("backup moves"); let b = await ChumbyRingActions.backupAfter(o, stop: false, name: ChumbyRingCard.name); note("  -> \(b)")
                at("notice cleared"); await ChumbyRingCard.clearNotice()
                at("Mac told"); await ChumbyRingCard.handled()
                at(""); note("steps done; " + card())
                dog.cancel(); note("done")
                #if canImport(UIKit)
                UIApplication.shared.endBackgroundTask(awake)
                #endif
                return
            }
            at("Snooze intent")
            var t = Date()
            _ = try? await ChumbyRingSnoozeIntent().perform()
            note("Snooze: \(out()) in \(Int(Date().timeIntervalSince(t) * 1000)) ms (\(await RingDesk.shared.lastHow)); " + card())
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            at("Snooze intent again")
            t = Date()
            _ = try? await ChumbyRingSnoozeIntent().perform()
            note("Snooze again 2 s on: stands \(ChumbyRingActions.snoozeStands()) in \(Int(Date().timeIntervalSince(t) * 1000)) ms; " + card())
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            at("Stop intent")
            t = Date()
            _ = try? await ChumbyRingStopIntent().perform()
            note("Stop: \(out()) in \(Int(Date().timeIntervalSince(t) * 1000)) ms (\(await RingDesk.shared.lastHow)); " + card())
            at(""); dog.cancel()
            note("done")
            #if canImport(UIKit)
            UIApplication.shared.endBackgroundTask(awake)
            #endif
        }
        #endif
    }
}
