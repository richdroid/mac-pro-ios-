import Foundation

// Works out when to wake from what's on the calendar. Nothing here touches the Chumby or the calendar itself.
struct CalEvent {
    var id = "", title = "", calendar = ""
    var start = Date(), end = Date()
    var allDay = false, free = false, declined = false, canceled = false
    var hasLocation = false
}
struct WakeRules: Codable, Equatable {
    var enabled = false
    // Minutes to be awake before something starts.
    var workLead = 160, otherLead = 90, travelExtra = 30
    var workWords = ["shift", "work"]
    var ignoreWords = ["birthday", "reminder", "optional"]
    var offWords = ["day off", "off work", "vacation", "pto", "holiday"]
    var workCalendars: Set<String> = []
    var excludedCalendars: Set<String> = []
    var skipped: Set<String> = []
    var daysAhead = 3
    // A day runs from here to here, so a shift that ends at 2 AM belongs to the day it started.
    var dayStartHour = 5
    // One day's own wake-up lead, set from that day's sheet, by PlannedWake key.
    var leadOverrides: [String: Int] = [:]
    // One day's own exact wake-up time and label, set from that day's sheet, by PlannedWake key (see DayEdit).
    var dayEdits: [String: DayEdit] = [:]
    // Days (PlannedWake keys) whose calendar wake he brought back with one tap after an earlier alarm of his own had taken
    // the day (DayPrecedence): that day the calendar wake rings as well. Kept apart from `skipped`, his own skips.
    var ringAnyway: Set<String> = []
    // Whether that day has anything of its own: a lead, a time or a label.
    func edited(_ key: String) -> Bool { leadOverrides[key] != nil || !(dayEdits[key]?.isEmpty ?? true) }
    init() {}
    // Every field optional, so settings saved by an older build still load rather than resetting to the defaults.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let f = WakeRules()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? f.enabled
        workLead = try c.decodeIfPresent(Int.self, forKey: .workLead) ?? f.workLead
        otherLead = try c.decodeIfPresent(Int.self, forKey: .otherLead) ?? f.otherLead
        travelExtra = try c.decodeIfPresent(Int.self, forKey: .travelExtra) ?? f.travelExtra
        workWords = try c.decodeIfPresent([String].self, forKey: .workWords) ?? f.workWords
        ignoreWords = try c.decodeIfPresent([String].self, forKey: .ignoreWords) ?? f.ignoreWords
        offWords = try c.decodeIfPresent([String].self, forKey: .offWords) ?? f.offWords
        workCalendars = try c.decodeIfPresent(Set<String>.self, forKey: .workCalendars) ?? f.workCalendars
        excludedCalendars = try c.decodeIfPresent(Set<String>.self, forKey: .excludedCalendars) ?? f.excludedCalendars
        skipped = try c.decodeIfPresent(Set<String>.self, forKey: .skipped) ?? f.skipped
        daysAhead = try c.decodeIfPresent(Int.self, forKey: .daysAhead) ?? f.daysAhead
        dayStartHour = try c.decodeIfPresent(Int.self, forKey: .dayStartHour) ?? f.dayStartHour
        leadOverrides = try c.decodeIfPresent([String: Int].self, forKey: .leadOverrides) ?? f.leadOverrides
        dayEdits = try c.decodeIfPresent([String: DayEdit].self, forKey: .dayEdits) ?? f.dayEdits
        ringAnyway = try c.decodeIfPresent(Set<String>.self, forKey: .ringAnyway) ?? f.ringAnyway
    }
}
// What one calendar day changes for itself alone. The day's key holds the event's start, so if the event moves, the edit
// is left behind with the old time and the day goes back to the usual settings, as a lead set for that day does.
struct DayEdit: Codable, Equatable {
    // An exact wake-up time (seconds since 1970) in place of "how long before".
    var wakeAt: Double?
    // Shown on the Chumby in place of the event's title, after "Calendar: ".
    var label: String?
    // That day's own sound, length, snooze and stop, in place of the shared calendar set: only those settings of the
    // alarm are used (Alarm.takeSettings). Sent with I_own=1, which the Chumby keeps (chumby 2c90cc9).
    var own: Alarm?
    var isEmpty: Bool { wakeAt == nil && (label ?? "").isEmpty && own == nil }
    init(wakeAt: Double? = nil, label: String? = nil, own: Alarm? = nil) { self.wakeAt = wakeAt; self.label = label; self.own = own }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        wakeAt = try c.decodeIfPresent(Double.self, forKey: .wakeAt)
        label = try c.decodeIfPresent(String.self, forKey: .label)
        own = try? c.decodeIfPresent(Alarm.self, forKey: .own)
    }
}
struct PlannedWake: Identifiable, Equatable {
    var key: String
    var title: String
    var start: Date
    var wake: Date
    var lead: Int
    var isWork: Bool
    var skipped = false
    var shortNight: String?
    var custom = false          // its lead, time or label was set for this day alone
    var exact = false           // rings at a time set for this day, not "how long before"
    var label: String?          // this day's own label, in place of the title on the Chumby
    var own: Alarm?             // this day's own sound and snooze (DayEdit.own), in place of the shared set
    var usualWake: Date?        // when the calendar's rule alone would wake (its lead before the start), whatever the day's own time
    var ruleLead = 0            // the rule's own lead for this event (Work, or anything else plus a location's extra), no day's edit
    var standsAside: StandAside? // an earlier alarm of his own has this day (DayPrecedence): the calendar wake doesn't ring
    var shown: String { label ?? title }
    var id: String { key }
}

enum WakePlanner {
    // How a calendar alarm is named and timed on the Chumby (here, so the plan and the checks on it share them).
    static func minutes(_ d: Date) -> String { String(Int(d.timeIntervalSince1970 / 60)) }
    // A day's own label, when it has one, names its alarm on the Chumby in place of the event's title.
    static func alarmName(_ w: PlannedWake) -> String { alarmName(title: w.shown) }
    // What an event is called in a list of days (12-27): "Shift: Front desk / Evening lead" is "Front desk / Evening lead", since
    // every shift says the same first word and a long name pushed its start time off the row. Any other title is left whole.
    static func shortTitle(_ title: String) -> String {
        guard let r = title.range(of: ": "), title[..<r.lowerBound].lowercased().hasSuffix("shift") else { return title }
        let rest = title[r.upperBound...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? title : rest
    }
    static func alarmName(title: String) -> String { Alarm.calendarPrefix + String(title.prefix(30)) }
    // The rules a wake's time comes from, as one string, without the per-day choices (skips, a day's own time): when
    // this differs from the last update's, the user changed a rule by hand.
    static func signature(_ r: WakeRules) -> String {
        [String(r.enabled), String(r.workLead), String(r.otherLead), String(r.travelExtra), String(r.dayStartHour),
         r.workWords.joined(separator: ","), r.ignoreWords.joined(separator: ","), r.offWords.joined(separator: ","),
         r.workCalendars.sorted().joined(separator: ","), r.excludedCalendars.sorted().joined(separator: ",")].joined(separator: "|")
    }
    // Whole words only, so "Workout" isn't work and "Shiftless" isn't a shift.
    static func mentions(_ text: String, _ phrases: [String]) -> Bool {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return phrases.contains { phrase in
            let want = phrase.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            guard !want.isEmpty, words.count >= want.count else { return false }
            return (0...(words.count - want.count)).contains { Array(words[$0..<($0 + want.count)]) == want }
        }
    }
    static func isWork(_ e: CalEvent, _ r: WakeRules) -> Bool { r.workCalendars.contains(e.calendar) || mentions(e.title, r.workWords) }
    static func counts(_ e: CalEvent, _ r: WakeRules) -> Bool {
        !e.allDay && !e.free && !e.declined && !e.canceled && !r.excludedCalendars.contains(e.calendar) && !mentions(e.title, r.ignoreWords)
            && !isNotice(e, r)
    }
    // 12-22 (Richard: "Skip deliveries", after "Walmart Delivery 2000159174587" in his Calendar, 7-9 AM, set a 5:30 AM
    // wake on 12-21 that he had to skip by hand at 3:29 AM): a delivery or parcel notice is never something to be woken for.
    // Built in rather than one of the ignore words, since settings saved by an older build keep their own word list and
    // would never get a new default. Work never counts as a notice.
    // Narrow on purpose (gates 12-22): a word that names a delivery itself. Never a carrier, "package", "shipping" or
    // "tracking", which name errands he goes to ("Return package at UPS") as often as things that come to him.
    static let noticeWords = ["delivery", "deliveries", "delivered", "out for delivery", "parcel", "shipment"]
    static func isNotice(_ e: CalEvent, _ r: WakeRules) -> Bool { !isWork(e, r) && mentions(e.title, noticeWords) }
    static func key(_ e: CalEvent) -> String { "\(e.id)@\(Int(e.start.timeIntervalSince1970))" }
    // The day an event belongs to. Something in the small hours (before dayStartHour) only counts as the night before
    // when you'd be up for it anyway, because something else runs into it or ended in the last few hours. Otherwise, as
    // with a 4 AM shift after an evening dinner, it starts a day of its own and gets its own alarm.
    static func dayOf(_ e: CalEvent, among events: [CalEvent], _ r: WakeRules, _ cal: Calendar) -> Date {
        let own = cal.startOfDay(for: e.start)
        guard cal.component(.hour, from: e.start) < r.dayStartHour else { return own }
        let up = events.contains { $0.start < e.start && $0.end > e.start.addingTimeInterval(-4 * 3600) }
        return up ? (cal.date(byAdding: .day, value: -1, to: own) ?? own) : own
    }
    static func plan(_ events: [CalEvent], rules r: WakeRules, now: Date = Date(), calendar cal: Calendar = .current) -> [PlannedWake] {
        var off = Set<Date>()
        for e in events where e.allDay && !e.canceled && !e.declined && mentions(e.title, r.offWords) {
            var d = cal.startOfDay(for: e.start)
            while d < e.end { off.insert(d); d = cal.date(byAdding: .day, value: 1, to: d) ?? e.end }
        }
        let usable = events.filter { counts($0, r) }.sorted { $0.start < $1.start }
        var byDay: [Date: [CalEvent]] = [:]
        let days = usable.map { dayOf($0, among: usable, r, cal) }
        for (e, d) in zip(usable, days) { byDay[d, default: []].append(e) }
        var out: [PlannedWake] = []
        for day in byDay.keys.sorted() {
            // A day off cancels work, but the dentist still happens.
            let list = byDay[day]!.filter { !(off.contains(day) && isWork($0, r)) }
            guard let first = list.first else { continue }
            let work = isWork(first, r)
            let edit = r.dayEdits[key(first)]
            let ruleLead = work ? r.workLead : r.otherLead + (first.hasLocation ? r.travelExtra : 0)
            var lead = r.leadOverrides[key(first)] ?? ruleLead
            var wake = first.start.addingTimeInterval(TimeInterval(-lead * 60))
            let usual = wake
            // A time set for this day alone, as long as it's still before the event.
            if let at = edit?.wakeAt, at < first.start.timeIntervalSince1970 {
                wake = Date(timeIntervalSince1970: at)
                lead = Int((first.start.timeIntervalSince(wake) / 60).rounded())
            }
            // Already past: you're either up already or it's too late for an alarm to help. More than a week off: the
            // next plan has it (the Mac wakes the phone to plan every day, push.js calendarWake).
            guard wake > now, wake <= now.addingTimeInterval(window) else { continue }
            var item = PlannedWake(key: key(first), title: first.title, start: first.start, wake: wake, lead: lead, isWork: work)
            item.skipped = r.skipped.contains(item.key)
            item.custom = r.edited(item.key)
            item.exact = wake.timeIntervalSince1970 == edit?.wakeAt
            if let l = edit?.label?.trimmingCharacters(in: .whitespaces), !l.isEmpty { item.label = l }
            item.own = edit?.own
            item.usualWake = usual
            item.ruleLead = ruleLead
            // Worth saying if the night before leaves little sleep.
            if let i = usable.indices.last(where: { usable[$0].end <= wake && days[$0] < day }) {
                let before = usable[i]
                let hours = wake.timeIntervalSince(before.end) / 3600
                if hours < 7 { item.shortNight = String(format: "%.1f h after %@", hours, before.title) }
            }
            out.append(item)
        }
        return out
    }
    // 12-16: the start (seconds) of every event in the coming week that has no wake-up of its own here, on purpose: a
    // later event of a day already woken for, a day he switched off, one an earlier alarm of his takes (not in `woken`,
    // the plan's keys that will ring). Told to the Mac (cal-report `off`), so its week check counts them covered.
    static func leftAlone(_ events: [CalEvent], rules r: WakeRules, woken: Set<String>, now: Date = Date()) -> [Int] {
        let horizon = now.addingTimeInterval(window)
        return Array(Set(events.filter { counts($0, r) && $0.start > now && $0.start <= horizon && !woken.contains(key($0)) }
            .map { Int($0.start.timeIntervalSince1970) })).sorted()
    }
    // 12-13 (the coordinator: his Sat 12-19 overtime wake reached the Chumby only once Wednesday's ring had passed and
    // the app happened to run): every wake-up in the next week goes to the Chumby, not the next three, so a phone that
    // isn't opened for days still has them all set. `daysAhead` (the old "Plan ahead" count) is kept only so saved
    // settings still read; nothing counts by it.
    static let window: TimeInterval = 7 * 86400
    // The Chumby holds 16 alarms (chalarm MAX_ALARMS) and its own are never moved for these, with two slots left free for
    // a nap or a just-this-once set from the phone: the soonest wake-ups that fit, `others` being the alarms of his own.
    static let spare = 2
    static func room(others: Int, max: Int = 16) -> Int { Swift.max(0, max - others - spare) }
    static func fit(_ wakes: [PlannedWake], others: Int, max: Int = 16) -> [PlannedWake] {
        Array(wakes.sorted { $0.wake < $1.wake }.prefix(room(others: others, max: max)))
    }
}

// Ruling 2026-12-04 (Richard: "understand intuitively what I'm trying to accomplish in a single day based on the alarm
// that I'm setting on that day"). The daily default (omg) is quiet on a calendar day, as before. An alarm of his own set
// for that day that rings before the day's calendar wake takes the day: the calendar wake stands aside, and the Mac, the
// backup alarm and the Chumby all read it from the Chumby's list. One set later than the calendar wake doesn't.
// Decided here alone. On the Chumby the day's calendar alarm is then held switched off, at the minute of the alarm that
// took the day (StandAside.at): an off calendar alarm keeps its day a calendar day, so the defaults stay quiet, and the
// repeating alarm at exactly that minute rings all the same (panel hook chCalDay/chStoodAside, ring(of:), push.js).
// The no-work default: the repeating alarm that wakes him on a day with nothing on (Richard, 12-04: "omg", daily 11 AM).
// Quiet on calendar days like every repeating alarm, and the one repeating alarm that never takes a day from its calendar
// wake. Marked by hand in the alarm's editor, kept on this phone by the alarm's name and repeat (by repeat and time when
// it has no name), so moving its time keeps the mark. Until anything is stored, "omg" every day is the default; once
// stored, the mark alone decides, never the name.
enum NoWorkDefault {
    static func id(_ a: Alarm) -> String { a.name.isEmpty ? "|" + a.when + "|" + a.time : a.name + "|" + a.when }
    // The marks as stored, or nil before any are, and the first choice made from the list then.
    // The marks to decide with: as stored, else chosen from `alarms` (the list just read); with neither, nil, and nothing
    // is decided (gate 12-04: an empty set before the first reading let omg take every shift day).
    static func marks(stored: [String]?, alarms: [Alarm]?) -> Set<String> {
        if let stored { return Set(stored) }
        return seeded(alarms ?? [])
    }
    static func seeded(_ alarms: [Alarm]) -> Set<String> {
        Set(alarms.filter { $0.name.caseInsensitiveCompare("omg") == .orderedSame && $0.when == "daily" && DayPrecedence.isHis($0) }.map(id))
    }
}
struct StandAside: Equatable {
    var name: String            // the alarm that took the day ("" once that has rung and left the list)
    var at: Date                // when it rings: the minute the calendar alarm is held at, switched off
    var repeats = false         // a repeating alarm: quiet again if he brings the calendar wake back (calendar day)
}
enum DayPrecedence {
    // "Set for that day": a one-off, or any repeating alarm of his except the no-work default (omg, daily 11 AM), which he marks in its editor (NoWorkDefault) and which stays quiet on calendar days.
    // Never a calendar alarm, a nap, a catch-up or a test alarm.
    static func isHis(_ a: Alarm) -> Bool {
        !a.isCalendar && !a.isHelper && !a.isPlaceholder && a.name.range(of: "chtest", options: .caseInsensitive) == nil
    }
    static func forTheDay(_ a: Alarm, defaults: Set<String>) -> Bool {
        a.when == "once" || !defaults.contains(NoWorkDefault.id(a))
    }
    // Where "that day" begins for a wake: the planner's day start (5 AM) that date, or midnight for a wake before it.
    static func dayStart(_ wake: Date, hour: Int, _ cal: Calendar) -> Date {
        let midnight = cal.startOfDay(for: wake)
        let start = cal.date(byAdding: .hour, value: hour, to: midnight) ?? midnight
        return start < wake ? start : midnight
    }
    // "3:25 PM", "1 PM": the time as the note says it, whole hours without ":00" (in `cal`, the Chumby's day).
    static func short(_ d: Date, _ cal: Calendar = .current) -> String {
        let c = cal.dateComponents([.hour, .minute], from: d)
        let h = c.hour ?? 0, m = c.minute ?? 0, h12 = h % 12 == 0 ? 12 : h % 12
        return (m == 0 ? "\(h12)" : String(format: "%d:%02d", h12, m)) + (h < 12 ? " AM" : " PM")
    }
    // What rings that day and why, in plain words (Richard, 12-04: "always intuitive"), for the day's page. `aside` is the
    // day's stand-aside, `wouldTake` the alarm that would take it had he not brought the wake back, `alarms` the Chumby's
    // list, `defaults` the no-work defaults.
    static func summary(_ w: PlannedWake, aside: StandAside?, wouldTake: StandAside?, alarms: [Alarm], defaults: Set<String>,
                        now: Date = Date(), calendar cal: Calendar = .current) -> [String] {
        func t(_ d: Date) -> String { short(d, cal) }
        var out: [String] = []
        if w.skipped {
            out.append("\(t(w.wake)) is off: you switched this day off.")
        } else if let a = aside {
            out.append(a.at <= now ? "You were up at \(t(a.at)), so \(t(w.wake)) is skipped." : "You’re up at \(t(a.at)), so \(t(w.wake)) is skipped.")
        } else if let a = wouldTake {
            // Brought back: a one-off rings as well; a repeating alarm is quiet on a calendar day, as every repeating one is.
            out.append(a.repeats ? "\(t(w.wake)) rings. Your \(t(a.at)) alarm stays quiet that day." : "\(t(a.at)) rings, then \(t(w.wake)).")
        } else {
            out.append("\(t(w.wake)) rings.")
        }
        let plain = out.count == 1 && aside == nil && wouldTake == nil && !w.skipped
        let day = cal.startOfDay(for: w.wake)
        let quiet = alarms.filter { $0.isOn && $0.when != "once" && defaults.contains(NoWorkDefault.id($0)) }.compactMap { a -> String? in
            guard let d = a.nextFire(after: day.addingTimeInterval(-1), calendar: cal), cal.isDate(d, inSameDayAs: day) else { return nil }
            return (a.name.isEmpty ? "Your \(t(d)) alarm" : "\(a.name) (\(t(d)))")
        }
        // The no-work alarm is named only where his own alarm changed the day; on an ordinary shift day it is simply quiet,
        // and the day says only its wake (12-04 defaults). With no no-work alarm on that day there is nothing to add to the
        // Wake row, so a plain day has no summary (gate 12-04).
        if plain { return quiet.isEmpty ? [] : out }
        if !w.skipped, let q = quiet.first { out.append("\(q) stays quiet: it’s your no-work alarm.") }
        return out
    }
    // The day's one switch (gate 12-04): on, the calendar wake rings whatever skipped it (his own skip goes; with an
    // earlier alarm of his, `taken`, it is brought back to ring beside it); off, a day brought back goes back to his
    // earlier alarm, any other day is skipped by hand.
    static func switched(_ rules: WakeRules, key: String, on: Bool, taken: Bool) -> WakeRules {
        var r = rules
        if on {
            r.skipped.remove(key)
            if taken { r.ringAnyway.insert(key) } else { r.ringAnyway.remove(key) }
        } else if r.ringAnyway.contains(key) && taken {
            r.ringAnyway.remove(key)
        } else {
            r.ringAnyway.remove(key); r.skipped.insert(key)
        }
        return r
    }
    // The days that stand aside, by PlannedWake key. `skipped` is the Chumby's one skip (an alarm of his he skipped doesn't
    // take the day), `defaults` the no-work defaults (NoWorkDefault.id), `now` the Chumby's clock.
    // When the Chumby says alarms of his began ringing or ended (seconds): its newest ring, the missed list's rung ones and
    // its ring ends. A day held aside stays so after his alarm's minute only if one of these shows that alarm rang
    // (regate 12-04: his 1 PM skipped from the widget or the Chumby left no alarm for the shift).
    static func ringTimes(_ s: ChumbyState) -> [Double] {
        var out: [Double] = []
        // A ring with no sound heard isn't a wake-up he had, wherever it's recorded (the newest ring is the same ring the
        // missed list marks silent): when in doubt, ring (regate 12-04). A Stop within the hour still counts: he was there.
        let mute = s.missed.filter { $0.silent == true }.map(\.at)
        func heard(_ t: Double) -> Bool { !mute.contains { abs($0 - t) < 120 } }
        if let r = s.rang, heard(r.t), !r.name.hasPrefix(Alarm.calendarPrefix), r.name != "Nap" { out.append(r.t) }
        out += s.missed.filter { $0.rang && $0.silent != true && !$0.name.hasPrefix(Alarm.calendarPrefix) && $0.name != "Nap" }.map(\.at)
        out += s.ends.filter { !$0.name.hasPrefix(Alarm.calendarPrefix) && $0.name != "Nap" }.map(\.t)
        return out
    }
    static func decide(_ plan: [PlannedWake], alarms: [Alarm], skipped: SkippedAlarm?, rules: WakeRules, defaults: Set<String>,
                       now: Date, calendar cal: Calendar, rings: [Double] = []) -> [String: StandAside] {
        var out: [String: StandAside] = [:]
        for w in plan where !w.skipped && !rules.ringAnyway.contains(w.key) && w.wake > now {
            let start = dayStart(w.wake, hour: rules.dayStartHour, cal)
            let name = WakePlanner.alarmName(w)
            // Already held aside on the Chumby, at a minute now behind: if the Chumby shows his alarm rang then (began, or
            // ended within the hour), the day stays as set, even after a one-off has left the list. With no such record
            // (skipped from the widget, Siri or the Chumby's own SKIP) the wake comes back: when in doubt, ring.
            if let held = alarms.first(where: { $0.isCalendar && $0.when == "once" && !$0.isOn && $0.name == name }),
               let m = Double(held.time), case let t = Date(timeIntervalSince1970: m * 60), t >= start, t < w.wake, t <= now {
                if rings.contains(where: { $0 >= m * 60 - 5 && $0 <= m * 60 + 3600 }) { out[w.key] = StandAside(name: "", at: t) }
                continue
            }
            var best: StandAside?
            for a in alarms where a.isOn && isHis(a) && forTheDay(a, defaults: defaults) {
                guard let d = a.nextFire(after: start.addingTimeInterval(-1), calendar: cal), d >= start, d < w.wake, d > now else { continue }
                if let k = skipped, k.name == a.name, abs(d.timeIntervalSince1970 - k.at) < 60 { continue }
                if best == nil || d < best!.at { best = StandAside(name: a.name, at: d, repeats: a.when != "once") }
            }
            if let best { out[w.key] = best }
        }
        return out
    }
}

// 12-25: a shift day must never be left with no alarm. While an earlier alarm of his has a day, its calendar wake is held
// switched off at that alarm's minute (above), and that off alarm also keeps the defaults quiet. If his alarm then goes
// (deleted, switched off, moved later, skipped) and the wake isn't switched back on, nothing rings for the shift. It was
// switched back on by a second request, a moment later, which a locked phone or a dropped line never sent. So the save
// that takes his alarm away carries the wake with it (AlarmWriter.companion), and any reading that finds one loose
// repairs it (CalendarWake.noteState).
// Only a wake this phone itself held off is brought back (`marks`: its name and the minute it was parked at, kept when
// the hold was saved): one he switched off or skipped himself is never touched, and neither is one that can't be told
// apart. Never one whose time is past or under two minutes away.
enum HeldDay {
    static func mark(name: String, heldAt minute: String) -> String { minute + name }
    static let tooSoon: TimeInterval = 120
    // The held-off alarm for this wake, as the list has it: (its place, whether this phone is known to have held it).
    static func held(_ w: PlannedWake, in s: ChumbyState, marks: Set<String>, dayStartHour: Int, calendar cal: Calendar) -> (index: Int, known: Bool)? {
        let name = WakePlanner.alarmName(w), start = DayPrecedence.dayStart(w.wake, hour: dayStartHour, cal)
        guard let i = s.alarms.firstIndex(where: { a in
            guard a.isCalendar, a.when == "once", !a.isOn, a.name == name, let m = Double(a.time) else { return false }
            let t = Date(timeIntervalSince1970: m * 60)
            return t >= start && t < w.wake && a.time != WakePlanner.minutes(w.wake)
        }) else { return nil }
        return (i, marks.contains(mark(name: name, heldAt: s.alarms[i].time)))
    }
    // The wakes held off with nothing taking their day any more (`aside`: DayPrecedence.decide on this very list).
    // `known` false: an older build's hold, or not ours: said, never repaired without him.
    static func loose(_ wakes: [PlannedWake], in s: ChumbyState, aside: [String: StandAside], marks: Set<String>, dayStartHour: Int,
                      calendar cal: Calendar) -> [(wake: PlannedWake, index: Int, known: Bool)] {
        let now = s.chumbyNow ?? Date()
        var out: [(wake: PlannedWake, index: Int, known: Bool)] = []
        for w in wakes where !w.skipped && aside[w.key] == nil && w.wake.timeIntervalSince(now) > tooSoon {
            // already ringing at its own time: nothing to bring back
            if s.alarms.contains(where: { $0.isOn && $0.name == WakePlanner.alarmName(w) && $0.time == WakePlanner.minutes(w.wake) }) { continue }
            if let h = held(w, in: s, marks: marks, dayStartHour: dayStartHour, calendar: cal) { out.append((w, h.index, h.known)) }
        }
        return out
    }
}
extension ChumbyState {
    // Switches each such wake back on at its own time, in this list. Returns the wakes brought back.
    @discardableResult
    mutating func releaseHeld(_ wakes: [PlannedWake], aside: [String: StandAside], marks: Set<String>, dayStartHour: Int, calendar cal: Calendar) -> [PlannedWake] {
        var back: [PlannedWake] = []
        for l in HeldDay.loose(wakes, in: self, aside: aside, marks: marks, dayStartHour: dayStartHour, calendar: cal) where l.known {
            alarms[l.index].enabled = "1"; alarms[l.index].time = WakePlanner.minutes(l.wake.wake)
            back.append(l.wake)
        }
        return back
    }
}

// Holds the calendar's updates back while a change of his is part-way to the Chumby (the two requests of a skip of the
// alarm that took a shift day), and remembers that one was asked for meanwhile, so it runs once the change is whole.
struct UpdateGate {
    private(set) var holds = 0, waiting = false
    mutating func hold() { holds += 1 }
    mutating func mayRun() -> Bool { if holds > 0 { waiting = true }; return holds == 0 }
    // True when an update was held back and nothing holds it any longer: run it now.
    mutating func release() -> Bool {
        holds = max(0, holds - 1)
        guard holds == 0, waiting else { return false }
        waiting = false
        return true
    }
}
// What the calendar said when a sync began, so it can tell a calendar alarm whose event is really gone from one the plan has
// merely stopped choosing. The plan picks the first thing each day and drops a day whose wake-up is already behind it, so
// an earlier event turning up that day, a longer lead or a different first event all leave the plan without a wake the
// Chumby still holds, sometimes minutes before it rings (11-04: the 14:40 shift wake, removed at 14:00).
struct CalendarKeep {
    var plan: [PlannedWake]            // every planned wake, skipped ones too
    var events: [CalEvent]             // everything read, declined and canceled ones too
    var labels: [String: String] = [:] // a day's own label, by event key: its alarm goes by that name on the Chumby
    // "Wake me from my calendar" switched off by hand: every calendar alarm goes, the next day's too. Left on, it rang
    // the morning after he'd turned the whole thing off.
    var off = false
    // The rules themselves were changed by hand since the last update (how long before work, a word, a calendar): a wake
    // that moved because of that is replaced, not left ringing beside its new time.
    var rulesChanged = false
    // Times a day's own time put on the Chumby ("minutes" + name, as the Chumby holds them; CalendarWake.placed). One the
    // plan no longer wants was moved again or sent back to the calendar's time by hand, so it goes: kept, it rang beside
    // the usual one as a second same-named copy (11-24: "Back to the usual time" left the moved 9:44 copy on the Chumby).
    var placed: Set<String> = []
    enum Verdict { case keep, userChose, gone }
    // For a calendar alarm that's on, due within 24 h, which the plan no longer wants.
    func verdict(_ a: Alarm, due: Date) -> Verdict {
        // Its event: same title, starting after the alarm and no more than 18 hours after it (any lead there is).
        if off { return .userChose }
        if placed.contains(a.time + a.name) { return .userChose }
        func near(_ start: Date) -> Bool { start >= due && start.timeIntervalSince(due) <= 18 * 3600 }
        // Events whose day was given a label this alarm goes by (the event's id, from "id@start", so it's found after the
        // event moves too).
        let labelled = Set(labels.filter { WakePlanner.alarmName(title: $0.value) == a.name }.keys.map { k in k.range(of: "@", options: .backwards).map { String(k[..<$0.lowerBound]) } ?? k })
        func ofLabelled(_ key: String) -> Bool { key.range(of: "@", options: .backwards).map { labelled.contains(String(key[..<$0.lowerBound])) } ?? false }
        // By the name it has now, by its event's title for an alarm made before that day was given a label of its own,
        // or by a label that day was given.
        if let item = plan.first(where: { (WakePlanner.alarmName($0) == a.name || WakePlanner.alarmName(title: $0.title) == a.name || ofLabelled($0.key)) && near($0.start) }) {
            // Turned off for that day, or given that day's own lead, time or label, by hand: the user's call, and the new
            // alarm replaces it.
            if item.skipped || item.custom || rulesChanged { return .userChose }
            // Moved some other way (the event's time, a rule): the old time still rings, beside the new one.
            return .keep
        }
        // Its event by title, or by the label that day was given, so a labelled day's alarm is kept like any other while
        // its event is still there.
        let matching = events.filter { e in
            (WakePlanner.alarmName(title: e.title) == a.name || ofLabelled(WakePlanner.key(e))) && near(e.start)
        }
        if matching.contains(where: { !$0.declined && !$0.canceled }) { return .keep }
        if !matching.isEmpty { return .gone }               // declined or canceled
        // Nothing by that name: deleted, as long as the calendar was really read. An empty read (locked phone, no access
        // yet) proves nothing, so the alarm stays.
        return events.isEmpty ? .keep : .gone
    }
}

extension ChumbyState {
    // Puts the calendar's alarms in the list, sounding like your own, and says what that may cost (see SavePermit).
    // Only calendar alarms are touched. One that's on and due within 24 hours is never dropped just because the plan stopped
    // choosing it; it goes only when its event is deleted, declined or canceled, or the user skipped or re-timed that day.
    // Without `keep`, every such alarm stays.
    // `aside`: the days an earlier alarm of his has taken (DayPrecedence), by PlannedWake key: each is held switched off at
    // that alarm's minute rather than ringing at its own.
    mutating func applyCalendar(_ wakes: [PlannedWake], settings: Alarm? = nil, keep: CalendarKeep? = nil, aside: [String: StandAside] = [:]) -> SavePermit {
        var permit = SavePermit(calendarOnly: true)
        let mine = alarms.filter { $0.isCalendar }
        // A day with its own sound counts as different until the Chumby holds exactly that sound, marked as its own.
        func sound(_ a: Alarm) -> String { [a.type, a.arg, a.param, a.param_description, a.duration, a.snooze, a.auto_dismiss, a.action, a.action_param].joined(separator: "\u{1}") }
        func time(_ w: PlannedWake) -> String { WakePlanner.minutes(aside[w.key]?.at ?? w.wake) }
        // As many as the Chumby has room for beside his own alarms, the soonest first (WakePlanner.fit).
        let wakes = WakePlanner.fit(wakes, others: alarms.filter { !$0.isCalendar && !$0.isPlaceholder }.count, max: ChumbyState.maxAlarms)
        let have = Set(mine.map { $0.time + $0.name + ($0.isOn ? "" : "\u{3}") + ($0.isOwn ? "\u{2}" + sound($0) : "") })
        let wanted = wakes.map { w -> String in
            var own = Alarm(); if let o = w.own { own.takeSettings(from: o) }
            return time(w) + WakePlanner.alarmName(w) + (aside[w.key] != nil ? "\u{3}" : "") + (w.own != nil ? "\u{2}" + sound(own) : "")
        }
        if have == Set(wanted) { return permit }
        // Standing aside switches the day's calendar alarm off: his own alarm's doing, so the safety net lets it go.
        for w in wakes where aside[w.key] != nil {
            for a in mine where a.isOn && a.name == WakePlanner.alarmName(w) && a.time == WakePlanner.minutes(w.wake) { permit.userOff.insert(a.key) }
        }
        let want = Set(wakes.map { WakePlanner.minutes($0.wake) + WakePlanner.alarmName($0) })
        // By the Chumby's clock, since that's the one it rings by.
        let clock = chumbyNow ?? Date()
        var held: [Alarm] = []
        for a in mine where a.isOn && !want.contains(a.time + a.name) {
            // Past: the plan decides.
            guard let due = a.nextFire(after: clock) else { continue }
            // More than a day off, the plan decides too, unless the calendar came back empty while it's switched on: a
            // phone that couldn't read it (locked, access lapsed) proves nothing, and Thursday's wake stays.
            guard due.timeIntervalSince(clock) <= 86400 else {
                if let keep, keep.events.isEmpty, !keep.off { held.append(a) }
                continue
            }
            switch keep?.verdict(a, due: due) ?? .keep {
            case .keep: held.append(a)
            case .userChose: permit.userOff.insert(a.key)
            case .gone: permit.deliberate.insert(a.key)
            }
        }
        let others = alarms.filter { !$0.isCalendar }
        // The sound of your repeating alarm, or failing that any alarm with a real sound.
        let real = others.filter { !$0.isPlaceholder && !$0.isHelper }
        let sound = real.first { $0.isOn && $0.when != "once" } ?? real.first { $0.type == "audio" } ?? real.first
        alarms = others
        // Kept exactly as the Chumby holds it.
        for a in held {
            if let free = alarms.firstIndex(where: { $0.isPlaceholder }) { alarms[free] = a } else { alarms.append(a) }
        }
        // the alarms kept as they are come first; a wake that no longer fits beside them waits for the next plan
        let free = ChumbyState.maxAlarms - alarms.filter { !$0.isPlaceholder }.count
        for w in wakes.prefix(Swift.max(0, free)) {
            var a = sound ?? Alarm()
            if sound == nil, let tone = tones.first { a.type = "beep"; a.arg = tone; a.param_description = tone }
            if let settings { a.takeSettings(from: settings) }
            a.name = WakePlanner.alarmName(w); a.enabled = aside[w.key] == nil ? "1" : "0"; a.when = "once"; a.time = time(w)
            // Guessed from your own alarm, it only borrows the sound; chosen settings keep their own after-action and backup.
            // (Never the stock backup beeper: the Chumby saves backup 0 whatever it's sent.)
            if settings == nil { a.action = ""; a.action_param = ""; a.backup = "0" }
            // That day's own sound and snooze, kept by the Chumby because it's marked as its own.
            if let o = w.own { a.takeSettings(from: o); a.backup = "0"; if a.backupDelay.isEmpty || a.backupDelay == "0" { a.backupDelay = "5" }; a.own = "1" } else { a.own = "" }
            if let free = alarms.firstIndex(where: { $0.isPlaceholder }) { alarms[free] = a } else { alarms.append(a) }
        }
        return permit
    }
}

// MARK: - A week's work schedule onto the calendar
// What a sent schedule changes among the shifts already in the calendar for its week (12-27), by start time: a shift still at its
// start is brought up to date where it is, the same event, so a wake-up skipped or moved for that day stays as it was set; one the
// schedule no longer has goes (it stayed, and would have rung for a shift that wasn't there); a second one on the same start goes too.
enum ShiftWeek {
    struct Change: Equatable { var update: [Int: Int] = [:], remove: [Int] = [], add: [Int] = [] }   // old index: new index
    static func change(old: [Date], new: [Date]) -> Change {
        var c = Change(), taken = Set<Int>()
        for (i, o) in old.enumerated() {
            if let n = new.indices.first(where: { !taken.contains($0) && abs(new[$0].timeIntervalSince(o)) < 60 }) { taken.insert(n); c.update[i] = n } else { c.remove.append(i) }
        }
        c.add = new.indices.filter { !taken.contains($0) }
        return c
    }
    // The days a schedule speaks for: the week the Mac read off it, if that is a week and holds every shift on it. Without one (an
    // older Mac), only the days it has shifts on.
    static func windows(week: [Double]?, starts: [Date], cal: Calendar = .current) -> [DateInterval] {
        if let w = week, w.count == 2 {
            let a = Date(timeIntervalSince1970: w[0]), b = Date(timeIntervalSince1970: w[1]), days = b.timeIntervalSince(a) / 86400
            if days > 6.9, days < 7.1, starts.allSatisfy({ $0 >= a && $0 < b }) { return [DateInterval(start: a, end: b)] }
        }
        return Set(starts.map { cal.startOfDay(for: $0) }).sorted().compactMap { d in cal.date(byAdding: .day, value: 1, to: d).map { DateInterval(start: d, end: $0) } }
    }
    static func said(shifts: Int, removed: Int) -> String {
        "\(shifts) shift\(shifts == 1 ? "" : "s") in your Calendar." + (removed == 0 ? "" : removed == 1 ? " One that’s off the schedule was removed." : " \(removed) that are off the schedule were removed.")
    }
}
