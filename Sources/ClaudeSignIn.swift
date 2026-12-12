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

// At the top of the Claude tab while the sign-in needs him (or soon will): what's wrong and the one thing to do.
struct ClaudeSignInCard: View {
    @EnvironmentObject var model: AppModel
    let auth: Status.ClaudeAuth
    var body: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: auth.needed ? "person.crop.circle.badge.exclamationmark" : "clock.badge.exclamationmark")
                    .font(.title2).foregroundStyle(auth.needed ? .red : .orange).frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(auth.needed ? "Claude needs you to sign in" : "Claude’s sign-in ends \(auth.untilText ?? "soon")").font(.body.weight(.semibold))
                    Text(auth.needed ? "Sessions on the Mac can’t run until you do." : "Sign in again before then. It takes a minute from here.")
                        .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 2)
            Button { model.claudeSignIn = true } label: { Text("Sign In").font(.body.weight(.semibold)).frame(maxWidth: .infinity).frame(minHeight: 32) }
                .buttonStyle(.borderedProminent).tint(auth.needed ? .red : macBlue)
                .accessibilityIdentifier("claude.signin")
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
        Button("Sign In Again") { model.claudeSignIn = true }.accessibilityIdentifier("claude.signin.again")
    }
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
    @FocusState private var typing: Bool

    private var valid: Bool { ClaudeCode.clean(code) != nil }
    private var knownEmail: String? { email ?? model.status?.claude.auth?.email }

    var body: some View {
        NavigationStack {
            Form {
                switch step {
                case .start: startSection
                case .code: codeSection
                case .checking: checkingSection
                case .done: doneSection
                case .failed: failedSection
                }
            }
            .navigationTitle("Sign in to Claude")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if step != .done { Button("Cancel") { dismiss() }.disabled(step == .checking) }
                }
            }
            .animation(.snappy, value: step)
        }
        .interactiveDismissDisabled(step == .checking)
        .onAppear(perform: stage)
        // Back from Safari with the code copied: filled in and sent, no paste needed.
        .onChange(of: phase) { _, p in if p == .active { pickUpCode() } }
        // A sign-in left open on the Mac is ended with the sheet; a finished one has nothing to end.
        .onDisappear { if url != nil, step != .done, step != .checking { Task { _ = try? await model.api.claudeLogin("cancel") } } }
    }

    // ---- Steps -------------------------------------------------------------------------------------------------------
    @ViewBuilder private var startSection: some View {
        Section {
            stepRow(1, "Open Claude’s sign-in page", "It opens in Safari.")
            stepRow(2, "Sign in with your email", knownEmail)
            stepRow(3, "Copy the code it shows", "Then come back here. The code fills in by itself.")
        } footer: {
            Text("The Mac stays signed in as it is until you finish.")
        }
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

    @ViewBuilder private var codeSection: some View {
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

    @ViewBuilder private var checkingSection: some View {
        Section {
            HStack(spacing: 12) { ProgressView(); Text("Signing in on the Mac…").foregroundStyle(.secondary) }
                .frame(maxWidth: .infinity, minHeight: 60)
        }
    }

    @ViewBuilder private var doneSection: some View {
        Section {
            VStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 52)).foregroundStyle(.green).symbolRenderingMode(.hierarchical)
                Text("Claude is signed in").font(.title3.weight(.semibold))
                VStack(spacing: 2) {
                    if let e = knownEmail { Text(e) }
                    if let until { Text("Good until \(Date(timeIntervalSince1970: until / 1000).formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))") }
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 18)
        }
        Section {
            Button { dismiss() } label: { Text("Done").font(.body.weight(.semibold)).frame(maxWidth: .infinity).frame(minHeight: 34) }
                .buttonStyle(.borderedProminent)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                .accessibilityIdentifier("claude.done")
        }
    }

    @ViewBuilder private var failedSection: some View {
        Section {
            Label { Text(note ?? "The sign-in didn’t finish.").fixedSize(horizontal: false, vertical: true) } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        } footer: { Text("The Mac is still signed in as it was.") }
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
        step = .checking
        Task { @MainActor in
            do {
                let a = try await model.api.claudeLogin("code", ["code": c])
                code = ""
                if a.ok {
                    email = a.email ?? email; until = a.expiresAt
                    step = .done
                    Haptic.fire(.done)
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
        case "done": until = (Date().timeIntervalSince1970 + 30 * 86400) * 1000; step = .done
        case "failed": url = nil; note = "That code didn’t work. Codes only work once, so start again."; step = .failed
        default: break
        }
    }
}
