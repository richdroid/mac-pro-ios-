import SwiftUI

// Run the TV from the phone, wherever the phone is: everything here goes through the Mac, over Tailscale.
struct ManageState: Decodable {
    struct App: Decodable, Identifiable {
        let pkg: String, name: String
        let removable: Bool, hasIcon: Bool
        var wide: Bool?
        var row: String?
        var id: String { pkg }
    }
    var settings: [String: Double]
    var volume: Int?
    var volumeMax: Int?
    var apps: [App]
    var canArrange: Bool
}
@MainActor
final class ManageStore: ObservableObject {
    @Published var state: ManageState?
    @Published var failed = false
    // A change made while a reading was on its way: that reading is from before it, and doesn't land over it.
    private var edits = 0
    func load() async {
        let asked = edits
        guard let d = await TVBridge.data(TVBridge.url("/api/tv/manage"), timeout: 15), let s = try? JSONDecoder().decode(ManageState.self, from: d) else { failed = state == nil; return }
        failed = false
        if state == nil || edits == asked { state = s }
    }
    // The build's failed setting ("-press setting@8").
    static let pressSetting = Notification.Name("tv.press.setting")
    func set(_ key: String, _ value: Double) {
        let was = state?.settings[key]
        state?.settings[key] = value
        send("setting", ["key": key, "value": value], Undo(slot: key, was: { [weak self] in self?.state?.settings[key] = was }, now: { [weak self] in self?.state?.settings[key] = value }))
    }
    // The apps' list as he has just changed it.
    func setApps(_ apps: [ManageState.App]?, _ path: String, _ body: [String: Any], failed words: String? = nil, then: (() async -> Void)? = nil) {
        let was = state?.apps
        if let apps { state?.apps = apps }
        send(path, body, Undo(slot: "apps", was: { [weak self] in if let was { self?.state?.apps = was } }, now: { [weak self] in if let apps { self?.state?.apps = apps } }), failed: words, then: then)
    }
    // What a change shows ahead of the TV, and the way back. One slot per control: when a change fails, the control goes
    // back to the last value the TV did get, unless a newer change of the same control is still on its way. Put back here
    // rather than by reading the TV again: with the Mac out of reach that read fails too, and the switch kept a value the TV
    // never had (audit 12-22, item 12).
    struct Undo { let slot: String, was: () -> Void, now: () -> Void }
    private var back: [String: () -> Void] = [:]
    private var waiting: [String: Int] = [:]
    private var outstanding = 0
    // A change failed while a newer one was on its way: read once they have all been answered. The apps' list is one slot,
    // so the newer change's list can still have the failed one's in it.
    private var reread = false
    // One change at a time, in the order made, so an older one can never land after a newer one.
    private var queue: Task<Void, Never>?
    func send(_ path: String, _ body: [String: Any], _ undo: Undo? = nil, failed words: String? = nil, then: (() async -> Void)? = nil) {
        let before = queue
        if let undo {
            edits += 1
            if waiting[undo.slot, default: 0] == 0 { back[undo.slot] = undo.was }
            waiting[undo.slot, default: 0] += 1
        }
        outstanding += 1
        queue = Task {
            await before?.value
            var ok = true
            do { try await TVBridge.post(path, body) } catch { ok = false }
            outstanding -= 1
            if let undo {
                waiting[undo.slot, default: 1] -= 1
                if ok { back[undo.slot] = undo.now }
                else if waiting[undo.slot] == 0 { withAnimation(.snappy) { back[undo.slot]?() } }
            }
            if ok { await then?() }
            else {
                // No alert with only an OK in it: what changed goes back, with the buzz for no and a few words.
                Haptic.fire(.fail)
                TVModel.current?.say(words ?? "The TV didn’t get that")
                reread = true
            }
            // Not over a newer change still on its way: read now, the TV would still have the value from before it.
            if reread, outstanding == 0 { reread = false; await load() }
        }
    }
}

// The pages opened from Settings, as values, so tapping the tab again can close them.
enum ManagePage: Hashable { case apps, settings, connection }
// Settings' pages are drawn as glass sections of the app's own, not a Form's: iOS 26 rounds a one-row section into a
// capsule beside its rounded-rectangle neighbours, so one page had two kinds of edge (gate 276, Settings › Connection).
// Every glass section here has one corner, whatever it holds: 25 pt continuous with rows 20 pt in, as the Chumby app's
// SoloCard. A lone one-line row would still read as a capsule at that corner, so none is left alone: it joins the card it
// belongs with, or carries its note as a second line (the designer's cures, 2026-11-11).
enum GlassCard { static let radius: CGFloat = TVLook.glass, inset: CGFloat = 20 }
struct GlassSection<Content: View>: View {
    var header: String? = nil
    var footer: String? = nil
    // The room of a heading with none shown, so a card beside a headed one starts level with it (open flat).
    var headerRoom = false
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if header == nil && headerRoom { Text(" ").font(.footnote.weight(.semibold)).accessibilityHidden(true) }
            if let header {
                Text(header).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, GlassCard.inset)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                        row
                        // The rule between rows starts under the words, as a list's does.
                        if i < rows.count - 1 { Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5).padding(.leading, GlassRow.textInset) }
                    }
                }
            }
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: GlassCard.radius, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: GlassCard.radius, style: .continuous))
            if let footer { Text(footer).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, GlassCard.inset).fixedSize(horizontal: false, vertical: true) }
        }
    }
}
// One row of a glass section: its glyph in the accent and its words, and a chevron when it opens a page here.
struct GlassRow: View {
    static let textInset: CGFloat = 64
    let title: String, icon: String?
    var opens = false
    // A row that does something on the TV says so in the accent, as a list's action rows do.
    var acts = false
    private func words(_ t: String) -> some View {
        Text(t).foregroundStyle(acts ? TVLook.accent : .primary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
    }
    var body: some View {
        HStack(spacing: 0) {
            if let icon {
                Image(systemName: icon).symbolVariant(.none).font(.system(size: 19)).foregroundStyle(TVLook.accent)
                    .frame(width: 28).padding(.leading, GlassCard.inset).frame(width: Self.textInset, alignment: .leading)
            }
            // A row that acts says what came of it in its own place ("Sending to the TV…", "Done"), one line after the other.
            Group { if acts { WordsInTurn(text: title) { words($0) } } else { words(title) } }
                .padding(.leading, icon == nil ? GlassCard.inset : 0)
            Spacer(minLength: 8)
            if opens { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).padding(.trailing, GlassCard.inset) }
        }
        .padding(.vertical, 12).frame(minHeight: 52).contentShape(Rectangle())
    }
}
// Pressed, a row lights as a list's row does.
struct GlassRowPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(.white.opacity(configuration.isPressed ? 0.12 : 0))
            .animation(.easeOut(duration: configuration.isPressed ? 0.05 : 0.25), value: configuration.isPressed)
    }
}

// Settings' own rows. Pages on this phone in one group; what happens on the TV in another, each said in full, so no row
// reads as a second door to a page above it (gate 276: "Screensaver" and "Home screen settings" were cyan action rows
// among page links, and "TV settings ›" beside "Home screen settings" read as two ways to one place).
struct TVManageSections: View {
    var level = false
    var body: some View {
        GlassSection(headerRoom: level) {
            NavigationLink(value: ManagePage.apps) { GlassRow(title: "Apps on the TV", icon: "square.grid.2x2", opens: true) }.id(ManagePage.apps)
            NavigationLink(value: ManagePage.settings) { GlassRow(title: "TV settings", icon: "slider.horizontal.3", opens: true) }
            NavigationLink(value: ManagePage.connection) { GlassRow(title: "Connection", icon: "network", opens: true) }
        }
        .buttonStyle(GlassRowPress())
    }
}
struct TVActionSections: View {
    @Environment(TVModel.self) var model
    var body: some View {
        GlassSection(header: "On the TV") {
            // The one TV setting he goes looking for, a tap away rather than two pages down. Named for what it does: the Mac opens
            // the screensaver's own settings on the TV, it doesn't start it (gate B on r31: "Start…" answered "Open on the TV").
            SettingsAction(title: "Screensaver settings", icon: "photo", done: "Open on the TV") { try await TVBridge.post("settings-page", ["page": "screensaver"]) }
            // The card's heading says where, so the words needn't (gate 276, second pass). Home screen settings is in TV
            // settings with the TV's other settings screens (third pass): what's here happens at once.
            SettingsAction(title: "Refresh recommendations", icon: "arrow.clockwise", done: "Refreshing on the TV") { try await TVBridge.post("refresh") }
        }
    }
}
// A row that does something on the TV: "Sending to the TV…" from the press, then its word once the TV has it, or the reason it hasn't.
struct SettingsAction: View {
    @Environment(TVModel.self) var model
    let title: String, icon: String
    let done: String
    let action: () async throws -> Void
    @State private var note: String?
    @State private var sending = false
    var body: some View {
        Button {
            guard !sending else { return }
            sending = true
            model.tick()
            withAnimation(.easeOut(duration: 0.15)) { note = "Sending to the TV…" }
            Task {
                do {
                    try await action()
                    sending = false
                    Haptic.fire(.done)
                    withAnimation(.easeOut(duration: 0.2)) { note = done }
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    if !sending { withAnimation(.easeOut(duration: 0.25)) { note = nil } }
                } catch {
                    sending = false
                    Haptic.fire(.fail)
                    model.say("The TV didn’t get that")
                    withAnimation(.easeOut(duration: 0.2)) { note = nil }
                }
            }
        // In the row's own words' place, so the row keeps its one line and its height.
        } label: { GlassRow(title: note ?? title, icon: icon, acts: true) }
            .buttonStyle(GlassRowPress())
    }
}

struct ManageAppsView: View {
    @Environment(TVModel.self) private var model
    @ObservedObject var store: ManageStore
    @State private var removing: ManageState.App?
    #if os(iOS)
    @Environment(\.editMode) private var editMode
    #endif
    // Edit, then Done: the list's own edit mode, switched the way EditButton switches it, but as an item with a glyph, so
    // on the Duo it sits in the side bar under Back as the HIG orders a page's prominent action. EditButton is its words
    // alone, and iOS sets no title-only item vertically.
    @ViewBuilder var editToggle: some View {
        #if os(iOS)
        let on = editMode?.wrappedValue.isEditing == true
        Button { model.tick(); withAnimation(.snappy) { editMode?.wrappedValue = on ? .inactive : .active } } label: {
            Label(on ? "Done" : "Edit", systemImage: on ? "checkmark" : "pencil")
        }
        #else
        EmptyView()
        #endif
    }
    func rows(_ s: ManageState) -> [String] {
        var seen = Set<String>()
        return s.apps.map { $0.row ?? "APPS" }.filter { seen.insert($0).inserted }
    }
    func rowTitle(_ row: String) -> String { row.prefix(1).uppercased() + row.dropFirst().lowercased() }
    func move(in row: String, from: IndexSet, to: Int) {
        guard var apps = store.state?.apps else { return }
        var inRow = apps.filter { ($0.row ?? "APPS") == row }
        inRow.move(fromOffsets: from, toOffset: to)
        // Slots this row already held are refilled in the new order, leaving the other rows where they were.
        var next = inRow.makeIterator()
        for i in apps.indices where (apps[i].row ?? "APPS") == row { if let a = next.next() { apps[i] = a } }
        store.setApps(apps, "app-layout", ["order": apps.map(\.pkg)])
    }
    func appRow(_ app: ManageState.App) -> some View {
        HStack(spacing: 12) {
            ZStack {
                TVLook.bannerTile
                // Mint's tile as the Apps tab draws it, not the APK's home-made banner.
                if app.pkg == MintBanner.pkg { MintBanner(iconOnly: true) }
                else if app.hasIcon, let u = TVBridge.url("/api/tv/icon?pkg=\(app.pkg)&v=2") {
                    Art(url: u) { i in
                        if app.wide == true { i.resizable().scaledToFill() } else { i.resizable().scaledToFit().padding(5) }
                    } placeholder: { Color.clear }
                }
            }
            .frame(width: 71, height: 40).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(app.name).lineLimit(1)
            Spacer(minLength: 0)
            if !app.removable { Image(systemName: "lock.fill").font(.footnote).foregroundStyle(.tertiary).accessibilityLabel("Can’t be removed") }
        }
        .swipeActions {
            if app.removable { Button("Delete", role: .destructive) { removing = app } }
        }
    }
    @Environment(\.paneLayout) private var panes
    // Open flat: the list on the left, never one card across the fold; the way back to the automatic order and the
    // note on the right, level with the list's top (gate 276, fifth pass).
    func note(_ s: ManageState) -> String {
        (s.canArrange ? "Tap Edit to drag apps into your order on the TV’s home screen, or to delete one. " : "Swipe an app to delete it from the TV. ") + "Locked apps are what this setup depends on."
    }
    var body: some View {
        Group {
            if panes {
                FoldSplit { list } right: {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            PageHeading(" ").padding(.horizontal, 4).hidden()
                            if let s = store.state {
                                if s.canArrange {
                                    Button("Back to automatic order") { store.send("app-layout", ["order": [String]()]) { await store.load() } }
                                        // Its words' top on the list card's top (sixth pass: 14 pt lower), the 44 pt target below.
                                        .foregroundStyle(TVLook.accent).frame(minHeight: 44, alignment: .top)
                                }
                                Text(note(s)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.horizontal, 24).padding(.top, 4)
                    }
                }
            } else { list }
        }
        .summonsBar()
        .topShade().topFade()
        // The same wall as the rest of Settings, outside the fade's mask so its top isn't a black band.
        .background { Ambience() }
        .navigationTitle("Apps on the TV").toolbar(removing: .title).navigationBarTitleDisplayMode(.inline)
        // Edit is the system's own item in the page's bar: on the Duo, in the side bar under Back (folded, and open in
        // landscape), in the top bar open in portrait. It sat in a glass capsule of this page's own at the foot (ruling
        // 2026-11-10: a page's actions go through the system's bar, never a hand-built pill).
        .barPage()
        .toolbar { if store.state?.canArrange == true { ToolbarItem(placement: .primaryAction) { editToggle } } }
        .refreshable { await store.load() }
        .task { await store.load() }
        // Asked from a swipe, which leaves nothing to point at, so it's a plain question in the middle.
        .alert(removing.map { "Delete \($0.name) from the TV?" } ?? "", isPresented: .init(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            if let app = removing {
                Button("Delete", role: .destructive) {
                    store.setApps(store.state?.apps.filter { $0.pkg != app.pkg }, "uninstall", ["pkg": app.pkg], failed: "Couldn’t delete \(app.name)") { await store.load() }
                }
                Button("Cancel", role: .cancel) {}
            }
        } message: { Text("Its data on the TV goes too. You’d have to install it again to get it back.") }
    }
    var list: some View {
        List {
            // On the page's own left line, with no hairlines round it, as its sibling pages set their names (gate B on r2:
            // 4 pt from the edge, boxed by separators).
            Section { PageHeading("Apps on the TV").listRowSeparator(.hidden) }.listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20)).listSectionSeparator(.hidden)
            if let s = store.state {
                // An app can only move within its own row on the TV, so that's how they're grouped here.
                ForEach(rows(s), id: \.self) { row in
                    // No heading when the TV has one row of apps ("Apps" under "Apps on the TV" said nothing); when it has
                    // more, the same small heading as every other card's (gate 276, fourth pass).
                    Section {
                        let inRow = s.apps.filter { ($0.row ?? "APPS") == row }
                        ForEach(inRow) { app in
                            // Edit shows the system's minus on the apps that can go, and nothing on the locked ones.
                            appRow(app).deleteDisabled(!app.removable)
                                // One even fill, not a material per row: each row's blur sampled its own patch of the
                                // wall, and the card read as two blocks with a line between (fourth pass).
                                .listRowBackground(Color.white.opacity(0.09))
                        }
                        .onMove(perform: s.canArrange ? { from, to in move(in: row, from: from, to: to) } : nil)
                        // Deleting from Edit mode asks the same question as the swipe: Edit showed only drag handles, and
                        // the one way to delete was a swipe the footer had to explain (the 2026-11-10 logic pass).
                        .onDelete { at in if let i = at.first, inRow[i].removable { removing = inRow[i] } }
                    } header: {
                        if rows(s).count > 1 { Text(rowTitle(row)).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).textCase(nil) }
                    }
                }
                // Plain words under the groups, not a one-row glass section (iOS draws one as a capsule; gate 276).
                if !panes { Section {
                    if s.canArrange {
                        Button("Back to automatic order") {
                            store.send("app-layout", ["order": [String]()]) { await store.load() }
                        }
                        .foregroundStyle(TVLook.accent)
                        .listRowBackground(Color.clear)
                    }
                } footer: {
                    Text(note(s))
                } }
            } else if store.failed {
                ContentUnavailableView("Can’t reach the TV", systemImage: "wifi.exclamationmark", description: Text("Pull down to try again."))
            } else {
                // The app's one waiting shape, not a spinner.
                ForEach(0..<4, id: \.self) { i in PlaceholderRow(delay: Double(i) * 0.12).listRowBackground(Color.clear).listRowSeparator(.hidden) }
            }
        }
        // The rows fade in over the spinner, and the one that's deleted goes with the list's own motion, rather than the
        // list redrawing in a frame (the 2026-11-10 motion pass).
        .settledAnimation(.easeOut(duration: 0.25), value: store.state == nil)
        .settledAnimation(.easeOut(duration: 0.25), value: store.state?.apps.map(\.pkg))
        // Its rows in the cards' glass, over the wall (set after the top fade, so the fade never blacks the wall out).
        .scrollContentBackground(.hidden)
        // The page's name where the other pushed pages put theirs: the list's own room above its first section set it
        // about 23 pt lower (fourth pass).
        .contentMargins(.top, 0, for: .scrollContent)
        // Open flat, the same 20 pt page inset as TV settings beside it, so sibling pages' titles and cards share an edge
        // (sixth pass: 20 pt further left, the card's right edge on the hinge's band).
        .contentMargins(.horizontal, panes ? 20 : 0, for: .scrollContent)
        .listSectionSpacing(.compact)
    }
}


struct ManageSettingsView: View {
    @ObservedObject var store: ManageStore
    static let sleep: [(String, Double)] = [("30 minutes", 1800000), ("1 hour", 3600000), ("2 hours", 7200000), ("3 hours", 10800000), ("4 hours", 14400000), ("8 hours", 28800000), ("Never", -1)]
    static let saver: [(String, Double)] = [("5 minutes", 300000), ("10 minutes", 600000), ("15 minutes", 900000), ("30 minutes", 1800000), ("1 hour", 3600000)]
    static let speed: [(String, Double)] = [("Off", 0), ("Fast", 0.5), ("Normal", 1)]
    static let pages: [(String, String, String)] = [("Screensaver", "screensaver", "photo.on.rectangle.angled"), ("Display and sound", "display", "tv"), ("Network", "network", "wifi"), ("Bluetooth and remotes", "bluetooth", "dot.radiowaves.left.and.right"), ("Apps", "apps", "square.grid.2x2"), ("All settings", "all", "gearshape")]
    func pick(_ title: String, _ key: String, _ options: [(String, Double)]) -> some View {
        HStack(spacing: 8) {
            Text(title).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Picker(title, selection: Binding(get: { store.state?.settings[key] ?? options[0].1 }, set: { store.set(key, $0) })) {
                ForEach(options, id: \.1) { Text($0.0).tag($0.1) }
            }
            .pickerStyle(.menu).labelsHidden().tint(.secondary)
        }
        .padding(.leading, GlassCard.inset).padding(.trailing, 8).frame(minHeight: 52)
    }
    @Environment(\.paneLayout) private var panes
    func controls(_ s: ManageState) -> some View {
        // Open flat it starts level with the card beside it, which has a heading.
        GlassSection(headerRoom: panes) {
            pick("TV sleeps after", "sleep_after", Self.sleep)
            pick("Screensaver after", "screensaver_after", Self.saver)
            pick("Animations", "animations", Self.speed)
            Toggle("Turn off with the TV", isOn: Binding(get: { (s.settings["cec_auto_off"] ?? 0) == 1 }, set: { store.set("cec_auto_off", $0 ? 1 : 0) }))
                .padding(.horizontal, GlassCard.inset).frame(minHeight: 52)
        }
    }
    var openOnTV: some View {
        GlassSection(header: "Open on the TV", footer: "These open the TV’s own settings screens, to use with the remote.") {
            ForEach(Self.pages, id: \.1) { page in
                Button { store.send("settings-page", ["page": page.1]) } label: { GlassRow(title: page.0, icon: page.2, acts: true) }
                    .buttonStyle(GlassRowPress())
            }
            // The launcher's own settings: one more of the TV's settings screens, so here with the rest rather
            // than a second door on Settings (gate 276, third pass).
            Button { store.send("launcher-settings", [:]) } label: { GlassRow(title: "Home screen settings", icon: "rectangle.grid.1x2", acts: true) }
                .buttonStyle(GlassRowPress())
        }
    }
    @ViewBuilder var waitingOrFailed: some View {
        if store.failed {
            ContentUnavailableView("Can’t reach the TV", systemImage: "wifi.exclamationmark", description: Text("Pull down to try again."))
        } else {
            // The app's one waiting shape, its rows breathing, not a spinner of this page's own.
            VStack(spacing: 10) { ForEach(0..<4, id: \.self) { i in PlaceholderRow(delay: Double(i) * 0.12) } }
        }
    }
    func column(@ViewBuilder _ c: () -> some View) -> some View {
        ScrollView { VStack(alignment: .leading, spacing: 26) { c() }.padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24) }
    }
    var body: some View {
        Group {
            // Open flat, one card each side of the fold, never one card across it (gate 276, fifth pass): the settings
            // on the left under the page's name, the TV's own screens on the right, the two cards level.
            if panes {
                FoldSplit {
                    column {
                        PageHeading("TV settings").padding(.horizontal, 4)
                        if let s = store.state { controls(s) } else { waitingOrFailed }
                    }
                } right: {
                    column {
                        PageHeading(" ").padding(.horizontal, 4).hidden()
                        if store.state != nil { openOnTV }
                    }
                }
            } else {
                column {
                    PageHeading("TV settings").padding(.horizontal, 4)
                    if let s = store.state { controls(s); openOnTV } else { waitingOrFailed }
                }
            }
        }
        // As the apps page: the settings fade in over the spinner.
        .settledAnimation(.easeOut(duration: 0.25), value: store.state == nil)
        .summonsBar()
        .topShade().topFade()
        // The same wall as Settings and Connection, outside the fade's mask so its top isn't a black band.
        .background { Ambience() }
        .navigationTitle("TV settings").toolbar(removing: .title).navigationBarTitleDisplayMode(.inline)
        .barPage()
        .refreshable { await store.load() }
        .task { await store.load() }
        .onReceive(NotificationCenter.default.publisher(for: ManageStore.pressSetting)) { _ in store.set("cec_auto_off", 0) }
    }
}
