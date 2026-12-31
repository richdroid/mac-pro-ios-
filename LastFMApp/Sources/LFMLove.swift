import SwiftUI
import WidgetKit
import AppIntents
#if canImport(MediaPlayer)
import MediaPlayer
#endif

// Love, and the song's transport (fable-audit-1209 fix 7; study item 10 "No love, no pause, no skip"; Richard 11-28: "the
// ability to take actions on things"). No bar holds them (12-08: the bottom bars are gone): they sit on the canvas, as
// Xbox Music 8.1's on-canvas commands did, and in the hold menu.

// Every change to the song handed to the now-playing widget, one after another and off the main thread; `work` says whether
// the widget is to be drawn again.
enum WidgetLane {
    private static let queue = DispatchQueue(label: "rotation.widget", qos: .utility)
    static func run(_ work: @escaping @Sendable () -> Bool) { queue.async { if work() { WidgetCenter.shared.reloadTimelines(ofKind: "now") } } }
    // All of it done (a background refresh about to say it is over).
    static func drain() { queue.sync {} }
}

// The heart's tap in the hand, after the heart itself has been drawn. The first one a system gives after it starts loads the
// haptics' own service on the main thread, and pressed with the heart it held the heart back with it: run 217, 198 and 207,
// one frame of 1.2 to 2.0 s at the first press in a fresh simulator, and 0.1 to 0.2 s at the first press of every launch after
// it, though both do all the rest the press does. So it is made ready once while nothing is touched after a launch, one
// generator is kept, and it taps two frames after the press. What it takes is said in the log.
@MainActor enum HeartTap {
    #if canImport(UIKit)
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static func timed(_ what: String, _ f: () -> Void) {
        let t = CACurrentMediaTime(); f()
        let ms = (CACurrentMediaTime() - t) * 1000
        if ms > 20 { HitchLog.shared.note(String(format: "love %@ took %.0f ms", what, ms)) }
    }
    static func warm() { timed("tap made ready") { light.prepare() } }
    static func after() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.034) { MainActor.assumeIsolated { timed("tap") { light.impactOccurred() } } } }
    #else
    static func warm() {}
    static func after() {}
    #endif
}

@MainActor @Observable final class Loves {
    static let shared = Loves()
    // What he loved or unloved here, ahead of Last.fm's lists catching up; kept on disk for two days, so a relaunch inside
    // the hour Last.fm's kept replies live never shows the old heart again (function-audit-1214 F1).
    private(set) var set: [String: Bool] = [:]
    @ObservationIgnored private var when: [String: Double] = [:] { didSet { Self.nameMemo = ("", [:]) } }
    // One queue for each song (Settle): one send at a time, the last press sent last, back to what Last.fm last confirmed
    // when a send fails. (Each press was its own request, so love-unlove-love could land in any order, and a failure went back
    // to the state before that press, itself perhaps never sent.)
    @ObservationIgnored private var queues: [String: Settle] = [:]
    // The songs whose heart he pressed and Last.fm has not yet answered for: drawn as sent, not as loved (LoveHeart). The
    // queues are not watched by the views; this is, and changes only when a press goes out or its answer comes.
    private(set) var out: Set<String> = []
    private init() {
        let now = Date().timeIntervalSince1970
        if let d = UserDefaults.standard.dictionary(forKey: "loves.here") as? [String: [Double]] {
            for (k, v) in d where v.count >= 2 && now - v[1] < 2 * 86400 {
                set[k] = v[0] == 1; when[k] = v[1]
                // Pressed, and the app closed before Last.fm said yes: sent again once the app is in front (resume), and
                // until then still only sent.
                if v.count >= 4, v[3] == 1 { queues[k] = Settle(v[2] == 1); out.insert(k) }
            }
        }
    }
    private func mark(_ k: String) {
        // Sure when Last.fm has confirmed what the heart shows and nothing is on its way.
        let sure = queues[k].map { $0.sure && $0.confirmed == (set[k] ?? $0.confirmed) } ?? true
        if sure { if out.contains(k) { out.remove(k) } } else if !out.contains(k) { out.insert(k) }
    }
    // His press of this song's heart is out with Last.fm and not yet answered.
    func sent(_ artist: String, _ title: String) -> Bool { !out.isEmpty && out.contains(Self.key(artist, title)) }
    // [shown, when, confirmed, still to be confirmed].
    private func save() {
        let now = Date().timeIntervalSince1970
        UserDefaults.standard.set(set.reduce(into: [String: [Double]]()) { out, e in
            let q = queues[e.key]
            out[e.key] = [e.value ? 1 : 0, when[e.key] ?? now, (q?.confirmed ?? e.value) ? 1 : 0, (q.map { $0.confirmed != e.value || !$0.settled } ?? false) ? 1 : 0]
        }, forKey: "loves.here")
    }
    // Loved as Last.fm last said: his recent plays' flag, else his loved list.
    static func known(_ artist: String, _ title: String) -> Bool {
        let k = key(artist, title)
        if let r = Store.shared.recent.first(where: { key($0.artist, $0.title) == k }) , r.loved { return true }
        return Loved.kept().contains { Store.key($0.artist, $0.title) == k }
    }
    // What a heart shows before it is pressed, given what Last.fm said for the row's own name: for an artist with more
    // than one name the love may be under another of them, which the loved list knows.
    static func told(_ artist: String, _ title: String, _ loved: Bool) -> Bool { loved || (Names.concerns(artist) && known(artist, title)) }
    // The name a song is loved under. Nearly always the row's own. For a song of an artist whose plays are kept under
    // Last.fm's name for them (Names): first the name a press of its heart is remembered under (two days), so what he did
    // here stands whatever a list read since says; then the name Last.fm's list of his loved songs has it under, if it is
    // there under any of the artist's names, so the heart is the love that exists and an unlove goes to it; else the name
    // the song was last scrobbled with, which is what a row of his history sent before the plays were renamed
    // (Names.loveName).
    static func name(_ artist: String, _ title: String) -> String {
        guard Names.concerns(artist) else { return artist }
        // (Worked out once for each song, until the names in hand, the loved list or a press change: a heart asks at every
        // redraw.)
        let list = Loved.kept()
        let mark = "\(Names.handedOver)|\(list.count)|\(list.first?.id ?? "")"
        if nameMemo.mark != mark { nameMemo = (mark, [:]) }
        let k = Store.key(artist, title)
        if let hit = nameMemo.names[k] { return hit }
        let b = Names.inHand
        let n = Names.loveName(artist, title, loved: list.map { ($0.artist, $0.title) }, now: b.now, sent: b.sent, pressed: shared.when)
        nameMemo.names[k] = n
        return n
    }
    private static var nameMemo: (mark: String, names: [String: String]) = ("", [:])
    static func key(_ artist: String, _ title: String) -> String { Store.key(name(artist, title), title) }
    func loved(_ artist: String, _ title: String, fallback: Bool) -> Bool { set[Self.key(artist, title)] ?? fallback }
    // When he last pressed this song's heart, here or on the widget.
    func pressed(_ artist: String, _ title: String) -> Double? { when[Self.key(artist, title)] }

    // The heart answers at the press, as sent (LoveHeart: not yet as loved); the send follows, one at a time; when Last.fm
    // says yes it is loved, and when Last.fm refuses or doesn't answer it goes back to what Last.fm last confirmed, on the
    // widget too, with a short note in words.
    func toggle(_ artist: String, _ title: String, from was: Bool) {
        let artist = Self.name(artist, title)
        let k = Store.key(artist, title)
        let now = !was
        let began = Date()
        note("press \(now ? "love" : "unlove")")
        var q = queues[k] ?? Settle(was)
        let send = q.press(now)
        queues[k] = q
        when[k] = Date().timeIntervalSince1970
        show(k, now)
        mark(k)
        LovedEdits.shared.pressed(artist, title, on: now)
        if let send { run(k, artist, title, send) }
        let took = Date().timeIntervalSince(began) * 1000
        if took > 20 { note(String(format: "press took %.0f ms of the main thread", took)) }
        HeartTap.after()
    }
    private func show(_ k: String, _ on: Bool) {
        set[k] = on
        // What is kept, a turn later; the Keychain (the song handed to the widget, its cover with it: read, compared, taken
        // out and put back) and the widget's reload never on the main thread (WidgetLane). Which song this heart is can only
        // be told here, between the two.
        DispatchQueue.main.async { [self] in save() }
        WidgetLane.run {
            guard let f = PlayingFacts.read() else { return false }
            DispatchQueue.main.async { MainActor.assumeIsolated { Loves.shared.hand(f.artist, f.title, ifKey: k) } }
            return false
        }
    }
    // The widget's song is the one whose heart was pressed: its love as it stands now.
    private func hand(_ artist: String, _ title: String, ifKey k: String) {
        guard Self.key(artist, title) == k, let on = set[k] else { return }
        // (And the name this press went under, for the widget's heart and "Love this song": PlayingFacts.loveArtist.)
        let under = Self.name(artist, title), at = when[k]
        WidgetLane.run {
            // Into what is there now: another song may have come on meanwhile.
            guard var f = PlayingFacts.read(), f.artist == artist, f.title == title, (f.lovedAt ?? 0) <= (at ?? 0) else { return false }
            f.loved = on; f.lovedAt = at
            f.loveArtist = under.lowercased() == artist.lowercased() ? nil : under
            return f.write()
        }
    }
    private func run(_ k: String, _ artist: String, _ title: String, _ first: Bool) {
        Task {
            var next: Bool? = first
            while let on = next {
                var trouble: Error?
                do { try await send(on, artist, title) } catch { trouble = error }
                guard var q = queues[k] else { return }
                let r = q.answered(trouble == nil)
                queues[k] = q
                note("\(on ? "love" : "unlove") \(trouble == nil ? "confirmed" : "failed")")
                if r.failed {
                    show(k, q.confirmed)
                    LovedEdits.shared.pressed(artist, title, on: q.confirmed, back: true)
                    PressNote.show(title + (on ? " isn’t loved. " : " is still loved. ") + Trouble.why(trouble))
                    if case LFMError.api(9, _)? = trouble { LFMAccount.shared.signOut() }
                }
                mark(k)
                next = r.send
            }
            save()
        }
    }
    private func send(_ on: Bool, _ artist: String, _ title: String) async throws {
        if LastFM.shared.mock {
            // The build's stand-in: a real answer's wait, and one that fails for the films (-mockLoveFail YES).
            let fails = UserDefaults.standard.bool(forKey: "mockLoveFail") || UserDefaults.standard.bool(forKey: "mockDown")
            try? await Task.sleep(nanoseconds: fails ? 1_600_000_000 : 350_000_000)
            if fails { throw LFMError.http(503) }
            return
        }
        guard let sk = LFMAccount.shared.sessionKey else { throw LFMError.noKey }
        _ = try await LFMSigned.call(on ? "track.love" : "track.unlove", ["artist": artist, "track": title, "sk": sk], post: true)
    }
    private func note(_ s: String) {
        #if canImport(UIKit)
        HitchLog.shared.note("love " + s)
        #endif
    }

    // The app in front: what the widget's heart did meanwhile (the newest press wins), then what was pressed here and never
    // confirmed is sent again.
    func resume() {
        absorb()
        guard canLove else { return }
        for (k, on) in set {
            guard var q = queues[k], q.sending == nil, q.confirmed != on else { continue }
            let parts = k.components(separatedBy: "\u{1}")
            guard parts.count == 2, let send = q.press(on) else { continue }
            queues[k] = q
            mark(k)
            run(k, parts[0], parts[1], send)
        }
    }
    func absorb() {
        var changed = false
        for w in WidgetLoves.read() {
            let k = Self.key(w.artist, w.title)
            guard w.at > (when[k] ?? 0) else { continue }
            when[k] = w.at
            queues[k]?.heard(w.loved)
            if set[k] != w.loved { set[k] = w.loved }
            mark(k)
            changed = true
        }
        if changed { save() }
    }
    // Signed out: the widget's record goes with the account, and nothing waiting is sent as someone else.
    func signedOut() {
        WidgetLoves.clear()
        for (k, q) in queues where !q.settled { set[k] = q.confirmed }
        queues = [:]
        out = []
        save()
    }
    var canLove: Bool { LFMAccount.shared.signedIn || LastFM.shared.mock }
}

// The heart beside a song's name: WP's outline glyph, filled in the accent when loved.
// A press answers in its own frame, and until Last.fm has said yes the heart stands at 0.6 of itself: sent, not yet loved
// (or not yet unloved). When the answer comes it is whole, in one frame; when Last.fm refuses, it is back as it was and the
// note at the foot says why in words (Loves.run). No source: neither platform had a heart or a "pending" look
// (animation-sources D11, D12); the 0.6 is the app's own, the one its "send now" stands at while it sends.
struct LoveHeart: View {
    let artist: String
    let title: String
    var initial = false
    var size: CGFloat = 22
    // In a WP ring as the transport's (48 pt, 2 pt stroke): WP had no loose glyphs on now playing (fidelity-audit-1214 F16).
    var ringed = false
    var body: some View {
        let on = Loves.shared.loved(artist, title, fallback: initial)
        let sent = Loves.shared.sent(artist, title)
        Button { Loves.shared.toggle(artist, title, from: on) } label: {
            Image(systemName: on ? "heart.fill" : "heart").font(.system(size: ringed ? 17 : size, weight: ringed ? .regular : .light))
                .foregroundStyle(on ? AnyShapeStyle(Z.accent) : AnyShapeStyle(.white.opacity(ringed ? 1 : 0.85)))
                .opacity(Sent.strength(sure: !sent))
                .frame(width: ringed ? 48 : 44, height: ringed ? 48 : 44)
                .overlay { if ringed { Circle().strokeBorder(.white, lineWidth: 2) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(FirmPress())
        .modifier(FilmAim(name: ringed ? "heart" : ""))
        .accessibilityLabel(on ? "Unlove" : "Love")
        .accessibilityValue(sent ? "Sending" : "")
        .opacity(Loves.shared.canLove ? 1 : 0)
        .allowsHitTesting(Loves.shared.canLove)
    }
}

// Previous, play/pause, next under the cover while the song plays on this phone (and nothing when it plays elsewhere):
// three WP rings, 48 pt.
struct NowTransport: View {
    @State private var paused = false
    // What he pressed and Apple Music hasn't answered yet: the ring shows it at once and holds it this long.
    @State private var until = Date.distantPast
    @State private var presses = 0
    var body: some View {
        if Store.shared.playsHere {
            HStack(spacing: 28) {
                ring("backward.fill", "Previous") { skip("previous") { Self.player?.skipToPreviousItem() } }
                ring(paused ? "play.fill" : "pause.fill", paused ? "Play" : "Pause") { playPause() }
                    .modifier(FilmAim(name: "pause"))
                ring("forward.fill", "Next") { skip("next") { Self.player?.skipToNextItem() } }
                    .modifier(FilmAim(name: "next"))
            }
            .onAppear { sync() }
            // Follows the player, whoever paused it (Lock Screen, headphones; run 133 gate).
            #if canImport(MediaPlayer) && os(iOS)
            .onReceive(NotificationCenter.default.publisher(for: .MPMusicPlayerControllerPlaybackStateDidChange)) { _ in sync() }
            .onReceive(NotificationCenter.default.publisher(for: .MPMusicPlayerControllerNowPlayingItemDidChange)) { _ in presses += 1; sync() }
            #endif
            .task { while !Task.isCancelled { try? await Task.sleep(nanoseconds: 2_000_000_000); sync() } }
        }
    }
    private func playPause() {
        let want = !paused
        if want { Self.player?.pause() } else { Self.player?.play() }
        paused = want
        until = Date().addingTimeInterval(2.5)
        presses += 1
        let mine = presses
        tick()
        // Said done only when the player says so: if it never does, the ring goes back and a note says so.
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard mine == presses else { return }
            until = .distantPast
            sync()
            if Self.player != nil, paused != want { PressNote.show(want ? "Still playing. Apple Music didn’t answer." : "Still paused. Apple Music didn’t answer.") }
        }
    }
    private func skip(_ word: String, _ go: () -> Void) {
        tick()
        presses += 1
        let mine = presses
        let was = Self.itemNow
        go()
        // Previous near a song's start changes the song; past it, it starts the song again, so only "next" is held to it.
        guard word == "next", was != nil else { return }
        Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            // A new song (the notification) or another press answers for this one.
            if mine == presses, Self.itemNow == was { PressNote.show("Same song. Apple Music didn’t answer.") }
        }
    }
    private func tick() {
        #if canImport(UIKit)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        HitchLog.shared.note("transport press")
        #endif
    }
    private func sync() {
        #if canImport(MediaPlayer) && os(iOS)
        guard Date() >= until, let player = Self.player else { return }
        let p = player.playbackState != .playing
        if p != paused { paused = p }
        #endif
    }
    #if canImport(MediaPlayer) && os(iOS)
    static var itemNow: UInt64? { player?.nowPlayingItem?.persistentID }
    #else
    static var itemNow: UInt64? { nil }
    #endif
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
        .buttonStyle(FirmPress())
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
// They come over 0.25 s (the bar's own fade, in its layer) and go over 0.75 s, as the toolkit's bar does (animation-sources
// D2; Silverlight Toolkit WindowsPhone71 Themes/Generic.xaml 819-820; DotsFade in LFMMotionRule.swift). Here they stand at
// an edge of their own, over nothing that arrives. Dots that stand in the very place of what they wait for (a list not
// yet read) go the same 0.75 s, over what arrived: WPDots does that itself (LFMNow.swift).
struct RefreshDots: View {
    var body: some View {
        // Shown only once the asking has gone on half a second (Store.asking): the dots' own wait is off here.
        Group {
            if Store.shared.asking {
                WPDots(wait: 0).padding(.top, 4)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.linear(duration: DotsFade.hidden))))
            }
        }
        .allowsHitTesting(false)
    }
}

// Windows Phone's ToggleSwitch (and Windows 8's): a rectangular track outlined in white, a square thumb that slides, the
// accent filling the track when on, the state's word ("On"/"Off") beside it (fable-audit-1209 fix 11: the capsule switch
// was iOS inside a Windows page).
struct WPToggle: ToggleStyle {
    // A name the films find the track's two ends by (NAME-off, NAME-on), to drag the thumb between them.
    var aim = ""
    func makeBody(configuration c: Configuration) -> some View { WPSwitch(c: c, aim: aim) }
}
// The thumb goes over in 0.05 s on ExponentialEase out, exponent 15 (animation-sources D3: Silverlight Toolkit
// WindowsPhone71 Themes/Generic.xaml, the ToggleSwitchButton template): all but a cut, never an iOS glide. The curve is a
// cubic with that ease's first slope (15); at 50 ms it is within a frame of it. And it follows the finger while it is
// dragged along the track, the accent filling in behind it; let go, it goes to the side it is nearer in the same 0.05 s
// (SwitchRule in LFMMotionRule.swift, tested). A tap anywhere on the row turns it over, as before.
private struct WPSwitch: View {
    let c: ToggleStyleConfiguration
    var aim = ""
    // How far the finger has taken the thumb along the track; nil when no finger has it (and again if the drag is called off).
    @GestureState(resetTransaction: Transaction(animation: WPSwitch.over)) private var pull: CGFloat? = nil
    // A drag just ended here: the lift that ended it is not also a tap.
    @State private var noTapUntil = Date.distantPast
    private static let over: Animation = .timingCurve(0.0667, 1, 0.3, 1, duration: SwitchRule.time)
    private static let track = CGSize(width: 60, height: 26), thumb: CGFloat = 14, inset: CGFloat = 4
    private static var travel: CGFloat { track.width - thumb }
    var body: some View {
        let on = c.isOn
        // Where the thumb stands: 0 off, 1 on, between while a finger has it.
        let place = pull.map { CGFloat(SwitchRule.place(on: on, dx: Double($0), travel: Double(Self.travel))) } ?? (on ? 1 : 0)
        Button { if Date() < noTapUntil { return }; withAnimation(Self.over) { c.isOn.toggle() } } label: {
            HStack(alignment: .center, spacing: 14) {
                c.label.frame(maxWidth: .infinity, alignment: .leading)
                Text(on ? "On" : "Off").font(.zune(size: WP.pt(20), .light)).foregroundStyle(.white).contentTransition(.identity).frame(width: 36, alignment: .trailing)
                ZStack(alignment: .leading) {
                    Rectangle().fill(Z.magenta).frame(width: max(0, (Self.track.width - Self.inset * 2) * place), height: Self.track.height - Self.inset * 2).padding(.leading, Self.inset)
                    Rectangle().strokeBorder(.white, lineWidth: 2)
                    Rectangle().fill(.white).frame(width: Self.thumb).offset(x: Self.travel * place)
                }
                .frame(width: Self.track.width, height: Self.track.height)
                .overlay(alignment: .leading) { Color.clear.frame(width: Self.thumb).modifier(FilmAim(name: aim.isEmpty ? "" : aim + "-off")) }
                .overlay(alignment: .trailing) { Color.clear.frame(width: Self.thumb).modifier(FilmAim(name: aim.isEmpty ? "" : aim + "-on")) }
                .contentShape(Rectangle())
                // A finger that comes down on the track and moves has the thumb, and nothing else moves with it: the
                // switch stands on a pivot's page, which would pan under the same finger (the toolkit's switch takes the
                // drag from its pivot likewise). A press that does not move is still the row's tap.
                .highPriorityGesture(DragGesture(minimumDistance: 8)
                    .updating($pull) { v, s, _ in if s != nil || abs(v.translation.width) > abs(v.translation.height) { s = v.translation.width } }
                    .onChanged { v in if abs(v.translation.width) > abs(v.translation.height) { noTapUntil = Date().addingTimeInterval(0.3) } }
                    .onEnded { v in
                        guard Date() < noTapUntil else { return }
                        noTapUntil = Date().addingTimeInterval(0.3)
                        let to = SwitchRule.lifted(on: c.isOn, dx: Double(v.translation.width), travel: Double(Self.travel))
                        if to != c.isOn { withAnimation(Self.over) { c.isOn = to } }
                    })
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(Tilt())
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
        // A long drag let go (a page dragged back from the edge): its stalls reach the films' stall file (StallSampler.flush).
        if let t = touches.first, TouchClock.shared.press.travel > 100, t.timestamp - TouchClock.shared.press.at > 1 { StallSampler.shared.flush(since: TouchClock.shared.press.at) }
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
