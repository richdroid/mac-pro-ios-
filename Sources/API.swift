import Foundation
import Security

// Mirrors the dashboard's /api/status. Fields are optional where the Mac may not have an answer yet.
struct Status: Decodable {
    struct CPU: Decodable { let total: Int; let per: [Int] }
    struct Memory: Decodable { let used: Double; let total: Double }
    struct Disk: Decodable { let total: Double; let used: Double; let free: Double }
    struct Network: Decodable { let iface: String; let kind: String; let ip: String; let rxRate: Double; let txRate: Double }
    struct History: Decodable { let cpu: [Double]; let mem: [Double]; let rx: [Double]; let tx: [Double]; var gpu: [Double]? }
    // The Mac's graphics cards (two on this Mac Pro): how busy each is, and its video memory. Nil from a bridge older than 12-08.
    struct GPUCard: Decodable, Hashable { let busy: Double; var vramUsed: Double?; var vramTotal: Double? }
    struct GPU: Decodable, Hashable { let gpus: [GPUCard]; let total: Double }
    // hidden and bundle from a bridge of 12-21 on (nil before): the row's Hide or Show, never offered for the Mac's own
    // Console and Hub (local.macpro.*), which the Mac keeps up.
    struct App: Decodable, Identifiable {
        let name: String; let pid: Int; let cpu: Double?; let mem: Double?; var hidden: Bool?; var bundle: String?
        var id: Int { pid }
        var hideable: Bool { hidden != nil && !(bundle ?? "").hasPrefix("local.macpro.") }
    }
    struct Process: Decodable, Identifiable { let pid: Int; let cpu: Double; let mem: Double; let name: String; var id: Int { pid } }
    struct Peer: Decodable, Identifiable { let name: String; let os: String; let online: Bool; var id: String { name } }
    struct Tailscale: Decodable { let state: String; let name: String?; let peers: [Peer] }
    struct Session: Decodable, Identifiable, Hashable {
        let name: String; let status: String; let cwd: String; let remote: Bool
        var updated: Double?; var key: String?; var restartable: Bool?; var stuck: Bool?; var waiting: Bool?
        var id: String { key ?? (name + cwd) }
    }
    struct Claude: Decodable {
        let remoteControl: Bool; let desktop: Bool; let version: String; let keepAlive: Bool; let service: String?; let sessions: [Session]
        // Claude's sign-in on the Mac (claude-auth.js, 12-12). Nil from an older bridge.
        var auth: ClaudeAuth?
    }
    // ok, expiring (under three days left), needed, or unknown (not read yet). Times in ms since 1970.
    struct ClaudeAuth: Decodable, Hashable {
        let state: String; var email: String?; var expiresAt: Double?; var checkedAt: Double?; var failedAt: Double?
        var signingIn: Bool?; var signInEndsAt: Double?
        var needed: Bool { state == "needed" }
        var expiring: Bool { state == "expiring" }
        var untilShort: String? { expiresAt.map { Date(timeIntervalSince1970: $0 / 1000).formatted(.dateTime.month(.abbreviated).day()) } }
        var untilText: String? { expiresAt.map { Date(timeIntervalSince1970: $0 / 1000).formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) } }
    }
    struct Tally: Decodable { let input: Int; let output: Int; let cache: Int; let messages: Int; let models: [String: ModelTally]
        var tokens: Int { input + output } }
    struct ModelTally: Decodable { let input: Int; let output: Int; let messages: Int; var tokens: Int { input + output } }
    struct Hour: Decodable, Identifiable { let t: Double; let tokens: Int; var id: Double { t } }
    struct Plan: Decodable { let source: String; let at: Double; let fiveHour: Double?; let fiveHourResets: Double?; let sevenDay: Double?; let sevenDayResets: Double? }
    struct Usage: Decodable { let plan: Plan?; let fiveHours: Tally; let day: Tally; let week: Tally; let hours: [Hour]; let scanning: Bool }
    struct Upgrade: Decodable { let installed: Bool; let status: String; let state: [String: String]; let log: String }
    struct OCLP: Decodable { let version: String; let patchedFor: String; let patchedAt: String; let kdk: String }
    struct Sharing: Decodable { let ssh: Bool; let vnc: Bool }
    struct Temp: Decodable, Identifiable { let name: String; let c: Double; var id: String { name } }
    struct SeedApp: Decodable, Identifiable {
        let file: String; let name: String; let version: String; let build: String; var phoneBuild: String
        let installedAt: Double; let expires: Double; var state: String; let message: String; let own: Bool
        // The itms-services link of a copy signed for this iPhone, which installs over the air from anywhere on Tailscale.
        // Empty or missing (an older Mac) when there's none.
        var ota: String?
        // What's new in the waiting build (the app's own changes since the one on the phone), when it was built (ms), and
        // where the Mac serves its icon. Missing from an older Mac.
        var notes: [String]?
        var builtAt: Double?
        var icon: String?
        // His three apps come from TestFlight now (state "testflight"): the build waiting there, when there is one.
        var tfBuild: String? = nil
        // Getting it ready for this iPhone (12-23): "ready", "working", "signin", "waiting" (until nextAt, ms) or "failed",
        // in words, and what had to be left out of it. Missing from an older Mac.
        struct Ready: Decodable, Equatable { let state: String; var say: String?; var nextAt: Double?; var left: [String]? }
        var sign: Ready? = nil
        // Sent to this iPhone (ms) and not seen on it since; and one he added himself, last, whatever its build.
        var sentAt: Double? = nil
        var picked: Bool? = nil
        var id: String { file.isEmpty ? name : file }
        var testFlight: Bool { state == "testflight" }
        // A TestFlight build newer than the one on the phone, if any.
        var tfNewer: String? {
            guard testFlight, let tf = tfBuild, !tf.isEmpty else { return nil }
            let here = phoneBuild.isEmpty ? build : phoneBuild
            if let a = Int(tf), let b = Int(here) { return a > b ? tf : nil }
            return tf != here ? tf : nil
        }
    }
    struct SeedStatus: Decodable {
        // Apple's sign-in on the Mac, which new apps are signed with: "ok", "expired" or "out"; the apps waiting on it, by
        // name; and how far a sign-in under way has got ("idle", "working", "code", "failed"). Nil from an older Mac.
        struct Apple: Decodable, Equatable { let state: String; var blocks: String?; var step: String?; var say: String?; var needed: Bool { state != "ok" } }
        let reachable: Bool; let via: String; let checkedAt: Double; let seeding: String; let fetch: Fetch?; let apps: [SeedApp]; let apple: Apple?
        init(reachable: Bool, via: String, checkedAt: Double, seeding: String, fetch: Fetch?, apps: [SeedApp], apple: Apple? = nil) {
            self.apple = apple
            self.reachable = reachable; self.via = via; self.checkedAt = checkedAt; self.seeding = seeding; self.fetch = fetch
            self.apps = Self.merged(apps)
        }
        private enum CodingKeys: String, CodingKey { case reachable, via, checkedAt, seeding, fetch, apps, apple }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(reachable: try c.decode(Bool.self, forKey: .reachable), via: try c.decode(String.self, forKey: .via),
                      checkedAt: try c.decode(Double.self, forKey: .checkedAt), seeding: try c.decode(String.self, forKey: .seeding),
                      fetch: try c.decodeIfPresent(Fetch.self, forKey: .fetch), apps: try c.decode([SeedApp].self, forKey: .apps),
                      apple: (try? c.decodeIfPresent(Apple.self, forKey: .apple)) ?? nil)
        }
        // One row per app, whatever put it on the phone (Richard, 2026-11-25: Rotation listed twice, "Build 45" from a
        // sideloaded copy and "Build 39 is ready · Update" for an older one). The Mac reports a copy under another bundle
        // id (a sideload beside a TestFlight install) as a separate app of its own: it folds into the row for the Mac's
        // copy of that name, and the newest build on the phone is the one the row compares with. And an update is only
        // ever a higher build: the Mac calls any different build "update", so an older one was offered as a downgrade.
        static func merged(_ apps: [SeedApp]) -> [SeedApp] {
            func key(_ a: SeedApp) -> String { a.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).trimmingCharacters(in: .whitespaces) }
            func num(_ b: String) -> Int? { Int(b.trimmingCharacters(in: .whitespaces)) }
            // The higher of two builds, read as numbers where both are; otherwise the first that isn't empty.
            func newest(_ a: String, _ b: String) -> String {
                if let x = num(a), let y = num(b) { return y > x ? b : a }
                return a.isEmpty ? b : a
            }
            var out: [SeedApp] = [], ownAt: [String: Int] = [:], otherAt: [String: Int] = [:]
            for a in apps where a.own { if ownAt[key(a)] == nil { ownAt[key(a)] = out.count }; out.append(a) }
            for a in apps where !a.own {
                if let i = ownAt[key(a)] {
                    // The Mac's own row says it's missing when its bundle isn't there; a copy under another id is.
                    out[i].phoneBuild = newest(out[i].phoneBuild, a.build)
                    if out[i].state == "missing" { out[i].state = "update" }
                } else if let j = otherAt[key(a)] {
                    out[j].phoneBuild = newest(out[j].phoneBuild, a.build)
                } else { otherAt[key(a)] = out.count; out.append(a) }
            }
            for i in out.indices where out[i].own && out[i].picked != true && ["update", "waiting"].contains(out[i].state) {
                // Waiting with nothing known of the phone stays waiting; a known build at or above the Mac's is current.
                if let mac = num(out[i].build), let phone = num(out[i].phoneBuild), mac <= phone { out[i].state = "current" }
            }
            return out
        }
    }
    struct Fetch: Decodable { let state: String; let message: String }
    struct Service: Decodable, Identifiable { let label: String; let name: String; let running: Bool; var id: String { label } }
    // A temperature alert also carries its reading in °C, so it's shown in the unit chosen in Settings.
    struct Alert: Decodable, Identifiable { let id: String; let level: String; let kind: String; var metric: String?; let title: String; let detail: String; let since: Double; var c: Double?
        // Whether the Mac's own notification for it reached Apple, so the background check never repeats it.
        var pushed: Bool? }
    // What the Anthropic API has cost, read on the Mac with its Admin key. Read leniently: a field it can't make sense of
    // is simply missing, rather than losing the whole status.
    struct APIUsage: Decodable {
        struct Spend: Decodable { let cost: Double; let tokens: Int }
        var configured = false
        var error: String?
        var at: Double?
        var today: Spend?, week: Spend?, month: Spend?
        // The billing period, in ms: his credit renews on the 19th, not the 1st.
        var periodStart: Double?, renewsAt: Double?
        // "estimate" when the Mac counted it from its own sessions, without an Admin key; nil for the Admin API's figures.
        var source: String?
        var estimated: Bool { source == "estimate" }
        // Anthropic has said the credit is spent ("Credit balance is too low"): the key stops working until it renews.
        var outOfCredit = false
        enum K: String, CodingKey { case configured, error, at, today, week, month, periodStart, renewsAt, source, outOfCredit }
        init(from d: Decoder) throws {
            guard let c = try? d.container(keyedBy: K.self) else { return }
            source = (try? c.decodeIfPresent(String.self, forKey: .source)) ?? nil
            configured = (try? c.decodeIfPresent(Bool.self, forKey: .configured)) ?? false
            outOfCredit = (try? c.decodeIfPresent(Bool.self, forKey: .outOfCredit)) ?? false
            error = (try? c.decodeIfPresent(String.self, forKey: .error)) ?? nil
            at = (try? c.decodeIfPresent(Double.self, forKey: .at)) ?? nil
            today = (try? c.decodeIfPresent(Spend.self, forKey: .today)) ?? nil
            week = (try? c.decodeIfPresent(Spend.self, forKey: .week)) ?? nil
            month = (try? c.decodeIfPresent(Spend.self, forKey: .month)) ?? nil
            periodStart = (try? c.decodeIfPresent(Double.self, forKey: .periodStart)) ?? nil
            renewsAt = (try? c.decodeIfPresent(Double.self, forKey: .renewsAt)) ?? nil
        }
        init(configured: Bool, error: String? = nil) { self.configured = configured; self.error = error }
    }
    struct IOSJob: Decodable { let state: String; let message: String }
    struct IOSStatus: Decodable {
        let hasPhone: Bool; let signedIn: Bool; let ready: Bool; let installedAt: Double; let nextDue: Double
        let lastResult: String; let resigning: Bool; let job: IOSJob
    }

    let model: String; let macos: String; let build: String; var uptime: Double; var load: [Double]; let cpuModel: String
    var cpu: CPU; var mem: Memory; var disk: Disk; var net: Network; var hist: History
    let apps: [App]; let installed: [String]; let procs: [Process]; let tailscale: Tailscale
    let claude: Claude; let usage: Usage; var upgrade: Upgrade; let oclp: OCLP; let sharing: Sharing
    let publicUrl: String; let typing: String; let iphone: Bool; let iloader: Bool
    let macLogin: Bool; let screen: String; let agentStale: Bool; let ios: IOSStatus
    var displayOn: Bool?
    var gpu: GPU?
    // How many of the Mac's notifications are on its screen (Status's row to them); nil from a bridge older than 11-28.
    var macNotifications: Int?
    var temps: [Temp]?
    // The bridge's heat verdict (each sensor against its own limits); nil from a bridge older than 2026-11-12.
    var heat: HeatVerdict?
    let services: [Service]?
    var iosApps: SeedStatus?
    var alerts: [Alert]?
    // Null until the Mac's first read.
    var apiUsage: APIUsage?
    // Whether the tunnel behind the public link is actually running. Older Macs don't say, and then the link's address
    // existing is all there is to go on.
    var publicUp: Bool?
    var publicLinkActive: Bool { !publicUrl.isEmpty && (publicUp ?? true) }
    // How many parts of the Mac need a look, as its Health page counts them, and when that was read (ms). From a bridge
    // that says; nil from an older one.
    var healthBad: Int?
    var healthAt: Double?

    // Read leniently: the parts no tab can do without are required, and everything else falls back to an empty value
    // when the Mac leaves it out or changes its shape. The bridge changes daily, and one field renamed there froze
    // sessions, apps and alerts here, since a status that doesn't decode is dropped whole (audit, 2026-11-10).
    enum CodingKeys: String, CodingKey {
        case model, macos, build, uptime, load, cpuModel, cpu, mem, disk, net, hist, apps, installed, procs, tailscale, claude, usage, upgrade, oclp, sharing
        case gpu, publicUrl, typing, iphone, iloader, macLogin, screen, agentStale, ios, displayOn, macNotifications, temps, heat, services, iosApps, alerts, apiUsage, publicUp, healthBad, healthAt
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func opt<T: Decodable>(_ k: CodingKeys) -> T? { (try? c.decodeIfPresent(T.self, forKey: k)) ?? nil }
        model = try c.decode(String.self, forKey: .model); macos = try c.decode(String.self, forKey: .macos)
        build = opt(.build) ?? ""; uptime = try c.decode(Double.self, forKey: .uptime); load = opt(.load) ?? []; cpuModel = opt(.cpuModel) ?? ""
        cpu = try c.decode(CPU.self, forKey: .cpu); mem = try c.decode(Memory.self, forKey: .mem); disk = try c.decode(Disk.self, forKey: .disk)
        net = try c.decode(Network.self, forKey: .net); hist = try c.decode(History.self, forKey: .hist)
        apps = try c.decode([App].self, forKey: .apps); tailscale = try c.decode(Tailscale.self, forKey: .tailscale)
        claude = try c.decode(Claude.self, forKey: .claude)
        installed = opt(.installed) ?? []; procs = opt(.procs) ?? []
        let none = Tally(input: 0, output: 0, cache: 0, messages: 0, models: [:])
        usage = opt(.usage) ?? Usage(plan: nil, fiveHours: none, day: none, week: none, hours: [], scanning: false)
        upgrade = opt(.upgrade) ?? Upgrade(installed: false, status: "", state: [:], log: "")
        oclp = opt(.oclp) ?? OCLP(version: "", patchedFor: "", patchedAt: "", kdk: "")
        sharing = opt(.sharing) ?? Sharing(ssh: false, vnc: false)
        publicUrl = opt(.publicUrl) ?? ""; typing = opt(.typing) ?? ""; iphone = opt(.iphone) ?? false; iloader = opt(.iloader) ?? false
        macLogin = opt(.macLogin) ?? false; screen = opt(.screen) ?? ""; agentStale = opt(.agentStale) ?? false
        ios = opt(.ios) ?? IOSStatus(hasPhone: false, signedIn: true, ready: false, installedAt: 0, nextDue: 0, lastResult: "", resigning: false, job: IOSJob(state: "", message: ""))
        displayOn = opt(.displayOn); gpu = opt(.gpu); macNotifications = opt(.macNotifications); temps = opt(.temps); heat = opt(.heat); services = opt(.services); iosApps = opt(.iosApps); alerts = opt(.alerts)
        apiUsage = opt(.apiUsage); publicUp = opt(.publicUp); healthBad = opt(.healthBad); healthAt = opt(.healthAt)
    }
}

// The numbers that change every second.
struct LiveStatus: Decodable, Equatable {
    let uptime: Double; let load: [Double]; let cpu: Status.CPU; let mem: Status.Memory; let net: Status.Network; let hist: Status.History; let temps: [Status.Temp]?
    // The display's real state each second, so the Display key follows the Mac by itself (Richard, 2026-11-07: "should
    // self update not requiring refresh").
    var displayOn: Bool?
    var heat: HeatVerdict?
}
// How the Mac is doing for heat, in the bridge's one rule: "Normal", "Warm" or "Hot", and the sensor nearest its limit.
struct HeatVerdict: Decodable, Equatable { let verdict: String; let hottest: Status.Temp? }
// Compared, so a reading that's the same as the last one doesn't redraw the live tiles.
extension Status.CPU: Equatable {}
extension Status.Memory: Equatable {}
extension Status.Network: Equatable {}
extension Status.History: Equatable {}
extension Status.Temp: Equatable {}
extension Status.Alert: Equatable {}
// Compared, so a pushed page that shows one app or one session redraws only when that changes, never for a reading.
extension Status.SeedApp: Equatable {}
extension Status.SeedStatus: Equatable {}
extension Status.Fetch: Equatable {}

enum APIError: LocalizedError {
    // notOwner: the Tailscale door's 403. It has no sign-in (the access code is the public link's), and the bridge gave it
    // for a moment after a restart or a failed `tailscale status` (11-25), so it's a missed answer, never "Sign in".
    // status: the bridge answered with something other than 200, said by what that code means and what to do about it
    // (errsweep 11-28: a bare "unexpected reply" said neither).
    case signInNeeded, message(String), badResponse, notOwner, status(Int)
    var errorDescription: String? {
        switch self {
        case .signInNeeded: return "Sign in to the Mac Pro."
        case .message(let m): return m
        case .badResponse: return "The Mac answered in a way this version can’t read. Update Mac Pro in TestFlight, or restart the Mac dashboard under Connections."
        case .notOwner: return "The Mac didn’t recognise this iPhone’s Tailscale account."
        case .status(let code): return Self.say(code)
        }
    }
    static let unsure = "No answer from the Mac, so it may have been done. Look before doing it again."
    // A refusal as an error: the Mac's own reason when it gave one, else what the code means.
    static func reply(_ code: Int, _ d: Data) -> APIError {
        let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
        guard code != 401, code != 403, !Wire.noDashboard(code, d), let why = (o?["error"] ?? o?["say"]) as? String, !why.isEmpty else { return code == 401 ? .signInNeeded : .status(code) }
        // The dashboard's own fault, in its own words ("spawn EAGAIN"), is no use to him.
        if o?["reason"] as? String == "bridge-error", !why.contains(" ") || why.range(of: "undefined|null|spawn|ENOENT|EAGAIN|JSON|token", options: .regularExpression) != nil { return .status(500) }
        return .message(plain(why))
    }
    // The Mac's words, with none of its plumbing: what it calls the bridge is the Mac dashboard here.
    static func plain(_ t: String) -> String {
        if t == "not a running app" { return "It isn’t open any more." }
        if t == "Only through Tailscale." { return "That only works through Tailscale." }
        if t == "unknown action" { return say(404) }
        return t.replacingOccurrences(of: "The Mac’s bridge", with: "The Mac dashboard").replacingOccurrences(of: "The bridge", with: "The Mac dashboard").replacingOccurrences(of: "the bridge", with: "the Mac dashboard")
            .replacingOccurrences(of: "Serve still isn’t pointing at the Mac dashboard", with: "The phone link still isn’t set up").replacingOccurrences(of: "Serve points at the Mac dashboard again", with: "The phone link is set up again")
    }
    static func say(_ code: Int) -> String {
        switch code {
        case 401: return "Sign in to the Mac Pro."
        case 403: return "The Mac didn’t recognise this iPhone’s Tailscale account."
        case 404: return "The Mac can’t do that yet. Restart the Mac dashboard under Connections to load its newest version."
        case 503: return "The Mac dashboard is restarting. Try again in a moment."
        case 502, 504: return "The Mac couldn’t get that answer in time. Try again in a moment."
        case 500...599: return "The Mac ran into a problem answering. Try again; if it keeps happening, restart the Mac dashboard under Connections."
        case 0: return "The Mac’s answer was cut off. Try again in a moment."
        default: return "The Mac turned that down. Try again in a moment."
        }
    }
}

// Talks to the dashboard. The Tailscale address needs no login; the public link uses the access code.
struct API {
    let base: URL
    var session: Wire = .shared

    private func request(_ path: String, method: String = "GET") -> URLRequest {
        var r = URLRequest(url: URL(string: path, relativeTo: base)!)
        r.httpMethod = method
        r.cachePolicy = .reloadIgnoringLocalCacheData
        r.timeoutInterval = 25
        return r
    }

    func clipboard() async throws -> String {
        struct Clip: Decodable { let text: String }
        var r = request("/api/clipboard"); r.timeoutInterval = 8
        let (d, resp) = try await session.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw APIError.status((resp as? HTTPURLResponse)?.statusCode ?? 0) }
        return try JSONDecoder().decode(Clip.self, from: d).text
    }
    // The Mac's clipboard and its change count, which rises on every copy, the same text or not. Nil from a bridge that
    // doesn't send it yet.
    func clipboardState() async throws -> (text: String, count: Int?) {
        struct Clip: Decodable { let text: String; let count: Int? }
        var r = request("/api/clipboard"); r.timeoutInterval = 8
        let (d, resp) = try await session.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw APIError.status((resp as? HTTPURLResponse)?.statusCode ?? 0) }
        let c = try JSONDecoder().decode(Clip.self, from: d)
        return (c.text, c.count)
    }
    func setClipboard(_ text: String) async throws {
        var r = request("/api/clipboard", method: "POST")
        r.setValue("\(base.scheme ?? "https")://\(base.host ?? "")\(base.port.map { ":\($0)" } ?? "")", forHTTPHeaderField: "Origin")
        r.setValue("1", forHTTPHeaderField: "x-dash")
        r.httpBody = Data(text.utf8)
        let (_, resp) = try await session.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw APIError.status((resp as? HTTPURLResponse)?.statusCode ?? 0) }
    }

    func live() async throws -> LiveStatus {
        var r = request("/api/live"); r.timeoutInterval = 6
        let (data, response) = try await session.data(for: r)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw APIError.status((response as? HTTPURLResponse)?.statusCode ?? 0) }
        return try JSONDecoder().decode(LiveStatus.self, from: data)
    }

    func trend(_ key: String) async throws -> [TrendPoint] {
        struct Answer: Decodable { let points: [TrendPoint] }
        let term = key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? key
        let (data, response) = try await session.data(for: request("/api/trend?m=\(term)"))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw APIError.status((response as? HTTPURLResponse)?.statusCode ?? 0) }
        return try JSONDecoder().decode(Answer.self, from: data).points
    }

    // One of his apps' finished builds, newest first, with what changed in each: the Apps tab's Version History.
    func history(_ file: String) async throws -> [BuildNotes] {
        struct Answer: Decodable { let builds: [BuildNotes] }
        let term = file.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? file
        let (data, response) = try await session.data(for: request("/api/ios-history?file=\(term)"))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw APIError.status((response as? HTTPURLResponse)?.statusCode ?? 0) }
        return try JSONDecoder().decode(Answer.self, from: data).builds
    }

    // An app he added: what its package says, and any history the Mac found in public. An older Mac doesn't know the
    // request and answers 404 (badResponse), and the page keeps what the Apps tab already knows.
    func ipaInfo(_ file: String) async throws -> IPAAnswer {
        let term = file.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? file
        let (data, response) = try await session.data(for: request("/api/ios-info?file=\(term)"))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw APIError.status((response as? HTTPURLResponse)?.statusCode ?? 0) }
        return try JSONDecoder().decode(IPAAnswer.self, from: data)
    }

    func statusData() async throws -> Data {
        // 12 s, not 25: the Mac answers from its ready picture (25 ms after a restart of its bridge since 12-09), so a
        // request still out at 12 s went down with the link (Wi-Fi to cellular, Tailscale waking), and the 25 s held
        // the loop's next ask (every 2 s while missing) back for all of it. Reach still waits 25 s of misses to say so.
        var r = request("/api/status"); r.timeoutInterval = 12
        let (data, response) = try await session.data(for: r)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw APIError.signInNeeded }
        if code == 403 { throw APIError.notOwner }
        guard code == 200 else { throw APIError.status(code) }
        return data
    }

    @discardableResult
    private func post(_ path: String, body: [String: Any]) async throws -> Data {
        var r = request(path, method: "POST")
        // The server rejects requests from other sites, so say which site this is, as a browser would.
        r.setValue("\(base.scheme ?? "https")://\(base.host ?? "")\(base.port.map { ":\($0)" } ?? "")", forHTTPHeaderField: "Origin")
        r.setValue("1", forHTTPHeaderField: "x-dash")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: r)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 200 { return data }
        throw APIError.reply(code, data)
    }

    // Hands an app package to the Mac's library, ready to seed.
    func upload(_ file: URL) async throws {
        let name = file.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? file.lastPathComponent
        var r = request("/api/ios-upload?name=\(name)", method: "POST")
        r.setValue("\(base.scheme ?? "https")://\(base.host ?? "")\(base.port.map { ":\($0)" } ?? "")", forHTTPHeaderField: "Origin")
        r.setValue("1", forHTTPHeaderField: "x-dash")
        r.timeoutInterval = 600
        let (data, response) = try await session.upload(for: r, fromFile: file)
        if (response as? HTTPURLResponse)?.statusCode == 200 { return }
        throw APIError.reply((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    // A small file from the Mac, such as an app's icon.
    func data(_ path: String) async throws -> Data {
        var r = request(path); r.timeoutInterval = 15
        let (d, resp) = try await session.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw APIError.status((resp as? HTTPURLResponse)?.statusCode ?? 0) }
        return d
    }

    func processes() async throws -> ProcessReport {
        let (data, response) = try await session.data(for: request("/api/procs"))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw APIError.status((response as? HTTPURLResponse)?.statusCode ?? 0) }
        return try JSONDecoder().decode(ProcessReport.self, from: data)
    }
    // True once it has gone. The Mac waits a few seconds to find out.
    func quitProcess(_ p: MacProcess, force: Bool) async throws -> Bool {
        struct Answer: Decodable { let gone: Bool }
        return try JSONDecoder().decode(Answer.self, from: try await post("/api/procs/quit", body: ["pid": p.pid, "start": p.start, "force": force])).gone
    }
    // True once it's back in tmux.
    func restartSession(_ key: String) async throws -> Bool {
        struct Answer: Decodable { let running: Bool }
        return try JSONDecoder().decode(Answer.self, from: try await post("/api/claude-sessions/restart", body: ["name": key])).running
    }
    // A kept session's screen as text, and keys or a message typed into it. Only through Tailscale.
    struct Term: Decodable { var running: Bool?; var text: String? }
    func termScreen(_ key: String) async throws -> Term {
        var r = request("/api/term?name=\(key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? key)"); r.timeoutInterval = 10
        let (data, response) = try await session.data(for: r)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw APIError.status((response as? HTTPURLResponse)?.statusCode ?? 0) }
        return try JSONDecoder().decode(Term.self, from: data)
    }
    func termSend(_ key: String, _ body: [String: Any]) async throws -> Term {
        var b = body; b["name"] = key
        return try JSONDecoder().decode(Term.self, from: try await post("/api/term", body: b))
    }
    func alerts() async throws -> [Status.Alert] {
        struct Answer: Decodable { let alerts: [Status.Alert] }
        var r = request("/api/alerts"); r.timeoutInterval = 15
        let (data, response) = try await session.data(for: r)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw APIError.status((response as? HTTPURLResponse)?.statusCode ?? 0) }
        return try JSONDecoder().decode(Answer.self, from: data).alerts
    }

    func login(code: String) async throws { try await post("/login", body: ["code": code]) }
    // Claude's sign-in, run on the Mac (claude-auth.js): "start" gives the sign-in page's link, "code" hands over the code
    // that page shows (once, never kept), "cancel" ends it. The Mac's answer comes back whatever its status, with `say`
    // when something went wrong.
    struct ClaudeLogin: Decodable { var ok: Bool; var url: String?; var email: String?; var endsAt: Double?; var expiresAt: Double?; var say: String?; var restart: Bool?; var restarted: Bool? }
    func claudeLogin(_ step: String, _ body: [String: Any] = [:]) async throws -> ClaudeLogin {
        var r = request("/api/claude/login/\(step)", method: "POST")
        r.setValue("\(base.scheme ?? "https")://\(base.host ?? "")\(base.port.map { ":\($0)" } ?? "")", forHTTPHeaderField: "Origin")
        r.setValue("1", forHTTPHeaderField: "x-dash")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        // The code step waits for Claude on the Mac to finish signing in (up to a minute).
        r.timeoutInterval = step == "code" ? 75 : 40
        let (data, response) = try await session.data(for: r)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw APIError.signInNeeded }
        if code == 404 { throw APIError.message("The Mac dashboard can’t sign Claude in yet. Restart it under Connections.") }
        if let a = try? JSONDecoder().decode(ClaudeLogin.self, from: data) { return a }
        throw APIError.status(code)
    }
    func action(_ name: String, _ body: [String: Any] = [:]) async throws { try await post("/api/action/\(name)", body: body) }
    // Hide or show one app on the Mac: the bridge's own reading after it (12-21, Richard's ruling on Show: it brings the
    // app in front of the Console, which then leaves it there). Read whatever the status: a show that isn't in front is
    // HTTP 500 with its reason, and with the Mac's display asleep (his usual) {asleep: true}: shown, in front once it
    // wakes. An older bridge answers only {ok}: hidden and frontmost nil then.
    struct AppVisibility: Decodable { var ok: Bool?; var hidden: Bool?; var frontmost: Bool?; var asleep: Bool?; var error: String? }
    func appVisibility(_ show: Bool, pid: Int) async throws -> AppVisibility {
        var r = request("/api/action/" + (show ? "app-show" : "app-hide"), method: "POST")
        r.setValue("\(base.scheme ?? "https")://\(base.host ?? "")\(base.port.map { ":\($0)" } ?? "")", forHTTPHeaderField: "Origin")
        r.setValue("1", forHTTPHeaderField: "x-dash")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["pid": pid])
        let (data, response) = try await session.data(for: r)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw APIError.signInNeeded }
        if var a = try? JSONDecoder().decode(AppVisibility.self, from: data), a.ok != nil || a.error != nil {
            if code != 200 { a.ok = false }
            return a
        }
        if code == 200 { return AppVisibility(ok: true) }
        throw APIError.status(code)
    }
    // Where the Mac sends this iPhone's notifications, or `off` to have it forget.
    func pushToken(_ token: String, bundle: String, celsius: Bool, off: Bool) async throws {
        try await post("/api/push/token", body: ["app": "macpro", "bundle": bundle, "token": token, "celsius": celsius, "off": off])
    }
    // An alert put away on the phone: no "back to normal" follows it.
    func pushSeen(_ id: String) async throws { try await post("/api/push/seen", body: ["id": id]) }

    // Secrets are encrypted here, to a one-time offer from the Mac, before they leave the phone.
    func sendSealed(_ name: String, secret: String, extra: [String: Any] = [:]) async throws {
        let (data, resp) = try await session.data(for: request("/api/seal"))
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw APIError.reply(code, data) }
        guard let offer = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let nonce = offer["nonce"] as? String, let jwk = offer["jwk"] as? [String: Any],
              let n = jwk["n"] as? String, let e = jwk["e"] as? String else { throw APIError.badResponse }
        let plain = try JSONSerialization.data(withJSONObject: ["secret": secret, "nonce": nonce])
        var body = extra
        body["sealed"] = try Sealer.encrypt(plain, modulus: n, exponent: e).base64EncodedString()
        do { try await action(name, body) }
        // Sent, and no word back: it may well have been done, and a password typed twice goes wherever the Mac's typing
        // then goes. Never "not typed", never "try again".
        catch let e as URLError where [.timedOut, .networkConnectionLost].contains(e.code) { throw APIError.message(APIError.unsure) }
        catch APIError.status(let c) where [502, 504].contains(c) { throw APIError.message(APIError.unsure) }
    }
}

enum Sealer {
    static func encrypt(_ plain: Data, modulus: String, exponent: String) throws -> Data {
        guard let n = base64URL(modulus), let e = base64URL(exponent) else { throw APIError.badResponse }
        let attributes: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeyClass as String: kSecAttrKeyClassPublic]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(der(n, e) as CFData, attributes as CFDictionary, &error),
              let sealed = SecKeyCreateEncryptedData(key, .rsaEncryptionOAEPSHA256, plain as CFData, &error) else {
            throw APIError.message("Could not encrypt on this device.")
        }
        return sealed as Data
    }

    private static func base64URL(_ s: String) -> Data? {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        return Data(base64Encoded: t)
    }

    // PKCS#1 RSAPublicKey: SEQUENCE { INTEGER n, INTEGER e }.
    private static func der(_ n: Data, _ e: Data) -> Data {
        func length(_ c: Int) -> Data {
            if c < 128 { return Data([UInt8(c)]) }
            var bytes: [UInt8] = []; var v = c
            while v > 0 { bytes.insert(UInt8(v & 255), at: 0); v >>= 8 }
            return Data([0x80 | UInt8(bytes.count)] + bytes)
        }
        func integer(_ d: Data) -> Data {
            let v = (d.first ?? 0) >= 0x80 ? Data([0]) + d : d
            return Data([0x02]) + length(v.count) + v
        }
        let inner = integer(n) + integer(e)
        return Data([0x30]) + length(inner.count) + inner
    }
}
