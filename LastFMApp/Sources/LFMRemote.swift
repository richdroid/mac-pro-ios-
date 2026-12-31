import SwiftUI

// What Last.fm knows about an artist, album or track beyond his own plays: its listeners and plays everywhere, its
// tags, its words, what's like it, and its top tracks. Asked when a page opens; kept a day.
struct Words {
    // Last.fm ends its words with a link back to itself; the words are kept, the link isn't.
    static func clean(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let cut = raw.components(separatedBy: "<a href").first ?? raw
        let w = cut.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        return w.isEmpty ? nil : w
    }
    // Last.fm's whole biography (bio.content): its links as plain words, its paragraphs kept, the closing "Read more" and
    // licence line left off (they're said once, small, at the page's foot).
    static func full(_ raw: String?) -> String? {
        guard var w = raw else { return nil }
        w = w.replacingOccurrences(of: "<a href[^>]*>Read more on Last.fm</a>\\.?", with: "", options: .regularExpression)
        w = w.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        w = w.replacingOccurrences(of: "User-contributed text is available under the Creative Commons By-SA License; additional terms may apply.", with: "")
        w = w.replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#39;", with: "'")
        w = w.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        return w.isEmpty ? nil : w
    }
}

struct Similar: Identifiable, Hashable, Sendable {
    var id: String { name.lowercased() }
    let name: String
    let match: Double
}

struct ArtistInfo: Sendable {
    var listeners: Int?
    var plays: Int?
    var userPlays: Int?
    var tags: [String] = []
    var bio: String?
    var bioFull: String?
    var url: String?
    var similar: [Similar] = []
    var top: [Entry] = []          // its top tracks on Last.fm (plays here are everyone's)
    var topListeners: [String: Int] = [:]

    static func load(_ name: String, keptOnly: Bool = false) async -> ArtistInfo {
        var i = ArtistInfo()
        // All three at once: one after another they were three answers' time.
        async let info = try? LastFM.shared.call("artist.getinfo", ["artist": name, "autocorrect": "1"], fresh: 86400, keptOnly: keptOnly)
        async let like = try? LastFM.shared.call("artist.getsimilar", ["artist": name, "limit": "16", "autocorrect": "1"], fresh: 86400, keptOnly: keptOnly)
        async let songs = try? LastFM.shared.call("artist.gettoptracks", ["artist": name, "limit": "10", "autocorrect": "1"], fresh: 86400, keptOnly: keptOnly)
        if let j = await info {
            let a = j["artist"]
            i.listeners = a["stats"]["listeners"].int
            i.plays = a["stats"]["playcount"].int
            i.userPlays = a["stats"]["userplaycount"].int
            i.tags = a["tags"]["tag"].array.map { $0["name"].text.lowercased() }.filter { !$0.isEmpty }.prefix(6).map { $0 }
            i.bio = Words.clean(a["bio"]["summary"].string)
            i.bioFull = Words.full(a["bio"]["content"].string)
            i.url = a["url"].string
        }
        if let j = await like {
            i.similar = j["similarartists"]["artist"].array.map { Similar(name: $0["name"].text, match: Double($0["match"].text) ?? 0) }.filter { !$0.name.isEmpty }
        }
        if let j = await songs {
            for t in j["toptracks"]["track"].array {
                let title = t["name"].text
                guard !title.isEmpty else { continue }
                i.top.append(Entry(kind: .tracks, artist: name, album: "", track: title, plays: t["playcount"].int ?? 0, rank: i.top.count + 1))
                i.topListeners[title.lowercased()] = t["listeners"].int
            }
        }
        return i
    }
}

struct AlbumInfo: Sendable {
    var listeners: Int?
    var plays: Int?
    var userPlays: Int?
    var tags: [String] = []
    var wiki: String?
    var url: String?
    var image: String?
    var tracks: [(title: String, secs: Int?)] = []

    static func load(artist: String, album: String, keptOnly: Bool = false) async -> AlbumInfo {
        var i = AlbumInfo()
        guard let j = try? await LastFM.shared.call("album.getinfo", ["artist": artist, "album": album, "autocorrect": "1"], fresh: 86400, keptOnly: keptOnly) else { return i }
        let a = j["album"]
        i.listeners = a["listeners"].int
        i.plays = a["playcount"].int
        i.userPlays = a["userplaycount"].int
        i.tags = a["tags"]["tag"].array.map { $0["name"].text.lowercased() }.filter { !$0.isEmpty }.prefix(6).map { $0 }
        i.wiki = Words.clean(a["wiki"]["summary"].string)
        i.url = a["url"].string
        i.image = Scrobble.bestImage(a["image"])
        i.tracks = a["tracks"]["track"].array.map { (title: $0["name"].text, secs: $0["duration"].int.flatMap { $0 > 0 ? $0 : nil }) }.filter { !$0.title.isEmpty }
        // Lengths learnt here count toward listening time too.
        let lengths = i.tracks.compactMap { t in t.secs.map { (artist, t.title, $0) } }
        if !lengths.isEmpty { Task { await HistoryDB.shared.keepLengths(lengths) } }
        return i
    }
}

extension TrackInfo {
    static func similar(_ s: Scrobble) async -> [Entry] {
        guard let j = try? await LastFM.shared.call("track.getsimilar", ["artist": s.artist, "track": s.title, "limit": "10", "autocorrect": "1"], fresh: 86400) else { return [] }
        return j["similartracks"]["track"].array.compactMap { t in
            let name = t["name"].text, artist = t["artist"]["name"].text
            guard !name.isEmpty, !artist.isEmpty else { return nil }
            return Entry(kind: .tracks, artist: artist, album: "", track: name, plays: t["playcount"].int ?? 0, image: Scrobble.bestImage(t["image"]))
        }
    }
}

// A cover for an artist he may never have played: his own most played album when he has, else the artist's top album
// on Last.fm (asked once, kept a month).
enum ArtistArt {
    // The covers found for artists he hasn't played, by name: album, address. On disk, for when Last.fm can't be asked.
    @MainActor private static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(LastFM.shared.mock ? "artist-covers-mock.json" : "artist-covers.json")
    @MainActor private static var kept: [String: [String]] = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: [String]].self, from: $0) } ?? [:]
    @MainActor private static var saving: Task<Void, Never>?
    @MainActor private static func keep(_ name: String, _ album: String, _ url: String) {
        let k = name.lowercased()
        guard kept[k] != [album, url] else { return }
        if kept.count > 1500 { kept.removeAll() }
        kept[k] = [album, url]
        guard saving == nil else { return }
        saving = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            saving = nil
            let all = kept, to = file
            Task.detached(priority: .utility) { if let d = try? JSONEncoder().encode(all) { try? d.write(to: to, options: .atomic) } }
        }
    }
    @MainActor static func known(_ name: String) -> ArtRef? { kept[name.lowercased()].flatMap { $0.count == 2 ? ArtRef(artist: name, album: $0[0], url: $0[1]) : nil } }
    static func ref(_ name: String) async -> ArtRef {
        if let c = await HistoryDB.reader.cover(of: name), c.url != nil { return ArtRef(artist: name, album: c.album, url: c.url) }
        if let j = try? await LastFM.shared.call("artist.gettopalbums", ["artist": name, "limit": "2", "autocorrect": "1"], fresh: 30 * 86400) {
            for a in j["topalbums"]["album"].array {
                let album = a["name"].text
                if !album.isEmpty, album != "(null)" {
                    let r = ArtRef(artist: name, album: album, url: Scrobble.bestImage(a["image"]))
                    if let u = r.url { await MainActor.run { keep(name, album, u) } }
                    return r
                }
            }
            return ArtRef(artist: name, album: "", url: nil)
        }
        // Last.fm away: the cover this artist was last seen with (12-23, thing 7: with it down every pick was a grey disc).
        if let k = await MainActor.run(body: { kept[name.lowercased()] }), k.count == 2 { return ArtRef(artist: name, album: k[0], url: k[1]) }
        return ArtRef(artist: name, album: "", url: nil)
    }
}

// Apple Music: the artist, album or song itself when Apple's store finds it, else a search for it there.
actor AppleMusic {
    static let shared = AppleMusic()
    private var known: [String: URL] = [:]
    private var next = Date.distantPast
    private let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("applemusic.json")
    init() {
        if let d = try? Data(contentsOf: file), let m = try? JSONDecoder().decode([String: String].self, from: d) { known = m.compactMapValues(URL.init(string:)) }
    }
    enum What: String { case artist = "musicArtist", album, song }
    // `now`: he is waiting on it (a press), so it goes straight out and gives up after two seconds, never behind the paced
    // look-ups of the pages (1.5 s apart each).
    func link(_ what: What, artist: String, title: String = "", now: Bool = false) async -> URL {
        let key = "\(what.rawValue)|\(artist.lowercased())|\(title.lowercased())"
        if let u = known[key] { return u }
        let term = title.isEmpty ? artist : "\(artist) \(title)"
        let search = URL(string: "https://music.apple.com/search?term=" + (term.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? ""))!
        guard !LastFM.shared.mock else { return search }
        let slot = now ? Date() : max(Date(), next); if !now { next = slot.addingTimeInterval(1.5) }
        let wait = slot.timeIntervalSinceNow
        if wait > 0, !now { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [URLQueryItem(name: "term", value: term), URLQueryItem(name: "entity", value: what.rawValue), URLQueryItem(name: "limit", value: "5")]
        var req = URLRequest(url: c.url!); if now { req.timeoutInterval = 2 }
        guard let (d, _) = try? await URLSession.shared.data(for: req), let o = try? JSONSerialization.jsonObject(with: d) else { return search }
        let want = artist.lowercased()
        let hits = J(o)["results"].array
        let hit = hits.first { $0["artistName"].text.lowercased() == want && (title.isEmpty || ($0[what == .song ? "trackName" : "collectionName"].text.lowercased().hasPrefix(title.lowercased()))) }
            ?? hits.first { $0["artistName"].text.lowercased() == want }
        let field = what == .artist ? "artistLinkUrl" : what == .album ? "collectionViewUrl" : "trackViewUrl"
        guard let s = hit?[field].string, let u = URL(string: s) else { return search }
        known[key] = u
        if let d = try? JSONEncoder().encode(known.mapValues(\.absoluteString)) { try? d.write(to: file, options: .atomic) }
        return u
    }
}

// A press on "play in Apple Music" (a row's ring, a hold menu's command): the ring fills at the press, Apple's store is asked
// for the thing itself for two seconds at most (else the search for it opens), and offline it says so rather than doing
// nothing or opening an empty Apple Music.
@MainActor @Observable final class MusicWay {
    static let shared = MusicWay()
    private(set) var opening: String?
    static func key(_ what: AppleMusic.What, _ artist: String, _ title: String) -> String { "\(what.rawValue)|\(artist)|\(title)" }
    func open(_ what: AppleMusic.What, artist: String, title: String = "") {
        let k = Self.key(what, artist, title), name = title.isEmpty ? artist : title
        guard opening != k else { return }
        withAnimation(.linear(duration: 0.08)) { opening = k }
        #if canImport(UIKit)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        HitchLog.shared.note("apple music press")
        #endif
        Task {
            defer { if opening == k { withAnimation(.linear(duration: W8.fadeOut)) { opening = nil } } }
            guard Net.shared.online else {
                try? await Task.sleep(nanoseconds: 250_000_000)
                PressNote.show("You’re offline. Apple Music opens \(name) once you’re connected.")
                return
            }
            let u = await AppleMusic.shared.link(what, artist: artist, title: title, now: true)
            #if canImport(UIKit)
            if !(await UIApplication.shared.open(u)) { PressNote.show("Apple Music didn’t open.") }
            #else
            _ = u
            #endif
        }
    }
}

// The way to Apple Music at a row's end: the play button Windows Phone 7's Music hub set beside every artist, album and song
// in its lists (a white ring, 2 px, the triangle in it), here opening it in Apple Music. (Before: a bare Apple glyph, then
// nothing but the hold menu.) Filled while it is opening.
struct PlayRing: View {
    let what: AppleMusic.What
    let artist: String
    var title = ""
    var body: some View {
        let on = MusicWay.shared.opening == MusicWay.key(what, artist, title)
        Button { if PinMenu.shared.swallowsTap() { return }; MusicWay.shared.open(what, artist: artist, title: title) } label: {
            Image(systemName: "play.fill").font(.system(size: 17)).offset(x: 1)
                .foregroundStyle(on ? .black : .white.opacity(0.8))
                .frame(width: 34, height: 34)
                .background { if on { Circle().fill(.white) } }
                // No ring at rest: a white ring at the end of every row of a list was the loudest thing in it, beside three
                // lines of words (12-23, the folded films' judge: "WP is two lines with air"). The glyph alone, where it was,
                // still 44 pt to the touch; pressed, the white disc answers as before. 17 pt: at 12 it read as a speck at the page's
                // edge, not a button (12-24).
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(Tilt())
        .accessibilityLabel("Play \(title.isEmpty ? artist : title) in Apple Music")
    }
}

// The hearts he pressed since the app opened, in order: what the loved shelf and the loved tile put in or take out at once.
struct LovedEdit { let artist: String; let title: String; let image: String?; let on: Bool; let at: Date; var was: Loved? = nil }
@MainActor @Observable final class LovedEdits {
    static let shared = LovedEdits()
    private(set) var list: [LovedEdit] = []
    // `back`: Last.fm didn't take it. An unlove put back stands where it stood, with its own date, not as a new love.
    func pressed(_ artist: String, _ title: String, on: Bool, back: Bool = false) {
        let k = Store.key(artist, title)
        let old = Loved.kept().first { Store.key($0.artist, $0.title) == k } ?? list.last { Store.key($0.artist, $0.title) == k && $0.was != nil }?.was
        let image = old?.image ?? Store.shared.recent.first { Store.key($0.artist, $0.title) == k }?.image
        let e = LovedEdit(artist: artist, title: title, image: image, on: on, at: Date(), was: on && !back ? nil : old)
        Loved.take(e)
        list.append(e)
    }
    // Over a list just read, which may be from before the last presses reached Last.fm.
    func over() { for e in list { Loved.take(e) } }
}

// Loved tracks, newest love first, every page of them; the last list shows at once while it's asked again.
struct Loved: Identifiable, Hashable, Sendable {
    var id: String { "\(artist)|\(title)" }
    let artist: String
    let title: String
    let image: String?
    let when: Date?
    // Read from the disk and parsed once, then kept until load() brings a fresh page: a tile's @State seeded with it ran this
    // (500 songs' JSON) in every init of its view, and a fold or turn made every Start tile again (run 134 posture stalls:
    // Loved.kept under DiskCache; run 137: still there a minute in, when a 60 s memo had lapsed). A heart
    // pressed here changes it too (take).
    nonisolated(unsafe) private static var memo: [Loved]?
    private static let memoLock = NSLock()
    static func kept() -> [Loved] {
        memoLock.lock(); defer { memoLock.unlock() }
        if let m = memo { return m }
        let list = (LastFM.shared.kept("user.getlovedtracks", ["limit": "500", "page": "1"])?.0).map(parse) ?? []
        memo = list
        return list
    }
    static func take(_ e: LovedEdit) { let now = edited(kept(), e); memoLock.withLock { memo = now } }
    static func edited(_ l: [Loved], _ e: LovedEdit) -> [Loved] {
        let k = Store.key(e.artist, e.title)
        var out = l.filter { Store.key($0.artist, $0.title) != k }
        guard e.on else { return out }
        let item = e.was ?? Loved(artist: e.artist, title: e.title, image: e.image, when: e.at)
        out.insert(item, at: out.firstIndex { ($0.when ?? .distantPast) <= (item.when ?? .distantPast) } ?? out.count)
        return out
    }
    static func parse(_ j: J) -> [Loved] {
        j["lovedtracks"]["track"].array.compactMap { t in
            let artist = t["artist"]["name"].text, title = t["name"].text
            guard !artist.isEmpty, !title.isEmpty else { return nil }
            return Loved(artist: artist, title: title, image: Scrobble.bestImage(t["image"]), when: t["date"]["uts"].int.map { Date(timeIntervalSince1970: TimeInterval($0)) })
        }
    }
    static func load() async -> [Loved]? {
        guard let j = try? await LastFM.shared.call("user.getlovedtracks", ["limit": "500", "page": "1"]) else { return nil }
        var all = parse(j)
        memoLock.withLock { memo = all }
        await MainActor.run { LovedEdits.shared.over() }
        let pages = j["lovedtracks"]["@attr"]["totalPages"].int ?? 1
        if pages > 1 {
            for p in 2...min(pages, 20) {
                guard let k = try? await LastFM.shared.call("user.getlovedtracks", ["limit": "500", "page": "\(p)"], fresh: 3600) else { break }
                all += parse(k)
            }
        }
        return all
    }
}

// Last.fm's own weeks (Sunday to Sunday), for "any week".
struct ChartWeek: Identifiable, Hashable, Sendable {
    var id: Int { from }
    let from: Int
    let to: Int
    // A stretch he chose himself (any days, the past day): said by this name rather than as one of Last.fm's weeks.
    var name: String? = nil
    var chosen: Bool { name != nil }
    var label: String {
        if let name { return name }
        // Last.fm's weeks turn at Sunday noon: said as Sunday to Saturday, so two weeks never share a day.
        let a = Date(timeIntervalSince1970: TimeInterval(from)), b = Date(timeIntervalSince1970: TimeInterval(to - 86400))
        let sameMonth = Calendar.current.isDate(a, equalTo: b, toGranularity: .month)
        return a.formatted(.dateTime.month(.abbreviated).day()) + " – " + (sameMonth ? b.formatted(.dateTime.day()) : b.formatted(.dateTime.month(.abbreviated).day()))
    }
    var year: Int { Calendar.current.component(.year, from: Date(timeIntervalSince1970: TimeInterval(from))) }
    @MainActor static func load() async -> [ChartWeek] {
        guard let j = try? await LastFM.shared.call("user.getweeklychartlist", fresh: 86400) else { return [] }
        return j["weeklychartlist"]["chart"].array.compactMap { c in
            guard let f = Int(c["from"].text), let t = Int(c["to"].text) else { return nil }
            return ChartWeek(from: f, to: t)
        }
        // Last.fm lists every week since it began; only his count.
        .filter { $0.to > since }
        .sorted { $0.from > $1.from }
    }
    // His first week: his first play, else when he joined.
    @MainActor private static var since: Int {
        let joined = Store.shared.profile.map { Int($0.registered.timeIntervalSince1970) } ?? 0
        return joined
    }
}

// Before his whole history is on the phone, a stretch it doesn't reach yet is asked of Last.fm's own charts (no movement,
// no listening time: those need the plays themselves).
enum RemoteChart {
    static func top(_ kind: Kind, period: String?, week: ChartWeek?) async -> [Entry] {
        let method: String, root: String, item: String
        var params: [String: String] = ["limit": "50"]
        if let week {
            method = ["user.getweeklyartistchart", "user.getweeklyalbumchart", "user.getweeklytrackchart"][kind.rawValue]
            root = ["weeklyartistchart", "weeklyalbumchart", "weeklytrackchart"][kind.rawValue]
            params["from"] = "\(week.from)"; params["to"] = "\(week.to)"
        } else {
            method = ["user.gettopartists", "user.gettopalbums", "user.gettoptracks"][kind.rawValue]
            root = ["topartists", "topalbums", "toptracks"][kind.rawValue]
            params["period"] = period ?? "overall"
        }
        item = ["artist", "album", "track"][kind.rawValue]
        guard let j = try? await LastFM.shared.call(method, params, fresh: 1800) else { return [] }
        var out: [Entry] = []
        for x in j[root][item].array {
            let name = x["name"].text
            let artist = kind == .artists ? name : (x["artist"]["name"].string ?? x["artist"]["#text"].string ?? x["artist"].text)
            let album = kind == .albums ? name : ""
            out.append(Entry(kind: kind, artist: artist, album: album, track: kind == .tracks ? name : "", plays: x["playcount"].int ?? 0, image: Scrobble.bestImage(x["image"]), rank: out.count + 1))
        }
        if kind == .artists || kind == .tracks {
            for i in out.indices { if let c = await HistoryDB.reader.cover(of: out[i].artist) { out[i] = out[i].with(album: c.album, image: c.url) } }
        }
        return out
    }
}
