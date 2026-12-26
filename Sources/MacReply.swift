import Foundation

// What the Mac meant when it answered with anything but the thing asked for, and how that is said (12-23). A refusal used
// to be read by its number alone: any 404 was "the Mac doesn't know how to do that yet", though it had said a file was
// gone or a speaker no longer paired, and any 403 was a stranger's, though it had said macOS won't let it, or its
// dashboard had only just restarted. Plain Foundation, so ci/link-tests.swift runs it.
enum MacReply {
    static func object(_ d: Data) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] }
    // The reason it gave, whichever name it goes by.
    static func words(_ d: Data) -> String? {
        let o = object(d)
        return [o?["error"], o?["say"]].compactMap { $0 as? String }.first { !$0.isEmpty }
    }
    // A Mac that doesn't have what was asked for at all: a 404 with nothing said, or with only that said.
    static func older(_ code: Int, _ d: Data) -> Bool {
        code == 404 && words(d).map { ["unknown action", "not here", "not found"].contains($0.lowercased()) } ?? true
    }
    // The folder or file itself went.
    static func gone(_ d: Data) -> Bool { object(d)?["gone"] as? Bool == true }
    // Turned away at the Tailscale door, before anything was looked at. The dashboard's own 403s come with their reason
    // ("Needs admin: run it on the Mac.") and are answers.
    static func atDoor(_ code: Int, _ d: Data) -> Bool { code == 403 && object(d) == nil }

    // A press that failed on the way, in words. `why` and `heard` are Reach's. "Can't reach the Mac" is Reach's to say,
    // once it has tried the Mac's door: one press that found no way through says only that.
    static func missed(_ c: URLError.Code, why: LinkState, heard: Bool) -> String {
        if offline(c) { return LinkState.offline.words }
        let unsent = Wire.neverSent(URLError(c))
        if heard { return unsent ? unsentWords : "The Mac didn’t answer in time. Try again in a moment." }
        switch why {
        case .restarting: return APIError.say(503)
        case .away, .stranger, .offline: return why.words
        case .busy: return "The Mac didn’t answer in time. Try again in a moment."
        case .live, .waiting, .slow: return unsent ? unsentWords : "The Mac didn’t answer. Try again in a moment."
        }
    }
    static let unsentWords = "That didn’t get through to the Mac. Try again in a moment."
    // The same, in a few words after what didn't happen ("Didn't quit: …").
    static func missedBriefly(_ c: URLError.Code, why: LinkState, heard: Bool) -> String {
        if offline(c) { return "this iPhone is offline" }
        let unsent = Wire.neverSent(URLError(c))
        if heard { return unsent ? "it didn’t get through to the Mac" : "the Mac didn’t answer in time" }
        switch why {
        case .restarting: return "the Mac dashboard is restarting"
        case .away: return "can’t reach the Mac"
        case .stranger: return "the Mac doesn’t recognise this iPhone"
        case .offline: return "this iPhone is offline"
        case .busy: return "the Mac is too busy to answer"
        case .live, .waiting, .slow: return unsent ? "it didn’t get through to the Mac" : "the Mac didn’t answer"
        }
    }
    private static func offline(_ c: URLError.Code) -> Bool { [.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff].contains(c) }
    // Sent, and no word back, so it may well have been done: never "not done", and never sent again by itself.
    static func unheard(_ e: Error) -> Bool {
        if let u = e as? URLError { return [.timedOut, .networkConnectionLost].contains(u.code) }
        if case APIError.status(let c) = e { return [502, 504].contains(c) }
        return false
    }
}

enum APIError: LocalizedError {
    // notOwner: the Tailscale door's 403. It has no sign-in (the access code is the public link's), and the bridge gave it
    // for a moment after a restart or a failed `tailscale status` (11-25), so it's a missed answer, never "Sign in".
    // gone: what was asked for was on the Mac and isn't any more, in the Mac's words.
    // status: the bridge answered with something other than 200, said by what that code means and what to do about it
    // (errsweep 11-28: a bare "unexpected reply" said neither).
    case signInNeeded, message(String), badResponse, notOwner, gone(String), status(Int)
    var errorDescription: String? {
        switch self {
        case .signInNeeded: return "Sign in to the Mac Pro."
        case .message(let m): return m
        case .badResponse: return "The Mac answered in a way this version can’t read. Update Mac Pro in TestFlight, or restart the Mac dashboard under Connections."
        case .notOwner: return Self.door(Reach.last.why)
        case .gone(let m): return m
        case .status(let code): return Self.say(code)
        }
    }
    static let unsure = "No answer from the Mac, so it may have been done. Look before doing it again."
    // A refusal as an error: the Mac's own reason when it gave one, else what the code means.
    static func reply(_ code: Int, _ d: Data) -> APIError {
        if code == 401 { return .signInNeeded }
        if MacReply.atDoor(code, d) { return .notOwner }
        guard !Wire.noDashboard(code, d), let why = MacReply.words(d) else { return .status(code) }
        if code == 404, MacReply.gone(d) { return .gone(plain(why)) }
        let o = MacReply.object(d)
        // The dashboard's own fault, in its own words ("spawn EAGAIN"), is no use to him.
        if o?["reason"] as? String == "bridge-error", !why.contains(" ") || why.range(of: "undefined|null|spawn|ENOENT|EAGAIN|JSON|token", options: .regularExpression) != nil { return .status(500) }
        return .message(plain(why))
    }
    // The Mac's words, with none of its plumbing: what it calls the bridge is the Mac dashboard here.
    static func plain(_ t: String) -> String {
        if t == "not a running app" { return "It isn’t open any more." }
        if t == "Only through Tailscale." { return "That only works through Tailscale." }
        if t == "unknown action" { return say(404) }
        if t == "bad origin" { return "The Mac turned that down. Try again in a moment." }
        return t.replacingOccurrences(of: "The Mac’s bridge", with: "The Mac dashboard").replacingOccurrences(of: "The bridge", with: "The Mac dashboard").replacingOccurrences(of: "the bridge", with: "the Mac dashboard")
            .replacingOccurrences(of: "Serve still isn’t pointing at the Mac dashboard", with: "The phone link still isn’t set up").replacingOccurrences(of: "Serve points at the Mac dashboard again", with: "The phone link is set up again")
    }
    // Turned away at the door. It is a stranger's only once Reach says so: the Mac's dashboard turns his own iPhone away
    // too, for up to a minute after it restarts, until Tailscale has told it who he is.
    static func door(_ why: LinkState) -> String {
        why == .stranger ? "The Mac didn’t recognise this iPhone’s Tailscale account." : "The Mac isn’t letting this iPhone in yet, as it does for a moment after its dashboard restarts. Try again in a minute."
    }
    static func say(_ code: Int) -> String {
        switch code {
        case 401: return "Sign in to the Mac Pro."
        case 403: return door(Reach.last.why)
        case 404: return "The Mac can’t do that yet. Restart the Mac dashboard under Connections to load its newest version."
        case 503: return "The Mac dashboard is restarting. Try again in a moment."
        case 502, 504: return "The Mac couldn’t get that answer in time. Try again in a moment."
        case 500...599: return "The Mac ran into a problem answering. Try again; if it keeps happening, restart the Mac dashboard under Connections."
        case 0: return "The Mac’s answer was cut off. Try again in a moment."
        default: return "The Mac turned that down. Try again in a moment."
        }
    }
}
