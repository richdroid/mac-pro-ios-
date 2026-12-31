import Foundation
#if canImport(UIKit)
import UIKit

// The app's memory budget (warden #92: iOS closed it six times in a day on 12-02): 180 MB at its highest, in any posture,
// measured as iOS judges it (phys_footprint). Runs 179 and 180 peaked at 69-141 MB folded and up to 161 MB on the inner
// display. Past 140 MB the decoded pictures no view is showing are let go (they come back from the disk cache when asked)
// and fewer are kept until it is under 110 again, so the budget is met by the app before iOS asks. What it holds suspended
// is the picture store's own rule (emptied as the app goes to the back, LFMArt.swift).
// Both homes kept alive for a faster fold (#40's open question) is not done: the second one would hold its own live tiles,
// pictures and layers (15-30 MB on the inner display, on top of 161) and be laid out again at every change of data, twice
// the main-thread work of a poll, to save a build the fold now does during the system's own turn (PostureStill).
@MainActor final class MemoryBudget {
    static let shared = MemoryBudget()
    static let budget = 180.0, high = 140.0, low = 110.0
    // Above this nothing is made ready unasked (OffscreenWarm). No source: own.
    static let roomFor = 125.0
    private var watch: Task<Void, Never>?
    private var tight = false
    private var peak = 0.0
    func start() {
        guard watch == nil else { return }
        watch = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                self?.look()
            }
        }
    }
    private func look() {
        let mb = HitchLog.footprintMB()
        if mb > peak + 5 { peak = mb; if mb > Self.budget { HitchLog.shared.note(String(format: "memory OVER BUDGET %.0f of %.0f MB", mb, Self.budget)) } }
        if !tight, mb > Self.high {
            tight = true
            ArtStore.shared.keep(megabytes: 20)
            HitchLog.shared.note(String(format: "memory %.0f of %.0f MB: pictures let go", mb, Self.budget))
        } else if tight, mb < Self.low {
            tight = false
            ArtStore.shared.keep(megabytes: 60)
        }
    }
}
#endif
