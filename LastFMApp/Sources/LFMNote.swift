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

// (The pages builder's own copy of the shared PressNote until the merge: LFMTheme.swift has the one to keep.)
// The short note when something he pressed didn't go through: Windows Phone's toast, a band of the accent across the very
// top of the screen, one or two lines, gone by itself. It takes no touches, so nothing under it is ever blocked. It fades
// (WinJS fadeIn 250 ms, fadeOut 167 ms, linear): no source gives the phone's own toast timings (animation-sources.md).
@MainActor @Observable final class PressNote {
    static let shared = PressNote()
    private(set) var text: String?
    @ObservationIgnored private var count = 0
    static func show(_ t: String) { shared.say(t) }
    private func say(_ t: String) {
        count += 1
        let mine = count
        withAnimation(.linear(duration: W8.fadeIn)) { text = t }
        #if canImport(UIKit)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        UIAccessibility.post(notification: .announcement, argument: t)
        HitchLog.shared.note("note " + t)
        #endif
        Task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            if count == mine { withAnimation(.linear(duration: W8.fadeOut)) { text = nil } }
        }
    }
}
struct PressNoteBar: View {
    var body: some View {
        Group {
            if let t = PressNote.shared.text {
                Text(t).font(.zune(size: 19)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, S.margin).padding(.vertical, 12)
                    .background { Rectangle().fill(S.accent).ignoresSafeArea(edges: [.top, .horizontal]) }
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
    }
}
