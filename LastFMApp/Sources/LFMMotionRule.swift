import Foundation

// The figures of the motions taken from Microsoft's own code, and the small rules that time them, apart from any drawing:
// Foundation only, so ci/lfm-rules-test.sh tests them. Sources (animation-sources.md): WJ is WinJS 3.0 (github.com/winjs/winjs,
// release/3.0.0, src/js/WinJS/Animations.js and Controls/SemanticZoom.js), the library Windows 8.1's and Windows Phone 8.1's own
// apps ran on; TK7 the Silverlight toolkit for Windows Phone 7 (Themes/Generic.xaml). A figure with no source says so.

// A timing curve as CSS and WinJS write one: cubic-bezier(x1, y1, x2, y2). y may leave 0...1 (a curve that overshoots, or
// one that starts by going back); x may not.
struct Bezier: Equatable, Sendable {
    let x1, y1, x2, y2: Double
    init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) { self.x1 = x1; self.y1 = y1; self.x2 = x2; self.y2 = y2 }
    private static func cubic(_ a: Double, _ b: Double, _ s: Double) -> Double { let r = 1 - s; return 3 * r * r * s * a + 3 * r * s * s * b + s * s * s }
    // How far along the motion is when `t` of its time has gone (0...1).
    func at(_ t: Double) -> Double {
        if t <= 0 { return 0 }
        if t >= 1 { return 1 }
        var lo = 0.0, hi = 1.0
        for _ in 0..<48 {
            let mid = (lo + hi) / 2
            if Self.cubic(x1, x2, mid) < t { lo = mid } else { hi = mid }
        }
        return Self.cubic(y1, y2, (lo + hi) / 2)
    }
    // Windows 8's one curve (WJ: "cubic-bezier(0.1, 0.9, 0.2, 1)"), CSS's ease-in-out, and a straight line.
    static let w8 = Bezier(0.1, 0.9, 0.2, 1)
    static let easeInOut = Bezier(0.42, 0, 0.58, 1)
    static let linear = Bezier(0, 0, 1, 1)
    // WJ's two opacity curves, each all but a step: seen from the first moment, and seen until the last.
    static let snapIn = Bezier(0, 2, 0, 2)
    static let snapOut = Bezier(1, -0.42, 0.995, -0.425)
}

// Continuum, folded and upright: a row tapped, and the page of what it names (animation-sources A12, A13; WJ
// continuumForwardOut and continuumForwardIn, read again 12-23).
//
// Out: the page he tapped grows to 1.1 in 120 ms and is gone; the tapped name alone, about its left foot, tips back to 80
// degrees, grows to 1.5 and drops, in 152 ms; both on cubic-bezier(0.3825, 0.0025, 0.8775, -0.1075), both seen until their
// last moment (snap-out). In, 350 ms each and together: the page from half its size on cubic-bezier(0.33, 0.18, 0.11, 1);
// the title's place from 225 px below on cubic-bezier(0.24, 1.15, 0.11, 1.1575), which carries it a little past and back
// (where Back stands over it, no further than the room under Back: see held);
// the title's letters, about their left middle, from 80 degrees and 1.5 to flat on cubic-bezier(0, 0.62, 0.8225, 0.9625);
// all seen from their first moment (snap-in).
//
// WinJS writes the name's leaving as "rotateX(80deg) scale(1.5, 1.5) translate(0px, 150px)" with no perspective: the drop is
// made inside the tip and the growth, so on the glass the name sinks 150 px x 1.5 x cos 80 at the end, most (about 79 px
// of a 400 px screen) on the way, and its height closes to cos 80 of itself. `Pose` is that, worked out for the glass.
enum Continuum {
    static let pageOut = 0.120, nameOut = 0.152, inTime = 0.350
    static let pageGrows = 1.1, pageFrom = 0.5
    static let tip = 80.0, grown = 1.5
    static let drop = 150.0, rise = 225.0
    // The width the source's px are of. Not 480: that is Windows Phone Silverlight's screen ("all phone screens are exactly
    // 480 view pixels wide"), and WinJS is a Windows Runtime library, whose px on a phone are view pixels of a narrower
    // screen: "384 is not only a common size, it's also the smallest view pixel width. 386 and 400 are common sizes ...
    // multiply any dimension from the Windows Phone Silverlight app markup by 0.8" (Microsoft, "Porting Windows Phone
    // Silverlight XAML and UI to Windows Runtime 8", View pixels and scaling to pixel density; read 12-23). 400 is the
    // 480 x 800 phone at its scale of 1.2 and the 720p phone at 1.8; a 768 x 1280 phone is 384.
    static let screen = 400.0
    static let outCurve = Bezier(0.3825, 0.0025, 0.8775, -0.1075)
    static let pageCurve = Bezier(0.33, 0.18, 0.11, 1)
    static let placeCurve = Bezier(0.24, 1.15, 0.11, 1.1575)
    static let lettersCurve = Bezier(0, 0.62, 0.8225, 0.9625)

    // A name on the glass: its width and height against rest, and how far below its place it stands (points).
    struct Pose: Equatable { var sx: Double, sy: Double, dy: Double }
    private static func cosd(_ d: Double) -> Double { cos(d * .pi / 180) }

    // The tapped name `t` seconds after it began to leave, on a screen `width` points wide.
    static func leaving(_ t: Double, width: Double) -> Pose {
        let p = outCurve.at(t / nameOut)
        let s = 1 + (grown - 1) * p, c = cosd(tip * p)
        return Pose(sx: s, sy: s * c, dy: drop * width / screen * p * s * c)
    }
    // The title `t` seconds after it began to come.
    // `held`: the rise past its place kept under this many points (none: the source's, whole). It starts past at the source's
    // own speed and is eased off as it nears the limit, so the way it lands is the same, only lower.
    static func coming(_ t: Double, width: Double, held: Double = .infinity) -> Pose {
        let p = lettersCurve.at(t / inTime), place = placeCurve.at(t / inTime)
        let s = grown + (1 - grown) * p
        var dy = rise * width / screen * (1 - place)
        if dy < 0, held.isFinite { dy = held > 0 ? -held * (1 - exp(dy / held)) : 0 }
        return Pose(sx: s, sy: s * cosd(tip * (1 - p)), dy: dy)
    }
    // How far the tops of the title's letters go over where they come to rest; `reach`: from the title's middle to those tops.
    static func past(width: Double, reach: Double, held: Double = .infinity) -> Double {
        stride(from: 0.0, through: inTime, by: 1.0 / 240).map { let p = coming($0, width: width, held: held); return (p.sy - 1) * reach - p.dy }.max() ?? 0
    }
    // What to hold the rise to where only `room` points are free over the letters (upright Back stands there: whole, the title went
    // up over the button and came down again, run 267, tap-twice-portrait 39.70 to 39.90). Room enough: not held at all.
    static func held(room: Double?, width: Double, reach: Double) -> Double {
        guard let room, past(width: width, reach: reach) > room else { return .infinity }
        var lo = 0.0, hi = 4 * width
        for _ in 0..<16 { let m = (lo + hi) / 2; if past(width: width, reach: reach, held: m) <= room { lo = m } else { hi = m } }
        return lo
    }
    // The page he tapped, and the page that comes: their size against rest.
    static func pageLeaving(_ t: Double) -> Double { 1 + (pageGrows - 1) * outCurve.at(t / pageOut) }
    static func pageComing(_ t: Double) -> Double { pageFrom + (1 - pageFrom) * pageCurve.at(t / inTime) }

    // Which drawing of the name is on the glass `t` seconds after the tap's motion began: the row's own until it has left,
    // the title from that same moment on. Richard's words win over the source's last 6 ms here (what both reviewers of
    // the 12-23 films liked, to be kept: "never two names at once, never an empty frame"): WinJS's snap-out lets the
    // leaving name thin over its last 4 % and its snap-in takes 2 ms to fill; here each is whole or not there, and one
    // takes the other's place in one frame.
    enum Name: Equatable { case row, title }
    static func name(at t: Double) -> Name { t < nameOut ? .row : .title }

    // One tap's times, from when its motion begins. The name and the page he tapped leave at once and the title follows the
    // name without a gap, whatever the new page is doing: WinJS waits for nothing because its page is there; ours is still
    // being built, and a tap that waited for it stood 0.5 to 0.9 s (run 185), which he will not have ("it's just not fast
    // enough"). So the page comes with the title when it is built by then, and by itself, the same 350 ms from half its
    // size, when it is not (no source for a late page: WinJS has none). The page's own title takes over from the flown one
    // only when both have come to rest.
    struct Plan: Equatable {
        let titleAt: Double, pageAt: Double, landsAt: Double
        var together: Bool { pageAt == titleAt }
    }
    static func plan(pageReady: Double) -> Plan {
        let title = nameOut, page = max(title, pageReady)
        return Plan(titleAt: title, pageAt: page, landsAt: max(title, page) + inTime)
    }

    // Back from such a page (WJ continuumBackwardOut and continuumBackwardIn, read 12-23). The page he leaves shrinks to half
    // in 167 ms on the out curve, seen until its last moment; then the page he comes back to, from 1.25 to its size in
    // 200 ms on the page's curve, and on it the row he had tapped, about its left middle, from tipped back 80 degrees and
    // 100 px above its place ("rotateX(80deg) translate(0px, -100px)", no growth this way) to flat in 250 ms on
    // cubic-bezier(0.2975, 0.7325, 0.4725, 0.99); both seen from their first moment. WinJS runs the exit and then the
    // entrance, so the page he comes back to begins when the other is gone.
    static let backOut = 0.167, backIn = 0.200, backNameIn = 0.250
    static let backTo = 0.5, backFrom = 1.25, backLift = 100.0
    static let backNameCurve = Bezier(0.2975, 0.7325, 0.4725, 0.99)
    static func backLeaving(_ t: Double) -> Double { 1 + (backTo - 1) * outCurve.at(t / backOut) }
    static func backComing(_ t: Double) -> Double { backFrom + (1 - backFrom) * pageCurve.at(t / backIn) }
    // The row's name `t` seconds after its page began to come back: the lift is made inside the tip, as the drop is.
    static func backName(_ t: Double, width: Double) -> Pose {
        let p = backNameCurve.at(t / backNameIn), c = cosd(tip * (1 - p))
        return Pose(sx: 1, sy: c, dy: -backLift * width / screen * (1 - p) * c)
    }
    // Back's times from the press: the page he comes back to begins when the one he leaves is gone, or when it is drawn
    // if that is later; all is at rest when the row's name is.
    struct BackPlan: Equatable { let pageAt: Double, restAt: Double }
    static func backPlan(pageReady: Double) -> BackPlan {
        let at = max(backOut, pageReady)
        return BackPlan(pageAt: at, restAt: at + max(backIn, backNameIn))
    }

    // How many looks a second a motion is handed to the render server at: each keyframe is the pose worked out above, so
    // nothing depends on how Core Animation reads a curve that leaves 0...1.
    static let rate = 120.0
    static func steps(_ time: Double) -> Int { max(2, Int((time * rate - 1e-6).rounded(.up))) }
}

// The pivot's lines (animation-sources A30; WJ slideLeftIn / slideRightIn through animStaggeredSlide, horizontalOffset 200):
// a page comes from one screen's width away and inside it up to three groups of lines start 200, 400 and 600 px further and
// catch up as it lands. WinJS starts them when the page turns; here the page is under the finger all the way, so "further"
// is by how far the page still has to go: a group is 200 px of the source's 400 (Continuum.screen) behind for a page a
// whole width away, and in step with it at rest. A30 is the one used; A31 (the WP8 toolkit's SlideInEffect, 50 px a line) is not.
enum PivotSlide {
    static let step = 200.0, groups = 3
    // How far behind its page a line of `group` (1...3; 0 rides with the page) stands, the page `distance` points from rest
    // (negative: to the left) in a pager `width` wide.
    static func behind(group: Int, distance: Double, width: Double) -> Double {
        guard group > 0, width > 0 else { return 0 }
        let d = max(-width, min(width, distance))
        return Double(min(group, groups)) * step / Continuum.screen * d
    }
}

// Windows 8.1's side panel (animation-sources B15; WJ showPanel / hidePanel): from 364 px to the right of its place, 550 ms
// on Windows 8's curve, and out the same way.
enum SidePanel {
    static let offset = 364.0, time = 0.550
    // The narrow settings pane of Windows 8.1 (346 px wide: Microsoft's guidelines for app settings, not in WinJS's file).
    static let width = 346.0
    static func x(_ t: Double, showing: Bool) -> Double {
        let p = Bezier.w8.at(t / time)
        return offset * (showing ? 1 - p : p)
    }
}

// A row joining a list, and one leaving it (animation-sources D8, D9, D10; WJ AddToListAnimation, DeleteFromListAnimation,
// AddToSearchListAnimation, DeleteFromSearchListAnimation). Windows 8.1's, so open flat they are the platform's; folded and
// upright no source has a "new row" motion for Windows Phone, and these are borrowed and say so where they are used.
enum ListMotion {
    // A row added: from 0.85 of its size on Windows 8's curve, faded in on a straight line, 120 ms; after 240 ms if rows had
    // to move out of its way, which they do in 400 ms on Windows 8's curve.
    static let grows = 0.85, addTime = 0.120, addWait = 0.240
    // A row removed: to 0.85 on cubic-bezier(0.11, 0.5, 0.24, 0.96), faded out on a straight line, 120 ms; the rest close up
    // in 400 ms on Windows 8's curve, 60 ms after it begins.
    static let removeTime = 0.120, removeCurve = Bezier(0.11, 0.5, 0.24, 0.96)
    static let moveTime = 0.400, moveWait = 0.060
    // Search results: in over 117 ms (after 240 ms if others move), out over 93 ms, straight lines, no scale.
    static let foundTime = 0.117, lostTime = 0.093
    static func addDelay(othersMove: Bool) -> Double { othersMove ? addWait : 0 }
    static func closeDelay(removed: Bool) -> Double { removed ? moveWait : 0 }
    // When the whole change is over: the last thing to stop.
    static func added(othersMove: Bool) -> Double { max(addDelay(othersMove: othersMove) + addTime, othersMove ? moveTime : 0) }
    static func removed(othersMove: Bool) -> Double { max(removeTime, othersMove ? moveWait + moveTime : 0) }
}

// Windows Phone's loading dots coming and going (animation-sources D2; TK7 Generic.xaml 819-820, the bar's
// VisualTransitions): shown over 0.25 s, hidden over 0.75 s.
enum DotsFade {
    static let shown = 0.25, hidden = 0.75
}

// Windows Phone's switch (animation-sources D3; TK7 Generic.xaml, the ToggleSwitchButton template): the thumb goes over in
// 0.05 s on ExponentialEase out, exponent 15; it follows the finger while it is dragged, and where it is let go decides.
enum SwitchRule {
    static let time = 0.05, exponent = 15.0
    // The thumb's travel is 68 px of a 480 px screen in the toolkit; here it is the track's own (its width less the thumb).
    // Where the thumb stands (0 off ... 1 on) for a finger `dx` points from where it came down, the switch `on` then.
    static func place(on: Bool, dx: Double, travel: Double) -> Double {
        guard travel > 0 else { return on ? 1 : 0 }
        return max(0, min(1, (on ? 1 : 0) + dx / travel))
    }
    // What a drag's lift leaves it at: the side the thumb is nearer. (A finger that never moved along the track is a tap,
    // and a tap turns it over: the row's own press, not this.)
    static func lifted(on: Bool, dx: Double, travel: Double) -> Bool { place(on: on, dx: dx, travel: travel) >= 0.5 }
    // ExponentialEase out, exponent 15, as Silverlight works it: how far over the thumb is `t` seconds into its 0.05.
    static func eased(_ t: Double) -> Double {
        let x = max(0, min(1, t / time))
        return 1 - (exp(exponent * (1 - x)) - 1) / (exp(exponent) - 1)
    }
}

// Windows 8.1's semantic zoom (animation-sources B12; WJ SemanticZoom.js 63-80, 902, 940, 1479-1514): 0.65, 333 ms, ease in
// and out; and a pinch the way it cannot go (apart when zoomed in, together when zoomed out) swells the view to 1.05 (0.95
// zoomed out) in 333 ms on Windows 8's curve about the fingers' middle, held while both fingers are down, and back in 333 ms.
enum ZoomRule {
    static let factor = 0.65, time = 0.333
    static let bounce = 1.05, bounceTime = 0.333
    // What a pinch at `magnification` (1: as it began) asks for.
    enum Ask: Equatable { case nothing, zoom, bounce }
    // Zoomed in, fingers brought together past 0.85 zoom out (the app's own measure: WinJS counts finger travel); fingers
    // moved apart cannot zoom, and bounce. Zoomed out, the other way round.
    static let apart = 1.02, together = 0.85
    static func ask(zoomedOut: Bool, magnification m: Double) -> Ask {
        if zoomedOut { return m > 1 / together ? .zoom : m < 1 / apart ? .bounce : .nothing }
        return m < together ? .zoom : m > apart ? .bounce : .nothing
    }
    static func bounced(zoomedOut: Bool) -> Double { zoomedOut ? 2 - bounce : bounce }
}

// A press that Last.fm has to confirm (a heart, a tag's check): it answers in the frame of the press, and until Last.fm has
// said yes it is drawn as sent, not as done (animation-sources D11, D12: no source, neither platform had a heart or a
// "pending" look; the app's own, in the manner of its "send now", which stands at 0.6 while it sends).
enum Sent {
    static let strength = 0.6
    static func strength(sure: Bool) -> Double { sure ? 1 : strength }
}
extension Settle {
    // Last.fm has confirmed what is shown and nothing is on its way.
    var sure: Bool { settled }
}
