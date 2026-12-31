import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// Claude's sign-in from the phone (Richard, 2026-12-12: "When the Claude sign-in thing happens, I want a streamlined way
// to do it in the Mac Pro app, a streamlined way of like knowing that when it's happening, and I guess like a way to do
// it, like email sign-in and everything"). That day the Mac's sessions stopped with "this login reached its time limit",
// and the Mac is headless, so signing in again meant a trip to it.
//
// Knowing: the Mac watches its sign-in (claude-auth.js) and pushes "Claude needs you to sign in", or "Claude's sign-in ends
// Mon, Jan 11" three days ahead; the same is a row in the Status banner and a card at the top of the Claude tab. A tap on
// any of them opens this sheet (macproapp://claude/signin).
// Doing: Claude Code's own sign-in runs on the Mac; its page opens here in Safari, where he signs in with his email; the
// page then shows a code, which comes back here (found on the clipboard as he returns, or pasted) and goes to the Mac
// once. The Mac stays signed in as before until the new sign-in is complete. The code is never kept on the phone.

enum ClaudeCode {
    // What the sign-in page shows: "<code>#<state>". Spaces and line breaks from a copy are dropped.
    static func clean(_ s: String) -> String? {
        let t = s.components(separatedBy: .whitespacesAndNewlines).joined()
        return t.range(of: "^[A-Za-z0-9._~-]{8,400}#[A-Za-z0-9._~-]{8,400}$", options: .regularExpression) != nil ? t : nil
    }
}

// At the top of the Claude tab while the sign-in needs him: what's wrong and the one thing to do. Ending soon is one
// compact row, so the sessions stay where he expects them for those three days (Claude tab order, 2026-11-10).
// He has just signed Claude in from this iPhone, and the Mac said so. For a minute and a half a status that still says
// "needed" is an old one (the Mac answers from its last drawn status and raises its alerts once a minute).
enum ClaudeSignedIn {
    @MainActor static var at: Date?
    @MainActor static var justNow: Bool { at.map { Date().timeIntervalSince($0) < 90 } ?? false }
}

struct ClaudeSignInCard: View {
    @EnvironmentObject var model: AppModel
    let auth: Status.ClaudeAuth
    var body: some View {
        Section {
            if auth.needed {
                HStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.badge.exclamationmark").font(.title2).foregroundStyle(.red).frame(width: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Claude needs you to sign in").font(.body.weight(.semibold))
                        Text("Sessions on the Mac can’t run until you do.").font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 2)
                Button { model.claudeSignInGo = true; model.claudeSignIn = true } label: { Text("Sign In").font(.body.weight(.semibold)).frame(maxWidth: .infinity).frame(minHeight: 32) }
                    .buttonStyle(.borderedProminent).tint(.red)
                    .accessibilityIdentifier("claude.signin")
            } else {
                HStack(spacing: 12) {
                    Image(systemName: "clock.badge.exclamationmark").font(.title3).foregroundStyle(.orange).frame(width: 28)
                    // Its one fact whole, never cut off: shorter words before an ellipsis (rule 11-13).
                    ViewThatFits(in: .horizontal) {
                        Text("Sign-in ends \(auth.untilText ?? "soon")").fixedSize()
                        Text("Ends \(auth.untilText ?? "soon")").fixedSize()
                        Text("Ends \(auth.untilShort ?? "soon")").fixedSize()
                    }
                    .font(.body.weight(.semibold))
                    Spacer(minLength: 8)
                    Button("Sign In") { model.claudeSignInGo = true; model.claudeSignIn = true }
                        .buttonStyle(.bordered).tint(macBlue).font(.body.weight(.semibold))
                        .accessibilityIdentifier("claude.signin")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .place("claude-signin")
    }
}

// The sign-in as it stands, in the Claude Code section, with a way to sign in again early.
struct ClaudeSignInRows: View {
    @EnvironmentObject var model: AppModel
    let auth: Status.ClaudeAuth
    var body: some View {
        LabeledContent {
            Text(auth.needed ? "Needs sign-in" : auth.untilText.map { "Until \($0)" } ?? "Signed in")
                .foregroundStyle(auth.needed ? .red : auth.expiring ? .orange : .secondary)
        } label: {
            Text("Claude sign-in")
            if let e = auth.email { Text(e) }
        }
        // Only while the card at the top isn't showing: one door to the sheet at a time.
        if !(auth.needed || auth.expiring) { Button("Sign In Again") { model.claudeSignIn = true }.accessibilityIdentifier("claude.signin.again") }
    }
}

// Whether a sheet is wider than it is tall, whatever the keyboard takes of it. Open upright the keyboard leaves it wider
// than tall: the sheet went to its two halves with the first tap in a box, the box was made anew without his finger in it,
// and the keyboard went again, so nothing could be typed (film land-apple, 12-23). Judged since by the tallest it had been at
// one width, it did the same again: the keyboard takes width too there (about 75 pt, film installs-signin 12-31), which read
// as a turn. A keyboard only ever takes: with neither side longer than before, and no less wide than by its share, it is the
// same sheet with one up. The phone turned or opened makes a side longer, folded up it is far narrower: those start afresh.
struct SheetPosture {
    private var whole: CGSize = .zero
    init() {}
    private func known(_ s: CGSize) -> CGSize { s.width <= whole.width + 1 && s.width > whole.width - 120 && s.height <= whole.height + 1 ? whole : s }
    func wide(_ s: CGSize) -> Bool { let k = known(s); return k.width > k.height }
    mutating func saw(_ s: CGSize) { whole = known(s) }
}

struct ClaudeSignInSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    enum Step: Equatable { case start, code, checking, done, failed }
    @State private var step: Step = .start
    @State private var url: URL?
    @State private var email: String?
    @State private var code = ""
    @State private var busy = false
    @State private var note: String?
    @State private var until: Double?
    @State private var clipCount = -1
    @State private var restarted = false
    @State private var slow = false
    @State private var flat = false
    @State private var posture = SheetPosture()
    @FocusState private var typing: Bool
    // Whether the sheet is still up, for work that outlives it (a start still on its way to the Mac).
    private final class Up { var open = true }
    @State private var up = Up()

    private var valid: Bool { ClaudeCode.clean(code) != nil }
    private var knownEmail: String? { email ?? model.status?.claude.auth?.email }

    var body: some View {
        NavigationStack {
            GeometryReader { g in
                // Open flat the sheet spans the hinge: what it says in the left pane, what to do in the right, nothing on
                // the fold (checklist 26, as Settings does it).
                Group {
                    if let fold = Self.fold(g, posture) {
                        HStack(spacing: 0) {
                            // The bar's centred title would sit on the hinge: the left pane carries the name instead.
                            Form {
                                Section { Text("Sign in to Claude").font(.title2.weight(.bold)) }
                                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 0))
                                info
                            }
                            .frame(width: max(fold.minX - 12, 200))
                            Spacer(minLength: 0)
                            Form { actions }.frame(width: max(g.size.width - fold.maxX - 12, 200))
                        }
                    } else {
                        Form { info; actions }
                    }
                }
                .onChange(of: g.size, initial: true) { _, s in posture.saw(s); flat = Self.fold(g, posture) != nil }
            }
            .navigationTitle(flat ? "" : "Sign in to Claude")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // The slot always holds one button, so the title never moves: Cancel, and Done once signed in.
                ToolbarItem(placement: .cancellationAction) {
                    if step == .done { Button("Done") { dismiss() }.fontWeight(.semibold).accessibilityIdentifier("claude.done") }
                    else { Button("Cancel") { dismiss() }.disabled(step == .checking && !slow) }
                }
            }
            .animation(.snappy, value: step)
        }
        .interactiveDismissDisabled(step == .checking && !slow)
        .onAppear {
            up.open = true
            stage()
            // From the card or the push the sign-in page opens at once: "Sign In" there was the ask, and a second
            // button to press said nothing new. (Sign In Again, a link, the banner row: the steps first, as before.)
            if model.claudeSignInGo { model.claudeSignInGo = false; if step == .start, !busy { begin() } }
        }
        // Back from Safari with the code copied: filled in and sent, no paste needed.
        .onChange(of: phase) { _, p in if p == .active { pickUpCode() } }
        // A sign-in left open on the Mac is ended with the sheet; a finished one has nothing to end.
        .onDisappear { up.open = false; model.claudeSignInGo = false; if url != nil, step != .done { Task { _ = try? await model.api.claudeLogin("cancel") } } }
    }

    // Where the hinge is, in the sheet's own space, when the sheet lies across it (open flat); nil otherwise.
    static func fold(_ g: GeometryProxy, _ posture: SheetPosture) -> CGRect? {
        guard posture.wide(g.size) else { return nil }
        #if os(iOS)
        if #available(iOS 27.1, *), let c = g.reservedRegions(kind: .division, options: .includeInactive).first?.frame, c.minX > 150, c.maxX < g.size.width - 150 {
            return c.insetBy(dx: -max(0, 24 - c.width / 2), dy: 0)
        }
        #endif
        return CGRect(x: g.size.width / 2 - 24, y: 0, width: 48, height: g.size.height)
    }

    @ViewBuilder private var info: some View {
        switch step {
        case .start: startInfo
        case .code: codeInfo
        case .checking: checkingInfo
        case .done: doneInfo
        case .failed: failedInfo
        }
    }
    @ViewBuilder private var actions: some View {
        switch step {
        case .start: startActions
        case .code: codeActions
        case .checking: EmptyView()
        case .done: EmptyView()
        case .failed: failedActions
        }
    }

    // ---- Steps -------------------------------------------------------------------------------------------------------
    @ViewBuilder private var startInfo: some View {
        Section {
            stepRow(1, "Open Claude’s sign\u{2011}in page", "It opens in Safari.")
            stepRow(2, "Sign in with your email", knownEmail)
            stepRow(3, "Copy the code it shows", "Then come back here. The code fills in by itself.")
        } footer: {
            Text("The Mac stays signed in as it is until you finish.")
        }
    }
    @ViewBuilder private var startActions: some View {
        Section {
            Button { begin() } label: {
                HStack { Spacer(); if busy { ProgressView().padding(.trailing, 6) }; Text(busy ? "Opening…" : "Open Sign-in Page").font(.body.weight(.semibold)); Spacer() }
                    .frame(minHeight: 34)
            }
            .buttonStyle(.borderedProminent).disabled(busy)
            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            .accessibilityIdentifier("claude.open")
            if let note { FailText(note) }
        }
    }

    @ViewBuilder private var codeInfo: some View {
        Section {
            TextField("Paste the code", text: $code, axis: .vertical)
                .font(.body.monospaced()).lineLimit(1...3)
                .focused($typing)
                #if os(iOS)
                .textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.oneTimeCode)
                #endif
                .submitLabel(.go).onSubmit { if valid { send() } }
                .accessibilityIdentifier("claude.code")
            #if os(iOS)
            if code.isEmpty {
                PasteButton(payloadType: String.self) { s in
                    Task { @MainActor in code = s.first.flatMap(ClaudeCode.clean) ?? s.first ?? ""; if valid { send() } }
                }
                .labelStyle(.titleAndIcon).buttonBorderShape(.capsule)
            }
            #endif
        } header: {
            Text("Code from the sign-in page")
        } footer: {
            if !code.isEmpty && !valid { Text("That isn’t the whole code. Copy it again from the sign-in page.").foregroundStyle(.red) }
            else { Text("After you sign in, the page shows a code to copy.") }
        }
    }
    @ViewBuilder private var codeActions: some View {
        Section {
            Button { send() } label: { Text("Sign In").font(.body.weight(.semibold)).frame(maxWidth: .infinity).frame(minHeight: 34) }
                .buttonStyle(.borderedProminent).disabled(!valid)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                .accessibilityIdentifier("claude.send")
        }
        Section {
            Button("Open the Sign-in Page Again") { if let url { open(url) } }
        }
    }

    @ViewBuilder private var checkingInfo: some View {
        Section {
            HStack(spacing: 12) { ProgressView(); Text(slow ? "Still waiting for the Mac…" : "Signing in on the Mac…").foregroundStyle(.secondary) }
                .frame(maxWidth: .infinity, minHeight: 60)
        } footer: {
            if slow { Text("Cancel ends this sign-in. The Mac stays signed in as it was.") }
        }
    }

    @ViewBuilder private var doneInfo: some View {
        Section {
            VStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 52)).foregroundStyle(.green).symbolRenderingMode(.hierarchical)
                Text("Claude is signed in").font(.title3.weight(.semibold))
                VStack(spacing: 2) {
                    if let e = knownEmail { Text(e) }
                    if let until { Text("Good until \(Date(timeIntervalSince1970: until / 1000).formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))") }
                    if restarted { Text("Sessions on the Mac are starting again.") }
                }
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 18)
        }
    }

    @ViewBuilder private var failedInfo: some View {
        Section {
            Label { Text(note ?? "The sign-in didn’t finish.").fixedSize(horizontal: false, vertical: true) } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        } footer: { Text("The Mac is still signed in as it was.") }
    }
    @ViewBuilder private var failedActions: some View {
        Section {
            Button { url = nil; code = ""; note = nil; step = .start; begin() } label: {
                Text("Start Again").font(.body.weight(.semibold)).frame(maxWidth: .infinity).frame(minHeight: 34)
            }
            .buttonStyle(.borderedProminent)
            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            .accessibilityIdentifier("claude.again")
        }
    }

    private func stepRow(_ n: Int, _ title: String, _ detail: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: "\(n).circle.fill").font(.title3).foregroundStyle(macBlue).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 6 }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail { Text(detail).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .padding(.vertical, 2)
    }

    // ---- Actions -----------------------------------------------------------------------------------------------------
    private func begin() {
        busy = true; note = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                let a = try await model.api.claudeLogin("start")
                // Closed while the Mac was getting the page (up to 40 s): Safari is not opened behind his back, and the
                // sign-in just started on the Mac is ended.
                // (Not when the sheet is up again: that sign-in is the one the new sheet is using.)
                guard up.open else { if a.ok, !model.claudeSignIn { _ = try? await model.api.claudeLogin("cancel") }; return }
                guard a.ok, let s = a.url, let u = URL(string: s) else { note = a.say ?? "The Mac didn’t give a sign-in page."; return }
                url = u; email = a.email ?? email
                step = .code
                open(u)
            } catch { note = AppModel.say(error) }
        }
    }
    private func open(_ u: URL) {
        #if canImport(UIKit)
        clipCount = UIPasteboard.general.changeCount
        #endif
        openURL(u)
    }
    private func pickUpCode() {
        #if canImport(UIKit)
        guard step == .code, code.isEmpty, !busy else { return }
        let pb = UIPasteboard.general
        // Only something copied since the page opened, so nothing older is read (and iOS asks before it's read).
        guard pb.changeCount != clipCount, pb.hasStrings else { return }
        clipCount = pb.changeCount
        if let s = pb.string, let c = ClaudeCode.clean(s) { code = c; send() }
        #endif
    }
    private func send() {
        guard let c = ClaudeCode.clean(code), step == .code else { return }
        typing = false
        step = .checking; slow = false
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            if step == .checking { slow = true }
        }
        Task { @MainActor in
            do {
                let a = try await model.api.claudeLogin("code", ["code": c])
                code = ""
                if a.ok {
                    email = a.email ?? email; until = a.expiresAt; restarted = a.restarted == true
                    step = .done
                    Haptic.fire(.done)
                    // Signed in on the Mac's own word: its card, its banner row and its notice go now. The Mac's next
                    // status is often one drawn before the sign-in, and still said "needs signing in" for up to a minute.
                    ClaudeSignedIn.at = Date()
                    AlertWatch.shared.putAway("claude:signin")
                    // Said, then out of his way: the sheet closes a moment after "Claude is signed in" (Done still closes
                    // it sooner).
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        if step == .done { dismiss() }
                    }
                    await model.refresh()
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    await model.refresh()
                } else if a.restart == true {
                    Haptic.fire(.fail); note = a.say; url = nil; step = .failed
                } else {
                    note = a.say; step = .code
                }
            } catch {
                code = ""; note = AppModel.say(error); url = nil; step = .failed
            }
        }
    }

    // The build's shots of each step (-signInStage code|filled|checking|done|failed), with no Mac behind them.
    private func stage() {
        guard let s = UserDefaults.standard.string(forKey: "signInStage") else { return }
        let sample = URL(string: "https://claude.com/cai/oauth/authorize?code=true")!
        switch s {
        case "code": url = sample; step = .code
        case "filled": url = sample; code = "Xy3kP9qL0aZt7RmW2bNc5VdE8fGh#q7Lm2Nx9Pz4Rt6Vb8Kc"; step = .code
        case "checking": url = sample; step = .checking
        case "done": until = (Date().timeIntervalSince1970 + 30 * 86400) * 1000; restarted = true; step = .done
        case "slow": url = sample; step = .checking; slow = true
        case "failed": url = nil; note = "That code didn’t work. Codes only work once, so start again."; step = .failed
        default: break
        }
    }
}
