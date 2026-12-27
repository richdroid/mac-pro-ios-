import Foundation
import Security

// A list from the Mac read row by row: a row this build can't read is left out and the rest stand. Read whole, one app
// with no version, or one alert with a field missing, took the list with it: every app gone from the Apps tab, or no
// alert at all under a green chip; in a part no tab can do without it took the whole status (12-25).
struct Rows<T: Decodable>: Decodable {
    var all: [T] = []
    private struct Skip: Decodable { init(from d: Decoder) throws {} }
    init(from d: Decoder) throws {
        var c = try d.unkeyedContainer()
        while !c.isAtEnd {
            let at = c.currentIndex
            if let v = try? c.decode(T.self) { all.append(v) }
            else if (try? c.decodeNil()) != true { _ = try? c.decode(Skip.self) }
            // Whatever the row was, it is passed: never asked again for good.
            if c.currentIndex == at { break }
        }
    }
}
extension KeyedDecodingContainer {
    // Words, or a number said as words (a package whose build is written as a number); nil when it's neither.
    func words(_ k: Key) -> String? {
        if let s = (try? decodeIfPresent(String.self, forKey: k)) ?? nil { return s }
        if let n = (try? decodeIfPresent(Int.self, forKey: k)) ?? nil { return String(n) }
        if let n = (try? decodeIfPresent(Double.self, forKey: k)) ?? nil { return String(n) }
        return nil
    }
    func rows<T: Decodable>(_ k: Key) -> [T] { ((try? decodeIfPresent(Rows<T>.self, forKey: k)) ?? nil)?.all ?? [] }
}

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
        // The Mac would agree to take this one off itself (AppRemoval). Missing from a Mac that can't say, and from his own.
        var removable: Bool? = nil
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
            // Only the list itself is needed; a row it can't read is left out (Rows), and the rest fall back to "can't
            // see the phone, nothing under way".
            func opt<T: Decodable>(_ k: CodingKeys) -> T? { (try? c.decodeIfPresent(T.self, forKey: k)) ?? nil }
            self.init(reachable: opt(.reachable) ?? false, via: opt(.via) ?? "", checkedAt: opt(.checkedAt) ?? 0, seeding: opt(.seeding) ?? "",
                      fetch: opt(.fetch), apps: try c.decode(Rows<SeedApp>.self, forKey: .apps).all, apple: opt(.apple))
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
        var pushed: Bool?
        // Put away with its ✕, as the Mac remembers it: still raised, so the chip goes on naming it, but no row and no
        // notification. (A Mac that leaves a put-away alert out of its status instead sends none of these.)
        var dismissed: Bool? }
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
        apps = try c.decode(Rows<App>.self, forKey: .apps).all; tailscale = try c.decode(Tailscale.self, forKey: .tailscale)
        claude = try c.decode(Claude.self, forKey: .claude)
        installed = opt(.installed) ?? []; procs = c.rows(.procs)
        let none = Tally(input: 0, output: 0, cache: 0, messages: 0, models: [:])
        usage = opt(.usage) ?? Usage(plan: nil, fiveHours: none, day: none, week: none, hours: [], scanning: false)
        upgrade = opt(.upgrade) ?? Upgrade(installed: false, status: "", state: [:], log: "")
        oclp = opt(.oclp) ?? OCLP(version: "", patchedFor: "", patchedAt: "", kdk: "")
        sharing = opt(.sharing) ?? Sharing(ssh: false, vnc: false)
        publicUrl = opt(.publicUrl) ?? ""; typing = opt(.typing) ?? ""; iphone = opt(.iphone) ?? false; iloader = opt(.iloader) ?? false
        macLogin = opt(.macLogin) ?? false; screen = opt(.screen) ?? ""; agentStale = opt(.agentStale) ?? false
        ios = opt(.ios) ?? IOSStatus(hasPhone: false, signedIn: true, ready: false, installedAt: 0, nextDue: 0, lastResult: "", resigning: false, job: IOSJob(state: "", message: ""))
        displayOn = opt(.displayOn); gpu = opt(.gpu); macNotifications = opt(.macNotifications); temps = opt(.temps); heat = opt(.heat); services = opt(.services); iosApps = opt(.iosApps); alerts = (opt(.alerts) as Rows<Alert>?)?.all
        apiUsage = opt(.apiUsage); publicUp = opt(.publicUp); healthBad = opt(.healthBad); healthAt = opt(.healthAt)
    }
}

// Read field by field (12-25). A package can lack a version, write its build as a number, or be an app on the phone the
// Mac knows only by its bundle: its row is read with what there is. Only a row with neither a file nor a name is no row.
extension Status.SeedApp {
    private enum K: String, CodingKey { case file, name, version, build, phoneBuild, installedAt, expires, state, message, own, ota, notes, builtAt, icon, tfBuild, sign, sentAt, picked, removable }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        func opt<T: Decodable>(_ k: K) -> T? { (try? c.decodeIfPresent(T.self, forKey: k)) ?? nil }
        let file = c.words(.file) ?? "", name = c.words(.name) ?? ""
        guard !file.isEmpty || !name.isEmpty else { throw DecodingError.dataCorruptedError(forKey: .name, in: c, debugDescription: "an app with no file and no name") }
        let own: Bool = opt(.own) ?? !file.isEmpty
        self.init(file: file, name: name.isEmpty ? String(file.dropLast(file.hasSuffix(".ipa") ? 4 : 0)) : name, version: c.words(.version) ?? "", build: c.words(.build) ?? "",
                  phoneBuild: c.words(.phoneBuild) ?? "", installedAt: opt(.installedAt) ?? 0, expires: opt(.expires) ?? 0,
                  // What the Mac didn't say isn't guessed at: no update is offered for it, and nothing is said to be current.
                  state: c.words(.state) ?? (own ? "" : "external"), message: c.words(.message) ?? "", own: own,
                  ota: opt(.ota), notes: opt(.notes), builtAt: opt(.builtAt), icon: opt(.icon), tfBuild: c.words(.tfBuild), sign: opt(.sign),
                  sentAt: opt(.sentAt), picked: opt(.picked), removable: opt(.removable))
    }
}
extension Status.Tailscale {
    private enum K: String, CodingKey { case state, name, peers }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        self.init(state: c.words(.state) ?? "Unavailable", name: c.words(.name), peers: c.rows(.peers))
    }
}
extension Status.Claude {
    private enum K: String, CodingKey { case remoteControl, desktop, version, keepAlive, service, sessions, auth }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        func opt<T: Decodable>(_ k: K) -> T? { (try? c.decodeIfPresent(T.self, forKey: k)) ?? nil }
        self.init(remoteControl: opt(.remoteControl) ?? false, desktop: opt(.desktop) ?? false, version: c.words(.version) ?? "", keepAlive: opt(.keepAlive) ?? false,
                  service: c.words(.service), sessions: c.rows(.sessions), auth: opt(.auth))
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
        // Asks for alerts he put away too, marked `dismissed` (Status.Alert): without it the Mac leaves them out.
        r.setValue("1", forHTTPHeaderField: "X-Alerts-Dismissed")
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
        // A value in a query: "&", "+", "=" and "#" in a file's name must be escaped too, or the Mac reads a cut name.
        let name = file.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=#?"))) ?? file.lastPathComponent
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
        r.setValue("1", forHTTPHeaderField: "X-Alerts-Dismissed")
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
        // Only a Mac that doesn't have the sign-in at all; a 404 with its own reason ("Only through Tailscale.") is said as it is.
        if MacReply.older(code, data) { throw APIError.message("The Mac dashboard can’t sign Claude in yet. Restart it under Connections.") }
        if code == 404 { throw APIError.reply(code, data) }
        if let a = try? JSONDecoder().decode(ClaudeLogin.self, from: data) { return a }
        throw APIError.status(code)
    }
    func action(_ name: String, _ body: [String: Any] = [:]) async throws { try await post("/api/action/\(name)", body: body) }
    // Hide or show one app on the Mac: the bridge's own reading after it (12-21, his ruling on Show: it brings the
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
