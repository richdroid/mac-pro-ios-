import SwiftUI

// Windows Phone 7's pivot (lastfm.md §27; Richard, 2026-11-25: "remember the way the text at the top is supposed to
// behave"): sibling views of one thing side by side under the hub's small capitals and their names, huge and light. The
// current name at the left margin, the others trailing dimmed and running off the right edge; the names travel with the
// page, a name's width for a page's width, and the pivot wraps round: past the last page comes the first, its name
// arriving from the right. The page follows the finger 1:1 and a flick turns one page (WPPaging). Pushed hubs keep a
// strip at the left edge for the system's Back swipe.

struct Panel: Identifiable {
    let id: Int
    let header: String
    let content: AnyView
    // Given by a pivot whose pages read what they show for themselves (Charts): a page with the same mark is the same page, and isn't
    // worked out again with the pivot round it.
    var same: AnyHashable? = nil
    init<V: View>(_ id: Int, _ header: String, same: AnyHashable? = nil, @ViewBuilder _ content: () -> V) {
        self.id = id; self.header = header; self.same = same; self.content = AnyView(content())
    }
}

// Where the pager is, read only by the names, so the pages aren't worked out again as it moves.
@MainActor @Observable final class PagerMotion {
    var x: CGFloat = 0
    // How many times any pager told its names where it is, for the build's hitch log: proof the names are driven every
    // frame of a drag.
    @ObservationIgnored static var moves = 0
    // Which page the names show, as a page number with the fraction of the way to the next (it may run past the count or
    // below 0 round a wrap; the names read it round).
    var f: CGFloat = 0
    // The slot the paging chose as the finger lifted, landed on once the scroll has stopped.
    @ObservationIgnored var target: Int?
    // The scroll's phase, kept out of view state: as state, each touch, lift and rest worked the whole hub out again,
    // the lift's in the first frame of the settle.
    @ObservationIgnored var phase: ScrollPhase = .idle
    // A page turned: the tick, felt as the finger lifts. Read only by the tick's own small view.
    var landed = 0
    @ObservationIgnored var ticked: Int?
    // Lands the pages itself (WP7's 0.35 s ease out, in Core Animation), handed the scroll by FastSettle.
    @ObservationIgnored let lander = PageLander()
    // A landing runs: the scroll's own reports are ignored (it reports its target at once), and the names keep the page
    // they were counted from, so the landing only slides and fades them (no name changes place in its frames).
    @ObservationIgnored private(set) var landing = false
    // A finger has the page, or it is landing: only then do the lines of a page coming in stand behind it (PivotLine).
    @ObservationIgnored private(set) var moving = false
    func track(_ on: Bool, to target: Int? = nil) {
        guard moving != on || on else { return }
        moving = on
        // The two pages beside the one he has hold of, and one further off that a tapped name turns to.
        let here = heldSlot
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { for p in places.values { p.track(on && (abs(p.index - here) == 1 || p.index == target)) } }
    }
    // The pages' own places, by the slot's key.
    @ObservationIgnored private var places: [Int: PivotSlotPlace] = [:]
    func place(_ key: Int, at i: Int) -> PivotSlotPlace {
        if let p = places[key] { p.index = i; return p }
        let p = PivotSlotPlace(i); places[key] = p; return p
    }
    // The slots dealt round.
    func deal(_ keys: [Int]) {
        for (i, k) in keys.enumerated() { places[k]?.index = i }
        for k in places.keys where !keys.contains(k) { places[k] = nil }
    }
    var heldBase: Int?
    // How a pager works out its names' position from an offset (set by the pager; the panorama has no names).
    @ObservationIgnored var fAt: ((CGFloat) -> CGFloat)?
    init() {
        lander.starts = { [weak self] x, curve in self?.landingStarts(x, curve) }
        lander.ends = { [weak self] in self?.landingEnds() }
    }
    private func landingStarts(_ x: CGFloat, _ curve: Animation) {
        landing = true
        let target = fAt?(x)
        // Held only for a landing of a page or less (a name tapped two along is laid out round it, as before).
        if let t = target, abs(t - f) <= 1.0001 { heldBase = Int(min(f, t).rounded(.down)) }
        withAnimation(curve) { self.x = x }
        // The names on the pivot's own time: 250 ms, CSS ease-out, whatever the page's (WinJS Pivot.js, the header slide).
        withAnimation(PivotHeaders.slide) { if let t = target { self.f = t } }
    }
    private func landingEnds() {
        guard landing else { return }
        landing = false
        let now = lander.offset ?? x
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            heldBase = nil
            if x != now { x = now }
            if let g = fAt { let v = g(now); if f != v { f = v } }
            if phase == .idle { track(false) }
        }
    }
    // The carousel's page in its middle slot, and that slot (a pivot that wraps rests on slot 1).
    @ObservationIgnored var basePage = 0
    @ObservationIgnored var mid = 0
    // Where the scroll is, exactly when the scroll can be read.
    var offset: CGFloat { lander.offset ?? x }
    // For the build's swipe log: where a swipe began, how far the finger took it and how fast it let go.
    @ObservationIgnored private var startX: CGFloat?
    @ObservationIgnored private var release: (drag: CGFloat, v: CGFloat, at: Double)?
    // This touch's release has chosen its page (reset as the next touch begins).
    @ObservationIgnored private(set) var decided = false
    // The finger's speed at this touch's release (points a second), handed to the landing once, then forgotten.
    @ObservationIgnored var releaseVelocity: CGFloat?
    // Where the pivot stood when the finger took it (or a name was tapped): the page there is the one he has hold of.
    @ObservationIgnored private(set) var heldX: CGFloat = 0
    func holdHere(_ slot: Int) { heldX = offset; heldSlot = slot }
    func holds(slot: Int, width: CGFloat) -> Bool { abs(CGFloat(slot) * width - heldX) < width / 2 }
    // The slot a finger has hold of: read from where the scroll is, not from the page last landed on, which is the one before while a
    // landing still runs under a second swipe.
    @ObservationIgnored var heldSlot = 0
    func began(width: CGFloat) { heldX = offset; heldSlot = width > 1 ? Int((offset / width).rounded()) : mid; startX = offset; startT = Date().timeIntervalSinceReferenceDate; release = nil; decided = false; releaseVelocity = nil; samples.removeAll(keepingCapacity: true); track(true) }
    @ObservationIgnored private var startT: Double = 0
    // Where the finger had the page over the last moments of the drag, for its own velocity: UIKit's at the lift is 0 when
    // the finger pauses before it lifts (profile runs 10 and 11: the folded flick read 0 page/s and sprang back, though
    // it moved a seventh of a page in three frames). WP7 judged a flick by the drag's speed.
    @ObservationIgnored private var samples: [(t: Double, x: CGFloat)] = []
    func sample(_ x: CGFloat) {
        guard phase == .interacting else { return }
        let now = Date().timeIntervalSinceReferenceDate
        samples.append((now, x))
        if samples.count > 12 { samples.removeFirst(samples.count - 12) }
    }
    // Points a second over the drag's last 0.1 s (0 when not known).
    // A whole drag shorter than 0.3 s is a flick judged by its mean speed: its moves and its lift can arrive together
    // after a stall, with no samples in between (profile run 12: a folded flick behind 40-85 ms stalls read 0 page/s).
    func dragVelocity(at x: CGFloat) -> CGFloat {
        let now = Date().timeIntervalSinceReferenceDate
        if let old = samples.first(where: { now - $0.t <= 0.1 }), now - old.t > 0.012, abs(x - old.x) > 0.5 {
            return (x - old.x) / CGFloat(now - old.t)
        }
        if let s = startX, startT > 0, now - startT < 0.3, now - startT > 0.008 { return (x - s) / CGFloat(now - startT) }
        return 0
    }
    func released(slot: Int, x: CGFloat, v: CGFloat, w: CGFloat) {
        decided = true
        target = slot
        releaseVelocity = v
        release = ((x - (startX ?? x)) / w, v / w, Date().timeIntervalSinceReferenceDate)
    }
    // "land N": where a swipe came to rest against where it began, in pages, with the drag and the release velocity
    // (pages and pages a second) and the milliseconds from release to rest.
    func rested(w: CGFloat, slots: Int) {
        track(false)
        #if canImport(UIKit)
        guard let s = startX else { return }
        startX = nil
        let n = Int((offset / max(w, 1)).rounded()) - Int((s / max(w, 1)).rounded())
        if let r = release {
            let line = String(format: "land %d drag %.2f v %.2f settle_ms %.0f", n, r.drag, r.v, (Date().timeIntervalSinceReferenceDate - r.at) * 1000)
            HitchLog.shared.note(line)
            MotionProbe.shared.note(line)
        } else {
            HitchLog.shared.note("land \(n)")
        }
        release = nil
        #endif
    }
}

// The pivot's lines (animation-sources A30; WinJS slideLeftIn / slideRightIn, animStaggeredSlide; the rule is PivotSlide in
// LFMMotionRule.swift, tested): a page comes from one screen's width away, and inside it up to three groups of lines start
// 200, 400 and 600 px (of the source's 400) further and catch up as it lands. WinJS begins them when the page turns; here the page is
// under the finger all the way with its rows in view, so a group stands behind its page by how far the page still has to go
// (200 px of 400 for a whole width, nothing at rest) and closes up on the landing's own curve: nothing jumps at the lift.
// The page he has hold of goes as one (its lines would run ahead of his finger; WinJS's leaving page is under no finger).
// A30 it is, not A31 (the WP8 toolkit's 50 px a line). Until 12-23 the whole page trailed by a tenth, a figure of our own.
// Which lines: WinJS leaves that to the app (win-pivot-slide1 to 3). A row's name is the first group (fliesName says which
// text that is); a line under it is the second where a row says so (pivotLine).
struct PivotPlace: Equatable {
    let motion: PagerMotion
    let slot: PivotSlotPlace
    let width: CGFloat
    static func == (a: PivotPlace, b: PivotPlace) -> Bool { a.motion === b.motion && a.slot === b.slot && a.width == b.width }
}
// One page's own place in the pivot, for its lines. The same object for as long as the page is made: dealing the slots round after a
// landing changes the number in it and tells nobody. `moving` is said only to the pages that can be seen while the finger has the
// pivot, the one before and the one after (PagerMotion.track). It was one flag, and one place in every page's surroundings, for all of
// them: the first frame of a swipe worked out every line of every page made (up to eight, two lines a row), each frame after it did so
// again, and so did the landing.
@MainActor @Observable final class PivotSlotPlace {
    @ObservationIgnored var index: Int
    private(set) var moving = false
    init(_ i: Int) { index = i }
    func track(_ on: Bool) { if moving != on { moving = on } }
}
private struct PivotPlaceKey: EnvironmentKey { static let defaultValue: PivotPlace? = nil }
extension EnvironmentValues {
    // The pivot page a row stands in (nil anywhere else).
    var pivotPlace: PivotPlace? { get { self[PivotPlaceKey.self] } set { self[PivotPlaceKey.self] = newValue } }
}
private struct PivotLine: ViewModifier {
    let group: Int
    @Environment(\.pivotPlace) private var place
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View { content.offset(x: behind) }
    // Read from the pager's own place (never the scroll's geometry, which is at the target the moment the finger lifts: #44),
    // and only while a finger has the pivot or it is landing; at rest no line reads anything.
    private var behind: CGFloat {
        guard let p = place, !still, p.slot.moving, !p.motion.holds(slot: p.slot.index, width: p.width) else { return 0 }
        return CGFloat(PivotSlide.behind(group: group, distance: Double(CGFloat(p.slot.index) * p.width - p.motion.x), width: Double(p.width)))
    }
}
extension View {
    // This line is of the pivot's slide group `group` (1 to 3): in a pivot page coming in it starts behind and catches up.
    func pivotLine(_ group: Int) -> some View { modifier(PivotLine(group: group)) }
}

// The landing's haptic, alone in a view of its own, so a tick redraws nothing else.
struct PagerTick: View {
    let motion: PagerMotion
    var body: some View { Color.clear.frame(width: 0, height: 0).sensoryFeedback(.tick, trigger: motion.landed).accessibilityHidden(true) }
}

struct Pager: View {
    enum Look { case pivot }
    let look: Look
    var title: String? = nil
    // A page title over the names (WP7's PhoneTextTitle1Style, 72 px Light-ish on a 480 px screen), under the small
    // capitals: his name on Profile (Richard, 11-27: "profile should be like big text on top"; it had been squeezed in as
    // the first pivot name and cut to "objectivet"). Whole, stepped down to fit the page, never under the side strip.
    var hero: String? = nil
    let panels: [Panel]
    @Binding var page: Int
    let top: Int
    var accessory: AnyView? = nil
    // The accessory's height, said by who gives it (a row of 44 pt controls): the pages' top inset is known in the
    // first layout, never measured a frame late.
    var accessoryHeight: CGFloat = 44
    // Told which pages are about to be seen, as a finger takes the pivot (the one it has hold of and the two beside it) or a name is
    // tapped (every one on the way to it), before any of them moves.
    var held: (([Int]) -> Void)? = nil
    var locked = false
    @State private var motion: PagerMotion
    // Where the pager is, set by its exact offset (a slot's index times its width): asked for by a page's id, the
    // scroll landed a side bar's width out when the page's width changed under it (run 42, today folded).
    @State private var pos = ScrollPosition(edge: .leading)
    // A page's full width now, side bars included (it changes on a turn and at the fold, not as a side bar arrives).
    @State private var width: CGFloat = 0
    // Opened on a section other than the first (a widget's link, a build's pose): not settled, and nothing read from
    // where the scroll is, until it has really been put there.
    @State private var placed = false
    // The scroll's phase (kept in `motion`), so nothing moves the pager while his finger or a fling is on it.
    private var phase: ScrollPhase { motion.phase }
    // The page the pager set itself as it landed (not asked for from outside): no correction follows that change.
    @State private var selfPage: Int?
    // Tapping the name of the page he's on takes that page back to its top (Richard, 11-14: "tap again on the current place
    // returns to top like how other apple apps do it"; warden #48). WP7's pivot did nothing on that tap.
    @State private var toTop = 0
    // WP7's pivots are cyclic, built as a carousel: the page on show in slot 1, the one before it in slot 0 and the rest
    // after it in turn, so a swipe either way has a page to turn to. Once a swipe lands, the slots are dealt round so the
    // page landed on is in slot 1 again, unseen. The page landed on is the same view throughout: its rows, its scroll and
    // its figures stay as they were (gate on build 71: the wrap landed on a copy and was then put on the real page, built
    // afresh, which blanked, turned in again and re-counted). Two pages need a spare: the other page on both sides.
    struct Slot: Equatable { let page: Int; let key: Int }
    @State private var order: [Slot]
    @State private var spares = 100
    // The slots' views made so far (by key): the one it opens on at once, the others at rest from half a second in, one
    // at a time about 80 ms apart, nearest first, never mid-swipe (profile run 1: all built in one frame held the main
    // thread 2-3 s a few seconds after a hub opened).
    @State private var ready: Set<Int>
    @State private var opened = false
    // When it arrived: parts made more than a moment later never turn in (TurnstileIn).
    @State private var born = Date()
    @ScaledMetric(relativeTo: .largeTitle) private var k: CGFloat = 1
    // WP7's application title over the names: the hub's name in small capitals (or a title given).
    @Environment(\.hubName) private var hubName
    // The pushed page this pivot is on, if it is one: its sections keep their places under its name.
    @Environment(\.pageKeep) private var pageKeep
    @State private var rest = RestInsets("pivot")
    // Under a hero (his name, big, on Profile) no small capitals as well: one head, then the pivot (Richard 11-28: "profile
    // should be like big text on top"; run 157 early review: "PROFILE", "sam", then the pivot, three heads).
    private var caps: String? { hero != nil ? nil : (title ?? hubName) }
    // The application title's line and the gap under it.
    private var capsHeight: CGFloat { caps == nil ? 0 : ceil((WP.flat() ? 20 : WP.normal * 1.25) * min(max(k, 0.9), 1.3)) + 2 }

    init(_ look: Look, title: String? = nil, hero: String? = nil, page: Binding<Int>, top: Int, locked: Bool = false, accessory: AnyView? = nil, accessoryHeight: CGFloat = 44, held: (([Int]) -> Void)? = nil, panels: [Panel]) {
        self.look = look; self.title = title; self.hero = hero; self.panels = panels; _page = page; self.top = top
        self.accessory = accessory; self.accessoryHeight = accessoryHeight; self.held = held; self.locked = locked
        let start = panels.firstIndex { $0.id == page.wrappedValue } ?? 0
        let o = Self.arrange(start, panels.count)
        _order = State(initialValue: o)
        // Made as its hub is pushed, it opens with its names alone: the page it opens on is made once the turn has been handed
        // to the render server (TurnState.arriving) and fades in, so what the tap waits for is the hub's first frame and not
        // its lists (run 217, lfm-home-tap: "turn hub moves at 796 ms, cpu 653", all of it this page's build).
        _ready = State(initialValue: TurnState.shared.quietNow ? [o[Self.mid(panels.count)].key] : [])
        // Where it opens, known before the first frame, so the name lit and the page shown agree from the start (run 36:
        // "lately" opened with the names unlit over his page until the placing loop caught up).
        let m = PagerMotion(); m.f = CGFloat(start); m.basePage = start; m.mid = Self.mid(panels.count)
        _motion = State(initialValue: m)
    }

    private var n: Int { panels.count }
    private var cyclic: Bool { panels.count > 1 }
    private static func mid(_ n: Int) -> Int { n > 1 ? 1 : 0 }
    private var mid: Int { Self.mid(n) }
    // The slots for page c on show: c in slot 1, the page before it in slot 0, the rest after it.
    static func arrange(_ c: Int, _ n: Int) -> [Slot] {
        guard n > 1 else { return n == 1 ? [Slot(page: 0, key: 0)] : [] }
        if n == 2 { let o = 1 - c; return [Slot(page: o, key: 2), Slot(page: c, key: c), Slot(page: o, key: o)] }
        return (0..<n).map { j in let p = ((c - 1 + j) % n + n) % n; return Slot(page: p, key: p) }
    }
    // Dealt round after landing on slot r: the page there in slot 1, the same views kept (two pages: a new spare made for
    // the far side, offscreen).
    private func dealt(_ r: Int) -> [Slot] {
        guard cyclic, order.indices.contains(r), r != mid else { return order }
        if n == 2 {
            let o = order[1].page
            return r == 2 ? [order[1], order[2], Slot(page: o, key: spares)] : [Slot(page: o, key: spares), order[0], order[1]]
        }
        return Self.arrange(order[r].page, n)
    }
    private var index: Int { panels.firstIndex { $0.id == page } ?? 0 }
    private var slotCount: Int { order.count }

    var body: some View {
        // The bars are read out here, where the safe area still stands: the reader inside is laid out past it.
        GeometryReader { out in
        // The sides as at rest while a swipe moves the page (LFMTransit.swift, audit item 2).
        let read = rest.read(out), insets = read.insets
        // The window's foot below this page, covered explicitly: ignoring the safe area left pushed hubs ~17 pt short of
        // the bottom edge with their last row cut under a black band (run 61 gate).
        let foot = read.foot
        GeometryReader { g in
            let side = (leading: insets.leading, trailing: insets.trailing)
            let W = max(g.size.width, 1)
            // The pages take the whole width, under the Duo's side strip too (Richard, 12-08: "an entire section of the screen
            // that's just like almost inaccessible … everything's pushed like to accommodate it"); the strip keeps only the
            // top, where its clock and Back sit beside the names, which still end at its leading edge (11-27).
            // Sideways (W8) the strip is a narrow column beside wide pages: there they stay clear of it (Back over figures).
            // Every page runs under the side strip folded and upright, as home does (Richard 12-16, "Every page under strip"; 12-08:
        // "everything's pushed like to accommodate it"); rows at the top stay clear of its clock, Wi-Fi and Back (clearOfStrip,
        // HubTitle, the pivot names). Open flat and sideways (W8) the strip is a column beside two panes: pages stay clear.
        let under: CGFloat = W8.on ? 0 : side.trailing
            let pw = max(W - side.leading - side.trailing + under, 1)
            let namesW = max(W - side.leading - side.trailing, 1)
            let bars = (top: insets.top, bottom: max(insets.bottom, foot))
            let nameSize = PivotHeaders.size(panels.count, k, width: namesW)
            // WP7's top: the small capitals at the top margin (or on Back's row when the bar runs across the top), the
            // names right under them, nothing a bar's height lower (Richard, 2026-11-25: "artificially lowered").
            let tb = TopBar.caps(top: bars.top, height: capsHeight, pushed: true)
            let heroSize = hero.map { Self.heroFit($0, namesW, k) } ?? 0
            let heroH = hero == nil ? 0 : ceil(heroSize * 1.18)
            let heroTop = tb.below - ceil(heroSize * 0.14)
            let namesTop = (caps == nil ? tb.y : tb.below - ceil(nameSize * 0.12)) + heroH
            let namesHeight = ceil(nameSize * 1.25)
            let head = namesTop + namesHeight + (accessory == nil ? 0 : S.head + accessoryHeight)
            // Where the pages are cut: under the names' whole line (descenders included), or at a pinned row's foot. A hard
            // line, as WP7's pivot clips its items: no shade, no fade. It was 6 pt inside the names' frame, so a scrolled list
            // showed between "story"'s descenders ("2022" cut by the names; Richard's shot, 11-27).
            let line = zuneLine(nameSize)
            let namesFoot = namesTop + namesHeight / 2 + line / 2
            let cut = accessory == nil ? max(head, ceil(namesFoot) + 2) : head
            // Nothing drawn before the page has its width: a first pass at no width drew Charts' sub-row as a miniature at
            // the left for a quarter second (scroll-foot 9.85 s, audit item 12).
            if g.size.width < 50 { Color.clear } else {
            ZStack(alignment: .topLeading) {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(order, id: \.key) { slot in
                            Group {
                                if ready.contains(slot.key) || n == 1, panels.indices.contains(slot.page) {
                                    panel(panels[slot.page], head, cut, bars.bottom, pw, side)
                                        .environment(\.pivotPlace, PivotPlace(motion: motion, slot: motion.place(slot.key, at: order.firstIndex(of: slot) ?? 0), width: W))
                                        // WinJS's fade for what comes after its page (167 ms, a straight line); the other pages
                                        // are made off the screen, where it shows nothing.
                                        .transition(.opacity.animation(.linear(duration: W8.fadeIn)))
                                } else { Color.clear }
                            }
                            .environment(\.turnstileUntil, born.addingTimeInterval(1.2))
                            .frame(width: W)
                        }
                    }
                    .scrollTargetLayout()
                    .background(alignment: .topLeading) { FastSettle(lander: motion.lander, pivot: true) }
                }
                .scrollTargetBehavior(WPPaging(width: W, count: slotCount, motion: motion))
                .scrollPosition($pos)
                .defaultScrollAnchor(UnitPoint(x: slotCount > 1 ? CGFloat(mid) / CGFloat(slotCount - 1) : 0, y: 0))
                .scrollIndicators(.hidden)
                .scrollDisabled(locked)
                .onScrollGeometryChange(for: CGSize.self) { CGSize(width: $0.contentOffset.x, height: $0.containerSize.width) } action: { _, v in
                    // A landing's own report (its target, at once): the names are already animating there.
                    if motion.landing { return }
                    // Before the carousel is put on its middle slot (place()), the scroll reports offset 0, which the names
                    // read as the page before: Charts opened on "all time week month" with "all time" lit and snapped to
                    // "week" 0.25 s later (scroll-foot 9.85-10.35 s, audit item 12). Only a finger moves them before that.
                    if !placed, motion.phase == .idle { return }
                    motion.x = v.width
                    motion.sample(v.width)
                    motion.f = CGFloat(motion.basePage) + v.width / max(v.height, 1) - CGFloat(motion.mid)
                    PagerMotion.moves += 1
                }
                // A finger let go: the paging chose a slot (WPPaging) and stopped the scroll; the lander takes it there in
                // 0.35 s and the tick plays as it starts. The page is said once it rests, so nothing is worked out again in
                // the landing's frames (§26: nothing heavy in a landing).
                .onScrollPhaseChange { old, new in
                    #if canImport(UIKit)
                    HitchLog.shared.note("phase pager \(old) > \(new) x \(Int(motion.x))")
                    #endif
                    PagerSwipe.moving = new != .idle
                    motion.phase = new
                    if new == .interacting, old != .interacting { motion.began(width: W); shows((motion.heldSlot - 1)...(motion.heldSlot + 1)) }
                    if new == .interacting { motion.lander.stop(); if !placed { placed = true } }
                    guard new == .idle, placed else { return }
                    if let t = motion.target {
                        motion.target = nil
                        arrive(max(0, min(slotCount - 1, t)), W)
                    } else if !motion.lander.active {
                        settle(W)
                    }
                }
                .task { await place() }
                // The page it opens on, held back while its hub was pushed (init): made as the turn-in begins, or at rest.
                .onChange(of: TurnState.shared.arriving || TurnState.shared.quiet, initial: true) { _, go in
                    if go, order.indices.contains(mid), !ready.contains(order[mid].key) { ready.insert(order[mid].key) }
                }
                // The other slots' views, at rest, nearest first; again whenever the slots are dealt round (a new spare).
                .task(id: order.map(\.key)) {
                    try? await Task.sleep(nanoseconds: opened ? 150_000_000 : 500_000_000)
                    opened = true
                    let missing = order.indices.filter { !ready.contains(order[$0].key) }.sorted { abs($0 - mid) < abs($1 - mid) }
                    for s in missing where !Task.isCancelled {
                        // Never round again once the hub has gone: a cancelled sleep throws at once.
                        // (Nor under a page he is scrolling: a page made then was the late frame in the middle of the scroll.)
                        while (phase != .idle || motion.lander.active || !TurnState.shared.quiet || UnderTurn.shared.settling || Store.shared.scrolling), !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
                        guard !Task.isCancelled, order.indices.contains(s) else { return }
                        ready.insert(order[s].key)
                        try? await Task.sleep(nanoseconds: 80_000_000)
                    }
                    let keys = Set(order.map(\.key))
                    if !ready.isSubset(of: keys) { ready.formIntersection(keys) }
                }
                // The page's width changed under it (a turn, the fold): put back on its slot's edge, at rest only.
                .onChange(of: W, initial: true) { _, w in
                    width = w
                    guard placed else { return }
                    let p = page
                    Task { @MainActor in
                        for _ in 0..<4 {
                            guard phase == .idle, !motion.lander.active, page == p else { return }
                            var t = Transaction(); t.disablesAnimations = true
                            withTransaction(t) { pos.scrollTo(x: CGFloat(mid) * w) }
                            try? await Task.sleep(nanoseconds: 80_000_000)
                        }
                    }
                }
                // Asked to move from outside (a stretch chosen, a link): turned to as a name tapped is.
                .onChange(of: page) { _, p in
                    if p == selfPage { selfPage = nil; return }
                    guard let i = panels.firstIndex(where: { $0.id == p }) else { return }
                    turn(to: i, W)
                }
                // The system's Back swipe starts at the left edge of a pushed page: a strip there the pages never take.
                Color.clear.contentShape(Rectangle())
                    .frame(width: side.leading + 24)
                    .frame(maxHeight: .infinity)
                    .padding(.top, cut)
                    .accessibilityHidden(true)
                if let caps {
                    AppTitle(text: caps)
                        .contentShape(Rectangle()).onTapGesture { toTop &+= 1 }
                        .frame(height: capsHeight, alignment: .center)
                        .padding(.leading, side.leading + tb.lead)
                        .offset(y: tb.y)
                        .turnstile(0)
                }
                if let hero {
                    Text(hero.lowercased())
                        .font(.zuneLower(size: heroSize)).tracking(-1.2)
                        .foregroundStyle(.white)
                        .lineLimit(1).fixedSize()
                        .padding(.leading, side.leading + S.margin - 3)
                        .contentShape(Rectangle()).onTapGesture { toTop &+= 1 }
                        .offset(y: heroTop)
                        .turnstile(0)
                        .accessibilityAddTraits(.isHeader)
                }
                VStack(alignment: .leading, spacing: 0) {
                    PivotHeaders(names: panels.map(\.header), motion: motion, pw: namesW, lead: side.leading, size: nameSize,
                                 current: index, beside: side.trailing > 0) { i in
                        if i == index { toTop &+= 1 } else { go(i, W) }
                    }
                        .frame(height: namesHeight)
                        .turnstile(0)
                    if let accessory { accessory.frame(height: accessoryHeight).padding(.top, S.head).padding(.trailing, side.trailing > 0 && !W8.on ? 8 : 0).turnstile(1) }
                }
                .frame(width: namesW, alignment: .leading)
                .clipped()
                .padding(.leading, side.leading)
                .offset(y: namesTop)
            }
            .frame(width: W, alignment: .topLeading)
            }
        }
        .ignoresSafeArea(.container, edges: [.top, .horizontal])
        .padding(.bottom, -foot)
        }
        .watched(rest)
        .background { PagerTick(motion: motion) }
        // The hub asked again: back to the first section.
        .onChange(of: top) { _, _ in
            if !panels.isEmpty, index != 0 { turn(to: 0, width) }
        }
    }

    // A name tapped: WP7 turns forward to it, round past the end if that's the way it lies (the page before the one on
    // show is turned back to, one page).
    private func go(_ i: Int, _ W: CGFloat) { turn(to: i, W) }
    private func turn(to i: Int, _ W: CGFloat) {
        guard W > 1, panels.indices.contains(i), order.indices.contains(mid), order[mid].page != i else { return }
        let target: Int
        if let s = order.indices.first(where: { $0 > mid && order[$0].page == i }) { target = s }
        else if let s = order.indices.first(where: { order[$0].page == i }) { target = s }
        else { return }
        motion.lander.stop()
        motion.holdHere(mid)
        shows(min(mid, target)...max(mid, target))
        arrive(target, W)
    }

    // To slot s: the tick if it's another page, the 0.35 s landing, then rest.
    private func arrive(_ s: Int, _ W: CGFloat) {
        let p = order.indices.contains(s) ? order[s].page : index
        if p != index, placed { motion.ticked = p; motion.landed += 1 }
        let x = CGFloat(s) * W
        prime(W)
        let v = motion.releaseVelocity; motion.releaseVelocity = nil
        motion.track(true, to: s)
        if !motion.lander.land(to: x, velocity: v, done: { settle(W) }) {
            withAnimation(Z.easeOut(PageLander.duration)) { pos.scrollTo(x: x) } completion: { settle(W) }
        }
    }

    private func shows(_ slots: ClosedRange<Int>) { held?(slots.filter { order.indices.contains($0) }.map { panels[order[$0].page].id }) }

    // How the names read an offset, for a landing told only its target.
    private func prime(_ W: CGFloat) {
        let m = motion
        m.fAt = { [weak m] x in guard let m else { return 0 }; return CGFloat(m.basePage) + x / max(W, 1) - CGFloat(m.mid) }
    }

    // At rest: off a slot's edge (a drag let go with nothing chosen), landed first; on a slot, the swipe logged, the slots
    // dealt round so the page is in slot 1 again (unseen: the same view, moved with the scroll), and the page said.
    private func settle(_ W: CGFloat) {
        guard W > 1, !order.isEmpty else { return }
        let x = motion.offset
        let r = max(0, min(slotCount - 1, Int((x / W).rounded())))
        if abs(x - CGFloat(r) * W) > 1, placed {
            prime(W)
            if motion.lander.land(to: CGFloat(r) * W, done: { settle(W) }) { return }
        }
        motion.rested(w: W, slots: slotCount)
        let p = order[r].page
        if cyclic, r != mid {
            let next = dealt(r)
            if n == 2 { spares += 1 }
            motion.basePage = next[mid].page
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) {
                order = next
                motion.deal(next.map(\.key))
                pos.scrollTo(x: CGFloat(mid) * W)
            }
            // And on the scroll itself in this same turn, so the frame that shows the slots dealt round shows them at
            // their new place too (never a frame of the page beside it).
            motion.lander.jump(to: CGFloat(mid) * W)
            motion.x = CGFloat(mid) * W; motion.f = CGFloat(p)
        }
        land(p)
    }

    // Each section scrolls on its own, starting under the names and cut at the line under them.
    private func panel(_ p: Panel, _ head: CGFloat, _ cut: CGFloat, _ foot: CGFloat, _ pw: CGFloat, _ side: (leading: CGFloat, trailing: CGFloat)) -> some View {
        PagerPage(p: p, head: head, cut: cut, foot: foot, pw: pw, lead: side.leading, trail: side.trailing,
                  keep: ScrollRule.section(push: pageKeep, name: caps ?? hero ?? "pager", header: p.header), up: top &+ toTop, page: $page).equatable()
    }

    // Pinned to its page for its first three seconds, until his first touch (a pushed pivot is laid out more than once).
    private func place() async {
        var settledOnce = false
        for k in 0..<12 {
            if phase != .idle { break }
            if motion.lander.active { break }
            if width > 1 {
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { pos.scrollTo(x: CGFloat(mid) * width) }
                motion.x = CGFloat(mid) * width; motion.f = CGFloat(order.indices.contains(mid) ? order[mid].page : 0)
                settledOnce = true
            }
            if k == 1, settledOnce { placed = true }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        placed = true
    }

    private func land(_ i: Int) {
        guard placed || phase != .idle else { return }
        placed = true
        let id = panels[max(0, min(panels.count - 1, i))].id
        if id != page { selfPage = id; page = id; if motion.ticked != i { motion.landed += 1 } }
        motion.ticked = nil
    }
}

// One page of a pivot: its own scroll under the names. Worked out again only when its place changes or its panel does; a page that says it
// is the same (Panel.same) sits out what happens round it, as when the pivot lands on another.
private struct PagerPage: View, Equatable {
    let p: Panel
    let head: CGFloat, cut: CGFloat, foot: CGFloat, pw: CGFloat, lead: CGFloat, trail: CGFloat
    let keep: String?
    // One more for each time the page on show is asked back to its top.
    let up: Int
    @Binding var page: Int
    @Environment(\.paneLayout) private var paned
    nonisolated static func == (a: PagerPage, b: PagerPage) -> Bool {
        a.p.same != nil && a.p.same == b.p.same && a.p.id == b.p.id && a.p.header == b.p.header && a.head == b.head && a.cut == b.cut && a.foot == b.foot
            && a.pw == b.pw && a.lead == b.lead && a.trail == b.trail && a.keep == b.keep && a.up == b.up
    }
    var body: some View {
        // Every page runs under the side strip folded and upright, as home does (Richard 12-16, "Every page under strip"; 12-08:
        // "everything's pushed like to accommodate it"); rows at the top stay clear of its clock, Wi-Fi and Back (clearOfStrip,
        // HubTitle, the pivot names). Open flat and sideways (W8) the strip is a column beside two panes: pages stay clear.
        let under: CGFloat = W8.on ? 0 : trail
        // The list is cut a few points under the names (or the row pinned under them), with clear ground between: cut at
        // their very foot, a scrolled row's letters were sliced right against the names' own (12-24, run 222's films:
        // "745" halved under "artists albums songs"). At rest nothing moves: the page's own top margin gives the points back.
        // Six points still read as sliced by the names (run 229, friends and now-album: "Amber Atlas" halved right under
        // "album"): most of the margin is kept clear now, so what passes is cut in open ground.
        let gap: CGFloat = W8.on ? 10 : 15
        return ScrollViewReader { proxy in
            WPScroll(keep: keep) {
                Color.clear.frame(height: 0).id("top")
                AfterTitle { p.content }
                    // WP's PivotItem stands 28 px under the names (WP.pivotTop, 22 pt): at 12 pt a list began almost against
                    // their descenders (Richard, 12-23: "not enough space … too SQUISHED").
                    .padding(.top, max(0, (WP.flat() ? S.head : WP.pivotTop) - gap))
                    .padding(.bottom, S.section)
                    .overlay(alignment: .bottom) { Color.clear.frame(height: 1).id("foot") }
                    .frame(width: pw, alignment: .topLeading)
                    .padding(.leading, lead)
                    // Held to the scroll's leading edge: narrower than the scroll by the strip's width folded, the content
                    // was centred in it, half the strip (42 pt) right of the names (fidelity-audit-1214 F1, run 144 still).
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .contentMargins(.top, max(0, head - cut), for: .scrollContent)
            .padding(.top, cut + gap)
            .contentMargins(.bottom, foot, for: .scrollContent)
            // A scroll bar only at a real edge of the screen (Richard, 11-26 on build 81 open flat: "the way this scroll bar
            // is placed is retarded"): a pane's edge is the seam, so open flat none.
            // Folded the side strip owns the right edge: a bar there ran down beside the clock (his song page, 11-27).
            .scrollIndicators(paned || trail > 0 ? .hidden : .automatic)
            .turnstile(0)
            .environment(\.pageWidth, pw)
            .environment(\.pageBleed, EdgeInsets(top: 0, leading: lead, bottom: 0, trailing: trail - under))
            .environment(\.stripInset, under)
            .onScrollPhaseChange { _, new in Store.shared.scrolling = new != .idle }
            .onChange(of: up) { _, _ in if page == p.id { withAnimation(Ease.scroll) { proxy.scrollTo("top", anchor: .top) } } }
            // The page's own title in a section (a HubTitle) takes this section to its top, as Page's does.
            .environment(\.pageToTop, { withAnimation(Ease.scroll) { proxy.scrollTo("top", anchor: .top) } })
            .task {
                guard let a = Pose.anchor, page == p.id else { return }
                // The ask box is the last thing on a page built as it is reached: down to the foot first, a stretch at a time, so
                // it is there to scroll to (folded, the longest, once was not enough and no picture had reached it). Never under
                // the keyboard.
                for i in 0..<(a == "ask" ? 7 : 3) {
                    try? await Task.sleep(nanoseconds: a == "ask" && i > 0 ? 700_000_000 : 2_000_000_000)
                    if a == "ask" { if AskKeyboard.shared.up { return }; if i < 6 { proxy.scrollTo("foot", anchor: .bottom) } }
                    if a != "ask" || i == 0 || i == 6 { proxy.scrollTo(a, anchor: .top) }
                }
            }
        }
    }
}

// A pivot's names across the top, WP7's way: the current name at the left margin in full white, the others after it in
// turn, dimmed, running off the right edge, the ones before it wrapped round to the end. They travel with the page: as the
// page moves a page's width the row moves the current name's width, so the next name slides into the margin as its
// page arrives and the one leaving slides off the left edge (and comes round again at the end). Every name is a button.
private struct PivotHeaders: View {
    let names: [String]
    let motion: PagerMotion
    let pw: CGFloat
    let lead: CGFloat
    let size: CGFloat
    let current: Int
    // The side strip beside the names' row (folded): its Back and Wi-Fi rings stand ~7 pt out past its edge.
    var beside: Bool = false
    let choose: (Int) -> Void
    static let gap: CGFloat = 22
    // WinJS Pivot.js: every header slides at once, 250 ms, ease-out.
    static let slide = Animation.timingCurve(0, 0, 0.58, 1, duration: 0.25)
    // WP7's pivot names: 64 px Semilight on a 480 px screen (recalled), here 58 pt for four or fewer; past four (WP7's
    // limit) a step smaller.
    // WP's pivot header runs off the edge with the current name and one or two more, never a row of tabs
    // (fable-audit-1209 fix 12): 64 pt upright whatever the count, 58 folded.
    // One size, WP's 64 px header (62 pt on the folded 466 pt screen), never grown by Dynamic Type: WP's chrome didn't
    // scale (fidelity-audit-1214 F6).
    // In Windows Phone's physical size since 12-23 (WP.title1, 72 px = 58 pt, the same in every posture): 62 and 64 pt read
    // a pixel as a point, larger than any Windows Phone drew them ("elements r too big").
    static func size(_ count: Int, _ k: CGFloat, width: CGFloat = 0) -> CGFloat { WP.flat() ? (width > 560 ? 64 : 62) : WP.title1 }
    var body: some View {
        let n = names.count
        let f = n > 1 ? motion.f : 0
        // Held through a landing: the row slides to the next name rather than being laid out again round it.
        let base = motion.heldBase ?? Int(f.rounded(.down)), frac = max(0, min(1, f - CGFloat(base)))
        let widths = Self.widths(names, size)
        let first = n > 0 ? ((base % n) + n) % n : 0
        let shift = n > 1 ? frac * (widths[first] + Self.gap) : 0
        // Each name keyed by which name it is, not by its place in the row: keyed by place, crossing the middle of a drag
        // gave every place a new word, and all of them were laid out and drawn again at 58 pt in that one frame (his phone,
        // build 85: 55-62 ms stalls in a charts swipe). Now the words keep their drawing and only move.
        let slots = (0..<(n > 1 ? n + 1 : n)).map { j in (j: j, i: ((base + j) % n + n) % n, key: j == n ? -1 : ((base + j) % n + n) % n) }
        // How much of each name shows before the row's right edge: a name with less than a letter there isn't drawn (a stroke of
        // it stood alone after "dec 1 - dec 12" and "artists albums" folded, 12-24), coming in as it moves into view.
        let edge = pw + lead - (beside ? ClearOfStrip.backOverhang : 0)
        let shows: (Int) -> CGFloat = { j in
            var x = lead + S.margin - 3 - shift
            for s in slots where s.j < j { x += widths[s.i] + Self.gap }
            return PivotRule.shown(edge - (beside ? TitleEdge.fade / 2 : 0) - x)
        }
        HStack(alignment: .firstTextBaseline, spacing: Self.gap) {
            ForEach(slots, id: \.key) { slot in
                let j = slot.j, i = slot.i
                let near = max(0, 1 - abs(CGFloat(j) - frac))
                // The name that leaves at the left comes round again at the end as it goes.
                let again: CGFloat = j == n ? frac : 1
                Button { choose(i) } label: {
                    Text(names[i]).font(.zuneLower(size: size)).tracking(-1).fixedSize()
                        .foregroundStyle(.white)
                        .opacity((0.4 + 0.6 * near) * again * (j == 0 ? 1 : shows(j)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHidden(j == n)
                .accessibilityAddTraits(i == current && j < n ? [.isSelected, .isHeader] : [])
            }
        }
        .fixedSize()
        .padding(.leading, lead + S.margin - 3)
        .offset(x: -shift)
        // From the screen's left edge to the page's right edge: names leave off the left edge and run off the right.
        .frame(width: pw + lead, alignment: .leading)
        .clipped()
        // Beside the strip the row ends ClearOfStrip's 16 pt short of it, in the middle of the screen: a hard cut there left a
        // letter sliced through against bare ground, which Windows Phone, whose row ran off the glass itself, never showed. It
        // goes out over its last 20 pt as a hub's title does (TitleEdge), still clear of Back's and Wi-Fi's rings.
        .mask {
            HStack(spacing: 0) {
                Rectangle()
                if beside {
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: TitleEdge.fade)
                    Color.clear.frame(width: ClearOfStrip.backOverhang)
                }
            }
        }
        .padding(.leading, -lead)
    }
    // Each name's width, measured once per set of names and size, never in a frame of a swipe.
    @MainActor private static var kept: [String: [CGFloat]] = [:]
    @MainActor static func widths(_ names: [String], _ size: CGFloat) -> [CGFloat] {
        let key = "\(size)|" + names.joined(separator: "\u{1}")
        if let hit = kept[key] { return hit }
        let out = names.map { textWidth($0, size: size, tracking: -1, weight: -0.4, face: Z.lower()) }
        kept[key] = out
        return out
    }
}

extension Pager {
    // WP7's page title, 72 px of a 480 px screen and a step over the pivot's 64 px names (run 86 drew it at 47 pt under
    // 58 pt names, the order upside down), stepped down until the whole of it fits the page (margins both sides).
    @MainActor static func heroFit(_ text: String, _ pw: CGFloat, _ k: CGFloat) -> CGFloat {
        // One size, the names' own (PhoneTextTitle1Style, WP.title1): it grew with the page's width to 84 pt upright over
        // 64 pt names, two giant lines before the first row (Richard, 12-23: "elements r too big … not enough space").
        let want = (WP.flat() ? min(84, max(64, pw * 0.2)) : WP.title1) * min(max(k, 0.9), 1.2)
        let room = pw - S.margin * 2
        let w = textWidth(text.lowercased(), size: want, tracking: -1.2, weight: -0.4, face: Z.lower())
        return w > room && w > 0 ? max(26, floor(want * room / w)) : want
    }
}

// The height of a line of the panorama/pivot face at a size (ascender to descender), measured once per size: what a
// SwiftUI Text of it takes, so a clip can sit under its descenders.
@MainActor private var zuneLines: [CGFloat: CGFloat] = [:]
@MainActor func zuneLine(_ size: CGFloat) -> CGFloat {
    if let k = zuneLines[size] { return k }
    #if canImport(UIKit)
    let f = UIFont(name: Z.lower(), size: size) ?? Z.uiFont(size, weight: -0.4)
    let v = ceil(f.ascender - f.descender)
    #else
    let v = ceil(size * 1.33)
    #endif
    zuneLines[size] = v
    return v
}
