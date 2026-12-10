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
    func load() async {
        guard let r = request("", method: "GET") else { loaded = true; failed = true; return }
        struct Answer: Decodable { var pins: [Pin]? }
        do {
            let (data, resp) = try await URLSession.shared.data(for: r)
            guard (resp as? HTTPURLResponse)?.statusCode == 200, let a = try? JSONDecoder().decode(Answer.self, from: data), let list = a.pins else { throw URLError(.badServerResponse) }
            if list != pins { withAnimation(.snappy) { pins = list } }
            failed = false
        } catch is CancellationError {
            return
        } catch { failed = true }
        loaded = true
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

// The Pinned section on Tinker: each row opens its article in Safari; swipe a row to take it off.
struct PinnedSection: View {
    @ObservedObject private var store = PinStore.shared
    @Environment(\.colorScheme) private var scheme
    @Binding var reading: ReaderItem?
    var dark: Bool { scheme == .dark }
    static let ago: RelativeDateTimeFormatter = { let f = RelativeDateTimeFormatter(); f.unitsStyle = .short; return f }()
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
                Button {
                    if let u = URL(string: p.url), u.scheme?.hasPrefix("http") == true { reading = ReaderItem(url: u) }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(p.title).font(.body.weight(.semibold)).multilineTextAlignment(.leading).lineLimit(3)
                        Text("\(p.source) · \(Self.ago.localizedString(for: p.when, relativeTo: Date()))").font(.footnote).foregroundStyle(ChumbyPalette.sub(dark))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) { Haptic.fire(.tick); store.remove(p) } label: { Label("Remove", systemImage: "trash") }
                }
                .accessibilityHint("Opens the article")
            }
        } header: { SectionHead(icon: "pin.fill", text: "Pinned to read") }
    }
}
