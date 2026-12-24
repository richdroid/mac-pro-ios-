import SwiftUI

// Check & restart (12-15: "a single restart cycle that tests and ensure everything is in order … it should be
// automatic with a single button to start it in iphone app"). The Mac runs it by itself (at login, after a power cut,
// daily, when something looks wrong) and shows its twelve steps large on its own screen (the Console). Here: the one
// button that starts it, and one line that says how the last run went, or where this one is.
// GET /api/mac/cycle (its progress), POST /api/mac/cycle/start; both Tailscale only. The run restarts the bridge itself
// when it must, so a few reads can fail mid-run: the line keeps the last thing it knew and says it's reconnecting.

struct MacCycle: Decodable, Equatable {
    struct Step: Decodable, Equatable { let id: String; let name: String; let state: String; let say: String? }
    let id: Double?
    let state: String
    let line: String?
    let startedAt: Double?
    let endedAt: Double?
    let held: String?
    let steps: [Step]?
    var running: Bool { state == "running" }
    var list: [Step] { steps ?? [] }
    var needs: [Step] { list.filter { $0.state == "needs-you" } }
    var fixed: [Step] { list.filter { $0.state == "fixed" } }
    var finished: Int { list.filter { ["ok", "fixed", "needs-you"].contains($0.state) }.count }
}

extension API {
    func macCycle() async throws -> MacCycle {
        var r = URLRequest(url: URL(string: "/api/mac/cycle", relativeTo: base)!)
        r.timeoutInterval = 8; r.cachePolicy = .reloadIgnoringLocalCacheData
        let (d, resp) = try await session.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw APIError.reply(code, d) }
        let c = try JSONDecoder().decode(MacCycle.self, from: d)
        FeedCache.save(Self.cycleKey(base), d)
        return c
    }
    static func cycleKey(_ base: URL) -> String { "mac-cycle-\(base.host ?? "")-\(base.port ?? 0)" }
    func macCycleStart() async throws {
        var r = URLRequest(url: URL(string: "/api/mac/cycle/start", relativeTo: base)!)
        r.timeoutInterval = 15; r.httpMethod = "POST"
        r.setValue(MacFiles.origin(base), forHTTPHeaderField: "Origin")
        r.setValue("1", forHTTPHeaderField: "x-dash")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data("{}".utf8)
        let (d, resp) = try await session.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw APIError.reply(code, d) }
    }
}

/// The button and its line, under Everything's parts (Control › Everything), beside Restart the Mac.
struct MacCycleButton: View {
    let model: AppModel
    // The last run as last read (this launch, else on disk for this Mac's address), so the page arrives with its line
    // (gate 12-15: the description swapped to the result 0.4 s after arriving). A run kept mid-way isn't shown as running.
    @State private var cycle: MacCycle?
    @MainActor static var kept: MacCycle?
    // Restart the Mac…, on the button's own line where there's room (12-21: folded it sat a row lower, cut by the bottom
    // edge on arrival).
    let extra: AnyView?
    init(model: AppModel, extra: AnyView? = nil) {
        self.model = model
        self.extra = extra
        let disk = FeedCache.load(API.cycleKey(model.api.base)).flatMap { try? JSONDecoder().decode(MacCycle.self, from: $0) }
        _cycle = State(initialValue: (Self.kept ?? disk).flatMap { $0.running ? nil : $0 })
    }
    @State private var starting = false
    @State private var missed = 0
    @State private var fail: String?
    // The run started from this button: its end is the answer to his tap (one haptic, then).
    @State private var mine: Double?
    @State private var answered = 0
    @State private var answerWarn = false

    private var running: Bool { starting || cycle?.running == true }
    private static func clock(_ ms: Double) -> String {
        let d = Date(timeIntervalSince1970: ms / 1000)
        let t = d.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(d) { return t }
        if Calendar.current.isDateInYesterday(d) { return "yesterday " + t }
        return d.formatted(.dateTime.weekday(.abbreviated)) + " " + t
    }
    private var line: (String, Color) {
        if let fail { return (fail, .red) }
        guard let c = cycle, c.state != "none" else { return ("Checks the network, the Chumby, the TV and every service, and restarts what’s down. The Mac shows each step.", .secondary) }
        if starting && !c.running { return ("Starting…", .secondary) }
        if c.running {
            let step = min(c.finished + 1, c.list.count)
            let now = c.list.first { $0.state == "running" }?.name
            // The run's own words when it has them ("Restarting the Mac dashboard…", "Waiting for AirPlay to end, then …").
            let base = !(c.line ?? "").isEmpty ? c.line! : c.list.isEmpty ? "Starting…" : "Checking · step \(step) of \(c.list.count)" + (now.map { " · \($0)" } ?? "")
            // Reads fail mid-run while the Mac dashboard restarts: said as that, not "reconnecting" (gate 12-15), and alone,
            // so it never runs past the card's edge folded (12-21: "… step 12 of 12 · waiting for the Mac dashboar").
            return (missed > 0 ? "Waiting for the Mac dashboard to come back…" : base, .secondary)
        }
        // "Last check": the run's own result at its time, which Everything's parts above may have moved on from.
        // All in order says so without the run's count of steps (12 under a list of 9 parts read as 12 of what?), and in
        // grey with or without a fix: orange on an all-clear read as a warning (gate 12-15).
        // With parts that need him, only its time, in grey: the red cards above already name them (gate A 12-21 round 2:
        // "2 need you: Chumby, TV" in red restated both cards).
        let when = "Last check" + (c.endedAt.map { " " + Self.clock($0) } ?? "")
        if !c.needs.isEmpty { return (when, .secondary) }
        let result = c.fixed.isEmpty ? "All in order" : (c.line ?? "done")
        return (when + ": " + result, .secondary)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let extra {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { startButton; extra }
                    VStack(alignment: .leading, spacing: 8) { startButton; extra }
                }
            } else { startButton }
            // Under the button's own label, not the row's edge (CI 8c7fc08: the line's first letter was cut there), and
            // clear of the card's right edge (12-21: its last letter was cut there folded).
            Text(line.0).font(.footnote).foregroundStyle(line.1)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 14).padding(.trailing, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(Motion.quick, value: line.0)
                .accessibilityIdentifier("cycle-line")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(Motion.quick, value: running)
        .haptic(.done, trigger: answered, when: { _, _ in !answerWarn })
        .haptic(.warn, trigger: answered, when: { _, _ in answerWarn })
        .taskInFront { await poll() }
    }
    private var startButton: some View {
        Button { Task { await start() } } label: {
            HStack(spacing: 8) {
                Text("Check & restart")
                if running { ProgressView().controlSize(.small).transition(.opacity) }
            }
        }
        .buttonStyle(TintCapsule(tint: .accentColor))
        .disabled(running)
        .accessibilityIdentifier("cycle-start")
        .haptic(.tap, trigger: starting, when: { !$0 && $1 })
    }
    // Every 2 s while a run is under way, every 15 s otherwise, only while the page is up.
    func poll() async {
        while !Task.isCancelled {
            if !model.screenOpen {
                do {
                    let c = try await model.api.macCycle()
                    missed = 0
                    // A run that showed up after start() stopped looking: its "no check has started" is no longer true.
                    if c.running, fail != nil { fail = nil }
                    if c != cycle {
                        if let m = mine, c.id == m || (c.startedAt ?? 0) >= m, !c.running, cycle?.running == true {
                            answerWarn = !c.needs.isEmpty; answered += 1; mine = nil
                        }
                        if mine == -1, c.running { mine = c.id }
                        withAnimation(Motion.quick) { cycle = c }
                    }
                    Self.kept = c
                } catch { missed += 1 }
            }
            try? await Task.sleep(nanoseconds: running || missed > 0 ? 2_000_000_000 : 15_000_000_000)
        }
    }
    func start() async {
        fail = nil
        withAnimation(Motion.quick) { starting = true }
        defer { withAnimation(Motion.quick) { starting = false } }
        do {
            let before = cycle?.id
            try await model.api.macCycleStart()
            mine = -1
            var heard = false, began = false
            // The run writes its first step within a second or two: read until it shows (the bridge may restart later).
            for _ in 0..<8 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let c = try? await model.api.macCycle() else { continue }
                heard = true
                if c.running { began = true; mine = c.id; withAnimation(Motion.quick) { cycle = c }; break }
                // Begun and over between two looks.
                if let id = c.id, id != before { began = true; mine = nil; answerWarn = !c.needs.isEmpty; answered += 1; withAnimation(Motion.quick) { cycle = c }; break }
            }
            // Its yes only says the Mac was asked: with no run to see, that is said, never silence.
            if !began {
                fail = heard ? "The Mac was asked, but no check has started. Try again." : "The Mac was asked, but hasn’t answered since."
                answerWarn = true; answered += 1
            }
        } catch {
            fail = "Didn’t start: " + AppModel.say(error)
            answerWarn = true; answered += 1
        }
    }
}

/// The bordered capsule drawn here rather than by the system: at the cell's leading edge the system's bordered button took
/// that corner's radius on its leading end (iOS 26's concentric corners), flattened and pointed beside a round trailing
/// end, with .buttonBorderShape(.capsule) too (gates 12-21 round 2; CI 6d7ccad cycle-ok, cycle-needs-portrait). The same
/// tint, size and press as the bordered regular button.
struct TintCapsule: ButtonStyle {
    var tint: Color
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body)
            .foregroundStyle(tint)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(tint.opacity(configuration.isPressed ? 0.32 : 0.22), in: Capsule())
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Capsule())
    }
}
