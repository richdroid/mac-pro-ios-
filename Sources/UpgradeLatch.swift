import Foundation

// "Started." on the macOS install step, and when it stops being true (12-25). It was set at the press and never taken
// back: when the download then failed, the page went on saying "Started" with the password field gone, and nothing on
// it could start the install again. Plain values, so it's tested without a Mac (ci/upgrade-latch-tests.swift).
enum UpgradeLatch {
    // How long the Mac may take to show the install under way after it took the press, before "Started" is taken back.
    // Long on purpose: taken back too early, the password would be typed into an install that is only slow to begin.
    static let begins: TimeInterval = 600
    enum Word: Equatable { case stands, stopped, neverBegan }
    // `phase` is the Mac's own, read after the press; `sawUnderWay`: any reading since the press showed it under way.
    static func now(phase: String, sawUnderWay: Bool, since: TimeInterval) -> Word {
        if ["downloading", "installing", "patching", "done"].contains(phase) { return .stands }
        if sawUnderWay { return .stopped }
        return since >= begins ? .neverBegan : .stands
    }
    static func say(_ w: Word) -> String? {
        switch w {
        case .stands: return nil
        case .stopped: return "The update stopped before it finished. Enter your password to start it again."
        case .neverBegan: return "The Mac took the request but hasn’t started the update. Enter your password to try again."
        }
    }
}
