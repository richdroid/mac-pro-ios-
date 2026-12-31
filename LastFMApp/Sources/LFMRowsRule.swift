import Foundation

// The sums behind a list that is made as it is needed (Rows, LFMParts.swift). Foundation only, so ci/lfm-rules-test.sh tests them.
// A pivot's name running off the right edge: drawn once about a letter of it shows, whole by a letter and a half.
enum PivotRule {
    static func shown(_ points: CGFloat) -> CGFloat { min(1, max(0, (points - 18) / 14)) }
}

// The ground under Start's now playing words while the song plays: the cover's own colour, darkened until white on it is 4.5:1 or
// better (Microsoft's own least for a tile's text). A cover with next to no colour, or none light enough to be seen as one, gets
// a neutral dark, lighter than the grey of a song that is over.
enum NowTileRule {
    // A song after another of the same record, both playing (or neither): the cover stands, never turned round to itself.
    static func stands(was: String, now: String, wasPlaying: Bool, playing: Bool, pictured: Bool) -> Bool { pictured && was == now && wasPlaying == playing }
    static let neutral = (0.27, 0.27, 0.29)
    static func light(_ c: (Double, Double, Double)) -> Double {
        func l(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * l(c.0) + 0.7152 * l(c.1) + 0.0722 * l(c.2)
    }
    // White's contrast on it.
    static func contrast(_ c: (Double, Double, Double)) -> Double { 1.05 / (light(c) + 0.05) }
    static func ground(_ c: (Double, Double, Double)?) -> (Double, Double, Double) {
        guard let c else { return neutral }
        let most = max(c.0, c.1, c.2), least = min(c.0, c.1, c.2)
        guard most > 0.22, (most - least) / most > 0.15 else { return neutral }
        var k = 1.0
        while contrast((c.0 * k, c.1 * k, c.2 * k)) < 5, k > 0.05 { k -= 0.02 }
        return (c.0 * k, c.1 * k, c.2 * k)
    }
}

// How much even black a tile's cover needs under the words on its back, and no more: none on a cover that is dark already (at an
// even 0.6 a dark cover was words on flat colour). `grid`: the cover's light, place by place (TileToneRule). A plain cover until white is 5:1 on
// its lightest place, as the now playing tile's ground is; one with light and dark places side by side (stripes, a figure) until its
// lightest is 10:1, or the words cross its edges at one contrast here and another there. Not known yet: as for a white one.
enum TileShadeRule {
    static let zoom = 1.6
    static func dark(_ grid: [UInt8]?, wide: Double = 1) -> Double {
        let n = TileToneRule.side
        guard let grid, grid.count == n * n else { return need(1, 10) }
        // What of the cover the tile shows: its middle, `zoom` closer in (BackCover); of a wide tile, a band across it.
        func cells(_ share: Double) -> ClosedRange<Int> {
            let half = min(0.5, share / zoom / 2)
            return max(0, Int((0.5 - half) * Double(n)))...min(n - 1, Int(((0.5 + half) * Double(n)).rounded(.up)) - 1)
        }
        var most = 0.0, least = 1.0
        for j in cells(1 / max(1, wide)) { for i in cells(1) { let l = Double(grid[j * n + i]) / 255; most = max(most, l); least = min(least, l) } }
        return need(most, (most + 0.05) / (least + 0.05) > 3 ? 10 : 5)
    }
    // Black laid over at `a` scales the picture's values by 1 - a, and its light by about that to the power 2.2.
    private static func need(_ light: Double, _ contrast: Double) -> Double {
        let most = 1.05 / contrast - 0.05
        return light <= most ? 0 : 1 - pow(most / light, 1 / 2.2)
    }
}

// Now playing's ground under the page's quiet words (60 % white): `light` of its lightest places, under the least of the page's
// own wash (a quarter black), no more than what leaves those words 4.5:1. How much of its values the picture keeps.
enum QuietGroundRule {
    static let quiet = 0.6, wash = 0.25
    static func contrast(ground v: Double) -> Double {
        let g = v * (1 - wash), over = quiet + (1 - quiet) * g
        return (NowTileRule.light((over, over, over)) + 0.05) / (NowTileRule.light((g, g, g)) + 0.05)
    }
    // The brightest grey those words are 4.6:1 on.
    static let most: Double = { var v = 1.0; while contrast(ground: v) < 4.6, v > 0 { v -= 0.002 }; return v }()
    // `values`: the picture's places, 0 to 1; all but the lightest twentieth of them count.
    static func keeps(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 1 }
        let v = values.sorted()[min(values.count - 1, values.count * 19 / 20)]
        return v <= most ? 1 : most / v
    }
}

// Whether white words read on a stretch of a cover as it is, with nothing under them: the cover as an 8 by 8 grid of its light
// (0...255 of relative luminance, the top row first), the stretch in shares of its side. White is 4.5:1 or better on all but the
// lightest seventh of it (a small bright mark is no ground).
enum TileToneRule {
    static let side = 8
    // The grid from the cover drawn `side * cell` across: each place as light as all but the lightest seventh of it.
    static func grid(_ px: [UInt8], cell: Int) -> [UInt8] {
        let n = side * cell
        guard px.count == n * n else { return [] }
        return (0..<side * side).map { k in
            let y = k / side * cell, x = k % side * cell
            var c: [UInt8] = []
            for j in y..<(y + cell) { c += px[(j * n + x)..<(j * n + x + cell)] }
            c.sort()
            return c[min(c.count - 1, c.count * 6 / 7)]
        }
    }
    static func reads(_ grid: [UInt8], x: ClosedRange<Double>, y: ClosedRange<Double>) -> Bool {
        guard grid.count == side * side else { return false }
        func cells(_ r: ClosedRange<Double>) -> ClosedRange<Int> {
            let a = min(side - 1, max(0, Int(r.lowerBound * Double(side)))), b = min(side - 1, max(0, Int((r.upperBound * Double(side)).rounded(.up)) - 1))
            return a...max(a, b)
        }
        var seen: [UInt8] = []
        for j in cells(y) { for i in cells(x) { seen.append(grid[j * side + i]) } }
        seen.sort()
        let at = min(seen.count - 1, Int(Double(seen.count) * 0.86))
        return 1.05 / (Double(seen[at]) / 255 + 0.05) >= 4.5
    }
    // Which picture stands in each place of a mosaic: the ones wanted, but under the tile's name only one it reads on, swapped for
    // the first that does (from elsewhere on the tile, else from the rest of the pool).
    static func placed(_ want: [Int], foot: Set<Int>, reads: Set<Int>, count: Int, fixed: Set<Int> = []) -> [Int] {
        var out = want
        for i in out.indices where foot.contains(i) && !reads.contains(out[i] % max(1, count)) {
            if let j = out.indices.first(where: { !foot.contains($0) && !fixed.contains($0) && reads.contains(out[$0] % max(1, count)) }) { out.swapAt(i, j) }
            else if let k = (0..<count).first(where: { reads.contains($0) && !out.contains($0) }) { out[i] = k }
        }
        return out
    }
}

enum RowsRule {
    // A list as it was laid out: which rows (their identities as one number), how many of them were made, how tall those
    // stood together, spacing included, and at what width.
    struct Seen: Equatable, Sendable { var rows: Int, made: Int, extent: CGFloat, width: CGFloat }

    // Kept in place of what was kept before, unless that was the same rows at the same width with more of them made.
    static func keeps(_ old: Seen?, _ new: Seen) -> Bool {
        guard let old, old.rows == new.rows, abs(old.width - new.width) < 1 else { return true }
        return new.made >= old.made
    }

    // The list's height: the made rows as they stand, the rest each as tall as those are on average. Where more of the same
    // rows were made before at this width, what they stood then and the same average for the rest: the room is what it was.
    static func height(total: Int, made: Int, extent: CGFloat, spacing: CGFloat, nominal: CGFloat, width: CGFloat?, seen: Seen?) -> CGFloat {
        var have = made, tall = extent
        if let seen, seen.made > made, seen.made <= total, let width, abs(seen.width - width) < 1 { have = seen.made; tall = seen.extent }
        guard total > have else { return max(0, tall) }
        let each = have > 0 ? (tall + spacing) / CGFloat(have) : nominal + spacing
        // (With no row made there is no spacing before the first one to count.)
        return max(0, tall + each * CGFloat(total - have) - (have > 0 ? 0 : spacing))
    }

    // How far down from the list's top rows are wanted: the screen and half of one more; under a scroll a whole one more; off to
    // the side the screen alone.
    static func need(screen: CGFloat, top: CGFloat, aside: Bool, moving: Bool) -> CGFloat { screen * (aside ? 1 : moving ? 2 : 1.5) - top }

    // What the first frame needs, for the next time the list is made; never more than a list at the top of the page would,
    // wherever the scroll stood as it was read.
    static func first(need: CGFloat, screen: CGFloat, pitch: CGFloat) -> Int {
        guard pitch > 0 else { return 1 }
        return max(1, Int((min(max(0, need), screen * 1.5) / pitch).rounded(.up)))
    }

    // How many rows to make now, and whether the scroll has outrun them (`late`).
    static func add(need: CGFloat, extent: CGFloat, pitch: CGFloat, screen: CGFloat, top: CGFloat, moving: Bool, piece: Int) -> (rows: Int, late: Bool) {
        guard pitch > 0, extent < need else { return (0, false) }
        let more = max(1, Int(((need - extent) / pitch).rounded(.up)))
        guard moving else { return (more, false) }
        let short = screen * 1.1 - top - extent
        if short > 0 { return (max(1, Int((short / pitch).rounded(.up))), true) }
        return (min(more, max(2, piece)), false)
    }

    // The rows in a piece, from what the last one took: half way to as many as would take `aim`.
    static func piece(was: Int, rows: Int, took: Double, aim: Double) -> Int {
        guard rows > 0, took > 0 else { return was }
        return max(1, min(8, Int(((Double(was) + Double(rows) * aim / took) / 2).rounded())))
    }

    // Where a row rests in the window with its page at its top: its place in the page's content, which no scroll changes, from
    // where that content begins at rest. Not known until the page has said where that is: far down.
    // (It was read from where the row stood on the screen, and a page made again part way down, opened and closed at 261 pt,
    // took an artist's figures for a row beside Back and set them in one column: run 198.)
    static func rest(_ inPage: CGFloat, origin: CGFloat?) -> CGFloat { origin.map { $0 + inPage } ?? .infinity }
}

// A picture borrowed for a row that came without one (Last.fm sends none for the songs like a song, or a chart's songs: the
// row shows the artist's best known cover from his own plays). Borrowed, the picture stays what it is, that other record's
// cover: it is kept and looked up under that record's own name and no other, and the row says nothing of the song's album
// it didn't know before. Until 12-23 a song's row took the cover's album name with the cover, and the song's page named an
// album the song was not on. Foundation only, so ci/lfm-rules-test.sh tests it.
enum StandInRule {
    // What a row holds after borrowing `cover` (an album's name): the album it says, and whose picture it shows (nil: its own).
    // An artist's row has no album of its own: the cover's is its album, as it always was. A song's or an album's keeps its own.
    static func borrow(artistRow: Bool, album: String, cover: String) -> (album: String, standIn: String?) {
        artistRow ? (cover, nil) : (album, cover.isEmpty ? nil : cover)
    }
    // The album the picture is kept under in the art cache (artist|album): the record it is a picture of.
    static func pictureAlbum(album: String, standIn: String?) -> String { standIn ?? album }
    // The picture a tile pinned from the row keeps: none of a borrowed one (a pin is kept under the song's own name).
    static func pinImage(_ image: String?, standIn: String?) -> String? { standIn == nil ? image : nil }
}

// Work that must be done once more when it was asked for while it was being done (Start's figures: a look begun before the
// history caught up, and the one asked for when it had, which was dropped).
struct OnceMore {
    private(set) var running = false
    private var again = false
    // True: begin now. False: one is under way, and another follows it.
    mutating func ask() -> Bool { if running { again = true; return false }; running = true; again = false; return true }
    // The one under way is over. True: begin another.
    mutating func over() -> Bool { running = false; let a = again; again = false; return a }
}

// One look at Apple's store every second and a half, the turn taken when it comes and never booked ahead.
enum CoverTurnRule {
    static let gap: TimeInterval = 1.5
    // Nil: go now (and `next` is moved on). Else how long to wait before asking again.
    static func wait(now: Date, next: inout Date) -> TimeInterval? {
        if now >= next { next = now.addingTimeInterval(gap); return nil }
        return next.timeIntervalSince(now)
    }
}

// A kept list under "Last.fm isn't answering": read within two minutes it is as good as now, and nothing is said.
enum FromBeforeRule {
    static func says(readAt: Double, now: Double) -> Bool { !(readAt > 0 && now - readAt < 120) }
}

// True the first time it is asked, from any thread.
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func first() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
}

// A question that must not wait on one bad line (what is on, the newest plays: on one connection shared
// by every call, a stalled one left both first questions unanswered for half a minute). Asked once;
// unanswered after `after` seconds, or failed before then, it is asked a second time beside the first, and the first good
// answer wins. Both failed, or `limit` seconds gone: it throws.
enum Hedge {
    struct TimedOut: Error {}
    private enum Out<T: Sendable>: Sendable { case ok(T, Bool), failed(Bool), second, late }
    static func race<T: Sendable>(after: TimeInterval, limit: TimeInterval, first: @escaping @Sendable () async throws -> T,
                                  second: @escaping @Sendable () async throws -> T) async throws -> (value: T, second: Bool) {
        func ns(_ s: TimeInterval) -> UInt64 { UInt64(max(0, s) * 1_000_000_000) }
        return try await withThrowingTaskGroup(of: Out<T>.self) { g in
            g.addTask { do { return .ok(try await first(), false) } catch { return .failed(false) } }
            g.addTask { try? await Task.sleep(nanoseconds: ns(after)); return .second }
            g.addTask { try? await Task.sleep(nanoseconds: ns(limit)); return .late }
            var begun = false, failed = 0
            while let o = try await g.next() {
                var again = false
                switch o {
                case .ok(let v, let s): g.cancelAll(); return (v, s)
                case .failed: failed += 1; if failed == 2 { g.cancelAll(); throw TimedOut() }; again = true
                case .second: again = true
                case .late: g.cancelAll(); throw TimedOut()
                }
                if again, !begun { begun = true; g.addTask { do { return .ok(try await second(), true) } catch { return .failed(true) } } }
            }
            throw TimedOut()
        }
    }
}

// What is on, as it stands while no answer comes: the newer of two answers is the one shown, whatever order they came in
// (the first try answering after the second has won must not put older plays over newer).
enum AnswerOrder {
    // `asked`: when the question that brought this answer was put; `shown`: when the one now on screen was. True: take it.
    static func takes(asked: Date, shown: Date?) -> Bool { shown.map { asked >= $0 } ?? true }
}

// When an old Start stops looking current: dots from a second without an answer, a quiet "as of" from eight.
enum StaleRule {
    static let dots: TimeInterval = 1, word: TimeInterval = 8
    static func showsDots(waited: TimeInterval, answered: Bool) -> Bool { !answered && waited >= dots }
    static func showsAsOf(waited: TimeInterval, answered: Bool) -> Bool { !answered && waited >= word }
}

// A turn's landing says "quiet" (what pages held back is built then) for its own turn only. Asked at the landing's own
// moment it spoke for whichever turn was then under way: a second page opened before the first had landed was called
// quiet in the middle of its move, and its late parts were built into its moving frames.
enum TurnQuiet {
    static func speaks(for turn: Int, now: Int) -> Bool { turn == now }
}

// A page's side insets are held from the first layout of a swipe from the edge until 0.35 s after the move is said to be
// over. A move whose end is never said holds no longer than `unsaid` past the last time the finger was seen.
enum RestHoldRule {
    static let grace = 0.35, unsaid = 1.5
    static func holds(finger: Bool, seen: Bool, now: Double, until: Double) -> Bool { finger || (seen && now < until) }
    // After the hold a page is laid out again only when what it was last given differs from what it is drawn with, or when it
    // was first seen under the swipe and has nothing of its own yet.
    static func again(kept: [Double]?, given: [Double]?) -> Bool {
        guard let given else { return false }
        guard let kept else { return true }
        return zip(kept, given).contains { abs($0 - $1) > 0.5 }
    }
}

// A tile's face while its picture is on its way, and when none ever comes: never black, never empty, never without its name. In
// order: the picture it has (the one before stays until the next is here); else the record's cover, when that is in hand; else
// the tile's own colour with its sign, as a tile with no picture stands. A record with no address for a picture has its name on
// its own colour, as before. The picture fades in (250 ms, linear) over whichever of these stood there.
// What stands in a cover's place while it isn't there: the plain ground, and the name on the colour made from it only once it is
// known that no picture will come (asked for and not come, or no address and none known for it). That colour is not the cover's:
// drawn while the cover was on its way, a list opened in blues and greens that turned into other pictures.
enum CoverStandRule {
    static func named(address: Bool, none: Bool, failed: Bool) -> Bool { failed || (!address && none) }
}

// The tide a page draws of someone's plays: only where they reach over three months or more. Two months are two marks at the
// ends of a bare line, which reads as something broken; the figures over it have said since when already.
enum TideRule {
    static func shows(months: Int) -> Bool { months >= 3 }
}

enum TileStandRule {
    enum Ground: Equatable { case picture, cover, sign, name }
    static func ground(pictured: Bool, cover: Bool, address: Bool) -> Ground {
        pictured ? .picture : cover ? .cover : address ? .sign : .name
    }
    // The band a tile's name stands on where its picture is too light for white words: only on something that needs one (the
    // tile's own colour carries white as it is), and only with the name. A band whose name is down says nothing.
    static func band(_ ground: Ground, named: Bool, reads: Bool) -> Bool { named && ground != .sign && !reads }
    // Whether a Windows 8.1 tile has words to peek to: a header, behind a picture.
    static func peeks(header: Bool, picture: Bool, backdrop: Bool) -> Bool { header && (picture || backdrop) }
    // Its name is down only while those words are up or leaving. A tile with no words to show keeps its name through its turn
    // (it lost it for some six seconds of every turn, its picture standing there unnamed).
    static func named(peeks: Bool, up: Bool, leaving: Bool) -> Bool { !(peeks && (up || leaving)) }
    // Last.fm's stand-in picture (a white star on pale grey, sent for a song with no cover) is no picture; nor is an empty address.
    // A photo whose part in sight is all but black and all but one tone is no picture for a tile (cut wide, a dark photo's
    // one bright part is out of sight and the tile stands black): the cover is taken instead. `grid`: its light, place by
    // place (TileToneRule); `y`: the share of its height in sight. Not measured yet: taken as it is.
    static func dull(_ grid: [UInt8]?, y: ClosedRange<Double> = 0.25...0.75) -> Bool {
        let n = TileToneRule.side
        guard let grid, grid.count == n * n else { return false }
        let a = min(n - 1, max(0, Int(y.lowerBound * Double(n)))), b = max(a, min(n - 1, Int((y.upperBound * Double(n)).rounded(.up)) - 1))
        return grid[(a * n)..<((b + 1) * n)].allSatisfy { $0 <= 10 }
    }
    static let star = "2a96cbd8b46e442fc41c2b86b821562f"
    static func picture(_ url: String?) -> String? {
        guard let u = url, !u.isEmpty, !u.contains(star) else { return nil }
        return u
    }
}

// Open flat, the first section of Start: the song that is on or was last, as Windows 8.1's picture-over-words tile
// (ImageAndText: the picture above, the words right under it on a solid ground). The picture is always the shown song's own
// cover, whole and square: never its artist's photo. (The photos come as 1000 px squares; the column shows under half of
// one's width, enlarged about one and a half times: groups, faces off centre and lettering were cut through, soft, and
// greyed by what the title over them needed.) Picture, ground and words change together, once a song.
enum HeroRule {
    struct Held: Equatable { let song: String; let photo: Bool }
    static let settles = 1.0
    // The picture for a song: its cover, whether or not a photo is ready, at an opening or later.
    static func picture(song: String, held: Held?, photoReady: Bool, age: Double = .infinity, opening: Bool = false) -> Held {
        Held(song: song, photo: false)
    }
    // How long a new song's panel is held back for something kept on the phone (its cover's colour): not at all when it is in
    // hand or there is none to read.
    static func wait(known: Bool, ready: Bool) -> Double { ready || !known ? 0 : 0.25 }

    // How much even black the photo needs under the white title (4.5:1): none when the stretch the title stands on is dark
    // enough already. `grid`: the picture's light, place by place (TileToneRule); not known yet: as for a white picture.
    static func dim(_ grid: [UInt8]?, x: ClosedRange<Double>, y: ClosedRange<Double>) -> Double {
        let most = 1.05 / 4.5 - 0.05
        var light = 1.0
        if let grid, grid.count == TileToneRule.side * TileToneRule.side {
            let n = TileToneRule.side
            func cells(_ r: ClosedRange<Double>) -> ClosedRange<Int> {
                let a = min(n - 1, max(0, Int(r.lowerBound * Double(n)))), b = min(n - 1, max(0, Int((r.upperBound * Double(n)).rounded(.up)) - 1))
                return a...max(a, b)
            }
            var seen: [UInt8] = []
            for j in cells(y) { for i in cells(x) { seen.append(grid[j * n + i]) } }
            light = Double(seen.max() ?? 255) / 255
        }
        guard light > most else { return 0 }
        // Black laid over at `a` scales the picture's values by 1 - a, and its light by about that to the power 2.2.
        return min(0.6, 1 - pow(most / light, 1 / 2.2))
    }

    // The words' ground: a colour made for full white (NowTileRule.ground) darkened until the two quiet lines, the state
    // and the album, read on it at 4.5:1 themselves at 60 % white; where that would leave it all but black, they are
    // raised to 75 % instead and it is darkened only as far as those need.
    static func quiet(_ c: (Double, Double, Double), _ a: Double) -> Double {
        let over = (a + (1 - a) * c.0, a + (1 - a) * c.1, a + (1 - a) * c.2)
        return (NowTileRule.light(over) + 0.05) / (NowTileRule.light(c) + 0.05)
    }
    static func ground(_ c: (Double, Double, Double)) -> (colour: (Double, Double, Double), quiet: Double) {
        func darkened(_ a: Double) -> (Double, Double, Double) {
            var k = 1.0
            while quiet((c.0 * k, c.1 * k, c.2 * k), a) < 4.5, k > 0.05 { k -= 0.02 }
            return (c.0 * k, c.1 * k, c.2 * k)
        }
        let d = darkened(0.6)
        // (At under half its strength it is no longer the cover's colour.)
        if max(d.0, d.1, d.2) >= 0.45 * max(c.0, c.1, c.2) { return (d, 0.6) }
        return (darkened(0.75), 0.75)
    }

    // Where its parts stand. The picture: a photo from the top down to the third row of tiles' top edge; a cover whole and
    // square from the first row's top, the panel's full width, or as large as leaves room for its words, standing then on
    // the words' left edge. The words hang from the picture: the state line 15 u under its lower edge, whatever the song's
    // length, and what is left over is at the foot. `bar`: the height of a bar across the foot (arranging Start); only
    // what it would cover moves (the band under a photo), up by as much as it would cover.
    struct Frame: Equatable { var side: Double; var x: Double; var foot: Double; var words: Double }
    // The state, a song on three lines, 4 u, the artist, the album.
    static let wordsHeight = 160.0
    static func frame(width: Double, height: Double, u: Double, edge: Double, rowTop: Double, tile: Double, gap: Double, photo: Bool, bar: Double = 0) -> Frame {
        let under = (15 + wordsHeight) * u
        var f: Frame
        if photo {
            let foot = min(rowTop + 2 * (tile + gap), height - under - 8 * u)
            f = Frame(side: width, x: 0, foot: foot, words: foot + 15 * u)
        } else {
            var side = min(width, height - rowTop - under - 8 * u)
            if side < width { side = max(0, min(side, width - edge)) }
            f = Frame(side: side, x: side < width ? edge : 0, foot: rowTop + side, words: rowTop + side + 15 * u)
        }
        let over = max(0, f.words + wordsHeight * u - (height - bar))
        if bar > 0, over > 0 {
            if photo { f.foot -= over; f.words -= over }
        }
        return f
    }
    // The panel's width: at most 0.42 of the screen's, narrow enough that two whole wide columns of tiles show beside it,
    // and no wider than two rows of tiles are high. From the tiles as they are at rest: arranging Start never changes it.
    static func width(screen: Double, u: Double, tile: Double, gap: Double) -> Double {
        max(200, min(screen * 0.42, screen - 80 * u - (2 * (2 * tile + gap) + gap) - 40 * u, 2 * (tile + gap)))
    }
}

// Where a page's scrolled place is kept, and which places go when a page does (ScrollKeep, LFMZuneKit.swift).
enum ScrollRule {
    // A pushed page's own name for its places is "push<its place in the stack>|<what it shows>".
    // A page that has gone by Back (the stack was `left` deep, is now `now`) takes every place under its names with it.
    static func gone(_ key: String, now: Int, left: Int) -> Bool {
        guard now < left else { return false }
        return (now..<left).contains { key.hasPrefix("push\($0)|") }
    }
    // A section's place inside a pivot: under the pushed page's own name when it has one (so it goes with the page and is
    // never another page's), else by the hub's name and the section's.
    static func section(push: String?, name: String, header: String) -> String {
        push.map { "\($0)|\(header)" } ?? "\(name)|\(header)"
    }
}
