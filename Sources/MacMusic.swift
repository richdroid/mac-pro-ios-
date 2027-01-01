import SwiftUI
#if os(iOS)
import MediaPlayer
import AVKit
#endif

// Music on the Mac (Richard, 2026-11-25: "with the airplay thing i want it to make the bluetooth connection open apple
// music lyrics on its own … and disconnect when music is done so i can use the speaker with other devices", "controlled
// by phone"; 11-28: "display goes on, lyrics are on, I can control it with my phone in whatever capacity, and then I stop
// the AirPlay and it disconnects from my speaker, display goes off … I can continue on my phone if possible").
// AirPlaying to "Mac Pro" starts it all by itself. This is its card on the Dashboard tab:
//   no session  how it starts (AirPlay to Mac Pro, with the system's own AirPlay button), Lyrics by hand, the speaker
//   a session   a Now Playing card on the cover's blurred colours (12-05): the cover, the song, where it is, the keys,
//               the volume, Lyrics, the speaker and AirPlay; Continue on iPhone and End under More. Every press shows
//               at once and the Mac's reads reconcile it (Richard, 12-05: "the controls ... r broken and slow").
//   just ended  "Disconnected · HK Invoke is free" for a minute
// Play/pause and skips go to the phone's own Music when it is the one AirPlaying that song (the Mac follows it); else
// to Music on the Mac. Bridge: GET /api/mac/music/session (macsession.js, machandoff.js), POST /api/mac/music/{session,
// lyrics,speaker,volume,control,continue}, GET /api/mac/audio (preferred), POST /api/mac/audio/{select,disconnect}.
// An older bridge without the session route: GET /api/mac/music/now, the two switches as before. Hidden without either.

struct MacSession: Decodable, Equatable {
    struct Song: Decodable, Equatable { var title: String?; var artist: String?; var position: Double?; var duration: Double?; var playing: Bool?; var from: String?; var cover: String? }
    struct Volume: Decodable, Equatable {
        var level: Int; var of: String
        // When the Mac read it, by its own clock (ms); from a bridge of 12-23 on, in the light reading too.
        var at: Double?
    }
    struct Ended: Decodable, Equatable { var why: String?; var speaker: String?; var speakerFree: Bool?; var speakerSay: String?; var continued: Bool?; var ago: Int? }
    var on: Bool
    var phase: String?
    var elapsed: Int?
    var speaker: String?; var speakerConnected: Bool?; var speakerSay: String?; var speakerState: String?
    var music: String?; var lyrics: Bool?; var lyricsOff: Bool?
    var song: Song?
    var volume: Volume?
    var airplay: Bool?; var sender: String?
    // The AirPlaying device offers its remote (12-02): play/pause and skips here reach it, in whatever app plays.
    var remote: Bool?
    var ended: Ended?
    var endsIn: Int?
    // 12-11, Keep Playing on Mac: the Mac's own Music plays the AirPlayed song on (a FaceTime call paused the phone), and
    // whether it can be handed over now (AirPlay paused or stopped within the session).
    struct Takeover: Decodable, Equatable { var title: String?; var artist: String?; var storeId: String?; var since: Double? }
    var takeover: Takeover?
    var canTakeover: Bool?
    // The speaker's link dropped, or the Mac's sound went elsewhere, while the music plays (a bridge from 12-23 on says).
    var speakerLost: Bool?
}
// The older bridge's answer (before 11-28).
struct MacMusicNow: Decodable, Equatable {
    struct Session: Decodable, Equatable { var on: Bool; var speaker: String?; var speakerConnected: Bool?; var speakerSay: String? }
    var state: String?; var title: String?; var artist: String?; var session: Session?
}
struct MacAudioList: Decodable, Equatable {
    struct Output: Decodable, Equatable { let id: String; let name: String; var connected: Bool?; var kind: String?; var current: Bool? }
    struct Volume: Decodable, Equatable { let level: Double; var muted: Bool? }
    var outputs: [Output]; var preferred: String?; var volume: Volume?
}
// POST /api/mac/music/takeover and /handback (12-11): the Mac's answer, with the song and place handed back.
struct MacTakeoverAnswer: Decodable {
    var ok: Bool?; var say: String?; var title: String?; var artist: String?; var position: Double?; var storeId: String?
}
struct MacContinue: Decodable {
    var ok: Bool?; var say: String?; var mode: String?; var storeId: String?; var title: String?; var position: Double?; var playing: Bool?
}

extension API {
    // A POST whose answer is more than ok/say.
    func macPost<T: Decodable>(_ path: String, _ body: [String: Any], timeout: TimeInterval = 30) async throws -> T? {
        var r = URLRequest(url: URL(string: path, relativeTo: base)!)
        r.httpMethod = "POST"; r.timeoutInterval = timeout
        r.setValue(MacFiles.origin(base), forHTTPHeaderField: "Origin")
        r.setValue("1", forHTTPHeaderField: "x-dash")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (d, resp) = try await session.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if Wire.noDashboard(code, d) || code == 401 || code == 403 { throw APIError.reply(code, d) }
        return try? JSONDecoder().decode(T.self, from: d)
    }
}

// The phone's own Music (MediaPlayer's system player): asked once for Apple Music access (NSAppleMusicUsageDescription).
@MainActor
enum PhoneMusic {
    #if os(iOS)
    static var p: MPMusicPlayerController { .systemMusicPlayer }
    static var allowed: Bool { MPMediaLibrary.authorizationStatus() == .authorized }
    static var undecided: Bool { MPMediaLibrary.authorizationStatus() == .notDetermined }
    static func authorize() async -> Bool {
        if allowed { return true }
        guard undecided else { return false }
        return await withCheckedContinuation { c in MPMediaLibrary.requestAuthorization { c.resume(returning: $0 == .authorized) } }
    }
    static var title: String? { allowed ? p.nowPlayingItem?.title : nil }
    static func pause() { p.pause() }
    // As the key was drawn, not whatever the player happens to be doing.
    static func set(playing: Bool) { if playing { p.play() } else { p.pause() } }
    static func next() { p.skipToNextItem() }
    static func previous() { if p.currentPlaybackTime > 4 { p.skipToBeginning() } else { p.skipToPreviousItem() } }
    static func load(_ storeID: String) async throws {
        p.setQueue(with: [storeID])
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in p.prepareToPlay { e in if let e { c.resume(throwing: e) } else { c.resume() } } }
    }
    static func play(from t: Double) { if t > 2 { p.currentPlaybackTime = t }; p.play() }
    #else
    static var allowed: Bool { false }
    static var undecided: Bool { false }
    static func authorize() async -> Bool { false }
    static var title: String? { nil }
    static func pause() {}
    static func set(playing: Bool) {}
    static func next() {}
    static func previous() {}
    static func load(_ storeID: String) async throws {}
    static func play(from t: Double) {}
    #endif
}

// Whether Apple Music's lyrics are up on the Mac's screen, on its own: the Dashboard's remote dims the boards for it and
// watches only this, not every read of the song.
@MainActor
final class MacLyricsUp: ObservableObject {
    @Published fileprivate(set) var up = false
}

@MainActor
final class MacMusicStore: ObservableObject {
    static let shared = MacMusicStore()
    let lyricsUp = MacLyricsUp()
    @Published private(set) var s: MacSession? {
        didSet { let u = s?.on == true && s?.lyricsOff != true; if lyricsUp.up != u { lyricsUp.up = u } }
    }
    @Published private(set) var readAt = Date()
    @Published private(set) var legacy = false
    @Published private(set) var speaker: MacAudioList.Output?
    // The Mac's own volume, for the card with nothing playing: a session's comes with the session.
    @Published private(set) var macVolume: Double?
    // The Mac's sound goes to its own speakers now (nil: not known).
    @Published private(set) var builtin: Bool?
    // Seeded from the last launch, so the section is there when the tab opens, not a moment later.
    @Published private(set) var available = UserDefaults.standard.bool(forKey: "macMusic.available")
    // The presses still waiting for the Mac, each on its own (12-05): one press no longer greys out every other control.
    @Published private(set) var pending: Set<String> = []
    @Published private(set) var say: String?
    @Published private(set) var sayOK = false
    // The song's cover, as the AirPlay sender gave it to the Mac (GET /api/mac/airplay/cover).
    @Published private(set) var cover: Image?
    // The cover's path as drawn (set with the picture, so the card and its background change together, gate on 4021970: a
    // path set ahead of its picture made each song change a cut) and how bright it is, 0 to 1, for the backdrop's dark.
    @Published private(set) var shownCover: String?
    @Published private(set) var coverLight: Double = 0.3
    // The cover before, kept at full strength under the new one while it fades in (gate on 195ffde: the old layer went at
    // once and the card flashed to black between songs).
    @Published private(set) var underCover: Image?
    // The Now Playing card is on screen (the notification link's landing checks it).
    var cardSeen = false
    private var coverPath: String?
    // The one cover read under way: a new song's path cancels the last one's retries (a path that went and came back
    // started a second loop beside the first, 12-15).
    private var coverTask: Task<Void, Never>?
    private var covers: [String: (Image, Double)] = [:]
    // Which control the answer is about: it's said by that control, where he is looking.
    @Published private(set) var sayFor: String?
    @Published private(set) var answered = 0
    @Published private(set) var refused = 0
    // A key pressed (12-05): the tap is felt at the press, not when the Mac answers.
    @Published private(set) var pressed = 0
    // A switch shows what was asked for until the Mac answers; the slider what he set until the Mac has it.
    @Published var asked: [String: Bool] = [:]
    @Published private(set) var volumeDraft: Double?

    // What the phone shows ahead of the Mac (Richard, 12-05: "the controls in the mac pro app r broken and slow"). A press
    // changes the card at once; the next reads either agree, and the wish goes, or a few seconds pass and the Mac wins.
    @Published private(set) var playingWish: Bool?
    private var playingWishAt = Date.distantPast
    @Published private(set) var skipping: String?
    private var skipFrom: String?, skipAt = Date.distantPast
    @Published private(set) var lyricsWish: Bool?
    private var lyricsWishAt = Date.distantPast

    // Where the song is, kept on the phone and moved by its own clock between reads. A read moves it only when it is a new
    // song, play or pause changed, or it has drifted more than 1.5 s: each read used to re-place it, and the bar stepped.
    struct Anchor: Equatable {
        var pos: Double = 0; var at = Date(); var playing = false; var duration: Double = 0; var key = ""
        func at(_ d: Date) -> Double {
            let p = pos + (playing ? max(0, d.timeIntervalSince(at)) : 0)
            return duration > 0 ? min(duration, p) : p
        }
    }
    @Published private(set) var anchor = Anchor()

    init() {
        let d = UserDefaults.standard
        if let id = d.string(forKey: "macMusic.speakerID"), let name = d.string(forKey: "macMusic.speakerName") { speaker = .init(id: id, name: name, connected: nil) }
    }
    var on: Bool { s?.on == true }
    // The Mac hasn't been heard on this for some seconds: the card is its last word, so the song's place stands still and
    // the line says it waits, until the next reading (12-23: the bar ran on by the phone's clock with the Mac gone).
    @Published private(set) var quiet = false
    private var heardAt = Date.distantPast
    static let quietAfter: TimeInterval = 6
    var phase: String { s?.phase ?? (on ? "playing" : "idle") }
    /** The card's live state: a session, or one that is ending or just ended. */
    var live: Bool { on || phase == "ending" || phase == "ended" }
    func busy(_ key: String) -> Bool { pending.contains(key) }
    /** Playing, as the phone shows it: the press he just made, until the Mac agrees or a few seconds pass. */
    var playing: Bool { playingWish ?? (s?.song?.playing == true) }
    var lyricsShown: Bool { lyricsWish ?? (on && s?.lyricsOff != true) }

    // MARK: Reads
    // Each read is numbered: one that lands after a newer one is dropped, so a slow answer never puts back an old song.
    private var seq = 0, applied = 0
    private var fullAt = Date.distantPast
    // When the last full read began: one begun before the last volume send carries the old level (gate on 4021970).
    private var audioAt = Date.distantPast, audioReading = false

    func read(_ model: AppModel) async {
        seq += 1; let mine = seq
        // The session with the Mac's volume (an AppleScript on the Mac) every 6 s; the light read, without it, between.
        // The first read is the light one, so the card comes up without waiting on that script (gate on 4021970).
        let full = s?.on == true && (Date().timeIntervalSince(fullAt) > 4 || s?.volume == nil)
        let began = Date()
        if full { fullAt = began }
        var got: MacSession?, unknown = false
        // The older route only for a Mac that doesn't know this one, never for one that was slow: asked in turn, a miss
        // cost two time limits before the next reading.
        do { got = try await model.api.macFeed(full ? "/api/mac/music/session" : "/api/mac/music/session?lite=1", timeout: 10); unknown = got == nil } catch {}
        var old = false
        if unknown, let o: MacMusicNow = try? await model.api.macFeed("/api/mac/music/now", timeout: 12), let ss = o.session {
            old = true
            got = MacSession(on: ss.on, phase: ss.on ? (o.state == "playing" ? "lyrics" : "playing") : "idle", speaker: ss.speaker, speakerConnected: ss.speakerConnected, speakerSay: ss.speakerSay,
                             speakerState: ss.speakerConnected == true ? "connected" : "off", song: o.title.map { .init(title: $0, artist: o.artist, playing: o.state == "playing") })
        }
        guard mine > applied else { return }
        if applied == 0 { MusicLog.note("first read back (\(full ? "full" : "light"), session \(got?.on == true))") }
        if let got {
            applied = mine
            heardAt = Date(); if quiet { quiet = false }
            var g = got
            // The volume as the Mac read it only when that was after the phone's last send; otherwise as last known.
            let trust = g.volume != nil && volClock.trusts(at: g.volume?.at, full: full, began: began)
            if !trust, g.on { g.volume = s?.volume ?? g.volume }
            // Its date has done its work: kept, every reading of a paused song would redraw the card.
            g.volume?.at = nil
            apply(g, model, trustVolume: trust)
            if legacy != old { legacy = old }
        }
        // The Mac's speakers: their own slower read (Bluetooth and Core Audio on the Mac), off the session's path. Every
        // session read used to wait for it, so the card moved only as often as the slowest probe answered.
        if Date().timeIntervalSince(audioAt) > (on ? 15 : 5) { Task { await readAudio(model) } }
    }
    // The Mac answers the plain ask with what it read last, up to ten minutes ago, and reads again behind it: right for
    // the first look, and followed at once by a fresh one (12-23: a speaker let go still read "Connected" after).
    private var audioRead = false
    func readAudio(_ model: AppModel, fresh: Bool = false) async {
        if audioReading {
            guard fresh else { return }
            for _ in 0..<60 where audioReading { try? await Task.sleep(nanoseconds: 100_000_000) }
        }
        audioReading = true; audioAt = Date(); defer { audioReading = false }
        let began = Date(), first = !audioRead && !fresh
        guard let a: MacAudioList = try? await model.api.macFeed("/api/mac/audio" + (first ? "" : "?fresh"), timeout: 15) else { return }
        audioRead = true
        if first { audioAt = .distantPast }
        // As he hears it: muted is 0. Never one read before his own last change.
        if let v = a.volume, began > volClock.sentAt, !volClock.sending, volPending == nil {
            let l = v.muted == true ? 0 : v.level
            if l != macVolume { macVolume = l }
        }
        // Whether the sound goes to the Mac's own speakers, where AirPlay is never heard. Not known when it doesn't say.
        let now = a.outputs.first { $0.current == true }
        let b = now?.kind.map { $0 == "builtin" }
        if b != builtin { builtin = b }
        // Compared by what the card shows of it.
        var sp = a.outputs.first { $0.id == a.preferred }; sp?.kind = nil; sp?.current = nil
        if sp != speaker {
            speaker = sp
            UserDefaults.standard.set(sp?.id, forKey: "macMusic.speakerID"); UserDefaults.standard.set(sp?.name, forKey: "macMusic.speakerName")
        }
    }
    private func apply(_ g: MacSession, _ model: AppModel, trustVolume: Bool) {
        let now = Date()
        // Each set only when it changes: every set redraws the Music section.
        if !available { available = true; UserDefaults.standard.set(true, forKey: "macMusic.available"); MusicLog.note("available") }
        if let w = playingWish, g.song?.playing == w || now.timeIntervalSince(playingWishAt) > 4 { playingWish = nil }
        // A skip is done when the song's name changes, or the Mac's place is back near the start since the press (the same
        // song again: the end of a queue, repeat one, a title-less sender), or 5 s pass.
        if skipping != nil, (g.song?.title != skipFrom && g.song?.title != nil)
            || (now.timeIntervalSince(skipAt) > 0.3 && (g.song?.position ?? .infinity) < now.timeIntervalSince(skipAt) + 1.5)
            || now.timeIntervalSince(skipAt) > 5 { skipping = nil }
        // The speaker came or went: where the sound goes now is asked for with the next reading, not up to 15 s later.
        if g.on, g.speakerState != s?.speakerState || g.speakerLost != s?.speakerLost { audioAt = .distantPast }
        if noticeWatch.seen(on: g.on || ["connecting", "starting"].contains(g.phase ?? "")) { AlertWatch.shared.putAway(MusicRules.notice) }
        if let w = lyricsWish, (g.on && g.lyricsOff != true) == w || now.timeIntervalSince(lyricsWishAt) > 6 { lyricsWish = nil }
        if volumeDraft != nil, !volumeEditing, !volSending, volPending == nil,
           (trustVolume && g.volume.map({ abs(Double($0.level) - (volumeDraft ?? 0)) <= 2 }) == true) || now > volHoldUntil { volumeDraft = nil }
        // The song's place.
        let key = [g.song?.title ?? "", g.song?.artist ?? ""].joined(separator: "\u{1F}")
        let pos = g.song?.position ?? 0, d = g.song?.duration ?? 0
        let playing = playingWish ?? (g.song?.playing == true)
        let newSong = key != anchor.key
        if newSong || (skipping == nil && (playing != anchor.playing || d != anchor.duration || abs(anchor.at(now) - pos) > 1.5)) {
            // A skip just pressed holds the bar at its start until the new song is read.
            if !(skipping != nil && !newSong) { anchor = Anchor(pos: pos, at: now, playing: playing, duration: d, key: key) }
        }
        if g != s {
            // A session starting or ending is animated here, where it's published: the card's rows come and go with it.
            if g.on != (s?.on == true), s != nil { withAnimation(.easeInOut(duration: 0.3)) { s = g } } else { s = g }
            readAt = now
        }
        let path = g.on ? g.song?.cover : nil
        if path != coverPath { coverPath = path; coverTask?.cancel(); coverTask = Task { await loadCover(model, path) } }
    }
    private func show(_ img: Image?, _ light: Double, _ path: String?) {
        guard path != shownCover || img == nil else { return }
        underCover = img == nil ? nil : cover
        withAnimation(.easeInOut(duration: 0.45)) { cover = img; shownCover = img == nil ? nil : path; coverLight = light }
    }
    private func loadCover(_ model: AppModel, _ path: String?) async {
        guard let path, URL(string: path, relativeTo: model.api.base) != nil else { show(nil, 0.3, nil); return }
        if let c = covers[path] { show(c.0, c.1, path); return }
        // Asked again after a failed load (the AirPlay agent, 12-14: the cover was asked once, as the song changed, and a
        // read that failed or came before the Mac had the art left the card without it for the whole song): 1, 2, 4, 8
        // and then every 15 s while this song's cover is still the one wanted, for about three minutes.
        var wait: UInt64 = 1
        for _ in 0..<14 {
            // The API's own request: never the URL cache (the cover is answered with a day's max-age, so a stale or
            // wrong answer for this path would come back on every retry) and 15 s at most, not URLSession's 60.
            let d = try? await model.api.data(path)
            guard coverPath == path, !Task.isCancelled else { return }
            #if os(iOS)
            let ui = d.flatMap(UIImage.init(data:))
            let img = ui.map { Image(uiImage: $0) }
            let light = ui.map(Self.lightness) ?? 0.3
            #else
            let img: Image? = nil, light = 0.3; _ = d
            #endif
            if let img { if covers.count > 12 { covers.removeAll() }; covers[path] = (img, light); show(img, light, path); return }
            if wait == 1 { show(nil, light, path) }
            try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
            guard !Task.isCancelled else { return }
            wait = min(wait * 2, 15)
        }
    }
    #if os(iOS)
    // The cover's average lightness (Rec. 709 luma of it drawn into one pixel), 0 dark to 1 white.
    static func lightness(_ i: UIImage) -> Double {
        var px = [UInt8](repeating: 0, count: 4)
        guard let cg = i.cgImage, let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0.3 }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (0.2126 * Double(px[0]) + 0.7152 * Double(px[1]) + 0.0722 * Double(px[2])) / 255
    }
    #endif
    func loop(_ model: AppModel) async {
        // Arriving on a reading from before, the first new one has a moment to come before anything is said.
        let from = Date().addingTimeInterval(2.5 - Self.quietAfter)
        let watch = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                // Under the Mac's screen nothing is read, and nothing is late.
                if model.screenOpen { heardAt = Date(); continue }
                let q = on && Date().timeIntervalSince(max(heardAt, from)) > Self.quietAfter
                if q != quiet, !Task.isCancelled { quiet = q }
            }
        }
        defer { watch.cancel() }
        while !Task.isCancelled {
            let began = Date()
            if !model.screenOpen { await read(model) }
            // Every 2 s, a session or none: the light reading is what the Mac already knows, and music starting (his
            // AirPlay from any app) took up to 10 s to show here.
            try? await Task.sleep(nanoseconds: AppModel.rest(2, since: began))
        }
    }
    // Reads soon after a press, so what the Mac did lands in about half a second rather than at the next 2 s read.
    private var kickTask: Task<Void, Never>?
    private func kick(_ model: AppModel) {
        kickTask?.cancel()
        kickTask = Task {
            var at = 0.0
            for t in [0.35, 1.0, 2.2] {
                try? await Task.sleep(for: .seconds(t - at)); at = t
                if Task.isCancelled { return }
                await read(model)
            }
        }
    }
    // `isSo`: whether a reading says the press happened, for one whose answer never came.
    private func act(_ model: AppModel, _ key: String, _ path: String, _ body: [String: Any], want: Bool? = nil, isSo: (MacSession) -> Bool) async {
        guard !pending.contains(key) else { return }
        pending.insert(key); if let want { asked[key] = want }
        if sayFor == key { say = nil }
        // Read while the Mac is at it: letting a speaker go or ending takes it several seconds, and its steps show.
        kick(model)
        let a = await model.api.macTell(path, body, timeout: 45)
        take(a.session, model)
        // The outputs as they are now, before the key stops waiting: with no session the speaker's state is theirs.
        if key == "speaker", !on { await readAudio(model, fresh: true) }
        if a.session == nil { await read(model) }
        pending.remove(key)
        let so = a.done || (a.unheard && !quiet && s.map(isSo) == true)
        if so { answered += 1; if sayFor == key { say = nil } }
        else { tell(key, a.unheard ? "No answer from the Mac yet. This card shows what it does." : a.say ?? a.error ?? LinkState.waiting.words, ok: false) }
        asked[key] = nil
        kick(model)
    }
    // The session as the Mac sent it with its answer: on the card in the same turn, no second trip for it.
    private func take(_ g: MacSession?, _ model: AppModel) {
        // (With no session its volume is the Mac's own reading's business, not this one's.)
        guard var g, !legacy, !g.on || g.song != nil || s?.song == nil else { return }
        seq += 1; applied = seq; heardAt = Date()
        if g.on { g.volume = s?.volume ?? g.volume; g.volume?.at = nil }
        apply(g, model, trustVolume: false)
    }
    private func tell(_ key: String, _ words: String, ok: Bool) {
        sayFor = key; say = words; sayOK = ok
        if ok { answered += 1 } else { refused += 1 }
        Task { try? await Task.sleep(for: .seconds(5)); if say == words { say = nil } }
    }

    // MARK: Switches
    func lyrics(_ model: AppModel, _ on: Bool) async {
        guard !pending.contains("lyrics") else { return }
        lyricsWish = on; lyricsWishAt = Date()
        // During a session Lyrics only shows or hides them; with none it starts one (the older bridge: always that).
        let path = self.on && !legacy ? "/api/mac/music/lyrics" : "/api/mac/music/session"
        pending.insert("lyrics")
        let a = await model.api.macTell(path, ["on": on], timeout: 45)
        pending.remove("lyrics")
        if a.done { answered += 1; lyricsWishAt = Date(); take(a.session, model) } else { lyricsWish = nil; tell("lyrics", a.unheard ? "No answer from the Mac yet. This card shows what it does." : a.say ?? a.error ?? LinkState.waiting.words, ok: false) }
        kick(model)
    }
    func speaker(_ model: AppModel, _ on: Bool) async {
        if !legacy { await act(model, "speaker", "/api/mac/music/speaker", ["on": on], want: on) { ($0.speakerConnected == true) == on }; return }
        guard let sp = speaker else { return }
        if !on, self.on { await act(model, "speaker", "/api/mac/music/session", ["on": false], want: false) { !$0.on }; return }
        await act(model, "speaker", on ? "/api/mac/audio/select" : "/api/mac/audio/disconnect", ["id": sp.id], want: on) { ($0.speakerConnected == true) == on }
        Task { await readAudio(model, fresh: true) }
    }
    func end(_ model: AppModel) async {
        // The phone's own Music AirPlaying this song is paused too: End is the end, not silence streamed to the Mac.
        if phoneHasSong { PhoneMusic.pause() }
        // "Playing on …" is over with the press; it stayed on the Lock Screen for up to six hours.
        AlertWatch.shared.putAway(MusicRules.notice)
        await act(model, "end", "/api/mac/music/session", ["on": false]) { !$0.on }
    }

    // MARK: Volume
    // Sent as the finger moves, at most every 0.1 s and one at a time, the latest value winning; the slider keeps his value
    // until the Mac reads it back (or 2.5 s after the last send). It used to send only on release, then grey the whole
    // card out until the Mac answered, and snap back to the old level when the read came first.
    private(set) var volumeEditing = false
    private var volSending = false, volPending: Int?, volLastSent = -1, volHoldUntil = Date.distantPast
    private var volClock = MusicRules.VolumeClock()
    private var noticeWatch = MusicRules.NoticeWatch()
    func volumeMoved(_ model: AppModel, _ v: Double) {
        volumeDraft = v
        volPending = Int(v.rounded())
        Task { await pumpVolume(model) }
    }
    func volumeTouch(_ model: AppModel, _ editing: Bool) {
        volumeEditing = editing
        // A new drag: the level last sent may since have been changed at the Mac, and dragging back to it was not sent.
        if editing { volLastSent = -1 }
        if !editing, let d = volumeDraft { volPending = Int(d.rounded()); Task { await pumpVolume(model) } }
    }
    private func pumpVolume(_ model: AppModel) async {
        guard !volSending else { return }
        volSending = true
        while let first = volPending {
            let wait = 0.1 - Date().timeIntervalSince(volClock.sentAt)
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            let level = volPending ?? first; volPending = nil
            guard level != volLastSent else { continue }
            volClock.sent(Date()); volLastSent = level
            // With nothing playing there is no session to turn: the Mac's own volume, as Control's Sound does (moving it unmutes).
            let session = on
            let a = session ? await model.api.macTell("/api/mac/music/volume", ["level": level], timeout: 10)
                : await model.api.macTell("/api/mac/audio/volume", ["level": level, "muted": false], timeout: 10)
            volClock.answered(at: a.volume?.at, Date())
            if a.done { if session { s?.volume?.level = level } else { macVolume = Double(level) } }
            else { volPending = nil; volLastSent = -1; volumeDraft = nil; tell("volume", a.say ?? a.error ?? LinkState.waiting.words, ok: false); break }
        }
        volSending = false
        volHoldUntil = Date().addingTimeInterval(2.5)
    }

    // MARK: Transport
    /** The phone's own Music is playing the song the Mac shows: it is the one AirPlaying, so it's the one to drive. */
    var phoneHasSong: Bool {
        guard let t = s?.song?.title, !t.isEmpty, let item = PhoneMusic.title else { return false }
        return Self.same(item, t)
    }
    static func same(_ a: String, _ b: String) -> Bool {
        let n = { (x: String) in x.lowercased().folding(options: .diacriticInsensitive, locale: nil).filter { $0.isLetter || $0.isNumber } }
        return n(a) == n(b) || n(a).hasPrefix(n(b)) || n(b).hasPrefix(n(a))
    }
    // The card changes at the press: play and pause flip, a skip puts the bar at the start and dims the old song's name.
    private func foresee(_ cmd: String) {
        let now = Date()
        pressed += 1
        switch cmd {
        case "playpause":
            let w = !playing
            playingWish = w; playingWishAt = now
            anchor = Anchor(pos: anchor.at(now), at: now, playing: w, duration: anchor.duration, key: anchor.key)
        default:
            // Previous more than 3 s in starts the same song again: only the bar goes back, the name stays as it is.
            if cmd == "next" || anchor.at(now) <= 3 { skipping = cmd; skipFrom = s?.song?.title; skipAt = now }
            // Playing or paused as it was: one state for the glyph, the cover and the bar.
            anchor = Anchor(pos: 0, at: now, playing: playing, duration: anchor.duration, key: anchor.key)
        }
    }
    private func unforesee() {
        playingWish = nil; skipping = nil
        let g = s?.song
        anchor = Anchor(pos: g?.position ?? 0, at: readAt, playing: g?.playing == true, duration: g?.duration ?? 0, key: [g?.title ?? "", g?.artist ?? ""].joined(separator: "\u{1F}"))
    }
    // The phone's own Music, for the times it is the one to drive: as the key was drawn.
    private func drivePhone(_ cmd: String, drawnPlaying: Bool) {
        switch cmd {
        case "next": PhoneMusic.next()
        case "previous": PhoneMusic.previous()
        default: PhoneMusic.set(playing: !drawnPlaying)
        }
    }
    func transport(_ model: AppModel, _ cmd: String) async {
        // What the key showed as it was pressed, before the card moves ahead of the Mac.
        let drawn = playing
        foresee(cmd)
        // AirPlay from this phone: its own Music is asked (once) and driven; the Mac follows what the phone does. Not when
        // the Mac reaches the sender's remote (12-02): that works in any app with no Apple Music question first.
        if s?.airplay == true, s?.remote != true, await PhoneMusic.authorize(), phoneHasSong {
            drivePhone(cmd, drawnPlaying: drawn)
            kick(model); return
        }
        if s?.canTakeover == true, s?.airplay != true {
            if await PhoneMusic.authorize(), phoneHasSong {
                drivePhone(cmd, drawnPlaying: drawn)
                kick(model); return
            }
            unforesee(); tell(cmd, "Play it on your iPhone, or Keep Playing on Mac.", ok: false); return
        }
        let word = MusicRules.word(cmd, drawnPlaying: drawn)
        var a = await model.api.macTell("/api/mac/music/control", ["cmd": word], timeout: 10)
        if MusicRules.fallsBack(word, code: a.code, reason: a.reason) { a = await model.api.macTell("/api/mac/music/control", ["cmd": cmd], timeout: 10) }
        if a.done { if sayFor == cmd { say = nil }; kick(model); return }
        // The sender's remote didn't take it, and this iPhone is the one AirPlaying: its own Music does it instead.
        if s?.airplay == true, s?.remote == true, PhoneRoute.toMac, await PhoneMusic.authorize(), phoneHasSong {
            drivePhone(cmd, drawnPlaying: drawn)
            kick(model); return
        }
        unforesee()
        tell(cmd, a.say ?? a.error ?? LinkState.waiting.words, ok: false)
        kick(model)
    }

    // MARK: Continue on iPhone
    // The Mac says which Apple Music song and where; the phone's Music queues it, the Mac stops first (one stream per
    // Apple Music account), then the phone plays from the same place. AirPlaying from this phone already: the song is
    // playing here, so it's only the AirPlay output to bring back (the system's picker), and the Mac ends as AirPlay stops.
    @Published var pickRoute = 0
    func carryOn(_ model: AppModel) async {
        guard !pending.contains("continue") else { return }
        pending.insert("continue"); if sayFor == "continue" { say = nil }
        defer { pending.remove("continue") }
        guard await PhoneMusic.authorize() else { tell("continue", "Allow Apple Music for Mac Pro in Settings first.", ok: false); return }
        let prepAt = Date()
        let (asked, why): (MacContinue?, String?) = await ask(model, "/api/mac/music/continue", ["step": "prepare"], 30)
        guard let prep = asked, prep.ok == true else {
            // The Mac's own reason ("Nothing is playing on the Mac.", a song Apple Music doesn't have), or why it gave none.
            tell("continue", asked?.say ?? why ?? "The Mac couldn’t say what’s playing.", ok: false); return
        }
        if prep.mode == "sender" || phoneHasSong {
            pickRoute += 1
            // The Mac keeps the speaker five minutes after AirPlay leaves it, in case it comes back (macsession.js, 12-11).
            tell("continue", "Choose iPhone. End Session then lets \(MacMusicSection.plain(s?.speaker ?? speaker?.name)) go at once.", ok: true); return
        }
        guard let id = prep.storeId else { tell("continue", prep.say ?? "That song isn’t in Apple Music.", ok: false); return }
        do { try await PhoneMusic.load(id) }
        catch { tell("continue", "Couldn’t play it here. The Mac plays on.", ok: false); return }
        let stop = await model.api.macTell("/api/mac/music/continue", ["step": "stop"], timeout: 15)
        let at = (prep.position ?? 0) + (prep.playing == true ? Date().timeIntervalSince(prepAt) : 0)
        PhoneMusic.play(from: at)
        tell("continue", stop.done ? "Playing on your iPhone." : "On your iPhone; the Mac didn’t say it stopped.", ok: true)
        try? await Task.sleep(for: .seconds(1.5)); await read(model)
    }

    // MARK: Keep Playing on Mac (12-11)
    // iOS pauses his AirPlayed music when a FaceTime call starts, and nothing can override that. Keep Playing on Mac hands
    // the song to the Mac's own Music at the same place, on the same speaker; Back to iPhone pauses the Mac first (one Apple
    // Music stream per account), then this iPhone's Music plays from the Mac's place and AirPlays to the Mac again.
    var onMac: Bool { s?.takeover != nil }
    // The press itself, in the touch's own frame: the capsule's spinner and "Starting it on the Mac…" at once (12-21: 0.65 s
    // of nothing after the tap, the card waiting on a Task to be scheduled). False if one is already out.
    @discardableResult func begin(_ key: String) -> Bool {
        guard !pending.contains(key) else { return false }
        pending.insert(key); if sayFor == key { say = nil }
        pressed += 1
        return true
    }
    // A question whose answer is more than ok and say: the answer, or why there is none.
    private func ask<T: Decodable>(_ model: AppModel, _ path: String, _ body: [String: Any], _ timeout: TimeInterval) async -> (T?, String?) {
        do { let v: T? = try await model.api.macPost(path, body, timeout: timeout); return (v, v == nil ? APIError.badResponse.localizedDescription : nil) }
        catch { return (nil, AppModel.say(error)) }
    }
    // Reads until the Mac's own reading agrees (about 8 s at most), so a pending press never gives way to the state before
    // it: the POST's answer alone came 0.6 s before the reading, and the card fell back to "Paused on your iPhone" between
    // "Starting it on the Mac…" and "Playing on the Mac" (CI 529b347 takeover-press 20.675-21.30).
    private func confirm(_ model: AppModel, _ done: (MacSession?) -> Bool) async {
        for _ in 0..<16 {
            await read(model)
            if done(s) || Task.isCancelled { return }
            try? await Task.sleep(for: .seconds(0.5))
        }
    }
    func keepOnMac(_ model: AppModel, begun: Bool = false) async {
        if !begun { guard begin("takeover") else { return } }
        let (a, why): (MacTakeoverAnswer?, String?) = await ask(model, "/api/mac/music/takeover", [:], 60)
        // No answer, but the Mac's reading says it plays there: it happened.
        if a == nil { await read(model) }
        if a?.ok == true || (a == nil && s?.takeover != nil && !quiet) {
            await confirm(model) { $0?.takeover != nil }
            answered += 1
        } else { tell("takeover", a?.say ?? why ?? LinkState.waiting.words, ok: false); await read(model) }
        // Let go in the same turn as the reading that says it plays on the Mac: one change on the card, never two.
        pending.remove("takeover")
        kick(model)
    }
    func backToPhone(_ model: AppModel, begun: Bool = false) async {
        if !begun { guard begin("handback") else { return } }
        defer { pending.remove("handback") }
        guard await PhoneMusic.authorize() else { tell("handback", "Allow Apple Music for Mac Pro in Settings first.", ok: false); return }
        let title = s?.takeover?.title ?? s?.song?.title ?? ""
        // The phone's Music still has the song (the call only paused it): it carries on there, its queue kept. Otherwise the
        // song is loaded from Apple Music before the Mac stops, so a song the phone can't play leaves the Mac playing.
        let onPhone = !title.isEmpty && PhoneMusic.title.map { Self.same($0, title) } == true
        if !onPhone {
            guard let id = s?.takeover?.storeId else { tell("handback", "Not in Apple Music here. The Mac plays on.", ok: false); return }
            do { try await PhoneMusic.load(id) } catch { tell("handback", "Couldn’t play it here. The Mac plays on.", ok: false); return }
        }
        let asked = Date()
        let (answer, why): (MacTakeoverAnswer?, String?) = await ask(model, "/api/mac/music/handback", [:], 30)
        guard let a = answer, a.ok == true else {
            tell("handback", answer?.say ?? why ?? "The Mac didn’t stop. Try again in a moment.", ok: false); await read(model); return
        }
        // The Mac had moved on to another song since: that one, if Apple Music has it.
        if let t = a.title, !Self.same(t, title) {
            guard let id = a.storeId, (try? await PhoneMusic.load(id)) != nil else { tell("handback", "The Mac paused it; it’s not in Apple Music here.", ok: false); await read(model); return }
        }
        PhoneMusic.play(from: a.position ?? 0)
        MusicLog.note(String(format: "handed back in %.1f s", Date().timeIntervalSince(asked)))
        // Held until the Mac's reading says it let the song go, so "Playing on the Mac" never comes back for a moment; and a
        // little longer (1.2 s in all) for the phone's AirPlay route to settle before it is named.
        let handed = Date()
        await confirm(model) { $0?.takeover == nil }
        answered += 1
        let rest = 1.2 - Date().timeIntervalSince(handed)
        if rest > 0 { try? await Task.sleep(for: .seconds(rest)) }
        if PhoneRoute.toMac { tell("handback", "Back on your iPhone, AirPlaying to the Mac.", ok: true) }
        else { pickRoute += 1; tell("handback", "Back on iPhone. Choose Mac Pro for \(MacMusicSection.plain(s?.speaker ?? speaker?.name)).", ok: true) }
        await read(model); kick(model)
    }
}

// The system's AirPlay picker: shown as a button where AirPlay starts, and opened for Continue on iPhone.
#if os(iOS)
// This iPhone is the one AirPlaying to the Mac (12-02): its own volume is the Mac's (the bridge sets the HK Invoke to the
// phone's AirPlay volume), so the card's slider is the system's, the same as Control Center's and the buttons'.
enum PhoneRoute {
    static var toMac: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay && $0.portName.localizedCaseInsensitiveContains("Mac Pro") }
    }
}
struct SystemVolume: UIViewRepresentable {
    var tint: Color = macBlue
    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView(frame: .zero)
        v.tintColor = UIColor(tint)
        v.showsRouteButton = false   // the route is chosen in the card's own picker; a second AirPlay glyph beside the slider
        return v
    }
    func updateUIView(_ v: MPVolumeView, context: Context) {}
}
struct AirPlayPicker: UIViewRepresentable {
    var open: Int = 0
    var tint: Color = macBlue
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.prioritizesVideoDevices = false
        v.tintColor = UIColor(tint).withAlphaComponent(tint == macBlue ? 1 : 0.8); v.activeTintColor = UIColor(tint == macBlue ? macBlue : .white)
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {
        guard open != context.coordinator.opened else { return }
        context.coordinator.opened = open
        if open > 0 { (v.subviews.compactMap { $0 as? UIButton }.first)?.sendActions(for: .touchUpInside) }
    }
    func makeCoordinator() -> Box { Box() }
    final class Box { var opened = 0 }
}
#else
enum PhoneRoute { static var toMac: Bool { false } }
struct SystemVolume: View { var tint: Color = macBlue; var body: some View { EmptyView() } }
struct AirPlayPicker: View { var open: Int = 0; var tint: Color = macBlue; var body: some View { Image(systemName: "airplay.audio") } }
#endif

// The card's background in a session (12-05, "make the mac pro airplay stuff pretty"): the cover itself, enlarged and
// blurred, as the Music app's Now Playing is, held dark enough that white type reads on a light cover. No cover yet: a
// deep blue wash, so the card is never a flat grey block.
struct MusicBackdrop: View {
    var cover: Image?
    var key: String?
    var light: Double = 0.3
    var under: Image? = nil
    private func blurred(_ i: Image) -> some View {
        Color.clear
            .overlay { i.resizable().aspectRatio(contentMode: .fill).scaleEffect(1.6) }
            .blur(radius: 46, opaque: true)
            .saturation(1.3)
            .clipped()
    }
    var body: some View {
        ZStack {
            // Always there underneath: the card never shows a bare black frame, on arrival or between covers.
            LinearGradient(colors: [macBlue.opacity(0.45), Color(red: 0.10, green: 0.10, blue: 0.24), Color(white: 0.08)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .background(Color(white: 0.08))
            // The cover before, at full strength while the new one fades in over it.
            if let under { blurred(under) }
            if let cover { blurred(cover).id(key).transition(.opacity) }
            // Held dark whatever the cover (gate on 4021970; the Console's rule): the lighter the cover, the more black over it,
            // so white type and the white keys read on a white or pastel sleeve too.
            let top = 0.3 + 0.42 * min(1, max(0, light)), foot = min(0.82, top + 0.22)
            LinearGradient(colors: [.black.opacity(top), .black.opacity(foot)], startPoint: .top, endPoint: .bottom)
        }
    }
}

// The build's record of when the music link landed (Caches/film.txt, copied out beside each film). Only with a CI pose.
@MainActor
enum MusicLog {
    static let on = !(UserDefaults.standard.string(forKey: "pose") ?? "").isEmpty
    static func note(_ line: String) {
        guard on else { return }
        FilmTarget.note(String(format: "music %@ (process %.0f ms)", line, LaunchClock.processAge() * 1000))
    }
}

// The transport keys as Music draws them: bare glyphs, a soft disc under the finger.
struct MusicKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background { Circle().fill(.white.opacity(configuration.isPressed ? 0.16 : 0)).frame(width: 66, height: 66) }
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

// One Now Playing card (12-05, "make the mac pro airplay stuff pretty"), the Music app's own arrangement on the cover's
// blurred colours: the cover, the song and artist, where the song is, the keys, the big key (Choose Mac Pro with nothing
// playing, Keep Playing on Mac, Back to iPhone), the volume, along the foot Lyrics, the speaker and AirPlay, and Continue
// on iPhone and End Session under it. The same card with nothing playing, dimmed where nothing can be done (gate 12-22).
// Wide (open upright) the cover beside it all; narrow (folded, and the right pane open flat) beside the song.
struct MacMusicSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var store = MacMusicStore.shared
    @State private var confirmEnd = false
    @State private var confirmLetGo = false
    @State private var width: CGFloat = 360
    // The heights of a body and a footnote line, at his text size.
    @ScaledMetric(relativeTo: .body) private var bodyLine: CGFloat = 20.3
    @ScaledMetric(relativeTo: .footnote) private var smallLine: CGFloat = 15.6
    // Open flat, the right pane's card starts level with the left's, with no heading over it.
    var headed = true

    private var s: MacSession? { store.s }
    private var session: Bool { store.on }
    private var ended: Bool { store.phase == "ended" || store.phase == "ending" }
    // "HK Invoke_C20142" → "HK Invoke": the name without the serial macOS adds, wherever it appears in a sentence.
    static func plain(_ n: String?) -> String {
        (n ?? "Speaker").replacingOccurrences(of: #"_[0-9A-F]{4,}"#, with: "", options: .regularExpression)
    }
    private var speakerName: String { Self.plain(s?.speaker ?? s?.ended?.speaker ?? store.speaker?.name) }
    private static func mmss(_ t: Double) -> String { let s = max(0, Int(t)); return String(format: "%d:%02d", s / 60, s % 60) }
    private static func ran(_ s: Int) -> String { s < 60 ? "just now" : s < 3600 ? "\(s / 60) min" : "\(s / 3600) h \(s % 3600 / 60) min" }

    // MARK: Words

    private var title: String {
        if ended { return "Music on the Mac" }
        return "AirPlay to Mac Pro"
    }
    private var subtitle: String {
        if ended { return speakerName }
        // Short enough for one line folded and open flat; the speaker is named on its own row below.
        return "Lyrics on the Mac’s screen"
    }
    // The phase, or the Mac's answer to the last press for a few seconds, or why the keys are dimmed.
    private var line: (text: String, warn: Bool) {
        if let say = store.say { return (Self.plain(say), !store.sayOK) }
        if store.busy("continue") { return ("Asking the Mac what’s playing…", false) }
        if store.busy("takeover") { return ("Starting it on the Mac…", false) }
        if store.busy("handback") { return ("Handing it back to your iPhone…", false) }
        if store.onMac { return (speakerConnected ? "Playing on the Mac · \(speakerName)" : "Playing on the Mac", false) }
        if store.busy("end"), session { return ("Ending…", false) }
        if store.s == nil { return ("Checking…", false) }
        // Nothing heard of it for some seconds: what's here is the Mac's last word, and why no newer one comes.
        if store.quiet { return (Reach.shared.why.short + "…", false) }
        let ran = s?.elapsed.map { " · " + Self.ran($0 + Int(Date().timeIntervalSince(store.readAt))) } ?? ""
        switch store.phase {
        case "connecting": return ((s?.speakerState == "retrying" ? "Trying \(speakerName) again…" : "Connecting \(speakerName)…"), false)
        case "starting": return ("Finding the song in Music…", false)
        case "ending": return ("Disconnecting \(speakerName)…", false)
        case "ended":
            if s?.ended?.continued == true { return ("Continued on iPhone · \(speakerName) is free", false) }
            return (s?.ended?.speakerFree == true ? "Disconnected · \(speakerName) is free" : "Ended · \(speakerName) still connected", false)
        // The big key under it says what to do; saying it here too was cut folded and open flat (gate B 12-23 N3).
        case "idle": return ("Nothing playing", false)
        default:
            if let e = s?.endsIn { return ("AirPlay stopped · ends in \(e >= 60 ? "\((e + 59) / 60) min" : "\(e) s")", false) }
            if s?.canTakeover == true, s?.airplay == true { return ("Paused on your iPhone", false) }
            // Only what the card's controls don't already say (gate on 4021970): the keys, Lyrics and the speaker say
            // their own state, so at rest the line is empty.
            var t: [String] = []
            if s?.airplay == true, s?.remote != true, !store.phoneHasSong, let who = s?.sender { t.append("Skip on \(who)") }
            _ = ran
            // No sound, or not where he thinks, comes before where to skip: the line holds one of them whole.
            if let w = MusicRules.sound(airplay: s?.airplay == true, state: s?.speakerState, lost: s?.speakerLost == true, speaker: speakerName, builtin: store.builtin) {
                if w.warn { return w }
                t.append(w.text)
            }
            return (t.joined(separator: " · "), false)
        }
    }
    private var cardTitle: String {
        if !session { return title }
        if let t = s?.song?.title, !t.isEmpty { return t }
        return store.phase == "connecting" || store.phase == "starting" ? "Starting on the Mac" : "Mac Pro"
    }
    // The session's speaker never came: the artist's place says so, and the line under it what to do.
    private var unanswered: Bool { session && MusicRules.neverCame(airplay: s?.airplay == true, state: s?.speakerState, lost: s?.speakerLost == true, builtin: store.builtin) }
    private var cardSubtitle: String {
        if !session { return subtitle }
        if unanswered { return MusicRules.notAnswering(speakerName) }
        if let a = s?.song?.artist, !a.isEmpty { return a }
        if let who = s?.sender { return "From \(who)" }
        return "AirPlay"
    }
    private var speakerWords: String {
        if store.busy("speaker") { return store.asked["speaker"] == false ? "Letting go…" : "Connecting…" }
        switch s?.speakerState {
        case "connecting": return "Connecting…"
        case "retrying": return "Trying again…"
        case _ where s?.speakerLost == true: return "Not connected"
        case "released": return "Let go"
        case "off": return "Not connected"
        default: return s?.speakerConnected == false ? "Not connected" : "Connected"
        }
    }

    var body: some View {
        if store.available {
            // One card, the same shape playing or not (gate 12-22: Music leads the Dashboard, and an idle row growing into
            // the player pushed the whole tab down when the music started).
            Section { player } header: { if headed { Text("Music") } }
            .disabled(model.stale)
            .haptic(.tap, trigger: store.pressed)
            .haptic(.done, trigger: store.answered)
            .haptic(.warn, trigger: store.refused)
            // For the build's shots only (-musicPress lyrics|speaker|end|endask|next): pressed once the Mac has answered, so
            // the waiting and refusal states are seen. Never on the phone.
            .task {
                guard let which = UserDefaults.standard.string(forKey: "musicPress") else { return }
                for _ in 0..<40 where store.s == nil { try? await Task.sleep(nanoseconds: 250_000_000) }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                switch which {
                case "speaker": await store.speaker(model, !(s?.speakerConnected ?? store.speaker?.connected ?? false))
                case "end": await store.end(model)
                case "endask": confirmEnd = true
                case "next": await store.transport(model, "next")
                // A finger sliding the volume from where it is to 85 over a second and a half, then lifting.
                case "volume":
                    // After the cold start's busy first seconds, so the log measures the slider's sends, not the launch.
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    store.volumeTouch(model, true)
                    let from = Double(s?.volume?.level ?? 50)
                    for i in 1...30 { store.volumeMoved(model, from + (85 - from) * Double(i) / 30); try? await Task.sleep(nanoseconds: 50_000_000) }
                    store.volumeTouch(model, false)
                default: await store.lyrics(model, !store.lyricsShown)
                }
            }
        }
    }

    // MARK: Now Playing (a session)

    // Every slot is there in every state, each a fixed height, so nothing under the card moves when the music starts,
    // pauses, moves to the Mac or ends. Narrow (folded, and the right pane open flat) the cover sits beside the song, as
    // on the Lock Screen, so the whole card, End Session included, is on screen without a scroll (gate 12-22).
    private var player: some View {
        let wide = width >= 540
        return Group {
            if wide {
                HStack(alignment: .center, spacing: 26) {
                    art(min(250, (width - 56) * 0.4))
                    VStack(spacing: 14) { titles; progress; transport; handover; volume; foot; actions }
                }
                .padding(.horizontal, 28).padding(.vertical, 26)
            } else {
                VStack(spacing: 10) {
                    HStack(alignment: .center, spacing: 14) { art(96); titles }
                    progress; transport; handover; volume; foot; actions
                }
                .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 16)
            }
        }
        .frame(maxWidth: .infinity)
        // With nothing playing the whole card is the AirPlay picker, as the idle row was (gate A 12-22 #7): a tap anywhere
        // but the speaker key opens AirPlay, where Mac Pro is chosen. The keys inside still take their own taps.
        .contentShape(Rectangle())
        .onTapGesture { if !session { store.pickRoute += 1 } }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: handoverShown)
        .animation(.easeInOut(duration: 0.25), value: store.onMac)
        // The cover's colours as the row's own background, clipped to the list's card corner: as the list's row background
        // it kept the first one drawn (open flat, CI 4021970: the blue wash stayed under a cover that had arrived).
        .background { MusicBackdrop(cover: store.cover, key: store.shownCover, light: store.coverLight, under: store.underCover) }
        .onAppear { store.cardSeen = true; MusicLog.note("card drawn") }
        .onDisappear { store.cardSeen = false }
        .clipShape(RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .id("mac-music")
        .asks("End the session?", isPresented: $confirmEnd) {
            Button("End Session", role: .destructive) { Task { await store.end(model) } }
        } message: { Text("Music stops, \(speakerName) is let go and the Mac’s display goes back as it was.") }
    }

    // The cover, large, with Music's soft shadow; it eases back a little while paused, as Music's does.
    private func art(_ side: CGFloat) -> some View {
        let waiting = ["connecting", "starting", "ending"].contains(store.phase)
        let hasSong = s?.song?.title?.isEmpty == false
        return ZStack {
            Rectangle().fill(.white.opacity(0.10))
            if let c = store.cover {
                // One fixed, clipped square per cover, so the old and new fade through each other in the same frame.
                c.resizable().aspectRatio(contentMode: .fill).frame(width: side, height: side).clipped()
                    .id(store.shownCover).transition(.opacity)
            } else {
                Image(systemName: waiting ? "hifispeaker.fill" : session ? "music.note" : "macpro.gen3")
                    .font(.system(size: side * 0.3, weight: .medium)).foregroundStyle(.white.opacity(0.5))
                    .symbolEffect(.pulse, isActive: waiting)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: max(8, side * 0.04), style: .continuous))
        .shadow(color: .black.opacity(0.4), radius: 20, y: 12)
        .scaleEffect(store.playing || !hasSong || !session ? 1 : 0.88)
        .animation(.spring(response: 0.42, dampingFraction: 0.8), value: store.playing)
        .accessibilityHidden(true)
        .findSpot("music.art")
    }

    private var titles: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                let l = line
                // The Mac's answer to a press takes the artist's line too while it is up, on two lines if it needs them, so it
                // is whole and nothing under it moves (gate A 12-23, second list: "Try agai…").
                let answer = store.say != nil
                Text(cardTitle).font(.title3.weight(.semibold)).lineLimit(2, reservesSpace: true)
                    // A skip just pressed: the old song's name dims until the new one is read.
                    .opacity(store.skipping != nil ? 0.4 : 1)
                    .animation(Motion.fade, value: store.skipping)
                VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    // The mark at the small line's size, outside the text: inside it the words went down to the least size
                    // allowed, smaller than the line under them (open flat, CI 3564fc09).
                    if unanswered { Image(systemName: "exclamationmark.circle.fill").font(.footnote).foregroundStyle(.orange).accessibilityHidden(true) }
                    Text(cardSubtitle).foregroundStyle(.white.opacity(unanswered ? 0.95 : 0.68)).lineLimit(1).minimumScaleFactor(unanswered ? 0.6 : 1)
                }
                    // A whole line high however small its words are drawn: nothing under it moves when the speaker gives up.
                    .frame(minHeight: bodyLine)
                    .font(.body)
                    .opacity(store.skipping != nil ? 0.4 : 1)
                    .animation(Motion.fade, value: store.skipping)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    // One mark for one fault: on the line above when that one names it.
                    if l.warn, !unanswered { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange) }
                    // One line, always: a two-line answer pushed the bar, the keys, the capsule and the speaker row down 10 pt
                    // and back (gate A 12-21 round 2, the handback's failure). Its words are kept short to fit.
                    Text(l.text).foregroundStyle(.white.opacity(l.warn ? 0.9 : 0.6)).lineLimit(1).minimumScaleFactor(unanswered ? 0.6 : 0.75).contentTransition(.opacity)
                }
                .font(.footnote)
                .frame(minHeight: max(18, smallLine), alignment: .top)
                .padding(.top, 2)
                }
                .opacity(answer ? 0 : 1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .topLeading) {
                    if answer {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            if l.warn { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange) }
                            Text(l.text).foregroundStyle(.white.opacity(0.92)).lineLimit(3).minimumScaleFactor(0.75)
                        }
                        .font(.footnote).padding(.top, 2)
                        .transition(.opacity)
                    }
                }
                .animation(Motion.fade, value: answer)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // What the ••• menu held, on the card (flatten 12-22, "fewer layers of screens"): Continue on iPhone and End Session
    // as capsules under the big handover key, and Keep Playing on Mac while the phone plays (the big key offers it only
    // while paused). Back to iPhone is the big key whenever the Mac plays.
    // Its row is there with nothing playing too, so the card keeps its height: it says then what the two keys above it are
    // for, as their switches did (build 344).
    private var actions: some View {
        HStack(spacing: 8) {
            if session {
                if !store.onMac {
                    small("Continue on iPhone", "iphone", busy: store.busy("continue"), id: "music.continue") { Task { await store.carryOn(model) } }
                }
                small("End Session", "stop.circle", busy: store.busy("end"), id: "music.end", red: true) { confirmEnd = true }
            } else if store.s != nil, !ended {
                Text("Lyrics are for what the Mac plays now. \(speakerName) is \(speakerConnected ? "connected to the Mac" : "free for your other devices").")
                    .font(.caption).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.85).contentTransition(.opacity)
                    .accessibilityIdentifier("music.idle.note")
            }
        }
        .frame(maxWidth: .infinity).frame(height: 34)
    }
    private func small(_ title: String, _ symbol: String, busy: Bool, id: String, red: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 6) {
                if busy { ProgressView().controlSize(.mini).tint(.white) } else { Image(systemName: symbol).font(.footnote.weight(.semibold)) }
                Text(title).lineLimit(1).fixedSize()
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(red ? Color(red: 1, green: 0.55, blue: 0.52) : Color.white.opacity(0.9))
            .padding(.horizontal, 14).frame(height: 34)
            .background(Capsule().fill(.white.opacity(0.14)))
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .allowsHitTesting(!busy)
        .accessibilityIdentifier(id)
    }

    // Moved by the phone's own clock between the Mac's reads, ten times a second while playing.
    private var progress: some View {
        TimelineView(.animation(minimumInterval: 0.1, paused: !store.anchor.playing || store.quiet)) { c in
            let a = store.anchor
            let d = a.duration
            let p = a.at(c.date)
            VStack(spacing: 6) {
                Capsule().fill(.white.opacity(0.22)).frame(height: 5)
                    .overlay(alignment: .leading) {
                        GeometryReader { g in Capsule().fill(.white.opacity(0.92)).frame(width: d > 0 ? g.size.width * min(1, p / d) : 0) }
                    }
                HStack { Text(d > 0 ? Self.mmss(p) : "–:––"); Spacer(); Text(d > 0 ? "-" + Self.mmss(d - p) : "–:––") }
                    .font(.caption2.weight(.medium)).monospacedDigit().foregroundStyle(.white.opacity(0.6))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(d > 0 ? "\(Self.mmss(p)) of \(Self.mmss(d))" : "Time unknown")
        }
        .opacity(session ? 1 : 0.35)
    }

    private var transport: some View {
        // Another device AirPlaying without a remote: skips dimmed, the line says where to skip.
        let skips = session && !store.onMac && (s?.airplay != true || s?.remote == true || store.phoneHasSong || (PhoneRoute.toMac && PhoneMusic.undecided))
        return HStack(spacing: 0) {
            key("backward.fill", "Previous", "previous", size: 30, enabled: skips)
            key(store.playing ? "pause.fill" : "play.fill", store.playing ? "Pause" : "Play", "playpause", size: 44, enabled: session)
            key("forward.fill", "Next", "next", size: 30, enabled: skips)
        }
        .allowsHitTesting(session)  // idle, a tap here falls through to the card's AirPlay picker
    }
    private func key(_ symbol: String, _ label: String, _ cmd: String, size: CGFloat, enabled: Bool) -> some View {
        Button { Task { await store.transport(model, cmd) } } label: {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(maxWidth: .infinity).frame(height: 60)
                .contentShape(Rectangle())
        }
        .buttonStyle(MusicKeyStyle())
        .opacity(enabled ? 1 : 0.35)
        .disabled(!enabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier("music.\(cmd)")
    }

    // The card's one big key, in a slot that is always there (gate 12-22: the card kept its height whatever played):
    // with nothing playing, Choose Mac Pro opens AirPlay's picker (the card's one AirPlay glyph then); while the phone
    // plays or AirPlay paused (a FaceTime call), Keep Playing on Mac (12-11); while the Mac plays, Back to iPhone.
    // Not with the speaker gone: the Mac would refuse it (MusicRules.playsThere).
    private var keepOffered: Bool { session && !store.onMac && MusicRules.playsThere(state: s?.speakerState, lost: s?.speakerLost == true, builtin: store.builtin) && (s?.canTakeover == true || (s?.airplay == true && s?.song?.title?.isEmpty == false)) }
    private var handoverShown: Bool { store.onMac || keepOffered || store.busy("takeover") }
    @ViewBuilder private var handover: some View {
        Group {
            if !session {
                bigKey("Choose Mac Pro", "airplay.audio", busy: false, id: "music.choose", hint: "Opens AirPlay, where Mac Pro is chosen") {
                    store.pickRoute += 1
                }
                .disabled(ended)
            } else if handoverShown {
                let back = store.onMac
                let busy = store.busy("takeover") || store.busy("handback")
                bigKey(back ? "Back to iPhone" : "Keep Playing on Mac", back ? "iphone" : "macpro.gen3", busy: busy, id: back ? "music.handback" : "music.takeover",
                       hint: back ? "Pauses the Mac and carries on here from the same place" : "Plays this song on the Mac from the same place") {
                    // Pending at the touch (store.begin), the work after.
                    guard store.begin(back ? "handback" : "takeover") else { return }
                    Task { if back { await store.backToPhone(model, begun: true) } else { await store.keepOnMac(model, begun: true) } }
                }
            } else {
                Color.clear
            }
        }
        .frame(height: 50)
    }
    private func bigKey(_ title: String, _ symbol: String, busy: Bool, id: String, hint: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 8) {
                if busy { ProgressView().controlSize(.small).tint(.black) }
                else { Image(systemName: symbol).font(.body.weight(.semibold)) }
                Text(title).lineLimit(1).minimumScaleFactor(0.85)
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(.black.opacity(busy ? 0.5 : 0.85))
            .frame(maxWidth: 300).frame(minHeight: 34)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(.white.opacity(0.92))
        .allowsHitTesting(!busy)
        .contentTransition(.opacity)
        .transition(.opacity.combined(with: .scale(scale: 0.94)))
        .accessibilityIdentifier(id)
        .accessibilityHint(hint)
    }

    // With nothing playing it is the Mac's own volume, live, at its real level (gate B 12-23 N6: a dead slider at 0 while the
    // Mac was at 62); until that is known the slot is empty.
    private var level: Double? { store.volumeDraft ?? (session ? s?.volume.map { Double($0.level) } : store.macVolume) }
    private var phoneVolume: Bool { session && s?.airplay == true && PhoneRoute.toMac }
    private var volume: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill")
            if phoneVolume {
                SystemVolume(tint: .white).frame(height: 34)
            } else {
                Slider(value: Binding(get: { level ?? 0 }, set: { store.volumeMoved(model, $0) }), in: 0...100) { store.volumeTouch(model, $0) }
                    .tint(.white)
                    .disabled(level == nil)
                    .accessibilityIdentifier("music.volume")
                    .accessibilityLabel(!session ? "The Mac’s volume" : s?.volume?.of == "music" ? "Music volume on the Mac" : "Volume on \(speakerName)")
            }
            Image(systemName: "speaker.wave.3.fill")
        }
        .font(.footnote)
        .foregroundStyle(.white.opacity(0.6))
        .frame(height: 34)
        // A touch beside the thumb is the volume's, not the idle card's (which opens AirPlay).
        .contentShape(Rectangle()).onTapGesture {}
        // Nothing until the level is known, playing or not: a session just begun showed 0 for a moment. (The phone's own
        // volume, while it AirPlays to the Mac, is always known.)
        .opacity(level != nil || phoneVolume ? 1 : 0)
        .allowsHitTesting(level != nil || phoneVolume)
        .animation(Motion.fade, value: level == nil)
    }

    // Lyrics on the Mac, the speaker it plays on, and AirPlay: Music's own foot (lyrics, where it plays, the route).
    private var foot: some View {
        HStack(spacing: 8) {
            lyricsKey
            Spacer(minLength: 0)
            speakerKey
            Spacer(minLength: 0)
            // Its glyph sits ~10 pt inside its 44 pt box: moved out to the edge More, the time and the volume share.
            // With nothing playing the big key above is the way to AirPlay: this one stays, unseen, as the picker it opens.
            AirPlayPicker(open: store.pickRoute, tint: .white).frame(width: 44, height: 44).offset(x: 10)
                .opacity(session ? 1 : 0).allowsHitTesting(session)
                .accessibilityLabel("AirPlay").accessibilityHidden(!session)
        }
    }
    private var lyricsKey: some View {
        let on = store.lyricsShown
        return Button { Task { await store.lyrics(model, !on) } } label: {
            Image(systemName: on ? "quote.bubble.fill" : "quote.bubble")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(on ? Color.black.opacity(0.78) : Color.white.opacity(0.85))
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.white.opacity(on ? 0.9 : 0.12)))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .allowsHitTesting(!ended && store.s != nil)
        .animation(Motion.quick, value: on)
        .accessibilityLabel("Lyrics on the Mac")
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityIdentifier("switch.lyrics")
    }
    // Its name, the same in every state, with the state under it (gate 12-22: the title changed between "Let HK Invoke
    // Go", "Connect HK Invoke" and the bare name, and the capsule's width with it). A tap connects it, or asks before
    // letting it go while something plays (with nothing playing there is nothing to stop, and one tap does it, as in 344).
    private var speakerConnected: Bool { session ? s?.speakerConnected == true && s?.speakerLost != true : store.speaker?.connected == true }
    private var speakerKey: some View {
        let connected = speakerConnected
        let moving = store.busy("speaker") || ["connecting", "retrying"].contains(s?.speakerState ?? "")
        return Button { if connected, session { confirmLetGo = true } else { Task { await store.speaker(model, !connected) } } } label: {
            HStack(spacing: 8) {
                Image(systemName: connected ? "hifispeaker.fill" : "hifispeaker")
                    .font(.system(size: 16, weight: .semibold))
                    .symbolEffect(.pulse, isActive: moving)
                VStack(alignment: .leading, spacing: 0) {
                    Text(speakerName).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(session ? speakerWords : (store.busy("speaker") ? speakerWords : connected ? "Connected" : "Not connected"))
                        .font(.caption).foregroundStyle(.white.opacity(0.62)).lineLimit(1).contentTransition(.opacity)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 12).padding(.trailing, 14)
            .frame(width: 168, height: 44)
            .background(Capsule().fill(.white.opacity(0.12)))
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        // Full strength while it connects (the state is what he reads then); only the tap waits.
        .allowsHitTesting(!moving && !ended && store.s != nil)
        .accessibilityLabel(speakerName)
        .accessibilityValue(connected ? "Connected" : "Not connected")
        .accessibilityHint(connected ? (session ? "Lets it go, after asking" : "Lets it go") : "Connects it to the Mac")
        .accessibilityIdentifier("switch.speaker")
        .asks("Let \(speakerName) go?", isPresented: $confirmLetGo) {
            Button("Let \(speakerName) Go", role: .destructive) { Task { await store.speaker(model, false) } }
        } message: { Text("The Mac stops playing through it, so your other devices can use it.") }
    }

}

// The section's reads run while the Dashboard is up (its own task, apart from the Console remote's).
// Only while the Dashboard is the tab in front: DuoTabs keeps a visited tab in place unseen, and its reads went on behind
// Status (designer gate on mac-appliance-1125).
struct MacMusicLoop: ViewModifier {
    var on = true
    @EnvironmentObject var model: AppModel
    @Environment(\.duoTabFront) private var front
    func body(content: Content) -> some View { content.task(id: on && front) { if on && front { await MacMusicStore.shared.loop(model) } } }
}
