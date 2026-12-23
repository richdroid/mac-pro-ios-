import Foundation

// The nap row's switch. It was bound to a constant "on", so a flick snapped straight back and stayed on through the
// Chumby's whole save, about 10 s (Richard, 12-14: "pressed nap made alarm tried to switch off and switch was 'stuck'").
// Now it goes off at the flick and stays off while the Chumby works; then it shows what the Chumby holds: the nap gone
// (the row leaves) or still set (back on, with the note saying why). A flick while it works sends nothing more.
struct NapSwitch: Equatable {
    private(set) var cancelling = false
    func shown(napSet: Bool) -> Bool { napSet && !cancelling }
    // Whether this flick sends the cancel: only the first flick off.
    mutating func flick(_ on: Bool) -> Bool {
        guard !on, !cancelling else { return false }
        cancelling = true
        return true
    }
    mutating func answered() { cancelling = false }
}

// One change to the alarms, said in a way that can be applied to any copy of the list, fresh from the Chumby or not, and
// that does nothing the second time. That's what lets a save re-read the list and change only this.
enum AlarmChange {
    case toggle(Alarm, Bool)
    case replace(Alarm, Alarm)
    case add(Alarm)
    case delete(Alarm)
    case volume(Int)
    case fade(Int)
    case nap(at: Int)          // minutes since 1970
    // A nap with its own sound, length, snooze and ring time (the nap editor); still the one Nap alarm, so the Chumby's
    // helper rule (never counted by newest_wins, never pinned) and one-nap-at-a-time both hold.
    case setNap(Alarm)
    case cancelNap
    static func find(_ a: Alarm, in s: ChumbyState) -> Int? { s.alarms.firstIndex { $0.same(a) } ?? s.alarms.firstIndex { $0.key == a.key } }
    func apply(_ s: inout ChumbyState) {
        switch self {
        case .toggle(let a, let on):
            if let i = Self.find(a, in: s) { s.alarms[i].enabled = on ? "1" : "0" }
        case .replace(let old, let new):
            if s.alarms.contains(where: { $0.same(new) }) { return }
            if let i = Self.find(old, in: s) { s.alarms[i] = new } else { Self.add(new, to: &s) }
        case .add(let a):
            if !s.alarms.contains(where: { $0.same(a) }) { Self.add(a, to: &s) }
        case .delete(let a):
            if let i = Self.find(a, in: s) { s.alarms.remove(at: i) }
        case .volume(let v): s.volume = v
        case .fade(let f): s.fade = f
        case .nap(let at):
            // A new nap replaces one still to come. One that has already gone off is left to finish ringing.
            let now = Int(Date().timeIntervalSince1970 / 60)
            s.alarms.removeAll { $0.name == "Nap" && $0.when == "once" && (Int($0.time) ?? 0) > now && $0.time != String(at) }
            if !s.alarms.contains(where: { $0.name == "Nap" && $0.when == "once" && $0.time == String(at) }) { s.addNap(at: at) }
        case .setNap(let a):
            // The one nap: any other still to come goes, and this one takes its place (or the first free one).
            let now = Int(Date().timeIntervalSince1970 / 60)
            s.alarms.removeAll { $0.name == "Nap" && $0.when == "once" && (Int($0.time) ?? 0) > now && !$0.same(a) }
            if !s.alarms.contains(where: { $0.same(a) }) { Self.add(a, to: &s) }
        case .cancelNap:
            let now = Int(Date().timeIntervalSince1970 / 60)
            s.alarms.removeAll { $0.name == "Nap" && $0.when == "once" && (Int($0.time) ?? 0) > now }
        }
        s.reindex()
    }
    // Why this change can't be made to the list as read fresh, or nil. Switching on an alarm that's no longer there used
    // to change nothing and count as done; whatever relied on it being on (a "just this once" behind a skip) then left
    // the night silent. Switching off or deleting what's already gone is done already, and says nothing.
    func refusal(in s: ChumbyState) -> String? {
        if case .toggle(let a, true) = self, Self.find(a, in: s) == nil { return "That alarm is no longer on the Chumby. Nothing was changed." }
        return nil
    }
    private static func add(_ a: Alarm, to s: inout ChumbyState) {
        if let free = s.alarms.firstIndex(where: { $0.isPlaceholder }) { s.alarms[free] = a } else { s.alarms.append(a) }
    }
    // The alarms this change deletes, turns off or edits by the user's own hand, for AlarmWriter's safety net. Anything
    // else lost in the same save (the Chumby's newest_wins, say) is only allowed when the editor showed it first (`alsoOff`).
    func permit(in s: ChumbyState, alsoOff: Set<String> = []) -> SavePermit {
        var p = SavePermit(userOff: alsoOff)
        switch self {
        case .toggle(let a, let on): if !on { p.userOff.insert(a.key) }
        case .replace(let old, _), .delete(let old): p.userOff.insert(old.key)
        case .nap, .setNap, .cancelNap: p.userOff.formUnion(s.napPermit().userOff)
        case .add, .volume, .fade: break
        }
        return p
    }
    // What a failure says at the control, in the words of what was tried.
    var failHead: String {
        switch self {
        case .toggle(_, let on): return on ? "Couldn’t turn this on" : "Couldn’t turn this off"
        case .volume: return "Couldn’t change the volume"
        case .fade: return "Couldn’t change the fade"
        // A pick on Sounds changes only what an alarm plays: said as that, not as an alarm missing from the Chumby.
        case .replace(let old, let new):
            var x = old; x.type = new.type; x.arg = new.arg; x.param = new.param; x.param_description = new.param_description
            if x == new { return "Couldn’t change the sound" }
            var y = old; y.enabled = new.enabled
            if old.isOn != new.isOn && y == new { return new.isOn ? "Couldn’t turn this on" : "Couldn’t turn this off" }
            return "Couldn’t save this change"
        default: return "Not on the Chumby yet"
        }
    }
    // Why it failed, matched to what was tried: "full" only ever explains a change that adds an alarm, so a switch, a
    // delete or a volume the Chumby turned down for its count says it was turned down, not "delete one".
    func explain(_ e: Error) -> String {
        let why = AlarmWriter.explain(e)
        guard why == AlarmWriter.fullText else { return why }
        switch self {
        case .add, .replace, .nap, .setNap: return why
        default: return "The Chumby turned that down. Nothing was changed."
        }
    }
    // Where its mark shows: the alarm's row, or the control it came from.
    var mark: String {
        switch self {
        case .toggle(let a, _): return a.key
        case .replace(_, let a), .add(let a): return a.key
        case .delete(let a): return a.key
        case .volume: return "alarmVolume"
        case .fade: return "fade"
        case .nap, .setNap, .cancelNap: return "nap"
        }
    }
}
