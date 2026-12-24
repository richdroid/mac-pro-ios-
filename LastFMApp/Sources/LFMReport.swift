import SwiftUI

// The week's or the month's report (Richard, 11-28: "weekly and monthly reports with rich data, beautiful typography and
// imagery"; fable-audit-1209 §2 item 5, the site's "Your Week"): his plays against the span before, the artist, album and
// song that led it with their covers, listening time, how many artists, albums and songs, the artists new to him, and his
// busiest day. From his own history on the phone, at once. The week and month tiles open it.
struct ReportPage: View {
    let days: Int
    // Any stretch he chose (#61): its bounds and its name; nil for the rolling week or month.
    var span: (from: Int, to: Int, name: String)? = nil
    // The stretch Charts stood on (its "report" word), set against what Charts sets it against.
    var stretch: Stretch? = nil
    @State private var r: Report?
    struct Report {
        var plays = 0, before = 0, secs: Int?
        var artists: [Entry] = [], albums: [Entry] = [], tracks: [Entry] = []
        var distinct = (artists: 0, albums: 0, tracks: 0)
        var busiest: (day: Date, plays: Int)?
        var days = 1
    }
    private var store: Store { Store.shared }
    private var name: String { stretch?.name ?? span?.name ?? (days == 7 ? "this week" : "this month") }
    private var before: String { stretch?.before ?? (span != nil ? "the days before" : days == 7 ? "the week before" : "the month before") }
    @Environment(\.paneLayout) private var pane
    var body: some View {
        // Open flat, a Windows 8.1 hub like every other page there (run 144 whole-app review, blocker 2: the report was the
        // one open-flat page in the phone's language, small capitals over a pivot title).
        if pane { hub } else { phone }
    }
    private var nothing: some View {
        Text(HistorySync.shared.complete ? "You played nothing in these days." : "Ready once your history is read.")
            .font(.zune(size: WP.pt(25.333), .light)).foregroundStyle(Z.subtle).fixedSize(horizontal: false, vertical: true).padding(.horizontal, S.margin)
    }
    private var hub: some View {
        W8Hub(title: name, sections: [
            Panel(0, "overview") {
                if let r, r.plays == 0 { nothing } else if let r { FigureGrid(items: figures(r), size: WP.pt(40)).padding(.horizontal, S.margin) } else { WPDots().padding(.horizontal, S.margin) }
            },
            // One header a section (F13): "top artist", then "top album" and "top song" under it, as folded and upright. It was
            // "top", with "artist" larger under it.
            Panel(1, "") {
                if let r {
                    VStack(alignment: .leading, spacing: S.section) { lead("artist", r.artists.first); lead("album", r.albums.first); lead("song", r.tracks.first) }
                }
            },
            Panel(2, days == 7 && !store.insights.discoveries.isEmpty ? "new to you" : "who else") {
                if let r {
                    let list: [Entry] = days == 7 && !store.insights.discoveries.isEmpty
                        ? store.insights.discoveries.prefix(10).map { a in Entry(kind: .artists, artist: a.name, album: a.album, track: "", plays: a.plays, image: a.image) }
                        : Array(r.artists.dropFirst().prefix(10))
                    LazyVStack(spacing: 0) { ForEach(list) { e in EntryRow(e: e, showRank: false, context: "report") } }.padding(.horizontal, S.margin)
                }
            },
        ], width: { $0 == 0 ? 440 : 480 })
        // The hubs' own ground, as every hub and page has (run 172 review: the report stood on a ground of its own, grey for
        // one stretch and indigo for another, from whichever album topped it; and it changed as the report came in).
        .background { Backdrop(ref: Ground.hubs.pick?.ref) }
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }
    private var phone: some View {
        Page(capsRow: true) {
            VStack(alignment: .leading, spacing: S.section) {
                VStack(alignment: .leading, spacing: 0) {
                    AppTitle(text: "report", besideBack: true)
                    // A stretch's name is the title ("the past 3 days"): folded it steps down further than a page's name
                    // before it would be cut (run 174 review, #52: "the past 3 d" still cut at the strip at 70 %).
                    HubTitle(text: name, size: WP.pt(72), least: 0.52)
                }
                // (S.head from a title to what follows, on every pushed page: BioPage.)
                .padding(.bottom, S.head - S.section)
                if let r, r.plays == 0 { nothing } else if let r {
                    FigureGrid(items: figures(r), size: WP.pt(40)).clearOfStrip().padding(.horizontal, S.margin)
                    lead("artist", r.artists.first)
                    lead("album", r.albums.first)
                    lead("song", r.tracks.first)
                    if !store.insights.discoveries.isEmpty, days == 7 {
                        Panorama(title: "new to you", items: store.insights.discoveries.prefix(8).map { a in
                            Entry(kind: .artists, artist: a.name, album: a.album, track: "", plays: a.plays, image: a.image)
                        })
                    }
                    if r.artists.count > 1 { Panorama(title: "who else", items: Array(r.artists.dropFirst().prefix(10))) }
                } else {
                    WPDots().padding(.horizontal, S.margin)
                }
            }
            // On the title line every pushed page shares (capsRow alone): the extra 12 pt stood REPORT and GLOW ~8 pt
            // below LIBRARY, HISTORY and CHARTS upright (run 165 review, #52, u4.jpg).
        }
        // The hubs' own ground, as every hub and page has (run 172 review: the report stood on a ground of its own, grey for
        // one stretch and indigo for another, from whichever album topped it; and it changed as the report came in).
        .background { Backdrop(ref: Ground.hubs.pick?.ref) }
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }
    private func figures(_ r: Report) -> [(String, String)] {
        var out: [(String, String)] = [(number(r.plays), "plays")]
        if r.before > 0 {
            let p = Int((Double(r.plays - r.before) / Double(r.before) * 100).rounded())
            // Charts' wording and form, one for one thing: "↑ 12%" over "vs the week before" (it read "+15%" over "on the
            // week before" here; run 185, walk-start-portrait 29 s). The arrow is drawn as Charts draws it (Figure).
            // A change that rounds to nothing is "level" over "with the week before", the tiles' words for it (it read "↑ 0%").
            let than = r.days == 1 ? "the day before" : before
            out.append(p == 0 ? ("level", "with " + than) : ((p > 0 ? "↑ " : "↓ ") + "\(abs(p))%", "vs " + than))
        }
        if let s = r.secs { out.append((s >= 3600 ? "\(number(s / 3600)) h" : "\(max(1, s / 60)) min", "listening")) }
        if let b = r.busiest { out.append((Self.said(b.day, of: r.days), b.plays < 1000 ? "busiest, \(plays(b.plays))" : "busiest, \(number(b.plays))")) }
        out.append((number(r.distinct.artists), r.distinct.artists == 1 ? "artist" : "artists"))
        out.append((number(r.distinct.albums), r.distinct.albums == 1 ? "album" : "albums"))
        out.append((number(r.distinct.tracks), r.distinct.tracks == 1 ? "song" : "songs"))
        // An eighth, so the figures fill their rows in every posture (they were seven: "monday" stood on a row of its own).
        if out.count % 2 == 1, r.days > 1 { out.insert((number(Int((Double(r.plays) / Double(r.days)).rounded())), "plays a day"), at: min(1, out.count)) }
        return out
    }
    // The busiest day: a weekday names it within a week; in anything longer there are several mondays, so its date does.
    private static func said(_ d: Date, of days: Int) -> String {
        if days <= 7 { return d.formatted(.dateTime.weekday(.wide)).lowercased() }
        let sameYear = Calendar.current.isDate(d, equalTo: Clock.now, toGranularity: .year)
        return (sameYear ? d.formatted(.dateTime.month(.abbreviated).day()) : d.formatted(.dateTime.month(.abbreviated).day().year())).lowercased()
    }
    // The one that led, large: its cover, its name, his plays.
    @ViewBuilder private func lead(_ what: String, _ e: Entry?) -> some View {
        if let e {
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: "top " + what)
                Opens(route: e.route, seed: ArtRef(artist: e.artist, album: e.album, url: e.image)) {
                    HStack(spacing: S.gap) {
                        ArtView(ArtRef(artist: e.artist, album: e.album, url: e.image), px: 300, corner: 0).frame(width: 96, height: 96)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.title).font(.zuneLower(size: WP.pt(30))).foregroundStyle(.white).lineLimit(2)
                            // (A list's second line, 19 or open flat 15; the plays too, which were the brighter of the two.)
                            if what != "artist" { Text(e.artist).font(ListItem.line(pane)).foregroundStyle(Z.subtle).lineLimit(1) }
                            Text(plays(e.plays)).font(ListItem.line(pane)).foregroundStyle(Z.subtle)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
            }
            .padding(.horizontal, S.margin)
        }
    }
    private func load() async {
        let now = Int(Clock.now.timeIntervalSince1970) + 1
        let to = stretch?.to ?? span?.to ?? now
        // His days (LocalDay.last, the one rule): "this week" here is the week tile's seven days and Charts' "7 days".
        let from = stretch?.from ?? span?.from ?? LocalDay.last(days: days, now: now - 1).from, prev = from - (to - from)
        // All time begins with his first play, not in 1970 ("plays a day" is over the days he has listened).
        let counted = from > 0 ? from : (store.insights.days.keys.min().map { Int(LocalDay.date($0).timeIntervalSince1970) } ?? from)
        let dayCount = Stretch(from: counted, to: to, prevFrom: 0, prevTo: 0, name: "", before: "").days
        let db = HistoryDB.reader
        let median = await db.medianLength()
        var x = Report()
        x.artists = await db.top(.artists, from: from, to: to, limit: 11, median: median)
        x.albums = await db.top(.albums, from: from, to: to, limit: 1, median: median)
        x.tracks = await db.top(.tracks, from: from, to: to, limit: 1, median: median)
        let t = await db.time(from: from, to: to)
        x.plays = t.plays
        x.days = dayCount
        x.secs = HistoryDB.listening(plays: t.plays, secs: t.secs, known: t.known, median: median)
        // The stretch before, by the one rule (LFMCalendar.swift): his same days one stretch earlier, up to the same time of
        // day, exactly as Charts and the tile that opens this page count it; a stretch chosen by date is set against the
        // same length before it (Charts' own way for those).
        let b = stretch.map { (from: $0.prevFrom, to: $0.prevTo) } ?? (span == nil ? LocalDay.before(days: days, now: now - 1) : (from: prev, to: from))
        x.before = b.to > b.from ? await db.between(b.from, b.to) : 0
        x.distinct = await db.distinct(from: from, to: to)
        let today = LocalDay.today, last = LocalDay.key(to - 1)
        if dayCount > 1, let best = (0..<dayCount).map({ (last - $0, store.insights.days[last - $0] ?? 0) }).max(by: { $0.1 < $1.1 }), best.1 > 0 {
            x.busiest = (Clock.now.addingTimeInterval(-Double(today - best.0) * 86400), best.1)
        }
        // Before the turn: set at once and the turn told (it waits for this); after it, faded in.
        if TurnState.shared.quiet { withAnimation(.linear(duration: W8.fadeIn)) { r = x } } else { r = x }
        PushTurn.shared.pageReady()
    }
}
