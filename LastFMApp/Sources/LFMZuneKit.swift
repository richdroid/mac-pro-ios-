import SwiftUI
import QuartzCore
#if canImport(UIKit)
import UIKit
#endif

// The Zune pass (2026-11-24, lastfm.md §27): Zune's face, its accent, and Windows Phone 7's motion as the Silverlight
// Toolkit wrote it down. Richard: "mirror the zune aesthetic as much as possible, access documentation even".
//
// Type: Selawik, Microsoft's open-source face made to the metrics of Segoe UI (SIL OFL 1.1, bundled unmodified in
// LastFMApp/Fonts with its licence), in Zune's weights: Light for the huge words and figures, Semilight for titles,
// Regular for text, Semibold for the small capitals. Every text style maps onto it at the system's own sizes, scaled
// with Dynamic Type; glyphs it lacks (other scripts) fall back to the system's.
extension Z {
    // Zune's accent: magenta into orange (WP7 magenta D80073 and orange FA6800, the nearest documented values; Zune's own
    // hex wasn't found). For marks only: live, scrobbled, the streak. It never fills.
    static let magenta = Color(red: 0.85, green: 0.0, blue: 0.45)
    static let orange = Color(red: 0.98, green: 0.41, blue: 0.0)
    // ONE accent, WP7's way (Richard, 2026-11-25): Zune's magenta, flat. Kept as a gradient type so every mark that
    // paints with it stays as it is; both ends are the same colour.
    static let accent = LinearGradient(colors: [magenta, magenta], startPoint: .leading, endPoint: .trailing)
    // Second lines, Zune's "subtle" colour: the same face, dimmer.
    static let subtle = Color.white.opacity(0.6)

    // WP7's motion [S4]: ExponentialEase, exponent 6. Ease out for what arrives (fast start, long settle), ease in for
    // what leaves. Fitted to the exponent-6 curve itself within 0.008 (fidelity-audit-1214 F15): (0.16, 1, 0.3, 1) was
    // easings.net's easeOutExpo, 5 % steeper, off most in the turnstile's large-angle frames.
    static func easeOut(_ d: Double = 0.35) -> Animation { .timingCurve(0.17, 1, 0.42, 1, duration: d) }
    static func easeIn(_ d: Double = 0.25) -> Animation { .timingCurve(0.62, 0, 0.84, 0.04, duration: d) }
    // The feathered turnstile's steps, one item after another (Windows Phone Toolkit, TurnstileFeatherEffect.cs): forward out 50 ms,
    // forward in 40, backward out 40, backward in 50.
    static let feather = 0.05, featherIn = 0.04
    // No source: own. How long home's turnstile out spreads its parts' starts over, first to last (the tapped one). 0.06 s, so the
    // tapped part is gone 0.31 s after the tap and the hub is pushed then (gate on build 71: 420 ms of wait and a bare
    // backdrop before the hub turned in).
    static let leaveSpread = 0.06
    // No source: own. Home waits this long after a tap before the hub is pushed: the tapped part's swing (0.25 s, ease in) all but over.
    static let leaveWait = 0.3

    #if canImport(UIKit)
    static func uiFont(_ size: CGFloat, weight: CGFloat) -> UIFont {
        let w: Font.Weight = weight <= -0.35 ? .light : weight < 0.2 ? .regular : weight < 0.35 ? .semibold : .bold
        return UIFont(name: name(w), size: size) ?? UIFont.systemFont(ofSize: size, weight: UIFont.Weight(rawValue: weight))
    }
    #endif
}

extension String {
    // Selawik has no narrow no-break space (iOS puts one before AM and PM), so the fallback drew a wide hole: "7:01  AM"
    // (gate 1, item 11). Plain spaces in every time the app sets.
    var plainSpaces: String { replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ") }
}

// A hub's pivot in every posture, one rule (gate 1, item 7): folded and open upright, the pivot under the hub's small
// capitals; open flat, the small capitals once at the top left, the first page in the left pane under its own huge name,
// and the rest as a pivot in the right pane, its names level with that name. Nothing crosses the fold.
struct HubPivot: View {
    var title: String? = nil
    @Binding var page: Int
    let panels: [Panel]
    @Environment(\.paneLayout) private var pane
    @Environment(\.hubName) private var hubName
    @ScaledMetric(relativeTo: .largeTitle) private var k: CGFloat = 1
    var body: some View {
        if pane {
            // Open flat, a Windows 8.1 hub: the hub's name as the page header, its pages as sections side by side
            // (fable-audit-1209 fix 3).
            W8Hub(title: title ?? hubName ?? Home.title, sections: panels, start: page)
        } else if pane, panels.count > 1, let first = panels.first {
            FoldSplit {
                Page {
                    VStack(alignment: .leading, spacing: 0) {
                        AppTitle(text: title ?? hubName ?? Home.title).frame(height: ceil(20 * min(max(k, 0.9), 1.3)) + 2, alignment: .top).turnstile(0)
                        Text(first.header).font(.zuneLower(size: 58 * min(max(k, 0.9), 1.2))).tracking(-1).foregroundStyle(.white)
                            .lineLimit(1).fixedSize().padding(.leading, S.margin - 2).turnstile(0)
                            .accessibilityAddTraits(.isHeader)
                        first.content.padding(.top, S.head * 2)
                    }
                    .padding(.top, S.head)
                }
                .turnstile(0)
            } right: {
                // Built once the page has turned in (run 105: open flat the push waited 1.16 s for both panes' first build).
                AfterTurn {
                    Pager(.pivot, title: " ", page: Binding(get: { max(page, panels[1].id) }, set: { page = $0 }), top: 0, panels: Array(panels.dropFirst()))
                }
            }
        } else {
            Pager(.pivot, title: title, page: $page, top: 0, panels: panels)
        }
    }
}

// What the first frame of a page doesn't need (a ring of covers, cards below the first screen): drawn half a second
// after the page has turned in, so the push's first frames stay light (gate 2b: hubs stalled 1-1.5 s as they opened).
struct Later<C: View>: View {
    var delay: Double = 0.5
    @ViewBuilder let content: () -> C
    @State private var on = false
    var body: some View {
        // A stack with a zero-height child, not a Group: a Group's modifiers go to its children, and while `on` was false
        // there were none, so the task never ran and what waited never came (run 180: the profile's pace, milestone,
        // time, portrait and question cards never drew; review 179 #4, the lower half empty).
        VStack(alignment: .leading, spacing: 0) { Color.clear.frame(height: 0); if on { content() } }
            .task { if !on { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)); await TurnState.settled(); on = true } }
    }
}

// The application title that sits over every page in Windows Phone 7: small capitals, hung from the page's edge
// (20 px caps in the theme; recalled position 12 from the top). Here it names where he is: ROTATION on home, the hub's
// name over its pages.
struct AppTitle: View {
    let text: String
    // On a pushed page: open upright on Back's row, beside it, as the artist, album and song pages have it (run 157 early
    // review: "NADIA SOREL", "CHOOSE DATE", "LIBRARY" drawn under Back); elsewhere at the top margin.
    var besideBack = false
    @Environment(\.paneLayout) private var pane
    @Environment(\.offscreen) private var offscreen
    var body: some View {
        // WP7's application title: PhoneTextNormalStyle, 20 px in capitals, regular weight, white, at the face's own
        // spacing (fidelity-audit-1214 F5: it was 18 pt, tracked 0.6).
        let across = besideBack && !pane && TopBar.across() != nil
        Text(text.uppercased())
            .font(.zuneCaps(size: WP.pt(19.5)))
            .foregroundStyle(.white)
            .lineLimit(1)
            .frame(height: across ? PageCaps.height : nil, alignment: .center)
            // Beside Back as the hubs and detail pages put it, 64 pt in from the page's margin (run 164 review, #52: the plain
            // pages had it 24 pt nearer, touching Back's disc).
            .padding(.leading, S.margin + (across ? 64 : 0))
            // Not there while the title is on its way to its place under it (TitleHold.caps).
            .opacity(!offscreen && TitleHold.shared.caps ? 0 : 1)
            .accessibilityAddTraits(.isHeader)
            // On a pushed page's Back row: faded out by the first points of its scroll (CapsFade, LFMParts.swift).
            .modifier(CapsFade())
    }
}

// Turnstile forward in [S4]: the page swings in about its left edge from −80° to flat in 0.35 s with exponential ease
// out; its parts feathered one after another 40 ms apart about an axis 0.2 of their width to the left (Windows Phone Toolkit,
// TurnstileFeatherEffect.cs), so the page assembles from the hinge. Once per
// arrival: a return by Back finds it as it was.
struct TurnstileIn: ViewModifier {
    let index: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.turnstileArrived) private var arrived
    @Environment(\.turnstileUntil) private var until
    func body(content: Content) -> some View {
        // Made after its page's arrival (a pivot page built at rest, a lazy row scrolled to, the page a wrap lands on): it is
        // simply there. The entrance plays once per arrival (gate on build 71: a wrap flick's page turned in again).
        let on = shown || still || arrived || Date() > until
        // At rest the turn is exactly nothing (no angle, no perspective): a projection left on a resting page made
        // every page a 3D layer, and home drew at 12-29 fps under the Back drag (gate 2b, item 3).
        // No fade: WP7 cuts opacity in at 0.01 s, and a page held at 0 through a busy first frame showed as a blank page
        // under its head (gate 3: now playing empty for a second).
        content
            .rotation3DEffect(.degrees(on ? 0 : -80), axis: (x: 0, y: 1, z: 0), anchor: UnitPoint(x: -0.2, y: 0.5), perspective: on ? 0 : 0.55)
            .onAppear {
                guard !shown, Date() <= until else { return }
                // Begun once the page's first frames are on screen: begun in the same update as a hub's first build, the
                // swing was mostly over by the time that frame landed, and the turnstile read as a cut (run 63 gate).
                // Not at launch: there the screen must be whole in its first frame (launch-warm), as it was.
                let swing = { withAnimation(Z.easeOut(0.35).delay(Double(index) * Z.featherIn)) { shown = true } }
                if FirstFrames.launching { swing() } else { FirstFrames.shared.after(swing) }
            }
    }
}

// Runs what's waiting once the page's first frame is on screen and the next one came on time, or after 0.12 s at most: a
// page's first frame is its costliest, so an entrance begun after it is seen whole, and no later (gate on build 71: two
// on-time frames or 0.3 s held a bare backdrop after every push). One display link for every waiter, only while someone
// waits.
@MainActor final class FirstFrames: NSObject {
    static let shared = FirstFrames()
    // The app's first seconds (read first by home's own turnstile, as the app comes up).
    private static let born = Date()
    static var launching: Bool { Date().timeIntervalSince(born) < 3 }
    private var waiting: [() -> Void] = []
    #if canImport(UIKit)
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0, began: CFTimeInterval = 0, onTime = 0
    #endif
    func after(_ run: @escaping () -> Void) {
        #if canImport(UIKit)
        waiting.append(run)
        guard link == nil else { return }
        began = CACurrentMediaTime(); last = 0; onTime = 0
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        #else
        run()
        #endif
    }
    #if canImport(UIKit)
    @objc private func tick(_ l: CADisplayLink) {
        let period = max(l.targetTimestamp - l.timestamp, 1.0 / 120)
        if last > 0 { onTime = l.timestamp - last < period * 1.5 ? onTime + 1 : 0 }
        last = l.timestamp
        // A turnstile begun inside a stall shows only its last few frames (gate on build 76: about 5 frames of 0.35 s).
        // Four on time and a tenth of a second at least: the render server draws a hub's first frame after the main
        // thread has moved on (run 77: the turn-in showed one frame).
        guard (onTime >= 4 && CACurrentMediaTime() - began > 0.1) || CACurrentMediaTime() - began > 0.6 else { return }
        l.invalidate(); link = nil
        let ready = waiting; waiting = []
        ready.forEach { $0() }
    }
    #endif
}
private struct TurnstileArrivedKey: EnvironmentKey { static let defaultValue = false }
private struct TurnstileUntilKey: EnvironmentKey { static let defaultValue = Date.distantFuture }
extension EnvironmentValues {
    // Until when a part made on this page still turns in: a pivot sets its arrival plus a moment, so pages and rows made
    // later never replay the entrance.
    var turnstileUntil: Date { get { self[TurnstileUntilKey.self] } set { self[TurnstileUntilKey.self] = newValue } }
    // Set for a page restored (a build's pose, a link opening deep): no swing, it's simply there.
    var turnstileArrived: Bool { get { self[TurnstileArrivedKey.self] } set { self[TurnstileArrivedKey.self] = newValue } }
}
extension View {
    func turnstile(_ index: Int) -> some View { modifier(TurnstileIn(index: index)) }
}

// Turnstile forward out [S4]: 0° to 50° about the left edge in 0.25 s, exponential ease in; feathered 50 ms apart with
// the tapped item last, as Windows Phone leaves a list.
// What home's tap chose (its place in Home.keys), read only by the turnstiles: as a value handed down, a tap worked out
// every tile and word on home again in the first frame of the turnstile.
@MainActor @Observable final class HomeLeave {
    static let shared = HomeLeave()
    var chosen: Int?
    // Everything gone, set without animation a frame before the push: a hub's first build stalls the main thread, and
    // SwiftUI's fades froze half-way through it (run 77 films: two words held at 15 % for 0.6 s). Black instead, WP7's own
    // dark moment between the leave and the turn-in (study §3).
    var cleared = false
}
struct TurnstileOut: ViewModifier {
    let index: Int
    let count: Int
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        let chosen = HomeLeave.shared.chosen
        // A negative index takes no part (a section whose parts leave on their own).
        let gone = chosen != nil && !still && index >= 0
        let word = chosen.map(HomeLeave.isWord) ?? false
        let me = chosen == index
        // Tiles (WP7's start screen, guide p.65): the others turn away, the tapped one last. A menu word (WP7's music hub,
        // study §3, measured): the tapped word lifts away first, up and to the right, in about 0.1 s; then the title,
        // background and headers turn out; the other words go last.
        let order = chosen.map { index == $0 ? count : (index < $0 ? index : index - 1) } ?? 0
        // The tapped tile held a beat after the rest have turned (gate on build 78: tapped-last wasn't visible).
        let delay = word ? HomeLeave.wordLead + Double(index) / Double(max(count, 1)) * HomeLeave.wordSpread
                         : (me ? Z.leaveSpread + HomeLeave.tileHold : Double(order) / Double(max(count, 1)) * Z.leaveSpread)
        let lift = gone && word && me
        content
            .rotation3DEffect(.degrees(gone && !lift ? 50 : 0), axis: (x: 0, y: 1, z: 0), anchor: .leading, perspective: gone && !lift ? 0.55 : 0)
            .offset(x: lift ? 36 : 0, y: lift ? -22 : 0)
            .opacity(gone ? 0 : 1)
            .animation(gone ? (lift ? Z.easeIn(HomeLeave.liftTime) : Z.easeIn(0.25).delay(delay)) : nil, value: gone)
    }
}
extension HomeLeave {
    // No source for these four: the word's lift ~0.1 s is measured from a film of WP7's music hub (study §3), the rest own.
    nonisolated static let liftTime = 0.12
    nonisolated static let wordLead = 0.03
    nonisolated static let tileHold = 0.1
    nonisolated static let wordSpread = 0.12
    nonisolated static func isWord(_ i: Int) -> Bool { Home.keys.indices.contains(i) && Home.keys[i].hasPrefix("w-") }
    // From the tap to the push: everything gone (a word's leave: its lead, the spread, a swing; a tile's: the spread and
    // its swing), so nothing on screen freezes while the hub is made.
    nonisolated static func wait(_ i: Int) -> Double { isWord(i) ? wordLead + wordSpread + 0.25 + 0.01 : Z.leaveSpread + tileHold + 0.25 + 0.01 }
}

// Windows Phone's tilt [S4, S5]: what's pressed tips toward the finger (up to 0.3 rad at a corner) and sinks (25 px of
// depression at the centre, (1 − |offset|) × 25), with no change of colour; it comes back 200 ms after it's let go, over
// 100 ms. Where the finger is comes from a touch-down recogniser beside the button's own (it never takes the touch, and a
// scroll or a move of more than a few points lets the tilt go).
struct Tilt: ButtonStyle {
    var depth: CGFloat = 0.955
    func makeBody(configuration: Configuration) -> some View { PressBody(label: configuration.label, pressed: configuration.isPressed) }
}
// The press of the posture he holds: WP7's tilt folded and upright; open flat Windows 8.1's pointerDown (W8TiltBody: the scale alone, no tip).
private struct PressBody<L: View>: View {
    let label: L
    let pressed: Bool
    @Environment(\.w8Section) private var section
    @Environment(\.w8Mode) private var tile
    @Environment(\.paneLayout) private var pane
    var body: some View {
        if section || tile || pane { W8TiltBody(label: label, pressed: pressed) } else { TiltBody(label: label, pressed: pressed) }
    }
}
// A small button that nothing pans by: the heart, the rings under the cover. It has its touch to itself from the moment the finger is
// down, so a thumb that rolls on it presses it and never drags the page from under it; let go well off it, it does nothing.
struct FirmPress: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View { FirmBody(label: configuration.label, go: configuration.trigger) }
}
private struct FirmBody<L: View>: View {
    let label: L
    let go: () -> Void
    @State private var down = false
    var body: some View {
        PressBody(label: label, pressed: down)
            #if canImport(UIKit)
            .gesture(FirmTouch(down: $down, go: go))
            #else
            .onTapGesture(perform: go)
            #endif
    }
}
#if canImport(UIKit)
private struct FirmTouch: UIGestureRecognizerRepresentable {
    @Binding var down: Bool
    let go: () -> Void
    // How far off its edge a finger may lift and still have pressed it: UIKit's own buttons allow about 70 points; own.
    static let reach: CGFloat = 30
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let g = UILongPressGestureRecognizer()
        g.minimumPressDuration = 0
        g.delegate = context.coordinator
        return g
    }
    func handleUIGestureRecognizerAction(_ g: UILongPressGestureRecognizer, context: Context) {
        let c = context.coordinator, w = g.location(in: nil)
        switch g.state {
        case .began: c.from = w; down = true
        case .changed: if hypot(w.x - c.from.x, w.y - c.from.y) > Self.reach + 22, down { down = false }
        case .ended:
            let on = down
            down = false
            if on { go() }
        case .cancelled, .failed: down = false
        default: break
        }
    }
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var from = CGPoint.zero
        // Every pan about it waits for it, and so never begins; the tilt's own recogniser goes on beside it.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy o: UIGestureRecognizer) -> Bool { o is UIPanGestureRecognizer }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { !(o is UIPanGestureRecognizer) }
    }
}
#endif
private struct TiltBody<L: View>: View {
    let label: L
    let pressed: Bool
    @State private var at: CGPoint?
    @State private var size: CGSize = .zero
    // The finger has travelled: a swipe begun on the tile, not a press. The tilt lets go at once (WP7 drops it as a pan
    // starts); held through its 0.2 s release, a tile stayed tipped while the panorama or pivot moved off under it.
    @State private var travelled = false
    // The finger is down on it (run 175 review, #33: open flat nothing changed for 0.5 s after a tap). In a scroll view the
    // button's own pressed state comes late (the scroll waits to see whether the touch is a pan), and on a quick tap it
    // comes at the lift, the same moment the page starts building, so the tilt's frames were never drawn. WP7 tilts at
    // touch-down: the recogniser's own began is the press; a pan (travel) lets it go at once, as before.
    @State private var touching = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        let on = (pressed || touching) && !still && !travelled
        // Where the finger is, as −1…1 across and down from the centre; the centre if it isn't known.
        let p = at ?? CGPoint(x: size.width / 2, y: size.height / 2)
        let dx = size.width > 0 ? max(-1, min(1, (p.x - size.width / 2) / (size.width / 2))) : 0
        let dy = size.height > 0 ? max(-1, min(1, (p.y - size.height / 2) / (size.height / 2))) : 0
        let off = min(1, sqrt(dx * dx + dy * dy) / sqrt(2) * 1.25)
        // The sink: 25 px into the screen at the centre, read as a scale at WP7's perspective (a 480 px screen at 1000 px).
        let sink = 1 - (1 - off) * 25 / 1000 * min(3, max(1, 480 / max(size.width, 120)))
        label
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            // The press tips the side under the finger in and sinks it: one transform about the row's own centre, of which only
            // "how far pressed" (0 to 1) is ever animated, and the animation reaches nothing but that transform.
            // Run 185 (second review, item 3; press-artist-portrait 31.50-31.54): at the touch the whole row stood about 190 pt
            // up the page, over the figures, for the three frames of the 50 ms press, then dropped back tilted. The press was a
            // scale and a rotation3DEffect whose angle, axis (from none to the finger's), and perspective (0 to 0.5) were all
            // animated at once, by an animation set on the row and everything in it: for those frames the row was drawn from
            // values in between that are no tilt at all, and anything of the row's own laid out in that update moved on the
            // same animation. Now the axis and the finger's place are fixed at the touch, the way between flat and pressed is
            // the tilt itself at every step, and it can't carry the row anywhere: its centre stays where it is.
            // The return is the toolkit's LogarithmicEase, ln(t + 1) / ln 2, over 100 ms after 200 ms (TiltEffect.cs), fitted.
            .animation(on ? .easeOut(duration: 0.05) : .timingCurve(0.29, 0.418, 0.64, 0.74, duration: 0.1).delay(travelled ? 0 : 0.2)) {
                $0.modifier(TiltPress(amount: on ? 1 : 0, dx: dx, dy: dy, off: off, sink: sink))
            }
            // Reduce Motion: nothing tips; it dims while held, so a press is still answered.
            .opacity(still && (pressed || touching) && !travelled ? 0.6 : 1)
            #if canImport(UIKit)
            // A UIKit recogniser that recognises beside everything and never cancels the button's touch.
            .gesture(TouchDown(down: { at = $0; travelled = false; touching = true }, moved: { travelled = true }, up: { touching = false }))
            #endif
    }
}
// Windows Phone's tilt as one transform (TiltBody): `amount` of the way from flat (0) to pressed (1), about the centre, with
// the perspective rotation3DEffect's 0.5 gave (a depth of twice the longer side). Never moves the centre; ignored by layout.
private struct TiltPress: GeometryEffect {
    var amount: CGFloat
    let dx: CGFloat, dy: CGFloat, off: CGFloat, sink: CGFloat
    var animatableData: CGFloat { get { amount } set { amount = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform {
        let a = max(0, min(1, amount))
        guard a > 0.0005, size.width > 1, size.height > 1, sink.isFinite, off.isFinite else { return ProjectionTransform() }
        var t = CATransform3DIdentity
        t.m34 = -0.5 / max(size.width, size.height)
        let angle = 0.3 * off * a
        if angle > 0.0005, hypot(dx, dy) > 0.001 { t = CATransform3DRotate(t, angle, -dy, dx, 0) }
        let k = 1 - (1 - sink) * a
        t = CATransform3DScale(t, k, k, 1)
        let there = CATransform3DMakeTranslation(-size.width / 2, -size.height / 2, 0), back = CATransform3DMakeTranslation(size.width / 2, size.height / 2, 0)
        return ProjectionTransform(CATransform3DConcat(CATransform3DConcat(there, t), back))
    }
}

// The last press on a tilting tile or word travelled more than 10 pt: a swipe begun on it, never a tap (gate on build 71:
// a quick flick across home's menu words open flat opened History). Read by whatever the press would open.
@MainActor enum TouchTravel { static var swiped = false }
#if canImport(UIKit)
// The finger's first point, for the tilt: a press of no duration that recognises beside everything and never cancels the
// button's touch.
private struct TouchDown: UIGestureRecognizerRepresentable {
    let down: (CGPoint) -> Void
    var moved: () -> Void = {}
    var up: () -> Void = {}
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let g = UILongPressGestureRecognizer()
        g.minimumPressDuration = 0
        g.allowableMovement = 12
        g.cancelsTouchesInView = false
        g.delaysTouchesBegan = false
        g.delaysTouchesEnded = false
        g.delegate = context.coordinator
        return g
    }
    func handleUIGestureRecognizerAction(_ g: UILongPressGestureRecognizer, context: Context) {
        // Travel is read in the window: the tile moves with a scroll, so under its own finger it barely moves at all.
        let w = g.location(in: nil)
        // The tile's own point only as the finger comes down: read again on the cancel SwiftUI sends while it takes the
        // tile's view away (a pan over Start's tiles), it asked a geometry already gone and AttributeGraph aborted (run 121,
        // home-open-pan crash).
        if g.state == .began, let p = context.converter.localLocation as CGPoint? { context.coordinator.from = w; context.coordinator.gone = false; TouchTravel.swiped = false; down(p) }
        // More than 10 pt from where it came down: a swipe, said once.
        if g.state == .changed, let f = context.coordinator.from, !context.coordinator.gone, hypot(w.x - f.x, w.y - f.y) > 10 {
            context.coordinator.gone = true; TouchTravel.swiped = true; moved()
        }
        if g.state == .ended || g.state == .cancelled || g.state == .failed { up() }
    }
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var from: CGPoint?
        var gone = false
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }
    }
}
#endif

// WP7's buttons: a square outline, 3 px of white, the page showing through, words only, no glyph inside (fidelity-audit-1214
// F10: "Any week", "Share" and the sort carried SF Symbols).
extension View {
    func wpButton() -> some View {
        // WP7's Button (PhoneButtonBase): no fill, the theme foreground as a 3 px border (PhoneBorderThickness), square
        // corners; the page shows through (a black-filled box read as a slab over the picture: "Show all 100", 11-27).
        modifier(ButtonEdge())
    }
}
// The border: 3 px on the phone (PhoneBorderThickness), 2 in a Windows 8.1 section (ButtonBorderThemeThickness), as the "done"
// and the drop-downs there already had it.
private struct ButtonEdge: ViewModifier {
    @Environment(\.w8Section) private var w8
    func body(content: Content) -> some View {
        content.overlay { Rectangle().strokeBorder(.white, lineWidth: w8 ? 2 : 3) }.contentShape(Rectangle())
    }
}

// Where the system's navigation bar is when it runs across the top (the Duo open upright, the one posture with
// horizontal bars, where Back sits at the top left): in window points, or nil when the bars are on the side strip.
// Read from the stack's own bar, so a page's small capitals sit on Back's row and its huge names start right under it,
// never a bar's height lower (Richard, 2026-11-25: "i also dont like that its artificially lowered").
enum TopBar {
    // As last read at rest for this window size (BarClock): the same place in a push's first frames as at rest, and the
    // settled place after a turn, never the bar caught mid-move.
    @MainActor static func across() -> CGRect? {
        let clock = BarClock.shared
        _ = clock.tick
        return clock.place()
    }
    #if canImport(UIKit)
    // The app's navigation stack.
    @MainActor static func navigation() -> UINavigationController? {
        guard let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return nil }
        return nav(w.rootViewController)
    }
    @MainActor private static func nav(_ v: UIViewController?) -> UINavigationController? {
        guard let v else { return nil }
        if let n = v as? UINavigationController { return n }
        for c in v.children { if let n = nav(c) { return n } }
        return nav(v.presentedViewController)
    }
    #endif
    // Where a page's small capitals go: on Back's row (beside it) when the bar runs across the top, else WP7's top
    // margin, about 24 pt from the top of the screen (the clock is on the side strip there). `top` is the safe area's
    // top as the page sees it.
    @MainActor static func caps(top: CGFloat, height: CGFloat, pushed: Bool) -> (y: CGFloat, lead: CGFloat, below: CGFloat) {
        if let b = across() {
            // Beside Back on its row (Back is a 44 pt button from the margin); on home, at the margin.
            return (b.midY - height / 2, pushed ? 64 : 0, b.maxY - 2)
        }
        let y = top < 44 ? max(18, top - 8) : top + 4
        return (y, 0, y + height)
    }
}

// WP7's pivot and panorama paging: the page follows the finger 1:1; let go, the release VELOCITY decides (WP7's
// pivot): a flick faster than `flick` pages per second turns one page in its direction, however short; anything slower
// lands on the nearer page (a drag must pass half a page). Half a page a second is the throw build 63 turned on, so the
// decisions are 63's. Never more than one page per swipe. The velocity is read back from the projected carry: UIKit
// projects a throw by v * r / (1 - r) / 1000 (r the deceleration rate per ms, FastSettle's 0.99).
// The landing is not the scroll's: on a release the scroll is told to stop where the finger left it, and the page chosen
// is reached by PageLander's fixed 0.35 s exponential ease out (gate on build 71: UIKit's deceleration to the adjusted
// target took 1.5-2 s to rest, 90 % in the first half second and then a creep; WP7 lands in about 0.35 s).
struct WPPaging: ScrollTargetBehavior {
    let width: CGFloat
    let count: Int
    let motion: PagerMotion
    // Pages per second at release that count as a flick.
    var flick: CGFloat = 0.5
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        // Asked on the main thread, as the scroll's own delegate is.
        let original = context.originalTarget.rect.minX
        target = MainActor.assumeIsolated { decide(target, original) }
    }
    @MainActor private func decide(_ given: ScrollTarget, _ original: CGFloat) -> ScrollTarget {
        var target = given
        let w = max(width, 1)
        let from = (original / w).rounded()
        let x = motion.offset
        let at = x / w
        // The scroll's velocity at the lift, or the finger's own over the drag's last 0.1 s when that is faster.
        let lift = (target.rect.minX - x) / FastSettle.projection
        let drag = motion.dragVelocity(at: x)
        let v = abs(drag) > abs(lift) ? drag : lift
        var to: CGFloat
        if abs(v) > flick * w { to = v > 0 ? at.rounded(.down) + 1 : at.rounded(.up) - 1 } else { to = at.rounded() }
        to = max(from - 1, min(from + 1, to))
        to = max(0, min(CGFloat(count - 1), to))
        // A finger let go: the scroll stops where it is and the lander takes it to the page (when it can reach the scroll).
        if motion.phase == .interacting, motion.lander.ready {
            target.rect.origin.x = x
            // Only the release itself decides: asked again before the phase moves on, the target is the stopped one and
            // reads as no velocity at all (profile run 10: folded flicks recorded at 0 page/s and sprang back).
            if !motion.decided { motion.released(slot: Int(to), x: x, v: v, w: w) }
        } else {
            target.rect.origin.x = to * w
            if motion.phase == .interacting, !motion.decided { motion.released(slot: Int(to), x: x, v: v, w: w) }
        }
        return target
    }
}

// The landing, WP7's way: from where the finger left the page to the page chosen in 0.35 s, ExponentialEase (exponent 6)
// EaseOut as the Silverlight toolkit's transitions [S4]. Since build 77 (Richard, 11-26: "the animations rn r very rough")
// it is Core Animation's: the scroll's offset is animated by a property animator in the render server, on the cubic that
// matches WP7's curve (Z.easeOut's), so no frame of a landing waits on the main thread. What follows the scroll (a pivot's
// names, the panorama's title and background) is told the target once, as the landing starts, and animated by SwiftUI on
// the same curve and duration: nothing is laid out again in the landing's frames. A finger that starts dragging again
// stops it where it is on screen and takes over at once.
@MainActor final class PageLander: NSObject {
    #if canImport(UIKit)
    weak var scroll: UIScrollView?
    #endif
    // The landing running (its number, so a stopped one's completion is ignored), and where it goes.
    private var running: (id: Int, to: CGFloat)?
    private var serial = 0
    private var done: (() -> Void)?
    // Told as a landing starts (its target offset and the curve it runs on), and as it ends or is stopped (its owner syncs
    // what follows the scroll).
    var starts: ((CGFloat, Animation) -> Void)?
    var ends: (() -> Void)?
    // 400 ms for every sideways landing, the panorama's and a pivot's, flicked or by a tapped name
    // (Windows Phone's panorama was measured at about 400, its pivot at 400 to 500; it was 350 to 380 here).
    static let duration = 0.40
    var ready: Bool {
        #if canImport(UIKit)
        return scroll != nil
        #else
        return false
        #endif
    }
    var active: Bool { running != nil }
    // Where the scroll is now (the landing's target while one runs: the model value).
    var offset: CGFloat? {
        #if canImport(UIKit)
        return scroll?.contentOffset.x
        #else
        return nil
        #endif
    }
    static func ease(_ t: Double) -> Double { let k = 6.0; return (1 - exp(-k * t)) / (1 - exp(-k)) }
    // Lands on x; `done` once it rests there. False when there is no scroll to drive.
    // Since build 83 a Core Animation basic animation on the scroll's bounds asking for up to 120 Hz (an iPhone runs a
    // property animator's frames at 60 unless asked: a 120 Hz drag then landed at half the rate).
    //
    // Build 84 (gate on 83: one landing held five still frames, then jumped a quarter page in one): a Core Animation
    // animation's clock starts when its transaction is committed, and the lift's commit also carries that frame's layout
    // (the tick, the names told their target), so a busy lift drew nothing until the landing was well under way. The
    // landing now starts on the next display frame after the lift, in a transaction of its own, so it is seen from its
    // first frame whatever the lift cost. And it carries the finger's speed (WP7 eased a slow drag off and snapped a
    // flick): `velocity` (points a second at the release) sets the curve's opening slope to match it, between WP7's
    // exponent-6 snap for a flick and a gentle ease out for a page let go at rest; nil is a tapped name, WP7's curve.
    @discardableResult func land(to x: CGFloat, velocity: CGFloat? = nil, done: @escaping () -> Void) -> Bool {
        #if canImport(UIKit)
        guard let sv = scroll else { return false }
        let from = current(sv)
        cancel(sv)
        self.done = done
        if abs(x - from) < 0.5 {
            sv.setContentOffset(CGPoint(x: x, y: sv.contentOffset.y), animated: false)
            finish(); return true
        }
        serial += 1
        let id = serial
        running = (id, x)
        let curve = Self.curve(distance: abs(x - from), velocity: velocity)
        pending = { [weak self] in self?.begin(id: id, from: from, to: x, curve: curve) }
        if link == nil {
            let l = CADisplayLink(target: self, selector: #selector(tick))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            l.add(to: .main, forMode: .common)
            link = l
        }
        return true
        #else
        return false
        #endif
    }
    // The landing's curve: WP7's exponent-6 ease (0.17, 1, 0.42, 1) when the finger was fast or unknown; its first control point moved out
    // as the release slows, so the landing opens at about the finger's own speed (at most 0.6: a gentle ease out).
    // A name tapped has no finger's speed to carry on: the page comes in as Windows Phone 8.1's pivot turned it (WinJS
    // slideLeftIn: 350 ms, cubic-bezier(0.17, 0.79, 0.215, 1.0025)). A page let go under the finger lands on the app's own curve
    // (no source found for WP's; the study measured the change at 0.4-0.5 s).
    struct Curve { let x1: Double; var y1 = 1.0; var x2 = 0.42; var y2 = 1.0; let duration: Double }
    static func curve(distance d: CGFloat, velocity v: CGFloat?) -> Curve {
        guard let v, d > 1 else { return Curve(x1: 0.17, y1: 0.79, x2: 0.215, y2: 1.0025, duration: duration) }
        // Opening slope of (x1, 1, 0.42, 1) is 1 / x1 of the mean speed d / T.
        let T = duration
        let mean = Double(d) / T
        let x1 = min(0.6, max(0.17, mean / max(Double(abs(v)), 1)))
        // Slower releases a little longer, so the gentle curve isn't hurried.
        // Capped near WP7's ~0.36-0.39 s (audit item 13: run 89's landings had crept to a 428 ms median).
        return Curve(x1: x1, duration: T)
    }
    #if canImport(UIKit)
    private var pending: (() -> Void)?
    private var link: CADisplayLink?
    @objc private func tick() {
        link?.invalidate(); link = nil
        let p = pending; pending = nil
        p?()
    }
    private func begin(id: Int, from: CGFloat, to x: CGFloat, curve: Curve) {
        guard let sv = scroll, running?.id == id else { return }
        starts?(x, .timingCurve(curve.x1, curve.y1, curve.x2, curve.y2, duration: curve.duration))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.running?.id == id else { return }
                self.running = nil
                self.finish()
            }
        }
        sv.contentOffset = CGPoint(x: x, y: sv.contentOffset.y)
        let a = CABasicAnimation(keyPath: "bounds.origin.x")
        a.fromValue = from
        a.toValue = x
        a.duration = curve.duration
        a.timingFunction = CAMediaTimingFunction(controlPoints: Float(curve.x1), Float(curve.y1), Float(curve.x2), Float(curve.y2))
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        sv.layer.add(a, forKey: "land")
        CATransaction.commit()
        // Out at once to the render server: nothing else of this turn rides in the landing's first frame.
        CATransaction.flush()
    }
    // Where the scroll shows now: mid-landing, the frame on screen rather than the model's target.
    private func current(_ sv: UIScrollView) -> CGFloat {
        guard running != nil, pending == nil, let p = sv.layer.presentation() else { return sv.contentOffset.x }
        return p.bounds.origin.x
    }
    // A landing taken off where it is on screen.
    private func cancel(_ sv: UIScrollView) {
        guard running != nil else { return }
        let at = current(sv)
        running = nil
        // A landing not yet begun: nothing moved, nothing to take off.
        if pending != nil { pending = nil; link?.invalidate(); link = nil; return }
        sv.layer.removeAnimation(forKey: "land")
        sv.setContentOffset(CGPoint(x: at, y: sv.contentOffset.y), animated: false)
    }
    #endif
    // Put at x at once, no landing (the carousel dealt round under a page at rest).
    func jump(to x: CGFloat) {
        #if canImport(UIKit)
        guard let sv = scroll else { return }
        sv.setContentOffset(CGPoint(x: x, y: sv.contentOffset.y), animated: false)
        #endif
    }
    // A finger on it again: the landing stops where it is on screen (the next release lands from there).
    func stop() {
        #if canImport(UIKit)
        if running != nil, let sv = scroll { cancel(sv); ends?() }
        #endif
        done = nil
    }
    private func finish() {
        ends?()
        let d = done; done = nil
        d?()
    }
}

// A start tile's clock (WP7's live tiles): one tile moves at a time, a few seconds apart, in a shuffled round, so the
// start screen is alive without ever moving all at once; nothing moves while he's scrolling or the screen is covered.
// One tile's turns, observed by that tile alone: a turn redraws one tile, never the whole start screen.
@MainActor @Observable final class TileTurn { var count = 0 }
@MainActor @Observable final class TileClock {
    static let shared = TileClock()
    @ObservationIgnored private var turns: [String: TileTurn] = [:]
    func turn(_ id: String) -> TileTurn { if let t = turns[id] { return t }; let t = TileTurn(); turns[id] = t; return t }
    // The live tiles on this Start, each with where it is on screen (a tile listed small under the menu, or scrolled or panned
    // out of sight, never takes a tick from the ones he can see).
    // Every one there is of a tile: Start is also made out of sight (at the launch, before a turn), and when that one came last and
    // then went, the tile he saw was off the list with it and never turned again until Start was left (12-25, a minute's film:
    // no live tile but one turned).
    @ObservationIgnored private var live: [String: [Place]] = [:]
    private struct Place { weak var box: FrameBox?; var stamp: UUID }
    // Until when a tile is turned to its words or a cell of its mosaic is turning: the two never happen at once in one tile.
    @ObservationIgnored private var busy: [String: Date] = [:]
    func isBusy(_ id: String) -> Bool { (busy[id] ?? .distantPast) > Date() }
    // `moving`: how much of that time it is seen to move (all of it, unless said).
    func hold(_ id: String, _ seconds: Double, moving: Double? = nil) { busy[id] = max(busy[id] ?? .distantPast, Date().addingTimeInterval(seconds)); moves(moving ?? seconds) }
    // One clock for what moves on Start and what is made ready out of sight: nothing is made while anything moves (`moving`), and
    // nothing begins to move while something is made (`rests`). A tile's turn stood crooked for half a second under a part that
    // took as long (run 271, first-tap-cold1 13.77 to 14.27).
    @ObservationIgnored private var movingUntil = Date.distantPast
    func moves(_ seconds: Double) { movingUntil = max(movingUntil, Date().addingTimeInterval(seconds)) }
    static var moving: Bool { shared.movingUntil > Date() }
    func rests(_ seconds: Double) { quietUntil = max(quietUntil, Date().addingTimeInterval(seconds)) }
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var holders = 0
    @ObservationIgnored private var quietUntil = Date.distantPast
    func join(_ id: String, _ box: FrameBox, _ stamp: UUID) { live[id, default: []].removeAll { $0.stamp == stamp || $0.box == nil }; live[id, default: []].append(Place(box: box, stamp: stamp)) }
    func leave(_ id: String, _ stamp: UUID) {
        live[id]?.removeAll { $0.stamp == stamp || $0.box == nil }
        if live[id]?.isEmpty == true { live[id] = nil }
    }
    private func seen(_ id: String) -> Bool { live[id]?.contains { $0.box?.turnable == true } == true }
    #if canImport(UIKit)
    // The tiles on this Start and where each stands on the screen.
    func places() -> [(id: String, rect: CGRect, box: FrameBox)] { live.compactMap { k, v in (v.last { $0.box?.turnable == true } ?? v.last)?.box.map { (k, $0.frame, $0) } } }
    #endif
    // Nothing on Start moves by itself: with Reduce Motion, in the build's stills, under a scroll or a pan, in the edit state,
    // while a page turns, or under the hold menu.
    static var still: Bool {
        UIAccessibilityReduceMotion.on || UserDefaults.standard.bool(forKey: "tilesStill") || Store.shared.scrolling || HomeSwipe.moving
            || LaunchHandover.up || PanBar.shared.shown || StartLayout.shared.editing || NavTransit.shared.inFlight || PinMenu.shared.open != nil
    }
    func start() {
        holders += 1
        guard task == nil else { return }
        task = Task { @MainActor [weak self] in
            // WP7's HubTileService (Silverlight Toolkit, WindowsPhone71, HubTileService.cs:22-79, 248-305): the first tick after
            // 2500 ms; each picks one tile at random from those free to move and moves it; that tile then sits out the next three
            // ticks (WaitingPipelineSteps); the next tick comes 100 ms to 3 s later, in tenths of a second (Next(1, 31) * 100 ms).
            // Those 2500 ms count from when Start has come to rest: still, and its frames no longer late. Counted from when it
            // was made they ran out while it was still coming in, and a tile was mid-turn as the page first stood there.
            var calm = Date(), began = Date()
            while !Task.isCancelled, Date().timeIntervalSince(calm) < 2.5 {
                let t = Date()
                try? await Task.sleep(nanoseconds: 100_000_000)
                if Self.still { calm = Date(); began = Date() }
                else if Date().timeIntervalSince(t) > 0.2, Date().timeIntervalSince(began) < 10 { calm = Date() }
            }
            self?.settled = !Task.isCancelled
            var stalled: [String: Int] = [:]
            while !Task.isCancelled, let self {
                for (k, v) in stalled { if v <= 0 { stalled[k] = nil } else { stalled[k] = v - 1 } }
                // Never during a pan or the second after it (a W8 peek lasts 2 s: begun just before a pan it ran through it).
                // Nor in Start's edit state (run 125: a tile turning there came back undimmed).
                let still = Self.still
                if still { self.quietUntil = Date().addingTimeInterval(1.0) }
                let w8 = W8.on
                if !still, Date() >= self.quietUntil,
                   let id = self.live.keys.filter({ stalled[$0] == nil && !self.isBusy($0) && self.seen($0) }).randomElement() {
                    // Its words are up until it has turned back: 0.85 s there, 2.5 s of them, 0.85 s back; W8.1's peek 2 s each way.
                    self.hold(id, w8 ? W8.peek * 3 : 4.3, moving: w8 ? W8.peek : 0.9)
                    self.turn(id).count += 1
                    stalled[id] = 3
                    #if canImport(UIKit)
                    HitchLog.shared.note("tile flip \(id)" + (w8 ? " peek" : ""))
                    #endif
                }
                // Open flat W8.1's tiles peek for 2 s (WinJS): one leg at a time, so the next waits it out (the rest between
                // two peeks has no published figure; this is the app's own).
                let rest = Double(Int.random(in: 1...30)) * 0.1
                try? await Task.sleep(nanoseconds: UInt64((w8 ? W8.peek + rest : rest) * 1_000_000_000))
            }
        }
    }
    func stop() { holders = max(0, holders - 1); if holders == 0 { task?.cancel(); task = nil; settled = false } }
    // Start has come in and stood still for those 2500 ms: until then nothing on it turns, a new song's tile neither.
    @ObservationIgnored private(set) var settled = false
}
enum UIAccessibilityReduceMotion {
    @MainActor static var on: Bool {
        #if canImport(UIKit)
        UIAccessibility.isReduceMotionEnabled
        #else
        false
        #endif
    }
}

// The flip of a tile, measured on Microsoft's own capture of a Windows Phone 8.1 Start (12-24): about 0.65 s in all, over quickly,
// past flat by some 25 degrees and back once. (It was the toolkit's HubTile, 0.85 s on one ease: it turned like a door.) As a
// spring: its middle at 0.118 s, its one rebound's top at 0.33 s.
enum TileFlip {
    static let move = Animation.spring(response: 0.566, dampingFraction: 0.517)
    static let edge = 0.118, time = 0.75
}
// Which side of a turning tile is seen, from the angle it is drawn at in each frame, never from a clock beside it: a turn that
// began a frame or two late showed the new side upside down until it had passed edge-on (12-25, a film of the now playing tile).
struct FlipSide: ViewModifier, Animatable {
    var angle: Double
    let back: Bool
    var animatableData: Double { get { angle } set { angle = newValue } }
    func body(content: Content) -> some View { content.opacity((cos(angle * .pi / 180) < 0) == back ? 1 : 0) }
}
// Each tile's name as wide as it is drawn, measured once.
@MainActor enum TileNames {
    private static var kept: [String: CGFloat] = [:]
    static func width(_ t: String, _ size: CGFloat) -> CGFloat {
        let k = "\(size)|\(t)"
        if let w = kept[k] { return w }
        let w = textWidth(t, size: size, weight: 0)
        kept[k] = w
        return w
    }
}

// A tile's own colour and sign, told to the picture on its face (TileCover): what stands there while that picture is on its way
// and when it never comes, as a tile with no picture stands (TileStandRule). `box`: Windows 8.1's logo box; without one,
// Windows Phone's glyph, `point` tall and `lift` above the middle. No `icon`: the colour alone (the sign is drawn over it).
struct TileSign: Equatable {
    var icon: String? = nil
    var colour: Color
    var box: CGFloat? = nil
    var point: CGFloat = 38
    var lift: CGFloat = 14
}
private struct TileSignKey: EnvironmentKey { static let defaultValue: TileSign? = nil }
extension EnvironmentValues { var tileSign: TileSign? { get { self[TileSignKey.self] } set { self[TileSignKey.self] = newValue } } }
struct TileSignFace: View {
    let sign: TileSign
    var body: some View {
        if let icon = sign.icon {
            if let b = sign.box {
                Image(systemName: icon).resizable().scaledToFit().fontWeight(.light).foregroundStyle(.white)
                    .frame(width: b * 0.8, height: b * 0.8).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Image(systemName: icon).font(.system(size: sign.point, weight: .light)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, sign.lift)
            }
        }
    }
}

// A live tile [WP7]: square (1×1) or wide (2×1), a picture (a cover, his photo, covers two by two) or a glyph on a colour,
// its name small at the foot-left (10 from the left, 6 from the foot). It moves as the tile clock says, with WP7's HubTile
// motion (wp7Body): a flip about its horizontal axis to its back, or a drop of its picture to show the words above it.
struct LiveTile<Front: View, Back: View>: View {
    enum Motion { case flip, peek }
    let id: String
    let name: String
    var motion: Motion = .flip
    var fill: Color = Z.magenta
    // Its Windows 8.1 face (W8 mode): the official templates instead of WP7's words (Richard, 12-04 on the open-flat Start:
    // "these tiles look nothing like windows 8 … the colored text only tiles r literally knockoff territory").
    var w8Face: W8Face? = nil
    // Open flat alone: the words on the picture's own dark colour. (Elsewhere every back is one: the words from its top, the name at
    // its foot, on the picture darkened.)
    var flat = false
    // The name with what it names ("top artist, ..."), on the picture's face where that fits whole.
    var whole: String? = nil
    // Hears each side as it comes up, so the hidden one can be made ready.
    var turned: ((Int) -> Void)? = nil
    @ViewBuilder let front: () -> Front
    @ViewBuilder let back: () -> Back
    @State private var box = FrameBox()
    @State private var stamp = UUID()
    @State private var face = 0
    @State private var angle: Double = 0
    // A drop's place: 0 the picture up, 1 part way down, 2 all the way down.
    @State private var drop = 0
    // A W8 peek under way (words up, or on their way out): the name stays down until it ends.
    @State private var peeking = false
    // HubTileEaseOut: CubicEase EaseOut over 0.85 s.
    static var hub: Animation { .timingCurve(0.215, 0.61, 0.355, 1, duration: 0.85) }
    @Environment(\.w8Mode) private var w8
    private var clock: TileClock { TileClock.shared }
    var body: some View {
        GeometryReader { g in
            // A small tile, in either Start, has its logo and badge only (run 120 gate: folded "24 min ago" over "history").
            if let f = w8Face, w8 || (g.size.width < 100 && abs(g.size.width - g.size.height) < 2) { w8Body(g.size, f) } else { wp7Body(g) }
        }
        .clipShape(Rectangle())
        .background(FrameProbe(box: box).allowsHitTesting(false).accessibilityHidden(true))
        .onAppear {
            clock.join(id, box, stamp)
            // The build's stills of every tile's back at once (-tileBacks YES).
            if UserDefaults.standard.bool(forKey: "tileBacks") { face = 1; angle = 180; drop = 2 }
        }
        .onDisappear { clock.leave(id, stamp) }
        .onChange(of: clock.turn(id).count) { _, _ in turn() }
        .accessibilityElement(children: .combine)
    }
    // WP7's HubTile (Silverlight Toolkit, WindowsPhone71, Themes/Generic.xaml): every move 0.85 s on CubicEase EaseOut.
    // A flip turns the tile about its horizontal axis 0 → 180° (its back, drawn pre-turned, reads the right way up at 180),
    // the picture giving way to the back at 0.185 s; the next flip 180 → 360°. A drop lets the picture fall to show the
    // words above it, three moves round: part way (94 px of its 173), all the way, and back up.
    @ViewBuilder private func wp7Body(_ g: GeometryProxy) -> some View {
        let h = g.size.height
        let base = (w8 && fill != .clear ? W8Theme.tile(id) : fill)
        ZStack(alignment: .bottomLeading) {
            switch motion {
            case .flip:
                ZStack {
                    side(front: true, g)
                        .modifier(FlipSide(angle: angle, back: false))
                    // The back's words over the front's own picture, darkened (WP8's flip tile and its back background image),
                    // never words alone on a colour (Richard, 12-08: "the text only tiles look stupid").
                    side(front: false, g)
                        .rotation3DEffect(.degrees(180), axis: (x: 1, y: 0, z: 0))
                        .modifier(FlipSide(angle: angle, back: true))
                }
                .rotation3DEffect(.degrees(angle), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
            case .peek:
                let fall = drop == 0 ? 0 : drop == 1 ? h * 94 / 173 : h
                ZStack(alignment: .topLeading) {
                    // The words above the falling picture are on that picture darkened, never on a flat colour (run 130 gate:
                    // "Faultlines / Hollow Pines" on flat brown for seconds).
                    ZStack {
                        base
                        // As dark as that cover needs (BackGround): at an even 0.8 the wide tiles' words stood on what was all but
                        // a flat colour. A mosaic of many covers, 0.8 (run 134 gate: not read over the dots at 0.6).
                        if let b = w8Face?.backdrop { BackGround(ref: b) } else { front().frame(width: g.size.width, height: h).clipped(); Color.black.opacity(0.8) }
                        back()
                        label(name)
                    }
                        .frame(width: g.size.width, height: h)
                        .clipped()
                        .offset(y: fall - h)
                    // The picture's own name goes while it is down: the words above already say it (run 134 gate: the
                    // now-playing tile drew its song and artist twice mid-drop).
                    side(front: true, g, named: drop == 0)
                        .offset(y: fall)
                }
                .frame(width: g.size.width, height: h, alignment: .topLeading)
                .clipped()
            }
        }
    }
    // One face: the picture (and, for the back, its words over it darkened) with the tile's name at its foot.
    @ViewBuilder private func side(front isFront: Bool, _ g: GeometryProxy, named: Bool = true) -> some View {
        let name = isFront ? whole.flatMap { TileNames.width($0, WP.pt(17)) + 20 <= g.size.width ? $0 : nil } ?? self.name : self.name
        ZStack(alignment: .bottomLeading) {
            let ground = (w8 && fill != .clear ? W8Theme.tile(id) : fill)
            ground
            if isFront {
                front().environment(\.tileFoot, TileFoot(width: 14 + TileNames.width(name, WP.pt(17)), height: max(28, g.size.height * 0.2)))
                    // Its picture on its way: the tile's colour and sign (TileSign).
                    .environment(\.tileSign, w8Face.map { TileSign(icon: $0.icon, colour: ground == .clear ? Z.magenta : ground) })
                    .frame(width: g.size.width, height: g.size.height).clipped()
                // A count only of what waits: Windows Phone's black circle at the top right (59 of its 336 px).
                if let b = w8Face?.badge, b > 0 {
                    let d = max(24, g.size.height * 0.176)
                    Text(b > 99 ? "99" : "\(b)").font(.zune(size: d * 0.58)).monospacedDigit().foregroundStyle(.white).frame(minWidth: d, minHeight: d).background(Circle().fill(.black))
                        .padding(g.size.height * 0.045).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
            } else {
                // The back's words on a picture darkened (WP8's flip tile and its BackBackgroundImage), never words on a flat
                // colour (Richard, 12-08: "the text only tiles look stupid"): the tile's own backdrop (one cover, never its bars or
                // its mosaic: run 135 gate, the bars and a ghost "769" read through the words). No picture yet: the solid ground.
                if let b = w8Face?.backdrop {
                    // One even darkness, no ramp anywhere, as much as this cover needs for its words wherever they stand.
                    BackGround(ref: b)
                } else {
                    (ground == .clear ? Z.magenta : ground).mix(with: .black, by: 0.45)
                }
                back().frame(width: g.size.width, height: g.size.height)
            }
            // The name on the picture as it is where white reads there, else on a band (TileFoot, FootBand).
            // On both sides, in one place and one size (Windows Phone's flip tile: Title and BackTitle, jj206971), the words of the
            // back from its top (BackContent).
            label(name).opacity(named ? 1 : 0)
        }
        .frame(width: g.size.width, height: g.size.height)
    }
    private func label(_ name: String) -> some View {
        Text(name).font(.zune(size: WP.pt(17), .regular)).foregroundStyle(.white).lineLimit(1)
            .padding(.leading, 10).padding(.bottom, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }
    // Windows 8.1's tile (Tile and toast visual assets, MSDN hh781198; the tile template catalog, hh761491): 150 px medium,
    // 310x150 wide, 70 px small at 100 %, everything here in those pixels times the tile's own scale. The static face is the
    // logo, 60x60 centred (32x32 on a small tile), on the tile's colour, or the tile's own picture (a peek-image template's
    // front); the name bottom-left and the badge (1-99) bottom-right in Segoe UI 11 pt; a small tile has its logo and badge
    // only, never text and never a peek. The live content is the peek's back, the "header string in larger text" over
    // "regular text", scrolled up into view by the whole tile's height on WinJS's peek (2.0 s, cubic-bezier 0.1, 0.9, 0.2, 1).
    @ViewBuilder private func w8Body(_ size: CGSize, _ f: W8Face) -> some View {
        let small = size.width < 100 && abs(size.width - size.height) < 2
        let s = small ? size.height / 70 : min(size.width, size.height) / 150
        // A back to peek to: the live content behind a picture, a logo or a block (a text template is its own content).
        // Every tile with live words peeks to them; its static face is its picture or its logo, never words (12-04, 12-08:
        // "the colored text only tiles r literally knockoff territory", "the text only tiles look stupid").
        let peeks = !small && TileStandRule.peeks(header: f.header != nil, picture: f.picture, backdrop: f.backdrop != nil)
        let up = peeks && face % 2 == 1
        let named = TileStandRule.named(peeks: peeks, up: up, leaving: peeking)
        let colour = w8 ? W8Theme.tile(id) : (fill == .clear ? Z.magenta : fill)
        ZStack(alignment: .topLeading) {
            colour
            ZStack(alignment: .topLeading) {
                Group {
                    if small {
                        // WP8's small tile shows its picture (SmallBackgroundImage), W8.1's its logo: here both, the logo over the
                        // tile's own cover darkened, so two bare icons on flat pink and green never stand in his Start again (#63).
                        if let b = f.backdrop {
                            // (The cover on its way: the tile's colour under the same shade, never the stand-in's own colours.)
                            TileCover(ref: b, px: 160).environment(\.tileFoot, TileFoot(width: 0, height: 0)).environment(\.tileSign, TileSign(colour: colour))
                                .overlay(Color.black.opacity(0.5)).overlay { logo(f.icon, 32 * s) }
                        } else { logo(f.icon, 32 * s) }
                    } else if f.picture {
                        // The name's band goes and comes with the name (never a band standing without it); the picture on its
                        // way, the tile's colour and logo as on a tile without one (TileSign).
                        front().environment(\.tileFoot, TileFoot(width: 24 * s + TileNames.width(name, 14.67 * s), height: 30 * s, named: named))
                            .environment(\.tileSign, TileSign(icon: f.icon, colour: colour, box: 60 * s))
                    } else {
                        logo(f.icon, 60 * s).modifier(OnItsSign(tile: id))
                    }
                }
                .frame(width: size.width, height: size.height, alignment: .topLeading).clipped()
                .offset(y: up ? -size.height : 0)
                if peeks, let h = f.header {
                    // The live words end above the branding line, so the tile's name never shares pixels with them
                    // (fable-audit-1209 fix 8: "rediscover" drawn through "Indigo P…"); on the tile's own picture darkened when it
                    // has one, never a wall of coloured text tiles (run 130 gate).
                    W8Text(header: h, text: f.body, s: s)
                        .frame(width: size.width, height: max(1, size.height - 30 * s), alignment: .topLeading)
                        .clipped()
                        .frame(width: size.width, height: size.height, alignment: .topLeading)
                        // Over a picture, darkened, never words on a flat colour (run 140 whole-app review blocker 6; Richard
                        // 12-04 "the colored text only tiles r literally knockoff territory", 12-09 words over the darkened
                        // picture): the face's backdrop (a bars face lends an artist's photo, so no words over bars, run 134
                        // gate), else the tile's own picture; black 0.62 over it, deepening to 0.78 under the header.
                        .background {
                            ZStack {
                                colour
                                if flat, let b = f.backdrop { NowFace.ground(b, playing: true) }
                                else if let b = f.backdrop { BackGround(ref: b) } else if f.picture { front(); Color.black.opacity(0.68) }
                            }
                            .frame(width: size.width, height: size.height).clipped()
                        }
                        .offset(y: up ? 0 : size.height)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped()
            // The branding: the name bottom-left, the badge bottom-right; a small tile, the badge alone. A block template
            // carries its own number, so no badge beside it.
            HStack(alignment: .lastTextBaseline, spacing: 0) {
                // The name stands down while the live words are up (run 134 gate: the peek over the name).
                // Down for the whole peek, out and back (run 135 gate: open flat "charts" over "Nadia Sorel" as the words left).
                if !small { Text(name).font(.w8UI(14.67 * s)).foregroundStyle(.white).lineLimit(1).opacity(named ? 1 : 0) }
                Spacer(minLength: 4 * s)
                if let b = f.badge, b > 0 {
                    Text(b > 99 ? "99+" : "\(b)").font(.w8UI(small ? 13 * s : 14.67 * s)).foregroundStyle(.white).monospacedDigit()
                }
            }
            // (19 px in and 7.5 up of a 150 px tile, measured on two real Windows 8.1 screens; it stood 10 in and 6 up.)
            .padding(.horizontal, (small ? 6 : 19) * s).padding(.bottom, (small ? 3 : 7.5) * s)
            .frame(width: size.width, height: size.height, alignment: .bottomLeading)
        }
        .frame(width: size.width, height: size.height)
    }
    private func logo(_ icon: String, _ box: CGFloat) -> some View {
        Image(systemName: icon).resizable().scaledToFit().fontWeight(.light).foregroundStyle(.white)
            .frame(width: box * 0.8, height: box * 0.8)
            .frame(width: box, height: box)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func turn() {
        clock.moves(w8 ? W8.peek : 0.9)
        if w8, w8Face != nil {
            // Up to the words, and back to the picture 2 s after (run 130 gate: open flat the tiles sat on their words 30 s).
            guard face % 2 == 0 else { return }
            // Only a tile with words to show: one without kept its picture and lost its name for the length of a peek.
            peeking = w8Face.map { TileStandRule.peeks(header: $0.header != nil, picture: $0.picture, backdrop: $0.backdrop != nil) } ?? false
            withAnimation(.timingCurve(0.1, 0.9, 0.2, 1, duration: W8.peek)) { face += 1 }
            // Heard once the picture has left the tile: the next one takes its place there, unseen (W8.1's cycle tile).
            DispatchQueue.main.asyncAfter(deadline: .now() + W8.peek) { turned?(1) }
            DispatchQueue.main.asyncAfter(deadline: .now() + W8.peek + 2) {
                clock.moves(W8.peek)
                withAnimation(.timingCurve(0.1, 0.9, 0.2, 1, duration: W8.peek)) { face += 1 }
                DispatchQueue.main.asyncAfter(deadline: .now() + W8.peek) { turned?(0) }
                // The name back once the words have gone below the foot.
                DispatchQueue.main.asyncAfter(deadline: .now() + W8.peek * 0.8) { withAnimation(.linear(duration: W8.fadeIn)) { peeking = false } }
            }
            return
        }
        switch motion {
        case .peek:
            withAnimation(Self.hub) { drop = (drop + 1) % 3 }
            // Never left down: all the way down, it comes back up 2.5 s later (run 130 gate: words alone for seconds).
            if drop == 2 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.85 + 2.5) { if drop == 2 { clock.moves(0.9); withAnimation(Self.hub) { drop = 0 } } } }
        case .flip:
            let from = angle.truncatingRemainder(dividingBy: 360)
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { angle = from }
            withAnimation(TileFlip.move) { angle = from + 180 }
            // The face changes as the tile passes edge-on.
            DispatchQueue.main.asyncAfter(deadline: .now() + TileFlip.edge) {
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { face += 1 }
            }
            // Heard once the other side is surely out of sight.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { turned?(face % 2) }
            // The back shown 2.5 s, then the front again (HubTile waits for the next tick; here never long on the words).
            if face % 2 == 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + TileFlip.time + 2.5) { if face % 2 == 1 { turn() } }
            }
        }
    }
}

// WP7's application bar (App bar for Windows Phone, MSDN ff431813; [S6]): a band along the foot of a page that has actions
// of its own, "fixed at 72 pixels" high in portrait (of an 800 px screen: 64 pt here), the theme's chrome (#1F1F1F on the
// dark theme) at Opacity 1.0 ("the page is resized to the area not occupied by the Application Bar": nothing is ever under
// it at a list's end), up to four round outlined icon buttons centred in it and the ellipsis at its right, which raises it
// to show each button's name under it in lowercase. Rebuilt 11-27 after Richard's Charts shot ("bottom bar looks
// retarded"): the band stopped short of the side strip with a black block beside it, the buttons sat left of centre, the
// dots floated at its top right, and the band plus the home indicator's area made a 97 pt slab.
// - The band runs the screen's whole width, under the side strip too; the buttons are centred on the screen while they
//   clear the strip, the dots sit at the page's right edge, both on the band's centre line.
// - It steps 12 pt into the home indicator's area (the icons stay well above it), so the slab is the band, not a block.
struct AppBar<Buttons: View>: View {
    @Binding var open: Bool
    // WP7's minimised bar (ApplicationBar Mode="Minimized"): a 30 px strip with only "•••" until raised, then the whole bar
    // with its buttons' names (Richard's answer, 12-02: home gets the mini bar, with refresh).
    var mini = false
    @State private var rest = RestInsets("bar")
    @ViewBuilder let buttons: () -> Buttons
    static var band: CGFloat { 64 }
    // WP7's minimised bar: 30 px of an 800 px screen.
    static var miniBand: CGFloat { 27 }
    var body: some View {
        GeometryReader { g in
            let i = rest.read(g).insets
            let l = i.leading, t = i.trailing
            // The buttons centred on the screen (half the side strip's width the other way), and WP7's "•••" at the bar's
            // own right edge, in the strip's foot when there is one (the strip's status sits at its top): kept inside the
            // safe area it sat on the fourth button folded, where the strip is 90 pt wide, and read as a broken "…✓"
            // (Richard's edit shot, 12-04).
            let shift = (t - l) / 2
            ZStack(alignment: .trailing) {
                HStack(spacing: 38) { buttons() }
                    .frame(maxWidth: .infinity)
                    .offset(x: shift)
                    .opacity(mini && !open ? 0 : 1)
                    .allowsHitTesting(!(mini && !open))
                Button { withAnimation(.easeInOut(duration: 0.3)) { open.toggle() } } label: {
                    Text("•••").font(.system(size: 12, weight: .bold)).tracking(1.5).foregroundStyle(.white)
                        .frame(width: 48, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(Tilt())
                .padding(.trailing, 4)
                .offset(x: t)
                .accessibilityLabel(open ? "Hide the button names" : "Show the button names")
            }
            .frame(height: mini && !open ? Self.miniBand : Self.band)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .watched(rest)
        .frame(height: open ? Self.band + 22 : (mini ? Self.miniBand : Self.band))
        // Raised and lowered over 0.3 s, eased in and out: on the front-loaded ease a 98 ms stall at the tap ate the travel
        // and the raise read as a cut (runs 123, 124).
        .animation(.easeInOut(duration: 0.3), value: open)
        .background(Color(white: 0.122).ignoresSafeArea(edges: [.bottom, .horizontal]))
        .padding(.bottom, -12)
        .environment(\.appBarOpen, open)
    }
}
private struct AppBarOpenKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var appBarOpen: Bool { get { self[AppBarOpenKey.self] } set { self[AppBarOpenKey.self] = newValue } }
}
// One of the bar's buttons: WP7's 48 px icon, a ring with the glyph inside (here 42 pt, a 2 pt white ring), its name under
// it in lowercase when the bar is raised (hanging below the band's centre line, so the icons never move).
// WP7's ApplicationBarIconButton: a 48 px icon whose ring is part of the icon itself (the SDK's appbar.*.rest.png set draws a
// 3 px circle round a white glyph); the one round shape Metro keeps, here and in the other ringed buttons (search, love,
// transport, done, the Claude send). Glyphs are SF stand-ins for the SDK's icon set (not bundled).
struct AppBarIcon: View {
    let icon: String
    let label: String
    var dim = false
    @Environment(\.appBarOpen) private var open
    var body: some View {
        Image(systemName: icon).font(.system(size: 17, weight: .regular))
            .frame(width: 42, height: 42)
            .overlay { Circle().strokeBorder(.white, lineWidth: 2) }
            // Always built, shown with the bar raised: built at the tap, the names cost the raise its first frames.
            .overlay(alignment: .bottom) {
                Text(label.lowercased()).font(.zune(size: 13)).lineLimit(1).fixedSize().offset(y: 20).opacity(open ? 1 : 0)
            }
            .foregroundStyle(.white.opacity(dim ? 0.4 : 1))
            .frame(width: 48, height: 48)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
    }
}

// A WP7 panorama stops at its ends: no rubber band past the first or last section. Set on the horizontal scroll the
// view sits in (its first enclosing UIScrollView), from a zero-size view inside the scroll's content.
struct NoBounce: View {
    var body: some View {
        #if canImport(UIKit)
        NoBounceProbe().frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
        #else
        Color.clear.frame(width: 0, height: 0)
        #endif
    }
}
#if canImport(UIKit)
private struct NoBounceProbe: UIViewRepresentable {
    final class Probe: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            // Once laid in its scroll (the next turn of the run loop, when the hierarchy is whole).
            DispatchQueue.main.async { [weak self] in
                var v = self?.superview
                while let s = v {
                    if let sv = s as? UIScrollView { sv.bounces = false; sv.alwaysBounceHorizontal = false; return }
                    v = s.superview
                }
            }
        }
    }
    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ v: Probe, context: Context) {}
}
#endif

// Art as WP7 lays it inside a pivot or a hub (the music hub's "new"): a grid of squares, three across folded and four
// with room, two rows and the rest a tap away. Never a sideways strip inside a pivot: a sideways drag there scrolled the
// strip instead of turning the pivot (run 60, pivot-wrap: "on repeat" scrolled 1-2-3 → 5-6-7 and lately never turned).
struct TileGrid<Item: Identifiable, Cell: View>: View {
    let items: [Item]
    @ViewBuilder let cell: (Int, Item, CGFloat) -> Cell
    @Environment(\.pageWidth) private var page
    @State private var all = false
    var body: some View {
        let cols = page >= 560 ? 4 : 3
        let w = floor((max(page, 240) - S.margin * 2 - S.gap * CGFloat(cols - 1)) / CGFloat(cols))
        let shown = all ? items : Array(items.prefix(cols * 2))
        VStack(alignment: .leading, spacing: S.gap) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(w), spacing: S.gap, alignment: .top), count: cols), alignment: .leading, spacing: S.gap) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { k, e in cell(k, e, w).transition(.opensInPlace) }
            }
            if items.count > cols * 2 {
                // Room on Ease.room, the tiles fading in when it is made (A37; B18 open flat), as the lists that open in place;
                // the button's words change in one frame (they were cross-faded on a 0.35 s ease, with the tiles).
                Button { withAnimation(Ease.room) { all.toggle() } } label: {
                    Text(all ? "Show fewer" : "Show all \(items.count)").contentTransition(.identity).textCase(.lowercase).font(.zune(size: WP.pt(18))).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 44).wpButton()
                }
                .buttonStyle(Press())
            }
        }
        .padding(.horizontal, S.margin)
    }
}

// The window's bounds, for what must reach the screen's foot however its container is laid out: a pushed hub stopped
// ~17 pt short of the bottom edge with a black band over its last row (run 61 gate, blocking 2), safe area or not.
enum Win {
    #if canImport(UIKit)
    // Asked for many times in a layout: looked for among the scenes only when the one known is no longer the key window.
    @MainActor private static weak var last: UIWindow?
    @MainActor static var key: UIWindow? {
        if let w = last, w.isKeyWindow, w.windowScene != nil { return w }
        let w = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        last = w
        return w
    }
    #endif
    @MainActor static var bounds: CGRect {
        #if canImport(UIKit)
        key?.bounds ?? .zero
        #else
        .zero
        #endif
    }
    // The status line's height: the window's own top inset, no navigation bar in it. Nil before there is a window.
    @MainActor static var top: CGFloat? {
        #if canImport(UIKit)
        key?.safeAreaInsets.top
        #else
        nil
        #endif
    }
}

// A picture that covers the whole screen behind a page: laid out at the page's size plus the side insets and the foot,
// moved up and left by the insets (inside a background, ignoring the safe area left it short of the side strip and the
// foot: run 60/61, now playing black down its right quarter).
struct ScreenBleed<C: View>: View {
    static var foot: CGFloat { 64 }
    @ViewBuilder let content: (CGSize) -> C
    var body: some View {
        // The reader itself covers the page's whole area, safe areas included (audit item 5, build 92): read from inside the
        // safe area and sized from the window, the picture stopped 16 pt short of the foot on every hub without an
        // application bar (a black band slicing the last row, lfm-library/-history/-name), and as a page slid off under the
        // edge swipe the picture stayed pinned to the window and the page slid on as a black card (home-tap 60.7 s).
        // Ignoring the safe area it is the page's own size and moves with the page.
        // Run 93: even ignoring the safe area a hub's frame ends 16 pt short of the screen's foot (the band stayed on
        // lfm-library/-history/-name), so the picture is drawn 64 pt on past its foot, as the application bar's band runs
        // on past its own (drawing past a page's frame is shown; the bar reaches the screen's foot on Charts).
        GeometryReader { g in
            let size = CGSize(width: g.size.width, height: g.size.height + Self.foot)
            content(size).frame(width: size.width, height: size.height).clipped()
                .frame(width: g.size.width, height: g.size.height, alignment: .top)
        }
        .ignoresSafeArea()
    }
}

// WP7's list ends (Richard, 2026-11-25: "model it exactly off of zune"): pulled past its top or foot, a Windows Phone list
// compresses, squeezed toward the far edge of the screen, instead of sliding away from the edge as iOS's rubber band
// does, and lets go when the finger does. The system's own pull (its distance, its damping, its spring back) is read
// from the scroll and shown as that squeeze: the content is held at its edge and scaled about the screen's far edge, so
// the near edge still moves the distance the pull would have moved it. Nothing is read or redrawn while the list
// scrolls inside its ends; the scroll indicator shows while it moves, as WP7's thin bar did.
struct WPScroll<Content: View>: View {
    // A panorama section's place on the ring (its index, the ring's length): back at its top whenever the panorama lands
    // elsewhere, so the section peeking in at the edge shows its first items whole (Richard's home shot, 12-04: the menu
    // left scrolled showed "profile" cut under its edge, its caption sliced mid-letter, beside start).
    var section: (index: Int, count: Int)? = nil
    // Where it was scrolled to is kept under this name and found again when the page is made anew (a fold or a turn to
    // open flat and back builds another tree: run 157 posture-inner, Charts came back at its top from rows 5-12; #41).
    var keep: String? = nil
    @ViewBuilder let content: () -> Content
    @State private var ends = ScrollEnds()
    @State private var place = ScrollPosition()
    @State private var pending: CGFloat?
    @State private var pulled: CGFloat = 0
    // Kept per layout and per window width (run 165 review, #41: posture-inner still came back upright at the top). The
    // half-folded posture is a WP layout too, at another width: made there at its top, once its restore had given up it
    // wrote its own place over the upright one under the same "|wp" key. And while the window turns, the old layout is
    // laid out again at the new width (clamped, often to its top) before it goes: that is written under the new width now,
    // never over the posture it came from.
    @State private var seen: CGFloat = 0
    // Where its content begins at rest, for the rows that keep clear of Back (ClearOfBox).
    @State private var down = ScrolledDown()
    // How far the page can scroll, and (run 185, #41: his place lost between folded and upright) a place owed as a share of
    // it: the two are one page in Windows Phone's layout at two widths, so a place kept in one is found in the other as the
    // same share of the way down, until he scrolls there himself.
    @State private var room: CGFloat = 0
    @State private var share: CGFloat?
    private func restore() {
        guard let k = keyed else { return }
        if let y = ScrollKeep.y[k] {
            guard y > 4 else { return }
            pending = y; share = nil; place.scrollTo(y: y)
            #if canImport(UIKit)
            HitchLog.shared.note(String(format: "scroll restore %@ %.0f", k, y))
            #endif
        } else if !W8.on, let n = keep, let f = ScrollKeep.share[n], f > 0.005 {
            share = f
            if room > 40 { place.scrollTo(y: f * room) }
            #if canImport(UIKit)
            HitchLog.shared.note(String(format: "scroll restore %@ at %.0f %% of the way", k, f * 100))
            #endif
        }
    }
    private var keyed: String? { keep.map { "\($0)|\(W8.on ? "w8" : "wp")|\(Int(Win.bounds.width.rounded()))" } }
    var body: some View {
        // One stack, as the scroll lays its content out itself (its default spacing and alignment): the squeeze is of the
        // whole, never of each piece.
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack { content() }.environment(\.scrolledDown, down).coordinateSpace(.named(ScrolledDown.space)).modifier(Compressed(ends: ends))
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { down.stands = $0 }
                    .overlay(alignment: .top) { Color.clear.frame(height: 1).id(WPScrollTop.id) }
            }
            .scrollPosition($place)
            // Kept per layout (run 164 review, blocker 5: posture-inner came back upright at the top). Open flat is another
            // page under the same name (W8's panes): made there at its top, it wrote 0 over the upright place. And the place
            // is found again only once the page is long enough to hold it (Charts' rows land after the page is made; scrolled
            // to before, the scroll stopped at its top), never recorded meanwhile.
            // Written only when a scroll comes to rest (run 166, posture-inner: still back at the top). Every geometry change
            // wrote before, and a turn lays the page out again at the next size, clamping its offset (often to 0) with no
            // scroll of his: that clamp landed in the store over the place he left. A clamp changes no scroll phase, so a
            // place read as a scroll settles is always one he scrolled to (or a panorama landing put it at).
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
                seen = y; down.by = y
            }
            .onScrollPhaseChange { old, new in
                down.moving = new != .idle
                guard new == .idle, old != .idle, pending == nil, let k = keyed else { return }
                ScrollKeep.y[k] = seen
                // Windows Phone's two widths (folded, upright) are one page: the place he scrolled to in one stands for
                // the other as a share of the way, in place of whatever the other had kept from before.
                if !W8.on, let n = keep {
                    ScrollKeep.share[n] = room > 1 ? min(1, max(0, seen / room)) : 0
                    for other in ScrollKeep.y.keys where other != k && other.hasPrefix(n + "|wp|") { ScrollKeep.y[other] = nil }
                }
                #if canImport(UIKit)
                HitchLog.shared.note(String(format: "scroll keep %@ %.0f", k, seen))
                #endif
            }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height + $0.contentInsets.top + $0.contentInsets.bottom - $0.containerSize.height } action: { _, r in
                room = r
                if let p = pending, r >= p - 1 {
                    place.scrollTo(y: p); pending = nil
                    #if canImport(UIKit)
                    HitchLog.shared.note(String(format: "scroll restored %@ %.0f", keyed ?? "", p))
                    #endif
                } else if let f = share, r > 40 {
                    // Again as the page grows to its length (its rows land after it is made), until it holds still.
                    place.scrollTo(y: f * r)
                    #if canImport(UIKit)
                    HitchLog.shared.note(String(format: "scroll restored %@ %.0f (%.0f %% of %.0f)", keyed ?? "", f * r, f * 100, r))
                    #endif
                }
            }
            // A share owed is settled a second after it was asked for, or as soon as he touches the page.
            .task(id: share == nil) { if share != nil { try? await Task.sleep(nanoseconds: 1_000_000_000); share = nil } }
            .onAppear { restore() }
            // A page kept through a turn (the same view at a new width) is found again too, not only one made anew.
            .onScrollGeometryChange(for: Int.self) { Int($0.containerSize.width.rounded()) } action: { old, new in
                if old != new, old > 0 { restore() }
            }
            // A place that never fits (the list came back shorter) is let go, so it never jumps under his finger later.
            .task(id: pending == nil) { if pending != nil { try? await Task.sleep(nanoseconds: 4_000_000_000); pending = nil } }
            .onScrollPhaseChange { _, new in if new == .interacting { pending = nil; share = nil } }
            .onScrollGeometryChange(for: ScrollEnds.Pull.self) { ScrollEnds.Pull($0) } action: { _, p in
                ends.pull = p
                if p.by > pulled { pulled = p.by }
            }
            // Pulled down past 80 pt at the top and let go: a refresh, as WP8.1's own apps did; WP's dots run across the top
            // if it takes over half a second (fable-audit-1209 fix 10; Store.refreshAll, RefreshDots).
            .onScrollPhaseChange { old, new in
                guard old == .interacting, new != .interacting else { return }
                // Only if still pulled past 80 pt as the finger lifts (run 133 gate: a pull dragged back still refreshed); the
                // page he pulled hears it too (PullRefresh) and asks its own calls afresh.
                #if canImport(UIKit)
                if pulled > 20 { HitchLog.shared.note(String(format: "pull release max %.0f now %.0f", pulled, ends.pull.by)) }
                #endif
                if pulled > 80, ends.pull.by > 80 {
                    Task { await Store.shared.refreshAll(pulled: true) }
                    NotificationCenter.default.post(name: PullRefresh.name, object: nil)
                }
                pulled = 0
            }
            // The sections he has left go back to their tops once the panorama has come to rest, and not as the finger
            // lifts: told then, every section was asked for again and three of them scrolled in the landing's first frame
            // (that frame took 23 to 31 ms on a phone), one of them on a move of its own that
            // explained nothing. Heard as a notice, so no section is drawn again for it.
            .onReceive(NotificationCenter.default.publisher(for: PanoPage.rested)) { n in
                guard let s = section, let page = n.object as? Int, page != s.index else { return }
                proxy.scrollTo(WPScrollTop.id, anchor: .top)
            }
        }
    }
}
private enum WPScrollTop { static let id = "wpscroll.top" }
@MainActor enum ScrollKeep {
    static var y: [String: CGFloat] = [:]
    // By the page's name alone: how far down its length he was when he last scrolled it folded or upright (0...1).
    static var share: [String: CGFloat] = [:]
    // A page that has gone (Back): its place goes with it, so the same page opened again starts at its top.
    static func forget(_ gone: (String) -> Bool) {
        for k in y.keys where gone(k) { y[k] = nil }
        for k in share.keys where gone(k) { share[k] = nil }
    }
}
private struct PageKeepKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
    // The name a pushed page keeps its scroll place under, through a fold or a turn (RootView gives each push its own).
    var pageKeep: String? { get { self[PageKeepKey.self] } set { self[PageKeepKey.self] = newValue } }
}
// Where the panorama is landing: the section and the landing's length (0 for a landing already there).
@MainActor final class PanoPage {
    static let shared = PanoPage()
    static let rested = Notification.Name("rotation.panoRested")
    private var serial = 0
    // Says where the panorama rests, a moment after its landing ends, unless another landing has begun by then.
    func land(_ page: Int, duration: Double) {
        serial += 1
        let id = serial
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.08) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.serial == id else { return }
                NotificationCenter.default.post(name: Self.rested, object: page)
            }
        }
    }
}
@MainActor @Observable final class ScrollEnds {
    var pull = Pull.none
    struct Pull: Equatable {
        // How far past an end (plus at the top, minus at the foot), and where the screen's far edge is in the content.
        var by: CGFloat = 0, far: CGFloat = 0, height: CGFloat = 1
        static let none = Pull()
        init() {}
        init(_ g: ScrollGeometry) {
            let top = -(g.contentOffset.y + g.contentInsets.top)
            let end = max(-g.contentInsets.top, g.contentSize.height + g.contentInsets.bottom - g.containerSize.height)
            let foot = g.contentOffset.y - end
            guard g.contentSize.height > 1, top > 0.5 || foot > 0.5 else { return }
            height = g.contentSize.height
            if top > 0.5 { by = top; far = g.visibleRect.maxY + top }
            else { by = -foot; far = max(0, g.visibleRect.minY - foot) }
        }
    }
}
private struct Compressed: ViewModifier {
    let ends: ScrollEnds
    func body(content: Content) -> some View {
        let p = ends.pull
        // The near edge moves the pull's distance; everything between it and the far edge is squeezed. The same modifiers at rest, as nothing (one structure: a pull's start
        // never rebuilds the list).
        let span = p.by > 0 ? max(p.far, 1) : max(p.height - p.far, 1)
        // No source: own (the toolkit's LongListSelector.cs names the compression states and gives no figure). Half the pull's
        // share of the span, never past 8 % (gate on 78: squashed to 80 % it read as a squash, not WP7's slight compression).
        let s = p.by == 0 ? 1 : max(0.92, 1 - 0.5 * abs(p.by) / span)
        content
            .scaleEffect(x: 1, y: s, anchor: UnitPoint(x: 0.5, y: min(1, p.far / max(p.height, 1))))
            .offset(y: -p.by)
    }
}

// WP7's pivot and panorama settle: once the finger lifts, the page eases into place quickly (an exponential ease out,
// as every Silverlight toolkit transition is, [S4]) rather than drifting in on iOS's long default deceleration. The
// scroll's own deceleration, set to the system's fast rate: its decay is exponential, the same family, and short.
struct FastSettle: View {
    // Seconds of release velocity the scroll projects at the rate set here (UIKit: r / (1 - r) / 1000, r per ms).
    static let rate: CGFloat = 0.99
    static let projection: CGFloat = rate / (1 - rate) / 1000
    // Handed the scroll, to land its pages itself.
    var lander: PageLander? = nil
    // A pivot: iOS 26's back swipe from anywhere on the page waits for the pivot's own drag to fail (build 76: a rightward
    // drag in a pivot open flat popped to home). The system's edge swipe is untouched.
    var pivot = false
    var body: some View {
        #if canImport(UIKit)
        FastSettleProbe(lander: lander, pivot: pivot).frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
        #else
        Color.clear.frame(width: 0, height: 0)
        #endif
    }
}
#if canImport(UIKit)
private struct FastSettleProbe: UIViewRepresentable {
    let lander: PageLander?
    let pivot: Bool
    final class Probe: UIView {
        weak var lander: PageLander?
        var pivot = false
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                var v = self?.superview
                while let s = v {
                    if let sv = s as? UIScrollView {
                        sv.decelerationRate = UIScrollView.DecelerationRate(rawValue: FastSettle.rate)
                        self?.lander?.scroll = sv
                        if self?.pivot == true { Self.yield(sv) }
                        return
                    }
                    v = s.superview
                }
            }
        }
        private static func yield(_ sv: UIScrollView) {
            var r: UIResponder? = sv
            while let n = r, !(n is UINavigationController) { r = n.next }
            guard let nav = r as? UINavigationController else { return }
            if #available(iOS 26.0, *) { nav.interactiveContentPopGestureRecognizer?.require(toFail: sv.panGestureRecognizer) }
        }
    }
    func makeUIView(context: Context) -> Probe { let p = Probe(); p.lander = lander; p.pivot = pivot; return p }
    func updateUIView(_ v: Probe, context: Context) {}
}
#endif

// A tile's Windows 8.1 face, as the official templates (MSDN hh761491) lay it out: `picture`, a peek-image template (its
// picture, the header and text on the back); `block`, TileSquareBlock (a large number over a short label); `text`, a text
// template (TileSquareText02 / TileWideText09: the header in larger text over regular text); else the logo, centred.
// `icon` is the logo (a small tile shows only it and the badge), `badge` 1-99 ("99+" past it).
struct W8Face {
    var icon: String
    var badge: Int? = nil
    var header: String? = nil
    var body: String? = nil
    var picture = false
    // The picture behind the live words when the face itself is no photo (bars): an artist's photo or a cover.
    var backdrop: ArtRef? = nil
    var block: (big: String, label: String)? = nil
    var text = false
}
// The text templates' type, measured on Microsoft's own renders at 100 % (150 px tile): text 20 px in from the left; the
// header (20 pt, 26.67 px, light) its capitals' tops 20 px down; the regular text (11 pt, 14.67 px) on a 20 px pitch, its
// first baseline 20 px under the header's.
struct W8Text: View {
    let header: String
    let text: String?
    let s: CGFloat
    var body: some View {
        VStack(alignment: .leading, spacing: -2 * s) {
            Text(header).font(.w8Light(26.67 * s)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
            if let b = text { Text(b).font(.w8UI(14.67 * s)).foregroundStyle(.white).lineLimit(4) }
        }
        .padding(.leading, 20 * s).padding(.trailing, 10 * s).padding(.top, 10 * s)
    }
}
// TileSquareBlock, measured the same way: the number light, its figures 58 px tall with their tops 22 px down, 20 px in;
// the label semibold 11 pt, its capitals' tops 89 px down.
struct W8Block: View {
    let big: String
    let label: String
    let s: CGFloat
    var body: some View {
        ZStack(alignment: .topLeading) {
            Text(big).font(.w8Light(83 * s)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.5)
                .frame(height: 112 * s, alignment: .top)
                .offset(y: -9.5 * s)
            Text(label).font(.w8UI(14.67 * s).weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                .offset(y: 79 * s)
        }
        .padding(.leading, 20 * s).padding(.trailing, 10 * s)
    }
}
extension Font {
    // Windows 8.1's face: Segoe UI's own Light, Semilight, Regular and Semibold (baked at signing), else Selawik's cuts made
    // to their metrics (F14).
    static func w8UI(_ size: CGFloat, _ w: Font.Weight = .regular) -> Font { .custom(Z.w8(w), fixedSize: size) }
    static func w8Light(_ size: CGFloat) -> Font { .custom(Z.w8(.light), fixedSize: size) }
}

// MARK: - Pickers: WP7's ListPicker folded and upright, Windows 8's drop-down open flat

// Windows Phone's ListPicker, inline: the header in the subtle grey over the field, the field an outline with white words, as
// Windows Phone 8 drew it and as every button here is (it had the text box's light fill of 7.0, and beside the outlined
// buttons the library's "plays" read as a box to type in, 12-24); a tap grows it in place into the whole list, white, the chosen item
// in the accent, and a tap on an item shrinks it back round that item (Richard, 12-04: "u never added the options for more
// collage sizes which was a drop down").
struct WPListPicker<T: Hashable>: View {
    let header: String
    let items: [T]
    @Binding var selection: T
    let label: (T) -> String
    var demo = false
    @State private var open = false
    // The item tapped while the list closes: in the accent at once, the list closing round it; the choice is handed on
    // only once the list has closed, so what it changes (the collage's grid) never changes under the closing list.
    @State private var chosen: T?
    private let row: CGFloat = 44
    var body: some View {
        let cur = chosen ?? selection
        let i = CGFloat(items.firstIndex(of: cur) ?? 0)
        VStack(alignment: .leading, spacing: 4) {
            if !header.isEmpty { Text(header).font(.zune(size: WP.pt(20))).foregroundStyle(Z.subtle) }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(items, id: \.self) { t in
                    Button {
                        if open { choose(t) } else { withAnimation(Self.ease) { open = true } }
                    } label: {
                        Text(label(t)).font(.zune(size: WP.pt(25)))
                            .foregroundStyle((open || chosen != nil) && t == cur ? S.accent : open ? .black : .white)
                            .frame(maxWidth: .infinity, minHeight: row, maxHeight: row, alignment: .leading)
                            .padding(.horizontal, 10)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(Tilt())
                    // Closed, only the word in the box takes a touch: the others lie above and below it, clipped but still there
                    // to a finger, over whatever stands next to the box.
                    .allowsHitTesting(open || t == cur)
                    .modifier(FilmAim(name: demo && t == items.last ? "picker-last" : ""))
                    .accessibilityAddTraits(t == selection ? .isSelected : [])
                }
            }
            .offset(y: open ? 0 : -i * row)
            .frame(height: open ? CGFloat(items.count) * row : row, alignment: .top)
            .clipped()
            .background(Color.white.opacity(open ? 1 : 0))
            // WP's border: white closed, the accent while it is open, so the open list reads as the
            // control it is, never a white block (run 174 review, collage picker).
            .overlay(Rectangle().strokeBorder(open ? S.accent : Color.white, lineWidth: 2.5))
            .modifier(FilmAim(name: demo ? "picker" : ""))
            // WP7 Toolkit's inline ListPicker grows in place and pushes what is below it down, at the same ease (run 174
            // review: "restore the push-down"); the collage under it keeps its room (HoldsRoom), and the size changes only
            // after the list has closed, so the page never jumps.
        }
        .task {
            // The build's film of it (-pickerDemo YES): open, then the last size chosen.
            guard demo, UserDefaults.standard.bool(forKey: "pickerDemo") else { return }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            withAnimation(Self.ease) { open = true }
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if let t = (selection == items.last ? items.first : items.last) { choose(t) }
        }
    }
    // The size is handed on as the list starts to close (run 175 review: the old grid stood 0.5 s under the new size's name,
    // waiting for the close to finish); the grid cross-fades to it in place while the list closes over it.
    private func choose(_ t: T) {
        chosen = t
        withAnimation(Self.ease) { open = false } completion: { chosen = nil }
        if selection != t { DispatchQueue.main.async { selection = t } }
    }
    // WP7's exponential ease out (exponent 6), a quarter second.
    static var ease: Animation { .timingCurve(0.17, 1, 0.42, 1, duration: 0.25) }
}

// Windows 8.1's drop-down (ComboBox), dark theme: a light field with its value and the chevron; a tap shows the list under it
// on WinJS's showPopup (from 50 px down over 367 ms on the decelerate curve, faded in over 83 ms), the chosen item on the
// accent; a tap chooses and closes it (fadeOut).
struct W8DropDown<T: Hashable>: View {
    let header: String
    let items: [T]
    @Binding var selection: T
    let label: (T) -> String
    var accent: Color = S.accent
    var demo = false
    // The films open it by this name, and choose its first item by the name with "-first".
    var aim = ""
    // The field's width (XAML's ComboBox takes its own): the date picker's three are narrower than the default 180, which
    // they overflowed into one another (run 164 review, lfm-weeks-open: five segments and a left edge 16 pt past the margin).
    var width: CGFloat = 180
    @State private var open = false
    @State private var shown = false
    @State private var field: CGRect = .zero
    private let row: CGFloat = 40
    // Where the list sits against the field: as Windows 8's ComboBox drops it, the chosen item over the field, moved up or
    // down only as far as keeps the whole list inside the window (run 120 gate: dropped under a field at the foot of the
    // screen, 4 × 4 to 7 × 7 were off it).
    // The item chosen when the list opened: a tap moves the accent, never the list (run 175 review, collage O: on the press
    // the flyout jumped ~35 px up and lost its first row, placed again round the new choice as it faded).
    @State private var openedAt: T?
    // Where the section's scroll begins, in window points: it cuts whatever stands above it. A list was let up to 12 pt from the
    // window's top, so with a late choice made (12 months; december) its first three or four items were cut away and couldn't
    // be chosen again; and the month's days ran off the foot (31 rows of 40).
    @Environment(\.w8SectionTop) private var sectionTop
    private var listLow: CGFloat { max(12, sectionTop) }
    // The list's height: all of it where there is room, else what there is, scrolling (XAML's MaxDropDownHeight).
    private var listHeight: CGFloat { min(CGFloat(items.count) * row, max(row * 3, Win.bounds.height - 12 - listLow)) }
    private var listTop: CGFloat {
        let i = CGFloat(items.firstIndex(of: openedAt ?? selection) ?? 0)
        let want = field.minY + (34 - row) / 2 - i * row
        let hi = Win.bounds.height - 12 - listHeight
        return min(max(want, listLow), max(listLow, hi)) - field.minY
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !header.isEmpty { Text(header).font(.w8UI(15)).foregroundStyle(.white.opacity(0.8)) }
            Button { toggle() } label: {
                HStack {
                    Text(label(selection)).font(.w8UI(15)).foregroundStyle(.black)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(.black.opacity(0.8))
                }
                .padding(.horizontal, 10)
                .frame(width: width, height: 34)
                .background(Color.white.opacity(0.8))
                .overlay(Rectangle().strokeBorder(Color.white.opacity(0.8), lineWidth: 2))
                .contentShape(Rectangle())
            }
            .buttonStyle(W8Press())
            // Where the films tap it (run 174 review: collage-pick-open's fixed point fell on the collage's covers, which the
            // pose had scrolled up to the section's top, and opened an artist instead of the drop-down).
            .modifier(FilmAim(name: demo ? "picker" : aim))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { field = $0 }
            // Off the list, a tap only closes it (run 123: it went through to the collage's cover under it). In an overlay of
            // its own: sharing the list's, it sized the list's box and put the list far off screen (run 124).
            .overlay(alignment: .topLeading) {
                if open {
                    Color.black.opacity(0.001)
                        .frame(width: 6000, height: 6000)
                        .offset(x: -3000, y: -3000)
                        .contentShape(Rectangle())
                        .onTapGesture { toggle() }
                }
            }
            .overlay(alignment: .topLeading) {
                if open {
                    Group {
                        if listHeight < CGFloat(items.count) * row {
                            ScrollViewReader { proxy in
                                ScrollView(.vertical) { rows }.scrollIndicators(.hidden)
                                    .onAppear { proxy.scrollTo(openedAt ?? selection, anchor: .center) }
                            }
                            .frame(width: max(width, 90), height: listHeight)
                        } else { rows }
                    }
                    .overlay(Rectangle().strokeBorder(Color(white: 0.55), lineWidth: 2))
                    .offset(y: listTop + (shown ? 0 : 50))
                    .opacity(shown ? 1 : 0)
                    .animation(W8.decelerate(0.367), value: shown)
                }
            }
        }
        .zIndex(open ? 10 : 0)
        .task {
            guard demo, UserDefaults.standard.bool(forKey: "pickerDemo") else { return }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            toggle()
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if let last = items.last { pick(last) }
        }
    }
    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(items, id: \.self) { t in
                Button { pick(t) } label: {
                    Text(label(t)).font(.w8UI(15)).foregroundStyle(t == selection ? .white : .black)
                        .padding(.horizontal, 10)
                        .frame(width: max(width, 90), height: row, alignment: .leading)
                        .background(t == selection ? accent : Color.white)
                        .contentShape(Rectangle())
                }
                .buttonStyle(W8Press())
                .modifier(FilmAim(name: demo && t == items.last ? "picker-last" : !aim.isEmpty && t == items.first ? aim + "-first" : ""))
                .id(t)
            }
        }
    }
    private func toggle() {
        if open { withAnimation(.linear(duration: W8.fadeOut)) { shown = false } completion: { open = false } }
        else { openedAt = selection; open = true; DispatchQueue.main.async { withAnimation(.linear(duration: 0.083)) { shown = true } } }
    }
    private func pick(_ t: T) {
        selection = t
        withAnimation(.linear(duration: W8.fadeOut)) { shown = false } completion: { open = false }
    }
}

enum PullRefresh { static let name = Notification.Name("rotation.pullRefresh") }

// Motion that belongs to neither a page's turn nor a tap (the finish pass, 12-23: no iOS spring is left in what he sees
// move; ~/.local/share/rotfix/animation-sources.md has each row's source).
@MainActor enum Ease {
    // Rows making room for a part that opens in place, and closing up after it. Open flat: WinJS's ExpandAnimation, the
    // others move 367 ms on its curve (B18). Folded and upright no source has a row that opens; the toolkit's one thing
    // that grows in place is the ListPicker, 0.2 s on ExponentialEase in-out 4 (A37), here as a cubic through its end
    // slopes and its middle's.
    // Under Reduce Motion nothing slides (animation-sources C2): the rows are in their new places in one frame.
    static var room: Animation? { still ? nil : W8.on ? W8.decelerate(0.367) : .timingCurve(0.768, 0.057, 0.232, 0.943, duration: 0.2) }
    // How long the part that opens waits for that room (B18: 200 ms; on the phone 150 ms, when its curve is 94 % done: own).
    static var roomWait: Double { still ? 0 : W8.on ? 0.2 : 0.15 }
    // A scroll the app makes for him (to a page's top): no source on either platform, so each one's arriving curve; open
    // flat the time the hub's own title tap already took to its start (LFMHome.swift, W8.enterContentMove).
    static var scroll: Animation? { still ? nil : W8.on ? W8.decelerate(W8.enterContentMove) : Z.easeOut(0.35) }
    // Something of the app's own settling (the day's blocks): the phone's arriving curve, and nothing under Reduce Motion.
    static func own(_ d: Double, after: Double = 0) -> Animation? { still ? nil : Z.easeOut(d).delay(after) }
    static var still: Bool { UIAccessibilityReduceMotion.on }
}
extension AnyTransition {
    // The part that opens in place fades in (167 ms linear, B18) once the rows below have made room, and is gone in one
    // frame when it closes, before they close up: its words never show through words that are still moving.
    @MainActor static var opensInPlace: AnyTransition {
        .asymmetric(insertion: .opacity.animation(.linear(duration: W8.crossFade).delay(Ease.roomWait)), removal: .identity)
    }
}

// A row joining a list and one leaving it (animation-sources D8, D9; WinJS AddToListAnimation, DeleteFromListAnimation; the
// figures are ListMotion's in LFMMotionRule.swift, tested), and search results as he types (D10; AddToSearchListAnimation,
// DeleteFromSearchListAnimation). They are Windows 8.1's: open
// flat the platform's own. Folded and upright no source has a "new row" motion for Windows Phone: W8.1's, borrowed.
// Under Reduce Motion (C2) nothing moves or grows: a row is there, or gone, in one frame.
extension Ease {
    // The rows that make way for a new one: 400 ms on Windows 8's curve, at once.
    static var rowsPart: Animation? { still ? nil : W8.decelerate(ListMotion.moveTime) }
    // The rows that close up after one has gone: the same, 60 ms after it begins to go.
    static var rowsClose: Animation? { still ? nil : W8.decelerate(ListMotion.moveTime).delay(ListMotion.moveWait) }
    // The results that stay while he types, moving to their new places. A letter mostly takes rows away and brings others
    // in the same change, so they move as after a row has gone (the source starts them 60 ms sooner when rows only come).
    static var found: Animation? { rowsClose }
}
extension AnyTransition {
    // In: from 0.85 on Windows 8's curve and faded in on a straight line, 120 ms, after the 240 ms the others take to begin
    // making way (none when nothing has to move). Out: to 0.85 on cubic-bezier(0.11, 0.5, 0.24, 0.96), faded out, 120 ms.
    @MainActor static func joinsList(othersMove: Bool = true) -> AnyTransition {
        if Ease.still { return .identity }
        let wait = ListMotion.addDelay(othersMove: othersMove), c = ListMotion.removeCurve
        return .asymmetric(
            insertion: AnyTransition.scale(scale: ListMotion.grows).animation(W8.decelerate(ListMotion.addTime).delay(wait))
                .combined(with: AnyTransition.opacity.animation(.linear(duration: ListMotion.addTime).delay(wait))),
            removal: AnyTransition.scale(scale: ListMotion.grows).animation(.timingCurve(c.x1, c.y1, c.x2, c.y2, duration: ListMotion.removeTime))
                .combined(with: AnyTransition.opacity.animation(.linear(duration: ListMotion.removeTime))))
    }
    // A search result as he types (D10): in on a straight line over 117 ms, after the 240 ms the others take to begin making
    // way (none when nothing has to move); out on a straight line over 93 ms. No growth, unlike a row he added himself.
    @MainActor static func found(othersMove: Bool = true) -> AnyTransition {
        if Ease.still { return .identity }
        return .asymmetric(
            insertion: AnyTransition.opacity.animation(.linear(duration: ListMotion.foundTime).delay(ListMotion.addDelay(othersMove: othersMove))),
            removal: AnyTransition.opacity.animation(.linear(duration: ListMotion.lostTime)))
    }
}
