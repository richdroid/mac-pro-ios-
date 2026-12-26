import SwiftUI
import Charts

// His face and how long he's been at it, under his name: when he began and how much a day since. His name is the
// title above, so it isn't said again here (Richard's phone, 2026-11-14: the name twice, once in capitals).
struct ProfileHead: View {
    private var store: Store { Store.shared }
    var body: some View {
        let p = store.profile
        HStack(spacing: S.inner) {
            ZStack {
                if let p, let img = p.image, !img.isEmpty {
                    Rectangle().fill(.white.opacity(0.08))
                    ArtView(ArtRef(artist: p.name, album: "avatar", url: img), px: 240, corner: 0)
                } else {
                    // No picture on his account: WP's default contact tile, the accent with a person in white, never an
                    // empty box (run 157 early review, lfm-name).
                    Rectangle().fill(S.accent)
                    Image(systemName: "person.fill").font(.system(size: 34, weight: .regular)).foregroundStyle(.white)
                }
            }
            .frame(width: 72, height: 72).clipShape(Rectangle())
            .overlay { Rectangle().strokeBorder(.white.opacity(0.18), lineWidth: 1) }
            VStack(alignment: .leading, spacing: S.pair) {
                if let p {
                    // WP's contact card: details in Semilight, one line, no Semibold (fidelity-audit-1214 F19).
                    Text("scrobbling since \(p.registered.formatted(.dateTime.month(.wide).year()))").font(.zune(.title3, .light)).foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    if let pace = Self.pace(p) { Text(pace).font(.zune(size: WP.pt(18))).monospacedDigit().foregroundStyle(S.soft).lineLimit(1).minimumScaleFactor(0.8) }
                } else {
                    Text(" ").font(.zune(.title3, .light))
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
    // "8 years · 75 plays a day": how long, and how much a day on average since he joined.
    static func pace(_ p: Profile) -> String? {
        let days = Clock.now.timeIntervalSince(p.registered) / 86400
        guard days >= 1, p.playcount > 0 else { return nil }
        let years = Int(days / 365.25)
        let span = years >= 1 ? "\(years) \(years == 1 ? "year" : "years")" : "\(Int(days)) \(Int(days) == 1 ? "day" : "days")"
        return "\(span) · \(number(Int((Double(p.playcount) / days).rounded()))) plays a day"
    }
    // His name as the hub says it: his real name when he's given one that isn't just his user name again, else the user
    // name as he writes it, lowercase.
    @MainActor static var name: String {
        guard let p = Store.shared.profile else { return LastFM.shared.user.lowercased() }
        let real = p.realname.trimmingCharacters(in: .whitespaces)
        return !real.isEmpty && real.lowercased() != p.name.lowercased() ? real : p.name.lowercased()
    }
}

struct Totals: View {
    private var store: Store { Store.shared }
    // Once all of his history is on the phone, its own counts: the same ones the library and every page say, never
    // Last.fm's a little apart from them (review 2026-11-14, item 23).
    // Kept across the views that show it, so a page built afresh opens on the same figures and never re-counts from
    // Last.fm's (gate on build 71: tracks 5,108 then 5,056 after a wrap).
    // Kept across launches too (run 185, O6 and finding 4: the three figures were missing from the profile's first frame and
    // came 2.5 s later, one after another folded): the first visit of a launch opens on the counts as last worked out, and
    // a count that has changed since changes in its place. Let go with the history itself (signed out, read afresh).
    @MainActor private static var kept: (artists: Int, albums: Int, tracks: Int)? = {
        guard !UserDefaults.standard.bool(forKey: "fresh"), HistorySync.shared.complete,
              let a = UserDefaults.standard.array(forKey: keptKey) as? [Int], a.count == 3, a[0] > 0 else { return nil }
        return (a[0], a[1], a[2])
    }() {
        didSet {
            if let k = kept { UserDefaults.standard.set([k.artists, k.albums, k.tracks], forKey: keptKey) }
            else { UserDefaults.standard.removeObject(forKey: keptKey) }
        }
    }
    @MainActor private static var keptKey: String { LastFM.shared.mock ? "totals.kept.mock" : "totals.kept" }
    @State private var own: (artists: Int, albums: Int, tracks: Int)? = Totals.kept
    @State private var waited = false
    // Worked out before the profile is first opened (home at rest), so it opens on these figures.
    static func warm() async {
        guard kept == nil, HistorySync.shared.complete else { return }
        let c = await HistoryDB.reader.distinct(from: 0, to: Int(Int32.max))
        if c.artists > 0 { kept = c }
    }
    var body: some View {
        let p = store.profile
        VStack(alignment: .leading, spacing: S.inner) {
            VStack(alignment: .leading, spacing: S.pair) {
                Group {
                    if let p { Counting(p.playcount, key: "scrobbles") } else { Text(" ") }
                }
                .font(.zune(size: WP.pt(64), .thin)).monospacedDigit().foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.6)
                Text("scrobbles").font(.zune(size: WP.pt(20))).foregroundStyle(Z.subtle)
            }
            .accessibilityElement(children: .combine)
            if let p {
                // Held (their places kept, entering when known) until his own counts are worked out, never Last.fm's shown
                // first and then cut to his (run 173 review: songs 4,983 → 5,030 in front of him, launch-warm 11.0-11.5);
                // Last.fm's only if his history is still coming in 3 s after the page opened.
                let lastfm = !HistorySync.shared.complete && waited
                FigureGrid(items: [
                    (own.map { number($0.artists) } ?? (lastfm ? number(p.artists) : "–"), "artists"),
                    (own.map { number($0.albums) } ?? (lastfm ? number(p.albums) : "–"), "albums"),
                    (own.map { number($0.tracks) } ?? (lastfm ? number(p.tracks) : "–"), "songs"),
                ])
            }
        }
        .task { if own == nil { try? await Task.sleep(nanoseconds: 3_000_000_000); waited = true } }
        .task(id: HistorySync.shared.complete) {
            guard HistorySync.shared.complete else { own = nil; Totals.kept = nil; return }
            let c = await HistoryDB.reader.distinct(from: 0, to: Int(Int32.max))
            // What he is looking at stays for the visit; the next one opens on the new count (run 198: 5,259 songs turned into 5,277
            // just after the page landed).
            if c.artists > 0 { Totals.kept = c; if own == nil { own = c } }
        }
    }
}

// Days in a row with music, and the last four weeks as a row of dots, each as big as that day was.
struct StreakCard: View {
    private var store: Store { Store.shared }
    var body: some View {
        let i = store.insights
        let today = LocalDay.today
        let days = (0..<28).map { i.days[today - 27 + $0] ?? 0 }
        let peak = max(days.max() ?? 1, 1)
        VStack(alignment: .leading, spacing: S.inner) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                // No flame: WP said it in words (fidelity-audit-1214 F18); the figure in the accent instead.
                Group { if let n = i.streak { Counting(n, key: "streak") { "\($0)" } } else { Text("–") } }
                    .font(.zune(size: WP.pt(44), .light)).monospacedDigit().foregroundStyle(S.accent)
                // One line, shrinking a little where the card is narrow, never "days in / a row".
                Text(i.streak == 1 ? "day in a row" : "days in a row").font(.zune(size: WP.pt(20))).foregroundStyle(Z.subtle)
                    .lineLimit(1).minimumScaleFactor(0.7).layoutPriority(-1)
                Spacer(minLength: 0)
                if let best = i.best { Figure(value: "\(best)", label: "best", size: WP.pt(22)).fixedSize() }
            }
            GeometryReader { g in
                // Dots no bigger than 10 pt, spread across the card.
                let d = min(10, (g.size.width - 27 * 4) / 28)
                HStack(spacing: 0) {
                    ForEach(0..<28, id: \.self) { k in
                        let v = days[k]
                        Rectangle()
                            .fill(v == 0 ? Color.white.opacity(0.1) : S.accent.opacity(0.35 + 0.65 * Double(v) / Double(peak)))
                            .frame(width: max(4, d * (v == 0 ? 0.35 : 0.45 + 0.55 * CGFloat(v) / CGFloat(peak))))
                            .frame(width: d, height: d)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: 12)
        }
        .card()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(i.streak.map { "\($0) days in a row" } ?? "Streak not known yet")
    }
}

// This week against his usual: plays so far, and how that compares with the weeks before at the same moment of the week.
struct PaceCard: View {
    private var store: Store { Store.shared }
    // A day held on the chart (rest a finger, then slide): its plays so far against the usual, a tick per day.
    @State private var held: Int?
    var body: some View {
        if let p = store.insights.pace {
            let hero = ArtStore.shared.palette(Store.shared.shown?.art ?? ArtRef(artist: "", album: "", url: nil))?.vivid.color ?? S.accent
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: WeekSoFar.name(now: Clock.now))
                VStack(alignment: .leading, spacing: S.head) {
                HStack(alignment: .top, spacing: S.figures) {
                    VStack(alignment: .leading, spacing: S.pair) {
                        Counting(held.flatMap { p.thisWeek.indices.contains($0) ? p.thisWeek[$0] : p.thisWeek.last } ?? p.now, key: "week")
                            .font(.zune(size: WP.pt(40), .light)).monospacedDigit().foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                            .frame(height: 48, alignment: .bottom)
                        Text(held.map { "by \(Self.dayName($0))" } ?? "plays so far").font(.zune(size: WP.pt(18))).foregroundStyle(S.soft).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .accessibilityElement(children: .combine)
                    // Nothing against a usual that isn't known ("↑ 0% more than usual by now" stood there a second while his weeks
                    // were read, then 13%: run 198), and level said in words.
                    let against = Against(now: p.now, usual: p.usual)
                    if against.known { VStack(alignment: .leading, spacing: S.pair) {
                        HStack(spacing: 4) {
                            if let arrow = against.arrow { Text(arrow).font(.zune(.title3)) }
                            Text(against.figure).font(.zune(size: WP.pt(40), .light)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .foregroundStyle(.white)
                        Text(against.words + " by now").font(.zune(size: WP.pt(18))).foregroundStyle(S.soft).lineLimit(1).minimumScaleFactor(0.8)
                            .opacity(held == nil ? 1 : 0)
                            .overlay(alignment: .leading) {
                                if let d = held { Text("usual \(number(p.usualBand[d].mid))").font(.zune(size: WP.pt(18))).monospacedDigit().foregroundStyle(S.soft).fixedSize() }
                            }
                    }
                    .accessibilityElement(children: .combine) }
                    Spacer(minLength: 0)
                }
                Chart {
                    if p.usual > 0 { ForEach(0..<7, id: \.self) { d in
                        AreaMark(x: .value("Day", d), yStart: .value("Usual low", p.usualBand[d].lo), yEnd: .value("Usual high", p.usualBand[d].hi))
                            .foregroundStyle(.white.opacity(0.12)).interpolationMethod(.monotone)
                        LineMark(x: .value("Day", d), y: .value("Usual", p.usualBand[d].mid), series: .value("Series", "usual"))
                            .foregroundStyle(.white.opacity(0.45)).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 4])).interpolationMethod(.monotone)
                    } }
                    ForEach(Array(p.thisWeek.enumerated()), id: \.offset) { d, v in
                        LineMark(x: .value("Day", d), y: .value("This week", v), series: .value("Series", "now"))
                            .foregroundStyle(hero).lineStyle(StrokeStyle(lineWidth: 3.5, lineCap: .round)).interpolationMethod(.monotone)
                    }
                    if let last = p.thisWeek.last {
                        PointMark(x: .value("Day", p.thisWeek.count - 1), y: .value("This week", last))
                            .foregroundStyle(hero).symbolSize(110)
                    }
                    if let d = held {
                        RuleMark(x: .value("Day", d)).foregroundStyle(.white.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1))
                        PointMark(x: .value("Day", d), y: .value("Usual", p.usualBand[d].mid)).foregroundStyle(.white.opacity(0.8)).symbolSize(40)
                        if d < p.thisWeek.count {
                            PointMark(x: .value("Day", d), y: .value("This week", p.thisWeek[d])).foregroundStyle(hero).symbolSize(70)
                        }
                    }
                }
                .chartOverlay { proxy in
                    GeometryReader { g in
                        Color.clear.holdToScrub { pt in
                            guard let pt, let plot = proxy.plotFrame else { held = nil; return }
                            let x = pt.x - g[plot].origin.x
                            if let v: Double = proxy.value(atX: x) { held = max(0, min(p.thisWeek.count - 1, 6, Int(v.rounded()))) }
                        }
                    }
                }
                .sensoryFeedback(.tick, trigger: held) { a, b in a != nil && b != nil }
                .chartXScale(domain: -0.25...6.25)
                .chartXAxis {
                    AxisMarks(values: Array(0..<7)) { v in
                        AxisValueLabel { Text(Self.weekday(v.as(Int.self) ?? 0)).font(.zune(.caption2, .medium)).foregroundStyle(S.soft) }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                        AxisGridLine().foregroundStyle(.white.opacity(0.08))
                        AxisValueLabel().foregroundStyle(S.soft).font(.zune(.caption2))
                    }
                }
                .frame(height: 150)
                .accessibilityLabel("This week's plays by day against your usual week")
                HStack(spacing: 16) {
                    legend(Rectangle().fill(hero).frame(width: 16, height: 4), "so far")
                    if p.usual > 0 { legend(Rectangle().fill(.white.opacity(0.2)).frame(width: 16, height: 10), "usual, \(p.weeks) weeks") }
                }
                .font(.zune(.caption)).foregroundStyle(S.soft)
                }
                .card()
            }
        }
    }
    private func legend<V: View>(_ mark: V, _ text: String) -> some View { HStack(spacing: 6) { mark; Text(text) } }
    static func dayName(_ i: Int) -> String {
        let cal = Calendar.current
        return cal.standaloneWeekdaySymbols[(cal.firstWeekday - 1 + i) % 7]
    }
    static func weekday(_ i: Int) -> String {
        let cal = Calendar.current
        let syms = cal.veryShortStandaloneWeekdaySymbols
        return syms[(cal.firstWeekday - 1 + i) % 7]
    }
}

// The artist taking over his week: a far bigger share of these seven days than of the year before. Its cover fills the
// card, Zune's full-bleed backdrop.
struct RisingCard: View {
    private var store: Store { Store.shared }
    var body: some View {
        if let r = store.insights.rising {
            let ref = ArtRef(artist: r.artist, album: r.album, url: r.image)
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: "taking over")
                Opens(route: .artist(r.artist), zoom: "rising|\(r.artist)") {
                ZStack(alignment: .bottomLeading) {
                    GeometryReader { g in
                        ArtView(ref, px: 900, corner: 0).frame(width: g.size.width, height: g.size.width).scaleEffect(1.14)
                            // The cover drifts a little against the card as the page moves: a window onto it, not a sticker.
                            .visualEffect { c, proxy in
                                let y = proxy.frame(in: .scrollView(axis: .vertical)).minY
                                return c.offset(y: max(-34, min(34, -y * 0.07)))
                            }
                            .position(x: g.size.width / 2, y: g.size.height / 2)
                    }
                    LinearGradient(colors: [.clear, .black.opacity(0.35), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                    VStack(alignment: .leading, spacing: S.gap) {
                        Text(r.artist).font(.zune(size: WP.pt(38), .light)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.7)
                        share(r.weekShare, "of your week", strong: true)
                        share(r.yearShare, "of your year before", strong: false)
                    }
                    .padding(S.inner)
                }
                .frame(height: 300)
                .clipShape(Rectangle())
                .overlay { Rectangle().strokeBorder(.white.opacity(0.1), lineWidth: 0.5) }
                .zoomSource("rising|\(r.artist)")
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
    private func share(_ v: Double, _ label: String, strong: Bool) -> some View {
        HStack(spacing: 10) {
            Text(v < 0.01 && v > 0 ? "<1%" : "\(Int((v * 100).rounded()))%").font(.zune(size: strong ? 28 : 20, strong ? .light : .regular)).monospacedDigit().foregroundStyle(.white)
                .frame(width: 70, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Rectangle().fill(.white.opacity(0.15))
                    Rectangle().fill(.white.opacity(strong ? 1 : 0.55)).frame(width: max(4, g.size.width * min(1, v / 0.5)))
                }
            }
            .frame(height: strong ? 8 : 6)
            Text(label).font(.zune(.subheadline)).foregroundStyle(.white.opacity(0.85)).fixedSize()
        }
    }
}

// A panorama of artists: big covers in a row that runs off the edge, each with its rank in huge thin type.
struct WeekHub: View {
    let title: String
    let list: [ArtistCount]
    @Environment(\.pageBleed) private var bleed
    // A tile comes with its cover, never as a flat colour first (run 185, O6: three "on repeat" tiles stood as blank colour
    // for a second on the profile hub): its place is kept, and it fades in when its picture is here, or after 2.5 s
    // whatever it has. One already pictured (home has just shown the same covers) is there in the first frame.
    @State private var pictured: Set<String> = []
    @State private var late = false
    var body: some View {
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: title).padding(.horizontal, S.margin)
                TileGrid(items: list) { k, a, w in tile(k, a, w) }
            }
            .task { try? await Task.sleep(nanoseconds: Arrival.patience); if !late { Arrival.fade { late = true } } }
        }
    }
    private func tile(_ k: Int, _ a: ArtistCount, _ side: CGFloat) -> some View {
        let ref = ArtRef(artist: a.name, album: a.album, url: a.image)
        let here: Bool = late || pictured.contains(a.name) || ArtStore.shared.cached(ref, px: 400) != nil || ArtStore.shared.cachedNear(ref, px: 400) != nil
        return tileBody(k, a, side)
            .waits(for: here)
            .task(id: a.image) {
                if ArtStore.shared.cached(ref, px: 400) == nil { _ = await ArtStore.shared.image(ref, px: 400) }
                if !pictured.contains(a.name) { Arrival.fade { pictured.insert(a.name) } }
            }
    }
    private func tileBody(_ k: Int, _ a: ArtistCount, _ side: CGFloat) -> some View {
        Opens(route: .artist(a.name), zoom: "\(title)|\(a.name)") {
        VStack(alignment: .leading, spacing: S.pair) {
            ZStack(alignment: .bottomLeading) {
                ArtView(ArtRef(artist: a.name, album: a.album, url: a.image), px: 400, corner: 10).frame(width: side).zoomSource("\(title)|\(a.name)")
                if title != "new to you" {
                    RankShade().frame(width: side, height: side)
                    Text("\(k + 1)").font(.zune(size: min(64, side * 0.48), .thin)).foregroundStyle(.white)
                        .offset(x: -2, y: 18)
                }
            }
            .padding(.bottom, title == "new to you" ? S.pair : S.gap)
            // No room kept for a second line: a one-line name left a blank line before its plays (stills of 9747637, lately).
            Text(a.name).font(.zune(.subheadline)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.leading)
            // New to him said with the plays, not in bold capitals over the cover (12-23, thing 8: white on a white cover).
            Text("\(a.plays) \(a.plays == 1 ? "play" : "plays")" + (a.isNew && title != "new to you" ? " · new" : "")).font(.zune(.footnote)).monospacedDigit().foregroundStyle(S.soft)
        }
        .frame(width: side, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

// His years: plays in each, as bars. While the history is being read this is where it shows, the bars growing from the
// newest year back as the pages come in, with how much is left; a year the read hasn't reached yet is drawn as a faint
// dashed outline, waiting, never as an empty bar that reads as no plays (Richard's phone, 2026-11-14: 2018 to 2020
// looked like nothing). Once it's all read it stays as his years. Rest a finger on the bars and slide to read each
// year's exact count, a tick per year.
struct YearsSection: View {
    private var sync: HistorySync { HistorySync.shared }
    private var store: Store { Store.shared }
    @State private var held: Int?
    var body: some View {
        let years = sync.years.keys.sorted()
        let cal = Calendar.current
        let first = store.profile.map { cal.component(.year, from: $0.registered) } ?? years.first ?? cal.component(.year, from: Clock.now)
        let last = cal.component(.year, from: Clock.now)
        let all = Array(LocalDay.through(min(first, years.first ?? first), last))
        let peak = max(sync.years.values.max() ?? 1, 1)
        // The year the read has reached; every year before it is still to come.
        let reached = sync.complete || sync.coveredFrom == .max ? (sync.complete ? first : last + 1) : cal.component(.year, from: Date(timeIntervalSince1970: TimeInterval(sync.coveredFrom)))
        VStack(alignment: .leading, spacing: S.head) {
            SectionHead(text: sync.complete ? "your years" : "reading your history")
            VStack(alignment: .leading, spacing: S.inner) {
                if !sync.complete {
                    // How far it has read as a bar, not a percentage ticking up (Richard took every count-up out,
                    // 2026-11-18; run 32 still had this one).
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(.white.opacity(0.1))
                            Rectangle().fill(S.accent).frame(width: max(6, g.size.width * CGFloat(min(max(sync.fraction, 0), 1))))
                        }
                    }
                    .frame(height: 6)
                    // The bar reaches each new figure on the phone's arriving curve (no source for a bar's own move).
                    .animation(Z.easeOut(0.35), value: sync.fraction)
                    .accessibilityElement()
                    .accessibilityLabel("Reading your history")
                    .accessibilityValue("\(Int((sync.fraction * 100).rounded(.down))) percent")
                    // No running count: a number ticking up through a few minutes of reading is noise (Richard,
                    // 2026-11-18: "i hate the running total scrobble thing how the number goes up"). How far back it
                    // has reached, in words, and the percentage in the head.
                    Text(verbatim: reached <= last ? "Read back to \(String(reached)) so far, newest first." : "Starting with your newest plays.")
                        .font(.zune(.subheadline)).foregroundStyle(S.soft)
                    if let since = sync.stuckSince, Date().timeIntervalSince(since) > 25 {
                        Text("Waiting for Last.fm to answer. It carries on by itself.").font(.zune(.subheadline)).foregroundStyle(.white.opacity(0.85))
                    }
                }
                GeometryReader { g in
                    let gap: CGFloat = 6
                    let w = (g.size.width - gap * CGFloat(all.count - 1)) / CGFloat(max(all.count, 1))
                    HStack(alignment: .bottom, spacing: gap) {
                        ForEach(all, id: \.self) { y in
                            let v = sync.years[y] ?? 0
                            let waiting = y < reached
                            let dim = held != nil && held != y
                            VStack(spacing: 6) {
                                Text(waiting ? "" : held == y ? number(v) : v > 0 ? compact(v) : "").font(.zune(.caption2)).monospacedDigit()
                                    .foregroundStyle(held == y ? .white : S.soft).lineLimit(1).minimumScaleFactor(0.5).fixedSize(horizontal: held == y, vertical: false)
                                if waiting {
                                    WaitingBar().frame(width: w, height: (g.size.height - 40) * 0.42)
                                } else {
                                    Rectangle()
                                        .fill(LinearGradient(colors: [S.accent, S.accent.opacity(0.45)], startPoint: .top, endPoint: .bottom))
                                        .frame(width: w, height: max(3, (g.size.height - 40) * CGFloat(v) / CGFloat(peak)))
                                        .opacity(v == 0 ? 0.25 : 1)
                                }
                                Text("\u{2019}" + String(String(y).suffix(2))).font(.zune(.caption, .medium)).monospacedDigit().foregroundStyle(held == y ? .white : S.soft)
                                    .opacity(waiting ? 0.5 : 1)
                            }
                            .frame(width: w)
                            .opacity(dim ? 0.4 : 1)
                        }
                    }
                    .frame(height: g.size.height, alignment: .bottom)
                    .animation(.linear(duration: W8.fadeIn), value: reached)
                    .holdToScrub { pt in
                        guard let pt else { held = nil; return }
                        let i = Int(pt.x / max(w + gap, 1))
                        let y = all[max(0, min(all.count - 1, i))]
                        held = y < reached ? nil : y
                    }
                }
                .frame(height: 170)
                .sensoryFeedback(.tick, trigger: held) { a, b in a != nil && b != nil }
            }
            .card()
        }
        .padding(.horizontal, S.margin)
        .accessibilityElement(children: .combine)
    }
}

// A year still to be read: a faint dashed outline that breathes, so it reads as on its way, not as nothing.
private struct WaitingBar: View {
    @State private var glow = false
    var body: some View {
        Rectangle()
            .strokeBorder(.white.opacity(glow ? 0.34 : 0.16), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            .background(Rectangle().fill(.white.opacity(glow ? 0.06 : 0.02)))
            .animation(.easeInOut(duration: 1.3).repeatForever(autoreverses: true), value: glow)
            .onAppear { glow = true }
            .accessibilityLabel("Not read yet")
    }
}

// His canon: the artists that are always there (heard in at least six of every ten months he's listened), how much of
// this week went to them, and their covers from this week.
struct CanonCard: View {
    private var store: Store { Store.shared }
    var body: some View {
        if let c = store.insights.canon {
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: "your canon")
                VStack(alignment: .leading, spacing: S.inner) {
                    HStack(alignment: .top, spacing: S.figures) {
                        Figure(value: "\(c.artists)", label: "artists in most months", size: WP.pt(40))
                        Figure(value: "\(Int((c.share * 100).rounded()))%", label: "of this week", size: WP.pt(40))
                        Spacer(minLength: 0)
                    }
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(.white.opacity(0.12))
                            Rectangle().fill(S.accent).frame(width: max(6, g.size.width * c.share))
                        }
                    }
                    .frame(height: 8)
                    .accessibilityHidden(true)
                    if !c.thisWeek.isEmpty {
                        HStack(spacing: -14) {
                            ForEach(Array(c.thisWeek.prefix(8).enumerated()), id: \.element.id) { k, a in
                                Opens(route: .artist(a.name), zoom: "canon|\(a.name)") {
                                    ArtView(ArtRef(artist: a.name, album: a.album, url: a.image), px: 160, corner: 8).frame(width: S.art).zoomSource("canon|\(a.name)")
                                }
                                // A dark edge between the overlapping covers, not a shadow (re-rendered off screen in every frame of a swipe).
                                .overlay { Rectangle().strokeBorder(.black.opacity(0.55), lineWidth: 1) }
                                .zIndex(Double(20 - k))
                            }
                            Spacer(minLength: 0)
                        }
                        .accessibilityLabel("This week: " + c.thisWeek.prefix(8).map(\.name).joined(separator: ", "))
                    }
                }
                .card()
            }
        }
    }
}

// His clock: when he listens. All his plays by hour as soft petals, the last seven days drawn over them in the cover's
// colour, midnight at the top. In the middle, the share of his plays after midnight.
struct ClockCard: View {
    private var store: Store { Store.shared }
    var body: some View {
        let i = store.insights
        if i.hours.reduce(0, +) > 500, i.hours.count == 24, i.hoursWeek.count == 24 {
            let all = i.hours.map(Double.init), week = i.hoursWeek.map(Double.init)
            let sa = max(all.reduce(0, +), 1), sw = max(week.reduce(0, +), 1)
            let shareA = all.map { $0 / sa }, shareW = week.map { $0 / sw }
            let peak = max(shareA.max() ?? 0.01, shareW.max() ?? 0.01)
            let late = (0..<5).reduce(0.0) { $0 + shareA[$1] }
            let tint = ArtStore.shared.palette(store.shown?.art ?? ArtRef(artist: "", album: "", url: nil))?.vivid.color ?? S.accent
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: "your clock")
                VStack(spacing: S.inner) {
                    ZStack {
                        Canvas { ctx, size in
                            let c = CGPoint(x: size.width / 2, y: size.height / 2)
                            let r = min(size.width, size.height) / 2 - 20
                            let inner = r * 0.42
                            for ring in [0.5, 1.0] {
                                let rr = inner + (r - inner) * ring
                                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2)), with: .color(.white.opacity(0.07)), lineWidth: 1)
                            }
                            func reach(_ v: Double) -> CGFloat { inner + (r - inner) * CGFloat(sqrt(v / peak)) }
                            func angle(_ h: Double) -> Double { h / 24 * 2 * .pi - .pi / 2 }
                            // All his years: a soft petal per hour.
                            for h in 0..<24 {
                                let a0 = angle(Double(h)) + 0.02, a1 = angle(Double(h + 1)) - 0.02
                                var p = Path()
                                p.addArc(center: c, radius: inner, startAngle: .radians(a0), endAngle: .radians(a1), clockwise: false)
                                p.addArc(center: c, radius: reach(shareA[h]), startAngle: .radians(a1), endAngle: .radians(a0), clockwise: true)
                                p.closeSubpath()
                                ctx.fill(p, with: .color(.white.opacity(0.2)))
                            }
                            // The last seven days: one line round the clock through each hour's reach, over the petals.
                            var line = Path()
                            for h in 0...24 {
                                let a = angle(Double(h % 24) + 0.5), len = reach(shareW[h % 24])
                                let pt = CGPoint(x: c.x + CGFloat(cos(a)) * len, y: c.y + CGFloat(sin(a)) * len)
                                if h == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
                            }
                            line.closeSubpath()
                            ctx.fill(line, with: .color(tint.opacity(0.22)))
                            ctx.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                            // A quiet disc in the middle for the figure.
                            ctx.fill(Path(ellipseIn: CGRect(x: c.x - inner + 6, y: c.y - inner + 6, width: (inner - 6) * 2, height: (inner - 6) * 2)), with: .color(.black.opacity(0.35)))
                        }
                        VStack(spacing: 0) {
                            Text("\(Int((late * 100).rounded()))%").font(.zune(size: WP.pt(30), .light)).monospacedDigit().foregroundStyle(.white)
                            Text("after midnight").font(.zune(.caption)).foregroundStyle(S.soft)
                        }
                        ForEach([0, 6, 12, 18], id: \.self) { h in
                            GeometryReader { g in
                                let r = min(g.size.width, g.size.height) / 2 - 6
                                let a = Double(h) / 24 * 2 * .pi - .pi / 2
                                Text(DaySection.hourLabel(h)).font(.zune(.caption2, .medium)).foregroundStyle(S.soft).fixedSize()
                                    .position(x: g.size.width / 2 + CGFloat(cos(a)) * r, y: g.size.height / 2 + CGFloat(sin(a)) * r)
                            }
                        }
                    }
                    .frame(height: 260)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Your listening by hour. \(Int((late * 100).rounded())) percent of your plays are after midnight.")
                    HStack(spacing: 16) {
                        HStack(spacing: 6) { Rectangle().fill(tint).frame(width: 16, height: 3); Text("last 7 days") }
                        HStack(spacing: 6) { Rectangle().fill(.white.opacity(0.25)).frame(width: 14, height: 10); Text("all your years") }
                        Spacer(minLength: 0)
                    }
                    .font(.zune(.caption)).foregroundStyle(S.soft)
                }
                .card()
            }
        }
    }
}

// One or two artists first heard this month: each with its cover, when he first played it, and how much since.
struct NewCard: View {
    let list: [ArtistCount]
    static func day(_ uts: Int) -> String {
        let n = dayName(Date(timeIntervalSince1970: TimeInterval(uts)))
        return n == "today" || n == "yesterday" ? n : n.capitalizedFirst
    }
    var body: some View {
        VStack(alignment: .leading, spacing: S.head) {
            SectionHead(text: "new to you")
            VStack(alignment: .leading, spacing: S.inner) {
                ForEach(list) { a in
                    Opens(route: .artist(a.name), zoom: "new|\(a.name)") {
                    HStack(spacing: S.gap) {
                        ArtView(ArtRef(artist: a.name, album: a.album, url: a.image), px: 260, corner: 10).frame(width: 84).zoomSource("new|\(a.name)")
                        VStack(alignment: .leading, spacing: S.pair) {
                            Text(a.name).font(.zune(.title3, .light)).foregroundStyle(.white).lineLimit(2)
                            if let f = a.first {
                                Text("First played \(Self.day(f))").font(.zune(.subheadline)).foregroundStyle(S.soft)
                            }
                            Text("\(a.plays) \(a.plays == 1 ? "play" : "plays") since").font(.zune(.subheadline)).monospacedDigit().foregroundStyle(S.soft)
                        }
                        Spacer(minLength: 0)
                    }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .card()
        }
    }
}

// Open upright, beside his scrobbles: today so far, and this week's five most played, each opening its artist.
struct TodayGlance: View {
    var covers = 5
    private var store: Store { Store.shared }
    var body: some View {
        let n = store.today.filter { !$0.nowPlaying }.count
        VStack(alignment: .leading, spacing: S.inner) {
            VStack(alignment: .leading, spacing: S.pair) {
                Counting(n, key: "glance").font(.zune(size: WP.pt(64), .thin)).monospacedDigit().foregroundStyle(.white).lineLimit(1)
                Text(n == 1 ? "play today" : "plays today").font(.zune(size: WP.pt(20))).foregroundStyle(Z.subtle)
            }
            .accessibilityElement(children: .combine)
            if !store.insights.week.isEmpty {
                HStack(spacing: 8) {
                    ForEach(Array(store.insights.week.prefix(covers).enumerated()), id: \.element.id) { k, a in
                        Opens(route: .artist(a.name), zoom: "glance|\(a.name)") {
                            ArtView(ArtRef(artist: a.name, album: a.album, url: a.image), px: 160, corner: 6).frame(width: S.art).zoomSource("glance|\(a.name)")
                        }
                        .accessibilityLabel("\(k + 1). \(a.name), \(a.plays) plays this week")
                    }
                }
            }
        }
    }
}

// The next round number, how far off it is, and when he'd reach it at the pace of his last four weeks. Only once that
// pace is known; never a guess from nothing.
struct MilestoneCard: View {
    private var store: Store { Store.shared }
    static func step(_ n: Int) -> Int { n >= 100_000 ? 10_000 : n >= 10_000 ? 5_000 : n >= 1_000 ? 1_000 : 100 }
    var body: some View {
        let today = LocalDay.today
        let month = (1...28).reduce(0) { $0 + (store.insights.days[today - $1] ?? 0) }
        if let p = store.profile, p.playcount > 0, month >= 28 {
            let step = Self.step(p.playcount)
            let next = (p.playcount / step + 1) * step
            let left = next - p.playcount
            let perDay = Double(month) / 28
            let days = Int((Double(left) / perDay).rounded(.up))
            let on = Calendar.current.date(byAdding: .day, value: days, to: Clock.now) ?? Clock.now
            let sameYear = Calendar.current.isDate(on, equalTo: Clock.now, toGranularity: .year)
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: "next milestone")
                VStack(alignment: .leading, spacing: S.inner) {
                    FigureGrid(items: [
                        (number(next), "scrobbles"),
                        (number(left), "to go"),
                        (sameYear ? on.formatted(.dateTime.month(.abbreviated).day()) : on.formatted(.dateTime.month(.abbreviated).year()), "at this month's pace"),
                    ], size: 40)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(.white.opacity(0.12))
                            Rectangle().fill(S.accent).frame(width: max(6, g.size.width * CGFloat(step - left) / CGFloat(step)))
                        }
                    }
                    .frame(height: 8)
                    .accessibilityHidden(true)
                }
                .card()
            }
            .accessibilityElement(children: .combine)
        }
    }
}
