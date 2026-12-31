import Foundation

// One thing he switches on and off that lives on Last.fm (a song's love, a tag on a thing): what he wants now, what Last.fm
// last confirmed, and what is out being sent. Foundation only, so ci/lfm-rules-test.sh tests it. One send at a time for each
// thing, so two quick presses can never arrive the wrong way round; what he pressed last is what is sent next; a send that
// fails with nothing newer goes back to the last confirmed state, never to "the state before the press", which may itself
// have been a press that never arrived.
struct Settle: Equatable {
    private(set) var confirmed: Bool
    private(set) var wanted: Bool
    private(set) var sending: Bool?
    // A send that failed may still have reached Last.fm (a time-out): the next press is sent even if it matches `confirmed`.
    private var unsure = false
    init(_ confirmed: Bool) { self.confirmed = confirmed; wanted = confirmed }

    var settled: Bool { sending == nil && wanted == confirmed }

    // A press: what to send now, or nothing when a send is out (it follows that one) or nothing changes.
    mutating func press(_ on: Bool) -> Bool? { wanted = on; return next() }

    // The send came back. `send`: what goes next (he pressed again meanwhile). `failed`: put back, and say so.
    mutating func answered(_ ok: Bool) -> (send: Bool?, failed: Bool) {
        guard let was = sending else { return (nil, false) }
        sending = nil
        if ok { confirmed = was; unsure = false; return (next(), false) }
        unsure = true
        if wanted != was { return (next(), false) }
        let changed = wanted != confirmed
        wanted = confirmed
        return (nil, changed)
    }

    // Another hand set it, later than his last press here (the widget's heart): that stands, confirmed.
    mutating func heard(_ on: Bool) {
        wanted = on
        if sending == nil { confirmed = on; unsure = false } else { unsure = true }
    }

    private mutating func next() -> Bool? {
        guard sending == nil, wanted != confirmed || unsure else { return nil }
        sending = wanted
        return wanted
    }
}

// The first `n` whose key hasn't come before, in their order. A plain loop on purpose: the same thing written as a lazy
// filter that remembers what it has seen is asked twice by `prefix`, answers differently the second time, and stops the
// app (Home's Charts tile before his week is counted, which is the first opening of a build; found 12-23 by the bench).
extension Sequence {
    func firstOfEach<K: Hashable>(_ n: Int, by key: (Element) -> K) -> [Element] {
        var seen = Set<K>(), out: [Element] = []
        for e in self where out.count < n && seen.insert(key(e)).inserted { out.append(e) }
        return out
    }
}

// Where the navigation bar runs, from a frame read off it (BarClock, LFMTransit.swift). Run 198: the first page after every
// launch stood 26 pt (its small capitals) and 52 pt (all under them) too low, then jumped up: the bar had been read in the
// moment it came out of hiding, when UIKit still has it at a large title's height, 52 pt more than it has a moment later; and
// after a return a reading of the bar in another shape of the window was kept as "no bar across the top" for good. So a
// reading counts only when it fits the window it was read in, and the large title's 52 pt are taken off.
enum BarRule {
    enum Reading: Equatable { case across(CGRect), side, unsound }
    static let largeTitle: CGFloat = 52
    // `sides`: the window's larger side inset. The bar is a column on the side strip exactly when there is one.
    static func read(_ f: CGRect, window: CGSize, sides: CGFloat) -> Reading {
        if f.height > f.width { return f.height > 100 && sides >= 1 ? .side : .unsound }
        guard sides < 1, abs(f.width - window.width) < 1, f.minY >= 0, f.minY < 100 else { return .unsound }
        let h = f.height > 80 ? f.height - largeTitle : f.height
        guard h >= 36, h <= 64 else { return .unsound }
        return .across(CGRect(x: f.minX, y: f.minY, width: f.width, height: h))
    }
    // No bar read yet at this size: across the top, a bar's height under the status line, exactly when the window is taller than
    // wide and has no side strip.
    static func workedOut(window: CGSize, sides: CGFloat, top: CGFloat) -> CGRect? {
        sides < 1 && window.height > window.width ? CGRect(x: 0, y: top, width: window.width, height: 44) : nil
    }
}

// What is known of the bar's place, by window size, and what pages have been told (BarClock).
struct BarPlaces {
    private(set) var seen: [String: CGRect?] = [:]
    private(set) var told: [String: [CGRect?]] = [:]
    // Kept by an earlier launch.
    mutating func remember(_ k: String, _ r: CGRect?) { seen[k] = .some(r) }
    // A page laid out at size `k` asks. `worked` is asked only when nothing was ever read there. `held`: the window is in another
    // shape than the page (a fold, a turn, the system's photographs), so nothing can be worked out from it now.
    mutating func place(_ k: String, held: Bool, worked: () -> CGRect?) -> CGRect? {
        let r: CGRect?
        if let known = seen[k] { r = known } else if held, let last = told[k]?.last { r = last } else { r = worked() }
        if told[k]?.contains(r) != true { told[k, default: []].append(r) }
        return r
    }
    // A sound reading at rest: whether it is news to keep, and what a page still on screen was told instead of it.
    mutating func read(_ k: String, _ r: CGRect?) -> (news: Bool, wrong: CGRect??) {
        let news = seen[k] != .some(r)
        seen[k] = .some(r)
        let wrong = told[k]?.first { $0 != r }
        told = [k: [r]]
        return (news, wrong)
    }
}

// Things on their way (a cover asked for, a tile still on its sign): each counted up once with its own number and down once by
// it, so a thing taken away twice, or never, puts nothing out. One that never says it is done stops counting by its age.
struct Coming {
    private var since: [Int: Double] = [:]
    private var next = 0
    private(set) var lastEnd = -Double.infinity
    mutating func begin(_ now: Double) -> Int { next += 1; since[next] = now; return next }
    mutating func end(_ id: Int, _ now: Double) { if since.removeValue(forKey: id) != nil { lastEnd = now } }
    // How long one has been on its way (0 once it is done).
    func age(_ id: Int, _ now: Double) -> Double { since[id].map { now - $0 } ?? 0 }
    func count(_ now: Double, within: Double) -> Int { since.values.filter { now - $0 < within }.count }
}

// Whether Home may be kept as the next opening's first frame (LaunchPicture). Run 198, open flat: every opening began on flat
// coloured tiles with white signs beside a black panel, a picture taken once before anything had loaded and never again.
enum HomePictureRule {
    // A cover asked for this long ago is not coming; a tile this long on its sign has no picture to come (an empty shelf, an
    // album without a cover, nothing loved yet). No source: own.
    static let cover = 30.0, sign = 20.0
    // The last cover's own fade (250 ms, 500 at most) is over by then.
    static let still = 0.6
    // How long an opening's picture stays over a Home that is not whole yet. No source: own.
    static let stays = 3.0
    static func refusal(songKnown: Bool, covers: Int, signs: Int, sinceCover: Double) -> String? {
        if !songKnown { return "nothing he played is known yet" }
        if covers > 0 { return "\(covers) covers still coming" }
        if signs > 0 { return "\(signs) tiles still on their sign" }
        if sinceCover < still { return "a cover is still fading in" }
        return nil
    }
    // The arrangement a picture is of: each tile and its size, in order, as eight letters (FNV-1a, the same at every launch).
    static func arrangement(_ tiles: [String]) -> String {
        var h: UInt32 = 2_166_136_261
        for b in tiles.joined(separator: "\n").utf8 { h = (h ^ UInt32(b)) &* 16_777_619 }
        let t = String(h, radix: 16)
        return String(repeating: "0", count: 8 - t.count) + t
    }
}

// Whether a tile shows something else than it did (LaunchHandover): two small pictures of the same place, four bytes a point.
// Two pictures of the same thing drawn two ways differ a little everywhere and by much nearly nowhere; other words or another
// cover differ by much over a part of it.
enum HandoverRule {
    static let much = 48, part = 0.015
    static func changed(_ a: [UInt8], _ b: [UInt8], width: Int, x: Int, y: Int, w: Int, h: Int) -> Bool {
        guard width > 0, a.count == b.count else { return true }
        let rows = a.count / 4 / width
        let xs = max(0, x + 1)..<max(max(0, x + 1), min(width, x + w - 1)), ys = max(0, y + 1)..<max(max(0, y + 1), min(rows, y + h - 1))
        guard !xs.isEmpty, !ys.isEmpty else { return false }
        var n = 0
        for j in ys { for i in xs {
            let k = (j * width + i) * 4
            if max(abs(Int(a[k]) - Int(b[k])), abs(Int(a[k + 1]) - Int(b[k + 1])), abs(Int(a[k + 2]) - Int(b[k + 2]))) > much { n += 1 }
        } }
        return Double(n) > part * Double(xs.count * ys.count)
    }
}

// Which way the window lies, from a size a keyboard may have shortened (run 200, folded: with the keyboard up a window of 466 x 678
// read 466 x 340, wider than tall and short, so the app took the phone for turned sideways, built Windows 8's page and threw
// the box being typed in away). A keyboard only ever takes height, so what counts is the tallest seen at this width, or the
// window's own height when that is the same width; a new width (a fold, a turn) starts afresh. As PaneReader does in the shared code.
struct LiesRule: Equatable {
    private(set) var width: CGFloat = 0, tallest: CGFloat = 0
    mutating func see(_ s: CGSize, window: CGSize = .zero) {
        guard s.width > 1, s.height > 1 else { return }
        tallest = abs(s.width - width) > 1 ? s.height : max(tallest, s.height)
        width = s.width
        if abs(window.width - width) <= 1 { tallest = max(tallest, window.height) }
    }
    // Wider than tall; and short with it, the folded phone turned on its side.
    var sideways: Bool { width > tallest }
    var short: Bool { sideways && tallest < 500 }
}

// A turn of the phone (PostureStill): the same window on its other side. A fold changes the display, and its size with it.
enum RollRule {
    // A press by a thumb that rolls. Within 10 points it is a tap. Past that Windows Phone pans what is under it, and the page is seen
    // to go with the thumb; where nothing went with it (nothing there to pan that way) it was no pan, and it lands as the tap it was
    // meant to be, for as far as a thumb rolls. (Run 271, rolled-tile: 14 and 24 points on a tile, it tipped and nothing came of it.)
    // The 30 has no source: own.
    static let tap = 10.0, thumb = 30.0
    static func lands(travel: Double, followed: Bool) -> Bool { travel <= tap || (!followed && travel <= thumb) }
}
enum TurnRule {
    static func quarter(_ a: CGSize, _ b: CGSize) -> Bool {
        (a.width > a.height) != (b.width > b.height) && abs(a.width - b.height) < 40 && abs(a.height - b.width) < 40
    }
    // Where the old page stands (its middle) in the new shape while the new one is made: at its own size, never scaled (12-24: it
    // came back at 70 % of itself, small in the middle of its ground, then the new page came up large behind it: two sizes in
    // one change), from the top left corner, where the new page's own title stands, so one fades into the other in place.
    static func stands(_ old: CGSize) -> CGPoint { CGPoint(x: old.width / 2, y: old.height / 2) }
    // When the app is let go to its new size under the ground, and why; nil: not yet. The turn over is the sign for it, but its word
    // can come late (run 200, folded: up to 4.1 s, behind the new page's own layout), so the turn's own length and a second more
    // says it as well. (0.35 s more until run 271: its word came after that, and the layout begun meanwhile held it for 3.3 s.)
    // `ran`: since the turn's animation was begun, nil if none was. No source for the margins: own.
    static let grace = 0.35, noTurn = 2.0, patience = 1.0
    static func letGo(ended: Bool, sized: Bool, since: Double, ran: Double?, lasts: Double) -> String? {
        if ended { return "turn done" }
        if let ran { return ran > lasts + patience ? "turn's time over" : nil }
        if sized, since > 0.05 { return "window at its size" }
        return since > noTurn ? "no turn came" : nil
    }
    // Whether the old page may be shown again while the new one is made: only once the system has said that its turn is over. Until
    // then a window of the new shape is drawn into the screen's old one, and a page in it stands squeezed (run 271, posture-inner
    // 49.6 to 52.3, 2.7 s at 0.7 of its width). Without that word only its ground is there, which no shape can squeeze.
    static func returns(ended: Bool) -> Bool { ended }
    // And this long after that word: the glass itself turned up to 1.2 s after it (run 272, posture-inner: the word at 45.1, the glass
    // from 46.0 to 46.3, the old page in it squeezed for 0.7 s). A new page made sooner comes in over the ground, and the old one never
    // shows again. (1.2 s: over 0.3 s of it was seen before the new one, posture-home-inner of run 276; and only a page that takes long to
    // make is worth going back for.) No source: own.
    static let settles = 2.0
    // Whatever became of the turn, nothing of it stands over the app longer than this (its word never came, its window never took
    // the shape it was told of). No source: own.
    static let longest = 8.0
    static func givesUp(since: Double) -> Bool { since > longest }
    // When the new page comes in over the ground: it has been drawn (three frames on time, or 0.4 s of frames that are not), and
    // the turn is over, by its word or by its length and as much again: never a moment more for a word that is late.
    static func comesIn(freed: Double, frames: Double, onTime: Int, ended: Bool, sized: Bool, ran: Double?, lasts: Double) -> Bool {
        let late = freed > 1.5
        let over = ended || ran.map { $0 > lasts * 2 + grace } ?? true
        return (onTime >= 3 || frames > 0.4 || late) && over && (sized || late)
    }
}
