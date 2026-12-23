import SwiftUI

// A sound's value opens a page of its own on a tap, never a system Menu (Richard, 2026-11-13/14, Sounds): a Menu opened
// on a slow press-and-drag over a value and picked on release, and hopped when its anchor resized. The page is a native
// push (system Back); open flat it is the right pane, with Close. A pick writes the value and goes back.
struct PickOption: Identifiable {
    let tag: String
    let label: String
    var tone: String?          // a tone: it has a try
    var id: String { tag }
}
struct PickSection: Identifiable {
    let title: String?
    let options: [PickOption]
    var id: String { title ?? "-" }
}
// What a page opened for: one alarm's sound (its key), the calendar alarms', or the fade.
struct SoundChooser: Identifiable, Hashable {
    let id: String
    let title: String
    var calendar = false
}
struct SoundListPage: View {
    @EnvironmentObject var model: ChumbyModel
    let name: String
    let sections: [PickSection]
    let current: String
    // Writes the value (the tab shows it at once); then the page goes back.
    let pick: (String) -> Void
    let done: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        List { content }.pushedPage("soundlist", title: name)
    }
    @ViewBuilder private var content: some View {
        PageTitle(name)
        // A try that didn't play, or a Stop that didn't stop it: its row opens, then its words come in (FailRow).
        FailRow(id: "test").listRowBackground(Color.clear)
        ForEach(sections) { s in
            // A section with no title (Silent, alone) has no header, so no empty band sits over its row.
            if let t = s.title {
                Section {
                    ForEach(s.options) { o in row(o) }
                } header: { Text(t).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).textCase(nil) }
                .listRowBackground(GlassRow())
            } else {
                Section { ForEach(s.options) { o in row(o) } }.listRowBackground(GlassRow())
            }
        }
    }
    private func row(_ o: PickOption) -> some View {
        HStack(spacing: 0) {
            Button { Haptic.fire(.tick); pick(o.tag); done() } label: {
                HStack(spacing: 12) {
                    Text(o.label).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(.tint)
                        .opacity(o.tag == current ? 1 : 0).frame(width: 22)
                }
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.borderless).foregroundStyle(.primary)
            if let tone = o.tone {
                // The try answers on the Chumby and leaves the page where it is.
                ToneTryButton(tone: tone, name: o.label)
                // The 44 pt target reaches past the row's edge, so the glyph, the checkmark and the divider share one edge.
                .padding(.vertical, -5).padding(.trailing, -11)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

// A tone's try, in its row (12-23). ▶︎ answers at the press with a wheel; once the Chumby says the tone has begun it is
// Stop, which answers the same way and is ▶︎ again when the Chumby says it is quiet. The tone is 6 s long, so Stop goes
// back to ▶︎ by itself then. One box, 44 pt, and never two of the three drawn at once (as the Now card's Stop).
struct ToneTryButton: View {
    @EnvironmentObject var model: ChumbyModel
    let tone: String
    let name: String
    var body: some View {
        let t = model.toneTry, mine = t?.tone == tone
        let playing = mine && t == .playing(tone), waiting = mine && !playing
        ZStack {
            if waiting {
                ProgressView().accessibilityLabel(t == .stopping(tone) ? "Stopping \(name)" : "Starting \(name)").transition(NowPlaying.swap)
            } else if playing {
                Button { model.stopTone() } label: {
                    Image(systemName: "stop.fill").font(.body).foregroundStyle(.tint).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless).accessibilityLabel("Stop \(name) on the Chumby").transition(NowPlaying.swap)
            } else {
                Button { model.tryTone(tone) } label: {
                    Image(systemName: "play.fill").font(.body).foregroundStyle(.tint).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless).disabled(model.unreachable)
                .accessibilityLabel("Try \(name) on the Chumby").transition(NowPlaying.swap)
            }
        }
        .frame(width: 44, height: 44)
    }
}
// The same try as the alarm editor's row: "Play on the Chumby", then "Stop" while it sounds, a wheel at the row's end
// while the Chumby is being asked.
struct ToneTryRow: View {
    @EnvironmentObject var model: ChumbyModel
    let tone: String
    var body: some View {
        let t = model.toneTry, mine = t?.tone == tone
        let playing = mine && t == .playing(tone), stopping = mine && t == .stopping(tone), waiting = mine && !playing
        Button { if playing { model.stopTone() } else { model.tryTone(tone) } } label: {
            HStack(spacing: 12) {
                Label(playing || stopping ? "Stop" : "Play on the Chumby", systemImage: playing || stopping ? "stop.fill" : "play.fill")
                    .contentTransition(.identity)   // one cut at the press, never both words drawn
                Spacer(minLength: 8)
                if waiting { ProgressView().accessibilityLabel(stopping ? "Stopping" : "Starting") }
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.tint)
        .disabled(waiting || (!playing && model.unreachable))
    }
}
