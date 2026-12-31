import SwiftUI
#if canImport(UIKit)
import UIKit
import UIKit.UIGestureRecognizerSubclass
#endif

@main
struct ChumbyApp: App {
    @StateObject private var model = ChumbyModel()
    @ObservedObject private var shifts = ShiftImport.shared
    @Environment(\.scenePhase) private var phase
    #if canImport(UIKit)
    @UIApplicationDelegateAdaptor(ChumbyPushDelegate.self) private var pushDelegate
    #endif
    init() {
        ChumbyNotify.shared.install()
        #if canImport(UIKit)
        Speed.watch()
        UIWindow.appearance().backgroundColor = GroundPaint.Painter.ground
        SeaDrift.watch()
        #endif
        ChumbyBackupAlarm.migrateDelay()
        ChumbyBackupAlarm.migrateShow()
        // Stop and Snooze pressed outside the app's page (Lock Screen card, notification, Siri) reach the backup alarm too.
        RingBackup.stopped = { name in await ChumbyBackupAlarm.shared.stopNow(name: name) }
        RingBackup.snoozed = { name, until in await ChumbyBackupAlarm.shared.snoozeNow(name: name, until: until) }
        RingBackup.pressed = { ChumbyBackupAlarm.shared.pressed($0, stop: $1) }
        RingBackup.came = { ChumbyBackupAlarm.shared.stopCame($0) }
        RingBackup.stopSent = { name in ChumbyBackupAlarm.shared.stopUnconfirmed(name: name) }
        RingBackup.stoppedAgain = { name in await ChumbyBackupAlarm.shared.stopAgainNow(name: name) }
    }
    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(model)
                .sheet(isPresented: $shifts.sheet) { ShiftImportSheet() }
                .font(.custom("Trebuchet MS", size: 16))
                .toggleStyle(SwitchToggleStyle(tint: ChumbyPalette.on))
                .onChange(of: phase) { _, p in
                    // (12-25: Control Center pulled down, a system alert or the app switcher is not leaving: the readings go on
                    // through it. Each used to stop them, and coming back began everything again, the ring's sweep with it.)
                    if p == .active { ChumbyBackupAlarm.shared.rearm(); if !model.running { model.start() } else { model.phoneAlarmChanged() }; RingPresenter.sync(model); if let t = ChumbyNotify.shared.takeRingTap() { model.openRing(hint: t.hint) }; CalendarWake.shared.syncIfDue(); ChumbyNotify.shared.share(); RingLink.reconcile(); RingPost.shared.kick(); if model.tab == 2 { ChumbyNotify.shared.clearDelivered() }; Task { await model.loadSongs(force: true); await model.loadMacPlaying() }; Task { await PinStore.shared.refresh() } } else if p == .background { model.stop() }
                    #if os(iOS)
                    if p == .background { CalendarWake.shared.scheduleRefresh() }
                    if p != .active { model.widgetsOnLeaving() }
                    #endif
                }
                .onAppear {
                    #if canImport(UIKit)
                    Speed.ringing = { [weak model] in model?.sys.ringing != nil || ChumbyNotify.ringPageUp || ChumbyBackupAlarm.shared.up }
                    #endif
                    // (this comes again each time the ringing page closes: nothing is begun again then)
                    if !model.running { model.start() }
                    #if canImport(UIKit)
                    DispatchQueue.main.async { HandWatch.install { [weak model] in model?.ringHere() } }
                    RingDoor.watch { [weak model] in HandWatch.install { [weak model] in model?.ringHere() }; model?.ringHere("the app opened") }
                    #endif
                    ChumbyApp.dressBars()
                    if ChumbyModel.pose == "phonealarm" { Task { await ChumbyBackupAlarm.shared.ciShow() } }
                    // Calendar alarms follow the calendar from the start, not only once the Alarms tab has been opened.
                    if CalendarWake.shared.rules.enabled { CalendarWake.shared.startWatching() }
                    CalendarWake.shared.syncIfDue()
                    // "Woke up to" covers, from the kept list and then the fresh one, long before Alarms is opened.
                    SongArt.shared.prefetch(model.songs, model.state.alarms, model.rings)
                    Task { await model.loadSongs(); SongArt.shared.prefetch(model.songs, model.state.alarms, model.rings) }
                    TabTour.run([0, 1, 2, 3, 4]) { model.tab = $0 }
                    RingIslandPose.run()
                    RingPressPose.run()
                    RingKeysPose.run()
                    ShiftImportPose.run()
                }
                .onOpenURL {
                    // A work schedule opened in the app from Files, Mail or the share sheet (12-11).
                    if $0.isFileURL { ShiftImport.shared.send(file: $0, opened: true); return }
                    if $0.host == "tab", let t = Int($0.lastPathComponent) { model.tab = t }
                    // The ringing alarm's Lock Screen card, tapped.
                    if $0.host == "ring" { model.openRing(hint: nil) }
                }
                // The ringing alarm's notification, tapped: its page, over whatever was showing, with what the notification
                // said until the Chumby's own reading is in. (A tap that launched the app is kept until this is listening.)
                .onReceive(NotificationCenter.default.publisher(for: ChumbyNotify.openedRing)) { _ in
                    if let t = ChumbyNotify.shared.takeRingTap() { model.openRing(hint: t.hint) }
                }
                // A pin's notification, tapped: Tinker, which opens the article (TinkerTab, PinStore.opening).
                .onReceive(NotificationCenter.default.publisher(for: ChumbyNotify.openedPin)) { _ in model.tab = 4 }
                // While music plays on the Chumby, "Woke up to" and its widget follow it song by song, on any tab.
                .task(id: model.state.musicPlaying) {
                    while model.state.musicPlaying && !Task.isCancelled {
                        await model.loadSongs(force: true)
                        SongArt.shared.prefetch(model.songs, model.state.alarms, model.rings)
                        try? await Task.sleep(nanoseconds: 20_000_000_000)
                    }
                }
        }
        #if os(iOS)
        // iOS decides when, so this only helps; the alarms already on the Chumby ring regardless.
        .backgroundTask(.appRefresh(CalendarWake.refreshID)) {
            await CalendarWake.shared.sync()
            await ChumbyNotify.shared.afterBackgroundSync()
            // the next refresh is asked for first: the read below can take a while, and iOS may end this task in it
            await CalendarWake.shared.scheduleRefresh()
            // armed again from the rings kept, whether or not the Chumby answers below
            ChumbyBackupAlarm.shared.rearm()
            await ChumbyBackupAlarm.shared.settle()
            // the phone's backup alarms from the Chumby's own list, so they hold while the app stays closed
            if let s = try? await chumbyTry({ try JSONDecoder().decode(ChumbyState.self, from: try await $0.raw("state").data) }) {
                await ChumbyBackupAlarm.shared.sync(state: s)
                await ChumbyBackupAlarm.shared.settle()
            }
        }
        #endif
    }
}

extension ChumbyApp {
    // A pushed page's title is the system's own large title (so Back and the title are laid out by iOS the Duo's way),
    // in the face every tab's title wears: Trebuchet, bold, 30 pt, and 18 pt once it has collapsed into the bar, and in
    // the tabs' ink rather than the system's black (build 241: "Calendar settings" sat black over navy rows).
    static func dressBars() {
        #if canImport(UIKit)
        let bar = UINavigationBar.appearance()
        let ink = UIColor { $0.userInterfaceStyle == .dark ? UIColor(ChumbyPalette.ink(true)) : UIColor(ChumbyPalette.ink(false)) }
        if let big = UIFont(name: "Trebuchet MS", size: 30), let small = UIFont(name: "Trebuchet MS", size: 18) {
            let bold = UIFontDescriptor.SymbolicTraits.traitBold
            bar.largeTitleTextAttributes = [.font: UIFont(descriptor: big.fontDescriptor.withSymbolicTraits(bold) ?? big.fontDescriptor, size: 30), .foregroundColor: ink]
            bar.titleTextAttributes = [.font: UIFont(descriptor: small.fontDescriptor.withSymbolicTraits(bold) ?? small.fontDescriptor, size: 18), .foregroundColor: ink]
        }
        #endif
    }
}

// MARK: - The sea, the ghost, the glass
// The sea's soft blobs and the ghost octopus, each drawn once and kept, so the drift only moves pictures: drawing four big
// gradients and a path again every frame cost every tab its smoothness, and every glass control over them its backdrop.
@MainActor enum SeaArt {
    private static var blobs: [String: Image] = [:], ghosts: [String: Image] = [:]
    // The gradient for one blob, at a fixed size; a soft gradient scaled up looks the same as one drawn at full size.
    static func blob(_ dark: Bool, _ i: Int, _ color: Color) -> Image {
        let key = "\(dark)-\(i)"
        if let b = blobs[key] { return b }
        let side: CGFloat = 512
        let r = ImageRenderer(content: Circle().fill(RadialGradient(colors: [color, color.opacity(0.75), color.opacity(0)], center: .center, startRadius: 0, endRadius: side / 2)).frame(width: side, height: side))
        r.scale = 1
        let image = r.cgImage.map { Image(decorative: $0, scale: 1) } ?? Image(systemName: "circle")
        blobs[key] = image
        return image
    }
    // The ghost at the size it's shown, at the display's scale, so its edge is as crisp as the shape drawn live.
    static func ghost(_ dark: Bool, _ size: CGSize, _ scale: CGFloat) -> Image {
        let key = "\(dark)-\(Int(size.width))x\(Int(size.height))@\(scale)"
        if let g = ghosts[key] { return g }
        let began = Date()
        defer { SwipeLog.mark(String(format: "sea: ghost drawn %@ in %.0f ms", key, Date().timeIntervalSince(began) * 1000)) }
        let r = ImageRenderer(content: ArtShape(art: ChumbyArt.octBody, box: ChumbyArt.octBox)
            .fill(dark ? ChumbyPalette.hex(0x79bbff).opacity(0.08) : Color.white.opacity(0.34), style: FillStyle(eoFill: true))
            .frame(width: max(size.width, 1), height: max(size.height, 1)))
        r.scale = scale
        let image = r.cgImage.map { Image(decorative: $0, scale: scale) } ?? Image(systemName: "circle")
        if ghosts.count > 6 { ghosts.removeAll() }
        ghosts[key] = image
        return image
    }
}
// How far the sea and the ghost have drifted, in seconds: one count for every page. It starts at nought, where the launch
// screen's picture was drawn, a second after the app is first in front, so the first frame falls exactly on that picture;
// and it stands still while the app is away, so coming back to the app finds the background where it was left. (By the
// clock it stood somewhere else at every launch and every return, and jumped there.) Each start is eased in over 2 s.
@MainActor enum SeaDrift {
    private static var passed = 0.0, since: Date?, watching = false
    static func at(_ d: Date) -> Double {
        guard let since else { return passed }
        let x = max(0, d.timeIntervalSince(since))
        return passed + (x < 2 ? x * x / 4 : x - 1)
    }
    static func watch() {
        #if canImport(UIKit)
        guard !watching else { return }
        watching = true
        // For the build's check of the launch screen against the first frame, which holds still.
        if ChumbyModel.pose == "launchcheck" { return }
        let c = NotificationCenter.default
        _ = c.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { if since == nil { since = Date().addingTimeInterval(passed == 0 ? 1 : 0) } }
        }
        _ = c.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { let now = Date(); passed = at(now); since = nil }
        }
        #endif
    }
}
// Soft gradients drifting slowly. Only where they are in their drift changes, worked out afresh each frame from
// the size the sea has now, so nothing ever animates from where it was before the page had a size.
struct SeaBackground: View {
    var active = true
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        let c = ChumbyPalette.sea(scheme == .dark)
        GeometryReader { g in
            let m = max(g.size.width, g.size.height)
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: still || !active)) { ctx in
                let t = still ? 0 : SeaDrift.at(ctx.date)
                let dark = scheme == .dark
                ZStack {
                    c[0]
                    blob(SeaArt.blob(dark, 1, c[1]), m * 1.05, -0.30, -0.28, 26, m, t)
                    blob(SeaArt.blob(dark, 2, c[2]), m * 0.75, 0.34, -0.10, 33, m, t)
                    blob(SeaArt.blob(dark, 3, c[3]), m * 0.80, -0.22, 0.32, 29, m, t)
                    blob(SeaArt.blob(dark, 4, c[4]), m * 0.55, 0.26, 0.32, 37, m, t)
                }
                .frame(width: g.size.width, height: g.size.height)
            }
        }
        .transaction { $0.animation = nil }
    }
    // The same ease in and out as before, back and forth over twice its period, as a sine of the time. Each frame only
    // moves and scales a gradient drawn once (SeaArt), rather than drawing the gradient again.
    func blob(_ art: Image, _ size: CGFloat, _ x: CGFloat, _ y: CGFloat, _ period: Double, _ m: CGFloat, _ t: Double) -> some View {
        let k = CGFloat(0.5 - 0.5 * cos(.pi * t / period))
        return art.resizable().interpolation(.high)
            .frame(width: size, height: size)
            .scaleEffect(1 + 0.14 * k)
            .offset(x: m * x + size * (-0.05 + 0.12 * k), y: m * y + size * (-0.03 + 0.09 * k))
    }
}

struct GhostOctopus: View {
    var active = true
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.displayScale) private var displayScale
    var body: some View {
        GeometryReader { g in
            // Drawn once at this size, then only turned and moved each frame.
            let size = CGSize(width: min(g.size.width, g.size.height) * 1.5, height: g.size.height)
            let art = SeaArt.ghost(scheme == .dark, size, displayScale)
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: still || !active)) { ctx in
                let k = still ? 0.5 : 0.5 + 0.5 * sin(.pi * SeaDrift.at(ctx.date) / 14)
                art.resizable()
                    .frame(width: size.width, height: size.height)
                    .rotationEffect(.degrees(-3 + 6 * k))
                    .offset(y: -8 + 22 * k)
                    .position(x: g.size.width / 2, y: g.size.height * 0.42)
            }
        }
        .transaction { $0.animation = nil }
        .allowsHitTesting(false)
    }
}

// Content sits on soft translucent cards, per Apple's guidance to keep Liquid Glass off the content layer.
struct CardFill: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let radius: CGFloat
    func body(content: Content) -> some View {
        content.background {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(LinearGradient(colors: scheme == .dark ? [Color(red: 0.12, green: 0.24, blue: 0.47).opacity(0.7), Color(red: 0.04, green: 0.12, blue: 0.29).opacity(0.6)] : [.white.opacity(0.72), .white.opacity(0.42)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(.white.opacity(scheme == .dark ? 0.22 : 0.7), lineWidth: 1))
        }
    }
}
extension View {
    func card(_ radius: CGFloat = 26) -> some View { modifier(CardFill(radius: radius)) }
    func glass(_ radius: CGFloat = 26) -> some View { self.glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous)) }
    func glassCircle() -> some View { self.glassEffect(.regular.interactive(), in: Circle()) }
    func seaList() -> some View { self.scrollContentBackground(.hidden).listSectionSpacing(14).roomyIndicators() }
    // A modal task (an editor, a picker): the system's own sheet, placed and sized by iOS, with its Cancel, Close or
    // Done as the sheet's toolbar items (Richard, 2026-11-23: "in line with latest ios documentation on everything").
    // The zoom from the row that opened it carries over.
    @ViewBuilder func fillCover<Item: Identifiable, C: View>(item: Binding<Item?>, @ViewBuilder content: @escaping (Item) -> C) -> some View {
        sheet(item: item, content: content)
    }
    @ViewBuilder func fillCover<C: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> C) -> some View {
        sheet(isPresented: isPresented, content: content)
    }
    // No scroll bars in any Chumby list or scroll. Inset 7 pt they only hung as a grey line against the cards, by the rail
    // (Richard, 2026-11-05: "the scroll bar is too close to the screen for my eyes", then "the scroll bar dude"); the pages
    // are short and their content shows where you are.
    // Every list and scroll in the app comes through here, and each says when it's moving: readings from the Chumby
    // wait while one is, so no row changes height under a page pulled past its end, which snaps the page back in one
    // move instead of letting it spring (Richard, 2026-11-08, on the Mac Pro app: "it doesnt bounce back naturally its
    // like a sudden move back", to be fixed "in all apps if it exists").
    func roomyIndicators() -> some View { self.scrollIndicators(.hidden).modifier(ScrollMoving()) }
}
// Read from the page's geometry as well as its phase (ScrollWatch, Shared): a List (Alarms, every settings page) reports
// no phase at all, so read from the phase alone the hold never engaged on one; and a page held past its end under a
// still finger stays held whatever the phase says, since a reading landing then is the snap itself.
struct ScrollMoving: ViewModifier {
    @State private var track = Track()
    @MainActor final class Track {
        let watch: ScrollWatch
        init() { let id = UUID(); watch = ScrollWatch("page") { ScrollHold.set(id, moving: $0) } }
    }
    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, g in track.watch.geometry(g) }
            .onScrollPhaseChange { _, phase in track.watch.phase(touching: phase != .idle) }
            .onDisappear { track.watch.stop() }
        #else
        content
        #endif
    }
}
// Which pages are moving right now. Readings from the Chumby wait while any is, and for 4 s at most after it was last
// seen moving (not from the first motion: a few flicks and a pull used that up, and the reading landed under the pull);
// his own saves, skips and channel changes never wait, and a ring starting or ending never does either (ChumbyModel).
@MainActor
enum ScrollHold {
    private static var moving: Set<UUID> = []
    private static var since = Date.distantPast
    static var onRelease: (() -> Void)?
    static var holding: Bool { !moving.isEmpty && Date().timeIntervalSince(since) < 4 }
    static func set(_ id: UUID, moving now: Bool) {
        let was = !moving.isEmpty
        if now { moving.insert(id); since = Date() } else { moving.remove(id) }
        if was && moving.isEmpty { onRelease?() }
    }
}
struct GlassRow: View {
    @Environment(\.colorScheme) private var scheme
    static func fill(_ dark: Bool) -> Color { dark ? Color(red: 0.09, green: 0.19, blue: 0.38).opacity(0.62) : Color.white.opacity(0.46) }
    var body: some View {
        Rectangle().fill(Self.fill(scheme == .dark))
    }
}
// A section's only row, drawn as a card like the sections around it (designer, 11-11). The list rounds every section by
// about 25 pt, so a one-line row alone in its section (about 52 pt) came out a capsule beside rounded-rectangle cards: two
// edges on one page. The cure is a second line, as "How they ring" has: what the row does, said under it in the row itself
// (the note that was the section's footer), so the card stands about 68 pt at its natural height and shows a straight side.
// The row draws the cards' own glass in their own 25 pt corner and their 20 pt insets, so it can never come out a capsule
// whatever the list does with one-row sections. Never padded taller than its words: a toggle row made tall is a fake.
// `on: false` while the section holds other rows too (a failure note under it), so the list draws it as one card again.
// Better still, where a row belongs with a card beside it, it joins that card (Accept AirPlay in Now).
struct SoloCard: ViewModifier {
    static let radius: CGFloat = 25, inset: CGFloat = 20
    var note: String?
    var on = true
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let row = VStack(alignment: .leading, spacing: 3) {
            content
            if let note { Text(note).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        if on {
            row
                .padding(.horizontal, Self.inset).padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(GlassRow.fill(scheme == .dark), in: RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
        } else {
            row.padding(.vertical, 2)
        }
    }
}
extension View {
    func soloCard(note: String? = nil, on: Bool = true) -> some View { modifier(SoloCard(note: note, on: on)) }
}
// A control's label in two lines: what it is, and what it does under it. For a switch or a menu, the note goes here, inside
// the control's own label, never under the control (`soloCard(note:)` is for rows with nothing at their trailing end): so
// the switch centres on both lines and the note stays left of it (designer, 11-11).
struct TwoLine: View {
    let title: String, note: String
    // Said in the note's place where that would take a second line, so a note that comes and goes never moves the rows under it.
    let short: String?
    init(_ title: String, _ note: String, short: String? = nil) { self.title = title; self.note = note; self.short = short }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
            if let short {
                ViewThatFits(in: .horizontal) { Text(note).lineLimit(1); Text(short).fixedSize(horizontal: false, vertical: true) }.font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text(note).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
// A menu row with a note: the title and the menu's value on the first line, the note under both across the row's full
// width. Never the system's picker row, which stacked the value under a long label, and never the note squeezed into a
// column beside a long value (the template's Afterwards, 11-11).
struct MenuRow<V: Hashable, Options: View>: View {
    let title: String, note: String?
    @Binding var selection: V
    @ViewBuilder let options: () -> Options
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 12) {
                // The title never wraps ("The / n" beside a long value, 11-24): its words are short, the value gives way.
                Text(title).lineLimit(1).fixedSize().layoutPriority(2)
                Spacer(minLength: 8)
                Picker(title, selection: $selection.ticking(), content: options).labelsHidden().pickerStyle(.menu).layoutPriority(1)
            }
            if let note { Text(note).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.vertical, note == nil ? 0 : 2)
    }
}
// The system's navigation chevron, for a row that opens another screen (a list page, a pushed page). Never on a menu,
// whose mark is ⌃⌄ (Richard, 12-14).
struct NavChevron: View {
    var body: some View { Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true) }
}
// A section's footer: a note under the card, smaller and quieter than the rows, never read as content. The app's font and
// ink are set for everything at its root, footers included, which drew them at body size in the rows' own colour.
struct SectionFoot: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.custom("Trebuchet MS", size: 13, relativeTo: .footnote)).foregroundStyle(.secondary)
    }
}
// A menu's own close takes about a third of a second, and a pick in it runs at once. Rows that change under the menu in
// that time (the editor's Tone and "Play on the Chumby" rows going as Radio is picked, a row the menu sat on going) cut
// the close short: the menu just vanished (Richard, 2026-11-10, changing an alarm's sound: "the window for selecting just
// dissapears"). So what a pick changes around a menu waits for the close, then moves in one spring.
enum MenuClose {
    static let seconds = 0.35
    static func then(_ work: @escaping @MainActor () -> Void) {
        Task { @MainActor in try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)); withAnimation(.snappy) { work() } }
    }
}
extension Binding where Value: Equatable {
    // A menu picker's selection: the pick lands at once, so the picker's own row shows it as the menu closes (as the system's
    // do), while `closing` keeps the old value until the close is over; rows that depend on the pick read `closing ?? value`.
    func afterMenu(_ closing: Binding<Value?>) -> Binding<Value> {
        Binding(get: { wrappedValue }, set: { new in
            guard new != wrappedValue else { return }
            let was = wrappedValue
            closing.wrappedValue = was; wrappedValue = new
            MenuClose.then { if closing.wrappedValue == was { closing.wrappedValue = nil } }
        })
    }
}
struct PageTitle<Trailing: View>: View {
    let title: String
    let trailing: Trailing
    // The row a pinned title (pinsTitle) takes over from: it reports where it is.
    var pins = false
    init(_ title: String, pins: Bool = false, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) { self.title = title; self.pins = pins; self.trailing = trailing() }
    var body: some View {
        HStack {
            Text(title).font(.custom("Trebuchet MS", size: 30).weight(.bold))
            Spacer()
            trailing
        }
        .frame(minHeight: 44)
        .modifier(PinnedRowIf(on: pins))
        .pageLog("title \(title)")
        .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 4, leading: 6, bottom: 0, trailing: 6))
    }
}

// MARK: - iPhone Duo panes
// An editor (the alarm's, "Just this once"): one form; open flat two side by side, when it rings on the left and how it
// sounds on the right, clear of the fold. As one form it lay across the fold there, the time wheel on the crease (12-25;
// lead ruling 11-11: an editor is never stretched across it). Still the system's sheet, only wider open flat.
struct EditorPanes<L: View, R: View>: View {
    @Environment(\.paneLayout) private var panes
    let left: L, right: R
    init(@ViewBuilder _ left: () -> L, @ViewBuilder right: () -> R) { self.left = left(); self.right = right() }
    var body: some View {
        Group {
            if panes {
                GeometryReader { g in
                    let fold = Self.fold(g)
                    HStack(spacing: 0) {
                        Form { Group { left }.listRowBackground(GlassRow()) }.frame(width: max(0, fold - Self.air))
                        Form { Group { right }.listRowBackground(GlassRow()) }.padding(.leading, Self.air * 2)
                    }
                }
            } else {
                Form { Group { left; right }.listRowBackground(GlassRow()) }
            }
        }
        .presentationSizing(EditorSizing(panes: panes))
    }
    // From the fold's middle to each form, whose cards keep their own margin besides.
    static var air: CGFloat { 10 }
    // Where the fold crosses the sheet: read where iOS tells it, else the sheet's middle, which is the display's.
    static func fold(_ g: GeometryProxy) -> CGFloat {
        let mid = g.size.width / 2
        #if os(iOS)
        if #available(iOS 27.1, *), let x = g.reservedRegions(kind: .division, options: .includeInactive).first?.frame.midX,
           abs(x - mid) < g.size.width * 0.15 { return x }
        #endif
        return mid
    }
}
struct EditorSizing: PresentationSizing {
    let panes: Bool
    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        let usual: AutomaticPresentationSizing = .automatic
        let own = usual.proposedSize(for: root, context: context)
        return panes ? ProposedViewSize(width: 860, height: own.height) : own
    }
}
// One pane or two is settled with the app on the screen only. As it goes to the background iOS lays it out in its other
// postures for the pictures it keeps; open upright the list became two panes and back, and he came back to a page at its top
// (12-30, on film: Alarms, scrolled to the switch, left for Settings and come back to).
private struct PaneHold: ViewModifier {
    @Environment(\.paneLayout) private var now
    @State private var kept: Bool?
    @State private var back = 0
    private var away: Bool {
        #if canImport(UIKit)
        return UIApplication.shared.applicationState == .background
        #else
        return false
        #endif
    }
    func body(content: Content) -> some View {
        content.environment(\.paneLayout, away ? kept ?? now : now)
            .onChange(of: now, initial: true) { _, n in if !away { kept = n } }
            // (folded or opened meanwhile: read afresh)
            #if canImport(UIKit)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in if kept != now { kept = now; back += 1 } }
            #endif
            .onChange(of: back) { }
    }
}
struct TwoPane<L: View, R: View>: View {
    @Environment(\.paneLayout) private var panes
    @Environment(\.horizontalSizeClass) private var size
    @EnvironmentObject private var model: ChumbyModel
    let left: L, right: R
    // Open flat, a page shown in the right pane (Tinker's See all) brings its own title row in place of the blank one.
    // The pane changes page in one frame (PinsNav).
    var rightTitled = false
    init(rightTitled: Bool = false, @ViewBuilder _ left: () -> L, @ViewBuilder right: () -> R) {
        self.rightTitled = rightTitled; self.left = left(); self.right = right()
    }
    var body: some View {
        if panes {
            // Content only, side by side: navigation stays outside (HIG, "Arrangement views"). Pages and editors go over
            // the tab as the system's push or sheet, in every posture (Tinker's See all is the right pane, gate A 12-21).
            // The keyboard comes up over the panes, never resizing them (12-23: the right pane jumped over the left one and
            // slid back); each pane's list keeps its rows clear of it. The split hands the lists the keyboard's own height,
            // once, and nothing is added to it here (no `typingPad`): a second, animated change of the same room was a
            // second move of the pane.
            FoldSplit(underKeyboard: true) {
                List { Group { left }.listRowBackground(GlassRow()) }
            } right: {
                // A blank title row, so both panes start level.
                List { if !rightTitled { PageTitle(" ") }; Group { right }.listRowBackground(GlassRow()) }
            }
            .seaList()
            .animation(.snappy, value: model.unreachable)
        } else {
            // Open in portrait the status bar has the top to itself, so the list's own top margin is left off there.
            List { Group { left; right }.listRowBackground(GlassRow()) }
                .typingPad()
                .contentMargins(.top, size == .regular ? 0 : nil, for: .scrollContent)
                // "Offline" (ReachRow) arriving or going moves the rows under it in one spring, never in one frame; the
                // readings that decide it are left alone.
                .animation(.snappy, value: model.unreachable)
        }
    }
}

// A pane's title row with its buttons (Cancel and Save, Done), pinned once the pane is scrolled: open flat, a page's title
// row was a list row and scrolled away, so a change at the foot meant scrolling back up to save (designer, 11-11).
// The hand-over is exact (gate 5): the row reports where it rests (PageTitle pins: true), and the instant it starts to leave, the
// same title is drawn at that very frame, above the list, while the list's rows (the row itself among them) are masked out
// from that frame's foot up and fade in over the 18 pt under it. So the title never moves, never leaves, never shifts aside.
@Observable final class PinnedRowFrame {
    var frame: CGRect = .zero
    // Where the row rests, as its distance from the list's top: kept relative, so a fold or a turn mid-scroll moves it
    // with the list rather than leaving it where the old layout had it.
    var restY: CGFloat?
    var box: CGRect = .zero
    // The list's scroll, from its top: the rest is taken only at exactly 0 (never mid-move, never in a bounce), and the
    // pinned title shows the moment it is past 0 (gate 7: latched while "near the top", the rest followed the row through
    // its first half point and the title stepped 1–2 px at the hand-over).
    var offset: CGFloat = 0
    var atRest: Bool { abs(offset) < 0.01 }
    // The list's frame when the rest was last taken: a fold or turn at rest moves the row by layout, not by scroll, and
    // the rest is taken again then (gate 8).
    var latchedBox: CGRect = .zero
}
struct PinnedTitle<Bar: View>: ViewModifier {
    let on: Bool
    let bar: Bar
    @State private var row = PinnedRowFrame()
    @State private var topInset: CGFloat = 0
    func body(content: Content) -> some View {
        let box = row.box
        let restY = row.restY
        let shown = on && restY != nil && row.offset > 0.01
        content
            .environment(row)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, o in
                row.offset = o
                if row.atRest, row.frame != .zero { row.restY = row.frame.minY - row.box.minY; row.latchedBox = row.box }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { row.box = $0 }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topInset = $0 }
            // Over the whole display, safe areas included: laid out inside them it clipped the rows flat above the
            // bottom edge, even at rest ("A mask on a scroll view covers the safe area, or it clips").
            .mask {
                VStack(spacing: 0) {
                    Color.clear.frame(height: shown ? max(0, topInset + (restY ?? 0) + row.frame.height) : 0)
                    LinearGradient(colors: [.black.opacity(shown ? 0 : 1), .black], startPoint: .top, endPoint: .bottom).frame(height: TabBarFade.fade)
                    Color.black
                }
                .ignoresSafeArea()
            }
            .overlay(alignment: .topLeading) {
                if shown, let restY {
                    bar.frame(width: row.frame.width, height: row.frame.height)
                        .offset(x: row.frame.minX - box.minX, y: restY)
                }
            }
    }
}
struct PinnedRowIf: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { if on { content.modifier(PinnedRow()) } else { content } }
}
// The title row's own report of where it is, for PinnedTitle; its resting place is taken while the list is at its top.
// Applied inside PageTitle (pins: true), under its row traits, so the list still sees those (clear, no separator, its
// insets): wrapped from outside, the row lost them and drew a glass slab behind every title (gate 6).
struct PinnedRow: ViewModifier {
    @Environment(PinnedRowFrame.self) private var row: PinnedRowFrame?
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { f in
            guard let row else { return }
            row.frame = f
            // Only the first report: after that the rest is taken by the scroll reading at exactly 0, so a fling's first
            // frame (the row already moved, the scroll not yet read) can never be taken for the rest.
            if row.atRest, row.restY == nil || row.latchedBox.size != row.box.size {
                row.restY = f.minY - row.box.minY; row.latchedBox = row.box
            }
        }
    }
}
extension View {
    func pinsTitle<B: View>(_ on: Bool = true, @ViewBuilder _ bar: () -> B) -> some View { modifier(PinnedTitle(on: on, bar: bar())) }
}

// The page fades out just above the tab bar, so nothing reads through its glass ("Chumby Classic" did, on Home, under the
// tabs: Richard's phone, 2026-11-05). A mask on the page, not a band of colour over it: the sea behind stays whole, and
// only the page's own cards and words dissolve as they reach the bar. The bar's own space is the page's bottom safe area,
// so this follows it folded (bar along the foot) and open (rail at the side, only the home indicator below).
// The fade runs from the bar's top edge down its first 18 pt, so a card resting just above the bar is never touched.
// The inset is read on the page itself: a reader inside the mask that ignores the safe area always saw 0, so the fade was
// 0 pt tall and the words read through the bar anyway (r24/r25).
// Typing (12-23). The fade is the tab bar's alone and never follows the keyboard. With the keyboard up the page's
// bottom inset is the keyboard's; the fade used to go up with it and come down after it, and as the keyboard left,
// everything it had covered was blank for a frame or two and then drawn in from the top, once cut mid-glyph (films
// typing-open 25.1, typing-closed 8.9), besides fading the feet off the letters being typed (gate A round 6). So the
// page is whole under the keyboard all the time: the fade stays where the bar is, at the height last read without a
// keyboard. One column, the list keeps a little air clear above the keyboard (`typingPad`); two panes keep none.
private struct TypingAirKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
extension EnvironmentValues { var typingAir: CGFloat { get { self[TypingAirKey.self] } set { self[TypingAirKey.self] = newValue } } }
private struct TypingUpKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var typingUp: Bool { get { self[TypingUpKey.self] } set { self[TypingUpKey.self] = newValue } } }
struct TypingPad: ViewModifier {
    @Environment(\.typingAir) private var air
    func body(content: Content) -> some View { content.safeAreaPadding(.bottom, air) }
}
// A field's row, brought clear of the keyboard once the keyboard has taken its room: the least scroll that shows it, in
// every posture. Where iOS has already done it the row is in view and nothing moves. Never to the middle of what is
// left: two panes side by side, that was a second, longer move after iOS's own, past where the list could rest, and
// the pane dropped back (film typing-open 17.9 to 18.2, 12-23).
struct RevealsWhenTyping: ViewModifier {
    @Environment(\.typingUp) private var keys
    let id: String, on: Bool, scroll: ScrollViewProxy
    func body(content: Content) -> some View {
        content.onChange(of: on && keys) { _, up in
            guard up else { return }
            Task { @MainActor in
                // A beat later: the lists have the keyboard's room by then.
                try? await Task.sleep(nanoseconds: 60_000_000)
                withAnimation(.snappy) { scroll.scrollTo(id) }
            }
        }
    }
}
extension View {
    func typingPad() -> some View { modifier(TypingPad()) }
    func revealsWhenTyping(_ id: String, on: Bool, in scroll: ScrollViewProxy) -> some View { modifier(RevealsWhenTyping(id: id, on: on, scroll: scroll)) }
}
struct TabBarFade: ViewModifier {
    static let fade: CGFloat = 18
    // A bottom inset this tall is the keyboard's (the tab bar's is under 100 pt, the smallest keyboard over 200).
    static let keyboardFrom = CGFloat(FootInset.keyboardFrom)
    // A pushed page open in portrait: its rows also fade out under the top bar (Back and the clock), never scrolling sharp
    // against Back so a heading read as Back's label (designer, 11-11: "< Awake before it starts").
    var top = false
    @State private var inset: CGFloat = 0
    // The bottom inset as last read with no keyboard up: the bar's own, which is all the fade goes by.
    @State private var barInset: CGFloat = 0
    @State private var topInset: CGFloat = 0
    @State private var typed = false
    func body(content: Content) -> some View {
        content
            .environment(\.typingUp, inset > Self.keyboardFrom)
            // Given with the first keyboard and kept till the page is left: taken back as the keyboard went, the list came
            // down 20 pt by itself a quarter of a second after it (film, 12-24).
            .environment(\.typingAir, typed ? Self.fade + 8 : 0)
            .onDisappear { typed = false }
            // The keyboard's coming and going ease the air above it in and out; the fade is not theirs to move.
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { v in
                let bar = CGFloat(FootInset.bar(was: Double(barInset), read: Double(v)))
                if bar != barInset { barInset = bar }
                if abs(v - inset) > 100 { withAnimation(.easeOut(duration: 0.25)) { inset = v; if v > Self.keyboardFrom { typed = true } } }
                else { inset = v }
            }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topInset = $0 }
            .mask {
            GeometryReader { _ in
                // Fades over the 18 pt above the bar's top edge, and nothing at all from that edge down, so no word reads
                // through the bar. Only where a tab bar runs across the foot (an inset that tall); elsewhere, no mask.
                let bar = barInset > 40
                VStack(spacing: 0) {
                    if top && topInset > 0 {
                        Color.clear.frame(height: max(0, topInset - Self.fade))
                        LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
                    }
                    Color.black
                    if bar {
                        LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
                        Color.clear.frame(height: barInset)
                    }
                }
            }
            .ignoresSafeArea()
        }
    }
}

// The page's own height. It used to be taken less its safe-area insets, but its frame already leaves them out (it runs
// from under the status bar's inset to the top of the tab bar or the home indicator's inset, measured in all three
// postures), and the insets came off twice: open upright the fit read 621 pt of the 786 there are, folded 610 of 644,
// open flat 601 of 635. That held the wordmark, octopus and device at their 250 pt floor folded and open upright
// (Richard, 11-21: "chumby logo now too small revert back to old size").
// With it, how far the page's content still runs on under the bottom bar or the home indicator, where a line would be
// seen half (the bottom inset, as the page reads it).
struct HomeRoomReader: ViewModifier {
    let set: (CGFloat, CGFloat) -> Void
    func body(content: Content) -> some View {
        content.onGeometryChange(for: [CGFloat].self) { [$0.size.height, $0.safeAreaInsets.bottom] } action: { v in
            SwipeLog.mark("home room \(Int(v[0])) under \(Int(v[1]))")
            set(v[0], v[1])
        }
    }
}

extension View {
    // The room a scroll page has for its content: its own frame, which is already clear of the status bar, the tab bar
    // and the home indicator.
    func homeRoom(_ set: @escaping (CGFloat, CGFloat) -> Void) -> some View { modifier(HomeRoomReader(set: set)) }
    // Each tab paints its own sea: the system tab view is opaque behind its content. Only the tab on screen drifts.
    func overSea(active: Bool = true, shown: Bool = true) -> some View {
        self.background { if shown { ZStack { SeaBackground(active: active); GhostOctopus(active: active) }.ignoresSafeArea() } }
    }
    // A tab's own root page: its title is the first row, so no empty bar sits above it and every tab starts at the same
    // height. Pages pushed over it have the system's bar, with its Back.
    func tabPage(_ tab: Int, _ model: ChumbyModel) -> some View {
        // Held at its size and safe area while the edge swipe moves it (Shared/Duo.swift HoldsWhileMoving): the tab coming
        // back under a page swiped off slides in whole instead of re-flowing its rows as it goes (later list 11-24, 12).
        self.holdsWhileMoving("tab \(tab)").modifier(TabBarFade(top: tab != 0)).overSea(active: model.tab == tab).pageLog("tab \(tab)")
            // Its name for the system (Back over a page pushed from it, and the long press on Back), its bar hidden.
            .navigationTitle(RootView.titles[tab] ?? "")
            .toolbar(.hidden, for: .navigationBar)
            .background { TabTop.Marker(tab: tab) }
    }
    // For the build's films of Back (-swipeLog YES, never on the phone): where this view is, its size and its safe area,
    // each time any of them changes, to the swipe log. A page or a title row that is moved or resized as a page goes back
    // shows there in numbers, between "alarmsPage false" and the next reading at rest.
    @ViewBuilder func pageLog(_ name: String) -> some View {
        if SwipeLog.on {
            background {
                Color.clear.onGeometryChange(for: PageReading.self) { PageReading(frame: $0.frame(in: .global), insets: $0.safeAreaInsets) } action: { r in
                    SwipeLog.note(String(format: "%@ x %.1f y %.1f size %.1fx%.1f insets t%.1f l%.1f b%.1f r%.1f", name, r.frame.minX, r.frame.minY, r.frame.width, r.frame.height, r.insets.top, r.insets.leading, r.insets.bottom, r.insets.trailing))
                }
            }
        } else { self }
    }
}
struct PageReading: Equatable { var frame: CGRect; var insets: EdgeInsets }

// MARK: - The shell
// System tabs get Liquid Glass and move to the Duo's right edge by themselves.
struct RootView: View {
    @EnvironmentObject var model: ChumbyModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.horizontalSizeClass) private var size
    static let tabs: [RailItem] = [
        RailItem(value: 0, title: "my chumby", asset: "OctoTab", fit: 34),
        RailItem(value: 1, title: "channels", symbol: "tv"),
        RailItem(value: 2, title: "alarms", symbol: "alarm"),
        RailItem(value: 3, title: "sounds", symbol: "music.note"),
        RailItem(value: 4, title: "tinker", symbol: "wrench.adjustable"),
    ]
    // Each tab root's name, for the system's Back and its history menu (the pages draw their own headings).
    static let titles = [0: "My Chumby", 1: "Channels", 2: "Alarms", 3: "Sounds", 4: "Tinker"]
    @ViewBuilder func page(_ t: Int) -> some View {
        switch t {
        case 0: HomeTab()
        case 1: ChannelsTab()
        case 2: AlarmsTab()
        case 3: SoundsTab()
        default: TinkerTab()
        }
    }
    var body: some View {
        let covered = model.ringCover
        PaneReader {
            ZStack {
                // The sea's own base colour under everything, so the first frame matches the launch screen; and the sea itself
                // (held still) over it, so anywhere a tab's page hasn't yet reached shows sea, never the system's black.
                ChumbyPalette.sea(scheme == .dark)[0].ignoresSafeArea()
                SeaBackground(active: false).ignoresSafeArea()
                #if canImport(UIKit)
                GroundPaint().frame(width: 0, height: 0)
                #endif
                // The system's own tabs, placed by iOS: down the side strip folded and open in landscape, a bar along the
                // foot open upright (HIG, iPhone Duo, "Vertical controls"; Richard, 2026-11-23: "in line with latest ios
                // documentation on everything"). Tapping the tab in front again takes it back to its start (retap).
                TabView(selection: TabReset.binding($model.tab) { retap($0) }) {
                    ForEach(Self.tabs) { it in
                        Tab(value: it.value) {
                            NavigationStack { page(it.value).tabPage(it.value, model) }
                        } label: { it.label }
                    }
                }
                .onChange(of: model.tab) { _, t in Haptic.fire(.tick); UserDefaults.standard.set(t, forKey: "tab"); if t == 2 { ChumbyNotify.shared.clearDelivered() } }
            }
            .modifier(PaneHold())
            .tint(ChumbyPalette.acc(scheme == .dark))
            .foregroundStyle(ChumbyPalette.ink(scheme == .dark))
            // Under the ringing page nothing on a tab moves: whatever a ring's start, snooze or end changes here is in
            // its place at once, so when the page goes the tab under it is whole and still (12-23, film
            // stopqueued-openup: the ring ended under the page, and Home came back with its ringing card fading, the
            // device left where a ring puts it and no next alarm).
            .transaction { t in if covered { t.animation = nil; t.disablesAnimations = true } }
        }
        .onAppear {
            BackFinder.start()
            if ["ringscreen", "ringfail", "ringpagedemo", "ringpagestop", "ringpageend"].contains(ChumbyModel.pose) { model.ringScreen = true }
            if let t = ChumbyNotify.shared.takeRingTap() { model.openRing(hint: t.hint) }
        }
        .onReceive(NotificationCenter.default.publisher(for: RingDesk.confirmedNote).receive(on: DispatchQueue.main)) { n in
            model.ringConfirmedElsewhere(stop: n.userInfo?["stop"] as? Bool ?? true, until: (n.userInfo?["until"] as? Double).flatMap { $0 > 0 ? $0 : nil })
        }
        .onReceive(NotificationCenter.default.publisher(for: RingDesk.pressNote).receive(on: DispatchQueue.main)) { _ in model.ringPressChanged() }
        .onReceive(NotificationCenter.default.publisher(for: ChumbyBackupAlarm.upNote).receive(on: DispatchQueue.main)) { _ in model.phoneAlarmChanged() }
        // The Chumby says it holds a press for its panel (slow, or restarting): the page says so in place of "Stopping…".
        .onReceive(NotificationCenter.default.publisher(for: RingDesk.waitingNote).receive(on: DispatchQueue.main)) { _ in model.ringWaiting() }
        .onReceive(NotificationCenter.default.publisher(for: RingDesk.gaveUpNote).receive(on: DispatchQueue.main)) { _ in model.ringStopGaveUp() }
        .onReceive(NotificationCenter.default.publisher(for: RingDesk.cannotNote).receive(on: DispatchQueue.main)) { n in model.ringCannotReach(stop: n.object as? String != RingDesk.Kind.snooze.rawValue) }
        .fillCover(isPresented: $model.needsAddress) { ConnectionView().environmentObject(model).interactiveDismissDisabled(model.api == nil) }
        // The Chumby's backup birdsong, looked for while the app is up (ChumbyBirdsong.swift).
        .task { await model.watchBirdsong() }
        // For the build's film of a second tap on the tab (never on the phone): the tab scrolled down, then tapped again.
        // For the build's film of the octopus coming back (never on the phone): Home, Alarms, Home, Sounds, Home.
        .task {
            guard ChumbyModel.pose == "tabhop" else { return }
            for t in [2, 0, 3, 0] { try? await Task.sleep(nanoseconds: 3_000_000_000); model.tab = t }
        }
        // For the build's check (never on the phone): the launch screen itself laid over the app for 5 s, the background held
        // where it starts, then taken away. A picture of each shows whether the background is the same in both.
        .task {
            #if canImport(UIKit)
            guard ChumbyModel.pose == "launchcheck" else { return }
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
            let w = UIWindow(windowScene: scene)
            w.windowLevel = .alert
            w.rootViewController = UIStoryboard(name: "ChumbyLaunch", bundle: nil).instantiateInitialViewController()
            w.isHidden = false
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            w.isHidden = true
            #endif
        }
        .task {
            guard ChumbyModel.pose == "retap" else { return }
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            TabTop.scrollDown(model.tab)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            retap(model.tab)
        }
    }
    // The tab he's on, tapped again (Richard, 2026-11-14: "have a natural go back to top when press tab button like how
    // other apple apps do it"). With a page pushed (Alarms' Calendar settings or a day) the tap pops it, sliding as the
    // system does (ruling 11-10: "navigation always animates"). Scrolled down, the page glides back to its top as Apple's
    // apps do, keeping everything on it; it was rebuilt, which cut to the top with no motion. At its top and root nothing moves.
    func retap(_ t: Int) {
        if t == 2 && model.alarmsPage { model.alarmsPage = false; return }
        // Any other page pushed on the tab goes back the same way; else the lists glide up; at the top nothing moves and the
        // tab is never rebuilt.
        if TabTop.pop(t) { return }
        _ = TabTop.scroll(t)
        // Home again: the octopus answers, as it does to a tap.
        if t == 0 { model.homePoke = Date() }
    }
}

#if canImport(UIKit)
// Launch, 12-08 ("part of the screen black, and then it sizes itself"): the window and the system's tab and navigation
// controllers are opaque and start black, and the pages paint their own sea over them a frame after the first layout. Painting
// them in the sea's base colour (the launch screen's own) before the first frame leaves nothing black to show.
struct GroundPaint: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Painter { Painter() }
    func updateUIViewController(_ vc: Painter, context: Context) { vc.paint() }
    final class Painter: UIViewController {
        static let ground = UIColor { t in UIColor(ChumbyPalette.sea(t.userInterfaceStyle == .dark)[0]) }
        override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); paint() }
        override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); paint() }
        func paint() {
            view.window?.backgroundColor = Self.ground
            var top: UIViewController = self
            while let p = top.parent { top = p }
            top.view.backgroundColor = Self.ground
            Self.walk(top)
        }
        static func walk(_ vc: UIViewController) {
            if vc is UITabBarController || vc is UINavigationController { vc.view.backgroundColor = ground }
            for c in vc.children { walk(c) }
        }
    }
}
#endif
// "Can’t reach the Mac · last seen 7:12" (or "Not answering") as a row under a page's title, never floating over the list; a tap says what to do.
struct ReachRow: View {
    @EnvironmentObject var model: ChumbyModel
    @State private var open = false
    var seen: String { model.seenAt.map { " · last seen " + seenText($0) } ?? "" }
    var body: some View {
        if model.unreachable {
            chip
                .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 2, leading: 6, bottom: 6, trailing: 6))
        }
    }
    var chip: some View {
        Button { withAnimation(.snappy) { open.toggle() } } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    // Amber for the route (the alarm isn't known to be at risk), red only for the Chumby itself.
                    Circle().fill(model.dead ? Color.red : ChumbyPalette.away).frame(width: 8, height: 8)
                    Text(model.reachWords + seen).font(.custom("Trebuchet MS", size: 15).weight(.bold)).lineLimit(1)
                }
                if open {
                    Text(model.dead ? model.deadText : "Showing what the Chumby last said. It may be fine. Check this phone’s connection to home.")
                        .font(.custom("Trebuchet MS", size: 15)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 300, alignment: .leading)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .glass(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows what to do")
    }
}
func seenText(_ d: Date) -> String {
    Calendar.current.isDateInToday(d) ? d.formatted(date: .omitted, time: .shortened) : d.formatted(.dateTime.weekday(.abbreviated).hour().minute())
}

struct ConnectionView: View {
    @EnvironmentObject var model: ChumbyModel
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("http://chumby.local", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: { SectionHead(icon: "network", text: "Chumby address") }
            }
            .scrollIndicators(.hidden)
            .navigationTitle("Connection").navigationBarTitleDisplayMode(.inline)
            // Its one button, Connect, in a bar across the top with the title (horizontalBars).
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Connect") {
                        model.address = address.trimmingCharacters(in: .whitespacesAndNewlines)
                        if model.api != nil { model.needsAddress = false; model.start(); dismiss() }
                    }.disabled(address.isEmpty)
                }
            }
            .onAppear { address = model.address }
        }
    }
}

// MARK: - The octopus
struct SkewEffect: GeometryEffect {
    var skew: CGFloat, anchorY: CGFloat
    var animatableData: CGFloat { get { skew } set { skew = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(a: 1, b: 0, c: tan(skew), d: 1, tx: -tan(skew) * size.height * anchorY, ty: 0))
    }
}
struct Bubble: Identifiable { let id = UUID(); let x: CGFloat, size: CGFloat, dx: CGFloat, delay: Double, born: Date }

struct LiveOctopus: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    @EnvironmentObject var model: ChumbyModel
    let squishedAt: Date?
    var scale: CGFloat = 1
    @State private var motion = OctoMotion()
    // How far his top edge may ever rise above where he rests, whatever bob, wobble or hop is playing: the wordmark sits just past it.
    var headroom: CGFloat = .infinity
    static let knee: CGFloat = 6
    // His top edge's lift, eased into the headroom past the knee so a hop slows to a stop instead of hitting a flat ceiling.
    func clamped(_ rise: CGFloat) -> CGFloat {
        let k = min(Self.knee, headroom)
        guard rise > k, headroom.isFinite, headroom > k else { return min(rise, headroom) }
        return k + (headroom - k) * (1 - exp(-(rise - k) / (headroom - k)))
    }
    var body: some View {
        // Ringing, he wobbles hard; gone quiet, he sinks a little with his eyes shut.
        // Only when the Chumby itself has gone quiet: a route this phone can't use says nothing about him (2026-11-11).
        let asleep = model.dead
        let ringing = !model.unreachable && (model.sys.ringing.map { !$0.snoozed } ?? false)
        // Every display frame (it was 30 a second, which stepped on a 120 Hz screen).
        TimelineView(.animation(paused: still || model.tab != 0)) { ctx in
            // His motion is carried forward frame by frame (OctoMotion), never worked out from the clock: worked out from
            // the clock he jumped whenever his mood changed (a ring starting, snoozed or stopped; the Chumby going quiet
            // or coming back), since each mood has its own pace, and again on coming back to Home, having stood still
            // while the clock ran on (Richard, 11-20: "the octopus sometimes glitches").
            let m = motion.step(ctx.date.timeIntervalSinceReferenceDate, asleep: asleep, ringing: ringing)
            // The same curves as the web app's CSS: ease-in-out both ways, as a sine.
            // Asleep he bobs less and a little higher, so the tips of his arms stay well clear of the bezel (about 8 pt).
            let bob = -m.bob * scale * (0.5 - 0.5 * cos(m.bobPhase)) - m.sink
            let swing = 0.5 - 0.5 * cos(m.swingPhase)
            let wave = swing * 2 - 1
            let lift = swing
            let cycle = m.blinkAt / 5.3
            let wink: CGFloat = cycle > 0.94 ? (cycle < 0.97 ? 1 - (cycle - 0.94) / 0.03 * 0.94 : 0.06 + (cycle - 0.97) / 0.03 * 0.94) : 1
            let blink = min(wink, m.lid)
            let (sx, sy, dy0) = squish(at: ctx.date)
            let dy = dy0 * scale
            let stretch = 1 + m.stretch * lift
            // Where his top edge lands after the stretch (anchored 16% down), the squish (anchored 90% down) and the bob;
            // the skew only leans him sideways. Any lift past the headroom is taken back off the offset.
            let h = 92 * scale * ChumbyArt.octBox.height / ChumbyArt.octBox.width
            let top = 0.9 * h + (0.16 * h * (1 - stretch) - 0.9 * h) * sy + bob + dy
            let rise = max(0, -top)
            OctopusMark(color: ChumbyPalette.oct(scheme == .dark), blink: blink)
                .scaleEffect(x: 1, y: stretch, anchor: UnitPoint(x: 0.5, y: 0.16))
                .modifier(SkewEffect(skew: CGFloat(wave) * m.lean * .pi / 180, anchorY: 0.16))
                .scaleEffect(x: sx, y: sy, anchor: UnitPoint(x: 0.5, y: 0.9))
                .offset(y: bob + dy + (rise - clamped(rise)))
                .opacity(m.ink)
        }
    }
    func squish(at now: Date) -> (CGFloat, CGFloat, CGFloat) {
        guard let squishedAt else { return (1, 1, 0) }
        let p = now.timeIntervalSince(squishedAt) / 0.62
        guard p >= 0, p < 1 else { return (1, 1, 0) }
        func mix(_ a: CGFloat, _ b: CGFloat, _ k: Double) -> CGFloat { a + (b - a) * CGFloat(k * k * (3 - 2 * k)) }
        if p < 0.28 { let k = p / 0.28; return (mix(1, 1.28, k), mix(1, 0.68, k), mix(0, 12, k)) }
        if p < 0.62 { let k = (p - 0.28) / 0.34; return (mix(1.28, 0.86, k), mix(0.68, 1.2, k), mix(12, -20, k)) }
        let k = (p - 0.62) / 0.38
        return (mix(0.86, 1, k), mix(1.2, 1, k), mix(-20, 0, k))
    }
}
// The octopus's motion, carried from one frame to the next. Each mood has its own pace and reach (calm, ringing,
// asleep); the phases move on by the time since the last frame at the pace of the moment, and the reaches ease to
// the mood's over a quarter second, so a change of mood bends his motion and never breaks it. A frame after a pause
// (another tab, the app in the background) counts as one frame, so he carries on from where he stood.
final class OctoMotion {
    struct Pose { var bobPhase = 0.0, swingPhase = 0.0, blinkAt = 0.0; var bob: CGFloat = 7, sink: CGFloat = 0, lean: CGFloat = 4.5, stretch: CGFloat = 0.035, lid: CGFloat = 1; var ink = 1.0 }
    private var last: TimeInterval?
    private var pose = Pose()
    func step(_ t: TimeInterval, asleep: Bool, ringing: Bool) -> Pose {
        let bob: CGFloat = asleep ? 3 : 7, sink: CGFloat = asleep ? 5 : 0, lean: CGFloat = ringing ? 11 : 4.5, stretch: CGFloat = ringing ? 0.08 : 0.035
        let lid: CGFloat = asleep ? 0.06 : 1, ink = asleep ? 0.75 : 1.0
        guard let was = last else {
            last = t
            pose.bob = bob; pose.sink = sink; pose.lean = lean; pose.stretch = stretch; pose.lid = lid; pose.ink = ink
            return pose
        }
        let dt = min(max(t - was, 0), 1.0 / 20)
        last = t
        pose.bobPhase = (pose.bobPhase + dt * 2 * .pi / (asleep ? 7 : ringing ? 0.9 : 4.2)).truncatingRemainder(dividingBy: 2 * .pi)
        pose.swingPhase = (pose.swingPhase + dt * 2 * .pi / (ringing ? 0.32 : 3)).truncatingRemainder(dividingBy: 2 * .pi)
        pose.blinkAt = (pose.blinkAt + dt).truncatingRemainder(dividingBy: 5.3)
        let k = CGFloat(1 - exp(-dt / 0.25))
        pose.bob += (bob - pose.bob) * k; pose.sink += (sink - pose.sink) * k
        pose.lean += (lean - pose.lean) * k; pose.stretch += (stretch - pose.stretch) * k
        pose.lid += (lid - pose.lid) * k; pose.ink += (ink - pose.ink) * Double(k)
        return pose
    }
}
// Snoozing: a ring of water round the octopus that drains as the snooze runs out.
// Always there, faded and grown in by `shown`, which moves in the same spring as the device's drop, so the ring
// never pops in on one frame. While it fades out it keeps the water level it had.
struct SnoozeRing: View {
    @EnvironmentObject var model: ChumbyModel
    var shown: CGFloat
    @State private var kept: Double = 1
    func left(_ now: Date) -> Double {
        guard let r = model.sys.ringing, r.snoozed, !model.unreachable else { return kept }
        return model.snoozeEnds.map { end in
            let total = Double(model.state.alarms.first { $0.name == r.name }?.snooze ?? "") ?? 9
            return min(max(end.timeIntervalSince(now) / (total * 60), 0), 1)
        } ?? 1
    }
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let l = left(ctx.date)
            ZStack {
                Circle().stroke(ChumbyPalette.hex(0x79bbff).opacity(0.18), lineWidth: 5)
                Circle().trim(from: 0, to: l).stroke(ChumbyPalette.hex(0x79bbff).opacity(0.75), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .scaleEffect(0.85 + 0.15 * shown)
        .opacity(shown)
        .allowsHitTesting(false)
        .accessibilityHidden(shown < 0.5)
        // Noted each second while snoozed, so once stopped it fades out at the level it was showing.
        .task(id: model.sys.ringing?.snoozed == true) {
            while model.sys.ringing?.snoozed == true && !Task.isCancelled {
                kept = left(Date())
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }
}

// MARK: - My Chumby
// The width Home's device settled on in this posture, kept for the next launch. Keyed by the screen's size, which tells the
// Duo's folded, open upright and open flat apart; used only as the first frame's guess: the live reading still corrects it.
enum HomeFit {
    private static var key: String {
        #if canImport(UIKit)
        let b = UIScreen.main.bounds.size
        return "homeFit-\(Int(b.width))x\(Int(b.height))"
        #else
        return "homeFit"
        #endif
    }
    static func load() -> (width: CGFloat, room: CGFloat)? {
        guard let a = UserDefaults.standard.array(forKey: key) as? [Double], a.count == 2, a[0] >= 250, a[0] <= 340, a[1] > 0 else { return nil }
        return (CGFloat(a[0]), CGFloat(a[1]))
    }
    static func save(width: CGFloat, room: CGFloat) {
        guard room > 0, width >= 250 else { return }
        let a = [Double(width), Double(room)]
        if (UserDefaults.standard.array(forKey: key) as? [Double]) != a { UserDefaults.standard.set(a, forKey: key) }
    }
}

struct HomeTab: View {
    @EnvironmentObject var model: ChumbyModel
    @Environment(\.paneLayout) private var wide
    @Environment(\.colorScheme) private var scheme
    @AppStorage("welcomed") private var welcomed = false
    @State private var moreInfo = false
    @State private var say: String?
    @State private var line = 0
    @State private var squishedAt: Date?
    @State private var ink: (CGPoint, UUID)?
    @State private var bubbles: [Bubble] = []
    @State private var goneAt: Date?
    @State private var demoed = false
    // A finger on his line keeps it up; it goes a moment after the finger lifts.
    @State private var holding = false
    // What he says to a tap: short (one line over the octopus), warm, in his own lowercase voice (Richard, 11-24: "many
    // more"). Dealt as a shuffled deck kept across launches (OctoDeck), so none comes round again until all have.
    static let lines = [
        "chumbalicious!", "welcome back.", "enjoy tinkering?", "wake up to your internet life", "eight arms, one job",
        "squeeze me!", "blub.", "i run on 175 MHz and vibes", "hi hi hi!", "oh! it's you.", "missed you.",
        "eight arms, all waving", "you look rested.", "sleep well tonight?", "i kept the clock warm.", "hug? i have spares.",
        "tickles!", "boop.", "glub glub.", "ink-redible to see you", "i'll wake you, promise.", "five more minutes?",
        "the alarms are in good hands", "eight hands, actually", "dream of the sea.", "stay cosy.", "that's my best side.",
        "you again! yay.", "i was just napping.", "squish acknowledged.", "my favourite human.", "you're doing great.",
        "drink some water!", "one tap = one smile", "i'm not ticklish. ok, i am.", "hello from the deep.",
        "glad you're here.", "everything's ticking.", "made with 100% octopus", "small screen, big heart",
        "shh, the clock's thinking", "beep boop, said fondly", "i saved you a song.", "good morning-ish!",
        "night owl? me too.", "bubbles on the house.", "pet the octopus: done.", "you found me!", "it's a good day for it.",
        "all eight arms say hi", "take it easy today.", "don't forget to stretch.", "i believe in you.", "rise and shine. later.",
        "softly does it.", "a little squeeze helps.", "home sweet home.", "tap me anytime.", "blub blub, friend.",
        "wiggle wiggle.", "proudly made of pixels", "high eight!",
    ]
    var dark: Bool { scheme == .dark }
    var ringing: Bool { !model.unreachable && (model.sys.ringing.map { !$0.snoozed } ?? false) }

    func poke() {
        model.tick()
        squishedAt = Date()
        line += 1
        let text = Self.lines[OctoDeck.next(count: Self.lines.count)]
        holding = false     // a new line never inherits a finger that was on the old one
        withAnimation(.spring(duration: 0.4, bounce: 0.35)) { say = text }
        puff(7)
        hideSay(after: OctoSay.onScreen(text), line: line)
    }
    // Puts line `n` away after `secs`, unless another line has come since or a finger is on it (then after it lifts).
    func hideSay(after secs: TimeInterval, line n: Int) {
        Task {
            try? await Task.sleep(nanoseconds: UInt64(secs * 1_000_000_000))
            guard line == n, say != nil, !holding else { return }
            withAnimation(.spring(duration: 0.3)) { say = nil }
        }
    }
    // His line: a glass capsule over his head. A tap puts it away; held, it stays until the finger lifts.
    func sayBubble(_ text: String) -> some View {
        Text(text).font(.custom("Trebuchet MS", size: 15).weight(.bold)).lineLimit(1).fixedSize()
            .padding(.horizontal, 15).padding(.vertical, 7).glass(18)
            .contentShape(Capsule())
            .onTapGesture { withAnimation(.spring(duration: 0.3)) { say = nil } }
            .onLongPressGesture(minimumDuration: 60, maximumDistance: 40, perform: {}, onPressingChanged: { down in
                holding = down
                if !down { hideSay(after: 1.2, line: line) }
            })
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Dismisses")
    }
    func puff(_ n: Int) {
        let now = Date()
        bubbles.removeAll { now.timeIntervalSince($0.born) > 2.2 }
        bubbles += (0..<n).map { _ in Bubble(x: .random(in: 0...1), size: .random(in: 8...28), dx: .random(in: -40...40), delay: .random(in: 0...0.25), born: now) }
    }

    // The web app's proportions: the octopus is 92 wide on a 380 stage and sits 58 above its top edge.
    // The device is sized from the room, one width per posture, for the tallest everyday state (a moved ring's card, the
    // re-skip note, a nap, a ring), so Skip and Undo never resize it. It is wide as it can be until the last control under
    // it ends at least 16 pt above the bottom of the room (never under 250); open flat, where the controls are in the other
    // pane, until the caption does. Measured, not guessed: that foot against the room, which only ever narrows the width
    // within a posture (a new room starts over).
    // One column, the fit ends on the controls, not on the caption under them (Richard, 11-21, on the build of 8fc3cdf:
    // "chumby logo now too small revert back to old size"). Ending on the caption took the wordmark, octopus and device
    // down to the 250 floor folded and nearly so open upright; the caption now waits just below the fold, a scroll away.
    // Both start from what this posture settled on at the last launch (HomeFit), so the device is at its final size in the
    // first frame instead of drawing at 330 and narrowing a frame later (Richard, 12-08: at launch it "sizes itself really quickly").
    @State private var fitWidth: CGFloat? = HomeFit.load()?.width
    @State private var fitRoom: CGFloat = HomeFit.load()?.room ?? 0
    @State private var controlsFoot: CGFloat = 0
    @State private var slotFoot: CGFloat = 0
    // The stage's width when each foot was read: a reading taken before the last change of width is worked from the width
    // it was taken at. Worked from the new width instead, a stale reading narrowed the device a second time (the build's
    // log, 11-21: 330 → 273 → 250 folded, where 273 fits).
    @State private var slotWidth: CGFloat = 0
    // Whether the controls' foot was read while a ring held Home (its card in the slot, the snooze ring's room made).
    @State private var slotRing = false
    // While a ring holds Home, folded and open upright, the device may narrow further so Stop is on screen; the width at
    // rest is kept apart and comes back on Stop. Home at rest is never sized by a ring's card (it is about 75 pt taller
    // than the next alarm's): before, one ring narrowed the device for the rest of the posture.
    @State private var ringFit: CGFloat?
    // The next alarm's card as it stands, for the card that takes its place.
    @State private var gelHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var captionWidth: CGFloat = 0
    @State private var room: CGFloat = 0
    @State private var under: CGFloat = 0
    static let footMargin: CGFloat = 16, minStage: CGFloat = 250, maxStage: CGFloat = 330, wideStage: CGFloat = 340
    // Allowance for the tallest everyday state over the one measured.
    static let tallestExtra: CGFloat = 40
    // At the narrowest the caption may still not fit: then it is pushed wholly below the room (never half in it).
    @State private var captionPush: CGFloat = 0
    @State private var captionHeight: CGFloat = 0
    // How far the caption's foot moves per point of stage width: the octopus's lift (58/380) and the device's own height.
    static let footPerWidth: CGFloat = 58.0 / 380 + 325.0 / 371
    var maxWidth: CGFloat { wide ? Self.wideStage : Self.maxStage }
    var stageWidth: CGFloat { min(fitWidth ?? maxWidth, slotHeld && !wide ? (ringFit ?? maxWidth) : maxWidth, maxWidth) }
    func refit() {
        guard room > 0, controlsFoot > 0, wide || slotFoot > 0 else { return }
        if abs(fitRoom - room) > 1 { fitRoom = room; fitWidth = nil; ringFit = nil }
        let w = stageWidth
        // A ring's reading sizes only the ring's width; one taken at rest, only the width at rest. A reading left from the
        // other state (before the page is laid out again) is passed over.
        // (The backup beep's card counts as a ring's here, 12-23: read as Home at rest, it and its note narrowed the
        // device for as long as they stood. It is the next alarm's size, so nothing narrows; with no next alarm under it,
        // the device gives way only as far as its Stop needs.)
        if !wide, slotRing != slotHeld { return }
        if !wide, slotHeld {
            let t = min(maxWidth, max(Self.minStage, slotWidth - (slotFoot + Self.footMargin - room) / Self.footPerWidth)).rounded(.down)
            if t < w - 0.6 { withAnimation(ChumbyModel.homeChange(to: model.sys.ringing)) { ringFit = t } }
            return
        }
        // Sized for Home at rest: the feet are read less the snooze ring's room (taken off as each is measured), so a
        // ring never narrows the device for the rest of the posture.
        let fitFoot = wide ? controlsFoot : slotFoot
        let at = (wide ? captionWidth : slotWidth) > 0 ? (wide ? captionWidth : slotWidth) : w
        let target = min(maxWidth, max(Self.minStage, at - (fitFoot + Self.tallestExtra + Self.footMargin - room) / Self.footPerWidth)).rounded(.down)
        if target < w - 0.6 { fitWidth = target }
        SwipeLog.mark("home fit room \(Int(room)) slot \(Int(slotFoot))@\(Int(slotWidth)) caption \(Int(controlsFoot)) w \(Int(w)) target \(Int(target)) wide \(wide)")
        // Where the caption would stand at the width it ends up with.
        let end = min(target, w)
        let foot = controlsFoot - ((captionWidth > 0 ? captionWidth : w) - end) * Self.footPerWidth
        let top = foot - captionHeight
        // Wholly below: past the bottom bar or the home indicator too, where the page still draws (the room's own foot left
        // it half seen there, folded).
        // Richard, 11-23 ("too much space between the two elements", Home scrolled): the caption is no longer pushed wholly
        // below the fold. Scrolled into view, that push left about 100 pt of empty ground between the next alarm and
        // "Chumby Classic". It now always sits one section gap under the controls, and may meet the fold at rest.
        _ = top
        if captionPush != 0 { captionPush = 0 }
        HomeFit.save(width: fitWidth ?? maxWidth, room: room)
    }
    var k: CGFloat { stageWidth / 380 }
    var ringSize: CGFloat { 92 * k * 1.15 }
    var octHeight: CGFloat { 92 * k * ChumbyArt.octBox.height / ChumbyArt.octBox.width }
    var ringLift: CGFloat { -(ringSize - octHeight) / 2 - 2 }
    var snoozing: Bool { !model.unreachable && model.sys.ringing?.snoozed == true }
    // Top to bottom, all hung off the device so nothing outside can shift one against another:
    // 16 pt margin, the 30 pt wordmark, 14 pt of clear air, the octopus (top 58k + 15 above the device), the device.
    // Of those 14 pt the octopus may rise 8 at most (bob, wobble, hop, clamped in LiveOctopus), so 6 always stay clear.
    static let wordTop: CGFloat = 16, wordHeight: CGFloat = 30, headroom: CGFloat = 8, clearance: CGFloat = 6
    var restGap: CGFloat { Self.headroom + Self.clearance }
    var octLift: CGFloat { 58 * k + 15 }
    // The snooze ring stands this far above the octopus's top: its extra size, its 2 pt lift and half its 5 pt stroke.
    var ringRise: CGFloat { ringSize - octHeight + 2 + 2.5 }
    // The room the snooze ring needs above the octopus is made when a ring starts, not on Snooze, so the ring comes and
    // goes over a still stage: made only while snoozed, the octopus, device and caption dropped about 20 pt on Snooze
    // (gate, 11-18). The ring's top keeps the same 6 pt clear of the wordmark.
    var snoozeK: CGFloat { snoozing ? 1 : 0 }
    // Kept from the moment an alarm rings until it is stopped, so Snooze itself still moves nothing; at rest the 14 pt
    // gap is back (Richard, 11-21: the logo "too small" with the room always kept, which also pushed everything down
    // about 20 pt). It comes and goes in the ring change's own spring, with the ringing card.
    var ringHolds: Bool { model.sys.ringing != nil }
    // The slot under the remote holds a card with Stop on it: a ring's, or the backup beep's.
    var slotHeld: Bool { ringHolds || model.birdsong != nil }
    var snoozeRoom: CGFloat { ringHolds ? max(0, ringRise + Self.clearance - restGap) : 0 }
    // From the octopus's top up to the wordmark's foot.
    var wordGap: CGFloat { restGap + snoozeRoom }
    // How high a bubble may rise, from the octopus's centre: fully gone 8 pt below the wordmark's foot (the y's tail
    // included), so none ever crosses a letter.
    static let bubbleAir: CGFloat = 8
    var bubbleCeiling: CGFloat { -(octHeight / 2 + wordGap - Self.bubbleAir) }
    // A box the octopus's size, where he rests, for hanging things off his centre.
    func atOctopus<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        Color.clear.frame(width: 92 * k, height: octHeight).overlay { content() }.offset(y: -octLift)
    }
    var stage: some View {
        Image("Device").resizable().scaledToFit()
            .shadow(color: Color(red: 0.02, green: 0.09, blue: 0.26).opacity(0.45), radius: 22, y: 24)
            .overlay {
                GeometryReader { g in
                    liveScreen
                        .frame(width: g.size.width * 0.6065, height: g.size.height * 0.517)
                        .position(x: g.size.width * (0.1833 + 0.6065 / 2), y: g.size.height * (0.234 + 0.517 / 2))
                }
            }
            // Layers, back to front: octopus, bubbles, wordmark, his speech bubble. The wordmark and octopus never share a
            // point (see wordGap and headroom), and bubbles are gone 8 pt below its foot (bubbleCeiling).
            .overlay(alignment: .top) {
                ZStack {
                    LiveOctopus(squishedAt: squishedAt, scale: k, headroom: Self.headroom).frame(width: 92 * k)
                        // Hung off the octopus, so it never changes where he sits.
                        // Its foot level with the tips of his arms, so it stays above the device too.
                        .overlay {
                            SnoozeRing(shown: snoozeK).frame(width: ringSize, height: ringSize).offset(y: ringLift)
                                .allowsHitTesting(false)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { poke() }
                        .accessibilityLabel("Octopus").accessibilityAddTraits(.isButton)
                    bubbleLayer
                }
                // The octopus sits clear above the device, not on it.
                .offset(y: -octLift)
            }
            .overlay(alignment: .top) {
                wordmark.offset(y: -(octLift + wordGap + Self.wordHeight)).allowsHitTesting(false)
            }
            .overlay(alignment: .top) {
                atOctopus {
                    // The bubble grows up from its own foot, over his head. The lift is on the holder, not the bubble: on
                    // the bubble it put the scale's anchor at his centre, 50 pt below, so each line swept up across him
                    // instead of popping in (11-24, "the text entrance is broken"). Each line is its own view, so a
                    // second tap swaps lines with the same entrance rather than retyping inside the old bubble.
                    ZStack {
                        if let say {
                            sayBubble(say)
                                .id(line)
                                .transition(.asymmetric(insertion: .scale(scale: 0.55, anchor: .bottom).combined(with: .opacity),
                                                        removal: .scale(scale: 0.9, anchor: .bottom).combined(with: .opacity)))
                        }
                    }
                    .offset(y: -46 * k - 8)
                }
                // Only his line takes touches, and only while it's up.
                .allowsHitTesting(say != nil)
            }
            .frame(maxWidth: stageWidth)
            .padding(.top, Self.wordTop + Self.wordHeight + wordGap + octLift)
            // While it rings, bubbles keep coming.
            .task(id: ringing) {
                while ringing && !Task.isCancelled { puff(2); try? await Task.sleep(nanoseconds: 450_000_000) }
            }
            // The picture goes to static, then black, only when the Chumby itself has gone quiet; a route this phone
            // can't use keeps the last picture (2026-11-11 gate: a black screen read as "so it's off?").
            .onChange(of: model.dead) { _, gone in goneAt = gone ? Date() : nil }
            // Stopped: back to the width at rest, in the same move as the ringing card goes.
            .onChange(of: slotHeld) { _, holds in if !holds, ringFit != nil { withAnimation(ChumbyModel.homeChange(to: nil)) { ringFit = nil } } }
            // Going quiet mid-snooze moves him too, in the same spring a ring change would.
            .animation(ChumbyModel.homeChange(to: model.sys.ringing), value: snoozing)
            .onAppear {
                if model.dead && goneAt == nil { goneAt = Date().addingTimeInterval(-5) }
                if let p = model.homePoke, Date().timeIntervalSince(p) < 1.5 { poke() }
                // For the build's film: News chosen on Home's channel capsule (as its menu does it), then over to
                // Channels, whose editor has followed the choice.
                if ChumbyModel.pose == "homechdemo" && !demoed {
                    demoed = true
                    Task {
                        try? await Task.sleep(nanoseconds: 3_000_000_000); model.playChannel("News", id: "homeChannel")
                        try? await Task.sleep(nanoseconds: 3_500_000_000); model.tab = 1
                    }
                }
                // For the build's film: Snooze, then Stop, pressed the way the Lock Screen's card, the notification and
                // Siri press them (ChumbyRingActions, outside this app's own keys), with the app open: Home must follow.
                if ChumbyModel.pose == "ringdoor" && !demoed {
                    demoed = true
                    Task {
                        try? await Task.sleep(nanoseconds: 3_500_000_000); await ChumbyRingActions.snooze(from: "film")
                        try? await Task.sleep(nanoseconds: 4_000_000_000); await ChumbyRingActions.stop(from: "film")
                    }
                }
                // For the build's shots and film: the octopus says a line, which stays long enough to read (12-04).
                if ChumbyModel.pose == "octosay" && !demoed {
                    demoed = true
                    Task { try? await Task.sleep(nanoseconds: 2_000_000_000); poke() }
                }
                // For the build's film: the alarm rings, is snoozed, then stopped.
                if ChumbyModel.pose == "ringdemo" && !demoed {
                    demoed = true
                    Task {
                        try? await Task.sleep(nanoseconds: 3_500_000_000); model.ringSnooze()
                        try? await Task.sleep(nanoseconds: 4_000_000_000); model.ringOff()
                    }
                }
            }
            .onChange(of: model.homePoke) { _, _ in poke() }
    }
    // Under the device: when it was last seen, or what it's busy doing.
    @ViewBuilder var status: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            if let b = model.busy, b.until > ctx.date {
                Text(b.text)
            } else if model.unreachable, !model.ringSaysAway {
                // The same words as the row on the other tabs, so a route failure never reads as the Chumby being off.
                Text(model.reachWords + (model.seenAt.map { " · last seen " + seenText($0) } ?? "")).transition(.opacity)
            }
        }
        .font(.custom("Trebuchet MS", size: 16).weight(.bold)).foregroundStyle(ChumbyPalette.sub(dark))
        .padding(.top, 14)
        if let f = model.failed("screen") { FailNote(text: f, dismiss: model.dismissal("screen")).padding(.top, 8) }
    }
    var bubbleLayer: some View {
        let ceiling = bubbleCeiling
        return TimelineView(.animation(minimumInterval: 1.0 / 30, paused: bubbles.isEmpty)) { ctx in
            ZStack {
                ForEach(bubbles) { b in
                    let p = (ctx.date.timeIntervalSince(b.born) - b.delay) / 1.7
                    let y = 10 - 190 * p * p
                    // Its top edge against the ceiling: gone over the last 14 pt, so none ever comes near the wordmark.
                    let room = (y - b.size * (1 + 0.3 * p) / 2 - ceiling) / 14
                    if p >= 0, p < 1, room > 0 {
                        Circle().fill(RadialGradient(colors: [.white.opacity(0.95), .white.opacity(0.14), ChumbyPalette.hex(0x79bbff).opacity(0.28)], center: UnitPoint(x: 0.32, y: 0.28), startRadius: 0, endRadius: b.size * 0.7))
                            .overlay(Circle().stroke(.white.opacity(0.6), lineWidth: 1))
                            .frame(width: b.size, height: b.size)
                            .scaleEffect(1 + 0.3 * p)
                            .offset(x: (b.x - 0.5) * 92 + b.dx * p, y: y)
                            .opacity((1 - p * p) * min(room, 1))
                    }
                }
            }
        }
        // Cut off at the ceiling too, so not even a bubble's soft edge gets above it.
        .mask { Rectangle().frame(width: 2000, height: 2000).offset(y: 1000 + ceiling) }
        .allowsHitTesting(false)
    }
    var liveScreen: some View {
        GeometryReader { geo in
            ZStack {
                Color(red: 0.04, green: 0.04, blue: 0.05)
                // (The still of the waking screen, for the build, holds it there.)
                if let i = model.shot, ChumbyModel.pose != "waking" { Image(platform: i).resizable().interpolation(.medium) }
                // Before its first picture, the screen wakes as the Chumby's own does: the octopus, breathing on the dark
                // glass, where a spinner was.
                else if !model.unreachable { WakingScreen() }
                // Gone quiet: soft static for a moment, then the screen goes dark.
                if let goneAt { ScreenStatic(since: goneAt) }
                LinearGradient(colors: [.white.opacity(0.17), .clear], startPoint: .topLeading, endPoint: UnitPoint(x: 0.5, y: 0.5)).allowsHitTesting(false)
                if let ink {
                    InkDrop().position(ink.0).id(ink.1)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
            .onTapGesture { p in
                guard !model.unreachable else { return }
                ink = (p, UUID())
                model.cmd("tap", "\(Int(p.x / geo.size.width * 319)),\(Int(p.y / geo.size.height * 239))", id: "screen")
                Task { try? await Task.sleep(nanoseconds: 350_000_000); _ = await model.refreshShot() }
            }
            .accessibilityLabel("The Chumby’s screen, live. Tap to touch it.")
        }
        .pollsScreen(on: 0)
    }
    func spec(_ k: String, _ v: String) -> some View {
        GridRow {
            Text(k).font(.custom("Trebuchet MS", size: 15).weight(.bold)).gridColumnAlignment(.trailing)
            Text(v).font(.custom("Trebuchet MS", size: 15)).foregroundStyle(ChumbyPalette.sub(dark)).gridColumnAlignment(.leading)
        }
    }
    var name: String { Bundle.main.object(forInfoDictionaryKey: "ChumbyName") as? String ?? "" }
    var serial: String { Bundle.main.object(forInfoDictionaryKey: "ChumbySerial") as? String ?? "" }
    var about: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: captionPush)
            // The caption (and the first-run welcome) is what the fit ends on: whole, with air, or not shown at all.
            VStack(spacing: 0) {
                Text("Chumby Classic").font(.custom("Trebuchet MS", size: 30).weight(.bold))
                Text("Black, 3.5-inch, 2008").font(.custom("Trebuchet MS", size: 15)).foregroundStyle(ChumbyPalette.sub(dark)).padding(.top, 2)
                // Said the first time only.
                if !welcomed {
                    Text("Welcome. Tap the screen to touch it; tap the octopus to say hi.").font(.custom("Trebuchet MS", size: 15)).foregroundStyle(ChumbyPalette.sub(dark)).multilineTextAlignment(.center).padding(.top, 12).padding(.horizontal, 16)
                        .onDisappear { welcomed = true }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { captionHeight = $0; refit() }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("homeContent")).maxY } action: { controlsFoot = $0 - captionPush - snoozeRoom; captionWidth = stageWidth; refit() }
            .padding(.bottom, 16)
            Grid(horizontalSpacing: 12, verticalSpacing: 5) {
                if !name.isEmpty { spec("Name", name) }
                spec("Chip", "Freescale i.MX21, ARM926EJ-S")
                spec("Memory", "64 MB")
                spec("Display", "3.5-inch, 320 × 240, touch")
                if !serial.isEmpty { spec("Serial number", serial) }
                spec("Software", "1.7.2 (build 1830)")
            }
            if !wide {
                Button(moreInfo ? "Less Info…" : "More Info…") { withAnimation(.spring(duration: 0.4, bounce: 0.3)) { moreInfo.toggle() } }
                    .font(.custom("Trebuchet MS", size: 16).weight(.bold)).buttonStyle(.glass).padding(.top, 16)
            }
            Color.clear.frame(height: 20)
        }
    }
    var memoryUsed: Double { model.sys.memTotal > 0 ? 1 - Double(model.sys.memFree) / Double(model.sys.memTotal) : 0 }
    // The same meters, colours and percentages as the widgets, a little thicker.
    var more: some View {
        VStack(spacing: 0) {
            infoRow("Awake for", duration(model.sys.up))
            infoRow("Load", String(format: "%.2f", model.sys.load))
            MeterRow(label: "Memory", text: "\(Int((memoryUsed * 100).rounded()))%", value: memoryUsed, color: memoryUsed > 0.92 ? .red : memoryUsed > 0.8 ? .orange : ChumbyPalette.oct(dark))
            if model.sys.wifi >= 0 { MeterRow(label: "Wi-Fi", text: "\(model.sys.wifi)%", value: Double(model.sys.wifi) / 100, color: ChumbyPalette.oct(dark)) }
            else { infoRow("Wi-Fi", "Not connected") }
            // Amber under 100 KB, red under 60: the alarm list and the skip are written here, and stop being saved when it's
            // full. (It warned under 400, so it had been amber since 11-02 and meant nothing.)
            infoRow("Flash storage", "\(model.sys.pspFree) KB free", warn: model.sys.pspFree > 0 && model.sys.pspFree < 100, bad: model.sys.pspFree > 0 && model.sys.pspFree < 60)
            infoRow("Power", model.sys.wall == 1 ? "Wall power" : "Battery")
            infoRow("Unfroze itself", model.sys.resets == 0 ? "Never" : "\(model.sys.resets)× · last " + Date(timeIntervalSince1970: Double(model.sys.resetAt)).formatted(.dateTime.weekday(.abbreviated).hour().minute()))
        }
        .padding(.vertical, 6)
        .card().padding(.bottom, 20)
    }
    func infoRow(_ k: String, _ v: String, warn: Bool = false, bad: Bool = false) -> some View {
        HStack { Text(k); Spacer(); Text(v).foregroundStyle(bad ? AnyShapeStyle(.red) : warn ? AnyShapeStyle(.orange) : AnyShapeStyle(ChumbyPalette.sub(dark))).multilineTextAlignment(.trailing) }
            .padding(.horizontal, 18).frame(minHeight: 44)
    }
    // Home in the order he uses it (Richard, 2026-11-05: "next alarm and right now like that whole section is too close
    // together … idek what right now means make the home screen make more sense"; 2026-11-09: "a bit cluttered"): the
    // Chumby; right under it one row of its own controls (day or night, and the channel it's showing, whose menu also
    // steps through the widgets); the next alarm, with Skip; then the about (music is Sounds', 12-17). One
    // spacing scale: 32 pt between sections, 12 between the rows of one, and the controls 24 under the device they belong to.
    static let sectionGap: CGFloat = 32, rowGap: CGFloat = 12, underDevice: CGFloat = 24
    // Open in portrait the column is the Duo's whole width; the controls keep a phone's measure, centred.
    static let column: CGFloat = 480
    // One row, two pills of one height: day or night, and what the screen is showing. Stepping through the channel's
    // widgets lives in the channel's menu, with the channels (it was two more keys on a row of its own; Richard,
    // 2026-11-09: "the chumby app start screen is a bit cluttered").
    var remote: some View {
        VStack(spacing: 10) {
            HStack(spacing: Self.rowGap) {
                NightButton()
                if !model.state.channelNames.isEmpty { channelRow }
            }
            .disabled(model.unreachable).opacity(model.unreachable ? 0.45 : 1)
            if let f = model.failed("remote") { FailNote(text: f, dismiss: model.dismissal("remote")) }
            if let f = model.failed("homeChannel") { FailNote(text: f, dismiss: model.dismissal("homeChannel")) }
        }
    }
    // The channel the Chumby is showing, named as one (Channels calls it that too), and changed right here. The choice is
    // the model's, so the Channels editor moves to it as well.
    // His own tap first; then the Chumby's live channel (its status, read every few seconds); the saved list's last.
    // The saved list (a=state) is read less often and can be half a minute old through the Mac, so a channel changed on
    // the Chumby or by its schedule showed late here (Richard, 2026-11-09: "the chumby channel indicator doesnt update
    // fast enough").
    var channelName: String {
        if let c = model.chosenChannel, Date().timeIntervalSince(c.at) < 20 { return c.name }
        return !model.sys.chan.isEmpty ? model.sys.chan : model.state.channel
    }
    // Named only from a recent reading, or his own tap: the kept copy can be from last night, when the Chumby's own
    // schedule had another channel up, and a name that then changes in front of him reads as the switcher failing.
    // Since 2026-11-11 (the reach ruling, newer than the note above): while the route is struggling, or when the kept
    // copy is from the last few minutes, the kept name shows at once rather than an empty control for the whole wait.
    var channelSettled: Bool { model.stateConfirmed || model.chosenChannel != nil || model.struggling || model.unreachable || model.keptRecent }
    func channelLabel(icon: Bool) -> some View {
        HStack(spacing: 10) {
            if icon { Image(systemName: "tv").font(.system(size: 20, weight: .semibold)).foregroundStyle(ChumbyPalette.acc(dark)).frame(width: 28) }
            VStack(alignment: .leading, spacing: 1) {
                Text("Channel").font(.custom("Trebuchet MS", size: 13).weight(.bold)).foregroundStyle(ChumbyPalette.sub(dark))
                    .lineLimit(1).fixedSize()
                Text(channelName.isEmpty ? "Choose one" : channelName).font(.custom("Trebuchet MS", size: 19).weight(.bold))
                    .foregroundStyle(ChumbyPalette.ink(dark)).lineLimit(1).minimumScaleFactor(0.8)
                    .fixedSize(horizontal: icon, vertical: false)
                    .contentTransition(.opacity)
                    .opacity(channelSettled ? 1 : 0)
                    .animation(.easeIn(duration: 0.25), value: channelSettled)
            }
            .layoutPriority(1)
            Spacer(minLength: 4)
            Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.bold)).foregroundStyle(ChumbyPalette.sub(dark))
        }
    }
    var channelRow: some View {
        // Buttons, not a picker: a picker sends nothing when the one tapped is the one it thinks is on, and with a stale
        // reading that was the channel he wanted, so the tap did nothing. Every tap goes to the Chumby; the tick marks
        // the one showing.
        Menu {
            // The widget before and after this one, then the channels; the tick marks the one showing.
            Section {
                Button("Next widget", systemImage: "forward.fill") { model.cmd("next", id: "remote") }
                Button("Previous widget", systemImage: "backward.fill") { model.cmd("prev", id: "remote") }
            }
            Section("Channel") {
                ForEach(model.state.channelNames, id: \.self) { name in
                    Button { model.playChannel(name, id: "homeChannel") } label: {
                        if name.trimmingCharacters(in: .whitespacesAndNewlines) == channelName.trimmingCharacters(in: .whitespacesAndNewlines) { Label(name, systemImage: "checkmark") } else { Text(name) }
                    }
                }
            }
        } label: {
            // Half the width folded (beside Night): the icon steps aside before the words are ever broken or cut (build 240,
            // folded: "Channe / l / Def…").
            ViewThatFits(in: .horizontal) {
                channelLabel(icon: true)
                channelLabel(icon: false)
            }
            .padding(.leading, 16).padding(.trailing, 16)
            .frame(height: HomeKey.size).frame(maxWidth: .infinity)
            .contentShape(Capsule())
            .glassEffect(.regular.interactive(), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Channel, \(channelName)")
        .accessibilityHint("Choose a channel, or step to the next widget")
        .animation(.easeInOut(duration: 0.2), value: channelName)
    }
    // No Playing card on Home (Richard, 12-17, build with the card: "this should be in sounds i barely if ever listen to
    // music through my chumby i want the home screen to remain as is"). What plays, its Stop and the volume live in
    // Sounds' Now, at the top of that tab.
    // A Chumby too old to skip still says when it next rings; tapped, it opens Alarms. (One that can skip says it on the
    // Skip card, so it's never said twice.)
    @ViewBuilder var plainNext: some View {
        if model.stateKnown, !model.state.skipKnown, let n = model.nextRing() {
            Button { model.tab = 2 } label: {
                HStack(spacing: 14) {
                    Image(systemName: "alarm.fill").font(.system(size: 22, weight: .semibold)).foregroundStyle(ChumbyPalette.orange).frame(width: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Next alarm").font(.custom("Trebuchet MS", size: 13).weight(.bold)).foregroundStyle(ChumbyPalette.sub(dark))
                        Text(n.at.formatted(.dateTime.weekday(.abbreviated).hour().minute())).font(.custom("Trebuchet MS", size: 19).weight(.bold))
                    }
                    Spacer(minLength: 8)
                    UntilText(at: n.at).font(.custom("Trebuchet MS", size: 15)).foregroundStyle(ChumbyPalette.sub(dark)).lineLimit(1)
                }
                .padding(.horizontal, 18).padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
                .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.top, Self.sectionGap)
        }
    }
    // The controls under the device, in both layouts and in this order.
    @ViewBuilder var controls: some View {
        remote
        // One slot under the remote, for the alarm: the ringing card while one rings or snoozes, the next alarm's gel
        // otherwise. They change hands in place, by opacity, and the slot's height moves in the one spring with the
        // rows below it; it is clipped to that height, so the taller card is uncovered as the rows make room and never
        // lies over them. Before (gate, 11-20) the ringing card came in above the remote while the gel left below it:
        // the remote slid down across the card's keys, and the rows under the gel jumped up over it and back.
        ZStack(alignment: .top) {
            // (Under the ringing page they change hands with no fade: see RootView.)
            if model.sys.ringing != nil { RingingCard(slab: true, minHeight: gelHeight).card().padding(.top, Self.sectionGap).transition(model.ringCover ? .identity : calm ? .ringCard : .slotCard) }
            // The backup beep's card is the next alarm's size, laid over its place: the name under the controls is
            // where it was and whole, and the device keeps its size (12-23, upright: the taller card pushed "Chumby
            // Classic" half under the tab bar, and its note narrowed the device and let it grow back).
            else if model.birdsong != nil { BirdsongCard(slab: true, minHeight: gelHeight).card().padding(.top, Self.sectionGap).transition(model.ringCover ? .identity : calm ? .ringCard : .slotCard) }
            // The gel stays in the page through a ring, unseen, and only its opacity moves, over the same fifth of a
            // second as the ringing card's: the two fades overlap, so the slot is never bare (gate, 11-20). Put back by
            // a transition instead, it could come back while the ringing page covered Home and stay unseen for good
            // (film, 11-20: Home with no next alarm after a slide to stop).
            SkipCard().onGeometryChange(for: CGFloat.self) { $0.size.height } action: { gelHeight = $0 }
                .padding(.top, Self.sectionGap)
                .opacity(slotFree ? 1 : 0)
                // (12-31: in after the old card's words and keys are out, over its ground, which stays till then; the two were read
                // through each other. With Reduce Motion, a plain cross-fade.)
                .animation(slotFree && !model.ringCover && !calm ? .easeOut(duration: ChumbyModel.slotFade).delay(ChumbyModel.slotMove - ChumbyModel.slotFade) : .easeOut(duration: ChumbyModel.slotFade), value: slotFree)
                .allowsHitTesting(slotFree).accessibilityHidden(!slotFree)
        }
        // room for the cards' shadows inside the clip
        .padding(.horizontal, 16).padding(.bottom, 16).clipped().padding(.horizontal, -16).padding(.bottom, -16)
        plainNext
    }
    // Nothing ringing and no backup birdsong: the slot is the next alarm's.
    var slotFree: Bool { model.sys.ringing == nil && model.birdsong == nil }
    var wordmark: some View {
        ArtShape(art: ChumbyArt.word, box: ChumbyArt.wordBox).fill(ChumbyPalette.word(dark), style: FillStyle(eoFill: true))
            .frame(height: 30).frame(maxWidth: .infinity).accessibilityLabel("chumby")
    }
    var body: some View {
        Group {
            if wide {
                // Each side scrolls on its own, so the octopus stays put while you use the controls.
                FoldSplit {
                    // The wordmark is part of the stage, so it is spaced off the octopus the same way in both layouts.
                    // The reach line arriving or going moves what's under it in one spring, never in one frame.
                    ScrollView { VStack(spacing: 0) { stage; status; about.padding(.top, Self.sectionGap) }.padding(.horizontal, 12).coordinateSpace(name: "homeContent").animation(.snappy, value: model.unreachable) }.roomyIndicators()
                        .homeRoom { room = $0; under = $1; refit() }
                } right: {
                    ScrollView {
                        VStack(spacing: 0) {
                            // Level with the device, not the wordmark: the controls are the Chumby's, so they start where its
                            // picture does, and the two panes read as one (Richard, 2026-11-09, open flat: "the stuff on the
                            // right side is like too far up"). The same sum as the stage's top padding, at rest.
                            Color.clear.frame(height: Self.wordTop + Self.wordHeight + wordGap + octLift)
                            controls
                            more.padding(.top, Self.sectionGap)
                        }.padding(.horizontal, 12)
                        .animation(.snappy, value: model.unreachable)
                    }.roomyIndicators()
                }
            } else {
                ScrollViewReader { scroll in
                ScrollView {
                    // The wordmark is drawn by the stage itself. The remote sits right under the device, within reach of the thumb; a ringing alarm takes the next alarm's place under it.
                    VStack(spacing: 0) {
                        stage; status
                        VStack(spacing: 0) { controls }
                            .frame(maxWidth: Self.column)
                            .padding(.top, Self.underDevice)
                            // What the fit ends on, one column: the foot of the last control.
                            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("homeContent")).maxY } action: { slotFoot = $0; slotRing = slotHeld; slotWidth = stageWidth; refit() }
                        Color.clear.frame(height: 1).id("homebar")
                        about.padding(.top, Self.sectionGap)
                        if moreInfo { more.frame(maxWidth: Self.column) }
                    }.padding(.horizontal, 16)
                    .coordinateSpace(name: "homeContent")
                    .animation(.snappy, value: model.unreachable)
                }.roomyIndicators()
                .homeRoom { room = $0; under = $1; refit() }
                // For the build's shot: Home scrolled so the device's caption sits right at the tab bar, where Richard saw
                // "Chumby Classic" through it. homecard: the same with music playing, which shows Home unchanged (12-17).
                .task {
                    guard ["homebar", "homecard"].contains(ChumbyModel.pose) else { return }
                    try? await Task.sleep(nanoseconds: 2_900_000_000)
                    withAnimation(.snappy) { scroll.scrollTo("homebar", anchor: .bottom) }
                }
                }
            }
        }
        .animation(ChumbyModel.homeChange(to: model.sys.ringing), value: model.sys.ringing)
    }
}

// The screen of a Chumby that's gone quiet: grain that fades to black over a second and a half.
// The device's screen before its first picture arrives: the octopus faint on the dark glass, slowly brightening and
// dimming, as a Chumby starting up shows him. Still under Reduce Motion.
struct WakingScreen: View {
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        GeometryReader { g in
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still)) { ctx in
                let k = still ? 0.5 : 0.5 - 0.5 * cos(2 * .pi * ctx.date.timeIntervalSinceReferenceDate / 2.4)
                OctopusMark(color: ChumbyPalette.hex(0x79bbff), eyes: Color(red: 0.04, green: 0.04, blue: 0.05), blink: 1)
                    .frame(height: g.size.height * 0.34)
                    .opacity(0.35 + 0.4 * k)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .allowsHitTesting(false)
        .accessibilityLabel("Waiting for the Chumby’s screen")
    }
}

struct ScreenStatic: View {
    let since: Date
    @State private var done = false
    var body: some View {
        if done { Color.black.allowsHitTesting(false) } else { grain }
    }
    var grain: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 12)) { ctx in
            let p = min(ctx.date.timeIntervalSince(since) / 1.5, 1)
            ZStack {
                Canvas { c, size in
                    var g = SystemRandomNumberGenerator()
                    let cell: CGFloat = 4
                    for y in stride(from: 0, to: size.height, by: cell) {
                        for x in stride(from: 0, to: size.width, by: cell) {
                            c.fill(Path(CGRect(x: x, y: y, width: cell, height: cell)), with: .color(.white.opacity(Double.random(in: 0...0.35, using: &g))))
                        }
                    }
                }
                .opacity(1 - p)
                Color.black.opacity(0.35 + 0.65 * p)
            }
        }
        .allowsHitTesting(false)
        .task(id: since) {
            let left = 1.6 - Date().timeIntervalSince(since)
            if left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)) }
            done = true
        }
    }
}

struct InkDrop: View {
    @State private var on = false
    var body: some View {
        Circle().fill(RadialGradient(colors: [ChumbyPalette.hex(0x2c5bae).opacity(0.8), ChumbyPalette.hex(0x79bbff).opacity(0.1)], center: .center, startRadius: 0, endRadius: 22))
            .frame(width: 44, height: 44).scaleEffect(on ? 1.8 : 0.2).opacity(on ? 0 : 1)
            .onAppear { withAnimation(.easeOut(duration: 0.6)) { on = true } }
            .allowsHitTesting(false)
    }
}

func duration(_ s: Int) -> String {
    let d = s / 86400, h = s / 3600 % 24, m = s / 60 % 60
    return (d > 0 ? "\(d)d " : "") + (h > 0 ? "\(h)h " : "") + "\(m)m"
}

struct MeterRow: View {
    let label: String, text: String
    let value: Double, color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack { Text(label); Spacer(); Text(text).fontWeight(.bold).monospacedDigit() }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.14))
                    Capsule().fill(color).frame(width: max(8, g.size.width * min(max(value, 0), 1)))
                }
            }
            .frame(height: 8)
        }
        .padding(.horizontal, 18).padding(.vertical, 9)
    }
}

// Home's controls are one height, so the channel, the day/night pill and the widget keys line up as one block.
enum HomeKey { static let size: CGFloat = 64 }
// A round glass key the height of its row.
// The night style chosen in Tinker: what night looks like on the Chumby. Kept on the Chumby as the kind its nightly time
// switches to (ChumbyState.nightStyle), so the widget nights the same way; remembered here too for a Chumby with no
// nightly time.
let nightStyles = [("on", "Clock"), ("dim", "Dim"), ("dark", "Dark")]
extension ChumbyModel {
    var nightStyle: String { state.nightStyle ?? UserDefaults.standard.string(forKey: "nightKind") ?? "on" }
}

// A press that starts the moment a finger lands and ends when it lifts or wanders more than 16 pt (a scroll), never
// delayed by an enclosing scroll view.
#if canImport(UIKit)
struct PressCatcher: UIViewRepresentable {
    let began: () -> Void, ended: () -> Void
    func makeUIView(context: Context) -> UIView {
        let v = UIView(); v.backgroundColor = .clear
        let g = PressRecognizer(target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        g.delegate = context.coordinator
        v.addGestureRecognizer(g)
        return v
    }
    func updateUIView(_ v: UIView, context: Context) { context.coordinator.parent = self }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: PressCatcher
        init(_ p: PressCatcher) { parent = p }
        @objc func changed(_ g: UIGestureRecognizer) {
            switch g.state {
            case .began: parent.began()
            case .ended, .cancelled, .failed: parent.ended()
            default: break
            }
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }
    }
    final class PressRecognizer: UIGestureRecognizer {
        private var start: CGPoint = .zero
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            guard touches.count == 1, let t = touches.first else { state = .failed; return }
            start = t.location(in: view); state = .began
        }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let t = touches.first else { return }
            let p = t.location(in: view)
            state = hypot(p.x - start.x, p.y - start.y) > 16 ? .cancelled : .changed
        }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { state = .ended }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .cancelled }
    }
}
#else
struct PressCatcher: View {
    let began: () -> Void, ended: () -> Void
    var body: some View {
        Circle().fill(.clear).contentShape(Circle())
            .onLongPressGesture(minimumDuration: 0.5, maximumDistance: 16) {} onPressingChanged: { p in if p { began() } else { ended() } }
    }
}
#endif
// Drawn since 2026-11-05 as a labelled pill, not a circle: the mode in words with its sun or moon, and "Hold for night" or
// "Hold for day" under it; the hold fills the pill from its leading end with the colour it's going to.
// One button for day and night that works like the Lock Screen's flashlight (Richard, 2026-11-05: "a single botton with two
// actions that u press like u would a flashlight on lockscrene in terms of haptics and such that toggles simply night mode
// and screen"). It shows the mode the Chumby is really in, a sun by day and a moon by night. Press and hold: a light tick on
// touch, ticks that firm up as the pill fills and swells, and at half a second a heavy thunk as it commits, the
// glyph turning over. Let go early and it springs back having done nothing. Night is the style chosen in Tinker; day ends
// night mode and brings the screen back up. There's no menu on it any more: one button, two actions.
struct NightButton: View {
    @EnvironmentObject var model: ChumbyModel
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorScheme) private var scheme
    static let hold = 0.5
    @State private var pressing = false
    @State private var holdTimer: Task<Void, Never>?
    @State private var progress: CGFloat = 0
    @State private var committed = false
    @State private var ticks: Task<Void, Never>?
    @State private var turned = 0
    var on: Bool { model.sys.night == 1 }
    var amber: Color { ChumbyPalette.hex(0xe59a2e) }
    var moon: Color { ChumbyPalette.hex(0xa4b7d6) }

    func begin() {
        guard !pressing else { return }
        pressing = true
        committed = false
        holdTimer?.cancel()
        holdTimer = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(Self.hold * 1_000_000_000))
            guard !Task.isCancelled, pressing, !committed else { return }
            commit()
        }
        // A hold: tap on touch, thunk when it completes, nothing on an early release (the haptic vocabulary).
        Haptic.fire(.tap)
        withAnimation(.linear(duration: Self.hold)) { progress = 1 }
    }
    func release() {
        pressing = false
        holdTimer?.cancel()
        ticks?.cancel()
        guard !committed else { return }
        withAnimation(.spring(duration: 0.3, bounce: 0.45)) { progress = 0 }
    }
    func commit() {
        ticks?.cancel()
        committed = true
        Haptic.fire(.thunk)
        #if canImport(UIKit)
        Speed.iconMoves("Day/Night")
        #endif
        turned += 1
        withAnimation(.spring(duration: 0.4, bounce: 0.35)) { model.setNight(on ? "off" : model.nightStyle) }
        withAnimation(.spring(duration: 0.45, bounce: 0.5)) { progress = 0 }
    }
    // Night: the slab in the Skip card's night navy, the moon pale. Day: plain glass, the sun amber.
    var navy: [Color] { [ChumbyPalette.hex(0x34508f), ChumbyPalette.hex(0x1f2f5c)] }
    var dark: Bool { scheme == .dark }
    // The words and glyph, in the given inks: drawn once in the mode's own colours, and again in white over the hold's fill.
    func row(title: Color, sub: Color) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(on ? Color.white.opacity(0.14) : amber.opacity(dark ? 0.22 : 0.18))
                Image(systemName: on ? "moon.fill" : "sun.max.fill").font(.system(size: 21, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace.magic(fallback: .downUp)))
                    .symbolEffect(.bounce, value: turned)
                    .foregroundStyle(on ? moon : amber)
            }
            .frame(width: 42, height: 42)
            // The mode it's in, in words, and what holding it does: never a mystery circle (Richard, 2026-11-05: "i dont
            // like the night / display on button").
            VStack(alignment: .leading, spacing: 1) {
                Text(on ? "Night" : "Day").font(.custom("Trebuchet MS", size: 19).weight(.bold)).foregroundStyle(title)
                Text(on ? "Hold for day" : "Hold for night").font(.custom("Trebuchet MS", size: 13).weight(.bold)).foregroundStyle(sub)
            }
            .contentTransition(.opacity)
            .lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 0)
        }
        .padding(.leading, 11).padding(.trailing, 16)
        .frame(height: HomeKey.size).frame(maxWidth: .infinity)
    }
    var body: some View {
        let shape = Capsule()
        row(title: on ? .white : ChumbyPalette.ink(dark), sub: on ? Color.white.opacity(0.72) : ChumbyPalette.sub(dark))
        // Over the fill the words are white, cut to the fill's width, so dark ink never sits on the navy as it passes
        // under them (light mode: ink on navy was illegible). Elsewhere they keep the mode's ink.
            .overlay {
                if progress > 0.01 {
                    row(title: .white, sub: Color.white.opacity(0.8))
                        .mask(alignment: .leading) {
                            GeometryReader { g in Rectangle().frame(width: max(g.size.height, g.size.width * progress)) }
                        }
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
        .background {
            ZStack(alignment: .leading) {
                // Night's slab, faded in over the glass rather than swapped, so the change is a crossfade.
                shape.fill(LinearGradient(colors: navy, startPoint: .top, endPoint: .bottom)).opacity(on ? 1 : 0)
                // The hold: the mode it's going to fills in from the leading end, under the words, round at both ends.
                GeometryReader { g in
                    shape.fill(on ? amber.opacity(0.5) : navy[0].opacity(0.85))
                        .frame(width: max(g.size.height, g.size.width * progress))
                        .opacity(progress > 0.01 ? 1 : 0)
                }
            }
            .clipShape(shape)
        }
        .glassEffect(.regular, in: shape)
        .overlay(shape.strokeBorder(.white.opacity(on ? 0.22 : 0), lineWidth: 1))
        .animation(.easeInOut(duration: 0.3), value: on)
        .scaleEffect(still ? 1 : 1 + 0.04 * progress)
        .overlay {
            // The press is read by UIKit straight away, so the first tick lands at touch-down even inside Home's scroll
            // view (whose own delay would hold a SwiftUI press back while it decides whether he's scrolling).
            PressCatcher(began: begin, ended: release)
                .clipShape(shape).contentShape(shape)
                .accessibilityElement()
                .accessibilityLabel(on ? "Night" : "Day")
                .accessibilityHint(on ? "Hold for day" : "Hold for night")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { commit() }
        }
        // For the build's shot: the pill held halfway, so the mid-hold state can be judged.
        .onAppear { if ChumbyModel.pose == "nighthold" { progress = 0.55 } }
    }
}
// MARK: - Channels
struct EditorRow: Identifiable, Equatable { let id: String; var name: String; var on: Bool; var secs: Int; var own: Int }
let widgetTimes = [10, 15, 20, 30, 45, 60, 90, 120, 180, 300, 600]
// 90 reads "1 min 30 sec": cut to whole minutes it said "1 min" twice in the menu (designer, 11-12).
func timeText(_ t: Int) -> String { t < 60 ? "\(t) sec" : t % 60 == 0 ? "\(t / 60) min" : "\(t / 60) min \(t % 60) sec" }

struct ChannelsTab: View {
    @EnvironmentObject var model: ChumbyModel
    @State private var picked = ""
    @State private var saveQueue: Task<Void, Never>?
    // Edit, as every iOS list has it (Richard, 2026-11-18: "the right side minus sign for delete on channel reorder makes
    // no sense"): the delete control at each row's start and the reorder grip at its end, only while editing, so a scroll
    // that starts on a grip can't pick a widget up. Never a swipe (11-05).
    @State private var reordering = false
    // When this page last sent the channel's list: the Chumby reloads the channel for about half a minute after, and its
    // readings of what's playing in that time say nothing about a channel he chose.
    @State private var savedAt = Date.distantPast
    @State private var heldForAlarm = false
    // The widget just jumped to, ticked in the menu for a few seconds.
    @State private var jumped: String?
    @State private var rows: [EditorRow] = []
    @State private var saveTask: Task<Void, Never>?
    @State private var unsent: (rows: [EditorRow], id: String)?
    @State private var edited: [String: [EditorRow]] = [:]   // what was saved here, until the Chumby's own list catches up
    @State private var switching = false
    @State private var categories: [(String, String)] = []
    @State private var category = ""
    @State private var catalog: [(String, String)] = []
    @State private var page = 1
    @State private var more = false
    @State private var busy = false
    @State private var justAdded: String?
    // The Add widgets picker: a sheet folded, the right pane open (nothing sits across the fold).
    @State private var adding = false
    @State private var offered: [MoreItem] = []
    @State private var lastAdded: String?
    @Environment(\.horizontalSizeClass) private var size
    @Environment(\.paneLayout) private var wide
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase

    var channels: [ChannelList.Channel] { model.channelData?.channels ?? [] }
    func title(_ c: ChannelList.Channel) -> String { c.list.first.flatMap { $0.count > 1 ? $0[1] : nil } ?? "Channel" }
    var allWidgets: [[String]] {
        var m: [String: [String]] = [:]
        for n in model.channelData?.names ?? [] where n.count > 1 { m[n[0]] = [n[0], n[1], "0"] }
        for c in channels { for l in c.list where l.first != "#" && l.count > 1 { m[l[0]] = l } }
        return m.values.sorted { $0[1].localizedCaseInsensitiveCompare($1[1]) == .orderedAscending }
    }

    // What the channel holds, as his list. On the Chumby a widget that's "off" in a channel (on=0 in its .conf, chedit/hook.sc)
    // is simply left out of the rotation: there's no state of being in a channel but not shown. So off is removed, and the
    // list shows only what plays (Richard, 2026-11-05: "not have unadded widgets shown under my widgets"). Removed ones stay
    // in `rows` as off, so a widget that came with the channel is sent as on=0 and doesn't come back by itself.
    var shown: [EditorRow] { rows.filter(\.on) }
    // Every widget the Chumby knows by id that this channel doesn't play, for the Add widgets picker.
    var notHere: [[String]] { allWidgets.filter { w in !rows.contains { $0.id == w[0] && $0.on } } }
    // Joins the channel at the end of what plays, at the widget's own time. The list scrolls to it once the picker closes.
    func add(id: String, name: String, own: Int) {
        withAnimation(.snappy) {
            if let i = rows.firstIndex(where: { $0.id == id }) {
                guard !rows[i].on else { return }
                var r = rows.remove(at: i); r.on = true
                rows.insert(r, at: rows.lastIndex(where: \.on).map { $0 + 1 } ?? 0)
            } else {
                rows.insert(EditorRow(id: id, name: name, on: true, secs: 0, own: own), at: rows.lastIndex(where: \.on).map { $0 + 1 } ?? 0)
            }
        }
        lastAdded = id
        changed()
        // Open, the channel's list may show beside the sheet: the new widget lands there at once, glowing.
        if adding && wide {
            withAnimation(.snappy) { justAdded = id }
            Task {
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                if justAdded == id { withAnimation(.easeOut(duration: 0.6)) { justAdded = nil } }
            }
        }
    }
    func remove(_ id: String) {
        withAnimation(.snappy) {
            if let i = rows.firstIndex(where: { $0.id == id }) { rows[i].on = false }
            // The last one gone: nothing left to edit.
            if shown.isEmpty { reordering = false }
        }
        if lastAdded == id { lastAdded = nil }
        changed()
    }
    // Back from the picker, the list goes to the last widget added, which glows a moment.
    func reveal(_ scroll: ScrollViewProxy) {
        guard let id = lastAdded, shown.contains(where: { $0.id == id }) else { return }
        lastAdded = nil
        Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            withAnimation(.snappy) { scroll.scrollTo(id, anchor: .center); justAdded = id }
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if justAdded == id { withAnimation(.easeOut(duration: 0.6)) { justAdded = nil } }
        }
    }
    func openAdd() {
        // Nothing is sent on the way in: an edit still waiting goes with what's added, in one save, at Done.
        saveTask?.cancel()
        // Kept as it was on opening, so a row he adds stays under his finger, ticked, rather than leaving the list.
        offered = notHere.map { MoreItem(id: $0[0], name: $0[1], own: $0.count > 2 ? Int($0[2]) ?? 0 : 0) }
        model.tick()
        withAnimation(.snappy) { adding = true }
    }
    func closeAdd(_ scroll: ScrollViewProxy) {
        withAnimation(.snappy) { adding = false }
        reveal(scroll)
        // Done sends what was added at once (as Edit's Done does), unless the list is still in Edit.
        if !reordering { flush() }
    }

    func pick() {
        flush()
        // Filling the rows isn't an edit, so it mustn't look like one to the change handlers.
        switching = true
        Task { try? await Task.sleep(nanoseconds: 200_000_000); switching = false }
        if let mine = edited[picked] { rows = mine; return }
        guard let ch = channels.first(where: { $0.id == picked }) else { rows = []; return }
        let all = ch.list.filter { $0.first != "#" && $0.count > 1 }
        var seen = Set<String>(), out: [EditorRow] = []
        for f in ch.conf where f.count > 2 {
            if let w = all.first(where: { $0[0] == f[0] }) ?? allWidgets.first(where: { $0[0] == f[0] }) {
                seen.insert(f[0])
                out.append(EditorRow(id: f[0], name: w[1], on: f[1] == "1", secs: Int(f[2]) ?? 0, own: w.count > 2 ? Int(w[2]) ?? 0 : 0))
            }
        }
        for w in all where !seen.contains(w[0]) && w.count > 1 {
            out.append(EditorRow(id: w[0], name: w[1], on: true, secs: 0, own: w.count > 2 ? Int(w[2]) ?? 0 : 0))
        }
        rows = out
    }
    // Each save restarts the channel for about 30 seconds, so edits gather until 5 quiet seconds have passed, or until
    // the editor is left, whichever comes first. In Edit and in the Add widgets picker they gather until Done: five
    // quiet seconds are nothing while he reads a list, and each save sent under him restarted the channel again, once
    // per pause (the brief: "batched and never repeated"). Leaving the tab or the app sends them too.
    func changed() {
        guard !switching else { return }
        saveTask?.cancel()
        unsent = (rows, picked)
        edited[picked] = rows
        guard !reordering, !adding else { return }
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            flush()
        }
    }
    // Sends a waiting edit now, so moving to another channel or tab can't lose it.
    func flush() {
        guard let u = unsent else { return }
        saveTask?.cancel()
        // Never under an alarm (the save reloads the channel on the Chumby): kept, and sent once the alarm is over.
        if let why = model.alarmBusy {
            if !heldForAlarm { heldForAlarm = true; model.note("chedit", "Kept here while \(why). It goes to the Chumby after.") }
            saveTask = Task {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard !Task.isCancelled else { return }
                flush()
            }
            return
        }
        if heldForAlarm { heldForAlarm = false; model.letGo("chedit") }
        unsent = nil
        savedAt = Date()
        // Saves go one after another, so an older list can never land on the Chumby after a newer one.
        let before = saveQueue
        saveQueue = Task {
            await before?.value
            var o: [(String, String)] = [("n", "\(u.rows.count)")]
            for (i, w) in u.rows.enumerated() { o += [("\(i)_id", w.id), ("\(i)_on", w.on ? "1" : "0"), ("\(i)_secs", "\(w.secs)")] }
            do {
                let j = try await model.api?.postWhole("chedit", extra: "&p=" + ChumbyAPI.enc(u.id), body: ChumbyAPI.form(o))
                // The Chumby always says how many it couldn't fetch, so only a real one is worth a word. A plain save says
                // nothing: the switch or picker already shows the change.
                // Saved on the Chumby but not played yet: an alarm rang as it arrived, and it doesn't reload the channel then.
                if j?["held"] as? Bool == true { heldForAlarm = true; model.note("chedit", "Saved. The channel picks it up once the alarm is over.") }
                if let n = j?["missing"] as? Int, n > 0 { model.fail("chedit", n == 1 ? "One widget couldn’t be downloaded to the Chumby." : "\(n) widgets couldn’t be downloaded to the Chumby.") }
                // The Chumby's own list now holds this; what was kept here goes once it's read back, and the rows on screen
                // are left as they are (they already show it), so nothing redraws.
                await model.loadChannels()
                if unsent == nil || unsent?.id != u.id { edited[u.id] = nil }
            } catch {
                // It may have been taken though no answer came: what the Chumby holds is read before the list goes back to it.
                if ChumbyAPI.lost(error) { await model.loadChannels() }
                model.fail("chedit", "Couldn’t save that. \(AlarmWriter.explain(error))"); edited[u.id] = nil
                // Not saved: the list goes back to what the Chumby holds, with the note saying why, rather than showing
                // an order the Chumby doesn't have (unless something newer of his is still waiting to go).
                if unsent == nil, picked == u.id, !reordering, !adding { withAnimation(.snappy) { pick() } }
            }
        }
    }
    func decode(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
    }
    func matches(_ pattern: String, _ text: String) -> [(String, String)] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            guard let a = Range(m.range(at: 1), in: text), let b = Range(m.range(at: 2), in: text) else { return nil }
            return (String(text[a]), decode(String(text[b])))
        }
    }
    func loadCategories() async {
        guard categories.isEmpty, let t = try? await model.api?.text("a=cat") else { return }
        var seen = Set<String>()
        categories = matches(#"/guide/([0-9A-F-]+)/category"><img alt="([^"]*)""#, t).filter { seen.insert($0.0).inserted }
    }
    func loadCatalog() async {
        guard !category.isEmpty else { return }
        model.clearFail("catalog")
        busy = true; defer { busy = false }
        guard let t = try? await model.api?.text("a=cat&c=\(category)&p=\(page)") else { model.fail("catalog", "Couldn’t reach the catalog."); return }
        var seen = Set(catalog.map { $0.0 })
        catalog += matches(#"/guide/([0-9A-F-]+)/widget">([^<]+)</a>"#, t).filter { seen.insert($0.0).inserted }
        more = t.contains("category?page=\(page + 1)")
    }
    // The channel showing, chosen here or on Home (model.chosenChannel) or switched by the Chumby itself, is the one
    // listed. Changing `picked` runs pick(), which sends any waiting edit first.
    func channelID(named name: String) -> String? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return channels.first { title($0).trimmingCharacters(in: .whitespacesAndNewlines) == n }?.id
    }
    // A row's setting looked up by id each time, so a list that changed underneath can't be read out of range.
    func rowBinding<T>(_ id: String, _ key: WritableKeyPath<EditorRow, T>, _ fallback: T) -> Binding<T> {
        Binding(get: { rows.first { $0.id == id }?[keyPath: key] ?? fallback },
                set: { v in if let i = rows.firstIndex(where: { $0.id == id }) { rows[i][keyPath: key] = v } })
    }
    // Only a real change of channel moves the list: a reading with no channel, or one taken while the Chumby reloads
    // the channel after a save from here (it can report the channel it is coming back from), leaves it where it is. Before
    // this the list jumped between channels and back after each edit ("constantly refreshes", 11-18).
    func followPlaying(_ name: String, chosen: Bool = false) {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty, let id = channelID(named: name), id != picked else { return }
        guard chosen || Date().timeIntervalSince(savedAt) > 40 else {
            // Looked at again once the reload is over, so a real change in the window isn't missed (list and device agree).
            let at = savedAt
            Task { try? await Task.sleep(nanoseconds: 41_000_000_000); if savedAt == at { followPlaying(showing) } }
            return
        }
        picked = id
    }
    // From what was kept last time, so the editor is whole from the first frame: the channel chosen or playing, if known.
    func startFromCache() {
        guard picked.isEmpty else { return }
        picked = channelID(named: showing) ?? channelID(named: model.state.channel) ?? (model.channelData?.cur ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if picked.isEmpty { picked = channels.first?.id ?? "" }
        pick()
    }
    // What the picker lists: the Chumby's own widgets this channel doesn't play, or a catalog category's.
    struct MoreItem { let id: String, name: String, own: Int }
    // One picker row, tapped anywhere: + to add, and once added a tick (tap again to take it back out).
    func pickRow(_ w: MoreItem) -> some View {
        let isIn = rows.contains { $0.id == w.id && $0.on }
        return Button {
            model.tick()
            if isIn { remove(w.id) } else { add(id: w.id, name: w.name, own: w.own) }
        } label: {
            HStack(spacing: 14) {
                Text(w.name).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                // Drawn as the remove mark is (RowRemove): a 21 pt disc, its right edge on the content margin.
                Circle().fill(isIn ? ChumbyPalette.on : ChumbyPalette.acc(scheme == .dark)).frame(width: 21, height: 21)
                    .overlay { Image(systemName: isIn ? "checkmark" : "plus").font(.system(size: 10, weight: .heavy)).foregroundStyle(.white).contentTransition(.symbolEffect(.replace)) }
                    .animation(.snappy, value: isIn)
            }
            .frame(minHeight: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isIn ? "\(w.name), in this channel" : "Add \(w.name)")
    }
    var catalogItems: [MoreItem] { catalog.map { MoreItem(id: $0.0, name: $0.1, own: 0) } }
    // One Done for the picker, folded or open: the system's own word, tinted, as Done is on Calendar settings' pane and in
    // every bar of the app. It was a glass capsule in Trebuchet, a pill of this page's own (ruling 2026-11-10: never
    // hand-built pills in a bar).
    func doneButton(_ action: @escaping () -> Void) -> some View {
        Button("Done", action: action).fontWeight(.semibold).foregroundStyle(.tint)
    }
    var pickedTitle: String { channels.first { $0.id == picked }.map(title) ?? "this channel" }
    // The picker's sections: his Chumby's own widgets first, then the catalog by category.
    @ViewBuilder var addSections: some View {
        Section {
            if offered.isEmpty { Text("Every widget on your Chumby is in this channel.").foregroundStyle(.secondary) }
            ForEach(offered, id: \.id) { pickRow($0) }
        } header: { SectionHead(icon: "square.grid.2x2.fill", text: "On your Chumby") }
        Section {
            MenuRow(title: "Category", note: "Pick one to see its widgets.", selection: $category) {
                Text("Choose one").tag("")
                ForEach(categories, id: \.0) { Text($0.1).tag($0.0) }
            }
            .onChange(of: category) { _, _ in catalog = []; page = 1; more = false; Task { await loadCatalog() } }
            ForEach(catalogItems, id: \.id) { pickRow($0) }
            if busy { ProgressView().frame(maxWidth: .infinity) }
            if !category.isEmpty && more && !busy { Button("Load more") { page += 1; Task { await loadCatalog() } }.foregroundStyle(.tint) }
            if let f = model.failed("catalog") { FailNote(text: f, dismiss: model.dismissal("catalog")) }
        } header: { SectionHead(icon: "square.grid.3x3.square", text: "From the catalog") }
    }
    // A widget in the channel: its name, and its time on screen on the right. Taken out the iOS way (11-18): Edit puts the
    // delete control at each row's start and the grip at its end; the ⊖ that sat at the row's end beside the grip is gone.
    // One tap on the control takes the widget out (Add widgets puts it back): the system's second step, a square Delete
    // sliding in from the row's end, is the half-swiped row he ruled out ("looks fucked", 11-05), so there's no swipe either.
    func timePill(_ w: EditorRow, _ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "timer")
            Text(text).lineLimit(1)
            Image(systemName: "chevron.up.chevron.down").imageScale(.small)
        }
        .font(.footnote.weight(.medium))
        .fixedSize()
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.white.opacity(0.12), in: Capsule())
    }
    func widgetRow(_ w: EditorRow) -> some View {
        HStack(alignment: .center, spacing: 16) {
            // The app's one remove control while editing (LeadingRemove), sliding in with the name in the same spring.
            // (12-27: no gap of its own while hidden; a row's words stood 12 to 16 pt in from the card's inset.)
            HStack(spacing: 0) {
                LeadingRemove(editing: reordering, label: "Remove \(w.name) from \(pickedTitle)") { remove(w.id) }
                    .padding(.trailing, reordering ? -7 : 0)
                // A long name wraps to a second line rather than losing its end ("NYT Top Headlin…" folded, 11-11).
                Text(w.name).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            .layoutPriority(1)
            Spacer(minLength: 12)
            // While editing the row is its name alone, between the delete control and the grip, at the same height.
            if !reordering {
                Menu {
                    Picker("Time on screen", selection: Binding(get: { rows.first { $0.id == w.id }?.secs ?? w.secs },
                                                                set: { v in rowBinding(w.id, \.secs, w.secs).wrappedValue = v; changed() }).ticking()) {
                        Text(w.own > 0 ? "Auto · \(timeText(w.own))" : "Auto").tag(0)
                        ForEach(widgetTimes, id: \.self) { Text(timeText($0)).tag($0) }
                    }
                } label: {
                    // Never on two lines (Richard's Channels screenshot, 11-21: "Auto · / 15 sec" stacked beside long names):
                    // the whole label when it fits, else the time alone, always one line.
                    ViewThatFits(in: .horizontal) {
                        timePill(w, w.secs == 0 ? (w.own > 0 ? "Auto · \(timeText(w.own))" : "Auto") : timeText(w.secs))
                        timePill(w, w.secs == 0 ? (w.own > 0 ? timeText(w.own) : "Auto") : timeText(w.secs))
                    }
                }
                .accessibilityLabel("Time on screen")
                // Crossfades with the grip: out quickly as Edit comes in, back only once the grip has gone on Done.
                .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.16)), removal: .opacity.animation(.easeOut(duration: 0.1))))
            }
        }
        .animation(.snappy, value: reordering)
        // One height in and out of Edit: the time capsule's (gate, 11-18: rows grew 11 pt on Edit).
        .frame(minHeight: 30)
        .padding(.vertical, 4)
        .listRowBackground(GlassRow().overlay(ChumbyPalette.acc(scheme == .dark).opacity(justAdded == w.id ? 0.22 : 0)))
    }
    // The end of the list: one row, tapped anywhere, that opens the picker.
    var addRow: some View {
        AddRow("Add widgets") { openAdd() }
        .moveDisabled(true).deleteDisabled(true)
    }
    // For the build: a channel chosen in the header (chsync); then the picker opened and a widget added (chdemo), or the
    // picker left open for its shot (chadd).
    @State private var posed = false

    // The channel the Chumby is showing, by the same reading Home's capsule uses: his own tap first, then the Chumby's
    // live status, then the saved list.
    var showing: String {
        if let c = model.chosenChannel, Date().timeIntervalSince(c.at) < 20 { return c.name }
        return !model.sys.chan.isEmpty ? model.sys.chan : model.state.channel
    }
    // One channel on this page: the one the Chumby is showing is the one whose widgets are listed, and choosing another
    // here switches the Chumby to it. It was two controls that both read "Default ⌃⌄", one for what plays and one for what
    // was being edited (Richard, 2026-11-03: "be logical", when the two didn't move together; 2026-11-09: "the logic of all
    // the layouts … some of it is confusing"). Editing follows what plays (followPlaying), so there is nothing left for a
    // second chooser to choose.
    var channelSection: some View {
        Section {
            // Said as Alarms says it has nothing set: the octopus, quiet, beside the line.
            if shown.isEmpty && !picked.isEmpty {
                HStack(spacing: 10) {
                    OctopusMark(color: ChumbyPalette.hex(0x2c5bae).opacity(0.7), blink: 0.08).frame(width: 34).accessibilityHidden(true)
                    Text("Nothing in this channel yet.").foregroundStyle(.secondary)
                }
            }
            // By id, never by index: following the playing channel swaps `rows` under the list.
            ForEach(shown, id: \.id) { widgetRow($0) }
                .onMove { from, to in
                    var on = shown
                    on.move(fromOffsets: from, toOffset: to)
                    // The list has already carried the row to its place under the finger: the new order is taken with
                    // no animation of its own, which redrew the dropped row (blank for a few frames, then back; film, 11-20).
                    var plain = Transaction(); plain.disablesAnimations = true
                    withTransaction(plain) { rows = on + rows.filter { !$0.on }; changed() }
                    model.tick()
                }
                .deleteDisabled(true)
            if !picked.isEmpty { addRow }
            // A save held under an alarm is said calmly, in the secondary ink, and stays until it has gone; a real failure
            // is the warning note.
            if heldForAlarm, let f = model.failed("chedit") { RowNote(icon: "clock", text: f, color: .secondary) }
            else if let f = model.failed("chedit") { FailNote(text: f, dismiss: model.dismissal("chedit")) }
            if let f = model.failed("nowPlaying") { FailNote(text: f, dismiss: model.dismissal("nowPlaying")) }
        } header: {
            // The channel is the header itself: its name, with the others in its menu (the tick on the one showing).
            HStack(alignment: .firstTextBaseline) {
                Menu {
                    Section("Channel") {
                        ForEach(channels, id: \.id) { c in
                            let name = title(c)
                            // The tick at once; the switch (and the list following it, below) once the menu has closed.
                            Button { model.tick(); MenuClose.then { model.playChannel(name, id: "nowPlaying") } } label: {
                                if name.trimmingCharacters(in: .whitespacesAndNewlines) == showing.trimmingCharacters(in: .whitespacesAndNewlines) { Label(name, systemImage: "checkmark") } else { Text(name) }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(channels.first { $0.id == picked }.map(title) ?? (showing.isEmpty ? "Choose a channel" : showing)).font(.custom("Trebuchet MS", size: 22).weight(.bold)).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold))
                    }
                    .foregroundStyle(.primary)
                }
                .accessibilityLabel("Channel, \(pickedTitle)")
                .accessibilityHint("Choose the channel the Chumby shows")
                Spacer()
                if !shown.isEmpty || reordering {
                    // The system's words for it: Edit, and Done in bold.
                    Button(reordering ? "Done" : "Edit") {
                        withAnimation(.snappy) { reordering.toggle() }
                        // Done sends what was changed at once, rather than 5 s on.
                        if !reordering { flush() }
                    }
                    .font(.body.weight(reordering ? .semibold : .regular)).foregroundStyle(.tint)
                }
            }
            .textCase(nil)
            .frame(minHeight: 32, alignment: .bottom)
        } footer: {
            if model.state.shuffle == 1 { SectionFoot("Shuffle is on, so your order won’t show until you turn it off.") }
        }
    }
    // What the screen is doing right now, apart from which channel: a jump to one widget, and shuffle. Named for the screen,
    // not "Now playing", which on Sounds means music.
    var onScreen: some View {
        Section {
            // Open flat and open in portrait (the posture he holds, whose page was half bare sea); folded, Home has it.
            if wide || size == .regular { ScreenRow() }
            // Only what plays in the channel showing, in its order (Richard, 11-18: "jump to widget and widget management in
            // general is buggy"): the Chumby's list holds every widget it has loaded, his own included, and a jump to one
            // the channel leaves out of its rotation, or one of his own kept to other channels, showed it for a moment and
            // bounced on to the next. The picture above and the menu's tick confirm it (a failure is said); nothing switches
            // under an alarm (model.cmd).
            Menu("Jump to a widget") {
                ForEach(jumpable, id: \.self) { n in
                    Button { jump(n) } label: { if n == jumped { Label(n, systemImage: "checkmark") } else { Text(n) } }
                }
            }.foregroundStyle(.tint)
            .disabled(jumpable.isEmpty)
            .id("jumprow")
            // Moves at once, and goes back, with the note, when the Chumby didn't take it or an alarm is ringing (12-23:
            // it stayed where he put it until the next reading, looking done).
            Toggle("Shuffle", isOn: Binding(get: { model.state.shuffle == 1 }, set: { on in
                let was = model.state.shuffle
                model.state.shuffle = on ? 1 : 0
                let sent = model.cmd("shuffle", on ? "1" : "0", id: "nowPlaying")
                Task { if !(await sent.value), model.state.shuffle == (on ? 1 : 0) { withAnimation(.snappy) { model.state.shuffle = was } } }
            }))
        } header: {
            // Open, as tall as the channel header across the fold, so the two panes' cards start level.
            SectionHead(icon: "tv", text: "On screen")
                .frame(minHeight: wide ? 32 : 0, alignment: .bottomLeading)
        }
    }

    // The widgets a jump can land on: the channel showing's own rotation (as edited here), else the Chumby's list.
    var jumpable: [String] {
        let names = Set(model.state.widgetNames)
        if let ch = channels.first(where: { $0.id == picked }), title(ch).trimmingCharacters(in: .whitespaces) == showing.trimmingCharacters(in: .whitespaces) {
            let here = shown.map(\.name).filter { names.isEmpty || names.contains($0) }
            if !here.isEmpty { return here }
        }
        return model.state.widgetNames.sorted()
    }
    func jump(_ name: String) {
        let sent = model.cmd("widget", name, id: "nowPlaying")
        Task {
            // Ticked once the Chumby has taken it, never before (a refusal under an alarm, or no answer, says why instead).
            guard await sent.value else { return }
            withAnimation(.snappy) { jumped = name }
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if jumped == name { withAnimation(.snappy) { jumped = nil } }
        }
    }

    var body: some View {
        ScrollViewReader { scroll in
        // The channel and its widgets lead, folded and in the left pane open; the screen's other controls follow.
        TwoPane {
            PageTitle("Channels")
            ReachRow()
            channelSection
        } right: {
            onScreen
        }
        // The Add widgets picker is the system's sheet in every posture, its Done the sheet's confirmation item.
        .fillCover(isPresented: Binding(get: { adding }, set: { if !$0 { closeAdd(scroll) } })) {
            NavigationStack {
                List { addSections.listRowBackground(GlassRow()) }
                    .seaList().background { SeaBackground().ignoresSafeArea() }
                    .navigationTitle("Add to \(pickedTitle)").navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { doneButton { closeAdd(scroll) } }
                    }
            }
            .tint(ChumbyPalette.acc(scheme == .dark))
            .foregroundStyle(ChumbyPalette.ink(scheme == .dark))
            .environment(\.colorScheme, scheme)
        }
        .onChange(of: picked) { _, _ in if adding { withAnimation(.snappy) { adding = false } } }
        // Leaving the app with an edit still waiting (Edit or the picker left open): it goes now, never lost.
        .onChange(of: phase) { _, p in if p == .background { flush() } }
        .onAppear {
            startFromCache()
            guard !posed, ["chsync", "chdemo", "chadd", "chedit", "cheditdemo", "jumpdemo", "jumprow"].contains(ChumbyModel.pose) else { return }
            posed = true
            Task {
                // For the build's film: a jump to the channel's second widget, said once the Chumby has taken it.
                // For the build's shot of the menu open: the page scrolled to it (CI taps it).
                if ChumbyModel.pose == "jumprow" { try? await Task.sleep(nanoseconds: 2_500_000_000); withAnimation(.snappy) { scroll.scrollTo("jumprow", anchor: .center) }; return }
                if ChumbyModel.pose == "jumpdemo" {
                    try? await Task.sleep(nanoseconds: 2_500_000_000); withAnimation(.snappy) { scroll.scrollTo("jumprow", anchor: .center) }
                    try? await Task.sleep(nanoseconds: 1_000_000_000); if let n = jumpable.last { jump(n) }
                    return
                }
                // For the build: the channel's list in Edit, its delete controls and grips.
                if ChumbyModel.pose == "chedit" { try? await Task.sleep(nanoseconds: 2_500_000_000); withAnimation(.snappy) { reordering = true }; return }
                // For the build's film: Edit, the last widget moved to the top, the second taken out, Done (the save goes, and the
                // stand-in Chumby reloads its channel, blanking what's playing for a few seconds); the list must hold still.
                if ChumbyModel.pose == "cheditdemo" {
                    try? await Task.sleep(nanoseconds: 2_500_000_000); withAnimation(.snappy) { reordering = true }
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    if shown.count > 1 { withAnimation(.snappy) { var on = shown; on.move(fromOffsets: IndexSet(integer: on.count - 1), toOffset: 0); rows = on + rows.filter { !$0.on } }; changed() }
                    try? await Task.sleep(nanoseconds: 2_000_000_000); if shown.count > 1 { model.tick(); remove(shown[1].id) }
                    try? await Task.sleep(nanoseconds: 2_000_000_000); withAnimation(.snappy) { reordering = false }; flush()
                    return
                }
                if ChumbyModel.pose == "chadd" { try? await Task.sleep(nanoseconds: 1_500_000_000); openAdd(); return }
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                if let n = model.state.channelNames.first(where: { $0 != model.state.channel }) { model.playChannel(n, id: "nowPlaying") }
                guard ChumbyModel.pose == "chdemo" else { return }
                try? await Task.sleep(nanoseconds: 2_000_000_000); openAdd()
                try? await Task.sleep(nanoseconds: 1_500_000_000); if let w = offered.first { add(id: w.id, name: w.name, own: w.own) }
                try? await Task.sleep(nanoseconds: 1_500_000_000); closeAdd(scroll)
            }
        }
        }
        .seaList()
        .dragToReorder(reordering)
        // Following a channel swaps the rows in one spring; the first fill, as the page opens, is drawn in place.
        .onChange(of: picked) { was, _ in if was.isEmpty { pick() } else { withAnimation(.snappy) { pick() } } }
        .onChange(of: model.chosenChannel) { _, c in if let c { followPlaying(c.name, chosen: true) } }
        // The Chumby's own switches too (its nightly times, a tap on the device), so the list is always the channel showing.
        .onChange(of: model.sys.chan) { _, _ in followPlaying(showing) }
        // The Chumby's own list, read again (on opening, after a save, a pull): the rows follow it unless something of his is
        // still on its way or being edited. They were filled once from the kept copy and never again, so a list changed
        // elsewhere, or a kept copy from before, stayed on screen (widget management "buggy", 11-18).
        .onChange(of: model.channelData) { _, _ in
            guard unsent == nil, !reordering, !adding, edited[picked] == nil, !picked.isEmpty else { return }
            withAnimation(.snappy) { pick() }
        }
        .onChange(of: model.state.channel) { _, _ in followPlaying(showing) }
        .task { await model.loadChannels(); if rows.isEmpty { startFromCache(); if rows.isEmpty { pick() } }; await loadCategories() }
        .onDisappear { flush() }
        // A save on its way is waited for first: read before it landed, the Chumby's old list came back over the edit
        // for a moment and then the edit again.
        .refreshable { flush(); await saveQueue?.value; if unsent == nil { edited = [:] }; await model.loadChannels(); await model.loadState(); if unsent == nil { withAnimation(.snappy) { pick() } } }
    }
}

// MARK: - Sounds
// What the Chumby is playing, and what his alarms play. It used to be a volume, a toggle, a list of Pandora station names
// that did nothing when tapped and a list of streams (Richard, 2026-11-05: "aou ds tab which is rn almost useless and so
// confusing"). Now, left: what's playing now with Stop and the volume, AirPlay, and the songs that woke him. Right: each
// alarm with what it plays, chosen right there from his tones, radio streams and Pandora stations; how loud they ring; and
// those sources themselves, which exist to be chosen there.
// What the Chumby is playing: the cover or a stand-in, the song when Pandora's history names it, Stop while something plays,
// and the Chumby's volume. One panel, so Sounds' Now and Home's Playing card are the same thing drawn the same way.
// `tab`: the tab it's on; while that tab is up and something plays, the history is read often, so the song shown is the
// one playing.
struct NowPlaying: View {
    @EnvironmentObject var model: ChumbyModel
    @ObservedObject private var art = SongArt.shared
    @ObservedObject private var radio = RadioStore.shared
    @AppStorage("lastVolume") private var lastVolume = 4
    let tab: Int
    let failID: String
    // Refused (an alarm is ringing), the slider goes back to the level the Chumby has (gate, 11-18): VolumeSlider follows
    // sys.vol, which setVolume leaves alone then.
    func set(_ v: Int) { if v > 0 { lastVolume = v }; model.setVolume(v, id: failID) }
    // The song playing, when the Chumby says its player is going and Pandora's history has a song from the last few
    // minutes; otherwise nothing is named rather than an old song.
    // What the card named when Stop was pressed.
    @State private var kept: (song: Song?, held: MusicReport?) = (nil, nil)
    static let swap = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.14).delay(0.1)), removal: .opacity.animation(.linear(duration: 0.08)))
    func stop(_ song: Song?, _ held: MusicReport?, mac: Bool) {
        kept = (song, held)
        if mac { model.stopMacMusic() } else { model.stopChumbyMusic(id: failID) }
    }
    var nowSong: Song? {
        guard model.state.musicPlaying, model.state.music?.source != "airplay", let s = model.songs.max(by: { $0.t < $1.t }), Date().timeIntervalSince1970 - s.t < 8 * 60 else { return nil }
        return s
    }
    var body: some View {
        // A song the Mac is playing here (chosen from "Play a song from the Mac") leads: the Chumby's own player isn't
        // what's playing then, and its Stop is the Mac's.
        let starting = model.macStarting
        let mac = starting ?? model.macPlaying
        // Stopped a moment ago (12-22): the card says so whatever an older copy of the state still has.
        // (12-23: its words are the ringing page's, on the same clock: "Stopping…", then "Waiting for the Chumby…")
        let stopping = model.musicStop?.onItsWay == true, stopped = model.musicStop == .stopped
        let stopWords = StopSteps.words(model.musicStop == .waiting ? .waiting : .stopping)
        // A Pandora station just asked for (Sounds' Pandora rows): named at once, with its Stop, until the Chumby plays it.
        let station = mac == nil ? model.pandoraStarting : nil
        let song = stopped ? nil : stopping && kept.song != nil ? kept.song : mac.map { Song(t: 0, title: $0.name, artist: $0.artist, album: $0.album) } ?? station.map { Song(t: 0, title: $0.name, artist: "", album: "") } ?? nowSong
        let playing = !stopped && (model.state.musicPlaying || mac != nil || station != nil || stopping)
        // A station's name isn't a song: no cover is looked up for it.
        let f = station == nil ? song.flatMap { art.found[SongArt.key($0)] } : nil
        // Playing with no song known yet: the station, when the Chumby names one.
        // While it is being stopped, what was named at the press stays named (12-22: a reading landing first made the words change twice).
        let held = stopping && kept.held != nil ? kept.held : model.state.music.flatMap { $0.playing && !$0.label.isEmpty ? $0 : nil }
        // What's named, as one thing: cover and words change together in one fade (11-12 gate: a failed start blanked the
        // cover, then printed "Nothing playing" over the song, then the note came, in three beats).
        let identity = song.map(SongArt.key) ?? (playing ? "playing" + (held?.label ?? "") : stopped ? "stopped" : "none")
        // The radio (12-25) has the card while it plays, starts or waits paused, unless the Chumby's own player, a song
        // from the Mac or a station just asked for is what's on: then that is, as before.
        let onRadio = radio.shown.live && mac == nil && station == nil && !model.state.musicPlaying && !stopping
        VStack(alignment: .leading, spacing: 14) {
            if onRadio { RadioHead() } else {
            HStack(spacing: 14) {
                ZStack(alignment: .leading) {
                    HStack(spacing: 14) {
                        // The cover crossfades in over the stand-in, and the stand-in then goes: nothing of it is left to show
                        // round the cover's edge (12-17: the cover looked framed inside its square).
                        ZStack {
                            if f?.image == nil {
                                ZStack {
                                    ChumbyPalette.hex(0x2c5bae).opacity(playing ? 1 : 0.45)
                                    if playing { Image(systemName: "music.note").font(.system(size: 30, weight: .semibold)).foregroundStyle(.white) }
                                    else { OctopusMark(color: .white.opacity(0.85), eyes: ChumbyPalette.hex(0x2c5bae), blink: 0.08).padding(14) }
                                }
                                // Leaves only once the cover has faded in over it, so the square is never see-through.
                                .transition(.asymmetric(insertion: .opacity, removal: .opacity.animation(.linear(duration: 0.05).delay(0.4))))
                            }
                            if let i = f?.image { Image(platform: i).resizable().scaledToFill().transition(.opacity) }
                        }
                        .animation(.easeInOut(duration: 0.35), value: f?.image != nil)
                        .frame(width: 72, height: 72).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            if let song {
                                // A station's name is what he just tapped: whole, on two lines if it needs them (gate 11-25:
                                // "Sunny Day Re…"), with its status on one line, inside the cover's height.
                                Text(station != nil ? song.title : CoverMatch.shown(song.title)).font(.custom("Trebuchet MS", size: 19).weight(.bold)).lineLimit(station != nil ? 2 : 1)
                                    // Folded, beside Stop, two lines still cut "Cocteau Twins & Slowdive Ra…" (run 3): a
                                    // station's name gives a little size rather than words.
                                    .minimumScaleFactor(station != nil ? 0.7 : 1)
                                // Chosen a moment ago and not yet sounding: said so, where its artist will be.
                                // Two lines while starting, so the one status of the wait is never cut short beside the spinner.
                                Text(stopping ? stopWords : station != nil ? "Starting…" : starting != nil ? "Starting on the Chumby…" : song.artist).foregroundStyle(.secondary).lineLimit(starting != nil ? 2 : 1)
                                    .contentTransition(.identity)   // changed in one cut, at the press: a crossfade printed both (12-22)
                            } else if playing, let held {
                                Text(held.label).font(.custom("Trebuchet MS", size: 19).weight(.bold)).lineLimit(2).minimumScaleFactor(0.7)
                                Text(stopping ? stopWords : held.source == "pandora" ? "Pandora" : held.source == "airplay" ? "AirPlay" : "Radio").foregroundStyle(.secondary).lineLimit(1)
                                    .contentTransition(.identity)
                            } else {
                                Text(stopping ? stopWords : playing ? "Playing" : stopped ? "Stopped" : "Nothing playing").contentTransition(.identity).font(.custom("Trebuchet MS", size: 19).weight(.bold))
                            }
                        }
                    }
                    // Old out, then new in, never both drawn (11-12 gate: a crossfade printed one song over the other).
                    .id(identity).transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.16).delay(0.12)),
                                                         removal: .opacity.animation(.easeIn(duration: 0.12))))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(.easeInOut(duration: 0.3), value: identity)
                Spacer(minLength: 8)
                // Stop only while something plays: with nothing to stop, it's a dead button.
                // Pressed: a wheel in its place at once, until the Chumby says nothing plays (12-22).
                // Both in one box of Stop's own size, centred, and never both drawn: Stop goes, then the wheel comes.
                let wheel = starting != nil || stopping, canStop = playing && (mac != nil || model.sys.ringing == nil)
                if wheel || canStop { ZStack {
                if wheel {
                    // No Stop until there's something to stop: the Mac is still getting it to the Chumby.
                    ProgressView().accessibilityLabel(stopping ? "Stopping" : "Starting").transition(Self.swap)
                } else {
                    // Not under an alarm: what plays then is the alarm, and its Stop is the ringing card's. A second Stop
                    // here only cut the music off and left the alarm going, silent.
                    Button { stop(song, held, mac: mac != nil) } label: { Image(systemName: "stop.fill").font(.system(size: 20, weight: .semibold)).frame(width: 44, height: 44) }
                        .buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel("Stop").transition(Self.swap)
                }
                }.frame(width: 60, height: 60) }
            }
            // Asked again whenever the song changes: it's often nil on first appearance, before state and history arrive.
            .task(id: song.map(SongArt.key)) { if let song, station == nil { art.look(song) } }
            }
            // Mute is volume 0 (the panel's MusicPlayer setMute never reaches the mixer); Unmute goes back to the last level.
            VolumeSlider(level: model.sys.vol, label: "Volume", commit: set) { shown in
                Button {
                    if shown > 0 { lastVolume = shown; set(0) } else { set(lastVolume > 0 ? lastVolume : 4) }
                } label: { Image(systemName: shown > 0 ? "speaker.wave.2.fill" : "speaker.slash.fill").frame(width: 26) }
                .buttonStyle(.borderless).accessibilityLabel(shown > 0 ? "Mute" : "Unmute")
            }
            // Its own note (a Stop not confirmed, a volume turned down) and the Mac song's (it couldn't start, or didn't stop)
            // are rows of their own under the card (FailRow), so nothing here can move for them.
        }
        .padding(.vertical, 6)
        .animation(.snappy, value: playing)
        // While this tab is up, the Mac is asked what it's playing here: often while it is, so the card lets go soon after
        // the song ends, and now and then otherwise, so a song started earlier (the phone has been away) shows.
        .task(id: model.tab == tab) {
            while model.tab == tab && !Task.isCancelled && MacMusic.reachable {
                await model.loadMacPlaying()
                try? await Task.sleep(nanoseconds: model.macPlaying != nil ? 8_000_000_000 : 30_000_000_000)
            }
        }
        // For the build's films (12-22): Stop pressed here, on a stand-in that goes quiet 3 s later, or never does.
        .task {
            guard ChumbyModel.pose == "stopmusic", tab == model.tab else { return }
            for _ in 0..<60 where !model.state.musicPlaying { try? await Task.sleep(nanoseconds: 100_000_000) }
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            stop(nowSong, model.state.music.flatMap { $0.playing && !$0.label.isEmpty ? $0 : nil }, mac: false)
        }
        // For the build's film: the volume set to 60 from here, on a stand-in that applies it two seconds later.
        .task { if ChumbyModel.pose == "voldemo", tab == model.tab { try? await Task.sleep(nanoseconds: 3_500_000_000); set(60) } }
        .task(id: model.tab == tab && model.state.musicPlaying) {
            while model.tab == tab && !Task.isCancelled {
                await model.loadSongs(force: model.state.musicPlaying)
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
    }
}

// A failure's note in a row of its own: the row opens with its words (NoteSteps); the words go, then it closes (ChumbyModel.fail).
struct FailRow: View {
    let id: String
    @EnvironmentObject private var model: ChumbyModel
    var body: some View {
        if let f = model.failed(id) {
            // A kept note (the Mac song's) has its ✕, and stays until it is put away.
            FailNote(text: f, dismiss: model.dismissal(id))
                .opacity(model.arriving.contains("row:" + id) || model.fading.contains("row:" + id) ? 0 : 1)
                .listRowSeparator(.hidden, edges: .top)
        }
    }
}

// A note among the stations: its divider starts where the stations' names do, as theirs do, not at the note's own icon
// (later list 11-24). A station row's Label, unseen and flat, carries the line's start; the note itself stays put.
extension View {
    func stationDivider() -> some View {
        ZStack(alignment: .topLeading) {
            Label {
                Color.clear.frame(width: 1, height: 0).alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            } icon: { Image(systemName: "play.fill") }
            .frame(height: 0).clipped().hidden().accessibilityHidden(true)
            self
        }
    }
}
// A Pandora station, played on the Chumby with a tap: the one starting shows its spinner, the one playing its sound.
struct PandoraRow: View {
    @EnvironmentObject var model: ChumbyModel
    let station: NamedID
    var body: some View {
        let starting = model.pandoraStarting == station
        let playing = model.pandoraStarting == nil && model.musicStop == nil && model.state.music?.pandoraStation == station.id
        Button { if !playing && !starting { model.playPandora(station) } } label: {
            HStack(spacing: 10) {
                Label {
                    Text(station.name).lineLimit(2).foregroundStyle(.primary)
                } icon: {
                    Image(systemName: playing ? "speaker.wave.2.fill" : "play.fill")
                        .symbolEffect(.variableColor.iterative, isActive: playing)
                        .foregroundStyle(.tint)
                        .contentTransition(.symbolEffect(.replace))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if starting { ProgressView() }
                else if playing { Text("Playing").font(.subheadline).foregroundStyle(.secondary) }
            }
            .frame(minHeight: 34).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(IconTimed(key: "a Pandora station playing", moving: playing))
        .disabled(model.unreachable)
        .animation(.snappy, value: playing)
        .animation(.snappy, value: starting)
        .accessibilityLabel(playing ? "\(station.name), playing" : starting ? "\(station.name), starting" : "Play \(station.name)")
    }
}
@MainActor enum TonePose { static var posed = false }
// The build's films of it (soundsplay scene, never on his phone): a station tapped 3 s in, then another while it plays
// (pandoraswitch), or Stop on the Now card once it plays (pandorastop).
@MainActor enum PandoraPose {
    static var posed = false
    static func run(_ model: ChumbyModel) async {
        let pose = ChumbyModel.pose
        guard pose.hasPrefix("pandora"), !posed else { return }
        posed = true
        Task { @MainActor in
            for _ in 0..<60 where model.state.pandora.isEmpty { try? await Task.sleep(nanoseconds: 100_000_000) }
            guard model.state.pandora.count > 1 else { return }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            // pandoramid (gate 11-26): a station further down, to show its note under it
            model.playPandora(pose == "pandoramid" ? model.state.pandora[min(3, model.state.pandora.count - 1)] : model.state.pandora[0])
            guard pose == "pandoraswitch" || pose == "pandorastop" else { return }
            for _ in 0..<200 where model.state.music?.pandoraStation == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if pose == "pandoraswitch" { model.playPandora(model.state.pandora[1]) } else { model.stopChumbyMusic(id: "sounds") }
        }
    }
}

// The one volume control, for the Chumby's listening volume (Home's Playing card, Sounds' Now) and his alarm volume
// (Sounds' alarms) alike. It shows `level`, the model's (the Chumby's, or a level just set and held until the Chumby
// confirms it), except while his finger is on it; let go, the value goes to `commit` once, and it follows `level` again,
// so a refused or failed change goes back to what the Chumby has, and a stale reading can't move it while he drags.
struct VolumeSlider<Lead: View>: View {
    let level: Int
    var step = 1
    let label: String
    var bubble: String? = nil
    let commit: (Int) -> Void
    let lead: (Int) -> Lead
    init(level: Int, step: Int = 1, label: String, bubble: String? = nil, commit: @escaping (Int) -> Void, @ViewBuilder lead: @escaping (Int) -> Lead) {
        self.level = level; self.step = step; self.label = label; self.bubble = bubble; self.commit = commit; self.lead = lead
    }
    @State private var shown = 0.0
    @State private var dragging = false
    // Bumped on each send, so the slider looks at the model's level again even when that level didn't change.
    @State private var sends = 0
    private struct Sync: Equatable { let level: Int; let sends: Int }
    private func send(_ v: Int) {
        let v = min(max(v, 0), 100)
        shown = Double(v)
        commit(v)
        sends += 1
    }
    var body: some View {
        HStack(spacing: 12) {
            lead(Int(shown))
            Slider(value: $shown, in: 0...100, step: Double(step)) { e in
                dragging = e
                if !e { send(Int(shown)) }
            }
            .accessibilityLabel(label).tint(ChumbyPalette.orange)
            // VoiceOver's swipe up and down moves the slider without a drag, which never sent anything. 5% a swipe at
            // least: 1% was a send (and a haptic) for each barely audible step.
            .accessibilityAdjustableAction { d in
                let by = max(step, 5)
                switch d {
                case .increment: send(Int(shown) + by)
                case .decrement: send(Int(shown) - by)
                @unknown default: break
                }
            }
            .overlay(alignment: .trailing) { if let bubble { LandBubble(mark: bubble) } }
            Text("\(Int(shown))%").font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 40, alignment: .trailing)
        }
        .task(id: Sync(level: level, sends: sends)) {
            guard !dragging, level >= 0, Int(shown) != level else { return }
            if sends > 0 { withAnimation(.snappy) { shown = Double(level) } } else { shown = Double(level) }
        }
    }
}

// The value's list page pushed over Sounds, as the destination hands it over: a view with nothing stored in it, which
// has the tab make the page in this view's own body, never the page made in the destination's closure (see PinsPushed:
// See all froze 1.1 to 21.6 s on its first push that way, 12-22). The tab leaves the way to make it on the desk each
// time it is worked out; the model is watched here, so the page follows a reading as it did.
@MainActor enum SoundChooserDesk { static var page: (() -> AnyView?)?; static var last: SoundChooser? }
struct SoundChooserPushed: View {
    @EnvironmentObject var model: ChumbyModel
    var body: some View {
        Group { if let page = SoundChooserDesk.page?() { page.environmentObject(model) } }
            .holdsWhileMoving("chooser")
    }
}

struct SoundsTab: View {
    @EnvironmentObject var model: ChumbyModel
    @ObservedObject private var wake = CalendarWake.shared
    @Environment(\.colorScheme) private var scheme
    @State private var addStream = false
    @State private var addStation = false
    @State private var pickSong = false
    // The value whose list page is open: a page pushed over Sounds in every posture, with the system's Back.
    @State private var choosing: SoundChooser?
    // The station search, pushed over Sounds (12-25).
    @State private var findStation = false
    @StateObject private var draft = MacSongDraft()
    // What he typed starts afresh at each opening of the song picker (the system's sheet, in every posture).
    func openPicker() { draft.clear(); pickSong = true }
    @State private var stationLink = ""
    @State private var streamURL = ""
    @State private var streamName = ""
    @State private var pendingRemoval: Stream?
    @State private var editingStreams = false
    var dark: Bool { scheme == .dark }

    var scanNote: String? {
        switch model.state.pandoraScan.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "waiting": return "Listening for 4 minutes. On the Chumby, open Music, then Pandora Radio."
        case "timeout": return "Didn’t see the station list. Tap again, then open Pandora on the Chumby."
        case "error": return "That didn’t work. Try again."
        default: return nil
        }
    }
    // His own alarms still to come, in time order: a one-off that has already gone off has nothing left to play.
    var mine: [Alarm] {
        let now = Int(Date().timeIntervalSince1970 / 60)
        return model.state.alarms.filter { !$0.isPlaceholder && !$0.isHelper && !$0.isCalendar && !($0.when == "once" && (Int($0.time) ?? 0) <= now) }
            .sorted { $0.localMinutes < $1.localMinutes }
    }
    // How calendar alarms ring: the saved set, else how the first one rings now.
    var calendarSound: Alarm? {
        guard wake.rules.enabled || model.state.alarms.contains(where: \.isCalendar) else { return nil }
        return wake.sharedSettings(model.state) ?? model.state.alarms.first(where: \.isCalendar)
    }

    // One alarm and what it plays, chosen from the same sources the editor offers, sent the careful way.
    // What it plays sits under the alarm, the row's full width (Richard, 2026-11-13, build 281: the capsules beside the
    // alarm cut every station to "Pandora: Sunny C…" and stood at three widths and three x positions). Every value now
    // starts at the row's inset and ends at the same trailing edge with its chevron, and a long station name takes a
    // second line rather than losing its words.
    @State private var picked: [String: String] = [:]
    // A value that opens its list page is drawn as navigation, never as a menu (Richard, 12-14, of Fade in's "Chumby
    // default ⌃⌄": "dont show a list indicator like the arrows when its another screen make a button that clearly
    // communicate that options r on another screen"). The whole row is the button: what it is, the value in the tint
    // (as Calendar's "How they ring" row draws its sound), and the system's › at the trailing edge. ⌃⌄ is kept for
    // real in-place menus only. A long name takes more lines, never "…"; a new value is drawn in place, never crossfaded.
    func soundRow(_ title: String, _ detail: String, _ a: Alarm, mark: String?) -> some View {
        // A tap opens the list page (never a Menu: a slow press-and-drag on a value opened the menu and picked on
        // release, and the open menu hopped when the value resized). The value is what he picked, drawn at once, so
        // it is already the new words when the page has gone back.
        Button { choosing = SoundChooser(id: a.key, title: title, calendar: mark == nil) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text(picked[a.key] ?? a.soundText).foregroundStyle(.tint).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                        .transaction { $0.animation = nil }
                        .overlay(alignment: .topLeading) { if let mark { LandBubble(mark: mark) } }
                }
                Spacer(minLength: 8)
                NavChevron()
            }
            .padding(.vertical, 4)
            // Held to the row's top while the list grows or shrinks the row, so the alarm's time never jumps and drifts
            // back on a pick that changes the value's lines (gate on cd1ebc6: it centred, 10 pt off, then settled).
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), plays \(picked[a.key] ?? a.soundText)")
        .accessibilityHint("Opens the sounds to choose from")
    }
    // What he picked stays drawn until the model says it too (or a few seconds pass: a refused save goes back to what the
    // Chumby has), so a slow Chumby never shows new, old, new (gate, 11-14).
    func release(_ key: String, until matches: @escaping @MainActor () -> Bool) {
        Task { @MainActor in
            for _ in 0..<60 { if matches() { break }; try? await Task.sleep(nanoseconds: 100_000_000) }
            picked[key] = nil
        }
    }
    // The alarm (his own, or the calendar's) a chooser was opened for.
    func alarm(for id: String) -> Alarm? { mine.first { $0.key == id } ?? calendarSound.flatMap { $0.key == id ? $0 : nil } }
    // The page a value opens: Tones, Radio, Pandora, Silent, a check on the current one.
    @ViewBuilder func chooserPage(_ c: SoundChooser) -> some View {
        let back = { choosing = nil }
        if let a = alarm(for: c.id) {
            let tag = a.soundTag(streams: model.state.streams)
            SoundListPage(name: c.title, sections: soundSections(a, tag: tag),
                          current: tag, pick: { t in chooseSound(a, t, mark: c.calendar ? nil : a.key) }, done: back)
        } else {
            Color.clear.onAppear { choosing = nil }
        }
    }
    func soundSections(_ a: Alarm, tag: String) -> [PickSection] {
        var sections = [PickSection(title: "Tones", options: model.state.tones.map { PickOption(tag: "beep:" + $0, label: $0, tone: $0) })]
        if !model.state.streams.isEmpty { sections.append(PickSection(title: "Radio", options: model.state.streams.map { PickOption(tag: "stream:" + $0.key, label: $0.name.isEmpty ? $0.url : $0.name) })) }
        if !model.pandoraStations.isEmpty { sections.append(PickSection(title: "Pandora", options: model.pandoraStations.map { PickOption(tag: "pandora:" + $0.id, label: $0.name) })) }
        // A sound that isn't among the options (lists not loaded yet, a station since removed) is the page's first row.
        if tag.isEmpty { sections.insert(PickSection(title: "Now", options: [PickOption(tag: "", label: a.soundText)]), at: 0) }
        return sections + [PickSection(title: nil, options: [PickOption(tag: "none", label: "Silent")])]
    }
    // The pick lands as the value at once (the page is still up, so the tab under it changes unseen), and the save and
    // the rows it moves wait until the page has gone back.
    func chooseSound(_ a: Alarm, _ t: String, mark: String?) {
        guard t != a.soundTag(streams: model.state.streams) else { return }
        var b = a; b.setSound(t, streams: model.state.streams, stations: model.pandoraStations)
        picked[a.key] = b.soundText
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            withAnimation(.snappy) {
                if mark != nil { model.change(.replace(a, b)); release(a.key) { alarm(for: a.key)?.soundText == b.soundText } }
                else { commitCalendar(b, key: a.key) }
            }
        }
    }
    // Back to what the Chumby has, in one cut, if the save is turned down; the note keeps Retry and ✕.
    func commitCalendar(_ b: Alarm, key: String) {
        model.letGo("calsound")
        Task {
            if let why = await model.saveCalendarTemplate(b) { model.fail("calsound", why) }
            picked[key] = nil
        }
    }

    // A play's note (refused, didn't start) comes under the station he tapped; one near the screen's foot is brought into
    // view, by the least scroll (no anchor), so it is never below the fold (gate 11-26).
    var body: some View {
        // The value's page as the pushed view makes it (SoundChooserPushed), from what this tab holds now.
        // The page last opened stays made while it slides away (its value is already nil then).
        let _ = (SoundChooserDesk.last = choosing ?? SoundChooserDesk.last)
        let _ = (SoundChooserDesk.page = { (choosing ?? SoundChooserDesk.last).map { AnyView(chooserPage($0)) } })
        ScrollViewReader { scroll in
            content.onChange(of: model.failed("pplay")) { _, f in
                guard f != nil else { return }
                Task { try? await Task.sleep(nanoseconds: 350_000_000); withAnimation(.snappy) { scroll.scrollTo("pplaynote") } }
            }
            // For the build's stills (never on the phone): the Radio section brought into view.
            .task {
                // The search opened from here, not from the section: folded, the section is below the fold and not made yet.
                if ChumbyModel.pose == "radiofind" { try? await Task.sleep(nanoseconds: 2_500_000_000); findStation = true; return }
                guard ChumbyModel.pose == "radiolist" else { return }
                try? await Task.sleep(nanoseconds: 3_000_000_000); scroll.scrollTo("radiofindrow", anchor: .bottom)
            }
        }
    }
    var content: some View {
        // Open flat, the song picker takes the right pane (its own title row and list), with the Now card live beside it.
        TwoPane {
            PageTitle("Sounds")
            ReachRow()
            // AirPlay in the Now card, under the volume: it's how music reaches the Chumby, and alone it was a one-row
            // capsule beside rounded cards (designer, 11-11).
            Section {
                NowPlaying(tab: 3, failID: "sounds")
                    // Its divider starts at the card's inset, as every other row's does, not under the song's words.
                    .alignmentGuide(.listRowSeparatorLeading) { d in d[.leading] }
                    // For the build (the mock's fail scene): an alarm's sound, the alarm volume and the fade each turned
                    // down, so their notes are seen under their rows (soundsfail).
                    // For the build's film (-pose tonetry, 12-23): the first alarm's sound page pushed, its first tone tried
                    // (a wheel, then Stop), and Stop pressed 4 s later (a wheel, then ▶︎; on the mock's tonefail scene Stop
                    // comes back with its note, and goes by itself when the tone is over). In a task of its own: the
                    // push takes this row off screen.
                    .task {
                        guard ChumbyModel.pose == "tonetry", !TonePose.posed else { return }
                        TonePose.posed = true
                        Task { @MainActor in
                            for _ in 0..<80 where mine.isEmpty || model.state.tones.isEmpty { try? await Task.sleep(nanoseconds: 100_000_000) }
                            guard let a = mine.first, let tone = model.state.tones.first else { return }
                            try? await Task.sleep(nanoseconds: 4_000_000_000); choosing = SoundChooser(id: a.key, title: "\(a.clock) \(a.meridiem)")
                            try? await Task.sleep(nanoseconds: 3_500_000_000); model.tryTone(tone)
                            try? await Task.sleep(nanoseconds: 4_000_000_000); model.stopTone()
                        }
                    }
                    .task {
                        guard ChumbyModel.pose == "soundsfail" else { return }
                        for _ in 0..<60 where mine.isEmpty || model.state.volume < 0 { try? await Task.sleep(nanoseconds: 100_000_000) }
                        try? await Task.sleep(nanoseconds: 1_000_000_000)
                        // A different sound, as he picks one there.
                        if let a = mine.first {
                            var b = a
                            let tag = a.type == "beep" ? (model.state.streams.first.map { "stream:" + $0.key } ?? "none") : "beep:Beep"
                            b.setSound(tag, streams: model.state.streams, stations: model.pandoraStations)
                            model.change(.replace(a, b))
                        }
                        model.change(.volume(model.state.volume >= 95 ? model.state.volume - 5 : model.state.volume + 5))
                        model.change(.fade(model.state.fade == 30 ? 15 : 30))
                    }
                FailRow(id: "sounds")
                FailRow(id: "macmusic")
                // Goes back, with the note below, when the Chumby didn't take it (12-23).
                Toggle(isOn: Binding(get: { model.sys.airplayOn }, set: { on in
                    model.sys.airplayOn = on
                    let sent = model.cmd("airplay", on ? "1" : "0", id: "airplay")
                    Task { if !(await sent.value), model.sys.airplayOn == on { withAnimation(.snappy) { model.sys.airplayOn = !on } } }
                })) {
                    Label("Accept AirPlay", systemImage: "airplayaudio")
                }
                .padding(.trailing, 2)
                if let f = model.failed("airplay") { FailNote(text: f, dismiss: model.dismissal("airplay")) }
                // Any song in his Mac's Music library, played here by the Mac: only where the app knows the Mac, and
                // while the Chumby accepts AirPlay, which is how the Mac reaches it.
                if MacMusic.reachable && model.sys.airplayOn {
                    Button { openPicker() } label: {
                        Label("Play a song from the Mac", systemImage: "music.note.list")
                            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading).contentShape(Rectangle())
                    }
                    .foregroundStyle(.tint).disabled(model.unreachable)
                    .task { await MacMusicPose.sounds(model) { openPicker() } }
                }
            } header: { SectionHead(icon: "speaker.wave.2.fill", text: "Now") }
            // Straight under Now, above the stations (Richard, 12-02: "woke up to farther up"; the gate on 12-14 found it
            // back under Pandora on main).
            WokeUpTo()
            // Radio (12-25): his favourite stations, each played with a tap, and the search. The Now card above names
            // the station and the song, with Pause and Next.
            RadioSection(finding: $findStation)
            // His Pandora stations, each played now with a tap (11-25); the Now card above shows it starting, playing, and
            // its Stop. The stations themselves are kept under Stations, beside the alarms that play them.
            if !model.state.pandora.isEmpty {
                Section {
                    ForEach(model.state.pandora) { st in
                        PandoraRow(station: st)
                        if st.id == model.pplayStation, let f = model.failed("pplay") { FailNote(text: f, dismiss: model.dismissal("pplay"), station: true).stationDivider().id("pplaynote") }
                    }
                    // a station no longer on the list: the note under the list, as before
                    if !model.state.pandora.contains(where: { $0.id == model.pplayStation }), let f = model.failed("pplay") { FailNote(text: f, dismiss: model.dismissal("pplay"), station: true).stationDivider().id("pplaynote") }
                } header: { SectionHead(icon: "radio", text: "Pandora") }
                    .task { await PandoraPose.run(model) }
            }
        } right: {
            Section {
                // A row arriving with a fresher reading slides into its place rather than reshuffling the list in a frame.
                ForEach(mine, id: \.key) { a in
                    soundRow("\(a.clock) \(a.meridiem)", [a.name, a.whenUnlessNamed].filter { !$0.isEmpty }.joined(separator: " · "), a, mark: a.key)
                    // Its own row, so it springs in and out as a row does (MarkNote).
                    MarkNote(mark: a.key).noteRow(lead: 0)
                }
                if let c = calendarSound {
                    soundRow("Calendar alarms", "Set by your calendar", c, mark: nil)
                    // The Chumby turned the pick down: the words went back to what it holds, and the note stays with
                    // Retry and ✕ (as his own alarms' notes do) until it's sent again or put away.
                    if let f = model.failed("calsound") {
                        FailNote(text: f, dismiss: { model.clearFailedCalendarPick(); model.dismissal("calsound")?() },
                                 retry: model.failedCalendarPick.map { t in { picked[t.key] = t.soundText; model.clearFailedCalendarPick(); commitCalendar(t, key: t.key) } },
                                 head: "Couldn’t change the sound")
                            .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 12, trailing: 20))
                    }
                }
                if mine.isEmpty && calendarSound == nil { Text("No alarms yet.").foregroundStyle(.secondary) }
            } header: { SectionHead(icon: "alarm", text: "Alarms play", color: ChumbyPalette.sub(dark)) }
            .animation(.snappy, value: mine.map(\.key))
            Section {
                ForEach(model.state.streams, id: \.key) { s in
                    // Taken out as every list's rows are (11-18: "the right side minus sign for delete ... makes no sense"):
                    // Edit in the heading, the red disc at the row's start. It was the last ⊖ at a row's end.
                    HStack(spacing: 0) {
                        LeadingRemove(editing: editingStreams, label: "Remove \(s.name.isEmpty ? "this stream" : s.name)") { pendingRemoval = s }
                            .padding(.trailing, editingStreams ? -7 : 0)
                        Label(s.name.isEmpty ? s.url : s.name, systemImage: "dot.radiowaves.left.and.right").lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                        .frame(minHeight: 30)
                        .padding(.vertical, 4)
                        .animation(.snappy, value: editingStreams)
                        .asks("Remove \(s.name.isEmpty ? "this stream" : s.name)?", isPresented: .init(get: { pendingRemoval?.key == s.key }, set: { if !$0 { pendingRemoval = nil } })) {
                            Button("Remove", role: .destructive) {
                                withAnimation(.snappy) {
                                    model.state.streams.removeAll { $0.key == s.key }
                                    if model.state.streams.isEmpty { editingStreams = false }
                                }
                                Task { await model.saveStreams() }
                            }
                        }
                }
                AddRow("Add a radio stream") { addStream = true }
                if let f = model.failed("streams") { FailNote(text: f, dismiss: model.dismissal("streams")) }
                // Pandora's stations come from the Chumby itself, once Pandora has been opened there.
                Button {
                    Task {
                        let was = model.state.pandoraScan
                        model.clearFail("pscan")
                        model.state.pandoraScan = "waiting"   // at the press (12-22), put back if it didn't get there
                        do { try await model.api?.post("pscan") }
                        catch { model.state.pandoraScan = was; model.fail("pscan", "Couldn’t start listening. \(AlarmWriter.explain(error))") }
                    }
                } label: {
                    HStack(spacing: 10) {
                        // A station just added by its link is named here, on the row that counts them: the control shows
                        // the state, and no separate line is left behind to be put away.
                        // Inside the label's title, so both lines share the words' left edge, not the glyph's.
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.state.pandora.isEmpty ? "Get my Pandora stations" : "Pandora · \(model.state.pandora.count) station\(model.state.pandora.count == 1 ? "" : "s")")
                                if let name = model.stationAdded { Text("Newest: \(name)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                            }
                        } icon: { Image(systemName: "antenna.radiowaves.left.and.right") }
                        Spacer(minLength: 8)
                        if !model.state.pandora.isEmpty { Text("Update").font(.subheadline.weight(.semibold)).foregroundStyle(.tint) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(model.state.pandora.isEmpty ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                if let f = model.failed("pscan") { FailNote(text: f, dismiss: model.dismissal("pscan")) }
                // A new station without getting up: made in Pandora on the phone, its link pasted here. The Chumby looks
                // the station up itself (Richard, 2026-11-10: "at least add new pandora stations from apps").
                AddRow(title: "Add a Pandora station", trailing: {
                    if model.addingStation { Text("Looking it up…").font(.subheadline).foregroundStyle(.secondary); ProgressView() }
                }) { stationLink = ""; addStation = true }
                    .disabled(model.addingStation || model.unreachable)
                if let f = model.failed("pandora") { FailNote(text: f, dismiss: model.dismissal("pandora")) }
            } header: { EditHead(icon: "radio", text: "Stations", color: ChumbyPalette.sub(dark), editing: $editingStreams, shown: !model.state.streams.isEmpty)
                // For the build's film: the stations in Edit (CI scrolls the page to them), then Done.
                .task {
                    guard ChumbyModel.pose == "streamsedit" else { return }
                    try? await Task.sleep(nanoseconds: 3_000_000_000); withAnimation(.snappy) { editingStreams = true }
                    try? await Task.sleep(nanoseconds: 6_000_000_000); withAnimation(.snappy) { editingStreams = false }
                } } footer: { if let scanNote { SectionFoot(scanNote) } }
        }
        .seaList()
        .refreshable { await model.loadSys(); await model.loadState(); await model.loadSongs(force: true); await RadioStore.shared.load() }
        .radioWatch(on: model.tab == 3)
        // A value's list is pushed (the system's Back and edge swipe) in every posture.
        .navigationDestination(isPresented: Binding(get: { choosing != nil }, set: { if !$0 { choosing = nil } })) { SoundChooserPushed() }
        .navigationDestination(isPresented: $findStation) { RadioFindPage() }
        .fillCover(isPresented: $pickSong) { MacSongPicker(draft: draft).environmentObject(model) }
        .alert("Add a Pandora station", isPresented: $addStation) {
            TextField("Pandora link", text: $stationLink).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            Button("Add") { let l = stationLink; stationLink = ""; Task { await model.addPandora(l) } }
            Button("Cancel", role: .cancel) { stationLink = "" }
        } message: { Text("In Pandora, open the station, tap Share, then Copy Link, and paste it here.") }
        .alert("Add a radio stream", isPresented: $addStream) {
            TextField("MP3 stream address", text: $streamURL).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            TextField("Station name", text: $streamName)
            Button("Add") {
                model.clearFail("streams")
                guard streamURL.hasPrefix("http://") || streamURL.hasPrefix("https://") else { model.fail("streams", "That isn’t a web address. It should start with http://"); return }
                model.state.streams.append(Stream(name: streamName.isEmpty ? streamURL : streamName, url: streamURL))
                streamURL = ""; streamName = ""
                Task { await model.saveStreams() }
            }
            Button("Cancel", role: .cancel) { streamURL = ""; streamName = "" }
        }
    }
}

// MARK: - Tinker
// One settings page he reads at a glance. The title stays "Enjoy tinkering?" (Richard, 2026-11-05: "no enjoy tinkering is
// fun"). Nothing here is taken away by a swipe: a swipe slid the row's time off the card and left a square Delete inside
// the rounded card ("looks fucked", 2026-11-05), so every removal is a control in the row itself.
struct TinkerTab: View {
    @State private var editingX = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.paneLayout) private var wide
    @EnvironmentObject var model: ChumbyModel
    @Environment(\.colorScheme) private var scheme
    @State private var newAccount = ""
    @FocusState private var accountFocused: Bool
    @FocusState private var addressFocused: Bool
    @State private var confirm: String?
    @State private var address = ""
    @State private var connection = false
    @State private var reading: ReaderItem?
    var dark: Bool { scheme == .dark }
    // "Connecting…" until the new address has answered a reading, and only then folded away as "Connected"; no answer is
    // said, with the field left open (12-23: it closed at once and read "Connected" off the old address's last reading).
    @State private var connecting = false
    func connect() {
        guard !connecting else { return }
        model.clearFail("connect")
        let to = address.trimmingCharacters(in: .whitespacesAndNewlines)
        model.address = to
        guard let api = model.api else { model.fail("connect", "That isn’t an address the app can use."); return }
        model.needsAddress = false
        model.tick()
        withAnimation(.snappy) { connecting = true }
        model.start()
        Task {
            var answered = true
            // The Mac answering for a Chumby that is down or busy is the address found: the line's own words say the rest.
            do { _ = try await api.raw("sys") } catch ChumbyError.deviceDown {} catch ChumbyError.busy {} catch { answered = false }
            guard model.address == to else { connecting = false; return }
            withAnimation(.snappy) { connecting = false; if answered { connection = false } }
            if !answered { model.fail("connect", "No answer from that address.") }
        }
    }
    // The X widget's accounts, saved the moment one is added or taken out: no Save row.
    func saveAccounts(_ list: [String]) {
        let before = model.sys.tw
        model.clearFail("twset"); model.clearFail("xorder")
        model.tick()
        model.sys.tw = list
        model.hold(8)
        Task {
            do { try await model.api?.postWhole("twset", body: ChumbyAPI.form([("v", list.joined(separator: ", "))])); model.accountsSent(list) }
            catch { model.sys.tw = before; model.fail("twset", "Couldn’t save. \(AlarmWriter.explain(error))") }
        }
    }
    // The order the widget shows each account's tweets in, saved the moment it's picked.
    static let orders: [(id: String, name: String, says: String)] = [
        ("latest", "Latest", ""),
        ("popular", "Most popular", "Most liked and reposted, the last few weeks first."),
        ("random", "Random", "Shuffled; nothing repeats until every tweet has shown."),
    ]
    var order: Binding<String> {
        Binding(get: { model.sys.xorder }, set: { v in
            let before = model.sys.xorder
            guard v != before else { return }
            model.tick()
            model.sys.xorder = v
            model.hold(8)
            Task {
                do { _ = try await model.api?.post("xorder", extra: "&v=\(v)") }
                catch { model.sys.xorder = before; model.fail("xorder", "Couldn’t save. \(AlarmWriter.explain(error))") }
            }
        })
    }
    func addAccount() {
        model.clearFail("twset")
        let typed = newAccount.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { newAccount = ""; return }
        // One the Chumby can't take was left out of the list without a word (12-24): said here, what he typed kept.
        guard let h = XName.clean(typed) else { model.fail("twset", "That isn’t an X name: up to 15 letters, numbers and underscores."); return }
        newAccount = ""
        guard !model.sys.tw.contains(where: { $0.caseInsensitiveCompare(h) == .orderedSame }) else { return }
        saveAccounts(model.sys.tw + [h])
    }

    // The X widget's accounts and order. Folded it follows Night and alerts; open flat it heads the right pane's second card,
    // under The Chumby, the credit last.
    @ViewBuilder func xWidget(_ scroll: ScrollViewProxy) -> some View {
        Section {
            ForEach(model.sys.tw, id: \.self) { h in
                HStack(spacing: 0) {
                    LeadingRemove(editing: editingX, label: "Stop showing @\(h)") {
                        saveAccounts(model.sys.tw.filter { $0 != h })
                        if model.sys.tw.count <= 1 { withAnimation(.snappy) { editingX = false } }
                    }
                    .padding(.trailing, editingX ? -7 : 0)
                    Text("@" + h).lineLimit(1)
                    Spacer(minLength: 8)
                }
                .frame(minHeight: 30)
                .padding(.vertical, 4)
                .animation(.snappy, value: editingX)
            }
            // The same icon column and accent as every add row; the prompt is the field itself.
            Label {
                TextField("", text: $newAccount, prompt: Text("Add an account").font(.body.weight(.semibold)).foregroundColor(ChumbyPalette.acc(dark)))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.done).onSubmit(addAccount)
                    .focused($accountFocused)
            } icon: { Image(systemName: "plus.circle.fill").font(.body.weight(.semibold)).foregroundStyle(ChumbyPalette.acc(dark)) }
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                // For the build's typing films: the row's own width, which changes if its pane is laid out wider.
                .background { if SwipeLog.on { InsideLog(name: "xaccount row", place: false) } }
                .id("xaccount").revealsWhenTyping("xaccount", on: accountFocused, in: scroll)
            if let f = model.failed("twset") { FailNote(text: f, dismiss: model.dismissal("twset")) }
            Picker("Tweet order", selection: order.ticking()) {
                ForEach(Self.orders, id: \.id) { Text($0.name).tag($0.id) }
                if model.sys.xorder == "oldest" { Text("Oldest first").tag("oldest") }
            }
            .pickerStyle(.menu)
            if let f = model.failed("xorder") { FailNote(text: f, dismiss: model.dismissal("xorder")) }
        } header: { EditHead(icon: "bubble.left.and.text.bubble.right.fill", text: "X widget", color: ChumbyPalette.sub(dark), small: true, editing: $editingX, shown: !model.sys.tw.isEmpty)
            // For the build's film: after the times, Edit, the first account taken out, Done.
            .task {
                guard ChumbyModel.pose == "tinkereditdemo" else { return }
                try? await Task.sleep(nanoseconds: 8_500_000_000); withAnimation(.snappy) { editingX = true }
                try? await Task.sleep(nanoseconds: 2_000_000_000); if let h = model.sys.tw.first { Haptic.fire(.tick); saveAccounts(model.sys.tw.filter { $0 != h }) }
                try? await Task.sleep(nanoseconds: 2_000_000_000); withAnimation(.snappy) { editingX = false }
            }
        }
        // Said only for an order that isn't the usual one; the usual one needs no footnote.
        footer: { if model.sys.xorder != "latest" { SectionFoot(Self.orders.first { $0.id == model.sys.xorder }?.says ?? "Oldest first.") } }
    }
    var body: some View {
        // Open flat, See all takes the right pane (PinsNav.pane), Tinker's cover and rows staying on the left.
        let pinsPane = wide && PinsNav.shared.pane
        let _ = SwipeLog.mark("tinker body")
        ScrollViewReader { scroll in
            TwoPane(rightTitled: pinsPane) {
                PageTitle("Enjoy tinkering?")
                ReachRow()
                PinnedSection(reading: $reading)
                NightSettings()
                if !wide { xWidget(scroll) }
                } right: {
                if pinsPane {
                    PinsList(edit: PinsNav.shared.edit, reading: $reading, pane: true)
                } else {
                Section {
                    Button { confirm = "restart" } label: {
                        SettingRow(icon: "arrow.clockwise", tile: ChumbyPalette.hex(0x2c5bae), title: "Restart widgets", detail: "The screen’s back in about 2 minutes")
                    }
                    .buttonStyle(.plain)
                    .asks("Restart the widgets?", isPresented: .init(get: { confirm == "restart" }, set: { if !$0 { confirm = nil } })) {
                        Button("Restart", role: .destructive) { model.restart(false) }
                    } message: { Text("The screen goes away for about two minutes.") }
                    if let f = model.failed("restart") { FailNote(text: f, dismiss: model.dismissal("restart")) }
                    Button { confirm = "reboot" } label: {
                        SettingRow(icon: "power", tile: ChumbyPalette.hex(0xd9483b), title: "Reboot the Chumby", detail: "Back in a few minutes")
                    }
                    .buttonStyle(.plain)
                    .asks("Reboot the Chumby?", isPresented: .init(get: { confirm == "reboot" }, set: { if !$0 { confirm = nil } })) {
                        Button("Reboot", role: .destructive) { model.restart(true) }
                    } message: { Text("It takes a few minutes to come back.") }
                    if let f = model.failed("reboot") { FailNote(text: f, dismiss: model.dismissal("reboot")) }
                    // The connection, folded away while it works: one line saying so, in the Chumby's own card (alone it was a
                    // one-row capsule). Open by itself when it doesn't. No address on the line: that's plumbing while it
                    // works; it's in the field inside (designer, 11-11).
                    DisclosureGroup(isExpanded: $connection) {
                        TextField("http://chumby.local", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .submitLabel(.done)
                            .onSubmit { connect() }
                            .focused($addressFocused)
                            .id("chaddress").revealsWhenTyping("chaddress", on: addressFocused, in: scroll)
                        Button(connecting ? "Connecting…" : "Connect") { connect() }.disabled(connecting || address.isEmpty || address == model.address)
                        if let f = model.failed("connect") { FailNote(text: f, dismiss: model.dismissal("connect")) }
                    } label: {
                        // A tile like Restart's and Reboot's above it, so its words start in their column; the reach words and colours are the app's one set (amber "Can't reach the Mac", red only when the Chumby itself is down).
                        HStack(spacing: 14) {
                            Image(systemName: model.unreachable ? "wifi.exclamationmark" : "wifi").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 32, height: 32).background(model.dead ? ChumbyPalette.remove(dark) : model.offline ? ChumbyPalette.away : ChumbyPalette.on, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            Text(connecting ? "Connecting…" : model.unreachable ? (model.dead ? "The Chumby isn’t answering" : model.reachWords) : "Connected").font(.body.weight(.semibold))
                        }
                        .padding(.vertical, 2)
                    }
                } header: { SectionHead(icon: "wrench.and.screwdriver.fill", text: "The Chumby") }
                if wide { xWidget(scroll) }
                Text("Black Chumby photo: Edward Yanquen, Wikimedia Commons, CC BY 2.0, cut out and retouched. Octopus and wordmark: Chumby’s own artwork, from this device.").font(.caption2).foregroundStyle(.secondary).listRowBackground(Color.clear)
                }
            }
            // For the build's shots (-pose pinsscrolled): Tinker scrolled to the last pin rows and See all, from its first
            // drawn frames (a simulator drag timed out or did nothing in three postures on ffa7d68).
            .task {
                guard ChumbyModel.pose == "pinsscrolled" else { return }
                await PoseClock.frames()
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                withAnimation(.snappy) { scroll.scrollTo("pinsall", anchor: .bottom) }
            }
            // For the build's films (-pose typing, 12-23): run from the page, never from the field's own row, which is below
            // the fold folded and upright, so its task never began and both films were empty (gate A round 6). The page is
            // taken to the field first; then the keyboard up in it, "sample" typed, the keyboard down and the field cleared.
            .task {
                guard ChumbyModel.pose == "typing" else { return }
                await PoseClock.frames()
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                withAnimation(.snappy) { scroll.scrollTo("xaccount", anchor: .center) }
                try? await Task.sleep(nanoseconds: 2_500_000_000); accountFocused = true
                try? await Task.sleep(nanoseconds: 3_500_000_000)
                for c in "sample" { newAccount.append(c); try? await Task.sleep(nanoseconds: 180_000_000) }
                // For the build's log: what became of the typed word, as typed and just before the keyboard is sent down.
                SwipeLog.mark("typing: typed, the field holds \"\(newAccount)\", focused \(accountFocused)")
                try? await Task.sleep(nanoseconds: 3_500_000_000)
                SwipeLog.mark("typing: keyboard sent down, the field held \"\(newAccount)\", focused \(accountFocused)")
                // (The field was cleared here by the film itself, which read as the app throwing the name away, 12-24.)
                accountFocused = false
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                SwipeLog.mark("typing: 2 s after, the field holds \"\(newAccount)\"")
            }
        }
        .seaList()
        .onAppear { address = model.address; if model.unreachable { connection = true } }
        // Pins asked for as Tinker appears and again each time the app comes to the front (PinStore.load is patient).
        .task(id: phase) { if phase == .active { await PinStore.shared.load() } }
        .modifier(PinsPagePush())
        // Turned or folded with See all open, it goes with him: the pane becomes the push, and back.
        .onChange(of: wide) { _, w in PinsNav.shared.carry(wide: w) }
        // Each pin's thumbnail (and the newest one's cover) decoded off the main thread as the list arrives, so See all's
        // rows have their pictures from the push's first frame.
        .onReceive(PinStore.shared.$pins.receive(on: DispatchQueue.main)) { PinArt.shared.prepare($0) }
        // For the film (-pose pinsedit): timed from Tinker's first drawn frames, not from its appearing (the launch can
        // still hold the screen then), so the push never lands on the launch's own work. -pose pinsoneedit: "Edit pins"
        // opened on his one pin, straight into Edit, for its shot.
        .task {
            guard ChumbyModel.pose == "pinsedit" || ChumbyModel.pose == "pinsoneedit" else { return }
            await PoseClock.frames()
            SwipeLog.mark("pins: tinker drawn")
            // Again and again, so the first open and the later ones are each in the log. Pushed, Tinker going under the
            // page ends this task and its appearing again starts the next round; the film runs on in a task of its own.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                let nav = PinsNav.shared
                guard !Task.isCancelled, !nav.pushed, !nav.pane else { return }
                nav.open(wide: wide, edit: PinStore.shared.pins.count == 1)
                guard ChumbyModel.pose == "pinsedit" else { return }
                await Task { @MainActor in await PinsFilm.run() }.value
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
        }
        // A pin's notification tapped: its article, once the list has it (asked for again if it doesn't yet). Only the
        // one value is watched: the page isn't redrawn for every change to the pins (the section under it is).
        .onReceive(PinStore.shared.$opening.receive(on: DispatchQueue.main)) { id in
            guard let id else { return }
            let store = PinStore.shared
            Task {
                if !store.pins.contains(where: { $0.id == id }) { await store.refresh() }
                if let p = store.pins.first(where: { $0.id == id }) { reading = p.reader }
                store.opening = nil
            }
        }
        #if canImport(SafariServices) && canImport(UIKit)
        .fullScreenCover(item: $reading) { ReaderSheet(url: $0.url).ignoresSafeArea() }
        #endif
        .onChange(of: model.unreachable) { _, gone in if gone { withAnimation(.snappy) { connection = true } } }
        .refreshable { await model.loadSys(); await model.loadState(); await PinStore.shared.refresh() }
    }
}

// A settings row that does one thing: a coloured tile with its glyph, what it does, and what to expect.
struct SettingRow: View {
    let icon: String, tile: Color, title: String, detail: String
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                .frame(width: 32, height: 32).background(tile, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

// The one "add" row: a plus disc on the icon column, the title in body semibold in the accent, 34 pt at least, the whole
// row the target. Add widgets, Add alarm, Add a time, Add a radio stream, Add a Pandora station and Add an account are all it.
struct AddRow<Trailing: View>: View {
    let title: String
    var note: String?
    var tiles = false
    @ViewBuilder var trailing: Trailing
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                AddLabel(title: title, note: note, tiles: tiles)
                Spacer(minLength: 8)
                trailing
            }
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}
extension AddRow where Trailing == EmptyView {
    init(_ title: String, note: String? = nil, tiles: Bool = false, action: @escaping () -> Void) { self.title = title; self.note = note; self.tiles = tiles; self.trailing = EmptyView(); self.action = action }
}
// The plus and the words of a row that adds. Under rows that begin with a tile (an alarm's, a calendar day's) the plus takes the tile's
// column and the words theirs (12-27: they stood a little to the left of every row above).
struct AddLabel: View {
    let title: String
    var note: String?
    var tiles = false
    @Environment(\.colorScheme) private var scheme
    var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.body.weight(.semibold)).foregroundStyle(ChumbyPalette.acc(scheme == .dark))
            if let note { Text(note).font(.subheadline).foregroundStyle(.secondary) }
        }
    }
    var plus: some View { Image(systemName: "plus.circle.fill").font(.body.weight(.semibold)).foregroundStyle(ChumbyPalette.acc(scheme == .dark)) }
    var body: some View {
        if tiles { HStack(spacing: 12) { plus.frame(width: 44); words } } else { Label { words } icon: { plus } }
    }
}
// Taking a row out, in the row: a control he can see, never a swipe that slides the row off its card. Drawn at full
// strength, a white mark on a coloured disc (red to remove, the accent to put a note away): grey on grey read as disabled
// (Richard, 11-07: "greyed out xs when they r seemingly actionable r confusing"; designer, 11-11). 44 pt to hit.
struct RowRemove: View {
    let label: String
    var icon = "minus.circle.fill"
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Button(action: action) {
            // A drawn disc, so its edge is exactly the frame's (a symbol's side bearing left it 2 pt short of the margin).
            Circle().fill(icon.hasPrefix("minus") ? ChumbyPalette.remove(scheme == .dark) : ChumbyPalette.acc(scheme == .dark))
                .frame(width: 21, height: 21)
                .overlay {
                    if icon.hasPrefix("minus") { Capsule().fill(.white).frame(width: 10, height: 2.5) }
                    else { Image(systemName: "xmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white) }
                }
                // The target: 44 pt square, 16 pt in toward the control beside it (rows with a capsule space them 16 pt, so it
                // never reaches onto one), 7 pt out into the card's own margin.
                .padding(.leading, 16).padding(.trailing, 7).frame(height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        // Laid out as the 21 pt disc alone, 36 pt tall: its right edge on the row's content margin, where switches and
        // steppers end, and no row taller than before.
        .padding(.leading, -16).padding(.trailing, -7).padding(.vertical, -4)
        .accessibilityLabel(label)
    }
}

// Every list in the app deletes the same way, the iOS way (Richard, 2026-11-18: "the right side minus sign for delete
// ... makes no sense"; this supersedes the 11-09/11-10 ⊖ at the row's end for Night times and X accounts): Edit in the
// section's header, and while editing a red disc at each row's start, one tap and the row is gone. Out of editing, no
// mark at all, and never a swipe (11-05). Always in the row, opening from no width, so it slides and fades in step with
// the row's words; a 44 pt target laid out as the 21 pt disc.
struct LeadingRemove: View {
    let editing: Bool
    let label: String
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Button { Haptic.fire(.tick); action() } label: {
            Circle().fill(ChumbyPalette.remove(scheme == .dark)).frame(width: 21, height: 21)
                .overlay { Capsule().fill(.white).frame(width: 10, height: 2.5) }
                .frame(width: 44, height: 44, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .frame(width: editing ? 44 : 0, alignment: .trailing).clipped()
        .opacity(editing ? 1 : 0)
        .padding(.vertical, -11.5)
        .allowsHitTesting(editing).accessibilityHidden(!editing)
        .accessibilityLabel(label)
    }
}
// A section's heading with Edit / Done at its end, the system's words, Done in bold.
struct EditHead: View {
    let icon: String, text: String
    var color: Color?
    var small = false
    @Binding var editing: Bool
    var shown = true
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            SectionHead(icon: icon, text: text, color: color, small: small)
            Spacer()
            if shown || editing {
                Button(editing ? "Done" : "Edit") { withAnimation(.snappy) { editing.toggle() } }
                    .font(.body.weight(editing ? .semibold : .regular)).foregroundStyle(.tint).textCase(nil)
            }
        }
        // For the build's shot: Tinker's lists in Edit.
        .task { if ChumbyModel.pose == "tinkeredit" { try? await Task.sleep(nanoseconds: 2_500_000_000); withAnimation(.snappy) { editing = true } } }
    }
}

// The Chumby's live screen, asked for about once a second while the page showing it is up: Home's device, and Channels'
// screen open flat. One cadence for both, and only one page at a time (they're on different tabs), so the picture is never
// asked for twice over (screenshots were blamed for AirPlay stutter, 2026-10-22).
struct ScreenPolling: ViewModifier {
    @EnvironmentObject var model: ChumbyModel
    let tab: Int
    func body(content: Content) -> some View {
        content.task(id: model.tab) {
            guard model.tab == tab else { return }
            while !Task.isCancelled {
                let ok = model.running && !model.unreachable ? await model.refreshShot() : true
                try? await Task.sleep(nanoseconds: model.direct ? 10_000_000_000 : ok ? 1_000_000_000 : 3_000_000_000)
            }
        }
    }
}
extension View {
    func pollsScreen(on tab: Int) -> some View { modifier(ScreenPolling(tab: tab)) }
}
// What the Chumby is showing, at the head of Channels' "On screen" card open flat (the pane was two rows over bare sea):
// the picture Home shows, bare at 4:3, the screen that "Jump to a widget" and Shuffle act on. A tap touches the Chumby
// there, as on Home. Before the first picture, the octopus on the Chumby's blue, never a blank box.
struct ScreenRow: View {
    @EnvironmentObject var model: ChumbyModel
    var body: some View {
        GeometryReader { geo in
            ZStack {
                // (The still of the waking screen, for the build, holds it there.)
                if let i = model.shot, ChumbyModel.pose != "waking" { Image(platform: i).resizable().interpolation(.medium) }
                else {
                    ChumbyPalette.hex(0x2c5bae)
                    OctopusMark(color: .white.opacity(0.9), eyes: ChumbyPalette.hex(0x2c5bae)).frame(width: geo.size.width * 0.28)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(model.unreachable ? 0.5 : 1)
            .contentShape(Rectangle())
            .onTapGesture { p in
                guard !model.unreachable, model.shot != nil else { return }
                model.cmd("tap", "\(Int(p.x / geo.size.width * 319)),\(Int(p.y / geo.size.height * 239))", id: "screen")
                Task { try? await Task.sleep(nanoseconds: 350_000_000); _ = await model.refreshShot() }
            }
        }
        .aspectRatio(4.0 / 3.0, contentMode: .fit)
        .padding(.vertical, 6)
        .pollsScreen(on: 1)
        .accessibilityLabel("The Chumby’s screen, live. Tap to touch it.")
    }
}

// Night, in one place: what night looks like (the style Home's day/night button and the widget use), and the times the
// Chumby switches by itself every day. These were "Daily schedule" on Alarms, among the alarms but not alarms, with a footer
// saying they run with the phone away; he found the Alarms tab confusing (2026-11-05), so they live here now.
struct NightSettings: View {
    @EnvironmentObject var model: ChumbyModel
    @State private var editingTimes = false
    @Environment(\.colorScheme) private var scheme
    @AppStorage("nightKind") private var kind = "on"
    // Each time says what happens then, in words. Night here is always the chosen style, so a time set to Night never
    // disagrees with the button.
    var actions: [(String, String)] {
        [("night:night", "Night starts"), ("night:off", "Day starts"), ("screen:bright", "Screen bright"), ("screen:dim", "Screen dims"), ("screen:off", "Screen off")]
            + model.state.channelNames.map { ("channel:" + $0, "Channel: " + $0) }
    }
    func tag(_ e: ScheduleItem) -> String { e.cmd == "night" ? (e.val == "off" ? "night:off" : "night:night") : e.cmd + ":" + e.val }
    func words(_ e: ScheduleItem) -> String { actions.first { $0.0 == tag(e) }?.1 ?? (e.cmd + " " + e.val) }
    // The same, short enough to sit beside the time: "Night", "Day", "Bright", "Dim", "Screen off", or the channel's name.
    func short(_ e: ScheduleItem) -> String {
        switch tag(e) {
        case "night:night": return "Night"
        case "night:off": return "Day"
        case "screen:bright": return "Bright"
        case "screen:dim": return "Dim"
        case "screen:off": return "Screen off"
        default: return e.cmd == "channel" ? e.val : words(e)
        }
    }
    // A new style is used everywhere at once: the Chumby's own nightly times, and the Chumby itself if it's night now.
    func choose(_ style: String) {
        kind = style
        var changed = false
        for i in model.state.schedule.indices where model.state.schedule[i].cmd == "night" && model.state.schedule[i].val != "off" && model.state.schedule[i].val != style {
            model.state.schedule[i].val = style; changed = true
        }
        if changed { Task { await model.saveSchedule() } }
        if model.sys.night == 1 { model.setNight(style) }
    }
    func remove(_ id: Int) {
        model.tick()
        withAnimation(.snappy) { model.state.schedule.removeAll { $0.id == id }; model.state.reindex() }
        Task { await model.saveSchedule() }
    }
    var body: some View {
        Section {
            // What night looks like, shown rather than named: the Chumby's screen as each style leaves it.
            HStack(spacing: 12) {
                ForEach(nightStyles, id: \.0) { st in
                    NightStyleTile(style: st.0, name: st.1, chosen: model.nightStyle == st.0) { model.tick(); choose(st.0) }
                }
            }
            .listRowInsets(EdgeInsets(top: 14, leading: 20, bottom: 14, trailing: 20))
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            ForEach($model.state.schedule) { $e in
                HStack(spacing: 12) {
                    // Taking a time out (Richard, 2026-11-09: "i should be able to delete an entry for the night time
                    // thing"): Edit's disc at the row's start, as every list in the app (11-18).
                    HStack(spacing: 0) {
                    LeadingRemove(editing: editingTimes, label: "Remove the \(words(e).lowercased()) time") {
                        remove(e.id)
                        if model.state.schedule.count <= 1 { withAnimation(.snappy) { editingTimes = false } }
                    }
                    .padding(.trailing, editingTimes ? -7 : 0)
                    Image(systemName: e.cmd == "night" ? (e.val == "off" ? "sun.max.fill" : "moon.fill") : e.cmd == "screen" ? "sun.min" : "tv")
                        .font(.body.weight(.semibold)).frame(width: 24)
                        .foregroundStyle(e.cmd == "night" && e.val == "off" ? ChumbyPalette.hex(0xe59a2e) : ChumbyPalette.hex(0xa4b7d6))
                    }
                    // The time as a control he can see: the accent's words on the accent's own capsule, as "Turn on" and the
                    // Add rows, with the system's time picker under it to take the tap (Richard, 2026-11-09: "i should be
                    // able to delete an entry for the night time thing or edit it"; the compact picker's grey chip in ink
                    // read as a label saying when, build 241).
                    Text(NightSettings.date(e.time).formatted(date: .omitted, time: .shortened))
                        .font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(ChumbyPalette.acc(scheme == .dark))
                        .padding(.horizontal, 12).frame(height: 34)
                        .background(ChumbyPalette.acc(scheme == .dark).opacity(0.14), in: Capsule())
                        .overlay {
                            DatePicker("Time", selection: Binding(get: { NightSettings.date(e.time) }, set: { e.time = NightSettings.hhmm($0); model.saveScheduleSoon() }), displayedComponents: .hourAndMinute)
                                .labelsHidden().opacity(0.015)
                        }
                        .accessibilityElement(children: .contain)
                    Spacer(minLength: 8)
                    // What happens at that time. Taking the time out is Edit's disc alone (11-18; not "Remove this time" in
                    // the menu too, 11-10).
                    Menu {
                        // As Sounds' capsules: the anchor's words (and the row's glyph) change once the menu has gone. The
                        // row is found again by what it held, since a time's place can move in the meantime.
                        Picker("What happens", selection: Binding(get: { tag(e) }, set: { v in
                            guard v != tag(e) else { return }
                            Haptic.fire(.tick)
                            let was = e
                            MenuClose.then {
                                guard let i = model.state.schedule.firstIndex(of: was) else { return }
                                let parts = v.split(separator: ":", maxSplits: 1).map(String.init)
                                model.state.schedule[i].cmd = parts[0]
                                model.state.schedule[i].val = parts.count > 1 ? (parts[1] == "night" ? model.nightStyle : parts[1]) : ""
                                Task { await model.saveSchedule() }
                            }
                        })) {
                            ForEach(actions, id: \.0) { Text($0.1).tag($0.0) }
                        }
                    } label: {
                        // In a word or two: beside the time, folded, "Night starts" was cut to "Night st…" (build 241). The
                        // menu itself says it in full.
                        HStack(spacing: 5) {
                            Text(short(e)).lineLimit(1).contentTransition(.opacity)
                            Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                        }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.white.opacity(0.12), in: Capsule())
                        .layoutPriority(1)
                    }
                    .accessibilityLabel("At \(e.time): \(words(e))")
                }
                .padding(.vertical, 4)
                .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            }
            AddRow("Add a time") {
                var e = ScheduleItem(); e.val = model.nightStyle
                model.state.schedule.append(e); model.state.reindex(); Task { await model.saveSchedule() }
            }
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            if let f = model.failed("schedule") { FailNote(text: f, dismiss: model.dismissal("schedule")) }
        // Named for all it holds: the night style, and the times the Chumby switches night, day, screen and channel by
        // itself. Headed "Night", a 7:00 AM "Day starts" or a channel switch read as being in the wrong section.
        } header: { EditHead(icon: "moon.fill", text: "Day and night", color: ChumbyPalette.sub(scheme == .dark), editing: $editingTimes, shown: !model.state.schedule.isEmpty)
            // For the build's film: Edit, the first time taken out, Done.
            .task {
                guard ChumbyModel.pose == "tinkereditdemo" else { return }
                try? await Task.sleep(nanoseconds: 2_500_000_000); withAnimation(.snappy) { editingTimes = true }
                try? await Task.sleep(nanoseconds: 2_000_000_000); if let e = model.state.schedule.first { Haptic.fire(.tick); remove(e.id) }
                try? await Task.sleep(nanoseconds: 2_000_000_000); withAnimation(.snappy) { editingTimes = false }
            }
        }
    }
    static func date(_ s: String) -> Date {
        let p = s.split(separator: ":").compactMap { Int($0) }
        return Calendar.current.date(bySettingHour: p.first ?? 22, minute: p.count > 1 ? p[1] : 0, second: 0, of: Date()) ?? Date()
    }
    static func hhmm(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}

// A night style as the Chumby's screen looks in it: the night clock, the clock dimmed, or the screen dark. The one chosen
// carries the accent ring and its name in the accent.
struct NightStyleTile: View {
    @Environment(\.colorScheme) private var scheme
    let style: String, name: String, chosen: Bool
    let action: () -> Void
    var body: some View {
        let acc = ChumbyPalette.acc(scheme == .dark)
        let screen = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Button(action: action) {
            VStack(spacing: 7) {
                screen.fill(Color(red: 0.04, green: 0.04, blue: 0.06))
                    .aspectRatio(4.0 / 3.0, contentMode: .fit)
                    .overlay {
                        if style != "dark" {
                            Text("10:41").font(.custom("Trebuchet MS", size: 20).weight(.bold)).monospacedDigit()
                                .foregroundStyle(.white.opacity(style == "dim" ? 0.32 : 0.95))
                        }
                    }
                    .overlay(screen.strokeBorder(chosen ? acc : .white.opacity(0.18), lineWidth: chosen ? 2.5 : 1))
                    .frame(maxWidth: 190)
                Text(name).font(.custom("Trebuchet MS", size: 14).weight(.bold))
                    .foregroundStyle(chosen ? acc : ChumbyPalette.sub(scheme == .dark))
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Night looks like: \(name)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .animation(.easeInOut(duration: 0.2), value: chosen)
    }
}

extension View {
    @ViewBuilder func dragToReorder(_ on: Bool) -> some View {
        #if os(iOS)
        self.environment(\.editMode, .constant(on ? .active : .inactive))
        #else
        self
        #endif
    }
}

// Home's big skip, in the Chumby's own look: a fat gel button in the logo's blue, white Trebuchet, and the octopus on
// it. One tap lets the next alarm pass; once skipped the gel turns night navy and the octopus sleeps, with Undo, until the
// time passes.
struct SkipCard: View {
    @EnvironmentObject var model: ChumbyModel
    static let day: [UInt32] = [0x5584d6, 0x2b5cad], night: [UInt32] = [0x34508f, 0x1f2f5c]
    private func label(_ name: String) -> String {
        let n = name.hasPrefix("Calendar: ") ? String(name.dropFirst(10)) : name
        return n.isEmpty ? "Alarm" : n
    }
    private func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
    private func day(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? "Today" : Calendar.current.isDateInTomorrow(d) ? "Tomorrow" : d.formatted(.dateTime.weekday(.wide))
    }
    // A skip whose time has gone is over, even before the Chumby's next answer says so (a kept copy on opening, say).
    // 12-25: and one on a later ring gives way to whatever rings before it (a nap set after the skip, an earlier one-off):
    // the card is for what rings next, and showed only "Skipped 11:00" with the nap in 20 minutes nowhere on Home.
    private var skipped: SkippedAlarm? { laterSkip == nil ? standingSkip : nil }
    private var standingSkip: SkippedAlarm? { model.state.skipped.flatMap { $0.date > Date() ? $0 : nil } }
    // The skip standing on a ring after the next one. The Chumby keeps one skip, so the next ring has no Skip key then
    // (it would quietly take the other skip away); a nap keeps its Cancel.
    private var laterSkip: SkippedAlarm? {
        guard let k = standingSkip, let n = model.nextRing(), n.at < k.date.addingTimeInterval(-30) else { return nil }
        return k
    }
    // What the card shows, moved in one explicit transaction so the colour, the heading and the strike change together
    // (left to the model's change, the slab and strike cut in a single frame).
    @State private var shown: Bool?
    // Skipped, and not a ring moved for once (which stands on a skip of its own): followed as one value, so a moved ring
    // put back goes straight to the usual one. Followed as the skip alone, the card was "Skipped" for a moment between.
    private var resting: Bool { skipped != nil && moved == nil }
    // Between a tap and the Chumby's answer: the card shows what was asked for at once (the model does), and a small
    // mark beside the heading says the Chumby is still being told; the controls themselves never turn into a spinner.
    // Undo is there the moment it's skipped, so he never waits to take it back. Taps are sent in the order he made
    // them: an Undo tapped while the skip is still on its way goes after it, so the Chumby is never left skipped by an
    // undo that got there first. The model puts the state back if the Chumby refuses, so a skip it wouldn't take comes
    // back visibly, with the reason under the card.
    @State private var inflight = 0
    @State private var queue: Task<Void, Never>?
    @State private var lastAsked: Bool?
    private var pending: Bool { inflight > 0 }
    // The skip that a "just this once" stands behind: undone, both go (the usual time rings again, the one-off is removed).
    // On the card it's that alarm moved for one ring, never a skip: the day gel, the new time, the usual one in words,
    // and "Back to 6:45 AM" (Richard, 2026-11-08: "i dont like that it shows as a skip").
    private var movedOne: JustOnceNow? { model.state.justOnce().flatMap { $0.pinned ? $0 : nil } }
    private var moved: Date? { movedOne?.at }
    private var usual: Date? { movedOne?.usual }
    // The nap set, when it's what rings next: it's called off, never skipped, the same way the nap row and its editor
    // call it off (Richard, 2026-11-10: a nap's card says "Cancel nap").
    private var napNext: Bool { moved == nil && skipped == nil && model.nextRing()?.alarm.name == "Nap" }
    private func send(_ skip: Bool) {
        // The same ask twice in a row (two taps on Undo) is one ask.
        if pending && lastAsked == skip { return }
        lastAsked = skip
        inflight += 1
        let before = queue
        queue = Task {
            await before?.value
            if skip && napNext { await model.cancelNap() }
            else if skip { await model.skipNext() }
            else if moved != nil { if let why = await model.undoJustOnce() { model.fail("skip", why) } }
            else { await model.unskip() }
            inflight -= 1
        }
    }
    // The time and its line stay put; only the heading changes (the old one out before the new one in), and the
    // strike draws across the time, left to right. The time never wraps: in a narrow pane (open, beside Undo) it
    // shrinks a little, and the day line gives way before it (2026-11-07: "6:45 A / M" open in landscape).
    private func lines(_ at: Date, _ name: String, struck: Bool, editable: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 7) {
                ZStack(alignment: .leading) {
                    if struck { Text("Skipped").transition(.asymmetric(insertion: .opacity.animation(.easeIn(duration: 0.12).delay(0.12)), removal: .opacity.animation(.easeOut(duration: 0.12)))) }
                    else { Text(heading(struck: false)).transition(.asymmetric(insertion: .opacity.animation(.easeIn(duration: 0.12).delay(0.12)), removal: .opacity.animation(.easeOut(duration: 0.12)))) }
                }
                .font(.custom("Trebuchet MS", size: 15).weight(.bold)).lineLimit(1).minimumScaleFactor(0.8)
                if pending { ProgressView().controlSize(.mini).tint(.white.opacity(0.85)).transition(.opacity) }
            }
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(time(at)).font(.custom("Trebuchet MS", size: 30).weight(.bold))
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .overlay { StrikeLine(progress: struck ? 1 : 0) }
                // The mark that the time can be set, there only while it can (and taking no room when it can't: kept
                // invisible, it cut a nap's time to "4:06…" folded).
                if editable {
                    Image(systemName: "pencil").font(.system(size: 15, weight: .bold)).opacity(0.85)
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
            }
            // Moved for one ring, the usual time is on the button ("Back to 6:45 AM"), so it isn't said twice.
            // The nap's heading already says "Nap": its line is the day alone.
            Text(napNext && !struck ? day(at) : "\(day(at)) · \(wake.eventLine(name: name, at: at) ?? label(name))").font(.custom("Trebuchet MS", size: 14)).lineLimit(1).minimumScaleFactor(0.85)
        }
        .foregroundStyle(.white)
    }
    // "Back to 6:45 AM", the way back from a ring moved just this once: the skip taken back, then the one-off removed.
    private func backCapsule(_ at: Date) -> some View {
        Button { send(false) } label: {
            Text("Back to \(usual.map(time) ?? "usual")").font(.custom("Trebuchet MS", size: 16).weight(.bold)).foregroundStyle(ChumbyPalette.hex(0x1f2f5c))
                .lineLimit(1).fixedSize()
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(.white, in: Capsule())
        }
        .buttonStyle(GelPress())
        .accessibilityLabel("Back to the usual \(usual.map(time) ?? "") alarm")
    }
    // The one ring's own time (Richard, 2026-11-14: "later or another sound is stupid and redundant -- i should be able to
    // tap and set the time pressely however maybe have + 5 or +10 shortcuts"). The link that stood under the card is gone:
    // the time on the card is the door. Tapped, it opens that ring's sheet (a time wheel, +5 and +10, its sound), which
    // keeps the "just this once" it always made. So the slab itself no longer skips; Skip is its own key at its end, a
    // white capsule as Undo and "Back to" are.
    struct Change: Identifiable { let original: Alarm; let due: Date; var later = 0; var adjusting = false; var id: String { original.key + (adjusting ? "+" : "") } }
    @State private var change: Change?
    @State private var posed = false
    @State private var backing = false
    @ObservedObject private var wake = CalendarWake.shared
    // What a tap on the time would change, when there is something it can: the next ring, or the ring already moved
    // just this once (changed again from its usual time). Nil while it's skipped, ringing, about to ring, or a nap.
    private var changeable: Change? {
        if let j = movedOne, let o = j.original, let u = j.usual, u.timeIntervalSinceNow >= 180, !model.unreachable {
            return Change(original: o, due: u, later: Int((j.at.timeIntervalSince(u) / 60).rounded()), adjusting: true)
        }
        if case .ok(let a, let due, _) = model.justOnceOffer() { return Change(original: a, due: due) }
        return nil
    }
    // The next alarm's calendar day, when that day rings at a time set for it alone: said on the card, with the way back.
    private var ownDay: PlannedWake? {
        guard moved == nil, skipped == nil, let n = model.nextRing(), n.alarm.isCalendar else { return nil }
        return wake.plan.first { $0.exact && CalendarWake.alarmName($0) == n.alarm.name && abs($0.wake.timeIntervalSince(n.at)) < 60 }
    }
    // What a tap on the card's words opens in Alarms when the time itself can't be set here: the nap, a skipped ring.
    private func opener(_ name: String) -> String? {
        if napNext { return "Nap" }
        guard let a = model.state.alarms.first(where: { $0.name == name }), a.name != "Catch-up", !a.isPlaceholder else { return nil }
        return a.key
    }
    private func heading(struck: Bool) -> String {
        if struck { return "Skipped" }
        if moved != nil { return "Just this once" }
        if napNext { return "Nap" }
        return ownDay != nil ? "Set for this day" : "Next alarm"
    }
    // A white capsule on the slab: Skip, Undo, Cancel.
    private func key(_ title: String, _ icon: String? = nil, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 14, weight: .heavy)) }
                Text(title).font(.custom("Trebuchet MS", size: 18).weight(.bold))
            }
            .foregroundStyle(ChumbyPalette.hex(0x1f2f5c)).lineLimit(1).fixedSize()
            .padding(.horizontal, 18).padding(.vertical, 11)
            .background(.white, in: Capsule())
        }
        .buttonStyle(GelPress())
        .disabled(model.offline).opacity(model.offline ? 0.45 : 1)
        .accessibilityLabel(label)
    }
    var body: some View {
        // Kept on a route failure, showing the kept next alarm with nothing to press; gone only when the Chumby is.
        if model.stateKnown && model.state.skipKnown && !model.dead,
           let next = movedOne.flatMap({ j in j.original.map { (j.at, $0.name) } }) ?? skipped.map({ ($0.date, $0.name) }) ?? model.nextRing().map({ ($0.at, $0.alarm.name) }) {
            // Moved for one ring, the card stays awake: it isn't a skip.
            let asleep = (shown ?? resting) && moved == nil
            let editable = asleep ? nil : changeable
            VStack(alignment: .leading, spacing: 8) {
                // One slab that only changes colour, night laid over day, so it never thins to the sea between states;
                // only what's written on it crossfades.
                ZStack {
                    ChumbyGel(colors: Self.day, rim: 0x1f4589)
                    ChumbyGel(colors: Self.night, rim: 0x172447).opacity(asleep ? 1 : 0)
                    // A ring moved for once, or a day with its own time, has its way back as a row of its own under the
                    // words: beside them it squeezed the heading, time and day to "Just this on… / 6:55… / Today · Wo…"
                    // folded and open (build 218).
                    VStack(alignment: .center, spacing: moved != nil || ownDay != nil ? 10 : 0) {
                        HStack(spacing: 14) {
                            // The octopus and the words are one target: the time, tapped, is set.
                            // Anything else that shows an alarm (the nap, a skipped ring) opens it in Alarms instead.
                            let opens = editable == nil ? opener(next.1) : nil
                            Button {
                                if let c = editable { change = c }
                                else if let k = opens { model.openAlarm = k; model.tab = 2 }
                            } label: {
                                HStack(spacing: 14) {
                                    SleepyOctopus(asleep: asleep, tint: .white)
                                    lines(next.0, next.1, struck: asleep, editable: editable != nil)
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(GelPress(enabled: editable != nil || opens != nil))
                            .allowsHitTesting(editable != nil || opens != nil)
                            .accessibilityLabel("\(heading(struck: asleep)), \(time(next.0)), \(day(next.0))\(napNext ? "" : ", \(label(next.1))")")
                            .accessibilityHint(editable != nil ? "Sets this ring’s time or sound" : opens != nil ? "Opens this alarm" : "")
                            // The slab's one key: Skip while there's a ring to let pass, Undo once it's skipped.
                            ZStack(alignment: .trailing) {
                                if asleep {
                                    key("Undo", label: "Undo the skip, so the \(time(next.0)) alarm rings") { send(false) }
                                        .transition(.opacity.combined(with: .scale(scale: 0.8)))
                                } else if moved == nil, napNext || laterSkip == nil {
                                    key(napNext ? "Cancel" : "Skip", napNext ? "xmark" : "forward.end.fill",
                                        label: napNext ? "Cancel the nap" : "Skip the \(time(next.0)) alarm, \(day(next.0))") { if !pending { send(true) } }
                                        .transition(.opacity.combined(with: .scale(scale: 0.8)))
                                }
                            }
                        }
                        // (gone before the card has closed over it: it was cut across as the card shrank; film, 12-25)
                        Group {
                            if moved != nil { backCapsule(next.0) }
                            else if let d = ownDay { backToUsual(d) }
                        }
                        .transition(.asymmetric(insertion: .opacity.animation(.easeIn(duration: 0.18).delay(0.12)), removal: .opacity.animation(.easeOut(duration: 0.08))))
                    }
                    .padding(.horizontal, 18).padding(.vertical, 16)
                }
                .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                if let f = model.failed("skip") { FailNote(text: f, dismiss: model.dismissal("skip")) }
                // A "just this once" that no longer stands behind its skip, with its fix, under the slab it belongs to.
                JustOnceMenu().padding(.leading, 18).transition(.opacity)
            }
            .animation(.easeOut(duration: 0.12), value: pending)
            .onChange(of: resting) { _, now in withAnimation(.easeInOut(duration: 0.35)) { shown = now } }
            .onAppear { shown = resting }
            // For the shot: the ring's sheet open from Home, once the Chumby's list is in (on appearing there's nothing
            // to change yet). "justoncemoved": the same, opened on a ring already moved.
            .task(id: (changeable?.id ?? "") + (model.stateConfirmed ? "!" : "")) {
                guard ChumbyModel.pose.hasPrefix("justonce"), model.tab == 0, !posed, let c = changeable, model.stateConfirmed else { return }
                try? await Task.sleep(nanoseconds: 800_000_000)
                guard !Task.isCancelled, !posed else { return }
                posed = true; change = c
            }
            .fillCover(item: $change) { c in JustOnceSheet(original: c.original, due: c.due, later: c.later, adjusting: c.adjusting).environmentObject(model) }
            // For the build's film: skip the next alarm, then undo it.
            .task {
                guard ChumbyModel.pose == "skipdemo", !Self.demoed else { return }
                Self.demoed = true
                try? await Task.sleep(nanoseconds: 3_000_000_000); send(true)
                try? await Task.sleep(nanoseconds: 4_000_000_000); send(false)
            }
            // For the build's films (12-25). "skiplate": Skip, then Undo, on a Chumby whose panel takes 12 s to pin (the
            // mock's livepin scenes): the card must hold each without flipping back. "skipnapdemo": Skip, a 20-minute nap
            // set while the skip sits on the later ring (the card shows the nap, with Cancel), the nap called off, Undo.
            .task {
                guard ["skiplate", "skipnapdemo", "backusualdemo"].contains(ChumbyModel.pose), !Self.demoed else { return }
                Self.demoed = true
                // "backusualdemo": the next ring moved ten minutes later for once, then "Back to" pressed: the card goes
                // from the moved ring to the usual one with no "Both will ring" between.
                if ChumbyModel.pose == "backusualdemo" {
                    for _ in 0..<50 where !model.stateConfirmed { try? await Task.sleep(nanoseconds: 100_000_000) }
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    if case .ok(let a, let due, _) = model.justOnceOffer() { _ = await model.justOnce(a, due: due, at: due.addingTimeInterval(600), settings: a) }
                    try? await Task.sleep(nanoseconds: 5_000_000_000); send(false)
                    return
                }
                try? await Task.sleep(nanoseconds: 3_000_000_000); send(true)
                if ChumbyModel.pose == "skiplate" {
                    try? await Task.sleep(nanoseconds: 30_000_000_000); send(false)
                } else {
                    try? await Task.sleep(nanoseconds: 4_000_000_000); await model.nap(20)
                    try? await Task.sleep(nanoseconds: 6_000_000_000); await model.cancelNap()
                    try? await Task.sleep(nanoseconds: 4_000_000_000); send(false)
                }
            }
            // It shares its slot with the ringing card, which hides it by opacity alone (HomeView.controls).
            .transition(.opacity)
        }
    }
    // A calendar day ringing at its own time goes back to the calendar's rule for it: that day's time is let go and the
    // calendar's update puts the usual one on the Chumby (its label and sound for the day, if any, stay).
    private func backToUsual(_ d: PlannedWake) -> some View {
        Button {
            guard !backing else { return }
            backing = true
            Task {
                var e = wake.rules.dayEdits[d.key] ?? DayEdit()
                e.wakeAt = nil
                wake.rules.dayEdits[d.key] = e.isEmpty ? nil : e
                wake.note = nil
                _ = await wake.sync()
                if let why = wake.note { model.fail("skip", why) }
                backing = false
            }
        } label: {
            HStack(spacing: 8) {
                if backing { ProgressView().controlSize(.small).tint(ChumbyPalette.hex(0x1f2f5c)) }
                Text("Back to the calendar’s time").font(.custom("Trebuchet MS", size: 16).weight(.bold)).foregroundStyle(ChumbyPalette.hex(0x1f2f5c))
            }
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.white, in: Capsule())
        }
        .buttonStyle(GelPress())
        .disabled(backing || model.offline).opacity(model.offline ? 0.45 : 1)
    }
    @MainActor static var demoed = false
}

// A line drawn across a skipped time, left to right, and taken back right to left on undo.
struct StrikeLine: View, Animatable {
    var progress: CGFloat
    var animatableData: CGFloat { get { progress } set { progress = newValue } }
    var body: some View {
        GeometryReader { g in
            Path { p in p.move(to: CGPoint(x: 0, y: g.size.height / 2)); p.addLine(to: CGPoint(x: g.size.width, y: g.size.height / 2)) }
                .trim(from: 0, to: progress)
                .stroke(.white.opacity(0.8), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }
        .allowsHitTesting(false)
    }
}

// Pressed, it squashes a little and springs back, like pressing the Chumby's soft body.
struct GelPress: ButtonStyle {
    var enabled = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && enabled ? 0.95 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.55), value: configuration.isPressed)
    }
}
// The octopus, in white on the button: eyes open while there's an alarm to skip; asleep, eyes shut to two little arcs
// and a slow "z" rising over its head.
struct SleepyOctopus: View {
    let asleep: Bool
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var still
    // Closed eyes, in the drawing's own coordinates: a smile-shaped lid across each eye.
    static let lids: Path = {
        var p = Path()
        p.move(to: CGPoint(x: -20, y: -28)); p.addQuadCurve(to: CGPoint(x: 0, y: -28), control: CGPoint(x: -10, y: -19))
        p.move(to: CGPoint(x: 17, y: -30)); p.addQuadCurve(to: CGPoint(x: 35, y: -30), control: CGPoint(x: 26, y: -22))
        return p
    }()
    var body: some View {
        ZStack(alignment: .top) {
            ZStack {
                ArtShape(art: ChumbyArt.octBody, box: ChumbyArt.octBox).fill(tint, style: FillStyle(eoFill: true))
                ArtShape(art: ChumbyArt.octEyes, box: ChumbyArt.octBox).fill(ChumbyPalette.hex(0x2b5cad), style: FillStyle(eoFill: true))
                    .opacity(asleep ? 0 : 1)
                ArtShape(art: Self.lids, box: ChumbyArt.octBox).stroke(ChumbyPalette.hex(0x1f2f5c), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .opacity(asleep ? 1 : 0)
            }
            .frame(width: 56, height: 44)
            .padding(.top, 8)
            if asleep {
                TimelineView(.animation(minimumInterval: 1.0 / 20, paused: still)) { ctx in
                    let k = still ? 0.5 : (ctx.date.timeIntervalSinceReferenceDate / 2.4).truncatingRemainder(dividingBy: 1)
                    // Fully white at its peak, with a navy edge, so it reads over the gloss rather than as a grey smudge.
                    Text("z").font(.custom("Trebuchet MS", size: 15).weight(.bold)).foregroundStyle(tint)
                        .shadow(color: ChumbyPalette.hex(0x1f2f5c), radius: 1)
                        // 3 pt clear of the head even at its lowest.
                        .offset(x: 4 + 3 * k, y: -5 - 8 * k)
                        .opacity(0.85 * min(1, 1.6 * sin(.pi * k)))
                }
                .transition(.opacity)
            }
        }
        .frame(width: 60, height: 52)
        .accessibilityHidden(true)
    }
}

// The octopus's lines as a deck: shuffled, dealt one per tap, and kept in the app's settings so a new launch carries on
// where the last left off. A fresh shuffle never starts with the line just said; a different number of lines (a build
// that added some) shuffles anew.
enum OctoDeck {
    static func next(count: Int, defaults: UserDefaults = .standard) -> Int {
        guard count > 1 else { return 0 }
        var deck = defaults.array(forKey: "octoDeck") as? [Int] ?? []
        var pos = defaults.integer(forKey: "octoDeckPos")
        if deck.count != count || Set(deck) != Set(0..<count) || pos >= count {
            let last = deck.indices.contains(pos - 1) ? deck[pos - 1] : -1
            deck = Array(0..<count).shuffled()
            if deck.first == last { deck.swapAt(0, Int.random(in: 1..<count)) }
            pos = 0
        }
        defaults.set(deck, forKey: "octoDeck")
        defaults.set(pos + 1, forKey: "octoDeckPos")
        return deck[pos]
    }
}
