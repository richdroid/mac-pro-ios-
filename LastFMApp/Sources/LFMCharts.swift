import SwiftUI
import CoreGraphics
import ImageIO

// Charts: his top artists, albums and tracks for the last week, month, 3 months, 6 months, year or all time, or any past
// week; how each moved against the stretch before; plays and listening time; a collage of the covers to share; and the
// top ten's ranks over the last twelve weeks as a bump chart. Worked out from his own plays on the phone (Last.fm's own
// charts stand in only for a stretch the first read hasn't reached yet).
enum Period: Hashable, Sendable {
    case days(Int)
    case all
    case week(ChartWeek)
    var name: String {
        switch self {
        // His names (12-16, "Presets + custom": last day, 7 days, 30 days, 3, 6 and 12 months, all time), lowercase as WP's.
        case .days(1): return "past day"
        case .days(7): return "7 days"
        case .days(30): return "30 days"
        case .days(365): return "12 months"
        case .days(let n): return "\(n / 30) months"
        case .all: return "all time"
        case .week(let w): return w.label
        }
    }
    var lastfm: String? {
        switch self {
        case .days(7): return "7day"
        case .days(30): return "1month"
        case .days(90): return "3month"
        case .days(180): return "6month"
        case .days(365): return "12month"
        case .all: return "overall"
        default: return nil
        }
    }
    var before: String {
        switch self {
        case .days(1): return "the day before"
        case .days(7): return "the week before"
        case .days(30): return "the month before"
        case .days(365): return "the year before"
        case .days(let n): return "the \(n / 30) months before"
        case .all: return "a week ago"
        case .week(let w): return w.chosen ? "the days before" : "the week before"
        }
    }
    // The past day first (Richard 12-16, "Presets + custom": last day, 7 and 30 days, 3, 6 and 12 months, all time).
    static let rolling: [Period] = [.days(1), .days(7), .days(30), .days(90), .days(180), .days(365), .all]
}

// ChartSummary, HistoryDB.chartWhole and the all-time chart kept across launches (KeptCharts): LFMData.swift.

// Worked out ahead (run 185 open flat, second review O5: opened from Home, Charts stood as its header alone for 1.1 s, and the
// library as two of its four counts): the chart he will land on and his shelves, asked for once the launch is at rest and
// only of plays already on the phone, so each page's first frame has them. Nothing on screen changes when they come.
@MainActor enum PagesWarm {
    static func start() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            for _ in 0..<40 where Store.shared.scrolling || !TurnState.shared.quiet { try? await Task.sleep(nanoseconds: 250_000_000) }
            ChartsModel.shared.warm()
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            LibraryModel.shared.warm()
        }
    }
}

@MainActor @Observable final class ChartsModel {
    static let shared = ChartsModel()
    // (-period N, -kind N, -grid N: the build's poses for a stretch, a kind and a collage other than the first.)
    // The week unless a pose asks for another (the past day is first in the row, the week stays the default).
    var period: Period = Period.rolling[min(max(UserDefaults.standard.object(forKey: "period") == nil ? 1 : UserDefaults.standard.integer(forKey: "period"), 0), Period.rolling.count - 1)] { didSet { if case .week(let w) = period { chosen = w }; reload() } }
    // The last stretch he chose for himself (a past week, any days, "november"): its own pivot page beside the rolling ones,
    // kept while he moves among them, so turning away from it never takes it out of the names (run 164 review, blocker 8).
    var chosen: ChartWeek?
    var kind: Kind = UserDefaults.standard.object(forKey: "kind").flatMap { _ in Kind(rawValue: UserDefaults.standard.integer(forKey: "kind")) } ?? .albums { didSet { reload(); reloadBump() } }
    // The collage's sizes, up to 7x7 (Richard, 12-04: "more collage sizes … a drop down").
    static let sizes = [3, 4, 5, 6, 7]
    var size = ChartsModel.sizes.contains(UserDefaults.standard.integer(forKey: "grid")) ? UserDefaults.standard.integer(forKey: "grid") : 4
    var entries: [Entry] = []
    var summary: ChartSummary?
    var weeks: [ChartWeek] = []
    var bump: [Entry] = []
    var bumpRanks: [[String: Int]] = []
    var bumpWeeks: [(Int, Int)] = []
    var shareImage: Image?
    // Every chart worked out, by stretch and kind: a pivot's pages read theirs from here, the ones beside the one he's on
    // worked out ahead so a swipe lands on a chart already drawn.
    private(set) var cache: [String: ([Entry], ChartSummary?)] = [:]
    @ObservationIgnored private var computing: Set<String> = []
    private(set) var generation = 0            // bumped when the kept charts are let go (the history grew)
    @ObservationIgnored private var bumpCache: [Kind: ([Entry], [[String: Int]], [(Int, Int)])] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var stamp = 0       // the history's size when the cache was made
    @ObservationIgnored private var edition = 0     // and how many times artists had been renamed (HistorySync.edition)
    @ObservationIgnored private var day = LocalDay.today    // the day it was made on: tomorrow "7 days" are other days
    @ObservationIgnored private var topped = 0      // the history's size when the short stretches were last counted again
    private func freshen() {
        let read = HistorySync.shared.read, names = HistorySync.shared.edition
        guard abs(read - stamp) > 3 || day != LocalDay.today || edition != names else { topUp(read); return }
        cache = [:]; bumpCache = [:]; stamp = read; topped = read; day = LocalDay.today; edition = names; generation += 1
    }
    // A song or two since: the charts stay up, but the short stretches are counted again behind them, so "7 days" here is never
    // a play or two short of Start's week tile, which counts each play as it comes. (A few thousand plays: milliseconds.)
    private func topUp(_ read: Int) {
        guard read != topped, !cache.isEmpty else { return }
        topped = read
        for k in Kind.allCases {
            for p in [Period.days(1), .days(7), .days(30)] where cache[key(p, k)] != nil && figured(p) { Task { await compute(p, k, again: true) } }
        }
    }
    // Back in the app on another day: a chart left open on last night's days (the Start tile beside it counting today's) is
    // worked out again. Nothing if he hasn't been in Charts, or it is the same day.
    func returned() { if day != LocalDay.today, !cache.isEmpty { appear() } }
    @ObservationIgnored private var emptyRemote: Set<String> = []
    @ObservationIgnored private(set) var arrived: [String: Date] = [:]
    // Until when a chart's parts made now still enter (they were made because it just came), for the page on screen.
    func entering(_ p: Period) -> Date { arrived[key(p, kind)].map { $0.addingTimeInterval(0.5) } ?? .distantPast }

    func key(_ p: Period, _ k: Kind) -> String { "\(p)|\(k.rawValue)" }
    // Whether a stretch's chart will come with its figures (worked out from the plays on the phone) or bare (Last.fm's own
    // list, while the first read hasn't reached that far back): known before it is asked for, so the page holds the
    // figures' place only when figures are coming (run 185, finding 4: the place was held, a bare chart came, and
    // "top artists" jumped up 47 px into it).
    func figured(_ p: Period) -> Bool { HistorySync.shared.knows(from: window(p).from) }

    // The chart he will land on, worked out before his first visit (PagesWarm): dated as appear() dates it, so the visit
    // keeps it.
    func warm() {
        guard figured(period) else { return }
        freshen()
        ensure(period)
    }

    func appear() {
        // Kept for a while: worked out again only when the history has grown by a song or two, the day has turned, or
        // artists have been renamed.
        freshen()
        // Last.fm's own charts that came back empty (most often it didn't answer) are asked again on the next visit.
        for k in emptyRemote { cache[k] = nil }
        emptyRemote = []
        reload(); reloadBump()
        if weeks.isEmpty { Task { weeks = await ChartWeek.load() } }
    }

    func window(_ p: Period) -> (from: Int, to: Int, prevFrom: Int, prevTo: Int) {
        let now = Int(Clock.now.timeIntervalSince1970) + 1
        switch p {
        // "past day" is the last 24 hours; every other stretch is his days (LocalDay.last, the one rule: LFMCalendar.swift).
        case .days(1): return (now - 86400, now, now - 2 * 86400, now - 86400)
        case .days(let n):
            let a = LocalDay.last(days: n, now: now - 1), b = LocalDay.before(days: n, now: now - 1)
            return (a.from, now, b.from, b.to)
        case .all: return (0, now, 0, now - 7 * 86400)
        case .week(let w): return (w.from, w.to, w.from - (w.to - w.from), w.from)
        }
    }

    // Asked again by hand ("try again" under a chart Last.fm didn't send): what was kept for it is dropped first.
    func again() { cache[key(period, kind)] = nil; reload() }

    func reload() {
        let p = period, k = kind, ck = key(p, k)
        if let hit = cache[ck] { entries = hit.0; summary = hit.1; render(); return }
        task?.cancel()
        task = Task {
            await compute(p, k)
            guard !Task.isCancelled, period == p, kind == k else { return }
            show(ck)
        }
    }
    // The chart kept for the stretch on screen, put on it (compute calls this too, for the all-time chart as last counted,
    // before it counts again).
    private func show(_ ck: String) {
        guard let hit = cache[ck] else { return }
        // A list that comes where there was none fades into its place (WinJS fadeIn, 250 ms linear: animation-sources A38,
        // B17); one that takes another's place is a cut, as the phone's was. It was iOS's spring, 0.3 s, which showed the
        // old names through the new (12-23 rule: words are never cross-faded over other words).
        if entries.isEmpty { withAnimation(.linear(duration: W8.fadeIn)) { entries = hit.0; summary = hit.1 } }
        else { var tr = Transaction(); tr.disablesAnimations = true; withTransaction(tr) { entries = hit.0; summary = hit.1 } }
        render()
    }

    // A stretch's chart worked out ahead, without changing the one on screen.
    func ensure(_ p: Period) {
        let k = kind, ck = key(p, k)
        guard cache[ck] == nil, !computing.contains(ck) else { return }
        // The stretch on screen first: the pages beside it wait for its chart (run 157 reviews: Charts' first open showed a
        // bare header 6.5 s upright while all seven stretches were worked out at once on the history's one reader).
        if p != period, cache[key(period, k)] == nil {
            Task { [weak self] in try? await Task.sleep(nanoseconds: 300_000_000); self?.ensure(p) }
            return
        }
        Task { await compute(p, k) }
    }

    private func compute(_ p: Period, _ k: Kind, again: Bool = false) async {
        let ck = key(p, k)
        if cache[ck] != nil, !again { return }
        computing.insert(ck)
        defer { computing.remove(ck) }
        let sync = HistorySync.shared
        let w = window(p)
        // The stretch on screen on the pages' own connection (run 164 review, blocker 9: Charts a bare header ~4 s on the
        // bundled mock): it never waits behind Start's insights, the twelve weeks and the stretches beside it on `reader`.
        let db = p == period ? HistoryDB.pages : HistoryDB.reader
        var list: [Entry] = []
        var sum: ChartSummary?
        if figured(p) {
            // One trip to the database, not seven (run 165 review, #90: Charts opened as a bare header ~2.5 s upright): each
            // await came back to the main actor between queries, and at launch the main thread is busy building the first
            // screens (twelve stalls of 100-620 ms in its first 6 s, collage-pick-portrait), so every hop waited behind one.
            let withPrev = sync.knows(from: w.prevFrom)
            var isAll = false
            if case .all = p { isAll = true }
            // Not known is not none (run 185, finding 8a and second review 1: the week's albums read "Nothing played in this stretch.
            // 0 plays, 0 artists, 0 albums, 0 songs" for a whole launch beside 822 plays on the artists' page; the history's
            // file had refused the question, and the empty answer was kept as the chart). A question that got no answer is
            // asked again, the page still showing the chart as being worked out; nothing is kept until one comes.
            // All time, as last counted, at once (KeptCharts): on a long history it was counted afresh at every launch, seconds
            // behind a bare header. It is counted again behind what is shown only when something it is made of has changed
            // (the plays, the lengths known, the day its arrows look back from); the mark is read before the count, so a play
            // that lands between the two is counted again next time rather than missed.
            var mark: String?
            if isAll, sync.complete {
                let kept = await KeptCharts.read(k)
                guard cache[ck] == nil else { return }
                if let kept {
                    cache[ck] = (kept.entries, kept.summary)
                    arrived[ck] = Date()
                    if period == p, kind == k { show(ck) }
                    LaunchLog.mark("chart all \(k.noun): kept shown")
                }
                mark = await db.known { $0.chartStamp() } ?? nil
                if let kept, let mark, kept.stamp == mark { LaunchLog.mark("chart all \(k.noun): kept is current"); return }
            }
            var r: ([Entry], ChartSummary)?
            var tries = 0
            while r == nil {
                r = await db.known { $0.chartWhole(k, w, withPrev: withPrev, change: withPrev && !isAll) }
                if r != nil || Task.isCancelled { break }
                tries += 1
                #if canImport(UIKit)
                if tries == 1 { HitchLog.shared.note("chart \(ck) not known yet, asking again") }
                #endif
                try? await Task.sleep(nanoseconds: tries < 10 ? 300_000_000 : 2_000_000_000)
            }
            guard let r else { return }
            list = r.0; sum = r.1
            if let mark {
                LaunchLog.mark("chart all \(k.noun): counted" + (cache[ck] != nil ? " again" : ""))
                let keep = KeptChart(stamp: mark, entries: r.0, summary: r.1); Task.detached(priority: .utility) { KeptCharts.write(k, keep) }
            }
        } else {
            var week: ChartWeek?
            if case .week(let x) = p { week = x }
            // A stretch Last.fm has no period for (the past day): its weekly chart asked for those exact bounds.
            else if p.lastfm == nil, case .days = p { week = ChartWeek(from: w.from, to: w.to) }
            list = await RemoteChart.top(k, period: p.lastfm, week: week)
            if list.isEmpty { emptyRemote.insert(ck) }
        }
        // (A chart counted again over its kept copy takes its place as it stands: it came when the copy did.)
        let over = cache[ck] != nil
        cache[ck] = (list, sum)
        // When it came: a chart that comes while its page is already on screen enters as WP7's list does (ArrivesLate),
        // rather than cutting in on one frame (run 172 review item 9: a bare header 0.8 s, then figures and rows at once).
        if !list.isEmpty, !over { arrived[ck] = Date() }
        // Counted again over the copy already on screen: the list he is looking at takes the new one (nobody else is waiting
        // to put it there when the count was begun ahead, by ensure).
        if over, period == p, kind == k { show(ck) }
    }

    func reloadBump() {
        let k = kind
        if let hit = bumpCache[k] { bump = hit.0; bumpRanks = hit.1; bumpWeeks = hit.2; return }
        guard HistorySync.shared.complete || HistorySync.shared.coveredFrom < Int(Clock.now.timeIntervalSince1970) - 90 * 86400 else { return }
        Task {
            // After the stretch on screen (2 s at most): the twelve weeks are far down the three months' page.
            for _ in 0..<10 where cache[key(period, kind)] == nil { try? await Task.sleep(nanoseconds: 200_000_000) }
            let cal = Calendar.current
            guard let ws = cal.dateInterval(of: .weekOfYear, for: Clock.now)?.start else { return }
            let now = Int(Clock.now.timeIntervalSince1970) + 1
            let weeks: [(Int, Int)] = (0..<12).reversed().compactMap { k in
                guard let s = cal.date(byAdding: .weekOfYear, value: -k, to: ws), let e = cal.date(byAdding: .weekOfYear, value: 1, to: s) else { return nil }
                return (Int(s.timeIntervalSince1970), min(Int(e.timeIntervalSince1970), now))
            }
            guard let first = weeks.first else { return }
            let db = HistoryDB.reader
            let top = await db.top(k, from: first.0, to: now, limit: 10, median: 215)
            let ranks = await db.weekly(k, weeks: weeks, depth: 20)
            bumpCache[k] = (top, ranks, weeks)
            if kind == k { bump = top; bumpRanks = ranks; bumpWeeks = weeks }
        }
    }

    // The collage as one picture to share: the covers drawn edge to edge at 2,000 px, made whenever the grid changes.
    // Drawn off the main thread, a moment after the stretch is landed on, and only when its covers changed: it was drawn
    // on the main thread at every landing of a pivot swipe, in the swipe's own settle (run 49 gate: Charts' swipes
    // dropped about a third of their frames while Library held 53-59 fps).
    @ObservationIgnored private var renderTask: Task<Void, Never>?
    @ObservationIgnored private var renderKey = ""
    func render() {
        let n = min(size, max(3, Int(Double(collageCells(entries, 49).count).squareRoot())))
        let list = collageCells(entries, n * n)
        let key = "\(n)|" + list.map(\.id).joined(separator: ",")
        guard key != renderKey else { return }
        renderKey = key
        renderTask?.cancel()
        shareImage = nil
        guard !list.isEmpty else { return }
        let refs = list.map(\.art), fills = list.map { Palette.from(name: $0.artist + $0.album).vivid }
        renderTask = Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled, let out = await Self.draw(refs, fills, n), !Task.isCancelled else { return }
            shareImage = Image(decorative: out, scale: 1)
        }
    }
    nonisolated private static func draw(_ refs: [ArtRef], _ fills: [Palette.RGB], _ n: Int) async -> CGImage? {
        let side = 2000, cell = side / n
        var images: [CGImage?] = []
        for r in refs { images.append(await ArtStore.shared.image(r, px: 700)) }
        guard !Task.isCancelled,
              let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 0.035, green: 0.035, blue: 0.045, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        ctx.interpolationQuality = .high
        for (i, img) in images.enumerated() {
            let r = CGRect(x: (i % n) * cell, y: side - (i / n + 1) * cell, width: cell, height: cell)
            if let img { ctx.draw(img, in: r) }
            else {
                let p = fills[i]
                ctx.setFillColor(CGColor(red: p.r, green: p.g, blue: p.b, alpha: 1))
                ctx.fill(r)
            }
        }
        return ctx.makeImage()
    }
}

// Charts. Folded and open upright, a pivot: the stretches (week, month, 3 months, 6 months, year, all time, and a past
// week once chosen) across the top in large light type, a swipe from one to the next, each page its own chart; the
// kind (artists, albums, tracks) and "Any week" under them. Open flat, the stretches are chips over the left pane and
// the list and the last twelve weeks fill the right.
struct ChartsTab: View {
    let top: Int
    @Environment(\.paneLayout) private var pane
    @Environment(\.openRoute) private var open
    @State private var all = false
    // The kinds and "any time" on two rows (folded, no room beside Back for both): the pivot gives the accessory both rows.
    @State private var kindStacked = false
    // The width the figures have: folded, the plays are set smaller so the largest count (five figures) fits beside
    // the change unshrunk.
    @Environment(\.pageWidth) private var figuresWidth
    // The stretch it opens on, from the start: set in onAppear it came after the pager had fixed where it begins, and a
    // chart opened on a year showed the week's figures under names with none lit (run 32).
    @State private var page: Int
    init(top: Int) {
        self.top = top
        _page = State(initialValue: Self.pages(ChartsModel.shared).firstIndex(of: ChartsModel.shared.period) ?? 0)
    }
    private var m: ChartsModel { ChartsModel.shared }
    @MainActor private static var posedWeeks = false
    private var pages: [Period] { Self.pages(m) }
    private static func pages(_ m: ChartsModel) -> [Period] { Period.rolling + (m.chosen.map { [.week($0)] } ?? []) }
    // The pivot's page as the stretch says, read as the pager is made: a stretch chosen on the any-time page while Charts was
    // under it makes the pager anew (its names changed) already on that stretch's page. Set afterwards, it whirled through
    // the pages between and landed on "30 days" with the choice gone (run 164 any-days, ad1.jpg 25.3-27.6 s).
    private var pageNow: Binding<Int> {
        Binding(get: { page >= pages.count ? page : (pages.firstIndex(of: m.period) ?? page) }, set: { page = $0 })
    }
    var body: some View {
        Group {
            if pane {
                // Open flat, a Windows 8.1 hub (fable-audit-1209 fix 3): the stretch from Windows 8's drop-down, not a row of
                // words; its figures and collage, then the list, as sections side by side.
                W8Hub(title: "charts", sections: [
                    Panel(0, m.period.name.lowercased()) {
                        // The stretch and "any time" on one row, the kinds and "report" under it (run 198: three on the first row
                        // were wider than the column, so "report" was cut to "r" and couldn't be pressed; here it ends at the
                        // column's edge, as "share" does), the collage's size and Share on its own
                        // heading's row (#106: the size picker stood cut in half at the column's foot; now the fold falls across
                        // the covers, which read as running on).
                        VStack(alignment: .leading, spacing: S.inner) {
                            VStack(alignment: .leading, spacing: S.pair) {
                                HStack(alignment: .bottom, spacing: S.gap) {
                                    W8DropDown(header: "", items: pages, selection: Binding(get: { m.period }, set: { m.period = $0 }), label: { $0.name }, aim: "stretch")
                                    anyWeek(words: true, height: 34)
                                }
                                .zIndex(2)
                                // (The kinds take what "report" leaves and step down a size where that is short; Segments.)
                                HStack(spacing: 0) { kindPicker; reportWord(height: 34).layoutPriority(1) }
                            }
                            .zIndex(2)
                            .padding(.horizontal, S.margin)
                            content(m.period, onlyLeft: true)
                        }
                    },
                    Panel(1, "top \(m.kind.noun)") {
                        // The section's own header names it (run 133: "top albums" twice). Until the list is in, dots, and
                        // the 12 weeks' chart only under the list: it stood alone at the top, then the list arrived over it and
                        // pushed it down ~3 s in (run 140 whole-app review blocker 3).
                        // Open flat too, the ghost ranks while it's worked out, then the rows in their places (run 174 review,
                        // #90: a bare header 0.9 s, then the rows).
                        VStack(alignment: .leading, spacing: S.section) {
                            list(m.entries, titled: false, loading: m.cache[m.key(m.period, m.kind)] == nil)
                            if !m.entries.isEmpty { BumpSection() }
                        }
                        .onChange(of: m.entries.isEmpty, initial: true) { _, e in if !e { FilmReady.mark("charts-list") } }
                    },
                    // Named once, by what it is ("world" stood over "the world's artists").
                    Panel(2, WorldChart.name(m.kind)) { WorldChart(kind: m.kind) },
                ], width: { $0 == 0 ? 440 : 520 })
            } else if pane {
                FoldSplit {
                    Page(top: top) {
                        VStack(alignment: .leading, spacing: S.section) {
                            VStack(alignment: .leading, spacing: S.head) { VStack(alignment: .leading, spacing: 0) { AppTitle(text: "charts"); HubTitle(text: m.period.name.lowercased(), size: WP.pt(58)) }; periods; kindRow.padding(.horizontal, S.margin) }
                            content(m.period, onlyLeft: true)
                        }
                        .padding(.top, S.head)
                    }
                } right: {
                    Page(top: top) {
                        VStack(alignment: .leading, spacing: S.section) {
                            // Never a bare pane while a stretch is worked out: the spinner, or the note when it's empty.
                            if m.entries.isEmpty, m.cache[m.key(m.period, m.kind)] != nil {
                                if !Store.shared.trouble {
                                    // (Last.fm gone: the left pane's card says so; this one doesn't call it empty.)
                                    Text("Nothing in the top \(m.kind.noun) for this stretch.").font(.zune(.body)).foregroundStyle(S.soft)
                                        .padding(.horizontal, S.margin)
                                }
                            }
                            list(m.entries, loading: m.cache[m.key(m.period, m.kind)] == nil); BumpSection()
                        }
                        .padding(.top, S.section)
                    }
                }
            } else {
                Pager(.pivot, page: pageNow, top: top,
                      // The kinds and the way to any week on one row under the names (12-08, "the bottom like bar behavior is
                      // stupid": WP7's application bar along the foot is gone; share sits with the collage it shares).
                      accessory: AnyView(kindRow.padding(.horizontal, S.margin)),
                      // Run 165 review (#52): folded, "any time" went under the kinds but the accessory stayed one 44 pt row
                      // high, so the pivot's cut sliced the key across its middle: an empty half-box, his only folded door
                      // to the presets and a custom range. Two rows get two rows' height.
                      accessoryHeight: kindStacked ? 44 + S.pair * 2 + 48 : 48,
                      panels: pages.enumerated().map { i, p in
                          Panel(i, p.name.lowercased()) {
                              // Lazy: built a first screen at a time (every stretch's page is built at rest).
                              LazyVStack(alignment: .leading, spacing: S.section) {
                                  // His top list straight after the figures, the collage after it: the list is what he
                                  // comes for, and it sat more than a screen down under the picture (review, run 27).
                                  content(p, onlyLeft: false, collage: false)
                                  list(m.cache[m.key(p, m.kind)]?.0 ?? [], current: p == m.period, loading: m.cache[m.key(p, m.kind)] == nil)
                                  if folded, let sum = m.cache[m.key(p, m.kind)]?.1 ?? (p == m.period ? m.summary : nil) {
                                      smallFigures(sum).padding(.horizontal, S.margin)
                                  }
                                  collage(m.cache[m.key(p, m.kind)]?.0 ?? [], current: p == m.period).id("collage")
                                  // The last twelve weeks are three months: they belong on that page.
                                  if p == .days(90) { BumpSection() }
                              }
                              .task(id: "\(m.kind.rawValue)|\(m.generation)") { m.ensure(p) }
                          }
                      } + [Panel(pages.count, "world") { WorldChart(kind: m.kind) }])
                      .id("\(m.chosen?.from ?? 0)-\(m.chosen?.to ?? 0)")
            }
        }
        .onAppear { m.appear(); if let i = pages.firstIndex(of: m.period), i != page { page = i } }
        // His pages warmed while Charts rests (#33: the films, and he, tap a row here first).
        .task(id: pane) { try? await Task.sleep(nanoseconds: 2_000_000_000); await DetailWarm.run(pane: pane) }
        .onChange(of: page) { _, i in if i < pages.count, pages[i] != m.period { m.period = pages[i] } }
        .onChange(of: m.period) { _, p in all = false; if let i = pages.firstIndex(of: p), i != page { page = i } }
        .onChange(of: m.kind) { _, _ in all = false }
        // A page of its own on the one stack (run 150 review B4: it was an iOS sheet with a "close" capsule): WP7's full-mode
        // ListPicker folded and upright, a W8 page open flat; Back is the system's.
        .task {
            // The build's poses for a custom from-to (#61, run 164 review: no still showed a chart or collage for one): dec 1
            // to dec 12 of this year, named as the any-time page names it, on its own pivot page.
            if Pose.name == "range" || Pose.name == "range-collage" {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                let t = LocalDay.today, y = LocalDay.parts(t).year
                let lo = LocalDay.key(year: y, month: 12, day: 1), hi = min(LocalDay.key(year: y, month: 12, day: 12), t)
                let now = Int(Clock.now.timeIntervalSince1970)
                let r = LocalDay.span(min(lo, hi), hi, now: now)
                m.period = .week(ChartWeek(from: r.from, to: r.to, name: AnyDays.say(min(lo, hi)) + " – " + AnyDays.say(hi)))
                return
            }
            // Once a launch: this task begins again each time Charts comes back in front, so the pose opened "any time" again
            // 2 s after every choice made on it, and no film ever showed the chosen stretch's chart at rest (run 185, second review).
            guard Pose.name == "weeks", !Self.posedWeeks else { return }
            Self.posedWeeks = true
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            for _ in 0..<20 where PushTurn.shared.busy { try? await Task.sleep(nanoseconds: 300_000_000) }
            open.weeks()
        }
    }

    // One stretch's chart: its figures and its collage (the list follows, or sits on the right open flat).
    @ViewBuilder private func content(_ p: Period, onlyLeft: Bool, collage withCollage: Bool = true) -> some View {
        // The kept chart first, for the stretch on screen too: between the chart being worked out and it being handed
        // to the page, the page's own list was still empty and read "Nothing played in this stretch." over a full list
        // for a moment (run 44, tap-artist at 11 s).
        let hit = m.cache[m.key(p, m.kind)] ?? (p == m.period ? (m.entries, m.summary) : ([], nil))
        // A spinner only while it's being worked out: a stretch with nothing in it (a quiet past week) or a chart
        // Last.fm didn't send says so, instead of spinning for ever.
        // While it's worked out, nothing here: the list's ghost ranks say so (run 174 review, #90: dots stood over the figures'
        // empty place, then went as the figures came in, and "top artists" jumped ~23 pt on the frame the rows came).
        if hit.0.isEmpty, m.cache[m.key(p, m.kind)] != nil {
            if Store.shared.trouble {
                // The same card as on his page and Now, not bare grey words (run 35); here nothing was kept.
                // And a way to ask again, as Discover has under the same words (stills of 9747637, charts-down folded).
                VStack(alignment: .leading, spacing: S.head) {
                    TroubleNote(nothing: true)
                    Button { m.again() } label: {
                        Text("try again").font(.zune(size: WP.pt(20))).foregroundStyle(.white).padding(.horizontal, 24).frame(height: 48).wpButton()
                    }
                    .buttonStyle(Press())
                }
                .padding(.horizontal, S.margin).clearOfStrip().padding(.vertical, S.head)
            } else {
                Text("Nothing played in this stretch.")
                    .font(.zune(size: WP.pt(19))).foregroundStyle(Z.subtle).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, S.margin).padding(.vertical, S.section)
            }
        }
        // (A stretch with nothing in it says so once, in words: no row of zeros under them.)
        figures(hit.1.flatMap { $0.plays == 0 && hit.0.isEmpty ? nil : $0 }, p).modifier(ArrivesLate(until: p == m.period ? m.entering(p) : .distantPast, index: 0))
        if withCollage { collage(hit.0, current: p == m.period).id("collage") }
    }

    private var kindPicker: some View {
        Segments(items: Kind.allCases, selection: Binding(get: { m.kind }, set: { m.kind = $0 }), fill: true) { $0.name }
    }

    // The kind and the way to any week, on one row: "Any week" in words when there's room for them beside the kinds, its
    // calendar alone when not (run 25, folded: the row ran on under the clock).
    // Beside the strip's Back it ends short of the box (run 164 review, #52: folded the key was cut to "any" with its box
    // open on the right, under Back); with no room for the key whole beside the kinds, "any time" goes under them.
    private var kindRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: S.gap) { kindPicker; anyWeek(words: true); reportWord() }
            VStack(alignment: .leading, spacing: S.pair * 2) { kindPicker; HStack(spacing: S.gap) { anyWeek(words: true); reportWord() } }
        }
        // Which form it took, by its height (two rows stand ~92 pt, one 44): the pivot sizes its accessory from it.
        .onGeometryChange(for: Bool.self) { $0.size.height > 64 } action: { if kindStacked != $0 { kindStacked = $0 } }
        .clearOfBox()
    }

    // Words only, lowercase, regular (fidelity-audit-1214 F10/F18: the narrow form was an SF calendar glyph).
    // Beside "report" it is that word's size, as "chart" and "report" are on its own page; it was 44 high at 15.
    private func anyWeek(words: Bool, height: CGFloat = 48) -> some View {
        Button { open.weeks() } label: { rowWord(words ? "any time" : "any", height) }
            .buttonStyle(Press())
            .modifier(FilmAim(name: "any-time"))
            .accessibilityLabel("Any time")
    }
    // The stretch he is on, whichever it is (a preset, a week, any days), as a report: its place is beside the way to choose one
    // (his ruling of 12-16: charts, collages and reports take any stretch). On "world" there is no stretch of his to report.
    private func reportWord(height: CGFloat = 48) -> some View {
        let world = !pane && page >= pages.count
        return Button { AnyDays.report(on: m.period, open) } label: { rowWord("report", height) }
            .buttonStyle(Press())
            .modifier(FilmAim(name: "chart-report"))
            .opacity(world ? 0 : 1).allowsHitTesting(!world).accessibilityHidden(world)
            .accessibilityLabel("Report on \(m.period.name.lowercased())")
    }
    // A word button (20 pt, 48 high, 24 at each side); open flat, beside a drop-down, as tall as it (34 at 15, as "share" is).
    private func rowWord(_ t: String, _ height: CGFloat) -> some View {
        Text(t).padding(.horizontal, height < 44 ? 12 : 24)
            .font(height < 44 ? .zune(.subheadline) : .zune(size: WP.pt(20))).foregroundStyle(.white).lineLimit(1).fixedSize()
            .frame(height: height)
            .wpButton()
            // (Still 44 pt to the finger where it is drawn 34 high.)
            .padding(.vertical, max(0, (44 - height) / 2)).contentShape(Rectangle()).padding(.vertical, min(0, (height - 44) / 2))
    }

    // Open flat: the stretches in the same glass bar as every other choice (a past week among them once chosen),
    // scrolling with a fade when they outrun the pane, and the way to choose a week under it with the kind.
    // Two rows of three, each spread across the pane, so every stretch shows whole ("All time" was cut to "A" at the
    // pane's edge, run 33); a past week, once chosen, on a row of its own.
    private var periods: some View {
        let pick = Binding(get: { m.period }, set: { m.period = $0 })
        return VStack(alignment: .leading, spacing: S.pair * 2) {
            Segments(items: Array(Period.rolling.prefix(3)), selection: pick, fill: true) { $0.name }
            Segments(items: Array(Period.rolling.dropFirst(3).prefix(2)), selection: pick, fill: true) { $0.name }
            Segments(items: Array(Period.rolling.dropFirst(5)), selection: pick, fill: true) { $0.name }
            if case .week = m.period { Segments(items: [m.period], selection: pick, fill: true) { $0.name } }
        }
        .padding(.horizontal, S.margin)
    }

    @ViewBuilder private func figures(_ s: ChartSummary?, _ p: Period) -> some View {
        if let s { figuresRow(s, p) }
        else if m.cache[m.key(p, m.kind)] == nil, m.figured(p) {
            // Its room kept while the chart is worked out (run 174 review, #90: the figures row had no place, so the heading
            // and the ghost ranks under it jumped down when it came): the same row, unseen, at its own height.
            figuresRow(ChartSummary(plays: 8888, secs: 360000, artists: 888, albums: 888, tracks: 888, change: 0.88), p)
                .hidden().accessibilityHidden(true)
        }
    }
    @ViewBuilder private func figuresRow(_ s: ChartSummary, _ p: Period) -> some View {
            let size: CGFloat = figuresWidth < 440 ? 50 : 64
            VStack(alignment: .leading, spacing: S.inner) {
                HStack(alignment: .lastTextBaseline, spacing: S.figures) {
                    VStack(alignment: .leading, spacing: S.pair) {
                        // A slot of one height whatever the count: a shrunk figure was shorter and everything under it
                        // rose, about 21 pt between week and 6 months folded (run 33).
                        Text(number(s.plays)).font(.zune(size: size, .thin)).monospacedDigit().foregroundStyle(.white)
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .frame(height: ceil(size * 1.2), alignment: .bottom)
                        Text("plays").font(.zune(size: WP.pt(20))).foregroundStyle(Z.subtle)
                    }
                    if let c = s.change {
                        // A change that rounds to nothing is "level" over "with the week before", as the report and the tiles
                        // say it (it read "↑ 0%").
                        let level = Int((abs(c) * 100).rounded()) == 0
                        VStack(alignment: .leading, spacing: S.pair) {
                            HStack(spacing: 4) {
                                if level { Text("level").font(.zune(size: WP.pt(30), .light)) } else {
                                    Text(c >= 0 ? "↑" : "↓").font(.zune(.title3))
                                    Text("\(Int((abs(c) * 100).rounded()))%").font(.zune(size: WP.pt(30), .light)).monospacedDigit()
                                }
                            }
                            .foregroundStyle(.white)
                            // One line on every page, so what follows sits at the same height on each ("against the
                            // 3 months before" wrapped and moved "top albums", run 32).
                            // (The size of every figure's label, 18.667 px, as the report has this same line; it was 15, which it keeps
                            // open flat: "vs the 6 months before" has 136 pt there.)
                            Text((level ? "with " : "vs ") + p.before).font(.zune(size: pane ? 15 : 18)).foregroundStyle(Z.subtle).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Spacer(minLength: 0)
                }
                // The four small figures in one row in every posture: two rows of them folded filled the first screen
                // before the list he comes for (run 32). Folded they now follow the list (run 172 review item 6: with
                // "any time" on its own row the first row of the chart began 72 % down the screen, 2.5 rows showing).
                if !folded { smallFigures(s) }
            }
            .padding(.horizontal, S.margin)
    }
    // Folded, under 440 pt for the figures: the pivot's chart puts the small figures after the list.
    private var folded: Bool { figuresWidth < 440 && !pane }
    @ViewBuilder private func smallFigures(_ s: ChartSummary) -> some View {
                // Folded a year's "2,187 h" ran into "533" (run 37): a size smaller there, and more air between them.
                // Open flat and folded a day's "4 h 51 min" was cut to "4 h 51 m…" and drawn smaller than the three beside it
                // (run 198): there it is "4 h 51", and the first column is as wide as it needs (LeadColumns).
                let narrow = pane || figuresWidth < 440
                LeadColumns(gap: narrow ? 16 : S.figures) {
                    ForEach(Array([
                        s.secs.map { ((narrow ? Spell.short($0) : nil) ?? duration($0), "listening") },
                        (number(s.artists), "artists"),
                        (number(s.albums), "albums"),
                        (number(s.tracks), "songs"),
                    ].compactMap { $0 }.enumerated()), id: \.offset) { _, f in
                        Figure(value: f.0, label: f.1, size: figuresWidth < 440 ? 21 : 24)
                    }
                }
    }

    // The covers edge to edge, a hairline apart, in the grid chosen; shared as one picture.
    @ViewBuilder private func collage(_ entries: [Entry], current: Bool) -> some View {
        if !entries.isEmpty {
            // Only the sizes this stretch can fill (run 120 gate: a 7 × 7 of a week with 40 artists had a five-cell last row).
            // Counted as the collage counts them (one cover each, no repeats): run 123's week had more entries than covers.
            let fill = collageCells(entries, 49).count
            let sizes = ChartsModel.sizes.filter { $0 * $0 <= max(9, fill) }
            let n = sizes.contains(m.size) ? m.size : (sizes.last ?? 3)
            let cells = collageCells(entries, n * n)
            VStack(alignment: .leading, spacing: S.head) {
                // Air above its name, so scrolled up under the kinds it never reads as a fourth kind wrapped onto its own
                // line (run 172 review: "collage" alone under "artists albums songs", lfm-charts-5x5-portrait).
                if !pane { SectionHead(text: "collage").padding(.top, S.head) }
                // The size as a picker (Richard, 12-04): WP7's ListPicker folded and upright, Windows 8's drop-down open flat.
                let pick = Binding(get: { n }, set: { m.size = $0; UserDefaults.standard.set($0, forKey: "grid"); m.render() })
                HStack(alignment: pane ? .center : .bottom, spacing: S.gap) {
                    if pane {
                        SectionHead(text: "collage").fixedSize()
                        W8DropDown(header: "", items: sizes, selection: pick, label: { "\($0) × \($0)" }, demo: current, width: 96)
                        Spacer(minLength: 0)
                        CollageShare(current: current)
                    } else {
                        WPListPicker(header: "size", items: sizes, selection: pick, label: { "\($0) × \($0)" }, demo: current)
                    }
                }
                .zIndex(1)
                // A new size cross-fades in place, the old grid under the new one (run 175 review, collage U: the old grid
                // stood 0.5 s under "3 × 3", then the cells slid and grew into the new grid after the page had jumped).
                // Both grids are the section's width square, so nothing below moves.
                ZStack(alignment: .top) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 1), count: n), spacing: 1) {
                        ForEach(cells) { e in
                            Opens(route: e.route, zoom: "collage|\(e.id)") {
                                ArtView(e.art, px: n >= 6 ? 200 : n >= 5 ? 300 : 500, corner: 0).zoomSource("collage|\(e.id)")
                            }
                            .accessibilityLabel("\(e.rank). \(e.title)")
                        }
                    }
                    .id(n)
                    .transition(.opacity)
                }
                // Square, as Zune's covers: no rounded clip (a shape clip is drawn off screen in every frame of a scroll).
                .animation(.linear(duration: W8.fadeIn), value: n)
            }
            .modifier(HoldsRoom(key: n))
            .padding(.horizontal, S.margin)
        }
    }

    // "Show all" opens the stretch on show only, its rows made as they scroll in: `all` was one flag for every stretch's
    // page, so a tap built ~100 rows with covers on each built page at once, inside an animation (his phone, build 85:
    // a charts tap held the main thread 2.1 s).
    @ViewBuilder private func list(_ entries: [Entry], current: Bool = true, titled: Bool = true, loading: Bool = false) -> some View {
        // The ghost and the rows in one place (run 174 review, #90: the ghost ranks went, one bare frame, then the rows rose
        // in from 28 pt below): the rows fade in where the ghost's ranks stand while the ghost fades out over them, so the
        // heading and every rank stay put and no frame is ever bare.
        ZStack(alignment: .topLeading) {
            if entries.isEmpty && loading {
                // Never a bare header while the chart is worked out (run 173 review, #90): the list's own shape, its ranks
                // and cover places, rising in as WP7's list does; the rows take their places when they come.
                ChartGhost(title: titled ? "top \(m.kind.noun)" : nil)
                    .transition(.opacity.animation(.linear(duration: 0.22)))
            }
            rows(entries, current: current, titled: titled)
        }
    }
    @ViewBuilder private func rows(_ entries: [Entry], current: Bool, titled: Bool) -> some View {
        if !entries.isEmpty {
            let open = all && current
            let shown = open ? entries : Array(entries.prefix(10))
            VStack(alignment: .leading, spacing: S.head) {
                if titled { SectionHead(text: "top \(m.kind.noun)") }
                LazyVStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, e in
                        EntryRow(e: e, context: "chart", peak: entries.first?.plays)
                            .modifier(ArrivesLate(until: current ? m.entering(m.period) : .distantPast, index: 1 + i, rise: 0))
                            // The films tap the first row of the chart in front by name (run 172: a fraction missed it); the second for a second
                            // visit in one launch (run 179 review #33c: first-time cost as its own number).
                            .modifier(FilmAim(name: current && i < 2 ? "row\(i + 1)" : ""))
                    }
                }
                if entries.count > 10 {
                    Button { all.toggle() } label: {
                        Text(open ? "Show the top 10" : "Show all \(entries.count)").textCase(.lowercase).font(.zune(size: WP.pt(18))).foregroundStyle(.white)
                            .frame(maxWidth: .infinity).frame(height: 44)
                            .wpButton()
                    }
                    .buttonStyle(Press())
                    .padding(.top, S.pair)
                }
            }
            .padding(.horizontal, S.margin)
        }
    }
}

// The collage's Share, on its own: the picture arriving redraws this button only, not every page of the pivot (the tab
// read the picture itself, and every stretch's page was built again as it was let go and as it came).
// A smaller size chosen keeps the room the collage stood in until the page goes (run 165 review, cpU.jpg 19.5 → 20.0:
// 6 × 6 → 3 × 3 at the page's foot made the page shorter than where it was scrolled, the scroll view clamped, and the
// page jumped from the collage up to the list's rows 9-10). The covers shrink in place under the picker; the ground
// below them stays, so nothing he was looking at moves.
// Run 175 review (collage U, regressed): the page jumped ~130 pt as the size was chosen. The open list had pushed the page
// 132 pt longer (three rows), he (and the film) stood at the foot of that longer page, the list closed, and at the next
// layout (the new size) the scroll view clamped the offset to the shorter page. Now the room the section ever stood in is
// kept, the open list's included, so the page never gets shorter under him while it is open; the offset stays put.
private struct HoldsRoom: ViewModifier {
    let key: Int
    @State private var floor: CGFloat = 0
    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in if h > floor + 0.5 { floor = h } }
            .frame(minHeight: floor, alignment: .top)
    }
}

private struct CollageShare: View {
    let current: Bool
    var bar = false
    private var m: ChartsModel { ChartsModel.shared }
    var body: some View {
        if bar {
            if let img = m.shareImage {
                ShareLink(item: img, preview: SharePreview("Your \(m.period.name.lowercased()) in \(m.kind.noun)", image: img)) {
                    AppBarIcon(icon: "square.and.arrow.up", label: "share")
                }
                .buttonStyle(Tilt())
            } else {
                AppBarIcon(icon: "square.and.arrow.up", label: "share", dim: true)
            }
        } else if current, let img = m.shareImage {
            ShareLink(item: img, preview: SharePreview("Your \(m.period.name.lowercased()) in \(m.kind.noun)", image: img)) {
                // Beside its drop-down, open flat, as tall as it (34), as "any time" is beside the stretch's; still 44 to the finger.
                Text("share").font(.zune(.subheadline)).foregroundStyle(.white)
                    .padding(.horizontal, 16).frame(height: 34)
                    .wpButton()
                    .padding(.vertical, 5).contentShape(Rectangle()).padding(.vertical, -5)
            }
            .buttonStyle(Press())
        } else {
            Text("share").font(.zune(.subheadline))
                .padding(.horizontal, 16).frame(height: 34).foregroundStyle(S.soft)
                .wpButton()
                .accessibilityLabel("Share, getting the picture ready")
        }
    }
}

// The ten most played across the last twelve weeks, their rank each week as lines in their covers' colours (rank 1 at
// the top), falling off the foot when out of the top 20. Tap a name to follow its line.
struct BumpSection: View {
    @State private var follow: String?
    @State private var picked = 0
    private var m: ChartsModel { ChartsModel.shared }
    var body: some View {
        if !m.bump.isEmpty, m.bumpRanks.count >= 2 {
            let depth = 15
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: "the last 12 weeks")
                VStack(alignment: .leading, spacing: S.inner) {
                    chart(depth)
                    legend
                }
                .card()
                .sensoryFeedback(.tick, trigger: picked)
            }
            .padding(.horizontal, S.margin)
        }
    }
    private func colour(_ e: Entry) -> Color { (ArtStore.shared.palette(e.art) ?? Palette.from(name: e.artist + e.album)).vivid.color }
    private func chart(_ depth: Int) -> some View {
        let weeks = m.bumpRanks.count
        return VStack(spacing: S.pair * 2) {
            Canvas { ctx, size in
                let left: CGFloat = 22, right: CGFloat = 8
                let w = size.width - left - right, h = size.height - 8
                func x(_ i: Int) -> CGFloat { left + CGFloat(i) / CGFloat(weeks - 1) * w }
                func y(_ r: Int) -> CGFloat { 4 + CGFloat(r - 1) / CGFloat(depth - 1) * h }
                for r in [1, 5, 10, 15] {
                    ctx.draw(Text("\(r)").font(.zune(.caption2, .medium)).foregroundStyle(S.soft), at: CGPoint(x: 8, y: y(r)))
                    ctx.stroke(Path { $0.move(to: CGPoint(x: left, y: y(r))); $0.addLine(to: CGPoint(x: size.width - right, y: y(r))) }, with: .color(.white.opacity(0.05)), lineWidth: 1)
                }
                // The line followed is drawn last, bright and thick; the rest stay as a faint weave behind it.
                let lead = followed
                for e in m.bump.sorted(by: { a, _ in a.id != lead }) {
                    let on = e.id == lead
                    let c = colour(e).opacity(on ? 1 : 0.28)
                    var runs: [[CGPoint]] = [], run: [CGPoint] = []
                    for i in 0..<weeks {
                        if let r = m.bumpRanks[i][e.rankKey], r <= depth { run.append(CGPoint(x: x(i), y: y(r))) }
                        else if !run.isEmpty { runs.append(run); run = [] }
                    }
                    if !run.isEmpty { runs.append(run) }
                    for pts in runs {
                        var path = Path()
                        smooth(&path, pts, move: true)
                        ctx.stroke(path, with: .color(c), style: StrokeStyle(lineWidth: on ? 4.5 : 1.8, lineCap: .round, lineJoin: .round))
                        for p in pts {
                            let d: CGFloat = on ? 9 : 4
                            ctx.fill(Path(CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)), with: .color(c))
                        }
                    }
                }
            }
            .frame(height: 260)
            HStack {
                if let f = m.bumpWeeks.first { Text(dateShort(f.0)) }
                Spacer()
                Text("This week")
            }
            .font(.zune(.caption2, .medium)).foregroundStyle(S.soft)
            .padding(.leading, 22)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ranks over the last twelve weeks: " + m.bump.map { e in "\(e.title), now \(m.bumpRanks.last?[e.rankKey].map { "number \($0)" } ?? "out of the top 20")" }.joined(separator: "; "))
    }
    // Followed: the one tapped, else the most played across the twelve weeks (the longest line to follow).
    private var followed: String? { follow ?? m.bump.first?.id }
    private var byNow: [Entry] { m.bump }
    private var legend: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: S.figures)], alignment: .leading, spacing: S.pair * 2) {
            ForEach(byNow) { e in
                let on = followed == e.id
                Button { follow = e.id; picked += 1 } label: {
                    HStack(spacing: 8) {
                        // Every name at full strength with its line's colour (dimmed read as switched off; review
                        // 2026-11-14, item 13); the one followed is bold with a heavier mark. Its rank now says what it is.
                        Rectangle().fill(colour(e)).frame(width: on ? 18 : 14, height: on ? 6 : 4).frame(width: 18)
                        Text(e.title).font(.zune(.subheadline)).foregroundStyle(.white).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(m.bumpRanks.last?[e.rankKey].map { "#\($0)" } ?? "off").font(.zune(.subheadline)).monospacedDigit().foregroundStyle(.white.opacity(0.85))
                            .accessibilityLabel(m.bumpRanks.last?[e.rankKey].map { "number \($0) this week" } ?? "off the chart this week")
                    }
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(Press())
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

// Any of his weeks, newest first, a year at a time, each with its most played cover and its plays.
struct WeekPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.paneLayout) private var pane
    @State private var year: Int?
    @State private var scrolled = false
    private var m: ChartsModel { ChartsModel.shared }
    var body: some View {
        let byYear = Dictionary(grouping: m.weeks, by: \.year)
        let years = byYear.keys.sorted(by: >)
        // Open flat the stretches take the width of their longest words, so the years, the third column, stand whole at the
        // edge: they peeked in as a column of ghost "2(" under the strip's fade (run 185). Folded sideways u is smaller and
        // the hub pans a section at a time: as it was.
        let short = Win.bounds.height < 500
        Group {
            Group {
                if pane {
                    // Open flat a Windows 8.1 hub (run 164 review, #6/#61: a WP-size title over two panes of its own, the
                    // drop-downs jumbled, "2026 49 weeks" headed twice): the hub's header, then its sections side by side,
                    // each under its own header: the stretches, the custom days, his years, and the chosen year's weeks.
                    let y = year ?? years.first
                    W8Hub(title: "any time", sections: [
                        Panel(0, "stretches") { AnyDays(part: .stretches).padding(.horizontal, S.margin) },
                        Panel(1, "custom") { AnyDays(part: .custom).padding(.horizontal, S.margin) },
                        Panel(2, "weeks") {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(years, id: \.self) { yy in yearRow(yy, weeks: byYear[yy]?.count ?? 0, on: yy == y) }
                                if m.weeks.isEmpty { noWeeks.padding(.top, S.head) }
                            }
                            .padding(.horizontal, S.margin)
                        },
                        Panel(3, y.map(String.init) ?? "") {
                            VStack(spacing: 0) { ForEach(y.flatMap { byYear[$0] } ?? []) { w in WeekRow(w: w) { m.period = .week(w); dismiss() } } }
                                .padding(.horizontal, S.margin)
                                .id(y)
                                .transition(.opacity)
                        },
                    ], width: { [short ? 300 : 236, 360, 260, 440][$0] })
                    .sensoryFeedback(.tick, trigger: year)
                } else {
                    // A page like every pushed page (run 157 early review: a ScrollView of its own left a black band across
                    // the top behind Back and the clock, and the title under Back).
                    Page(capsRow: true, scrolled: $scrolled) {
                        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: []) {
                            AppTitle(text: "charts", besideBack: true)
                            HubTitle(text: "any time", size: WP.title1).padding(.bottom, S.head)
                            AnyDays().padding(.horizontal, S.margin).padding(.bottom, S.section)
                            ForEach(years, id: \.self) { y in
                                SectionHead(text: String(y)).padding(.horizontal, S.margin).padding(.top, y == years.first ? 0 : S.section).padding(.bottom, S.head)
                                ForEach(byYear[y] ?? []) { w in WeekRow(w: w) { m.period = .week(w); dismiss() } .padding(.horizontal, S.margin) }
                            }
                            if m.weeks.isEmpty { noWeeks.padding(.top, S.head) }
                        }
                        .padding(.bottom, S.section)
                    }
                }
            }
            // Upright the tray only once something has scrolled under it (run 164 review, #52: lfm-weeks-portrait had a hard
            // black band behind Back over the page's small capitals at rest).
            .modifier(BarFade(on: pane || scrolled))
            // No dim over the hubs' wash: "any time" stood flat black (stills of 9747637).
            .background { Backdrop(ref: Ground.hubs.pick?.ref) }
            .toolbarBackground(.hidden, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
        }
        .task { await ask() }
    }
    // Last.fm's list of weeks didn't come, and none was kept: said, with a way to ask again, never dots for ever.
    @State private var away = false
    private func ask() async {
        guard m.weeks.isEmpty else { return }
        away = false
        m.weeks = await ChartWeek.load()
        if !Task.isCancelled, m.weeks.isEmpty { away = true }
    }
    @ViewBuilder private var noWeeks: some View {
        if away {
            VStack(alignment: .leading, spacing: S.head) {
                Text(Net.shared.online ? "Last.fm isn't answering, so its weeks aren't here. Every other stretch still works." : "You're offline, so Last.fm's weeks aren't here. Every other stretch still works.")
                    .font(.zune(size: WP.pt(19))).foregroundStyle(Z.subtle).fixedSize(horizontal: false, vertical: true)
                Button { Task { await ask() } } label: {
                    Text("try again").font(.zune(size: WP.pt(20))).foregroundStyle(.white).padding(.horizontal, 24).frame(height: 48).wpButton()
                }
                .buttonStyle(Press())
            }
            .padding(.horizontal, pane ? 0 : S.margin)
        } else { WPDots() }
    }
    // A year on the left pane: large and thin, its weeks beside it; the chosen one lit with a bar at its edge.
    private func yearRow(_ y: Int, weeks: Int, on: Bool) -> some View {
        Button { year = y } label: {
            HStack(alignment: .firstTextBaseline, spacing: S.gap) {
                // (A list's item, as the stretches beside it; it was 44.)
                Text(String(y)).font(.zune(size: S.large, .light)).monospacedDigit().foregroundStyle(.white.opacity(on ? 1 : 0.55))
                Text(weeks == 1 ? "1 week" : "\(weeks) weeks").font(.zune(.subheadline)).monospacedDigit().foregroundStyle(S.soft)
                Spacer(minLength: 0)
            }
            .padding(.vertical, S.pair)
            .contentShape(Rectangle())
        }
        .buttonStyle(Press())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// Figures in a row of equal columns, but for the first, which has all the width it needs (LeadRule); the others share the rest.
struct LeadColumns: Layout {
    let gap: CGFloat
    private func widths(_ width: CGFloat, _ subviews: Subviews) -> [CGFloat] {
        LeadRule.widths(Double(width), gap: Double(gap), count: subviews.count, lead: Double(subviews.first?.sizeThatFits(.unspecified).width ?? 0)).map { CGFloat($0) }
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.reduce(CGFloat(0)) { $0 + $1.sizeThatFits(.unspecified).width } + gap * CGFloat(max(0, subviews.count - 1))
        let w = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? ideal
        let ws = widths(w, subviews)
        return CGSize(width: w, height: zip(subviews, ws).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (v, w) in zip(subviews, widths(bounds.width, subviews)) {
            v.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading, proposal: ProposedViewSize(width: w, height: nil))
            x += w + gap
        }
    }
}

struct WeekRow: View {
    let w: ChartWeek
    let pick: () -> Void
    // One row of a list, in the lists' one measure (ListItem, #116): it was 20 over 15 beside a 52 pt cover in every posture.
    @Environment(\.w8Section) private var w8
    @State private var top: (plays: Int, artist: String, album: String, url: String?)?
    var body: some View {
        Button(action: pick) {
            HStack(spacing: S.gap) {
                ZStack {
                    if let t = top, !t.album.isEmpty { ArtView(ArtRef(artist: t.artist, album: t.album, url: t.url), px: 156, corner: 0) }
                    else { Rectangle().fill(.white.opacity(0.06)) }
                }
                .frame(width: ListItem.art(w8), height: ListItem.art(w8))
                VStack(alignment: .leading, spacing: 0) {
                    RowName(w.label.lowercased(), w8: w8)
                    Text(top.map { $0.artist.isEmpty ? " " : $0.artist } ?? " ").font(ListItem.line(w8)).foregroundStyle(Z.subtle).lineLimit(1)
                    // The week's plays against twice his usual week: a long bar was a big week (review 2026-11-14, item 16).
                    if let usual = Store.shared.insights.pace?.usualBand.last?.mid, usual > 0 {
                        GeometryReader { g in
                            Rectangle().fill(S.accent.opacity(top == nil ? 0 : 0.9)).frame(width: max(4, g.size.width * min(1, CGFloat(top?.plays ?? 0) / CGFloat(usual * 2))), height: 4)
                        }
                        .frame(height: 4).padding(.top, S.pair)
                        .accessibilityHidden(true)
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 8)
                Text(top.map { number($0.plays) } ?? "").font(.zune(.title3, .light)).monospacedDigit().foregroundStyle(.white)
            }
            .padding(.vertical, S.row / 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(Press())
        .task(id: w.from) { top = await HistoryDB.reader.weekTop(from: w.from, to: w.to) }
    }
}

// A collage's cells: one per cover, never the same cover twice. Tracks from one album all carry its cover, and a year of
// tracks drew the same cover two to four times (run 27), which reads as broken.
func collageCells(_ entries: [Entry], _ count: Int) -> [Entry] {
    var seen = Set<String>(), out: [Entry] = []
    for e in entries where out.count < count {
        let k = e.art.url.flatMap { $0.isEmpty ? nil : $0 } ?? (e.art.album.isEmpty ? e.id : e.art.key)
        if seen.insert(k).inserted { out.append(e) }
    }
    return out
}

// Everyone's chart on Last.fm this week, beside his (fable-audit-1209 §2 item 7): its artists or songs, each marked with his
// own plays of it from his history, so his week reads against the world's. (Last.fm has no global album chart: albums show
// its artists.)
struct WorldChart: View {
    let kind: Kind
    @State private var list: [Entry] = []
    @State private var loaded = false
    // Everyone's listeners of each, as Last.fm's chart gives them: an artist's second line.
    @State private var reach: [String: Int] = [:]
    // Folded his plays follow the line under the name; one he has never played has nothing to add to it there.
    @Environment(\.stripInset) private var strip
    @Environment(\.w8Section) private var w8
    static func name(_ k: Kind) -> String { k == .tracks ? "the world's songs" : "the world's artists" }
    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            SectionHead(text: Self.name(kind), restatesHub: true).padding(.bottom, w8 ? 0 : S.head)
            if list.isEmpty { if loaded { Text("Last.fm's chart isn't answering.").font(.zune(size: WP.pt(19))).foregroundStyle(Z.subtle) } else { WPDots() } }
            ForEach(list) { e in 
                // His plays once (run 198: "you: 16,700" stood over "16,700 plays" on every row).
                EntryRow(e: e, context: "world", trailing: e.plays > 0 ? "you: \(number(e.plays))" : strip > 0 ? " " : "–", under: reach[e.id].map { "\(compact($0)) listeners" }, counted: true)
            }
        }
        .padding(.horizontal, S.margin)
        .task(id: kind == .tracks) {
            let tracks = kind == .tracks
            let j = try? await LastFM.shared.call(tracks ? "chart.gettoptracks" : "chart.gettopartists", ["limit": "40"], fresh: 6 * 3600)
            var out: [Entry] = [], heard: [String: Int] = [:]
            for (i, x) in (j?[tracks ? "tracks" : "artists"][tracks ? "track" : "artist"].array ?? []).enumerated() {
                let name = x["name"].text
                guard !name.isEmpty else { continue }
                let artist = tracks ? (x["artist"]["name"].string ?? x["artist"].text) : name
                out.append(Entry(kind: tracks ? .tracks : .artists, artist: artist, album: "", track: tracks ? name : "", plays: 0,
                                 image: Scrobble.bestImage(x["image"]), rank: i + 1))
                // (A song's second line is its artist.)
                if !tracks, let n = x["listeners"].int, n > 0, let e = out.last { heard[e.id] = n }
            }
            // His own plays of each, from his history.
            let db = HistoryDB.reader
            var mine: [Int] = []
            if tracks {
                for e in out { mine.append(await db.playsOf(artist: e.artist, tracks: [e.track]).values.first ?? 0) }
            } else {
                let m = await db.playsOf(artists: out.map(\.artist))
                mine = out.map { m[$0.artist] ?? m[$0.artist.lowercased()] ?? 0 }
            }
            out = out.enumerated().map { i, e in Entry(kind: e.kind, artist: e.artist, album: "", track: e.track, plays: mine[i], image: e.image, rank: e.rank) }
            withAnimation(.linear(duration: W8.fadeIn)) { list = out; reach = heard; loaded = true }
        }
    }
}

// A chart's shape before it is in (run 173 review, #90): its first seven ranks, each with its cover's place in a quiet tint
// of the accent (WP's own stand-in for missing art) and the height of a row, entering as WP7's list does, so the page is
// never a header alone; the rows land in the same places.
struct ChartGhost: View {
    var title: String?
    var rows = 7
    @Environment(\.w8Section) private var w8
    var body: some View {
        VStack(alignment: .leading, spacing: S.head) {
            if let title { SectionHead(text: title) }
            VStack(spacing: 0) {
                ForEach(1...rows, id: \.self) { i in
                    HStack(spacing: S.gap) {
                        Text("\(i)").font(.zune(size: WP.pt(28), .thin)).monospacedDigit().foregroundStyle(Z.subtle).frame(width: 40)
                        Rectangle().fill(S.accent.opacity(0.16)).frame(width: ListItem.art(w8), height: ListItem.art(w8))
                        VStack(alignment: .leading, spacing: 0) { Text("M").font(ListItem.title(w8)); Text("M").font(ListItem.line(w8)) }.hidden()
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, S.row / 2)
                    .enters(i)
                }
            }
        }
        .padding(.horizontal, S.margin)
        .accessibilityHidden(true)
    }
}
