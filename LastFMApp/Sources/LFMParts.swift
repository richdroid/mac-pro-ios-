import SwiftUI
import Charts

// The pieces every tab and page shares: how a tap opens a page, the rows and panoramas of covers, movement marks,
// chips, a tide of plays over the years, and the ways out (Apple Music, Last.fm).

// How a page is opened on the tab's stack: one object per tab for its whole life, so the value handed down never changes.
// It was a closure made afresh each time the tab's stack changed, which SwiftUI can't compare: every row, cover and hero
// that reads it was built again on every push and every Back, inside the transition (run 49 gate: 380-1600 ms gaps).
final class OpenRoute: Equatable, @unchecked Sendable {
    var go: (Go) -> Void = { _ in }
    // A hub (now playing, a section of the menu), from anywhere: pushed on the one stack, with Zune's turnstile.
    var hub: (Hub, Int?) -> Void = { _, _ in }
    // A tag's page (fable-audit-1209 §2 item 3: tags printed on pages went nowhere).
    var tag: (String) -> Void = { _ in }
    // The week's or month's report (ReportPage).
    var report: (Int) -> Void = { _ in }
    // A report on any stretch he chose: from, to, its name (#61).
    var span: (Int, Int, String) -> Void = { _, _, _ in }
    // A report on the stretch Charts stands on.
    var stretch: (Stretch) -> Void = { _ in }
    // His tags on a thing (warden #69), and the date picker page (#61).
    var tagEdit: (PinRef) -> Void = { _ in }
    var datePick: (Bool) -> Void = { _ in }
    var bio: (String) -> Void = { _ in }
    var friend: (String) -> Void = { _ in }
    // The stack's own opener, for what isn't a view (the hold menu's commands).
    @MainActor static weak var main: OpenRoute?
    // The library's search page (folded and upright; fidelity-audit-1214 F11).
    var search: () -> Void = {}
    // Charts' "any week" picker, a page on the stack (run 150 review B4).
    var weeks: () -> Void = {}
    func callAsFunction(_ g: Go) { go(g) }
    static func == (a: OpenRoute, b: OpenRoute) -> Bool { a === b }
}
private struct OpenRouteKey: EnvironmentKey { static let defaultValue = OpenRoute() }
extension EnvironmentValues {
    var openRoute: OpenRoute { get { self[OpenRouteKey.self] } set { self[OpenRouteKey.self] = newValue } }
}

// Anything that opens a page: an artist, album or track, from anywhere. With a cover to grow out of, the page zooms
// from it; else it slides in like any page.
// The cover a row showed for an artist as it was pressed: the artist's page opens on it in its first frame, never on a
// stand-in that the real cover replaces a moment later (run 44, tap-artist at 18.4 s).
@MainActor enum Seed { static var art: [String: ArtRef] = [:] }

struct Opens<C: View>: View {
    let route: Route
    var zoom: String? = nil
    var seed: ArtRef? = nil
    @ViewBuilder let label: () -> C
    @Environment(\.openRoute) private var open
    @State private var where_ = FrameBox()
    // Where the label draws the name, if it says (fliesName, LFMFlight.swift).
    @State private var name_ = NameSpot()
    var body: some View {
        Button {
            // The lift of a hold that opened its menu opens nothing (LFMPin.swift).
            if PinMenu.shared.swallowsTap() { return }
            // A pan's lift opens nothing (run 140 whole-app review, blocker 2: on a slow host a pan pushed an album), nor a
            // hold's whose menu is on its way; a lift before the menu was due is the tap (TouchClock.liftIsHolds).
            if TouchClock.shared.swiped || TouchClock.shared.liftIsHolds() { return }
            if case .artist(let a) = route, let seed { Seed.art[a] = seed }
            if case .album(let a, let l) = route, let seed, seed.url != nil { Seed.art[a + "|" + l] = seed }
            // The row itself lifts out as the page grows in (continuum, LFMTransit.swift).
            #if canImport(UIKit)
            let f = where_.frame
            if f.width > 0, f.height > 0, f.height < 240 { PushTurn.shared.continuumFrom = f }
            // Folded and upright its name flies to the page's title (LFMFlight.swift); open flat the row sinks under the finger.
            if f.width > 0, name_.rect.width > 4, !name_.text.isEmpty {
                PushTurn.shared.continuumName = NameFlight.Source(rect: name_.rect.offsetBy(dx: f.minX, dy: f.minY), text: name_.text, size: name_.size, weight: name_.weight)
            }
            #endif
            open(Go(route: route, zoom: zoom))
        } label: { label().environment(\.nameSpot, name_).environment(\.rowBox, nil).coordinateSpace(.named(opensSpace)).contentShape(Rectangle()).background(FrameProbe(box: where_).allowsHitTesting(false).accessibilityHidden(true)) }
            .buttonStyle(Press())
            // The row's one probe: open flat the press (W8TiltBody) and the hold (PinsToStart) read it too, where each had
            // a probe of its own on the same frame (three platform views a row, 1.3 ms each as a row is made).
            .environment(\.rowBox, where_)
            // Known to the touch watcher by its place, so what it opens is read as the finger comes down (Ahead, LFMTap.swift).
            .onAppear { Ahead.add(where_, route) }
            .onChange(of: route) { _, r in Ahead.add(where_, r) }
            // Press and hold: its menu, "pin to start" (WP7's ContextMenu; Richard, 12-08).
            .pinsToStart(.page(route.pin(seed: seed)), box: where_) { label() }
    }
}

// A cover that opens its page, the page growing out of it.
struct CoverButton: View {
    let route: Route
    let ref: ArtRef
    let source: String
    var px = 300
    var corner: CGFloat = 8
    var body: some View {
        Opens(route: route, zoom: source, seed: ref) { ArtView(ref, px: px, corner: corner).zoomSource(source) }
            .accessibilityLabel(label)
    }
    private var label: String {
        switch route {
        case .artist(let a): return a
        case .album(let a, let l): return "\(l) by \(a)"
        case .track(let s): return "\(s.title) by \(s.artist)"
        }
    }
}

// Up or down against the stretch before, or new to the chart. White, never coloured to mean good or bad.
struct MoveMark: View {
    let move: Move?
    var body: some View {
        Group {
            switch move {
            case .up(let n): HStack(spacing: 2) { Text("▲").font(.zune(size: 10)); Text("\(n)") }.accessibilityLabel("Up \(n)")
            case .down(let n): HStack(spacing: 2) { Text("▼").font(.zune(size: 10)); Text("\(n)") }.foregroundStyle(S.soft).accessibilityLabel("Down \(n)")
            case .new: NewMark()
            case .same: Text("–").font(.zune(size: 12)).foregroundStyle(S.soft.opacity(0.7)).accessibilityLabel("Same place")
            case nil: EmptyView()
            }
        }
        .font(.zune(.footnote)).monospacedDigit().foregroundStyle(S.soft)
    }
}

// New to a chart or to him: the word, small, lowercase, in the subtle grey (12-23, thing 8: it was the only bold in the app,
// in capitals nobody sourced).
struct NewMark: View {
    var body: some View {
        Text("new").font(.zune(.footnote)).foregroundStyle(S.soft).fixedSize()
            .accessibilityLabel("New")
    }
}

// A rank on a cover: the corner under it darkened, so the numeral reads on any picture (review 2026-11-14, item 8).
struct RankShade: View {
    var corner: CGFloat = 10
    var body: some View {
        RadialGradient(colors: [.black.opacity(0.62), .black.opacity(0.3), .clear], center: .bottomLeading, startRadius: 0, endRadius: 96)
            .clipShape(Rectangle())
            .allowsHitTesting(false)
    }
}

// One line of a chart or the library: rank and movement, the cover, its names, and his plays (and time).
// A list item's type (fidelity-audit-1214 F2): WP's two-line item, the title in PhoneTextLargeStyle (Semilight 32 px, here
// Light 30 pt) and one line under it in PhoneTextSubtleStyle (20 px, 19 pt, the subtle colour), no bold; open flat, in a
// Windows 8 hub section, the phone ramp is too big, so the old 20/15 there.
enum ListItem {
    // Open flat, Windows 8's list item (F30): the title Semibold and the line under it Regular, one size (its 11 pt, scaled
    // to the phone's page), the line in the subtle colour.
    // Run 174 review (#18): open flat the chart's rows read small and heavy beside Discover's large light ones; the app's
    // ramp is light everywhere (no bold), so the W8 item title is Windows 8.1's Subheader (20 pt Light, here 22) over the
    // regular line, one voice with the hubs' "for you" rows.
    static func title(_ w8: Bool) -> Font { w8 ? .zune(size: 22, .light) : .zune(size: 30, .light) }
    static func line(_ w8: Bool) -> Font { w8 ? .zune(size: 15) : .zune(size: 19) }
    static func art(_ w8: Bool) -> CGFloat { w8 ? S.art : 60 }
}

// MARK: - A row measured once
//
// A stack asks each thing in it for its size at no width, at any width, at every width it tries, and again as it is placed; and
// a row is stacks in stacks. Asked that way the choice between a name's three settings (RowName) was most of a row: 17 of the
// 33 ms a friends' row took to make, and the play button at its end, 5 ms by itself, added 10 by having the row measured
// again (12-23, on the Mac, built as shipped). Nothing here draws or chooses: what stands in a row, its sizes and its places
// are the stacks' own. `-rowOnce NO` asks as before (the bench's and the films' comparison).
enum RowOnce { nonisolated(unsafe) static var on = UserDefaults.standard.string(forKey: "rowOnce") != "NO" }

// Around a ViewThatFits: asked itself at the width it will have, and once at none. At a width its first choice fits in, and at
// no or any width, the answer is that first choice's size, so it isn't asked again; at next to none (a stack finding out how
// far a thing can be squeezed, never a width a row is drawn at) it is that size cut to the width.
struct AskedOnce: Layout {
    struct Cache { var ideal: CGSize?; var width: CGFloat?; var size = CGSize.zero }
    static let least: CGFloat = 40
    func makeCache(subviews: Subviews) -> Cache { Cache() }
    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = Cache() }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        guard let v = subviews.first else { return .zero }
        guard RowOnce.on else { return v.sizeThatFits(proposal) }
        let ideal = cache.ideal ?? v.sizeThatFits(.unspecified)
        cache.ideal = ideal
        guard let w = proposal.width, w < ideal.width else { return ideal }
        if w < Self.least { return CGSize(width: max(0, w), height: ideal.height) }
        if cache.width != w { cache.size = v.sizeThatFits(ProposedViewSize(width: w, height: nil)); cache.width = w }
        return cache.size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: RowOnce.on ? ProposedViewSize(width: proposal.width, height: nil) : proposal)
    }
    // Nothing a row holds sets a guide of its own across: said here, or the default places it all only to ask.
    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGFloat? { nil }
}

// A row and the button at its end, as an HStack stands them (the row's width is what the button and the space between
// leave, both centred), but the button is asked first and the row once.
struct RowEnd<Row: View, End: View>: View {
    let spacing: CGFloat
    @ViewBuilder let row: () -> Row
    @ViewBuilder let button: () -> End
    var body: some View {
        if RowOnce.on { RowEndLayout(spacing: spacing) { row(); button() } } else { HStack(spacing: spacing) { row(); button() } }
    }
}
struct RowEndLayout: Layout {
    let spacing: CGFloat
    struct Cache { var end: CGSize?; var width: CGFloat??; var row = CGSize.zero }
    func makeCache(subviews: Subviews) -> Cache { Cache() }
    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = Cache() }
    private func sizes(_ w: CGFloat?, _ subviews: Subviews, _ cache: inout Cache) -> (row: CGSize, end: CGSize, left: CGFloat?) {
        let end = cache.end ?? subviews[1].sizeThatFits(.unspecified)
        cache.end = end
        let left = w.map { max(0, $0 - spacing - end.width) }
        if cache.width != .some(left) { cache.row = subviews[0].sizeThatFits(ProposedViewSize(width: left, height: nil)); cache.width = .some(left) }
        return (cache.row, end, left)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let s = sizes(proposal.width, subviews, &cache)
        return CGSize(width: s.row.width + spacing + s.end.width, height: max(s.row.height, s.end.height))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        guard subviews.count == 2 else { return }
        let s = sizes(proposal.width, subviews, &cache)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY - s.row.height / 2), anchor: .topLeading, proposal: ProposedViewSize(width: s.left, height: nil))
        subviews[1].place(at: CGPoint(x: bounds.minX + s.row.width + spacing, y: bounds.midY - s.end.height / 2), anchor: .topLeading, proposal: .unspecified)
    }
    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGFloat? { nil }
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGFloat? { nil }
}

// A name in a list: one line at the list's size, a step smaller (WP's 25.333 px) when it is long, and only then two lines, so
// rows keep one height and a name is never cut (12-23, #116: "Winter Mirrors" wrapped at 32 px and every such row stood a
// line taller than the ones round it).
struct RowName: View {
    let text: String
    let w8: Bool
    init(_ text: String, w8: Bool) { self.text = text; self.w8 = w8 }
    var body: some View {
        AskedOnce { ViewThatFits(in: .horizontal) {
            Text(text).font(ListItem.title(w8)).lineLimit(1)
            Text(text).font(small).lineLimit(1)
            Text(text).font(small).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
        } }
        .foregroundStyle(.white)
        // What flies to the page's title when the row is tapped (LFMFlight.swift).
        .fliesName(text, size: w8 ? 22 : 30)
    }
    private var small: Font { w8 ? .zune(size: 19, .light) : .zune(size: 25.333, .light) }
}

// A play in a list, the same everywhere one is listed: History's day and all plays, a friend's lately, the scrobble log and
// what waits, his loved songs (Richard, 11-13: "spacin in what played … horrific"; #116: run 181 had rows of 72, 67.4, 67.2
// and 64 pt with covers of 60 and 52 and names of 30, 25 and 20). One measure, WP's two-line list item (F2, animation and
// type notes): the cover (or the time) 60 pt from the page's margin, 12 pt to the name, the name 30 over one line of 19 in
// the subtle grey, 6 pt above and below, so rows stand 72 pt apart.
// The time or state ends the row at the right margin; folded, where the side strip stands at the right, it follows the artist on
// the line under the name instead, so a list never has a column of times running under Back.
struct PlayedRow<Lead: View>: View {
    @Environment(\.w8Section) private var w8
    @Environment(\.stripInset) private var strip
    let title: String
    let line: String
    // What the line says where the whole of it won't fit (the first row beside Back, folded): never cut with dots.
    var lineShort: String? = nil
    var mark: String? = nil
    var markTint: Color = Z.subtle
    var loved = false
    // "more" / "less": an album's run, opening in place.
    var more: String? = nil
    // Among a page's first rows, which may stand beside the strip's clock and Back.
    var high = false
    // Folded, whether the time or state goes on the line at all (a loved song's date gives way to his plays there).
    var foldsMark = true
    @ViewBuilder let lead: () -> Lead
    var body: some View {
        let beside = strip > 0
        HStack(spacing: S.gap) {
            lead().frame(width: ListItem.art(w8), alignment: .leading)
            VStack(alignment: .leading, spacing: 0) {
                RowName(title, w8: w8)
                HStack(spacing: 0) {
                    if let lineShort {
                        AskedOnce { ViewThatFits(in: .horizontal) {
                            Text(line).lineLimit(1)
                            Text(lineShort).lineLimit(1)
                        } }
                        .foregroundStyle(Z.subtle)
                    } else {
                        Text(line.isEmpty ? " " : line).foregroundStyle(Z.subtle).lineLimit(1)
                    }
                    if beside, foldsMark, let mark { Text("  " + mark).foregroundStyle(markTint).lineLimit(1).fixedSize() }
                }
                .font(ListItem.line(w8)).monospacedDigit()
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            if loved { Image(systemName: "heart.fill").font(.system(size: 12)).foregroundStyle(S.accent).accessibilityLabel("Loved") }
            if !beside, let mark { Text(mark).font(ListItem.line(w8)).monospacedDigit().foregroundStyle(markTint).lineLimit(1).fixedSize() }
            if let more { Text(more).font(ListItem.line(w8)).foregroundStyle(Z.subtle).lineLimit(1).fixedSize() }
        }
        .frame(maxWidth: .infinity, minHeight: ListItem.art(w8), alignment: .leading)
        .modifier(HighRow(on: high && beside))
        .padding(.vertical, S.row / 2)
        .contentShape(Rectangle())
    }
}
private struct HighRow: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { if on { content.clearOfBox() } else { content } }
}

struct EntryRow: View {
    @Environment(\.w8Section) private var w8
    @Environment(\.stripInset) private var strip
    private var inLine: Bool { strip > 0 && trailing != nil && trailing != "new" }
    let e: Entry
    var showRank = true
    var context = "row"
    var trailing: String? = nil       // replaces the plays on the right (a date, when sorted by one)
    var peak: Int? = nil              // the list's most played: with it, each row draws its plays as a bar against that
    var music = false                 // the way to Apple Music at its end (Discover's rows)
    var body: some View {
        if music {
            RowEnd(spacing: 4) {
                row
            } button: {
                PlayRing(what: e.kind == .artists ? .artist : e.kind == .albums ? .album : .song, artist: e.artist, title: e.kind == .artists ? "" : e.title)
            }
            // Only a row beside Back's box ends short of it (its play button under Back); the rows below run the page's
            // width (Rediscover had every "years ago" row short of the strip, and its names cut for it).
            .clearOfBox()
        } else { row }
    }
    private var row: some View {
        Opens(route: e.route, zoom: "\(context)|\(e.id)", seed: e.art) {
            HStack(spacing: S.gap) {
                if showRank {
                    VStack(spacing: S.pair) {
                        Text("\(e.rank)").font(.zune(size: e.rank < 100 ? 28 : 19, .thin)).monospacedDigit().foregroundStyle(.white)
                            .lineLimit(1).minimumScaleFactor(0.6)
                        MoveMark(move: e.move)
                    }
                    .frame(width: 40)
                }
                ArtView(e.art, px: 156, corner: 6).frame(width: ListItem.art(w8)).zoomSource("\(context)|\(e.id)")
                VStack(alignment: .leading, spacing: 0) {
                    // Two lines before a name is ever cut short (review 2026-11-14, item 6: run 144 cut "Glass Har…" at WP's 32 px).
                    RowName(e.title, w8: w8)
                    // Folded, what a list says instead of plays ("last 2019", a date) follows the artist on this line, as the
                    // played lists' times do (PlayedRow): at the right it left the names too little room beside the strip.
                    // Where the artist and the year won't share the line the artist has it whole and the year stands under it:
                    // Rediscover's folded rows read "The Long After…2024" (run 185; nothing is cut short).
                    if inLine, let trailing {
                        AskedOnce { ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) {
                                if e.kind != .artists { Text(e.artist).lineLimit(1) }
                                Text(trailing).lineLimit(1).fixedSize()
                            }
                            VStack(alignment: .leading, spacing: 0) {
                                if e.kind != .artists { Text(e.artist).lineLimit(2).multilineTextAlignment(.leading) }
                                Text(trailing).lineLimit(1)
                            }
                        } }
                        .font(ListItem.line(w8)).monospacedDigit().foregroundStyle(Z.subtle)
                    }
                    else if e.kind != .artists { Text(e.artist).font(ListItem.line(w8)).foregroundStyle(Z.subtle).lineLimit(1) }
                    else if let s = e.secs { Text(duration(s)).font(ListItem.line(w8)).monospacedDigit().foregroundStyle(Z.subtle).lineLimit(1) }
                    if let peak, peak > 0, e.plays > 0 {
                        // His plays as a bar in the cover's colour against the list's most played: the row's width shows
                        // something (review 2026-11-14, item 17).
                        let tint = (ArtStore.shared.palette(e.art) ?? Palette.from(name: e.artist + e.album)).vivid.color
                        GeometryReader { g in
                            Rectangle().fill(tint).frame(width: max(4, g.size.width * CGFloat(e.plays) / CGFloat(peak)), height: 4)
                        }
                        .frame(height: 4).padding(.top, S.pair)
                        .accessibilityHidden(true)
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 8)
                // His plays, the number alone (the list says what it counts); sorted by a date, the date leads.
                if !inLine { VStack(alignment: .trailing, spacing: S.pair / 2) {
                    Text(trailing ?? number(e.plays)).font(.zune(.title3, .light)).monospacedDigit().foregroundStyle(.white)
                    if trailing != nil, e.plays > 0 { Text(plays(e.plays)).font(.zune(.caption)).monospacedDigit().foregroundStyle(S.soft) }
                }
                .fixedSize()
                .accessibilityLabel(trailing.map { "\($0), \(plays(e.plays))" } ?? plays(e.plays)) }
            }
            .padding(.vertical, S.row / 2)
        }
        .accessibilityElement(children: .combine)
    }
}

// A panorama: big covers in a row that runs off the edge, Zune's way.
struct Panorama: View {
    let title: String
    var trailing: String? = nil
    let items: [Entry]
    var ranks = false
    // Tiles whatever the count (a thread of two artists is the same thing as one of five).
    var tiles = false
    var caption: (Entry) -> String = { "\(number($0.plays)) \($0.plays == 1 ? "play" : "plays")" }
    @Environment(\.pageBleed) private var bleed
    var body: some View {
        if !items.isEmpty && items.count < 3 && !tiles {
            // One or two: rows, never a sparse panorama.
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: title, trailing: trailing)
                VStack(spacing: 0) { ForEach(items) { e in EntryRow(e: e, showRank: false, context: title) } }
            }
            .padding(.horizontal, S.margin)
        } else if !items.isEmpty {
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: title, trailing: trailing).padding(.horizontal, S.margin)
                TileGrid(items: items) { k, e, w in tile(k, e, w) }
            }
        }
    }
    private func tile(_ k: Int, _ e: Entry, _ side: CGFloat) -> some View {
        Opens(route: e.route, zoom: "\(title)|\(e.id)") {
            VStack(alignment: .leading, spacing: S.pair) {
                ZStack(alignment: .bottomLeading) {
                    ArtView(e.art, px: 400, corner: 10).frame(width: side).zoomSource("\(title)|\(e.id)")
                    if ranks {
                        RankShade().frame(width: side, height: side)
                        Text("\(k + 1)").font(.zune(size: min(72, side * 0.5), .thin)).foregroundStyle(.white)
                            .offset(x: -2, y: 18)
                    }
                }
                .padding(.bottom, ranks ? S.gap : S.pair)
                Text(e.title).font(.zune(.subheadline)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.leading).fliesName(e.title, size: 15, .regular)
                Text(caption(e)).font(.zune(.footnote)).monospacedDigit().foregroundStyle(S.soft).lineLimit(1)
            }
            .frame(width: side, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

// A row of choices: one glass bar, the chosen one lit inside it (white type on a brighter pill, never a solid white
// block). One control for every such choice in the app (review 2026-11-14, items 15 and 25). It scrolls sideways when
// its choices outrun the room, fading at the far edge; with room, `fill` spreads them evenly across the width.
struct Segments<T: Hashable>: View {
    let items: [T]
    @Binding var selection: T
    var fill = false
    let label: (T) -> String
    @Namespace private var lit
    @Environment(\.w8Section) private var w8
    var body: some View {
        if fill {
            // Every word whole and pressable: the size steps down until they all fit (stills of 9747637, library open flat
            // and folded sideways: "loved", the fourth word, was cut or off the section's edge). In a Windows 8.1 hub's
            // section the words are 24 pt, 14 apart (four of them are about 286 pt in the section's 301).
            ViewThatFits(in: .horizontal) {
                bar(w8 ? 24 : 31, w8 ? 14 : 20).frame(maxWidth: .infinity)
                bar(w8 ? 21 : 26, w8 ? 12 : 14).frame(maxWidth: .infinity)
                bar(w8 ? 19 : 22, w8 ? 10 : 12).frame(maxWidth: .infinity)
            }
        } else {
            let words = bar(w8 ? 24 : 31, w8 ? 14 : 20)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) { words.padding(.horizontal, S.margin) }
                    .scrollIndicators(.hidden)
                    .mask { HStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: S.margin) } }
                    // The chosen word brought into view on Windows Phone's arriving curve (ExponentialEase 6 out, 0.35 s); no
                    // source for a filter row's own scroll: own.
                    .onChange(of: selection) { _, t in withAnimation(Z.easeOut(0.35)) { proxy.scrollTo(t, anchor: .center) } }
            }
        }
    }
    // Zune's way of choosing among siblings: the words themselves, lowercase, the chosen one in the accent,
    // no box round them (gate 1: iOS glass capsules sat oddly under WP7 type).
    private func bar(_ size: CGFloat, _ gap: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: gap) {
            ForEach(items, id: \.self) { t in
                let on = t == selection
                // The choice is a cut, as the phone's was: the word takes the accent at once and what it filters changes in one
                // frame. It was iOS's spring, which cross-faded one list's names through the other's for a quarter second
                // (12-23 rule: words are never cross-faded over other words). What then comes late arrives by the page's own rule.
                Button { var tr = Transaction(); tr.disablesAnimations = true; withTransaction(tr) { selection = t } } label: {
                    // WP's filter words (Mail's "all unread flagged"): PhoneTextLargeStyle, the chosen one in the accent,
                    // the rest white, so the row never reads as a second pivot under the first (fidelity-audit-1214 F12).
                    Text(label(t).lowercased()).font(.zuneLower(size: size))
                        .foregroundStyle(on ? Z.magenta.mix(with: .white, by: 0.3) : .white)
                        // (the accent lifted a little: Light strokes in pure magenta all but vanished over a warm cover, run 144)
                        .lineLimit(1).fixedSize()
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(Tilt())
                .id(t)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            if fill { Spacer(minLength: 0) }
        }
        .sensoryFeedback(.tick, trigger: selection)
    }
}

// His plays of one thing, month by month since he first heard it, as a tide: a band that swells and ebbs round its
// middle line, in the cover's colour, the years marked under it.
struct Tide: View {
    let months: [Int: Int]
    let tint: Color
    var height: CGFloat = 110
    var body: some View {
        if let first = months.keys.min() {
            let last = LocalDay.month(LocalDay.today)
            let span = max(last - first + 1, 2)
            let vals = (0..<span).map { Double(months[first + $0] ?? 0) }
            let busiest = vals.indices.max { vals[$0] < vals[$1] } ?? 0
            VStack(alignment: .leading, spacing: S.pair * 2) {
                Canvas { ctx, size in
                    let mid = size.height / 2
                    // Each swell in the middle of its own stretch, the shore drawn as a curve through them, coming to a point at
                    // both ends inside the frame (12-23, thing 5: the last point sat on the frame's edge, so a big month now
                    // was a spike cut in half). A second band inside at half its depth, brighter, so it reads as water.
                    let slot = size.width / CGFloat(span)
                    func x(_ i: Int) -> CGFloat { (CGFloat(i) + 0.5) * slot }
                    // Where a month has under 11 pt of the width, a swell is several months together, their plays a month on the
                    // average, counted back from now so the newest is whole: a needle a month wide said nothing.
                    let per = max(1, Int((11 / max(slot, 0.5)).rounded(.up)))
                    var swells: [(x: CGFloat, v: Double)] = []
                    var end = span
                    while end > 0 {
                        let from = max(0, end - per)
                        var sum = 0.0
                        for i in from..<end { sum += vals[i] }
                        swells.insert((x: CGFloat(from + end) / 2 * slot, v: sum / Double(end - from)), at: 0)
                        end = from
                    }
                    let most = max(swells.map(\.v).max() ?? 1, 0.01)
                    func h(_ v: Double) -> CGFloat { max(0.8, CGFloat(sqrt(v / most)) * (size.height / 2 - 3)) }
                    func band(_ k: CGFloat) -> Path {
                        var top: [CGPoint] = [CGPoint(x: 0, y: mid)]
                        for w in swells { top.append(CGPoint(x: w.x, y: mid - h(w.v) * k)) }
                        top.append(CGPoint(x: size.width, y: mid))
                        func curve(_ p: inout Path, _ pts: [CGPoint]) {
                            for i in 1..<pts.count {
                                let a = pts[i - 1], b = pts[i], c = (a.x + b.x) / 2
                                p.addCurve(to: b, control1: CGPoint(x: c, y: a.y), control2: CGPoint(x: c, y: b.y))
                            }
                        }
                        var p = Path()
                        p.move(to: top[0])
                        curve(&p, top)
                        curve(&p, top.reversed().map { CGPoint(x: $0.x, y: size.height - $0.y) })
                        p.closeSubpath()
                        return p
                    }
                    ctx.fill(band(1), with: .color(tint.opacity(0.62)))
                    ctx.fill(band(0.5), with: .color(tint.mix(with: .white, by: 0.18)))
                    // Year lines, faint.
                    for i in 0..<span where (first + i) % 12 == 0 {
                        ctx.stroke(Path { $0.move(to: CGPoint(x: x(i), y: 0)); $0.addLine(to: CGPoint(x: x(i), y: size.height)) }, with: .color(.white.opacity(0.09)), lineWidth: 1)
                    }
                }
                .frame(height: height)
                YearAxis(from: first, months: span)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Your plays by month since \(monthName(first)). Busiest: \(monthName(first + busiest)), \(Int(vals[busiest])) plays.")
        }
    }
}

// The ways out: Apple Music, then Last.fm, as Windows Phone's buttons (they were iOS's glass capsules inside a Windows page).
// Apple Music answers at the press (MusicWay); it waited, unseen, until its address had been looked up.
struct WaysOut: View {
    let what: AppleMusic.What
    let artist: String
    var title = ""
    let lastfm: URL?
    @Environment(\.openURL) private var openURL
    var body: some View {
        let on = MusicWay.shared.opening == MusicWay.key(what, artist, title)
        HStack(spacing: S.gap) {
            Button { MusicWay.shared.open(what, artist: artist, title: title) } label: { word(on ? "opening…" : "play in apple music") }.buttonStyle(Press())
            if let lastfm {
                Button { if Net.shared.online { openURL(lastfm) } else { PressNote.show("You're offline. Last.fm opens once you're connected.") } } label: { word("last.fm") }.buttonStyle(Press())
            }
        }
    }
    private func word(_ t: String) -> some View {
        Text(t).font(.zune(size: 20)).foregroundStyle(.white).lineLimit(1).padding(.horizontal, 20).frame(height: 48).wpButton()
    }
}

// A row of figures that wraps as the width allows, each the same width, so a grid of them stays even.
// Columns are chosen so every row is full where the count allows (three figures are three across, four are four or two
// and two), never two and a stray one.
struct FigureGrid: View {
    let items: [(String, String)]
    var size: CGFloat = 30
    @Environment(\.entranceIndex) private var entrance
    var body: some View {
        // A column is as wide as the longest figure needs, allowing it to shrink to 72 % (Figure's own limit is 70 %),
        // so no figure is ever cut short ("Mar 14, 20…" open flat, run 12).
        let longest: Int = items.map { $0.0.count }.max() ?? 3
        let label: Int = items.map { $0.1.count }.max() ?? 5
        // Room for the longest label too ("of your 1,077 artists" was cut open flat, run 16).
        let need: CGFloat = max(84, (CGFloat(longest) * size * 0.46 + 4) * 0.72, CGFloat(label) * 7.4 + 4)
        // The columns chosen from the width offered, in the same layout pass: the grid measured its own width and laid
        // out one frame late, at 360 pt first whatever the room (run 39 review, fault 1).
        FigureLayout(need: need) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, f in Figure(value: f.0, label: f.1, size: size, labelSpill: 8).environment(\.entranceIndex, entrance + 1 + i) }
        }
    }
    // The most columns that fit and leave no row short, else as many as fit.
    static func even(_ n: Int, _ fit: Int) -> Int {
        var c = fit
        while c >= 2 { if n % c == 0 { return c }; c -= 1 }
        return fit
    }
}

struct FigureLayout: Layout {
    let need: CGFloat
    private func cols(_ n: Int, _ width: CGFloat) -> Int {
        let fit: Int = max(1, Int((width + S.figures) / (need + S.figures)))
        // Three that almost fit go three across (their digits shrink a little) rather than two and a stray one.
        let across: CGFloat = (width - S.figures * CGFloat(max(n - 1, 0))) / CGFloat(max(n, 1))
        return n <= fit ? max(n, 1) : (n <= 3 && across >= need * 0.95 ? n : FigureGrid.even(n, fit))
    }
    private func rows(_ subviews: Subviews, _ width: CGFloat) -> (cols: Int, cell: CGFloat, heights: [CGFloat]) {
        let c = cols(subviews.count, width)
        let cell = max(1, (width - S.figures * CGFloat(c - 1)) / CGFloat(c))
        var heights: [CGFloat] = []
        for (i, v) in subviews.enumerated() {
            let h = v.sizeThatFits(ProposedViewSize(width: cell, height: nil)).height
            if i % c == 0 { heights.append(h) } else { heights[heights.count - 1] = max(heights[heights.count - 1], h) }
        }
        return (c, cell, heights)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let n = CGFloat(max(subviews.count, 1))
        var w = proposal.width ?? (need * n + S.figures * (n - 1))
        if !w.isFinite { w = need * n + S.figures * (n - 1) }
        let r = rows(subviews, w)
        return CGSize(width: w, height: r.heights.reduce(0, +) + S.inner * CGFloat(max(r.heights.count - 1, 0)))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let r = rows(subviews, bounds.width)
        var y = bounds.minY
        for (i, v) in subviews.enumerated() {
            let c = i % r.cols
            if c == 0, i > 0 { y += r.heights[i / r.cols - 1] + S.inner }
            v.place(at: CGPoint(x: bounds.minX + CGFloat(c) * (r.cell + S.figures), y: y), anchor: .topLeading, proposal: ProposedViewSize(width: r.cell, height: nil))
        }
    }
}

// The width of the page a view is on (a tab's page, one section of a pager, one pane open flat), known in the layout
// pass that draws it. Views that choose a shape by width read it here instead of measuring themselves a frame late.
private struct PageWidthKey: EnvironmentKey { static let defaultValue: CGFloat = 390 }
extension EnvironmentValues {
    var pageWidth: CGFloat { get { self[PageWidthKey.self] } set { self[PageWidthKey.self] = newValue } }
    // How far past the page's sides the screen runs, under the side bars (a pivot's page): a wall or a strip that
    // should reach the screen's true edge runs on by this much instead of stopping short at an invisible line (run 44).
    var pageBleed: EdgeInsets { get { self[PageBleedKey.self] } set { self[PageBleedKey.self] = newValue } }
}
private struct PageBleedKey: EnvironmentKey { static let defaultValue = EdgeInsets() }
private struct StripInsetKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
private struct InW8HubKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var inW8Hub: Bool { get { self[InW8HubKey.self] } set { self[InW8HubKey.self] = newValue } }
}
// Inside one of a W8.1 hub's sections, under its header (W8Hub).
private struct W8SectionKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var w8Section: Bool { get { self[W8SectionKey.self] } set { self[W8SectionKey.self] = newValue } }
}
// Where the hub's section begins to scroll, in window points (W8Hub): nothing in it is seen above that line (W8DropDown).
private struct W8SectionTopKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
extension EnvironmentValues {
    var w8SectionTop: CGFloat { get { self[W8SectionTopKey.self] } set { self[W8SectionTopKey.self] = newValue } }
}
// How far a page with its small capitals on Back's row has scrolled, up to 12 pt (nil elsewhere): the small capitals fade
// out over those points, by the scroll itself, and only then is what scrolls up cut at the bar's foot (BarFade). They were
// cut off whole in the frame the scroll began (run 186 hand-back; the black tray used to fade over them).
@MainActor @Observable final class CapsTravel { var y: CGFloat = 0 }
private struct CapsTravelKey: EnvironmentKey { static let defaultValue: CapsTravel? = nil }
extension EnvironmentValues {
    var capsTravel: CapsTravel? { get { self[CapsTravelKey.self] } set { self[CapsTravelKey.self] = newValue } }
}
struct CapsFade: ViewModifier {
    @Environment(\.capsTravel) private var travel
    func body(content: Content) -> some View {
        content.opacity(travel.map { Double(1 - min(1, max(0, ($0.y - 2) / 8))) } ?? 1)
    }
}
// Which of the hub's sections this is (0 the first; -1 outside a hub): a section enters whole, one step after the one before
// it (WinJS enterPage; run 185 open flat, second review O5: Charts' figures, then its second row of figures, then its list, each
// part by its own count, 0.65 s for a page that was all there).
private struct W8SectionOrderKey: EnvironmentKey { static let defaultValue = -1 }
extension EnvironmentValues {
    var w8SectionOrder: Int { get { self[W8SectionOrderKey.self] } set { self[W8SectionOrderKey.self] = newValue } }
}
extension EnvironmentValues {
    // The Duo's side strip's width at the page's far edge (folded and open flat; 0 upright). Pages run under it; only type
    // at the top, beside its clock and Back, stops short of it.
    var stripInset: CGFloat { get { self[StripInsetKey.self] } set { self[StripInsetKey.self] = newValue } }
}

// A page's scroll: content, the bottom air, and back to the top when its tab is tapped again.
struct Page<C: View>: View {
    var top = 0
    // A detail page's top, as a hub's: open upright its small capitals sit on Back's row (the scroll starts there), and
    // it says when anything has scrolled up under the bar (BarFade shows the tray only then).
    var capsRow = false
    var scrolled: Binding<Bool>? = nil
    // The name its scroll place is kept under through a fold or a turn (WPScroll's `keep`; #41).
    var keep: String? = nil
    @ViewBuilder let content: () -> C
    @Environment(\.paneLayout) private var paned
    @Environment(\.restSide) private var restSide
    @State private var restBox = RestInsets()
    // A plain page of its own (search, a report, tags, the date picker, a biography) cuts what scrolls under Back's row
    // itself; a page that says `scrolled` is cut by whoever holds it (PageLayout, the any-time page), over both its panes.
    @State private var beneath = false
    @State private var caps = CapsTravel()
    var body: some View {
        if capsRow && scrolled == nil { page.modifier(BarFade(on: beneath)) } else { page }
    }
    private var page: some View {
        GeometryReader { g in
            // As a pivot's page does: the scroll runs on under the side bars (the rail open flat, the side tabs folded),
            // the content padded clear of them, and the bleed said, so a strip reaches the screen's edge. Inside the safe
            // area the scroll clipped it at an invisible line short of the rail (run 49 gate: comebacks on Discover).
            let rest = restBox.read(g.safeAreaInsets, held: restSide)
            let side = (leading: rest.leading, trailing: rest.trailing)
            // Folded and upright (WP7) the page runs under the side strip; open flat and sideways (W8, the strip a narrow
            // column beside two panes) it stays clear of it: there Back sat over the right pane's figures (run 129, open flat).
            // Every page runs under the side strip folded and upright, as home does (Richard 12-16, "Every page under strip"; 12-08:
        // "everything's pushed like to accommodate it"); rows at the top stay clear of its clock, Wi-Fi and Back (clearOfStrip,
        // HubTitle, the pivot names). Open flat and sideways (W8) the strip is a column beside two panes: pages stay clear.
        let under: CGFloat = W8.on ? 0 : side.trailing
            // WP7's top: the page starts at the top margin, or right under Back's row when the bar runs across the top;
            // never a bar's height lower (Richard, 2026-11-25). The page's own small capitals sit S.head into it.
            let first: CGFloat = capsRow && TopBar.across() != nil
                ? TopBar.caps(top: g.safeAreaInsets.top, height: PageCaps.height, pushed: true).y
                : TopBar.across().map { $0.maxY - 4 } ?? (TopBar.caps(top: g.safeAreaInsets.top, height: 0, pushed: true).y - 4)
            ScrollViewReader { proxy in
                WPScroll(keep: keep) {
                    // A capsRow page's top marker lies over its content, not above it: as a row of its own the stack's
                    // spacing after it (8 pt or more, by what comes first) put the small capitals under Back's foot on the
                    // plain pages (run 164 review, #52: "CHOOSE DATE", "LIBRARY", "REPORT" tucked against Back's lower right
                    // while the hubs and the artist page have them on Back's row).
                    if !capsRow { Color.clear.frame(height: 0).id("top") }
                    content().padding(.bottom, S.section)
                        .frame(width: g.size.width + under)
                        .padding(.leading, side.leading)
                        .padding(.trailing, side.trailing - under)
                        // The content's own space, unmoved by scrolling, for rows that keep clear of the strip's box.
                        .coordinateSpace(.named(PageSpace.name))
                        .overlay(alignment: .top) { if capsRow { Color.clear.frame(height: 0).id("top") } }
                }
                .contentMargins(.top, max(0, first), for: .scrollContent)
                .contentMargins(.bottom, Win.foot(g), for: .scrollContent)
                .stripKeepOut(under)
                .ignoresSafeArea(.container, edges: [.horizontal, .top])
                // No mask (the keep-out box's): pages stay inside the strip's inset since 12-10, and a mask on every page's
                // scroll was an offscreen pass in every frame, folds and turns included.
                .padding(.bottom, -Win.foot(g))
                // Only at a real edge of the screen: open flat a page is a pane and its edge the seam (Richard, 11-26).
                .scrollIndicators(paned || side.trailing > 0 ? .hidden : .automatic)
                .onScrollPhaseChange { _, new in Store.shared.scrolling = new != .idle }
                // (A capsRow page is cut once its small capitals have faded, 10 pt in; see CapsTravel.)
                .onScrollGeometryChange(for: Bool.self) { [capsRow] in $0.contentOffset.y + $0.contentInsets.top > (capsRow ? 10 : 2) } action: { _, v in
                    if let scrolled, scrolled.wrappedValue != v { scrolled.wrappedValue = v }
                    if scrolled == nil, capsRow, beneath != v { beneath = v }
                }
                .onScrollGeometryChange(for: CGFloat.self) { min(12, max(0, $0.contentOffset.y + $0.contentInsets.top)) } action: { _, v in
                    if capsRow { caps.y = v }
                }
                .onChange(of: top) { _, _ in withAnimation(Ease.scroll) { proxy.scrollTo("top", anchor: .top) } }
                .environment(\.pageToTop, { withAnimation(Ease.scroll) { proxy.scrollTo("top", anchor: .top) } })
                // A build's pose scrolled to (open flat, his page's foot is in this pane).
                .task {
                    guard let a = Pose.anchor else { return }
                    for _ in 0..<3 { try? await Task.sleep(nanoseconds: 2_000_000_000); proxy.scrollTo(a, anchor: .top) }
                }
            }
            // The page runs under the Duo's side strip (Richard, 12-08: "everything's pushed like to accommodate it"); a
            // title on it still ends at the strip, where the clock and Back are (stripInset, HubTitle).
            .environment(\.pageWidth, g.size.width + under)
            .environment(\.pageBleed, EdgeInsets(top: 0, leading: side.leading, bottom: 0, trailing: side.trailing - under))
            .environment(\.stripInset, under)
            .environment(\.capsTravel, capsRow && TopBar.across() != nil ? caps : nil)
        }
    }
}

// The small capitals' line on a detail page, the hubs' own (Pager's capsHeight at the default size).
enum PageCaps { static let height: CGFloat = 22 }

func plays(_ n: Int) -> String { "\(number(n)) \(n == 1 ? "play" : "plays")" }
func ago(_ uts: Int) -> String {
    let d = Date(timeIntervalSince1970: TimeInterval(uts))
    let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: d), to: Calendar.current.startOfDay(for: Clock.now)).day ?? 0
    // Lowercase, as the report's "monday", the pivot's "dec 1 – dec 12" and every date in a list: "Yesterday" and "Mar 18, 2019"
    // stood among the figures of an artist's, a song's and now playing's pages.
    if days == 0 { return "today" }
    if days == 1 { return "yesterday" }
    if days < 7 { return d.formatted(.dateTime.weekday(.wide)).lowercased() }
    return dateShort(uts)
}

// MARK: - The side strip's keep-out box (fable-audit-1209 fix 2)

// Folded (and upright, where there's no strip) pages run under the Duo's side strip since 12-08, but the strip's top holds
// the camera, the clock, Wi-Fi and the system Back: no text or control may sit under those. The box is that corner: the
// strip's width plus 8 pt, from the display's top to Back's foot plus 8 pt, read from the strip's real frames.
@MainActor enum StripBox {
    // How far down the strip's glyphs and Back reach, in window points. Unread (a page's first layout inside its push, the
    // bar's buttons not yet placed), 196: Back's foot measured open flat is ~181 (run 140 lfm-track-open); the old 232
    // stood 50 pt below it and its fade flattened "your tide"'s peaks (run 140 whole-app review blocker 5).
    // Folded, Back stands lower: its ring's foot is at 221 pt in a 466 × 678 window (run 165 lfm-bio, lfm-date, lfm-lately:
    // the box read 196 there, the open-flat figure, so the biography's first line at 209 pt, the date picker's year cells
    // and lately's first line all sat under Back). Folded the box never ends above 229, whatever the bar said, or nothing.
    static var bottom: CGFloat {
        let m = measured
        let w = Win.bounds.width
        let v = (w > 0 && w < 600) ? max(m ?? 0, folded) : (m ?? 196)
        #if canImport(UIKit)
        if v != said { said = v; HitchLog.shared.note(String(format: "strip box foot %.0f (bar %@, window %.0f)", v, m.map { String(format: "%.0f", $0) } ?? "unread", w)) }
        #endif
        return v
    }
    static let folded: CGFloat = 229
    // On Home there is no Back in the strip: only the clock and Wi-Fi, whose foot (the dots under Wi-Fi) is at 150 pt of the
    // folded window's 678 (run 185, lfm-launch-home-end). Home's box ended at Back's place, 229, and cut the next section's
    // header, on the row under the title, down to its feet.
    static let status: CGFloat = 158
    private static var said: CGFloat = 0
    static var measured: CGFloat? {
        #if canImport(UIKit)
        if let n = TopBar.navigation(), let w = n.view.window {
            let b = n.navigationBar
            let f = b.convert(b.bounds, to: nil)
            // On the side strip the bar is a column: its visible buttons' foot.
            if f.height > f.width, !b.isHidden {
                var foot: CGFloat = 0
                func walk(_ v: UIView, _ depth: Int) {
                    guard depth < 6 else { return }
                    for s in v.subviews where !s.isHidden && s.alpha > 0.01 {
                        let r = s.convert(s.bounds, to: nil)
                        if r.height < f.height * 0.6, r.width <= f.width + 1, r.height > 8 { foot = max(foot, r.maxY) }
                        walk(s, depth + 1)
                    }
                }
                walk(b, 0)
                if foot > 40, foot < w.bounds.height * 0.6 { return foot + 8 }
            }
        }
        #endif
        return nil
    }
}
// A row near a page's top that must stay out of the box: drawn short of the strip by its width plus 8 pt.
// Inside the strip's inset (pages since 12-10) the strip's Back and Wi-Fi rings still stand about 7 pt out past its edge
// (run 134 gate: the scrobble toggle's thumb under Back, Rediscover's first year, the search field's end at the Wi-Fi
// ring, the sort button's corner): a top row stays 16 pt further in when the strip is beside it.
struct ClearOfStrip: ViewModifier {
    @Environment(\.stripInset) private var strip
    @Environment(\.pageBleed) private var bleed
    static let backOverhang: CGFloat = 16
    func body(content: Content) -> some View {
        content.padding(.trailing, strip > 0 ? strip + 8 : (bleed.trailing > 0 ? Self.backOverhang : 0))
    }
}
extension View {
    func clearOfStrip() -> some View { modifier(ClearOfStrip()) }
    func clearOfBox() -> some View { modifier(ClearOfBox()) }
    func belowStripBox() -> some View { modifier(BelowStripBox()) }
}

// A Page's content space (scrolling never moves a row in it), where rows find whether they start beside the strip's box.
enum PageSpace { static let name = "lfm.page.content" }

// A row that may or may not start beside the strip's box (a section head deep in a list, or at the top of search's
// results): only when its top is above the box's foot is it drawn short of the strip, as clearOfStrip does. Its own top is
// read outside the padding, so the padding never moves what it's decided from.
struct ClearOfBox: ViewModifier {
    @Environment(\.stripInset) private var strip
    @Environment(\.scrolledDown) private var down
    @State private var top = RestTop()
    func body(content: Content) -> some View {
        content
            .padding(.trailing, strip > 0 && top.y < StripBox.bottom ? strip + 8 + ClearOfStrip.backOverhang : 0)
            // (A row made while its page is scrolled, Rows below, stands where the scroll has put it, not where it rests.)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { top.read(RowsRule.rest($0, scrolled: down?.y ?? 0)) }
    }
}

// Text that runs the page's width (a biography's paragraphs, the date picker's columns) starts below the strip's box
// instead of under Back: moved down just far enough, nothing narrowed (warden #52, run 160 lfm-bio and lfm-date).
struct BelowStripBox: ViewModifier {
    @Environment(\.stripInset) private var strip
    @State private var top = RestTop()
    func body(content: Content) -> some View {
        content
            .padding(.top, strip > 0 && top.y.isFinite ? max(0, StripBox.bottom - top.y) : 0)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { top.read($0) }
    }
}

// How far its page is scrolled down, for a row that is made while it is (WPScroll writes it, ClearOfBox reads it; never observed).
@MainActor final class ScrolledDown { var y: CGFloat = 0 }
private struct ScrolledDownKey: EnvironmentKey { static let defaultValue: ScrolledDown? = nil }
extension EnvironmentValues {
    var scrolledDown: ScrolledDown? { get { self[ScrolledDownKey.self] } set { self[ScrolledDownKey.self] = newValue } }
}

// Where a row sits in the window as its page first lays it out (a page opens at its top), kept from then on so scrolling
// never moves the decision. Run 164 review (#52): worked out in the page's content space from a guessed scroll origin,
// the biography, the date picker and the pivots' first lines (lately, story, scrobbling) still sat under Back; the box's
// foot is in window points, so the row's place is read in them too. Observable, so the first reading lays the row out again.
@MainActor @Observable final class RestTop {
    private(set) var y: CGFloat = .infinity
    @ObservationIgnored private var reads = 0
    // The first two readings (the second after the page's own first pass settles it); later ones are scrolling.
    func read(_ v: CGFloat) {
        guard reads < 2, v.isFinite, v > -2000 else { return }
        reads += 1
        if abs(v - y) > 0.5 { y = v }
    }
}
// Scrolled content passes under the box hidden, never drawn over the strip's glyphs: the page less its top-right corner.
// The box's left edge fades over 36 pt instead of slicing through letters: a hub at rest left a section's words cut
// mid-glyph there ("Disconnect", "8:37 – 8:4", run 136 whole-app review item 5); faded, they read as running on under
// the strip, as the covers below it do, and as a Windows 8 hub's sections run off the screen's edge.
struct StripMask: View {
    let width: CGFloat
    let height: CGFloat
    static let fade: CGFloat = 36
    var body: some View {
        Rectangle().padding(.vertical, -2000)
            .overlay(alignment: .topTrailing) {
                if width > 0, height > 0 {
                    HStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: Self.fade)
                        Rectangle().frame(width: width)
                    }
                    .frame(height: height)
                    .blendMode(.destinationOut)
                }
            }
            .compositingGroup()
            .allowsHitTesting(false)
    }
}

// Pages run under the side strip (Richard 12-16, "Every page under strip"), but nothing is drawn under its clock, Wi-Fi and
// Back: the scroll is cut out of the strip's keep-out box (the strip's width plus 8 pt, from the screen's top to Back's
// foot plus 8 pt), hard-edged as WP cut at the screen's edge. A plain even-odd shape mask, not the old faded blend
// (12-10: the blend's offscreen pass cost every frame of folds and turns). Run 157 lfm-bio: the first paragraph under Back.
struct StripKeepOut: ViewModifier {
    let strip: CGFloat
    func body(content: Content) -> some View {
        if strip > 0 {
            content.mask {
                GeometryReader { m in
                    let f = m.frame(in: .global), w = Win.bounds.width
                    let box = CGRect(x: w - strip - 8, y: -2000, width: strip + 2008, height: 2000 + StripBox.bottom)
                        .offsetBy(dx: -f.minX, dy: -f.minY)
                    Path { p in
                        p.addRect(CGRect(x: -4000, y: -4000, width: m.size.width + 8000, height: m.size.height + 8000))
                        p.addRect(box)
                    }
                    .fill(style: FillStyle(eoFill: true))
                }
            }
        } else { content }
    }
}
extension View {
    func stripKeepOut(_ strip: CGFloat) -> some View { modifier(StripKeepOut(strip: strip)) }
}

// MARK: - A long list, made as it is needed (Rows)

// A list made whole costs what its rows cost, and most of a long list is below the screen when its page opens. Measured
// 12-23 on the Mac, built as the shipped app is: a row that opens a page is 11 to 14 ms of main thread, one with a play
// button about 21; Discover's four sections held 2 to 5 screens of rows each, 210 to 825 ms a section, and open flat the
// hub took 2.4 to 2.9 s before its first frame.
// Rows makes the rows that are on screen and half a screen more with its page, and the rest a few at a time: at rest one
// small piece a turn of the main thread for the whole app (RowsTurn), and ahead of a scroll the moment it moves, a screen
// before they come into sight. The rows still to come have their room from the first frame (RowsLayout: each as tall as
// the ones already made, and the list as tall as it stood the last time for the same rows), so the list's height and the
// scroll's bar stand where they will. Rows are made from the first on and never out of order: every row above a place
// that is scrolled to (a kept place found again on Back or after a fold, a jump) is made, at its own height, before that
// place is drawn, so the place is the same place. A made row stays made.
// VoiceOver has the list whole (a row that isn't made can't be found by touch). `-rowsLater NO` makes every list whole,
// as before (the films' and the bench's comparison).

// One piece a turn, whatever lists are waiting, and how many rows a piece holds: as many as took about 40 ms the last times.
@MainActor enum RowsTurn {
    static var later = UserDefaults.standard.string(forKey: "rowsLater") != "NO"
    // No source: own. From the landing: a page's first rows have come in by then (as a hub's far sections, W8Hub.farWait).
    static var wait = 0.6
    // No source: own. The time a piece should hold the main thread, and the least time between two pieces.
    static let aim = 0.040, gap = 0.030
    static var piece = 3
    // Set to hold the piece at one size (the bench).
    static var fixed: Int? { didSet { if let fixed { piece = fixed } } }
    private static var pending = false
    private static var last: CFTimeInterval = 0
    private static var shortAt: CFTimeInterval = 0
    static var free: Bool { !pending && CACurrentMediaTime() - last >= gap }
    // A list with less made than its own screen shows (a hub's section still off to the side) goes before the lists that
    // only have rows further down to make.
    static func short() { shortAt = CACurrentMediaTime() }
    static var noneShort: Bool { CACurrentMediaTime() - shortAt > 0.1 }
    // Called as a piece is asked for: the time until the main thread is free again is what the piece cost.
    static func took(_ rows: Int) {
        pending = true
        let t0 = CACurrentMediaTime()
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let now = CACurrentMediaTime(), dt = now - t0
                pending = false; last = now
                longest = max(longest, dt); pieces += 1
                guard rows > 0, dt > 0.002, fixed == nil else { return }
                piece = RowsRule.piece(was: piece, rows: rows, took: dt, aim: aim)
            }
        }
    }
    // For the bench: the longest piece and how many there were.
    static var longest = 0.0, pieces = 0
    static var voiceOver: Bool {
        #if canImport(UIKit)
        UIAccessibility.isVoiceOverRunning
        #else
        false
        #endif
    }
}

// What a list was the last time it was laid out, by its name and the window's size: how many rows its first frame needed,
// and how many of which rows were made, at what width, and how tall they stood (the room a list has is then the room it had).
// Under a lock: SwiftUI may ask a Layout from another thread than the main one (Apple, WWDC25, "Explore concurrency in SwiftUI").
enum RowsMemo {
    @MainActor static var first: [String: Int] = [:]
    private static let lock = NSLock()
    nonisolated(unsafe) private static var kept: [String: RowsRule.Seen] = [:]
    static func seen(_ key: String, rows: Int) -> RowsRule.Seen? { lock.withLock { kept[key].flatMap { $0.rows == rows ? $0 : nil } } }
    static func saw(_ key: String, _ now: RowsRule.Seen) { lock.withLock { if RowsRule.keeps(kept[key], now) { kept[key] = now } } }
}

// A list's made rows as laid out; read by Rows, never observed.
final class RowsBox: @unchecked Sendable {
    // How tall the made rows stand, spacing included, and a row and its spacing (written where the layout is asked).
    private let lock = NSLock()
    private var laid: (extent: CGFloat, pitch: CGFloat) = (0, 0)
    var extent: CGFloat { lock.withLock { laid.extent } }
    var pitch: CGFloat { lock.withLock { laid.pitch } }
    func lay(_ extent: CGFloat, _ pitch: CGFloat) { lock.withLock { laid = (extent, pitch) } }
    // The rest on the main thread only.
    var want = -1               // how many rows its first frame asks for (kept for the list's life)
    var had = 0                 // the most rows it has shown: a made row stays made
    var learned = false         // what the first frame needs has been kept for the next time
    var top: CGFloat = 0        // where the list's top stood against the window's when it was last read
}

// The made rows one under another as a VStack lays them, then room for the rows still to come.
struct RowsLayout: Layout {
    let total: Int
    let shown: Int
    let spacing: CGFloat
    let alignment: HorizontalAlignment
    // A row and its spacing where none is made yet.
    let nominal: CGFloat
    // The most of these same rows that was ever made, and how tall that stood.
    let seen: RowsRule.Seen?
    let box: RowsBox
    // What it is kept under for the next time (none: not kept), and the rows' identities as one number.
    var key = ""
    var rows = 0
    struct Cache { var width: CGFloat?; var sizes: [CGSize] = [] }
    func makeCache(subviews: Subviews) -> Cache { Cache() }
    // Nothing is kept across an update: a size kept from before a row changed is the wrong size.
    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = Cache() }
    private func sizes(_ w: CGFloat?, _ subviews: Subviews, _ cache: inout Cache) -> [CGSize] {
        if cache.width == w, cache.sizes.count == subviews.count, !subviews.isEmpty { return cache.sizes }
        let s = subviews.map { $0.sizeThatFits(ProposedViewSize(width: w, height: nil)) }
        cache.width = w; cache.sizes = s
        return s
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let s = sizes(proposal.width, subviews, &cache)
        let laid = s.reduce(CGFloat(0)) { $0 + $1.height } + spacing * CGFloat(max(0, s.count - 1))
        let height = RowsRule.height(total: total, made: s.count, extent: laid, spacing: spacing, nominal: nominal, width: proposal.width, seen: seen)
        let width = s.map(\.width).max() ?? (proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 0)
        return CGSize(width: width, height: max(0, height))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let w = proposal.width ?? bounds.width
        let s = sizes(w, subviews, &cache)
        var y = bounds.minY
        for (i, v) in subviews.enumerated() {
            let x: CGFloat = alignment == .leading ? bounds.minX : alignment == .trailing ? bounds.maxX - s[i].width : bounds.midX - s[i].width / 2
            // Offered what it was measured with, as a VStack does: offered its own size back, a row could choose another shape.
            v.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: w, height: nil))
            y += s[i].height + spacing
        }
        let made = subviews.isEmpty ? 0 : max(0, y - spacing - bounds.minY)
        box.lay(made, shown > 0 && made > 0 ? (made + spacing) / CGFloat(shown) : 0)
        guard !key.isEmpty, !subviews.isEmpty, made > 0 else { return }
        RowsMemo.saw(key, RowsRule.Seen(rows: rows, made: subviews.count, extent: made, width: w))
    }
    // (As in AskedOnce: asked by the stack round the list, the default would place every row to answer.)
    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGFloat? { nil }
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGFloat? { nil }
}

struct Rows<Data: RandomAccessCollection, ID: Hashable, Row: View>: View {
    let data: Data
    let id: KeyPath<Data.Element, ID>
    // The list's name, for what it was the last time (RowsMemo); one name a list.
    let name: String
    var spacing: CGFloat = 0
    var alignment: HorizontalAlignment = .center
    // About how tall a row stands, for a list none of whose rows is made yet.
    var nominal: CGFloat = 60
    @ViewBuilder let row: (Data.Element) -> Row
    // How many rows are made, once more than the first frame's are.
    @State private var made = 0
    @State private var box = RowsBox()
    @Environment(\.offscreen) private var offscreen
    init(_ data: Data, id: KeyPath<Data.Element, ID>, name: String, spacing: CGFloat = 0, alignment: HorizontalAlignment = .center, nominal: CGFloat = 60, @ViewBuilder row: @escaping (Data.Element) -> Row) {
        self.data = data; self.id = id; self.name = name; self.spacing = spacing; self.alignment = alignment; self.nominal = nominal; self.row = row
    }
    private struct Spot: Equatable { var step = 0; var wide = 0; var aside = false; var count = 0; var made = 0 }
    var body: some View {
        let count = data.count
        let win = Win.bounds.size
        let key = "\(name)|\(Int(win.width.rounded()))x\(Int(win.height.rounded()))"
        // A few rows are simply made (nothing to read, nothing to wait for).
        let whole = !RowsTurn.later || count <= 3 || RowsTurn.voiceOver
        // The first frame: what it needed the last time. Never laid out before, one row: in its first pass the list learns
        // where it stands on its page and which rows that shows, and they are made in that same pass, before anything is drawn.
        let rows = identities
        let n = shown(count, whole, key)
        RowsLayout(total: count, shown: n, spacing: spacing, alignment: alignment, nominal: nominal, seen: RowsMemo.seen(key, rows: rows), box: box, key: key, rows: rows) {
            ForEach(data.prefix(n), id: id) { x in row(x) }
        }
        // Where the list stands: its top against the window's, read in steps of 32 pt, and whether it is off the side of the
        // screen (a hub's section still to be panned to: the rows its screen would show are made with the hub, so a pan
        // finds them there, and its half screen more comes with the pieces at rest). One reading a list, never one a row,
        // and none once every row is made.
        .onGeometryChange(for: Spot.self) { g in
            if n >= count { return Spot(count: count, made: n) }
            let f = g.frame(in: .global)
            return Spot(step: Int((f.minY / 32).rounded(.down)), wide: Int(f.width.rounded()), aside: f.minX >= win.width - 1 || f.maxX <= 1, count: count, made: n)
        } action: { spot in
            let top = CGFloat(spot.step) * 32
            box.top = top
            guard n < count, !whole else { return }
            let moving = Store.shared.scrolling
            // (Read now: a fold can lay the list out at another size before its body is asked again.)
            let tall = Win.bounds.height
            let pitch = box.pitch > 0 ? box.pitch : nominal + spacing
            // What is wanted: the screen and half of one more; under a scroll a whole one more; off to the side the screen alone.
            let need = RowsRule.need(screen: tall, top: top, aside: spot.aside, moving: moving)
            // What its first frame needs, kept for the next time it is made (read before anything has scrolled it).
            if !box.learned, !moving { box.learned = true; RowsMemo.first[key] = RowsRule.first(need: need, screen: tall, pitch: pitch) }
            // How tall the made rows stand; if this is read before the rows just asked for are laid out, what they will come to.
            let extent = max(box.extent, CGFloat(n) * pitch - spacing)
            // At rest (the first pass, a kept place put back, a jump): all of it now, before it is drawn. Under a scroll a
            // piece at a time, a screen ahead; all that the scroll is about to show at once only where it has outrun the
            // pieces (a flick faster than rows can be made), and that is logged.
            let add = RowsRule.add(need: need, extent: extent, pitch: pitch, screen: tall, top: top, moving: moving, piece: RowsTurn.piece)
            guard add.rows > 0 else { return }
            #if canImport(UIKit)
            if add.late, add.rows > RowsTurn.piece { HitchLog.shared.note("rows \(name): \(add.rows) made at once under a scroll") }
            #endif
            made = min(count, n + add.rows)
        }
        // At rest: a piece a turn, once the page has landed and its first rows have come in.
        .task(id: count) {
            guard !whole, !offscreen else { return }
            while !Task.isCancelled {
                let cur = min(count, max(box.want, box.had, made))
                if cur >= count { break }
                try? await Task.sleep(nanoseconds: 16_000_000)
                let t = TurnState.shared
                guard t.quietNow, CACurrentMediaTime() - t.quietAt >= RowsTurn.wait, !Store.shared.scrolling else { continue }
                // Less made than its screen and half of one more (a section off to the side): before any list's rows further down.
                let short = box.extent < Win.bounds.height * 1.5 - box.top
                if short { RowsTurn.short() } else if !RowsTurn.noneShort { continue }
                guard RowsTurn.free else { continue }
                let now = min(count, max(box.want, box.had, made))
                guard now < count else { break }
                let k = max(1, RowsTurn.piece)
                made = min(count, now + k)
                RowsTurn.took(min(k, count - now))
            }
        }
    }
    // How many rows are made now. Never fewer than there have been: a list of three that a refresh makes four, or VoiceOver
    // turned off, would throw away rows he is looking at and make them again from nothing.
    private func shown(_ count: Int, _ whole: Bool, _ key: String) -> Int {
        if box.want < 0 { box.want = RowsMemo.first[key] ?? 1 }
        let n = whole ? count : min(count, max(box.want, box.had, made))
        box.had = max(box.had, n)
        return n
    }
    private var identities: Int {
        var h = Hasher()
        for x in data { h.combine(x[keyPath: id]) }
        return h.finalize()
    }
}
extension Rows where Data.Element: Identifiable, ID == Data.Element.ID {
    init(_ data: Data, name: String, spacing: CGFloat = 0, alignment: HorizontalAlignment = .center, nominal: CGFloat = 60, @ViewBuilder row: @escaping (Data.Element) -> Row) {
        self.init(data, id: \.id, name: name, spacing: spacing, alignment: alignment, nominal: nominal, row: row)
    }
}
