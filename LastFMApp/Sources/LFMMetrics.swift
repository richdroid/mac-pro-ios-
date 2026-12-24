import CoreGraphics

// Windows Phone's own measures, in this app's points: the one source for every size, margin and gap the phone pages
// (folded and open upright) are set in. Foundation only, so the rules test checks the table (LastFMApp/Tests).
//
// The numbers are the theme's (Theme resources for Windows Phone, ff769552(v=vs.105); fidelity-audit-1214 [TR]):
// PhoneFontSizeSmall 18.667, Normal 20, Medium 22.667, MediumLarge 25.333, Large 32, ExtraLarge 42.667,
// ExtraExtraLarge 72, Huge 186.667; PhoneHorizontalMargin 12 on a PivotItem's 12 (content 24 px from the edge);
// PivotItem's top margin 28; Start's 173 px tile on a 12 px gutter (fidelity-audit-1214 F9).
//
// A Windows Phone pixel is a PHYSICAL size, not a share of the screen: 480 of them crossed a screen about 2.3 inches
// wide, so one is about 0.8 of a point here. The pages were first set with a pixel as a point (folded) and then as a
// share of the width (open upright), which drew every word, tile and title a quarter to a half larger than Windows
// Phone's and left the lists no air ("elements r too big … not enough space … its too SQUISHED, doesnt fit WP
// conventions at all", 12-23). A wider screen shows MORE at the same size, as Windows Phone's own large phones did (a
// third column of medium tiles), never the same page blown up.
enum WP {
    // One Windows Phone pixel, in points.
    static let px: CGFloat = 0.8
    // Open flat the app is Windows 8.1, not Windows Phone: its pages keep the sizes they had (the app says when; LFMApp).
    nonisolated(unsafe) static var flat: () -> Bool = { false }
    // A length given in Windows Phone pixels.
    static func len(_ pixels: CGFloat) -> CGFloat { (pixels * px).rounded() }
    // A type size given in Windows Phone pixels: never under 15 pt, so the theme's smallest text (18.667 px) and the
    // app's own small lines stay readable. Chrome gets smaller, body text does not get tiny.
    static let leastType: CGFloat = 15
    static func pt(_ pixels: CGFloat) -> CGFloat { flat() ? pixels : max(leastType, (pixels * px).rounded()) }
    // The same on the phone pages whatever the posture now (the table's own values).
    static func phone(_ pixels: CGFloat) -> CGFloat { max(leastType, (pixels * px).rounded()) }

    // The type ramp.
    static let small = phone(18.667)          // 15: PhoneTextSmallStyle, labels under figures
    static let normal = phone(20)             // 16: PhoneTextNormalStyle and PhoneTextSubtleStyle, a list item's second line
    static let medium = phone(22.667)         // 18
    static let mediumLarge = phone(25.333)    // 20: a long name in a list, a step down
    static let large = phone(32)              // 26: PhoneTextLargeStyle, a list item's name; PhoneTextGroupHeaderStyle
    static let extraLarge = phone(42.667)     // 34
    static let title1 = phone(72)             // 58: PhoneTextTitle1Style, a page's title and a pivot's names
    static let sectionHeader = phone(66.667)  // 53: a panorama section's header (fidelity-audit-1214 F7, 67 to 72 px measured)
    static let huge = phone(186.667)          // 149: PhoneTextHugeStyle, the panorama's title

    // Margins and gaps.
    static let margin = len(24)            // 19: content from the screen's edge (12 + 12)
    static let gutter = len(12)            // 10: between tiles, and a cover to its name
    static let pivotTop = len(28)          // 22: a pivot's names to its page's first line (PivotItem's top margin)
    static let sectionTop = len(26)        // 21: a panorama section's header to its items
    static let rowGap = len(20)            // 16: between a list's rows (WP's list items stood 17 to 20 px apart)
    static let section = len(48)           // 38: between a page's sections

    // A list's cover: 64 px. With the row gap a row is 68 pt at the least, well over a 44 pt touch.
    static let rowArt = len(64)            // 51
    // Start's medium tile, 173 px: what a tile is sized toward, the columns counted from the room.
    static let tile = len(173)             // 138
    // How many medium tiles stand across a width: as many as come nearest Windows Phone's own tile, never fewer than two.
    static func columns(_ width: CGFloat, gap: CGFloat = gutter) -> Int {
        max(2, Int(((width + gap) / (tile + gap)).rounded()))
    }
    // The smallest thing he touches (Apple's 44 pt): nothing here goes under it.
    static let touch: CGFloat = 44
}
