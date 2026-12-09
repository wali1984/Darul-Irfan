import SwiftUI

// The Watch app's first screen: the Silsila's seal as a dial.
//
// Apple Watch has no faces made by apps, and no app can put anything into
// Apple's Face Gallery (Docs/APPLE_WATCH_FACES.md). This is the nearest thing
// an app may be: the seal filling the dial to the minute marks, the time
// told by hands that travel the seal's green ring and never cross the Names
// at its centre, and the day, the day's prayers, the prayer and the Zikr in
// the four corners, outside the dial. The same four lines go onto Apple's
// own faces as complications (WatchWidgets).

/// The dial with its four corners. It fills the space it is given.
struct WatchSignatureFace: View {
    let snapshot: PrayerWidgetSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @Environment(\.locale) private var locale
    @State private var appeared = Date()

    /// The most of the screen's width the dial takes: the rest is the
    /// corners' room.
    static let dialShare: CGFloat = 0.82

    private var motion: WatchSealMotion {
        WatchSealMotion.resolve(reduceMotion: reduceMotion, luminanceReduced: isLuminanceReduced)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = WatchClock.now(context.date)
            let zikr = snapshot.zikrState(at: now)
            let focus = snapshot.focus(at: now)
            GeometryReader { proxy in
                let width = proxy.size.width
                let side = min(width * Self.dialShare, proxy.size.height)
                ZStack {
                    WatchDialView(
                        now: now,
                        timeZone: snapshot.timeZone,
                        target: focus.map { $0.windowEnd ?? $0.prayer.time },
                        isLive: zikr.isLive,
                        motion: motion,
                        appeared: appeared
                    )
                    .frame(width: max(side - 2, 10), height: max(side - 2, 10))
                    // A clock is never mirrored, whatever the language.
                    .watchDrawnAsIs()
                    .onTapGesture {
                        // The dial opens the stage while there is a Zikr to follow.
                        switch zikr {
                        case .live, .scheduledNow: WatchRouter.shared.open(.stage)
                        case .next, .none: break
                        }
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .overlay(alignment: .topLeading) {
                    dayCorner(now: now, width: width)
                }
                .overlay(alignment: .topTrailing) {
                    prayersCorner(now: now, width: width)
                }
                .overlay(alignment: .bottomLeading) {
                    Button {
                        WatchRouter.shared.open(.prayers)
                    } label: {
                        prayerCorner(focus: focus, width: width)
                    }
                    .buttonStyle(.plain)
                }
                .overlay(alignment: .bottomTrailing) {
                    Button {
                        WatchRouter.shared.open(.stage)
                    } label: {
                        zikrCorner(zikr: zikr, width: width)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .onAppear { appeared = Date() }
    }

    // MARK: Corners

    // The corners are sized by the screen's width, so they keep clear of
    // the dial on every watch.
    private func valueFont(_ width: CGFloat) -> Font {
        .system(size: max(13, width * 0.062), weight: .semibold, design: .rounded)
    }

    private func labelFont(_ width: CGFloat) -> Font {
        .system(size: max(10, width * 0.05), weight: .semibold)
    }

    private func cornerWidth(_ width: CGFloat) -> CGFloat { width * 0.24 }

    private var labelColor: Color {
        isLuminanceReduced ? WatchTheme.gold.opacity(0.7) : WatchTheme.gold
    }

    /// A clock time without its AM or PM: the corner has room for "3:45" only.
    private func shortTime(_ date: Date) -> String {
        snapshot.shortTime(date, locale: locale)
    }

    private func dayCorner(now: Date, width: CGFloat) -> some View {
        var style = Date.FormatStyle()
        style.timeZone = snapshot.timeZone
        style.locale = locale
        return VStack(alignment: .leading, spacing: -1) {
            Text(verbatim: now.formatted(style.weekday(.abbreviated)))
                .font(labelFont(width))
                .foregroundStyle(labelColor)
            Text(verbatim: now.formatted(style.day()))
                .font(valueFont(width).monospacedDigit())
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: cornerWidth(width), alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: now.formatted(style.weekday(.wide).day().month(.wide))))
    }

    /// The day's five prayers as a ring: how many are marked.
    @ViewBuilder
    private func prayersCorner(now: Date, width: CGFloat) -> some View {
        if let metrics = snapshot.devotionalMetrics, metrics.prayerGoal > 0 {
            let marked = min(snapshot.prayersMarked(on: now), metrics.prayerGoal)
            let ring = max(24, width * 0.11)
            ZStack {
                Circle().stroke(Color.white.opacity(0.16), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: CGFloat(marked) / CGFloat(metrics.prayerGoal))
                    .stroke(labelColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(verbatim: "\(marked)/\(metrics.prayerGoal)")
                    .font(.system(size: ring * 0.36, weight: .semibold, design: .rounded).monospacedDigit())
                    .minimumScaleFactor(0.7)
            }
            .frame(width: ring, height: ring)
            .padding(1.5)
            // The ring fills clockwise from the top in every language.
            .watchDrawnAsIs()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Prayers today"))
            .accessibilityValue(Text("\(marked) of \(metrics.prayerGoal)"))
        }
    }

    private func prayerCorner(focus: PrayerFocus?, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: -1) {
            if let focus {
                if focus.isNow {
                    Text("Now")
                        .font(valueFont(width))
                } else {
                    Text(verbatim: shortTime(focus.prayer.time))
                        .font(valueFont(width).monospacedDigit())
                }
                Text(verbatim: focus.prayer.displayName)
                    .font(labelFont(width))
                    .foregroundStyle(labelColor)
            } else {
                Text(verbatim: "–")
                    .font(valueFont(width))
                Text("Prayer")
                    .font(labelFont(width))
                    .foregroundStyle(labelColor)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: cornerWidth(width), alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Prayer times"))
    }

    private func zikrCorner(zikr: WatchZikrState, width: CGFloat) -> some View {
        VStack(alignment: .trailing, spacing: -1) {
            switch zikr {
            case .live:
                HStack(spacing: 3) {
                    WatchLiveDot(size: max(5, width * 0.028))
                    Text("Live")
                        .font(valueFont(width))
                }
            case .scheduledNow:
                Text("Now")
                    .font(valueFont(width))
            case .next(let session, _):
                Text(verbatim: shortTime(session.startsAt))
                    .font(valueFont(width).monospacedDigit())
            case .none:
                Text(verbatim: "–")
                    .font(valueFont(width))
            }
            Text("Zikr")
                .font(labelFont(width))
                .foregroundStyle(labelColor)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: cornerWidth(width), alignment: .trailing)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The dot beside "Live": it breathes with the seal's halo, and rests for
/// Reduce Motion and while the wrist is down.
struct WatchLiveDot: View {
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @State private var appeared = Date()

    var body: some View {
        let motion = WatchSealMotion.resolve(reduceMotion: reduceMotion, luminanceReduced: isLuminanceReduced)
        TimelineView(.animation(minimumInterval: 1.0 / 10.0, paused: motion != .animated)) { context in
            let frame = WatchDialMotion.frame(motion, elapsed: context.date.timeIntervalSince(appeared))
            Circle()
                .fill(WatchTheme.live)
                .frame(width: size, height: size)
                .opacity(0.45 + 0.55 * frame.pulse)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - The dial

/// The seal as a dial. The star behind the seal turns, the gold arc travels
/// the rim the other way and the halo breathes (`WatchDialMotion`); the seal
/// itself stays upright and still. The hands run from the edge of the seal's
/// centre outwards, so the Names at the centre are never covered.
struct WatchDialView: View {
    let now: Date
    let timeZone: TimeZone
    /// What the gold arc on the rim runs to: the next prayer, or the end of
    /// the window of the prayer that is Now. Nil draws none.
    let target: Date?
    let isLive: Bool
    let motion: WatchSealMotion
    let appeared: Date

    private var isDimmed: Bool { motion == .dimmed }

    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)
            let hands = WatchDial.hands(at: now, in: timeZone)
            ZStack {
                // The minute marks, every fifth one longer.
                WatchDialTicks(count: 60, length: 0.045)
                    .stroke(Color.white.opacity(isDimmed ? 0.28 : 0.42), lineWidth: 1)
                WatchDialTicks(count: 12, length: 0.075)
                    .stroke(Color.white.opacity(isDimmed ? 0.5 : 0.85), lineWidth: 1.5)

                // The time left until the prayer: the hour hand closes it.
                if let target, let arc = WatchDial.arc(from: now, to: target, in: timeZone) {
                    Circle()
                        .trim(from: 0, to: CGFloat(arc.sweep / 360))
                        .stroke(
                            WatchTheme.gold.opacity(isDimmed ? 0.5 : 0.9),
                            style: StrokeStyle(lineWidth: max(2, size * 0.014), lineCap: .round)
                        )
                        .rotationEffect(.degrees(arc.start - 90))
                        .frame(width: size * 0.955, height: size * 0.955)
                    Circle()
                        .fill(WatchTheme.gold)
                        .frame(width: max(5, size * 0.036), height: max(5, size * 0.036))
                        .offset(y: -size * 0.4775)
                        .rotationEffect(.degrees(WatchDial.rimDegrees(of: target, in: timeZone)))
                        .opacity(isDimmed ? 0.7 : 1)
                }

                TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: motion != .animated)) { context in
                    let frame = WatchDialMotion.frame(motion, elapsed: context.date.timeIntervalSince(appeared))
                    moving(frame: frame, size: size, at: WatchClock.now(context.date))
                }

                // The hour hand, short and broad; the minute hand, long.
                WatchDialHand(inner: 0.45, outer: 0.63)
                    .stroke(Color.white, style: StrokeStyle(lineWidth: max(4, size * 0.03), lineCap: .round))
                    .shadow(color: .black.opacity(0.65), radius: 1.5)
                    .rotationEffect(.degrees(hands.hour))
                WatchDialHand(inner: 0.45, outer: 0.80)
                    .stroke(Color.white, style: StrokeStyle(lineWidth: max(2.5, size * 0.017), lineCap: .round))
                    .shadow(color: .black.opacity(0.65), radius: 1.5)
                    .rotationEffect(.degrees(hands.minute))

                // The seconds, as a point of light on the minute marks: it
                // ticks for Reduce Motion (the moving one is drawn above)
                // and rests while the wrist is down.
                if motion == .still {
                    secondPoint(size: size, degrees: hands.second)
                }
            }
            .frame(width: size, height: size)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Darul Irfan"))
        .accessibilityAddTraits(.isImage)
    }

    private func secondPoint(size: CGFloat, degrees: Double) -> some View {
        Circle()
            .fill(Color.white)
            .frame(width: max(3, size * 0.022), height: max(3, size * 0.022))
            .shadow(color: WatchTheme.gold.opacity(0.9), radius: 2)
            .offset(y: -size * 0.4775)
            .rotationEffect(.degrees(degrees))
    }

    /// The seal with everything about it that moves.
    @ViewBuilder
    private func moving(frame: WatchDialMotion, size: CGFloat, at moment: Date) -> some View {
        let container = size * 0.89
        let seal = container * 0.88
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [WatchTheme.gold.opacity(frame.glow), .clear],
                        center: .center,
                        startRadius: seal * 0.42,
                        endRadius: container * 0.56
                    )
                )
                .frame(width: container * 1.12, height: container * 1.12)

            // The eight-pointed star turning behind the seal.
            WatchOctagram(innerRatio: 0.78)
                .fill(WatchTheme.deepEmerald.opacity(isDimmed ? 0.5 : 0.95))
                .overlay(
                    WatchOctagram(innerRatio: 0.78)
                        .stroke(WatchTheme.gold.opacity(isDimmed ? 0.35 : 0.8), lineWidth: 1)
                )
                .frame(width: container, height: container)
                .rotationEffect(.degrees(frame.starDegrees))

            Image("BrandEmblem")
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: seal, height: seal)
                .clipShape(Circle())
                .overlay(Circle().stroke(WatchTheme.gold.opacity(0.8), lineWidth: 1))
                .opacity(frame.opacity)

            if frame.showsArc {
                // Seven tenths of a circle, travelling against the star.
                Circle()
                    .trim(from: 0, to: 0.7)
                    .stroke(
                        AngularGradient(
                            colors: [.clear, WatchTheme.gold.opacity(0.85), .white.opacity(0.9), .clear],
                            center: .center,
                            startAngle: .degrees(0),
                            endAngle: .degrees(252)
                        ),
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                    )
                    .frame(width: seal * 1.05, height: seal * 1.05)
                    .rotationEffect(.degrees(frame.arcDegrees))
            }

            if isLive {
                // While the Zikr is on, the rim is lit and breathes.
                Circle()
                    .stroke(WatchTheme.live.opacity(0.25 + 0.6 * frame.pulse), lineWidth: 2)
                    .frame(width: size * 0.905, height: size * 0.905)
                    .opacity(isDimmed ? 0.5 : 1)
            }

            if motion == .animated {
                secondPoint(size: size, degrees: WatchDial.hands(at: moment, in: timeZone).second)
            }
        }
    }
}

/// Marks round the rim, each `length` of the radius long.
struct WatchDialTicks: Shape {
    var count: Int
    var length: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius = min(rect.width, rect.height) / 2
        let center = CGPoint(x: rect.midX, y: rect.midY)
        guard count > 0 else { return path }
        for index in 0..<count {
            let angle = CGFloat(index) / CGFloat(count) * 2 * .pi
            let direction = CGPoint(x: sin(angle), y: -cos(angle))
            path.move(to: CGPoint(
                x: center.x + direction.x * radius * (1 - length),
                y: center.y + direction.y * radius * (1 - length)
            ))
            path.addLine(to: CGPoint(x: center.x + direction.x * radius, y: center.y + direction.y * radius))
        }
        return path
    }
}

/// A hand pointing at twelve, from `inner` to `outer` of the radius; turned
/// to its hour by the view.
struct WatchDialHand: Shape {
    var inner: CGFloat
    var outer: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius = min(rect.width, rect.height) / 2
        path.move(to: CGPoint(x: rect.midX, y: rect.midY - radius * inner))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.midY - radius * outer))
        return path
    }
}

/// The eight-pointed star of the Zikr stage: sixteen corners, every other
/// one drawn in to `innerRatio` of the radius.
struct WatchOctagram: Shape {
    var innerRatio: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius = min(rect.width, rect.height) / 2
        let center = CGPoint(x: rect.midX, y: rect.midY)
        for index in 0..<16 {
            let angle = CGFloat(index) / 16 * 2 * .pi
            let reach = index % 2 == 0 ? radius : radius * innerRatio
            let point = CGPoint(x: center.x + sin(angle) * reach, y: center.y - cos(angle) * reach)
            if index == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        path.closeSubpath()
        return path
    }
}
