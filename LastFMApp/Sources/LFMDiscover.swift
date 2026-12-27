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
}

@MainActor @Observable final class DiscoverModel {
    static let shared = DiscoverModel()
    private(set) var recs: [Rec] = []
    private(set) var day = 0
    private(set) var working = false
    // The last try found nothing (Last.fm didn't answer): said so, with a way to try again, not a record turning for ever.
    private(set) var failed = false
    private var file: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(LastFM.shared.mock ? "discover-mock.json" : "discover.json") }
    private init() {
        if !UserDefaults.standard.bool(forKey: "fresh"), !UserDefaults.standard.bool(forKey: "mockDown"), let d = try? Data(contentsOf: file), let o = try? JSONDecoder().decode([Rec].self, from: d) {
            recs = o
            day = UserDefaults.standard.integer(forKey: LastFM.shared.mock ? "discover.day.mock" : "discover.day")
        }
    }
    func appear() {
        guard !working, day != LocalDay.today || recs.isEmpty || failed else { return }
        guard HistorySync.shared.complete || HistorySync.shared.coveredFrom < Int(Clock.now.timeIntervalSince1970) - 90 * 86400 else { return }
        working = true
        failed = false
        // Failed: today's list couldn't be made (Last.fm gone). The last one stays up, and says which day it is from.
        Task { await work(); working = false; failed = day != LocalDay.today }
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
        // Nothing found (Last.fm gone, or gone part way): the last list stays (it was cleared here before the check, so a
        // first look off the network on a new day emptied the page he had).
        guard !list.isEmpty else { return }
        // Covers and songs already found stay with their artists while they are asked again.
        let old = Dictionary(recs.map { ($0.id, $0) }) { a, _ in a }
        for i in list.indices { if let o = old[list[i].id] { list[i].album = o.album; list[i].image = o.image; list[i].track = o.track; list[i].trackListeners = o.trackListeners } }
        // Late data: WinJS's fadeIn when it fills an empty page, in one frame when it replaces a list (it was iOS's spring,
        // `.smooth`, alone among the lists; animation-sources A38/B17, the finisher's note after run 185).
        if recs.isEmpty { withAnimation(.linear(duration: W8.fadeIn)) { recs = list } } else { recs = list }
        // Then their covers and a song of each to try, as they come.
        for i in list.indices {
            let r = await ArtistArt.ref(list[i].name)
            if r.url != nil || list[i].image == nil { list[i].album = r.album; list[i].image = r.url }
            if let j = try? await LastFM.shared.call("artist.gettoptracks", ["artist": list[i].name, "limit": "3", "autocorrect": "1"], fresh: 86400, lane: .background) {
                let tracks = j["toptracks"]["track"].array
                let mine = await db.playsOf(artist: list[i].name, tracks: tracks.map { $0["name"].text })
                if let t = tracks.first(where: { (mine[$0["name"].text.lowercased()] ?? 0) == 0 }) ?? tracks.first {
                    list[i].track = t["name"].text; list[i].trackListeners = t["listeners"].int
                }
            }
            recs = list
        }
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
                    Away()
                    SectionHead(text: "artists for you", restatesHub: true).padding(.bottom, S.row / 2)
                    // (Rows, here and below: the rows in sight and half a screen more with the page, the rest as they are needed.)
                    Rows(picks, id: \.self, name: "discover.picks", spacing: S.figures) { p in
                        let r = m.recs.first { $0.id == p.artist.lowercased() }
                        ArtistRec(r: Rec(name: p.artist, because: [p.like], score: 0, plays: 0, album: r?.album ?? "", image: r?.image), say: false, why: p.why, aim: p == picks.first ? "rec1" : "")
                    }
                    // Five picks were the whole page, its lower half empty upright (run 179 review, #4): Last.fm's own
                    // neighbours of his artists follow, each with its reason, then what his friends play.
                    let named = Set(picks.map { $0.artist.lowercased() })
                    let more = m.recs.filter { !named.contains($0.id) }.prefix(6)
                    if !more.isEmpty {
                        SectionHead(text: "more like yours").padding(.top, S.section - S.head).padding(.bottom, S.row / 2)
                        Rows(Array(more), name: "discover.more", spacing: S.figures) { r in ArtistRec(r: r, say: false) }
                    }
                    FriendsPart()
                    if m.failed, m.recs.isEmpty { FromYourOwn().padding(.top, S.inner) }
                }
                .padding(.horizontal, S.margin)
            } else if m.recs.isEmpty && m.failed {
                VStack(alignment: .leading, spacing: S.section) { Away(); FriendsPart(); FromYourOwn(songs: 12) }
                    .padding(.horizontal, S.margin)
            } else if m.recs.isEmpty {
                // The first time only: said, with WP's dots, and his own to look at meanwhile.
                VStack(alignment: .leading, spacing: S.section) {
                    VStack(alignment: .leading, spacing: S.head) {
                        Text(HistorySync.shared.complete || m.working ? "Finding artists like yours" : "Ready once your history is read")
                            .font(.zune(size: WP.pt(22), .light)).foregroundStyle(Z.subtle)
                        if HistorySync.shared.complete || m.working { WPDots() }
                    }
                    FromYourOwn()
                }
                .padding(.horizontal, S.margin)
            } else {
                VStack(alignment: .leading, spacing: S.head) {
                    Away()
                    SectionHead(text: "artists for you", restatesHub: true).padding(.bottom, S.row / 2)
                    let mixed = m.recs.contains { $0.plays > 0 }
                    Rows(m.recs, name: "discover.recs", spacing: S.figures) { r in ArtistRec(r: r, say: mixed, aim: r.id == m.recs.first?.id ? "rec1" : "") }
                    FriendsPart()
                }
                .padding(.horizontal, S.margin)
            }
        }
    }

    // The first few of what his friends played this week that he never has, under his own (the friends page has all).
    struct FriendsPart: View {
        private var m: FriendPicks { FriendPicks.shared }
        var body: some View {
            VStack(alignment: .leading, spacing: S.head) {
                Color.clear.frame(height: 0)
                if !m.artists.isEmpty {
                    SectionHead(text: "your friends, this week").padding(.top, S.section - S.head * 2)
                    Rows(Array(m.artists.prefix(5)), name: "discover.friends") { p in FriendArtistRow(p: p) }
                }
            }
            .onAppear { m.appear() }
        }
    }

    // Last.fm away and today's list not made: whose it is and which day, over what was kept.
    struct Away: View {
        private var m: DiscoverModel { DiscoverModel.shared }
        var body: some View {
            if m.failed || (Store.shared.trouble && m.day != LocalDay.today) {
                VStack(alignment: .leading, spacing: S.head) {
                    Text((Net.shared.online ? "Last.fm isn't answering." : "You're offline.")
                         + (m.recs.isEmpty || m.day == 0 ? " New ones come when it's back." : " These are from \(dayName(LocalDay.date(m.day)))."))
                        .font(.zune(size: WP.pt(19))).foregroundStyle(Z.subtle).fixedSize(horizontal: false, vertical: true)
                    Button { m.appear() } label: {
                        Text(m.working ? "asking…" : "try again").font(.zune(size: WP.pt(20))).foregroundStyle(.white).padding(.horizontal, 24).frame(height: 48).wpButton()
                    }
                    .buttonStyle(Press())
                    .disabled(m.working)
                }
                .clearOfStrip()
            }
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
                    if m.failed || Store.shared.trouble {
                        // (Under the hub's "for you", which has the note and "try again"; here what the phone itself can offer.)
                        Text("Songs to try come when Last.fm is back.").font(.zune(size: WP.pt(19))).foregroundStyle(Z.subtle).padding(.horizontal, S.margin)
                        FromYourOwn(songs: 12).padding(.horizontal, S.margin)
                    }
                }
                Tries()
                if !re.likeFavourites.isEmpty {
                    VStack(alignment: .leading, spacing: S.head) {
                        SectionHead(text: "like your favourites")
                        Rows(re.likeFavourites, name: "discover.likefav") { e in
                            VStack(alignment: .leading, spacing: 0) {
                                EntryRow(e: e, showRank: false, context: "likefav", trailing: "new", music: true)
                                if let b = e.because { Text("because you play \(b)").font(.zune(size: WP.pt(17))).foregroundStyle(Z.subtle).lineLimit(1).padding(.leading, 60 + S.gap).padding(.bottom, 6) }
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
                    Rows(list, name: "discover.tries") { r in TrackRec(r: r) }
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
    // The films open the first of the list by name ("rec1").
    var aim = ""
    // Its cover when the list came without one (Claude's picks that Last.fm's list doesn't hold had none, ever).
    @State private var found: ArtRef?
    private var art: ArtRef { r.image != nil ? ArtRef(artist: r.name, album: r.album, url: r.image) : found ?? ArtistArt.known(r.name) ?? ArtRef(artist: r.name, album: r.album, url: nil) }
    var body: some View {
        HStack(spacing: 4) {
            Opens(route: .artist(r.name), zoom: "rec|\(r.id)", seed: art) {
                HStack(spacing: S.inner) {
                    ArtView(art, px: 300, corner: 10).frame(width: 84).zoomSource("rec|\(r.id)")
                    // WP's two-line item (fidelity-audit-1214 F2/F26): the name light and large, one subtle line under it,
                    // no bold, never four lines; Claude's few words when there are some, else why it's here.
                    VStack(alignment: .leading, spacing: 2) {
                        // The name is never cut short (run 185, O5: "Saltwater Hym…" open flat): at its size when it fits, a
                        // step smaller when long, then two lines (RowName, as every list's names).
                        RowName(r.name, w8: false)
                        Text(why.flatMap { $0.isEmpty ? nil : $0 } ?? "because you play \(r.because.joined(separator: " and "))")
                            .font(.zune(size: WP.pt(19))).foregroundStyle(Z.subtle).lineLimit(3).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }
            }
            PlayRing(what: .artist, artist: r.name)
        }
        .modifier(FilmAim(name: aim))
        .task(id: r.image) { if r.image == nil, found == nil { let a = await ArtistArt.ref(r.name); if a.url != nil { found = a } } }
        .card()
        // A row that starts beside Back's box ends short of it (run 185, second review 11: folded, the first row's play button stood
        // under Back); the rows below it run to the page's edge as before.
        .clearOfBox()
        .accessibilityElement(children: .contain)
    }
}

struct TrackRec: View {
    @Environment(\.w8Section) private var w8
    let r: Rec
    var body: some View {
        // The pick is the artist's, with a cover of theirs: the song to try is not said to be on that record (StandInRule).
        let s = Scrobble.song(artist: r.name, title: r.track ?? "", album: "", image: r.image, standIn: r.album.isEmpty ? nil : r.album)
        HStack(spacing: S.gap) {
            Opens(route: .track(s), zoom: "try|\(s.id)") {
                HStack(spacing: S.gap) {
                    ArtView(s.art, px: 156, corner: 0).frame(width: ListItem.art(w8)).zoomSource("try|\(s.id)")
                    VStack(alignment: .leading, spacing: S.pair / 2) {
                        Text(s.title).font(ListItem.title(w8)).foregroundStyle(.white).lineLimit(2).fixedSize(horizontal: false, vertical: true).fliesName(s.title, size: w8 ? 22 : ListItem.titleSize)
                        Text(s.artist).font(ListItem.line(w8)).foregroundStyle(Z.subtle).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }
            PlayRing(what: .song, artist: s.artist, title: s.title)
        }
        .padding(.vertical, S.row / 2)
        // A row that starts beside Back's box ends short of it: the first play button stood under Back and couldn't be
        // pressed (stills of 9747637, discover-songs folded).
        .clearOfBox()
    }
}
