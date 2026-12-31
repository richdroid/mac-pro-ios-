import SwiftUI

// The apps he added, on the Apps screen: each row's one control and what it says under the name, from InstallStand's rule;
// the Mac's word on a copy's way here; and Apple's sign-in on the Mac, which new apps are signed with (2026-12-23).

// How far iOS has got with fetching a copy from the Mac: "none", "asked", "taking", "sent" or "stopped", how long ago (ms).
struct InstallWay: Decodable { let state: String; let ago: Double; let got: Double; let size: Double }
extension API {
    // An older Mac doesn't know the request and answers 404.
    func installWay(_ file: String) async throws -> InstallWay {
        let term = file.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? file
        return try JSONDecoder().decode(InstallWay.self, from: try await data("/api/ios-delivery?file=\(term)"))
    }
    func appleSignIn() async throws -> Status.SeedStatus.Apple { try JSONDecoder().decode(Status.SeedStatus.Apple.self, from: try await data("/api/ios-apple")) }
}

extension InstallStand.Tone {
    var color: Color { switch self { case .plain: .secondary; case .orange: .orange; case .bad: .red } }
}
extension Status.SeedApp {
    // Never known to have been on this iPhone: a first install, not an update.
    var firstCopy: Bool { !testFlight && phoneBuild.isEmpty && installedAt <= 0 }
    @MainActor func stand(in seed: Status.SeedStatus?) -> InstallStand {
        let ota = OTAInstaller.shared
        var f = InstallStand.Facts()
        f.state = state; f.build = build; f.phoneBuild = phoneBuild
        f.hasLink = own && UpdatesSection.link(self) != nil; f.reachable = seed?.reachable ?? false
        f.daysLeft = SeedSection.daysLeft(self)
        f.ready = sign?.state; f.readySay = sign?.say ?? ""; f.left = sign?.left ?? []
        f.nextAt = sign?.nextAt.map { Date(timeIntervalSince1970: $0 / 1000) }
        // An older Mac's message can be its tool's own line ("Error: Idevice error …"): what it means, in his words.
        f.message = message.hasPrefix("Error") ? InstallStand.didNotWork : message
        f.sentAt = sentAt.map { Date(timeIntervalSince1970: $0 / 1000) }
        f.appleOut = seed?.apple?.needed ?? false; f.wasOpened = ota.wasOpened(self); f.way = ota.ways[id]
        return InstallStand.of(f)
    }
}

// The row's one control. A capsule when there's something to tap, a spinner while it's under way, nothing when there's
// nothing to do; never a dimmed one that looks as if it might work.
struct InstallKey: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var ota = OTAInstaller.shared
    let app: Status.SeedApp
    let stand: InstallStand
    var seeding = false
    // Asked of the Mac and not answered yet.
    @State private var asked = false
    var body: some View {
        Group {
            switch stand.act {
            case .none: EmptyView()
            case .busy: ProgressView().controlSize(.regular).frame(minWidth: 64, minHeight: 32).accessibilityLabel(stand.note ?? stand.line)
            case .install(let verb, let strong):
                Button(verb) { ota.install([app]) }.rowCapsule(prominent: strong).disabled(ota.running)
                    .accessibilityLabel("\(verb) \(app.name) build \(app.build)").accessibilityIdentifier("install.\(app.name)")
            case .wifi(let verb): key(verb, "ios-seed", strong: true).disabled(seeding)
            case .again: key("Try Again", "ios-presign", strong: false)
            case .signIn: Button("Sign In") { ota.appleSignIn = true }.rowCapsule().accessibilityIdentifier("apple.signin.\(app.name)")
            }
        }
        .fixedSize()
        .findSpot("key.\(app.name)")
    }
    private func key(_ title: String, _ action: String, strong: Bool) -> some View {
        Button(title) {
            guard !asked else { return }
            asked = true; ota.say(app.id, nil)
            Task { let e = await model.run(action, ["file": app.file]); ota.say(app.id, e); asked = false }
        }
        .rowCapsule(prominent: strong)
        .opacity(asked ? 0 : 1).overlay { if asked { ProgressView() } }
        .accessibilityIdentifier("again.\(app.name)")
    }
}
// Under the row: what's in the way, or what went wrong.
struct InstallNote: View {
    @ObservedObject private var ota = OTAInstaller.shared
    let app: Status.SeedApp
    let stand: InstallStand
    var body: some View {
        if let t = ota.saying[app.id] ?? stand.note {
            Text(t).font(.footnote).foregroundStyle(ota.saying[app.id] != nil || stand.noteBad ? Color.red : .secondary)
                .fixedSize(horizontal: false, vertical: true).transition(.opacity)
                .accessibilityIdentifier("note.\(app.name)")
        }
    }
}

// ---- Apple's sign-in ----------------------------------------------------------------------------------------------------

// At the top of the Apps screen while Apple wants him to sign in again: which apps wait on it, and the way in. Nothing at
// all while it's fine, or when he has added no apps.
struct AppleSignInSection: View {
    let seed: Status.SeedStatus
    var body: some View {
        if let a = seed.apple, a.needed, a.state == "expired" || !(a.blocks ?? "").isEmpty, seed.apps.contains(where: { $0.own && !$0.testFlight }) {
            let waits = a.blocks ?? ""
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "person.crop.circle.badge.exclamationmark").font(.title).foregroundStyle(.orange).frame(width: 58)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.state == "out" ? "Sign in to Apple" : "Sign in to Apple again").font(.headline)
                        Text(waits.isEmpty ? "Your apps still install. New ones may need it." : waits.contains(" and ") ? "\(waits) wait for it." : "\(waits) waits for it.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("Sign In") { OTAInstaller.shared.appleSignIn = true }.rowCapsule().fixedSize().accessibilityIdentifier("apple.signin")
                }
                .padding(.vertical, 6)
            }
            .place("apple-signin")
        }
    }
}

// Email and password, then Apple's code, then done; both sealed on this iPhone, handed to Apple by the Mac, and kept by
// neither. It was only on the web dashboard. What the sheet says at each step is what the Mac has heard from Apple.
struct AppleSignInSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    enum Step: Equatable { case start, checking, code, done }
    @State private var step: Step = .start
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var texted = false
    @State private var note: String?
    // This Mac can't say how a sign-in is going (its dashboard is from before 12-23): nothing is sent to it.
    @State private var cannot = false
    @State private var flat = false
    @State private var posture = SheetPosture()
    @State private var watch: Task<Void, Never>?
    @FocusState private var focus: Field?
    enum Field { case email, password, code }

    var body: some View {
        NavigationStack {
            GeometryReader { g in
                // Open flat the sheet spans the hinge: what it says on the left, what to do on the right (as Claude's sign-in).
                Group {
                    if let fold = ClaudeSignInSheet.fold(g, posture) {
                        HStack(spacing: 0) {
                            Form {
                                Section { Text("Sign in to Apple").font(.title2.weight(.bold)) }
                                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 0))
                                about
                            }
                            .frame(width: max(fold.minX - 12, 200))
                            Spacer(minLength: 0)
                            Form { fields }.frame(width: max(g.size.width - fold.maxX - 12, 200))
                        }
                    } else { Form { about; fields } }
                }
                .onChange(of: g.size, initial: true) { _, s in posture.saw(s); flat = ClaudeSignInSheet.fold(g, posture) != nil }
            }
            .navigationTitle(flat ? "" : "Sign in to Apple")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if step == .done { Button("Done") { dismiss() }.fontWeight(.semibold).accessibilityIdentifier("apple.done") } else { Button("Cancel") { dismiss() } }
                }
            }
            .animation(Motion.quick, value: step).animation(Motion.quick, value: note)
        }
        .onDisappear { watch?.cancel(); password = ""; code = "" }
    }

    @ViewBuilder private var about: some View {
        Section {
            if step == .done {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 52)).foregroundStyle(.green).symbolRenderingMode(.hierarchical)
                    Text("Signed in to Apple").font(.title3.weight(.semibold))
                    Text("The Mac is getting your apps ready.").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 18)
            } else {
                Text("The Mac signs the apps you add with your Apple account, so they run on this iPhone.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
    @ViewBuilder private var fields: some View {
        switch step {
        case .start:
            Section {
                #if os(iOS)
                TextField("Email", text: $email).textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focus, equals: .email).submitLabel(.next).onSubmit { focus = .password }.accessibilityIdentifier("apple.email")
                SecureField("Password", text: $password).textContentType(.password)
                    .focused($focus, equals: .password).submitLabel(.go).onSubmit(send).accessibilityIdentifier("apple.password")
                #else
                TextField("Email", text: $email)
                SecureField("Password", text: $password)
                #endif
                if let note { FailText(note).accessibilityIdentifier("apple.note") }
            } footer: { Text("Used once, for this sign-in. Neither the Mac nor this iPhone keeps your password.") }
            go("Sign In", email.contains("@") && !password.isEmpty && !cannot, send)
        case .checking:
            Section { HStack(spacing: 12) { ProgressView(); Text("Asking Apple…").foregroundStyle(.secondary) }.frame(maxWidth: .infinity, minHeight: 60) }
        case .code:
            Section {
                TextField("Code", text: $code)
                    #if os(iOS)
                    .textContentType(.oneTimeCode).keyboardType(.numberPad)
                    #endif
                    .font(.title3.monospacedDigit()).focused($focus, equals: .code).accessibilityIdentifier("apple.code")
                    .onChange(of: code) { _, c in if digits(c).count == 6 { sendCode() } }
                if let note { FailText(note).accessibilityIdentifier("apple.note") }
            } header: { Text(texted ? "The code Apple texted you" : "The code on your Apple devices") } footer: { if !texted { Text("It can take a few seconds to come up.") } }
            go("Continue", digits(code).count == 6, sendCode)
            if !texted { Section { Button("Text Me a Code Instead") { texted = true; code = ""; ask("ios-code", "sms") }.accessibilityIdentifier("apple.sms") } }
        case .done: EmptyView()
        }
    }
    private func go(_ title: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Section {
            Button(action: act) { Text(title).font(.body.weight(.semibold)).frame(maxWidth: .infinity).frame(minHeight: 34) }
                .buttonStyle(.borderedProminent).disabled(!on)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                .accessibilityIdentifier("apple.go")
        }
    }
    private func digits(_ s: String) -> String { String(s.filter(\.isNumber)) }
    private func send() {
        let e = email.trimmingCharacters(in: .whitespaces)
        guard e.contains("@"), !password.isEmpty, step == .start else { return }
        let p = password; password = ""; texted = false; code = ""
        ask("ios-login", e + "\n" + p, first: true)
    }
    private func sendCode() {
        let c = digits(code); guard c.count == 6, step == .code else { return }
        code = ""; ask("ios-code", c)
    }
    // Hands it over, then asks every second what Apple said, until Apple wants something of him or it's done.
    private func ask(_ action: String, _ secret: String, first: Bool = false) {
        focus = nil; note = nil; step = .checking
        watch?.cancel()
        watch = Task { @MainActor in
            do {
                // Before a password goes anywhere: whether this Mac can say what comes of it. One that can't answered 404 to
                // every look, and after 25 of them that read "The Mac stopped answering" (12-23).
                if first { _ = try await model.api.appleSignIn() }
                try await model.api.sendSealed(action, secret: secret)
            } catch APIError.status(404) where first { older(); return }
            catch { fail(AppModel.say(error)); return }
            let began = Date(); var missed = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                let a: Status.SeedStatus.Apple
                do { a = try await model.api.appleSignIn() }
                catch APIError.status(404) { older(); return }
                catch is DecodingError { older(); return }
                catch { missed += 1; if missed > 25 { fail(AppModel.say(error)); return }; continue }
                missed = 0
                switch a.step {
                case "code"?:
                    // The Mac's word right after a code went in may still be the one from before it.
                    if action == "ios-code", secret != "sms", Date().timeIntervalSince(began) < 4 { continue }
                    if action == "ios-code", secret == "sms", Date().timeIntervalSince(began) < 3 { continue }
                    if action == "ios-code", secret != "sms" { note = "Apple didn’t take that code. Try again."; Haptic.fire(.fail) }
                    step = .code; focus = .code; return
                case "failed"?: fail(a.say ?? "Apple didn’t take it. Try again."); return
                case "idle"? where a.state == "ok": step = .done; Haptic.fire(.done); await model.refresh(); return
                default: if Date().timeIntervalSince(began) > 300 { fail("Apple didn’t answer in time. Try again."); return }
                }
            }
        }
    }
    private func fail(_ s: String) { note = s; step = .start; Haptic.fire(.fail) }
    private func older() { cannot = true; fail("The Mac can’t sign in to Apple from here yet: its dashboard needs an update first.") }
}
