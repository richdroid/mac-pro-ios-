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
        // The Mac can draw a small picture of it (images and PDFs).
        var thumb: Bool?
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
    private var reading: Set<String> = []
    // The one fetch under way (a second tap on its row stops it; a tap on another row replaces it).
    private var fetchTask: (key: String, task: Task<Void, Never>)?
    // Small pictures of images and PDFs, as the Mac drew them.
    let thumbs = NSCache<NSString, UIImageBox>()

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

    func read(_ api: API, _ f: MacFolder, ask: Bool = false) async {
        let k = f.id
        do {
            let l: MacFolderList? = try await api.macFeed(Self.feedPath(f.place, f.path) + (ask ? (f.path.isEmpty && f.place == "downloads" ? "?ask" : "&ask") : ""), timeout: 15)
            misses[k, default: MissClock()].hit()
            away.remove(k)
            guard let l else { failed[k] = "This Mac’s dashboard needs an update to show its files."; return }
            failed[k] = nil
            // A first arrival is simply there (no fade over a ghost of the waiting row: gate 12-14); later changes move.
            if lists[k] == nil { lists[k] = l } else if lists[k] != l { withAnimation(Motion.quick) { lists[k] = l } }
            readAt[k] = Date()
            if f.path.isEmpty, let d = try? JSONEncoder().encode(l) { FeedCache.save(Self.diskKey(f.place), d) }
            // Its folders read ahead, so opening one lands on its list.
            for e in l.files.filter(\.dir).prefix(8) {
                let sub = MacFolder(place: f.place, path: Self.join(f.path, e.name), name: e.name)
                if lists[sub.id] == nil, !reading.contains(sub.id) { reading.insert(sub.id); Task { await read(api, sub); reading.remove(sub.id) } }
            }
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

    // His tap on a file: fetch it and hand it to Quick Look; on the row being fetched, stop.
    func tap(_ api: API, folder f: MacFolder, entry e: MacFolderList.Entry, open: @escaping (URL) -> Void) {
        let k = Self.key(f.place, Self.join(f.path, e.name))
        if let t = fetchTask { t.task.cancel(); fetchTask = nil; if t.key == k { return } }
        let task = Task { if let u = await fetch(api, folder: f, entry: e), !Task.isCancelled { open(u) } }
        fetchTask = (k, task)
    }
    func openOnMac(_ api: API, folder f: MacFolder, entry e: MacFolderList.Entry) async -> MacActionResult? {
        try? await api.macDo("/api/files/open", ["place": f.place, "path": Self.join(f.path, e.name)], timeout: 20)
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

final class UIImageBox { let image: Image; init(_ i: Image) { image = i } }

extension MacFilesStore {
    // The Mac's small picture of an image or PDF, kept for the session.
    func thumb(_ api: API, folder f: MacFolder, entry e: MacFolderList.Entry) async -> Image? {
        let rel = Self.join(f.path, e.name), key = "\(f.place)/\(rel)|\(e.at)" as NSString
        if let b = thumbs.object(forKey: key) { return b.image }
        // Kept on disk too, so a page opened again draws its pictures at once.
        let file = Self.thumbFile(key as String)
        var d: Data
        if let kept = try? Data(contentsOf: file) { d = kept }
        else {
            guard let u = URL(string: "/api/files/thumb?place=" + f.place + "&path=" + MacFiles.query(rel), relativeTo: api.base) else { return nil }
            var r = URLRequest(url: u); r.timeoutInterval = 15
            guard let (got, resp) = try? await api.session.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            d = got
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: file, options: .atomic)
        }
        #if canImport(UIKit)
        guard let ui = UIImage(data: d) else { return nil }
        let img = Image(uiImage: ui)
        #else
        let img = Image(systemName: "photo"); _ = d
        #endif
        thumbs.setObject(UIImageBox(img), forKey: key)
        return img
    }
    nonisolated static func thumbFile(_ key: String) -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("MacThumbs", isDirectory: true)
        let name = key.unicodeScalars.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1.value)) &* 1099511628211 }
        return base.appendingPathComponent(String(name, radix: 16) + ".jpg")
    }
    // Whether this picture is already on the phone (memory or disk): drawn at once, else faded in when it lands.
    func hasThumb(_ f: MacFolder, _ e: MacFolderList.Entry) -> Bool {
        let key = "\(f.place)/\(Self.join(f.path, e.name))|\(e.at)"
        return thumbs.object(forKey: key as NSString) != nil || FileManager.default.fileExists(atPath: Self.thumbFile(key).path)
    }
    // Dates as Finder gives them: "Today 22:14", "Yesterday 22:14", "Dec 13", "Dec 13, 2025".
    nonisolated static func when(_ ms: Double) -> String {
        let d = Date(timeIntervalSince1970: ms / 1000), c = Calendar.current
        let time = d.formatted(date: .omitted, time: .shortened)
        if c.isDateInToday(d) { return "Today \(time)" }
        if c.isDateInYesterday(d) { return "Yesterday \(time)" }
        if c.isDate(d, equalTo: Date(), toGranularity: .year) { return d.formatted(.dateTime.month(.abbreviated).day()) }
        return d.formatted(.dateTime.month(.abbreviated).day().year())
    }
}

// A row's picture: the Mac's thumbnail when it has one, else the kind's glyph; one frame for folders and files.
private struct FileIcon: View {
    let model: AppModel
    let folder: MacFolder
    let entry: MacFolderList.Entry
    @State private var image: Image?
    static let side: CGFloat = 34
    var body: some View {
        Group {
            if let image, entry.pkg == true { image.resizable().scaledToFit() }   // an app's own icon keeps its shape
            else if let image { image.resizable().scaledToFill().frame(width: Self.side, height: Self.side).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous)) }
            else { Image(systemName: entry.dir ? "folder.fill" : entry.pkg == true ? "app.fill" : MacFiles.symbol(entry.name)).font(.title3).foregroundStyle(macBlue) }
        }
        .frame(width: Self.side, height: Self.side)
        .task(id: entry.at) {
            guard entry.thumb == true, image == nil else { return }
            let kept = MacFilesStore.shared.hasThumb(folder, entry)
            if let i = await MacFilesStore.shared.thumb(model.api, folder: folder, entry: entry) {
                if kept { image = i } else { withAnimation(.easeIn(duration: 0.2)) { image = i } }
            }
        }
        .accessibilityHidden(true)
    }
}

struct MacFilesView: View {
    let model: AppModel
    let folder: MacFolder
    @ObservedObject private var store = MacFilesStore.shared
    @Environment(\.paneLayout) private var panes
    @State private var look: URL?
    @State private var open: MacFolder?
    @State private var opening: String?
    @State private var asking = false
    @State private var said: (name: String, text: String, ok: Bool)?
    // The Files card's rows start on a whole pixel. Above them sit text heights (the title, the "Files" heading) that
    // leave the first row a fraction of a pixel off; cells at x.5 px then round either way, one a pixel up and the next
    // down, and the page shows as a 1 px black line across the card (CI 4c0481e, b6a7d55, 590cc5b: rows 216, 216, 215 px
    // apart, the line after the next). The heading takes that fraction above it, measured once with the card at rest.
    @State private var rowNudge: CGFloat?
    @Environment(\.displayScale) private var displayScale
    private var firstRowID: String? { (panes ? files.first : folders.first ?? files.first)?.id }

    private var key: String { folder.id }
    private var list: MacFolderList? { store.lists[key] }
    private var publicLink: Bool { model.route == "public link" }
    private var folders: [MacFolderList.Entry] { (list?.files ?? []).filter(\.dir).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    private var files: [MacFolderList.Entry] { (list?.files ?? []).filter { !$0.dir } }
    private var placeName: String { MacFolder.root(folder.place).name }

    // Until macOS lets the dashboard in (he allows it on the Mac; we never change it for him): one plain line and what
    // he can do about it here.
    @ViewBuilder var deniedNote: some View {
        Section {
            Label("The Mac needs your OK to show \(placeName).", systemImage: "lock").foregroundStyle(Color.primary)
            Button { ask() } label: {
                HStack { Label(asking || list?.asking == true ? "Asking…" : "Ask the Mac", systemImage: "questionmark.bubble"); Spacer(); if asking { ProgressView().controlSize(.small) } }
            }
            .disabled(asking || list?.asking == true)
            .accessibilityIdentifier("files.ask")
            Button { model.openScreen() } label: { Label("Open Screen to choose Allow", systemImage: "macwindow") }
        }
    }
    func ask() {
        asking = true
        let api = model.api, f = folder
        Task { await store.read(api, f, ask: true); asking = false }
    }

    // Open flat, the left pane: what the place holds, then its folders, in one card.
    @ViewBuilder var leftPane: some View {
        if let l = list {
            if l.denied == true { deniedNote }
            else {
                Section {
                    LabeledContent("Files", value: "\(files.count)")
                    LabeledContent("Size", value: MacFiles.bytes(files.reduce(0) { $0 + ($1.size ?? 0) }))
                    if let n = l.files.first { LabeledContent("Newest", value: MacFilesStore.when(n.at)) }
                    ForEach(folders) { e in folderRow(e) }
                }
                .monospacedDigit()
            }
        } else { waiting }
    }
    // The files (and, in one column, the folders above them).
    @ViewBuilder var filesPane: some View {
        if let l = list {
            if l.denied == true {
                // Said once: open flat the left pane's card has it (gate 12-14: three sayings of one thing).
                if !panes { deniedNote }
            }
            else if l.files.isEmpty {
                Section { Text("Nothing here").foregroundStyle(.secondary) }
            } else if panes && files.isEmpty {
                Section { Text("No files here, only folders").foregroundStyle(.secondary) } header: { Text("Files") }
            } else {
                Section {
                    if !panes { ForEach(folders) { e in folderRow(e) } }
                    ForEach(files) { e in fileRow(e) }
                } header: { Text("Files").padding(.top, rowNudge ?? 0) } footer: {
                    if let t = l.total, t > l.files.count { Text("The newest \(l.files.count) of \(t).") }
                }
            }
        } else if !panes { waiting }
    }
    @ViewBuilder var waiting: some View {
        if let f = store.failed[key] { Section { FailText(f) } }
        else if publicLink { Section { Label("Files come over Tailscale only. Connect through Tailscale in Settings to see them.", systemImage: "lock.shield").font(.footnote).foregroundStyle(.secondary) } }
        else if !store.away.contains(key) { Section { HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Reading \(folder.name)…").foregroundStyle(.secondary) } } }
    }

    // One shape for folders and files: the 34 pt picture, the name on up to two lines, its line under it.
    func rowBody(_ e: MacFolderList.Entry, detail: String, fail: String? = nil, trailing: AnyView) -> some View {
        HStack(spacing: 12) {
            FileIcon(model: model, folder: folder, entry: e)
            VStack(alignment: .leading, spacing: 2) {
                Text(e.name).foregroundStyle(Color.primary).lineLimit(2).truncationMode(.middle)
                if let fail { FailText(fail) } else { Text(detail).font(.footnote).foregroundStyle(.secondary).monospacedDigit() }
            }
            Spacer(minLength: 8)
            trailing
        }
        // One whole-point height for every row. Its List settings go on the row's outermost view (asRow): inside the
        // Button's label they were never read, so the cell kept the system's insets (94 pt rows in CI b6a7d55) and the
        // card colour drawn past the cell (4c0481e) was never drawn at all.
        .frame(height: 72)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { y in
            guard rowNudge == nil, e.id == firstRowID, displayScale > 1 else { return }
            let px = y * displayScale, off = px.rounded(.up) - px
            rowNudge = off > 0.02 && off < 0.98 ? off / displayScale : 0
        }
    }
    // A 1 px black line between two cells (gate 12-14 y=2015, 2063; CI b6a7d55 y=2279) is the page showing between cells
    // laid out a third of a point apart: each row's card colour reaches a point under it, beneath the next row.
    #if os(iOS)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    #else
    static let card = Color(white: 0.11)
    #endif
    func folderRow(_ e: MacFolderList.Entry) -> some View {
        let next = MacFolder(place: folder.place, path: MacFilesStore.join(folder.path, e.name), name: e.name)
        return Button {
            // Pushed once its list is there (read ahead with this folder; else read now, a moment at most).
            if store.lists[next.id] != nil { open = next; return }
            opening = next.id
            let api = model.api
            Task {
                await withTaskGroup(of: Void.self) { g in
                    g.addTask { await MacFilesStore.shared.read(api, next) }
                    g.addTask { try? await Task.sleep(nanoseconds: 2_500_000_000) }
                    await g.next(); g.cancelAll()
                }
                if opening == next.id { opening = nil; open = next }
            }
        } label: {
            rowBody(e, detail: MacFilesStore.when(e.at), trailing: AnyView(Group { if opening == next.id { ProgressView().controlSize(.small) } else { RowChevron() } }))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("files.folder.\(e.name)")
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
        // Not past the card's last row, under its rounded corners.
        .listRowBackground(Self.card.padding(.bottom, e.id == folders.last?.id && (panes || files.isEmpty) ? 0 : -1))
    }
    func fileRow(_ e: MacFolderList.Entry) -> some View {
        let k = MacFilesStore.key(folder.place, MacFilesStore.join(folder.path, e.name))
        let progress = store.fetching[k]
        let detail = said?.name == e.name ? said!.text : e.pkg == true ? "App · \(MacFilesStore.when(e.at))" : "\(MacFiles.bytes(e.size ?? 0)) · \(MacFilesStore.when(e.at))"
        let trailing: AnyView = AnyView(Group {
            if let v = progress {
                // A second tap stops it.
                if let v { ProgressView(value: v).progressViewStyle(.circular).controlSize(.small) } else { ProgressView().controlSize(.small) }
            }
        }.accessibilityLabel("Fetching; tap to stop"))
        return Button {
            if e.pkg == true { openOnMac(e); return }
            let api = model.api, f = folder
            store.tap(api, folder: f, entry: e) { look = $0 }
        } label: {
            rowBody(e, detail: detail, fail: store.fetchFailed[k], trailing: trailing)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { openOnMac(e) } label: { Label("Open on the Mac", systemImage: "desktopcomputer") }
        }
        .accessibilityIdentifier("files.file.\(e.name)")
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
        .listRowBackground(Self.card.padding(.bottom, e.id == files.last?.id ? 0 : -1))
    }
    func openOnMac(_ e: MacFolderList.Entry) {
        let api = model.api, f = folder
        withAnimation(Motion.quick) { said = (e.name, "Opening on the Mac…", true) }
        Task {
            let r = await store.openOnMac(api, folder: f, entry: e)
            withAnimation(Motion.quick) { said = (e.name, r?.done == true ? "Opened on the Mac" : (r?.say ?? r?.error ?? "The Mac couldn’t open it"), r?.done == true) }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if said?.name == e.name { withAnimation(Motion.quick) { said = nil } }
        }
    }

    var body: some View {
        ConsolePage(title: folder.name, place: "macfiles:" + key, away: store.away.contains(key), lastRead: store.readAt[key]) { if panes { leftPane } } right: { filesPane }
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

// Quick Look in a full-screen cover: QLPreviewController in its own navigation controller, so it has the system's
// bar with Done and Share, drawn edge to edge like Files' preview. (UIKit present from inside the page presented nothing
// in CI ea30674 and 236abc0; SwiftUI's quickLookPreview drew black.)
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

#if os(iOS)
// Quick Look's navigation controller, which asks its preview again as soon as the cover is on screen.
final class LookNav: UINavigationController {
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        (viewControllers.first as? QLPreviewController)?.reloadData()
    }
}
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
    func makeUIViewController(context: Context) -> LookNav {
        let ql = QLPreviewController()
        ql.dataSource = context.coordinator
        ql.navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: context.coordinator, action: #selector(Coordinator.close))
        // Asked again once the cover is up: a preview asked for while the cover was still arriving sometimes stayed on
        // a black page or "Loading…" (CI 68c0745, two postures of three). Asked the moment the cover has landed (LookNav),
        // and once more at 2.5 s only if that one stuck: every ask starts the preview over, and with asks at 0.45, 1.2 and
        // 2.5 s the text came 1.8 s after the slide (CI b6a7d55) against 0.9 s with one.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak ql] in ql?.reloadData() }
        return LookNav(rootViewController: ql)
    }
    func updateUIViewController(_ nav: LookNav, context: Context) {
        guard context.coordinator.url != url else { return }
        context.coordinator.url = url
        (nav.viewControllers.first as? QLPreviewController)?.reloadData()
    }
}
#endif
