import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// Today in figures: plays, listening time (once enough lengths are known), artists, and the streak it keeps going.
struct TodayFigures: View {
    private var store: Store { Store.shared }
    var body: some View {
        let today = store.today
        VStack(alignment: .leading, spacing: S.inner) {
            VStack(alignment: .leading, spacing: S.pair) {
                Counting(today.count, key: "today").font(.zune(size: WP.pt(64), .thin)).monospacedDigit().foregroundStyle(.white)
                Text(today.count == 1 ? "play" : "plays").font(.zune(size: WP.pt(20))).foregroundStyle(Z.subtle)
            }
            .accessibilityElement(children: .combine)
            FigureGrid(items: [
                // Its place held while the time is worked out (it came in first and moved the three after it).
                (store.todaySecs.map { duration($0) } ?? "–", "listening"),
                (number(Set(today.map(\.artist)).count), Set(today.map(\.artist)).count == 1 ? "artist" : "artists"),
                // Albums, not the streak: the streak has its own card on the same screen (review 2026-11-14, item 2).
                { (n: Int) in (number(n), n == 1 ? "album" : "albums") }(Set(today.filter { !$0.album.isEmpty }.map { $0.artist + "\u{1F}" + $0.album }).count),
                // When his day's music began.
                today.first?.date.map { ($0.formatted(date: .omitted, time: .shortened).plainSpaces, "first play") },
            ].compactMap { $0 })
        }
    }
}

// The last song, when nothing is playing: a small still cover and when it was, opening the song's page.
struct LastPlayed: View {
    let s: Scrobble
    var body: some View {
        Opens(route: .track(s), zoom: "last|\(s.id)") {
            HStack(spacing: S.inner) {
ArtView(s.art, px: 300, corner: 10).frame(width: 80).zoomSource("last|\(s.id)")
                VStack(alignment: .leading, spacing: S.pair) {
                    // Whole on one line, never "Played 52 min…" (run 25, folded): the long way when it fits, else the time alone.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { Text("Played \(when(s.date))") }
                        HStack(spacing: 6) { Text(when(s.date)) }
                        Text(when(s.date))
                    }
                    .lineLimit(1)
                    // (The same three sizes as now playing's "played 2 min ago" and a list's row.)
                    .font(.zune(size: WP.pt(18))).textCase(.lowercase).foregroundStyle(Z.subtle)
                    Text(s.title).font(.zune(size: WP.pt(25.333), .light)).foregroundStyle(.white).lineLimit(2)
                    Text(s.artist).font(.zune(size: WP.pt(19))).foregroundStyle(Z.subtle).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .card()
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows the song")
    }
}

// His week at a glance on Now: plays so far, against his usual by now, and who he's played most, each opening its page.
struct WeekGlance: View {
    private var store: Store { Store.shared }
    var body: some View {
        let i = store.insights
        if let p = i.pace {
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: "this week")
                VStack(alignment: .leading, spacing: S.inner) {
                    HStack(alignment: .top, spacing: S.figures) {
                        Figure(value: number(p.now), label: "plays so far", size: WP.pt(30))
                        let against = Against(now: p.now, usual: p.usual)
                        if against.known { VStack(alignment: .leading, spacing: S.pair) {
                            HStack(spacing: 4) {
                                if let arrow = against.arrow { Text(arrow).font(.zune(.body)) }
                                Text(against.figure).font(.zune(size: WP.pt(30), .light)).monospacedDigit()
                            }
                            .foregroundStyle(.white)
                            Text(against.words).font(.zune(.subheadline)).foregroundStyle(S.soft)
                        }
                        .accessibilityElement(children: .combine) }
                        Spacer(minLength: 0)
                    }
                    if !i.week.isEmpty {
                        HStack(spacing: S.gap) {
                            ForEach(Array(i.week.prefix(5).enumerated()), id: \.element.id) { k, a in
                                // Covers only: five names cut short in a narrow card read as clutter.
                                Opens(route: .artist(a.name), zoom: "week|\(a.name)") {
                                    ArtView(ArtRef(artist: a.name, album: a.album, url: a.image), px: 200, corner: 8).zoomSource("week|\(a.name)")
                                }
                                .frame(maxWidth: 76)
                                .accessibilityLabel("\(k + 1). \(a.name), \(a.plays) plays")
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
                .card()
            }
            .padding(.horizontal, S.margin)
        }
    }
}

// Only after Last.fm hasn't answered for a while; a blip leaves nothing.
// Audit item 19 (build 92): it said "Showing what it last said" over an empty page (lfm-charts-down), which the page
// contradicted (2026-11-12: "check the logic, not just the looks"). Where nothing was kept it says so. And it can be put
// away (the 11-10 ruling: no note that stays without a way to dismiss it); put away, it stays away for half an hour.
struct TroubleNote: View {
    // Nothing kept to show under it.
    var nothing = false
    @State private var hide = TroubleHide.shared
    var body: some View {
        if !hide.hidden {
            // Words on the page, as Discover says it (19 pt, the subtle colour), and "hide" a word beside them: no grey band
            // (stills of 9747637, down / charts-down / now-down: the band with "hide" is not Windows Phone).
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                // Words only, wrapping inside its column (run 150 review B2: "and ther…" cut; F18: no SF glyphs).
                Text((Net.shared.online ? "Last.fm isn't answering" : "You're offline") + (nothing ? ", and there's nothing saved for this yet." : ". Showing what it last said."))
                    .font(.zune(size: WP.pt(19))).foregroundStyle(Z.subtle)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { withAnimation(Z.easeOut(0.25)) { hide.until = Date().addingTimeInterval(1800) } } label: {
                    Text("hide").font(.zune(size: WP.pt(19))).foregroundStyle(.white)
                        .frame(minWidth: 44, minHeight: 32).contentShape(Rectangle())
                }
                .buttonStyle(Tilt())
                .accessibilityLabel("Dismiss")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .transition(.opacity)
        }
    }
}
@MainActor @Observable final class TroubleHide {
    static let shared = TroubleHide()
    var until = Date.distantPast
    var hidden: Bool { Date() < until }
}

// WP7's indeterminate progress (the PerformanceProgressBar): five small dots in the accent crossing the page's top, quick
// in from the left, slow through the middle, quick out at the right, one after another. Never a centred wheel on an
// empty page (audit item 20: the system's activity wheel alone for seconds, scroll-foot 9.85-12.6 s).
// Its numbers are the toolkit's own (animation-sources D1, D2: Silverlight Toolkit WindowsPhone71 Themes/Generic.xaml, the
// PerformanceProgressBar template): the whole loop 4.4 s; each dot's run 2.5 s, a third of the width by 0.5 s
// (ExponentialEase out, exponent 1), two thirds by 2.0 s (linear), off the far edge by 2.5 s (ExponentialEase in, exponent 1),
// seen only for its run; the dots start 0.2 s apart; the bar fades in over 0.25 s. `wait`: how long the page has to be
// waiting before the dots show at all, 0.5 s (his 12-02 ruling: never at once); 0 where the caller has already waited.
// And they go over 0.75 s (D2). Most stand in the very place of what they wait for, and are taken off the page in the frame
// it arrives: then a copy of them, at the same point of its run, is left on the page for that fade, over what arrived,
// taking no room and no touch (DotsView.linger). In one frame under Reduce Motion.
struct WPDots: View {
    var wait = 0.5
    var body: some View {
        // Run by Core Animation in the render server (run 173, #42: as a Canvas redrawn every frame in a TimelineView
        // each loading page's dots drew on the main thread and waited on the render server's surfaces: pivot-charts-
        // portrait's 1,163 ms stall at launch was RBLayer display in wait_image_queue, seven stretches' dots at once).
        #if canImport(UIKit)
        DotsLayer(wait: wait)
            .frame(height: 12)
            .frame(maxWidth: .infinity)
            .allowsHitTesting(false)
            .accessibilityLabel("Loading")
        #else
        Color.clear.frame(height: 12)
        #endif
    }
}
#if canImport(UIKit)
private struct DotsLayer: UIViewRepresentable {
    let wait: Double
    func makeUIView(context: Context) -> DotsView { let v = DotsView(); v.wait = wait; return v }
    func updateUIView(_ v: DotsView, context: Context) {}
    final class DotsView: UIView {
        var wait = 0.5
        private var dots: [CALayer] = []
        private var laidFor: CGFloat = -1
        // The toolkit's figures, in seconds.
        private static let loop = 4.4, run = 2.5, inBy = 0.5, acrossBy = 2.0, apart = 0.2, fadeIn = 0.25
        // ExponentialEase with exponent 1, f(t) = (e^t - 1) / (e - 1), as a cubic through its end slopes (0.582 and 1.582);
        // off the true curve by 0.003 at most. Out is its mirror.
        private static let expIn = CAMediaTimingFunction(controlPoints: 1.0 / 3, 0.194, 2.0 / 3, 0.473)
        private static let expOut = CAMediaTimingFunction(controlPoints: 1.0 / 3, 0.527, 2.0 / 3, 0.806)
        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            clipsToBounds = true
            for _ in 0..<5 {
                let d = CALayer(); d.backgroundColor = UIColor(S.accent).cgColor
                d.bounds = CGRect(x: 0, y: 0, width: 4, height: 4)
                // Unseen except during its run.
                d.opacity = 0
                layer.addSublayer(d); dots.append(d)
            }
            // iOS takes every layer's animations away when the app leaves the screen: a page still waiting when he comes
            // back had no dots at all (so it was before the 12-23 pass as well). Laid out again on the way back.
            NotificationCenter.default.addObserver(self, selector: #selector(again), name: UIApplication.willEnterForegroundNotification, object: nil)
        }
        required init?(coder: NSCoder) { fatalError() }
        @objc private func again() { laidFor = -1; setNeedsLayout() }
        override func didMoveToWindow() { super.didMoveToWindow(); laidFor = -1; setNeedsLayout() }
        override func willMove(toWindow to: UIWindow?) {
            super.willMove(toWindow: to)
            if to == nil, window != nil, laidFor > 0, !UIAccessibility.isReduceMotionEnabled { linger() }
        }
        // Taken off the page while they showed: what they waited for has come. A copy stays for the toolkit's fade out, on
        // the page's scroll view, so it moves with the page, is cut by it and leaves with it (a page going away takes its
        // dots along, unseen). Dots on no scrolling page, and dots not seen (their wait not over, or under something that
        // is itself fading out, which is then their fade), leave none.
        private func linger() {
            var up = superview
            while let u = up, !(u is UIScrollView) { up = u.superview }
            guard let page = up else { return }
            var seen = Double(layer.presentation()?.opacity ?? layer.opacity)
            var above = layer.superlayer
            while let l = above, l !== page.layer {
                seen *= l.isHidden ? 0 : Double(l.presentation()?.opacity ?? l.opacity)
                above = l.superlayer
            }
            guard seen > 0.05 else { return }
            let ghost = CALayer()
            ghost.frame = convert(bounds, to: page)
            ghost.masksToBounds = true
            ghost.opacity = 0
            for d in dots {
                let c = CALayer()
                c.backgroundColor = d.backgroundColor; c.bounds = d.bounds; c.position = d.position; c.opacity = 0
                // The same run, begun at the same moment: each dot goes on from where it was.
                if let run = d.animation(forKey: "run")?.copy() as? CAAnimation { c.add(run, forKey: "run") }
                ghost.addSublayer(c)
            }
            let go = CABasicAnimation(keyPath: "opacity")
            go.fromValue = seen; go.toValue = 0; go.duration = DotsFade.hidden
            ghost.add(go, forKey: "go")
            page.layer.addSublayer(ghost)
            DispatchQueue.main.asyncAfter(deadline: .now() + DotsFade.hidden + 0.05) { ghost.removeFromSuperlayer() }
            HitchLog.shared.note("dots let go, fading")
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            let w = bounds.width
            guard window != nil, w > 0, w != laidFor else { return }
            // A new width (a fold, a turn) lays the runs out again without the wait: the dots were already showing.
            let first = laidFor < 0
            laidFor = w
            let start = layer.convertTime(CACurrentMediaTime(), from: nil) + (first ? wait : 0)
            if first {
                layer.removeAnimation(forKey: "show")
                let show = CABasicAnimation(keyPath: "opacity")
                show.fromValue = 0; show.toValue = 1; show.duration = Self.fadeIn
                show.beginTime = start; show.fillMode = .backwards
                layer.add(show, forKey: "show")
            }
            let l = Self.loop
            for (i, d) in dots.enumerated() {
                d.removeAllAnimations()
                d.position = CGPoint(x: 0, y: bounds.midY)
                let x = CAKeyframeAnimation(keyPath: "position.x")
                x.values = [0, w / 3, w * 2 / 3, w + 4, w + 4]
                x.keyTimes = [0, Self.inBy / l, Self.acrossBy / l, Self.run / l, 1].map { NSNumber(value: $0) }
                x.timingFunctions = [Self.expOut, CAMediaTimingFunction(name: .linear), Self.expIn, CAMediaTimingFunction(name: .linear)]
                let o = CAKeyframeAnimation(keyPath: "opacity")
                o.values = [1, 0]; o.keyTimes = [0, NSNumber(value: Self.run / l), 1]; o.calculationMode = .discrete
                let g = CAAnimationGroup()
                g.animations = [x, o]; g.duration = l; g.repeatCount = .infinity
                g.beginTime = start + Double(i) * Self.apart
                d.add(g, forKey: "run")
            }
        }
    }
}
#endif

// A song's name in the narrow room beside its cover: the largest size at which its longest word is whole. Folded,
// "Northbound" stood there as "Northboun" and, under it, "d" (12-24).
struct WholeWords: View {
    let text: String
    private var longest: String { text.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "/" }).map(String.init).max { $0.count < $1.count } ?? text }
    private func at(_ size: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            // The room asked for is the longest word's, no more: the name itself wraps in whatever it is given.
            Text(longest).font(.zune(size: size, .light)).lineLimit(1).fixedSize().hidden().accessibilityHidden(true)
            Text(text).font(.zune(size: size, .light)).foregroundStyle(.white).lineLimit(4).minimumScaleFactor(0.7)
                .frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
    }
    var body: some View { ViewThatFits(in: .horizontal) { at(34); at(29); at(25); at(22); at(19); at(16) } }
}

struct NowHero: View {
    enum Layout { case column, wide, short, stage }
    let layout: Layout
    // In a panorama the section's header names it and the hub's title is his; the artist is said in the words.
    var titled = true
    // Now playing's first page on the phone (12-24, "some layout stuff is just ridiculous"): Zune's now playing, the cover at
    // the left and beside it the song, its artist, its album and the heart; his figures with it are the one grid under
    // it (SongStats), so nothing of them is said here a second time, and the heart stands by the song, not at the far edge.
    var beside = false
    @Environment(\.pageWidth) private var pageWidth
    @Environment(\.openRoute) private var open
    // His history with the song on now: his plays of it and of the artist, and when he first heard it.
    @State private var depth: Depth?
    // The song the figures were worked out for: the last ones stay until the next song's are known, then swap in place
    // (run 39: "Your 605th play" left and came back as the song changed).
    @State private var depthSong: Scrobble?
    // Where the song's block sits on the first screen (measured once, at rest), its height, and the screen's height:
    // the name's band goes whole above the foot or wholly under it, never cut by it (run 33, folded at rest).
    @State private var heroTop: CGFloat?
    @State private var heroHeight: CGFloat = 0
    @State private var viewport: CGFloat = 0
    struct Depth: Equatable { let id: String; let track: Int; let artist: Int; let first: Int? }
    init(layout: Layout, titled: Bool = true, beside: Bool = false) { self.layout = layout; self.titled = titled; self.beside = beside; LaunchLog.mark("hero built") }
    private var store: Store { Store.shared }
    var body: some View {
        if let s = store.shown {
            let playing = s.nowPlaying
            VStack(alignment: .leading, spacing: S.head) {
                if titled {
                    HubTitle(text: s.artist, size: layout == .column || layout == .short ? WP.pt(72) : WP.pt(88))
                        .id(s.artist).transition(.opacity)
                }
                Group {
                    if beside {
                        // The cover a little under half the page (upright 300 of 669, folded about 170), the words in the rest.
                        HStack(alignment: .top, spacing: S.figures) {
                            art(s, playing).frame(width: layout == .short ? 250 : min(300, max(150, (pageWidth - S.margin * 2) * 0.42)))
                            words(s, playing, line: false, heartUnder: true)
                        }
                    } else if layout == .wide {
                        // Open upright: the cover with his history of the song beside it, and under it, on the page's left
                        // line, the song's name, artist and album across the page (12-23, thing 3: they stood under the
                        // figures at the right, and the cover had a hole under it).
                        VStack(alignment: .leading, spacing: S.inner) {
                            HStack(alignment: .top, spacing: S.figures) {
                                art(s, playing).frame(width: 300)
                                Group {
                                    if let d = depth, let ds = depthSong { FigureGrid(items: figures(ds, d, ds.nowPlaying)).contentTransition(.identity) }
                                }
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                            }
                            words(s, playing, line: false)
                        }
                    } else if layout == .short {
                        HStack(alignment: .bottom, spacing: S.figures) {
                            art(s, playing).frame(width: 250)
                            words(s, playing).padding(.bottom, 6)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: S.inner) {
                            art(s, playing).frame(maxWidth: layout == .stage ? 400 : 440)
                            words(s, playing)
                        }
                    }
                }
                .padding(.horizontal, S.margin)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .scrollView) } action: { r in
                    if heroTop == nil { heroTop = r.minY }
                    heroHeight = r.height
                }
                // Zune HD's Now Playing: the artist's name huge and faint, drifting while it plays. A band of its own
                // under the song, never behind its words (it ran through "Orchard Lights / Velvet Rooms", run 32), and
                // always whole in its pane. Gone when nothing plays.
                // Not in the now-playing hub, which sets it under the figures itself (NowPlayingHub.hero).
                if playing && titled {
                    let size: CGFloat = layout == .wide ? 110 : 84
                    MixName(text: s.artist, size: size, moving: !store.trouble)
                        .padding(.top, bandDrop(ceil(size * 1.2)) - S.pair)
                        .id(s.artist)
                }
            }
            .background { Color.clear.containerRelativeFrame(.vertical).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewport = $0 } }
            // A new song's words take the last one's place in one frame (it was iOS's spring over half a second, the two
            // songs' names melting through each other: the 12-23 rule, which is newer than lastfm.md:128's "crossfades the
            // hero"). The ground behind still changes colour in its own time.
            .animation(nil, value: s.id)
            .task(id: "\(s.id)|\(HistorySync.shared.complete)") {
                // Only from the whole of his history: a count from part of it would be a guess.
                guard HistorySync.shared.complete else { depth = nil; depthSong = nil; return }
                let median = LengthFill.shared.median
                let t = await HistoryDB.reader.story(artist: s.artist, track: s.title, median: median)
                let a = await HistoryDB.reader.story(artist: s.artist, median: median)
                // The figures fade in where there were none (a late value: 250 ms, linear; animation-sources A38). A new
                // song's take the last one's place in one frame: they were cross-faded, one song's counts through the other's.
                withAnimation(depth == nil ? .linear(duration: W8.fadeIn) : nil) {
                    depth = Depth(id: s.id, track: t.plays, artist: a.plays, first: t.first)
                    depthSong = s
                }
            }
        } else {
            VStack(alignment: .leading, spacing: S.head) {
                if titled { HubTitle(text: "listening", size: WP.pt(72)) }
                // Before the very first answer: a record turning slowly, never an empty box. (The symbol's own
                // rotation, not a timeline worked out thirty times a second.)
                Image(systemName: "opticaldisc").resizable().scaledToFit().foregroundStyle(.white.opacity(0.35))
                    .frame(width: 120).symbolEffect(.rotate, options: .repeating)
                    .frame(maxWidth: 400).aspectRatio(1, contentMode: .fit)
                    .background(.white.opacity(0.06), in: Rectangle())
                .padding(.horizontal, S.margin)
                .accessibilityLabel("Waiting for your listening")
            }
        }
    }
    // How far the band is let down: nothing when it fits whole above the screen's foot at rest (or starts below it
    // anyway), else enough to start it just under the foot.
    private func bandDrop(_ band: CGFloat) -> CGFloat {
        guard let top = heroTop, viewport > 0, heroHeight > 0 else { return 0 }
        let start = top + heroHeight + S.head - S.pair
        guard start < viewport, start + band > viewport - 8 else { return 0 }
        return viewport - start + 8
    }
    private func art(_ s: Scrobble, _ playing: Bool) -> some View {
        let tint = ArtStore.shared.palette(s.art)?.vivid.color ?? Palette.from(name: s.artist + s.album).vivid.color
        // Not a button: it opened the song's own page, which is this page under another name (now playing's first page has
        // all of it since 12-23). Press and hold it for what that page's head alone had: "pin to start".
        // One view across songs: it crossfades its own picture over the last one (no new view per cover, which
        // showed the stand-in between). Still, no breathing: a forever animation with a 38 pt shadow redrew the
        // hero every frame (run 39 review, fault 8).
        return ArtView(s.art, px: 1000, corner: 14)
            .pinsToStart(.page(PinRef(kind: .track, artist: s.artist, album: s.album, title: s.title, image: s.image))) { ArtView(s.art, px: 1000, corner: 14) }
            .accessibilityLabel("\(s.title) by \(s.artist)")
    }
    // Which play of the song this is. While it plays it isn't scrobbled yet, so it's one more than his plays so far.
    private func nth(_ d: Depth, _ playing: Bool) -> Int { d.track + (playing ? 1 : 0) }
    private func today(_ s: Scrobble, _ playing: Bool) -> Int {
        store.today.filter { !$0.nowPlaying && $0.artist == s.artist && $0.title == s.title }.count + (playing ? 1 : 0)
    }
    private static func ordinal(_ n: Int) -> String {
        let f = NumberFormatter(); f.numberStyle = .ordinal
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }
    private func figures(_ s: Scrobble, _ d: Depth, _ playing: Bool) -> [(String, String)] {
        let n = nth(d, playing), t = today(s, playing)
        return [
            (Self.ordinal(max(n, 1)), "play of this song"),
            t > 1 ? (Self.ordinal(t), "time today") : nil,
            d.artist > 0 ? (number(d.artist), "plays of the artist") : nil,
            d.first.map { (dateShort($0), "first played") },
        ].compactMap { $0 }
    }
    private func depthLine(_: Scrobble, _: Bool) -> String? {
        guard let d = depth, let s = depthSong else { return nil }
        let playing = s.nowPlaying
        let n = nth(d, playing), t = today(s, playing)
        // Lowercase, as every label beside it (run 157 early review: "First listen", "Your 4th play" beside "your plays").
        if n <= 1 { return "first listen" }
        // How many plays is the figures' to say, once (12-24: "your 2nd play" beside "1 your play"); here only what they don't.
        return t > 1 ? "\(Self.ordinal(t)) time today" : nil
    }
    private func words(_ s: Scrobble, _ playing: Bool, line: Bool = true, heartUnder: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: S.pair) {
            // Under the hub's own NOW PLAYING the status row is left out whole (gate 2a, item 15: a lone mark on its line).
            if titled || !playing || store.trouble {
            HStack(spacing: 7) {
                if playing, !store.trouble {
                    // Under the hub's own "NOW PLAYING" the bars alone say it: the words once, not twice.
                    if titled { Text("now playing") }
                } else if playing {
                    // Last.fm gone: what it last said was playing, not live bars over a song that may have ended (run 34).
                    Text("last played")
                } else {
                    Text("Played \(when(s.date))")
                }
            }
            // WP's label over the song: 18.667 px subtle, lowercase (fidelity-audit-1214 F3).
            .font(.zune(size: WP.pt(18))).textCase(.lowercase)
            .foregroundStyle(Z.subtle)
            .padding(.bottom, S.pair)
            }
            // The heart beside the song's name (fable-audit-1209 fix 7): love from here, at once.
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if heartUnder { WholeWords(text: s.title) } else { Text(s.title).font(.zune(.largeTitle, .light)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.8) }
                Spacer(minLength: 0)
                if !heartUnder { LoveHeart(artist: s.artist, title: s.title, initial: Loves.told(s.artist, s.title, s.loved), ringed: true).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 6 } }
            }
            // WP7's now playing: artist and album in Semilight, never bold (fidelity-audit-1214 F16: 25.333 px and 20 px subtle).
            Text(s.artist).font(.zune(.title2, .light)).foregroundStyle(.white).lineLimit(2)
            if !s.album.isEmpty { Text(s.album).font(.zune(.title3, .light)).foregroundStyle(Z.subtle).lineLimit(2) }
            // Beside the cover: the heart under the song it loves, on the words' own left line.
            if heartUnder { LoveHeart(artist: s.artist, title: s.title, initial: Loves.told(s.artist, s.title, s.loved), ringed: true).padding(.top, S.pair) }
            // A line of its own, its place held so the page doesn't jump when it's known.
            // Previous, play/pause, next while the song plays on this phone (fable-audit-1209 fix 7).
            NowTransport().padding(.top, S.pair)
            if line {
                Text(depthLine(s, playing) ?? " ").font(.zune(size: WP.pt(18))).monospacedDigit().foregroundStyle(Z.subtle)
                    .lineLimit(1).padding(.top, S.pair)
            }
        }
        .contentTransition(.opacity)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// His day so far, hour by hour, each play a little block in its cover's own colour, stacked up as they happened: a strip
// that looks like the music it counts. Hold and slide to see an hour's songs.
struct DaySection: View {
    // Leading the page (nothing playing): today's figures sit just above, so the head doesn't count the plays again.
    var lead = false
    private var store: Store { Store.shared }
    @State private var colours = 0          // bumped as covers' colours come in
    @State private var held: Int?
    @State private var beside = false
    @Environment(\.stripInset) private var strip
    @State private var landed = DaySection.shown
    @MainActor static var shown = false
    var body: some View {
        let plays = store.today
        let start = store.dayStart
        // Columns run from the hour his day begins, round to the hour before it.
        let slot = { (d: Date) in (Calendar.current.component(.hour, from: d) - start + 24) % 24 }
        let bySlot = Dictionary(grouping: plays) { slot($0.date ?? Clock.now) }
        let tallest = max(bySlot.values.map(\.count).max() ?? 1, 6)
        let nowSlot = slot(Clock.now)
        VStack(alignment: .leading, spacing: S.head) {
            SectionHead(text: "your day", trailing: plays.isEmpty || lead ? nil : "\(plays.count) \(plays.count == 1 ? "play" : "plays")")
            ZStack(alignment: .top) {
                GeometryReader { g in
                    let gap: CGFloat = 3
                    let w = (g.size.width - gap * 23) / 24
                    let h = g.size.height - 22
                    let unit = min(h / CGFloat(tallest), 9)
                    ZStack(alignment: .topLeading) {
                        // One hairline where the day is now; nothing for the hours not yet lived (12-23, thing 9: a pale box
                        // stood over the evening, and dots under it, and read as a drawing fault).
                        Rectangle().fill(.white.opacity(0.3)).frame(width: 1, height: h)
                            .offset(x: min(g.size.width - 1, CGFloat(nowSlot + 1) * (w + gap) - gap / 2))
                        HStack(alignment: .bottom, spacing: gap) {
                            ForEach(0..<24, id: \.self) { k in
                                column(bySlot[k] ?? [], slot: k, now: nowSlot, unit: unit, width: w, height: h)
                            }
                        }
                        .frame(height: h, alignment: .bottom)
                        ForEach([0, 6, 12, 18], id: \.self) { k in
                            Text(Self.hourLabel((start + k) % 24)).font(.zune(.caption2)).foregroundStyle(S.soft)
                                .fixedSize()
                                .offset(x: CGFloat(k) * (w + gap), y: h + 6)
                        }
                    }
                    .contentShape(Rectangle())
                    .holdToScrub { p in
                        guard let p else { held = nil; return }
                        let k = max(0, min(23, Int(p.x / (w + gap))))
                        if k != held {
                            #if os(iOS)
                            UISelectionFeedbackGenerator().selectionChanged()
                            #endif
                            // What a held hour says changes in one frame under the finger (words for words: a cut).
                            held = k
                        }
                    }
                }
                .frame(height: 132)
                // Clear of the strip's Back wherever the page has been scrolled to: asked by where the section rests (clearOfStrip),
                // it was drawn wide with the day scrolled up beside Back, and its edge and its hour were cut away (12-24).
                if let held { callout(bySlot[held] ?? [], hour: (start + held) % 24).padding(.trailing, beside ? strip + 8 : 0).offset(y: -8) }
            }
            .onGeometryChange(for: Bool.self) { [strip, foot = StripBox.bottom] g in
                strip > 0 && g.frame(in: .global).minY - 8 < foot
            } action: { beside = $0 }
            .id(colours)
        }
        .padding(.horizontal, S.margin)
        .task(id: plays.count) {
            // Each album's colour, once; most come from the disk at once.
            var changed = false
            for ref in Set(plays.map(\.art)) where ArtStore.shared.palette(ref) == nil {
                if await ArtStore.shared.palette(loading: ref) != nil { changed = true }
            }
            if changed { withAnimation(.linear(duration: W8.fadeIn)) { colours += 1 } }
        }
        .task {
            // The build's pose: an hour held, its songs showing.
            guard Pose.name == "scrub" else { return }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            // The hour he played most in, so the still shows what holding an hour says (it held 9 PM, empty: "Nothing played").
            let hours = Dictionary(grouping: store.today) { (Calendar.current.component(.hour, from: $0.date ?? Clock.now) - store.dayStart + 24) % 24 }
            held = hours.max { ($0.value.count, -$0.key) < ($1.value.count, -$1.key) }?.key
        }
        .onAppear {
            guard !landed else { return }
            if Pose.name == "nofall" { landed = true; Self.shown = true; return }
            // The blocks fall into place once, the first time the day is shown after launch; never on a return.
            Task { try? await Task.sleep(nanoseconds: 250_000_000); withAnimation(Ease.own(0.7)) { landed = true }; Self.shown = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your day: \(plays.count) plays")
    }
    static func hourLabel(_ h: Int) -> String {
        var c = DateComponents(); c.hour = h
        return (Calendar.current.date(from: c) ?? .now).formatted(.dateTime.hour()).plainSpaces
    }
    private func column(_ list: [Scrobble], slot hour: Int, now: Int, unit: CGFloat, width: CGFloat, height: CGFloat) -> some View {
        VStack(spacing: 1.5) {
            if hour == now, let p = Store.shared.nowPlaying {
                // The song on now, a bright bead on top. Still: a forever animation is main-thread work every frame (run 40).
                Rectangle().fill(colour(p)).frame(width: width, height: max(unit - 1.5, 3)).opacity(0.9)
            }
            ForEach(Array(list.reversed().enumerated()), id: \.element.id) { i, s in
                Rectangle()
                    .fill(colour(s))
                    .frame(width: width, height: max(unit - 1.5, 1.5))
                    .offset(y: landed ? 0 : -height - CGFloat(i) * 6)
                    .opacity(landed ? 1 : 0)
                    // The app's own (animation-sources C3), so no Windows figure: each block comes down fast and settles long
                    // on the phone's arriving curve (ExponentialEase 6 out), one after another; under Reduce Motion they are simply there. It was a spring that overshot.
                    .animation(Ease.own(0.6, after: Double(hour) * 0.018 + Double(list.count - i) * 0.008), value: landed)
            }
        }
        .frame(width: width, height: height, alignment: .bottom)
        .opacity(held == nil || held == hour ? 1 : 0.35)
    }
    private func colour(_ s: Scrobble) -> Color {
        (ArtStore.shared.palette(s.art) ?? Palette.from(name: s.artist + s.album)).vivid.color
    }
    private func callout(_ list: [Scrobble], hour: Int) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: -12) {
                ForEach(Array(list.suffix(4).reversed().enumerated()), id: \.element.id) { i, s in
                    ArtView(s.art, px: 120, corner: 5).frame(width: 38)
                        .overlay { Rectangle().strokeBorder(.black.opacity(0.5), lineWidth: 1) }
                        .zIndex(Double(10 - i))
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(list.isEmpty ? "nothing played" : "\(list.count) \(list.count == 1 ? "play" : "plays")").font(.zune(.subheadline))
                Text(list.last.map { "\($0.artist)" } ?? Self.hourLabel(hour)).font(.zune(.footnote)).foregroundStyle(S.soft).lineLimit(1)
            }
            Spacer(minLength: 0)
            Text(Self.hourLabel(hour)).font(.zune(.subheadline)).monospacedDigit().foregroundStyle(S.soft)
        }
        .padding(10)
        // Black under it: the tall bars showed through its words.
        .background(Color.black.opacity(0.88))
        .wpButton()
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }
}

// Every scrobble, newest first, under the day it was played; more come as he nears the end. Three or more in a row
// from one album are one row (the album, how many songs, when), which opens in place to its songs: an album played
// through no longer floods the list with one cover (review 2026-11-14, item 24).
struct RecentSection: View {
    // The last song is already the card above (nothing playing): the list starts at the one before it.
    var skipFirst = false
    @State private var open: Set<String> = []
    @Environment(\.w8Section) private var w8
    private var store: Store { Store.shared }
    private enum Item: Identifiable {
        case one(Scrobble), run([Scrobble])
        var id: String { switch self { case .one(let s): return s.id; case .run(let r): return "run|" + (r.last?.id ?? "") } }
    }
    private func items(_ list: [Scrobble]) -> [Item] {
        var out: [Item] = [], run: [Scrobble] = []
        func flush() {
            if run.count >= 3 { out.append(.run(run)) } else { out.append(contentsOf: run.map { .one($0) }) }
            run = []
        }
        for s in list {
            if let f = run.first, !s.nowPlaying, !s.album.isEmpty, f.album == s.album, f.artist == s.artist { run.append(s) }
            else { flush(); if s.nowPlaying || s.album.isEmpty { out.append(.one(s)) } else { run = [s] } }
        }
        flush()
        return out
    }
    var body: some View {
        let all = skipFirst ? Array(store.recent.dropFirst()) : store.recent
        let groups = Dictionary(grouping: all) { Calendar.current.startOfDay(for: $0.date ?? Clock.now) }
        let days = groups.keys.sorted(by: >)
        let lastID = store.recent.last?.id
        let high = Set(days.first.map { items(groups[$0] ?? []).prefix(3).map(\.id) } ?? [])
        // The films open the newest album played through by name (worked out for them alone).
        let aim = LaunchLog.on ? days.first.flatMap { d in items(groups[d] ?? []).first { $0.id.hasPrefix("run|") }?.id } : nil
        LazyVStack(alignment: .leading, spacing: 0) {
            // ("recent" stood here under "all plays" and over "today": three heads for one list.)
            if skipFirst { SectionHead(text: "earlier", restatesHub: true).padding(.bottom, S.head) }
            ForEach(days, id: \.self) { day in
                // A day heads its plays as a group's name: PhoneTextGroupHeaderStyle, 32 px Semilight in the subtle colour (it was
                // 25, under the 30 of the names below it); open flat the section header's own size.
                Text(dayName(day)).font(.zuneLower(size: w8 ? 27 * W8.unit : S.large)).foregroundStyle(Z.subtle)
                    .padding(.top, day == days.first ? 0 : S.section).padding(.bottom, S.row / 2)
                ForEach(items(groups[day] ?? [])) { item in
                    switch item {
                    case .one(let s):
                        TrackRow(s: s, high: high.contains(item.id)).onAppear { if s.id == lastID { Task { await store.loadMore() } } }
                    case .run(let r):
                        let on = open.contains(item.id)
                        RunRow(run: r, open: on, high: high.contains(item.id)) { withAnimation(Ease.room) { if on { open.remove(item.id) } else { open.insert(item.id) } } }
                            .onAppear { if r.contains(where: { $0.id == lastID }) { Task { await store.loadMore() } } }
                            .modifier(FilmAim(name: item.id == aim ? "run1" : ""))
                        if on { ForEach(r) { s in TrackRow(s: s).padding(.leading, S.gap).transition(.opensInPlace) } }
                    }
                }
            }
            // The phone's dots, as every other wait (it was iOS's spinner).
            if store.loadingMore { WPDots().padding(.top, S.inner) }
        }
        .padding(.horizontal, S.margin)
    }
}

// An album played through: its cover, how many songs, and when, opening in place to the songs.
struct RunRow: View {
    let run: [Scrobble]        // newest first
    let open: Bool
    var high = false
    @Environment(\.pageWidth) private var pageWidth
    @Environment(\.w8Section) private var w8
    let toggle: () -> Void
    var body: some View {
        if let newest = run.first, let oldest = run.last {
            Button { if PinMenu.shared.swallowsTap() { return }; toggle() } label: {
                // The same row as a song's (PlayedRow), its songs and their time on the line, WP's word at its end.
                // The word says what the press does: it read "more" under an album's name, and the press opened no album.
                // Beside Back, folded, "6 songs · 9:18 – 9:38 PM" was cut to "9:18 – 9:…" (run 185, history's first row): where
                // the whole line won't fit, the times alone (the songs are counted when it opens).
                row(newest, oldest)
            }
            .buttonStyle(Press())
            .accessibilityElement(children: .combine)
            // Press and hold: the album's own menu, "open album" first (the press shows its songs; the album itself was two
            // presses further, through one of them).
            .pinsToStart(.album(PinRef(kind: .album, artist: newest.artist, album: newest.album, image: newest.image))) { row(newest, oldest) }
            .accessibilityHint(open ? "Hides the songs" : "Shows the songs")
        }
    }
    private func row(_ newest: Scrobble, _ oldest: Scrobble) -> some View {
        PlayedRow(title: newest.album, line: "\(run.count) songs · " + (pageWidth >= 560 || w8 ? newest.artist : Self.span(oldest.date, newest.date)),
                  lineShort: pageWidth >= 560 || w8 ? nil : Self.span(oldest.date, newest.date),
                  mark: pageWidth >= 560 && !w8 ? Self.span(oldest.date, newest.date) : nil, more: open ? "hide" : "show", high: high) {
            ArtView(newest.art, px: 156, corner: 6)
        }
    }
    // "3:02 – 3:39 PM": the first time without its AM or PM when both share it.
    static func span(_ a: Date?, _ b: Date?) -> String {
        guard let a, let b else { return "" }
        let fa = a.formatted(date: .omitted, time: .shortened).plainSpaces, fb = b.formatted(date: .omitted, time: .shortened).plainSpaces
        let pa = fa.split(separator: " "), pb = fb.split(separator: " ")
        if pa.count == 2, pb.count == 2, pa[1] == pb[1] { return "\(pa[0]) – \(fb)" }
        return "\(fa) – \(fb)"
    }
}

struct TrackRow: View {
    let s: Scrobble
    var high = false
    var body: some View {
        // Opened as every other row is (Opens): a swipe's lift opens nothing, and press and hold has "love" and "pin to start"
        // (fable-audit-1209 fix 7; 12-08 pinning from the thing's own menu).
        Opens(route: .track(s), zoom: "recent|\(s.id)") {
            PlayedRow(title: s.title, line: s.artist, mark: s.nowPlaying ? "now" : s.date?.formatted(date: .omitted, time: .shortened).plainSpaces,
                      loved: Loves.shared.loved(s.artist, s.title, fallback: Loves.told(s.artist, s.title, s.loved)), high: high) {
                ArtView(s.art, px: 156, corner: 6).zoomSource("recent|\(s.id)")
            }
        }
        .accessibilityElement(children: .combine)
    }
}
