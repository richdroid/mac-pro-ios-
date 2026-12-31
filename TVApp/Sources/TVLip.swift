import SwiftUI

// The lip (brief 3.2, Richard 2026-11-20): the TV, as a strip of glass along the top of every tab and every page opened
// from one, in every posture. It says what the TV is doing now in his words, it is where a thrown card goes, and it has
// the TV's play key, so pause is one tap from anywhere. Everything it says is read from the one model every tab reads, so
// no two places can disagree about what is on.

// What the TV is doing, worked out once, for the lip, the Remote's heading and the Music tab's line.
struct TVNow: Equatable {
    enum Kind: Equatable { case starting, video, music, home, asleep, away, unknown }
    var kind: Kind
    var title: String
    var line: String?
    var art: String?
    // Whether it plays, when there is something to play or pause.
    var playing: Bool?

    @MainActor static func read(_ model: TVModel) -> TVNow {
        if let st = model.starting, !st.played {
            if st.failed { return TVNow(kind: .starting, title: st.title, line: st.note ?? "Didn’t start", art: st.art, playing: nil) }
            return TVNow(kind: .starting, title: st.title, line: st.note ?? startLine(st, model), art: st.art, playing: nil)
        }
        // The Mac has said that this throw plays, and the TV's reading hasn't the name yet: it plays, by its own name, from
        // the moment the landing is felt (LandRule), and never by what the reading still says was on before.
        if let st = model.starting, st.landed, !st.failed {
            // Its own line from here on, the one the reading will have: "Playing" stood for 0.4 s, too short to be read. A film
            // has none, and keeps its last step until its time is there.
            return TVNow(kind: .video, title: st.title, line: st.line ?? "Loading…", art: st.art, playing: true)
        }
        // The player has answered and the TV hasn't said so yet: still starting, never "Home" for a moment in between
        // (gate on b97a5e7).
        if let st = model.starting, st.played, !st.failed, !(model.videoIsCurrent && !(model.status?.session?.showName.isEmpty ?? true)), !model.musicIsCurrent {
            // "Loading…", the start's last word, held until the TV names it (12-15: "Starting…" here was a step back).
            return TVNow(kind: .starting, title: st.title, line: "Loading…", art: st.art, playing: nil)
        }
        return standing(model)
    }
    // What the TV has on, a throw on its way apart.
    @MainActor static func standing(_ model: TVModel) -> TVNow {
        // Out of reach: what was on as it went, and that it can't be reached, whichever way that was found out. No key: none would land.
        if TVModel.tvOut(model) {
            guard var was = model.outNow else { return TVNow(kind: .away, title: TVModel.unreachedWord, line: nil, art: nil, playing: nil) }
            was.line = TVModel.unreachedWord; was.playing = nil
            return was
        }
        guard let s = model.status else { return TVNow(kind: .unknown, title: "TV", line: nil, art: nil, playing: nil) }
        // What the phone last knew stands until a reading says otherwise: never "Connecting…" over a known state (9.7).
        // Its play key waits for a fresh reading, as the Remote's does, so the two never disagree (gate 3, folded rfilm).
        // Power pressed by the Remote's name: what was asked for, until the TV agrees (TVModel.powerAsk).
        if let p = model.powerAsk, let w = p.words { return TVNow(kind: p.want == .here ? .away : .home, title: w, line: nil, art: nil, playing: nil) }
        // One black TV, one name and one glyph, whichever way it went black (the box asleep, or the television off over
        // HDMI-CEC): "Asleep", as the Remote and Status say it (TVShared's Away.line; gate on eb040c7: "Off" here).
        if s.screen == "asleep" { return TVNow(kind: .asleep, title: "Asleep", line: nil, art: nil, playing: nil) }
        if !model.staleStatus, let a = s.away {
            if a == .off { return TVNow(kind: .asleep, title: a.line, line: nil, art: nil, playing: nil) }
            return TVNow(kind: .away, title: a.line, line: nil, art: nil, playing: nil)
        }
        if s.comingOn { return TVNow(kind: .home, title: "Waking the TV…", line: nil, art: nil, playing: nil) }
        // Opened on Music before the TV's first answer: the kept song, as the tab under it shows it (gate A on r7: the lip
        // named the film the kept status had while Music waited and a song played).
        if model.keptSongFirst, let m = model.keptSong {
            return TVNow(kind: .music, title: m.title, line: m.artist, art: m.art, playing: nil)
        }
        if model.videoIsCurrent, let p = s.session, !p.showName.isEmpty {
            return TVNow(kind: .video, title: p.showName, line: p.seasonEpisode.map { "S\($0.season) E\($0.episode)" } ?? p.channel,
                         art: cover(p, model), playing: model.staleStatus ? nil : model.videoPlaying)
        }
        // Opening on a kept song that was on, before the TV's first answer: its name and artist over its kept cover, as a
        // kept episode has its words, never the cover under a blank home face (gate A on r18, note 5). The picture shows the
        // cover on the same terms (MirrorView.film).
        if model.staleStatus, model.starting == nil, !model.videoIsCurrent, let m = model.nowMusic, !m.title.isEmpty, m.playing || s.app == "com.codex.musicwebtv" {
            return TVNow(kind: .music, title: m.title, line: m.artist, art: m.art, playing: nil)
        }
        if let m = model.nowMusic, !m.title.isEmpty, model.songOnFace {
            return TVNow(kind: .music, title: m.title, line: m.artist, art: m.art, playing: model.songPlaying(m))
        }
        if s.screen == "screensaver" { return TVNow(kind: .home, title: "Screensaver", line: nil, art: nil, playing: nil) }
        let found = s.apps?.first { $0.pkg == s.app }
        // The app in front with its own icon, not a generic TV glyph beside its name (12-16 designer review).
        let icon = found.flatMap { $0.hasIcon ? model.url("/api/tv/icon?pkg=\($0.pkg)&v=2")?.absoluteString : nil }
        return TVNow(kind: .home, title: found?.name ?? "Home", line: nil, art: icon, playing: nil)
    }
    // The film's or the show's own cover whenever one is known, by the same steps as the Remote's picture: the reading's own,
    // then the episode's still or the show's poster from the show's lookup; the app's banner only when there is none
    // (Richard: "Should be cover of movie"; r37: Stremio's logo beside "Sample Series · S1 E2" while the Remote under it
    // showed the episode).
    @MainActor static func cover(_ s: TVStatus.Session, _ model: TVModel) -> String? {
        // Thrown from here: the picture it was sent under, for as long as that very episode is on. It changed as the TV named it.
        if let t = model.thrownArt, TVStatus.Session.sameName(t.title, s.showName), t.line == s.seasonEpisode.map({ "S\($0.season) E\($0.episode)" }) { return t.art }
        if let p = model.poster(for: s) { return p }
        if s.pkg == "com.stremio.one", let u = MirrorView.showPicture(s, NextUp.shared.series) { return u }
        return model.picture(for: s)
    }
    // Said from the start itself, ahead of the TV's reading: the reading in hand is of what was on before.
    @MainActor static func heard(_ model: TVModel) -> Bool { model.starting.map { $0.landed && !$0.failed } ?? false }
    @MainActor static func startLine(_ st: TVModel.Starting, _ model: TVModel) -> String {
        let waited = Date().timeIntervalSince(st.since)
        if model.status?.screen == "asleep" || model.status?.comingOn == true { return "Waking the TV…" }
        if !model.reachable || (st.phase == nil && waited > 2) { return "Reaching the TV…" }
        // 12-15: the Mac's own steps, as the Remote says them (StartingWords): from Watch or Search the lip said "Starting…"
        // for the whole of Stremio's ten seconds, which read as nothing happening.
        if st.phase != nil { return StartingWords.short(st) }
        // 12-16 (first-time user review): "Starting…" before "Sending…" read backwards; the first word is "Sending…".
        return "Sending…"
    }
}

struct Lip: View {
    @Environment(TVModel.self) private var model
    @Environment(\.pagePush) private var pagePush
    @Environment(\.paneLayout) private var panes
    // With the tabs down the side the gear is the system's bar item in the strip (Page); the lip keeps it open upright.
    @Environment(\.tabsSide) private var stripSide
    // The tab it sits on: only the one showing says where the lip is.
    let tab: Int
    // Out of sight above the page while Search is typed in (StepAside): where it rests stays where it was last seen.
    var aside = false
    // The Remote's own: on a title's page opened from it. Everything a lip does on any page, and a tap on it goes back to the Remote.
    var page = false
    static let height: CGFloat = 56
    @State private var pull: CGFloat = 0
    @State private var place = FrameBox()
    @State private var behind = 0
    // The card's own moment on the lip. Playing already (a throw of what the TV had ready lands within a second), it gives way,
    // and it is over with its start: a film that came on inside it went from "Playing" back to "Sending…" for 1.6 s (r35's
    // shelf-pausedfront).
    @MainActor static func landed(_ model: TVModel) -> (title: String, art: String, tint: Color?, at: Date)? {
        guard !TVNow.heard(model), let l = Hand.shared.landed, l.at > model.startEndedAt else { return nil }
        return l
    }
    var body: some View {
        let _ = Timing.body("lip")
        let now = TVNow.read(model)
        let heard = TVNow.heard(model)
        let landed = Self.landed(model)
        // Drawn again because the line under the title found this drawing behind the model (LipLine).
        let _ = behind
        HStack(spacing: 12) {
            // Music on goes to Music's player, anything else to the Remote (12-16: the Music tab is back).
            Button { open(now) } label: {
                HStack(spacing: 12) {
                    picture(landed?.art ?? now.art, kind: now.kind)
                    // One set of words at a time, changed in place: crossfaded, "Heat" was drawn over "Home" and
                    // "Starting…" over "…the stream" for 0.2 s (gate on 339958b). While a start is under way its own title
                    // and line (the model's) are the words; the landing only gives the picture.
                    let starting = now.kind == .starting
                    // A short note ("The TV didn’t get that") takes the words' place for its few seconds: beside the lip's keys, never
                    // over a key or a tab (gate A on r31, 1). The words go and come back by the turn, out then in.
                    ZStack(alignment: .leading) {
                    if let note = model.toast {
                        Text(note).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.8)
                            .fixedSize(horizontal: false, vertical: true).id(note).transition(.wordsTurn)
                    } else if now.kind == .music, landed == nil, !TVModel.tvOut(model) {
                        // A song's name and artist, turned as one with its cover, the Music page's and the wall: the cover changed two frames
                        // before the names, and the two names printed over each other (gate A on r31, 3).
                        TurnInPlace(id: now.title + "\u{1}" + (now.line ?? ""), alignment: .leading) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(now.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                                if let l = now.line, !l.isEmpty { Text(l).font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.7)).lineLimit(1) }
                            }
                        }
                        .skipDim()
                        .transition(.wordsTurn)
                    } else {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(starting ? now.title : landed?.title ?? now.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                            .foregroundStyle(now.kind == .asleep ? .white.opacity(0.6) : .white)
                        // The Mac out of reach (after its 25 s grace) is said here, in the lip's own line, calmly: never a pill
                        // over the page's title, never cut in (gate on 339958b).
                        if Hand.shared.already != nil, landed == nil, !starting {
                            Text("Already on the TV").font(.system(size: 14, weight: .medium)).foregroundStyle(TVLook.accent).lineLimit(1)
                                .transition(.barTurn)
                        }
                        else if now.line == TVModel.unreachedWord, landed == nil, !starting {
                            Text(TVModel.unreachedWord).font(.system(size: 14, weight: .medium)).foregroundStyle(TVLook.away).lineLimit(1)
                                .transition(.barTurn)
                        }
                        // One view for every one of these words, whose words alone change: a start's steps, "Playing" as it lands,
                        // the time left. As three views in turn, the lip stayed on "Playing" for good after 4 landings of 14, the
                        // start long let go and the TV read every few seconds (gate A on r34).
                        else if now.kind == .video || landed != nil || now.line?.isEmpty == false {
                            let failed = model.starting?.failed == true
                            LipLine(drawn: now, showing: model.tab == tab) { behind += 1 }
                                .foregroundStyle(failed ? TVLook.away : starting || landed != nil ? TVLook.accent : .white.opacity(0.7))
                                // Beside its key the reason is made to fit, never cut.
                                .lineLimit(1).minimumScaleFactor(failed ? 0.75 : 1)
                                .transition(.barTurn)
                        }
                    }
                    // And for a moment after the start is let go, so the clock replaces "Loading…" as a cut, never drawn
                    // over its fading words (gates on 7893778).
                    .transaction { if starting || landed != nil || model.starting != nil || Date().timeIntervalSince(model.startEndedAt) < 1 { $0.animation = nil } }
                    .animation(.easeOut(duration: 0.3), value: TVModel.tvOut(model))
                    .transition(.wordsTurn)
                    }
                    }
                    .animation(PictureTurn.curve, value: model.toast)
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("TV: \(now.title)" + (now.line.map { ", \($0)" } ?? "") + (model.toast.map { ". \($0)" } ?? ""))
            .accessibilityHint("Opens the remote")
            // While it says Starting…, pulling down on it calls the start off (brief 3.4). The pull is the whole of that touch: the
            // key under it was pressed by the same finger, the Remote opened over the start called off, and open flat it opened
            // first, the pull was lost and the film played (r22, three postures). A thumb that only rolled is still a press.
            .highPriorityGesture(DragGesture(minimumDistance: 12, coordinateSpace: .global).onChanged { v in
                pull = max(0, min(28, v.translation.height * 0.5))
            }.onEnded { v in
                switch LipPull.of(v.translation) {
                case .callOff:
                    Haptic.fire(.tick); HandLog.note("lip pulled: start called off")
                    // As holding the play key does it: the TV told to stop what it was bringing up, then the start dropped.
                    model.stopStart()
                case .press: open(now)
                case .nothing: break
                }
                letGo()
            }, including: now.kind == .starting ? .all : .subviews)
            // The start over with the finger still on it: nothing to pull at any more.
            .onChange(of: now.kind) { _, k in if k != .starting, pull > 0 { letGo() } }
            trailing(now)
        }
        // A failure's words, picture and key come and go in one step: as it cleared, the lip said "Home" beside the film's
        // picture and a fading "Try again" (gate A on r34, open: shelf-lost-late-upright 55.685 s).
        .transaction(value: model.starting?.failed == true) { $0.animation = nil }
        .padding(.leading, 8).padding(.trailing, 6)
        .frame(height: Self.height)
        .background { LipGlass() }
        .offset(y: pull)
        // On the page's own left edge (20 pt, 34 open flat where the left pane's content starts), not 12 pt in (gate on
        // 4f36e1e).
        .padding(.leading, panes ? 34 : 20).padding(.trailing, 12).padding(.top, 2).padding(.bottom, 6)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { r in
            guard !aside else { return }
            place.rect = r
            guard model.tab == tab, r.width > 40 else { return }
            Hand.shared.lipFrame = r
        }
        .onChange(of: model.tab, initial: true) { _, t in
            pull = 0
            if t == tab, let r = place.rect, r.width > 40 { Hand.shared.lipFrame = r }
        }
    }
    private func open(_ now: TVNow) {
        let to = now.kind == .music ? 2 : 0
        if model.tab != to { model.tick(); model.tab = to } else if page { model.tick(); pagePush.pop() }
    }
    private func letGo() { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { pull = 0 } }
    @ViewBuilder func picture(_ art: String?, kind: TVNow.Kind) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Group {
            if kind == .music, let a = art, !a.isEmpty, let u = URL(string: a) {
                TurnCover(url: u, blank: .white.opacity(0.08))
            } else if let a = art, !a.isEmpty, let u = URL(string: a) {
                Art(url: u) { $0.resizable().scaledToFill() } placeholder: { Color.white.opacity(0.08) }
            } else {
                ZStack {
                    Color.white.opacity(0.08)
                    Image(systemName: kind == .asleep ? "tv.slash" : "tv").font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white.opacity(kind == .asleep ? 0.5 : 0.85))
                }
            }
        }
        .frame(width: 64, height: 40).clipShape(shape)
    }
    @ViewBuilder func trailing(_ now: TVNow) -> some View {
        // On the Remote the big key in the pad's ring wakes it; the lip's own would be a second way on one screen.
        // A start that failed has its way on here, on every tab and every page: on Watch and on the title's page the words
        // stood with nothing to press, the key being the Remote's alone (gate B on r33, N8). The Remote has its own, under
        // its picture.
        if let st = model.starting, st.failed {
            if tab != 0 || page {
                Button { model.tick(); if st.againWhy != nil { model.tryAgain() } else { model.chooseAnother() } } label: {
                    Text(st.againWhy != nil ? "Try again" : "Choose another").font(.system(size: 15, weight: .semibold)).foregroundStyle(.black).lineLimit(1).fixedSize()
                        .padding(.horizontal, 12).frame(height: 34).background(TVLook.accent, in: Capsule())
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // For the build's films: where it is, so a real finger presses it.
                .shotSpot("again", pose: UserDefaults.standard.string(forKey: "pose") ?? "-")
            }
        } else if now.kind == .asleep {
            if tab != 0 || page, !TVModel.tvOut(model) { LipKey(icon: "power", label: "Wake the TV") { model.pressPower(.on, felt: true) } }
        // On Music with a song, the player under it has the one pause (gate B on r2: two pause keys 300 pt apart).
        } else if now.playing != nil, !(tab == 2 && now.kind == .music) {
            let shown = model.shownPlaying(now.playing)
            LipKey(icon: shown == true ? "pause.fill" : "play.fill", label: shown == true ? "Pause" : "Play") { model.togglePlay(shown: shown) }
                .overlay { ZStack { if model.playAsked != nil { LoadingRing(radius: 18).frame(width: 36, height: 36).transition(.opacity) } }.animation(.easeOut(duration: 0.15), value: model.playAsked != nil).allowsHitTesting(false) }
        }
        if !stripSide { LipKey(icon: "gearshape", label: "Settings") { pagePush.push(SettingsRoute.root) } }
    }
}

// A key on the lip: 44 pt to the finger, plain on the lip's own glass.
private struct LipKey: View {
    @Environment(TVModel.self) private var model
    let icon: String
    let label: String
    let action: () -> Void
    var body: some View {
        Button { model.tick(); action() } label: {
            Image(systemName: icon).font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }
}

// The lip's second line: what a start or a landing says, each step held long enough to be read, else the TV's own line: the
// episode and where it is, counted on between readings while it plays ("S9 E12 · 41 min left"). Its own small view, so a
// tick redraws these few letters and nothing else.
// It reads the model itself, twice a second, on a beat of its own: handed its words by the lip and ticked by a TimelineView, it
// stood on "Playing" for good in 14 of r35's films, the start long let go. Each of those starts was let go inside the 0.3 s of the
// landing's own animation (the ones let go later never stuck), and that one change was never drawn. Now the start stays till
// that is over (landStart), and a drawing left behind is put right by the next beat, the lip's title and key with it.
private struct LipLine: View {
    @Environment(TVModel.self) private var model
    // What the lip around this was drawn from.
    let drawn: TVNow
    let showing: Bool
    let behind: () -> Void
    @State private var beat = 0
    var body: some View {
        let _ = beat
        let now = TVNow.read(model), landed = Lip.landed(model), starting = now.kind == .starting
        let clocked = now.kind == .video && landed == nil && !TVNow.heard(model), at = Date()
        // The time whole, always: the episode's line gives way first (gate 5, item 11: folded it read "1:…").
        let time = clocked ? clock(model.status?.session, at: at) : nil
        // A start's steps held 1.5 s each so each can be read (HeldWord); a failure, never.
        let said = landed != nil && !starting ? TVModel.tvOut(model) ? "Reaching the TV…" : "Sending…" : now.line ?? ""
        let word = clocked || said.isEmpty ? said : WordHolds.shared.word(said, key: "lip \(model.starting?.token ?? "") \(model.starting?.title ?? "")",
                                                                          hold: (starting || landed != nil) && model.starting?.failed != true ? 1.5 : 0, now: at)
        let _ = showing ? LipSays.note(word + (time.map { (word.isEmpty ? "" : " · ") + $0 } ?? "")) : ()
        HStack(spacing: 0) {
            if !word.isEmpty { Text(word + (time == nil ? "" : " · ")).truncationMode(.tail) }
            if let time { Text(time).fixedSize() }
        }
        .font(.system(size: 14, weight: .medium)).monospacedDigit()
        .task { while !Task.isCancelled { try? await Task.sleep(nanoseconds: 500_000_000); beat &+= 1 } }
        .onChange(of: beat) {
            guard TVNow.read(model) != drawn else { return }
            HandLog.note("lip drawn again: it was behind (\(drawn.title), \(drawn.line ?? "no line"))")
            behind()
        }
    }
    func clock(_ session: TVStatus.Session?, at date: Date) -> String? {
        guard let session, session.position != nil else { return nil }
        // The bar's own clock: with one of its own it stopped two minutes after the last reading that changed anything, and stood
        // on "95 min left" for the rest of the film, and a jump never reached it.
        let ms = max(0, VideoProgress.reading(session, live: !model.staleStatus, model: model, at: date) + SeekQueue.shared.offset(for: session))
        // With a length known, what's left, in the cards' own words ("41 min left"; 12-16 designer review: a bare "1:25:09"
        // read as either elapsed or left).
        if let d = session.duration, d > 0 {
            // Since it ended: run past its length by the bar's clock, or stopped there since the TV said so.
            let past = ms > d + 1 ? (ms - d) / 1000 : session.playing ? 0 : session.sampledAt.map { max(0, date.timeIntervalSince1970 - $0 / 1000) } ?? 0
            return LeftRule.words(left: max(0, d - ms) / 1000, past: past)
        }
        // No length known: no bare clock (gate A on r2: "S2 E3 · 0:00" read as nothing); the episode line says enough.
        if session.duration == nil || session.duration == 0 { return nil }
        let s = Int(max(0, ms) / 1000)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

// What the lip says, for the build's films: each change of it, in the hand log.
@MainActor private enum LipSays {
    private static var last = ""
    static func note(_ s: String) {
        guard HandLog.on, s != last else { return }
        last = s
        HandLog.note("lip says \"\(s)\"")
    }
}

// The lip's glass and its glow. The only part of the lip that follows a carried card: it brightens and deepens as the card
// nears, snaps full over the commit line, and takes the colour of what lands. Its own view, so a carry redraws this alone.
private struct LipGlass: View {
    var body: some View {
        let hand = Hand.shared
        let landed = hand.landed
        let glow = max(hand.glow, hand.committed ? 1 : 0)
        let tint = landed?.tint ?? TVLook.accent
        let lit = glow > 0 || landed != nil
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(tint.opacity(0.10 + 0.30 * Double(glow) + (landed != nil ? 0.25 : 0)))
                .opacity(lit ? 1 : 0)
            RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(tint.opacity(0.15 + 0.85 * Double(glow)), lineWidth: 1 + 1.5 * glow)
                .opacity(lit ? 1 : 0)
        }
        // The glow is a soft layer behind the glass whose opacity follows the card, never a shadow whose radius changes
        // every frame (a re-drawn shadow the width of the lip held the flight open flat, gate on 339958b).
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(tint).blur(radius: 16).padding(4).offset(y: 6)
                .opacity(0.55 * Double(glow))
        }
    }
}
