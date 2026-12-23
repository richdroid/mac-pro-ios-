import Foundation
import LocalAuthentication
import Security
import SwiftUI

// Saved logins live only in this iPhone's keychain and need Face ID to read. They go to the Mac only when you tap one.
struct SavedLogin: Identifiable, Hashable { let name: String; var id: String { name } }

enum LoginVault {
    private static let service = "local.macpro.logins"
    // For the build's films only (-ciLogins Name1,Name2): made-up logins kept in memory, no keychain and no Face ID, so a
    // fill and a delete can be filmed on a simulator. Never set on the phone.
    nonisolated(unsafe) private static var ci: [String]? = UserDefaults.standard.string(forKey: "ciLogins").map { $0.split(separator: ",").map(String.init) }
    static func all() -> [SavedLogin] {
        if let ci { return ci.map(SavedLogin.init) }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecMatchLimit as String: kSecMatchLimitAll, kSecReturnAttributes as String: true, kSecUseAuthenticationUI as String: kSecUseAuthenticationUISkip]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let rows = out as? [[String: Any]] else { return [] }
        return rows.compactMap { ($0[kSecAttrAccount as String] as? String).map(SavedLogin.init) }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    static func save(name: String, username: String, password: String) -> Bool {
        delete(name)
        guard let body = try? JSONEncoder().encode([username, password]),
              let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .userPresence, nil) else { return false }
        let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: name, kSecValueData as String: body, kSecAttrAccessControl as String: access]
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
    // Asks for Face ID, off the main thread so the interface keeps moving.
    static func read(_ name: String) async -> (String, String)? {
        if ci != nil { return ("user@example.com", "example-password") }
        return await Task.detached { () -> (String, String)? in
            let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: name, kSecReturnData as String: true, kSecUseOperationPrompt as String: "Fill \(name) on the Mac"]
            var out: CFTypeRef?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data,
                  let v = try? JSONDecoder().decode([String].self, from: d), v.count == 2 else { return nil }
            return (v[0], v[1])
        }.value
    }
    static func delete(_ name: String) {
        if ci != nil { ci?.removeAll { $0 == name }; return }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: name]
        SecItemDelete(q as CFDictionary)
    }
}

// One sheet for every sign-in: pick a saved login, or let iPhone AutoFill supply it, and it lands in the Mac's focused field.
struct LoginSheet: View {
    @Environment(\.dismiss) private var dismiss
    // Types what it's given into the Mac: username (if any), Tab, password, Return.
    let fill: (_ username: String, _ password: String) async -> String?
    @State private var saved: [SavedLogin] = []
    @State private var username = ""
    @State private var password = ""
    @State private var name = ""
    @State private var keep = false
    @State private var note: String?
    @State private var busy = false

    func send(_ u: String, _ p: String) {
        Task {
            busy = true; defer { busy = false }
            if let e = await fill(u, p) { note = e } else { dismiss() }
        }
    }
    var body: some View {
        NavigationStack {
            Form {
                if !saved.isEmpty {
                    Section("Saved") {
                        ForEach(saved) { s in
                            Button {
                                Task {
                                    guard let v = await LoginVault.read(s.name) else { note = "Face ID didn’t unlock that login."; return }
                                    send(v.0, v.1)
                                }
                            } label: { Label(s.name, systemImage: "key.fill") }
                        }
                        .onDelete { i in i.forEach { LoginVault.delete(saved[$0].name) }; saved = LoginVault.all() }
                    }
                }
                Section {
                    field
                    Toggle("Save on this iPhone", isOn: $keep)
                    if keep { TextField("Name, such as Apple or Google", text: $name) }
                    Button(busy ? "Filling…" : "Fill on Mac") {
                        if keep, !name.isEmpty {
                            if LoginVault.save(name: name.trimmingCharacters(in: .whitespaces), username: username, password: password) { saved = LoginVault.all() }
                            else { note = "Couldn’t save that login." }
                        }
                        send(username, password)
                    }
                    .disabled(password.isEmpty || busy || (keep && name.isEmpty))
                } header: { Text("New sign-in") } footer: {
                    Text("Click the field on the Mac first. iPhone Passwords can fill these boxes from the keyboard.")
                }
                if let note { Section { Text(note).foregroundStyle(.red) } }
            }
            .navigationTitle("Fill a login")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task { saved = LoginVault.all() }
    }
    @ViewBuilder private var field: some View {
        #if os(iOS)
        TextField("Username or email (optional)", text: $username).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.emailAddress)
        SecureField("Password", text: $password).textContentType(.password)
        #else
        TextField("Username or email (optional)", text: $username)
        SecureField("Password", text: $password)
        #endif
    }
}

// The saved logins on Control's Passwords card itself (flatten 12-22: they were a sheet behind "Fill a saved login"). A
// tap asks Face ID and fills it into the Mac's focused field; its red key deletes it, asked first; New sign-in opens its boxes under its
// row. The Screen keeps LoginSheet: a sheet over a full-screen cover is where it belongs there.
struct LoginRows: View {
    let ready: Bool
    let fill: (_ username: String, _ password: String) async -> String?
    @State private var saved: [SavedLogin] = []
    @State private var open = false
    @State private var username = ""
    @State private var password = ""
    @State private var name = ""
    @State private var keep = false
    @State private var note: String?
    @State private var busy: String?
    @State private var done: String?
    @State private var deleting: String?

    func send(_ key: String, _ u: String, _ p: String) async {
        busy = key; defer { busy = nil }
        if let e = await fill(u, p) { withAnimation(Motion.quick) { note = e }; return }
        withAnimation(Motion.quick) { note = nil; done = key }
        if key == "new" { username = ""; password = ""; name = ""; keep = false; withAnimation(Motion.quick) { open = false } }
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        withAnimation(Motion.quick) { if done == key { done = nil } }
    }
    @ViewBuilder func end(_ key: String) -> some View {
        if busy == key { ProgressView() }
        else if done == key { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(.green).transition(.opacity).accessibilityLabel("Filled") }
    }
    var body: some View {
        ForEach(saved) { s in
            // Two keys side by side, each plain so the row never fires both: the login itself fills it, and its red trash
            // deletes it, asked first (gate A 12-22 #12: a swipe alone, explained by a footnote, went against his no-swipe
            // rulings).
            HStack(spacing: 8) {
                Button {
                    Task {
                        guard busy == nil else { return }
                        guard let v = await LoginVault.read(s.name) else { withAnimation(Motion.quick) { note = "Face ID didn’t unlock that login." }; return }
                        await send(s.name, v.0, v.1)
                    }
                } label: {
                    HStack {
                        Label { Text(s.name).foregroundStyle(.primary) } icon: { Image(systemName: "key.fill").foregroundStyle(macBlue) }
                        Spacer(minLength: 8); end(s.name)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!ready || (busy != nil && busy != s.name))
                .accessibilityHint("Fills it into the field you clicked on the Mac")
                .accessibilityIdentifier("logins.fill.\(s.name)")
                Button { deleting = s.name } label: {
                    Image(systemName: "trash").font(.body).foregroundStyle(.red).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(busy != nil)
                .accessibilityLabel("Delete \(s.name)")
                .accessibilityIdentifier("logins.delete.\(s.name)")
            }
        }
        Button { withAnimation(Motion.quick) { open.toggle() } } label: {
            HStack {
                Label("New sign-in", systemImage: "person.badge.key")
                Spacer(minLength: 8)
                if busy == "new" || done == "new" { end("new") } else { ExpandChevron(open: open) }
            }
            .contentShape(Rectangle())
        }
        .disabled(!ready)
        .accessibilityIdentifier("logins.new")
        .onAppear { saved = LoginVault.all() }
        .confirmationDialog(deleting.map { "Delete “\($0)” from this iPhone?" } ?? "", isPresented: .init(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let n = deleting { LoginVault.delete(n); withAnimation(Motion.quick) { saved = LoginVault.all() } }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Only this iPhone’s copy goes; the account itself is untouched.") }
        if open, ready {
            #if os(iOS)
            TextField("Username or email (optional)", text: $username).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.emailAddress)
            SecureField("Password", text: $password).textContentType(.password).accessibilityIdentifier("logins.password")
            #else
            TextField("Username or email (optional)", text: $username)
            SecureField("Password", text: $password)
            #endif
            Toggle("Save on this iPhone", isOn: $keep)
            if keep { TextField("Name, such as Apple or Google", text: $name) }
            Button(busy == "new" ? "Filling…" : "Fill on Mac") {
                if keep, !name.isEmpty {
                    if LoginVault.save(name: name.trimmingCharacters(in: .whitespaces), username: username, password: password) { saved = LoginVault.all() }
                    else { note = "Couldn’t save that login." }
                }
                let u = username, p = password
                Task { await send("new", u, p) }
            }
            .disabled(password.isEmpty || busy != nil || (keep && name.isEmpty))
            .accessibilityIdentifier("logins.fillnew")
        }
        if let note { FailText(note) }
    }
}
