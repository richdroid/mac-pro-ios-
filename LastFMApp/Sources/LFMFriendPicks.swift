import SwiftUI

// What his friends are listening to, as recommendations (Richard, 12-22: "make it super like recommendations and stuff, like
// things our friends are listening to"). All of it from Last.fm's own calls: who is on now (each friend's latest scrobble,
// user.getRecentTracks), and this week's artists and songs of the friends who have played anything this week
// (user.getTopArtists and user.getTopTracks, 7day). A pick is something he has never played himself, led by how many
// friends played it, then by how often; its line says who and how many times. Kept on disk with the time it was read, so it
// is there at once, and off the network it says when it is from.
struct FriendPick: Codable, Hashable, Identifiable, Sendable {
    var id: String { (artist + "|" + title).lowercased() }
    let artist: String
    var title = ""                 // "" for an artist
    var album = ""
    var image: String?
    let friends: [String]          // most plays first
    let plays: Int                 // theirs together, this week
    var mine = 0                   // his own, ever
    var art: ArtRef { ArtRef(artist: artist, album: album, url: image) }
    // "northwindow, tinmarlowe and 2 more · 41 plays this week".
    var line: String { Self.line(friends, plays) }
    static func line(_ f: [String], _ plays: Int) -> String { f.isEmpty ? "" : who(f) + " · " + count(plays) }
    // The two halves of it, for a row that sets the count on a line of its own when both don't fit on one (run 185: upright
    // the line broke after "plays" and a row's third line was the lone words "this week").
    var who: String { Self.who(friends) }
    var count: String { Self.count(plays) }
    // The same said shorter, for a narrow row: one friend and how many more (folded "3 more" stood alone on a line of its own).
    var brief: String { friends.count > 2 ? "\(friends[0]) and \(friends.count - 1) more" : who }
    static func who(_ f: [String]) -> String {
        switch f.count {
        case 0: return ""
        case 1: return f[0]
        case 2: return "\(f[0]) and \(f[1])"
        default: return "\(f[0]), \(f[1]) and \(f.count - 2) more"
        }
    }
    static func count(_ plays: Int) -> String { (plays == 1 ? "1 play" : "\(plays.formatted(.number)) plays") + " this week" }
    // Friends' weeks put together: one row for each thing, whoever played it, the plays added up. Pure, so the rules test it.
    static func gather(_ weeks: [(friend: String, items: [(artist: String, title: String, plays: Int)])]) -> [FriendPick] {
        var by: [String: (artist: String, title: String, who: [(String, Int)])] = [:]
        for w in weeks {
            for i in w.items where !i.artist.isEmpty && i.plays > 0 {
                let k = (i.artist + "|" + i.title).lowercased()
                var cur = by[k] ?? (i.artist, i.title, [])
                if let j = cur.who.firstIndex(where: { $0.0 == w.friend }) { cur.who[j].1 += i.plays } else { cur.who.append((w.friend, i.plays)) }
                by[k] = cur
            }
        }
        return by.values.map { c in
            let who = c.who.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }
            return FriendPick(artist: c.artist, title: c.title, friends: who.map(\.0), plays: who.reduce(0) { $0 + $1.1 })
        }
        .sorted { a, b in
            if a.friends.count != b.friends.count { return a.friends.count > b.friends.count }
            return a.plays == b.plays ? a.id < b.id : a.plays > b.plays
        }
    }
}

// A friend's song on now, or their last.
struct FriendSong: Codable, Hashable, Identifiable, Sendable {
    var id: String { friend }
    let friend: String
    let title: String
    let artist: String
    var album = ""
    var image: String?
    let now: Bool
    let at: Int                    // when it was played (when it was seen, for one on then)
    var song: Scrobble { Scrobble.song(artist: artist, title: title, album: album, image: image) }
}

@MainActor @Observable final class FriendPicks {
    static let shared = FriendPicks()
    private struct Kept: Codable { var at: Double; var artists: [FriendPick]; var songs: [FriendPick]; var latest: [FriendSong]; var latestAt: Double }
    private(set) var artists: [FriendPick] = []
    private(set) var songs: [FriendPick] = []
    private(set) var latest: [FriendSong] = []
    // When the week was read, and when who's on was.
    private(set) var at: Double = 0
    private(set) var latestAt: Double = 0
    private(set) var working = false
    // The last try got nothing from Last.fm: what shows is what was kept, and says from when.
    private(set) var failed = false
    // He follows nobody on Last.fm (it answered, with an empty list).
    private(set) var nobody = false
    @ObservationIgnored private var names: [String] = []
    private var file: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(LastFM.shared.mock ? "friend-picks-mock.json" : "friend-picks.json") }
    private init() {
        guard !UserDefaults.standard.bool(forKey: "fresh"), let d = try? Data(contentsOf: file), let k = try? JSONDecoder().decode(Kept.self, from: d) else { return }
        artists = k.artists; songs = k.songs; latest = k.latest; at = k.at; latestAt = k.latestAt
    }
    private func save() { if let d = try? JSONEncoder().encode(Kept(at: at, artists: artists, songs: songs, latest: latest, latestAt: latestAt)) { try? d.write(to: file, options: .atomic) } }

    var empty: Bool { artists.isEmpty && songs.isEmpty && latest.isEmpty }
    // On now, only while that was read in the last few minutes: an hour-old "now" is a lie.
    var on: [FriendSong] { !failed && Clock.now.timeIntervalSince1970 - latestAt < 600 ? latest.filter(\.now) : [] }
    // Played last, newest first, the ones on now left out.
    var before: [FriendSong] { latest.filter { f in !on.contains(f) } }

    // Asked as a page that shows it opens; `again`: his own press on "try again" or a pull.
    func appear(again: Bool = false) {
        guard !working else { return }
        let now = Clock.now.timeIntervalSince1970
        let weekDue = now - at > 6 * 3600 || now < at || (artists.isEmpty && songs.isEmpty), nowDue = now - latestAt > 90 || now < latestAt
        guard again || weekDue || nowDue else { return }
        working = true
        Task {
            let ok = await work(week: again || weekDue)
            withAnimation(.linear(duration: W8.fadeIn)) { failed = !ok; working = false }
        }
    }

    private func work(week: Bool) async -> Bool {
        // His friends, every page of them (kept a day: the list hardly moves, who is on does).
        var all: [String] = [], page = 1, answered = false
        while page <= 10 {
            guard let j = try? await LastFM.shared.call("user.getfriends", ["user": LastFM.shared.user, "limit": "200", "page": "\(page)"], fresh: 86400) else { break }
            answered = true
            all += j["friends"]["user"].array.compactMap { $0["name"].string }.filter { !$0.isEmpty }
            if page >= (j["friends"]["@attr"]["totalPages"].int ?? 1) { break }
            page += 1
        }
        guard answered else { return false }
        nobody = all.isEmpty
        guard !all.isEmpty else { return true }
        // Who's on: the ones seen most recently first, so the page answers in its first few calls; the rest behind them.
        let seen = Dictionary(latest.map { ($0.friend, $0.at) }) { a, _ in a }
        let order = all.sorted { (seen[$0] ?? 0) > (seen[$1] ?? 0) }
        var got: [FriendSong] = []
        var misses = 0
        // Between reads of the week, only the ones likely to be on.
        for (i, n) in order.prefix(week ? order.count : 16).enumerated() {
            let r: J
            do { r = try await LastFM.shared.call("user.getrecenttracks", ["user": n, "limit": "1"], fresh: 90, lane: i < 6 ? .interactive : .background); misses = 0 }
            catch LFMError.api { continue }          // a friend who keeps their listening private
            catch {
                misses += 1
                // Gone part way through: what was kept stands.
                if misses >= 3 { return false }
                continue
            }
            guard let t = r["recenttracks"]["track"].array.first, !t["name"].text.isEmpty else { continue }
            let on = t["@attr"]["nowplaying"].string == "true"
            got.append(FriendSong(friend: n, title: t["name"].text, artist: t["artist"]["#text"].string ?? t["artist"]["name"].text, album: t["album"]["#text"].text,
                                  image: Scrobble.bestImage(t["image"]), now: on, at: on ? Int(Clock.now.timeIntervalSince1970) : t["date"]["uts"].int ?? 0))
            // The first few as they come, over what was kept for the rest.
            if i == 5 || (i > 5 && i % 10 == 0) {
                let done = Set(got.map(\.friend))
                let next = Self.sorted(got + latest.filter { !done.contains($0.friend) && !$0.now })
                withAnimation(.linear(duration: W8.fadeIn)) { latest = next; latestAt = Clock.now.timeIntervalSince1970 }
            }
        }
        let done = Set(got.map(\.friend))
        // (The ones not asked this time keep what was last seen of them, no longer "on".)
        let rest = week ? [] : latest.filter { !done.contains($0.friend) }.map { FriendSong(friend: $0.friend, title: $0.title, artist: $0.artist, album: $0.album, image: $0.image, now: false, at: $0.at) }
        withAnimation(.linear(duration: W8.fadeIn)) { latest = Self.sorted(got + rest); latestAt = Clock.now.timeIntervalSince1970 }
        Friends.shared.heard(got)
        save()
        guard week else { return true }

        // This week's artists and songs of everyone who has played something this week, twenty-five of them at most.
        let since = Int(Clock.now.timeIntervalSince1970) - 7 * 86400
        let active = latest.filter { $0.now || $0.at > since }.prefix(25).map(\.friend)
        var aw: [(friend: String, items: [(artist: String, title: String, plays: Int)])] = []
        var sw = aw
        for f in active {
            if let j = try? await LastFM.shared.call("user.gettopartists", ["user": f, "period": "7day", "limit": "30"], fresh: 6 * 3600, lane: .background) {
                aw.append((f, j["topartists"]["artist"].array.map { ($0["name"].text, "", $0["playcount"].int ?? 0) }))
            }
            if let j = try? await LastFM.shared.call("user.gettoptracks", ["user": f, "period": "7day", "limit": "30"], fresh: 6 * 3600, lane: .background) {
                sw.append((f, j["toptracks"]["track"].array.map { ($0["artist"]["name"].string ?? $0["artist"].text, $0["name"].text, $0["playcount"].int ?? 0) }))
            }
        }
        // Nobody played this week is an answer; nobody answering isn't.
        guard active.isEmpty || !aw.isEmpty || !sw.isEmpty else { return false }
        // Only what he has never played (his whole history is on the phone).
        let db = HistoryDB.reader
        let ga = Array(FriendPick.gather(aw).prefix(120))
        let mine = await db.playsOf(artists: ga.map(\.artist))
        var na = Array(ga.filter { (mine[$0.artist.lowercased()] ?? 0) == 0 }.prefix(12))
        var ns: [FriendPick] = []
        for p in FriendPick.gather(sw).prefix(120) where ns.count < 14 {
            if (await db.playsOf(artist: p.artist, tracks: [p.title])[p.title.lowercased()] ?? 0) == 0 { ns.append(p) }
        }
        // Their covers, those already known at once.
        let oldArt = Dictionary((artists + songs).map { ($0.artist.lowercased(), ($0.album, $0.image)) }) { a, _ in a }
        for i in na.indices { if let o = oldArt[na[i].artist.lowercased()] { na[i].album = o.0; na[i].image = o.1 } }
        for i in ns.indices { if let o = oldArt[ns[i].artist.lowercased()] { ns[i].album = o.0; ns[i].image = o.1 } }
        withAnimation(.linear(duration: W8.fadeIn)) { artists = na; songs = ns; at = Clock.now.timeIntervalSince1970 }
        var art: [String: ArtRef] = [:]
        for name in (na.map(\.artist) + ns.map(\.artist)) where art[name] == nil { art[name] = await ArtistArt.ref(name) }
        for i in na.indices { if let r = art[na[i].artist], r.url != nil { na[i].album = r.album; na[i].image = r.url } }
        for i in ns.indices { if let r = art[ns[i].artist], r.url != nil { ns[i].album = r.album; ns[i].image = r.url } }
        withAnimation(.linear(duration: W8.fadeIn)) { artists = na; songs = ns }
        save()
        return true
    }
    private static func sorted(_ l: [FriendSong]) -> [FriendSong] {
        l.sorted { a, b in a.now != b.now ? a.now : a.at == b.at ? a.friend < b.friend : a.at > b.at }
    }
}

// "12 min ago", "3 hours ago", "yesterday", "on tuesday", for a friend's last song and for when a kept list was read.
func agoWords(_ uts: Double) -> String {
    let gap = Clock.now.timeIntervalSince1970 - uts
    if gap < 60 { return "just now" }
    if gap < 3600 { return "\(Int(gap / 60)) min ago" }
    let d = Date(timeIntervalSince1970: uts)
    if Calendar.current.isDate(d, inSameDayAs: Clock.now) { let h = Int(gap / 3600); return h == 1 ? "an hour ago" : "\(h) hours ago" }
    let n = dayName(d)
    return n == "yesterday" ? n : "on \(n)"
}

// The line over a list that came from the phone's own copy: whose fault it is, and when it is from.
struct FromBefore: View {
    let at: Double
    let again: () -> Void
    var busy = false
    var body: some View {
        // Read within the last two minutes, it is as good as now: nothing is said of one question that failed since
        // ("Last.fm isn't answering. This was read just now." said both at once).
        if FromBeforeRule.says(readAt: at, now: Clock.now.timeIntervalSince1970) { note }
    }
    private var note: some View {
        VStack(alignment: .leading, spacing: S.head) {
            Text((Net.shared.online ? "Last.fm isn't answering." : "You're offline.") + (at > 0 ? " This was read \(agoWords(at))." : " There's nothing from your friends on the phone yet."))
                .font(.zune(size: WP.pt(19))).foregroundStyle(Z.subtle).fixedSize(horizontal: false, vertical: true)
            Button(action: again) {
                Text(busy ? "asking…" : "try again").font(.zune(size: WP.pt(20))).foregroundStyle(.white).padding(.horizontal, 24).frame(height: 48).wpButton()
            }
            .buttonStyle(Press())
            .disabled(busy)
        }
        // It heads its page, beside the strip folded: its sentence lost "now." under it (stills of 9747637, friends-down).
        .clearOfStrip()
    }
}

// One row of a list of music to try: the cover, the name, one or two lines, and the way to Apple Music at its end. Windows
// Phone's two-line item; open flat Windows 8's (ListItem).
struct MusicRow: View {
    @Environment(\.w8Section) private var w8
    let route: Route
    let ref: ArtRef
    let title: String
    let line: String
    var second: String? = nil
    // What ends the last line when there is room for it there ("· 41 plays this week"), else a line of its own, whole: a
    // row's words are never broken in the middle of it.
    var tail: String? = nil
    // Who, said shorter, where the whole of it needs more than a line.
    var brief: String? = nil
    let zoom: String
    let what: AppleMusic.What
    let artist: String
    var song = ""
    var aim = ""
    var body: some View {
        HStack(spacing: 4) {
            Opens(route: route, zoom: zoom, seed: ref) {
                HStack(spacing: S.gap) {
                    ArtView(ref, px: 300, corner: 0).frame(width: side, height: side).zoomSource(zoom)
                    VStack(alignment: .leading, spacing: 1) {
                        // Never cut short: a step smaller when long, then two lines (RowName, as every list's names).
                        RowName(title, w8: w8)
                        if let tail {
                            let who = second ?? line
                            if second != nil { Text(line).font(ListItem.line(w8)).foregroundStyle(Z.subtle).lineLimit(2).multilineTextAlignment(.leading) }
                            ViewThatFits(in: .horizontal) {
                                Text(who + " · " + tail).lineLimit(1)
                                VStack(alignment: .leading, spacing: 1) { Text(who).lineLimit(1); Text(tail).lineLimit(1) }
                                if let brief { VStack(alignment: .leading, spacing: 1) { Text(brief).lineLimit(1); Text(tail).lineLimit(1) } }
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(who).lineLimit(2).multilineTextAlignment(.leading)
                                    Text(tail).lineLimit(1)
                                }
                            }
                            .font(ListItem.line(w8)).foregroundStyle(Z.subtle)
                        } else {
                            Text(line).font(ListItem.line(w8)).foregroundStyle(Z.subtle).lineLimit(2).multilineTextAlignment(.leading)
                            // (Whole, on two lines where it is long: "kestrelbloom is on it…" beside Back folded, run 198.)
                            if let second { Text(second).font(ListItem.line(w8)).foregroundStyle(Z.subtle).lineLimit(2).multilineTextAlignment(.leading) }
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            PlayRing(what: what, artist: artist, title: song).modifier(FilmAim(name: aim))
        }
        .padding(.vertical, S.row / 2)
        // Beside Back's box the row ends short of it, so its play button can be pressed (discover-friends folded).
        .clearOfBox()
        .accessibilityElement(children: .contain)
    }
    // (76 px of Windows Phone's, 61 pt: it was 76 pt, half as large again as a list's cover.)
    private var side: CGFloat { w8 ? 64 : WP.flat() ? 76 : WP.len(76) }
}

struct FriendArtistRow: View {
    let p: FriendPick
    var aim = ""
    var body: some View {
        MusicRow(route: .artist(p.artist), ref: p.art, title: p.artist, line: p.who, tail: p.count, brief: p.brief, zoom: "fpick|\(p.id)", what: .artist, artist: p.artist, aim: aim)
    }
}

// Discover's "friends": who is listening now, what several of them played this week that he never has, and their songs.
struct FriendsListening: View {
    private var m: FriendPicks { FriendPicks.shared }
    @Environment(\.openRoute) private var open
    var body: some View {
        VStack(alignment: .leading, spacing: S.section) {
            if m.failed { FromBefore(at: m.empty ? 0 : max(m.at, m.latestAt), again: { m.appear(again: true) }, busy: m.working) }
            if m.empty {
                if !m.failed {
                    Text(m.nobody ? "You don't follow anyone on Last.fm yet. Follow someone there and what they play shows here." : "Reading what your friends play")
                        .font(.zune(size: WP.pt(22), .light)).foregroundStyle(Z.subtle).fixedSize(horizontal: false, vertical: true)
                }
                // Nothing of theirs to show: his own forgotten favourites, from the phone, rather than an empty page.
                if m.failed || m.nobody { FromYourOwn() }
            } else {
                let on = m.on, last = Array(m.before.prefix(on.count >= 3 ? 0 : 4 - on.count))
                if !on.isEmpty { section("playing now") { Rows(Array(on.prefix(5).enumerated()), id: \.element.id, name: "friends.on") { i, f in song(f, on: true, aim: i == 0 ? "apple1" : "") } } }
                if !last.isEmpty { section(on.isEmpty ? "played last" : "just before") { Rows(last, name: "friends.last") { f in song(f) } } }
                if !m.artists.isEmpty {
                    section("artists new to you") { Rows(Array(m.artists.prefix(8).enumerated()), id: \.element.id, name: "friends.artists") { i, p in FriendArtistRow(p: p, aim: i == 0 && on.isEmpty ? "apple1" : "") } }
                }
                if !m.songs.isEmpty {
                    section("songs new to you") {
                        Rows(Array(m.songs.prefix(12)), name: "friends.songs") { p in
                            MusicRow(route: .track(Scrobble.song(artist: p.artist, title: p.title, album: p.album, image: p.image)), ref: p.art, title: p.title, line: p.artist, second: p.who, tail: p.count, brief: p.brief,
                                     zoom: "fsong|\(p.id)", what: .song, artist: p.artist, song: p.title)
                        }
                    }
                }
                if m.artists.isEmpty, m.songs.isEmpty, !m.failed {
                    Text(m.working ? "Reading their week" : "Nothing they played this week is new to you.").font(.zune(size: WP.pt(19))).foregroundStyle(Z.subtle)
                }
            }
        }
        .padding(.horizontal, S.margin)
        .onAppear { m.appear() }
        .onReceive(NotificationCenter.default.publisher(for: PullRefresh.name)) { _ in m.appear(again: true) }
        // "On now" kept true while the page is up.
        .task { while !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000_000); m.appear() } }
    }
    private func section<C: View>(_ head: String, @ViewBuilder _ rows: () -> C) -> some View {
        VStack(alignment: .leading, spacing: S.head) {
            SectionHead(text: head)
            VStack(spacing: 0, content: rows)
        }
    }
    // `on`: read as playing in the last few minutes. Seen so longer ago, or with Last.fm away since, it is when it was seen (under
    // "played last" a row still said "is on it now": stills of 9747637, friends-down).
    private func song(_ f: FriendSong, on: Bool = false, aim: String = "") -> some View {
        MusicRow(route: .track(f.song), ref: f.song.art, title: f.title, line: f.artist, second: on ? "\(f.friend) is on it now" : "\(f.friend) · \(agoWords(Double(f.at)))",
                 zoom: "fnow|\(f.friend)", what: .song, artist: f.artist, song: f.title, aim: aim)
    }
}

// From his own history on the phone, for a page Last.fm can't fill: songs he played a lot and left, each with its plays and
// when he last had it on.
struct FromYourOwn: View {
    var songs = 8
    private var re: RediscoverModel { RediscoverModel.shared }
    var body: some View {
        let list = re.r.songs.prefix(songs)
        VStack(alignment: .leading, spacing: S.head) {
            if !list.isEmpty {
                SectionHead(text: "meanwhile, ones you left")
                VStack(spacing: 0) {
                    Rows(Array(list), name: "own.songs") { e in
                        MusicRow(route: e.route, ref: e.art, title: e.track, line: e.artist, second: "\(plays(e.plays))" + (e.last.map { ", last in " + String(LocalDay.parts(LocalDay.key($0)).year) } ?? ""),
                                 zoom: "own|\(e.id)", what: .song, artist: e.artist, song: e.track)
                    }
                }
            }
        }
        .onAppear { re.appear() }
    }
}
