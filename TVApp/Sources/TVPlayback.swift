import AVFoundation
import SwiftUI
#if canImport(UIKit)
import UIKit.UIGestureRecognizerSubclass
#endif
#if canImport(UIKit)
import UIKit
#endif
#if os(iOS)
import MediaPlayer
#endif

// Ten-second jumps in Stremio, added up. Its player takes seconds to move, so taps made meanwhile are counted, the bar
// moves by them at once, and they go to the TV together once the tapping stops. The TV answers with where the player
// really is, which the bar takes on in the same moment it lets go of that send's taps, so it never counts them twice.
@MainActor
final class SeekQueue: ObservableObject {
    static let shared = SeekQueue()
    // Taps the TV hasn't confirmed yet, sent or not, and which film they're for.
    @Published private(set) var pending = 0
    // Up once a jump has gone unconfirmed for longer than a glance, so a quick one never flickers a spinner.
    @Published private(set) var spinning = false
    // Where the player said it was after the last jump, and when. Trusted over the status for a moment, since a status
    // asked just after can still have the old spot.
    @Published private(set) var adopted: (ms: Double, at: Date)?
    private var film = ""
    private var unsent = 0
    private var generation = 0
    private var wait: Task<Void, Never>?
    private var chain: Task<Void, Never>?
    private var spin: Task<Void, Never>?
    private static let hold: TimeInterval = 3
    // Start over is on its way (up to a minute on a slow TV): the bar stays at the start until the player answers. Held for
    // 3 s only, it went back to the old spot and then to the start again (audit 12-22, item 14). Which press it is for, so a
    // late answer to an older one lets nothing go.
    private(set) var waitingFor: Date?
    private static func key(_ s: TVStatus.Session?) -> String { s?.description.joined(separator: "\n") ?? "" }
    // How far the bar is ahead of where the TV is known to be, in ms.
    func offset(for s: TVStatus.Session?) -> Double { Self.key(s) == film ? Double(pending) * 10000 : 0 }
    // The player's own answer, carried on while it plays, for as long as it's held.
    func held(for s: TVStatus.Session?, at date: Date) -> Double? {
        guard Self.key(s) == film, let a = adopted else { return nil }
        if waitingFor != nil { return a.ms }
        guard date.timeIntervalSince(a.at) < Self.hold else { return nil }
        return a.ms + (s?.playing == true ? date.timeIntervalSince(a.at) * 1000 : 0)
    }
    // A jump to a spot, answered by the TV with where it landed.
    // `untilAnswered`: asked for, not answered yet; held still until adopt or letGo says otherwise.
    func adopt(_ ms: Double, for s: TVStatus.Session?, untilAnswered press: Date? = nil) {
        let k = Self.key(s)
        if k != film { reset(k) }
        waitingFor = press
        adopted = (ms, Date())
    }
    // The asked-for spot never came: the bar goes back to where the TV says it is, at once.
    func letGo(_ press: Date) { if waitingFor == press { waitingFor = nil; adopted = nil } }
    private func reset(_ k: String) {
        film = k; pending = 0; unsent = 0; generation += 1; adopted = nil; waitingFor = nil
        spin?.cancel(); spinning = false
    }
    func add(_ step: Int, for s: TVStatus.Session?, model: TVModel) {
        let k = Self.key(s)
        if k != film { reset(k) }
        model.tick()
        model.watchPress("a jump")
        pending += step; unsent += step
        settled()
        wait?.cancel()
        wait = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            if !Task.isCancelled { self?.flush(model) }
        }
    }
    // The TV hasn't been heard from since the taps (TVModel.watchPress, which says so): the bar is back where the TV was last
    // known to be, and what the sends still out come to is nobody's.
    func unanswered() {
        guard pending != 0 else { return }
        reset(film)
    }
    // The spinner waits a beat after the first unconfirmed tap, and goes as soon as nothing is left unconfirmed.
    private func settled() {
        if pending == 0 { spin?.cancel(); spin = nil; if spinning { spinning = false }; return }
        guard spin == nil, !spinning else { return }
        spin = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard let self, !Task.isCancelled else { return }
            self.spin = nil
            if self.pending != 0 { self.spinning = true }
        }
    }
    // One send for the lot, after the one before it has landed. The bridge takes up to a minute's worth at a time.
    private func flush(_ model: TVModel) {
        while unsent != 0 {
            let n = max(-60, min(60, unsent)), gen = generation, before = chain, session = model.status?.session, sent = Date()
            unsent -= n
            chain = Task { [weak self] in
                await before?.value
                var answer: [String: Any]?
                var failed = false
                // A slow TV gets two more goes before it counts as a failure.
                for attempt in 0..<3 {
                    do {
                        let d = try await TVBridge.post("player-seek", ["steps": n], timeout: 30)
                        answer = (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
                        break
                    } catch is TVBridge.Slow where attempt < 2 {
                        try? await Task.sleep(nanoseconds: 800_000_000)
                    } catch { failed = true; break }
                }
                guard let self, self.generation == gen else { return }
                if failed {
                    // Back to where the TV really is, at once, with the feel of a no.
                    self.pending -= n
                    if !model.pressEnded(since: sent) { Haptic.fire(.fail); model.say("Couldn’t move it") }
                } else if let ms = (answer?["position"] as? NSNumber)?.doubleValue {
                    // Where it landed, and this send's taps let go, together. Later taps stay on top of it.
                    self.waitingFor = nil
                    self.adopted = (ms, Date())
                    self.pending -= n
                    Task { await model.load() }
                } else {
                    await model.load()
                    if self.generation == gen { self.pending -= n }
                }
                self.settled()
            }
        }
    }
}

// The series a Stremio player is on, and the episode after the one on screen, ready to flick.
@MainActor
final class NextUp: ObservableObject {
    static let shared = NextUp()
    // The show on, and the episode of it that's playing, for its episode list over the Remote and Playing.
    struct Series: Equatable, Codable { let imdb: String, title: String, art: String, current: String }
    // Logged for the build's films: ⏭ greyed over an episode with a next one, 2-5 s after it came on (r15 remote-cycle-upright
    // 19.72 s, folded 39.0-41.5 s; r14 too), and nothing said why.
    @Published private(set) var next: MediaItem? { didSet { if next?.id != oldValue?.id { PicLog.note("nextup next \(oldValue?.subtitle ?? "none") -> \(next?.subtitle ?? "none")") } } }
    @Published private(set) var previous: MediaItem?
    @Published private(set) var series: Series? { didSet { if series != oldValue { PicLog.note("nextup series \(oldValue.map { $0.title + " " + $0.current } ?? "none") -> \(series.map { $0.title + " " + $0.current } ?? "none")") } } }
    private var key = ""
    // A reading that found no show (a film, mostly) is asked about again only after a while, not on every reading: each
    // ask is a Stremio search and a lookup on the Mac, once a second for as long as a film plays.
    private var missKey = "", missUntil = Date.distantPast
    // When what's on last changed (TVModel.publish): what's worked out about the new show waits for the turn's curve to
    // finish before it's published, since every view that reads NextUp is redrawn by it, and that redraw (140-175 ms on
    // the build's phones) landed in the middle of the turn and froze it there (r16 swipe logs: "main busy 140 ms" just
    // after each "nextup" line, remote-cycle folded 42.860 s, 11.784 s, upright 32.905 s).
    static var turnAt: Date?
    private static var metas: [String: StremioMeta] = [:]
    static func remember(_ m: StremioMeta, for imdb: String) { metas[imdb] = m }
    static func meta(_ imdb: String) async -> StremioMeta? {
        if let m = metas[imdb] { return m }
        // One request per show, whoever asks while it's on its way.
        if let t = asking[imdb] { return await t.value }
        let t = Task { () -> StremioMeta? in
            guard let d = await TVBridge.data(TVBridge.url("/api/tv/stremio-meta?type=series&id=\(imdb)"), timeout: 15) else { return nil }
            let m = await Task.detached(priority: .userInitiated) { () -> StremioMeta? in
                guard let m = try? JSONDecoder().decode(StremioMeta.self, from: d), !m.episodes.isEmpty else { return nil }
                return m
            }.value
            // The Mac answered with no episodes: said apart from no answer at all (the show's page, 11-25).
            if m == nil { answeredEmpty.insert(imdb) } else { answeredEmpty.remove(imdb); rawMetas[imdb] = d }
            return m
        }
        asking[imdb] = t
        let m = await t.value
        asking[imdb] = nil
        if let m { metas[imdb] = m }
        return m
    }
    private static var asking: [String: Task<StremioMeta?, Never>] = [:]
    // The Mac's own answer for each show, as it came, so the show on can be kept for the next launch.
    private static var rawMetas: [String: Data] = [:]
    // The show on and its episodes, kept for the next launch: opened on the Remote with the show still on, its episodes
    // panel has its rows from the first frame, before the TV has answered or the show has been looked up again (gate A
    // on r8, E: grey rows for 0.4-1.5 s, then the real rows crossfaded over them, drawn double).
    private struct Kept: Codable { let show: String; let series: Series; let meta: Data }
    private static var keptFile: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("nextup.json") }
    private func keep(_ s: Series, show: String) {
        guard let d = Self.rawMetas[s.imdb], let e = try? JSONEncoder().encode(Kept(show: show, series: s, meta: d)) else { return }
        let file = Self.keptFile
        Task.detached(priority: .utility) { try? e.write(to: file, options: .atomic) }
    }
    // Read once at launch with the status kept from last time: only if that status still has the same show on, and with the
    // episode it names, so nothing it shows can be another show's.
    func seed(from status: TVStatus?) {
        guard series == nil, let p = status?.session, p.pkg == "com.stremio.one",
              let d = try? Data(contentsOf: Self.keptFile), let k = try? JSONDecoder().decode(Kept.self, from: d),
              TVStatus.Session.sameName(p.showName, k.show),
              let m = try? JSONDecoder().decode(StremioMeta.self, from: k.meta), !m.episodes.isEmpty else { return }
        let said = p.seasonEpisode.flatMap { se in m.episodes.first { $0.season == se.season && $0.episode == se.episode } }
        guard let current = said ?? m.episodes.first(where: { $0.id == k.series.current }) else { return }
        Self.metas[k.series.imdb] = m
        Self.rawMetas[k.series.imdb] = k.meta
        let found = Series(imdb: k.series.imdb, title: k.series.title, art: k.series.art, current: current.id)
        series = found
        next = Self.after(current, in: m.episodes).map { Self.item(found, $0) }
        previous = Self.before(current, in: m.episodes).map { Self.item(found, $0) }
    }
    // Shows the Mac answered for with no episodes at all, at the last ask.
    private(set) static var answeredEmpty: Set<String> = []
    static func cached(_ imdb: String) -> StremioMeta? { metas[imdb] }
    // An episode's season and number, as the show's list has it, else as its id says.
    static func number(_ id: String, of imdb: String) -> EpisodeRule.Number? {
        metas[imdb]?.episodes.first { $0.id == id }.map { ($0.season, $0.episode) } ?? EpisodeRule.number(id)
    }
    // A show's Continue watching tile on screen: its episodes asked for now, so the show's page (and the Remote's and
    // Playing's lists, if it's put on) find them waiting rather than grey for a few seconds (review of dfd490e, speed 4).
    static func prefetch(_ item: MediaItem) {
        guard let ref = item.stremioRef, ref.type == "series", metas[ref.imdb] == nil, asking[ref.imdb] == nil else { return }
        Task { _ = await meta(ref.imdb) }
    }
    // In order, specials left out unless that's where you are.
    static func after(_ e: StremioEpisode, in episodes: [StremioEpisode]) -> StremioEpisode? {
        let order = episodes.filter { $0.season > 0 || e.season == 0 }.sorted { ($0.season, $0.episode) < ($1.season, $1.episode) }
        guard let i = order.firstIndex(of: e), i + 1 < order.count else { return nil }
        return order[i + 1]
    }
    nonisolated static func link(_ imdb: String, _ video: String) -> String { "stremio:///detail/series/\(imdb)/" + video.replacingOccurrences(of: ":", with: "%3A") }
    // Asked again after a flick, which may have changed what's known.
    func forget() { key = ""; missKey = "" }
    // Everything known about the show on, dropped, so it's worked out again from nothing: the build's realnext pose, to
    // show ⏭ pressed before the next episode is known (r21: forgetting only the key left `series` and `next` set).
    func forgetAll() {
        key = ""; missKey = ""
        if series != nil { series = nil }
        if next != nil { next = nil }
        if previous != nil { previous = nil }
        Self.metas.removeAll()
    }
    private struct SearchAnswer: Decodable { let rows: [MediaRow] }
    // A show being looked up now: a page about to turn back from out of reach waits for it (TVModel.turnHolds).
    private var lookKey: String?
    var looking: Bool { lookKey != nil }
    func follow(_ s: TVStatus?) {
        guard let p = s?.session, p.pkg == "com.stremio.one", p.description.count > 1 || p.seasonEpisode != nil else {
            key = ""; lookKey = nil
            if next != nil { next = nil }
            if previous != nil { previous = nil }
            if series != nil { series = nil }
            return
        }
        let k = p.description.joined(separator: "\n") + "\(p.season ?? -1)/\(p.episode ?? -1)"
        guard k != key, !(k == missKey && Date() < missUntil) else { return }
        key = k
        // Another show on (a film after an episode): what's known is about the last one, so it goes in this reading's own
        // update, with the turn, rather than a lookup later, mid-turn (r16: ⏭ greyed 30 ms after the turn had begun).
        if let have = series, !TVStatus.Session.sameName(p.showName, have.title) {
            if next != nil { next = nil }
            if previous != nil { previous = nil }
            series = nil
        }
        lookKey = k
        Task { [weak self] in
            let found = await Self.resolve(p)
            defer { if self?.lookKey == k { self?.lookKey = nil } }
            guard let self, self.key == k else { return }
            if let at = Self.turnAt, case let left = 0.42 - Date().timeIntervalSince(at), left > 0 {
                try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000))
                guard self.key == k else { return }
            }
            // Not found yet (Stremio's rows not in, say): asked again on the next reading rather than given up on. What is
            // already known about this same show stays meanwhile (kept from the last launch, or found a moment ago): a
            // lookup that missed once took the episodes panel down in front of him (gate A on r8, E).
            if found == nil {
                self.key = ""
                if p.seasonEpisode == nil { self.missKey = k; self.missUntil = Date().addingTimeInterval(5) }
                if let have = self.series, TVStatus.Session.sameName(p.showName, have.title) { return }
            }
            if found?.next != self.next { self.next = found?.next }
            if found?.previous != self.previous { self.previous = found?.previous }
            if found?.series != self.series { self.series = found?.series }
            if let f = found?.series { self.keep(f, show: p.showName) }
        }
    }
    // An episode of the show on, as a card to flick: the one after, the one before, or any picked from its list.
    static func item(_ s: Series, _ e: StremioEpisode) -> MediaItem {
        MediaItem(title: s.title, subtitle: "S\(e.season) E\(e.episode) · \(e.name)", art: s.art, id: link(s.imdb, e.id), kind: "series")
    }
    // The one before, in order, specials left out unless that's where you are.
    static func before(_ e: StremioEpisode, in episodes: [StremioEpisode]) -> StremioEpisode? {
        let order = episodes.filter { $0.season > 0 || e.season == 0 }.sorted { ($0.season, $0.episode) < ($1.season, $1.episode) }
        guard let i = order.firstIndex(of: e), i > 0 else { return nil }
        return order[i - 1]
    }
    private static func resolve(_ p: TVStatus.Session) async -> (next: MediaItem?, previous: MediaItem?, series: Series)? {
        let show = p.showName, on = p.description.count > 1 ? p.description[1] : ""
        // The same show by name, exactly ("You" is not "Young Sheldon"; r21).
        func same(_ t: String) -> Bool { TVStatus.Session.sameName(show, t) }
        // Which series: one flicked from here, or one on Stremio's own Continue watching.
        var imdb: String?, title = show, art = "", known: String?
        if let r = RecentFlicks.shared.list.first(where: { $0.type == "series" && same($0.title) }) {
            imdb = r.imdb; title = r.title; art = r.art; known = r.video
        } else if let i = BrowseStore.shared(.stremio).rows.first(where: { $0.title == "Continue watching" })?.items.first(where: { $0.stremioRef?.type == "series" && same($0.title) }), let ref = i.stremioRef {
            imdb = ref.imdb; title = i.title; art = i.art; known = ref.video
        } else if let i = BrowseStore.shared(.stremio).rows.flatMap(\.items).first(where: { $0.stremioRef != nil && same($0.title) }), let ref = i.stremioRef {
            // Any of Stremio's own rows naming the show, whatever kind its card says it is: the real bridge's
            // "Show - S02E03 - Title" plus its season and episode is enough to find the rest (r18).
            imdb = ref.imdb; title = i.title; art = i.art; known = ref.video
        }
        // Nowhere on this phone yet: Stremio's own search by the show's name (r19: "Sample Series" never resolved, so ⏭
        // dimmed and the episode line never came).
        if imdb == nil, !show.isEmpty, p.seasonEpisode != nil,
           let d = await TVBridge.data(TVBridge.url(MediaSource.stremio.endpoint(show)), timeout: 10),
           let a = try? JSONDecoder().decode(SearchAnswer.self, from: d),
           let i = a.rows.flatMap(\.items).first(where: { $0.stremioRef?.type == "series" && same($0.title) }), let ref = i.stremioRef {
            imdb = ref.imdb; title = i.title; art = i.art
        }
        guard let imdb, let meta = await meta(imdb) else { return nil }
        // The episode on screen by its name in what the TV reports, the longest name that fits, else the one last sent.
        let named = meta.episodes.filter { $0.name.count > 2 && on.localizedCaseInsensitiveContains($0.name) }.max { $0.name.count < $1.name.count }
        // The Mac's own season and episode first, when it says them.
        let said = p.seasonEpisode.flatMap { se in meta.episodes.first { $0.season == se.season && $0.episode == se.episode } }
        guard let current = said ?? named ?? meta.episodes.first(where: { $0.id == known }) else { return nil }
        let found = Series(imdb: imdb, title: title, art: art, current: current.id)
        return (after(current, in: meta.episodes).map { item(found, $0) }, before(current, in: meta.episodes).map { item(found, $0) }, found)
    }
}

// What was flicked from this phone lately, kept on the phone, newest first.
struct RecentFlick: Codable, Identifiable, Hashable {
    let title: String, art: String, imdb: String, type: String
    var video: String?
    var episode: String?
    var at: Date
    var id: String { imdb }
    var item: MediaItem {
        let link = video.map { NextUp.link(imdb, $0) } ?? imdb
        // No day ("Today") as the item's subtitle: it travelled with the item into search results and onto the title's own
        // page, where it read as something about the film (gate on 339958b).
        return MediaItem(title: title, subtitle: episode ?? "", art: art, id: link, kind: type)
    }
    // A day rather than a count of minutes, which would go stale while the page is open.
    var when: String {
        let c = Calendar.current
        if c.isDateInToday(at) { return "Today" }
        if c.isDateInYesterday(at) { return "Yesterday" }
        if let d = c.dateComponents([.day], from: c.startOfDay(for: at), to: c.startOfDay(for: Date())).day, d < 7 { return at.formatted(.dateTime.weekday(.wide)) }
        return at.formatted(.dateTime.day().month())
    }
}
@MainActor
final class RecentFlicks: ObservableObject {
    static let shared = RecentFlicks()
    @Published private(set) var list: [RecentFlick]
    init() { list = (UserDefaults.standard.data(forKey: "recentFlicks")).flatMap { try? JSONDecoder().decode([RecentFlick].self, from: $0) } ?? [] }
    // A series keeps only where it's got to; anything flicked again moves to the front.
    func add(_ f: RecentFlick) {
        list = Array(([f] + list.filter { $0.imdb != f.imdb }).prefix(8))
        if let d = try? JSONEncoder().encode(list) { UserDefaults.standard.set(d, forKey: "recentFlicks") }
    }
}


// What he has watched of each show (WatchedRecord), kept on the phone: the one tick, for the show's page and the Remote's list.
@MainActor @Observable
final class WatchedMarks {
    static let shared = WatchedMarks()
    private var shows: [String: WatchedRecord]
    // The episode of the last reading, to tell a change seen as it was made, and an end from a reading half changed.
    @ObservationIgnored private var last: (imdb: String, key: Int, at: Date)?
    init() { shows = (UserDefaults.standard.data(forKey: "watchedMarks")).flatMap { try? JSONDecoder().decode([String: WatchedRecord].self, from: $0) } ?? [:] }
    func seen(_ e: StremioEpisode) -> Bool { shows[String(e.id.prefix { $0 != ":" })]?.seen(e.season, e.episode) ?? false }
    private func change(_ imdb: String, _ f: (inout WatchedRecord) -> Void) {
        var r = shows[imdb] ?? WatchedRecord()
        f(&r)
        guard r != shows[imdb] else { return }
        shows[imdb] = r
        if let d = try? JSONEncoder().encode(shows) { UserDefaults.standard.set(d, forKey: "watchedMarks") }
    }
    private func key(_ video: String?, of imdb: String) -> Int? { video.flatMap { NextUp.number($0, of: imdb) }.map { WatchedRecord.key($0.season, $0.episode) } }
    func listed(_ rows: [MediaRow]) {
        for i in rows.first(where: { $0.title == "Continue watching" })?.items ?? [] {
            if let r = i.stremioRef, r.type == "series", let k = key(r.video, of: r.imdb) { change(r.imdb) { $0.list(k, progress: i.progress ?? 0) } }
        }
    }
    // Thrown from here, and the TV plays it.
    func sent(_ imdb: String, video: String?) { if let k = key(video, of: imdb) { change(imdb) { $0.go(to: k, jumped: true) } } }
    // Each fresh reading. `starting`: this very show is being started from here.
    func read(_ s: TVStatus, starting: Bool) {
        guard let p = s.session, p.pkg == "com.stremio.one", let show = NextUp.shared.series, p.isShow(show.title),
              let k = p.seasonEpisode.map({ WatchedRecord.key($0.season, $0.episode) }) ?? key(show.current, of: show.imdb) else { return }
        let lately = last.map { $0.imdb == show.imdb && Date().timeIntervalSince($0.at) < 90 } ?? false
        // Where it is now: a reading stands as it was taken for as long as the film simply runs on.
        let run = p.playing ? p.sampledAt.map { max(0, Date().timeIntervalSince1970 * 1000 - $0) } ?? 0 : 0
        let ended = lately && last?.key == k && (p.duration ?? 0) > 0 && ((p.position ?? 0) + run) / (p.duration ?? 1) >= WatchedRecord.end
        last = (show.imdb, k, Date())
        change(show.imdb) { $0.go(to: k, jumped: lately || starting); if ended { $0.finish(k) } }
    }
}

// A cover that crossfades to the next once that has loaded, rather than swapping in a frame or flashing its placeholder.
struct Cover<Placeholder: View>: View {
    let url: URL?
    // The phone's own picture, which has no address, and what it's a picture of.
    var image: TVImage? = nil
    var key: String? = nil
    var mode: ContentMode = .fit
    // Rounded at the picture's own edges, which for a fitted picture aren't the frame's.
    var radius: CGFloat = 0
    @ViewBuilder let placeholder: () -> Placeholder
    @State private var shown: (id: String, image: TVImage)?
    var wanted: String { key ?? url?.absoluteString ?? "" }
    var body: some View {
        // The first time, whatever's already to hand, with no fade.
        let now = shown ?? (image ?? ImageStore.shared.cached(url)).map { (wanted, $0) }
        ZStack {
            if let now {
                Image(tv: now.image).resizable().aspectRatio(contentMode: mode)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .id(now.id).transition(.opacity)
            }
            else { placeholder().transition(.opacity) }
        }
        .task(id: wanted) {
            var next = image
            if next == nil, let url { next = await ImageStore.shared.load(url) }
            guard !Task.isCancelled, shown?.id != wanted else { return }
            if shown == nil, next != nil, now != nil { shown = next.map { (wanted, $0) }; return }
            withAnimation(.easeInOut(duration: 0.25)) { shown = next.map { (wanted, $0) } }
        }
    }
}

// The bar to slide along or tap, for a film on the TV or a song on this phone. In whatever units it's given.
struct ScrubBar: View {
    let value: Double?
    let total: Double
    var enabled = true
    // The knob at the head, drawn whenever it can be dragged, and also on a bar shown still (a kept reading, on opening).
    var knob: Bool? = nil
    var busy = false
    // Where the TV is known to be, when the bar is ahead of it by jumps on their way, and whether to show they're slow.
    var confirmed: Double? = nil
    var spinning = false
    // Where the finger is, while it's on the bar.
    @Binding var scrub: Double?
    // A tick under the finger every this much.
    var tickEvery: Double
    // The time under the finger, in a bubble that follows it while it slides.
    var label: ((Double) -> String)? = nil
    let commit: (Double) -> Void
    @State private var across: Bool?
    var body: some View {
        GeometryReader { g in
            // A player's bar: thick enough to see from arm's length, and thicker still under the finger.
            let thick: CGFloat = scrub == nil ? 8 : 14
            let at = { (x: CGFloat) in total * min(1, max(0, Double(x / max(g.size.width, 1)))) }
            ProgressTrack(fraction: total > 0 ? (scrub ?? value).map { $0 / total } : nil, thick: thick, fill: busy ? AnyShapeStyle(.white.opacity(0.6)) : AnyShapeStyle(TVLook.accent),
                          confirmed: total > 0 && scrub == nil ? confirmed.map { $0 / total } : nil, spinning: spinning && scrub == nil)
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: thick)
                .contentShape(Rectangle())
                // Only a sideways slide moves it, so scrolling the page past it never does.
                .gesture(DragGesture(minimumDistance: 6)
                    .onChanged { v in
                        guard enabled else { return }
                        if across == nil { across = abs(v.translation.width) > abs(v.translation.height) }
                        if across == true { scrub = at(v.location.x) }
                    }
                    .onEnded { _ in
                        if across == true, let t = scrub { commit(t) }
                        scrub = nil; across = nil
                    })
                .onTapGesture { p in if enabled { commit(at(p.x)) } }
                // A knob at the head, so the bar reads as something to drag (12-16 first-time user review: "nothing shows
                // it can be dragged"); larger under the finger.
                .overlay(alignment: .leading) {
                    if knob ?? enabled, total > 0, let v = scrub ?? value {
                        let d: CGFloat = scrub == nil ? 14 : 24
                        Circle().fill(.white).frame(width: d, height: d).shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                            .offset(x: g.size.width * CGFloat(min(1, max(0, v / total))) - d / 2)
                            .allowsHitTesting(false)
                            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: d)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if let label, let t = scrub, total > 0 {
                        let x = g.size.width * CGFloat(min(1, max(0, t / total)))
                        // Where it's going and how far that is from now ("41:12 · +6:30").
                        let delta = value.map { t - $0 } ?? 0
                        Text(label(t) + (abs(delta) >= max(1, total / 500) ? " · " + (delta > 0 ? "+" : "−") + label(abs(delta)) : "")).font(.caption.monospacedDigit().weight(.semibold))
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(.black.opacity(0.55), in: Capsule())
                            .fixedSize()
                            .position(x: min(max(x, 28), max(g.size.width - 28, 28)), y: -14)
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.15), value: scrub == nil)
        }
        .frame(height: 28)
        .haptic(.tick, trigger: scrub.map { Int($0 / tickEvery) }, when: { $0 != nil && $1 != nil })
    }
}

// Where the bar will be, before there's anything to show on it: the same height, an empty track, no numbers. A note
// can say what the TV is doing meanwhile.
struct ProgressPlaceholder: View {
    var note: String? = nil
    var body: some View {
        VStack(spacing: 0) {
            ProgressTrack(fraction: nil).frame(height: 28)
            WordsInTurn(text: note ?? "0:00", alignment: .center) { Text($0).font(.caption.monospacedDigit().weight(.medium)).foregroundStyle(TVLook.accent) }
                .opacity(note == nil ? 0 : 1)
                .padding(.top, -5)
        }
        .accessibilityHidden(note == nil)
    }
}

// A round glass button that does something here, rather than press a key on the TV.
// The transport's and the pad's keys: glass tinted with the page's own wall colour, one value for every key on the page,
// so a row reads as one set over any art and belongs to the page (purple glass on Mint, the poster's tone on a film).
// Clear glass took whatever lay under each key, so over a film ⏮ looked red and ⏭ purple; a neutral charcoal made them
// dead holes on Mint's purple (gate 276, item 10, the designer's ruling).
struct KeyGlass: ViewModifier {
    @Environment(TVModel.self) var model
    @Environment(\.self) private var environment
    private var store: AmbienceStore { AmbienceStore.shared }
    func body(content: Content) -> some View {
        let wall = model.mood ?? store.band ?? Color(hex: 0x4A1A5C)
        // 80 %: at half, a wall of several colours still came through each key (third pass, the YouTube wall).
        // And a solid disc of that colour under the key's face, so no wall, however busy, reaches through (fourth pass).
        let tone = wall.mix(with: .black, by: 0.45)
        content.modifier(KeyTone(c: tone.resolve(in: environment)))
            // On the picture's curve, with the wall it is tinted from, the first reading's turn included (evenQuiet): the wall
            // no longer changes inside a withAnimation of its own, which split the reading's update in two (gate A on r25, A3).
            .settledAnimation(PictureTurn.curve, value: tone, evenQuiet: true)
    }
}
// The keys' colour moved frame by frame with the picture, the words and the wall (as WallTint is), and set on the glass
// as a plain value each frame: handed to the glass as an animated change, the glass ran its tint on a clock of its own,
// a step behind the picture on a turn (gate A on r26: episode to film, folded 41.935-42.132 s, keys 45/65/78/84 % against
// the picture's 74/90/100/100; flat 29.283 s) and on ahead of it while the main thread was stuck (kept-old-film folded
// 11.060 s, keys 54 % with the picture at 9 %).
private struct KeyTone: ViewModifier, Animatable {
    @Environment(\.keysStill) private var still
    var c: Color.Resolved
    var animatableData: Color.Resolved.Drawn { get { c.drawn } set { c.drawn = newValue } }
    func body(content: Content) -> some View {
        let tone = Color(c)
        // The glass's tint with no animation of its own: each frame's colour (this modifier's, moved on the picture's curve)
        // is set on the glass as it is. Inside the turn's transaction the glass still eased every frame's new tint over a
        // clock of its own, chasing the picture: in step at the middle, then behind it, whole a frame after it (gate B on r28,
        // episode to film folded 19.913-20.160 s: ⏮, ⏩ and ≡ 49/74/88/100 % against the picture's 53/87/100/100, while
        // the dimmed ⏭, mostly the wall through it, kept step). Scoped to the glass alone, so the keys' own changes (a
        // glyph's crossfade, a press) keep theirs.
        content.background(Circle().fill(tone))
            .animation(nil) { $0.glassEffect(.regular.tint(tone.opacity(0.8)).interactive(!still), in: Circle()) }
    }
}
extension View { func keyGlass() -> some View { modifier(KeyGlass()) } }
// A dimmed key: it takes no press, and its glass doesn't light under a finger either. Glass that answers touch does so on
// its own, whatever allowsHitTesting says, so a key that did nothing lit up for a third of a second as if it had.
private struct KeysStillKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var keysStill: Bool { get { self[KeysStillKey.self] } set { self[KeysStillKey.self] = newValue } } }
extension View {
    func keysStill(_ on: Bool) -> some View { allowsHitTesting(!on).transformEnvironment(\.keysStill) { $0 = $0 || on } }
    // The same for a TV out of reach, but for the moment before the page turns back: it has answered, and a press is taken.
    func keysOut(_ out: Bool) -> some View { modifier(KeysOut(out: out)) }
}
private struct KeysOut: ViewModifier {
    @Environment(TVModel.self) private var model
    let out: Bool
    func body(content: Content) -> some View { content.allowsHitTesting(!out || model.backSoon).transformEnvironment(\.keysStill) { $0 = $0 || out } }
}
struct GlassButton: View {
    @Environment(TVModel.self) var model
    let icon: String, label: String
    var size: CGFloat = 54
    let action: () -> Void
    var body: some View {
        Button { model.tick(); action() } label: {
            Image(systemName: icon).font(.system(size: size * 0.36, weight: .medium)).frame(width: size, height: size).contentShape(Circle())
        }
        .buttonStyle(.plain).keyGlass().accessibilityLabel(label)
    }
}

// Tapping a tab's button while on it: the tab's page goes back to its top. Each scrolling page on a tab takes this on.
private struct BackToTopKey: EnvironmentKey { static let defaultValue = 0 }
extension EnvironmentValues { var backToTop: Int { get { self[BackToTopKey.self] } set { self[BackToTopKey.self] = newValue } } }
private struct BackToTop: ViewModifier {
    @Environment(\.backToTop) private var top
    @Environment(\.pageScroll) private var pageScroll
    var posed = true
    @State private var position = ScrollPosition(edge: .top)
    @State private var scrolled = false
    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            // The foot of every scrolling page is the bar's own room plus 16 pt, fixed: it never changes while scrolling.
            // A page shorter than the screen doesn't scroll or bounce, and so never collapses its title (brief 3.7).
            .contentMargins(.bottom, 16, for: .scrollContent)
            .scrollBounceBehavior(.basedOnSize)
            // One indicator at most where two panes scroll side by side: none (2026-11-20, "this dual scroll bar").
            .scrollIndicators(.hidden)
            // How far the page has scrolled, for its title to go up with it.
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
                if let pageScroll, abs(pageScroll.y - y) > 0.25 { pageScroll.y = y }
                if (y > 1) != scrolled { scrolled = y > 1 }
            }
            // Every tab's scrolling page takes this, so it's where the page's top fade goes too, and where it says it's moving.
            // Only once something has scrolled up under it: at rest the first heading is whole and white.
            .modifier(TopFade(on: scrolled))
            .modifier(ScrollMoving())
            .onChange(of: top) { _, _ in withAnimation(.snappy) { position.scrollTo(edge: .top) } }
            // Animated, like a drag, so the bar follows it and folds the title as a real scroll would.
            .task { if posed { await PoseScroll.apply { position.scrollTo(y: $0) } } }
    }
}
// Unfolded, the side that isn't the page's list (Status's picture of the box) passes false, so the build's scrolled
// shot has one pane scrolled and the other not, which is when a band under the bar would differ between them.
extension View { func backToTop(posed: Bool = true) -> some View { modifier(BackToTop(posed: posed)) } }
// The build's shots of a page scrolled a little way ("-scroll 40"), to show what sits under the bar then.
enum PoseScroll {
    static let offset: CGFloat? = { let v = UserDefaults.standard.double(forKey: "scroll"); return v > 0 ? v : nil }()
    // Asked again as the page fills: at 0.9 s it was often still too short to scroll, so the shot stayed at the top (r17).
    @MainActor static func apply(_ to: (CGFloat) -> Void) async {
        guard let y = offset else { return }
        for wait in [900, 1600, 2500] as [UInt64] {
            try? await Task.sleep(nanoseconds: wait * 1_000_000)
            if Task.isCancelled { return }
            withAnimation { to(y) }
        }
    }
}
private struct PoseScrolled: ViewModifier {
    @State private var position = ScrollPosition(edge: .top)
    func body(content: Content) -> some View {
        if let y = PoseScroll.offset {
            content.scrollPosition($position).task { _ = y; await PoseScroll.apply { position.scrollTo(y: $0) } }
        } else { content }
    }
}
extension View { func poseScroll() -> some View { modifier(PoseScrolled()) } }

// A whole row as its own page, opened from its heading. As a value, so tapping the tab again can close it.
enum RowRoute: Hashable {
    case media(MediaRow, MediaSource)
    case films(String, [Film])
    // A title's details, pushed like any page, with the system's Back (Richard, 2026-11-08, folded, a show's details:
    // "looks fucked doesnt go edge to edge and no back button"; it was a sheet, drawn as an inset card with no Back).
    case info(MediaItem, MediaSource)
    @ViewBuilder var page: some View {
        switch self {
        case .media(let row, let source): MediaList(row: row, source: source)
        case .films(let title, let films): FilmList(title: title, films: films)
        case .info(let item, let source): TitleInfoPage(item: item, source: source)
        }
    }
}

// ⏮ in Stremio, as any player does it: back to the start of the episode or film, and pressed again near the start, the
// episode before, when there is one. A film only ever goes back to its start. Through the same seek as Start over.
@MainActor
enum StremioBack {
    static func press(_ model: TVModel) {
        HandLog.note("the Previous key pressed")
        guard let s = model.status?.session else { HandLog.note("the Previous key: nothing done, nothing is on"); return }
        let q = SeekQueue.shared, now = Date()
        var at = q.held(for: s, at: now) ?? (s.position ?? 0)
        if q.held(for: s, at: now) == nil, s.playing, let t = s.sampledAt { at += max(0, now.timeIntervalSince1970 * 1000 - t) }
        at += q.offset(for: s)
        if at < 10000, let prev = NextUp.shared.previous {
            Thrower.playEpisode(model, prev)
            return
        }
        // The bar is at the start the moment it's pressed, and held there until the player says where it landed.
        let pressed = now
        q.adopt(0, for: s, untilAnswered: pressed)
        // The send may take a minute, and its answer can be lost: the TV's own reading that it is back at the start is as good
        // an answer, and after 20 s with neither the bar goes back to where the TV says it is (gate B on r31, later 7).
        let seen = Seen()
        Task {
            while q.waitingFor == pressed {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard q.waitingFor == pressed else { return }
                if let v = model.status?.session, v.description == s.description, let p = v.position, let t = v.sampledAt {
                    let since = t - pressed.timeIntervalSince1970 * 1000
                    if since > 0, p < since + 4000 {
                        seen.there = true
                        q.adopt(p + (v.playing ? max(0, Date().timeIntervalSince1970 * 1000 - t) : 0), for: v)
                        return
                    }
                }
                if Date().timeIntervalSince(pressed) > 20 {
                    q.letGo(pressed)
                    model.say("The TV hasn’t answered yet")
                    return
                }
            }
        }
        Task {
            do {
                let d = try await TVBridge.post("player-seek-to", ["ms": 0], timeout: 60)
                if let ms = ((try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["position"] as? NSNumber)?.doubleValue, !seen.there { q.adopt(ms, for: s) }
            } catch where !seen.there {
                q.letGo(pressed)
                Haptic.fire(.fail)
                model.say("Couldn’t go back to the start")
            } catch {}
            await model.load()
            q.letGo(pressed)
        }
    }
    // Whether the TV itself has been read back at the start, between the two tasks of a press.
    private final class Seen { var there = false }
}

// What Stremio's catalogue knows of each episode beyond the bridge's list: its own description and its running time,
// and the show's running time for episodes without one. Asked once a show, in the background, and kept.
@MainActor
enum SeriesInfo {
    struct Info { var about: [String: String] = [:], minutes: [String: Int] = [:], show: Int? }
    private static var known: [String: Info] = [:]
    static func cached(_ imdb: String) -> Info? { known[imdb] }
    static func load(_ imdb: String) async -> Info? {
        if let i = known[imdb] { return i }
        guard let d = await TVBridge.data(URL(string: "https://v3-cinemeta.strem.io/meta/series/\(imdb).json"), timeout: 10, cached: true) else { return nil }
        let info = await Task.detached(priority: .utility) { parse(d) }.value
        if let info { known[imdb] = info }
        return info
    }
    // "2h 3min", "123 min", "22": minutes.
    nonisolated static func minutes(_ t: Any?) -> Int? {
        if let n = t as? NSNumber { return n.intValue > 0 ? n.intValue : nil }
        guard let t = t as? String else { return nil }
        func number(before unit: String) -> Int {
            guard let r = t.range(of: "\\d+\\s*" + unit, options: .regularExpression) else { return 0 }
            return Int(t[r].prefix { $0.isNumber }) ?? 0
        }
        let h = number(before: "h"), m = number(before: "min")
        if h + m > 0 { return h * 60 + m }
        return Int(t.trimmingCharacters(in: .whitespaces)).flatMap { $0 > 0 ? $0 : nil }
    }
    nonisolated private static func parse(_ d: Data) -> Info? {
        guard let meta = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["meta"] as? [String: Any] else { return nil }
        var info = Info(show: minutes(meta["runtime"]))
        for v in (meta["videos"] as? [[String: Any]]) ?? [] {
            guard let id = v["id"] as? String else { continue }
            if let o = (v["overview"] as? String) ?? (v["description"] as? String), !o.isEmpty { info.about[id] = o }
            if let m = minutes(v["runtime"]) { info.minutes[id] = m }
        }
        return info
    }
}

extension StremioEpisode {
    // Its own name, without the "Episode 2" a catalogue puts in front of it or in place of one (gate 276).
    var ownName: String? { Wording.episodeName(name, number: episode) }
}

// MARK: - Seasons as a pivot (Richard, 2026-11-14: "swiping between seasons a la zune")
// How far a finger has pulled the episode list sideways, shared so the headers slide along in step with the rows even where
// the headers are held apart from them (the sheet over the Remote).
@Observable @MainActor final class SeasonSwipe {
    static let shared = SeasonSwipe()
    var dx: CGFloat = 0
    // The last moment a finger was pulling sideways: a row lifted at the end of that pull is the pull's, never a tap (a button
    // fires on any release inside it, however far the finger travelled).
    var pulledAt = Date.distantPast
    // The width of the column the rows are in, so a landing can carry the pull across to the new season without a jump.
    var width: CGFloat = 0
    // The season has just changed (unanimated): the pull's distance is rebased onto the new one, so headers and rows stay
    // exactly where they were and then glide home together.
    func land(forward: Bool) { dx += forward ? width : -width }
    var justPulled: Bool { Date().timeIntervalSince(pulledAt) < 0.45 }
}
// The season headers as a Zune pivot: the one he's on large and bright in the middle, the seasons either side of it
// peeking in at the edges, dimmed and cut by the edge on purpose. A tap on one moves there; swiping the episodes moves
// them along (SeasonSwipeRows). Each landing is a tick.
struct SeasonPivot: View {
    let seasons: [Int]
    @Binding var selected: Int
    // The big title's size; the sheet's header, under a show name, is smaller so it never outranks it.
    var size: CGFloat = 30
    var swipe = SeasonSwipe.shared
    @State private var widths: [Int: CGFloat] = [:]
    @State private var span: CGFloat = 0
    static func name(_ s: Int) -> String { s == 0 ? "Specials" : "Season \(s)" }
    static func move(_ seasons: [Int], _ selected: Binding<Int>, to s: Int) {
        guard s != selected.wrappedValue, seasons.contains(s) else { return }
        Haptic.fire(.tick)
        let from = seasons.firstIndex(of: selected.wrappedValue) ?? 0, to = seasons.firstIndex(of: s) ?? 0
        // The season changes in one quiet step with the pull carried over, then everything glides home in the next.
        var q = Transaction(); q.disablesAnimations = true
        withTransaction(q) { selected.wrappedValue = s; SeasonSwipe.shared.land(forward: to > from) }
        Task { @MainActor in withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { SeasonSwipe.shared.dx = 0 } }
    }
    private let gap: CGFloat = 18, small: CGFloat = 0.62
    private var height: CGFloat { size * 1.5 }
    private func width(_ i: Int) -> CGFloat { (widths[seasons[i]] ?? size * 3.2) }
    // Each title's middle and size with season `k` chosen: it in the middle at full size, the one either side with its
    // middle near the edge (the edge cuts about a fifth of it), the rest beyond at the small size's own spacing.
    private func layout(_ k: Int) -> [(x: CGFloat, scale: CGFloat)] {
        seasons.indices.map { i in
            if i == k { return (span / 2, 1) }
            var x = span / 2
            let step = i > k ? 1 : -1
            var j = k
            while j != i {
                let n = j + step
                let near = abs(n - k) == 1
                let a = j == k ? width(j) : width(j) * small, bw = width(n) * small
                // The near one at its natural spacing, whole, never pushed out to be cut by the edge (12-16 reviews, and the
                // 12-11 gate: "Seas…" cut mid-word read as broken). Further ones go past the edge whole and fade.
                let d = (a + bw) / 2 + gap
                _ = near
                x += CGFloat(step) * d
                j = n
            }
            return (x, small)
        }
    }
    var body: some View {
        let k = seasons.firstIndex(of: selected) ?? 0
        let f = span > 0 ? max(-1, min(1, -swipe.dx / span)) : 0
        let n = f > 0 ? k + 1 : k - 1
        let t = seasons.indices.contains(n) ? abs(f) : 0
        let here = layout(k), there = seasons.indices.contains(n) ? layout(n) : here
        ZStack {
            ForEach(Array(seasons.enumerated()), id: \.element) { i, s in
                let x = here[i].x + (there[i].x - here[i].x) * t
                let sc = here[i].scale + (there[i].scale - here[i].scale) * t
                let lit = (sc - small) / (1 - small)
                // Only a name that fits whole is shown (r1 episodes shot: a third season still came in cut as "Seasc").
                let w = (widths[s] ?? size * 3.2) * sc
                let whole = span <= 0 || (x - w / 2 >= -1 && x + w / 2 <= span + 1)
                Text(Self.name(s)).font(.system(size: size, weight: .bold)).lineLimit(1).fixedSize()
                    .foregroundStyle(.white.opacity((0.38 + 0.62 * lit) * (whole ? 1 : 0)))
                    .scaleEffect(sc)
                    .background(GeometryReader { g in Color.clear.onAppear { widths[s] = g.size.width }.onChange(of: g.size.width) { _, w in widths[s] = w } })
                    .padding(.vertical, 12).contentShape(Rectangle())
                    .position(x: x, y: height / 2)
                    .accessibilityElement().accessibilityLabel(Self.name(s))
                    .accessibilityAddTraits(i == k ? [.isButton, .isSelected, .isHeader] : .isButton)
                    .onTapGesture { Self.move(seasons, $selected, to: s) }
            }
        }
        .frame(maxWidth: .infinity).frame(height: max(height, 44))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { span = $0 }
        // The edge fades the peeking titles out instead of cutting a letter square.
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.06), .init(color: .black, location: 0.94), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Seasons")
    }
}
// One touch, one owner (brief 8.2, Richard 2026-11-20: "it cant tell if im trying to scroll horizontally or down"). The
// episode rows are never dragged: any pull on them is the page's scroll, whatever its angle. Seasons change on the header
// strip alone: a pull there within 30 degrees of level, judged once in its first 10 pt and held until the finger lifts, or a
// tap on a neighbour's name. The rows only follow the header's change (`swipe.dx`).
struct SeasonSwipeRows: ViewModifier {
    let seasons: [Int]
    @Binding var season: Int
    // Where the rows ride the header's pull themselves; the phone picker's list stays put.
    var moves = true
    // The header strip: the one place that takes the sideways pull.
    var header = false
    var swipe = SeasonSwipe.shared
    func body(content: Content) -> some View {
        if header {
            #if canImport(UIKit)
            content.contentShape(Rectangle()).gesture(SidewaysPull(changed: { pulled($0) }, ended: { let_go($0, $1) }))
            #else
            content
            #endif
        } else {
            content
                .offset(x: moves ? swipe.dx : 0)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if moves { swipe.width = $0 } }
        }
    }
    func pulled(_ dx: CGFloat) {
        guard seasons.count > 1 else { return }
        swipe.pulledAt = Date()
        let k = seasons.firstIndex(of: season) ?? 0
        // Past either end, it gives, but only a little.
        let blocked = (dx > 0 && k == 0) || (dx < 0 && k == seasons.count - 1)
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { swipe.dx = blocked ? dx * 0.5 : dx }
    }
    func let_go(_ dx: CGFloat, _ vx: CGFloat) {
        swipe.pulledAt = Date()
        let k = seasons.firstIndex(of: season) ?? 0
        let far = abs(dx + vx * 0.2) > 90 || abs(dx) > 45
        let to = dx < 0 ? k + 1 : k - 1
        if far, seasons.count > 1, seasons.indices.contains(to) { SeasonPivot.move(seasons, $season, to: seasons[to]) }
        else { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { swipe.dx = 0 } }
    }
}
#if canImport(UIKit)
// A pan that is sideways or nothing: at 10 pt of travel it either is within 30 degrees of level, and owns the touch until
// it lifts, or it fails for good and the scroll views around it (which wait on it, and only on it) have the touch. Never
// both. Each decision is a line in the hand's log: travel, angle, owner.
final class SidewaysPan: UIPanGestureRecognizer {
    private var start: CGPoint?
    private var decided = false
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if start == nil { start = touches.first?.location(in: nil); decided = false }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if !decided {
            guard let s = start, let p = touches.first?.location(in: nil) else { return }
            let dx = p.x - s.x, dy = p.y - s.y, travel = hypot(dx, dy)
            guard travel >= 10 else { return }
            decided = true
            let angle = atan2(abs(dy), abs(dx)) * 180 / .pi
            let sideways = angle <= 30
            Task { @MainActor in HandLog.note(String(format: "touch travel=%.1f angle=%.0f owner=%@", travel, angle, sideways ? "season" : "scroll")) }
            if !sideways { state = .failed; return }
        }
        super.touchesMoved(touches, with: event)
    }
    override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool { other is UIPanGestureRecognizer && other.view is UIScrollView }
    override func reset() { super.reset(); start = nil; decided = false }
}
struct SidewaysPull: UIGestureRecognizerRepresentable {
    let changed: (CGFloat) -> Void
    let ended: (CGFloat, CGFloat) -> Void
    func makeUIGestureRecognizer(context: Context) -> SidewaysPan { let g = SidewaysPan(); g.maximumNumberOfTouches = 1; return g }
    func handleUIGestureRecognizerAction(_ g: SidewaysPan, context: Context) {
        let dx = g.translation(in: nil).x
        switch g.state {
        case .began, .changed: changed(dx)
        case .ended: ended(dx, g.velocity(in: nil).x)
        case .cancelled, .failed: ended(0, 0)
        default: break
        }
    }
}
#endif
final class AxisBox { var sideways: Bool? }

// An episode's row, held anywhere on it, lifts its own still (the very picture in the row, 16:9, from where it sits) and
// throws it to the TV: the stream he'd most likely pick, as a shelf's card sends. The rest of the row stays; the tap
// stays as it was. (It lifted a poster made for the hand, another picture in another shape: Richard, 2026-11-14.)
struct EpisodeFlick: ViewModifier {
    let item: MediaItem?
    // The still: its address and how wide the row draws it, 8 pt in from the row's leading edge, centred on its height.
    var still = ""
    var width: CGFloat = 112
    // Where the still sits in the row when it isn't 8 pt in and centred (the title page's rows: 10 pt in, 10 pt down).
    var lead: CGFloat = 8
    var top: CGFloat? = nil
    var onThrow: (() -> Void)?
    var onTap: (() -> Void)?
    // The build's films: a row that isn't the one playing says where its still is, for a real finger to land on it.
    var reports = false
    @State private var place = FrameBox()
    static func stillRect(_ row: CGRect?, _ width: CGFloat, lead: CGFloat = 8, top: CGFloat? = nil) -> CGRect {
        guard let r = row else { return .zero }
        let h = width * 9 / 16
        return CGRect(x: r.minX + lead, y: top.map { r.minY + $0 } ?? r.midY - h / 2, width: width, height: h)
    }
    func body(content: Content) -> some View {
        if let item {
            content.measured(place)
                .modifier(ShelfFlick(item: item, source: .stremio, width: width, rect: { [place, lead, top] in Self.stillRect(place.rect, width, lead: lead, top: top) },
                                     onThrow: onThrow, onTap: onTap, still: still))
                .task { await report() }
        } else { content }
    }
    @MainActor static var reported = false
    func report() async {
        #if canImport(UIKit)
        guard reports, UserDefaults.standard.string(forKey: "pose") == "episodes" else { return }
        var last = CGRect.zero
        for _ in 0..<60 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if Task.isCancelled || Self.reported { return }
            guard EpisodesPanel.shared.open, let screen = (UIApplication.shared.connectedScenes.first { $0 is UIWindowScene } as? UIWindowScene)?.screen.bounds,
                  screen.width > 0 else { continue }
            let r = Self.stillRect(place.rect, width)
            defer { last = r }
            guard r == last, r.width > 0 else { continue }
            let x = r.midX / screen.width, y = r.midY / screen.height
            guard y > 0.35, y < 0.8 else { continue }
            Self.reported = true
            _ = await TVBridge.data(TVBridge.url(String(format: "/api/tv/applied?what=eprow&x=%.3f&y=%.3f&w=%.0f&h=%.0f", x, y, r.width, r.height)), timeout: 3)
            return
        }
        #endif
    }
}

// An episode's row, the same wherever it is: its still, its number and name whole, then whether it is on, next or watched and
// how long it runs, then what it is about in the room that is left. One height, so a list rests on whole rows.
struct EpisodeFace: View {
    let episode: StremioEpisode
    let showArt: String
    // The id of what is lifted from this row: in the hand or in the air, the still is gone from it. It is the one picture.
    let hand: String
    var on = false
    var label: String?
    var seen = false
    var progress: Double?
    var minutes: Int?
    var about: String?
    static let still: CGFloat = 116, inset: CGFloat = 10, height: CGFloat = 104
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            HiddenInHand(id: hand) {
                Art(url: URL(string: episode.thumb.isEmpty ? showArt : episode.thumb)) { $0.resizable().scaledToFill() } placeholder: { StillWait(show: showArt) }
            }
                .frame(width: Self.still, height: (Self.still * 9 / 16).rounded())
                // How far into it he is, as on Stremio's own cards. The still's width is fixed, so no reader.
                .overlay(alignment: .bottomLeading) {
                    if let p = progress, p > 0 {
                        ZStack(alignment: .leading) { Color.white.opacity(0.25); TVLook.accent.frame(width: Self.still * min(p, 1)) }.frame(height: 3)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(episode.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).multilineTextAlignment(.leading)
                    .lineLimit(2).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true)
                if label != nil || seen || minutes != nil {
                    HStack(spacing: 6) {
                        if let label {
                            Text(label).font(.system(size: 12, weight: .bold)).padding(.horizontal, 7).padding(.vertical, 1)
                                .background(label == "Up next" ? AnyShapeStyle(.white.opacity(0.2)) : AnyShapeStyle(TVLook.accent), in: Capsule())
                                .foregroundStyle(label == "Up next" ? .white : .black)
                        }
                        if let minutes { Text("\(minutes) min") }
                        if seen { Label("Watched", systemImage: "checkmark.circle.fill").labelStyle(.titleAndIcon) }
                    }
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(TVLook.grey).lineLimit(1).fixedSize()
                }
                if let about, !about.isEmpty {
                    Text(about).font(.system(size: 14)).foregroundStyle(TVLook.grey).lineLimit(2).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(Self.inset)
        .frame(height: Self.height, alignment: .top)
        .background(on ? AnyShapeStyle(TVLook.accent.opacity(0.16)) : AnyShapeStyle(Color.clear), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay { if on { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(TVLook.accent.opacity(0.7), lineWidth: 1.5) } }
        .contentShape(Rectangle())
    }
}
// One episode list for everywhere a show is picked from: the series page, and over the Remote and Playing while it's on.
// Seasons as numbers after the word, then the episodes: a still, its number and name, how long it runs, a tick once
// watched, and the bar of how far in on the one he's on. The list scrolls itself to that one.
struct EpisodePicker: View {
    let episodes: [StremioEpisode]
    @Binding var season: Int
    // The one he's on, what to call it ("Resume", "Up next", "Playing"), and how far into it.
    let current: String?
    let currentLabel: String
    // The show's cover, where a still is yet to come or there is none.
    var showArt = ""
    var progress: Double?
    // The one after it, marked "Up next", while one is playing.
    var after: String? = nil
    var info: SeriesInfo.Info?
    // The row that's on its way to the TV, with the light running round it.
    var busy: String?
    let choose: (StremioEpisode) -> Void
    // Every row lifts and throws to the TV like a shelf's card: what it sends, and, on the flick page itself, the page's
    // own throw for it.
    var flickItem: ((StremioEpisode) -> MediaItem)? = nil
    var onThrow: ((StremioEpisode) -> Void)? = nil
    // The season chips and the rows, or one of them, for a list whose chips stay put over its scrolling rows.
    enum Part { case all, header, rows }
    var part = Part.all
    var seasons: [Int] { Array(Set(episodes.map(\.season))).sorted() }
    func watched(_ e: StremioEpisode) -> Bool { !(e.id == current && currentLabel == "Playing") && WatchedMarks.shared.seen(e) }
    var header: some View {
        // One season has nothing to swipe to: its name stands alone, still large.
        SeasonPivot(seasons: seasons, selected: $season, size: part == .header ? 20 : 30)
            .modifier(SeasonSwipeRows(seasons: seasons, season: $season, header: true))
    }
    func row(_ e: StremioEpisode) -> some View {
        let on = e.id == current
        return Button { guard !SeasonSwipe.shared.justPulled, Date().timeIntervalSince(ShelfHand.shared.handledAt) >= 0.35 else { return }; choose(e) } label: {
            EpisodeFace(episode: e, showArt: showArt, hand: flickItem?(e).id ?? "", on: on, label: on ? currentLabel : e.id == after ? "Up next" : nil,
                        seen: watched(e), progress: on ? progress : nil, minutes: info?.minutes[e.id] ?? e.runtime ?? info?.show, about: info?.about[e.id] ?? e.overview)
                .overlay { if busy == e.id { LoadingRing(radius: 14) } }
        }
        // The press asks for its streams, so the list is on its way before the tap lands.
        .buttonStyle(PressCard(onPress: { StreamCache.shared.prefetch(episode: e.id) }, lifts: true))
        .disabled(busy != nil)
        .modifier(EpisodeFlick(item: flickItem?(e), still: e.thumb, width: EpisodeFace.still, lead: EpisodeFace.inset, top: EpisodeFace.inset, onThrow: onThrow.map { f in { f(e) } }, onTap: { choose(e) }, reports: !on))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if part != .rows { header.padding(.bottom, part == .all ? 2 : 0) }
            if part != .header {
                VStack(alignment: .leading, spacing: 0) { ForEach(episodes.filter { $0.season == season }) { e in row(e).id(e.id) } }
                    .modifier(SeasonSwipeRows(seasons: seasons, season: $season))
            }
        }
        // The episode the list rests on, still the same a second later: its link is resolved on the TV, so picking it
        // finds it answering rather than paying the cold 7 to 13 s.
        .task(id: restsOn) {
            guard part != .header, let id = restsOn, let imdb = id.split(separator: ":").first, imdb.hasPrefix("tt") else { return }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if !Task.isCancelled { Warm.ask(type: "series", imdb: String(imdb), video: id) }
        }
    }
    // The one he'd pick from here: the episode he's on, or the one after it while that one plays.
    var restsOn: String? { currentLabel == "Playing" ? after : current }
}

// Something on its way: a light running round the card's whole rounded edge (Richard, 2026-11-05: "the loading like
// light bar should go all around the card"). One stroke along the edge itself, its stretch moving round; nothing else
// redraws, and nothing is measured.
struct LoadingRing: View {
    var radius: CGFloat
    var tint = TVLook.accent
    @Environment(\.accessibilityReduceMotion) private var still
    // 1.4 s a lap, set by one clock: each ring starts where the reference clock has every ring in its lap, then runs at the
    // same rate, so the flick's TV handing its light to the Remote's picture is one unbroken light, never one that stops
    // and starts again at the left (r21). The lap is the shape's own animation, drawn by the render loop: a TimelineView per
    // ring rebuilt every ring's view 60 times a second, and a shadow per ring was an offscreen pass each frame (review of
    // dfd490e, speed 1).
    static let lap = 1.4
    static func phaseNow() -> CGFloat { CGFloat(Date().timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: lap) / lap) }
    @State private var phase: CGFloat = LoadingRing.phaseNow()
    @State private var running = false
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 2)
            // Its glow, a wider faint stroke under it rather than a blur.
            RunningEdge(radius: radius, phase: still ? 0.1 : phase)
                .stroke(tint.opacity(0.28), style: StrokeStyle(lineWidth: 7, lineCap: .round))
            RunningEdge(radius: radius, phase: still ? 0.1 : phase)
                .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }
        // Only the lap itself takes this animation, and only the once it's set going.
        .animation(running ? .linear(duration: Self.lap).repeatForever(autoreverses: false) : nil, value: phase)
        .onAppear {
            guard !still, !running else { return }
            let from = Self.phaseNow()
            var quiet = Transaction(); quiet.disablesAnimations = true
            withTransaction(quiet) { phase = from }
            running = true
            // A tick on, so the start isn't swallowed by the frame the ring arrives in.
            Task { @MainActor in phase = from + 1 }
        }
        .allowsHitTesting(false)
        .accessibilityLabel("Loading")
    }
}
// The one line under the Remote's picture while a start runs: what the TV is doing, in his terms. Two lines on a plain
// start ("Sending to the TV…", then "Loading the stream…"), never the name of the app doing the work, and a second try's
// reason held until that try's player is up, so it can be read. "Still" counts from the step, not from the send.
enum StartingWords {
    // 12-15 (gates A and B on 7893778): the lip and a title card's chip say the step in a word or two, so it fits a folded
    // card (~187 pt) and one lip line whole, and never goes backwards: from the player on it is "Loading…" until the TV's
    // own word, never a bare "Playing" and never "Starting…" again. No time-based line here ("Still loading…" is the
    // Remote's, which redraws every second).
    static func short(_ s: TVModel.Starting) -> String {
        switch s.phase {
        case nil: return "Sending…"
        case "waking": return "Waking the TV…"
        // No word from the Mac yet, and the send is being tried again (startStream's watch).
        case "reaching": return "Reaching the TV…"
        // A plain send the Mac has passed on, until the TV's own reading shows it playing.
        case "passed": return "Sent to the TV"
        case "player", "playing": return "Loading…"
        default:
            switch s.tryKind {
            case "retry": return "Trying the next…"  // fits a folded card (~187 pt); "Trying another stream…" ran to its edges
            case "again": return "Trying again…"
            case "covered": return "Starting again…"
            default: return "Sending…"
            }
        }
    }
    static func line(_ s: TVModel.Starting, now: Date) -> String {
        let inStep = now.timeIntervalSince(s.phaseAt)
        switch s.phase {
        case "waking": return "Waking the TV…"
        case "reaching": return "Reaching the TV…"
        case "passed": return "Sent to the TV"
        case "player":
            if inStep >= 8 { return "Still loading…" }
            return s.tryKind == "retry" ? "Loading the next stream…" : "Loading the stream…"
        case "playing": return "Playing"
        default:
            switch s.tryKind {
            case "retry": return "That stream didn’t start. Trying the next…"
            case "again": return "Trying that stream again…"
            case "covered": return "Something else came up on the TV. Starting again…"
            default: return "Sending to the TV…"
            }
        }
    }
}
// A start's word held long enough to be read (1.5 s, the readable-step rule) before the next replaces it: "Sending…" was
// on the card for 0.6-0.8 s and the lip's "Starting…" for 0.4 s (gates A and B, 12-15). Counted from when the word is
// first on screen (the card comes back from the lip a while after the send), so a word that arrives while another is
// still young waits its turn; the newest waiting word wins. The start's end ("Playing on the TV", a failure) is not
// routed through here, so the truth is never held back.
struct HeldWord<Content: View>: View {
    let word: String
    // One clock per start and place ("card s0 Heat", "lip s0"): the card's chip is built twice (ViewThatFits) and comes back
    // at the landing, so a hold kept in the view's own state restarted or was lost (designer, r0: "Starting…" 0.3 s).
    var key: String
    var hold: TimeInterval = 1.5
    // A word for a step that runs long ("Still loading…" 8 s into the player's step), so a slow start is never one word
    // for ten seconds (12-16 first-time user review).
    var later: (since: Date, after: TimeInterval, word: String)? = nil
    // Off once its words are settled (the title page's "Playing on the TV"): its clock no longer wakes the chip four times a
    // second for nothing (gate B on r28, code review 2).
    var live = true
    // Another place's word for the same start (its key), and from when it counts: said here as it stands there. Each held its
    // own words from when it was first drawn, so the card and the lip said two things for up to 1.4 s (gate A on r34).
    var follows: (key: String, since: Date)? = nil
    @ViewBuilder let content: (String) -> Content
    var body: some View {
        TimelineView(.periodic(from: .now, by: live ? 0.25 : 3600)) { ctx in
            let w = later.map { ctx.date.timeIntervalSince($0.since) >= $0.after ? $0.word : word } ?? word
            if w == word, let f = follows, let there = WordHolds.shared.showing(f.key, since: f.since) { content(WordHolds.shared.word(there, key: key, hold: 0, now: ctx.date)) }
            else { content(WordHolds.shared.word(w, key: key, hold: hold, now: ctx.date)) }
        }
    }
}
@MainActor final class WordHolds {
    static let shared = WordHolds()
    private var shown: [String: (word: String, since: Date)] = [:]
    func showing(_ key: String, since d: Date) -> String? { shown[key].flatMap { $0.since >= d ? $0.word : nil } }
    func word(_ w: String, key: String, hold: TimeInterval, now: Date) -> String {
        if let s = shown[key] {
            if s.word == w { return w }
            if hold > 0, now.timeIntervalSince(s.since) < hold { return s.word }
        }
        if shown.count > 40 { shown = shown.filter { now.timeIntervalSince($0.value.since) < 60 } }
        shown[key] = (w, now)
        return w
    }
}
// A quarter of a rounded edge, starting a given way round it, carried on over the start when it runs past the end.
struct RunningEdge: Shape {
    var radius: CGFloat
    var phase: CGFloat
    var length: CGFloat = 0.24
    var animatableData: CGFloat { get { phase } set { phase = newValue } }
    func path(in rect: CGRect) -> Path {
        let edge = RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect.insetBy(dx: 1.25, dy: 1.25))
        let from = phase.truncatingRemainder(dividingBy: 1), to = from + length
        var p = edge.trimmedPath(from: from, to: min(to, 1))
        if to > 1 { p.addPath(edge.trimmedPath(from: 0, to: to - 1)) }
        return p
    }
}

// Beside the Remote's name while a show plays: which episode it is, and the way to the rest of them, one tap (Richard,
// 2026-11-05: "there should be an episode picker in the interface i just showed"). It was a line of its own under the
// picture, and the place kept for it was an empty band across the Remote whenever anything else was on (Richard,
// 2026-11-29: "looks retarded"). While an episode's start is under way it names that episode, dimmed, from the start's own
// line, never the one still reported from before it.
struct EpisodesKey: View {
    @Environment(TVModel.self) var model
    @ObservedObject private var nextUp = NextUp.shared
    // Not observed: open upright this key rides in the system's top bar, and each change of the panel (built, opened, its
    // count of openings) redrew the bar's item in the turn the panel's move should have started (gate A on r9, E).
    private var panel: EpisodesPanel { EpisodesPanel.shared }
    struct Which: Equatable { var short: String, line: String, live: Bool }
    var which: Which? {
        // One that has failed starts nothing: the key is again that of what's on.
        if let st = model.starting, !st.played, !st.failed {
            guard let line = st.line, line.hasPrefix("S") else { return nil }
            return Which(short: Self.short(line), line: line, live: false)
        }
        // Lit from the kept status too, on opening (gate B on r2: dimmed for 3.5 s while the episode played); the panel
        // shows its waiting rows until the show is looked up.
        if model.videoIsCurrent, let s = model.status?.session, s.pkg == "com.stremio.one", let line = s.episodeLine {
            return Which(short: Self.short(line), line: line, live: true)
        }
        return nil
    }
    // "S1 E2" from "S1 E2 · Episode Two".
    static func short(_ line: String) -> String { String(line.prefix { $0 != "·" }).trimmingCharacters(in: .whitespaces) }
    var body: some View {
        // Always in its place: lit with a show on, dimmed otherwise.
        ZStack {
            if let w = which {
                Button { model.tick(); panel.show() } label: {
                    // The glyph alone: the picture under it already says "S1 E2 · Episode Two", and with the words the
                    // folded page's name was cut to "Rem…" (gate on 0171f3b).
                    Image(systemName: "list.bullet.rectangle.portrait").foregroundStyle(w.live ? TVLook.accent : .secondary)
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.12), in: Circle())
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .allowsHitTesting(w.live)
                .accessibilityLabel(w.live ? "Episodes, \(w.line)" : "Starting \(w.line)")
                .transition(.opacity)
            } else {
                // Nothing episodic on: the key stays in its place, dimmed, so the keys beside it never shift (12-16 first-time
                // user review: every key moved one slot when a show came on).
                Image(systemName: "list.bullet.rectangle.portrait").foregroundStyle(.secondary)
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.12), in: Circle())
                    .opacity(0.35)
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
        }
        // On the turn's curve, with the picture and its words: on a 0.2 s ease-out it dimmed a frame ahead of them (gate A on
        // r14, A: episode to film, folded 24.200 s).
        .settledAnimation(PictureTurn.curve, value: which, evenQuiet: true)
    }
}

// The show on the TV, its episodes, the one playing marked and in view and the next marked up next. A pick goes to the
// TV the way the next-episode key does; the one already playing is never sent again. Inside whatever scrolls it.
struct ShowEpisodes: View {
    @Environment(TVModel.self) var model
    @ObservedObject private var nextUp = NextUp.shared
    var titled = false
    // Brought into view on its own only where the list is all that scrolls (the sheet, the open right pane). Inside a page
    // that also holds the film, scrolling to it took the whole page down and cut the picture off (r17).
    var bringsIntoView = true
    // The show's name and the season chips held at the top, only the rows scrolling under them (the sheet over the Remote):
    // scrolled to the episode playing, the name and the chips had gone off the top, and the grabber sat over a cut row
    // (review of dfd490e, tv-episodes).
    var pinsHeader = false
    var picked: () -> Void = {}
    // Counts the panel's openings: each puts the list at the episode playing, at once, before the panel moves up.
    var revealed = 0
    @State private var meta: StremioMeta?
    @State private var info: SeriesInfo.Info?
    @State private var season = 0
    @State private var busy: String?
    // Laid out with the episodes already known from its first frame (they are, once the show on has been looked up):
    // five grey rows for 0.65 s and then a crossfade to rows of other heights read double (gate A on r7, ep-arr 13.67 s).
    private let hadMeta: Bool
    init(titled: Bool = false, bringsIntoView: Bool = true, pinsHeader: Bool = false, picked: @escaping () -> Void = {}, revealed: Int = 0) {
        self.titled = titled; self.bringsIntoView = bringsIntoView; self.pinsHeader = pinsHeader; self.picked = picked; self.revealed = revealed
        let s = NextUp.shared.series
        let m = s.flatMap { NextUp.cached($0.imdb) }
        _meta = State(initialValue: m)
        _info = State(initialValue: s.flatMap { SeriesInfo.cached($0.imdb) })
        _season = State(initialValue: m.flatMap { m in m.episodes.first { $0.id == s?.current }?.season ?? m.episodes.first?.season } ?? 0)
        hadMeta = m != nil
    }
    func picker(_ meta: StremioMeta, _ s: NextUp.Series, _ part: EpisodePicker.Part) -> some View {
        EpisodePicker(episodes: meta.episodes, season: $season, current: s.current, currentLabel: "Playing", showArt: s.art,
                      after: nextUp.next?.stremioRef?.video, info: info, busy: busy, choose: { e in
            guard e.id != s.current else { picked(); return }
            // A tap opens the episode as its card, with its streams; only a flick plays (R-TV-05, 11-07: "when in remite
            // if i pick new content its always flicked"; the lead's ruling 12-23). Its still stays the thing to throw.
            busy = e.id
            PicLog.note("row tapped S\(e.season) E\(e.episode)")
            model.flick(FlickTarget(item: NextUp.item(s, e), source: .stremio, ready: true, chosen: true))
            Task { try? await Task.sleep(nanoseconds: 250_000_000); busy = nil; picked() }
        }, flickItem: { NextUp.item(s, $0) }, part: part)
    }
    @ViewBuilder var title: some View {
        // The show's name from the TV's own line while it is still being looked up, so the name is there from the first
        // frame (gate A on r8: the panel came with no name, and the name arrived 0.6 s later).
        if titled, let name = nextUp.series?.title ?? model.status?.session?.showName, !name.isEmpty {
            Text(name).font(.title2.weight(.bold)).lineLimit(2).padding(.trailing, pinsHeader ? 56 : 0)
        }
    }
    @ViewBuilder func rows(_ part: EpisodePicker.Part) -> some View {
        if let meta, let s = nextUp.series { picker(meta, s, part) }
        else if pinsHeader {
            // Over the Remote, never grey rows that real rows of other heights then crossfade over (gate A on r8: rows drawn
            // double). The episodes are kept from the last launch (NextUp.keep), so this is only the very first time a show
            // is looked up: one quiet line where the rows will be.
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Finding episodes…").font(.subheadline).foregroundStyle(.secondary) }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
        }
        else { ForEach(0..<5, id: \.self) { i in PlaceholderRow(delay: Double(i) * 0.12, thumb: true) } }
    }
    var body: some View {
        ScrollViewReader { proxy in
            Group {
                if pinsHeader {
                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 12) {
                            // The name's row reaches past the foot of the panel's Close (12 pt down, about 50 tall), so the
                            // season strip starts under the disc and its peeking next season is never behind it (gate
                            // 2026-11-29: "Seaso" under Close).
                            title.frame(minHeight: 50, alignment: .leading)
                            if let meta, let s = nextUp.series { picker(meta, s, .header) }
                        }
                        .padding(.horizontal, 20).padding(.bottom, 12)
                        ScrollView {
                            VStack(alignment: .leading, spacing: 10) { rows(.rows) }
                                .padding(.horizontal, 20).padding(.bottom, 20)
                        }
                        .contentMargins(.top, 4, for: .scrollContent)
                        // The rows fade under the chips rather than being cut at a hard edge.
                        .mask {
                            VStack(spacing: 0) {
                                // Deep enough that a row half under the season strip reads as going under it, never cut flat
                                // (gate A on r9, note: episodes-sideways).
                                LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom).frame(height: 26)
                                Color.black
                                LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 14)
                            }
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        title
                        rows(.all)
                    }
                }
            }
            // The episodes fade in over their waiting rows, which they replace in place, rather than cutting in (the
            // 2026-11-10 motion pass).
            .settledAnimation(.easeOut(duration: 0.25), value: meta == nil)
            // Known from the start: in place at the episode playing before it's seen, with no scroll after.
            .onAppear { if hadMeta, bringsIntoView, let s = nextUp.series { proxy.scrollTo(s.current, anchor: .center) } }
            .onChange(of: revealed) { _, _ in if bringsIntoView, let s = nextUp.series { proxy.scrollTo(s.current, anchor: .center) } }
            .task(id: nextUp.series) {
                guard let s = nextUp.series else { return }
                info = SeriesInfo.cached(s.imdb)
                guard let m = await NextUp.meta(s.imdb) else { return }
                season = m.episodes.first { $0.id == s.current }?.season ?? m.episodes.first?.season ?? 0
                meta = m
                if bringsIntoView, !hadMeta {
                    try? await Task.sleep(nanoseconds: 60_000_000)
                    // Unseen (the panel waits under the foot), it is put there at once; seen, it moves there.
                    if EpisodesPanel.shared.open { withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(s.current, anchor: .center) } }
                    else { proxy.scrollTo(s.current, anchor: .center) }
                }
                if info == nil { let i = await SeriesInfo.load(s.imdb); withAnimation(.easeOut(duration: 0.25)) { info = i } }
            }
        }
    }
}
// The episodes over the Remote: a real surface of the Remote's own page, not a popover. Open flat it takes the whole left
// column, upright and folded nearly the whole page. It lives in the Remote's layout so a row lifted off it can be thrown
// to the TV (the shelves' flick); the close key is its own.
@MainActor
final class EpisodesPanel: ObservableObject {
    static let shared = EpisodesPanel()
    @Published private(set) var open = false
    // The panel is built once, early, and then only moved: it waits laid out under the Remote's foot (clipped there),
    // and opening it is one offset on one spring. Built at the tap, it was laid out, its glass drawn and its rows made
    // in the same turn that should have started the move: 0.63 s with nothing drawn and then the panel fully in place,
    // open folded, and a half-dissolve held for 1.4 s open upright (gate A on r8, E). Never taken down by a reading.
    @Published var built = false
    // Drawn once, in place and all but invisible, before it first waits under the foot: open upright its first frames in
    // view were the first time its glass, material and stills were drawn at all, and the slide stalled 0.17 s after its
    // first frame, then jumped 87 % of the way (gate A on r10, E: episodes-upright 12.972 -> 13.145 s). Folded the
    // smaller panel hid the cost.
    @Published var warmed = false
    // Each opening, so the list is put at the episode playing before it is seen, not scrolled in front of him.
    @Published private(set) var opens = 0
    // One spring each way, a real slide up from the foot and back down (gate A on r7: a two-frame dissolve; r8: the
    // opacity in the transition beat the move, and closing left the panel's words ghosted over the pad).
    static let slide = Animation.spring(response: 0.36, dampingFraction: 0.9)
    func show() {
        guard !open else { return }
        Stillness.moved()
        opens += 1
        if !built { built = true }
        if !warmed { var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { warmed = true } }
        // One turn for the list to be placed at the episode playing (and, the first time, for the panel to be laid out
        // where it waits) before the move starts, so the move is the only thing that changes in front of him.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 16_000_000)
            withAnimation(Self.slide) { self.open = true }
        }
    }
    func close() { guard open else { return }; Stillness.moved(); withAnimation(Self.slide) { open = false } }
    // Leaving the Remote: gone at once, no move to watch on a page he has left.
    func closeNow() { if open { open = false } }
}
// What the open panel covers on the Remote (the pad, the transport, the tiles, the keys by the pad): gone under it, read in
// a modifier of its own so the panel's opening redraws these pieces and nothing else of the Remote.
struct UnderEpisodes: ViewModifier {
    @ObservedObject private var panel = EpisodesPanel.shared
    func body(content: Content) -> some View {
        content.opacity(panel.open ? 0 : 1).allowsHitTesting(!panel.open)
    }
}
// Where the panel waits and moves: the Remote's own area (a page's width upright and folded, the left column open flat),
// clipped to it, so it comes up from the foot and goes back down there.
struct EpisodesPanelHost: View {
    @Environment(TVModel.self) private var model
    @ObservedObject private var panel = EpisodesPanel.shared
    @ObservedObject private var nextUp = NextUp.shared
    var body: some View {
        GeometryReader { g in
            // The panel's glass runs on past the Remote's own area to the display's foot and under the side bar, as a sheet's
            // does (Richard, 2026-11-10: "i dont like thats its not edge to edge"; folded it ended in a flat line above the
            // foot with a band of the wall under it and beside it). Only the glass: the name, the seasons and the rows keep
            // the page's width and the safe area, where they were.
            // Open flat the left pane stands 14 pt in from the display's bare edge, which is no safe area: the glass goes on
            // to that edge too, as it does upright, never a card with a strip of the wall at its left (r37, episodes flat).
            let x = g.frame(in: .global).minX
            let reach = EdgeInsets(top: 0, leading: max(g.safeAreaInsets.leading, x > 0 && x <= 40 ? x : 0), bottom: g.safeAreaInsets.bottom, trailing: g.safeAreaInsets.trailing)
            ZStack(alignment: .topLeading) {
            if panel.built {
                EpisodePanel(opens: panel.opens, reach: reach)
                    .frame(width: g.size.width, height: g.size.height)
                    // Waiting, its glass too is under the foot.
                    .offset(y: panel.open || !panel.warmed ? 0 : g.size.height + reach.bottom + 24)
                    // Warming, it is laid out and drawn whole at its full size (its glass, material, rows and stills all
                    // rendered, so the first slide draws nothing for the first time), but shrunk by a render transform into
                    // a speck in the area's bottom corner at 2 %: drawn at 2 % across the Remote, its list showed through as a
                    // ghost over the pad and transport about a second after every episode came on (gate B on r18, B1:
                    // remote-cycle folded 31.458 s, upright 33.345 s). A scale is only a transform: nothing is laid out again
                    // when it goes back to 1, and the layers keep what they drew.
                    .scaleEffect(panel.open || panel.warmed ? 1 : 0.01, anchor: .bottomTrailing)
                    .opacity(panel.open || panel.warmed ? 1 : 0.02)
                    .allowsHitTesting(panel.open)
                    .accessibilityHidden(!panel.open)
            }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            .clipShape(PanelReach(reach: reach))
        }
        .allowsHitTesting(panel.open)
        // The build's films: the panel opened ("-pose episodes"), and opened then closed by its own close ("-pose
        // episodesclose"), 3 s after the key is lit. Here rather than on the key, which rides in the system's top bar open
        // upright: the bar's rebuilds started the key's timer again and opened the panel twice (gate A on r8, ep-u-open).
        .task {
            let pose = UserDefaults.standard.string(forKey: "pose")
            guard pose == "episodes" || pose == "episodesclose" else { return }
            while !Task.isCancelled, !(model.videoIsCurrent && model.status?.session?.episodeLine != nil) { try? await Task.sleep(nanoseconds: 100_000_000) }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            panel.show()
            guard pose == "episodesclose" else { return }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            panel.close()
        }
        // Built a moment after the Remote is, once a show is on (the key beside the name is lit then), so the first tap
        // finds it ready and the Remote's own first frame doesn't pay for it.
        .task(id: nextUp.series?.imdb) {
            guard !panel.built, nextUp.series != nil else { return }
            try? await Task.sleep(nanoseconds: 900_000_000)
            if !Task.isCancelled { panel.built = true }
        }
        // Built, it is drawn as a 2 % speck for a quarter of a second (its stills decoded, its glass drawn, never over the
        // Remote), then put under the foot at once, full size, where it waits.
        .task(id: panel.built) {
            guard panel.built, !panel.warmed else { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !panel.warmed else { return }
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { panel.warmed = true }
        }
    }
}
// The host's own area and, past it, the room the panel's glass takes: sideways under the side bar, down to the display's foot.
private struct PanelReach: Shape {
    var reach: EdgeInsets
    func path(in r: CGRect) -> Path {
        Path(CGRect(x: r.minX - reach.leading, y: r.minY, width: r.width + reach.leading + reach.trailing, height: r.height + reach.bottom))
    }
}
struct EpisodePanel: View {
    @Environment(TVModel.self) var model
    @ObservedObject private var nextUp = NextUp.shared
    // Not observing the panel: its opening changes only the host's offset, so the list isn't made again in the turn the
    // slide starts.
    private var panel: EpisodesPanel { EpisodesPanel.shared }
    let opens: Int
    // How far the glass goes past the panel's own frame: to the display's foot and under the side bar (EpisodesPanelHost).
    var reach = EdgeInsets()
    var body: some View {
        ShowEpisodes(titled: true, pinsHeader: true, picked: { panel.close() }, revealed: opens)
            .frame(maxWidth: 640).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, 18)
            // Edge to edge over the Remote, on the app's glass, not a grey card inset 12 pt (12-16 designer review; the
            // 11-10 rule against inset floating cards folded).
            .background {
                Rectangle().fill(.regularMaterial)
                    .padding(.leading, -reach.leading).padding(.trailing, -reach.trailing).padding(.bottom, -reach.bottom)
            }
            .overlay(alignment: .topTrailing) {
                // The system's own close key (its glyph, its glass, its size), as on a sheet: not one drawn by hand.
                // The close glyph itself, in the system's glass circle (gate B on r2: with no label the role drew the word
                // "Close" squeezed into the circle).
                Button(role: .close) { model.tick(); panel.close() } label: { Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).frame(width: 22, height: 22) }
                    .buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large)
                    .padding(.top, 12).padding(.trailing, 14)
                    .accessibilityLabel("Close episodes")
            }
            // Thrown to the TV, or the show gone: nothing left to pick.
            .onChange(of: model.flicking != nil) { _, on in if on { panel.close() } }
            .onChange(of: nextUp.series == nil) { _, gone in if gone { panel.close() } }
            // No transition and no opacity of its own: it is always there, and the host's offset is the one move.
    }
}

// What's on, when it's a film or a show: the episode's own still (else the poster), the show's name over the episode's,
// what the episode is about, the bar, and the one transport. Stop is a hold on play, as on the Remote.
struct PlayingVideo: View {
    @Environment(TVModel.self) var model
    @ObservedObject private var nextUp = NextUp.shared
    @Environment(\.paneLayout) private var panes
    let session: TVStatus.Session
    let stale: Bool
    let ended: Bool
    @State private var still: String?
    @State private var about: String?
    // The episode's own name from the show's list, when the TV's line has none ("S1 E2" alone) or a placeholder.
    @State private var ownName: (season: Int, episode: Int, name: String)?
    @State private var pictureCap: CGFloat = 300
    var series: NextUp.Series? { session.pkg == "com.stremio.one" ? nextUp.series : nil }
    var body: some View {
        let name = session.showName
        // An episode: which one in the small line over the title ("Sample Series · S1 E2"), and the episode's own name as
        // the title, whole (up to three lines, never cut: r26), as its row names it. With no name of its own, the show's
        // name is the title and "S1 E2" the line over it (gate 276: the hero said "Episode 2", its row "Episode 2: The
        // One…"; then, joined into one title, the name was cut to "…Long We…").
        let se = session.seasonEpisode
        let own: String? = {
            guard session.episodeLine != nil, let se else { return nil }
            // Only the name of this very episode: a moment after a change, the list may still be the last one's.
            if let o = ownName, o.season == se.season, o.episode == se.episode { return o.name }
            // Else whatever the TV's own line names it, after its "S1 E2 · ".
            guard let line = session.episodeLine, let r = line.range(of: " · ") else { return nil }
            return Wording.episodeName(String(line[r.upperBound...]), number: se.episode)
        }()
        let which = se.map { "S\($0.season) E\($0.episode)" }
        let over: String? = session.episodeLine == nil ? nil : own != nil ? [name, which ?? ""].filter { !$0.isEmpty }.joined(separator: " · ") : name.isEmpty ? nil : which
        let title = session.episodeLine == nil ? name : own ?? (name.isEmpty ? which ?? "" : name)
        VStack(alignment: .leading, spacing: 14) {
            // One 16:9 picture, never taller than about 38 % of the page, so the title, the bar and the keys are all on the
            // first screen (r19: a portrait poster filled the page and pushed everything under the fold). The episode's
            // still fills it; otherwise the poster sits on a blur of itself, as on the Remote.
            // The 16:9 box comes first and the art fills it: a fill-mode picture sized its own container to the art's shape
            // (r20: a portrait slab 67 % of the page tall, with the keys drawn over it).
            Color.clear
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    if let still, !still.isEmpty {
                        Cover(url: URL(string: still), mode: .fill) { Color.white.opacity(0.06) }
                    } else if let art = session.art, !art.isEmpty, session.pkg == "com.google.android.youtube.tv" {
                        // A video's own still is already 16:9: it fills the picture.
                        Cover(url: URL(string: art), mode: .fill) { Color.white.opacity(0.06) }
                    } else if let poster = model.poster(for: session) {
                        PosterOnBlur(url: URL(string: poster))
                    } else if session.pkg != "com.stremio.one", let banner = model.picture(for: session) {
                        // Still looking the video up (the Mac's search can take half a minute, or miss): YouTube's own banner
                        // on a blur of itself, never an empty box (r35). Stremio's banner never stands for what's on.
                        PosterOnBlur(url: URL(string: banner))
                    } else {
                        NoPicture()
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .frame(maxWidth: .infinity, maxHeight: pictureCap, alignment: .leading)
            // The page's own height, read once from the container, for the cap.
            .background {
                Color.clear.containerRelativeFrame(.vertical) { h, _ in h }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in let c = h * 0.38; if abs(c - pictureCap) > 1 { pictureCap = c } }
                    .hidden()
            }
            .shadow(color: .black.opacity(0.4), radius: 16, y: 8)
            .opacity(stale ? 0.45 : 1)
            VStack(alignment: .leading, spacing: 3) {
                // The show above, the episode as the title; a film is its own title. A video is its own title too, its
                // channel under it (r35: the channel was the title and the video's name the small line over it).
                if let over { Text(over).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1) }
                WordsInTurn(text: title) { Text($0).font(.title2.weight(.bold)).lineLimit(3).fixedSize(horizontal: false, vertical: true) }
                if let channel = session.channel { Text(channel).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                // A tap opens the rest of the words in place, and closes them again.
                if let about { ExpandingText(text: about, lines: panes ? 4 : 3, font: .footnote).padding(.top, 4) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if session.position != nil || session.pkg == "com.stremio.one" { VideoProgress(session: session, live: !stale, alone: .leading) }
            Transport(ended: ended).padding(.top, 2)
        }
        .task(id: series) {
            guard let s = series, let m = await NextUp.meta(s.imdb), let e = m.episodes.first(where: { $0.id == s.current }) else { still = nil; about = nil; ownName = nil; return }
            withAnimation(.easeOut(duration: 0.25)) { still = e.thumb; ownName = e.ownName.map { (e.season, e.episode, $0) } }
            let info = await SeriesInfo.load(s.imdb)
            withAnimation(.easeOut(duration: 0.25)) { about = info?.about[e.id] }
        }
    }
}
