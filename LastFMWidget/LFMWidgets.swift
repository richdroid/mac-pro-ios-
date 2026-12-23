import WidgetKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// Rotation's widgets: what's on (or last played), the week's albums as a collage, the streak and his scrobbles, this
// week against his usual, and the artist on top this week. The app's language at widget size: covers lead, numbers are
// the graphics (thin), a warm coral for the streak, near-black ground. Covers stay in full colour on tinted and clear
// Home Screens; only the words and figures take the tint. Every tap opens the page it shows.

enum WS {
    static let ground = Color(red: 0.035, green: 0.035, blue: 0.045)
    static let accent = Color(red: 1.0, green: 0.36, blue: 0.36)
    static let soft = Color.white.opacity(0.7)
    static func compact(_ n: Int) -> String { n >= 10_000 ? n.formatted(.number.notation(.compactName).precision(.fractionLength(0...1))) : n.formatted() }
}

// A cover, or its stand-in: the album's own colour (stable per name) with a faint record, never a blank.
struct WArt: View {
    let cover: WCover?
    let data: Data?
    var corner: CGFloat = 0
    var body: some View {
        Group {
            #if canImport(UIKit)
            if let data, let ui = UIImage(data: data) {
                Image(uiImage: ui).resizable().widgetAccentedRenderingMode(.fullColor).scaledToFill()
            } else { stand }
            #else
            stand
            #endif
        }
        // Square, as every Metro tile and cover is (fidelity-audit-1214 F17); `corner` is kept for callers, unused.
        .clipped()
    }
    @Environment(\.widgetRenderingMode) private var mode
    @ViewBuilder private var stand: some View {
        // Accented, an opaque stand-in is drawn as a solid white block: a faint glass square with its record instead.
        if mode == .accented {
            ZStack {
                Color.white.opacity(0.14)
            }
        } else { colourStand }
    }
    private var colourStand: some View {
        let h = Self.hue((cover?.artist ?? "") + (cover?.album ?? ""))
        return ZStack {
            LinearGradient(colors: [Color(hue: h, saturation: 0.55, brightness: 0.62), Color(hue: (h + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.6, brightness: 0.26)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
    static func hue(_ s: String) -> Double {
        var x: UInt64 = 1469598103934665603
        for b in s.utf8 { x = (x ^ UInt64(b)) &* 1099511628211 }
        return Double(x % 360) / 360
    }
}

// One line that never ends in an ellipsis: whole if it fits, else it runs to the edge and fades.
struct WLine: View {
    let text: String
    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(text).lineLimit(1).fixedSize()
            Text(text).lineLimit(1).fixedSize()
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.82), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
                .clipped()
        }
    }
}

// The status line: "Now playing", "Played 12 min ago", or when Last.fm was last heard from; on the Lock Screen's narrow
// line the short form ("14 min ago", "Seen 8:59 AM"). Never an ellipsis.
struct WStatus: View {
    let entry: LFMEntry
    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(short: false)
            line(short: true)
        }
    }
    private func line(short: Bool) -> some View {
        HStack(spacing: 4) {
            if entry.seen == nil {
                Text(short ? "waiting" : "waiting for last.fm")
            } else if entry.stale, let s = entry.seen {
                Text(short ? "Seen \(s.formatted(date: .omitted, time: .shortened))" : lastSeen(s, now: entry.date))
            } else if entry.playing {
                Text("now playing")
            } else {
                Text(short ? String(playedWhen(entry.songAt, now: entry.date).dropFirst("Played ".count)) : playedWhen(entry.songAt, now: entry.date))
            }
        }
        // WP8's tiles: words only, lowercase, never bold (fidelity-audit-1214 F20).
        .textCase(.lowercase)
        .lineLimit(1)
        .fixedSize()
    }
}

// The one calm line of a waiting widget (Last.fm hasn't answered yet): the layout stays, no dashes.
struct WWait: View {
    var body: some View {
        HStack(spacing: 4) { Text("waiting for last.fm") }
            .font(.zune(size: 11)).foregroundStyle(WS.soft).lineLimit(1).minimumScaleFactor(0.8)
    }
}

// A title on two lines when it fits there whole (measured in its own face against the room it has), else one line
// fading at the edge: never an ellipsis.
struct WTitle: View {
    let text: String
    let size: CGFloat
    let width: CGFloat
    var body: some View {
        Group {
            if Self.width(text, size) <= width * 2 * 0.9 { Text(text).lineLimit(2) } else { WLine(text: text) }
        }
        .font(.zune(size: size))
    }
    static func width(_ s: String, _ size: CGFloat) -> CGFloat {
        #if canImport(UIKit)
        return (s as NSString).size(withAttributes: [.font: (UIFont(name: Z.name(.regular), size: size) ?? UIFont.systemFont(ofSize: size, weight: .regular))]).width
        #else
        return CGFloat(s.count) * size * 0.55
        #endif
    }
}

// MARK: Now playing

struct NowBody: View {
    let family: WidgetFamily
    let entry: LFMEntry
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        let s = entry.song
        if mode == .accented, family == .systemSmall || family == .systemMedium {
            glass(s)
        } else {
            full(s)
        }
    }
    // Tinted and clear Home Screens (accented): every colour but a full-colour picture is drawn as the tint's white by its
    // alpha, so the dark fade under the words became a white sheet over the cover and the words vanished into it (run 134
    // gate: the now-playing widgets blank white on the clear Home Screen). Here the cover is a small full-colour square and
    // the words sit on the glass itself, as the streak widget's do.
    // Waiting (Last.fm hasn't answered yet) keeps the live layout, its song and artist lines drawn as placeholder bars,
    // never an empty gradient (11-12 rule; run 164 review, w2.jpg).
    private var waiting: Bool { entry.seen == nil }
    @ViewBuilder private func glass(_ s: WCover?) -> some View {
        if family == .systemMedium {
            HStack(alignment: .center, spacing: 14) {
                WArt(cover: s, data: entry.image(s), corner: 10).aspectRatio(1, contentMode: .fit).frame(maxHeight: .infinity)
                VStack(alignment: .leading, spacing: 2) {
                    WStatus(entry: entry).font(.zune(size: 13)).opacity(0.85)
                    Spacer(minLength: 4)
                    WLine(text: waiting ? "song on its way" : s?.title ?? "").font(.zune(size: 20)).widgetAccentable().redacted(reason: waiting ? .placeholder : [])
                    WLine(text: waiting ? "artist" : s?.artist ?? "").font(.zune(size: 14)).opacity(0.8).redacted(reason: waiting ? .placeholder : [])
                    if entry.seen != nil {
                        if let y = entry.yours {
                            Text("\(y.formatted()) \(y == 1 ? "play" : "plays") of yours").font(.zune(size: 12)).opacity(0.7).lineLimit(1).padding(.top, 2)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                WHeart(entry: entry).frame(maxHeight: .infinity, alignment: .top)
            }
            .padding(14)
        } else {
            VStack(alignment: .leading, spacing: 1) {
                WArt(cover: s, data: entry.image(s), corner: 8).frame(width: 56, height: 56)
                Spacer(minLength: 4)
                WStatus(entry: entry).font(.zune(size: 11)).opacity(0.85).padding(.bottom, 2)
                WLine(text: waiting ? "song on its way" : s?.title ?? "").font(.zune(size: 15)).widgetAccentable().redacted(reason: waiting ? .placeholder : [])
                WLine(text: waiting ? "artist" : s?.artist ?? "").font(.zune(size: 13)).opacity(0.85).redacted(reason: waiting ? .placeholder : [])
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(12)
        }
    }
    @ViewBuilder private func full(_ s: WCover?) -> some View {
        switch family {
        case .accessoryRectangular:
            HStack(spacing: 6) {
                WArt(cover: s, data: entry.image(s), corner: 4).frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 0) {
                    WStatus(entry: entry).font(.zune(size: 11)).opacity(0.8)
                    WLine(text: waiting ? "song on its way" : s?.title ?? "").font(.zune(size: 14)).widgetAccentable().redacted(reason: waiting ? .placeholder : [])
                    WLine(text: waiting ? "artist" : s?.artist ?? "").font(.zune(size: 12)).redacted(reason: waiting ? .placeholder : [])
                }
                Spacer(minLength: 0)
                WHeart(entry: entry, size: 26, ring: false)
            }
        case .systemMedium:
            // The wide now-playing tile of his Start (fable-audit-1209 fix 13: the widgets read as iOS cards): the cover
            // full bleed, the song and artist at the foot over a dark fade, the tile's name under them, his figures light
            // at the top right.
            ZStack(alignment: .bottomLeading) {
                // Held to the widget's own size: filled, the cover had made the stack wider and taller than the widget and its
                // words fell outside it (run 133 gate: a bare picture with dark bars beside it).
                Color.clear.overlay { WArt(cover: s, data: entry.image(s)) }.clipped()
                LinearGradient(stops: [.init(color: .clear, location: 0.25), .init(color: .black.opacity(0.72), location: 1)], startPoint: .top, endPoint: .bottom)
                if entry.seen != nil {
                    HStack(alignment: .top, spacing: 14) {
                        WHeart(entry: entry)
                        Spacer(minLength: 0)
                        if let l = entry.listeners { WFigure(value: WS.compact(l), label: "listeners") }
                        if let y = entry.yours { WFigure(value: y.formatted(), label: y == 1 ? "your play" : "your plays") }
                    }
                    .padding(.horizontal, 14).padding(.top, 12)
                    .frame(maxHeight: .infinity, alignment: .top)
                }
                VStack(alignment: .leading, spacing: 1) {
                    WLine(text: waiting ? "song on its way" : s?.title ?? "").font(.zune(size: 20)).widgetAccentable().redacted(reason: waiting ? .placeholder : [])
                    WLine(text: waiting ? "artist" : s?.artist ?? "").font(.zune(size: 14)).foregroundStyle(.white.opacity(0.8)).redacted(reason: waiting ? .placeholder : [])
                    WStatus(entry: entry).font(.zune(size: 13)).foregroundStyle(.white.opacity(0.85)).padding(.top, 4)
                }
                .padding(.horizontal, 14).padding(.bottom, 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        default:
            // Small: the cover is the widget; the words sit on a dark fade at its foot.
            ZStack(alignment: .bottomLeading) {
                WArt(cover: s, data: entry.image(s))
                LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.78), location: 1)], startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 1) {
                    WStatus(entry: entry).font(.zune(size: 11)).foregroundStyle(.white.opacity(0.85)).padding(.bottom, 2)
                    WLine(text: waiting ? "song on its way" : s?.title ?? "").font(.zune(size: 15)).widgetAccentable().redacted(reason: waiting ? .placeholder : [])
                    WLine(text: waiting ? "artist" : s?.artist ?? "").font(.zune(size: 13)).foregroundStyle(.white.opacity(0.85)).redacted(reason: waiting ? .placeholder : [])
                    if entry.seen != nil {
                        if let l = entry.listeners { WLine(text: "\(WS.compact(l)) listeners").font(.zune(size: 11)).foregroundStyle(.white.opacity(0.7)) }
                    }
                }
                .padding(12)
                WHeart(entry: entry, size: 30).padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
        }
    }
}

// The cover blurred to colour behind a widget, darker toward the foot.
// A figure and its label, Zune's way, small enough for a widget.
struct WFigure: View {
    let value: String
    let label: String
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.zune(size: 24, .light)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(label.lowercased()).font(.zune(size: 11)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
        }
    }
}

struct WBlur: View {
    let data: Data?
    var body: some View {
        ZStack {
            WS.ground
            #if canImport(UIKit)
            if let data, let ui = UIImage(data: data) {
                Image(uiImage: ui).resizable().scaledToFill().blur(radius: 26).scaleEffect(1.3).opacity(0.75)
            }
            #endif
            LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
        }
    }
}

func songLink(_ e: LFMEntry) -> URL {
    guard let s = e.song, !s.title.isEmpty else { return LinkScheme.now }
    return LinkScheme.track(s.artist, s.title, album: s.album, image: s.url)
}

// MARK: The week's albums

struct CollageBody: View {
    let family: WidgetFamily
    let entry: LFMEntry
    var body: some View {
        switch family {
        case .systemMedium:
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("this week").font(.zune(size: 17)).lineLimit(1).fixedSize().widgetAccentable()
                    Spacer(minLength: 6)
                    if entry.stale, let s = entry.seen { Text(lastSeen(s, now: entry.date)).font(.zune(.caption2)).foregroundStyle(WS.soft).lineLimit(1) }
                    else if entry.seen == nil { WWait() }
                }
                HStack(spacing: 6) {
                    ForEach(0..<5, id: \.self) { i in
                        let c = i < entry.week.count ? entry.week[i] : nil
                        Link(destination: c.map { LinkScheme.album($0.artist, $0.album) } ?? LinkScheme.charts("week")) {
                            // The rank off the cover, beside his plays under it: a thin numeral over busy art could
                            // not be read ("3" on the dots; review 2026-11-14, item 8, still so in run 26).
                            VStack(alignment: .leading, spacing: 5) {
                                WArt(cover: c, data: entry.image(c), corner: 6).aspectRatio(1, contentMode: .fit)
                                HStack(alignment: .firstTextBaseline, spacing: 5) {
                                    Text("\(i + 1)").font(.zune(size: 17)).monospacedDigit().foregroundStyle(.white).widgetAccentable()
                                    Text(c.map { "\($0.plays)" } ?? " ").font(.zune(size: 12, .medium)).monospacedDigit().foregroundStyle(WS.soft)
                                }
                                .lineLimit(1)
                            }
                        }
                    }
                }
            }
        default:
            // Covers only, edge to edge, a hairline apart: 2 by 2 small, 3 by 3 large.
            let n = family == .systemLarge ? 3 : 2
            GeometryReader { g in
                let cw = (g.size.width - CGFloat(n - 1)) / CGFloat(n), ch = (g.size.height - CGFloat(n - 1)) / CGFloat(n)
                VStack(spacing: 1) {
                    ForEach(0..<n, id: \.self) { r in
                        HStack(spacing: 1) {
                            ForEach(0..<n, id: \.self) { col in
                                let i = r * n + col
                                let c = i < entry.week.count ? entry.week[i] : nil
                                Link(destination: c.map { LinkScheme.album($0.artist, $0.album) } ?? LinkScheme.charts("week")) {
                                    WArt(cover: c, data: entry.image(c)).frame(width: cw, height: ch).clipped()
                                }
                            }
                        }
                    }
                }
            }
            .overlay(alignment: .bottomLeading) {
                if entry.stale, let s = entry.seen { StaleChip(text: lastSeen(s, now: entry.date)) }
                else if entry.seen == nil { StaleChip(text: "Waiting for Last.fm") }
            }
        }
    }
}
struct StaleChip: View {
    let text: String
    var body: some View {
        Text(text).font(.zune(size: 10)).foregroundStyle(.white)
            .padding(.horizontal, 7).padding(.vertical, 3).background(.black.opacity(0.55), in: Rectangle()).padding(8)
    }
}

// MARK: Streak and scrobbles

struct Flame: View {
    var body: some View {
        // The word, not a glyph: WP8's iconic tile titles its count in words (fidelity-audit-1214 F20, run 150 review).
        Text("streak").fontWeight(.light).foregroundStyle(WS.accent).widgetAccentable()
    }
}

struct StreakBody: View {
    let family: WidgetFamily
    let entry: LFMEntry
    var body: some View {
        let n = entry.streak.map { $0.formatted() } ?? ""
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: -2) {
                    Text("streak").font(.zune(size: 10))
                    Text(n).font(.zune(size: 20)).monospacedDigit().minimumScaleFactor(0.5).lineLimit(1).padding(.horizontal, 6)
                }
            }
            .widgetAccentable()
        case .accessoryInline:
            Text(entry.streak.map { "\($0.formatted()) \($0 == 1 ? "day" : "days") in a row" } ?? "your streak")
        default:
            if entry.streak == nil {
                // Nothing to count yet (Last.fm hasn't answered, or the app hasn't handed over the streak): the flame and one calm line.
                VStack(alignment: .leading, spacing: 0) {
                    Flame().font(.zune(size: 34)).opacity(0.5)
                    Spacer(minLength: 4)
                    if entry.seen == nil { WWait() }
                    else { Text("Open Rotation to start your streak").font(.zune(.caption)).foregroundStyle(WS.soft).lineLimit(2) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(n).font(.zune(size: 42, .light)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).widgetAccentable()
                    }
                    Text(entry.streak == 1 ? "day in a row" : "days in a row").font(.zune(.subheadline)).foregroundStyle(WS.soft).lineLimit(1)
                    Spacer(minLength: 4)
                    if let sc = entry.scrobbles {
                        Text(sc.formatted()).font(.zune(size: 22, .light)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                            .widgetAccentable()
                    }
                    if entry.stale, let s = entry.seen {
                        Text(lastSeen(s, now: entry.date)).font(.zune(.caption2)).foregroundStyle(WS.soft).lineLimit(1).minimumScaleFactor(0.8)
                    } else {
                        Text(entry.today.map { "scrobbles · \($0) today" } ?? "scrobbles").font(.zune(.caption)).foregroundStyle(WS.soft).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    DaysRow(days: entry.days, streak: entry.streak ?? 0).frame(height: 8).padding(.top, 6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }
}

// The last 28 days as a row of dots along the foot: lit in the flame's colour, larger the more he played that day.
// Days the last page of plays doesn't reach are lit from the streak itself.
struct DaysRow: View {
    let days: [Int?]
    let streak: Int
    var body: some View {
        let counts: [Int?] = days.count == 28 ? days : Array(repeating: nil, count: 28)
        let top = max(1, counts.compactMap { $0 }.max() ?? 1)
        Canvas { ctx, size in
            let pitch = size.width / 28
            for i in 0..<28 {
                let n = counts[i]
                let lit = n.map { $0 > 0 } ?? (28 - i <= streak)
                let f = n.map { lit ? 0.45 + 0.55 * Double($0) / Double(top) : 0 } ?? 0.55
                let d = lit ? pitch * (0.5 + 0.4 * CGFloat(f)) : pitch * 0.4
                let r = CGRect(x: pitch * CGFloat(i) + (pitch - d) / 2, y: (size.height - d) / 2, width: d, height: d)
                ctx.fill(Path(ellipseIn: r), with: .color(lit ? WS.accent.opacity(0.4 + 0.6 * f) : .white.opacity(0.16)))
            }
        }
        .widgetAccentable()
    }
}

// MARK: This week against his usual

struct PaceChart: View {
    let pace: WPace
    var line: Color = WS.accent
    var body: some View {
        Canvas { ctx, size in
            let top = Double(max(pace.hi.max() ?? 1, pace.line.compactMap { $0 }.max() ?? 1, 1))
            func pt(_ d: Int, _ v: Int) -> CGPoint {
                CGPoint(x: size.width * CGFloat(d) / 6, y: size.height * (1 - CGFloat(Double(v) / top)))
            }
            var band = Path()
            band.move(to: pt(0, pace.lo[0]))
            for d in 1..<7 { band.addLine(to: pt(d, pace.lo[d])) }
            for d in stride(from: 6, through: 0, by: -1) { band.addLine(to: pt(d, pace.hi[d])) }
            band.closeSubpath()
            ctx.fill(band, with: .color(.white.opacity(0.14)))
            var mid = Path()
            mid.move(to: pt(0, pace.mid[0]))
            for d in 1..<7 { mid.addLine(to: pt(d, pace.mid[d])) }
            ctx.stroke(mid, with: .color(.white.opacity(0.5)), style: StrokeStyle(lineWidth: 1.2))
            let known = pace.line.enumerated().compactMap { d, v in v.map { (d, $0) } }
            if let first = known.first {
                var p = Path()
                p.move(to: pt(first.0, first.1))
                for (d, v) in known.dropFirst() { p.addLine(to: pt(d, v)) }
                ctx.stroke(p, with: .color(line), style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                if let last = known.last {
                    let c = pt(last.0, last.1)
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7)), with: .color(line))
                }
            }
        }
    }
}

struct PaceBody: View {
    let family: WidgetFamily
    let entry: LFMEntry
    var body: some View {
        let p = entry.pace
        let plays = p?.now ?? entry.weekPlays
        switch family {
        case .accessoryRectangular:
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("this week").font(.zune(size: 12)).lineLimit(1)
                    if entry.seen == nil { WWait() }
                    else { Text(plays.map { $0.formatted() } ?? " ").font(.zune(size: 22, .medium)).monospacedDigit().widgetAccentable() }
                    if let p { Text(change(p)).font(.zune(size: 12)).monospacedDigit() }
                }
                if let p { PaceChart(pace: p, line: .white).frame(maxWidth: .infinity) }
            }
        default:
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("this week").font(.zune(size: 17)).lineLimit(1).fixedSize().widgetAccentable()
                    Spacer(minLength: 6)
                    if family == .systemMedium, entry.stale, let s = entry.seen { Text(lastSeen(s, now: entry.date)).font(.zune(.caption2)).foregroundStyle(WS.soft).lineLimit(1) }
                }
                if entry.seen == nil {
                    Spacer(minLength: 0)
                    Image(systemName: "opticaldisc").font(.zune(size: 34, .ultraLight)).foregroundStyle(.white.opacity(0.3))
                    WWait()
                } else {
                    HStack(alignment: .bottom, spacing: 16) {
                        // On the small one the stale line sits under the figures; if that won't fit, the wordier caption goes.
                        ViewThatFits(in: .vertical) {
                            figures(plays: plays, p: p, caption: true)
                            figures(plays: plays, p: p, caption: false)
                        }
                        .fixedSize(horizontal: family == .systemMedium, vertical: false)
                        if family == .systemMedium {
                            if let p { PaceChart(pace: p).frame(maxWidth: .infinity, maxHeight: .infinity).padding(.vertical, 4) }
                            else { Spacer(minLength: 0) }
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
    }
    private func figures(plays: Int?, p: WPace?, caption: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(plays.map { $0.formatted() } ?? " ").font(.zune(size: 36, .light)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                .widgetAccentable()
            Text("plays so far").font(.zune(.caption)).foregroundStyle(WS.soft).lineLimit(1)
            if let p {
                HStack(spacing: 3) {
                    Text(p.delta >= 0 ? "↑" : "↓").font(.zune(size: 12))
                    Text("\(Int((abs(p.delta) * 100).rounded()))%").font(.zune(size: 17, .medium)).monospacedDigit()
                }
                .padding(.top, 4)
                if caption { Text(p.delta >= 0 ? "more than usual" : "less than usual").font(.zune(.caption)).foregroundStyle(WS.soft).lineLimit(1) }
            }
            if family != .systemMedium, entry.stale, let s = entry.seen {
                Text(lastSeen(s, now: entry.date)).font(.zune(.caption2)).foregroundStyle(WS.soft).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }
    private func change(_ p: WPace) -> String { "\(Int((abs(p.delta) * 100).rounded()))% \(p.delta >= 0 ? "above" : "below") usual" }
}

// MARK: Top artist this week

struct ArtistBody: View {
    let family: WidgetFamily
    let entry: LFMEntry
    var body: some View {
        let a = entry.artists.first
        switch family {
        case .systemMedium:
            HStack(spacing: 14) {
                Link(destination: a.map { LinkScheme.artist($0.artist) } ?? LinkScheme.charts("week")) {
                    WArt(cover: a, data: entry.image(a), corner: 10).frame(width: 126, height: 126).shadow(color: .black.opacity(0.4), radius: 10, y: 4)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("top artist this week").font(.zune(.caption)).foregroundStyle(.white.opacity(0.85))
                    if entry.seen == nil { WWait() }
                    if let a {
                        WTitle(text: a.artist, size: 20, width: 166).widgetAccentable()
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("\(a.plays)").font(.zune(size: 26, .light)).monospacedDigit().widgetAccentable()
                            Text("plays").font(.zune(.caption)).foregroundStyle(WS.soft)
                        }
                    }
                    Spacer(minLength: 2)
                    ForEach(Array(entry.artists.dropFirst().prefix(2).enumerated()), id: \.offset) { i, r in
                        Link(destination: LinkScheme.artist(r.artist)) {
                            HStack(spacing: 6) {
                                Text("\(i + 2)").font(.zune(size: 13, .light)).monospacedDigit().foregroundStyle(WS.soft).frame(width: 12, alignment: .leading)
                                WLine(text: r.artist).font(.zune(size: 13))
                                Text("\(r.plays)").font(.zune(size: 12)).monospacedDigit().foregroundStyle(WS.soft)
                            }
                        }
                    }
                    if entry.stale, let s = entry.seen { Text(lastSeen(s, now: entry.date)).font(.zune(.caption2)).foregroundStyle(WS.soft) }
                }
                Spacer(minLength: 0)
            }
        default:
            ZStack(alignment: .bottomLeading) {
                WArt(cover: a, data: entry.image(a))
                // Darkening over the cover's lower part, under the words, so they read on any lettering (run 25: "86 plays" sat on a cover's own title at 55 %).
                LinearGradient(stops: [.init(color: .clear, location: 0.4), .init(color: .black.opacity(0.45), location: 0.62), .init(color: .black.opacity(0.78), location: 1)], startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 1) {
                    if entry.seen == nil { WWait() }
                    else {
                        Text(entry.stale ? entry.seen.map { lastSeen($0, now: entry.date) } ?? "" : "top artist this week").font(.zune(size: 11)).foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1).minimumScaleFactor(0.8)
                        WLine(text: a?.artist ?? "").font(.zune(size: 16)).widgetAccentable()
                        Text(a.map { "\($0.plays) plays" } ?? " ").font(.zune(size: 12)).monospacedDigit().foregroundStyle(.white.opacity(0.85))
                    }
                }
                .padding(12)
            }
        }
    }
}

// MARK: The widgets

struct NowWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "now", provider: LFMProvider(kind: "now")) { e in NowView(entry: e) }
            .configurationDisplayName("Now playing")
            .description("What's on, or the last song you played.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
            .contentMarginsDisabled()
            // The Mac tells the widget when his now playing changes, the app closed (warden #74, Richard's 12-02 ruling).
            .pushHandler(NowPushHandler.self)
    }
}
// WidgetKit's push token for the now-playing widget: the app reads it (WidgetCenter.currentPushInfo) and hands it to the
// Mac's bridge, which sends a widgets push when Last.fm's now playing for him changes; the push reloads the timeline.
struct NowPushHandler: WidgetPushHandler {
    init() {}
    func pushTokenDidChange(_ pushInfo: WidgetPushInfo, widgets: [WidgetInfo]) {}
}
// The small one is the cover edge to edge; the medium one sits inside its margins.
private struct NowView: View {
    let entry: LFMEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        NowBody(family: family, entry: entry)
            .foregroundStyle(.white)
            .containerBackground(for: .widget) { WBlur(data: entry.image(entry.song)) }
            .widgetURL(songLink(entry))
    }
}

struct CollageWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "collage", provider: LFMProvider(kind: "collage")) { e in CollageView(entry: e) }
            .configurationDisplayName("This week's albums")
            .description("The albums you've played most in the last seven days.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
            .contentMarginsDisabled()
    }
}
private struct CollageView: View {
    let entry: LFMEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        CollageBody(family: family, entry: entry)
            .padding(family == .systemMedium ? 16 : 0)
            .foregroundStyle(.white)
            .containerBackground(for: .widget) { WS.ground }
            .widgetURL(LinkScheme.charts("week"))
    }
}

struct StreakWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "streak", provider: LFMProvider(kind: "streak")) { e in StreakView(entry: e) }
            .configurationDisplayName("Streak")
            .description("Days in a row with music, and your scrobbles.")
            .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryInline])
    }
}
private struct StreakView: View {
    let entry: LFMEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        StreakBody(family: family, entry: entry)
            .foregroundStyle(.white)
            .containerBackground(for: .widget) { StreakGround() }
            .widgetURL(LinkScheme.you)
    }
}
struct StreakGround: View {
    var body: some View {
        // A live tile's flat colour (WP7's magenta), as the streak's tile on Start would be (fable-audit-1209 fix 13).
        Color(red: 0.85, green: 0.0, blue: 0.45)
    }
}

struct PaceWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "week", provider: LFMProvider(kind: "week")) { e in PaceView(entry: e) }
            .configurationDisplayName("This week")
            .description("Your plays this week against your usual week.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}
private struct PaceView: View {
    let entry: LFMEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        PaceBody(family: family, entry: entry)
            .foregroundStyle(.white)
            .containerBackground(for: .widget) { StreakGround() }
            .widgetURL(LinkScheme.you)
    }
}

struct ArtistWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "artist", provider: LFMProvider(kind: "artist")) { e in ArtistView(entry: e) }
            .configurationDisplayName("Top artist")
            .description("Who you've played most this week.")
            .supportedFamilies([.systemSmall, .systemMedium])
            .contentMarginsDisabled()
    }
}
private struct ArtistView: View {
    let entry: LFMEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        ArtistBody(family: family, entry: entry)
            .padding(family == .systemMedium ? 16 : 0)
            .foregroundStyle(.white)
            .containerBackground(for: .widget) { WBlur(data: entry.image(entry.artists.first)) }
            .widgetURL(entry.artists.first.map { LinkScheme.artist($0.artist) } ?? LinkScheme.charts("week"))
    }
}

#if !GALLERY
@main
struct RotationWidgets: WidgetBundle {
    var body: some Widget {
        NowWidget()
        CollageWidget()
        StreakWidget()
        PaceWidget()
        ArtistWidget()
    }
}
#endif

// The heart on the now-playing widget (warden #69/#70): only for the song Apple Music has on (the app handed it over), a
// tap loves or unloves it on Last.fm through LoveSongIntent without opening the app. WP's app-bar ring round the glyph.
struct WHeart: View {
    let entry: LFMEntry
    var size: CGFloat = 34
    var ring = true
    var body: some View {
        if entry.fromMusic, let s = entry.song, !s.title.isEmpty {
            let on = entry.loved ?? false
            // A Toggle, not a Button: the system draws its new state at the press, while the intent is still asking Last.fm (up to
            // 15 s), and draws the widget again from the truth when it ends or fails.
            Toggle(isOn: on, intent: LoveSongIntent(artist: s.artist, title: s.title, love: !on)) { EmptyView() }
                .toggleStyle(HeartToggle(size: size, ring: ring))
            .accessibilityLabel(on ? "Unlove" : "Love")
        }
    }
}
private struct HeartToggle: ToggleStyle {
    let size: CGFloat
    let ring: Bool
    func makeBody(configuration c: Configuration) -> some View {
        Image(systemName: c.isOn ? "heart.fill" : "heart")
            .font(.system(size: size * 0.42, weight: .regular))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .overlay { if ring { Circle().strokeBorder(.white, lineWidth: 2) } }
            .contentShape(Rectangle())
            .widgetAccentable()
    }
}
