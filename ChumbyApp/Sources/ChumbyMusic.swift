import SwiftUI

// A song from the Mac's Music library, played on the Chumby (Richard, 2026-11-10: "choosing songs from apple music, idc
// where they actually play from"; 11-11: "Build it"). The Mac's Music app plays it and sends it to the Chumby by AirPlay,
// so the phone only chooses: it can lock, leave the room or leave the house, and the song plays on. The Mac does the
// careful part itself (its sound goes to the Chumby alone, and back to the Mac when the song ends; mac-dash music.js).
struct MacSong: Decodable, Identifiable, Hashable {
    let id: String, name: String, artist: String, album: String, secs: Int
}
// What the Mac's Music is playing on the Chumby right now, if anything.
struct MacPlaying: Equatable { var name: String, artist: String, album: String }

enum MacMusic {
    // The Mac itself, where the app already sends its notification token: baked in when the app is signed. The build's
    // own shots and films give a stand-in Mac at launch (-mac), never kept, so the row and its flows are seen before ship.
    static var address: String {
        if let a = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["mac"] as? String { return a }
        return Bundle.main.object(forInfoDictionaryKey: "MacAddress") as? String ?? ""
    }
    // Shown only where the app knows the Mac, and only when switched on (MacMusicOn, project.yml) or for the build's
    // films: the Mac's search takes 8 to 12 s on his library (measured 11-12), too slow for his phone (gate, 11-12).
    static var on: Bool {
        UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["mac"] != nil
            || Bundle.main.object(forInfoDictionaryKey: "MacMusicOn") as? Bool == true
    }
    static var reachable: Bool { on && URL(string: address)?.host != nil }
    // How long the Mac may go unanswering before it's said (the 11-11 ruling: never on a single miss; opening on cellular,
    // Tailscale takes a few seconds to wake). Until then it's asked again every two seconds, quietly.
    static let patience: TimeInterval = 25
    struct Answer: Decodable {
        var ok: Bool?, error: String?, songs: [MacSong]?, playing: Bool?
        struct Now: Decodable { var name: String?, artist: String?, album: String? }
        var song: Now?
    }
    // What actually failed, said as that: the Mac not reached at all is one thing, the Mac answering with a problem
    // another, and the Mac's Music saying why is a third (its own sentence, mac-dash music.js).
    enum Trouble: LocalizedError {
        case noAnswer, refused(Int), garbled, said(String)
        var errorDescription: String? {
            switch self {
            case .noAnswer: return "Can’t reach the Mac."
            case .refused(let code): return code == 403 ? "The Mac turned the request away." : "The Mac answered with an error (\(code))."
            case .garbled: return "The Mac answered, but not about music."
            case .said(let why): return why
            }
        }
    }
    // One request to the Mac, as its own app makes them (it turns away anything that doesn't say which site it is).
    static func ask(_ path: String, query: [URLQueryItem] = [], post: Bool = false, timeout: TimeInterval = 20) async throws -> Answer {
        guard let base = URL(string: address), let host = base.host,
              var parts = URLComponents(string: address.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/api/music/" + path) else { throw Trouble.noAnswer }
        if !query.isEmpty { parts.queryItems = query }
        guard let url = parts.url else { throw Trouble.noAnswer }
        var r = URLRequest(url: url); r.timeoutInterval = timeout; r.cachePolicy = .reloadIgnoringLocalCacheData
        r.httpMethod = post ? "POST" : "GET"
        r.setValue("\(base.scheme ?? "https")://\(host)\(base.port.map { ":\($0)" } ?? "")", forHTTPHeaderField: "Origin")
        r.setValue("1", forHTTPHeaderField: "x-dash")
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: r) }
        catch let e as URLError where e.code == .cancelled { throw CancellationError() }
        catch is CancellationError { throw CancellationError() }
        catch { throw Trouble.noAnswer }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Trouble.refused(code) }
        guard let a = try? JSONDecoder().decode(Answer.self, from: data) else { throw Trouble.garbled }
        if a.ok != true { throw Trouble.said(a.error ?? "The Mac’s Music didn’t answer.") }
        return a
    }
    // Asked again every two seconds while nothing answers, for `patience` from the first try; anything the Mac does say
    // (an error included) is the answer at once.
    static func persistently<T>(_ op: () async throws -> T) async throws -> T {
        let began = Date()
        while true {
            do { return try await op() }
            catch Trouble.noAnswer where Date().timeIntervalSince(began) < patience {
                try await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }
    static func search(_ text: String) async throws -> [MacSong] {
        try await ask("search", query: [URLQueryItem(name: "q", value: text)], timeout: 35).songs ?? []
    }
    // Reaching the Mac is made sure of first, with a quick question that's safe to ask again; the play itself is sent
    // once, as a second one could start the song over. If its answer doesn't come, the Mac is asked what it's playing.
    static func play(_ song: MacSong) async throws {
        _ = try await persistently { try await ask("now", timeout: 8) }
        do { _ = try await ask("play", query: [URLQueryItem(name: "id", value: song.id)], post: true, timeout: 45) }
        catch Trouble.noAnswer {
            if await now()?.name == song.name { return }
            throw Trouble.said("The Mac stopped answering while it started “\(song.name)”, and it isn’t playing.")
        }
    }
    static func stop() async throws { _ = try await persistently { try await ask("stop", post: true) } }
    static func now() async -> MacPlaying? {
        guard let a = try? await ask("now"), a.playing == true, let s = a.song, let name = s.name else { return nil }
        return MacPlaying(name: name, artist: s.artist ?? "", album: s.album ?? "")
    }
}

extension ChumbyModel {
    // What the Mac is playing on the Chumby, asked again; the Now card shows it with its Stop.
    func loadMacPlaying() async {
        // Not while a song is starting: the Mac says "nothing yet" for those seconds, and the card would flicker.
        guard MacMusic.reachable, macStarting == nil, musicStop == nil else { return }
        let now = await MacMusic.now()
        // nor while it is being stopped: an answer from just before the Stop would bring the song back
        if macStarting == nil, musicStop == nil, now != macPlaying { withAnimation(.snappy) { macPlaying = now } }
    }
    // A song chosen: shown on the Now card at once as starting, since the Mac takes about a quarter of a minute to get
    // it playing on the Chumby. When it is, the card has its Stop; when it couldn't, the card goes back to what was
    // there and says why, in a note that stays until it's put away (music may or may not be playing in his room).
    func playOnChumby(_ song: MacSong) {
        tick()
        letGo("macmusic")
        let it = MacPlaying(name: song.name, artist: song.artist, album: song.album)
        withAnimation(.snappy) { macStarting = it; musicStop = nil }
        Task {
            await RadioStore.shared.giveWay()
            // Only the newest pick's answer counts: a second song chosen while the first was still starting must not be
            // named, or called failed, by the first one's answer arriving late.
            do {
                try await MacMusic.play(song)
                guard macStarting == it else { return }
                withAnimation(.snappy) { macPlaying = it; macStarting = nil }
            } catch {
                guard macStarting == it else { return }
                withAnimation(.snappy) { macStarting = nil }
                if case MacMusic.Trouble.noAnswer = error { fail("macmusic", "Can’t reach the Mac, so “\(song.name)” didn’t start.") }
                else { fail("macmusic", "“\(song.name)” didn’t start. \(error.localizedDescription)") }
            }
        }
    }
    func stopMacMusic() {
        tick()
        letGo("macmusic")
        guard musicStop?.onItsWay != true else { return }
        withAnimation(.snappy) { musicStop = .stopping }
        Task {
            do { try await MacMusic.stop(); withAnimation(.snappy) { macPlaying = nil }; await musicStopped() }
            catch {
                withAnimation(.snappy) { musicStop = nil }
                if case MacMusic.Trouble.noAnswer = error { fail("macmusic", "Can’t reach the Mac, so the song is still playing.") }
                else { fail("macmusic", "The Mac didn’t stop the song. \(error.localizedDescription)") }
            }
        }
    }
}

// A tone tried on the Chumby (12-23, after Richard on 12-22: "the button doesn't change … Just do more polish like that").
// The Chumby plays a tried tone for 6 s (its a=test) and is then quiet by itself; a=test&stop=1 ends it sooner.
extension ChumbyModel {
    static let toneLength: Double = 6
    func tryTone(_ tone: String) {
        // Not under a ring: a tone handed to the Chumby's player would take the ring's place there.
        if let why = alarmBusy { fail("test", "Not while \(why)."); return }
        guard let api else { fail("test", "Couldn’t play it. \(ChumbyWords.notAnswering)."); return }
        tick(); clearFail("test")
        toneAsk += 1; let ask = toneAsk
        withAnimation(.snappy) { toneTry = .starting(tone) }
        Task {
            do { try await api.post("test", extra: "&tone=" + ChumbyAPI.enc(tone)) } catch {
                guard toneAsk == ask else { return }
                withAnimation(.snappy) { toneTry = nil }
                // The 12-24 device build turns a try down under a ring, a snooze, or with an alarm about to ring.
                if case ChumbyError.message(let m) = error, m.hasPrefix("an alarm is") { fail("test", "Not while \(m)."); return }
                fail("test", "Couldn’t play it. \(AlarmWriter.explain(error))")
                return
            }
            guard toneAsk == ask else { return }
            withAnimation(.snappy) { toneTry = .playing(tone) }
            try? await Task.sleep(nanoseconds: UInt64(Self.toneLength * 1_000_000_000))
            // Over by itself (a Stop that landed has already put ▶︎ back, and made this try an old one). A note about
            // this tone goes with it ("Couldn’t stop it. … It ends by itself in a few seconds." stood 4.5 s after the
            // tone had ended, film tonefail, 12-23).
            if toneAsk == ask, toneTry != nil { withAnimation(.snappy) { toneTry = nil }; clearFail("test") }
        }
    }
    func stopTone() {
        guard case .playing(let tone)? = toneTry else { return }
        if let why = alarmBusy { fail("test", "Not while \(why). The tone ends by itself."); return }
        guard let api else { return }
        tick(); clearFail("test")
        let ask = toneAsk
        withAnimation(.snappy) { toneTry = .stopping(tone) }
        Task {
            do {
                try await api.post("test", extra: "&stop=1")
                // The Chumby says it is quiet: ▶︎ again, unless the tone was already over or another was tried meanwhile.
                if toneAsk == ask, toneTry == .stopping(tone) { toneAsk += 1; withAnimation(.snappy) { toneTry = nil } }
            } catch {
                guard toneAsk == ask, toneTry == .stopping(tone) else { return }
                // Not stopped: Stop is back, and the tone ends by itself when its 6 s are up.
                withAnimation(.snappy) { toneTry = .playing(tone) }
                fail("test", ToneWords.stopFailed(error))
            }
        }
    }
}

extension ChumbyModel {
    // The page that tried a tone is closing: the tone is ended without a word (it would end by itself in seconds), and
    // only when one is playing and no alarm is ringing.
    func quietTone() {
        guard toneTry != nil else { return }
        toneAsk += 1; toneTry = nil
        guard alarmBusy == nil, let api else { return }
        Task { try? await api.post("test", extra: "&stop=1") }
    }
}

// A Pandora station played now (Richard, 11-25: "see what u can do abt pandora stations from app"). The Chumby plays it
// through its station player's own start, at the listening volume, and its Music screen and the app's Stop end it. It
// keeps clear of his alarms: it won't start within 20 minutes of a ring, it ends 2 minutes before one, and a ring takes
// over (chumby hook "listen", 2767a9a).
extension ChumbyModel {
    // Asked for: shown on the Now card at once as starting, then as playing when the Chumby's player names this station.
    // If it doesn't within a minute, the card goes back and a note says so.
    func playPandora(_ st: NamedID) {
        letGo("pplay")
        // the note (gate 11-26) goes under the station he tapped, where he is looking, not under the list
        pplayStation = st.id
        if let why = alarmBusy { fail("pplay", "Not while \(why)."); return }
        if let n = state.nextRing(), n.at.timeIntervalSinceNow < 20 * 60 {
            fail("pplay", "The \(n.at.formatted(date: .omitted, time: .shortened)) alarm is less than 20 minutes away. Stations can play again once it has rung.")
            return
        }
        guard let api else { return }
        tick()
        pandoraAsk += 1
        let ask = pandoraAsk
        withAnimation(.snappy) { pandoraStarting = st; musicStop = nil }
        Task {
            // the radio gives way first, without a word (12-25): the Chumby plays one thing
            await RadioStore.shared.giveWay()
            // (12-25: Stop, or another station, pressed while the radio was giving way: this one is never asked for)
            guard pandoraAsk == ask else { return }
            // Only the newest pick counts: a station chosen while another was starting must not be called failed, or
            // playing, by the first one's answer.
            let answer: [String: Any]
            var lostAnswer = false
            do { answer = try await api.post("play", extra: "&s=" + ChumbyAPI.enc(st.id), timeout: 20) }
            // (12-25) Sent, with the answer lost on the way back: the station may well be starting, so it is watched
            // for like any other and "didn't start" is said only if it never plays. It was said at once, and stayed.
            catch where ChumbyAPI.sentThenLost(error) { answer = [:]; lostAnswer = true }
            catch {
                guard pandoraAsk == ask, pandoraStarting == st else { return }
                withAnimation(.snappy) { pandoraStarting = nil }
                fail("pplay", "“\(st.name)” didn’t start. \(AlarmWriter.explain(error))")
                return
            }
            // 11-26: the Chumby's own word when it won't (it keeps clear of his alarms by its own list, which can know
            // more than this phone's), said at once rather than after a minute of "starting"
            if let why = playRefusal(answer) {
                guard pandoraAsk == ask, pandoraStarting == st else { return }
                withAnimation(.snappy) { pandoraStarting = nil }
                fail("pplay", why)
                return
            }
            let asked = Date()
            while Date().timeIntervalSince(asked) < 60 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard pandoraAsk == ask, pandoraStarting == st else { return }
                _ = await loadState()
                if state.music?.pandoraStation == st.id {
                    withAnimation(.snappy) { pandoraStarting = nil }
                    await loadSongs(force: true)
                    return
                }
            }
            guard pandoraAsk == ask, pandoraStarting == st else { return }
            withAnimation(.snappy) { pandoraStarting = nil }
            fail("pplay", lostAnswer ? "“\(st.name)” didn’t start: the Chumby didn’t answer. Try again." : "“\(st.name)” didn’t start on the Chumby. Try again in a minute.")
        }
    }
    // The Chumby's a=play answer when it refused (chalarm 468fcc73: "started": false, "why"), as a sentence; nil otherwise.
    // Its "an alarm rings in N min" is said as the phone's own check says it, by the alarm's clock time (a note that is
    // kept must not go false while he reads it, as "in 12 min" did; gate 11-26).
    func playRefusal(_ answer: [String: Any]) -> String? {
        guard (answer["started"] as? Bool) == false || (answer["started"] as? NSNumber)?.boolValue == false else { return nil }
        let why = (answer["why"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        if why.hasPrefix("an alarm rings in ") {
            let mins = Int(why.dropFirst("an alarm rings in ".count).prefix { $0.isNumber }) ?? 0
            var at = Date().addingTimeInterval(Double(mins) * 60)
            if let n = state.nextRing(), abs(n.at.timeIntervalSince(at)) < 150 { at = n.at }
            return "The \(at.formatted(date: .omitted, time: .shortened)) alarm is less than 20 minutes away. Stations can play again once it has rung."
        }
        if why == "an alarm rings or snoozes" || why == "an alarm is being watched" { return "Not while an alarm is ringing or snoozing." }
        return why.isEmpty ? "The Chumby didn’t start it." : "The Chumby didn’t start it: \(why)."
    }
    // The Chumby's own music stopped, a station still starting included (the Chumby ends that too).
    // The card says so from the press (a turning wheel in Stop's place, "Stopping…"), and "Stopped" only once the Chumby
    // itself says nothing plays (12-22).
    // 12-23: on the ringing page's clock (StopSteps), counted from the press: "Waiting for the Chumby…" at 3 s, and at
    // 12 s Stop is back with "Sent. The Chumby hasn’t confirmed yet." It held "Stopping…" for 20 s and more, and then
    // said something else again. If the music stops after that, the card says so by its ordinary readings.
    func stopChumbyMusic(id: String) {
        guard musicStop?.onItsWay != true else { return }
        letGo("pplay"); clearFail(id)
        pandoraAsk += 1
        let ask = pandoraAsk   // a station picked while this waits is newer: nothing here speaks over it (gate B 12-22)
        let began = Date()
        withAnimation(.snappy) { musicStop = .stopping }
        let sent = cmd("stopmusic", id: id, holdFor: 1)   // readings wait a second, not five: the answer is looked for at once
        // The waiting word comes by the clock, whether the command's own answer is in by then or not.
        Task {
            try? await Task.sleep(nanoseconds: UInt64(StopSteps.waitingAt * 1_000_000_000))
            if pandoraAsk == ask, musicStop == .stopping { musicStop = .waiting }
        }
        Task {
            // (12-25: a station still "Starting…" goes too. Its own start gave up watching when Stop was pressed, so
            // nothing else would ever take the word down, and its row stayed dead.)
            guard await sent.value else { if pandoraAsk == ask { withAnimation(.snappy) { musicStop = nil; pandoraStarting = nil } }; return }   // cmd has said why
            while StopSteps.step(elapsed: Date().timeIntervalSince(began) + 1) != .unconfirmed {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard pandoraAsk == ask else { return }
                // only a reading taken since the press counts: the Mac's copy can be from before it
                if await loadState(), !state.musicPlaying { break }
            }
            guard pandoraAsk == ask else { return }
            // (a last look that is cut short doesn't hold the key past its time)
            let left = StopSteps.unconfirmedAt - Date().timeIntervalSince(began)
            if state.musicPlaying, left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)) }
            guard pandoraAsk == ask else { return }
            withAnimation(.snappy) { pandoraStarting = nil }
            if state.musicPlaying { withAnimation(.snappy) { musicStop = nil }; fail(id, StopSteps.unconfirmed) }
            else { await musicStopped() }
        }
    }
    // "Stopped", with the tap that says it's done, then the card at rest.
    private func musicStopped() async {
        Haptic.fire(.done)
        withAnimation(.snappy) { musicStop = .stopped }
        #if canImport(UIKit)
        UIAccessibility.post(notification: .announcement, argument: "Music stopped")
        #endif
        try? await Task.sleep(nanoseconds: 2_200_000_000)
        if musicStop == .stopped { withAnimation(.snappy) { musicStop = nil } }
    }
}

// The build's poses of all this (ci branch films), driven from here so the views carry one line each. Never on his phone:
// only with a -pose at launch.
@MainActor enum MacMusicPose {
    static var pose: String { ChumbyModel.pose }
    static var active: Bool { pose.hasPrefix("mac") }
    // A song the stand-in Mac has, for the poses that start one without the picker.
    static let song = MacSong(id: "00000000000000A1", name: "Blue in Green", artist: "Miles Davis", album: "Kind of Blue", secs: 337)
    // Once per launch each: Sounds' row appears again when the picker closes (and twice in two panes), and must not
    // open it again; each opening of the picker types once and picks once.
    static var posed = false
    static var opens = 0
    static var picks = 0
    // Sounds: when the picker opens, and when it opens again for a second pick during a start.
    static func sounds(_ model: ChumbyModel, open: @escaping () -> Void) async {
        guard active, !posed else { return }
        posed = true
        // Its own task, not the row's: the row can be redrawn as a new cell mid-pose (open upright), which would end it.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            switch pose {
            case "macgone": model.playOnChumby(song)
            case "macpick", "macpickgone", "macplay", "machome", "macfail", "macsecond", "macdrag", "macclose", "macpicknokb":
                open()
                guard pose == "macsecond" else { return }
                // The second pick lands while the first is still starting (searches take 9 s, as his library's do).
                try? await Task.sleep(nanoseconds: 14_000_000_000)
                open()
            default: break
            }
        }
    }
    // In the picker: the words typed as he would, a moment after it opens. Returns them, or nil for no pose.
    static func typing() async -> String? {
        guard active, opens < 2 else { return nil }
        opens += 1
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        return opens > 1 ? "so what" : "blue"
    }
    // With the list there, whether to pick its first song (the flows), once per opening.
    static func shouldPick() -> Bool {
        guard active, !["macpick", "macpickgone", "macdrag", "macclose", "macpicknokb"].contains(pose), picks < opens else { return false }
        picks += 1
        return true
    }
    // The Close button's path, once per launch.
    static var closed = false
    static func shouldClose() -> Bool {
        guard pose == "macclose", !closed else { return false }
        closed = true
        return true
    }
    // Home: the pick made on Sounds, then Home, where the Playing card carries it on.
    static func afterPick(_ model: ChumbyModel) {
        guard pose == "machome" else { return }
        Task { try? await Task.sleep(nanoseconds: 1_500_000_000); model.tab = 0 }
    }
}

// What he has typed in the picker and what came back, kept by Sounds rather than the page: the page is a cover or a
// pane by posture, two different views, and a turn or fold must never lose what he typed (11-11 ruling).
@MainActor final class MacSongDraft: ObservableObject {
    @Published var text = ""
    @Published var songs: [MacSong] = []
    @Published var searched = ""
    func clear() { text = ""; songs = []; searched = "" }
}

// Choosing the song: a search of the Mac's Music library, in the system's sheet with its Close in every posture. The field is the page's own, under the title, with
// the keyboard up as the page opens (the system search bar arrived in three beats, hid the title and Close behind a
// second ✕, and floated over the results). A tap closes the page at once, and Sounds' Now card shows the song starting:
// the wait for the Mac (about a quarter of a minute) is never spent looking at a spinner in a list. The Mac's own search
// takes 8 to 12 s on his library (measured 11-12) and answers at most 25 songs.
struct MacSongPicker: View {
    @EnvironmentObject var model: ChumbyModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var draft: MacSongDraft
    @Environment(\.horizontalSizeClass) private var size
    @State private var searching = false
    @State private var problem: String?
    // "Still trying" is a live status, not a note to put away: it goes by itself when the Mac answers.
    @State private var stillTrying = false
    @FocusState private var fieldOn: Bool
    static let title = "Play on the Chumby"
    func length(_ secs: Int) -> String { String(format: "%d:%02d", secs / 60, secs % 60) }
    // The keyboard is let go first, so it goes down with the page rather than lingering over Sounds (11-12 gate).
    func close() { fieldOn = false; dismiss() }
    func choose(_ s: MacSong) { model.playOnChumby(s); close(); MacMusicPose.afterPick(model) }
    var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Song, artist or album", text: $draft.text)
                .focused($fieldOn).submitLabel(.search)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
        }
        .padding(.horizontal, 14).frame(minHeight: 44)
        .glassEffect(.regular, in: Capsule())
    }
    @ViewBuilder var sections: some View {
        if let problem { Section { FailNote(text: problem, dismiss: { withAnimation(.snappy) { self.problem = nil } }) }.listRowBackground(GlassRow()) }
        Section {
            // One calm line for the wait, whatever it is: the library being looked through, or the Mac not answering yet
            // (never a red note as well: 11-12 gate).
            if searching && (draft.songs.isEmpty || stillTrying) {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(stillTrying ? "Can’t reach the Mac. Still trying…" : "Looking in the Mac’s library…").foregroundStyle(.secondary)
                        .contentTransition(.opacity)
                }
            }
            ForEach(draft.songs) { s in
                Button { choose(s) } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.name).lineLimit(1)
                            Text([s.artist, s.album].filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        if s.secs > 0 { Text(length(s.secs)).font(.subheadline).monospacedDigit().foregroundStyle(.secondary) }
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // Results of the question before this one, while the new one is asked: dimmed, so it shows.
                .opacity(searching ? 0.45 : 1)
                .accessibilityHint("Plays it on the Chumby")
            }
            if draft.songs.isEmpty && !searching && !draft.searched.isEmpty && draft.searched == draft.text.trimmingCharacters(in: .whitespaces) && problem == nil {
                Text("No songs like that in the Mac’s library.").foregroundStyle(.secondary)
            }
        }
        .listRowBackground(GlassRow())
    }
    // Nothing reads through the keyboard's glass: the list fades out over its last 18 pt, above the keyboard when it's
    // up (the list ends there) as the tabs do over the bar (11-05).
    var foot: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 10)
            Rectangle()
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 18)
        }
    }
    var body: some View {
        Group {
                NavigationStack {
                    // The field in the page's own layout, under the bar; the list starts below it, so no row reads
                    // through the field's glass, and its rows fade in under it as they do above the keyboard.
                    VStack(spacing: 0) {
                        field.padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 4)
                        List { sections }
                            .seaList()
                            .scrollDismissesKeyboard(.immediately)
                            .mask(foot)
                    }
                        .background { SeaBackground().ignoresSafeArea() }
                        .navigationTitle(Self.title).navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            // Close, not Done: nothing here is confirmed by it (a pick closes the page itself).
                            ToolbarItem(placement: .cancellationAction) { Button { close() } label: { Label("Close", systemImage: "xmark") } }
                        }
                }
                .tint(ChumbyPalette.acc(scheme == .dark))
        }
        .animation(.snappy, value: draft.songs)
        .animation(.snappy, value: stillTrying)
        // The keyboard comes up with the page, not after it.
        // (Moved by a turn or fold with words already typed, it comes back as it was, without pushing the keyboard up.)
        .defaultFocus($fieldOn, draft.text.isEmpty)
        .onAppear { if draft.text.isEmpty { fieldOn = true } }
        .task { if draft.text.isEmpty, let words = await MacMusicPose.typing() { draft.text = words } }
        .onChange(of: draft.songs) {
            guard !searching, let first = draft.songs.first else { return }
            if MacMusicPose.shouldPick() { Task { try? await Task.sleep(nanoseconds: 1_500_000_000); choose(first) } }
            else if MacMusicPose.shouldClose() { Task { try? await Task.sleep(nanoseconds: 1_500_000_000); close() } }
            else if MacMusicPose.pose == "macpicknokb" { Task { try? await Task.sleep(nanoseconds: 800_000_000); fieldOn = false } }
        }
        // Asked a moment after he stops typing, and only the newest question's answer is shown.
        .task(id: draft.text) {
            let q = draft.text.trimmingCharacters(in: .whitespaces)
            guard q.count >= 2 else { draft.songs = []; searching = false; stillTrying = false; return }
            // Already answered (the page moved by a turn or fold): kept as it is, not asked again.
            if draft.searched == q && !draft.songs.isEmpty { return }
            try? await Task.sleep(nanoseconds: 450_000_000)
            if Task.isCancelled { return }
            searching = true
            // Nothing answering is asked again quietly; only after `patience` is it said, calmly, and asked on until the
            // Mac answers, when it goes by itself. What the Mac does say is shown as it is.
            let began = Date()
            while !Task.isCancelled {
                do {
                    let found = try await MacMusic.search(q)
                    if Task.isCancelled { return }
                    searching = false
                    draft.songs = found; draft.searched = q
                    withAnimation(.snappy) { problem = nil; stillTrying = false }
                    return
                } catch MacMusic.Trouble.noAnswer {
                    if Task.isCancelled { return }
                    if Date().timeIntervalSince(began) >= MacMusic.patience, !stillTrying { stillTrying = true }
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                } catch {
                    if Task.isCancelled { return }
                    searching = false
                    draft.songs = []; draft.searched = q
                    withAnimation(.snappy) { stillTrying = false; problem = error.localizedDescription }
                    return
                }
            }
        }
    }
}
