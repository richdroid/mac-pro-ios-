import SwiftUI
import AppIntents
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
import AlarmKit
import ActivityKit
#endif

// The last line (Richard, 2026-11-19: "I need to be woken up by any means necessary"): for each ring the Chumby will
// make, this iPhone keeps an alarm of its own, set to ring a little after the Chumby's loud beep (music, then the beep,
// then the phone), which sounds through Silent and Focus. A Stop pressed on this phone (the app's page, the Lock Screen
// card, the notification, Siri or Control Center) takes it away, and so does a Stop on the Chumby itself once the Mac
// reads the Chumby's own record of it (a=hist "stop"; Richard, 11-19). A Snooze anywhere moves it. A ring that dies, plays
// out unheard or is cut off by a restart keeps it: that is exactly the one it is for. The rules are in ChumbyBackupPlan;
// this is the AlarmKit end.
#if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
struct ChumbyBackupMeta: AlarmMetadata {}
#endif

// The only place AlarmKit is touched. (The Mac-side typecheck has no AlarmKit, so there it is empty and does nothing.)
private enum Kit {
    enum Auth: String { case notDetermined = "not determined", denied, authorized }
    #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
    private static func auth(_ s: AlarmManager.AuthorizationState) -> Auth {
        switch s { case .authorized: return .authorized; case .denied: return .denied; default: return .notDetermined }
    }
    static var state: Auth { auth(AlarmManager.shared.authorizationState) }
    static var listed: [UUID]? { (try? AlarmManager.shared.alarms).map { $0.map(\.id) } }
    static func request() async -> Auth { auth((try? await AlarmManager.shared.requestAuthorization()) ?? .denied) }
    // False when iOS refused and still has it (RingOne.stillThere).
    @discardableResult static func cancel(_ id: UUID) -> Bool {
        do { try AlarmManager.shared.cancel(id: id); return true } catch { return !RingOne.stillThere(id, listed: listed) }
    }
    static var ids: [UUID] { ((try? AlarmManager.shared.alarms) ?? []).map(\.id) }
    // The ones sounding now (12-11: never cancelled by a plan, only by a Stop or Snooze).
    static var alerting: Set<UUID> { Set(((try? AlarmManager.shared.alarms) ?? []).filter { $0.state == .alerting }.map(\.id)) }
    // Told each time iOS's alarms change (one begins to sound, is stopped, goes), while the app runs.
    static func watch(_ heard: @escaping @MainActor (Set<UUID>, [UUID]) -> Void) async {
        for await all in AlarmManager.shared.alarmUpdates {
            await heard(Set(all.filter { $0.state == .alerting }.map(\.id)), all.map(\.id))
        }
    }
    // The ring's own alarm (BackupPlan.shownRings): iOS's alarm, shown through Focus on the Lock Screen and in the Dynamic
    // Island, its Stop and Snooze the Chumby's own (ChumbyPhoneAlarmStopIntent, ChumbyPhoneAlarmSnoozeIntent), and all but
    // silent (ChumbyHush.caf: two seconds a few steps above nothing, looped), so the Chumby is what he hears.
    static let hush = "ChumbyHush.caf"
    // Drawn in the Chumby's own hand as far as iOS lets an alarm be (12-11, Richard: "maintain the general aesthetic of
    // the notif"): the orange of the app's Stop key (ChumbyGel.stop) as the alarm's tint, and the waves the app's Snooze
    // key and the ring notification's Snooze wear. iOS draws the alarm itself; the Lock Screen card beside it is ours.
    static let stopOrange = ChumbyPalette.orange
    static let snoozeGlyph = "water.waves"
    static func scheduleShown(_ e: BackupPlan.Entry) async throws {
        let name = BackupPlan.shown(e.name)
        // Put back after a press that didn't land: it says why it's back, in the card's words (gate, 12-11).
        let title = e.reshown == true ? "Chumby hasn’t confirmed. Try again." : name.isEmpty ? "Chumby alarm" : name
        let snooze = AlarmButton(text: "Snooze", textColor: .white, systemImageName: Kit.snoozeGlyph)
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = AlarmPresentation.Alert(title: LocalizedStringResource(stringLiteral: title), secondaryButton: snooze, secondaryButtonBehavior: .custom)
        } else {
            alert = AlarmPresentation.Alert(title: LocalizedStringResource(stringLiteral: title),
                                            stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill"),
                                            secondaryButton: snooze, secondaryButtonBehavior: .custom)
        }
        let attributes = AlarmAttributes<ChumbyBackupMeta>(presentation: AlarmPresentation(alert: alert), metadata: nil, tintColor: Kit.stopOrange)
        let config = AlarmManager.AlarmConfiguration<ChumbyBackupMeta>.alarm(schedule: .fixed(e.fireAt), attributes: attributes,
                                                                              stopIntent: ChumbyPhoneAlarmStopIntent(alarm: e.id), secondaryIntent: ChumbyPhoneAlarmSnoozeIntent(),
                                                                              sound: .named(hush))
        _ = try await AlarmManager.shared.schedule(id: e.id, configuration: config)
    }
    // 12-13 (Richard: "the full screen notification, which I don't want"): iOS shows every alarm full screen, and an alarm
    // is the one thing that sounds through Silent and Focus. So a backup comes up only when nobody has stopped or snoozed
    // the Chumby (90 s in, and again after its loud beep), loud, and its title says why it is there.
    // Gate 12-13: a plain fact, never a claim about the Chumby (a Stop on it can miss a force-quit app): which ring, by
    // its minute, "Chumby alarm · 3:25 PM".
    static func backupTitle(_ e: BackupPlan.Entry) -> String { e.title ?? "Chumby alarm · " + e.ringAt.formatted(date: .omitted, time: .shortened) }
    static func schedule(_ e: BackupPlan.Entry) async throws {
        let title = backupTitle(e)
        // 12-11 (gate): the same keys as the ring's own alarm, which goes once this sounds (one alarm up per ring): its Stop
        // and Snooze stop or snooze the Chumby too. Its sound stays the loud default (never ChumbyHush.caf).
        let snooze = AlarmButton(text: "Snooze", textColor: .white, systemImageName: Kit.snoozeGlyph)
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = AlarmPresentation.Alert(title: LocalizedStringResource(stringLiteral: title), secondaryButton: snooze, secondaryButtonBehavior: .custom)
        } else {
            alert = AlarmPresentation.Alert(title: LocalizedStringResource(stringLiteral: title),
                                            stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill"),
                                            secondaryButton: snooze, secondaryButtonBehavior: .custom)
        }
        let attributes = AlarmAttributes<ChumbyBackupMeta>(presentation: AlarmPresentation(alert: alert), metadata: nil, tintColor: Kit.stopOrange)
        let config = AlarmManager.AlarmConfiguration<ChumbyBackupMeta>.alarm(schedule: .fixed(e.fireAt), attributes: attributes,
                                                                              stopIntent: ChumbyPhoneAlarmStopIntent(alarm: e.id), secondaryIntent: ChumbyPhoneAlarmSnoozeIntent())
        _ = try await AlarmManager.shared.schedule(id: e.id, configuration: config)
    }
    #else
    static var state: Auth { .denied }
    static func request() async -> Auth { .denied }
    @discardableResult static func cancel(_ id: UUID) -> Bool { true }
    static var ids: [UUID] { [] }
    static var listed: [UUID]? { nil }
    static var alerting: Set<UUID> { [] }
    static func watch(_ heard: @escaping @MainActor (Set<UUID>, [UUID]) -> Void) async {}
    static func schedule(_ e: BackupPlan.Entry) async throws {}
    static func scheduleShown(_ e: BackupPlan.Entry) async throws {}
    #endif
}

@MainActor
final class ChumbyBackupAlarm: ObservableObject {
    static let shared = ChumbyBackupAlarm()
    // delayKey: minutes after the Chumby's loud beep (11-19 on); oldDelayKey: minutes after the ring, as saved before
    static let onKey = "backupAlarmOn", delayKey = "backupAlarmAfterBeep", oldDelayKey = "backupAlarmDelay"
    // The ring shown as iOS's own full-screen alarm on this phone (12-11). Off unless he turns it on (12-12, Richard after
    // the first real ring: "the full screen notif was kind of in my way … I would prefer just the notif as it was before").
    static let showKey = "ringAlarmOn", showOffKey = "ringAlarmOff1212"
    // Once: every install goes back to the card and notification, whatever 12-11 left on; his choice after that stands.
    static func migrateShow() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: showOffKey) else { return }
        d.set(false, forKey: showKey)
        d.set(true, forKey: showOffKey)
    }
    // Once: a delay saved from the ring becomes one from the beep that rings the phone when it did (or just after the beep).
    static func migrateDelay() {
        let d = UserDefaults.standard
        guard d.object(forKey: delayKey) == nil, let old = d.object(forKey: oldDelayKey) as? Int else { return }
        d.set(BackupPlan.migrated(fromRing: old), forKey: delayKey)
    }
    private static let keptKey = "backupAlarms"

    enum Status { case off, notAsked, denied, on }
    @Published private(set) var status: Status = .off
    // the next backup armed, for the setting's line
    @Published private(set) var next: Date?
    // its time, when iOS hasn't got it (12-30: "Next: …" was said from the app's own list, with iOS's empty)
    @Published private(set) var missing: Date?
    // `settled`: a pass has just ended. Only then is one said to be missing: coming back to the app reads iOS's list before the
    // pass that sets a lost one again, and the switch said "Not set" for as long as that took.
    private func setNext(settled: Bool = false) {
        let all = entries + early, now = Date(), listed = Kit.state == .authorized ? Kit.listed : nil
        let m = BackupPlan.firstMissing(all, refused: refused, listed: listed, now: now)
        if settled || m == nil, missing != m { missing = m }
        next = all.map(\.fireAt).filter { $0 > now }.min()
    }
    // the Chumby's escalation as last read, for the setting's words
    @Published private(set) var escalation = BackupPlan.Escalation.standard

    var enabled: Bool { UserDefaults.standard.object(forKey: Self.onKey) as? Bool ?? true }
    var showing: Bool { Self.migrateShow(); return UserDefaults.standard.object(forKey: Self.showKey) as? Bool ?? false }
    var delay: Int {
        Self.migrateDelay()
        let d = UserDefaults.standard.object(forKey: Self.delayKey) as? Int ?? BackupPlan.defaultDelay
        return BackupPlan.delays.contains(d) ? d : BackupPlan.defaultDelay
    }
    private var entries: [BackupPlan.Entry] {
        get { UserDefaults.standard.data(forKey: Self.keptKey).flatMap { try? JSONDecoder().decode([BackupPlan.Entry].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: Self.keptKey) }
    }
    // The second backup (ring + 90 s), a lane of its own beside the first.
    private static let earlyKey = "backupAlarmsEarly", wantedKey = "backupWanted"
    private var early: [BackupPlan.Entry] {
        get { UserDefaults.standard.data(forKey: Self.earlyKey).flatMap { try? JSONDecoder().decode([BackupPlan.Entry].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: Self.earlyKey) }
    }
    // The ring's own alarms (BackupPlan.shownRings), a third lane.
    private static let shownKey = "ringAlarmsShown"
    private var shownList: [BackupPlan.Entry] {
        get { UserDefaults.standard.data(forKey: Self.shownKey).flatMap { try? JSONDecoder().decode([BackupPlan.Entry].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: Self.shownKey) }
    }
    // The backup ringing again 15, 25, 35, 45 and 60 min in (BackupPlan.againLeads, 12-18): a lane per slot.
    private static let againKey = "backupAlarmsAgain"
    // 12-18 evening: the ring-again alarms are full-screen, against his 12-12 ruling (the card and notification, not full
    // screen), so they waited behind this switch, OFF. 12-21 03:27Z, Richard, asked "Want new full-screen alarms on your
    // phone at +15, 25, 35, 45 and 60 min, only while the Chumby is still ringing? … A Stop on the Chumby cancels them":
    // "Turn repeats on". "Only while still ringing" means not after a Stop (lead, 12-22): a ring that plays out unheard
    // keeps them. ON unless the key is set false (BackupPlan.againOn); off, the lanes plan nothing and any held go.
    static let againOnKey = "backupAgainOn"
    static var againOn: Bool { BackupPlan.againOn(stored: UserDefaults.standard.object(forKey: againOnKey)) }
    private static var againSlots: Range<Int> { BackupPlan.againLeads.indices }
    private func again(_ i: Int) -> [BackupPlan.Entry] {
        UserDefaults.standard.data(forKey: Self.againKey + String(i)).flatMap { try? JSONDecoder().decode([BackupPlan.Entry].self, from: $0) } ?? []
    }
    private func setAgain(_ i: Int, _ v: [BackupPlan.Entry]) { UserDefaults.standard.set(try? JSONEncoder().encode(v), forKey: Self.againKey + String(i)) }
    // every ring-again alarm in every slot
    private var againAll: [BackupPlan.Entry] { Self.againSlots.flatMap { again($0) } }
    // Whether the ring at this minute will come up as an alarm here (its "Alarm ringing" notice then goes quietly).
    func shows(_ at: Date) -> Bool {
        let m = RingSchedule.minute(at)
        return showing && Kit.state == .authorized && shownList.contains { RingSchedule.minute($0.ringAt) == m && $0.fireAt > Date() }
    }
    // The rings last read, kept across launches so a launch, a foreground, a background wake or the ring's own push can
    // arm again with no read of the Chumby (12-08). Rings already past are dropped on reading them back.
    private var wantedMemory: [BackupPlan.Ring]?
    private var wanted: [BackupPlan.Ring]? {
        get {
            if let w = wantedMemory { return w }
            guard let d = UserDefaults.standard.data(forKey: Self.wantedKey), let w = try? JSONDecoder().decode([BackupPlan.Ring].self, from: d) else { return nil }
            return w.filter { $0.at > Date().addingTimeInterval(-3600) }
        }
        set { wantedMemory = newValue; UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: Self.wantedKey) }
    }
    // A ring of the plan is due about now: the open app asks the Chumby for it at once (ChumbyModel.watchRing).
    var due: Bool { let now = Date(); return wanted?.contains { now >= $0.at && now < $0.at.addingTimeInterval(20) } ?? false }
    // What iOS refused in this pass, and why nothing was done when nothing was.
    private var passes = 0
    // A pass that couldn't plan anything (the Chumby not read since launch): iOS's list is still told true, a few seconds on, when no
    // pass has come to set the lost one again. "Next: ..." would stand otherwise, for as long as the Chumby is out of reach.
    private func tellSoon() {
        let p = passes
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if let self, self.passes == p { self.setNext(settled: true) }
        }
    }
    private var failures: [String] = [], refused: [Date] = [], lostWord = ""
    private var lastTold = ("", Date.distantPast)
    private var tail: Task<Void, Never>?

    // One thing at a time, in the order asked, so two quick calls never schedule the same ring twice.
    private func queue(_ work: @escaping @MainActor () async -> Void) {
        let before = tail
        tail = Task { await before?.value; await work() }
    }

    // After every successful read of the Chumby's list: the rings coming up (BackupPlan.rings), and how the newest rings
    // ended there (a Stop or Snooze on the Chumby reaches the backup with any read, not only by the Mac's quiet push).
    func sync(rings: [BackupPlan.Ring], escalation: BackupPlan.Escalation = .standard, ends: [RingEnd] = [], length: ((String) -> Int)? = nil) {
        wanted = rings
        if let length { self.length = length }
        if self.escalation != escalation { self.escalation = escalation }
        queue { [self] in
            await apply()
            await take(ends)
            report()
        }
    }
    private var length: (String) -> Int = { _ in 30 }
    // How the newest rings ended, by the Chumby's own notes, the moment the open app has read them (12-29: a Stop on the Chumby
    // itself, or one the Chumby was slow to confirm, waited for the next reading of the whole list, 6 to 60 s, with the
    // iPhone's alarm due inside the minute).
    func ended(_ ends: [RingEnd]) { queue { [self] in await take(ends); report() } }
    private func take(_ ends: [RingEnd]) async {
        guard !ends.isEmpty, enabled || showing, Kit.state == .authorized else { return }
        let r = BackupPlan.afterEnds(entries, ends: ends, now: Date(), delay: delay, length: length)
        if !r.cancel.isEmpty || !r.add.isEmpty { await commit(r, keepOldOnFail: true, ends: true) }
        let e = BackupPlan.afterEnds(early, ends: ends, now: Date(), delay: 0, length: length)
        if !e.cancel.isEmpty || !e.add.isEmpty { await commit(e, keepOldOnFail: true, lane: .early, ends: true) }
        for i in Self.againSlots {
            // his Stop takes them and a snooze moves them; played out keeps them; "replaced" takes them
            let a = BackupPlan.againFromEnds(again(i), ends: ends, now: Date(), length: length)
            if !a.cancel.isEmpty || !a.add.isEmpty { await commit(a, keepOldOnFail: true, lane: .again(i), ends: true) }
        }
        // a snooze read from the Chumby leaves an alarm 90 s after its end, the +90 s one put back if it had given way
        var seen = Set<Int>()
        for ref in entries + againAll where ref.ringAt <= Date() && seen.insert(RingSchedule.minute(ref.ringAt)).inserted {
            if let until = BackupPlan.snoozeUntil(ref, ends: ends) { await earlyBack(ref, until: until) }
        }
        let w = BackupPlan.fromEnds(shownList, ends: ends, now: Date(), delay: 0, length: length)
        if !w.cancel.isEmpty || !w.add.isEmpty { await commit(w, keepOldOnFail: true, lane: .shown, ends: true) }
    }
    // One alarm screen at a time (RingOne). `up`: an alarm of this phone's is sounding now, iOS's full screen with its own
    // Stop and Snooze. `gone`: when one was last taken down by his hand (not by `hold`).
    private(set) var up = false
    private(set) var gone: Date?
    static let upNote = Notification.Name("ChumbyPhoneAlarmUp")
    private var watching = false, holding = false
    private func watch() {
        guard !watching, !ChumbyNotify.shared.staged else { return }
        watching = true
        Task { await Kit.watch { [weak self] ids, listed in guard let self else { return }; let up = RingOne.sounding(ids, taken: self.taken); self.sounds(!up.isEmpty); if up.count > 1 { self.oneUp() }; self.missed(listed) } }
    }
    // iOS's list, as it changes with the app open, lacks one this app holds: set again now, not at the next reading. (Once in
    // five seconds: should iOS refuse, each try changes nothing and the readings try on.)
    private var missedAt = Date.distantPast
    private func missed(_ listed: [UUID]) {
        guard enabled, !BackupPlan.lost(entries + early + againAll, listed: listed, now: Date()).isEmpty, Date().timeIntervalSince(missedAt) > 5 else { return }
        missedAt = Date()
        queue { [self] in await apply() }
    }
    // Two rings' alarms sounding together: the last to begin stays (BackupPlan.oneUp).
    private func oneUp() { queue { [self] in await leaveOne(); report() } }
    private func leaveOne() async {
        guard let r = BackupPlan.oneUp(lanes, sounding: RingOne.sounding(Kit.alerting, taken: taken)) else { return }
        for (i, x) in r.enumerated() where !x.cancel.isEmpty { await commit(x, lane: Self.laneAt(i)) }
    }
    // Those this app has taken away since it started (an id used again leaves it): iOS's late word of one is no alarm.
    private var taken = Set<UUID>()
    private var soundsNow: Bool { !RingOne.sounding(Kit.alerting, taken: taken).isEmpty }
    private func sounds(_ now: Bool) {
        guard now != up else { return }
        up = now
        RingTrace.note(now ? "iPhone alarm up" : holding ? "iPhone alarm put off, the page has the ring" : "iPhone alarm gone")
        if now {
            // It has the ring: "Alarm ringing" is no second screen beside it.
            gone = nil
            Task { await ChumbyRingCard.clearNotice() }
        } else if !holding { gone = Date() }
        NotificationCenter.default.post(name: Self.upNote, object: nil)
        // (the Mac sends no "Ringing again" while one sounds, and begins again once none does)
        queue { [self] in report() }
    }
    // The ringing page is in his hand: this ring's alarms are kept a minute ahead, a sounding one with them (RingOne.held).
    // Asked again at every reading while that is so; the last one set rings by itself when the asking stops.
    func hold() {
        queue { [self] in
            guard enabled, Kit.state == .authorized, onScreen else { return }
            let quiet = shownList.filter { $0.fireAt <= Date() && $0.ringAt <= Date() }
            let r = RingOne.held(lanes, now: Date())
            guard r != nil || !quiet.isEmpty else { return }
            holding = true
            if let r { await ahead(r, "held") }
            if !quiet.isEmpty { await commit(BackupPlan.Result(entries: shownList.filter { e in !quiet.contains { $0.id == e.id } }, cancel: quiet, add: []), lane: .shown) }
            sounds(soundsNow)
            holding = false
            report()
        }
    }
    // The lane that keeps one goes first: the new alarm is set before any other is taken away, and should iOS refuse it
    // nothing is.
    private func ahead(_ r: [BackupPlan.Result], _ word: String) async {
        guard let k = r.firstIndex(where: { !$0.add.isEmpty }) else { return }
        let refused = failures.count
        await commit(r[k], keepOldOnFail: true, lane: Self.laneAt(k))
        guard failures.count == refused else { return }
        if let to = r[k].add.first?.fireAt { RingTrace.note("iPhone alarm \(word) to " + RingTrace.time(to)) }
        for (i, x) in r.enumerated() where i != k && !x.cancel.isEmpty { await commit(x, lane: Self.laneAt(i)) }
    }
    // A Stop or Snooze pressed outside the app's page, on its way to the Chumby (RingOne.pressed).
    // `alarm`: the one his Stop was on, which iOS has taken down whatever its list says for a moment yet.
    // `stop`: it is a Stop, and one of the ring's alarms stays (RingOne.stopPressed).
    func pressed(_ alarm: String? = nil, stop: Bool) {
        queue { [self] in
            if let id = alarm.flatMap(UUID.init) { taken.insert(id) }
            guard enabled, Kit.state == .authorized else { return }
            if stop { await stopLeavesOne(alarm); return }
            if let r = RingOne.pressed(lanes, sounding: RingOne.sounding(Kit.alerting, taken: taken), alarm: alarm, now: Date()) {
                await ahead(r, "waits for the press,")
                sounds(soundsNow)
            }
        }
    }
    // The one that stays is set before any goes, when it has to be set again; should iOS refuse it, it is left as it was.
    @discardableResult private func stopLeavesOne(_ alarm: String?) async -> Int {
        guard let r = RingOne.stopPressed(lanes, alarm: alarm, now: Date()) else { return 0 }
        let order = r.indices.sorted { !r[$0].add.isEmpty && r[$1].add.isEmpty }
        for i in order { await commit(r[i], keepOldOnFail: true, lane: Self.laneAt(i), ends: true) }
        sounds(soundsNow)
        let n = r.map(\.cancel.count).reduce(0, +), stays = lanes.flatMap { $0 }.first { $0.last == true && $0.fireAt > Date() }
        RingTrace.note("Stop: \(n) iPhone alarms ended, " + (stays.map { "one stays, \(RingTrace.time($0.fireAt))" } ?? "none stays"))
        return n
    }
    // What became of his Stop, when it isn't over (RingDesk): the one that stays says so.
    func stopCame(_ out: RingOutcome) {
        guard let title = RingOne.title(out) else { return }
        queue { [self] in
            guard enabled, Kit.state == .authorized, let r = RingOne.reworded(lanes, title: title, now: Date()), let e = r.result.add.first else { return }
            await commit(r.result, keepOldOnFail: true, lane: Self.laneAt(r.lane))
            let said = lanes.flatMap { $0 }.contains { $0.title == title && $0.fireAt == e.fireAt }
            RingTrace.note("iPhone alarm \(RingTrace.time(e.fireAt)) " + (said ? "says “\(title)”" : "keeps its words, iOS refused the new one"))
            report()
        }
    }
    // The loud lanes in the order they come, as laneAt names them.
    private var lanes: [[BackupPlan.Entry]] { [early, entries] + Self.againSlots.map { again($0) } }
    private static func laneAt(_ i: Int) -> Lane { i == 0 ? .early : i == 1 ? .main : .again(i - 2) }
    // From the state just read: everything sync needs.
    func sync(state s: ChumbyState) {
        let lengths = Dictionary(s.alarms.map { ($0.name, Int($0.duration) ?? 30) }, uniquingKeysWith: { a, _ in a })
        sync(rings: BackupPlan.rings(in: s, now: Date()), escalation: BackupPlan.Escalation(s.escalate), ends: s.ends,
             length: { n in lengths[n].map { $0 > 0 ? $0 : 30 } ?? 30 })
    }
    // From the Mac's push alone (BackupPlan.pushed): the rings kept, with its own in place of those it speaks for. Answers
    // the whole list, for the phone's own notices (RingPlanner).
    func sync(pushed p: BackupPlan.Pushed) -> [BackupPlan.Ring] {
        let rings = BackupPlan.merged(kept: wanted ?? [], p)
        sync(rings: rings, escalation: p.escalation)
        return rings
    }
    // The setting changed: start or stop at once, from the rings last read.
    func settingsChanged() { queue { [self] in await apply() } }
    // Every wake of the app (launch, foreground, background refresh, the Mac's push at the ring): arm again from the rings
    // last read, and tell the Mac what is armed.
    func rearm() { watch(); queue { [self] in await apply() } }

    // The ring in progress was stopped, or ended (name: the alarm's, when known).
    func handled(name: String? = nil) { queue { [self] in _ = await stopAll(BackupPlan.stopped(lanes + [shownList], now: Date(), name: name)) } }
    // Every lane at once, the ring's own alarm last; answers what went.
    private func stopAll(_ r: [BackupPlan.Result]) async -> [BackupPlan.Entry] {
        for (i, x) in r.enumerated() { await commit(x, lane: i == r.count - 1 ? .shown : Self.laneAt(i), ends: true) }
        if let last = r.dropLast().flatMap(\.cancel).map(\.fireAt).max(), last > Date() { RingTrace.note("iPhone alarms cancelled") }
        report()
        return Array(r.dropLast().flatMap(\.cancel))
    }
    // The ring in progress was snoozed until `until`. The new time is set before the old one goes, and should iOS refuse it
    // the old one stays: a backup at the first ring's time beats none during a snooze.
    func snoozed(name: String? = nil, until: Date) { queue { [self] in _ = await snoozeAll(name: name, until: until) } }
    private func snoozeAll(name: String?, until: Date) async -> BackupPlan.Entry? {
        let l = lanes, ref = ringRef(name), now = Date()
        let r = BackupPlan.snoozedLanes(l, now: now, name: name, until: until, delays: l.indices.map { $0 == 1 ? delay : 0 })
        for (i, x) in r.enumerated() where !x.add.isEmpty || !x.cancel.isEmpty { await commit(x, keepOldOnFail: true, lane: Self.laneAt(i), ends: true) }
        await earlyBack(ref, until: until)
        await commit(BackupPlan.snoozed(shownList, now: now, name: name, until: until, delay: 0), lane: .shown)
        if let to = (r[0].add + r[1].add).map(\.fireAt).min() { RingTrace.note("iPhone alarm moved past the snooze, " + RingTrace.time(to)) }
        report()
        return r[1].add.first
    }

    // Gate 12-22: after any Snooze, an alarm 90 s past the snooze's end for that ring. `ref`: any alarm kept for the ring.
    private func earlyBack(_ ref: BackupPlan.Entry?, until: Date) async {
        guard let ref else { return }
        let r = BackupPlan.earlyBack(early, ring: ref, until: until, now: Date())
        if !r.add.isEmpty { await commit(r, lane: .early) }
    }
    private func ringRef(_ name: String?) -> BackupPlan.Entry? { BackupPlan.current(lanes.flatMap { $0 }, now: Date(), name: name) }
    // A Stop pressed here that the Chumby didn't confirm (it failed, or hasn't said): one of the ring's alarms stays, in case it
    // still rings. That was seen to at the press (`pressed`); here again only if it was not.
    func stopAgainNow(name: String?) async -> String {
        let said = Said()
        queue { [self] in
            // (never one that came, or was put off, since the press: only what no press has seen to)
            if !lanes.joined().contains(where: { $0.last == true && BackupPlan.alive($0, Date()) }) { await stopLeavesOne(nil) }
            report()
            let left = lanes.flatMap { $0 }.filter { $0.ringAt <= Date() && $0.fireAt > Date() }
            said.words = left.isEmpty ? "none left" : "\(left.count) left, " + Self.clock(left.map(\.fireAt).min()!)
        }
        await done()
        return said.words
    }
    // The Mac saw these planned rings leave the Chumby's list (skipped or switched off there): their alarms go now, every
    // lane, until a newer reading has them again (sync sets the rings afresh).
    func dropRings(_ seconds: [Double]) async {
        guard !seconds.isEmpty else { return }
        queue { [self] in
            if let w = wanted { wanted = BackupPlan.dropping(w, drop: seconds) }
            await apply()
        }
        await settle()
    }

    // For a press made outside the app's page: the same, waited for, and said in words for the Mac's log ("ring: phone").
    // (each press's own words: two at once each said the last one's, 12-31)
    private final class Said { var words = "" }
    func stopNow(name: String?) async -> String {
        let said = Said()
        queue { [self] in
            let gone = await stopAll(BackupPlan.stopped(lanes + [shownList], now: Date(), name: name)).sorted { $0.fireAt < $1.fireAt }
            // the next one that would have come; one that had begun is said only when nothing else was left
            said.words = (gone.first { $0.fireAt > Date() } ?? gone.last).map { "backup " + Self.clock($0.fireAt) + " cancelled, \(gone.count) in all" } ?? "no backup live"
        }
        await done()
        return said.words
    }
    func snoozeNow(name: String?, until: Date) async -> String {
        let said = Said()
        queue { [self] in
            if let n = await snoozeAll(name: name, until: until) { said.words = entries.contains(where: { $0.ringAt == n.ringAt && $0.fireAt == n.fireAt }) ? "backup moved to " + Self.clock(n.fireAt) : "backup move refused, kept" }
            else { said.words = BackupPlan.current(entries, now: Date(), name: name).map { "backup at " + Self.clock($0.fireAt) } ?? "no backup live" }
        }
        await done()
        return said.words
    }
    // A Stop the Chumby hadn't confirmed when the press gave up waiting: should the Mac report the ring over within
    // 3 minutes, that was his Stop, and the backup goes then.
    private static let stopSentKey = "backupStopSent"
    func stopUnconfirmed(name: String?) {
        UserDefaults.standard.set(["at": Date().timeIntervalSince1970, "name": name ?? ""], forKey: Self.stopSentKey)
    }
    // the name pressed on ("" when unknown), or nil with no unconfirmed Stop in the last 3 minutes
    private func takeStopSent() -> String? {
        guard let d = UserDefaults.standard.dictionary(forKey: Self.stopSentKey), let at = d["at"] as? Double else { return nil }
        UserDefaults.standard.removeObject(forKey: Self.stopSentKey)
        guard Date().timeIntervalSince1970 - at < 180 else { return nil }
        return d["name"] as? String ?? ""
    }
    private static func clock(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

    // What the bridge's quiet push said (see BackupPlan.signal).
    func push(_ userInfo: [AnyHashable: Any]) {
        switch BackupPlan.signal(userInfo, now: Date()) {
        // A ring that's gone is not a ring he dealt with: 11-19 it died after a few beeps. A plain "over" keeps the backup,
        // unless a Stop pressed here in the last 3 minutes, which the Chumby hadn't confirmed in time, was his.
        // The ring's own alarm, which shows the ring, ends with it either way (12-11).
        case .over(let at)?:
            if let n = takeStopSent() { handled(name: n.isEmpty ? nil : n) }
            // the ring-again alarms keep going (lead's ruling 12-22): a ring over with no Stop is one he slept through
            queue { [self] in await commit(BackupPlan.ringOver(shownList, now: Date(), at: at), lane: .shown, ends: true); report() }
        // stopped on the Chumby itself: the Mac read the hook's "stop" row for this ring (Richard, 11-19: yes, cancel it)
        case .stopped(let name, let at)?:
            queue { [self] in _ = await stopAll(BackupPlan.stoppedThere(lanes + [shownList], now: Date(), at: at, name: name)) }
        case .snoozed(let name, let until)?: snoozed(name: name, until: until)
        case nil: break
        }
    }

    // A reading of the Chumby at `asOf` says nothing rings: the ring's own alarm, if one is still up, goes (the Mac's word of
    // the end didn't reach this phone).
    // 12-23: never while the backup birdsong plays, and only once the Chumby has been quiet long enough (BackupPlan.quiet;
    // `rang`: when this phone last saw it ringing).
    // When a quiet reading will next have one to end (BackupPlan.quietNext): the app looks again then.
    func quietNext(asOf: Date, rang: Date?) -> Date? { BackupPlan.quietNext(shownList, now: Date(), asOf: asOf, rang: rang) }
    func quiet(asOf: Date, birdsong: Bool = false, rang: Date? = nil) {
        queue { [self] in
            let r = BackupPlan.quiet(shownList, now: Date(), asOf: asOf, birdsong: birdsong, rang: rang)
            guard !r.cancel.isEmpty else { return }
            await commit(r, lane: .shown, ends: true)
            report()
        }
    }

    // His Snooze on the ring's own alarm found nothing to snooze, or didn't get through: the alarm showing goes (he has seen
    // it); the backups stay. After a Snooze that landed this finds nothing sounding (it has moved on to the snooze's end).
    func endShownSounding() async {
        queue { [self] in
            let gone = shownList.filter { $0.fireAt <= Date() && $0.ringAt <= Date() }
            guard !gone.isEmpty else { return }
            await commit(BackupPlan.Result(entries: shownList.filter { e in !gone.contains { $0.id == e.id } }, cancel: gone, add: []), lane: .shown)
            report()
        }
        await done()
    }

    // His Stop or Snooze on the ring's own alarm didn't land: it comes back up in 3 s, keys and all (gate, 12-11).
    private var putBack = false
    func reshow() async {
        queue { [self] in
            putBack = false
            let r = BackupPlan.reshown(shownList, backups: entries + early + againAll, now: Date(), name: nil)
            guard !r.add.isEmpty else { return }
            await commit(r, lane: .shown)
            putBack = shownList.contains { e in r.add.contains { $0.id == e.id } }
            report()
        }
        await done()
        // Put back once only (or iOS refused it): the one showing ends, so a second press that doesn't land never leaves
        // a silent alarm up (the backups and the card stay).
        if !putBack { await endShownSounding() }
    }

    // His Snooze on a loud backup that the Chumby didn't take: the phone's own alarm snoozes (BackupPlan.snoozedHere).
    // True when one was sounding and moved.
    private var movedHere = false
    func snoozeHere(minutes: Int) async -> Bool {
        queue { [self] in
            movedHere = false
            let now = Date(), until = now.addingTimeInterval(Double(minutes) * 60), sounding = Kit.alerting
            // gate 12-22: the sounding alarm to the snooze's end, and every other alarm of that ring still to come past it,
            // each by its own lead (one left where it was could ring inside the snooze)
            let rings = BackupPlan.soundingRings(entries + early + againAll, sounding: sounding, now: now)
            guard !rings.isEmpty else { return }
            let m = BackupPlan.snoozedHereLane(entries, sounding: sounding, rings: rings, now: now, until: until, delay: delay)
            let e = BackupPlan.snoozedHereLane(early, sounding: sounding, rings: rings, now: now, until: until, delay: 0)
            let a = Self.againSlots.map { BackupPlan.snoozedHereLane(again($0), sounding: sounding, rings: rings, now: now, until: until, delay: 0) }
            guard !m.add.isEmpty || !e.add.isEmpty || a.contains(where: { !$0.add.isEmpty }) else { return }
            movedHere = true
            if !m.add.isEmpty { await commit(m, keepOldOnFail: true) }
            if !e.add.isEmpty { await commit(e, keepOldOnFail: true, lane: .early) }
            for (i, x) in zip(Self.againSlots, a) where !x.add.isEmpty { await commit(x, keepOldOnFail: true, lane: .again(i)) }
            await earlyBack(BackupPlan.current(entries + early + againAll, now: Date(), name: nil), until: until)
            report()
        }
        await done()
        return movedHere
    }

    // CI (-pose phonealarm): the ring's own alarm, for the build. It is scheduled for real (AlarmKit says "denied" in the
    // simulator, which has no alarms, and the note says so); then its two keys' intents are run as iOS runs them, Snooze
    // at ~45 s and Stop ~12 s later, against the stand-in Chumby that is ringing, and the lane is noted after each.
    func ciShow() async {
        guard ChumbyModel.pose == "phonealarm" else { return }
        var notes: [String] = []
        func note(_ s: String) {
            notes.append(s)
            if let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first { try? (notes.joined(separator: "\n") + "\n").write(to: dir.appendingPathComponent("phonealarm.txt"), atomically: true, encoding: .utf8) }
        }
        func lane() -> String { shownList.map { "ring \(Self.clock($0.ringAt)) shows \($0.fireAt.formatted(date: .omitted, time: .standard))" }.joined(separator: ", ") }
        let auth = Kit.state == .notDetermined ? await Kit.request() : Kit.state
        let now = Date(), e = BackupPlan.Entry(id: BackupPlan.stableID(ringAt: now, gen: 0, shown: true), ringAt: now, name: "Calendar: CR Shift: Screener", fireAt: now.addingTimeInterval(1), again: 3)
        do { try await Kit.scheduleShown(e); note("AlarmKit: scheduled") } catch { note("AlarmKit (\(auth.rawValue)): \(error.localizedDescription)") }
        shownList = [e]
        note("armed: " + lane())
        do { let r = try await chumbyTry { try await $0.raw("ring") }; note("reach: a=ring \(String(data: r.data, encoding: .utf8) ?? "?")") } catch { note("reach: a=ring failed: \(error)") }
        // past the launch's own burst of readings: the stand-in times out what is asked in the first ~40 s after launch
        // (CI 4cfd498, de1c793), so the keys are pressed once it answers again, and that is noted first
        try? await Task.sleep(nanoseconds: 45_000_000_000)
        do { let r = try await chumbyTry { try await $0.raw("ring") }; note("reach at 45 s: a=ring \(String(data: r.data, encoding: .utf8) ?? "?")") } catch { note("reach at 45 s: a=ring failed: \(error.localizedDescription)") }
        do { _ = try await ChumbyPhoneAlarmSnoozeIntent().perform() } catch { note("Snooze threw: \(error)") }
        note("after Snooze (\(String(describing: ChumbyRingActions.lastOut)), \(await RingDesk.shared.lastHow), routes \(chumbyRoutes(nil).map(\.absoluteString))): " + (shownList.isEmpty ? "none" : lane()))
        try? await Task.sleep(nanoseconds: 12_000_000_000)
        do { _ = try await ChumbyPhoneAlarmStopIntent().perform() } catch { note("Stop threw: \(error)") }
        note("after Stop (\(String(describing: ChumbyRingActions.lastOut)), \(await RingDesk.shared.lastHow)): " + (shownList.isEmpty ? "none" : lane()))
    }

    // Alarms' one-line fix (PhoneAlertsRow): iOS's prompt for alarms, then the backups are planned again.
    func ask() async {
        if Kit.state == .notDetermined { _ = await Kit.request() }
        refreshStatus()
        settingsChanged()
    }

    func refreshStatus() {
        setNext()
        guard enabled || showing else { status = .off; return }
        switch Kit.state {
        case .authorized: status = .on
        case .denied: status = .denied
        case .notDetermined: status = .notAsked
        }
    }

    // 12-13: whatever AlarmManager lists that the phone doesn't plan goes (BackupPlan.unplanned), read from AlarmManager's
    // own list, so a full-screen alarm left by an older build or a lost save can't outlive a launch, a background refresh
    // or the Mac's quiet push. Answers how many it couldn't take away (for the report).
    @discardableResult private func sweep() -> Int {
        guard Kit.state == .authorized, let listed = Kit.listed else { return 0 }
        let gone = unplanned(listed)
        for id in gone { takeAway(id) }
        if !gone.isEmpty, let after = Kit.listed { return unplanned(after).count }
        return 0
    }
    private func unplanned(_ listed: [UUID]) -> [UUID] {
        let planned = Set(entries.map(\.id) + early.map(\.id) + againAll.map(\.id) + (showing ? shownList.map(\.id) : []))
        return BackupPlan.unplanned(listed: listed, alerting: Kit.alerting, planned: planned, handled: Self.handledRings, now: Date())
    }

    private func apply() async {
        failures = []; refused = []; passes += 1
        guard !ChumbyNotify.shared.staged else { return }
        // Full-screen alarm off: the ring's own lane empties, one sounding too (commit, BackupPlan.shownOff), then anything
        // AlarmManager lists that isn't planned goes, before anything else can return early.
        if !showing, !shownList.isEmpty { await commit(BackupPlan.Result(entries: [], cancel: shownList, add: []), lane: .shown) }
        sweep()
        guard enabled else {
            await commit(BackupPlan.Result(entries: [], cancel: entries, add: []), keepSounding: true)
            await commit(BackupPlan.Result(entries: [], cancel: early, add: []), lane: .early, keepSounding: true)
            for i in Self.againSlots { await commit(BackupPlan.Result(entries: [], cancel: again(i), add: []), lane: .again(i), keepSounding: true) }
            refreshStatus(); setNext(settled: true)
            if showing { await applyShown() }
            report(note: "switched off in settings")
            return
        }
        guard let all = wanted else { refreshStatus(); tellSoon(); report(note: "no rings read yet (the Chumby hasn't been read since launch)"); return }
        let done = Self.handledRings
        let wanted = all.filter { !done.contains($0.at.timeIntervalSince1970) }
        var auth = Kit.state
        // Asked the first time there is something to back up; a "no" is left alone (the setting says so).
        // only with him in the app: a prompt asked from a background refresh could hang the queue
        if auth == .notDetermined, !wanted.isEmpty, Self.inFront { auth = await Kit.request() }
        refreshStatus()
        guard auth == .authorized else { setNext(settled: true); report(note: "alarms not allowed: \(auth.rawValue)"); return }
        let listed = Kit.listed, gone = BackupPlan.lost(entries + early + againAll, listed: listed, now: Date()).count
        await commit(BackupPlan.reconcile(kept: entries, wanted: wanted, delay: delay, now: Date(), listed: listed), keepSounding: true)
        await commit(BackupPlan.reconcile(kept: early, wanted: BackupPlan.earlyRings(wanted), delay: 0, now: Date(), listed: listed), lane: .early, keepSounding: true)
        for i in Self.againSlots {
            await commit(BackupPlan.reconcile(kept: again(i), wanted: Self.againOn ? BackupPlan.againRings(wanted, slot: i, now: Date()) : [], delay: 0, now: Date(), listed: listed), lane: .again(i), keepSounding: true)
        }
        if showing { await reconcileShown(wanted) }
        // A backup sounding (the app is woken as it goes off): the quiet alarm for that ring goes, one alarm up at a time.
        await commit(BackupPlan.yielding(shownList, to: entries + early + againAll, now: Date()), lane: .shown)
        // Gate 12-13 (both loud backups were up together from 3:30 to 4:00): once the second backup sounds, the first
        // (+90 s) one for that ring goes, so one alarm is up, with the same keys. 12-18: and each ring-again alarm takes
        // the place of the one sounding before it (a fresh sound and buzz, never two alarms up).
        await commit(BackupPlan.yielding(early, to: entries + againAll, now: Date()), lane: .early)
        await commit(BackupPlan.yielding(entries, to: againAll, now: Date()))
        for i in Self.againSlots {
            let later = Self.againSlots.filter { $0 > i }.flatMap { again($0) }
            if !later.isEmpty { await commit(BackupPlan.yielding(again(i), to: later, now: Date()), lane: .again(i)) }
        }
        await leaveOne()
        // (said once iOS has taken them: it said "set again" every 6 s while iOS refused each time, 12-30)
        let word = gone == 0 ? "" : failures.isEmpty ? "iOS no longer had \(gone) of the iPhone's alarms: set again" : "iOS no longer had \(gone) of the iPhone's alarms, and refused \(failures.count)"
        if !word.isEmpty, word != lostWord || failures.isEmpty { RingTrace.note(word) }
        lostWord = word
        sounds(soundsNow)
        // And once more with this pass's own alarms set: anything the lists don't plan goes (BackupPlan.unplanned).
        sweep()
        setNext(settled: true)
        report(note: wanted.isEmpty ? "no rings coming up" : nil)
    }
    // The ring's own alarms alone (the backup switched off).
    private func applyShown() async {
        guard let all = wanted else { return }
        let done = Self.handledRings
        let wanted = all.filter { !done.contains($0.at.timeIntervalSince1970) }
        var auth = Kit.state
        if auth == .notDetermined, !wanted.isEmpty, Self.inFront { auth = await Kit.request() }
        guard auth == .authorized else { return }
        await reconcileShown(wanted)
    }
    // At the phone's second for each ring, by the Chumby's clock (RingSchedule.lateBy), as its "Alarm ringing" is.
    private func reconcileShown(_ wanted: [BackupPlan.Ring]) async {
        let late = RingSchedule.lateBy(skew: ChumbyClock.skew)
        await commit(BackupPlan.reconcile(kept: shownList, wanted: BackupPlan.shownRings(wanted, late: late), delay: 0, now: Date(), listed: Kit.listed), lane: .shown, keepSounding: true)
    }

    // Tell the Mac what AlarmKit holds and what it refused (push.js "backup-report"), at the end of every pass. A pass with
    // nothing new is not repeated within 5 minutes.
    // 12-29: told beside the queue, never in it. With the Mac out of reach a report takes 15 s to give up, and the next change
    // waited behind it: an alarm could sound over the page, or after a Stop the Chumby had confirmed. The latest is what is
    // told; one still on its way is followed by it. iOS is asked for the moment it takes, should the app be put away.
    private var telling: Task<Void, Never>?, toTell: (key: String, rep: [String: Any])?
    private func report(note: String? = nil) {
        let live = Kit.listed
        let rep = BackupPlan.report(primary: entries, early: early, again: againAll, shown: shownList, live: live, auth: enabled ? Kit.state.rawValue : "off",
                                    failures: failures, enabled: enabled, sounding: Kit.alerting, unplanned: live.map { unplanned($0).count } ?? 0,
                                    showing: showing, note: note, now: Date())
        toTell = (((rep["summary"] as? String) ?? "") + "|" + String(describing: (rep["armed"] as? [[String: Any]])?.map { "\($0["fire"] ?? 0)\($0["live"] ?? "")" } ?? []) + "|\(rep["sounding"] ?? 0)", rep)
        guard telling == nil else { return }
        telling = Task {
            #if canImport(UIKit)
            var time = UIBackgroundTaskIdentifier.invalid
            func over() { if time != .invalid { UIApplication.shared.endBackgroundTask(time); time = .invalid } }
            time = UIApplication.shared.beginBackgroundTask(withName: "alarms told") { over() }
            defer { over() }
            #endif
            while let (key, rep) = toTell {
                toTell = nil
                guard key != lastTold.0 || Date().timeIntervalSince(lastTold.1) > 300 else { continue }
                if await ChumbyNotify.shared.tellMac(rep) { lastTold = (key, Date()) }
            }
            telling = nil
        }
    }

    // New alarms first; an old one is cancelled only once whatever replaces it (same ring) is set, so a refusal from iOS
    // leaves the old one standing rather than no backup at all.
    private static let handledKey = "backupHandledRings"
    private static func markHandled(_ rings: [Date]) {
        guard !rings.isEmpty else { return }
        let now = Date().timeIntervalSince1970
        var h = (UserDefaults.standard.array(forKey: handledKey) as? [Double] ?? []).filter { $0 > now - 86400 }
        h.append(contentsOf: rings.map(\.timeIntervalSince1970))
        UserDefaults.standard.set(h, forKey: handledKey)
    }
    private static var handledRings: Set<Double> { Set(UserDefaults.standard.array(forKey: handledKey) as? [Double] ?? []) }
    private enum Lane: Equatable { case main, early, shown, again(Int) }
    // `keepSounding`: a plan (not a Stop or Snooze) never cancels an alarm iOS says is sounding; it stays in the list.
    private func commit(_ r00: BackupPlan.Result, keepOldOnFail: Bool = false, lane: Lane = .main, ends: Bool = false, keepSounding k0: Bool = false) async {
        // 12-13: the ring's own full-screen alarm is never armed or put back with the setting off, from any door (a plan, a
        // Snooze moving it, a Stop that didn't land, a Snooze read from the Chumby), and one sounding goes.
        let off = lane == .shown && !showing
        let r0 = off ? BackupPlan.shownOff(r00) : r00, keepSounding = k0 && !off
        // stable ids (the ring's minute and a number), so the notification extension can cancel one with the app closed
        let r = BackupPlan.rekeyed(r0, inUse: Set(entries.map(\.id) + early.map(\.id) + againAll.map(\.id) + shownList.map(\.id)).union(Kit.ids), shown: lane == .shown)
        var kept = r.entries
        var failed: [BackupPlan.Entry] = []
        for e in r.add {
            taken.remove(e.id); owed.remove(e.id)
            do { if lane == .shown { try await Kit.scheduleShown(e) } else { try await Kit.schedule(e) } } catch {
                // 12-08: this used to be swallowed, and a backup that never armed was found only after he overslept
                kept.removeAll { $0.id == e.id }; failed.append(e)
                if lane == .main || lane == .early { refused.append(e.fireAt) }
                let tag: String
                switch lane { case .early: tag = "2nd "; case .shown: tag = "ring "; case .again: tag = "again "; case .main: tag = "" }
                failures.append(tag + Self.clock(e.fireAt) + ": " + error.localizedDescription)
            }
        }
        var cancel = r.cancel
        if keepSounding, !cancel.isEmpty {
            let sounding = Kit.alerting
            kept.append(contentsOf: cancel.filter { sounding.contains($0.id) })
            cancel.removeAll { sounding.contains($0.id) }
        }
        for f in failed {
            let old = cancel.filter { $0.ringAt == f.ringAt && $0.name == f.name }
            cancel.removeAll { o in old.contains { $0.id == o.id } }
            kept.append(contentsOf: old)
        }
        // a ring he stopped must not be armed again by a later wake from the rings kept
        // (with the ring's own alarm off, only what the press itself ended: never the later rings that lane emptied of)
        // (nor one that only moved: its ring goes on)
        if ends { Self.markHandled((off ? r00.cancel : cancel).map(\.ringAt).filter { at in !r00.add.contains { $0.ringAt == at } }) }
        // The list is saved before anything is taken away: ended in between, the app would not know the new one as its own.
        switch lane { case .early: early = kept; case .shown: shownList = kept; case .main: entries = kept; case .again(let i): setAgain(i, kept) }
        for e in cancel { takeAway(e.id) }
        setNext()
    }
    // One iOS won't take away is not gone (12-31: it was counted as gone, "iPhone alarm gone" beside one still sounding). It
    // counts for as long as it sounds, and is asked for again.
    private var owed = Set<UUID>(), asking: Task<Void, Never>?
    private func takeAway(_ id: UUID) {
        guard !Kit.cancel(id) else { taken.insert(id); owed.remove(id); return }
        if owed.insert(id).inserted { RingTrace.note("iOS kept an alarm called off, asked again") }
        guard asking == nil else { return }
        asking = Task {
            for wait in [1.0, 2, 4, 8, 15] where !owed.isEmpty {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                queue { [self] in for id in Array(owed) { takeAway(id) }; sounds(soundsNow) }
                await done()
            }
            asking = nil
        }
    }
    private static var inFront: Bool {
        #if canImport(UIKit)
        return UIApplication.shared.applicationState == .active
        #else
        return false
        #endif
    }
    // On the screen. An app that is not "active" is not in front of him, with one exception: the iPhone's own alarm lying
    // over it, open. (Locked, or behind another app, nothing is ever held.)
    private var onScreen: Bool {
        #if canImport(UIKit)
        let s = UIApplication.shared.applicationState
        return s == .active || (s == .inactive && up)
        #else
        return false
        #endif
    }
    // Waits for the alarms queued; `settle`, for the Mac to be told of them too (a background refresh must finish before iOS
    // suspends the app).
    private func done() async { await tail?.value }
    func settle() async { await done(); await telling?.value }
}

// Which alarm screen had a ring on this phone, by the second (12-29): the page up or gone, the iPhone's alarm up, put off or
// gone. Kept in Caches for the build's films, and told to the Mac's log ("ring: phone screens ..."), so a real ring can be
// read afterwards.
@MainActor enum RingTrace {
    private static var untold: [String] = [], telling = false
    static func time(_ d: Date) -> String { d.formatted(.verbatim("\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)", locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: .current)) }
    static func note(_ what: String) {
        guard !ChumbyNotify.shared.staged else { return }
        let line = time(Date()) + " " + what
        untold.append(line)
        if let u = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("ring-trace.txt") {
            let kept = ((try? String(contentsOf: u, encoding: .utf8)) ?? "").split(separator: "\n").suffix(199).map(String.init)
            try? ((kept + [line]).joined(separator: "\n") + "\n").write(to: u, atomically: true, encoding: .utf8)
        }
        guard !telling else { return }
        telling = true
        Task {
            // (a few at a time, and never in the way of a press)
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            while !untold.isEmpty {
                var said = untold.removeFirst()
                while let n = untold.first, said.count + n.count < 170 { said += ", " + n; untold.removeFirst() }
                await ChumbyRingCard.diag(["from": "screens", "press": "of the ring", "outcome": said, "ms": 0])
            }
            telling = false
        }
    }
}

// Tinker's "iPhone backup alarm": a switch and how long to wait, in Notifications' style.
struct BackupAlarmSettings: View {
    @ObservedObject private var backup = ChumbyBackupAlarm.shared
    @AppStorage(ChumbyBackupAlarm.onKey) private var enabled = true
    @AppStorage(ChumbyBackupAlarm.delayKey) private var delay = BackupPlan.defaultDelay
    @AppStorage(ChumbyBackupAlarm.showKey) private var showing = false
    init() { ChumbyBackupAlarm.migrateDelay(); ChumbyBackupAlarm.migrateShow() }
    var denied: Bool { (enabled || showing) && backup.status == .denied }
    // Plainly, in the order it happens (gate 12-13: his Chumby gets louder at 90 seconds, its beep is only a last resort
    // when the music is silent; the iPhone rings at 90 seconds, then again at the time chosen here).
    // 12-22: with the ring-again alarms on (as they are unless set off), the note names them too.
    var order: String {
        ChumbyBackupAlarm.againOn
            ? "If it isn’t stopped, the Chumby gets louder and the iPhone rings at 90\u{00A0}seconds, then at the time set here, and again 15, 25, 35, 45 and 60\u{00A0}min in."
            : "If it isn’t stopped, the Chumby gets louder and the iPhone rings at 90\u{00A0}seconds, then again at the time set here."
    }
    // The second ring, said as minutes from the ring's start (the Chumby's escalation lead plus the delay, as BackupPlan
    // times it for a music alarm): "5 min in".
    func secondRing(_ d: Int) -> String { "\(backup.escalation.first / 60 + d)\u{00A0}min in" }
    // The switch's own line: the next one, or that it isn't there.
    var said: String {
        guard backup.status == .on, enabled else { return "Rings full screen, through Silent." }
        if let m = backup.missing { return "Not set for " + Self.when(m) + ". Turn this off and on." }
        return backup.next.map { "Next: " + Self.when($0) } ?? "Rings full screen, through Silent."
    }
    // "7:05 AM" today, "Sat 7:05 AM" on another day
    static func when(_ d: Date) -> String {
        let t = d.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDateInToday(d) ? t : d.formatted(.dateTime.weekday(.abbreviated)) + " " + t
    }
    var body: some View {
        Group {
            // 12-11: the ring itself, as iOS's own alarm, with the Chumby's Stop and Snooze (BackupPlan.shownRings).
            // Off by default since 12-12: the ring is the card and its notification, as before 12-11.
            Toggle(isOn: $showing) { TwoLine("Silent alarm while it rings", "Shows the ring as a silent iPhone alarm, even in Focus. The Chumby is the sound.") }
                .padding(.trailing, 2)
                .onChange(of: showing) { _, _ in ChumbyBackupAlarm.shared.settingsChanged() }
                .task { ChumbyBackupAlarm.shared.refreshStatus() }
                #if canImport(UIKit)
                // back from Settings having allowed it: the link goes at once
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in ChumbyBackupAlarm.shared.refreshStatus() }
                #endif
            Toggle(isOn: $enabled) { TwoLine("Backup alarm", said, short: enabled && backup.missing != nil ? "Not set. Turn this off and on." : nil) }
                .padding(.trailing, 2)
                .onChange(of: enabled) { _, _ in ChumbyBackupAlarm.shared.settingsChanged() }
            if enabled {
                MenuRow(title: "Rings again", note: order, selection: $delay) {
                    ForEach(BackupPlan.delays, id: \.self) { Text(secondRing($0)).tag($0) }
                }
                .onChange(of: delay) { _, _ in ChumbyBackupAlarm.shared.settingsChanged() }
            }
            #if canImport(UIKit)
            if denied, let u = URL(string: UIApplication.openSettingsURLString) {
                Link("Allow alarms in Settings", destination: u)
            }
            #endif
        }
    }
}

// The ring's own alarm's keys (12-11): Stop and Snooze on iOS's alarm, on the Lock Screen and in the Dynamic Island, are the
// Chumby's own, through the same desk as the card's keys, run in the app behind the Lock Screen, never asking to unlock.
// iOS ends the alarm itself on Stop; a Snooze that lands moves it to the snooze's end (ChumbyBackupAlarm.snoozeNow).
struct ChumbyPhoneAlarmStopIntent: ChumbyRingKey {
    static var title: LocalizedStringResource = "Stop the Chumby alarm"
    static var description = IntentDescription("Stops the alarm ringing on the Chumby.")
    static var isDiscoverable = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    static var supportedModes: IntentModes { .background }
    // Which alarm it is on (RingOne.pressed); empty on one set before 12-30.
    @Parameter(title: "Alarm") var alarm: String?
    init() {}
    init(alarm: UUID) { self.alarm = alarm.uuidString }
    func perform() async throws -> some IntentResult {
        let ring = alarm.flatMap(UUID.init).flatMap { BackupPlan.decode($0) }.map { Double($0.minute) * 60 }
        await ChumbyRingActions.stop(from: "alarm", alarm: alarm ?? "", rang: ring)
        switch ChumbyRingActions.lastOut {
        // the Chumby still rings, or may: the alarm back up, so Stop is there again (gate, 12-11)
        case .failed?, .unconfirmed?: await ChumbyBackupAlarm.shared.reshow()
        default: await ChumbyBackupAlarm.shared.endShownSounding()
        }
        return .result()
    }
}
struct ChumbyPhoneAlarmSnoozeIntent: ChumbyRingKey {
    static var title: LocalizedStringResource = "Snooze the Chumby alarm"
    static var description = IntentDescription("Snoozes the alarm ringing on the Chumby.")
    static var isDiscoverable = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    static var supportedModes: IntentModes { .background }
    func perform() async throws -> some IntentResult {
        // 12-29: the phone's own alarm is snoozed at the press, not when the Chumby has answered: iOS leaves it sounding after
        // this key until the app ends it, so it went on for the 1 to 6 s the Chumby takes. Confirmed, it moves on to the
        // Chumby's own time (backupAfter); not confirmed, it stays where this put it (gate, 12-11).
        async let here = ChumbyBackupAlarm.shared.snoozeHere(minutes: ChumbyRingCard.snooze ?? 9)
        await ChumbyRingActions.snooze(from: "alarm")
        let out = ChumbyRingActions.lastOut, moved = await here
        if case .confirmed? = out {} else if moved {
            await ChumbyBackupAlarm.shared.endShownSounding()
            return .result()
        }
        switch out {
        case .failed?, .unconfirmed?: await ChumbyBackupAlarm.shared.reshow()
        // landed: it has moved to the snooze's end; nothing ringing: the one showing goes
        default: await ChumbyBackupAlarm.shared.endShownSounding()
        }
        return .result()
    }
}
