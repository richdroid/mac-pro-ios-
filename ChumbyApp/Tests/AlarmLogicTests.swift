import Foundation

// Tests for the alarm rules the phone works out for itself: what the Chumby's newest-wins rule will switch off, the safety
// net every save passes, the changes a save applies, the calendar planner and what it may drop, and when an alarm really
// rings. Nothing here touches a Chumby or a calendar. Run with ci/chumby-tests.sh (plain swiftc on the Mac; the files under
// test import only Foundation).

var failures = 0, checks = 0
func expect(_ ok: @autoclosure () -> Bool, _ what: String, line: Int = #line) {
    checks += 1
    if !ok() { failures += 1; print("FAIL line \(line): \(what)") }
}
func refused(_ work: () throws -> Void) -> Bool {
    do { try work(); return false } catch ChumbyError.refused { return true } catch { return false }
}
func section(_ name: String) { print("· \(name)") }

// A fixed "now": Wednesday 2026-11-11 09:00 in New York (the script sets TZ), well clear of a clock change.
var ny = Calendar(identifier: .gregorian)
ny.timeZone = TimeZone(identifier: "America/New_York")!
func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Date { ny.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))! }
let now = at(2026, 11, 11, 9)
func mins(_ d: Date) -> String { String(Int(d.timeIntervalSince1970 / 60)) }

func alarm(_ name: String, _ when: String, _ time: String, on: Bool = true) -> Alarm {
    var a = Alarm(); a.name = name; a.when = when; a.time = time; a.enabled = on ? "1" : "0"; a.type = "beep"; a.arg = "Beep"
    return a
}
func once(_ name: String, _ d: Date, on: Bool = true) -> Alarm { alarm(name, "once", mins(d), on: on) }
func state(_ alarms: [Alarm], clock: Date = now) -> ChumbyState {
    var s = ChumbyState(); s.alarms = alarms; s.now = clock.timeIntervalSince1970; s.calOverride = 1; s.skipKnown = true; s.reindex()
    return s
}

// MARK: Newest wins
// A Stop as one lane sees it.
func stoppedHere(_ e: [BackupPlan.Entry], now: Date, name: String? = nil) -> BackupPlan.Result { BackupPlan.stopped([e], now: now, name: name)[0] }
func stoppedOnIt(_ e: [BackupPlan.Entry], now: Date, at: Date?, name: String? = nil) -> BackupPlan.Result { BackupPlan.stoppedThere([e], now: now, at: at, name: name)[0] }

section("newest wins")
do {
    let daily = alarm("omg", "daily", "660"), week = alarm("hell nah", "weekday", "885")
    let cal = once("Calendar: Shift", at(2026, 11, 11, 14, 40)), nap = once("Nap", at(2026, 11, 11, 10))
    let saved = [daily, week, cal, nap]
    let new = alarm("New", "daily", "420")
    expect(ChumbyState.switchedOff(saved: saved, sending: saved + [new]) == [0, 1], "a new alarm switches his other alarms off, never the calendar's or a nap")
    expect(ChumbyState.switchedOff(saved: saved, sending: saved).isEmpty, "nothing new, nothing switched off")
    var off = new; off.enabled = "0"
    expect(ChumbyState.switchedOff(saved: saved, sending: saved + [off]).isEmpty, "an alarm added switched off isn't new")
    expect(ChumbyState.switchedOff(saved: saved + [off], sending: saved + [new]).isEmpty, "switching on an alarm already in the list isn't new (how a just-this-once goes in)")
    let newCal = once("Calendar: Dentist", at(2026, 11, 12, 11))
    expect(ChumbyState.switchedOff(saved: saved, sending: saved + [newCal]).isEmpty, "a calendar alarm never switches the others off")
    var moved = daily; moved.time = "700"
    expect(ChumbyState.switchedOff(saved: saved, sending: [moved, week, cal, nap]) == [1], "an alarm given a new time counts as new")
}

// MARK: The safety net
section("the safety net")
do {
    let soon = once("", at(2026, 11, 11, 10)), later = alarm("omg", "daily", "1320")     // 10:00 today, 22:00 daily
    let cal = once("Calendar: Shift", at(2026, 11, 12, 5))                               // 20 h off
    let saved = [soon, later, cal]
    expect(refused { _ = try AlarmWriter.check(saved: saved, sending: [later, cal], permit: SavePermit(), clock: now) }, "an alarm due within 3 h can't vanish without the user's say")
    expect(!refused { _ = try AlarmWriter.check(saved: saved, sending: [later, cal], permit: SavePermit(userOff: [soon.key]), clock: now) }, "deleted by hand, it may")
    var offSoon = soon; offSoon.enabled = "0"
    expect(refused { _ = try AlarmWriter.check(saved: saved, sending: [offSoon, later, cal], permit: SavePermit(), clock: now) }, "nor be switched off")
    let new = alarm("New", "daily", "420")
    expect(refused { _ = try AlarmWriter.check(saved: saved, sending: saved + [new], permit: SavePermit(), clock: now) }, "a new alarm whose newest-wins would silence one due within 3 h is refused")
    expect(!refused { _ = try AlarmWriter.check(saved: saved, sending: saved + [new], permit: SavePermit(userOff: [soon.key]), clock: now) }, "unless the editor showed it first")
    expect(!refused { _ = try AlarmWriter.check(saved: [later, cal], sending: [later, cal, new], permit: SavePermit(), clock: now) }, "newest-wins on an alarm 13 h off needs no say")
    expect(refused { _ = try AlarmWriter.check(saved: saved, sending: [soon, later], permit: SavePermit(), clock: now) }, "a calendar wake due within 24 h can't be dropped unexplained")
    let force = try? AlarmWriter.check(saved: saved, sending: [soon, later], permit: SavePermit(deliberate: [cal.key]), clock: now)
    expect(force == true, "a calendar wake whose event is gone is dropped on purpose, and says so to the Chumby")
    let far = once("Calendar: Shift", at(2026, 11, 14, 5))
    let noForce = try? AlarmWriter.check(saved: [far], sending: [], permit: SavePermit(), clock: now)
    expect(noForce == false, "one three days off is the plan's to drop")
    // A calendar update may touch nothing else.
    let only = SavePermit(calendarOnly: true)
    expect(refused { _ = try AlarmWriter.check(saved: [later, cal], sending: [cal], permit: only, clock: now) }, "a calendar update can't remove another alarm")
    var laterOff = later; laterOff.enabled = "0"
    expect(refused { _ = try AlarmWriter.check(saved: [later, cal], sending: [laterOff, cal], permit: only, clock: now) }, "nor switch one off")
    let stale = once("Old", at(2026, 11, 10, 9))
    expect(!refused { _ = try AlarmWriter.check(saved: [stale, later, cal], sending: [later, cal], permit: only, clock: now) }, "a one-off long past may be cleared along the way")
    expect(ChumbyState.isExpired(stale, chumby: now) && !ChumbyState.isExpired(once("x", at(2026, 11, 11, 8)), chumby: now), "expired means two hours past, by the Chumby's clock")
    expect(!ChumbyState.isExpired(stale, chumby: nil), "with no Chumby clock nothing counts as expired")
}

// MARK: Reading the list
section("reading the list")
do {
    let a = alarm("omg", "daily", "660"), b = once("x (just this once)", at(2026, 11, 11, 10, 10), on: false)
    var bOn = b; bOn.enabled = "1"
    let expected = AlarmWriter.listed([a, b])
    expect(!AlarmWriter.trusts(read: [a], expected: expected, since: 0.1), "a copy from before the last save isn't trusted straight after it")
    expect(AlarmWriter.trusts(read: [a, b], expected: expected, since: 0.1), "the list that save left is")
    expect(!AlarmWriter.trusts(read: [a, bOn], expected: expected, since: 1), "on and off are told apart")
    expect(AlarmWriter.trusts(read: [a], expected: expected, since: 7), "after a few seconds the Chumby's own word stands")
    expect((try? AlarmWriter.strict(Data(#"{"ok":true}"#.utf8))) == nil, "an answer with no alarm list isn't a list of no alarms")
    expect((try? AlarmWriter.strict(Data(#"{"ok":true,"alarms":[]}"#.utf8))) == nil, "nor one without the Chumby's clock")
    expect((try? AlarmWriter.strict(Data(#"{"ok":true,"now":1794361993,"alarms":[{"name":"omg","enabled":"1","time":"660","when":"daily"}]}"#.utf8)))?.alarms.count == 1, "a whole answer is read")
    expect((try? AlarmWriter.strict(Data("<html>502</html>".utf8))) == nil, "an error page isn't a state")
    var s = state([]); s.now = 100
    expect(!ChumbyState.answered(s, since: Date(timeIntervalSince1970: 100)) && ChumbyState.answered(s, since: Date(timeIntervalSince1970: 99)), "an answer counts only if made after the request")
}

// MARK: Changes
section("changes")
do {
    let a = alarm("omg", "daily", "660", on: false), b = alarm("hell nah", "weekday", "885")
    var s = state([a, b])
    AlarmChange.toggle(a, true).apply(&s)
    expect(s.alarms[0].isOn, "toggle on")
    AlarmChange.toggle(a, true).apply(&s)
    expect(s.alarms.count == 2 && s.alarms[0].isOn, "the same change twice does nothing more")
    let ghost = alarm("gone", "daily", "100", on: false)
    expect(AlarmChange.toggle(ghost, true).refusal(in: s) != nil, "switching on an alarm that isn't there is refused, not counted as done")
    expect(AlarmChange.toggle(ghost, false).refusal(in: s) == nil && AlarmChange.delete(ghost).refusal(in: s) == nil, "switching off or deleting what's gone is already done")
    expect(AlarmChange.toggle(a, true).refusal(in: s) == nil, "one that's there is fine")
    var moved = b; moved.time = "900"
    AlarmChange.replace(b, moved).apply(&s)
    expect(s.alarms.count == 2 && s.alarms[1].time == "900", "replace edits in place")
    AlarmChange.delete(moved).apply(&s)
    expect(s.alarms.count == 1, "delete")
    AlarmChange.add(b).apply(&s); AlarmChange.add(b).apply(&s)
    expect(s.alarms.count == 2, "add once")
    // A placeholder is reused before the list grows.
    var p = Alarm(); p.enabled = "0"; p.time = "0"; p.name = ""; p.type = "beep"
    var t = state([p, b])
    AlarmChange.add(alarm("n", "daily", "1")).apply(&t)
    expect(t.alarms.count == 2 && t.alarms[0].name == "n", "an empty place is used first")
    expect(AlarmChange.toggle(a, false).permit(in: s).userOff == [a.key] && AlarmChange.toggle(a, true).permit(in: s).userOff.isEmpty, "only switching off is a loss by hand")
}

section("his usual alarm")
do {
    let hell = alarm("hell nah", "weekday", "885", on: false), omg = alarm("omg", "daily", "660", on: false)
    let cal = once("Calendar: Shift", at(2026, 11, 12, 14, 40), on: false), pastOne = once("", at(2026, 11, 10, 10), on: false)
    var nap = once("Nap", at(2026, 11, 10, 16), on: false); nap.enabled = "0"
    let s = state([pastOne, cal, nap, hell, omg])
    expect(s.usualAlarm(rings: [])?.name == "hell nah", "with no ring on record, the first of his own repeating alarms")
    expect(s.usualAlarm(rings: [Ring(t: 100, name: "hell nah"), Ring(t: 200, name: "omg"), Ring(t: 300, name: "Calendar: Shift"), Ring(t: 400, name: "")])?.name == "omg", "else the one that rang most recently; calendar alarms, naps and one-offs never count")
    var on = omg; on.enabled = "1"
    expect(state([hell, on]).usualAlarm(rings: [Ring(t: 200, name: "omg")])?.name == "hell nah", "an alarm already on isn't offered")
    expect(state([cal, nap, pastOne]).usualAlarm(rings: []) == nil, "nothing of his own to offer, nothing offered")
    var t = state([hell, omg]); let saved = t.alarms
    AlarmChange.toggle(omg, true).apply(&t)
    expect(ChumbyState.switchedOff(saved: saved, sending: t.alarms).isEmpty && t.alarms[1].isOn && !t.alarms[0].isOn, "turning it on touches no other alarm")
}

section("naps")
do {
    let real = Int(Date().timeIntervalSince1970 / 60)
    var s = state([alarm("omg", "daily", "660")], clock: Date())
    s.addNap(at: real + 20)
    expect(s.alarms.filter { $0.name == "Nap" }.count == 1, "a nap is one alarm")
    let first = s.alarms.first { $0.name == "Nap" }!
    expect(first.backup == "0" && first.backupDelay == "5" && first.when == "once", "never the stock backup beeper, and a delay the Chumby accepts")
    s.addNap(at: real + 20)
    expect(s.alarms.filter { $0.name == "Nap" }.count == 1, "the same minute twice is one nap (the 11-05 double ring)")
    let saved = s.alarms
    let permit = s.napPermit()
    s.addNap(at: real + 40)
    expect(s.alarms.filter { $0.name == "Nap" }.count == 1 && s.alarms.contains { $0.name == "Nap" && $0.time == String(real + 40) }, "a new nap replaces the one still to come")
    expect(!refused { _ = try AlarmWriter.check(saved: saved, sending: s.alarms, permit: permit, clock: Date()) }, "a second nap from the control passes the safety net")
    expect(refused { _ = try AlarmWriter.check(saved: saved, sending: s.alarms, permit: SavePermit(), clock: Date()) }, "which, unsaid, would refuse it (the bug)")
    expect(ChumbyState.switchedOff(saved: saved, sending: s.alarms).isEmpty, "a nap never switches his alarms off")
    AlarmChange.cancelNap.apply(&s)
    expect(!s.alarms.contains { $0.name == "Nap" }, "cancel removes it")
    // A nap already ringing (its minute has passed) is left to finish.
    var r = state([once("Nap", Date().addingTimeInterval(-120))], clock: Date())
    r.addNap(at: real + 30)
    expect(r.alarms.filter { $0.name == "Nap" }.count == 2, "a nap that's already gone off is left alone")
}

// MARK: When it rings
section("when it rings")
do {
    // Wed 11 Nov 2026, 09:00.
    expect(alarm("", "daily", "660").nextFire(after: now, calendar: ny) == at(2026, 11, 11, 11), "daily, later today")
    expect(alarm("", "daily", "480").nextFire(after: now, calendar: ny) == at(2026, 11, 12, 8), "daily, already past today")
    expect(alarm("", "weekend", "480").nextFire(after: now, calendar: ny) == at(2026, 11, 14, 8), "weekend is Saturday")
    expect(alarm("", "weekday", "480").nextFire(after: at(2026, 11, 13, 9), calendar: ny) == at(2026, 11, 16, 8), "weekday skips the weekend")
    expect(alarm("", "sunday", "480").nextFire(after: now, calendar: ny) == at(2026, 11, 15, 8), "a named day")
    expect(alarm("", "wednesday", "480").nextFire(after: now, calendar: ny) == at(2026, 11, 18, 8), "today's, already past, is next week")
    expect(alarm("", "daily", "660", on: false).nextFire(after: now, calendar: ny) == nil, "off never rings")
    expect(once("", at(2026, 11, 11, 8)).nextFire(after: now, calendar: ny) == nil, "a one-off in the past never rings")
    // Clocks forward, Sunday 8 March 2026: 2:30 doesn't exist, and the alarm rings at the next time that does.
    let spring = alarm("", "daily", "150").nextFire(after: at(2026, 3, 7, 12), calendar: ny)
    expect(spring != nil && spring! >= at(2026, 3, 8, 3) && spring! <= at(2026, 3, 8, 3, 30), "an alarm in the missing hour rings just after it, not a day late")
    expect(alarm("", "daily", "420").nextFire(after: at(2026, 3, 7, 12), calendar: ny) == at(2026, 3, 8, 7), "7:00 stays 7:00 by the clock across the change")
    expect(at(2026, 3, 8, 7).timeIntervalSince(at(2026, 3, 7, 7)) == 23 * 3600, "(that night really is an hour short)")
    // Clocks back, Sunday 1 November 2026: 1:30 happens twice, and it rings once, the first time.
    let fall = alarm("", "daily", "90").nextFire(after: at(2026, 10, 31, 12), calendar: ny)!
    expect(alarm("", "daily", "90").nextFire(after: fall, calendar: ny)! .timeIntervalSince(fall) > 23 * 3600, "an alarm in the repeated hour rings once that night")
}

section("away from home")
do {
    // The phone (the script's TZ) is in New York; the Chumby says it's five hours ahead (London in winter).
    let day = alarm("", "daily", "420")                                      // 7:00 by the Chumby's clock
    let t = at(2026, 11, 11, 9).timeIntervalSince1970                        // 09:00 New York = 14:00 London
    ChumbyClock.note(local: "2026-11-11T14:00", now: t)
    expect(day.nextFire(after: now) == at(2026, 11, 12, 2), "a 7:00 alarm rings at 7:00 where the Chumby is (2 AM for the phone), not 7:00 where the phone is")
    ChumbyClock.note(local: "2026-11-11T09:00", now: t)
    expect(day.nextFire(after: now) == at(2026, 11, 12, 7), "at home the phone's own calendar is used")
    ChumbyClock.note(local: "2026-11-11T09:07", now: t + 400)
    expect(day.nextFire(after: now) == at(2026, 11, 12, 7), "a few seconds between the two clocks is not another time zone")
    ChumbyClock.note(local: "garbage", now: t)
    expect(day.nextFire(after: now) == at(2026, 11, 12, 7), "an unreadable clock changes nothing")
    ChumbyClock.reset()
    var tone = alarm("x", "daily", "420"); tone.auto_dismiss = "1"
    var music = tone; music.type = "audio"; music.arg = "pandora"
    let form = state([tone, music]).alarmForm()
    expect(form.contains { $0.0 == "0_auto_dismiss" && $0.1 == "0" } && form.contains { $0.0 == "1_auto_dismiss" && $0.1 == "1" }, "a tone is never saved as ending by itself (it wouldn't ring); music may be")
}

section("calendar days and the skip")
do {
    let daily = alarm("omg", "daily", "660")                                   // 11:00
    let cal = once("Calendar: Shift", at(2026, 11, 11, 14, 40))
    var s = state([daily, cal])
    expect(s.ring(of: daily, after: now) == at(2026, 11, 12, 11), "on a calendar day the repeating alarm is passed over")
    expect(s.nextRing(after: now)?.alarm.name == "Calendar: Shift", "so the calendar's is what rings next")
    s.calOverride = 0
    expect(s.ring(of: daily, after: now) == at(2026, 11, 11, 11), "unless he switched that off")
    s.calOverride = 1
    var offCal = cal; offCal.enabled = "0"
    // 12-04: the app switches a day's calendar alarm off only when an earlier alarm of his has taken the day (a skip by
    // hand takes it off the Chumby), so one that's off keeps the day a calendar day: the daily default stays quiet.
    expect(state([daily, offCal]).ring(of: daily, after: now) == at(2026, 11, 12, 11), "a calendar alarm held off keeps the daily quiet that day")
    let oneOff = once("Dentist", at(2026, 11, 11, 10))
    expect(state([oneOff, cal]).ring(of: oneOff, after: now) == at(2026, 11, 11, 10), "a one-off of his own still rings on a calendar day")
    // The one skip, pinned to one ring.
    var k = state([daily])
    k.skipped = SkippedAlarm(name: "omg", at: at(2026, 11, 11, 11).timeIntervalSince1970, when: "daily")
    expect(k.ring(of: daily, after: now) == at(2026, 11, 12, 11), "the skipped ring is passed over, once")
    expect(k.ring(of: daily, after: now, skip: false) == at(2026, 11, 11, 11), "and can be asked for all the same")
    let other = alarm("other", "daily", "660")
    k.alarms.append(other)
    expect(k.ring(of: other, after: now) == at(2026, 11, 11, 11), "another alarm at the same minute isn't skipped with it")
}

section("just this once")
do {
    let usual = alarm("omg", "daily", "660")
    var one = once(JustOnce.name(for: usual), at(2026, 11, 11, 11, 20))
    var s = state([usual, one])
    s.skipped = SkippedAlarm(name: "omg", at: at(2026, 11, 11, 11).timeIntervalSince1970, when: "daily")
    var j = s.justOnce(now: now)
    expect(j?.pinned == true && j?.original?.name == "omg" && j?.usual == at(2026, 11, 11, 11), "a one-off behind its skip is found with the alarm it stands in for")
    expect(s.nextRing(after: now)?.at == at(2026, 11, 11, 11, 20), "and it's what rings next")
    s.skipped = nil
    j = s.justOnce(now: now)
    expect(j?.pinned == false && j?.usual != nil, "without the skip, both would ring, and it's known")
    one.enabled = "0"
    expect(state([usual, one]).justOnce(now: now) == nil, "a one-off that's switched off stands in for nothing")
    let unnamed = alarm("", "daily", "600")
    expect(JustOnce.name(for: unnamed) == "10:00 AM alarm (just this once)", "an unnamed alarm's one-off is named by its time")
    expect(JustOnce.isOne(once("x (just this once)", now)) && !JustOnce.isOne(alarm("x (just this once)", "daily", "1")), "only a one-off is one")
}

// MARK: The calendar planner
section("the calendar planner")
func event(_ id: String, _ title: String, _ start: Date, hours: Double = 8, cal: String = "Home", allDay: Bool = false) -> CalEvent {
    CalEvent(id: id, title: title, calendar: cal, start: start, end: start.addingTimeInterval(hours * 3600), allDay: allDay)
}
do {
    var r = WakeRules(); r.enabled = true            // work 160 min, other 90, travel +30, 3 days ahead
    let shift = event("s1", "CR Shift: Screener", at(2026, 11, 11, 18))
    var p = WakePlanner.plan([shift], rules: r, now: now, calendar: ny)
    expect(p.count == 1 && p[0].wake == at(2026, 11, 11, 15, 20) && p[0].isWork, "work wakes 2 h 40 min before")
    var dentist = event("d1", "Dentist", at(2026, 11, 12, 13), hours: 1)
    p = WakePlanner.plan([dentist], rules: r, now: now, calendar: ny)
    expect(p[0].wake == at(2026, 11, 12, 11, 30) && !p[0].isWork, "anything else 1 h 30 min before")
    dentist.hasLocation = true
    expect(WakePlanner.plan([dentist], rules: r, now: now, calendar: ny)[0].wake == at(2026, 11, 12, 11), "plus travel when it has a place")
    // 11-26: the rule's own lead stays known whatever the day's own (the menu's "usual")
    expect(WakePlanner.plan([dentist], rules: r, now: now, calendar: ny)[0].ruleLead == 120, "a day's rule lead: anything else plus travel")
    var ro = r; ro.leadOverrides[WakePlanner.plan([shift], rules: r, now: now, calendar: ny)[0].key] = 45
    let po = WakePlanner.plan([shift], rules: ro, now: now, calendar: ny)[0]
    expect(po.lead == 45 && po.ruleLead == 160 && po.custom, "a day's own lead leaves its rule lead as it was")
    expect(WakePlanner.mentions("Workout", ["work"]) == false && WakePlanner.mentions("Work: late", ["work"]) && WakePlanner.mentions("My Day Off!", ["day off"]), "words match whole words only")
    // One wake a day: the first thing.
    p = WakePlanner.plan([event("a", "Dentist", at(2026, 11, 12, 10), hours: 1), event("s2", "Shift", at(2026, 11, 12, 18))], rules: r, now: now, calendar: ny)
    expect(p.count == 1 && p[0].title == "Dentist", "one wake a day, for the first thing")
    // The first thing's wake already past: nothing planned for that day (the Chumby keeps the shift's wake; see keep).
    p = WakePlanner.plan([event("a", "Dentist", at(2026, 11, 11, 9, 30), hours: 1), shift], rules: r, now: now, calendar: ny)
    expect(p.isEmpty, "a day whose first wake has passed plans nothing")
    // Days off.
    let off = event("o", "Day off", at(2026, 11, 12, 0), hours: 24, allDay: true)
    p = WakePlanner.plan([off, event("s3", "Shift", at(2026, 11, 12, 18)), event("d2", "Dentist", at(2026, 11, 12, 19), hours: 1)], rules: r, now: now, calendar: ny)
    expect(p.count == 1 && p[0].title == "Dentist", "a day off cancels work, and the dentist still happens")
    // Things that never wake.
    var free = event("f", "Shift", at(2026, 11, 12, 18)); free.free = true
    var declined = event("g", "Shift", at(2026, 11, 13, 18)); declined.declined = true
    var canceled = event("h", "Shift", at(2026, 11, 14, 18)); canceled.canceled = true
    expect(WakePlanner.plan([free, declined, canceled, event("b", "Mum's birthday", at(2026, 11, 12, 12))], rules: r, now: now, calendar: ny).isEmpty, "free, declined, canceled and ignored words never wake")
    // 12-22: deliveries never wake, whoever sends them; the rest still gets its 90 minutes; work is never a notice.
    expect(WakePlanner.plan([event("wm", "Walmart Delivery 2000159174587", at(2026, 11, 12, 7), hours: 2), event("az", "Amazon package out for delivery", at(2026, 11, 13, 9)),
                             event("fx", "FedEx delivery window", at(2026, 11, 14, 10)), event("ups", "Your parcel is on its way", at(2026, 11, 15, 10))], rules: r, now: now, calendar: ny).isEmpty, "deliveries and parcels never set a wake")
    p = WakePlanner.plan([event("wm2", "Walmart Delivery", at(2026, 11, 12, 7), hours: 2), event("dn", "Dentist", at(2026, 11, 12, 11), hours: 1)], rules: r, now: now, calendar: ny)
    expect(p.count == 1 && p[0].title == "Dentist" && p[0].lead == 90, "a delivery leaves the day's first real thing its own 90-minute wake")
    expect(WakePlanner.plan([event("ws", "CR Shift: Delivery desk", at(2026, 11, 12, 18))], rules: r, now: now, calendar: ny).count == 1, "a shift that says delivery is still work")
    expect(WakePlanner.plan([event("ret", "Return package at UPS", at(2026, 11, 12, 11))], rules: r, now: now, calendar: ny).count == 1, "an errand that says package still wakes")
    expect(WakePlanner.plan([event("trk", "Tracking down Mum's present", at(2026, 11, 12, 11))], rules: r, now: now, calendar: ny).count == 1, "nor do tracking or carrier words alone count as a notice")
    var ex = r; ex.excludedCalendars = ["Home"]
    expect(WakePlanner.plan([shift], rules: ex, now: now, calendar: ny).isEmpty, "nor a calendar switched off")
    var wc = r; wc.workCalendars = ["Rota"]
    expect(WakePlanner.plan([event("x", "Screener", at(2026, 11, 12, 18), cal: "Rota")], rules: wc, now: now, calendar: ny)[0].isWork, "a work calendar makes everything in it work")
    // The small hours: a 4 AM shift is its own day unless he's up for it anyway.
    let dinner = event("e", "Dinner", at(2026, 11, 11, 19), hours: 2), early = event("z", "Shift", at(2026, 11, 12, 4))
    p = WakePlanner.plan([dinner, early], rules: r, now: now, calendar: ny)
    expect(p.count == 2 && p[1].wake == at(2026, 11, 12, 1, 20), "a 4 AM shift after an evening out gets its own alarm")
    expect(p[1].shortNight != nil, "and the short night is said")
    let party = event("e2", "Party", at(2026, 11, 11, 22), hours: 5)
    p = WakePlanner.plan([party, event("z2", "Afters", at(2026, 11, 12, 3, 30), hours: 1)], rules: r, now: now, calendar: ny)
    expect(p.count == 1 && p[0].title == "Party", "something at 3:30 AM that the night runs into belongs to the night before")
    // How far ahead.
    // 12-13: every wake-up in the next week, not the next three (his Sat 12-19 overtime reached the Chumby only once
    // Wednesday's ring had passed and the app happened to run).
    let many = (0..<9).map { event("m\($0)", "Shift", at(2026, 11, 12 + $0, 18)) }
    let week = WakePlanner.plan(many, rules: r, now: now, calendar: ny)
    expect(week.count == 6 && week.last?.wake == at(2026, 11, 17, 15, 20), "every wake-up in the next 7 days (11-18 15:20 is 7 days 6 h off): \(week.count)")
    var three = r; three.daysAhead = 3
    expect(WakePlanner.plan(many, rules: three, now: now, calendar: ny).count == 6, "a \"plan ahead 3\" saved by an older build no longer cuts the week")
    expect(!WakePlanner.plan(many, rules: r, now: now, calendar: ny).contains { $0.wake > now.addingTimeInterval(WakePlanner.window) }, "nothing past the week")
    // The Chumby holds 16: his own alarms stay, two slots stay free, and the soonest wake-ups take the rest.
    expect(WakePlanner.fit(week, others: 3).count == 6 && WakePlanner.fit(week, others: 9).count == 5 && WakePlanner.fit(week, others: 9).last?.wake == week[4].wake, "the soonest that fit beside his own")
    expect(WakePlanner.fit(week, others: 15).isEmpty && WakePlanner.room(others: 20) == 0, "a full Chumby gets none, never a negative room")
    // A day's own choices.
    var e = r; let key = WakePlanner.key(shift)
    e.leadOverrides[key] = 200
    expect(WakePlanner.plan([shift], rules: e, now: now, calendar: ny)[0].wake == at(2026, 11, 11, 14, 40), "a day's own lead")
    e.dayEdits[key] = DayEdit(wakeAt: at(2026, 11, 11, 15).timeIntervalSince1970, label: "Early")
    p = WakePlanner.plan([shift], rules: e, now: now, calendar: ny)
    expect(p[0].wake == at(2026, 11, 11, 15) && p[0].exact && p[0].custom && WakePlanner.alarmName(p[0]) == "Calendar: Early", "a day's own time and label")
    e.dayEdits[key] = DayEdit(wakeAt: at(2026, 11, 11, 19).timeIntervalSince1970)
    expect(WakePlanner.plan([shift], rules: e, now: now, calendar: ny)[0].wake == at(2026, 11, 11, 14, 40), "a set time after the event starts is ignored")
    e = r; e.skipped = [key]
    expect(WakePlanner.plan([shift], rules: e, now: now, calendar: ny)[0].skipped, "a day switched off stays in the plan, marked")
    expect(WakePlanner.alarmName(title: "CR Shift: Screener / Backup Expediter") == "Calendar: CR Shift: Screener / Backup Ex", "long titles are cut the way the Chumby holds them")
    var changed = r; changed.workLead = 200
    var skippedOnly = r; skippedOnly.skipped = ["x"]
    expect(WakePlanner.signature(changed) != WakePlanner.signature(r) && WakePlanner.signature(skippedOnly) == WakePlanner.signature(r), "a rule change is told from a day's own choice")
}

section("what a calendar update may drop")
do {
    var r = WakeRules(); r.enabled = true
    let shift = event("s1", "Shift", at(2026, 11, 11, 18))
    let held = once("Calendar: Shift", at(2026, 11, 11, 15, 20))
    let due = at(2026, 11, 11, 15, 20)
    // The 11-04 case: an earlier event that day, its wake already past, so the plan has nothing for the day.
    let dentist = event("a", "Dentist", at(2026, 11, 11, 9, 30), hours: 1)
    var plan = WakePlanner.plan([dentist, shift], rules: r, now: now, calendar: ny)
    expect(CalendarKeep(plan: plan, events: [dentist, shift]).verdict(held, due: due) == .keep, "the plan stopped choosing it, the shift is still on: the wake stays")
    expect(CalendarKeep(plan: [], events: [dentist]).verdict(held, due: due) == .gone, "its event deleted: it goes")
    var declined = shift; declined.declined = true
    expect(CalendarKeep(plan: [], events: [declined]).verdict(held, due: due) == .gone, "declined: it goes")
    expect(CalendarKeep(plan: [], events: []).verdict(held, due: due) == .keep, "a calendar that read as empty proves nothing")
    var s = r; s.skipped = [WakePlanner.key(shift)]
    plan = WakePlanner.plan([shift], rules: s, now: now, calendar: ny)
    expect(CalendarKeep(plan: plan, events: [shift]).verdict(held, due: due) == .userChose, "switched off for that day by hand: the user's call")
    // The rule changed by hand: 2 h 40 becomes 3 h 20, and the old time must not ring beside the new.
    var longer = r; longer.workLead = 200
    plan = WakePlanner.plan([shift], rules: longer, now: now, calendar: ny)
    expect(CalendarKeep(plan: plan, events: [shift]).verdict(held, due: due) == .keep, "a wake that moved for no known reason still rings at its old time too")
    expect(CalendarKeep(plan: plan, events: [shift], rulesChanged: true).verdict(held, due: due) == .userChose, "moved because he changed the rule: replaced")
    expect(CalendarKeep(plan: plan, events: [shift], off: true).verdict(held, due: due) == .userChose, "the calendar switched off by hand: it goes")

    // The whole update, on a list.
    let mine = alarm("omg", "daily", "660", on: false)
    var tpl = Alarm(); tpl.type = "audio"; tpl.arg = "pandora"; tpl.param = "1##Station"; tpl.param_description = "Station"; tpl.snooze = "9"
    plan = WakePlanner.plan([shift], rules: r, now: now, calendar: ny)
    var st = state([mine])
    var permit = st.applyCalendar(plan, settings: tpl, keep: CalendarKeep(plan: plan, events: [shift]))
    expect(st.alarms.count == 2 && st.alarms[1].name == "Calendar: Shift" && st.alarms[1].time == mins(due) && st.alarms[1].arg == "pandora" && st.alarms[1].backup == "0", "a wake is added, ringing with the calendar's own set")
    expect(permit.calendarOnly && !refused { _ = try AlarmWriter.check(saved: [mine], sending: st.alarms, permit: permit, clock: now) }, "and passes the safety net")
    let before = ChumbyAPI.form(st.alarmForm())
    _ = st.applyCalendar(plan, settings: tpl, keep: CalendarKeep(plan: plan, events: [shift]))
    expect(ChumbyAPI.form(st.alarmForm()) == before, "the same plan again changes nothing, so nothing is saved")
    // The plan drops the day (the 11-04 case): the Chumby keeps the wake.
    let saved = st.alarms
    plan = WakePlanner.plan([dentist, shift], rules: r, now: now, calendar: ny)
    permit = st.applyCalendar(plan, settings: tpl, keep: CalendarKeep(plan: plan, events: [dentist, shift]))
    expect(st.alarms.contains { $0.name == "Calendar: Shift" && $0.isOn }, "a wake due today survives the plan dropping its day")
    expect(!refused { _ = try AlarmWriter.check(saved: saved, sending: st.alarms, permit: permit, clock: now) }, "(and that save is allowed)")
    // An empty read never clears a wake, near or far.
    let thursday = once("Calendar: Shift", at(2026, 11, 13, 15, 20))
    var far = state([mine, held, thursday])
    _ = far.applyCalendar([], settings: tpl, keep: CalendarKeep(plan: [], events: []))
    expect(far.alarms.filter { $0.isCalendar && $0.isOn }.count == 2, "a calendar read as empty leaves every wake, the one days off too")
    // Switched off by hand: all go, with his say.
    var offState = state([mine, held, thursday])
    permit = offState.applyCalendar([], settings: tpl, keep: CalendarKeep(plan: plan, events: [shift], off: true))
    expect(!offState.alarms.contains { $0.isCalendar } && permit.userOff.contains(held.key), "the calendar switched off takes its alarms with it")
    expect(!refused { _ = try AlarmWriter.check(saved: [mine, held, thursday], sending: offState.alarms, permit: permit, clock: now) }, "(allowed, as his own doing)")
    expect(offState.alarms.contains { $0.same(mine) }, "his own alarm is untouched throughout")
    // With the calendar's alarms gone, the day is no longer a calendar day: a repeating alarm of his that's on rings
    // again that very day. One he switched off stays off (nothing switches an alarm on for him), and then nothing is
    // set, which the Alarms card says ("No alarm set. Sleep in.").
    let daily = alarm("daily", "daily", "900")                                  // 15:00, on
    expect(state([daily, held]).ring(of: daily, after: now) == at(2026, 11, 12, 15), "(with the calendar's wake there, his repeating alarm waits a day)")
    var gone = state([daily, mine, held])
    _ = gone.applyCalendar([], settings: tpl, keep: CalendarKeep(plan: plan, events: [shift], off: true))
    expect(gone.ring(of: daily, after: now) == at(2026, 11, 11, 15), "the calendar switched off gives his repeating alarm its day back")
    expect(offState.nextRing(after: now) == nil, "with only alarms he'd switched off left, nothing is set, and that's what is shown")
    // A day's own sound is marked as its own.
    var own = Alarm(); own.type = "beep"; own.arg = "Chime"; own.param_description = "Chime"; own.snooze = "15"
    var e = r; e.dayEdits[WakePlanner.key(shift)] = DayEdit(own: own)
    plan = WakePlanner.plan([shift], rules: e, now: now, calendar: ny)
    var o = state([mine])
    _ = o.applyCalendar(plan, settings: tpl, keep: CalendarKeep(plan: plan, events: [shift]))
    expect(o.alarms[1].isOwn && o.alarms[1].arg == "Chime" && o.alarms[1].snooze == "15", "a day's own sound is kept and marked")
    expect(o.alarmForm().contains { $0.0 == "1_own" && $0.1 == "1" }, "and every save says so, or the Chumby puts the shared set back")
}

section("a calendar day moved, then back to the calendar's time")
do {
    // The 11-24 case: a 12:45 appointment (90 min lead: 11:15), moved to 9:44 for that day, then sent back.
    var r = WakeRules(); r.enabled = true
    let appt = event("r1", "Removery", at(2026, 11, 11, 12, 45), hours: 1)
    let moved = at(2026, 11, 11, 9, 44), usual = at(2026, 11, 11, 11, 15)
    var m = r; m.dayEdits[WakePlanner.key(appt)] = DayEdit(wakeAt: moved.timeIntervalSince1970)
    var plan = WakePlanner.plan([appt], rules: m, now: now, calendar: ny)
    expect(plan.count == 1 && plan[0].wake == moved && plan[0].exact && plan[0].usualWake == usual, "a moved day keeps the calendar's own time beside its own")
    var tpl = Alarm(); tpl.type = "beep"; tpl.arg = "Beep"
    // The move: the Chumby held the 11:15; it is replaced by the 9:44, never kept beside it (the day is the user's call).
    var st = state([once("Calendar: Removery", usual)])
    var permit = st.applyCalendar(plan, settings: tpl, keep: CalendarKeep(plan: plan, events: [appt]))
    expect(st.alarms.filter { $0.name == "Calendar: Removery" }.map(\.time) == [mins(moved)] && permit.userOff.count == 1, "moving a calendar day leaves one copy, at the new time")
    // Back to the calendar's time: the day's own time let go.
    plan = WakePlanner.plan([appt], rules: r, now: now, calendar: ny)
    expect(plan[0].wake == usual && !plan[0].custom, "(the plan is back at 11:15, nothing set by hand)")
    let copy = st.alarms.first { $0.name == "Calendar: Removery" }!
    expect(CalendarKeep(plan: plan, events: [appt]).verdict(copy, due: moved) == .keep, "(not knowing the 9:44 was the day's own, it would ring beside the 11:15)")
    let placed: Set<String> = [mins(moved) + "Calendar: Removery"]
    expect(CalendarKeep(plan: plan, events: [appt], placed: placed).verdict(copy, due: moved) == .userChose, "a time the day's own time put there goes once it's let go")
    let saved = st.alarms
    permit = st.applyCalendar(plan, settings: tpl, keep: CalendarKeep(plan: plan, events: [appt], placed: placed))
    expect(st.alarms.filter { $0.name == "Calendar: Removery" }.map(\.time) == [mins(usual)], "back to the usual time leaves one copy, at the calendar's time")
    expect(permit.userOff.contains(copy.key) && !refused { _ = try AlarmWriter.check(saved: saved, sending: st.alarms, permit: permit, clock: now) }, "(allowed, as his own doing)")
    // An event that moved by itself still keeps its old wake beside the new one, as before.
    var later = appt; later.start = at(2026, 11, 11, 13, 45)
    plan = WakePlanner.plan([later], rules: r, now: now, calendar: ny)
    expect(CalendarKeep(plan: plan, events: [later], placed: placed).verdict(once("Calendar: Removery", usual), due: usual) == .keep, "an event that moved on its own keeps the old wake too")
}

section("The phone's backup alarm")
do {
    let daily = alarm("Work", "daily", "420")
    let cal = alarm("Calendar: Dentist", "once", mins(at(2026, 11, 11, 13)))
    let nap = alarm("Nap", "once", mins(at(2026, 11, 11, 10)))
    let offA = alarm("Weekend", "daily", "480", on: false)
    let far = once("Later", at(2026, 11, 14, 8))
    let rs = BackupPlan.rings(in: state([daily, cal, offA, far]), now: now, horizon: 36 * 3600)
    expect(rs.map(\.at) == [at(2026, 11, 11, 13), at(2026, 11, 12, 7)], "rings within the horizon; off and far-off alarms get none")
    let week = BackupPlan.rings(in: state([daily, cal, nap, offA, far, alarm("Catch-up", "once", mins(at(2026, 11, 11, 14)))]), now: now)
    expect(week.filter { $0.name == "Work" }.count == 7, "a week of a daily alarm: covered while the app stays closed")
    expect(week.contains { $0.name == "Later" } && !week.contains { $0.name == "Catch-up" }, "a ring days off is covered; Catch-up is not")
    expect(week.contains { $0.name == "Nap" } == (at(2026, 11, 11, 10) > now), "a nap is a wake-up too")
    // The 11-24 case: the day's calendar alarm came due (rang or was skipped) and the panel switched it off. The day is
    // still a calendar day, so his daily stays quiet and gets no backup that day.
    let omg = alarm("omg", "daily", "660")
    let rang = once("Calendar: Removery", at(2026, 11, 11, 8, 45), on: false)
    expect(BackupPlan.rings(in: state([omg, rang]), now: now, horizon: 36 * 3600).map(\.at) == [at(2026, 11, 12, 11)], "a calendar alarm that came due today and is off now still makes today a calendar day")
    let offEarly = once("Calendar: Removery", at(2026, 11, 11, 13), on: false)
    expect(BackupPlan.rings(in: state([omg, offEarly]), now: now, horizon: 36 * 3600).first?.at == at(2026, 11, 12, 11), "one held off before its time does too (12-04: a day taken by his own alarm)")
    let yesterday = once("Calendar: Removery", at(2026, 11, 10, 8, 45), on: false)
    expect(BackupPlan.rings(in: state([omg, yesterday]), now: now, horizon: 36 * 3600).first?.at == at(2026, 11, 11, 11), "nor yesterday's")
    let ids = (1...9).map { UUID(uuidString: "00000000-0000-0000-0000-00000000000\($0)")! }
    var n = 0; func mk() -> UUID { n += 1; return ids[n - 1] }
    let r1 = BackupPlan.reconcile(kept: [], wanted: rs, delay: 5, now: now, makeID: mk)
    expect(r1.add.map(\.fireAt) == [at(2026, 11, 11, 13, 5), at(2026, 11, 12, 7, 5)], "each backup is its ring plus the delay")
    expect(BackupPlan.reconcile(kept: r1.entries, wanted: rs, delay: 5, now: now, makeID: mk).add.isEmpty, "syncing again changes nothing")
    let r2 = BackupPlan.reconcile(kept: r1.entries, wanted: [rs[1]], delay: 10, now: now, makeID: mk)
    expect(r2.cancel.count == 2 && r2.add.count == 1 && r2.add[0].fireAt == at(2026, 11, 12, 7, 10), "a ring no longer wanted is cancelled; a new delay moves the rest")
    let during = at(2026, 11, 11, 13, 2)
    expect(stoppedHere(r1.entries, now: during, name: "Dentist").cancel.map(\.ringAt) == [at(2026, 11, 11, 13)], "stopping cancels the ring in progress, found by name")
    expect(stoppedHere(r1.entries, now: now).cancel.isEmpty, "with nothing ringing, nothing is cancelled")
    let sn = BackupPlan.snoozed(r1.entries, now: during, name: nil, until: at(2026, 11, 11, 13, 9), delay: 5, makeID: mk)
    expect(sn.add.map(\.fireAt) == [at(2026, 11, 11, 13, 14)] && sn.cancel.count == 1, "a snooze moves the backup to its end plus the delay")
    let sn2 = BackupPlan.snoozed(sn.entries, now: at(2026, 11, 11, 13, 3), name: "Dentist", until: at(2026, 11, 11, 13, 9), delay: 5, makeID: mk)
    expect(sn2.add.isEmpty && sn2.cancel.isEmpty && sn2.entries == sn.entries, "the same snooze told twice changes nothing")
    expect(stoppedHere(r1.entries, now: at(2026, 11, 11, 13).addingTimeInterval(-30), name: "Calendar: Dentist").cancel.count == 1, "a Stop up to a minute before the ring by this clock still finds it, by name")
    expect(stoppedHere(r1.entries, now: at(2026, 11, 11, 13).addingTimeInterval(-30)).cancel.isEmpty, "but not without a name")
    expect(BackupPlan.reconcile(kept: sn.entries, wanted: [rs[1]], delay: 5, now: at(2026, 11, 11, 13, 3), makeID: mk).cancel.isEmpty, "a snoozed backup still ahead survives a sync")
    expect(BackupPlan.reconcile(kept: sn.entries, wanted: [], delay: 5, now: at(2026, 11, 11, 13, 20), makeID: mk).entries.map(\.fireAt) == [at(2026, 11, 11, 13, 14)], "and is left to sound once its second has come (12-11)")
    expect(BackupPlan.reconcile(kept: sn.entries, wanted: [], delay: 5, now: at(2026, 11, 11, 14, 20), makeID: mk).entries.isEmpty, "and is dropped once it has long passed")
    expect(BackupPlan.signal(["ring": NSNull()], now: now) == .over(at: nil) && BackupPlan.signal(["ring": ["over": true]], now: now) == .over(at: nil), "a push with ring null or over ends it")
    expect(BackupPlan.signal(["ring": ["over": true, "at": 1000.0]], now: now) == .over(at: Date(timeIntervalSince1970: 1000)), "an over carries its ring's time (12-11)")
    expect(BackupPlan.signal(["ring": ["snoozed": true, "name": "Work", "until": 1000.0]], now: now) == .snoozed(name: "Work", until: Date(timeIntervalSince1970: 1000)), "a snoozed push carries its end")
    expect(BackupPlan.signal(["ring": ["snoozed": false, "name": "Work"]], now: now) == nil && BackupPlan.signal([:], now: now) == nil, "a ringing push or none says nothing")
    expect(BackupPlan.signal(["ring": ["over": true, "stopped": true, "name": "Work", "at": 1000.0]], now: now) == .stopped(name: "Work", at: Date(timeIntervalSince1970: 1000)), "over with the Chumby's stop row is a Stop, for the ring that began at `at`")
    // 11-26: stable ids, so the notification extension can cancel a ring's backup with the app force-quit
    let ra = at(2026, 11, 11, 13)
    let id0 = BackupPlan.stableID(ringAt: ra, gen: 0), id1 = BackupPlan.stableID(ringAt: ra, gen: 1)
    expect(id0 != id1 && BackupPlan.stableID(ringAt: ra.addingTimeInterval(59), gen: 0) == id0, "a stable id is the ring's minute and its number")
    expect(BackupPlan.decode(id0).map { $0.minute == Int(ra.timeIntervalSince1970 / 60) && $0.gen == 0 } == true && BackupPlan.decode(UUID()) == nil, "and decodes back; a random id doesn't")
    expect(id0.uuidString.dropFirst(14).first == "8", "a version 8 UUID")
    let rk = BackupPlan.rekeyed(r1, inUse: [])
    expect(rk.add.count == r1.add.count && rk.add.allSatisfy { BackupPlan.decode($0.id) != nil } && Set(rk.entries.map(\.id)) == Set(rk.add.map(\.id)), "new backups get stable ids, in the list too")
    let mv = BackupPlan.snoozed(rk.entries, now: during, name: "Dentist", until: at(2026, 11, 11, 13, 9), delay: 5, makeID: mk)
    let mvk = BackupPlan.rekeyed(mv, inUse: Set(rk.entries.map(\.id)))
    expect(mvk.add.count == 1 && BackupPlan.decode(mvk.add[0].id)?.gen == 1 && mvk.cancel.map(\.id) == [BackupPlan.stableID(ringAt: ra, gen: 0)], "a snooze moves it to the next number; the old id goes")
    let cands = Set(BackupPlan.stopCandidates(at: ra.addingTimeInterval(70)))
    expect(cands.contains(id0) && cands.contains(id1) && cands.contains(BackupPlan.stableID(ringAt: ra, gen: 15)), "the extension's candidates for a ring seen 70 s in hold every number of its minute")
    expect(!cands.contains(BackupPlan.stableID(ringAt: ra.addingTimeInterval(-180), gen: 0)) && !cands.contains(BackupPlan.stableID(ringAt: ra.addingTimeInterval(180), gen: 0)), "and none of a ring 3 min before or after")
    expect(BackupPlan.stopMatches([id0, UUID(), BackupPlan.stableID(ringAt: at(2026, 11, 12, 13), gen: 0)], at: ra) == [id0], "of the scheduled ids, only that ring's match")
    // 11-26: across the clock changes and midnight, a backup follows the wall clock, as the Chumby rings
    let dly = alarm("omg", "daily", "660"), late = alarm("late", "daily", "1439"), mid0 = alarm("zero", "daily", "0")
    let fb = BackupPlan.rings(in: state([dly], clock: at(2026, 10, 31, 12)), now: at(2026, 10, 31, 12), horizon: 3 * 86400).map(\.at)
    expect(fb.prefix(3) == [at(2026, 11, 1, 11), at(2026, 11, 2, 11), at(2026, 11, 3, 11)], "fall back: 11:00 each day, the day the clocks change too")
    expect(at(2026, 11, 1, 11).timeIntervalSince(at(2026, 10, 31, 11)) == 25 * 3600, "(that day is 25 hours long)")
    let sf = BackupPlan.rings(in: state([dly], clock: at(2027, 3, 13, 12)), now: at(2027, 3, 13, 12), horizon: 2 * 86400).map(\.at)
    expect(sf.first == at(2027, 3, 14, 11) && at(2027, 3, 14, 11).timeIntervalSince(at(2027, 3, 13, 11)) == 23 * 3600, "spring forward: 11:00 on the short day")
    let mn = BackupPlan.rings(in: state([late, mid0], clock: at(2026, 11, 11, 23, 58)), now: at(2026, 11, 11, 23, 58), horizon: 3600).map(\.at)
    expect(mn == [at(2026, 11, 11, 23, 59), at(2026, 11, 12, 0, 0)], "23:59 tonight, then midnight")
    let fire = BackupPlan.reconcile(kept: [], wanted: BackupPlan.rings(in: state([late], clock: at(2026, 11, 11, 23, 50)), now: at(2026, 11, 11, 23, 50), horizon: 3600), delay: 3, now: at(2026, 11, 11, 23, 50), makeID: mk).add.first?.fireAt
    expect(fire == at(2026, 11, 12, 0, 2), "a 23:59 ring's backup falls after midnight")
    let dentist = at(2026, 11, 11, 13)
    expect(stoppedOnIt(r1.entries, now: at(2026, 11, 11, 13, 1), at: dentist.addingTimeInterval(40)).cancel.map(\.ringAt) == [dentist], "a Stop on the Chumby takes that ring's backup")
    expect(stoppedOnIt(r1.entries, now: at(2026, 11, 11, 13, 1), at: at(2026, 11, 11, 12, 50)).cancel.isEmpty, "a late push for an earlier ring takes no other ring's backup")
    expect(stoppedOnIt(r1.entries, now: at(2026, 11, 11, 13, 1), at: nil).cancel.isEmpty, "and with no time it takes nothing")
    expect(stoppedOnIt(r1.entries, now: at(2026, 11, 11, 13, 6), at: dentist).cancel.count == 1, "one already sounding goes too: the Chumby stopped, the phone stops (12-11)")
    expect(stoppedOnIt(r1.entries, now: at(2026, 11, 11, 14, 30), at: dentist).cancel.isEmpty, "but not one that rang over an hour ago")
    // 11-25: the Chumby's own record of ring ends, read with any state (a=state "ends"), not only the Mac's quiet push.
    func end(_ kind: String, _ d: Date, _ name: String = "Calendar: Dentist", until: Date? = nil) -> RingEnd { RingEnd(t: d.timeIntervalSince1970, kind: kind, name: name, until: until?.timeIntervalSince1970) }
    let t1 = at(2026, 11, 11, 13, 1)
    let fe = BackupPlan.fromEnds(r1.entries, ends: [end("stop", dentist.addingTimeInterval(50))], now: t1.addingTimeInterval(20), delay: 5, makeID: mk)
    expect(fe.cancel.map(\.ringAt) == [dentist] && fe.entries.count == r1.entries.count - 1, "a Stop row on the Chumby takes the ring's backup at the next state read")
    expect(BackupPlan.fromEnds(r1.entries, ends: [end("stop", dentist.addingTimeInterval(50), "Dentist")], now: t1, delay: 5, makeID: mk).cancel.count == 1, "the name with or without its Calendar: prefix")
    expect(BackupPlan.fromEnds(r1.entries, ends: [end("stop", at(2026, 11, 11, 12, 40))], now: t1, delay: 5, makeID: mk).cancel.isEmpty, "an earlier ring's Stop takes nothing")
    expect(BackupPlan.fromEnds(r1.entries, ends: [end("stop", dentist.addingTimeInterval(50), "Work")], now: t1, delay: 5, makeID: mk).cancel.isEmpty, "nor another alarm's")
    expect(BackupPlan.fromEnds(r1.entries, ends: [end("stop", dentist.addingTimeInterval(50)), end("played", dentist.addingTimeInterval(40))], now: t1, delay: 5, makeID: mk).cancel.isEmpty, "a Stop after it played out isn't his in time")
    expect(BackupPlan.fromEnds(r1.entries, ends: [end("stop", dentist.addingTimeInterval(50))], now: t1, delay: 5, length: { _ in 1 }, makeID: mk).cancel.isEmpty, "nor one at the end of its length (the auto dismiss)")
    expect(BackupPlan.fromEnds(r1.entries, ends: [end("replaced", dentist.addingTimeInterval(50))], now: t1, delay: 5, makeID: mk).cancel.isEmpty && BackupPlan.fromEnds(r1.entries, ends: [], now: t1, delay: 5, makeID: mk).cancel.isEmpty, "no Stop row, no change")
    expect(BackupPlan.fromEnds(r1.entries, ends: [end("stop", dentist.addingTimeInterval(50))], now: at(2026, 11, 11, 12, 59), delay: 5, makeID: mk).cancel.isEmpty, "a ring not begun yet is left alone")
    let fs = BackupPlan.fromEnds(r1.entries, ends: [end("snooze", dentist.addingTimeInterval(50), until: at(2026, 11, 11, 13, 10))], now: t1, delay: 5, makeID: mk)
    expect(fs.add.map(\.fireAt) == [at(2026, 11, 11, 13, 10).addingTimeInterval(300)] && fs.cancel.count == 1, "a Snooze row moves it to the snooze's end, its beep and the delay")
    expect(BackupPlan.fromEnds(fs.entries, ends: [end("snooze", dentist.addingTimeInterval(50), until: at(2026, 11, 11, 13, 10))], now: t1, delay: 5, makeID: mk).add.isEmpty, "read again, nothing changes")
    let fss = BackupPlan.fromEnds(fs.entries, ends: [end("stop", at(2026, 11, 11, 13, 11)), end("snooze", dentist.addingTimeInterval(50), until: at(2026, 11, 11, 13, 10))], now: at(2026, 11, 11, 13, 11), delay: 5, makeID: mk)
    expect(fss.cancel.count == 1 && fss.add.isEmpty, "snooze, then Stop on the re-ring: the backup goes")
}

section("the Chumby's own calendar days (a=state caldays)")
do {
    // The 11-24 case once the calendar alarm has left the list (a save drops one-offs two hours past): only the Chumby's
    // record says today was a calendar day.
    let omg = alarm("omg", "daily", "660")
    var s = state([omg]); s.calDays = ["20261111"]
    expect(s.ring(of: omg, after: now) == at(2026, 11, 12, 11), "a day in caldays keeps the daily quiet that day")
    expect(BackupPlan.rings(in: s, now: now, horizon: 36 * 3600).map(\.at) == [at(2026, 11, 12, 11)], "and gives it no backup")
    s.calOverride = 0
    expect(s.ring(of: omg, after: now) == at(2026, 11, 11, 11), "unless calendar days are set not to override")
    var s2 = state([omg]); s2.calDays = ["20261110", "bad", "2026111"]
    expect(s2.ring(of: omg, after: now) == at(2026, 11, 11, 11), "yesterday's day or a malformed one changes nothing")
    let j = #"{"ok":true,"alarms":[],"caldays":["20261124","20261125"],"ends":[{"t":1795638367,"kind":"stop","name":"Calendar: CR Shift","until":0}]}"#
    let d = try! JSONDecoder().decode(ChumbyState.self, from: Data(j.utf8))
    expect(d.calDays == ["20261124", "20261125"] && d.ends.first?.kind == "stop" && d.ends.first?.until == 0, "a=state's caldays and ends are read")
    expect(try! JSONDecoder().decode(ChumbyState.self, from: Data(#"{"ok":true,"alarms":[]}"#.utf8)).calDays.isEmpty, "an older Chumby without them reads as none")
}

section("The backup rings after the Chumby's loud beep")
do {
    var music = alarm("Calendar: Shift", "once", mins(at(2026, 11, 11, 13))); music.type = "audio"; music.arg = "pandora"
    let beep = once("Nap", at(2026, 11, 11, 10))
    let ids = (1...9).map { UUID(uuidString: "00000000-0000-0000-0000-00000000001\($0)")! }
    var n = 0; func mk() -> UUID { n += 1; return ids[n - 1] }
    let rs = BackupPlan.rings(in: state([music, beep]), now: now, horizon: 36 * 3600)
    let r = BackupPlan.reconcile(kept: [], wanted: rs, delay: 1, now: now, makeID: mk)
    expect(r.add.map(\.fireAt) == [at(2026, 11, 11, 10, 1), at(2026, 11, 11, 13, 5)], "music: its beep at 4 min, then 1 min; a beep alarm: 1 min after it rings")
    let sn = BackupPlan.snoozed(r.entries, now: at(2026, 11, 11, 13, 2), name: "Shift", until: at(2026, 11, 11, 13, 11), delay: 1, makeID: mk)
    expect(sn.add.map(\.fireAt) == [at(2026, 11, 11, 13, 13)], "after a snooze: the re-ring's beep 1 min in, then 1 min")
    var off = state([music]); off.escalate = [0]
    expect(BackupPlan.reconcile(kept: [], wanted: BackupPlan.rings(in: off, now: now, horizon: 36 * 3600), delay: 3, now: now, makeID: mk).add.map(\.fireAt) == [at(2026, 11, 11, 13, 3)], "the Chumby's beep off: counted from the ring")
    var own = state([music]); own.escalate = [300, 90]
    let ro = BackupPlan.reconcile(kept: [], wanted: BackupPlan.rings(in: own, now: now, horizon: 36 * 3600), delay: 6, now: now, makeID: mk)
    expect(ro.add.map(\.fireAt) == [at(2026, 11, 11, 13, 11)] && ro.add.first?.again == 90, "its own escalation times are used")
    expect(BackupPlan.reconcile(kept: r.entries, wanted: rs, delay: 1, now: now, makeID: mk).add.isEmpty, "syncing again changes nothing")
    let begun = BackupPlan.reconcile(kept: sn.entries, wanted: rs, delay: 1, now: at(2026, 11, 11, 13, 3), makeID: mk)
    expect(begun.entries.filter { $0.ringAt == at(2026, 11, 11, 13) }.map(\.fireAt) == [at(2026, 11, 11, 13, 13)] && begun.add.allSatisfy { $0.ringAt != at(2026, 11, 11, 13) }, "a ring begun and moved by a snooze keeps the snooze's time through a sync, with no twin")
    expect([3, 5, 10].map { BackupPlan.migrated(fromRing: $0) } == [1, 1, 6], "a delay saved from the ring: 5 and 10 ring when they did, 3 just after the beep")
    let old = BackupPlan.Entry(id: ids[8], ringAt: at(2026, 11, 11, 13), name: "Calendar: Shift", fireAt: at(2026, 11, 11, 13, 5))
    expect(BackupPlan.snoozed([old], now: at(2026, 11, 11, 13, 2), name: nil, until: at(2026, 11, 11, 13, 9), delay: 1, makeID: mk).add.map(\.fireAt) == [at(2026, 11, 11, 13, 11)], "one saved before 11-19 takes the 1 min after a snooze")
}

// MARK: The volume he sets sticks
section("volume hold")
do {
    let t0 = now, sent = VolumeHold(level: 30, sentAt: t0)
    func sec(_ x: Double) -> Date { t0.addingTimeInterval(x) }
    var r = VolumeHold.shown(reported: 7, takenAt: sec(-5), hold: sent, now: sec(12))
    expect(r.vol == 30 && r.hold != nil, "a copy taken before the send (the Mac's, served 17 s old) never puts the old level back")
    r = VolumeHold.shown(reported: 7, takenAt: sec(1), hold: sent, now: sec(11))
    expect(r.vol == 30 && r.hold != nil, "nor does one taken before the panel could apply it")
    r = VolumeHold.shown(reported: 30, takenAt: sec(2), hold: sent, now: sec(2.5))
    expect(r.vol == 30 && r.hold == nil, "a reading with his level confirms it and lets go")
    r = VolumeHold.shown(reported: -1, takenAt: sec(6), hold: sent, now: sec(6))
    expect(r.vol == 30 && r.hold != nil, "an unknown level isn't a no")
    r = VolumeHold.shown(reported: 7, takenAt: sec(6), hold: sent, now: sec(6))
    expect(r.vol == 30 && r.hold?.doubtedAt != nil, "one late reading that says otherwise is doubted, not believed")
    let again = VolumeHold.shown(reported: 7, takenAt: sec(6), hold: r.hold, now: sec(8))
    expect(again.vol == 30 && again.hold != nil, "the same copy served twice is one reading")
    let second = VolumeHold.shown(reported: 7, takenAt: sec(9), hold: r.hold, now: sec(9))
    expect(second.vol == 7 && second.hold == nil, "a second one is believed: the Chumby really is elsewhere")
    r = VolumeHold.shown(reported: 7, takenAt: sec(-1), hold: sent, now: sec(21))
    expect(r.vol == 7 && r.hold == nil, "after 20 s the Chumby's word goes, whatever its age")
    // Mute then unmute: 30, 0 at 0 s, 30 again at 1 s. A copy from before the unmute says 30 and must not let go, or
    // the next reading (0, the mute landing) would drop the slider.
    let unmute = VolumeHold(level: 30, sentAt: sec(1))
    r = VolumeHold.shown(reported: 30, takenAt: sec(-2), hold: unmute, now: sec(1.5))
    expect(r.vol == 30 && r.hold != nil, "an old 30 doesn't confirm the unmute's 30")
    r = VolumeHold.shown(reported: 0, takenAt: sec(1.5), hold: r.hold, now: sec(2.5))
    expect(r.vol == 30 && r.hold != nil, "the mute landing just after doesn't drop the slider")
    r = VolumeHold.shown(reported: 30, takenAt: sec(3), hold: r.hold, now: sec(4))
    expect(r.vol == 30 && r.hold == nil, "a 30 read after the unmute confirms it")
    r = VolumeHold.shown(reported: 12, takenAt: sec(30), hold: nil, now: sec(30))
    expect(r.vol == 12 && r.hold == nil, "with nothing held, the reading is shown")
}

// MARK: A Stop or Snooze the Chumby confirmed holds against old copies of its status
section("ring readings after a Stop or Snooze")
do {
    let t0 = now
    func sec(_ x: Double) -> Date { t0.addingTimeInterval(x) }
    let ringing = "r\tWork\tBeep", snoozed = "s\tWork\tBeep\t1790000000"
    expect(RingReading.believed(ringing, shown: "", takenAt: sec(0), stoppedAt: nil, snoozedAt: nil) == ringing, "with nothing confirmed, a ring is a ring")
    expect(RingReading.believed(ringing, shown: "", takenAt: sec(-3), stoppedAt: t0, snoozedAt: nil) == "", "a copy taken before a confirmed Stop never rings again")
    expect(RingReading.believed(snoozed, shown: ringing, takenAt: sec(1), stoppedAt: t0, snoozedAt: nil) == "", "nor one that says snoozed, taken as the Chumby noted the Stop")
    expect(RingReading.believed(ringing, shown: "", takenAt: sec(60), stoppedAt: t0, snoozedAt: nil) == ringing, "the next alarm, a minute after a Stop, rings")
    expect(RingReading.believed(ringing, shown: snoozed, takenAt: sec(-3), stoppedAt: nil, snoozedAt: t0) == snoozed, "a copy taken before a confirmed Snooze doesn't put Ringing back")
    expect(RingReading.believed(ringing, shown: snoozed, takenAt: sec(540), stoppedAt: nil, snoozedAt: t0) == ringing, "the snooze's own re-ring is believed")
    expect(RingReading.believed(ringing, shown: ringing, takenAt: sec(-3), stoppedAt: nil, snoozedAt: t0) == ringing, "a ring still shown as ringing stays as read")
    expect(RingReading.believed("", shown: snoozed, takenAt: sec(-3), stoppedAt: nil, snoozedAt: t0) == "", "nothing ringing is never turned into a ring")
    expect(!RingReading.settles(ended: true, pressed: false, lineAt: sec(-3), now: t0) && RingReading.settles(ended: true, pressed: false, lineAt: sec(-11), now: t0) && RingReading.settles(ended: true, pressed: false, lineAt: .distantPast, now: t0), "an end is the ring's own line's to say while it answers, and any reading's when it doesn't")
    expect(RingReading.settles(ended: true, pressed: true, lineAt: sec(-1), now: t0) && RingReading.settles(ended: false, pressed: false, lineAt: sec(-1), now: t0), "a press here, and everything that isn't an end, as before")
    expect(RingReading.believed(ringing, shown: snoozed, takenAt: sec(-3), stoppedAt: sec(-86400), snoozedAt: t0) == snoozed, "yesterday's Stop says nothing about today's ring")
}

// The Chumby's answer to a Stop or Snooze (chalarm, 11-20): only done, with a line that agrees, is a confirmation.
do {
    let ringing = "r\tWork\tBeep", snoozed = "s\tWork\tBeep\t1790000000"
    expect(RingAnswer(["ok": true]).read(stop: true) == .wait, "an older Chumby's bare ok confirms nothing")
    expect(RingAnswer(["ok": true]).wait == 14 && RingAnswer(["ok": true, "done": false]).wait == 10 && RingAnswer(["ok": true, "done": false]).step == 1, "done:false: its line each second for 10 s")
    expect(RingAnswer(["ok": true, "done": false, "how": "tap sent", "ring": ringing]).read(stop: true) == .wait, "done:false is waited on")
    expect(RingAnswer(["ok": true, "done": true, "how": "hook", "ring": ""]).read(stop: true) == .confirmed(until: nil), "a Stop done, nothing on its line: stopped")
    expect(RingAnswer(["ok": true, "done": true, "how": "hook", "ring": snoozed]).read(stop: false) == .confirmed(until: 1790000000), "a Snooze done: until the Chumby's own time")
    expect(RingAnswer(["ok": true, "done": true, "how": "hook", "ring": "s\tWork\tBeep"]).read(stop: false) == .confirmed(until: nil), "a Snooze done with no time on its line")
    expect(RingAnswer(["ok": true, "done": true, "how": "nothing ringing", "ring": ""]).read(stop: false) == .nothingRinging, "nothing was ringing")
    expect(RingAnswer(["ok": true, "done": true, "how": "hook", "ring": ""]).read(stop: false) == .nothingRinging, "a Snooze that leaves nothing on the line snoozed nothing")
    expect(RingAnswer(["ok": true, "done": true, "how": "tap", "ring": ringing]).read(stop: true) == .wait, "a Stop called done while its line still rings is not believed yet")
    expect(RingAnswer(["ok": true, "done": true, "how": "tap", "ring": ringing]).read(stop: false) == .wait, "nor a Snooze whose line still says ringing")
    expect(RingAnswer(["ok": true, "done": true, "how": "tap", "ring": snoozed]).read(stop: true) == .wait, "nor a Stop that left it snoozing")
    expect(RingAnswer(["ok": true, "done": true]).read(stop: true) == .confirmed(until: nil), "done with no line is taken at its word")
    expect(RingAnswer.stillRinging(ChumbyError.message("still ringing")) && !RingAnswer.stillRinging(ChumbyError.message("bad token")) && !RingAnswer.stillRinging(ChumbyError.deviceDown), "only \"still ringing\" is asked again")
}


// 12-31: a Stop the Chumby confirmed, and then its panel restarted before it had written the ring's end down: no "stop" row ever
// follows. Nothing may come of that missing row: no alarm, card, page or word that it didn't stop.
section("a Stop confirmed, and no row for it from the Chumby")
do {
    let r = at(2026, 11, 11, 13), name = "Work", other = r.addingTimeInterval(-86400)
    let ring = { (d: Date) in BackupPlan.Ring(at: d, name: name, lead: 240, leadAgain: 60) }
    let slots = BackupPlan.againLeads.indices
    // Every lane planned as the app plans them (ChumbyBackupAlarm.apply): the second backup, the first, and the ones ringing again.
    func plan(_ l: [[BackupPlan.Entry]], _ w: [BackupPlan.Ring], _ t: Date) -> [BackupPlan.Result] {
        [BackupPlan.reconcile(kept: l[0], wanted: w, delay: 1, now: t), BackupPlan.reconcile(kept: l[1], wanted: BackupPlan.earlyRings(w), delay: 0, now: t)]
            + slots.map { BackupPlan.reconcile(kept: l[2 + $0], wanted: BackupPlan.againRings(w, slot: $0, now: t), delay: 0, now: t) }
    }
    let row = { (t: Date, kind: String, until: Date?) in RingEnd(t: t.timeIntervalSince1970, kind: kind, name: name, until: until?.timeIntervalSince1970) }
    let snoozedTo = r.addingTimeInterval(30 + 540)
    // when he pressed, what the Chumby's notes had by then (never the Stop), and whether a Snooze had moved the alarms
    let cases: [(String, Date, [RingEnd], Date?)] = [
        ("15 s in, yesterday's row the newest", r.addingTimeInterval(15), [row(other.addingTimeInterval(40), "stop", nil)], nil),
        ("no rows at all", r.addingTimeInterval(15), [], nil),
        ("a moment before the minute by this phone's clock", r.addingTimeInterval(-4), [], nil),
        ("in a snooze", r.addingTimeInterval(200), [row(r.addingTimeInterval(30), "snooze", snoozedTo)], snoozedTo),
        ("as it rang again after a snooze", snoozedTo.addingTimeInterval(12), [row(r.addingTimeInterval(30), "snooze", snoozedTo)], snoozedTo),
    ]
    for (what, press, ends, until) in cases {
        var l = plan(Array(repeating: [], count: 2 + slots.count), [ring(r), ring(r.addingTimeInterval(86400))], r.addingTimeInterval(-7200)).map(\.entries)
        expect(l.allSatisfy { $0.contains { $0.ringAt == r } }, "\(what): every lane has the ring's alarm before it")
        if let until { l = BackupPlan.snoozedLanes(l, now: r.addingTimeInterval(30), name: name, until: until, delays: l.indices.map { $0 == 0 ? 1 : 0 }).map(\.entries) }
        let stop = BackupPlan.stopped(l, now: press, name: name)
        let handled = Set(stop.flatMap(\.cancel).map(\.ringAt))
        l = stop.map(\.entries)
        expect(handled == [r] && !l.contains { $0.contains { $0.ringAt == r } }, "\(what): the confirmed Stop takes every one of them")
        // Planned and read again every 5 s for an hour and a half after it, the rows never telling of the Stop.
        var back: [Date] = []
        for s in stride(from: 5.0, through: 5400, by: 5) {
            let t = press.addingTimeInterval(s)
            // (the list with this ring still in it, as the Mac’s push had it before the ring)
            let w = [ring(r), ring(r.addingTimeInterval(86400))].filter { !handled.contains($0.at) }
            for x in plan(l, w, t).enumerated() { back += x.element.add.map(\.ringAt); l[x.offset] = x.element.entries }
            for i in l.indices {
                let x = i < 2 ? BackupPlan.afterEnds(l[i], ends: ends, now: t, delay: i == 0 ? 1 : 0) : BackupPlan.againFromEnds(l[i], ends: ends, now: t)
                back += x.add.map(\.ringAt); l[i] = x.entries
            }
            for e in l.flatMap({ $0 }) where e.ringAt <= t { if BackupPlan.snoozeUntil(e, ends: ends) != nil { back.append(e.ringAt) } }
        }
        expect(back.isEmpty, "\(what): no alarm for it is set again: \(back.count)")
        expect(l.allSatisfy { $0.contains { $0.ringAt == r.addingTimeInterval(86400) } }, "\(what): tomorrow's stay")
        expect(!RingSchedule.plan([ring(r), ring(r.addingTimeInterval(86400))].filter { !handled.contains($0.at) }, now: press.addingTimeInterval(5), cards: true).contains { $0.at == r }, "\(what): nor its card and notice")
        // The page and Home's card go by the ring's line alone: one read before the Stop landed is not believed, an empty one is.
        let line = "r\t\(name)\tRadio"
        expect(RingReading.believed(line, shown: "", takenAt: press.addingTimeInterval(1), stoppedAt: press, snoozedAt: nil) == "" && RingReading.believed("", shown: "", takenAt: press.addingTimeInterval(40), stoppedAt: press, snoozedAt: nil) == "", "\(what): no page or card from an old copy, or an empty line")
        // (a panel back up that really rings it again is a ring, and shown)
        expect(RingReading.believed(line, shown: "", takenAt: press.addingTimeInterval(90), stoppedAt: press, snoozedAt: nil) == line, "\(what): one it really rings again is shown")
        expect(RingEndWords.say(ends, name: name, stoppedHere: press, now: press.addingTimeInterval(1)) == "Stopped", "\(what): the page's last word is Stopped")
    }
    let sure = RingOutcome.confirmed(until: nil)
    expect(RingOne.title(sure) == nil && RingOne.notice(sure, front: false, locked: true, card: false) == nil && RingOne.notice(sure, front: true, locked: false, card: true) == nil, "nothing says it didn’t stop")
}

section("a snooze ends when the Chumby's line says")
do {
    let t = at(2026, 11, 11, 13), u = t.addingTimeInterval(540)
    expect(RingReading.until("s\tWork\tRadio\t\(Int(u.timeIntervalSince1970))", now: t) == u, "its own time")
    expect(RingReading.until("s\tWork\tRadio", now: t) == nil && RingReading.until("s\tWork\tRadio\t0", now: t) == nil && RingReading.until("", now: t) == nil, "none said")
    expect(RingReading.until("s\tWork\tRadio\t\(Int(t.timeIntervalSince1970) - 5)", now: t) == nil && RingReading.until("r\tWork\tRadio\t\(Int(u.timeIntervalSince1970))", now: t) == nil, "past, or ringing: none")
}

// MARK: The backup ledger (11-25)
// A week of the Chumby's rings against the phone's backup alarm, one to one (Richard, 11-25: "notifs and alarms being one
// to one"). The phone holds exactly one backup for every ring the Chumby will really make, none for a ring a calendar day
// keeps quiet; a Stop on either side takes it away before it rings whenever the phone hears of it (the Mac's quiet push,
// its shown notice, or any read of the Chumby's state), a Snooze moves it, and a ring that dies or plays out unheard keeps
// it: those are the ones it is for. The phone's own end, the same rules the app runs (BackupPlan), with AlarmKit as a list.
section("backup ledger: a week of rings")
do {
    let delay = 1, esc = BackupPlan.Escalation.standard
    func day(_ d: Int, _ h: Int, _ m: Int = 0) -> Date { at(2026, 11, 30, h, m).addingTimeInterval(Double(d) * 86400) }
    func key(_ d: Date) -> String { let c = ny.dateComponents([.year, .month, .day], from: d); return String(format: "%04d%02d%02d", c.year!, c.month!, c.day!) }
    func music(_ name: String, _ when: String, _ time: String) -> Alarm { var a = alarm(name, when, time); a.type = "audio"; a.arg = "pandora"; a.duration = "30"; return a }
    // the Chumby: its list, its calendar days and its ring ends, as a=state carries them
    var list = [music("omg", "daily", "660"), music("Calendar: CR Shift", "once", mins(day(1, 15, 25))), music("Calendar: CR Early", "once", mins(day(3, 8, 40))),
                music("Calendar: CR Backup", "once", mins(day(5, 15, 25))), music("Nap", "once", mins(day(2, 16)))]
    var calDays = Set<String>(), ends: [RingEnd] = []
    func chumby(_ t: Date) -> ChumbyState { var s = state(list, clock: t); s.calDays = calDays; s.ends = ends; s.escalate = [esc.first, esc.again]; return s }
    // the phone: its kept entries and what AlarmKit holds
    var entries: [BackupPlan.Entry] = [], kit: [UUID: (fire: Date, name: String, ring: Date)] = [:], rang: [(name: String, ring: Date, at: Date)] = []
    func commit(_ r: BackupPlan.Result) {
        for e in r.cancel { kit[e.id] = nil }
        for e in r.add { kit[e.id] = (e.fireAt, e.name, e.ringAt) }
        entries = r.entries
    }
    func fire(upTo t: Date) {
        for (id, k) in kit where k.fire <= t { rang.append((k.name, k.ring, k.fire)); kit[id] = nil; entries.removeAll { $0.id == id } }
    }
    func read(_ t: Date) {
        fire(upTo: t)
        let s = chumby(t)
        commit(BackupPlan.reconcile(kept: entries, wanted: BackupPlan.rings(in: s, now: t), delay: delay, now: t))
        commit(BackupPlan.fromEnds(entries, ends: s.ends, now: t, delay: delay))
    }
    func push(_ info: [AnyHashable: Any], _ t: Date) {
        fire(upTo: t)
        switch BackupPlan.signal(info, now: t) {
        case .stopped(_, let a)?: commit(stoppedOnIt(entries, now: t, at: a))
        case .snoozed(let n, let u)?: commit(BackupPlan.snoozed(entries, now: t, name: n, until: u, delay: delay))
        default: break
        }
    }
    func began(_ name: String, _ t: Date) {
        if let i = list.firstIndex(where: { $0.name == name }), list[i].when == "once" {
            list[i].enabled = "0"; if name.hasPrefix(Alarm.calendarPrefix) { calDays.insert(key(t)) }
        }
    }
    func row(_ kind: String, _ name: String, _ t: Date, until: Date? = nil) { ends.insert(RingEnd(t: t.timeIntervalSince1970, kind: kind, name: name, until: until?.timeIntervalSince1970), at: 0) }
    func armed(_ name: String, _ ring: Date) -> Int { entries.filter { $0.name == name && $0.ringAt == ring }.count }
    func wantFire(_ ring: Date) -> Date { ring.addingTimeInterval(Double(esc.first + delay * 60)) }

    // Sunday evening: the app is opened once; every ring of the week is armed, once each, and none on a calendar day.
    read(day(-1, 20))
    let week: [(String, Date)] = [("omg", day(0, 11)), ("Calendar: CR Shift", day(1, 15, 25)), ("omg", day(2, 11)), ("Nap", day(2, 16)),
                                  ("Calendar: CR Early", day(3, 8, 40)), ("omg", day(4, 11)), ("Calendar: CR Backup", day(5, 15, 25)), ("omg", day(6, 11))]
    for (n, r) in week { expect(armed(n, r) == 1, "armed once: \(n) \(r)") }
    expect(entries.count == week.count, "nothing else armed (no daily on Tue, Thu or Sat): \(entries.map { "\($0.name) \($0.ringAt)" })")
    expect(entries.first { $0.name == "omg" && $0.ringAt == day(0, 11) }?.fireAt == wantFire(day(0, 11)), "the music ring's backup: its loud beep (4 min) plus the minute")

    // Mon 11:00: Stop pressed on the phone at +58 s (the app's own press: its backup goes at once).
    var r = day(0, 11); began("omg", r)
    commit(stoppedHere(entries, now: r.addingTimeInterval(60), name: "omg")); row("stop", "omg", r.addingTimeInterval(60))
    expect(armed("omg", r) == 0, "Mon: a phone Stop takes its backup")
    // Tue 15:25: snoozed on the Chumby at +15 (the Mac's push 20 s late), rang again 9 min on, stopped from the phone.
    r = day(1, 15, 25); began("Calendar: CR Shift", r)
    var until = r.addingTimeInterval(15 + 540)
    row("snooze", "Calendar: CR Shift", r.addingTimeInterval(15), until: until)
    push(["ring": ["snoozed": true, "name": "Calendar: CR Shift", "until": until.timeIntervalSince1970]], r.addingTimeInterval(35))
    expect(entries.first { $0.ringAt == r }?.fireAt == until.addingTimeInterval(60 + 60), "Tue: the snooze moved it to the ring after, its beep (1 min) and the minute")
    read(r.addingTimeInterval(120))     // a read during the snooze changes nothing
    expect(armed("Calendar: CR Shift", r) == 1, "Tue: still one backup through the snooze")
    commit(stoppedHere(entries, now: until.addingTimeInterval(20), name: "Calendar: CR Shift")); row("stop", "Calendar: CR Shift", until.addingTimeInterval(20))
    // Wed 11:00: stopped on the Chumby at +70 s; the Mac's push with the Stop arrives 40 s later.
    r = day(2, 11); began("omg", r); row("stop", "omg", r.addingTimeInterval(70))
    push(["ring": ["over": true, "stopped": true, "name": "omg", "at": r.timeIntervalSince1970]], r.addingTimeInterval(110))
    expect(armed("omg", r) == 0, "Wed: a Stop on the Chumby, told by the Mac, takes its backup")
    // Wed 16:00: the Nap's ring dies 8 s in: no Stop row, a plain "over": the backup stays and rings.
    r = day(2, 16); began("Nap", r)
    push(["ring": ["over": true]], r.addingTimeInterval(20)); read(r.addingTimeInterval(30))
    expect(armed("Nap", r) == 1, "Wed: a ring that died keeps its backup")
    // Thu 08:40: the app force-quit (no pushes reach it, no reads): stopped on the Chumby at +200 s. The phone hears
    // nothing, so its backup rings: the one case the phone can't know (said in the report).
    r = day(3, 8, 40); began("Calendar: CR Early", r); row("stop", "Calendar: CR Early", r.addingTimeInterval(200))
    // Thu 10:50: the app is opened; the calendar alarm has since left the Chumby's list (a save dropped it), so only the
    // Chumby's own calendar days say today is one: no backup for the daily at 11:00.
    list.removeAll { $0.name == "Calendar: CR Early" }
    read(day(3, 10, 50))
    expect(!entries.contains { $0.name == "omg" && ny.isDate($0.ringAt, inSameDayAs: day(3, 0)) }, "Thu: no backup for the daily on a calendar day, from the Chumby's own record")
    // Fri 11:00: stopped on the Chumby at +30 s, the Mac's push lost; the app reads the state 2 minutes in (opened, or
    // a background refresh): its ends say Stop, the backup goes.
    r = day(4, 11); began("omg", r); row("stop", "omg", r.addingTimeInterval(30))
    read(r.addingTimeInterval(120))
    expect(armed("omg", r) == 0, "Fri: a read of the Chumby's ends takes the backup when no push came")
    // Sat 15:25: snoozed from the phone at +25 (moves it), rang again, stopped on the Chumby 45 s in; the app, killed by
    // iOS (not by him), is woken by the Mac's push a minute late: still before the moved backup (2 min after the ring
    // after the snooze: its beep at 1 min, then the minute).
    r = day(5, 15, 25); began("Calendar: CR Backup", r)
    until = r.addingTimeInterval(25 + 540)
    commit(BackupPlan.snoozed(entries, now: r.addingTimeInterval(27), name: "Calendar: CR Backup", until: until, delay: delay))
    row("snooze", "Calendar: CR Backup", r.addingTimeInterval(27), until: until)
    row("stop", "Calendar: CR Backup", until.addingTimeInterval(45))
    push(["ring": ["over": true, "stopped": true, "name": "Calendar: CR Backup", "at": r.timeIntervalSince1970]], until.addingTimeInterval(45 + 60))
    expect(armed("Calendar: CR Backup", r) == 0, "Sat: a late push still lands before the moved backup")
    // Sun 11:00: nobody there; it plays its 30 min (a "played" row): the backup rings, as it should.
    r = day(6, 11); began("omg", r); row("played", "omg", r.addingTimeInterval(1800))
    read(r.addingTimeInterval(1800 + 60))
    fire(upTo: day(7, 0))

    let rangFor = rang.map { "\($0.name) \(ny.component(.weekday, from: $0.ring))" }
    expect(rang.count == 3, "three backups rang: the Nap that died, Thursday's (the app force-quit), Sunday's played out: \(rangFor)")
    expect(rang.contains { $0.name == "Nap" } && rang.contains { $0.name == "omg" && $0.ring == day(6, 11) } && rang.contains { $0.ring == day(3, 8, 40) }, "and only those: \(rangFor)")
    expect(Set(rang.map { "\($0.name)\($0.ring)" }).count == rang.count, "never two for one ring")
    for x in rang { expect(x.at == wantFire(x.ring), "\(x.name): rang at its beep plus the minute, \(x.at)") }
    expect(kit.isEmpty || kit.values.allSatisfy { $0.ring > day(7, 0) }, "nothing left armed for the week gone by")
}

section("one to one: the phone's own ring notices (RingSchedule)")
do {
    let work = alarm("Work", "daily", "660"), dentist = once("Dentist", at(2026, 11, 11, 13))
    let twin = alarm("Twin", "daily", "660")
    let s = state([work, dentist, twin, alarm("Off", "daily", "600", on: false)])
    let plan = RingSchedule.plan(BackupPlan.rings(in: s, now: now), now: now, cards: true)
    expect(plan.map(\.at) == [at(2026, 11, 11, 11), at(2026, 11, 11, 13)], "a day ahead (tomorrow's 11:00 is 26 h off), one per minute (two alarms at 11:00 are one ring), off alarms none: \(plan.map(\.at))")
    expect(plan.map(\.id) == plan.map { "chumby-ring-\(Int($0.at.timeIntervalSince1970 / 60))" }, "each id is its ring's minute, as the Mac's collapse id")
    expect(plan.map(\.card) == [true, false], "only the soonest has a card")
    expect(RingSchedule.plan(BackupPlan.rings(in: s, now: now), now: now, cards: false).allSatisfy { !$0.card }, "no cards when they can't be scheduled")
    guard plan.count == 2 else { fatalError("plan: \(plan)") }
    let cal = RingSchedule.Slot(id: "x", at: plan[1].at, name: "Calendar: Dentist", sound: "Beep", card: false)
    expect(RingSchedule.words(cal).body == "Dentist · Beep" && RingSchedule.words(cal).title.hasPrefix("Alarm ringing · "), "said as the Mac says it")
    // Skipped on the Chumby: that ring leaves the plan, and its pending notice is the one to take away.
    var k = s; k.skipped = SkippedAlarm(name: "Work", at: at(2026, 11, 11, 11).timeIntervalSince1970, when: "daily")
    let after = RingSchedule.plan(BackupPlan.rings(in: k, now: now), now: now, cards: true)
    expect(after.first?.at == at(2026, 11, 11, 11) && after.first?.name == "Twin", "a skip of one alarm leaves the other in its minute")
    var k2 = state([work, dentist]); k2.skipped = SkippedAlarm(name: "Work", at: at(2026, 11, 11, 11).timeIntervalSince1970, when: "daily")
    let p2 = RingSchedule.plan(BackupPlan.rings(in: k2, now: now), now: now, cards: true)
    expect(RingSchedule.stale(pending: plan.map(\.id) + ["chumby-skip", "chumby-ring"], plan: p2) == [plan[0].id], "only our own stale ids go: the skipped ring's")
    expect(p2.first?.card == true && p2.first?.at == at(2026, 11, 11, 13), "the card moves to the next ring")
    // A ring about to begin is left to the Mac; one already begun is not planned.
    let late = RingSchedule.plan(BackupPlan.rings(in: s, now: at(2026, 11, 11, 11).addingTimeInterval(-1)), now: at(2026, 11, 11, 11).addingTimeInterval(-1), cards: true)
    expect(late.first?.at == at(2026, 11, 11, 13), "a ring a second away is not planned")
    let n = RingSchedule.note(plan, cardID: "A1")
    expect((n["rings"] as? [Int]) == plan.map { Int($0.at.timeIntervalSince1970) } && ((n["cards"] as? [[String: Any]])?.first?["id"] as? String) == "A1", "the Mac is told every second and the card")
    expect(RingSchedule.note(plan, cardID: nil)["cards"] == nil, "no card id, no card")
    // Never before the Chumby (12-03): the phone's own second is a few seconds after the minute, by the Chumby's clock.
    expect(plan.allSatisfy { $0.lateBy == RingSchedule.late && $0.fire == $0.at.addingTimeInterval(RingSchedule.late) }, "3 s after the minute with the clocks agreeing")
    expect(RingSchedule.lateBy(skew: -0.3) == 4 && RingSchedule.lateBy(skew: 0) == 3 && RingSchedule.lateBy(skew: 0.4) == 3 && RingSchedule.lateBy(skew: -2) == 5, "by the Chumby's clock, in whole seconds, rounded later")
    let skewed = RingSchedule.plan(BackupPlan.rings(in: s, now: now), now: now, cards: true, skew: -1.4)
    expect(skewed.map(\.at) == plan.map(\.at) && skewed.allSatisfy { $0.lateBy == 5 } && skewed.map(\.id) == plan.map(\.id), "a Chumby behind: later, under the same ids and minutes")
    expect((n["late"] as? Int) == 3, "the Mac is told how many seconds after the minute")
    ChumbyClock.reset()
    let here = Date().timeIntervalSince1970
    expect(ChumbyClock.skew == 0, "no reading: the clocks taken as one")
    ChumbyClock.note(chumbyNow: (here - 40).rounded(.down), here: here)
    ChumbyClock.note(chumbyNow: here - 0.25, here: here)
    ChumbyClock.note(chumbyNow: here - 400, here: here)
    ChumbyClock.note(chumbyNow: nil, here: here)
    expect(abs(ChumbyClock.skew + 0.25) < 0.001, "the best reading of the half hour counts, an old copy and a made-up clock don't: \(ChumbyClock.skew)")
    ChumbyClock.note(chumbyNow: here + 2000 + 1, here: here + 2000)
    expect(abs(ChumbyClock.skew - 1) < 0.001, "and readings older than half an hour are let go")
    ChumbyClock.reset()
    // (12-25: the only list read before a ring was the Mac's copy, 8 s old, and the card came 8 s late)
    let copy = Date().timeIntervalSince1970 - 8
    ChumbyClock.note(chumbyNow: copy)
    ChumbyClock.note(chumbyNow: copy, age: 8)
    expect(abs(ChumbyClock.skew) < 0.5 && RingSchedule.lateBy(skew: min(ChumbyClock.skew, 0)) <= 4, "a copy's age is counted: \(ChumbyClock.skew)")
    ChumbyClock.note(chumbyNow: copy, age: 4000)
    expect(abs(ChumbyClock.skew) < 0.5, "a copy marked old says nothing of the clock")
    ChumbyClock.reset()
    expect(RingSchedule.isOurs("chumby-ring-29400000") && !RingSchedule.isOurs("chumby-ring") && !RingSchedule.isOurs("chumby-ring-state"), "ids told apart")
    expect(RingSchedule.plan(BackupPlan.rings(in: state((0..<20).map { alarm("A\($0)", "daily", String(600 + $0)) }), now: now), now: now, cards: true).count == RingSchedule.limit, "never more than the limit")
}

// MARK: Ruling 2026-12-04: an alarm he sets for the day, earlier than its calendar wake, takes the day
section("the day's own alarm takes the day (ruling 12-04)")
do {
    var r = WakeRules(); r.enabled = true
    let shift = event("s1", "CR Shift: Screener", at(2026, 11, 11, 18))
    let plan = WakePlanner.plan([shift], rules: r, now: now, calendar: ny)
    let w = plan[0], name = WakePlanner.alarmName(w)
    expect(w.wake == at(2026, 11, 11, 15, 20), "the shift's wake is 3:20 PM")
    let omg = alarm("omg", "daily", "660")                                     // the no-work default, kept for ages
    let calOn = once(name, w.wake)
    let one = once("Up early", at(2026, 11, 11, 13))
    func decide(_ alarms: [Alarm], rules: WakeRules = r, plan p: [PlannedWake] = plan, defaults: Set<String> = [NoWorkDefault.id(alarm("omg", "daily", "660"))], skipped: SkippedAlarm? = nil, clock: Date = now, rings: [Double] = []) -> [String: StandAside] {
        DayPrecedence.decide(p, alarms: alarms, skipped: skipped, rules: rules, defaults: defaults, now: clock, calendar: ny, rings: rings)
    }
    // A one-off at 1 PM, before the 3:20 wake: it takes the day.
    let d = decide([omg, calOn, one])
    expect(d[w.key] == StandAside(name: "Up early", at: at(2026, 11, 11, 13)), "an earlier one-off of his takes the day")
    expect("\(DayPrecedence.short(w.wake, ny)) skipped: you’re up at \(DayPrecedence.short(at(2026, 11, 11, 13), ny))" == "3:20 PM skipped: you’re up at 1 PM", "said plainly: “3:20 PM skipped: you’re up at 1 PM”")
    // On the Chumby: the calendar alarm held off at 1 PM, the wake at 3:20 gone, his other alarms untouched.
    var st = state([omg, calOn, one])
    let saved = st.alarms
    let permit = st.applyCalendar(plan, keep: CalendarKeep(plan: plan, events: [shift]), aside: d)
    let held = st.alarms.filter(\.isCalendar)
    expect(held.count == 1 && !held[0].isOn && held[0].time == mins(at(2026, 11, 11, 13)) && held[0].name == name, "the day's calendar alarm is held off at the minute of his alarm")
    expect(permit.userOff.contains(calOn.key), "switching it off is his alarm's doing, so the safety net lets it go")
    expect((try? AlarmWriter.check(saved: saved, sending: st.alarms, permit: permit, clock: now)) == true, "the save passes the safety net and tells the Chumby the drop is meant (force=1)")
    expect(st.ring(of: omg, after: now) == at(2026, 11, 12, 11), "the daily default stays quiet: still a calendar day")
    expect(st.nextRing(after: now)?.alarm.name == "Up early", "his 1 PM is what rings")
    let rings = BackupPlan.rings(in: st, now: now, horizon: 12 * 3600)
    expect(rings.map(\.at) == [at(2026, 11, 11, 13)], "the phone's backup and ring notices see one ring, 1 PM, and none at 3:20")
    // Saved again, nothing changes (no save loop).
    var again = st
    _ = again.applyCalendar(plan, keep: CalendarKeep(plan: plan, events: [shift]), aside: decide(st.alarms))
    expect(ChumbyAPI.form(again.alarmForm()) == ChumbyAPI.form(st.alarmForm()), "deciding again on the Chumby's new list changes nothing")
    // Later than the wake: no.
    expect(decide([omg, calOn, once("Late", at(2026, 11, 11, 16))]).isEmpty, "an alarm later than the calendar wake doesn't replace it")
    // Deleted, moved later, switched off: the wake comes back.
    expect(decide([omg] + held).isEmpty, "his alarm deleted: nothing takes the day")
    var back = state([omg] + held)
    _ = back.applyCalendar(plan, keep: CalendarKeep(plan: plan, events: [shift]), aside: decide(back.alarms))
    let restored = back.alarms.filter(\.isCalendar)
    expect(restored.count == 1 && restored[0].isOn && restored[0].time == mins(w.wake), "and the calendar wake is back on at 3:20, the held copy gone")
    expect(decide([omg] + held + [once("Up early", at(2026, 11, 11, 17))]).isEmpty, "moved later than the wake: un-skipped")
    expect(decide([omg] + held + [once("Up early", at(2026, 11, 11, 13), on: false)]).isEmpty, "switched off: un-skipped")
    expect(decide([omg] + held + [once("Up early", at(2026, 11, 11, 12))])[w.key]?.at == at(2026, 11, 11, 12), "moved earlier: held at the new minute")
    // A skip of his own alarm: it won't ring, so it doesn't take the day.
    expect(decide([omg, calOn, one], skipped: SkippedAlarm(name: "Up early", at: at(2026, 11, 11, 13).timeIntervalSince1970, when: "once")).isEmpty, "his alarm skipped on the Chumby doesn't take the day")
    // A skip he made himself (the day's switch off) is his: never undone here, and the day goes off the Chumby as before.
    var rs = r; rs.skipped = [w.key]
    let ps = WakePlanner.plan([shift], rules: rs, now: now, calendar: ny)
    expect(decide([omg, calOn, one], rules: rs, plan: ps).isEmpty, "a day he skipped by hand is left to his skip")
    var sk = state([omg, calOn, one])
    _ = sk.applyCalendar(ps.filter { !$0.skipped }, keep: CalendarKeep(plan: ps, events: [shift]), aside: decide(sk.alarms, rules: rs, plan: ps))
    expect(!sk.alarms.contains { $0.isCalendar } && rs.skipped == [w.key], "his skip stands: the wake off the Chumby, his skip kept")
    // One tap brings the wake back; the note can offer the skip again.
    var ra = r; ra.ringAnyway = [w.key]
    expect(decide([omg, calOn, one], rules: ra).isEmpty, "brought back with one tap: the calendar wake rings too")
    // Not his: naps, catch-ups, test alarms, other calendar alarms, the long-kept daily default.
    expect(decide([omg, calOn, once("Nap", at(2026, 11, 11, 13)), once("Catch-up", at(2026, 11, 11, 13)), once("chtest radio", at(2026, 11, 11, 13)), once("Calendar: Dentist", at(2026, 11, 11, 12))]).isEmpty, "a nap, catch-up, test alarm or another calendar alarm never takes the day")
    expect(decide([omg, calOn]).isEmpty, "the no-work default (omg, 11 AM) never takes the day")
    expect(decide([alarm("omg", "daily", "600"), calOn]).isEmpty, "nor when he moves its time: the mark goes by name and repeat")
    expect(decide([omg, calOn], defaults: [])[w.key]?.at == at(2026, 11, 11, 11), "unmarked, a repeating alarm before the wake is his day's alarm")
    expect(NoWorkDefault.seeded([omg, alarm("omg", "weekday", "660"), alarm("", "daily", "780"), once("omg", at(2026, 11, 11, 13))]) == [NoWorkDefault.id(omg)], "before any mark: omg every day is the default, nothing else")
    // Any other repeating alarm he made counts (12-04: a daily 1 PM made the night before the shift).
    let daily1 = alarm("", "daily", "780")
    let fresh = decide([omg, calOn, daily1])
    expect(fresh[w.key]?.at == at(2026, 11, 11, 13), "his daily 1 PM takes the day")
    expect(decide([omg, calOn, daily1], defaults: [NoWorkDefault.id(omg), NoWorkDefault.id(daily1)]).isEmpty, "unless he marked it the no-work default")
    var sd = state([omg, calOn, daily1])
    _ = sd.applyCalendar(plan, keep: CalendarKeep(plan: plan, events: [shift]), aside: fresh)
    expect(sd.ring(of: daily1, after: now) == at(2026, 11, 11, 13), "and on the Chumby the repeating 1 PM rings that day")
    expect(sd.ring(of: omg, after: now) == at(2026, 11, 12, 11), "while the default stays quiet")
    let other = alarm("hell nah", "weekday", "885")
    expect(state(sd.alarms + [other]).ring(of: other, after: now) == at(2026, 11, 12, 14, 45), "a repeating alarm at another minute stays quiet too")
    // An alarm for one weekday counts whenever it was made.
    let wed = alarm("Wednesday", "wednesday", "750")
    let dw = decide([omg, calOn, wed])
    expect(dw[w.key]?.at == at(2026, 11, 11, 12, 30), "an alarm for that weekday takes the day")
    expect(decide([omg, calOn, wed], defaults: [NoWorkDefault.id(omg), NoWorkDefault.id(wed)]).isEmpty, "unless marked a no-work default too")
    var sw = state([omg, calOn, wed]); _ = sw.applyCalendar(plan, keep: CalendarKeep(plan: plan, events: [shift]), aside: dw)
    expect(sw.ring(of: wed, after: now) == at(2026, 11, 11, 12, 30), "and rings that day")
    // A calendar day still on stays quiet for the weekday alarm when the calendar wake is the day's (no stand-aside).
    expect(state([calOn, wed]).ring(of: wed, after: now) == at(2026, 11, 18, 12, 30), "without a stand-aside, a calendar day keeps it quiet as before")
    // Once his alarm's minute has gone by, the day stays as set, even after the one-off has left the list.
    let after = at(2026, 11, 11, 14)
    let rangAt = at(2026, 11, 11, 13).timeIntervalSince1970 + 2
    expect(decide([omg] + held, clock: after, rings: [rangAt])[w.key]?.at == at(2026, 11, 11, 13), "his alarm rang (the Chumby's record): the wake stays skipped, never flipping back")
    expect(decide([omg] + held, clock: after, rings: [rangAt + 9 * 60])[w.key] != nil, "or its ring ended within the hour (a Stop at 1:09)")
    // Regate 12-04, alarm safety: his 1 PM skipped from the widget, Siri or the Chumby's SKIP leaves no ring record.
    expect(decide([omg] + held + [once("Up early", at(2026, 11, 11, 13), on: false)], clock: after).isEmpty, "his 1 PM skipped, opened at 2 PM: no ring on record, so 3:20 rings again")
    var skippedDay = state([omg] + held); skippedDay.now = after.timeIntervalSince1970
    _ = skippedDay.applyCalendar(plan, keep: CalendarKeep(plan: plan, events: [shift]), aside: decide(skippedDay.alarms, clock: after))
    expect(skippedDay.alarms.contains { $0.isCalendar && $0.isOn && $0.time == mins(w.wake) }, "and the Chumby gets the 3:20 wake back on")
    expect(decide([omg] + held, clock: after, rings: [at(2026, 11, 11, 11).timeIntervalSince1970]).isEmpty, "a ring at another hour proves nothing")
    var rec = state([one]); rec.rang = Ring(t: rangAt, name: "Up early"); rec.ends = [RingEnd(t: rangAt + 60, kind: "stop", name: "Up early"), RingEnd(t: rangAt, kind: "stop", name: "Calendar: Shift")]
    rec.missed = [ChumbyState.Missed(at: 1, rang: true, name: "Nap")]
    expect(DayPrecedence.ringTimes(rec) == [rangAt, rangAt + 60], "ring records: his own rings and ends, never a calendar alarm's or a nap's")
    var mute = state([omg] + held); mute.rang = Ring(t: rangAt, name: "Up early"); mute.missed = [ChumbyState.Missed(at: rangAt - 2, rang: true, silent: true, name: "Up early")]
    expect(DayPrecedence.ringTimes(mute).isEmpty && decide(mute.alarms, clock: after, rings: DayPrecedence.ringTimes(mute)).isEmpty, "his 1 PM rang with no sound: not a wake-up, so 3:20 comes back")
    // Skipping it from a widget, Siri or Shortcuts is refused (chumbySetSkip): the Chumby can't bring the wake back.
    expect(state([omg] + held + [one]).takesTheDay(at(2026, 11, 11, 13)) && !state([omg, calOn, one]).takesTheDay(at(2026, 11, 11, 13)), "the ring that took the day is known as such")
    expect(decide([omg, calOn], clock: after).isEmpty, "but a wake never held aside isn't skipped after the fact")
    // Two calendar events in a day: the plan wakes for the first, and only an alarm before that wake takes the day.
    let dentist = event("d1", "Dentist", at(2026, 11, 12, 12), hours: 1)
    let shift2 = event("s2", "CR Shift: Screener", at(2026, 11, 12, 18))
    let p2 = WakePlanner.plan([dentist, shift2], rules: r, now: now, calendar: ny)
    expect(p2.count == 1 && p2[0].title == "Dentist" && p2[0].wake == at(2026, 11, 12, 10, 30), "two events in a day: one wake, before the first")
    let c2 = once(WakePlanner.alarmName(p2[0]), p2[0].wake)
    expect(decide([c2, once("Lunch", at(2026, 11, 12, 13))], plan: p2).isEmpty, "an alarm between the two events doesn't take the day")
    expect(decide([c2, once("Early", at(2026, 11, 12, 9, 30))], plan: p2)[p2[0].key]?.at == at(2026, 11, 12, 9, 30), "one before the first wake does")
    expect(decide([c2, once("Last night", at(2026, 11, 12, 2))], plan: p2).isEmpty, "one in the small hours belongs to the night before")
    expect(!DayPrecedence.isHis(alarm("Nap", "once", "1")) && DayPrecedence.isHis(omg), "naps aren't his day's alarms")
    // The day's page says what rings and why, in plain words, true for a repeating alarm too (gate 12-04).
    let dflt: Set<String> = [NoWorkDefault.id(omg)]
    let sum1 = DayPrecedence.summary(w, aside: d[w.key], wouldTake: nil, alarms: [omg, one], defaults: dflt, now: now, calendar: ny)
    expect(sum1 == ["You’re up at 1 PM, so 3:20 PM is skipped.", "omg (11 AM) stays quiet: it’s your no-work alarm."], "taken: who wakes him, the wake skipped, the default quiet")
    expect(DayPrecedence.summary(w, aside: d[w.key], wouldTake: nil, alarms: [], defaults: dflt, now: at(2026, 11, 11, 14), calendar: ny).first == "You were up at 1 PM, so 3:20 PM is skipped.", "after his alarm: in the past")
    expect(DayPrecedence.summary(w, aside: nil, wouldTake: d[w.key], alarms: [omg], defaults: dflt, now: now, calendar: ny).first == "1 PM rings, then 3:20 PM.", "brought back over a one-off: both, in order")
    let rep = fresh[w.key]!
    expect(rep.repeats && DayPrecedence.summary(w, aside: nil, wouldTake: rep, alarms: [], defaults: dflt, now: now, calendar: ny).first == "3:20 PM rings. Your 1 PM alarm stays quiet that day.", "brought back over his daily 1 PM: the truth, it stays quiet")
    var back2 = state([omg, daily1, calOn]); var rb = r; rb.ringAnyway = [w.key]
    _ = back2.applyCalendar(plan, keep: CalendarKeep(plan: plan, events: [shift]), aside: decide(back2.alarms, rules: rb))
    expect(back2.ring(of: daily1, after: now) != at(2026, 11, 11, 13) && back2.nextRing(after: now)?.at == w.wake, "and on the Chumby: 3:20 rings, the daily 1 PM is quiet, as the words say")
    expect(DayPrecedence.summary(w, aside: nil, wouldTake: nil, alarms: [alarm("omg", "daily", "660", on: false)], defaults: dflt, now: now, calendar: ny).isEmpty, "plain day: no summary, the Wake row says it")
    expect(DayPrecedence.summary(w, aside: nil, wouldTake: nil, alarms: [omg], defaults: dflt, now: now, calendar: ny) == ["3:20 PM rings."], "an ordinary shift day with omg on: the wake alone, omg not named")
    // Nothing marked yet (a background sync before any reading): the marks come from the list just read, so omg never
    // takes a shift day (regate 12-04, finding 1).
    let firstMarks = NoWorkDefault.marks(stored: nil, alarms: [omg, calOn])
    expect(firstMarks == [NoWorkDefault.id(omg)] && decide([omg, calOn], defaults: firstMarks).isEmpty, "first sync with nothing stored: omg stays the default, the shift day stays on")
    expect(NoWorkDefault.marks(stored: [], alarms: [omg]).isEmpty, "once he has cleared every mark, his choice stands")
    // The day's one switch (gate 12-04), never fighting him.
    var sw0 = r
    sw0 = DayPrecedence.switched(sw0, key: w.key, on: true, taken: true)
    expect(sw0.ringAnyway == [w.key] && sw0.skipped.isEmpty, "on over his earlier alarm: the wake rings too")
    sw0 = DayPrecedence.switched(sw0, key: w.key, on: false, taken: true)
    expect(sw0.ringAnyway.isEmpty && sw0.skipped.isEmpty, "off again: back to his earlier alarm, never a hand skip")
    var hs = r; hs.skipped = [w.key]
    hs = DayPrecedence.switched(hs, key: w.key, on: true, taken: true)
    expect(hs.skipped.isEmpty && hs.ringAnyway == [w.key] && decide([omg, calOn, one], rules: hs).isEmpty, "skipped by hand and taken: on ends on, no snap back")
    let plainOff = DayPrecedence.switched(r, key: w.key, on: false, taken: false)
    expect(plainOff.skipped == [w.key] && DayPrecedence.switched(plainOff, key: w.key, on: true, taken: false).skipped.isEmpty, "a plain day: off is his skip, on takes it back")
    var wsk = w; wsk.skipped = true
    expect(DayPrecedence.summary(wsk, aside: nil, wouldTake: nil, alarms: [omg], defaults: dflt, now: now, calendar: ny) == ["3:20 PM is off: you switched this day off."], "a day he switched off says so")
}

section("the octopus's line stays long enough to read (12-04)")
do {
    expect(OctoSay.onScreen("blub.") == 3, "a short line: 3 s at least")
    expect(abs(OctoSay.onScreen("wake up to your internet life") - 3) < 0.001, "five words: still 3 s")
    let long = Array(repeating: "word", count: 30).joined(separator: " ")
    expect(abs(OctoSay.onScreen(long) - 3.3) < 0.001, "thirty words: 1.5 s plus 60 ms a word")
}

section("what the Chumby plays (a=state music)")
do {
    func music(_ j: String) -> MusicReport? {
        let x = try? JSONDecoder().decode(ChumbyState.self, from: Data(("{\"music\":" + j + "}").utf8))
        return x?.music
    }
    // As the Chumby says it (11-25), a station played from the app (the player's own source: its name, its number).
    let own = music(#"{"source":"pandora","label":"Morning Mix","state":"4100000000000001","playing":true}"#)
    expect(own?.pandoraStation == "4100000000000001" && own?.label == "Morning Mix", "a Pandora station playing is known by its number")
    // The hook's first form (11-25): "NUMBER##NAME".
    expect(music(#"{"source":"pandora","label":"Pandora Radio","state":"4100000000000002##Shoegaze Radio","playing":true}"#)?.pandoraStation == "4100000000000002", "and from NUMBER##NAME")
    expect(music(#"{"source":"pandora","label":"Shoegaze Radio","state":"4100000000000002","playing":false}"#)?.pandoraStation == nil, "a station held but stopped isn't playing")
    expect(music(#"{"source":"shoutcast","label":"Indie Pop Rocks","state":"x","playing":1}"#)?.pandoraStation == nil, "a radio stream isn't a station")
    expect(music("null") == nil, "nothing held, nothing named")
    let old = try? JSONDecoder().decode(ChumbyState.self, from: Data(#"{"music":{"playing":true}}"#.utf8))
    expect(old?.musicPlaying == true && old?.music?.pandoraStation == nil, "an older Chumby's bare playing still reads as playing")
}

// 12-08: the second backup (ring + 90 s) and the report to the Mac.
do {
    var n = 0
    func mk() -> UUID { n += 1; return UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }
    let now = at(2026, 12, 9, 12, 0)
    let ring = BackupPlan.Ring(at: at(2026, 12, 9, 13), name: "1 PM", lead: 240, leadAgain: 60)
    let main = BackupPlan.reconcile(kept: [], wanted: [ring], delay: 1, now: now, makeID: mk)
    let early = BackupPlan.reconcile(kept: [], wanted: BackupPlan.earlyRings([ring]), delay: 0, now: now, makeID: mk)
    expect(main.add.map(\.fireAt) == [at(2026, 12, 9, 13, 5)], "the first backup is ring + beep lead + delay (1:05)")
    expect(early.add.map(\.fireAt) == [at(2026, 12, 9, 13, 0).addingTimeInterval(90)], "the second is ring + 90 s")
    expect(BackupPlan.reconcile(kept: early.entries, wanted: BackupPlan.earlyRings([ring]), delay: 0, now: now, makeID: mk).add.isEmpty, "syncing again adds no third")
    let during = at(2026, 12, 9, 13, 0).addingTimeInterval(30)
    expect(stoppedHere(main.entries, now: during, name: "1 PM").cancel.count == 1 && stoppedHere(early.entries, now: during, name: "1 PM").cancel.count == 1, "a Stop cancels both")
    expect(stoppedOnIt(early.entries, now: during, at: ring.at).cancel.count == 1, "a Stop on the Chumby cancels the second too")
    let until = at(2026, 12, 9, 13, 9)
    let sm = BackupPlan.snoozed(main.entries, now: during, name: "1 PM", until: until, delay: 1, makeID: mk)
    let se = BackupPlan.snoozed(early.entries, now: during, name: "1 PM", until: until, delay: 0, makeID: mk)
    expect(sm.add.map(\.fireAt) == [until.addingTimeInterval(120)] && se.add.map(\.fireAt) == [until.addingTimeInterval(90)] && se.cancel.count == 1, "a Snooze moves both, the second to the snooze's end + 90 s")
    expect(BackupPlan.stableID(ringAt: ring.at, gen: 0) != BackupPlan.stableID(ringAt: ring.at, gen: 1) && BackupPlan.stopCandidates(at: ring.at).contains(BackupPlan.stableID(ringAt: ring.at, gen: 1)), "the extension can cancel either id")
    // the report
    let ok = BackupPlan.report(primary: main.entries, early: early.entries, live: main.entries.map(\.id) + early.entries.map(\.id), auth: "authorized", failures: [], now: now, clock: { $0 == at(2026, 12, 9, 13, 0).addingTimeInterval(90) ? "1:01 PM" : "1:05 PM" })
    expect((ok["summary"] as? String) == "backup armed for 1:01 PM" && (ok["armed"] as? [[String: Any]])?.count == 2, "armed: says when, lists both")
    let bad = BackupPlan.report(primary: [], early: [], live: [], auth: "authorized", failures: ["1:05 PM: denied"], now: now)
    expect((bad["summary"] as? String)?.hasPrefix("backup FAILED: 1:05 PM: denied") == true, "a refusal is reported as FAILED with iOS's words")
    let na = BackupPlan.report(primary: [], early: [], live: [], auth: "denied", failures: [], now: now)
    expect((na["summary"] as? String)?.contains("not authorized") == true, "no permission is reported")
    let ghost = BackupPlan.report(primary: main.entries, early: [], live: [], auth: "authorized", failures: [], now: now)
    expect((ghost["summary"] as? String)?.hasPrefix("backup FAILED") == true, "scheduled but not listed by AlarmManager is a failure")
    let none = BackupPlan.report(primary: [], early: [], live: [], auth: "authorized", failures: [], note: "no rings read yet", now: now)
    expect((none["summary"] as? String)?.contains("no rings read yet") == true, "a silent return says why")
    // kept across launches
    let enc = try? JSONEncoder().encode([ring]); expect((enc.flatMap { try? JSONDecoder().decode([BackupPlan.Ring].self, from: $0) }) == [ring], "rings survive being kept")
}

// 12-11: the 3:00 ring. The app is woken by iOS as each of its alarms goes off, and plans again; the 3:01:30 and 3:05
// backups were cancelled by that plan within a second of starting (AlarmManager listed 15, then 14). Now an alarm that has
// begun to sound is taken away only by a Stop or Snooze. And the ring's own alarm (shownRings) comes up at the Chumby's
// second, silent, with Stop and Snooze, kept in step both ways.
section("the phone's alarms at the ring (12-11)")
do {
    var n = 0
    func mk() -> UUID { n += 1; return UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }
    let ringAt = at(2026, 12, 11, 15), before = at(2026, 12, 11, 14, 0)
    let ring = BackupPlan.Ring(at: ringAt, name: "Calendar: CR Shift: Screener", lead: 240, leadAgain: 60)
    let main = BackupPlan.reconcile(kept: [], wanted: [ring], delay: 1, now: before, makeID: mk)
    let early = BackupPlan.reconcile(kept: [], wanted: BackupPlan.earlyRings([ring]), delay: 0, now: before, makeID: mk)
    let shownW = BackupPlan.shownRings([ring], late: 3)
    let shown = BackupPlan.reconcile(kept: [], wanted: shownW, delay: 0, now: before, makeID: mk)
    expect(shown.add.map(\.fireAt) == [ringAt.addingTimeInterval(3)], "the ring's own alarm comes up at the phone's second for the ring (3 s after its minute)")
    // The app woken at 3:05:00.3 by the backup going off, the rings it kept still listing the 3:00 ring (kept an hour):
    let woke = at(2026, 12, 11, 15, 5).addingTimeInterval(0.3)
    let keptMain = BackupPlan.reconcile(kept: main.entries, wanted: [ring], delay: 1, now: woke, makeID: mk)
    expect(keptMain.cancel.isEmpty && keptMain.add.isEmpty && keptMain.entries == main.entries, "the 3:05 backup, sounding, is not cancelled by the wake it causes")
    let keptGone = BackupPlan.reconcile(kept: main.entries, wanted: [], delay: 1, now: woke, makeID: mk)
    expect(keptGone.cancel.isEmpty, "nor once a newer read of the Chumby no longer lists the ring")
    let wokeEarly = ringAt.addingTimeInterval(91)
    expect(BackupPlan.reconcile(kept: early.entries, wanted: BackupPlan.earlyRings([ring]), delay: 0, now: wokeEarly, makeID: mk).cancel.isEmpty, "the 3:01:30 one either")
    expect(BackupPlan.reconcile(kept: shown.entries, wanted: shownW, delay: 0, now: ringAt.addingTimeInterval(4), makeID: mk).cancel.isEmpty, "nor the ring's own alarm as it comes up")
    expect(BackupPlan.reconcile(kept: main.entries, wanted: [], delay: 1, now: ringAt.addingTimeInterval(BackupPlan.sounding + 400), makeID: mk).cancel.count == 1, "an hour on it is tidied away")
    // Stop anywhere while they sound: every lane for that ring goes, the ones sounding too.
    let during = at(2026, 12, 11, 15, 6)
    for (lane, e) in [("main", main.entries), ("early", early.entries), ("shown", shown.entries)] {
        expect(stoppedHere(e, now: during, name: ring.name).cancel.count == 1, "a Stop on the phone silences the \(lane) alarm though it is already sounding")
        expect(stoppedOnIt(e, now: during, at: ringAt).cancel.count == 1, "a Stop on the Chumby, told by the Mac, does too (\(lane))")
        expect(BackupPlan.fromEnds(e, ends: [RingEnd(t: during.timeIntervalSince1970 - 20, kind: "stop", name: ring.name, until: nil)], now: during, delay: 0).cancel.count == 1, "and the Chumby's own Stop row read by the app (\(lane))")
    }
    // Snooze anywhere: the ring's own alarm moves to the snooze's end (and comes up again then); the backups move as before.
    let until = at(2026, 12, 11, 15, 9)
    let sShown = BackupPlan.snoozed(shown.entries, now: ringAt.addingTimeInterval(20), name: ring.name, until: until, delay: 0, makeID: mk)
    expect(sShown.cancel.count == 1 && sShown.add.map(\.fireAt) == [until.addingTimeInterval(3)], "a Snooze ends the alarm showing and shows it again 3 s after the snooze's end")
    let eShown = BackupPlan.fromEnds(shown.entries, ends: [RingEnd(t: ringAt.timeIntervalSince1970 + 15, kind: "snooze", name: ring.name, until: until.timeIntervalSince1970)], now: ringAt.addingTimeInterval(30), delay: 0, makeID: mk)
    expect(eShown.add.map(\.fireAt) == [until.addingTimeInterval(3)], "a Snooze on the Chumby, read by the app, does the same")
    // Over without a Stop: the ring's own alarm goes (nothing rings to show), the backups stay (that is what they are for).
    let overAt = ringAt.addingTimeInterval(1800)
    expect(BackupPlan.ringOver(shown.entries, now: overAt, at: ringAt).cancel.count == 1, "a ring that played out ends the ring's own alarm")
    expect(BackupPlan.ringOver(shown.entries, now: overAt, at: ringAt.addingTimeInterval(-3600)).cancel.isEmpty, "an over for another ring doesn't")
    expect(BackupPlan.ringOver(sShown.entries, now: ringAt.addingTimeInterval(60), at: ringAt).cancel.isEmpty, "nor one a snooze moved ahead (the extension's late notice of a Chumby snooze)")
    expect(BackupPlan.ringOver(shown.entries, now: ringAt.addingTimeInterval(1), at: ringAt).cancel.isEmpty, "nor one that hasn't come up yet")
    // A reading that says nothing rings, taken after the alarm came up.
    // 12-23: only once the Chumby has been quiet long enough (BackupPlan.quietSettle, 12 min): its line is empty too
    // through a birdsong and through a panel restart that cut a ring, and a Chumby before the 12-24 build can't say which.
    expect(BackupPlan.quietSettle == 12 * 60, "twelve minutes")
    expect(BackupPlan.quiet(shown.entries, now: ringAt.addingTimeInterval(120), asOf: ringAt.addingTimeInterval(110)).cancel.isEmpty, "a reading 110 s in that says nothing rings no longer ends it (12-23: a cut ring, or a birdsong still to come, reads the same)")
    expect(BackupPlan.quiet(shown.entries, now: ringAt.addingTimeInterval(700), asOf: ringAt.addingTimeInterval(690)).cancel.isEmpty, "nor one 11 min 30 s in, while a birdsong could still be playing")
    expect(BackupPlan.quiet(shown.entries, now: ringAt.addingTimeInterval(740), asOf: ringAt.addingTimeInterval(725)).cancel.count == 1, "one past 12 min ends it")
    expect(BackupPlan.quiet(shown.entries, now: ringAt.addingTimeInterval(20), asOf: ringAt.addingTimeInterval(10)).cancel.isEmpty, "an older copy, from about when it came up, doesn't")
    expect(BackupPlan.quiet(sShown.entries, now: ringAt.addingTimeInterval(900), asOf: ringAt.addingTimeInterval(890)).cancel.isEmpty, "nor does it end one still ahead")
    // The Chumby's own word that the birdsong plays: nothing goes, however long the alarm has been up.
    expect(BackupPlan.quiet(shown.entries, now: ringAt.addingTimeInterval(900), asOf: ringAt.addingTimeInterval(890), birdsong: true).cancel.isEmpty, "never while the birdsong plays")
    // A ring this phone saw ringing later than its minute (rung again after a cut, or a snooze run out): quiet counts from then.
    expect(BackupPlan.quiet(shown.entries, now: ringAt.addingTimeInterval(900), asOf: ringAt.addingTimeInterval(890), rang: ringAt.addingTimeInterval(600)).cancel.isEmpty, "seen ringing 10 min in, cut, read 5 min later: kept")
    expect(BackupPlan.quiet(shown.entries, now: ringAt.addingTimeInterval(1400), asOf: ringAt.addingTimeInterval(1330), rang: ringAt.addingTimeInterval(600)).cancel.count == 1, "12 min after it was last seen ringing: ended")
    expect(BackupPlan.quiet(shown.entries, now: ringAt.addingTimeInterval(740), asOf: ringAt.addingTimeInterval(725), rang: ringAt.addingTimeInterval(-86400)).cancel.count == 1, "yesterday's ring, seen then, holds nothing")
    // Its ids are its own: the extension ends it without touching a backup, and the reverse.
    let bk = BackupPlan.stableID(ringAt: ringAt, gen: 0), sh = BackupPlan.stableID(ringAt: ringAt, gen: 0, shown: true)
    expect(bk != sh && BackupPlan.decode(sh) == nil && BackupPlan.decode(sh, shown: true)?.gen == 0 && BackupPlan.decode(bk, shown: true) == nil, "the ring's own alarm has ids apart from the backups'")
    expect(BackupPlan.stopMatches([bk, sh], at: ringAt) == [bk] && BackupPlan.stopMatches([bk, sh], at: ringAt, shown: true) == [sh], "matched by lane")
    expect(BackupPlan.stopCandidates(at: ringAt.addingTimeInterval(40), shown: true).contains(sh), "and the extension's candidates hold it")
    let rk = BackupPlan.rekeyed(shown, inUse: [], shown: true)
    expect(rk.add.allSatisfy { BackupPlan.decode($0.id, shown: true) != nil }, "new ring alarms get the shown lane's ids")
    // The report: listed with "show", never counted as a backup.
    let rkMain = BackupPlan.rekeyed(main, inUse: [])
    let rep = BackupPlan.report(primary: rkMain.entries, early: [], shown: rk.entries, live: rkMain.entries.map(\.id) + rk.entries.map(\.id), auth: "authorized", failures: [], now: before, clock: { $0 == ringAt.addingTimeInterval(3) ? "3:00 PM" : "3:05 PM" })
    let rows = rep["armed"] as? [[String: Any]] ?? []
    expect(rows.count == 2 && rows.filter { ($0["show"] as? Bool) == true }.count == 1, "the report lists the ring's own alarm, marked show")
    expect((rep["summary"] as? String) == "backup armed for 3:05 PM; ring shown 3:00 PM", "and says both: \(rep["summary"] ?? "")")
    // One alarm for one ring (gate, 12-11): the quiet one goes once a loud backup for the ring sounds.
    let y0 = BackupPlan.yielding(shown.entries, to: main.entries + early.entries, now: ringAt.addingTimeInterval(60))
    expect(y0.cancel.isEmpty, "before any backup sounds, the quiet alarm stays")
    let y1 = BackupPlan.yielding(shown.entries, to: main.entries + early.entries, now: ringAt.addingTimeInterval(91))
    expect(y1.cancel.map(\.id) == shown.entries.map(\.id), "the +90 s backup sounding takes the quiet alarm down: one alarm up")
    expect(BackupPlan.yielding(sShown.entries, to: main.entries + early.entries, now: ringAt.addingTimeInterval(91)).cancel.isEmpty, "a quiet alarm moved to a snooze's end stays")
    // A Stop or Snooze that didn't land: the quiet alarm comes back up 3 s on, for the same ring.
    let pressed = ringAt.addingTimeInterval(40)
    let back = BackupPlan.reshown(shown.entries, backups: main.entries + early.entries, now: pressed, name: nil, makeID: mk)
    expect(back.cancel.count == 1 && back.add.map(\.fireAt) == [pressed.addingTimeInterval(3)] && back.add.first?.ringAt == ringAt, "a failed Stop puts the alarm back up in 3 s")
    expect(BackupPlan.reshown(shown.entries, backups: main.entries + early.entries, now: ringAt.addingTimeInterval(95), name: nil, makeID: mk).add.isEmpty, "not while a backup for the ring is sounding (it has the keys)")
    expect(BackupPlan.reshown(sShown.entries, backups: [], now: pressed, name: nil, makeID: mk).add.isEmpty, "nor for one already moved ahead")
    let again = BackupPlan.reshown(back.entries, backups: [], now: pressed.addingTimeInterval(10), name: nil, makeID: mk)
    expect(again.add.isEmpty && again.cancel.isEmpty, "once only: a second press that doesn't land, backups off, doesn't bring it back again")
    // With tomorrow's ring in the list too (his real list always has one), only the ring in progress is put back, once.
    let tomorrow = BackupPlan.Entry(id: mk(), ringAt: ringAt.addingTimeInterval(86400), name: ring.name, fireAt: ringAt.addingTimeInterval(86403))
    let withNext = BackupPlan.reshown(shown.entries + [tomorrow], backups: [], now: pressed, name: nil, makeID: mk)
    expect(withNext.add.count == 1 && withNext.add[0].ringAt == ringAt && withNext.entries.contains(tomorrow), "a later ring in the list: only today's is put back, tomorrow's untouched")
    expect(BackupPlan.reshown(withNext.entries, backups: [], now: pressed.addingTimeInterval(10), name: nil, makeID: mk).add.isEmpty, "and only once, with tomorrow's still in the list")
    // A Stop from a loud backup (which has the same keys): the quiet one has already gone and doesn't come back.
    expect(BackupPlan.reshown(y1.entries, backups: main.entries + early.entries, now: ringAt.addingTimeInterval(100), name: nil, makeID: mk).add.isEmpty, "a Stop from the backup leaves no quiet alarm to come back")
    // A Snooze on a loud backup the Chumby didn't take (its ring died, or it isn't answering): the phone snoozes it itself.
    let at91 = ringAt.addingTimeInterval(95), nine = at91.addingTimeInterval(540)
    let soundingEarly = Set(early.entries.map(\.id))
    let here = BackupPlan.snoozedHere(early.entries, sounding: soundingEarly, now: at91, until: nine, makeID: mk)
    expect(here.cancel.map(\.id) == early.entries.map(\.id) && here.add.map(\.fireAt) == [nine] && here.add.first?.ringAt == ringAt, "the sounding +90 s backup moves 9 min on")
    expect(BackupPlan.snoozedHere(main.entries, sounding: soundingEarly, now: at91, until: nine, makeID: mk).add.isEmpty, "the +5 min one, not yet sounding, stays where it is")
    expect(BackupPlan.snoozedHere(early.entries, sounding: [], now: at91, until: nine, makeID: mk).add.isEmpty, "one iOS doesn't call sounding (already stopped) isn't brought back")
    let oldSaved = try? JSONDecoder().decode(BackupPlan.Entry.self, from: Data(#"{"id":"00000000-0000-0000-0000-000000000001","ringAt":0,"name":"x","fireAt":60}"#.utf8))
    expect(oldSaved?.reshown == nil, "a backup saved before 12-11 still reads back")
    // A week of wakes at every alarm's second never cancels one: a ledger of every lane through a ring nobody stops.
    var kept = (main: main.entries, early: early.entries, shown: shown.entries), cancelled = 0
    for sec in stride(from: 0.0, through: 1800, by: 15) {
        let t = ringAt.addingTimeInterval(sec)
        let m = BackupPlan.reconcile(kept: kept.main, wanted: [ring], delay: 1, now: t, makeID: mk)
        let e = BackupPlan.reconcile(kept: kept.early, wanted: BackupPlan.earlyRings([ring]), delay: 0, now: t, makeID: mk)
        let s = BackupPlan.reconcile(kept: kept.shown, wanted: shownW, delay: 0, now: t, makeID: mk)
        cancelled += m.cancel.count + e.cancel.count + s.cancel.count + m.add.count + e.add.count + s.add.count
        kept = (m.entries, e.entries, s.entries)
    }
    expect(cancelled == 0, "half an hour of wakes every 15 s cancels or re-arms nothing: \(cancelled)")
}

section("a Snooze pressed again (12-12)")
do {
    let t0 = Date(timeIntervalSince1970: 1_797_107_558), end = t0.addingTimeInterval(540)
    expect(RingPress.snoozeStands(confirmedAt: t0, cardAgain: end, now: t0.addingTimeInterval(2)), "a second Snooze 2 s after one confirmed sends nothing")
    expect(RingPress.snoozeStands(confirmedAt: t0, cardAgain: end, now: t0.addingTimeInterval(59)), "nor 59 s after")
    expect(!RingPress.snoozeStands(confirmedAt: t0, cardAgain: end, now: t0.addingTimeInterval(61)), "a minute on it is a press of its own and goes")
    expect(!RingPress.snoozeStands(confirmedAt: t0, cardAgain: t0.addingTimeInterval(1), now: t0.addingTimeInterval(5)), "the snooze over (ringing again): it goes")
    expect(!RingPress.snoozeStands(confirmedAt: t0, cardAgain: nil, now: t0.addingTimeInterval(5)), "no snooze on the card: it goes")
    expect(!RingPress.snoozeStands(confirmedAt: nil, cardAgain: end, now: t0), "never confirmed: it goes")
    expect(!RingPress.snoozeStands(confirmedAt: t0.addingTimeInterval(30), cardAgain: end, now: t0), "a confirmation from the future (a clock change) counts for nothing")
    // another door's snooze landed while this one was on its way: the card keeps the countdown (nothingRinging, stands)
    expect(RingPress.snoozeStands(confirmedAt: t0, cardAgain: end, now: t0.addingTimeInterval(6)), "another door's snooze just landed: the countdown stays")
}

// 12-13, the 3:25 PM ring he slept through (late for work): AlarmManager listed 16 with 15, then 14, held. Those two were
// the +90 s and +5 min backups sounding (a report counts only alarms still ahead), not leftovers; but anything AlarmManager
// lists that the phone doesn't plan now goes, from AlarmManager's own list, and the ring's own full-screen alarm is never
// armed with the setting off.
section("nothing on the phone it doesn't plan (12-13)")
do {
    let ringAt = Date(timeIntervalSince1970: 1_797_193_500)              // 2026-12-13 15:25 New York
    let now = ringAt.addingTimeInterval(330)                               // 3:30:30, both backups sounding
    let early = BackupPlan.stableID(ringAt: ringAt, gen: 0), main = BackupPlan.stableID(ringAt: ringAt, gen: 1)
    let tomorrow = BackupPlan.stableID(ringAt: ringAt.addingTimeInterval(70_200), gen: 0)
    let hush = BackupPlan.stableID(ringAt: ringAt, gen: 0, shown: true), hushNext = BackupPlan.stableID(ringAt: ringAt.addingTimeInterval(70_200), gen: 0, shown: true)
    let stray = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    let planned: Set<UUID> = [early, main, tomorrow]
    expect(BackupPlan.unplanned(listed: [early, main, tomorrow], alerting: [early, main], planned: planned, handled: [], now: now).isEmpty, "the two backups sounding and tomorrow's: all planned, nothing goes")
    expect(BackupPlan.unplanned(listed: [early, main, tomorrow, hushNext], alerting: [early, main], planned: planned, handled: [], now: now) == [hushNext], "a 12-11 ring alarm waiting for tomorrow goes")
    expect(BackupPlan.unplanned(listed: [early, hush], alerting: [early, hush], planned: [early], handled: [], now: now) == [hush], "the silent ring alarm goes even as it sounds")
    expect(BackupPlan.unplanned(listed: [stray], alerting: [stray], planned: [], handled: [], now: now) == [stray], "an id from no scheme of ours goes, sounding or not")
    expect(BackupPlan.unplanned(listed: [main], alerting: [main], planned: [], handled: [], now: now).isEmpty, "a loud backup sounding for this ring, its record lost, is left to wake him")
    expect(BackupPlan.unplanned(listed: [main], alerting: [main], planned: [], handled: [ringAt.timeIntervalSince1970], now: now) == [main], "unless he already stopped that ring")
    expect(BackupPlan.unplanned(listed: [main], alerting: [main], planned: [], handled: [], now: ringAt.addingTimeInterval(BackupPlan.sounding + 60)) == [main], "or it has sounded past the hour")
    expect(BackupPlan.unplanned(listed: [tomorrow], alerting: [], planned: [], handled: [], now: now) == [tomorrow], "a backup the lists don't plan, not sounding, goes")
    // The report counts what sounds and what is left over.
    var n = 0
    func mk() -> UUID { n += 1; return UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }
    let ring = BackupPlan.Ring(at: ringAt, name: "Calendar: CR Shift: Screener / Backup Ex", lead: 240, leadAgain: 60)
    let m = BackupPlan.rekeyed(BackupPlan.reconcile(kept: [], wanted: [ring], delay: 1, now: ringAt.addingTimeInterval(-3600), makeID: mk), inUse: [early])
    let e = BackupPlan.Entry(id: early, ringAt: ringAt, name: ring.name, fireAt: ringAt.addingTimeInterval(90), again: 90)
    let rep = BackupPlan.report(primary: m.entries, early: [e], live: m.entries.map(\.id) + [early], auth: "authorized", failures: [], sounding: Set(m.entries.map(\.id) + [early]), unplanned: 0, showing: false, now: now)
    expect(rep["alarms"] as? Int == 2 && rep["sounding"] as? Int == 2 && rep["unplanned"] as? Int == 0 && (rep["armed"] as? [Any])?.count == 0, "3:30:30: two listed, both sounding, none ahead, none left over")
    expect(rep["showing"] as? Bool == false, "and the full-screen setting is told")
    let left = BackupPlan.report(primary: [], early: [], live: [hushNext], auth: "authorized", failures: [], unplanned: 1, now: now)
    expect((left["summary"] as? String)?.hasSuffix("; 1 not planned") == true && left["unplanned"] as? Int == 1, "one it couldn't take away is said: \(left["summary"] ?? "")")
    // The ring's own lane with the setting off: it only ever empties.
    let s = BackupPlan.Entry(id: hush, ringAt: ringAt, name: ring.name, fireAt: ringAt.addingTimeInterval(3))
    let snz = BackupPlan.snoozed([s], now: ringAt.addingTimeInterval(20), name: ring.name, until: ringAt.addingTimeInterval(560), delay: 0, makeID: mk)
    let off = BackupPlan.shownOff(snz)
    expect(off.add.isEmpty && off.entries.isEmpty && off.cancel.map(\.id) == [hush], "a Snooze never moves a ring alarm with the setting off; the one up goes")
    let back = BackupPlan.shownOff(BackupPlan.reshown([s], backups: [], now: ringAt.addingTimeInterval(40), name: nil, makeID: mk))
    expect(back.add.isEmpty && back.entries.isEmpty && back.cancel.map(\.id) == [hush], "nor is one put back after a press that didn't land")
    let plan = BackupPlan.shownOff(BackupPlan.reconcile(kept: [], wanted: BackupPlan.shownRings([ring], late: 3), delay: 0, now: ringAt.addingTimeInterval(-600), makeID: mk))
    expect(plan.add.isEmpty && plan.entries.isEmpty && plan.cancel.isEmpty, "nor planned")
    let kept = BackupPlan.Entry(id: hushNext, ringAt: ringAt.addingTimeInterval(70_200), name: ring.name, fireAt: ringAt.addingTimeInterval(70_203))
    let stop = BackupPlan.shownOff(stoppedHere([s, kept], now: ringAt.addingTimeInterval(30), name: ring.name))
    expect(stop.entries.isEmpty && Set(stop.cancel.map(\.id)) == [hush, hushNext] && stop.cancel.count == 2, "a Stop takes every ring alarm away, each once")
    // One loud alarm up per ring (gate 12-13: from 3:30 to 4:00 both were up): the second backup sounding takes the first.
    let mainE = BackupPlan.Entry(id: main, ringAt: ringAt, name: ring.name, fireAt: ringAt.addingTimeInterval(300), again: 60)
    expect(BackupPlan.yielding([e], to: [mainE], now: ringAt.addingTimeInterval(200)).cancel.isEmpty, "3:28: only the +90 s backup sounds, it stays")
    expect(BackupPlan.yielding([e], to: [mainE], now: ringAt.addingTimeInterval(301)).cancel.map(\.id) == [early], "3:30: the second sounds, the first goes")
    let movedMain = BackupPlan.Entry(id: main, ringAt: ringAt, name: ring.name, fireAt: ringAt.addingTimeInterval(900), again: 60)
    expect(BackupPlan.yielding([e], to: [movedMain], now: ringAt.addingTimeInterval(301)).cancel.isEmpty, "a second backup moved on by a snooze takes nothing yet")
}

// 12-18: the 3:25 PM ring sounded 45 min; the phone's two loud alarms were up and "sounding" to 4:10, silent by then.
// The backup rings again as a fresh alarm 15, 25, 35, 45 and 60 min in, each its own lane, one alarm up at a time.
section("the backup rings again while nobody stops it (12-18)")
do {
    let ringAt = at(2026, 12, 19, 7, 25), before = ringAt.addingTimeInterval(-3600)
    let ring = BackupPlan.Ring(at: ringAt, name: "Calendar: CR Shift: Screener", lead: 90, leadAgain: 60)
    var n = 0
    let mk = { () -> UUID in n += 1; return UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }
    expect(BackupPlan.againLeads == [900, 1500, 2100, 2700, 3600], "15, 25, 35, 45 and 60 min in")
    var lanes: [[BackupPlan.Entry]] = []
    for i in BackupPlan.againLeads.indices {
        let r = BackupPlan.reconcile(kept: [], wanted: BackupPlan.againRings([ring], slot: i, now: before), delay: 0, now: before, makeID: mk)
        expect(r.add.count == 1 && r.add[0].fireAt == ringAt.addingTimeInterval(BackupPlan.againLeads[i]), "slot \(i) rings at +\(Int(BackupPlan.againLeads[i] / 60)) min")
        expect(r.add[0].again == BackupPlan.againLeads[i], "and the same lead after a snooze's end")
        expect(BackupPlan.reconcile(kept: r.entries, wanted: BackupPlan.againRings([ring], slot: i, now: before), delay: 0, now: before, makeID: mk).add.isEmpty, "slot \(i) planned twice adds nothing")
        lanes.append(r.entries)
    }
    expect(BackupPlan.againRings([ring], slot: 0, now: ringAt.addingTimeInterval(-40 * 3600)).isEmpty, "a ring more than 36 h off gets none yet")
    expect(BackupPlan.againRings([ring], slot: 9, now: before).isEmpty, "no such slot, no ring")
    // a ring under way keeps them as it sounds (never cancelled as old by a wake of the app)
    let at20 = ringAt.addingTimeInterval(20 * 60)
    let kept0 = BackupPlan.reconcile(kept: lanes[0], wanted: BackupPlan.againRings([ring], slot: 0, now: at20), delay: 0, now: at20, makeID: mk)
    expect(kept0.cancel.isEmpty && kept0.add.isEmpty, "the +15 min one sounding at +20 is left to sound")
    // one up at a time: the +25 one sounding takes the +15 one; nothing goes before it sounds
    expect(BackupPlan.yielding(lanes[0], to: lanes[1], now: ringAt.addingTimeInterval(24 * 60)).cancel.isEmpty, "+24: the +15 one stays")
    expect(BackupPlan.yielding(lanes[0], to: lanes[1], now: ringAt.addingTimeInterval(25 * 60 + 1)).cancel.map(\.id) == lanes[0].map(\.id), "+25: it goes as the next rings")
    let mainE = BackupPlan.Entry(id: mk(), ringAt: ringAt, name: ring.name, fireAt: ringAt.addingTimeInterval(300), again: 60)
    expect(BackupPlan.yielding([mainE], to: lanes.flatMap { $0 }, now: ringAt.addingTimeInterval(15 * 60 + 1)).cancel.map(\.id) == [mainE.id], "+15: the +5 min backup gives way")
    // a Stop (here, on the Chumby, or the Mac's word) takes every lane's alarm for the ring; a Snooze moves each
    for (i, l) in lanes.enumerated() {
        let stop = stoppedHere(l, now: ringAt.addingTimeInterval(200), name: ring.name)
        expect(stop.entries.isEmpty && stop.cancel.count == 1, "a Stop at +3 min takes slot \(i)")
        let chumbyStop = stoppedOnIt(l, now: ringAt.addingTimeInterval(200), at: ringAt.addingTimeInterval(2))
        expect(chumbyStop.cancel.count == 1, "so does a Stop on the Chumby (slot \(i))")
        let until = ringAt.addingTimeInterval(200 + 540)
        let snz = BackupPlan.snoozed(l, now: ringAt.addingTimeInterval(200), name: ring.name, until: until, delay: 0, makeID: mk)
        expect(snz.add.first?.fireAt == until.addingTimeInterval(BackupPlan.againLeads[i]), "a Snooze moves slot \(i) to the snooze's end + its lead")
    }
    // the Mac is told each one (again rows, never counted as the ring's own alarm)
    let ids = lanes.flatMap { $0 }.map(\.id)
    let rep = BackupPlan.report(primary: [mainE], early: [], again: lanes.flatMap { $0 }, live: ids + [mainE.id], auth: "authorized", failures: [], now: before)
    let rows = rep["armed"] as? [[String: Any]] ?? []
    expect(rows.count == 6 && rows.filter { $0["again"] as? Bool == true }.count == 5 && !rows.contains { $0["show"] != nil }, "six rows, five of them again")
    expect((rep["summary"] as? String) == "backup armed for " + ringAt.addingTimeInterval(300).formatted(date: .omitted, time: .shortened), "the summary still names the first backup")
    // and the extension's Stop (stable ids from the ring's minute) reaches every lane's alarm
    var used = Set<UUID>(), all: [UUID] = []
    for l in [[mainE]] + lanes {
        let r = BackupPlan.rekeyed(BackupPlan.Result(entries: l, cancel: [], add: l), inUse: used)
        used.formUnion(r.add.map(\.id)); all += r.add.map(\.id)
    }
    expect(Set(all).count == 6 && Set(all).isSubset(of: Set(BackupPlan.stopCandidates(at: ringAt))), "all six have ids the notification extension cancels")
}

// 12-22 gates A and B on chumby-hotfix-1222: the ring-again alarms (Richard 12-21 03:27Z: "Turn repeats on") ring until
// the ring is stopped, never after (the lead's reading of "only while the Chumby is still ringing"); any Stop ends them, a Snooze always leaves an alarm 90 s after
// its end, a phone-only Snooze moves the whole ring, and a ring dropped from the Chumby's list takes its alarms with it.
section("ring-again until a Stop; Snoozes and drops (12-22)")
do {
    let ringAt = at(2026, 12, 22, 15, 25), before = ringAt.addingTimeInterval(-3600)
    let ring = BackupPlan.Ring(at: ringAt, name: "Calendar: CR Shift: Screener", lead: 240, leadAgain: 60)
    var n = 0
    let mk = { () -> UUID in n += 1; return UUID(uuidString: String(format: "00000000-0000-0000-0001-%012d", n))! }
    func lanes() -> [[BackupPlan.Entry]] {
        BackupPlan.againLeads.indices.map { BackupPlan.reconcile(kept: [], wanted: BackupPlan.againRings([ring], slot: $0, now: before), delay: 0, now: before, makeID: mk).entries }
    }
    // on by default: nothing stored reads on; only a stored false is off
    expect(BackupPlan.againOn(stored: nil) && BackupPlan.againOn(stored: true) && !BackupPlan.againOn(stored: false), "ring-again is on unless set off")
    // M1: whatever the Chumby answers, a Stop pressed here ends the ring-again alarms; the +90 s/+5 min stay on a doubtful one
    expect(RingOutcome.failed("No answer").stopEnds == (backups: false, ringAgain: true), "a failed Stop keeps the +90 s/+5 min backups and ends ring-again")
    expect(RingOutcome.unconfirmed.stopEnds == (backups: false, ringAgain: true), "so does an unconfirmed one")
    expect(RingOutcome.confirmed(until: nil).stopEnds == (backups: true, ringAgain: true) && RingOutcome.nothingRinging.stopEnds == (backups: true, ringAgain: true), "a confirmed Stop, or nothing ringing, ends them all")
    for mins in [20.0, 40.0] {
        let t = ringAt.addingTimeInterval(mins * 60)
        let gone = lanes().map { stoppedHere($0, now: t, name: ring.name) }
        expect(gone.allSatisfy { $0.cancel.count == 1 && $0.entries.isEmpty }, "a Stop at +\(Int(mins)) min takes every lane, the ones that rang and the ones to come")
    }
    // lead's ruling 12-22: a ring over with no Stop or Snooze (played out, timed out, the Mac's "over") is one he slept
    // through, so the ring-again alarms keep going to +60; only a Stop ends them, and "replaced" (another alarm rang over it)
    let l = lanes(), at20 = ringAt.addingTimeInterval(20 * 60)
    func end(_ kind: String, _ d: Date, until: Date? = nil) -> RingEnd { RingEnd(t: d.timeIntervalSince1970, kind: kind, name: ring.name, until: until?.timeIntervalSince1970) }
    let played = l.map { BackupPlan.againFromEnds($0, ends: [end("played", ringAt.addingTimeInterval(1800))], now: ringAt.addingTimeInterval(1810)) }
    expect(played.allSatisfy { $0.cancel.isEmpty && $0.entries.count == 1 }, "played out at +30 min: every ring-again alarm stays")
    expect((2..<5).allSatisfy { played[$0].entries.first?.fireAt == ringAt.addingTimeInterval(BackupPlan.againLeads[$0]) && played[$0].entries[0].fireAt > ringAt.addingTimeInterval(1810) }, "the +35, +45 and +60 ones still to ring")
    let timedOut = l.map { BackupPlan.againFromEnds($0, ends: [end("stop", ringAt.addingTimeInterval(1800))], now: ringAt.addingTimeInterval(1810)) }
    expect(timedOut.allSatisfy { $0.cancel.isEmpty }, "dismissed by itself at its length (a stop row at +30): they stay")
    let replaced = l.map { BackupPlan.againFromEnds($0, ends: [end("replaced", ringAt.addingTimeInterval(600))], now: ringAt.addingTimeInterval(610)) }
    expect(replaced.allSatisfy { $0.entries.isEmpty && $0.cancel.count == 1 }, "replaced (another alarm rang over it): they go")
    let stop = l.map { BackupPlan.againFromEnds($0, ends: [end("stop", ringAt.addingTimeInterval(600))], now: ringAt.addingTimeInterval(610)) }
    expect(stop.allSatisfy { $0.entries.isEmpty }, "a Stop on the Chumby at +10 min takes all five")
    let until = ringAt.addingTimeInterval(600 + 540)
    let snz = l.map { BackupPlan.againFromEnds($0, ends: [end("snooze", ringAt.addingTimeInterval(600), until: until)], now: ringAt.addingTimeInterval(610), makeID: mk) }
    expect(zip(snz, BackupPlan.againLeads).allSatisfy { $0.0.add.first?.fireAt == until.addingTimeInterval($0.1) && $0.0.entries.count == 1 }, "a snooze on the Chumby moves each to its end + its lead")
    expect(l.map { BackupPlan.againFromEnds($0, ends: [], now: at20) }.allSatisfy { $0.cancel.isEmpty && $0.add.isEmpty }, "no end yet (still ringing): kept")
    expect(BackupPlan.snoozeUntil(l[0][0], ends: [end("snooze", ringAt.addingTimeInterval(600), until: until)]) == until && BackupPlan.snoozeUntil(l[0][0], ends: [end("played", ringAt.addingTimeInterval(1800))]) == nil, "the snooze's end is read from the newest row only when it is a snooze")
    // gate B #1: a Snooze at +16, after the +90 s and +5 min alarms gave way to the +15 one, leaves an alarm at its end + 90 s
    let at16 = ringAt.addingTimeInterval(16 * 60), u16 = at16.addingTimeInterval(540)
    let moved = l.map { BackupPlan.snoozed($0, now: at16, name: ring.name, until: u16, delay: 0, makeID: mk) }
    let ref = moved[0].entries[0]
    let back = BackupPlan.earlyBack([], ring: ref, until: u16, now: at16, makeID: mk)
    expect(back.add.count == 1 && back.add[0].fireAt == u16.addingTimeInterval(90) && back.add[0].ringAt == ringAt && back.add[0].again == 90, "a Snooze at +16 leaves an alarm at its end + 90 s")
    expect(BackupPlan.stopCandidates(at: ringAt).count > 0 && BackupPlan.earlyBack(back.entries, ring: ref, until: u16, now: at16, makeID: mk).add.isEmpty, "only once: the +90 s lane holding one for the ring is left as the Snooze moved it")
    expect(BackupPlan.earlyBack([], ring: ref, until: at16.addingTimeInterval(-120), now: at16, makeID: mk).add.isEmpty, "never one already in the past")
    // gate B #2: a phone-only Snooze on the sounding +15 one moves every other alarm of that ring still to come, by its lead
    let sounding = Set([l[0][0].id]), rings = BackupPlan.soundingRings(l.flatMap { $0 }, sounding: sounding, now: at16)
    expect(rings == [ringAt], "the ring sounding is found from its alarm")
    let here = l.enumerated().map { i, x in BackupPlan.snoozedHereLane(x, sounding: sounding, rings: rings, now: at16, until: u16, delay: 0, makeID: mk) }
    expect(here[0].add.first?.fireAt == u16, "the sounding +15 one rings again at the snooze's end")
    expect((1..<5).allSatisfy { here[$0].add.first?.fireAt == u16.addingTimeInterval(BackupPlan.againLeads[$0]) && here[$0].cancel.count == 1 }, "the +25 to +60 ones move to the snooze's end + their lead")
    let mainE = BackupPlan.Entry(id: mk(), ringAt: ringAt, name: ring.name, fireAt: ringAt.addingTimeInterval(20 * 60), again: 60)
    let hm = BackupPlan.snoozedHereLane([mainE], sounding: sounding, rings: rings, now: at16, until: u16, delay: 3)
    expect(hm.add.first?.fireAt == u16.addingTimeInterval(60 + 180), "a main backup still to come moves by its beep and delay")
    let other = BackupPlan.Entry(id: mk(), ringAt: ringAt.addingTimeInterval(86400), name: ring.name, fireAt: ringAt.addingTimeInterval(86400 + 900))
    expect(BackupPlan.snoozedHereLane([other], sounding: sounding, rings: rings, now: at16, until: u16, delay: 0).add.isEmpty, "another ring's alarms stay")
    // gate B #5: a ring skipped or switched off on the Chumby (the Mac's ringPlan drop) leaves the rings, and its alarms go
    let tomorrow = BackupPlan.Ring(at: ringAt.addingTimeInterval(86400), name: ring.name, lead: 240, leadAgain: 60)
    let wanted = BackupPlan.dropping([ring, tomorrow], drop: [ringAt.timeIntervalSince1970])
    expect(wanted == [tomorrow], "the dropped ring leaves the rings to back up, the next one stays")
    let cleared = l.enumerated().map { i, x in BackupPlan.reconcile(kept: x, wanted: BackupPlan.againRings(wanted, slot: i, now: before), delay: 0, now: before, makeID: mk) }
    expect(cleared.allSatisfy { r in r.cancel.count == 1 && r.cancel[0].ringAt == ringAt && !r.entries.contains { $0.ringAt == ringAt } }, "and every ring-again alarm for it is cancelled")
    // a ring deleted from the list (no longer read) clears its ring-again alarms the same way
    expect(l.enumerated().allSatisfy { i, x in BackupPlan.reconcile(kept: x, wanted: [], delay: 0, now: before, makeID: mk).cancel.count == 1 }, "a deleted ring's ring-again alarms go at the next reading")
    // gate B round 3 (H1): 11:25 slept through, omg at 12:00 stopped: nothing left armed for either, by every route
    let r1 = BackupPlan.Ring(at: at(2026, 12, 23, 11, 25), name: "Calendar: CR Shift: Backup Expediter", lead: 240, leadAgain: 60)
    let r2 = BackupPlan.Ring(at: at(2026, 12, 23, 12, 0), name: "omg", lead: 240, leadAgain: 60)
    let eve = r1.at.addingTimeInterval(-3600), t2 = r2.at.addingTimeInterval(120)
    let two = BackupPlan.againLeads.indices.map { BackupPlan.reconcile(kept: [], wanted: BackupPlan.againRings([r1, r2], slot: $0, now: eve), delay: 0, now: eve, makeID: mk).entries }
    expect(two.allSatisfy { $0.count == 2 }, "both rings have their five")
    expect(BackupPlan.stopped(two, now: t2, name: "omg").allSatisfy { $0.entries.isEmpty && $0.cancel.count == 2 }, "omg stopped on the phone: both rings' repeats go")
    expect(BackupPlan.stoppedThere(two, now: t2, at: r2.at).allSatisfy { $0.entries.isEmpty }, "omg stopped on the Chumby (the Mac's push): both go")
    func row(_ kind: String, _ n: String, _ d: Date) -> RingEnd { RingEnd(t: d.timeIntervalSince1970, kind: kind, name: n, until: nil) }
    expect(two.map { BackupPlan.againFromEnds($0, ends: [row("stop", "omg", t2), row("played", r1.name, r1.at.addingTimeInterval(1800))], now: t2.addingTimeInterval(30)) }.allSatisfy { $0.entries.isEmpty }, "the same from a read of the Chumby")
    let held = two.flatMap { $0 }.enumerated().map { i, e in (id: BackupPlan.stableID(ringAt: e.ringAt, gen: i % 5, shown: false), fire: Optional(e.fireAt)) }
    expect(BackupPlan.stopAgainMatches(held, at: r2.at).count == 10, "and from the notification extension")
    // the first stopped on time leaves the second whole, and a push landing late never touches a newer ring
    let t1 = r1.at.addingTimeInterval(60)
    expect(BackupPlan.stopped(two, now: t1, name: r1.name).allSatisfy { $0.entries.map(\.name) == ["omg"] }, "11:25 stopped: omg keeps its five")
    expect(BackupPlan.stoppedThere(two, now: t2, at: r1.at).allSatisfy { $0.entries.map(\.name) == ["omg"] }, "11:25's Stop landing at 12:02: omg keeps its five")
    expect(BackupPlan.stopAgainMatches(held, at: r1.at).count == 5, "the extension too")
    expect(two.map { BackupPlan.againFromEnds($0, ends: [row("stop", r1.name, t1)], now: t2) }.allSatisfy { $0.entries.map(\.name) == ["omg"] }, "and a read")
    expect(two.map { BackupPlan.againFromEnds($0, ends: [row("stop", "omg", t2), row("played", "omg", t2.addingTimeInterval(-60))], now: t2.addingTimeInterval(30)) }.allSatisfy { $0.entries.count == 2 }, "omg played out, then dismissed: nobody is up, both keep going")
    // a ring he snoozed keeps its moved alarms when another is stopped
    let sn = two.map { BackupPlan.snoozed($0, now: t1, name: r1.name, until: r1.at.addingTimeInterval(2400.5), delay: 0, makeID: mk).entries }
    expect(BackupPlan.stopped(sn, now: t2, name: "omg").allSatisfy { $0.entries.map(\.name) == [r1.name] }, "11:25 snoozed, omg stopped: the snooze's alarms stay")
    // gate B L1: 11:25 snoozed to 11:35, that ring slept through too, omg stopped at 12:02: he is up, so the moved ones go by every route
    let past = two.map { BackupPlan.snoozed($0, now: t1, name: r1.name, until: r1.at.addingTimeInterval(600.5), delay: 0, makeID: mk).entries }
    expect(BackupPlan.stopped(past, now: t2, name: "omg").allSatisfy { $0.entries.isEmpty }, "a snooze long over, omg stopped on the phone: nothing left")
    expect(BackupPlan.stoppedThere(past, now: t2, at: r2.at).allSatisfy { $0.entries.isEmpty }, "stopped on the Chumby: nothing left")
    expect(past.map { BackupPlan.againFromEnds($0, ends: [row("stop", "omg", t2)], now: t2.addingTimeInterval(30)) }.allSatisfy { r in !r.entries.contains { $0.name == r1.name } }, "and from a read")
    // H2: a ring the Chumby rang 5 (or 20) min late, stopped there
    let one = two.map { $0.filter { $0.name == r1.name } }, l5 = r1.at.addingTimeInterval(300), l20 = r1.at.addingTimeInterval(1200)
    expect(BackupPlan.stoppedThere(one, now: l5.addingTimeInterval(60), at: l5).allSatisfy { $0.entries.isEmpty }, "rang 5 min late, stopped on the Chumby: its repeats go")
    let mainLate = BackupPlan.Entry(id: mk(), ringAt: r1.at, name: r1.name, fireAt: r1.at.addingTimeInterval(300), again: 60)
    expect(stoppedOnIt([mainLate], now: l5.addingTimeInterval(60), at: l5, name: r1.name).entries.isEmpty, "and its sounding backup")
    expect(stoppedOnIt([mainLate], now: l5.addingTimeInterval(60), at: l5, name: "omg").entries.isEmpty, "a later alarm stopped there takes it too: he is up (12-29)")
    expect(one.map { BackupPlan.againFromEnds($0, ends: [row("stop", r1.name, l20.addingTimeInterval(900))], now: l20.addingTimeInterval(910)) }.allSatisfy { $0.entries.isEmpty }, "rang 20 min late, stopped 15 min in, by a read: they go")
    // S3: each again row carries again and the ring's own epoch seconds, as the main row does
    let main5 = BackupPlan.Entry(id: mk(), ringAt: ringAt, name: ring.name, fireAt: ringAt.addingTimeInterval(300), again: 60)
    let rows = BackupPlan.report(primary: [main5], early: [], again: l.flatMap { $0 }, live: nil, auth: "authorized", failures: [], now: before)["armed"] as? [[String: Any]] ?? []
    let mainRing = rows.first { $0["again"] == nil }?["ring"] as? Int
    expect(rows.filter { $0["again"] as? Bool == true }.count == 5 && rows.allSatisfy { $0["ring"] as? Int == mainRing } && mainRing == Int(ringAt.timeIntervalSince1970), "again rows say again and the main row's ring seconds")
}

// 12-13: the week's calendar wake-ups on his real list (three of his own), the Sat 12-19 10 AM overtime among them.
section("a week of calendar wake-ups on the Chumby (12-13)")
do {
    let t0 = at(2026, 12, 13, 18, 30)
    var r = WakeRules(); r.enabled = true; r.daysAhead = 3
    let days: [(Int, Int, Int, String)] = [(14, 18, 0, "CR Shift: Screener"), (15, 18, 0, "CR Shift: Screener"), (16, 18, 0, "CR Shift: Screener"),
                                            (19, 10, 0, "CR Shift: Screener (OT)"), (20, 18, 0, "CR Shift: Screener"), (22, 18, 0, "CR Shift: Screener")]
    let evs = days.enumerated().map { i, d in event("w\(i)", d.3, at(2026, 12, d.0, d.1, d.2)) }
    let plan = WakePlanner.plan(evs, rules: r, now: t0, calendar: ny)
    expect(plan.count == 5 && plan.contains { $0.title == "CR Shift: Screener (OT)" && $0.wake == at(2026, 12, 19, 7, 20) }, "Saturday's overtime wake (7:20 AM) is planned on Sunday, with the other four of the week")
    expect(!plan.contains { $0.start == at(2026, 12, 22, 18) }, "the 12-22 shift, past the week, waits for a later plan")
    let own = [alarm("hell nah", "weekday", "885", on: false), alarm("omg", "daily", "660"), alarm("", "daily", "420", on: false)]
    var st = state(own, clock: t0)
    var tpl = Alarm(); tpl.type = "audio"; tpl.arg = "pandora"; tpl.param = "1##Station"; tpl.param_description = "Station"; tpl.snooze = "9"
    let permit = st.applyCalendar(plan, settings: tpl, keep: CalendarKeep(plan: plan, events: evs))
    expect(st.alarms.filter(\.isCalendar).count == 5 && st.alarms.count == 8, "all five go to the Chumby beside his three")
    expect(!refused { _ = try AlarmWriter.check(saved: own, sending: st.alarms, permit: permit, clock: t0) }, "and pass the safety net")
    let sent = ChumbyAPI.form(st.alarmForm())
    _ = st.applyCalendar(plan, settings: tpl, keep: CalendarKeep(plan: plan, events: evs))
    expect(ChumbyAPI.form(st.alarmForm()) == sent, "the same week again changes nothing")
    // A crowded Chumby: twelve of his own leave room for two wake-ups (two slots stay free), never past 16.
    let crowd = (0..<12).map { alarm("mine \($0)", "daily", String(300 + $0)) }
    var full = state(crowd, clock: t0)
    _ = full.applyCalendar(plan, settings: tpl, keep: CalendarKeep(plan: plan, events: evs))
    let cal = full.alarms.filter(\.isCalendar)
    expect(cal.count == 2 && full.alarms.count == 14 && cal.map(\.time).sorted() == plan.prefix(2).map { WakePlanner.minutes($0.wake) }.sorted(), "twelve of his own: the two soonest wake-ups, 14 in all")
    let crowdSent = ChumbyAPI.form(full.alarmForm())
    _ = full.applyCalendar(plan, settings: tpl, keep: CalendarKeep(plan: plan, events: evs))
    expect(ChumbyAPI.form(full.alarmForm()) == crowdSent, "and asked again it saves nothing (no save every pass for the ones that don't fit)")
}

// 12-14: a nap made, then switched off in the list. The switch was a constant "on": it snapped back and sat there
// through the Chumby's save (his 3:24 PM nap, 15:03:52 to 15:04:02), so it looked stuck.
section("the nap's switch goes off at the first flick (12-14)")
do {
    var sw = NapSwitch()
    expect(sw.shown(napSet: true), "a nap set shows its switch on")
    expect(sw.flick(false), "the first flick off sends the cancel")
    expect(!sw.shown(napSet: true), "and the switch shows off at once, while the Chumby still holds the nap")
    expect(!sw.flick(false) && !sw.flick(true), "a second flick while the Chumby works sends nothing more")
    sw.answered()
    expect(!sw.shown(napSet: false), "the Chumby took it: the switch stays off (no flash of on as the row leaves)")
    var refused = NapSwitch()
    _ = refused.flick(false); refused.answered()
    expect(refused.shown(napSet: true), "the Chumby turned it down: the switch shows the nap on again")
    expect(refused.flick(false), "and the next flick sends the cancel again")
    var on = NapSwitch()
    expect(!on.flick(true) && !on.cancelling, "a flick to on (no change) sends nothing")
    // What the cancel does to the list: the Nap alarm to come goes, his own one-off and the nap that already rang stay.
    let now = Int(Date().timeIntervalSince1970 / 60)
    var st = ChumbyState()
    st.alarms = [alarm("Nap", "once", String(now + 21)), alarm("Nap", "once", String(now - 30)), alarm("dentist", "once", String(now + 600))]
    AlarmChange.cancelNap.apply(&st)
    expect(st.alarms.filter { !$0.isPlaceholder }.map(\.name) == ["Nap", "dentist"] && st.alarms.contains { $0.time == String(now - 30) }, "cancelling takes only the nap to come")
}

section("the Mac told what the week leaves alone (12-16)")
do {
    // Sat 12-19: overtime 10 AM to 6 PM, then the 6 PM shift. One wake that day, for the overtime; the 6 PM shift is left
    // alone on purpose, and the Mac must hear so (it woke the phone every 3 h for it from 12-15).
    let t0 = at(2026, 12, 16, 20, 30)
    var r = WakeRules(); r.enabled = true
    let evs = [event("a", "CR Shift: Screener / Overnight Expediter", at(2026, 12, 17, 18)), event("b", "CR Shift: Screener", at(2026, 12, 18, 18)),
               event("c", "CR Shift: Screener (OT)", at(2026, 12, 19, 10)), event("d", "CR Shift: Screener", at(2026, 12, 19, 18)),
               event("e", "Dentist", at(2026, 12, 21, 9), hours: 1), event("f", "CR Shift: Screener", at(2026, 12, 21, 18)),
               event("g", "Lunch", at(2026, 12, 20, 12), hours: 1, cal: "Birthdays", allDay: true)]
    let plan = WakePlanner.plan(evs, rules: r, now: t0, calendar: ny)
    expect(plan.count == 4 && plan.filter { $0.start == at(2026, 12, 19, 10) || $0.start == at(2026, 12, 21, 9) }.count == 2, "a wake for each day's first: Thu, Fri, Sat's overtime, Mon's dentist")
    var woken = Set(plan.map(\.key))
    var off = WakePlanner.leftAlone(evs, rules: r, woken: woken, now: t0)
    let s = { (d: Date) in Int(d.timeIntervalSince1970) }
    expect(off == [s(at(2026, 12, 19, 18)), s(at(2026, 12, 21, 18))], "left alone: Sat's 6 PM after the overtime, Mon's 6 PM after the dentist (all-day events never count)")
    // He switches Friday off in the app: Friday is left alone too.
    woken.remove(plan[1].key)
    off = WakePlanner.leftAlone(evs, rules: r, woken: woken, now: t0)
    expect(off.contains(s(at(2026, 12, 18, 18))) && off.count == 3, "a day switched off is left alone on purpose")
    // Nothing past the week, nothing already begun.
    expect(WakePlanner.leftAlone(evs + [event("z", "CR Shift: Screener", at(2026, 12, 25, 18))], rules: r, woken: woken, now: t0).count == 3, "past the week: not told")
}

section("Woke up to: a song's cover is that song's, from Pandora's album (12-17)")
do {
    func hit(_ t: String?, _ a: String, _ c: String, art: String = "https://x/100x100bb.jpg") -> CoverMatch.Hit {
        CoverMatch.Hit(trackName: t, artistName: a, collectionName: c, artworkUrl100: art, trackViewUrl: t.map { "https://music/" + $0 }, collectionViewUrl: "https://music/album/" + c, trackTimeMillis: 200_000)
    }
    func song(_ t: String, _ a: String, _ al: String) -> Song { Song(t: 0, title: t, artist: a, album: al) }
    // What iTunes answered first for each of the 12-17 ring's songs (the old rule took it whatever it was).
    var s = song("I Feel (Album Version)", "The Sundays", "Blind")
    expect(CoverMatch.best(s, [hit("Sundays", "Aminé", "Good For You")]) == nil, "Aminé's \"Sundays\" is not The Sundays' \"I Feel\"")
    expect(CoverMatch.best(s, [hit("Sundays", "Aminé", "Good For You"), hit("I Feel", "The Sundays", "Blind")])?.fit == .song, "the song on Pandora's album, past a wrong first answer")
    s = song("ARE WE STILL FRIENDS?", "Tyler, The Creator", "IGOR")
    let tyler = [hit("Sugar On My Tongue", "Tyler, The Creator", "DON'T TAP THE GLASS"), hit("IGOR'S THEME", "Tyler, The Creator", "IGOR"),
                 hit("ARE WE STILL FRIENDS?", "Twinkle Twinkle Little Rock Star", "Lullaby Versions of Tyler, The Creator")]
    let t = CoverMatch.best(s, tyler)
    expect(t?.fit == .album && t?.hit.collectionName == "IGOR", "IGOR's cover from another of its songs; never the lullaby cover, never another album")
    expect(t?.length == nil && t?.link?.absoluteString == "https://music/album/IGOR", "an album's cover: the album's link, no length")
    s = song("From The Start", "Laufey", "Bewitched: The Goddess Edition")
    let laufey = [hit("From The Start", "Laufey", "From The Start - Single"), hit("From The Start (Sped Up)", "Laufey", "From The Start (Sped Up) - Single"),
                  hit("From The Start (Instrumental)", "Laufey", "Bewitched: The Goddess Edition (Instrumentals)"), hit("From The Start", "Laufey", "Bewitched: The Goddess Edition")]
    let l = CoverMatch.best(s, laufey)
    expect(l?.fit == .song && l?.hit.collectionName == "Bewitched: The Goddess Edition", "Bewitched, not the single, the sped-up single or the instrumentals")
    expect(CoverMatch.best(s, Array(laufey.prefix(3)))?.hit.collectionName == "From The Start - Single", "with Pandora's album not answered: the same song on another release")
    s = song("Step On Me (Sped Up Version)", "The Cardigans, Speed Radio & Kuya Magik", "Step On Me (Sped Up Version)")
    expect(CoverMatch.best(s, [hit("Step on Me", "The Cardigans", "First Band on the Moon (2019 Remaster)")]) == nil, "the sped-up version is never the original's cover")
    s = song("Hatachi No Koi", "L.A.M.P", "Lamp Genso")
    expect(CoverMatch.best(s, [hit("Hatachi No Koi", "Lamp", "Lamp Genso")])?.fit == .song, "L.A.M.P is Lamp")
    s = song("Location", "Khalid", "American Teen")
    expect(CoverMatch.best(s, [hit("Location", "Khalid", "American Teen")])?.art?.absoluteString == "https://x/600x600bb.jpg", "fetched at 600 px")
    expect(CoverMatch.best(s, [hit("Location", "Khalid", "American Teen", art: "")].map { var h = $0; h.artworkUrl100 = nil; return h }) == nil, "no artwork, no choice")
    s = song("Friday I'm In Love (2022 Remaster)", "The Cure", "Wish (30th Anniversary Remaster)")
    expect(CoverMatch.best(s, [hit("Friday I'm In Love (2022 Remaster)", "The Cure", "Wish (30th Anniversary Deluxe Edition)")])?.fit == .song, "release notes in brackets don't stop a match")
    s = song("More (Album Version)", "The Sundays", "Blind")
    expect(CoverMatch.best(s, [hit("More Than Words", "Extreme", "Pornograffitti"), hit("More", "Usher", "Raymond v Raymond")]) == nil, "a title alone is not enough")
    expect(CoverMatch.searches(song("I Feel (Album Version)", "The Sundays", "Blind")).map(\.term) == ["The Sundays I Feel", "The Sundays Blind", "I Feel Blind"], "the searches, release notes left off")
    // Titles as shown.
    expect(CoverMatch.shown("I Feel (Album Version)") == "I Feel", "(Album Version) is not shown")
    expect(CoverMatch.shown("Friday I'm In Love (2022 Remaster)") == "Friday I'm In Love", "(2022 Remaster) is not shown")
    expect(CoverMatch.shown("Everybody Wants To Rule The World (Single Version)") == "Everybody Wants To Rule The World", "(Single Version) is not shown")
    expect(CoverMatch.shown("Pictures of You - Remastered 2010") == "Pictures of You", "a dash's remaster note is not shown")
    expect(CoverMatch.shown("Step On Me (Sped Up Version)") == "Step On Me (Sped Up Version)", "the sped-up version says so")
    expect(CoverMatch.shown("Duvet (Acoustic)") == "Duvet (Acoustic)" && CoverMatch.shown("Got You (Where I Want You)") == "Got You (Where I Want You)", "a version or a real bracket stays")
}

// MARK: A skip or undo from the widget that failed: what the notice may claim (12-23)
section("a failed skip from the widget says only what is known (12-23)")
do {
    let down = URLError(.timedOut)
    // Nothing had been sent: nothing changed, and that is said flatly.
    var w = SkipNotice.words(skip: true, sent: false, error: down)
    expect(w.title == "Not skipped" && w.body == "The Chumby isn’t answering.", "skip, never sent: not skipped, and why")
    w = SkipNotice.words(skip: false, sent: false, error: ChumbyError.deviceDown)
    expect(w.title == "Skip not undone" && w.body == "The Chumby isn’t answering.", "undo, never sent: the skip stands, and why")
    w = SkipNotice.words(skip: true, sent: false, error: ChumbyError.busy)
    expect(w.title == "Not skipped" && w.body == "The Chumby is busy. Try again in a moment.", "skip, never sent, the Chumby busy")
    // Sent, and the Chumby never said it took it: neither state is claimed.
    w = SkipNotice.words(skip: true, sent: true, error: ChumbyError.refused(SkipNotice.skipDoubt))
    expect(w.title == "Skip not confirmed" && w.body == "The Chumby didn’t confirm the skip. Check the alarm before you sleep.", "skip sent, not confirmed")
    w = SkipNotice.words(skip: false, sent: true, error: ChumbyError.refused(SkipNotice.undoDoubt))
    expect(w.title == "Undo not confirmed" && w.body == "The Chumby didn’t confirm the undo. Check the alarm before you sleep.", "undo sent, not confirmed")
    // Sent, and the connection dropped before the answer: it may have landed, so the same doubt, never "Not skipped".
    w = SkipNotice.words(skip: true, sent: true, error: down)
    expect(w.title == "Skip not confirmed" && w.body == SkipNotice.skipDoubt, "skip sent, the answer lost: doubt, not a claim")
    w = SkipNotice.words(skip: false, sent: true, error: ChumbyError.message("No answer from the Chumby."))
    expect(w.title == "Undo not confirmed" && w.body == SkipNotice.undoDoubt, "undo sent, no answer: doubt, not a claim")
    // An undo with a just-this-once behind it, the skip not confirmed off: the Chumby's own words, both may ring.
    let both = "The skip wasn’t confirmed off, so the just-this-once ring was kept. Both may ring."
    w = SkipNotice.words(skip: false, sent: true, error: ChumbyError.refused(both))
    expect(w.title == "Undo not confirmed" && w.body == both, "undo over a just-this-once: its own words")
    // No title ever claims the opposite of what was pressed once the request has gone.
    for skip in [true, false] {
        let errs: [Error] = [down, ChumbyError.deviceDown, ChumbyError.busy, ChumbyError.message("x"), ChumbyError.refused("y")]
        expect(errs.allSatisfy { SkipNotice.words(skip: skip, sent: true, error: $0).title == (skip ? "Skip not confirmed" : "Undo not confirmed") }, "sent: always the doubt (skip \(skip))")
    }
}

// MARK: A repeating alarm quiet on a calendar day says so on its row (12-23)
section("quiet today, and why (12-23)")
do {
    let daily = alarm("omg", "daily", "660")                                   // 11:00; now is 09:00 on 11-11
    let shift = once("Calendar: Shift", at(2026, 11, 11, 14, 40))
    var s = state([daily, shift])
    var q = s.quietToday(daily, now: now)
    expect(q == ChumbyState.QuietToday(name: "Shift", at: at(2026, 11, 11, 14, 40), rang: false), "a calendar day: the daily alarm is quiet, and the calendar's alarm is named")
    expect(q?.words(now: now).hasPrefix("Skipped today: “Shift” wakes you at ") == true, "before it: when the calendar wakes him")
    // The same day after both times: the calendar's alarm rang (the Chumby logged it) and is switched off, as a one-time alarm is.
    let later = at(2026, 11, 11, 16)
    var rung = shift; rung.enabled = "0"
    s = state([daily, rung], clock: later)
    s.ends = [RingEnd(t: at(2026, 11, 11, 14, 43).timeIntervalSince1970, kind: "stop", name: "Calendar: Shift")]
    q = s.quietToday(daily, now: later)
    expect(q?.rang == true && q?.words(now: later).hasPrefix("Skipped today: your “Shift” alarm rang at ") == true, "after it rang: said as rung")
    s.ends = []
    q = s.quietToday(daily, now: later)
    expect(q?.rang == false && q?.words(now: later).hasPrefix("Skipped today: “Shift” was set for ") == true, "past with no ring logged: never called rung")
    s.ends = [RingEnd(t: at(2026, 11, 10, 14, 43).timeIntervalSince1970, kind: "stop", name: "Calendar: Shift")]
    expect(s.quietToday(daily, now: later)?.rang == false, "yesterday's ring of the same name is not today's")
    // Only the Chumby's own record of the day is left (the calendar's alarm has gone from the list).
    s = state([daily], clock: later); s.calDays = ["20261111"]
    expect(s.quietToday(daily, now: later) == ChumbyState.QuietToday(), "the day known only from the Chumby's record: quiet, with no name")
    expect(s.quietToday(daily, now: later)?.words(now: later) == "Skipped today: your calendar set today’s alarm", "and said without one")
    // Not quiet: no calendar day, the rule switched off, his own skip, a one-time alarm, an alarm that's off, tomorrow's calendar day.
    expect(state([daily]).quietToday(daily, now: now) == nil, "an ordinary day: nothing said")
    s = state([daily, shift]); s.calOverride = 0
    expect(s.quietToday(daily, now: now) == nil, "the rule switched off: it rings, nothing said")
    s = state([daily]); s.skipped = SkippedAlarm(name: "omg", at: at(2026, 11, 11, 11).timeIntervalSince1970, when: "daily")
    expect(s.quietToday(daily, now: now) == nil, "his own skip is not the calendar's")
    let own = once("Dentist", at(2026, 11, 11, 10))
    expect(state([own, shift]).quietToday(own, now: now) == nil, "a one-time alarm of his own still rings")
    var off = daily; off.enabled = "0"
    expect(state([off, shift]).quietToday(off, now: now) == nil, "an alarm that's off has nothing to skip")
    let tomorrow = once("Calendar: Shift", at(2026, 11, 12, 14, 40))
    expect(state([daily, tomorrow]).quietToday(daily, now: now) == nil, "tomorrow's calendar day says nothing today")
    let weekend = alarm("lie in", "weekend", "600")
    expect(state([weekend, shift]).quietToday(weekend, now: now) == nil, "an alarm that doesn't ring today anyway says nothing")
}

// MARK: The backup birdsong, as the 12-24 device build reports it (and today's Chumby doesn't)
section("the backup birdsong in a=ring (12-23)")
do {
    func read(_ json: String) -> RingBirdsong? { RingBirdsong.playing(in: Data(json.utf8)) }
    expect(read(#"{"ok":true,"ring":""}"#) == nil, "today's Chumby, quiet: no birdsong")
    expect(read(#"{"ok":true,"ring":"r\tomg\tSunny Came Home Radio"}"#) == nil, "today's Chumby, ringing: no birdsong")
    expect(read(#"{"ok":true,"ring":"","backup":{"on":true,"due":1798045200,"since":1798045320}}"#) == RingBirdsong(on: true, due: 1798045200, since: 1798045320), "tomorrow's, the birdsong playing")
    expect(read(#"{"ok":true,"ring":"","press":{"what":"stop","at":1798045259,"state":"waiting"},"backup":{"on":true,"due":1798045200,"since":1798045320}}"#)?.on == true, "with a press record beside it")
    expect(read(#"{"ok":true,"ring":"","backup":{"on":false,"due":1798045200,"since":1798045320}}"#) == nil, "said off: not playing")
    expect(read(#"{"ok":true,"ring":"","backup":{"on":true}}"#) == RingBirdsong(on: true, due: nil, since: nil), "on with no times: still shown")
    expect(read(#"{"ok":true,"ring":"","press":{"what":"stop","at":1798045259,"state":"done","when":1798045261,"why":"stopped"}}"#) == nil, "after its Stop: gone")
    expect(read("<html>502</html>") == nil && read("{}") == nil, "no answer or another shape: nothing claimed")
    expect(RingBirdsong(on: true, due: nil, since: nil).words == "Your alarm didn’t ring properly, so the Chumby is beeping instead.", "its words with no time")
    expect(RingBirdsong(on: true, due: at(2026, 11, 11, 11).timeIntervalSince1970, since: nil).words.hasSuffix(" alarm didn’t ring properly, so the Chumby is beeping instead."), "and with the alarm's time")
    // When the app asks at all: only with an alarm due in the last 20 minutes.
    let daily = alarm("omg", "daily", "660")
    expect(state([daily]).ringDue(within: 1200, now: at(2026, 11, 11, 11, 5)), "five minutes after an alarm's time: asked")
    expect(!state([daily]).ringDue(within: 1200, now: at(2026, 11, 11, 11, 25)), "25 minutes after: not asked")
    expect(!state([daily]).ringDue(within: 1200, now: at(2026, 11, 11, 10, 59)), "before it: not asked")
    var gone = once("Calendar: Shift", at(2026, 11, 11, 14, 40)); gone.enabled = "0"
    expect(state([gone]).ringDue(within: 1200, now: at(2026, 11, 11, 14, 47)), "a one-time alarm switched off at its minute still counts")
    expect(!state([gone]).ringDue(within: 1200, now: at(2026, 11, 11, 15, 30)), "but not long after")
    var off = daily; off.enabled = "0"
    expect(!state([off]).ringDue(within: 1200, now: at(2026, 11, 11, 11, 5)), "a repeating alarm that's off was never due")
    // A Snooze while only the birdsong plays, in the app's words.
    // (12-23: the Chumby's backup is a plain beep now, and its refusal may name it differently: matched by "the backup ")
    expect(AlarmWriter.explain(ChumbyError.message("the backup birdsong is playing: Stop ends it")) == "That’s the backup beep. Stop ends it.", "the backup's refusal of a Snooze, in the 12-24 build's words")
    expect(AlarmWriter.explain(ChumbyError.message("the backup beep is playing: Stop ends it")) == "That’s the backup beep. Stop ends it.", "and in the words of a build that calls it a beep")
    expect(AlarmWriter.explain(ChumbyError.message("the backup alarm is sounding: Stop ends it")) == "That’s the backup beep. Stop ends it.", "or anything else after 'the backup '")
    expect(AlarmWriter.explain(ChumbyError.message("the backups are off")) == "the backups are off", "another message is left as it is")
}

section("an empty line is not quiet; a press the Chumby holds is said and never called done (12-23)")
do {
    // A made-up Chumby on a clock of its own, for the very loop every Stop and Snooze goes through (RingFollow.run): what
    // it answers to the press, and what a=ring says at each second after. Sleeping moves its clock; nothing waits.
    let t0 = 1_798_045_230.0
    final class Bench: @unchecked Sendable {
        var t: Double
        var sends = 0, held = 0, reads = 0
        var answer: (Bench) throws -> RingAnswer = { _ in RingAnswer() }
        var ring: (Double) -> String? = { _ in nil }
        init(_ t: Double) { self.t = t }
    }
    final class Box: @unchecked Sendable { var v: (out: RingOutcome, how: String) = (.unconfirmed, "") }
    func follow(_ b: Bench, stop: Bool = true) -> (out: RingOutcome, how: String, took: Double) {
        let s = DispatchSemaphore(value: 0), box = Box(), from = b.t
        Task.detached {
            box.v = await RingFollow.run(stop: stop, command: stop ? "ringoff" : "ringsnooze",
                send: { _ in b.sends += 1; return try b.answer(b) },
                read: { b.reads += 1; guard let j = b.ring(b.t - from) else { throw ChumbyError.message("No answer") }; return (Data(j.utf8), 0) },
                held: { b.held += 1 },
                clock: { Date(timeIntervalSince1970: b.t) },
                sleep: { b.t += $0 })
            s.signal()
        }
        s.wait()
        return (box.v.out, box.v.how, b.t - from)
    }
    let ringing = "r\tomg\tSunny Came Home Radio"
    let song: [String: Any] = ["on": true, "due": t0 - 630, "since": t0 - 30]
    func press(_ state: String, what: String = "stop", at: Double = t0 - 1, when: Double? = nil) -> [String: Any] {
        var p: [String: Any] = ["what": what, "at": at, "state": state]
        if let when { p["when"] = when; p["why"] = "said for the log" }
        return p
    }
    // a=ring, as the Chumby writes it
    func says(_ line: String, press: [String: Any]? = nil, song: [String: Any]? = nil) -> String {
        var d: [String: Any] = ["ok": true, "ring": line]
        if let press { d["press"] = press }
        if let song { d["backup"] = song }
        return String(data: try! JSONSerialization.data(withJSONObject: d), encoding: .utf8)!
    }
    // the answer to a press, read the way the app reads it (from the JSON's dictionary)
    func answered(done: Bool, how: String, line: String, press p: [String: Any]? = nil, song: [String: Any]? = nil, t: Double = t0) -> RingAnswer {
        var now: [String: Any] = ["t": t]
        if let p { now["press"] = p }
        if let song { now["backup"] = song }
        let d = try! JSONSerialization.data(withJSONObject: ["ok": true, "done": done, "how": how, "ring": line, "now": now])
        return RingAnswer(try! JSONSerialization.jsonObject(with: d) as! [String: Any])
    }

    // 1. A third cut, with the birdsong. Panel restarts cut the ring three times; the Chumby plays birdsong and its line is "".
    // The plain case: Stop on the birdsong, and the Chumby says it stopped it.
    var b = Bench(t0)
    b.answer = { _ in answered(done: true, how: "backup stopped", line: "", press: press("done", when: t0)) }
    var r = follow(b)
    expect(r.out == .confirmed(until: nil) && r.how == "backup stopped" && b.sends == 1 && b.reads == 0, "Stop on the birdsong, stopped: confirmed at once, by the Chumby's word")
    // Its answer still shows the birdsong (its loop looks every 4 s): read on, and confirmed when a=ring shows neither.
    b = Bench(t0)
    b.answer = { _ in answered(done: true, how: "backup stopped", line: "", song: song) }
    b.ring = { $0 < 4 ? says("", song: song) : says("") }
    r = follow(b)
    expect(r.out == .confirmed(until: nil) && r.how == "backup stopped, then its line" && r.took >= 4 && r.took <= 6 && b.sends == 1, "an answer that still shows the birdsong is not yet 'stopped': confirmed when the Chumby shows it gone")
    // The fault of 12-23: done true, an empty line, and the birdsong playing on. Never "stopped", never "nothing ringing".
    for how in ["hook", "nothing ringing"] {
        b = Bench(t0)
        b.answer = { _ in answered(done: true, how: how, line: "", song: song) }
        b.ring = { _ in says("", song: song) }
        r = follow(b)
        expect(r.out == .unconfirmed && b.sends == 1, "'\(how)' with an empty line while the birdsong plays: not confirmed")
        expect(!r.out.stopEnds.backups && !r.out.cardAfterStop.over, "so the phone's backups stay and the card stays, with its keys")
        expect(RingAnswer(done: true, how: how, ring: "").read(stop: true) != .wait, "(the same answer from a Chumby with no birdsong is taken at its word, as before)")
    }
    // Stop pressed while the third restart was under way: held; then the panel is not asked again and the birdsong begins.
    // The Chumby says the press found nothing to apply to. The room rings: he is told to press again, never that it stopped.
    b = Bench(t0)
    b.answer = { _ in answered(done: false, how: "queued", line: ringing, press: press("waiting")) }
    b.ring = { s in s < 3 ? says(ringing, press: press("waiting")) : s < 6 ? says("", press: press("waiting"), song: song) : says("", press: press("nothing", when: t0 + 6), song: song) }
    r = follow(b)
    expect(r.out == .failed(RingFollow.again) && r.how == "queued, then press: nothing, ringing now" && b.sends == 1 && b.held == 1, "a held Stop the birdsong overtook: 'press again', one send")
    // The same, the Chumby's word on the press coming later than the phone waits: the empty line beside the birdsong is
    // still not "stopped".
    b = Bench(t0)
    b.answer = { _ in answered(done: false, how: "queued", line: ringing, press: press("waiting")) }
    b.ring = { s in s < 3 ? says(ringing, press: press("waiting")) : says("", press: press("waiting"), song: song) }
    r = follow(b)
    expect(r.out == .unconfirmed && r.how == "queued, still waiting" && b.sends == 1, "held through the cut, the birdsong playing: not confirmed")
    expect(!r.out.stopEnds.backups && r.out.stopEnds.ringAgain, "the backups stay")
    // (pressed again, it is the first case: "backup stopped")
    // Readings through a birdsong say nothing either way, for a Stop and for a Snooze.
    expect(RingFollow.step(stop: true, now: RingNow(ring: "", backup: RingBirdsong(on: true, due: nil, since: nil)), sentT: t0) == .unsettled, "an empty line beside a birdsong settles nothing")
    expect(RingFollow.step(stop: false, now: RingNow(ring: "", backup: RingBirdsong(on: true, due: nil, since: nil)), sentT: t0) == .unsettled, "for a Snooze too")
    expect(RingFollow.step(stop: true, now: RingNow(ring: ""), sentT: t0) == .done(.confirmed(until: nil), "its line"), "an empty line alone is the Stop confirmed")
    // A Snooze under the birdsong is refused by the Chumby, in the app's words.
    b = Bench(t0)
    b.answer = { _ in throw ChumbyError.message("the backup birdsong is playing: Stop ends it") }
    r = follow(b, stop: false)
    expect(r.out == .failed("That’s the backup beep. Stop ends it.") && b.sends == 1, "Snooze while only the birdsong plays: refused, said so")

    // 2. A queued Stop whose panel comes back after 90 s. The Chumby holds the press ("queued"); a=ring shows it waiting
    // beside a line that still says ringing, and 90 s on the panel is back and carries it out.
    b = Bench(t0)
    b.answer = { _ in answered(done: false, how: "queued", line: ringing, press: press("waiting")) }
    b.ring = { s in s < 90 ? says(ringing, press: press("waiting")) : says("", press: press("done", when: t0 + 90)) }
    r = follow(b)
    expect(b.held == 1, "the Chumby's 'waiting' is said, once, at the first reading that shows it")
    expect(r.out == .unconfirmed && r.how == "queued, still waiting", "after the usual wait it is 'not confirmed': never 'stopped' while the Chumby holds it")
    expect(r.took >= 10 && r.took <= 11, "and that answer comes in the usual 10 s (took \(r.took) s): the phone's own alarm and the backups hang on it")
    expect(b.sends == 1, "one Stop sent")
    expect(r.out.stopEnds == (backups: false, ringAgain: true), "the +90 s and +5 min backups stay armed; the repeats end, since he pressed Stop")
    expect(!r.out.cardAfterStop.over && r.out.cardAfterStop.problem == "Sent. The Chumby hasn’t confirmed yet.", "the card stays, with its keys and that line")
    // 90 s on, the panel back: the Chumby's readings say it is carried out (what the open app and the Mac then go by),
    // and a Stop pressed then finds nothing ringing.
    let back = try! JSONDecoder().decode(RingNow.self, from: Data(says("", press: press("done", when: t0 + 90)).utf8))
    expect(RingFollow.step(stop: true, now: back, sentT: t0) == .done(.confirmed(until: nil), "its line"), "the reading once the panel is back: stopped")
    b = Bench(t0 + 120)
    b.answer = { _ in answered(done: true, how: "nothing ringing", line: "", press: press("done", when: t0 + 90), t: t0 + 120) }
    r = follow(b)
    expect(r.out == .nothingRinging && r.out.stopEnds.backups && r.out.cardAfterStop.over, "pressed again then: nothing is ringing; the card and the backups go")
    // The panel back inside the wait: confirmed then, by its line.
    b = Bench(t0)
    b.answer = { _ in answered(done: false, how: "queued", line: ringing, press: press("waiting")) }
    b.ring = { s in s < 6 ? says(ringing, press: press("waiting")) : says("", press: press("done", when: t0 + 6)) }
    r = follow(b)
    expect(r.out == .confirmed(until: nil) && r.how == "queued, then its line" && r.took >= 6 && r.took <= 7 && b.sends == 1 && b.held == 1, "back after 6 s: said waiting, then stopped, one send")
    // Readings that don't come while the panel restarts (the Chumby busy): nothing claimed.
    b = Bench(t0)
    b.answer = { _ in answered(done: false, how: "queued", line: ringing, press: press("waiting")) }
    b.ring = { s in s < 3 ? says(ringing, press: press("waiting")) : nil }
    r = follow(b)
    expect(r.out == .unconfirmed && r.how == "queued, still waiting" && b.sends == 1, "readings missed during the restart: not confirmed")
    b = Bench(t0)
    b.answer = { _ in answered(done: false, how: "queued", line: ringing, press: press("waiting")) }
    r = follow(b)
    expect(r.out == .unconfirmed && r.how == "queued, line unchanged" && r.took <= 11 && b.held == 0, "no readings at all: not confirmed, and no 'waiting' said that the Chumby didn't say")
    // The Chumby read the press too late to carry it out.
    b = Bench(t0)
    b.answer = { _ in answered(done: false, how: "queued", line: ringing, press: press("waiting")) }
    b.ring = { s in s < 5 ? says(ringing, press: press("waiting")) : says(ringing, press: press("late", when: t0 + 5)) }
    r = follow(b)
    expect(r.out == .failed(RingFollow.late) && b.sends == 1, "late and still ringing: 'press again'")
    expect(!r.out.stopEnds.backups && r.out.cardAfterStop.problem == "Didn’t stop. Try again.", "the backups stay; the card says it didn't stop")
    b.t = t0; b.sends = 0
    b.ring = { s in s < 5 ? says(ringing, press: press("waiting")) : says("", press: press("late", when: t0 + 5)) }
    r = follow(b)
    expect(r.out == .nothingRinging && r.how == "queued, then press: late, quiet now", "late and quiet by then: nothing is ringing")
    b.t = t0
    b.ring = { s in s < 5 ? says(ringing, press: press("waiting")) : says("", press: press("nothing", when: t0 + 5)) }
    expect(follow(b).out == .nothingRinging, "'nothing', and quiet: nothing was ringing")
    b.t = t0
    b.ring = { s in s < 5 ? says(ringing, press: press("waiting")) : says(ringing, press: press("nothing", when: t0 + 5)) }
    expect(follow(b).out == .failed(RingFollow.again), "'nothing', with a ring begun since: 'press again'")
    // "tap" (the stock panel's button) is read the same way.
    b = Bench(t0)
    b.answer = { _ in answered(done: false, how: "tap", line: ringing, press: press("waiting")) }
    b.ring = { s in s < 4 ? says(ringing, press: press("waiting")) : says("", press: press("done", when: t0 + 4)) }
    r = follow(b)
    expect(r.out == .confirmed(until: nil) && r.how == "tap, then its line" && b.sends == 1, "a tap that took 4 s")
    // A held Snooze: confirmed by the snoozed line, with the Chumby's own time (it counts from the press).
    b = Bench(t0)
    b.answer = { _ in answered(done: false, how: "queued", line: ringing, press: press("waiting", what: "snooze")) }
    b.ring = { s in s < 5 ? says(ringing, press: press("waiting", what: "snooze")) : says("s\tomg\tSunny Came Home Radio\t\(Int(t0) + 540)", press: press("done", what: "snooze", when: t0 + 5)) }
    r = follow(b, stop: false)
    expect(r.out == .confirmed(until: t0 + 540) && b.sends == 1, "a held Snooze, carried out 5 s on: snoozed until the Chumby's own time")
    b = Bench(t0)
    b.answer = { _ in answered(done: false, how: "queued", line: ringing, press: press("waiting", what: "snooze")) }
    b.ring = { _ in says(ringing, press: press("waiting", what: "snooze")) }
    r = follow(b, stop: false)
    expect(r.out == .unconfirmed && b.held == 1 && b.sends == 1, "a Snooze still held after the wait: not confirmed (the phone's backup stays at the ring's time)")
    // Whose press: matched by its time. An older one's word is not this one's.
    let old = press("nothing", at: t0 - 1200, when: t0 - 1195)
    expect(RingFollow.mine(RingPressWord(what: "stop", at: t0 - 1, state: "waiting"), stop: true, sentT: t0) != nil, "noted a second before the Chumby answered: this press")
    expect(RingFollow.mine(RingPressWord(what: "stop", at: t0 - 9, state: "waiting"), stop: true, sentT: t0) != nil, "noted 9 s before (the Chumby's own wait): this press")
    expect(RingFollow.mine(RingPressWord(what: "stop", at: t0 - 1200, state: "nothing"), stop: true, sentT: t0) == nil, "noted 20 min before: an older press")
    expect(RingFollow.mine(RingPressWord(what: "snooze", at: t0 - 1, state: "waiting"), stop: true, sentT: t0) == nil, "a Snooze's record is not a Stop's")
    expect(RingFollow.mine(RingPressWord(what: "stop", at: t0 - 1, state: "nothing"), stop: true, sentT: nil) == nil, "with no clock in the answer, no record is taken for this press")
    b = Bench(t0)
    b.answer = { _ in answered(done: false, how: "queued", line: ringing) }
    b.ring = { s in s < 6 ? says(ringing, press: old) : says("", press: old) }
    r = follow(b)
    expect(r.out == .confirmed(until: nil) && r.took >= 6, "an older press's 'nothing' beside a ringing line is not believed: the line decides")

    // 3. An old Chumby: no "now", no "press", no "backup". Everything as it was.
    b = Bench(t0)
    b.answer = { _ in RingAnswer(["ok": true, "done": true, "how": "hook", "ring": ""]) }
    r = follow(b)
    expect(r.out == .confirmed(until: nil) && r.how == "hook" && b.reads == 0, "done by the hook with an empty line: confirmed at once")
    b = Bench(t0)
    b.answer = { _ in RingAnswer(["ok": true, "done": true, "how": "nothing ringing", "ring": ""]) }
    expect(follow(b).out == .nothingRinging, "nothing ringing: said so")
    b = Bench(t0)
    b.answer = { _ in RingAnswer(["ok": true, "done": false, "how": "tap", "ring": ringing]) }
    b.ring = { s in s < 4 ? says(ringing) : says("") }
    r = follow(b)
    expect(r.out == .confirmed(until: nil) && r.how == "tap, then its line" && r.took >= 4 && r.took <= 5, "a tap, its line empty 4 s on: confirmed by the line")
    b.t = t0
    b.ring = { _ in says(ringing) }
    r = follow(b)
    expect(r.out == .unconfirmed && r.how == "tap, line unchanged" && r.took >= 10 && r.took <= 11 && b.held == 0, "still ringing after 10 s: no confirmation, in the same 10 s")
    b = Bench(t0)
    b.answer = { _ in RingAnswer(["ok": true]) }
    b.ring = { s in s < 3 ? says(ringing) : says("") }
    r = follow(b)
    expect(r.out == .confirmed(until: nil) && r.how == "bare ok, then its line", "an older one still, with its bare ok: its line read for 14 s")
    b.t = t0
    b.ring = { _ in says(ringing) }
    r = follow(b)
    expect(r.out == .unconfirmed && r.took >= 14 && r.took < 15, "and no longer than that")
    b = Bench(t0)
    b.answer = { _ in RingAnswer(["ok": true, "done": true, "how": "hook", "ring": "s\tomg\tSunny Came Home Radio\t\(Int(t0) + 540)"]) }
    expect(follow(b, stop: false).out == .confirmed(until: t0 + 540), "a Snooze, by its line's own time")
    var n = 0
    b = Bench(t0)
    b.answer = { _ in n += 1; if n == 1 { throw ChumbyError.message("still ringing") }; return RingAnswer(["ok": true, "done": true, "how": "hook", "ring": ""]) }
    r = follow(b)
    expect(r.out == .confirmed(until: nil) && r.how == "asked twice, hook" && b.sends == 2, "'still ringing' is asked once more, as the Chumby asks")
    b = Bench(t0)
    b.answer = { _ in throw ChumbyError.message("not delivered") }
    expect(follow(b).out == .nothingRinging, "'not delivered': nothing known to ring")
    b = Bench(t0)
    b.answer = { _ in throw ChumbyError.deviceDown }
    r = follow(b)
    if case .failed = r.out { expect(r.how == "no answer" && b.sends == 1, "no answer: failed, said so, sent once") } else { expect(false, "no answer is a failure") }
    // a=ring from an old Chumby, and from a=sys (a fuller answer), read for its line alone
    expect((try? JSONDecoder().decode(RingNow.self, from: Data(#"{"ok":true,"ring":""}"#.utf8))) == RingNow(ring: ""), "a=ring with no press and no backup")
    expect((try? JSONDecoder().decode(RingNow.self, from: Data(#"{"ring":"r\tomg\tBeep","vol":40,"night":0,"press":"odd","backup":7}"#.utf8)))?.ring == "r\tomg\tBeep", "a press or backup it can't read is taken as none")
    expect((try? JSONDecoder().decode(RingNow.self, from: Data(#"{"ok":false}"#.utf8))) == nil, "no line: no reading")

    // 4. The Lock Screen card's own Stop, the app closed: the same loop (through the routes every intent uses), and then
    // what the card and the phone's backups do by its outcome.
    // The birdsong's card, its Stop: the Chumby stops it.
    b = Bench(t0)
    b.answer = { _ in answered(done: true, how: "backup stopped", line: "") }
    r = follow(b)
    expect(r.out.cardAfterStop.over && r.out.stopEnds == (backups: true, ringAgain: true), "the birdsong stopped: the card goes, and the phone's backups with it")
    // The same Stop while its answer never shows the birdsong gone (the Stop didn't take).
    b = Bench(t0)
    b.answer = { _ in answered(done: true, how: "hook", line: "", song: song) }
    b.ring = { _ in says("", song: song) }
    r = follow(b)
    expect(!r.out.cardAfterStop.over && r.out.cardAfterStop.problem == "Sent. The Chumby hasn’t confirmed yet.", "the birdsong plays on: the card stays, keys back, and says so")
    expect(r.out.stopEnds == (backups: false, ringAgain: true), "the +90 s and +5 min backups stay; the repeats go, since he pressed Stop")
    // A ringing card's Stop during a restart, the panel back 90 s on: the card is never ended on the press alone.
    b = Bench(t0)
    b.answer = { _ in answered(done: false, how: "queued", line: ringing, press: press("waiting")) }
    b.ring = { s in s < 90 ? says(ringing, press: press("waiting")) : says("", press: press("done", when: t0 + 90)) }
    r = follow(b)
    expect(!r.out.cardAfterStop.over && b.held == 1 && b.sends == 1, "held: the key says so, then the card is back with its keys; it goes when the Chumby is quiet (the Mac's word, or the next press)")
    // No answer at all (no network on the Lock Screen).
    b = Bench(t0)
    b.answer = { _ in throw ChumbyError.deviceDown }
    r = follow(b)
    expect(!r.out.cardAfterStop.over && r.out.cardAfterStop.problem == "Didn’t stop. Try again." && !r.out.stopEnds.backups, "no answer: the card stays and says it didn't stop; the backups stay")
    expect(RingOutcome.nothingRinging.cardAfterStop.over, "nothing was ringing: the card goes")
}

section("nothing ringing: asked of the Chumby before anything goes, and looked at again (12-23)")
do {
    // What a quiet status reading may do, by a=ring's own word.
    // An ordinary reading (the app opening, a ring's line going empty):
    expect(RingQuiet.plan(answered: true, sounding: true, believed: false, tapped: false) == .keep, "the Chumby says its backup plays: nothing goes")
    expect(RingQuiet.plan(answered: true, sounding: false, believed: false, tapped: false) == .sweep(songOver: true), "it says nothing plays: swept, a backup's card with it")
    expect(RingQuiet.plan(answered: true, sounding: false, believed: true, tapped: false) == .sweep(songOver: true), "a backup's card the phone still shows, and the Chumby says it is over: it goes too")
    expect(RingQuiet.plan(answered: false, sounding: false, believed: true, tapped: false) == .keep, "no answer, a backup believed playing: kept, as before")
    expect(RingQuiet.plan(answered: false, sounding: false, believed: false, tapped: false) == .sweep(songOver: false), "no answer, none believed: swept as before, a backup's card left alone")
    // A tap on the ring's notice or card, the status saying nothing rings:
    expect(RingQuiet.plan(answered: true, sounding: true, believed: false, tapped: true) == .keep, "a tap while the Chumby says its backup plays (or a ring has begun): nothing is cleared")
    expect(RingQuiet.plan(answered: true, sounding: false, believed: false, tapped: true) == .clear, "a tap, and the Chumby says nothing sounds: what was tapped is cleared")
    expect(RingQuiet.plan(answered: false, sounding: false, believed: false, tapped: true) == .clear, "a tap with no answer from a=ring: cleared, as before")
    expect(RingQuiet.plan(answered: false, sounding: false, believed: true, tapped: true) == .keep, "but never what is believed to be playing")

    // The sweep itself. A reading at `read`; its cut is 30 s before. The backup's card carries its alarm's time, minutes back.
    let read = at(2026, 11, 11, 11, 6).timeIntervalSince1970, cut = read - 30
    let due = at(2026, 11, 11, 11).timeIntervalSince1970
    expect(!RingQuiet.takesCard(at: due, until: nil, liveSong: true, cut: cut, songOver: false), "a live backup card, no word from the Chumby: left")
    expect(RingQuiet.takesCard(at: due, until: nil, liveSong: true, cut: cut, songOver: true), "the Chumby has said no backup plays: that card goes")
    expect(RingQuiet.takesCard(at: due, until: nil, liveSong: false, cut: cut, songOver: false) && RingQuiet.takesCard(at: due, until: nil, liveSong: false, cut: cut, songOver: true), "a ring's card from before the reading goes either way")
    expect(!RingQuiet.takesCard(at: read - 10, until: nil, liveSong: false, cut: cut, songOver: true), "a ring begun in the reading's last 30 s is newer than it: left")
    expect(!RingQuiet.takesCard(at: read + 60, until: nil, liveSong: true, cut: cut, songOver: true), "and a backup's card for an alarm after the reading, too")
    expect(!RingQuiet.takesCard(at: due, until: read + 300, liveSong: false, cut: cut, songOver: true), "a snooze still ahead: left")
    // Its notice (delivered when the backup began, two minutes after its alarm).
    expect(!RingQuiet.takesNotice(at: due, delivered: due + 120, song: true, cut: cut, songOver: false), "the backup's notice, 4 min old, no word from the Chumby: left")
    expect(RingQuiet.takesNotice(at: due, delivered: due + 120, song: true, cut: cut, songOver: true), "the Chumby has said no backup plays: it goes")
    expect(RingQuiet.takesNotice(at: cut - 520, delivered: cut - 400, song: true, cut: cut, songOver: false), "one older than a backup can last goes without a word (as before)")
    expect(RingQuiet.takesNotice(at: due, delivered: due + 5, song: false, cut: cut, songOver: false), "a ring's notice from before the reading goes")
    expect(!RingQuiet.takesNotice(at: read - 5, delivered: read - 5, song: false, cut: cut, songOver: true) && !RingQuiet.takesNotice(at: nil, delivered: read - 5, song: true, cut: cut, songOver: true), "one newer than the reading stays, whatever it is")

    // Looked at again. The app left open: a ring's own alarm came up at 11:00, the first quiet reading (11:01) kept it as too fresh.
    let up = at(2026, 11, 11, 11), id = UUID()
    let own = [BackupPlan.Entry(id: id, ringAt: up, name: "omg", fireAt: up)]
    let first = up.addingTimeInterval(60)
    expect(BackupPlan.quiet(own, now: first, asOf: first).cancel.isEmpty, "11:01: kept")
    let again = BackupPlan.quietNext(own, now: first, asOf: first)
    expect(again == up.addingTimeInterval(BackupPlan.quietSettle), "looked at again at 11:12, when its 12 minutes are up")
    expect(!RingQuiet.looks(rangBefore: false, swept: true, again: again, now: up.addingTimeInterval(600)), "a reading at 11:10 with nothing changed: not yet")
    expect(RingQuiet.looks(rangBefore: false, swept: true, again: again, now: up.addingTimeInterval(725)), "the first ordinary reading after 11:12: looked at again")
    let late = up.addingTimeInterval(725)
    expect(BackupPlan.quiet(own, now: late, asOf: late).cancel.map(\.id) == [id], "and that reading ends it")
    expect(BackupPlan.quietNext(own, now: late, asOf: late) == nil, "after which nothing waits (no reading asks again)")
    expect(!RingQuiet.looks(rangBefore: false, swept: true, again: nil, now: late.addingTimeInterval(60)), "with nothing waiting, a quiet reading changes nothing")
    expect(RingQuiet.looks(rangBefore: true, swept: true, again: nil, now: late) && RingQuiet.looks(rangBefore: false, swept: false, again: nil, now: late), "a ring's end, and the first reading of an opening, as before")
    // Seen ringing later than its minute: the wait counts from then.
    expect(BackupPlan.quietNext(own, now: first, asOf: first, rang: up.addingTimeInterval(300)) == up.addingTimeInterval(300 + BackupPlan.quietSettle), "seen ringing at 11:05: looked at again at 11:17")
    // An alarm still ahead (a snooze moved it) waits for nothing; nor does an empty list.
    expect(BackupPlan.quietNext([BackupPlan.Entry(id: id, ringAt: up, name: "omg", fireAt: up.addingTimeInterval(540))], now: first, asOf: first) == nil && BackupPlan.quietNext([], now: first, asOf: first) == nil, "nothing up: nothing to look at again")
}

section("one Stop, one clock (12-23)")
do {
    // The Now card's Stop keeps the ringing page's steps, counted from the press.
    expect(StopSteps.step(elapsed: 0) == .stopping && StopSteps.step(elapsed: 2.9) == .stopping, "the first three seconds: Stopping…")
    expect(StopSteps.step(elapsed: 3) == .waiting && StopSteps.step(elapsed: 11.9) == .waiting, "from 3 s: Waiting for the Chumby…")
    expect(StopSteps.step(elapsed: 12) == .unconfirmed && StopSteps.step(elapsed: 40) == .unconfirmed, "from 12 s: not confirmed, and the key is back")
    expect(StopSteps.words(.stopping) == "Stopping…" && StopSteps.words(.waiting) == RingFollow.waitingWords && StopSteps.words(.unconfirmed) == "Sent. The Chumby hasn’t confirmed yet.", "in the ringing page's words")
    // The ringing page's own 12 s: the Chumby's answer (about 2 s) and then its ten seconds of readings.
    expect(RingAnswer(done: false).wait + 2 == StopSteps.unconfirmedAt, "the same twelve seconds as a ring's Stop that the Chumby holds")
    expect(RingOutcome.unconfirmed.cardAfterStop.problem == StopSteps.unconfirmed, "and the Lock Screen card's sentence is the same one")
}

section("an alarm's name is his spelling wherever it is shown (12-23)")
do {
    expect(AlarmNameLine.starting(name: "omg", label: "omg") == "omg", "a name he typed in small letters starts a line in small letters")
    expect(AlarmNameLine.starting(name: "hell nah", label: "hell nah") == "hell nah", "more than one word: the same")
    expect(AlarmNameLine.starting(name: "Work", label: "Work") == "Work", "and a capital he typed stays")
    expect(AlarmNameLine.starting(name: "", label: "your 11:00 AM alarm") == "Your 11:00 AM alarm", "the app's own words for a nameless alarm take the capital")
    expect(AlarmNameLine.starting(name: "Calendar: shift", label: "shift") == "shift", "an event's title is his too")
}

section("a note's row opens with its words (12-23)")
do {
    expect(NoteSteps.wordsAfter + NoteSteps.wordsOver <= NoteSteps.rowOpens, "the words are whole by the time the row is open: no open row with nothing in it")
    expect(NoteSteps.wordsAfter >= 0.05 && NoteSteps.wordsAfter <= 0.15, "they wait only for the row's first frames, while it is too short to hold them")
    expect(NoteSteps.wordsOver >= 0.15, "and come in over the rest of the opening, never in one frame")
}

section("the fade above the tab bar never follows the keyboard (12-23)")
do {
    // Folded and flat the foot is the home indicator's 34 pt; upright the bar's 83. A keyboard's reading changes neither.
    var bar = 0.0
    bar = FootInset.bar(was: bar, read: 34); expect(bar == 34, "the foot at rest is taken")
    bar = FootInset.bar(was: bar, read: 304); expect(bar == 34, "the keyboard up: the fade stays where it was")
    bar = FootInset.bar(was: bar, read: 264); expect(bar == 34, "a shorter keyboard: the same")
    bar = FootInset.bar(was: bar, read: 34); expect(bar == 34, "the keyboard gone: nothing to move back")
    bar = FootInset.bar(was: bar, read: 83); expect(bar == 83, "turned upright, the bar's own inset is taken")
    bar = FootInset.bar(was: bar, read: 336); expect(bar == 83, "and a keyboard over the bar leaves it")
    expect(FootInset.isBar(100) && !FootInset.isBar(200), "a bar is under 100 pt, a keyboard over 200")
}

section("What the Chumby answers to a press, and what is said of it (12-24)")
do {
    let air = CmdAnswer(["ok": true, "done": false, "held": "airplay", "now": ["night": 0]]), game = CmdAnswer(["ok": true, "done": false, "held": "nes-demo", "now": ["night": 0]])
    expect(air.fate("night", lock: "") == .stopped(by: "airplay") && air.fate("volume", lock: "") == .stopped(by: "airplay"), "a press held by AirPlay never happens")
    expect(game.fate("night", lock: "") == .done, "the channel's own game ends for a press")
    expect(CmdAnswer(["ok": true, "done": true, "now": ["night": 1]]).fate("night", lock: "airplay") == .done, "an old reading's lock says nothing against the Chumby's own answer")
    expect(air.fate("stopmusic", lock: "airplay") == .done && CmdAnswer().fate("shuffle", lock: "airplay") == .done, "Stop goes to AirPlay itself, shuffle is kept in a file")
    // An older Chumby says a bare ok, and the screen's holder is known only from a reading older than the press (12-23:
    // AirPlay had just ended, the press worked, and it was called "nothing changed").
    let bare = CmdAnswer(["ok": true])
    expect(bare.fate("next", lock: "airplay") == .askAgain, "the last reading's holder alone settles nothing: the Chumby is read once more")
    expect(bare.fate("next", lock: "airplay", after: .some("airplay")) == .stopped(by: "airplay"), "still held by a reading since the press: it never happened")
    expect(bare.fate("next", lock: "airplay", after: .some("")) == .done, "free by then: carried out, not refused")
    expect(bare.fate("next", lock: "airplay", after: .some(nil)) == .unconfirmed, "no reading to be had: not confirmed, never \"nothing changed\"")
    expect(bare.fate("next", lock: "") == .done && bare.fate("volume", lock: "nes-demo") == .done, "nobody had the screen: nothing to ask")
    expect(!ChumbyWords.pressUnconfirmed.contains("nothing changed") && ChumbyWords.notDone(ChumbyError.refused(ChumbyWords.pressUnconfirmed)) == ChumbyWords.pressUnconfirmed, "and it is said in its own words")
    expect(ChumbyWords.refusal("airplay has the screen") == ChumbyWords.taken("airplay") && ChumbyWords.taken("airplay").contains("nothing changed"), "said as it is")
    expect(ChumbyWords.notDone(ChumbyError.message("night mode is on")) == "The Chumby is in night mode. Switch to day first.", "the Chumby's own no isn't called a press that didn't arrive")
    expect(ChumbyWords.notDone(ChumbyError.message("an alarm is snoozing")) == "Not while an alarm is snoozing.", "nor under an alarm")
    expect(ChumbyWords.notDone(ChumbyError.deviceDown) == "The Chumby didn’t get that. The Chumby isn’t answering.", "no answer still is one")
    let now = try? JSONDecoder().decode(NowAnswer.self, from: Data(#"{"ok":true,"now":{"t":1,"night":1,"chan":"News","widget":"Radar","lock":""}}"#.utf8))
    expect(now?.shows("night", "dim") == true && now?.shows("night", "off") == false && now?.shows("widget", "Radar") == true && now?.shows("next", nil) == nil, "what a=now can tell of a press")
    expect(ChumbyAPI.lost(URLError(.timedOut)) && ChumbyAPI.lost(ChumbyError.message("No answer from the Chumby.")) && !ChumbyAPI.lost(URLError(.cancelled)) && !ChumbyAPI.lost(ChumbyError.message("bad count")), "an answer that never came isn't a no")
}
section("An X name the Chumby can take (12-24: others were left out without a word)")
do {
    expect(XName.clean(" @NASA ") == "NASA" && XName.clean("https://x.com/nytimes?s=20") == "nytimes" && XName.clean("twitter.com/a_b/status/1") == "a_b", "typed, or a link pasted")
    expect(XName.clean("not a name") == nil && XName.clean("sixteen_letters_") == nil && XName.clean("") == nil && XName.clean("é") == nil, "no others")
}
section("The list read back after a save (12-24)")
do {
    let a = alarm("Work", "weekday", "420"), b = alarm("omg", "daily", "720", on: false), past = once("Nap", now.addingTimeInterval(-600)), ahead = once("Calendar: Shift", now.addingTimeInterval(86400))
    expect(AlarmWriter.holds([b, a, ahead], sent: [a, b, ahead], clock: now), "the same alarms in another order")
    expect(!AlarmWriter.holds([a, ahead], sent: [a, b, ahead], clock: now) && !AlarmWriter.holds([a, b, ahead, alarm("Other", "daily", "5")], sent: [a, b, ahead], clock: now), "one missing, or one too many, is a list gone wrong")
    var off = a; off.enabled = "0"; expect(!AlarmWriter.holds([off, b], sent: [a, b], clock: now), "one switched off")
    var spent = past; spent.enabled = "0"; expect(AlarmWriter.holds([a, spent, once("Catch-up", now)], sent: [a, past], clock: now), "a one-off whose time came, and the Chumby's own Catch-up, are not")
    var set = ahead; set.type = "audio"; set.arg = "pandora"; expect(AlarmWriter.holds([set], sent: [ahead], clock: now), "nor the shared sound the Chumby puts on a calendar alarm")
    // The Chumby keeps one alarm per name, day and time: of two sent under one key, the one that's on (12-23).
    var twin = a; twin.enabled = "0"; twin.arg = "Bells"
    expect(AlarmWriter.holds([a, b], sent: [a, twin, b], clock: now) && AlarmWriter.holds([a, b], sent: [twin, a, b], clock: now), "two sent under one key read back as the one that's on: nothing to say")
    expect(!AlarmWriter.holds([twin, b], sent: [a, twin, b], clock: now), "but not as the one that's off")
    var twinOff = twin; twinOff.arg = "Chime"; expect(AlarmWriter.holds([twin, b], sent: [twin, twinOff, b], clock: now), "both off: the first")
}

section("The read-back belongs to the moment of the save (12-23)")
do {
    // A stand-in Chumby and a clock that only the steps move: `reads` are the lists it shows, one per reading, and
    // `held` is how long iOS holds the app still inside that step (the reading, the short wait, the send).
    final class Desk: @unchecked Sendable {
        var t = now.timeIntervalSince1970, reads: [[Alarm]?], heldInRead: [Double], heldInWait = 0.0, heldInSend = 0.0, sendOK = true
        var sent: [[(String, String)]] = [], said: [String] = [], read = 0
        init(_ reads: [[Alarm]?], heldInRead: [Double] = []) { self.reads = reads; self.heldInRead = heldInRead }
    }
    let work = alarm("Work", "weekday", "420"), omg = alarm("omg", "daily", "720"), late = alarm("late", "daily", "600")
    let list = state([work, omg])
    func run(_ d: Desk, forced: Bool = false, sent: ChumbyState? = nil) {
        let s = DispatchSemaphore(value: 0), savedAt = Date(timeIntervalSince1970: d.t), what = sent ?? list
        Task.detached {
            await AlarmWriter.readBack(sent: what, forced: forced, savedAt: savedAt,
                read: {
                    let i = d.read; d.read += 1
                    d.t += 0.4 + (i < d.heldInRead.count ? d.heldInRead[i] : 0)
                    guard i < d.reads.count, let l = d.reads[i] else { return nil }
                    return state(l, clock: Date(timeIntervalSince1970: d.t))
                },
                send: { form in d.sent.append(form); d.t += 0.5 + d.heldInSend; return d.sendOK },
                say: { d.said.append($0) },
                clock: { Date(timeIntervalSince1970: d.t) },
                sleep: { d.t += $0 + d.heldInWait })
            s.signal()
        }
        s.wait()
    }
    // As it should go: the list is what was sent, and nothing more happens.
    var d = Desk([[work, omg]]); run(d)
    expect(d.read == 1 && d.sent.isEmpty && d.said.isEmpty, "the list as sent: one reading, nothing sent, nothing said")
    // The Mac's old copy: other at first, right on the second look.
    d = Desk([[work], [work, omg]]); run(d)
    expect(d.read == 2 && d.sent.isEmpty && d.said.isEmpty, "an old copy first: read again, nothing sent")
    // Half a list kept: sent once more, whole, and then it holds.
    d = Desk([[work], [work], [work, omg]]); run(d)
    expect(d.sent.count == 1 && d.said.isEmpty && ChumbyAPI.form(d.sent[0]).contains("omg"), "a list gone wrong is sent once more, whole")
    // 2. The list goes again as it first went.
    expect(!d.sent[0].contains { $0.0 == "force" }, "a save that had no force is sent again with none: the Chumby's guard over a calendar wake stays on")
    d = Desk([[work], [work], [work, omg]]); run(d, forced: true)
    expect(d.sent.count == 1 && d.sent[0].contains { $0.0 == "force" && $0.1 == "1" }, "one that had it keeps it")
    // Still wrong after that, or the second send not taken: he is told, once.
    d = Desk([[work], [work], [work]]); run(d)
    expect(d.sent.count == 1 && d.said == [AlarmWriter.unsureWords], "still wrong after the second send: said")
    d = Desk([[work], [work]]); d.sendOK = false; run(d)
    expect(d.sent.count == 1 && d.said == [AlarmWriter.unsureWords], "the second send not taken: said")
    // 1. He saves and locks the phone. iOS holds the app still in the short wait and lets it go eight hours later;
    // meanwhile he deleted "omg" on the Chumby and added another, so the list is other than last night's.
    d = Desk([[work], [work, late], [work, late]]); d.heldInWait = 8 * 3600; run(d)
    expect(d.sent.isEmpty, "held in the wait and let go hours later: last night's list is never sent")
    expect(d.said.isEmpty && d.read == 1, "and nothing is said of a list he has changed since, nor is it read")
    // Held inside the first reading, or the second, the same.
    d = Desk([[work, late], [work, late]], heldInRead: [8 * 3600]); run(d)
    expect(d.sent.isEmpty && d.said.isEmpty && d.read == 1, "held in the first reading: nothing sent, nothing said")
    d = Desk([[work], [work, late], [work, late]], heldInRead: [0, 8 * 3600]); run(d)
    expect(d.sent.isEmpty && d.said.isEmpty, "held in the second reading: nothing sent, nothing said")
    // Held while the second send was on its way: what is read hours later proves nothing about it.
    d = Desk([[work], [work], [work, late]]); d.heldInSend = 8 * 3600; run(d)
    expect(d.sent.count == 1 && d.said.isEmpty && d.read == 2, "held in the send: nothing false is said afterwards")
    d = Desk([[work], [work]]); d.heldInSend = 8 * 3600; d.sendOK = false; run(d)
    expect(d.said.isEmpty, "nor of a send that failed hours later")
    // Twenty seconds, counted from the save: a slow Chumby inside them is still answered, one past them is left alone.
    d = Desk([[work], [work], [work, omg]], heldInRead: [6, 6]); run(d)
    expect(d.sent.count == 1, "slow readings inside the twenty seconds: still put right")
    d = Desk([[work], [work], [work, omg]], heldInRead: [9, 9]); run(d)
    expect(d.sent.isEmpty && d.said.isEmpty && AlarmWriter.readBackWithin == 20, "past them: nothing")
    // A reading that fails settles nothing; a Chumby that guards its own list ("rev") isn't read at all.
    d = Desk([nil]); run(d); expect(d.sent.isEmpty && d.said.isEmpty, "no reading: nothing sent")
    d = Desk([[work], nil]); run(d); expect(d.sent.isEmpty && d.said.isEmpty, "the second reading lost: nothing sent")
    var guarded = list; guarded.rev = "7"; d = Desk([[work], [work]]); run(d, sent: guarded)
    expect(d.read == 0 && d.sent.isEmpty, "a Chumby that turns an old list down itself is left to it")
}

section("A saved list is looked for as it was sent (12-23)")
do {
    let form: [(String, String)] = [("n", "2"), ("0_name", "Jazz"), ("0_url", "http://a/jazz"), ("0_id", "1"), ("0_mimetype", "audio/mpeg"), ("1_name", "News"), ("1_url", "http://a/news"), ("1_id", "2"), ("1_mimetype", "audio/mpeg")]
    let sent = SentList(action: "streams", form: form)
    var jazz = Stream(); jazz.name = "Jazz"; jazz.url = "http://a/jazz"
    var news = Stream(); news.name = "News"; news.url = "http://a/news"
    var s = ChumbyState(); s.streams = [jazz, news]
    expect(sent?.same(s) == true, "the Chumby shows the list that was sent")
    s.streams = [jazz]; expect(sent?.same(s) == false, "half of it kept is noticed")
    // He adds a third while the save is on its way: the page's list is no longer what was sent, and isn't what is looked for.
    var third = Stream(); third.name = "Talk"; third.url = "http://a/talk"
    s.streams = [jazz, news]; let page = [jazz, news, third]
    expect(sent?.same(s) == true && sent?.lines.count == 2 && page.count == 3, "what was sent is looked for, whatever the page holds by then")
    let times = SentList(action: "sched", form: [("n", "1"), ("0_time", "22:00"), ("0_cmd", "night"), ("0_val", "on")])
    var t = ChumbyState(); t.schedule = [ScheduleItem()]
    expect(times?.same(t) == true && SentList(action: "twset", form: []) == nil, "times the same way; other lists aren't looked for here")
}

section("The ringing page knows the fold before it can see it (12-23)")
do {
    let up = CGSize(width: 669, height: 786), flat = CGSize(width: 951, height: 580), shut = CGSize(width: 466, height: 560), side = CGSize(width: 678, height: 380)
    let read = CGRect(x: 0, y: 373, width: 669, height: 40)
    // At rest the page goes by what it reads, and that is what its size keeps.
    expect(RingFoldRule.use(read: read, systems: false, atRest: true, kept: nil, guess: nil) == read, "at rest: the crease as read")
    expect(RingFoldRule.keep(read: read, systems: false, atRest: true) == .crease(read), "and kept for a page of that size")
    expect(RingFoldRule.keep(read: read, systems: false, atRest: false) == nil, "a reading taken on the move is never kept")
    expect(RingFoldRule.keep(read: nil, systems: false, atRest: true) == nil, "nor one with nothing in it")
    // Sliding up or away it reads none: laid out by what was kept, so nothing jumps when the slide ends or begins.
    expect(RingFoldRule.use(read: nil, systems: false, atRest: false, kept: .crease(read), guess: nil) == read, "on the move: the kept crease")
    expect(RingFoldRule.use(read: nil, systems: true, atRest: false, kept: .crease(read), guess: nil) == read, "whatever the moving page says of the fold")
    expect(RingFoldRule.use(read: nil, systems: false, atRest: true, kept: .crease(read), guess: nil) == read, "at rest with the crease not yet read: still the kept one")
    // Partly closed, the fold is the system's: plain at rest, and plain on the move for that size.
    expect(RingFoldRule.use(read: nil, systems: true, atRest: true, kept: .crease(read), guess: read) == nil, "the system's fold at rest: laid out plainly")
    expect(RingFoldRule.keep(read: nil, systems: true, atRest: true) == .plain, "kept as plain")
    expect(RingFoldRule.use(read: nil, systems: false, atRest: false, kept: .plain, guess: read) == nil, "and plain on the move")
    // A size never seen at rest: where the Duo's hinge is, the display's middle.
    let g = RingFoldRule.guess(size: up, top: 82, bottom: 83, leading: 0, trailing: 0)
    expect(g == CGRect(x: 0, y: 373.5, width: 669, height: 40), "open upright: across the middle of the display, in the page's own space")
    expect(RingFoldRule.use(read: nil, systems: false, atRest: false, kept: nil, guess: g) == g, "used until the page has read its own")
    let f = RingFoldRule.guess(size: flat, top: 60, bottom: 29, leading: 0, trailing: 0)
    expect(f == CGRect(x: 455.5, y: 0, width: 40, height: 580), "open flat: down the middle")
    expect(RingFoldRule.guess(size: shut, top: 60, bottom: 34, leading: 0, trailing: 0) == nil, "folded: no fold to go by")
    expect(RingFoldRule.guess(size: side, top: 0, bottom: 21, leading: 60, trailing: 60) == nil, "folded and on its side: none")
}

section("the two rounds joined: nothing is said twice (12-23)")
do {
    // A tone's Stop the Chumby turns down with "still playing": "Couldn’t stop it." says that already.
    expect(ToneWords.stopFailed(ChumbyError.message("still playing")) == "Couldn’t stop it. It ends by itself in a few seconds.", "a tone still playing after Stop: said once")
    expect(AlarmWriter.explain(ChumbyError.message("still playing")) == "It’s still playing.", "(its words anywhere else stay)")
    expect(ToneWords.stopFailed(ChumbyError.message("No answer")) == "Couldn’t stop it. \(AlarmWriter.explain(ChumbyError.message("No answer"))) It ends by itself in a few seconds.", "any other reason is given between the two")
    // A press the Chumby refuses (AirPlay or a game has it) is its own sentence, never behind "The Chumby didn’t get that."
    let held = ChumbyWords.notDone(ChumbyError.refused(ChumbyWords.taken("airplay")))
    expect(held == ChumbyWords.taken("airplay") && !held.contains("didn’t get that"), "a held Chumby's no stands alone")
    // A Stop sent and not confirmed has one sentence, on the Now card and on the Lock Screen card alike.
    expect(StopSteps.unconfirmed != ChumbyWords.notDone(ChumbyError.message("No answer")), "not confirmed is not the same as not received")
}

section("a shift day is never left with no alarm (12-25)")
do {
    // A shift at 5 PM, its wake 2:10 PM; a one-time noon alarm took the day, so the wake is held off at noon. "Usual" is the default.
    let wake = at(2026, 11, 11, 14, 10), one = at(2026, 11, 11, 12)
    let w = PlannedWake(key: "shift", title: "Desk", start: at(2026, 11, 11, 17), wake: wake, lead: 170, isWork: true)
    let name = WakePlanner.alarmName(w)
    let usual = alarm("Usual", "daily", "630"), taker = once("", one), heldOff = once(name, one, on: false)
    let defaults: Set<String> = [NoWorkDefault.id(usual)], rules = WakeRules()
    let marks: Set<String> = [HeldDay.mark(name: name, heldAt: mins(one))]
    func decide(_ s: ChumbyState, skipped: SkippedAlarm? = nil, _ r: WakeRules = rules) -> [String: StandAside] {
        DayPrecedence.decide([w], alarms: s.alarms, skipped: skipped ?? s.skipped, rules: r, defaults: defaults, now: s.chumbyNow ?? now, calendar: ny, rings: DayPrecedence.ringTimes(s))
    }
    func fix(_ s: inout ChumbyState, skipped: SkippedAlarm? = nil, marks m: Set<String> = marks) -> [PlannedWake] {
        s.releaseHeld([w], aside: decide(s, skipped: skipped), marks: m, dayStartHour: rules.dayStartHour, calendar: ny)
    }
    let early = at(2026, 11, 11, 4)     // early that morning
    // The hole itself: the earlier alarm deleted and nothing more sent. Nothing rings before the shift.
    var bare = state([usual, heldOff], clock: early)
    expect(bare.nextRing(after: early).map { $0.at >= w.start } ?? true, "the hole: with the noon alarm gone and the wake still held off, nothing rings before the shift")
    // (a) each press path, the fix in the same save
    for (what, change) in [("deleted", AlarmChange.delete(taker)), ("switched off", AlarmChange.toggle(taker, false)),
                           ("moved after the wake", AlarmChange.replace(taker, once("", at(2026, 11, 11, 16))))] {
        var s = state([usual, taker, heldOff], clock: early)
        expect(fix(&s).isEmpty && s.alarms.contains { $0.name == name && !$0.isOn }, "while the noon alarm has the day the wake stays held (\(what))")
        change.apply(&s)
        let back = fix(&s)
        expect(back.count == 1, "the noon alarm \(what): the shift's wake comes back in the same save")
        let cals = s.alarms.filter { $0.isCalendar }
        expect(cals.count == 1 && cals[0].isOn && cals[0].time == mins(wake), "one calendar alarm, on, at 2:10 PM (\(what))")
        expect(s.nextRing(after: at(2026, 11, 11, 13, 1))?.at == wake || what == "moved after the wake", "2:10 PM is what rings next (\(what))")
        expect(s.ring(of: usual, after: early).map { !ny.isDate($0, inSameDayAs: wake) } ?? true, "the default stays quiet that day (\(what))")
        // condition 4: a second repair on top changes nothing
        let before = s.alarms
        expect(fix(&s).isEmpty && s.alarms == before, "a second repair leaves one alarm, unchanged (\(what))")
    }
    // (b) Skip of the alarm that took the day: the wake is switched on first, as if the skip were already there
    var s = state([usual, taker, heldOff], clock: early)
    let skip = SkippedAlarm(name: taker.name, at: one.timeIntervalSince1970, when: "once")
    expect(fix(&s, skipped: skip).count == 1 && s.alarms.contains { $0.name == name && $0.isOn && $0.time == mins(wake) }, "skipping the noon alarm: the wake goes on before the skip is sent")
    expect(s.nextRing(after: early)?.at == one, "if the skip then fails, both ring: noon first")
    expect(s.ring(of: s.alarms.first { $0.name == name }!, after: one.addingTimeInterval(60)) == wake, "and 2:10 PM after it")
    // condition 1: never one he switched off or skipped himself, and never one that can't be told apart
    var mine = w; mine.skipped = true
    s = state([usual, heldOff], clock: early)
    expect(s.releaseHeld([mine], aside: [:], marks: marks, dayStartHour: rules.dayStartHour, calendar: ny).isEmpty, "a day switched off by hand is never brought back")
    s = state([usual, once(name, wake, on: false)], clock: early)
    expect(fix(&s).isEmpty && !s.alarms.contains { $0.isCalendar && $0.isOn }, "a wake off at its own minute (switched off or skipped on the Chumby) is never brought back")
    s = state([usual, heldOff], clock: early)
    expect(fix(&s, marks: []).isEmpty, "a hold this phone didn't record is not repaired unasked")
    let unsure = HeldDay.loose([w], in: s, aside: decide(s), marks: [], dayStartHour: rules.dayStartHour, calendar: ny)
    expect(unsure.count == 1 && !unsure[0].known, "it is found, to be said")
    // a noon alarm that rang keeps the day: the wake stays off
    s = state([usual, heldOff], clock: at(2026, 11, 11, 12, 30)); s.rang = Ring(t: one.timeIntervalSince1970, name: "")
    expect(fix(&s).isEmpty, "the noon alarm rang: the day stays taken, the wake stays held")
    // condition 2: never a wake that is past or under two minutes away
    s = state([usual, heldOff], clock: wake.addingTimeInterval(-90))
    expect(fix(&s).isEmpty, "under two minutes before the wake: left alone")
    s = state([usual, heldOff], clock: wake.addingTimeInterval(600))
    expect(fix(&s).isEmpty, "past the wake: left alone")
    s = state([usual, heldOff], clock: wake.addingTimeInterval(-200))
    expect(fix(&s).count == 1, "a little over three minutes before: brought back")
    // already on at its own time beside a stale held copy: nothing doubled
    s = state([usual, heldOff, once(name, wake)], clock: early)
    expect(fix(&s).isEmpty && s.alarms.filter { $0.isCalendar && $0.isOn }.count == 1, "already on: no second alarm")
    // Between the skip's two requests (wake on, the noon alarm not yet skipped) an ordinary update would hold the wake off
    // again: the hole once more if the skip then lands and the phone locks. So updates wait for the skip's answer.
    s = state([usual, taker, heldOff], clock: early)
    _ = fix(&s, skipped: skip)
    var mid = s
    _ = mid.applyCalendar([w], settings: nil, keep: nil, aside: decide(mid))
    mid.skipped = skip
    expect(!mid.alarms.contains { $0.isCalendar && $0.isOn }, "why: an update between the two requests holds the wake off again")
    var gate = UpdateGate()
    gate.hold()
    expect(!gate.mayRun() && !gate.mayRun(), "while a skip is part-way, no update runs")
    gate.hold()
    expect(!gate.release() && !gate.mayRun(), "a second change still part-way keeps it held")
    expect(gate.release(), "the skip answered: the update held back runs now")
    expect(gate.mayRun() && !gate.release(), "and none is owed after that")
    var idle = UpdateGate(); idle.hold()
    expect(!idle.release() && idle.mayRun(), "nothing asked meanwhile: nothing runs by itself")
    // run after the answer, with the skip in the list, the update leaves the wake on
    s.skipped = skip
    _ = s.applyCalendar([w], settings: nil, keep: nil, aside: decide(s))
    expect(s.alarms.contains { $0.name == name && $0.isOn && $0.time == mins(wake) }, "after the answer the update keeps the wake on")
}

section("the end of a ring, wherever it was ended (12-25)")
do {
    final class Bench: @unchecked Sendable {
        var t: Double = 1_800_000_000
        var up: (Double) -> Bool = { _ in true }          // whether a way to the Chumby answers, by seconds since the press
        var line: (Double) -> (RingNow, Double?) = { _ in (RingNow(ring: ""), nil) }
        var sent: [Double] = [], looks = 0, said: [Double] = [], dog = false
        var sendFails: (Int) -> Error? = { _ in nil }
    }
    final class Box: @unchecked Sendable { var a: RingAnswer?; var e: String? }
    func press(_ b: Bench, stop: Bool = true, tie: RingSend.Tie, keep: TimeInterval? = nil) -> (a: RingAnswer?, e: String?, took: Double) {
        let s = DispatchSemaphore(value: 0), box = Box(), from = b.t
        Task.detached {
            do {
                box.a = try await RingSend.run(stop: stop, command: stop ? "ringoff" : "ringsnooze", tie: tie, keep: keep ?? (stop ? RingSend.stopFor : RingSend.snoozeFor),
                    reach: { b.t += 0.1; if !b.up(b.t - from) { throw URLError(.timedOut) } },
                    send: { _ in b.sent.append(b.t - from); if let e = b.sendFails(b.sent.count) { throw e }; return RingAnswer(done: true, how: "hook", ring: "") },
                    look: { _ in b.looks += 1; let l = b.line(b.t - from); return (l.0, l.1) },
                    cannot: { b.said.append(b.t - from) },
                    clock: { Date(timeIntervalSince1970: b.t) },
                    // (the watchdog that says "can't reach" after 3 s runs on a clock of its own: left out of the made-up one)
                    sleep: { n in if n == RingSend.saidAfter, !b.dog { b.dog = true; try? await Task.sleep(nanoseconds: 3_000_000_000) } else { b.t += n } })
            } catch ChumbyError.message(let m) { box.e = m } catch { box.e = "\(error)" }
            s.signal()
        }
        s.wait()
        return (box.a, box.e, b.t - from)
    }
    let rings = RingNow(ring: "r\tCalendar: Early\tBeep"), began = 1_800_000_000.0 - 40
    let tie = RingSend.Tie(name: "Early", at: began)

    var b = Bench()
    var r = press(b, tie: tie)
    expect(r.a?.done == true && b.sent.count == 1 && b.looks == 0 && b.said.isEmpty, "a way that answers: sent at once, nothing asked first, nothing said")
    // The way was down for the first 20 s of the press (the phone's way to the Mac not up yet).
    b = Bench(); b.up = { $0 > 20 }; b.line = { _ in (rings, nil) }
    r = press(b, tie: tie)
    expect(b.said.count == 1 && b.said[0] < 1, "no way through: said at once, and once")
    expect(r.a?.done == true && b.sent.count == 1 && b.sent[0] > 20 && b.sent[0] < 24.5 && b.looks == 1, "sent as the way comes back, after a look that the same alarm still rings")
    // It was stopped on the Chumby meanwhile.
    b = Bench(); b.up = { $0 > 20 }; b.line = { _ in (RingNow(ring: ""), nil) }
    r = press(b, tie: tie)
    expect(r.a?.done == true && b.sent.isEmpty, "stopped at the Chumby meanwhile: done, and nothing is sent")
    // A later alarm rings by the time the way is back.
    b = Bench(); b.up = { $0 > 20 }; b.line = { _ in (RingNow(ring: "r\tNap\tBeep"), nil) }
    r = press(b, tie: tie)
    expect(r.a == nil && b.sent.isEmpty, "another alarm rings by then: never sent")
    // The same name, a later minute: the Chumby's own note of when it began tells them apart.
    b = Bench(); b.up = { $0 > 90 }; b.line = { t in (rings, began + 120 + t) }
    r = press(b, tie: tie)
    expect(r.a == nil && b.sent.isEmpty, "the next ring of the same alarm: never sent")
    b = Bench(); b.up = { $0 > 90 }; b.line = { _ in (rings, nil) }
    r = press(b, tie: tie)
    expect(r.a == nil && b.sent.isEmpty, "a minute and more later, with no word of when this one began: not sent")
    b = Bench(); b.up = { $0 > 90 }; b.line = { _ in (rings, began + 2) }
    r = press(b, tie: tie)
    expect(r.a?.done == true && b.sent.count == 1, "the same ring, still going: sent")
    b = Bench(); b.up = { _ in false }
    r = press(b, tie: tie)
    expect(r.e == RingSend.cantStop && r.took <= RingSend.stopFor + 1 && b.sent.isEmpty && b.said.count == 1, "never a way: given up after five minutes, said once")
    b = Bench(); b.up = { _ in false }
    r = press(b, stop: false, tie: tie)
    expect(r.e == RingSend.cantSnooze && r.took <= RingSend.snoozeFor + 1, "a Snooze after one")
    b = Bench(); b.up = { $0 > 10 }; b.line = { _ in (RingNow(ring: "s\tCalendar: Early\tBeep\t1800000600"), nil) }
    r = press(b, stop: false, tie: tie)
    expect(r.a?.done == true && b.sent.isEmpty, "snoozed by another road meanwhile: not snoozed twice")
    // The Chumby's own no is an answer, not a way that failed.
    b = Bench(); b.sendFails = { _ in ChumbyError.refused("held") }
    r = press(b, tie: tie)
    expect(r.a == nil && b.sent.count == 1 && b.said.isEmpty, "refused: not tried again")
    // The answer lost on its way back: looked at before anything is sent again.
    b = Bench(); b.sendFails = { $0 == 1 ? URLError(.networkConnectionLost) : nil }
    r = press(b, tie: tie)
    expect(r.a?.done == true && b.sent.count == 1 && b.looks == 1, "an answer lost on the way: found quiet, not sent twice")

    // The two ways, raced.
    func race(_ delays: [Double], _ ok: [Bool]) -> (route: Int?, took: Double) {
        final class Out: @unchecked Sendable { var r: Int? }
        let s = DispatchSemaphore(value: 0), out = Out(), t = Date()
        Task.detached {
            out.r = try? await RingReach.race(Array(delays.indices), headstart: 0.2) { i -> Int in
                try await Task.sleep(nanoseconds: UInt64(delays[i] * 1e9)); if !ok[i] { throw URLError(.timedOut) }; return i
            }.route
            s.signal()
        }
        s.wait()
        return (out.r, Date().timeIntervalSince(t))
    }
    expect(race([0.05, 0.05], [true, true]).route == 0, "the Mac's way answers first: the Chumby's own isn't asked")
    var x = race([3, 0.1], [true, true])
    expect(x.route == 1 && x.took < 1.5, "the Mac's way silent: the Chumby's own after the head start, not after a time-out")
    x = race([0.02, 0.1], [false, true])
    expect(x.route == 1 && x.took < 0.6, "the Mac's way failed: the other at once")
    expect(race([0.02, 0.02], [false, false]).route == nil && race([], []).route == nil, "neither: said so")
    // slow is not gone: it still wins if the other has nothing
    expect(race([0.5, 0.05], [true, false]).route == 0, "off the local network: the Mac's slow answer is waited for")

    // What the Mac is owed.
    var box = RingOutbox(); let n0 = now
    expect(box.owe("start", "a", now: n0) && !box.owe("start", "a", now: n0), "owed once")
    expect(box.due(n0) == ["start"], "due at once")
    box.sent("start", "a", took: false, now: n0)
    expect(box.due(n0).isEmpty && box.next == n0.addingTimeInterval(1), "failed: again in a second")
    box.sent("start", "a", took: false, now: n0.addingTimeInterval(1))
    expect(box.next == n0.addingTimeInterval(3), "then in two")
    box.kick(now: n0.addingTimeInterval(1.5))
    expect(box.due(n0.addingTimeInterval(1.5)) == ["start"], "the way may be back: at once")
    box.owe("start", "b", now: n0.addingTimeInterval(2))
    box.sent("start", "a", took: true, now: n0.addingTimeInterval(2))
    expect(box.owed["start"]?.stamp == "b", "a newer one is still owed when the older arrives")
    box.sent("start", "b", took: true, now: n0.addingTimeInterval(2))
    expect(box.next == nil && !box.owe("start", "b", now: n0.addingTimeInterval(3)), "told: nothing owed, and the same isn't told again")
    box.owe("card:1", "c", now: n0); box.drop("card:1")
    expect(box.next == nil, "a card that is gone needs no address")

    // The Mac's words, and what goes by them.
    let ringAt = 1_800_000_000.0, id = "chumby-ring", mine = "chumby-ring-\(Int(ringAt / 60))"
    func w(_ r: [String: Any]) -> RingTidy.Word? { RingTidy.word(r) }
    expect(w(["over": true, "at": ringAt, "stopped": true, "name": "Work"]) == .init(kind: .leaveNothing, at: ringAt), "stopped: nothing stays")
    expect(w(["over": true, "at": ringAt]) == .init(kind: .ended, at: ringAt), "over without him: the quiet line stays")
    expect(w(["over": true, "at": ringAt, "clear": true, "now": ["name": "Work", "snoozed": true, "at": ringAt]]) == .init(kind: .snoozed, at: ringAt), "snoozed on the Chumby: the card stays")
    expect(w(["name": "Work", "at": ringAt, "snoozed": false]) == nil, "ringing: nothing goes")
    expect(RingTidy.word(NSNull()) == .init(kind: .ended) && RingTidy.word(nil) == nil, "no ring at all; no word at all")
    let loud = RingTidy.notice(id: "x", info: ["alert": id, "ring": ["name": "Work", "at": ringAt]], ringID: id)!
    let planned = RingTidy.notice(id: mine, info: [:], ringID: id)!
    let quiet = RingTidy.notice(id: "y", info: ["alert": id, "ring": ["over": true, "at": ringAt]], ringID: id)!
    let next = RingTidy.notice(id: "z", info: ["alert": id, "ring": ["name": "Nap", "at": ringAt + 3600]], ringID: id)!
    expect(RingTidy.notice(id: "chumby-pin-3", info: ["alert": "chumby-pin-3"], ringID: id) == nil, "a pin's notice is no ring's")
    let stopped = w(["over": true, "at": ringAt, "stopped": true])!, ended = w(["over": true, "at": ringAt])!, snoozed = RingTidy.Word(kind: .snoozed, at: ringAt)
    expect([loud, planned, quiet].allSatisfy { RingTidy.takes($0, stopped, card: false) } && !RingTidy.takes(next, stopped, card: false), "stopped: every notice of that ring, and no other's")
    expect(RingTidy.takes(loud, ended, card: false) && RingTidy.takes(planned, ended, card: false) && !RingTidy.takes(quiet, ended, card: false), "over by itself: Alarm ringing goes, the ended line stays")
    expect(RingTidy.takes(quiet, snoozed, card: true) && !RingTidy.takes(quiet, snoozed, card: false) && RingTidy.takes(loud, snoozed, card: false), "a snooze: one place says so, the card if there is one")
    expect(RingTidy.ends(cardAt: ringAt, stopped) && RingTidy.ends(cardAt: ringAt - 86400, stopped) && !RingTidy.ends(cardAt: ringAt + 3600, stopped) && !RingTidy.ends(cardAt: ringAt, snoozed), "the card of that ring, or one left from an older; never a later one's, never at a snooze")
    let t = RingTidy.truth(["ring": ["over": true, "now": ["name": "Work", "snoozed": true, "until": ringAt + 540]]])
    if case .snoozed(_, let u)? = BackupPlan.signal(t, now: now) { expect(u.timeIntervalSince1970 == ringAt + 540, "the backup alarm moves to the snooze's end") } else { expect(false, "a snooze's word moves the backup alarm") }
    expect(RingTidy.stale(until: nil, now: n0) == n0.addingTimeInterval(180) && RingTidy.stale(until: n0.addingTimeInterval(540), now: n0) == n0.addingTimeInterval(720), "a card claims nothing three minutes past the last word")

    func warn(_ at: Double?) -> RingTidy.Notice? { RingTidy.notice(id: "chumby-backup", info: at.map { ["alert": "chumby-backup", "for": $0] } ?? ["alert": "chumby-backup"], ringID: id) }
    expect(RingTidy.takes(warn(ringAt)!, stopped, card: false) && RingTidy.takes(warn(ringAt)!, ended, card: false), "no backup set: old news once its ring is over")
    expect(!RingTidy.takes(warn(ringAt + 900)!, stopped, card: false) && warn(nil) == nil, "the next ring's warning stays, and one that names no ring")
    // 12-31: its alarm moved, deleted or skipped: that one notice, out of everything a phone could be showing
    let came = Date(timeIntervalSince1970: ringAt - 7200)
    let told: [(id: String, info: [AnyHashable: Any], came: Date)] = [
        ("chumby-backup", ["alert": "chumby-backup", "for": ringAt], came), ("later", ["alert": "chumby-backup", "for": ringAt + 900], came), ("none", ["alert": "chumby-backup"], came),
        (id, ["alert": id, "ring": ["at": ringAt], "for": ringAt], came), (id + "-\(Int(ringAt / 60))", ["alert": id, "ring": ["at": ringAt]], came), ("chumby-skip", ["alert": "chumby-skip", "for": ringAt], came), ("chumby-pin-1", ["pin": "1"], came)]
    func gone(_ w: Any?) -> [String] { RingTidy.gone(w, from: told) }
    expect(gone(["gone": "chumby-backup", "for": ringAt, "at": ringAt - 3600]) == ["chumby-backup"], "an alarm moved: the notice about its old time alone")
    expect(gone(["gone": "chumby-backup", "for": ringAt, "at": ringAt - 7300]).isEmpty, "held back by iOS: a notice that came after it was sent stays")
    expect(gone(["gone": "chumby-backup", "for": ringAt + 60, "at": ringAt - 3600]).isEmpty, "another time: nothing")
    expect(gone(["gone": "chumby-backup", "for": ringAt]).isEmpty, "not said when it was sent: nothing")
    expect(gone(["gone": id, "for": ringAt, "at": ringAt - 3600]).isEmpty && gone(["gone": "chumby-skip", "for": ringAt, "at": ringAt - 3600]).isEmpty, "a ring's notice is never taken this way, nor any other kind")
    expect(gone(["gone": "chumby-backup", "at": ringAt - 3600]).isEmpty && gone(["for": ringAt, "at": ringAt - 3600]).isEmpty && gone(nil).isEmpty && gone("chumby-backup").isEmpty, "half a word: nothing")

    // Two rings close together: what was the first's goes, the other's stays (a Stop that got through too late).
    let first = RingSend.Tie(name: "Work", at: ringAt)
    expect(RingSend.same(first, name: "Work", at: ringAt + 3) && !RingSend.same(first, name: "Nap", at: ringAt + 30) && !RingSend.same(first, name: "Work", at: ringAt + 540), "its card by name and minute, no other's")
    expect(RingOutcome.past.cardAfterStop.over == false && RingOutcome.past.cardAfterStop.problem == nil && RingOutcome.past.stopEnds.ringAgain, "too late for it: the card up now keeps its keys and says nothing")
    expect(RingPress.after(snooze: "Snoozing…") == nil && RingPress.after(snooze: "Stopping…") == "Stopping…" && RingPress.after(snooze: nil) == nil, "a Snooze's answer leaves a Stop pressed after it on the card")
    // Nothing planned is taken away in the seconds it is coming up.
    let m0 = Date(timeIntervalSince1970: ringAt)
    expect(RingSchedule.beginning([m0], lateBy: 3, now: m0.addingTimeInterval(1)) == m0.addingTimeInterval(4) && RingSchedule.beginning([m0], lateBy: 3, now: m0.addingTimeInterval(-1.5)) != nil, "a plan waits for a ring that is beginning")
    expect(RingSchedule.beginning([m0], lateBy: 3, now: m0.addingTimeInterval(4)) == nil && RingSchedule.beginning([m0], lateBy: 3, now: m0.addingTimeInterval(-30)) == nil && RingSchedule.at(RingSchedule.id(m0)) == m0, "and for no other")
    expect(RingSchedule.beginning([m0], lateBy: 11, now: m0.addingTimeInterval(6)) == m0.addingTimeInterval(12) && RingSchedule.beginning([m0], lateBy: 33, now: m0.addingTimeInterval(20)) == m0.addingTimeInterval(34), "however long after the minute it was planned to come up")

    // The page's last words.
    let nowS = ringAt + 60, d = Date(timeIntervalSince1970: nowS)
    let stopRow = RingEnd(t: nowS - 2, kind: "stop", name: "Calendar: Work"), played = RingEnd(t: nowS - 2, kind: "played", name: "Calendar: Work"), old = RingEnd(t: nowS - 86400, kind: "stop", name: "Calendar: Work")
    expect(RingEndWords.say([stopRow], name: "Work", stoppedHere: nil, now: d) == "Stopped on the Chumby", "stopped there")
    expect(RingEndWords.say([stopRow], name: "Work", stoppedHere: d.addingTimeInterval(-3), now: d) == "Stopped", "stopped here, by the card or Siri")
    expect(RingEndWords.say([played, old], name: "Work", stoppedHere: nil, now: d) == "It played to its end", "played out")
    expect(RingEndWords.say([old], name: "Work", stoppedHere: nil, now: d) == "The alarm is over", "not known yet: only what is")

    // A plan from the Mac's push.
    let from = n0.timeIntervalSince1970 + 300
    let p = BackupPlan.pushed(["at": from - 300, "from": from, "until": from + 86400, "escalate": [120, 300], "rings": [["at": from + 3600, "name": "Work", "sound": "Radio"]]])
    expect(p?.rings.count == 1 && p?.rings.first?.name == "Work", "the push's rings are read")
    let had = [BackupPlan.Ring(at: Date(timeIntervalSince1970: from + 7200), name: "Gone"), BackupPlan.Ring(at: Date(timeIntervalSince1970: from + 90000), name: "Later")]
    if let p { let m = BackupPlan.merged(kept: had, p); expect(m.map(\.name) == ["Work", "Later"], "they stand for the day they speak for; what is beyond stays") }
    expect(BackupPlan.pushed(["rings": []]) == nil && BackupPlan.pushed(nil) == nil, "a push with no time to it plans nothing")
}

section("a skip on its way, as shown")
do {
    let usual = alarm("Usual", "daily", "660")
    let pin = SkippedAlarm(name: "Usual", at: at(2026, 11, 11, 11).timeIntervalSince1970, when: "daily")
    // Undo sent, and a slow panel still reports the skip pinned.
    var late = state([usual]); late.skipped = pin
    expect(late.nextRing(after: now)?.at == at(2026, 11, 12, 11), "the reading alone names the ring after the skip")
    let asked: (skipped: SkippedAlarm?, until: Date) = (nil, now.addingTimeInterval(25))
    expect(late.withSkip(asked: asked, kept: nil, now: now).nextRing(after: now)?.at == at(2026, 11, 11, 11), "with the undo as asked, the card names the ring he just got back")
    expect(late.withSkip(asked: asked, kept: nil, now: now.addingTimeInterval(26)).skipped == pin, "once the wait is over the reading stands")
    var plain = state([usual])
    expect(plain.withSkip(asked: (pin, now.addingTimeInterval(10)), kept: nil, now: now).skipped == pin, "a skip as asked shows before the panel has it")
    // A skip held on screen while its one-off is removed goes with the one-off.
    let one = once(JustOnce.name(for: usual), at(2026, 11, 11, 11, 20))
    expect(state([usual, one]).withSkip(asked: nil, kept: pin, now: now).skipped == pin, "kept while the one-off is in the list")
    expect(plain.withSkip(asked: nil, kept: pin, now: now).skipped == nil, "and not a frame longer: the usual ring shows, not a skip")
    plain.skipped = nil
}

section("a week's schedule onto the calendar")
do {
    let sun = at(2026, 12, 27, 18), wed = at(2026, 12, 30, 22), thu = at(2026, 12, 31, 14), fri = at(2027, 1, 1, 18)
    expect(ShiftWeek.change(old: [], new: [sun, wed]) == ShiftWeek.Change(update: [:], remove: [], add: [0, 1]), "a first week is added")
    expect(ShiftWeek.change(old: [wed, sun], new: [sun, wed]) == ShiftWeek.Change(update: [0: 1, 1: 0], remove: [], add: []), "the same week again changes the same events, none new")
    expect(ShiftWeek.change(old: [sun, thu, fri], new: [sun, wed, fri]) == ShiftWeek.Change(update: [0: 0, 2: 2], remove: [1], add: [1]), "a shift taken off goes, a new one comes, the rest stay the same events")
    expect(ShiftWeek.change(old: [sun, sun], new: [sun]) == ShiftWeek.Change(update: [0: 0], remove: [1], add: []), "two on one start become one")
    let a = at(2026, 12, 27, 0).timeIntervalSince1970, b = at(2027, 1, 3, 0).timeIntervalSince1970
    expect(ShiftWeek.windows(week: [a, b], starts: [sun, fri]).count == 1, "the whole week is the schedule's")
    expect(ShiftWeek.windows(week: nil, starts: [sun, fri]).count == 2, "without a week, only its own days")
    expect(ShiftWeek.windows(week: [a, a + 86400 * 40], starts: [sun]).count == 1 && ShiftWeek.windows(week: [a, a + 86400 * 40], starts: [sun])[0].duration <= 90000, "a week that isn't one is not believed")
    expect(ShiftWeek.windows(week: [a, b], starts: [at(2027, 1, 4, 18)])[0].start == at(2027, 1, 4, 0), "nor one that doesn't hold its shifts")
    let m = at(2027, 3, 14, 0).timeIntervalSince1970
    expect(ShiftWeek.windows(week: [m, at(2027, 3, 21, 0).timeIntervalSince1970], starts: [at(2027, 3, 15, 18), at(2027, 3, 17, 18)]).count == 1, "the week the clocks change is a week")
    expect(ShiftWeek.said(shifts: 5, removed: 0) == "5 shifts in your Calendar.", "said plainly")
    expect(WakePlanner.shortTitle("Shift: Front desk / Evening lead") == "Front desk / Evening lead", "a shift is called by its role")
    expect(WakePlanner.shortTitle("Dentist: cleaning") == "Dentist: cleaning" && WakePlanner.shortTitle("Shift: ") == "Shift: " && WakePlanner.shortTitle("Shift") == "Shift", "any other title is left whole")
}

section("Day and Night: a press not taken (12-25)")
do {
    expect(NightPress.afterFailure(wasNight: true) == 1, "Dim or Dark refused while in night: still Night")
    expect(NightPress.afterFailure(wasNight: false) == 0, "Night refused by day: still Day")
}

section("A station's start whose answer was lost (12-25)")
do {
    expect(ChumbyAPI.sentThenLost(URLError(.timedOut)) && ChumbyAPI.sentThenLost(URLError(.networkConnectionLost)), "sent, no answer back: watched for, not called failed")
    expect(!ChumbyAPI.sentThenLost(URLError(.notConnectedToInternet)) && !ChumbyAPI.sentThenLost(URLError(.cannotConnectToHost)), "never sent: said at once")
    expect(!ChumbyAPI.sentThenLost(ChumbyError.refused("no")), "a refusal is a refusal")
}

section("one ring, one alarm screen on the phone (12-29)")
do {
    // A ring from its minute, a second at a time, by the very rules the app runs: the phone's alarms at +90 s, +5 min and the
    // repeats, the page as ChumbyModel.ringPage has it, the hold as ChumbyBackupAlarm.hold does it.
    struct Sim {
        let ring = at(2026, 11, 12, 14)
        var lanes: [[BackupPlan.Entry]] = []
        // `covered`: something else on the screen keeps the page from coming up (RingPresenter)
        var t = 0.0, front = false, came: Double?, sounds = true, pressing = false, pressedAt: Double?, reach = true, covered = false, heard: Double?
        var rule = RingOne.Page(), page = false, begun = false, up: UUID?, gone: Date?, both = 0, heardAt: [Double] = []
        init() {
            let leads: [TimeInterval] = [90, 300] + BackupPlan.againLeads
            lanes = leads.map { [BackupPlan.Entry(id: UUID(), ringAt: ring, name: "Work", fireAt: ring.addingTimeInterval($0), again: $0)] }
        }
        var clock: Date { ring.addingTimeInterval(t) }
        mutating func open() { front = true; came = t; begun = false }
        mutating func leave() { front = false }
        mutating func touch() { came = t; ask() }
        // Stop or Snooze on the page or on Home (ChumbyModel.ringPressedHere)
        mutating func press() {
            pressing = true; pressedAt = t; touch()
            if let r = RingOne.stopPressed(lanes, now: clock) { lanes = r.map(\.entries); if let u = up, !lanes.contains(where: { $0.contains { $0.id == u } }) { up = nil } }
        }
        mutating func stopAlarm() { if let u = up { lanes = lanes.map { $0.filter { $0.id != u } }; up = nil; gone = clock } }
        // a reading (none while a press is on its way), then what is asked at it, at the alarm's coming and at a touch
        mutating func look() {
            if front, reach, !pressing { heard = t; if !sounds { rule.quiet(); page = false; return } }
            if (front && reach) || pressing { ask() }
        }
        mutating func ask() {
            guard sounds, heard != nil || page else { return }
            let here = front && RingOne.here(came: came.map { ring.addingTimeInterval($0) } ?? .distantPast, now: clock), word = heard.map { ring.addingTimeInterval($0) }
            let his = rule.has(RingOne.his(here: here, heard: word, pressed: pressing ? pressedAt.map { ring.addingTimeInterval($0) } : nil, now: clock), alarmUp: up != nil, came: came.map { ring.addingTimeInterval($0) } ?? .distantPast, now: clock)
            page = rule.sounding(up: page, begins: !begun, front: front, his: his, alarmUp: up != nil, alarmGone: gone, pressing: pressing, now: clock)
            if front { begun = true }
            if his, RingOne.holds(front: front, page: page && !covered, here: here, heard: word, now: clock), let r = RingOne.held(lanes, now: clock) {
                lanes = r.map(\.entries); up = nil
            }
        }
        mutating func run(to end: Double) {
            while t < end {
                t += 1
                if let e = lanes.flatMap({ $0 }).first(where: { $0.fireAt == clock }) { up = e.id; heardAt.append(t); ask() }
                if Int(t) % 2 == 0 { look() }
                if page && front && !covered && up != nil { both += 1 }
            }
        }
    }
    // The phone locked, or another app in front: the alarm at 90 s, as ever, and no page.
    var s = Sim(); s.run(to: 120)
    expect(s.heardAt == [90] && !s.page, "locked: the iPhone's alarm at 90 s, and nothing else")
    // His Stop on it, and the app open a second later while the Chumby still answers: no page asks again.
    s.stopAlarm(); s.pressing = true; s.t += 1; s.open(); s.run(to: 126)
    expect(!s.page, "stopped on the iPhone's alarm, the app opened: nothing asks him to stop it again")
    s.sounds = false; s.pressing = false; s.run(to: 140)
    expect(!s.page, "nor once the Chumby has stopped")
    // That Stop not landing: the page is the one, a moment later.
    s = Sim(); s.run(to: 100); s.stopAlarm(); s.pressing = true; s.open(); s.run(to: 108); s.pressing = false; s.run(to: 112)
    expect(s.page && s.up == nil, "a Stop that didn't land: the page comes up, with the keys")
    // Before the app has word of the press, the alarm just gone is enough to wait.
    s = Sim(); s.run(to: 100); s.stopAlarm(); s.open(); s.run(to: 103)
    expect(!s.page, "the alarm only just taken down: the page waits for the press")
    // The app opened at 20 s and in his hand: its page alone, the alarm kept ahead, then heard within a minute of three.
    s = Sim(); s.run(to: 20); s.open(); s.run(to: 199)
    expect(s.page && s.heardAt.isEmpty && s.both == 0, "the app in his hand: its page alone")
    s.run(to: 270)
    expect(s.heardAt.count == 1 && s.heardAt[0] <= 260 && !s.page, "three minutes with no sign of him: the alarm sounds within the next, and the page gives way")
    // Left open on the table before the ring: no sign of him, so nothing waits.
    s = Sim(); s.front = true; s.came = -600; s.run(to: 89)
    expect(s.page, "an app left open shows its page")
    s.run(to: 95)
    expect(s.heardAt == [90] && !s.page && s.both == 0, "and the alarm sounds at 90 s all the same, in the page's place")
    // Out of reach, Home's card keeps its Stop while that ring, or an alarm for it, can still sound (12-31).
    expect(RingOne.stopKept(seen: at(2026, 11, 12, 14), now: at(2026, 11, 12, 14).addingTimeInterval(20)) && RingOne.stopKept(seen: at(2026, 11, 12, 14), now: at(2026, 11, 12, 14).addingTimeInterval(3600)), "the last repeat, an hour in, still has its Stop")
    expect(!RingOne.stopKept(seen: at(2026, 11, 12, 14), now: at(2026, 11, 12, 14).addingTimeInterval(4000)) && !RingOne.stopKept(seen: nil, now: at(2026, 11, 12, 14)), "a ring heard of longer ago has none")
    // Locked or ended while the page held it: it rings within the minute.
    s = Sim(); s.run(to: 60); s.open(); s.run(to: 100); s.leave(); s.run(to: 170)
    expect(s.heardAt.count == 1 && s.heardAt[0] <= 160, "the phone put down: the alarm within a minute")
    expect(!s.page, "and the page isn't waiting behind it")
    // The Chumby out of reach: the page can't know, so nothing holds the alarm.
    s = Sim(); s.run(to: 20); s.open(); s.run(to: 40); s.reach = false; s.run(to: 95)
    expect(s.heardAt == [90] && !s.page && s.both == 0, "no word of the Chumby: the alarm at its time, in the page's place")
    // It comes back while that alarm sounds, nobody touching: a sounding alarm ends only by a press (12-31).
    s.reach = true; s.run(to: 179)
    expect(!s.page && s.up != nil && s.heardAt == [90] && s.both == 0, "heard from again, no touch: the alarm sounds on, and no page comes")
    var touched = s; touched.touch(); touched.run(to: 184)
    expect(touched.page && touched.up == nil && touched.both <= 1 && touched.lanes[0].first?.held == true, "a touch then: the page has it back, the alarm a minute ahead")
    touched.leave(); touched.run(to: 260); expect(touched.heardAt.count == 2, "which rings if he goes")
    var opened = s; opened.leave(); opened.run(to: 185); expect(opened.up != nil, "the app left: it sounds on"); opened.open(); opened.run(to: 190)
    expect(opened.page && opened.up == nil, "and opening the app is a press too")
    var keyed = s; keyed.press(); keyed.run(to: 182)
    expect(keyed.up == nil && keyed.both == 0, "a key in the app too")
    // Touched while still out of reach, and heard from only much later: that touch isn't one for then.
    s = Sim(); s.run(to: 20); s.open(); s.run(to: 40); s.reach = false; s.run(to: 100); s.touch(); s.run(to: 102)
    expect(!s.page && s.up != nil, "a touch with nothing answering takes nothing down")
    s.run(to: 130); s.reach = true; s.run(to: 150)
    expect(!s.page && s.up != nil, "nor does the Chumby coming back half a minute after it")
    // The page slow to come up over the alarm (a busy phone): it keeps what the touch gave it.
    s = Sim(); s.front = true; s.came = -600; s.run(to: 100); s.covered = true; s.touch(); s.run(to: 125)
    expect(s.page && s.up != nil, "touched, and the page takes 25 s: the alarm sounds until it is there")
    s.covered = false; s.run(to: 128); expect(s.page && s.up == nil, "then the page has it")
    // Stop or Snooze pressed on the Chumby itself, its own notes say so: every alarm of that ring here goes, the sounding one too.
    do {
        let w = at(2026, 11, 12, 14), now = w.addingTimeInterval(150)
        let l = ([90.0, 300] + BackupPlan.againLeads).map { [BackupPlan.Entry(id: UUID(), ringAt: w, name: "Work", fireAt: w.addingTimeInterval($0), again: $0)] }
        func ends(_ e: RingEnd) -> [BackupPlan.Result] { l.enumerated().map { i, x in i < 2 ? BackupPlan.afterEnds(x, ends: [e], now: now, delay: i == 1 ? 4 : 0) : BackupPlan.againFromEnds(x, ends: [e], now: now) } }
        let stop = ends(RingEnd(t: now.timeIntervalSince1970 - 2, kind: "stop", name: "Work", until: nil))
        expect(stop.flatMap(\.entries).isEmpty && stop.flatMap(\.cancel).contains(l[0][0]), "Stop on the Chumby: the sounding alarm goes, and every one to come")
        let until = now.addingTimeInterval(540), snooze = ends(RingEnd(t: now.timeIntervalSince1970 - 2, kind: "snooze", name: "Work", until: until.timeIntervalSince1970))
        expect(snooze.flatMap(\.cancel).contains(l[0][0]) && !snooze.flatMap(\.entries).isEmpty && snooze.flatMap(\.entries).allSatisfy { $0.fireAt > until }, "Snooze on the Chumby: the sounding one goes, the rest wait for its end")
    }
    // Any touch in the app is a sign of him, not only opening it.
    s = Sim(); s.front = true; s.came = -600; s.run(to: 40); s.touch(); s.run(to: 200)
    expect(s.page && s.heardAt.isEmpty, "an app left open, then touched: its page alone")
    // Stop pressed at 80 s and 40 s on its way (nothing is read meanwhile): the alarm doesn't come over "Stopping…".
    s = Sim(); s.run(to: 20); s.open(); s.run(to: 80); s.press(); s.run(to: 120)
    expect(s.page && s.heardAt.isEmpty, "a press on its way: the alarm waits for it")
    s.pressing = false; s.reach = false; s.run(to: 400)
    expect(s.heardAt == [300] && !s.page && s.both == 0, "and one that failed, the Chumby out of reach: the ring's next alarm at its own time")
    // The Chumby out of reach: Stop on the page is tried for five minutes. Exactly one more alarm comes, the ring's next at its own time
    // (within a minute when that was half a minute off), however often he touches the page; a Stop on that one, and none is left.
    for reachTo in [30.0, 85, 170, 310] { for wait in [6.0, 12, 25, 45, 70] { for touches in [false, true] {
        s = Sim(); s.run(to: 20); s.open(); s.run(to: reachTo); s.reach = false; s.run(to: reachTo + wait)
        guard s.up == nil else { continue }
        s.press(); let p = s.t, before = s.heardAt.count
        let own = ([90.0, 300] + BackupPlan.againLeads).first { $0 > p }!, due = own <= p + 30 ? p + 60 : own
        while s.t < due + 40 { s.run(to: s.t + 7); if touches, s.page { s.touch() } }
        let came = Array(s.heardAt.dropFirst(before))
        expect(came == [due], "Stop at \(Int(p)) s, unheard since \(Int(reachTo)): one alarm at \(Int(due)): \(came.map { Int($0) })")
        s.stopAlarm(); s.press(); s.run(to: 4000)
        expect(s.heardAt.count == before + 1 && s.both == 0, "stopped, that was the last: \(s.heardAt.dropFirst(before + 1).map { Int($0) }), \(s.both) s of both")
    } } }
    // The page meant to be up but kept from the screen: nothing waits for it.
    s = Sim(); s.covered = true; s.run(to: 20); s.open(); s.run(to: 95)
    expect(s.heardAt == [90], "the page can't come up: the alarm at its time")
    // The app opened under the sounding alarm: the page takes the ring and the alarm is set again, not dropped.
    s = Sim(); s.run(to: 100); s.open(); s.run(to: 104)
    expect(s.page && s.up == nil && s.lanes[0].first?.fireAt == s.ring.addingTimeInterval(162), "opened under the alarm: the page, and the alarm a minute on")
    s.leave(); s.run(to: 170); expect(s.heardAt == [90, 162], "which rings if he goes")

    let w = at(2026, 11, 12, 14), held = [BackupPlan.Entry(id: UUID(), ringAt: w, name: "Work", fireAt: w.addingTimeInterval(320), again: 90, held: true)]
    let main = [BackupPlan.Entry(id: UUID(), ringAt: w, name: "Work", fireAt: w.addingTimeInterval(300), again: 60)], t = w.addingTimeInterval(295)
    let r = RingOne.held([held, main], now: t)
    expect(r?[0].entries.isEmpty == true && r?[1].add.first?.fireAt == t.addingTimeInterval(60) && r?[1].cancel == main, "two due together: one is kept, the later of the plan")
    do {
    // 12-30, on film: two within a minute of each other are one from the first time they are kept ahead
    func one(_ ring: Date, _ s: Double, _ n: String = "Work") -> BackupPlan.Entry { BackupPlan.Entry(id: UUID(), ringAt: ring, name: n, fireAt: ring.addingTimeInterval(s)) }
    let close = [[one(w, 90)], [one(w, 120)], [one(w, 900)]]
    let first = RingOne.held(close, now: w.addingTimeInterval(60))
    expect(first?.flatMap(\.entries).map(\.fireAt) == [w.addingTimeInterval(120), w.addingTimeInterval(900)], "at +90 and +120 s: one is kept ahead, the later ones where they were")
    let next = RingOne.held(first!.map(\.entries), now: w.addingTimeInterval(91))
    expect(next?.flatMap(\.add).count == 1 && next?.flatMap(\.entries).count == 2, "and one it stays")
    // two rings: the one kept is the latest ring's, whichever lane it is in
    let second = w.addingTimeInterval(200), two = [[one(second, 90, "Second")], [one(w, 300)]]
    let kept2 = RingOne.held(two, now: w.addingTimeInterval(275))
    expect(kept2?.flatMap(\.entries).map(\.name) == ["Second"], "two rings' alarms together: the one kept is the one ringing now's")
    // his Stop with a second one sounding behind, or about to: nothing comes up while the Chumby answers, and one is still set
    let up = [[one(w, 90)], [one(w, 120)], [one(w, 900)]], p = w.addingTimeInterval(130)
    let q = RingOne.pressed(up, sounding: [up[1][0].id], now: p)
    expect(q?.flatMap(\.entries).map(\.fireAt) == [w.addingTimeInterval(190), w.addingTimeInterval(900)] && q?.flatMap(\.cancel).contains(up[1][0]) == true, "Stop with another sounding behind it: that one goes a minute ahead")
    expect(RingOne.pressed(up, sounding: [], now: w.addingTimeInterval(88))?.flatMap(\.entries).first?.fireAt == w.addingTimeInterval(148), "Stop two seconds before one is due: it waits for the answer")
    expect(BackupPlan.stopped(q!.map(\.entries) + [[]], now: p.addingTimeInterval(3), name: "Work").flatMap(\.entries).isEmpty, "and confirmed, all of them go")
    expect(RingOne.pressed([up[0], [], up[2]], sounding: [], now: p) == nil, "Stop on the only one: no new one is set")
    expect(RingOne.pressed([[one(w.addingTimeInterval(3600), 90)]], sounding: [], now: p) == nil, "never a ring still to come")
    // gate, 12-30: the Chumby not answering, his Stop on the iPhone's alarm, and iOS's word of it late, at every one
    do {
        func flat(_ r: [BackupPlan.Result]) -> [BackupPlan.Entry] { r.flatMap(\.entries) }
        let solo = [[one(w, 90)], [one(w, 300)], [one(w, 900)]], a = solo[0][0], late = w.addingTimeInterval(95)
        expect(RingOne.pressed(solo, sounding: [a.id], alarm: a.id.uuidString, now: late) == nil, "the one he stopped, still listed as sounding: not set again")
        expect(RingOne.pressed(solo, sounding: [a.id], alarm: "", now: late) == nil, "nor when it doesn't say which it was, and only one had begun")
        expect(RingOne.pressed(solo, sounding: [a.id], now: late)?.flatMap(\.add).map(\.fireAt) == [late.addingTimeInterval(60)], "Stop on the card with it still up: it waits for the answer")
        // both up, the word late: the one behind goes ahead, once, and stays his to stop
        let two = [[one(w, 90)], [one(w, 120)], [one(w, 900)]], t0 = w.addingTimeInterval(125)
        for named in [true, false] {
            var l = two, ios = Set([two[0][0].id, two[1][0].id]), comes: [Date] = [], t = t0, on = two[0][0].id
            for _ in 0..<6 {
                if let r = RingOne.pressed(l, sounding: ios, alarm: named ? on.uuidString : "", now: t) {
                    l = r.map(\.entries); ios.subtract(r.flatMap(\.cancel).map(\.id))
                    comes += r.flatMap(\.add).map(\.fireAt)
                    if let n = r.flatMap(\.add).first { ios.insert(n.id); on = n.id }
                }
                t = t.addingTimeInterval(62)
            }
            expect(comes == [t0.addingTimeInterval(60)], "six Stops, none answered: one alarm more, once (\(named ? "named" : "not named")): \(comes.count)")
            expect(flat(l.map { BackupPlan.Result(entries: $0, cancel: [], add: []) }).contains { $0.fireAt == w.addingTimeInterval(900) }, "and the one nobody stopped keeps its time")
        }
        // the one he stopped stays in the lists, so a Stop confirmed later ends the ring
        let r = RingOne.pressed(two, sounding: [two[1][0].id], alarm: two[0][0].id.uuidString, now: t0)
        expect(r?[0].entries == two[0] && r?.flatMap(\.cancel) == two[1] && r?[1].add.first?.waited == true, "one down, one behind it: only the one behind moves")
        expect(BackupPlan.stopped(r!.map(\.entries) + [[]], now: t0.addingTimeInterval(30), name: "Work").flatMap(\.entries).isEmpty, "confirmed: all go")
        // put ahead once already, the next due in seconds: nobody has stopped that one, so it comes at its time
        let soon = [[BackupPlan.Entry(id: UUID(), ringAt: w, name: "Work", fireAt: w.addingTimeInterval(280), waited: true)], [one(w, 300)], []]
        expect(RingOne.pressed(soon, sounding: [soon[0][0].id], alarm: soon[0][0].id.uuidString, now: w.addingTimeInterval(285)) == nil, "the second backup, its own time, is left to ring")
        // kept ahead by the page since: still once
        let paged = RingOne.held(soon, now: w.addingTimeInterval(285))!
        expect(flat(paged).count == 1 && flat(paged)[0].waited == true, "and the page keeping it ahead doesn't begin the count again")
        // another ring is another matter
        let next = w.addingTimeInterval(600), other = [soon[0], [], [one(next, 90, "Second"), one(next, 120, "Second")]]
        let q2 = RingOne.pressed(other, sounding: [other[2][0].id, other[2][1].id], alarm: other[2][0].id.uuidString, now: next.addingTimeInterval(125))
        expect(q2?.flatMap(\.add).map(\.name) == ["Second"] && q2?[0].entries == soon[0], "the next ring has its own once")
    }
    // 12-30: alarms iOS has lost are set again, those of a ring under way are not
    let tomorrow = w.addingTimeInterval(86400), later = BackupPlan.Ring(at: tomorrow, name: "Work")
    let whole = BackupPlan.reconcile(kept: [], wanted: [later], delay: 2, now: w).entries
    let again2 = BackupPlan.reconcile(kept: whole, wanted: [later], delay: 2, now: w, listed: [])
    expect(again2.add.map(\.fireAt) == whole.map(\.fireAt) && again2.entries == again2.add, "held by the app, not by iOS: set again")
    expect(again2.cancel == whole && again2.add[0].id != whole[0].id, "and the old one is called off, so a slow list never leaves two")
    let fine = BackupPlan.reconcile(kept: whole, wanted: [later], delay: 2, now: w, listed: whole.map(\.id))
    expect(fine.add.isEmpty && fine.cancel.isEmpty && fine.entries == whole, "held by both: left alone")
    let unsaid = BackupPlan.reconcile(kept: whole, wanted: [later], delay: 2, now: w, listed: nil)
    expect(unsaid.add.isEmpty && unsaid.cancel.isEmpty, "iOS not saying: left alone")
    let begun = [one(w, 90)], sounds = BackupPlan.reconcile(kept: begun, wanted: [], delay: 2, now: w.addingTimeInterval(100), listed: [])
    expect(sounds.add.isEmpty && sounds.cancel.isEmpty && sounds.entries == begun, "a ring under way, its alarm sounding or stopped: never touched")
    let part = [one(tomorrow, 90), one(tomorrow.addingTimeInterval(3600), 90, "Other")]
    let some = BackupPlan.lost(part, listed: [part[0].id], now: w)
    expect(some == [part[1]], "only the ones missing")
    // his 12-30, after a save and after a skip: 26 kept and 7 listed, then a ring moved, then one skipped. Every lane's pass
    // sets all that iOS lacks, whichever ring changed, and what is told never passes over the nearest one missing.
    do {
        typealias Lanes = [[BackupPlan.Entry]]
        let day = 86400.0, n = w.addingTimeInterval(-3600)
        func pass(_ kept: Lanes, _ rings: [BackupPlan.Ring], _ ios: inout Set<UUID>) -> Lanes {
            let listed = Array(ios)
            return kept.indices.map { i in
                let want = i == 0 ? BackupPlan.earlyRings(rings) : i == 1 ? rings : BackupPlan.againRings(rings, slot: i - 2, now: n)
                let r = BackupPlan.reconcile(kept: kept[i], wanted: want, delay: i == 1 ? 1 : 0, now: n, listed: listed)
                ios.formUnion(r.add.map(\.id)); ios.subtract(r.cancel.map(\.id))
                return r.entries
            }
        }
        func told(_ l: Lanes, _ ios: Set<UUID>) -> String {
            BackupPlan.report(primary: l[1], early: l[0], again: l.dropFirst(2).flatMap { $0 }, live: Array(ios), auth: "authorized", failures: [], now: n, clock: { "+\(Int($0.timeIntervalSince(w)))" })["summary"] as? String ?? ""
        }
        func ring(_ s: Double) -> BackupPlan.Ring { BackupPlan.Ring(at: w.addingTimeInterval(s), name: "Work", lead: 240) }
        let week = (0..<6).map { ring(Double($0) * day) }, blank = Lanes(repeating: [], count: 2 + BackupPlan.againLeads.count)
        for (what, rings) in [("nothing changed", week), ("a ring moved", [ring(1200)] + week.dropFirst()), ("a ring skipped", Array(week.dropFirst()))] {
            var ios = Set<UUID>()
            let kept = pass(blank, week, &ios)
            expect(Set(kept.flatMap { $0 }.map(\.id)) == ios && told(kept, ios) == "backup armed for +90", "\(what): all set to begin with: \(told(kept, ios))")
            // only the third ring's alarms left
            ios = Set(kept.flatMap { $0 }.filter { $0.ringAt == week[2].at }.map(\.id))
            expect(told(kept, ios) == "backup FAILED: +90 not listed by AlarmManager, next armed +\(Int(2 * day) + 90)", "\(what): the nearest one missing is a failure, by its time: \(told(kept, ios))")
            let after = pass(kept, rings, &ios), held = after.flatMap { $0 }
            expect(Set(held.map(\.id)) == ios && held.count == ios.count, "\(what): one pass, and iOS has every one that is held")
            expect(Set(held.map(\.ringAt)) == Set(rings.map(\.at)) && Set(held.map(\.fireAt)).count == held.count, "\(what): each ring has its own, each once")
            expect(told(after, ios) == "backup armed for +\(Int(rings[0].at.timeIntervalSince(w)) + 90)", "\(what): then armed for the nearest: \(told(after, ios))")
            var once = ios
            expect(pass(after, rings, &once) == after && once == ios, "\(what): and the next pass changes nothing")
        }
        var ios = Set<UUID>()
        let kept = pass(blank, week, &ios), all = kept.flatMap { $0 }
        // the same said in the app, on the switch's own line
        expect(BackupPlan.firstMissing(all, listed: Array(ios), now: n) == nil, "all there: the next one is said")
        expect(BackupPlan.firstMissing(all, listed: [], now: n) == w.addingTimeInterval(90), "none there: the first one's time")
        expect(BackupPlan.firstMissing(all.filter { $0.ringAt > w }, refused: [w.addingTimeInterval(90)], listed: Array(ios), now: n) == w.addingTimeInterval(90), "iOS refused the first: its time too")
        expect(BackupPlan.firstMissing(all, listed: nil, now: n) == nil, "iOS not saying: nothing is claimed missing")
        ios.remove(kept[1][0].id)
        expect(told(kept, ios) == "backup armed for +90; 1 not listed, first +300", "the first there, the second missing: both said: \(told(kept, ios))")
    }
    // who counts as him: the app opened, never the alarm over it
    var door = RingOne.Door()
    expect(door.active(), "launched: he opened it")
    expect(!door.active() && !door.active(), "active again without having left (the iPhone's alarm over it, Control Center): not him")
    door.left()
    expect(door.active() && !door.active(), "back from the background: he opened it, once")
    // his Stop, as it is pressed: one of the ring's alarms stays, at its own time, from every door (Ruling 14)
    do {
        let leads: [TimeInterval] = [90, 300] + BackupPlan.againLeads, day = w.addingTimeInterval(86400)
        func fresh() -> [[BackupPlan.Entry]] { leads.map { [one(w, $0), one(day, $0)] } }
        func s(_ d: Double) -> Date { w.addingTimeInterval(d) }
        func left(_ l: [[BackupPlan.Entry]], _ now: Date) -> [Double] { l.flatMap { $0 }.filter { $0.ringAt == w && $0.fireAt > now }.map { $0.fireAt.timeIntervalSince(w) } }
        func stop(_ l: inout [[BackupPlan.Entry]], _ now: Double, alarm: String? = nil) -> [BackupPlan.Entry] {
            guard let r = RingOne.stopPressed(l, alarm: alarm, now: s(now)) else { return [] }
            l = r.map(\.entries); return r.flatMap(\.cancel)
        }
        // the page, Home's card and the alarm's own Stop, 100 s in with the first one up: the same one stays
        var page = fresh(), alarm = fresh(); let up = alarm[0][0]
        let gone = stop(&page, 100)
        _ = stop(&alarm, 100, alarm: up.id.uuidString)
        expect(left(page, s(100)) == [300] && left(alarm, s(100)) == [300] && gone.count == 6, "a Stop at 100 s, from each door: the +5 min one stays, alone")
        expect(alarm[0].contains(up) && !page[0].contains { $0.ringAt == w }, "the one he stopped is left to iOS; from the page it is taken down")
        expect(page.flatMap { $0 }.filter { $0.ringAt == day }.count == 7, "tomorrow's all stay")
        // again before it comes: nothing changes; as it sounds: none is left, from any door
        expect(RingOne.stopPressed(page, now: s(130)) == nil && RingOne.stopPressed(alarm, alarm: up.id.uuidString, now: s(130)) == nil, "a second press before then changes nothing")
        var c = page; _ = stop(&c, 310); expect(left(c, s(310)).isEmpty && !c.contains { $0.contains { $0.ringAt == w } }, "Stop on the page as it sounds: none left")
        let last = alarm[1].first { $0.ringAt == w }!
        _ = stop(&alarm, 310, alarm: last.id.uuidString); expect(left(alarm, s(310)).isEmpty, "on the alarm itself: none left")
        // confirmed meanwhile: it goes too
        expect(!BackupPlan.stopped(page + [[]], now: s(140), name: "Work").flatMap(\.entries).contains { $0.ringAt == w }, "the kept Stop lands: none left")
        // past the second: the next repeat; past all of them: nothing
        c = fresh(); _ = stop(&c, 400); expect(left(c, s(400)) == [BackupPlan.againLeads[0]], "past the +5 min one: the next repeat, alone")
        c = fresh(); expect(stop(&c, 3650).count == 7 && left(c, s(3650)).isEmpty, "past the last: none")
        // held by the page: it goes, unless it is the last
        c = RingOne.held(fresh(), now: s(70))!.map(\.entries); expect(left(c, s(70)).first == 130, "held to +130")
        _ = stop(&c, 80); expect(left(c, s(80)) == [300], "held ahead, then Stop: the extra one goes, the ring's own stays")
        c = [[], [one(w, 300)]]; c = RingOne.held(c, now: s(290))!.map(\.entries)
        _ = stop(&c, 300); expect(left(c, s(300)) == [350], "the only one left, held: it stays, at the time it had")
        _ = stop(&c, 355); expect(left(c, s(355)).isEmpty, "and stopped as it sounds, none")
        // due in seconds: it waits for the answer, once
        c = fresh(); let quick = stop(&c, 298)
        expect(left(c, s(298)) == [358] && quick.count == 7, "two seconds before one: that one a minute on, and no other")
        expect(RingOne.stopPressed(c, now: s(340)) == nil, "pressed again: not put off again")
        expect(!BackupPlan.stopped(c, now: s(301), name: "Work").flatMap(\.entries).contains { $0.ringAt == w }, "answered in time: it never comes")
        expect(RingOne.stopPressed(fresh(), now: s(-60)) == nil, "never a ring still to come")
        // its title, once no way is found: set again at the same time, the old one called off after
        let t = RingOne.reworded(page, title: RingOne.unreached, now: s(110))
        expect(t?.lane == 1 && t?.result.add.first?.fireAt == s(300) && t?.result.add.first?.title == RingOne.unreached && t?.result.cancel.map(\.fireAt) == [s(300)] && t?.result.entries.count == 2, "the one that stays says why it comes, at its own time")
        var told = page; told[1] = t!.result.entries
        expect(RingOne.reworded(told, title: RingOne.unreached, now: s(120)) == nil && RingOne.stopPressed(told, now: s(120)) == nil && RingOne.reworded(page, title: RingOne.unreached, now: s(295)) == nil && RingOne.reworded(fresh(), title: RingOne.unreached, now: s(110)) == nil, "once; not in its last seconds; never without a Stop")
        // the Chumby reached after all, and ringing on: that is what it says; which words for which end
        expect(RingOne.reworded(told, title: RingOne.wentOn, now: s(130))?.result.add.first?.title == RingOne.wentOn, "reached later and still ringing: the other words")
        expect(RingOne.title(.failed(RingSend.cantStop)) == RingOne.unreached && RingOne.title(.failed("It’s still ringing.")) == RingOne.wentOn, "no way: can't reach; answered and went on: didn't stop")
        expect(RingOne.title(.unconfirmed) == nil && RingOne.title(.confirmed(until: nil)) == nil && RingOne.title(.nothingRinging) == nil && RingOne.title(.past) == nil, "not known, or over: no words of its own")
        let rangOn = RingOutcome.failed("It’s still ringing.")
        expect(RingOne.notice(rangOn, front: false, locked: false, card: true)?.title == "Chumby didn’t stop" && RingOne.notice(rangOn, front: false, locked: false, card: true)?.body == "Try again.", "another app in front, answered and rang on: a notice")
        expect(RingOne.notice(rangOn, front: true, locked: false, card: true) == nil && RingOne.notice(rangOn, front: false, locked: true, card: true) == nil, "the open app, or the card on a locked phone, says it: no notice")
        expect(RingOne.notice(rangOn, front: false, locked: true, card: false) != nil, "locked with no card: the notice")
        expect(RingOne.notice(.failed(RingSend.cantStop), front: false, locked: false, card: true) == nil && RingOne.notice(.confirmed(until: nil), front: false, locked: false, card: false) == nil && RingOne.notice(.unconfirmed, front: false, locked: false, card: false) == nil, "nothing answered, stopped, or not known: not this notice")
        func note(_ stop: Bool = false, _ snooze: Bool = false, _ gaveUp: Bool = false, _ failed: String? = nil) -> String? { RingOne.note(stopping: stop, snoozing: snooze, gaveUp: gaveUp, failed: failed) }
        expect(note() == nil && note(true, false, false, RingSend.cantStop) == "Or stop it\non the Chumby." && note(false, true, false, RingSend.cantSnooze) == "Or snooze it\non the Chumby.", "out of reach, a press on its way: do it there")
        expect(note(false, false, false, RingSend.cantSnooze) == "Couldn’t\nsnooze it." && note(false, false, false, "Didn’t snooze. No answer") == "Couldn’t\nsnooze it." && note(false, false, false, "Didn’t stop. It’s still ringing.") == "Didn’t stop.\nTry again." && note(false, false, true) == "Couldn’t stop it.\nTry again.", "failed: the press he made, never the other one")
        // planned again, it is left as it is; a Snooze begins afresh
        let again = BackupPlan.reconcile(kept: told[1], wanted: [BackupPlan.Ring(at: day, name: "Work", lead: 240, leadAgain: 60)], delay: 1, now: s(130))
        expect(again.entries.contains { $0.ringAt == w && $0.title == RingOne.unreached && $0.last == true }, "planning again keeps it, title and all")
        let z = BackupPlan.snoozed(told[1], now: s(130), name: "Work", until: s(600), delay: 1).add.first
        expect(z != nil && z?.last == nil && z?.title == nil, "snoozed after all: a ring like any other")
    }
    // the ringing page's octopus: his clock stops once he is at rest, and he is off again at the next ring
    do {
        let o = OctoRattle(); var t = 100.0, m = o.step(t, on: true)
        for _ in 0..<60 { t += 1.0 / 60; m = o.step(t, on: true) }
        expect(m.amp > 0.98, "ringing: he rattles")
        var n = 0.0; while n < OctoRattle.settles { t += 1.0 / 60; n += 1.0 / 60; m = o.step(t, on: false) }
        let rest = m
        for _ in 0..<60 { t += 1.0 / 60; m = o.step(t, on: false) }
        expect(rest.amp == 0 && m == rest, "quiet: at rest by the time his clock stops, and nothing would have changed after")
        t += 120; m = o.step(t, on: true); expect(m.amp > 0 && m.amp < 0.3, "two minutes on it rings again: he starts from rest, with no jump: \(m.amp)")
        for _ in 0..<60 { t += 1.0 / 60; m = o.step(t, on: true) }; expect(m.amp > 0.98, "and rattles")
    }
    // iOS's late word of one taken away
    let x = UUID(), y = UUID()
    expect(RingOne.stillThere(x, listed: [x, y]) && !RingOne.stillThere(x, listed: [y]) && RingOne.stillThere(x, listed: nil), "refused: there while iOS lists it, or doesn't say")
    expect(RingOne.sounding([x], taken: [x]).isEmpty && RingOne.sounding([x, y], taken: [x]) == [y], "one taken away is not sounding, whatever iOS still tells")
    }
    expect(RingOne.held([held, main], now: w.addingTimeInterval(200)) == nil, "nothing due: nothing is touched")
    expect(RingOne.held([[BackupPlan.Entry(id: UUID(), ringAt: w.addingTimeInterval(3600), name: "Next", fireAt: w.addingTimeInterval(3690))]], now: w) == nil, "never a ring still to come")
    let kept = r![1].entries, again = BackupPlan.reconcile(kept: kept, wanted: [], delay: 1, now: t)
    expect(again.entries == kept && again.cancel.isEmpty, "planning again leaves a held one where it is")
    // Two alarms three minutes apart: the first rung over by the second, then the second stopped at 3:30.
    let a = w, b = w.addingTimeInterval(180), at330 = w.addingTimeInterval(210)
    func set(_ d: Date, _ n: String, _ lead: TimeInterval) -> BackupPlan.Entry { BackupPlan.Entry(id: UUID(), ringAt: d, name: n, fireAt: d.addingTimeInterval(lead), again: lead == 300 ? 60 : lead) }
    let two = [90, 300, 900].map { [set(a, "Work", $0), set(b, "Second", $0)] }
    expect(BackupPlan.stopped(two, now: at330, name: "Second").allSatisfy(\.entries.isEmpty), "the second stopped on the phone: none of the first's comes up after it")
    expect(BackupPlan.stoppedThere(two, now: at330, at: b.addingTimeInterval(2)).allSatisfy(\.entries.isEmpty), "nor stopped on the Chumby")
    let rung = RingEnd(t: b.addingTimeInterval(2).timeIntervalSince1970, kind: "replaced", name: "Work", until: nil), off = RingEnd(t: at330.timeIntervalSince1970, kind: "stop", name: "Second", until: nil)
    expect(BackupPlan.afterEnds(two[1], ends: [off, rung], now: at330, delay: 4).entries.isEmpty, "nor read from the Chumby's own notes")
    expect(BackupPlan.afterEnds(two[1], ends: [rung], now: at330, delay: 4).cancel.isEmpty, "rung over and nothing stopped: the first keeps its backup")
    expect(BackupPlan.stopped([[two[0][1]], two[1], two[2]], now: at330, name: "Work").allSatisfy { $0.entries.map(\.name) == ["Second"] }, "a late Stop of the first leaves the second whole, in a lane that no longer held the first too")
    let near = [90, 300].map { [set(a, "Work", $0), set(w.addingTimeInterval(60), "Second", $0)] }
    expect(BackupPlan.stoppedThere(near, now: w.addingTimeInterval(65), at: a.addingTimeInterval(2)).allSatisfy { $0.entries.map(\.name) == ["Second"] }, "a minute apart: the first stopped on the Chumby leaves the second whole")
    let nap = BackupPlan.snoozedLanes(two, now: at330, name: "Second", until: w.addingTimeInterval(750), delays: [0, 4, 0])
    expect(nap.allSatisfy { $0.entries.map(\.name) == ["Second"] && $0.entries[0].fireAt > w.addingTimeInterval(750) }, "the second snoozed: nothing of the first's rings inside the snooze")
    expect(BackupPlan.stopped(BackupPlan.snoozedLanes(two.map { [$0[0]] }, now: a.addingTimeInterval(60), name: "Work", until: w.addingTimeInterval(600), delays: [0, 4, 0]).enumerated().map { $1.entries + [two[$0][1]] }, now: at330, name: "Second").allSatisfy { $0.entries.map(\.name) == ["Work"] }, "the first in its snooze, the second stopped: the snooze's alarms stay, in every lane")
    // Both sounding at once: the last to begin stays.
    let both = BackupPlan.oneUp(two, sounding: [two[1][0].id, two[0][1].id])
    expect(both?[0].cancel == [two[0][1]] && both?[1].cancel.isEmpty == true, "two rings' alarms up together: one stays")
    expect(BackupPlan.oneUp(two, sounding: [two[1][0].id]) == nil, "one up is left alone")
    expect(stoppedHere(kept, now: t, name: "Work").cancel == kept, "his Stop takes a held one")
    expect(stoppedOnIt(kept, now: t, at: w).cancel == kept, "so does a Stop on the Chumby")
    let until = w.addingTimeInterval(100).timeIntervalSince1970, snoozed = [RingEnd(t: w.addingTimeInterval(40).timeIntervalSince1970, kind: "snooze", name: "Work", until: until)]
    let late = [BackupPlan.Entry(id: UUID(), ringAt: w, name: "Work", fireAt: w.addingTimeInterval(230), again: 90, held: true)]
    expect(BackupPlan.fromEnds(late, ends: snoozed, now: w.addingTimeInterval(170), delay: 0).add.isEmpty, "held past a snooze gone by, it isn't put back to it")
    let next = [RingEnd(t: w.addingTimeInterval(200).timeIntervalSince1970, kind: "snooze", name: "Work", until: w.addingTimeInterval(740).timeIntervalSince1970)]
    expect(BackupPlan.fromEnds(late, ends: next, now: w.addingTimeInterval(201), delay: 0).add.first?.fireAt == w.addingTimeInterval(830), "a new snooze moves it as ever")
}

section("a save the Chumby has, though its answer was lost (12-29)")
do {
    final class Box: @unchecked Sendable { var t = 0.0, asked: [AlarmWriter.Pass] = [], out: Swift.Result<AlarmWriter.Result, Error>?, data: Data? }
    func wait(_ work: @escaping @Sendable () async -> Void) { let s = DispatchSemaphore(value: 0); Task.detached { await work(); s.signal() }; s.wait() }
    let t0 = now
    func save(_ answers: @escaping @Sendable (Int, Double) throws -> AlarmWriter.Result) -> Box {
        let b = Box()
        wait {
            do { b.out = .success(try await AlarmWriter.persist(clock: { t0.addingTimeInterval(b.t) }, sleep: { b.t += $0 }) { p in b.asked.append(p); return try answers(b.asked.count, b.t) }) }
            catch { b.out = .failure(error) }
        }
        return b
    }
    func said(_ b: Box) -> String? { if case .failure(let e)? = b.out { return AlarmWriter.explain(e) }; return nil }
    func saved(_ b: Box) -> Bool { if case .success(let r)? = b.out { return r.saved }; return false }
    let lost = AlarmWriter.SaveLost(error: URLError(.timedOut))
    let there = AlarmWriter.Result(state: state([]), saved: false)
    var b = save { n, t in if n == 1 { throw lost }; if t < 20 { throw ChumbyError.deviceDown }; return there }
    expect(saved(b), "sent, then unread for 20 s, and there: saved, never \"Not answering\"")
    b = save { n, _ in if n <= 2 { throw lost }; if n < 6 { throw AlarmWriter.NotYet() }; return there }
    expect(saved(b) && b.asked == [.first, .again, .look, .look, .look, .look], "sent twice at most; then it is only looked for")
    b = save { n, _ in if n == 1 { throw lost }; throw ChumbyError.deviceDown }
    expect(said(b) == AlarmWriter.sentWords && b.t >= 45 && b.t < 60, "never heard of again: said as sent and not confirmed")
    b = save { _, _ in throw ChumbyError.deviceDown }
    expect(said(b) == ChumbyWords.notAnswering + "." && b.asked.count == 1, "nothing sent: not answering, at once")
    b = save { n, _ in if n == 1 { throw lost }; throw ChumbyError.refused("no") }
    expect(said(b) == "no", "a refusal is said as it is")

    func read(_ patience: Double, freshAt: Double, blip: Bool = false) -> Bool {
        let b = Box()
        wait { b.data = try? await ChumbyAPI.fresh(patience: patience, ask: { if blip, b.t == 1 { throw URLError(.timedOut) }; return (Data(), b.t >= freshAt ? 0 : 90) }, clock: { t0.addingTimeInterval(b.t) }, sleep: { b.t += $0 }) }
        return b.data != nil
    }
    expect(!read(8, freshAt: 12) && read(ChumbyAPI.saving, freshAt: 12), "a save waits out a list that takes 12 s to come")
    expect(read(8, freshAt: 3, blip: true), "one asking that fails among them is asked again")
}

section("a ring moved just this once, moved again in one act (12-29)")
do {
    let due = at(2026, 11, 12, 11), usual = alarm("omg", "daily", "660")
    var one = once(JustOnce.name(for: usual), at(2026, 11, 12, 11, 20))
    var s = state([usual, one]); s.skipped = SkippedAlarm(name: "omg", at: due.timeIntervalSince1970, when: "daily")
    expect(JustOnce.standing(s, original: usual, due: due, now: now)?.alarm.key == one.key, "standing behind its skip: one send moves it")
    var gone = s; gone.skipped = nil
    expect(JustOnce.standing(gone, original: usual, due: due, now: now) == nil, "without its skip it takes the long way")
    expect(JustOnce.standing(s, original: usual, due: due.addingTimeInterval(86400), now: now) == nil, "nor is it another day's")
    expect(JustOnce.standing(s, original: usual, due: due, now: due.addingTimeInterval(-60)) == nil, "nor when the usual ring is about to come")
    let to = once(one.name, at(2026, 11, 12, 11, 40))
    expect(!JustOnce.holds(s, one: to, skipping: usual, due: due), "an old copy, skip and all, is not the move done")
    s.alarms = [usual, to]; expect(JustOnce.holds(s, one: to, skipping: usual, due: due), "the new time there and the skip kept: done")
    s.alarms = [usual, one]; one.arg = "Gong"
    expect(!JustOnce.holds(s, one: one, skipping: usual, due: due), "the same minute with another sound isn't done until the sound is there")
}

section("A Chumby that stopped answering: what to expect (12-27)")
do {
    expect(DeadWords.say(gone: nil) == DeadWords.restarting && DeadWords.say(gone: 599) == DeadWords.restarting, "at first: it restarts itself")
    expect(DeadWords.say(gone: 600) == DeadWords.returning && DeadWords.say(gone: 3599) == DeadWords.returning, "after ten minutes: it comes back with the Wi-Fi")
    expect(DeadWords.say(gone: 3600) == DeadWords.unplug, "after an hour: worth getting up")
}

section("How long an opening and See all take, for the Mac's log (12-31)")
do {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    func from(_ main: Double, _ front: Double, _ pre: Bool = false) -> (OpeningFrom, Double) {
        let o = OpeningFrom.pick(process: t0, main: t0 + main, front: t0 + front, prewarmed: pre); return (o.from, (o.at.timeIntervalSince(t0) * 1000).rounded() / 1000)
    }
    expect(from(0.4, 0.9) == (.start, 0), "opened by him: from the process's start")
    expect(from(0.4, 0.9, true) == (.prepared, 0.4), "made ready by iOS: from the app's own first line")
    expect(from(900, 900.5) == (.prepared, 900), "made ready long before, unsaid: the same")
    expect(from(0.4, 3600) == (.waiting, 3600), "running already for a push: from its coming to the front")
    var w = FrameWatch(at: 10)
    w.tick(10.9); expect(w.freeAt == nil && w.late == 1, "the frame that ends a stall isn't yet an answer")
    w.tick(10.916); expect(w.freeAt == 10.916 && abs(w.longest - 0.9) < 1e-9, "the next one on time is, and the stall is the longest")
    w.tick(11.3); w.tick(11.31); expect(w.freeAt == 10.916 && w.late == 2, "a later stall doesn't move it")
    var one = FrameWatch(at: 5); one.tick(5.01); expect(one.freeAt == nil, "one frame alone says nothing yet")
}

print(failures == 0 ? "ok: \(checks) checks" : "\(failures) of \(checks) checks failed")
exit(failures == 0 ? 0 : 1)
