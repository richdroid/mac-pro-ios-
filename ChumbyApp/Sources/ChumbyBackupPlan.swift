import Foundation

// The phone's backup alarm, as rules (Foundation only, so ci/chumby-tests.sh runs them with plain swiftc). The Chumby
// rings; if nothing has stopped or snoozed that ring a few minutes later, the iPhone's own alarm goes off. ChumbyBackupAlarm
// does the AlarmKit calls; every decision about which rings get a backup, when, and what to cancel or move is made here.
enum BackupPlan {
    static let horizon: TimeInterval = 7 * 24 * 3600   // a week, so a phone left unopened is still covered
    // Richard, 11-19: music first, then the Chumby's loud beep, then the phone. The delay is counted from the Chumby's
    // loud beep (its escalation), not from the ring: minutes after it.
    static let delays = [1, 3, 6]
    static let defaultDelay = 1
    // A delay saved before 11-19 counted from the ring (3, 5 or 10 min). With the beep 4 min in, 5 and 10 keep the
    // phone ringing when it did; 3 (before the beep) becomes 1, just after it.
    static func migrated(fromRing old: Int) -> Int { old >= 10 ? 6 : 1 }

    // The Chumby's escalation (panel hook, /psp/alarm_escalate "FIRST AGAIN" in seconds, 0 off): a music ring nobody
    // stops goes to its full-volume beep `first` seconds in, `again` seconds into the ring after a snooze. A beep alarm
    // beeps from the start, so its backup counts from the ring itself.
    struct Escalation: Equatable {
        var first = 240, again = 60
        static let standard = Escalation()
        // a=state "escalate": [FIRST, AGAIN] when the Chumby says; else the hook's defaults
        init(first: Int = 240, again: Int = 60) { self.first = max(0, first); self.again = max(0, again) }
        init(_ v: [Int]?) {
            guard let v, let f = v.first else { self.init(); return }
            self.init(first: f, again: v.count > 1 ? v[1] : (f == 0 ? 0 : 60))
        }
    }
    // Seconds from a ring's start to the Chumby's loud beep, and from a snooze's end to it.
    static func beepLead(_ a: Alarm, _ e: Escalation) -> (first: TimeInterval, again: TimeInterval) {
        guard a.type == "audio", a.duration != "0" else { return (0, 0) }
        return (TimeInterval(e.first), TimeInterval(e.again))
    }

    struct Ring: Equatable, Codable {
        var at: Date; var name: String
        // to the Chumby's loud beep: on this ring, and on a ring after a snooze
        var lead: TimeInterval = 0, leadAgain: TimeInterval = 0
        // what it plays, for the phone's own "Alarm ringing" at its second (RingSchedule)
        var sound = ""
    }
    // One backup kept for one ring: `fireAt` is when the phone rings (the Chumby's loud beep plus the delay, or a snooze's
    // end, its beep and the delay). `again`: seconds from a snooze's end to the beep (nil in one saved before 11-19: 60).
    // `reshown`: the ring's own alarm put back up after a press that didn't land (once only per ring).
    // `waited`: put a minute ahead by a press (RingOne.pressed), once only per ring too.
    // `held`: kept a minute ahead while the ringing page is in his hand (RingOne.held).
    struct Entry: Codable, Equatable { var id: UUID; var ringAt: Date; var name: String; var fireAt: Date; var again: Double? = nil; var reshown: Bool? = nil; var held: Bool? = nil; var waited: Bool? = nil
        // `last`: the one of its ring that stayed at a Stop (RingOne.stopPressed); `title`: what became of that Stop, in
        // place of its own words (RingOne.reworded).
        var last: Bool? = nil; var title: String? = nil
        // The end of the snooze that moved it here, if one did (12-29: told from its times alone, the second backup always
        // looked snoozed, so a Stop of a later ring left it to come up after).
        var until: Date? = nil }

    static func shown(_ name: String) -> String {
        name.hasPrefix(Alarm.calendarPrefix) ? String(name.dropFirst(Alarm.calendarPrefix.count)) : name
    }
    private static func same(_ a: String, _ b: String) -> Bool {
        shown(a).trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(shown(b).trimmingCharacters(in: .whitespaces)) == .orderedSame
    }

    // The rings the Chumby will really make within the horizon (skips and calendar days already worked out by ring(of:)).
    // A Nap is a wake-up too and is backed up; Catch-up (the Chumby re-ringing one it missed) is not.
    static func rings(in s: ChumbyState, now: Date, horizon: TimeInterval = BackupPlan.horizon) -> [Ring] {
        var out: [Ring] = []
        let esc = Escalation(s.escalate)
        for a in s.alarms where a.isOn && a.name != "Catch-up" && !a.isPlaceholder {
            let lead = beepLead(a, esc)
            var from = now
            for _ in 0..<16 {
                guard let d = s.ring(of: a, after: from), d <= now.addingTimeInterval(horizon) else { break }
                out.append(Ring(at: d, name: a.name, lead: lead.first, leadAgain: lead.again, sound: a.soundText))
                from = d.addingTimeInterval(60)
            }
        }
        return out.sorted { $0.at < $1.at }
    }

    // 12-25: the rings the Mac's push carries ("plan": push.js planWake), for a phone that has no way to read the Chumby's
    // list itself. On the evening before a ring the Chumby was off the network whenever the app was open, and nothing made
    // the phone's plan after that. The push speaks for the rings from `from` to `until` and no others: what the phone keeps
    // before and beyond stays. `at`: when the Mac read the list, by its clock.
    struct Pushed: Equatable { var at: Double; var from: Date; var until: Date; var rings: [Ring]; var escalation: Escalation }
    static func pushed(_ any: Any?) -> Pushed? {
        func num(_ v: Any?) -> Double? { ((v as? NSNumber)?.doubleValue).flatMap { $0 > 1e9 ? $0 : nil } }
        guard let d = any as? [String: Any], let at = num(d["at"]), let from = num(d["from"]), let until = num(d["until"]), until > from, let rows = d["rings"] as? [[String: Any]] else { return nil }
        let esc = Escalation((d["escalate"] as? [NSNumber])?.map(\.intValue))
        let rings = rows.compactMap { r in num(r["at"]).map { Ring(at: Date(timeIntervalSince1970: $0), name: r["name"] as? String ?? "", lead: TimeInterval(esc.first), leadAgain: TimeInterval(esc.again), sound: r["sound"] as? String ?? "") } }
        return Pushed(at: at, from: Date(timeIntervalSince1970: from), until: Date(timeIntervalSince1970: until), rings: rings, escalation: esc)
    }
    static func merged(kept: [Ring], _ p: Pushed) -> [Ring] {
        let known = Dictionary(kept.map { (Int($0.at.timeIntervalSince1970 / 60), $0) }, uniquingKeysWith: { a, _ in a })
        // one the phone already had keeps its own facts (when its beep comes), which the push is too small to carry
        let new = p.rings.map { r in known[Int(r.at.timeIntervalSince1970 / 60)].flatMap { $0.name == r.name ? $0 : nil } ?? r }
        return (kept.filter { $0.at < p.from || $0.at > p.until } + new).sorted { $0.at < $1.at }
    }

    struct Result: Equatable { var entries: [Entry]; var cancel: [Entry]; var add: [Entry] }

    // 12-08: on 12-08 the one backup (ring + beep + delay) was never armed and he slept through the 1:00 ring. A second
    // alarm now rings 90 s after the ring begins, so a single failed registration is not the only net. It is a lane of its
    // own, kept and moved by the same rules as the first: the same functions with delay 0 and a lead of 90 s (so it counts
    // from the ring, and from a snooze's end), and cancelled or moved with it by every Stop and Snooze.
    static let earlyLead: TimeInterval = 90
    static func earlyRings(_ rings: [Ring]) -> [Ring] {
        rings.map { var r = $0; r.lead = earlyLead; r.leadAgain = earlyLead; return r }
    }

    // 12-18 (late for work again: the 3:25 PM ring sounded on the Chumby for 45 min and he woke to silence from both; the
    // phone's +90 s and +5 min alarms were listed as sounding to 4:10 PM, yet "my phone did nothing"). An iPhone alarm
    // left to ring is reported to mute itself after about 15 minutes (the Clock app's rule; AlarmKit gives apps no say in
    // how long its sound lasts) and to stay up silent; 12-17's was still up when he pressed it at 4:15. And iOS 26 has
    // been reported to bring an app's alarm up with one short buzz and no sound when the screen is on. So the loud backup
    // rings AGAIN, as a fresh alarm
    // with its sound and vibration from the start, 15, 25, 35, 45 and 60 minutes into a ring nobody has stopped (and
    // after a snooze's end), each a lane of its own kept and moved by the same rules as the +90 s one. Once one sounds, the
    // one before it goes (one alarm up at a time, gate 12-13). Only for rings in the next 36 hours, so AlarmKit holds a
    // handful more alarms, never a week's fan-out (every wake of the app tops them up).
    static let againLeads: [TimeInterval] = [15, 25, 35, 45, 60].map { $0 * 60 }
    static let againHorizon: TimeInterval = 36 * 3600
    static func againRings(_ rings: [Ring], slot: Int, now: Date) -> [Ring] {
        guard againLeads.indices.contains(slot) else { return [] }
        let lead = againLeads[slot]
        return rings.filter { $0.at <= now.addingTimeInterval(againHorizon) }.map { var r = $0; r.lead = lead; r.leadAgain = lead; return r }
    }

    // 12-21 03:27Z (Richard, asked "Want new full-screen alarms on your phone at +15, 25, 35, 45 and 60 min, only while the
    // Chumby is still ringing? … A Stop on the Chumby cancels them": "Turn repeats on"). ON unless set off (nil reads on).
    static func againOn(stored v: Any?) -> Bool { v as? Bool ?? true }

    // The Chumby's own record of ring ends, for the ring-again lanes (lead's ruling 12-22: "not after you've stopped it").
    // As fromEnds: his Stop takes them, a snooze moves them, and a ring that played out or dismissed itself at its length
    // keeps them (he slept through it: exactly the 12-17, 12-18 and 12-20 rings they are for). "replaced" (another alarm
    // rang over it, with backups of its own) takes them too.
    static func againFromEnds(_ entries: [Entry], ends: [RingEnd], now: Date, length: (String) -> Int = { _ in 30 }, makeID: () -> UUID = UUID.init) -> Result {
        var r = afterEnds(entries, ends: ends, now: now, delay: 0, length: length, lateRings: true, makeID: makeID)
        for e in r.entries where e.ringAt <= now && alive(e, now) && !r.add.contains(where: { $0.id == e.id }) {
            let began = e.ringAt.timeIntervalSince1970
            guard let top = ends.filter({ same($0.name, e.name) && $0.t >= began - 5 }).max(by: { $0.t < $1.t }), top.kind == "replaced" else { continue }
            r.entries.removeAll { $0.id == e.id }; r.cancel.append(e)
        }
        return r
    }
    // fromEnds, and a Stop of a later ring besides. The first two backups are read by this alone: one replaced by another alarm
    // keeps them, for the phone may know of no backup for that other one, until he stops it.
    static func afterEnds(_ entries: [Entry], ends: [RingEnd], now: Date, delay: Int, length: (String) -> Int = { _ in 30 }, lateRings: Bool = false, makeID: () -> UUID = UUID.init) -> Result {
        var r = fromEnds(entries, ends: ends, now: now, delay: delay, length: length, lateRings: lateRings, makeID: makeID)
        // gate B 12-22 (H1): he slept through this ring and stopped a later one (11:25, then the 12:00): he is up, so this
        // one's repeats go too. Another alarm's "stop" row since this ring began, unless that alarm had played out by then.
        for e in r.entries where e.ringAt <= now && alive(e, now) {
            let began = e.ringAt.timeIntervalSince1970
            let up = ends.contains { s in
                s.kind == "stop" && !same(s.name, e.name) && s.t >= began && !snoozing(e, at: Date(timeIntervalSince1970: s.t))
                    && !ends.contains { $0.kind == "played" && same($0.name, s.name) && $0.t >= began && $0.t <= s.t }
            }
            if up { r.entries.removeAll { $0.id == e.id }; r.cancel.append(e) }
        }
        return r
    }
    // Still in the snooze that moved it, at `t`: its re-ring is to come, so a Stop of another ring leaves it. Once the snooze has
    // run out and he slept through the re-ring too, a later Stop means he is up, and it goes (gate B 12-22, L1).
    static func snoozing(_ e: Entry, at t: Date) -> Bool { e.until.map { $0 > t } ?? false }
    // He pressed Stop here, or the ring in progress ended: its alarms go from every lane (one result per lane), and with them
    // those of every ring that began before it and isn't in a snooze: he is up (gate B 12-22, H1: 11:25 slept through, 12:00
    // stopped, and 11:25's +45 one rang at 12:10; 12-29: every lane, for the second backup of a ring another alarm had rung
    // over came up a minute after he had stopped that other one). Never those of a ring that began after it. The ring is found
    // once for all lanes: a lane that no longer held it gave up a newer ring's alarm in its place.
    static func stopped(_ lanes: [[Entry]], now: Date, name: String? = nil) -> [Result] {
        guard let e = current(lanes.flatMap { $0 }, now: now, name: name) else { return lanes.map { Result(entries: $0, cancel: [], add: []) } }
        return stopping(lanes, ring: e.ringAt, upTo: e.ringAt, by: now, now: now)
    }
    // Stopped on the Chumby, as the Mac reports it, the ring having begun at `at` (within 2 minutes, which a snooze doesn't
    // change): the same, for rings begun by then only (a push can land late, with a newer ring on). No time: nothing goes.
    // `name`: a ring the Chumby rang late (12-22, up to 30 min after its minute) is reported by when it began to sound, so
    // with nothing at `at` the latest one of that name begun in the 32 minutes before it is the one.
    static func stoppedThere(_ lanes: [[Entry]], now: Date, at: Date?, name: String? = nil) -> [Result] {
        guard let at else { return lanes.map { Result(entries: $0, cancel: [], add: []) } }
        let all = lanes.flatMap { $0 }.filter { alive($0, now) }
        if let e = all.filter({ abs($0.ringAt.timeIntervalSince(at)) <= 120 }).min(by: { abs($0.ringAt.timeIntervalSince(at)) < abs($1.ringAt.timeIntervalSince(at)) }) {
            return stopping(lanes, ring: e.ringAt, upTo: e.ringAt, by: at, now: now)
        }
        let late = name.flatMap { n in n.isEmpty ? nil : all.filter { same($0.name, n) && $0.ringAt < at && at.timeIntervalSince($0.ringAt) <= 32 * 60 }.max { $0.ringAt < $1.ringAt } }
        return stopping(lanes, ring: late?.ringAt, upTo: at, by: at, now: now)
    }
    private static func stopping(_ lanes: [[Entry]], ring: Date?, upTo: Date, by t: Date, now: Date) -> [Result] {
        lanes.map { lane in
            let gone = lane.filter { alive($0, now) && ($0.ringAt == ring || ($0.ringAt <= upTo && !snoozing($0, at: t))) }
            return Result(entries: lane.filter { e in !gone.contains { $0.id == e.id } }, cancel: gone, add: [])
        }
    }
    // He snoozed the ring in progress until `until`: its alarms move, each lane by its own delay (`snoozed`), and those of
    // rings before it that aren't in a snooze of their own go, or one would ring inside this snooze (12-29).
    static func snoozedLanes(_ lanes: [[Entry]], now: Date, name: String?, until: Date, delays: [Int], makeID: () -> UUID = UUID.init) -> [Result] {
        guard let e = current(lanes.flatMap { $0 }, now: now, name: name) else { return lanes.map { Result(entries: $0, cancel: [], add: []) } }
        return zip(lanes, delays).map { lane, delay in
            let before = lane.filter { $0.ringAt < e.ringAt && alive($0, now) && !snoozing($0, at: now) }
            let rest = lane.filter { x in !before.contains { $0.id == x.id } }
            var r = rest.contains { $0.ringAt == e.ringAt && alive($0, now) } ? snoozed(rest, now: now, name: name, until: until, delay: delay, makeID: makeID) : Result(entries: rest, cancel: [], add: [])
            r.cancel += before
            return r
        }
    }
    // When the newest end row since this ring began is a snooze: its end, by the Chumby's clock.
    static func snoozeUntil(_ e: Entry, ends: [RingEnd]) -> Date? {
        let began = e.ringAt.timeIntervalSince1970
        guard let top = ends.filter({ same($0.name, e.name) && $0.t >= began - 5 }).max(by: { $0.t < $1.t }), top.kind == "snooze",
              let u = top.until, u > 0 else { return nil }
        return Date(timeIntervalSince1970: u)
    }
    // Gate 12-22: a Snooze always leaves a phone alarm 90 s after the snooze's end. Past +15 min the +90 s one has given
    // way to a ring-again alarm (yielding) and is gone, so a Snooze moved only the ring-again lanes and the first phone
    // alarm after the re-ring came 15 min after it. `ring`: any alarm kept for that ring (it names the ring and its
    // minute). Nothing when the +90 s lane still holds one for it (the Snooze moved that one).
    static func earlyBack(_ early: [Entry], ring: Entry, until: Date, now: Date, makeID: () -> UUID = UUID.init) -> Result {
        let fire = until.addingTimeInterval(earlyLead)
        guard fire > now, !early.contains(where: { abs($0.ringAt.timeIntervalSince(ring.ringAt)) <= 120 && alive($0, now) }) else { return Result(entries: early, cancel: [], add: []) }
        let n = Entry(id: makeID(), ringAt: ring.ringAt, name: ring.name, fireAt: fire, again: earlyLead, until: until)
        return Result(entries: early + [n], cancel: [], add: [n])
    }
    // A Snooze on a loud alarm the Chumby didn't take (snoozedHere): every other alarm for that ring still to come moves
    // to the snooze's end plus its own lead, as `snoozed` moves them (gate 12-22: one left where it was could ring inside
    // the snooze). `rings`: the minutes of the rings snoozed; `delay`: the main lane's minutes after the beep.
    static func snoozedHereRest(_ entries: [Entry], sounding: Set<UUID>, rings: [Date], now: Date, until: Date, delay: Int, makeID: () -> UUID = UUID.init) -> Result {
        var r = Result(entries: entries, cancel: [], add: [])
        for e in entries where !sounding.contains(e.id) && e.fireAt > now && rings.contains(where: { abs($0.timeIntervalSince(e.ringAt)) <= 120 }) {
            let fire = until.addingTimeInterval((e.again ?? 60) + Double(delay) * 60)
            guard fire != e.fireAt else { continue }
            var n = e; n.id = makeID(); n.fireAt = fire; n.held = nil; n.last = nil; n.title = nil; n.until = until
            r.entries = r.entries.map { $0.id == e.id ? n : $0 }; r.cancel.append(e); r.add.append(n)
        }
        return r
    }
    // One lane of a phone-only Snooze: its sounding alarm to the snooze's end (snoozedHere), and the rest of that ring's
    // still to come past it by their own lead (snoozedHereRest), as one change. `rings`: the minutes of the rings with an
    // alarm sounding in any lane.
    static func snoozedHereLane(_ entries: [Entry], sounding: Set<UUID>, rings: [Date], now: Date, until: Date, delay: Int, makeID: () -> UUID = UUID.init) -> Result {
        let s = snoozedHere(entries, sounding: sounding, now: now, until: until, makeID: makeID)
        let r = snoozedHereRest(s.entries, sounding: sounding.union(s.add.map(\.id)), rings: rings, now: now, until: until, delay: delay, makeID: makeID)
        return Result(entries: r.entries, cancel: s.cancel + r.cancel, add: s.add + r.add)
    }
    // The rings with an alarm sounding now, as snoozedHere finds them.
    static func soundingRings(_ entries: [Entry], sounding: Set<UUID>, now: Date) -> [Date] {
        entries.filter { sounding.contains($0.id) && $0.fireAt <= now && alive($0, now) }.map(\.ringAt)
    }
    // The Mac saw the Chumby's own list drop these planned rings (skipped or switched off on its panel; push.js
    // ringPlanCheck, epoch seconds): they come out of the rings to back up until a newer reading has them again.
    static func dropping(_ rings: [Ring], drop: [Double]) -> [Ring] {
        let gone = Set(drop.map { Int(($0 / 60).rounded(.down)) })
        return rings.filter { !gone.contains(Int(($0.at.timeIntervalSince1970 / 60).rounded(.down))) }
    }

    // 12-11 (Richard: "the notification didn't come through as a dynamic island thing ... I couldn't actually take action
    // on it from the phone"; 12-04: "do not disturb should not interrupt that"). The ring itself, shown on the phone as a
    // system alarm at the Chumby's own second (RingSchedule.lateBy): iOS's full alarm on the Lock Screen and in the Dynamic
    // Island, through Silent, Focus and Do Not Disturb, with Stop and Snooze that stop or snooze the Chumby. It sounds
    // almost nothing (the Chumby is the sound); the backups above are the loud ones. A third lane, kept and moved by the
    // same rules: lead and leadAgain `late` seconds, delay 0, so it comes up at the ring and again at a snooze's end.
    static func shownRings(_ rings: [Ring], late: TimeInterval) -> [Ring] {
        rings.map { var r = $0; r.lead = late; r.leadAgain = late; return r }
    }

    // 12-13: with the full-screen alarm off (as it is unless he turns it on), the ring's own lane can only ever empty. What
    // a plan, a Snooze, a Stop that didn't land (reshown) or a Snooze read from the Chumby would add to it is dropped, and
    // everything in it goes, one sounding too: that is the silent full-screen alarm he doesn't want.
    static func shownOff(_ r: Result) -> Result {
        let added = Set(r.add.map(\.id)), cancelled = Set(r.cancel.map(\.id))
        return Result(entries: [], cancel: r.cancel + r.entries.filter { !added.contains($0.id) && !cancelled.contains($0.id) }, add: [])
    }

    // 12-11: how long a phone alarm that has begun to sound is left to sound. Every wake of the app planned its alarms
    // again, and one whose second had passed was cancelled as old, so the app, which iOS wakes as its alarm goes off,
    // cancelled each backup within a second of its start (12-11: the 3:01:30 and 3:05 backups, both gone from AlarmManager
    // 1 s and 0.3 s after their seconds, 15 then 14 listed; 12-09 the same at 3:26:30). Within this long of its second an
    // alarm is only ever taken away by a Stop or Snooze (here, on the Chumby, or iOS's own Stop), never by a plan.
    static let sounding: TimeInterval = 3600
    // Begun and not yet past sounding: one whose second has come and gone within `sounding`, or one still ahead.
    static func alive(_ e: Entry, _ now: Date) -> Bool { e.fireAt > now.addingTimeInterval(-sounding) }

    // What the phone tells the Mac after every AlarmKit pass: its authorization, each backup it holds (the ring it is for,
    // when it sounds, whether AlarmManager still lists it) and every refusal, in words the Mac's log can print as they are:
    // "backup armed for 1:05 PM", "backup FAILED: <error>", "not authorized". `live`: ids AlarmManager lists (nil: unknown).
    // `shown`: the ring's own alarms (shownRings), listed with "show" so the Mac never counts one as a backup.
    // 12-13 (Richard, late for work: "the full screen notification, which I don't want … make it reliable"): every pass
    // takes away whatever AlarmManager itself lists that the phone doesn't plan now, not only what the app's own records
    // know of: a ring's own full-screen alarm left by the 12-11 build, one from a lost save or a reinstall, one for a ring
    // that is gone. `planned`: the ids of the alarms the phone plans (the ring's own alarms only while he has them on).
    // One thing is left: a loud backup sounding for a ring under way (begun, within `sounding`, not stopped here) whose
    // record was lost. It is waking him, and its Stop ends it. Never a ring's own alarm (its ids are apart), never one
    // with an id from no scheme of ours.
    static func unplanned(listed: [UUID], alerting: Set<UUID>, planned: Set<UUID>, handled: Set<Double>, now: Date) -> [UUID] {
        let t = now.timeIntervalSince1970
        return listed.filter { id in
            guard !planned.contains(id) else { return false }
            if alerting.contains(id), let d = decode(id) {
                let ringAt = Double(d.minute) * 60
                if ringAt <= t, ringAt > t - sounding, !handled.contains(where: { abs($0 - ringAt) < 60 }) { return false }
            }
            return true
        }
    }

    // `sounding`: the ids iOS says are sounding now. `unplanned`: how many alarms AlarmManager lists that the phone doesn't
    // plan and couldn't take away (BackupPlan.unplanned); the Mac wakes the phone to try again while there are any.
    // `showing`: whether he has the ring's own full-screen alarm on.
    static func report(primary: [Entry], early: [Entry], again: [Entry] = [], shown: [Entry] = [], live: [UUID]?, auth: String, failures: [String], enabled: Bool = true,
                       sounding: Set<UUID> = [], unplanned: Int = 0, showing: Bool = false,
                       note: String? = nil, now: Date, clock: (Date) -> String = { $0.formatted(date: .omitted, time: .shortened) }) -> [String: Any] {
        func row(_ e: Entry, _ isEarly: Bool, show: Bool = false, again: Bool = false) -> [String: Any] {
            var r: [String: Any] = ["ring": Int(e.ringAt.timeIntervalSince1970), "fire": Int(e.fireAt.timeIntervalSince1970), "early": isEarly, "live": live?.contains(e.id) ?? true]
            if show { r["show"] = true }
            if again { r["again"] = true }
            return r
        }
        let ahead = (primary.map { ($0, false) } + early.map { ($0, true) }).filter { $0.0.fireAt > now }
        let againAhead = again.filter { $0.fireAt > now }
        let shownAhead = shown.filter { $0.fireAt > now }
        var armed = ahead.map { row($0.0, $0.1) } + againAhead.map { row($0, false, again: true) } + shownAhead.map { row($0, false, show: true) }
        armed.sort { ($0["fire"] as? Int ?? 0) < ($1["fire"] as? Int ?? 0) }
        let nextLive: Date? = ahead.filter { live?.contains($0.0.id) ?? true }.map { $0.0.fireAt }.min()
        // 12-30: "armed for" the day after tomorrow's alarm was said for hours with the next ring's gone from iOS. An alarm
        // missing before the first one listed is a failure, by its time (for a ring under way a Stop may have taken it: `lost`).
        let all = primary + early + again, missing = live.map { l in all.filter { $0.fireAt > now && !l.contains($0.id) }.map(\.fireAt) } ?? []
        let first = firstMissing(all, listed: live, now: now)
        var summary: String
        if !enabled { summary = "backup off in settings" }
        else if auth != "authorized" { summary = "backup not authorized (\(auth))" }
        else if !failures.isEmpty { summary = "backup FAILED: " + failures.joined(separator: "; ") }
        else if let first { summary = "backup FAILED: " + clock(first) + " not listed by AlarmManager" + (nextLive.map { ", next armed " + clock($0) } ?? "") }
        else if let next = nextLive { summary = "backup armed for " + clock(next) + (missing.min().map { "; \(missing.count) not listed, first " + clock($0) } ?? "") }
        else if ahead.isEmpty { summary = "no backup to arm" + (note.map { ": " + $0 } ?? "") }
        else { summary = "backup FAILED: scheduled but not listed by AlarmManager" }
        if enabled, auth == "authorized", !failures.isEmpty, let next = nextLive { summary += ", still armed for " + clock(next) }
        if auth == "authorized", let s = shownAhead.filter({ live?.contains($0.id) ?? true }).map(\.fireAt).min() { summary += "; ring shown " + clock(s) }
        if unplanned > 0 { summary += "; \(unplanned) not planned" }
        let soundingN = live?.filter { sounding.contains($0) }.count ?? 0
        return ["kind": "backup-report", "auth": auth, "enabled": enabled, "armed": armed, "failed": failures, "summary": summary,
                "alarms": live?.count ?? -1, "sounding": soundingN, "unplanned": unplanned, "showing": showing, "at": Int(now.timeIntervalSince1970)]
    }

    // 11-26, gap: with the app force-quit, iOS hands the app neither the Mac's quiet push nor its shown notice, so a Stop on
    // the Chumby never reached the backup and it rang anyway. The notification extension does run then (the Stop notice
    // carries mutable-content), but it can't read this app's list. So each backup's AlarmKit id is made from its ring's
    // minute and a small number (a new one each time that ring's backup moves): from the notice's `at` alone the extension
    // knows every id that ring's backup can have, and cancels those.
    static let idGens = 16
    private static let idMagic: [UInt8] = [0x43, 0x48, 0x42, 0x4B]           // "CHBK"
    // The ring's own alarm (shownRings) has ids of its own, so the extension can end the one sounding at a ring's end
    // (a ring that played out, or a snooze on the Chumby) and leave the backups alone.
    private static let showMagic: [UInt8] = [0x43, 0x48, 0x52, 0x47]         // "CHRG"
    static func stableID(ringAt: Date, gen: Int, shown: Bool = false) -> UUID {
        let m = UInt32(clamping: Int((ringAt.timeIntervalSince1970 / 60).rounded(.down)))
        var b = (shown ? showMagic : idMagic) + [0, 0, 0x80, 0, 0x80, 0, 0, 0, 0, 0, 0, 0]          // version 8 (custom), RFC variant
        b[9] = UInt8(m >> 24); b[10] = UInt8((m >> 16) & 0xFF); b[11] = UInt8((m >> 8) & 0xFF); b[12] = UInt8(m & 0xFF)
        b[13] = UInt8(gen & 0xFF)
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
    // The ring minute (minutes since 1970) and number a stable id was made from; nil for any other id.
    static func decode(_ id: UUID, shown: Bool = false) -> (minute: Int, gen: Int)? {
        let u = id.uuid
        let b = [u.0, u.1, u.2, u.3, u.4, u.5, u.6, u.7, u.8, u.9, u.10, u.11, u.12, u.13, u.14, u.15]
        guard Array(b[0..<4]) == (shown ? showMagic : idMagic), b[6] == 0x80, b[8] == 0x80 else { return nil }
        return (Int(b[9]) << 24 | Int(b[10]) << 16 | Int(b[11]) << 8 | Int(b[12]), Int(b[13]))
    }
    // New backups take the first stable id of their ring not in use (an old one being replaced stays scheduled until its
    // replacement is), else a random one.
    static func rekeyed(_ r: Result, inUse: Set<UUID>, shown: Bool = false) -> Result {
        var used = inUse.union(r.entries.filter { e in !r.add.contains { $0.id == e.id } }.map(\.id)).union(r.cancel.map(\.id))
        var map: [UUID: UUID] = [:]
        for e in r.add {
            guard let g = (0..<idGens).first(where: { !used.contains(stableID(ringAt: e.ringAt, gen: $0, shown: shown)) }) else { continue }
            let n = stableID(ringAt: e.ringAt, gen: g, shown: shown)
            used.insert(n); map[e.id] = n
        }
        func re(_ e: Entry) -> Entry { var x = e; if let n = map[e.id] { x.id = n }; return x }
        return Result(entries: r.entries.map(re), cancel: r.cancel, add: r.add.map(re))
    }
    // Every id the backup of a ring that began at `at` (as the Mac saw it: its minute, or up to 2 minutes into it) can have.
    static func stopCandidates(at: Date, shown: Bool = false) -> [UUID] {
        let m = Int((at.timeIntervalSince1970 / 60).rounded(.down))
        return (m - 2...m + 1).flatMap { mm in (0..<idGens).map { stableID(ringAt: Date(timeIntervalSince1970: Double(mm) * 60), gen: $0, shown: shown) } }
    }
    // Of the ids scheduled now, those of the ring that began at `at`.
    static func stopMatches(_ ids: [UUID], at: Date, shown: Bool = false) -> [UUID] {
        let m = Int((at.timeIntervalSince1970 / 60).rounded(.down))
        return ids.filter { id in decode(id, shown: shown).map { (m - 2...m + 1).contains($0.minute) } ?? false }
    }

    // For the notification extension, which knows only the alarms iOS holds: the ring-again ones of any ring begun in the 75
    // minutes up to the one stopped (againStopped's rule). A ring-again alarm no Snooze moved rings exactly one of
    // `againLeads` after its ring's minute; a moved one doesn't, and stays.
    static func stopAgainMatches(_ alarms: [(id: UUID, fire: Date?)], at: Date) -> [UUID] {
        let m = Int((at.timeIntervalSince1970 / 60).rounded(.down))
        return alarms.filter { a in
            guard let fire = a.fire, let d = decode(a.id, shown: false), (m - 75...m + 1).contains(d.minute) else { return false }
            let lead = fire.timeIntervalSince1970 - Double(d.minute) * 60
            return againLeads.contains { abs($0 - lead) <= 1 }
        }.map(\.id)
    }

    // The alarms kept that iOS no longer has, for rings still to come (12-30: the app held 24 and AlarmManager listed 5, the next
    // ring's not among them, and every plan went by the app's own list and set nothing). Not for a ring that has begun: his
    // Stop may have taken its alarm away with the app closed, or it is sounding. `listed` nil: iOS isn't saying.
    static func lost(_ kept: [Entry], listed: [UUID]?, now: Date) -> [Entry] {
        guard let listed = listed.map(Set.init) else { return [] }
        return kept.filter { $0.ringAt > now && !listed.contains($0.id) }
    }

    // The time of the next alarm, when iOS hasn't got it: nil while the next one of a ring to come is really set.
    static func firstMissing(_ kept: [Entry], refused: [Date] = [], listed: [UUID]?, now: Date) -> Date? {
        guard let first = (lost(kept, listed: listed, now: now).map(\.fireAt) + refused.filter { $0 > now }).min() else { return nil }
        let live = kept.filter { $0.fireAt > now && listed?.contains($0.id) ?? true }.map(\.fireAt).min()
        return live.map { first < $0 } ?? true ? first : nil
    }

    // Keeps exactly one backup per wanted ring. A ring that has begun keeps its backup while that is still ahead (a snooze
    // moved it) or sounding (its second passed less than `sounding` ago: 12-11, never cancelled as it rings); anything else
    // unwanted or long past is cancelled.
    // `listed`: what iOS has. One it has lost is set again as new, and the old one is called off after that all the same, so
    // should iOS only have been slow to list it there are never two.
    static func reconcile(kept all: [Entry], wanted: [Ring], delay: Int, now: Date, listed: [UUID]? = nil, makeID: () -> UUID = UUID.init) -> Result {
        let gone = lost(all, listed: listed, now: now), kept = all.filter { !gone.contains($0) }
        var entries: [Entry] = [], cancel: [Entry] = gone, add: [Entry] = []
        var used = Set<UUID>()
        for r in wanted {
            let fire = r.at.addingTimeInterval(r.lead + Double(delay) * 60)
            if let e = kept.first(where: { !used.contains($0.id) && $0.ringAt == r.at && same($0.name, r.name) }) {
                used.insert(e.id)
                if e.fireAt == fire && fire > now && e.again == r.leadAgain { entries.append(e); continue }
                // begun and moved by a snooze: it stays where the snooze put it; begun and sounding: it is left to sound
                if e.ringAt <= now && alive(e, now) && (e.fireAt != fire || e.fireAt <= now) { entries.append(e); continue }
                cancel.append(e)
            }
            guard fire > now else { continue }
            let n = Entry(id: makeID(), ringAt: r.at, name: r.name, fireAt: fire, again: r.leadAgain)
            entries.append(n); add.append(n)
        }
        for e in kept where !used.contains(e.id) {
            if e.ringAt <= now && alive(e, now) { entries.append(e) } else { cancel.append(e) }
        }
        return Result(entries: entries.sorted { $0.ringAt < $1.ringAt }, cancel: cancel, add: add)
    }

    // The backup of the ring in progress: one whose ring has begun and whose backup is still ahead, the alarm of that name if
    // several, else the latest to begin.
    // The alarm named may have begun up to a minute "early" by this phone's clock (a Chumby a little fast, a quick press).
    // One already sounding counts (12-11): a Stop or Snooze anywhere silences the phone's alarm for that ring too.
    static func current(_ entries: [Entry], now: Date, name: String?) -> Entry? {
        let live = entries.filter { $0.ringAt <= now && alive($0, now) }
        if let name, !name.isEmpty, let e = entries.filter({ $0.ringAt <= now.addingTimeInterval(60) && alive($0, now) && same($0.name, name) }).max(by: { $0.ringAt < $1.ringAt }) { return e }
        return live.max { $0.ringAt < $1.ringAt }
    }

    // What the Chumby's own record of ring ends (a=state "ends", newest first) says about each ring in progress here, the
    // same rule as the Mac's (push.js ringStopRow): the newest row for that alarm since it began is a "stop", made before
    // its full length played out, with no "played" back to the latest snooze: his Stop, and the backup goes. A newest
    // "snooze" moves it. Anything else (no row, "played", "replaced", a stop at the end of its length: the auto dismiss)
    // keeps it. 11-24/25: the backup rang after he woke to the Chumby, because only the Mac's quiet push told the phone of
    // a Stop on the Chumby, and iOS hands those over when it pleases.
    // `length`: the alarm's minutes (duration; 30 when unknown).
    static func fromEnds(_ entries: [Entry], ends: [RingEnd], now: Date, delay: Int, length: (String) -> Int = { _ in 30 }, lateRings: Bool = false, makeID: () -> UUID = UUID.init) -> Result {
        var r = Result(entries: entries, cancel: [], add: [])
        for e in entries where e.ringAt <= now && alive(e, now) {
            let began = e.ringAt.timeIntervalSince1970
            let rows = ends.filter { same($0.name, e.name) && $0.t >= began - 5 }.sorted { $0.t > $1.t }
            guard let top = rows.first else { continue }
            if top.kind == "snooze", let u = top.until, u > 0 {
                let fire = Date(timeIntervalSince1970: u).addingTimeInterval((e.again ?? 60) + Double(delay) * 60)
                // (held past that snooze's own time while he had the page open: not put back to it, RingOne)
                guard fire != e.fireAt, fire > now, !(e.held == true && fire < e.fireAt) else { continue }
                var n = e; n.id = makeID(); n.fireAt = fire; n.held = nil; n.last = nil; n.title = nil; n.until = Date(timeIntervalSince1970: u)
                r.entries = r.entries.map { $0.id == e.id ? n : $0 }; r.cancel.append(e); r.add.append(n)
                continue
            }
            guard top.kind == "stop" else { continue }
            var from = began, played = false
            for x in rows.dropFirst() {
                if x.kind == "snooze" { from = (x.until ?? 0) > 0 ? x.until! : x.t; break }
                if x.kind == "played" { played = true; break }
            }
            // `lateRings` (the ring-again lanes, gate B 12-22, H2): the Chumby can ring an alarm up to 30 min after its minute,
            // so a stop well past its length by the planned minute is his; only one right at the length is the auto dismiss.
            let full = from + Double(length(e.name)) * 60
            guard !played, top.t < full - 45 || (lateRings && top.t > full + 90) else { continue }
            r.entries.removeAll { $0.id == e.id }; r.cancel.append(e)
        }
        return r
    }

    // The ring that began at `at` is over without a Stop (it played out, died, or was snoozed on the Chumby where the phone
    // wasn't told): the ring's own alarm, if it is sounding, goes. One still ahead (a snooze moved it) stays. Only for the
    // shown lane: a backup outlives a ring that wasn't stopped (that is what it is for).
    static func ringOver(_ entries: [Entry], now: Date, at: Date?) -> Result {
        let gone = entries.filter { e in
            e.fireAt <= now && alive(e, now) && (at.map { abs(e.ringAt.timeIntervalSince($0)) <= 120 } ?? (e.ringAt <= now))
        }
        return Result(entries: entries.filter { e in !gone.contains { $0.id == e.id } }, cancel: gone, add: [])
    }
    // A reading of the Chumby taken at `asOf` says nothing rings or snoozes: a ring's own alarm has nothing left to show
    // once the Chumby has been quiet long enough.
    // 12-23: "long enough" was half a minute after the alarm came up, and an empty line was taken for quiet. It is not
    // quiet while the backup birdsong plays (`birdsong`: nothing goes then), and a Chumby before the 12-24 build doesn't
    // say that it plays, nor that a panel restart has cut a ring it will ring again: its line is empty through both.
    // A ring that ended properly never needs this rule: its Stop row takes the alarm away (fromEnds), or the Mac's word
    // does, or his own Stop. An empty line with none of those is a ring that died, was cut, or never began, and then the
    // Chumby may sound again with no line to show for it:
    //  - its birdsong, for an alarm that never rang, begins up to 6 min after the alarm's minute and plays up to 5;
    //  - a panel that restarted under a ring is back in 1 to 3 min and rings what it missed up to 3 min late.
    // So the phone's own alarm stays until 12 min (6 + 5, and one to spare) have passed since it came up and since this
    // phone last saw the Chumby ringing (`rang`), whichever is later, unless he stops it; a quiet reading after that ends it.
    static let quietSettle: TimeInterval = 12 * 60
    // When a quiet reading will next have something to end: the earliest moment an alarm that is up now, and was too
    // fresh to end at `asOf`, has been up long enough. Nil when nothing waits.
    static func quietNext(_ entries: [Entry], now: Date, asOf: Date, rang: Date? = nil, settle: TimeInterval = quietSettle) -> Date? {
        entries.filter { $0.fireAt <= now }.map { max($0.fireAt, rang ?? .distantPast).addingTimeInterval(settle) }.filter { $0 >= asOf }.min()
    }
    static func quiet(_ entries: [Entry], now: Date, asOf: Date, birdsong: Bool = false, rang: Date? = nil, settle: TimeInterval = quietSettle) -> Result {
        guard !birdsong else { return Result(entries: entries, cancel: [], add: []) }
        let gone = entries.filter { $0.fireAt <= now && max($0.fireAt, rang ?? .distantPast) < asOf.addingTimeInterval(-settle) }
        return Result(entries: entries.filter { e in !gone.contains { $0.id == e.id } }, cancel: gone, add: [])
    }

    // One alarm for one ring (gate, 12-11): once a backup for a ring has begun to sound (its second has passed and nothing
    // took it away), the ring's own quiet alarm for that ring, if it is sounding, goes, so only the loud one is up.
    static func yielding(_ shown: [Entry], to backups: [Entry], now: Date) -> Result {
        let loud = backups.filter { $0.fireAt <= now && alive($0, now) }
        let gone = shown.filter { s in s.fireAt <= now && alive(s, now) && loud.contains { abs($0.ringAt.timeIntervalSince(s.ringAt)) <= 120 } }
        return Result(entries: shown.filter { e in !gone.contains { $0.id == e.id } }, cancel: gone, add: [])
    }
    // One alarm up at a time, whatever rings they are for (12-29: a second alarm three minutes after the first had both rings'
    // backups up together, each asking for its own Stop). Of those iOS says are sounding, the last to begin stays, by its own
    // lane; nil when no more than one is.
    static func oneUp(_ lanes: [[Entry]], sounding: Set<UUID>) -> [Result]? {
        let up = lanes.flatMap { $0 }.filter { sounding.contains($0.id) }
        guard up.count > 1, let stays = up.max(by: { ($0.fireAt, $0.ringAt) < ($1.fireAt, $1.ringAt) }) else { return nil }
        return lanes.map { lane in
            let gone = lane.filter { sounding.contains($0.id) && $0.id != stays.id }
            return Result(entries: lane.filter { e in !gone.contains { $0.id == e.id } }, cancel: gone, add: [])
        }
    }
    // His Stop or Snooze on the ring's own alarm didn't land (the Chumby didn't answer, or hasn't confirmed): iOS has already
    // taken its alarm down, so it is put back up `after` seconds on, for the ring in progress, so the keys are there again.
    // Not when a backup for that ring is already sounding (it has the same keys), and once only: a second press that
    // doesn't land ends it, so a Chumby out of reach can't keep a silent alarm coming back.
    static func reshown(_ shown: [Entry], backups: [Entry], now: Date, name: String?, after: TimeInterval = 3, makeID: () -> UUID = UUID.init) -> Result {
        guard let e = current(shown, now: now, name: name), e.fireAt <= now, e.reshown != true,
              !backups.contains(where: { $0.fireAt <= now && alive($0, now) && abs($0.ringAt.timeIntervalSince(e.ringAt)) <= 120 })
        else { return Result(entries: shown, cancel: [], add: []) }
        var n = e; n.id = makeID(); n.fireAt = now.addingTimeInterval(after); n.reshown = true
        return Result(entries: shown.map { $0.id == e.id ? n : $0 }, cancel: [e], add: [n])
    }

    // His Snooze on a loud backup the Chumby couldn't take (not answering, not confirmed, or nothing ringing: the ring died,
    // which is what the backup is for): the phone snoozes its own alarm, as any alarm's Snooze does, to `until`. Only the
    // ones iOS says are sounding (`sounding`) move; iOS leaves an alarm sounding after a custom key until the app ends it
    // (gate, 12-11), so without this his Snooze did nothing and the backup kept blaring.
    static func snoozedHere(_ entries: [Entry], sounding: Set<UUID>, now: Date, until: Date, makeID: () -> UUID = UUID.init) -> Result {
        var r = Result(entries: entries, cancel: [], add: [])
        for e in entries where sounding.contains(e.id) && e.fireAt <= now && alive(e, now) {
            var n = e; n.id = makeID(); n.fireAt = until; n.held = nil; n.last = nil; n.title = nil; n.until = until
            r.entries = r.entries.map { $0.id == e.id ? n : $0 }; r.cancel.append(e); r.add.append(n)
        }
        return r
    }

    // He snoozed it until `until`: its backup moves to then plus the delay.
    static func snoozed(_ entries: [Entry], now: Date, name: String?, until: Date, delay: Int, makeID: () -> UUID = UUID.init) -> Result {
        guard let e = current(entries, now: now, name: name) else { return Result(entries: entries, cancel: [], add: []) }
        // already there (the card, the app's page, the Mac's push and the next reading can all report one snooze)
        let fire = until.addingTimeInterval((e.again ?? 60) + Double(delay) * 60)
        if e.fireAt == fire { return Result(entries: entries, cancel: [], add: []) }
        var n = e; n.id = makeID(); n.fireAt = fire; n.held = nil; n.last = nil; n.title = nil; n.until = until
        return Result(entries: entries.map { $0.id == e.id ? n : $0 }, cancel: [e], add: [n])
    }

    // What the bridge's quiet ring push says (payload key `ring`): null or `over` is the end of the ring, `snoozed` with
    // `until` (Unix seconds; else the alarm's snooze minutes, `snooze`, else 9) is a snooze, anything else is still ringing.
    // `stopped`: the ring is over and the Chumby logged a Stop for it (its own Stop key or the phone's), so the backup goes;
    // a plain `over` (a ring that died, played out, or a restart) keeps it.
    // `at`: when that ring began, so only its own backup goes, however late iOS hands the push over (gate, 11-19).
    // An `over` carries its ring's `at` too since 12-11, so the ring's own alarm for it, and no other, ends.
    enum Signal: Equatable { case over(at: Date?), stopped(name: String?, at: Date?), snoozed(name: String?, until: Date) }
    static func signal(_ userInfo: [AnyHashable: Any], now: Date) -> Signal? {
        guard let raw = userInfo["ring"] else { return nil }
        guard let r = raw as? [String: Any] else { return raw is NSNull ? .over(at: nil) : nil }
        if (r["over"] as? Bool) == true || (r["over"] as? NSNumber)?.boolValue == true {
            let stopped = (r["stopped"] as? Bool) == true || (r["stopped"] as? NSNumber)?.boolValue == true
            let at = ((r["at"] as? NSNumber)?.doubleValue).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
            return stopped ? .stopped(name: r["name"] as? String, at: at) : .over(at: at)
        }
        guard (r["snoozed"] as? NSNumber)?.boolValue == true else { return nil }
        let name = r["name"] as? String
        if let u = (r["until"] as? NSNumber)?.doubleValue, u > 0 { return .snoozed(name: name, until: Date(timeIntervalSince1970: u)) }
        let minutes = (r["snooze"] as? NSNumber)?.doubleValue ?? Double(r["snooze"] as? String ?? "") ?? 9
        return .snoozed(name: name, until: now.addingTimeInterval(minutes * 60))
    }
}

// One ring, one alarm screen on this phone (12-29). A ring can be shown by three things here: the card on the Lock Screen
// and in the Dynamic Island, the iPhone's own alarm (the backup, iOS's full screen), and the app's ringing page. Two at once
// each asked to be stopped. Who has the ring, at any moment:
//  1. The app in front and in his hand: the page. He came to it (opened the app, tapped the card, touched anything in it) in the
//     last three minutes, and the Chumby itself, read within ten seconds, says it rings. The iPhone's alarm is then kept a minute
//     ahead, moved on again as long as all of that holds, and never cancelled: the moment any of it stops being true (the
//     phone put down and locked, the app ended, the Chumby out of reach, nothing touched for three minutes) it rings within
//     the minute.
//  2. Else the iPhone's own alarm, from the moment it sounds: the page goes, the ring's notices go, and the Mac sends no more.
//  3. Else the card. Its notice is only its bell.
// After a Stop or Snooze pressed anywhere nothing new asks for one: the page doesn't come up while that press is on its way.
// In doubt the alarm sounds: an app that was merely left open is no sign of him.
enum RingOne {
    static let hand: TimeInterval = 180, reading: TimeInterval = 10, near: TimeInterval = 30, ahead: TimeInterval = 60
    // How long after iOS took its alarm down the page waits: his Stop on it reaches the app a moment later.
    static let settle: TimeInterval = 5
    // Opening the app is a sign of him: the first time it is in front after it was launched, ended or in the background. Not
    // each time it is made active: the iPhone's alarm over an app left open does that with nobody there (12-30, on film).
    struct Door {
        private var away = true
        mutating func left() { away = true }
        mutating func active() -> Bool { defer { away = false }; return away }
    }
    // `came`: when he last came to the app or pressed something in it.
    static func here(came: Date, now: Date) -> Bool { let t = now.timeIntervalSince(came); return t >= -1 && t < hand }
    // Whether the ring is his by the page: he is here, and the Chumby says it rings (or his press is on its way to it). The one
    // question everything below asks (12-29: the page stayed for as long as he was here, and the alarm was held only while the
    // Chumby was heard from, so with the Chumby out of reach both were up).
    // `pressed`: when his last press still on its way was made. It speaks for the ring for half a minute, the most an answer takes with
    // the Chumby in reach; out of reach it is tried for five, and the iPhone's alarm must not wait for that.
    static func his(here: Bool, heard: Date?, pressed: Date?, now: Date) -> Bool {
        func within(_ d: Date?, _ t: TimeInterval) -> Bool { d.map { now.timeIntervalSince($0) <= t } ?? false }
        return here && (within(pressed, near) || within(heard, reading))
    }
    // Whether the page may come up. `his`: as above; `alarmUp`: the iPhone's alarm is sounding; `alarmGone`: when iOS last took one down
    // by his hand; `pressing`: a Stop or Snooze from any door is on its way.
    static func comesUp(his: Bool, alarmUp: Bool, alarmGone: Date?, pressing: Bool, now: Date) -> Bool {
        guard !pressing else { return false }
        if let g = alarmGone, now.timeIntervalSince(g) < settle { return false }
        return !alarmUp || his
    }
    // Whether Home's ringing card keeps its Stop with nothing answering: for as long as that ring can still be on, or an alarm
    // of this phone's still come for it. Heard of longer ago it is only an old reading, and a Stop on it would stop nothing.
    static func stopKept(seen: Date?, now: Date) -> Bool { seen.map { now.timeIntervalSince($0) < (BackupPlan.againLeads.max() ?? 3600) + 300 } ?? false }
    // Whether the page that is up gives way to the iPhone's alarm.
    static func standsBack(his: Bool, alarmUp: Bool) -> Bool { alarmUp && !his }
    // The page, through a ring: asked at every reading that says it sounds, answers whether the page is up.
    struct Page {
        // It would have come up, or was up, and something else had the ring: it comes once that is gone and it still rings.
        private(set) var stoodBack = false
        // The iPhone's alarm that sounds now was given to the page, by a touch.
        private(set) var took = false
        // Whether the ring is his by the page (`his`, RingOne.his) with this phone's own alarm perhaps sounding: that ends only by a
        // press, on it, in the app or on the Chumby. So he must have touched the app just now (`came`), not at some time in the last
        // three minutes: the Chumby came back in reach a minute and a half after his last touch, and an alarm that had sounded for 58 s
        // went, nobody near it (12-31, on film). Once taken it stays the page's until that alarm is off.
        mutating func has(_ his: Bool, alarmUp: Bool, came: Date, now: Date) -> Bool {
            let t = now.timeIntervalSince(came)
            took = alarmUp && his && (took || (t >= -1 && t <= RingOne.reading))
            return his && (!alarmUp || took)
        }
        // `up`: the page is up now; `begins`: this reading is the first to say it sounds; `front`: the app is in front.
        mutating func sounding(up: Bool, begins: Bool, front: Bool, his: Bool, alarmUp: Bool, alarmGone: Date?, pressing: Bool, now: Date) -> Bool {
            if up {
                guard RingOne.standsBack(his: his, alarmUp: alarmUp) else { return true }
                stoodBack = true
                return false
            }
            guard front, begins || stoodBack else { return false }   // closed by him, it stays closed
            let comes = RingOne.comesUp(his: his, alarmUp: alarmUp, alarmGone: alarmGone, pressing: pressing, now: now)
            stoodBack = !comes
            return comes
        }
        mutating func quiet() { stoodBack = false; took = false }
    }
    // Whether the iPhone's alarm is kept ahead now. `page`: the page is really on the screen, not only meant to be. Only on the
    // Chumby's own word, never on a press's: a press puts the alarm ahead once, by itself (`pressed`), however often he
    // touches the page while it is tried.
    static func holds(front: Bool, page: Bool, here: Bool, heard: Date?, now: Date) -> Bool { front && page && his(here: here, heard: heard, pressed: nil, now: now) }
    // The alarms kept ahead, one result per lane, `lanes` in the order they come (the +90 s one, the second, the repeats).
    // Nil when nothing is due within half a minute and nothing sounds. When one is, those due by half a minute after the time
    // it moves to go with it (12-30, on film: two were kept ahead a second apart, both to sound once he had gone), and one
    // stands for all: the latest ring's, in the last lane it has, so a Stop of that ring takes it and there is always one to come.
    static func held(_ lanes: [[BackupPlan.Entry]], now: Date, makeID: () -> UUID = UUID.init) -> [BackupPlan.Result]? {
        func by(_ e: BackupPlan.Entry, _ within: TimeInterval) -> Bool { e.ringAt <= now.addingTimeInterval(60) && BackupPlan.alive(e, now) && e.fireAt <= now.addingTimeInterval(within) }
        func due(_ e: BackupPlan.Entry) -> Bool { by(e, ahead + near) }
        guard lanes.contains(where: { $0.contains { by($0, near) } }) else { return nil }
        let all = lanes.enumerated().flatMap { i, lane in lane.filter(due).map { (lane: i, entry: $0) } }
        guard let kept = all.max(by: { ($0.entry.ringAt, $0.lane) < ($1.entry.ringAt, $1.lane) }) else { return nil }
        let last = kept.lane, stays = kept.entry
        return lanes.enumerated().map { i, lane in
            var r = BackupPlan.Result(entries: lane, cancel: lane.filter(due), add: [])
            guard !r.cancel.isEmpty else { return r }
            r.entries.removeAll(where: due)
            if i == last { var n = stays; n.id = makeID(); n.fireAt = now.addingTimeInterval(ahead); n.held = true
                if all.contains(where: { $0.entry.waited == true && $0.entry.ringAt == n.ringAt }) { n.waited = true }
                r.entries.append(n); r.add = [n] }
            return r
        }
    }
    // A Snooze just pressed (a Stop: `stopPressed`), on its way to the Chumby: any alarm of this phone's still sounding, or due while the
    // Chumby answers, goes a minute ahead, as `held` has it (12-30, on film: with the app asleep two had come to sound; his Stop
    // took one down and the other came up two seconds later, until the Chumby had confirmed). Confirmed, the press takes it
    // away; failed, it rings. Nil when nothing would come: the one he stopped asks for no new one by itself.
    // `alarm`: his Stop was on the iPhone's own alarm, this one by its id ("": one set by a build before 12-30, which doesn't
    // say). iOS can still list it as sounding as the press arrives, and it was set again a minute ahead, at every Stop, for as
    // long as the Chumby didn't answer (gate, 12-30). It is left as it is; and whatever is told, a ring's alarms are put ahead
    // by a press once only. After that they keep their own times: one he hasn't stopped still comes, and stays.
    static func pressed(_ lanes: [[BackupPlan.Entry]], sounding: Set<UUID>, alarm: String? = nil, now: Date) -> [BackupPlan.Result]? {
        let all = lanes.flatMap { $0 }, begun = all.filter { $0.ringAt <= now && $0.fireAt <= now && BackupPlan.alive($0, now) }
        let his = alarm.flatMap { a in all.first { $0.id.uuidString == a } ?? (begun.count == 1 ? begun[0] : nil) }
        let done = Set(all.filter { $0.waited == true }.map(\.ringAt))
        func stays(_ e: BackupPlan.Entry) -> Bool { e.id == his?.id || done.contains(e.ringAt) }
        let others = lanes.map { $0.filter { !stays($0) } }
        guard others.contains(where: { $0.contains { sounding.contains($0.id) || ($0.fireAt > now && $0.fireAt <= now.addingTimeInterval(near) && $0.ringAt <= now.addingTimeInterval(60)) } }),
              let r = held(others, now: now) else { return nil }
        return zip(lanes, r).map { lane, x in
            func once(_ e: BackupPlan.Entry) -> BackupPlan.Entry { var n = e; if x.add.contains(where: { $0.id == e.id }) { n.waited = true }; return n }
            return BackupPlan.Result(entries: lane.filter(stays) + x.entries.map(once), cancel: x.cancel, add: x.add.map(once))
        }
    }
    // A Stop, as it is pressed, from every door (12-31): of that ring's alarms exactly one stays, the next at its own time, for a Stop that
    // never reaches the Chumby; every other goes, those sounding and those kept ahead only because he was here with them. (It was: the
    // page's Stop with nothing answering had an alarm come a minute later and the ring's own 45 s after that.) Confirmed, that one goes
    // too. Two of its own making: one due within half a minute waits a minute for the answer, once, or it would come up over
    // "Stopping…"; and with none left of the ring's own, the one kept ahead stays. The one that stayed, stopped as it sounds, leaves none;
    // a second press before then changes nothing. Nil when there is nothing to change.
    // `alarm`: as for `pressed`; the one he stopped is left in the lists, so a Stop confirmed later still ends the ring by it.
    static func stopPressed(_ lanes: [[BackupPlan.Entry]], alarm: String? = nil, now: Date, makeID: () -> UUID = UUID.init) -> [BackupPlan.Result]? {
        let ended = BackupPlan.stopped(lanes, now: now), all = ended.flatMap(\.cancel)
        guard let ring = all.map(\.ringAt).max() else { return nil }
        let his = alarm.flatMap { a in all.first { $0.id.uuidString == a } ?? { let b = all.filter { $0.fireAt <= now }; return b.count == 1 ? b[0] : nil }() }
        let mine = all.filter { $0.ringAt == ring && $0.id != his?.id }, comes = mine.filter { $0.fireAt > now }
        func first(_ l: [BackupPlan.Entry]) -> BackupPlan.Entry? { l.min { $0.fireAt < $1.fireAt } }
        // (one that stayed at an earlier press is the last there is, whether it is still to come or not)
        var stays = all.contains { $0.ringAt == ring && $0.last == true } ? first(comes.filter { $0.last == true }) : first(comes.filter { $0.held != true }) ?? first(comes)
        let old = stays
        if let e = stays, e.last != true {
            stays?.last = true
            if e.held != true, e.fireAt <= now.addingTimeInterval(near) { stays?.id = makeID(); stays?.fireAt = now.addingTimeInterval(ahead); stays?.held = true }
        }
        let r = zip(lanes, ended).map { lane, x in
            let gone = x.cancel.filter { $0.id != his?.id && $0.id != stays?.id }, here = lane.contains { $0.id == old?.id }
            return BackupPlan.Result(entries: lane.filter { e in !gone.contains { $0.id == e.id } && e.id != stays?.id } + (here ? [stays!] : []),
                                     cancel: gone, add: here && stays?.id != old?.id ? [stays!] : [])
        }
        return zip(r, lanes).allSatisfy { Set($0.entries.map(\.id)) == Set($1.map(\.id)) } && stays == old ? nil : r
    }
    // The Stop found no way to the Chumby, or the Chumby answered and rings on: the one that stays says so, in its title (iOS takes one
    // line from an app). Not known which (it took the Stop and hasn't confirmed it): its own words. The new one is set
    // before the old goes, and refused, the old one stays (ChumbyBackupAlarm.commit). Not in its last seconds.
    static let unreached = "Can’t reach the Chumby", wentOn = "Chumby didn’t stop"
    static func title(_ out: RingOutcome) -> String? { if case .failed(let why) = out { return why == RingSend.cantStop ? unreached : wentOn }; return nil }
    // Out of reach, what the ringing card says beside its Stop about the press; nil: when it rang. (12-31, on film: after a Snooze that
    // couldn't get there it said "Didn't stop. Try again.")
    static func note(stopping: Bool, snoozing: Bool, gaveUp: Bool, failed: String?) -> String? {
        if stopping { return "Or stop it\non the Chumby." }
        if snoozing { return "Or snooze it\non the Chumby." }
        if gaveUp { return "Couldn’t stop it.\nTry again." }
        return failed.map { $0 == RingSend.cantSnooze || $0.hasPrefix("Didn’t snooze") ? "Couldn’t\nsnooze it." : "Didn’t stop.\nTry again." }
    }
    // A Stop the Chumby answered and rang on after, pressed on the iPhone's alarm from another app: iOS has put the alarm away, and
    // nothing on that screen says it still rings (12-31). A silent notice does. Not over the open app, whose page and card say it, nor on
    // a locked phone with the ring's card up, which says it and has its Stop.
    static func notice(_ out: RingOutcome, front: Bool, locked: Bool, card: Bool) -> (title: String, body: String)? {
        guard title(out) == wentOn, !front, !(locked && card) else { return nil }
        return (wentOn, "Try again.")
    }
    static func reworded(_ lanes: [[BackupPlan.Entry]], title: String, now: Date, makeID: () -> UUID = UUID.init) -> (lane: Int, result: BackupPlan.Result)? {
        for (i, lane) in lanes.enumerated() {
            guard let e = lane.first(where: { $0.last == true && $0.title != title && $0.ringAt <= now && $0.fireAt > now.addingTimeInterval(reading) }) else { continue }
            var n = e; n.id = makeID(); n.title = title
            return (i, BackupPlan.Result(entries: lane.filter { $0.id != e.id } + [n], cancel: [e], add: [n]))
        }
        return nil
    }
    // iOS refused to take one away: whether it has it still. An alarm already gone is refused too, and that one is gone; with no word
    // from iOS it is taken to be there.
    static func stillThere(_ id: UUID, listed: [UUID]?) -> Bool { listed?.contains(id) ?? true }
    // Which alarms sound, of those iOS tells of: its word can come late, and one this app has taken away sounds no more
    // (12-30, on film: "up, gone" heard in the second after the page had taken the ring, which put the page down again).
    static func sounding(_ told: Set<UUID>, taken: Set<UUID>) -> Set<UUID> { told.subtracting(taken) }
}

// One to one (Richard, 11-30: "can u get one to one"): the phone says "Alarm ringing" at the Chumby's own second, from its
// own list of the rings coming (BackupPlan.rings), instead of 1 to 4 s later when the Mac has seen the ring. Each ring's
// notice is "chumby-ring-<its minute since 1970>", and the Mac sends its own for that ring under the same id
// (apns-collapse-id), so the Mac's replaces the phone's in place and there is only ever one. The next ring alone may also
// have its Lock Screen card scheduled to start at that second (iOS counts scheduled cards against its limit of cards).
enum RingSchedule {
    static let prefix = "chumby-ring-"
    // A day ahead: iOS keeps 64 pending notifications for the whole app, and the list is planned again at every read.
    static let window: TimeInterval = 24 * 3600, limit = 12
    // Too close to plan: it would arrive after the ring had begun.
    static let lead: TimeInterval = 2
    // Never before the Chumby (12-03, Richard: "the alarm notif came like a few seconds before the start then cancelled
    // itself"). The Chumby starts a ring 0 to 3 s after its minute: its own note of each ring (a=hist "rings", whole
    // seconds) read +1, 0, +2, +2, +1, +2, +1, 0 s over the last eight, and the Mac first sees it 1.4 to 2.7 s in. So the
    // phone's notice and card come up this long after the minute, by the Chumby's clock (`skew`), a second or two late
    // rather than early; the Mac's notice for the ring follows and takes their place silently.
    static let late: TimeInterval = 3
    // Seconds after the ring's minute the phone's own notice and card come up, with the Chumby's clock `skew` seconds
    // ahead of the phone's (ChumbyClock.skew), in whole seconds as a notification's time has, rounded later. The skew is
    // never read as more than it is (ChumbyClock), so a Chumby running ahead is never met early either.
    static func lateBy(skew: TimeInterval) -> TimeInterval { (late - skew).rounded(.up) }
    static func minute(_ at: Date) -> Int { Int((at.timeIntervalSince1970 / 60).rounded(.down)) }
    static func id(_ at: Date) -> String { prefix + String(minute(at)) }
    static func isOurs(_ id: String) -> Bool { id.hasPrefix(prefix) && Int(id.dropFirst(prefix.count)) != nil }

    // `at` is the ring's minute (its id, its words, what the Mac matches); `fire` is the phone's second for it.
    struct Slot: Equatable {
        var id: String; var at: Date; var name: String; var sound: String; var card: Bool
        var lateBy: TimeInterval = 0
        var fire: Date { at.addingTimeInterval(lateBy) }
    }
    // The rings within the window, one per minute (two alarms in one minute are one ring on the Chumby), soonest first.
    // `cards`: whether the soonest may have a card scheduled (Live Activities on, the app in front, or one already there).
    static func plan(_ rings: [BackupPlan.Ring], now: Date, cards: Bool, skew: TimeInterval = 0, window: TimeInterval = RingSchedule.window, limit: Int = RingSchedule.limit) -> [Slot] {
        var out: [Slot] = [], seen = Set<Int>()
        let by = lateBy(skew: skew)
        for r in rings.sorted(by: { $0.at < $1.at }) where r.at > now.addingTimeInterval(lead) && r.at <= now.addingTimeInterval(window) {
            guard seen.insert(minute(r.at)).inserted else { continue }
            out.append(Slot(id: id(r.at), at: r.at, name: r.name, sound: r.sound, card: cards && out.isEmpty, lateBy: by))
            if out.count == limit { break }
        }
        return out
    }
    // A ring that is just beginning: its minute has come (or is `lead` away, too close to plan) and its notice and card are
    // still to come up, a few seconds on. A plan made now would not have it any more and would take both away as they were
    // about to show (12-25, the replay: the app woken in those very seconds, and no card all through the ring). Until when
    // to leave everything as it is; nil when no ring is that close.
    static func beginning(_ waiting: [Date], lateBy: TimeInterval, now: Date) -> Date? {
        let after = min(max(lateBy, 0), 35) + 1
        return waiting.filter { $0 <= now.addingTimeInterval(lead) && now < $0.addingTimeInterval(after) }.map { $0.addingTimeInterval(after) }.max()
    }
    static func at(_ id: String) -> Date? { isOurs(id) ? Int(id.dropFirst(prefix.count)).map { Date(timeIntervalSince1970: Double($0) * 60) } : nil }
    // Of the phone's pending ring notices, those no longer in the plan (skipped, moved, deleted, switched off).
    static func stale(pending: [String], plan: [Slot]) -> [String] {
        let keep = Set(plan.map(\.id))
        return pending.filter { isOurs($0) && !keep.contains($0) }
    }
    // The words, as the Mac's push says them ("Alarm ringing · 7:30 AM", "Work · Pandora: Today's Hits"), so its
    // replacement reads the same.
    static func words(_ s: Slot) -> (title: String, body: String) {
        let body = [BackupPlan.shown(s.name), s.sound].filter { !$0.isEmpty }.joined(separator: " · ")
        return ("Alarm ringing · \(s.at.formatted(date: .omitted, time: .shortened))", body.isEmpty ? "On the Chumby" : body)
    }
    // What the Mac is told: every second planned, and the card's id for the one that has a card.
    static func note(_ plan: [Slot], cardID: String?) -> [String: Any] {
        var d: [String: Any] = ["kind": "ring-plan", "rings": plan.map { Int($0.at.timeIntervalSince1970) }]
        // How many seconds after each minute the phone's own notice and card come up: the Mac's notice waits for them.
        if let by = plan.first?.lateBy, by > 0 { d["late"] = Int(by) }
        if let c = plan.first(where: \.card), let cardID { d["cards"] = [["at": Int(c.at.timeIntervalSince1970), "id": cardID]] }
        return d
    }
}
