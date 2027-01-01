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

// One chart worked out: its list, its figures, and the covers its collage can show (one each, no repeats), all made off the main thread.
struct ChartHit: Sendable {
    let entries: [Entry]
    let summary: ChartSummary?
    let cells: [Entry]
    static func make(_ entries: [Entry], _ summary: ChartSummary?) async -> ChartHit {
        ChartHit(entries: entries, summary: summary, cells: collageCells(entries, 49))
    }
    func same(as o: ChartHit) -> Bool { entries == o.entries && summary == o.summary }
}
// The chart of one stretch and kind, on its own: read by the page that shows it and by nothing else. They were one dictionary, read by
// the whole tab, so a chart coming in for a stretch he wasn't looking at worked out every page of the pivot again.
@MainActor @Observable final class ChartKept {
    fileprivate(set) var hit: ChartHit? { didSet { serial += 1 } }
    // One more for each chart put here (Hears).
    @ObservationIgnored fileprivate(set) var serial = 0
    // When it came to a page that had none: its parts made in that moment still enter (ArrivesLate).
    @ObservationIgnored fileprivate(set) var came = Date.distantPast
    // Which edition of the charts it is of (ChartsModel.generation); an older one stands on the page until the new one is counted.
    @ObservationIgnored fileprivate var made = -1
}
// What one stretch's page shows: the kind and the collage's size. A choice is told to the page on screen at once and to the ones beside
// it once the choosing has rested (ChartsModel.follow), so a press on "artists" works out one page and not eight.
@MainActor @Observable final class StretchFace {
    fileprivate(set) var kind: Kind
    fileprivate(set) var size: Int
    fileprivate(set) var front: Bool
    // The same, for what is only asked while a page is made.
    @ObservationIgnored fileprivate(set) var isFront: Bool
    init(kind: Kind, size: Int, front: Bool) { self.kind = kind; self.size = size; self.front = front; isFront = front }
    fileprivate func show(_ k: Kind, _ n: Int) { if kind != k { kind = k }; if size != n { size = n } }
    fileprivate func stand(_ on: Bool) { if isFront != on { isFront = on; front = on } }
}
// The last twelve weeks of one kind.
@MainActor @Observable final class BumpKept {
    struct Weeks: Sendable { var top: [Entry] = []; var ranks: [[String: Int]] = []; var weeks: [(Int, Int)] = [] }
    fileprivate(set) var of = Weeks() { didSet { serial += 1 } }
    @ObservationIgnored fileprivate(set) var serial = 0
    @ObservationIgnored fileprivate var made = -1
    @ObservationIgnored fileprivate var asked = false
}

@MainActor @Observable final class ChartsModel {
    static let shared = ChartsModel()
    // (-period N, -kind N, -grid N: the build's poses for a stretch, a kind and a collage other than the first.)
    // The week unless a pose asks for another (the past day is first in the row, the week stays the default).
    var period: Period = Period.rolling[min(max(UserDefaults.standard.object(forKey: "period") == nil ? 1 : UserDefaults.standard.integer(forKey: "period"), 0), Period.rolling.count - 1)] {
        didSet {
            guard period != oldValue else { return }
            if case .week(let w) = period, chosen != w { chosen = w }
            // The page he is on now, with the kind and size it should have (it has them already, unless he was quicker than `follow`).
            face(period).show(kind, size)
            for (p, f) in faces { f.stand(p == period) }
            reload(); follow()
        }
    }
    // The last stretch he chose for himself (a past week, any days, "november"): its own pivot page beside the rolling ones,
    // kept while he moves among them, so turning away from it never takes it out of the names (run 164 review, blocker 8).
    var chosen: ChartWeek?
    var kind: Kind = UserDefaults.standard.object(forKey: "kind").flatMap { _ in Kind(rawValue: UserDefaults.standard.integer(forKey: "kind")) } ?? .albums {
        didSet { if kind != oldValue { chose(); reload(); reloadBump() } }
    }
    // The collage's sizes, up to 7x7 (Richard, 12-04: "more collage sizes … a drop down").
    static let sizes = [3, 4, 5, 6, 7]
    var size = ChartsModel.sizes.contains(UserDefaults.standard.integer(forKey: "grid")) ? UserDefaults.standard.integer(forKey: "grid") : 4 {
        didSet { if size != oldValue { UserDefaults.standard.set(size, forKey: "grid"); chose() } }
    }
    // The pivot stands on "world", which has no stretch of his.
    @ObservationIgnored var atWorld = false
    var weeks: [ChartWeek] = []
    // Open flat, where every section stands side by side on one page.
    @ObservationIgnored var pane = false

    // Every chart worked out, by stretch and kind: a pivot's pages read theirs from here, the ones beside the one he's on
    // worked out ahead so a swipe lands on a chart already drawn.
    @ObservationIgnored private var charts: [String: ChartKept] = [:]
    @ObservationIgnored private var faces: [Period: StretchFace] = [:]
    @ObservationIgnored private(set) lazy var world = StretchFace(kind: kind, size: size, front: false)
    @ObservationIgnored private var bumps: [Kind: BumpKept] = [:]
    // The charts being counted now, and whether on the pages' own connection.
    @ObservationIgnored private var computing: [String: Bool] = [:]
    @ObservationIgnored private var generation = 0            // one more when the kept charts are of the past (the history grew)
    @ObservationIgnored private var stamp = 0       // the history's size when the cache was made
    @ObservationIgnored private var edition = 0     // and how many times artists had been renamed (HistorySync.edition)
    @ObservationIgnored private var day = LocalDay.today    // the day it was made on: tomorrow "7 days" are other days
    @ObservationIgnored private var topped = 0      // the history's size when the short stretches were last counted again
    @ObservationIgnored private var emptyRemote: Set<String> = []

    // Each page's second way of hearing that its chart has come (LFMHears.swift).
    @ObservationIgnored let told = Told()

    func key(_ p: Period, _ k: Kind) -> String { "\(p)|\(k.rawValue)" }
    func kept(_ p: Period, _ k: Kind) -> ChartKept { kept(key(p, k)) }
    private func kept(_ ck: String) -> ChartKept {
        if let c = charts[ck] { return c }
        let c = ChartKept(); charts[ck] = c; return c
    }
    func face(_ p: Period) -> StretchFace {
        if let f = faces[p] { return f }
        let f = StretchFace(kind: kind, size: size, front: p == period); faces[p] = f; return f
    }
    func bump(_ k: Kind) -> BumpKept {
        if let b = bumps[k] { return b }
        let b = BumpKept(); bumps[k] = b; return b
    }
    // The chart he is on.
    var entries: [Entry] { kept(period, kind).hit?.entries ?? [] }
    // Counted, and nothing was played.
    func known(empty p: Period, _ k: Kind) -> Bool { kept(p, k).hit.map { $0.entries.isEmpty } ?? false }
    // The chart, waited for while it is being counted (5 s; the share key's own patience).
    func counted(_ p: Period, _ k: Kind) async -> ChartHit? {
        for _ in 0..<100 where kept(p, k).hit == nil { try? await Task.sleep(nanoseconds: 50_000_000) }
        return kept(p, k).hit
    }
    private func fresh(_ ck: String) -> Bool { charts[ck].map { $0.hit != nil && $0.made == generation } ?? false }
    private var any: Bool { charts.values.contains { $0.hit != nil } }

    // MARK: What the pages show

    // A kind or a size chosen: the page he is on in the same frame, the rest behind it.
    private func chose() {
        if atWorld || pane { world.show(kind, size) }
        if !atWorld || pane { face(period).show(kind, size) }
        told.look()
        follow()
    }
    @ObservationIgnored private var following: Task<Void, Never>?
    // The pages beside it take the choice once he has rested on it, one at a time, never under a finger or a moving page; then the charts
    // he may ask for next are counted ahead: the stretches beside this one, and this one's other kinds.
    private func follow() {
        following?.cancel()
        following = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard let self else { return }
            for f in self.nearest() + [self.world] where f.kind != self.kind || f.size != self.size {
                while !Task.isCancelled, self.moving { try? await Task.sleep(nanoseconds: 150_000_000) }
                guard !Task.isCancelled else { return }
                f.show(self.kind, self.size)
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
            // What one press or one swipe can bring first, then what two can (a kind chosen and a swipe at once: that page came in as its
            // empty ranks, run 284), then the stretches further off. In that order on the history's one reader, each after the one before.
            let all = self.ring(), beside = all.prefix(3), others = Kind.allCases.filter { $0 != self.kind }
            let next = beside.map { ($0, self.kind) } + others.map { (self.period, $0) } + others.flatMap { k in beside.filter { $0 != self.period && self.figured($0) }.map { ($0, k) } }
                + all.dropFirst(3).map { ($0, self.kind) }
            while !Task.isCancelled, self.kept(self.period, self.kind).hit == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
            for (p, k) in next {
                guard !Task.isCancelled else { return }
                if self.fresh(self.key(p, k)) || self.computing[self.key(p, k)] != nil { continue }
                // (In a task of its own: a count once begun is finished, whatever he goes on to.)
                await Task { await self.compute(p, k) }.value
            }
        }
    }
    private var moving: Bool { Store.shared.scrolling || PagerSwipe.moving || !TurnState.shared.quiet || TouchClock.shared.fingers > 0 }
    // Every stretch, his first, then the ones beside it (the pivot goes round).
    private func ring() -> [Period] {
        let row = Period.rolling + (chosen.map { [.week($0)] } ?? []), n = row.count + 1
        let at = row.firstIndex(of: period) ?? 0
        return row.enumerated().map { i, p in (min(abs(i - at), n - abs(i - at)), p) }.sorted { $0.0 < $1.0 }.map { $0.1 }
    }
    // Those whose pages are made.
    private func nearest() -> [StretchFace] { ring().compactMap { faces[$0] } }
    // A finger took the pivot, or a name was tapped: the pages it can bring in (by what the finger has hold of, which under a second quick
    // swipe is not yet the stretch he is said to be on) show what was chosen, now, so none ever comes in with the kind before. One whose
    // chart isn't counted yet comes in as the empty ranks.
    func held(_ pages: [Int]) {
        let row = Period.rolling + (chosen.map { [.week($0)] } ?? [])
        for i in pages { if row.indices.contains(i) { face(row[i]).show(kind, size) } else { world.show(kind, size) } }
    }

    // MARK: Counting them

    // The kept charts are of the past once the history has grown by more than a song or two, the day has turned or artists have been
    // renamed. They stand until the new ones are in (they were let go at once, and coming back to Charts showed the empty ranks again).
    private func freshen() {
        let read = HistorySync.shared.read, names = HistorySync.shared.edition
        guard abs(read - stamp) > 3 || day != LocalDay.today || edition != names else { topUp(read); return }
        stamp = read; topped = read; day = LocalDay.today; edition = names; generation += 1
    }
    // A song or two since: the charts stay up, but the short stretches are counted again behind them, so "7 days" here is never
    // a play or two short of Start's week tile, which counts each play as it comes. (A few thousand plays: milliseconds.)
    private func topUp(_ read: Int) {
        guard read != topped, any else { return }
        topped = read
        Task {
            await TurnState.settled()
            for k in Kind.allCases {
                for p in [Period.days(1), .days(7), .days(30)] where charts[key(p, k)]?.hit != nil && figured(p) { await compute(p, k, again: true) }
            }
        }
    }
    // Back in the app on another day: a chart left open on last night's days (the Start tile beside it counting today's) is
    // worked out again. Nothing if he hasn't been in Charts, or it is the same day.
    func returned() { if day != LocalDay.today, any { appear() } }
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
        ensure(period, kind)
    }

    // (-week FROM -weekName NAME, with the launch log on: the build's stills of a week chosen, and of two dates said with a year.)
    private static var posed = !LaunchLog.on
    func appear() {
        if !Self.posed {
            Self.posed = true
            let from = UserDefaults.standard.integer(forKey: "week")
            if from > 0 { period = .week(ChartWeek(from: from, to: from + 7 * 86400, name: UserDefaults.standard.string(forKey: "weekName"))) }
        }
        // Kept for a while: worked out again only when the history has grown by a song or two, the day has turned, or
        // artists have been renamed.
        freshen()
        // Last.fm's own charts that came back empty (most often it didn't answer) are asked again on the next visit.
        for ck in emptyRemote { charts[ck]?.hit = nil }
        emptyRemote = []
        reload(); reloadBump(); follow()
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
    func again() { kept(period, kind).hit = nil; reload() }

    // The chart he is on, if it isn't here yet: the page shows it the moment it is (ChartKept).
    func reload() {
        let p = period, k = kind
        guard !fresh(key(p, k)) else { return }
        Task { await compute(p, k) }
    }

    // A stretch's chart worked out ahead, without changing the one on screen.
    func ensure(_ p: Period, _ k: Kind) {
        let ck = key(p, k)
        guard !fresh(ck), computing[ck] == nil else { return }
        // The stretch on screen first: the pages beside it wait for its chart (run 157 reviews: Charts' first open showed a
        // bare header 6.5 s upright while all seven stretches were worked out at once on the history's one reader).
        if p != period || k != kind, charts[key(period, kind)]?.hit == nil {
            Task { [weak self] in try? await Task.sleep(nanoseconds: 300_000_000); self?.ensure(p, k) }
            return
        }
        Task { await compute(p, k) }
    }

    // A chart in its place. One that comes to an empty page enters as the list does (ArrivesLate); one that takes another's place is a
    // cut, as the phone's was; the same one again is nothing at all.
    private func put(_ hit: ChartHit, _ ck: String, _ made: Int) {
        let c = kept(ck)
        c.made = made
        if let old = c.hit {
            if old.same(as: hit) { return }
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { c.hit = hit; told.came(ck) }
        } else {
            // (When it came: a chart that comes while its page is already on screen enters as WP7's list does, rather than cutting in
            // on one frame; run 172 review item 9: a bare header 0.8 s, then figures and rows at once.)
            if !hit.entries.isEmpty { c.came = Date() }
            c.hit = hit; told.came(ck)
        }
    }

    // (-chartSlow N: the films' chart that takes N seconds more. Nothing on his phone sets it.)
    private static let slow = LaunchLog.on ? UserDefaults.standard.double(forKey: "chartSlow") : 0
    private func compute(_ p: Period, _ k: Kind, again: Bool = false) async {
        let ck = key(p, k)
        if fresh(ck), !again { return }
        // The stretch on screen on the pages' own connection (run 164 review, blocker 9: Charts a bare header ~4 s on the
        // bundled mock): it never waits behind Start's insights, the twelve weeks and the stretches beside it on `reader`.
        let front = p == period && k == kind
        if let on = computing[ck], on || !front { return }
        computing[ck] = front
        defer { if front || computing[ck] == false { computing[ck] = nil } }
        // The charts were let go while this one was being counted (midnight, the history grown): it is of the days before,
        // and is counted again rather than kept as the new day's.
        let made = generation
        let sync = HistorySync.shared
        let w = window(p)
        let db = front ? HistoryDB.pages : HistoryDB.reader
        let hit: ChartHit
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
                if charts[ck]?.hit == nil, let kept = await KeptCharts.read(k) {
                    let h = await ChartHit.make(kept.entries, kept.summary)
                    if charts[ck]?.hit == nil { put(h, ck, -1) }
                    LaunchLog.mark("chart all \(k.noun): kept shown")
                    mark = await db.known { $0.chartStamp() } ?? nil
                    if let mark, kept.stamp == mark { charts[ck]?.made = made; LaunchLog.mark("chart all \(k.noun): kept is current"); return }
                } else { mark = await db.known { $0.chartStamp() } ?? nil }
            }
            var r: ([Entry], ChartSummary)?
            var tries = 0
            while r == nil {
                r = await db.known { $0.chartWhole(k, w, withPrev: withPrev, change: withPrev && !isAll) }
                if r != nil || made != generation { break }
                tries += 1
                #if canImport(UIKit)
                if tries == 1 { HitchLog.shared.note("chart \(ck) not known yet, asking again") }
                #endif
                try? await Task.sleep(nanoseconds: tries < 10 ? 300_000_000 : 2_000_000_000)
            }
            guard let r else { computing[ck] = nil; await compute(p, k, again: again); return }
            if let mark {
                LaunchLog.mark("chart all \(k.noun): counted" + (charts[ck]?.hit != nil ? " again" : ""))
                let keep = KeptChart(stamp: mark, entries: r.0, summary: r.1); Task.detached(priority: .utility) { KeptCharts.write(k, keep) }
            }
            hit = await ChartHit.make(r.0, r.1)
        } else {
            var week: ChartWeek?
            if case .week(let x) = p { week = x }
            // A stretch Last.fm has no period for (the past day): its weekly chart asked for those exact bounds.
            else if p.lastfm == nil, case .days = p { week = ChartWeek(from: w.from, to: w.to) }
            let list = await RemoteChart.top(k, period: p.lastfm, week: week)
            if list.isEmpty { emptyRemote.insert(ck) }
            hit = await ChartHit.make(list, nil)
        }
        if made != generation { emptyRemote.remove(ck); computing[ck] = nil; await compute(p, k, again: again); return }
        if Self.slow > 0 { try? await Task.sleep(nanoseconds: UInt64(Self.slow * 1e9)) }
        // A page beside his, drawn out of sight, takes its chart when nothing on the screen is moving.
        // (One of a kind that page isn't showing is drawn by nothing, and is simply kept.)
        while !(p == period && k == kind), faces[p]?.kind == k, moving { try? await Task.sleep(nanoseconds: 60_000_000) }
        put(hit, ck, made)
    }

    func reloadBump() {
        let k = kind, b = bump(k)
        guard b.made != generation, !b.asked else { return }
        guard HistorySync.shared.complete || HistorySync.shared.coveredFrom < Int(Clock.now.timeIntervalSince1970) - 90 * 86400 else { return }
        let made = generation
        b.asked = true
        Task {
            defer { b.asked = false }
            // After the stretch on screen (2 s at most): the twelve weeks are far down the three months' page.
            for _ in 0..<10 where charts[key(period, kind)]?.hit == nil { try? await Task.sleep(nanoseconds: 200_000_000) }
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
            b.made = made
            if b.of.top != top || b.of.ranks != ranks || b.of.weeks.first?.0 != first.0 { b.of = .init(top: top, ranks: ranks, weeks: weeks); told.came("weeks|\(k.rawValue)") }
        }
    }
}

// Charts. Folded and open upright, a pivot: the stretches (week, month, 3 months, 6 months, year, all time, and a past
// week once chosen) across the top in large light type, a swipe from one to the next, each page its own chart; the
// kind (artists, albums, tracks) and "Any week" under them. Open flat, the stretches are chips over the left pane and
// the list and the last twelve weeks fill the right.
// What is worked out when: a page reads its own stretch's face and chart (StretchPage) and the row of keys its own (ChartsKeys), so this
// body, which holds them all, is worked out only when he turns to another stretch, and then none of the pages is with it.
struct ChartsTab: View {
    let top: Int
    @Environment(\.paneLayout) private var pane
    @Environment(\.openRoute) private var open
    @Environment(\.offscreen) private var offscreen
    // The kinds and "any time" on two rows (folded, no room beside Back for both): the pivot gives the accessory both rows.
    @State private var kindStacked = false
    // On "world", the last of the pivot's pages and none of his stretches.
    @State private var world = false
    private var m: ChartsModel { ChartsModel.shared }
    @MainActor private static var posedWeeks = false
    private var pages: [Period] { Period.rolling + (m.chosen.map { [.week($0)] } ?? []) }
    // The pivot's page is the stretch he is on, read as the pager is made and never kept beside it: a stretch chosen on the any-time
    // page while Charts was under it makes the pager anew (its names changed) already on that stretch's page (set afterwards, it whirled
    // through the pages between and landed on "30 days" with the choice gone; run 164 any-days), and a page landed on is one change.
    private var pageNow: Binding<Int> {
        Binding(get: { world ? pages.count : pages.firstIndex(of: m.period) ?? 0 }, set: { i in
            let w = i >= pages.count
            if world != w { world = w; m.atWorld = w }
            if !w { m.period = pages[i] }
        })
    }
    var body: some View {
        let _ = Bodies.did("charts")
        Group {
            if pane {
                // Open flat, a Windows 8.1 hub (fable-audit-1209 fix 3): the stretch from Windows 8's drop-down, not a row of
                // words; its figures and collage, then the list, as sections side by side.
                W8Hub(title: "charts", sections: [
                    Panel(0, m.period.name.lowercased()) {
                        // The stretch, "any time" and "share" on one row, the kinds and "report" under it (run 198: "report" on the first row was
                        // cut to "r" and couldn't be pressed; run 288: "share" after "report" stood 14 pt past the column's edge; the
                        // stretch gives up what "share" takes), the collage's size and its own share on its own
                        // heading's row (#106: the size picker stood cut in half at the column's foot; now the fold falls across
                        // the covers, which read as running on).
                        VStack(alignment: .leading, spacing: S.inner) {
                            VStack(alignment: .leading, spacing: S.pair) {
                                HStack(alignment: .bottom, spacing: 8) {
                                    W8DropDown(header: "", items: pages, selection: Binding(get: { m.period }, set: { m.period = $0 }), label: { $0.name }, aim: "stretch", width: 144, steps: true)
                                    AnyTimeKey(height: 34)
                                    FlatShare()
                                }
                                .zIndex(2)
                                // (The kinds take what the key leaves and step down a size where that is short; Segments.)
                                FlatKeys()
                            }
                            .zIndex(2)
                            .padding(.horizontal, S.margin)
                            StretchPage(p: m.period, part: .figures, pane: true).equatable()
                        }
                    },
                    Panel(1, "top \(m.kind.noun)") { StretchPage(p: m.period, part: .list, pane: true).equatable() },
                    // Named once, by what it is ("world" stood over "the world's artists").
                    Panel(2, WorldChart.name(m.kind)) { WorldPage() },
                ], width: { $0 == 0 ? 440 : 520 })
            } else {
                Pager(.pivot, page: pageNow, top: top,
                      // The kinds and the way to any week on one row under the names (12-08, "the bottom like bar behavior is
                      // stupid": WP7's application bar along the foot is gone; share sits with the collage it shares).
                      accessory: AnyView(ChartsKeys(world: world, stacked: $kindStacked)),
                      // Run 165 review (#52): folded, "any time" went under the kinds but the accessory stayed one 44 pt row
                      // high, so the pivot's cut sliced the key across its middle: an empty half-box, his only folded door
                      // to the presets and a custom range. Two rows get two rows' height.
                      accessoryHeight: kindStacked ? 44 + S.pair * 2 + 48 : 48,
                      held: { m.held($0) },
                      panels: pages.enumerated().map { i, p in
                          Panel(i, p.name.lowercased(), same: p) { StretchPage(p: p, part: .whole, pane: false).equatable() }
                      } + [Panel(pages.count, "world", same: "world") { WorldPage() }])
                      .id("\(m.chosen?.from ?? 0)-\(m.chosen?.to ?? 0)")
            }
        }
        .onAppear { if !offscreen { m.atWorld = world; m.pane = pane }; m.appear() }
        .onChange(of: pane) { _, on in if !offscreen { m.pane = on } }
        // His pages warmed while Charts rests (#33: the films, and he, tap a row here first).
        .task(id: pane) { guard !offscreen else { return }; try? await Task.sleep(nanoseconds: 2_000_000_000); await DetailWarm.run(pane: pane) }
        // A stretch chosen from outside (the any-time page): off "world" to it.
        .onChange(of: m.period) { _, _ in if world { world = false; m.atWorld = false } }
        // A page of its own on the one stack (run 150 review B4: it was an iOS sheet with a "close" capsule): WP7's full-mode
        // ListPicker folded and upright, a W8 page open flat; Back is the system's.
        .task {
            // The build's poses for a custom from-to (#61, run 164 review: no still showed a chart or collage for one): dec 1
            // to dec 12 of this year, named as the any-time page names it, on its own pivot page.
            if !offscreen, Pose.name == "range" || Pose.name == "range-collage" {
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
            guard !offscreen, Pose.name == "weeks", !Self.posedWeeks else { return }
            Self.posedWeeks = true
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            for _ in 0..<20 where PushTurn.shared.busy { try? await Task.sleep(nanoseconds: 300_000_000) }
            open.weeks()
        }
    }
}

// The row under the names, each key reading only what it says.
// The kind and the way to any week, on one row: "Any week" in words when there's room for them beside the kinds, its
// calendar alone when not (run 25, folded: the row ran on under the clock).
// Beside the strip's Back it ends short of the box (run 164 review, #52: folded the key was cut to "any" with its box
// open on the right, under Back); with no room for the key whole beside the kinds, "any time" goes under them.
// With "share" the keys are three; where the three are wider than the row under the kinds, they keep their type and their sides close
// from 24 to 16.
private struct ChartsKeys: View {
    let world: Bool
    @Binding var stacked: Bool
    var body: some View {
        let _ = Bodies.did("keys")
        // (Both read here and handed down: a view inside a ViewThatFits can miss the word of a change; ChartShareKey.)
        let m = ChartsModel.shared, kind = m.kind, some = !m.known(empty: m.period, kind)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: S.gap) { KindPicker(kind: kind); keys(24, some) }
            VStack(alignment: .leading, spacing: S.pair * 2) { KindPicker(kind: kind); ViewThatFits(in: .horizontal) { keys(24, some); keys(16, some) } }
        }
        // Which form it took, by its height (two rows stand ~92 pt, one 44): the pivot sizes its accessory from it.
        .onGeometryChange(for: Bool.self) { $0.size.height > 64 } action: { if stacked != $0 { stacked = $0 } }
        .clearOfBox()
        .padding(.horizontal, S.margin)
    }
    private func keys(_ side: CGFloat, _ some: Bool) -> some View {
        HStack(spacing: S.gap) { AnyTimeKey(side: side); ReportKey(world: world, side: side); ChartShareKey(world: world, some: some, side: side) }
    }
}
// Open flat, under the stretch's drop-down.
private struct FlatKeys: View {
    var body: some View {
        let m = ChartsModel.shared, kind = m.kind
        HStack(spacing: 0) {
            KindPicker(kind: kind)
            ReportKey(height: 34).layoutPriority(1)
        }
    }
}
private struct FlatShare: View {
    var body: some View {
        let m = ChartsModel.shared
        ChartShareKey(some: !m.known(empty: m.period, m.kind), height: 34)
    }
}
private struct KindPicker: View {
    let kind: Kind
    var body: some View {
        Segments(items: Kind.allCases, selection: Binding(get: { kind }, set: { ChartsModel.shared.kind = $0 }), fill: true) { $0.name }
    }
}
// Words only, lowercase, regular (fidelity-audit-1214 F10/F18: the narrow form was an SF calendar glyph).
// Beside "report" it is that word's size, as "chart" and "report" are on its own page; it was 44 high at 15.
private struct AnyTimeKey: View {
    var height: CGFloat = 48
    var side: CGFloat = 24
    @Environment(\.openRoute) private var open
    var body: some View {
        Button { open.weeks() } label: { RowWord("any time", height, side) }
            .buttonStyle(Press())
            .modifier(FilmAim(name: "any-time"))
            .accessibilityLabel("Any time")
    }
}
// The stretch he is on, whichever it is (a preset, a week, any days), as a report: its place is beside the way to choose one
// (his ruling of 12-16: charts, collages and reports take any stretch). On "world" there is no stretch of his to report.
private struct ReportKey: View {
    var world = false
    var height: CGFloat = 48
    var side: CGFloat = 24
    @Environment(\.openRoute) private var open
    var body: some View {
        Button { AnyDays.report(on: ChartsModel.shared.period, open) } label: { RowWord("report", height, side) }
            .buttonStyle(Press())
            .modifier(FilmAim(name: "chart-report"))
            .opacity(world ? 0 : 1).allowsHitTesting(!world).accessibilityHidden(world)
            .accessibilityLabel("Report on this stretch")
    }
}
// A word button (20 pt, 48 high, 24 at each side); open flat, beside a drop-down, as tall as it (34 at 15).
struct RowWord: View {
    let word: String
    let height: CGFloat
    var side: CGFloat
    init(_ word: String, _ height: CGFloat, _ side: CGFloat = 24) { self.word = word; self.height = height; self.side = height < 44 ? 12 : side }
    static func font(_ height: CGFloat) -> Font { height < 44 ? .zune(.subheadline) : .zune(size: WP.pt(20)) }
    var body: some View {
        Text(word).padding(.horizontal, side)
            .font(Self.font(height)).foregroundStyle(.white).lineLimit(1).fixedSize()
            .frame(height: height)
            .wpButton()
            // (Still 44 pt to the finger where it is drawn 34 high.)
            .padding(.vertical, max(0, (44 - height) / 2)).contentShape(Rectangle()).padding(.vertical, min(0, (height - 44) / 2))
    }
}

// The world's chart, of the kind its page shows.
private struct WorldPage: View {
    var body: some View { WorldChart(kind: ChartsModel.shared.world.kind) }
}

// Told when its stretch comes to the front or goes, in a view of its own: the page isn't worked out for it.
private struct FrontWatch: View {
    let face: StretchFace
    let went: () -> Void
    var body: some View {
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .onChange(of: face.front) { _, on in if !on { went() } }
    }
}
// The films find the row of the stretch in front by its name; nothing on his phone.
private struct FrontAim: ViewModifier {
    let face: StretchFace
    let name: String
    func body(content: Content) -> some View {
        if LaunchLog.on, !name.isEmpty { content.modifier(FilmAim(name: face.front ? name : "")) } else { content }
    }
}

// One stretch: its figures, its list and its collage, whole on a page of the pivot, or in two sections open flat. It reads its own face
// and its own chart, and its maker gives it nothing that changes, so it is worked out when one of those two does and never else.
struct StretchPage: View, Equatable {
    enum Part { case whole, figures, list }
    let p: Period
    let part: Part
    // Open flat: said by Charts. (Read here it is always no: a Windows 8 hub's sections are told they aren't panes. Run 288: the
    // stretch's other figures gone and the phone's picker under "collage".)
    let pane: Bool
    nonisolated static func == (a: StretchPage, b: StretchPage) -> Bool { a.p == b.p && a.part == b.part && a.pane == b.pane }
    @State private var all = false
    @State private var drew = Drew()
    @State private var again = 0
    @State private var anew = 0
    private static let netOnly = LaunchLog.on && UserDefaults.standard.bool(forKey: "netOnly")
    private var m: ChartsModel { ChartsModel.shared }
    var body: some View {
        let _ = Bodies.did("stretch")
        let _ = again
        let face = m.face(p), kind = face.kind, chart = m.kept(p, kind), hit = chart.hit
        let _ = { drew.key = m.key(p, kind); drew.serial = chart.serial }()
        // Until when a chart's parts made now still enter: they were made because it just came, on the page he is looking at.
        let until = face.isFront ? chart.came.addingTimeInterval(0.5) : .distantPast
        Group {
            switch part {
            case .whole:
                // Lazy: built a first screen at a time (every stretch's page is built at rest).
                LazyVStack(alignment: .leading, spacing: S.section) {
                    // His top list straight after the figures, the collage after it: the list is what he
                    // comes for, and it sat more than a screen down under the picture (review, run 27).
                    lead(hit, kind, until)
                    list(hit, kind, face, until, titled: true)
                    if let sum = hit?.summary { smallFigures(sum).padding(.horizontal, S.margin) }
                    collage(hit, face).id("collage")
                    // The last twelve weeks are three months: they belong on that page.
                    if p == .days(90) { BumpSection(kind: kind, again: again) }
                }
            case .figures:
                VStack(alignment: .leading, spacing: S.inner) {
                    lead(hit, kind, until)
                    collage(hit, face).id("collage")
                }
            case .list:
                // The section's own header names it (run 133: "top albums" twice). Until the list is in, dots, and
                // the 12 weeks' chart only under the list: it stood alone at the top, then the list arrived over it and
                // pushed it down ~3 s in (run 140 whole-app review blocker 3).
                // Open flat too, the ghost ranks while it's worked out, then the rows in their places (run 174 review,
                // #90: a bare header 0.9 s, then the rows).
                VStack(alignment: .leading, spacing: S.section) {
                    list(hit, kind, face, until, titled: false)
                    if hit?.entries.isEmpty == false { BumpSection(kind: kind, again: again) }
                }
                .onChange(of: hit?.entries.isEmpty ?? true, initial: true) { _, e in if !e { FilmReady.mark("charts-list") } }
            }
        }
        .id(anew)
        .task(id: "\(m.key(p, kind))") { m.ensure(p, kind) }
        .modifier(Hears(told: m.told, drew: drew, now: { [m, p] in
            let k = m.face(p).kind, c = m.kept(p, k)
            return (m.key(p, k), c.serial, c.hit != nil)
        }, again: $again, anew: $anew, netOnly: Self.netOnly, log: { [m, p] s, fault in
            LaunchLog.mark("page \(p.name)\(m.face(p).isFront ? " in front" : ""): \(s)")
            // (In his phone's own records too: whether the second way was ever needed.)
            if fault { Fresh.note("unheard", 0, ["what": s]) }
        }))
        .onReceive(m.told.word) { w in
            guard !w.late, part == .list || part == .whole && p == .days(90), w.key == "weeks|\(m.face(p).kind.rawValue)" else { return }
            again += 1
        }
        // The long list closes when he goes to another stretch or kind.
        .background { FrontWatch(face: face) { if all { all = false } } }
        .onChange(of: m.key(p, kind)) { _, _ in if all { all = false } }
    }

    // A stretch's figures, or why there are none.
    @ViewBuilder private func lead(_ hit: ChartHit?, _ kind: Kind, _ until: Date) -> some View {
        // A spinner only while it's being worked out: a stretch with nothing in it (a quiet past week) or a chart
        // Last.fm didn't send says so, instead of spinning for ever.
        // While it's worked out, nothing here: the list's ghost ranks say so (run 174 review, #90: dots stood over the figures'
        // empty place, then went as the figures came in, and "top artists" jumped ~23 pt on the frame the rows came).
        if let hit, hit.entries.isEmpty {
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
        Group {
            if let hit { if let s = hit.summary, s.plays != 0 || !hit.entries.isEmpty { figuresRow(s) } }
            else if m.figured(p) {
                // Its room kept while the chart is worked out (run 174 review, #90: the figures row had no place, so the heading
                // and the ghost ranks under it jumped down when it came): the same row, unseen, at its own height.
                figuresRow(ChartSummary(plays: 8888, secs: 360000, artists: 888, albums: 888, tracks: 888, change: 0.88))
                    .hidden().accessibilityHidden(true)
            }
        }
        .modifier(ArrivesLate(until: until, index: 0))
    }
    @ViewBuilder private func figuresRow(_ s: ChartSummary) -> some View {
            VStack(alignment: .leading, spacing: S.inner) {
                // The plays and the change at one size, the report's own for the same two figures (12-24: "740 plays" stood large
                // and thin beside a small "↑ 30%"). One line and one height whatever they say, so what follows sits at the same
                // height on every stretch (runs 32 and 33).
                HStack(alignment: .top, spacing: S.figures * 1.5) {
                    Figure(value: number(s.plays), label: "plays", size: figureSize).fixedSize()
                    if let c = s.change {
                        // A change that rounds to nothing is "level" over "with the week before", as the report and the tiles
                        // say it (it read "↑ 0%").
                        let level = Int((abs(c) * 100).rounded()) == 0
                        Figure(value: level ? "level" : "\(c >= 0 ? "↑" : "↓") \(Int((abs(c) * 100).rounded()))%", label: (level ? "with " : "vs ") + p.before, size: figureSize)
                    }
                    Spacer(minLength: 0)
                }
                // The four other figures in one row in every posture: two rows of them folded filled the first screen
                // before the list he comes for (run 32). Folded and upright they now follow the list (run 172 review item 6: with
                // "any time" on its own row the first row of the chart began 72 % down the screen, 2.5 rows showing).
                if pane { smallFigures(s) }
            }
            .padding(.horizontal, S.margin)
    }
    private var figureSize: CGFloat { pane ? 24 : WP.pt(40) }
    @ViewBuilder private func smallFigures(_ s: ChartSummary) -> some View {
                // Folded a year's "2,187 h" ran into "533" (run 37): a size smaller there, and more air between them.
                // Open flat and folded a day's "4 h 51 min" was cut to "4 h 51 m…" and drawn smaller than the three beside it
                // (run 198): there it is "4 h 51", and the first column is as wide as it needs (LeadColumns). Upright as folded.
                LeadColumns(gap: 16) {
                    ForEach(Array([
                        s.secs.map { (Spell.short($0) ?? duration($0), "listening") },
                        (number(s.artists), "artists"),
                        (number(s.albums), "albums"),
                        (number(s.tracks), "songs"),
                    ].compactMap { $0 }.enumerated()), id: \.offset) { _, f in
                        Figure(value: f.0, label: f.1, size: figureSize)
                    }
                }
    }

    // The covers edge to edge, a hairline apart, in the grid chosen; shared as one picture.
    @ViewBuilder private func collage(_ hit: ChartHit?, _ face: StretchFace) -> some View {
        if let hit, !hit.entries.isEmpty {
            // Only the sizes this stretch can fill (run 120 gate: a 7 × 7 of a week with 40 artists had a five-cell last row).
            // Counted as the collage counts them (one cover each, no repeats): run 123's week had more entries than covers.
            let sizes = CollagePick.sizes(hit), n = CollagePick.size(hit, face.size)
            let cells = Array(hit.cells.prefix(n * n))
            VStack(alignment: .leading, spacing: S.head) {
                // Air above its name, so scrolled up under the kinds it never reads as a fourth kind wrapped onto its own
                // line (run 172 review: "collage" alone under "artists albums songs", lfm-charts-5x5-portrait).
                // (Its share at the right of its name, over the size it shares; the key's own height, so the name stands where it stood.)
                if !pane { SectionHead(text: "collage").overlay(alignment: .trailing) { CollageShareKey(p: p).fixedSize() }.padding(.top, S.head) }
                // The size as a picker (Richard, 12-04): WP7's ListPicker folded and upright, Windows 8's drop-down open flat.
                let pick = Binding(get: { n }, set: { m.size = $0 })
                HStack(alignment: pane ? .center : .bottom, spacing: S.gap) {
                    if pane {
                        SectionHead(text: "collage").fixedSize()
                        W8DropDown(header: "", items: sizes, selection: pick, label: { "\($0) × \($0)" }, demo: face.isFront, width: 96)
                        Spacer(minLength: 0)
                        CollageShareKey(p: p)
                    } else {
                        WPListPicker(header: "size", items: sizes, selection: pick, label: { "\($0) × \($0)" }, demo: face.isFront)
                    }
                }
                .zIndex(1)
                // A new size cross-fades in place, the old grid under the new one (run 175 review, collage U: the old grid
                // stood 0.5 s under "3 × 3", then the cells slid and grew into the new grid after the page had jumped).
                // Both grids are the section's width square, so nothing below moves.
                ZStack(alignment: .top) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 1), count: n), spacing: 1) {
                        // (A cell is a place in the grid, its cover changed in it: made anew for each record, a kind chosen made sixteen
                        // buttons again.)
                        ForEach(Array(cells.enumerated()), id: \.offset) { _, e in
                            Opens(route: e.route, zoom: "collage|\(e.id)") {
                                ArtView(e.art, px: n >= 6 ? 200 : n >= 5 ? 300 : 500, corner: 0).id(e.id).zoomSource("collage|\(e.id)")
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
    @ViewBuilder private func list(_ hit: ChartHit?, _ kind: Kind, _ face: StretchFace, _ until: Date, titled: Bool) -> some View {
        // The ghost and the rows in one place (run 174 review, #90: the ghost ranks went, one bare frame, then the rows rose
        // in from 28 pt below): the rows fade in where the ghost's ranks stand while the ghost fades out over them, so the
        // heading and every rank stay put and no frame is ever bare.
        ZStack(alignment: .topLeading) {
            if hit == nil {
                // Never a bare header while the chart is worked out (run 173 review, #90): the list's own shape, its ranks
                // and cover places, rising in as WP7's list does; the rows take their places when they come.
                ChartGhost(title: titled ? "top \(kind.noun)" : nil)
                    .onAppear { [drew] in drew.ghost = true }.onDisappear { [drew] in drew.ghost = false }
                    .transition(.opacity.animation(.linear(duration: W8.fadeIn)))
            }
            if let entries = hit?.entries, !entries.isEmpty {
                let shown = all ? entries : Array(entries.prefix(10))
                VStack(alignment: .leading, spacing: S.head) {
                    if titled { SectionHead(text: "top \(kind.noun)") }
                    LazyVStack(spacing: 0) {
                        // A row is a place in the list, what it says changed in it (its cover is another picture, never the one before under a
                        // new name: EntryRow). Keyed by what they name, every row was made anew at each kind chosen.
                        ForEach(Array(shown.enumerated()), id: \.offset) { i, e in
                            EntryRow(e: e, context: "chart", peak: entries.first?.plays)
                                .modifier(ArrivesLate(until: until, index: 1 + i, rise: 0))
                                // The films tap the first row of the chart in front by name (run 172: a fraction missed it); the second for a second
                                // visit in one launch (run 179 review #33c: first-time cost as its own number).
                                .modifier(FrontAim(face: face, name: i < 2 ? "row\(i + 1)" : ""))
                        }
                    }
                    if entries.count > 10 {
                        Button { all.toggle() } label: {
                            Text(all ? "Show the top 10" : "Show all \(entries.count)").textCase(.lowercase).font(.zune(size: WP.pt(18))).foregroundStyle(.white)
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
}
// The sizes a chart's collage can be shown and shared in, and the one it is in.
enum CollagePick {
    static func sizes(_ h: ChartHit) -> [Int] { ChartsModel.sizes.filter { $0 * $0 <= max(9, h.cells.count) } }
    static func size(_ h: ChartHit, _ want: Int) -> Int { let s = sizes(h); return s.contains(want) ? want : s.last ?? 3 }
}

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

// The ten most played across the last twelve weeks, their rank each week as lines in their covers' colours (rank 1 at
// the top), falling off the foot when out of the top 20. Tap a name to follow its line.
struct BumpSection: View {
    let kind: Kind
    // One more when its page was told the weeks had come: a section with nothing in it yet can't listen for itself.
    let again: Int
    @State private var follow: String?
    @State private var picked = 0
    private var of: BumpKept.Weeks { ChartsModel.shared.bump(kind).of }
    var body: some View {
        if !of.top.isEmpty, of.ranks.count >= 2 {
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
        let weeks = of.ranks.count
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
                for e in of.top.sorted(by: { a, _ in a.id != lead }) {
                    let on = e.id == lead
                    let c = colour(e).opacity(on ? 1 : 0.28)
                    var runs: [[CGPoint]] = [], run: [CGPoint] = []
                    for i in 0..<weeks {
                        if let r = of.ranks[i][e.rankKey], r <= depth { run.append(CGPoint(x: x(i), y: y(r))) }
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
                if let f = of.weeks.first { Text(dateShort(f.0)) }
                Spacer()
                Text("This week")
            }
            .font(.zune(.caption2, .medium)).foregroundStyle(S.soft)
            .padding(.leading, 22)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ranks over the last twelve weeks: " + of.top.map { e in "\(e.title), now \(of.ranks.last?[e.rankKey].map { "number \($0)" } ?? "out of the top 20")" }.joined(separator: "; "))
    }
    // Followed: the one tapped, else the most played across the twelve weeks (the longest line to follow).
    private var followed: String? { follow ?? of.top.first?.id }
    private var byNow: [Entry] { of.top }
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
                        Text(of.ranks.last?[e.rankKey].map { "#\($0)" } ?? "off").font(.zune(.subheadline)).monospacedDigit().foregroundStyle(.white.opacity(0.85))
                            .accessibilityLabel(of.ranks.last?[e.rankKey].map { "number \($0) this week" } ?? "off the chart this week")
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
                            HubTitle(text: "any time", size: WP.pt(72)).padding(.bottom, S.head)
                            WarmPart(0) { AnyDays().padding(.horizontal, S.margin).padding(.bottom, S.section) }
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
                Text(Net.shared.online ? "Last.fm isn’t answering, so its weeks aren’t here. Every other stretch still works." : "You’re offline, so Last.fm’s weeks aren’t here. Every other stretch still works.")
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
    static func name(_ k: Kind) -> String { k == .tracks ? "the world’s songs" : "the world’s artists" }
    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            SectionHead(text: Self.name(kind), restatesHub: true).padding(.bottom, w8 ? 0 : S.head)
            if list.isEmpty { if loaded { Text("Last.fm’s chart isn’t answering.").font(.zune(size: WP.pt(19))).foregroundStyle(Z.subtle) } else { WPDots() } }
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

// A chart's shape before it is in (run 173 review, #90): its first seven ranks, each with its cover's place (the plain ground a
// cover on its way has, ArtView.Stand) and the height of a row, entering as WP7's list does, so the page is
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
                        // All that a row has (EntryRow: the move under the rank, the bar under the time), or the ghost's rows stand
                        // closer than the chart's and every rank is seen twice as one fades into the other (run 267,
                        // tap-artist-portrait 14.70 to 14.80).
                        VStack(spacing: S.pair) {
                            Text("\(i)").font(.zune(size: 28, .thin)).monospacedDigit().foregroundStyle(Z.subtle).lineLimit(1)
                            NewMark().hidden()
                        }
                        .frame(width: 40)
                        Rectangle().fill(S.chrome).frame(width: ListItem.art(w8), height: ListItem.art(w8))
                        VStack(alignment: .leading, spacing: 0) {
                            Text("M").font(ListItem.title(w8)); Text("M").font(ListItem.line(w8))
                            Color.clear.frame(width: 4, height: 4).padding(.top, S.pair)
                        }
                        .hidden()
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
