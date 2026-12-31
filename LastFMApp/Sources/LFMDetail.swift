import SwiftUI

// The pages: an artist, an album, a track. Each is his story with it first (his plays, his rank, when he found it and
// when he last played it, his tide over the years), then what Last.fm knows (listeners, plays everywhere, words, tags,
// what's like it), then the ways out. Pushed on the tab's own stack, so Back is the system's, where the Duo puts it; a
// page opened from a cover grows out of that cover. Open flat, the story holds the left pane and the rest scrolls on
// the right.
struct RoutePage: View {
    let go: Go
    let space: Namespace.ID
    var body: some View {
        Group {
            switch go.route {
            case .artist(let a): ArtistPage(name: a)
            case .album(let a, let l): AlbumPage(artist: a, album: l)
            case .track(let s): TrackPage(s: s)
            }
        }
        // Turned in whole about its left edge (WP7's page turnstile, PushTurn), never zoomed out of a cover any more.
        .turnstile(0)
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
    }
}
struct ZoomIf: ViewModifier {
    let id: String?
    let space: Namespace.ID
    func body(content: Content) -> some View {
        if let id { content.zoomed(id, space) } else { content }
    }
}

// A page arrives whole (run 185, finding 4 and second review 4: the song page's two buttons stood under the cover, then were pushed
// down three times as "about", the figures and the tide came; the album's song list landed in one order and turned into
// another). Its layout is decided from what is known as it is made: what the last visit kept is there in the first frame.
// What is still being asked for fills the page from the top down: a section is drawn only once everything above it has had
// its answer (there, or not coming), so whatever arrives fades into a place nothing stood in and nothing he is looking at
// moves. An answer still out after `patience` (Last.fm slow or away) stops holding up what is under it.
enum Arrival {
    static let patience: UInt64 = 2_500_000_000
    @MainActor static func fade(_ change: () -> Void) { withAnimation(.linear(duration: W8.fadeIn), change) }
}
struct WaitsFor: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        // The fade alone: around the whole of it the animation took where it stands along, and an album's songs slid down from over the
        // tide as both came (run 281, tap-album 33.34 to 33.52). In a page still unseen, none: it is there when the page is shown.
        content.animation(TurnState.shared.unseen ? nil : .linear(duration: W8.fadeIn)) { $0.opacity(on ? 1 : 0) }.allowsHitTesting(on).accessibilityHidden(!on)
    }
}
// A page that has stood a second with something of it still missing says what is coming: the labels of the figures it waits for,
// faint, in the places the figures will take. From then on every place on it is kept for the visit, whatever comes for it, so
// what is being read stays where it is (run 255, a song's page folded: its figures, its tide and its words each pushed the rest
// about as they came).
private struct PlacesSaidKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var placesSaid: Bool { get { self[PlacesSaidKey.self] } set { self[PlacesSaidKey.self] = newValue } }
}
extension Arrival {
    // No source: own.
    static let named: UInt64 = 1_000_000_000
    // Once the page has landed and stood that long.
    @MainActor static func stood(_ wait: UInt64 = named) async -> Bool {
        await TurnState.settled()
        try? await Task.sleep(nanoseconds: wait)
        return !Task.isCancelled
    }
}
// The parts of a page in the order they are read, until the page has given up waiting (Arrival.patience) and shown what it has:
// what comes after that comes under what is there, never over it.
struct PartOrder<P: Hashable> {
    private var stood: [P]?
    mutating func close(_ there: [P]) { if stood == nil { stood = there } }
    mutating func add(_ there: [P]) { if let s = stood { stood = s + there.filter { !s.contains($0) } } }
    func order(_ all: [P]) -> [P] {
        guard let s = stood else { return all }
        return s.filter(all.contains) + all.filter { !s.contains($0) }
    }
}
// What a figure of a grid is, as far as is known: its value; its place, named, while it is asked for; and, when there turns out to be
// none, nothing at all, or a place left empty if the grid already stands (`held`).
enum Slot {
    static func of(_ value: String?, _ label: String, known: Bool, held: Bool) -> (String, String)? {
        if let value { return (value, label) }
        if !known { return ("–", label) }
        return held ? (" ", " ") : nil
    }
    // "of your 5,254 songs", the widest label a story's grid has: with the count it had last time while the story is read.
    @MainActor private static var counts: [String: Int] = [:]
    @MainActor static func ofYour(_ noun: String, _ st: Story?) -> String {
        if let st, st.of > 0 {
            if counts[noun] != st.of { counts[noun] = st.of; UserDefaults.standard.set(st.of, forKey: "of.your." + noun) }
            return "of your \(number(st.of)) \(noun)"
        }
        let n = counts[noun] ?? UserDefaults.standard.integer(forKey: "of.your." + noun)
        return n > 0 ? "of your \(number(n)) \(noun)" : "of your \(noun)"
    }
    static func typical(_ noun: String) -> String { "of your 9,999 " + noun }
}
extension View {
    // Drawn (faded in where it stands) once `on`: everything above it on the page has settled.
    func waits(for on: Bool) -> some View { modifier(WaitsFor(on: on)) }
}

// How a page lays out: open flat two panes; else one column, with the cover beside the figures where there's width.
struct PageLayout<Head: View, Rest: View>: View {
    let ref: ArtRef?
    // The page's name, for its W8.1 hub header open flat.
    var title: String = ""
    // The artist whose photo is the ground (fetched once, paced, off the main thread; drawn when ready).
    var photoOf: String? = nil
    // The page's name in GroundKept: opened again, it stands on the ground it had.
    var kept: String = ""
    @ViewBuilder let head: (_ wide: Bool) -> Head
    @ViewBuilder let rest: () -> Rest
    @Environment(\.paneLayout) private var pane
    // His place on the page, kept through a fold or a turn (run 185, both reviews: scrolled to an artist's songs, folded and
    // opened again, the page was back at its top; no `keep` reached the page's scroll, so nothing was kept).
    @Environment(\.pageKeep) private var keep
    @State private var scrolled = false
    // The ground the page opened on, kept while it's open (WP7: one picture per visit; run 108, upright: the visit's ground
    // then the cover half a second after the turn, two grounds in one settle).
    @State private var ground: ArtRef?
    // The ground fixed as the page is made, not at its onAppear (run 165 review B, tapO-fine.jpg 17.40-17.45: open flat the
    // artist hub entered for two frames on a light grey ground with dark discs, then cut to its own dark one): until onAppear
    // the page drew `ref` as it then was under one scrim, and the kept ground under another a frame later.
    init(ref: ArtRef?, title: String = "", photoOf: String? = nil, kept: String = "", @ViewBuilder head: @escaping (_ wide: Bool) -> Head, @ViewBuilder rest: @escaping () -> Rest) {
        self.ref = ref; self.title = title; self.photoOf = photoOf; self.kept = kept; self.head = head; self.rest = rest
        // The one it showed the last time it was open, if it was (GroundKept, LFMTap.swift).
        _ground = State(initialValue: GroundKept.shared[kept] ?? ref)
    }
    var body: some View {
        // The width read in the pass that lays the page out: it was measured after, so the first frame of a page (and
        // of a turn) was the narrow layout (run 39 review, fault 1).
        GeometryReader { g in
            let wide = g.size.width > 640
            if pane && !title.isEmpty {
                // Open flat, a Windows 8.1 hub like every other page (fable-audit-1209 fix 3): the name as the header, the
                // head and the rest as sections side by side.
                W8Hub(title: title, sections: [
                    Panel(0, "overview") { head(false) },
                    // As upright, the head is the page's first frame and the rest is made as it comes in (12-24: open flat both were
                    // made before anything moved, and there the page he tapped waits whole for it, sunk under his finger: 473 to 888
                    // ms on the build's machine, against 255 to 400 folded).
                    Panel(1, "") { WithTurn { VStack(alignment: .leading, spacing: S.section) { rest() } } },
                ], width: { $0 == 0 ? 440 : 520 })
                .environment(\.inW8Hub, true)
            } else if pane {
                FoldSplit {
                    Page(scrolled: $scrolled) { head(false).padding(.top, S.head - 8) }
                } right: {
                    // The first sections in the turn's first flat frame; the pages put only what's below the fold in AfterTurn
                    // (fable-audit-1209 fix 1: the page arrived with holes, then filled by popping 0.7-0.8 s later).
                    Page(scrolled: $scrolled, keep: keep) { VStack(alignment: .leading, spacing: S.section) { rest() }.padding(.top, S.section) }
                }
            } else {
                // Open upright the small capitals start on Back's row, as a hub's (capsRow); else 8 pt higher than a plain
                // page: the scroll's own top margin put the small capitals lower than every hub's (gate 2a, item 10).
                Page(capsRow: true, scrolled: $scrolled, keep: keep) {
                    // Lazy: what's below the first screen is laid out as he scrolls, not in the push's first frames.
                    // Less the 8 pt the scroll's stack puts after its top marker: the small capitals sat 8 pt lower than on every
                    // hub (caption top 70 px on hubs, 93 px here; audit item 16).
                    // (The 8 pt no longer comes: a capsRow page's top marker lies over its content.)
                    // Opened by a tap, the head alone is the page's first frame; the rest is built as it comes in (WithTurn).
                    LazyVStack(alignment: .leading, spacing: S.section) { head(wide); WarmPart(1) { AfterTitle { WithTurn { rest() } } } }.padding(.top, TopBar.across() != nil ? 0 : S.head - 8)
                }
            }
        }
        .modifier(BarFade(on: scrolled))
        // Behind the fade, not under it: the page's colour runs to every edge.
        // The artist's photo, else the page's own cover as calm colour (PageGround, LFMCalm.swift): these pages were flat black
        // beside hubs that weren't (a cover under a scrim of 0.92 + 0.5).
        .background { PageGround(ref: ground ?? ref) }
        .onAppear { if ground == nil { ground = ref }; GroundKept.shared.note(kept, ground) }
        .onChange(of: ref?.key) { _, _ in if ground == nil { ground = ref }; GroundKept.shared.note(kept, ground ?? ref) }
        .task(id: photoOf) { if let a = photoOf { await ArtistPhotos.shared.prepare(a) } }
    }
}

// The cover large and flat, as WP7 sets art: no shadow (its 34 pt glow was drawn off screen in every frame of the zoom
// that opens the page).
struct BigCover: View {
    let ref: ArtRef
    let zoom: String?
    var round = false
    var body: some View {
        ArtView(ref, px: 1000, corner: round ? 400 : 14)
            .modifier(SourceIf(id: zoom))
            .background { CoverPlace() }
    }
}
// Its place in the page's own views, for the cover that comes before the page is built (CoverAhead).
private struct CoverPlace: View {
    var body: some View {
        #if canImport(UIKit)
        CoverMark().allowsHitTesting(false).accessibilityHidden(true)
        #else
        EmptyView()
        #endif
    }
}
struct SourceIf: ViewModifier {
    let id: String?
    func body(content: Content) -> some View { if let id { content.zoomSource(id) } else { content } }
}

// His figures with it, then Last.fm's. "–" until each is known.
struct StoryFigures: View {
    let story: Story?
    let noun: String               // "artists", "albums", "songs"
    var extra: [(String, String)] = []
    // The big "your plays" alone, the grid alone, or both (beside a cover upright the grid goes under it, full width).
    enum Part { case all, hero, grid }
    var part: Part = .all
    @Environment(\.placesSaid) private var said
    // The page named its places before the story was in: they are kept for the visit.
    @State private var held = false
    var body: some View {
        let st = story
        VStack(alignment: .leading, spacing: S.inner) {
            if part != .grid { hero(st) }
            if part != .hero { grid(st) }
        }
        .onChange(of: said && st == nil, initial: true) { _, w in if w, !held { held = true } }
    }
    @ViewBuilder private func hero(_ st: Story?) -> some View {
            VStack(alignment: .leading, spacing: S.pair) {
                // Its place held until known, never a big dash (review 2026-11-14, item 4); none yet is a first listen.
                if st?.plays == 0, held {
                    // (In the place the page has been keeping for a figure.)
                    Text("0").font(.zune(size: WP.pt(64), .thin)).lineLimit(1).hidden()
                        .overlay(alignment: .bottomLeading) { Text("first listen").font(.zune(size: WP.flat() ? 42.667 : WP.pt(30), .light)).foregroundStyle(.white).lineLimit(1).fixedSize() }
                } else if st?.plays == 0 {
                    // Words, not a figure, at the size of the figures beside it (Figure's 30 px: 24 pt), on up to two lines, never
                    // cut ("first list…", run 157 lfm-track folded). At 42.667 px it stood as large as a title (12-23).
                    Text("first listen").font(.zune(size: WP.flat() ? 42.667 : WP.pt(30), .light)).foregroundStyle(.white).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                } else {
                    // Nothing drawn until his plays are known, and the figure set in one step when they are: the stand-in "0"
                    // cross-faded into the count as the part came in ("0 your plays" under 24,935, run 185 second review 4).
                    Text(st.map { number($0.plays) } ?? "0").font(.zune(size: WP.pt(64), .thin)).monospacedDigit().foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .contentTransition(.identity)
                        .opacity(st == nil ? 0 : 1)
                        .transaction { $0.animation = nil }
                }
                // PhoneTextSubtleStyle (20 px Regular, the subtle colour), as every label under a figure is Regular: under the
                // big ones it was Light, and read fainter than the small figures' labels beside it.
                Text(st?.plays == 1 ? "your play" : "your plays").font(.zune(size: WP.pt(20))).foregroundStyle(Z.subtle).opacity(st?.plays == 0 ? 0 : st == nil ? 0.45 : 1)
            }
            // No fade of its own: the page sets it at once before its turn-in is pictured, and with WinJS's fadeIn when it
            // lands after (fidelity-audit-1214 F24: a 0.2 s fade here was mid-way when the turn-in's picture was taken 50 ms
            // after the story came, so the page turned in with a hole and the figure popped in at the swap).
            // His plays lead the page's entrance (Enters): hidden, its place kept, until the page has landed and the story is
            // in, then risen in first, the grid's figures after it (run 173 review, #34).
            .enters(0, ready: st != nil || said)
            .accessibilityElement(children: .combine)
    }
    // One grid from the first frame, waiting or filled: the same places in the same columns ("–", drawn as nothing or as a
    // faint label, until each is known), Last.fm's shown no sooner than the phone's own.
    @ViewBuilder private func grid(_ st: Story?) -> some View {
        let items = figures(st)
        if !items.isEmpty { FigureGrid(items: items, typical: st == nil || held ? Slot.typical(noun) : "") }
    }
    private func figures(_ st: Story?) -> [(String, String)] {
        let of = Slot.ofYour(noun, st)
        let world = st == nil && !said ? extra.map { ("–", $0.1) } : extra
        if let st, st.plays == 0, !held { return world }
        let none = st?.plays == 0
        // (Never played: what everyone's figures say first, the places kept for the rest empty after them, no hole between.)
        if none { return world + Array(repeating: (" ", " "), count: 4) }
        return [
            // "of 1,071 artists": "of your …" was the longest label and set one column folded (run 88's artist page).
            Slot.of(st?.rank.map { "#\(number($0))" }, of, known: st != nil, held: held),
            Slot.of(st?.first.map(dateShort), "first played", known: st != nil, held: held),
            Slot.of(st?.last.map(ago), "last played", known: st != nil, held: held),
            Slot.of(st?.secs.map(duration), "listening", known: st != nil, held: held),
        ].compactMap { $0 } + world
    }
}

// One head for all three pages: the name, then the cover with its byline and his figures. Upright open the cover is
// beside them; folded it is above them; open flat the left pane holds all of it, the cover at the pane's width.
struct PageHead<Byline: View>: View {
    let title: String
    let ref: ArtRef
    let wide: Bool
    let story: Story?
    let noun: String
    var extra: [(String, String)] = []
    // The artist's page has no cover in front (WP7's and Zune HD's artist pages: the photo is the ground, the name is the
    // title, the lists are the page): his figures lead under the name.
    var cover = true
    @ViewBuilder let byline: () -> Byline
    @Environment(\.paneLayout) private var pane
    @Environment(\.pageWidth) private var width
    // Inside a W8.1 hub, whose header already names the page.
    @Environment(\.inW8Hub) private var inHub
    // The cover's side, folded and upright: beside his figures, or for a song beside its names (CoverAhead asks before the page is).
    static func coverSide(song: Bool, wide: Bool, width: CGFloat) -> CGFloat {
        wide ? (song ? 280 : 248) : min(168, max(120, (width - S.margin * 2) * 0.4))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: S.head) {
            // WP7's application title over the page's name: what kind of page it is.
            if !inHub {
            VStack(alignment: .leading, spacing: 0) {
                // Open upright on Back's row, beside it (the hubs' place); else at the top margin.
                let across = !pane && TopBar.across() != nil
                AppTitle(text: noun == "artists" ? "artist" : noun == "albums" ? "album" : "song")
                    .frame(height: across ? PageCaps.height : nil, alignment: .center)
                    .padding(.leading, across ? 64 : 0)
                HubTitle(text: title, size: WP.pt(72))
            }
            }
            AfterTitle {
                if !cover {
                    VStack(alignment: .leading, spacing: S.inner) {
                        byline()
                        figures
                    }
                } else if wide && !pane {
                    // An artist's or album's figures all stand beside the cover, two across, as tall as it is (12-23, thing 4: "a
                    // void to the right of the cover", with the same six figures in a band of their own under it). A song has
                    // its heart, artist, album and time there already, so its grid goes across the page under both.
                    if noun != "songs" {
                        HStack(alignment: .top, spacing: S.figures) {
                            BigCover(ref: ref, zoom: nil).frame(width: Self.coverSide(song: false, wide: true, width: width), height: Self.coverSide(song: false, wide: true, width: width))
                            VStack(alignment: .leading, spacing: S.inner) {
                                byline()
                                StoryFigures(story: story, noun: noun, extra: extra)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).clearOfStrip()
                        }
                    } else {
                    VStack(alignment: .leading, spacing: S.section) {
                        HStack(alignment: .top, spacing: S.figures) {
                            BigCover(ref: ref, zoom: nil).frame(width: Self.coverSide(song: true, wide: true, width: width)).enters(0)
                            VStack(alignment: .leading, spacing: S.inner) {
                                byline().enters(0)
                                StoryFigures(story: story, noun: noun, extra: extra, part: .hero).clearOfStrip()
                            }
                        }
                        StoryFigures(story: story, noun: noun, extra: extra, part: .grid).clearOfStrip()
                    }
                    }
                } else if pane {
                    VStack(alignment: .leading, spacing: S.inner) {
                        BigCover(ref: ref, zoom: nil).frame(maxWidth: 360)
                        byline()
                        figures
                    }
                } else {
                    // Folded and upright: WP7's album and song pages, the cover at the left (about a third of the width)
                    // with what it is and his plays beside it, the rest under both. A 300 pt cover put "your plays" under
                    // the fold (Richard's song page, 11-27): what he came for shows without a scroll.
                    let coverW = Self.coverSide(song: noun == "songs", wide: false, width: width)
                    VStack(alignment: .leading, spacing: S.inner) {
                        HStack(alignment: .top, spacing: S.gap + 4) {
                            BigCover(ref: ref, zoom: nil).frame(width: coverW, height: coverW).enters(0)
                            // The byline too ends short of the strip (run 185, finding 10: "the one you play mos", cut by the
                            // clock's column; only his plays under it stopped short).
                            VStack(alignment: .leading, spacing: S.inner) {
                                byline().enters(0)
                                StoryFigures(story: story, noun: noun, extra: extra, part: .hero)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).clearOfStrip()
                        }
                        // Under the cover the grid is below Back's foot, where the page runs on under the strip: the page's
                        // width, so an artist's and an album's six figures stand two across as a song's do (folded they ran
                        // down one column with the right half empty: "of your 1,085 artists" missed two columns by a few
                        // points of the strip's inset, second review 11). Beside the box (a short cover) it still stops short.
                        StoryFigures(story: story, noun: noun, extra: extra, part: .grid).clearOfBox()
                    }
                }
            }
            .padding(.horizontal, S.margin)
        }
    }
    private var figures: some View { StoryFigures(story: story, noun: noun, extra: extra).clearOfStrip() }
}

// The tide section: the spikes when there are years of plays, a dot for each month when there are few.
struct YourTide: View {
    let story: Story
    let tint: Color
    // The colour it was drawn in before the cover's own came (and how far the new one has faded in over it): the tide was
    // drawn in the accent's violet and cut to the cover's amber in one frame half a second after the page landed (run 165
    // review, tapU-fine.jpg 23.75). It now fades from one to the other over 250 ms (WinJS fadeIn).
    // Whether `tint` is the cover's own colour (not the stand-in accent while the cover's is worked out).
    var known = true
    @State private var drawn: Color?
    @State private var old: Color?
    @State private var mix: Double = 1
    // The first cover colour it is drawn in stays (run 172 review item 1 and P2: it still changed after landing, dark red to
    // amber upright and teal to violet open flat, as a later cover, or none yet, came for the page). Only a stand-in drawn
    // before any cover colour was known gives way, once, by the fade.
    @State private var locked: Color?
    var body: some View {
        let few = story.plays < 50 || story.months.values.filter { $0 > 0 }.count < 6
        if TideRule.shows(months: story.months.values.filter { $0 > 0 }.count) {
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: "your tide")
                ZStack {
                    if let old { shape(few, old) }
                    shape(few, locked ?? drawn ?? tint).opacity(old == nil ? 1 : mix)
                }
                .card()
            }
            .padding(.horizontal, S.margin)
            .onAppear { if known, locked == nil, drawn == nil { locked = tint } }
            .onChange(of: tint) { was, now in
                guard locked == nil else { return }
                old = drawn ?? was; drawn = now; mix = 0
                if known { locked = now }
                withAnimation(.linear(duration: W8.fadeIn)) { mix = 1 } completion: { old = nil }
            }
        }
    }
    @ViewBuilder private func shape(_ few: Bool, _ c: Color) -> some View {
        if few { SparseTide(months: story.months, tint: c) } else { Tide(months: story.months, tint: c) }
    }
}

// The tide on a page that may still be waiting for it: its place kept, empty, once the page has named what it waits for.
struct TidePlace: View {
    let story: Story?
    let tint: Color
    var known = true
    // Part of its page's entrance (Enters).
    var entrance: Int? = nil
    // Kept even when there turns out to be no tide (what stands under it is on the page already).
    var firm = true
    @Environment(\.placesSaid) private var said
    // Two years of nothing much, to be as tall as any.
    private static let stand: Story = {
        let m = LocalDay.month(LocalDay.today)
        return Story(plays: 600, of: 0, months: Dictionary(uniqueKeysWithValues: (0..<24).map { (m - $0, 25) }))
    }()
    // The page named its places before the story was in.
    @State private var held = false
    var body: some View {
        let waits = held || (said && story == nil)
        let there = story.map { $0.plays > 0 && TideRule.shows(months: $0.months.values.filter { $0 > 0 }.count) } ?? false
        let keep = waits && (firm || there || story == nil)
        if keep || there {
            ZStack(alignment: .topLeading) {
                if keep { YourTide(story: Self.stand, tint: .clear).hidden().accessibilityHidden(true) }
                if there, let story {
                    if let entrance { YourTide(story: story, tint: tint, known: known).enters(entrance) } else { YourTide(story: story, tint: tint, known: known) }
                }
            }
            .onChange(of: waits, initial: true) { _, k in if k, !held { held = true } }
        }
    }
}

// Few plays: one dot for each month played on the same time axis, its size the month's plays.
struct SparseTide: View {
    let months: [Int: Int]
    let tint: Color
    var height: CGFloat = 64
    var body: some View {
        if let first = months.keys.min() {
            let last = max(LocalDay.month(LocalDay.today), months.keys.max() ?? first)
            let span = max(last - first + 1, 2)
            let peak = max(months.values.max() ?? 1, 1)
            let busiest = months.max { $0.value < $1.value }?.key ?? first
            VStack(alignment: .leading, spacing: S.pair * 2) {
                Canvas { ctx, size in
                    let mid = size.height / 2
                    ctx.fill(Path(roundedRect: CGRect(x: 0, y: mid - 0.5, width: size.width, height: 1), cornerRadius: 0.5), with: .color(.white.opacity(0.14)))
                    for m in months.keys.sorted() where (months[m] ?? 0) > 0 {
                        let x = 11 + CGFloat(m - first) / CGFloat(span - 1) * (size.width - 22)
                        let d = 6 + 16 * CGFloat(sqrt(Double(months[m] ?? 0) / Double(peak)))
                        ctx.fill(Path(CGRect(x: x - d / 2, y: mid - d / 2, width: d, height: d)), with: .color(tint))
                    }
                }
                .frame(height: height)
                YearAxis(from: first, months: span)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Your plays by month since \(monthName(first)). Busiest: \(monthName(busiest)), \(months[busiest] ?? 0) plays.")
        }
    }
}

// The tags as one quiet line: they open nothing, so they don't look like they do.
// Tags, each one a way to its own page (fable-audit-1209 §2 item 3).
struct TagLine: View {
    let tags: [String]
    @Environment(\.openRoute) private var open
    var body: some View {
        FlowRow(spacing: 14) {
            ForEach(tags, id: \.self) { t in
                Button { open.tag(t) } label: { Text(t).font(.zune(.subheadline)).foregroundStyle(.white.opacity(0.85)).frame(minHeight: 32) }
                    .buttonStyle(Tilt())
            }
        }
    }
}
// Words laid left to right, wrapping.
struct FlowRow: Layout {
    var spacing: CGFloat = 12
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 400
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > w { x = 0; y += line + 4; line = 0 }
            x += s.width + spacing; line = max(line, s.height); maxX = max(maxX, x - spacing)
        }
        return CGSize(width: min(w, maxX), height: y + line)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX, y = b.minY, line: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > b.minX, x + s.width > b.maxX { x = b.minX; y += line + 4; line = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; line = max(line, s.height)
        }
    }
}

// A tag's page: its top artists, albums and songs on Last.fm, as a pivot (a W8 hub open flat), his own plays beside them.
struct TagPage: View {
    let tag: String
    @State private var page = 0
    @State private var artists: [Entry] = []
    @State private var albums: [Entry] = []
    @State private var tracks: [Entry] = []
    @State private var loaded = false
    // Which of its three questions Last.fm didn't answer (never "nothing under this tag" of one that wasn't asked).
    @State private var away: Set<Int> = []
    var body: some View {
        HubPivot(title: tag, page: $page, panels: [
            Panel(0, "artists") { list(artists, 0) },
            Panel(1, "albums") { list(albums, 1) },
            Panel(2, "songs") { list(tracks, 2) },
        ])
        .environment(\.hubName, tag)
        .background { Backdrop(ref: Ground.hubs.pick?.ref) }
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: tag) { await load() }
        .onReceive(NotificationCenter.default.publisher(for: PullRefresh.name)) { _ in Task { await load() } }
    }
    @ViewBuilder private func list(_ items: [Entry], _ i: Int) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if items.isEmpty { if loaded { Text(!away.contains(i) ? "Last.fm has nothing under this tag yet." : Net.shared.online ? "Last.fm isn’t answering. Pull down to ask again." : "You’re offline.").font(.zune(.body)).foregroundStyle(S.soft).clearOfStrip() } else { WPDots() } }
            // His own plays of each, and nothing for one he has never played (every row ended in "0").
            ForEach(items) { e in EntryRow(e: e, context: "tag", trailing: e.plays > 0 ? nil : "") }
        }
        .padding(.horizontal, S.margin)
    }
    private func load() async {
        func parse(_ j: J?, _ key: String, _ inner: String, _ kind: Kind) -> [Entry] {
            guard let j else { return [] }
            return j[key][inner].array.enumerated().compactMap { i, x in
                let name = x["name"].text
                guard !name.isEmpty else { return nil }
                let artist = kind == .artists ? name : (x["artist"]["name"].string ?? x["artist"].text)
                return Entry(kind: kind, artist: artist, album: kind == .albums ? name : "", track: kind == .tracks ? name : "",
                             plays: 0, image: Scrobble.bestImage(x["image"]), rank: i + 1)
            }
        }
        // What was kept from the last visit first, then the fresh answer in place.
        async let a = try? LastFM.shared.call("tag.gettopartists", ["tag": tag, "limit": "30"], fresh: 86400)
        async let b = try? LastFM.shared.call("tag.gettopalbums", ["tag": tag, "limit": "30"], fresh: 86400)
        async let c = try? LastFM.shared.call("tag.gettoptracks", ["tag": tag, "limit": "30"], fresh: 86400)
        let (ja, jb, jc) = await (a, b, c)
        let db = HistoryDB.reader
        let la = await db.withHis(parse(ja, "topartists", "artist", .artists))
        let lb = await db.withHis(parse(jb, "albums", "album", .albums))
        let lc = await db.withHis(parse(jc, "tracks", "track", .tracks))
        withAnimation(.linear(duration: W8.fadeIn)) {
            artists = la; albums = lb; tracks = lc
            away = Set([ja, jb, jc].enumerated().filter { $0.element == nil }.map(\.offset))
            loaded = true
        }
    }
}

// MARK: - Artist

struct ArtistPage: View {
    let name: String
    @Environment(\.openRoute) private var open
    @State private var story: Story?
    @State private var info: ArtistInfo?
    @State private var cover: ArtRef?
    init(name: String) {
        self.name = name
        // What the row he pressed showed, and what this page found the last time it opened: there in the first frame.
        _cover = State(initialValue: Self.kept[name]?.cover ?? Seed.art[name])
        // ...or what was read as his finger came down on the row (Ahead, LFMTap.swift): his figures in the page's first build.
        _story = State(initialValue: Self.kept[name]?.story ?? Ahead.story(artist: name))
        // The rest of the last visit too (Last.fm's page, its songs, who is like them): opened again, the page is whole in
        // its first frame and nothing on it waits.
        let m = Self.keptMore[name]
        _info = State(initialValue: m?.info)
        _theirs = State(initialValue: m?.theirs ?? [])
        _mineOnTheirs = State(initialValue: m?.mine ?? [:])
        _similar = State(initialValue: m?.similar ?? [])
        _lead = State(initialValue: m?.lead)
        _infoIn = State(initialValue: m != nil)
        _similarIn = State(initialValue: m?.similar != nil)
        _mixIn = State(initialValue: m?.similar != nil)
    }
    @MainActor static var kept: [String: (cover: ArtRef?, story: Story?)] = [:]
    struct More { var info: ArtistInfo?; var theirs: [Entry] = []; var mine: [String: Int] = [:]; var similar: [Entry]?; var lead: String? }
    @MainActor static var keptMore: [String: More] = [:]
    // His story with the artist asked for at the tap (run 114 gate: open upright it came after the page was pictured,
    // which turned in as dashes); the page takes it if it's in by its first frame or awaits the same answer.
    @MainActor static var early: [String: Task<Story, Never>] = [:]
    // Last.fm's page for the artist (listeners, plays everywhere, top songs) asked for at the tap too (run 116 gate: the two
    // Last.fm figures were dashes for 0.6 s after the turn-in, and filled in one step).
    @MainActor static var earlyInfo: [String: Task<ArtistInfo, Never>] = [:]
    @MainActor static func prefetch(_ name: String) {
        if earlyInfo[name] == nil { earlyInfo[name] = Task.detached(priority: .userInitiated) { await ArtistInfo.load(name) } }
        guard kept[name]?.story == nil, early[name] == nil else { return }
        let median = LengthFill.shared.median
        let asked = CACurrentMediaTime()
        early[name] = Task.detached(priority: .userInitiated) {
            let began = CACurrentMediaTime(), s = await HistoryDB.pages.story(artist: name, median: median), done = CACurrentMediaTime()
            #if canImport(UIKit)
            await MainActor.run { HitchLog.shared.note(String(format: "story: begun %.0f ms after it was asked for, in after %.0f, told after %.0f", (began - asked) * 1000, (done - asked) * 1000, (CACurrentMediaTime() - asked) * 1000)) }
            #endif
            return s
        }
    }
    @State private var similar: [Entry]
    @State private var theirs: [Entry]
    @State private var mineOnTheirs: [String: Int]
    @State private var which = 0
    // What has had its answer (Arrival): Last.fm's page, the mix, who is like them; and whether the wait is over.
    @State private var infoIn: Bool
    @State private var similarIn: Bool
    @State private var mixIn: Bool
    @State private var late = false
    // What the line under the lead album may say, once it is known to be true of the album shown: "the one you play most"
    // only of his most played album of theirs, "their best known" only of Last.fm's first. Until then the line is empty,
    // its place kept (run 185, second review 4: it read "their best known", then the cover and the words changed after landing).
    @State private var lead: String?
    var body: some View {
        let ref = cover ?? ArtRef(artist: name, album: "", url: nil)
        // From the top down (Arrival): his own songs settle the songs' place at once; with none of his, Last.fm's decide it.
        let storyIn = story != nil || late
        let songsIn = storyIn && (!(story?.top.isEmpty ?? true) || infoIn || late)
        let aboutIn = songsIn && (infoIn || late)
        let mixedIn = aboutIn && (mixIn || late)
        let allIn = mixedIn && (similarIn || late)
        // Zune HD's artist page: the artist's photo behind the whole page (the album cover until one is ready, or if
        // there's none).
        // The artist's photo or a plain dark ground, never the cover blown up behind the cover (Richard, 11-27 on the song
        // page: "this doesn't work either"; WP backgrounds ruling: the artist's photo, never the foreground art again).
        // No photo (Deezer has none for many of his artists): their cover, muted, as the ground, never a pitch-black page
        // (audit item 16; the artist page has no cover in front, so the cover is never behind itself).
        // ...and until the cover is known, the visit's ground: upright it went grey wash → black → purple as they landed
        // (run 107 gate, tap-artist-portrait 23.75-24.00 s).
        PageLayout(ref: ArtistPhotos.shared.photo(name) ?? cover, title: name, kept: GroundKept.artist(name)) { wide in
            // Richard, 11-27: "the artist page looks off". WP7/Zune's artist page: the name as the title (cut at the strip),
            // the photo as the ground, his own figures first (his plays, rank, first and last listened, time), then his
            // history with them, the songs, the albums, about, and who's related, as plain lists on the 12/24 grid.
            PageHead(title: name, ref: ref, wide: wide, story: story, noun: "artists", extra: [
                // Their places held from the first frame ("–" until Last.fm answers), so the grid never grows under him
                // (audit item 10: the page assembled in four steps).
                (info?.listeners.map(compact) ?? "–", "listeners"),
                (info?.plays.map(compact) ?? "–", "plays on Last.fm"),
            ]) { most }
            // Press and hold the page's head: its menu, "pin to start" (12-08: pinned from the thing's own menu, never a button).
            .pinsToStart(.page(PinRef(kind: .artist, artist: name, album: cover?.album ?? "", image: cover?.url))) { EmptyView() }
        } rest: {
            TidePlace(story: story, tint: ArtStore.shared.palette(ref)?.vivid.color ?? S.accent, known: ArtStore.shared.palette(ref) != nil, entrance: 8)
            // The songs come with the tide over them, never before it, and never over a place the tide has yet to take (run
            // 185, O2, open flat: the list stood under an empty 240 pt for 0.4 s before "your tide" came into it; the songs'
            // entrance was decided before there were any, so they were simply there, while the tide's began as it arrived).
            topTracks.waits(for: storyIn)
            AfterTurn {
            Group { if let st = story { Panorama(title: "albums", items: st.albums) } }.waits(for: songsIn)
            about.waits(for: songsIn)
            // Zune's Mixview, where it began: the artist in the middle, the eight most like them around, his plays as the
            // lines; the rest of Last.fm's list after it, so nothing the row showed is lost.
            MixView(artist: name, center: ref, settled: $mixIn).padding(.horizontal, S.margin).waits(for: aboutIn)
            Panorama(title: similar.count >= 3 ? "more like them" : "similar", items: similar.count >= 3 ? Array(similar.dropFirst(MixView.most)) : similar) { e in e.plays > 0 ? "You: \(plays(e.plays))" : "New to you" }
                .waits(for: mixedIn)
            WaysOut(what: .artist, artist: name, lastfm: info?.url.flatMap(URL.init(string:))).padding(.horizontal, S.margin).waits(for: allIn)
            }
        }
        .task(id: name) { await load() }
        .task(id: name) { try? await Task.sleep(nanoseconds: Arrival.patience); if !late { Arrival.fade { late = true } } }
        .onReceive(NotificationCenter.default.publisher(for: PullRefresh.name)) { _ in Task { await load() } }
        .task(id: name) { await ArtistPhotos.shared.prepare(name) }
    }
    // The album of theirs he plays most, whose cover leads the page (#67: the page had no picture at all in any posture; Last.fm
    // has served none of artists since 2019, and the photo, when there is one, is the ground). A tap opens it.
    @ViewBuilder private var most: some View {
        if let c = cover, !c.album.isEmpty {
            Opens(route: .album(name, c.album), seed: c) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(c.album).font(.zune(.title2, .light)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.leading)
                    // (Folded it has about 165 pt beside the cover; one line there, two where it is narrower.)
                    // Never cut ("the one you play mos" folded, "the one you play…" open flat, run 185): on two lines where one
                    // is too narrow. The room of the longer wording is held whichever it turns out to be.
                    ZStack(alignment: .topLeading) {
                        Text("the one you play most").hidden()
                        if let lead { Text(lead) }
                    }
                    .font(.zune(size: WP.pt(18))).foregroundStyle(Z.subtle).lineLimit(2).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
    @ViewBuilder private var topTracks: some View {
        let mine = story?.top ?? []
        if !mine.isEmpty || !theirs.isEmpty {
            // An artist he has never played has no "yours": the page opens on Last.fm's songs, said in the heading, with no
            // choice that leads to an empty list (run 185, second review 14: Kestrel Bloom opened on "yours" with nothing under it).
            // With songs of his the choice is there from the first frame (SongsRule); "on last.fm" says what it is waiting for, or
            // that Last.fm isn't answering, if he goes there before there is a list.
            let rule = SongsRule(his: mine.count, theirs: theirs.count, picked: which, asked: infoIn, heard: info?.listeners != nil)
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: "songs", trailing: rule.choice ? nil : "on last.fm")
                if rule.choice {
                    Segments(items: [0, 1], selection: $which, fill: true) { $0 == 0 ? "yours" : "on last.fm" }
                        .padding(.bottom, S.pair)
                }
                // (Whose they are is the page's title; under a song of his, the album he plays it from. The artist's name stood under
                // every row.)
                switch rule.shows {
                case .his:
                    ForEach(mine) { e in EntryRow(e: e, context: "mine", under: e.album) }
                case .theirs:
                    ForEach(theirs) { e in
                        let you = mineOnTheirs[e.track.lowercased()] ?? 0
                        EntryRow(e: Entry(kind: .tracks, artist: e.artist, album: e.album, track: e.track, plays: you, image: e.image, rank: e.rank),
                                 context: "theirs", trailing: you > 0 ? nil : " ", under: mine.first { $0.track.lowercased() == e.track.lowercased() }?.album ?? "")
                    }
                case .waiting: WPDots()
                case .none: Text("Last.fm lists no songs for them.").font(.zune(size: WP.pt(19))).foregroundStyle(Z.subtle)
                case .away: Text(Net.shared.online ? "Last.fm isn’t answering." : "You’re offline.").font(.zune(size: WP.pt(19))).foregroundStyle(Z.subtle)
                }
            }
            .padding(.horizontal, S.margin)
            // Its entrance decided as it arrives, as the tide's is (one step after it).
            .enters(9)
        }
    }
    @ViewBuilder private var about: some View {
        if let info, info.bio != nil || !info.tags.isEmpty {
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: "about")
                if let bio = info.bio { AboutText(text: bio) }
                // The whole of it on a page of its own (warden #84; fable-audit-1209 §2 item 8), when there's more than the
                // summary: WP's HyperlinkButton, lowercase words in the accent.
                if let full = info.bioFull, full.count > (info.bio?.count ?? 0) + 40 {
                    Button { open.bio(name) } label: {
                        Text("biography").font(.zune(size: WP.pt(20))).foregroundStyle(.white).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(Press())
                }
                if !info.tags.isEmpty { TagLine(tags: info.tags) }
            }
            .padding(.horizontal, S.margin)
        }
    }
    // Everything is asked for at once and laid out after the push (see afterPush), in two goes: his story and
    // Last.fm's page, then the similar artists with their covers. It came in nine and more separate changes, each
    // building the whole page again, most of them inside the zoom (run 49 gate: 380-1600 ms without a frame).
    private func load() async {
        let opened = Date()
        let median = LengthFill.shared.median
        // What Last.fm said last time, in the first frame (any age; the fresh answer replaces it in place, 12-09).
        if info == nil { let k = await ArtistInfo.load(name, keptOnly: true); if k.listeners != nil { info = k } }
        let pre = Self.early.removeValue(forKey: name)
        let preInfo = Self.earlyInfo.removeValue(forKey: name)
        async let st = pre?.value ?? HistoryDB.pages.story(artist: name, median: median)
        let coverTask = Task.detached(priority: .userInitiated) { [name] in await ArtistArt.ref(name) }
        let infoTask = preInfo ?? Task.detached(priority: .userInitiated) { [name] in await ArtistInfo.load(name) }
        // Last.fm's page with its cover and his own plays of its top songs.
        let theirTask = Task.detached(priority: .userInitiated) { [name] in
            let i = await infoTask.value
            return (i, await HistoryDB.reader.playsOf(artist: name, tracks: i.top.map(\.track)))
        }
        // His own story (the phone's history, quick) before the page turns in: it turns in whole (PushTurn waits for this).
        let story0 = await st
        guard !Task.isCancelled else { return }
        // The album that leads the page, with his story and before the turn: his most played of theirs is a question to the
        // phone, as quick as the story (run 185, second review 4: the cover the row showed turned into another album 0.4 s after the
        // page had landed, and "their best known" into "the one you play most").
        let own = story0.plays > 0 ? await HistoryDB.pages.cover(of: name) : nil
        guard !Task.isCancelled else { return }
        // He is looking at the page from the moment it begins to come in, not only once it has landed (run 198, tap-twice-portrait
        // 49.5: Glass Harbor came in with the row's "Paper Machines" and turned into "Electric Rivers" over 0.4 s): the cover is changed
        // now, before the page is shown, or not at all; once he is looking at one it stays for the visit.
        if let own, let u = own.url, cover == nil || (!TurnState.shared.quiet && !TurnState.shared.arriving && cover?.album != own.album) {
            cover = ArtRef(artist: name, album: own.album, url: u)
        }
        let set = {
            story = story0
            if let own, own.url != nil, cover?.album == own.album { lead = "the one you play most" }
        }
        // What Last.fm said, in one step. `cv`: a cover only where the page has none yet: the one he is looking at stays (see above).
        // Its top tracks each with his own plays of it, and covers from his history where he has them.
        let told = { (i: ArtistInfo, mine: [String: Int], cv: ArtRef) in
            let cover0 = cover ?? cv
            var t = i.top
            for k in t.indices {
                if let hit = story0.top.first(where: { $0.track.lowercased() == t[k].track.lowercased() }) { t[k] = t[k].with(album: hit.album, image: hit.image) }
                else { t[k] = t[k].with(album: cover0.album, image: cover0.url) }
            }
            if cover == nil { cover = cv }
            // Last.fm's first album, for an artist he hasn't played: said only of that album.
            if lead == nil, story0.plays == 0, cover?.album == cv.album, !cv.album.isEmpty { lead = "their best known" }
            // An answer that didn't come (listeners unknown) never takes the place of one that was kept.
            if i.listeners != nil || info == nil { info = i }
            mineOnTheirs = mine
            if !t.isEmpty || theirs.isEmpty { theirs = t }
            infoIn = true
        }
        // The whole page at once if Last.fm is as quick (PushTurn.soon); else his own part first, and Last.fm's faded in after the push.
        let quick = infoIn ? nil : await PushTurn.shared.soon(theirTask)
        let quickCover = quick == nil ? nil : story0.plays > 0 && cover != nil ? cover : await PushTurn.shared.soon(coverTask)
        guard !Task.isCancelled else { return }
        let all = {
            set()
            if let quick { told(quick.0, quick.1, quickCover ?? cover ?? ArtRef(artist: name, album: "", url: nil)) }
        }
        // Faded in (WinJS fadeIn) if it lands after the page has turned in (run 105: the figures popped at 25.35 s); before,
        // set at once so the turn-in's picture already has them (run 110).
        if TurnState.shared.quiet { withAnimation(.linear(duration: W8.fadeIn)) { all() } } else { all() }
        PushTurn.shared.pageReady()
        let cv = await coverTask.value, (i, mine) = await theirTask.value
        if quick == nil || (cover == nil && cv.url != nil) {
            await afterPush(opened)
            guard !Task.isCancelled else { return }
            // Faded in (WinJS fadeIn, 250 ms linear), never cut in (run 102 gate: lists and figures popped in together).
            withAnimation(.linear(duration: W8.fadeIn)) { told(i, mine, cv) }
        }
        // The next visit leads with his most played album, whatever this one showed.
        Self.kept[name] = (own.flatMap { o in o.url.map { ArtRef(artist: name, album: o.album, url: $0) } } ?? cover, story)
        if Self.keptMore.count > 120 { Self.keptMore.removeAll() }
        Self.keptMore[name] = More(info: info, theirs: theirs, mine: mineOnTheirs, similar: Self.keptMore[name]?.similar,
                                   lead: own?.url != nil ? "the one you play most" : lead)
        // Similar artists, his plays of each and their covers, shown together (under the fold in every posture: the page never waits for them).
        let counts = await HistoryDB.reader.playsOf(artists: i.similar.map(\.name))
        var sim = i.similar.prefix(14).map { Entry(kind: .artists, artist: $0.name, album: "", track: "", plays: counts[$0.name.lowercased()] ?? 0) }
        for k in sim.indices {
            let r = await ArtistArt.ref(sim[k].artist)
            if Task.isCancelled { return }
            sim[k] = sim[k].with(album: r.album, image: r.url)
        }
        guard !Task.isCancelled else { return }
        withAnimation(.linear(duration: W8.fadeIn)) { similar = sim; similarIn = true }
        Self.keptMore[name]?.similar = sim
    }
}

// MARK: - Album

struct AlbumPage: View {
    let artist: String
    let album: String
    // His story with an album, kept from the last visit: opened again, its figures are there in the first frame.
    @MainActor static var kept: [String: Story] = [:]
    init(artist: String, album: String) {
        self.artist = artist; self.album = album
        _story = State(initialValue: Self.kept[artist.lowercased() + "|" + album.lowercased()])
        // The cover the row he pressed showed: there, and its colours the page's ground, in the first frame.
        _image = State(initialValue: Seed.art[artist + "|" + album]?.url)
        // Last.fm's page for it as the last visit had it (its songs in order, its words): there in the first frame too.
        let k = Self.keptInfo[artist.lowercased() + "|" + album.lowercased()]
        _info = State(initialValue: k)
        _infoIn = State(initialValue: k != nil)
    }
    @MainActor static var keptInfo: [String: AlbumInfo] = [:]
    @State private var story: Story?
    @State private var info: AlbumInfo?
    @State private var image: String?
    // Last.fm has answered for the album (Arrival); the wait for it is over; and the songs were shown from his own plays
    // because it hadn't, so they stay in that order for the visit.
    @State private var infoIn: Bool
    @State private var late = false
    @State private var ownOrder = false
    var body: some View {
        let ref = ArtRef(artist: artist, album: album, url: image)
        let storyIn = story != nil || late
        let allIn = storyIn && (infoIn || late)
        // No artist photo: the cover's own colours (PageGround), never the cover itself behind itself and never pitch black.
        PageLayout(ref: ArtistPhotos.shared.photo(artist) ?? (image == nil ? nil : ref), title: album, photoOf: artist, kept: GroundKept.album(artist, album)) { wide in
            PageHead(title: album, ref: ref, wide: wide, story: story, noun: "albums", extra: [
                // Their places held from the first frame ("–" until Last.fm answers), so the grid never grows under him
                // (audit item 10: the page assembled in four steps).
                (info?.listeners.map(compact) ?? "–", "listeners"),
                (info?.plays.map(compact) ?? "–", "plays on Last.fm"),
            ]) { by }
            // Press and hold the page's head: its menu, "pin to start" (12-08: pinned from the thing's own menu, never a button).
            .pinsToStart(.page(PinRef(kind: .album, artist: artist, album: album, image: image))) { EmptyView() }
        } rest: {
            TidePlace(story: story, tint: ArtStore.shared.palette(ref)?.vivid.color ?? S.accent, known: ArtStore.shared.palette(ref) != nil, entrance: 8)
            // The songs once, in the order they will keep: the album's own when Last.fm has said it (the list landed in his
            // order, Second Nature, Neon Rain, and turned into the album's, Seventeen, Rooftops; run 185, second review 4).
            // (Unseen, they change to that order at once; the change faded, and both orders stood over each other: run 276, tap-bare 40.10.)
            tracks(ref).animation(nil, value: infoIn).enters(9).waits(for: allIn)
            AfterTurn {
            Group {
            if let info, info.wiki != nil || !info.tags.isEmpty {
                VStack(alignment: .leading, spacing: S.head) {
                    SectionHead(text: "about")
                    if let w = info.wiki { AboutText(text: w) }
                    if !info.tags.isEmpty { TagLine(tags: info.tags) }
                }
                .padding(.horizontal, S.margin)
            }
            WaysOut(what: .album, artist: artist, title: album, lastfm: info?.url.flatMap(URL.init(string:))).padding(.horizontal, S.margin)
            }
            .waits(for: allIn)
            }
        }
        .task(id: album) { await load() }
        .task(id: album) {
            try? await Task.sleep(nanoseconds: Arrival.patience)
            if !late { Arrival.fade { if !infoIn { ownOrder = true }; late = true } }
        }
    }
    private var by: some View {
        Opens(route: .artist(artist)) {
            HStack(spacing: 6) {
                // Light, as now playing says the same artist (F16); its flight to the title starts from the same letters.
                Text(artist).font(.zune(.title2, .light)).foregroundStyle(.white).lineLimit(2).fliesName(artist, size: 22, .light)
            }
        }
        .accessibilityHint("Opens the artist")
    }
    // The album's tracks in order, each with his plays as a bar; tracks only he has (a deluxe, a single) after them.
    @ViewBuilder private func tracks(_ ref: ArtRef) -> some View {
        let mine = Dictionary((story?.top ?? []).map { ($0.track.lowercased(), $0.plays) }, uniquingKeysWith: +)
        let listed = ownOrder ? [] : (info?.tracks ?? [])
        let names = listed.isEmpty ? (story?.top ?? []).map { (title: $0.track, secs: Int?.none) } : listed
        if !names.isEmpty {
            let peak = max(mine.values.max() ?? 1, 1)
            let tint = ArtStore.shared.palette(ref)?.vivid.color ?? S.accent
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: "songs", trailing: "\(names.count)")
                VStack(spacing: 0) {
                    ForEach(Array(names.enumerated()), id: \.offset) { k, t in
                        let n = mine[t.title.lowercased()] ?? 0
                        Opens(route: .track(Scrobble.song(artist: artist, title: t.title, album: album, image: image))) {
                            HStack(spacing: S.gap) {
                                Text("\(k + 1)").font(.zune(.body, .light)).monospacedDigit().foregroundStyle(S.soft).frame(width: 26, alignment: .trailing)
                                VStack(alignment: .leading, spacing: S.pair) {
                                    Text(t.title).font(.zune(.title3)).foregroundStyle(.white).lineLimit(2).fliesName(t.title, size: 20, .regular)
                                    GeometryReader { g in
                                        Rectangle().fill(n > 0 ? tint : .white.opacity(0.12)).frame(width: n > 0 ? max(4, g.size.width * CGFloat(n) / CGFloat(peak)) : 4, height: 4)
                                    }
                                    .frame(height: 4)
                                }
                                Spacer(minLength: 8)
                                VStack(alignment: .trailing, spacing: S.pair / 2) {
                                    Text(n > 0 ? number(n) : " ").font(.zune(.body, .medium)).monospacedDigit().foregroundStyle(.white)
                                    if let s = t.secs { Text(String(format: "%d:%02d", s / 60, s % 60)).font(.zune(.caption)).monospacedDigit().foregroundStyle(S.soft) }
                                }
                            }
                            .padding(.vertical, S.row / 2 + 2)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(.horizontal, S.margin)
        }
    }
    // The cover's address at once (the zoom grows into the cover); the rest asked for together and laid out in one go
    // after the push (see afterPush).
    private func load() async {
        let opened = Date()
        // What Last.fm said last time, in the first frame (any age; the fresh answer replaces it in place, 12-09).
        if info == nil { let k = await AlbumInfo.load(artist: artist, album: album, keptOnly: true); if k.listeners != nil { info = k; infoIn = true } }
        async let st = HistoryDB.pages.story(artist: artist, album: album, median: LengthFill.shared.median)
        let infoTask = Task.detached(priority: .userInitiated) { [artist, album] in await AlbumInfo.load(artist: artist, album: album) }
        if let u = await HistoryDB.pages.artURL(artist, album) { image = u }
        let story0 = await st
        guard !Task.isCancelled else { return }
        // Faded in (WinJS fadeIn) if it lands after the page has turned in (run 105: the figures popped at 25.35 s); before,
        // set at once so the turn-in's picture already has them (run 110).
        // Set in one step: each part of it fades in by itself (Enters, WaitsFor), and what decides where things stand never glides.
        // In an animation the whole page slid to its new places under parts already fading in (run 263, a song never played, folded).
        let told = { (i: AlbumInfo) in
            // An answer that didn't come never takes the place of one that was kept.
            if i.listeners != nil || info == nil { info = i }
            if image == nil { image = i.image }
            infoIn = true
        }
        // Last.fm's part with it if it is as quick (PushTurn.soon); else faded in after the push.
        let quick = infoIn ? nil : await PushTurn.shared.soon(infoTask)
        guard !Task.isCancelled else { return }
        story = story0
        if let quick { told(quick) }
        Self.kept[artist.lowercased() + "|" + album.lowercased()] = story0
        PushTurn.shared.pageReady()
        let i = await infoTask.value
        if quick == nil {
            await afterPush(opened)
            guard !Task.isCancelled else { return }
            withAnimation(.linear(duration: W8.fadeIn)) { told(i) }
        }
        if i.listeners != nil {
            if Self.keptInfo.count > 200 { Self.keptInfo.removeAll() }
            Self.keptInfo[artist.lowercased() + "|" + album.lowercased()] = i
        }
    }
}

// MARK: - Track

// The song's page (phase 1's, grown): the cover, the song and where it's from (the artist and album open their pages),
// when this play was, his story with it, Last.fm's figures and words, songs like it, and the ways out.
struct TrackPage: View {
    let s: Scrobble
    @State private var story: Story?
    @State private var info: TrackInfo?
    @State private var similar: [Entry]
    // Last.fm has answered for the song, and for the songs like it (Arrival); the wait for them is over.
    @State private var infoIn: Bool
    @State private var similarIn: Bool
    @State private var late = false
    @State private var said = false
    // Under the tide, in the order they stand (PartOrder).
    private enum Part: Hashable { case about, similar, ways }
    @State private var order = PartOrder<Part>()
    private var there: [Part] {
        var p: [Part] = []
        if let info, info.summary != nil || !info.tags.isEmpty { p.append(.about) }
        if !similar.isEmpty { p.append(.similar) }
        return p + [.ways]
    }
    // Last.fm's figures were still out when the phone's own came: their places stay, whatever it answers.
    @State private var apart = false
    // What the last visit found: opened again, the page is whole in its first frame.
    struct Kept { var story: Story?; var info: TrackInfo?; var similar: [Entry]? }
    @MainActor static var kept: [String: Kept] = [:]
    static func key(_ s: Scrobble) -> String { s.artist.lowercased() + "|" + s.title.lowercased() }
    init(s: Scrobble) {
        self.s = s
        let k = Self.kept[Self.key(s)]
        _story = State(initialValue: k?.story)
        _info = State(initialValue: k?.info)
        _similar = State(initialValue: k?.similar ?? [])
        _infoIn = State(initialValue: k?.info != nil)
        _similarIn = State(initialValue: k?.similar != nil)
    }
    var body: some View {
        // From the top down (Arrival): the words wait for his tide's place to be settled, the songs like it for the words,
        // the ways out for all of them, so the two buttons are drawn once, where they stay.
        // (The tide has its place kept once the page has named its places: it holds nothing up any longer.)
        let storyIn = story != nil || late || said
        let aboutIn = storyIn && (infoIn || late)
        let allIn = aboutIn && (similarIn || late)
        // As the album page: the artist's photo, else the cover's own colours.
        PageLayout(ref: ArtistPhotos.shared.photo(s.artist) ?? s.art, title: s.title, photoOf: s.artist, kept: GroundKept.track(s.artist, s.title)) { wide in
            PageHead(title: s.title, ref: s.art, wide: wide, story: story, noun: "songs", extra: worldFigures) { titles }
            // Press and hold the page's head: its menu, "pin to start" (12-08: pinned from the thing's own menu, never a button).
            .pinsToStart(.page(PinRef(kind: .track, artist: s.artist, album: s.album, title: s.title, image: StandInRule.pinImage(s.image, standIn: s.standIn)))) { EmptyView() }
        } rest: {
            TidePlace(story: story, tint: ArtStore.shared.palette(s.art)?.vivid.color ?? S.accent, known: ArtStore.shared.palette(s.art) != nil, entrance: 8)
            // With the page, not after it: half a second later it was a third arrival.
            WithTurn {
            ForEach(order.order(there), id: \.self) { part in
            switch part {
            case .about:
            Group {
            if let info {
                VStack(alignment: .leading, spacing: S.head) {
                    SectionHead(text: "about")
                    if let w = info.summary { AboutText(text: w) }
                    if !info.tags.isEmpty { TagLine(tags: info.tags) }
                }
                .padding(.horizontal, S.margin)
                // (Where the films' -poseAt about scrolls to.)
                .id("about")
            }
            }
            .waits(for: storyIn)
            case .similar:
                VStack(alignment: .leading, spacing: S.head) {
                    SectionHead(text: "like this")
                    VStack(spacing: 0) { ForEach(similar) { e in EntryRow(e: e, showRank: false, context: "like", trailing: e.plays > 0 ? nil : "new") } }
                }
                .padding(.horizontal, S.margin)
            .waits(for: aboutIn)
            case .ways:
            WaysOut(what: .song, artist: s.artist, title: s.title, lastfm: (info?.url ?? s.url).flatMap(URL.init(string:))).padding(.horizontal, S.margin)
                .waits(for: allIn)
            }
            }
            .onChange(of: there) { _, t in order.add(t) }
            }
        }
        .environment(\.placesSaid, said)
        .task(id: s.id) { await load() }
        .task(id: s.id) {
            guard await Arrival.stood() else { return }
            // Named only once the phone's own answer is in: a song never played has three figures, not six, and no tide, and the
            // six it had named moved into three (run 263). Never waited for longer than the page's patience.
            while story == nil, !late { try? await Task.sleep(nanoseconds: 30_000_000); if Task.isCancelled { return } }
            if story == nil || !infoIn { Arrival.fade { said = true } }
        }
        .task(id: s.id) { try? await Task.sleep(nanoseconds: Arrival.patience); if !late { Arrival.fade { order.close(there); late = true } } }
        .onReceive(NotificationCenter.default.publisher(for: PullRefresh.name)) { _ in Task { await load() } }
    }
    // Everyone's listeners and the song's length, from Last.fm. Never a dash that stays (they read "–" until the answer, and
    // for good when Last.fm had neither or didn't answer): while the answer is awaited their two places are kept, empty,
    // so nothing moves when the figures come; once it is in, a figure it doesn't have is not on the page.
    private var worldFigures: [(String, String)] {
        let l = info?.listeners.map(compact), d = info?.duration.map { String(format: "%d:%02d", $0 / 60, $0 % 60) }
        return [Slot.of(l, "listeners", known: infoIn, held: apart || said), Slot.of(d, "length", known: infoIn, held: apart || said)].compactMap { $0 }
    }
    private var titles: some View {
        VStack(alignment: .leading, spacing: S.pair) {
            // Love the song from its own page (fable-audit-1209 fix 7).
            // The same ringed app-bar heart as now playing (run 157 early review: three hearts).
            // (Last.fm's answer for the song is asked under the row's name; for an artist with more than one name the love
            // may be under another, which the loved list knows: Loves.name.)
            LoveHeart(artist: s.artist, title: s.title, initial: Loves.told(s.artist, s.title, info?.loved ?? s.loved), ringed: true)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Opens(route: .artist(s.artist)) {
                    HStack(spacing: 6) {
                        // The song's artist, album and time as now playing sets them (F16: 22 Light, 20 Light subtle, 18 subtle):
                        // they were 22, 17 and 15 in Regular here, one song in two hands.
                        Text(s.artist).font(.zune(.title2, .light)).foregroundStyle(.white).lineLimit(2).fliesName(s.artist, size: 22, .light)
                    }
                }
            }
            .accessibilityHint("Opens the artist")
            // A song opened from "like this" or "songs to try" came without its album (the row knew none): Last.fm's answer
            // for the song names it. Its line is kept, empty, while that answer is awaited, so the head doesn't move twice.
            let album = s.album.isEmpty ? (info?.album ?? "") : s.album
            if !album.isEmpty {
                Opens(route: .album(s.artist, album)) {
                    HStack(spacing: 6) {
                        Text(album).font(.zune(.title3, .light)).foregroundStyle(Z.subtle).lineLimit(2).multilineTextAlignment(.leading).fliesName(album, size: 20, .light)
                    }
                }
                .accessibilityHint("Opens the album")
            } else if !infoIn {
                Text(" ").font(.zune(.title3, .light)).accessibilityHidden(true)
            }
            // Live only while it's still the song on now and Last.fm is answering: the page was opened on a snapshot, and
            // it said "Now playing" with live bars long after the song had ended.
            let live = s.nowPlaying && !Store.shared.trouble && Store.shared.nowPlaying.map { Names.now($0.artist) == Names.now(s.artist) && $0.title == s.title } == true
            if live || s.date != nil {
                // (Two lines where the column is narrow: folded "played today at…" lost its time beside the strip, every song opened
                // from History; run 198.)
                Group {
                    if live {
                        Text("now playing")
                    } else if let d = s.date {
                        Text("played \(dayName(d) == "today" ? "today" : dayName(d) == "yesterday" ? "yesterday" : dayName(d).lowercased()) at \(d.formatted(date: .omitted, time: .shortened).plainSpaces)")
                    }
                }
                .font(.zune(size: WP.pt(18))).foregroundStyle(Z.subtle).lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).padding(.top, S.pair)
            }
        }
    }
    // Asked for together and laid out after the push (see afterPush): his story and Last.fm's words first, then the
    // songs like it and the way to Apple Music.
    private func load() async {
        let opened = Date()
        // What Last.fm said last time, in the first frame (any age; the fresh answer replaces it in place, 12-09).
        if info == nil, let k = await TrackInfo.load(s, keptOnly: true) { info = k; infoIn = true }
        async let st = HistoryDB.pages.story(artist: s.artist, track: s.title, median: LengthFill.shared.median)
        let infoTask = Task.detached(priority: .userInitiated) { [s] in await TrackInfo.load(s) }
        // The songs like it, his plays of each and their covers.
        let likeTask = Task.detached(priority: .userInitiated) { [s] in
            var sim = await TrackInfo.similar(s)
            for k in sim.indices {
                let n = await HistoryDB.reader.playsOf(artist: sim[k].artist, tracks: [sim[k].track])[sim[k].track.lowercased()] ?? 0
                var e = Entry(kind: .tracks, artist: sim[k].artist, album: "", track: sim[k].track, plays: n, image: sim[k].image)
                if e.image == nil, let c = await HistoryDB.reader.cover(of: e.artist) { e = e.with(album: c.album, image: c.url) }
                sim[k] = e
            }
            return Array(sim.prefix(8))
        }
        let story0 = await st
        guard !Task.isCancelled else { return }
        // Faded in (WinJS fadeIn) if it lands after the page has turned in (run 105: the figures popped at 25.35 s); before,
        // set at once so the turn-in's picture already has them (run 110).
        // Set in one step: each part of it fades in by itself (Enters, WaitsFor), and what decides where things stand never glides.
        // In an animation the whole page slid to its new places under parts already fading in (run 263, a song never played, folded).
        // An answer that didn't come never takes the place of one that was kept.
        let told = { (i: TrackInfo?) in if i != nil || info == nil { info = i }; infoIn = true }
        // Last.fm's part with it if it is as quick (PushTurn.soon), the songs like it too; else faded in after the push.
        let quick = infoIn ? nil : await PushTurn.shared.soon(infoTask)
        let quickLike = similarIn || (quick == nil && !infoIn) ? nil : await PushTurn.shared.soon(likeTask)
        guard !Task.isCancelled else { return }
        story = story0
        if let quick { told(quick) } else if !infoIn { apart = true }
        if let quickLike { similar = quickLike; similarIn = true }
        PushTurn.shared.pageReady()
        let info0 = await infoTask.value
        if quick == nil {
            await afterPush(opened)
            guard !Task.isCancelled else { return }
            withAnimation(.linear(duration: W8.fadeIn)) { told(info0) }
        }
        if let d = info0?.duration { await HistoryDB.shared.keepLengths([(s.artist, s.title, d)]) }
        let sim = await likeTask.value
        guard !Task.isCancelled else { return }
        if quickLike == nil {
            await TurnState.settled()
            withAnimation(.linear(duration: W8.fadeIn)) { similar = sim; similarIn = true }
        }
        if Self.kept.count > 200 { Self.kept.removeAll() }
        Self.kept[Self.key(s)] = Kept(story: story, info: info, similar: similar)
    }
}

// Waits out a push's zoom: what a page fetched is laid out once the page has grown in, never in the transition's frames.
// The time is counted from when the page began asking, so a slow answer waits no longer than it took.
func afterPush(_ opened: Date, _ length: TimeInterval = 0.55) async {
    let left = length - Date().timeIntervalSince(opened)
    if left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)) }
    // And never while the page is still turning in (run 101 gate: Last.fm's figures landing mid-turn froze it).
    await TurnState.settled()
}

// Last.fm's words about a song, an album or an artist, on its own page: all of them, at once. He opened the page for the thing;
// its words were cut to three lines ending "thro…" with a "more" to press under them, on a page with room to spare
// (Richard, 12-23: "why would i press more song details in a song tile i click"; "clicking on a song title and more comes
// up"). Nothing to press: the page scrolls.
struct AboutText: View {
    let text: String
    // Text to read is PhoneTextNormalStyle, 20 px, as the biography's own page sets the same words; open flat, in a section's
    // narrower column, as it was.
    @Environment(\.w8Section) private var w8
    var body: some View {
        Text(Self.ended(text)).font(w8 ? .zune(.body) : .zune(scaled: WP.pt(20), relativeTo: .body)).foregroundStyle(.white.opacity(0.9))
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Words to read keep clear of the strip all the way down: scrolled, seven of their lines lost their ends under the
            // clock and Back (folded, run 198).
            .clearOfStrip()
    }
    // Last.fm cuts its summaries at a length, often inside a sentence or a word. What is shown ends where a sentence does
    // when most of the words stay (the last one whole, or closed by a quote or bracket); else on a whole word, with the dots
    // that say there was more.
    static func ended(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stops: Set<Character> = [".", "!", "?", "…"], closers: Set<Character> = ["\"", "”", "’", ")", "'"]
        var tail = Substring(t)
        while let l = tail.last, closers.contains(l) { tail = tail.dropLast() }
        // (A few words that were never cut are his to read as written.)
        guard t.count >= 200, let last = tail.last, !stops.contains(last) else { return t }
        // The last place a sentence ends before a space.
        var end: String.Index?
        var i = t.startIndex
        while i < t.endIndex {
            let n = t.index(after: i)
            if stops.contains(t[i]) {
                var j = n
                while j < t.endIndex, closers.contains(t[j]) { j = t.index(after: j) }
                if j < t.endIndex, t[j] == " " || t[j] == "\n" { end = j }
            }
            i = n
        }
        if let end, t.distance(from: t.startIndex, to: end) * 5 >= t.count * 3 { return String(t[..<end]) }
        guard let sp = t.lastIndex(of: " ") else { return t }
        return String(t[..<sp]).trimmingCharacters(in: CharacterSet(charactersIn: " ,;:–-")) + "…"
    }
}

// An artist's whole biography from Last.fm (warden #84): a WP page, the artist small above "biography", the text in WP's
// TextNormal (20 px), paragraphs apart, the licence once at the foot.
struct BioPage: View {
    let artist: String
    @State private var text: String?
    // Their most played cover (the page's picture and its ground's colours), their best known songs and who is like them, under
    // or beside the words (12-23, #4: open upright the lower half stood empty, open flat all but one column).
    @State private var cover: ArtRef?
    @State private var known: [Entry] = []
    @State private var like: [Entry] = []
    @State private var noCover = false
    init(artist: String) { self.artist = artist; _cover = State(initialValue: Seed.art[artist] ?? ArtistPage.kept[artist]?.cover) }
    @Environment(\.paneLayout) private var pane
    var body: some View {
        // Open flat a Windows 8.1 hub: the text in one column that stays on its side of the hinge (run 157 early review: the
        // lines ran straight across it).
        if pane {
            // Flowed into W8's reading columns across the screen, panning on as a hub does (run 173 review, #4: one column
            // at the left and two thirds of the screen empty), the licence at the end of the last.
            W8Hub(title: artist, sections: panels, width: { _ in 440 })
            .background { PageGround(ref: GroundKept.shared[GroundKept.artist(artist)] ?? ArtistPhotos.shared.photo(artist) ?? cover) }
            .toolbarBackground(.hidden, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .task { await load() }
        } else { phone }
    }
    // (The words go on in the next column from the same line: " " keeps the header's place. With none the second column began
    // beside "biography", 38 pt above the first one's words.)
    private var panels: [Panel] {
        let cols = text.map { Self.columns($0, height: Win.bounds.height) } ?? []
        guard !cols.isEmpty else { return [Panel(0, "biography") { WPDots().padding(.horizontal, S.margin) }] }
        var out = cols.enumerated().map { i, c in Panel(i, i == 0 ? "biography" : " ") { column(c, last: i == cols.count - 1).padding(.horizontal, S.margin) } }
        if !known.isEmpty { out.append(Panel(out.count, "best known songs") { rows(known) }) }
        if !like.isEmpty { out.append(Panel(out.count, "more like them") { rows(like) }) }
        return out
    }
    private func rows(_ es: [Entry]) -> some View {
        VStack(spacing: 0) { ForEach(es) { e in EntryRow(e: e, showRank: false, context: "bio", trailing: e.plays > 0 ? nil : "") } }.padding(.horizontal, S.margin)
    }
    private func column(_ ps: [String], last: Bool) -> some View {
        VStack(alignment: .leading, spacing: S.head) {
            ForEach(Array(ps.enumerated()), id: \.offset) { _, p in
                Text(p).font(.zune(size: WP.pt(20))).foregroundStyle(.white.opacity(0.92)).fixedSize(horizontal: false, vertical: true)
            }
            if last {
                Text("From Last.fm. User-contributed text under the Creative Commons By-SA licence.")
                    .font(.zune(size: WP.pt(18.667))).foregroundStyle(S.soft).padding(.top, S.head)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .transition(.opacity)
    }
    // The paragraphs dealt into columns of about a screen's height at 20 pt in a 440 pt column (≈ 46 characters a line,
    // 26 pt a line); a paragraph longer than the room left is broken between sentences.
    static func columns(_ text: String, height: CGFloat) -> [[String]] {
        let u = min(1.15, max(0.8, height / 768))
        let lines = max(8, Int((height - 140 * u - max(50 * u, 24) - 44 * u - 40) / 26))
        let cap = lines * 46
        var out: [[String]] = [[]], used = 0
        func put(_ p: String) {
            let cost = (p.count / 46 + 1) * 46 + 46 / 2
            if used + cost > cap, !(out.last?.isEmpty ?? true) { out.append([]); used = 0 }
            out[out.count - 1].append(p); used += cost
        }
        for raw in text.components(separatedBy: "\n\n") {
            let p = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !p.isEmpty else { continue }
            if (p.count / 46 + 1) * 46 <= cap - used || p.count < cap / 3 { put(p); continue }
            // Long: sentence by sentence, as many as fit, the rest on in the next column.
            var cur = ""
            for sentence in p.split(separator: ". ", omittingEmptySubsequences: false).map(String.init) {
                let next = cur.isEmpty ? sentence : cur + ". " + sentence
                if (next.count / 46 + 1) * 46 > cap - used, !cur.isEmpty { put(cur + "."); cur = sentence } else { cur = next }
            }
            if !cur.isEmpty { put(cur) }
        }
        return out.filter { !$0.isEmpty }
    }
    @ViewBuilder private var paragraphs: some View {
        if let text {
            VStack(alignment: .leading, spacing: S.head) {
                ForEach(Array(text.components(separatedBy: "\n\n").enumerated()), id: \.offset) { _, p in
                    Text(p.trimmingCharacters(in: .whitespacesAndNewlines)).font(.zune(size: WP.pt(20))).foregroundStyle(.white.opacity(0.92))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("From Last.fm. User-contributed text under the Creative Commons By-SA licence.")
                    .font(.zune(size: WP.pt(18.667))).foregroundStyle(S.soft).padding(.top, S.head)
            }
            .transition(.opacity)
        } else { WPDots() }
    }
    private func load() async {
        let i = await ArtistInfo.load(artist)
        // Off the network with nothing kept: said, never dots for ever.
        let words = i.bioFull ?? i.bio ?? (i.listeners == nil ? "Last.fm isn’t answering, so there’s nothing to read here yet." : "Last.fm has no biography of \(artist) yet.")
        let songs = Array(i.top.prefix(6))
        if TurnState.shared.quiet { withAnimation(.linear(duration: W8.fadeIn)) { text = words; known = songs } } else { text = words; known = songs }
        PushTurn.shared.pageReady()
        if cover == nil { let c = await ArtistArt.ref(artist); withAnimation(.linear(duration: W8.fadeIn)) { if c.url != nil { cover = c } else { noCover = true } } }
        await ArtistPhotos.shared.prepare(artist)
        let mine = await HistoryDB.reader.playsOf(artist: artist, tracks: songs.map(\.track))
        let counts = await HistoryDB.reader.playsOf(artists: i.similar.prefix(6).map(\.name))
        let c = cover
        let k = songs.map { Entry(kind: .tracks, artist: $0.artist, album: c?.album ?? "", track: $0.track, plays: mine[$0.track.lowercased()] ?? 0, image: c?.url, rank: $0.rank) }
        var l: [Entry] = []
        for s in i.similar.prefix(6) { let r = await ArtistArt.ref(s.name); l.append(Entry(kind: .artists, artist: s.name, album: r.album, track: "", plays: counts[s.name.lowercased()] ?? 0, image: r.url)) }
        guard !Task.isCancelled else { return }
        withAnimation(.linear(duration: W8.fadeIn)) { known = k; like = l }
    }
    // Under the words: their best known songs, and who is like them, each with his own plays.
    @ViewBuilder private var after: some View {
        if !known.isEmpty { list("best known songs", known) }
        if !like.isEmpty { list("more like them", like) }
    }
    private func list(_ head: String, _ es: [Entry]) -> some View {
        VStack(alignment: .leading, spacing: S.head) {
            SectionHead(text: head)
            VStack(spacing: 0) { ForEach(es) { e in EntryRow(e: e, showRank: false, context: "bio", trailing: e.plays > 0 ? nil : "") } }
        }
        .padding(.horizontal, S.margin)
    }
    // Its place held from the first frame (a faint square until it is known which cover, the artist's own colours if there is
    // none), so the words under it never move.
    private var picture: some View {
        ZStack {
            Rectangle().fill(.white.opacity(0.06))
            if let c = cover { ArtView(c, px: 1000, corner: 0) } else if noCover { ArtView(ArtRef(artist: artist, album: "", url: nil), px: 1000, corner: 0) }
        }
        .frame(width: 200, height: 200)
    }
    private var phone: some View {
        Page(capsRow: true) {
            // The title to what follows is S.head on every pushed page (an artist's, the any-time page): here, on the tags' page
            // and on the report it was S.section, three times that.
            VStack(alignment: .leading, spacing: S.head) {
                VStack(alignment: .leading, spacing: 0) {
                    AppTitle(text: artist, besideBack: true)
                    HubTitle(text: "biography", size: WP.pt(72))
                }
                VStack(alignment: .leading, spacing: S.section) {
                    if text != nil {
                        // Folded only the words, which run the page's width, wait for Back's foot: the picture, 200 pt at the
                        // left, stands clear of it, and began 100 pt under the title with nothing between.
                        VStack(alignment: .leading, spacing: S.inner) {
                            picture
                            paragraphs.belowStripBox()
                        }
                        .padding(.horizontal, S.margin)
                        .transition(.opacity)
                        after
                    } else {
                        WPDots().padding(.horizontal, S.margin)
                    }
                }
            }
            // Open upright the small capitals on Back's row, as every capsRow page (run 164 review, #52).
            .padding(.top, TopBar.across() != nil ? 0 : S.head)
        }
        .background { PageGround(ref: GroundKept.shared[GroundKept.artist(artist)] ?? ArtistPhotos.shared.photo(artist) ?? cover) }
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }
}
