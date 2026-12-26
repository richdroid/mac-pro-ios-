import AppIntents
import EventKit
import SwiftUI
#if canImport(BackgroundTasks) && os(iOS)
import BackgroundTasks
#endif
#if canImport(UIKit)
import UIKit
#endif

// Turns what's on this iPhone's calendar into real alarms on the Chumby, which then ring with or without the phone.
@MainActor
final class CalendarWake: ObservableObject {
    // What the calendar switch does, in one sentence wherever the switch is (Alarms and Calendar settings: designer, 11-11).
    static let what = "Rings before your first event."
    static let shared = CalendarWake()
    static let refreshID = "local.macpro.Chumby.calendar"
    nonisolated static let prefix = Alarm.calendarPrefix
    // The build's simulator shots, which have no calendar, show a sample plan in these.
    static let samplePoses: Set<String> = ["calendar", "calsettings", "shifts", "calday", "caldayedit", "caldayown", "template", "alarmsdemo", "calonce", "caldaylead", "caldayusual", "calpushes", "calaside", "caldayaside", "calasidefilm", "caldayasidefilm", "caldayback", "caldayskipped", "calskippedrow", "caldayplain", "caldaypast", "caldaymissing"]
    static var sample: Bool { samplePoses.contains(ChumbyModel.pose) }
    // The build's shots of a day taken by his own alarm (ruling 12-04): the sample plan, decided on the mock's real list.
    static var asidePose: Bool { ["calaside", "caldayaside", "calasidefilm", "caldayasidefilm", "caldayback", "caldayskipped", "calskippedrow", "caldayplain", "caldaypast"].contains(ChumbyModel.pose) }
    let store = EKEventStore()
    // A change here updates the Chumby a moment later, wherever it was made, so nothing waits for a page to close.
    @Published var rules: WakeRules { didSet { save(); if rules != oldValue { refreshPlan(); soon() } } }
    @Published var plan: [PlannedWake] = []
    @Published var allowed = EKEventStore.authorizationStatus(for: .event) == .fullAccess { didSet { if allowed != oldValue { calendarCache = nil } } }
    @Published var note: String?
    @Published var lastSync: Date?
    @Published private(set) var running = false
    // An update is on its way (gathering for a moment, or going), so the list isn't checked against the Chumby yet.
    @Published private(set) var queued = false
    private var again = false
    private var watching = false
    private var lastTry = Date.distantPast
    private var debounce: Task<Void, Never>?
    private var gathered = 0
    private var retry: Task<Void, Never>?
    // The app's own copy of the list, which a save here replaces, so the Alarms tab shows it at once.
    var saved: ((ChumbyState) -> Void)?

    init() {
        if let d = UserDefaults.standard.data(forKey: "wakeRules"), let r = try? JSONDecoder().decode(WakeRules.self, from: d) { rules = r } else { rules = WakeRules() }
        lastSync = UserDefaults.standard.object(forKey: "wakeSynced") as? Date
        if Self.sample { showSample() }
    }
    private func save() { if !Self.sample, let d = try? JSONEncoder().encode(rules) { UserDefaults.standard.set(d, forKey: "wakeRules") } }
    // The calendar alarms' settings as last chosen here, for alarms made before the Chumby keeps a set of its own.
    var storedSettings: Alarm? {
        get { UserDefaults.standard.data(forKey: "calendarAlarmSettings").flatMap { try? JSONDecoder().decode(Alarm.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "calendarAlarmSettings") }
    }
    // 12-25: a sound picked for the calendar alarms while the Chumby held none of them (between schedules) changed
    // nothing there, and the Chumby's older set then won everywhere: the row went back without a word and the next shift
    // rang with the old sound. Such a pick waits on the phone, is what the pages show, and goes to the Chumby as the
    // shared set with the next calendar alarm. Only then: otherwise the Chumby's own set comes first, as before.
    var pickWaits: Bool {
        get { UserDefaults.standard.bool(forKey: "calendarPickWaits") }
        set { UserDefaults.standard.set(newValue, forKey: "calendarPickWaits") }
    }
    func sharedSettings(_ s: ChumbyState) -> Alarm? { pickWaits ? (storedSettings ?? s.calTpl) : (s.calTpl ?? storedSettings) }
    private var samplePlan: [PlannedWake] = []
    func showSample() {
        rules.enabled = true; allowed = true
        let cal = Calendar.current, base = cal.startOfDay(for: Date())
        func shift(_ day: Int, _ hour: Int, _ title: String, work: Bool, lead: Int, short: String? = nil) -> PlannedWake {
            let start = cal.date(byAdding: .hour, value: day * 24 + hour, to: base) ?? base
            var w = PlannedWake(key: title + "\(day)", title: title, start: start, wake: start.addingTimeInterval(TimeInterval(-lead * 60)), lead: lead, isWork: work, shortNight: short)
            // the rule's own lead, as the real planner gives it (the day page's "· usual"; the Dentist sample has a place)
            w.ruleLead = work ? rules.workLead : rules.otherLead + rules.travelExtra
            return w
        }
        samplePlan = [shift(1, 18, "Shift", work: true, lead: 160), shift(2, 13, "Dentist", work: false, lead: 120), shift(3, 18, "Shift", work: true, lead: 160)]
        // The build's "after his alarm" shot: today's shift, its wake 40 minutes off, his alarm already rung (the mock's
        // precedencepast list holds the calendar alarm off at that minute, 30 minutes ago).
        if ChumbyModel.pose == "caldaypast" {
            let start = Date().addingTimeInterval(40 * 60 + 160 * 60)
            var w = PlannedWake(key: "Shift0", title: "Shift", start: start, wake: start.addingTimeInterval(-160 * 60), lead: 160, isWork: true)
            w.ruleLead = rules.workLead
            samplePlan.insert(w, at: 0)
        }
        plan = samplePlan
        lastSync = Date().addingTimeInterval(-240)
    }
    func enable() async {
        do {
            let ok = try await store.requestFullAccessToEvents()
            allowed = ok
            if ok { note = nil; startWatching(); rules.enabled = true } else { note = "Chumby can’t see your calendar. Allow it in Settings." }
        } catch { allowed = false; note = "Chumby can’t see your calendar. Allow it in Settings." }
    }
    var denied: Bool { !Self.sample && EKEventStore.authorizationStatus(for: .event) == .denied }
    // Read from the store once, and again only when the calendar database changes or access does. Calendar settings asked
    // for it four times a pass (the count, "of N", the check and the list), each a fresh read and sort, and passes come
    // with every sync's progress.
    var calendars: [EKCalendar] {
        guard allowed, !Self.sample else { return [] }
        if let c = calendarCache { return c }
        let c = store.calendars(for: .event).sorted { $0.title < $1.title }
        calendarCache = c
        return c
    }
    private var calendarCache: [EKCalendar]?
    func events() -> [CalEvent] {
        let now = Date()
        guard allowed, let end = Calendar.current.date(byAdding: .day, value: 9, to: now) else { return [] }
        // From a day back, so the night before can be seen.
        let from = now.addingTimeInterval(-86400)
        return store.events(matching: store.predicateForEvents(withStart: from, end: end, calendars: nil)).map { e in
            CalEvent(id: e.eventIdentifier ?? e.title ?? "", title: e.title ?? "Untitled", calendar: e.calendar?.title ?? "",
                     start: e.startDate, end: e.endDate, allDay: e.isAllDay, free: e.availability == .free,
                     declined: e.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } ?? false,
                     canceled: e.status == .canceled, hasLocation: !(e.location ?? "").isEmpty)
        }
    }
    func refreshPlan() {
        if Self.sample {
            plan = samplePlan
            for i in plan.indices {
                let k = plan[i].key, w = plan[i]
                plan[i].skipped = rules.skipped.contains(k)
                let lead = rules.leadOverrides[k] ?? w.lead
                plan[i].lead = lead; plan[i].wake = w.start.addingTimeInterval(TimeInterval(-lead * 60)); plan[i].exact = false
                if let at = rules.dayEdits[k]?.wakeAt, at < w.start.timeIntervalSince1970 {
                    plan[i].wake = Date(timeIntervalSince1970: at); plan[i].lead = Int((w.start.timeIntervalSince(plan[i].wake) / 60).rounded()); plan[i].exact = true
                }
                plan[i].label = rules.dayEdits[k]?.label.flatMap { $0.isEmpty ? nil : $0 }
                plan[i].own = rules.dayEdits[k]?.own
                plan[i].custom = rules.edited(k)
            }
            markAside()
            return
        }
        if allowed { plan = WakePlanner.plan(events(), rules: rules); markAside() }
    }
    // MARK: The day's own alarm (ruling 2026-12-04, DayPrecedence)
    // The Chumby's list as last read, so the plan shows which days an earlier alarm of his has taken.
    private var lastState: ChumbyState?
    private var lastAside: String?
    // The no-work defaults (NoWorkDefault), kept on this phone; nil until first chosen.
    static let defaultsKey = "chumbyNoWorkDefault"
    var defaults: Set<String> { NoWorkDefault.marks(stored: UserDefaults.standard.stringArray(forKey: Self.defaultsKey), alarms: lastState?.alarms) }
    // The list kept from the last run, at launch: the plan shows taken days at once, before the Chumby answers (gate 12-04:
    // a cold open showed the shift's wake on, then flipped). Nothing is sent from it.
    func prime(_ s: ChumbyState) { if lastState == nil { lastState = s; markAside() } }
    func isDefault(_ a: Alarm) -> Bool { defaults.contains(NoWorkDefault.id(a)) }
    // From the alarm's editor once saved: `was` as opened (nil for a new one), `now` as saved (nil when deleted).
    func markDefault(was: Alarm?, now: Alarm?, on: Bool) {
        var d = defaults
        let before = d
        if let was { d.remove(NoWorkDefault.id(was)) }
        if let now, on { d.insert(NoWorkDefault.id(now)) }
        guard d != before || UserDefaults.standard.stringArray(forKey: Self.defaultsKey) == nil else { return }
        UserDefaults.standard.set(Array(d).sorted(), forKey: Self.defaultsKey)
        objectWillChange.send()
        markAside(); soon()
    }
    func setDefault(_ a: Alarm, _ on: Bool) {
        var d = defaults
        if on { d.insert(NoWorkDefault.id(a)) } else { d.remove(NoWorkDefault.id(a)) }
        UserDefaults.standard.set(Array(d).sorted(), forKey: Self.defaultsKey)
        objectWillChange.send()
        markAside(); soon()
    }
    func aside(in s: ChumbyState) -> [String: StandAside] {
        guard rules.enabled else { return [:] }
        return DayPrecedence.decide(plan, alarms: s.alarms, skipped: s.skipped, rules: rules, defaults: defaults,
                                    now: s.chumbyNow ?? Date(), calendar: ChumbyClock.calendar, rings: DayPrecedence.ringTimes(s))
    }
    private func markAside() {
        guard let s = lastState, !Self.sample || Self.asidePose else { return }
        let a = aside(in: s)
        for i in plan.indices where plan[i].standsAside != a[plan[i].key] { plan[i].standsAside = a[plan[i].key] }
    }
    // Every reading of the Chumby's list: an alarm of his added, moved, switched off or deleted, or a skip, can change
    // which days stand aside, and the Chumby is then updated, once per change of that answer.
    func noteState(_ s: ChumbyState) {
        if Self.sample { if Self.asidePose { lastState = s; markAside() }; return }
        lastState = s
        // The first list read fixes the no-work default ("omg" every day, if there is one); after that only the editor's mark.
        if UserDefaults.standard.stringArray(forKey: Self.defaultsKey) == nil, !s.alarms.isEmpty {
            UserDefaults.standard.set(Array(NoWorkDefault.seeded(s.alarms)).sorted(), forKey: Self.defaultsKey)
        }
        guard allowed, rules.enabled else { return }
        markAside()
        let sig = aside(in: s).map { "\($0.key)@\(Int($0.value.at.timeIntervalSince1970))" }.sorted().joined(separator: ",")
        if lastAside != nil && lastAside != sig { soon() }
        lastAside = sig
        // 12-25: a wake held off with nothing taking its day is put right from any reading (the next opening, a wake in
        // the background), not only when the answer changes while the app watches.
        if !running, !queued, looseDays(in: s).contains(where: { $0.known }), Date().timeIntervalSince(looseTried) > 60 { looseTried = Date(); soon(0.3) }
    }
    // MARK: A shift day is never left with no alarm (12-25, HeldDay)
    // The holds this phone put on the Chumby ("minute + name"), kept two days past, so a wake held off by it can be told
    // from one he switched off or skipped himself.
    static let heldKey = "wakeHeld"
    static func heldMarks() -> Set<String> { Set(UserDefaults.standard.stringArray(forKey: heldKey) ?? []) }
    private static func noteHeld(_ wanted: [PlannedWake], aside: [String: StandAside], now: Date = Date()) {
        var list = UserDefaults.standard.stringArray(forKey: heldKey) ?? []
        for w in wanted { if let a = aside[w.key] { let k = HeldDay.mark(name: alarmName(w), heldAt: minutes(a.at)); if !list.contains(k) { list.append(k) } } }
        let floor = Int(now.timeIntervalSince1970 / 60) - 2 * 1440
        list = list.filter { k in Int(k.prefix { $0.isNumber }).map { $0 >= floor } ?? false }
        UserDefaults.standard.set(list, forKey: heldKey)
    }
    // What every save of his own alarms carries (AlarmWriter.companion): on the list about to be sent, a wake held off for
    // an alarm that no longer takes its day is switched back on, so no moment exists with nothing set for the shift.
    // `skipping`: decided as if this skip were already on the Chumby (the skip itself is a second request, sent after).
    func heldFix(skipping: SkippedAlarm? = nil) -> ((inout ChumbyState) -> [PlannedWake])? {
        guard allowed, rules.enabled, !Self.sample else { return nil }
        if plan.isEmpty { refreshPlan() }      // before Alarms has been opened the plan may not be worked out yet
        let wanted = plan.filter { !$0.skipped }
        guard !wanted.isEmpty else { return nil }
        let rulesNow = rules, storedMarks = UserDefaults.standard.stringArray(forKey: Self.defaultsKey), marks = Self.heldMarks(), cal = ChumbyClock.calendar
        return { s in
            let aside = DayPrecedence.decide(wanted, alarms: s.alarms, skipped: skipping ?? s.skipped, rules: rulesNow, defaults: NoWorkDefault.marks(stored: storedMarks, alarms: s.alarms),
                                             now: s.chumbyNow ?? Date(), calendar: cal, rings: DayPrecedence.ringTimes(s))
            return s.releaseHeld(wanted, aside: aside, marks: marks, dayStartHour: rulesNow.dayStartHour, calendar: cal)
        }
    }
    // The wakes held off on this list with nothing taking their day (see HeldDay.loose).
    func looseDays(in s: ChumbyState) -> [(wake: PlannedWake, index: Int, known: Bool)] {
        guard allowed, rules.enabled, !Self.sample else { return [] }
        return HeldDay.loose(plan.filter { !$0.skipped }, in: s, aside: aside(in: s), marks: Self.heldMarks(), dayStartHour: rules.dayStartHour, calendar: ChumbyClock.calendar)
    }
    // A shift day found with its wake held off and nothing taking the day (the second request never went: the phone was
    // locked, the line dropped): the update is sent now, and again a minute later for as long as it stays so.
    private var looseTried = Date.distantPast
    // The day's row brings back a wake the day's switch keeps (ringAnyway): for the skip that failed after its wake went on.
    func ringBoth(_ key: String) { if !rules.ringAnyway.contains(key) { rules.ringAnyway.insert(key) } }
    // The app is kept awake for the update (the last step of a change he has already seen answered): a locked phone
    // otherwise stops it within seconds.
    #if canImport(UIKit)
    private var awake = UIBackgroundTaskIdentifier.invalid
    #endif
    private func stayAwake() {
        #if canImport(UIKit)
        guard awake == .invalid else { return }
        // (ended before the handler returns, as iOS asks, and whether or not this object is still there)
        var id = UIBackgroundTaskIdentifier.invalid
        id = UIApplication.shared.beginBackgroundTask(withName: "Chumby calendar update") { [weak self] in
            MainActor.assumeIsolated {
                if let self, self.awake == id { self.awake = .invalid }
                if id != .invalid { UIApplication.shared.endBackgroundTask(id); id = .invalid }
            }
        }
        awake = id
        #endif
    }
    private func mayRest() {
        #if canImport(UIKit)
        if awake != .invalid { UIApplication.shared.endBackgroundTask(awake); awake = .invalid }
        #endif
    }
    // The alarm of his that takes the day, or would if he hadn't skipped it by hand or brought the wake back.
    func taker(_ item: PlannedWake, in s: ChumbyState) -> StandAside? {
        var r = rules; r.ringAnyway.remove(item.key)
        var w = item; w.skipped = false
        return DayPrecedence.decide([w], alarms: s.alarms, skipped: s.skipped, rules: r, defaults: defaults,
                                    now: s.chumbyNow ?? Date(), calendar: ChumbyClock.calendar, rings: DayPrecedence.ringTimes(s))[item.key]
    }
    // The alarm that would take the day had he not brought the calendar wake back (for the note under the row).
    func wouldTake(_ item: PlannedWake, in s: ChumbyState) -> StandAside? {
        rules.ringAnyway.contains(item.key) && !item.skipped ? taker(item, in: s) : nil
    }
    // The day's one switch (gate 12-04: the switch alone): on, the calendar wake rings, whatever skipped it (his own skip
    // goes, and an earlier alarm of his rings beside it); off, a day brought back goes back to his earlier alarm, any other
    // day is skipped by hand.
    func setRings(_ item: PlannedWake, _ on: Bool, in s: ChumbyState) {
        let r = DayPrecedence.switched(rules, key: item.key, on: on, taken: taker(item, in: s) != nil)
        if r != rules { rules = r }
    }
    // Calendar changes come in bursts, so they're gathered for a moment first.
    func startWatching() {
        guard !watching, !Self.sample else { return }
        watching = true
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { _ in
            Task { @MainActor in CalendarWake.shared.calendarCache = nil; CalendarWake.shared.refreshPlan(); CalendarWake.shared.soon(3) }
        }
    }
    func soon(_ seconds: Double = 1.5) {
        guard !Self.sample else { return }
        queued = true
        stayAwake()
        debounce?.cancel()
        gathered += 1
        let mine = gathered
        debounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled, self?.gathered == mine { await self?.sync() }
        }
    }
    // Coming back to the app: an update if the last try was a while ago, never on every visit to a tab.
    func syncIfDue() {
        guard rules.enabled, Date().timeIntervalSince(lastTry) > 300 else { return }
        Task { await sync() }
    }
    func toggleSkip(_ item: PlannedWake) {
        if rules.skipped.contains(item.key) { rules.skipped.remove(item.key) } else { rules.skipped.insert(item.key) }
    }
    func offTheCalendar(_ s: ChumbyState) -> [Alarm] { s.alarms.filter { !$0.isCalendar && !$0.isPlaceholder } }
    // Other alarms that will ring before this one that day. With calendar days skipping the repeating ones, only a
    // one-off still rings, so only those are worth a word.
    func alsoRinging(_ item: PlannedWake, in s: ChumbyState) -> String? {
        let cal = Calendar.current
        let skipping = (s.calOverride ?? 0) != 0
        let names = offTheCalendar(s).compactMap { a -> String? in
            guard a.name != "Catch-up", !(skipping && a.when != "once"), let d = a.nextFire(after: item.wake.addingTimeInterval(-8 * 3600)), d < item.wake, cal.isDate(d, inSameDayAs: item.wake) else { return nil }
            return (a.name.isEmpty ? "Another alarm" : a.name) + " at " + d.formatted(date: .omitted, time: .shortened)
        }
        return names.first
    }
    nonisolated static func minutes(_ d: Date) -> String { WakePlanner.minutes(d) }
    // A day's own label, when it has one, names its alarm on the Chumby in place of the event's title.
    nonisolated static func alarmName(_ w: PlannedWake) -> String { alarmName(title: w.shown) }
    nonisolated static func alarmName(title: String) -> String { WakePlanner.alarmName(title: title) }
    // Whether the Chumby really holds what the plan says, so the list never shows the phone's plan as if it were set.
    enum OnDevice { case set, missing, stillOn }
    func onDevice(_ item: PlannedWake, in s: ChumbyState) -> OnDevice {
        if let a = item.standsAside, !item.skipped, rules.enabled {
            let held = s.alarms.contains { !$0.isOn && $0.name == Self.alarmName(item) && $0.time == Self.minutes(a.at) }
            return held ? .set : .missing
        }
        let there = s.alarms.contains { $0.isOn && $0.name == Self.alarmName(item) && $0.time == Self.minutes(item.wake) }
        if item.skipped || !rules.enabled { return there ? .stillOn : .set }
        return there ? .set : .missing
    }
    // Calendar alarms on the Chumby that the plan no longer wants: still ringing, and shown so they can be removed.
    func strays(in s: ChumbyState) -> [Alarm] {
        let wanted = Set((rules.enabled && allowed ? plan.filter { !$0.skipped } : []).map { Self.minutes($0.wake) + Self.alarmName($0) })
        return s.alarms.filter { $0.isCalendar && $0.isOn && $0.nextFire() != nil && !wanted.contains($0.time + $0.name) }
    }

    // Reads the list fresh, changes only its own alarms, and saves only if something's different, because a save restarts
    // the Chumby's panel. Returns what happened, for Shortcuts.
    @discardableResult
    func sync() async -> String {
        if Self.sample { return "" }
        // A change made while one is going (two skips in a row, say) runs straight after it rather than being lost.
        guard !running else { again = true; return "Updating after the one in progress." }
        // 12-25: a skip of the alarm that took a shift day is in two requests. An update between them would read a list
        // where that alarm still takes the day and hold the shift's wake off again; it waits for the skip's answer.
        guard gate.mayRun() else { return "Updating once the skip is answered." }
        running = true
        // (12-25: an update still gathering when this one starts would only run it all again: this one reads the same
        // rules. Passed over by number, never cancelled: this update may be running inside that very task.)
        gathered += 1
        stayAwake()
        defer { running = false; queued = false; mayRest() }
        var result = await syncOnce()
        while again { again = false; if gate.mayRun() { result = await syncOnce() } }
        return result
    }
    private var gate = UpdateGate()
    // No update from here until `resumeUpdates`; one already going is waited out first (it may yet save).
    func pauseUpdates() async {
        gate.hold()
        while running { try? await Task.sleep(nanoseconds: 100_000_000) }
    }
    func resumeUpdates() { if gate.release() { soon(0.3) } }
    private func syncOnce() async -> String {
        lastTry = Date()
        retry?.cancel()
        allowed = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        guard allowed else { return "Chumby can’t see your calendar." }
        // One reading of the calendar for both the plan and the check on what's already set, so they can't disagree.
        let evs = events()
        plan = WakePlanner.plan(evs, rules: rules)
        markAside()
        let wanted = rules.enabled ? plan.filter { !$0.skipped } : []
        let on = rules.enabled
        // Which days an earlier alarm of his takes, decided again from the list as read fresh for this save.
        let rulesNow = rules, storedMarks = UserDefaults.standard.stringArray(forKey: Self.defaultsKey)
        let decide: (ChumbyState) -> [String: StandAside] = { s in
            on ? DayPrecedence.decide(wanted, alarms: s.alarms, skipped: s.skipped, rules: rulesNow, defaults: NoWorkDefault.marks(stored: storedMarks, alarms: s.alarms),
                                      now: s.chumbyNow ?? Date(), calendar: ChumbyClock.calendar, rings: DayPrecedence.ringTimes(s)) : [:]
        }
        // Whether a rule was changed by hand since the last update that went through (see CalendarKeep).
        let signature = WakePlanner.signature(rules)
        let synced = UserDefaults.standard.string(forKey: "wakeRulesSynced")
        // Every time a day's own time puts on the Chumby is remembered (a few days), so once that day is moved again or
        // sent back to the calendar's time, the old copy goes rather than ringing beside the new one.
        let placed = Self.notePlaced(wanted)
        let keep = CalendarKeep(plan: plan, events: evs, labels: rules.dayEdits.compactMapValues { $0.label },
                                off: !on, rulesChanged: synced != nil && synced != signature, placed: placed)
        let stored = storedSettings, waits = pickWaits
        do {
            // The same careful save as everything else: read fresh, change only the calendar's alarms, never under a
            // ringing alarm. The first time, the settings chosen here become the Chumby's set for every calendar alarm after.
            let r = try await chumbyTry { api in
                try await AlarmWriter.shared.edit(api, quiet: true, template: { s in (s.calTpl == nil || waits) && stored != nil && s.alarms.contains { $0.isCalendar } }, planned: { s in
                    // A calendar that came back with nothing at all, while the Chumby holds wakes from it: far likelier a
                    // phone that couldn't read it (locked, access lapsed) than a calendar truly emptied. Nothing is sent.
                    if on, evs.isEmpty, s.alarms.contains(where: { $0.isCalendar && $0.isOn && $0.nextFire(after: s.chumbyNow ?? Date()) != nil }) {
                        throw ChumbyError.refused("Couldn’t read the calendar, so its alarms were left as they are. Pull down to try again.")
                    }
                    // (a pick that waits makes the wakes differ from the Chumby's by their sound alone: sent with them)
                    if waits, let stored { for i in s.alarms.indices where s.alarms[i].isCalendar && !s.alarms[i].isOwn && s.alarms[i].isOn { s.alarms[i].takeSettings(from: stored) } }
                    return s.applyCalendar(wanted, settings: waits ? (stored ?? s.calTpl) : (s.calTpl ?? stored), keep: keep, aside: decide(s))
                })
            }
            if r.saved { saved?(r.state) }
            if waits, r.saved, r.state.alarms.contains(where: { $0.isCalendar && !$0.isOwn }) { pickWaits = false }
            // the holds now on the Chumby, remembered as this phone's own (HeldDay)
            Self.noteHeld(wanted, aside: decide(r.state))
            noteState(r.state)
            lastSync = Date()
            UserDefaults.standard.set(lastSync, forKey: "wakeSynced")
            UserDefaults.standard.set(signature, forKey: "wakeRulesSynced")
            note = nil
            let said = !r.saved ? "Already up to date." : wanted.isEmpty ? "No calendar alarms needed." : "Updated \(wanted.count) calendar alarm\(wanted.count == 1 ? "" : "s")."
            report(said, saved: r.saved, ok: true, events: evs, wanted: wanted, aside: decide(r.state))
            return said
        } catch ChumbyError.waiting(let why) {
            note = "Holding the update: \(why). Trying again in 30 seconds."
            tryAgain(after: 30)
            report("Waiting: \(why).", saved: false, ok: false, events: evs, wanted: wanted, aside: [:])
            return "Waiting: \(why)."
        } catch ChumbyError.refused(let why) {
            // The safety net kept an alarm that's about to ring. Nothing was sent; the next calendar change or visit tries again.
            note = why
            report(why, saved: false, ok: false, events: evs, wanted: wanted, aside: [:])
            return why
        } catch {
            let why = AlarmWriter.explain(error)
            note = "\(why) Trying again in a minute."
            tryAgain(after: 60)
            report(why, saved: false, ok: false, events: evs, wanted: wanted, aside: [:])
            return why
        }
    }
    // 12-16 (Richard: "the calendar sync via chumby doesnt really work rn"): the Mac is told how each update went, so its
    // check of the coming week (push.js calendarWake) agrees with this plan rather than waking the phone every three hours
    // for a shift this plan covers on purpose. `wakes`: the wake-ups wanted on the Chumby; `off`: the start of every event
    // of the coming week that has no wake of its own here, on purpose (a later event of a day already woken for, a day
    // switched off, a day an earlier alarm of his takes). The words are the same ones Shortcuts gets.
    private func report(_ result: String, saved: Bool, ok: Bool, events evs: [CalEvent], wanted: [PlannedWake], aside: [String: StandAside]) {
        let woken = Set(wanted.filter { aside[$0.key] == nil }.map(\.key))
        let off = WakePlanner.leftAlone(evs, rules: rules, woken: woken)
        let wakes = wanted.filter { aside[$0.key] == nil }.map { Int($0.wake.timeIntervalSince1970) }
        Task { await ChumbyNotify.shared.tellMac(["kind": "cal-report", "result": result, "saved": saved, "ok": ok, "wakes": wakes, "off": off]) }
    }
    private func tryAgain(after seconds: Double) {
        retry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled { await self?.sync() }
        }
    }
    #if os(iOS)
    func scheduleRefresh() {
        guard rules.enabled else { return }
        let r = BGAppRefreshTaskRequest(identifier: Self.refreshID)
        r.earliestBeginDate = Date().addingTimeInterval(4 * 3600)
        try? BGTaskScheduler.shared.submit(r)
    }
    #endif
}

extension CalendarWake {
    // The event a calendar alarm ringing at `at` wakes for, with the event's own time: "Shift at 6:00 PM" (11-24: the
    // wake time alone left him working out when the thing itself starts). Nil when the plan doesn't have that day.
    func eventLine(name: String, at: Date) -> String? {
        guard name.hasPrefix(Alarm.calendarPrefix), let d = plan.first(where: { Self.alarmName($0) == name && abs($0.wake.timeIntervalSince(at)) < 60 }) else { return nil }
        return "\(d.shown) at \(d.start.formatted(date: .omitted, time: .shortened))"
    }
    // The times days' own times have put on the Chumby ("minutes" + name), with `wanted`'s added, kept two days past.
    static func notePlaced(_ wanted: [PlannedWake], now: Date = Date()) -> Set<String> {
        let key = "wakePlaced"
        var list = UserDefaults.standard.stringArray(forKey: key) ?? []
        for w in wanted where w.exact { let k = WakePlanner.minutes(w.wake) + WakePlanner.alarmName(w); if !list.contains(k) { list.append(k) } }
        let floor = Int(now.timeIntervalSince1970 / 60) - 2 * 1440
        list = list.filter { k in Int(k.prefix { $0.isNumber }).map { $0 >= floor } ?? false }
        UserDefaults.standard.set(list, forKey: key)
        return Set(list)
    }
    // "Just this once" for a calendar day: the day's own time, and its own sound when it differs from what the Chumby
    // holds for it, saved by the calendar's own update, so the day's one alarm moves in one save. CalendarKeep counts an
    // edited day as the user's call, and the save carries force=1 for the old time it drops, which the Chumby accepts
    // for a calendar alarm due today. Nil once it's on the Chumby; otherwise why not (the update's own note).
    func moveDay(_ item: PlannedWake, to at: Date, settings: Alarm, current: Alarm?) async -> String? {
        guard at < item.start else { return "Pick a time before it starts." }
        guard at.timeIntervalSinceNow >= 120 else { return "That’s too soon to set. Pick a later time." }
        func sound(_ a: Alarm) -> String { [a.type, a.arg, a.param, a.param_description, a.duration, a.snooze, a.auto_dismiss, a.action, a.action_param].joined(separator: "\u{1}") }
        var e = rules.dayEdits[item.key] ?? DayEdit()
        // Set at the calendar's own time ("Usual"), the day's time is let go, so it follows the calendar again.
        e.wakeAt = item.usualWake.map { abs($0.timeIntervalSince(at)) < 60 } == true ? nil : at.timeIntervalSince1970
        if let current, sound(settings) != sound(current) { var own = e.own ?? Alarm(); own.takeSettings(from: settings); e.own = own }
        rules.dayEdits[item.key] = e.isEmpty ? nil : e
        note = nil
        _ = await sync()
        return note
    }
}

struct ChumbyCalendarIntent: AppIntent {
    static var title: LocalizedStringResource = "Update Chumby Alarms from Calendar"
    static var description = IntentDescription("Sets the Chumby’s alarms from your calendar. Run this from an automation to keep them current.")
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(stringLiteral: await CalendarWake.shared.sync()))
    }
}

// Non-breaking spaces, so "2 h 40 min" never splits across lines.
// How long before an event: a menu of the usual lengths, as iOS's own Calendar asks for an alert or travel time (Richard,
// 11-24: "changing calendar time doesn't feel stock"; a 5-minute Stepper took dozens of taps to go from 30 min to 2 h).
// A length saved before that isn't one of them stays on the menu, in its place.
// The rule's own default and the value the page opened with stay on the menu too (gate 11-26: his default 2 h 40 min went
// once he tried 2 h 30, with no way back), and `usual` marks the length that puts a day back to the rule.
enum LeadChoices {
    static let usual = [15, 20, 30, 45, 60, 75, 90, 105, 120, 150, 180, 240, 300, 360]
    static func with(_ v: Int, keep: [Int] = []) -> [Int] { Array(Set(usual + keep + [v])).filter { $0 > 0 }.sorted() }
}
struct LeadPicker: View {
    let title: String
    var note: String? = nil
    var suffix = ""
    var keep: [Int] = []
    var usual: Int? = nil
    @Binding var value: Int
    @State private var opened: Int?
    // The system's own menu row, laid out by iOS: its name (and the note under it) at the start, the value and the
    // chevrons at the end, as in Settings and Calendar (Richard, 11-24: "changing calendar time doesn't feel stock"). It
    // was a name of our own laid beside a picker with its label hidden, and a tick of our own played on each pick, which
    // no system menu does.
    var body: some View {
        Picker(selection: $value) {
            ForEach(LeadChoices.with(value, keep: keep + (opened.map { [$0] } ?? [])), id: \.self) {
                Text(leadText($0) + suffix + ($0 == usual ? " · usual" : "")).monospacedDigit().tag($0)
            }
        } label: {
            // The note under the name in the other rows' note style: given to the menu bare, iOS drew it in the name's own
            // colour and size ("Rings at 4:00 PM" read as a second title, gate 2 on chumby-fix-1127).
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let note { Text(note).font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
            }
        }
        .pickerStyle(.menu)
        .onAppear { if opened == nil { opened = value } }
    }
}
func leadText(_ m: Int) -> String { m % 60 == 0 ? "\(m / 60)\u{00A0}h" : m < 60 ? "\(m)\u{00A0}min" : "\(m / 60)\u{00A0}h\u{00A0}\(m % 60)\u{00A0}min" }

// For Calendars access turned off in Settings: the one place it can be turned back on.
struct OpenSettingsButton: View {
    @Environment(\.openURL) private var openURL
    var body: some View {
        #if canImport(UIKit)
        Button("Open Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) } }.foregroundStyle(.tint)
        #else
        EmptyView()
        #endif
    }
}

// MARK: - Calendar settings
// The sections themselves, so they can be a page of their own folded or fill the right pane open.
struct CalendarSettingsSections: View {
    @EnvironmentObject var model: ChumbyModel
    @ObservedObject private var wake = CalendarWake.shared
    @State private var showCalendars = false
    func leadRow(_ label: String, _ value: Binding<Int>, _ standard: Int) -> some View { LeadPicker(title: label, keep: [standard], value: value).findSpot(label.lowercased()) }
    var body: some View {
        let calendars = wake.calendars
        let included = calendars.filter { !wake.rules.excludedCalendars.contains($0.title) }.count
        Group {
            Section {
                Toggle(isOn: $wake.rules.enabled) { TwoLine("Wake me from my calendar", CalendarWake.what) }
                    .padding(.trailing, 2)
                    .soloCard()
            }
            // 12-16 (Richard: "the calendar sync via chumby doesnt really work rn"): what the Chumby holds from the calendar,
            // when it was last checked, and a way to send it now. The day rows on Alarms say which wake is missing.
            if wake.rules.enabled && wake.allowed { Section { CalendarSyncRow() } }
            // His job's weekly spreadsheet, put on his Calendar by the Mac (12-11).
            ShiftImportSection()
            Section {
                leadRow("Work", $wake.rules.workLead, WakeRules().workLead)
                leadRow("Anything else", $wake.rules.otherLead, WakeRules().otherLead)
                leadRow("Extra for a location", $wake.rules.travelExtra, WakeRules().travelExtra)
            } header: { SectionHead(icon: "clock", text: "Awake before it starts") }
            Section {
                CalendarSoundRow(autoOpen: ChumbyModel.pose == "template")
            } header: { SectionHead(icon: "music.note", text: "How they ring") }
            // Only on a Chumby that knows how.
            if let on = model.state.calOverride {
                Section {
                    Toggle(isOn: Binding(get: { on == 1 }, set: { v in Task { await model.setCalendarOverride(v) } })) {
                        TwoLine("Calendar days skip my other alarms", on == 1 ? "On a day your calendar wakes you, your repeating alarms stay quiet. They ring as usual the day after."
                                : "Your repeating alarms ring as usual, even on days your calendar wakes you.")
                    }
                    .padding(.trailing, 2)
                    .soloCard(on: model.failed("calover") == nil)
                    if let f = model.failed("calover") { FailNote(text: f) }
                } header: { SectionHead(icon: "bell.slash.fill", text: "Skipping other alarms") }
            }
            Section {
                WordsGroup(title: "Counts as work", words: $wake.rules.workWords)
                WordsGroup(title: "Never wake for", words: $wake.rules.ignoreWords)
                WordsGroup(title: "Days off", words: $wake.rules.offWords)
            } header: { SectionHead(icon: "text.quote", text: "Words in titles") }
            if !calendars.isEmpty {
                Section {
                    // Closed to begin with: it's set once and rarely looked at again.
                    DisclosureGroup("Calendars · \(included) of \(calendars.count)", isExpanded: $showCalendars) {
                        ForEach(calendars, id: \.calendarIdentifier) { c in
                            let on = !wake.rules.excludedCalendars.contains(c.title)
                            HStack(spacing: 10) {
                                Text(c.title).lineLimit(1).opacity(on ? 1 : 0.5)
                                if on { WorkBadge(on: wake.rules.workCalendars.contains(c.title)) {
                                    if wake.rules.workCalendars.contains(c.title) { wake.rules.workCalendars.remove(c.title) } else { wake.rules.workCalendars.insert(c.title) }
                                } }
                                Spacer(minLength: 12)
                                Toggle(c.title, isOn: Binding(get: { on }, set: { v in
                                    if v { wake.rules.excludedCalendars.remove(c.title) } else { wake.rules.excludedCalendars.insert(c.title) }
                                })).labelsHidden()
                            }
                        }
                    }
                } footer: { if showCalendars { SectionFoot("Tap Work on a calendar to count everything in it as work.") } }
            }
        }
    }
}
// The calendar's sync, said plainly: "4 wake-ups on the Chumby · checked 3 min ago", "Updating…", or what went wrong,
// with Sync now. The count is what the Chumby really holds of this week's plan, read from its list, not what was sent.
struct CalendarSyncRow: View {
    @EnvironmentObject var model: ChumbyModel
    @ObservedObject private var wake = CalendarWake.shared
    @State private var pressed = false
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            let wanted = wake.plan.filter { !$0.skipped && $0.standsAside == nil }
            // the build's sample plan has no Chumby behind it: shown as held
            let held = CalendarWake.sample ? wanted.count : model.stateConfirmed ? wanted.filter { wake.onDevice($0, in: model.deviceState) == .set }.count : nil
            let busy = wake.running || wake.queued || pressed
            let line: String = {
                if busy { return "Updating the Chumby…" }
                if let n = wake.note { return n }
                // never what the plan wants as if the Chumby held it (gate 12-16): unread, it says so
                guard let held else { return "Checking the Chumby…" }
                let count = held == wanted.count ? (held == 1 ? "1 wake-up" : "\(held) wake-ups") + " this week" : "\(held) of \(wanted.count) wake-ups this week"
                guard let t = wake.lastSync else { return count + " · not sent yet" }
                return count + " · checked " + PinnedSection.ago(t, now: ctx.date).lowercased()
            }()
            // Too long for one line, it breaks before "checked" with no dot left hanging (gate B, 12-17).
            let parts = line.components(separatedBy: " · ")
            HStack(spacing: 12) {
                ViewThatFits(in: .horizontal) {
                    TwoLine("On the Chumby", line).fixedSize(horizontal: true, vertical: false)
                    TwoLine("On the Chumby", parts.joined(separator: "\n"))
                }
                    .contentTransition(.opacity)
                    .animation(.easeOut(duration: 0.2), value: line)
                Spacer(minLength: 8)
                Button(busy ? "Syncing…" : "Sync now") {
                    model.tick()
                    pressed = true
                    Task { _ = await wake.sync(); pressed = false }
                }
                .buttonStyle(.borderless).font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                .disabled(busy)
            }
            .padding(.trailing, 2)
        }
        // On the TimelineView, not inside it, so the list row's own glass is cleared and this is one card on the page's
        // edges, not a card inside a card (gate B, 12-17).
        .soloCard()
    }
}
// A small tag that says a calendar's events are all work, and switches it.
struct WorkBadge: View {
    let on: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text("Work").font(.footnote.weight(.semibold))
                .padding(.horizontal, 9).padding(.vertical, 3)
                .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
                .background { Capsule().fill(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear)) }
                .overlay { Capsule().stroke(.tint, lineWidth: 1) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Everything here is work").accessibilityValue(on ? "On" : "Off")
    }
}
// One list of words, folded away: each its own row, swiped away to remove, and a box at the foot to add one.
struct WordsGroup: View {
    let title: String
    @Binding var words: [String]
    @State private var adding = ""
    @State private var open = false
    func add() {
        let w = adding.trimmingCharacters(in: .whitespaces)
        if !w.isEmpty && !words.contains(where: { $0.caseInsensitiveCompare(w) == .orderedSame }) { words.append(w) }
        adding = ""
    }
    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            // Taken out with the mark beside it, never a swipe that slides the word off its card.
            ForEach(words, id: \.self) { w in
                HStack {
                    Text(w)
                    Spacer(minLength: 8)
                    RowRemove(label: "Remove \(w)", icon: "xmark.circle.fill") { words.removeAll { $0 == w } }
                }
            }
            TextField("Add a word", text: $adding).autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.done).onSubmit(add)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(words.isEmpty ? "None" : words.joined(separator: ", ")).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .onChange(of: open) { _, o in if !o { add() } }
    }
}
// Folded, and open in portrait, its own page pushed over Alarms, with the system's Back (laid out by iOS the Duo's
// way); open in landscape its sections fill the right pane (AlarmsTab).
struct CalendarWakeSettings: View {
    @EnvironmentObject var model: ChumbyModel
    var body: some View {
        List { PageTitle("Calendar settings"); CalendarSettingsSections().listRowBackground(GlassRow()) }
            .pushedPage("settings", title: "Calendar settings")
    }
}
// A calendar day pushed over Alarms (folded, and open in portrait): the day's own settings, with the system's Back.
struct CalendarDayPage: View {
    @EnvironmentObject var model: ChumbyModel
    let key: String
    var body: some View {
        CalendarDaySheet(key: key, pushed: true)
            .pushedPage("day", title: CalendarWake.shared.plan.first { $0.key == key }.map { $0.wake.formatted(.dateTime.weekday(.wide)) } ?? "Calendar")
    }
}
extension View {
    // A page pushed over a tab. Its name is its own first row (PageTitle), in the tabs' face and at their height, and
    // the system's bar holds only Back, which iOS lays out the Duo's way (the top of the side strip folded, the bar
    // along the top open in portrait). The system's large title is not used: a tab's own bar is hidden, so on Back the
    // bar went with it, and the title was cut out of the page before the slide began and its band closed up under the
    // rows as they went (CI bx, alarmsdemo 11.80 s and 15.58 s; Richard, 2026-11-10: "weird resizing issues at times
    // when going back on a screen from another"). The Mac Pro app's pushed pages are named the same way (pushedTitle).
    // Its name still goes to the system (Back and the long press on Back read it), with no title drawn in the bar.
    func pushedPage(_ name: String, title: String) -> some View { modifier(PushedPage(name: name, title: title)) }
}
private struct PushedPage: ViewModifier {
    let name: String
    let title: String
    @Environment(\.horizontalSizeClass) private var size
    func body(content: Content) -> some View {
        content
            .seaList()
            // A field on a pushed page (Calendar settings' words, a day's label) rests above the fade while it is typed in.
            .typingPad()
            // Open in portrait the status bar and Back have the top to themselves, so the list's own top margin is left
            // off there, as on the tabs (TwoPane).
            .contentMargins(.top, size == .regular ? 0 : nil, for: .scrollContent)
            // Open in portrait the tab bar runs along the foot under this page too: its rows fade out above the bar, as a
            // tab's do, never reading through it (build 204: "Never wake for…" beside the bar).
            .modifier(TabBarFade(top: size == .regular))
            .overSea()
            .pageLog(name)
            .navigationTitle(title)
            .toolbar(removing: .title)
            .toolbar(.visible, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            // No title in the bar: a text item there forces a horizontal bar across the top even where the Duo puts
            // controls on the side, leaving Back alone on the strip (Richard, 2026-11-09: "the back button looks off …
            // not iphone duo").
            .navigationTitle("").navigationBarTitleDisplayMode(.inline)
    }
}

// Whether the Chumby has this day as the page shows it (12-25): the page said when it rings at the touch and for
// good, while the Chumby still held the old time; a failure showed only back on Alarms. Nothing when it has it.
struct DayOnChumby: View {
    @EnvironmentObject var model: ChumbyModel
    @ObservedObject private var wake = CalendarWake.shared
    let item: PlannedWake
    var body: some View {
        // ("caldaymissing": the build's shot of a day the Chumby doesn't hold, on the sample plan)
        if !CalendarWake.sample || ChumbyModel.pose == "caldaymissing" {
            if wake.running || wake.queued {
                RowNote(icon: "arrow.triangle.2.circlepath", text: "Updating the Chumby…", color: .secondary)
            } else if model.stateConfirmed {
                switch wake.onDevice(item, in: model.deviceState) {
                case .set: EmptyView()
                case .missing:
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            RowNote(icon: "exclamationmark.circle.fill", text: "Not on the Chumby yet")
                            Text("·").foregroundStyle(.secondary)
                            Button("Retry") { model.tick(); Task { await wake.sync() } }.buttonStyle(.borderless).font(.subheadline.weight(.semibold))
                        }
                        if let n = wake.note { Text(n).font(.subheadline).foregroundStyle(.secondary) }
                    }
                case .stillOn: RowNote(icon: "exclamationmark.circle.fill", text: "Still on the Chumby; it’ll ring")
                }
            }
        }
    }
}

// MARK: - One calendar day
// A calendar alarm opened: its event, and for that day alone its wake-up (how long before, or a set time), its label,
// whether it rings, and another sound or snooze; then how every calendar alarm sounds. Nothing here changes another day.
struct CalendarDaySheet: View {
    @EnvironmentObject var model: ChumbyModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openCalendarSettings) private var openCalendarSettings
    @ObservedObject private var wake = CalendarWake.shared
    @Environment(\.colorScheme) private var scheme
    // Folded: measured on first layout, a first guess until then.
    @State private var fit: CGFloat = 520
    @State private var detent: PresentationDetent = .height(520)
    @State private var openedAt = Date()
    @State private var labelText = ""
    @State private var problem: String?
    @State private var undoing = false
    @State private var ownSound = SoundChoice()
    @State private var ownAlarm = Alarm()
    @State private var ownBase: SoundChoice?
    let key: String
    // Pushed over Alarms (CalendarDayPage): the system's Back closes it, so it has no Done of its own.
    var pushed = false
    var item: PlannedWake? { wake.plan.first { $0.key == key } }
    var title: String { item.map { $0.wake.formatted(.dateTime.weekday(.wide)) } ?? "Calendar" }
    var edit: DayEdit { wake.rules.dayEdits[key] ?? DayEdit() }
    // One change to this day's own settings; an edit left with nothing in it is dropped, so the day is plainly usual again.
    func setEdit(_ change: (inout DayEdit) -> Void) {
        var e = edit
        change(&e)
        wake.rules.dayEdits[key] = e.isEmpty ? nil : e
    }
    func commitLabel() {
        let l = String(labelText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30))
        guard l != (edit.label ?? "") else { return }
        setEdit { $0.label = l.isEmpty ? nil : l }
    }
    // A time on the clock, put on the last such time before the event starts, and never one already gone.
    func setExact(_ d: Date, for item: PlannedWake) {
        let cal = Calendar.current, c = cal.dateComponents([.hour, .minute], from: d)
        guard var t = cal.date(bySettingHour: c.hour ?? 0, minute: c.minute ?? 0, second: 0, of: item.start) else { return }
        if t >= item.start { t = cal.date(byAdding: .day, value: -1, to: t) ?? t }
        guard t > Date().addingTimeInterval(60) else { problem = "That time has already gone. Pick a later one."; return }
        problem = nil
        setEdit { $0.wakeAt = t.timeIntervalSince1970 }
    }
    func useUsual(_ item: PlannedWake) {
        wake.rules.leadOverrides[key] = nil
        wake.rules.dayEdits[key] = nil
        labelText = ""; problem = nil
        loadOwn()
        if model.state.justOnce(for: item) != nil { undo() }
    }
    func undo() {
        undoing = true
        Task { problem = await model.undoJustOnce(); undoing = false }
    }
    @ViewBuilder var sections: some View {
        if let item {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.shown).font(.custom("Trebuchet MS", size: 24).weight(.bold))
                    if item.label != nil { Text("“\(item.title)” on your calendar").foregroundStyle(.secondary).lineLimit(1) }
                    Text("Starts \(item.start.formatted(.dateTime.weekday(.wide).hour().minute()))").foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
            // What rings that day and why (ruling 12-04), in sentences only; shown when it says more than the Wake row does.
            let would = wake.wouldTake(item, in: model.state)
            if !DayPrecedence.summary(item, aside: item.standsAside, wouldTake: would, alarms: model.state.alarms, defaults: wake.defaults).isEmpty {
            Section {
                ForEach(DayPrecedence.summary(item, aside: item.standsAside, wouldTake: would, alarms: model.state.alarms, defaults: wake.defaults, now: model.state.chumbyNow ?? Date()), id: \.self) {
                    Text($0).fixedSize(horizontal: false, vertical: true)
                }
            } header: { SectionHead(icon: "alarm", text: "What rings") }
            }
            Section {
                Picker("Wake", selection: Binding(get: { item.exact }, set: { exact in
                    Haptic.fire(.tick)
                    problem = nil
                    setEdit { $0.wakeAt = exact ? (item.wake.timeIntervalSince1970 / 60).rounded() * 60 : nil }
                })) {
                    Text("Before it starts").tag(false); Text("At a set time").tag(true)
                }
                .pickerStyle(.segmented)
                if item.exact {
                    DatePicker(selection: Binding(get: { item.wake }, set: { setExact($0, for: item) }), displayedComponents: .hourAndMinute) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Rings at")
                            Text("\(leadText(item.lead)) before it starts").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                } else {
                    LeadPicker(title: "Wake", note: item.skipped ? "\(shortTime(item.wake)) off" : item.standsAside != nil ? "\(shortTime(item.wake)) skipped" : "Rings at \(item.wake.formatted(date: .omitted, time: .shortened))", suffix: "",
                               keep: item.ruleLead > 0 ? [item.ruleLead] : [], usual: item.ruleLead > 0 ? item.ruleLead : nil,
                               value: Binding(get: { item.lead }, set: { wake.rules.leadOverrides[key] = ($0 == item.ruleLead && item.ruleLead > 0) ? nil : $0 }))
                }
                if let problem { FailNote(text: problem) }
                DayOnChumby(item: item)
                HStack {
                    Text("Label")
                    TextField(item.title, text: $labelText).multilineTextAlignment(.trailing).foregroundStyle(.secondary)
                        .submitLabel(.done).onSubmit(commitLabel)
                }
                // While an earlier alarm of his takes the day (or would), the switch says what it adds: the wake as well.
                Toggle(wake.taker(item, in: model.state) != nil ? "Ring at \(shortTime(item.wake)) too" : "Ring that day",
                       isOn: Binding(get: { !item.skipped && item.standsAside == nil }, set: { on in model.tick(); wake.setRings(item, on, in: model.state) }))
            } header: { SectionHead(icon: "calendar", text: "Just this day") }
            soundSection(item)
            if item.custom || model.state.justOnce(for: item) != nil {
                Section {
                    Button("Use the usual settings") { useUsual(item) }.foregroundStyle(.tint).disabled(undoing)
                        .soloCard(note: "This day goes back to the usual.").background { foot }
                }
            }
            // No "How they all ring" here: a day's page changes that day alone, and the shared sound is set in Calendar
            // settings (and shown under Sounds). A control for every day on one day's page read as one more place the same
            // thing was set (Richard, 2026-11-09: "the logic of all the layouts … some of it is confusing").
        } else {
            Text("That day is no longer on your calendar.").foregroundStyle(.secondary).background { foot }
        }
    }
    // That day's own sound and snooze, or the shared set. Its own is sent marked as its own (I_own=1), which the Chumby
    // keeps for that alarm alone, on any day. A "just this once" set from Home for this day shows here too, with Undo.
    var shared: Alarm { wake.sharedSettings(model.state) ?? model.state.alarms.first { $0.isCalendar && !$0.isOwn } ?? Alarm() }
    func loadOwn() {
        ownAlarm = edit.own ?? shared
        ownSound = SoundChoice(ownAlarm, state: model.state, stations: model.pandoraStations)
        ownBase = ownSound
    }
    func commitOwn() {
        guard edit.own != nil else { return }
        var a = Alarm()
        a.takeSettings(from: ownAlarm)
        // The sound is only rewritten once it's been changed here, so opening a day never alters what it plays.
        if ownSound != ownBase, let why = ownSound.apply(to: &a, state: model.state, stations: model.pandoraStations) { problem = why.errorDescription; return }
        if a != edit.own { setEdit { $0.own = a } }
    }
    @ViewBuilder func soundSection(_ item: PlannedWake) -> some View {
        Section {
            Picker("Sound", selection: Binding(get: { edit.own != nil }, set: { on in
                Haptic.fire(.tick)
                if on { var a = Alarm(); a.takeSettings(from: shared); setEdit { $0.own = a } } else { setEdit { $0.own = nil } }
                loadOwn()
            })) {
                Text("Same as the others").tag(false); Text("Different").tag(true)
            }
            .pickerStyle(.segmented)
            if edit.own != nil {
                SoundRows(choice: $ownSound, alarm: $ownAlarm, tail: AnyView(foot))
            } else {
                // The shared set, as information: dimmed, nothing to tap, and where it's changed (Richard, 2026-11-10:
                // read-only rows look read-only).
                let r = wake.ringsWith(model.state)
                LabeledContent("Plays", value: r.sound).foregroundStyle(.secondary).background { foot }
                if let z = r.snooze { LabeledContent("Snooze", value: "\(z) min").foregroundStyle(.secondary).background { foot } }
                // Where it's changed is a row that goes there, not a sentence saying to.
                Button { openCalendarSettings?() } label: {
                    Text("Change in Calendar settings").font(.body.weight(.semibold)).foregroundStyle(.tint)
                        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).background { foot }
            }
            if let j = model.state.justOnce(for: item) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(j.alarm.soundText) · \(j.at.formatted(date: .omitted, time: .shortened))")
                        Text("Just this once, in place of the usual time").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if undoing { ProgressView() } else { Button("Undo") { undo() }.font(.subheadline.weight(.semibold)).foregroundStyle(.tint).buttonStyle(.borderless) }
                }
                .background { foot }
            }
        } header: { SectionHead(icon: "music.note", text: "Sound for this day") }
        .onChange(of: ownSound) { _, _ in commitOwn() }
        .onChange(of: ownAlarm) { _, _ in commitOwn() }
    }
    // Folded, where the last row ends, so the sheet can stop just under it. onGeometryChange reports the first layout too,
    // which onScrollGeometryChange never did, so the sheet used to stay at its first guess. Several rows carry it (whichever
    // of them is last depends on the day), and the lowest one wins (fitTo).
    @ViewBuilder var foot: some View {
        if close == nil {
            Color.clear.onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("daySheet")).maxY } action: { fitTo($0) }
        }
    }
    @State private var measured = false
    func fitTo(_ rowBottom: CGFloat) {
        // Only as it opens: later the row moves because the list is being scrolled, not because the sheet is the wrong size.
        guard Date().timeIntervalSince(openedAt) < 1.5 else { return }
        // The row's own bottom padding and a little air under the last card.
        let h = (rowBottom + 11 + 24).rounded()
        // The first row to report replaces the guess; after that only a lower row may move it, so the sheet fits the last.
        guard h > 200, abs(h - fit) > 1, !measured || h > fit else { return }
        measured = true
        let onFit = detent == .height(fit)
        fit = h
        // The new height is in the detents before it's chosen.
        if onFit { Task { @MainActor in detent = .height(h) } }
    }
    var body: some View {
        if pushed {
            // Always its own list, pushed too (CalendarDayPage puts nothing around it): a list inside a list's row
            // collapsed to one empty bar, and rows handed up loose took this page's onAppear each, so a section scrolling
            // back reloaded the label and wiped what was typed (designer, 11-11).
            List {
                PageTitle(title)
                sections.listRowBackground(GlassRow())
            }
            .onAppear { labelText = edit.label ?? ""; loadOwn() }
            .onDisappear { commitLabel() }
            // For the build's film of "Use the usual settings": the day as he changed it, then put back, on screen.
            .task {
                guard ChumbyModel.pose == "caldayusual" else { return }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if let item { withAnimation { useUsual(item) } }
            }
        } else {
            NavigationStack {
                // The folded sheet is as tall as what's in it (see foot), so no row is cut by its bottom edge, no empty sheet
                // hangs under the last one, and its top stays clear of the rail's clock.
                List { sections.listRowBackground(GlassRow()) }
                .coordinateSpace(.named("daySheet"))
                .seaList().background { SeaBackground().ignoresSafeArea() }
                .onAppear { openedAt = Date(); measured = false; labelText = edit.label ?? ""; loadOwn() }
                .onDisappear { commitLabel() }
                .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    // Tinted, the same as Done in the open pane.
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { commitLabel(); dismiss() }.fontWeight(.semibold).foregroundStyle(.tint) }
                }
            }
            .tint(ChumbyPalette.acc(scheme == .dark))
            .presentationDetents([.height(fit), .large], selection: $detent)
        }
    }
}

extension ChumbyState {
    // The "just this once" standing in for this calendar day's alarm, if there is one.
    func justOnce(for item: PlannedWake) -> (alarm: Alarm, at: Date)? {
        guard let j = justOnce(), let r = j.replaces, r.name == CalendarWake.alarmName(item), abs(r.at - item.wake.timeIntervalSince1970) < 60 else { return nil }
        return (j.alarm, j.at)
    }
}

// Opens Calendar settings from a day (the pushed page swaps to it; open flat the pane does).
private struct OpenCalSettingsKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
extension EnvironmentValues { var openCalendarSettings: (() -> Void)? { get { self[OpenCalSettingsKey.self] } set { self[OpenCalSettingsKey.self] = newValue } } }
// Opens the calendar alarms' settings in the open Duo's right pane; unset, they open as a sheet.
private struct OpenTemplateKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
extension EnvironmentValues { var openTemplate: (() -> Void)? { get { self[OpenTemplateKey.self] } set { self[OpenTemplateKey.self] = newValue } } }

extension CalendarWake {
    // The sound calendar alarms really ring with: their own set, else what one on the Chumby has, else the sound the next
    // update will borrow from your own alarm, and saying whose.
    func ringsWith(_ s: ChumbyState) -> (sound: String, snooze: String?) {
        if let t = sharedSettings(s) { return (t.soundText, t.snooze) }
        if let c = s.alarms.first(where: { $0.isCalendar && !$0.isOwn }) { return (c.soundText, c.snooze) }
        let real = s.alarms.filter { !$0.isCalendar && !$0.isPlaceholder && !$0.isHelper }
        if let a = real.first(where: { $0.isOn && $0.when != "once" }) ?? real.first(where: { $0.type == "audio" }) ?? real.first {
            return ("\(a.soundText) · same as \(alarmLabel(a))", a.snooze)
        }
        return (s.tones.first ?? "Beep", nil)
    }
}
// How every calendar alarm rings: the real sound, tinted, with a chevron, since it opens their settings.
struct CalendarSoundRow: View {
    @EnvironmentObject var model: ChumbyModel
    @ObservedObject private var wake = CalendarWake.shared
    @Environment(\.openTemplate) private var openTemplate
    var autoOpen = false
    @State private var editing = false
    @State private var opened = false
    @Namespace private var editNS
    var body: some View {
        let r = wake.ringsWith(model.state)
        Button { if let openTemplate { openTemplate() } else { editing = true } } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.sound).foregroundStyle(.tint).lineLimit(1)
                    // Held back while an alarm rings or is about to, since a save restarts the alarm panel.
                    if model.calendarWaiting { Text("Saves after the alarm").font(.subheadline).foregroundStyle(.secondary) }
                    else if let z = r.snooze { Text("Snooze \(z) min").font(.subheadline).foregroundStyle(.secondary) }
                }
                Spacer()
                NavChevron()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .zoomSource("template", in: editNS)
        .fillCover(isPresented: $editing) { AlarmEditor(calendarTemplate: true).environmentObject(model).zoomed(from: "template", in: editNS) }
        .onAppear { if autoOpen && !opened && openTemplate == nil { opened = true; editing = true } }
    }
}
