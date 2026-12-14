import QuickLook
import SwiftUI

// Downloads on the Mac, from the phone (macpro-remote-1214, Richard 12-14: "full access to all the Mac Pro functions as a
// server"). A pushed page from Control's Files card: the folder's files newest first, its folders, each folder one more
// push with the system Back. A file opens in Quick Look, whose Share saves it to the iPhone or sends it on. Fetched over
// Tailscale only, like sending (GET /api/files/list, /api/files/get). What was read last is shown at once, refreshed
// behind; a file fetched before and unchanged opens at once from the phone's copy.

// A place on the Mac (Downloads, Desktop, Documents) and a folder under it, as the bridge names them.
struct MacFolder: Hashable, Identifiable {
    let place: String
    let path: String
    let name: String
    var id: String { MacFilesStore.key(place, path) }
    static let places: [(id: String, name: String, symbol: String)] = [("downloads", "Downloads", "arrow.down.circle"), ("desktop", "Desktop", "menubar.dock.rectangle"), ("documents", "Documents", "doc")]
    static func root(_ place: String) -> MacFolder { MacFolder(place: place, path: "", name: places.first { $0.id == place }?.name ?? "Downloads") }
}

struct MacFolderList: Codable, Equatable {
    struct Entry: Codable, Equatable, Identifiable {
        let name: String
        let size: Double?
        let at: Double
        let dir: Bool
        var pkg: Bool?
        var id: String { name }
    }
    var place: String?
    let path: String
    let name: String
    var total: Int?
    var denied: Bool?
    // macOS is asking on the Mac's screen whether the dashboard may read this place (or was, and nobody answered).
    var asking: Bool?
    let files: [Entry]
}

@MainActor
final class MacFilesStore: ObservableObject {
    static let shared = MacFilesStore()
    // Each folder as last read, so going back into one is instant. Each place's top is also kept on disk.
    @Published private(set) var lists: [String: MacFolderList] = [:]
    @Published private(set) var readAt: [String: Date] = [:]
    @Published private(set) var away: Set<String> = []
    @Published private(set) var failed: [String: String] = [:]
    // A file being fetched: its key and how far (0…1, nil before the first bytes).
    @Published private(set) var fetching: [String: Double?] = [:]
    @Published private(set) var fetchFailed: [String: String] = [:]
    private var misses: [String: MissClock] = [:]

    nonisolated static func key(_ place: String, _ path: String) -> String { path.isEmpty ? place : place + "/" + path }
    static func feedPath(_ place: String, _ folder: String) -> String {
        if place == "downloads", folder.isEmpty { return "/api/files/list" }
        return "/api/files/list?place=" + place + (folder.isEmpty ? "" : "&path=" + MacFiles.query(folder))
    }
    static func diskKey(_ place: String) -> String { "/api/files/list/" + place }
    static func join(_ folder: String, _ name: String) -> String { folder.isEmpty ? name : folder + "/" + name }

    init() {
        guard MacConsole.pose.isEmpty else { return }
        for p in MacFolder.places.map(\.id) {
            if let d = FeedCache.load(Self.diskKey(p)), let l = try? JSONDecoder().decode(MacFolderList.self, from: d) { lists[p] = l }
        }
    }

    func read(_ api: API, _ f: MacFolder) async {
        let k = f.id
        do {
            let l: MacFolderList? = try await api.macFeed(Self.feedPath(f.place, f.path), timeout: 15)
            misses[k, default: MissClock()].hit()
            away.remove(k)
            guard let l else { failed[k] = "This Mac’s dashboard needs an update to show its files."; return }
            failed[k] = nil
            if lists[k] != l { withAnimation(Motion.quick) { lists[k] = l } }
            readAt[k] = Date()
            if f.path.isEmpty, let d = try? JSONEncoder().encode(l) { FeedCache.save(Self.diskKey(f.place), d) }
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
        } catch APIError.status(400) {
            failed[k] = "That folder isn’t there any more."
        } catch {
            if misses[k, default: MissClock()].miss() { away.insert(k) }
        }
    }

    // The phone's copy of a file: Caches/MacFiles/<path under Downloads>, dated as the Mac's, so an unchanged file is
    // never fetched twice.
    static func local(_ place: String, _ path: String) -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("MacFiles", isDirectory: true)
        return path.split(separator: "/").reduce(base.appendingPathComponent(place, isDirectory: true)) { $0.appendingPathComponent(String($1)) }
    }
    static func fresh(_ url: URL, _ e: MacFolderList.Entry) -> Bool {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = a[.size] as? NSNumber, let date = a[.modificationDate] as? Date else { return false }
        return size.doubleValue == (e.size ?? -1) && abs(date.timeIntervalSince1970 * 1000 - e.at) < 1500
    }

    // Fetches one file (or finds the phone's copy) and hands back its URL for Quick Look.
    func fetch(_ api: API, folder f: MacFolder, entry e: MacFolderList.Entry) async -> URL? {
        let rel = Self.join(f.path, e.name), path = Self.key(f.place, rel), dest = Self.local(f.place, rel)
        if Self.fresh(dest, e) { return dest }
        guard fetching[path] == nil else { return nil }
        fetchFailed[path] = nil
        withAnimation(Motion.quick) { fetching[path] = .some(nil) }
        defer { withAnimation(Motion.quick) { _ = fetching.removeValue(forKey: path) } }
        guard let u = URL(string: "/api/files/get?place=" + f.place + "&path=" + MacFiles.query(rel), relativeTo: api.base) else { return nil }
        var r = URLRequest(url: u)
        r.cachePolicy = .reloadIgnoringLocalCacheData
        // Without a byte for a minute it has stalled; a big file keeps going as long as bytes move.
        r.timeoutInterval = 60
        do {
            let (tmp, code) = try await download(api.session, r) { [weak self] p in
                Task { @MainActor in if self?.fetching[path] != nil { self?.fetching[path] = .some(p) } }
            }
            guard code == 200 else {
                try? FileManager.default.removeItem(at: tmp)
                fetchFailed[path] = code == 404 ? "That file isn’t on the Mac any more." : code == 403 ? "macOS hasn’t let the Mac’s dashboard into this folder yet." : code == 401 ? "The Mac didn’t accept this iPhone. Sign in again." : "The Mac couldn’t send it (error \(code))."
                return nil
            }
            let fm = FileManager.default
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.removeItem(at: dest)
            try fm.moveItem(at: tmp, to: dest)
            try? fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: e.at / 1000)], ofItemAtPath: dest.path)
            return dest
        } catch is CancellationError {
            return nil
        } catch {
            fetchFailed[path] = MacFiles.unreachable(error) ? Phrase.macAway : "The file didn’t arrive. Try again."
            return nil
        }
    }

    // A download task with its progress read four times a second; the file is moved out of the system's temporary place
    // before the handler returns.
    private nonisolated func download(_ session: URLSession, _ r: URLRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> (URL, Int) {
        let holder = TaskBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<(URL, Int), Error>) in
                let t = session.downloadTask(with: r) { url, resp, err in
                    holder.watch?.cancel()
                    if let err { c.resume(throwing: (err as? URLError)?.code == .cancelled ? CancellationError() : err); return }
                    guard let url else { c.resume(throwing: URLError(.badServerResponse)); return }
                    let keep = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    do { try FileManager.default.moveItem(at: url, to: keep) } catch { c.resume(throwing: error); return }
                    c.resume(returning: (keep, (resp as? HTTPURLResponse)?.statusCode ?? 0))
                }
                holder.task = t
                holder.watch = Task.detached {
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        if t.countOfBytesExpectedToReceive > 0 { progress(Double(t.countOfBytesReceived) / Double(t.countOfBytesExpectedToReceive)) }
                    }
                }
                t.resume()
            }
        } onCancel: { holder.task?.cancel() }
    }
    private final class TaskBox: @unchecked Sendable { var task: URLSessionDownloadTask?; var watch: Task<Void, Never>? }
}

struct MacFilesView: View {
    let model: AppModel
    let folder: MacFolder
    @ObservedObject private var store = MacFilesStore.shared
    @State private var look: URL?
    @State private var open: MacFolder?

    private var key: String { folder.id }
    private var list: MacFolderList? { store.lists[key] }
    private var publicLink: Bool { model.route == "public link" }
    private var folders: [MacFolderList.Entry] { (list?.files ?? []).filter(\.dir).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    private var files: [MacFolderList.Entry] { (list?.files ?? []).filter { !$0.dir } }
    private var placeName: String { MacFolder.root(folder.place).name }

    // Desktop and Documents until he lets the dashboard in, in System Settings (we never change it for him).
    @ViewBuilder var deniedNote: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text("macOS hasn’t let the Mac’s dashboard into \(placeName) yet.")
                    Text(list?.asking == true ? "If the Mac asks whether “node” may read \(placeName), choose Allow. Or on the Mac: System Settings › Privacy & Security › Files and Folders › node › \(placeName)."
                         : "On the Mac: System Settings › Privacy & Security › Files and Folders › node › \(placeName).")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } icon: { Image(systemName: "lock").foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder var filesSection: some View {
        if let l = list {
            if l.denied == true {
                deniedNote
            } else if l.files.isEmpty {
                Section { Text("Nothing here").foregroundStyle(.secondary) } header: { Text("Files") }
            } else if !files.isEmpty {
                Section {
                    ForEach(files) { e in fileRow(e) }
                } header: { Text("Files") } footer: {
                    if let t = l.total, t > l.files.count { Text("The newest \(l.files.count) of \(t).") }
                }
            }
        } else if let f = store.failed[key] {
            Section { FailText(f) }
        } else if publicLink {
            Section { Label("Files come over Tailscale only. Connect through Tailscale in Settings to see them.", systemImage: "lock.shield").font(.footnote).foregroundStyle(.secondary) }
        } else if !store.away.contains(key) {
            Section { HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Reading \(folder.name)…").foregroundStyle(.secondary) } }
        }
    }
    @ViewBuilder var foldersSection: some View {
        if let l = list, l.denied != true {
            if !folders.isEmpty {
                Section {
                    ForEach(folders) { e in
                        Button { open = MacFolder(place: folder.place, path: MacFilesStore.join(folder.path, e.name), name: e.name) } label: {
                            HStack {
                                Label {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(e.name).foregroundStyle(Color.primary).lineLimit(1).truncationMode(.middle)
                                        Text(Format.ago(ms: e.at)).font(.footnote).foregroundStyle(.secondary)
                                    }
                                } icon: { Image(systemName: "folder.fill").foregroundStyle(macBlue) }
                                Spacer(minLength: 8)
                                RowChevron()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("files.folder.\(e.name)")
                    }
                } header: { Text("Folders") }
            } else {
                // Open flat with no folders, the left pane still says what the folder holds.
                Section {
                    LabeledContent("Files", value: "\(files.count)")
                    LabeledContent("Size", value: MacFiles.bytes(files.reduce(0) { $0 + ($1.size ?? 0) }))
                    if let n = files.first { LabeledContent("Newest", value: Format.ago(ms: n.at)) }
                } header: { Text("On the Mac") }
                .monospacedDigit()
            }
        }
    }

    func fileRow(_ e: MacFolderList.Entry) -> some View {
        let k = MacFilesStore.key(folder.place, MacFilesStore.join(folder.path, e.name))
        let progress = store.fetching[k]
        let busy = progress != nil
        return Button {
            guard e.pkg != true, !busy else { return }
            let api = model.api, f = folder
            Task { if let u = await store.fetch(api, folder: f, entry: e) { look = u } }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: e.pkg == true ? "app.dashed" : MacFiles.symbol(e.name)).foregroundStyle(macBlue).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.name).foregroundStyle(Color.primary).lineLimit(1).truncationMode(.middle)
                    if let f = store.fetchFailed[k] { FailText(f) }
                    else { Text(e.pkg == true ? "Opens on the Mac only · \(Format.ago(ms: e.at))" : "\(MacFiles.bytes(e.size ?? 0)) · \(Format.ago(ms: e.at))").font(.footnote).foregroundStyle(.secondary).monospacedDigit() }
                }
                Spacer(minLength: 8)
                if let v = progress {
                    if let v { ProgressView(value: v).progressViewStyle(.circular).controlSize(.small).accessibilityLabel("Fetching") }
                    else { ProgressView().controlSize(.small).accessibilityLabel("Fetching") }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(e.pkg == true)
        .accessibilityIdentifier("files.file.\(e.name)")
    }

    var body: some View {
        ConsolePage(title: folder.name, place: "macfiles:" + key, away: store.away.contains(key), lastRead: store.readAt[key]) { foldersSection } right: { filesSection }
            // Quick Look over the page, as Files does: its own Done, and Share to save to the iPhone.
            .modifier(LookCover(look: $look))
            // Each level pushes the next itself, as the app's other pages do (a value link found no destination: CI 18a1e56).
            .navigationDestination(item: $open) { MacFilesView(model: model, folder: $0) }
            .taskInFront(id: key) {
                while !Task.isCancelled {
                    if !model.screenOpen, model.route != "public link" { await store.read(model.api, folder) }
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                }
            }
    }
}

struct LookItem: Identifiable { let url: URL; var id: String { url.path } }
private struct LookCover: ViewModifier {
    @Binding var look: URL?
    func body(content: Content) -> some View {
        #if os(iOS)
        content.fullScreenCover(item: Binding(get: { look.map(LookItem.init) }, set: { look = $0?.url })) { QuickLookView(url: $0.url).ignoresSafeArea() }
        #else
        content
        #endif
    }
}

// One file in Quick Look, in a navigation controller so it has its title bar, Done and Share.
#if canImport(UIKit)
struct QuickLookView: UIViewControllerRepresentable {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL; let done: () -> Void
        init(_ url: URL, done: @escaping () -> Void) { self.url = url; self.done = done }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
        @objc func close() { done() }
    }
    func makeCoordinator() -> Coordinator { Coordinator(url) { dismiss() } }
    func makeUIViewController(context: Context) -> UINavigationController {
        let ql = QLPreviewController()
        ql.dataSource = context.coordinator
        ql.navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: context.coordinator, action: #selector(Coordinator.close))
        return UINavigationController(rootViewController: ql)
    }
    func updateUIViewController(_ nav: UINavigationController, context: Context) {
        guard context.coordinator.url != url else { return }
        context.coordinator.url = url
        (nav.viewControllers.first as? QLPreviewController)?.reloadData()
    }
}
#else
struct QuickLookView: View { let url: URL; var body: some View { EmptyView() } }
#endif
