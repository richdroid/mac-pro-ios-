import SwiftUI
import UniformTypeIdentifiers

// His job's weekly schedule onto his Calendar, by the Mac (Richard, 12-11): the .xlsx he's sent is handed to the Mac as it
// is (mac-dash shifts-import.js, POST /api/shifts/import), which finds his rows and adds each shift to his iCloud Calendar,
// with no Claude in the loop. Chosen from Calendar settings ("Add work schedule"), or opened in the app from Files, Mail or
// the share sheet; the Mac's own sentence is the answer, with the shifts it added under it.
@MainActor final class ShiftImport: ObservableObject {
    static let shared = ShiftImport()
    enum Phase: Equatable { case idle, sending, added(String, [String]), failed(String) }
    @Published private(set) var phase: Phase = .idle
    // A schedule opened from another app: its answer over whatever page is showing.
    @Published var sheet = false
    static let xlsx = UTType("org.openxmlformats.spreadsheetml.sheet") ?? .spreadsheet
    // Only where the app knows the Mac (baked in at signing; the build's shots give a stand-in with -mac).
    static var macKnown: Bool { URL(string: MacMusic.address)?.host != nil }

    // A file from the picker (security-scoped) or from "Open in" (a copy in the app's Inbox, taken away once read).
    func send(file url: URL, opened: Bool = false) {
        let scoped = url.startAccessingSecurityScopedResource()
        let data = try? Data(contentsOf: url)
        if scoped { url.stopAccessingSecurityScopedResource() }
        if opened { try? FileManager.default.removeItem(at: url); sheet = true }
        guard let data else { withAnimation(.snappy) { phase = .failed("That file couldn’t be opened.") }; return }
        Task { await upload(data) }
    }

    func upload(_ data: Data) async {
        guard phase != .sending else { return }
        withAnimation(.snappy) { phase = .sending }
        Self.note("sending \(data.count) bytes")
        let result = await Self.post(data)
        Self.note("answer \(result)")
        Haptic.fire(.tick)
        withAnimation(.snappy) { phase = result }
    }

    // For the build's shots only: each step with its time, in Caches/shifts-log.txt, so a pose that never answers says why.
    nonisolated static func note(_ line: String) {
        guard !ChumbyModelPose.current.isEmpty, let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        let url = dir.appendingPathComponent("shifts-log.txt"), text = "\(Date().timeIntervalSince1970) \(line)\n"
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(text.utf8)); try? h.close() } else { try? Data(text.utf8).write(to: url) }
    }
    struct Answer: Decodable { var ok: Bool?, say: String?, shifts: [String]? }
    nonisolated static func post(_ data: Data) async -> Phase {
        let address = await MainActor.run { MacMusic.address }
        guard let base = URL(string: address), let host = base.host,
              let url = URL(string: address.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/api/shifts/import") else { return .failed("This app doesn’t know your Mac.") }
        var r = URLRequest(url: url); r.httpMethod = "POST"; r.httpBody = data
        // Reading the sheet and adding to Calendar can take the Mac a while.
        r.timeoutInterval = 90; r.cachePolicy = .reloadIgnoringLocalCacheData
        r.setValue("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", forHTTPHeaderField: "Content-Type")
        r.setValue("\(base.scheme ?? "https")://\(host)\(base.port.map { ":\($0)" } ?? "")", forHTTPHeaderField: "Origin")
        r.setValue("1", forHTTPHeaderField: "x-dash")
        let body: Data, resp: URLResponse
        do { (body, resp) = try await URLSession.shared.data(for: r) }
        catch { note("error \(error)"); return .failed("Can’t reach the Mac. Try again when it answers.") }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        note("status \(code) \(body.count) bytes")
        let a = try? JSONDecoder().decode(Answer.self, from: body)
        if code == 200, a?.ok == true {
            let list = a?.shifts ?? []
            return .added(a?.say ?? "Added \(list.count) shift\(list.count == 1 ? "" : "s") to your Calendar.", list)
        }
        if let say = a?.say, !say.isEmpty { return .failed(say) }
        return .failed(code == 403 ? "The Mac turned the schedule away." : "The Mac answered with an error (\(code)).")
    }

    // "Sun 12-06 18:00 → Mon 02:00  CR Shift: Screener": the shift's name over its times.
    static func split(_ line: String) -> (what: String, when: String) {
        guard let gap = line.range(of: "  ") else { return (line, "") }
        return (String(line[gap.upperBound...]).trimmingCharacters(in: .whitespaces), String(line[..<gap.lowerBound]))
    }
}

// The rows: the action, then what the Mac said.
struct ShiftImportRows: View {
    @ObservedObject private var store = ShiftImport.shared
    @State private var picking = false
    var body: some View {
        Button { picking = true } label: {
            HStack(spacing: 12) {
                TwoLine("Add work schedule", store.phase == .sending ? "Sending it to your Mac…" : "Your Mac puts the week’s shifts on your Calendar.")
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                if store.phase == .sending { ProgressView() } else { Image(systemName: "tablecells.badge.ellipsis").foregroundStyle(.tint).imageScale(.large) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(store.phase == .sending)
        .fileImporter(isPresented: $picking, allowedContentTypes: [ShiftImport.xlsx]) { r in
            if case .success(let url) = r { store.send(file: url) }
        }
        .accessibilityLabel("Add work schedule")
        .accessibilityValue(store.phase == .sending ? "Sending it to your Mac" : "")
        .accessibilityHint("Opens Files to choose the spreadsheet")
        switch store.phase {
        case .added(let say, let shifts):
            Label { Text(say).fontWeight(.semibold) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
            ForEach(Array(shifts.enumerated()), id: \.offset) { _, line in
                let s = ShiftImport.split(line)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.what)
                    if !s.when.isEmpty { Text(s.when).font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
                }
                .accessibilityElement(children: .combine)
            }
        case .failed(let say):
            FailNote(text: say)
        default:
            EmptyView()
        }
    }
}

// The section in Calendar settings.
struct ShiftImportSection: View {
    var body: some View {
        if ShiftImport.macKnown {
            Section { ShiftImportRows() } header: { SectionHead(icon: "briefcase.fill", text: "Work schedule") }
        }
    }
}

// A schedule opened from Files, Mail or the share sheet: the same rows in a sheet over whatever was showing.
struct ShiftImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        NavigationStack {
            List { ShiftImportRows().listRowBackground(GlassRow()) }
                .seaList().background { SeaBackground().ignoresSafeArea() }
                .navigationTitle("Work schedule").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.fontWeight(.semibold).foregroundStyle(.tint) } }
        }
        .tint(ChumbyPalette.acc(scheme == .dark))
        .presentationDetents([.medium, .large])
    }
}

// The build's shots (-pose shifts / shiftsopen): a stand-in schedule sent through the real upload to the stand-in Mac.
enum ShiftImportPose {
    @MainActor static func run() {
        guard ["shifts", "shiftsopen"].contains(ChumbyModel.pose) else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if ChumbyModel.pose == "shiftsopen" { ShiftImport.shared.sheet = true }
            await ShiftImport.shared.upload(Data("PK".utf8) + Data(repeating: 0, count: 200))
        }
    }
}

// The pose, readable off the main actor (UserDefaults is thread-safe).
enum ChumbyModelPose { static var current: String { UserDefaults.standard.string(forKey: "pose") ?? "" } }
