import Foundation
import CoreGraphics

// What stands around the functions extract.py cuts out: a Mac that answers what the test says, a TV that shows what the
// test says, and a count of what was sent. Nothing here decides anything about a throw.
struct Animation { static func easeOut(duration: Double) -> Animation { Animation() } }
func withAnimation<T>(_ a: Animation, _ f: () throws -> T) rethrows -> T { try f() }
struct MediaItem: Hashable {
    var title: String, subtitle = "", art = "", id = "", kind = "movie", progress: Double? = nil, resume: Int? = nil, slug: String? = nil
    var isYouTube: Bool { kind == "youtube" }
    var shownSubtitle: String { subtitle }
    var stremioRef: (type: String, imdb: String, video: String?)? {
        if id.hasPrefix("stremio:///detail/") {
            let p = id.dropFirst(18).split(separator: "/").map(String.init)
            guard p.count >= 2 else { return nil }
            return (p[0], p[1], p.count > 2 ? p[2].removingPercentEncoding : nil)
        }
        return id.hasPrefix("tt") ? (kind == "series" ? "series" : "movie", id, nil) : nil
    }
}
struct StremioStream: Hashable {
    var token: String, name = "", description = "", quality: String? = "1080p", dubbed: Bool? = nil, stalled: Bool? = nil, gb: Double? = nil, huge: Bool? = nil, place: Int? = nil
    var source: SourceRule.Source { SourceRule.Source(addon: name, quality: quality ?? "", file: description) }
    var isPick: Bool { token.isEmpty }
}
struct StremioEpisode: Hashable { let id: String, season: Int, episode: Int, name: String, thumb: String; var runtime: Int? = nil }
struct StremioMeta { var about = ""; var episodes: [StremioEpisode] }
struct RecentFlick { var title: String, art: String, imdb: String, type: String, video: String?, episode: String?, at: Date }
@MainActor final class RecentFlicks { static let shared = RecentFlicks(); var list: [RecentFlick] = []; func add(_ r: RecentFlick) { list.insert(r, at: 0) } }
enum MediaSource { case stremio, mint }
struct FlickTarget { let item: MediaItem; let source: MediaSource; var lineage = UUID(); var send: (String, [String: Any])?, lands: String?, sent: (() -> Void)?; init(item: MediaItem, source: MediaSource) { self.item = item; self.source = source } }
struct MediaRow { var title: String, items: [MediaItem] }
@MainActor final class BrowseStore { static let s = BrowseStore(); static func shared(_ m: MediaSource) -> BrowseStore { s }; var rows: [MediaRow] = [] { didSet { TVModel.current?.listedAnew(); TVModel.current?.shelfMoves() } } }
@MainActor final class NextUp {
    struct Series: Equatable { let imdb: String, title: String, art: String, current: String }
    static let shared = NextUp()
    static var metas: [String: StremioMeta] = [:]
    static func cached(_ i: String) -> StremioMeta? { metas[i] }
    static func link(_ imdb: String, _ video: String) -> String { "stremio:///detail/series/\(imdb)/" + video.replacingOccurrences(of: ":", with: "%3A") }
    var series: Series?
    func forget() {}
}
@MainActor enum PlayedStream { static var files: [String: String] = [:]; static func set(_ k: String, _ f: String) { files[k] = f }; static func file(_ k: String) -> String? { files[k] }; static func setSource(_ k: String, _ s: SourceRule.Source) {} }
@MainActor final class ImageStore { static let shared = ImageStore(); func ready(_ u: URL) -> Bool { true }; func prepare(_ u: URL) async {} }
@MainActor final class WatchedMarks { static let shared = WatchedMarks(); func sent(_ imdb: String, video: String?) {} }
@MainActor enum TriedStreams { static var last: [String]? }
@MainActor final class HeardBox { var yes = false; var stepped = false; var unheard = false; var noMac = false; var asked = 0; var ever = false }
@MainActor enum HandLog { static let on = true; static var lines: [String] = []; static func note(_ s: String) { lines.append(s) } }
@MainActor final class FlickClock { static var current = FlickClock(); static func begin() {}; func mark(_ s: String) {}; func finished() {} }
enum FlickReceipt {
    static func stamped(_ b: [String: Any]) -> [String: Any] { b }
    static func thrown(_ b: [String: Any], velocity v: CGSize) -> [String: Any] { b }
    static func again(_ b: [String: Any]?) -> [String: Any]? { b }
    @MainActor static func drop(_ id: String) {}
}
@MainActor enum FlickAttempt { static func takeReceipt() -> [String: Any]? { ["id": UUID().uuidString, "title": "Heat"] } }
@MainActor final class StreamCache { static let shared = StreamCache(); var none: Set<String> = []; func inHand(type: String, imdb: String, video: String) -> [StremioStream]? { none.contains(video) ? nil : [] }; func forget(type: String, imdb: String, video: String) {}; func streams(type: String, imdb: String, video: String, again: Bool) async -> [StremioStream]? { nil } }
@MainActor enum ShelfSend { static var restart: String? }
@MainActor final class TitleState {
    var item: MediaItem, meta: StremioMeta?, episode: StremioEpisode?, season = 0, streams: [StremioStream] = [], failed: Set<String> = [], chose: (over: Bool, at: Date)?, chosen: String?, ownTick: String?
    var sentToken: String? { didSet { if sentToken != nil { picked = true } } }
    var sentAt = Date.distantPast, playedAt: Date?, failedAt = Date.distantPast, note: String?, picked = false, hadOn = false, thrownRow: StremioEpisode?, acts = 0
    init(_ i: MediaItem, _ m: StremioMeta, at e: StremioEpisode?) { item = i; meta = m; episode = e }
    func findStreams() async {}
    var ref: (type: String, imdb: String, video: String?)? { item.stremioRef }
    var video: String? { episode?.id }
    var isSeries: Bool { ref?.type == "series" }
    var progress: Double? { ShelfSend.progress(cardItem) }
    var finding = false, noStreams = false, streamsUnreachable = false, listFor: String?, listIn: String?
    func set(_ l: [StremioStream]) { streams = l }
}

struct TVStatus: Equatable {
    struct Session: Equatable {
        var pkg = "com.stremio.one", playing = true, description: [String] = [], position: Double? = nil, duration: Double? = nil, sampledAt: Double? = nil
        var show: String? = nil, season: Int? = nil, episode: Int? = nil, streamFile: String? = nil, streamOf: String? = nil
        var showName: String { show ?? description.first ?? "" }
        var seasonEpisode: (season: Int, episode: Int)? { if let season, let episode { return (season, episode) }; return nil }
        static func sameName(_ a: String, _ b: String) -> Bool { !a.isEmpty && a.lowercased() == b.lowercased() }
        func isShow(_ t: String) -> Bool { Self.sameName(showName, t) }
    }
    struct Start: Equatable { var imdb: String?, video: String?, token: String?, phase: String? }
    struct Music: Equatable { var title = "", artist = "" }
    struct LastStart: Equatable { var result: String?, token: String?, at: Double? }
    var online = true, app: String? = nil, music: Music? = nil, session: Session? = nil, starting: Start? = nil, lastStart: LastStart? = nil
}

// The Mac, as the test has it: each send in turn is handed to `answer`, which says the steps and then the end.
struct Send { let n: Int; let body: [String: Any]; var again: Bool { body["again"] != nil } }
enum TVBridge {
    struct Unseen: Error {}
    struct Covered: Error {}
    struct Over: Error {}
    struct NoStreams: Error {}
    struct DidNotStart: Error {}
    struct Gone: Error {}
    struct TVDown: Error { let reason: String }
    struct Reanswer: Error { let was: Error; var ago: Double? = nil }
    enum Reach: Equatable { case none, old, up(starting: Bool, seen: Bool) }
    @MainActor static var saysGot = true, firstWordWithin = 3.0, sends: [Send] = [], tv = TVStatus()
    typealias Say = @MainActor (String) -> Void
    @MainActor static var answer: (Send, Say) async throws -> [String: Any] = { _, _ in throw URLError(.networkConnectionLost) }
    @MainActor static var reachable = Reach.up(starting: false, seen: false)
    @MainActor static func reach(id: String?, imdb: String?, timeout: TimeInterval = 4) async -> Reach { reachable }
    @MainActor static func status(timeout: TimeInterval) async -> TVStatus? { tv }
    @MainActor static func post(_ p: String, _ b: [String: Any], timeout: Double = 5) async throws -> Data {
        plain.append(p); try await plainAnswer(plain.count); return Data()
    }
    // A video or link: one answer, at its end.
    @MainActor static var plain: [String] = [], plainAnswer: (Int) async throws -> Void = { _ in }
    // "got" opens the line, as the real one's first word does; every other word is a step.
    @MainActor static func playStream(_ body: [String: Any], timeout: TimeInterval = 60, opened: @escaping @MainActor (Bool) -> Void, phase: @escaping @MainActor (String) -> Void) async throws -> Data {
        let s = Send(n: sends.count + 1, body: body)
        sends.append(s)
        let a = try await answer(s) { w in if w == "got" { opened(true) } else { phase(w) } }
        opened(true)
        return try JSONSerialization.data(withJSONObject: a)
    }
}

// What he feels: each landing and each failure, in order.
@MainActor final class Hand {
    static let shared = Hand(); var lifted: String?, swelling: String?
    func free() async { while lifted != nil || swelling != nil { try? await Task.sleep(nanoseconds: 10_000_000) } }
}
@MainActor enum HandFeel { static var felt: [String] = []; static func landing(_ w: String) { felt.append("landed") }; static func failed(_ w: String) { felt.append("failed") } }

// The model's own state. Everything a start goes through is the app's own (extract.py); here is what lies around it: no
// flight to wait for, no picture, and a reading that is the TV as the test has it now, followed as publish follows one.
@MainActor final class TVModel {
    struct Starting: Equatable {
        var title: String, art = "", line: String? = nil, phase: String? = nil, since = Date(), failed = false, played = false, landed = false, switching = false, token: String? = nil
        var phaseAt = Date(), tryKind: String? = nil, tries = 1, note: String? = nil, againWhy: String? = nil, unheard = false, lands: String? = nil, was = ""
    }
    enum Resend { case press, join }
    static weak var current: TVModel?
    static let unreachedWord = "Can’t reach the TV", lostWord = "That didn’t reach the TV", coveredWord = "Something else is on"
    // `cleared`: how often the start was let go, a frame of it or for good.
    var cleared = 0
    var starting: Starting? { didSet {
        if starting == nil, oldValue != nil { cleared += 1 }
        // A failure with its words taken from under it: drawn once like that, the lip says "Didn’t start" of a start on its way.
        if let s = starting, s.failed, s.note == nil, oldValue?.failed == true, oldValue?.note != nil { wordless += 1 }
    } }
    var wordless = 0
    var startingTarget: FlickTarget?, startingAvoid: Set<String> = [], shelfStart: Task<Void, Never>?, resend: ((Resend) -> Void)?
    var startFlick: String?, calledOff = false
    var status: TVStatus?, staleStatus = false, reachable = true, endedLost = false, startOpen = false, away = false, mirrorLive = true
    var heardAs: (imdb: String, video: String?, mark: String)?, failure: (id: UUID, at: Date)?, tvReadAt = Date.distantPast
    var ahead: [String: Ahead] = [:], aheadAt: [String: Date] = [:], aheadOn: String?, shelfChecks = 0, aheadWaits: Task<Void, Never>?
    var lefts: [Left] = [], seenOn: (session: TVStatus.Session, heard: Date)?, leftTurn = 0, sentOver: (item: MediaItem, spot: Double)?
    var landedToken: String?, landWait: UUID?, landingDue: Date?, playedLineage: UUID?, readFirstFor: UUID?, startEndedAt = Date.distantPast, rejoinedAt = Date.distantPast, landedAt = Date.distantPast
    var unheardEnd: (imdb: String, video: String?, token: String?, at: Date, item: MediaItem?, again: () -> Void)?
    var videoIsCurrent: Bool { status?.session != nil }
    static func mark(_ s: TVStatus.Session) -> String { s.description.joined() }
    func whenLanded(_ f: @escaping () -> Void) { f() }
    func standIn(_ a: String) {}
    func holdPlay(_ on: Bool) {}
    func setMirror(_ on: Bool) {}
    func outByThrow() {}
    static func tvOut(_ m: TVModel) -> Bool { !m.reachable }
    var thrownArt: (title: String, line: String?, art: String)?, startGot = false, sendOut: UUID?, plainOut: PlainOut?
    // What is said and watched of a song or a press: not this test's.
    func say(_ w: String) {}; func watchPress(_ p: String) {}; func pressEnded(since: Date) -> Bool { false }; func songSent(_ t: String, was: String, what: String) {}
    func startArt(_ s: Starting) -> String { s.art }
    // What is said of a TV that isn't there has its own rule and its own tests (OutRule, ci/throw-tests).
    func watchReach(_ lineage: UUID, title: String) {}
    func wasAway(since d: Date) -> Bool { away }
    // A reading taken now says when: a film left alone keeps the time the test gave it.
    func load() async {
        var s = TVBridge.tv
        if s.session != nil, s.session?.sampledAt == nil { s.session?.sampledAt = Date().timeIntervalSince1970 * 1000 }
        let changed = s != status
        status = s; tvReadAt = Date()
        if changed { followStart(s) }
        rejoinIfStarting(s)
        #if !OLD
        settleFailure(s)
        #endif
        landIfNamed()
    }
}
#if OLD
extension TVModel { func hasPlayed(_ l: UUID) -> Bool { playedLineage == l }; func startForgotten() {}; func failureStands() {} }
#endif
