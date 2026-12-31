import SwiftUI
import QuartzCore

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
    // Whose numbers these are; whether Last.fm has answered for it (or won't); whether the phone's own were shown before it had; and
    // whether what comes last is in, the songs and artists like it and the tag's reach.
    private(set) var whose = ""
    private(set) var answered = false
    private(set) var apart = false
    private(set) var moreIn = false
    // Another song has come on and its figures are not here yet: the last one's have left with its name, and nothing stands in their
    // places until the new ones come, together. (They stood a second under the new name, then both sets were drawn over each other
    // for a tenth of a second: run 271, record-page 39.70 to 40.60, 81.80 to 82.90.) No source for the times: own.
    private(set) var changing = false
    static let leave = 0.10, come = 0.15, together = 0.30
    @ObservationIgnored private var changed: CFTimeInterval = 0
    private func unveil() {
        guard changing else { return }
        changing = false
        #if canImport(UIKit)
        HitchLog.shared.note(String(format: "now figures in %.0f ms after the song changed", (CACurrentMediaTime() - changed) * 1000))
        #endif
    }
    private static func still(_ change: () -> Void) { var t = Transaction(); t.disablesAnimations = true; withTransaction(t, change) }
    // Until `s` seconds after the song changed.
    private func since(_ s: Double) async {
        let left = changed + s - CACurrentMediaTime()
        if left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1e9)) }
    }
    @ObservationIgnored private var task: Task<Void, Never>?
    // Faded in where it stands (WinJS fadeIn) on a page at rest; set at once while one is turning in.
    private static func put(_ change: () -> Void) { if TurnState.shared.quiet { Arrival.fade(change) } else { change() } }

    // The next song's six answers, asked for as soon as it is known and before it is shown (Store.showHero), so its figures change with
    // its name and cover, not after them (run 272, record-page: gone for 0.6 s, then cut in a tenth after the rest had come).
    private struct Six: Sendable { var his: Story, artistStory: Story, albumStory: Story, track: TrackInfo?, artist: ArtistInfo, album: AlbumInfo }
    @ObservationIgnored private var ahead: (key: String, six: Six?)?
    private static func name(_ s: Scrobble) -> String { "\(s.artist)|\(s.title)|\(s.album)".lowercased() }
    // Only while the hub's own figures are wanted, and until this long has passed: then the song comes without them.
    func ready(_ s: Scrobble, within: Double) async {
        let k = Self.name(s), until = CACurrentMediaTime() + within
        guard full, !whose.isEmpty, whose != k else { return }
        if ahead?.key != k {
            ahead = (k, nil)
            Task { let six = await Self.ask(s); if ahead?.key == k { ahead?.six = six } }
        }
        while ahead?.key == k, ahead?.six == nil, CACurrentMediaTime() < until { try? await Task.sleep(nanoseconds: 10_000_000) }
    }
    private static func ask(_ s: Scrobble) async -> Six {
        let median = LengthFill.shared.median
        async let his = HistoryDB.pages.story(artist: s.artist, track: s.title, median: median)
        async let ars = HistoryDB.pages.story(artist: s.artist, median: median)
        async let als = s.album.isEmpty ? Story() : HistoryDB.pages.story(artist: s.artist, album: s.album, median: median)
        async let ti = TrackInfo.load(s)
        async let ai = ArtistInfo.load(s.artist)
        async let li = s.album.isEmpty ? AlbumInfo() : AlbumInfo.load(artist: s.artist, album: s.album)
        return await Six(his: his, artistStory: ars, albumStory: als, track: ti, artist: ai, album: li)
    }
    @ObservationIgnored private var full = false
    // `full: false` (home's tile): only the song's own numbers, two quiet calls, so a launch never queues twenty
    // requests ahead of the history read and the poll. The hub asks for everything.
    func load(_ s: Scrobble, full want: Bool = true) {
        let k = Self.name(s)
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
                Self.put { trackStory = t0; track = t1; whose = k; answered = t1 != nil; apart = false; moreIn = false }
                unveil()
                if t1 == nil { key = "" }
            }
            return
        }
        // The last song's numbers go as its name goes, and the next one's come as one: the phone's own story and whatever Last.fm has
        // said within a third of a second. The story never waits longer than that for Last.fm: it is read on the phone, and all six
        // answers were waited for before one figure was shown (run 255, now playing upright: four seconds of the cover over an
        // empty page).
        let same = whose == k
        if same { unveil() } else if !whose.isEmpty {
            changed = CACurrentMediaTime()
            changing = true
            #if canImport(UIKit)
            HitchLog.shared.note("now figures leave")
            #endif
        }
        if !same || track == nil { answered = false; apart = false; moreIn = false }
        // Read ahead of the song (and Last.fm answered): they come as the last one's have gone.
        let six = ahead.flatMap { $0.key == k && $0.six?.track != nil ? $0.six : nil }
        if ahead?.key == k { ahead = nil }
        task = Task {
            let median = LengthFill.shared.median
            let his = Task { if let six { six.his } else { await HistoryDB.pages.story(artist: s.artist, track: s.title, median: median) } }
            async let ars = if let six { six.artistStory } else { HistoryDB.pages.story(artist: s.artist, median: median) }
            async let als = if let six { six.albumStory } else { s.album.isEmpty ? Story() : HistoryDB.pages.story(artist: s.artist, album: s.album, median: median) }
            async let ti = if let six { six.track } else { TrackInfo.load(s) }
            async let ai = if let six { six.artist } else { ArtistInfo.load(s.artist) }
            async let li = if let six { six.album } else { s.album.isEmpty ? AlbumInfo() : AlbumInfo.load(artist: s.artist, album: s.album) }
            let early = Task { [weak self] in
                let t0 = await his.value
                if let self, !same, !self.whose.isEmpty { await self.since(Self.together) }
                guard let self, !Task.isCancelled, self.key == k, !self.answered else { return }
                // On a page with nothing yet, set in one step: its parts fade in where they stand, and the places don't glide.
                let fill = {
                    self.trackStory = t0
                    if !same { self.track = nil; self.artist = nil; self.album = nil; self.artistStory = nil; self.albumStory = nil; self.tagReach = nil }
                    self.whose = k; self.apart = true
                }
                if self.whose.isEmpty { fill() } else if self.changing { Self.still(fill); self.unveil() } else { Self.put(fill) }
            }
            let (a0, l0, t1, a1, l1) = await (ars, als, ti, ai, li)
            let t0 = await his.value
            early.cancel()
            if changing { await since(Self.leave + 0.02) }
            guard !Task.isCancelled else { return }
            let all = { [self] in
                trackStory = t0; artistStory = a0; albumStory = s.album.isEmpty ? nil : l0
                // (An answer that didn't come never takes the place of one the page has for this very song.)
                if t1 != nil || whose != k { track = t1 }
                artist = a1; album = s.album.isEmpty ? nil : l1
                whose = k; answered = true
            }
            if changing { Self.still(all); unveil() } else { Self.put(all) }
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
            Self.put {
                similarTracks = Array(sims.prefix(8))
                similarArtists = arts
                tagReach = reach
                moreIn = true
            }
        }
    }
}

// What now playing says of a song: not there while the next song's is on its way (NowStats.changing).
extension View {
    func ofSong() -> some View { modifier(OfSong()) }
}
// Its own view of whether they are there, and its own times: set inside the animations of whoever changed them, the figures of two
// songs in nine never came back into sight (run 272, record-page 33.75 to 37.60 and 75.70 to 79.60), though they were laid out.
private struct OfSong: ViewModifier {
    func body(content: Content) -> some View {
        let gone = NowStats.shared.changing
        content.animation(.linear(duration: gone ? NowStats.leave : NowStats.come)) { $0.opacity(gone ? 0 : 1) }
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
    var typical = ""
    @Environment(\.stripInset) private var strip
    @Environment(\.pageBleed) private var bleed
    var body: some View {
        if !items.isEmpty {
            if below {
                FigureGrid(items: items, size: WP.pt(40), typical: typical).padding(.trailing, strip > 0 ? 0 : (bleed.trailing > 0 ? ClearOfStrip.backOverhang : 0))
            } else {
                FigureGrid(items: items, size: WP.pt(40), typical: typical).clearOfStrip()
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
    @State private var said = false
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
        .environment(\.placesSaid, said)
        .task(id: store.shown?.id) { if let s = store.shown { stats.load(s) } }
        .task {
            guard await Arrival.stood(400_000_000) else { return }
            // Named once the phone's own story of the song is in, or the page has waited long enough: a song never played has three
            // figures, and named before that was known the six moved into them.
            let until = CACurrentMediaTime() + Double(Arrival.patience) / 1e9
            while stats.trackStory == nil, CACurrentMediaTime() < until { try? await Task.sleep(nanoseconds: 30_000_000); if Task.isCancelled { return } }
            if !stats.answered { Arrival.fade { said = true } }
        }
    }

    // `whole` (the phone's pivot): the song's own figures, tags, words and the songs like it stand under it on the first page.
    // He tapped the song's tile and got its cover and four numbers, the rest behind "song" in the pivot's names (Richard,
    // 12-23: "why would i press more song details in a song tile i click"). Open flat the song is the section beside it,
    // on screen at once, as it was. (The pages keep their numbers: 2 the artist, 3 the album.)
    private func panels(_ layout: NowHero.Layout, playing: Bool, whole: Bool = false) -> [Panel] {
        var out = [Panel(0, playing ? "playing" : "played") {
            VStack(alignment: .leading, spacing: S.section) { hero(layout, playing: playing, whole: whole) }
        }]
        if !whole { out.append(Panel(1, "song") { SongStats().ofSong() }) }
        out.append(Panel(2, "artist") { WarmPart(2) { ArtistStats().ofSong() } })
        if !(store.shown?.album.isEmpty ?? true) { out.append(Panel(3, "album") { WarmPart(3) { AlbumStats().ofSong() } }) }
        return out
    }

    // Playing looks as the idle page does (12-23, thing 3: the figures stood on a bright wall of covers and couldn't be read):
    // the song's own ground, the cover, its name and artist under it on the page's left line, then the numbers. The wall of
    // his covers is gone from here; Start's tiles have his covers.
    @ViewBuilder private func hero(_ layout: NowHero.Layout, playing: Bool, whole: Bool = false) -> some View {
        if store.trouble { TroubleNote().padding(.horizontal, S.margin).clearOfStrip() }
        if store.shown != nil {
            WarmPart(0) { NowHero(layout: layout, titled: false, beside: whole).clearOfStrip() }
            // Under the cover, so below Back's box: the page's width (BigFigures, below).
            if whole {
                WarmPart(1) { NowSong(playing: playing, wide: layout == .wide).ofSong() }
            } else {
                NowFigures().ofSong().padding(.horizontal, S.margin)
                if let s = store.shown {
                    // Zune HD's now playing: the artist's name huge, faint and lowercase, drifting while the song plays, in a band
                    // of its own over the artists like them, so nothing is ever written across it.
                    if playing { MixName(text: s.artist, size: layout == .wide ? 88 : 72, moving: true).id(s.artist).padding(.bottom, -S.inner) }
                    Later { MixView(artist: s.artist, center: s.art).padding(.horizontal, S.margin) }
                }
            }
        } else {
            Text("Nothing played yet").font(.zune(.title3, .light)).foregroundStyle(Z.subtle).padding(.horizontal, S.margin)
        }
    }
}

// A figure of now playing's that Last.fm has: asked for, there, or its place left empty. Every grid here has the same places from
// its first frame, whatever comes for them, so nothing under one moves.
@MainActor enum NowSlot {
    static func world(_ value: String?, _ label: String) -> (String, String)? { Slot.of(value, label, known: NowStats.shared.answered, held: true) }
}

// Under the hero: the song's numbers at a glance (everyone's listeners and scrobbles, his plays of it and of the artist).
struct NowFigures: View {
    private var stats: NowStats { NowStats.shared }
    var body: some View {
        let st = stats.trackStory, known = st != nil
        BigFigures(items: [
            NowSlot.world(stats.track?.listeners.map(compact), "listeners"),
            NowSlot.world(stats.track?.plays.map(compact), "plays on Last.fm"),
            // His plays of it and of the artist are the hero's own line; here his place and his first time with it.
            Slot.of(st?.rank.map { "#\(number($0))" }, Slot.ofYour("songs", st), known: known, held: true),
            Slot.of(st?.last.map(ago), "last played", known: known, held: true),
        ].compactMap { $0 }, below: true, typical: Slot.typical("songs"))
        .animation(.linear(duration: W8.fadeIn), value: stats.key)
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
    // One grid, six facts, equal columns, each fact once (12-24: four across and under them two and two, no column over
    // another). What everyone plays and his share of it are the line under the grid. Until the story is known its places are
    // named, not filled; the same for Last.fm's.
    // Never played: what there is to say first, the places of what there isn't empty after it (`firm`) or not there at all.
    @MainActor static func six(_ mine: Int?, _ story: Story?, noun: String, _ fifth: (String?, String), listeners: Int?, firm: Bool = true) -> [(String, String)] {
        let known = story != nil, st = story.flatMap { $0.plays > 0 ? $0 : nil }, answered = NowStats.shared.answered
        if story?.plays == 0 {
            let some = [Slot.of(mine.map(number), mine == 1 ? "your play" : "your plays", known: answered, held: false),
                        fifth.1 == "length" ? Slot.of(fifth.0, fifth.1, known: answered, held: false) : nil,
                        Slot.of(listeners.map(compact), "listeners", known: answered, held: false)].compactMap { $0 }
            return some + Array(repeating: (" ", " "), count: firm ? 6 - some.count : 0)
        }
        return [
            Slot.of(mine.map(number), mine == 1 ? "your play" : "your plays", known: known && answered, held: true),
            Slot.of(st?.first.map(dateShort), "first played", known: known, held: true),
            Slot.of(st?.last.map(ago), "last played", known: known, held: true),
            Slot.of(st?.rank.map { "#\(number($0))" }, Slot.ofYour(noun, st), known: known, held: true),
            Slot.of(fifth.0, fifth.1, known: fifth.1 == "length" ? answered : known, held: true),
            NowSlot.world(listeners.map(compact), "listeners"),
        ].compactMap { $0 }
    }
    @MainActor static func line(_ mine: Int?, plays: Int?) -> String? {
        let part = mine.flatMap { m in share(m, of: Store.shared.profile?.playcount ?? 0) }.map { "\($0) of your scrobbles" }
        let said = [part, plays.map { "\(compact($0)) plays on last.fm" }].compactMap { $0 }.joined(separator: " · ")
        return said.isEmpty ? nil : said
    }
}

// Under the song's cover and name on now playing's first page (the phone's pivot): not named again, its figures the page's width, as
// all that stands below the cover. From the top down (Arrival): the grid and the tide have their places from the start, what
// Last.fm says fades in under them, and each part waits for the one over it; what comes later than the page's patience comes
// under what is there (PartOrder). Nothing on it moves once shown.
struct NowSong: View {
    let playing: Bool
    let wide: Bool
    private var stats: NowStats { NowStats.shared }
    private var store: Store { Store.shared }
    @State private var late = false
    @State private var mixIn = false
    // The page had given up waiting, and shown the rest, before the story was in: the story's places are kept whatever it says.
    @State private var firm = false
    @State private var song = 0
    private enum Part: Hashable { case average, tags, about, similar, name, mix, ways }
    @State private var order = PartOrder<Part>()
    @Environment(\.placesSaid) private var said
    private var there: [Part] {
        var p: [Part] = []
        if average != nil { p.append(.average) }
        if stats.track.map({ !$0.tags.isEmpty }) == true { p.append(.tags) }
        if stats.track?.summary != nil { p.append(.about) }
        if !stats.similarTracks.isEmpty { p.append(.similar) }
        if playing { p.append(.name) }
        return p + [.mix, .ways]
    }
    var body: some View {
        if let s = store.shown {
            let answered = stats.answered || late, moreIn = stats.moreIn || late
            let length = stats.track?.duration.map { String(format: "%d:%02d", $0 / 60, $0 % 60) }
            BigFigures(items: WhenFigures.six(SongStats.mine, stats.trackStory, noun: "songs", (length, "length"), listeners: stats.track?.listeners, firm: firm), below: true, typical: Slot.typical("songs"))
                .padding(.horizontal, S.margin)
                // Windows Phone's dots while the phone is still asked for its figures (half a second on: the dots' own wait).
                .overlay(alignment: .top) { if stats.trackStory == nil, !late { WPDots() } }
                .task(id: song) {
                    try? await Task.sleep(nanoseconds: Arrival.patience)
                    await TurnState.settled()
                    guard !Task.isCancelled, !late else { return }
                    Arrival.fade { firm = stats.trackStory == nil; order.close(mixIn ? there : there.filter { $0 != .mix }); late = true }
                }
                .onChange(of: there) { _, t in order.add(t) }
                // Another song: its page arrives from the top as this one did.
                .onChange(of: stats.whose) { was, _ in if !was.isEmpty { late = false; firm = false; order = PartOrder(); song += 1 } }
            // His tide with the song, as its own page draws it: on the first page, where that page's other parts now are.
            TidePlace(story: stats.trackStory, tint: ArtStore.shared.palette(s.art)?.vivid.color ?? S.accent, known: ArtStore.shared.palette(s.art) != nil, entrance: 8, firm: firm)
            ForEach(order.order(there), id: \.self) { part in
                switch part {
                case .average: if let average { average.waits(for: stats.trackStory != nil || said || late) }
                case .tags: TagsBlock(tags: stats.track?.tags ?? [], reach: stats.tagReach).waits(for: stats.trackStory != nil || said || late)
                case .about: if let w = stats.track?.summary { VStack(alignment: .leading, spacing: S.head) { SectionHead(text: "about"); AboutText(text: w) }.padding(.horizontal, S.margin).waits(for: stats.trackStory != nil || said || late) }
                case .similar: SongStats.like(stats.similarTracks).waits(for: answered)
                // Zune HD's now playing: the artist's name huge, faint and lowercase, drifting while the song plays, in a band
                // of its own over the artists like them, so nothing is ever written across it.
                case .name: MixName(text: s.artist, size: wide ? 88 : 72, moving: true).id(s.artist).padding(.bottom, -S.inner).waits(for: moreIn)
                case .mix: Later { MixView(artist: s.artist, center: s.art, settled: $mixIn).padding(.horizontal, S.margin) }.waits(for: moreIn)
                // The ways out the song's own page ends with, so nothing of it is missing here.
                case .ways: WaysOut(what: .song, artist: s.artist, title: s.title, lastfm: (stats.track?.url ?? s.url).flatMap(URL.init(string:))).padding(.horizontal, S.margin).waits(for: moreIn && (mixIn || late))
                }
            }
        }
    }
    private var average: SongStats.Average? { SongStats.average(stats.track) }
}

struct SongStats: View {
    @Environment(\.w8Section) private var w8
    private var stats: NowStats { NowStats.shared }
    private var store: Store { Store.shared }
    // His plays of it: one number, said the same wherever the page says it (12-24: "2nd play of this song", "1 your
    // play" and "you've played it 4 times" stood on one page: the running play counted in the first, the phone's
    // history in the second, Last.fm's own count in the sentence). His whole history on the phone once it's in,
    // Last.fm's count before; the play running now is not one yet. (Nor is one said before the one that will stand is known.)
    static var mine: Int? {
        let st = NowStats.shared.trackStory, t = NowStats.shared.track
        if HistorySync.shared.complete { return st?.plays ?? t?.userPlays }
        return t?.userPlays ?? (NowStats.shared.answered ? st?.plays : nil)
    }
    // What its listeners average, beside his own plays in the grid above (said again here until 12-24).
    struct Average: View {
        let per: Double
        var body: some View {
            Text("Everyone who plays it averages \(String(format: "%.1f", per)) plays.")
                .font(.zune(.body)).foregroundStyle(Z.subtle).padding(.horizontal, S.margin).fixedSize(horizontal: false, vertical: true)
        }
    }
    static func average(_ track: TrackInfo?) -> Average? {
        guard let t = track, let l = t.listeners, l > 0, mine ?? 0 > 0, let all = t.plays, all > 0 else { return nil }
        return Average(per: Double(all) / Double(l))
    }
    static func like(_ songs: [Entry]) -> some View {
        VStack(alignment: .leading, spacing: S.head) {
            SectionHead(text: "like this")
            VStack(spacing: 0) { ForEach(songs) { e in EntryRow(e: e, showRank: false, context: "nowlike", trailing: e.plays > 0 ? nil : "new") } }
        }
        .padding(.horizontal, S.margin)
    }
    var body: some View {
        if let s = store.shown {
            StatsPage(title: s.title, byline: s.artist, open: .track(s), by: .artist(s.artist), named: !(w8 && Win.bounds.height >= 500)) {
                let mine = Self.mine
                let st = stats.trackStory.flatMap { $0.plays > 0 ? $0 : nil }, known = stats.trackStory != nil
                BigFigures(items: [
                    NowSlot.world(stats.track?.listeners.map(compact), "listeners"),
                    NowSlot.world(stats.track?.plays.map(compact), "plays on Last.fm"),
                    Slot.of(mine.map(number), mine == 1 ? "your play" : "your plays", known: known && stats.answered, held: true),
                    NowSlot.world(stats.track?.duration.map { String(format: "%d:%02d", $0 / 60, $0 % 60) }, "length"),
                ].compactMap { $0 }).padding(.horizontal, S.margin)
                BigFigures(items: [
                    Slot.of(st?.rank.map { "#\(number($0))" }, Slot.ofYour("songs", st), known: known, held: true),
                    Slot.of(st?.first.map(dateShort), "first played", known: known, held: true),
                    Slot.of(st?.last.map(ago), "last played", known: known, held: true),
                    Slot.of(st?.secs.map(duration), "listening", known: known, held: true),
                ].compactMap { $0 }, below: true, typical: Slot.typical("songs")).padding(.horizontal, S.margin)
                if let a = Self.average(stats.track) { a }
                TagsBlock(tags: stats.track?.tags ?? [], reach: stats.tagReach)
                if let w = stats.track?.summary { VStack(alignment: .leading, spacing: S.head) { SectionHead(text: "about"); AboutText(text: w) }.padding(.horizontal, S.margin) }
                if !stats.similarTracks.isEmpty { Self.like(stats.similarTracks) }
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
                BigFigures(items: WhenFigures.six(mine, stats.artistStory, noun: "artists", (stats.artistStory?.secs.map(duration), "listening"), listeners: stats.artist?.listeners), typical: Slot.typical("artists")).padding(.horizontal, S.margin)
                if let l = WhenFigures.line(mine, plays: stats.artist?.plays) { Text(l).font(.zune(.body)).foregroundStyle(Z.subtle).padding(.horizontal, S.margin).fixedSize(horizontal: false, vertical: true) }
                if let st = stats.artistStory, st.plays > 0 { YourTide(story: st, tint: ArtStore.shared.palette(s.art)?.vivid.color ?? Z.magenta, known: ArtStore.shared.palette(s.art) != nil) }
                if let st = stats.artistStory, !st.top.isEmpty {
                    VStack(alignment: .leading, spacing: S.head) {
                        SectionHead(text: "your top songs")
                        VStack(spacing: 0) { ForEach(st.top.prefix(5)) { e in EntryRow(e: e, context: "nowtop", under: e.album) } }
                    }
                    .padding(.horizontal, S.margin)
                }
                // (Said to be coming until they are in: the words under them wait, so they are never pushed down.)
                if !stats.similarArtists.isEmpty {
                    Panorama(title: "similar", items: stats.similarArtists, tiles: true) { e in e.plays > 0 ? "\(number(e.plays)) plays" : "New to you" }
                }
                if let b = stats.artist?.bio { VStack(alignment: .leading, spacing: S.head) { SectionHead(text: "about"); AboutText(text: b) }.padding(.horizontal, S.margin).waits(for: stats.moreIn) }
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
                BigFigures(items: WhenFigures.six(mine, stats.albumStory, noun: "albums", (stats.albumStory?.secs.map(duration), "listening"), listeners: stats.album?.listeners), typical: Slot.typical("albums")).padding(.horizontal, S.margin)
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
                // (Its line kept: the tag's reach is asked for after the tags are in.)
                let r = reach.flatMap { tags.contains($0.tag) ? $0 : nil }
                Text(r.map { "\(compact($0.reach)) people listen to \($0.tag) on Last.fm" } ?? " ").font(.zune(size: WP.pt(18))).foregroundStyle(Z.subtle)
                    .accessibilityHidden(r == nil)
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
                            SectionHead(text: "today’s songs", trailing: "\(today.count)")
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
