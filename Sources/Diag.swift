import Foundation

// Branch status-smooth-1202's profiling only, removed before it merges: each switch turns off one suspect for the CI
// films (launch arguments, read in Debug and Release alike).
enum Diag {
    static let d = UserDefaults.standard
    // Set, and NO: a launch argument arrives as the string "NO", which bool(forKey:) reads.
    static func off(_ k: String) -> Bool { d.object(forKey: k) != nil && !d.bool(forKey: k) }
    static let mask = d.bool(forKey: "diagMask")                       // the old full-page masks instead of overlays
    static let noSlide = off("diagSlide")  // the charts drawn as they come
    static let noBar = off("diagBar")      // no tab bar (no glass over the page)
    static let noLive = off("diagLive")    // no live readings, the full status only
}
