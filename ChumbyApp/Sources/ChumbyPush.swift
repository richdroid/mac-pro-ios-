import SwiftUI
import UserNotifications
import Network
#if canImport(UIKit)
import UIKit
#endif
#if os(iOS)
import ActivityKit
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

    var enabled: Bool { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }
    // The build's simulator shots launch with -address or a pose: no prompt over them, and no Mac to tell.
    var staged: Bool {
        let args = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        return args["address"] != nil || args["pose"] != nil
    }

    // 12-18: the ring's own sound, bundled (25 s of bright mallet notes, loud on the phone's speaker, under iOS's 30 s cap
    // for a notification sound). Every note to the Mac names it, so the Mac asks for it only from a build that has it (an
    // older one would get iOS's default in its place anyway).
    static let ringSound = "ChumbyRing.caf"
    // The ringing alarm's notification: Snooze and Stop on it, pressed without unlocking or opening the app.
    static let ringCategory = "CHUMBY_RING", ringStop = "RING_STOP", ringSnooze = "RING_SNOOZE"
    func install() {
        center.delegate = self
        let snooze = UNNotificationAction(identifier: Self.ringSnooze, title: "Snooze", options: [], icon: UNNotificationActionIcon(systemImageName: "water.waves"))
        let stop = UNNotificationAction(identifier: Self.ringStop, title: "Stop", options: [], icon: UNNotificationActionIcon(systemImageName: "stop.fill"))
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.ringCategory, actions: [snooze, stop], intentIdentifiers: [], options: [])])
        guard !staged else { return }
        // A press from the Lock Screen with no way to the Chumby, and no card up to say so on (12-25): said here, at once.
        NotificationCenter.default.addObserver(forName: RingDesk.cannotNote, object: nil, queue: .main) { n in
            let stop = n.object as? String != RingDesk.Kind.snooze.rawValue
            Task { @MainActor in await ChumbyNotify.shared.cannotReach(stop: stop) }
        }
        NotificationCenter.default.addObserver(forName: RingDesk.wentOnNote, object: nil, queue: .main) { _ in Task { @MainActor in await ChumbyNotify.shared.wentOn() } }
        if enabled, !UserDefaults.standard.bool(forKey: Self.askedKey) { Task { await ask() } }
        Task { await reportSettings() }
    }
    // To the Mac's log, once a day and whenever it changes: what this phone lets a ringing alarm do (12-18: he felt nothing
    // for 45 min of a ring while every push went out 200 ok, and the log couldn't say whether sound, the card or the
    // backups were off). "show previews" stays first, as the line the Mac has logged since 11-30. "When Unlocked", iOS's
    // default, puts the notification's Stop and Snooze behind Face ID before any code here runs; the card's keys never are.
    private static let settingsToldKey = "notifySettingsTold"
    func reportSettings() async {
        let day = Date().formatted(.iso8601.year().month().day())
        let words = await AlertGaps.describe()
        let stamp = day + "|" + words
        guard UserDefaults.standard.string(forKey: Self.settingsToldKey) != stamp else { return }
        await ChumbyRingCard.diag(["from": "settings", "press": "show previews", "outcome": words, "ms": 0])
        UserDefaults.standard.set(stamp, forKey: Self.settingsToldKey)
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
        let on = enabled
        // Owed until the Mac has it (RingPost). `ends`: this build puts a ring's notices and card away itself when it is
        // told the ring is over, so the Mac wakes it for that (push.js, `ends`).
        Task { @MainActor in RingPost.shared.owe("alert", ["token": token, "off": !on, "sound": Self.ringSound, "ends": 1]) }
    }
    // One note to the Mac's notification desk (the alert token above, and the ringing card's tokens): true if it took it.
    @discardableResult func tellMac(_ fields: [String: Any], within: TimeInterval = 15) async -> Bool {
        guard !staged, let bundle = Bundle.main.bundleIdentifier,
              let mac = Bundle.main.object(forInfoDictionaryKey: "MacAddress") as? String,
              let base = URL(string: mac), let host = base.host,
              let url = URL(string: mac.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/api/push/token") else { return false }
        var r = URLRequest(url: url); r.httpMethod = "POST"; r.timeoutInterval = within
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
        // A ring's notice still sounds and buzzes with the app open (12-19: "did not vibrate phone with notif"); the open app
        // shows the ring itself, so no banner over it. Everything else stays as it was.
        let c = n.request.content
        // His own press that didn't reach the Chumby is answered over the open app too.
        // (the silent one is for another app's screen: opened in that moment, the app says it itself)
        if c.userInfo[Self.cannotKey] != nil { done(c.sound == nil ? [] : [.banner, .list, .sound]); return }
        if c.interruptionLevel == .timeSensitive, c.sound != nil {
            // 12-25: with the ringing page up, the sound alone: nothing is left behind in Notification Center by a ring he is
            // looking at. And nothing at all in the seconds after a Stop the Chumby has confirmed: it was sent before that.
            // (the word that a coming ring has no backup is no ring's sound: it is shown as ever)
            let ring = n.request.identifier == "chumby-backup" ? nil : RingTidy.notice(id: n.request.identifier, info: c.userInfo, ringID: ChumbyRingActions.noticeID)
            if ring != nil, let t = RingDesk.confirmed(RingDesk.stoppedKey), Date().timeIntervalSince(t) < 10 { done([]); return }
            DispatchQueue.main.async { done(ring != nil && Self.ringPageUp ? [.sound] : [.sound, .list]) }
            return
        }
        // A new pin (12-20: "alert me when an article is pinned like a notif on the phone"): shown with the app open too,
        // and the list asked for at once.
        if Self.isPin(c.userInfo, id: n.request.identifier) {
            Task { await PinStore.shared.pinArrived() }
            done([.banner, .list]); return
        }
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
            // (iOS is answered within 25 s; a press with no way through is tried for as long as the phone lets the app run)
            case Self.ringStop, Self.ringSnooze:
                let stop = response.actionIdentifier == Self.ringStop
                Task {
                    let t = await Self.keepAwake()
                    let work = Task { await self.ringAnswered(stop ? ChumbyRingActions.stop(from: "notification") : ChumbyRingActions.snooze(from: "notification"), stop: stop) }
                    _ = await chumbyWithin(25) { await work.value }
                    done()
                    await work.value
                    await Self.letSleep(t)
                }
            case UNNotificationDismissActionIdentifier: done()
            default:
                // Kept until the page's host is there to take it: a tap that launched the app arrives before any view listens.
                let hint = RingLink.state(info["ring"])
                DispatchQueue.main.async { self.ringTap = RingTap(hint: hint); NotificationCenter.default.post(name: Self.openedRing, object: nil) }
                done()
            }
            return
        }
        // A pin's notification opens its article, over Tinker.
        if Self.isPin(info, id: response.notification.request.identifier) {
            let pin = info["pin"] as? String ?? String(id.dropFirst(Self.pinPrefix.count))
            UserDefaults.standard.set(4, forKey: "tab")
            DispatchQueue.main.async { PinStore.shared.opening = pin; NotificationCenter.default.post(name: Self.openedPin, object: pin) }
            done(); return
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
    // The ringing page is on screen (ChumbyModel.ringScreen).
    @MainActor static var ringPageUp = false
    static let opened = Notification.Name("chumbyOpenedNotification")
    static let openedPin = Notification.Name("chumbyOpenedPin")
    // The Mac's pin notice (chumby-pins.js): alert id "chumby-pin-<id>", with `pin: <id>`.
    static let pinPrefix = "chumby-pin-"
    nonisolated static func isPin(_ info: [AnyHashable: Any], id: String) -> Bool {
        info["pin"] is String || (info["alert"] as? String)?.hasPrefix(pinPrefix) == true || id.hasPrefix(pinPrefix)
    }
    static let openedRing = Notification.Name("chumbyOpenedRing")
    struct RingTap { var hint: ChumbyRingAttributes.ContentState? }
    private var ringTap: RingTap?
    func takeRingTap() -> RingTap? { defer { ringTap = nil }; return ringTap }
    // Snooze pressed on the notification, and the Chumby didn't take it: said in its place, with the same two keys to try
    // again, since nothing else on a locked phone would say so and the alarm is still going. (A Stop: wentOn, from every door.)
    func ringAnswered(_ why: String?, stop: Bool) async {
        // (no way to the Chumby: said the moment it was known, on the card or by cannotReach, and not again minutes later)
        guard !stop, let why, why != RingSend.cantSnooze else { return }
        await say("The alarm didn’t snooze", why)
    }
    // A Stop the Chumby answered, and it rings on, with another app on the screen (RingOne.notice). A tap opens the ringing page.
    @MainActor func wentOn() async {
        #if canImport(UIKit)
        let app = UIApplication.shared
        guard let n = RingOne.notice(.failed(""), front: app.applicationState != .background, locked: !app.isProtectedDataAvailable, card: ChumbyRingCard.name != nil) else { return }
        await say(n.title, n.body, silent: true)
        RingTrace.note("notice: \(n.title)")
        #endif
    }
    // Pressed with no way to the Chumby: said at once with the keys still there, only where no card or open app says it.
    @MainActor func cannotReach(stop: Bool) async {
        #if canImport(UIKit)
        // (the app on the screen says it itself: ChumbyModel.ringCannotReach)
        guard UIApplication.shared.applicationState == .background, ChumbyRingCard.name == nil else { return }
        #endif
        await sayCannot(stop: stop)
    }
    static let cannotKey = "cannot"
    func sayCannot(stop: Bool) async {
        await say("Can’t reach the Chumby", stop ? "Stop it there. This iPhone keeps trying for a few minutes." : "Snooze it there. This iPhone keeps trying for a minute.")
    }
    private func say(_ title: String, _ body: String, silent: Bool = false) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = silent ? nil : .default
        content.interruptionLevel = .timeSensitive
        content.categoryIdentifier = Self.ringCategory
        content.userInfo = ["alert": ChumbyRingActions.noticeID, Self.cannotKey: true]
        try? await center.add(UNNotificationRequest(identifier: ChumbyRingActions.noticeID, content: content, trigger: nil))
    }
}

// MARK: - What this phone owes the Mac (12-25)
// Its address for notifications, the one that starts a card, and each card's own (RingOutbox, ChumbyAPI.swift). Each was
// sent once, and all three could be lost while the phone had no way to the Mac: with no card address the
// Mac could neither change nor end the card. Now each is owed until the Mac has said it has it. It is tried again after a
// second, two, three and so on, and at once when the way may be back: the app coming forward, any push waking it, the
// network changing. While something is owed the phone is asked to let the app run on behind the Lock Screen (iOS gives
// about half a minute).
@MainActor final class RingPost {
    static let shared = RingPost()
    private var box = RingOutbox()
    private var notes: [String: (fields: [String: Any], then: (@MainActor () async -> Void)?)] = [:]
    private var going = Set<String>()
    private var timer: Task<Void, Never>?
    private let path = NWPathMonitor()
    private var watching = false
    #if canImport(UIKit)
    private var awake = UIBackgroundTaskIdentifier.invalid
    #endif
    // `then`: done once the Mac has it.
    func owe(_ key: String, _ fields: [String: Any], then: (@MainActor () async -> Void)? = nil) {
        guard !ChumbyNotify.shared.staged else { return }
        watch()
        guard box.owe(key, Self.stamp(fields), now: Date()) else { return }
        notes[key] = (fields, then)
        pump()
    }
    func drop(_ key: String) { box.drop(key); notes[key] = nil; pump() }
    func kick() { guard box.next != nil else { return }; box.kick(now: Date()); pump() }
    // All that was owed has gone, or `seconds` have (a push's wake waits for this before the app is suspended again).
    func settle(_ seconds: TimeInterval) async {
        let end = Date().addingTimeInterval(seconds)
        while box.next != nil, Date() < end { try? await Task.sleep(nanoseconds: 200_000_000) }
    }
    static func stamp(_ f: [String: Any]) -> String { f.keys.sorted().map { "\($0)=\(f[$0] ?? "")" }.joined(separator: "&") }
    private func watch() {
        guard !watching else { return }
        watching = true
        path.pathUpdateHandler = { p in guard p.status == .satisfied else { return }; Task { @MainActor in RingPost.shared.kick() } }
        path.start(queue: DispatchQueue(label: "chumby.post"))
    }
    private func pump() {
        timer?.cancel(); timer = nil
        for key in box.due(Date()) where !going.contains(key) {
            guard let note = notes[key] else { box.drop(key); continue }
            going.insert(key)
            let stamp = Self.stamp(note.fields)
            Task {
                let took = await ChumbyNotify.shared.tellMac(note.fields, within: 5)
                going.remove(key)
                box.sent(key, stamp, took: took, now: Date())
                if took { await note.then?() }
                pump()
            }
        }
        stayAwake(box.next != nil)
        // (one on its way sets the timer itself when it is answered)
        guard let next = box.next, going.isEmpty else { return }
        timer = Task {
            try? await Task.sleep(nanoseconds: UInt64(max(0.05, next.timeIntervalSinceNow) * 1_000_000_000))
            if !Task.isCancelled { pump() }
        }
    }
    private func stayAwake(_ on: Bool) {
        #if canImport(UIKit)
        if on, awake == .invalid {
            awake = UIApplication.shared.beginBackgroundTask(withName: "Chumby card address") { MainActor.assumeIsolated { RingPost.shared.stayAwake(false) } }
        } else if !on, awake != .invalid {
            UIApplication.shared.endBackgroundTask(awake); awake = .invalid
        }
        #endif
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
    // From the Mac's push, when the Chumby itself can't be read from here (BackupPlan.pushed): the notices for the rings in
    // it. No card: iOS lets the app ask for one only while it is open, and the Mac starts that at the ring.
    static func sync(rings r: [BackupPlan.Ring], readAt t: Double) {
        guard !ChumbyNotify.shared.staged else { return }
        rings = r
        readAt = t
        replan()
    }
    static func settle() async { await tail?.value }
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
        // gate 12-22: the ring's phone alarms (every lane, the ring-again ones too) go with its notice and card
        await ChumbyBackupAlarm.shared.dropRings(seconds)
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
        let c = UNUserNotificationCenter.current()
        // Not in a ring's first seconds, while what was planned for it is still to come up.
        // (Its own second as it was planned, not as it would be planned now: a better reading of the Chumby's clock since
        // then had the card taken away in the seconds before it came up; 12-25, the replay.)
        let pending = await c.pendingNotificationRequests().compactMap { r in RingSchedule.at(r.identifier).map { (at: $0, fire: (r.trigger as? UNCalendarNotificationTrigger).flatMap { Calendar.current.date(from: $0.dateComponents) }) } }
        let waiting = pending.map(\.at) + [RingLink.waitingAt].compactMap { $0 }
        let lateBy = pending.compactMap { p in p.fire.map { $0.timeIntervalSince(p.at) } }.reduce(RingSchedule.lateBy(skew: ChumbyClock.skew), max)
        if let until = RingSchedule.beginning(waiting, lateBy: lateBy, now: Date()) {
            try? await Task.sleep(nanoseconds: UInt64(max(0, until.timeIntervalSinceNow) * 1_000_000_000))
        }
        let now = Date()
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
            if await ChumbyNotify.shared.tellMac(RingSchedule.note(plan, cardID: cardID), within: 8) { told = note; toldAt = now }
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
        Group {
            // What it sends, said in the row (it was the footer, under a one-row capsule: designer, 11-11).
            Toggle(isOn: $enabled) { TwoLine("Notify this iPhone", "When an alarm rings, was missed or may not ring.") }
                .padding(.trailing, 2)
                .onChange(of: enabled) { _, on in
                    if on { Task { denied = !(await ChumbyNotify.shared.ask()) } }
                    ChumbyNotify.shared.share()
                    RingPlanner.replan()
                }
                .task { denied = await ChumbyNotify.shared.isDenied() }
            #if canImport(UIKit)
            if askSettings, let u = URL(string: UIApplication.openSettingsURLString) {
                Link("Allow notifications in Settings", destination: u)
            }
            #endif
        }
    }
}

// MARK: - What this iPhone lets a ring do (12-18)
// Richard, 12-18: "on my phone … it should vibrate". He felt nothing for 45 min while the Mac's pushes all went out, so
// Alarms says, in one plain line with its fix, the first thing on this phone that keeps a ringing alarm from reaching him:
// notifications not allowed, their sound or alerts off, Time Sensitive off (a Focus would then hide the ring), Live
// Activities off (no card with Stop and Snooze), the backup alarm not allowed, or the card's frequent updates off.
// Nothing shows when all is well, and nothing he chose in this app (Tinker's switch, the backup off) is called a fault.
enum AlertGap: Hashable {
    case notAsked, denied, alertsOff, soundOff, timeSensitiveOff, cardsOff, alarmsNotAsked, alarmsDenied, frequentOff
    var words: String {
        switch self {
        case .notAsked: return "Ringing alarms can’t reach this iPhone yet"
        case .denied: return "Notifications are off for Chumby"
        case .alertsOff: return "Chumby’s alerts are hidden on this iPhone"
        case .soundOff: return "Chumby’s notifications have no sound"
        case .timeSensitiveOff: return "Time Sensitive is off, so Focus hides a ringing alarm"
        case .cardsOff: return "Live Activities are off, so no ringing card"
        case .alarmsNotAsked: return "The backup alarm isn’t allowed yet"
        case .alarmsDenied: return "Alarms are off for Chumby, so no backup alarm"
        case .frequentOff: return "Frequent updates are off for the ringing card"
        }
    }
    // A prompt iOS can show here, or a trip to Settings.
    var asks: Bool { self == .notAsked || self == .alarmsNotAsked }
}
@MainActor final class AlertGaps: ObservableObject {
    static let shared = AlertGaps()
    @Published private(set) var gap: AlertGap?
    private var watching = false
    func refresh() {
        #if canImport(UIKit)
        if !watching {
            watching = true
            NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in Task { @MainActor in AlertGaps.shared.refresh() } }
        }
        #endif
        // CI draws the line by name (-alertGap timeSensitiveOff); a staged run never reads this phone's settings (12-19 gate:
        // the line had never been drawn in any posture).
        guard !ChumbyNotify.shared.staged else {
            let all: [String: AlertGap] = ["notAsked": .notAsked, "denied": .denied, "alertsOff": .alertsOff, "soundOff": .soundOff,
                "timeSensitiveOff": .timeSensitiveOff, "cardsOff": .cardsOff, "alarmsNotAsked": .alarmsNotAsked,
                "alarmsDenied": .alarmsDenied, "frequentOff": .frequentOff]
            gap = UserDefaults.standard.string(forKey: "alertGap").flatMap { all[$0] }
            return
        }
        Task {
            let g = await Self.find()
            if g != gap { withAnimation(.snappy) { gap = g } }
            // a change he made in Settings reaches the Mac's log the same day (the stamp keeps it to one line per change)
            await ChumbyNotify.shared.reportSettings()
        }
    }
    static func find() async -> AlertGap? {
        // The backup alarm's permission read fresh, not as last kept: after Settings and back, the line must follow (12-19 gate).
        ChumbyBackupAlarm.shared.refreshStatus()
        let s = await UNUserNotificationCenter.current().notificationSettings()
        let notify = ChumbyNotify.shared.enabled
        if notify {
            switch s.authorizationStatus {
            case .notDetermined: return .notAsked
            case .denied: return .denied
            default: break
            }
            if s.alertSetting == .disabled && s.lockScreenSetting == .disabled { return .alertsOff }
            if s.soundSetting == .disabled { return .soundOff }
            if s.timeSensitiveSetting == .disabled { return .timeSensitiveOff }
        }
        #if os(iOS)
        if notify, !ActivityAuthorizationInfo().areActivitiesEnabled { return .cardsOff }
        #endif
        switch ChumbyBackupAlarm.shared.status {
        case .notAsked: return .alarmsNotAsked
        case .denied: return .alarmsDenied
        default: break
        }
        #if os(iOS)
        if notify, !ActivityAuthorizationInfo().frequentPushesEnabled { return .frequentOff }
        #endif
        return nil
    }
    // For the Mac's log, every setting that matters, plainly (fits its 120 characters).
    static func describe() async -> String {
        ChumbyBackupAlarm.shared.refreshStatus()
        let s = await UNUserNotificationCenter.current().notificationSettings()
        func on(_ v: UNNotificationSetting) -> String { v == .enabled ? "on" : v == .disabled ? "off" : "unset" }
        let previews: String
        switch s.showPreviewsSetting { case .always: previews = "always"; case .whenAuthenticated: previews = "when unlocked"; case .never: previews = "never"; @unknown default: previews = "unknown" }
        let auth: String
        switch s.authorizationStatus { case .authorized: auth = "allowed"; case .denied: auth = "denied"; case .notDetermined: auth = "not asked"; case .provisional: auth = "provisional"; default: auth = "other" }
        var parts = [previews, "time sensitive \(on(s.timeSensitiveSetting))", "sound \(on(s.soundSetting))", "lock screen \(on(s.lockScreenSetting))", "banners \(on(s.alertSetting))"]
        if auth != "allowed" { parts.insert(auth, at: 0) }
        #if os(iOS)
        let a = ActivityAuthorizationInfo()
        parts += ["cards \(a.areActivitiesEnabled ? "on" : "off")", "frequent \(a.frequentPushesEnabled ? "on" : "off")"]
        #endif
        let alarms: String
        switch ChumbyBackupAlarm.shared.status { case .on: alarms = "on"; case .off: alarms = "switched off"; case .denied: alarms = "denied"; case .notAsked: alarms = "not asked" }
        parts.append("alarms \(alarms)")
        return parts.joined(separator: ", ")
    }
    func fix(_ g: AlertGap) async {
        switch g {
        case .notAsked: _ = await ChumbyNotify.shared.ask(); ChumbyNotify.shared.share(); RingPlanner.replan()
        case .alarmsNotAsked: await ChumbyBackupAlarm.shared.ask()
        default:
            #if canImport(UIKit)
            // Notification switches open on Chumby's own Notifications page; Live Activities and Alarms sit on its main page.
            let notifs: Set<AlertGap> = [.denied, .alertsOff, .soundOff, .timeSensitiveOff]
            if let u = URL(string: notifs.contains(g) ? UIApplication.openNotificationSettingsURLString : UIApplication.openSettingsURLString) { _ = await UIApplication.shared.open(u) }
            #endif
        }
        refresh()
    }
}
// One line on Alarms, at the top under the Chumby's own reach line, in the same chip: an amber dot, what's off, and the
// one key that puts it right ("Allow" where iOS can ask here, "Turn On" where Settings must). Gone once it's right.
struct PhoneAlertsRow: View {
    @ObservedObject private var gaps = AlertGaps.shared
    var body: some View {
        if let g = gaps.gap {
            HStack(spacing: 10) {
                Circle().fill(ChumbyPalette.away).frame(width: 8, height: 8)
                Text(g.words).font(.custom("Trebuchet MS", size: 15).weight(.bold)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Button(g.asks ? "Allow" : "Turn On") { Task { await gaps.fix(g) } }
                    .font(.custom("Trebuchet MS", size: 15).weight(.bold))
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(ChumbyPalette.ring)
            }
            .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 7)
            .glass(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 2, leading: 6, bottom: 6, trailing: 6))
            .transition(.opacity)
        }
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
        // 12-25: a push got here, so the Mac may be reachable again: whatever it is still owed goes now (RingPost), first of
        // all the address of a card already up.
        RingLink.reconcile()
        RingPost.shared.kick()
        // the Mac sees a ring coming that this phone has no plan or no backup for (push.js planWake)
        if let plan = userInfo["plan"] {
            _ = await chumbyWithin(24) { await Self.makePlan(plan) }
            if userInfo["ring"] == nil && userInfo["ringPlan"] == nil && userInfo["calendar"] == nil { return .newData }
        }
        // A new pin (content-available): the list and its card fetched now, so they're there when he opens the app.
        if ChumbyNotify.isPin(userInfo, id: "") {
            _ = await chumbyWithin(20) { await PinStore.shared.pinArrived() }
            if userInfo["ring"] == nil && userInfo["ringPlan"] == nil && userInfo["calendar"] == nil { return .newData }
        }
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
        // an alarm moved, deleted or skipped: the notice about its old time goes (RingTidy.gone)
        if userInfo["notice"] != nil {
            let ids = RingTidy.gone(userInfo["notice"], from: await ChumbyRingCard.delivered().map { ($0.request.identifier, $0.request.content.userInfo, $0.date) })
            if !ids.isEmpty { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids) }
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
        ChumbyBackupAlarm.shared.push(RingTidy.truth(userInfo))
        // (the card first, at once: iOS may end this wake at any time)
        async let shown: Void = RingLink.fromMac(userInfo["ring"])
        await ChumbyBackupAlarm.shared.settle()
        await shown
        await RingPost.shared.settle(6)
        return .newData
    }
    // 12-25: a phone last open while the Chumby was off the network had no plan for the next
    // ring, and made none until it was opened again. The Mac's push now has it make one, behind the Lock Screen: its
    // notices at the ring's second and its backup alarms. From the Chumby's own list when it answers from here, else from
    // the rings in the push itself. (The card needs the app open; the Mac starts that one by push.)
    static func makePlan(_ any: Any) async {
        if let s = await RingWays.shared.state() {
            ChumbyBackupAlarm.shared.sync(state: s)
            RingPlanner.sync(state: s)
        } else if let p = BackupPlan.pushed(any) {
            RingPlanner.sync(rings: ChumbyBackupAlarm.shared.sync(pushed: p), readAt: p.at)
        }
        await ChumbyBackupAlarm.shared.settle()
        await RingPlanner.settle()
    }
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        ChumbyNotify.shared.got(deviceToken.map { String(format: "%02x", $0) }.joined())
    }
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {}
}
#endif
