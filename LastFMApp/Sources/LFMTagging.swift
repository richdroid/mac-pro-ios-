import SwiftUI

// Tag and untag an artist, album or song (warden #69; function-audit power 8; Richard 11-28: "the ability to take actions
// on things"). Opened from a thing's hold menu ("tag"). A WP page: his tags on it, checked, then the tags he uses most and
// Last.fm's own for it to add with a tap, and a TextBox for a new one. Each change is sent at once (track/album/artist
// .addTags and .removeTag, signed); the check goes back with the warning haptic if Last.fm refuses.
@MainActor @Observable final class TagEditor {
    let ref: PinRef
    private(set) var mine: [String] = []          // his tags on it, as Last.fm has them, plus what he changed here
    private(set) var suggested: [String] = []     // his most used tags, then Last.fm's top tags for it, not already his
    private(set) var loaded = false
    init(ref: PinRef) { self.ref = ref }

    private var prefix: String { ref.kind == .artist ? "artist" : ref.kind == .album ? "album" : "track" }
    private var params: [String: String] {
        var p = ["artist": ref.artist]
        if ref.kind == .album { p["album"] = ref.album }
        if ref.kind == .track { p["track"] = ref.title }
        return p
    }
    static func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    func load() async {
        async let a = try? LastFM.shared.call(prefix + ".gettags", params.merging(["user": LastFM.shared.user]) { x, _ in x }, keep: false)
        async let b = try? LastFM.shared.call("user.gettoptags", ["limit": "30"], fresh: 3600)
        async let c = try? LastFM.shared.call(prefix + ".gettoptags", params, fresh: 86400)
        let (ja, jb, jc) = await (a, b, c)
        let have = (ja?["tags"]["tag"].array ?? []).map { Self.clean($0["name"].text) }.filter { !$0.isEmpty }
        let his = (jb?["toptags"]["tag"].array ?? []).map { Self.clean($0["name"].text) }
        let theirs = (jc?["toptags"]["tag"].array ?? []).prefix(15).map { Self.clean($0["name"].text) }
        var seen = Set(have), out: [String] = []
        for t in his + theirs where !t.isEmpty && seen.insert(t).inserted { out.append(t) }
        withAnimation(.linear(duration: W8.fadeIn)) { mine = have; suggested = out; loaded = true }
        PushTurn.shared.pageReady()
    }

    func has(_ t: String) -> Bool { mine.contains(t) }

    func toggle(_ raw: String) {
        let t = Self.clean(raw)
        guard !t.isEmpty else { return }
        let adding = !has(t)
        apply(t, adding)
        #if canImport(UIKit)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
        if LastFM.shared.mock { return }
        Task {
            guard let sk = LFMAccount.shared.sessionKey else { apply(t, !adding); warn(); return }
            var p = params; p["sk"] = sk
            if adding { p["tags"] = t } else { p["tag"] = t }
            do { _ = try await LFMSigned.call(prefix + (adding ? ".addTags" : ".removeTag"), p, post: true) }
            catch { apply(t, !adding); warn() }
        }
    }
    private func apply(_ t: String, _ on: Bool) {
        withAnimation(.easeOut(duration: 0.2)) {
            if on { if !mine.contains(t) { mine.append(t) }; suggested.removeAll { $0 == t } }
            else { mine.removeAll { $0 == t }; if !suggested.contains(t) { suggested.insert(t, at: 0) } }
        }
    }
    private func warn() {
        #if canImport(UIKit)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        #endif
    }
}

struct TagEditPage: View {
    let ref: PinRef
    @State private var ed: TagEditor
    @State private var new = ""
    @FocusState private var typing: Bool
    init(ref: PinRef) { self.ref = ref; _ed = State(initialValue: TagEditor(ref: ref)) }
    private var name: String { ref.kind == .artist ? ref.artist : ref.kind == .album ? ref.album : ref.title }
    @Environment(\.paneLayout) private var pane
    var body: some View {
        // Open flat a Windows 8.1 hub under the thing's name (run 157 early review: WP's caps title and controls open flat):
        // "yours" with the new-tag box, then "add".
        if pane {
            // The tags to add flow on in columns across the screen, as a W8 hub's groups do (run 173 review, #4: one column
            // of them at the left, most of the screen empty).
            W8Hub(title: name, sections: hubSections, width: { _ in 400 })
            .background { Backdrop(ref: ref.ref) }
            .toolbarBackground(.hidden, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .task { await ed.load() }
        } else { phone }
    }
    private var hubSections: [Panel] {
        let u: CGFloat = min(1.15, max(0.8, Win.bounds.height / 768))
        let room: CGFloat = Win.bounds.height - 140 * u - max(50 * u, 24) - 44 * u - 24
        let per: Int = max(4, Int(room / 56))
        let tags: [String] = ed.suggested
        var out: [Panel] = [Panel(0, "yours") { yours }]
        var i = 0
        while i < max(1, tags.count) {
            let c: [String] = Array(tags.dropFirst(i).prefix(per))
            let n = out.count
            out.append(Panel(n, n == 1 ? "add" : "") { section(nil, c, empty: nil) })
            i += per
        }
        return out
    }
    private var yours: some View {
        VStack(alignment: .leading, spacing: S.section) { newRow; section(nil, ed.mine, empty: ed.loaded ? "No tags of yours on it yet." : nil) }
    }
    private var newRow: some View {
        HStack(spacing: S.gap) {
            TextField("", text: $new, prompt: Text("a new tag").foregroundStyle(.black.opacity(0.45)))
                .font(.zune(size: 20)).foregroundStyle(.black).tint(S.accent)
                .focused($typing).submitLabel(.done).autocorrectionDisabled().textInputAutocapitalization(.never)
                .onSubmit { add() }
                .padding(.horizontal, 10).frame(height: 48)
                .background(Rectangle().fill(.white.opacity(typing ? 1 : 0.75)))
                .overlay { Rectangle().strokeBorder(typing ? S.accent : .white.opacity(0.75), lineWidth: 2.5) }
            Button(action: add) {
                Text("add").font(.zune(size: 20)).foregroundStyle(.white).padding(.horizontal, 20).frame(height: 48).wpButton()
            }
            .buttonStyle(Press())
            .disabled(TagEditor.clean(new).isEmpty)
        }
        .padding(.horizontal, S.margin).clearOfStrip()
    }
    private var phone: some View {
        Page(capsRow: true) {
            VStack(alignment: .leading, spacing: S.section) {
                VStack(alignment: .leading, spacing: 0) {
                    AppTitle(text: name, besideBack: true)
                    HubTitle(text: "tags", size: 72)
                }
                newRow
                section("yours", ed.mine, empty: ed.loaded ? "No tags of yours on it yet." : nil)
                if !ed.suggested.isEmpty { section("suggested", ed.suggested, empty: nil) }
            }
            // On the title line every pushed page shares (capsRow alone): the extra 12 pt stood REPORT and GLOW ~8 pt
            // below LIBRARY, HISTORY and CHARTS upright (run 165 review, #52, u4.jpg).
        }
        .background { Backdrop(ref: ref.ref) }
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .task { await ed.load() }
    }
    private func add() { ed.toggle(new); new = ""; typing = false }

    @ViewBuilder private func section(_ head: String?, _ tags: [String], empty: String?) -> some View {
        VStack(alignment: .leading, spacing: S.head) {
            if let head { SectionHead(text: head) }
            if tags.isEmpty {
                if let empty { Text(empty).font(.zune(size: 20)).foregroundStyle(S.soft) } else { WPDots() }
            }
            ForEach(tags, id: \.self) { t in row(t) }
        }
        .padding(.horizontal, S.margin)
    }
    // WP's CheckBox: a 32 px square with a 3 px border, filled with the accent and checked when on; the words Semilight 32.
    private func row(_ t: String) -> some View {
        let on = ed.has(t)
        return Button { ed.toggle(t) } label: {
            HStack(spacing: S.gap) {
                ZStack {
                    Rectangle().fill(on ? S.accent : .clear)
                    Rectangle().strokeBorder(on ? S.accent : .white, lineWidth: 3)
                    if on { Image(systemName: "checkmark").font(.system(size: 16, weight: .bold)).foregroundStyle(.white) }
                }
                .frame(width: 32, height: 32)
                Text(t).font(.zune(size: 32, .light)).foregroundStyle(.white).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(Press())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
