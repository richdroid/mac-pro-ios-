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
            Text("not set up").font(.zuneLower(size: 54)).tracking(-1).foregroundStyle(.white)
            // Plain words for him, never the build's (run 172 review: "in this copy of the app"; run 173: "build", "key").
            // Only a build signed without Last.fm's secret shows it (CI's); his signed builds have it.
            Text("Rotation can't send your plays to Last.fm yet, so nothing goes from this phone. Your history still comes in from Last.fm as always.")
                .font(.zune(.body)).foregroundStyle(Z.subtle).fixedSize(horizontal: false, vertical: true)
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
                    (sc.lastCatchUp.map { $0.formatted(date: .omitted, time: .shortened).plainSpaces } ?? "–", "library checked"),
                ]).padding(.horizontal, S.margin)
                if !sc.enabled {
                    Text("Scrobbling is off. Turn it on in settings.").font(.zune(.body)).foregroundStyle(Z.subtle).padding(.horizontal, S.margin)
                }
                if let l = sc.live { LiveSong(l: l).padding(.horizontal, S.margin) }
                if !sc.queue.isEmpty { WaitingList().padding(.horizontal, S.margin) }
            }
            // Only what was really sent: never ticks under "waiting" or "connect" (gate 1, item 12).
            if account.signedIn, !sc.log.isEmpty {
                VStack(alignment: .leading, spacing: S.head) {
                    SectionHead(text: "latest")
                    LazyVStack(spacing: 0) { ForEach(sc.log.prefix(150)) { n in LogRow(n: n) } }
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
            Text(why(now)).font(.zune(size: 20)).foregroundStyle(Z.subtle).fixedSize(horizontal: false, vertical: true)
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(list.prefix(50), id: \.self) { p in
                    HStack(alignment: .firstTextBaseline, spacing: S.gap) {
                        Text(Date(timeIntervalSince1970: TimeInterval(p.started)).formatted(date: .omitted, time: .shortened).plainSpaces)
                            .font(.zune(.subheadline)).monospacedDigit().foregroundStyle(Z.subtle).lineLimit(1).frame(width: 66, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.title).font(.zune(size: 25.333, .light)).foregroundStyle(.white).lineLimit(1)
                            Text(p.artist + ((p.notBefore ?? 0) > now ? " · tomorrow" : "")).font(.zune(size: 18.667)).foregroundStyle(Z.subtle).lineLimit(1)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            Button {
                sending = true
                Task { await sc.sendNow(); sending = false }
            } label: {
                Text(sending ? "sending…" : "send now").font(.zune(size: 20)).foregroundStyle(.white)
                    .padding(.horizontal, 24).frame(height: 48).wpButton()
            }
            .buttonStyle(Press())
            .disabled(sending || !(sc.ready || LastFM.shared.mock))
        }
    }
    private func why(_ now: Int) -> String {
        if !sc.enabled { return "Scrobbling is off: these go when it's on again." }
        if !sc.ready, !LastFM.shared.mock { return "Not connected to Last.fm: these go once you connect." }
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
                Text("listening").font(.zune(size: 18)).foregroundStyle(Z.subtle)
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

private struct LogRow: View {
    let n: ScrobbleNote
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: S.gap) {
            Text(Date(timeIntervalSince1970: n.played).formatted(date: .omitted, time: .shortened).plainSpaces)
                .font(.zune(.subheadline)).monospacedDigit().foregroundStyle(Z.subtle).frame(width: 66, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                // Two lines before a name is cut (run 172 review: open flat "Open Wat…" beside "now playing").
                Text(n.title).font(.zune(size: 25.333, .light)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.9)
                    .fixedSize(horizontal: false, vertical: true)
                Text(n.artist + (n.how == "caught up" ? " · caught up" : "")).font(.zune(.subheadline)).foregroundStyle(Z.subtle).lineLimit(1)
                if let d = n.detail, n.kind != .duplicate { Text(d).font(.zune(.footnote)).foregroundStyle(.white.opacity(0.45)).lineLimit(1) }
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            mark.fixedSize()
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
    @ViewBuilder private var mark: some View {
        switch n.kind {
        // Words, lowercase, WP's subtle 18.667 (fidelity-audit-1214 F3/F18: no tracked capitals, no SF glyphs); scrobbled
        // in the accent.
        case .scrobbled: Text("scrobbled").font(.zune(size: 18.667)).foregroundStyle(Z.accent)
        case .nowPlaying: Text("now playing").font(.zune(size: 18.667)).foregroundStyle(.white.opacity(0.8))
        case .duplicate: Text("already there").font(.zune(size: 18.667)).foregroundStyle(Z.subtle)
        case .tooShort: Text("skipped").font(.zune(size: 18.667)).foregroundStyle(Z.subtle)
        case .ignored, .failed: Text("not taken").font(.zune(size: 18.667)).foregroundStyle(Z.subtle)
        case .queued: Text("waiting").font(.zune(size: 18.667)).foregroundStyle(Z.subtle)
        }
    }
}

// Not connected yet: what it does, and one button.
private struct ConnectBlock: View {
    private var account: LFMAccount { LFMAccount.shared }
    var body: some View {
        VStack(alignment: .leading, spacing: S.inner) {
            Text("connect").font(.zuneLower(size: 54)).tracking(-1).foregroundStyle(.white)
            Text("Scrobble what you play in Apple Music: live while the app is open, and caught up from your library's play counts when it opens again.")
                .font(.zune(.body)).foregroundStyle(Z.subtle).fixedSize(horizontal: false, vertical: true)
            Button { account.connect() } label: {
                Text(account.busy ? "connecting…" : account.state == .waiting ? "Finish in Safari, then come back" : "Connect Last.fm")
                    .font(.zune(.body)).foregroundStyle(.white)
                    .padding(.horizontal, 20).frame(minHeight: 44)
            }
            .buttonStyle(Tilt())
            .wpButton()
            if let p = account.problem { Text(p).font(.zune(.subheadline)).foregroundStyle(Z.subtle) }
        }
        .padding(.horizontal, S.margin)
    }
}

struct ScrobbleSettingsPage: View {
    @Bindable private var sc = Scrobbler.shared
    private var account: LFMAccount { LFMAccount.shared }
    var body: some View {
        VStack(alignment: .leading, spacing: S.section) {
            // (Not set up / not connected are said once, on the log page: open flat both panes show at once.)
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: "scrobbler", restatesHub: true)
                // Off while not connected, as the Start tile says (run 136 gate: "On" here beside "scrobbling off" there).
                Toggle(isOn: Binding(get: { sc.enabled && account.signedIn }, set: { sc.enabled = $0 })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Scrobble Apple Music").font(.zune(.body)).foregroundStyle(.white)
                        Text("Live while open, caught up from your library").font(.zune(.subheadline)).foregroundStyle(Z.subtle)
                    }
                }
                .toggleStyle(WPToggle())
                .disabled(!account.signedIn)
                .clearOfStrip()
            }
            .padding(.horizontal, S.margin)
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: "account")
                row(title: "Last.fm", value: accountLine) {
                    switch account.state {
                    case .signedIn: Button("Disconnect") { account.signOut() }
                    case .signedOut, .waiting: EmptyView()
                    case .noSecret: EmptyView()
                    }
                }
                row(title: "Apple Music", value: libraryLine) {
                    if account.signedIn, !libraryOK {
                        if Scrobbler.shared.library == .denied || Scrobbler.shared.library == .restricted {
                            #if canImport(UIKit)
                            Button("Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
                            #endif
                        } else { Button("Allow") { Scrobbler.shared.askLibrary() } }
                    }
                }
            }
            .padding(.horizontal, S.margin)
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: "how it works")
                // Two lines, the rest behind "more" (run 157 early review: six paragraphs read as a wall).
                MoreText(text: [
                    "A song counts once it has played half its length or four minutes, whichever comes first, and it is longer than 30 seconds.",
                    "While the app is closed, iOS doesn't let it listen. When it opens again, or refreshes in the background, it reads your library's play counts and scrobbles what played, timed from when each song last played.",
                    "While it's closed, a song only counts once it plays to the end: one you skip after half way isn't scrobbled, and Last.fm isn't told what's playing now.",
                    "Songs played outside your library, like radio, can only be scrobbled while the app is open.",
                    "Background refresh needs Background App Refresh on, and Low Power Mode off. Otherwise what played is sent the next time you open it.",
                    "Before sending, it checks what Last.fm already has at that time, so nothing is counted twice if another app scrobbles too.",
                ].joined(separator: "\n\n"))
            }
            .padding(.horizontal, S.margin)
        }
        .buttonStyle(.plain)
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
    private func line(_ t: String) -> some View {
        Text(t).font(.zune(.body)).foregroundStyle(Z.subtle).fixedSize(horizontal: false, vertical: true)
    }
    private func row<B: View>(title: String, value: String, @ViewBuilder button: () -> B) -> some View {
        HStack(spacing: S.gap) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.zune(.body)).foregroundStyle(.white)
                Text(value).font(.zune(.subheadline)).foregroundStyle(Z.subtle)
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
