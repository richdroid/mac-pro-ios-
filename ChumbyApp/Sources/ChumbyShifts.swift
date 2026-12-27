import SwiftUI
import UniformTypeIdentifiers
import EventKit

// His job's weekly schedule onto his Calendar, by the Mac (Richard, 12-11): the .xlsx he's sent is handed to the Mac as it
// is (mac-dash shifts-import.js, POST /api/shifts/import), which finds his rows and adds each shift to his iCloud Calendar,
// with no Claude in the loop. Chosen from Alarms, under Calendar ("Add work schedule"), or opened in the app from Files, Mail or
// the share sheet; the Mac's own sentence is the answer, with the shifts it added under it.
@MainActor final class ShiftImport: ObservableObject {
    static let shared = ShiftImport()
    // A failure carries whether sending the same file again could help: the Mac not reached, or its Calendar not taking
    // the shifts. "Not an .xlsx" or "not on that schedule" would only say the same again, so those get the ✕ alone.
    enum Phase: Equatable { case idle, sending, added(String, [String]), failed(String, retry: Bool) }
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
        // Never the last schedule again under this one's Retry.
        guard let data else { last = nil; Task { await settle(.failed("That file couldn’t be opened.", retry: false)) }; return }
        Task { await upload(data) }
    }

    // The last schedule sent, kept in memory for Retry.
    private var last: Data?
    private var busy = false
    func retry() { if let last { Task { await upload(last) } } }
    // The answer's words, held back while its rows open and taken away before they close, so the section under them never
    // passes over words mid-spring (as the app's notes do, model.arriving/fading; seen in gate 2's film, 12-12).
    @Published private(set) var hidden = false
    private var answered: Bool { switch phase { case .added, .failed: return true; default: return false } }
    // To a new phase: words out first if an answer is showing, then the rows in one spring, then new words in.
    private func settle(_ next: Phase) async {
        if answered && !hidden {
            withAnimation(.easeOut(duration: 0.15)) { hidden = true }
            try? await Task.sleep(nanoseconds: 160_000_000)
        }
        let showing: Bool = { switch next { case .added, .failed: return true; default: return false } }()
        hidden = showing
        withAnimation(.snappy) { phase = next }
        guard showing else { return }
        // The List opens the rows in about 0.1 s (gate 3's film); longer held back, the card stood empty for 0.4 s.
        try? await Task.sleep(nanoseconds: 250_000_000)
        if phase == next { withAnimation(.easeIn(duration: 0.18)) { hidden = false } }
    }
    func clear() { Task { await settle(.idle) } }
    func upload(_ data: Data) async {
        // One at a time, from the first tap (the words' fade comes before the phase says so).
        guard !busy else { return }
        busy = true; defer { busy = false }
        last = data
        await settle(.sending)
        Self.note("sending \(data.count) bytes")
        #if canImport(UIKit)
        // Sent from Mail, he may go straight back to it: the answer is still waited for while the app is away.
        var hold = UIBackgroundTaskIdentifier.invalid
        hold = UIApplication.shared.beginBackgroundTask(withName: "Chumby work schedule") { if hold != .invalid { UIApplication.shared.endBackgroundTask(hold); hold = .invalid } }
        defer { if hold != .invalid { UIApplication.shared.endBackgroundTask(hold) } }
        #endif
        let result = await Self.post(data)
        Self.note("answer \(result)")
        Haptic.fire(.tick)
        await settle(result)
    }

    // For the build's shots only: each step with its time, in Caches/shifts-log.txt, so a pose that never answers says why.
    nonisolated static func note(_ line: String) {
        guard !ChumbyModelPose.current.isEmpty, let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        let url = dir.appendingPathComponent("shifts-log.txt"), text = "\(Date().timeIntervalSince1970) \(line)\n"
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(text.utf8)); try? h.close() } else { try? Data(text.utf8).write(to: url) }
    }
    // `week`: the first moment of the week the sheet covers and of the one after (12-27).
    struct Answer: Decodable { var ok: Bool?, say: String?, shifts: [String]?, events: [Shift]?, week: [Double]? }
    // One shift as the Mac read it (12-16, shifts-import.js ?events=1): epoch seconds, the title, place and notes.
    struct Shift: Decodable { var start: Double, end: Double, title: String, location: String?, notes: String? }
    // 12-16 (the coordinator: "it may never have worked from his phone"): the Mac's own way into Calendar is AppleScript,
    // which needs a permission its bridge was never given; from the phone it waited on a dialog on the Mac's dark screen
    // and timed out. Now the Mac only reads the sheet and the phone writes the shifts itself, with the calendar access
    // the app already has for its wake-ups. Without that access, the Mac is asked to add them as before.
    nonisolated static func post(_ data: Data) async -> Phase {
        var own = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        // 12-27: without the calendar the shifts were handed to the Mac, whose own way in was never allowed, so that always failed after a
        // wait. The calendar is asked for here instead, and a refusal says where to allow it.
        if !own && ChumbyModelPose.current.isEmpty {
            own = (try? await EKEventStore().requestFullAccessToEvents()) ?? false
            guard own else { return .failed("Chumby can’t add to your Calendar. Allow Calendars for Chumby in Settings, then try again.", retry: true) }
            await MainActor.run { CalendarWake.shared.allowed = true }
        }
        let first = await send(data, events: own)
        guard own, case .read(let week, let list, let shifts) = first else {
            if case .done(let p) = first { return p }
            return .failed("The Mac answered with an error.", retry: true)
        }
        switch await ShiftWriter.write(shifts, week: week) {
        case .failure(let why): note("calendar refused: \(why.say)"); return .failed(why.say, retry: true)
        case .success(let removed):
            note("wrote \(shifts.count) on the phone, removed \(removed)")
            await MainActor.run { CalendarWake.shared.soon(2) }
            return .added(ShiftWeek.said(shifts: shifts.count, removed: removed), list)
        }
    }
    enum Sent { case done(Phase), read([Double]?, [String], [Shift]) }
    nonisolated static func send(_ data: Data, events: Bool) async -> Sent {
        let address = await MainActor.run { MacMusic.address }
        guard let base = URL(string: address), let host = base.host,
              let url = URL(string: address.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/api/shifts/import" + (events ? "?events=1" : "")) else { return .done(.failed("This app doesn’t know your Mac.", retry: false)) }
        var r = URLRequest(url: url); r.httpMethod = "POST"; r.httpBody = data
        // Reading the sheet and adding to Calendar can take the Mac a while.
        r.timeoutInterval = 90; r.cachePolicy = .reloadIgnoringLocalCacheData
        r.setValue("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", forHTTPHeaderField: "Content-Type")
        r.setValue("\(base.scheme ?? "https")://\(host)\(base.port.map { ":\($0)" } ?? "")", forHTTPHeaderField: "Origin")
        r.setValue("1", forHTTPHeaderField: "x-dash")
        let body: Data, resp: URLResponse
        do { (body, resp) = try await URLSession.shared.data(for: r) }
        // Out of time after it was sent, the Mac may still be adding them: never said as unreachable.
        catch let e as URLError where e.code == .timedOut { note("error \(e)"); return .done(.failed("Your Mac didn’t answer in time. Check Calendar before sending it again.", retry: true)) }
        catch { note("error \(error)"); return .done(.failed("Can’t reach the Mac. Try again when it answers.", retry: true)) }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        note("status \(code) \(body.count) bytes")
        let a = try? JSONDecoder().decode(Answer.self, from: body)
        if code == 200, a?.ok == true {
            let list = a?.shifts ?? []
            // Read for the phone to add; a Mac from before 12-16 has added them itself and sends no events.
            if events, let evs = a?.events, !evs.isEmpty { return .read(a?.week, list, evs) }
            return .done(.added(a?.say ?? "Added \(list.count) shift\(list.count == 1 ? "" : "s") to your Calendar.", list))
        }
        // Shifts read but not added is Calendar's refusal (its permission, or Calendar not answering): worth sending again.
        let again = code >= 500 || (a?.shifts?.isEmpty == false)
        if let say = a?.say, !say.isEmpty { return .done(.failed(say, retry: again)) }
        return .done(.failed(code == 403 ? "The Mac turned the schedule away." : "The Mac answered with an error (\(code)).", retry: code >= 500))
    }

    // "Sun 12-06 18:00 → Mon 02:00  CR Shift: Screener" as the app says dates: "Screener" over "Sun, Dec 6 · 6:00 PM –
    // 2:00 AM". The role alone (every one of his shifts is a "CR Shift"); the Mac's own line if it isn't in that shape.
    static func split(_ line: String, now: Date = Date(), calendar: Calendar = .current) -> (what: String, when: String) {
        guard let gap = line.range(of: "  ") else { return (line, "") }
        let title = String(line[gap.upperBound...]).trimmingCharacters(in: .whitespaces)
        let what = title.range(of: ": ").map { String(title[$0.upperBound...]) }.flatMap { $0.isEmpty ? nil : $0 } ?? title
        let stamp = String(line[..<gap.lowerBound])
        return (what, when(stamp, now: now, calendar: calendar) ?? stamp)
    }
    static func when(_ stamp: String, now: Date, calendar: Calendar) -> String? {
        let n = stamp.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard n.count == 6, (1...12).contains(n[0]), (1...31).contains(n[1]) else { return nil }
        // The year that puts the day nearest today (a schedule for the first week of January, sent in December).
        let year = calendar.component(.year, from: now)
        let starts = [year - 1, year, year + 1].compactMap { calendar.date(from: DateComponents(year: $0, month: n[0], day: n[1], hour: n[2], minute: n[3])) }
        guard let start = starts.min(by: { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }),
              var end = calendar.date(bySettingHour: n[4], minute: n[5], second: 0, of: start) else { return nil }
        if end <= start { end = calendar.date(byAdding: .day, value: 1, to: end) ?? end }
        let day = DateFormatter(); day.calendar = calendar; day.timeZone = calendar.timeZone; day.setLocalizedDateFormatFromTemplate("EEEMMMd")
        let time = DateFormatter(); time.calendar = calendar; time.timeZone = calendar.timeZone; time.dateStyle = .none; time.timeStyle = .short
        return "\(day.string(from: start)) · \(time.string(from: start)) – \(time.string(from: end))"
    }
}

// The rows: the action, then what the Mac said. Each row keeps one identity whatever the phase, so the answer comes in as
// one list spring while the action row changes in place.
struct ShiftImportRows: View {
    // In the sheet, Done puts the answer away: no second ✕ beside it. In Alarms' Calendar card the days themselves are listed just
    // above, so the answer is its one line, not the shifts over again.
    enum Place { case sheet, card }
    var place = Place.card
    var inSheet: Bool { place == .sheet }
    @ObservedObject private var store = ShiftImport.shared
    @Environment(\.colorScheme) private var scheme
    @State private var picking = false
    var sending: Bool { store.phase == .sending }
    var added: (say: String, shifts: [String])? { if case .added(let say, let list) = store.phase { return (say, list) }; return nil }
    var failure: (say: String, retry: Bool)? { if case .failed(let say, let retry) = store.phase { return (say, retry) }; return nil }
    var body: some View {
        Group { rows }.animation(.snappy, value: store.phase)
    }
    @ViewBuilder private var rows: some View {
        // Dimmed by the phase itself, not .disabled: in the List the disabled look stayed on for 0.45 s after the answer and
        // then snapped back (gate 3's film).
        Button { if !sending { picking = true } } label: {
            // As "Add alarm" above it: the plus in the icon column, the action's words in the accent.
            HStack(spacing: 8) {
                Label {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Add work schedule").font(.body.weight(.semibold))
                        Text(sending ? "Adding the shifts…" : "From the week’s spreadsheet").font(.subheadline).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: "plus.circle.fill").font(.body.weight(.semibold)) }
                    .foregroundStyle(ChumbyPalette.acc(scheme == .dark))
                Spacer(minLength: 8)
                if sending { ProgressView() }
            }
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .opacity(sending ? 0.45 : 1)
            .contentShape(Rectangle())
            // The row's own words switch at once, never cross-faded under the rows springing in below.
            .transaction { $0.animation = nil }
        }
        .buttonStyle(.plain)
        .fileImporter(isPresented: $picking, allowedContentTypes: [ShiftImport.xlsx]) { r in
            if case .success(let url) = r { store.send(file: url) }
        }
        .accessibilityLabel("Add work schedule")
        .accessibilityValue(sending ? "Your Mac is adding the shifts" : "")
        .accessibilityHint("Opens Files to choose the spreadsheet")
        if let added {
            // The tick on the words' first line, as a FailNote's mark is, and the row's line from the card's margin like the rows
            // under it (a Label centred the tick on two lines and started the line under the words).
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(added.say).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if !inSheet { ShiftDismiss { store.clear() } }
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            .opacity(store.hidden ? 0 : 1)
            if inSheet { ForEach(Array(added.shifts.enumerated()), id: \.offset) { _, line in
                let s = ShiftImport.split(line)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.what)
                    if !s.when.isEmpty { Text(s.when).font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
                }
                .accessibilityElement(children: .combine)
                .opacity(store.hidden ? 0 : 1)
            } }
        }
        if let failure { FailNote(text: failure.say, dismiss: inSheet ? nil : { store.clear() }, retry: failure.retry ? { store.retry() } : nil).opacity(store.hidden ? 0 : 1) }
    }
}
// The ✕ that puts the answer away, drawn as the one on a FailNote with no Retry ("not on that schedule"), so the same spot
// shows the same ✕ whatever the answer.
struct ShiftDismiss: View {
    @Environment(\.colorScheme) private var scheme
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill").font(.body).symbolRenderingMode(.palette).foregroundStyle(.white, ChumbyPalette.acc(scheme == .dark))
                .frame(minWidth: 44, minHeight: 32, alignment: .trailing).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Dismiss")
    }
}

// A schedule opened from Files, Mail or the share sheet: the same rows in a sheet over whatever was showing.
struct ShiftImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        NavigationStack {
            List { ShiftImportRows(place: .sheet).listRowBackground(GlassRow()) }
                .seaList()
                .contentMargins(.top, 8, for: .scrollContent).background { SeaBackground().ignoresSafeArea() }
                .navigationTitle("Work schedule").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.fontWeight(.semibold).foregroundStyle(.tint) } }
        }
        .tint(ChumbyPalette.acc(scheme == .dark))
        // Full height: edge to edge on the Duo, as its sheets are, never the floating half sheet.
        .presentationDetents([.large])
    }
}

// The build's shots (-pose shifts / shiftsopen): a stand-in schedule sent through the real upload to the stand-in Mac.
// The shifts into his iCloud calendar "Calendar", where his earlier weeks are (as the Mac's add-shifts does): the schedule speaks
// for its whole week (ShiftWeek), so a shift it no longer has goes, and one still there is brought up to date in place. Each has a
// reminder two hours before. All of it in one commit, or none.
enum ShiftWriter {
    struct Refused: Error { var say: String }
    static func target(_ store: EKEventStore) -> EKCalendar? {
        let cals = store.calendars(for: .event).filter { $0.allowsContentModifications }
        return cals.first { $0.title == "Calendar" && $0.source.sourceType == .calDAV } ?? cals.first { $0.title == "Calendar" } ?? store.defaultCalendarForNewEvents
    }
    static func write(_ shifts: [ShiftImport.Shift], week: [Double]?) async -> Result<Int, Refused> {
        let store = EKEventStore()
        guard let cal = target(store) else { return .failure(Refused(say: "There’s no calendar here to add the shifts to.")) }
        let starts = shifts.map { Date(timeIntervalSince1970: $0.start) }
        var old: [EKEvent] = []
        for w in ShiftWeek.windows(week: week, starts: starts) {
            old += store.events(matching: store.predicateForEvents(withStart: w.start, end: w.end, calendars: [cal]))
                .filter { ($0.title ?? "").hasPrefix("CR Shift") && $0.startDate >= w.start && $0.startDate < w.end }
        }
        let c = ShiftWeek.change(old: old.map { $0.startDate }, new: starts)
        do {
            for i in c.remove { try store.remove(old[i], span: .thisEvent, commit: false) }
            for (event, n) in c.update.map({ (old[$0.key], $0.value) }) + c.add.map({ (EKEvent(eventStore: store), $0) }) {
                let x = shifts[n]
                if event.calendar == nil { event.calendar = cal }
                event.title = x.title; event.startDate = starts[n]; event.endDate = Date(timeIntervalSince1970: x.end)
                if let l = x.location, !l.isEmpty { event.location = l }
                if let t = x.notes, !t.isEmpty { event.notes = t }
                if (event.alarms ?? []).isEmpty { event.addAlarm(EKAlarm(relativeOffset: -2 * 3600)) }
                try store.save(event, span: .thisEvent, commit: false)
            }
            try store.commit()
            return .success(c.remove.filter { i in !starts.contains { abs($0.timeIntervalSince(old[i].startDate)) < 60 } }.count)
        } catch {
            store.reset()
            return .failure(Refused(say: "Calendar didn’t take the shifts: \(error.localizedDescription)"))
        }
    }
}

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
