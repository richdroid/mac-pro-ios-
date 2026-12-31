import SwiftUI

// What's using the Mac, heaviest first. The Mac decides what may be quit; locked rows say why not.
struct MacProcess: Decodable, Identifiable, Hashable {
    let pid: Int, start: String, name: String, cpu: Double, mem: Double
    let locked: String?
    // The Mac's plain name for it and one line on what it does (2026-12-08); the raw name is `name`. `count` is how many
    // processes the row stands for (an app and its helpers). Older Macs send none of these.
    var title: String?, purpose: String?, count: Int?
    var plain: String { title ?? name }
    var id: Int { pid }
    // The small line: the Mac's own name (not for a group, where it's only one helper's, "Google Chrome Helper" under
    // Google Chrome), the other figure, how many processes, and why it can't be quit unless the name already says so
    // ("Claude session" under "Claude session — Mac Pro app").
    func detailLine(_ other: String) -> String {
        let group = (count ?? 1) > 1
        let raw = !group && title != nil && title != name ? name : nil
        let said = (plain + " " + (purpose ?? "")).lowercased()
        let why = locked.flatMap { said.contains($0.lowercased()) ? nil : $0 }
        return [raw, other.isEmpty ? nil : other, group ? "\(count!) processes" : nil, why].compactMap { $0 }.joined(separator: " · ")
    }
    // In the question a tap opens: which one it is by the Mac's own name, and its figures.
    func quitWords(force: Bool, other: String) -> String {
        detailLine(other) + "\n" + (force ? "Unsaved work is lost." : "It’s asked to close. Unsaved work may be lost.")
    }
}
struct ProcessReport: Decodable { let cpu: [MacProcess]; let mem: [MacProcess] }

enum ProcessSort: String, Identifiable, Hashable, CaseIterable {
    case cpu, memory
    var id: String { rawValue }
    var title: String { self == .cpu ? "CPU" : "Memory" }
    init?(metric: HistoryMetric) {
        if metric == .cpu { self = .cpu } else if metric == .memory { self = .memory } else { return nil }
    }
}

// Under a process's name: one line on what it does (or its other figure, where the Mac has no words for it). Its own name,
// its figures and why it can't be quit come when the row is opened: three and four grey lines a row, with names like
// "shairport-sync", was a list to decipher.
struct ProcessLine: View {
    let p: MacProcess, other: String, open: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(p.purpose ?? other).font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
            // By the clock, not under an animation: the row is one List cell (OpensInPlace).
            OpensInPlace(open) {
                Text(p.detailLine(p.purpose == nil ? "" : other)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 1)
            }
        }
    }
}

struct ProcessesView: View {
    // Held, not watched: nothing here comes from the status, so a reading never redraws the list.
    let model: AppModel
    @Environment(\.paneLayout) private var panes
    struct Pending: Identifiable { let process: MacProcess; let force: Bool; var id: String { "\(process.pid)\(force)" } }
    @State private var sort: ProcessSort
    @State private var report: ProcessReport?
    @State private var failed = false
    // The list has stopped coming: said with its age, dimmed, and nothing in it can be quit until it's read again.
    @State private var stale = false
    @State private var lastRead: Date?
    @State private var misses = MissClock()
    @State private var pending: Pending?
    // The locked row opened to say which process it is and why it can't be quit.
    @State private var opened: Int?
    @State private var working: Int?
    @State private var note: String?
    init(first: ProcessSort, model: AppModel) { _sort = State(initialValue: first); self.model = model }

    func rows(_ by: ProcessSort) -> [MacProcess] { by == .cpu ? report?.cpu ?? [] : report?.mem ?? [] }

    // Names stay in full colour, since they're the answer to what's using the Mac; a lock says which can't be quit.
    func face(_ p: MacProcess, by: ProcessSort) -> some View {
        let cpu = String(format: "%.0f%%", p.cpu), mem = Format.memory(p.mem)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                // Whole, on two lines if need be ("Claude session — Mac Pro…" was cut folded, gate 12-09).
                Text(p.plain).font(.body.weight(.semibold)).lineLimit(2)
                ProcessLine(p: p, other: by == .cpu ? mem : "\(cpu) CPU", open: opened == p.pid)
            }
            // The lines beside it take the row's whole width (OpensInPlace), so this is only the gap.
            Color.clear.frame(width: 8, height: 1)
            if working == p.pid { ProgressView() }
            // No grey ✕ on the rows that can be quit (12-08): a dimmed ✕ that acts is what he called "confusing" on Apps
            // (Richard, 2026-11-07); the row itself asks, as before.
            else if p.locked != nil { Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Can’t be quit from here") }
            Text(by == .cpu ? cpu : mem).font(.body.weight(.medium)).monospacedDigit()
        }
        .contentShape(Rectangle())
    }
    @ViewBuilder func row(_ p: MacProcess, by: ProcessSort) -> some View {
        if p.locked != nil { Button { opened = opened == p.pid ? nil : p.pid } label: { face(p, by: by) }.buttonStyle(.plain).accessibilityIdentifier("procs.row.\(p.pid)") }
        else {
            Button { pending = Pending(process: p, force: false) } label: { face(p, by: by) }
                .buttonStyle(.plain)
                // Stale, the row takes no touch but isn't "disabled": that dimmed the rows that can be quit a second time,
                // beside locked rows dimmed once, as if some of the list were live.
                .disabled(working != nil).allowsHitTesting(!stale)
                .accessibilityHint("Asks before quitting")
                // The question hangs off the row that was tapped.
                .asks(pending?.force == true ? "\(p.plain) didn’t quit. Force it?" : "Quit \(p.plain)?", isPresented: .init(get: { pending?.process.pid == p.pid }, set: { if !$0 { pending = nil } }), presenting: pending) { q in
                    Button(q.force ? "Force Quit" : "Quit", role: .destructive) { Task { await quit(q) } }
                } message: { q in
                    Text(q.process.quitWords(force: q.force, other: by == .cpu ? Format.memory(p.mem) : String(format: "%.0f%% CPU", p.cpu)))
                }
        }
    }

    func list(_ by: ProcessSort, chooser: Bool, notes: Bool) -> some View {
        ScrollViewReader { proxy in
        List {
            // The page's name first; open flat it heads the left pane and is carried unseen in the right (PaneHeading).
            // Under the name, as on a session and a history, and carried unseen in the right pane so both stay level.
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    PaneHeading(title: "Processes", shown: !panes || by == .cpu)
                    if stale { StaleLine(lastRead: lastRead).opacity(!panes || by == .cpu ? 1 : 0).accessibilityHidden(panes && by != .cpu) }
                }
            }
                .pageNameRow(headed: !chooser && !(notes && note != nil))
            if chooser {
                Section {
                    Picker("Sort by", selection: $sort) { ForEach(ProcessSort.allCases) { Text($0.title).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden()
                }
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            }
            if notes, let note { Section { FailText(note) } }
            if chooser { Section { rowsBody(by) } } else { Section(by.title) { rowsBody(by) } }
        }
        .contentMargins(.top, 4, for: .scrollContent)
        .scrollsUnder(by == .memory && !chooser ? 1 : 0)
        .keepsPlace("processes", proxy)
        .refreshable { await load() }
        }
    }
    @ViewBuilder func rowsBody(_ by: ProcessSort) -> some View {
        if report == nil {
            if failed { AwayLabel().foregroundStyle(.secondary) }
            else { HStack { ProgressView(); Text("Connecting…").foregroundStyle(.secondary) } }
        }
        ForEach(rows(by)) { row($0, by: by).opacity(stale ? staleDim : 1).place($0.pid) }
    }

    func load() async {
        do {
            let r = try await model.api.processes()
            // A list already drawn takes the next one once the page is at rest, never mid-slide (NavTransit.atRest).
            if report != nil { await NavTransit.shared.atRest() }
            report = r; misses.hit(); failed = false; lastRead = Date()
            // The build's shot of the list three minutes old.
            if model.pose == "stale" { stale = true; lastRead = Date().addingTimeInterval(-190); return }
            if stale { withAnimation(Motion.quick) { stale = false } }
        }
        catch is CancellationError {}
        // Said only after 8 s without an answer; until then it's still connecting.
        catch { if misses.miss() { failed = report == nil; if report != nil, !stale { withAnimation(Motion.quick) { stale = true } } } }
    }

    func quit(_ p: Pending) async {
        working = p.process.pid; defer { working = nil }
        note = nil
        do {
            // Gone from the list says it quit; only a process that stayed needs a word.
            let gone = try await model.api.quitProcess(p.process, force: p.force)
            if gone { note = nil }
            else if p.force { note = "\(p.process.plain) is still running." }
            else { note = nil; pending = Pending(process: p.process, force: true) }
        } catch { note = AppModel.say(error) }
        await load()
    }

    var body: some View {
        Group {
            if panes {
                FoldSplit { list(.cpu, chooser: false, notes: true) } right: { list(.memory, chooser: false, notes: false) }
            } else {
                list(sort, chooser: true, notes: true)
            }
        }
        .holdsWhileMoving("processes")
        .background(groupedBackground.ignoresSafeArea())
        .topEdge()
        // The system's own Back: on the Duo it lays out at the top of the side strip, along the top open in portrait, and
        // the edge swipe goes with it (Apple's HIG for iPhone Duo, "Vertical controls"; Richard, 2026-11-08: "the back
        // button is retarded and not iphone duo standard"). The name is placed as every pushed page's is.
        .pushedTitle("Processes")
        .task {
            while !Task.isCancelled {
                // The list stays put while a dialog is asking about one of its rows.
                // Nor under the Mac's screen. Once a read has missed it's asked again sooner, so 8 s of misses are noticed in 8.
                if pending == nil && working == nil && !model.screenOpen { await load() }
                try? await Task.sleep(nanoseconds: lastRead != nil && !stale && !failed ? 5_000_000_000 : 3_000_000_000)
            }
        }
    }
}

// On the CPU and Memory history screens.
struct ProcessesCard: View {
    // On the CPU and Memory histories, the processes by that figure on the page itself (flatten 12-22: they were a page
    // pushed over the history): the heaviest eight, the rest under Show all. A row asks before quitting, Force after.
    let model: AppModel
    let sort: ProcessSort
    // Told once the first list (or that there is none) is in, so what is under the card comes with it.
    var landed: () -> Void = {}
    struct Pending: Identifiable { let process: MacProcess; let force: Bool; var id: String { "\(process.pid)\(force)" } }
    // The last list, shown at once the next time the page opens.
    @MainActor private static var kept: ProcessReport?
    @State private var report: ProcessReport? = ProcessesCard.kept
    @State private var failed = false
    @State private var misses = MissClock()
    @State private var all = false
    @State private var pending: Pending?
    // The locked row opened to say which process it is and why it can't be quit.
    @State private var opened: Int?
    @State private var working: Int?
    @State private var note: String?
    @State private var gone: String?
    static let shown = 8
    var rows: [MacProcess] { sort == .cpu ? report?.cpu ?? [] : report?.mem ?? [] }

    func face(_ p: MacProcess) -> some View {
        let cpu = String(format: "%.0f%%", p.cpu), mem = Format.memory(p.mem)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(p.plain).font(.body.weight(.semibold)).lineLimit(2)
                ProcessLine(p: p, other: sort == .cpu ? mem : "\(cpu) CPU", open: opened == p.pid)
            }
            // The lines beside it take the row's whole width (OpensInPlace), so this is only the gap.
            Color.clear.frame(width: 8, height: 1)
            if working == p.pid { ProgressView() }
            else if p.locked != nil { Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Can’t be quit from here") }
            Text(sort == .cpu ? cpu : mem).font(.body.weight(.medium)).monospacedDigit()
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
    @ViewBuilder func row(_ p: MacProcess) -> some View {
        if p.locked != nil { Button { opened = opened == p.pid ? nil : p.pid } label: { face(p) }.buttonStyle(.plain) }
        else {
            Button { pending = Pending(process: p, force: false) } label: { face(p) }
                .buttonStyle(.plain)
                .disabled(working != nil)
                .accessibilityHint("Asks before quitting")
                .accessibilityIdentifier("procs.row.\(p.pid)")
                .asks(pending?.force == true ? "\(p.plain) didn’t quit. Force it?" : "Quit \(p.plain)?",
                                    isPresented: .init(get: { pending?.process.pid == p.pid }, set: { if !$0 { pending = nil } }), presenting: pending) { q in
                    Button(q.force ? "Force Quit" : "Quit", role: .destructive) { Task { await quit(q) } }
                } message: { q in Text(q.process.quitWords(force: q.force, other: sort == .cpu ? Format.memory(p.mem) : String(format: "%.0f%% CPU", p.cpu))) }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // A quit that worked is said on the heading's own line, so nothing moves for it; one that didn't, under it.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(sort == .cpu ? "Using the processors" : "Using memory").font(.headline)
                Spacer(minLength: 0)
                if let gone { Text(gone).font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75).transition(.opacity) }
            }
            .padding(.bottom, 6).id("procs.said")
            if let note { FailText(note).padding(.bottom, 4) }
            if report == nil {
                if failed { AwayLabel().foregroundStyle(.secondary).padding(.vertical, 8) }
                // Eight rows' shapes at their real height, full width: the card arrived as a small pill in the middle and
                // then grew (gate A 12-23 #8).
                else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(0..<Self.shown, id: \.self) { n in
                            if n > 0 { Divider() }
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("A process").font(.body.weight(.semibold))
                                    Text("What it does on the Mac").font(.footnote)
                                }
                                Spacer(minLength: 8)
                                Text("88%").font(.body.weight(.medium))
                            }
                            .padding(.vertical, 8)
                        }
                    }
                    .redacted(reason: .placeholder).opacity(0.5)
                    .accessibilityElement(children: .ignore).accessibilityLabel("Reading the processes")
                }
            }
            // A ninth row is simply shown: "Show all 9" under eight revealed one (gate B 12-22).
            let folds = rows.count > Self.shown + 1
            let list = all || !folds ? rows : Array(rows.prefix(Self.shown))
            ForEach(Array(list.enumerated()), id: \.element.id) { n, p in
                if n > 0 { Divider() }
                row(p)
            }
            if folds {
                Divider()
                Button { withAnimation(Motion.quick) { all.toggle() } } label: {
                    HStack {
                        Text(all ? "Show fewer" : "Show all \(rows.count)").foregroundStyle(macBlue)
                        Spacer()
                        ExpandChevron(open: all)
                    }
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("procs.all")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(cardFill, in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
        .onAppear { if report != nil { landed() } }
        .task {
            while !Task.isCancelled {
                if pending == nil && working == nil && !model.screenOpen { await load() }
                // Once a minute on the history, as before the flatten (gate B 12-22: 5 s here was 12 times the reads).
                try? await Task.sleep(nanoseconds: report != nil && !failed ? 60_000_000_000 : 3_000_000_000)
            }
        }
    }
    func load() async {
        do { let r = try await model.api.processes(); misses.hit(); failed = false
            Self.kept = r
            // Drawn already (the kept list): the new one waits for a slide in flight to end (NavTransit.atRest).
            if report != nil { await NavTransit.shared.atRest() }
            // The first one is simply there; faded in, its lines were drawn over the waiting ones for a second.
            if report == nil { report = r; landed() } else if r.cpu != report?.cpu || r.mem != report?.mem { withAnimation(Motion.quick) { report = r } }
        }
        catch is CancellationError {}
        catch { if misses.miss() { failed = report == nil; landed() } }
    }
    // What happened, on the Mac's word: gone, and out of the list read after it; or still there, said so. Force Quit ended
    // in silence (gate B 12-23, second list: the row came back with no word).
    func quit(_ p: Pending) async {
        working = p.process.pid
        note = nil; gone = nil
        let name = p.process.plain
        var went = false
        do {
            if try await model.api.quitProcess(p.process, force: p.force) { went = true }
            else if p.force { note = "\(name) is still running. The Mac couldn’t end it." }
            else { pending = Pending(process: p.process, force: true) }
        } catch { note = "\(name) didn’t quit: " + (AppModel.brief(error) ?? "the Mac said no") + "." }
        await load()
        working = nil
        if went {
            let there = ((report?.cpu ?? []) + (report?.mem ?? [])).contains { $0.pid == p.process.pid && $0.start == p.process.start }
            if there { note = "The Mac says \(name) quit, but still lists it." }
            else {
                let words = "\(name) has quit"
                withAnimation(Motion.quick) { gone = words }
                Task { try? await Task.sleep(nanoseconds: 6_000_000_000); if gone == words { withAnimation(Motion.quick) { gone = nil } } }
            }
        }
        // Said at the card's top; from a row far down the list it is brought into sight.
        if went || note != nil { RowSeen.shared.show("procs.said", y: nil, after: 0.2) }
    }
}

// One Claude Code session on the Mac: what it's doing, and, for the ones this Mac keeps, its screen a tap away.
extension Status.Session {
    // The name as a word: its first letter capitalised and the rest as the Mac has it, so "build" reads "Build" and
    // "mac-dash" reads "Mac-dash", never "Mac-Dash" (designer, 2026-11-11).
    var shownName: String { appleCased(name) }
}
struct SessionRow: View {
    let session: Status.Session
    let working: Bool
    let restart: () -> Void
    @State private var confirm = false
    var tint: Color {
        if session.stuck == true || session.waiting == true { return .orange }
        switch session.status {
        // Grey, not red: a session that simply isn't running is normal, and red read as an error (designer, 2026-11-11).
        case "stopped": return Color(white: 0.55)
        case "idle": return .green
        case "starting": return .secondary
        default: return macBlue
        }
    }
    var state: String {
        if session.waiting == true { return "Waiting for you" }
        let name: String
        switch session.status {
        case "shell": name = "Running a command"
        case "stopped": return "Not running"
        case "starting": return "Starting"
        default: name = sentenceCase(session.status)
        }
        guard let at = session.updated else { return name }
        let line = "\(name) for \(Format.span(Date().timeIntervalSince1970 - at / 1000))"
        return session.stuck == true ? line + " · stuck?" : line
    }
    // Rows the Claude app runs, not this Mac, don't open here, and say so.
    var line: String { session.key == nil ? state + " · in the Claude app" : state }
    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(tint).frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.shownName).lineLimit(1)
                Text(line).font(.footnote.weight(session.waiting == true ? .semibold : .regular)).foregroundStyle(session.stuck == true || session.waiting == true ? .orange : .secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if working { ProgressView() }
            else if session.restartable == true, session.status == "stopped" {
                Button("Start", action: restart).buttonStyle(.bordered).controlSize(.small)
            } else if session.restartable == true, session.stuck == true {
                // Only a session that seems stuck has a reason to be restarted.
                Button("Restart") { confirm = true }
                    .buttonStyle(.bordered).controlSize(.small)
                    .asks("Restart \(session.shownName)?", isPresented: $confirm) {
                        Button("Restart", role: .destructive, action: restart)
                    } message: { Text(session.waiting == true ? "It will come back to the same question. To answer it, tap the session instead." : "It stops what it’s doing, then picks up the same conversation.") }
            }
        }
        .contentShape(Rectangle())
    }
    // Every session this Mac keeps has a page, running or not; a stopped one can be started from there too.
    var canOpen: Bool { session.key != nil }
}
