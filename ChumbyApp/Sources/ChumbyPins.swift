import SwiftUI
#if canImport(SafariServices) && canImport(UIKit)
import SafariServices
#endif

// Pinned articles (Richard, 12-08: "instead of the email, just have a section of the app dedicated to articles that I've
// pinned as me wanting to read in the widget"). "Pin for later" on a Chumby news widget sends the article to the Mac
// (mac-dash chumby-pins.js, an append-only list); this reads them back, newest first, and takes one off.
struct Pin: Decodable, Identifiable, Equatable {
    let id: String, source: String, title: String, url: String
    let t: Double
    var when: Date { Date(timeIntervalSince1970: t / 1000) }
}

@MainActor final class PinStore: ObservableObject {
    static let shared = PinStore()
    @Published private(set) var pins: [Pin] = []
    @Published private(set) var loaded = false
    @Published private(set) var failed = false
    private func request(_ path: String, method: String) -> URLRequest? {
        guard let base = URL(string: MacMusic.address), let host = base.host,
              let url = URL(string: MacMusic.address.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/api/chumby/pins" + path) else { return nil }
        var r = URLRequest(url: url); r.httpMethod = method; r.timeoutInterval = 15; r.cachePolicy = .reloadIgnoringLocalCacheData
        r.setValue("\(base.scheme ?? "https")://\(host)\(base.port.map { ":\($0)" } ?? "")", forHTTPHeaderField: "Origin")
        r.setValue("1", forHTTPHeaderField: "x-dash")
        return r
    }
    // Asked until it answers (Richard, 12-14, at 3:07 PM: "why cant pinned articles reach the mac pro rn"; it was one try,
    // and a launch while Tailscale was still waking left "Can't reach the Mac" up for good). Asked again every 2 s, and only
    // once nothing has answered for `MacMusic.patience` is it said; then asked on every 5 s while Tinker is open. Each
    // call takes over from the one before; Tinker calls it as it appears and as the app comes to the front.
    private var asking = 0
    func load() async {
        asking += 1
        let mine = asking, began = Date()
        // A new ask has its own patience: an earlier one's "Can't reach the Mac" goes back to looking (gate 12-14).
        if failed { failed = false; loaded = pins.isEmpty ? false : loaded }
        while !Task.isCancelled, mine == asking {
            if await fetch() { return }
            if Task.isCancelled || mine != asking { return }
            if Date().timeIntervalSince(began) >= MacMusic.patience {
                if !failed { failed = true }
                if !loaded { loaded = true }
            }
            try? await Task.sleep(nanoseconds: (failed ? 5 : 2) * 1_000_000_000)
        }
    }
    // Pull to refresh: one ask. A miss says nothing; the patient ask above is still going.
    func refresh() async { _ = await fetch() }
    // One ask: true once the Mac has answered with the list.
    private func fetch() async -> Bool {
        guard let r = request("", method: "GET") else { return false }
        struct Answer: Decodable { var pins: [Pin]? }
        guard let (data, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200,
              let a = try? JSONDecoder().decode(Answer.self, from: data), let list = a.pins else { return false }
        if list != pins { withAnimation(.snappy) { pins = list } }
        if failed { failed = false }
        if !loaded { loaded = true }
        return true
    }
    func remove(_ p: Pin) {
        withAnimation(.snappy) { pins.removeAll { $0.id == p.id } }
        guard let r = request("/" + p.id, method: "DELETE") else { return }
        Task { _ = try? await URLSession.shared.data(for: r) }
    }
}

#if canImport(SafariServices) && canImport(UIKit)
struct ReaderSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}
#endif
struct ReaderItem: Identifiable { let url: URL; var id: String { url.absoluteString } }

// The Pinned section on Tinker: each row opens its article in Safari. Taken off the way every list in the app is (11-18):
// Edit in the heading, the red disc at the row's start, never a swipe (it was a swipe, 12-08; polish 12-15).
struct PinnedSection: View {
    @ObservedObject private var store = PinStore.shared
    @Environment(\.colorScheme) private var scheme
    @Binding var reading: ReaderItem?
    @State private var editing = false
    // A pin being taken off: its words fade first, then the row closes, so the next row never slides over them.
    @State private var leaving: Set<String> = []
    var dark: Bool { scheme == .dark }
    // How long ago, in the app's own units ("22 min ago", "3 h ago", "Yesterday", "3 days ago"), never the formatter's
    // "3 hr. ago" with its full stops (polish 12-15).
    static func ago(_ d: Date, now: Date = Date()) -> String {
        let s = max(now.timeIntervalSince(d), 0)
        if s < 60 { return "Just now" }
        if s < 3600 { return "\(Int(s / 60)) min ago" }
        if s < 86400 { return "\(Int(s / 3600)) h ago" }
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: d), to: Calendar.current.startOfDay(for: now)).day ?? 0
        if days <= 1 { return "Yesterday" }
        if days < 7 { return "\(days) days ago" }
        return d.formatted(.dateTime.month(.abbreviated).day())
    }
    var body: some View {
        Section {
            if store.pins.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.loaded ? (store.failed ? "Can’t reach the Mac" : "Nothing pinned yet") : "Looking for your pins…").font(.body.weight(.semibold))
                    Text(store.failed ? "Your pinned articles show here when it answers." : "Tap Pin for later on a news widget on the Chumby, and the article waits here.")
                        .font(.footnote).foregroundStyle(ChumbyPalette.sub(dark))
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
            }
            ForEach(store.pins) { p in
                // No spacing of its own: the words sit where the heading's glyph and "Nothing pinned yet" start, and the
                // disc's room (37 pt with its gap) opens only in Edit.
                HStack(spacing: 0) {
                    LeadingRemove(editing: editing, label: "Remove \(p.title)") {
                        withAnimation(.easeOut(duration: 0.14)) { _ = leaving.insert(p.id) }
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 150_000_000)
                            store.remove(p)
                            leaving.remove(p.id)
                            if store.pins.isEmpty { withAnimation(.snappy) { editing = false } }
                        }
                    }
                    .padding(.trailing, editing ? -7 : 0)
                    Button {
                        if let u = URL(string: p.url), u.scheme?.hasPrefix("http") == true { reading = ReaderItem(url: u) }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(p.title).font(.body.weight(.semibold)).multilineTextAlignment(.leading).lineLimit(3)
                            Text("\(p.source) · \(Self.ago(p.when))").font(.footnote).foregroundStyle(ChumbyPalette.sub(dark))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 3)
                        // The column keeps one width in and out of Edit (the disc's 37 pt are held at its end at rest), so
                        // Edit and Done slide the words across and never wrap a headline again mid-move.
                        .padding(.trailing, editing ? 0 : 37)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    // While editing, a tap on the words opens nothing: only the disc acts.
                    .allowsHitTesting(!editing)
                    .accessibilityHint(editing ? "" : "Opens the article")
                }
                // The disc goes with the words, so no lone disc shows and none fades over the next row's (gate B, 12-15).
                .opacity(leaving.contains(p.id) ? 0 : 1)
            }
        } header: { EditHead(icon: "pin.fill", text: "Pinned to read", editing: $editing, shown: !store.pins.isEmpty) }
    }
}
