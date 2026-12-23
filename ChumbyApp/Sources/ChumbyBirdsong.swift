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
    func ringWentQuiet(asOf: Date) async {
        // (believed of the app's own card or the Lock Screen's, until the Chumby itself says otherwise)
        var playing = birdsong != nil || ChumbyRingCard.birdsong
        if let api, let r = try? await api.raw("ring"), r.age < 30 {
            let b = RingBirdsong.playing(in: r.data)
            playing = b != nil
            if let b, birdsong == nil, ringWorking == nil, Date() >= birdsongQuietUntil { withAnimation(.snappy) { birdsong = b } }
        }
        guard !playing else { return }
        await ChumbyRingCard.sweep(asOf: asOf)
        ChumbyBackupAlarm.shared.quiet(asOf: asOf, rang: RingSeen.lastRang)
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
struct BirdsongCard: View {
    @EnvironmentObject var model: ChumbyModel
    // Its words, kept while the card fades after Stop.
    @State private var frozen: RingBirdsong?
    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 3) {
                ZStack {
                    Text(model.ringWorking ?? "Backup birdsong").id(model.ringWorking ?? "birdsong")
                        .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2)), removal: .opacity.animation(.easeOut(duration: 0.14))))
                }
                .font(.custom("Trebuchet MS", size: 24).weight(.bold))
                Text((model.birdsong ?? frozen)?.words ?? "").font(.custom("Trebuchet MS", size: 16)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            // The ringing card's Stop, alone.
            Button { model.stopBirdsong() } label: {
                Label("Stop", systemImage: "stop.fill").lineLimit(1).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .contentShape(Capsule())
                    .glassEffect(.regular.tint(ChumbyPalette.orange).interactive(), in: Capsule())
            }
            .buttonStyle(.plain)
            .font(.custom("Trebuchet MS", size: 20).weight(.bold))
            .opacity(model.ringWorking != nil ? 0.45 : 1).allowsHitTesting(model.ringWorking == nil)
            .accessibilityLabel("Stop the backup birdsong")
            if let f = model.failed("ring") { FailNote(text: f) }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .onAppear { frozen = model.birdsong }
        .onChange(of: model.birdsong) { _, b in if let b { frozen = b } }
    }
}
