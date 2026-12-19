import SwiftUI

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
            // The bar keeps its place before there's anything true to show on it.
            if music.duration > 0 && !model.staleStatus { MusicProgress(music: music) } else { ProgressPlaceholder() }
            // At the song's end with the TV still saying playing: an old word, shown stopped there.
            // Before the TV's first answer, what the kept reading said (⏸ for a song that was playing), as the Remote's ⏯ does,
            // never ▶ swapping to ⏸ a moment later (gate A on r7).
            MusicTransport(playing: model.staleStatus ? music.playing : model.songEnded(music) ? false : model.songPlaying(music), compact: compact)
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
            let now = steady(min(max(raw, 0), max(music.duration, 0)))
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
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Position")
        .accessibilityValue("\(MusicNowControls.clock(music.position)) of \(MusicNowControls.clock(music.duration))")
    }
}

struct MusicTab: View {
    @Environment(TVModel.self) var model
    @Environment(\.paneLayout) private var panes
    // Folded and turned on its side the display is short: the cover goes beside the names and keys.
    @Environment(\.verticalSizeClass) private var vSize
    var sideways: Bool { !panes && vSize == .compact }
    // The names, bar and keys under the cover, as tall as they really are: the cover takes what they leave.
    @State private var under: CGFloat = 0
    @State private var seen: CGFloat = 0
    // Where the scroll view's visible part ends and where the player starts, on screen (global), with the page at its top:
    // the cover takes what lies between less the names, bar and keys (12-16 review: the cover was 182 pt in a 342 pt
    // column with 160 pt left empty under the keys, the measured height having come out short).
    @State private var visibleBottom: CGFloat = 0
    @State private var stackTop: CGFloat = 0
    @State private var atTop = true
    @State private var pageWidth: CGFloat = 0
    // The cover moving between the player and Up next's thumbnail, one picture on one curve (gate B on r2: a cut).
    @Namespace private var coverSpace
    @ObservedObject private var mintHome = BrowseStore.shared(.mint)
    @ObservedObject private var lyrics = MusicDetailStore.shared.presence
    // Up next opens in place: the cover steps down to a thumbnail beside the names and the queue takes the room under the
    // keys; the same key closes it (rework 1202 §5.3; 12-16 designer review: a floating sheet with Done and Reorder).
    @ObservedObject private var showing = QueueStore.shared.showing
    var music: TVStatus.Music? { model.nowMusic }
    // A film, show or video on the TV is the Remote's: Music doesn't show Mint's last song as a full player over it.
    var videoOn: Bool { model.videoIsCurrent }
    var stale: Bool { model.staleStatus }
    // Mint's song is what's on (or was last, paused): the player. Else what he played lately, to start one again.
    var hasSong: Bool { music != nil && !videoOn }
    var now: some View {
        VStack(spacing: 14) {
            if let m = music, !videoOn {
                // Never "Last played" from the reading kept from last time: only a fresh one says a song has stopped (gate A on
                // r7: open flat said "Last played" with ▶ over the song playing, for a second).
                let ended = !stale && model.songEnded(m)
                songStack(cover(Cover(url: URL(string: m.art)) { Color.clear }.opacity(ended ? 0.45 : stale ? 0.6 : 1)),
                          titles(m.title, [m.artist, m.album], caption: ended ? "Last played" : nil).matchedGeometryEffect(id: "titles", in: coverSpace, properties: .position),
                          MusicNowControls(music: m, compact: sideways).matchedGeometryEffect(id: "controls", in: coverSpace))
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { y in if atTop, abs(stackTop - y) > 1 { stackTop = y } }
                showOnTV
            } else if stale || model.status == nil {
                // Not yet heard from the TV: nothing said rather than a guess (12-16 review: "A video is on the TV" showed
                // for a second on opening, before the song).
                Color.clear.frame(height: 220)
            } else {
                quiet
            }
        }
        .frame(maxWidth: .infinity)
        .settledAnimation(.easeOut(duration: 0.3), value: hasSong)
    }
    // Nothing from Mint now: said plainly, with the way to start something right under it (his last albums, and Search).
    var quiet: some View {
        VStack(spacing: 10) {
            Text(videoOn ? "A video is on the TV" : "No music playing").font(.title3.weight(.semibold))
            Text(videoOn ? "Its controls are on the Remote." : showsRecent ? "Tap something you played lately, or find a song in Search." : "Find a song, album or artist in Search.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack(spacing: 10) {
                if videoOn { Button { model.tick(); model.tab = 0 } label: { Label("Remote", systemImage: "av.remote") }.buttonStyle(.bordered) }
                Button { model.tick(); model.tab = 6 } label: { Label("Search music", systemImage: "magnifyingglass") }.buttonStyle(.bordered)
            }
            .tint(TVLook.accent).padding(.top, 4)
        }
        .padding(.vertical, 20)
    }
    @ViewBuilder func songStack(_ art: some View, _ names: some View, _ controls: some View) -> some View {
        if sideways {
            HStack(alignment: .center, spacing: 20) {
                art
                VStack(spacing: 0) { names; controls.padding(.top, 12) }.frame(maxWidth: .infinity)
            }
        } else {
            VStack(spacing: 0) {
                art
                VStack(spacing: 0) { names.padding(.top, 20); controls.padding(.top, 12) }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in if abs(under - h) > 1 { under = h } }
            }
        }
    }
    static let underCover: CGFloat = 20 + 54 + 12 + 40 + 10 + MusicTransport.play
    static let coverFoot: CGFloat = 16
    static let paneTop: CGFloat = 6
    func cover(_ c: some View) -> some View {
        // As wide as the column, and as tall as the screen leaves it once the names, bar and keys have their room
        // (2026-11-21: a 280 pt cover inset in a 336 pt column was "terrible").
        let below = sideways ? 0 : (under > 0 ? under : Self.underCover)
        let measured = visibleBottom > 0 && stackTop > 0 ? visibleBottom - stackTop : seen
        var room = measured > 0 ? max(120, measured - below - Self.coverFoot) : .infinity
        // Beside the names and keys (folded sideways), the cover gives up width first, so the bar, its times and the keys
        // fit whole (gate B on r2: repeat, "-2:17" and Up next cut by the right edge).
        if sideways, pageWidth > 0 { room = min(room, (pageWidth - 40) * 0.4) }
        return c.aspectRatio(1, contentMode: .fit).frame(maxWidth: room, maxHeight: room)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .matchedGeometryEffect(id: "cover", in: coverSpace)
            .shadow(color: .black.opacity(0.45), radius: 22, y: 12)
            .frame(maxWidth: sideways ? nil : .infinity)
    }
    // The song's name and who it's by at the left under the cover, as Apple Music sets them; Up next beside them.
    func titles(_ title: String, _ more: [String], caption: String? = nil) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                // A song that has run out is what played last, not what's on (Q-TV-18, director 12-02).
                if let caption { Text(caption).font(.footnote.weight(.semibold)).foregroundStyle(.secondary) }
                Text(title).font(.title2.weight(.bold)).lineLimit(2)
                // Two lines rather than cut ("Sample Albu…" beside Up next's thumbnail, gate B on r2).
                Text(more.filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            PlayModes(keys: [.upNext], size: MusicTransport.mode)
        }
        .contentTransition(.opacity)
        .settledAnimation(.easeInOut(duration: 0.25), value: title)
    }
    // Brings Mint's screen for this song to the front of the TV; it sends nothing, the song is already the TV's.
    @ViewBuilder var showOnTV: some View {
        // Only once the TV has said what's in front: from the kept reading it showed for a moment and went (gate A on r7).
        if !model.staleStatus, model.status?.app != MediaSource.mint.pkg, model.nowMusic != nil {
            Button { model.tick(); model.post("music-now") } label: { Label("Show the song on the TV", systemImage: "tv") }
                .font(.footnote.weight(.medium)).foregroundStyle(.secondary).frame(minHeight: 44)
        }
    }
    // Up next's one curve, opening and closing, from the key and from the list's own close alike.
    static let queueSpring = Animation.spring(response: 0.42, dampingFraction: 0.86)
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
    // The player with Up next open in its place (one column).
    @ViewBuilder func queueMode(_ m: TVStatus.Music) -> some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                Cover(url: URL(string: m.art)) { Color.white.opacity(0.08) }
                    .aspectRatio(1, contentMode: .fit).frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .matchedGeometryEffect(id: "cover", in: coverSpace)
                titles(m.title, [m.artist, m.album], caption: !stale && model.songEnded(m) ? "Last played" : nil)
                    .matchedGeometryEffect(id: "titles", in: coverSpace, properties: .position)
            }
            MusicNowControls(music: m)
                .matchedGeometryEffect(id: "controls", in: coverSpace)
            // Comes up from the foot on the same spring as the cover's move: inserted with its page, its own transition never
            // ran, and the list stood at its final place in the first frame (gate A on r8, q-u1 16.002 s).
            RisingList { QueueList(dismiss: { withAnimation(Self.queueSpring) { showing.on = false } }) }
        }
        .padding(.horizontal, 20).padding(.top, 6)
    }
    // The page that goes, gone in the frame the other comes: removed with no transition it stayed drawn for the whole spring
    // under the one coming, so the title showed twice ("Sampl Sample Song"), two Up next keys sat side by side, a small cover
    // inside the big one and the transport over the list (gate A on r8, q-u1 16.002-16.382 s). The cover, names and keys
    // that move are the coming page's own, carried from the going page's places by their matched geometry.
    static let goneAtOnce = AnyTransition.opacity.animation(nil)
    var body: some View {
        Group {
            // One copy of the cover, the names and the keys at any moment, each moved by its matched geometry on the one spring,
            // and only the queue list itself coming and going: the two pages crossfading drew the cover, the names and the
            // keys twice over, ghosted (gate A on r7, real-q-mid).
            if !panes, showing.on, hasSong, let m = music {
                queueMode(m).transition(.asymmetric(insertion: .identity, removal: Self.goneAtOnce))
            } else if panes {
                FoldSplit {
                    ScrollView { now.padding(.horizontal, 20).padding(.top, Self.paneTop).padding(.bottom, 20) }.modifier(MusicSeenHeight(seen: $seen)).modifier(MusicVisible(bottom: $visibleBottom, atTop: $atTop)).backToTop()
                } right: {
                    // Open flat, Up next is the right pane's while it's open.
                    if showing.on, hasSong {
                        QueueList(dismiss: { withAnimation(Self.queueSpring) { showing.on = false } }).padding(.horizontal, 20).padding(.top, Self.paneTop)
                    } else {
                        ScrollView { belowPlayer.padding(.horizontal, 20).padding(.top, Self.paneTop).padding(.bottom, 20) }.backToTop().modifier(PaneFoot())
                    }
                }
            } else {
                ScrollView {
                    VStack(spacing: 32) {
                        now.padding(.horizontal, 20)
                        belowPlayer.padding(.horizontal, 20)
                    }
                    .padding(.bottom, 16)
                }
                .transition(.asymmetric(insertion: .identity, removal: Self.goneAtOnce))
                .modifier(MusicSeenHeight(seen: $seen))
                .modifier(MusicVisible(bottom: $visibleBottom, atTop: $atTop))
                .modifier(MusicWidth(width: $pageWidth))
                .backToTop()
            }
        }
        .environment(\.keysInScroll, true)
        .animation(Self.queueSpring, value: showing.on)
        // Leaving the tab closes Up next, so Music opens on the player next time.
        .onDisappear { showing.on = false }
    }
}

// Up next's list rising from the foot as its page comes in: placed below, then moved up on the queue's spring.
private struct RisingList<C: View>: View {
    @ViewBuilder let content: () -> C
    @State private var up = false
    var body: some View {
        GeometryReader { g in
            content().frame(width: g.size.width, height: g.size.height)
                .offset(y: up ? 0 : g.size.height + 40)
        }
        .onAppear { withAnimation(MusicTab.queueSpring) { up = true } }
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
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY - $0.safeAreaInsets.bottom } action: { y in if abs(bottom - y) > 1 { bottom = y } }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < 2 } action: { _, t in if atTop != t { atTop = t } }
    }
}
private struct MusicWidth: ViewModifier {
    @Binding var width: CGFloat
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in if abs(width - w) > 1 { width = w } }
    }
}
