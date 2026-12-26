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
    // The saved login on its way to the Mac: its row waits.
    @State private var filling: String?

    // `unsaved`: the Keychain refused to keep it. Said after the fill, and the sheet stays so it can be read (the fill
    // cleared the note and closed the sheet, so the login looked saved).
    func send(_ u: String, _ p: String, unsaved: Bool = false) {
        Task {
            busy = true; note = nil; defer { busy = false; filling = nil }
            if let e = await fill(u, p) { note = e } else if unsaved { note = "Filled on the Mac. This login couldn’t be saved on this iPhone." } else { dismiss() }
        }
    }
    var body: some View {
        NavigationStack {
            Form {
                if !saved.isEmpty {
                    Section("Saved") {
                        ForEach(saved) { s in
                            // Control's own row, its red key and question with it (gate B 12-23: a swipe was the only way to delete).
                            SavedLoginRow(name: s.name, busy: filling == s.name, done: false, fills: !busy, deletes: !busy) {
                                Task {
                                    guard !busy else { return }
                                    guard let v = await LoginVault.read(s.name) else { note = "Face ID didn’t unlock that login."; return }
                                    filling = s.name; send(v.0, v.1)
                                }
                            } delete: { LoginVault.delete(s.name); withAnimation(Motion.quick) { saved = LoginVault.all() } }
                        }
                        // The swipe as it was (build 344), beside the red key.
                        .onDelete { i in i.forEach { LoginVault.delete(saved[$0].name) }; saved = LoginVault.all() }
                    }
                }
                Section {
                    field
                    Toggle("Save on this iPhone", isOn: $keep)
                    if keep { TextField("Name, such as Apple or Google", text: $name) }
                    Button(busy ? "Filling…" : "Fill on Mac") {
                        var unsaved = false
                        if keep, !name.isEmpty {
                            if LoginVault.save(name: name.trimmingCharacters(in: .whitespaces), username: username, password: password) { saved = LoginVault.all() }
                            else { unsaved = true }
                        }
                        send(username, password, unsaved: unsaved)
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

// A saved login: two keys side by side, each plain so the row never fires both. The login itself fills it, and its red trash
// deletes it, asked first (gate A 12-22 #12: a swipe alone, explained by a footnote, went against his no-swipe rulings). The
// question hangs off the key that asked it: hung off New sign-in, the row under them, it never came up while that row was
// below the fold, and the red key did nothing (films logins and logins-open on 098de44).
struct SavedLoginRow: View {
    let name: String
    let busy: Bool
    let done: Bool
    let fills: Bool
    let deletes: Bool
    let fill: () -> Void
    let delete: () -> Void
    @State private var asking = false
    var body: some View {
        HStack(spacing: 8) {
            Button(action: fill) {
                HStack {
                    Label { Text(name).foregroundStyle(.primary) } icon: { Image(systemName: "key.fill").foregroundStyle(macBlue) }
                    Spacer(minLength: 8)
                    if busy { ProgressView() }
                    else if done { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(.green).transition(.opacity).accessibilityLabel("Filled") }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!fills)
            .accessibilityHint("Fills it into the field you clicked on the Mac")
            .accessibilityIdentifier("logins.fill.\(name)")
            Button { asking = true } label: {
                Image(systemName: "trash").font(.body).foregroundStyle(.red).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!deletes)
            .accessibilityLabel("Delete \(name)")
            .accessibilityIdentifier("logins.delete.\(name)")
            .confirmationDialog("Delete “\(name)” from this iPhone?", isPresented: $asking, titleVisibility: .visible) {
                Button("Delete", role: .destructive, action: delete)
                Button("Cancel", role: .cancel) {}
            } message: { Text("Only this iPhone’s copy goes; the account itself is untouched.") }
        }
        .findSpot("logins.row.\(name)")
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

    func send(_ key: String, _ u: String, _ p: String, unsaved: Bool = false) async {
        busy = key
        let e = await fill(u, p)
        // The wait ends with the Mac's answer: held on through the tick's own second and a half, the spinner hid the tick.
        // A login the Keychain refused to keep is said once the fill is over (the fill's own answer wiped the note).
        withAnimation(Motion.quick) { busy = nil; note = e ?? (unsaved ? "Filled on the Mac. This login couldn’t be saved on this iPhone." : nil); done = e == nil ? key : nil }
        guard e == nil else { return }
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
            SavedLoginRow(name: s.name, busy: busy == s.name, done: done == s.name, fills: ready && (busy == nil || busy == s.name), deletes: busy == nil) {
                Task {
                    guard busy == nil else { return }
                    guard let v = await LoginVault.read(s.name) else { withAnimation(Motion.quick) { note = "Face ID didn’t unlock that login." }; return }
                    await send(s.name, v.0, v.1)
                }
            } delete: { LoginVault.delete(s.name); withAnimation(Motion.quick) { saved = LoginVault.all() } }
        }
        .onDelete { i in i.forEach { LoginVault.delete(saved[$0].name) }; saved = LoginVault.all() }
        // Its boxes are brought on screen as they open: folded, only the first showed at the foot and the password was below it.
        Button { withAnimation(Motion.quick) { open.toggle() }; if open { RowSeen.shared.show("logins.row.fill", y: nil, after: 0.3) } } label: {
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
        if open, ready {
            #if os(iOS)
            TextField("Username or email (optional)", text: $username).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.emailAddress).clearOfKeyboard("logins.row.user").id("logins.row.user")
            SecureField("Password", text: $password).textContentType(.password).accessibilityIdentifier("logins.password").clearOfKeyboard("logins.row.user")
            #else
            TextField("Username or email (optional)", text: $username)
            SecureField("Password", text: $password)
            #endif
            Toggle("Save on this iPhone", isOn: $keep)
            if keep { TextField("Name, such as Apple or Google", text: $name).clearOfKeyboard("logins.row.user") }
            Button(busy == "new" ? "Filling…" : "Fill on Mac") {
                var unsaved = false
                if keep, !name.isEmpty {
                    if LoginVault.save(name: name.trimmingCharacters(in: .whitespaces), username: username, password: password) { saved = LoginVault.all() }
                    else { unsaved = true }
                }
                let u = username, p = password
                Task { await send("new", u, p, unsaved: unsaved) }
            }
            .disabled(password.isEmpty || busy != nil || (keep && name.isEmpty))
            .accessibilityIdentifier("logins.fillnew")
            .id("logins.row.fill")
        }
        if let note { FailText(note) }
    }
}
