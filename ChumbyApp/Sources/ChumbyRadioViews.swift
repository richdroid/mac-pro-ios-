import SwiftUI

// Radio on the Chumby, drawn (ChumbyRadio.swift is what it knows). In Sounds: the Now card names the station and the
// song with Pause and Next; under Woke up to, his favourites, each played with a tap, and "Find a station".

// Covers and station logos, from the Mac (GET /api/chumby/radio/art/KEY): kept in memory, asked once.
@MainActor final class RadioArt: ObservableObject {
    static let shared = RadioArt()
    @Published private(set) var images: [String: PlatformImage] = [:]
    private var asked = Set<String>()
    func image(_ key: String) -> PlatformImage? { key.isEmpty ? nil : images[key] }
    func want(_ key: String) {
        guard !key.isEmpty, images[key] == nil, !asked.contains(key), let r = RadioAPI.request("/art/" + key) else { return }
        asked.insert(key)
        Task {
            guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200,
                  let img = await Task.detached(priority: .userInitiated, operation: { PlatformImage(data: d) }).value else { asked.remove(key); return }
            withAnimation(.easeInOut(duration: 0.3)) { images[key] = img }
        }
    }
}

// The head of the Now card while the radio is what plays (or is paused, ready to go on): cover, song or station,
// Pause/Play and Next. Same measures as the card's own head, so the card doesn't move when the radio takes it.
struct RadioHead: View {
    @EnvironmentObject var model: ChumbyModel
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var art = RadioArt.shared
    static let swap = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.14).delay(0.1)), removal: .opacity.animation(.linear(duration: 0.08)))
    var body: some View {
        let n = radio.shown
        let name = n.station?.name ?? "Radio"
        let starting = n.state == "starting"
        let paused = n.state == "paused"
        let hasSong = !n.title.isEmpty && !starting && !paused
        let picture = art.image(n.art)
        let wheel = starting || radio.pressed != nil
        let line = radio.pressed == "pause" ? "Pausing…" : starting || radio.pressed == "next" || radio.pressed == "prev" || radio.pressed == "play" ? "Starting…"
            : paused ? "Paused" : hasSong ? [n.artist, name].filter { !$0.isEmpty }.joined(separator: " · ") : "Radio"
        HStack(spacing: 14) {
            HStack(spacing: 14) {
                ZStack {
                    if picture == nil {
                        ZStack {
                            ChumbyPalette.hex(0x2c5bae).opacity(paused ? 0.45 : 1)
                            Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 28, weight: .semibold)).foregroundStyle(.white)
                        }
                        .transition(.asymmetric(insertion: .opacity, removal: .opacity.animation(.linear(duration: 0.05).delay(0.4))))
                    }
                    if let picture { Image(platform: picture).resizable().scaledToFill().transition(.opacity) }
                }
                .animation(.easeInOut(duration: 0.35), value: picture != nil)
                .frame(width: 72, height: 72).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(hasSong ? n.title : name).font(.custom("Trebuchet MS", size: 19).weight(.bold)).lineLimit(2).minimumScaleFactor(0.7)
                    // One line where it fits whole; folded, the artist and the station each get their own, never "Rotary Co…".
                    if hasSong && !n.artist.isEmpty && line.contains(" · ") {
                        ViewThatFits(in: .horizontal) {
                            Text(line).lineLimit(1).fixedSize()
                            VStack(alignment: .leading, spacing: 1) {
                                Text(n.artist).lineLimit(1).fixedSize()
                                Text(name).lineLimit(1).fixedSize()
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(n.artist).lineLimit(1).fixedSize()
                                Text(name).lineLimit(1).fixedSize()
                            }
                            .font(.subheadline)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(n.artist).lineLimit(2)
                                Text(name).lineLimit(2)
                            }
                            .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundStyle(.secondary).contentTransition(.identity)
                    } else {
                        Text(line).foregroundStyle(.secondary).lineLimit(1).contentTransition(.identity)
                    }
                }
            }
            // The song and its cover change as one thing: old out, then new in, never both drawn.
            .id((n.station?.id ?? "") + "|" + (hasSong ? n.title + n.artist : ""))
            .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.16).delay(0.12)), removal: .opacity.animation(.easeIn(duration: 0.12))))
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                ZStack {
                    if wheel { ProgressView().accessibilityLabel(radio.pressed == "pause" ? "Pausing" : "Starting").transition(Self.swap) }
                    else {
                        Button { tap(paused) } label: {
                            Image(systemName: paused ? "play.fill" : "pause.fill").font(.system(size: 20, weight: .semibold)).frame(width: 44, height: 44)
                        }
                        .buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel(paused ? "Play" : "Pause").transition(Self.swap)
                    }
                }
                .frame(width: 56, height: 60)
                // Next goes through his favourites, so it is there once there are two.
                if radio.favs.count > 1 {
                    Button { model.tick(); Task { await radio.next() } } label: {
                        Image(systemName: "forward.fill").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
                    }
                    .buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel("Next station").disabled(wheel)
                }
            }
        }
        .animation(.easeInOut(duration: 0.3), value: n)
        .task(id: n.art) { art.want(n.art) }
    }
    func tap(_ paused: Bool) {
        model.tick()
        Task { if paused { await radio.resume() } else { await radio.pause() } }
    }
}

// A station in a list: tap to play it on the Chumby. The one starting shows its wheel, the one playing its sound.
struct RadioRow: View {
    @EnvironmentObject var model: ChumbyModel
    @ObservedObject private var radio = RadioStore.shared
    let station: RadioStation
    // In the search results: a star to keep it. Among the favourites: a menu (use for alarms, remove).
    var found = false
    var body: some View {
        let n = radio.shown
        let mine = n.station?.id == station.id
        let starting = mine && n.state == "starting"
        let playing = mine && n.state == "playing" && radio.pressed == nil
        HStack(spacing: 6) {
            Button { if !starting && !playing { model.tick(); Task { await radio.play(station) } } } label: {
                HStack(spacing: 10) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(station.name).lineLimit(3).foregroundStyle(.primary)
                            if found, !station.detail.isEmpty { Text(station.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                        }
                    } icon: {
                        Image(systemName: playing ? "speaker.wave.2.fill" : "play.fill")
                            .symbolEffect(.variableColor.iterative, isActive: playing)
                            .foregroundStyle(.tint)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if starting { ProgressView() }
                    else if playing { Text("Playing").font(.subheadline).foregroundStyle(.secondary) }
                }
                .frame(minHeight: 34).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .modifier(IconTimed(key: "a radio station playing", moving: playing))
            .accessibilityLabel(playing ? "\(station.name), playing" : starting ? "\(station.name), starting" : "Play \(station.name)")
            if found {
                let on = radio.isFav(station)
                Button { model.tick(); Task { await radio.setFav(station, !on) } } label: {
                    Image(systemName: on ? "star.fill" : "star").font(.body.weight(.semibold)).frame(width: 44, height: 40).contentShape(Rectangle())
                }
                .buttonStyle(.borderless).foregroundStyle(.tint)
                .accessibilityLabel(on ? "Remove \(station.name) from favourites" : "Add \(station.name) to favourites")
            } else {
                RadioRowMenu(station: station)
            }
        }
        .animation(.snappy, value: playing)
        .animation(.snappy, value: starting)
    }
}

// A favourite's own menu: wake to it (it joins the Chumby's Stations, where every alarm's sound is chosen), or let it go.
struct RadioRowMenu: View {
    @EnvironmentObject var model: ChumbyModel
    @ObservedObject private var radio = RadioStore.shared
    let station: RadioStation
    var body: some View {
        let wakes = station.wake.map { w in model.state.streams.contains { $0.url == w } } ?? false
        Menu {
            if radio.isFav(station) {
                // Off until it is proven on the alarm build that is on the Chumby (12-25: with the Mac away the ring was
                // silent for 17 to 20 s, then the panel's beep). Switched on with RadioAlarmOn in project.yml.
                if RadioAPI.alarmSoundOn, let w = station.wake {
                    if wakes { Label("In your alarm sounds", systemImage: "checkmark") }
                    else {
                        Button {
                            model.state.streams.append(Stream(name: station.name, url: w))
                            Task { await model.saveStreams() }
                        } label: { Label("Use as an alarm sound", systemImage: "alarm") }
                        .disabled(model.unreachable)
                    }
                }
                Button(role: .destructive) { Task { await radio.setFav(station, false) } } label: { Label("Remove from favourites", systemImage: "star.slash") }
            } else {
                Button { Task { await radio.setFav(station, true) } } label: { Label("Add to favourites", systemImage: "star") }
            }
        } label: {
            Image(systemName: "ellipsis").font(.body.weight(.semibold)).frame(width: 44, height: 40).contentShape(Rectangle())
        }
        .foregroundStyle(.secondary)
        .accessibilityLabel("More for \(station.name)")
    }
}

// Sounds' Radio section: a note when something went wrong or the radio stopped by itself, his favourites, the station
// last played if it isn't one of them, and the way to the search. Hidden where the app doesn't know the Mac.
struct RadioSection: View {
    @EnvironmentObject var model: ChumbyModel
    @ObservedObject private var radio = RadioStore.shared
    @Binding var finding: Bool
    var body: some View {
        if RadioAPI.known {
            Section {
                if let t = radio.trouble ?? (radio.now.note.isEmpty ? nil : radio.now.note) {
                    FailNote(text: t, dismiss: { model.tick(); withAnimation(.snappy) { radio.putAway() } }).id("radionote")
                }
                // The Mac not answering: said in place of a list that would look empty (the stations are the Mac's).
                if let away = radio.away, radio.trouble == nil { Label(away, systemImage: "wifi.slash").foregroundStyle(.secondary) }
                ForEach(radio.favs) { RadioRow(station: $0) }
                if let last = radio.shown.station, !radio.isFav(last) { RadioRow(station: last) }
                Button { finding = true } label: {
                    HStack(spacing: 12) {
                        Label("Find a station", systemImage: "magnifyingglass").font(.body.weight(.semibold)).foregroundStyle(.tint)
                        Spacer(minLength: 8)
                        NavChevron()
                    }
                    .frame(maxWidth: .infinity, minHeight: 34).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the station search")
                .id("radiofindrow")
            } header: { SectionHead(icon: "dot.radiowaves.left.and.right", text: "Radio") }
            .animation(.snappy, value: radio.favs.map(\.id))
            // For the build's films (never on the phone): a favourite played, then paused.
            .task {
                guard ChumbyModel.pose == "radioplay" else { return }
                for _ in 0..<80 where radio.favs.isEmpty { try? await Task.sleep(nanoseconds: 100_000_000) }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if let st = radio.favs.first { await radio.play(st) }
                try? await Task.sleep(nanoseconds: 9_000_000_000); await radio.pause()
                try? await Task.sleep(nanoseconds: 4_000_000_000); await radio.resume()
            }
        }
    }
}

// The search, pushed over Sounds with the system's Back and the system's search field. A tap plays the station on the
// Chumby and the page stays, so he can try another; the star keeps it.
struct RadioFindPage: View {
    @EnvironmentObject var model: ChumbyModel
    @ObservedObject private var radio = RadioStore.shared
    @State private var text = ""
    @FocusState private var fieldOn: Bool
    // The field is the page's first row, as in the Mac's song picker: folded, the Duo keeps Back on the side and has no
    // bar across the top for the system's search field to sit in (12-25 stills: no field at all there).
    var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Station name", text: $text)
                .focused($fieldOn).submitLabel(.search)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = ""; fieldOn = true } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 32, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 14).frame(minHeight: 44)
        .glassEffect(.regular, in: Capsule())
    }
    var body: some View {
        List {
            Section { field }
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
            Group {
                if let t = radio.trouble { FailNote(text: t, dismiss: { withAnimation(.snappy) { radio.putAway() } }) }
                if let t = radio.searchTrouble { FailNote(text: t) }
                if radio.results.isEmpty {
                    if radio.searching { HStack(spacing: 10) { ProgressView(); Text("Searching…").foregroundStyle(.secondary) } }
                    else if !radio.searched.isEmpty && radio.searchTrouble == nil { Text("No stations called “\(radio.searched)”.").foregroundStyle(.secondary) }
                    else if radio.searchTrouble == nil { Text("Type a station’s name: WNYC, KEXP, BBC Radio 6, SomaFM…").foregroundStyle(.secondary) }
                } else {
                    Section { ForEach(radio.results) { RadioRow(station: $0, found: true) } }
                }
            }
            .listRowBackground(GlassRow())
        }
        .scrollDismissesKeyboard(.immediately)
        // Opened to type: the keyboard comes up with the page (not for the build's stills, which type by themselves).
        .task { if ChumbyModel.pose != "radiofind" { try? await Task.sleep(nanoseconds: 450_000_000); fieldOn = true } }
        // Asked a moment after he stops typing, not on every letter.
        .task(id: text) {
            try? await Task.sleep(nanoseconds: 400_000_000)
            if !Task.isCancelled { await radio.search(text) }
        }
        // For the build's stills and film (never on the phone): a search typed, then a station played from the list.
        .task {
            guard ChumbyModel.pose == "radiofind" else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000); text = "radio"
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if let st = radio.results.first { await radio.play(st) }
        }
        .pushedPage("radiofind", title: "Find a station")
    }
}

extension View {
    // While Sounds is up the Mac is asked what the radio is doing: often while it plays or starts, now and then
    // otherwise (a station started from elsewhere, or stopped for an alarm, shows without a pull).
    func radioWatch(on: Bool) -> some View {
        task(id: on) {
            let radio = RadioStore.shared
            while on && !Task.isCancelled && RadioAPI.known {
                await radio.load()
                let n = radio.now
                try? await Task.sleep(nanoseconds: n.state == "starting" ? 1_500_000_000 : n.state == "playing" ? 4_000_000_000 : 15_000_000_000)
            }
        }
    }
}
