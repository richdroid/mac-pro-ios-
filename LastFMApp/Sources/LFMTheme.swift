import SwiftUI
import Darwin
import os
import MachO
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// One scale for the whole app, from real Zune and Windows Phone 7 (rotation-zune-2026-11-20): a near-black ground with
// the colour in the covers; a type ramp of big steps where size and weight are the hierarchy (large light lowercase
// names and heads, thin figures, small bold capitals for labels); everything hung from one left edge with no boxes
// round it; square covers with tight gaps. Glass is kept for what iOS 26 puts in it and what he touches.
enum S {
    // Spacing: one system, and nothing else anywhere (Richard, 2026-11-13: "spacing is bad rn").
    // WP7's grid (lastfm.md §27.1, Richard 2026-11-25 "make this work as a zune windows phone app"): content hung 24 px
    // from the left (12 + 12). In Windows Phone's own physical size (WP, LFMMetrics.swift: a pixel is 0.8 pt), not a
    // pixel as a point: that drew everything a quarter larger than WP and left no air (Richard, 12-23: "elements r too
    // big … not enough space … too SQUISHED, doesnt fit WP conventions at all").
    // Open flat (Windows 8.1, not Windows Phone) each keeps what it had: 24, 36, 12 and 30.
    static var margin: CGFloat { WP.flat() ? 24 : WP.margin }    // a page's side inset (24 px: 19 pt; it was 24 pt)
    static var section: CGFloat { WP.flat() ? 36 : WP.section }  // between sections (38 pt; it was 36)
    static let head: CGFloat = 12        // a section head (or a hub title) to its content
    static let gap: CGFloat = 12         // between rows, tiles, chips and cards side by side
    static let inner: CGFloat = 16       // a card's padding, and between the blocks inside it
    static let pair: CGFloat = 4         // a figure and its label; a title and its second line
    static let figures: CGFloat = 24     // between figures side by side
    static var row: CGFloat { WP.flat() ? 12 : WP.rowGap }  // between rows: 16 pt, 8 above and below a row (it was 12 under larger covers and names)
    static let corner: CGFloat = 22      // cards
    static let art: CGFloat = 52         // a row's cover
    static let tile: CGFloat = 136       // a panorama's cover
    static let square: CGFloat = 0       // a cover's corner: square, as Zune's and WP7's are
    static let mosaic: CGFloat = 4       // between the covers of a mosaic
    // WP7's dark theme: the ground is flat black, nothing behind it (Richard, 2026-11-25: "nor do the colors and blur").
    static let ground = Color.black
    // The one dim white, PhoneSubtleBrush (#99FFFFFF, 0.6), Z.subtle by its older name: it was 0.66, so half the second lines
    // on a page were one grey and half another (fidelity-audit-1214 F2).
    static let soft = Color.white.opacity(0.6)
    // PhoneTextLargeStyle, 32 px Semilight (WP.large, 26 pt; it was 30): a list's names, a section's head
    // (PhoneTextGroupHeaderStyle is the same 32), the presets, the tags. They were 28, 30 and 32 for the one style.
    static var large: CGFloat { WP.flat() ? 30 : WP.large }
    // Windows Phone's dark chrome (PhoneChromeBrush, #1F1F1F): a tile or a ground with no picture and no colour of its own.
    // Never the accent for those: his friends, most without a picture, stood pink (Richard, 12-23).
    static let chrome = Color(white: 0.12)
    // Zune's magenta (the gradient's start, Z.accent): love, the streak, the history bars. Marks only.
    static let accent = Color(red: 0.85, green: 0.0, blue: 0.45)
}

// The hub's title, Zune's way: huge and thin, lowercase, starting a little left of the content. It fits the page when
// it can, shrinking to no less than 70 %; a name too long even for that runs on under the side bar and off the display
// on purpose, never stopped at the bar's edge (Richard's phone, 2026-11-14: his name cut mid-word at the bar).
struct HubTitle: View {
    let text: String
    var size: CGFloat = WP.pt(72)
    // How far it may shrink to fit. WP's page title is one size always, cut at the edge (fidelity-audit-1214 F4); only his
    // own name keeps his exception and is always whole (0.3, "also look at my username", 11-14).
    var least: CGFloat = 1
    @ScaledMetric(relativeTo: .largeTitle) private var k: CGFloat = 1
    @Environment(\.stripInset) private var strip
    @Environment(\.pageToTop) private var toTop
    @Environment(\.offscreen) private var offscreen
    var body: some View {
        // Its name is on its way from the row he tapped (LFMFlight.swift): its place kept, nothing drawn, until it is here.
        let coming = !offscreen && TitleHold.shared.held == text.lowercased()
        let base = size * min(max(k, 0.9), 1.25)
        // The size chosen in the same layout pass that draws it, from the width offered: it was measured after the first
        // frame, so a long title drew at full size for a frame, then shrank (run 39 review, fault 9). Steps of 5 %
        // down to the least; past that a title keeps its size (runs off), his own name stays at its least.
        // Folded (the side strip beside it, 466 pt of glass) a page's name steps down to 70 % before it is cut (run 173
        // review: "velvet garde", "the past 3 d" stood cut at the strip in the folded stills); wider, WP's one size.
        let floor = strip > 0 ? min(least, 0.7) : least
        let steps = stride(from: 1.0, through: Double(floor) - 0.001, by: -0.05).map { CGFloat($0) }
        ViewThatFits(in: .horizontal) {
            ForEach(steps, id: \.self) { s in line(base, s).padding(.trailing, S.margin) }
            line(base, floor < 0.7 ? floor : 1)
        }
        // Both bounds, so the frame is the page's width however long the name: with only a maximum it took the text's
        // own width, and a long album's title pushed the whole page off the left edge (run 11).
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        // The page runs under the side strip (12-08); its title still stops at the strip's clock and Back.
        // Room for its keep-out box and fade (TitleEdge below), so a title that fits is never faded.
        .padding(.trailing, TitleFit.pad(strip: strip))
        .opacity(coming ? 0 : 1)
        // No sideways slide as the page scrolls (fidelity-audit-1214 F4: a WP page title scrolls up with the page, never
        // drifts left; "avoid animating the Panorama title", hh202912).
        // Where it is, for continuum: the tapped name flies to it (LFMFlight.swift).
        .background(TitleMark().allowsHitTesting(false).accessibilityHidden(true))
        // Tapped, the page goes back to its top (warden #48).
        .contentShape(Rectangle())
        .onTapGesture { toTop?() }
        // WP7 cut a page title that didn't fit at the screen's edge, never wrapped; here the edge is the page's (the side
        // strip's leading edge folded): "rock and a hard place" ran under the strip's island and clock (Richard, 11-27).
        // A plain bounds clip, open to the left (the parallax slides it off that way) and above and below the letters.
        // Folded the page runs under the side strip, whose clock and Wi-Fi stand a little out past its edge: the title ends
        // short of its keep-out box (the strip's width plus 8 pt, plus their overhang), fading over 20 pt so no letter is
        // sliced against the clock (warden #52, run 160 lfm-album "saffron harb|", lfm-span "the past 3 d|" at the clock).
        .mask { TitleEdge(keep: strip > 0 ? strip + 8 + ClearOfStrip.backOverhang : 0) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.isHeader)
    }
    private func line(_ base: CGFloat, _ scale: CGFloat) -> some View {
        Text(text.lowercased())
            .font(.zuneLower(size: base * scale))
            .tracking(-1.5 * scale)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(.white.opacity(0.94))
            .padding(.leading, S.margin - 3)
    }
    // How much a title shrinks to fit the room it's given (its own inset and the page's margin at the far side): to
    // 70 % at the least; past that it keeps its size and runs off the edge.
    static func scale(_ text: String, base: CGFloat, room: CGFloat, least: CGFloat = 0.7) -> CGFloat {
        let natural = textWidth(text.lowercased(), size: base, tracking: -1.5, face: Z.lower())
        let avail = room - (S.margin - 6) - S.margin
        guard natural > 0, avail > 0 else { return 1 }
        let fit = min(1, avail / natural)
        return fit >= least ? fit : 1
    }
}

// A line's width in the thin system face, worked out before it's drawn, so a title is the right size in its first frame.
func textWidth(_ s: String, size: CGFloat, tracking: CGFloat = 0, weight: CGFloat? = nil, face: String? = nil) -> CGFloat {
    #if canImport(UIKit)
    let f = face.flatMap { UIFont(name: $0, size: size) } ?? Z.uiFont(size, weight: weight ?? -0.4)
    #else
    let f = NSFont.systemFont(ofSize: size, weight: weight.map { NSFont.Weight(rawValue: $0) } ?? .thin)
    #endif
    return ceil((s as NSString).size(withAttributes: [.font: f, .kern: tracking]).width)
}

// A figure, shown at its value at once. It used to count up the first time it was shown and roll when it changed;
// Richard, 2026-11-18: "i hate the running total scrobble thing how the number goes up". A new value simply replaces
// the old one. (The key is kept so every call site reads the same.)
struct Counting: View {
    let value: Int
    let key: String
    var format: (Int) -> String = number
    init(_ value: Int, key: String, format: @escaping (Int) -> String = number) {
        self.value = value; self.key = key; self.format = format
    }
    var body: some View {
        Text(format(value)).transaction { $0.animation = nil }
    }
}

// The app's haptics: the six words every one of his iPhone apps shares (manifesto, 2026-11-14), each only ever in answer
// to his own touch. SwiftUI's sensoryFeedback follows the system's haptics switch by itself.
extension SensoryFeedback {
    static let tick = SensoryFeedback.selection
    static let snap = SensoryFeedback.impact(flexibility: .soft, intensity: 0.5)
    static let tap = SensoryFeedback.impact(weight: .light)
    static let thunk = SensoryFeedback.impact(weight: .medium)
    static let done = SensoryFeedback.success
    static let warn = SensoryFeedback.warning
}

struct SectionHead: View {
    let text: String
    var trailing: String? = nil
    // The section's own name again: inside a W8.1 hub section, whose header already names it, it is left out (run 136 gate:
    // "for you / artists for you", "all plays / recent", "settings / scrobbler", "your tide" under "more").
    var restatesHub = false
    @Environment(\.w8Section) private var inSection
    @ScaledMetric(relativeTo: .title) private var k: CGFloat = 1
    var body: some View {
        if restatesHub && inSection { EmptyView() } else { head }
    }
    // Open flat a head inside a section is the hub's own section header (Windows 8.1's Subheader, 20 pt = 27 u; W8Hub): it was
    // 28 pt, larger than the header it stood under ("on repeat" over "lately"), and "your tide" stood larger and lower than
    // "overview" beside it. Its line is the header's too: what follows starts 44 u under it, S.head of them the caller's.
    // Folded and upright, PhoneTextGroupHeaderStyle's 32 px (S.large; it was 28, smaller than the names in its own list).
    private var head: some View {
        HStack(alignment: .firstTextBaseline) {
            // Zune's section name: large, light, lowercase, hung from the page's left edge.
            Text(text.lowercased()).font(.zuneLower(size: inSection ? 27 * W8.unit : S.large * k)).foregroundStyle(.white.opacity(0.96)).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 8)
            // (PhoneTextSmallStyle beside it on the phone, 18.667 px, as the labels under figures; 8.1's 11 pt open flat.)
            if let trailing { Text(trailing).font(.zune(size: inSection ? 15 : 18)).monospacedDigit().foregroundStyle(S.soft).lineLimit(1) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(height: inSection ? 44 * W8.unit - S.head : nil, alignment: .topLeading)
        // On a page under the side strip, a head that starts beside its clock, Wi-Fi or Back stops short of them (warden #52,
        // run 160 lfm-search: the count "37" under Back).
        .clearOfBox()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

extension W8 {
    // Windows 8.1's pixel in this window (W8Hub's u): a page is 768 of them tall, kept between 0.8 and 1.15 pt.
    @MainActor static var unit: CGFloat { min(1.15, max(0.8, Win.bounds.height / 768)) }
}

// A figure and what it counts: the number is the graphic.
struct Figure: View {
    let value: String
    let label: String
    var size: CGFloat = WP.pt(30)
    // In a grid of equal columns, how far a label may run into the gap after its column before it is drawn smaller: "vs the
    // week before" stood about 5 % smaller than the labels beside it in the report's 137 pt columns upright (run 185).
    var labelSpill: CGFloat = 0
    // The longest figure of its grid at `size`: every column is as wide, so they all take the size the longest can have.
    var widest: CGFloat = 0
    @Environment(\.entranceIndex) private var entrance
    // Its page says what it is still waiting for (PlacesSaid).
    @Environment(\.placesSaid) private var said
    // A change against the span before, "↑ 12%": the arrow two thirds of the figure's size beside it, as Charts draws it
    // (title3 beside 30 pt), so the report and Charts say and draw it one way.
    private var arrow: String? { value.hasPrefix("↑ ") ? "↑" : value.hasPrefix("↓ ") ? "↓" : nil }
    var body: some View {
        // Not known yet ("–"): its place held but empty and its label faint, then the value fades in (WinJS fadeIn), never a
        // row of dashes for seconds that cut to figures (run 140 whole-app review: the album page's "–" for ~4 s).
        let pending = value == "–"
        VStack(alignment: .leading, spacing: S.pair) {
            // A value that lands later cross-fades in its place (run 107 gate: figures popped in one frame after a push).
            Group {
                if widest > 80 {
                    ViewThatFits(in: .horizontal) { sized(1); sized(0.93); sized(0.86); sized(0.79); sized(0.72) }
                } else { figure(size) }
            }
                .opacity(pending ? 0 : 1)
                // One height whatever the shrink, so labels in a row of figures share a line.
                .frame(height: ceil(size * 1.2), alignment: .bottom)
            // What it counts, as WP labels a value: PhoneTextSmallStyle, 18.667 px, lowercase, in the subtle colour; never
            // tracked bold capitals (fidelity-audit-1214 F3: two label systems side by side, "plays" beside "LISTENING").
            Text(label.lowercased()).font(.zune(size: WP.pt(18))).foregroundStyle(Z.subtle).lineLimit(1).minimumScaleFactor(0.75)
                .padding(.trailing, -labelSpill)
                .opacity(pending ? 0.45 : 1)
        }
        // (In a page still unseen: none, or it was half-way as the page was shown; run 281, tap-album 33.34.)
        .animation(TurnState.shared.unseen ? nil : .linear(duration: 0.25), value: pending)
        // The value and its label enter together, once the page has landed and the value is known (Enters): never a faint
        // label standing alone, never a figure cut in (run 173 review, #34: the folded artist page's six labels stood bare).
        // Only when the wait has gone on for a second does the label come first, faint, so the place is not a hole in the page.
        .enters(entrance, ready: !pending || said)
        .accessibilityElement(children: .combine)
    }
    private func figure(_ size: CGFloat) -> some View {
        HStack(spacing: 4) {
            if let arrow { Text(arrow).font(.zune(size: size * 0.67)).foregroundStyle(.white) }
            Text(arrow == nil ? value : String(value.dropFirst(2))).font(.zune(size: size, .light)).monospacedDigit().foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                .contentTransition(.opacity)
        }
    }
    // As wide as the grid's longest would be at this size, so every figure of it chooses the same one.
    private func sized(_ k: CGFloat) -> some View { figure(size * k).frame(minWidth: widest * k, alignment: .leading) }
}

extension View {
    // What was a glass card is a plain block hung from the page's left edge, under its head: Zune boxes nothing, and
    // some forty panes of glass each sampling the ground were the app's heaviest drawing (run 39 review, fault 8).
    func card(_ radius: CGFloat = S.corner) -> some View {
        self.frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension String { var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }

func number(_ n: Int) -> String { n.formatted(.number) }
func compact(_ n: Int) -> String { n >= 10_000 ? n.formatted(.number.notation(.compactName).precision(.fractionLength(0...1))) : n.formatted(.number) }

// When something was played, said the way he'd say it.
func when(_ d: Date?) -> String {
    guard let d else { return "" }
    let gap = Clock.now.timeIntervalSince(d)
    if gap < 60 { return "just now" }
    if gap < 3600 { return "\(Int(gap / 60)) min ago" }
    let time = d.formatted(date: .omitted, time: .shortened).plainSpaces
    // Another day says which: "yesterday at 11:52 PM", "Tuesday at 9:10 PM".
    if !Calendar.current.isDate(d, inSameDayAs: Clock.now) { let n = dayName(d); return "\(n == "yesterday" ? n : n.capitalizedFirst) at \(time)" }
    return "at \(time)"
}
func dayName(_ d: Date) -> String {
    let cal = Calendar.current
    let today = cal.startOfDay(for: Clock.now)
    let day = cal.startOfDay(for: d)
    let back = cal.dateComponents([.day], from: day, to: today).day ?? 0
    if back == 0 { return "today" }
    if back == 1 { return "yesterday" }
    if back < 7 { return d.formatted(.dateTime.weekday(.wide)).lowercased() }
    return d.formatted(.dateTime.month(.wide).day()).lowercased()
}

// The page behind everything: the cover of what's on (or last played), blurred to colour, over the near-black ground;
// darker toward the foot so lists stay easy to read. Every tab paints the same one from the same kept picture, so going
// between tabs shows the same backdrop with nothing redrawn or faded in.
// It holds still. It drifted at 30 frames a second under every glass card, which redrew the whole screen while a song
// played and moved the ground on every fourth frame of a scroll (run 39 review, fault 8). A new cover crossfades over
// the old one, which stays under it until the new one is in: never black between (fault 2).
struct Backdrop: View {
    // Zune HD's and WP7's music hub (Richard, 2026-11-25: "there should be more imagery and color"): the picture of what's
    // on (or the page's own album) big and sharp behind the page, larger than the screen and running off its right edge,
    // under a black wash so white type reads (WP7: "dark and low contrast, a black overlay"). Never blurred.
    let ref: ArtRef?
    var moving: Bool = false
    var dim: Double = 0
    var body: some View {
        // Laid out in an overlay of a colour that already covers the safe areas: inside a background the reader was given
        // the page's safe frame and the picture stopped short of the side strip and the foot (run 60).
        ScreenBleed { g in
            ZStack(alignment: .topLeading) {
                Color.black
                // No picture at all (nothing played yet, Last.fm not answering, a friend with no picture): a soft grey
                // light from the top right rather than a pitch-black page (audit items 16 and 19, lfm-charts-down). It was
                // a wash of the accent, which turned every such page pink: his friends, most of whom have no picture
                // (Richard, 12-23: "dont like the friends tab being pink"). The accent is for marks only (S.accent).
                if ref == nil {
                    LinearGradient(colors: [.white.opacity(0.10), .white.opacity(0.03), .black], startPoint: .topTrailing, endPoint: .bottomLeading)
                }
                let side = max(g.height, g.width) * 1.08
                GroundDissolve(pick: ref.map { GroundPick(ref: $0, treat: .muted) }) { p in
                    // Dim and desaturated, as WP7.5's artist pages set their photo behind the pivot.
                    // The desaturation baked into the picture (no filter on a screen-sized layer). A new picture is a new
                    // layer faded over the old (Ground's slow cross-fade), never swapped in one frame.
                    TreatedArt(p.ref, .muted)
                        .frame(width: side, height: side)
                        .clipped()
                        // Never short of the left edge: open flat the screen is wider than tall (gate on build 78: a
                        // black strip down the left behind ROTATION).
                        .offset(x: min(0, g.width - side * 0.82), y: -side * 0.06)
                }
                if ref != nil {
                    // One even wash, a little deeper at the top (the small capitals, the clock) and toward the foot (the lists).
                    // It was all but black across the top and at the foot to bury the cover's own title; the title is taken
                    // out of the picture itself now (ArtStore.calm).
                    LinearGradient(stops: [.init(color: .black.opacity(min(1, 0.7 + dim)), location: 0),
                                           .init(color: .black.opacity(min(1, 0.58 + dim)), location: 0.2),
                                           .init(color: .black.opacity(min(1, 0.62 + dim)), location: 0.45),
                                           .init(color: .black.opacity(0.8), location: 0.8),
                                           .init(color: .black.opacity(0.88), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
            }
            // Pinned to the top left, as now playing's is (12-23, thing 1: a black band 17 pt wide down the right edge of every
            // hub upright, 24 pt folded): the picture is larger than the screen, so the stack grew to it and was centred,
            // which pulled the whole ground 213 pt left and its right edge short of the screen's.
            .frame(width: g.width, height: g.height, alignment: .topLeading)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

// A ground's picture changing for another: the one there stands whole, untouched, until the new one is decoded and then until
// the new one has faded in over it; only then is it let go. Nothing leaves by a transition: a view on its way out of a stack is
// drawn behind what stays in it, here behind the stack's black, so the old picture was gone in one frame and the new one came up
// out of black (run 271: record-tile 40.90, record-page 39.70 and 81.80, posture-inner 42.10; run 267 the same).
// `treat` nil: a photo as it is.
struct GroundPick: Equatable { let ref: ArtRef; let treat: ArtStore.Treat? }
private struct GroundLayer: Identifiable { let id: Int; let pick: GroundPick; var on: Bool }
struct GroundDissolve<C: View>: View {
    let pick: GroundPick?
    @ViewBuilder let picture: (GroundPick) -> C
    @State private var layers: [GroundLayer]
    @State private var serial = 1
    @Environment(\.accessibilityReduceMotion) private var still
    init(pick: GroundPick?, @ViewBuilder picture: @escaping (GroundPick) -> C) {
        self.pick = pick; self.picture = picture
        _layers = State(initialValue: pick.map { [GroundLayer(id: 0, pick: $0, on: true)] } ?? [])
    }
    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(layers) { l in picture(l.pick).opacity(l.on ? 1 : 0).zIndex(Double(l.id)) }
        }
        .task(id: pick) { await change() }
    }
    private func change() async {
        guard let pick else { if !layers.isEmpty { layers = [] }; return }
        guard layers.last?.pick != pick else { return }
        // The first of all has nothing to fade in over.
        if layers.isEmpty { layers = [GroundLayer(id: 0, pick: pick, on: true)]; return }
        // Its picture first, so its very first frame is whole.
        if let t = pick.treat { _ = await ArtStore.shared.treated(pick.ref, t) } else { _ = await ArtStore.shared.image(pick.ref, px: 1000) }
        guard !Task.isCancelled else { return }
        let n = serial
        serial += 1
        // Laid out and drawn once unseen, then faded in.
        layers.append(GroundLayer(id: n, pick: pick, on: false))
        try? await Task.sleep(nanoseconds: 34_000_000)
        guard let i = layers.firstIndex(where: { $0.id == n }) else { return }
        TileClock.shared.moves(Ground.fade)
        withAnimation(still ? .linear(duration: W8.crossFade) : .easeInOut(duration: Ground.fade)) { layers[i].on = true } completion: {
            // Whatever lies under one that is whole.
            layers.removeAll { $0.id < n }
        }
    }
}

// One ground per visit (WP7 study §2; Richard, 11-26: "i dont like how background cover changes so quickly"). WP7's hub
// set ONE picture behind the panorama, the photo of the artist last played, and kept it for the whole visit ("only one
// image displayed at any given time"; "the Panorama is not designed to have a dynamic background", its author). So home,
// every hub and the pages that borrow it paint `Ground.hubs`: the artist's photo (Deezer, ArtistPhotos), else the cover,
// chosen once; it moves only for a new artist, never sooner than 30 s after the last change, and only once the new picture
// is baked, by a slow 1.2 s cross-fade. Now playing paints `Ground.now`: the same rule per artist with no hold, as WP7 held
// one photo per artist and faded the next in once it had loaded.
@MainActor @Observable final class Ground {
    static let hubs = Ground(now: false)
    static let now = Ground(now: true)
    struct Pick: Equatable { let ref: ArtRef; let treat: ArtStore.Treat; let artist: String }
    private(set) var pick: Pick?
    @ObservationIgnored private let forNow: Bool
    @ObservationIgnored private var since = Date.distantPast
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var aim: String?
    static let fade = 1.2
    private var hold: Double { forNow ? 0 : 30 }
    private init(now: Bool) { forNow = now }
    func follow(_ s: Scrobble?) {
        guard let s else { return }
        let a = ArtistPhotos.norm(s.artist)
        if aim == a { return }
        // This artist's photo already: nothing changes (his next song by the same artist keeps the same ground).
        if let p = pick, ArtistPhotos.norm(p.artist) == a, p.ref.isPhoto { return }
        job?.cancel()
        aim = a
        // The very first: at once, from what's ready now (the cover stands in for a photo not yet found).
        if pick == nil {
            let lp = look(s, photo: true)
            if let r = ArtistPhotos.shared.photo(s.artist, lp) { pick = Pick(ref: r, treat: lp, artist: s.artist); since = Date(); aim = nil; return }
            pick = Pick(ref: s.art, treat: look(s, photo: false), artist: s.artist); since = Date()
        }
        job = Task { [weak self] in
            guard let self else { return }
            let lp = self.look(s, photo: true)
            await ArtistPhotos.shared.prepare(s.artist, looks: [lp])
            guard !Task.isCancelled else { return }
            var next: Pick
            if let r = ArtistPhotos.shared.photo(s.artist, lp) { next = Pick(ref: r, treat: lp, artist: s.artist) }
            else {
                // No photo: a cover already showing for this artist stays; else the cover, baked first.
                if let p = self.pick, ArtistPhotos.norm(p.artist) == a { self.aim = nil; return }
                let t = self.look(s, photo: false)
                _ = await ArtStore.shared.treated(s.art, t)
                next = Pick(ref: s.art, treat: t, artist: s.artist)
            }
            let wait = self.hold - Date().timeIntervalSince(self.since)
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            guard !Task.isCancelled, self.aim == a else { return }
            self.aim = nil
            guard next != self.pick else { return }
            self.since = Date()
            withAnimation(.easeInOut(duration: Self.fade)) { self.pick = next }
        }
    }
    private func look(_ s: Scrobble, photo: Bool) -> ArtStore.Treat { forNow ? (photo ? .tinted(Store.tint(s.art)) : .duotone) : .muted }
}

// Zune desktop's Now Playing: the picture of what's on across the whole screen in one colour (a duotone in the cover's
// own colour, no blur). The artist and album in giant capitals over it are gone (12-23, thing 3: they ran through "#412 of
// your songs" and the song page's "about"; and his "No all caps"): the artist's name has a band of its own on the page,
// where no words are (NowPlayingHub).
struct NowBackdrop: View {
    let song: Scrobble?
    var body: some View {
        ScreenBleed { g in
            ZStack(alignment: .topLeading) {
                Color.black
                if song != nil {
                    let side = max(g.height, g.width) * 1.05
                    // WP7's now playing (study §2): the artist's photo, one per artist, held while his songs play and
                    // faded to the next artist's once it's ready (Ground.now), never a cover per song. Baked look, no filter.
                    GroundDissolve(pick: Ground.now.pick.map { GroundPick(ref: $0.ref, treat: $0.treat) }) { pick in
                        // Drifting slowly (Windows Phone 8's and Windows 8's now playing: the artist's picture alive behind
                        // the song, never still, never quick): Core Animation's, so no frame of it is the main thread's.
                        let treat = pick.treat ?? .muted
                        Drifting(key: pick.ref.key + treat.tag) {
                            TreatedArt(pick.ref, treat).frame(width: side, height: side)
                        }
                            .frame(width: side, height: side)
                            .clipped()
                            // Never short of the left edge: open flat the screen is wider than tall and 0.85 of the side
                            // left a black strip down the left pane.
                            .offset(x: min(0, g.width - side * 0.85), y: g.height - side)
                    }
                    // Darker down the lower half, under the figures and the body text.
                    LinearGradient(stops: [.init(color: .black.opacity(0.45), location: 0), .init(color: .black.opacity(0.25), location: 0.38),
                                           .init(color: .black.opacity(0.62), location: 0.6), .init(color: .black.opacity(0.8), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
            }
            // Pinned to the top left: the picture is larger than the screen, so the stack grew to it and was centred,
            // which pulled everything up and left (a black column under the side strip folded, a black band at the foot,
            // the artist's name starting off screen: "DIA SOREL").
            .frame(width: g.width, height: g.height, alignment: .topLeading)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

// A picture that drifts (Windows 8's and Windows Phone 8's music, lastfm.md §30.6; the study's §8): a slow pan and zoom,
// 1.04 to 1.12 of its size and a few points across, out over 24 s and back, eased at both ends, as Xbox Music moved the
// artist's photo behind now playing. The content is hosted once and moved as a layer by the render server at up to 30 Hz
// (a speed under 1 pt a second needs no more), so nothing of it is laid out or drawn again in its frames: the drift of
// run 39 ran on the main thread and redrew the screen 30 times a second (fault 8). Still under Reduce Motion.
// Drawn off screen (HubWarm's ImageRenderer) it is the plain picture: a UIKit host made inside an ImageRenderer took the
// app down a second after home appeared (run 84, every film that launched on home).
private struct OffscreenKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var offscreen: Bool { get { self[OffscreenKey.self] } set { self[OffscreenKey.self] = newValue } } }
struct Drifting<C: View>: View {
    let key: String
    @ViewBuilder let content: () -> C
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.offscreen) private var offscreen
    var body: some View {
        #if canImport(UIKit)
        if still || offscreen { content() } else { DriftHost(key: key, content: AnyView(content())) }
        #else
        content()
        #endif
    }
}
#if canImport(UIKit)
private struct DriftHost: UIViewRepresentable {
    let key: String
    let content: AnyView
    final class Box: UIView {
        let host = UIHostingController(rootView: AnyView(EmptyView()))
        var key = ""
        override init(frame: CGRect) {
            super.init(frame: frame)
            host.view.backgroundColor = .clear
            host.view.isUserInteractionEnabled = false
            // The picture fills the box exactly: no safe area of its own pushing it in from the screen's edges.
            host.safeAreaRegions = []
            addSubview(host.view)
            isUserInteractionEnabled = false
        }
        required init?(coder: NSCoder) { nil }
        override func layoutSubviews() {
            super.layoutSubviews()
            host.view.bounds = CGRect(origin: .zero, size: bounds.size)
            host.view.center = CGPoint(x: bounds.midX, y: bounds.midY)
            if host.view.layer.animation(forKey: "drift") == nil, bounds.width > 0 { drift() }
        }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            // Animations are taken off a layer that leaves the window; put back when it returns.
            if window != nil { setNeedsLayout() }
        }
        func drift() {
            let w = bounds.width
            let a = CABasicAnimation(keyPath: "transform")
            a.fromValue = CATransform3DMakeScale(1.04, 1.04, 1)
            var to = CATransform3DMakeScale(1.12, 1.12, 1)
            to = CATransform3DTranslate(to, -w * 0.02, w * 0.012, 0)
            a.toValue = to
            a.duration = 24
            a.autoreverses = true
            a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            a.isRemovedOnCompletion = false
            host.view.layer.add(a, forKey: "drift")
        }
    }
    func makeUIView(context: Context) -> Box { let b = Box(); b.key = key; b.host.rootView = content; return b }
    func updateUIView(_ b: Box, context: Context) {
        // The picture is drawn again only when it is another picture.
        if b.key != key { b.key = key; b.host.rootView = content }
    }
}
#endif

// What scrolls up a page passes out of sight at the foot of the bar's row, behind Back and the clock, and the page's own
// ground shows there (run 185, finding 11 and second review 7: a solid black band stood across a scrolled artist page, over a blue
// ground; "why is there a black bar"). The band was WP7's tray drawn over the content; these pages have a ground of their own
// now, so the content is cut instead, at a hard line as a pivot's pages are cut under its names, and whatever the ground is
// (a photo, a cover's colours) runs to the top untouched: it is drawn behind this, never under the cut.
// Cut by a box's own bounds, not a mask (a mask on a page's scroll is an off-screen pass in every frame, run 39 review,
// fault 8): the content is set in a box whose top edge is the bar's foot and whose other edges are far off, and the box
// clips. Its size and place never change for the content, which is laid out exactly as without it.
// Only once something has scrolled under the bar: at rest the page's picture runs to the top as a hub's does, the small
// capitals on Back's row (run 63 gate: a black bar holding Back, the page "artificially lowered").
struct BarFade: ViewModifier {
    var on = true
    @State private var rest = RestInsets()
    private static let far: CGFloat = 4000
    func body(content: Content) -> some View {
        GeometryReader { g in
            let read = rest.read(g)
            let minY = read.bottom - read.size.height
            let top = max(read.insets.top, minY)
            // The bar's foot in the page's own space; no bar across the top (folded: the clock is on the side strip), no cut.
            let cut: CGFloat = on && top > 30 ? (TopBar.across()?.maxY ?? top) - minY : -Self.far
            content
                .frame(width: g.size.width, height: g.size.height)
                .padding(EdgeInsets(top: -cut, leading: Self.far, bottom: Self.far, trailing: Self.far))
                .clipped()
                .padding(EdgeInsets(top: cut, leading: -Self.far, bottom: -Self.far, trailing: -Self.far))
        }
        .watched(rest)
    }
}
// Where a cover tapped opens its page from, so the page grows out of it and shrinks back into it.
private struct ZoomSpaceKey: EnvironmentKey { static let defaultValue: Namespace.ID? = nil }
extension EnvironmentValues {
    var zoomSpace: Namespace.ID? { get { self[ZoomSpaceKey.self] } set { self[ZoomSpaceKey.self] = newValue } }
}
struct ZoomSource: ViewModifier {
    let id: String
    @Environment(\.zoomSpace) private var space
    func body(content: Content) -> some View {
        #if os(iOS)
        if let space { content.matchedTransitionSource(id: id, in: space) } else { content }
        #else
        content
        #endif
    }
}
extension View {
    func zoomSource(_ id: String) -> some View { modifier(ZoomSource(id: id)) }
    @ViewBuilder func zoomed(_ id: String, _ space: Namespace.ID) -> some View {
        #if os(iOS)
        self.navigationTransition(.zoom(sourceID: id, in: space))
        #else
        self
        #endif
    }
}

// Zune's tilt: what's under the finger tips back in three dimensions and sinks a little, and springs back with a small
// overshoot when let go. The answer to a press is the tilt, never a change of colour; the weight is in the press, none
// in the drag.
struct Press: ButtonStyle {
    var depth: CGFloat = 0.955
    func makeBody(configuration: Configuration) -> some View {
        // Folded and upright WP7's TiltEffect [S4]: the sink and a thumb's tip, no colour change; back 200 ms after release, over
        // 100 ms. Open flat Windows 8.1's pointerDown (97.5 % in 167 ms) and Start's tip toward the finger (W8TiltPress).
        Tilt(depth: depth).makeBody(configuration: configuration)
    }
}

// The one short note for any press that didn't go through (Richard, 12-22: "do more polish like that": a press answers at
// once, says done only when confirmed, and says when it failed; warden #114). Call PressNote.show("Didn't save the love. Try
// again."). A flat band of the accent across the foot of the screen, WP's toast in its own colour and type; at the foot and
// not the top, where the clock, Wi-Fi and Back stand in one posture or another. One or two lines, gone by itself after
// 4.5 s, or at a tap. It fades (WinJS fadeIn 250 ms, fadeOut 167 ms, linear): no source gives the phone's own toast timings.
@MainActor @Observable final class PressNote {
    static let shared = PressNote()
    private(set) var text: String?
    @ObservationIgnored private var count = 0
    static func show(_ t: String) { shared.say(t) }
    static func hide() { withAnimation(.linear(duration: W8.fadeOut)) { shared.text = nil } }
    private func say(_ t: String) {
        count += 1
        let mine = count
        withAnimation(.linear(duration: W8.fadeIn)) { text = t }
        #if canImport(UIKit)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        UIAccessibility.post(notification: .announcement, argument: t)
        HitchLog.shared.note("note " + t)
        #endif
        Task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            if count == mine { Self.hide() }
        }
    }
}
// Laid over the whole app once (RootView); it finds the foot itself, whatever the overlay's alignment.
struct PressNoteBar: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            if let t = PressNote.shared.text {
                Button { PressNote.hide() } label: {
                    Text(t).font(.zune(size: WP.pt(19))).foregroundStyle(.white).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, S.margin).padding(.vertical, 14)
                        .background { Rectangle().fill(S.accent).ignoresSafeArea(edges: [.bottom, .horizontal]) }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Dismisses the note")
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
}

// The build's poses: launch arguments that put a screen in a state to be shot. Never set on the phone.
enum Pose {
    static let name = UserDefaults.standard.string(forKey: "pose") ?? ""
    static var tab: Int { UserDefaults.standard.integer(forKey: "tab") }
    static var panel: Int { UserDefaults.standard.integer(forKey: "panel") }
    // Where on the page a pose's state is: scrolled to, so the shot shows it (-pose scrub held an hour off the screen).
    // Where on the page, said on its own (-poseAt eras) when the pose's name is taken by the page it opens or isn't needed.
    static let at = UserDefaults.standard.string(forKey: "poseAt")
    static var anchor: String? { at ?? named }
    private static var named: String? { name == "scrub" ? "day" : name == "sync" ? "reading" : name == "collage" || name == "range-collage" ? "collage" : name == "ask" ? "ask" : name == "portrait" ? "portrait" : nil }
}

// For the build's films (-launchLog YES, never on the phone): how long after the process began each step of a launch
// came, to Caches/launch-log.txt, so a slow first frame is found in numbers.
enum LaunchLog {
    static let on = UserDefaults.standard.bool(forKey: "launchLog")
    static let start: Date = {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return Date() }
        let t = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: TimeInterval(t.tv_sec) + TimeInterval(t.tv_usec) / 1_000_000)
    }()
    static func mark(_ what: String) {
        guard on else { return }
        let line = String(format: "%@ %.3f s %@\n", ProcessInfo.processInfo.processIdentifier.description, Date().timeIntervalSince(start), what)
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("launch-log.txt")
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? Data(line.utf8).write(to: url) }
    }
}

// For the build's films (-launchLog YES): a page says it is up with its content (Caches/ready.txt, one word a line), so a
// film's gestures wait for it instead of a fixed sleep (run 140: on a slow host Charts' pans came before the hub was up).
enum FilmReady {
    static func mark(_ what: String) {
        guard LaunchLog.on else { return }
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("ready.txt")
        let line = what + "\n"
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? Data(line.utf8).write(to: url) }
    }
}

// For the build's films (-launchLog YES): where a thing a film taps is on screen, by name (Caches/aim.txt, "name x y" in
// fractions of the window, the newest line last), so the rig taps a real row rather than a fraction a layout change moves.
// Run 172: since d52b965 put "any time" on its own row, folded (0.4, 0.62) fell in the gap above "top artists" and the
// folded tap-artist, tap-album, tap-track and back-swipe-slow films never opened a page.
struct FilmAim: ViewModifier {
    let name: String
    @Environment(\.offscreen) private var offscreen
    func body(content: Content) -> some View {
        #if canImport(UIKit)
        // Read by UIKit in window points (a pivot's pages are hosted on their own, where SwiftUI's global space is the
        // page's, not the window's), twice a second while it is in a window.
        if LaunchLog.on && !offscreen && !name.isEmpty {
            content.background(FilmAimProbe(name: name).allowsHitTesting(false).accessibilityHidden(true))
        } else { content }
        #else
        content
        #endif
    }
}
#if canImport(UIKit)
private struct FilmAimProbe: UIViewRepresentable {
    let name: String
    final class Probe: UIView {
        var name = ""
        private var timer: Timer?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            timer?.invalidate(); timer = nil
            guard window != nil else { return }
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.report() }
            }
            report()
        }
        func report() {
            guard let w = window, !isHidden, alpha > 0 else { return }
            FilmAimFile.note(name, convert(bounds, to: w))
        }
    }
    func makeUIView(context: Context) -> Probe { let v = Probe(); v.isUserInteractionEnabled = false; v.backgroundColor = .clear; v.name = name; return v }
    func updateUIView(_ v: Probe, context: Context) { v.name = name }
}
#endif
@MainActor enum FilmAimFile {
    private static var last: [String: CGPoint] = [:]
    static func note(_ name: String, _ r: CGRect) {
        let w = Win.bounds
        // (Down to 10 pt wide: a switch's thumb is 14, and at 20 its two ends were never written down.)
        guard w.width > 100, r.width > 10, r.height > 10 else { return }
        let c = CGPoint(x: r.midX, y: r.midY)
        // On screen and clear of the edges (a pivot builds its neighbours off to the side).
        guard c.x > 24, c.x < w.width - 24, c.y > 24, c.y < w.height - 24 else { return }
        put(name, c, w)
        // A Start tile's corner too ("tile-profile-corner"), a fifth of the way in from its top left: pressed at its middle a
        // tile only sinks, as Windows Phone's does, and a film of that shows no tilt (run 217, home-tap 34.33: the tile 6 %
        // smaller from one frame to the next and flat, read as "no tilt seen"). Pressed here it tips toward the finger.
        if name.hasPrefix("tile-") { put(name + "-corner", CGPoint(x: r.minX + r.width * 0.2, y: r.minY + r.height * 0.2), w) }
    }
    private static func put(_ name: String, _ c: CGPoint, _ w: CGRect) {
        if let p = last[name], abs(p.x - c.x) < 2, abs(p.y - c.y) < 2 { return }
        last[name] = c
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("aim.txt")
        let line = String(format: "%@ %.4f %.4f\n", name, c.x / w.width, c.y / w.height)
        // Off the main thread (12-24): every named row of a page wrote its line as the page came into the window, 38 of the 44
        // samples of a 165 ms stall in run 229's tap-artist-portrait. The rig was timing itself.
        lane.async {
            if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
            else { try? Data(line.utf8).write(to: url) }
        }
    }
    private static let lane = DispatchQueue(label: "rotation.film.aim", qos: .utility)
}

// For the build's films (-hitchLog YES, never on the phone): the frame times, so a film's smoothness is read in numbers
// rather than from the runner's own recording (run 39 review, F-B). A display link counts every frame later than one
// and a half refresh intervals. Caches/hitches.txt gets one line a second (that second's frames, late frames, frames
// missed and longest gap, so a hitch can be matched to the moment of the film it fell in) under a first line of totals.
// The build's films can switch one moving thing off (-off wave,wall,drift,shadow), so the hitch log can say which of
// them costs frames rather than a guess (run 41: his page held 15 frames a second at rest with a song on).
enum Diag {
    private static let offs = Set((UserDefaults.standard.string(forKey: "off") ?? "").split(separator: ",").map(String.init))
    static func off(_ s: String) -> Bool { offs.contains(s) }
}
#if canImport(UIKit)
@MainActor final class HitchLog: NSObject {
    static let shared = HitchLog()
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0, began: CFTimeInterval = 0, mark: CFTimeInterval = 0
    private var total = (frames: 0, late: 0, missed: 0, longest: 0.0)
    private var second = (frames: 0, late: 0, missed: 0, longest: 0.0)
    private var lines: [String] = []
    private var layout = ""
    // The app's memory at its peak in the film (phys_footprint, what iOS judges it by; warden #92: iOS closed it six times
    // in a day on 12-02).
    private var peakMB = 0.0
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return r == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }
    func start() {
        guard UserDefaults.standard.bool(forKey: "hitchLog"), link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        // And what the main thread was doing in each stall (LFMStalls.swift).
        StallSampler.always = true; StallSampler.armed = true
        StallSampler.shared.start()
        DyldWatch.start()
    }
    // A line at a given media time (a library loaded on another thread, named later).
    func note(_ s: String, at t: CFTimeInterval) {
        guard link != nil else { return }
        lines.append(String(format: "t %5.1f ", max(0, t - began)) + s)
    }
    // Where a horizontal swipe came to rest, relative to where it began ("land 1" a page on, "land 0" sprung back), for
    // the films' check that a swipe turned the page it should (ci/lfm-sim.sh lands).
    func note(_ s: String) {
        guard link != nil else { return }
        lines.append(String(format: "t %5.1f ", last - began) + s)
    }
    // The app behind others: no frames are asked for, so none were late. Counted as one, the three seconds the dots-return film is
    // away were its "2973 ms frame", and the close of the hold-tag film its 2900 (run 267, folded).
    private var watches = false
    private func watchAway() {
        guard !watches else { return }
        watches = true
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.away = true }
        }
    }
    private var away = false
    @objc private func tick(_ l: CADisplayLink) {
        let now = l.timestamp
        watchAway()
        // (The first frame after it: whatever is slow in coming back is in the frames that follow.)
        if away, last > 0, UIApplication.shared.applicationState != .background {
            away = false
            lines.append(String(format: "t %5.1f back after %.0f ms behind other apps", now - began, (now - last) * 1000))
            last = now; mark = now; second = (0, 0, 0, 0)
            return
        }
        let interval = max(l.targetTimestamp - l.timestamp, 1.0 / 120)
        StallSampler.beat = now
        guard last > 0 else { last = now; began = now; mark = now; StallSampler.origin = now; return }
        let gap = now - last
        last = now
        let late = gap > interval * 1.5, missed = late ? Int((gap / interval).rounded()) - 1 : 0
        total.frames += 1; second.frames += 1
        if late { total.late += 1; second.late += 1; total.missed += missed; second.missed += missed }
        total.longest = max(total.longest, gap); second.longest = max(second.longest, gap)
        guard now - mark >= 1 else { return }
        DyldWatch.drain()
        // The app's own word on its layout, whenever the window changes shape (run 179: 27 folded films ran with the phone on
        // its side in the W8 layout while the runner's screenshots passed as portrait; ci/lfm-sim.sh pose_verify and the
        // films' pose check read these lines).
        let wb = Win.bounds
        let lay = String(format: "%.0fx%.0f %@", wb.width, wb.height, wb.width > wb.height ? "w8" : "wp")
        if wb.width > 0, lay != layout { layout = lay; lines.append(String(format: "t %5.1f layout ", now - began) + lay) }
        // (pager: how many times a pivot told its names where it is in this second; in a drag it should match the frames.)
        // (laid: how many times a page's readers were asked for its layout in this second, LaidCount.)
        lines.append(String(format: "t %5.1f frames %3d late %2d missed %3d longest_ms %4.0f pager %3d laid %3d", now - began, second.frames, second.late, second.missed, second.longest * 1000, PagerMotion.moves, LaidCount.n))
        PagerMotion.moves = 0; LaidCount.n = 0
        second = (0, 0, 0, 0); mark = now
        peakMB = max(peakMB, Self.footprintMB())
        let head = String(format: "total seconds %.1f frames %d late %d missed %d longest_ms %.0f interval_ms %.1f peak_mb %.0f", now - began, total.frames, total.late, total.missed, total.longest * 1000, interval * 1000, peakMB)
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("hitches.txt")
        try? Data(([head] + lines).joined(separator: "\n").utf8).write(to: url, options: .atomic)
    }
}
#endif

#if canImport(UIKit)
// Which system libraries are loaded while the app runs, and when (films only, with the hitch log): run 174's first fold
// stood 2.4 s in a UIKit soft link (SoftLinking _sl_dlopen under the scene's settings update) and the first tap paid
// first-use costs the sampler can't name. Each image loaded after launch goes in the log as "dyld NAME", so the next
// round can load it during idle instead. The callback only records the header's address (no dladdr under dyld's lock);
// names are read on a utility queue.
enum DyldWatch {
    private static let pending = OSAllocatedUnfairLock<[(UInt, CFTimeInterval)]>(initialState: [])
    nonisolated(unsafe) private static var live = false
    static func start() {
        guard !live else { return }
        _dyld_register_func_for_add_image { mh, _ in
            guard DyldWatch.live, let mh else { return }
            let t = CACurrentMediaTime(), a = UInt(bitPattern: mh)
            DyldWatch.pending.withLock { $0.append((a, t)) }
        }
        live = true
    }
    @MainActor static func drain() {
        let got = pending.withLock { p -> [(UInt, CFTimeInterval)] in let o = p; p.removeAll(); return o }
        guard !got.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async {
            let named = got.map { a, t -> (String, CFTimeInterval) in
                var info = Dl_info()
                guard let p = UnsafeRawPointer(bitPattern: a), dladdr(p, &info) != 0, let f = info.dli_fname else { return ("?", t) }
                let parts = String(cString: f).split(separator: "/")
                // The image's name, and where it lives when the name is seen twice (TextInputUI came in twice on run 175).
                return (parts.suffix(1).joined() + (parts.count > 2 ? " (" + parts[parts.count - 3] + ")" : ""), t)
            }
            DispatchQueue.main.async { for (n, t) in named { HitchLog.shared.note("dyld " + n, at: t) } }
        }
    }
}
#endif

// Everything left of a view's right edge: a clip for type that may run past the page but never under the side strip.
// A title's mask: open to the left and above and below; at the right it ends `keep` short of the frame's edge, faded.
struct TitleEdge: View {
    let keep: CGFloat
    static let fade: CGFloat = 20
    var body: some View {
        if keep > 0 {
            HStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: Self.fade)
                Color.clear.frame(width: keep)
            }
            .padding(.leading, -4000).padding(.vertical, -400)
        } else { RightEdge() }
    }
}

struct RightEdge: Shape {
    func path(in r: CGRect) -> Path { Path(CGRect(x: r.minX - 4000, y: r.minY - 400, width: r.maxX - r.minX + 4000, height: r.height + 800)) }
}

// The page's own way back to its top, given by Page to what's on it (its title, tapped).
private struct PageToTopKey: EnvironmentKey { static let defaultValue: (@MainActor () -> Void)? = nil }
extension EnvironmentValues {
    var pageToTop: (@MainActor () -> Void)? { get { self[PageToTopKey.self] } set { self[PageToTopKey.self] = newValue } }
}

// The newest page title's place (continuum, F25).
@MainActor enum TitleProbe { static let box = FrameBox() }
