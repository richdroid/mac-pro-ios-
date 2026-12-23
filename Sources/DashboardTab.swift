import SwiftUI

// The Dashboard tab: a remote for the Mac's dashboard (the MacPro Console), and nothing else (Richard, 2026-11-21: "i want
// to be able to drive whats on the dashboard from my phone its supposed to be a remote control thing basically ... make
// the dashboard tab far simpler"). One screen, top to bottom: what the Mac's screen shows now, the mode it is in and
// what is taking turns, with Previous and Next; the boards as six big keys (the sixth holds the pages); then one switch
// each for the things he turns on and off: the dashboard itself, the display, the turns, the large text, Glance. Every
// press is answered in the card's own status line with what the Console said. The figures live on Status and the Mac's
// pages on Control and Status; nothing here but the remote.

struct DashboardTab: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var remote = ConsoleRemote.shared
    // Only whether Apple Music's lyrics are up on the Mac: watching the whole Music store redrew the remote on every
    // read of the song (each 2 s in a session), and the Music section below has its own.
    @ObservedObject private var lyrics = MacMusicStore.shared.lyricsUp
    var side: Side = .all
    // The Mac's status isn't kept: nothing here reads it, and held, every reading (each second) redrew the whole remote.
    init(_ s: Status, side: Side = .all) { self.side = side }
    var st: ConsoleState? { remote.state }
    var running: Bool { st?.running == true }
    // The Mac can be asked: it has been read, has the routes, and can be reached.
    var ready: Bool { remote.read && !remote.unsupported && remote.whyNot == nil && !model.stale }

    // Where the dashboard is, as the Console and the bridge last said. Never a guess.
    enum Seen { case looking, unsupported, away, off, asleep, aside, lyrics, behind, on }
    var seen: Seen {
        if remote.unsupported || remote.whyNot != nil { return .unsupported }
        if !remote.read { return .looking }
        if model.stale { return .away }
        guard let st, st.running else { return .off }
        if st.display == "asleep" { return .asleep }
        if st.screenStepAside == true { return .aside }
        // Apple Music's lyrics on the Mac's screen (the music session): the dashboard is aside on purpose.
        if lyrics.up, st.frontmost != true { return .lyrics }
        if st.frontmost == false { return .behind }
        return .on
    }
    // A switch shows what was asked for until the Console answers, then what the Console says.
    @State private var asked: [String: Bool] = [:]
    func flag(_ key: String, _ now: Bool, _ cmd: String, on: String = "on", off: String = "off") -> Binding<Bool> {
        Binding(get: { asked[key] ?? now }, set: { want in
            guard remote.busy == nil else { return }
            asked[key] = want
            remote.send(model, key, cmd, want ? on : off)
        })
    }

    var body: some View {
        Group {
            switch side {
            // Music first (flatten 12-22): the card he uses most (the speaker and the keys, December's counts) was at the
            // foot, a few screens down in open portrait.
            // The switches before the fourteen page keys (gate 12-22: they had gone under them, a scroll further).
            case .all: MacMusicSection(); now; boards; switches; pages
            // Open flat: what's on, the boards and the pages on the left; Music heading the right, the switches under it.
            // Music's card with no heading over it there, so it starts level with what's on beside it (gate 12-22).
            case .left: now; boards; pages
            case .right: MacMusicSection(headed: false); switches
            }
        }
        .task(id: side) { if side != .right { await remote.loop(model) } }
        .modifier(MacMusicLoop(on: side != .left))
        .onChange(of: remote.busy) { _, b in if b == nil { asked = [:] } }
        // Done when the Console answers yes, warn when it says no or can't be reached: once per press, on the answer.
        .haptic(.done, trigger: remote.answered) { _, _ in side != .right }
        .haptic(.warn, trigger: remote.refused) { _, _ in side != .right }
    }

    // MARK: What's on the Mac now

    var title: (name: String, symbol: String) {
        guard running, let st else { return ("The Mac’s dashboard", "rectangle.3.group") }
        let n = ConsolePlace.name(st)
        return (n.0, n.1)
    }
    // The card's one status line: the Console's answer to the last press for a few seconds, else where the dashboard is.
    var status: (say: String, color: Color, busy: Bool) {
        if remote.busy != nil { return ("Asking the Mac…", .secondary, true) }
        if let f = remote.fail { return (f.text, .red, false) }
        if let d = remote.said { return (d, .green, false) }
        if remote.quiet, ![.looking, .unsupported, .away].contains(seen) { return (Reach.shared.why.short + "…", .secondary, false) }
        switch seen {
        case .looking: return ("Looking at the Mac…", .secondary, false)
        case .unsupported: return (remote.whyNot ?? "This Mac has no dashboard to drive yet", .secondary, false)
        // With the banner above already saying the Mac can't be reached, the card doesn't say it again (later list 11-24).
        case .away: return (Notice.shows(model) ? "Where it was last seen" : Reach.shared.why.short, .secondary, false)
        case .off: return ("Not running on the Mac", .secondary, false)
        case .asleep: return ("The Mac’s display is off", .secondary, false)
        case .aside: return ("Out of the way while Screen is open", .secondary, false)
        case .lyrics: return ("Lyrics are on the Mac’s screen", .secondary, false)
        case .behind: return ("Behind another app on the Mac", .secondary, false)
        case .on: return ("On the Mac’s screen", .green, false)
        }
    }
    // The mode, in his two names for it, and what is taking turns. Only said while the dashboard runs.
    var mode: (name: String, symbol: String, say: String)? {
        // Nothing is said of the mode while the Mac can't be asked.
        guard ready, running, let st else { return nil }
        let bed = ConsolePlace.fromBed(st, pose: model.pose)
        let name = bed ? "From bed" : "At the desk", symbol = bed ? "bed.double" : "desktopcomputer"
        // The card's title already says Glance; the line says why Previous and Next are dimmed, whole in two lines folded (it
        // ended "Turn it off to step th…" there, round 1 of macpro-polish-1202).
        if st.glance == true { return (name, symbol, "Turn Glance off to step through the boards") }
        // A page up: it stays until a board is picked, and then the boards take turns if Take turns is on (the line said
        // only "Stays up" beside a lit Take turns switch, audit 2026-12-02).
        guard st.board != nil else { return (name, symbol, st.rotate == true ? "Boards take turns every \(secs) s once you pick one" : "Stays up until you pick a board") }
        let large = st.text == "room" ? ", in large text" : ""
        guard st.rotate == true else { return (name, symbol, "Staying on this board\(large)") }
        // The boards the Console says are taking turns, and its own pace (an older bridge: the phone's reckoning).
        let turns = ConsolePlace.turns(st, pose: model.pose).map(\.name)
        let every = " every \(secs) s"
        if turns.count == ConsolePlace.boards.count { return (name, symbol, "All \(turns.count) boards take turns\(every)\(large)") }
        if turns.count == 1 { return (name, symbol, "Only \(turns[0]) is in the turns\(large)") }
        return (name, symbol, "\(turns.dropLast().joined(separator: ", ")) and \(turns.last ?? "") take turns\(every)\(large)")
    }
    // Where the mode line would be, when there's no mode to say: why.
    var modeAbsent: String {
        switch seen {
        case .looking: return "Looking at the Mac…"
        case .unsupported: return remote.whyNot == nil ? "The Mac needs an update before it can be driven from here." : "The dashboard can’t be driven from here right now."
        case .away: return "The Mac can’t be asked right now."
        default: return "The dashboard isn’t running. Start it to pick boards."
        }
    }
    // Why a key or a switch can't be pressed now, said under it (HIG: a dimmed control says why, or isn't shown).
    // While the Mac can't be asked the card's own line says so (and the banner above), so nothing more covers the keys: a
    // third saying of it sat over them and hid "The room" folded (designer gate on macpro-hero-1128).
    var boardsWhy: String? {
        guard ready else { return nil }
        if !running { return "Start the dashboard above to put a board on the Mac." }
        if seen == .lyrics { return "A board would sit behind the lyrics. Turn Lyrics off in Music, or wait for the music to end." }
        return nil
    }
    // The Console's pace between boards; 45 s, its default, until it says.
    var secs: Int { st?.rotateSecs.map { $0 > 0 ? Int($0) : 45 } ?? 45 }
    // The board before or after the one up now. The Console steps through its own turns (board next|previous) and
    // restarts its timer; an older bridge without its mode gets the board the phone works out.
    func step(_ by: Int) {
        if st?.mode != nil || st?.rotating != nil { remote.send(model, by > 0 ? "next" : "previous", "board", by > 0 ? "next" : "previous"); return }
        let turns = ConsolePlace.turns(st, pose: model.pose)
        guard !turns.isEmpty else { return }
        let i = turns.firstIndex { $0.id == st?.board }
        let next = i.map { ($0 + by + turns.count) % turns.count } ?? (by > 0 ? 0 : turns.count - 1)
        remote.send(model, by > 0 ? "next" : "previous", "board", turns[next].id)
    }

    var now: some View {
        Section {
            VStack(alignment: .leading, spacing: Space.card) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: title.symbol).font(.title2.weight(.medium)).foregroundStyle(seen == .on ? macBlue : Color(white: 0.5))
                        .frame(width: 52, height: 52).background(Color(white: 0.17), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title.name).font(.title2.weight(.bold)).lineLimit(1).truncationMode(.tail).layoutPriority(1)
                        HStack(alignment: .center, spacing: 6) {
                            if status.busy { ProgressView().controlSize(.mini).frame(width: 12, height: 12) }
                            else if remote.said != nil && remote.fail == nil { Image(systemName: "checkmark.circle.fill").font(.footnote).foregroundStyle(.green).frame(width: 12, height: 12) }
                            else { Circle().fill(status.color == .secondary ? Color(white: 0.45) : status.color).frame(width: 8, height: 8).frame(width: 12, height: 12) }
                            // One line, always: it changes with every answer and poll, and a second line coming and going
                            // moved the whole page under his thumb (Richard, 11-28: "going up upon going down").
                            Text(status.say).font(.subheadline).foregroundStyle(status.color == .red ? AnyShapeStyle(Color.red) : AnyShapeStyle(.secondary))
                                .lineLimit(1).minimumScaleFactor(0.75)
                        }
                        .accessibilityIdentifier("remote.status")
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .animation(Motion.quick, value: status.say)
                // Always there, two lines held for it, so the card is one height whatever the Mac says (it came and went
                // with each moment the Mac couldn't be asked, and the page jumped).
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let m = mode {
                        Label(m.name, systemImage: m.symbol).font(.footnote.weight(.semibold)).foregroundStyle(macBlue).labelStyle(.titleAndIcon).fixedSize()
                        Text(m.say).font(.footnote).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
                    } else {
                        Text(modeAbsent).font(.footnote).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("remote.mode")
                keys
            }
            .padding(Space.card)
            .background(cardFill, in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
            .onAppear { LaunchClock.drawn("dash card") }
            .listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
        }
    }
    // Another press is waiting for the Console's answer: every other key and switch is dimmed until it comes (a press
    // then did nothing for up to 15 s, at full strength; audit 2026-12-02). The card's line says "Asking the Mac…".
    func waiting(_ key: String) -> Bool { remote.busy != nil && remote.busy != key }
    // Previous and Next while the dashboard can be seen; while it can't, the one thing that brings it back.
    @ViewBuilder var keys: some View {
        HStack(spacing: Space.gap) {
            switch seen {
            case .off:
                BigKey("Start the dashboard", "play.fill", busy: remote.busy == "show", filled: true) { remote.send(model, "show", "show") }.disabled(waiting("show"))
            case .asleep:
                BigKey("Turn the display on", "sun.max.fill", busy: remote.busy == "display", filled: true) { remote.send(model, "display", "display", "on") }.disabled(waiting("display"))
            case .behind, .aside:
                BigKey("Bring it to the front", "macwindow", busy: remote.busy == "show", filled: true) { remote.send(model, "show", "show") }.disabled(waiting("show"))
            default:
                BigKey("Previous", "chevron.left", busy: remote.busy == "previous", filled: false) { step(-1) }.disabled(waiting("previous"))
                BigKey("Next", "chevron.right", busy: remote.busy == "next", filled: false, trailingIcon: true) { step(1) }.disabled(waiting("next"))
            }
        }
        .disabled(!ready || (seen == .on && st?.glance == true) || seen == .lyrics)
    }

    // A wide key, one height everywhere on the remote; its wait is drawn in the glyph's place, so it never changes size.
    struct BigKey: View {
        let title: String, symbol: String, busy: Bool, filled: Bool
        var trailingIcon = false
        let action: () -> Void
        @Environment(\.isEnabled) private var enabled
        init(_ title: String, _ symbol: String, busy: Bool, filled: Bool, trailingIcon: Bool = false, action: @escaping () -> Void) {
            self.title = title; self.symbol = symbol; self.busy = busy; self.filled = filled; self.trailingIcon = trailingIcon; self.action = action
        }
        var glyph: some View {
            Image(systemName: symbol).font(.body.weight(.semibold)).opacity(busy ? 0 : 1)
                .overlay { if busy { ProgressView().controlSize(.small).tint(filled ? .white : macBlue) } }
                .frame(width: 22)
        }
        var body: some View {
            Button(action: action) {
                HStack(spacing: 8) {
                    if !trailingIcon { glyph }
                    Text(title).font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    if trailingIcon { glyph }
                }
                .foregroundStyle(filled ? Color.white : macBlue)
                .frame(maxWidth: .infinity).frame(height: Space.key)
                .background(filled ? macBlue : Color(white: 0.17), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .opacity(enabled ? 1 : 0.4)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel(title)
            .accessibilityIdentifier("remote." + title)
        }
    }

    // MARK: Put on the Mac

    // A board's key: its sign and name, filled while it is the one on the Mac's screen.
    func cell(_ name: String, _ symbol: String, on: Bool, busy: Bool, menu: Bool = false, lines: Int = 1, tight: Bool = false) -> some View {
        HStack(spacing: tight ? 6 : 10) {
            Image(systemName: symbol).font(.body.weight(.medium)).frame(width: tight ? 20 : 24).opacity(busy ? 0 : 1)
                .overlay { if busy { ProgressView().controlSize(.small).tint(on ? .white : macBlue) } }
                .foregroundStyle(on ? Color.white : macBlue)
            // Whole, never shrunk or cut (gate 12-22: "What's happeni…" folded): a page's long name takes a second line.
            Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(on ? Color.white : Color.primary).lineLimit(lines).minimumScaleFactor(tight ? 0.8 : 1)
                .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            // A menu, not a board: marked as the system marks one.
            if menu { Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).foregroundStyle(on ? Color.white.opacity(0.8) : Color.secondary) }
        }
        .padding(.horizontal, tight ? 8 : 14)
        .frame(maxWidth: .infinity).frame(height: Space.key)
        .background(on ? macBlue : cardFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
    }
    // The page on the Mac's screen, when it shows a page and not a board or Glance.
    var page: (id: String, name: String, symbol: String)? {
        guard running, let st, st.glance != true, st.board == nil else { return nil }
        return ConsolePlace.pages.first { $0.id == st.page }
    }
    func boardKey(_ b: (id: String, name: String, symbol: String, about: String), tight: Bool = false) -> some View {
        let on = running && st?.glance != true && st?.board == b.id
        return Button { remote.send(model, "board:" + b.id, "board", b.id) } label: { cell(b.name, b.symbol, on: on, busy: remote.busy == "board:" + b.id, tight: tight) }
            .buttonStyle(PressStyle())
            .disabled(waiting("board:" + b.id))
            .opacity(boardsOn && waiting("board:" + b.id) ? 0.4 : 1)
            .accessibilityLabel(b.name).accessibilityHint(b.about)
            .accessibilityIdentifier("board." + b.id)
            .accessibilityAddTraits(on ? .isSelected : [])
    }
    // The Console's fourteen pages as keys of their own (flatten 12-22: they were a menu behind a sixth key), two across,
    // the boards' own key (gate 12-22: one key size), the one on the Mac's screen filled as a board's is. Dimmed with the
    // boards, for the same reasons.
    var pages: some View {
        Section {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.gap), GridItem(.flexible(), spacing: Space.gap)], spacing: Space.gap) {
                ForEach(ConsolePlace.pages, id: \.id) { p in
                    let on = page?.id == p.id
                    Button { remote.send(model, "page:" + p.id, "page", p.id) } label: { cell(p.name, p.symbol, on: on, busy: remote.busy == "page:" + p.id, lines: 2) }
                        .buttonStyle(PressStyle())
                        .disabled(waiting("page:" + p.id))
                        .opacity(boardsOn && waiting("page:" + p.id) ? 0.4 : 1)
                        .accessibilityLabel(p.name)
                        .accessibilityIdentifier("page." + p.id)
                        .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .disabled(!boardsOn)
            .opacity(boardsOn ? 1 : 0.4)
            .animation(.easeOut(duration: 0.2), value: seen == .lyrics)
            .listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
        } header: { Text("Pages") }
    }
    // The six can be pressed (each still waits its turn behind a press in flight).
    var boardsOn: Bool { ready && running && seen != .lyrics }
    var boards: some View {
        Section {
            // The three across have less room round their names, so "The room" and "Tonight" are whole folded (gates A and B
            // 12-23: "The…", "Ton…").
            // Two keys over three, so no row ends in a hole and no board stands alone across the width (gate 12-22: Tonight
            // did); the long names (The machine, Playing) on the wider pair, the short ones three across.
            VStack(spacing: Space.gap) {
                let b = ConsolePlace.boards
                HStack(spacing: Space.gap) { ForEach(b.prefix(2), id: \.id) { boardKey($0) } }
                HStack(spacing: Space.gap) { ForEach(b.dropFirst(2), id: \.id) { boardKey($0, tight: true) } }
            }
            // Apple Music's lyrics cover the Mac's screen: a board put up now would sit behind them, so the six wait,
            // dimmed, until Lyrics is off (designer gate on mac-appliance-1125).
            .disabled(!boardsOn)
            .opacity(boardsOn ? 1 : 0.4)
            .animation(.easeOut(duration: 0.2), value: seen == .lyrics)
            // Why the six are dimmed, said over them, so it takes no room: as a footer it held two lines under the keys
            // even with nothing to say (and then restated the lit key), which moved the switches down and cut the
            // second row of tiles on its side (gate on macpro-1128); coming and going, it moved the page.
            .overlay {
                if let why = boardsWhy {
                    Text(why).font(.footnote.weight(.medium)).multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.85)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .padding(.horizontal, 16)
                        .transition(.opacity)
                        .accessibilityIdentifier("boards.why")
                }
            }
            .animation(.easeOut(duration: 0.2), value: boardsWhy)
            .listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
        } header: { Text("Put on the Mac") }
    }

    // MARK: The switches

    func row(_ title: String, _ note: String, _ symbol: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                // Whole in the narrowest pane (open flat at his size): short names, and a note that may take a second line.
                Text(title).fixedSize(horizontal: false, vertical: true)
                Text(note).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } icon: { Image(systemName: symbol).foregroundStyle(macBlue) }
    }
    var switches: some View {
        Section {
            Toggle(isOn: Binding(get: { asked["show"] ?? (seen == .on || (running && st?.frontmost == true)) }, set: { want in
                guard remote.busy == nil else { return }
                asked["show"] = want
                remote.send(model, "show", want ? "show" : "hide")
            })) { row("On screen", "Over other apps", "rectangle.inset.filled") }
                .disabled(!ready || waiting("show"))
                .accessibilityIdentifier("switch.show")
            Toggle(isOn: flag("display", st?.keepOn == true, "display")) { row("Display on", "Until you turn it off", "sun.max") }
                .disabled(!ready || waiting("display"))
                .accessibilityIdentifier("switch.display")
            Group {
                Toggle(isOn: flag("rotate", st?.rotate == true, "rotate")) { row("Take turns", "Every \(secs) s", "arrow.triangle.2.circlepath") }
                    .disabled(waiting("rotate"))
                    .accessibilityIdentifier("switch.rotate")
                Toggle(isOn: flag("text", st?.text == "room", "text", on: "room", off: "desk")) { row("Large text", "Across the room", "textformat.size") }
                    .disabled(waiting("text"))
                    .accessibilityIdentifier("switch.text")
                // Glance in plain words, one switch (Richard, 2026-11-21: "glance is so confusing"): its one line says what it does; the name stays the Mac's own ("Glance from Bed" in its menu).
                Toggle(isOn: flag("glance", st?.glance == true, "glance")) { row("Glance", "Time, alarm and TV in big, dim figures", "eye") }
                    .disabled(waiting("glance"))
                    .accessibilityIdentifier("switch.glance")
            }
            .disabled(!ready || !running)
            // The Mac's real display, to see for himself: the Screen, not the Console, so it never waits on the Console
            // being askable (it sat inside the section's dim with no reason given, audit 2026-12-02).
            Button { model.openScreen() } label: {
                HStack { Label("See the Mac’s screen", systemImage: "macwindow"); Spacer(minLength: 8); RowChevron() }.contentShape(Rectangle())
            }
            .accessibilityIdentifier("dash.screen")
        } header: { Text("Switches") } footer: {
            if let why = remote.whyNot { Text(why) }
            else if remote.unsupported { Text("The switches need the dashboard on the Mac, which needs an update first.") }
            else if !ready, remote.read { Text("These work once the Mac answers.") }
            else if ready && !running { Text("Take turns, Large text and Glance change the dashboard, so they work while it runs. Turn On screen on to start it.") }
        }
    }
}

// The remote's one spacing system: the card's padding, the gap between keys, a key's height.
enum Space {
    static let card: CGFloat = 16
    static let gap: CGFloat = 10
    static let key: CGFloat = 56
}

// MARK: - The Mac's pages, on Control (they were tiles and a "Drive the Mac" list on the Dashboard until 2026-11-21:
// "drive the mac stuff should be interspersed throughout the interface"). Each row says how its part stands and opens
// its page, where it is driven.
struct UpkeepSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var links = ConsoleSummary.shared.links
    @ObservedObject private var updates = ConsoleSummary.shared.updates
    @ObservedObject private var startup = ConsoleSummary.shared.startup
    @ObservedObject private var fans = ConsoleSummary.shared.fans
    @ObservedObject private var upgrade = ConsoleSummary.shared.upgrade
    let s: Status
    func row(_ title: String, _ symbol: String, _ value: String?, bad: Bool = false, page: MacPage) -> some View {
        Button { model.macPage = page } label: {
            HStack(spacing: 10) {
                Label { Text(title).foregroundStyle(Color.primary).lineLimit(1).fixedSize() } icon: { Image(systemName: symbol).foregroundStyle(macBlue) }
                Spacer(minLength: 8)
                Text(value ?? "–").font(.subheadline).foregroundStyle(bad ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                RowChevron()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("upkeep." + title)
    }
    var body: some View {
        Section {
            let bad = s.healthBad
            row("Everything", "checklist", bad.map { $0 == 0 ? "All running" : $0 == 1 ? "1 needs a look" : "\($0) need a look" }, bad: (bad ?? 0) > 0, page: .health)
            row("Fans & heat", "fan", fans.value?.fans.first.map { "\(Int($0.rpm.rounded())) rpm" }, page: .fans)
            row("Storage", "internaldrive", "\(Format.bytes(s.disk.free)) free", page: .storage)
            if let items = startup.value?.items {
                let stopped = StartupView.stopped(items.filter(\.mine)).count
                row("Startup items", "power", stopped == 0 ? "\(items.filter(\.mine).count) running" : "\(stopped) stopped", bad: stopped > 0, page: .startup)
            } else { row("Startup items", "power", nil, page: .startup) }
            if let l = links.value {
                let x = MacConsole.linkSummary(l)
                row("Connections", "point.3.connected.trianglepath.dotted", x.good ? "All up" : x.text, bad: !x.good, page: .links)
            } else { row("Connections", "point.3.connected.trianglepath.dotted", nil, page: .links) }
            if let g = upgrade.value, g.pending {
                row("Updates", "arrow.down.circle", (g.target?.version).map { "macOS \($0) waiting" } ?? "macOS waiting", page: .upgrade)
            } else if let u = updates.value {
                let waiting = (u.macos.pending ?? []).count + (u.brew?.outdated ?? []).count
                row("Updates", "arrow.down.circle", u.macos.pending == nil ? nil : waiting == 0 ? "Up to date" : "\(waiting) waiting", page: .updates)
            } else { row("Updates", "arrow.down.circle", nil, page: .updates) }
        } header: { Text("Upkeep") }
        .task { await ConsoleSummary.shared.loop(model) }
    }
}
