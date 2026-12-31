import SwiftUI

// Tag and untag an artist, album or song (warden #69; function-audit power 8; Richard 11-28: "the ability to take actions
// on things"). Opened from a thing's hold menu ("tag"). A WP page: his tags on it, checked, then the tags he uses most and
// Last.fm's own for it to add with a tap, and a TextBox for a new one. Each change is sent at once (track/album/artist
// .addTags and .removeTag, signed); the check goes back with the warning haptic if Last.fm refuses.
@MainActor @Observable final class TagEditor {
    let ref: PinRef
    // Rows stay where they are while the page is up: only the check changes, so a second press on a tag never lands on the
    // one that moved up into its place.
    private(set) var yours: [String] = []         // his tags on it as Last.fm had them, then the new ones he typed
    private(set) var suggested: [String] = []     // his most used tags, then Last.fm's top tags for it, not already his
    private(set) var on: Set<String> = []         // the ones checked now
    private(set) var loaded = false
    private(set) var failed = false
    // The tag he last typed that made a new row: that row joins its list (AnyTransition.joinsList); no other row moves.
    private(set) var typed: String?
    // The tags whose press is out with Last.fm and not yet answered: drawn as sent, not as done (Sent, LFMMotionRule.swift).
    private(set) var out: Set<String> = []
    init(ref: PinRef) { self.ref = ref }

    private var prefix: String { ref.kind == .artist ? "artist" : ref.kind == .album ? "album" : "track" }
    private var params: [String: String] {
        var p = ["artist": ref.artist]
        if ref.kind == .album { p["album"] = ref.album }
        // (A song's tags are his under the name it was scrobbled with, as its love is: Names.)
        if ref.kind == .track { p["artist"] = Names.sent(ref.artist, ref.title); p["track"] = ref.title }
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
        withAnimation(.linear(duration: W8.fadeIn)) {
            // What he pressed while it was being asked stands.
            on = Set(have).union(on.filter { queues[$0]?.wanted == true }).subtracting(queues.filter { !$0.value.wanted }.keys)
            yours = have + yours.filter { !seen.contains($0) }
            suggested = out; loaded = true; failed = ja == nil
        }
        PushTurn.shared.pageReady()
    }

    func has(_ t: String) -> Bool { on.contains(t) }

    // One queue for each tag (Settle, LFMSettle.swift), as the heart's: the check changes at the press, one send at a time,
    // and back to what Last.fm last confirmed, with a short note, when a send fails.
    @ObservationIgnored private var queues: [String: Settle] = [:]
    func toggle(_ raw: String) {
        let t = Self.clean(raw)
        guard !t.isEmpty else { return }
        let was = has(t)
        #if canImport(UIKit)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        HitchLog.shared.note("tag press \(was ? "off" : "on")")
        #endif
        var q = queues[t] ?? Settle(was)
        let send = q.press(!was)
        queues[t] = q
        apply(t, !was)
        mark(t, q)
        guard let send else { return }
        Task {
            var next: Bool? = send
            while let to = next {
                var trouble: Error?
                do { try await self.send(t, to) } catch { trouble = error }
                guard var q = queues[t] else { return }
                let r = q.answered(trouble == nil)
                queues[t] = q
                if r.failed {
                    apply(t, q.confirmed)
                    PressNote.show(t + (to ? " wasn’t added. " : " wasn’t taken off. ") + Trouble.why(trouble))
                }
                // Sure only now: Last.fm has answered his last press of it (or refused, and it is back as it was).
                mark(t, q)
                next = r.send
            }
        }
    }
    private func send(_ t: String, _ on: Bool) async throws {
        if LastFM.shared.mock {
            let fails = UserDefaults.standard.bool(forKey: "mockLoveFail") || UserDefaults.standard.bool(forKey: "mockDown")
            try? await Task.sleep(nanoseconds: fails ? 1_600_000_000 : 350_000_000)
            if fails { throw LFMError.http(503) }
            return
        }
        guard let sk = LFMAccount.shared.sessionKey else { throw LFMError.noKey }
        var p = params; p["sk"] = sk
        p[on ? "tags" : "tag"] = t
        _ = try await LFMSigned.call(prefix + (on ? ".addTags" : ".removeTag"), p, post: true)
    }
    private func apply(_ t: String, _ to: Bool) {
        // A cut, as a WP toggle was: the tag is on or off in the frame of the tap (it was an iOS ease that cross-faded the two looks).
        if to {
            on.insert(t)
            // A new one typed: its row joins "yours" and what stands under it makes way (W8.1's AddToList; D8).
            if !yours.contains(t), !suggested.contains(t) { typed = t; withAnimation(Ease.rowsPart) { yours.append(t) } }
        } else { on.remove(t) }
    }
    private func mark(_ t: String, _ q: Settle) { if q.sure { out.remove(t) } else { out.insert(t) } }
    // Out with Last.fm, not yet answered.
    func sent(_ t: String) -> Bool { out.contains(t) }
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
            out.append(Panel(n, n == 1 ? "add" : " ") { section(nil, c, empty: nil) })
            i += per
        }
        return out
    }
    // What "yours" says while its list is empty. Never "No tags of yours on it yet." beside a tick (run 185, finding 8b: it
    // stood there while "late night" was ticked under "suggested"; the rows keep their places, so the line says it instead).
    private var none: String? {
        if !ed.loaded { return nil }
        if ed.failed { return "Last.fm isn’t answering, so your tags on it can’t be read. A new one is still sent." }
        let ticked = ed.suggested.filter { ed.has($0) }
        // One name fits the line; more than one is counted (the line is one line long and never cut short).
        return ticked.isEmpty ? "No tags of yours on it yet." : ticked.count == 1 ? ticked[0] + ", ticked below." : "\(ticked.count) tags, ticked below."
    }
    private var yours: some View {
        VStack(alignment: .leading, spacing: S.section) {
            // What is being tagged, its picture and where it's from: open flat the column under the box stood empty.
            HStack(alignment: .top, spacing: S.gap + 4) {
                ArtView(ref.ref, px: 500, corner: 0).frame(width: 132, height: 132)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ref.kind == .artist ? "artist" : ref.kind == .album ? "album" : "song").font(.zune(size: 15)).foregroundStyle(Z.subtle)
                    if ref.kind != .artist { Text(ref.artist).font(ListItem.title(true)).foregroundStyle(.white).lineLimit(2) }
                    if ref.kind == .track, !ref.album.isEmpty { Text(ref.album).font(ListItem.line(true)).foregroundStyle(Z.subtle).lineLimit(2) }
                }
            }
            .padding(.horizontal, S.margin)
            newRow
            section(nil, ed.yours, empty: none)
        }
    }
    private var newRow: some View {
        HStack(spacing: S.gap) {
            TextField("", text: $new, prompt: Text("a new tag").foregroundStyle(.black.opacity(0.45)))
                .font(.zune(size: WP.pt(20))).foregroundStyle(.black).tint(S.accent)
                .focused($typing).submitLabel(.done).autocorrectionDisabled().textInputAutocapitalization(.never)
                .onSubmit { add() }
                .padding(.horizontal, 10).frame(height: 48)
                .background(Rectangle().fill(.white.opacity(typing ? 1 : 0.75)))
                .overlay { Rectangle().strokeBorder(typing ? S.accent : .white.opacity(0.75), lineWidth: 2.5) }
                .modifier(FilmAim(name: "tag-field"))
            Button(action: add) {
                Text("add").font(.zune(size: WP.pt(20))).foregroundStyle(.white).padding(.horizontal, 20).frame(height: 48).wpButton()
            }
            .buttonStyle(Press())
            .modifier(FilmAim(name: "tag-add"))
            .disabled(TagEditor.clean(new).isEmpty)
        }
        .padding(.horizontal, S.margin).clearOfStrip()
    }
    private var phone: some View {
        Page(capsRow: true) {
            VStack(alignment: .leading, spacing: S.section) {
                VStack(alignment: .leading, spacing: 0) {
                    AppTitle(text: name, besideBack: true)
                    HubTitle(text: "tags", size: WP.pt(72))
                }
                // (S.head from a title to what follows, on every pushed page: BioPage.)
                .padding(.bottom, S.head - S.section)
                newRow
                section("yours", ed.yours, empty: none)
                if !ed.suggested.isEmpty { section("suggested", ed.suggested, empty: nil) }
            }
            // On the title line every pushed page shares (capsRow alone): the extra 12 pt stood REPORT and GLOW ~8 pt
            // below LIBRARY, HISTORY and CHARTS upright (run 165 review, #52, u4.jpg).
        }
        .keyboardGround()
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
                // One line of it while nothing failed, so a tick never changes its height and moves the rows under his finger.
                if let empty { Text(empty).font(.zune(size: WP.pt(20))).foregroundStyle(S.soft).lineLimit(ed.failed ? nil : 1) } else { WPDots() }
            }
            ForEach(tags, id: \.self) { t in row(t).modifier(FilmAim(name: t == ed.suggested.first ? "tag1" : "")).transition(t == ed.typed ? .joinsList() : .identity) }
        }
        .padding(.horizontal, S.margin)
    }
    // WP's CheckBox: a 32 px square with a 3 px border, filled with the accent and checked when on; the words Semilight 32.
    // The box changes in the frame of the press and stands at 0.6 until Last.fm has answered (Sent: "sent", not yet "done";
    // no source, neither platform had a pending look: the app's own, as its "send now" while it sends). Then it is whole, in
    // one frame; refused, it goes back and the note says why in words.
    private func row(_ t: String) -> some View {
        let on = ed.has(t), sent = ed.sent(t)
        return Button { ed.toggle(t) } label: {
            HStack(spacing: S.gap) {
                ZStack {
                    Rectangle().fill(on ? S.accent : .clear)
                    Rectangle().strokeBorder(on ? S.accent : .white, lineWidth: 3)
                    if on { Image(systemName: "checkmark").font(.system(size: 16, weight: .bold)).foregroundStyle(.white) }
                }
                .frame(width: 32, height: 32)
                .opacity(Sent.strength(sure: !sent))
                Text(t).font(.zune(size: S.large, .light)).foregroundStyle(.white).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(Press())
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityValue(sent ? "Sending" : "")
    }
}
