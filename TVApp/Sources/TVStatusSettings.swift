import SwiftUI

// Settings, behind a gear on Status rather than a tab of its own (Richard's answers, 2026-11-11: six tabs, "Settings sits
// behind a gear on Status"). The gear is the system's own toolbar item, laid out by iOS the Duo's way (at the top of the
// side strip folded and open in landscape, in the top bar open in portrait), and Settings is pushed with the system's Back,
// as every other page opened from a tab is (Apple's HIG for iPhone Duo; Richard, 2026-11-08).

// The page Settings is pushed as, on Status' own stack.
enum SettingsRoute: Hashable { case root, box }

// A tab's page pushing onto its own stack when asked from outside a link (Settings asked for as tab 9). An existential, so
// NavigationPath.append opens it to the concrete type its destination is registered for (never AnyHashable).
struct PagePush: Equatable {
    var push: (any Hashable) -> Void = { _ in }
    var pop: () -> Void = {}
    // The tab whose stack it pushes on. Two made for one stack are the same, so a tab's page worked out again doesn't
    // work out every view that reads this (the lip) for a new pair of closures that do the same thing.
    var stack = -1
    static func == (a: PagePush, b: PagePush) -> Bool { a.stack == b.stack }
}
private struct PagePushKey: EnvironmentKey { static let defaultValue = PagePush() }
extension EnvironmentValues { var pagePush: PagePush { get { self[PagePushKey.self] } set { self[PagePushKey.self] = newValue } } }

// Every page Settings leads to, registered on each tab's stack, so the lip's gear opens it over whatever tab he is on and
// Back returns there.
struct SettingsPages: ViewModifier {
    @Environment(TVModel.self) var model
    @Environment(\.pagePush) private var pagePush
    @StateObject private var store = ManageStore()
    @Environment(\.paneLayout) private var panes
    let tab: Int
    @MainActor static var scripted = false
    // Settings and TV settings made once, in the window and never seen (PageWarm), two seconds after the first tab shows,
    // so neither first push stops on a frozen frame: the first Settings push froze 200 to 346 ms in every posture and TV
    // settings 274 to 422 ms, the runtime looking up the pages' types for the first time (gate 2 on chumby-fix-1127).
    func warm() {
        #if os(iOS)
        guard !PageWarm.asked("tv settings") else { return }
        let model = self.model, store = self.store, panes = self.panes
        // Only once the TV's first reading has landed and its turn is done, and the screen has then sat still for about a
        // second (no change of what's on, no panel or Up next moving, no page sliding, no scroll): two seconds after the tab
        // showed, it ran over the cold open's turn and the upright episodes panel's opening, which stepped at 80-117 ms
        // (gate A on r14, A cold opens and E).
        // Round 30: still for 3 s, no flick in the air or starting and none for 5 s, and never forced: run anyway after 20 s,
        // its 345 ms freeze and its 306 ms let-go landed on the Remote's own turns (r29b remote-cycle folded 9.265 and
        // 9.627 s, "tv settings prewarmed 345 ms", late frames 386 and 306 ms) and could land on a flick's landing. A launch
        // that never sits still that long skips it, and the first push of Settings pays instead.
        func still() async -> Bool {
            for _ in 0..<600 {
                if !model.staleStatus, !model.turning, Stillness.stillFor > 3, !NavTransit.shared.active, !ScrollHold.holding,
                   model.starting == nil, !model.startOpen, !Hand.shared.carrying, Date().timeIntervalSince(model.startEndedAt) > 5 { return true }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            return false
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard await still(), UIApplication.shared.applicationState == .active, !NavTransit.shared.active else { return }
            PageWarm.run("tv settings", [
                AnyView(TVSettingsPage().environment(model).environment(\.paneLayout, panes)),
                AnyView(ManageSettingsView(store: store).environment(model).environment(\.paneLayout, panes)),
            ])
            // TV settings again once the TV's settings are in: made before they came, only its waiting rows were made, and
            // the push from Settings still stopped 317 ms open upright on the build's Release run (CI e49abf6).
            for _ in 0..<40 where store.state == nil { try? await Task.sleep(nanoseconds: 250_000_000) }
            guard await still(), store.state != nil, !NavTransit.shared.active else { return }
            PageWarm.run("tv manage", [AnyView(ManageSettingsView(store: store).environment(model).environment(\.paneLayout, panes))])
        }
        #endif
    }
    func body(content: Content) -> some View {
        content
            .onAppear { warm() }
            // Each held at its size while the edge swipe moves it (Shared/Duo.swift HoldsWhileMoving).
            .navigationDestination(for: SettingsRoute.self) { r in
                Group {
                    switch r {
                    case .root: TVSettingsPage()
                    case .box: BoxPage()
                    }
                }.holdsWhileMoving("settings").keepsRoomUnderRemoteLip()
            }
            .navigationDestination(for: AppsRoute.self) { _ in AppsPage().holdsWhileMoving("apps").keepsRoomUnderRemoteLip() }
            .navigationDestination(for: ManagePage.self) { page in
                Group {
                    switch page {
                    case .apps: ManageAppsView(store: store)
                    case .settings: ManageSettingsView(store: store)
                    case .connection: ConnectionView()
                    }
                }.holdsWhileMoving("manage").keepsRoomUnderRemoteLip()
            }
            // For the build's film where touches can't reach: Settings pushed and popped, then TV settings, at a finger's pace.
            .onAppear {
                guard model.tab == tab, UserDefaults.standard.string(forKey: "pose") == "settingsscript", !Self.scripted else { return }
                Self.scripted = true
                let nav = pagePush
                Task { @MainActor in
                    func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
                    await wait(5); nav.push(SettingsRoute.root)
                    await wait(3); nav.pop()
                    await wait(3); nav.push(SettingsRoute.root)
                    await wait(3); nav.push(ManagePage.settings)
                    await wait(3); nav.pop()
                    await wait(3); nav.pop()
                }
            }
            .onChange(of: model.settingsAsked, initial: true) { _, n in
                guard n > model.settingsAnswered, model.tab == tab else { return }
                model.settingsAnswered = n
                openSettings()
            }
    }
    // Settings, and for the build's shots the page opened from it ("-pose connection", "-pose tvsettings", "-pose tvapps").
    func openSettings() {
        pagePush.push(SettingsRoute.root)
        if model.settingsBox { model.settingsBox = false; pagePush.push(SettingsRoute.box); return }
        switch UserDefaults.standard.string(forKey: "pose") {
        case "connection": pagePush.push(ManagePage.connection)
        case "tvsettings": pagePush.push(ManagePage.settings)
        case "tvapps": pagePush.push(ManagePage.apps)
        default: break
        }
    }
}

// The box's own figures (its processor, memory, storage, network), once the Status tab: a page of Settings now.
struct BoxPage: View {
    var body: some View {
        DeviceTab()
            .summonsBar()
            .topShade()
            .background { Ambience(underLip: true) }
            .navigationTitle("The TV").toolbar(removing: .title).navigationBarTitleDisplayMode(.inline)
            .barPage()
    }
}
// The way from Settings to the box's page: one row, in the cards' own glass.
struct BoxRow: View {
    @Environment(TVModel.self) var model
    @Environment(\.pagePush) private var pagePush
    var body: some View {
        Button { model.tick(); pagePush.push(SettingsRoute.box) } label: {
            HStack(spacing: 14) {
                Image(systemName: "gauge.with.dots.needle.33percent").font(.system(size: 20, weight: .semibold)).frame(width: 30)
                Text("The TV box").font(.system(size: 17, weight: .semibold))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
            }
            .padding(.horizontal, 18).frame(height: 60).contentShape(Rectangle())
            .tvCard()
        }
        .buttonStyle(.plain)
    }
}

// The TV's own settings and this app's connection, pushed from Status. Its heading is drawn in the page, as the pages
// pushed from it draw theirs; the bar carries only the system's Back.
struct TVSettingsPage: View {
    @Environment(\.paneLayout) private var panes
    // How far the list has gone up: the heading fades as it nears the lip, so it is whole or gone, never cut through by
    // the lip at the scroll's end (gate 3, folded).
    @State private var scrollY: CGFloat = 0
    var heading: some View { PageHeading("Settings").padding(.horizontal, 4).opacity(Double(max(0, 1 - max(0, scrollY) / 30))) }
    func page(_ content: some View, follows: Bool = true) -> some View {
        ScrollView { VStack(alignment: .leading, spacing: 26) { content }.padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24) }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
                if follows, abs(scrollY - y) > 0.5 { scrollY = y }
            }
    }
    var body: some View {
        Group {
            // Unfolded, one list each side of the fold rather than one list across it, the two cards level.
            if panes {
                FoldSplit {
                    page(Group { heading; BoxRow(); TVManageSections(level: true).shotSpot("tvrow", pose: "settingsnav") })
                } right: {
                    page(Group { PageHeading(" ").padding(.horizontal, 4).hidden(); TVActionSections() }, follows: false)
                }
            } else {
                page(Group { heading; BoxRow(); TVManageSections().shotSpot("tvrow", pose: "settingsnav"); TVActionSections() })
            }
        }
        .summonsBar()
        .topShade().topFade()
        // The same wall as the pages opened from here, outside the fade's mask so its top isn't a black band.
        .background { Ambience(underLip: true) }
        .navigationTitle("Settings").toolbar(removing: .title).navigationBarTitleDisplayMode(.inline)
        .barPage()
        // "open settings N ms" in the build's hitch log, from the gear's tap to the page's first frame (Page.push).
        .onAppear { SpeedMark.end("settings") }
    }
}

// For the build's films only: where a control is, as fractions of the screen, told to the stand-in Mac's log
// (what=NAME&x=&y=) so a real touch through Device Hub can land on it. Nothing happens without the matching pose.
private struct ShotSpot: ViewModifier {
    let what: String, pose: String
    @State private var probe = SpotProbe()
    func body(content: Content) -> some View {
        if !what.isEmpty, UserDefaults.standard.string(forKey: "pose") == pose {
            #if os(iOS)
            // Measured against the UIKit window the view is really drawn in, as fractions of it, which is what that
            // display's screenshot shows: the scene's screen, and then its key window, were the other display's when
            // folded, and the sideways card read y=1.5, the finger landing off the card (flick CI rounds 2 and 3).
            content
                .background(SpotProbe.Host(probe: probe).allowsHitTesting(false))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { _ in probe.tell(what) }
            #else
            content
            #endif
        } else { content }
    }
}
#if os(iOS)
@MainActor final class SpotProbe {
    weak var view: UIView?
    func tell(_ what: String) {
        Task { @MainActor in
            await Task.yield()
            guard let v = view, let w = v.window, w.bounds.width > 0, v.bounds.width > 0 else { return }
            let r = v.convert(v.bounds, to: w), screen = w.bounds
            let x = r.midX / screen.width, y = r.midY / screen.height
            _ = await TVBridge.data(TVBridge.url(String(format: "/api/tv/applied?what=%@&x=%.3f&y=%.3f", what, x, y)), timeout: 3)
            // The system's Back for a page pushed from here: in the side strip, where this item sits; in the top bar
            // (open upright), at its leading end on this item's line.
            if what == "gear" {
                let bx = r.minY < screen.height * 0.12 && r.midX > screen.width / 2 ? 43 / screen.width : x
                _ = await TVBridge.data(TVBridge.url(String(format: "/api/tv/applied?what=back&x=%.3f&y=%.3f", bx, y)), timeout: 3)
            }
        }
    }
    struct Host: UIViewRepresentable {
        let probe: SpotProbe
        func makeUIView(context: Context) -> UIView { let v = UIView(); v.isUserInteractionEnabled = false; probe.view = v; return v }
        func updateUIView(_ v: UIView, context: Context) { probe.view = v }
    }
}
#else
final class SpotProbe {}
#endif
extension View { func shotSpot(_ what: String, pose: String) -> some View { modifier(ShotSpot(what: what, pose: pose)) } }
