import Foundation

// What stands round the functions extract.py cuts out: a Mac that answers what the test says, when it says, and nothing that decides.
struct Animation { static func easeOut(duration: Double) -> Animation { Animation() } }
func withAnimation<T>(_ a: Animation, _ f: () throws -> T) rethrows -> T { try f() }
@MainActor enum PicLog { static func note(_ s: String) {} }
@MainActor final class Hand { static let shared = Hand(); @discardableResult func free() async -> Bool { false } }
@MainActor final class WatchedMarks { static let shared = WatchedMarks(); func listed(_ r: [MediaRow]) {} }
enum MediaSource: String { case stremio, mint; func endpoint(_ q: String) -> String { "home" } }
extension MediaItem { var stremioRef: (type: String, imdb: String, video: String?)? { ("movie", id, nil) } }
@MainActor enum TVBridge {
    static let address = "http://127.0.0.1"  // the sample Mac: the store keeps nothing on disk
    static func url(_ p: String) -> URL? { URL(string: address + "/" + p.replacingOccurrences(of: "/api/tv/", with: "")) }
    // Silent: every line opens and hangs, till its time is up. `waits` stands for the 20 s.
    static var silent = false, waits = 0.6, asks: [String] = []
    static func data(_ u: URL?, timeout: TimeInterval) async -> Data? {
        asks.append(u?.lastPathComponent ?? "")
        if silent { await pause(waits); return nil }
        await pause(0.02)
        let row = (1...9).map { #"{"title":"Film \#($0)","subtitle":"","art":"","id":"\#(u!.lastPathComponent)\#($0)","kind":"movie"}"# }.joined(separator: ",")
        return Data(#"{"rows":[{"title":"Continue watching","items":[\#(row)]}]}"#.utf8)
    }
}
struct StremioStream: Equatable { let token: String }
@MainActor final class StreamCache {
    static let shared = StreamCache()
    var kept: [StremioStream]?, answer: [StremioStream]?, asks: [Bool] = []
    func inHand(type: String, imdb: String, video: String) -> [StremioStream]? { kept }
    func streams(type: String, imdb: String, video: String, again: Bool) async -> [StremioStream]? { asks.append(again); await pause(0.02); return answer }
}
@MainActor final class TVModel { static weak var current: TVModel?; func listedAnew() {}; func shelfMoves() {}; static let unreachedWord = "Can’t reach the TV"; static let unreachableAfter: TimeInterval = 25 }
@MainActor final class TitleState {
    var note: (text: String, at: Date)?, isSeries = true, meta: Int? = 1, episodesFailed = false, episodesEmpty = false
    var noStreams = false, streamsUnreachable = false, finding = false, streams: [StremioStream] = [], video: String? = "tt1:2:9"
    var ref: (type: String, imdb: String, video: String?)? { ("series", "tt1", video) }
    var episodeAsks = 0
    func set(_ l: [StremioStream]) { streams = l }
    func loadEpisodes(_ m: TVModel) async { episodeAsks += 1 }
}
struct TVStatus { struct Music: Equatable { var title = "", artist = "", album = "", art = "", playing = true, position = 0.0, duration = 0.0, sampledAt = 0.0 } }
// The song on the TV, and whether it can be reached: the clock's own code is the app's (SongModel, Extracted.swift).
@MainActor final class Song: SongModel {}
extension SongModel {
    static func tvOut(_ m: SongModel) -> Bool { m.world.out }
    var staleStatus: Bool { false }
    var starting: Int? { nil }
    var videoIsCurrent: Bool { false }
    var nowMusic: TVStatus.Music? { world.music }
    var reachDoubted: Bool { world.doubted }
    func load() async {}
    func firstWordSinceReturn(_ d: Date) async {}
    func turnLanded() async {}
    func silentReturn(_ d: Date) -> Bool { false }
    func heardSince(_ d: Date) -> Bool { false }
    func noteUnanswered(_ w: String?) {}
}
@MainActor final class World { var out = false, doubted = false, music = TVStatus.Music() }
@MainActor final class Words { var held = false, detail: MusicDetail?, line = -1 }
func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
