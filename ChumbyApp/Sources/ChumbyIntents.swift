import AppIntents
import Foundation
import WidgetKit
import UserNotifications

// The Mac's cache first; straight to the Chumby at home if Tailscale is off.
func chumbyRoutes(_ override: String?) -> [URL] {
    let o = (override ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let list = [o, UserDefaults.standard.string(forKey: "address") ?? "", Bundle.main.object(forInfoDictionaryKey: "DefaultAddress") as? String ?? "", Bundle.main.object(forInfoDictionaryKey: "ChumbyFallback") as? String ?? ""]
    var seen = Set<String>()
    // Never the Mac's bridge (SavedAddress.isMacBridge): it has no Chumby path, and asking it first cost every press a 404.
    return list.filter { !$0.isEmpty && !SavedAddress.isMacBridge($0) && seen.insert($0).inserted }.compactMap { URL(string: $0) }.filter { $0.host != nil }
}
// The same, for a press from Siri, Shortcuts, Control Center or the Home Screen: a failure in the app's own words ("The
// Chumby isn’t answering."), never the system's for a lost connection (12-23).
func chumbySaid<T>(_ work: (ChumbyAPI) async throws -> T) async throws -> T {
    do { return try await chumbyTry(work) } catch { throw ChumbyError.message(AlarmWriter.explain(error)) }
}
func chumbyTry<T>(_ work: (ChumbyAPI) async throws -> T) async throws -> T {
    var last: Error = ChumbyError.deviceDown
    for base in chumbyRoutes(nil) {
        do { return try await work(ChumbyAPI(base: base)) }
        // The Chumby answered and said no (the safety net, an alarm ringing, a skip it didn't confirm): that's the answer.
        // Trying the other route would do the whole thing a second time.
        catch ChumbyError.refused(let why) { throw ChumbyError.refused(why) }
        catch ChumbyError.waiting(let why) { throw ChumbyError.waiting(why) }
        catch { last = error }
    }
    throw last
}

// The ring's own traffic: a=ring, Stop and Snooze, from every door (12-25). The Mac's way first, the Chumby's own address on
// the local network beside it when the Mac's is slow or gone (RingReach); whichever answered last leads for the next minute.
// Nothing new is opened by it: these are the addresses the app always had (chumbyRoutes).
actor RingWays {
    static let shared = RingWays()
    private var good: (url: URL, at: Date)?
    private var apis: [URL: ChumbyAPI] = [:]
    private func api(_ u: URL) -> ChumbyAPI { if let a = apis[u] { return a }; let a = ChumbyAPI(base: u); apis[u] = a; return a }
    private func order() -> [URL] {
        let all = chumbyRoutes(nil)
        // The Mac's way back as soon as it is there: one that answered straight leads for a minute only.
        guard let g = good, Date().timeIntervalSince(g.at) < 60, all.contains(g.url) else { return all }
        return [g.url] + all.filter { $0 != g.url }
    }
    private func race<T: Sendable>(_ work: @escaping @Sendable (ChumbyAPI) async throws -> T) async throws -> T {
        let r = try await RingReach.race(order().map { api($0) }) { try await work($0) }
        note(await r.route.base)
        return r.value
    }
    private func note(_ u: URL) { if good?.url != u || Date().timeIntervalSince(good?.at ?? .distantPast) > 30 { good = (u, Date()) } }
    // The Chumby's ring line now. `fresh`: one that sets out now, not the Mac's from a second ago.
    func line(fresh: Bool = false) async throws -> (data: Data, age: Double) {
        try await race { api in
            if let r = try? await api.raw(fresh ? "ring&fresh=1" : "ring", within: 6), (try? JSONDecoder().decode(RingDesk.RingLine.self, from: r.data)) != nil { return r }
            return try await api.raw("sys", within: 6)
        }
    }
    func reach() async throws { try await race { try await $0.ready() } }
    // On the way that just answered (reach), and no other: a press goes out once.
    func press(_ c: String) async throws -> RingAnswer {
        guard let u = good?.url ?? chumbyRoutes(nil).first else { throw ChumbyError.deviceDown }
        do { return try await api(u).ring(c) } catch { if RingSend.noWay(error) { good = nil; apis[u] = nil }; throw error }
    }
    // How the newest rings ended (a=hist), and when the newest one began (a=state "rang"): nil when not answered in time.
    private struct Ends: Decodable { var ends: [RingEnd]? }
    func ends() async -> [RingEnd]? { (try? await race { try await $0.raw("hist", within: 4) }).flatMap { try? JSONDecoder().decode(Ends.self, from: $0.data) }?.ends }
    // The Chumby's list, read within two minutes: for a plan made behind the Lock Screen (ChumbyPushDelegate.makePlan).
    func state() async -> ChumbyState? {
        guard let r = try? await race({ try await $0.raw("state", within: 7) }), r.age < 120, let s = try? JSONDecoder().decode(ChumbyState.self, from: r.data), s.now != nil else { return nil }
        ChumbyClock.note(chumbyNow: s.now, age: r.age)
        return s
    }
    func rang() async -> Double? {
        guard let r = try? await race({ try await $0.raw("state", within: 6) }), r.age < 60 else { return nil }
        return (try? JSONDecoder().decode(ChumbyState.self, from: r.data))?.rang?.t
    }
}
// `work`, given at most `seconds`: false when that ran out first (the work goes on for as long as the phone allows).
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

// Press a button on the Home Screen and the Chumby does it, without opening the app.
struct ChumbyPress: AppIntent {
    static var title: LocalizedStringResource = "Press a Chumby button"
    static var isDiscoverable = false
    @Parameter(title: "Command") var command: String
    @Parameter(title: "Value") var value: String?
    init() {}
    init(_ command: String, _ value: String? = nil) { self.command = command; self.value = value }
    func perform() async throws -> some IntentResult {
        try await chumbySaid { try await $0.cmd(command, value) }
        return .result()
    }
}
// The panel's own SKIP and its undo, from a widget, Control Center or Siri. The panel takes a couple of seconds to
// confirm, so this waits (up to 4 s) for a read that shows it, keeps that read for the widgets, and refreshes them, so the
// button never looks as if it did nothing.
// Answers in words what happened, for Siri and Shortcuts: which alarm was skipped, or why nothing was (a skip already
// set, no alarm ahead). It used to answer "done" either way. And a skip the Chumby never confirmed is an error said
// aloud, never a button that quietly went back.
@discardableResult
func chumbySetSkip(_ on: Bool, tell: Bool = false) async throws -> String {
    var said = on ? "No alarm to skip." : "No alarm was skipped."
    // Whether the request had gone to the Chumby when it failed: before that nothing can have changed (SkipNotice).
    var sent = false
    func when(_ d: Date) -> String { d.formatted(.dateTime.weekday(.wide).hour().minute()) }
    do {
        try await chumbyTry { api in
            var asked = false
            // The Chumby's own answer to the request says whether its panel took it (it waits up to 5 s for the panel);
            // when it does, that's the confirmation, with no further reading needed.
            var confirmed = false
            func took(_ j: [String: Any]) -> Bool { (j["pending"] as? Bool) == false && (j["skipped"] is [String: Any]) == on }
            if on {
                // Pinned by name to the ring the app shows as next (chumby 2c90cc9), and never over a skip already set: the
                // Chumby holds one, and replacing it would bring back an alarm (or a "just this once" pair) skipped on purpose.
                let s = try AlarmWriter.strict(await api.fresh("state"))
                if let k = s.skipped, k.date > Date() { said = "The \(when(k.date)) alarm is already skipped. Nothing was changed."; return }
                guard let n = s.nextRing() else { return }
                // The alarm that took a shift day (ruling 12-04): skipped from here, the shift's own alarm, held off on
                // the Chumby, wouldn't come back by itself. The app's own Skip puts it back; from here, nothing changes.
                if s.takesTheDay(n.at) {
                    said = "\(when(n.at)) is that day’s wake-up. Open Chumby to change it."
                    // The widget's button and Control Center show no answer, so there it's said as a notification.
                    if tell { await chumbyTellRefused(said) }
                    return
                }
                sent = true
                confirmed = took(try await api.post("skip", extra: "&name=" + ChumbyAPI.enc(n.alarm.name) + "&at=\(Int((n.at.timeIntervalSince1970 / 60).rounded()))"))
                said = "Skipped \(when(n.at))." + (s.ring(of: n.alarm, after: n.at.addingTimeInterval(60)).map { " It rings again \(when($0))." } ?? "")
                asked = true
            } else {
                // A "just this once" standing behind the skip goes back the app's way (ChumbyModel.undoJustOnce): the skip
                // taken back first, so the usual ring is on again, then its one-off removed. Never neither.
                let s = try AlarmWriter.strict(await api.fresh("state"))
                guard let k = s.skipped, k.date > Date() else { return }
                sent = true
                confirmed = took(try await api.post("unskip"))
                said = "The \(when(k.date)) alarm will ring."
                asked = true
                if let j = s.justOnce(), j.pinned, j.canUndo {
                    // Only once the Chumby itself says the skip is off: with the skip still on and the one-off gone,
                    // nothing would ring. Unconfirmed, the one-off stays, and both ring.
                    guard await chumbyUnskipConfirmed(api, since: s.chumbyNow) else { throw ChumbyError.refused(chumbyUnskipDoubt) }
                    _ = try await AlarmWriter.shared.edit(api, permit: SavePermit(userOff: [j.alarm.key])) { st in st.alarms.removeAll { $0.key == j.alarm.key } }
                }
            }
            guard asked else { return }
            // The list read back for the widgets' own copy; and, when the answer above didn't settle it, until it does.
            var cached = false
            for i in 0..<12 where !cached && (!confirmed || i < 3) {
                try? await Task.sleep(nanoseconds: 700_000_000)
                guard let d = try? await api.fresh("state"), let s = try? AlarmWriter.strict(d) else { continue }
                if (s.skipped.map { $0.date > Date() } == true) == on {
                    try? d.write(to: chumbyWidgetCache, options: .atomic)
                    cached = true; confirmed = true
                }
            }
            if !confirmed { throw ChumbyError.refused(on ? SkipNotice.skipDoubt : SkipNotice.undoDoubt) }
        }
    } catch {
        WidgetCenter.shared.reloadAllTimelines()
        // The widget's button and Control Center can't say it failed, and a button that quietly reads as before would
        // leave him sure of an alarm that may not be as he thinks: one notice for this press (12-23).
        if tell { let w = SkipNotice.words(skip: on, sent: sent, error: error); await chumbyTellRefused(w.body, title: w.title) }
        throw ChumbyError.message(AlarmWriter.explain(error))
    }
    WidgetCenter.shared.reloadAllTimelines()
    return said
}
// Reads the Chumby until it says no skip is set, in an answer made after `since` (its own clock when the undo was asked
// for, so a copy from before the request is never taken as its answer). The panel takes a couple of seconds, longer
// while it's loading a saved list. False when it never said so.
let chumbyUnskipDoubt = "The skip wasn’t confirmed off, so the just-this-once ring was kept. Both may ring."
func chumbyUnskipConfirmed(_ api: ChumbyAPI, since: Date?, tries: Int = 15) async -> Bool {
    for _ in 0..<tries {
        if let d = try? await api.fresh("state"), let s = try? AlarmWriter.strict(d), ChumbyState.answered(s, since: since) {
            if s.skipped.map({ $0.date > Date() }) != true { return true }
        }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
    }
    return false
}
// The widgets' copy of the alarm list, kept so they can still answer "when's the next one" with no connection.
var chumbyWidgetCache: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("widget-state.json") }
struct ChumbySkipIntent: AppIntent {
    static var title: LocalizedStringResource = "Skip Next Chumby Alarm"
    static var description = IntentDescription("Lets the next alarm pass without ringing, once.")
    func perform() async throws -> some IntentResult & ProvidesDialog { .result(dialog: IntentDialog(stringLiteral: try await chumbySetSkip(true))) }
}
// The widget's Skip: the same, but a refusal is told as a notification, since a widget shows no answer (regate 12-04).
struct ChumbyWidgetSkipIntent: AppIntent {
    static var title: LocalizedStringResource = "Skip Next Chumby Alarm"
    static var isDiscoverable = false
    func perform() async throws -> some IntentResult { _ = try await chumbySetSkip(true, tell: true); return .result() }
}
// A skip refused because that ring is the day's wake-up (ChumbyState.takesTheDay), or a skip or undo that failed or
// was never confirmed (SkipNotice), said where no dialog can be. One notice, replaced by the next press's.
func chumbyTellRefused(_ text: String, title: String = "Not skipped") async {
    let c = UNMutableNotificationContent()
    c.title = title; c.body = text; c.interruptionLevel = .active
    try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "chumby-skip-refused", content: c, trigger: nil))
}
struct ChumbyUnskipIntent: AppIntent {
    static var title: LocalizedStringResource = "Undo Chumby Alarm Skip"
    static var description = IntentDescription("Lets the skipped alarm ring after all.")
    func perform() async throws -> some IntentResult & ProvidesDialog { .result(dialog: IntentDialog(stringLiteral: try await chumbySetSkip(false))) }
}
// The Home Screen widget's Undo: the same undo, with a failure said as a notice, since the button can't say it.
struct ChumbyWidgetUnskipIntent: AppIntent {
    static var title: LocalizedStringResource = "Undo Chumby Alarm Skip"
    static var isDiscoverable = false
    func perform() async throws -> some IntentResult { _ = try await chumbySetSkip(false, tell: true); return .result() }
}
// For Control Center's toggle: on skips, off undoes.
struct ChumbySkipToggleIntent: SetValueIntent {
    static var title: LocalizedStringResource = "Skip Next Chumby Alarm"
    static var isDiscoverable = false
    @Parameter(title: "Skipped") var value: Bool
    func perform() async throws -> some IntentResult { try await chumbySetSkip(value, tell: true); return .result() }
}
// Night mode as one switch that shows the mode the Chumby is really in. Night is the kind he chose in Tinker (read from the
// Chumby's own nightly time, see nightStyle); day ends night mode and brightens the screen, as Good Morning did.
struct ChumbyNightToggleIntent: SetValueIntent {
    static var title: LocalizedStringResource = "Chumby Night Mode"
    static var isDiscoverable = false
    @Parameter(title: "Night mode") var value: Bool
    init() {}
    init(_ on: Bool) { value = on }
    func perform() async throws -> some IntentResult {
        let on = value
        do {
            try await chumbyTry { api in
                if on {
                    let style = (try? JSONDecoder().decode(ChumbyState.self, from: try await api.raw("state").data))?.nightStyle ?? "on"
                    try await api.cmd("night", style)
                } else {
                    try await api.cmd("night", "off")
                    try await api.cmd("screen", "bright")
                }
            }
        } catch { throw ChumbyError.message(AlarmWriter.explain(error)) }
        chumbyNoteNight(on)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
// What a day/night tap just asked for, kept 20 seconds, so the widget and Control Center draw the new state at once rather
// than the Mac's reading from before the Chumby had it.
func chumbyNoteNight(_ on: Bool) { UserDefaults.standard.set(["on": on, "at": Date().timeIntervalSince1970], forKey: "nightWanted") }
func chumbyNightWanted() -> Bool? {
    guard let d = UserDefaults.standard.dictionary(forKey: "nightWanted"), let on = d["on"] as? Bool, let at = d["at"] as? Double,
          Date().timeIntervalSince1970 - at < 20 else { return nil }
    return on
}
struct ChumbyNextIntent: AppIntent {
    static var title: LocalizedStringResource = "Next Chumby Widget"
    static var description = IntentDescription("Moves the Chumby on to its next widget.")
    func perform() async throws -> some IntentResult { try await chumbySaid { try await $0.cmd("next") }; return .result() }
}
struct ChumbyGoodnightIntent: AppIntent {
    static var title: LocalizedStringResource = "Chumby Goodnight"
    static var description = IntentDescription("Puts the Chumby in night mode.")
    func perform() async throws -> some IntentResult {
        try await chumbySaid { api in
            let style = (try? JSONDecoder().decode(ChumbyState.self, from: try await api.raw("state").data))?.nightStyle ?? "on"
            try await api.cmd("night", style)
        }
        return .result()
    }
}
struct ChumbyMorningIntent: AppIntent {
    static var title: LocalizedStringResource = "Chumby Good Morning"
    static var description = IntentDescription("Turns off night mode and brightens the screen.")
    func perform() async throws -> some IntentResult {
        try await chumbySaid { try await $0.cmd("night", "off"); try await $0.cmd("screen", "bright") }
        return .result()
    }
}
struct ChumbyStopMusicIntent: AppIntent {
    static var title: LocalizedStringResource = "Stop Chumby Music"
    static var description = IntentDescription("Stops whatever the Chumby is playing.")
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await chumbySaid { try await $0.cmd("stopmusic") }
        // Done when the Chumby itself plays nothing (10 s at most): the Home Screen's Stop keeps its pending look until then,
        // and the redraw that follows no longer catches the old "playing" and leaves Stop up (12-22).
        let began = Date()
        while Date().timeIntervalSince(began) < 10 {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if let r = try? await chumbyTry({ try await $0.raw("state") }), r.age < 30,
               let s = try? JSONDecoder().decode(ChumbyState.self, from: r.data), !s.musicPlaying { return .result(dialog: "Music stopped.") }
        }
        return .result(dialog: "The Chumby is still playing. Try Stop again.")
    }
}
struct ChumbyVolumeIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Chumby Volume"
    static var description = IntentDescription("Sets the volume from 0 to 100.")
    @Parameter(title: "Volume", inclusiveRange: (0, 100)) var volume: Int
    func perform() async throws -> some IntentResult { try await chumbySaid { try await $0.setVolume(volume) }; return .result() }
}
struct ChumbyNapIntent: AppIntent {
    static var title: LocalizedStringResource = "Chumby Nap"
    static var description = IntentDescription("Sets a one-off alarm on the Chumby.")
    @Parameter(title: "Minutes", default: 20, inclusiveRange: (1, 720)) var minutes: Int
    init() {}
    init(minutes: Int) { self.minutes = minutes }
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // A real alarm on the Chumby, so its backup and catch-up cover it, saved the one careful way.
        let minutes = minutes
        // The nap already set is replaced, by his own press: said so to the safety net, or it refuses to take away an alarm
        // due within three hours (a second press of the 20-minute control was turned down).
        do { _ = try await chumbyTry { try await AlarmWriter.shared.edit($0, planned: { s in let permit = s.napPermit(); s.addNap(minutes: minutes); return permit }) } }
        catch { throw ChumbyError.message(AlarmWriter.explain(error)) }
        WidgetCenter.shared.reloadAllTimelines()
        return .result(dialog: IntentDialog(stringLiteral: "Blub. Waking you in \(minutes) minutes."))
    }
}
struct ChumbyNextAlarmIntent: AppIntent {
    static var title: LocalizedStringResource = "Next Chumby Alarm"
    static var description = IntentDescription("When the Chumby next goes off.")
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let s = try await chumbyTry { try JSONDecoder().decode(ChumbyState.self, from: await $0.fresh("state")) }
        var text = "No alarms set. Sleep in."
        if let next = s.nextRing() {
            let when = next.1.formatted(.dateTime.weekday(.wide).hour().minute())
            text = next.0.name.isEmpty ? "\(when)." : "\(when): \(next.0.name)."
        }
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}
struct ChumbyStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "Chumby Status"
    static var description = IntentDescription("What the Chumby is up to.")
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let s = try await chumbyTry { try JSONDecoder().decode(Sys.self, from: await $0.fresh("sys")) }
        let h = s.up / 3600, text = "Awake \(h > 47 ? "\(h / 24) days" : "\(h) hours"), on \(s.chan.isEmpty ? "its channel" : s.chan), volume \(s.vol). Still ticking."
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}
// The ringing alarm's own Stop, from Control Center or Siri: the same as pressing it on the Chumby, through the same desk
// as the card's keys, and answered when the Chumby confirms. Allowed on a locked phone, as the card's keys are.
// ChumbyRingKey (LiveActivityIntent on iOS) so Control Center's button, which lives in the widget, runs this in the app,
// where the backup alarm is (11-19).
struct ChumbyStopAlarmIntent: ChumbyRingKey {
    static var title: LocalizedStringResource = "Stop Chumby Alarm"
    static var description = IntentDescription("Stops the alarm that’s ringing or snoozing.")
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    static var supportedModes: IntentModes { .background }
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let name = ChumbyRingCard.name, began = Date()
        // (an answer aloud is waited for a few seconds, not the minutes a key is tried for)
        let out = await RingDesk.shared.press(.stop, keep: 8)
        let backup = await ChumbyRingActions.backupAfter(out, stop: true, name: name)
        // waited for: nothing else holds the app awake once this answers (gate, 11-19)
        await ChumbyRingActions.report("siri or control", "stop", out, since: began, backup: backup)
        switch out {
        case .confirmed:
            await ChumbyRingCard.over(); await ChumbyRingCard.handled()
            return .result(dialog: "Stopped.")
        case .nothingRinging: throw ChumbyError.message("No Chumby alarm is ringing.")
        case .past: throw ChumbyError.message("That alarm is over. Another is ringing now.")
        case .unconfirmed: return .result(dialog: "Sent. The Chumby hasn’t confirmed yet.")
        case .failed(let why): throw ChumbyError.message(why)
        }
    }
}
// The ringing alarm's own Snooze, by voice from bed: the same as pressing it on the Chumby. Says when it rings again,
// by the Chumby's own clock.
struct ChumbySnoozeAlarmIntent: ChumbyRingKey {
    static var title: LocalizedStringResource = "Snooze Chumby Alarm"
    static var description = IntentDescription("Snoozes the alarm that’s ringing.")
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    static var supportedModes: IntentModes { .background }
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let name = ChumbyRingCard.name, began = Date()
        let out = await RingDesk.shared.press(.snooze, keep: 8)
        let backup = await ChumbyRingActions.backupAfter(out, stop: false, name: name)
        await ChumbyRingActions.report("siri or control", "snooze", out, since: began, backup: backup)
        switch out {
        case .confirmed(let until):
            await ChumbyRingCard.handled()
            let at = until.map { Date(timeIntervalSince1970: $0).formatted(date: .omitted, time: .shortened) }
            return .result(dialog: IntentDialog(stringLiteral: at.map { "Snoozed. It rings again at \($0)." } ?? "Snoozed."))
        case .nothingRinging: throw ChumbyError.message("No Chumby alarm is ringing.")
        case .past: throw ChumbyError.message("That alarm is over. Another is ringing now.")
        case .unconfirmed: return .result(dialog: "Sent. The Chumby hasn’t confirmed yet.")
        case .failed(let why): throw ChumbyError.message(why)
        }
    }
}
struct ChumbyOpenIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Chumby"
    static var openAppWhenRun = true
    func perform() async throws -> some IntentResult { .result() }
}

extension ChumbyState {
    // The kind of night he chose (Tinker's Night style): clock, dim or dark. Kept on the Chumby itself as the kind its own
    // nightly time switches to, so the widget and Control Center, which can't read the app's settings, night the same way.
    var nightStyle: String? { schedule.first { $0.cmd == "night" && $0.val != "off" }?.val }
}

// MARK: - The ringing alarm, on the Lock Screen and in the Dynamic Island
// Richard, 2026-11-14: "i feel like i should be able to turn an alarm off from my phone like could u have a notif go off
// that the alarm is ringing with details make it beautiful and full screen chumby esque". The Mac sees the ring and
// starts this card by push (push.js, "A ringing alarm on the phone"); Stop and Snooze on it, on the notification beside
// it and on the app's ringing screen are all the Chumby's own (cmd ringoff / ringsnooze, the panel's stop and snooze).
// (ChumbyRingAttributes, the card's facts, is in ChumbyAPI.swift.)
#if os(iOS)
import ActivityKit
import UserNotifications

// The cards themselves. There is only ever one ring, so every card this phone holds is that ring's.
enum ChumbyRingCard {
    // The ringing alarm's name as the card has it, for the backup alarm (nil with no card).
    static var name: String? { all.first?.content.state.name }
    // When the card says a snooze rings again, and this alarm's snooze length.
    static var again: Date? { all.first?.content.state.again }
    static var snooze: Int? { all.first?.content.state.snooze }
    // 12-23: the card up now is the backup birdsong's (the Mac says so when it starts or changes the card).
    static var birdsong: Bool { all.contains { $0.activityState == .active && $0.content.state.birdsong == true } }
    static var all: [Activity<ChumbyRingAttributes>] { Activity<ChumbyRingAttributes>.activities.filter { $0.activityState == .active || $0.activityState == .stale } }
    // When the ring on the card began.
    static var rang: Double? { all.first?.content.state.at }
    static func over() async {
        // a card scheduled for a ring still to come isn't this ring's (RingLink.schedule)
        for a in Activity<ChumbyRingAttributes>.activities where a.activityState != .pending { await a.end(nil, dismissalPolicy: .immediate) }
        await clearNotice()
    }
    // The Mac's word that a ring changed (RingTidy): its card goes when it is over, and its notices as they no longer hold;
    // looked at again a second and three later, since the notice that brought the word may be put up after this ran.
    static func tidy(_ w: RingTidy.Word) async {
        for a in Activity<ChumbyRingAttributes>.activities where a.activityState != .pending && RingTidy.ends(cardAt: a.content.state.at, w) { await a.end(nil, dismissalPolicy: .immediate) }
        var waited: TimeInterval = 0
        for t in [0] + RingTidy.again {
            if t > waited { try? await Task.sleep(nanoseconds: UInt64((t - waited) * 1_000_000_000)); waited = t }
            let card = all.contains { $0.activityState == .active && $0.content.state.snoozed }
            let ids = await delivered().filter { n in
                RingTidy.notice(id: n.request.identifier, info: n.request.content.userInfo, ringID: ChumbyRingActions.noticeID).map { RingTidy.takes($0, w, card: card) } ?? false
            }.map(\.request.identifier)
            if !ids.isEmpty { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }
    // What it shows now, and for three minutes from now, or from a snooze's end: with nothing more reaching the phone it then
    // says only when it rang (RingTidy.stale; 12-25: it was half an hour, "Ringing" all through it over a quiet Chumby).
    static func show(_ s: ChumbyRingAttributes.ContentState) async {
        let stale = RingTidy.stale(until: s.snoozed ? s.again : nil, now: Date())
        for a in all { await a.update(ActivityContent(state: s, staleDate: stale)) }
    }
    // Still ringing, by a reading the app just took: the card holds for another three minutes.
    static func keep() async {
        for a in all where !a.content.state.snoozed { await a.update(ActivityContent(state: a.content.state, staleDate: RingTidy.stale(until: nil, now: Date()))) }
    }
    // A press that got through only once its ring was over and another had begun: what is left of the first goes, and the
    // other's card has its keys.
    static func past(_ t: RingSend.Tie) async {
        for a in all where RingSend.same(t, name: a.content.state.name, at: a.content.state.at) { await a.end(nil, dismissalPolicy: .immediate) }
        await change { $0.working = nil; $0.problem = nil }
        let ids = await delivered().filter { n in
            guard (n.request.content.userInfo["alert"] as? String) == ChumbyRingActions.noticeID else { return false }
            let r = n.request.content.userInfo["ring"] as? [String: Any]
            return RingSend.same(t, name: r?["name"] as? String, at: (r?["at"] as? NSNumber)?.doubleValue)
        }.map(\.request.identifier)
        if !ids.isEmpty { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids) }
    }
    // While a press is on its way the card keeps saying so ("Stopping…", or that nothing gets through). A push from the Mac
    // draws the card whole, and a Mac that hasn't heard of the press sends one every three seconds while it rings: each
    // wiped the words. Put back at once, for as long as the phone lets the app run.
    static func holdWords() async {
        var said: (String?, String?) = (nil, nil), whose: Double?
        while !Task.isCancelled {
            for a in all {
                let s = a.content.state
                if s.working != nil || s.problem != nil { said = (s.working, s.problem); whose = s.at }
                else if said != (nil, nil), whose == s.at, !s.snoozed {
                    var n = s; n.working = said.0; n.problem = said.1; n.beat = nil
                    if Task.isCancelled { return }
                    await a.update(ActivityContent(state: n, staleDate: a.content.staleDate))
                }
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }
    static func change(_ edit: (inout ChumbyRingAttributes.ContentState) -> Void) async {
        for a in all { var s = a.content.state; edit(&s); await a.update(ActivityContent(state: s, staleDate: a.content.staleDate)) }
    }
    // Stop or Snooze pressed on this phone and taken: the Mac is told, so it doesn't put a "Snoozed" or "over" notice in
    // place of the one this phone has already put away (push.js, ringRestate). Only a signed build knows the Mac.
    static func handled() async { await post(["kind": "ring-handled"]) }
    // 12-16 (gate): the Mac holds its beats while a press is answered only once it hears of the press, so this is tried
    // three times over about 4 s until the Mac answers; the beats also stop on the first reading of the Chumby that isn't
    // ringing (push.js ringBeat), so a press the Mac never hears of costs at most one beat.
    static func pressing() async {
        for i in 0..<3 {
            if await post(["kind": "ring-press"], within: 3) { return }
            if i < 2 { try? await Task.sleep(nanoseconds: 700_000_000) }
        }
    }
    @discardableResult static func diag(_ fields: [String: Any]) async -> Bool { await post(fields.merging(["kind": "ring-diag"]) { a, _ in a }) }
    @discardableResult private static func post(_ fields: [String: Any], within: Double = 10) async -> Bool {
        guard let bundle = Bundle.main.bundleIdentifier, let mac = Bundle.main.object(forInfoDictionaryKey: "MacAddress") as? String,
              let base = URL(string: mac), let host = base.host,
              let url = URL(string: mac.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/api/push/token") else { return false }
        var r = URLRequest(url: url); r.httpMethod = "POST"; r.timeoutInterval = within
        r.setValue("\(base.scheme ?? "https")://\(host)\(base.port.map { ":\($0)" } ?? "")", forHTTPHeaderField: "Origin")
        r.setValue("1", forHTTPHeaderField: "x-dash")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: fields.merging(["app": "chumby", "bundle": bundle]) { a, _ in a })
        guard let (_, resp) = try? await URLSession.shared.data(for: r) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode == 200
    }
    // 12-13 (CI, -pose ringkeys): Notification Center's list of delivered notifications never answered, and a Snooze the
    // Chumby had confirmed in under a second sat in clearNotice for minutes: its intent never returned, and on the phone
    // a key whose intent hasn't returned is a key that seems not to work the next time. Asked with a limit now: no answer
    // in `within` seconds is taken as nothing delivered (the notice is still taken away by its own id).
    static func delivered(within: Double = 2) async -> [UNNotification] {
        final class Once: @unchecked Sendable {
            private var done = false; private let lock = NSLock()
            func take() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
        }
        let once = Once()
        return await withCheckedContinuation { (k: CheckedContinuation<[UNNotification], Never>) in
            UNUserNotificationCenter.current().getDeliveredNotifications { n in if once.take() { k.resume(returning: n) } }
            DispatchQueue.global().asyncAfter(deadline: .now() + within) { if once.take() { k.resume(returning: []) } }
        }
    }
    // The ring's notification, by what the Mac marked it with (its identifier is Apple's to choose).
    static func clearNotice() async {
        let c = UNUserNotificationCenter.current()
        // (each ring's own id since 12-02, "chumby-ring-<minute>": the phone's notice at the ring's second and the Mac's in its place)
        let ids = await delivered().filter { ($0.request.content.userInfo["alert"] as? String) == ChumbyRingActions.noticeID || $0.request.identifier == ChumbyRingActions.noticeID || $0.request.identifier.hasPrefix(ChumbyRingActions.noticeID + "-") }.map(\.request.identifier)
        c.removeDeliveredNotifications(withIdentifiers: ids + [ChumbyRingActions.noticeID])
    }
    // The Chumby, read at `asOf`, says nothing is ringing: whatever is left of a ring from before then goes. A ring is
    // only told once it has begun, within seconds of its minute, so half a minute past that a reading is newer than it;
    // a reading older than that could be a copy from before the ring, and ends nothing.
    // `songOver` (12-23): the Chumby's a=ring has answered and says no backup plays, so a backup's card and notice left
    // behind go like any other; without that word they are left for as long as a backup can last (RingQuiet, tested).
    static func sweep(asOf: Date, songOver: Bool = false) async {
        let cut = asOf.timeIntervalSince1970 - 30
        // 12-23: not the backup birdsong's card while it is live. "Nothing ringing" is what the Chumby's ring line says all
        // through a birdsong, and the card's time is its alarm's, minutes back: opening the app swept the card away while
        // the room rang. The Mac ends that card when the Chumby is quiet, and it goes stale by itself six minutes on.
        func song(_ a: Activity<ChumbyRingAttributes>) -> Bool { a.activityState == .active && a.content.state.birdsong == true }
        for a in Activity<ChumbyRingAttributes>.activities where a.activityState != .pending && RingQuiet.takesCard(at: a.content.state.at, until: a.content.state.until, liveSong: song(a), cut: cut, songOver: songOver) { await a.end(nil, dismissalPolicy: .immediate) }
        let c = UNUserNotificationCenter.current()
        let old = await delivered().filter { n in
            let info = n.request.content.userInfo
            guard (info["alert"] as? String) == ChumbyRingActions.noticeID else { return false }
            let ring = info["ring"] as? [String: Any]
            // (nor the backup's notice, for as long as a backup can last, unless the Chumby has said it is over)
            return RingQuiet.takesNotice(at: (ring?["at"] as? NSNumber)?.doubleValue, delivered: n.date.timeIntervalSince1970,
                                         song: (ring?["birdsong"] as? NSNumber)?.boolValue == true, cut: cut, songOver: songOver)
        }.map(\.request.identifier)
        if !old.isEmpty { c.removeDeliveredNotifications(withIdentifiers: old) }
    }
}
#else
enum ChumbyRingCard {
    static var name: String? { nil }
    static var again: Date? { nil }
    static var snooze: Int? { nil }
    static var birdsong: Bool { false }
    static func handled() async {}
    static func pressing() async {}
    @discardableResult static func diag(_ fields: [String: Any]) async -> Bool { false }
    static var rang: Double? { nil }
    static func over() async {}
    static func tidy(_ w: RingTidy.Word) async {}
    static func keep() async {}
    static func show(_ s: ChumbyRingAttributes.ContentState) async {}
    static func change(_ edit: (inout ChumbyRingAttributes.ContentState) -> Void) async {}
    static func clearNotice() async {}
    static func past(_ t: RingSend.Tie) async {}
    static func holdWords() async {}
    static func sweep(asOf: Date, songOver: Bool = false) async {}
}
#endif

// The iPhone's own backup alarm (ChumbyBackupAlarm) is in the app alone, and this file is the widget's too, so the app
// hands it in at launch (ChumbyApp.init); a press here then reaches it, and is waited for, before iOS suspends the app.
// 11-19: only the app's own ringing page told it. A Stop on the Lock Screen card, the notification or Siri left the
// backup armed, so the phone rang 5 minutes after a Stop the Chumby had confirmed; a Snooze there left it at the first
// ring's time (the Mac sends no snooze notice for a press made on the phone), so it rang during the snooze.
// Each answers what it did, for the Mac's log; "no backup here" means the press ran outside the app (the widget's own
// process), which would leave the backup armed.
enum RingBackup {
    @MainActor static var stopped: (@MainActor @Sendable (String?) async -> String)?
    @MainActor static var snoozed: (@MainActor @Sendable (String?, Date) async -> String)?
    // A press set off for the Chumby: no alarm of the phone's comes while it is answered.
    // (`alarm`: the iPhone's own alarm it was pressed on, if it was; `stop`: a Stop, which ends the ring's repeats too)
    @MainActor static var pressed: (@MainActor @Sendable (String?, Bool) -> Void)?
    static func press(_ alarm: String? = nil, stop: Bool) async { await pressed?(alarm, stop) }
    @MainActor static var stopSent: (@MainActor @Sendable (String?) -> Void)?
    // what came of a Stop, for the words of the alarm that stays
    @MainActor static var came: (@MainActor @Sendable (RingOutcome) -> Void)?
    // The ring-again alarms alone (a Stop the Chumby didn't confirm).
    @MainActor static var stoppedAgain: (@MainActor @Sendable (String?) async -> String)?
    static func stopAgain(_ name: String?) async -> String { if let f = await stoppedAgain { return await f(name) }; return "no ring-again here" }
    static func stop(_ name: String?) async -> String { if let f = await stopped { return await f(name) }; return "no backup here" }
    static func snooze(_ name: String?, until: Date) async -> String { if let f = await snoozed { return await f(name, until) }; return "no backup here" }
    static func unconfirmed(_ name: String?) async -> String {
        guard let f = await stopSent else { return "no backup here" }
        await MainActor.run { f(name) }
        return "backup kept until the Chumby says it stopped"
    }
}

// Stop and Snooze, from wherever they're pressed (the card, the notification, the app's ringing page, Siri), all go
// through one desk (Richard, 2026-11-18: "stop or snooze looks good but doesnt work all the way through and is a bit
// janky"). What went wrong before:
//  - a press counted as done the moment the Chumby took the command, before the Chumby had stopped or snoozed: the card
//    ended, or said "Snoozed" with a guessed time, whatever the Chumby then did;
//  - two presses in a second (11-17 and 11-18: the card and the notification, or a press repeated) sent two taps.
// Now one press is on its way at a time (a second joins it), and it is done when the Chumby itself says so: a reading of
// what's ringing taken after the press shows nothing ringing (Stop) or the snooze with its own time (Snooze).
// RingOutcome lives in ChumbyAPI.swift (12-22), so ci/chumby-tests.sh can test what a Stop ends by it.
actor RingDesk {
    static let shared = RingDesk()
    // What's ringing, read for a confirmation: the Chumby's own a=ring (answers at once, never kept by the Mac; 11-18),
    // or, from a Chumby without it, a=sys. Both carry the hook's line as "ring".
    struct RingLine: Decodable { let ring: String }
    static func ringLine(_ api: ChumbyAPI) async throws -> (data: Data, age: Double) {
        if let r = try? await api.raw("ring"), (try? JSONDecoder().decode(RingLine.self, from: r.data)) != nil { return r }
        return try await api.raw("sys")
    }
    enum Kind: String { case stop = "ringoff", snooze = "ringsnooze" }
    typealias Result = (out: RingOutcome, how: String)
    private var running: (kind: Kind, at: Date, id: UUID, task: Task<Result, Never>)?
    // Said in the app and on the card the moment the Chumby says it holds the press for its panel (slow, or restarting),
    // in place of "Stopping…".
    static let waitingNote = Notification.Name("ChumbyRingWaiting")
    // How the Chumby said the last press went (its answer's `how`, or how this phone came to know), for the Mac's log.
    private(set) var lastHow = ""
    // When the last press first set out for the Chumby, for the Mac's log: what came before that was the phone's own.
    private(set) var lastSent: Date?
    private func setOut() { if lastSent == nil { lastSent = Date() } }
    // How long the Chumby's line is read for after an answer that doesn't settle it (RingAnswer.wait).
    static let patience: TimeInterval = 14
    // The longest a press can take from thumb to answer: the Chumby's own wait (7 s), asked once more on "still
    // ringing", or its line read for 10 s after a done:false. The app holds its readings off for this long at most.
    // (12-25: with no way to the Chumby it is kept trying for longer, RingSend; a press while it is joins it.)
    static let longest: TimeInterval = 30
    // No way to the Chumby answered a press, said the moment that is known (`object`: "ringoff" or "ringsnooze"); it goes on.
    static let cannotNote = Notification.Name("ChumbyRingCannot")
    // A Stop has been tried for as long as one is, and nothing answered.
    static let gaveUpNote = Notification.Name("ChumbyRingGaveUp")
    // The Chumby answered a Stop and rings on, whichever door it came through.
    static let wentOnNote = Notification.Name("ChumbyRingWentOn")
    private var cannotSaid: UUID?
    private func cannot(_ kind: Kind, _ id: UUID) async { cannotSaid = id; await Self.sayCannot(kind); if kind == .stop { await RingBackup.came?(.failed(RingSend.cantStop)) } }
    private static func sayCannot(_ kind: Kind) async {
        NotificationCenter.default.post(name: cannotNote, object: kind.rawValue)
        await ChumbyRingCard.change { $0.problem = RingSend.cant(stop: kind == .stop) }
    }
    // `keep`: how long it is tried with no way through (RingSend's own for the kind when not given). `at`: when the ring
    // pressed on began, and `name` whose it is, when whoever asks knows; else the card's.
    func press(_ kind: Kind, name: String? = nil, at: Double? = nil, keep: TimeInterval? = nil) async -> RingOutcome {
        let keep = keep ?? (kind == .stop ? RingSend.stopFor : RingSend.snoozeFor)
        if let r = running, Date().timeIntervalSince(r.at) < Self.longest + RingSend.stopFor {
            // The same press already on its way: its answer is this one's.
            // (out of reach that can be minutes on, and he was told so at the first one: told again at once, 12-31)
            if r.kind == kind {
                if cannotSaid == r.id { await Self.sayCannot(kind) }
                return await r.task.value.out
            }
            // A Snooze behind a Stop: once the Stop is through, nothing is left to snooze.
            if kind == .snooze { let o = await r.task.value.out; return o == .confirmed(until: nil) ? .nothingRinging : o }
            // A Stop behind a Snooze goes at once (gate, 11-18: it waited up to 14 s): the Chumby takes it whether the
            // snooze has landed (it ends the snooze for good) or not (it stops the ring).
        }
        let tie = RingSend.Tie(name: name ?? ChumbyRingCard.name, at: at ?? ChumbyRingCard.rang)
        lastSent = nil
        let id = UUID()
        let send: @Sendable (String) async throws -> RingAnswer = { c in
            try await RingSend.run(stop: kind == .stop, command: c, tie: tie, keep: keep,
                reach: { try await RingWays.shared.reach() },
                send: { await self.setOut(); return try await RingWays.shared.press($0) },
                look: { rang in
                    let r = try await RingWays.shared.line(fresh: true)
                    return (try JSONDecoder().decode(RingNow.self, from: r.data), rang ? await RingWays.shared.rang() : nil)
                },
                cannot: { await self.cannot(kind, id) })
        }
        let read: @Sendable () async throws -> (data: Data, age: Double) = { try await RingWays.shared.line() }
        // The Mac is told a press is on its way, so its minute's "Ringing again" doesn't sound under his thumb while the
        // Chumby answers (11-25; push.js holds it 20 s). Never waited for: the press goes at once.
        Task.detached { await ChumbyRingCard.pressing() }
        let task = Task { await Self.run(kind, send: send, read: read) }
        running = (kind, Date(), id, task)
        await Self.onItsWay(kind, id)
        let words = Task.detached { await ChumbyRingCard.holdWords() }
        let (out, how) = await task.value
        words.cancel(); await words.value
        if running?.id == id { running = nil }
        lastHow = how
        Self.note(kind, out)
        if kind == .stop { await RingBackup.came?(out) }
        await Self.answered(id)
        if kind == .stop, case .failed(let why) = out, why != RingSend.cantStop { NotificationCenter.default.post(name: Self.wentOnNote, object: nil) }
        if kind == .stop, out == .failed(RingSend.cantStop) { NotificationCenter.default.post(name: Self.gaveUpNote, object: nil) }
        return out
    }
    // The press on its way now, from whichever door, for the open app (12-29): a Stop on the iPhone's own alarm or the Lock
    // Screen was still being answered as he opened the app, and its ringing page came up asking him to stop it again.
    static let pressNote = Notification.Name("ChumbyRingPress")
    @MainActor private(set) static var pressing: (kind: Kind, id: UUID, at: Date)?
    @MainActor private static func onItsWay(_ k: Kind, _ id: UUID) { pressing = (k, id, Date()); NotificationCenter.default.post(name: pressNote, object: nil) }
    @MainActor private static func answered(_ id: UUID) {
        guard pressing?.id == id else { return }
        pressing = nil; NotificationCenter.default.post(name: pressNote, object: nil)
    }
    // When the Chumby last confirmed a Stop (or said nothing was ringing) and a Snooze, from any door. The app reads
    // these against each reading of the Chumby: a copy of its status taken before the confirmation (the Mac's can be
    // ten seconds old) still says "ringing", and believed, it put the ringing card and page back up over an alarm
    // just stopped on the Lock Screen, or "Ringing" back over a snooze. Kept in defaults, so the app's model has it
    // whichever door the press came through.
    static let stoppedKey = "ringStoppedAt", snoozedKey = "ringSnoozedAt"
    // Said in the app as the Chumby confirms, so a press that came through another door (the Lock Screen's card, the
    // notification, Siri) shows in the open app at once, not when the app next reads the Chumby.
    static let confirmedNote = Notification.Name("ChumbyRingConfirmed")
    static func note(_ kind: Kind, _ out: RingOutcome) {
        let now = Date().timeIntervalSince1970
        switch (kind, out) {
        case (.stop, .confirmed), (_, .nothingRinging):
            UserDefaults.standard.set(now, forKey: stoppedKey)
            NotificationCenter.default.post(name: confirmedNote, object: nil, userInfo: ["stop": true])
        case (.snooze, .confirmed(let until)):
            UserDefaults.standard.set(now, forKey: snoozedKey)
            NotificationCenter.default.post(name: confirmedNote, object: nil, userInfo: ["stop": false, "until": until ?? 0])
        default: break
        }
    }
    static func confirmed(_ key: String) -> Date? {
        let t = UserDefaults.standard.double(forKey: key)
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }
    // One press, to its end: RingFollow.run (ChumbyAPI.swift, with its tests). 12-23: every reading is judged there: an
    // empty line is quiet only with no birdsong beside it, and the Chumby's own word on the press ("waiting", "nothing",
    // "late") comes before the line. When the Chumby says it holds the press for its panel, the app and the card say so
    // at once.
    private static func run(_ kind: Kind, send: @Sendable (String) async throws -> RingAnswer, read: @Sendable () async throws -> (data: Data, age: Double)) async -> Result {
        await RingFollow.run(stop: kind == .stop, command: kind.rawValue, send: send, read: read, held: {
            NotificationCenter.default.post(name: waitingNote, object: nil)
            // On the card only where its own Stop was pressed (it says "Stopping…" then); a waiting Snooze keeps its word.
            if kind == .stop { await ChumbyRingCard.change { if $0.working != nil { $0.working = RingFollow.waitingKey; $0.problem = nil } } }
        })
    }
}

// The card and the notification's side of it: the card says "Stopping…" from the press until the Chumby's answer, then
// ends (Stop) or shows the snooze by the Chumby's own time. A press that didn't get through, or that the Chumby hasn't
// confirmed, is said on the card with the keys back. Each answers nil when done, or why not.
enum ChumbyRingActions {
    static let noticeID = "chumby-ring"
    // Where a press came from and how it ended, to the Mac's log ("ring: phone ..."), so a press on the Lock Screen that
    // never arrives, or arrives and fails, can be told apart (Richard, 11-18: "i dont want to have to unlock").
    static func report(_ from: String, _ kind: String, _ out: RingOutcome, since: Date, backup: String) async {
        let how: String
        switch out { case .confirmed: how = "confirmed"; case .nothingRinging: how = "nothing ringing"; case .past: how = "not sent, another rings now"; case .unconfirmed: how = "unconfirmed"; case .failed(let w): how = "failed: " + w }
        // `how`: the Chumby's own word for the way it went (its hook's stop, the tap, nothing ringing), or this phone's.
        let sent = await RingDesk.shared.lastSent.map { ", sent after \(max(0, Int($0.timeIntervalSince(since) * 1000))) ms" } ?? ", never sent"
        await ChumbyRingCard.diag(["from": from, "press": kind, "outcome": how + ", " + backup + sent, "how": await RingDesk.shared.lastHow, "ms": Int(Date().timeIntervalSince(since) * 1000)])
    }
    // What a press does to the phone's backup alarm, the same from every door. Stop: confirmed or nothing ringing, he is
    // awake and it goes (as on the app's page); unconfirmed, it goes once the Mac reports the ring over. Snooze: confirmed,
    // it moves to the snooze's end (the Chumby's own time) plus the delay. Anything else leaves it.
    // Gate 12-22: a Stop pressed here ends the ring-again alarms whatever the Chumby answers (RingOutcome.stopEnds): a
    // Chumby that crashed mid-ring must not ring him at +15 to +60 after his Stop. The card still says it didn't stop.
    static func backupAfter(_ out: RingOutcome, stop: Bool, name: String?) async -> String {
        if stop, !out.stopEnds.backups, out.stopEnds.ringAgain {
            let kept = out == .unconfirmed ? await RingBackup.unconfirmed(name) : "backup kept"
            return kept + ", " + (await RingBackup.stopAgain(name))
        }
        switch (out, stop) {
        case (.confirmed, true), (.nothingRinging, true), (.past, true): return await RingBackup.stop(name)
        case (.confirmed(let until), false):
            // the Chumby's own time; else the card's, if it is still ahead (one left from an earlier snooze is not); else the length
            let card = ChumbyRingCard.again.flatMap { $0 > Date() ? $0 : nil }
            let at = until.map { Date(timeIntervalSince1970: $0) } ?? card ?? Date().addingTimeInterval(Double(ChumbyRingCard.snooze ?? 9) * 60)
            return await RingBackup.snooze(name, until: at)
        default: return "backup kept"
        }
    }
    // How the last press from here ended, for the phone alarm's keys (12-11: a Stop or Snooze that didn't land puts the
    // alarm back up, so the keys are there again).
    nonisolated(unsafe) static var lastOut: RingOutcome?
    // 12-12 (Richard: the snooze "didn't work a few times … took me a few times of pressing for it to go through"): the
    // Chumby takes 4 to 6 s to answer while it rings (the proxy's log: its POST 6073 ms, the hook's poll 2 s of that),
    // and the card said "Snoozing…" only after the backup's re-plan and its report to the Mac too. Now the card says the
    // press at once, alongside the send (never after it), and shows the Chumby's answer the moment it comes; the backup
    // and the Mac's word follow.
    @discardableResult static func stop(from: String = "card", alarm: String? = nil, rang ringAt: Double? = nil) async -> String? {
        // (No card, as when the Mac is out of reach too: the ring is the alarm's own. Without its time a Stop that got through
        // after a minute was taken for another ring's, and not sent; on film, 12-30.)
        let rang = ChumbyRingCard.rang ?? ringAt
        let began = Date(), name = ChumbyRingCard.name, tie = RingSend.Tie(name: name, at: rang)
        async let shown: Void = ChumbyRingCard.change { $0.working = "Stopping…"; $0.problem = nil; $0.beat = nil }
        // (The Stop goes to the Chumby at once: the iPhone's own alarms move alongside it, never before it. They have moved
        // before what the Chumby answered is told to them, below.)
        async let moved: Void = RingBackup.press(alarm, stop: true)
        let out = await RingDesk.shared.press(.stop, at: rang)
        await shown
        await moved
        lastOut = out
        var said: String?
        // Gone only when the Chumby says it is quiet; else the keys are back, with why (RingOutcome.cardAfterStop). An
        // unconfirmed Stop may well have stopped it: the Mac ends the card when it sees so.
        let after = out.cardAfterStop
        if out == .past { await ChumbyRingCard.past(tie) } else if after.over { await ChumbyRingCard.over() } else { await ChumbyRingCard.change { $0.working = nil; $0.problem = after.problem } }
        if case .failed(let why) = out { said = why }
        let backup = await backupAfter(out, stop: true, name: name)
        // The report to the Mac goes on its own, never holding anything (gate, 11-18).
        Task.detached { await report(from, "stop", out, since: began, backup: backup) }
        switch out { case .confirmed, .nothingRinging: await ChumbyRingCard.handled(); default: break }
        return said
    }
    // A Snooze the Chumby confirmed in the last minute, its snooze still running on the card: a second Snooze is that one
    // again (a key pressed twice before the card redrew, or the notification's after the card's). 12-12: sent again it
    // found nothing ringing, and the card, snooze countdown and all, was ended.
    static func snoozeStands(_ now: Date = Date()) -> Bool {
        RingPress.snoozeStands(confirmedAt: RingDesk.confirmed(RingDesk.snoozedKey), cardAgain: ChumbyRingCard.again, now: now)
    }
    @discardableResult static func snooze(from: String = "card") async -> String? {
        let began = Date(), name = ChumbyRingCard.name
        if snoozeStands(began) {
            Task.detached { await ChumbyRingCard.diag(["from": from, "press": "snooze", "outcome": "already snoozed, not sent again", "ms": 0]) }
            return nil
        }
        let tie = RingSend.Tie(name: name, at: ChumbyRingCard.rang)
        async let shown: Void = ChumbyRingCard.change { $0.working = "Snoozing…"; $0.problem = nil; $0.beat = nil }
        if from != "alarm" { await RingBackup.press(stop: false) }   // (the alarm's own Snooze moves it: snoozeHere)
        let out = await RingDesk.shared.press(.snooze)
        await shown
        lastOut = out
        var said: String?
        switch out {
        case .confirmed(let until):
            // Until when: the Chumby's own time; failing that, this alarm's snooze length from now (9 minutes is the
            // Chumby's usual), and the Mac's next word carries the panel's time.
            let now = Date()
            await ChumbyRingCard.change { $0.working = RingPress.after(snooze: $0.working); $0.problem = nil; $0.snoozed = true; $0.until = until ?? now.addingTimeInterval(Double($0.snooze ?? 9) * 60).timeIntervalSince1970 }
        case .nothingRinging:
            // Nothing ringing because a snooze from another door just landed: the card keeps it; else the ring is over.
            if snoozeStands() { await ChumbyRingCard.change { $0.working = RingPress.after(snooze: $0.working); $0.problem = nil } } else { await ChumbyRingCard.over() }
        case .past: await ChumbyRingCard.past(tie)
        case .unconfirmed:
            await ChumbyRingCard.change { $0.working = RingPress.after(snooze: $0.working); $0.problem = "Sent. The Chumby hasn’t confirmed yet." }
        case .failed(let why):
            await ChumbyRingCard.change { $0.working = RingPress.after(snooze: $0.working); $0.problem = why == RingSend.cantSnooze ? why : "Didn’t snooze. Try again." }
            said = why
        }
        let backup = await backupAfter(out, stop: false, name: name)
        Task.detached { await report(from, "snooze", out, since: began, backup: backup) }
        if case .confirmed = out {
            await ChumbyRingCard.clearNotice()
            await ChumbyRingCard.handled()
        }
        return said
    }
}

// The card's two keys. They run in the app, woken behind the Lock Screen, never opening it. (Only iOS has such keys; the
// Mac's typecheck of these files reads them as plain intents.)
#if os(iOS)
typealias ChumbyRingKey = LiveActivityIntent
#else
typealias ChumbyRingKey = AppIntent
#endif
// Richard, 2026-11-18: "i dont want to have to unlock to stop an alarm". Said outright rather than left to the defaults:
// they run on a locked phone (alwaysAllowed) and only in the background (never bringing the app forward to the unlock).
struct ChumbyRingStopIntent: ChumbyRingKey {
    static var title: LocalizedStringResource = "Stop the alarm"
    static var description = IntentDescription("Stops the alarm that’s ringing or snoozing.")
    static var isDiscoverable = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    static var supportedModes: IntentModes { .background }
    // (answered within iOS's patience for a key; the press itself goes on for as long as the phone lets the app run)
    func perform() async throws -> some IntentResult { _ = await chumbyWithin(25) { await ChumbyRingActions.stop() }; return .result() }
}
// A touch on the Lock Screen card that misses both keys (Richard, 11-30: "have it so i dont need to unlock my phone to take
// action on the alarm"): it lands here and does nothing. Left to iOS, it opened the app, which on a locked phone asks for
// Face ID first, so a thumb a little off Stop got the unlock screen instead.
struct ChumbyRingCardIntent: ChumbyRingKey {
    static var title: LocalizedStringResource = "The ringing alarm"
    static var description = IntentDescription("Nothing: Stop and Snooze are the card’s keys.")
    static var isDiscoverable = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    static var supportedModes: IntentModes { .background }
    func perform() async throws -> some IntentResult { .result() }
}
struct ChumbyRingSnoozeIntent: ChumbyRingKey {
    static var title: LocalizedStringResource = "Snooze the alarm"
    static var description = IntentDescription("Snoozes the alarm that’s ringing.")
    static var isDiscoverable = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    static var supportedModes: IntentModes { .background }
    func perform() async throws -> some IntentResult { _ = await chumbyWithin(25) { await ChumbyRingActions.snooze() }; return .result() }
}
