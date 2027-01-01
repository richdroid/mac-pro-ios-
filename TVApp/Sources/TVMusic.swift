import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// The Music tab (Richard, 2026-11-29: "music player back: editable queue, shuffle, lyrics and Up next, laid out like the
// Apple Music-style player he approved on 11-21"; 2026-12-02: "Music gets its own tab (Watch, Remote, Music, Search) with
// the full player"). Mint is the TV's music app and the only thing this tab plays or shows (R-TV-08). Brought back 12-16
// from the 11-24 cut (752e91d), without the phone's own player, the AirPlay card and the film branches it carried then.

// A song's keys on one row, as Apple Music's player has them: shuffle, previous, play, next, repeat. No ten-second jumps
// on a song (2026-11-20).
struct MusicTransport: View {
    let playing: Bool?
    // Beside the cover (folded sideways) the column is narrow: smaller keys, all five whole (gate B on r2).
    var compact = false
    static let key: CGFloat = 58, play: CGFloat = 68, mode: CGFloat = 52
    var body: some View {
        HStack(spacing: 0) {
            PlayModes(keys: [.shuffle], size: compact ? 44 : Self.mode)
            Spacer(minLength: 4)
            HStack(spacing: compact ? 10 : 16) {
                GlassKey(icon: "backward.end.fill", label: "Previous song", key: "previous", size: compact ? 48 : Self.key)
                PlayKey(playing: playing, size: compact ? 58 : Self.play)
                GlassKey(icon: "forward.end.fill", label: "Next song", key: "next", size: compact ? 48 : Self.key)
            }
            Spacer(minLength: 4)
            PlayModes(keys: [.repeatMode], size: compact ? 44 : Self.mode)
        }
        .frame(maxWidth: .infinity)
    }
}

struct MusicNowControls: View {
    @Environment(TVModel.self) var model
    let music: TVStatus.Music
    var compact = false
    static func clock(_ ms: Double) -> String { let t = Int(max(ms, 0) / 1000); return String(format: "%d:%02d", t / 60, t % 60) }
    var body: some View {
        VStack(spacing: 10) {
            // The bar keeps its place before there's anything true to show on it. From a recent kept reading it stands where
            // the song was, as the Remote's does, so the first reading moves only the times (gate A on r20, blocker 2).
            // From an old kept reading the bar's place is empty until the first fresh one, and the bar then comes in over it
            // on the turn's curve, as the cover does over the old one (pictureSwap): cut in, the new song's bar and time stood
            // under last night's name and cover for the turn's first 0.25 s (gate A on r32, low: skip-music-upright
            // 20.485-20.72 s).
            let out = TVModel.tvOut(model)
            let barUp = music.duration > 0 && (!model.staleStatus || model.keptFresh)
            ZStack {
                if barUp { MusicProgress(music: model.barMusic(music)).transition(.pictureSwap) } else { ProgressPlaceholder().transition(.pictureSwap) }
            }
            .settledAnimation(PictureTurn.curve, value: barUp, evenQuiet: true)
            // At the song's end with the TV still saying playing: an old word, shown stopped there.
            // Before the TV's first answer, what the kept reading said (⏸ for a song that was playing), as the Remote's ⏯ does,
            // never ▶ swapping to ⏸ a moment later (gate A on r7).
            MusicTransport(playing: model.staleStatus ? music.playing : model.songEnded(music) ? false : model.songPlaying(music), compact: compact)
                // The TV out of reach: no key here would land, so they dim and take no press, as the Remote's do.
                .opacity(out ? 0.35 : 1).keysOut(out)
                .settledAnimation(.easeOut(duration: 0.35), value: out)
        }
    }
}

// Where a song is, drawn as a film's is. Mint can't be moved from here, so it only shows.
struct MusicProgress: View {
    let music: TVStatus.Music
    // The last time shown for this song: a reading a little behind the clock (Mint's report is a moment old) never steps it
    // back (12-16 review: 0:40 → 0:41 → 0:40). A real move back (over 3 s, a seek or a restart) is shown.
    // Shared by every bar of the song (the player's and Up next's), so opening Up next never restarts it (gate A on r2).
    final class Shown { var key = ""; var ms: Double = 0 }
    @MainActor private static let shownShared = Shown()
    private var shown: Shown { Self.shownShared }
    func steady(_ raw: Double) -> Double {
        let key = music.title + "\u{1}" + music.artist
        defer { shown.key = key }
        guard shown.key == key, music.playing, raw < shown.ms, shown.ms - raw < 3000 else { shown.ms = raw; return raw }
        return shown.ms
    }
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let raw = music.playing ? music.position + ctx.date.timeIntervalSince1970 * 1000 - music.sampledAt : music.position
            // A song that ran out a while ago is only what was played last: its bar goes back to its start, with its length at
            // the right. It stood full, with "-0:00", for as long as the TV was off. Not in the first seconds past the end,
            // where the next song is on its way.
            let over = music.duration > 0 && raw - music.duration > 10_000
            let now = over ? 0 : steady(min(max(raw, 0), max(music.duration, 0)))
            VStack(spacing: 0) {
                ProgressTrack(fraction: music.duration > 0 ? now / music.duration : 0).frame(height: 28)
                HStack {
                    Text(MusicNowControls.clock(now))
                    Spacer()
                    Text("-" + MusicNowControls.clock(music.duration - now))
                }
                .font(.caption.monospacedDigit().weight(.medium)).foregroundStyle(.secondary)
                .padding(.top, -5)
            }
            // The time that is drawn, not the one the last reading had.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Position")
            .accessibilityValue("\(MusicNowControls.clock(now)) of \(MusicNowControls.clock(music.duration))")
        }
    }
}

struct MusicTab: View {
    @Environment(TVModel.self) var model
    @Environment(\.paneLayout) private var panes
    // Folded and turned on its side the display is short: the cover goes beside the names and keys.
    @Environment(\.verticalSizeClass) private var vSize
    var sideways: Bool { !panes && vSize == .compact }
    @State private var seen: CGFloat = 0
    // The whole height the page shows between its insets: Up next open fills it, its list taking what the player leaves.
    @State private var fill: CGFloat = 0
    // Where the scroll view's visible part ends and where the player starts, on screen (global), with the page at its top:
    // the cover takes what lies between less the names, bar and keys (12-16 review: the cover was 182 pt in a 342 pt
    // column with 160 pt left empty under the keys, the measured height having come out short).
    @State private var visibleBottom: CGFloat = 0
    @State private var stackTop: CGFloat = 0
    @State private var atTop = true
    @State private var pageWidth: CGFloat = 0
    @ObservedObject private var mintHome = BrowseStore.shared(.mint)
    @ObservedObject private var lyrics = MusicDetailStore.shared.presence
    // Up next opens in place: the cover steps down to a thumbnail beside the names and the queue takes the room under the
    // keys; the same key closes it (rework 1202 §5.3; 12-16 designer review: a floating sheet with Done and Reorder).
    @ObservedObject private var showing = QueueStore.shared.showing
    @State private var listKept = false
    // One column (upright, folded): Up next as the page shows it. It follows the key at once from the page's top, where
    // the words are below the fold; from further down, where the words are what he is looking at, they go first (a tenth
    // of a second) and then the list comes, as in the pane open flat (paneStep). Both at once, the words stood through
    // the list's rows at part strength (stab films: showall upright 51.053 s, folded 45.583 s).
    @State private var column = false
    @State private var wordsOut = false
    // The list in its slot, made ready but unseen, until the words have gone: it lies where they stand (run of 12-27: the
    // list was drawn through the words for a tenth of a second, upright and folded).
    @State private var listWaits = false
    // Open flat, Up next's pane: the words' strength and the list's place, one at a time (paneStep).
    @State private var paneWords = true
    @State private var paneList = false
    // The scroll view's clip, lifted while Up next is open or closing so its list can run past the scroll view's frame to
    // the screen's foot (folded, under the home indicator). Set once at the open and once after the close, never per frame:
    // r12 tied it to the page being at its top, which the open's own move could flip as it went (gate brief r12, item 2).
    @State private var clipLifted = false
    // The scroll view's foot on screen (under the tab bar) and how much of it the bars cover.
    @State private var pageFoot = MusicFoot.Value()
    @State private var onTVKey = Shown()
    var music: TVStatus.Music? { model.nowMusic }
    // A film, show or video on the TV is the Remote's: Music doesn't show Mint's last song as a full player over it.
    var videoOn: Bool { model.videoIsCurrent }
    var stale: Bool { model.staleStatus }
    // Mint's song is what's on (or was last, paused): the player. Else what he played lately, to start one again.
    var hasSong: Bool { music != nil && !videoOn }
    // The player, and with Up next open the same player stepped aside for the queue: one cover, one set of names and one row
    // of keys in every frame, each moved by the layout on the one spring (gate A on r9, E: the two pages' swap drew a cover
    // inside the cover, the title twice and two Up next keys as it opened, and blanked the page as it closed).
    func now(queue q: Bool = false) -> some View {
        VStack(spacing: 14) {
            if let m = music, !videoOn {
                // Never "Last played" from the reading kept from last time: only a fresh one says a song has stopped (gate A on
                // r7: open flat said "Last played" with ▶ over the song playing, for a second).
                let ended = !stale && model.songEnded(m), out = TVModel.tvOut(model)
                PlayerLayout(progress: q ? 1 : 0, sideways: sideways, avail: coverRoom, fill: queueFill) {
                    // The kept song at full strength from the first frame unless the kept reading is truly old, as the Remote's
                    // kept picture (437a495; gate A on r9, note: the cover brightened from dim over 10.65-10.96 s).
                    songCover(m, queue: q).opacity(ended ? 0.45 : stale && !model.keptFresh ? 0.6 : 1)
                    titles(m.title, [m.artist, m.album], caption: ended ? "Last played" : nil).skipDim()
                    // Out of reach it dims with the keys under it and keeps its place, so the cover keeps its size. Open, it still
                    // closes the list.
                    PlayModes(keys: [.upNext], size: MusicTransport.mode)
                        .opacity(out && !q ? 0.35 : 1).keysOut(out && !q)
                        .settledAnimation(.easeOut(duration: 0.35), value: out)
                    // One size of keys sideways in both places: smaller beside the cover and full size under the names, they
                    // were laid out afresh at the open and ⏯'s glyph was drawn twice, offset, as the two sizes crossfaded (gate
                    // A on r20, blocker 1: queue-sideways 14.537 and 14.628 s).
                    MusicNowControls(music: m, compact: sideways)
                    // Up next's list, always one slot of the layout so it moves on the same curve as the keys above it, never
                    // through them (gate A on r10, K: "Up next" over shuffle, "Edit" on repeat). Filled from the open until the
                    // close has ended.
                    Color.clear.overlay(alignment: .top) {
                        if q || listKept {
                            QueueList(dismiss: { withAnimation(Self.queueSpring) { showing.on = false } }, foot: pageFoot.covered)
                                .modifier(FootFade(on: queueFades))
                                .opacity(listWaits ? 0 : 1)
                        }
                    }
                    .allowsHitTesting(q)
                }
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { y in if atTop, !q, abs(stackTop - y) > 1 { stackTop = y } }
                if !q { showOnTV.opacity(wordsOut ? 0 : 1).transition(Self.underPlayer) }
            } else if stale || model.status == nil, !TVModel.tvOut(model) {
                // Not yet heard from the TV: nothing said rather than a guess (12-16 review: "A video is on the TV" showed
                // for a second on opening, before the song). Once it is known to be out of reach that is said: the page stood empty.
                Color.clear.frame(height: 220)
            } else {
                quiet
            }
        }
        .frame(maxWidth: .infinity)
        .background { OutPresses() }
        .settledAnimation(.easeOut(duration: 0.3), value: hasSong)
    }
    // Nothing from Mint now: said plainly, with the way to start something right under it (his last albums, and Search).
    var quiet: some View {
        VStack(spacing: 10) {
            // A TV out of reach has not said it is playing nothing.
            let away = TVModel.tvOut(model)
            Text(away ? TVModel.unreachedWord : videoOn ? "A video is on the TV" : "No music playing").font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            Text(away ? "What it’s playing shows here once it answers." : videoOn ? "Its controls are on the Remote." : showsRecent ? "Tap something you played lately, or find a song in Search." : "Find a song, album or artist in Search.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack(spacing: 10) {
                if videoOn, !away { Button { model.tick(); model.tab = 0 } label: { Label("Remote", systemImage: "av.remote") }.buttonStyle(.bordered) }
                Button { model.tick(); model.tab = 6 } label: { Label("Search music", systemImage: "magnifyingglass") }.buttonStyle(.bordered)
            }
            .tint(TVLook.accent).padding(.top, 4)
        }
        .padding(.vertical, 20)
    }
    static let paneTop: CGFloat = 6
    static let topID = "music.top"
    // From the player's top to the foot of what the page shows: the cover takes what the names, bar and keys leave of it
    // (2026-11-21: a 280 pt cover inset in a 336 pt column was "terrible"). 0 while not yet measured.
    // Less the key under the player when it's there ("Show the song on the TV", with Mint behind another app), so the key
    // stays on the first screen with the player rather than under the tab bar.
    var coverRoom: CGFloat { visibleBottom > 0 && stackTop > 0 ? visibleBottom - stackTop - (showsOnTVKey ? 58 : 0) : seen }
    // Out of reach, as it was: come or gone then, it changed the cover's size.
    var showsOnTVKey: Bool {
        if !TVModel.tvOut(model) { onTVKey.shown = !model.staleStatus && model.status?.app != MediaSource.mint.pkg && model.nowMusic != nil }
        return onTVKey.shown
    }
    final class Shown { var shown = false }
    // The song's cover, the one picture both as the player's and as Up next's thumbnail: its size, corner and shadow change
    // with the layout's move, never a second copy.
    func songCover(_ m: TVStatus.Music, queue q: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: q ? 10 : 18, style: .continuous)
        // Turned with the lip's cover, the names and the wall, on the reading that brings the song: Cover changed by a task of
        // its own, a step after the lip's (gate A on r31, 3).
        return Color.clear.overlay { TurnCover(url: URL(string: m.art), blank: .clear) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(shape)
            // The shape's shadow, drawn under the cover, not a shadow of the cover's pixels (an offscreen pass at every step of
            // the move).
            .background { shape.fill(Color.black).shadow(color: .black.opacity(q ? 0.3 : 0.45), radius: q ? 6 : 22, y: q ? 3 : 12) }
    }
    // The song's name and who it's by at the left under the cover, as Apple Music sets them; Up next's key is the layout's
    // own piece beside them. Laid out at one width for the player and for Up next (the layout's one names width), so opening Up
    // next only moves it: a narrower column rewrapped the artist line mid-move and drew it twice (gate A on r10, K).
    func titles(_ title: String, _ more: [String], caption: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            // A song that has run out is what played last, not what's on (Q-TV-18, director 12-02).
            if let caption { Text(caption).font(.footnote.weight(.semibold)).foregroundStyle(.secondary) }
            // The old names out, then the new in, never two printed over each other (gate A on r31, 3).
            TurnInPlace(id: title + "\u{1}" + more.joined(separator: "\u{1}")) {
            VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.title2.weight(.bold)).lineLimit(2)
            // Two lines rather than cut ("Sample Albu…" beside Up next's thumbnail, gate B on r2). On one line where they
            // fit, the dot between them; where they don't, each on its own line, with no dot left hanging at the end of the
            // first ("Sample Artist ·" over "Sample Album", folded, r35).
            let by = more.filter { !$0.isEmpty }
            ViewThatFits(in: .horizontal) {
                Text(by.joined(separator: " · ")).lineLimit(1)
                Text(by.joined(separator: "\n")).lineLimit(2)
            }
            .font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    // Brings Mint's screen for this song to the front of the TV; it sends nothing, the song is already the TV's.
    @ViewBuilder var showOnTV: some View {
        // Only once the TV has said what's in front: from the kept reading it showed for a moment and went (gate A on r7).
        if showsOnTVKey {
            Button { model.tick(); model.post("music-now") } label: { Label("Show the song on the TV", systemImage: "tv") }
                .font(.footnote.weight(.medium)).foregroundStyle(.secondary).frame(minHeight: 44)
                .opacity(TVModel.tvOut(model) ? 0.35 : 1).keysOut(TVModel.tvOut(model))
        }
    }
    // Up next's one curve, opening and closing, from the key and from the list's own close alike.
    static let queueSpring = Animation.spring(response: 0.42, dampingFraction: 0.86)
    // Open flat, Up next's pane: the list rises from where the short Up next sat under the words, once the words have gone
    // (a tenth of a second), on Up next's own spring; closing, it sinks a little and fades in a tenth, and the words come
    // back only after it has gone. Never two texts in the pane at part strength at once.
    // Opening: the words out (0.1 s), then the list in. Closing: the list out (0.1 s), then the words back once it has gone.
    func paneStep(_ on: Bool) {
        if on {
            withAnimation(.easeOut(duration: 0.1)) { paneWords = false }
            // The list is put in the pane first, at rest below and unseen, so its rise is a move and not an insertion.
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard showing.on && hasSong else { return }
                withAnimation(Self.queueSpring) { paneList = true }
            }
        } else {
            withAnimation(.easeIn(duration: 0.1)) { paneList = false }
            withAnimation(.easeOut(duration: 0.2).delay(0.12)) { paneWords = true }
        }
    }
    // One column: opening from the page's top, at once; from further down, the words out first (a tenth of a second), then
    // the page on Up next's spring. Closing, the page at once on the same spring; the words come back by their own
    // transition once it has settled (underPlayer).
    func columnStep(_ on: Bool) {
        guard !panes else { column = on; wordsOut = false; listWaits = false; return }
        if !on {
            withAnimation(Self.queueSpring) { column = false }
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { wordsOut = false }
            return
        }
        if QueueOpen.wordsFirst(atTop: atTop) {
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { listWaits = true }
            // By the words' own fade having ended on the screen, not by a clock: the list being made ready can hold the
            // first frames, and a clock would bring it in over words still at full strength.
            withAnimation(.easeOut(duration: QueueOpen.wordsOut)) { wordsOut = true } completion: {
                guard showing.on && hasSong else { wordsOut = false; return }
                withAnimation(.easeOut(duration: 0.15)) { listWaits = false }
                withAnimation(Self.queueSpring) { column = true }
            }
        } else {
            withAnimation(Self.queueSpring) { column = true }
        }
    }
    // What sits under the player (the words, the show-on-TV line) where Up next's list travels: gone in a tenth of a second as
    // it opens, before the list comes near, and back only once the close has settled, so the list never runs through the
    // Lyrics heading (gate A on r10, K: "Lyrics" through Lazy Days, Sail Away and To the Moon, 13.785-16.912 s).
    static let underPlayer = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.5)),
                                                      removal: .opacity.animation(.easeOut(duration: 0.1)))
    // Up next's height: from the player's top to the foot of the page, as the cover's room is measured (12-16 review), so the
    // list reaches the tab bar (gate A on r10, L: the scroll view's own height less its insets came out ~180 pt short upright
    // and showed two songs folded). The scroll view's measure stands in until the page has been seen at its top.
    // It runs on under the tab bar to the scroll view's own foot, as every page's rows do, and fades there under the bar
    // (TabBarFade); its rows can scroll up clear of the bar (QueueList's foot).
    // Folded, with the tabs down the side and no bar at the foot, it runs on past the scroll view's frame to the window's foot,
    // under the home indicator, and fades there (gate brief r11, L: it stopped 36 pt above the screen's foot, "Evening Falls"
    // cut flat; r8 ran to the edge).
    var queueFill: CGFloat { pageFoot.y > 0 && stackTop > 0 ? max(0, pageFoot.foot - stackTop - Self.paneTop) : max(0, fill - Self.paneTop) }
    // No bar over the page's foot (folded, the tabs down the side): the list fades out itself in its last points, as every
    // page's rows fade under the tab bar upright (TabBarFade, which only fades under a bar).
    var queueFades: Bool { pageFoot.covered <= 40 }
    static let recentTitle = "Recently played"
    var showsRecent: Bool { mintHome.rows.contains { $0.title == Self.recentTitle && !$0.items.isEmpty } }
    var extras: (song: String, playing: Bool, pausedAt: Int)? {
        if let m = music, !videoOn { return (m.title, model.songPlaying(m) == true, Int(m.position / 1000)) }
        return nil
    }
    // Under the player: the words and what plays next (when Mint has them), then what he played lately.
    var belowPlayer: some View {
        VStack(alignment: .leading, spacing: 24) {
            if extras != nil, lyrics.shows { MusicExtras(tall: panes) }
            // With a song on, the words and Up next alone: "Recently played" coming first and then pushed down by the lyrics was
            // a page settling in front of him (gates A and B on r2). Nothing on, Mint's rows to start something.
            ForEach(Array(mintHome.rows.filter { !$0.items.isEmpty && !hasSong }.prefix(3))) { row in
                MintShelf(row: row).padding(.horizontal, -20)
            }
        }
        .task { if mintHome.rows.isEmpty { await mintHome.load() } }
        .background { if let e = extras { MusicDetailWatch(song: e.song, playing: e.playing, pausedAt: e.pausedAt) } }
        .settledAnimation(.easeOut(duration: 0.25), value: lyrics.shows)
        .settledAnimation(.easeOut(duration: 0.25), value: mintHome.rows.map(\.title))
    }
    var body: some View {
        let _ = SwipeLog.mark("body music")
        Group {
            // One copy of the cover, the names and the keys at any moment, moved by PlayerLayout on the one spring, and only
            // the queue list itself coming and going (gate A on r7, real-q-mid; r9, E).
            if panes {
                FoldSplit {
                    ScrollView { now().padding(.horizontal, 20).padding(.top, Self.paneTop).padding(.bottom, 20) }.modifier(MusicSeenHeight(seen: $seen)).modifier(MusicVisible(bottom: $visibleBottom, atTop: $atTop)).backToTop()
                } right: {
                    // Open flat, Up next is the right pane's while it's open.
                    // One text at a time: the words and their short Up next go first, then the whole list rises into the
                    // pane, and back the same way. Crossfaded in place, "Lyrics" printed over "Up next", two Up next headings
                    // and two Lazy Days rows showed at once and the lyric lines ran through the rows (gate A on r20, blocker
                    // 1: queue-flat 15.370-15.517 and 18.353-18.505 s). Both stay in the pane, each moved by its own state on
                    // its own curve in turn (paneStep): r21's insertion and removal transitions never ran in the pane, and the
                    // two still crossfaded in place (queue-flat 14.005-14.29 s).
                    ZStack(alignment: .top) {
                        ScrollView { belowPlayer.padding(.horizontal, 20).padding(.top, Self.paneTop).padding(.bottom, 20) }.backToTop().modifier(PaneFoot())
                            .opacity(paneWords ? 1 : 0).allowsHitTesting(paneWords).accessibilityHidden(!paneWords)
                        if listKept, hasSong {
                            QueueList(dismiss: { withAnimation(Self.queueSpring) { showing.on = false } }).padding(.horizontal, 20).padding(.top, Self.paneTop)
                                .opacity(paneList ? 1 : 0).offset(y: paneList ? 0 : 140)
                                .allowsHitTesting(paneList).accessibilityHidden(!paneList)
                                .transition(.identity)
                        }
                    }
                }
            } else {
                // One scroll view in both states: Up next open, it stops scrolling and the player's own layout gives its
                // list the rest of the page.
                let q = column && hasSong
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: q ? 0 : 32) {
                            now(queue: q).padding(.horizontal, 20).padding(.top, q ? Self.paneTop : 0).id(Self.topID)
                            // Below the fold: the player fills the first screen to the foot of what the scroll view says it
                            // shows, but the page is seen a little further, to the tab bar's fade, so the words' heading
                            // peeked there alone with nothing under it (gate A on r10, note: music-rmint-sideways; upright too).
                            // Only under a song's player: with nothing on, "Recently played" sat 72 pt down under "Search music",
                            // an empty band r8 never had (gate A on r22, note).
                            if !q { belowPlayer.padding(.horizontal, 20).padding(.top, hasSong && coverRoom > 0 ? 72 : 0).opacity(wordsOut ? 0 : 1).transition(Self.underPlayer) }
                        }
                        .padding(.bottom, q ? 0 : 16)
                    }
                    .scrollDisabled(q)
                    // Up next's list runs past the scroll view's frame to the window's foot (folded, under the home indicator),
                    // so the scroll view doesn't cut it there while it's open or closing. Lifted only with the page at its top,
                    // so content scrolled above never shows over the lip while the open scrolls back up (clipLifted).
                    .scrollClipDisabled(clipLifted)
                    // Opened from further down the page (the key is beside the song's name), the player goes back to the top
                    // with the same move.
                    .onChange(of: q) { _, on in if on { withAnimation(Self.queueSpring) { proxy.scrollTo(Self.topID, anchor: .top) } } }
                    .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height - $0.contentInsets.top - $0.contentInsets.bottom } action: { _, h in
                        if abs(fill - h) > 1 { fill = h }
                    }
                    .modifier(MusicSeenHeight(seen: $seen))
                    .modifier(MusicVisible(bottom: $visibleBottom, atTop: $atTop))
                    .modifier(MusicWidth(width: $pageWidth))
                    .modifier(MusicFoot(value: $pageFoot))
                    .backToTop()
                }
            }
        }
        .environment(\.keysInScroll, true)
        .animation(Self.queueSpring, value: showing.on)
        // The list stays in its slot until the close has carried it below the page, then goes.
        .onChange(of: showing.on && hasSong) { _, on in
            Stillness.moved()
            #if os(iOS)
            HitchLog.shared.note(on ? "queue open" : "queue close")
            #endif
            if panes { paneStep(on) }
            columnStep(on)
            if on {
                listKept = true
                // The clip is lifted once per open, never toggled as the page moves: at once from the page's top, else once
                // the open has carried the page back up to it.
                if atTop { clipLifted = true } else {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 450_000_000)
                        if showing.on && hasSong { clipLifted = true }
                    }
                }
                return
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 700_000_000)
                if !(showing.on && hasSong) { listKept = false; clipLifted = false; listWaits = false }
            }
        }
        // Leaving the tab closes Up next, so Music opens on the player next time.
        .onDisappear { showing.on = false }
        // A fold or unfold with Up next open or shut: the pane shows its state at once.
        .onAppear { paneList = showing.on && hasSong; paneWords = !paneList; column = paneList; wordsOut = false; listWaits = false; if paneList { listKept = true } }
        .onChange(of: panes) { _, _ in paneList = showing.on && hasSong; paneWords = !paneList; column = paneList; wordsOut = false; listWaits = false }
    }
}

// The player's pieces placed for the player or for Up next, as one layout, so a change between them moves each piece from
// where it is to where it goes, with no second copy of anything.
// Subviews: the cover, the names, Up next's key, the bar and keys, then Up next's list (an empty slot while it's shut).
// The player upright: the cover centred at the top, as wide as the column and as tall as the page leaves it once the names,
// bar and keys have their room; the names and keys under it. Folded on its side: the cover at the left, giving up width
// first so the bar, its times and the keys fit whole (gate B on r2), the names and keys beside it. Up next: the cover a
// 64 pt thumbnail beside the names, the keys under them, the list taking the rest of the page.
// The move is the layout's own: `progress` runs 0 (player) to 1 (Up next) on the queue's spring and every frame places each
// piece on the line between its two places, all on the one curve. Each piece keeps one size through the move except the
// cover, so no words are laid out again mid-move. Left to SwiftUI's own geometry animation, the leaves of each piece took
// their own paths: the artist line jumped to its end at once and was drawn twice folded, and the times ran ahead of the bar
// into the artist line and over the queue key (gate A on r10, K: queue-folded 13.548-13.763 s, queue-upright 13.843 s).
// The list's slot starts below the page and keeps its gap under the keys the whole way, so "Up next" and "Edit" never
// cross shuffle or repeat.
struct PlayerLayout: Layout {
    var progress: CGFloat
    var sideways: Bool
    // From the layout's top to the foot of what the page shows; 0 while not yet known.
    var avail: CGFloat
    // With Up next open, the height the layout fills.
    var fill: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    static let thumb: CGFloat = 64
    static let coverFoot: CGFloat = 16
    private struct Plan { var player: [CGRect]; var queue: [CGRect]; var playerHeight: CGFloat; var queueHeight: CGFloat }
    private func plan(_ w: CGFloat, _ v: Subviews) -> Plan? {
        guard v.count >= 5 else { return nil }
        func h(_ i: Int, _ width: CGFloat) -> CGFloat { v[i].sizeThatFits(ProposedViewSize(width: max(1, width), height: nil)).height }
        let key = v[2].sizeThatFits(.unspecified)
        let kw = key.width, kh = key.height
        let gap: CGFloat = kw > 0 ? 12 : 0
        // The names' one width, in both places: the narrower of beside the thumbnail and under (or beside) the cover.
        let side0 = min(w * 0.4, avail > 0 ? max(120, avail - Self.coverFoot) : w * 0.4)
        let queueNames = w - Self.thumb - 12 - kw - gap
        let playerNames = sideways ? (w - side0 - 20) - kw - gap : w - kw - gap
        let nw = max(1, min(queueNames, playerNames))
        let th = h(1, nw), nr = max(th, kh)
        // Up next.
        let ch = h(3, w)
        let row = max(Self.thumb, nr)
        var q = [CGRect(x: 0, y: (row - Self.thumb) / 2, width: Self.thumb, height: Self.thumb),
                 CGRect(x: Self.thumb + 12, y: (row - th) / 2, width: nw, height: th),
                 CGRect(x: w - kw, y: (row - kh) / 2, width: kw, height: kh),
                 CGRect(x: 0, y: row + 14, width: w, height: ch)]
        let listY = row + 14 + ch + 14
        let queueHeight = max(fill, listY + 120)
        let listH = queueHeight - listY
        q.append(CGRect(x: 0, y: listY, width: w, height: listH))
        // The player.
        var p: [CGRect]
        var playerHeight: CGFloat
        if sideways {
            // The player fills the first screen, so what comes under it (the words' heading) starts at the fold, never a
            // heading peeking at the foot with nothing under it (gate A on r9, note: music-rmint-sideways).
            let side = side0, cw = w - side - 20, pch = h(3, cw), block = nr + 12 + pch
            let all = max(side, block, avail > 0 ? avail - Self.coverFoot : 0)
            let top = (all - block) / 2
            p = [CGRect(x: 0, y: (all - side) / 2, width: side, height: side),
                 CGRect(x: side + 20, y: top + (nr - th) / 2, width: nw, height: th),
                 CGRect(x: w - kw, y: top + (nr - kh) / 2, width: kw, height: kh),
                 CGRect(x: side + 20, y: top + nr + 12, width: cw, height: pch)]
            playerHeight = all
        } else {
            var side = w
            if avail > 0 { side = min(w, max(120, avail - (20 + nr + 12 + ch) - Self.coverFoot)) }
            p = [CGRect(x: (w - side) / 2, y: 0, width: side, height: side),
                 CGRect(x: 0, y: side + 20 + (nr - th) / 2, width: nw, height: th),
                 CGRect(x: w - kw, y: side + 20 + (nr - kh) / 2, width: kw, height: kh),
                 CGRect(x: 0, y: side + 20 + nr + 12, width: w, height: ch)]
            playerHeight = side + 20 + nr + 12 + ch
        }
        // The list's slot below the page's foot, out of sight, the same size as when open.
        let foot = max(playerHeight, avail)
        p.append(CGRect(x: 0, y: foot + 120, width: w, height: listH))
        return Plan(player: p, queue: q, playerHeight: playerHeight, queueHeight: queueHeight)
    }
    private func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }
    private func mix(_ a: CGRect, _ b: CGRect) -> CGRect {
        CGRect(x: mix(a.minX, b.minX), y: mix(a.minY, b.minY), width: mix(a.width, b.width), height: mix(a.height, b.height))
    }
    // The cover shrinks a little ahead of the move, and the names ride up just under its foot the whole way, the keys, bar
    // and list with them: one block rising as the cover shrinks, then the names slip up beside the thumbnail as the cover
    // finishes. r12 sent the names up a little behind (p^1.5) and the cover ahead (1-(1-p)^2.2): they never crossed, but the
    // gap between the cover's foot and the names opened to 125 pt mid-move and the cover had stopped about 115 ms before
    // the names arrived, which read as two moves (gate brief r12, K). Now the gap closes smoothly from its rest (20 pt) to
    // 2 pt by the moment the names' left edge is clear of the cover's right edge, then opens upward to the names' place
    // beside the thumbnail on an ease that starts from rest, so nothing jumps. The names' sideways step leads (1-(1-p)^3) so
    // that moment comes early. On the gates' geometry (upright 626 pt column, 358 pt cover; folded 345, 252; names of one to
    // three lines) the names keep 2 pt or more off the cover in every frame, the cover is home ~70 ms before them (was
    // ~115) and no piece moves faster than 3 pt per ms. Past 0 and 1 (the spring's small overshoot) every piece runs on
    // straight. Folded on its side the names sit beside the cover and everything moves on straight lines, as before.
    static func lead(_ p: CGFloat, _ k: CGFloat) -> CGFloat { p >= 1 ? 1 : p <= 0 ? k * p : 1 - pow(1 - p, k) }
    static func ease(_ u: CGFloat) -> CGFloat { let v = min(max(u, 0), 1); return v * v * (3 - 2 * v) }
    // Folded on its side: the cover shrinks ahead (1-(1-p)^3) toward the thumbnail, the names and Up next's key ride on its
    // curve so they keep their gap at its right edge, and the bar and keys slide left behind it (p^1.6), so they reach the
    // cover's column only once the cover has shrunk above them. On straight lines, every piece crossed: the bar, its times
    // and shuffle ran over the shrinking cover (gate A on r20, blocker 1: queue-sideways 14.537, 14.628 and 17.220 s).
    // Should another size of screen bring them close all the same, the bar and keys wait at the cover's right edge.
    private func placedSideways(_ a: [CGRect], _ b: [CGRect]) -> [CGRect] {
        let p = progress
        func m(_ u: CGFloat, _ v: CGFloat, _ t: CGFloat) -> CGFloat { u + (v - u) * t }
        func r(_ i: Int, _ t: CGFloat) -> CGRect { CGRect(x: m(a[i].minX, b[i].minX, t), y: m(a[i].minY, b[i].minY, t), width: m(a[i].width, b[i].width, t), height: m(a[i].height, b[i].height, t)) }
        let c = Self.lead(p, 3)
        let lag = p <= 0 ? p : pow(p, 1.6)
        let cover = r(0, c)
        var keys = CGRect(x: m(a[3].minX, b[3].minX, lag), y: m(a[3].minY, b[3].minY, p), width: m(a[3].width, b[3].width, lag), height: m(a[3].height, b[3].height, p))
        if keys.minY < cover.maxY + 6, keys.minX < cover.maxX + 12 {
            let x = min(a[3].minX, cover.maxX + 12)
            keys = CGRect(x: x, y: keys.minY, width: max(1, keys.maxX - x), height: keys.height)
        }
        return [cover, r(1, c), r(2, c), keys, r(4, p)]
    }
    private func placed(_ a: [CGRect], _ b: [CGRect]) -> [CGRect] {
        let p = progress
        if sideways, p > 0, p < 1, a.count >= 5, b.count >= 5 { return placedSideways(a, b) }
        guard !sideways, p > 0, p < 1, a.count >= 5, b.count >= 5 else { return (0..<min(a.count, b.count)).map { mix(a[$0], b[$0]) } }
        func m(_ u: CGFloat, _ v: CGFloat, _ t: CGFloat) -> CGFloat { u + (v - u) * t }
        func cover(_ t: CGFloat) -> CGRect {
            let c = Self.lead(t, 2)
            return CGRect(x: m(a[0].minX, b[0].minX, c), y: m(a[0].minY, b[0].minY, c), width: m(a[0].width, b[0].width, c), height: m(a[0].height, b[0].height, c))
        }
        func namesX(_ t: CGFloat) -> CGFloat { m(a[1].minX, b[1].minX, Self.lead(t, 3)) }
        // Where the names' left edge first clears the cover's right edge (the cover narrows as the names step right).
        guard cover(1).maxX <= namesX(1) - 2 else { return (0..<5).map { mix(a[$0], b[$0]) } }
        var lo: CGFloat = 0, hi: CGFloat = 1
        for _ in 0..<16 { let mid = (lo + hi) / 2; if cover(mid).maxX <= namesX(mid) - 2 { hi = mid } else { lo = mid } }
        let clear = hi
        let c = cover(p)
        let g0 = a[1].minY - a[0].maxY, g1 = b[1].minY - b[0].maxY
        let gap = p < clear ? 2 + (g0 - 2) * (1 - Self.ease(p / clear)) : 2 + (g1 - 2) * Self.ease((p - clear) / max(0.001, 1 - clear))
        let ny = c.maxY + gap
        var out = [c, CGRect(x: namesX(p), y: ny, width: m(a[1].width, b[1].width, p), height: m(a[1].height, b[1].height, p))]
        // The key beside the names, the bar and keys, and the list: each held at its own distance under the names' top,
        // that distance going from the player's to Up next's, so they move as one with the names and keep their order.
        for i in 2..<5 {
            let off = m(a[i].minY - a[1].minY, b[i].minY - b[1].minY, p)
            out.append(CGRect(x: m(a[i].minX, b[i].minX, p), y: ny + off, width: m(a[i].width, b[i].width, p), height: m(a[i].height, b[i].height, p)))
        }
        return out
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 360
        guard let pl = plan(w, subviews) else { return CGSize(width: w, height: 0) }
        return CGSize(width: w, height: mix(pl.playerHeight, pl.queueHeight))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let pl = plan(bounds.width, subviews) else { return }
        let all = placed(pl.player, pl.queue)
        for (i, s) in subviews.enumerated() where i < min(5, all.count) {
            let f = all[i]
            s.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), anchor: .topLeading, proposal: ProposedViewSize(f.size))
        }
    }
}

// One of Mint's rows: a cover tapped (or flicked) plays it on the TV, as anywhere else in the app.
struct MintShelf: View {
    let row: MediaRow
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RowTitle(row.title).padding(.leading, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(row.items) { item in FlickCardButton(item: item, source: .mint, width: 124) }
                }
                .padding(.horizontal, 20)
            }
            .rowEdge()
        }
    }
}

// How tall a scroll view shows between its insets, for a page that fits itself to it. The keyboard's inset is left out.
private struct MusicSeenHeight: ViewModifier {
    @Binding var seen: CGFloat
    func body(content: Content) -> some View {
        content.onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height - $0.contentInsets.top - min($0.contentInsets.bottom, 40) } action: { _, h in
            if abs(seen - h) > 1 { seen = h }
        }
    }
}

// Where a scroll view's visible part ends on screen (above the home bar or the tab bar), and whether it is at its top.
private struct MusicVisible: ViewModifier {
    @Binding var bottom: CGFloat
    @Binding var atTop: Bool
    func body(content: Content) -> some View {
        content
            // The scroll view's frame already stops at the tab bar's top (open upright) or the home indicator's strip
            // (folded), and its bottom inset is the room under that frame: taken off the frame's foot as well, the page's
            // foot came out 83 pt above the tab bar upright and 34 pt short folded, and the cover that much smaller than
            // the page allows, with the room left empty under the keys (r35's own log: "music foot y=868 inset=83", the
            // window's foot 951; folded "y=644 inset=34", the window's 678; Richard, 2026-11-21: the cover "as large as
            // the column and the screen allow"). Only the part of the inset that lies inside the frame comes off.
            .onGeometryChange(for: CGSize.self) { CGSize(width: $0.frame(in: .global).maxY, height: $0.safeAreaInsets.bottom) } action: { v in
                var y = v.width - v.height
                #if canImport(UIKit)
                if let w = MusicFoot.window?.bounds.maxY, w > 0 { y = min(v.width, w - v.height) }
                #endif
                if abs(bottom - y) > 1 { bottom = y }
            }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < 2 } action: { _, t in if atTop != t { atTop = t } }
    }
}
private struct MusicFoot: ViewModifier {
    // The scroll view's foot and the bars over it; and the window's own foot, past the scroll view's when its frame stops at
    // the home indicator's strip (folded, with the tabs down the side: 34 pt short of the screen's foot).
    struct Value: Equatable {
        var y: CGFloat = 0; var inset: CGFloat = 0; var window: CGFloat = 0
        // As far down as the page shows anything, and how much of that the bars or the home indicator cover.
        var foot: CGFloat { max(y, window) }
        var covered: CGFloat { inset + max(0, window - y) }
    }
    @Binding var value: Value
    // The window's foot in the same space as the scroll view's frame (global is the window's): taken from the screen the
    // root measures (Hand.screen) and the window itself. r12 measured it with a background told to ignore the bottom safe
    // area, but the strip under the scroll view is not a safe area at that level, so it came back equal to the scroll
    // view's foot and the list still stopped 34 pt short folded (gate brief r12, L). Only a strip of up to 60 pt counts:
    // anything more is a page laid out above something else, not the home indicator's room.
    static func windowFoot(_ y: CGFloat) -> CGFloat {
        var w = Hand.shared.screen.maxY
        #if canImport(UIKit)
        if let win = Self.window {
            w = max(w, win.bounds.maxY)
        }
        #endif
        return w > y && w - y <= 60 ? w : y
    }
    #if canImport(UIKit)
    static var window: UIWindow? {
        let all = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return all.first(where: \.isKeyWindow) ?? all.first
    }
    #endif
    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGSize.self) { CGSize(width: $0.frame(in: .global).maxY, height: $0.safeAreaInsets.bottom) } action: { v in
                let w = Self.windowFoot(v.width)
                guard abs(value.y - v.width) > 1 || abs(value.inset - v.height) > 1 || abs(value.window - w) > 1 else { return }
                value = Value(y: v.width, inset: v.height, window: w)
                #if os(iOS)
                // In the build's logs, so a list that stops short shows why in numbers (gate brief r12, L).
                HitchLog.shared.mark(String(format: "music foot y=%.0f inset=%.0f window=%.0f screen=%.0f", v.width, v.height, w, Hand.shared.screen.maxY))
                SwipeLog.note(String(format: "music foot y=%.0f inset=%.0f window=%.0f screen=%.0f", v.width, v.height, w, Hand.shared.screen.maxY))
                #endif
            }
    }
}
// Folded, with no bar over the page's foot, Up next's list fades out itself in its last points. Only there: the mask is an
// offscreen pass for the whole list at every frame of the open, and upright, where the tab bar's own fade covers the foot,
// a plain black mask still cost it (gate brief r12, item 2: open frames 118 and 189 ms apart, 361 ms hitches).
private struct FootFade: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on {
            content.mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 28)
                }
            }
        } else { content }
    }
}
private struct MusicWidth: ViewModifier {
    @Binding var width: CGFloat
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in if abs(width - w) > 1 { width = w } }
    }
}
