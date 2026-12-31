import Foundation
import SwiftUI
import WidgetKit

struct Scrobble: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let artist: String
    let album: String
    let image: String?
    let date: Date?
    let nowPlaying: Bool
    let loved: Bool
    let url: String?
    // The record whose cover `image` is, when it was borrowed for a song that came without a picture (StandInRule): the
    // picture is kept under that record, and `album` says only what is known of the song.
    var standIn: String? = nil

    var art: ArtRef { ArtRef(artist: artist, album: StandInRule.pictureAlbum(album: album, standIn: standIn), url: image) }

    // Last.fm's star placeholder stands for "no picture"; so does an empty one.
    static func bestImage(_ j: J) -> String? {
        let list = j.array
        let pick = list.first { $0["size"].text == "extralarge" } ?? list.last
        guard let u = pick?.string, !u.isEmpty, !u.contains("2a96cbd8b46e442fc41c2b86b821562f") else { return nil }
        return u
    }
    static func parse(_ t: J) -> Scrobble {
        let artist = t["artist"]["name"].string ?? t["artist"].text
        let now = t["@attr"]["nowplaying"].bool
        let uts = t["date"]["uts"].int
        return Scrobble(id: now ? "now|\(artist)|\(t["name"].text)" : "\(uts ?? 0)|\(artist)|\(t["name"].text)",
                        title: t["name"].text, artist: artist, album: t["album"].text, image: bestImage(t["image"]),
                        date: uts.map { Date(timeIntervalSince1970: TimeInterval($0)) }, nowPlaying: now, loved: t["loved"].bool, url: t["url"].string)
    }
}

struct Profile: Sendable, Equatable {
    let name: String
    let realname: String
    let image: String?
    let playcount: Int
    let artists: Int
    let albums: Int
    let tracks: Int
    let registered: Date
    static func parse(_ j: J) -> Profile? {
        let u = j["user"]
        guard u.exists else { return nil }
        return Profile(name: u["name"].text, realname: u["realname"].text, image: Scrobble.bestImage(u["image"]),
                       playcount: u["playcount"].int ?? 0, artists: u["artist_count"].int ?? 0, albums: u["album_count"].int ?? 0,
                       tracks: u["track_count"].int ?? 0, registered: Date(timeIntervalSince1970: TimeInterval(u["registered"]["unixtime"].int ?? 0)))
    }
}

// Everything the screens show, kept in one place so a tab left and come back to is exactly as it was.
@MainActor @Observable final class Store {
    static let shared = Store()
    var profile: Profile?
    var recent: [Scrobble] = []        // newest first; the song on now is never in it
    var nowPlaying: Scrobble?
    var insights = Insights()
    var deep = Deep()                  // the insights that need his whole history, worked out once a day
    var todaySecs: Int?                // today's listening time, once enough of its lengths are known
    var loadingMore = false
    var reachedEnd = false
    // Failing since; the app says so only once it's been a while (never on one miss, never on opening). `trouble` is
    // stored, set by the poll itself: worked out from the clock, nothing told the screens when 25 s had passed, so the
    // note could stay away however long Last.fm was gone.
    var failingSince: Date?
    private(set) var trouble = false
    // The song the hero shows: the phone's own song the moment it starts (study 2026-12-02, item 1), else the one Last.fm
    // says is on (unless he paused it here), else the last one played.
    var hero: Scrobble? {
        if let l = localNow { return l }
        if let n = nowPlaying, pausedKey != Self.key(n.artist, n.title) { return n }
        return recent.first
    }
    // The song playing on this phone, from the media player, on screen within one frame of the system saying it changed,
    // before any round trip to Last.fm (which waited 4-12 s for the poll). Last.fm's own answer takes over once it agrees
    // (its cover and figures), or after it has disagreed three polls running (scrobbling off, another device took over).
    private(set) var localNow: Scrobble?
    // When the phone's song should end (its start plus its length): one poll just after it.
    @ObservationIgnored private(set) var localEnd: Date?
    @ObservationIgnored private var localDisagree = 0
    // A song paused here: Last.fm goes on calling it "now playing" for minutes; the screens show it paused at once.
    @ObservationIgnored private var pausedKey: String?
    // When something was last playing (here or by Last.fm), for the poll's pace.
    @ObservationIgnored private var lastPlaying = Date()
    @ObservationIgnored private var resumedAt: Date?
    @ObservationIgnored private var launchNoted = false
    // When he last came forward, and whether an answer has come since. Without one, a second on, the dots run; eight
    // seconds on, Start says how old what it shows is ("as of 9:41 PM") where it says "now playing", until one lands
    // (an old Start must not look current).
    @ObservationIgnored private var cameAt = Date()
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var waitDots = false
    private(set) var asOf: Date?
    // When the question whose answer is on screen was asked: an older question's answer never goes over it.
    @ObservationIgnored private var shownAsked: Date?
    @ObservationIgnored private var fulling = false
    // "now playing", "last played", or, while no answer comes, when what is shown is from.
    func nowWord(_ playing: Bool) -> String {
        if let a = asOf { return "as of " + a.formatted(date: Calendar.current.isDateInToday(a) ? .omitted : .abbreviated, time: .shortened).plainSpaces }
        return playing ? "now playing" : "last played"
    }
    nonisolated static func key(_ artist: String, _ title: String) -> String { (artist + "\u{1}" + title).lowercased() }

    // Nothing in the player any more.
    func clearLocal() { if localNow != nil { localNow = nil }; localEnd = nil; pausedKey = nil; showHero() }
    func local(artist: String, title: String, album: String, playing: Bool, started: Date, duration: TimeInterval) {
        let t0 = Date()
        let k = Self.key(artist, title)
        if playing {
            // The library's own cover is a picture, not an address: the address Last.fm gave this album before, if any.
            let img = latest.first { $0.artist.lowercased() == artist.lowercased() && $0.album.lowercased() == album.lowercased() && $0.image != nil }?.image
                ?? (nowPlaying.flatMap { Self.key($0.artist, $0.title) == k ? $0.image : nil })
            let s = Scrobble(id: "local|" + k, title: title, artist: artist, album: album, image: img, date: nil, nowPlaying: true, loved: false, url: nil)
            if localNow != s { localNow = s }
            localEnd = duration > 0 ? started.addingTimeInterval(duration) : nil
            pausedKey = nil
            lastPlaying = Date()
        } else {
            if localNow != nil { localNow = nil }
            localEnd = nil
            pausedKey = k
        }
        localDisagree = 0
        showHero()
        Fresh.note("local", Date().timeIntervalSince(t0) * 1000, ["playing": playing])
    }
    // The song the screens show (the hero, the strip, the ground behind every tab). It follows `hero`, but moves to a
    // song with a new cover only once that cover and its backdrop are ready, so cover, ground and words change together
    // in one crossfade (run 39: the ground cut to black for half a second and the cover showed its stand-in).
    private(set) var shown: Scrobble? { didSet { Ground.hubs.follow(shown); Ground.now.follow(shown) } }
    @ObservationIgnored private var preparing: String?
    // Polls in a row that said nothing is on while a song was: one is let pass before the song is called over (Last.fm
    // often says nothing between two songs), so "now playing" and the hero don't flip and back.
    @ObservationIgnored private var missedNow = 0
    // A list under his finger is never changed by a poll: while a page is being scrolled the new list waits here and
    // goes in when the scroll comes to rest (run 39 review, fault 7: a new scrobble pushed the list down mid-drag).
    @ObservationIgnored private var queued: [Scrobble]?
    @ObservationIgnored private var scrollingSince: Date?
    @ObservationIgnored var scrolling: Bool {
        get { scrollingSince.map { Date().timeIntervalSince($0) < 8 } ?? false }
        set {
            scrollingSince = newValue ? Date() : nil
            if !newValue, let q = queued { queued = nil; if q != recent { recent = q; showHero() } }
        }
    }
    // The newest list known, shown yet or not.
    private var latest: [Scrobble] { queued ?? recent }
    var opened: Scrobble?              // the track whose page is up
    let sync = HistorySync.shared
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var polled = false
    // When Last.fm last answered the poll, and how long a song it called "now playing" is believed without a new answer.
    @ObservationIgnored private var answered = Date.distantPast
    static let nowLasts: TimeInterval = 240
    @ObservationIgnored private var insightTask: Task<Void, Never>?
    @ObservationIgnored private var lastInsight = Date.distantPast
    // Asked for while one was being worked out: worked out once more after it. (Dropped, the week, streak and today tiles
    // and the widgets kept the figures from before the history caught up, until the next song.)
    @ObservationIgnored private var insightTurn = OnceMore()

    // What the last launch kept, read and decoded off the main thread while the app starts (#32: 81 samples of the launch in
    // this init, probe 173: the kept replies' JSON, the insights', the hero's cover). Begun by the app's own init; the store
    // waits for it, so what the first screen shows is exactly what it was.
    private final class Kept: @unchecked Sendable {
        var profile: Profile?, recent: (all: [Scrobble], when: Date)?, insights: Insights?, deep: Deep?
    }
    nonisolated private static let kept = Kept()
    nonisolated private static let reading = DispatchWorkItem(qos: .userInitiated) {
        if let (j, _) = LastFM.shared.kept("user.getinfo") { kept.profile = Profile.parse(j) }
        if let (j, when) = LastFM.shared.kept("user.getrecenttracks", ["limit": "200", "extended": "1"]) {
            let all = plays(j)
            kept.recent = (all, when)
            if let h = all.first { ArtStore.shared.warm(h.art, backdrop: false) }
        }
        kept.insights = Insights.kept(); kept.deep = Deep.kept()
        _ = Loved.kept()
    }
    nonisolated static func preload() { DispatchQueue.global(qos: .userInitiated).async(execute: reading) }
    nonisolated static func plays(_ j: J) -> [Scrobble] { j["recenttracks"]["track"].array.map(Scrobble.parse) }
    nonisolated private static func playsOff(_ j: J) async -> [Scrobble] { plays(j) }

    init() {
        LaunchLog.mark("store init")
        defer { LaunchLog.mark("store ready") }
        _ = ArtStore.born
        // The last thing each screen showed, before anything is asked.
        Self.reading.wait()
        profile = Self.kept.profile
        // A kept "now playing" is only believed if the reply is a few minutes old: from yesterday it opened on live bars
        // over a song long over until the first answer came (and kept them while Last.fm was away).
        if let (all, when) = Self.kept.recent {
            apply(all, hold: false)
            if Date().timeIntervalSince(when) > Self.nowLasts { nowPlaying = nil }
            answered = when
        }
        if let k = Self.kept.insights { insights = k }
        if let k = Self.kept.deep { deep = k }
        // The hero's cover and backdrop from the disk before the first frame, so it opens on the picture, not its stand-in.
        if let h = hero { ArtStore.shared.warm(h.art, backdrop: false) }
        // His picture at the size his page draws it.
        if let p = profile { ArtStore.shared.warm(ArtRef(artist: p.name, album: "avatar", url: p.image), px: [240], backdrop: false) }
        shown = hero
        // The backdrops' baked looks for what's shown, off the main thread: ready before a hub is opened.
        if let r = hero?.art { Task.detached(priority: .utility) { _ = await ArtStore.shared.treated(r, .muted); _ = await ArtStore.shared.treated(r, .duotone)
            await ArtistPhotos.shared.prepare(r.artist, looks: [.muted, .tinted(Self.tint(r))]) } }
        // The build's mock makes its listening history off the main thread, while the first frame draws.
        if LastFM.shared.mock { Task.detached(priority: .userInitiated) { _ = MockLastFM.shared.profileName } }
        sync.onProgress = { [weak self] in self?.workInsights() }
        // Artists renamed to Last.fm's names for them (LFMNames.swift): what was worked out under the old ones is worked
        // out again, the day's deep look too (after the one under way, if there is one).
        sync.onNames = { [weak self] in
            self?.workInsights(now: true)
            Task { [weak self] in
                for _ in 0..<90 where self?.deepTask != nil { try? await Task.sleep(nanoseconds: 1_000_000_000) }
                self?.workDeep(force: true)
            }
        }
        LengthFill.shared.onChange = { [weak self] in self?.workToday(); self?.workDeep(force: true) }
    }

    func start() {
        // The history loads first; insights follow it (HistorySync's onProgress), the kept ones showing meanwhile.
        sync.start()
        // Back from the background (hours, maybe), the first look is a full page again: thirty would leave today's
        // figures and the day counting only the last thirty plays until he scrolled.
        polled = false
        let came = Date()
        resumedAt = came; cameAt = came
        waiting?.cancel()
        waiting = Task {
            try? await Task.sleep(nanoseconds: UInt64(StaleRule.dots * 1_000_000_000))
            guard !Task.isCancelled, StaleRule.showsDots(waited: Date().timeIntervalSince(came), answered: answered >= came) else { return }
            waitDots = true
            LaunchLog.mark("fresh: no answer a second after coming forward, dots")
            if !asking { withAnimation(.linear(duration: DotsFade.shown)) { asking = true } }
            try? await Task.sleep(nanoseconds: UInt64((StaleRule.word - StaleRule.dots) * 1_000_000_000))
            guard !Task.isCancelled, StaleRule.showsAsOf(waited: Date().timeIntervalSince(came) + 0.05, answered: answered >= came), answered != .distantPast else { return }
            asOf = answered
            LaunchLog.mark("fresh: no answer eight seconds after coming forward: \(nowWord(false))")
        }
        // Back after a while: what was on then isn't shown as on now while the first answer is awaited.
        if Date().timeIntervalSince(answered) > Self.nowLasts, nowPlaying != nil { nowPlaying = nil; missedNow = 0; showHero() }
        polling?.cancel()
        polling = Task {
            // What's on first: the profile waited in front of it, so a slow profile held the song back. Back from the
            // background, the newest few first (a short reply, on screen sooner: his phone took 0.55-1.5 s to the first answer
            // on resume with the full page, builds 116/127), then the full page behind it (12-09: "it doesn't update fast
            // enough").
            // The full page and his profile are asked beside it and wait for nothing: one of them unanswered held the
            // other, and every look after, for fifteen seconds each.
            await LastFM.shared.watch()
            Task { await loadProfile() }
            full()
            if !recent.isEmpty { await refresh(quick: true) }
            while !Task.isCancelled {
                // (-pollEvery N on the build's mock: polls N seconds apart, for the film of a poll under a moving finger.)
                let every = LastFM.shared.mock ? max(UserDefaults.standard.double(forKey: "pollEvery"), 0) : 0
                // (No answer yet since he came forward: asked again sooner.)
                let gap = every > 0 ? every : answered < came ? 2 : pollGap()
                try? await Task.sleep(nanoseconds: UInt64(gap * 1_000_000_000))
                if Task.isCancelled { break }
                if polled { await refresh() } else { full(); if !recent.isEmpty { await refresh(quick: true) } }
            }
        }
    }
    // The full page (two hundred plays), asked beside the short looks, one at a time.
    private func full() {
        guard !fulling, !polled else { return }
        fulling = true
        Task { await refresh(); fulling = false }
    }
    func stop() {
        polling?.cancel(); polling = nil
        waiting?.cancel(); waiting = nil
        if waitDots { waitDots = false; asking = false }
        if asOf != nil { asOf = nil }
    }

    // How long until the next poll (study 2026-12-02, item 3; Last.fm allows about 5 calls a second, one every 4 s is 5 % of
    // that): a song on (here or by Last.fm) or a scrobble in the last 10 min, 4 s; just after the phone's song should end,
    // one poll then; nothing for 10 min, 12 s; for an hour, 30 s. Never in the background (stop() ends the loop).
    private func pollGap() -> TimeInterval {
        let now = Date()
        if let end = localEnd, end > now, end.timeIntervalSince(now) < 4 { return max(0.5, end.timeIntervalSince(now) + 2) }
        if localNow != nil || (nowPlaying != nil && pausedKey == nil) { lastPlaying = now; return 4 }
        if let d = recent.first?.date, now.timeIntervalSince(d) < 600 { return 4 }
        return now.timeIntervalSince(lastPlaying) > 3600 ? 30 : 12
    }

    private func loadProfile(fresh: TimeInterval = 600) async {
        if let j = try? await LastFM.shared.call("user.getinfo", fresh: fresh), let p = Profile.parse(j), p != profile { profile = p }
    }

    // His refresh (the app bar's first button): every one of home's own calls asked afresh, in the interactive lane; WP7's
    // dots only if it takes over half a second (study 12-02 item 4: "progress … shown only for waits he would notice").
    var asking = false
    // A pull shows the dots at once and for 0.8 s at least: the pull itself must be seen to have been heard (run 136 gate:
    // a deep pull, no dots, no sign of a refresh, as the mock answers inside half a second).
    func refreshAll(pulled: Bool = false) async {
        let started = Date()
        let dots = Task { @MainActor in
            if !pulled { try? await Task.sleep(nanoseconds: 500_000_000) }
            if !Task.isCancelled { withAnimation(.linear(duration: DotsFade.shown)) { asking = true } }
        }
        polled = true
        await refresh()
        await loadProfile(fresh: 0)
        if pulled {
            let left = 0.8 - Date().timeIntervalSince(started)
            if left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)) }
        } else {
            dots.cancel()
        }
        // (The dots go over Windows Phone's own 0.75 s: RefreshDots.)
        if asking { withAnimation(.linear(duration: DotsFade.hidden)) { asking = false } }
        // The refresh he asked for that brought nothing says so, once; the lists stay as they were.
        if failingSince != nil { PressNote.show(Trouble.why(nil) + " This is what it last said.") }
        Fresh.note("refresh", Date().timeIntervalSince(started) * 1000)
    }

    func refresh(quick: Bool = false) async {
        do {
            // The first look takes a full page (and is kept, for the next launch's first frame); after that, only the top.
            // A quick look takes the top only, and is used only if it meets the list already shown (nothing missed between).
            let asked = Date()
            let short = polled || quick
            let j = try await LastFM.shared.call("user.getrecenttracks", ["limit": short ? "30" : "200", "extended": "1"], keep: !short)
            // Two hundred plays read off the main thread (run 180: Store.refresh 62 samples in the stalls).
            var all = await Self.playsOff(j)
            if quick {
                let played = all.filter { !$0.nowPlaying }
                guard let oldest = played.last, latest.contains(where: { $0.id == oldest.id }) else { return }
            }
            // An answer to a question asked before the one now shown (the full page takes seconds; a short look asked after
            // it answers first): a short one is let go; the full page gives its depth, and what is on and any play newer
            // than its newest stay as the later answer had them.
            if !AnswerOrder.takes(asked: asked, shown: shownAsked) {
                if short { return }
                let played = all.filter { !$0.nowPlaying }
                let top = played.first?.date ?? .distantPast
                let newer = latest.filter { ($0.date ?? .distantPast) > top }
                all = (nowPlaying.map { [$0] } ?? []) + newer + played
            } else {
                shownAsked = asked
            }
            if !short { polled = true }
            answered = Date()
            let since = resumedAt
            resumedAt = nil
            let before = latest.first?.id, playingBefore = nowPlaying?.id
            apply(all)
            // On screen: from when he first had the app in front (it counted from the process's start, so a start the
            // system made ahead read as minutes), or from when he came back.
            if let since {
                Fresh.note(launchNoted ? "resume" : "launch", Date().timeIntervalSince(since) * 1000, ["q": short ? "30" : "200", "process_ms": launchNoted ? 0 : (Date().timeIntervalSince(LaunchLog.start) * 1000).rounded()])
                launchNoted = true
            }
            waiting?.cancel()
            if waitDots { waitDots = false; if asking { withAnimation(.linear(duration: DotsFade.hidden)) { asking = false } } }
            if asOf != nil { asOf = nil }
            // A new scrobble on screen: how long after Last.fm's own time for it.
            if let f = latest.first, f.id != before, before != nil, let d = f.date { Fresh.note("new", Date().timeIntervalSince(d) * 1000) }
            failingSince = nil
            if trouble { trouble = false }
            if latest.first?.id != before || nowPlaying?.id != playingBefore {
                WidgetCenter.shared.reloadTimelines(ofKind: "now")
            }
            if latest.first?.id != before {
                await sync.keep(Array(latest.prefix(200)))
                // The tiles, today's figures and the widgets follow the play at once (they waited out a second and a half
                // between looks, and his total was waited for before the next look could be asked).
                workInsights(now: before != nil)
                // A new scrobble moves his total too (it was asked once per opening, so it sat still while he listened).
                if before != nil { Task { await loadProfile(fresh: 60) } }
            }
        } catch {
            // (-mockDown YES, -mockAway YES: as if gone for a while already, so the build's shots show the note without waiting.)
            if failingSince == nil { failingSince = Date().addingTimeInterval(LastFM.away ? -30 : 0) }
            if let f = failingSince, Date().timeIntervalSince(f) > 25, !trouble { trouble = true }
        }
    }

    // Only what changed is assigned, and with no animation of the store's own: every 12 s the whole app was told
    // everything had changed, inside a 0.45 s animation, and lists hitched under his finger (run 39 review, fault 7).
    private func apply(_ all: [Scrobble], hold: Bool = true) {
        var now = all.first { $0.nowPlaying }
        let played = all.filter { !$0.nowPlaying }
        if now == nil, let was = nowPlaying, hold, missedNow < 1, played.first.map({ $0.artist == was.artist && $0.title == was.title }) != true {
            missedNow += 1
            now = was
        } else if now != nil || nowPlaying == nil {
            missedNow = 0
        }
        if now != nowPlaying { nowPlaying = now }
        // The phone's own song against Last.fm's answer: agreed, Last.fm's (cover, figures) takes over; disagreeing three
        // polls running, Last.fm wins. A pause here stands until Last.fm calls something else on.
        if let l = localNow {
            let lk = Self.key(l.artist, l.title)
            if let n = now, Self.key(n.artist, n.title) == lk { localNow = nil; localDisagree = 0 }
            else { localDisagree += 1; if localDisagree > 2 { localNow = nil; localDisagree = 0 } }
        }
        if let p = pausedKey, let n = now, Self.key(n.artist, n.title) != p { pausedKey = nil }
        if now != nil { lastPlaying = Date() }
        // New plays go on top; older pages already loaded stay below.
        let next: [Scrobble]
        let had = latest
        if let first = played.last, let i = had.firstIndex(where: { $0.id == first.id }) {
            next = played + had.dropFirst(i + 1)
        } else {
            next = played
        }
        if scrolling { queued = next == recent ? nil : next }
        else { queued = nil; if next != recent { recent = next } }
        showHero()
    }

    // Now playing's colour for a cover (NowBackdrop reads the same).
    nonisolated static func tint(_ r: ArtRef) -> Palette.RGB { (ArtStore.shared.palette(r) ?? Palette.from(name: r.artist + r.album)).vivid }

    private func showHero() {
        let h = hero
        guard h != shown else { return }
        // Same cover (the song scrobbled, a flag changed), or nothing to wait for: at once.
        guard let h, let s = shown, h.art.key != s.art.key else {
            // Another song of the same record: its figures come with its name, waited for a second at most, as with a new cover
            // (a third was too short: gone for 0.5 s, then back in two steps; run 281, record-page 45.05 to 46.30).
            if let h, let s = shown, !h.id.hasPrefix("local|"), h.title != s.title || h.artist != s.artist {
                guard preparing != h.id else { return }
                preparing = h.id
                Task {
                    await NowStats.shared.ready(h, within: 1)
                    guard preparing == h.id, let cur = hero else { return }
                    preparing = nil
                    shown = cur
                }
                return
            }
            shown = h; preparing = nil; return
        }
        // The phone's own song with no cover address yet: on screen at once (its cover follows with Last.fm's answer).
        if h.id.hasPrefix("local|"), h.image == nil || ArtStore.shared.cached(h.art, px: 156) != nil { shown = h; preparing = nil; return }
        preparing = h.id
        let ref = h.art
        // Never held back for long: a cover that won't come (no network, a slow store) lets the song through after 4 s,
        // over the old ground, rather than leaving the last song on the screen.
        Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard preparing == h.id, let cur = hero, cur.art.key == ref.key else { return }
            preparing = nil
            withAnimation(.easeInOut(duration: 0.5)) { shown = cur }
        }
        Task {
            async let big = ArtStore.shared.image(ref, px: 1000)
            async let small = ArtStore.shared.image(ref, px: 156)
            // Its figures alongside (where now playing shows them), so they change with the rest.
            async let figures: Void = NowStats.shared.ready(h, within: 1)
            _ = await (big, small)
            // The backdrops' baked looks too, so ground and cover change together.
            async let muted = ArtStore.shared.treated(ref, .muted)
            async let duo = ArtStore.shared.treated(ref, .duotone)
            _ = await (muted, duo)
            await figures
            // The artist's photo in the same looks, on its own: the song never waits for it.
            Task { await ArtistPhotos.shared.prepare(ref.artist, looks: [.muted, .tinted(Self.tint(ref))]) }
            guard preparing == h.id, let cur = hero, cur.art.key == ref.key else { return }
            preparing = nil
            withAnimation(.easeInOut(duration: 0.5)) { shown = cur }
        }
    }

    func loadMore() async {
        guard !loadingMore, !reachedEnd, let oldest = recent.last?.date else { return }
        loadingMore = true
        defer { loadingMore = false }
        // His whole history is on the phone: the next hundred from there, at once and with no network (the list stopped at its
        // first page underground, and said nothing).
        if sync.complete, let kept = await HistoryDB.pages.known({ $0.older(than: Int(oldest.timeIntervalSince1970), limit: 100) }), !kept.isEmpty {
            let hearts = Set(Loved.kept().map { Self.key($0.artist, $0.title) })
            let more = kept.map { r in
                Scrobble(id: "\(r.uts)|\(r.artist)|\(r.track)", title: r.track, artist: r.artist, album: r.album, image: r.image, date: Date(timeIntervalSince1970: TimeInterval(r.uts)),
                         nowPlaying: false, loved: hearts.contains(Self.key(r.artist, r.track)), url: nil)
            }
            recent += more; if queued != nil { queued! += more }
            return
        }
        if let j = try? await LastFM.shared.call("user.getrecenttracks", ["limit": "100", "extended": "1", "to": "\(Int(oldest.timeIntervalSince1970) - 1)"], fresh: 3600) {
            let more = j["recenttracks"]["track"].array.map(Scrobble.parse).filter { !$0.nowPlaying }
            if more.isEmpty { reachedEnd = true } else { recent += more; if queued != nil { queued! += more } }
        }
    }

    // Worked out again as the history arrives, at most every second and a half, off the main thread.
    func workInsights(now: Bool = false) {
        guard insightTurn.ask() else { return }
        let wait = now ? 0 : max(0, 1.5 - Date().timeIntervalSince(lastInsight))
        insightTask = Task {
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            // What was known stays until something truer is (run 185: at a third of the launches the week's tile said "0" on
            // flat magenta, the top artist and charts tiles went to bare glyphs, for 3 s: the kept figures had been replaced
            // by a reading of a file that hadn't answered). A reading the file refused is no reading; and one that reaches
            // less far back than what is shown (a read begun again) waits until it has caught up.
            guard let s = await Insights.work(coveredFrom: sync.coveredFrom, complete: sync.complete),
                  s.coveredFrom <= insights.coveredFrom else {
                lastInsight = Date(); insightTask = nil
                if insightTurn.over() { workInsights() }
                return
            }
            insights = s
            // Written off the main thread (run 179 stalls: Insights.keep's JSON encode, 149 samples on the main thread, inside
            // the stalls under his finger).
            if s.coveredFrom != .max { Task.detached(priority: .utility) { s.keep() }; shareWithWidgets(s) }
            if !s.hours.isEmpty { UserDefaults.standard.set(s.dayStart, forKey: "dayStart") }
            lastInsight = Date()
            insightTask = nil
            workToday()
            if s.complete { workDeep() }
            if insightTurn.over() { workInsights() }
        }
    }

    // The widgets' share of what only the history knows (the streak, his usual week); they redraw when it changes.
    private func shareWithWidgets(_ s: Insights) {
        guard !LastFM.shared.mock, s.streak != nil || s.pace != nil else { return }
        let start = Calendar.current.dateInterval(of: .weekOfYear, for: Clock.now)?.start.timeIntervalSince1970 ?? 0
        let p = s.pace
        let f = WidgetFacts(at: Date().timeIntervalSince1970, day: LocalDay.today, playedThatDay: (s.days[LocalDay.today] ?? 0) > 0,
                            streak: s.streak, best: s.best, weekStart: start, weekPlays: p?.now, usual: p?.usual, weeks: p?.weeks,
                            thisWeek: p?.thisWeek ?? [], usualMid: p?.usualBand.map(\.mid) ?? [], usualLo: p?.usualBand.map(\.lo) ?? [],
                            usualHi: p?.usualBand.map(\.hi) ?? [])
        if f.write() { WidgetCenter.shared.reloadAllTimelines() }
    }

    // Today's listening time: the lengths known, the rest at the middle length, shown once most are known.
    func workToday() {
        let from = Int(dayBegan.timeIntervalSince1970), to = Int(Clock.now.timeIntervalSince1970) + 1
        Task {
            let db = HistoryDB.reader
            let t = await db.time(from: from, to: to)
            let median = await db.medianLength()
            // For the plays the day's figure counts, so the two can't disagree (the phone's history can hold a few more or
            // fewer than the list on screen; 119 plays read as 12 hours, review 2026-11-14, item 2).
            let shown = today.filter { !$0.nowPlaying }.count
            todaySecs = HistoryDB.listening(plays: t.plays, secs: t.secs, known: t.known, median: median).map { t.plays > 0 ? Int(Double($0) / Double(t.plays) * Double(shown)) : $0 }
        }
    }

    // Eras, the river, records and the rest: once a day (and again when more track lengths are known), never before the
    // whole history is read.
    @ObservationIgnored private var deepTask: Task<Void, Never>?
    func workDeep(force: Bool = false) {
        guard sync.complete, deepTask == nil else { return }
        guard force || deep.day != LocalDay.today || deep.years == nil else { Task { try? await Task.sleep(nanoseconds: 3_000_000_000); LengthFill.shared.start() }; return }
        deepTask = Task {
            let (_, names) = await HistoryDB.shared.canon()
            let d = await Deep.work(canon: names)
            // The first deep read of a launch makes its room on Ease.room; one that takes another's place is a cut.
            withAnimation(deep.months.isEmpty ? Ease.room : nil) { deep = d }
            Task.detached(priority: .utility) { d.keep() }
            deepTask = nil
            // Track lengths after: the database answers the screens first.
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            LengthFill.shared.start()
        }
    }

    // Where his day begins: his quietest hour, from his history (kept, so the first frame of the next launch has it too).
    var dayStart: Int { insights.hours.isEmpty ? (UserDefaults.standard.object(forKey: "dayStart") as? Int ?? 6) : insights.dayStart }
    var dayBegan: Date {
        let cal = Calendar.current
        let start = cal.date(byAdding: .hour, value: dayStart, to: cal.startOfDay(for: Clock.now)) ?? Clock.now
        return start > Clock.now ? start.addingTimeInterval(-86400) : start
    }
    // His day's plays so far, oldest first.
    var today: [Scrobble] {
        let start = dayBegan
        return recent.filter { ($0.date ?? .distantPast) >= start }.reversed()
    }
}

// Detail for one track: his plays and love, its listeners, tags and words.
struct TrackInfo: Sendable {
    var userPlays: Int?
    var loved = false
    var listeners: Int?
    var plays: Int?                    // everyone's scrobbles of it
    var duration: Int?
    var tags: [String] = []
    var summary: String?
    var url: String?
    var album: String?                 // the record Last.fm has it on, for a song opened from a row that named none

    static func load(_ s: Scrobble, keptOnly: Bool = false) async -> TrackInfo? {
        guard let j = try? await LastFM.shared.call("track.getinfo", ["artist": s.artist, "track": s.title], fresh: 3600, keptOnly: keptOnly) else { return nil }
        let t = j["track"]
        guard t.exists else { return nil }
        var info = TrackInfo()
        info.userPlays = t["userplaycount"].int
        info.loved = t["userloved"].bool
        info.listeners = t["listeners"].int
        info.plays = t["playcount"].int
        info.duration = t["duration"].int.flatMap { $0 > 0 ? $0 / 1000 : nil }
        info.tags = t["toptags"]["tag"].array.map { $0["name"].text }.filter { !$0.isEmpty }.prefix(5).map { $0.lowercased() }
        // Last.fm ends each summary with a link back to itself; the words are kept, the link isn't.
        if let raw = t["wiki"]["summary"].string {
            let cut = raw.components(separatedBy: "<a href").first ?? raw
            let words = cut.trimmingCharacters(in: .whitespacesAndNewlines)
            info.summary = words.isEmpty ? nil : words
        }
        info.url = t["url"].string
        info.album = t["album"]["title"].string.flatMap { $0.isEmpty ? nil : $0 }
        return info
    }
}
