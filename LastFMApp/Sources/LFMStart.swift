import SwiftUI

// Start: him (Richard, 2026-11-14: "i feel like start should be like my profile image with my stats"). A Zune
// panorama under his name: his face and his figures first (scrobbles, artists, albums, tracks, the streak, this week
// against his usual, his listening time), then what's playing or his day, then lately (what he's on repeat with, his
// canon, what's taking over, what's new, his clock), then his story across the years. What were the Now and You tabs,
// moved to where they belong, nothing dropped: Now's week glance is this week's card and "on repeat".
// Open flat his face and figures hold the left pane and the other three sections pan on the right.
struct ProfileHub: View {
    let start: Int
    @Environment(\.paneLayout) private var pane
    @Environment(\.horizontalSizeClass) private var size
    @State private var page: Int
    @State private var lies = Lies()
    init(start: Int) { self.start = start; _page = State(initialValue: min(max(start, 0), 3)) }
    private var store: Store { Store.shared }
    private var sync: HistorySync { HistorySync.shared }
    private var links: Links { Links.shared }
    var body: some View {
        GeometryReader { g in
            let sideways = lies.see(g).sideways
            if pane {
                // Open flat, a Windows 8.1 hub under his name (fable-audit-1209 fix 3).
                W8Hub(title: ProfileHead.name, sections: [Panel(0, "profile") { stats(wide: false) }, lately, story, friends], width: { $0 == 0 ? 440 : 520 }, start: page)
            } else if pane {
                FoldSplit {
                    Page {
                        VStack(alignment: .leading, spacing: S.head) {
                            AppTitle(text: "profile").turnstile(0)
                            HubTitle(text: ProfileHead.name, size: WP.pt(80), least: 0.3).turnstile(0)
                            stats(wide: false).turnstile(1)
                        }.padding(.top, S.head)
                    }
                } right: {
                    Pager(.pivot, title: " ", page: Binding(get: { max(page, 1) }, set: { page = $0 }), top: 0, panels: [lately, story])
                }
            } else {
                // A pivot of three, his own first: him and his figures, what's moving him lately, his story. Every name
                // a tap away; what's on now has its own hub (home's tile), his day and every play are history.
                // His name big over the names, as a page title; the pivot's items short lowercase words (WP7).
                // His name small, in capitals, on Back's line, as a person's card in Windows Phone's People hub and as every other
                // pivot here ("NOW PLAYING", "CHARTS"); then the names: one big line. It stood big right on top of them, two
                // big lines with nothing between (12-24: "some layout stuff is just ridiculous"; 12-23: "elements r too big …
                // doesnt fit WP conventions"). This replaces the big name of 11-27 ("profile should be like big text on top").
                Pager(.pivot, title: ProfileHead.name, page: $page, top: 0,
                      panels: [Panel(0, "profile") { stats(wide: size == .regular && !sideways) }, lately, story, friends])
            }
        }
        // The ask's keyboard goes as his page scrolls, or with a tap anywhere but the field (the tap only listens while
        // the keyboard is up).
        .scrollDismissesKeyboard(.interactively)
        .simultaneousGesture(SpatialTapGesture(coordinateSpace: .global).onEnded { v in
            if !AskKeyboard.shared.field.contains(v.location) { AskKeyboard.shared.dismiss() }
        }, including: AskKeyboard.shared.up ? .all : .subviews)
        .onChange(of: links.panel) { _, p in if let p { page = p; links.panel = nil } }
        // Claude's pieces that are due, once his whole history is in (each at most daily, only when it has moved).
        .task(id: sync.complete) { await Taste.shared.refresh() }
    }

    // Lazy, as every long pivot page: the Pager builds its other pages and the wrap's copies at rest, and as plain stacks
    // every card of every page was laid out at once (2-3 s with the main thread held, ~3 s after the profile opened, and
    // swipes at 34-47 fps; profile run 1). Only a page's first screen is built until he scrolls.
    private func stats(wide: Bool) -> some View {
        LazyVStack(alignment: .leading, spacing: S.section) {
            ProfileHead().padding(.horizontal, S.margin)
            if store.trouble { TroubleNote().padding(.horizontal, S.margin).clearOfStrip() }
            if wide {
                // Open upright there's room beside the count: today so far and who's on repeat (it was one number in
                // half a page; review 2026-11-14, item 21).
                HStack(alignment: .top, spacing: S.figures) {
                    Totals()
                    Spacer(minLength: 0)
                    TodayGlance(covers: 4).frame(width: 232, alignment: .leading)
                }
                .padding(.horizontal, S.margin)
            } else {
                Totals().padding(.horizontal, S.margin)
            }
            // Zune's Quickplay: his week's albums as a mosaic of covers, the most played the big tile.
            RotationMosaic().padding(.horizontal, S.margin)
            StreakCard().padding(.horizontal, S.margin)
            // The first read, while it runs, under his figures rather than over them: his stats come first.
            if !sync.complete { YearsSection().id("reading") }
            // Below the first screen: drawn once the page has turned in.
            Later {
                VStack(alignment: .leading, spacing: S.section) {
                    PaceCard().padding(.horizontal, S.margin)
                    MilestoneCard().padding(.horizontal, S.margin)
                    TimeCard()
                    // What his listening says, in words, and a question about it.
                    TastePortrait()
                    TasteAsk()
                }
            }
        }
    }

    // This week and what's moving him now.
    private var lately: Panel {
        Panel(1, "lately") {
            LazyVStack(alignment: .leading, spacing: S.section) {
                TasteWeekNote()
                WeekHub(title: "on repeat", list: store.insights.week)
                RisingCard().padding(.horizontal, S.margin)
                CanonCard().padding(.horizontal, S.margin)
                // A panorama when there are enough to run off the edge; one or two are a card, never a sparse row.
                if store.insights.discoveries.count >= 3 { WeekHub(title: "new to you", list: store.insights.discoveries) }
                else if !store.insights.discoveries.isEmpty { NewCard(list: store.insights.discoveries).padding(.horizontal, S.margin) }
                ClockCard().padding(.horizontal, S.margin)
            }
        }
    }

    // His friends and what each is playing (fable-audit-1209 §2 item 2; the site's following page): the song they're on or
    // last played, a tap opens it.
    private var friends: Panel {
        Panel(3, "friends") { FriendsList() }
    }

    // His story across the years, and all of it in months.
    private var story: Panel {
        Panel(2, "story") {
            LazyVStack(alignment: .leading, spacing: S.section) {
                // Always here: the story is made from the whole history, so until it's read the years being read are the
                // story so far, never a blank page (Richard's screenshot, 2026-11-14: "your story" and nothing under it).
                // His story, year by year, newest first: what each year was, in a sentence, then who led it (Richard,
                // 11-27, on the old page of covers and bare counts: "this looks bad and aimless"). The bars stand in while
                // his history is still being read; the deeper pieces follow the years.
                if store.deep.years?.isEmpty ?? true { YearsSection() } else { YearStories() }
                ErasSection().id("eras")
                RiverCard()
                RecordsSection()
                CarryCard()
                VolumeCard()
            }
        }
    }
}

// The song on now, or the last one, in a line under his face: what he most often opens the app to see, without a
// swipe. Tapping it goes to the rest of today (the hero, his day, every play).
struct NowStrip: View {
    @Environment(\.openRoute) private var open
    private var store: Store { Store.shared }
    var body: some View {
        if let s = store.shown {
            Button { open.hub(.nowPlaying, nil) } label: {
                HStack(spacing: S.gap) {
                    ArtView(s.art, px: 156, corner: 0).frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: S.pair / 2) {
                        HStack(spacing: 6) {
                            if s.nowPlaying, !store.trouble {
                                Text("now playing")
                            } else if s.nowPlaying {
                                // Last.fm gone: what it last said was playing, not live.
                                Text("Last played")
                            } else {
                                Text("Played \(when(s.date))")
                            }
                        }
                        .font(.zune(size: WP.pt(18))).textCase(.lowercase).foregroundStyle(Z.subtle).lineLimit(1)
                        Text(s.title).font(.zune(.title3, .light)).foregroundStyle(.white).lineLimit(1)
                        Text(s.artist).font(.zune(.subheadline)).foregroundStyle(S.soft).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                // Flat, hung from the page's edge like everything under it: a line of the page, not a pane of glass.
                .contentShape(Rectangle())
            }
            .buttonStyle(Press())
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens now playing")
        }
    }
}

// Where a link from a widget asks to go: the stack it should show (home under it, so Back always reaches home), and the
// section of a pivot. Set by the app's URL handler and taken up by RootView, which clears it.
@MainActor @Observable final class Links {
    static let shared = Links()
    var go: [Nav]?
    var panel: Int?

    // rotation://you, /now, /lately, /story, /charts?period=week, /scrobbling, /artist?name=, /album?artist=&album=,
    // /track?artist=&title=&album=&image=
    func open(_ url: URL) {
        guard url.scheme == LinkScheme.scheme else { return }
        let q = Dictionary((URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { a, _ in a }
        switch url.host() ?? "" {
        case "you": go = [.hub(.profile, 0)]; panel = 0
        case "now": go = [.hub(.nowPlaying, nil)]
        case "lately": go = [.hub(.profile, 1)]; panel = 1
        case "story": go = [.hub(.profile, 2)]; panel = 2
        case "history": go = [.hub(.history, nil)]
        case "discover": go = [.hub(.discover, nil)]
        case "scrobbling": go = [.hub(.scrobbling, nil)]
        case "charts":
            go = [.hub(.charts, nil)]
            switch q["period"] ?? "" {
            case "month": ChartsModel.shared.period = .days(30)
            case "year": ChartsModel.shared.period = .days(365)
            default: ChartsModel.shared.period = .days(7)
            }
        case "artist":
            if let n = q["name"], !n.isEmpty { go = [.page(Go(route: .artist(n), zoom: nil))] }
        case "album":
            if let a = q["artist"], let l = q["album"], !a.isEmpty, !l.isEmpty { go = [.page(Go(route: .album(a, l), zoom: nil))] }
        case "track":
            if let a = q["artist"], let t = q["title"], !a.isEmpty, !t.isEmpty {
                go = [.page(Go(route: .track(Scrobble.song(artist: a, title: t, album: q["album"] ?? "", image: q["image"].flatMap { $0.isEmpty ? nil : $0 })), zoom: nil))]
            }
        default: break
        }
    }
}

private struct FriendRowBesideBox: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { if on { content.clearOfBox() } else { content } }
}

struct FriendsList: View {
    private var friends: Friends { Friends.shared }
    @Environment(\.openRoute) private var open
    @Environment(\.w8Section) private var w8
    var body: some View {
        // A friend and what they play is a play in a list, so it keeps the lists' one measure folded and upright (PlayedRow,
        // #116: the cover 60 pt, the name 30 over a line of 19, rows 72 pt apart). It stood at 52, 26 over 15, and 64 (run
        // 185, walk-start-portrait 20 s). Open flat it is as it was (a Windows 8.1 hub's section).
        let side: CGFloat = w8 ? S.art : ListItem.art(false)
        LazyVStack(alignment: .leading, spacing: w8 ? S.row : 0) {
            if friends.heard.isEmpty {
                Text("Friends you follow on Last.fm show here, with what they're playing.").font(.zune(size: WP.pt(19))).foregroundStyle(Z.subtle)
            }
            ForEach(Array(friends.heard.enumerated()), id: \.element.id) { i, f in
                let song = Scrobble(id: "friend|\(f.name)|\(f.track)", title: f.track, artist: f.artist, album: "", image: f.image, date: nil,
                                    nowPlaying: f.now, loved: false, url: nil)
                // WP's People hub "what's new": the friend's name, what they're playing (listening now first), its cover. The
                // cover opens the artist; the rest opens the friend's own page (warden #71), their song first on it.
                HStack(spacing: S.gap) {
                    Opens(route: .artist(f.artist), zoom: "friend|\(f.name)") {
                        ArtView(song.art, px: 156, corner: 0).frame(width: side, height: side).zoomSource("friend|\(f.name)")
                    }
                    .accessibilityLabel(f.artist)
                Button { if PinMenu.shared.swallowsTap() { return }; open.friend(f.name) } label: {
                    HStack(spacing: S.gap) {
                        if w8 {
                            VStack(alignment: .leading, spacing: 2) {
                                // (A list's name in a Windows 8.1 section, 22, as every list beside it; it was 26.)
                                Text(f.name.lowercased()).font(ListItem.title(true)).foregroundStyle(.white).lineLimit(1)
                                Text((f.now ? "now: " : "") + f.track + " · " + f.artist).font(.zune(.subheadline)).foregroundStyle(S.soft).lineLimit(1)
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 0) {
                                // The name whole, as a list's names are (RowName's steps): a step smaller, then two lines.
                                ViewThatFits(in: .horizontal) {
                                    Text(f.name.lowercased()).font(ListItem.title(false)).lineLimit(1)
                                    Text(f.name.lowercased()).font(.zune(size: WP.pt(25.333), .light)).lineLimit(1)
                                    Text(f.name.lowercased()).font(.zune(size: WP.pt(25.333), .light)).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
                                }
                                .foregroundStyle(.white)
                                // The song and its artist; where both won't fit, the song alone (never dots).
                                ViewThatFits(in: .horizontal) {
                                    Text((f.now ? "now: " : "") + f.track + " · " + f.artist).lineLimit(1)
                                    Text((f.now ? "now: " : "") + f.track).lineLimit(2).multilineTextAlignment(.leading)
                                }
                                .font(ListItem.line(false)).foregroundStyle(Z.subtle)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(Tilt())
                }
                .padding(.vertical, w8 ? 0 : S.row / 2)
                // Its first rows end short of Back's box folded, as a played list's first rows do.
                .modifier(FriendRowBesideBox(on: !w8 && i < 3))
            }
        }
        .padding(.horizontal, S.margin)
        .task { await friends.load() }
    }
}
