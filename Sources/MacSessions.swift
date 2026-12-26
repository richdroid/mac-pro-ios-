import SwiftUI

// One numbered choice in a menu the session is showing, such as "❯ 1. Yes".
struct TermOption: Identifiable, Equatable { let number: Int; let text: String; let current: Bool; var id: Int { number } }

// The last screen each session showed, so its page slides in with the text already there rather than a spinner.
// Filled while the Claude tab is open and by each page as it reads.
@MainActor
enum TermCache {
    static var screens: [String: API.Term] = [:]
    // What's typed in a session's box, and whether it had the keyboard as the page went: a turn or fold
    // page may be made anew on the turn, so it takes
    // both back rather than losing his half-typed message and the keyboard (the session-turn film).
    static var drafts: [String: String] = [:]
    static var leftTyping: (key: String, at: Date)?
    // A message each session may or may not have got: sent, and no word back.
    static var unheard: [String: String] = [:]
    static func warm(_ api: API, _ keys: [String]) async {
        for k in keys where !Task.isCancelled {
            if let t = try? await api.termScreen(k) { screens[k] = t }
        }
    }
    // Before a push asked for from elsewhere: a short wait for the text, then the page goes regardless.
    static func warm(_ api: API, _ key: String, within seconds: Double) async {
        guard screens[key] == nil else { return }
        // Not cancelled when the wait runs out: the text still lands in the cache for the page to pick up.
        let fetch = Task { await warm(api, [key]) }
        await withTaskGroup(of: Void.self) { g in
            g.addTask { await fetch.value }
            g.addTask { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
            await g.next()
            g.cancelAll()
        }
    }
}

// A kept session's own screen, to answer whatever it's waiting on from here: its menu's choices as buttons, keys for
// anything else, and a box to tell it something.
struct SessionTerminal: View {
    // Held, not watched: the page redraws for its own session's entry (sessions), never for a reading.
    let model: AppModel
    @ObservedObject private var sessions: SessionStore
    @Environment(\.paneLayout) private var panes
    let session: Status.Session
    @State private var text: String
    @State private var running: Bool
    @State private var loaded: Bool
    init(session: Status.Session, model: AppModel) {
        self.session = session
        self.model = model
        _sessions = ObservedObject(wrappedValue: model.sessionStore)
        let kept = TermCache.screens[session.key ?? session.name]
        _text = State(initialValue: kept?.text ?? "")
        _running = State(initialValue: kept?.running ?? true)
        _loaded = State(initialValue: kept != nil)
        _message = State(initialValue: TermCache.drafts[session.key ?? session.name] ?? "")
        _maybeSent = State(initialValue: TermCache.unheard[session.key ?? session.name])
    }
    @State private var message = ""
    @FocusState private var typing: Bool
    @State private var misses = MissClock()
    // The note says why nothing has come yet, and goes when it does.
    @State private var unheard = false
    @State private var note: String?
    // A send that didn't reach the session: said until the next one that does, with what was typed put back in the box.
    @State private var sendFailed: String?
    // A message the Mac may have typed: its answer never came. Kept, and said, but not put back in the box, where one press
    // of Send typed it into the session a second time (12-23). He looks at the screen above, and puts it back if it isn't there.
    @State private var maybeSent: String?
    func maybe(_ t: String?) { TermCache.unheard[key] = t; withAnimation(Motion.quick) { maybeSent = t } }
    // The screen has stopped coming (8 s of misses): how old it is, and nothing typed or pressed against it.
    @State private var stale = false
    @State private var lastRead: Date?
    @State private var sends = 0
    @State private var width: CGFloat = 0
    @State private var starting = false
    // Following the newest line, unless scrolled back to read what came before.
    @State private var following = true
    // Where the screen starts in its column (under the name and the "Waiting for you" chip), so the choices across the fold
    // start level with it.
    @State private var screenTop: CGFloat = 0
    // The posture's layout as last read at rest: the fold is read in the page's own space, which moves as the page slides
    // off, so it's held while a push or pop is in flight (NavTransit).
    @State private var heldMode: SessionFoldLayout.Mode?
    // The kind of layout last drawn (one column, stacked, panes): a change of kind is never glided (below).
    @State private var drawnKind = 0
    // Glyphs short enough for a sixth of the folded width, each with its full name for VoiceOver.
    static let keys: [(String, String, String)] = [("esc", "esc", "Escape"), ("enter", "⏎", "Enter"), ("up", "↑", "Up"), ("down", "↓", "Down"), ("left", "←", "Left"), ("right", "→", "Right"),
                                                   ("1", "1", "1"), ("2", "2", "2"), ("3", "3", "3"), ("tab", "⇥", "Tab"), ("shift-tab", "⇧⇥", "Shift Tab"), ("ctrl-c", "⌃C", "Control C")]
    var key: String { session.key ?? session.name }
    // The latest the Mac has said about this session, rather than what it was when the page opened.
    var current: Status.Session { sessions.sessions.first { $0.key == session.key } ?? session }

    // A numbered menu at the foot of the screen, with the ❯ marking the highlighted choice. Only the last few lines are
    // read, so a list from earlier in the conversation never turns into buttons.
    static let optionLine = try? NSRegularExpression(pattern: #"^\s*(❯|>)?\s*(\d{1,2})[.)]\s+(.+?)\s*$"#)
    static func options(in text: String) -> [TermOption] {
        guard let r = optionLine else { return [] }
        let tail = text.split(separator: "\n", omittingEmptySubsequences: false).suffix(14).map(String.init)
        var group: [TermOption] = [], best: [TermOption] = []
        for line in tail {
            guard let m = r.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let numR = Range(m.range(at: 2), in: line), let textR = Range(m.range(at: 3), in: line), let n = Int(line[numR]) else {
                // Description lines under a choice are indented; anything else that isn't blank ends the menu.
                if !line.trimmingCharacters(in: .whitespaces).isEmpty, !line.hasPrefix("     ") { if group.count >= 2 { best = group }; group = [] }
                continue
            }
            let marked = m.range(at: 1).location != NSNotFound
            if n == 1 { if group.count >= 2 { best = group }; group = [] }
            if n == (group.last?.number ?? 0) + 1 { group.append(TermOption(number: n, text: String(line[textR]), current: marked)) } else { group = [] }
        }
        if group.count >= 2 { best = group }
        // Claude Code marks its highlighted choice; a numbered list without one is just text.
        return best.contains { $0.current } ? best : []
    }
    var options: [TermOption] { Self.options(in: text) }
    var waiting: Bool { current.waiting == true || !options.isEmpty }

    func show(_ t: API.Term) {
        TermCache.screens[key] = t
        // The first text lands already in place, at the foot, with nothing rising into it.
        var first = Transaction(); first.disablesAnimations = !loaded
        withTransaction(first) {
            running = t.running ?? true
            if let s = t.text, s != text { text = s }
            loaded = true
        }
    }
    func load() async {
        do {
            let t = try await model.api.termScreen(key)
            // A screen already drawn (TermCache) takes its next lines once the page is at rest, never mid-slide.
            if loaded { await NavTransit.shared.atRest() }
            show(t); misses.hit(); lastRead = Date()
            // The build's shots: the screen two minutes old, and a message that didn't get through, back in the box.
            if model.pose == "sessionstale" { stale = true; lastRead = Date().addingTimeInterval(-130); return }
            if model.pose == "sessionfail", sendFailed == nil { message = "run the tests again and tell me what fails"; sendFailed = "Not sent: \(Phrase.macAway) Your message is back in the box." }
            if stale { withAnimation(Motion.quick) { stale = false } }
            // The note goes as it came, in one move (its capsule slides up from the foot): cut here, where every other
            // change of it is animated.
            if unheard { unheard = false; withAnimation(Motion.quick) { note = nil } }
        }
        catch is CancellationError {}
        catch is DecodingError { misses.hit() }
        // Only after 8 s without an answer (MissClock): one missed screen said it at once.
        catch {
            guard misses.miss() else { return }
            if loaded { if !stale { withAnimation(Motion.quick) { stale = true } } } else { unheard = true; withAnimation(Motion.quick) { note = Reach.shared.why.words } }
        }
    }
    // One after another, in the order pressed: ↓ then Enter must never reach the Mac as Enter then ↓.
    @State private var queue: Task<Void, Never>?
    // `restore` is a message from the box: if it doesn't reach the session it goes back in the box (ahead of anything
    // typed since), and the failure stays said until a send gets through. It was cleared as it was sent and the note
    // went after 3 s, so a long instruction typed at work was simply gone (audit, 2026-11-10).
    func send(_ body: [String: Any], restore: String? = nil) {
        sends += 1
        let before = queue
        queue = Task {
            await before?.value
            do {
                show(try await model.api.termSend(key, body)); lastRead = Date()
                if sendFailed != nil { withAnimation(Motion.quick) { sendFailed = nil } }
            } catch where MacReply.unheard(error) {
                if let restore { maybe(maybeSent.map { $0 + "\n" + restore } ?? restore) }
                else { withAnimation(Motion.quick) { sendFailed = "No answer from the Mac, so that key may have been pressed. Look before pressing it again." } }
            } catch {
                if let restore { message = message.isEmpty ? restore : restore + "\n" + message }
                let why = AppModel.say(error)
                withAnimation(Motion.quick) { sendFailed = restore != nil ? "Not sent: \(why) Your message is back in the box." : why }
            }
        }
    }
    func start() {
        guard let k = session.key else { return }
        starting = true
        Task {
            do { if !(try await model.api.restartSession(k)) { withAnimation(Motion.quick) { note = "It will start when the Mac can reach Claude." } } }
            catch { withAnimation(Motion.quick) { note = AppModel.say(error) } }
            starting = false
            await load()
        }
    }
    var screen: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // Claude's ⏺ comes out as a blue emoji on iOS (film land-message): the plain dot instead.
                Text(text.isEmpty ? " " : text.replacingOccurrences(of: "⏺", with: "●"))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Color(white: 0.92))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                Color.clear.frame(height: 1).id("end")
            }
            .defaultScrollAnchor(.bottom)
            .onScrollGeometryChange(for: Bool.self) { g in g.contentOffset.y + g.containerSize.height >= g.contentSize.height - 60 } action: { _, atEnd in following = atEnd }
            .background(Color(white: 0.05), in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: cardRadius, style: .continuous).strokeBorder(.white.opacity(0.08)) }
            .clipShape(RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
            .overlay {
                if !loaded { ProgressView() }
                else if !running {
                    ContentUnavailableView {
                        Label("Not running", systemImage: "moon.zzz")
                    } description: {
                        Text("The Mac starts it again within two minutes.")
                    } actions: {
                        Button(action: start) { if starting { ProgressView() } else { Text("Start now") } }
                            .buttonStyle(.borderedProminent).disabled(starting)
                    }
                }
            }
            // A failure shows at the foot of the screen, right above the keys and the box that caused it.
            .overlay(alignment: .bottom) {
                if let note {
                    Text(note).font(.footnote.weight(.semibold)).foregroundStyle(.white).multilineTextAlignment(.center)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .glassEffect(.regular.tint(.red.opacity(0.35)), in: Capsule())
                        .padding(.bottom, 10).padding(.horizontal, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .task(id: note) { try? await Task.sleep(nanoseconds: 3_000_000_000); withAnimation(Motion.quick) { self.note = nil } }
                }
            }
            // Only new lines glide; the first text is laid out at the foot by the anchor alone.
            .onChange(of: text) { old, _ in if following, !old.isEmpty { withAnimation(Motion.fade) { proxy.scrollTo("end", anchor: .bottom) } } }
        }
    }
    // The menu's own choices, big enough to hit without reading the screen. A tap types the number, which picks it.
    var choices: some View {
        VStack(spacing: 6) {
            ForEach(options) { o in
                Button { send(["text": "\(o.number)", "enter": false]) } label: {
                    HStack(spacing: 12) {
                        Text("\(o.number)").font(.subheadline.weight(.bold)).monospacedDigit()
                            .frame(width: 26, height: 26).background(.white.opacity(o.current ? 0.22 : 0.1), in: Circle())
                        Text(o.text).font(.body.weight(o.current ? .semibold : .regular)).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(.white)
                    .padding(.leading, 10).padding(.trailing, 16).frame(minHeight: 46)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassEffect(o.current ? .regular.tint(macBlue.opacity(0.45)).interactive() : .regular.interactive(), in: Capsule())
                .accessibilityLabel("Choose \(o.number), \(o.text)")
            }
        }
        .disabled(stale).opacity(stale ? staleDim : 1)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }
    func glyph(_ k: String, _ label: String) -> Text {
        let tab = Image(systemName: "arrow.right.to.line")
        switch k {
        case "tab": return Text(tab)
        case "shift-tab": return Text("\(Image(systemName: "shift"))\(tab)")
        default: return Text(label)
        }
    }
    func keyButton(_ k: String, _ label: String, _ name: String) -> some View {
        Button { send(["key": k]) } label: {
            // One fixed size for every glyph. The font's own ⇥ is drawn small, so Tab is the symbol in both keys, and Shift
            // beside it is the symbol too, so ⇧⇥ is drawn at the same size as ⇥.
            glyph(k, label).lineLimit(1).fixedSize().frame(maxWidth: .infinity)
        }
        .font(.system(size: 15, weight: .semibold))
        .buttonStyle(.bordered)
        .tint(k == "ctrl-c" ? .red : nil)
        .accessibilityLabel(name)
    }
    // Every key in view at once, as few rows as fit: twelve across, six, or four, the keys flexing to the column's width
    // so they sit flush with the answers above and the box below (designer gate, 2026-11-19: a fixed two-row grid ran
    // 16 pt wider than the box folded upright, and past a narrow pane under the rail on its side).
    var keyRows: some View {
        // How many across is chosen from the column's measured width, not by ViewThatFits: the bordered keys' smallest
        // width (about 54 pt for "esc") let a twelve-across grid overhang the column by 8 pt, and the whole controls stack
        // shifted right off the terminal's edges (designer gates 4 and 5, 2026-11-19). 56 pt a key leaves no overhang.
        // The column is measured by an empty full-width line above the keys, never by the grid itself: a grid that
        // overhung read its own overhang as room and kept six across folded on first open (designer gate 6).
        VStack(spacing: 0) {
            Color.clear.frame(height: 0).frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            keyGrid(width >= 12 * 56 + 66 ? 12 : width >= 6 * 56 + 30 ? 6 : 4)
                .frame(maxWidth: .infinity)
        }
    }
    func keyGrid(_ across: Int) -> some View {
        let rows = stride(from: 0, to: Self.keys.count, by: across).map { Array(Self.keys[$0..<min($0 + across, Self.keys.count)]) }
        return Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            ForEach(rows.indices, id: \.self) { r in
                GridRow { ForEach(rows[r], id: \.0) { keyButton($0.0, $0.1, $0.2) } }
            }
        }
    }
    var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            // Short where the column is narrow (a pane folded on its side), so the placeholder is never cut.
            TextField(width > 0 && width < 300 ? "Message" : "Message the session", text: $message, axis: .vertical)
                .lineLimit(1...5)
                .focused($typing)
                .onChange(of: message) { _, m in TermCache.drafts[key] = m.isEmpty ? nil : m }
                // Made anew on a turn with the keyboard up: the keyboard comes back with the box. Only straight after (a
                // page left by Back and opened again later starts without it).
                .onAppear {
                    if let t = TermCache.leftTyping, t.key == key, Date().timeIntervalSince(t.at) < 2 { typing = true }
                    TermCache.leftTyping = nil
                }
                .onDisappear { if typing { TermCache.leftTyping = (key, Date()) } }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .accessibilityIdentifier("session.message")
                // The whole box takes the tap, not only its line of text: under the text, so a tap in that still places the cursor.
                .background { RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(white: 0.15)).onTapGesture { typing = true } }
            Button {
                let m = message; message = ""
                send(["text": m], restore: m)
            } label: {
                Image(systemName: "arrow.up").font(.body.weight(.bold)).frame(width: 40, height: 40)
                    .background(macBlue, in: Circle()).foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            // Not against a screen that has stopped coming: the box still takes what's typed, to send once it's back.
            .disabled(message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || stale)
            .opacity(message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || stale ? 0.4 : 1)
            .accessibilityLabel("Send")
        }
    }
    // Under the title: what the session wants, in the same orange as its row on the Claude tab.
    @ViewBuilder var stateChip: some View {
        if waiting {
            HStack(spacing: 6) {
                Circle().fill(Color.orange).frame(width: 8, height: 8)
                Text("Waiting for you").font(.footnote.weight(.semibold)).foregroundStyle(.orange)
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Color.orange.opacity(0.16), in: Capsule())
            .frame(maxWidth: .infinity, alignment: .leading)
            .transition(.opacity)
        }
    }
    // The page's two halves: the screen (with what the session wants under the title), and the controls, which read from
    // the foot up: the box, the keys, then the menu's choices.
    // `titleLead`: what puts the name 20 pt from the display's edge, on the tabs' title line, whatever the column's own
    // margin (12 in one column, 14 in a pane put it at 13 to 15; designer gate, 2026-11-19). The screen keeps its width.
    func terminalColumn(titleLead: CGFloat) -> some View {
        VStack(spacing: 8) {
            // The name heads the screen's column (its pane open flat), as on every pushed page.
            PaneHeading(title: session.name).padding(.leading, titleLead)
            stateChip.opacity(stale ? staleDim : 1)
            if stale { StaleLine(lastRead: lastRead) }
            screen.opacity(stale ? staleDim : 1).onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("termcol")).minY } action: { screenTop = $0 }
        }
        .coordinateSpace(.named("termcol"))
    }
    // The menu's choices at the top, level with the screen's top beside it (under the chip, which only the screen's side
    // has), the keys and the box at the foot. In one column the space between is nothing, so they sit together as before.
    func controls(lead: CGFloat) -> some View {
        VStack(spacing: 8) {
            if !options.isEmpty { choices }
            Spacer(minLength: 0)
            keyRows.disabled(stale).opacity(stale ? staleDim : 1)
            if let t = maybeSent {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("No answer from the Mac, so this may have been sent. Look above before sending it again.").font(.footnote.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                        Text(t).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                        Button("Put It Back in the Box") { message = message.isEmpty ? t : t + "\n" + message; maybe(nil) }
                            .font(.footnote.weight(.semibold)).foregroundStyle(macBlue).buttonStyle(.plain).frame(minHeight: 36)
                            .accessibilityIdentifier("session.putback")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button { maybe(nil) } label: {
                        Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(.white).frame(width: 44, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Dismiss").accessibilityIdentifier("session.maybe.dismiss")
                }
                .padding(.leading, 6)
                .transition(.opacity)
            }
            // A send that failed, said in the layout above the box its text went back to, never over the session's own
            // lines (it stays until a send gets through, and laid over the screen it hid the menu being answered;
            // designer, 2026-11-10). One ✕ puts it away.
            if let f = sendFailed {
                HStack(alignment: .top, spacing: 8) {
                    Text(f).font(.footnote.weight(.medium)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { withAnimation(Motion.quick) { sendFailed = nil } } label: {
                        Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(.white).frame(width: 44, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Dismiss")
                }
                .padding(.leading, 6)
                .transition(.opacity)
            }
            composer
        }
        .padding(.top, lead)
    }
    // Where the fold runs, in this view's own space, read as the Screen reads it. Only for the build's shots, the Screen's
    // made-up laptop posture applies here too (-screenPosture laptop), since the simulator can't fold upright.
    func arrangement(_ g: GeometryProxy) -> SessionFoldLayout.Mode {
        let w = g.size.width, h = g.size.height
        if UserDefaults.standard.string(forKey: "screenPosture") == "laptop", h >= 600, h > w {
            let y = (h * 0.478).rounded(); return .stacked(above: y, below: y + 40)
        }
        #if os(iOS)
        if #available(iOS 27.1, *) {
            // Partly open: the crease across (laptop) stacks the screen above it and the controls below; down the middle
            // (book) it's one page each, nothing across the fold.
            if let c = g.reservedRegions(kind: .division).first?.frame {
                return c.width >= c.height ? .stacked(above: c.minY, below: c.maxY) : .panes(seam: c.midX, gutter: min(max(24, c.width / 2 + 4), 40))
            }
            if panes {
                let crease = g.reservedRegions(kind: .division, options: .includeInactive).first?.frame
                return .panes(seam: min(max(crease?.midX ?? w / 2, w * 0.3), w * 0.7), gutter: min(max(24, (crease?.width ?? 0) / 2 + 4), 40))
            }
            if onItsSide(w) { return .panes(seam: ((w - Self.rail(g)) * 0.5).rounded(), gutter: 12) }
            return .column
        }
        if onItsSide(w) { return .panes(seam: ((w - Self.rail(g)) * 0.5).rounded(), gutter: 12) }
        #endif
        return panes ? .panes(seam: w / 2, gutter: 24) : .column
    }
    // Folded and turned on its side: a short, wide page. One column there gave the controls the foot and left the screen
    // a few lines over them (fewer still with the keyboard up), so the screen takes the left and the controls the right,
    // as open flat. Judged from the window, not this page, whose height the keyboard takes: open upright with the
    // keyboard up is shorter than it is wide too, and stays one column.
    // Folded on its side the tab rail stands over the page's trailing strip without taking it from the page's safe area,
    // and the keys and the box ran under it (designer gate, 2026-11-19): how much of this page it covers, from the window.
    // Only what overlaps the page counts: the page's own safe area already leaves out a rail that takes part in it (adding
    // the trailing safe area again, and taking the widest tab-bar container rather than the rail's own edge, left the
    // right pane about 90 pt short of the rail; designer gate 4, 2026-11-19). The innermost edge found wins.
    static func rail(_ g: GeometryProxy) -> CGFloat {
        #if os(iOS)
        guard let win = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return 0 }
        let page = g.frame(in: .global)
        var edge: CGFloat?
        func look(_ v: UIView) {
            guard !v.isHidden, v.alpha > 0.01 else { return }
            let name = String(describing: type(of: v))
            if v is UITabBar || name.contains("TabBar") || name.contains("TabSidebar") {
                let f = v.convert(v.bounds, to: win)
                // Upright along the trailing edge: the rail, not the bar along the foot.
                if f.height > f.width * 2, f.width < 160, f.midX > win.bounds.midX { edge = max(edge ?? f.minX, f.minX) }
            }
            v.subviews.forEach(look)
        }
        look(win)
        guard let edge else { return 0 }
        return min(max(page.maxX - edge, 0), page.width / 3)
        #else
        return 0
        #endif
    }
    func onItsSide(_ w: CGFloat) -> Bool {
        #if os(iOS)
        guard let win = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first?.bounds.size else { return false }
        // 500, not 560: kept as it was laid out beside the side strip.
        return win.width > win.height && w >= 500
        #else
        return false
        #endif
    }
    var body: some View {
        // A page of its own, pushed like any other, so Back is where the system puts it, on the side on the Duo.
        // Open flat in landscape the screen is the left pane and the controls the right, as FoldSplit lays other pages;
        // folded or open in portrait it's one column; partly open it keeps to either side of the crease. One layout for
        // all of them, so the box is the same view through every change of posture, with its text and focus.
        GeometryReader { g in
            let live = arrangement(g)
            let mode = NavTransit.shared.inFlight ? (heldMode ?? live) : live
            SessionFoldLayout(mode: mode, trail: onItsSide(g.size.width) && !panes ? Self.rail(g) : 0) {
                terminalColumn(titleLead: { if case .panes = mode { return 20 - SessionFoldLayout.outer } else { return 20 - SessionFoldLayout.side } }())
                controls(lead: { if case .panes = mode { return screenTop } else { return 0 } }())
            }
            // The parts move to their new places in the Screen's own spring as the hinge moves.
            // Only within one kind (the crease moving): between one column and two panes the parts glided across each
            // other, the answers drawn over the terminal card for a moment as the page turned (designer gate 4,
            // 2026-11-19). A change of kind lands in place, under the system's own turn.
            .animation(mode.kind == drawnKind ? RemoteScreenView.posture : nil, value: mode)
            .onChange(of: mode.kind, initial: true) { _, k in drawnKind = k }
            .onChange(of: live, initial: true) { _, m in if !NavTransit.shared.moving() { heldMode = m } }
            // Heard as the move ends (NavTransit is watched by no view).
            .onReceive(NotificationCenter.default.publisher(for: NavTransit.ended)) { _ in heldMode = live }
        }
        .holdsWhileMoving("session")
        .animation(Motion.fade, value: options)
        .animation(Motion.fade, value: waiting)
        .background(Color.black.ignoresSafeArea())
        // The system's own Back: on the Duo it lays out at the top of the side strip, along the top open in portrait, and
        // the edge swipe goes with it (Apple's HIG for iPhone Duo, "Vertical controls"; Richard, 2026-11-08: "the back
        // button is retarded and not iphone duo standard"). The name is placed as every pushed page's is.
        .pushedTitle(session.name)
        .preferredColorScheme(.dark)
        .haptic(.tap, trigger: sends)
        .taskInFront {
            while !Task.isCancelled {
                // Not under the Mac's screen, which has the link to itself while it's open.
                if !model.screenOpen { await load() }
                try? await Task.sleep(nanoseconds: 1_200_000_000)
            }
        }
    }
}

// The session page's two parts, the screen and the controls, placed for the posture: one column (the controls at the
// foot, the screen taking the rest), stacked either side of a crease across, or a pane each side of the hinge. The same
// two children in every mode, so nothing in them is made anew when the Duo folds.
struct SessionFoldLayout: Layout {
    enum Mode: Equatable {
        case column, stacked(above: CGFloat, below: CGFloat), panes(seam: CGFloat, gutter: CGFloat)
        var kind: Int { switch self { case .column: 0; case .stacked: 1; case .panes: 2 } }
    }
    var mode: Mode
    // Folded on its side, the width the tab rail covers at the trailing edge: the right pane stops short of it.
    var trail: CGFloat = 0
    // The page's own margins: the sides, the foot, the gap between the parts, and the display's bare outer edge open
    // flat, where the left pane gets the same air FoldSplit gives it.
    static let side: CGFloat = 12, foot: CGFloat = 8, gap: CGFloat = 8, outer: CGFloat = 14
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let w = b.width, h = b.height, inner = max(w - Self.side * 2, 0)
        var screen = CGRect.zero, controls = CGRect.zero
        // The controls at the foot, as tall as they ask (the box grows as it's typed in), the screen above them.
        func column() {
            let want = min(subviews[1].sizeThatFits(ProposedViewSize(width: inner, height: nil)).height, max(h - Self.foot, 0))
            controls = CGRect(x: Self.side, y: h - Self.foot - want, width: inner, height: want)
            screen = CGRect(x: Self.side, y: 0, width: inner, height: max(controls.minY - Self.gap, 0))
        }
        switch mode {
        case .column: column()
        case .stacked(let above, let below):
            // Below the crease the controls sit at the foot, the choices nearest it. When the system keyboard leaves too
            // little room there, they ride above it instead, as in one column.
            let room = h - Self.foot - below - Self.gap
            if room >= subviews[1].sizeThatFits(ProposedViewSize(width: inner, height: nil)).height {
                screen = CGRect(x: Self.side, y: 0, width: inner, height: max(above - Self.gap, 0))
                controls = CGRect(x: Self.side, y: below + Self.gap, width: inner, height: room)
            } else { column() }
        case .panes(let seam, let gutter):
            screen = CGRect(x: Self.outer, y: 0, width: max(seam - gutter - Self.outer, 0), height: max(h - Self.foot, 0))
            controls = CGRect(x: seam + gutter, y: 0, width: max(w - trail - seam - gutter - Self.side, 0), height: max(h - Self.foot, 0))
        }
        subviews[0].place(at: CGPoint(x: b.minX + screen.minX, y: b.minY + screen.minY), proposal: ProposedViewSize(screen.size))
        subviews[1].place(at: CGPoint(x: b.minX + controls.minX, y: b.minY + controls.minY), proposal: ProposedViewSize(controls.size))
    }
}
