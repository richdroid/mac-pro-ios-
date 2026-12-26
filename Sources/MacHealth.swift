import SwiftUI

// Restart the Mac and get everything up (Richard, 2026-11-10: "build tools for restarting and getting everything up both
// from mac and mac pro app side"). Two pushed pages on the Control tab: "Everything on the Mac", each part by name with
// its state and a Fix only when something fixable is red; and "Restart the Mac", its checks first, refusing while any is
// red, then the same parts coming back one by one. Never one spinner that hides which part is stuck.

enum MacPage: String, Identifiable, Hashable { case health, restart, links, fans, updates, storage, startup, actions, upgrade, macos, notifications, files, desktop, documents; var id: String { rawValue } }

// One part, as the Mac's scripts report it: state ok, fixed or bad, and what it means.
struct MacPart: Decodable, Identifiable, Hashable {
    let part: String
    let state: String
    let say: String
    // Programs (12-09, later list 20): when this run of being stuck was first seen (seconds since 1970), and each program
    // by its process, so the page can say how long and quit that one. Nil from a Mac older than 12-09.
    var since: Double?
    var procs: [StuckProc]?
    var id: String { part }
    var bad: Bool { state == "bad" }
}
struct StuckProc: Decodable, Hashable, Identifiable {
    let pid: Int
    let start: String
    let name: String
    // The bridge's plain name ("Spotlight" for mds_stores), why it can't be quit from here, and whether it has ended since.
    var title: String?
    var locked: String?
    var gone: Bool?
    var id: Int { pid }
}
// Programs quit from Everything, kept past leaving the page: gone from the card until the Mac's next check agrees.
@MainActor final class StuckQuit: ObservableObject {
    static let shared = StuckQuit()
    @Published var gone: Set<String> = []
    static func key(_ pid: Int, _ start: String?) -> String { "\(pid)|\(start ?? "")" }
}
struct MacReport: Decodable, Equatable {
    let ok: Bool
    let at: Double
    let parts: [MacPart]
}

enum MacParts {
    // The health check's parts, in the order the Mac reports them, by the names he'd use.
    static let health = ["tailscale", "serve", "bridge", "sessions", "tv", "letterboxd", "chumby", "oclp", "stuck", "memory"]
    static let checks = ["oclp", "updates", "filevault", "autologin", "tailscale", "work", "keep"]
    // The ones the Mac can bring back itself (mac-bringup.sh); the rest need a hand, and say what to do.
    static let fixable: Set<String> = ["tailscale", "bridge", "sessions", "tv", "letterboxd"]
    static func name(_ p: String, check: Bool = false) -> String {
        if check {
            switch p {
            case "oclp": return "macOS patches"
            case "updates": return "Automatic macOS updates"
            case "filevault": return "FileVault"
            case "autologin": return "Signs in by itself"
            case "tailscale": return "Remote access at login"
            case "work": return "Work in progress"
            case "keep": return "Temporary files saved"
            default: break
            }
        }
        switch p {
        case "tailscale": return "Remote access"
        case "serve": return "Remote access"
        case "bridge": return "Mac dashboard"
        case "sessions": return "Claude sessions"
        case "tv": return "TV"
        case "letterboxd": return "Letterboxd sign-in"
        case "chumby": return "Chumby"
        case "oclp": return "macOS patches"
        case "stuck": return "Programs"
        case "memory": return "Memory"
        default: return p.prefix(1).uppercased() + p.dropFirst()
        }
    }
    // A check that passed, said as one line.
    static func passed(_ p: String) -> String? {
        switch p {
        case "oclp": return "macOS patches healthy"
        case "updates": return "No macOS update will install"
        case "filevault": return "No password at startup"
        case "autologin": return "Signs in by itself"
        case "tailscale": return "Remote access starts at login"
        case "work": return "Nothing long-running"
        case "keep": return "Temporary files kept"
        default: return nil
        }
    }
    static func symbol(_ p: String) -> String {
        switch p {
        case "tailscale": return "network"
        case "serve": return "link"
        case "bridge": return "point.3.connected.trianglepath.dotted"
        case "sessions": return "terminal"
        case "tv": return "tv"
        case "letterboxd": return "film"
        case "chumby": return "alarm"
        case "oclp": return "wrench.and.screwdriver"
        case "stuck": return "hourglass"
        case "memory": return "memorychip"
        case "updates": return "arrow.down.circle"
        case "filevault": return "lock"
        case "autologin": return "person.crop.circle"
        case "work": return "gearshape.2"
        case "keep": return "tray.full"
        default: return "circle"
        }
    }
    // The Mac's words for a part, in his: no capitals shouting, no paths or internal names, nothing the hint below repeats.
    static func say(_ p: MacPart, check: Bool = false) -> String {
        var t = p.say
        if hand(p.part, check: check) != nil, let open = t.range(of: " (") { t = String(t[..<open.lowerBound]) }
        if !check {
            switch (p.part, p.bad) {
            case ("serve", false): return "Lets this app reach the Mac"
            case ("serve", true): return "This app’s link isn’t set up"
            case ("stuck", true):
                // "2 programs stuck; a restart clears them": the hint under it says the second half.
                if let semi = t.range(of: "; ") { return String(t[..<semi.lowerBound]) }
            case ("oclp", _):
                if t.hasPrefix("HEALTHY: ") { t = "Healthy: " + t.dropFirst(9) }
            case ("tv", true): return tvSay(t)
            default: break
            }
        } else if p.part == "keep", !p.bad { return "Saved, so nothing is lost in the restart" }
        else if p.part == "oclp", t.hasPrefix("OCLP isn’t healthy: ") || t.hasPrefix("OCLP isn't healthy: ") { t = "Not healthy" }
        return t
    }
    // The TV's red line, in his words. The Mac (mac-bringup.sh) says "The TV isn't answering on its adb port (asleep, off,
    // or adb turned off at the TV)" or "TV link needs a reconnect from the Mac … (from a Claude session: adb connect …)":
    // plumbing words on Everything's lead card (gates 12-21, F-MP-13). Whatever else it sends loses its brackets and "adb".
    // Said as Chumby's card says it (gate A 12-21 round 2): the state short, in red, and what to do under it in plain
    // colour (tvHint), never a red sentence.
    static func tvSay(_ t: String) -> String {
        let l = t.lowercased()
        if l.contains("isn't answering") || l.contains("isn’t answering") || l.contains("not answering") { return "Not answering" }
        if l.contains("reconnect") { return "Link lost" }
        var s = t
        if let open = s.range(of: " (") { s = String(s[..<open.lowerBound]) }
        if let colon = s.range(of: ": ") { s = String(s[..<colon.lowerBound]) }
        s = s.replacingOccurrences(of: "adb ", with: "", options: .caseInsensitive).replacingOccurrences(of: " adb", with: "", options: .caseInsensitive)
        return s
    }
    // What to do about the TV, under its short state.
    static func tvHint(_ t: String) -> String? {
        let l = t.lowercased()
        if l.contains("isn't answering") || l.contains("isn’t answering") || l.contains("not answering") {
            return "If it’s on, turn debugging back on in its Developer options, then Reconnect the TV."
        }
        if l.contains("reconnect") { return "The TV is on, but the Mac lost its link to it." }
        return nil
    }
    // What his hands would do, for a red part the Mac can't fix by itself.
    static func hand(_ p: String, check: Bool = false) -> String? {
        if check {
            switch p {
            case "oclp": return "Re-apply the root patches in OpenCore Legacy Patcher, then check again."
            case "updates": return "On the Mac, turn off Install macOS updates in Software Update’s Automatic Updates."
            case "filevault": return "Turn FileVault off in Privacy & Security, or the Mac stops at a password after the restart."
            case "autologin": return "Turn on automatic login in Users & Groups."
            case "tailscale": return "In Tailscale’s settings on the Mac, turn on Launch at login."
            case "work": return "Wait for it to finish, then check again."
            default: return nil
            }
        }
        switch p {
        case "serve": return "Ask a Claude session on the Mac to turn this app’s link back on."
        case "chumby": return "Check the Chumby is on and on Wi-Fi."
        case "oclp": return "Re-apply the root patches in OpenCore Legacy Patcher."
        case "stuck": return "Restarting the Mac clears this."
        case "memory": return "Quit something large, or restart the Mac."
        default: return nil
        }
    }
}

extension API {
    private func macRequest(_ path: String, post: Bool = false, timeout: TimeInterval = 20) -> URLRequest {
        var r = URLRequest(url: URL(string: path, relativeTo: base)!)
        r.timeoutInterval = timeout
        r.cachePolicy = .reloadIgnoringLocalCacheData
        if post {
            r.httpMethod = "POST"
            r.setValue(MacFiles.origin(base), forHTTPHeaderField: "Origin")
            r.setValue("1", forHTTPHeaderField: "x-dash")
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return r
    }
    private func report(_ r: URLRequest, accept: Set<Int> = [200]) async throws -> (MacReport, Int) {
        let (d, resp) = try await session.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard accept.contains(code) else { throw APIError.reply(code, d) }
        return (try JSONDecoder().decode(MacReport.self, from: d), code)
    }
    func macHealth(fresh: Bool = false) async throws -> MacReport { try await report(macRequest("/api/mac/health" + (fresh ? "?fresh" : ""), timeout: 30)).0 }
    func macChecks() async throws -> MacReport { try await report(macRequest("/api/mac/prerestart", timeout: 60)).0 }
    // Up to about two minutes: each part the Mac can bring back, brought back.
    func macBringUp() async throws -> MacReport { try await report(macRequest("/api/mac/bringup", post: true, timeout: 180)).0 }
    // True when it's restarting; the checks, when it refused (something red).
    func macRestart() async throws -> (Bool, MacReport) {
        var r = macRequest("/api/mac/restart", post: true, timeout: 60)
        r.httpBody = Data(#"{"confirm":true}"#.utf8)
        let (rep, code) = try await report(r, accept: [200, 409])
        return (code == 200, rep)
    }
}

// A restart asked for from here, kept across leaving the page and the app being closed, so coming back finds the
// bring-up where it was.
@MainActor
final class RestartWatch: ObservableObject {
    static let shared = RestartWatch()
    @Published var askedAt: Date? { didSet { save() } }
    @Published var wentAway = false { didSet { save() } }
    @Published var backAt: Date?
    // The restart was sent but the Mac's answer never arrived (a timeout, the link dropping): it may be restarting.
    @Published var unconfirmed = false
    // An old restart is over, whatever happened.
    static let longest: TimeInterval = 30 * 60
    private init() {
        let d = UserDefaults.standard
        askedAt = d.object(forKey: "restartAskedAt") as? Date
        wentAway = d.bool(forKey: "restartWentAway")
        expire()
        // The build's shots start clean, apart from the one of a restart under way.
        if let pose = d.string(forKey: "pose"), !pose.isEmpty, pose != "healthback", pose != "healthstuck", pose != "didntconfirm" { askedAt = nil; wentAway = false }
    }
    // The build's poses set a restart up for one shot; it isn't kept for the next launch.
    private var posed: Bool { !(UserDefaults.standard.string(forKey: "pose") ?? "").isEmpty }
    private func save() {
        if posed { return }
        UserDefaults.standard.set(askedAt, forKey: "restartAskedAt")
        UserDefaults.standard.set(wentAway, forKey: "restartWentAway")
    }
    var active: Bool { askedAt != nil }
    func asked(confirmed: Bool = true) { askedAt = Date(); wentAway = false; backAt = nil; unconfirmed = !confirmed }
    func done() { askedAt = nil; wentAway = false; unconfirmed = false }
    // Checked at launch and every time the Mac fails to answer, so a page left open doesn't wait for ever either.
    func expire() { if let a = askedAt, Date().timeIntervalSince(a) > Self.longest { done() } }
    // Gone for over ten minutes (a minute's notice, then ten): it's not coming back by itself.
    func stuck(_ now: Date) -> Bool { wentAway && backAt == nil && askedAt.map { now.timeIntervalSince($0) > 660 } == true }
}

// The Mac's parts as he knows them, one line each on Everything. Its own ids (tailscale, serve, bridge…) stay in here:
// Remote access is Tailscale and the link that points this app at the Mac, together.
struct MacGroup: Identifiable, Hashable {
    let id: String
    let name: String
    let symbol: String
    let parts: [String]
    let about: String
    static let known: [MacGroup] = [
        MacGroup(id: "remote", name: "Remote access", symbol: "network", parts: ["tailscale", "serve"], about: "Lets this iPhone reach the Mac from anywhere."),
        MacGroup(id: "bridge", name: "Mac dashboard", symbol: "gauge.with.dots.needle.33percent", parts: ["bridge"], about: "What this app talks to on the Mac."),
        MacGroup(id: "sessions", name: "Claude sessions", symbol: "terminal", parts: ["sessions"], about: "The Claude sessions the Mac keeps running."),
        MacGroup(id: "tv", name: "TV", symbol: "tv", parts: ["tv"], about: "The Mac’s link to the Google TV, for the remote and sending things to it."),
        MacGroup(id: "chumby", name: "Chumby", symbol: "alarm", parts: ["chumby"], about: "The alarm clock by the bed."),
        MacGroup(id: "letterboxd", name: "Letterboxd sign-in", symbol: "film", parts: ["letterboxd"], about: "Signs Letterboxd on the TV in through the Mac."),
        MacGroup(id: "oclp", name: "macOS patches", symbol: "wrench.and.screwdriver", parts: ["oclp"], about: "The patches that let macOS Tahoe run on this Mac Pro."),
        MacGroup(id: "stuck", name: "Programs", symbol: "hourglass", parts: ["stuck"], about: "Programs on the Mac that have stopped answering."),
        MacGroup(id: "memory", name: "Memory", symbol: "memorychip", parts: ["memory"], about: "How hard the Mac’s memory is working."),
    ]
    // In the Mac's order; a part this app doesn't know yet gets a line of its own.
    static func groups(for ids: [String]) -> [MacGroup] {
        var out: [MacGroup] = []
        for id in ids {
            if let g = known.first(where: { $0.parts.contains(id) }) { if !out.contains(g) { out.append(g) } }
            else { out.append(MacGroup(id: id, name: MacParts.name(id), symbol: MacParts.symbol(id), parts: [id], about: "")) }
        }
        return out
    }
    // "1 program stuck: Safari; a restart clears it" → "Safari isn't responding". The Mac names them since 2026-11-13;
    // an older Mac only counts them.
    static func stuckLine(_ t: String) -> String {
        let head = t.components(separatedBy: ";").first ?? t
        if let c = head.range(of: ": ") {
            let names = head[c.upperBound...].components(separatedBy: ", ").filter { !$0.isEmpty }
            if names.count == 1 { return "\(names[0]) isn’t responding" }
            if let last = names.last, names.count > 1 { return names.dropLast().joined(separator: ", ") + " and \(last) aren’t responding" }
        }
        return head.replacingOccurrences(of: "stuck", with: "not responding")
    }
    // What the Fix button does for a part, said on the button.
    static func fixLabel(_ part: String) -> String {
        switch part {
        case "tailscale": return "Start remote access"
        case "bridge": return "Restart the Mac dashboard"
        case "sessions": return "Start the Claude sessions"
        case "tv": return "Reconnect the TV"
        case "letterboxd": return "Restart Letterboxd sign-in"
        default: return "Fix"
        }
    }
    // The Connections rows behind a part, whose facts fill its card open (designer gate, 2026-11-13: the card said only
    // what the part is, again, over half a pane of nothing).
    var links: [String] {
        switch id {
        case "remote": return ["tailscale", "serve", "funnel"]
        case "bridge": return ["bridge", "public", "novnc"]
        case "tv": return ["tv"]
        case "letterboxd": return ["letterboxd"]
        case "chumby": return ["chumby", "chumby-remote"]
        case "sessions": return ["sessions"]
        default: return []
        }
    }
    // How a part stands, in his words.
    static func human(_ g: MacGroup, _ p: MacPart) -> String {
        let t = p.say
        if p.bad {
            switch p.part {
            case "tailscale": return "Tailscale is off on the Mac"
            case "serve": return "The Mac’s link for this app is off"
            case "bridge": return "Not answering"
            case "stuck": return stuckLine(t)
            case "sessions":
                // The same words as when well: "3 of 6 running", not the Mac's "3 of 6 kept running · 2 others".
                let n = t.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
                if n.count >= 2 { return n[0] == n[1] ? "All \(n[1]) running" : "\(n[0]) of \(n[1]) running" }
                return MacParts.say(p)
            default: return MacParts.say(p)
            }
        }
        switch p.part {
        case "tailscale", "serve": return "Reachable from anywhere"
        case "bridge": return "Answering"
        case "letterboxd": return "Ready"
        case "sessions":
            // "6 of 6 kept running · 2 others"
            let n = t.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            if n.count >= 2 { return (n[0] == n[1] ? "All \(n[1]) running" : "\(n[0]) of \(n[1]) running") + (n.count > 2 && n[2] > 0 ? ", and \(n[2]) more" : "") }
            return MacParts.say(p)
        case "oclp":
            if let r = t.range(of: #"macOS [0-9.]+"#, options: .regularExpression) { return "Patched for " + t[r] }
            return "Healthy"
        default: return MacParts.say(p)
        }
    }
}

// A card at the head of a page: a sign, a line, what it means, and what to do, with its button.
struct HeroCard<Action: View>: View {
    let symbol: String?
    let color: Color
    let title: String
    let detail: String?
    var note: String? = nil
    // Only a short state word is coloured ("Not connected"); a sentence stays grey (designer gate, 2026-11-13).
    var tintDetail = false
    @ViewBuilder var action: () -> Action
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Group {
                if let symbol { Image(systemName: symbol).font(.system(size: 28)).foregroundStyle(color).symbolRenderingMode(.hierarchical) }
                else { ProgressView() }
            }
            .frame(width: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(tintDetail ? color : .secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true) }
                if let note { Text(note).font(.subheadline).fixedSize(horizontal: false, vertical: true) }
                action().padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardFill, in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

// A part's row: its sign, its name, what it means, and what to do when it needs his hands.
struct MacPartRow: View {
    let id: String
    let part: MacPart?
    var check = false
    // Shown in place of the state: "Checking…", "Fixing…", "Waiting for the Mac".
    var pending: String?
    // Red, but only because the Mac is still coming up after a restart: amber, with a spinner, not a failure yet.
    var starting = false
    // The first in its card: no separator above (OwnSeparator).
    var first = true
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: MacParts.symbol(id)).font(.body).foregroundStyle(.secondary).frame(width: 26).padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                // A passed check is one line that says what passed ("No password at boot"): its name over a second line
                // saying the same again was the wall of grey second lines (designer gate, 2026-11-13).
                if check, pending == nil, let p = part, p.state == "ok", let passed = MacParts.passed(id) {
                    Text(passed)
                } else {
                Text(MacParts.name(id, check: check))
                if let pending {
                    Text(pending).font(.footnote).foregroundStyle(.secondary)
                } else if let p = part, starting, p.bad {
                    Text("Still starting: " + MacParts.say(p, check: check)).font(.footnote).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let p = part {
                    Text(p.state == "fixed" ? "Fixed: " + MacParts.say(p, check: check) : MacParts.say(p, check: check)).font(.footnote).foregroundStyle(p.bad ? Color.red : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if p.bad, let h = MacParts.hand(id, check: check) ?? (id == "tv" && !check ? MacParts.tvHint(p.say) : nil) {
                        Text(h).font(.footnote).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                }
            }
            Spacer(minLength: 8)
            sign.frame(width: 24)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .modifier(OwnSeparator(first: first))
    }
    @ViewBuilder var sign: some View {
        if pending != nil, part == nil || pending == "Fixing…" { ProgressView().controlSize(.small) }
        else if pending == nil, starting, part?.bad == true { ProgressView().controlSize(.small).tint(.orange) }
        else if pending != nil { Image(systemName: "circle.dashed").foregroundStyle(.secondary) }
        else if let p = part {
            Image(systemName: p.bad ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.title3).foregroundStyle(p.bad ? Color.red : Color.green)
                .accessibilityLabel(p.bad ? "Needs a look" : p.state == "fixed" ? "Fixed" : "Running")
        } else { ProgressView().controlSize(.small) }
    }
}

// Everything on the Mac, each part by name, read every few seconds while the page is up. After a restart asked from here,
// the same page is "Getting everything up": the Mac going away and each part coming back.
struct MacHealthView: View {
    @Environment(\.statusBarTop) private var statusBarTop
    let model: AppModel
    @Environment(\.paneLayout) private var panes
    @ObservedObject private var watch = RestartWatch.shared
    @State private var report: MacReport?
    @State private var misses = MissClock()
    // Opens on the health the app last had (Status's chip and the Dashboard's tile already said it), not "Checking the
    // Mac…": the chip said "1 needs a look" and the page it opened said it was checking (designer gate, 2026-11-18).
    // Opened for a restart (Control's Restart the Mac…, a deep link): scrolled to the Restart section at its foot.
    var toRestart = false
    init(model: AppModel, toRestart: Bool = false) {
        self.model = model
        self.toRestart = toRestart
        _report = State(initialValue: Self.posed(model.pose)?.report ?? HealthSummary.shared.last)
        if let p = Self.asked, let g = MacGroup.known.first(where: { $0.id == p || $0.parts.contains(p) }) {
            _expanded = State(initialValue: [g.id]); _chosen = State(initialValue: g.id)
        }
    }
    // The part a link names (macproapp://health/tv): open as the page arrives; forgotten once it has.
    static var asked: String?
    // A link's actions run here, in the part's own detail (flatten 12-22: they were on Connections, a page swapped over
    // this one): what's under way, what each said, and the question a restart asks.
    @State private var linkBusy: Set<String> = []
    @State private var linkOutcomes: [String: MacActionResult] = [:]
    @State private var linkAsking: (link: MacLink, action: String)?
    @State private var restartJump = 0
    @State private var confirmCheck = false
    @State private var checkFail: String?
    @State private var checkRun = AppModel.UpdateCheck.idle
    @State private var away = false
    @State private var fixing: Date?
    @State private var fixNote: String?
    @State private var quitting: Int?
    @State private var quitNote: String?
    // Programs (12-09): quit and gone; asked to quit and still there (Force Quit is offered then); waited on.
    @ObservedObject private var stuckQuit = StuckQuit.shared
    @State private var quitRefused: Set<Int> = []
    // Waited on: a state of the page, so Wait moves the card in one animated change; kept in the defaults as well.
    @State private var stuckWaited: Double = UserDefaults.standard.double(forKey: "stuckWaited")
    @State private var now = Date()
    @State private var fixingWhat = ""
    // Folded and upright, the parts opened to say what they are; open flat, the one shown in the right pane.
    @State private var expanded: Set<String> = []
    @State private var chosen: String?
    @StateObject private var links = FeedReader<LinksFeed>("/api/mac/links", still: true)
    @State private var macAction: MacAction?
    // Open upright there's room under the parts: the chosen part is said whole there, as in the right pane open flat,
    // rather than an empty half page (Richard, 2026-11-12: open "feels barren").
    @State private var roomy = false
    // Short, so it fits folded at the tabs' size (Richard, 2026-11-13: the old name was a huge title).
    var title: String { "Everything" }
    var bad: [MacPart] { report?.parts.filter(\.bad) ?? [] }
    var canFix: [MacPart] { bad.filter { MacParts.fixable.contains($0.part) } }
    // While the Mac is down every part waits for it; nothing pretends to know.
    var down: Bool { away || (watch.active && watch.wentAway && watch.backAt == nil) }

    // A restart asked for that the Mac isn't back from yet.
    var awaited: Bool { watch.active && watch.backAt == nil }
    var ids: [String] {
        let known = report?.parts.map(\.part) ?? []
        return known.isEmpty ? MacParts.health : known
    }
    // The first three minutes after the Mac answers again: a part not up yet is still starting.
    var startingWindow: Bool { watch.backAt.map { now.timeIntervalSince($0) < 180 } ?? false }
    func pending(_ id: String) -> String? {
        if down { return "Waiting for the Mac" }
        if fixing != nil, bad.contains(where: { $0.part == id && MacParts.fixable.contains(id) }) { return "Fixing…" }
        if report == nil { return "Checking…" }
        return nil
    }

    // A restart under way, or the Mac away: said in the hero's place, with how long it has been.
    struct Line { let symbol: String; let color: Color; let title: String; let detail: String }
    var bannerLine: Line? {
        func clock(_ s: TimeInterval) -> String { let t = max(0, Int(s)); return String(format: "%d:%02d", t / 60, t % 60) }
        func minutes(_ s: TimeInterval) -> String { let m = max(1, Int((s / 60).rounded())); return m == 1 ? "1 minute" : "\(m) minutes" }
        if let a = watch.askedAt {
            let since = now.timeIntervalSince(a)
            if watch.stuck(now) {
                return Line(symbol: "exclamationmark.triangle.fill", color: .red, title: "The Mac hasn’t come back", detail: "Asked \(minutes(since)) ago. It may be stuck at startup and need someone at it.")
            }
            if !watch.wentAway {
                if watch.unconfirmed, since <= 240 { return Line(symbol: "questionmark.circle", color: .orange, title: "The Mac didn’t confirm", detail: "It may be restarting; watching for it. Asked \(clock(since)) ago.") }
                if since > 240 { return Line(symbol: "questionmark.circle", color: .orange, title: "The Mac hasn’t restarted", detail: "It was asked \(clock(since)) ago and is still answering. Check it with Screen.") }
                return Line(symbol: "arrow.clockwise.circle", color: .orange, title: "Restarting in about a minute", detail: since < 60 ? "Goes down in about \(clock(60 - since)). The app reconnects by itself." : "Going down any moment now. The app reconnects by itself.")
            }
            if let b = watch.backAt {
                if bad.isEmpty, report != nil { return Line(symbol: "checkmark.circle.fill", color: .green, title: "Everything is up", detail: "Back \(minutes(b.timeIntervalSince(a))) after the restart was asked.") }
                return Line(symbol: "arrow.triangle.2.circlepath", color: .orange, title: "The Mac is back", detail: "Back \(minutes(b.timeIntervalSince(a))) after the restart was asked.")
            }
            return Line(symbol: "power.circle", color: .secondary, title: "The Mac is restarting", detail: "Asked \(clock(since)) ago. It usually takes three to five minutes; each part below fills in as it comes back.")
        }
        // Why, as the app knows it (Reach): out of reach only when it is.
        if away {
            let why = Reach.shared.why
            let more = why == .away ? "It may be restarting, or Tailscale may be off on this iPhone." : why == .offline ? "It reconnects by itself." : why == .stranger ? why.words : "This page fills in by itself when it answers."
            return Line(symbol: why.symbol, color: why == .away || why == .offline ? .red : .orange, title: why.short, detail: more)
        }
        return nil
    }

    // MARK: The page (Richard, 2026-11-13, of the old wall of rows: "horrific"). All well: one calm line over a compact
    // list, one line a part in his words, a small dot each, tap for what it is. Something wrong: that part leads, named,
    // with the plain fix and its button. Fix and Restart are buttons, never rows.

    // The parts as he knows them: the Mac's own ids stay inside the app.
    var groups: [MacGroup] { MacGroup.groups(for: ids) }
    func parts(_ g: MacGroup) -> [MacPart] { g.parts.compactMap { id in report?.parts.first { $0.part == id } } }
    // A program quit from here is gone at once, without waiting for the Mac's next check (which holds a change two minutes).
    func isBad(_ g: MacGroup) -> Bool {
        if g.id == "stuck", let p = parts(g).first(where: \.bad), let ps = p.procs, !ps.isEmpty, ps.allSatisfy({ $0.gone == true || stuckQuit.gone.contains(StuckQuit.key($0.pid, $0.start)) }) { return false }
        return parts(g).contains(where: \.bad)
    }
    var badGroups: [MacGroup] { groups.filter(isBad) }
    func dot(_ g: MacGroup) -> Color {
        if down || report == nil { return Color(white: 0.4) }
        if isBad(g) { return startingWindow || stuckWaitedOn(g) ? .orange : .red }
        return .green
    }

    @ViewBuilder func hero(_ side: Side) -> some View {
        if let line = bannerLine {
            HeroCard(symbol: line.symbol, color: line.color, title: line.title, detail: line.detail) {
                if watch.stuck(now) { Button("Stop waiting") { withAnimation(Motion.quick) { watch.done() } }.buttonStyle(.bordered) }
            }
        } else if let a = macAction, a.by == "console", a.state == "running" {
            HeroCard(symbol: nil, color: .secondary, title: a.kind == "restart" ? "Checking before the restart…" : a.kind == "send" ? "Receiving a file…" : "Bringing everything up…", detail: "Started on the Mac’s Console") { MacActionProgress(action: a) }
        } else if let f = fixing {
            HeroCard(symbol: nil, color: .secondary, title: "Fixing \(fixingWhat)…", detail: "This can take up to two minutes · \(Int(now.timeIntervalSince(f))) s") {
                if let a = macAction, a.kind == "bringup", a.state == "running" { MacActionProgress(action: a) }
            }
        } else if report == nil {
            HeroCard(symbol: nil, color: .secondary, title: "Checking the Mac…", detail: nil) { EmptyView() }
        } else if badGroups.isEmpty {
            HeroCard(symbol: "checkmark.circle.fill", color: .green, title: "Everything’s running", detail: nil) { EmptyView() }
        } else {
            // Open flat the right pane says the part whole with its fix, so the hero beside it only names the others; the
            // one on the right isn't named twice (designer gate, 2026-11-19: the right pane repeated the hero; plan 5.7).
            VStack(spacing: 16) { ForEach(heroGroups(side)) { g in problem(g, actions: side != .left) } }
        }
    }
    // The parts the hero names: all that need a look, less the one the right pane already says whole open flat.
    func heroGroups(_ side: Side) -> [MacGroup] { side == .left ? badGroups.filter { $0.id != picked?.id } : badGroups }
    // Open flat with the only part that needs a look said on the right, the hero has nothing of its own to say.
    func heroEmpty(_ side: Side) -> Bool {
        bannerLine == nil && !(macAction.map { $0.by == "console" && $0.state == "running" } ?? false) && fixing == nil && report != nil
            && !badGroups.isEmpty && heroGroups(side).isEmpty
    }
    // A part that needs a look: its name, what's wrong, and the one thing to do, on its button.
    func needsRestart(_ g: MacGroup) -> Bool {
        let p = parts(g).first(where: \.bad)
        let fixable = parts(g).contains { $0.bad && MacParts.fixable.contains($0.part) }
        if p?.part == "stuck", !stuckChoices(g).isEmpty { return false }
        return !fixable && (["stuck", "memory"].contains(p?.part ?? "") || p.flatMap { MacParts.hand($0.part) } == nil)
    }
    // What's said under a part that needs a look, beyond its state: what he can do himself.
    func note(_ g: MacGroup) -> String? {
        let p = parts(g).first(where: \.bad)
        let fixPart = parts(g).first { $0.bad && MacParts.fixable.contains($0.part) }
        let hand = p.flatMap { MacParts.hand($0.part) }
        // The TV's hint, under its short red state, as Chumby's is (gate A 12-21 round 2), with its Reconnect button below.
        if !startingWindow, let p, p.part == "tv", let h = MacParts.tvHint(p.say) { return h }
        // The Restart button says what it does; a hand line that only says "restarting clears this" isn't said again.
        if p?.part == "stuck", !stuckChoices(g).isEmpty {
            // The same words waited on or not, so Wait changes no height (gate 2: the list jumped folded); the orange says it.
            let one = stuckChoices(g).count == 1, quittable = stuckChoices(g).filter(\.canQuit).map(\.name)
            let who = quittable.count == 1 ? quittable[0] : quittable.dropLast().joined(separator: ", ") + " or " + (quittable.last ?? "")
            return (one ? "It may answer again by itself; this clears when it does." : "They may answer again by themselves; this clears when they do.")
                + (quittable.isEmpty ? "" : " Quitting \(who) loses anything unsaved in it.")
        }
        return startingWindow || fixPart != nil ? nil : needsRestart(g) && p?.part == "stuck" ? nil : hand ?? "A restart may bring it back."
    }
    // A program that isn't responding, open on the Mac, that quitting would clear without a restart.
    func stuckApp(_ g: MacGroup) -> Status.App? {
        guard let p = parts(g).first(where: { $0.bad && $0.part == "stuck" }), let c = p.say.components(separatedBy: ";").first?.range(of: ": ") else { return nil }
        let names = String(p.say.components(separatedBy: ";").first![c.upperBound...]).components(separatedBy: ", ")
        return names.lazy.compactMap { n in model.status?.apps.first { $0.mem != nil && $0.name.caseInsensitiveCompare(n) == .orderedSame } }.first
    }
    // The part's one thing to do: its fix; for one program hung, quitting it first and Restart second (designer gate,
    // 2026-11-19: Restart the Mac was offered for a single hung app); else Restart.
    @ViewBuilder func actions(_ g: MacGroup) -> some View {
        let fixPart = parts(g).first { $0.bad && MacParts.fixable.contains($0.part) }
        if !startingWindow, !stuckChoices(g).isEmpty {
            stuckActions(g)
        } else if !startingWindow {
            if let fixPart {
                Button { Task { await fix() } } label: { Text(MacGroup.fixLabel(fixPart.part)) }
                    .buttonStyle(.borderedProminent).tint(macBlue)
            } else if needsRestart(g) {
                if let a = stuckApp(g) {
                    VStack(alignment: .leading, spacing: 8) {
                        Button { quitNote = nil; quitting = a.pid; Task { quitNote = await model.quitApp(a).words(a.name); quitting = nil } } label: {
                            HStack(spacing: 6) { Text("Quit \(a.name)"); if quitting == a.pid { ProgressView().controlSize(.small) } }
                        }
                        .buttonStyle(.borderedProminent).tint(macBlue).disabled(quitting != nil)
                        if let quitNote { Text(quitNote).font(.footnote).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                        restartAction
                    }
                } else { restartAction }
            }
        }
    }
    func problem(_ g: MacGroup, actions shown: Bool = true) -> some View {
        let p = parts(g).first(where: \.bad)
        let waited = stuckWaitedOn(g)
        return HeroCard(symbol: g.symbol, color: startingWindow || waited ? .orange : .red, title: g.name,
                        // Open flat the right card says what's wrong; the hero beside it only names the part (third gate).
                        detail: shown ? p.map { (startingWindow ? "Still starting: " : "") + (stuckLine(g, $0) ?? MacGroup.human(g, $0)) } : nil,
                        note: shown ? note(g) : nil, tintDetail: true) {
            if shown { actions(g) }
        }
    }
    // MARK: Programs not responding (later list 20, 12-05: "1 program not responding" and a red Restart "tells me literally
    // nothing"). The program by name and how long it has hung; waiting or quitting that program first; the one Restart
    // stays at the foot of the page. It clears when the program answers again or quits.
    struct StuckChoice: Identifiable, Hashable { let pid: Int; let start: String?; let name: String; var canQuit = true; var id: Int { pid } }
    // Each program still hung: by process from a Mac of 12-09 on; from an older Mac, the open app of that name, if any.
    func stuckChoices(_ g: MacGroup) -> [StuckChoice] {
        guard g.id == "stuck", let p = parts(g).first(where: { $0.bad && $0.part == "stuck" }) else { return [] }
        if let ps = p.procs, !ps.isEmpty {
            return ps.filter { $0.gone != true && !stuckQuit.gone.contains(StuckQuit.key($0.pid, $0.start)) }.map { x in
                StuckChoice(pid: x.pid, start: x.start, name: model.status?.apps.first { $0.pid == x.pid }?.name ?? x.title ?? x.name, canQuit: x.locked == nil)
            }
        }
        return stuckApp(g).map { [StuckChoice(pid: $0.pid, start: nil, name: $0.name)] } ?? []
    }
    func stuckWaitedOn(_ g: MacGroup) -> Bool {
        guard g.id == "stuck", let since = parts(g).first(where: \.bad)?.since else { return false }
        return stuckWaited == since
    }
    // "Safari hasn’t responded for 4 minutes"; nil for a Mac that doesn't say since when (the old line stands).
    func stuckLine(_ g: MacGroup, _ p: MacPart) -> String? {
        guard p.part == "stuck", let since = p.since, since > 0 else { return nil }
        let names = stuckChoices(g).map(\.name)
        guard !names.isEmpty else { return nil }
        let who = names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " and " + names.last!
        return "\(who) \(names.count == 1 ? "hasn’t" : "haven’t") responded for \(Self.howLong(now.timeIntervalSince1970 - since))"
    }
    static func howLong(_ s: Double) -> String {
        let m = max(1, Int(s / 60))
        if m < 60 { return m == 1 ? "a minute" : "\(m) minutes" }
        let h = m / 60, r = m % 60
        return (h == 1 ? "an hour" : "\(h) hours") + (r == 0 ? "" : r == 1 ? " and a minute" : " and \(r) minutes")
    }
    // Quit and Wait side by side where they fit (open), one over the other where they don't (folded, two programs).
    // All in a row where they fit; else each Quit on its own line with Wait beside the last; else one over another.
    @ViewBuilder func stuckActions(_ g: MacGroup) -> some View {
        let quits = stuckChoices(g).filter(\.canQuit)
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { ForEach(quits) { quitButton($0) }; waitButton(g) }
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(quits.dropLast()) { quitButton($0) }
                    HStack(spacing: 10) { if let last = quits.last { quitButton(last) }; waitButton(g) }
                }
                VStack(alignment: .leading, spacing: 8) { ForEach(quits) { quitButton($0) }; waitButton(g) }
            }
            if let quitNote { Text(quitNote).font(.footnote).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
        }
    }
    func quitButton(_ c: StuckChoice) -> some View {
        let force = quitRefused.contains(c.pid)
        return Button { Task { await quit(c, force: force) } } label: {
            HStack(spacing: 6) { Text(force ? "Force Quit \(c.name)" : "Quit \(c.name)").lineLimit(1); if quitting == c.pid { ProgressView().controlSize(.small) } }
        }
        .buttonStyle(.borderedProminent).tint(force ? .red : macBlue).disabled(quitting != nil)
        .findSpot("stuck-quit-\(c.pid)")
    }
    // Wait stays where it is once tapped and reads "Waiting" (the width of the longer word either way), so nothing moves.
    @ViewBuilder func waitButton(_ g: MacGroup) -> some View {
        if let since = parts(g).first(where: \.bad)?.since {
            let waited = stuckWaitedOn(g)
            Button {
                UserDefaults.standard.set(since, forKey: "stuckWaited")
                withAnimation(Motion.quick) { stuckWaited = since }
            } label: {
                ZStack { Text("Waiting").opacity(waited ? 1 : 0); Text("Wait").opacity(waited ? 0 : 1) }
            }
            .buttonStyle(.bordered).tint(waited ? .orange : nil).disabled(quitting != nil || waited)
            .findSpot("stuck-wait")
        }
    }
    func quit(_ c: StuckChoice, force: Bool) async {
        quitting = c.pid; quitNote = nil
        defer { quitting = nil }
        // A process by its start too, so a pid reused since is never touched; an older Mac's app by its pid alone.
        if let start = c.start {
            do {
                let gone = try await model.api.quitProcess(MacProcess(pid: c.pid, start: start, name: c.name, cpu: 0, mem: 0, locked: nil), force: force)
                if gone {
                    // Open flat the right pane stays on Programs, now well, rather than jumping to the first part.
                    withAnimation(Motion.quick) { _ = stuckQuit.gone.insert(StuckQuit.key(c.pid, c.start)); chosen = "stuck" }
                    HealthSummary.shared.quitsChanged()
                    // The Mac checks again at once after a quit (its last check is dropped), so Status's chip agrees.
                    if Self.posed(model.pose) == nil, let r = try? await model.api.macHealth(fresh: true) { report = r; HealthSummary.shared.set(r) }
                }
                else { quitRefused.insert(c.pid); quitNote = "\(c.name) didn’t quit. Force Quit ends it at once." }
            } catch { quitNote = "Didn’t quit: " + AppModel.say(error) }
        } else {
            // An older Mac's app by its pid alone, judged by the Mac's own list as everywhere else.
            if let a = model.status?.apps.first(where: { $0.pid == c.pid }) { quitNote = await model.quitApp(a).words(c.name) }
            else { quitNote = await model.run("app-quit", ["pid": c.pid]).map { "Didn’t quit: " + $0 } }
        }
        await model.refresh()
    }

    // The one way to a restart, in one look wherever it is: red, bordered.
    var restartAction: some View {
        // To the Restart section at the page's foot (flatten 12-22: it swapped this page for another).
        Button(role: .destructive) { restartJump += 1 } label: { Text("Restart the Mac…") }
            .buttonStyle(TintCapsule(tint: .red))
    }
    // One line a part: its sign, its name, a small dot. Tapped, what it is and how it stands (folded and upright under it;
    // open flat in the right pane).
    func row(_ g: MacGroup, first: Bool, flat: Bool) -> some View {
        let open = flat ? picked?.id == g.id : expanded.contains(g.id)
        return Button {
            // Open flat the part beside it is one List cell, swapped whole: under an animation it was laid out too tall (OpensInPlace).
            if flat { chosen = g.id; return }
            withAnimation(Motion.quick) {
                if expanded.contains(g.id) { expanded.remove(g.id) } else { expanded.insert(g.id) }
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 12) {
                    Image(systemName: g.symbol).font(.body).foregroundStyle(.secondary).frame(width: 26)
                    Text(g.name).foregroundStyle(.primary).lineLimit(1)
                    Spacer(minLength: 8)
                    Circle().fill(dot(g)).frame(width: 8, height: 8)
                    if !flat {
                        Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(open ? 180 : 0))
                    }
                }
                if open, !flat {
                    Text(stateLine(g)).font(.footnote).foregroundStyle(isBad(g) ? dot(g) : Color.secondary)
                        .padding(.leading, 38).fixedSize(horizontal: false, vertical: true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(down || report == nil ? "Waiting" : isBad(g) ? "Needs a look" : "Running")
        .accessibilityIdentifier("part.\(g.id)")
        .modifier(OwnSeparator(first: first, ends: 9))
    }
    func stateLine(_ g: MacGroup) -> String {
        if down { return "Waiting for the Mac" }
        if report == nil { return "Checking…" }
        let ps = parts(g)
        // Programs quit from here are well at once, whatever the Mac's last check said.
        if g.id == "stuck", !isBad(g) { return "Nothing stuck" }
        if let b = ps.first(where: \.bad) { return stuckLine(g, b) ?? MacGroup.human(g, b) }
        return ps.first.map { MacGroup.human(g, $0) } ?? "Running"
    }
    // Open flat: the part chosen on the left, said whole on the right.
    // Unchosen, the part that is down (it opens on the problem), else the first. Open flat the list is beside it, so the part
    // that needs a look is the one said whole (designer gate, 2026-11-14).
    var picked: MacGroup? { groups.first { $0.id == chosen } ?? groups.first { isBad($0) } ?? groups.first }
    @ViewBuilder var detailCard: some View {
        if let g = picked {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Image(systemName: g.symbol).font(.title3).foregroundStyle(.secondary).frame(width: 26)
                    Text(g.name).font(.title3.weight(.semibold))
                    Spacer(minLength: 8)
                    Circle().fill(dot(g)).frame(width: 10, height: 10)
                }
                // What stands behind it, from Connections: each link's state in plain words and how long it has run,
                // and the way there for its buttons and the rest.
                let ls = partLinks(g)
                // Said once: the links below carry the state when it is well; the line stays for a part with nothing
                // under it, a part that is down and a Mac that is away (designer gate, 2026-11-14: state doubled).
                if ls.isEmpty || isBad(g) || down {
                    Text(stateLine(g)).foregroundStyle(isBad(g) && !down ? dot(g) : Color.primary).fixedSize(horizontal: false, vertical: true)
                }
                // Open flat, the part that needs a look is said whole here with its fix; the hero beside it only names it.
                if panes, isBad(g), !down, report != nil {
                    if let n = note(g) { Text(n).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                    actions(g).padding(.top, 4)
                }
                // Its links with their own Restart, Reconnect and Fix, and for macOS its facts and Check for updates:
                // here, not on another page (flatten 12-22).
                partExtras(g).padding(.top, 6)
            }
            .padding(.vertical, 6)
        }
    }

    // What a part holds beyond its line: its links' rows (state, Restart / Reconnect / Fix) and, for macOS, the version,
    // the patches and Check for updates. In the part's detail folded and upright, and in the card beside it open flat.
    // A part that is down and its link that reads "up" say opposite things, and the link's row with its state taken off said
    // nothing at all (a bare "TV", gate B r4 #4): it isn't listed. The part's own line and its Fix are above.
    func partLinks(_ g: MacGroup) -> [MacLink] {
        let bad = isBad(g) ? Set(parts(g).filter(\.bad).map(\.part)) : []
        return (links.value?.links ?? []).filter { g.links.contains($0.id) && !($0.up && bad.contains($0.id)) }
    }
    func hasExtras(_ g: MacGroup) -> Bool { !partLinks(g).isEmpty || g.id == "oclp" }
    @ViewBuilder func partExtras(_ g: MacGroup) -> some View {
        let ls = partLinks(g)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(ls) { l in
                LinkRow(link: l, busy: linkBusy.contains(l.id), outcome: linkOutcomes[l.id], first: l.id == ls.first?.id, act: { a in
                    if a == "bringup" { runLink(l, a) } else { linkAsking = (l, a) }
                }, asked: linkAsking?.link.id == l.id ? linkAsking?.action : nil,
                   confirm: { a in linkAsking = nil; runLink(l, a) },
                   dismiss: { linkAsking = nil },
                   question: { LinksView.question(l, $0) })
            }
            if g.id == "oclp", let st = model.status {
                LabeledContent("Running", value: "\(st.macos) (\(st.build))").padding(.vertical, 6)
                Divider()
                LabeledContent("Patcher", value: st.upgrade.state["oclp_tag"] ?? st.oclp.version).padding(.vertical, 6)
                if st.upgrade.installed {
                    Divider()
                    Button { confirmCheck = true } label: { HStack { Text(checkRun.words).foregroundStyle(checkRun == .idle ? AnyShapeStyle(macBlue) : AnyShapeStyle(Color(white: 0.78))).fixedSize(horizontal: false, vertical: true); if checkRun.waiting { Spacer(minLength: 8); ProgressView().controlSize(.small) } }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .confirmationDialog("Check for updates now?", isPresented: $confirmCheck, titleVisibility: .visible) {
                            Button("Check now") { checkFail = nil; Task { checkFail = await model.runUpdateCheck { s in withAnimation(Motion.quick) { checkRun = s } } } }
                        } message: { Text("This may restart the Mac.") }
                        .allowsHitTesting(checkRun == .idle)
                        .accessibilityIdentifier("health.macos.check")
                    if let checkFail { FailText(checkFail) }
                }
            }
        }
        .font(.subheadline)
    }
    func runLink(_ l: MacLink, _ a: String) {
        guard !linkBusy.contains(l.id) else { return }
        linkBusy.insert(l.id); linkOutcomes[l.id] = nil
        Task {
            let r: MacActionResult
            do { r = try await model.api.macDo("/api/mac/links/action", ["id": l.id, "action": a, "confirm": true], timeout: a == "bringup" ? 180 : 60) }
            catch { r = MacActionResult(ok: false, error: MacFiles.unreachable(error) ? "The Mac didn’t answer, so it’s not known whether that happened. This page checks again by itself." : AppModel.say(error)) }
            // Done when the Mac says it is: a restarted link is watched until it is up with a new start, for up to 40 s, its
            // key waiting meanwhile. (It was read once, at once, so "Starting" stood until the next 20 s look.)
            var said = r
            let asked = Date()
            var up = false
            if r.done {
                while !up, Date().timeIntervalSince(asked) < 40, !Task.isCancelled {
                    await links.read(model.api, query: "?fresh")
                    if let now = links.value?.links.first(where: { $0.id == l.id }), now.up,
                       a != "restart" || now.uptime.map({ $0 < Date().timeIntervalSince(asked) + 10 }) ?? true { up = true; break }
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
                if !up { said = MacActionResult(ok: false, error: "\(l.name) hasn’t come back yet. This page checks again by itself.") }
            } else { await links.read(model.api, query: "?fresh") }
            linkBusy.remove(l.id)
            linkOutcomes[l.id] = said
            await read()
        }
    }

    func list(_ side: Side) -> some View {
        let flat = side != .all || roomy
        return ScrollViewReader { proxy in
            List {
                // 4 pt lower than the list puts it: it sat 4 pt above every other pushed page's title (CI eb0450b: 51 against 55).
                Section { PaneHeading(title: title, shown: side != .right, roomAbove: false).padding(.top, 4) }
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)).listRowSeparator(.hidden)
                    // The page's usual room under its name (the list's 16 pt put the hero 20 pt under it against 43 elsewhere).
                    .listSectionSpacing(.custom(33))
                if side != .right {
                    // Sent here from Control's "Restart the Mac…": the Restart section leads, so the page arrives on it with
                    // nothing scrolling after (gate 12-22: a 0.5 s timer then a scroll was motion after arrival).
                    if side == .all, toRestart, !watch.active { RestartSection(model: model) }
                    if !heroEmpty(side) {
                        Section { hero(side) }
                            .listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
                    }
                    if let fixNote { Section { FailText(fixNote) } }
                    Section {
                        let gs = groups
                        ForEach(gs) { g in
                            row(g, first: g.id == gs.first?.id, flat: flat).place(g.id).ownSeparatorRow()
                                // Open flat, the part shown on the right is lit on the left.
                                .listRowBackground(flat && picked?.id == g.id ? Color(white: 0.2) : nil)
                            // Folded and upright, an open part's links and actions under its line, in its own row.
                            if !flat, expanded.contains(g.id), hasExtras(g) {
                                partExtras(g).padding(.leading, 38).padding(.bottom, 8).frame(maxHeight: .infinity, alignment: .top).ownSeparatorRow()
                            }
                        }
                    }
                    if side == .all, roomy { Section { detailCard } }
                    // Check & restart alone on its line: the Restart section under it is the one door to a restart (gate
                    // 12-22: a capsule beside it that scrolled to the section, often already on screen, made a second).
                    if side == .all, !awaited, !down { cycleButton() }
                    // Restart the Mac at the foot (flatten 12-22: it was a page of its own swapped over this one).
                    if side == .all, !watch.active, !toRestart { RestartSection(model: model) }
                }
                if side == .right {
                    if toRestart, !watch.active { RestartSection(model: model) }
                    // No heading over it, so its card starts level with the hero beside it.
                    Section { detailCard }
                    if !awaited, !down { cycleButton() }
                    if !watch.active, !toRestart { RestartSection(model: model) }
                }
            }
            .onChange(of: restartJump) { _, _ in withAnimation(Motion.quick) { proxy.scrollTo("restart", anchor: .top) } }
            .environment(\.defaultMinListRowHeight, 40)
            .onGeometryChange(for: Bool.self) { $0.size.height > 820 } action: { if side == .all { roomy = $0 } }
            .listSectionSpacing(16)
            .contentMargins(.top, 4 + PaneHeading.roomAbove(statusBarTop), for: .scrollContent)
            .scrollsUnder(side == .right ? 1 : 0)
            .keepsPlace("machealth", proxy)
            // The build's shot of the Memory row, the last part, wherever the posture puts it.
            .task { if model.pose == "healthmemory" { try? await Task.sleep(nanoseconds: 1_500_000_000); expanded.insert("memory"); chosen = "memory"; proxy.scrollTo("memory", anchor: .center) } }
        }
    }
    // Check & restart (MacCycle.swift, 12-15): the one button that runs every check and restarts what's down; the Mac
    // shows the steps on its own screen, this says how it went.
    func cycleButton() -> some View {
        // 12 pt down inside the row: the cell clips its content to its own rounded shape, so a capsule at its top-left
        // corner lost its left end to that 26 pt corner (CI e1f7a76 cycle-ok-portrait, the edge traced the corner's arc).
        Section { MacCycleButton(model: model, extra: nil) }
            .listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: 0, trailing: 0))
            .listRowSeparator(.hidden)
    }
    var body: some View {
        Group {
            if panes { FoldSplit { list(.left) } right: { list(.right) } } else { list(.all) }
        }
        .holdsWhileMoving("machealth")
        .modifier(TabBarFade())
        .background(groupedBackground.ignoresSafeArea())
        .topEdge()
        .pushedTitle(title)
        .animation(Motion.quick, value: report)
        .animation(Motion.quick, value: down)
        .onAppear { Self.asked = nil }
        .taskInFront { await poll() }
        .taskInFront { await links.loop(model, every: 20) }
        .taskInFront { while !Task.isCancelled { try? await Task.sleep(nanoseconds: 1_000_000_000); now = Date() } }
    }

    // Every 3 s while the page is up (it stops when the page goes), fresher than the Mac's 5 s cache after a restart.
    func poll() async {
        if let posed = Self.posed(model.pose) {
            report = posed.report
            HealthSummary.shared.set(posed.report)
            if posed.fixing { fixing = Date().addingTimeInterval(-23); fixingWhat = "TV" }
            // "healthstuck": gone twelve minutes and not back.
            // "didntconfirm": the restart was sent and its answer never came.
            if model.pose == "didntconfirm" { watch.asked(confirmed: false); watch.askedAt = Date().addingTimeInterval(-40) }
            if model.pose == "healthstuck" { watch.asked(); watch.askedAt = Date().addingTimeInterval(-720); watch.wentAway = true }
            if model.pose == "healthback" { watch.asked(); watch.askedAt = Date().addingTimeInterval(-200); watch.wentAway = true; watch.backAt = Date().addingTimeInterval(-20) }
            return
        }
        while !Task.isCancelled {
            // Not under the Mac's screen, which has the link to itself while it's open.
            if !model.screenOpen {
                if fixing == nil { await read() }
                // What the Mac's Console set going (Bring Everything Up, a restart, a file) shows here as it runs, and a
                // fix asked here shows each part as it comes back.
                let a = await model.api.macActionNow()
                if a != macAction { withAnimation(Motion.quick) { macAction = a } }
                MacMirror.follow(a)
            }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }
    }
    func read() async {
        do {
            let r = try await model.api.macHealth(fresh: watch.active)
            misses.hit(); away = false
            // The whole page animates on a new report (below, .animation(value: report)): never while it slides on or off.
            if report != nil { await NavTransit.shared.atRest() }
            report = r
            HealthSummary.shared.set(r)
            if watch.active, let a = watch.askedAt {
                // Whether it restarted is the Mac's own uptime, asked now, never a guess from one missed answer: one
                // timeout on cellular read as a restart done ("Everything is up"), or hid a real one (audit, 2026-11-10).
                let up = (try? await model.api.live())?.uptime
                let since = Date().timeIntervalSince(a)
                if let up, up + 30 < since {
                    // Up for less time than since the restart was asked: it restarted, even if this page never saw it go.
                    if !watch.wentAway { watch.wentAway = true }
                    if watch.backAt == nil { watch.backAt = Date().addingTimeInterval(-up) }
                } else if let up, up >= since, watch.wentAway, watch.backAt == nil {
                    // It answers and has been up since before it was asked: that miss wasn't the restart. Still waiting for it.
                    watch.wentAway = false
                }
                // All up after coming back: the restart is over; the page keeps saying so until he leaves.
                if watch.backAt != nil, r.parts.allSatisfy({ !$0.bad }) { let b = watch.backAt; watch.done(); watch.backAt = b }
                // Asked long ago and never went down: over too, said once.
                else if !watch.wentAway, let a = watch.askedAt, Date().timeIntervalSince(a) > 600 { watch.done() }
            }
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
        } catch {
            // A restart was asked for: the first miss after it is the Mac going down. Otherwise only 8 s of misses count.
            if watch.active, let a = watch.askedAt, Date().timeIntervalSince(a) > 20 { watch.wentAway = true; watch.backAt = nil }
            watch.expire()
            if misses.miss() { away = true }
        }
    }
    func fix() async {
        fixNote = nil
        let names = badGroups.filter { g in parts(g).contains { $0.bad && MacParts.fixable.contains($0.part) } }.map(\.name)
        fixingWhat = names.count == 1 ? names[0] : names.isEmpty ? "what’s down" : names.dropLast().joined(separator: ", ") + " and " + names.last!
        withAnimation(Motion.quick) { fixing = Date() }
        do { report = try await model.api.macBringUp() }
        catch { fixNote = MacFiles.unreachable(error) ? "The Mac stopped answering while fixing. It may still be working; this page checks again by itself." : AppModel.say(error) }
        withAnimation(Motion.quick) { fixing = nil }
    }

    // The build's shots: every part up, two red (one the Mac can fix, one that needs him), a fix under way, and the Mac
    // back from a restart with two parts still starting. Only with a pose; never on the phone.
    static let posedSince = Date().timeIntervalSince1970 - 7 * 60 - 20
    static func posed(_ pose: String) -> (report: MacReport, fixing: Bool)? {
        let says = ["tailscale": "Running", "serve": "https → bridge", "bridge": "Answering", "sessions": "6 of 6 kept running · 2 others", "tv": "Connected",
                    "letterboxd": "Sign-in relay running", "chumby": "Answering", "oclp": "HEALTHY: macOS 26.7.2, OCLP 3.0.0", "stuck": "Nothing stuck", "memory": "Normal pressure · 6.4 GB swap in use"]
        func r(_ bad: [String: String], fixed: [String: String] = [:]) -> MacReport {
            MacReport(ok: bad.isEmpty, at: Date().timeIntervalSince1970 * 1000, parts: MacParts.health.map {
                MacPart(part: $0, state: bad[$0] != nil ? "bad" : fixed[$0] != nil ? "fixed" : "ok", say: bad[$0] ?? fixed[$0] ?? says[$0]!)
            })
        }
        let two = ["tv": "Not connected", "chumby": "Not answering (asleep, off Wi-Fi, or chumby-remote down)"]
        switch pose {
        case "health", "healthmemory": return (r([:]), false)
        case "healthbad": return (r(two), false)
        // One part that needs his hands, as in Richard's screenshot of 2026-11-12: named in the card, first in the list.
        // Google Chrome: a program open in the build's Mac, so the page can offer to quit it.
        case "healthone", "chipbad": return (r(["stuck": "1 program stuck: Google Chrome; a restart clears it"]), false)
        // Programs as a Mac of 12-09 says them: by process, hung for seven minutes (later list 20). "healthprograms2": an
        // app and a program in the background together.
        case "healthprograms", "healthprograms2", "healthprogramsforce":
            // Fixed for the launch, as the Mac's own since is fixed for a run of being stuck: a page opened again must find
            // the same run (and his Wait on it).
            let since = Self.posedSince
            var procs = [pose == "healthprogramsforce" ? StuckProc(pid: 13, start: "Wed Dec  9 10:00:00 2026", name: "Finder") : StuckProc(pid: 12, start: "Wed Dec  9 10:00:00 2026", name: "Google Chrome")]
            if pose == "healthprograms2" { procs.append(StuckProc(pid: 412, start: "Wed Dec  9 09:12:00 2026", name: "mds_stores", title: "Spotlight", locked: "System process")) }
            let rep = r(["stuck": pose == "healthprograms2" ? "2 programs stuck: Google Chrome, mds_stores; a restart clears them" : "1 program stuck: \(procs[0].name); a restart clears it"])
            return (MacReport(ok: false, at: rep.at, parts: rep.parts.map { $0.part == "stuck" ? MacPart(part: "stuck", state: "bad", say: $0.say, since: since, procs: procs) : $0 }), false)
        case "healthfixing": return (r(two), true)
        case "healthstuck", "didntconfirm": return (r([:]), false)
        case "healthback": return (r(["sessions": "3 of 6 kept running · 2 others"], fixed: ["letterboxd": "Sign-in relay started"]), false)
        default: return nil
        }
    }
}

// Restart the Mac, the foot of Everything (flatten 12-22: a page of its own before). What it checked first, red checks
// named and all of them a tap away; refused while any is red, saying what to fix; one plain question. Once asked,
// Everything above becomes "Getting everything up" (RestartWatch) and this goes.
struct RestartSection: View {
    let model: AppModel
    @ObservedObject private var watch = RestartWatch.shared
    // The last checks, kept for two minutes, so opening Everything again shows them at once and doesn't run all seven on
    // the Mac each time (gate B 12-22). Check again, and a restart, always read anew.
    @MainActor static var kept: (report: MacReport, at: Date)?
    @State private var checks: MacReport? = RestartSection.kept.flatMap { Date().timeIntervalSince($0.at) < 120 ? $0.report : nil }
    @State private var checking = false
    @State private var asking = false
    @State private var sending = false
    @State private var failure: String?
    @State private var refused: String?
    // "Quit X first" from the question: said here while it's asked, then whether it went (audit 12-22: it was silent).
    @State private var quitting: String?
    @State private var quitSaid: (text: String, ok: Bool)?
    func quitFirst(_ a: Status.App) async {
        guard quitting == nil else { return }
        withAnimation(Motion.quick) { quitting = a.name; quitSaid = nil }
        let e = await model.quitApp(a).words(a.name)
        withAnimation(Motion.quick) { quitting = nil; quitSaid = e.map { ($0, false) } ?? ("\(a.name) has quit", true) }
    }
    @State private var allShown = false

    @ObservedObject private var health = HealthSummary.shared
    // The programs the Mac says aren't responding that are open apps it can close.
    var stuckApps: [Status.App] { health.stuck.compactMap { n in model.status?.apps.first { $0.name.caseInsensitiveCompare(n) == .orderedSame } } }
    var red: [MacPart] { checks?.parts.filter { $0.bad && $0.part != "restart" } ?? [] }
    var ready: Bool { checks != nil && red.isEmpty && !checking }
    var pending: String? { checking || (checks == nil && failure == nil) ? "Checking…" : checks == nil ? "Not checked yet" : nil }
    var summary: String {
        if let pending { return pending }
        return red.isEmpty ? "All \(MacParts.checks.count) checks are green" : red.count == 1 ? "1 check is red" : "\(red.count) checks are red"
    }

    var body: some View {
        Section {
            // Its checks in a line, the red ones named under it, and every check a tap away.
            // The rows are simply there: faded in, seven of them were drawn over each other and the row below for a moment.
            Button { allShown.toggle() } label: {
                HStack(spacing: 12) {
                    Image(systemName: red.isEmpty ? (checks == nil ? "clock" : "checkmark.circle.fill") : "exclamationmark.triangle.fill")
                        .foregroundStyle(red.isEmpty ? (checks == nil ? Color.secondary : Color.green) : Color.red).frame(width: 26)
                    Text(summary).foregroundStyle(Color.primary)
                    Spacer(minLength: 8)
                    if checking { ProgressView().controlSize(.small) }
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).animation(Motion.quick) { $0.rotationEffect(.degrees(allShown ? 180 : 0)) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .id("restart")
            .accessibilityIdentifier("restart.checks")
            .task { if !watch.active, checks == nil { await check() } }
            let shown = allShown ? MacParts.checks : red.map(\.part)
            ForEach(shown, id: \.self) { id in
                MacPartRow(id: id, part: checks?.parts.first { $0.part == id }, check: true, pending: pending, first: false).place(id).ownSeparatorRow()
            }
            if !red.isEmpty || (checks == nil && failure != nil && !checking) || allShown {
                Button { Task { await check() } } label: { Label("Check again", systemImage: "arrow.clockwise") }.disabled(checking)
            }
            Button(role: .destructive) { asking = true } label: {
                // Control's own glyph and red (gate 12-22: "restart" drew as a hollow blue ◁ beside red text).
                HStack(spacing: 12) {
                    Image(systemName: "arrow.clockwise").frame(width: 26)
                    Text("Restart the Mac")
                    Spacer(); if sending { ProgressView() }
                }
                // Red only while it can be pressed; grey while it is refused or being checked (gate B 12-23 N2).
                .foregroundStyle(!ready || sending || quitting != nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.red))
            }
            .disabled(!ready || sending || quitting != nil)
            .accessibilityIdentifier("restart.go")
            // The program that isn't responding is offered a clean close first, so nothing in it is lost.
            .confirmationDialog("Restart the Mac?", isPresented: $asking, titleVisibility: .visible) {
                ForEach(stuckApps) { a in
                    Button("Quit \(a.name) first") { Task { await quitFirst(a) } }
                }
                Button("Restart", role: .destructive) { Task { await restart() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(stuckApps.isEmpty ? "The Mac restarts in a minute. The app reconnects by itself." : "\(stuckApps.map(\.name).joined(separator: " and ")) isn’t responding; anything unsaved in it is lost in a restart. The Mac restarts in a minute.")
            }
            if let quitting { HStack(spacing: 12) { ProgressView().frame(width: 26); Text("Quitting \(quitting)…").foregroundStyle(.secondary) } }
            else if let q = quitSaid { if q.ok { Text(q.text).font(.footnote).foregroundStyle(.secondary) } else { FailText(q.text) } }
            if let refused { FailText(refused) }
            if let failure { FailText(failure) }
        } header: { Text("Restart the Mac") } footer: {
            if checks == nil || checking { Text("Restart waits for the checks. It has to come back by itself, with no one at the Mac.") }
            else if !red.isEmpty { Text(red.count == 1 ? "Restart waits until \(MacParts.name(red[0].part, check: true)) is green." : "Restart waits until the \(red.count) red checks are green.") }
            else { Text("It comes back by itself, with no one at the Mac. Open apps on the Mac close without saving.") }
        }
    }

    func check() async {
        if let posed = Self.posed(model.pose) { checks = posed; return }
        checking = true; failure = nil; refused = nil
        defer { checking = false }
        // A miss is asked again for a few seconds before it's said (no false "Can't reach").
        let started = Date()
        while !Task.isCancelled {
            do { let r = try await model.api.macChecks(); checks = r; Self.kept = (r, Date()); return }
            catch {
                if MacFiles.unreachable(error), Date().timeIntervalSince(started) < 10 { try? await Task.sleep(nanoseconds: 2_000_000_000); continue }
                failure = AppModel.say(error)
                return
            }
        }
    }
    func restart() async {
        sending = true; failure = nil; refused = nil
        defer { sending = false }
        do {
            let (going, rep) = try await model.api.macRestart()
            if going {
                withAnimation(Motion.quick) { watch.asked() }
            } else {
                checks = rep
                refused = rep.parts.first { $0.part == "restart" }?.say ?? "The Mac refused: something above turned red."
            }
        } catch {
            // The Mac answers only once its restart script has run, so an answer that never arrived (a timeout, the link
            // dropping mid-request) doesn't mean nothing happened: it may be restarting, and the page watches for it.
            // Only a request that never left says "nothing was restarted".
            // (Its dashboard going down under the request is the same: a bare 502 is the restart cutting it off.)
            var cut = false; if case APIError.status(let c) = error { cut = c == 502 || c == 504 }
            if let u = error as? URLError, [.timedOut, .networkConnectionLost].contains(u.code) { cut = true }
            if cut {
                withAnimation(Motion.quick) { watch.asked(confirmed: false) }
            } else {
                failure = MacFiles.unreachable(error) ? AppModel.say(error) + " Nothing was restarted." : AppModel.say(error)
            }
        }
    }

    // The build's shots of the checks all green, and with one red (work still running). Never on the phone.
    static func posed(_ pose: String) -> MacReport? {
        let says = ["oclp": "Patches healthy", "updates": "No macOS update will install", "filevault": "Off; no password at boot",
                    "autologin": "Logs in by itself", "tailscale": "Starts at login", "work": "Nothing long-running",
                    "keep": "Scripts from /tmp kept in ~/.local/share/keep-after-reboot"]
        guard pose == "restart" || pose == "restartred" else { return nil }
        return MacReport(ok: pose == "restart", at: Date().timeIntervalSince1970 * 1000, parts: MacParts.checks.map {
            pose == "restartred" && $0 == "work" ? MacPart(part: $0, state: "bad", say: "Still running: buildonly.sh") : MacPart(part: $0, state: "ok", say: says[$0]!)
        })
    }
}
