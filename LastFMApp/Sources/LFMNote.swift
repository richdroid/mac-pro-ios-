import SwiftUI
import Network

// Whether the phone has a way out at all, so a note can say "you're offline" rather than blame Last.fm.
@MainActor @Observable final class Net {
    static let shared = Net()
    private(set) var online = true
    @ObservationIgnored private let monitor = NWPathMonitor()
    private init() {
        monitor.pathUpdateHandler = { p in
            let on = p.status != .unsatisfied
            Task { @MainActor in if Net.shared.online != on { Net.shared.online = on } }
        }
        monitor.start(queue: DispatchQueue(label: "rotation.net"))
    }
}

// Why a call to Last.fm failed, in his words, for the note under a press.
enum Trouble {
    @MainActor static func why(_ e: Error?) -> String {
        if !Net.shared.online { return "You're offline." }
        if let u = e as? URLError, [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(u.code) { return "You're offline." }
        switch e as? LFMError {
        case .api(9, _), .api(4, _), .noKey: return "Last.fm needs you to connect again, in scrobbling."
        case .api(29, _): return "Last.fm is busy. Try again in a minute."
        case .api(let c, _) where c != 11 && c != 16: return "Last.fm wouldn't take it."
        default: return "Last.fm didn't answer."
        }
    }
}
