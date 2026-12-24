import SwiftUI
import MediaPlayer

// Scrobbling, as a hub of its own: a pivot of "log" (what the scrobbler is doing and every decision it has made) and
// "settings" (the switch, his Last.fm account, Apple Music's permission, how it works). Plain words, no plumbing: it
// says when it's waiting for Last.fm's secret rather than failing (lastfm.md §27.2).
struct ScrobbleHub: View {
    let start: Int
    @State private var page: Int
    init(start: Int) { self.start = start; _page = State(initialValue: min(max(start, 0), 1)) }
    var body: some View {
        HubPivot(page: $page, panels: [
            Panel(0, "log") { ScrobbleLogPage() },
            Panel(1, "settings") { ScrobbleSettingsPage() },
        ])
    }
}

private struct WaitingNote: View {
    var body: some View {
        VStack(alignment: .leading, spacing: S.head) {
            // Words that lead a page: PhoneTextExtraLargeStyle, 42.667 px, as "first listen" (54 is no Windows size).
            Text("not set up").font(.zuneLower(size: WP.pt(42.667))).foregroundStyle(.white)
            // Plain words for him, never the build's (run 172 review: "in this copy of the app"; run 173: "build", "key").
            // Only a build signed without Last.fm's secret shows it (CI's); his signed builds have it.
            Text("Rotation can't send your plays to Last.fm yet, so nothing goes from this phone. Your history still comes in from Last.fm as always.")
                .font(.zune(size: WP.pt(20))).foregroundStyle(Z.subtle).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, S.margin)
        // Folded its words end short of the strip's Back (run 164 review, #52: "Nothing" under Back).
        .clearOfBox()
        .accessibilityElement(children: .combine)
    }
}

struct ScrobbleLogPage: View {
    private var sc: Scrobbler { Scrobbler.shared }
    private var account: LFMAccount { LFMAccount.shared }
    var body: some View {
        VStack(alignment: .leading, spacing: S.section) {
            switch account.state {
            case .noSecret: WaitingNote()
            case .signedOut, .waiting: ConnectBlock()
            case .signedIn:
                BigFigures(items: [
                    (number(sc.todayCount), "scrobbled today"),
                    (number(sc.queue.count), "waiting to send"),
                ]).padding(.horizontal, S.margin)
                if !sc.enabled {
                    Text("Scrobbling is off. Turn it on in settings.").font(.zune(size: WP.pt(19))).foregroundStyle(Z.subtle).padding(.horizontal, S.margin)
                }
                if let l = sc.live { LiveSong(l: l).padding(.horizontal, S.margin) }
                if !sc.queue.isEmpty { WaitingList().padding(.horizontal, S.margin) }
            }
            // Only what was really sent: never ticks under "waiting" or "connect" (gate 1, item 12).
            if account.signedIn, !sc.log.isEmpty {
                VStack(alignment: .leading, spacing: S.head) {
                    // (The check of his library was a third big figure, alone on a row of its own folded and open flat.)
                    SectionHead(text: "latest")
                    if let c = sc.lastCatchUp {
                        Text("library checked at " + c.formatted(date: .omitted, time: .shortened).plainSpaces).font(.zune(size: WP.pt(18.667))).monospacedDigit().foregroundStyle(Z.subtle)
                    }
                    LazyVStack(spacing: 0) { // By when each was played, newest first: what "send now" sends was played before what already stands here.
                        ForEach(sc.log.sorted { $0.played > $1.played }.prefix(150)) { n in LogRow(n: n) } }
                }
                .padding(.horizontal, S.margin)
            }
        }
    }
}

// What's waiting to go to Last.fm, oldest first, with why it's waiting and a way to send it now (warden #96; function-audit
// power 2: "scrobble health he can see and act on").
private struct WaitingList: View {
    private var sc: Scrobbler { Scrobbler.shared }
    @State private var sending = false
    var body: some View {
        let now = Int(Date().timeIntervalSince1970)
        let list = sc.queue.sorted { $0.started < $1.started }
        VStack(alignment: .leading, spacing: S.head) {
            SectionHead(text: "waiting", trailing: number(list.count))
            Text(why(now)).font(.zune(size: WP.pt(20))).foregroundStyle(Z.subtle).fixedSize(horizontal: false, vertical: true)
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(list.prefix(50), id: \.self) { p in
                    PlayedRow(title: p.title, line: p.artist, mark: (p.notBefore ?? 0) > now ? "tomorrow" : nil) { RowTime(at: TimeInterval(p.started)) }
                }
            }
            Button { send() } label: {
                Text(sending ? "sending…" : "send now").font(.zune(size: WP.pt(20))).foregroundStyle(.white)
                    .padding(.horizontal, 24).frame(height: 48).wpButton()
                    .opacity(sending ? 0.6 : 1)
            }
            .buttonStyle(Press())
            .modifier(FilmAim(name: "send-now"))
            .disabled(sending)
        }
    }
    // Pressed: "sending…" at once. What went leaves this list and stands in "latest" as scrobbled once Last.fm has taken it,
    // never before. What didn't is still here, with a note that says why.
    private func send() {
        guard sc.enabled else { PressNote.show("Scrobbling is off. Turn it on in settings, then these can go."); return }
        guard sc.ready || LastFM.shared.mock else { PressNote.show("Last.fm needs you to connect again, in settings."); return }
        sending = true
        Task {
            let sent = await sc.sendNow()
            sending = false
            if sent, !sc.queue.isEmpty {
                PressNote.show("Last.fm's daily limit is reached. These go tomorrow.")
            } else if sent {
                #if canImport(UIKit)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                #endif
            } else if !sc.ready, !LastFM.shared.mock {
                PressNote.show("Last.fm needs you to connect again. Nothing is lost.")
            } else if !Net.shared.online {
                PressNote.show("You're offline. They're kept, and go by themselves once you're connected.")
            } else {
                PressNote.show("Last.fm didn't answer. They're kept" + (sc.retryAt.map { ", and go by themselves at " + $0.formatted(date: .omitted, time: .shortened).plainSpaces + "." } ?? "."))
            }
        }
    }
    private func why(_ now: Int) -> String {
        if !sc.enabled { return "Scrobbling is off: these go when it's on again." }
        if !sc.ready, !LastFM.shared.mock { return "Not connected to Last.fm: these go once you connect." }
        if !Net.shared.online { return "You're offline: these go by themselves once you're connected." }
        if let r = sc.retryAt, r > Date() { return "Last.fm didn't answer. Trying again at " + r.formatted(date: .omitted, time: .shortened).plainSpaces + "." }
        if sc.queue.allSatisfy({ ($0.notBefore ?? 0) > now }) { return "Last.fm's daily limit is reached: these go tomorrow." }
        return sc.sending ? "Sending to Last.fm." : "These go with the next scrobble, or now."
    }
}

// The song on now as the scrobbler sees it: how far in, and when it will count.
private struct LiveSong: View {
    let l: Scrobbler.Live
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let p = l.progress, need = l.threshold
            VStack(alignment: .leading, spacing: S.pair + 2) {
                Text("listening").font(.zune(size: WP.pt(18))).foregroundStyle(Z.subtle)
                Text(l.title).font(.zune(.title3, .light)).foregroundStyle(.white).lineLimit(1)
                Text(l.artist).font(.zune(.body)).foregroundStyle(Z.subtle).lineLimit(1)
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(.white.opacity(0.18))
                        Rectangle().fill(Z.accent).frame(width: g.size.width * CGFloat(min(1, p / max(need, 1))))
                    }
                }
                .frame(height: 3).padding(.top, 4)
                Text(l.sent ? "Scrobbled" : l.duration <= 30 ? "Too short to scrobble" : "Scrobbles at \(clock(need))")
                    .font(.zune(.subheadline)).monospacedDigit().foregroundStyle(Z.subtle)
            }
        }
    }
    private func clock(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
}

// The time a play began, where a cover stands in the lists that have one.
private struct RowTime: View {
    let at: TimeInterval
    var body: some View {
        Text(Date(timeIntervalSince1970: at).formatted(date: .omitted, time: .shortened).plainSpaces)
            .font(.zune(.subheadline)).monospacedDigit().foregroundStyle(Z.subtle).lineLimit(1).minimumScaleFactor(0.8)
    }
}

private struct LogRow: View {
    let n: ScrobbleNote
    var body: some View {
        // Words, lowercase, WP's subtle line (fidelity-audit-1214 F3/F18: no tracked capitals, no SF glyphs); scrobbled in the
        // accent, lifted a little so its light strokes read on the ground. One that wasn't taken says why in that same place.
        PlayedRow(title: n.title, line: n.artist + (n.how == "caught up" ? " · caught up" : ""), mark: why ?? state,
                  markTint: n.kind == .scrobbled ? S.accent.mix(with: .white, by: 0.3) : n.kind == .nowPlaying ? .white : Z.subtle) {
            RowTime(at: n.played)
        }
        .accessibilityElement(children: .combine)
    }
    // ("skipped before half way", "too old for Last.fm": said once, not under "skipped" and "not taken" as well.)
    private var why: String? {
        guard let d = n.detail, !d.isEmpty, n.kind != .duplicate, n.kind != .scrobbled, n.kind != .nowPlaying else { return nil }
        return d.prefix(1).lowercased() + d.dropFirst()
    }
    private var state: String {
        switch n.kind {
        case .scrobbled: return "scrobbled"
        case .nowPlaying: return "now playing"
        case .duplicate: return "already there"
        case .tooShort: return "skipped"
        case .ignored, .failed: return "not taken"
        case .queued: return "waiting"
        }
    }
}

// Not connected yet: what it does, and one button.
private struct ConnectBlock: View {
    private var account: LFMAccount { LFMAccount.shared }
    var body: some View {
        VStack(alignment: .leading, spacing: S.inner) {
            Text("connect").font(.zuneLower(size: WP.pt(42.667))).foregroundStyle(.white)
            Text("Scrobble what you play in Apple Music: live while the app is open, and caught up from your library's play counts when it opens again.")
                .font(.zune(size: WP.pt(20))).foregroundStyle(Z.subtle).fixedSize(horizontal: false, vertical: true)
            Button { account.connect() } label: {
                Text(account.busy ? "connecting…" : account.state == .waiting ? "finish in safari, then come back" : "connect last.fm")
                    // (The word button standing alone: 20 pt, 48 high, 24 at the sides, as "send now".)
                    .font(.zune(size: WP.pt(20))).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.horizontal, 24).frame(minHeight: 48)
            }
            .buttonStyle(Tilt())
            .wpButton()
            if let p = account.problem { Text(p).font(.zune(size: WP.pt(18))).foregroundStyle(Z.subtle).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.horizontal, S.margin)
        // Folded its words end short of Back's box, as WaitingNote's do (stills of 9747637, scrobble-connect: "live wh").
        .clearOfBox()
    }
}

struct ScrobbleSettingsPage: View {
    @Environment(\.pageWidth) private var pageWidth
    @Environment(\.w8Section) private var w8
    @Bindable private var sc = Scrobbler.shared
    private var account: LFMAccount { LFMAccount.shared }
    @State private var howAll = false
    // A setting's name and the line under it: PhoneTextNormalStyle and PhoneTextSmallStyle, 20 px and 18.667 (they were 17 and
    // 15 in every posture); open flat as they were.
    private var name: Font { w8 ? .zune(.body) : .zune(size: WP.pt(20)) }
    private var under: Font { w8 ? .zune(.subheadline) : .zune(size: WP.pt(18)) }
    var body: some View {
        VStack(alignment: .leading, spacing: S.section) {
            // (Not set up / not connected are said once, on the log page: open flat both panes show at once.)
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: "scrobbler", restatesHub: true)
                // Off while not connected, as the Start tile says (run 136 gate: "On" here beside "scrobbling off" there).
                Toggle(isOn: Binding(get: { sc.enabled && account.signedIn }, set: { sc.enabled = $0 })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Scrobble Apple Music").font(name).foregroundStyle(.white)
                        Text("Live while open, caught up from your library").font(under).foregroundStyle(Z.subtle)
                    }
                }
                .toggleStyle(WPToggle(aim: "toggle"))
                .disabled(!account.signedIn)
                .modifier(FilmAim(name: "toggle"))
                .clearOfStrip()
            }
            .padding(.horizontal, S.margin)
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: "account")
                row(title: "Last.fm", value: accountLine) {
                    switch account.state {
                    case .signedIn: Button("disconnect") { account.signOut(byHim: true) }
                    case .signedOut, .waiting: EmptyView()
                    case .noSecret: EmptyView()
                    }
                }
                row(title: "Apple Music", value: libraryLine) {
                    if account.signedIn, !libraryOK {
                        if Scrobbler.shared.library == .denied || Scrobbler.shared.library == .restricted {
                            #if canImport(UIKit)
                            Button("settings") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
                            #endif
                        } else { Button("allow") { Scrobbler.shared.askLibrary() } }
                    }
                }
            }
            .padding(.horizontal, S.margin)
            // One name per artist, as Last.fm lists them (LFMNames.swift), and the way back: off, every play is under the
            // name it was sent with again, and stays so. While the file is made to follow, the row says so; a press then is
            // taken as his say at once (the switch shows it) and carried out after what is under way.
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: "history")
                Toggle(isOn: Binding(get: { HistorySync.shared.namesOn }, set: { HistorySync.shared.setNames(on: $0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Combine artist spellings").font(.zune(.body)).foregroundStyle(.white)
                        Text(namesLine).font(.zune(.subheadline)).foregroundStyle(Z.subtle)
                    }
                }
                .toggleStyle(WPToggle())
            }
            .padding(.horizontal, S.margin)
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: "how it works")
                // Folded a few lines and the rest behind "more" (run 157 early review: six paragraphs read as a wall); upright
                // and open flat there is half a page for it (12-23: settings stood half empty under a "more").
                let how = [
                    "A song counts once it has played half its length or four minutes, whichever comes first, and it is longer than 30 seconds.",
                    "While the app is closed, iOS doesn't let it listen. When it opens again, or refreshes in the background, it reads your library's play counts and scrobbles what played, timed from when each song last played.",
                    "While it's closed, a song only counts once it plays to the end: one you skip after half way isn't scrobbled, and Last.fm isn't told what's playing now.",
                    "Songs played outside your library, like radio, can only be scrobbled while the app is open.",
                    "Background refresh needs Background App Refresh on, and Low Power Mode off. Otherwise what played is sent the next time you open it.",
                    "Before sending, it checks what Last.fm already has at that time, so nothing is counted twice if another app scrobbles too.",
                ]
                if pageWidth >= 560 || w8 {
                    VStack(alignment: .leading, spacing: S.gap) {
                        ForEach(how, id: \.self) { Text($0).font(name).foregroundStyle(Z.subtle).fixedSize(horizontal: false, vertical: true) }
                    }
                } else {
                    // The first paragraph whole, then "more" for the rest: three lines of it ended "30 seconds…." (stills
                    // of 9747637, scrobble-settings folded).
                    VStack(alignment: .leading, spacing: S.gap) {
                        ForEach(howAll ? how : Array(how.prefix(1)), id: \.self) { Text($0).font(name).foregroundStyle(.white.opacity(0.9)).fixedSize(horizontal: false, vertical: true) }
                        Button { withAnimation(.linear(duration: W8.fadeIn)) { howAll.toggle() } } label: {
                            Text(howAll ? "less" : "more").font(.zune(size: WP.pt(18))).foregroundStyle(.white).frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
                        }
                    }
                }
            }
            .padding(.horizontal, S.margin)
        }
        .buttonStyle(Tilt())
    }
    private var namesLine: String {
        let h = HistorySync.shared
        if h.namesWorking { return h.namesOn ? "Combining spellings…" : "Separating spellings…" }
        if h.namesOn, h.namesAwaited { return "Not combined yet. It will be the next time you open the app." }
        return h.namesOn ? "Different spellings of an artist count as one, as on Last.fm" : "Each spelling counts as its own artist"
    }
    private var libraryOK: Bool { LastFM.shared.mock ? account.signedIn : Scrobbler.shared.library == .authorized }
    private var accountLine: String {
        switch account.state {
        case .noSecret: return "Not set up"
        case .signedOut: return "Not connected"
        case .waiting: return "Waiting for your approval"
        case .signedIn(let n): return "Connected as \(n)"
        }
    }
    private var libraryLine: String {
        if libraryOK { return "Allowed" }
        switch Scrobbler.shared.library {
        case .denied, .restricted: return "Off in Settings"
        default: return "Not asked yet"
        }
    }
    private func row<B: View>(title: String, value: String, @ViewBuilder button: () -> B) -> some View {
        HStack(spacing: S.gap) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(name).foregroundStyle(.white)
                Text(value).font(under).foregroundStyle(Z.subtle)
            }
            Spacer(minLength: 0)
            button()
                .font(.zune(.subheadline)).foregroundStyle(.white)
                .padding(.horizontal, 16).frame(minHeight: 44)
                .wpButton()
        }
        .padding(.vertical, 4)
    }
}
