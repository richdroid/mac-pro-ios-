import SwiftUI

// Discover: artists like the ones he plays most (the last three months, and his canon), that he's played little or never,
// each with why ("Because you play X and Y"); and a song of each to try. Asked of Last.fm once a day and kept, so it
// opens at once; every artist and song opens its page, and Apple Music is one tap away.
struct Rec: Codable, Hashable, Identifiable, Sendable {
    var id: String { name.lowercased() }
    let name: String
    let because: [String]
    let score: Double
    var plays: Int
    var album: String = ""
    var image: String?
    var track: String?
    var trackListeners: Int?
    // Why it's here when it isn't "because you play": who of his friends plays it.
    var via: String? = nil
}

@MainActor @Observable final class DiscoverModel {
    static let shared = DiscoverModel()
    private(set) var recs: [Rec] = []
    private(set) var day = 0
    private(set) var working = false
    // The last try found nothing (Last.fm didn't answer): said so, with a way to try again, not a record turning for ever.
    private(set) var failed = false
    private var file: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(LastFM.shared.mock ? "discover-mock.json" : "discover.json") }
    // What his friends play that he doesn't (Richard, 12-22: "recommendations and stuff, like things our friends are
    // listening to"): each friend's month (user.getTopArtists, 1month) and what they're on now, weighted by rank and by how
    // many of them play it, kept to artists he has played twice at most; the reason line names who.
    private(set) var friendRecs: [Rec] = []
    @ObservationIgnored private var friendDay = 0
    @ObservationIgnored private var friendWorking = false
    func friendsAppear() {
        guard !friendWorking, friendDay != LocalDay.today || friendRecs.isEmpty else { return }
        friendWorking = true
        Task { await friendWork(); friendWorking = false }
    }
    static func friendsLine(_ f: [String]) -> String {
        switch f.count {
        case 0: return ""
        case 1: return "\(f[0]) plays them"
        case 2: return "\(f[0]) and \(f[1]) play them"
        default: return "\(f[0]), \(f[1]) and \(f.count - 2) more play them"
        }
    }
    private func friendWork() async {
        await Friends.shared.load()
        let heard = Friends.shared.heard
        guard !heard.isEmpty else { return }
        var who: [String: (name: String, friends: [String], score: Double)] = [:]
        func add(_ name: String, _ friend: String, _ w: Double) {
            guard !name.isEmpty else { return }
            var cur = who[name.lowercased()] ?? (name, [], 0)
            if !cur.friends.contains(friend) { cur.friends.append(friend) }
            cur.score += w
            who[name.lowercased()] = cur
        }
        // The most recently active first: the ones listening now lead.
        for f in heard.prefix(12) {
            add(f.artist, f.name, f.now ? 1.5 : 0.75)
            guard let j = try? await LastFM.shared.call("user.gettopartists", ["user": f.name, "period": "1month", "limit": "15"], fresh: 86400, lane: .background) else { continue }
            for (k, a) in j["topartists"]["artist"].array.enumerated() { add(a["name"].text, f.name, 0.5 + 1.0 / Double(k + 1)) }
        }
        // Shared between friends counts more than one friend's heavy rotation.
        let ranked = who.values.map { ($0.name, $0.friends, $0.score * (1 + 0.5 * Double($0.friends.count - 1))) }.sorted { $0.2 > $1.2 }.prefix(40)
        let counts = await HistoryDB.reader.playsOf(artists: ranked.map(\.0))
        var list: [Rec] = ranked.compactMap { c in
            let n = counts[c.0.lowercased()] ?? 0
            guard n <= 2 else { return nil }
            return Rec(name: c.0, because: [], score: c.2, plays: n, via: Self.friendsLine(c.1))
        }
        list = Array(list.prefix(10))
        guard !list.isEmpty else { return }
        withAnimation(.smooth) { friendRecs = list }
        for i in list.indices {
            let r = await ArtistArt.ref(list[i].name)
            list[i].album = r.album; list[i].image = r.url
            friendRecs = list
        }
        friendDay = LocalDay.today
    }
    private init() {
        if !UserDefaults.standard.bool(forKey: "fresh"), !UserDefaults.standard.bool(forKey: "mockDown"), let d = try? Data(contentsOf: file), let o = try? JSONDecoder().decode([Rec].self, from: d) {
            recs = o
            day = UserDefaults.standard.integer(forKey: LastFM.shared.mock ? "discover.day.mock" : "discover.day")
        }
    }
    func appear() {
        guard !working, day != LocalDay.today || recs.isEmpty else { return }
        guard HistorySync.shared.complete || HistorySync.shared.coveredFrom < Int(Clock.now.timeIntervalSince1970) - 90 * 86400 else { return }
        working = true
        failed = false
        Task { await work(); working = false; failed = recs.isEmpty }
    }
    private func work() async {
        let db = HistoryDB.reader
        let now = Int(Clock.now.timeIntervalSince1970) + 1
        // Seeds: the twelve he's played most in three months, weighted by how much.
        let seeds = await db.top(.artists, from: now - 90 * 86400, to: now, limit: 12, median: 215)
        guard !seeds.isEmpty else { return }
        var score: [String: (name: String, s: Double, because: [(String, Double)])] = [:]
        let seedNames = Set(seeds.map { $0.artist.lowercased() })
        for seed in seeds {
            guard let j = try? await LastFM.shared.call("artist.getsimilar", ["artist": seed.artist, "limit": "30", "autocorrect": "1"], fresh: 86400, lane: .background) else { continue }
            let w = sqrt(Double(seed.plays))
            for a in j["similarartists"]["artist"].array {
                let name = a["name"].text, m = Double(a["match"].text) ?? 0
                guard !name.isEmpty, !seedNames.contains(name.lowercased()) else { continue }
                var cur = score[name.lowercased()] ?? (name, 0, [])
                cur.s += m * w
                cur.because.append((seed.artist, m * w))
                score[name.lowercased()] = cur
            }
        }
        let ranked = score.values.sorted { $0.s > $1.s }.prefix(60)
        let counts = await db.playsOf(artists: ranked.map(\.name))
        // Played little or never: ten plays at most.
        var list: [Rec] = ranked.compactMap { c in
            let n = counts[c.name.lowercased()] ?? 0
            guard n <= 10 else { return nil }
            return Rec(name: c.name, because: c.because.sorted { $0.1 > $1.1 }.prefix(2).map(\.0), score: c.s, plays: n)
        }
        list = Array(list.prefix(16))
        withAnimation(.smooth) { recs = list }
        // Then their covers and a song of each to try, as they come.
        for i in list.indices {
            let r = await ArtistArt.ref(list[i].name)
            list[i].album = r.album; list[i].image = r.url
            if let j = try? await LastFM.shared.call("artist.gettoptracks", ["artist": list[i].name, "limit": "3", "autocorrect": "1"], fresh: 86400, lane: .background) {
                let tracks = j["toptracks"]["track"].array
                let mine = await db.playsOf(artist: list[i].name, tracks: tracks.map { $0["name"].text })
                if let t = tracks.first(where: { (mine[$0["name"].text.lowercased()] ?? 0) == 0 }) ?? tracks.first {
                    list[i].track = t["name"].text; list[i].trackListeners = t["listeners"].int
                }
            }
            recs = list
        }
        // Nothing found (Last.fm gone) isn't kept as today's list.
        guard !list.isEmpty else { return }
        day = LocalDay.today
        UserDefaults.standard.set(day, forKey: LastFM.shared.mock ? "discover.day.mock" : "discover.day")
        if let d = try? JSONEncoder().encode(list) { try? d.write(to: file, options: .atomic) }
    }
}

// Discover's pages, laid out by DiscoverHub (LFMRediscover.swift): who to hear next, and songs to try.
enum DiscoverParts {
    struct ForYou: View {
        private var m: DiscoverModel { DiscoverModel.shared }
    var body: some View {
            // Claude's picks, when there are any, are the list: each with its cover and how it sounds beside his artist (one
            // list for one question, not a text list over the covered one; run 48 gate, blocker 6).
            if let picks = Taste.shared.on ? Taste.shared.kept.discovery?.data : nil, !picks.isEmpty {
                VStack(alignment: .leading, spacing: S.head) {
                    SectionHead(text: "artists for you", restatesHub: true)
                    VStack(spacing: S.figures) {
                        ForEach(picks, id: \.self) { p in
                            let r = m.recs.first { $0.id == p.artist.lowercased() }
                            ArtistRec(r: Rec(name: p.artist, because: [p.like], score: 0, plays: 0, album: r?.album ?? "", image: r?.image), say: false, why: p.why)
                        }
                    }
                    // Five picks were the whole page, its lower half empty upright (run 179 review, #4): Last.fm's own
                    // neighbours of his artists follow, each with its reason, then what his friends play.
                    let named = Set(picks.map { $0.artist.lowercased() })
                    let more = m.recs.filter { !named.contains($0.id) }.prefix(6)
                    if !more.isEmpty {
                        SectionHead(text: "more like yours").padding(.top, S.inner)
                        VStack(spacing: S.figures) { ForEach(Array(more)) { r in ArtistRec(r: r, say: false) } }
                    }
                    FriendsPart()
                }
                .padding(.horizontal, S.margin)
            } else if m.recs.isEmpty && m.failed {
                VStack(spacing: S.inner) {
                    Text("Last.fm isn't answering, so there's nothing to suggest yet.").font(.zune(.body)).foregroundStyle(.white).multilineTextAlignment(.center)
                    Button("Try again") { m.appear() }
                        .font(.zune(.body)).foregroundStyle(.white)
                        .padding(.horizontal, 18).frame(minHeight: 44)
                        .wpButton()
                }
                .frame(maxWidth: .infinity).padding(.vertical, S.section).padding(.horizontal, S.inner)
                .background(.white.opacity(0.08), in: Rectangle())
                .padding(.horizontal, S.margin)
            } else if m.recs.isEmpty {
                // The first time only: a record turning on glass while the first list is found.
                VStack(spacing: S.inner) {
                    Image(systemName: "opticaldisc").resizable().scaledToFit().foregroundStyle(.white.opacity(0.4))
                        .frame(width: 72).symbolEffect(.rotate, options: .repeating)
                    Text(HistorySync.shared.complete || m.working ? "Finding artists like yours" : "Ready once your history is read")
                        .font(.zune(.body)).foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity).padding(.vertical, S.section)
                .padding(.horizontal, S.margin)
            } else {
                VStack(alignment: .leading, spacing: S.head) {
                    SectionHead(text: "artists for you", restatesHub: true)
                    let mixed = m.recs.contains { $0.plays > 0 }
                    VStack(spacing: S.figures) { ForEach(m.recs) { r in ArtistRec(r: r, say: mixed) } }
                    FriendsPart()
                }
                .padding(.horizontal, S.margin)
            }
        }
    }

    // The first few of what his friends play that he hardly does, under his own recommendations (the friends page has all).
    struct FriendsPart: View {
        private var m: DiscoverModel { DiscoverModel.shared }
        var body: some View {
            VStack(alignment: .leading, spacing: S.head) {
                Color.clear.frame(height: 0)
                if !m.friendRecs.isEmpty {
                    SectionHead(text: "your friends play").padding(.top, S.inner)
                    VStack(spacing: S.figures) { ForEach(Array(m.friendRecs.prefix(4))) { r in ArtistRec(r: r, say: false) } }
                }
            }
            .task { m.friendsAppear() }
        }
    }

    // Discover's fourth page (WP's pivot holds four): artists his friends play that he hardly does, each with who plays them.
    struct FromFriends: View {
        private var m: DiscoverModel { DiscoverModel.shared }
        private var friends: Friends { Friends.shared }
        var body: some View {
            VStack(alignment: .leading, spacing: S.head) {
                if m.friendRecs.isEmpty {
                    Text(friends.heard.isEmpty ? "What the friends you follow on Last.fm play shows here." : "Reading what your friends play")
                        .font(.zune(.title3, .light)).foregroundStyle(Z.subtle)
                } else {
                    SectionHead(text: "your friends play")
                    VStack(spacing: S.figures) { ForEach(m.friendRecs) { r in ArtistRec(r: r, say: false) } }
                }
            }
            .padding(.horizontal, S.margin)
            .task { m.friendsAppear() }
        }
    }

    struct Songs: View {
        private var m: DiscoverModel { DiscoverModel.shared }
        private var re: RediscoverModel { RediscoverModel.shared }
        var body: some View {
            VStack(alignment: .leading, spacing: S.section) {
                // Nothing to show and Last.fm away: say so, as the other columns do, never a bare header (run 144 whole-app
                // review, blocker 6: discover-down-open's "songs" empty).
                if m.recs.allSatisfy({ $0.track == nil }), re.likeFavourites.isEmpty {
                    TroubleNote(nothing: true).padding(.horizontal, S.margin).opacity(Store.shared.trouble ? 1 : 0)
                }
                Tries()
                if !re.likeFavourites.isEmpty {
                    VStack(alignment: .leading, spacing: S.head) {
                        SectionHead(text: "like your favourites")
                        VStack(spacing: 0) {
                            ForEach(re.likeFavourites) { e in
                                VStack(alignment: .leading, spacing: 0) {
                                    EntryRow(e: e, showRank: false, context: "likefav", trailing: "new")
                                    if let b = e.because { Text("because you play \(b)").font(.zune(size: 17)).foregroundStyle(Z.subtle).lineLimit(1).padding(.leading, 60 + S.gap).padding(.bottom, 6) }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, S.margin)
                }
            }
        }
    }
    private struct Tries: View {
        private var m: DiscoverModel { DiscoverModel.shared }
    var body: some View {
            let list = m.recs.filter { $0.track != nil }
            if !list.isEmpty {
                VStack(alignment: .leading, spacing: S.head) {
                    SectionHead(text: "songs to try", restatesHub: true)
                    VStack(spacing: 0) { ForEach(list) { r in TrackRec(r: r) } }
                }
                .padding(.horizontal, S.margin)
            }
        }
    }
}

struct ArtistRec: View {
    let r: Rec
    // Said only when it tells one from another: on a page where every artist is new it's the same words on every card.
    var say = true
    // How it sounds beside his artist, in a few words (Claude's picks).
    var why: String? = nil
    var body: some View {
        // The way out sits under the words, in line with them: beside them it squeezed the reason to a sliver folded.
        VStack(alignment: .leading, spacing: S.gap) {
            Opens(route: .artist(r.name), zoom: "rec|\(r.id)") {
                HStack(spacing: S.inner) {
                    ArtView(ArtRef(artist: r.name, album: r.album, url: r.image), px: 300, corner: 10).frame(width: 84).zoomSource("rec|\(r.id)")
                    // WP's two-line item (fidelity-audit-1214 F2/F26): the name light and large, one subtle line under it,
                    // no bold, never four lines; Claude's few words when there are some, else why it's here.
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.name).font(.zune(size: 30, .light)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8).fliesName(r.name)
                        Text(why.flatMap { $0.isEmpty ? nil : $0 } ?? r.via.flatMap { $0.isEmpty ? nil : $0 } ?? "because you play \(r.because.joined(separator: " and "))")
                            .font(.zune(size: 19)).foregroundStyle(Z.subtle).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .card()
        .accessibilityElement(children: .contain)
    }
}

struct TrackRec: View {
    @Environment(\.w8Section) private var w8
    let r: Rec
    var body: some View {
        let s = Scrobble.song(artist: r.name, title: r.track ?? "", album: r.album, image: r.image)
        HStack(spacing: S.gap) {
            Opens(route: .track(s), zoom: "try|\(s.id)") {
                HStack(spacing: S.gap) {
                    ArtView(s.art, px: 156, corner: 0).frame(width: ListItem.art(w8)).zoomSource("try|\(s.id)")
                    VStack(alignment: .leading, spacing: S.pair / 2) {
                        Text(s.title).font(ListItem.title(w8)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.85).fliesName(s.title, size: w8 ? 22 : 30)
                        Text(s.artist).font(ListItem.line(w8)).foregroundStyle(Z.subtle).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }
            // Apple Music is in the row's hold menu ("play in apple music"), not a lone glyph at its end (run 140 review).
        }
        .padding(.vertical, S.row / 2)
    }
}

// Straight to Apple Music: the artist or song itself when Apple's store has it, else a search there.
struct AppleMusicButton: View {
    let what: AppleMusic.What
    let artist: String
    var title = ""
    @Environment(\.openURL) private var openURL
    var body: some View {
        Button { Task { openURL(await AppleMusic.shared.link(what, artist: artist, title: title)) } } label: {
            // Says where it goes: Apple's mark and "Music", not a bare note in a circle (review 2026-11-14, item 18).
            // Still says where it goes (Apple's mark and "Music"), but as a quiet word at the row's end, not a pane of
            // glass on every row (gate 1: ten identical pills were the least Zune thing on screen).
            // One small glyph at the row's right (fable-audit-1209 fix 11: "Music" beside Apple's mark on every row was iOS
            // inside a Windows page).
            Image(systemName: "apple.logo")
                .font(.system(size: 15)).foregroundStyle(.white.opacity(0.75)).fixedSize()
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(Press())
        .accessibilityLabel("Open in Apple Music")
    }
}
