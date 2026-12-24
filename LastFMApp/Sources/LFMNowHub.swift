import SwiftUI

// Now playing, as its own hub (Richard, 2026-11-24: "I really want stats from, like, for example, how many listeners and
// stuff … the song I'm listening to and everything"). Zune HD's Now Playing is the first page: the cover with
// his history beside it, the artist's name drifting, the song in light type, and the numbers. Then the song, its artist and its
// album, each a page of big numbers with labels: everyone's listeners and scrobbles, his plays, his first and last
// scrobble, his rank among everything he plays and his share of his whole history, then the tags and what's like it.
// Everything worked out on the phone from his plays where it can be; Last.fm's numbers asked once an hour.

// One song's numbers, from Last.fm and from his history, kept for the song shown.
@MainActor @Observable final class NowStats {
    static let shared = NowStats()
    private(set) var key = ""
    private(set) var track: TrackInfo?
    private(set) var artist: ArtistInfo?
    private(set) var album: AlbumInfo?
    private(set) var trackStory: Story?
    private(set) var artistStory: Story?
    private(set) var albumStory: Story?
    private(set) var similarTracks: [Entry] = []
    private(set) var similarArtists: [Entry] = []
    // The leading tag and how many people use it on Last.fm.
    private(set) var tagReach: (tag: String, reach: Int)?
    @ObservationIgnored private var task: Task<Void, Never>?

    @ObservationIgnored private var full = false
    // `full: false` (home's tile): only the song's own numbers, two quiet calls, so a launch never queues twenty
    // requests ahead of the history read and the poll. The hub asks for everything.
    func load(_ s: Scrobble, full want: Bool = true) {
        let k = "\(s.artist)|\(s.title)|\(s.album)".lowercased()
        if k == key, full || !want { return }
        key = k
        full = want
        task?.cancel()
        if !want {
            task = Task {
                async let ts = HistoryDB.reader.story(artist: s.artist, track: s.title, median: LengthFill.shared.median)
                async let ti = TrackInfo.load(s)
                let (t0, t1) = await (ts, ti)
                guard !Task.isCancelled else { return }
                trackStory = t0; track = t1
                if t1 == nil { key = "" }
            }
            return
        }
        // The last song's numbers stay until the next one's are in, then swap together (no blank line between songs).
        task = Task {
            let median = LengthFill.shared.median
            async let ts = HistoryDB.reader.story(artist: s.artist, track: s.title, median: median)
            async let ars = HistoryDB.reader.story(artist: s.artist, median: median)
            async let als = s.album.isEmpty ? Story() : HistoryDB.reader.story(artist: s.artist, album: s.album, median: median)
            async let ti = TrackInfo.load(s)
            async let ai = ArtistInfo.load(s.artist)
            async let li = s.album.isEmpty ? AlbumInfo() : AlbumInfo.load(artist: s.artist, album: s.album)
            let (t0, a0, l0, t1, a1, l1) = await (ts, ars, als, ti, ai, li)
            guard !Task.isCancelled else { return }
            trackStory = t0; artistStory = a0; albumStory = s.album.isEmpty ? nil : l0
            track = t1; artist = a1; album = s.album.isEmpty ? nil : l1
            // Last.fm didn't answer: this song isn't done with, so the next look (the page opened again) asks again. It was
            // taken as answered, and a song begun underground kept its empty figures until another came on.
            if t1 == nil { full = false; key = "" }
            // Then what's like it, and the leading tag's reach.
            var sims = await TrackInfo.similar(s)
            for k in sims.indices {
                let n = await HistoryDB.reader.playsOf(artist: sims[k].artist, tracks: [sims[k].track])[sims[k].track.lowercased()] ?? 0
                var e = Entry(kind: .tracks, artist: sims[k].artist, album: "", track: sims[k].track, plays: n, image: sims[k].image)
                if e.image == nil, let c = await HistoryDB.reader.cover(of: e.artist) { e = e.with(album: c.album, image: c.url) }
                sims[k] = e
            }
            let names = a1.similar.prefix(10).map(\.name)
            let counts = await HistoryDB.reader.playsOf(artists: names)
            var arts: [Entry] = []
            for n in names {
                let r = await ArtistArt.ref(n)
                arts.append(Entry(kind: .artists, artist: n, album: r.album, track: "", plays: counts[n.lowercased()] ?? 0, image: r.url))
            }
            var reach: (String, Int)?
            if let tag = t1?.tags.first ?? a1.tags.first,
               let j = try? await LastFM.shared.call("tag.getinfo", ["tag": tag], fresh: 7 * 86400), let r = j["tag"]["reach"].int {
                reach = (tag, r)
            }
            guard !Task.isCancelled else { return }
            similarTracks = Array(sims.prefix(8))
            similarArtists = arts
            tagReach = reach
        }
    }
}

// A page's worth of big numbers, Zune's way: the figure large and light, what it counts in small capitals under it.
struct BigFigures: View {
    let items: [(String, String)]
    // A grid that always stands below Back's box (under the cover, or under a page's first grid) runs the page's width
    // folded, not short of the strip: "Mar 18, 2019" needs 162 pt a column, two of them 348, and short of the strip there
    // were 322, so rank, first played, last played and listening ran down one column with the right half of the page empty
    // (run 185, second review 11). The page's width is 418: two across. In the other postures nothing changes.
    var below = false
    @Environment(\.stripInset) private var strip
    @Environment(\.pageBleed) private var bleed
    var body: some View {
        if !items.isEmpty {
            if below {
                FigureGrid(items: items, size: WP.pt(40)).padding(.trailing, strip > 0 ? 0 : (bleed.trailing > 0 ? ClearOfStrip.backOverhang : 0))
            } else {
                FigureGrid(items: items, size: WP.pt(40)).clearOfStrip()
            }
        }
    }
}

// His share of everything he's played, as a percentage that reads at a glance.
func share(_ part: Int, of whole: Int) -> String? {
    guard whole > 0, part > 0 else { return nil }
    let p = Double(part) / Double(whole) * 100
    return p >= 10 ? "\(Int(p.rounded()))%" : p >= 0.1 ? String(format: "%.1f%%", p) : "<0.1%"
}

struct NowPlayingHub: View {
    @State private var lies = Lies()
    @Environment(\.paneLayout) private var pane
    @Environment(\.horizontalSizeClass) private var size
    @State private var page: Int
    init(start: Int = 0) { _page = State(initialValue: min(max(start, 0), 3)) }
    private var store: Store { Store.shared }
    private var stats: NowStats { NowStats.shared }
    var body: some View {
        // "now playing" only while it's live (Last.fm answering, the song on): else what was last heard (gate 1, item 6).
        GeometryReader { g in
            // Read here, inside the reader that lays out the pivot: read outside it, the title missed Last.fm going away
            // upright (gate 2a, item 6: NOW PLAYING over LAST HEARD).
            let playing = (store.shown?.nowPlaying ?? false) && !store.trouble
            let sideways = lies.see(g).sideways
            Group {
                if pane {
                    // Open flat, a Windows 8.1 hub: the song and its pages as sections (fable-audit-1209 fix 3).
                    W8Hub(title: playing ? "now playing" : "last played", sections: panels(.column, playing: playing), width: { $0 == 0 ? 420 : 480 }, start: page)
                } else {
                    Pager(.pivot, title: playing ? "now playing" : "last played", page: $page, top: 0,
                          panels: panels(sideways ? .short : size == .regular ? .wide : .column, playing: playing, whole: true))
                }
            }
        }
        .task(id: store.shown?.id) { if let s = store.shown { stats.load(s) } }
    }

    // `whole` (the phone's pivot): the song's own figures, tags, words and the songs like it stand under it on the first page.
    // He tapped the song's tile and got its cover and four numbers, the rest behind "song" in the pivot's names (Richard,
    // 12-23: "why would i press more song details in a song tile i click"). Open flat the song is the section beside it,
    // on screen at once, as it was. (The pages keep their numbers: 2 the artist, 3 the album.)
    private func panels(_ layout: NowHero.Layout, playing: Bool, whole: Bool = false) -> [Panel] {
        var out = [Panel(0, playing ? "playing" : "played") {
            VStack(alignment: .leading, spacing: S.section) { hero(layout, playing: playing, whole: whole) }
        }]
        if !whole { out.append(Panel(1, "song") { SongStats() }) }
        out.append(Panel(2, "artist") { ArtistStats() })
        if !(store.shown?.album.isEmpty ?? true) { out.append(Panel(3, "album") { AlbumStats() }) }
        return out
    }

    // Playing looks as the idle page does (12-23, thing 3: the figures stood on a bright wall of covers and couldn't be read):
    // the song's own ground, the cover, its name and artist under it on the page's left line, then the numbers. The wall of
    // his covers is gone from here; Start's tiles have his covers.
    @ViewBuilder private func hero(_ layout: NowHero.Layout, playing: Bool, whole: Bool = false) -> some View {
        if store.trouble { TroubleNote().padding(.horizontal, S.margin).clearOfStrip() }
        if store.shown != nil {
            NowHero(layout: layout, titled: false, beside: whole).clearOfStrip()
            // Under the cover, so below Back's box: the page's width (BigFigures, below).
            if whole { SongStats(under: true) } else { NowFigures().padding(.horizontal, S.margin) }
            if let s = store.shown {
                // Zune HD's now playing: the artist's name huge, faint and lowercase, drifting while the song plays, in a band
                // of its own over the artists like them, so nothing is ever written across it.
                if playing { MixName(text: s.artist, size: layout == .wide ? 88 : 72, moving: true).id(s.artist).padding(.bottom, -S.inner) }
                Later { MixView(artist: s.artist, center: s.art).padding(.horizontal, S.margin) }
                // The ways out the song's own page ends with, so nothing of it is missing here.
                if whole { WaysOut(what: .song, artist: s.artist, title: s.title, lastfm: (NowStats.shared.track?.url ?? s.url).flatMap(URL.init(string:))).padding(.horizontal, S.margin) }
            }
        } else {
            Text("Nothing played yet").font(.zune(.title3, .light)).foregroundStyle(Z.subtle).padding(.horizontal, S.margin)
        }
    }
}

// Under the hero: the song's numbers at a glance (everyone's listeners and scrobbles, his plays of it and of the artist).
struct NowFigures: View {
    private var stats: NowStats { NowStats.shared }
    var body: some View {
        BigFigures(items: [
            stats.track?.listeners.map { (compact($0), "listeners") },
            stats.track?.plays.map { (compact($0), "plays on Last.fm") },
            // His plays of it and of the artist are the hero's own line; here his place and his first time with it.
            stats.trackStory.flatMap { st in st.rank.map { ("#\(number($0))", "of your \(number(st.of)) songs") } },
            stats.trackStory?.last.map { (ago($0), "last played") },
        ].compactMap { $0 }, below: true)
        .animation(.easeOut(duration: 0.2), value: stats.key)
    }
}

// A stats page under the pivot: head, figures, then what's below.
private struct StatsPage<C: View>: View {
    let title: String
    let byline: String?
    let open: Route?
    // Whose it is opens them, as on the song's and the album's own pages.
    var by: Route? = nil
    // Its name and whose it is over the figures. Not open flat beside "playing", where both stand under the cover already.
    var named = true
    @ViewBuilder let rest: () -> C
    var body: some View {
        VStack(alignment: .leading, spacing: S.section) {
            if named { VStack(alignment: .leading, spacing: S.pair) {
                if let open {
                    Opens(route: open) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(title).font(.zune(size: S.large, .light)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.leading)
                        }
                    }
                    .accessibilityHint("Opens its page")
                } else {
                    Text(title).font(.zune(size: S.large, .light)).foregroundStyle(.white).lineLimit(2)
                }
                if let byline, let by {
                    Opens(route: by) { Text(byline).font(.zune(.body)).foregroundStyle(Z.subtle).lineLimit(1).fliesName(byline, size: 17, .regular).frame(minHeight: 32, alignment: .leading) }
                        .accessibilityHint("Opens the artist")
                } else if let byline { Text(byline).font(.zune(.body)).foregroundStyle(Z.subtle).lineLimit(1) }
            }
            .padding(.horizontal, S.margin) }
            rest()
        }
    }
}

private struct WhenFigures {
    static func items(_ st: Story?, noun: String) -> [(String, String)] {
        guard let st, st.plays > 0 else { return [] }
        return [
            st.rank.map { ("#\(number($0))", "of your \(number(st.of)) \(noun)") },
            st.first.map { (dateShort($0), "first played") },
            st.last.map { (ago($0), "last played") },
            st.secs.map { (duration($0), "listening") },
        ].compactMap { $0 }
    }
    // The artist's and the album's pane, as the song's: one grid, six facts, equal columns (12-24: four across and under them
    // two and two, no column over another). What everyone plays and his share of it are the line under the grid.
    static func six(_ mine: Int?, _ st: Story?, noun: String, listeners: Int?) -> [(String, String)] {
        let st = st.flatMap { $0.plays > 0 ? $0 : nil }
        return [
            mine.map { (number($0), $0 == 1 ? "your play" : "your plays") },
            st?.first.map { (dateShort($0), "first played") },
            st?.last.map { (ago($0), "last played") },
            st.flatMap { st in st.rank.map { ("#\(number($0))", "of your \(number(st.of)) \(noun)") } },
            st?.secs.map { (duration($0), "listening") },
            listeners.map { (compact($0), "listeners") },
        ].compactMap { $0 }
    }
    @MainActor static func line(_ mine: Int?, plays: Int?) -> String? {
        let part = mine.flatMap { m in share(m, of: Store.shared.profile?.playcount ?? 0) }.map { "\($0) of your scrobbles" }
        let said = [part, plays.map { "\(compact($0)) plays on last.fm" }].compactMap { $0 }.joined(separator: " · ")
        return said.isEmpty ? nil : said
    }
}

struct SongStats: View {
    @Environment(\.w8Section) private var w8
    private var stats: NowStats { NowStats.shared }
    private var store: Store { Store.shared }
    // Under the song's cover and name on now playing's first page (the phone's pivot): not named again, and its figures
    // the page's width, as all that stands below the cover.
    var under = false
    var body: some View {
        if let s = store.shown {
            StatsPage(title: s.title, byline: s.artist, open: .track(s), by: .artist(s.artist), named: !under && !(w8 && Win.bounds.height >= 500)) {
                // His plays of it: one number, said the same wherever the page says it (12-24: "2nd play of this song", "1 your
                // play" and "you've played it 4 times" stood on one page: the running play counted in the first, the phone's
                // history in the second, Last.fm's own count in the sentence). His whole history on the phone once it's in,
                // Last.fm's count before; the play running now is not one yet.
                let mine = HistorySync.shared.complete ? (stats.trackStory?.plays ?? stats.track?.userPlays) : (stats.track?.userPlays ?? stats.trackStory?.plays)
                let yours = mine.map { (number($0), $0 == 1 ? "your play" : "your plays") }
                let length = stats.track?.duration.map { (String(format: "%d:%02d", $0 / 60, $0 % 60), "length") }
                let listeners = stats.track?.listeners.map { (compact($0), "listeners") }
                if under {
                    // One grid under the song, equal columns, each fact once: his plays, first and last played, its place
                    // among his songs, its length, everyone's listeners.
                    let st = stats.trackStory.flatMap { $0.plays > 0 ? $0 : nil }
                    BigFigures(items: [
                        yours,
                        st?.first.map { (dateShort($0), "first played") },
                        st?.last.map { (ago($0), "last played") },
                        st.flatMap { st in st.rank.map { ("#\(number($0))", "of your \(number(st.of)) songs") } },
                        length, listeners,
                    ].compactMap { $0 }, below: true).padding(.horizontal, S.margin)
                } else {
                    BigFigures(items: [listeners, stats.track?.plays.map { (compact($0), "plays on Last.fm") }, yours, length].compactMap { $0 }).padding(.horizontal, S.margin)
                    let when = WhenFigures.items(stats.trackStory, noun: "songs")
                    if !when.isEmpty { BigFigures(items: when, below: true).padding(.horizontal, S.margin) }
                }
                // His tide with the song, as its own page draws it: on the first page, where that page's other parts now are.
                if under, let st = stats.trackStory, st.plays > 0 { YourTide(story: st, tint: ArtStore.shared.palette(s.art)?.vivid.color ?? S.accent, known: ArtStore.shared.palette(s.art) != nil) }
                if let t = stats.track, t.listeners.map({ $0 > 0 }) == true, let mine, mine > 0, let all = t.plays, all > 0 {
                    // How much of the world's listening to it is his.
                    let per = Double(all) / Double(max(t.listeners ?? 1, 1))
                    Text("Everyone who plays it averages \(String(format: "%.1f", per)) plays; you've played it \(mine == 1 ? "once" : number(mine) + " times").")
                        .font(.zune(.body)).foregroundStyle(Z.subtle).padding(.horizontal, S.margin).fixedSize(horizontal: false, vertical: true)
                }
                TagsBlock(tags: stats.track?.tags ?? [], reach: stats.tagReach)
                if let w = stats.track?.summary { VStack(alignment: .leading, spacing: S.head) { SectionHead(text: "about"); AboutText(text: w) }.padding(.horizontal, S.margin) }
                if !stats.similarTracks.isEmpty {
                    VStack(alignment: .leading, spacing: S.head) {
                        SectionHead(text: "like this")
                        VStack(spacing: 0) { ForEach(stats.similarTracks) { e in EntryRow(e: e, showRank: false, context: "nowlike", trailing: e.plays > 0 ? nil : "new") } }
                    }
                    .padding(.horizontal, S.margin)
                }
            }
        }
    }
}

struct ArtistStats: View {
    private var stats: NowStats { NowStats.shared }
    private var store: Store { Store.shared }
    var body: some View {
        if let s = store.shown {
            let mine = HistorySync.shared.complete ? (stats.artistStory?.plays ?? stats.artist?.userPlays) : (stats.artist?.userPlays ?? stats.artistStory?.plays)
            StatsPage(title: s.artist, byline: stats.artist?.tags.prefix(3).joined(separator: " · "), open: .artist(s.artist)) {
                BigFigures(items: WhenFigures.six(mine, stats.artistStory, noun: "artists", listeners: stats.artist?.listeners)).padding(.horizontal, S.margin)
                if let l = WhenFigures.line(mine, plays: stats.artist?.plays) { Text(l).font(.zune(.body)).foregroundStyle(Z.subtle).padding(.horizontal, S.margin).fixedSize(horizontal: false, vertical: true) }
                if let st = stats.artistStory, st.plays > 0 { YourTide(story: st, tint: ArtStore.shared.palette(s.art)?.vivid.color ?? Z.magenta, known: ArtStore.shared.palette(s.art) != nil) }
                if let st = stats.artistStory, !st.top.isEmpty {
                    VStack(alignment: .leading, spacing: S.head) {
                        SectionHead(text: "your top songs")
                        VStack(spacing: 0) { ForEach(st.top.prefix(5)) { e in EntryRow(e: e, context: "nowtop", under: e.album) } }
                    }
                    .padding(.horizontal, S.margin)
                }
                if !stats.similarArtists.isEmpty {
                    Panorama(title: "similar", items: stats.similarArtists, tiles: true) { e in e.plays > 0 ? "\(number(e.plays)) plays" : "New to you" }
                }
                if let b = stats.artist?.bio { VStack(alignment: .leading, spacing: S.head) { SectionHead(text: "about"); AboutText(text: b) }.padding(.horizontal, S.margin) }
            }
        }
    }
}

struct AlbumStats: View {
    @Environment(\.w8Section) private var w8
    private var stats: NowStats { NowStats.shared }
    private var store: Store { Store.shared }
    var body: some View {
        if let s = store.shown, !s.album.isEmpty {
            let mine = HistorySync.shared.complete ? (stats.albumStory?.plays ?? stats.album?.userPlays) : (stats.album?.userPlays ?? stats.albumStory?.plays)
            StatsPage(title: s.album, byline: s.artist, open: .album(s.artist, s.album), by: .artist(s.artist)) {
                BigFigures(items: WhenFigures.six(mine, stats.albumStory, noun: "albums", listeners: stats.album?.listeners)).padding(.horizontal, S.margin)
                if let l = WhenFigures.line(mine, plays: stats.album?.plays) { Text(l).font(.zune(.body)).foregroundStyle(Z.subtle).padding(.horizontal, S.margin).fixedSize(horizontal: false, vertical: true) }
                if let tracks = stats.album?.tracks, !tracks.isEmpty {
                    let counts = Dictionary((stats.albumStory?.top ?? []).map { ($0.track.lowercased(), $0.plays) }) { a, _ in a }
                    let peak = max(counts.values.max() ?? 1, 1)
                    VStack(alignment: .leading, spacing: S.head) {
                        SectionHead(text: "songs")
                        // Each opens its song, as on the album's own page: the same press, the same turn, the name flying to the title.
                        VStack(spacing: 0) {
                            ForEach(Array(tracks.enumerated()), id: \.offset) { i, t in
                                let n = counts[t.title.lowercased()] ?? 0
                                let on = t.title.lowercased() == s.title.lowercased()
                                // (The accent lifted, as the lists' chosen words are: plain magenta could hardly be read on a warm ground.)
                                let lit = AnyShapeStyle(Z.magenta.mix(with: .white, by: 0.3))
                                Opens(route: .track(Scrobble.song(artist: s.artist, title: t.title, album: s.album, image: s.image)), seed: s.art) {
                                HStack(spacing: S.gap) {
                                    Text("\(i + 1)").font(.zune(size: WP.pt(22), .light)).monospacedDigit().foregroundStyle(Z.subtle).frame(width: 30, alignment: .trailing)
                                    VStack(alignment: .leading, spacing: 4) {
                                        // WP's list item (25.333 px Semilight); the song on now in the accent, never bold (run 157 early review).
                                        // (Open flat a section's list item, 22, as every list there.)
                                        Text(t.title).font(.zune(size: w8 ? 22 : 25.333, .light)).foregroundStyle(on ? lit : AnyShapeStyle(.white)).lineLimit(1)
                                            .fliesName(t.title, size: w8 ? 22 : WP.pt(25.333), .light)
                                        GeometryReader { g in
                                            Rectangle().fill(on ? lit : AnyShapeStyle(.white.opacity(0.5)))
                                                .frame(width: n > 0 ? max(2, g.size.width * CGFloat(n) / CGFloat(peak)) : 0, height: 3)
                                        }.frame(height: 3)
                                    }
                                    // Unplayed: the slot left empty, never a dash that stays (warden #82); nor a 2 pt speck for a bar.
                                    Text(n > 0 ? number(n) : " ").font(.zune(size: w8 ? 15 : 18)).monospacedDigit().foregroundStyle(Z.subtle)
                                }
                                .padding(.vertical, 5)
                                }
                                .accessibilityElement(children: .combine)
                                .modifier(FilmAim(name: i < 2 ? "now-song\(i + 1)" : ""))
                            }
                        }
                    }
                    .padding(.horizontal, S.margin)
                }
                if let w = stats.album?.wiki { VStack(alignment: .leading, spacing: S.head) { SectionHead(text: "about"); AboutText(text: w) }.padding(.horizontal, S.margin) }
            }
        }
    }
}

// Tags as Zune's lowercase words, the leading one with how many people use it on Last.fm.
struct TagsBlock: View {
    let tags: [String]
    let reach: (tag: String, reach: Int)?
    @Environment(\.openRoute) private var open
    var body: some View {
        if !tags.isEmpty {
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: "tags")
                // Each opens its page, as the tags on a song's own page do (they were one line of dead words here).
                FlowRow(spacing: 14) {
                    ForEach(tags, id: \.self) { t in
                        Button { open.tag(t) } label: { Text(t).font(.zune(.title2, .light)).foregroundStyle(.white.opacity(0.9)).frame(minHeight: 36).contentShape(Rectangle()) }
                            .buttonStyle(Tilt())
                    }
                }
                if let r = reach, tags.contains(r.tag) {
                    Text("\(compact(r.reach)) people listen to \(r.tag) on Last.fm").font(.zune(size: WP.pt(18))).foregroundStyle(Z.subtle)
                }
            }
            .padding(.horizontal, S.margin)
        }
    }
}

// History: his day, and every play. A pivot of two: "today" (the figures, the last song when nothing's on, the day by the
// hour) and "recent" (every scrobble, by day).
struct HistoryHub: View {
    @State private var page: Int
    init(start: Int = 0) { _page = State(initialValue: min(max(start, 0), 1)) }
    private var store: Store { Store.shared }
    var body: some View {
        let playing = store.shown?.nowPlaying ?? false
        HubPivot(page: $page, panels: [
            Panel(0, "today") {
                // Lazy, the day's songs too: forty rows were laid out in the frame the hub opened.
                LazyVStack(alignment: .leading, spacing: S.section) {
                    if store.trouble { TroubleNote().padding(.horizontal, S.margin).clearOfStrip() }
                    VStack(alignment: .leading, spacing: S.section) {
                        TodayFigures()
                        if !playing, let last = store.recent.first { LastPlayed(s: last) }
                    }
                    .padding(.horizontal, S.margin)
                    DaySection(lead: true).id("day")
                    // The day's songs under its chart, newest first (gate 1: half the page was empty).
                    let today = Array(store.today.reversed())
                    if !today.isEmpty {
                        VStack(alignment: .leading, spacing: S.head) {
                            SectionHead(text: "today's songs", trailing: "\(today.count)")
                            LazyVStack(spacing: 0) { ForEach(today.prefix(40)) { s in TrackRow(s: s) } }
                        }
                        .padding(.horizontal, S.margin)
                    }
                }
            },
            Panel(1, "all plays") { RecentSection(skipFirst: false) },
        ])
    }
}
