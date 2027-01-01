import SwiftUI

// A title's page: the poster as a large card, low and centred, in thumb reach, the lip above it and the choice of stream under
// it. The card is not inside any scroller, so it answers his finger from the first point (brief 3.4). He throws it; the
// page stays where it is.

struct TitleRoute: Hashable { let id: UUID }
@MainActor enum TitleRoutes {
    private static var targets: [UUID: FlickTarget] = [:]
    // Each page's state, made and seeded at the tap, before the push: the page's first frame already has what's known.
    private static var states: [UUID: TitleState] = [:]
    private static var order: [UUID] = []
    static func add(_ t: FlickTarget, model: TVModel) -> TitleRoute {
        targets[t.id] = t
        let st = TitleState(t)
        st.seed(model)
        states[t.id] = st
        order.append(t.id)
        // A page keeps its own once it has been built; only the last few taps' are held for their pages to take.
        if order.count > 12 { states[order.removeFirst()] = nil }
        return TitleRoute(id: t.id)
    }
    static func target(_ r: TitleRoute) -> FlickTarget? { targets[r.id] }
    static func state(_ t: FlickTarget) -> TitleState? { states[t.id] }
}

@MainActor @Observable final class TitleState {
    let target: FlickTarget
    var item: MediaItem { target.item }
    var meta: StremioMeta?
    var episode: StremioEpisode?
    var season = 0
    var streams: [StremioStream] = []
    var finding = false
    var noStreams = false
    var streamsUnreachable = false
    // A show's episodes: on their way, or not had (no answer, or an answer with none in it), so the page never sits on
    // "Choose an episode" with nothing to choose from (11-25 debug).
    var findingEpisodes = false
    var episodesFailed = false
    var episodesEmpty = false
    var chosen: String?
    var failed: Set<String> = []
    // Start over, or "Resume instead": his choice here, until the TV has had it on and left it again (TVModel.leftOver).
    private var chose: (over: Bool, at: Date)?
    var startOver: Bool {
        get { TVModel.current?.leftOver(cardItem, since: chose?.at ?? .distantPast) ?? chose?.over ?? false }
        set { chose = (newValue, Date()) }
    }
    var about: String?
    var note: (text: String, at: Date)?
    var showsAllStreams = false
    // The token this page last sent, so its start's failure is this page's to answer.
    @ObservationIgnored var sentToken: String? { didSet { if sentToken != nil { picked = true } } }
    // Counted up when a start is called off: the token above is not watched, and the card's chip must be drawn again in
    // the step it is let go.
    var letGo = 0
    @ObservationIgnored var sentAt = Date.distantPast
    // When the TV said this page's last start plays (the chip's "Loading…" holds from then until the TV names it).
    @ObservationIgnored var playedAt: Date?
    @ObservationIgnored var failedAt = Date.distantPast
    // What the card's pill says for the moment after a failure: "Didn’t start", or that the Mac wasn't reached.
    @ObservationIgnored var failWord = "Didn’t start"
    // Opened for another choice after a start failed: the streams that didn't start come set apart.
    init(_ t: FlickTarget) { target = t; failed = t.avoid; picked = t.chosen }

    var ref: (type: String, imdb: String, video: String?)? { target.send == nil && !item.isYouTube && target.source == .stremio ? item.stremioRef : nil }
    var isSeries: Bool { ref?.type == "series" }
    // What the card sends: the film, or the episode on the card.
    var video: String? { guard let r = ref else { return nil }; return r.type == "series" ? episode?.id : r.imdb }
    var playedKey: String { guard let r = ref else { return "" }; return r.imdb + "/" + (r.type == "series" ? video ?? "" : "") }
    var cardItem: MediaItem {
        guard let r = ref, r.type == "series", let e = episode else { return item }
        let p = e.id == r.video ? item.progress : ShelfSend.progress(MediaItem(title: item.title, subtitle: "", art: item.art, id: NextUp.link(r.imdb, e.id), kind: "series"))
        return MediaItem(title: item.title, subtitle: "S\(e.season) E\(e.episode)", art: item.art, id: NextUp.link(r.imdb, e.id), kind: "series", progress: p)
    }
    var progress: Double? { ref == nil ? nil : ShelfSend.progress(cardItem) }
    // The minute a spot stands for, for "Resumes at".
    func resumeClock(_ p: Double) -> String? {
        guard let total = whole else { return nil }
        let s = Int(total * p)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
    private var whole: Double? {
        var total = Double(isSeries ? (episode?.runtime ?? 0) : 0) * 60
        // A film has no runtime here, but its card says what's left ("85 min left"): the whole is that over what's left of
        // it (pre-gate on r1: a film's line said "where you left off" under "85 min left").
        // The card's own place goes with the card's own words, whatever has been read since.
        if total <= 0, !isSeries, let was = item.progress ?? progress, was < 0.99, let m = item.shownSubtitle.range(of: #"(\d+) min left"#, options: .regularExpression),
           let left = Double(item.shownSubtitle[m].split(separator: " ").first ?? "") { total = left * 60 / (1 - was) }
        return total > 0 ? total : nil
    }
    // A film's line under its title. "50 min left" is the card's, from when it was listed; once the TV has been read since,
    // the minutes go with "Resumes at" and the lip ("50 min left" stood over "Resumes at 30:04" of a hundred minutes).
    var line: String {
        let own = item.shownSubtitle
        guard !isSeries, let was = item.progress, let p = progress, abs(p - was) > 0.001, let total = whole, let words = LeftRule.words(left: total * (1 - p), past: 0) else { return own }
        return own.replacingOccurrences(of: #"\d+ min left"#, with: words, options: .regularExpression)
    }
    var stream: StremioStream? { streams.first { $0.token == chosen } }
    var seasons: [Int] { Array(Set((meta?.episodes ?? []).map(\.season))).sorted { a, b in (a == 0 ? 1000 : a) < (b == 0 ? 1000 : b) } }
    var seasonEpisodes: [StremioEpisode] { (meta?.episodes ?? []).filter { $0.season == season }.sorted { $0.episode < $1.episode } }

    // The stream he used last for this, else the best one. One that failed lately is passed over while any left hasn't, as the
    // Mac's own pick does (12-23): it would cost him the wait again. Its row stays in the list, his to pick.
    static func preferred(_ list: [StremioStream], key: String, avoid: Set<String> = []) -> StremioStream? {
        if let f = PlayedStream.file(key), let s = list.first(where: { $0.description == f && !avoid.contains($0.token) }),
           s.stalled != true || list.allSatisfy({ $0.stalled == true || avoid.contains($0.token) }) { return s }
        return ShelfSend.best(list, avoid: avoid)
    }
    // The episode the TV has on, when it is this show (12-16 reviews, all three: the page opened on S1 E1 under a lip saying
    // S2 E3, and a flick would have thrown the first episode over the one he was watching; G-TV-09, F-TV-06).
    static func episodeOnTV(item: MediaItem, meta m: StremioMeta, model: TVModel) -> StremioEpisode? {
        guard let ref = item.stremioRef, model.videoIsCurrent, let p = model.status?.session, p.pkg == "com.stremio.one" else { return nil }
        let listed = NextUp.shared.series.flatMap { $0.imdb == ref.imdb ? $0 : nil }
        guard listed != nil || TVStatus.Session.sameName(p.showName, item.title) else { return nil }
        // The reading's own season and episode, also when the show's list hasn't got it: never the one before it, which is
        // what the looked-up series still names for a moment after each change (EpisodeRule).
        if let se = p.seasonEpisode { return m.episodes.first { $0.season == se.season && $0.episode == se.episode } ?? unlisted("\(ref.imdb):\(se.season):\(se.episode)") }
        return listed.flatMap { s in m.episodes.first { $0.id == s.current } }
    }
    // An episode by its id: the list's own entry, by its id or its number, else what the id says of it (its streams are
    // asked for by the id, so it plays all the same). Never another one in its place.
    static func episode(_ id: String, in m: StremioMeta) -> StremioEpisode? {
        if let e = m.episodes.first(where: { $0.id == id }) { return e }
        guard let n = EpisodeRule.number(id) else { return nil }
        return m.episodes.first { $0.season == n.season && $0.episode == n.episode } ?? unlisted(id)
    }
    private static func unlisted(_ id: String) -> StremioEpisode? {
        EpisodeRule.number(id).map { StremioEpisode(id: id, season: $0.season, episode: $0.episode, name: "", thumb: "") }
    }
    // The episode he's on: what the TV has on when it's this show, then the card's own, then Continue watching, then what
    // the TV last had on, else the first. `chosen`: the card is an episode he chose, so it comes before the TV's.
    static func resumeEpisode(item: MediaItem, meta m: StremioMeta, model: TVModel, chosen: Bool = false) -> StremioEpisode? {
        guard let ref = item.stremioRef else { return nil }
        if chosen, let v = ref.video, let e = episode(v, in: m) { return e }
        if let e = episodeOnTV(item: item, meta: m, model: model) { return e }
        if let v = ref.video, let e = episode(v, in: m) { return e }
        let row = BrowseStore.shared(.stremio).rows.first { $0.title == "Continue watching" }?.items.first { $0.stremioRef?.imdb == ref.imdb }
        if let v = row?.stremioRef?.video, let e = episode(v, in: m) { return e }
        if let s = NextUp.shared.series, s.imdb == ref.imdb, let cur = m.episodes.first(where: { $0.id == s.current }) { return NextUp.after(cur, in: m.episodes) ?? cur }
        if let r = RecentFlicks.shared.list.first(where: { $0.imdb == ref.imdb }), let v = r.video, let e = m.episodes.first(where: { $0.id == v }) { return e }
        return m.episodes.filter { $0.season > 0 }.min { ($0.season, $0.episode) < ($1.season, $1.episode) } ?? m.episodes.first
    }

    func load(_ model: TVModel) async {
        guard let r = ref else { return }
        if r.type == "series" {
            await loadEpisodes(model)
            // The card's own words stay where it had them: the catalogue's came a moment later and replaced them in front
            // of him (gate A on r7, flick-flat). Only a card without any takes the catalogue's.
            if item.about?.isEmpty != false { about = meta?.about }
        } else {
            await findStreams()
            let d = await TVBridge.data(TVBridge.url("/api/tv/stremio-meta?type=\(r.type)&id=\(r.imdb)"), timeout: 15)
            let m = await Task.detached(priority: .userInitiated) { d.flatMap { try? JSONDecoder().decode(StremioMeta.self, from: $0) } }.value
            if let a = item.about, !a.isEmpty { about = a } else if let a = m?.about, !a.isEmpty { about = a }
        }
    }
    func loadEpisodes(_ model: TVModel) async {
        guard let r = ref, r.type == "series" else { return }
        if let m = NextUp.cached(r.imdb) { if meta == nil { apply(m, model) }; return }
        findingEpisodes = true; episodesFailed = false; episodesEmpty = false
        let m = await NextUp.meta(r.imdb)
        findingEpisodes = false
        if let m { apply(m, model); if about == nil, item.about?.isEmpty != false { about = m.about } }
        else { episodesFailed = true; episodesEmpty = NextUp.answeredEmpty.contains(r.imdb) }
    }
    // A show's episode line from the page's first frame, set at the tap before the push (TitleRoutes.add): its episodes when
    // they are in hand (the Remote looked them up for the episode on the TV); else the episode the TV has on, when it is
    // this show, or the one the card names, as "S2 E3" until the episodes come. Seeded as the page appeared, it came after
    // the page's first frame; and with the episodes still on their way (3 s on the real catalogue), the line popped in
    // 0.6 s after the page had come to rest (gate A on r26: open-realshow-folded 12.313 s, upright 14.100 s).
    func seed(_ model: TVModel) {
        guard meta == nil, episode == nil, let r = ref, r.type == "series" else { return }
        if let m = NextUp.cached(r.imdb) { apply(m, model); return }
        guard let e = Self.knownEpisode(item: item, imdb: r.imdb, video: r.video, model: model, chosen: picked) else { return }
        episode = e; season = e.season; provisional = true
    }
    // Known without the show's episodes: the TV's own season and episode when this show is on, else the card's; the card's
    // alone when it is an episode he chose.
    private static func knownEpisode(item: MediaItem, imdb: String, video: String?, model: TVModel, chosen: Bool) -> StremioEpisode? {
        if !chosen, !model.staleStatus, model.videoIsCurrent, let p = model.status?.session, p.pkg == "com.stremio.one",
           TVStatus.Session.sameName(p.showName, item.title), let se = p.seasonEpisode {
            return StremioEpisode(id: "\(imdb):\(se.season):\(se.episode)", season: se.season, episode: se.episode, name: "", thumb: "")
        }
        if let v = video {
            let parts = v.split(separator: ":")
            if parts.count == 3, let s = Int(parts[1]), let e = Int(parts[2]) { return StremioEpisode(id: v, season: s, episode: e, name: "", thumb: "") }
        }
        return nil
    }
    // The episode set from the TV's or the card's word alone, given its whole entry when the episodes come.
    @ObservationIgnored private var provisional = false
    private func apply(_ m: StremioMeta, _ model: TVModel) {
        meta = m
        if provisional, let e = episode {
            provisional = false
            // Chosen, it is never exchanged for another: named by its number when the list has it under another id, and kept
            // as it is when the list hasn't got it at all (its streams are asked for by its own id).
            episode = m.episodes.first { $0.id == e.id }
                ?? (picked ? m.episodes.first { $0.season == e.season && $0.episode == e.episode } ?? e : Self.resumeEpisode(item: item, meta: m, model: model))
        }
        if episode == nil { episode = Self.resumeEpisode(item: item, meta: m, model: model, chosen: picked) }
        season = episode?.season ?? seasons.first ?? 0
        Task { await findStreams() }
    }
    // Chosen by his hand: the page opened on it (FlickTarget.chosen), a row here, the card's sideways swipe, or a throw from
    // this page. The TV's episode no longer leads, until the one he chose has been on and the TV has gone on from it (FollowRule).
    @ObservationIgnored private(set) var picked = false
    // The stream the page ticked by itself: another one ticked is his choice of this episode too.
    @ObservationIgnored private var ownTick: String?
    var tickedByHand: Bool { chosen != nil && chosen != ownTick }
    // The page's episode has been on the TV since he chose it: seen here, or thrown from here and landed while he was elsewhere.
    @ObservationIgnored private var hadOn = false
    private var hasPlayed: Bool { hadOn || (sentToken != nil && RecentFlicks.shared.list.contains { $0.video == episode?.id && $0.at >= sentAt }) }
    func sawOnTV(_ model: TVModel) {
        if let m = meta, let e = Self.episodeOnTV(item: item, meta: m, model: model), e.id == episode?.id { hadOn = true }
    }
    // The episode the TV has gone on to, when the page is to go with it.
    func nextOnTV(_ model: TVModel) -> StremioEpisode? {
        guard let m = meta, let e = Self.episodeOnTV(item: item, meta: m, model: model), e.id != episode?.id,
              FollowRule.follows(picked: picked, played: hasPlayed, throwing: thrownRow != nil, ticked: chosen != nil && chosen != ownTick && !(hasPlayed && chosen == sentToken)) else { return nil }
        return e
    }
    // Its streams are had first, two seconds at most, and the page goes over whole (`listIn` has it look again then).
    @ObservationIgnored private var listFor: String?
    private(set) var listIn: String?
    func followTV(_ model: TVModel) {
        guard let e = nextOnTV(model) else { return }
        if let r = ref, listIn != e.id, StreamCache.shared.inHand(type: r.type, imdb: r.imdb, video: e.id) == nil {
            guard listFor != e.id else { return }
            listFor = e.id
            Task { _ = await StreamCache.shared.streams(type: r.type, imdb: r.imdb, video: e.id, again: false); self.listIn = e.id }
            Task { try? await Task.sleep(nanoseconds: 2_000_000_000); if self.listFor == e.id { self.listIn = e.id } }
            return
        }
        // Back to following: his choice has had its turn, and what the card said of its throw goes with it.
        sentToken = nil; playedAt = nil; picked = false; hadOn = false
        move(to: e)
    }
    func choose(_ e: StremioEpisode) {
        picked = true; acts += 1; thrownRow = nil; hadOn = false
        move(to: e)
    }
    // An episode thrown from its own row, until the TV has it; and what he has chosen or thrown on the page itself, counted, so
    // a choice made since is never undone.
    @ObservationIgnored var thrownRow: StremioEpisode?
    @ObservationIgnored private(set) var acts = 0
    func threwCard() { acts += 1; thrownRow = nil }
    // The card's own last start is not this one: tokens are places in a list (s0, s1), and the card said this throw's steps, or
    // took its failure for its own.
    func threwRow(_ e: StremioEpisode) { thrownRow = e; sentToken = nil }
    // The TV has taken it: the page is this episode's now, its card the one that plays. The season on show in an open list stays.
    func wentOver(to e: StremioEpisode, token: String, since: Date, listOpen: Bool) {
        let shown = season
        move(to: e)
        if listOpen { season = shown }
        sentToken = token; sentAt = since; playedAt = Date(); hadOn = true
        note = nil; failedAt = .distantPast
    }
    private func move(to e: StremioEpisode) {
        guard e.id != episode?.id else { return }
        episode = e; season = e.season; chose = nil
        chosen = nil; failed = []; listFor = nil
        // In hand, its streams are this step's too: found a turn later, "Finding streams…" was drawn over the first of them.
        if let r = ref, let v = video, let l = StreamCache.shared.inHand(type: r.type, imdb: r.imdb, video: v) { finding = false; noStreams = false; streamsUnreachable = false; set(l); return }
        streams = []
        Task { await findStreams() }
    }
    func findStreams(again: Bool = false) async {
        guard let r = ref, let v = video else { return }
        if !again, let l = StreamCache.shared.inHand(type: r.type, imdb: r.imdb, video: v) { set(l); return }
        finding = true; noStreams = false; streamsUnreachable = false
        let l = await StreamCache.shared.streams(type: r.type, imdb: r.imdb, video: v, again: again)
        guard v == video else { return }
        finding = false
        // No answer at all (the Mac or the launcher's link out of reach) is said apart from an answer with nothing in it.
        if let l, !l.isEmpty { set(l) } else { noStreams = true; streamsUnreachable = l == nil }
    }
    // The TV back in reach: what the page said of that goes with the lip's words and the keys, and what couldn't be asked for is
    // asked for. "Can’t reach the TV" stood on under a lip with the episode playing, and "Couldn’t get streams" for good.
    func backInReach(_ model: TVModel) {
        if note?.text == TVModel.unreachedWord { withAnimation(.easeOut(duration: 0.2)) { note = nil } }
        if isSeries, meta == nil, episodesFailed, !episodesEmpty { Task { await loadEpisodes(model) } }
        else if noStreams, streamsUnreachable { Task { await findStreams(again: true) } }
    }
    private func set(_ l: [StremioStream]) {
        // One frame, no stagger: the list is laid out whole.
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            streams = l
            if chosen == nil || !l.contains(where: { $0.token == chosen }) { chosen = Self.preferred(l, key: playedKey, avoid: failed)?.token; ownTick = chosen }
        }
    }
    func say(_ s: String) { withAnimation(.easeOut(duration: 0.2)) { note = (s, Date()) } }
}

struct TitlePage: View {
    @Environment(TVModel.self) private var model
    @State private var st: TitleState
    @State private var carry = Carry()
    @State private var groundID = UUID()
    // The state seeded at the tap (TitleRoutes.add), so the page's first frame, mid-slide, has the episode line.
    init(target: FlickTarget) { _st = State(initialValue: TitleRoutes.state(target) ?? TitleState(target)) }
    var body: some View {
        GeometryReader { g in
            // Folded on its side too (about 590 x 400 pt beside the rail): stacked there, the card was 95 pt wide.
            let wide = g.size.width > g.size.height * 1.15 && (g.size.width > 600 || g.size.height < 480)
            Group {
                if wide {
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            Spacer(minLength: 8)
                            card(maxH: g.size.height * 0.66, maxW: g.size.width * 0.38)
                            Spacer(minLength: 8)
                        }
                        // The card's side ends at the fold, the words begin after it: nothing sits across the hinge.
                        .frame(width: g.size.width * 0.5)
                        .zIndex(1)
                        // Open flat the name stays at the top of its pane, the list going under it, and the pane begins clear of
                        // the fold, where Watch's right one does. Folded on its side there is no height to spare for that.
                        if g.size.height >= 480 {
                            VStack(spacing: 0) {
                                header.padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 4)
                                // The room at the sides is the list's own: the chosen row's edge runs 10 pt past the words.
                                words(0) { details().padding(.horizontal, 14).padding(.bottom, 24) }
                            }
                            .padding(.leading, max(10, Self.pastFold - 14 - g.size.width * 0.5)).padding(.trailing, 6)
                        } else {
                            words(1) {
                                VStack(alignment: .leading, spacing: 0) {
                                    // The 20 pt that stood here are the header's own now (NoteRoom).
                                    header
                                    details()
                                }
                                .padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 24)
                            }
                        }
                    }
                } else if g.size.width >= 560 {
                    // Open upright the page is wide: the card at the left, as big as the page's height spares, and beside
                    // it the title, the line under it and what the film or the episode is about, so neither side of the
                    // card is an empty band and the description is read before the flick, not found under the streams
                    // (Richard, 2026-11-05: "spacing is ugly the elements dont make sense in terms of size against each
                    // other", the description by the picture; 11-12: unfolded "feel barren"; 11-14: "fill" their room).
                    // The streams keep the page's whole width under them, starting no lower than before.
                    VStack(spacing: 0) {
                        HStack(alignment: .top, spacing: 20) {
                            // On the page's own left line, with Back, "Resumes at" and "Streams" (20 pt): left to take half
                            // the row, it stood centred in that half, 31 pt further in (r37).
                            // Half the page, no more: at 0.56 the third stream lay half behind the tab bar.
                            card(maxH: g.size.height * 0.5, maxW: g.size.width * 0.4)
                                .fixedSize(horizontal: true, vertical: false)
                                .zIndex(1)
                            VStack(alignment: .leading, spacing: 6) {
                                header
                                // Other words (the episode's, once the episodes have come) fade in where these stood
                                // (Arrives): they were swapped whole as the slide ended (stab films: open-show upright
                                // 12.46-12.58 s).
                                if let a = aboutWords { Blurb(text: a, lines: 5).id(a).transition(Arrives.transition) }
                            }
                            .animation(Arrives.fade, value: aboutWords)
                            // "Resumes at" and Start over stand at the card's foot, in the room beside it: under the card they
                            // took a stream's place, and that side was empty below the words.
                            .padding(.bottom, 56)
                            .frame(maxWidth: .infinity, minHeight: Self.cardSize(wide: wideArt, mint: st.target.source == .mint, maxH: g.size.height * 0.5, maxW: g.size.width * 0.4).height, alignment: .topLeading)
                            .overlay(alignment: .bottomLeading) { resumeLine(beside: true).padding(.bottom, 6) }
                        }
                        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 8)
                        .zIndex(1)
                        words(2) { details(beside: true).padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24) }
                    }
                } else {
                    VStack(spacing: 0) {
                        header.padding(.horizontal, 20).padding(.top, 4)
                        card(maxH: g.size.height * (g.size.height < 560 ? 0.42 : 0.46), maxW: g.size.width * 0.55)
                            // The header keeps two lines under the title (NoteRoom): some of that is taken back here.
                            .padding(.top, 8).padding(.bottom, 10)
                            .zIndex(1)
                        words(3) { details().padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24) }
                    }
                }
            }
        }
        // The page's ground is drawn by its tab, behind the lip and the page as one piece (the lip sits above the stack,
        // so a ground of the page's own ended in a hard line under it: gates on 654ff00 and 6bf2944).
        .onAppear {
            st.seed(model)
            SpeedMark.end("title")
            HandFeel.warm()
            model.titleGrounds.removeAll { $0.id == groundID }
            model.titleGrounds.append(.init(id: groundID, tab: model.tab, art: st.item.art))
        }
        .onDisappear {
            moves.on = false
            model.titleGrounds.removeAll { $0.id == groundID }
            if Hand.shared.lifted?.carry === carry { Hand.shared.lifted = nil }
        }
        .onChange(of: st.item.art) { _, a in
            if let i = model.titleGrounds.firstIndex(where: { $0.id == groundID }) { model.titleGrounds[i] = .init(id: groundID, tab: model.titleGrounds[i].tab, art: a) }
        }
        #if os(iOS)
        // The build's films: the page's place and safe area each time they change (gate A on r8, C: the page dropped 10 pt
        // half a second after the push, and no film said why).
        .onGeometryChange(for: [Int].self) { g in let f = g.frame(in: .global), i = g.safeAreaInsets; return [Int(f.minY), Int(f.height), Int(i.top), Int(i.bottom)] } action: { v in
            HitchLog.shared.mark("title page y=\(v[0]) h=\(v[1]) safe top=\(v[2]) bottom=\(v[3])")
        }
        #endif
        .navigationTitle(st.item.title).toolbar(removing: .title).navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task { await st.load(model) }
        // The TV's word on what it has on can come after the page has opened: until he picks an episode himself, the page
        // follows it (12-16 reviews).
        // Read without redrawing the page on every change of NextUp (pre-gate on r1: an observed NextUp on this page came
        // with 50-66 ms of the card standing still after the release).
        // On the reading's own words for it, its season and episode among them (episodeOnTV reads those), and on the looked-up
        // series for a reading without them: that one is published before it is set, so it is read a turn later (gate B on
        // r34, H2: read at once, the page ran one episode behind the TV).
        .onChange(of: model.status?.session.map(TVModel.onWords) ?? "") { _, _ in follow() }
        .onReceive(NextUp.shared.$series.removeDuplicates().receive(on: RunLoop.main)) { s in listedNow = s?.current ?? ""; follow() }
        // Put off while he has the card or the episodes open (follow), and done once he has let go of both.
        // (The card back at rest asks too: CardTouch.)
        .onChange(of: choosingEpisode) { _, open in if !open { follow() } }
        .onChange(of: st.listIn) { _, _ in follow() }
        // What his hand can hold here, built once ahead of the first touch, the page long settled (Hand.warm).
        .task(id: st.streams.isEmpty) {
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled, carry.rest.width > 4 else { return }
            Hand.shared.warm("card", .init(id: "warm card", art: art, wide: wideArt, rect: carry.rest, radius: Self.cardRadius, title: st.item.title))
            guard let s = st.streams.first else { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            Hand.shared.warm("row", .init(id: "warm row", art: art, wide: true, rect: CGRect(x: 20, y: carry.rest.maxY, width: 340, height: StreamRow.height), radius: 14, title: st.item.title,
                                          face: AnyView(StreamRow(stream: s, chosen: true, failed: false, usedLast: false) {}),
                                          becomes: .init(art: art, size: carry.rest.size, radius: Self.cardRadius)))
        }
        // Called off while it was still starting (the lip pulled down, or Stop held): the card comes back out of the lip.
        // A start of this very title that this page isn't following: the Mac had the throw after all and the app has taken the
        // start up again, "Try again" on the lip, or it was thrown from its shelf. The page takes it as its own, and what it
        // said of the failure goes in the same step (gates A and B on r33: "Can’t reach the TV right now. Flick again" stood
        // 4.5 s over a film that was starting, then beside "Playing on the TV").
        .onChange(of: model.starting, initial: true) { _, now in
            guard let n = now, !n.failed, st.sentToken != (n.token ?? ""), st.ref != nil, n.title == st.cardItem.title, n.line == ShelfSend.episodeLine(st.cardItem) else { return }
            HandLog.note("the page follows this start (\(n.token ?? "")): what it said of a failure goes")
            st.sentToken = n.token ?? ""; st.sentAt = n.since; st.playedAt = nil
            st.note = nil; st.failedAt = .distantPast
        }
        .onChange(of: model.starting) { was, now in
            guard now == nil, let w = was, !w.played, !w.failed, let tok = st.sentToken, w.token == tok, w.title == st.cardItem.title,
                  model.landedToken != tok else { return }
            st.sentToken = nil
            // The card is in its place by now (it came back as the throw landed) and stays there: it was put at the lip and
            // dropped from it, a cut of a whole card's height in one frame (stab films: calloff folded 33.685-33.773 s,
            // flat 34.795-34.808 s). Still gone, it comes back where it rests, the way it does after any throw.
            carry.calledOff()
            // What the chip says now, said in this step: its words are read from the token, which nothing watches, so
            // "Loading…" stood until the next reading redrew the page, 0.6 to 0.9 s on (the same films). If the TV had
            // already been told to play it, the stop is still on its way and the film may come up: "Stopping…" until it
            // is known, and "Playing on the TV" if the TV's reading then names it.
            // Ended by something else (the TV taken for another app, the power key), nothing is on its way to be stopped.
            if model.calledOff, CallOff.mayHaveStarted(phase: w.phase) { st.failWord = CallOff.word; st.failedAt = Date() }
            else { st.failedAt = .distantPast }
            st.letGo += 1
        }
        .onChange(of: TVModel.tvOut(model)) { _, out in if !out { st.backInReach(model) } }
        .onChange(of: model.starting) { was, now in goOver(now ?? was.flatMap { $0.token == model.landedToken ? $0 : nil }) }
        .onChange(of: st.chosen) { _, _ in readyTick() }
        .onChange(of: model.starting?.failed) { _, f in
            // Tokens are positional (s0, s1): only this title's start (12-15, gate B).
            guard f == true, let tok = st.sentToken, model.starting?.title == st.cardItem.title, model.starting?.token == tok || model.startingAvoid.contains(tok) else { return }
            // The send never reached the Mac: no stream is set apart, the same one stays on the card, and the words say
            // what happened and what to do.
            if let why = model.starting?.againWhy {
                st.sentToken = nil
                if carry.phase != .rest { carry.dropBack() }
                st.failWord = Self.failWord(model.starting)
                // The reason stands on the lip, above this page, with its key ("Try again"), for as long as it is true, and that
                // key is the one thing to do about it (FailWords). What the page said of an earlier throw goes too.
                // Tailscale is named only when it is the reason: the Mac's address is on the tailnet and this phone has no
                // way onto it now. At home with the Mac down it was wrong advice (warden, 12-23).
                if let w = FailWords.page(unreached: why == TVModel.unreachedWord && model.starting?.unheard == true, tailscaleMissing: Tailnet.missing) { st.say(w) }
                else if st.note != nil { withAnimation(.easeOut(duration: 0.2)) { st.note = nil } }
                st.failedAt = Date()
                return
            }
            st.failWord = Self.failWord(model.starting)
            st.failed.formUnion(model.startingAvoid.union([tok]))
            st.chosen = TitleState.preferred(st.streams, key: "", avoid: st.failed)?.token
            st.sentToken = nil
            // Already back in its place (it comes back as it lands): it stays there, never jumping up to the lip to drop
            // again (gate A on r2).
            if carry.phase != .rest { carry.dropBack() }
            // Named in his terms, the stream the next flick will send (12-16 reviews: "The next one is on the card" meant nothing).
            st.say(st.stream.map { "Didn’t start. Flick again for \(StreamWords.chip($0))." } ?? "Didn’t start. Choose another stream.")
            st.failedAt = Date()
            model.clearStart()
        }
    }
    // An episode thrown from its row is on: the page, its card and the row marked are that episode's, or the next flick of the
    // card would send the one before it. All in one step and in place, the list left open where it stands, and only once nothing
    // is in his hand or in the air. A throw that fails changes nothing here.
    func goOver(_ now: TVModel.Starting?) {
        guard let e = st.thrownRow, let n = now, isOf(e, n), n.played || model.starting == nil else { return }
        let acts = st.acts
        Task { @MainActor in
            while true {
                await Hand.shared.free()
                if carry.phase == .rest, !moves.on { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            if st.thrownRow == e { st.thrownRow = nil }
            guard acts == st.acts, e.id != st.episode?.id else { return }
            HandLog.note(String(format: "the page goes over to S%d E%d, thrown from its row, at %.3f", e.season, e.episode, Date().timeIntervalSince1970))
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { st.wentOver(to: e, token: n.token ?? "", since: n.since, listOpen: choosingEpisode) }
        }
    }
    func isOf(_ e: StremioEpisode, _ n: TVModel.Starting) -> Bool {
        !n.failed && n.title == st.item.title && n.line.map { EpisodeRule.line($0, is: (e.season, e.episode)) } == true
    }
    // The moment between the TV taking it and the page going over: the card keeps what it says, or with the episode before it on
    // the TV, "Playing on the TV" dipped toward "Flick up to play" and came back.
    // The same as the TV goes on by itself: the page hears of it a turn after the reading that says so.
    var goingOver: Bool { (!choosingEpisode && carry.phase == .rest && wore.onTV && st.nextOnTV(model) != nil) || rowGoing }
    var rowGoing: Bool { st.thrownRow.map { e in model.starting.map { $0.played && isOf(e, $0) } ?? false } ?? false }
    // The page's words, under the card or beside it.
    // `way`: which of the page's ways of laying out this is. Each has a scroll of its own.
    func words<C: View>(_ way: Int, @ViewBuilder _ content: () -> C) -> some View {
        let page = content()
        return ScrollViewReader { sp in
            ScrollView { page }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .modifier(SoftTop())
                .modifier(ToTop(ask: topAsked))
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height } action: { _, h in laidOut(way); moves.tall = h; if !choosingEpisode { moves.shut = h } }
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y.rounded() } action: { _, y in laidOut(way); moves.at = y }
                .onAppear { laidOut(way); if moves.lost { putBack(sp, way) } }
                .onScrollPhaseChange { _, p in
                    if p == .tracking || p == .interacting { moves.touched = Date() }
                    guard moves.on != (p != .idle) else { return }
                    moves.on = p != .idle
                    if !moves.on { follow() }
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { listRoom.rect = $0 }
                // Where the page's words stop being seen: the tab bar's top, open upright.
                .onGeometryChange(for: CGRect.self) { g in var r = g.frame(in: .global); r.size.height -= g.safeAreaInsets.bottom; return r } action: { seen.rect = $0 }
                // After a failure the page ticks the next stream by itself: brought up when the tab bar covers it (gate A on
                // r34, open: 4K HDR ticked half behind the bar). In sight already, nothing moves.
                .onChange(of: st.chosen) { _, c in
                    guard let c, !st.failed.isEmpty, !st.failed.contains(c) else { return }
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 350_000_000)
                        guard st.chosen == c, carry.phase != .held, let row = tickedRow.rect, let page = seen.rect, row.maxY > page.maxY - 6,
                              let i = st.streams.firstIndex(where: { $0.token == c }) else { return }
                        // The list lands on whole rows: as many as the room shows whole, the ticked one the last of them. The
                        // first begins a row's gap under the list's top, so the row before it is wholly out and this one's
                        // words (11 pt into it) stand clear of the soft edge under the card (SoftTop.reach). Brought to a
                        // point six tenths down, the row above came to rest half under that edge, its "1080p" faded out over
                        // its "Didn’t start" (r37, flick-fail-upright: read as cut words).
                        let gap: CGFloat = 8, pitch = StreamRow.height + gap
                        let room = max(listRoom.rect?.height ?? 0, page.height)
                        let whole = max(1, Int(page.height / pitch))
                        let top = st.streams[max(0, i - (whole - 1))]
                        withAnimation(.snappy(duration: 0.35)) { sp.scrollTo(top.id, anchor: UnitPoint(x: 0.5, y: min(0.5, gap / max(1, room - StreamRow.height)))) }
                    }
                }
                // The list opens on the episode he's on: a long season opened on its first, and he scrolled to where he is.
                .onChange(of: choosingEpisode) { _, open in
                    guard open else { return }
                    Task { @MainActor in
                        // Once the page has the rows in its height; then until it has begun to go, once. The scroll under it
                        // still ends where it did for a moment after that: a page at its end already (no streams, or scrolled a
                        // little) had nowhere to go, the order was dropped, and the season stood at its first (r22, 3 of 32
                        // openings). A finger on the page meanwhile has the say.
                        let from = Date(), grown = moves.shut + CGFloat(st.seasonEpisodes.count) * EpisodeFace.height * 0.9
                        repeat { try? await Task.sleep(nanoseconds: 16_000_000) } while moves.tall < grown && from.timeIntervalSinceNow > -1
                        let stood = moves.at; var asked = 0
                        moves.start = rowsStart
                        while choosingEpisode, moves.touched < from, moves.at == stood, asked < 15 {
                            guard landOnRows(sp) else { break }
                            asked += 1
                            try? await Task.sleep(nanoseconds: 60_000_000)
                        }
                        HandLog.note(String(format: "the list opens: asked %d times in %.0f ms, the page %.0f high, %.0f before, from %.0f to %.0f%@", asked, -from.timeIntervalSinceNow * 1000, moves.tall, moves.shut, stood, moves.at, moves.touched < from ? "" : ", a finger on it"))
                    }
                }
                // Another season, from its header held at the top: from its own first row, or his episode when it is in it.
                .onChange(of: st.season) { _, _ in if choosingEpisode, let head = chooserRow.rect, let list = listRoom.rect, head.minY < list.minY + 30 { landOnRows(sp, moving: false) } }
                // The build's film of an episode's row thrown from this page ("-openEpisodes YES", under a pose): the episodes
                // opened as his tap opens them, and the second one brought where a finger can take it. The list is closed
                // when the page opens, so the row was never there to throw (r33: "no card position for pagerow-throw").
                // The build's shot of About ("-pose about"): brought up from under the streams, where a finger scrolls to it.
                .task {
                    guard UserDefaults.standard.string(forKey: "pose") == "about" else { return }
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    withAnimation(.snappy(duration: 0.35)) { sp.scrollTo("about", anchor: .top) }
                }
                .task(id: st.meta == nil) {
                    guard HandLog.on, UserDefaults.standard.bool(forKey: "openEpisodes"), st.meta != nil, !choosingEpisode else { return }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    withAnimation(.snappy(duration: 0.28)) { choosingEpisode = true }
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    // ("-chooseEpisode 4": that one chosen, as a tap on its row does, for the card to be thrown.)
                    let pick = UserDefaults.standard.integer(forKey: "chooseEpisode")
                    if pick > 0 { if let e = st.seasonEpisodes.first(where: { $0.episode == pick }) { HandLog.note("the build chooses S\(e.season) E\(e.episode)"); st.choose(e) }; return }
                    if let e = st.seasonEpisodes.first(where: { $0.episode == 2 }) { sp.scrollTo(e.id, anchor: .center) }
                }
        }
    }
    // Where the rows begin in the page, while the header over them is in its own place.
    private var rowsStart: CGFloat? {
        guard let head = chooserRow.rect, let list = listRoom.rect, head.minY > list.minY + HeldAtTop.top + 1 else { return nil }
        return head.maxY + 8 - list.minY + moves.at
    }
    // Laid out another way, with the list open: where it stood is kept from the scroll that goes, before the new one says a word.
    private func laidOut(_ way: Int) {
        guard moves.way != way else { return }
        if let was = moves.way {
            HandLog.note("the page is laid out anew, \(was) to \(way)\(choosingEpisode ? ", its list open at \(Int(moves.at))" : "")")
            if choosingEpisode, !moves.lost {
                moves.lost = true
                moves.row = moves.start.flatMap { ListPlace.row(at: moves.at, start: $0, held: Self.heldRoom, height: EpisodeFace.height, count: st.seasonEpisodes.count) }
            }
            moves.tall = 0; moves.start = nil
        }
        moves.way = way
    }
    // And put back there, at once: the row that stood under the header, or his own episode if none did.
    private func putBack(_ sp: ScrollViewProxy, _ way: Int) {
        Task { @MainActor in
            let from = Date(), rows = st.seasonEpisodes, all = CGFloat(rows.count) * EpisodeFace.height
            repeat { try? await Task.sleep(nanoseconds: 16_000_000) } while moves.tall < all && from.timeIntervalSinceNow > -1
            // Laid out yet another way meanwhile: that one puts it back.
            guard moves.way == way else { return }
            defer { moves.lost = false; moves.row = nil }
            guard choosingEpisode, moves.touched < from, !rows.isEmpty else { return }
            moves.start = rowsStart
            guard let i = moves.row, let start = moves.start, let room = listRoom.rect?.height else { landOnRows(sp); return }
            let to = ListPlace.offset(row: min(i, rows.count - 1), start: start, held: Self.heldRoom, height: EpisodeFace.height)
            var t = Transaction(), asked = 0; t.disablesAnimations = true
            while choosingEpisode, moves.way == way, moves.touched < from, abs(moves.at - to) > EpisodeFace.height / 2, asked < 15 {
                withTransaction(t) { sp.scrollTo(rows[min(i, rows.count - 1)].id, anchor: UnitPoint(x: 0.5, y: min(0.9, Self.heldRoom / max(1, room - EpisodeFace.height)))) }
                asked += 1
                try? await Task.sleep(nanoseconds: 60_000_000)
            }
            HandLog.note("the list put back on row \(i + 1): asked \(asked) times, wanted \(Int(to)), at \(Int(moves.at))")
        }
    }
    // On whole rows under the held header, as the streams land: his own episode leads and the next stands under it; with room for
    // three, the one before it too. In sight already with the one after it, nothing moves.
    // False: there is nothing to go to, or no need.
    @discardableResult private func landOnRows(_ sp: ScrollViewProxy, moving: Bool = true) -> Bool {
        let rows = st.seasonEpisodes
        guard choosingEpisode, !rows.isEmpty, let page = seen.rect, let head = chooserRow.rect else { return false }
        let i = rows.firstIndex { $0.id == st.episode?.id } ?? 0
        if moving, head.maxY + 8 + EpisodeFace.height * CGFloat(min(i + 2, rows.count)) <= page.maxY { return false }
        let room = max(listRoom.rect?.height ?? 0, page.height), at = Self.heldRoom
        let top = rows[max(0, page.height >= at + EpisodeFace.height * 3 ? i - 1 : i)]
        let go = { sp.scrollTo(top.id, anchor: UnitPoint(x: 0.5, y: min(0.9, at / max(1, room - EpisodeFace.height)))) }
        if moving { withAnimation(.snappy(duration: 0.35)) { go() } } else { var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { go() } }
        return true
    }
    // Where the ticked stream's row is, and what of the page is in sight; kept without drawing anything.
    @State private var tickedRow = FrameBox()
    // The list's own frame, whole (what scrollTo measures in).
    @State private var listRoom = FrameBox()
    @State private var seen = FrameBox()
    // The row that opens and closes the episodes, and the sizes of what comes under it.
    @State private var chooserRow = FrameBox()
    // What the card's pill says for a start that failed, read off the start itself: kept by the page a step later, the pill
    // showed the last failure's word first ("Didn’t start" for 0.15 s before "Can’t reach the TV": gate A on r33).
    static func failWord(_ s: TVModel.Starting?) -> String {
        switch s?.againWhy {
        case nil, TVModel.coveredWord: return "Didn’t start"
        case TVModel.lostWord: return "Didn’t reach the TV"
        // The lip's own reason.
        case let why?: return why
        }
    }
    // MARK: the card
    var art: String { st.item.art }
    // The card's corner, here and in his hand (HandOverlay), so it keeps its shape as it lifts.
    static let cardRadius: CGFloat = 16
    var wideArt: Bool { st.item.isYouTube || st.target.send != nil || st.item.kind == "link" }
    static func cardSize(wide: Bool, mint: Bool, maxH: CGFloat, maxW: CGFloat) -> CGSize {
        let aspect: CGFloat = wide ? 16.0 / 9 : mint ? 1 : 2.0 / 3
        return maxH * aspect > maxW ? CGSize(width: maxW, height: maxW / aspect) : CGSize(width: maxH * aspect, height: maxH)
    }
    func card(maxH: CGFloat, maxW: CGFloat) -> some View {
        let size = Self.cardSize(wide: wideArt, mint: st.target.source == .mint, maxH: maxH, maxW: maxW), w = size.width, h = size.height
        return ZStack(alignment: .bottom) {
            Group {
                if let i = st.target.image { i.resizable().scaledToFill() }
                else if art.isEmpty { CoverFallback(title: st.item.title, tint: Color(hex: 0x3A3152)) }
                else { Art(url: URL(string: art)) { $0.resizable().scaledToFill() } placeholder: { CoverWait() } }
            }
            .frame(width: w, height: h).clipped()
            WhileAway(carry: carry) { away in chip(away) }.padding(10)
        }
        .frame(width: w, height: h)
        .clipShape(RoundedRectangle(cornerRadius: Self.cardRadius, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Self.cardRadius, style: .continuous).strokeBorder(.white.opacity(0.12)) }
        // While its start runs, the light goes round the card's edge, as on everything loading (ruling 9, 11-05; gate A on
        // r2: "Loading…" sat for 7 s with nothing moving).
        // Over the clipped card, not inside its clip: inside, the light's lap changed the clipped picture every frame, so the
        // card and its shadow were drawn offscreen again 60 times a second, and open upright a frame was shown before that
        // pass had drawn, a flat dark block over the poster and the lines round it (gate A on r9, I: flick-upright 32.137 and
        // 33.208, flick-slow 34.857, flick-fail 29.283). The light is a stroke inside the card's own edge, so nothing of it
        // needed the clip.
        .overlay {
            if ringOn { LoadingRing(radius: Self.cardRadius).transition(.opacity) }
        }
        // The light finishes by fading, a beat with the chip's change, not cut on the same frame (gate A on r7, blocker D).
        .animation(.easeOut(duration: 0.35), value: ringOn)
        // The carry is read in a modifier of its own: each frame under his finger redraws the card and nothing else on
        // the page (not the streams, not the episodes).
        .modifier(Carried(carry: carry))
        .offset(y: nudge ? -18 : 0)
        .onGeometryChange(for: CGRect.self) { p in
            // The rest, not where the hand has it.
            p.frame(in: .global)
        } action: { r in if carry.phase == .rest { carry.rest = r } }
        .modifier(CardTouch(carry: carry, down: touchDown, committed: committed, release: release, rested: follow))
        // For the build's films: where the card is, so a real touch can pick it up.
        .shotSpot("card", pose: UserDefaults.standard.string(forKey: "pose") ?? "-")
        .accessibilityElement(children: .combine)
        .accessibilityLabel(st.item.title)
        .accessibilityHint("Flick up to play on the TV")
        .accessibilityAction(named: "Play on the TV") { throwIt(CGSize(width: 0, height: -2000)) }
        .frame(maxWidth: .infinity)
    }
    var ringOn: Bool {
        guard st.sentToken != nil, let s = model.starting, s.token == st.sentToken, s.title == st.cardItem.title, !s.failed, !s.landed else { return false }
        return !playsHere
    }
    // The start going on now, unless it is the one before this page's last throw: that one's failure stays on the lip until the
    // new throw has landed there, and is not this throw's.
    var startNow: TVModel.Starting? { model.starting.flatMap { $0.since >= st.sentAt ? $0 : nil } }
    // On the TV and said to be. The Mac's word on this card's own throw counts from the moment it comes, with the haptic
    // (LandRule); the TV's reading says it from then on.
    // Not while another stream of the film that is on is on its way there from here: that start's words come first.
    var playsHere: Bool {
        // A reading without a season and episode is told by the looked-up series: the page is drawn again as that comes.
        if model.status?.session?.seasonEpisode == nil { _ = listedNow }
        if st.sentToken != nil, model.hasLanded(token: st.sentToken, title: st.cardItem.title, line: ShelfSend.episodeLine(st.cardItem)) { return true }
        if let s = startNow, s.switching, !s.failed, !s.landed, s.title == st.cardItem.title { return false }
        return model.isOnTV(st.cardItem, st.target.source)
    }
    @State private var listedNow = ""
    @State private var nudge = false
    @State private var choosingEpisode = false
    // What's under the episodes' row, faded in once the list over it is gone.
    @State private var underShows = true
    // The closed list, unseen, for the two frames in which the page goes to its top: taken away from under a page scrolled down
    // through it, the page was past its own end, came up empty and settled back with a bounce (folded, 0.25 s).
    @State private var listLeaving = false
    // Whether the page is moving, when a finger was last on it, how high it is, now and without its episodes, and how far down
    // it stands; kept without drawing anything.
    private final class PageMoves { var on = false, touched = Date.distantPast, tall: CGFloat = 0, shut: CGFloat = 0, at: CGFloat = 0, way: Int?, start: CGFloat?, lost = false, row: Int? }
    // Counted up to send the page to its top (ToTop).
    @State private var topAsked = 0
    // The list closes, by a pick or by its own row, and the page goes back to its top in the same move: left where the list had
    // been, it rested part-way down, the show's name cut in half through the whole start. All at once, and what it had pushed
    // down fades in where it stands: slid back up through a season's rows, the row's words left their row and "Streams"
    // crossed its own list for a quarter of a second.
    // `with`: what is chosen, in the same change, so nothing of it animates the move either.
    private func closeEpisodes(with choice: () -> Void = {}) {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { choosingEpisode = false; listLeaving = true; underShows = false; topAsked += 1; choice() }
        Task { @MainActor in try? await Task.sleep(nanoseconds: 35_000_000); listLeaving = false; underShows = true }
    }
    @State private var wore = CardFace()
    // What the card wears: the stream it carries, and where it starts.
    // `away`: the card is out of its place, thrown or lent to a row that is. What it wears stays as it was until it is back, already
    // changed as it fades in: its words, a clock and the light's lap were made in the flight's first turns, behind the thrown
    // card, where nobody sees them (r37's stall stacks: 30 to 187 ms at the take-off in every posture, worst sideways).
    @ViewBuilder func chip(_ gone: Bool) -> some View {
        let _ = st.letGo
        let away = gone || goingOver
        let onTV = away ? wore.onTV : playsHere
        // Held from the throw until the TV shows it or it fails: not dropped back to the stream's chip in the moment between
        // the player answering and the TV's own word (gate on b97a5e7).
        // And through the moment after the start is over and before the TV's status names it (gate on 654ff00: the
        // stream's chip showed for a frame between "Starting…" and "Playing on the TV").
        // Once it has landed and that start is over, the TV's reading alone says what is on.
        let over = model.starting == nil && st.sentToken != nil && model.landedToken == st.sentToken
        let mine = !over && st.sentToken != nil && (startNow.map { !$0.failed && $0.token == st.sentToken && $0.title == st.cardItem.title } ?? (Date().timeIntervalSince(st.sentAt) < 20))
        // And once the TV has said this card's start plays, "Loading…" holds until the TV's reading names it (onTV), for up
        // to 2.5 s after the start has ended, whatever else reads differently meanwhile: the chip went from "Loading…" to
        // nothing, the poster bare for 0.1 s, before "Playing on the TV" (gate A on r26: flick folded 25.635-25.765 s, upright
        // 26.065-26.200 s). Failed or called off, the page lets go of its token (sentToken), and the hold with it.
        let landing = !over && st.sentToken != nil && st.playedAt != nil && model.starting == nil && Date().timeIntervalSince(model.startEndedAt) < 2.5
        let starting = away ? wore.starting : mine || (landing && !onTV)
        let _ = away ? () : wore.keep(onTV: onTV, starting: starting, token: st.sentToken)
        // One chip at a time, the going one and the coming one laid over each other in its place while they change. In a
        // ViewThatFits of a row and a column, the two side by side (each fixed at its own width) no longer fitted the row, so
        // the column took over mid-change: "Loading…" went in one frame and the poster stood bare for 0.1 s before "Playing
        // on the TV" faded in (gate A on r25, regressed: flick folded 27.675-27.757 s, upright 24.265-24.435 s).
        let face = onTV ? "on the TV" : starting ? "starting" : "card"
        ZStack { chips(onTV: onTV, starting: starting, away: away) }
        .lineLimit(1)
        // Every change of which chip it is crossfades in place, whichever value moved and whatever update brought it, an
        // update with its animations turned off included: keyed to onTV alone, "Loading…" went in one frame when the start
        // ended and the poster stood bare until the TV's word came (gate A on r26, flick folded 25.635-25.765 s).
        .transaction(value: face) { t in t.disablesAnimations = false; t.animation = PictureTurn.curve }
        .modifier(QuietForRow(saysHow: face == "card", card: carry))
        // For the build's films: which chip, and why, with the wall clock, in the hand log.
        .onChange(of: face, initial: true) { was, now in
            // The chip turning to "Playing on the TV" from this card's start is the landing he sees: felt with it.
            if was == "starting", now == "on the TV" { model.feelLanding("chip") }
            HandLog.note(String(format: "chip %@ -> %@ at %.3f (onTV %@, start %@, token %@, held %@)", was == now ? "first" : was, now, Date().timeIntervalSince1970,
                                onTV ? "yes" : "no", model.starting.map { $0.played ? "played" : $0.failed ? "failed" : "running" } ?? "none", st.sentToken ?? "none",
                                !mine && landing ? "yes" : "no"))
        }
        // This card's start played on the TV: the time, for the hold above.
        .onChange(of: model.starting?.played == true && model.starting?.token == st.sentToken && model.starting?.title == st.cardItem.title) { _, played in
            if played { st.playedAt = Date() }
        }
    }
    // The start's step on this card: only a start of this title (tokens are positional, s0, s1, so the title is checked
    // too). Once the start is let go and before the TV names the film, "Loading…" stays (never back to "Starting…").
    var startWord: String {
        // The card's first word is "Sending…" (r0: a bare "Starting…" for 0.3 s came first, then "Sending…").
        if let s = model.starting, s.token == st.sentToken, s.title == st.cardItem.title {
            let w = s.played ? "Loading…" : StartingWords.short(s)
            return w == "Starting…" ? "Sending…" : w
        }
        return Date().timeIntervalSince(st.sentAt) > 1 ? "Loading…" : "Sending…"
    }
    // What the card itself says when nothing of it is starting or on: the way to play it, or why it can't yet.
    var cardChip: (word: String, icon: String?)? {
        guard st.ref != nil else { return nil }
        // What the card does, said once on it: the ticked stream row under it already names the stream, and a pill with
        // the stream on the card read as a button that did nothing (designer audit, 12-09).
        if st.stream != nil || (!st.noStreams && !(st.isSeries && st.meta == nil)) { return ("Flick up to play", "arrow.up") }
        // Nor is a TV or Mac out of reach: "No streams" said the add-ons had none, over a list saying why they couldn't be asked.
        if st.noStreams { return st.streamsUnreachable ? nil : ("No streams", nil) }
        // Episodes that didn't come are said once, by the Episodes row under the card with its Try Again: said on the
        // card as well, "Couldn't load" sat over "Couldn't get the episodes" (designer gate on polish-1127).
        if st.isSeries && st.meta == nil { return st.episodesFailed ? nil : ("Finding episodes…", nil) }
        return ("Finding streams…", nil)
    }
    @ViewBuilder func chips(onTV: Bool, starting: Bool, away: Bool) -> some View {
        let token = away ? wore.token : st.sentToken
        // 12-15: the start's own step in place of a bare "Starting…" for its ten seconds (the Remote's words, StartingWords).
        let s = model.starting.flatMap { $0.token == st.sentToken && $0.phase == "player" && !$0.played ? $0 : nil }
        let card = cardChip
        let lit = onTV || starting
        #if os(iOS)
        // One capsule for the card's whole life (gate B on r29b, HOLD): dark "Flick up to play", lit for the start's words,
        // "Playing on the TV" when the TV shows it, and dark again if the start fails or is called off. Its fill turns and
        // its words change inside the same pill (StartChip, on the render server's clock), so two chips never meet: on a
        // failure the lit "Trying the next…" pill stood whole while the dark "Flick up to play" faded in over it, then went in
        // one frame (r29b flick-fail folded 29.483-29.718 s, upright 44.413-44.670 s), the lit chip's removal fade never
        // reaching the UIKit view under it. The start's words are held 1.5 s each to be read; the card's, and "Playing on
        // the TV" (the truth), never are; once that is up the step clock stops (live).
        // Failed, the dark pill says so for 1.5 s before it goes back to the way to play it (gate A on r29, nit): straight
        // back to "Flick up to play" read as if nothing had been tried. From the failure itself (the start still held as
        // failed), then from when the page took it (failedAt).
        // Two words: "Didn't start · flick another" was wider than the folded card (r30 CI flick-fail folded 39.80 s), and the
        // line over the streams already says what the next flick sends.
        // Failing until the page has taken it (its token let go), then from failedAt: the lip goes on saying why for longer than
        // the card needs to.
        let failing = !away && !onTV && !starting && token != nil && (startNow.map { $0.failed && $0.title == st.cardItem.title } ?? false)
        let failWord = failing ? Self.failWord(startNow) : st.failWord
        let failedNow = failing || (!onTV && !starting && Date().timeIntervalSince(st.failedAt) < 1.5)
        let failedSince = Date().timeIntervalSince(st.failedAt) < 1.5 ? st.failedAt : Date()
        HeldWord(word: onTV ? "Playing on the TV" : starting ? startWord : failedNow ? failWord : card?.word ?? "", key: "card \(token ?? "") \(st.cardItem.title)",
                 hold: starting && !onTV ? 1.5 : 0,
                 later: starting && !onTV ? s.map { ($0.phaseAt, 8, "Still loading…") } : failedNow && !failing ? (failedSince, 1.5, card?.word ?? "") : nil,
                 live: (starting && !onTV) || failedNow,
                 follows: starting && !onTV ? token.map { ("lip \($0) \(st.cardItem.title)", st.sentAt) } : nil) { w in
            StartChip(word: w.isEmpty ? nil : w, icon: onTV ? "play.tv.fill" : starting ? "tv" : w == CallOff.word ? "stop.circle" : w == failWord ? "exclamationmark.circle" : card?.icon, lit: lit,
                      still: Date().timeIntervalSince(carry.backAt) < 0.1)
                .accessibilityElement(children: .ignore).accessibilityLabel(w).accessibilityHidden(w.isEmpty)
        }
        .allowsHitTesting(false)
        #else
        if lit {
            HeldWord(word: onTV ? "Playing on the TV" : startWord, key: "card \(st.sentToken ?? "") \(st.cardItem.title)", hold: onTV ? 0 : 1.5,
                     later: onTV ? nil : s.map { ($0.phaseAt, 8, "Still loading…") }, live: !onTV) { w in chipText(w, icon: onTV ? "play.tv.fill" : "tv", lit: true) }
                .transition(.chipTurn)
        } else if let card { chipText(card.word, icon: card.icon, lit: false) }
        #endif
    }
    // Where the flick will start, said under the card with Start over as a real key (12-16 reviews, all three: a "▶ Resume"
    // pill on the card looked like Play and, tapped on the card's foot, silently switched to Start over).
    var resumeWanted: Bool {
        guard let p = st.progress, SpotRule.resumes(p), !(st.isSeries && st.meta == nil) else { return false }
        return !playsHere && !goingOver
    }
    // Drawn where there is a line already, so it comes and goes by its fade alone and nothing on the page moves for it: at the
    // card's foot beside it (open upright), else on the "Streams" line. It had a line of its own over the episodes and the
    // streams, and a film left on the TV pushed every row down as it came (r21, folded 204.25 s).
    func resumeLine(beside: Bool) -> some View {
        let wanted = resumeWanted
        return HStack(spacing: 8) {
            if wanted {
                if !beside { Spacer(minLength: 0) }
                // On the "Streams" line both say it shorter: folded, the long words broke in two and "Resume instead" lost its end.
                WordsInTurn(text: st.startOver ? (beside ? "Plays from the start" : "From the start") : "Resumes" + (st.progress.flatMap(st.resumeClock).map { " at " + $0 } ?? " where you left off"), alignment: beside ? .leading : .trailing) { w in
                    if beside { Text(w).lineLimit(2).minimumScaleFactor(0.85) }
                    else { ViewThatFits(in: .horizontal) { Text(w).lineLimit(1); Text(w).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8) } }
                }
                if beside { Spacer(minLength: 8) }
                Button { model.tick(); withAnimation(.easeOut(duration: 0.2)) { st.startOver.toggle() } } label: {
                    WordsInTurn(text: st.startOver ? (beside ? "Resume instead" : "Resume") : "Start over", alignment: .trailing) {
                        Text($0).font(.body.weight(.semibold)).foregroundStyle(.white).lineLimit(1).fixedSize()
                    }
                        .padding(.horizontal, beside ? 18 : 14).frame(minHeight: 44).contentShape(Capsule())
                }
                // A key that looks like one, in the app's glass: it was a bare word in the page's smallest type.
                .buttonStyle(.plain).glassEffect(.regular.interactive(), in: Capsule())
            }
        }
        .font(.body.weight(.medium)).foregroundStyle(.white.opacity(0.75))
        .transition(.opacity)
        .animation(.easeOut(duration: 0.25), value: wanted)
    }
    func chipText(_ t: String, icon: String?, lit: Bool) -> some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(.system(size: 12, weight: .bold)) }
            Text(t).font(.system(size: 14, weight: .semibold)).monospacedDigit()
        }
        .fixedSize()
        .padding(.horizontal, 10).frame(height: 30)
        .foregroundStyle(lit ? .black : .white)
        .background(lit ? AnyShapeStyle(TVLook.accent) : AnyShapeStyle(.black.opacity(0.62)), in: Capsule())
    }
    func touchDown() {
        // In his hand the card is drawn by the window's layer, over the lip it goes toward, from the first moment: the
        // same carry, so every move, spring and flight below drives it as before.
        if Hand.shared.lifted == nil, carry.rest.width > 4 {
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { Hand.shared.lifted = .init(id: "title:" + st.item.id, art: art, wide: wideArt, rect: carry.rest, carry: carry, radius: Self.cardRadius, title: st.item.title) }
        }
        carry.down()
        FlickAttempt.touched(st.item.title, how: "page")
        let r0 = FlickAttempt.receiptFor(st.ref != nil ? st.cardItem : st.item, st.target.source, wide: wideArt, art: art)
        FlickAttempt.lifted(receipt: r0, lands: st.target.source == .mint ? "mint" : nil)
        FlickMeter.shared.lifted("page", hold: 0)
        // The TV is told the moment he has it: get ready where it can't be seen (a sleeping box is never woken before the
        // release), and resolve what the card carries.
        if let r = st.ref {
            var b: [String: Any] = ["type": r.type, "imdb": r.imdb]
            if let v = st.video, r.type == "series" { b["video"] = v }
            if st.stream != nil { readyTick() } else { Prepare.arm(b) }
            Warm.ask(type: r.type, imdb: r.imdb, video: r.type == "series" ? st.video : nil)
        } else { Prepare.arm() }
    }
    func committed() { readyTick() }
    // The ticked stream readied on the TV (its link resolved there, behind whatever is in front, nothing woken and
    // nothing playing disturbed): when the list lands and the tick is set, each time he moves the tick, at the touch on
    // the card and again over the line. Until 12-23 only over the line, about 0.1 s before a quick flick's send; a
    // readied link plays some 5 s sooner (11-10 measures; his 11-11 "when i start to flick the tv starts the expected
    // work in background", and 12-09 "pre-pick the stream on the title page").
    func readyTick() {
        guard let r = st.ref, let s = st.stream, !st.failed.contains(s.token), !model.isShowingOnTV(st.cardItem, st.target.source) else { return }
        var b: [String: Any] = ["type": r.type, "imdb": r.imdb, "token": s.token]
        if let v = st.video, r.type == "series" { b["video"] = v }
        Prepare.arm(b)
    }
    func release(_ v: DragGesture.Value) {
        guard carry.phase == .held else { return }
        let vel = Carry.released(v.velocity)
        if carry.judge(vel) == .thrown { throwIt(vel); return }
        let d = v.translation
        // A tap: the card hops up, with a tick, saying the way to play it is up (12-16 first-time user review: a tap gave
        // nothing at all). It plays nothing (only a flick plays).
        if abs(d.width) < 8, abs(d.height) < 8 {
            Haptic.fire(.tick)
            withAnimation(.spring(response: 0.16, dampingFraction: 0.6)) { nudge = true }
            Task { @MainActor in try? await Task.sleep(nanoseconds: 170_000_000); withAnimation(.spring(response: 0.38, dampingFraction: 0.55)) { nudge = false } }
        }
        FlickMeter.shared.released("back", speed: Double(hypot(vel.width, vel.height)), hand: carry.rest)
        FlickAttempt.released(abs(d.width) < 8 && abs(d.height) < 8 ? "tap" : "back", v: vel)
        // Swiped sideways below the line: the next or previous episode becomes the card.
        if st.isSeries, abs(d.width) > 90, abs(d.width) > abs(d.height) * 1.3, let e = st.episode, let all = st.meta?.episodes {
            let to = d.width < 0 ? NextUp.after(e, in: all) : NextUp.before(e, in: all)
            if let to { Haptic.fire(.tick); if choosingEpisode { closeEpisodes { st.choose(to) } } else { st.choose(to) } }
        }
        carry.springHome(vel)
    }
    func throwIt(_ v: CGSize) {
        let m = model
        st.threwCard()
        var send: (@MainActor () -> Void)?
        if st.ref != nil {
            // On the TV already, and no other stream chosen: put back with a tick and the lip's word for it, as a shelf's card
            // is. It flew, the release was felt, the lip said "Sending…", and nothing was sent (gate B on r34, H5).
            if model.isPlayingOnTV(st.cardItem, .stremio), !(st.stream.map { model.isOtherStream(st.cardItem, $0, picked: st.tickedByHand, among: st.streams) } ?? false) {
                HandLog.note("thrown, already on the TV: put back, nothing sent")
                FlickMeter.shared.released("already", speed: Double(hypot(v.width, v.height)), hand: carry.rest)
                FlickAttempt.released("already", v: v)
                carry.springHome(v)
                Haptic.fire(.tick)
                Hand.shared.sayAlready()
                return
            }
            if let s = st.stream {
                st.sentToken = s.token; st.sentAt = Date(); st.playedAt = nil
                let item = st.cardItem, list = st.streams, avoid = st.failed, over = st.startOver, picked = st.tickedByHand
                send = { Thrower.sendStream(m, item: item, stream: s, list: list, velocity: v, avoid: avoid, startOver: over, picked: picked) }
            } else if st.noStreams || (st.isSeries && st.meta == nil && st.episodesFailed) {
                FlickAttempt.released("refused", v: v)
                carry.springHome(v)
                st.say(st.noStreams ? (st.streamsUnreachable ? TVModel.unreachedWord : "No streams to play") : "Couldn’t get the episodes")
                return
            } else {
                // Thrown before the list came: it goes now and the Mac picks the stream (the last used, else the best),
                // rather than the card bouncing back with "Still finding streams". A show whose episodes haven't come goes
                // at its next episode, found on the way.
                let item = st.isSeries && st.meta == nil ? st.item : st.cardItem
                st.sentToken = ""; st.sentAt = Date(); st.playedAt = nil
                send = { Thrower.sendBest(m, item: item, velocity: v) }
            }
        } else {
            let target = st.target
            send = { Thrower.sendPlain(m, target: target) }
        }
        let tint = ImageStore.shared.cachedBand(URL(string: art))
        let title = st.item.title
        // The send leaves now, in the touch-up (rework spec 1202, B-02); what its start shows waits for the landing
        // (TVModel.takeOff), so the flight is still the only thing drawn (tv-pass-1122: sent with its redraw, the flight
        // froze mid-air).
        FlickMeter.shared.released("thrown", speed: Double(hypot(v.width, v.height)), hand: carry.rest)
        FlickAttempt.lastV = v
        let plan = carry.flightPlan(v)
        FlickAttempt.lastFlight = plan.off
        FlickAttempt.released("thrown", v: v)
        m.takeOff(flight: plan.dur)
        send?()
        FlickClock.current.mark("sent-in-release")
        // The build's called-off start ("-callOffAfter <s>", under a pose only): what pulling the lip down does, that long
        // after the throw, so the card's chip going back to dark is filmed (gate B on r29b, evidence owed).
        let off = UserDefaults.standard.double(forKey: "callOffAfter")
        if off > 0, HandLog.on {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(off * 1_000_000_000))
                guard m.starting != nil else { HandLog.note("call off (build): nothing starting"); return }
                HandLog.note(String(format: "start called off (build, as the lip pulled down) at %.3f", Date().timeIntervalSince1970))
                m.stopStart()
            }
        }
        // The flight is drawn by the window's own layer (HandOverlay): inside the navigation stack the card was cut off at
        // the page's top edge, under the lip. The window's carry takes over exactly where his finger left it.
        if Hand.shared.lifted == nil, carry.rest.width > 4 {
            let hand = Hand.shared.liftCarry
            hand.adopt(carry)
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) {
                Hand.shared.lifted = .init(id: "title:" + st.item.id, art: art, wide: wideArt, rect: carry.rest, radius: Self.cardRadius, title: st.item.title)
                carry.hideForFlight()
            }
            // On the next turn, once the window's layer has drawn the card where his finger left it: flown in the same turn
            // it had nothing on screen to move, and "landed" at once (CI 72b8e2e: gone 0 ms after the release).
            Task { @MainActor in
                hand.fly(v, leaving: { carry.reappear(after: 0) }) {
                    Hand.shared.land(title: title, art: art, tint: tint)
                    withAnimation(.easeOut(duration: 0.3)) { Hand.shared.lifted = nil }
                    carry.reappear()
                    m.touchedDown()
                    FlickMeter.shared.landed()
                }
            }
            return
        }
        let held = carry
        carry.fly(v, leaving: { held.comeHome() }) {
            Hand.shared.land(title: title, art: st.item.art, tint: tint)
            // Back to the page once its fade into the lip is done.
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 150_000_000)
                if Hand.shared.lifted?.carry === held { var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { Hand.shared.lifted = nil } }
            }
            carry.reappear()
            m.touchedDown()
            FlickMeter.shared.landed()
        }
    }
    // MARK: the words
    var facts: String {
        var parts: [String] = []
        let n = st.seasons.filter { $0 > 0 }.count
        if st.isSeries, n > 0 { parts.append(n == 1 ? "1 season" : "\(n) seasons") }
        let sub = st.line
        if !sub.isEmpty, !st.isSeries { parts.append(sub) }
        return parts.joined(separator: " · ")
    }
    var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            // The title, its line and the description follow his text size, as the card's pill, "Resumes at" and the lip
            // already did: at large text they alone stayed small (r37, flick-covered-big). Their sizes at the ordinary
            // setting are what they were (28, 17).
            Text(st.item.title).font(.title.weight(.bold)).lineLimit(2).minimumScaleFactor(0.8)
            // A note (a start that failed, nothing to play) takes this line's own place for a while, over it, so nothing on
            // the page moves (12-16 reviews: the note under the card pushed "Streams" down 17 pt and back up 6 s later).
            // Never beside a film that is starting or on: what it says is of a throw that is over.
            let n = playsHere || (st.sentToken != nil && model.starting?.failed != true) ? nil : st.note.flatMap { Date().timeIntervalSince($0.at) < Self.noteFor ? $0 : nil }
            Group {
                if let e = st.episode, st.isSeries {
                    let _ = PicLog.once("title page \(st.target.id)", "title page says S\(e.season) E\(e.episode)")
                    Text("S\(e.season) E\(e.episode)" + (Wording.episodeName(e.name, number: e.episode).map { " · " + $0 } ?? ""))
                        .font(.body.weight(.medium)).foregroundStyle(.white.opacity(0.75)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(facts.isEmpty ? " " : facts).font(.body.weight(.medium)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
            }
            // The line is gone before the note comes, and the note before the line is back, all off one number: faded through each
            // other they were printed over one another for a tenth of a second (gate A on r34, 6: flick-lost-folded 42.368 s).
            .modifier(HalfFade(p: n == nil ? 1 : 0))
            // The header's whole width for the note (pre-gate on r1: overlaid on "85 min left" alone it was cut to "That one di…"),
            // and two lines' height, always: cut to one, the words lost were the ones that say what to do ("…then flick
            // aga…", gate A on r33). Kept under one line of words too, so nothing moves as a note comes or goes.
            .modifier(NoteRoom())
            .overlay(alignment: .topLeading) {
                Text(n?.text ?? lastNote).font(.subheadline.weight(.semibold)).foregroundStyle(TVLook.away)
                    .lineLimit(3).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .modifier(HalfFade(p: n == nil ? 0 : 1))
                    .accessibilityHidden(n == nil)
            }
            .animation(PictureTurn.curve, value: n == nil)
            .onChange(of: n?.text) { _, t in if let t { lastNote = t } }
            .task(id: st.note?.at) {
                guard let at = st.note?.at else { return }
                try? await Task.sleep(nanoseconds: UInt64(max(0, Self.noteFor - Date().timeIntervalSince(at)) * 1_000_000_000))
                if !Task.isCancelled, st.note?.at == at { st.note = nil }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The note follows his text size up to the largest of the ordinary ones; the page's own words are fixed sizes, and
        // past that a sentence of it would push the card off a folded page.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
    static let noteFor: TimeInterval = 10
    // The note's words while it goes.
    @State private var lastNote = ""
    // The place under the title: never less than two lines of the note at his text size.
    private struct NoteRoom: ViewModifier {
        @ScaledMetric(relativeTo: .subheadline) private var room: CGFloat = 40
        func body(content: Content) -> some View { content.frame(maxWidth: .infinity, minHeight: room, alignment: .topLeading) }
    }
    // The TV gone on to its next episode by itself: a show's page nobody has chosen on goes with it, but never under his
    // hand. With the card in it, the next flick would have sent another episode than the one he picked up; with the list of
    // episodes open, it jumped to the TV's season and closed as he read it.
    // Nor under a finger moving the page: a long drag had its episode and its streams exchanged as they went by.
    var following: Bool { FollowRule.may(listOpen: choosingEpisode, held: carry.phase != .rest, moving: moves.on) }
    @State private var moves = PageMoves()
    func follow() {
        st.sawOnTV(model)
        guard following else { return }
        if let l = Hand.shared.lifted, l.carry !== carry { return }
        st.followTV(model)
    }
    // What the page says it is about: the episode the card carries, in that episode's own words, and the show's only when
    // it has none; a film's own (Richard, 2026-11-05: "make the description an episode description unless not
    // available". The page gave the show's under every episode).
    var aboutWords: String? {
        if st.isSeries, let o = st.episode?.overview, !o.isEmpty { return o }
        if let a = st.about ?? st.item.about, !a.isEmpty { return a }
        return nil
    }
    // `beside`: the page shows About and "Resumes at" beside the card (open upright): never the same words twice.
    @ViewBuilder func details(beside: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // A show: which episode the card carries, and the way to another, first under the card (12-16 reviews: the
            // episodes sat under the whole stream list, and nothing said the card's episode could change). It opens the
            // seasons and episodes in place; a pick closes it.
            // Its place is there from the first frame while the episodes come, the row waiting dimmed, so "Episodes ·
            // Finding episodes…" is never swapped for this row and "Streams" in front of him (gate A on r7, open-show).
            let episodesOut = st.isSeries && st.meta == nil && st.episodesFailed
            if st.isSeries, !episodesOut {
                episodeChooser.padding(.bottom, 18)
                    .opacity(st.meta == nil ? 0.45 : 1).allowsHitTesting(st.meta != nil)
                    .animation(.easeOut(duration: 0.25), value: st.meta == nil)
            }
            Group {
                if st.ref != nil {
                    // A show whose episodes didn't come shows that here, under its right name: "Streams" over "Couldn't get
                    // the episodes" read wrong (later list 11-26).
                    // Beside it, where the flick starts (resumeLine): the line is as high with it as without, its words where
                    // every other heading has them.
                    if beside { SectionTitle(episodesOut ? "Episodes" : "Streams") }
                    else {
                        HStack(spacing: 8) {
                            Text(episodesOut ? "Episodes" : "Streams").font(.system(size: 22, weight: .bold)).fixedSize().accessibilityAddTraits(.isHeader)
                            resumeLine(beside: false).frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .frame(minHeight: 44).padding(.top, st.isSeries ? -9 : 0).padding(.bottom, 3)
                    }
                    // The list comes in where it stands (Arrives): it took the waiting line's place whole, in one frame, a
                    // moment after the page's slide (stab films: open-show upright 12.68-12.72 s, folded 13.57-13.62 s, flat
                    // 20.365-20.395 s).
                    Group { streamList }.animation(Arrives.fade, value: st.streams.isEmpty)
                }

                if !beside, let a = aboutWords {
                    SectionTitle("About").padding(.top, 24).id("about")
                    Group { Blurb(text: a).id(a).transition(Arrives.transition) }.animation(Arrives.fade, value: a)
                }
            }
            // The fade alone is animated, never the places of what fades.
            .animation(underShows ? Arrives.fade : nil) { $0.opacity(underShows ? 1 : 0) }
            // Room under a season's last episodes for them to come up to the top like any other.
            if choosingEpisode || listLeaving { Color.clear.frame(height: 160) }
        }
    }
    // MARK: streams
    @ViewBuilder var streamList: some View {
        if st.streams.isEmpty {
            HStack(spacing: 10) {
                // A show whose episodes didn't come is the same kind of trouble as a film's streams that didn't: said, with
                // Try Again, never "Choose an episode" over an empty page.
                let noEpisodes = st.isSeries && st.episodesFailed && st.meta == nil
                let failed = (st.noStreams && !st.finding) || noEpisodes
                if st.finding || st.findingEpisodes || (!st.noStreams && !noEpisodes && (st.video != nil || (st.isSeries && st.meta == nil))) { ProgressView().controlSize(.small) }
                else if failed { Image(systemName: (noEpisodes ? !st.episodesEmpty : st.streamsUnreachable) ? "wifi.exclamationmark" : "tray").foregroundStyle(.secondary) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(noEpisodes ? (st.episodesEmpty ? "No episodes found" : "Couldn’t get the episodes")
                         : st.finding ? "Finding streams…" : st.noStreams ? (st.streamsUnreachable ? "Couldn’t get streams" : "No streams found")
                         : st.isSeries && st.meta == nil ? "Finding episodes…" : st.video == nil ? "Choose an episode" : "Finding streams…")
                        .font(.system(size: 17, weight: failed ? .semibold : .regular)).foregroundStyle(failed ? .primary : .secondary)
                    if failed {
                        Text(noEpisodes ? (st.episodesEmpty ? "No episodes are listed for this show." : TVModel.unreachedWord)
                             : st.streamsUnreachable ? TVModel.unreachedWord : "None of your add-ons has this one.").font(.system(size: 15)).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if failed {
                    Button("Try Again") { model.tick(); Task { if noEpisodes { await st.loadEpisodes(model) } else { await st.findStreams(again: true) } } }
                        .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(.white)
                }
            }
            // While finding, the place of three rows is held, so what's under doesn't jump when they come (12-16 review).
            // As many as this title had last time (four the first time), so About under it doesn't move when they come
            // (gate A on r7: "Finding streams…" held three rows and the list pushed About down).
            .frame(minHeight: waitingForList ? Self.listHeight(StreamCache.keptCount(st.ref?.imdb ?? "")) : StreamRow.height, alignment: .topLeading)
            .transition(.identity)
        } else {
            let all = st.streams
            let shown = st.showsAllStreams ? all : Array(all.prefix(5))
            VStack(spacing: 8) {
                ForEach(shown) { s in
                    let usedLast = all.first { PlayedStream.file(st.playedKey) == $0.description } == s
                    let twin = all.filter { StreamWords.chip($0) == StreamWords.chip(s) }.count > 1 ? (all.firstIndex(of: s) ?? 0) + 1 : nil
                    let tick = {
                        Haptic.fire(.tick)
                        var t = Transaction(); t.disablesAnimations = true
                        withTransaction(t) { st.chosen = s.token }
                    }
                    OneTick(key: "stream:" + s.token, chosen: s.token == st.chosen) { on in
                        StreamRow(stream: s, chosen: on, failed: st.failed.contains(s.token), usedLast: usedLast, twin: twin) {
                            // The tap iOS reports with the release of a held row is that release.
                            guard Date().timeIntervalSince(ShelfHand.shared.handledAt) >= 0.35 else { return }
                            tick()
                        }
                    }
                    // The row itself can be thrown (his 12-03 flow: "press a show and a stream if prompted and flick it to my
                    // tv"; gate 12-23, fix 8): held 0.2 s it lifts as it is, and a throw sends this stream, ticked. Held and
                    // let go where it was is a tap on it.
                    .liftable(st.cardItem, .stremio, wide: true, quickUp: false, key: "stream:" + s.token,
                              face: AnyView(StreamRow(stream: s, chosen: true, failed: false, usedLast: usedLast, twin: twin) {}), radius: 14,
                              tvWide: wideArt, tvArt: art,
                              becomes: { .init(art: art, size: carry.rest.size, radius: Self.cardRadius) },
                              alreadyOn: { model.isPlayingOnTV(st.cardItem, .stremio) && !model.isOtherStream(st.cardItem, s, picked: true, among: st.streams) }, onTap: tick) { v in
                        // The row goes up as the card: the card's place on the page is empty until it has gone.
                        // The tick moves to this row then too: set in the release, the whole list was drawn again in the flight's
                        // first frames (r37 sideways: 98 ms). While it flies no row is ticked (OneTick).
                        carry.lend(for: FlickAttempt.lastHome) {
                            var t = Transaction(); t.disablesAnimations = true
                            withTransaction(t) { st.chosen = s.token }
                        }
                        st.threwCard()
                        st.sentToken = s.token; st.sentAt = Date(); st.playedAt = nil
                        Thrower.sendStream(model, item: st.cardItem, stream: s, list: st.streams, velocity: v, avoid: st.failed.subtracting([s.token]), startOver: st.startOver, picked: true)
                    }
                    .background { if s.token == st.chosen { Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { tickedRow.rect = $0 } } }
                    // For the build's page films: where the second stream is, so a finger can pick it, then flick the card.
                    .shotSpot(s == shown.dropFirst().first ? "stream" : "", pose: UserDefaults.standard.string(forKey: "pose") ?? "-")
                }
                if all.count > 5 && !st.showsAllStreams {
                    Button { model.tick(); withAnimation(.easeOut(duration: 0.2)) { st.showsAllStreams = true } } label: {
                        Text("\(all.count - 5) more").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).frame(height: 48).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .transition(Arrives.transition)
        }
    }
    // Still finding the list (or the episodes it comes after).
    var waitingForList: Bool { st.finding || st.findingEpisodes || (st.isSeries && st.meta == nil && !st.episodesFailed) || (st.video != nil && !st.noStreams) }
    // The list's height for this many streams: up to five rows, and the "N more" key past five.
    static func listHeight(_ n: Int) -> CGFloat {
        let rows = CGFloat(min(max(n, 1), 5))
        return StreamRow.height * rows + 8 * (rows - 1) + (n > 5 ? 8 + 48 : 0)
    }
    // MARK: episodes
    // The way to the episodes, and, open, the list's own header: the seasons and the close key in the same row, held at the top
    // while the rows go under it. Seasons and closer were rows of the list and scrolled away with it.
    @ViewBuilder var episodeChooser: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                if choosingEpisode {
                    HStack(spacing: 4) {
                        SeasonPivot(seasons: st.seasons, selected: seasonShown, size: 20).modifier(SeasonSwipeRows(seasons: st.seasons, season: seasonShown, header: true))
                        Button(role: .close) { model.tick(); closeEpisodes() } label: { Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).frame(width: 44, height: 44).contentShape(Rectangle()) }
                            .buttonStyle(.plain).accessibilityLabel("Close episodes")
                    }
                    .padding(.leading, 14).padding(.trailing, 6)
                } else {
                    Button { model.tick(); withAnimation(.snappy(duration: 0.28)) { choosingEpisode = true } } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "list.bullet").font(.system(size: 15, weight: .semibold)).foregroundStyle(TVLook.accent).frame(width: 22)
                            // The episode itself is named under the title already: this row is the way to another one (pre-gate on r1:
                            // "EPISODE · S2 E3" repeated the line above it).
                            Text("Episodes").font(.system(size: 17, weight: .semibold)).lineLimit(1)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.down").font(.system(size: 14, weight: .semibold)).foregroundStyle(TVLook.accent)
                        }
                        .padding(.horizontal, 14).frame(maxHeight: .infinity).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows the seasons and episodes")
                }
            }
            // The words change at once: faded, the two were printed over each other as the list opened.
            .transaction { $0.animation = nil }
            .frame(height: Self.chooserHeight)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { chooserRow.rect = $0 }
            // Held under the list's soft edge while its rows are in sight, and off with the last of them.
            .modifier(HeldAtTop(on: choosingEpisode, length: CGFloat(st.seasonEpisodes.count) * EpisodeFace.height + 8))
            .zIndex(1)
            if choosingEpisode || listLeaving {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(st.seasonEpisodes) { e in episodeRow(e).modifier(UnderHeld(on: choosingEpisode)) }
                }
                .modifier(SeasonSwipeRows(seasons: st.seasons, season: seasonShown))
                .opacity(choosingEpisode ? 1 : 0).allowsHitTesting(choosingEpisode).accessibilityHidden(!choosingEpisode)
                // A fade in its place: slid in from above, a season's height of rows crossed the words over it.
                .transition(.opacity)
            }
        }
    }
    static let chooserHeight: CGFloat = 56
    // Where the right pane's words begin open flat: past the hinge, which is the screen's middle, by FoldSplit's gutter and a
    // page's margin.
    #if os(iOS)
    static var pastFold: CGFloat { UIScreen.main.bounds.width / 2 + 24 + 20 }
    #else
    static var pastFold: CGFloat { 0 }
    #endif
    // Where a row rests under the held header.
    static let heldRoom: CGFloat = HeldAtTop.top + chooserHeight + 8
    private var seasonShown: Binding<Int> { Binding(get: { st.season }, set: { st.season = $0 }) }
    // The header of the episodes, held at the scroll view's top. Moved as it is drawn, so nothing is laid out as he scrolls.
    private struct HeldAtTop: ViewModifier {
        static let top: CGFloat = 8
        let on: Bool
        let length: CGFloat
        func body(content: Content) -> some View {
            content.visualEffect { [on, length] c, g in
                c.offset(y: on ? min(length, max(0, 8 - g.frame(in: .scrollView(axis: .vertical)).minY)) : 0)
            }
        }
    }
    // A row on its way under it fades out before it gets there: no second pane of glass over the rows.
    private struct UnderHeld: ViewModifier {
        let on: Bool
        func body(content: Content) -> some View {
            content.visualEffect { [on] c, g in
                c.opacity(on ? Double(min(1, max(0, (g.frame(in: .scrollView(axis: .vertical)).minY - 30) / 42))) : 1)
            }
        }
    }
    // Where he is in the show: the episode on the TV, else Continue watching's, by the rule the Remote's episodes go by.
    var whereHeIs: (episode: StremioEpisode, progress: Double)? {
        guard let r = st.ref, let m = st.meta else { return nil }
        if let e = TitleState.episodeOnTV(item: st.item, meta: m, model: model) {
            let s = model.status?.session
            return (e, s.flatMap { s in s.duration.map { $0 > 0 ? (s.position ?? 0) / $0 : 0 } } ?? 0)
        }
        guard let row = BrowseStore.shared(.stremio).rows.first(where: { $0.title == "Continue watching" })?.items.first(where: { $0.stremioRef?.imdb == r.imdb }),
              let v = row.stremioRef?.video, let e = m.episodes.first(where: { $0.id == v }) else { return nil }
        return (e, row.progress ?? 0)
    }
    func episodeRow(_ e: StremioEpisode) -> some View {
        let on = e.id == st.episode?.id
        let r = st.ref!
        let item = MediaItem(title: st.item.title, subtitle: "S\(e.season) E\(e.episode)", art: e.thumb.isEmpty ? st.item.art : e.thumb, id: NextUp.link(r.imdb, e.id), kind: "series")
        let playing = model.isOn(imdb: r.imdb, title: st.item.title, episode: e.id)
        // The tap iOS reports with the release of a held still is that release (the lift's own onTap chose it already).
        // The one the card already has, tapped: the list closes on it too.
        let pick = { Haptic.fire(.tick); closeEpisodes { if !on { st.choose(e) } } }
        let at = whereHeIs
        let seen = WatchedMarks.shared.seen(e)
        return Button { guard !SeasonSwipe.shared.justPulled, Date().timeIntervalSince(ShelfHand.shared.handledAt) >= 0.35 else { return }; pick() } label: {
            EpisodeFace(episode: e, showArt: st.item.art, hand: item.id, on: on, label: playing ? "Playing" : nil, seen: seen,
                        // How far into it he is, as the Remote's episodes show it.
                        progress: at.flatMap { $0.episode == e ? $0.progress : nil }, minutes: e.runtime, about: e.overview)
            // The whole row is the place to hold, as in the Remote's panel (gate 12-23, fix 8: it lifted only by its
            // still; "its not useful when so small and FLICKING OMG", 11-14). Its still is what lifts. Held and
            // let go where it was is a tap on this row: the card becomes this episode, on this page.
            .modifier(EpisodeFlick(item: item, still: item.art, width: EpisodeFace.still, lead: EpisodeFace.inset, top: EpisodeFace.inset,
                                   onThrow: { st.threwRow(e); Thrower.sendBest(model, item: item, velocity: FlickAttempt.lastV) }, onTap: pick))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -10)
        // For the build's film of this row thrown by itself: where the second episode's row is.
        .shotSpot(e.episode == 2 ? "pagerow" : "", pose: "realseries")
    }
}

// Where the hand has the card: its lift, size, tilt and place, all from the one Carry.
// The card's words and light as they were when it left its place.
@MainActor final class CardFace {
    private(set) var onTV = false, starting = false, token: String?
    func keep(onTV: Bool, starting: Bool, token: String?) { self.onTV = onTV; self.starting = starting; self.token = token }
}
// Told only when the card leaves its place and when it is back, so neither draws the page.
struct WhileAway<Content: View>: View {
    let carry: Carry
    @ViewBuilder let content: (Bool) -> Content
    var body: some View { content(carry.away) }
}
// His finger on the card. A view of its own: the touch beginning, crossing the line and ending are its state, not the page's,
// which was drawn whole (its streams, its episodes, both sides of it sideways) for each of them.
private struct CardTouch: ViewModifier {
    let carry: Carry
    let down: () -> Void
    let committed: () -> Void
    let release: (DragGesture.Value) -> Void
    let rested: () -> Void
    @GestureState private var touching = false
    @State private var once = Once()
    @MainActor final class Once { var committed = false }
    func body(content: Content) -> some View {
        content
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { v in
                if carry.phase != .held {
                    guard carry.phase == .rest else { return }
                    once.committed = false
                    down()
                }
                carry.move(v.translation, velocity: v.velocity, finger: v.location)
                if Hand.shared.committed, !once.committed { once.committed = true; committed() }
            }
            .onEnded { v in release(v) })
        // A touch the system took away (the Home swipe, a call, Control Center) never reaches onEnded: the card stayed in
        // the hand and the held status poll with it, so the app stopped following the TV (11-25 debug). A beat after the
        // touch is gone, a card still held goes home; a real release has moved it on by then.
        .onChange(of: touching) { _, now in
            guard !now else { return }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 120_000_000)
                if !touching, carry.phase == .held { HandLog.note("touch cancelled: home"); FlickAttempt.released("cancelled", v: .zero); carry.springHome(.zero) }
            }
        }
        // Home again (let go below the line, or the touch taken away): the page draws it again, where it already is.
        .onChange(of: carry.phase) { _, p in
            guard p == .rest else { return }
            if Hand.shared.lifted?.carry === carry { var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { Hand.shared.lifted = nil } }
            rested()
        }
    }
}
struct Carried: ViewModifier {
    let carry: Carry
    func body(content: Content) -> some View {
        let held = carry.phase == .held
        content
            // The shadow is the card's shape's, drawn under it, not the card's own pixels': a shadow of the content was an
            // offscreen pass over the whole card each time anything on it changed (the chip's words, the light's lap), and one
            // such pass shown before it was drawn was the dark block over the poster (gate A on r9, I). The shape never
            // changes, so its shadow is drawn once.
            .background {
                RoundedRectangle(cornerRadius: TitlePage.cardRadius, style: .continuous).fill(Color.black)
                    .shadow(color: .black.opacity(held ? 0.55 : 0.35), radius: held ? 26 : 16, y: held ? 16 : 8)
            }
            // Coming back in its place while the thrown one still flies in the window's layer (Carry.comeHome): drawn at
            // rest, settling from 0.97 as it fades in, whatever the flight's values are doing.
            .scaleEffect(carry.homeIn.map { 0.97 + 0.03 * $0 } ?? carry.scale)
            .rotationEffect(.degrees(carry.homeIn == nil ? carry.tilt : 0))
            .offset(carry.homeIn == nil ? carry.offset : .zero)
            // Drawn by the window's layer while it's there (TitlePage.touchDown): here it waits unseen.
            .opacity(carry.homeIn ?? (Hand.shared.lifted?.carry === carry ? 0 : carry.opacity))
    }
}

// One tick on the page: in his hand a row is the choice, so while it is held or in the air the row chosen before it has
// none; put back, the tick is where it was. Read here, so a lift redraws these few rows and not the page.
struct OneTick<Row: View>: View {
    let key: String
    let chosen: Bool
    @ViewBuilder let row: (Bool) -> Row
    var body: some View {
        let held = Hand.shared.row
        row(chosen && (held == nil || held == key))
    }
}
// "Flick up to play" gone from the card at the lift of a row under it, and back only if the row is put back: thrown, the
// card leaves with the row (Carry.lend) and has the start's words when it is back. What the TV is doing (a start's words,
// "Playing on the TV") stays: it is as true with a row in the hand.
private struct QuietForRow: ViewModifier {
    let saysHow: Bool
    let card: Carry
    func body(content: Content) -> some View {
        let quiet = Hand.shared.row != nil && (saysHow || card.phase == .gone)
        content.opacity(quiet ? 0 : 1).animation(.easeOut(duration: 0.12), value: quiet)
    }
}

// The quality and size, plus languages where there's a choice. Never where it came from.
enum StreamWords {
    static func quality(_ s: StremioStream) -> String {
        var q = s.quality ?? s.name
        if q.isEmpty { q = "Stream" }
        if let h = s.hdr, !h.isEmpty, !q.contains(h) { q += " " + h }
        return q
    }
    static func chip(_ s: StremioStream) -> String { ([quality(s)] + (s.size.map { [$0] } ?? [])).joined(separator: " · ") }
    static func line(_ s: StremioStream) -> String {
        var parts: [String] = []
        if let z = s.size { parts.append(z) }
        if let l = s.lang, !l.isEmpty, l.contains(",") || l.contains("/") || l.lowercased().contains("multi") { parts.append(l.lowercased().contains("multi") ? "Several languages" : l) }
        if s.dubbed == true { parts.append("Dubbed") }
        return parts.joined(separator: " · ")
    }
}
struct StreamRow: View {
    static let height: CGFloat = 60
    let stream: StremioStream
    let chosen: Bool
    let failed: Bool
    let usedLast: Bool
    var twin: Int? = nil
    let action: () -> Void
    // "Used last time" as it stood when the row came on screen: the stream he has just flicked becomes the last used one
    // while its row is still in view, and its line dropped out and came back with the words added, one more change after
    // the landing (gate A on r20, note: flick 27.060-27.215 s). The next time the list is shown, it says so.
    @State private var usedLastAtFirst: Bool?
    var body: some View {
        let usedLast = usedLastAtFirst ?? usedLast
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: chosen ? "checkmark.circle.fill" : "circle").font(.system(size: 22))
                    .foregroundStyle(chosen ? TVLook.accent : .white.opacity(0.35)).opacity(failed ? 0.55 : 1)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(StreamWords.quality(stream)).font(.system(size: 17, weight: .bold)).foregroundStyle(failed ? TVLook.grey : .white)
                        if let twin { Text("#\(twin)").font(.system(size: 13, weight: .semibold)).foregroundStyle(TVLook.grey) }
                    }
                    let l = failed ? "Didn’t start" : [StreamWords.line(stream), usedLast ? "Used last time" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !l.isEmpty { Text(l).font(.system(size: 15)).foregroundStyle(failed ? TVLook.away : TVLook.grey).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(height: Self.height)
            .background(.white.opacity(chosen ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay { if chosen { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(TVLook.accent.opacity(0.7), lineWidth: 1.5) } }
            .contentShape(Rectangle())
            // A stream that didn't start steps back by its ring and its name going grey; what it has to say ("Didn’t
            // start") stays at full strength. The whole row at 55 % put those words at 2.3 to 1 (r37, flick-fail).
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .onAppear { if usedLastAtFirst == nil { usedLastAtFirst = self.usedLast } }
    }
}

// What comes to a title's page after the page itself (the streams, the episode's own words): faded in where it stands, a
// quarter of a second, evenly. What it replaces goes at once, so two texts never stand in one place at part strength,
// and nothing is moved to make the change.
enum Arrives {
    static let fade = Animation.linear(duration: 0.25)
    static let transition = AnyTransition.asymmetric(insertion: .opacity.animation(fade), removal: .identity)
}

// The page put at its top, at once, each time `ask` changes. Its place is kept here, so a scroll never redraws the page.
struct ToTop: ViewModifier {
    let ask: Int
    @State private var place = ScrollPosition()
    func body(content: Content) -> some View {
        content.scrollPosition($place).onChange(of: ask) { _, _ in
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { place.scrollTo(edge: .top) }
        }
    }
}

// Two full lines, and "More" to read the rest in place.
struct Blurb: View {
    let text: String
    private func words(_ t: String) -> some View {
        Text(t).font(.body).foregroundStyle(.white.opacity(0.82)).fixedSize(horizontal: false, vertical: true)
    }
    // The text cut after each whole word, longest first, each ending in the dots: from about as much as the lines could
    // ever hold (some 90 letters a line at the page's widest) down to its first words.
    static func cuts(_ text: String, lines: Int) -> [String] {
        let most = lines * 90
        var out: [String] = []
        var end = text.endIndex
        if text.count > most { end = text.index(text.startIndex, offsetBy: most) }
        while let space = text[..<end].lastIndex(where: { $0 == " " || $0 == "\n" }) {
            let head = text[..<space].trimmingCharacters(in: CharacterSet(charactersIn: " \n.,;:–—-"))
            if !head.isEmpty, out.last != head + "…" { out.append(head + "…") }
            end = space
            if out.count >= 140 { break }
        }
        return out
    }
    // How many lines it shows closed: two under the streams, more beside the card, where it has the room.
    var lines = 2
    @State private var all = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if all {
                words(text)
            } else {
                // Closed, it ends on a whole word: the system cuts a last line wherever the room ends ("The descri…", r37).
                // The room is the same lines of the same words, unseen; over it, the longest run of whole words that fits it.
                words(text).lineLimit(lines).hidden().accessibilityHidden(true)
                    .overlay(alignment: .topLeading) {
                        ViewThatFits(in: .vertical) {
                            words(text)
                            ForEach(Self.cuts(text, lines: lines), id: \.self) { words($0) }
                        }
                    }
            }
            if !all && text.count > (lines == 2 ? 90 : lines * 38) {
                Button { withAnimation(.easeOut(duration: 0.2)) { all = true } } label: {
                    Text("More").font(.body.weight(.semibold)).foregroundStyle(.white).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        // With his text size, as far as the title beside it goes.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        // The build's shot of About ("-pose about"): opened in its place, as his tap on More opens it.
        .task {
            guard UserDefaults.standard.string(forKey: "pose") == "about" else { return }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            withAnimation(.easeOut(duration: 0.2)) { all = true }
        }
    }
}

// The top of a list that scrolls under something that stays (the card, the lip): once scrolled, its rows go out softly
// over their last points there, not cut flat through their words (r35, flick-fail-upright: "1080p" cut in half at the
// card's foot). At rest at its top nothing is faded, so the first heading stands at full strength. The same kind of mask
// as every tab's own top (TopFade), on this list's own top edge; it reaches past the list's frame below and at the sides,
// where the rows run on under the tab bar and the side bar. Its own state, so crossing the top redraws nothing of the page.
struct SoftTop: ViewModifier {
    // How far down the soft edge reaches.
    static let reach: CGFloat = 18
    @State private var scrolled = false
    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 2 } action: { _, s in scrolled = s }
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(scrolled ? 0 : 1), .black], startPoint: .top, endPoint: .bottom).frame(height: Self.reach)
                        .animation(.easeOut(duration: 0.15), value: scrolled)
                    Color.black.padding(.bottom, -600)
                }
                .padding(.horizontal, -200)
            }
    }
}

// One heading style for every section: 22 pt bold, 24 pt above (given by the caller), 12 pt below.
struct SectionTitle: View {
    let title: String
    init(_ t: String) { title = t }
    var body: some View {
        Text(title).font(.system(size: 22, weight: .bold)).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 12)
            .accessibilityAddTraits(.isHeader)
    }
}

// The page's ground: the poster's own colour, darkened, never a black void.
struct TitleGround: View {
    let art: String
    // How strongly the cover's blur is drawn: all of its 45 % for a dark cover, less for a light one, by the cover's own
    // brightness, so the stream rows' second lines and "Didn’t start" can be read over it (r37: 4.1 and 2.3 to 1 over a
    // pale cover). Known with the cover, which the card he opened the page from has already shown; a cover measured only
    // after the page is up eases to it.
    @State private var measured: Double?
    private var strength: Double { ImageStore.shared.strength(URL(string: art), weight: Soft.groundOpacity, cap: Soft.ground) ?? measured ?? 1 }
    // The plain top colour the wash starts from.
    static let base = Color(hex: 0x0E0B16)
    // One wash for the whole screen, laid out from the screen's top to its foot wherever it is drawn: behind the lip (the
    // tab's PageGround) and as the pushed page's own ground (its navigation container). Drawn from its own frame, the
    // page's copy began at the stack's top, under the lip, at 146 pt, while the tab drew the plain base behind the lip: a
    // flat strip from 421 to 436 px, then a step to the wash at 439 (gate A on r8, F: the same pixels as r7, because the
    // round 8 change moved a frame edge the container clips anyway). Both copies now place the same picture at the same
    // screen rows, so where the page's copy starts there is nothing to see.
    var body: some View {
        GeometryReader { g in
            let f = g.frame(in: .global)
            wash.frame(width: g.size.width, height: max(Self.screenHeight, f.maxY))
                .offset(y: -f.minY)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.25), value: measured)
        .task(id: art) {
            guard let u = URL(string: art), ImageStore.shared.strength(u, weight: Soft.groundOpacity, cap: Soft.ground) == nil else { return }
            _ = await ImageStore.shared.band(u)
            measured = ImageStore.shared.strength(u, weight: Soft.groundOpacity, cap: Soft.ground)
        }
    }
    static var screenHeight: CGFloat {
        #if os(iOS)
        return UIScreen.main.bounds.height
        #else
        return 0
        #endif
    }
    var wash: some View {
        ZStack {
            Self.base
            Art(url: URL(string: art)) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                .blur(radius: 60).opacity(Soft.groundOpacity * strength).clipped()
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.28)], startPoint: .top, endPoint: .bottom))
            LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .top, endPoint: .bottom)
        }
    }
}


#if os(iOS)
// The title page card's one capsule (gate B on r29b): dark with "Flick up to play" (or why it can't play yet), lit for the
// start's words, lit with "Playing on the TV", dark again on a failure or a call-off, and gone (faded) when the card has
// nothing to say. Never two pills: a change of words fades the old icon and words out over the first 45 % of the turn's
// curve and the new in from that same 0.45, one threshold, never both and never neither (gate A on r29), the pill whole at its new width by 0.5 (widening; narrowing waits for the old words to
// go), and a change of lit turns the fill's colour in the same pill on the same curve (the card's easeInOut, 0.35 s). All
// of it is handed to the render server as explicit animations, so a main thread stuck at the landing (the film starting,
// the Remote turning) can't turn it into a one-frame swap (gate B on r28: upright 31.210-31.245 s, late frames of 76-101
// ms from the landing on). Its words follow Dynamic Type. Never touched: the card's own drag takes every touch through it.
struct StartChip: UIViewRepresentable {
    let word: String?
    let icon: String?
    let lit: Bool
    // The card just back in its place, still unseen: its words are there as it fades in, not turning on it.
    var still = false
    func makeUIView(context: Context) -> StartChipView {
        let v = StartChipView()
        v.show(word, icon: icon, lit: lit, animated: false)
        return v
    }
    func updateUIView(_ v: StartChipView, context: Context) { v.show(word, icon: icon, lit: lit, animated: !still) }
    // As wide as it's offered (the card's foot), the pill centred in it: the room never changes with the words, so nothing
    // SwiftUI lays out or eases moves the pill; only the pill's own width turns. An unbounded offer counts as none (gate B on r29b: never an infinite width).
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: StartChipView, context: Context) -> CGSize? {
        let offered = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 0
        // Never wider than offered: the words are made to fit it (StartChipFace), so the view's width is always the room there is.
        return CGSize(width: offered > 0 ? offered : uiView.target.width, height: uiView.target.height)
    }
}
final class StartChipView: UIView {
    // The pill, and over it a plain (square-cornered) clip the same size that holds the words: a wider old line never shows
    // past the pill's ends while the pill narrows, with no rounded mask to draw offscreen.
    private let pill = UIView()
    private let clip = UIView()
    private var face: StartChipFace?
    private var going: [StartChipFace] = []
    private var shown = ""
    private var last: (word: String?, icon: String?, lit: Bool)?
    private var fittedTo: CGFloat = 0
    private var empty = true
    private(set) var target = CGSize(width: 60, height: 30)
    static let turn: Double = 0.35
    static let litFill = UIColor(TVLook.accent)
    static let darkFill = UIColor.black.withAlphaComponent(0.62)
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        pill.layer.cornerCurve = .circular
        pill.layer.opacity = 0
        clip.clipsToBounds = true
        addSubview(pill)
        addSubview(clip)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    override func layoutSubviews() {
        super.layoutSubviews()
        // Centred where SwiftUI lays the chip; only the position, never the size, which the turn moves by itself.
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let mid = CGPoint(x: bounds.midX, y: bounds.midY)
        pill.layer.position = mid
        clip.layer.position = mid
        CATransaction.commit()
        // The room known only now (first laid out after its words were set), or changed by a turn or fold: the same words, fitted.
        if let last, abs(bounds.width - fittedTo) > 0.5, bounds.width > 40 {
            fittedTo = bounds.width
            if last.word != nil, target.width > bounds.width + 0.5 || (face?.fit ?? 1) < 1 { shown = ""; show(last.word, icon: last.icon, lit: last.lit, animated: false) }
        }
    }
    // The pill's rect about its own centre, so a change of width grows or shrinks it evenly both ways and the words, set at
    // the centre, never move.
    private static func rect(_ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: -w / 2, y: -h / 2, width: w, height: h) }
    func show(_ word: String?, icon: String?, lit: Bool, animated: Bool) {
        let size = traitCollection.preferredContentSizeCategory.rawValue
        let k = "\(lit)|\(icon ?? "")|\(word ?? "")|\(size)"
        guard k != shown else { return }
        shown = k
        last = (word, icon, lit)
        let wasHidden = empty
        let fill = (lit ? Self.litFill : Self.darkFill).cgColor
        let fromFill = pill.layer.presentation()?.backgroundColor ?? pill.layer.backgroundColor ?? fill
        let fromOpacity = pill.layer.presentation()?.opacity ?? pill.layer.opacity
        let from = pill.layer.presentation()?.bounds ?? pill.layer.bounds
        let old = face
        // Never wider than the card's foot it sits on (r30 CI flick-fail folded 39.80 s: longer words ran under the card's
        // edge, cut mid-word), and never cut: wider words are set a little smaller. Cut to 20 pt less than a foot already inset
        // by the card, "Flick up to play" ended in "…" folded and sideways (gate A on r31, 4).
        let room = bounds.width > 40 ? bounds.width : .greatestFiniteMagnitude
        let new = word.map { StartChipFace(word: $0, icon: icon, lit: lit, traits: traitCollection, maxWidth: room) }
        empty = new == nil
        if let new { target = CGSize(width: new.bounds.width + 20 * new.scale, height: new.bounds.height) }
        let to = Self.rect(target.width, target.height)
        let animate = animated && !(wasHidden && empty)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if let new { new.center = .zero; clip.addSubview(new) }
        face = new
        pill.layer.bounds = to
        clip.layer.bounds = to
        pill.layer.cornerRadius = target.height / 2
        pill.layer.backgroundColor = fill
        pill.layer.opacity = empty ? 0 : 1
        if animate {
            // The width: from where it is now, unless the pill is coming in from nothing (then it comes in at its size).
            if !wasHidden, from.width > 0, !empty {
                let grows = to.width >= from.width
                for l in [pill.layer, clip.layer] {
                    l.add(Self.keyed("bounds", { p in
                        let q = CGFloat(grows ? min(1, p / 0.5) : max(0, (p - 0.45) / 0.55))
                        return NSValue(cgRect: Self.rect(from.width + (to.width - from.width) * q, from.height + (to.height - from.height) * q))
                    }), forKey: "startChip.width")
                }
            }
            // The fill's colour, turned in place on the same curve (dark to lit, lit to dark).
            if let a = UIColor(cgColor: fromFill).rgba, let b = UIColor(cgColor: fill).rgba, a != b {
                pill.layer.add(Self.keyed("backgroundColor", { p in
                    let q = CGFloat(p)
                    return UIColor(red: a.0 + (b.0 - a.0) * q, green: a.1 + (b.1 - a.1) * q, blue: a.2 + (b.2 - a.2) * q, alpha: a.3 + (b.3 - a.3) * q).cgColor
                }), forKey: "startChip.fill")
            }
            // The pill itself only fades when it comes or goes as a whole (nothing to say, or something again).
            if wasHidden != empty {
                let o0 = Double(fromOpacity), o1: Double = empty ? 0 : 1
                pill.layer.add(Self.fade { p in o0 + (o1 - o0) * p }, forKey: "startChip.opacity")
            }
            // The going words, and any still going from a change before, out from wherever they are now.
            if let old { going.append(old) }
            for g in going {
                let at = Double(g.layer.presentation()?.opacity ?? g.layer.opacity)
                g.layer.opacity = 0
                g.layer.add(Self.fade { p in at * max(0, 1 - p / 0.45) }, forKey: "startChip.fade")
            }
            if let new {
                new.layer.opacity = 1
                new.layer.add(Self.fade { p in min(1, max(0, (p - 0.45) / 0.55)) }, forKey: "startChip.fade")
            }
            let gone = going
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.turn + 0.05) { [weak self] in
                guard let self else { return }
                for g in gone where g !== self.face { g.removeFromSuperview() }
                self.going.removeAll { g in gone.contains { $0 === g } }
            }
        } else {
            old?.removeFromSuperview()
            for g in going { g.removeFromSuperview() }
            going = []
            new?.layer.opacity = 1
        }
        CATransaction.commit()
    }
    // An opacity moved by the turn's own curve (easeInOut, 0.42 0 0.58 1), sampled into keyframes at linear time, so each
    // threshold (0.45, 0.5) is a point on the same eased progress.
    private static func fade(_ f: (Double) -> Double) -> CAKeyframeAnimation {
        keyed("opacity") { p in NSNumber(value: Float(f(p))) }
    }
    // Any value moved by the turn's eased progress, sampled at linear time.
    private static func keyed(_ path: String, _ f: (Double) -> Any) -> CAKeyframeAnimation {
        let n = 24
        let a = CAKeyframeAnimation(keyPath: path)
        a.values = (0...n).map { f(eased(Double($0) / Double(n))) }
        a.keyTimes = (0...n).map { NSNumber(value: Double($0) / Double(n)) }
        a.calculationMode = .linear
        a.duration = turn
        return a
    }
    // The cubic bezier (0.42, 0, 0.58, 1) at time t: its x solved by Newton's method, then its y.
    static func eased(_ t: Double) -> Double {
        let x1 = 0.42, x2 = 0.58, y1 = 0.0, y2 = 1.0
        func bez(_ s: Double, _ a: Double, _ b: Double) -> Double { 3 * a * s * (1 - s) * (1 - s) + 3 * b * s * s * (1 - s) + s * s * s }
        func dbez(_ s: Double, _ a: Double, _ b: Double) -> Double { 3 * a * (1 - s) * (1 - s) + 6 * (b - a) * s * (1 - s) + 3 * (1 - b) * s * s }
        var s = t
        for _ in 0..<8 {
            let d = dbez(s, x1, x2)
            if abs(d) < 1e-6 { break }
            s -= (bez(s, x1, x2) - t) / d
            s = min(1, max(0, s))
        }
        return bez(s, y1, y2)
    }
}
private extension UIColor {
    var rgba: (CGFloat, CGFloat, CGFloat, CGFloat)? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        return getRed(&r, green: &g, blue: &b, alpha: &a) ? (r, g, b, a) : nil
    }
}
// One line on the capsule: its icon and words, as the plain chip draws them (a 12 pt bold symbol, 14 pt semibold words, 5 pt
// between, 30 pt tall at the default size), black on the lit pill and white on the dark one, all scaled with Dynamic Type.
final class StartChipFace: UIView {
    let scale: CGFloat
    // How much smaller than its own size it is set, to be whole in the room there is (1: none).
    let fit: CGFloat
    init(word: String, icon: String?, lit: Bool, traits: UITraitCollection, maxWidth: CGFloat = .greatestFiniteMagnitude) {
        let metrics = UIFontMetrics(forTextStyle: .subheadline)
        var k = metrics.scaledValue(for: 1, compatibleWith: traits)
        let full = metrics.scaledFont(for: UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold), compatibleWith: traits)
        func wide(_ f: CGFloat) -> CGFloat {
            let t = (word as NSString).size(withAttributes: [.font: full.withSize(full.pointSize * f)]).width
            let i = icon.flatMap { UIImage(systemName: $0, withConfiguration: UIImage.SymbolConfiguration(pointSize: 12 * k * f, weight: .bold)) }.map { ceil($0.size.width + 5 * k * f) } ?? 0
            return ceil(t) + i + 20 * k * f + 2
        }
        var f: CGFloat = 1
        while f > 0.5, wide(f) > maxWidth { f -= 0.04 }
        fit = f
        k *= f
        scale = k
        let ink: UIColor = lit ? .black : .white
        let label = UILabel()
        label.text = word
        label.font = full.withSize(full.pointSize * f)
        label.textColor = ink
        label.lineBreakMode = .byTruncatingTail
        label.sizeToFit()
        var image: UIImageView?
        if let icon {
            let i = UIImageView(image: UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 12 * k, weight: .bold)))
            i.tintColor = ink
            i.sizeToFit()
            image = i
        }
        let lead = image.map { ceil($0.bounds.width + 5 * k) } ?? 0
        let pad = 20 * k
        if lead + label.bounds.width + pad > maxWidth { label.frame.size.width = max(20, floor(maxWidth - pad - lead)) }
        // An even width, so centred on the pill its words sit on whole points.
        var w = ceil(lead + label.bounds.width)
        if Int(w) % 2 == 1 { w += 1 }
        var h = max(30 * min(1, f + 0.1), ceil(label.bounds.height + 12 * k))
        if Int(h) % 2 == 1 { h += 1 }
        super.init(frame: CGRect(x: 0, y: 0, width: w, height: h))
        isUserInteractionEnabled = false
        if let image {
            image.frame.origin = CGPoint(x: 0, y: ((h - image.bounds.height) / 2).rounded())
            addSubview(image)
        }
        label.frame.origin = CGPoint(x: lead, y: ((h - label.bounds.height) / 2).rounded())
        addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
#endif
