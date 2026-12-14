import SwiftUI
import UserNotifications
#if canImport(UIKit)
import UIKit
#endif

// Real notifications for the Chumby (Richard, 2026-11-10: "those should come through notif center now like fr same with
// chumby alarms and the like"). The Mac watches the Chumby, reading only, and sends them through Apple's push service:
// - an alarm that was missed (the Chumby was frozen or off);
// - the Chumby gone offline with an alarm due later today, and again at the alarm's own minute if it's still gone;
// - quietly, that it's back with the alarm set.
// One is made here on the phone: a calendar alarm the background update couldn't put on the Chumby.
// A second one made here: a skip or an undo of his that the Chumby never confirmed, found out after he'd left the app.
// And, from 2026-11-14, an alarm that is ringing (Richard: "i should be able to turn an alarm off from my phone like could u
// have a notif go off that the alarm is ringing with details"): Time Sensitive, with Snooze and Stop that work from the
// Lock Screen, beside the ring's own card there (ChumbyRing.swift). A snooze takes it away; ringing again brings it back.
// Never sent, by ruling: an alarm that rang late (he was there), skips and naps (his own doing), and no badges.
final class ChumbyNotify: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ChumbyNotify()
    static let enabledKey = "chumbyNotifications"
    // noAlarmID is the Mac's: a work event coming with no alarm before it, which the calendar update here then sets.
    static let unsetID = "chumby-unset", offlineID = "chumby-offline", noAlarmID = "chumby-noalarm", skipID = "chumby-skip"
    private static let tokenKey = "pushToken", askedKey = "notifyAsked", toldKey = "unsetTold", knownKey = "wakesOnChumby"
    private let center = UNUserNotificationCenter.current()
    private var sent: String?

    var enabled: Bool { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }
    // The build's simulator shots launch with -address or a pose: no prompt over them, and no Mac to tell.
    var staged: Bool {
        let args = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        return args["address"] != nil || args["pose"] != nil
    }

    // The ringing alarm's notification: Snooze and Stop on it, pressed without unlocking or opening the app.
    static let ringCategory = "CHUMBY_RING", ringStop = "RING_STOP", ringSnooze = "RING_SNOOZE"
    func install() {
        center.delegate = self
        let snooze = UNNotificationAction(identifier: Self.ringSnooze, title: "Snooze", options: [], icon: UNNotificationActionIcon(systemImageName: "water.waves"))
        let stop = UNNotificationAction(identifier: Self.ringStop, title: "Stop", options: [], icon: UNNotificationActionIcon(systemImageName: "stop.fill"))
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.ringCategory, actions: [snooze, stop], intentIdentifiers: [], options: [])])
        guard !staged else { return }
        if enabled, !UserDefaults.standard.bool(forKey: Self.askedKey) { Task { await ask() } }
        Task { await reportSettings() }
    }
    // Once a day, to the Mac's log: whether this phone shows the notifications' content (and so their Stop and Snooze)
    // while locked. "When Unlocked", iOS's default, puts both behind Face ID before any code here runs (plan, 11-30);
    // the card's keys never are.
    private static let settingsToldKey = "notifySettingsTold"
    func reportSettings() async {
        let day = Date().formatted(.iso8601.year().month().day())
        guard UserDefaults.standard.string(forKey: Self.settingsToldKey) != day else { return }
        let s = await center.notificationSettings()
        let previews: String
        switch s.showPreviewsSetting { case .always: previews = "always"; case .whenAuthenticated: previews = "when unlocked"; case .never: previews = "never"; @unknown default: previews = "unknown" }
        let ts = s.timeSensitiveSetting == .enabled ? "on" : "off"
        await ChumbyRingCard.diag(["from": "settings", "press": "show previews", "outcome": "\(previews), time sensitive \(ts)", "ms": 0])
        UserDefaults.standard.set(day, forKey: Self.settingsToldKey)
    }
    @discardableResult func ask() async -> Bool {
        UserDefaults.standard.set(true, forKey: Self.askedKey)
        return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }
    func isDenied() async -> Bool { await center.notificationSettings().authorizationStatus == .denied }

    // This iPhone's address for notifications, handed to the Mac over the tailnet, and again whenever the app comes
    // forward, so the Mac always holds the current one. Off in Settings: the Mac is told to forget it.
    func got(_ token: String) { UserDefaults.standard.set(token, forKey: Self.tokenKey); share() }
    func share() {
        guard !staged, let token = UserDefaults.standard.string(forKey: Self.tokenKey), !token.isEmpty else { return }
        let on = enabled, stamp = "\(token)|\(on)"
        guard stamp != sent else { return }
        Task { if await tellMac(["token": token, "off": !on]) { await MainActor.run { self.sent = stamp } } }
    }
    // One note to the Mac's notification desk (the alert token above, and the ringing card's tokens): true if it took it.
    @discardableResult func tellMac(_ fields: [String: Any]) async -> Bool {
        guard !staged, let bundle = Bundle.main.bundleIdentifier,
              let mac = Bundle.main.object(forInfoDictionaryKey: "MacAddress") as? String,
              let base = URL(string: mac), let host = base.host,
              let url = URL(string: mac.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/api/push/token") else { return false }
        var r = URLRequest(url: url); r.httpMethod = "POST"; r.timeoutInterval = 15
        // The Mac turns away requests from other sites, so this says which site it is, as its own app does.
        r.setValue("\(base.scheme ?? "https")://\(host)\(base.port.map { ":\($0)" } ?? "")", forHTTPHeaderField: "Origin")
        r.setValue("1", forHTTPHeaderField: "x-dash")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["app": "chumby", "bundle": bundle].merging(fields) { _, new in new })
        guard let (_, resp) = try? await URLSession.shared.data(for: r) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode == 200
    }

    // Opening Alarms is reading them: nothing stays behind on the Lock Screen.
    func clearDelivered() { center.removeAllDeliveredNotifications() }

    // After the calendar's update in the background. A wake due within a day that the Chumby isn't known to hold, and
    // couldn't be given, is worth saying once; an update that went through takes the note away again.
    @MainActor func afterBackgroundSync() async {
        let cal = CalendarWake.shared
        let now = Date()
        let wanted = cal.rules.enabled ? cal.plan.filter { !$0.skipped && $0.standsAside == nil && $0.wake > now } : []
        func key(_ w: PlannedWake) -> String { CalendarWake.minutes(w.wake) + CalendarWake.alarmName(w) }
        guard let note = cal.note else {
            // It went through: these are on the Chumby now.
            UserDefaults.standard.set(wanted.map(key), forKey: Self.knownKey)
            center.removeDeliveredNotifications(withIdentifiers: [Self.unsetID])
            return
        }
        // Held for a ringing alarm: it tries again by itself, and he's being woken as it is.
        guard enabled, !note.hasPrefix("Holding") else { return }
        let known = Set(UserDefaults.standard.stringArray(forKey: Self.knownKey) ?? [])
        let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("chumby-state")
        let last = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(ChumbyState.self, from: $0) }
        let onChumby = Set((last?.alarms ?? []).filter(\.isOn).map { $0.time + $0.name })
        guard let w = wanted.filter({ $0.wake.timeIntervalSince(now) <= 86400 && !known.contains(key($0)) && !onChumby.contains(key($0)) }).min(by: { $0.wake < $1.wake }) else { return }
        guard UserDefaults.standard.string(forKey: Self.toldKey) != key(w) else { return }
        // The Mac has already said the Chumby is offline: the same trouble, told once.
        guard !(await center.deliveredNotifications()).contains(where: { $0.request.identifier == Self.offlineID }) else { return }
        UserDefaults.standard.set(key(w), forKey: Self.toldKey)
        let content = UNMutableNotificationContent()
        content.title = "\(w.wake.formatted(date: .omitted, time: .shortened)) alarm isn’t set"
        content.body = "\(w.shown) isn’t on the Chumby yet. Open to retry."
        content.sound = .default
        // Tonight's alarm is worth breaking through for; one for tomorrow afternoon can wait its turn.
        content.interruptionLevel = w.wake.timeIntervalSince(now) <= 12 * 3600 ? .timeSensitive : .active
        try? await center.add(UNNotificationRequest(identifier: Self.unsetID, content: content, trigger: nil))
    }

    // A skip or an undo asked for in the app that the Chumby still hadn't confirmed 22 s later (ChumbyModel.settleSkip),
    // by which time the app had been left: at the card it would be said there. The Mac can't see this (a skip set on
    // the Chumby looks the same whether he meant it or it's an undo that failed), so the phone says it. An undo that
    // didn't land is an alarm that may not ring, and breaks through; a skip that didn't land is only an alarm he didn't
    // want. No prompt of its own: it's sent only if notifications were already allowed (install, or Tinker's switch).
    func skipUnconfirmed(undo: Bool, at: Date?) async {
        guard enabled, !staged, await center.notificationSettings().authorizationStatus == .authorized else { return }
        let which = at.map { "Your \($0.formatted(date: .omitted, time: .shortened)) alarm" } ?? "Your alarm"
        let content = UNMutableNotificationContent()
        content.title = undo ? "Skip not undone" : "Skip not confirmed"
        content.body = undo ? "\(which) may not ring. Open Chumby to check." : "\(which) may still ring. Open Chumby to check."
        content.sound = .default
        content.interruptionLevel = undo ? .timeSensitive : .active
        try? await center.add(UNNotificationRequest(identifier: Self.skipID, content: content, trigger: nil))
    }
    // Gone once it's put right: the Chumby agrees, or he skips or undoes again.
    func skipSettled() { center.removeDeliveredNotifications(withIdentifiers: [Self.skipID]) }

    // Every one of them is about an alarm: a tap opens Alarms, and the one about an alarm not set tries again at once.
    // The ringing alarm's is its own case: Snooze and Stop are pressed on the Chumby from here, behind the Lock Screen, and
    // a tap on it opens the ringing page over whichever tab was showing.
    // With the app in front, only the refused-skip notice shows (Control Center pulled over the app, 12-04); every other
    // notice stays as before: not presented while the app is open.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent n: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done(n.request.identifier == "chumby-skip-refused" ? [.banner, .list] : [])
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let id = info["alert"] as? String ?? response.notification.request.identifier
        // The Mac's quiet word that the ring moved on without the phone ("Snoozed until…", "over") is a ring notice too,
        // but a tap on one that says it's over opens Alarms like any other.
        let over = (info["ring"] as? [String: Any])?["over"] != nil
        if id == ChumbyRingActions.noticeID, !(over && response.actionIdentifier == UNNotificationDefaultActionIdentifier) {
            switch response.actionIdentifier {
            // Pressed on a locked phone, the app runs only as long as iOS allows a notification's action; the press asks for
            // the time a Chumby answer can take (up to ~15 s for its confirmation), so it isn't cut off half way.
            case Self.ringStop: Task { let t = await Self.keepAwake(); await self.ringAnswered(ChumbyRingActions.stop(from: "notification"), stop: true); done(); await Self.letSleep(t) }
            case Self.ringSnooze: Task { let t = await Self.keepAwake(); await self.ringAnswered(ChumbyRingActions.snooze(from: "notification"), stop: false); done(); await Self.letSleep(t) }
            case UNNotificationDismissActionIdentifier: done()
            default:
                // Kept until the page's host is there to take it: a tap that launched the app arrives before any view listens.
                let hint = RingLink.state(info["ring"])
                DispatchQueue.main.async { self.ringTap = RingTap(hint: hint); NotificationCenter.default.post(name: Self.openedRing, object: nil) }
                done()
            }
            return
        }
        UserDefaults.standard.set(2, forKey: "tab")
        DispatchQueue.main.async { NotificationCenter.default.post(name: Self.opened, object: id) }
        done()
    }
    #if canImport(UIKit)
    @MainActor static func keepAwake() -> UIBackgroundTaskIdentifier {
        var t = UIBackgroundTaskIdentifier.invalid
        t = UIApplication.shared.beginBackgroundTask(withName: "Chumby ring press") { if t != .invalid { UIApplication.shared.endBackgroundTask(t); t = .invalid } }
        return t
    }
    @MainActor static func letSleep(_ t: UIBackgroundTaskIdentifier) { if t != .invalid { UIApplication.shared.endBackgroundTask(t) } }
    #else
    static func keepAwake() -> Int { 0 }
    static func letSleep(_ t: Int) {}
    #endif
    static let opened = Notification.Name("chumbyOpenedNotification")
    static let openedRing = Notification.Name("chumbyOpenedRing")
    struct RingTap { var hint: ChumbyRingAttributes.ContentState? }
    private var ringTap: RingTap?
    func takeRingTap() -> RingTap? { defer { ringTap = nil }; return ringTap }
    // Stop or Snooze pressed on the notification, and the Chumby didn't take it: said in its place, with the same two
    // keys to try again, since nothing else on a locked phone would say so and the alarm is still going.
    func ringAnswered(_ why: String?, stop: Bool) async {
        guard let why else { return }
        let content = UNMutableNotificationContent()
        content.title = stop ? "The alarm didn’t stop" : "The alarm didn’t snooze"
        content.body = why
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        content.categoryIdentifier = Self.ringCategory
        content.userInfo = ["alert": ChumbyRingActions.noticeID]
        try? await center.add(UNNotificationRequest(identifier: ChumbyRingActions.noticeID, content: content, trigger: nil))
    }
}

// True when `work` finished within `seconds`; false when the time ran out first (the work is left to run on).
func chumbyWithin(_ seconds: Double, _ work: @escaping @Sendable () async -> Void) async -> Bool {
    final class Once: @unchecked Sendable {
        private var done = false; private let lock = NSLock()
        func take() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
    }
    let once = Once()
    return await withCheckedContinuation { (k: CheckedContinuation<Bool, Never>) in
        Task { await work(); if once.take() { k.resume(returning: true) } }
        Task { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)); if once.take() { k.resume(returning: false) } }
    }
}

// MARK: - One to one (Richard, 11-30: "can u get one to one")
// The phone puts each ring's "Alarm ringing" on its own Lock Screen at the Chumby's own second (RingSchedule), and the
// next ring's card with it when it can, planned again after every read of the Chumby's list, so a skip, an edit, a
// deletion or a calendar change takes its notice away. The Mac is told what was planned ("ring-plan"): it sends its own
// for that ring under the same id, which takes the phone's place, starts no second card, and says "Didn't ring" in its
// place should the Chumby not ring after all. The backup order is untouched: this is a notice and a card, never an alarm.
@MainActor enum RingPlanner {
    private static var rings: [BackupPlan.Ring]?
    private static var placed = "", told = "", toldAt = Date.distantPast
    private static var tail: Task<Void, Never>?
    // The Chumby's clock at the reading the rings came from (a=state "now").
    private static var readAt: Double = 0
    static func sync(state s: ChumbyState) {
        guard !ChumbyNotify.shared.staged else { return }
        rings = BackupPlan.rings(in: s, now: Date(), horizon: RingSchedule.window + 3600)
        readAt = s.now ?? 0
        replan()
    }
    // The Mac saw the Chumby's own list drop a planned ring (skipped or switched off on its panel, a calendar change made
    // away from the phone) and woke the app to say so: its notice and card go now, and stay gone until a reading of the
    // Chumby newer than that says it rings after all (an undo). A skipped alarm must never say "Alarm ringing".
    private static let droppedKey = "ringDropped"
    private static var dropped: [String: Double] {
        get { (UserDefaults.standard.dictionary(forKey: droppedKey) as? [String: Double]) ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: droppedKey) }
    }
    static func drop(_ seconds: [Double]) async {
        let now = Date().timeIntervalSince1970
        var d = dropped.filter { (Double($0.key) ?? 0) * 60 > now - 3600 }
        for x in seconds { d[String(RingSchedule.minute(Date(timeIntervalSince1970: x)))] = now }
        dropped = d
        let ids = seconds.map { RingSchedule.id(Date(timeIntervalSince1970: $0)) }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
        await RingLink.endWaiting(at: seconds)
        placed = ""
        await ChumbyRingCard.diag(["from": "plan", "press": "dropped by the Mac", "outcome": "\(ids.count) taken away", "ms": 0])
        replan()
        await tail?.value
    }
    // Again from the rings last read (the switch in Tinker, a Stop or Snooze taken).
    static func replan() {
        guard let rings, !ChumbyNotify.shared.staged else { return }
        let before = tail
        tail = Task { await before?.value; await apply(rings) }
    }
    private static var inFront: Bool {
        #if canImport(UIKit)
        UIApplication.shared.applicationState == .active
        #else
        false
        #endif
    }
    private static func apply(_ rings: [BackupPlan.Ring]) async {
        let c = UNUserNotificationCenter.current(), now = Date()
        let auth = await c.notificationSettings().authorizationStatus
        let on = ChumbyNotify.shared.enabled && (auth == .authorized || auth == .provisional)
        let front = inFront, waitingAt = RingLink.waitingAt
        // Dropped by the Mac, unless the reading these rings came from is newer than its word.
        let gone = dropped, read = readAt
        let live = rings.filter { r in gone[String(RingSchedule.minute(r.at))].map { read > $0 } ?? true }
        // By the Chumby's clock: its rings come up on the phone a second or two after the Chumby starts them, never before.
        var plan = on ? RingSchedule.plan(live, now: now, cards: true, skew: ChumbyClock.skew) : []
        // A card is only asked for with the app in front; away from it, the one already waiting is kept if it's still the
        // next ring's, and the notice stands alone otherwise.
        if let first = plan.first, first.card, !front, waitingAt != first.at { plan[0].card = false }
        let cardID = await RingLink.schedule(plan.first(where: \.card), front: front)
        if cardID == nil, plan.first?.card == true { plan[0].card = false }
        // A ring that comes up as an alarm here (12-11) has that for its alert: its notice waits quietly in Notification Center.
        let shown = Set(plan.filter { ChumbyBackupAlarm.shared.shows($0.at) }.map(\.id))
        let sig = plan.map { "\($0.id)|\($0.name)|\($0.sound)|\($0.card)|\(Int($0.lateBy))|\(shown.contains($0.id))" }.joined(separator: ",")
        if sig != placed {
            let pending = await c.pendingNotificationRequests().map(\.identifier)
            c.removePendingNotificationRequests(withIdentifiers: RingSchedule.stale(pending: pending, plan: plan))
            var ok = true
            for slot in plan {
                do { try await c.add(request(slot, quiet: shown.contains(slot.id))) } catch { ok = false }
            }
            if ok { placed = sig }
        }
        // The Mac, whenever the plan changes, and twice a day besides (a restarted bridge keeps it, but costs nothing).
        let note = sig + "|" + (cardID ?? "")
        if note != told || now.timeIntervalSince(toldAt) > 12 * 3600 {
            if await ChumbyNotify.shared.tellMac(RingSchedule.note(plan, cardID: cardID)) { told = note; toldAt = now }
        }
    }
    private static func request(_ slot: RingSchedule.Slot, quiet: Bool = false) -> UNNotificationRequest {
        let w = RingSchedule.words(slot)
        let content = UNMutableNotificationContent()
        content.title = w.title
        content.body = w.body
        content.threadIdentifier = "chumby"
        // As the Mac's: a tap opens the ringing page, and the ring is known by its second.
        content.userInfo = ["alert": ChumbyRingActions.noticeID, "ring": ["name": BackupPlan.shown(slot.name), "sound": slot.sound, "at": Int(slot.at.timeIntervalSince1970), "planned": true]]
        if slot.card || quiet {
            // The card (or the ring's own alarm) comes up at the same second with the sound and the keys that work locked: this one waits quietly
            // in Notification Center (two alerts for one ring: Richard, 11-22).
            content.interruptionLevel = .passive
        } else {
            content.interruptionLevel = .timeSensitive
            content.sound = .default
            content.categoryIdentifier = ChumbyNotify.ringCategory
        }
        // At the phone's second for the ring (a little after the Chumby's minute), not on the minute itself.
        let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: slot.fire)
        return UNNotificationRequest(identifier: slot.id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false))
    }
}

// Tinker's "Notifications": one switch, as the Mac Pro app has.
struct NotifySettings: View {
    @Environment(\.colorScheme) private var scheme
    @AppStorage(ChumbyNotify.enabledKey) private var enabled = true
    @State private var denied = false
    var askSettings: Bool {
        #if canImport(UIKit)
        denied && enabled
        #else
        false
        #endif
    }
    var body: some View {
        Section {
            // What it sends, said in the row (it was the footer, under a one-row capsule: designer, 11-11).
            Toggle(isOn: $enabled) { TwoLine("Notify this iPhone", "When an alarm rings, was missed or may not ring.") }
                .padding(.trailing, 2)
                .onChange(of: enabled) { _, on in
                    if on { Task { denied = !(await ChumbyNotify.shared.ask()) } }
                    ChumbyNotify.shared.share()
                    RingPlanner.replan()
                }
                .soloCard(on: !askSettings)
            #if canImport(UIKit)
            if askSettings, let u = URL(string: UIApplication.openSettingsURLString) {
                Link("Allow notifications in Settings", destination: u)
            }
            #endif
        } header: { SectionHead(icon: "bell.fill", text: "Notifications") }
        .task { denied = await ChumbyNotify.shared.isDenied() }
    }
}

#if canImport(UIKit)
// Only for the notification token iOS hands to an app delegate.
final class ChumbyPushDelegate: NSObject, UIApplicationDelegate {
    // Asked for at every launch: iOS answers with the current token, which can change after a restore.
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        if !ChumbyNotify.shared.staged { application.registerForRemoteNotifications() }
        // The ringing card's tokens, watched from every launch, the ones iOS makes behind the Lock Screen included.
        RingLink.start()
        ChumbyBackupAlarm.shared.rearm()
        return true
    }
    // The Mac's quiet word that the ring changed (snoozed, ringing again, over): the card and the notification are put
    // right here, for when the card's own push hasn't a token yet.
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        // the Mac's wake at a ring (and any other) arms the backup again from the rings kept
        ChumbyBackupAlarm.shared.rearm()
        // 12-13: the Mac's daily wake, and its wake when a work event in the coming week has no wake-up on the Chumby
        // (push.js calendarWake): the week's calendar wake-ups are planned and sent now, not when he next opens the app.
        // Bounded (gate 12-13): iOS gives a background push about 30 s, and one that overruns is killed and its later
        // pushes rationed, the ring's own wake among them. The update gets 20 s; past that it goes on only as long as
        // iOS lets it, and the next wake or opening finishes it.
        if userInfo["calendar"] != nil, CalendarWake.shared.rules.enabled {
            let job = Task { @MainActor in _ = await CalendarWake.shared.sync() }
            // the backup queue's wait inside the same 20 s (its report to the Mac can take 15 s when the Mac is out of reach)
            _ = await chumbyWithin(20) { await job.value; await ChumbyBackupAlarm.shared.settle() }
            if userInfo["ring"] == nil && userInfo["ringPlan"] == nil { return .newData }
        }
        // a ring the phone planned that the Chumby's own list no longer has (push.js ringPlanCheck)
        if let drop = (userInfo["ringPlan"] as? [String: Any])?["drop"] as? [NSNumber], !drop.isEmpty {
            await RingPlanner.drop(drop.map(\.doubleValue))
            await ChumbyBackupAlarm.shared.settle()
            return .newData
        }
        guard userInfo["ring"] != nil else { await ChumbyBackupAlarm.shared.settle(); return .noData }
        // a snooze moves the phone's backup alarm; an end cancels it only after a Stop pressed here (ChumbyBackupAlarm.push),
        // done before iOS suspends the app again
        ChumbyBackupAlarm.shared.push(userInfo)
        await ChumbyBackupAlarm.shared.settle()
        await RingLink.fromMac(userInfo["ring"])
        return .newData
    }
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        ChumbyNotify.shared.got(deviceToken.map { String(format: "%02x", $0) }.joined())
    }
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {}
}
#endif
