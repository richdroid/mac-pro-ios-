import SwiftUI

// A friend's page (warden #71; function-audit F2 and power 7): a WP pivot under their name: what they've played lately
// (now first), their artists this week, and the two of you (a tasteometer worked out on the phone from both top-artist
// lists, the artists you share). Opened from friends' rows; their songs and artists open as his own pages do.
struct FriendPage: View {
    let user: String
    @State private var page = 0
    @State private var recent: [Scrobble] = []
    @State private var week: [Entry] = []
    @State private var score: Double?
    @State private var both: [String] = []
    @State private var loaded = false
    // Which of its questions Last.fm didn't answer: that is said, never "nothing played" of a friend who may be playing.
    @State private var away: (lately: Bool, week: Bool, two: Bool) = (false, false, false)
    private var gone: String { Net.shared.online ? "Last.fm isn't answering. Pull down to ask again." : "You're offline." }
    var body: some View {
        HubPivot(title: user.lowercased(), page: $page, panels: [
            Panel(0, "lately") { lately },
            Panel(1, "this week") { list(week) },
            Panel(2, "you two") { youTwo },
        ])
        .environment(\.hubName, "friends")
        // The hubs' ground as every hub has it. The extra dim (0.3 over a wash already 0.58 to 0.7) made the page flat
        // black (stills of 9747637, friend).
        .background { Backdrop(ref: Ground.hubs.pick?.ref) }
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: user) { await load() }
        .onReceive(NotificationCenter.default.publisher(for: PullRefresh.name)) { _ in Task { await load() } }
    }
    @ViewBuilder private var lately: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if recent.isEmpty { if loaded { note(away.lately ? gone : "Nothing played lately.") } else { WPDots() } }
            ForEach(Array(recent.enumerated()), id: \.element.id) { i, s in
                Opens(route: .track(s), seed: s.art) {
                    // When, as his own history says it: the time today, the day before that.
                    PlayedRow(title: s.title, line: s.artist, mark: s.nowPlaying ? "now" : s.date.map(Self.said), markTint: s.nowPlaying ? S.accent.mix(with: .white, by: 0.3) : Z.subtle, high: i < 3) {
                        ArtView(s.art, px: 156, corner: 0)
                    }
                }
            }
        }
        .padding(.horizontal, S.margin)
    }
    @ViewBuilder private func list(_ items: [Entry]) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if items.isEmpty { if loaded { note(away.week ? gone : "No plays this week.") } else { WPDots() } }
            ForEach(items) { e in EntryRow(e: e, context: "friend", peak: items.first?.plays) }
        }
        .padding(.horizontal, S.margin)
    }
    @ViewBuilder private var youTwo: some View {
        VStack(alignment: .leading, spacing: S.section) {
            if let score {
                VStack(alignment: .leading, spacing: 2) {
                    Text(TasteMatch.word(score)).font(.zuneLower(size: 72)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                    Text("how alike your listening is").font(.zune(size: 20)).foregroundStyle(S.soft)
                }
                if !both.isEmpty {
                    VStack(alignment: .leading, spacing: S.head) {
                        SectionHead(text: "you both play")
                        ForEach(both, id: \.self) { a in
                            Opens(route: .artist(a)) {
                                Text(a.lowercased()).font(.zune(size: S.large, .light)).foregroundStyle(.white).lineLimit(1).fliesName(a.lowercased(), size: S.large)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4).contentShape(Rectangle())
                            }
                        }
                    }
                }
            } else if loaded { note(away.two ? gone : "Not enough plays to compare yet.") } else { WPDots() }
        }
        .padding(.horizontal, S.margin)
    }
    private static func said(_ d: Date) -> String {
        Calendar.current.isDate(d, inSameDayAs: Clock.now) ? d.formatted(date: .omitted, time: .shortened).plainSpaces : dayName(d)
    }
    private func note(_ t: String) -> some View { Text(t).font(.zune(size: 20)).foregroundStyle(S.soft).fixedSize(horizontal: false, vertical: true).clearOfStrip() }

    private func load() async {
        func artists(_ j: J?) -> [(String, Int)] { (j?["topartists"]["artist"].array ?? []).map { ($0["name"].text, $0["playcount"].int ?? 0) }.filter { !$0.0.isEmpty } }
        async let r = try? LastFM.shared.call("user.getrecenttracks", ["user": user, "limit": "30"], fresh: 120)
        async let w = try? LastFM.shared.call("user.gettopartists", ["user": user, "period": "7day", "limit": "30"], fresh: 1800)
        async let theirs = try? LastFM.shared.call("user.gettopartists", ["user": user, "period": "overall", "limit": "100"], fresh: 86400)
        async let mine = try? LastFM.shared.call("user.gettopartists", ["period": "overall", "limit": "100"], fresh: 86400)
        let (jr, jw, jt, jm) = await (r, w, theirs, mine)
        away = (jr == nil, jw == nil, jt == nil || jm == nil)
        let songs: [Scrobble] = (jr?["recenttracks"]["track"].array ?? []).compactMap { t in
            let title = t["name"].text, artist = t["artist"]["#text"].string ?? t["artist"]["name"].text
            guard !title.isEmpty else { return nil }
            let now = t["@attr"]["nowplaying"].string == "true"
            return Scrobble(id: "friend|\(user)|\(title)|\(t["date"]["uts"].int ?? 0)", title: title, artist: artist, album: t["album"]["#text"].text,
                            image: Scrobble.bestImage(t["image"]), date: t["date"]["uts"].int.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                            nowPlaying: now, loved: false, url: nil)
        }
        var wk = artists(jw).enumerated().map { i, a in Entry(kind: .artists, artist: a.0, album: "", track: "", plays: a.1, image: nil, rank: i + 1) }
        // Their artists with art: his own cover for an artist he plays too (Last.fm no longer serves artist images).
        for i in wk.indices { if let c = await HistoryDB.reader.cover(of: wk[i].artist) { wk[i] = wk[i].with(album: c.album, image: c.url) } }
        let a = artists(jm), b = artists(jt)
        let s: Double? = a.isEmpty || b.isEmpty ? nil : TasteMatch.score(a, b)
        let x = TasteMatch.shared(a, b)
        if TurnState.shared.quiet {
            withAnimation(.linear(duration: W8.fadeIn)) { recent = songs; week = wk; score = s; both = x; loaded = true }
        } else { recent = songs; week = wk; score = s; both = x; loaded = true }
        PushTurn.shared.pageReady()
    }
}
