import Foundation
import ImageIO
import SwiftUI
import WidgetKit
#if canImport(UIKit)
import UIKit
#endif
#if canImport(UIKit)
import UIKit
#endif
struct Film: Identifiable, Hashable {
    let slug: String, title: String, year: String, poster: String, note: String
    var imdb = ""
    var id: String { slug + note }
    var media: MediaItem { MediaItem(title: title, subtitle: note.isEmpty ? year : note, art: poster, id: imdb, kind: "movie", slug: slug) }
}

// Observed property by property: a view redraws only for what it actually reads, so a status reading that changes the
// position doesn't redraw every key and card in every tab.
@MainActor @Observable
final class TVModel {
    var status: TVStatus?
    // True until the first answer since launch. Until then the status is the one kept from last time: good for laying
    // out the pages, but not for saying what's playing, where it's got to, or whether it's paused.
    var staleStatus = true
    // When the status kept from last time was written. Opening on it, the Remote draws it at full strength unless it is
    // truly old (gate A on r8: the kept picture and the whole transport row dimmed for 2.9 s on every cold open, then
    // brightened at once, the most noticeable thing left on his slow bridge).
    @ObservationIgnored private(set) var keptAt: Date?
    static let keptFreshFor: TimeInterval = 12 * 3600
    // Opening on a kept status recent enough to stand at full strength until the TV answers.
    var keptFresh: Bool { staleStatus && keptAt.map { Date().timeIntervalSince($0) < Self.keptFreshFor } == true }
    // Opening on a kept reading too old to stand for now: its whole face (picture, words, keys) is drawn from it, dimmed
    // together, and the first fresh reading turns all of it at once (gate A on r22, A).
    var keptOld: Bool { staleStatus && starting == nil && !keptFresh }
    let mirrorStore = MirrorStore()
    // The TV's screen on the Remote: on unless he's turned it off, and kept that way.
    var mirrorLive = true
    #if os(iOS)
    let live = LiveMirror()
    #endif
    // Where the Remote's picture of the TV is on the display, while it's there. Not published: only read, never drawn.
    @ObservationIgnored var mirrorSlot: CGRect?
    // Where a pick last landed on the Remote, by the screen's size and what kind of thing it was, kept between launches:
    // the launch's first pick aims there at once, the Remote not yet built to say where its picture is (it waited on
    // that, up to a second), and follows the real place as soon as it's known.
    @ObservationIgnored private var landedSlots: [String: [Double]] = UserDefaults.standard.dictionary(forKey: "mirrorSlots") as? [String: [Double]] ?? [:]
    // Where the last pick landed (the Remote's picture, window points) and the window's size then: for a card thrown
    // from a shelf to fly straight there before its own pick is made.
    @ObservationIgnored var lastLanded: (rect: CGRect, window: CGSize)?
    func rememberedSlot(_ key: String) -> CGRect? {
        guard let v = landedSlots[key], v.count == 4, v[2] > 20 else { return nil }
        return CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
    }
    func rememberSlot(_ r: CGRect, _ key: String) {
        let v = [r.minX, r.minY, r.width, r.height].map { Double($0) }
        guard r.width > 20, landedSlots[key] != v else { return }
        landedSlots[key] = v
        UserDefaults.standard.set(landedSlots, forKey: "mirrorSlots")
    }
    @ObservationIgnored private var mirrorViewers = 0
    // The poster standing in on the Remote's picture for a film just flicked, until the TV's own word catches up.
    private(set) var standInArt: String?
    @ObservationIgnored private var standInUntil = Date.distantPast
    var standInNow: String? { standInUntil > Date() ? standInArt : nil }
    func standIn(_ art: String) { whenLanded { [self] in standInArt = art; standInUntil = Date().addingTimeInterval(30) } }
    // A thrown card in the air (220 ms at most): what its start shows waits for the landing, so the flight is the one
    // thing drawn while the request itself has already left at the release (rework spec 1202, 5.2.2: "the send leaves at
    // the release; the flight is drawing only"). Opened by the landing, or 300 ms on by a timer if the landing never
    // comes (the card's view gone mid-flight), so nothing waits on an animation's callback.
    @ObservationIgnored private var airborne: [() -> Void]?
    @ObservationIgnored private var airSerial = 0
    func takeOff(flight: Double = 0) {
        if airborne == nil { airborne = [] }
        airSerial += 1
        let mine = airSerial, at = Date()
        // The fallback comes after this flight's own end, never inside it: flights run 0.16 to 0.45 s at his speed, and a
        // fixed 300 ms changed a slow throw's state mid-air (gate 12-23).
        let wait = max(0.3, flight + 0.12)
        HandLog.note(String(format: "take-off: the start's state waits for the landing (flight %.0f ms, fallback at %.0f ms)", flight * 1000, wait * 1000))
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard self.airSerial == mine, self.airborne != nil else { return }
            HandLog.note(String(format: "landing timer: state applied without the landing, %.0f ms after take-off", Date().timeIntervalSince(at) * 1000))
            self.touchedDown()
        }
    }
    func touchedDown() {
        guard let q = airborne else { return }
        airborne = nil
        for f in q { f() }
    }
    // Run now, or as the thrown card lands if one is in the air; in order either way.
    func whenLanded(_ f: @escaping () -> Void) { if airborne != nil { airborne?.append(f) } else { f() } }
    // When a flick's controls last handed over to the Remote, so its keys can settle in after the screen lands.
    var remoteArrival = Date.distantPast
    // When the flick's screen actually starts its move onto the Remote's picture, which the keys follow closely.
    @ObservationIgnored var remoteMoveAt = Date.distantPast
    // While a flick's screen is moving onto the Remote's picture: that picture stays hidden under it until the screen has
    // landed, or the two showed at once, the one below peeking out under the one moving.
    // Nothing on the Remote starts while a flick's screen is coming onto it (the mirror connecting, its still being
    // fetched): any of it on the main thread during the move was a visible hitch (r26). It starts the moment the move ends.
    var flickHandoff = false {
        didSet { if oldValue && !flickHandoff { warmMirror(); if mirrorLive && mirrorViewers > 0 && !liveShowing { Task { await loadMirror() } } } }
    }
    // The flick screen is on a show's or a stream's page (not the card): the side bar stays usable, and a tab leaves it.
    var flickChoosing = false
    // The flick's page is fully up: only then are the pages under it put out of sight, so nothing between them is ever
    // black (the flick page fades up over what he tapped, which then goes unseen).
    var flickArrived = false
    // The flick's stage is up over a page (not yet moving onto the Remote): the page steps out of sight under it, so its
    // rows never ghost through the stage's fade (r18).
    var flickCovering = false
    // The Remote's tab has been built once (its first build is the costly one: 200-700 ms in CI), and it is being built
    // now, unseen under a flick's page and a veil, ahead of the first pick (FlickScreen.warmRemote). While warming nothing
    // of it starts: no live picture, no reading.
    @ObservationIgnored var remoteBuilt = false
    @ObservationIgnored var remoteWarming = false
    // A film's colour kept on the pages behind after the flick closes, until something else is playing.
    @ObservationIgnored var moodArt: String?
    func keepMood(until art: String) { moodArt = art }
    var reachable = true
    // "Can't reach the Mac" only after the Mac has failed to answer for a while, never on one missed reading: a network
    // change, Tailscale reconnecting after the phone wakes, or the dashboard restarting each lost a reading or two and put
    // the red note up for a moment (Richard, 2026-11-10: "cant reach the mac is tailscale on keeps happening in tv and
    // its annoying"). Not in the first seconds back in the foreground either, while the tunnel comes back.
    // The app's one rule for it (as the Chumby and Mac Pro apps): kept readings show at once and at full strength, a
    // failed reading is retried every 2 s, and nothing is said for about 25 s; then a calm amber "Can't reach the Mac".
    // Red only when the TV itself is down (Richard, 11-11: a blip leaves no trace; calm status only after sustained
    // failure).
    @ObservationIgnored private var failingSince: Date?
    @ObservationIgnored private var foregroundAt = Date()
    static let unreachableAfter: TimeInterval = 25, settleAfterForeground: TimeInterval = 25
    var retrying: Bool { failingSince != nil }
    // When the Mac last came back: a box failure counted from before then belongs to the outage, not to the TV.
    @ObservationIgnored private(set) var reachedAt = Date.distantPast
    // The TV is known to be out of reach: by the Mac's own word, or the Mac's own silence past its grace.
    static func tvOut(_ m: TVModel) -> Bool { !m.reachable || m.foundOut || (!m.staleStatus && m.status?.online == false) }
    // He pressed or threw, and nothing came back from the TV: known from then on, until a reading has the TV on it again. The words
    // came at once and the keys stood lit under them for as long as the readings took to say the same (18 s on Music).
    private(set) var foundOut = false
    private func goOut() {
        guard !Self.tvOut(self) else { return }
        outNow = TVNow.standing(self); foundOut = true
        screenFollows()
    }
    // Since when it has been out: what plays there can't be followed from then, so no clock runs on past it.
    @ObservationIgnored private var outAt: Date?
    // What the lip said was on as it went.
    @ObservationIgnored private(set) var outNow: TVNow?
    // The song that was on as it went: Music's player stays as it was, dimmed. The reading that says the TV is gone has none.
    @ObservationIgnored private var outSong: TVStatus.Music?
    // Whether the TV is in doubt now, before anything is said of it (OutRule): a press then shows nothing ahead of the TV.
    var reachDoubted: Bool { OutRule.doubted(missed: failingSince != nil, offline: offlineSince != nil || Self.tvOut(self), asking: loadingSince.map { Date().timeIntervalSince($0) }) }
    private func missed() {
        guard !Task.isCancelled else { return }
        let now = Date()
        if failingSince == nil { failingSince = now }
        if now.timeIntervalSince(failingSince!) >= Self.unreachableAfter, now.timeIntervalSince(foregroundAt) >= Self.settleAfterForeground, reachable {
            if !Self.tvOut(self), status != nil { outNow = TVNow.standing(self) }
            reachable = false
        }
        screenFollows()
    }
    var watchlist: [Film] = []
    var friends: [Film] = []
    var recommended: [Film] = []
    var flicking: FlickTarget?
    // The title pages showing, newest last, by tab: the tab draws the newest one's ground behind its lip and its page as
    // one, so there's no band where the lip sits above the stack (gates 3 and 4).
    struct TitleGroundEntry: Equatable { let id: UUID; let tab: Int; let art: String }
    var titleGrounds: [TitleGroundEntry] = []
    @ObservationIgnored private var lastFlick: (id: String, at: Date)?
    // The colour of wherever you are: an app's own, or whatever you've picked. Nil lets what's playing set it. Set to what
    // it already is, nothing redraws: every page's ground reads it, and the pick set it again to the same colour in the
    // turn that brings the Remote up.
    var mood: Color? {
        get { access(keyPath: \.mood); return moodStore }
        set { guard newValue != moodStore else { return }; withMutation(keyPath: \.mood) { moodStore = newValue } }
    }
    @ObservationIgnored private var moodStore: Color?
    // The cover of the last thing flicked, for when the TV's player has none of its own to show.
    var lastArt: String?
    var lastArtPkg: String?
    @ObservationIgnored var lastArtTitle: String?
    // A picture for what an app is playing: its real poster if the Mac found one, else the cover of what was flicked to
    // it if that's still what's on, else the app's own banner. Never the cover of something that played before.
    // The cover for the Dynamic Island: what's on per this reading (the poster, the thumbnail or the album), never the app's
    // own icon, which the island draws as its glyph instead.
    func islandArt(_ s: TVStatus) -> String? {
        let a = s.session.flatMap { $0.pkg == "com.codex.musicwebtv" ? nil : picture(for: $0) } ?? s.music?.art
        return a?.contains("/api/tv/icon") == true ? nil : a
    }
    // A real picture of what's playing, never the app's own banner: the backgrounds and the pictures of what's on use
    // this (r21: the Remote's background was a blown-up STREMIO wordmark, and YouTube's picture a white banner).
    func poster(for s: TVStatus.Session) -> String? {
        picture(for: s).flatMap { $0.contains("/api/tv/icon") ? nil : $0 }
    }
    // What the Remote's picture draws for a film or a show: wide, so it fills the box. An episode's own still; else the title's
    // wide picture; else its poster.
    func remoteArt(_ s: TVStatus.Session) -> String? {
        if s.pkg == "com.stremio.one" {
            if s.seasonEpisode != nil, let u = MirrorView.showPicture(s, NextUp.shared.series, wide: true) { return u }
            let id = (s.streamOf ?? "").split(separator: ":").first.map(String.init)
            if let p = poster(for: s) { return WidePicture.shared.best(p, imdb: id) }
            return episodeArt(s).map { WidePicture.shared.best($0, imdb: id) }
        }
        return poster(for: s)
    }
    // And for a throw on its way: the same rule from what was thrown, so the picture is one from the send to the film.
    func startArt(_ s: Starting) -> String {
        guard let r = startingTarget?.item.stremioRef, startingTarget?.item.title == s.title else { return s.art }
        if r.type == "series", let still = NextUp.cached(r.imdb)?.episodes.first(where: { $0.id == r.video })?.thumb, !still.isEmpty { return still }
        return WidePicture.shared.best(s.art, imdb: r.imdb)
    }
    // The picture behind every page: what's on, and never a banner; with none, the last real one stays.
    // A Stremio episode with no poster of its own: the episode's picture (its still, else the show's poster), the one the
    // Remote's picture draws (MirrorView.film), so the wall is that episode's colour. Taken from nowArt alone it was the
    // app's banner, which the wall never shows, so an episode never had a wall: opened on one, the wall stayed the last
    // film's brown or the idle purple for good (gate A on r26, A4: typing-upright 13.56 s, cold-open-folded 7.09 s on).
    var ambienceArt: String? {
        if !otherAirPlay, !keptSongFirst, videoIsCurrent, let s = status?.session, let a = episodeArt(s) { return a }
        return nowArt.flatMap { $0.contains("/api/tv/icon") ? nil : $0 }
    }
    // The episode's own picture, for an episode on Stremio that has no poster.
    func episodeArt(_ s: TVStatus.Session) -> String? {
        guard s.pkg == "com.stremio.one", poster(for: s) == nil else { return nil }
        return MirrorView.showPicture(s, NextUp.shared.series)
    }
    func picture(for s: TVStatus.Session) -> String? {
        if let a = s.art, !a.isEmpty { return a }
        if s.pkg == lastArtPkg, let a = lastArt, let t = lastArtTitle, let now = s.description.first,
           TVStatus.Session.sameName(now, t) || TVStatus.Session.sameName(s.showName, t) { return a }
        return url("/api/tv/icon?pkg=\(s.pkg)&v=2")?.absoluteString
    }
    // The flick screen brings itself in and out, so the system's slide stays out of it. Whatever was being typed into is
    // done with: the keyboard never stays up over what a search led to (Richard, 2026-11-05).
    func flick(_ target: FlickTarget) {
        Keyboard.dismiss()
        // Sent as it is, no page, no tab change. No key in the app asks for this any more (12-23: a tap on an episode, and
        // the next and previous keys, open the card with its streams, his 11-10 choice; only a flick plays). Kept for a
        // caller that is itself a throw. The same one twice within three seconds is the same press.
        if target.autoplay {
            if let l = lastFlick, l.id == target.item.id, Date().timeIntervalSince(l.at) < 3 { return }
            lastFlick = (target.item.id, Date())
            tick()
            if target.send != nil || target.item.stremioRef == nil { Thrower.sendPlain(self, target: target) }
            else { Thrower.sendBest(self, item: target.item, velocity: .zero) }
            return
        }
        // Anything else he tapped opens as its page on the tab he is on: the poster a card for his hand (brief 3.4). The
        // page is pushed by the tab's own stack, so the system's Back returns to the exact place he came from.
        SpeedMark.begin("title")
        PicLog.note("title asked: \(ShelfSend.episodeLine(target.item) ?? target.item.title)\(target.chosen ? ", chosen" : "")")
        titleAsk = target
        titleAsks += 1
    }
    // The title asked for, and each ask counted, for the showing tab's stack to push.
    @ObservationIgnored var titleAsk: FlickTarget?
    var titleAsks = 0
    // The thing on a card is what the TV is playing now (the same film, or the episode named on the card): tapping it goes
    // straight to the Remote, with nothing thrown, prepared or sent, and asked to play if it's paused (r17 item 6). A show
    // without an episode on its card still opens its page, which says "On the TV".
    func isOnTV(_ item: MediaItem, _ source: MediaSource) -> Bool {
        if item.isYouTube {
            guard !staleStatus, videoIsCurrent, let s = status?.session, s.pkg == "com.google.android.youtube.tv", let now = s.description.first else { return false }
            return TVStatus.Session.sameName(now, item.title)
        }
        guard source == .stremio, let ref = item.stremioRef else { return false }
        if ref.type == "series" { guard let v = ref.video else { return false }; return isOn(imdb: ref.imdb, title: item.title, episode: v) }
        return isOn(imdb: ref.imdb, title: item.title, episode: nil)
    }
    // The one answer to "is this what the TV's playing now", for the card's tap, the show page's key and the throw itself
    // (r20: the throw's own check lacked both of these, and could resend an episode or swallow a film).
    // Only on a fresh reading: the status kept from the last launch said a film was on that had long finished, and a throw
    // was swallowed as "already on" (r19). A show's episode is the series lookup's when that's done, otherwise the session's
    // own season and episode and show name (r19: a race offered to resume what was on). `episode` is Stremio's "tt…:s:e".
    func isOn(imdb: String, title: String, episode: String?) -> Bool {
        guard !staleStatus, videoIsCurrent, let s = status?.session, s.pkg == "com.stremio.one" else { return false }
        // The Mac has said that a throw plays, and the reading is still of what was on before it: that is on no longer.
        if let st = starting, st.landed, !st.failed, let r = startingTarget?.item.stremioRef, r.imdb != imdb || (r.type == "series" ? r.video : nil) != episode { return false }
        // One thing is on, and one thing only is marked as on: what the Mac said this session is, while the TV names it
        // otherwise, is that and no other (gate A on r34: Episodes 2 and 3 both marked).
        // A reading with a season and episode of its own decides alone.
        if let h = heardAs, h.mark == Self.mark(s), h.video == nil || s.seasonEpisode == nil { return h.imdb == imdb && h.video == episode }
        if let episode {
            // The reading's own season and episode first (EpisodeRule): the show's looked-up episode follows it by a moment.
            let listed = NextUp.shared.series.flatMap { $0.imdb == imdb ? $0.current == episode : nil }
            guard listed != nil || s.isShow(title) else { return false }
            return EpisodeRule.isOn(said: s.seasonEpisode, asked: NextUp.number(episode, of: imdb), listed: listed)
        }
        guard let now = s.description.first, !now.isEmpty else { return false }
        return TVStatus.Session.sameName(now, title)
    }
    // What a throw asks: it is on the TV and playing, so there is nothing to send. Paused, it is thrown like anything
    // else: the Mac plays it on if its player is still up, and brings it back if it was left behind the home screen
    // (gate B on r32, H2: such a throw was swallowed as "Already on the TV" and a bare play key went to whichever app
    // held the media keys).
    func isPlayingOnTV(_ item: MediaItem, _ source: MediaSource) -> Bool { isOnTV(item, source) && status?.session?.playing == true }
    // Another stream of the film the TV has on, which he chose himself (its row thrown, or its tick set by his hand): that is
    // a throw like any other, never "Already on the TV" (gate B on r34, H5). The Mac names the file it started
    // (`streamFile`); when it can't (the film was put on at the TV), his choice is taken at its word.
    func isOtherStream(_ item: MediaItem, _ stream: StremioStream, picked: Bool, among list: [StremioStream]) -> Bool {
        guard picked, !stream.isPick, isOnTV(item, .stremio), let s = status?.session else { return false }
        // The Mac can't say which file it is (restarted since, or the film was put on at the TV): the one he last threw for
        // this title is the likeliest to be on, and throwing it again doesn't start the film over; any other goes.
        guard let file = s.streamFile, !file.isEmpty else {
            guard let r = item.stremioRef else { return true }
            return PlayedStream.file(r.imdb + "/" + (r.type == "series" ? r.video ?? "" : "")) != stream.description
        }
        // Two rows of the same file name (one release from two add-ons) can't be told apart by it: his choice stands.
        return file != stream.description || list.filter { $0.description == file }.count > 1
    }
    // What a tap asks: it is what the TV is showing (playing, or paused with its player in front), so the Remote is the
    // place for it. Paused behind something else, it opens as its page, as any other card.
    func isShowingOnTV(_ item: MediaItem, _ source: MediaSource) -> Bool {
        guard isOnTV(item, source), let s = status?.session else { return false }
        return s.playing || s.pkg == status?.app
    }
    func showOnRemote() {
        Keyboard.dismiss()
        // Asked to play only when its own player is what's in front: the key goes to whoever holds the media keys.
        if let s = status?.session, !s.playing, s.pkg == status?.app { holdPlay(true); key("resume") } else { tick() }
        tab = 0
    }
    func closeFlick() {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { flicking = nil; flickRetired = false }
    }
    // Landed on the Remote, the flick's screen is hidden and out of touch's way but kept a moment longer, and taken down
    // only once the Remote's keys have settled: taken down at once, its teardown was ~70 ms of the stall at the hand-over
    // (review of dfd490e, speed 3). A new flick in the meantime simply replaces it.
    var flickRetired = false
    // Which search or send box has the keyboard, if any: the tab bar steps aside for it (TypingHidesTabBar).
    var typingIn: String?
    func retireFlick() {
        guard let id = flicking?.id else { return }
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { flickRetired = true }
        Task {
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard flickRetired, flicking?.id == id else { return }
            closeFlick()
        }
    }
    // A start the flick sent, kept here rather than by the flick screen, which closes as he lands on the Remote: the
    // Remote's picture shows it (the poster, the light lapping its edge) until the TV plays it or says no.
    struct Starting: Equatable {
        var title: String
        var art: String
        var line: String?
        var phase: String?
        var since = Date()
        var failed = false
        var played = false
        // The Mac has said, on this throw's own line, that the TV plays it (LandRule): the landing has been felt, and the
        // lip and the title page say it plays, by this start's own name until the TV's reading has the name too.
        var landed = false
        // Another stream of the film that is on (or paused) on the TV: until it has landed on the Mac's word, a reading that
        // names the film is of the stream playing before it, and says nothing (gate B on r34, H5).
        var switching = false
        var token: String?
        // When the step it's on arrived, so "Still…" counts from that step and not from the send; and what a later try
        // is (the next stream, the same one again, or after something covered it), kept until that try's player is up
        // so its line can be read: on its own it lasted 0.3 s before the next step replaced it.
        var phaseAt = Date()
        var tryKind: String?
        var tries = 1
        // What the lip says in place of its own line: "Finding the stream…" while a shelf throw looks for one, and why it
        // failed when nothing could be sent.
        var note: String? = nil
        // Failed for a reason that is no stream's fault, in plain words: the Mac was never reached (the phone away with
        // Tailscale off, the Mac down), or something else came up over the start on the TV. The way on is then the same
        // throw again, never "Choose another".
        var againWhy: String? = nil
        // That ending was never the Mac's own answer (no word from it at all, or the line lost part way): the start may
        // be running on the TV all the same, so a reading that shows it is followed, and "Try again" asks before it starts.
        var unheard = false
        // A plain send (a YouTube video, a link): the app it lands in ("" when it can be any), and what the TV was
        // playing as it left. Its landing is a reading taken after the send that shows that app playing this, or
        // something new. Nil for a stream's start, which the Mac itself follows to its first frame.
        var lands: String? = nil
        var was: String = ""
    }
    var starting: Starting?
    // What to reopen for "Choose another", with the streams that didn't start set apart.
    @ObservationIgnored var startingTarget: FlickTarget?
    @ObservationIgnored var startingAvoid: Set<String> = []
    // A shelf throw's request (startStream), kept so a newer start or the start called off ends it: its retries after a
    // dropped line never send an older title over a newer one.
    @ObservationIgnored var shelfStart: Task<Void, Never>?
    // The last stream send as it was made (the title, the stream he chose, where it starts), for "Try again" after a send
    // that never reached the Mac.
    // `press`: "Try again". `join`: the Mac says it is starting this very thing: followed, and never started from here.
    enum Resend { case press, join }
    @ObservationIgnored var resend: ((Resend) -> Void)?
    // Whether a start is open now, by the model's own word and not by what is drawn (which may wait for a landing).
    @ObservationIgnored var startOpen = false
    func beginStart(_ s: Starting, target: FlickTarget, flick: String?) {
        shelfStart?.cancel(); shelfStart = nil
        startFlick = flick; calledOff = false
        startingTarget = target
        startOpen = true
        // A new title's start: the streams an earlier one set apart are no longer this one's (tokens are positional, s0, s1,
        // so a later "Choose another" would grey out the wrong ones). The page carries its own set apart in its target.
        startingAvoid = []
        // Nor has it landed: the same token thrown again would read as the last one's landing.
        // And the last one's letting go, held until its landing has been drawn (landStart), is not to end this one.
        landWait = nil
        // Its wide picture is fetched now, for the Remote to have it by the time he looks.
        if let u = URL(string: startArt(s)), !ImageStore.shared.ready(u) { Task { await ImageStore.shared.prepare(u) } }
        landedToken = nil; heardAs = nil; unheardEnd = nil; endedLost = false
        // Known to be out of reach: "Reaching the TV…" from the first frame, never "Sending…" for one of them.
        var s = s
        if s.phase == nil, Self.tvOut(self) { s.phase = "reaching" }
        watchReach(target.lineage, title: s.title)
        whenLanded { [self] in withAnimation(.easeOut(duration: 0.2)) { starting = s } }
    }
    func startPhase(_ p: String) { whenLanded { [self] in startPhaseNow(p) } }
    // A throw the TV isn't there to take (OutRule): said within a moment when the TV is known to be out, and never "Sending…" for
    // the Mac's own long wait on it. The send itself is left to its line: should the TV take it after all, the words go
    // (startPlayedNow), and a retry of a throw said to have failed never goes (startStream).
    @ObservationIgnored private var outWatch: Task<Void, Never>?
    @ObservationIgnored private var outFrom: (title: String, at: Date)?
    // The Mac has said it has this throw ("got"): what is silent is the TV behind it.
    @ObservationIgnored var startGot = false
    private func watchReach(_ lineage: UUID, title: String) {
        outWatch?.cancel(); startGot = false
        // The stream looked for first and then sent is one throw, counted from his release.
        let from: Date
        if let o = outFrom, o.title == title, starting != nil, starting?.failed == false, Date().timeIntervalSince(o.at) < 6 { from = o.at } else { from = Date() }
        outFrom = (title, from)
        var known = Self.tvOut(self)
        outWatch = Task { [weak self] in
            var asked = Date.distantPast
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard let self, !Task.isCancelled, self.startOpen, self.startingTarget?.lineage == lineage else { return }
                // Still in the air: nothing is said over it.
                guard self.airborne == nil, let st = self.starting else { continue }
                guard !st.failed, !st.played else { return }
                let stepped = ![nil, "reaching", "start"].contains(st.phase)
                // Found to be out since, by the app's own readings: as good as known.
                known = known || Self.tvOut(self)
                switch OutRule.start(elapsed: Date().timeIntervalSince(from), known: known, heard: stepped || self.tvReadAt > from) {
                case .wait: if stepped || self.tvReadAt > from { return }
                case .reaching: if st.phase == nil || st.phase == "start" { self.startPhase("reaching") }
                case .out:
                    HandLog.note(String(format: "no word from the TV %.2f s after the throw%@", Date().timeIntervalSince(from), known ? " (known to be out of reach)" : ""))
                    if known ? !self.reachable : !self.startGot && self.heardAt < from { self.startUnreached() } else { self.startTVDown("tv-offline") }
                    return
                }
                if Date().timeIntervalSince(asked) > 1 { asked = Date(); Task { await self.load() } }
            }
        }
    }
    // A step only the TV can have taken, on the line of the very throw that was said not to have reached it: it has it. The words
    // and their key go here, not at the picture some seconds later: a press on the key in between was a press over nothing.
    // All in one change: with the note gone and the failure still standing, for one drawing, the lip had "Didn’t start" to say, and
    // then held it its 1.5 s over a start on its way.
    private func wordsGo(_ by: String, step: String? = nil) {
        guard var st = starting, st.failed, st.againWhy != nil else { return }
        failure = nil; unheardEnd = nil; endedLost = false
        st.note = nil; st.againWhy = nil; st.unheard = false; st.failed = false
        if let step, st.phase != step { st.phase = step; st.phaseAt = Date() }
        withAnimation(.easeOut(duration: 0.25)) { starting = st }
        HandLog.note("the TV has it after all (\(by)): the failure's words go, the start goes on")
    }
    private func startPhaseNow(_ p: String) {
        guard starting != nil else { return }
        if OutRule.tookIt(p) { wordsGo(p, step: p) }
        if ["retry", "again", "covered"].contains(p) { starting?.tryKind = p; if p == "retry" { starting?.tries += 1 } }
        if starting?.phase != p { starting?.phaseAt = Date() }
        starting?.phase = p
    }
    // Playing: the light finishes its lap, then the picture is the TV's own again. The yes is felt here, on the Mac's own
    // word when that word is about this throw (LandRule), else when a reading of the TV names it.
    func startPlayed(_ word: LandRule.Word) { let heardAt = Date(); whenLanded { [self] in startPlayedNow(word, heardAt: heardAt) } }
    // What the word means for the start now on: nothing at all when it is about another one.
    private func judged(_ word: LandRule.Word) -> LandRule.Verdict {
        starting.map { LandRule.judge(word, token: $0.token, since: $0.since.timeIntervalSince1970 * 1000, now: Date().timeIntervalSince1970 * 1000) } ?? .ignore
    }
    private func startPlayedNow(_ word: LandRule.Word, heardAt: Date) {
        // A start the phone gave up on (its line of news cut, the app put away mid-start) can still play on the TV: the
        // TV's word wins, and the dimmed poster with "Choose another" goes (2026-11-08: a film playing under a failed start).
        guard let st = starting, !st.landed else { return }
        let verdict = judged(word)
        // Heard long after the throw (the phone back out of a pocket): no landing, no "Sending…" either. What the TV has on
        // now is read and said (gate B on r33, N5).
        if verdict == .old {
            HandLog.note("the start is old news: over, no landing felt")
            endQuietly()
            Task { await load() }
            return
        }
        // It may be this start's, and may as well be another film's: the Mac's status names a start by its token, and a token
        // is a place in a list, s0 in both. The TV is read now, and a reading that names this one lands it (followed from
        // publish, as any reading is). Until then nothing is taken as played and nothing of the start changes: marked played
        // here, a throw whose first send was lost was given up in silence as the film thrown before it came on (gate B on
        // r35, F1).
        guard verdict == .land else {
            if verdict == .readFirst, readFirstFor != startingTarget?.lineage {
                readFirstFor = startingTarget?.lineage
                HandLog.note("the Mac's status says a start ended well: the TV is asked whether it is this one")
                Task { for i in 0..<3 { if i > 0 { try? await Task.sleep(nanoseconds: 350_000_000) }; await load() } }
            }
            return
        }
        // And the words it failed with go too ("Can't reach the TV right now" beside the film playing; warden, 12-23).
        // This start has had its film on the TV, by the Mac's word on its own line or by a reading that names it: whatever its
        // line does from here, nothing more is sent for it (hasPlayed).
        playedLineage = startingTarget?.lineage
        thrownArt = st.art.isEmpty ? nil : (st.title, st.line, st.art)
        if st.failed { starting?.failed = false; starting?.note = nil; starting?.againWhy = nil; HandLog.note("the TV plays it after all: the failure's words go") }
        unheardEnd = nil
        // ⏯ said pause all through the start; it goes on saying so until a reading taken after this agrees, so the first
        // status after the start (which can still say not playing) can't flip it to ▶ for a moment (r21).
        holdPlay(true)
        // The light finishes its lap and the picture becomes the TV's own (the Remote reads `played`).
        withAnimation(.easeOut(duration: 0.3)) { starting?.played = true }
        // The landing is felt when the TV shows it, with the chip's and the lip's change to it (feelLanding), not at the
        // player's first word: that came up to seconds before anything he could see said so.
        landingDue = st.since
        let word = switch word { case .line: "the Mac's word on its line"; case .again: "the Mac's word, asked again"; case .lastStart: "the Mac's status"; case .reading: "the TV's reading" }
        HandLog.note(String(format: "tv played, %.2f s after the send (%@: lands on it)", heardAt.timeIntervalSince(st.since), word))
        // Already named by the reading in hand (the session's own match can be what said it plays): it lands now, chip, lip
        // and haptic together, not a lap later.
        if let s = status, names(s, st) { landStart("the reading in hand names it"); return }
        // The Mac has said that this throw plays: it lands on that word (r33: 0.72 s after it, waiting for the reading to
        // say it too). The chip, the lip and the two taps are one update; the start stays, unseen, until a reading names
        // the film, so nothing on screen goes back to what the TV had on before.
        withAnimation(.easeOut(duration: 0.3)) { starting?.landed = true }
        landedToken = st.token
        landedAt = Date()
        feelLanding(String(format: "%@, %.0f ms after it was heard", word, Date().timeIntervalSince(heardAt) * 1000))
        let wait = UUID()
        landWait = wait
        Task {
            // The TV read at once, and again until its reading names what plays (6 s at most), so the lip goes straight to
            // the title and its time, never through the app in front (pre-gate on r1: "Stremio" flashed between them). The
            // reading that names this start ends it where it is put in place (landIfNamed, in publish); this is the way out
            // for a TV that names it otherwise (another title for it, or none): on any film's name after 1.5 s, and on
            // nothing after 6 s. Nothing is felt there: it has landed already.
            let asked = Date()
            while Date().timeIntervalSince(asked) < 6 {
                await load()
                guard landWait == wait, let st = starting, st.played else { return }
                if let s = status, names(s, st) { break }
                if Date().timeIntervalSince(asked) > 1.5, !staleStatus, let now = status {
                    // Not on another episode of the very show he threw: that is the one before it, still in the TV's reading
                    // (the lip went from "Playing" to the old episode for 0.9 s, r35's pagerow-throw).
                    if videoIsCurrent, let p = now.session, !p.showName.isEmpty, !isEpisodeBefore(p, st) { break }
                    // Left already (Home on his remote): what the TV shows is what is said.
                    if now.session?.pkg != "com.stremio.one", now.app != "com.stremio.one" { break }
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            guard landWait == wait, let st = starting, st.played else { return }
            if let s = status, names(s, st) { landStart("the reading names it"); return }
            // It plays by the Mac's word, under a name of the TV's own: that session is this film, for the card's chip and a
            // tap on it, while it stays what is on.
            if st.landed, !staleStatus, let p = status?.session, p.pkg == "com.stremio.one", p.playing, let ref = startingTarget?.item.stremioRef,
               // Never against a season and episode the TV itself gives: that reading decides.
               ref.type != "series" || p.seasonEpisode == nil,
               p.sampledAt.map({ $0 / 1000 > st.since.timeIntervalSince1970 }) == true { heardAs = (ref.imdb, ref.type == "series" ? ref.video : nil, Self.mark(p)) }
            HandLog.note("landed, and the TV names it otherwise: the start is over")
            landStart("the start is over")
        }
    }
    private func isEpisodeBefore(_ p: TVStatus.Session, _ st: Starting) -> Bool {
        guard let line = st.line, let said = p.seasonEpisode, TVStatus.Session.sameName(p.showName, st.title) else { return false }
        return !EpisodeRule.line(line, is: said)
    }
    @ObservationIgnored private var playedLineage: UUID?
    // The start the TV has been read for on the Mac's status, once each.
    @ObservationIgnored private var readFirstFor: UUID?
    func hasPlayed(_ lineage: UUID) -> Bool { playedLineage == lineage }
    // Whether the app has been put away and come back since.
    func wasAway(since d: Date) -> Bool { foregroundAt > d }
    // What the TV calls something this phone started, when that isn't its own name for it (startPlayedNow).
    @ObservationIgnored private var heardAs: (imdb: String, video: String?, mark: String)?
    // The Mac's word is that this very throw plays, and the TV's reading hasn't got to it yet: what the title page's card
    // and the lip go by for that moment.
    func hasLanded(token: String?, title: String, line: String?) -> Bool {
        guard let st = starting, st.landed, !st.failed else { return false }
        return st.token == token && st.title == title && st.line == line
    }
    // A plain send (a YouTube video, a link) the Mac has passed on. Nothing has said it plays yet: the lip says "Sent to
    // the TV" and the TV is read each second until a reading taken since shows it playing (10 s at most). That reading is
    // the landing, felt once with the lip's change. With no such reading it ends as sent: no landing is felt for something
    // the TV never said (Richard, 12-22: say done only when it is; gate 12-23: "never a timer dressed as a landing").
    func startSent() { whenLanded { [self] in startSentNow() } }
    private func startSentNow() {
        if starting?.lands != nil { wordsGo("passed on") }
        guard let st = starting, !st.played, !st.failed, st.lands != nil else { return }
        startPhaseNow("passed")
        let wait = UUID()
        landWait = wait
        Task {
            for _ in 0..<10 {
                await load()
                guard landWait == wait, let st = starting, !st.played, !st.failed else { return }
                if let s = status, names(s, st) {
                    holdPlay(true)
                    starting?.played = true
                    landingDue = st.since
                    landStart("the TV's reading shows it playing")
                    return
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            guard landWait == wait, starting != nil else { return }
            HandLog.note("sent, and no reading showed it playing in 10 s: ended as sent, no landing felt")
            landWait = nil; landingDue = nil; startOpen = false; startEndedAt = Date()
            withAnimation(.easeOut(duration: 0.3)) { starting = nil }
            if !mirrorLive { setMirror(true) }
        }
    }
    // A song or album the Mac has passed to Mint: the landing is felt when Mint's own reading shows it
    // playing by its name (the song's, or the album's for an album), 6 s at most; else nothing is felt, since nothing
    // said so. Never on "something else is playing now" (gate B on r32, M3).
    // `was`: what Mint had on as it left ("title|artist"). An album thrown while a song of it plays is named at once by the
    // song already on: that counts only once Mint has gone to another, or begun this one again (gate B on r33, N10).
    func songSent(_ title: String, was: String, what: String) {
        let since = Date()
        Task {
            for _ in 0..<6 {
                await load()
                if !staleStatus, let m = status?.music, m.playing, TVStatus.Session.sameName(m.title, title) || TVStatus.Session.sameName(m.album, title),
                   m.title + "|" + m.artist != was || m.position < Date().timeIntervalSince(since) * 1000 + 1500 {
                    HandFeel.landing(String(format: "%@: the TV plays it, %.2f s after the send", what, Date().timeIntervalSince(since)))
                    return
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            HandLog.note("\(what) sent, and the TV never showed it playing in 6 s: no landing felt")
        }
    }
    // The start the TV has said plays, waiting for a reading that names it.
    @ObservationIgnored private var landWait: UUID?
    // Whether a reading names this start: the same title (or show and episode) as the start's, read after it began. The
    // title page's chip turns on the same reading (isOnTV), so the two and the haptic are one beat.
    static func onWords(_ s: TVStatus.Session) -> String { mark(s) + "|" + (s.seasonEpisode.map { "\($0.season).\($0.episode)" } ?? "") }
    static func mark(_ s: TVStatus.Session) -> String { s.pkg + "|" + s.description.joined(separator: "|") }
    private func names(_ s: TVStatus, _ st: Starting) -> Bool {
        if let pkg = st.lands {
            guard s == status, !staleStatus, let sess = s.session, sess.playing, pkg.isEmpty ? sess.pkg != "com.codex.musicwebtv" : sess.pkg == pkg,
                  sess.sampledAt.map({ $0 / 1000 > st.since.timeIntervalSince1970 }) ?? true else { return false }
            // By name only (gate B on r32, M3: "anything new playing" landed a throw on whatever came on next). A send
            // whose name the TV never says (a bare link) ends as "Sent to the TV", with no landing felt.
            guard !st.title.isEmpty else { return false }
            return TVStatus.Session.sameName(sess.showName, st.title) || sess.description.contains { TVStatus.Session.sameName($0, st.title) }
        }
        // Playing, until it has landed on the Mac's word: the same film left paused is named by every reading too, and a
        // throw of it was felt landed a second after it left, while the TV was still starting (gate B on r33, N5).
        guard s == status, videoIsCurrent, let sess = s.session, sess.pkg == "com.stremio.one", st.landed || (sess.playing && !st.switching),
              sess.sampledAt.map({ $0 / 1000 > st.since.timeIntervalSince1970 }) ?? true else { return false }
        let sameTitle = TVStatus.Session.sameName(sess.showName, st.title) || sess.description.first.map { TVStatus.Session.sameName($0, st.title) } == true
        guard sameTitle else { return false }
        guard let line = st.line, line.hasPrefix("S") else { return true }
        guard let se = sess.seasonEpisode else { return false }
        return EpisodeRule.line(line, is: se)
    }
    // It plays by the Mac's word and the reading in hand is still of what was on before: nothing of that reading is shown
    // meanwhile. The Remote went back to the last episode's picture, with its clock, under the new one's name, until the next
    // reading came: half a second, and near three with a slow one.
    var beforeNamed: Bool {
        guard let st = starting, st.played, !st.failed, let s = status else { return false }
        return !names(s, st)
    }
    // Called at the end of each reading put in place, after everything else it set: the reading that names a played start
    // ends it there, so the chip's turn (isOnTV on this reading), the lip's change to the title and the landing haptic are
    // the same update (gate A on r29, item 3: the haptic came 0.76 s before the chip and lip said so).
    private func landIfNamed() {
        guard landWait != nil, let st = starting, st.played, !st.failed, let s = status, !staleStatus, names(s, st) else { return }
        landStart("the reading names it")
    }
    // The token of the last start that ended by landing (not called off): a start can play and land in one update, and
    // the title page then sees it go from running to nothing, which must not read as called off.
    @ObservationIgnored var landedToken: String?
    @ObservationIgnored private var landedAt = Date.distantPast
    // What the last throw that came on was sent under, for the lip (TVNow.cover).
    @ObservationIgnored private(set) var thrownArt: (title: String, line: String?, art: String)?
    // Never inside the landing's own animation: "Playing" is there to be read first, and what changed under that animation was
    // lost on the lip in 14 of r35's films (LipLine).
    private func landStart(_ why: String) {
        let left = starting?.landed == true ? 0.4 - Date().timeIntervalSince(landedAt) : 0
        if left > 0, let mine = landWait {
            Task { try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)); if landWait == mine { landStart(why) } }
            return
        }
        HandLog.note("start let go: \(why)")
        landWait = nil
        landedToken = starting?.token
        feelLanding(why)
        startEndedAt = Date()
        if starting?.played == true { startOpen = false }
        withAnimation(.easeOut(duration: 0.3)) { starting = nil }
        // The live mirror only now the film plays: before, it showed the launcher behind the starting poster (r24).
        if !mirrorLive { setMirror(true) }
        Task { await load() }
    }
    // The start the TV has said plays and that hasn't yet been felt landing: felt once, by whichever comes first, the title
    // page's chip turning to "Playing on the TV" or the TV's reading naming it (startPlayedNow). Never for a start that
    // failed (cleared there), and never for something that was already on (no start, nothing due).
    @ObservationIgnored private var landingDue: Date?
    func feelLanding(_ why: String) {
        guard let due = landingDue else { return }
        landingDue = nil
        if starting?.failed == true { return }
        HandFeel.landing(String(format: "%@, %.2f s after the send", why, Date().timeIntervalSince(due)))
    }
    // Nothing would start, the fallbacks included: the poster stays, dimmed, with one way on.
    func startFailed(tokens: [String]) { whenLanded { [self] in startFailedNow(tokens: tokens) } }
    private func startFailedNow(tokens: [String]) {
        guard let st = starting, !st.failed, !st.played else { return }
        startingAvoid.formUnion(tokens)
        landingDue = nil; landWait = nil; unheardEnd = nil
        HandFeel.failed("nothing would start")
        withAnimation(.easeOut(duration: 0.25)) { starting?.failed = true }
        failureStands()
    }
    // A throw that never reached the TV (no stream, no episode): said on the lip, where the card went, not in a toast.
    func failStart(_ reason: String) {
        whenLanded { [self] in
            guard starting != nil else { return }
            landingDue = nil; landWait = nil
            HandFeel.failed(reason)
            withAnimation(.easeOut(duration: 0.25)) { starting?.note = reason; starting?.failed = true }
            failureStands()
        }
    }
    // The send never reached the Mac (startStream: no word from it, twice): said as that, on the lip where the card
    // went, with the error's haptic. Nothing is set apart: the stream is as good as it was.
    func startUnreached() { startStopped(Self.unreachedWord, unheard: true); whenLanded { [self] in outByThrow() } }
    // The throw met silence, and nothing has been heard from the TV since he let go: the keys go with the words.
    private func outByThrow() { if let st = starting, st.failed, onlineHeardAt < st.since { goOut() } }
    // Short enough to stand whole beside its key on the folded lip (gate B on r34, H6: "Can’t reach the TV right n…").
    static let unreachedWord = "Can’t reach the TV", refusedWord = "The TV didn’t get that"
    // The Mac was reached and the TV was not, or the line was lost after the start began: the Mac's own reason in his
    // terms. No stream is at fault; the same throw is the way on.
    func startTVDown(_ reason: String?) { startStopped(Self.downWord(reason), unheard: reason == nil); if Self.downWord(reason) == Self.unreachedWord { whenLanded { [self] in outByThrow() } } }
    static func downWord(_ reason: String?) -> String {
        switch reason {
        case "tv-slow": return "The TV was too slow"
        case "tv-refused": return "The TV didn’t take that"
        case nil: return "Lost touch with the TV"
        // One state, one wording, whoever found it out: the lip, a throw, a press, the page.
        default: return unreachedWord
        }
    }
    // And a start the TV gave up because another app came up over it twice (a store's update sheet, a prompt): the Mac
    // says so (`covered`, bridge patch 1223) where it used to end silently, as if he had called it off.
    func startCovered() { startStopped(Self.coveredWord) }
    static let coveredWord = "Something else is on"
    // The Mac never had the throw, or says it is long over (`over`, bridge patch F13), and the TV isn't playing it: said, with
    // the way on. Never a "Sending…" that goes out without a word.
    func startLost() { endedLost = true; startStopped(Self.lostWord) }
    // The Mac had it and knows nothing of it now (restarted part way through), and the TV isn't playing it: whether it will
    // is not known, so nothing more is sent without his press, and the press is a new throw.
    func startForgotten() { endedLost = true; startStopped(Self.downWord(nil)) }
    // The last start ended that way: "Try again" is then a new throw, with nothing left to ask about the old one.
    @ObservationIgnored private(set) var endedLost = false
    static let lostWord = "That didn’t reach the TV"
    private func startStopped(_ why: String, unheard: Bool = false) {
        whenLanded { [self] in
            guard let st = starting, !st.failed, !st.played else { return }
            landingDue = nil; landWait = nil
            HandFeel.failed(why)
            HandLog.note("start ended: \(why)")
            withAnimation(.easeOut(duration: 0.25)) { starting?.note = why; starting?.againWhy = why; starting?.unheard = unheard; starting?.failed = true }
            failureStands()
            if unheard, let ref = startingTarget?.item.stremioRef, let again = resend { unheardEnd = (ref.imdb, ref.type == "series" ? ref.video : nil, st.token, Date(), startingTarget?.item, { again(.join) }) }
            else { unheardEnd = nil }
            // The build's films only (under a pose): "Try again" pressed that long after its words came, by what the
            // key calls, if the key is still there to press.
            let after = UserDefaults.standard.double(forKey: "tryAgainAfter")
            if after > 0, UserDefaults.standard.string(forKey: "pose") != nil {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: UInt64(after * 1_000_000_000))
                    if self.starting?.failed == true, self.starting?.againWhy != nil { HandLog.note("try again: pressed by the build"); self.tryAgain() }
                    else { HandLog.note("try again: nothing to press (the words had gone)") }
                }
            }
        }
    }
    // The words of a failure and their key, wherever they are shown (the lip, the Remote's picture, the title page), stand 20 s
    // from the failure and go together. Timed here: in the lip, the Remote, which has none, kept them until the next throw
    // (gate B on r34, H6).
    @ObservationIgnored private var failure: (id: UUID, at: Date)?
    private func failureStands() {
        let id = UUID()
        failure = (id, Date())
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(FailureRule.standsFor * 1_000_000_000))
            guard let self, self.failure?.id == id, self.starting?.failed == true else { return }
            HandLog.note("the failure's words have stood their time")
            self.clearStart()
        }
    }
    // The TV answers again, and isn't playing it: "Can’t reach the TV" is no longer so. What became of the throw is said in
    // its place, with the same key, at the first reading that shows it (gate B on r34, H6).
    private func settleFailure(_ s: TVStatus) {
        guard let st = starting, st.failed, !st.played, let f = failure, s.online else { return }
        // Its line is still out: the Mac has the throw and the TV is there to take it, so it is on its way, and is said to be. "Can’t
        // reach the TV · Try again" stood on over a TV that was there, 12 s, with the start under way for the last five of them.
        if !st.unheard, sendOut != nil, sendOut == startingTarget?.lineage {
            guard tvReadAt > f.at else { return }
            let ref = startingTarget?.item.stremioRef, its = s.starting.flatMap { $0.imdb == ref?.imdb ? $0.phase : nil }
            wordsGo("the TV answers again", step: its ?? "start")
            return
        }
        // A start since the throw that ended badly may be this one; one that ended well and isn't on the TV as this film is
        // another's, or has been left.
        let ended = (s.lastStart?.at).map { $0 / 1000 >= st.since.timeIntervalSince1970 && !["ok", "playing"].contains(s.lastStart?.result ?? "") } ?? false
        let word: String
        switch FailureRule.words(reach: st.againWhy == Self.unreachedWord, readSince: tvReadAt > f.at, startingThere: s.starting != nil, endedThere: ended) {
        case .same: return
        case .neverArrived: word = Self.lostWord
        case .didNotStart: word = "Didn’t start"
        }
        // The Mac has said how things stand: "Try again" is a throw of its own from here, with nothing left to ask.
        if st.unheard { endedLost = true }
        HandLog.note("the TV answers again: \(word)")
        withAnimation(.easeOut(duration: 0.25)) { starting?.note = word; starting?.againWhy = word }
    }
    // The last throw that ended without the Mac's own answer (never reached, or touch lost part way), kept past the
    // start itself (a title's page clears the start as it takes the failure): what it was, when, and the same send asked
    // `again`. For two minutes, the same stream thrown again asks before it starts (sameUnheard), and a reading in which
    // the Mac says it is starting that very thing is followed (rejoinIfStarting). Gone once the Mac has answered.
    @ObservationIgnored private var unheardEnd: (imdb: String, video: String?, token: String?, at: Date, item: MediaItem?, again: () -> Void)?
    @ObservationIgnored private var rejoinedAt = Date.distantPast
    func sameUnheard(_ item: MediaItem, token: String) -> Bool {
        guard let u = unheardEnd, Date().timeIntervalSince(u.at) < 120, let ref = item.stremioRef else { return false }
        return u.imdb == ref.imdb && u.video == (ref.type == "series" ? ref.video : nil) && u.token == token
    }
    // The Mac says it is starting the very thing whose throw ended as "can't reach" or "lost touch": the send had got
    // there. The words go and the start is followed again (asked `again`, which joins it), so the lip never goes on
    // saying the TV can't be reached while the Mac is working on the throw (gate B on r32, H1; warden, 12-23). Called on
    // each reading; once in 20 s at most.
    private func rejoinIfStarting(_ s: TVStatus) {
        // It played after all, and the reading shows it: there is nothing left to ask about that throw, so the next one of the
        // same film is a throw like any other (gate B on r33, N6).
        if let u = unheardEnd, let i = u.item, isPlayingOnTV(i, .stremio), s == status { unheardEnd = nil }
        guard let u = unheardEnd, Date().timeIntervalSince(u.at) < 120, Date().timeIntervalSince(rejoinedAt) > 20,
              (starting == nil && !startOpen) || starting?.failed == true,
              let on = s.starting, on.imdb == u.imdb, u.video == nil || (on.video ?? "").isEmpty || on.video == u.video else { return }
        rejoinedAt = Date()
        HandLog.note("the Mac is starting it after all (\(on.phase ?? "start")): the words go, the start is followed again")
        u.again()
    }
    // The same send once more, as it was. The new start takes the failed one's place in one step: cleared first, the lip showed
    // what is on the TV for a moment between the two.
    func tryAgain() {
        // The words went under his finger: the throw is on its way, and there is nothing to send again.
        guard starting?.failed == true else { HandLog.note("try again: the words had gone, nothing sent"); return }
        shelfStart?.cancel(); shelfStart = nil; startOpen = false; landingDue = nil; landWait = nil
        resend?(.press)
        // Nothing to start after all.
        if starting?.failed == true { clearStart() }
    }
    // The throw whose line to the Mac is still out.
    @ObservationIgnored var sendOut: UUID?
    // The same for a video or a link, which has one answer and no steps (Thrower.sendPlain).
    @ObservationIgnored var plainOut: PlainOut?
    // Ended by him: the lip pulled down, Stop held. The Mac may still be starting it for a moment (the stop on its way, or
    // lost): it stays down, and no reading brings it back (gate B on r33, N9).
    func callOff() { unheardEnd = nil; plainOut = nil; calledOff = true; clearStart() }
    // The same with the TV told: what the Mac is bringing up is stopped. Named by its flick, so that a stop that gets there
    // late (its line failed and it went again) can't end the film he has thrown since (the bridge's stopIsFor; an older
    // bridge does not read the name and stops as before).
    func stopStart() {
        var b = ["pkg": "com.stremio.one"]
        if let startFlick { b["flick"] = startFlick }
        post("stop-playing", b); callOff()
    }
    // The start now open: its flick's id, as its throw's receipt carries it; and whether he called it off himself.
    @ObservationIgnored var startFlick: String?
    @ObservationIgnored private(set) var calledOff = false
    // Over, with nothing to feel and nothing to say: what the TV shows says the rest.
    func endQuietly() { unheardEnd = nil; clearStart() }
    // Whether the TV is playing this now, asked of it now (a second at most): for an answer that may be old news.
    // `within`: how long it may take to come up, by the clock: a look takes 20 to 400 ms on his Mac.
    func playsNow(_ item: MediaItem, within: TimeInterval = 1) async -> Bool {
        let asked = Date()
        while !Task.isCancelled {
            await load()
            if isPlayingOnTV(item, .stremio) { return true }
            if Date().timeIntervalSince(asked) >= within { return false }
            try? await Task.sleep(nanoseconds: 350_000_000)
        }
        return false
    }
    // Called off from the Remote (holding ⏯), or done with after a failure.
    func clearStart() {
        shelfStart?.cancel(); shelfStart = nil; startOpen = false; landingDue = nil; landWait = nil
        whenLanded { [self] in startEndedAt = Date(); withAnimation(.easeOut(duration: 0.3)) { starting = nil } }
    }
    // When a start last ended: the Remote keeps the bar's and episode line's places for a while after, until the TV's own
    // reading of what's on has caught up, so nothing drops out and back in at playing (r24: the pad jumped 10 pt).
    var startEndedAt = Date.distantPast
    // The failed one's stream list, with the ones that didn't start set apart.
    func chooseAnother() {
        guard var t = startingTarget else { clearStart(); return }
        clearStart()
        t.chosen = true
        t.streamsFirst = true
        t.avoid = startingAvoid
        t.ready = false; t.autoplay = false
        flick(t)
    }
    // Sound from the phone that isn't music. Mint's last song is still in the status then, but it isn't what's playing.
    var otherAirPlay: Bool { status?.airplay?.active == true && status?.airplay?.kind != "music" }
    var nowMusic: TVStatus.Music? { keptSongFirst ? keptSong : otherAirPlay ? nil : status?.music ?? (Self.tvOut(self) ? outSong : nil) }
    // The last song Mint played, kept between launches by itself.
    @ObservationIgnored private(set) var keptSong: TVStatus.Music? = UserDefaults.standard.data(forKey: "music.keptSong").flatMap { try? JSONDecoder().decode(TVStatus.Music.self, from: $0) }
    // Opened on Music, before the TV's first answer: the kept song is what the tab, the lip and the wall show, never the
    // film the kept status may name (gate A on r7: Music empty under "Sample Series · S1 E2" while a song played).
    var keptSongFirst: Bool { staleStatus && tab == 2 && keptSong != nil && starting == nil }
    // The cover of what's on, for the wall behind every page and the Playing tab's icon. Nothing while the phone plays
    // something of its own, rather than the cover of whatever played before.
    var nowArt: String? {
        if otherAirPlay { return nil }
        if keptSongFirst { return keptSong?.art }
        if videoIsCurrent, let s = status?.session { return picture(for: s) }
        return status?.music?.art
    }
    // Whether another app's player, rather than Mint, is what's on. A paused player only counts if it's the app in
    // front, or a song would lose out to something long since left.
    var videoIsCurrent: Bool {
        guard !keptSongFirst, let s = status?.session, s.pkg != "com.codex.musicwebtv" else { return false }
        return s.playing || nowMusic == nil || s.pkg == status?.app
    }
    // A film playing, which the TV's screenshot leaves black: it never captures protected video.
    var filmOnScreen: Bool { !staleStatus && videoIsCurrent && status?.session?.playing == true }
    // Opening an app's page, or going to another tab, leaves whatever field was being typed into.
    var browsing: MediaSource? { didSet { if browsing != nil { Keyboard.dismiss() } } }
    // Play or pause as pressed, shown at once and held over the status until the TV itself has answered: let go when it
    // agrees, or when a reading taken after the press says otherwise. Never on a timer alone, since the TV can take a few
    // seconds to say, and a glyph that flips back makes him press again (r17: two presses, and the phone said the
    // opposite of the TV). Eight seconds at most.
    private(set) var playHeld: (playing: Bool, at: Date)? { didSet { if playHeld == nil, let h = oldValue { stood = h.playing ? nil : (h.at, Date()) } } }
    // A press the clock stood still under, let go of, and when: with the TV found to be out in that moment, it stands where it
    // stood, and doesn't leap on by the seconds the press went unanswered.
    @ObservationIgnored private var stood: (at: Date, over: Date)?
    func holdPlay(_ playing: Bool) {
        let at = Date()
        playHeld = (playing, at)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if let self, let h = self.playHeld, h.at == at { self.playHeld = nil }
        }
        // Asked again often until the TV agrees, so the clock frozen at the press moves to where the TV really stopped
        // while it's still paused, not at the next press (r19: resume jumped the clock from 0:05 to 0:09).
        Task { [weak self] in
            for _ in 0..<12 {
                try? await Task.sleep(nanoseconds: 700_000_000)
                guard let self, let h = self.playHeld, h.at == at else { return }
                await self.load()
            }
        }
    }
    // The TV's ⏯: the glyph flips at once, then the key that does what the glyph now says (pause or play), never the
    // toggle, so a press made on an old picture can't do the opposite. The toggle only when it isn't known what's on.
    // The Remote's button and the build's pause flow both come here.
    func togglePlay(shown: Bool?) {
        // Known to be gone: the words stand already, and the press is answered as on a dimmed key.
        if Self.tvOut(self), !backSoon { pressedWhileOut() }
        between = false
        guard let p = shown else { askPlay(nil); key("play"); return }
        // With the TV in doubt the key goes and the glyph stays: "paused" over a film that plays on is a lie, and the next press
        // would then send the opposite. The light goes round the key instead: taken, and not yet answered. A reading turns the
        // glyph, or the words come (watchPress).
        if reachDoubted { askPlay(!p) } else { playAsked = nil; holdPlay(!p) }
        // Mint's song, ended or with Mint not in front: a bare resume goes to whichever app holds the TV's media key (often
        // not Mint), so Mint is brought up first and then told to carry on (audit of 5b7b503).
        if !p, !videoIsCurrent, !otherAirPlay, let m = nowMusic, songEnded(m) || status?.app != "com.codex.musicwebtv" {
            let pressed = playHeld?.at, pressedOn = Date()
            Task {
                watchPress("play")
                do { try await TVBridge.post("music-now", timeout: 15) }
                catch {
                    if pressEnded(since: pressedOn) { return }
                    // Mint couldn't be brought up: a bare resume would go to some other app, so nothing more is sent, and the
                    // glyph goes back at once.
                    if playHeld?.at == pressed { playHeld = nil }
                    playAsked = nil
                    say(Self.refusedWord); Haptic.fire(.warn)
                    return
                }
                key("resume")
            }
            return
        }
        key(p ? "pause" : "resume")
    }
    // Pressed with the TV in doubt: what it was asked to do (nil: not known), until a reading shows it done, or shows well after
    // the press that it was not; eight seconds at most, as a held press.
    private(set) var playAsked: (want: Bool?, at: Date)?
    private func askPlay(_ want: Bool?) {
        guard !Self.tvOut(self) || backSoon else { return }
        let at = Date()
        playAsked = (want, at)
        HandLog.note("the TV is in doubt: the play key shows the press is taken, not what it did")
        Task { [weak self] in
            for _ in 0..<12 {
                try? await Task.sleep(nanoseconds: 700_000_000)
                guard let self, self.playAsked?.at == at else { return }
                if Date().timeIntervalSince(at) > 8 { self.playAsked = nil; return }
                Task { await self.load() }
            }
        }
    }
    private(set) var outPresses = 0
    func pressedWhileOut() {
        outPresses += 1; Haptic.fire(.warn); HandLog.note("a dimmed key pressed: the TV is looked for")
        Task { await load() }
    }
    // MARK: a press the TV may not be there to take
    // The Mac takes a key whether or not the TV behind it is there, so its yes is no answer. The TV is read again after a press,
    // and with no word from it since, that is said, once, where the press's own answer would have been; what the press showed
    // ahead of the TV goes back with it (OutRule). Until now the keys went dead for the half minute before the TV is said to be out.
    @ObservationIgnored private var pressWatch: Task<Void, Never>?
    @ObservationIgnored private var pressFirst = Date()
    @ObservationIgnored private var pressLast = Date()
    // The last time a press was answered with words: whatever its line still comes to is not said again.
    @ObservationIgnored private var pressSaidAt = Date.distantPast
    // Whether that press has had its words already; if not, it has them now and the watch says nothing more.
    func pressEnded(since pressed: Date) -> Bool {
        if pressSaidAt >= pressed { return true }
        pressWatch?.cancel(); pressWatch = nil; pressSaidAt = Date()
        return false
    }
    func watchPress(_ name: String) {
        pressLast = Date()
        guard pressWatch == nil, !Self.tvOut(self) || backSoon else { return }
        pressFirst = pressLast
        pressWatch = Task { [weak self] in
            // When it was last asked for here (again only once that one is back), and when a reading last came back with the TV on it.
            var asked: Date?
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard let self, !Task.isCancelled else { return }
                let now = Date(), since = now.timeIntervalSince(self.pressFirst)
                if self.tvReadAt > self.pressFirst {
                    // Heard: this one is answered. Pressed again meanwhile, that one is watched from its own moment.
                    if self.tvReadAt > self.pressLast { self.pressWatch = nil; return }
                    self.pressFirst = self.pressLast; asked = nil
                    continue
                }
                // Looked at, clear of a run of presses (a status steps aside just after a key), and again as each look comes back
                // without the word: one on its way at the press was asked for before it, and one that failed is no last word.
                if self.loading == nil, now.timeIntervalSince(asked ?? .distantPast) > 0.5, now.timeIntervalSince(self.pressLast) > 0.3 || since > 0.7 {
                    asked = now
                    Task { await self.load() }
                }
                let against = self.missedAskedAt > self.pressFirst || self.offReadAt > self.pressFirst
                guard OutRule.pressLost(since: since, quiet: now.timeIntervalSince(max(self.pressFirst, self.onlineHeardAt)), against: against) else { continue }
                self.pressWatch = nil; self.pressSaidAt = now
                // Gone to the home screen since: nobody is here to be told.
                if self.foregroundAt > self.pressFirst || Self.tvOut(self) { return }
                HandLog.note(String(format: "no word from the TV %.2f s after %@ (%@)", since, name, against ? "a reading since says so" : "silence"))
                self.playHeld = nil; self.playAsked = nil; self.skipping = nil; self.openingApp = nil
                SeekQueue.shared.unanswered()
                self.say(Self.unreachedWord); Haptic.fire(.warn)
                return
            }
        }
    }
    // MARK: next and previous song, held from the press
    // The song's name dims and its bar goes to the start at the press, until the TV names another song (or says this one
    // began again, as previous does part-way in). Nothing on the phone answered for 1.5 to 4 s before, which asked for a
    // second press, and that skipped two (audit 12-22, item 1). Every press still sends its own key, so two on purpose skip
    // two: the hold then waits for as many changes as there were presses, or for a change and 1.5 s with no other press and
    // 1.2 s with no other change, so the song in the middle of two presses isn't lit for a moment (gates A and B on r31).
    struct Skip { let began: Date; var last: Date; var presses: Int; var seen: Int; var was: TVStatus.Music; let doubted: Bool; var changed = Date.distantPast }
    private(set) var skipping: Skip? { didSet { if skipping == nil, let k = oldValue { stood = (k.began, Date()) } } }
    private static func songKey(_ m: TVStatus.Music) -> String { m.title + "\u{1}" + m.artist }
    // Answers which hold the press belongs to, so a key that fails takes back only its own press.
    private func holdSkip() -> Date? {
        guard !staleStatus, starting == nil, !videoIsCurrent, let m = nowMusic, !m.title.isEmpty else { return nil }
        let now = Date()
        if var k = skipping { k.presses += 1; k.last = now; skipping = k; return k.began }
        skipping = Skip(began: now, last: now, presses: 1, seen: 0, was: m, doubted: reachDoubted)
        PicLog.note("skip held from \(m.title)")
        // Read again soon and often until the song changes: at about 0.5, 1 and 2 s, then once a second.
        Task { [weak self] in
            var wait = 0.5
            while true {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard let self, self.skipping?.began == now else { return }
                await self.load()
                wait = min(1, wait + 0.2)
            }
        }
        // Let go 6.5 s after the last press on the clock alone: a reading that hangs (8 s each) held the dim for up to a
        // minute (gate B on r31, later 7).
        Task { [weak self] in
            while let k = self?.skipping, k.began == now {
                let left = 6.5 - Date().timeIntervalSince(k.last)
                guard left > 0 else { break }
                try? await Task.sleep(nanoseconds: UInt64(min(left, 1) * 1_000_000_000) + 1_000_000)
            }
            await self?.firstWordSinceReturn(now)
            await self?.turnLanded()
            guard let self, let k = self.skipping, k.began == now else { return }
            self.skipping = nil
            PicLog.note("skip let go, no other song")
            if k.seen == 0, !self.silentReturn(now) { self.noteUnanswered(self.heardSince(k.last) ? "Still the same song" : nil) }
        }
        return now
    }
    // The key didn't get through: that press is taken back, and with none left the song stands as it was.
    private func undoSkip(_ began: Date) {
        guard var k = skipping, k.began == began else { return }
        k.presses -= 1
        skipping = k.presses <= k.seen ? nil : k
        PicLog.note("skip undone")
    }
    // A song tapped in the queue is the same press: the old one dims until the TV names another. Only Mint's queue, so never
    // a video's. The TV lays its queue out again first, so the clock on the hold starts once it has the tap.
    func holdJump() -> Date? { holdSkip() }
    func jumpTaken(_ began: Date) {
        guard skipping?.began == began else { return }
        skipping?.last = Date()
        Task { await load() }
    }
    func undoJump(_ began: Date) { undoSkip(began) }
    private func settleSkip(_ s: TVStatus) {
        guard var k = skipping else { return }
        guard let m = s.music, !videoIsCurrent else { skipping = nil; return }
        let changed: Bool
        if Self.songKey(m) != Self.songKey(k.was) { changed = true }
        else {
            // The same song from its start again: well behind where it would be had nothing been pressed.
            let due = k.was.position + (k.was.playing ? m.sampledAt - k.was.sampledAt : 0)
            changed = m.sampledAt > k.was.sampledAt && m.position < due - 2500
        }
        if changed { k.was = m; k.seen += 1; k.changed = Date() }
        guard k.seen > 0 else { return }
        if k.seen >= k.presses || (Date().timeIntervalSince(k.last) > 1.5 && Date().timeIntervalSince(k.changed) > 1.2) {
            skipping = nil
            PicLog.note("skip landed on \(m.title)")
        } else if changed { skipping = k }
    }

    // MARK: what a press may say about the TV
    // When the last reading that heard from the TV was asked for. A note that says what the TV did needs one asked for since
    // the press, and not long before the note: with the key through and the readings lost, "The TV is still on" was a guess
    // (gate B on r31, B2).
    @ObservationIgnored private var tvReadAt = Date.distantPast
    // When the last reading that failed was asked for, the last that said the TV isn't there, and when one last came back with the
    // TV on it, whenever it was asked for (watchPress).
    @ObservationIgnored private var missedAskedAt = Date.distantPast
    @ObservationIgnored private var offReadAt = Date.distantPast
    @ObservationIgnored private var onlineHeardAt = Date.distantPast
    // When the Mac last answered, whatever it said of the TV.
    @ObservationIgnored private var heardAt = Date.distantPast
    private func heardSince(_ d: Date) -> Bool { tvReadAt > d && Date().timeIntervalSince(tvReadAt) < 6 }
    // A press whose hold ran out while the phone was away (Wake pressed, the phone pocketed): the clock says it is over the
    // moment the app is back, before a single reading, and "Can’t reach the TV" was said on nothing (gate B on r33,
    // N4). The TV's first word since is waited for, 8 s at most; with none it is let go without one: how the TV is, or that
    // it can't be reached, is what the page itself says from then on.
    private func firstWordSinceReturn(_ pressed: Date) async {
        for _ in 0..<32 { guard silentReturn(pressed) else { return }; try? await Task.sleep(nanoseconds: 250_000_000) }
    }
    private func silentReturn(_ pressed: Date) -> Bool { foregroundAt > pressed && tvReadAt < foregroundAt }
    // A press's hold run out: what the TV is known to be doing, or that it can't be reached, in the Remote's own words for
    // that. Nothing more where the lip is saying so already.
    private func noteUnanswered(_ known: String?) {
        Haptic.fire(.warn)
        if let known { say(known) } else if !Self.tvOut(self) { say(Self.unreachedWord) }
    }
    // A reading held for its picture is on its way in: let it land before saying what the TV did.
    private func turnLanded() async {
        for _ in 0..<25 { guard turning else { return }; try? await Task.sleep(nanoseconds: 100_000_000) }
    }

    // MARK: Power by the Remote's name, held from the press
    // The state asked for stands from the press ("Turning off…", the light round the key) until the TV agrees, or the note
    // that it didn't. Before, the press had only its tap, and nothing on the phone changed until a later poll (audit 12-22,
    // item 2). One state for every key that asks it: Power, the lip's Wake key and the pad's "Switch to Google TV".
    struct PowerAsk: Equatable {
        // `here`: the television is on another input, and Power means "put the TV on this", not off (the CEC ruling; the
        // Mac does the same). As "off", the phone said "Turning off…" and then "The TV is still on" while the television came to Google TV
        // (gate B on r31, B1).
        enum Want { case off, on, here }
        let at: Date
        // Not known yet: pressed on an old reading, held until the TV's own word says which it means.
        var want: Want?
        var sent: Date?
        // Held a second with the TV's own word still not in: said, where the answer will be.
        var slow = false
        // Since when the TV hasn't said which input it shows (settlePower).
        var blind: Date?
        var words: String? {
            switch want {
            case .off: return "Turning off…"
            case .on: return "Waking the TV…"
            case .here: return "Switching…"
            case nil: return slow ? "Reaching the TV…" : nil
            }
        }
    }
    private(set) var powerAsk: PowerAsk?
    // The television black, whichever way: the box asleep, or the television off over HDMI-CEC ("Asleep" both).
    static func isOff(_ s: TVStatus) -> Bool { s.screen == "asleep" || s.away == .off }
    // The Remote's picture black by what the TV said last: asleep, off, or on another input.
    var pictureBlack: Bool { !staleStatus && status.map(Self.isBlack) == true }
    static func isBlack(_ s: TVStatus) -> Bool { s.screen == "asleep" || s.away != nil }
    static func powerWant(_ s: TVStatus) -> PowerAsk.Want {
        if isOff(s) { return .on }
        if case .elsewhere = s.away { return .here }
        // Still coming on: a press now is an impatient one, never "off" (the Mac leaves it alone too, 11-14).
        return s.comingOn ? .on : .off
    }
    // `want`: what the key itself says ("Wake the TV", "Switch to Google TV"); Power's own depends on the TV. `felt`: the key
    // pressed has given its tap already (the lip's).
    func pressPower(_ want: PowerAsk.Want? = nil, felt: Bool = false) {
        // Asked already: the light round the key is the answer to a second press.
        guard powerAsk == nil else { return }
        if !felt { tick() }
        // What an earlier press came to is over: "Can’t reach the TV right now" stood beside this one's "Reaching the TV…"
        // (gate A on r33: press-lost-folded 29.46-30.28 s).
        if toast != nil { toastTask?.cancel(); toast = nil }
        let at = Date()
        powerAsk = PowerAsk(at: at)
        if let want { sendPower(want, status) }
        // Only on a reading from the last few seconds of this visit. Pressed on last night's "Asleep" with the TV on, it sent wake and
        // then said so with the done tap (gate B on r31, B3): held instead, lit, until the first reading, under a second as a rule.
        else if !staleStatus, let s = status, s.online, tvReadAt >= foregroundAt, at.timeIntervalSince(tvReadAt) < 5 { sendPower(Self.powerWant(s), s) }
        else {
            PicLog.note("power waits for the TV's own word")
            // A second on and still waiting: "Reaching the TV…", the flick's own phrase for the same wait, on the picture, the
            // lip and Status, until the TV's word turns it into what was asked ("Turning off…") or the hold runs out with its
            // note. The light round the key alone, with no word for 4 to 5 s, read as a press that had done nothing (gate A
            // on r32, M5: press-lost-upright 27.94-32.55 s, power-kept-upright 14.94-19.78 s).
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, let ask = self.powerAsk, ask.at == at, ask.want == nil, !ask.slow else { return }
                self.powerAsk?.slow = true
                PicLog.note("power: Reaching the TV…")
            }
        }
        Task { [weak self] in
            while true {
                guard let self, self.powerAsk?.at == at else { return }
                await self.load()
                try? await Task.sleep(nanoseconds: self.powerAsk?.want == nil ? 200_000_000 : 800_000_000)
            }
        }
        // On the clock alone, so a reading that hangs can't hold it.
        Task { [weak self] in
            while let self, let ask = self.powerAsk, ask.at == at {
                let left = self.powerLimit(ask) - Date().timeIntervalSince(ask.sent ?? ask.at)
                guard left > 0 else { break }
                try? await Task.sleep(nanoseconds: UInt64(min(left, 1) * 1_000_000_000) + 1_000_000)
            }
            await self?.firstWordSinceReturn(at)
            await self?.turnLanded()
            guard let self, let ask = self.powerAsk, ask.at == at else { return }
            self.powerAsk = nil
            PicLog.note("power let go, the TV didn't")
            if self.silentReturn(at) { return }
            guard let want = ask.want, let sent = ask.sent, self.heardSince(sent), let s = self.status else { self.noteUnanswered(nil); return }
            switch want {
            case .off: self.noteUnanswered("The TV is still on")
            // Coming on, and slow about it: the lip goes on saying so by itself ("Waking the TV…").
            case .on: if !s.comingOn { self.noteUnanswered("The TV is still asleep") }
            case .here:
                // Said only on a reading that still names another input. With the input not known (a television that
                // doesn't report it, CEC unsure), nothing is claimed: it is let go without a word (gate B on r32, M2: at
                // 12 s with no such reading it said "The TV didn't switch" over a TV that had).
                if case .elsewhere(let name) = s.away { self.noteUnanswered("The TV is still on \(name ?? "another input")") }
                else { PicLog.note("power let go: the TV's input isn't known, nothing said") }
            }
        }
    }
    // How long an ask is held: 5 s for the TV's first word (a press isn't acted on much later than it was made); 10 s for the box; 12 s to
    // change input; 25 s for a television that has to come on, which takes a Sony 12 to 20 s, and 40 s once it says it is.
    private func powerLimit(_ ask: PowerAsk) -> TimeInterval {
        switch ask.want {
        case nil: return 5
        case .off: return 10
        case .on, .here:
            if status?.comingOn == true { return 40 }
            return ask.want == .here ? 12 : status?.cec?.enabled == true ? 25 : 10
        }
    }
    private func sendPower(_ want: PowerAsk.Want, _ s: TVStatus?) {
        powerAsk?.want = want; powerAsk?.sent = Date()
        PicLog.note("power asked \(want)")
        switch want {
        case .off: key("sleep", felt: true)
        // The box is up and only the television is off: brought on over HDMI-CEC. On its way already: nothing to send.
        case .on: if s?.comingOn == true { return } else if s?.away == .off { post("tv-on") } else { key("wake", felt: true) }
        // Never the sleep key: if the television had come over by itself meanwhile, that would turn it off.
        case .here: post("tv-on")
        }
    }
    // The TV's own word, for a press that waited for it.
    private func decidePower(_ s: TVStatus) {
        guard let ask = powerAsk, ask.want == nil else { return }
        sendPower(Self.powerWant(s), s)
    }
    private func settlePower(_ s: TVStatus) {
        guard let want = powerAsk?.want, s.online else { return }
        // Asked over from another input, and the TV no longer says which one it shows: the picture and the pad are back with
        // this reading, so the ask goes with it, and nothing is claimed. Held to its end it stood in the film's name as
        // "Switching…" for 8 s more, then went without a word (gate A on r33: power-away-unknown-folded 23.465-31.6 s). Two
        // seconds are given first: a television on its way over can name nothing for a reading, then the box.
        if want == .here {
            let blind = s.screen != "asleep" && s.away == nil && !s.comingOn && s.cec?.input != "box"
            if blind, powerAsk?.blind == nil {
                let since = Date()
                powerAsk?.blind = since
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    guard let self, self.powerAsk?.blind == since else { return }
                    self.powerAsk = nil
                    PicLog.note("power let go: the TV's input isn't known, nothing said")
                }
            } else if !blind, powerAsk?.blind != nil { powerAsk?.blind = nil }
        }
        let there: Bool
        switch want {
        case .off: there = Self.isOff(s)
        case .on: there = !Self.isOff(s) && !s.comingOn
        // The box named as what's on, not only no word of another input (the Mac stops passing an old word on).
        case .here: there = s.screen != "asleep" && s.away == nil && !s.comingOn && s.cec?.input == "box"
        }
        guard there else { return }
        powerAsk = nil
        PicLog.note("power landed \(want)")
        Haptic.fire(.done)
        #if canImport(UIKit)
        UIAccessibility.post(notification: .announcement, argument: want == .off ? "The TV is asleep" : want == .here ? "The TV is on Google TV" : "The TV is on")
        #endif
    }
    // An episode has run out and the next one comes on by itself a few seconds later: the keys stand as they are over that gap,
    // where they turned to ⏵ and back. Until something plays or he presses, and no longer than its last minute stands on the lip.
    private(set) var between = false
    @ObservationIgnored private var betweenTask: Task<Void, Never>?
    var videoPlaying: Bool? { status?.session.map { $0.playing || between } }
    // What has gone from the TV and where it was left, the last one first: its page offers that spot, and a throw of it from
    // anywhere begins there. Both went by the card's older word: "Resumes at 15:18" under an episode played to its end.
    // `over`: he had it start over, and left it within its first hundredth: from the start stands, the spot known before kept for
    // "Resume instead".
    struct Left { var session: TVStatus.Session, heard: Date, spot: Double, at: Date, listed: Double?, over = false, refused: Double? = nil }
    @ObservationIgnored private var lefts: [Left] = []
    // The film or episode last read on the TV, and when that was.
    @ObservationIgnored private var seenOn: (session: TVStatus.Session, heard: Date)?
    // The last start sent from here, if it was told to begin at the start, and the spot that was known then.
    @ObservationIgnored var sentOver: (item: MediaItem, spot: Double)?
    // Counted up when a spot changes with no new reading, so the page's words are always what would be sent.
    private var leftTurn = 0
    // (Gone within its first hundredth, a start that didn't hold: the spot known before it stands.)
    // Every reading, as it comes. The TV out of reach has nothing on that is known of: what was last read stands there too.
    private func noteLeft(_ s: TVStatus, heard: Date = Date()) {
        let on = s.online ? s.session.flatMap { $0.pkg == "com.stremio.one" ? $0 : nil } : nil
        defer { if s.online { seenOn = on.map { ($0, heard) } }; listedAnew() }
        guard let was = seenOn, on.map({ Self.onWords($0) == Self.onWords(was.session) }) != true else { return }
        let began = on.flatMap { o in o.playing ? o.sampledAt.map { Date(timeIntervalSince1970: ($0 - (o.position ?? 0)) / 1000) } : nil }
        guard let spot = ShelfSend.spot(was.session, till: SpotRule.till(heard: was.heard, was: was.session.seasonEpisode, now: on?.seasonEpisode, nowBegan: on?.isShow(was.session.showName) == true ? began : nil)) else { return }
        var new = Left(session: was.session, heard: was.heard, spot: spot, at: Date(), listed: nil)
        if spot <= 0.01 {
            guard let o = sentOver, Self.isOf(new, o.item) else { return }
            new.spot = o.spot; new.over = true
        } else if let o = sentOver, Self.isOf(new, o.item) { sentOver = nil }
        // Noted already as the TV went out of reach: only what the next one tells is new.
        if let i = lefts.firstIndex(where: { $0.heard == was.heard }) { if spot > lefts[i].spot { lefts[i].spot = spot; lefts[i].over = false }; return }
        lefts.removeAll { Self.onWords($0.session) == Self.onWords(was.session) }
        new.listed = Self.listed(new)
        lefts.insert(new, at: 0)
        if lefts.count > 24 { lefts.removeLast() }
        HandLog.note(String(format: "left the TV: %@ at %.3f, read %.1f s before", was.session.seasonEpisode.map { "S\($0.season) E\($0.episode)" } ?? "the film", spot, Date().timeIntervalSince(was.heard)))
    }
    private static func isOf(_ l: Left, _ i: MediaItem) -> Bool {
        guard let r = i.stremioRef, l.session.isShow(i.title) else { return false }
        guard r.type == "series" else { return l.session.seasonEpisode == nil }
        guard let n = r.video.flatMap(EpisodeRule.number), let on = l.session.seasonEpisode else { return false }
        return n == on
    }
    private static func listed(_ l: Left) -> Double? {
        BrowseStore.shared(.stremio).rows.first { $0.title == "Continue watching" }?.items.first { isOf(l, $0) }?.progress
    }
    // Continue watching has come anew, or its word of before may count by now.
    func listedAnew() {
        for i in lefts.indices {
            let l = lefts[i], since = Date().timeIntervalSince(l.at)
            guard let p = Self.listed(l), p > 0.01 || !l.over else { continue }
            guard SpotRule.takes(listed: p, was: l.listed, refused: l.refused, left: l.spot, since: since) else { if p != l.listed, SpotRule.credits(p, l.spot) { lefts[i].refused = p }; continue }
            lefts[i].spot = p; lefts[i].listed = p; lefts[i].refused = nil; lefts[i].over = false; leftTurn += 1
        }
    }
    private func left(_ item: MediaItem) -> Left? {
        _ = leftTurn
        return lefts.first { Self.isOf($0, item) }
    }
    func leftSpot(_ item: MediaItem) -> Double? { left(item)?.spot }
    // Whether it begins at its start, with nothing said of it since `asked` (his own choice on its page): nil, that choice stands.
    func leftOver(_ item: MediaItem, since asked: Date = .distantPast) -> Bool? { left(item).flatMap { $0.at > asked ? $0.over && !isOnTV(item, .stremio) : nil } }
    // The Continue watching cards the TV is ahead of, by show: what each says instead, and the list's own as it stood (AheadRule).
    // Changed only as an episode does, so nothing that draws a shelf is redrawn with the readings.
    struct Ahead: Equatable { var card: MediaItem, over: MediaItem }
    private(set) var ahead: [String: Ahead] = [:]
    // When each was last read on the TV, and the one that is on.
    @ObservationIgnored private var aheadAt: [String: Date] = [:]
    @ObservationIgnored private var aheadOn: String?
    @ObservationIgnored private var shelfChecks = 0
    @ObservationIgnored private var aheadWaits: Task<Void, Never>?
    private static func number(_ i: MediaItem) -> EpisodeRule.Number? { i.stremioRef.flatMap { $0.type == "series" ? $0.video.flatMap(EpisodeRule.number) : nil } }
    private static var continuing: [MediaItem] { BrowseStore.shared(.stremio).rows.first { $0.title == "Continue watching" }?.items ?? [] }
    // A card of Continue watching as it is shown.
    func shelf(_ i: MediaItem) -> MediaItem {
        guard !ahead.isEmpty, let r = i.stremioRef, let a = ahead[r.imdb], let n = Self.number(a.card), let l = Self.number(i), n > l else { return i }
        return a.card
    }
    func shelf(_ r: MediaRow) -> MediaRow { ahead.isEmpty || r.title != "Continue watching" ? r : MediaRow(title: r.title, items: r.items.map { shelf($0) }) }
    // With each reading as it is put on screen, and with each new list.
    func shelfMoves() {
        // What this costs as the app opens, for the build's measure of a start: its first readings and lists, each timed.
        let t0 = shelfChecks < 12 && HandLog.on ? CACurrentMediaTime() : 0
        defer { if t0 > 0 { shelfChecks += 1; HandLog.note(String(format: "shelf check %d: %.3f ms", shelfChecks, (CACurrentMediaTime() - t0) * 1000)) } }
        let now = aheads()
        guard now.cards != ahead else { aheadOn = now.on; return }
        // A card in his hand stays the one he took: its place turns once he has let go (and its throw goes by what is on: shelfNow).
        guard Hand.shared.lifted == nil, Hand.shared.swelling == nil else {
            if aheadWaits == nil { aheadWaits = Task { [weak self] in await Hand.shared.free(); self?.aheadWaits = nil; self?.shelfMoves() } }
            return
        }
        for (k, a) in now.cards where ahead[k]?.card.id != a.card.id { HandLog.note("the shelf says \(a.card.subtitle), the list \(a.over.subtitle)") }
        ahead = now.cards; aheadOn = now.on
    }
    // What a card of the list throws: what it says by now, also when it is still in his hand as it was.
    func shelfNow(_ i: MediaItem) -> MediaItem {
        guard let r = i.stremioRef, r.type == "series", ahead[r.imdb]?.card == i || Self.continuing.contains(i), let a = aheads().cards[r.imdb] else { return i }
        return a.card
    }
    private func aheads() -> (cards: [String: Ahead], on: String?) {
        guard !staleStatus, let s = status, s.online, !(ahead.isEmpty && s.session?.seasonEpisode == nil) else { return (ahead, aheadOn) }
        let sess = s.session.flatMap { $0.pkg == "com.stremio.one" ? $0 : nil }, list = Self.continuing
        guard !list.isEmpty else { return (ahead, aheadOn) }
        var out: [String: Ahead] = [:], on: String?
        for i in list {
            guard let r = i.stremioRef, r.imdb.hasPrefix("tt"), out[r.imdb] == nil, let l = Self.number(i) else { continue }
            if let sess, sess.isShow(i.title), let n = sess.seasonEpisode {
                // On it, or on one before it: the list's own card.
                guard n > l else { continue }
                on = r.imdb; aheadAt[r.imdb] = Date()
                if let a = ahead[r.imdb], Self.number(a.card).map({ $0 == n }) == true { out[r.imdb] = a; continue }
                var c = MediaItem(title: i.title, subtitle: "S\(n.season) E\(n.episode)", art: i.art, id: NextUp.link(r.imdb, "\(r.imdb):\(n.season):\(n.episode)"), kind: i.kind, slug: i.slug)
                c.progress = ShelfSend.progress(c).flatMap { SpotRule.resumes($0) ? $0 : nil }
                out[r.imdb] = Ahead(card: c, over: i)
            } else if var a = ahead[r.imdb], let n = Self.number(a.card) {
                if AheadRule.listWins(listed: l, progress: i.progress, changed: i != a.over, ahead: n, since: aheadAt[r.imdb].map { Date().timeIntervalSince($0) } ?? .infinity) { continue }
                // Gone from the TV: how far it got, once.
                if aheadOn == r.imdb { a.card.progress = ShelfSend.progress(a.card) }
                out[r.imdb] = a
            }
        }
        return (out, on)
    }
    private func noteBetween(_ s: TVStatus) {
        let was = status?.session, now = s.session
        let ran = !staleStatus && was?.playing == true && playHeld?.playing != false
        let ended = now.map { EndRule.between(episode: $0.seasonEpisode != nil, playing: $0.playing, at: $0.position ?? 0, length: $0.duration ?? 0) && (ran || between) && Self.onWords($0) == was.map(Self.onWords) } ?? false
        guard ended != between else { return }
        between = ended; betweenTask?.cancel()
        guard ended else { return }
        HandLog.note("an episode has run out: its keys stand until the next")
        betweenTask = Task { [weak self] in try? await Task.sleep(nanoseconds: UInt64(LeftRule.stands * 1_000_000_000)); if !Task.isCancelled { self?.between = false } }
    }
    // What a play key should say: the press, while it's held, else what the TV reports.
    func shownPlaying(_ reported: Bool?) -> Bool? { playHeld?.playing ?? reported }
    // A status that settles a held press: it agrees, or it was read on the TV after the press and still says otherwise.
    func settlePlayHold(_ s: TVStatus) {
        if let a = playAsked, s.online, tvReadAt > a.at {
            let now = s.session?.playing ?? s.music?.playing
            if a.want == nil || now == nil || now == a.want || tvReadAt.timeIntervalSince(a.at) > 3 { playAsked = nil }
        }
        guard let h = playHeld, let now = s.session?.playing ?? s.music?.playing else { return }
        if now == h.playing { playHeld = nil; return }
        let read = (s.session?.sampledAt ?? s.music?.sampledAt).map { Date(timeIntervalSince1970: $0 / 1000) }
        // Only a reading taken well after the press can say it didn't land: the box takes 2.2 s, and a reading from before
        // the flip let go of the press and left a stale "paused" (r18).
        if let read, read.timeIntervalSince(h.at) > 3 { playHeld = nil }
    }
    // One answer for a song's state wherever it's shown, the Remote's mini player and Playing alike (r21: one said ended,
    // the other playing). Said to be playing but already past its end: an old report, shown stopped there.
    func songEnded(_ m: TVStatus.Music) -> Bool {
        if Self.tvOut(self) { return false }
        return m.duration > 0 && m.playing && m.position + Date().timeIntervalSince1970 * 1000 - m.sampledAt >= m.duration
    }
    func songPlaying(_ m: TVStatus.Music) -> Bool? { staleStatus ? nil : (songEnded(m) ? false : m.playing) }
    // Opening on a kept reading of a song that was on (the terms the Remote names it on its kept cover, TVNow): its keys
    // and bar stand from the first frame, as a kept episode's do (gate A on r20, blocker 2). However old the reading: an
    // old one is the same face, dimmed whole (keptOld), never the song's cover over the home screen's row (gate A on r22, A).
    var keptSongOn: Bool {
        guard staleStatus, starting == nil, !videoIsCurrent, let m = nowMusic, !m.title.isEmpty else { return false }
        return m.playing || status?.app == "com.codex.musicwebtv"
    }
    // A song's ⏯: the kept reading's own word before the first fresh one (⏸ for a song that was playing, as Music's keys
    // say it), then what the TV says.
    func songShownPlaying(_ m: TVStatus.Music) -> Bool? { staleStatus ? m.playing : songPlaying(m) }
    // A song's bar: from the kept reading, held where it was, as a kept episode's bar is (nothing ticks on the kept
    // picture); the first fresh reading lands it with the keys in one update.
    func barMusic(_ m: TVStatus.Music) -> TVStatus.Music {
        // A song skipped: the bar at its start and still, until the TV names the next (skipping).
        // With the TV in doubt as it was pressed, it stops where it was: 0:00 for the four seconds until the words came, and then
        // back to where the song had been, was a song skipped and unskipped.
        if let k = skipping { return TVStatus.Music(title: m.title, artist: m.artist, album: m.album, art: m.art, playing: false, position: !k.doubted ? 0 : m.playing ? m.position + max(0, k.began.timeIntervalSince1970 * 1000 - m.sampledAt) : m.position, duration: m.duration, sampledAt: m.sampledAt) }
        // The TV out of reach: the clock stands where it was as it went.
        if let outAt, m.playing, !staleStatus {
            return TVStatus.Music(title: m.title, artist: m.artist, album: m.album, art: m.art, playing: false, position: m.position + max(0, outAt.timeIntervalSince1970 * 1000 - m.sampledAt), duration: m.duration, sampledAt: m.sampledAt)
        }
        // Play or pause pressed: the clock goes by the press until the TV has answered it, as a film's does. It ran on under a
        // paused key, and stepped back when the reading came.
        if let h = playHeld, h.playing != m.playing, !staleStatus {
            let at = h.at.timeIntervalSince1970 * 1000
            return TVStatus.Music(title: m.title, artist: m.artist, album: m.album, art: m.art, playing: h.playing, position: m.playing ? max(0, m.position + at - m.sampledAt) : m.position, duration: m.duration, sampledAt: at)
        }
        guard staleStatus, m.playing else { return m }
        return TVStatus.Music(title: m.title, artist: m.artist, album: m.album, art: m.art, playing: false, position: m.position, duration: m.duration, sampledAt: m.sampledAt)
    }
    // Mint's song is what's on: playing, or Mint is the app in front. A film or show on the TV, playing or paused in
    // front, is never shown beside a song left over from before.
    var musicIsCurrent: Bool {
        // A film the flick has sent is what's on from the throw, even while the TV's status still says the song: with
        // both, the Remote's picture had the song's player and the film's bar under it at once, open in portrait, and
        // shrank mid-move for the bar, so the flick's picture landed 14 % wider than it (the review of e35ddbc). Mint's
        // mini player shows only when Mint is what's playing (ruling 6, 2026-11-05).
        guard nowMusic != nil, !videoIsCurrent, starting == nil else { return false }
        return songOnFace
    }
    // Whether the face the Remote shows is Mint's song: one value, set only as a reading lands (publish), read by the
    // picture, its words and bar and the transport alike, so all of them turn in that one update. Each used to work it out
    // from the clock whenever it was next drawn: a song running past its end turned the transport to the TV's keys while the
    // picture still had the cover (gate A on r29, item 2).
    private(set) var songFace = false
    var songOnFace: Bool { staleStatus ? status?.app == "com.codex.musicwebtv" : songFace }
    // A reading's own answer: Mint in front, or its song playing and not past its end. Four seconds past it, not at once: with
    // Mint playing behind another app the next song's reading comes a second or two after this one's end, and the face must not
    // go to the TV's screen and back between two songs.
    private func songOn(_ s: TVStatus) -> Bool {
        guard let m = s.music else { return false }
        let over = m.duration > 0 && m.position + Date().timeIntervalSince1970 * 1000 - m.sampledAt >= m.duration + 4000
        return s.app == "com.codex.musicwebtv" || (m.playing && !over)
    }
    // The app a tile's press has asked the TV to open, until the TV says which is in front (or six seconds).
    private(set) var openingApp: (pkg: String, at: Date)?
    var frontApp: String? { openingApp?.pkg ?? status?.app }
    func opening(_ pkg: String) {
        let at = Date()
        openingApp = (pkg, at)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if let self, let o = self.openingApp, o.at == at { self.openingApp = nil }
        }
    }
    // The Now Playing card's next-episode link is working out which episode that is: the Remote's ⏭ shows its light.
    var resolvingNext = false
    var toast: String?
    var filmsNote: String? = "Loading your films…"
    // Browse used to be tab 4; the apps' banners lead there now.
    // Changing tab puts the keyboard away, except when the change is for a search field about to take it (the Remote's
    // field opening the Apps page): resigning the responder in the same turn raced the field's own focus.
    // Settings was tab 9; it sits behind a gear on Status now (Richard, 2026-11-11): asked for as tab 9 (a link, the build's
    // shots, the tab he last left it on), it's Status with Settings pushed.
    // Four tabs (2026-11-20, "never a more thing ever"): Watch 3, Remote 0, Music 2, Search 6. Apps (1, once 4) is a row on
    // the Remote; Status (5) and Settings (9) are pages behind the lip's gear, pushed on the tab he is on.
    var tab = { let t = UserDefaults.standard.integer(forKey: "tab"); return [0, 2, 3, 6].contains(t) ? t : t == 1 || t == 4 ? 0 : 3 }() {
        didSet {
            if tab == 9 || tab == 5 { let box = tab == 5; tab = [0, 2, 3, 6].contains(oldValue) ? oldValue : 3; settingsBox = box; settingsAsked += 1; return }
            if tab == 1 || tab == 4 { tab = 0; return }
            if tab != oldValue, !SendDraft.shared.wantsFocus { Keyboard.dismiss() }
            if tab != oldValue { ScrollHold.leave(); releaseHeldQuietly() }
        }
    }
    // Each ask for Settings (tab 9), for Status to push it.
    // A phone coming from a build with a Settings tab: Status is saved in its place, so Settings is pushed this once only.
    // Asked for at launch only by the build's shots or a link (the launch arguments): a phone whose saved tab was Status
    // or Settings from an older build opens on Watch, with nothing pushed by itself.
    private static var launchTab: Int? { UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["tab"].flatMap { ($0 as? Int) ?? Int("\($0)") } }
    var settingsAsked = launchTab == 9 || launchTab == 5 ? 1 : 0
    // Each ask is answered once, by the tab showing.
    @ObservationIgnored var settingsAnswered = 0
    // Whether the ask was for the box's own page (once the Status tab) rather than Settings' first page.
    @ObservationIgnored var settingsBox = launchTab == 5
    var address: String { didSet { SavedAddress.save(address) } }
    @ObservationIgnored private var loops: [Task<Void, Never>] = []
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var lastKeyAt = Date.distantPast
    @ObservationIgnored private var lastTouch = Date()
    @ObservationIgnored private var keyChain: Task<Void, Never>?
    @ObservationIgnored private var filmsLoaded = false
    @ObservationIgnored private var bannersWarm = false
    private static var cacheFile: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("tv.json") }

    init() {
        address = SavedAddress.value
        // Kept in the Keychain from the first launch, so a reinstall finds it even if it was never typed.
        if !address.isEmpty { SavedAddress.save(address) }
        // A throw is out from its release until it lands, fails or is called off: no prepare leaves meanwhile.
        Prepare.thrown = { [weak self] in
            guard let self else { return false }
            let unheard = self.unheardEnd.map { Date().timeIntervalSince($0.at) < 120 } ?? false
            return !PrepareRule.mayLeave(out: self.startOpen, failed: self.starting?.failed ?? false, unheard: unheard,
                                         clearSince: self.tvReadAt > (self.unheardEnd?.at ?? .distantPast) && self.status?.starting == nil)
        }
        // Open with what was last known; the live state replaces it moments later. A small file, read before the first
        // frame on purpose, so the app opens showing what it knew rather than empty.
        if let d = try? Data(contentsOf: Self.cacheFile) { status = TVStatus.read(d) }
        keptAt = (try? FileManager.default.attributesOfItem(atPath: Self.cacheFile.path)[.modificationDate]) as? Date
        // The show on and its episodes, kept with it, so the Remote's episodes panel has its rows from the first frame.
        NextUp.shared.seed(from: status)
        // The Remote's last picture and the kept song's cover, decoded now from their disk copies, so the first frame draws
        // them rather than an empty box that a glyph and then the art replace (gate A on r7, blockers A and B).
        // The kept reading's own picture (its poster, its episode's still, its song's cover), as the Remote draws it from that
        // reading (MirrorView.film); the last picture drawn, only when it is that one (gate A on r22, A).
        if let s = status { for u in turnArts(s) { ImageStore.shared.primeNow(u) } }
        // The kept wall the same reading's (AmbienceStore.adoptKept).
        if let s = status { AmbienceStore.shared.adoptKept(ambienceArt(of: s), nothingOn: s.online && s.session == nil && s.music == nil) }
        if let a = (keptSong ?? status?.music)?.art, let u = URL(string: a) { ImageStore.shared.primeNow(u) }
        // The Remote's own tiles' banners decoded now, before the first frame (ImageStore.primeBanners); the rest of the
        // apps' banners kept from last time decoded off the main thread, so no tile reads the disk while drawing.
        ImageStore.shared.primeBanners(AppTiles.filled(status?.apps, 8).filter(\.hasIcon).compactMap { url("/api/tv/icon?pkg=\($0.pkg)&v=2") })
        warmBanners()
        ScrollHold.onRelease = { [weak self] in self?.releaseHeld() }
    }
    // A polled status that came in while a page was moving under his finger, put on screen the moment it settles: a row
    // changing height under a page pulled past its end snaps it back instead of letting it spring (2026-11-08). Only
    // the poll waits; a load his own press asked for goes straight through, and so does the Remote's live state.
    @ObservationIgnored private var heldStatus: (data: Data, status: TVStatus)?
    private func releaseHeld() {
        guard let h = heldStatus else { return }
        heldStatus = nil
        Timing.measure("publish held status") { publish(h.status, data: h.data) }
    }
    // The tab changing: a reading held for the page he was scrolling lands now, in the tab change's own update and with
    // nothing animated, so the tab he arrives on is drawn on it from its first frame. Released by the scroll's settling
    // instead, it landed 0.4 s after he came back to the Remote, which showed the old song and then turned to the home
    // screen in front of him (gate B on r18, B2: tour folded 13.54-14.30 s, "status held" 0.7 s before "tab 3→0").
    private func releaseHeldQuietly() {
        guard let h = heldStatus else { return }
        heldStatus = nil
        SwipeLog.note("held status landed with the tab change")
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { Timing.measure("publish held status") { publish(h.status, data: h.data, quiet: true) } }
    }
    func warmBanners() {
        let urls = (status?.apps ?? []).filter(\.hasIcon).compactMap { url("/api/tv/icon?pkg=\($0.pkg)&v=2") }
        ImageStore.shared.warm(urls)
        ImageStore.shared.warmKept()
    }
    func url(_ path: String) -> URL? { URL(string: address.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path) }
    // The one model, for the stores that have none of their own to say a failure through (Mint's queue, TV settings).
    @ObservationIgnored private(set) static weak var current: TVModel?
    func start() {
        Self.current = self
        // Back from Notification Centre or the app switcher, never having left: the polls are still going, and starting them over
        // stopped the TV's live picture and began it again in front of him.
        guard loops.isEmpty else { Task { await load() }; return }
        foregroundAt = Date(); failingSince = nil
        // Back after hours: the reading in hand says nothing about now, and no key or running bar goes by it.
        if !staleStatus, ReachRule.readsAsKept(sinceHeard: Date().timeIntervalSince(heardAt)) { staleStatus = true; keptAt = heardAt }
        // Back in the foreground: the polls take over from the background grace.
        grace?.cancel(); grace = nil
        #if canImport(UIKit)
        Haptic.warm()
        #endif
        // Nobody looking, nothing polled. Status steps aside just after a key, so it never competes with one.
        loops = [
            Task { [weak self] in
                while !Task.isCancelled {
                    // Not while a flick is up: every refresh redraws the pages behind it, which shows as stutter in the flick.
                    // Its control screen keeps itself current.
                    if let self, self.flicking == nil || self.flickRetired, Date().timeIntervalSince(self.lastKeyAt) > 1.5 { await self.load(polled: true) }
                    // What's playing changes under you, so the Playing tab keeps closer watch.
                    // The Remote shows play/pause and what's on: every second there, as a check costs the bridge 20-400 ms
                    // (Richard, 2026-11-07: "playing and not playing dont update fast enough", "doesnt update based on
                    // whats on screen" at 5 s).
                    try? await Task.sleep(nanoseconds: self?.tab == 0 || self.map(Self.tvOut) == true ? UInt64(ScreenRule.look(out: self.map(Self.tvOut) ?? false, remote: self?.tab == 0) * 1_000_000_000) : self?.retrying == true ? 2_000_000_000 : self?.tab == 2 ? 2_500_000_000 : 5_000_000_000)
                }
            },
            // Still pictures, only while the screen is on show and the live stream isn't. Never switched off by itself
            // while he's looking at it.
            Task { [weak self] in
                while !Task.isCancelled {
                    if let self, self.mirrorLive, self.mirrorViewers > 0 {
                        // Out of reach there is no screen to show, and the picture is covered: neither is asked for.
                        if Self.tvOut(self), !self.turnScreen {
                            #if os(iOS)
                            self.live.stop()
                            #endif
                        } else
                        // The film's poster stands in for it, and a frame from before it started mustn't show after.
                        // Nor does the box record its screen during a film: it's black anyway, and the box is small.
                        if self.filmOnScreen, !self.turnScreen {
                            if self.mirrorStore.image != nil { self.mirrorStore.set(nil) }
                            #if os(iOS)
                            self.live.stop()
                            #endif
                        } else {
                            self.warmMirror()
                            // Not in the moment the page waits for the live screen: a still would come later than it, and slow it.
                            if !self.liveShowing, !self.backSoon { await self.loadMirror() }
                        }
                    }
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                }
            },
        ]
        // Opening on the Remote with a kept reading: the live stream starts now, before the Remote's picture has said it is on
        // screen, so a first reading that turns to the TV's own screen finds its first frame there or nearly (gate A on r25, A3).
        if mirrorLive && (mirrorViewers > 0 || (staleStatus && tab == 0)) { warmMirror() }
    }
    func stop() {
        loops.forEach { $0.cancel() }; loops = []
        #if os(iOS)
        live.stop()
        #endif
    }
    // Leaving the app. The pictures stop at once (nobody is looking), but the Now Playing card on the Lock Screen and in
    // the island is still looked at, and with the polls gone it froze on whatever the TV was doing at that moment
    // (Richard, 2026-11-09: "the notif like for now playing doesnt update automatically"). iOS allows about half a minute
    // of work after the app leaves the screen, and with the app signed by a free Apple ID there is no push to wake it
    // later: so that half minute is spent keeping the card true (a film he has just thrown reaching "playing", a stop or
    // pause made from the phone a moment before it was locked), and then a background refresh is asked for (TVBackground),
    // which iOS grants when it chooses. Between those the card's bar runs on its own clock (ProgressView(timerInterval:))
    // and the staleDate dims what may no longer be true.
    @ObservationIgnored private var grace: Task<Void, Never>?
    func background() {
        stop()
        // The Playing widget shows what the app last saw rather than waiting out its own refresh (up to half an hour).
        WidgetCenter.shared.reloadTimelines(ofKind: "TVNow")
        #if os(iOS)
        grace?.cancel()
        guard TVIsland.live != nil || status?.session?.playing == true || status?.music?.playing == true else { TVBackground.schedule(); return }
        let token = BackgroundGrace()
        token.begin { [weak self] in self?.grace?.cancel() }
        grace = Task { [weak self] in
            // Every five seconds for as long as iOS lets it (about 30 s): the first reading two seconds in, when a stop or
            // pause sent just before leaving has reached the TV's own report.
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            for _ in 0..<6 where !Task.isCancelled {
                if let s = await TVBridge.status(timeout: 5) {
                    await TVIsland.sync(s, art: self?.islandArt(s))
                    // Nothing on the Lock Screen any more: nothing left to keep true.
                    if TVIsland.live == nil { break }
                }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
            TVBackground.schedule()
            token.end()
        }
        #endif
    }
    var liveShowing: Bool {
        #if os(iOS)
        live.showing
        #else
        false
        #endif
    }
    // The live stream started early, as the Remote comes up, so its first picture is there by the time it's looked at.
    func warmMirror() {
        #if os(iOS)
        if ScreenRule.runs(on: mirrorLive, film: filmOnScreen, out: Self.tvOut(self), returning: turnScreen), !flickHandoff, !remoteWarming { live.start(url("/api/tv/screen-live")) }
        #endif
    }
    // The TV going out of reach, or back. Gone: the live screen stops there and then, and once the cover over the picture is
    // whole its last frame is put by as a still (keepScreen). Back: it runs again; the reading that has the TV back has waited for
    // its first picture (turnHolds), so what comes up from under the cover is the TV as it is.
    @ObservationIgnored private var screenOut = false
    @ObservationIgnored private var screenGoes: Task<Void, Never>?
    private func screenFollows() {
        let out = Self.tvOut(self)
        if !out { outAt = nil } else if outAt == nil {
            outAt = stood.flatMap { Date().timeIntervalSince($0.over) < 0.5 ? $0.at : nil } ?? Date()
        }
        #if os(iOS)
        guard out != screenOut else { return }
        screenOut = out
        screenGoes?.cancel(); screenGoes = nil
        PicLog.note(out ? "the TV is out: live screen stopped" : "the TV is back: live screen \(liveShowing ? "showing" : "on its way")")
        guard out else { if mirrorViewers > 0 { warmMirror() }; return }
        live.stop()
        screenGoes = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard let self, !Task.isCancelled, Self.tvOut(self), !self.turnScreen else { return }
            self.keepScreen()
        }
        #endif
    }
    #if os(iOS)
    // Under the cover: the TV's last picture as a still from its own time, for a return whose picture doesn't come in time. The Remote
    // marks it as old. With no frame to be had, the last still stays, or the one kept from launch to launch.
    private func keepScreen() {
        if let last = live.takeLast() { mirrorStore.put(UIImage(cgImage: last.picture), from: last.at) } else if mirrorStore.image == nil { mirrorStore.recall() }
    }
    // The TV back on its kept picture, the present one not here in time: how long that stood, for the films.
    private func keptStands() {
        let from = Date()
        PicLog.note(mirrorStore.image == nil ? "back with no picture, and none kept" : String(format: "back on the kept picture, %.0f s old", from.timeIntervalSince(mirrorStore.at)))
        Task { [weak self] in
            while let self, !Self.tvOut(self), !self.liveShowing, self.mirrorStore.at < from, from.timeIntervalSinceNow > -30 { try? await Task.sleep(nanoseconds: 16_000_000) }
            guard let self else { return }
            PicLog.note(String(format: "the kept picture stood %.0f ms, then %@", -from.timeIntervalSinceNow * 1000, self.liveShowing ? "the live screen" : self.mirrorStore.at >= from ? "a still" : "nothing came"))
        }
    }
    #endif
    // The Mac heard from again after being out of reach: said in the same step as the reading it brought, whether that
    // landed at once or waited for its picture.
    private func macBack() {
        if !reachable { reachedAt = Date(); reachable = true }
    }
    // The Remote's picture of the TV coming on and off the screen.
    func mirrorShown(_ on: Bool) {
        mirrorViewers = max(0, mirrorViewers + (on ? 1 : -1))
        if on {
            warmMirror()
            if mirrorLive && !liveShowing && !flickHandoff && !remoteWarming { Task { await loadMirror() } }
        } else if mirrorViewers == 0 {
            mirrorSlot = nil
            #if os(iOS)
            live.stop(after: 5)
            #endif
        }
    }
    // One reading at a time: the loop, a key, a tab change and a send each asked for their own, overlapping, and each
    // could redraw. Whoever asks while one is on its way waits for that one.
    @ObservationIgnored private var loading: Task<Void, Never>?
    // Since when the reading now on its way has been asked for.
    @ObservationIgnored private var loadingSince: Date?
    // The last answer's bytes, so an unchanged answer is neither decoded nor compared field by field.
    @ObservationIgnored private var lastStatusBytes: Data?
    @ObservationIgnored private var islandSync: Task<Void, Never>?
    @ObservationIgnored private var islandNext: (status: TVStatus, art: String?, hasNext: Bool)?
    func load(polled: Bool = false) async {
        if let l = loading { await l.value; return }
        let t = Task { await reload(polled: polled) }
        loading = t; loadingSince = Date()
        await t.value
        loading = nil; loadingSince = nil
    }
    private func reload(polled: Bool = false) async {
        guard let u = url("/api/tv/status") else { return }
        let askedAt = Date()
        var r = URLRequest(url: u); r.timeoutInterval = 8; r.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { if !Task.isCancelled { missedAskedAt = askedAt }; missed(); return }
        // Decoded off the main thread, as the browse rows are: the whole status every second on the main actor was a bite
        // out of every frame drawn while it landed (review of dfd490e, speed 2). The same bytes as last time aren't decoded
        // again at all, and nothing below publishes unless something changed.
        let s: TVStatus, unchanged = d == lastStatusBytes && status != nil
        if unchanged, let same = status { s = same } else {
            guard let fresh = await Task.detached(priority: .userInitiated, operation: { TVStatus.read(d) }).value else {
                // The Mac answered; only this reading didn't parse. Not a reason to say it can't be reached.
                return
            }
            var f = fresh
            f.keepApps(of: status)
            s = f
        }
        let wasFailing = failingSince != nil
        failingSince = nil; heardAt = Date()
        // Which kind of Mac this is, by its own word in every reading (TVBridge.saysGot).
        TVBridge.saysGot = s.got == true
        if s.online { tvReadAt = askedAt; onlineHeardAt = Date(); decidePower(s) } else { offReadAt = askedAt }
        noteLeft(s, heard: askedAt)
        #if os(iOS)
        if wasFailing { live.retryNow() }
        // The Now Playing card follows on its own, one reading after another, never ahead of the page: awaited here, a
        // new cover's fetch and shrinking (and every update iOS takes its time over) held this reading back from the
        // screen, so what's on changed on the Lock Screen's card before it did on the Remote he was looking at.
        // Only the newest reading waits its turn: one still on its way when the next lands is passed over.
        islandNext = (s, islandArt(s), NextUp.shared.next != nil)
        if islandSync == nil {
            islandSync = Task { [weak self] in
                while let self, let next = self.islandNext {
                    self.islandNext = nil
                    await TVIsland.sync(next.status, art: next.art, hasNext: next.hasNext)
                }
                self?.islandSync = nil
            }
        }
        #endif
        // Polled while a page is moving: kept until it settles (releaseHeld), so nothing changes height under his finger.
        // Never the first answer since launch (every page is waiting on it), and never one with nothing shown yet.
        // Nor while a press waits for the TV's answer: this may be it.
        if polled, !unchanged, !staleStatus, status != nil, s != status, powerAsk == nil, skipping == nil, ScrollHold.holding { SwipeLog.note("status held"); heldStatus = (d, s); macBack(); screenFollows(); return }
        if heldStatus != nil { heldStatus = nil; SwipeLog.note("held status landed") } else if !unchanged, s != status { SwipeLog.note("status landed") }
        Timing.measure("publish status") { publish(s, data: d) }
    }
    // A reading that only says the clock has run on as it was already running: the same thing playing (or paused) at
    // the spot the last reading put it by now, give or take a second and a half. Every page works the spot out from
    // the reading's time, so it shows nothing new, and published it redrew every view that reads the status once a
    // second for as long as anything played.
    static func onlyTheClock(_ old: TVStatus, _ new: TVStatus) -> Bool {
        var a = old, b = new
        func runsOn(_ playing: Bool, _ p0: Double?, _ t0: Double?, _ p1: Double?, _ t1: Double?) -> Bool {
            guard let p0, let p1 else { return p0 == nil && p1 == nil }
            guard playing else { return abs(p1 - p0) < 1 }
            guard let t0, let t1 else { return false }
            return abs(p1 - (p0 + (t1 - t0))) < 1500
        }
        if let x = a.session, let y = b.session, x.playing == y.playing, runsOn(x.playing, x.position, x.sampledAt, y.position, y.sampledAt) {
            b.session?.position = x.position; b.session?.sampledAt = x.sampledAt
        }
        if let x = a.music, let y = b.music, x.playing == y.playing, runsOn(x.playing, x.position, x.sampledAt, y.position, y.sampledAt) {
            a.music = y
            // Everything else about the song must match too.
            if x.title != y.title || x.artist != y.artist || x.album != y.album || x.art != y.art || x.duration != y.duration { return false }
        }
        return a == b
    }
    private static var read = 0, shown = 0
    // "-everyReading YES": every reading published, as before, for the build's before-and-after count.
    private static let everyReading = UserDefaults.standard.bool(forKey: "everyReading")
    // When the TV first stopped answering the Mac, while what was shown still had it answering.
    @ObservationIgnored private var offlineSince: Date?
    // MARK: one turn for a change of what's on
    // A reading that changes what's on (another film, an episode coming on over the home screen, a song) waits, at most
    // 1.2 s, for the new picture to be in hand, and then lands whole: the Remote's picture, its words, its times and keys
    // and the wall behind every page change in the same frame, on one curve. Landed as it came, the times and the greyed
    // next key were drawn under the last show's words on its art, then the art and the title cut over, and the wall went
    // purple, black, brown in three steps (gate A on r9, A: remote-cycle 40.613-40.965 s, 31.83-32.17 s, 56.0-57.1 s).
    @ObservationIgnored private var turnNext: (status: TVStatus, data: Data)?
    @ObservationIgnored private var turnTask: Task<Void, Never>?
    @ObservationIgnored private var turnKey = ""
    @ObservationIgnored private var turnPass = false
    // Observed: a reading is held for its picture. The live picture neither dims as old nor drops while it is, so the
    // outgoing picture never fades ahead of the incoming one (gate A on r10, A: idle to episode 33.442 s and home to song
    // 57.140 s, a dim frame of the old picture before anything new).
    private(set) var turning = false
    // The picture a turn landed without, its 1.2 s having run out: the Remote shows the title in its place until it comes,
    // rather than keeping the old picture under the new reading's words, times and keys (gate A on r10, A: 41.633 s).
    private(set) var turnBare: URL?
    private func turnEnded() { turnScreen = false; backAt = nil; if backSoon { backSoon = false }; if turning { turning = false } }
    // The TV has answered again and the page is about to turn: when it first did, and the keys, dimmed still, take their presses
    // already. The press goes to a TV that is there.
    @ObservationIgnored private var backAt: Date?
    private(set) var backSoon = false
    // A reading that lands while the last one's turn is still on screen waits for that turn to end, then lands as a turn
    // of its own: landed at once, a third picture blended into the turn under way, the first picture's words still
    // showing (gate A on r24, sideways cycle open 11.003-11.218 s: Heat, the song's cover and the home tiles in one frame,
    // and a faint "Sample Song" over the home screen, from a reading 270 ms after the first).
    @ObservationIgnored private var faceTurnAt = Date.distantPast
    @ObservationIgnored private var midTurn: (status: TVStatus, data: Data)?
    @ObservationIgnored private var midTurnTask: Task<Void, Never>?
    // The turn's curve and a frame or two over.
    private static let turnRest = 0.4
    private static let midTurnProbe = UserDefaults.standard.bool(forKey: "midTurnProbe")
    @ObservationIgnored private var midTurnProbed = false
    // What the Remote's face shows for a reading, as finely as the picture tells it: the face key, and for a song whether it
    // is on (its cover) or not (the TV's screen), which the face key alone doesn't say.
    private func face(_ s: TVStatus, song: Bool) -> String {
        let k = Self.faceKey(s)
        return k.hasPrefix("m|") ? k + (song ? "|on" : "|off") : k
    }
    private func faceShown(_ s: TVStatus) -> String { face(s, song: songOn(s)) }
    // The face on screen now, by what was set when it landed (songFace), never by the clock since.
    private var shownFace: String? { status.map { face($0, song: staleStatus ? keptSongOn : songFace) } }
    // A face whose picture is the TV's own screen: nothing on, or a song that isn't what's on.
    private static func screenFace(_ k: String) -> Bool { k.hasPrefix("i|") || (k.hasPrefix("m|") && k.hasSuffix("|off")) }
    // True while the reading waits behind the turn under way; it is published from here when that turn has ended. Once one
    // waits, every reading after it waits with it, the latest kept, so nothing older lands over it.
    private func holdsMidTurn(_ s: TVStatus, _ d: Data) -> Bool {
        let since = Date().timeIntervalSince(faceTurnAt)
        if midTurn == nil {
            guard status != nil, !staleStatus, starting == nil, since < Self.turnRest, shownFace != faceShown(s) else { return false }
            PicLog.note(String(format: "reading %@ waits %.0f ms for the turn under way", Self.faceKey(s), (Self.turnRest - since) * 1000))
        }
        midTurn = (s, d)
        if midTurnTask == nil {
            let wait = max(0, Self.turnRest - since)
            midTurnTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                self.midTurnTask = nil
                guard let n = self.midTurn else { return }
                self.midTurn = nil
                self.publish(n.status, data: n.data)
            }
        }
        return true
    }
    // A turn waiting for the live screen's first frame: the stills loop leaves the stream it started running, though the
    // reading on show still says a film is on.
    @ObservationIgnored private var turnScreen = false
    // Whether a turn's fetches are all in, read by the turn as it waits.
    @MainActor private final class TurnFetch { var done = false }
    // What's on, as the Remote's picture and the wall see it: the same key, the same picture.
    static func faceKey(_ s: TVStatus) -> String {
        if let v = s.session, v.pkg != "com.codex.musicwebtv", v.playing || s.music == nil || v.pkg == s.app {
            return "v|" + v.pkg + "|" + v.showName + "|" + (v.seasonEpisode.map { "\($0.season).\($0.episode)" } ?? "")
        }
        if let m = s.music, !m.title.isEmpty { return "m|" + m.title + "|" + m.artist }
        return "i|" + (s.app ?? "")
    }
    // The pictures the new reading's face will draw: the film's or show's poster (else the episode's kept picture), or the
    // song's cover. The live screen needs none.
    private func turnArts(_ s: TVStatus) -> [URL] {
        var a: [String] = []
        if let v = s.session, v.pkg != "com.codex.musicwebtv", v.playing || s.music == nil || v.pkg == s.app {
            if let p = remoteArt(v) { a.append(p) }
        } else if let m = s.music, !m.art.isEmpty { a.append(m.art) }
        return a.compactMap(URL.init(string:))
    }
    // True while the reading is held for its picture; it is published again from here once the picture is in hand.
    private func turnHolds(_ s: TVStatus, _ d: Data) -> Bool {
        if turnPass { return false }
        // The first fresh reading after opening turns the same way, from the kept picture and words to what's on, whether or
        // not it changes what the kept reading said: it landed at once, so its words and times were written over the kept
        // picture (a song's cover under "Heat", 50:00) while the picture's own task fetched the poster, and that picture then
        // changed by itself 2.5 s later, by a cut (gate brief r12, A: folded cold open 11.218-13.797 s). Held, it lands whole
        // once its picture and wall are in hand, or after 1.2 s with the title standing in, as every turn does.
        let cold = staleStatus && status != nil
        let key = faceShown(s)
        // The TV back, whatever is on it: the page turns from out of reach in one step, with its picture.
        let back = Self.tvOut(self)
        guard starting == nil, status != nil, s.online, cold || back || (!staleStatus && shownFace != key) else {
            // Back to what's shown, or nothing to wait for: anything held is out of date.
            turnNext = nil; turnTask?.cancel(); turnTask = nil; turnKey = ""; turnEnded()
            return false
        }
        // A song that has stopped being what's on turns to the TV's screen, not to its own cover.
        let missing = Self.screenFace(key) ? [] : turnArts(s).filter { !ImageStore.shared.ready($0) }
        // Back with an episode on, its show is looked up under the cover: found after the page had turned, the episode's own picture
        // came over the show's a third of a second later, and the next episode's key lit a second later still.
        if back { NextUp.shared.follow(s) }
        let looking = back && NextUp.shared.looking
        let wall = ambienceArt(of: s)
        let wallMissing = wall.map { !AmbienceStore.shared.ready($0) } ?? false
        // Back to the home screen (or any app with no picture of its own) from a poster or a cover: the picture is the TV's
        // live screen, which is stopped while a film plays, so the reading waits for that stream's first frame too, at most
        // its time. Landed at once, the wall cleared and the transport dimmed in the reading's frame while the picture still
        // showed Heat and only turned a step later (gate A on r14, A: film to home, folded 32.412-32.698 s, upright 17.908 s).
        // Not when it goes black: there is no frame to wait for, and nothing of the screen is shown.
        let screen = needsScreen(key, black: Self.isBlack(s), cold: cold)
        // Opening, only a missing picture holds the first reading (at most 0.6 s): its wall follows by itself, fading, and
        // every page is waiting on that reading.
        // Except the first reading turning what's on (a kept song's cover to the home screen): it goes through the turn too,
        // with nothing to wait for, so it lands on a step of its own, from the turn's task, with the wall, the picture, its
        // words and the transport all set in that one update. Landed inside the opening's status step, the wall led the
        // picture by 190 ms and the picture then hung half-turned (gate B on r18, B3: remote-cycle upright 12.865-13.395 s).
        let coldTurn = cold && shownFace != key
        if missing.isEmpty && (!wallMissing || cold) && !screen && !coldTurn && !looking && turnKey != key {
            turnNext = nil; turnTask?.cancel(); turnTask = nil; turnKey = ""; turnEnded()
            return false
        }
        turnNext = (s, d)
        guard turnKey != key else { return true }
        turnTask?.cancel(); turnKey = key
        if !turning { turning = true }
        if back { if backAt == nil { backAt = Date() }; if !backSoon { backSoon = true } }
        if turnBare != nil { turnBare = nil }
        let heldAt = Date()
        #if os(iOS)
        HitchLog.shared.note("turn hold \(key)\(cold ? " (first reading)" : "") waits \(missing.count) picture(s)\(wallMissing ? " and the wall" : "")\(screen ? " and the live screen" : "")")
        #endif
        PicLog.note("turn hold \(key)\(cold ? " (first reading)" : "") for \(missing.map(\.lastPathComponent).joined(separator: ", "))\(wallMissing ? " and the wall" : "")\(screen ? " and the live screen" : "")")
        // The fetches run on their own, and the turn waits for them only up to its time: in a task group, the group's end
        // also waited for a fetch that ignores cancellation, so a slow wall or poster held the reading 1.5 to 2.4 s, not
        // 1.2 (r13 logs: "turn land after 2418 ms" on a first reading waiting only for the wall).
        // Opening, a reading held for its picture waits for its wall too, within the same 0.6 s: r15 fetched the wall beside
        // it unwaited (as d0b8639's text said), and Heat's wall then came 1.3 s after its picture, by a cut
        // (remote-cycle-folded 8.815 -> 10.156 s). Only a missing wall alone never holds the first reading (above).
        let fetched = TurnFetch()
        let wallToo = wall
        Task {
            await withTaskGroup(of: Void.self) { all in
                for u in missing { all.addTask { await ImageStore.shared.prepare(u) } }
                if let wallToo { all.addTask { await AmbienceStore.shared.prepare(wallToo) } }
            }
            fetched.done = true
        }
        #if os(iOS)
        turnScreen = screen
        // Asked for there and then.
        if screen {
            if back { screenGoes?.cancel(); screenGoes = nil; keepScreen() }
            live.start(url("/api/tv/screen-live"))
        }
        if screen && cold { HitchLog.shared.note("first reading waits for the live screen"); PicLog.note("first reading waits for the live screen") }
        #endif
        turnTask = Task { [weak self] in
            // The time allowed is counted only while this phone is running: a launch's main thread stuck for a second ate
            // all of the first reading's 0.6 s, and the reading landed with the title card standing in, the still cutting in
            // over it 0.2 s later (r16 remote-cycle folded: "main stuck 997 ms", "turn land after 974 ms without its picture",
            // 13.588 -> 13.800 s). Each wait counts at most 50 ms, and the whole is never more than twice the time allowed.
            // Another picture wanted meanwhile (an episode started) doesn't begin the time again: it is the TV's return he waits for.
            let cap = ScreenRule.hold(opening: cold, back: back), hardStop = Date().addingTimeInterval(cap * 2)
            var spent = back ? self?.backAt.map { Date().timeIntervalSince($0) } ?? 0 : 0, last = Date()
            // In hand counts as soon as it is, not only once the fetches' group has ended: the wall's colour is worked out
            // off the main thread after its picture is ready, and a main thread stuck for a second held that end past the
            // turn's time, so the reading landed without the wall and the wall followed 0.46 s after the picture, by a
            // task of its own (gate A on r26, A5: remote-cycle-upright, "picture screen -> fresh poster.png" 6.982, "wall
            // drawn poster.png" 7.442, "turn land after 1224 ms"). The wall is in hand once its picture is (AmbienceStore.ready).
            let inHand = { missing.allSatisfy { ImageStore.shared.ready($0) } && (wallToo.map { AmbienceStore.shared.ready($0) } ?? true) }
            // The TV's own screen, if the turn wants it.
            let seen = { (m: TVModel) in ScreenRule.seen(live: m.liveShowing, spent: spent, most: cap) }
            // The show found, and the picture that then goes with the episode.
            var fetching: Set<URL> = []
            let showIn = { (m: TVModel) -> Bool in
                guard looking else { return true }
                guard !NextUp.shared.looking else { return false }
                let late = m.turnArts(m.turnNext?.status ?? s).filter { !ImageStore.shared.ready($0) }
                for u in late where fetching.insert(u).inserted { Task { await ImageStore.shared.prepare(u) } }
                return late.isEmpty
            }
            while !Task.isCancelled, spent < cap, Date() < hardStop, !((fetched.done || inHand()) && self.map(showIn) != false && (!screen || self.map(seen) != .wait)) {
                try? await Task.sleep(nanoseconds: 16_000_000)
                let now = Date()
                spent += min(now.timeIntervalSince(last), 0.05)
                last = now
            }
            guard let self, !Task.isCancelled, self.turnKey == key, let n = self.turnNext else { return }
            self.turnNext = nil; self.turnTask = nil; self.turnKey = ""
            // Ran out of time: the reading lands whole all the same, with the title standing in for the picture.
            let bare = Self.screenFace(self.faceShown(n.status)) ? nil : self.turnArts(n.status).first { !ImageStore.shared.ready($0) }
            let noScreen = screen && !self.liveShowing ? " without the live screen" : "", unseen = back && screen && seen(self) != .present
            #if os(iOS)
            HitchLog.shared.note(String(format: "turn land after %.0f ms%@%@", Date().timeIntervalSince(heldAt) * 1000, bare == nil ? "" : " without its picture", noScreen))
            #endif
            PicLog.note(String(format: "turn land %@ after %.0f ms%@%@", key, Date().timeIntervalSince(heldAt) * 1000, bare == nil ? "" : " without its picture", noScreen))
            self.turnBare = bare
            self.turnPass = true
            self.publish(n.status, data: n.data)
            self.turnPass = false
            self.turnEnded()
            #if os(iOS)
            if unseen { self.keptStands() }
            #endif
        }
        return true
    }
    // Whether a reading turns the Remote's picture from a poster or a cover to the TV's live screen while that stream has
    // no picture yet (it is stopped during a film), with the Remote on show.
    // The first reading after opening too, on the Remote, whatever the picture has said yet about being on screen (gate A on
    // r25, A3: opened on a kept film with the TV on its home screen, the wall and keys turned 0.26-0.34 s before the picture
    // and title, and upright the picture then cut in; the first reading took no hold for the screen).
    private func needsScreen(_ next: String, black: Bool, cold: Bool = false) -> Bool {
        #if os(iOS)
        guard mirrorLive, mirrorViewers > 0 || (cold && tab == 0), !flickHandoff, !remoteWarming || cold, standInNow == nil,
              let was = shownFace else { return false }
        let from = Self.screenFace(was), to = Self.screenFace(next), out = Self.tvOut(self)
        guard ScreenRule.waits(screen: to, black: black, fromScreen: from, out: out, showing: false) else { return false }
        if liveShowing {
            if cold { HitchLog.shared.note("first reading: the live screen is already showing"); PicLog.note("first reading: the live screen is already showing") }
            return false
        }
        return true
        #else
        return false
        #endif
    }
    private func ambienceArt(of s: TVStatus) -> String? {
        let a: String?
        // The episode's picture for an episode with no poster, as the Remote draws it (ambienceArt).
        if let v = s.session, v.pkg != "com.codex.musicwebtv", v.playing || s.music == nil || v.pkg == s.app { a = episodeArt(v) ?? picture(for: v) } else { a = s.music?.art }
        return a.flatMap { $0.contains("/api/tv/icon") || $0.isEmpty ? nil : $0 }
    }
    // The first reading since opening has been put in place by this step (status and staleStatus together).
    @ObservationIgnored private var firstLanded = false
    private func publish(_ s: TVStatus, data d: Data, quiet: Bool = false) {
        // A blip leaves no trace: the TV not answering for a reading or two mid-film is held off for 8 s, as the Mac's own
        // reach is (ProblemBanner), and only then said, on the lip and the Remote alike (gate on eb040c7: "Can't reach the
        // TV" for 5 s mid-play).
        if !s.online, let old = status, old.online, !staleStatus, ReachRule.holdsBlip(sinceOnline: Date().timeIntervalSince(tvReadAt)) {
            let since = offlineSince ?? Date()
            offlineSince = since
            if Date().timeIntervalSince(since) < 8 { macBack(); screenFollows(); return }
        } else if s.online { offlineSince = nil }
        // Landed quietly with a tab change (releaseHeldQuietly): no turn to watch on a tab he is only now arriving on. Any
        // turn under way gives way to it, and a picture not yet in hand has the title standing in, as a turn that ran out.
        if quiet {
            midTurn = nil; midTurnTask?.cancel(); midTurnTask = nil
            turnNext = nil; turnTask?.cancel(); turnTask = nil; turnKey = ""; turnEnded()
            let bare = turnArts(s).first { !ImageStore.shared.ready($0) }
            if turnBare != bare { turnBare = bare }
        } else if !turnPass, holdsMidTurn(s, d) { return }
        // The same reading again can still turn the face, when the song it names has run past its end since.
        else if (d != lastStatusBytes && s != status) || (!staleStatus && shownFace != faceShown(s)) || (s.online && Self.tvOut(self)) || (!s.online && turnNext != nil), turnHolds(s, d) { return }
        macBack()
        // In the step that has the TV back, and what it has on with it (turnHolds waited for that).
        if s.online { outSong = nil; outNow = nil; if foundOut { foundOut = false } } else if let old = status, old.online {
            outSong = videoIsCurrent ? nil : old.music
            if !Self.tvOut(self), !staleStatus { outNow = TVNow.standing(self) }
        }
        defer { screenFollows() }
        let unchanged = d == lastStatusBytes && status != nil
        lastStatusBytes = d
        #if os(iOS)
        // For the build's films only: how many readings came and how many were put on screen, between the slow frames.
        if !unchanged, s != status { Self.read += 1; if Self.read % 5 == 0 { HitchLog.shared.note("status: \(Self.read) readings with something new, \(Self.shown) shown") } }
        #endif
        // Nothing to show: the page keeps the reading it has. Everything below that follows a reading still gets this one
        // (the held press, the show's episodes being looked up, the phone's own player), with its own times.
        let clockOnly: Bool = {
            guard !unchanged, s != status, !staleStatus, starting == nil, playHeld == nil, skipping == nil, !Self.everyReading, let old = status else { return false }
            return Self.onlyTheClock(old, s)
        }()
        if openingApp != nil, s.app == openingApp?.pkg { openingApp = nil }
        let wasFace = shownFace, nowFace = faceShown(s), song = songOn(s)
        if unchanged || s == status || clockOnly, !staleStatus, wasFace != nowFace {
            // Only the song's end has passed: the face turns here, whole, with no other news.
            faceTurnAt = Date()
            PicLog.note("reading lands \(nowFace) (the song has ended)\(turnPass ? " from its turn" : "")")
        }
        if songFace != song { songFace = song }
        if !unchanged && s != status && !clockOnly {
            Self.shown += 1
            // The first reading after opening replaces the one kept from last time: it lands as it is, no fades, so the
            // Remote and Music don't visibly change their minds a second and a half in (audit of 5b7b503).
            if staleStatus { SettleQuiet.now() }
            if wasFace != nowFace || staleStatus { faceTurnAt = Date() }
            // The build's proof of the wait above ("-midTurnProbe YES", with the mock's rmidturn scene): once, another reading
            // asked for 150 ms after a turn in session has begun, so the next change of what's on lands inside the turn.
            if Self.midTurnProbe, !midTurnProbed, !staleStatus, wasFace != nowFace {
                midTurnProbed = true
                PicLog.note("probe: another reading asked for 150 ms into this turn")
                Task { [weak self] in try? await Task.sleep(nanoseconds: 150_000_000); await self?.load() }
            }
            if status.map(Self.faceKey) != Self.faceKey(s) || staleStatus {
                NextUp.turnAt = Date()
                PicLog.note("reading lands \(Self.faceKey(s))\(staleStatus ? " (first since opening)" : "")\(turnPass ? " from its turn" : "")")
            }
            noteBetween(s)
            status = s
            // No longer the kept reading, in the same breath as the reading itself: everything the kept reading decides on
            // screen (the kept picture, its dimming, the song's keys) turns with the wall below, from one start. Flipped at the
            // end of this, after the step's other work, the wall had begun its fade 190 ms before the picture left the kept
            // cover, and reached its end colour with the picture a quarter in (gate B on r18, B3: remote-cycle upright
            // 12.865 s; log "wall cleared" 6.908, "picture kept art.png -> screen" 7.096).
            if staleStatus { staleStatus = false; firstLanded = true }
            // Continue watching says it in this same step.
            shelfMoves()
            Stillness.moved()
            // The wall turns with the picture, in this same frame and on its curve, when its picture is in hand (the turn
            // above waited for it); a film's colour kept after its flick gives way in the same change, never a step later.
            // The first reading after opening too: its wall came a step after the picture, by its own fetch.
            // Nothing here runs a withAnimation of its own: one in the middle of this reading made SwiftUI apply what had
            // changed so far there and then, apart from the rest, so the wall and the keys drew a step apart from the picture
            // and its words, ahead on a cold open (gate A on r25, A3: sideways 9.947 s, the wall dark with Heat still up) and
            // a frame behind in session (episode to film, ⏭ last). The wall's parts are moved by the wall itself, on the
            // picture's curve, off the values this reading sets (Ambience), so the whole reading is one update.
            if AmbienceStore.shared.showNow(ambienceArt) {
                if moodArt != nil, !(videoIsCurrent && status?.session?.pkg == "com.stremio.one") { moodArt = nil; mood = nil }
            } else if s.online, s.session == nil, s.music == nil {
                // Nothing on: the wall goes back to the app's own purple on the same curve, rather than keeping the colour of
                // a film that has ended under the home screen (gate A on r10, note: Heat's brown 50.2-57.1 s). The first
                // reading after opening too: opened on the home screen after a film, the wall kept the film's brown from the
                // last launch for as long as nothing came on (r16 ridle shots).
                AmbienceStore.shared.clearNow()
                if moodArt != nil { moodArt = nil; mood = nil }
            }
            // Every app's banner fetched once, as soon as the list first comes, so the Apps tab and the Remote's tiles
            // never wait on one.
            if !bannersWarm, let apps = s.apps, !apps.isEmpty {
                bannersWarm = true
                for a in apps where a.hasIcon { if let u = url("/api/tv/icon?pkg=\(a.pkg)&v=2") { Task { _ = await ImageStore.shared.load(u) } } }
            }
            // A start this phone sent, followed through the Mac's own word too, for when its line of news was cut off.
            // Only when it is about this start (LandRule): for 30 s after a film the Mac's status still says how that start
            // ended, under the token the same stream thrown again (or from the start) has too (gate B on r33, N5).
            if let st = starting, let last = s.lastStart {
                let word = LandRule.Word.lastStart(token: last.token, at: last.at, startingNow: s.starting != nil)
                if last.result == "playing" || last.result == "ok" { if judged(word) != .ignore { startPlayed(word) } }
                else if last.result == "failed", !st.played, judged(word) == .land { startFailed(tokens: [last.token].compactMap { $0 }) }
            }
            // And the TV's own session: the thing being started is what's playing, read after the start began (the same
            // show's episode, or the film by name), so a start whose news never came still ends when the TV has it.
            // Not while the Mac says it is still starting something: it has the last word, and may be holding the film until
            // the television has lit (gate B on r34, H4).
            if let st = starting, !st.played, !st.switching, s.starting == nil, let sess = s.session, sess.pkg == "com.stremio.one", sess.playing,
               (sess.sampledAt ?? 0) / 1000 > st.since.timeIntervalSince1970 + 1 {
                let sameTitle = TVStatus.Session.sameName(sess.showName, st.title) || sess.description.first.map { TVStatus.Session.sameName($0, st.title) } == true
                let sameEpisode: Bool = {
                    guard let line = st.line else { return sess.seasonEpisode == nil }
                    guard let se = sess.seasonEpisode else { return false }
                    return EpisodeRule.line(line, is: se)
                }()
                if sameTitle && sameEpisode { startPlayed(.reading) }
            }
            // Kept for the next launch, written off the main thread.
            if s.online { let file = Self.cacheFile; Task.detached(priority: .utility) { try? d.write(to: file, options: .atomic) } }
            // The song, kept on its own: the status kept for the next launch may be a film's by then, and Music opened
            // on its own tab drew an empty page under a lip naming the film until the TV answered (gate A on r7).
            if s.online, let m = s.music, !m.title.isEmpty, m != keptSong {
                keptSong = m
                if let e = try? JSONEncoder().encode(m) { UserDefaults.standard.set(e, forKey: "music.keptSong") }
                if let u = URL(string: m.art) { ImageStore.shared.keepOnDisk(u) }
            }
        }
        settlePlayHold(s)
        settleSkip(s)
        settlePower(s)
        if staleStatus || firstLanded {
            staleStatus = false; firstLanded = false
            #if os(iOS)
            HitchLog.shared.note(String(format: "first status %.2f s after the foreground", Date().timeIntervalSince(foregroundAt)))
            #endif
        }
        NextUp.shared.follow(s)
        WatchedMarks.shared.read(s, starting: starting.map { st in s.session?.isShow(st.title) == true } ?? false)
        rejoinIfStarting(s)
        settleFailure(s)
        landIfNamed()
    }
    // His choice, kept from one visit and one launch to the next.
    func setMirror(_ on: Bool) {
        lastTouch = Date()
        mirrorLive = on
        UserDefaults.standard.set(on, forKey: "mirrorLive")
        if on {
            warmMirror()
            Task { await loadMirror() }
        } else {
            #if os(iOS)
            live.stop()
            #endif
        }
    }
    // A still of the TV's screen. After a key, the first one taken after it, so the press shows rather than the frame
    // from before it.
    func loadMirror(after: Date? = nil) async {
        guard !Self.tvOut(self) || turnScreen else { return }
        let asked = Date()
        guard let u = url("/api/tv/shot" + (after.map { "?after=\(Int($0.timeIntervalSince1970 * 1000))" } ?? "")) else { return }
        var r = URLRequest(url: u); r.timeoutInterval = 10; r.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return }
        // The Mac hands over an older one when none comes in 8 s: the TV as it was, not as it is.
        if let at = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "x-shot-at").flatMap(Double.init), at / 1000 < (after ?? asked.addingTimeInterval(-7)).timeIntervalSince1970 - 3 { return }
        // Decoded whole off the main thread, then handed over ready to draw. UIImage.byPreparingForDisplay, called from
        // here, set up its decoder on the main thread, which logged an error and waited on a lock each time: about a third
        // of a second blocked every 1.5 s while the still mirror ran (profiled 2026-11-06), the stall under the flick's
        // catch and much of "the app is SLOW".
        guard let i = await Task.detached(priority: .userInitiated, operation: { Self.decoded(d) }).value else { return }
        // Taken before the TV went, and only here now.
        if Self.tvOut(self), !turnScreen || asked < backAt ?? .distantPast { return }
        mirrorStore.set(i)
        mirrorStore.keep(d)
    }
    // A picture decoded now, on whatever thread calls this, so drawing it later costs nothing.
    nonisolated static func decoded(_ d: Data) -> TVImage? {
        guard let src = CGImageSourceCreateWithData(d as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
        #if canImport(UIKit)
        return UIImage(cgImage: cg)
        #else
        return NSImage(cgImage: cg, size: .zero)
        #endif
    }
    func loadFilms(force: Bool = false) async {
        if filmsLoaded && !force { return }
        guard let u = url("/api/tv/letterboxd" + (force ? "?fresh=1" : "")), let (d, resp) = try? await URLSession.shared.data(from: u), (resp as? HTTPURLResponse)?.statusCode == 200,
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { filmsNote = "Can’t reach your films. Pull down to try again."; return }
        filmsLoaded = true
        filmsNote = j["signedIn"] as? Bool == false ? "Sign in to Letterboxd on the TV." : nil
        func list(_ key: String, _ note: ([String: String]) -> String) -> [Film] {
            // A friend can log the same film twice; show it once.
            var seen = Set<String>()
            return ((j[key] as? [[String: String]]) ?? []).compactMap { r in
                guard let slug = r["film_slug"], !slug.isEmpty else { return nil }
                let f = Film(slug: slug, title: r["film_title"] ?? slug, year: r["film_year"] ?? "", poster: r["poster_url"] ?? "", note: note(r), imdb: r["imdb_id"] ?? "")
                return seen.insert(f.id).inserted ? f : nil
            }
        }
        watchlist = list("watchlist") { r in
            let n = Int(r["friends_count"] ?? "") ?? 0, a = Double(r["friends_rating_avg"] ?? "") ?? 0
            return n > 0 && a > 0 ? String(format: "★ %.1f · %d friends", a, n) : (r["film_year"] ?? "")
        }
        friends = list("friends") { r in
            let who = r["friend_name"] ?? "", rating = Double(r["rating"] ?? "") ?? 0
            return rating > 0 ? who + String(format: " ★ %.1f", rating) : who
        }
        struct Recs: Decodable { struct One: Decodable { let title, year, slug, imdb, art, why: String }; let films: [One] }
        if let d = await TVBridge.data(url("/api/tv/recs"), timeout: 10), let r = try? JSONDecoder().decode(Recs.self, from: d) {
            recommended = r.films.map { Film(slug: $0.slug, title: $0.title, year: $0.year, poster: $0.art, note: $0.why, imdb: $0.imdb) }
        }
    }
    // When the TV was last said to be out of reach in a note.
    @ObservationIgnored private var saidOutAt: Date?
    func say(_ words: String) {
        let gone = words == Self.refusedWord && FailWords.unreached(missing: failingSince != nil || offlineSince != nil || Self.tvOut(self), saidAt: saidOutAt?.timeIntervalSince1970, heardAt: onlineHeardAt.timeIntervalSince1970)
        let t = gone ? Self.unreachedWord : words
        if t == Self.unreachedWord { saidOutAt = Date() }
        // The lip and the page say that already: never a second time over them.
        if t == Self.unreachedWord, Self.tvOut(self) { HandLog.note("not said twice: " + t); return }
        // Said by the lip from here on, the keys dimmed with it: no note of a few seconds over keys that look alive.
        if t == Self.unreachedWord { toastTask?.cancel(); toast = nil; goOut() } else { toast = t }
        // In the build's logs: every note there is, with its moment (a TV that is well gets none).
        HandLog.note("note said: " + t)
        // Read out by VoiceOver too, and up long enough to read (12-16 HIG review: 2 s and silent).
        #if canImport(UIKit)
        UIAccessibility.post(notification: .announcement, argument: t)
        #endif
        guard toast != nil else { return }
        toastTask?.cancel()
        toastTask = Task { [weak self] in try? await Task.sleep(nanoseconds: 3_500_000_000); if !Task.isCancelled { self?.toast = nil } }
    }
    func tick() {
        Haptic.fire(.tap)
    }
    private func request(_ path: String, _ body: [String: Any]) -> URLRequest? {
        guard let u = url("/api/tv/" + path), let base = URL(string: address) else { return nil }
        var r = URLRequest(url: u); r.httpMethod = "POST"; r.timeoutInterval = 30
        r.setValue("\(base.scheme ?? "https")://\(base.host ?? "")\(base.port.map { ":\($0)" } ?? "")", forHTTPHeaderField: "Origin")
        r.setValue("1", forHTTPHeaderField: "x-dash"); r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return r
    }
    // Each key leaves the moment it's pressed, numbered, and the Mac plays them in that order. Waiting for each answer
    // before sending the next made a quick run of presses reach the TV a round trip late per press.
    // `felt`: the press has had its tap already.
    func key(_ name: String, long: Bool = false, repeating: Bool = false, felt: Bool = false) {
        lastKeyAt = Date(); lastTouch = Date()
        // Home, Back or anything else pressed after a tile: the ring goes back to what the TV says is in front.
        if openingApp != nil { openingApp = nil }
        if !repeating && !felt { Haptic.fire(long ? .thunk : .tap) }
        // A hold can't get ahead of the connection, so lifting your finger stops the TV promptly.
        if repeating && repeatPending { return }
        // What this press shows ahead of the TV, taken back if the key doesn't get through.
        let skip = !long && !repeating && (name == "next" || name == "previous") ? holdSkip() : nil
        let play = ["play", "pause", "resume"].contains(name) ? playHeld?.at : nil
        let asked = ["play", "pause", "resume"].contains(name) ? playAsked?.at : nil
        let power = name == "sleep" || name == "wake" ? powerAsk?.at : nil
        guard var r = request("key", ["key": name, "long": long, "repeat": repeating, "seq": TVBridge.keyNumber(), "session": TVBridge.keySession]) else { return }
        // Waited for as long as an answer can still come: at 3 s it said "The TV didn’t get that" over keys the TV had taken
        // and was slow to say so (r31, later 1). A held key's repeats go one behind the other, so each has 3 s, as before.
        r.timeoutInterval = repeating ? 3 : 10
        if repeating { repeatPending = true }
        // Keys don't wait for each other, but they do wait for text still being typed, so Enter can't beat the words.
        let typing = keyChain
        let pressedAt = CACurrentMediaTime(), pressedOn = Date()
        // Power has words of its own for the same wait ("Reaching the TV…").
        if !repeating, power == nil { watchPress(name) }
        Task { [weak self] in
            await typing?.value
            defer { if repeating { self?.repeatPending = false } }
            // A line that fails at once is no verdict (KeyRule): the phone back from a pocket has its old connections to the
            // Mac dead, and the first press on one was lost and said "The TV didn’t get that". It goes once more, under the
            // same number, so the Mac plays it once whichever of the two got through (KeyLine.carry, run in ci/throw-tests).
            let line = r
            let out = await KeyLine.carry(repeating: repeating, clock: { CACurrentMediaTime() }, pause: { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) {
                do { let (d, resp) = try await URLSession.shared.data(for: line); return .answered(status: (resp as? HTTPURLResponse)?.statusCode, body: d) }
                catch { return .failed(code: (error as? URLError)?.code.rawValue) }
            }
            let ok = out.took, unanswered = out.unanswered
            if out.sends > 1 { KeyClock.note(name + " again", ms: (CACurrentMediaTime() - pressedAt) * 1000, ok: ok, repeating: repeating) }
            KeyClock.note(name, ms: (CACurrentMediaTime() - pressedAt) * 1000, ok: ok, repeating: repeating)
            if !ok, unanswered, !repeating, let self {
                // No answer at all, 10 s on. Next, Power and the play key have each said what the TV did by their own clocks (or
                // the TV has shown it); any other key is told by what is known: nothing heard from the TV since, or a TV
                // that is there and never said it took this one.
                if let play, self.playHeld?.at == play { self.playHeld = nil }
                if let asked, self.playAsked?.at == asked { self.playAsked = nil }
                if self.foregroundAt > pressedOn || self.pressEnded(since: pressedOn) { return }
                if self.tvReadAt < pressedOn { if skip == nil, power == nil { self.noteUnanswered(nil) } }
                else if skip == nil, power == nil, play == nil { self.say("The TV was too slow to answer"); Haptic.fire(.warn) }
                await self.load()
                return
            }
            if !ok, !repeating, let self {
                // The glyph, the song and the power key go back in the same moment the failure is said, never seconds later:
                // a ⏯ left saying the press sent the opposite the next time (audit 12-22, item 3).
                if let play, self.playHeld?.at == play { self.playHeld = nil }
                if let asked, self.playAsked?.at == asked { self.playAsked = nil }
                if let skip { self.undoSkip(skip) }
                if let power, self.powerAsk?.at == power { self.powerAsk = nil }
                // Too late for its place, by the Mac's word: said once for a stretch of them (LateNotes), not once a key.
                if self.pressEnded(since: pressedOn) {} else if !out.late || self.lateNotes.say(at: CACurrentMediaTime()) { self.say(Self.refusedWord); Haptic.fire(.warn) }
                // An answer that only came too late still shows: what the TV really did is read straight away.
                if play != nil || asked != nil || skip != nil || power != nil { await self.load() }
            }
        }
        // Outside the chain, so a slow picture never holds up the next press. The live stream shows the press by
        // itself; without it, the first still taken after the press is asked for straight away.
        if mirrorLive && !repeating && mirrorViewers > 0 && !liveShowing {
            mirrorSoon?.cancel()
            let pressed = Date()
            mirrorSoon = Task { [weak self] in await self?.loadMirror(after: pressed) }
        }
        // With it, a press that brings no new picture says the stream has stuck, and it's joined again.
        #if os(iOS)
        if mirrorLive && !repeating && mirrorViewers > 0 && liveShowing { live.pressed() }
        #endif
    }
    // Typing into the TV: what was deleted, then what was added, in order with the keys around it. Nothing is dropped
    // for being late, or the box on the TV would end up different from the field on the phone.
    func type(deleting n: Int, adding text: String) {
        lastKeyAt = Date(); lastTouch = Date()
        let sends = Array(repeating: request("key", ["key": "del"]), count: n) + [text.isEmpty ? nil : request("text", ["text": text])]
        let before = keyChain
        keyChain = Task { [weak self] in
            await before?.value
            for case var r? in sends {
                r.timeoutInterval = 6
                let result = try? await URLSession.shared.data(for: r)
                let status = (result?.1 as? HTTPURLResponse)?.statusCode
                // No answer is not a no: the words may be in the TV's box all the same (LostWords).
                if status != 200 { self?.say(LostWords.words(LostWords.end(status: status), mint: false)); Haptic.fire(.warn); return }
            }
        }
    }
    @ObservationIgnored private var repeatPending = false
    @ObservationIgnored private var lateNotes = LateNotes()
    // The order keys were pressed in, and which launch of the app they came from, so the Mac can put them back in order.
    @ObservationIgnored private var mirrorSoon: Task<Void, Never>?
    // Nothing is said when it works: what changes on the TV, or on the button pressed, says that. Only a failure is told.
    func post(_ path: String, _ body: [String: Any] = [:]) {
        guard var r = request(path, body) else { return }
        lastTouch = Date()
        // Power's ask to the television: the Mac answers it at once, so a later word than this is a lost one, and by then the
        // ask's own note has been said.
        let ask = path == "tv-on" ? powerAsk?.at : nil
        if ask != nil { r.timeoutInterval = 8 }
        let pressed = Date()
        if ask == nil, path != "stop-playing" { watchPress(path) }
        Task {
            // What goes through here can be asked twice and done once (open this app, bring the television on, stop what
            // plays, show the song): a line that fails at once, as the first after a pocket does, goes once more (KeyRule).
            let line = r
            let out = await KeyLine.carry(repeating: false, clock: { CACurrentMediaTime() }, pause: { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) {
                do { let (d, resp) = try await URLSession.shared.data(for: line); return .answered(status: (resp as? HTTPURLResponse)?.statusCode, body: d) }
                catch { return .failed(code: (error as? URLError)?.code.rawValue) }
            }
            if out.status != 200 {
                // An app that didn't open doesn't keep the ring.
                if path == "open" { openingApp = nil }
                if let ask {
                    guard powerAsk?.at == ask else { return }
                    powerAsk = nil; Haptic.fire(.warn)
                } else if pressEnded(since: pressed) { return }
                say(Self.refusedWord)
            }
            else { try? await Task.sleep(nanoseconds: 800_000_000); await load() }
        }
    }
    // Links, search words, or anything else from the phone. The Mac decides where it goes.
    func send(_ text: String) {
        // A link flicks like anything else: its card, named for the site and the page, is a tap or a flick from the TV
        // (the 2026-11-10 ruling), never straight there.
        if openingApp != nil { openingApp = nil }
        if SendBar.isLink(text) { flick(FlickTarget.link(text)); return }
        guard let r = request("send", ["text": text]) else { return }
        tick()
        Task {
            guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200,
                  let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { say(Self.refusedWord); Haptic.fire(.warn); return }
            // Only a link the TV can't open needs saying, since then there's something else to do.
            if !["apple", "words", "youtube", "film", "imdb"].contains(j["kind"] as? String ?? "") { say("That link can’t open on the TV. Try AirPlay.") }
        }
    }
}

// The still mirror changes every 1.5 s. Only the mirror should redraw when it does. When the picture was taken, so an
// old one can be shown as old.
@MainActor
final class MirrorStore: ObservableObject {
    @Published private(set) var image: TVImage?
    @Published private(set) var at = Date.distantPast
    func set(_ i: TVImage?) { Timing.measure("mirror still set") { image = i; if i != nil { at = Date() } } }
    // A picture from another time than now.
    func put(_ i: TVImage, from: Date) { image = i; at = from }
    // The last still, kept between launches: the Remote's first arrival shows the TV's screen as it last was (dimmed as
    // old, the light running round it) rather than an empty box (gates 3 and 4). Written at most every 20 s.
    private static var file: URL? { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("tv-shot.img") }
    private var keptAt = Date.distantPast
    func keep(_ d: Data) {
        guard Date().timeIntervalSince(keptAt) > 20, let f = Self.file else { return }
        keptAt = Date()
        Task.detached(priority: .utility) { try? d.write(to: f, options: .atomic) }
    }
    // Read before the first frame, as the kept status and picture are (TVModel.init): read a moment later, a cold open with
    // no kept picture drew what's on blurred with the light round it, then this still, then the live screen, three
    // pictures in 0.3 s before the first reading (r17 remote-cycle folded 9.500 -> 9.638 -> 9.793 s).
    init() { recall() }
    func recall() {
        guard let f = Self.file, let d = try? Data(contentsOf: f), let i = TVModel.decoded(d) else { return }
        put(i, from: (try? FileManager.default.attributesOfItem(atPath: f.path))?[.modificationDate] as? Date ?? .distantPast)
    }
}

// A half-typed link outlives unfolding, which rebuilds the layout.
@MainActor
final class SendDraft: ObservableObject {
    static let shared = SendDraft()
    @Published var text = ""
    // For the build's real-data flows: ask the search field for the keyboard, and the first result found, as the
    // field and the results grid would offer them to a finger.
    @Published var focusRequest = 0
    // Asked for from the Remote: the Apps page's field takes the keyboard as it comes up.
    var wantsFocus = false
    var firstResult: (item: MediaItem, source: MediaSource)?
}

// Puts the keyboard away from wherever it is, for the moments that leave a field behind: a flick, a page opened, a tab.
enum Keyboard {
    @MainActor static func dismiss() {
        #if canImport(UIKit)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }
}

// The flick's whole set of touches and nothing else (§2.5a C9): lift, the one detent, charged, the impact, caught, and
// the outcome on the Remote. Each generator made once and kept warm, so the hit lands on the frame it belongs to.
@MainActor enum FlickHaptic {
    // The flick keeps the vocabulary's two: thunk on the throw, done on the landing (TVModel, when the TV answers). The hold
    // completing is a thunk too. The detent, the put-back and the settle are silent now: his finger is already feeling them.
    static func warm() { Haptic.warm() }
    static func lift() { Haptic.fire(.thunk) }
    static func detent() {}
    static func caught() { Haptic.fire(.thunk) }
    static func putBack() {}
    static func settle() {}
    static func error() { Haptic.fire(.fail) }
}

// How long each press took from his finger to the Mac's answer (the box's ack is inside it), gathered on his phone and
// sent to the Mac's tv-timing.log as one line per 20 presses, and when the app goes to the back: the Remote's speed on
// his own network, which nothing measured before (12-09: "the remote barely works … it's all slow").
@MainActor enum KeyClock {
    private static var ms: [Double] = []
    private static var failed = 0
    private static var names: [String: Int] = [:]
    private static var watching = false
    static func note(_ name: String, ms t: Double, ok: Bool, repeating: Bool) {
        if !watching {
            watching = true
            #if canImport(UIKit)
            NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { flush() }
            }
            #endif
        }
        if ok { ms.append(t) } else { failed += 1 }
        names[repeating ? name + "-held" : name, default: 0] += 1
        if ms.count + failed >= 20 { flush() }
    }
    static func flush() {
        guard ms.count + failed > 0, !["127.0.0.1", "localhost"].contains(where: { TVBridge.address.contains($0) }) else { ms = []; failed = 0; names = [:]; return }
        let s = ms.sorted()
        func q(_ f: Double) -> Int { s.isEmpty ? -1 : Int(s[min(s.count - 1, Int(Double(s.count - 1) * f))].rounded()) }
        let line: [String: Any] = ["name": "keys", "n": s.count, "failed": failed, "p50": q(0.5), "p90": q(0.9), "max": q(1), "min": q(0),
                                   "keys": names.sorted { $0.value > $1.value }.prefix(8).map { "\($0.key) \($0.value)" }.joined(separator: ", "), "via": URL(string: TVBridge.address)?.host ?? ""]
        ms = []; failed = 0; names = [:]
        Task { _ = try? await TVBridge.post("timing", ["events": [line]], timeout: 10) }
    }
}
