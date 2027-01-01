import Foundation
import WidgetKit
import Security
#if os(iOS)
import ActivityKit
#endif

// The Chumby's own CGI API. Reads are open on the network; writes need the device's token.
struct Sys: Decodable, Equatable {
    var up = 0, memFree = 0, memTotal = 0, pspFree = 0, wifi = -1, vol = -1, shuffle = 0, wall = 0, night = 0
    var load = 0.0
    var airplayOn = false
    var chan = "", cp = "", lock = ""
    // What the alarm panel is doing: "r\tname\tsound" while one rings, "s\tname\tsound" while one snoozes, else empty.
    var ring = ""
    // A nap the Chumby keeps itself (cmd nap): when it's due, in seconds since 1970, or 0.
    var nap = 0
    // How often the watchdog has had to unfreeze it, and when it last did.
    var resets = 0, resetAt = 0
    var tw: [String] = []
    // How the X widget goes through each account's tweets: latest, popular or random (oldest only if the old web page set it).
    var xorder = "latest"
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Key.self)
        up = try c.decodeIfPresent(Int.self, forKey: .up) ?? 0
        memFree = try c.decodeIfPresent(Int.self, forKey: .memFree) ?? 0
        memTotal = try c.decodeIfPresent(Int.self, forKey: .memTotal) ?? 0
        pspFree = try c.decodeIfPresent(Int.self, forKey: .pspFree) ?? 0
        wifi = try c.decodeIfPresent(Int.self, forKey: .wifi) ?? -1
        vol = try c.decodeIfPresent(Int.self, forKey: .vol) ?? -1
        shuffle = try c.decodeIfPresent(Int.self, forKey: .shuffle) ?? 0
        wall = try c.decodeIfPresent(Int.self, forKey: .wall) ?? 0
        night = try c.decodeIfPresent(Int.self, forKey: .night) ?? 0
        load = try c.decodeIfPresent(Double.self, forKey: .load) ?? 0
        airplayOn = try c.decodeIfPresent(Bool.self, forKey: .airplayOn) ?? false
        chan = try c.decodeIfPresent(String.self, forKey: .chan) ?? ""
        cp = try c.decodeIfPresent(String.self, forKey: .cp) ?? ""
        lock = try c.decodeIfPresent(String.self, forKey: .lock) ?? ""
        ring = (try? c.decodeIfPresent(String.self, forKey: .ring)) ?? ""
        nap = (try? c.decodeIfPresent(Int.self, forKey: .nap)) ?? 0
        resets = (try? c.decodeIfPresent(Int.self, forKey: .resets)) ?? 0
        resetAt = (try? c.decodeIfPresent(Int.self, forKey: .resetAt)) ?? 0
        tw = try c.decodeIfPresent([String].self, forKey: .tw) ?? []
        xorder = (try? c.decodeIfPresent(String.self, forKey: .xorder)) ?? "latest"
    }
    enum Key: String, CodingKey { case up, memFree, memTotal, pspFree, wifi, vol, shuffle, wall, night, load, airplayOn, chan, cp, lock, tw, xorder, ring, nap, resets, resetAt }
    // The alarm ringing or snoozing right now, from the panel's own report.
    struct Ringing: Equatable { var snoozed: Bool; var name: String; var sound: String }
    var ringing: Ringing? {
        let parts = ring.components(separatedBy: "\t")
        guard let k = parts.first, k == "r" || k == "s" else { return nil }
        return Ringing(snoozed: k == "s", name: parts.count > 1 ? parts[1] : "", sound: parts.count > 2 ? parts[2] : "")
    }
}

// Where the Chumby's clock is, when that isn't where the phone's is. A repeating alarm is "7:00 by the Chumby's clock":
// worked out in the phone's own time zone while he's away, "rings in" was hours out and a skip was pinned to the wrong
// ring (the minute sent is the ring's, and the Chumby matched the next ring at or after it: the following day's). Read
// from each state the Chumby sends ("local" beside "now"). At home the two agree and the phone's own calendar is used,
// which also knows when the clocks change.
enum ChumbyClock {
    private static let lock = NSLock()
    private static var offset: Int?
    static func note(local: String?, now: Double?) {
        guard let local, let now, local.count >= 16 else { return }
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let p = local.split { !$0.isNumber }.compactMap { Int($0) }
        guard p.count >= 5, let wall = utc.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: p[3], minute: p[4])) else { return }
        // To the quarter hour: "local" carries no seconds.
        let off = Int(((wall.timeIntervalSince1970 - now) / 900).rounded()) * 900
        let here = TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: now))
        lock.lock(); offset = off == here || abs(off) > 14 * 3600 ? nil : off; lock.unlock()
    }
    static func reset() { lock.lock(); offset = nil; samples = []; lock.unlock() }
    // How far the Chumby's clock runs ahead of the phone's, in seconds (12-03), so the phone's own "Alarm ringing" comes
    // by the Chumby's clock (RingSchedule.lateBy). Each state gives one reading: its "now" (whole seconds, taken as the
    // Chumby answered) less the phone's clock as it arrives. A reading can only come out low (the seconds cut off, the
    // trip, the Mac's copy of an older answer), so the highest of the last half hour is the best; one more than two
    // minutes out is an old copy or a made-up clock, and says nothing. Unknown is 0.
    private static var samples: [(at: Double, skew: Double)] = []
    static func note(chumbyNow now: Double?, here: Double = Date().timeIntervalSince1970) {
        guard let now, abs(now - here) < 120 else { return }
        lock.lock(); samples = Array((samples.filter { here - $0.at < 1800 } + [(here, now - here)]).suffix(48)); lock.unlock()
    }
    // The same answer once its age is known (the Mac says how old its copy is, counted from the Chumby's answer, so never too
    // much). Without it a list read from a copy 8 s old put the Chumby 8 s behind, and the ring's card, the notice and the
    // Mac's own notice that waits for them all came that much late (12-25, the replay: "Alarm ringing" 13 s into the ring).
    static func note(chumbyNow now: Double?, age: TimeInterval) {
        guard let now, age > 0, age < 60 else { return }
        note(chumbyNow: now + age)
    }
    static var skew: TimeInterval {
        lock.lock(); let best = samples.map(\.skew).max(); lock.unlock()
        guard let best, abs(best) <= 30 else { return 0 }
        return best
    }
    // The calendar alarms ring by.
    static var calendar: Calendar {
        lock.lock(); let off = offset; lock.unlock()
        guard let off, let zone = TimeZone(secondsFromGMT: off) else { return .current }
        var c = Calendar.current; c.timeZone = zone
        return c
    }
}

struct Alarm: Codable, Identifiable, Equatable {
    var id = 0     // its place in the list, so rows keep their identity across refreshes
    var name = "", enabled = "1", time = "420", when = "daily", type = "beep", arg = "Beep", param = ""
    var param_description = "Beep", duration = "30", snooze = "9", auto_dismiss = "0"
    // No stock backup beeper: it stops the control panel and beeps over the widgets with no alarm screen (a nap did that on
    // 2026-11-05). His own alarms all carry backup 0; new ones and naps do too. The delay still has to be 1 to 120: the
    // Chumby turns down a save with any other (do_save, "bad number"), and "0" there cost every nap and new alarm from 11-05.
    var action = "", action_param = "", backup = "0", backupDelay = "5"
    // "1" on a calendar alarm that keeps its own sound, snooze and length rather than the shared calendar set (chumby
    // 2c90cc9: saved with I_own=1, read back as own="1"). Every save that carries it must send it again, or the Chumby
    // puts the shared set back, which alarmForm does from this.
    var own = ""
    var isOwn: Bool { own == "1" && isCalendar }
    enum CodingKeys: String, CodingKey { case name, enabled, time, when, type, arg, param, param_description, duration, snooze, auto_dismiss, action, action_param, backup, backupDelay, own }
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func s(_ k: CodingKeys, _ f: String) throws -> String { try c.decodeIfPresent(String.self, forKey: k) ?? f }
        name = try s(.name, ""); enabled = try s(.enabled, "0"); time = try s(.time, "0"); when = try s(.when, "daily")
        type = try s(.type, "beep"); arg = try s(.arg, ""); param = try s(.param, ""); param_description = try s(.param_description, "")
        duration = try s(.duration, "30"); snooze = try s(.snooze, "9"); auto_dismiss = try s(.auto_dismiss, "0")
        action = try s(.action, ""); action_param = try s(.action_param, ""); backup = try s(.backup, "1"); backupDelay = try s(.backupDelay, "5")
        own = try s(.own, "")
    }
    var isPlaceholder: Bool { enabled == "0" && time == "0" && name.isEmpty && type == "beep" }
    static let calendarPrefix = "Calendar: "
    var isCalendar: Bool { name.hasPrefix(Alarm.calendarPrefix) }
    // One of his own alarms set to ring once (12-21/22): it has a time it's set for, never a "usual" one. A calendar day's
    // alarm is once on the Chumby too, but its usual time is the calendar's, so it keeps "usual".
    var setOnce: Bool { when == "once" && !isCalendar }
    // Made and cleared by the Chumby or the nap button; never switched off by a new alarm (chalarm.c is_helper).
    var isHelper: Bool { name == "Catch-up" || name == "Nap" }
    // How the Chumby tells one alarm from another when it decides what's new (chalarm.c newest_wins).
    var key: String { name + "|" + when + "|" + time }
    // The same alarm, wherever it sits in the list.
    func same(_ o: Alarm) -> Bool { var x = o; x.id = id; return x == self }
    // How another alarm sounds and what it does after, leaving this one's name, time, day and on or off alone.
    mutating func takeSettings(from t: Alarm) {
        type = t.type; arg = t.arg; param = t.param; param_description = t.param_description
        duration = t.duration; snooze = t.snooze; auto_dismiss = t.auto_dismiss
        action = t.action; action_param = t.action_param; backup = t.backup; backupDelay = t.backupDelay
    }
    var isOn: Bool { enabled == "1" }
    // How a message names it: the calendar's by their event, your own by name or time.
    var spoken: String {
        if isCalendar { return "“" + name.dropFirst(Alarm.calendarPrefix.count) + "”" }
        return name.isEmpty ? "your \(clock) \(meridiem) alarm" : "“\(name)”"
    }
    // Minutes after local midnight. A one-off stores absolute minutes since 1970.
    var localMinutes: Int {
        guard when == "once", let t = Double(time) else { return Int(time) ?? 0 }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: t * 60))
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
    var clock: String {
        let h = localMinutes / 60 % 24, m = localMinutes % 60
        return String(format: "%d:%02d", h % 12 == 0 ? 12 : h % 12, m)
    }
    var meridiem: String { localMinutes / 60 % 24 < 12 ? "AM" : "PM" }
    static let dayKeys = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    var whenText: String {
        switch when {
        case "once": return Date(timeIntervalSince1970: (Double(time) ?? 0) * 60).formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        case "daily": return "Every day"
        case "weekday": return "Weekdays"
        case "weekend": return "Weekends"
        default: return Alarm.dayKeys.firstIndex(of: when).map { Calendar.current.weekdaySymbols[$0] + "s" } ?? when
        }
    }
    // When it rings, unless its name already says so ("Weekend · Weekends" said nothing twice).
    var whenUnlessNamed: String {
        let w = whenText
        return name.range(of: w, options: [.caseInsensitive, .diacriticInsensitive]) != nil || w.lowercased().hasPrefix(name.lowercased()) && !name.isEmpty ? "" : w
    }
    var soundText: String {
        if type == "none" { return "Silent" }
        if type == "beep" { return arg.isEmpty ? "Beep" : arg }
        if type == "widget" { return "Chumby app" }
        if arg == "directurl" { return param_description.isEmpty ? "Radio stream" : param_description }
        if arg == "pandora" { return "Pandora: " + (param_description.isEmpty ? "station" : param_description) }
        return param_description.isEmpty ? (arg.isEmpty ? "Music" : arg) : param_description
    }
    func nextFire(after now: Date = Date(), calendar cal: Calendar = ChumbyClock.calendar) -> Date? {
        guard isOn, let t = Double(time) else { return nil }
        if when == "once" { let d = Date(timeIntervalSince1970: t * 60); return d > now ? d : nil }
        for i in 0..<8 {
            guard let day = cal.date(byAdding: .day, value: i, to: now),
                  let d = cal.date(bySettingHour: Int(t) / 60, minute: Int(t) % 60, second: 0, of: day), d > now else { continue }
            let w = cal.component(.weekday, from: d) - 1
            if when == "daily" || (when == "weekday" && w > 0 && w < 6) || (when == "weekend" && (w == 0 || w == 6)) || when == Alarm.dayKeys[w] { return d }
        }
        return nil
    }
}

struct Stream: Codable, Identifiable, Equatable { var id = ""; var name = ""; var url = ""; var mimetype = "audio/mpeg"
    var key: String { id + url } }
struct NamedID: Decodable, Identifiable, Hashable { let id: String; let name: String }
struct MineWidget: Decodable, Identifiable { let name: String; let secs: Int; var id: String { name } }
struct ScheduleItem: Codable, Identifiable, Equatable { var id = 0; var time = "22:00"; var cmd = "night"; var val = "on"
    enum CodingKeys: String, CodingKey { case time, cmd, val } }

struct ChumbyState: Decodable {
    var volume = 100, fade = -1, shuffle = 0
    var pending = false
    var alarms: [Alarm] = []
    var streams: [Stream] = []
    var tones: [String] = []
    var channels: [NamedID] = []
    var pandora: [NamedID] = []
    var pandoraScan = "", channel = ""
    // The last station asked for by its link (a=pstation): "KEY<TAB>ok<TAB>ID<TAB>NAME", "KEY<TAB>err<TAB>why" or
    // "KEY<TAB>wait<TAB>", KEY being what the asker sent. Empty on a Chumby that can't, or hasn't been asked.
    var pandoraAdd = ""
    var schedule: [ScheduleItem] = []
    var channelNames: [String] = []
    var widgetNames: [String] = []
    var mine: [MineWidget] = []
    // Alarms that came due while it was frozen, off or restarting; `silent`: it rang, but the Chumby heard no sound from it.
    struct Missed: Decodable, Identifiable, Hashable { let at: Double; let rang: Bool; var silent: Bool? = nil; let name: String; var id: String { "\(at) \(name)" } }
    var missed: [Missed] = []
    // The one set of settings every calendar alarm rings with, once one has been saved as it. Null until then.
    var calTpl: Alarm?
    // Whether a day the calendar wakes you keeps your repeating alarms quiet: 1 or 0. Missing on a Chumby too old for it.
    var calOverride: Int?
    // The one alarm time skipped by hand (the panel's own SKIP), until it passes. `skipKnown` is false on a Chumby too old to skip.
    var skipped: SkippedAlarm?
    var skipKnown = false
    // The panel's own report of a ringing or snoozing alarm; `until` is when a snooze rings again (0 if not known).
    var ringingNow: RingReport?
    // The newest song Pandora logged (the Chumby adds it to its state), so a new one shows without reading the history.
    var song: Song?
    // The newest alarm to start ringing, or nil (a Chumby too old to log rings has no "rang").
    var rang: Ring?
    // Whether the panel's music player is playing something, from its own report ("music": {…, playing} or null).
    var musicPlaying = false
    // What it holds, when it holds something: for a Pandora station, its number and name (a station played from the app
    // or from the Chumby's own Music screen, 11-25).
    var music: MusicReport?
    // The Chumby's own clock as it answered, in seconds since 1970. Alarms ring by this clock, not the phone's.
    var now: Double?
    var chumbyNow: Date? { now.map { Date(timeIntervalSince1970: $0) } }
    // The ring watch's escalation, [FIRST, AGAIN] seconds (/psp/alarm_escalate); nil from a Chumby that doesn't say.
    var escalate: [Int]?
    // The alarm list as one number, sent back with a save so the Chumby turns down one built on an old list (12-24). Nil
    // from a Chumby that has none.
    var rev: String?
    // The days a calendar alarm came due while on, "YYYYMMDD" by the Chumby's clock (/psp/chalarm_caldays, the panel hook's
    // chCalMark; 11-25). The panel switches a once alarm off as it comes due, so the list alone can't show these days.
    var calDays: Set<String> = []
    // How the newest rings ended, newest first (as a=hist "ends"), so a Stop on the Chumby reaches the backup alarm
    // with any state read, not only by the Mac's quiet push.
    var ends: [RingEnd] = []
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Key.self)
        now = (try? c.decodeIfPresent(Double.self, forKey: .now)) ?? nil
        ChumbyClock.note(local: (try? c.decodeIfPresent(String.self, forKey: .local)) ?? nil, now: now)
        ChumbyClock.note(chumbyNow: now)
        // Unknown stays unknown (-1) and is never sent, so a save can't set his alarm volume to a default 100.
        volume = (try? c.decodeIfPresent(Int.self, forKey: .volume)) ?? -1
        fade = try c.decodeIfPresent(Int.self, forKey: .fade) ?? -1
        shuffle = try c.decodeIfPresent(Int.self, forKey: .shuffle) ?? 0
        pending = try c.decodeIfPresent(Bool.self, forKey: .pending) ?? false
        alarms = try c.decodeIfPresent([Alarm].self, forKey: .alarms) ?? []
        streams = try c.decodeIfPresent([Stream].self, forKey: .streams) ?? []
        tones = try c.decodeIfPresent([String].self, forKey: .tones) ?? []
        channels = try c.decodeIfPresent([NamedID].self, forKey: .channels) ?? []
        pandora = try c.decodeIfPresent([NamedID].self, forKey: .pandora) ?? []
        pandoraScan = try c.decodeIfPresent(String.self, forKey: .pandoraScan) ?? ""
        pandoraAdd = (try? c.decodeIfPresent(String.self, forKey: .pandoraAdd)) ?? ""
        channel = try c.decodeIfPresent(String.self, forKey: .channel) ?? ""
        schedule = try c.decodeIfPresent([ScheduleItem].self, forKey: .schedule) ?? []
        // The same time doing the same thing twice is one entry (his list held "22:00 night" twice on 11-10): shown
        // once, and written back once at the next change.
        var seen = Set<String>()
        schedule = schedule.filter { seen.insert($0.time + "|" + $0.cmd + "|" + $0.val).inserted }
        channelNames = try c.decodeIfPresent([String].self, forKey: .channelNames) ?? []
        widgetNames = try c.decodeIfPresent([String].self, forKey: .widgetNames) ?? []
        mine = try c.decodeIfPresent([MineWidget].self, forKey: .mine) ?? []
        missed = try c.decodeIfPresent([Missed].self, forKey: .missed) ?? []
        calTpl = (try? c.decodeIfPresent(Alarm.self, forKey: .calTpl)) ?? nil
        calOverride = (try? c.decodeIfPresent(Int.self, forKey: .calOverride)) ?? nil
        skipKnown = c.contains(.skipped)
        skipped = (try? c.decodeIfPresent(SkippedAlarm.self, forKey: .skipped)) ?? nil
        ringingNow = (try? c.decodeIfPresent(RingReport.self, forKey: .ringing)) ?? nil
        song = (try? c.decodeIfPresent(Song.self, forKey: .song)) ?? nil
        rang = (try? c.decodeIfPresent(Ring.self, forKey: .rang)) ?? nil
        music = (try? c.decodeIfPresent(MusicReport.self, forKey: .music)) ?? nil
        musicPlaying = music?.playing ?? false
        escalate = (try? c.decodeIfPresent([Int].self, forKey: .escalate)) ?? nil
        rev = (try? c.decodeIfPresent(String.self, forKey: .rev)) ?? nil
        calDays = Set((try? c.decodeIfPresent([String].self, forKey: .caldays)) ?? [])
        ends = (try? c.decodeIfPresent([RingEnd].self, forKey: .ends)) ?? []
        reindex()
    }
    mutating func reindex() {
        for i in alarms.indices { alarms[i].id = i }
        for i in schedule.indices { schedule[i].id = i }
    }
    enum Key: String, CodingKey { case rev, caldays, ends, escalate, missed, volume, fade, shuffle, pending, alarms, streams, tones, channels, pandora, pandoraScan, pandoraAdd, local, channel, schedule, channelNames, widgetNames, mine, calTpl, calOverride, skipped, ringing, music, song, rang, now }
}

// The panel's own SKIP, pinned to one alarm and one minute ({"name","at","when"}).
struct SkippedAlarm: Decodable, Equatable {
    var name: String
    var at: Double
    var when: String
    var date: Date { Date(timeIntervalSince1970: at) }
}

struct MusicReport: Decodable, Hashable {
    var playing: Bool
    // The panel's source: "pandora", "shoutcast", … ; its label (a Pandora station's name); and its state (a Pandora
    // station's number, "NUMBER##NAME" from the hook before 11-25).
    var source = "", label = "", state = ""
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        // The panel may say true/false or 1/0.
        if let b = try? c.decode(Bool.self, forKey: .playing) { playing = b }
        else { playing = ((try? c.decode(Int.self, forKey: .playing)) ?? 0) != 0 }
        source = (try? c.decodeIfPresent(String.self, forKey: .source)) ?? ""
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? ""
        state = (try? c.decodeIfPresent(String.self, forKey: .state)) ?? ""
    }
    enum K: String, CodingKey { case playing, source, label, state }
    // The Pandora station playing, by its number; nil for anything else or nothing playing.
    var pandoraStation: String? {
        guard playing, source == "pandora", !state.isEmpty else { return nil }
        return state.components(separatedBy: "##").first
    }
}
// A song Pandora logged: in the history, and the newest one in the Chumby's own state. Here, so the widgets see it too.
struct Song: Codable, Identifiable, Hashable { let t: Double; let title: String; let artist: String; let album: String; var id: String { "\(t)\(title)" } }
// An alarm that started ringing, as the Chumby logs it (a=hist "rings", a=state "rang"): when, and the alarm's name. A
// once-only calendar alarm leaves the alarm list after it fires, so "Woke up to" pairs songs with these, not the list.
struct Ring: Codable, Hashable { let t: Double; let name: String }
// How a ring ended, as the panel hook logs it (a=hist and a=state "ends"): "stop" (the alarm screen put away: his Stop on
// the Chumby or the phone, or the auto dismiss), "snooze" (`until`: when it rings again), "played" (its length ran out),
// "replaced". A ring cut off by a restart has no row.
struct RingEnd: Codable, Hashable { let t: Double; let kind: String; let name: String; var until: Double? = nil }

// How a Stop or Snooze pressed on the phone ended (RingDesk), told by the Chumby's own readings.
enum RingOutcome: Equatable {
    // The Chumby says it's done. `until`: when a snooze rings again, by the Chumby's own clock.
    case confirmed(until: Double?)
    // Nothing was ringing when it arrived (another press, or the Chumby's own button, got there first).
    case nothingRinging
    // The Chumby took it but hasn't said so yet (it said nothing within the wait, or its readings didn't come).
    case unconfirmed
    case failed(String)
    // It got through only after that ring was over, and another rings now (12-25): nothing was sent, and the other is left
    // alone, its card, its notice and the page too.
    case past
    // What a Stop pressed on this phone ends. The +90 s and +5 min backups go once the Chumby has stopped (or nothing
    // rang); a Stop it didn't confirm keeps them, in case it still rings. The ring-again alarms (+15 to +60 min) go
    // whatever it answers (gate 12-22): he pressed Stop, so he is awake.
    var stopEnds: (backups: Bool, ringAgain: Bool) {
        switch self {
        case .confirmed, .nothingRinging, .past: return (true, true)
        case .unconfirmed, .failed: return (false, true)
        }
    }
    // What the Lock Screen card does after its own Stop: it goes, or it stays with its keys back and a line saying why.
    var cardAfterStop: (over: Bool, problem: String?) {
        switch self {
        case .confirmed, .nothingRinging: return (true, nil)
        case .past: return (false, nil)
        case .unconfirmed: return (false, StopSteps.unconfirmed)
        case .failed(let why): return (false, why == RingSend.cantStop ? why : "Didn’t stop. Try again.")
        }
    }
}

struct RingReport: Decodable, Equatable {
    var state: String
    var name: String
    var until: Double?
}

// ?a=chlist: per channel, [id, name, secs] rows (a "#" row names the channel) and saved [id, on, secs] edits.
struct ChannelList: Decodable, Equatable {
    struct Channel: Decodable, Equatable { let id: String; let list: [[String]]; let conf: [[String]] }
    let cur: String?; let channels: [Channel]; let names: [[String]]?
}

// Said one way everywhere (2026-11-10: it was "isn’t answering", "couldn’t reach", "can’t reach the Chumby" and "No
// answer" for the same thing). The Mac not being reachable at all is a different fact, and keeps its own words.
enum ChumbyWords {
    static let notAnswering = "The Chumby isn’t answering"
    // Something else has the Chumby's screen and its panel stands still under it (12-24): AirPlay, a video, a game played
    // by hand. What is sent meanwhile is gone when the panel starts again, so nothing changed and nothing will. Not the
    // game its channel plays by itself: that one ends for the first press.
    static func freezes(_ owner: String) -> Bool { !owner.isEmpty && owner != "nes-demo" }
    static func taken(_ owner: String) -> String {
        owner == "airplay" ? "AirPlay is playing on the Chumby, so nothing changed." : "Something else has the Chumby’s screen, so nothing changed."
    }
    // A press sent while the screen may have been someone else's, on a Chumby that doesn't say and can't be read just now.
    static let pressUnconfirmed = "Sent. The Chumby hasn’t confirmed it."
    // The Chumby's own "no" to a press, as a whole sentence; nil for anything that isn't one of these.
    static func refusal(_ m: String) -> String? {
        let has = " has the screen"
        if m.hasSuffix(has) { return taken(String(m.dropLast(has.count))) }
        if m.hasPrefix("an alarm is ") { return "Not while \(m)." }
        switch m {
        case "night mode is on", "still in night mode": return "The Chumby is in night mode. Switch to day first."
        case "Workday holds the screen": return "Workday has the screen for now, so nothing changed."
        case "the panel isn't running": return "The Chumby is starting up. Try again in a minute."
        case "unknown widget": return "That widget isn’t on the Chumby now."
        case "unknown channel": return "That channel isn’t on the Chumby now."
        case "busy with another save": return "The Chumby is busy with another change. Try again in a moment."
        case "cut off on the way": return "The connection dropped part way, so nothing was changed. Try again."
        case "the list changed": return "The alarms changed meanwhile, so nothing was saved. Try again."
        case "bad account": return "That isn’t an X name."
        default: return nil
        }
    }
    // Why a press came to nothing: the Chumby's own no by itself, anything else as a press that didn't arrive.
    static func notDone(_ error: Error) -> String {
        if case ChumbyError.refused(let why) = error { return why }
        if case ChumbyError.message(let m) = error, let why = refusal(m) { return why }
        return "The Chumby didn’t get that. \(AlarmWriter.explain(error))"
    }
}

// What the Chumby answers to a press (a=cmd). `done` from the 12-24 build on: true once the Chumby shows it, false when it
// hadn't within its 3.5 s. `held`: who has the screen. `now`: how things stand after it. An older Chumby answers a bare ok.
struct CmdAnswer: Sendable, Equatable {
    var done: Bool?
    var held: String?
    var tells = false
    init(done: Bool? = nil, held: String? = nil, tells: Bool = false) { self.done = done; self.held = held; self.tells = tells }
    init(_ j: [String: Any]) { done = j["done"] as? Bool; held = j["held"] as? String; tells = j["now"] is [String: Any] }
    // The presses only the panel can carry out. (A shuffle is kept in a file it reads as it starts, a Stop goes to AirPlay
    // itself, a tap goes to whatever has the screen.)
    static let panels: Set<String> = ["night", "screen", "next", "prev", "channel", "widget", "volume", "mute", "reload"]
    // What became of a press. The Chumby's own word settles it (`held`, or an answer that tells how things stand and
    // names nobody). A Chumby that doesn't say leaves only the screen's holder as last read, `lock`, and that reading is
    // from before the press: AirPlay that had just ended made a press that worked read "nothing changed" (review of the
    // join, 12-23). So when it names a holder, the Chumby is read once more: `after` is the holder by a reading taken
    // since the press, nil when none could be had. Still held, the press never happened; free, it was carried out;
    // unread, it is not confirmed, and is said so, never called nothing.
    enum Fate: Equatable { case done, stopped(by: String), unconfirmed, askAgain }
    func fate(_ c: String, lock: String, after: String?? = .none) -> Fate {
        guard Self.panels.contains(c) else { return .done }
        if let held { return ChumbyWords.freezes(held) ? .stopped(by: held) : .done }
        guard !tells, ChumbyWords.freezes(lock) else { return .done }
        guard let after else { return .askAgain }
        guard let now = after else { return .unconfirmed }
        return ChumbyWords.freezes(now) ? .stopped(by: now) : .done
    }
}
// What a=now says (the 12-24 build and later).
struct NowAnswer: Decodable {
    struct Now: Decodable { var night: Int?; var chan: String?; var widget: String?; var vol: Int?; var lock: String? }
    var now: Now
    // Whether it shows a press done; nil when this can't tell.
    func shows(_ c: String, _ v: String?) -> Bool? {
        switch c {
        case "night": return now.night.map { ($0 != 0) == (v != "off") }
        case "widget": return now.widget.map { $0 == v }
        case "channel": return now.chan.map { $0 == v }
        default: return nil
        }
    }
}

// An X name as typed or pasted (a link to the account too), or nil when it can't be one: up to 15 letters, digits and
// underscores. The Chumby left out one it couldn't take and answered ok (12-24).
enum XName {
    static func clean(_ typed: String) -> String? {
        var t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = t.range(of: #"^(https?://)?(www\.|mobile\.)?(x|twitter)\.com/"#, options: [.regularExpression, .caseInsensitive]) {
            t = String(t[r.upperBound...]); t = String(t.prefix { !"/?#".contains($0) })
        }
        if t.hasPrefix("@") { t.removeFirst() }
        return t.range(of: #"^[A-Za-z0-9_]{1,15}$"#, options: .regularExpression) != nil ? t : nil
    }
}

enum ChumbyError: LocalizedError {
    case message(String), deviceDown, waiting(String)
    // Something answered at the address, but not the Chumby or its cache (a 404 for the Chumby's own path): the address
    // is wrong, not the network. ChumbyModel puts the build's own address back rather than calling the Chumby unreachable.
    case wrongPlace
    // A save AlarmWriter turned down because it would have cost an alarm that's about to ring. Never retried on its own.
    case refused(String)
    // The Mac's cache answered 503: its one-at-a-time queue to the Chumby was jammed for 20 s. The Mac is there and the
    // Chumby may be fine, so it's neither "Can't reach the Mac" nor "Not answering" (chumby_remote.py Busy, 2026-11-11).
    case busy
    var errorDescription: String? {
        switch self {
        case .message(let m), .refused(let m): return m
        case .waiting(let why): return "Waiting: \(why)."
        case .deviceDown: return ChumbyWords.notAnswering + "."
        case .wrongPlace: return "No answer"
        case .busy: return "The Chumby is busy. Try again in a moment."
        }
    }
}

actor ChumbyAPI {
    static let appPath = "/cgi-bin/custom/app"
    let base: URL
    private var token: String?
    init(base: URL) { self.base = base }

    private func url(_ query: String) -> URL { URL(string: base.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + ChumbyAPI.appPath + "?" + query)! }

    // The bytes and how old the Mac's copy is, so an unchanged answer costs nothing.
    func raw(_ action: String, within: TimeInterval = 8) async throws -> (data: Data, age: Double) {
        var r = URLRequest(url: url("a=" + action)); r.cachePolicy = .reloadIgnoringLocalCacheData; r.timeoutInterval = within
        let (d, resp) = try await URLSession.shared.data(for: r)
        guard let h = resp as? HTTPURLResponse else { throw ChumbyError.message("No answer") }
        // The Mac answered, but says the Chumby itself isn't responding.
        if h.statusCode == 502 { throw ChumbyError.deviceDown }
        // 503 is the Mac too, saying the Chumby's queue was jammed for 20 s. Counted as no answer, it switched routes and
        // said "Can't reach the Mac" of a Mac that was answering (11-25).
        if h.statusCode == 503 { throw ChumbyError.busy }
        if h.statusCode == 404 { throw ChumbyError.wrongPlace }
        guard h.statusCode == 200 else { throw ChumbyError.message("No answer") }
        return (d, Double(h.value(forHTTPHeaderField: "X-Chumby-Age") ?? "") ?? 0)
    }
    // The Mac keeps answering with its last copy while the Chumby is frozen, and that copy can be hours old.
    // It fetches a new one on being asked, so give it a moment; a Chumby that can't supply one is down.
    // For the widgets and controls, which read after a quiet spell: the Mac's copy can then be many minutes old (a=state
    // came back 21 minutes old on 2026-11-07 while a=sys was 2 s old), and asking is what starts its refresh. So an old
    // copy is asked for again a couple of times, and the newest one had is used either way, never an error for its age.
    func recent(_ action: String) async throws -> (data: Data, age: Double) {
        // The Mac's new copy is there about two seconds after being asked (measured), so it's asked for in short steps
        // rather than at two-second ones: a widget or control after a quiet spell answers in about 2 s, not 4.
        var r = try await raw(action)
        for _ in 0..<9 where r.age >= 30 {
            try await Task.sleep(nanoseconds: 700_000_000)
            if let n = try? await raw(action), n.age < r.age { r = n }
        }
        return r
    }
    func fresh(_ action: String, patience: TimeInterval = 8) async throws -> Data {
        try await Self.fresh(patience: patience, ask: { try await raw(action) })
    }
    // Short steps: straight after a save the Mac marks its copy old and reads a new one, which is there in about a
    // second, so a save right behind another waits that second and not two. `patience`: how long an old copy is put up with
    // (12-29: with a save it is longer, `saving`. The Chumby reading its list in after one save can take over 8 s, and the
    // next said "Not answering"). One asking that fails among them is asked again; the first failing is said at once.
    static let saving: TimeInterval = 24
    static func fresh(patience: TimeInterval, ask: () async throws -> (data: Data, age: Double), clock: () -> Date = { Date() },
                      sleep: (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) async throws -> Data {
        var r = try await ask()
        let began = clock()
        while r.age >= 30, clock().timeIntervalSince(began) < patience {
            try await sleep(0.5)
            if let n = try? await ask() { r = n }
        }
        guard r.age < 30 else { throw ChumbyError.deviceDown }
        return r.data
    }
    // Only the Mac can say this: when the Chumby last answered it. Nil when going straight to the Chumby.
    func lastSeen() async -> Date? {
        struct Health: Decodable { let lastSeen: Double? }
        guard let h = try? await get("health", as: Health.self), let t = h.lastSeen else { return nil }
        return Date(timeIntervalSince1970: t)
    }
    func get<T: Decodable>(_ action: String, as: T.Type) async throws -> T {
        var r = URLRequest(url: url("a=" + action)); r.cachePolicy = .reloadIgnoringLocalCacheData; r.timeoutInterval = 8
        let (d, resp) = try await URLSession.shared.data(for: r)
        // An error page must not read as an empty answer, or a failure looks like "no alarms".
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw ChumbyError.message("No answer") }
        return try JSONDecoder().decode(T.self, from: d)
    }
    func text(_ query: String) async throws -> String {
        var r = URLRequest(url: url(query)); r.timeoutInterval = 25
        return String(decoding: try await URLSession.shared.data(for: r).0, as: UTF8.self)
    }
    func shot() async throws -> Data {
        var r = URLRequest(url: url("a=shot&n=\(Int(Date().timeIntervalSince1970))")); r.cachePolicy = .reloadIgnoringLocalCacheData; r.timeoutInterval = 6
        let (data, response) = try await URLSession.shared.data(for: r)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ChumbyError.message("No picture") }
        return data
    }
    // Whether this way to the Chumby answers, learned with what a press needs first anyway (its token): the Mac has it at
    // hand, so it answers at once or not at all (RingSend.reach).
    func ready() async throws { _ = try await getToken() }
    private func getToken() async throws -> String {
        if let token { return token }
        struct T: Decodable { let t: String }
        let t = try await get("tok", as: T.self).t
        token = t
        return t
    }
    static func enc(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
    static func form(_ pairs: [(String, String)]) -> String { pairs.map { enc($0.0) + "=" + enc($0.1) }.joined(separator: "&") }

    @discardableResult
    func post(_ action: String, extra: String = "", body: String = "", timeout: TimeInterval = 15) async throws -> [String: Any] {
        let t = try await getToken()
        var r = URLRequest(url: url("a=\(action)&t=\(t)\(extra)")); r.httpMethod = "POST"; r.timeoutInterval = timeout
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type"); r.httpBody = Data(body.utf8)
        let (data, _) = try await URLSession.shared.data(for: r)
        let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard j["ok"] as? Bool == true else {
            if (j["error"] as? String)?.contains("token") == true { token = nil }
            throw ChumbyError.message(j["error"] as? String ?? "No answer from the Chumby.")
        }
        return j
    }
    // A press. Thrown as refused when something else has the screen (ChumbyWords.taken): said with an ok, or not said at all
    // by an older Chumby (`lock`, from the last reading), but it never happens. `night`: the Chumby is in night mode already.
    @discardableResult
    func cmd(_ c: String, _ v: String? = nil, lock: String = "", night: Bool = false) async throws -> CmdAnswer {
        func send(_ v: String?) async throws -> CmdAnswer {
            do {
                let pressed = Date()
                let a = CmdAnswer(try await post("cmd", extra: "&c=\(c)" + (v.map { "&v=" + ChumbyAPI.enc($0) } ?? "")))
                var fate = a.fate(c, lock: lock)
                // Only the last reading says the screen was held, and it is older than the press: read once more.
                if fate == .askAgain { let now = await holder(since: pressed); fate = a.fate(c, lock: lock, after: .some(now)) }
                switch fate {
                case .stopped(let owner): throw ChumbyError.refused(ChumbyWords.taken(owner))
                case .unconfirmed, .askAgain: throw ChumbyError.refused(ChumbyWords.pressUnconfirmed)
                case .done: return a
                }
            } catch ChumbyError.message(let m) where m.hasSuffix(" has the screen") { throw ChumbyError.refused(ChumbyWords.refusal(m) ?? m) }
        }
        // 12-24: Dim and Dark are two looks of the Chumby's night screen, and did nothing at all while that wasn't up (its
        // answer was ok all the same). Night first, then the look. A Chumby that says "done" has its night screen up by then.
        if c == "night", v == "dim" || v == "dark", !night {
            let up = try await send("on")
            try await Task.sleep(nanoseconds: up.done == true ? 500_000_000 : 2_500_000_000)
        }
        return try await send(v)
    }
    // Who has the Chumby's screen ("" for nobody), by a reading taken since `pressed`; nil when none came in three tries.
    // (The Mac answers from a copy it keeps: one from before the press says nothing new.)
    private func holder(since pressed: Date) async -> String? {
        for i in 0..<3 {
            if i > 0 { try? await Task.sleep(nanoseconds: 700_000_000) }
            guard let r = try? await raw("sys"), let s = try? JSONDecoder().decode(Sys.self, from: r.data) else { continue }
            if r.age < Date().timeIntervalSince(pressed) { return s.lock }
        }
        return nil
    }
    // Whether the answer never came: the request may have arrived whole, in part or not at all.
    static func lost(_ error: Error) -> Bool {
        if let u = error as? URLError { return u.code != .cancelled }
        if case ChumbyError.message(let m) = error { return m == "No answer from the Chumby." }
        return false
    }
    // Narrower: the request went out and the answer didn't come back (a timeout, a line dropped part-way). A phone that
    // couldn't connect at all isn't this: nothing was sent, and that is said at once.
    static func sentThenLost(_ error: Error) -> Bool {
        if let u = error as? URLError { return u.code == .timedOut || u.code == .networkConnectionLost }
        if case ChumbyError.message(let m) = error { return m == "No answer from the Chumby." }
        return false
    }
    // A whole list (streams, times, X accounts, a channel's widgets), sent once more when no answer came. Sending it twice
    // does no harm, and it puts right a list the Chumby kept half of when the line dropped on the way (12-24).
    @discardableResult
    func postWhole(_ action: String, extra: String = "", body: String = "", again: UInt64 = 1_500_000_000) async throws -> [String: Any] {
        do { return try await post(action, extra: extra, body: body) }
        catch where Self.lost(error) {
            try await Task.sleep(nanoseconds: again)
            return try await post(action, extra: extra, body: body)
        }
    }
    // Stop or Snooze (cmd ringoff / ringsnooze), with the Chumby's own answer kept (chalarm, 11-20): it now waits for
    // its panel's line to change and says {ok, done, how, ring}, or ok:false "still ringing". It can take 7 s, and the
    // Mac's relay asks once more itself, so it is given longer than any other command.
    func ring(_ c: String) async throws -> RingAnswer {
        RingAnswer(try await post("cmd", extra: "&c=\(c)", timeout: 22))
    }
    // The one way the Chumby's listening volume (0-100, its /psp/volume) is set, from the app, Shortcuts and Control
    // Center alike. Never under an alarm: the ring sets its own volume and puts his back after, so a level sent then is
    // lost. `checkRing` reads the Chumby first; the app, which already knows, passes false.
    func setVolume(_ v: Int, checkRing: Bool = true, lock: String = "") async throws {
        var lock = lock
        if checkRing, let r = try? await raw("sys"), let s = try? JSONDecoder().decode(Sys.self, from: r.data), r.age < 30 {
            if let ring = s.ringing { throw ChumbyError.refused(ring.snoozed ? "Not while an alarm is snoozing." : "Not while an alarm is ringing.") }
            lock = s.lock
        }
        // The Chumby refuses it too while one rings or snoozes (409 "an alarm is ringing"), said the same way.
        do { try await cmd("volume", String(min(max(v, 0), 100)), lock: lock) }
        catch ChumbyError.message(let m) where m.hasPrefix("an alarm is") { throw ChumbyError.refused("Not while \(m).") }
    }
}

// The Chumby's answer to a Stop or Snooze (chalarm since 11-20): `done` true once its panel's own line changed, `how`
// the way it went (the hook's own stop, the tap, "nothing ringing"), `ring` that line as it now stands. An older
// Chumby answers a bare ok at once, before anything has happened: all three are then nil.
struct RingAnswer: Sendable, Equatable {
    var done: Bool?
    var how: String?
    var ring: String?
    // From the 12-24 build the answer carries "now": whether the backup birdsong plays (the line is empty all through
    // it), the Chumby's word on the last press, and its clock as it answered. An older Chumby sends none of the three.
    var birdsong = false
    var press: RingPressWord?
    var t: Double?
    init(done: Bool? = nil, how: String? = nil, ring: String? = nil, birdsong: Bool = false, press: RingPressWord? = nil, t: Double? = nil) {
        self.done = done; self.how = how; self.ring = ring; self.birdsong = birdsong; self.press = press; self.t = t
    }
    init(_ j: [String: Any]) {
        done = j["done"] as? Bool; how = j["how"] as? String; ring = j["ring"] as? String
        guard let now = j["now"] as? [String: Any] else { return }
        birdsong = ((now["backup"] as? [String: Any])?["on"] as? Bool) == true
        t = (now["t"] as? NSNumber)?.doubleValue
        if let p = now["press"] as? [String: Any], let what = p["what"] as? String, let at = (p["at"] as? NSNumber)?.doubleValue, let state = p["state"] as? String {
            press = RingPressWord(what: what, at: at, state: state, when: (p["when"] as? NSNumber)?.doubleValue, why: p["why"] as? String)
        }
    }
    enum Read: Equatable {
        case confirmed(until: Double?), nothingRinging
        // Not said yet: the Chumby's line is read until it is.
        case wait
    }
    // What the answer says of the press. Only `done` with a line that agrees counts: a Stop whose line still shows the
    // alarm, or a Snooze whose line still says ringing, is waited on like any other.
    func read(stop: Bool) -> Read {
        guard done == true else { return .wait }
        // 12-23: an empty line is not quiet while the backup birdsong plays. Never "stopped" and never "nothing ringing"
        // then: its line is read on, and a reading with neither a line nor a birdsong is the confirmation.
        if birdsong { return .wait }
        if how == "nothing ringing" { return .nothingRinging }
        guard let ring else { return .confirmed(until: nil) }
        var sys = Sys(); sys.ring = ring
        guard let r = sys.ringing else { return stop ? .confirmed(until: nil) : .nothingRinging }
        guard !stop, r.snoozed else { return .wait }
        let f = ring.components(separatedBy: "\t")
        return .confirmed(until: f.count > 3 ? Double(f[3]).flatMap { $0 > 0 ? $0 : nil } : nil)
    }
    // "still ringing": the Chumby tried and its alarm went on. Asked once more, never a third time.
    static func stillRinging(_ error: Error) -> Bool {
        if case ChumbyError.message(let m) = error { return m.lowercased().contains("still ringing") }
        return false
    }
    // How long its line is read for, and how often: each second for 10 s after a `done:false`; an older Chumby, which
    // answers before anything has happened, in shorter steps for the 14 s it was always given.
    var step: TimeInterval { done == nil ? 0.6 : 1 }
    var wait: TimeInterval { done == nil ? 14 : 10 }
}

// The Chumby's word on the last Stop or Snooze it was sent (a=ring and "now", from the 12-24 build): "waiting" for its
// panel to read it (a slow or restarting panel takes it when it is back), "done", "nothing" (no ring it could apply
// to), or "late" (read too long after the press). `at`: when the Chumby took the press, by its own clock.
struct RingPressWord: Decodable, Equatable, Sendable {
    var what: String
    var at: Double
    var state: String
    var when: Double?
    var why: String?
}
// What a=ring says: the hook's line and, from the 12-24 build, the last press and the backup birdsong beside it. (a=sys,
// asked of a Chumby without a=ring, has the line alone.) A press or a birdsong it can't read is taken as none.
struct RingNow: Decodable, Equatable, Sendable {
    var ring: String
    var press: RingPressWord?
    var backup: RingBirdsong?
    var birdsong: Bool { backup?.on == true }
    init(ring: String, press: RingPressWord? = nil, backup: RingBirdsong? = nil) { self.ring = ring; self.press = press; self.backup = backup }
    private enum Key: String, CodingKey { case ring, press, backup }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Key.self)
        ring = try c.decode(String.self, forKey: .ring)
        press = try? c.decode(RingPressWord.self, forKey: .press)
        backup = try? c.decode(RingBirdsong.self, forKey: .backup)
    }
}
// One press followed to its end by the Chumby's own readings (RingDesk.run), kept here so it can be tested.
//  - An empty line is quiet only when no birdsong plays beside it (12-23: "stopped" was said, and the phone's backup
//    taken away, while the room rang).
//  - The Chumby's own word on the press, when it has one, comes first: "waiting" is said on screen at once and read on
//    for the usual wait; "nothing" is nothing ringing; "late" asks for another press if it still rings; "done" leaves
//    it to the line.
enum RingFollow {
    enum Step: Equatable {
        // Settled: how it ended, and how that came to be known (for the Mac's log).
        case done(RingOutcome, String)
        // The Chumby holds the press for its panel (slow, or restarting): not carried out yet.
        case waiting
        // Nothing said yet.
        case unsettled
    }
    static let late = "The Chumby got that too late. Press again."
    static let again = "It’s still ringing. Press again."
    static let waitingWords = "Waiting for the Chumby…"
    // (on the Lock Screen card's Stop key, where "Stopping…" stands: as short as that)
    static let waitingKey = "Waiting…"
    // Is `p` the press that was just sent? By what it was and when: the Chumby notes a press as it arrives and answers,
    // with its clock (`sentT`), up to its own wait of 9 s later. One noted before that is an older press (it shows for
    // half an hour after it was carried out), and so is any press when the answer had no clock to go by.
    static func mine(_ p: RingPressWord?, stop: Bool, sentT: Double?) -> RingPressWord? {
        guard let p, let t = sentT, p.what == (stop ? "stop" : "snooze"), p.at >= t - 15, p.at <= t + 5 else { return nil }
        return p
    }
    static func step(stop: Bool, now r: RingNow, sentT: Double?) -> Step {
        var sys = Sys(); sys.ring = r.ring
        let ringing = sys.ringing
        // Quiet: no line and no birdsong. (A snooze counts as ringing here, as everywhere.)
        let quiet = ringing == nil && !r.birdsong
        if let p = mine(r.press, stop: stop, sentT: sentT) {
            switch p.state {
            case "waiting": return .waiting
            // Not carried out. Quiet now, there is nothing left to press; ringing (a ring or a birdsong begun after the
            // press, which the Chumby won't apply it to), he is told to press again, never that it stopped.
            case "nothing": return quiet ? .done(.nothingRinging, "press: nothing") : .done(.failed(again), "press: nothing, ringing now")
            case "late": return quiet ? .done(.nothingRinging, "press: late, quiet now") : .done(.failed(late), "press: late")
            default: break
            }
        }
        if r.birdsong { return .unsettled }
        guard let n = ringing else { return .done(stop ? .confirmed(until: nil) : .nothingRinging, "its line") }
        guard !stop, n.snoozed else { return .unsettled }
        let f = r.ring.components(separatedBy: "\t")
        return .done(.confirmed(until: f.count > 3 ? Double(f[3]).flatMap { $0 > 0 ? $0 : nil } : nil), "its line")
    }

    // One press, to its end (RingDesk's, moved here 12-23 so the tests run this very loop, on a clock of their own). The
    // Chumby's answer is read first: done, with its line agreeing and no birdsong, is the confirmation, and the snooze's
    // time comes from that line. "still ringing" is asked once more. A done:false (or an older Chumby's bare ok) is
    // followed by reading a=ring until it shows the change; only that, or done, is ever called confirmed. One command is
    // sent, whatever follows (twice only on "still ringing", the Chumby's own request).
    // `held` is told once, when the Chumby first says it holds the press for its panel, so the screen can say so at once.
    // The reading still ends with the usual wait (10 s), "not confirmed" if the press is still held then, and on purpose:
    // on this answer hang the phone's own alarm coming back up with its keys, the backups being kept and the repeats
    // ended, and a follow that outlived the app's time in the background would wake with it, hours on, and act on
    // whatever rang then. After it, the page and the card go by the Chumby's readings and the Mac's word, as after any
    // press not confirmed. (Following a held press to its end, up to the Chumby's 31 min, needs the answer and the
    // following taken apart: not done here.)
    static func run(stop: Bool, command: String,
                    send: @Sendable (String) async throws -> RingAnswer,
                    read: @Sendable () async throws -> (data: Data, age: Double),
                    held: @Sendable () async -> Void = {},
                    clock: @Sendable () -> Date = { Date() },
                    sleep: @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) async -> (out: RingOutcome, how: String) {
        let sent = clock()
        var answer = RingAnswer(), again = false
        while true {
            do { answer = try await send(command); break }
            catch ChumbyError.message("not delivered") { return (.nothingRinging, "not delivered") }
            catch ChumbyError.message(RingSend.other) { return (.past, "not sent: another rings now") }
            catch where RingAnswer.stillRinging(error) && !again { again = true }
            catch { return (.failed(AlarmWriter.explain(error)), (again ? "asked twice, " : "") + (RingAnswer.stillRinging(error) ? "still ringing" : "no answer")) }
        }
        let how = (again ? "asked twice, " : "") + (answer.how ?? (answer.done == nil ? "bare ok" : "done \(answer.done == true)"))
        switch answer.read(stop: stop) {
        case .confirmed(let until): return (.confirmed(until: until), how)
        case .nothingRinging: return (.nothingRinging, how)
        case .wait: break
        }
        let from = clock()
        var waiting = false
        while clock().timeIntervalSince(from) < answer.wait {
            await sleep(answer.step)
            guard let r = try? await read(), let now = try? JSONDecoder().decode(RingNow.self, from: r.data) else { continue }
            // Only a reading taken after the press says anything about it.
            guard r.age < clock().timeIntervalSince(sent) - 0.5 else { continue }
            switch RingFollow.step(stop: stop, now: now, sentT: answer.t) {
            case .done(let out, let by): return (out, how + ", then " + by)
            case .waiting:
                if !waiting { waiting = true; await held() }
            case .unsettled: continue
            }
        }
        return (.unconfirmed, how + (waiting ? ", still waiting" : ", line unchanged"))
    }
}

// What a reading's ring line is taken to say, given when the Chumby last confirmed a Stop and a Snooze (RingDesk.note).
// The Mac's copy of the Chumby's status can be ten seconds old, so one taken before a confirmation still says
// "ringing": believed, it put the ringing card and page back over an alarm just stopped, or "Ringing" and the Snooze
// key back over a snooze the Chumby had confirmed (11-20). Only a copy taken after the confirmation (and the two
// seconds the Chumby's own note of it can take) says anything about the ring.
enum RingReading {
    static let margin: TimeInterval = 2
    // When a snooze ends by the Chumby's own line ("s<TAB>name<TAB>sound<TAB>rings again at EPOCH"); nil when it doesn't say, or it is past.
    static func until(_ line: String, now: Date) -> Date? {
        let f = line.components(separatedBy: "\t")
        guard f.count > 3, f[0] == "s", let u = Double(f[3]), u > now.timeIntervalSince1970 else { return nil }
        return Date(timeIntervalSince1970: u)
    }
    // Whether a whole reading (a=sys) that says a shown ring is gone is enough: not while the ring's own line answers.
    static func settles(ended: Bool, pressed: Bool, lineAt: Date, now: Date) -> Bool { !ended || pressed || now.timeIntervalSince(lineAt) > 10 }
    // `line`: the reading's ring line; `shown`: the one on screen; `takenAt`: when the reading was taken.
    static func believed(_ line: String, shown: String, takenAt: Date, stoppedAt: Date?, snoozedAt: Date?) -> String {
        var read = Sys(); read.ring = line
        guard let r = read.ringing else { return line }
        if let t = stoppedAt, takenAt < t.addingTimeInterval(margin) { return "" }
        var now = Sys(); now.ring = shown
        if !r.snoozed, now.ringing?.snoozed == true, let t = snoozedAt, takenAt < t.addingTimeInterval(margin) { return shown }
        return line
    }
}

// A level he just set, held on screen until the Chumby confirms it (Richard, 11-19: the volume "still fucked", the slider
// didn't stick). The panel takes the level about a second after the command, and the Mac's copy of `sys` can be ten
// seconds old, so readings taken before the level could have landed say nothing either way and the held level shows.
// A reading taken after that which says the level is in confirms it; two that say otherwise (the Chumby really is
// elsewhere: the command was lost, or something put the volume back) are believed, as is anything once `patience` is up.
// Before this, the hold went by when the reading arrived, not when it was taken, and readings parked while a page moved
// skipped it altogether, so an old level came back after the slider had been let go.
struct VolumeHold: Equatable {
    static let settle: TimeInterval = 4, patience: TimeInterval = 20
    let level: Int, sentAt: Date
    var doubtedAt: Date?
    init(level: Int, sentAt: Date) { self.level = level; self.sentAt = sentAt }
    // The level to show for a reading of `reported` taken at `takenAt`, and the hold still to keep (nil: let go).
    static func shown(reported: Int, takenAt: Date, hold: VolumeHold?, now: Date) -> (vol: Int, hold: VolumeHold?) {
        guard var h = hold else { return (reported, nil) }
        // Only a reading taken after the send confirms it: going 30, 0, 30, an old copy saying 30 isn't the new 30.
        if reported == h.level, takenAt >= h.sentAt { return (reported, nil) }
        if now.timeIntervalSince(h.sentAt) >= patience { return (reported, nil) }
        if takenAt < h.sentAt.addingTimeInterval(settle) || reported < 0 || reported == h.level { return (h.level, h) }
        // The same copy served twice is one reading, not two.
        if let d = h.doubtedAt, takenAt.timeIntervalSince(d) >= 1 { return (reported, nil) }
        if h.doubtedAt == nil { h.doubtedAt = takenAt }
        return (h.level, h)
    }
}

// MARK: - Alarm rules the Chumby applies, worked out the same way here so the phone never shows a list that flips later.
extension ChumbyState {
    // The Chumby's rule (chalarm.c newest_wins, as of 284c01f): saving an alarm that's on and new (its name, repeat and
    // time weren't in the saved list) switches every other alarm off, Rick's rule of 11-02. Calendar alarms take no part
    // either way, as he decided on 11-03: one is never the new alarm and never gets switched off, since the calendar only
    // skips that day. Catch-up and Nap don't take part either.
    // Returns the places in `sending` the Chumby will switch off, given `saved`, the list it holds now.
    static func switchedOff(saved: [Alarm], sending: [Alarm]) -> [Int] {
        let old = Set(saved.map(\.key))
        func counts(_ a: Alarm) -> Bool { a.isOn && !a.isHelper && !a.isCalendar }
        let added = sending.indices.filter { counts(sending[$0]) && !old.contains(sending[$0].key) }
        guard !added.isEmpty else { return [] }
        return sending.indices.filter { counts(sending[$0]) && !added.contains($0) }
    }
    // The next alarm that will really ring. On a day a calendar alarm is on, the Chumby keeps repeating alarms quiet unless
    // that's switched off (calOverride 0), so they're passed over for that day (the panel hook's chCalSkip).
    func nextRing(after now: Date = Date()) -> (alarm: Alarm, at: Date)? {
        var best: (alarm: Alarm, at: Date)?
        for a in alarms {
            if let d = ring(of: a, after: now), best == nil || d < best!.at { best = (a, d) }
        }
        return best
    }
    // When this one alarm will really ring next: calendar days passed over for a repeating alarm (as above), and the
    // time skipped by hand too unless `skip` is false.
    func ring(of a: Alarm, after now: Date = Date(), skip: Bool = true) -> Date? {
        guard a.isOn else { return nil }
        let cal = ChumbyClock.calendar      // "that day" is the Chumby's day
        let skipping = (calOverride ?? 0) != 0
        // A calendar one-off that's on, or one whose time has come today by the Chumby's clock though it's off now: the
        // panel switches a "once" alarm off when it rings or is skipped, and that day is still a calendar day (11-24: the
        // phone's backup rang for omg at 11:00 after the 10:45 calendar alarm was skipped and switched off). Until the app
        // reads the Chumby's own record of calendar days (/psp/chalarm_caldays), this is the closest it can tell.
        // 12-04: any calendar one-off switched off counts its day too: the app holds a day's calendar alarm off when an
        // earlier alarm of his has taken the day (DayPrecedence), and the defaults stay quiet that day (hook chCalDay).
        let calOnce = alarms.filter { $0.when == "once" && $0.isCalendar }
        var calendarDays = Set(calOnce.compactMap { a -> Date? in
            guard let m = Double(a.time) else { return nil }
            return cal.startOfDay(for: Date(timeIntervalSince1970: m * 60))
        })
        // and the Chumby's own record of them (11-25), which holds even once the calendar alarm has left the list
        for k in calDays { if let d = Self.day(k, cal) { calendarDays.insert(d) } }
        // The repeating alarm that took the day rings at the minute its calendar alarm is held off at, with no calendar
        // alarm on that day (hook chStoodAside).
        func stoodAside(_ d: Date) -> Bool {
            let m = String(Int(d.timeIntervalSince1970 / 60))
            guard calOnce.contains(where: { !$0.isOn && $0.time == m }) else { return false }
            return !calOnce.contains { b in b.isOn && Double(b.time).map { cal.isDate(Date(timeIntervalSince1970: $0 * 60), inSameDayAs: d) } == true }
        }
        var from = now
        for _ in 0..<12 {
            guard let d = a.nextFire(after: from) else { return nil }
            if skipping && a.when != "once" && !a.isCalendar && calendarDays.contains(cal.startOfDay(for: d)) && !stoodAside(d) { from = d; continue }
            // The one time skipped by hand doesn't ring either.
            if skip, let s = skipped, s.name == a.name, abs(d.timeIntervalSince1970 - s.at) < 60 { from = d; continue }
            return d
        }
        return nil
    }
    // "20261125" as the start of that day in `cal`
    static func day(_ k: String, _ cal: Calendar) -> Date? {
        guard k.count == 8, let n = Int(k) else { return nil }
        return cal.date(from: DateComponents(year: n / 10000, month: n / 100 % 100, day: n % 100))
    }
    // A one-off or nap whose time is truly behind it by the Chumby's own clock (`chumby`, from its state), with two hours to
    // spare for any snooze. Without the Chumby's clock nothing counts as expired. The Chumby clears its own Catch-up.
    static func isExpired(_ a: Alarm, chumby: Date?) -> Bool {
        guard let chumby, a.when == "once", a.name != "Catch-up", !a.isPlaceholder, let t = Double(a.time) else { return false }
        return t * 60 < chumby.timeIntervalSince1970 - 2 * 3600
    }
    // So the 16 places don't fill up with alarms that can never ring again.
    mutating func dropExpired(chumby: Date?) {
        alarms.removeAll { Self.isExpired($0, chumby: chumby) }
    }
    static let maxAlarms = 16
}

// MARK: - Naps and the save form (here, so the widgets and the tests have them too)
extension ChumbyState {
    mutating func addNap(minutes: Int) { addNap(at: Int((Date().timeIntervalSince1970 / 60).rounded(.up)) + minutes) }
    // A one-off beep named Nap, due at `at` (minutes since 1970), in the first free place.
    // One nap at a time, from wherever it's set (app, widget, Control Center, Shortcuts): any nap still to come is replaced,
    // and the same minute twice is a no-op, so a double press can't leave two naps ringing one after the other.
    mutating func addNap(at: Int) {
        let now = Int(Date().timeIntervalSince1970 / 60)
        alarms.removeAll { $0.name == "Nap" && $0.when == "once" && (Int($0.time) ?? 0) > now && $0.time != String(at) }
        if alarms.contains(where: { $0.name == "Nap" && $0.when == "once" && $0.time == String(at) }) { return }
        var a = Alarm()
        a.name = "Nap"; a.when = "once"; a.enabled = "1"
        a.time = String(at)
        let tone = tones.first ?? "Beep"
        a.type = "beep"; a.arg = tone; a.param_description = tone; a.duration = "5"
        if let free = alarms.firstIndex(where: { $0.isPlaceholder }) { alarms[free] = a } else { alarms.append(a) }
    }
    func alarmForm() -> [(String, String)] {
        var o: [(String, String)] = [("n", "\(alarms.count)")]
        if volume >= 0 { o.append(("v", "\(volume)")) }
        o.append(("f", "\(fade)"))   // -1 is a real choice here: the Chumby's own default
        for (i, a) in alarms.enumerated() {
            // A tone marked to end by itself never rings at all on the Chumby ("cannot autoDismiss Beep-type alarm"),
            // so no save, from anywhere, ever writes one.
            var a = a
            if a.type == "beep" { a.auto_dismiss = "0" }
            o += [("\(i)_name", a.name), ("\(i)_enabled", a.enabled), ("\(i)_time", a.time), ("\(i)_when", a.when), ("\(i)_type", a.type), ("\(i)_arg", a.arg),
                  ("\(i)_param", a.param), ("\(i)_param_description", a.param_description), ("\(i)_duration", a.duration), ("\(i)_snooze", a.snooze),
                  ("\(i)_auto_dismiss", a.auto_dismiss), ("\(i)_action", a.action), ("\(i)_action_param", a.action_param), ("\(i)_backup", a.backup), ("\(i)_backupDelay", a.backupDelay)]
            // A calendar day with its own sound says so on every save, or the Chumby puts the shared set back on it.
            if a.isOwn { o.append(("\(i)_own", "1")) }
        }
        return o
    }
    // His usual alarm, for the one tap offered when nothing at all is set (the calendar's wake-ups switched off, and his
    // own alarms off): of his own repeating alarms that are off, the one that rang most recently by the Chumby's ring
    // log, else the first in his list. Never a calendar alarm, a nap, a catch-up or a one-off (which could be past).
    func usualAlarm(rings: [Ring]) -> Alarm? {
        let mine = alarms.filter { !$0.isOn && !$0.isCalendar && !$0.isHelper && !$0.isPlaceholder && $0.when != "once" }
        func last(_ a: Alarm) -> Double { rings.filter { $0.name == a.name }.map(\.t).max() ?? 0 }
        guard let newest = mine.max(by: { last($0) < last($1) }) else { return nil }
        return last(newest) > 0 ? newest : mine.first
    }
    // What setting or replacing a nap may cost: the nap still to come, taken away by the user's own press.
    func napPermit() -> SavePermit { SavePermit(userOff: Set(alarms.filter { $0.name == "Nap" && $0.when == "once" }.map(\.key))) }
    // Whether `s` was answered after `since` by the Chumby's own clock: a copy the Mac kept from before a request is
    // never read as the answer to it. With either clock unknown, any answer counts.
    static func answered(_ s: ChumbyState, since: Date?) -> Bool {
        guard let since, let now = s.chumbyNow else { return true }
        return now > since
    }
}

// What a save may cost, beyond the alarms it adds or changes. AlarmWriter checks every save against this.
struct SavePermit {
    // Alarms (by key) the user deleted, turned off or edited, that very alarm, by hand. Only these may go when due soon.
    var userOff: Set<String> = []
    // Calendar alarms (by key) the calendar sync found really gone: the event deleted, declined or canceled.
    var deliberate: Set<String> = []
    // A calendar sync: it may touch calendar alarms only, never another alarm, nor whether one is on.
    var calendarOnly = false
}

// MARK: - The one way alarms are saved
// Every alarm save, from the app, the calendar or Shortcuts, goes through here, one after another. Each reads the list fresh
// from the Chumby, changes only what it means to, and sends that, so two writers can never undo each other and nothing is
// ever saved from an old copy.
actor AlarmWriter {
    static let shared = AlarmWriter()
    private var last: Task<Void, Never>?
    // `forced`: the save told the Chumby that a calendar wake due within 24 h goes on purpose. `at`: when it was answered,
    // by the wall clock, which goes on counting while iOS holds the app still.
    struct Result { var state: ChumbyState; var saved: Bool; var forced = false; var at = Date() }
    // What the last save left on the Chumby and when, so the next one can tell a copy from before that save. The Mac
    // answers reads from a copy it keeps, and for a moment after a save that copy is still the old list: a second save
    // built on it silently undid the first (a "just this once" switched on straight after being added found no such
    // alarm, changed nothing, and its usual alarm was then skipped with nothing in its place).
    private var expect: (list: String, at: Date)?
    private func expected() -> (list: String, at: Date)? { expect }
    private func noteSaved(_ list: String) { expect = (list, Date()) }
    // 12-24: two saves landing on the Chumby at the same moment (one straight to it, one through the Mac) could leave a mix
    // of both lists, each answered ok. So what was saved is read back: something of it missing, the whole list goes once
    // more; still missing, he is told (`unsure`, the app's note). Not for a Chumby that takes one save at a time and turns
    // down an old list itself ("rev"). Nothing is sent again when the reading fails.
    // Only in the moment of that save (review of the join, 12-23). He saves and locks the phone; iOS holds the app still
    // inside one of the short waits here, and it goes on the next time the app runs, hours later, with last night's list
    // in hand: sent then, whole, it brought back an alarm he had deleted or switched off since. So the save's time is
    // kept by the wall clock, and once `readBackWithin` has passed nothing is read, nothing sent and nothing said.
    // And the list goes again as it first went: with "force" only if the first save carried it, or the Chumby's own
    // guard over a calendar wake due within 24 h would be switched off by a list that never asked for that.
    static let unsureWords = "The Chumby’s alarms aren’t what was just saved. Look at them before you sleep."
    static let readBackWithin: TimeInterval = 20
    static var unsure: (@Sendable (String) -> Void)?
    // A save taking longer than usual (true), and over (false), for the app's words.
    static var waiting: (@Sendable (Bool) -> Void)?
    static let slowAfter: TimeInterval = 5
    // Set by the app (ChumbyModel.init); nil in the widgets and the tests.
    static var companion: (@Sendable () async -> ((inout ChumbyState) -> Void)?)?
    private static func readBack(_ api: ChumbyAPI, _ r: Result) async {
        await readBack(sent: r.state, forced: r.forced, savedAt: r.at,
                       read: { guard let d = try? await api.fresh("state") else { return nil }; return try? strict(d) },
                       send: { form in (try? await api.post("save", body: ChumbyAPI.form(form))) != nil },
                       say: { unsure?($0) })
    }
    // The steps themselves, on a Chumby and a clock of the caller's, so the tests run this very loop.
    static func readBack(sent: ChumbyState, forced: Bool, savedAt: Date,
                         read: () async -> ChumbyState?,
                         send: ([(String, String)]) async -> Bool,
                         say: (String) -> Void,
                         clock: () -> Date = { Date() },
                         sleep: (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) async {
        guard sent.rev == nil else { return }
        // Still the moment of that save: asked before every step and again after every wait, since any wait may be the
        // one the app was held in. (A clock set back counts as time passed.)
        func inTime() -> Bool { let age = clock().timeIntervalSince(savedAt); return age >= -1 && age <= readBackWithin }
        // Whether the Chumby's list is other than what was sent; nil when it couldn't be read in time, which settles nothing.
        func differs() async -> Bool? {
            guard inTime(), let s = await read(), inTime() else { return nil }
            return !holds(s.alarms, sent: sent.alarms, clock: s.chumbyNow ?? clock())
        }
        guard await differs() == true else { return }
        // An old copy of the Mac's looks the same as a list gone wrong: read once more before anything is sent.
        await sleep(2.5)
        guard await differs() == true, inTime() else { return }
        guard await send(sent.alarmForm() + (forced ? [("force", "1")] : [])) else { if inTime() { say(unsureWords) }; return }
        if await differs() == true { say(unsureWords) }
    }
    // Whether the Chumby holds what was sent: each alarm there, as it was, on or off. Left out: a one-off whose time has
    // come (the panel switches it off), its own Catch-up, the empty places, and a calendar alarm's sound (the Chumby puts
    // the shared set on it). An alarm more than was sent is a list gone wrong too.
    // One per name, day and time, the one that's on: the Chumby keeps one alarm for each (do_save in chalarm.c), so a
    // list sent with two under one key reads back with one, and is the list that was sent all the same.
    static func holds(_ read: [Alarm], sent: [Alarm], clock: Date) -> Bool {
        func plain(_ l: [Alarm]) -> [String: String] {
            var one: [String: String] = [:], on: Set<String> = []
            for a in l where !a.isPlaceholder && a.name != "Catch-up" && !(a.when == "once" && (Double(a.time) ?? 0) * 60 <= clock.timeIntervalSince1970 + 60) {
                guard one[a.key] == nil || (a.isOn && !on.contains(a.key)) else { continue }
                one[a.key] = a.enabled + (a.isCalendar ? "" : "|" + a.type + "|" + a.arg + "|" + a.param)
                if a.isOn { on.insert(a.key) }
            }
            return one
        }
        return plain(read) == plain(sent)
    }
    // A list's alarms as one string: what's compared to tell an old copy from a new one.
    static func listed(_ alarms: [Alarm]) -> String { alarms.filter { !$0.isPlaceholder }.map { $0.key + "|" + $0.enabled }.joined(separator: "\n") }
    // The state, only if the answer really carries an alarm list and the Chumby's clock. A short or odd answer decoded
    // as "no alarms" would let the next change write a list holding nothing but itself.
    static func strict(_ data: Data) throws -> ChumbyState {
        struct Must: Decodable { let alarms: [Alarm]; let now: Double }
        guard (try? JSONDecoder().decode(Must.self, from: data)) != nil else { throw ChumbyError.message("No answer") }
        return try JSONDecoder().decode(ChumbyState.self, from: data)
    }
    // Whether a list just read can be trusted after a save `since` seconds ago that left `expected`: yes when it is that
    // list, or when enough time has passed for any copy to have been renewed (the Chumby may then really differ: an
    // alarm that rang is switched off by the panel, a catch-up is added).
    static func trusts(read: [Alarm], expected: String, since: TimeInterval) -> Bool { since > 6 || listed(read) == expected }

    // `template` says, from the list as read, whether to send the first calendar alarm as the set every calendar alarm
    // shares. `quiet` holds the save while an alarm rings or is due within 3 minutes, since a save restarts the alarm panel.
    // `force` saves even when nothing else changed, as long as there's a set to send (the calendar settings themselves).
    // `permit` says what the save may cost besides what it changes (see SavePermit and `check`).
    func edit(_ api: ChumbyAPI, quiet: Bool = false, force: Bool = false, template: @escaping (ChumbyState) -> Bool = { _ in false },
              permit: SavePermit = SavePermit(), _ change: @escaping (inout ChumbyState) -> Void) async throws -> Result {
        try await edit(api, quiet: quiet, force: force, template: template, planned: { change(&$0); return permit })
    }
    // The same, for a change that works out its own permit from the list as read fresh.
    func edit(_ api: ChumbyAPI, quiet: Bool = false, force: Bool = false, template: @escaping (ChumbyState) -> Bool = { _ in false },
              planned change: @escaping (inout ChumbyState) throws -> SavePermit) async throws -> Result {
        let before = last
        // 12-25: what goes with every change to his own alarms, worked out on the list about to be sent (the calendar's:
        // a shift wake held off for an alarm this save takes away is switched back on in the same save, CalendarWake.heldFix).
        // Asked for inside the save's own turn, so saves keep the order they were asked in.
        let task = Task<Result, Error> {
            await before?.value
            let also = await Self.companion?()
            let change: (inout ChumbyState) throws -> SavePermit = { s in
                let permit = try change(&s)
                if !permit.calendarOnly { also?(&s) }
                return permit
            }
            // Longer than a save usually takes: the page that waits on it says it is still saving (12-29).
            let slow = Task { try await Task.sleep(nanoseconds: UInt64(Self.slowAfter * 1_000_000_000)); Self.waiting?(true) }
            defer { slow.cancel(); Self.waiting?(false) }
            let r = try await Self.run(api, quiet: quiet, force: force, template: template, expect: await self.expected(), change)
            if r.saved { await self.noteSaved(Self.listed(r.state.alarms)) }
            return r
        }
        // The list is read back once the caller has its answer; the next save waits for that too.
        last = Task { if let r = try? await task.value, r.saved { await Self.readBack(api, r) } }
        return try await task.value
    }

    // Done over from a fresh reading, up to three times in all, when the Chumby says its list changed since it was read
    // (another phone, its own screen, the panel), and once when the answer never came (12-24): the reading then says
    // whether the save had landed, and a change already there changes nothing the second time.
    private static func run(_ api: ChumbyAPI, quiet: Bool, force: Bool, template: (ChumbyState) -> Bool, expect: (list: String, at: Date)?, _ change: (inout ChumbyState) throws -> SavePermit) async throws -> Result {
        try await persist { pass in
            try await once(api, pass: pass, quiet: quiet, force: force, template: template, expect: pass == .first ? expect : nil, change)
        }
    }
    // 12-29: once a save has gone out and its answer was lost, a Chumby that can't be read for a while is not "Not
    // answering": it was busy reading in the very list just saved, and he was told of a failure for a save that stood.
    // It is looked at until its list says which, for `lookFor`; only then is it said, as what is known: sent, not confirmed.
    // `pass`: the first try; the same again from a new reading; or a look alone, when it has gone out twice already.
    enum Pass: Equatable { case first, again, look }
    struct SaveLost: Error { let error: Error; var forced = false }
    // A look found the change not (yet) there.
    struct NotYet: Error {}
    static let lookFor: TimeInterval = 45
    static let sentWords = "Sent, but the Chumby hasn’t confirmed it. Look at its alarms before you sleep."
    static func persist(clock: () -> Date = { Date() }, sleep: (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) },
                        _ once: (Pass) async throws -> Result) async throws -> Result {
        var changed = 0, sent = 0, forced = false, sentAt = Date.distantFuture
        while true {
            do {
                var r = try await once(sent == 0 ? changed == 0 ? .first : .again : sent == 1 ? .again : .look)
                // (the save that got no answer was the one that landed: what it carried is what was sent)
                if sent > 0, !r.saved { r.saved = true; r.forced = forced }
                return r
            }
            catch ChumbyError.message("the list changed") where changed < 2 { changed += 1; try await sleep(0.7) }
            catch let e as SaveLost { if sent == 0 { sentAt = clock() }; sent += 1; forced = e.forced; try await sleep(1.5) }
            catch where sent > 0 && (error is NotYet || unread(error)) {
                guard clock().timeIntervalSince(sentAt) < lookFor else { throw ChumbyError.refused(sentWords) }
                try await sleep(1.5)
            }
        }
    }
    // No answer to a reading, as against an answer that says no.
    static func unread(_ e: Error) -> Bool {
        if case ChumbyError.deviceDown = e { return true }
        if case ChumbyError.busy = e { return true }
        if case ChumbyError.message("No answer") = e { return true }
        return ChumbyAPI.lost(e)
    }
    private static func once(_ api: ChumbyAPI, pass: Pass, quiet: Bool, force: Bool, template: (ChumbyState) -> Bool, expect: (list: String, at: Date)?, _ change: (inout ChumbyState) throws -> SavePermit) async throws -> Result {
        var s = try strict(await api.fresh("state", patience: ChumbyAPI.saving))
        let rev = s.rev
        // Straight after a save, a copy that isn't what that save left is read again until it is (or the moment has passed).
        if let expect {
            for _ in 0..<8 where !trusts(read: s.alarms, expected: expect.list, since: Date().timeIntervalSince(expect.at)) {
                try await Task.sleep(nanoseconds: 700_000_000)
                s = try strict(await api.fresh("state"))
            }
        }
        let saved = s.alarms
        let was = s.alarmForm()
        let permit = try change(&s)
        let asTemplate = template(s)
        guard (force && asTemplate) || ChumbyAPI.form(s.alarmForm()) != ChumbyAPI.form(was) else { s.reindex(); return Result(state: s, saved: false) }
        guard pass != .look else { throw NotYet() }
        if quiet {
            if let sys = try? JSONDecoder().decode(Sys.self, from: await api.fresh("sys")), sys.ringing != nil { throw ChumbyError.waiting("an alarm is ringing") }
            let soon = Date().addingTimeInterval(180)
            if s.alarms.contains(where: { ($0.nextFire() ?? .distantFuture) < soon }) { throw ChumbyError.waiting("an alarm is due") }
        }
        s.dropExpired(chumby: s.chumbyNow)
        guard s.alarms.count <= ChumbyState.maxAlarms else { throw ChumbyError.message(AlarmWriter.fullText) }
        let forceKeep = try check(saved: saved, sending: s.alarms, permit: permit, clock: s.chumbyNow ?? Date())
        var form = s.alarmForm()
        // Never a day with its own sound: the shared set comes from an alarm that has it.
        if asTemplate, let first = s.alarms.firstIndex(where: { $0.isCalendar && !$0.isOwn }) { form.append(("tpl", "\(first)")) }
        // The Chumby keeps any calendar wake due within 24 h that a save drops (chalarm.c, 11-04), unless told this one is meant.
        if forceKeep { form.append(("force", "1")) }
        // Ahead of the alarms, so a form cut short on the way still carries it.
        if let rev { form.insert(("rev", rev), at: 1) }
        do {
            do { try await api.post("save", body: ChumbyAPI.form(form)) }
            catch ChumbyError.message(let m) where m.contains("token") { try await api.post("save", body: ChumbyAPI.form(form)) }
        } catch where ChumbyAPI.lost(error) { throw SaveLost(error: error, forced: forceKeep) }
        // What the Chumby now holds, as it will read back: anything it switched off, off here too.
        for i in ChumbyState.switchedOff(saved: saved, sending: s.alarms) { s.alarms[i].enabled = "0" }
        if asTemplate, let first = s.alarms.first(where: { $0.isCalendar && !$0.isOwn }) { s.calTpl = first }
        s.reindex()
        return Result(state: s, saved: true, forced: forceKeep, at: Date())
    }

    // The safety net, run on every save just before it's sent. `saved` is the list as read from the Chumby, `sending` what's
    // about to go, and `clock` the Chumby's time. What the Chumby will hold afterwards includes the alarms its newest_wins
    // rule switches off, so those count as lost too. It refuses (throws) when:
    // - an alarm that's on and due within 3 hours would be removed or switched off, and the user didn't delete, turn off or
    //   edit that very alarm by hand;
    // - a calendar alarm that's on and due within 24 hours would go without the user or a really-gone event saying so;
    // - a calendar sync would add, remove or switch on or off any alarm that isn't the calendar's.
    // Returns whether the save drops a calendar wake due within 24 h on purpose, so the Chumby's own guard lets it go.
    static func check(saved: [Alarm], sending: [Alarm], permit: SavePermit, clock: Date) throws -> Bool {
        var after = sending
        for i in ChumbyState.switchedOff(saved: saved, sending: sending) { after[i].enabled = "0" }
        let stillOn = Set(after.filter(\.isOn).map(\.key))
        var forceKeep = false
        for a in saved where a.isOn && !stillOn.contains(a.key) {
            guard let due = a.nextFire(after: clock) else { continue }
            let byHand = permit.userOff.contains(a.key)
            let when = due.formatted(date: .omitted, time: .shortened)
            if due.timeIntervalSince(clock) <= 3 * 3600 && !byHand {
                throw ChumbyError.refused("Not saved: that would have taken away \(a.spoken), due at \(when).")
            }
            if a.isCalendar && a.when == "once" && due.timeIntervalSince(clock) <= 86400 {
                guard byHand || permit.deliberate.contains(a.key) else {
                    throw ChumbyError.refused("Not saved: that would have taken away the calendar alarm \(a.spoken), due at \(when).")
                }
                forceKeep = true
            }
        }
        if permit.calendarOnly {
            // Every other alarm goes back exactly as it was read, on or off, apart from one-offs long past. And since none is
            // new, the Chumby's newest_wins rule can't switch anything off either.
            func own(_ l: [Alarm]) -> [String] { l.filter { !$0.isCalendar && !$0.isPlaceholder }.map { $0.key + "|" + $0.enabled }.sorted() }
            let expected = own(saved.filter { !ChumbyState.isExpired($0, chumby: clock) })
            guard own(sending) == expected, ChumbyState.switchedOff(saved: saved, sending: sending).isEmpty else {
                throw ChumbyError.refused("Not saved: the calendar update would have changed your other alarms.")
            }
        }
        return forceKeep
    }

    static let fullText = "The Chumby holds 16 alarms. Delete one, then try again."
    // The Chumby's own reasons, in words.
    static let backupRefusal = "the backup "
    static func explain(_ e: Error) -> String {
        switch e {
        case ChumbyError.waiting(let why): return "Waiting: \(why)."
        case ChumbyError.deviceDown: return ChumbyWords.notAnswering + "."
        case ChumbyError.refused(let why): return why
        case ChumbyError.message(let m):
            switch m {
            case "bad count": return fullText
            case "bad text": return "The Chumby can’t keep that label. Try a shorter one."
            case "can't write": return "The Chumby couldn’t write it. Its storage may be full."
            case "No answer", "No answer from the Chumby.": return ChumbyWords.notAnswering + "."
            case "no such alarm": return "That alarm is no longer on the Chumby. Nothing was changed."
            case "too soon": return "It’s about to ring, so nothing was changed. Snooze it when it does."
            case "an alarm is ringing": return "An alarm is ringing, so nothing was changed."
            case "can't read": return "The Chumby couldn’t read its alarms. Nothing was changed."
            case "still playing": return "It’s still playing."
            default:
                if let why = ChumbyWords.refusal(m) { return why }
                // A Snooze while only the Chumby's backup plays (the 12-24 device build's 409: "the backup birdsong is
                // playing: Stop ends it", and since the backup became a plain beep, 12-23, "the backup …" something else).
                if m.hasPrefix(Self.backupRefusal) { return "That’s the backup beep. Stop ends it." }
                return m.hasPrefix("bad ") ? "The Chumby turned that down (\(m))." : m
            }
        case is URLError: return ChumbyWords.notAnswering + "."
        default: return e.localizedDescription
        }
    }
}

// 12-23, Richard: "no bugle omg its so undignified use a standard alarm sound". The Chumby's backup is a plain alarm
// beep now, and everything he reads says "backup beep". The names in the code (RingBirdsong, birdsong) stay as they were.
// The Chumby's backup birdsong (its chbackup.sh): an alarm never rang, or restarts cut its ring three times, so the
// Chumby plays birdsong for up to five minutes instead. Its ring line stays empty then, so a phone that reads only the
// line says "quiet" while the room rings. From the 12-24 device build a=ring (and every command's `now`) says so:
// "backup":{"on":true,"due":SECS,"since":SECS}. Today's Chumby never sends it, and then nothing here shows.
struct RingBirdsong: Decodable, Equatable, Sendable {
    var on: Bool
    // When the alarm it stands in for was due, and when the birdsong began, by the Chumby's clock.
    var due: Double?
    var since: Double?
    private struct Answer: Decodable { var ring: String?; var backup: RingBirdsong? }
    // From an a=ring answer: the birdsong, only while it plays.
    static func playing(in data: Data) -> RingBirdsong? {
        guard let a = try? JSONDecoder().decode(Answer.self, from: data), let b = a.backup, b.on else { return nil }
        return b
    }
    // "Your 11:00 AM alarm didn’t ring properly, so the Chumby is beeping instead." Not "didn't ring": a ring cut short
    // by restarts brings the backup too.
    var words: String {
        let t = due.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0).formatted(date: .omitted, time: .shortened) : nil }
        return "\(t.map { "Your \($0) alarm" } ?? "Your alarm") didn’t ring properly, so the Chumby is beeping instead."
    }
}

// Where the fold crosses the ringing page, for a page that can't see it yet (12-23, film stopqueued-openup 10.8 to 11.4
// and 36.5). The crease is only read once the page has come to rest: all through its slide up it read none, so the page
// came up laid out as on a folded phone (the keys at its foot, "Slide to stop" at the bottom edge) and jumped 150 pt to
// the fold when the slide ended; closing, it dropped back the same way for a frame. So a page of one size keeps what it
// last read at rest and lays out by that whenever it isn't at rest; a size never seen at rest goes by where the Duo's
// hinge is, the middle of the display, until it has read its own. The crease is in the page's own space.
enum RingFoldRule {
    // What a page of one size last read at rest: the crease, or that the fold was the system's (partly closed) and the
    // page is laid out plainly.
    enum Kept: Equatable { case crease(CGRect), plain }
    // The Duo open, by the page's size (folded it is under 600 pt wide upright, under 800 on its side): the hinge
    // across the display's middle, taken to be 40 pt wide as the real one is read. `top` and the rest: the page's safe area.
    static func guess(size: CGSize, top: CGFloat, bottom: CGFloat, leading: CGFloat, trailing: CGFloat) -> CGRect? {
        if size.height > size.width, size.width >= 600 {
            return CGRect(x: 0, y: (size.height + top + bottom) / 2 - top - 20, width: size.width, height: 40)
        }
        if size.width > size.height, size.width >= 800 {
            return CGRect(x: (size.width + leading + trailing) / 2 - leading - 20, y: 0, width: 40, height: size.height)
        }
        return nil
    }
    // What this reading leaves to be kept for its size: only a reading at rest says anything.
    static func keep(read: CGRect?, systems: Bool, atRest: Bool) -> Kept? {
        guard atRest else { return nil }
        return systems ? .plain : read.map { .crease($0) }
    }
    // The crease to lay out by. `read`: as the page reads it now; `systems`: the fold is in the system's own use.
    static func use(read: CGRect?, systems: Bool, atRest: Bool, kept: Kept?, guess: CGRect?) -> CGRect? {
        if atRest, systems { return nil }
        if atRest, let read { return read }
        switch kept {
        case .crease(let c)?: return c
        case .plain?: return nil
        case nil: return read ?? guess
        }
    }
}

// A list just saved (streams, times), as the Chumby's next reading should show it. Taken from the form that was sent,
// never from the list as it stands when the save ends: he may have changed it again meanwhile, and the note then said
// "kept only part of that" of a save that had landed whole, or passed one that hadn't (review of the join, 12-23).
struct SentList: Equatable {
    let action: String
    let lines: [String]
    // nil for a list that isn't looked for.
    init?(action: String, form: [(String, String)]) {
        let fields: [String]
        switch action { case "streams": fields = ["name", "url"]; case "sched": fields = ["time", "cmd", "val"]; default: return nil }
        let f = Dictionary(form, uniquingKeysWith: { a, _ in a }), n = Int(f["n"] ?? "") ?? 0
        self.action = action
        lines = (0..<n).map { i in fields.map { f["\(i)_\($0)"] ?? "" }.joined(separator: "\t") }
    }
    func same(_ s: ChumbyState) -> Bool {
        lines == (action == "streams" ? s.streams.map { $0.name + "\t" + $0.url } : s.schedule.map { $0.time + "\t" + $0.cmd + "\t" + $0.val })
    }
}

// A tried tone's Stop that the Chumby didn't carry out. Its own "still playing" is what "Couldn’t stop it." says
// already, so it isn't said a second time (as "It’s still playing.", the words it has everywhere else, 12-24).
enum ToneWords {
    static let endsItself = "It ends by itself in a few seconds."
    static func stopFailed(_ error: Error) -> String {
        if case ChumbyError.message("still playing") = error { return "Couldn’t stop it. " + endsItself }
        return "Couldn’t stop it. \(AlarmWriter.explain(error)) " + endsItself
    }
}

// An alarm's name at the start of a line: his own name is his spelling, letter for letter (the hero said "Omg" over the
// row's "omg", 12-23). Only the app's own words for an alarm he gave no name ("your 11:00 AM alarm") take a capital there.
enum AlarmNameLine {
    static func starting(name: String, label: String) -> String { name.isEmpty ? label.prefix(1).uppercased() + label.dropFirst() : label }
}

// A note's row opening (12-23, films tonefail 24.0 and stopnever 37.2: the row opened and then stood empty, its words
// coming 0.5 s after it began, 0.7 s before they were whole). The words come with the row: unseen in its first frames,
// while it is still short and the rows under it are on their way down, then eased in so they are whole as it comes to
// rest. Never an open row with nothing in it.
enum NoteSteps {
    // The row's own opening, about a third of a second.
    static let rowOpens: Double = 0.34
    // The words start once the row is most of the way open, and are whole as it stops.
    static let wordsAfter: Double = 0.1
    static let wordsOver: Double = 0.22
}

// The foot of a page: which bottom inset is the tab bar's (or the home indicator's) and which a keyboard's. The page's
// fade above the bar goes by the bar's alone, as last read with no keyboard up, so nothing under the keyboard is ever
// faded out and drawn in again as it leaves (12-23, films typing-open 25.1 and typing-closed 8.9).
enum FootInset {
    // The tab bar's inset is under 100 pt, the smallest keyboard's over 200.
    static let keyboardFrom: Double = 160
    static func isBar(_ inset: Double) -> Bool { inset <= keyboardFrom }
    // The bar's inset after a new reading: the reading itself, unless it is a keyboard's, which changes nothing.
    static func bar(was: Double, read: Double) -> Double { isBar(read) ? read : was }
}

// One Stop, one way, wherever it is pressed (12-23, the films: the Now card's Stop that never landed held "Stopping…"
// for 21.5 s before any word, while the ringing page said "Waiting for the Chumby…" 3 s after its press and gave the key
// back, with "Sent. The Chumby hasn’t confirmed yet.", at 12 s). The ringing page's clock is the Chumby's own (its
// answer, then ten seconds of its readings); a Stop with no such answer to wait on keeps the same clock by the seconds
// since the press.
enum StopSteps {
    enum Step: Equatable { case stopping, waiting, unconfirmed }
    static let waitingAt: TimeInterval = 3, unconfirmedAt: TimeInterval = 12
    static let unconfirmed = "Sent. The Chumby hasn’t confirmed yet."
    static func step(elapsed: TimeInterval) -> Step {
        elapsed >= unconfirmedAt ? .unconfirmed : elapsed >= waitingAt ? .waiting : .stopping
    }
    // What the card says while a Stop is on its way.
    static func words(_ s: Step) -> String { s == .stopping ? "Stopping…" : s == .waiting ? RingFollow.waitingWords : unconfirmed }
}

// "Nothing ringing", read from the Chumby's status, and what the phone may then take away (ChumbyModel.ringWentQuiet,
// ChumbyRingCard.sweep). Kept here for the tests.
enum RingQuiet {
    enum Plan: Equatable {
        // Something sounds, or is believed to: nothing of the ring goes.
        case keep
        // An ordinary reading: what is older than the reading goes. `songOver`: the Chumby itself has said no backup
        // plays, so a backup's card and notice left behind go too.
        case sweep(songOver: Bool)
        // A tap on a notice or card whose ring is over: all of it goes.
        case clear
    }
    // `answered`: a=ring came. `sounding`: it says the backup plays, or its line says a ring is on. `believed`: the app
    // or the Lock Screen still shows a backup's card. `tapped`: he tapped the ring's notice or card.
    // 12-23: a tap cleared everything away on the status reading's word alone, without asking a=ring, and a backup's
    // card stayed protected for six minutes even after the Chumby had said it was over. When a=ring can't answer,
    // nothing changes from before: what is believed playing is kept, the rest is swept or cleared.
    static func plan(answered: Bool, sounding: Bool, believed: Bool, tapped: Bool) -> Plan {
        if answered { return sounding ? .keep : tapped ? .clear : .sweep(songOver: true) }
        if believed { return .keep }
        return tapped ? .clear : .sweep(songOver: false)
    }
    // How long a backup can last (5 min, and the Chumby's own 4 s looks): its card and notice are left alone that long
    // by a sweep that has no word from the Chumby, and a kept ring is looked at again after it.
    static let songFor: TimeInterval = 330
    // A card on the Lock Screen, its ring begun at `at` (snoozed until `until`), against a reading taken 30 s after `cut`.
    static func takesCard(at: Double, until: Double?, liveSong: Bool, cut: Double, songOver: Bool) -> Bool {
        if liveSong && !songOver { return false }
        return at < cut && (until ?? 0) < cut
    }
    // A delivered notice of a ring begun at `at` (when it says).
    static func takesNotice(at: Double?, delivered: Double, song: Bool, cut: Double, songOver: Bool) -> Bool {
        if song && !songOver && delivered > cut - songFor { return false }
        return (at ?? delivered) < cut && delivered < cut
    }
    // Whether a fresh reading with nothing ringing is taken through ringWentQuiet: at a ring's end, once per opening,
    // and (12-23) again once something kept as too fresh can be judged: with the app left open, the phone's own alarm
    // for a ring was never looked at again after its 12 minutes. No timer: an ordinary reading after `again` does it.
    static func looks(rangBefore: Bool, swept: Bool, again: Date?, now: Date) -> Bool {
        rangBefore || !swept || (again.map { now >= $0 } ?? false)
    }
}
extension ChumbyState {
    // Whether an alarm was due in the last `window` seconds: the only time the birdsong can be playing, so the only time
    // the app asks the Chumby about it. Every alarm counts, on or off (a one-time alarm is switched off once its minute
    // has come) and whatever the calendar's day says: asking once too often costs little.
    func ringDue(within window: TimeInterval, now: Date = Date()) -> Bool {
        let from = now.addingTimeInterval(-window)
        return alarms.contains { a in
            if a.when == "once" { return Double(a.time).map { $0 * 60 > from.timeIntervalSince1970 && $0 * 60 <= now.timeIntervalSince1970 } ?? false }
            return a.isOn && (a.nextFire(after: from).map { $0 <= now } ?? false)
        }
    }
    // Why a repeating alarm of his stays quiet today (12-23): the calendar set today's alarm, and on such a day the
    // Chumby passes his repeating alarms over ("Calendar days skip my other alarms"). `name` and `at`: the calendar's
    // alarm that day, when the list still has it; `rang`: the Chumby logged its ring.
    struct QuietToday: Equatable {
        var name: String?
        var at: Date?
        var rang = false
        func words(now: Date = Date()) -> String {
            guard let name, let at else { return "Skipped today: your calendar set today’s alarm" }
            let t = at.formatted(date: .omitted, time: .shortened)
            if rang { return "Skipped today: your “\(name)” alarm rang at \(t)" }
            return at > now ? "Skipped today: “\(name)” wakes you at \(t)" : "Skipped today: “\(name)” was set for \(t)"
        }
    }
    func quietToday(_ a: Alarm, now: Date = Date()) -> QuietToday? {
        guard a.isOn, a.when != "once", !a.isCalendar, !a.isHelper else { return nil }
        let cal = ChumbyClock.calendar, before = cal.startOfDay(for: now).addingTimeInterval(-1)
        // Today's ring of it, by the Chumby's day; passed over by the calendar's day (his own skip is another matter).
        guard let fire = a.nextFire(after: before), cal.isDate(fire, inSameDayAs: now), ring(of: a, after: before, skip: false) != fire else { return nil }
        let todays = alarms.compactMap { c -> (alarm: Alarm, at: Date)? in
            guard c.isCalendar, c.when == "once", let m = Double(c.time) else { return nil }
            let d = Date(timeIntervalSince1970: m * 60)
            return cal.isDate(d, inSameDayAs: now) ? (c, d) : nil
        }
        // The one still to ring, else the latest.
        guard let c = todays.filter({ $0.alarm.isOn && $0.at > now }).min(by: { $0.at < $1.at }) ?? todays.max(by: { $0.at < $1.at }) else { return QuietToday() }
        let rang = ends.contains { $0.name == c.alarm.name && $0.kind != "replaced" && cal.isDate(Date(timeIntervalSince1970: $0.t), inSameDayAs: now) }
        return QuietToday(name: String(c.alarm.name.dropFirst(Alarm.calendarPrefix.count)), at: c.at, rang: rang)
    }
}

// A skip or its undo pressed where nothing can be said back (the Home Screen widget, Control Center) and not carried
// out: what the notice says (12-23). He must never be left believing an alarm is off when it isn't, or on when it's off,
// so the words follow what is known. Nothing sent: nothing changed, said flatly. Sent and not confirmed: neither
// "skipped" nor "not skipped" is claimed, and he is told to look.
enum SkipNotice {
    static let skipDoubt = "The Chumby didn’t confirm the skip. Check the alarm before you sleep."
    static let undoDoubt = "The Chumby didn’t confirm the undo. Check the alarm before you sleep."
    // `sent`: the request had gone to the Chumby before the failure.
    static func words(skip: Bool, sent: Bool, error: Error) -> (title: String, body: String) {
        guard sent else { return (skip ? "Not skipped" : "Skip not undone", AlarmWriter.explain(error)) }
        // The Chumby's own word on it (the skip not confirmed off with a just-this-once behind it: "Both may ring.").
        if case ChumbyError.refused(let why) = error { return (skip ? "Skip not confirmed" : "Undo not confirmed", why) }
        return (skip ? "Skip not confirmed" : "Undo not confirmed", skip ? skipDoubt : undoDoubt)
    }
}

// MARK: - Just this once, as the Chumby holds it (shared with the widgets; the writing side is in ChumbyJustOnce.swift)
enum JustOnce {
    static let suffix = " (just this once)"
    // How far after the usual time it may go: never past the next morning's.
    static let longest = 12 * 60
    static func isOne(_ a: Alarm) -> Bool { a.when == "once" && a.name.hasSuffix(suffix) }
    // What still rings after a failed move: "Your usual alarm rings.", or for a one-time alarm (no usual), at its set time.
    static func ringsAsSet(_ a: Alarm) -> String { a.setOnce ? "Your alarm rings at the time it’s set for." : "Your usual alarm rings." }
    static func name(for a: Alarm) -> String {
        let base = a.isCalendar ? String(a.name.dropFirst(Alarm.calendarPrefix.count)) : a.name.isEmpty ? "\(a.clock) \(a.meridiem) alarm" : a.name
        return String(base.prefix(40)).trimmingCharacters(in: .whitespaces) + suffix
    }
}

// A ring already moved, moved again (12-29). It went back to its usual time first (the skip taken back, the one-off removed)
// and was then set anew: three sends with a reading after each, up to a minute, and a failure said of any of them. The
// Chumby's own "just this once" puts a new one-off in the place of the last one for that alarm and keeps the skip, in one
// send, so a move is that alone. `standing`: the one there now, when that is all it takes.
extension JustOnce {
    static func standing(_ s: ChumbyState, original: Alarm, due: Date, now: Date = Date()) -> JustOnceNow? {
        guard !original.isCalendar, let j = s.justOnce(now: now), j.pinned, j.alarm.name == name(for: original), j.original?.key == original.key,
              let u = j.usual, abs(u.timeIntervalSince(due)) < 60, due.timeIntervalSince(now) >= 180 else { return nil }
        return j
    }
    // The Chumby holds it as asked: there and switched on, with the sound asked for, and the usual ring skipped.
    static func holds(_ s: ChumbyState, one: Alarm, skipping original: Alarm, due: Date) -> Bool { there(s, one) && skipped(s, original, due) }
    static func there(_ s: ChumbyState, _ one: Alarm) -> Bool {
        s.alarms.contains { $0.key == one.key && $0.isOn && $0.type == one.type && $0.arg == one.arg && $0.param == one.param && $0.duration == one.duration && $0.snooze == one.snooze }
    }
    static func skipped(_ s: ChumbyState, _ original: Alarm, _ due: Date) -> Bool {
        s.skipped.map { $0.name == original.name && abs($0.date.timeIntervalSince(due)) < 60 } ?? false
    }
}

// A "just this once" on the Chumby, and how it stands: the alarm it replaces, that alarm's usual ring, and whether the
// Chumby's one skip is on that ring.
struct JustOnceNow {
    var alarm: Alarm
    var at: Date
    var original: Alarm?
    var usual: Date?
    var pinned: Bool
    var skip: SkippedAlarm?
    // The skip it stands behind, when that's where the Chumby's skip is.
    var replaces: SkippedAlarm? { pinned ? skip : nil }
    // Removing it leaves the usual alarm to ring (skip taken back first, when it's pinned), as long as that's still ahead.
    var canUndo: Bool { usual.map { $0 > Date() } ?? false }
    // Not standing behind its skip: the usual one rings as well (the skip moved elsewhere), or it's alone because the
    // usual one has gone (turned off, deleted, its calendar day dropped).
    var orphan: Bool { !pinned && (usual == nil || usual! > Date()) }
}

extension ChumbyState {
    // The first "just this once" still to ring.
    func justOnce(now: Date = Date()) -> JustOnceNow? {
        guard let (one, at) = alarms.filter({ JustOnce.isOne($0) && $0.isOn }).compactMap({ a in a.nextFire(after: now).map { (a, $0) } }).min(by: { $0.1 < $1.1 }) else { return nil }
        // The alarm it stands in for: same name before the suffix, with a ring in the 12 hours up to it.
        let from = at.addingTimeInterval(-Double(JustOnce.longest * 60) - 60)
        let candidates = alarms.filter { !JustOnce.isOne($0) && JustOnce.name(for: $0) == one.name }
            .compactMap { a in ring(of: a, after: from, skip: false).flatMap { $0 <= at ? (a, $0) : nil } }
        let best = candidates.max { $0.1 < $1.1 }
        let skip = skipped.flatMap { $0.date > now ? $0 : nil }
        let pinned = best.map { b in skip.map { $0.name == b.0.name && abs($0.date.timeIntervalSince(b.1)) < 60 } ?? false } ?? false
        return JustOnceNow(alarm: one, at: at, original: best?.0, usual: best?.1, pinned: pinned, skip: skip)
    }
    // A reading as the screen shows it while a skip or its undo is on its way. `asked` is the skip as asked, until its
    // answer is in; `kept` is a skip held on screen while its one-off is being removed, and it goes with the one-off.
    func withSkip(asked: (skipped: SkippedAlarm?, until: Date)?, kept: SkippedAlarm?, now: Date = Date()) -> ChumbyState {
        var s = self
        if let w = asked, now <= w.until { s.skipped = w.skipped }
        if let k = kept, s.justOnce(now: now) != nil { s.skipped = k }
        return s
    }
}

// The address the app reaches the Mac (or the Chumby) through, kept in the Keychain as well as the app's settings. A new
// install of the same app (a TestFlight build replacing a Mac-signed one, or the app deleted and put back) starts with
// empty settings, but the Keychain keeps its items for the same team and bundle, so the address comes back on its own
// (Richard, 2026-11-10: "make sure that doesnt happen in the future").
//
// Its own Keychain item since 2026-11-20. The old one ("local.macpro.address", account "address") is the same item the
// Mac Pro and TV apps keep their address in, and the App Store signing gives every app the team's whole Keychain (the
// profile's "TEAM.*" group, store-sign.sh), so the apps read and replaced each other's. The Chumby app took the Mac Pro
// app's bridge address as its own and sent every reading there (the bridge's log: GET /cgi-bin/custom/app 404, in bursts
// whenever the app was open). At home its Wi-Fi route straight to the Chumby hid it; on cellular it said "Can't reach the
// Mac" while the Chumby's cache was answering (Richard, 11-20: "proxy reliability is like the most important thing").
// The old item is never read, written or deleted from here again, and the Mac's bridge is never taken for the Chumby's.
enum SavedAddress {
    private static let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.macpro.chumby.address", kSecAttrAccount as String: "address"]
    static var builtIn: String { Bundle.main.object(forInfoDictionaryKey: "DefaultAddress") as? String ?? "" }
    // Settings first, then the Keychain, then the address baked into this build; never one that is the Mac's bridge.
    static var value: String {
        let stored = UserDefaults.standard.string(forKey: "address") ?? ""
        for a in [stored, sharedValue() ?? "", keychain() ?? ""] where usable(a) { return a }
        return builtIn
    }
    static func usable(_ a: String) -> Bool { !a.trimmingCharacters(in: .whitespaces).isEmpty && !isMacBridge(a) }
    // The Mac's own bridge (MacAddress, baked at signing): it has no Chumby path, so an address naming it is a mix-up.
    static func isMacBridge(_ a: String) -> Bool {
        guard let mac = Bundle.main.object(forInfoDictionaryKey: "MacAddress") as? String, let m = URL(string: mac), let mh = m.host,
              let u = URL(string: a.trimmingCharacters(in: .whitespaces)), let uh = u.host else { return false }
        func port(_ x: URL) -> Int { x.port ?? (x.scheme == "https" ? 443 : 80) }
        return mh.lowercased() == uh.lowercased() && port(m) == port(u)
    }
    // The address shared with this app's widgets, controls and share sheet: a Keychain item in the app's shared access
    // group ("<team>.local.macpro.Chumby.shared"), which the TestFlight signing (store-sign.sh) gives the app and each of
    // its extensions. Their own settings and Keychain are their own, so before this they only ever had the address
    // baked into the build. No group (a simulator build, no team in the bundle id): nil, and nothing changes.
    static var sharedGroup: String? {
        // The team, as the signing writes it into Info.plist (AppIdentifierPrefix, "TEAM."), else from the bundle id it gives.
        let prefix = (Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String)?.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard let team = prefix.flatMap({ $0.isEmpty ? nil : Substring($0) }) ?? Bundle.main.bundleIdentifier?.split(separator: ".").first(where: { $0.count == 10 && $0.allSatisfy { $0.isUppercase || $0.isNumber } }) else { return nil }
        return "\(team).local.macpro.Chumby.shared"
    }
    static func sharedValue() -> String? {
        guard let g = sharedGroup else { return nil }
        var q = base
        q[kSecAttrAccessGroup as String] = g
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func share(_ s: String) {
        guard let g = sharedGroup, sharedValue() != s else { return }
        var q = base
        q[kSecAttrAccessGroup as String] = g
        SecItemDelete(q as CFDictionary)
        guard !s.isEmpty else { return }
        q[kSecValueData as String] = Data(s.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        // The widgets redraw with the new address rather than at their next refresh.
        if SecItemAdd(q as CFDictionary, nil) == errSecSuccess { WidgetCenter.shared.reloadAllTimelines() }
    }
    static func save(_ s: String) {
        UserDefaults.standard.set(s, forKey: "address")
        share(s)
        guard keychain() != s else { return }
        SecItemDelete(base as CFDictionary)
        guard !s.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(s.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
    static func keychain() -> String? {
        var q = base
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}

// How long the octopus's line stays up (Richard, 12-04: "the octopus messages disappear too quickly"): long enough to read,
// 1.5 s plus 60 ms a word, never under 3 s. A tap puts it away sooner; a finger on it keeps it.
extension ChumbyState {
    // Whether the ring at `at` is the alarm that took its shift day (12-04): a calendar one-off held switched off at that
    // very minute. Skipping it from a widget, Siri or Shortcuts would leave the shift with no alarm, so they don't.
    func takesTheDay(_ at: Date) -> Bool {
        let m = String(Int((at.timeIntervalSince1970 / 60).rounded()))
        return alarms.contains { $0.isCalendar && $0.when == "once" && !$0.isOn && $0.time == m }
    }
}

enum OctoSay {
    static func onScreen(_ text: String) -> TimeInterval {
        let words = text.split { $0 == " " || $0 == "\n" }.count
        return max(3, 1.5 + 0.06 * Double(words))
    }
}

// The ring keys' rules that the card, the app and the plain tests share (this file is in all three).
enum RingPress {
    // The card's word for the press on its way, once a Snooze has its answer: gone, unless he has pressed Stop since (12-25: the
    // card then read "Snoozed", no Stop in sight, for the two seconds the Stop still took).
    static func after(snooze working: String?) -> String? { working == "Snoozing…" ? nil : working }
    // A Snooze pressed again (12-12): the Chumby confirmed one less than a minute ago and its snooze still runs on the card,
    // so this press is that one again and sends nothing (sent again, it found nothing ringing and ended the card).
    static func snoozeStands(confirmedAt: Date?, cardAgain: Date?, now: Date) -> Bool {
        guard let t = confirmedAt, now.timeIntervalSince(t) >= 0, now.timeIntervalSince(t) < 60 else { return false }
        return (cardAgain ?? .distantPast) > now
    }
}

// MARK: - A song's cover
// Richard, 12-17: "the woke up to section is broken like wrong album art". Each song's cover was the first answer of an
// iTunes search for "artist title", whatever it was: "I Feel (Album Version)" by The Sundays showed Aminé's "Sundays",
// "ARE WE STILL FRIENDS?" another Tyler, The Creator album, "From The Start" a single, not Bewitched. Now an answer only
// counts when it is that song by that artist, and the cover is the album Pandora named: the song on that album first,
// then that album's own cover (another of its songs, or the album itself), and only then the song on another release.
// Nothing that fits is no cover (the octopus tile), never another song's.
enum CoverMatch {
    struct Hit: Decodable, Equatable {
        var trackName: String?; var artistName: String?; var collectionName: String?
        var artworkUrl100: String?; var trackViewUrl: String?; var collectionViewUrl: String?; var trackTimeMillis: Double?
    }
    struct Results: Decodable { let results: [Hit] }
    // How well an answer fits: the song on Pandora's album; that album's cover; the same song on another release.
    enum Fit: Int, Comparable { case otherRelease = 1, album = 2, song = 3; static func < (a: Fit, b: Fit) -> Bool { a.rawValue < b.rawValue } }
    struct Choice: Equatable { var hit: Hit; var fit: Fit
        // The cover at a size the largest tile (220 pt) is sharp at.
        var art: URL? { hit.artworkUrl100.flatMap { URL(string: $0.replacingOccurrences(of: "100x100", with: "600x600")) } }
        // The song itself when it was found; otherwise the album.
        var link: URL? { (fit == .album ? (hit.collectionViewUrl ?? hit.trackViewUrl) : (hit.trackViewUrl ?? hit.collectionViewUrl)).flatMap(URL.init(string:)) }
        // Its length only when it is this song (the ring's songs are told apart by it).
        var length: Double? { fit == .album ? nil : hit.trackTimeMillis.map { $0 / 1000 } }
    }
    // What a release adds in brackets or after a dash ("(Album Version)", "[Remastered]", " - Single").
    static func bare(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+[-–]\s+.*$"#, with: "", options: .regularExpression)
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: "'‘’\"“” "))
        return t.isEmpty ? s : t
    }
    // Compared without case, accents, punctuation or what a release adds.
    static func norm(_ s: String) -> String {
        let t = bare(s).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX")).replacingOccurrences(of: "&", with: " and ")
        return String(t.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init)).lowercased()
    }
    // The versions that sound (and look) different: these must agree, so "Step On Me (Sped Up Version)" is never the
    // original's cover, nor a song its instrumental's.
    static let versions = ["sped up", "slowed", "remix", "live", "acoustic", "instrumental", "demo", "karaoke", "unplugged", "reverb", "nightcore", "8d"]
    static func version(_ s: String) -> Set<String> {
        let low = s.lowercased()
        var extra = ""
        if let r = try? NSRegularExpression(pattern: #"[\(\[]([^\)\]]*)[\)\]]|\s[-–]\s(.*)$"#) {
            for m in r.matches(in: low, range: NSRange(low.startIndex..., in: low)) {
                for g in 1...2 { if let x = Range(m.range(at: g), in: low) { extra += " " + low[x] } }
            }
        }
        return Set(versions.filter { extra.range(of: "\\b" + $0 + "s?\\b", options: .regularExpression) != nil })
    }
    static func artists(_ s: String) -> Set<String> {
        let parts = s.lowercased().replacingOccurrences(of: #"\s+(feat\.?|ft\.?|featuring|with|x|and)\s+|[,&/]"#, with: "|", options: .regularExpression).split(separator: "|")
        return Set(parts.map { norm(String($0)) }.filter { $0.count > 1 })
    }
    static func sameArtist(_ a: String, _ b: String) -> Bool {
        let x = norm(a), y = norm(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        if x == y || (min(x.count, y.count) >= 4 && (x.contains(y) || y.contains(x))) { return true }
        return !artists(a).isDisjoint(with: artists(b))
    }
    static func sameTitle(_ a: String, _ b: String) -> Bool { let x = norm(a); return !x.isEmpty && x == norm(b) && version(a) == version(b) }
    static func sameAlbum(_ a: String, _ b: String) -> Bool { let x = norm(a); return !x.isEmpty && x == norm(b) && version(a) == version(b) }
    // The best answer for this song, or nil when none is it. Ties go to the search's own order.
    static func best(_ s: Song, _ hits: [Hit]) -> Choice? {
        var out: Choice?
        for h in hits where h.artworkUrl100 != nil {
            guard sameArtist(s.artist, h.artistName ?? "") else { continue }
            let title = h.trackName.map { sameTitle(s.title, $0) } ?? false
            let album = sameAlbum(s.album, h.collectionName ?? "")
            let fit: Fit? = title && album ? .song : album ? .album : title ? .otherRelease : nil
            if let fit, fit > (out?.fit ?? .otherRelease) || out == nil { out = Choice(hit: h, fit: fit) }
        }
        return out
    }
    // The searches, in turn, each only if the ones before found no cover from Pandora's album: the song by its artist;
    // the album by its artist; the song by its album (a name of three artists found nothing, as Pandora writes it).
    static func searches(_ s: Song) -> [(term: String, entity: String)] {
        var out = [(s.artist + " " + bare(s.title), "song")]
        if !bare(s.album).isEmpty {
            out.append((s.artist + " " + bare(s.album), "album"))
            out.append((bare(s.title) + " " + bare(s.album), "song"))
        }
        return out
    }
    // A title as shown: Pandora's "(Album Version)", "(2022 Remaster)", " - Single Version" are release notes, not the
    // song's name, and read as clutter under a cover (12-17, "weird formatting"). What tells the song apart stays: "(Sped
    // Up Version)", "(Live)", "(feat. …)".
    static func shown(_ title: String) -> String {
        let note = #"(album|single|lp|original|mono|stereo|radio|explicit|clean|bonus|digital|deluxe)? ?(version|edit|mix|track)?|.*remaster(ed)?.*|explicit|clean"#
        var t = title
        for p in [#"\s*[\(\[]\s*(?i:"# + note + #")\s*[\)\]]"#, #"\s+[-–]\s+(?i:"# + note + #")\s*$"#] {
            t = t.replacingOccurrences(of: p, with: "", options: .regularExpression)
        }
        t = t.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? title : t
    }
    static func url(_ term: String, _ entity: String) -> URL? {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [.init(name: "term", value: term), .init(name: "entity", value: entity), .init(name: "limit", value: "25")]
        return c.url
    }
}

// MARK: - The end of a ring, on the phone (12-25)
// With no way to the Mac as a ring begins, the card's address never reaches the Mac and nothing can take the card down;
// a Stop pressed on the phone goes nowhere either, even with the Chumby on the same network beside it. What follows
// is how the phone reaches the Chumby and the Mac during a ring, and what it takes away when the ring is over. Plain rules,
// so ci/chumby-tests.sh runs them as they are.

// The ways to the Chumby, one after the other but not one at the end of the other. The Mac's comes first (its queue keeps
// the Chumby to one request at a time); the Chumby's own address on the local network is asked too when the Mac's has not
// answered in two seconds, or at once when it has failed. The first answer is taken and the rest are dropped. Before, the
// second way waited for the first to time out: 8 s for a reading, up to 22 for a press.
enum RingReach {
    static let headstart: TimeInterval = 2
    static let nap: @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64(max(0, $0) * 1_000_000_000)) }
    private enum Got<T: Sendable>: Sendable { case value(Int, T), failed(Error), turn(Int) }
    static func race<R: Sendable, T: Sendable>(_ routes: [R], headstart: TimeInterval = RingReach.headstart, sleep: @escaping @Sendable (TimeInterval) async -> Void = RingReach.nap,
                                               _ work: @escaping @Sendable (R) async throws -> T) async throws -> (route: R, value: T) {
        guard !routes.isEmpty else { throw ChumbyError.deviceDown }
        return try await withThrowingTaskGroup(of: Got<T>.self) { g in
            var next = 0, going = 0
            var last: Error = ChumbyError.deviceDown
            func start() {
                let i = next
                next += 1; going += 1
                g.addTask { do { return .value(i, try await work(routes[i])) } catch { return .failed(error) } }
                if i + 1 < routes.count { g.addTask { await sleep(headstart); return .turn(i + 1) } }
            }
            start()
            while let got = try await g.next() {
                switch got {
                case .value(let i, let v): g.cancelAll(); return (routes[i], v)
                case .turn(let i): if i == next { start() }
                case .failed(let e):
                    going -= 1; last = e
                    if next < routes.count { start() } else if going == 0 { g.cancelAll(); throw last }
                }
            }
            throw last
        }
    }
}

// A Stop or Snooze that can't get through (no way to the Chumby answers): said at once, tried again and again, and never
// carried out on another ring. The first go is sent as it always was. After that each go looks first: quiet by now, it is
// done (it was stopped there); another ring, it is dropped; the same one, it is sent. "The same" is its name,
// and from a minute after the press its own minute too, by the Chumby's note of when it began: with no such note it isn't sent.
enum RingSend {
    static let cantStop = "Can’t reach the Chumby. Stop it there.", cantSnooze = "Can’t reach the Chumby. Snooze it there."
    static func cant(stop: Bool) -> String { stop ? cantStop : cantSnooze }
    // How long a press is kept trying, and how long a way may take to answer before it is said that none does.
    static let stopFor: TimeInterval = 300, snoozeFor: TimeInterval = 60, saidAfter: TimeInterval = 3
    static let waits: [TimeInterval] = [1, 1.5, 2, 3]
    static let sure: TimeInterval = 60, minute: TimeInterval = 150
    // The ring pressed on: its name (as shown, or as the Chumby has it) and when it began.
    struct Tie: Equatable, Sendable {
        var name: String?, at: Double?
        init(name: String? = nil, at: Double? = nil) { self.name = name; self.at = at }
    }
    static func plain(_ n: String) -> String { (n.hasPrefix(Alarm.calendarPrefix) ? String(n.dropFirst(Alarm.calendarPrefix.count)) : n).trimmingCharacters(in: .whitespaces).lowercased() }
    enum Look: Equatable { case same, quiet, another, snoozed }
    static let other = "another ring"
    // Whether a card or notice (its ring's name, when it began) is of the ring pressed on.
    static func same(_ t: Tie, name: String?, at: Double?) -> Bool {
        if let a = t.name, let b = name, !a.isEmpty, plain(a) != plain(b) { return false }
        if let a = t.at, let b = at { return abs(a - b) <= minute }
        return true
    }
    // `rang`: when the Chumby's newest ring began, by its own note; `after`: seconds since the press.
    static func look(_ now: RingNow, stop: Bool, tie: Tie, rang: Double?, after: TimeInterval) -> Look {
        var s = Sys(); s.ring = now.ring
        guard let r = s.ringing else {
            guard now.birdsong else { return .quiet }
            // its backup beep, for the alarm due at `due`
            guard let due = now.backup?.due, let at = tie.at else { return after < sure ? .same : .another }
            return abs(due - at) <= minute ? .same : .another
        }
        if let n = tie.name, !n.isEmpty, plain(n) != plain(r.name) { return .another }
        if after >= sure { guard let rang, let at = tie.at, abs(rang - at) <= minute else { return .another } }
        return r.snoozed && !stop ? .snoozed : .same
    }
    // No way to the Chumby answered, or none could say what became of it.
    static func noWay(_ e: Error) -> Bool {
        if let u = e as? URLError { return u.code != .cancelled }
        if e is DecodingError { return true }
        switch e {
        case ChumbyError.deviceDown, ChumbyError.busy, ChumbyError.wrongPlace: return true
        case ChumbyError.message(let m): return m == "No answer" || m == "No answer from the Chumby."
        default: return false
        }
    }
    private final class Once: @unchecked Sendable {
        private let lock = NSLock(); private var done = false
        func take() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
    }
    // `reach`: some way answers. `look`: a=ring read now, with the Chumby's note of its newest ring when asked for.
    // `cannot`: told once, the moment it is known that nothing gets through.
    static func run(stop: Bool, command: String, tie: Tie, keep: TimeInterval,
                    reach: @escaping @Sendable () async throws -> Void,
                    send: @Sendable (String) async throws -> RingAnswer,
                    look: @Sendable (Bool) async throws -> (now: RingNow, rang: Double?),
                    cannot: @escaping @Sendable () async -> Void,
                    clock: @Sendable () -> Date = { Date() },
                    sleep: @escaping @Sendable (TimeInterval) async -> Void = RingReach.nap) async throws -> RingAnswer {
        let pressed = clock(), once = Once()
        let say: @Sendable () async -> Void = { if once.take() { await cannot() } }
        let dog = Task { await sleep(saidAfter); if !Task.isCancelled { await say() } }
        defer { dog.cancel() }
        var tries = 0
        while true {
            do {
                try await reach()
                dog.cancel()
                // Not sent on faith once any time has gone by: the phone may have slept in between, hours even.
                if tries > 0 || clock().timeIntervalSince(pressed) > 10 {
                    let asked = clock(), after = asked.timeIntervalSince(pressed)
                    let l = try await look(after >= sure)
                    switch RingSend.look(l.now, stop: stop, tie: tie, rang: l.rang, after: after) {
                    case .quiet: return RingAnswer(done: true, how: stop ? "quiet by then" : "nothing ringing", ring: "")
                    case .another: throw ChumbyError.message(other)
                    case .snoozed: return RingAnswer(done: true, how: "snoozed by then", ring: l.now.ring)
                    case .same: break
                    }
                    guard clock().timeIntervalSince(asked) < 10, clock().timeIntervalSince(pressed) < keep else { throw ChumbyError.busy }
                }
                return try await send(command)
            } catch where noWay(error) { dog.cancel(); await say() }
            let wait = waits[min(tries, waits.count - 1)]
            tries += 1
            if !Task.isCancelled, clock().timeIntervalSince(pressed) + wait < keep { await sleep(wait) }
            if Task.isCancelled || clock().timeIntervalSince(pressed) + wait >= keep { throw ChumbyError.message(cant(stop: stop)) }
        }
    }
}

// What the phone still owes the Mac: its address for notifications, the one that starts a card, and each card's own. Each
// used to be sent once, and all of them could be lost in the same few seconds. Now each stays here until the Mac has
// said it has it, tried again a second later, then less often; and at once when something changes (the app comes forward, a
// push wakes it, the network comes back).
struct RingOutbox: Equatable {
    static let waits: [TimeInterval] = [1, 2, 3, 5, 8, 13, 20, 30, 60]
    struct Owed: Equatable { var stamp: String; var tries = 0; var next: Date }
    private(set) var owed: [String: Owed] = [:]
    private(set) var told: [String: String] = [:]
    // `stamp`: what is owed under this key; the same again, already told or on its way, is nothing new.
    @discardableResult mutating func owe(_ key: String, _ stamp: String, now: Date) -> Bool {
        if told[key] == stamp { owed[key] = nil; return false }
        if owed[key]?.stamp == stamp { return false }
        owed[key] = Owed(stamp: stamp, next: now)
        return true
    }
    mutating func sent(_ key: String, _ stamp: String, took: Bool, now: Date) {
        if took { told[key] = stamp }
        guard var o = owed[key], o.stamp == stamp else { return }   // something newer is owed by now
        if took { owed[key] = nil; return }
        o.next = now.addingTimeInterval(Self.waits[min(o.tries, Self.waits.count - 1)])
        o.tries += 1
        owed[key] = o
    }
    // A card that is gone needs no address.
    mutating func drop(_ key: String) { owed[key] = nil; told[key] = nil }
    // Something changed that may have mended the way: everything is tried again now.
    mutating func kick(now: Date) { for k in owed.keys { owed[k]?.next = now; owed[k]?.tries = 0 } }
    func due(_ now: Date) -> [String] { owed.filter { $0.value.next <= now }.keys.sorted() }
    var next: Date? { owed.values.map(\.next).min() }
}

// The Mac's word that a ring changed, and what goes from the phone by it: its notices, and its card.
//  - Stopped or snoozed by hand: nothing stays (a snooze's card does, and says until when).
//  - Over without him (played out, cut): "Alarm ringing" goes, the one quiet line that says so stays.
enum RingTidy {
    static let same: Double = 120
    struct Word: Equatable {
        enum Kind: Equatable { case ended, leaveNothing, snoozed }
        var kind: Kind
        // when that ring began: another's notices and card are left alone
        var at: Double?
    }
    struct Notice: Equatable { var id: String; var at: Double?; var over: Bool }
    private static func yes(_ v: Any?) -> Bool { (v as? NSNumber)?.boolValue ?? false }
    private static func num(_ v: Any?) -> Double? { ((v as? NSNumber)?.doubleValue).flatMap { $0 > 0 ? $0 : nil } }
    static func word(_ ring: Any?) -> Word? {
        guard let r = ring as? [String: Any] else { return ring is NSNull ? Word(kind: .ended) : nil }
        let at = num(r["at"])
        if let now = r["now"] as? [String: Any], yes(now["snoozed"]) { return Word(kind: .snoozed, at: at) }
        if yes(r["over"]) { return Word(kind: yes(r["stopped"]) || yes(r["clear"]) ? .leaveNothing : .ended, at: at) }
        return yes(r["snoozed"]) ? Word(kind: .snoozed, at: at) : nil
    }
    // What is true of the ring, from a notice that puts another away: a snooze's says "over" for the old words' sake and
    // the snooze itself in `now` (push.js ringRestate).
    static func truth(_ info: [AnyHashable: Any]) -> [AnyHashable: Any] {
        guard let r = info["ring"] as? [String: Any], let now = r["now"] as? [String: Any] else { return info }
        return info.merging(["ring": now]) { $1 }
    }
    // A delivered notification as this sees it; nil when it is no ring's.
    static func notice(id: String, info: [AnyHashable: Any], ringID: String) -> Notice? {
        // "Your backup alarm isn't set", sent ten minutes before a ring (push.js backupCheck): old news once that ring is over.
        if id == "chumby-backup" || info["alert"] as? String == "chumby-backup" { return num(info["for"]).map { Notice(id: id, at: $0, over: false) } }
        guard (info["alert"] as? String) == ringID || id == ringID || id.hasPrefix(ringID + "-") else { return nil }
        let r = info["ring"] as? [String: Any]
        let minute = id.hasPrefix(ringID + "-") ? Double(id.dropFirst(ringID.count + 1)).map { $0 * 60 } : nil
        return Notice(id: id, at: num(r?["at"]) ?? minute, over: yes(r?["over"]))
    }
    // 12-31: the alarm was moved, deleted or skipped, so the "No iPhone backup for …" about its old time goes (push.js backupNoticeLeft:
    // {gone: "chumby-backup", for: the ring's second, at: when that was sent}). That notice and no other, whatever `gone` says: never a
    // ring's, nor the one about another time. A push iOS held back takes nothing away that came after it was sent (a skip undone, and
    // the same ring told of again); one that doesn't say when it was sent takes nothing.
    static func gone(_ word: Any?, from told: [(id: String, info: [AnyHashable: Any], came: Date)]) -> [String] {
        guard let w = word as? [String: Any], w["gone"] as? String == "chumby-backup", let at = num(w["for"]), let sent = num(w["at"]) else { return [] }
        return told.filter { n in
            n.info["ring"] == nil && (n.info["alert"] as? String ?? n.id) == "chumby-backup" && num(n.info["for"]) == at && n.came.timeIntervalSince1970 <= sent
        }.map(\.id)
    }
    // `card`: a card is up to say what the notice says (a snooze with no card keeps its line).
    static func takes(_ n: Notice, _ w: Word, card: Bool) -> Bool {
        if let a = n.at, let b = w.at, abs(a - b) > same { return a < b && !n.over }   // an older "ringing" is no truer
        switch w.kind {
        case .leaveNothing: return true
        case .ended: return !n.over
        case .snoozed: return card || !n.over
        }
    }
    static func ends(cardAt: Double, _ w: Word) -> Bool { w.kind != .snoozed && (w.at.map { cardAt <= $0 + same } ?? true) }
    // The notice that brought the word may be put up a moment after the app was woken for it: taken away again then.
    static let again: [TimeInterval] = [1, 3]
    // When a card nothing more reaches stops claiming anything: iOS redraws it by itself then ("Rang at 7:30 AM", with a
    // Stop). The Mac moves it on for as long as it rings (push.js cardStale, the same three minutes).
    static let holds: TimeInterval = 180
    static func stale(until: Date?, now: Date) -> Date { (until.flatMap { $0 > now ? $0 : nil } ?? now).addingTimeInterval(holds) }
}

// What the ringing page says as it goes, by the Chumby's own note of how the ring ended.
enum RingEndWords {
    // `refined`: how long after its first words the page may still say it better; later the new ones couldn't be read.
    static let shown: TimeInterval = 1.6, asked: TimeInterval = 1.5, refined: TimeInterval = 0.6
    static let unknown = "The alarm is over"
    static func say(_ ends: [RingEnd], name: String?, stoppedHere: Date?, now: Date) -> String {
        if let t = stoppedHere, now.timeIntervalSince(t) < 15 { return "Stopped" }
        let mine = ends.filter { e in name.map { RingSend.plain($0) == RingSend.plain(e.name) } ?? true }.max { $0.t < $1.t }
        guard let e = mine, abs(now.timeIntervalSince1970 - e.t) < 60 else { return unknown }
        switch e.kind {
        case "stop": return "Stopped on the Chumby"
        case "played": return "It played to its end"
        default: return unknown
        }
    }
}

// The ringing card's facts. (Here since 12-25, for the notification extension, which has this file and ends the card too.)
struct ChumbyRingAttributes: Codable, Hashable {
    // Plain numbers (seconds since 1970) and words, as the Mac sends them; `problem` is only ever set here on the phone.
    struct ContentState: Codable, Hashable {
        var name: String
        var sound: String
        var at: Double
        var snoozed: Bool
        var until: Double?
        // How long this alarm's snooze is, in minutes, when the Mac knows: the card can say until when without asking.
        var snooze: Int?
        var problem: String?
        // "Stopping…" or "Snoozing…": a key was pressed and the Chumby hasn't answered yet.
        var working: String?
        // 12-16: the Mac's beat while it rings (push.js ringBeat), counted up every 3 s: the octopus swings across with a
        // rattle at each (RingOctopus). Nil in every real change, so a snooze or a press leaves him still.
        var beat: Int?
        // 12-23: the Chumby's backup birdsong is what's playing (its alarm never rang, or its ring was cut). The card
        // says so and offers Stop only. Sent by the Mac when it starts the card for the birdsong; absent otherwise.
        var birdsong: Bool?
        var rang: Date { Date(timeIntervalSince1970: at) }
        var again: Date? { until.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil } }
        // "Work", or the time it's for when it has no name of its own.
        var title: String { name.isEmpty ? "\(rang.formatted(date: .omitted, time: .shortened)) alarm" : name }
    }
    var id: String
}
#if os(iOS)
extension ChumbyRingAttributes: ActivityAttributes {}
#endif

// Day and Night from the phone: what the pill shows once a press wasn't taken. What the Chumby was in before it, never
// the opposite of what was asked (Dim or Dark pressed in night and refused said "Day", 12-25).
enum NightPress {
    static func afterFailure(wasNight: Bool) -> Int { wasNight ? 1 : 0 }
}

// What to expect of a Chumby that stopped answering, by how long it has been gone. Unplugging is asked for only after an
// hour: a restart or a lost Wi-Fi mends itself well before that.
enum DeadWords {
    static let restarting = "It should restart itself within a few minutes."
    static let returning = "It should come back by itself once the Wi-Fi is working."
    static let unplug = "If the Wi-Fi is working, try unplugging it for a moment."
    static func say(gone: TimeInterval?) -> String {
        guard let gone, gone >= 600 else { return restarting }
        return gone < 3600 ? returning : unplug
    }
}
