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
    @State private var chosen: String?

    var body: some View {
        List { content }.pushedPage("soundlist", title: name)
    }
    @ViewBuilder private var content: some View {
        PageTitle(name)
        if let f = model.failed("test") {
            FailNote(text: f).listRowBackground(Color.clear)
        }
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
            // The tick moves to the row at once and the pick is written; the page goes back on the next beat, so the
            // redraw the pick causes under the page is done before the slide starts, never inside it (gate on 52109a8:
            // three identical mid-pop frames, then a snap). As iOS's own lists do: tick, then back.
            Button {
                guard chosen == nil else { return }
                Haptic.fire(.tick); chosen = o.tag; pick(o.tag)
                Task { @MainActor in try? await Task.sleep(nanoseconds: 150_000_000); done() }
            } label: {
                HStack(spacing: 12) {
                    Text(o.label).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(.tint)
                        .opacity(o.tag == (chosen ?? current) ? 1 : 0).frame(width: 22)
                }
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.borderless).foregroundStyle(.primary)
            if let tone = o.tone {
                // The try answers on the Chumby and leaves the page where it is.
                Button {
                    Task { do { try await model.api?.post("test", extra: "&tone=" + ChumbyAPI.enc(tone)) } catch { model.fail("test", "Couldn’t play it. \(AlarmWriter.explain(error))") } }
                } label: {
                    Image(systemName: "play.fill").font(.body).foregroundStyle(.tint).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless).disabled(model.unreachable)
                .accessibilityLabel("Try \(o.label) on the Chumby")
                // The 44 pt target reaches past the row's edge, so the glyph, the checkmark and the divider share one edge.
                .padding(.vertical, -5).padding(.trailing, -11)
            }
        }
        .accessibilityElement(children: .contain)
    }
}
