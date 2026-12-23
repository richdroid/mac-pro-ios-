import Foundation

// How one of the apps he added stands on this iPhone, and the one thing a tap can do about it. An update away from home
// (2026-12-21) came to nothing: the row had no button at all, though a signed copy was ready, because the Mac couldn't see
// the phone; and Apple's sign-in had ended with nothing saying so. One rule for every place that
// shows an app (its Updates row, On this iPhone, its own page), in plain values so it's tested without a phone
// (ci/install-stand).
struct InstallStand: Equatable {
    // What's going on with a copy on its way here, as the Mac sees iOS fetch it (OTAInstaller).
    enum Way: Equatable { case starting, downloading(Double?), sent, failed(String), quiet(String) }
    // The row's one control.
    enum Act: Equatable {
        case none
        case busy
        // From anywhere: iOS's own installer. `strong` is the thing to do now; otherwise it's there to do again.
        case install(String, strong: Bool)
        // At home, before there's a copy to fetch: the Mac puts it on over Wi-Fi.
        case wifi(String)
        case signIn
        case again
    }
    enum Tone { case plain, bad, orange }

    // What the row is worked out from.
    struct Facts {
        var state = "current", build = "", phoneBuild = "", hasLink = false, reachable = false, daysLeft: Int?
        // The Mac's word on getting it ready: "ready", "working", "signin", "waiting", "failed"; nil from an older Mac.
        var ready: String?, readySay = "", nextAt: Date?, left: [String] = []
        // What the Mac says went wrong with the last install, in words.
        var message = ""
        var sentAt: Date?, appleOut = false, wasOpened = false, way: Way?
        var now = Date()
    }

    var line: String, tone: Tone = .plain, act: Act = .none
    // A second line, only when there's something to know; `bad` when it went wrong.
    var note: String?, noteBad = false

    static let didNotWork = "The last install didn’t work."
    // Something newer than the phone has, or nothing on the phone yet.
    static func wants(_ f: Facts) -> Bool { ["waiting", "update", "missing", "unknown", "failed"].contains(f.state) }
    static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

    static func of(_ f: Facts) -> InstallStand {
        let newer = !f.phoneBuild.isEmpty && f.phoneBuild != f.build
        let here = "Build \(f.phoneBuild.isEmpty ? f.build : f.phoneBuild)"
        // Both numbers whenever they differ: which one the phone has was the question that night.
        let both = newer ? "Build \(f.phoneBuild) → \(f.build)" : "Build \(f.build)"
        let verb = f.phoneBuild.isEmpty ? "Install" : newer ? "Update" : "Install"
        // His press, for as long as it's under way: it answers before anything the Mac last said.
        switch f.way {
        case .starting?: return InstallStand(line: "Starting…", act: .busy)
        case .downloading(let p)?: return InstallStand(line: p.map { "Downloading \(Int(($0 * 100).rounded(.down)))%" } ?? "Downloading…", act: .busy)
        case .sent?: return InstallStand(line: "Build \(f.build) sent to this iPhone", act: f.hasLink ? .install("Install", strong: false) : .none)
        default: break
        }
        if f.state == "installing" { return InstallStand(line: "Installing build \(f.build)…", act: .busy) }

        var s = InstallStand(line: here)
        if wants(f) {
            s.line = f.state == "missing" ? "Not on this iPhone" : both
            if f.state == "missing" { s.tone = .orange }
            if !f.left.isEmpty { s.note = (f.appleOut ? "Left out until you sign in to Apple again: " : "Left out: ") + f.left.map { $0.lowercased() }.joined(separator: ", ") + "." }
            else if f.ready == "ready", !f.readySay.isEmpty { s.note = f.readySay }
            if f.hasLink {
                // Sent once from an older Mac, which can't say what became of it: still there to do again.
                s.act = .install(verb, strong: !(f.wasOpened && f.state == "waiting"))
                if f.wasOpened, f.state == "waiting" { s.line = "Build \(f.build) sent to this iPhone" }
            } else {
                switch f.ready {
                case "working"?, "ready"?: s.note = "Getting it ready…"; s.act = .busy
                case "signin"?: s.note = f.readySay; s.act = .signIn
                case "waiting"?: s.note = f.readySay + (f.nextAt.map { $0 > f.now ? " It tries again at \(time($0))." : " It’s trying again." } ?? ""); s.act = .again
                case "failed"?: s.note = f.readySay; s.noteBad = true; s.act = .again
                default:
                    if f.reachable { s.act = .wifi(verb) }
                    else {
                        if !["unknown", "missing"].contains(f.state) { s.line = "Build \(f.build) installs on home Wi\u{2011}Fi" }
                        // Away from home, with no copy to fetch and an older Mac that can't say how far it is: said on the
                        // row itself (build 344 said "Still being signed on the Mac" under the whole list).
                        s.note = "Not ready to install from away yet. The button shows here when it is."
                    }
                }
            }
            // The way in stays; what went wrong the last time is said under it.
            if f.state == "failed" || !f.message.isEmpty, s.act != .signIn { s.note = f.message.isEmpty ? didNotWork : f.message; s.noteBad = true }
        } else if let at = f.sentAt, f.now.timeIntervalSince(at) < 86400 {
            // Gone to the phone, and the phone not asked since (it's away): sent is all that's known, so it can be sent again.
            s.line = "Build \(f.build) sent to this iPhone"
            if f.hasLink { s.act = .install("Install", strong: false) }
        } else if let d = f.daysLeft, d <= 30, f.state == "current" {
            s.line = d > 0 ? "\(here) · \(d) day\(d == 1 ? "" : "s") left" : "\(here) · Expired"
            s.tone = d > 1 ? .plain : d == 1 ? .orange : .bad
            // Renewing is the Mac's own work at home; away from home it takes a tap, once it's near.
            if f.hasLink, d <= 7 { s.act = .install("Renew", strong: d <= 1) }
            else if d <= 1, f.reachable { s.act = .wifi("Renew") }
        }
        // Whatever else the Mac has to say of it (build 344 showed it on every row).
        if !wants(f), s.note == nil, !f.message.isEmpty { s.note = f.message }
        switch f.way {
        case .failed(let t)?: s.note = t; s.noteBad = true
        case .quiet(let t)?: s.note = t; s.noteBad = false
        default: break
        }
        return s
    }

    // What to make of the Mac's word on the fetch (`state`, how old it is, how far it got), asked every second after his
    // press: `began` seconds since the press, `back` seconds since iOS's own question left the screen. nil: go on as is.
    static func follow(state: String, ago: Double, got: Double, size: Double, began: Double, back: Double, asking: Bool, byLink: Bool) -> Way? {
        // Anything older than this press belongs to the one before.
        let mine = state != "none" && ago <= began + 3
        guard mine else {
            // iOS fetches what it needs before it asks him; nothing asked for in 15 s means it never reached the Mac.
            if asking || began < 15 { return nil }
            return .failed(byLink ? "Installing needs Tailscale. Turn it on, then try again." : "This iPhone couldn’t get it from the Mac. Check that Tailscale is on, then try again.")
        }
        switch state {
        case "taking": return .downloading(size > 0 ? min(got / size, 1) : nil)
        case "sent": return .sent
        case "stopped": return .failed("The download stopped part way. Try again.")
        // Asked, and answered with Cancel (or not at all): his choice, said quietly.
        default: return !asking && back > 20 && began > 20 ? .quiet("Not started.") : nil
        }
    }
}
