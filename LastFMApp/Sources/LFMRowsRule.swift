import Foundation

// The sums behind a list that is made as it is needed (Rows, LFMParts.swift). Foundation only, so ci/lfm-rules-test.sh tests them.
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
