import SwiftUI

// The Chumby's backup birdsong, in the app (12-23). When an alarm never rings, or restarts cut its ring three times, the
// Chumby plays birdsong for up to five minutes (its chbackup.sh). Its ring line stays empty then, so the app said nothing
// was ringing while the room rang, and offered no Stop. From the 12-24 device build the Chumby says so (RingBirdsong), and
// the app shows it where a ringing alarm shows, with Stop only: there is nothing to snooze. Today's Chumby never says
// it, and then nothing here is ever seen.
extension ChumbyModel {
    // How long after an alarm's time the birdsong can still be playing: it begins two minutes in, or after three cut
    // rings, and lasts five.
    static let birdsongWindow: TimeInterval = 20 * 60
    // Asked of the Chumby's own a=ring every 5 s, and only while it can be playing (an alarm due in the last 20 minutes
    // with nothing ringing) or is: the Chumby is a small machine. Run by the app's first page for as long as it is up.
    func watchBirdsong() async {
        var misses = 0
        let posed = Self.pose.hasPrefix("birdsong")
        while !Task.isCancelled {
            if let api, birdsong != nil || posed || Date() < birdsongAskUntil || (sys.ringing == nil && state.ringDue(within: Self.birdsongWindow)) {
                if let r = try? await api.raw("ring"), r.age < 30 {
                    misses = 0
                    let b = Date() < birdsongQuietUntil ? nil : RingBirdsong.playing(in: r.data)
                    // Never changed under a Stop on its way: that press's own answer settles it (stopBirdsong).
                    if b != birdsong, ringWorking == nil { withAnimation(.snappy) { birdsong = b } }
                } else {
                    misses += 1
                    // Three readings missed: what it is doing is no longer known, and a Stop from here couldn't reach it.
                    if misses >= 3, birdsong != nil, ringWorking == nil { withAnimation(.snappy) { birdsong = nil } }
                }
            }
            // For the build's film (-pose birdsong): Stop pressed 6 s after the card shows. -pose birdsongshown: the
            // card left as it is, for a still.
            if Self.pose == "birdsong", birdsong != nil, !BirdsongPose.pressed {
                BirdsongPose.pressed = true
                Task { try? await Task.sleep(nanoseconds: 6_000_000_000); stopBirdsong() }
            }
            try? await Task.sleep(nanoseconds: (posed ? 2 : 5) * 1_000_000_000)
        }
    }
    // A reading says nothing rings, as the app opens or as a ring's line goes empty. That is not yet quiet (12-23): the
    // line is empty all through a backup birdsong, and the status reading doesn't carry the Chumby's word on that. So
    // a=ring is asked first.
    //  - A birdsong plays: nothing of the ring is taken away (its card, its notice, the phone's own alarm for it), and the
    //    birdsong shows here at once, with its Stop.
    //  - None, or a Chumby that can't say (today's, or no answer): the card and notice of a ring from before the reading
    //    go as they always did, and the phone's own alarm only once the Chumby has been quiet long enough for one that
    //    can't say to have finished whatever it may still play (BackupPlan.quietSettle).
    // `tapped` (12-23): he tapped the ring's notice or card and the status says nothing rings. That cleared everything
    // away without asking; now the Chumby's own word decides here too, and only then is what he tapped cleared.
    // Answers what was done (RingQuiet.plan, with its tests).
    @discardableResult func ringWentQuiet(asOf: Date, tapped: Bool = false) async -> RingQuiet.Plan {
        // (believed of the app's own card or the Lock Screen's, until the Chumby itself says otherwise)
        let believed = birdsong != nil || ChumbyRingCard.birdsong
        var now: RingNow?
        if let api, let r = try? await api.raw("ring"), r.age < 30 { now = try? JSONDecoder().decode(RingNow.self, from: r.data) }
        var line = Sys(); line.ring = now?.ring ?? ""
        let plan = RingQuiet.plan(answered: now != nil, sounding: now?.birdsong == true || line.ringing != nil, believed: believed, tapped: tapped)
        if let b = now?.backup, b.on, birdsong == nil, ringWorking == nil, Date() >= birdsongQuietUntil { withAnimation(.snappy) { birdsong = b } }
        let rang = RingSeen.lastRang
        switch plan {
        case .keep:
            // Looked at again, by an ordinary reading, once a backup can be over.
            ringLookAgain = Date().addingTimeInterval(RingQuiet.songFor)
            return plan
        case .clear: await ChumbyRingCard.over()
        case .sweep(let songOver): await ChumbyRingCard.sweep(asOf: asOf, songOver: songOver)
        }
        ChumbyBackupAlarm.shared.quiet(asOf: asOf, rang: rang)
        // An alarm kept as too fresh is looked at again once its 12 minutes are up (ChumbyModel.applySys).
        ringLookAgain = ChumbyBackupAlarm.shared.quietNext(asOf: asOf, rang: rang)
        return plan
    }
    // Stop: the Chumby's own Stop (cmd ringoff, which ends the birdsong: "backup stopped"), through the one desk every
    // Stop goes through. "Stopping…" at the press; the card goes only when the Chumby says it is quiet; a Stop that
    // didn't land says so under the key, which is back.
    func stopBirdsong() {
        guard birdsong != nil, ringWorking == nil else { return }
        let sent = ringOffTask()
        Task {
            guard await sent.value else { return }
            // A reading taken before the Stop may still say it plays: not believed for ten seconds.
            birdsongQuietUntil = Date().addingTimeInterval(10)
            withAnimation(Self.stopSpring) { birdsong = nil }
        }
    }
}
@MainActor enum BirdsongPose { static var pressed = false }

// Where a ringing alarm's card would be, on Home and Alarms: what is playing and why, and Stop.
// On Home it is a slab the size of the next alarm's card, whose place it takes (`slab`, with that card's height): the
// words on the left, Stop at its end, and a Stop that didn't land said where the words are, so the card is one size
// from the moment it comes to the moment it goes and nothing under it moves (12-23, upright: the tall card pushed
// "Chumby Classic" half under the tab bar; its note, a row more, narrowed the device, which grew back as the note left.
// Richard: "weird resizing issues … just weird and janky").
struct BirdsongCard: View {
    @EnvironmentObject var model: ChumbyModel
    @Environment(\.colorScheme) private var scheme
    var slab = false
    var minHeight: CGFloat = 0
    // Its words, kept while the card fades after Stop.
    @State private var frozen: RingBirdsong?
    // The Stop's word ("Stopping…"), kept while the card leaves after a Stop that landed: it leaves as it stood, dimmed,
    // never back at full strength for a frame (12-23, the film).
    @State private var leavingAs: String?
    private func title(_ working: String?, size: CGFloat) -> some View {
        ZStack {
            Text(working ?? "Backup beep").id(working ?? "birdsong")
                .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2)), removal: .opacity.animation(.easeOut(duration: 0.14))))
        }
        .font(.custom("Trebuchet MS", size: size).weight(.bold))
    }
    private func stop(_ working: String?) -> some View {
        // The ringing card's Stop, alone.
        Button { model.stopBirdsong() } label: {
            Label("Stop", systemImage: "stop.fill").lineLimit(1).foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 56)
                .contentShape(Capsule())
                .glassEffect(.regular.tint(ChumbyPalette.orange).interactive(), in: Capsule())
        }
        .buttonStyle(.plain)
        .font(.custom("Trebuchet MS", size: 20).weight(.bold))
        .opacity(working != nil ? 0.45 : 1).allowsHitTesting(working == nil)
        .accessibilityLabel("Stop the backup beep")
    }
    private var words: String { (model.birdsong ?? frozen)?.words ?? "" }
    var body: some View {
        let working = model.ringWorking ?? leavingAs
        Group {
            if slab {
                let failed = model.failed("ring")
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        title(working, size: 20).lineLimit(1).minimumScaleFactor(0.8)
                        // Two lines' room, whichever is said: why it beeps, or that the Stop didn't land.
                        ZStack(alignment: .leading) {
                            if let failed {
                                HStack(alignment: .firstTextBaseline, spacing: 5) {
                                    Image(systemName: "exclamationmark.circle.fill")
                                    Text(failed)
                                }
                                .fontWeight(.medium).foregroundStyle(ChumbyPalette.warn(scheme == .dark))
                                .accessibilityElement(children: .combine)
                                .transition(.opacity)
                            } else {
                                Text(words).foregroundStyle(.secondary).transition(.opacity)
                            }
                        }
                        .font(.custom("Trebuchet MS", size: 14)).lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.leading)
                        .frame(minHeight: 34, alignment: .leading)
                        .animation(.easeOut(duration: 0.2), value: failed)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    stop(working).frame(width: 128)
                }
                .padding(.horizontal, 18).padding(.vertical, 16)
                .frame(maxWidth: .infinity, minHeight: minHeight)
            } else {
                VStack(spacing: 14) {
                    VStack(spacing: 3) {
                        title(working, size: 24)
                        Text(words).font(.custom("Trebuchet MS", size: 16)).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)
                    stop(working)
                    if let f = model.failed("ring") { FailNote(text: f) }
                }
                .padding(16)
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear { frozen = model.birdsong }
        .onChange(of: model.birdsong) { _, b in if let b { frozen = b } }
        // The word stays once the backup is gone with it (the Stop landed); it goes when the backup is still here (it didn't).
        .onChange(of: model.ringWorking) { _, w in if let w { leavingAs = w } else if model.birdsong != nil { leavingAs = nil } }
    }
}
