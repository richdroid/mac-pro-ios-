import QuickLook
import SwiftUI

// Downloads on the Mac, from the phone (macpro-remote-1214, Richard 12-14: "full access to all the Mac Pro functions as a
// server"). A pushed page from Control's Files card: the folder's files newest first, its folders, each folder one more
// push with the system Back. A file opens in Quick Look, whose Share saves it to the iPhone or sends it on. Fetched over
// Tailscale only, like sending (GET /api/files/list, /api/files/get). What was read last is shown at once, refreshed
// behind; a file fetched before and unchanged opens at once from the phone's copy.

struct MacFolder: Hashable { let path: String; let name: String }

struct MacFolderList: Decodable, Equatable {
    struct Entry: Decodable, Equatable, Identifiable {
        let name: String
        let size: Double?
        let at: Double
        let dir: Bool
        var pkg: Bool?
        var id: String { name }
    }
    let path: String
    let name: String
    var total: Int?
    var denied: Bool?
    let files: [Entry]
}

@MainActor
final class MacFilesStore: ObservableObject {
    static let shared = MacFilesStore()
    // Each folder as last read, so going back into one is instant. Downloads itself is also kept on disk (FeedCache).
    @Published private(set) var lists: [String: MacFolderList] = [:]
    @Published private(set) var readAt: [String: Date] = [:]
    @Published private(set) var away: Set<String> = []
    @Published private(set) var failed: [String: String] = [:]
    // A file being fetched: its path under Downloads and how far (0…1, nil before the first bytes).
    @Published private(set) var fetching: [String: Double?] = [:]
    @Published private(set) var fetchFailed: [String: String] = [:]
    private var misses: [String: MissClock] = [:]

    static func feedPath(_ folder: String) -> String {
        folder.isEmpty ? "/api/files/list" : "/api/files/list?path=" + MacFiles.query(folder)
    }
    static func join(_ folder: String, _ name: String) -> String { folder.isEmpty ? name : folder + "/" + name }

    init() {
        if MacConsole.pose.isEmpty, let d = FeedCache.load(Self.feedPath("")), let l = try? JSONDecoder().decode(MacFolderList.self, from: d) { lists[""] = l }
    }

    func read(_ api: API, _ folder: String) async {
        do {
            let l: MacFolderList? = try await api.macFeed(Self.feedPath(folder), timeout: 15)
            misses[folder, default: MissClock()].hit()
            away.remove(folder)
            guard let l else { failed[folder] = "This Mac’s dashboard needs an update to show its files."; return }
            failed[folder] = nil
            if lists[folder] != l { withAnimation(Motion.quick) { lists[folder] = l } }
            readAt[folder] = Date()
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
        } catch APIError.status(400) {
            failed[folder] = "That folder isn’t there any more."
        } catch {
            if misses[folder, default: MissClock()].miss() { away.insert(folder) }
        }
    }

    // The phone's copy of a file: Caches/MacFiles/<path under Downloads>, dated as the Mac's, so an unchanged file is
    // never fetched twice.
    static func local(_ path: String) -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("MacFiles", isDirectory: true)
        return path.split(separator: "/").reduce(base) { $0.appendingPathComponent(String($1)) }
    }
    static func fresh(_ url: URL, _ e: MacFolderList.Entry) -> Bool {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = a[.size] as? NSNumber, let date = a[.modificationDate] as? Date else { return false }
        return size.doubleValue == (e.size ?? -1) && abs(date.timeIntervalSince1970 * 1000 - e.at) < 1500
    }

    // Fetches one file (or finds the phone's copy) and hands back its URL for Quick Look.
    func fetch(_ api: API, folder: String, entry e: MacFolderList.Entry) async -> URL? {
        let path = Self.join(folder, e.name), dest = Self.local(path)
        if Self.fresh(dest, e) { return dest }
        guard fetching[path] == nil else { return nil }
        fetchFailed[path] = nil
        withAnimation(Motion.quick) { fetching[path] = .some(nil) }
        defer { withAnimation(Motion.quick) { _ = fetching.removeValue(forKey: path) } }
        guard let u = URL(string: "/api/files/get?path=" + MacFiles.query(path), relativeTo: api.base) else { return nil }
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
                fetchFailed[path] = code == 404 ? "That file isn’t on the Mac any more." : code == 401 ? "The Mac didn’t accept this iPhone. Sign in again." : "The Mac couldn’t send it (error \(code))."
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
    var folder: MacFolder? = nil
    @ObservedObject private var store = MacFilesStore.shared
    @State private var look: URL?

    private var path: String { folder?.path ?? "" }
    private var title: String { folder?.name ?? "Downloads" }
    private var list: MacFolderList? { store.lists[path] }
    private var publicLink: Bool { model.route == "public link" }
    private var folders: [MacFolderList.Entry] { (list?.files ?? []).filter(\.dir).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    private var files: [MacFolderList.Entry] { (list?.files ?? []).filter { !$0.dir } }

    @ViewBuilder var filesSection: some View {
        if let l = list {
            if l.denied == true {
                Section { Label("macOS hasn’t let the Mac’s dashboard read this folder.", systemImage: "lock").foregroundStyle(.secondary) }
            } else if l.files.isEmpty {
                Section { Text("Nothing here").foregroundStyle(.secondary) } header: { Text("Files") }
            } else if !files.isEmpty {
                Section {
                    ForEach(files) { e in fileRow(e) }
                } header: { Text("Files") } footer: {
                    if let t = l.total, t > l.files.count { Text("The newest \(l.files.count) of \(t).") }
                }
            }
        } else if let f = store.failed[path] {
            Section { FailText(f) }
        } else if publicLink {
            Section { Label("Files come over Tailscale only. Connect through Tailscale in Settings to see them.", systemImage: "lock.shield").font(.footnote).foregroundStyle(.secondary) }
        } else if !store.away.contains(path) {
            Section { HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Reading \(title)…").foregroundStyle(.secondary) } }
        }
    }
    @ViewBuilder var foldersSection: some View {
        if let l = list, l.denied != true {
            if !folders.isEmpty {
                Section {
                    ForEach(folders) { e in
                        NavigationLink(value: MacFolder(path: MacFilesStore.join(path, e.name), name: e.name)) {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(e.name).lineLimit(1).truncationMode(.middle)
                                    Text(Format.ago(ms: e.at)).font(.footnote).foregroundStyle(.secondary)
                                }
                            } icon: { Image(systemName: "folder.fill").foregroundStyle(macBlue) }
                        }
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
        let p = MacFilesStore.join(path, e.name)
        let progress = store.fetching[p]
        let busy = progress != nil
        return Button {
            guard e.pkg != true, !busy else { return }
            let api = model.api, folder = path
            Task { if let u = await store.fetch(api, folder: folder, entry: e) { look = u } }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: e.pkg == true ? "app.dashed" : MacFiles.symbol(e.name)).foregroundStyle(macBlue).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.name).foregroundStyle(Color.primary).lineLimit(1).truncationMode(.middle)
                    if let f = store.fetchFailed[p] { FailText(f) }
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
        ConsolePage(title: title, place: "macfiles:" + path, away: store.away.contains(path), lastRead: store.readAt[path]) { foldersSection } right: { filesSection }
            .quickLookPreview($look)
            .modifier(FolderDestination(model: model, root: folder == nil))
            .taskInFront(id: path) {
                while !Task.isCancelled {
                    if !model.screenOpen, model.route != "public link" { await store.read(model.api, path) }
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                }
            }
    }
}

// Folders push from the first page only: one destination for the whole stack.
private struct FolderDestination: ViewModifier {
    let model: AppModel
    let root: Bool
    func body(content: Content) -> some View {
        if root { content.navigationDestination(for: MacFolder.self) { MacFilesView(model: model, folder: $0) } } else { content }
    }
}
