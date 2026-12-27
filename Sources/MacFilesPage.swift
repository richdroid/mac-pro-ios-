import QuickLook
import SwiftUI
#if os(iOS)
import PDFKit
#endif

// Downloads on the Mac, from the phone (macpro-remote-1214, 12-14: "full access to all the Mac Pro functions as a
// server"). A pushed page from Control's Files card: the folder's files newest first, its folders, each folder opening in
// place under its row, any depth on the one page (flatten 12-22: each was one more push). A file opens in Quick Look,
// whose Share saves it to the iPhone or sends it on. Fetched over Tailscale only, like sending (GET /api/files/list, /api/files/get). What was read last is shown at once, refreshed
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

    // ahead: the folders directly under it are read too (the first time only), so opening one lands on its contents
    // with no "Reading…" row first (gate B 12-22 #8). One level only: those reads never read ahead themselves.
    func read(_ api: API, _ f: MacFolder, ask: Bool = false, ahead: Bool = true) async {
        let k = f.id
        do {
            let l: MacFolderList? = try await api.macFeed(Self.feedPath(f.place, f.path) + (ask ? (f.path.isEmpty && f.place == "downloads" ? "?ask" : "&ask") : ""), timeout: 15)
            misses[k, default: MissClock()].hit()
            away.remove(k)
            guard let l else { failed[k] = "This Mac’s dashboard needs an update to show its files."; return }
            failed[k] = nil
            // Simply there, first or later: the card is one List cell, and rows coming or going inside it under an animation
            // left the cell too tall and every row half that lower, at rest (gate B 12-23 N1).
            if lists[k] != l { lists[k] = l }
            readAt[k] = Date()
            if f.path.isEmpty, let d = try? JSONEncoder().encode(l) { FeedCache.save(Self.diskKey(f.place), d) }
            // A folder read ahead brings its first pictures too, so its rows open with them (one at a time, four at most).
            if ahead { readAhead(api, f) } else {
                let first = l.files.filter { !$0.dir && $0.thumb == true && !hasThumb(f, $0) }.prefix(4)
                if !first.isEmpty { Task { for e in first { _ = await thumb(api, folder: f, entry: e) } } }
            }
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
        } catch APIError.gone(let why) {
            // Deleted on the Mac: its old rows go with it.
            misses[k, default: MissClock()].hit(); away.remove(k)
            failed[k] = why; lists[k] = nil
        } catch APIError.message(let why) {
            misses[k, default: MissClock()].hit(); away.remove(k)
            failed[k] = why
        } catch {
            if misses[k, default: MissClock()].miss() { away.insert(k) }
        }
    }

    // The first eight folders under one already read, each read once, none deeper.
    func readAhead(_ api: API, _ f: MacFolder) {
        guard let l = lists[f.id] else { return }
        for e in l.files.filter(\.dir).sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }).prefix(8) {
            let sub = MacFolder(place: f.place, path: Self.join(f.path, e.name), name: e.name)
            if lists[sub.id] == nil, !reading.contains(sub.id) { reading.insert(sub.id); Task { await read(api, sub, ahead: false); reading.remove(sub.id) } }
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
        await api.macTell("/api/files/open", ["place": f.place, "path": Self.join(f.path, e.name)], timeout: 20)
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
            let (tmp, code) = try await download(api.session.session, r) { [weak self] p in
                Task { @MainActor in if self?.fetching[path] != nil { self?.fetching[path] = .some(p) } }
            }
            guard code == 200 else {
                let d = (try? Data(contentsOf: tmp)) ?? Data()
                try? FileManager.default.removeItem(at: tmp)
                fetchFailed[path] = code == 401 ? "The Mac didn’t accept this iPhone. Sign in again." : Wire.noDashboard(code, d) ? APIError.say(503) : MacReply.older(code, d) ? "That file isn’t on the Mac any more." : AppModel.say(APIError.reply(code, d))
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
            fetchFailed[path] = MacFiles.unreachable(error) ? AppModel.say(error) : "The file didn’t arrive. Try again."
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
    // The picture already in memory, for the preview's first frame.
    func cachedThumb(_ f: MacFolder, _ e: MacFolderList.Entry) -> Image? {
        thumbs.object(forKey: "\(f.place)/\(Self.join(f.path, e.name))|\(e.at)" as NSString)?.image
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
            if let image = image ?? MacFilesStore.shared.cachedThumb(folder, entry), entry.pkg == true { image.resizable().scaledToFit() }   // an app's own icon keeps its shape
            else if let image = image ?? MacFilesStore.shared.cachedThumb(folder, entry) { image.resizable().scaledToFill().frame(width: Self.side, height: Self.side).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous)) }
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
    // The tapped row's picture, drawn in the preview until the file itself is drawn (12-21).
    @State private var lookThumb: Image?
    // The file in Quick Look, for its Open on the Mac.
    @State private var lookEntry: (MacFolder, MacFolderList.Entry)?
    // The folders open in place (flatten 12-22: each was one more pushed page), by id, each with where it is.
    @State private var expanded: [String: MacFolder] = [:]
    // The folders opening or closing right now, one column only (FolderReveal draws the motion).
    @State private var motion: [String: FolderMotion] = [:]
    // Tapped before its contents were read: it opens on them, in one motion, never on a "Reading…" row first.
    @State private var opening: Set<String> = []
    @State private var asking = false
    // A file's answer from the Mac in its row's line, by the file's key.
    @State private var said: (name: String, text: String, ok: Bool)?
    // The file the row's Mac key asks about: opening something on the Mac shows it there, so it is asked first (gate B
    // 12-22 #9: one tap 40 pt from the row's own opened it on the Mac with no question).
    @State private var askOpen: (MacFolder, MacFolderList.Entry)?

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
                    // Under the place's figures, never first: each draws its line above it.
                    ForEach(items(folder, depth: 0, files: false)) { i in cellRow(i, first: false) }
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
                Section { Text("No files here, only folders").foregroundStyle(.secondary) }
            } else {
                Section {
                    // 12-21, the eighth try at the 1 px black line (CI 529b347 files.png y=1967, files-portrait.png y=2099,
                    // between setlist.txt and IMG_3988.MOV): the card is one List cell holding a VStack of whole-point rows
                    // with their own separators, so no two cells meet inside it and no cell boundary can land on a half
                    // pixel. Each row is still its own button (plain style, so a tap is one row's), with its identifier.
                    VStack(spacing: 0) {
                        // One column: the folders (open ones with their rows under them), then the files; open flat the
                        // right pane's files alone, the folders being the left pane's.
                        if panes {
                            let rows = files.map { Item(depth: 0, parent: folder, kind: .entry($0), id: MacFilesStore.key(folder.place, MacFilesStore.join(folder.path, $0.name))) }
                            ForEach(Array(rows.enumerated()), id: \.element.id) { n, i in itemRow(i, first: n == 0).padding(.horizontal, 16) }
                        } else { tree(folder, depth: 0) }
                    }
                    // From the top of the cell whatever height the cell has for a moment (centred, the rows sat half the
                    // difference down).
                    .frame(maxHeight: .infinity, alignment: .top)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    .listRowSeparator(.hidden)
                } header: {
                    // One column only: open flat the left card has no heading and its first row already says Files, so a
                    // heading here set the two cards on different edges (gate 12-15).
                    if !panes { Text("Files") }
                } footer: {
                    if let t = l.total, t > l.files.count { Text("The newest \(l.files.count) of \(t).") }
                }
            }
        } else if !panes { waiting }
    }
    @ViewBuilder var waiting: some View {
        if publicLink { Section { Label("Files come over Tailscale only. Connect through Tailscale in Settings to see them.", systemImage: "lock.shield").font(.footnote).foregroundStyle(.secondary) } }
        else if let f = store.failed[key] { Section { FailText(f) } }
        else if !store.away.contains(key) { Section { HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Reading \(folder.name)…").foregroundStyle(.secondary) } } }
    }

    // One column: a folder's rows with each open folder's own under it, in a window onto them that opens and closes
    // (FolderReveal): the rows below make room, nothing above moves, and nothing is drawn over a neighbour.
    func tree(_ f: MacFolder, depth: Int) -> AnyView {
        let rows = items(f, depth: depth, nested: false)
        return AnyView(ForEach(Array(rows.enumerated()), id: \.element.id) { n, i in
            itemRow(i, first: depth == 0 && n == 0).padding(.horizontal, 16)
            if case .entry(let e) = i.kind, e.dir {
                let next = sub(f, e)
                if expanded[next.id] != nil { FolderReveal(motion: motion[next.id], rows: tree(next, depth: depth + 1)) }
            }
        })
    }
    func isOpen(_ id: String) -> Bool { expanded[id] != nil && motion[id]?.to != 0 }
    func toggle(_ next: MacFolder) {
        if opening.contains(next.id) { opening.remove(next.id); return }
        if isOpen(next.id) { close(next); return }
        let api = model.api
        guard store.lists[next.id] == nil else { store.readAhead(api, next); open(next); return }
        opening.insert(next.id)
        Task {
            await MacFilesStore.shared.read(api, next)
            // Tapped again meanwhile: he changed his mind. Not read: it opens on why.
            guard opening.remove(next.id) != nil else { return }
            open(next)
        }
    }
    func open(_ next: MacFolder) {
        if panes { withAnimation(Motion.quick) { expanded[next.id] = next }; return }
        let from = motion[next.id]?.at(Date()) ?? 0
        expanded[next.id] = next
        move(next.id, from: from, to: 1)
    }
    // Closing a folder closes what's open inside it too, once it is shut.
    func close(_ next: MacFolder) {
        let inside = { (k: String) in k == next.id || k.hasPrefix(next.id + "/") }
        if panes { withAnimation(Motion.quick) { expanded = expanded.filter { !inside($0.key) } }; return }
        move(next.id, from: motion[next.id]?.at(Date()) ?? 1, to: 0) { expanded = expanded.filter { !inside($0.key) } }
    }
    func move(_ id: String, from: CGFloat, to: CGFloat, then: @escaping () -> Void = {}) {
        #if canImport(UIKit)
        if UIAccessibility.isReduceMotionEnabled { motion[id] = nil; then(); return }
        #endif
        let m = FolderMotion(from: from, to: to, began: Date())
        motion[id] = m
        Task {
            try? await Task.sleep(nanoseconds: UInt64((FolderMotion.lasts + 0.05) * 1e9))
            // Turned back half way: the newer motion ends it.
            guard motion[id] == m else { return }
            then(); motion[id] = nil
        }
    }

    // One shape for folders and files: the 34 pt picture, the name on up to two lines, its line under it.
    func rowBody<T: View>(_ e: MacFolderList.Entry, in f: MacFolder, detail: String, fail: String? = nil, @ViewBuilder trailing: () -> T) -> some View {
        HStack(spacing: 12) {
            FileIcon(model: model, folder: f, entry: e)
            VStack(alignment: .leading, spacing: 2) {
                Text(e.name).foregroundStyle(Color.primary).lineLimit(2).truncationMode(.middle)
                if let fail { FailText(fail) } else { Text(detail).font(.footnote).foregroundStyle(.secondary).monospacedDigit() }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .contentShape(Rectangle())
    }
    // A row's place and lines, round its button and, on a file, the Mac key beside it.
    func rowFrame<C: View>(depth: Int, first: Bool, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 12) { content() }
        // One whole-point height for every row; its List insets go on the row's outermost view (folderRow; the files card is one cell):
        // inside the Button's label they were never read and the cell kept the system's (94 pt rows in CI b6a7d55).
        .padding(.leading, CGFloat(depth) * Self.indent)
        .frame(height: 72)
        // Each row draws its own separator on its top edge, under the name (the files card is one VStack in one cell,
        // 12-21; open flat the left pane's folder rows are cells with the List's own line hidden). It stops 20 pt short of
        // the card's edge in the system separator's colour, as on every other card (gate A 12-21 round 2: these ran to the
        // edge; CI 6d7ccad at 16 pt was still 4 pt long and a shade light).
        .overlay(alignment: .top) { if !first { separator(depth) } }
    }
    // One row of the tree on this page: a folder or file (where it is, and how deep), or a line for an open folder that is
    // being read or is empty. The tree is flattened into rows so any depth is one list, no page pushed.
    struct Item: Identifiable {
        enum Kind { case entry(MacFolderList.Entry), note(String) }
        let depth: Int
        let parent: MacFolder
        let kind: Kind
        let id: String
    }
    func sub(_ f: MacFolder, _ e: MacFolderList.Entry) -> MacFolder { MacFolder(place: f.place, path: MacFilesStore.join(f.path, e.name), name: e.name) }
    // A folder's rows: its folders (each followed by its own rows when open), then its files. `files: false` for the
    // top of open flat's left pane, whose files are the right pane's.
    // `nested: false` for one column, where each open folder draws its own (tree).
    func items(_ f: MacFolder, depth: Int, files withFiles: Bool = true, nested: Bool = true) -> [Item] {
        guard let l = store.lists[f.id] else {
            return [Item(depth: depth, parent: f, kind: .note(store.failed[f.id] ?? "Reading…"), id: f.id + "#note")]
        }
        let dirs = l.files.filter(\.dir).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let fs = withFiles ? l.files.filter { !$0.dir } : []
        if depth > 0, dirs.isEmpty, fs.isEmpty {
            return [Item(depth: depth, parent: f, kind: .note(l.denied == true ? "The Mac needs your OK to show it" : "Nothing here"), id: f.id + "#note")]
        }
        var out: [Item] = []
        for d in dirs {
            let next = sub(f, d)
            out.append(Item(depth: depth, parent: f, kind: .entry(d), id: next.id))
            if nested, expanded[next.id] != nil { out += items(next, depth: depth + 1) }
        }
        out += fs.map { Item(depth: depth, parent: f, kind: .entry($0), id: MacFilesStore.key(f.place, MacFilesStore.join(f.path, $0.name))) }
        if depth > 0, let t = l.total, t > l.files.count {
            out.append(Item(depth: depth, parent: f, kind: .note("The newest \(l.files.count) of \(t)"), id: f.id + "#more"))
        }
        return out
    }
    static let indent: CGFloat = 22
    @ViewBuilder func itemRow(_ i: Item, first: Bool) -> some View {
        switch i.kind {
        case .entry(let e):
            if e.dir { folderButton(e, in: i.parent, depth: i.depth, first: first) } else { fileButton(e, in: i.parent, depth: i.depth, first: first) }
        case .note(let t):
            HStack(spacing: 10) {
                if t == "Reading…" { ProgressView().controlSize(.small) }
                Text(t).font(.subheadline).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.leading, CGFloat(i.depth) * Self.indent + 46)
            .frame(height: 44)
            .overlay(alignment: .top) { if !first { separator(i.depth) } }
            .accessibilityIdentifier("files.note")
        }
    }
    func separator(_ depth: Int) -> some View {
        Divider().overlay(Color(red: 56 / 255, green: 56 / 255, blue: 59 / 255)).padding(.leading, 46 + CGFloat(depth) * Self.indent).padding(.trailing, 4)
    }
    // Open flat, the left pane's rows (its folders and what's open under them): one List cell each.
    func cellRow(_ i: Item, first: Bool) -> some View {
        itemRow(i, first: first)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
    }
    // A folder opens in place under its row, its contents read only then (the first time; refreshed while it's open).
    func folderButton(_ e: MacFolderList.Entry, in f: MacFolder, depth: Int, first: Bool) -> some View {
        let next = sub(f, e)
        let isOpen = isOpen(next.id), waiting = opening.contains(next.id)
        return rowFrame(depth: depth, first: first) {
            Button { toggle(next) } label: {
                rowBody(e, in: f, detail: MacFilesStore.when(e.at)) {
                    // A down chevron that turns up when open: the one expand mark in the app (gate A 12-22 #9; a right
                    // chevron means a push). While its contents are being read, a spinner in its place.
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        // Only the turn is animated: animated whole, it slid back from where the row had been for a frame.
                        .animation(Motion.quick) { $0.rotationEffect(.degrees(isOpen ? 180 : 0)) }
                        .opacity(waiting ? 0 : 1).overlay { if waiting { ProgressView().controlSize(.small) } }
                }
                .frame(maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .accessibilityValue(isOpen ? "Open" : "Closed")
        .accessibilityHint(isOpen ? "Closes the folder" : "Shows what’s in it here")
        .accessibilityIdentifier("files.folder.\(e.name)")
    }
    func fileButton(_ e: MacFolderList.Entry, in f: MacFolder, depth: Int, first: Bool) -> some View {
        let k = MacFilesStore.key(f.place, MacFilesStore.join(f.path, e.name))
        let progress = store.fetching[k]
        let detail = said?.name == k ? said!.text : e.pkg == true ? "App · \(MacFilesStore.when(e.at))" : "\(MacFiles.bytes(e.size ?? 0)) · \(MacFilesStore.when(e.at))"
        // The row and its Mac key are two buttons side by side: the key inside the row's own label was one button to the
        // touch and to VoiceOver, which never found it (run on 098de44: files.onmac wasn't on the screen's list).
        return rowFrame(depth: depth, first: first) {
            Button {
                if e.pkg == true { askOpen = (f, e); return }
                let api = model.api
                lookThumb = store.cachedThumb(f, e)
                lookEntry = (f, e)
                store.tap(api, folder: f, entry: e) { look = $0 }
            } label: {
                rowBody(e, in: f, detail: detail, fail: store.fetchFailed[k]) {
                    if let v = progress {
                        // A second tap stops it.
                        Group { if let v { ProgressView(value: v).progressViewStyle(.circular).controlSize(.small) } else { ProgressView().controlSize(.small) } }
                            .accessibilityLabel("Fetching; tap to stop")
                    }
                }
                .frame(maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("files.file.\(e.name)")
            .modifier(AskOnMac(on: asks(e, f) && e.pkg == true, name: e.name, end: { askOpen = nil }) { openOnMac(e, in: f) })
            if progress == nil, e.pkg != true {
                // Open on the Mac, seen on every file (flatten 12-22: only a long press had it). An app opens there anyway.
                // The Mac's own glyph, as in the long-press menu; Screen's window glyph read as "see the Mac's screen"
                // (gate A 12-22 #8).
                Button { askOpen = (f, e) } label: {
                    Image(systemName: "desktopcomputer").font(.body).foregroundStyle(macBlue).frame(width: 40, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open \(e.name) on the Mac")
                .accessibilityIdentifier("files.onmac.\(e.name)")
                .modifier(AskOnMac(on: asks(e, f), name: e.name, end: { askOpen = nil }) { openOnMac(e, in: f) })
            }
        }
        // The row alone lifts for its menu, not the whole card.
        #if os(iOS)
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 12, style: .continuous))
        #endif
        .contextMenu {
            Button { openOnMac(e, in: f) } label: { Label("Open on the Mac", systemImage: "desktopcomputer") }
        }
    }
    func asks(_ e: MacFolderList.Entry, _ f: MacFolder) -> Bool { askOpen.map { $0.0.id == f.id && $0.1.name == e.name } ?? false }
    func openOnMac(_ e: MacFolderList.Entry, in f: MacFolder) {
        let api = model.api, k = MacFilesStore.key(f.place, MacFilesStore.join(f.path, e.name))
        withAnimation(Motion.quick) { said = (k, "Opening on the Mac…", true) }
        Task {
            let r = await store.openOnMac(api, folder: f, entry: e)
            withAnimation(Motion.quick) { said = (k, r?.done == true ? "Opened on the Mac" : (r?.say ?? r?.error ?? "The Mac couldn’t open it"), r?.done == true) }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if said?.name == k { withAnimation(Motion.quick) { said = nil } }
        }
    }

    var body: some View {
        ConsolePage(title: folder.name, place: "macfiles:" + key, away: store.away.contains(key), lastRead: store.readAt[key], headed: (!panes, !panes)) { if panes { leftPane } } right: { filesPane }
            // Quick Look over the page, as Files does: its own Done, and Share to save to the iPhone.
            .modifier(LookCover(look: $look, thumb: lookThumb, onMac: lookEntry.map { le in { openOnMac(le.1, in: le.0) } }))
            .taskInFront(id: key) {
                while !Task.isCancelled {
                    if !model.screenOpen, model.route != "public link" {
                        await store.read(model.api, folder)
                        // And the folders open on the page, so what's under them stays current too.
                        for f in expanded.values { await store.read(model.api, f) }
                    }
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                }
            }
    }
}

// The question before a file opens on the Mac, hung off the very key pressed (hung off the page, it pointed at another row).
private struct AskOnMac: ViewModifier {
    let on: Bool
    let name: String
    let end: () -> Void
    let open: () -> Void
    func body(content: Content) -> some View {
        content.confirmationDialog("Open “\(name)” on the Mac?", isPresented: .init(get: { on }, set: { if !$0 { end() } }), titleVisibility: .visible) {
            Button("Open on the Mac", action: open)
            Button("Cancel", role: .cancel) {}
        } message: { Text("It opens in its app on the Mac’s screen.") }
    }
}

// A folder opening or closing in one column: how much of it shows, by the clock.
struct FolderMotion: Equatable {
    static let lasts = 0.26
    var from: CGFloat, to: CGFloat, began: Date
    func at(_ d: Date) -> CGFloat {
        let t = min(1, max(0, d.timeIntervalSince(began) / Self.lasts))
        return from + (to - from) * (1 - pow(1 - t, 3))
    }
}
// An open folder's rows in a window onto them, their top at its top. The window's height is worked out for each frame
// and never animated by SwiftUI: animated, the List grew the card's one cell twice over and left every row half that
// lower (gate B 12-23 N1), and closing rows were drawn over the files below, since nothing clipped them.
struct FolderReveal: View {
    let motion: FolderMotion?
    let rows: AnyView
    private struct Window: Layout {
        var part: CGFloat
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let s = subviews.first?.sizeThatFits(.init(width: proposal.width, height: nil)) ?? .zero
            return CGSize(width: proposal.width ?? s.width, height: part >= 1 ? s.height : (s.height * part).rounded())
        }
        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: .init(width: bounds.width, height: nil))
        }
    }
    var body: some View {
        TimelineView(.animation(paused: motion == nil)) { c in
            Window(part: motion?.at(max(c.date, motion?.began ?? c.date)) ?? 1) { VStack(spacing: 0) { rows } }
                .clipped()
        }
        // The rows under a closing folder can't be pressed on its way out.
        .allowsHitTesting(motion?.to != 0)
    }
}

// The same for a row that opens in place under its own line, anywhere in a List (gate B 12-23, second list: a link's row on
// Everything opened as an empty hole). The cause was N1's: what is inside one List cell may not grow under a SwiftUI
// animation. The cell was made too tall, its content half that much lower, and the new lines, still fading in, weren't
// drawn until the next touch. Here the lines are whole from the first frame and a window opens onto them by the clock. Its
// content brings its own room above (nothing is taken while it is shut).
struct OpensInPlace<C: View>: View {
    let open: Bool
    let content: () -> C
    @State private var mounted: Bool
    @State private var motion: FolderMotion?
    init(_ open: Bool, @ViewBuilder content: @escaping () -> C) {
        self.open = open; self.content = content
        _mounted = State(initialValue: open)
    }
    private func still(_ change: () -> Void) {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t, change)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if mounted { FolderReveal(motion: motion, rows: AnyView(VStack(alignment: .leading, spacing: 3) { content() }.frame(maxWidth: .infinity, alignment: .leading))) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: open) { _, o in
            let m = FolderMotion(from: motion?.at(Date()) ?? (o ? 0 : 1), to: o ? 1 : 0, began: Date())
            still { mounted = true; motion = m }
            Task {
                try? await Task.sleep(nanoseconds: UInt64((FolderMotion.lasts + 0.05) * 1e9))
                guard motion == m else { return }
                still { if !o { mounted = false }; motion = nil }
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
    let thumb: Image?
    var onMac: (() -> Void)? = nil
    func body(content: Content) -> some View {
        #if os(iOS)
        content.fullScreenCover(item: Binding(get: { look.map(LookItem.init) }, set: { look = $0?.url })) { FilePreview(url: $0.url, thumb: thumb, onMac: onMac) }
        #else
        content
        #endif
    }
}

#if os(iOS)
// The file's own page (12-21): pictures, PDFs and text drawn in the app at once, the row's picture first while a big
// picture decodes. Quick Look's page stayed black 7 to 9 s after the cover landed (CI 529b347 files-fetch, files-image),
// waiting on its own process. Films, documents and the rest still open in Quick Look. The same system bar either way:
// Done, the name, Share (to save it to the iPhone or send it on).
struct FilePreview: View {
    let url: URL
    let thumb: Image?
    // Open on the Mac, beside Share (flatten 12-22): it closes the preview, and the file's row says how it went.
    var onMac: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var text: String?
    @State private var failed = false
    enum Kind { case image, pdf, text, other }
    static func kind(_ url: URL) -> Kind {
        switch url.pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "heic", "heif", "gif", "tif", "tiff", "bmp", "webp": return .image
        case "pdf": return .pdf
        case "txt", "text", "md", "log", "csv", "json", "ics", "yml", "yaml", "xml", "sh", "js", "py", "swift": return .text
        default: return .other
        }
    }
    var body: some View {
        if Self.kind(url) == .other || failed {
            QuickLookView(url: url, onMac: onMac.map { f in { dismiss(); f() } }).ignoresSafeArea()
        } else {
            NavigationStack {
                page
                    .navigationTitle(url.lastPathComponent)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
                        if let onMac {
                            ToolbarItem(placement: .topBarTrailing) {
                                // Said in words, so it reads as what it does (gate A 12-22 #8).
                                Button { dismiss(); onMac() } label: { Label("Open on Mac", systemImage: "desktopcomputer").labelStyle(.titleOnly) }
                                    .accessibilityIdentifier("look.onmac")
                            }
                        }
                        ToolbarItem(placement: .topBarTrailing) { ShareLink(item: url) }
                    }
            }
        }
    }
    @ViewBuilder var page: some View {
        switch Self.kind(url) {
        case .image:
            ZStack {
                Color(uiColor: .systemBackground).ignoresSafeArea()
                // The row's picture in the very place the picture lands (fitted, the same edges), so the swap is a sharpening.
                if let image { ZoomImage(image: image).ignoresSafeArea(edges: .bottom).transition(.opacity) }
                else if let thumb { thumb.resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity).ignoresSafeArea(edges: .bottom) }
                else { ProgressView() }
            }
            .task(id: url) {
                let path = url.path
                let ui = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                    guard let i = UIImage(contentsOfFile: path) else { return nil }
                    return i.preparingForDisplay() ?? i
                }.value
                if let ui { withAnimation(.easeOut(duration: 0.15)) { image = ui } } else { failed = true }
            }
        case .pdf:
            PDFPage(url: url).ignoresSafeArea(edges: .bottom)
        case .text:
            ScrollView {
                Text(text ?? "").font(.body).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            .background(Color(uiColor: .systemBackground))
            .task(id: url) {
                if let t = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1)) { text = t } else { failed = true }
            }
        case .other:
            EmptyView()
        }
    }
}
// A picture that pinches and pans, fitted to the page at first.
private struct ZoomImage: UIViewRepresentable {
    let image: UIImage
    final class Coordinator: NSObject, UIScrollViewDelegate {
        let view = UIImageView()
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { view }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UIScrollView {
        let s = UIScrollView()
        s.delegate = context.coordinator
        s.minimumZoomScale = 1
        s.maximumZoomScale = 6
        s.showsHorizontalScrollIndicator = false
        s.showsVerticalScrollIndicator = false
        s.contentInsetAdjustmentBehavior = .never
        let v = context.coordinator.view
        v.image = image
        v.contentMode = .scaleAspectFit
        v.translatesAutoresizingMaskIntoConstraints = false
        s.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: s.contentLayoutGuide.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: s.contentLayoutGuide.trailingAnchor),
            v.topAnchor.constraint(equalTo: s.contentLayoutGuide.topAnchor),
            v.bottomAnchor.constraint(equalTo: s.contentLayoutGuide.bottomAnchor),
            v.widthAnchor.constraint(equalTo: s.frameLayoutGuide.widthAnchor),
            v.heightAnchor.constraint(equalTo: s.frameLayoutGuide.heightAnchor),
        ])
        return s
    }
    func updateUIView(_ s: UIScrollView, context: Context) {
        if context.coordinator.view.image !== image { context.coordinator.view.image = image }
    }
}
// A PDF drawn by PDFKit in the app, page after page, fitted to the width.
private struct PDFPage: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.displayDirection = .vertical
        v.backgroundColor = .secondarySystemBackground
        v.document = PDFDocument(url: url)
        return v
    }
    func updateUIView(_ v: PDFView, context: Context) {}
}

struct QuickLookView: UIViewControllerRepresentable {
    let url: URL
    var onMac: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL; let done: () -> Void; var onMac: (() -> Void)?
        init(_ url: URL, done: @escaping () -> Void) { self.url = url; self.done = done }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
        @objc func close() { done() }
        @objc func mac() { onMac?() }
    }
    func makeCoordinator() -> Coordinator { let c = Coordinator(url) { dismiss() }; c.onMac = onMac; return c }
    func makeUIViewController(context: Context) -> UINavigationController {
        let ql = QLPreviewController()
        ql.dataSource = context.coordinator
        // Done, and Open on the Mac beside it (flatten 12-22); Quick Look keeps the right side for its own Share.
        var left = [UIBarButtonItem(barButtonSystemItem: .done, target: context.coordinator, action: #selector(Coordinator.close))]
        if onMac != nil {
            // Said in words, as in the app's own preview.
            let b = UIBarButtonItem(title: "Open on Mac", style: .plain, target: context.coordinator, action: #selector(Coordinator.mac))
            b.accessibilityIdentifier = "look.onmac"
            left.append(b)
        }
        ql.navigationItem.leftBarButtonItems = left
        // Asked again once the cover is up: a preview asked for while the cover was still arriving sometimes stayed on
        // a black page or "Loading…" (CI 68c0745, two postures of three).
        for t in [0.45, 1.2, 2.5] { DispatchQueue.main.asyncAfter(deadline: .now() + t) { [weak ql] in ql?.reloadData() } }
        return UINavigationController(rootViewController: ql)
    }
    func updateUIViewController(_ nav: UINavigationController, context: Context) {
        guard context.coordinator.url != url else { return }
        context.coordinator.url = url
        (nav.viewControllers.first as? QLPreviewController)?.reloadData()
    }
}
#endif
