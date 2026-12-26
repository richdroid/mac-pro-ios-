import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// The Screen knows what's on the Mac (Richard, 2026-12-02: "it should be optimized for touch but smart"): which app is in
// front, its windows' frames and the apps that are open, from the bridge's /api/mac/windows (src/mac-windows.swift). With
// it the keys change with the app in front, the app switcher lists what's really open, and the picture can zoom to a
// window and follow it.
struct MacWindows: Decodable, Equatable {
    struct Size: Decodable, Equatable { var w: Double; var h: Double }
    struct Front: Decodable, Equatable { var name: String; var pid: Int; var bundle: String }
    struct Win: Decodable, Equatable { var pid: Int; var app: String; var x: Double; var y: Double; var w: Double; var h: Double }
    struct App: Decodable, Equatable, Identifiable {
        var name: String; var pid: Int; var bundle: String; var hidden: Bool; var front: Bool
        var id: Int { pid }
    }
    var display: Size?
    var front: Front?
    var windows: [Win] = []
    var apps: [App] = []
    enum CodingKeys: String, CodingKey { case display, front, windows, apps }
    init(display: Size?, front: Front?, windows: [Win], apps: [App]) { self.display = display; self.front = front; self.windows = windows; self.apps = apps }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        display = try? c.decodeIfPresent(Size.self, forKey: .display)
        front = try? c.decodeIfPresent(Front.self, forKey: .front)
        windows = (try? c.decodeIfPresent([Win].self, forKey: .windows)) ?? []
        apps = (try? c.decodeIfPresent([App].self, forKey: .apps)) ?? []
        // The login window (the Mac locked or its display asleep) and other faceless processes aren't an app he's in.
        if let f = front, !apps.isEmpty, !apps.contains(where: { $0.pid == f.pid }) { front = nil }
    }
    // The front app's frontmost window.
    var frontWindow: Win? { front.flatMap { f in windows.first { $0.pid == f.pid } } }
    // Apps the switcher offers: the Mac's own dashboard (it sits behind everything) is left out.
    var switchable: [App] { apps.filter { !$0.name.isEmpty && $0.bundle != "local.macpro.console" && $0.name != "MacPro Console" } }
}

// Asked every 2 s while the Screen is open and the app is in front, and at once after a switch; nothing published when
// nothing changed, so the Screen isn't rebuilt by a reading that says the same.
@MainActor final class MacFront: ObservableObject {
    @Published private(set) var now: MacWindows?
    // Terminal's windows, hidden ones too, read when the panel opens with Terminal in front.
    struct TermWin: Decodable, Equatable, Identifiable { var id: Int; var name: String; var visible: Bool }
    @Published private(set) var terminal: [TermWin] = []
    func loadTerminal(_ api: API) {
        Task { [weak self] in
            struct Answer: Decodable { var windows: [TermWin] }
            guard let d = try? await api.data("/api/mac/terminal-windows"), let a = try? JSONDecoder().decode(Answer.self, from: d) else { return }
            if a.windows != self?.terminal { self?.terminal = a.windows }
        }
    }
    private var loop: Task<Void, Never>?
    func start(_ api: API) {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            var n = 0
            while !Task.isCancelled {
                await self?.read(api)
                // Terminal's windows every third reading while it's in front, so the panel's rows are there when it opens.
                if n % 3 == 0, self?.now?.front?.bundle == "com.apple.Terminal" { self?.loadTerminal(api) }
                n += 1
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }
    func stop() { loop?.cancel(); loop = nil }
    // Soon after something that changes what's in front: twice, as a new window takes a moment to appear.
    func soon(_ api: API) {
        Task { [weak self] in
            for wait in [450_000_000, 900_000_000] as [UInt64] {
                try? await Task.sleep(nanoseconds: wait)
                await self?.read(api, fresh: true)
            }
        }
    }
    private func read(_ api: API, fresh: Bool = false) async {
        guard let d = try? await api.data("/api/mac/windows" + (fresh ? "?fresh=1" : "")),
              let w = try? JSONDecoder().decode(MacWindows.self, from: d), w.front != nil || !w.apps.isEmpty else { return }
        if w != now { now = w }
    }
}

// The keys that matter in the app in front, three of them, where the generic ones were: a terminal stops and clears, a
// browser goes back, reloads and takes an address, Finder goes back, up and looks.
enum ScreenContext: Equatable {
    case terminal, browser, finder, console, other
    init(bundle: String?) {
        switch bundle ?? "" {
        case "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty": self = .terminal
        case "com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox", "company.thebrowser.Browser", "com.brave.Browser", "com.microsoft.edgemac": self = .browser
        case "com.apple.finder": self = .finder
        // The Mac's own dashboard, full screen: nothing in it takes keys.
        case "local.macpro.console": self = .console
        default: self = .other
        }
    }
    struct Key: Equatable {
        var label: String; var icon: String?; var a11y: String; var sym: UInt32; var mods: [UInt32] = []
    }
    var keys: [Key] {
        switch self {
        // A terminal (Claude Code, the shell): stop, escape, complete, and the history up and down.
        case .terminal: [Key(label: "esc", a11y: "Escape", sym: MacKey.esc),
                         Key(label: "⌃C", a11y: "Control-C", sym: 0x63, mods: [MacKey.control]),
                         Key(label: "", icon: "arrow.right.to.line", a11y: "Tab", sym: MacKey.tab),
                         Key(label: "", icon: "arrow.up", a11y: "Up arrow", sym: MacKey.up),
                         Key(label: "", icon: "arrow.down", a11y: "Down arrow", sym: MacKey.down)]
        case .console: []
        case .browser: [Key(label: "", icon: "chevron.left", a11y: "Back", sym: 0x5b, mods: [MacKey.command]),
                        Key(label: "", icon: "arrow.clockwise", a11y: "Reload", sym: 0x72, mods: [MacKey.command]),
                        Key(label: "", icon: "character.cursor.ibeam", a11y: "Address bar", sym: 0x6c, mods: [MacKey.command])]
        case .finder: [Key(label: "", icon: "chevron.left", a11y: "Back", sym: 0x5b, mods: [MacKey.command]),
                       Key(label: "", icon: "arrow.turn.left.up", a11y: "Enclosing folder", sym: MacKey.up, mods: [MacKey.command]),
                       Key(label: "", icon: "eye", a11y: "Quick Look", sym: MacKey.space)]
        case .other: [Key(label: "esc", a11y: "Escape", sym: MacKey.esc),
                      Key(label: "", icon: "arrow.uturn.backward", a11y: "Undo", sym: 0x7a, mods: [MacKey.command]),
                      Key(label: "find", a11y: "Find", sym: 0x66, mods: [MacKey.command])]
        }
    }
}

// Where the app button is on show, for the one popover the Screen hangs its panel from.
struct PanelAnchorKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

struct PanelHeadingKey: PreferenceKey {
    static let defaultValue: [CGFloat] = []
    static func reduce(value: inout [CGFloat], nextValue: () -> [CGFloat]) { value += nextValue() }
}

// The app button's panel: the app in front and what can be done to its window, every open app one tap away, and the
// Mac's own places (Spotlight, Mission Control, the desktop, signing in). One door for all of it, a system popover over the
// button, big targets (Richard, 2026-12-02: "optimized for touch").
struct ScreenPanel: View {
    enum Action: Equatable {
        case zoomWindow, newWindow, minimise, fullScreen, closeWindow, hideRest, showAll
        case activate(MacWindows.App)
        case showTerminal(Int)
        case spotlight, missionControl, desktop, signIn
    }
    let snapshot: MacWindows?
    var terminal: [MacFront.TermWin] = []
    // The display's height less the popover's margins: taller content scrolls inside, so the panel never runs off the
    // display or over the dock (CI e093311: clipped open flat and folded).
    var width: CGFloat = 356
    var maxHeight: CGFloat = 560
    // Once a Pencil has been used the dock's Spotlight key is Write, so Spotlight comes here: one door in each state.
    var pencil = false
    let act: (Action) -> Void
    @State private var contentHeight: CGFloat = 0
    // Where each section's heading starts, so the visible part never ends on a heading with nothing under it.
    @State private var headings: [CGFloat] = []
    var frontName: String { snapshot?.front?.name ?? "The Mac" }
    var terminalInFront: Bool { snapshot?.front?.bundle == "com.apple.Terminal" }
    // The height shown: all of it when it fits; otherwise the room there is, pulled up above a heading that would
    // otherwise be the last thing seen (a heading and less than a row under it).
    var shownHeight: CGFloat {
        guard contentHeight > 0 else { return maxHeight }
        guard contentHeight > maxHeight else { return contentHeight }
        var h = maxHeight
        for y in headings.sorted(by: >) where y < h && h < y + 92 { h = y - 4 }
        return max(160, h)
    }
    var scrolls: Bool { contentHeight > shownHeight + 1 }
    var body: some View {
        ScrollView {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                .onPreferenceChange(PanelHeadingKey.self) { headings = $0 }
                .coordinateSpace(name: "panel")
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: width, height: shownHeight)
        // Where it scrolls, the foot fades, so it reads as more below rather than cut off.
        .mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .black.opacity(scrolls ? 0 : 1)], startPoint: .top, endPoint: .bottom).frame(height: 36)
            }
        }
    }
    func heading(_ t: String) -> some View {
        Text(t).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            .background(GeometryReader { g in Color.clear.preference(key: PanelHeadingKey.self, value: [g.frame(in: .named("panel")).minY]) })
    }
    var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: AppsTab.symbol(frontName)).font(.title2.weight(.semibold)).frame(width: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(frontName).font(.headline).lineLimit(1)
                    Text(snapshot?.frontWindow == nil ? "In front, no window open" : "In front").font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            // The window's actions. Zoom In fits the picture to the window (again, after a pan); Fit, on the dock, is
            // the way out, so there's one door each.
            HStack(alignment: .top, spacing: 8) {
                tile("Zoom In", "plus.magnifyingglass") { act(.zoomWindow) }.disabled(snapshot?.frontWindow == nil)
                tile("New", "plus.rectangle.on.rectangle") { act(.newWindow) }
                tile("Minimise", "minus.rectangle") { act(.minimise) }.disabled(snapshot?.frontWindow == nil)
                tile("Full Screen", "arrow.up.left.and.arrow.down.right") { act(.fullScreen) }.disabled(snapshot?.frontWindow == nil)
                tile("Close", "xmark.rectangle") { act(.closeWindow) }.disabled(snapshot?.frontWindow == nil)
            }
            // The clutter away, and the way back.
            HStack(spacing: 8) {
                capsule("Hide Others", "rectangle.on.rectangle.slash", id: "panel.hide") { act(.hideRest) }
                capsule("Show All", "rectangle.on.rectangle", id: "panel.showall") { act(.showAll) }
            }
            // Terminal's windows, hidden ones too: a session hidden by a new window or by Hide is one tap from coming back.
            if terminalInFront, !terminal.isEmpty {
                heading("Terminal windows")
                VStack(spacing: 0) {
                    ForEach(terminal) { w in
                        Button { act(.showTerminal(w.id)) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "apple.terminal").font(.subheadline).frame(width: 22)
                                Text(Self.title(w.name)).font(.subheadline).lineLimit(1).truncationMode(.tail)
                                Spacer(minLength: 0)
                                if !w.visible { Text("Hidden").font(.caption).foregroundStyle(.secondary) }
                            }
                            .frame(minHeight: 40).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("panel.term.\(w.id)")
                    }
                }
            }
            if let apps = snapshot?.switchable, !apps.isEmpty {
                heading("Open on the Mac")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 12) {
                    ForEach(apps) { a in
                        Button { act(.activate(a)) } label: {
                            VStack(spacing: 5) {
                                Image(systemName: AppsTab.symbol(a.name)).font(.system(size: 20, weight: .semibold))
                                    .frame(width: 52, height: 52)
                                    .background(Color.primary.opacity(a.front ? 0.16 : 0.07), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                                    .overlay { if a.front { RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2) } }
                                Text(a.name).font(.caption2.weight(.medium)).lineLimit(1).truncationMode(.tail)
                            }
                            .frame(maxWidth: .infinity).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(a.front ? "\(a.name), in front" : a.name)
                        .accessibilityIdentifier("panel.app.\(a.name)")
                    }
                }
            }
            heading("The Mac")
            HStack(alignment: .top, spacing: 8) {
                if pencil { tile("Spotlight", "magnifyingglass") { act(.spotlight) } }
                tile("Mission Control", "rectangle.3.group") { act(.missionControl) }
                tile("Desktop", "menubar.dock.rectangle") { act(.desktop) }
                tile("Sign In", "key.fill") { act(.signIn) }
            }
        }
        .padding(16)
        .frame(width: width)
    }
    // A Terminal title in his words: the session first, then its title; never the user name or the grid size
    // ("dot — Check Mac system and Tailscale | dot — codex — 112×36" reads "codex · Check Mac system and Tailscale").
    static func title(_ raw: String) -> String {
        var pieces = raw.components(separatedBy: " | ").map { piece -> String in
            var parts = piece.components(separatedBy: " — ")
            if parts.count > 1 { parts.removeFirst() }
            if let last = parts.last, last.range(of: #"^\d+×\d+$"#, options: .regularExpression) != nil { parts.removeLast() }
            return parts.joined(separator: " — ").trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
        pieces = pieces.map { $0.hasPrefix("-") ? String($0.dropFirst()) : $0 }
        guard let process = pieces.last else { return "Window" }
        let rest = pieces.dropLast().joined(separator: " · ")
        return rest.isEmpty ? process : "\(process) · \(rest)"
    }
    func capsule(_ label: String, _ icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: icon).font(.footnote.weight(.semibold)).lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered).buttonBorderShape(.capsule)
        .accessibilityIdentifier(id)
    }
    func tile(_ label: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text(label).font(.caption2.weight(.medium)).lineLimit(2).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 26, alignment: .top)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier("panel.\(label)")
    }
}

#if canImport(UIKit)
// The field Scribble writes into while the Pencil writes on the Mac (the Write key): each word goes to the Mac as typed
// keys and the field is emptied, so what's on the Mac is the only copy. No keyboard comes up for it.
final class ScribbleField: UITextField {
    var onText: ((String) -> Void)?
    override init(frame: CGRect) {
        super.init(frame: frame)
        inputView = UIView(frame: .zero)
        autocorrectionType = .no; autocapitalizationType = .none; spellCheckingType = .no; smartQuotesType = .no
        inputAssistantItem.leadingBarButtonGroups = []; inputAssistantItem.trailingBarButtonGroups = []
        addTarget(self, action: #selector(changed), for: .editingChanged)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func changed() {
        guard markedTextRange == nil, let t = text, !t.isEmpty else { return }
        onText?(t)
        text = ""
    }
}
#endif
