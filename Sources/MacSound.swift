import SwiftUI

// Control's Sound card (macpro-remote-1214): the Mac's output, its volume and mute, there whether or not music plays (the
// Dashboard's Music card has them only during a session). Each change shows at the touch and the Mac's answer confirms
// it; the last reading shows at once on arrival. GET /api/mac/audio, POST /api/mac/audio/{select,volume}.

struct MacAudio: Decodable, Equatable {
    struct Output: Decodable, Equatable, Identifiable {
        let id: String
        let name: String
        var kind: String?
        var paired: Bool?
        var connected: Bool?
        var current: Bool?
    }
    struct Volume: Decodable, Equatable { var level: Double; var muted: Bool }
    var outputs: [Output]
    var volume: Volume?
}

struct MacSoundSection: View {
    @EnvironmentObject var model: AppModel
    // The last reading kept on disk, shown at once (posed launches too), so the card arrives whole; the very first one
    // lands with no fade (12-21: a placeholder thumb at 0 cross-faded to 62, two thumbs on screen).
    @StateObject private var feed = FeedReader<MacAudio>("/api/mac/audio", seedInPose: true, firstStill: true)
    // What his finger set, shown until the Mac's reading agrees (or a few seconds pass).
    @State private var level: Double?
    @State private var muted: Bool?
    @State private var picked: String?
    @State private var busy: String?
    @State private var fail: String?
    @State private var sendAt = Date.distantPast
    @State private var settleTask: Task<Void, Never>?
    // The change waiting its turn, and whether one is out.
    @State private var queued: [String: Any] = [:]
    @State private var queuedSettle = true
    @State private var posting = false

    private var outputs: [MacAudio.Output] { feed.value?.outputs ?? [] }
    private var current: MacAudio.Output? { outputs.first { $0.id == (picked ?? "") } ?? outputs.first { $0.current == true } }
    private var shownLevel: Double { level ?? feed.value?.volume?.level ?? 0 }
    private var shownMuted: Bool { muted ?? feed.value?.volume?.muted ?? false }
    private static func symbol(_ o: MacAudio.Output) -> String {
        switch o.kind {
        case "bluetooth": return o.name.localizedCaseInsensitiveContains("airpods") ? "airpods" : "hifispeaker.fill"
        case "hdmi": return "tv"
        // The Mac's own speakers: the machine, so it never looks like the volume key under it.
        default: return "macpro.gen3"
        }
    }

    var body: some View {
        Section {
            if feed.value == nil {
                // Before the first answer: the card at its full two-row height, so nothing under it moves when it lands
                // (gate 12-14). The Mac out of reach says so in the first row.
                if let why = feed.noReading { Text(why).foregroundStyle(.secondary) }
                else if feed.away { AwayLabel().foregroundStyle(.secondary) }
                else { outputRow(nil).redacted(reason: .placeholder).disabled(true) }
                volumePlaceholder
            } else {
                outputRows
                if feed.value?.volume != nil { volumeRow }
                if let fail { FailText(fail).task(id: fail) { try? await Task.sleep(nanoseconds: 4_000_000_000); withAnimation(Motion.quick) { self.fail = nil } } }
            }
        } header: { Text("Sound") }
        .id("sound")
        .disabled(feed.away)
        // At once what the Mac read last, then as it is now, every few seconds (the plain ask can be ten minutes old).
        .taskInFront { await feed.read(model.api); await feed.loop(model, every: 3, query: "?fresh") }
    }

    // Every output as its own row, the one in use ticked (flatten 12-22: they were a menu behind an Output row). Connected
    // first, as the Mac's own Sound menu lists them; a paired speaker that's off connects when picked.
    private var outputRows: some View {
        ForEach(outputs) { o in outputRow(o) }
    }
    private func outputRow(_ o: MacAudio.Output?) -> some View {
        let on = o != nil && o?.id == current?.id
        return Button { if let o { choose(o) } } label: {
            HStack(spacing: 12) {
                Image(systemName: o.map(Self.symbol) ?? "speaker.wave.2.fill").foregroundStyle(macBlue).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(MacMusicSection.plain(o?.name ?? "Speakers")).foregroundStyle(Color.primary).lineLimit(1)
                    if busy == "output", on { Text("Switching…").font(.footnote).foregroundStyle(Color.secondary) }
                    else if o?.connected == false, !on { Text("Not connected").font(.footnote).foregroundStyle(Color.secondary) }
                }
                Spacer(minLength: 8)
                if busy == "output", on { ProgressView().controlSize(.small) }
                else if on { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(macBlue) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy != nil && !on)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("sound.output." + (o?.id ?? "none"))
    }

    // The volume row's shape with no thumb and no figure: a thumb at 0 read as muted.
    private var volumePlaceholder: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.wave.1.fill").foregroundStyle(.quaternary).frame(width: 26, height: 30)
            Capsule().fill(.quaternary).frame(height: 6).frame(maxWidth: .infinity)
            Color.clear.frame(width: 30, height: 1)
        }
        .frame(minHeight: 30)
        .accessibilityHidden(true)
    }
    private var volumeRow: some View {
        HStack(spacing: 12) {
            Button { setMuted(!shownMuted) } label: {
                Image(systemName: shownMuted ? "speaker.slash.fill" : "speaker.wave.1.fill")
                    .foregroundStyle(shownMuted ? Color.red : macBlue).frame(width: 26, height: 30).contentShape(Rectangle())
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(shownMuted ? "Unmute the Mac" : "Mute the Mac")
            .accessibilityIdentifier("sound.mute")
            Slider(value: Binding(get: { shownLevel }, set: { slide($0) }), in: 0...100) { editing in if !editing { send(final: true) } }
                .tint(macBlue)
                .accessibilityLabel("The Mac’s volume")
                .accessibilityIdentifier("sound.volume")
            Text("\(Int(shownLevel.rounded()))").font(.footnote).foregroundStyle(.secondary).monospacedDigit().frame(width: 30, alignment: .trailing)
                .contentTransition(.numericText())
        }
    }

    // MARK: Changes: shown at once, sent, confirmed by the Mac's answer.

    private func choose(_ o: MacAudio.Output) {
        guard o.id != current?.id, busy == nil else { return }
        let before = picked
        withAnimation(Motion.quick) { picked = o.id; busy = "output"; fail = nil }
        let api = model.api
        Task {
            let r = await api.macTell("/api/mac/audio/select", ["id": o.id], timeout: 30)
            await feed.read(api, query: "?fresh")
            // No answer, but the Mac's own list says it plays there now: it happened.
            let so = r.done || (r.unheard && feed.value?.outputs.first { $0.current == true }?.id == o.id)
            withAnimation(Motion.quick) {
                busy = nil
                if !so { picked = before; fail = r.error ?? r.say ?? "The Mac didn’t switch to \(MacMusicSection.plain(o.name))." }
                else { picked = nil }
            }
        }
    }
    private func setMuted(_ m: Bool) {
        withAnimation(Motion.quick) { muted = m; fail = nil }
        post(["muted": m])
    }
    private func slide(_ v: Double) {
        // A new drag soon after the last one: the last one's settle mustn't hand the thumb back to the Mac mid-drag.
        settleTask?.cancel(); settleTask = nil
        level = v
        // While sliding, a step every 0.15 s at most: the Mac follows the finger without a queue of stale levels.
        if Date().timeIntervalSince(sendAt) > 0.15 { send(final: false) }
    }
    private func send(final: Bool) {
        guard let l = level else { return }
        sendAt = Date()
        var body: [String: Any] = ["level": Int(l.rounded())]
        // Moving the slider on a muted Mac unmutes it, as the Mac's own volume keys do.
        if shownMuted, l > 0 { body["muted"] = false; muted = false }
        post(body, settle: final)
    }
    // One at a time, the newest wins: a level sent while the last is still out waits for it, so an older one can never land
    // after the one he let go on (audit 12-22; Music's volume has always gone this way).
    private func post(_ body: [String: Any], settle: Bool = true) {
        settleTask?.cancel(); settleTask = nil
        queued.merge(body) { _, new in new }
        queuedSettle = settle
        guard !posting else { return }
        posting = true
        let api = model.api
        Task {
            var settle = true, ok = true
            while !queued.isEmpty {
                let body = queued; settle = queuedSettle; queued = [:]
                let r = await api.macTell("/api/mac/audio/volume", body, timeout: 10)
                ok = r.done
                // A later change that got through takes the last failure's words with it (gate B 12-23 N7).
                if ok, fail != nil { withAnimation(Motion.quick) { fail = nil } }
                if !ok { withAnimation(Motion.quick) { fail = r.error ?? r.say ?? (body["muted"] != nil ? "The Mac didn’t change mute. Try again." : "The Mac didn’t change the volume. Try again.") } }
            }
            posting = false
            guard settle else { return }
            // Not done: the key and the slider go straight back to what the Mac last said.
            if !ok { withAnimation(Motion.quick) { level = nil; muted = nil } }
            // The Mac's reading takes over once it has had a moment to agree.
            settleTask?.cancel()
            settleTask = Task {
                await feed.read(api)
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(Motion.quick) { level = nil; muted = nil }
            }
        }
    }
}
