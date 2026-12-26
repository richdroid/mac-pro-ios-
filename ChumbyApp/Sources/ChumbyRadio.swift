import Foundation
import Combine

// Internet radio on the Chumby (2026-12-25): music other than Pandora, controlled from this app. The Mac runs it: it finds stations, keeps his favourites, fetches the station he picks and hands
// the Chumby a stream its player can play; the Chumby plays it at his listening volume and keeps clear of every alarm
// by itself (it ends the radio three minutes before a ring, and says so). The phone only asks the Mac, so it works from
// anywhere the Mac is reached. Nothing here draws: the views are in ChumbyRadioViews.swift.
struct RadioStation: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var url: String
    var tags: String?
    var country: String?
    var codec: String?
    var bitrate: Int?
    var hls: Int?
    var logo: String?
    // from the Mac only: whether it is a favourite, and the steady link an alarm can play
    var fav: Bool?
    var wake: String?
    // "Jazz · France · MP3 128": what tells two stations of one name apart
    var detail: String {
        var parts: [String] = []
        if let t = tags, !t.isEmpty { parts.append(t.split(separator: ",").prefix(2).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: ", ")) }
        if let c = country, !c.isEmpty { parts.append(c) }
        if let c = codec, !c.isEmpty, c != "UNKNOWN" { parts.append((bitrate ?? 0) > 0 ? "\(c) \(bitrate ?? 0)" : c) }
        return parts.joined(separator: " · ")
    }
    static func == (a: RadioStation, b: RadioStation) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

struct RadioNow: Decodable, Equatable {
    var state = "stopped"            // starting | playing | paused | stopped
    var station: RadioStation?
    var title = ""
    var artist = ""
    var art = ""                     // a picture's key on the Mac ("" for none)
    var note = ""                    // why it stopped by itself, or why it can't be reached
    var sound = false                // the Chumby's player is really decoding
    init() {}
    enum Keys: String, CodingKey { case state, station, title, artist, art, note, sound }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Keys.self)
        state = (try? c.decode(String.self, forKey: .state)) ?? "stopped"
        station = try? c.decode(RadioStation.self, forKey: .station)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        artist = (try? c.decode(String.self, forKey: .artist)) ?? ""
        art = (try? c.decode(String.self, forKey: .art)) ?? ""
        note = (try? c.decode(String.self, forKey: .note)) ?? ""
        sound = (try? c.decode(Bool.self, forKey: .sound)) ?? false
    }
    static func == (a: RadioNow, b: RadioNow) -> Bool {
        a.state == b.state && a.station?.id == b.station?.id && a.title == b.title && a.artist == b.artist && a.art == b.art && a.note == b.note && a.sound == b.sound
    }
    // on the card: playing, starting, or paused with a station to go back to
    var live: Bool { station != nil && (state == "playing" || state == "starting" || state == "paused") }
    var going: Bool { state == "playing" || state == "starting" }
}

enum RadioAPI {
    struct Answer: Decodable {
        var ok: Bool?
        var error: String?
        var now: RadioNow?
        var favs: [RadioStation]?
        var stations: [RadioStation]?
    }
    enum Trouble: LocalizedError {
        case noAnswer, refused(Int), garbled, said(String)
        var errorDescription: String? {
            switch self {
            case .noAnswer: return "Can’t reach the Mac."
            case .refused(let code): return code == 403 ? "The Mac turned the request away." : code == 404 ? "The Mac doesn’t have the radio yet." : "The Mac answered with an error (\(code))."
            case .garbled: return "The Mac answered, but not about the radio."
            case .said(let why): return why
            }
        }
    }
    // The Mac's address (baked in at signing, as for pins and the Mac's songs); a test gives its own.
    static var address: () -> String = { MacMusic.address }
    static var known: Bool { URL(string: address())?.host != nil }
    // "Use as an alarm sound" is shown only when switched on (RadioAlarmOn, project.yml): off until proven end to end.
    static var alarmSoundOn: Bool { Bundle.main.object(forInfoDictionaryKey: "RadioAlarmOn") as? Bool == true }
    static func request(_ path: String, method: String = "GET", body: Data? = nil, timeout: TimeInterval = 15) -> URLRequest? {
        let a = address()
        guard let base = URL(string: a), let host = base.host,
              let url = URL(string: a.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/api/chumby/radio" + path) else { return nil }
        var r = URLRequest(url: url); r.httpMethod = method; r.timeoutInterval = timeout; r.cachePolicy = .reloadIgnoringLocalCacheData
        r.setValue("\(base.scheme ?? "https")://\(host)\(base.port.map { ":\($0)" } ?? "")", forHTTPHeaderField: "Origin")
        r.setValue("1", forHTTPHeaderField: "x-dash")
        if let body { r.httpBody = body; r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return r
    }
    // One request. An answer with "ok": false is the Mac's own sentence, and comes back whole (it carries what plays now).
    static func ask(_ path: String, method: String = "GET", body: [String: Any]? = nil, timeout: TimeInterval = 15) async throws -> Answer {
        let data = try body.map { try JSONSerialization.data(withJSONObject: $0) }
        guard let r = request(path, method: method, body: data ?? (method == "POST" ? Data("{}".utf8) : nil), timeout: timeout) else { throw Trouble.noAnswer }
        let d: Data, resp: URLResponse
        do { (d, resp) = try await URLSession.shared.data(for: r) }
        catch let e as URLError where e.code == .cancelled { throw CancellationError() }
        catch is CancellationError { throw CancellationError() }
        catch { throw Trouble.noAnswer }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Trouble.refused(code) }
        guard let a = try? JSONDecoder().decode(Answer.self, from: d) else { throw Trouble.garbled }
        return a
    }
    static func json(_ s: RadioStation) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(s))) as? [String: Any] ?? [:]
    }
}

// What the app knows of the radio: what plays, his favourites, what is being asked. One for the whole app.
@MainActor final class RadioStore: ObservableObject {
    static let shared = RadioStore()
    @Published private(set) var now = RadioNow()
    @Published private(set) var favs: [RadioStation] = []
    @Published private(set) var loaded = false
    // The station just asked for (shown as starting at once), and a press on its way: "pause", "next", ...
    @Published private(set) var asking: RadioStation?
    @Published private(set) var pressed: String?
    // Why the last thing he asked for didn't happen (kept until put away or the next press), and a search's failure.
    @Published var trouble: String?
    @Published private(set) var results: [RadioStation] = []
    @Published private(set) var searching = false
    @Published private(set) var searched = ""
    @Published var searchTrouble: String?
    // Why the Mac can't be asked, once that is sure ("Can’t reach the Mac."); nil while it answers.
    @Published private(set) var away: String?
    private var firstMiss: Date?
    static let patience: TimeInterval = 25
    private var serial = 0
    private var held: Date = .distantPast     // readings are not taken over a press just made

    // What the card shows: the station asked for from the press, then what the Mac says.
    var shown: RadioNow {
        guard let a = asking else { return now }
        var n = RadioNow(); n.state = "starting"; n.station = a
        return n
    }
    var busy: Bool { asking != nil || pressed != nil }
    func isFav(_ s: RadioStation) -> Bool { favs.contains { $0.id == s.id } }

    private func take(_ a: RadioAPI.Answer) {
        if let n = a.now, n != now { now = n }
        let mark: (RadioStation) -> String = { $0.id + "|" + $0.name + "|" + ($0.wake ?? "") }
        if let f = a.favs, f.map(mark) != favs.map(mark) { favs = f }
        if !loaded { loaded = true }
        firstMiss = nil
        if away != nil { away = nil }
    }
    // One reading. False when the Mac didn't answer.
    @discardableResult func load() async -> Bool {
        guard RadioAPI.known else { return false }
        let mine = serial
        let a: RadioAPI.Answer
        do { a = try await RadioAPI.ask("", timeout: 10) }
        catch is CancellationError { return false }
        catch {
            // Said only once nothing has answered for a while (opening away from home, the way to the Mac takes a few
            // seconds to wake); a Mac that answers "not here" is said at once.
            let began = firstMiss ?? Date(); firstMiss = began
            var patient = true
            if case RadioAPI.Trouble.noAnswer = error { patient = Date().timeIntervalSince(began) >= Self.patience }
            if patient, away != error.localizedDescription { away = error.localizedDescription }
            return false
        }
        guard a.ok == true else { return false }
        // an answer from before a press says what was, not what is
        if mine == serial, !busy, Date() >= held { take(a) }
        return true
    }
    // A press: the Mac's answer is what happened. Only the newest press speaks.
    private func send(_ what: String, body: [String: Any]? = nil, mark: String, station: RadioStation? = nil, timeout: TimeInterval = 40) async {
        serial += 1
        let mine = serial
        trouble = nil
        if let station { asking = station } else { pressed = mark }
        defer { if mine == serial { asking = nil; pressed = nil; held = Date().addingTimeInterval(1) } }
        do {
            let a = try await RadioAPI.ask("/" + what, method: "POST", body: body, timeout: timeout)
            guard mine == serial else { return }
            take(a)
            if a.ok != true { trouble = a.error ?? "The Mac didn’t do it." }
        } catch is CancellationError {
        } catch {
            guard mine == serial else { return }
            trouble = Self.words(what, station, error)
        }
    }
    static func words(_ what: String, _ station: RadioStation?, _ error: Error) -> String {
        let why = error.localizedDescription
        switch what {
        case "play", "resume", "next", "prev": return station.map { "“\($0.name)” didn’t start. \(why)" } ?? "It didn’t start. \(why)"
        case "pause", "stop": return "\(why) The radio may still be playing."
        default: return why
        }
    }
    func play(_ s: RadioStation) async {
        // a favourite goes by its id (the Mac's own copy of it); a search result goes whole
        await send("play", body: isFav(s) ? ["id": s.id] : ["station": RadioAPI.json(s)], mark: "play", station: s)
    }
    func resume() async { if let s = now.station { await send("resume", mark: "play", station: s) } }
    func pause() async { await send("pause", mark: "pause") }
    func stop() async { await send("stop", mark: "stop") }
    func next() async { await send("next", mark: "next") }
    func previous() async { await send("prev", mark: "prev") }
    // Another kind of music was asked for on the Chumby: the radio gives way without a word.
    func giveWay() async { if now.going || asking != nil { await send("stop", mark: "stop"); trouble = nil } }
    func setFav(_ s: RadioStation, _ on: Bool) async {
        // shown at the press, and put back if the Mac didn't keep it
        let was = favs
        if on { if !isFav(s) { favs.append(s) } } else { favs.removeAll { $0.id == s.id } }
        results = results.map { var r = $0; if r.id == s.id { r.fav = on }; return r }
        do {
            let a = try await RadioAPI.ask("/fav", method: "POST", body: ["station": RadioAPI.json(s), "on": on])
            if a.ok == true { take(a) } else { favs = was; trouble = a.error ?? "The Mac didn’t keep it." }
        } catch is CancellationError {
        } catch { favs = was; trouble = "“\(s.name)” wasn’t \(on ? "added" : "removed"). \(error.localizedDescription)" }
    }
    func clearSearch() { searchSerial += 1; results = []; searched = ""; searching = false; searchTrouble = nil }
    private var searchSerial = 0
    func search(_ text: String) async {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { clearSearch(); return }
        searchSerial += 1
        let mine = searchSerial
        searching = true; searchTrouble = nil
        defer { if mine == searchSerial { searching = false } }
        var c = URLComponents(); c.queryItems = [URLQueryItem(name: "q", value: q)]
        do {
            let a = try await RadioAPI.ask("/search?" + (c.percentEncodedQuery ?? ""), timeout: 20)
            guard mine == searchSerial else { return }
            if a.ok == true { results = a.stations ?? []; searched = q }
            else { searchTrouble = a.error ?? "The search didn’t work." }
        } catch is CancellationError {
        } catch { if mine == searchSerial { searchTrouble = error.localizedDescription } }
    }
    // The Mac's own note (why the radio stopped by itself) is put away here; the next reading may bring a new one.
    func putAway() {
        trouble = nil
        guard !now.note.isEmpty else { return }
        now.note = ""
        Task { _ = try? await RadioAPI.ask("/seen", method: "POST") }
    }
}
