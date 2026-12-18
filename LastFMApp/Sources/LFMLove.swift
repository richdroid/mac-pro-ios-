import SwiftUI
import WidgetKit
import AppIntents
#if canImport(MediaPlayer)
import MediaPlayer
#endif

// Love, and the song's transport (fable-audit-1209 fix 7; study item 10 "No love, no pause, no skip"; Richard 11-28: "the
// ability to take actions on things"). No bar holds them (12-08: the bottom bars are gone): they sit on the canvas, as
// Xbox Music 8.1's on-canvas commands did, and in the hold menu.

@MainActor @Observable final class Loves {
    static let shared = Loves()
    // What he loved or unloved here, ahead of Last.fm's lists catching up; kept on disk for two days, so a relaunch inside
    // the hour Last.fm's kept replies live never shows the old heart again (function-audit-1214 F1).
    private(set) var set: [String: Bool] = [:] { didSet { save() } }
    @ObservationIgnored private var when: [String: Double] = [:]
    private init() {
        let now = Date().timeIntervalSince1970
        if let d = UserDefaults.standard.dictionary(forKey: "loves.here") as? [String: [Double]] {
            for (k, v) in d where v.count == 2 && now - v[1] < 2 * 86400 { set[k] = v[0] == 1; when[k] = v[1] }
        }
    }
    private func save() {
        let now = Date().timeIntervalSince1970
        for k in set.keys where when[k] == nil { when[k] = now }
        UserDefaults.standard.set(set.reduce(into: [String: [Double]]()) { $0[$1.key] = [$1.value ? 1 : 0, when[$1.key] ?? now] }, forKey: "loves.here")
    }
    // Loved as Last.fm last said: his recent plays' flag, else his loved list.
    static func known(_ artist: String, _ title: String) -> Bool {
        let k = Store.key(artist, title)
        if let r = Store.shared.recent.first(where: { Store.key($0.artist, $0.title) == k }) , r.loved { return true }
        return Loved.kept().contains { Store.key($0.artist, $0.title) == k }
    }
    static func key(_ artist: String, _ title: String) -> String { Store.key(artist, title) }
    func loved(_ artist: String, _ title: String, fallback: Bool) -> Bool { set[Self.key(artist, title)] ?? fallback }
    // The heart fills at once; the call follows; on failure it goes back, with the warning haptic.
    func toggle(_ artist: String, _ title: String, from was: Bool) {
        let k = Self.key(artist, title)
        let now = !was
        when[k] = Date().timeIntervalSince1970
        set[k] = now
        #if canImport(UIKit)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
        // The widget's heart says the same at once.
        if var f = PlayingFacts.read(), Self.key(f.artist, f.title) == k { f.loved = now; if f.write() { WidgetCenter.shared.reloadTimelines(ofKind: "now") } }
        // (The build's mock: the heart alone, nothing sent.)
        if LastFM.shared.mock { return }
        Task {
            guard let sk = LFMAccount.shared.sessionKey else { revert(k, was); return }
            do { _ = try await LFMSigned.call(now ? "track.love" : "track.unlove", ["artist": artist, "track": title, "sk": sk], post: true) }
            catch { revert(k, was) }
        }
    }
    private func revert(_ k: String, _ was: Bool) {
        set[k] = was
        #if canImport(UIKit)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        #endif
    }
    var canLove: Bool { LFMAccount.shared.signedIn || LastFM.shared.mock }
}

// The heart beside a song's name: WP's outline glyph, filled in the accent when loved.
struct LoveHeart: View {
    let artist: String
    let title: String
    var initial = false
    var size: CGFloat = 22
    // In a WP ring as the transport's (48 pt, 2 pt stroke): WP had no loose glyphs on now playing (fidelity-audit-1214 F16).
    var ringed = false
    var body: some View {
        let on = Loves.shared.loved(artist, title, fallback: initial)
        Button { Loves.shared.toggle(artist, title, from: on) } label: {
            Image(systemName: on ? "heart.fill" : "heart").font(.system(size: ringed ? 17 : size, weight: ringed ? .regular : .light))
                .foregroundStyle(on ? AnyShapeStyle(Z.accent) : AnyShapeStyle(.white.opacity(ringed ? 1 : 0.85)))
                .frame(width: ringed ? 48 : 44, height: ringed ? 48 : 44)
                .overlay { if ringed { Circle().strokeBorder(.white, lineWidth: 2) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(Tilt())
        .accessibilityLabel(on ? "Unlove" : "Love")
        .opacity(Loves.shared.canLove ? 1 : 0)
        .allowsHitTesting(Loves.shared.canLove)
    }
}

// Previous, play/pause, next under the cover while the song plays on this phone (and nothing when it plays elsewhere):
// three WP rings, 48 pt.
struct NowTransport: View {
    @State private var paused = false
    var body: some View {
        if Store.shared.playsHere {
            HStack(spacing: 28) {
                ring("backward.fill", "Previous") { Self.player?.skipToPreviousItem() }
                ring(paused ? "play.fill" : "pause.fill", paused ? "Play" : "Pause") {
                    if paused { Self.player?.play() } else { Self.player?.pause() }
                    paused.toggle()
                }
                ring("forward.fill", "Next") { Self.player?.skipToNextItem() }
            }
            .onAppear { sync() }
            // Follows the player, whoever paused it (Lock Screen, headphones; run 133 gate).
            #if canImport(MediaPlayer) && os(iOS)
            .onReceive(NotificationCenter.default.publisher(for: .MPMusicPlayerControllerPlaybackStateDidChange)) { _ in sync() }
            .onReceive(NotificationCenter.default.publisher(for: .MPMusicPlayerControllerNowPlayingItemDidChange)) { _ in sync() }
            #endif
            .task { while !Task.isCancelled { try? await Task.sleep(nanoseconds: 2_000_000_000); sync() } }
        }
    }
    private func sync() {
        #if canImport(MediaPlayer) && os(iOS)
        guard let player = Self.player else { return }
        let p = player.playbackState != .playing
        if p != paused { paused = p }
        #endif
    }
    #if canImport(MediaPlayer) && os(iOS)
    static var player: MPMusicPlayerController? { MPMediaLibrary.authorizationStatus() == .authorized ? MPMusicPlayerController.systemMusicPlayer : nil }
    #else
    static var player: Player? { nil }
    final class Player { func skipToPreviousItem() {}; func skipToNextItem() {}; func play() {}; func pause() {} }
    #endif
    private func ring(_ icon: String, _ label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon).font(.system(size: 17))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .overlay { Circle().strokeBorder(.white, lineWidth: 2) }
                .contentShape(Circle())
        }
        .buttonStyle(Tilt())
        .accessibilityLabel(label)
    }
}

extension Store {
    // The song shown is the one the phone's own player has on.
    var playsHere: Bool {
        // The build's pose of a song playing on the phone itself (-mockHere YES; the mock's songs play elsewhere, so no still
        // ever showed previous, pause and next: run 164 review, #70). Never on the phone.
        if LastFM.mockMode, UserDefaults.standard.bool(forKey: "mockHere"), shown?.nowPlaying == true { return true }
        guard let s = shown, let l = localNow else { return false }
        return Store.key(s.artist, s.title) == Store.key(l.artist, l.title)
    }
}

// WP's progress indicator: the dots across the top edge, only while a refresh he asked for has run past half a second.
struct RefreshDots: View {
    var body: some View {
        Group { if Store.shared.asking { WPDots().padding(.top, 4).transition(.opacity) } }
            .allowsHitTesting(false)
    }
}

// Windows Phone's ToggleSwitch (and Windows 8's): a rectangular track outlined in white, a square thumb that slides, the
// accent filling the track when on, the state's word ("On"/"Off") beside it (fable-audit-1209 fix 11: the capsule switch
// was iOS inside a Windows page).
struct WPToggle: ToggleStyle {
    func makeBody(configuration c: Configuration) -> some View {
        let on = c.isOn
        return Button { withAnimation(.timingCurve(0.17, 1, 0.42, 1, duration: 0.2)) { c.isOn.toggle() } } label: {
            HStack(alignment: .center, spacing: 14) {
                c.label.frame(maxWidth: .infinity, alignment: .leading)
                Text(on ? "On" : "Off").font(.zune(size: 20, .light)).foregroundStyle(.white).frame(width: 36, alignment: .trailing)
                ZStack(alignment: on ? .trailing : .leading) {
                    Rectangle().fill(on ? AnyShapeStyle(Z.magenta) : AnyShapeStyle(Color.clear)).padding(4)
                    Rectangle().strokeBorder(.white, lineWidth: 2)
                    Rectangle().fill(.white).frame(width: 14)
                }
                .frame(width: 60, height: 26)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(on ? "On" : "Off")
    }
}

// The touch clock's watcher (TouchClock, LFMClient.swift): every touch on the window, timed by its own hardware stamps,
// for the holds (pin menus, Start's edit state). It never recognises, cancels or delays anything.
// (Was PostureCrossFade, fable-audit-1209 fix 4: its window snapshot forced a render-server capture inside every fold and
// turn, a quarter of run 134's posture-artist stall, and the gate found it hid nothing.)
#if canImport(UIKit)
struct TouchHook: UIViewControllerRepresentable {
    final class Hook: UIViewController {
        private var installed = false
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard !installed, let win = view.window else { return }
            installed = true
            win.addGestureRecognizer(HoldWatch(target: nil, action: nil))
        }
    }
    func makeUIViewController(context: Context) -> Hook { let h = Hook(); h.view.isUserInteractionEnabled = false; h.view.backgroundColor = .clear; return h }
    func updateUIViewController(_ h: Hook, context: Context) {}
}
private final class HoldWatch: UIGestureRecognizer, UIGestureRecognizerDelegate {
    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for t in touches { TouchClock.shared.touched(at: t.timestamp, t.location(in: nil)) }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if let t = touches.first { TouchClock.shared.moved(t.location(in: nil)) }
        PinMenu.shared.pressMoved()
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        for t in touches { TouchClock.shared.lifted(at: t.timestamp) }
        // For the films: every lift, with its travel, so a swipe that reached the app is told from one that never did
        // (runs 140-143: pivot and hub swipes begun on list rows never moved the page).
        MainActor.assumeIsolated { HitchLog.shared.note("touch " + TouchClock.shared.summary) }
        if event.allTouches?.allSatisfy({ $0.phase == .ended || $0.phase == .cancelled }) ?? true { state = .failed }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        for t in touches { TouchClock.shared.lifted(at: t.timestamp) }
        if event.allTouches?.allSatisfy({ $0.phase == .ended || $0.phase == .cancelled }) ?? true { state = .failed }
    }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }
}
#endif

// Siri, Shortcuts, Spotlight and the Action button: "Love this song" (function-audit power 1).
struct RotationShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: LoveNowPlayingIntent(), phrases: ["Love this song in \(.applicationName)", "Love the song in \(.applicationName)"],
                    shortTitle: "Love This Song", systemImageName: "heart")
    }
}
