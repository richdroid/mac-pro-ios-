import SwiftUI
#if canImport(MediaPlayer)
import MediaPlayer
#endif

// Love, and the song's transport (fable-audit-1209 fix 7; study item 10 "No love, no pause, no skip"; Richard 11-28: "the
// ability to take actions on things"). No bar holds them (12-08: the bottom bars are gone): they sit on the canvas, as
// Xbox Music 8.1's on-canvas commands did, and in the hold menu.

@MainActor @Observable final class Loves {
    static let shared = Loves()
    // What he loved or unloved here, ahead of Last.fm's lists catching up.
    private(set) var set: [String: Bool] = [:]
    static func key(_ artist: String, _ title: String) -> String { Store.key(artist, title) }
    func loved(_ artist: String, _ title: String, fallback: Bool) -> Bool { set[Self.key(artist, title)] ?? fallback }
    // The heart fills at once; the call follows; on failure it goes back, with the warning haptic.
    func toggle(_ artist: String, _ title: String, from was: Bool) {
        let k = Self.key(artist, title)
        let now = !was
        set[k] = now
        #if canImport(UIKit)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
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
    var body: some View {
        let on = Loves.shared.loved(artist, title, fallback: initial)
        Button { Loves.shared.toggle(artist, title, from: on) } label: {
            Image(systemName: on ? "heart.fill" : "heart").font(.system(size: size, weight: .light))
                .foregroundStyle(on ? AnyShapeStyle(Z.accent) : AnyShapeStyle(.white.opacity(0.85)))
                .frame(width: 44, height: 44).contentShape(Rectangle())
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
        let p = Self.player?.playbackState != .playing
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
        return Button { withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.2)) { c.isOn.toggle() } } label: {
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

// A fold, an unfold or a turn (fable-audit-1209 fix 4): the screen as it was stays over the window while the new layout is
// built behind it, then fades into it over 167 ms (WinJS crossFade), so no half-built frame is ever seen.
#if canImport(UIKit)
struct PostureCrossFade: UIViewControllerRepresentable {
    final class Watcher: UIViewController {
        private var cover: UIView?
        override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
            super.viewWillTransition(to: size, with: coordinator)
            guard let win = view.window, cover == nil, let still = win.snapshotView(afterScreenUpdates: false) else { return }
            still.frame = win.bounds
            still.isUserInteractionEnabled = false
            win.addSubview(still)
            cover = still
            HitchLog.shared.note("posture cover")
            coordinator.animate(alongsideTransition: { _ in still.frame = CGRect(origin: .zero, size: size) }) { [weak self] _ in
                // Two turns of the main loop for the new layout's first draw, then the fade.
                DispatchQueue.main.async {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        UIView.animate(withDuration: 0.167, delay: 0, options: [.curveLinear]) { still.alpha = 0 } completion: { _ in
                            still.removeFromSuperview()
                            if self?.cover === still { self?.cover = nil }
                        }
                    }
                }
            }
        }
    }
    func makeUIViewController(context: Context) -> Watcher { let w = Watcher(); w.view.isUserInteractionEnabled = false; w.view.backgroundColor = .clear; return w }
    func updateUIViewController(_ w: Watcher, context: Context) {}
}
#endif
