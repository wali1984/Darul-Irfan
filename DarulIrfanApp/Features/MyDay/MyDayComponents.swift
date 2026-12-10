import SwiftUI

// What My Day's page is drawn with (owner, 8 December 2026: "too static and
// plain needs to be fully redesigned ... all the possible animations we can
// add from what we have matching our designs fonts etc"): the redesign's own
// glass, emerald and gold, with rings and bars that fill, marks that spring,
// numbers that count and a quiet gold light round a part finished for the
// day. Every motion has a still form under Reduce Motion.

// MARK: - Ring

/// A gold ring that fills to a share of the whole, with what it counts at
/// its centre. It fills with a spring when it appears and whenever the share
/// changes; under Reduce Motion it stands at its value.
struct MyDayRing<Center: View>: View {
    /// From 0 to 1.
    let progress: Double
    var lineWidth: CGFloat = 7
    var track: Color = Color.white.opacity(0.16)
    /// A full ring is lit.
    var glows = false
    @ViewBuilder var center: () -> Center

    @State private var shown: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .stroke(track, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(1, max(0, shown)))
                .stroke(TodayGradients.gold, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: glows ? DIColor.goldGlow.opacity(0.75) : Color.clear, radius: 7)
            center()
        }
        .padding(lineWidth / 2)
        .onAppear { fill(to: progress, delay: 0.2) }
        .onChange(of: progress) { _, value in fill(to: value, delay: 0) }
        .onChange(of: reduceMotion) { _, _ in shown = progress }
    }

    private func fill(to value: Double, delay: Double) {
        guard !reduceMotion else {
            shown = value
            return
        }
        withAnimation(.spring(response: 0.9, dampingFraction: 0.8).delay(delay)) {
            shown = value
        }
    }
}

// MARK: - Bar

/// A thin gold bar that fills from the leading edge, as the ring does.
struct MyDayProgressBar: View {
    /// From 0 to 1.
    let progress: Double
    var height: CGFloat = 6
    var track: Color = TodayPalette.track

    @State private var shown: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(track)
                Capsule()
                    .fill(TodayGradients.gold)
                    .frame(width: width(in: geometry.size.width))
            }
        }
        .frame(height: height)
        .onAppear { fill(to: progress, delay: 0.25) }
        .onChange(of: progress) { _, value in fill(to: value, delay: 0) }
        .onChange(of: reduceMotion) { _, _ in shown = progress }
        .accessibilityHidden(true)
    }

    private func width(in whole: CGFloat) -> CGFloat {
        let share = min(1, max(0, shown))
        guard share > 0 else { return 0 }
        return max(height, share * whole)
    }

    private func fill(to value: Double, delay: Double) {
        guard !reduceMotion else {
            shown = value
            return
        }
        withAnimation(.spring(response: 0.8, dampingFraction: 0.82).delay(delay)) {
            shown = value
        }
    }
}

// MARK: - A practice's mark

/// A practice's mark: an empty ring, or an emerald seal with its check. When
/// the mark is made the check springs in and one gold ring spreads from it;
/// under Reduce Motion the mark simply shows.
struct MyDayMarkCircle: View {
    let marked: Bool
    var size: CGFloat = 30

    @State private var ripples = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if ripples > 0 && !reduceMotion {
                MyDayRipple()
                    .id(ripples)
            }
            Circle()
                .fill(marked ? AnyShapeStyle(TodayGradients.markEmerald) : AnyShapeStyle(Color.clear))
            Circle()
                .strokeBorder(marked ? Color(hex: 0x34B98A).opacity(0.9) : TodayPalette.dotOff, lineWidth: 1.5)
            Image(systemName: "checkmark")
                .font(.system(size: size * 0.46, weight: .bold))
                .foregroundStyle(Color.white)
                .scaleEffect(marked ? 1 : 0.2)
                .opacity(marked ? 1 : 0)
        }
        .frame(width: size, height: size)
        .shadow(color: marked ? Color(hex: 0x34B98A).opacity(0.45) : Color.clear, radius: 5)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.55), value: marked)
        .onChange(of: marked) { _, isMarked in
            if isMarked { ripples += 1 }
        }
        .accessibilityHidden(true)
    }
}

/// One gold ring spreading out and fading, once.
private struct MyDayRipple: View {
    @State private var grown = false

    var body: some View {
        Circle()
            .stroke(TodayPalette.accent, lineWidth: 1.5)
            .scaleEffect(grown ? 2.1 : 1)
            .opacity(grown ? 0 : 0.8)
            .onAppear {
                withAnimation(.easeOut(duration: 0.7)) { grown = true }
            }
            .allowsHitTesting(false)
    }
}

// MARK: - Card

/// The head of a part of My Day: a glossy orb with the part's glyph, its
/// name, and what it counts at the trailing edge.
struct MyDayCardTitle<Trailing: View>: View {
    let titleKey: LocalizedStringKey
    let systemImage: String
    /// The orb turns gold: the part has something recorded today.
    var gold = false
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: DISpacing.sm) {
            TodayOrbIcon(systemImage: systemImage, gold: gold, diameter: 34)
            Text(titleKey)
                .diInterfaceFont(.title3, weight: .heavy)
                .foregroundStyle(DIColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: DISpacing.sm)
            trailing()
        }
    }
}

extension MyDayCardTitle where Trailing == EmptyView {
    init(titleKey: LocalizedStringKey, systemImage: String, gold: Bool = false) {
        self.init(titleKey: titleKey, systemImage: systemImage, gold: gold) { EmptyView() }
    }
}

/// A count at the head of a card ("3 of 7"), whose digits roll when it
/// changes.
struct MyDayCount: View {
    let text: Text
    /// What the digits follow.
    let value: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        text
            .diInterfaceFont(.footnote, weight: .bold)
            .monospacedDigit()
            .foregroundStyle(TodayPalette.goldText)
            .contentTransition(.numericText())
            .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: value)
            .lineLimit(1)
    }
}

private struct MyDayCard: ViewModifier {
    let finished: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        content
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .todayGlass(cornerRadius: 26)
            .overlay(
                shape
                    .stroke(TodayPalette.accent.opacity(finished ? 0.75 : 0), lineWidth: 1.2)
                    .allowsHitTesting(false)
            )
            .background {
                if finished {
                    shape
                        .fill(TodayPalette.cardGlow)
                        .diBreathingGlow(color: DIColor.goldGlow, maxRadius: 16)
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: finished)
    }
}

extension View {
    /// A part of My Day on the redesign's glass. A part finished for the day
    /// takes a gold edge and a slow gold light round it (a still glow under
    /// Reduce Motion).
    func myDayCard(finished: Bool = false) -> some View {
        modifier(MyDayCard(finished: finished))
    }
}

/// The line under a finished part: MashaAllah, in gold, with one slow band
/// of light passing over it (none under Reduce Motion).
struct MyDayDoneLine: View {
    let text: Text

    var body: some View {
        HStack(spacing: DISpacing.sm) {
            Image(systemName: "sparkles")
                .diInterfaceFont(.footnote, weight: .bold)
                .foregroundStyle(TodayPalette.accent)
                .accessibilityHidden(true)
            text
                .diInterfaceFont(.footnote, weight: .bold)
                .foregroundStyle(TodayPalette.goldText)
                .diGoldTextShimmer()
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

// MARK: - Small pieces of the calendars

/// A short dash under a day's number: how much of that day's list is marked.
struct MyDayShareDash: View {
    /// From 0 to 1.
    let share: Double
    /// On the chosen day's emerald.
    var onDark = false

    var body: some View {
        let width: CGFloat = 22
        ZStack(alignment: .leading) {
            Capsule()
                .fill(onDark ? Color.white.opacity(0.3) : TodayPalette.dotOff)
            Capsule()
                .fill(TodayGradients.brightGold)
                .frame(width: width * min(1, max(0, share)))
        }
        .frame(width: width, height: 4)
        .accessibilityHidden(true)
    }
}

/// A round arrow that turns a calendar's page: the month before, the month
/// after.
struct MyDayPageButton: View {
    let systemImage: String
    let label: LocalizedStringKey
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button {
            DIHaptics.soft()
            action()
        } label: {
            Image(systemName: systemImage)
                .diInterfaceFont(.subheadline, weight: .bold)
                .foregroundStyle(TodayPalette.emerald)
                .frame(width: 44, height: 44)
                .background(TodayPalette.chipFill, in: Circle())
                .overlay(Circle().stroke(TodayPalette.glassEdge, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(DIPressableStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(Text(label))
    }
}

/// The names of the weekdays over a month's grid.
struct MyDayWeekdayRow: View {
    let symbols: [String]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(symbols.enumerated()), id: \.offset) { _, symbol in
                // The day names of the view's own locale: words.
                Text(verbatim: symbol)
                    .diInterfaceFont(.caption2, weight: .semibold, wholeInkEvenWhenShrinking: true)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(DIColor.textMuted)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - A part arriving

/// A part of a page rises into place when the page opens (one part after
/// another), and again, softly, each time it is scrolled onto the screen.
/// Whether it rises is settled once, when the part is made: a part made
/// again for another day (My Day's day strip) comes in with its day instead.
private struct MyDayArrival: ViewModifier {
    let delay: Double
    @State private var rises: Bool
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(delay: Double, rises: Bool) {
        self.delay = delay
        _rises = State(initialValue: rises)
    }

    func body(content: Content) -> some View {
        // Read here: the transition's own closure cannot read the environment.
        let still = reduceMotion
        let standing = shown || !rises || still
        content
            .opacity(standing ? 1 : 0)
            .offset(y: standing ? 0 : 16)
            .onAppear {
                guard rises, !shown, !still else { return }
                // Long pages must not leave later parts unseen for long.
                let wait = delay.isFinite ? min(max(delay, 0), 0.4) : 0
                withAnimation(.spring(response: 0.55, dampingFraction: 0.85).delay(wait)) {
                    shown = true
                }
            }
            .scrollTransition(
                .animated(.spring(response: 0.5, dampingFraction: 0.86)).threshold(.visible(0.05))
            ) { part, phase in
                part
                    .opacity(still || phase.isIdentity ? 1 : 0)
                    .offset(y: still || phase.isIdentity ? 0 : phase.value * 22)
            }
    }
}

extension View {
    /// A part of My Day's pages arriving: with the page, in its turn, and
    /// whenever it comes onto the screen (from below when scrolling down,
    /// from above when scrolling back). `rises: false` leaves out the first
    /// of these. Under Reduce Motion it simply stands where it is.
    func myDayArrive(delay: Double = 0, rises: Bool = true) -> some View {
        modifier(MyDayArrival(delay: delay, rises: rises))
    }
}

// MARK: - A card's head and its round buttons

/// The head of a card on My Day: a glossy orb with the card's glyph, its name
/// and under the name what it counts (gold, its digits rolling) with, when
/// the card has one, a small info button saying what the card means; the
/// card's own round buttons (two at most) at the trailing edge. The name
/// keeps to one line: it comes first for the row's width and shrinks a
/// little rather than wrap. At the largest text sizes the name has the whole
/// row and the count and the buttons go on the line under it.
struct MyDayCardHeader<Trailing: View>: View {
    let titleKey: LocalizedStringKey
    let systemImage: String
    /// The orb turns gold: the part has something recorded on the day.
    var gold = false
    let subtitle: Text?
    /// What the subtitle's digits follow.
    var value = 0
    var subtitleIdentifier: String? = nil
    /// What the card means, behind the small info button beside the count.
    var info: MyDayCardInfo? = nil
    @ViewBuilder var trailing: () -> Trailing

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: DISpacing.xs) {
                HStack(alignment: .center, spacing: DISpacing.sm) {
                    orb
                    title
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(alignment: .center, spacing: 6) {
                    countLine
                    Spacer(minLength: DISpacing.xs)
                    HStack(spacing: 6) {
                        trailing()
                    }
                }
            }
        } else {
            HStack(alignment: .center, spacing: DISpacing.sm) {
                orb
                VStack(alignment: .leading, spacing: 1) {
                    title
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    countLine
                }
                .layoutPriority(1)
                Spacer(minLength: DISpacing.xs)
                HStack(spacing: 6) {
                    trailing()
                }
            }
        }
    }

    private var orb: some View {
        TodayOrbIcon(systemImage: systemImage, gold: gold, diameter: 38)
            .animation(.easeInOut(duration: 0.4), value: gold)
    }

    private var title: some View {
        Text(titleKey)
            .diInterfaceFont(.title3, weight: .heavy, wholeInkEvenWhenShrinking: true)
            .foregroundStyle(DIColor.textPrimary)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var countLine: some View {
        if subtitle != nil || info != nil {
            HStack(spacing: 6) {
                if let subtitle {
                    MyDayCount(text: subtitle, value: value)
                        .accessibilityIdentifier(subtitleIdentifier ?? "")
                }
                if let info {
                    MyDayInfoButton(identifier: info.identifier, action: info.open)
                }
            }
        }
    }
}

/// A card's info button: what it opens (the card's own sheet) and the
/// identifier the tests know it by.
struct MyDayCardInfo {
    let identifier: String
    let open: () -> Void
}

/// The small info button beside a card's count: what the card means, in a
/// sheet. Its glyph is small; the place a finger can touch is 44 points.
struct MyDayInfoButton: View {
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button {
            DIHaptics.soft()
            action()
        } label: {
            Image(systemName: "info.circle")
                .diInterfaceFont(.subheadline, weight: .semibold)
                .foregroundStyle(TodayPalette.emerald)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle().inset(by: -10))
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityLabel(Text("How it works"))
        .accessibilityIdentifier(identifier)
    }
}

/// The face of a card's round button: its glyph on the redesign's chip, 40
/// points across within a 44 point target.
struct MyDayRoundFace: View {
    let systemImage: String
    var gold = false

    var body: some View {
        Image(systemName: systemImage)
            .diInterfaceFont(.subheadline, weight: .bold)
            .foregroundStyle(gold ? TodayGradients.onGold : TodayPalette.emerald)
            .frame(width: 40, height: 40)
            .background(gold ? AnyShapeStyle(TodayGradients.gold) : AnyShapeStyle(TodayPalette.chipFill), in: Circle())
            .overlay(Circle().stroke(TodayPalette.glassEdge, lineWidth: 1))
            .frame(width: 44, height: 44)
            .contentShape(Circle())
    }
}

/// A card's round button that does something on the page itself.
struct MyDayRoundButton: View {
    let systemImage: String
    let label: LocalizedStringKey
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button {
            DIHaptics.soft()
            action()
        } label: {
            MyDayRoundFace(systemImage: systemImage)
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityLabel(Text(label))
        .accessibilityIdentifier(identifier)
    }
}

/// Under a day older than the 90 that can be changed (`MyDayReach`): why it
/// is shown and not changed.
struct MyDayLockedNote: View {
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "lock.fill")
                .font(.caption2.weight(.bold))
                .foregroundStyle(TodayPalette.goldText)
                .accessibilityHidden(true)
            Text("Only the last 90 days can be changed.")
                .diInterfaceFont(.caption)
                .foregroundStyle(DIColor.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("my-day-locked-note")
    }
}

// MARK: - The chosen day's capsule

/// The names the chosen day's capsule is matched by, so that it slides from
/// day to day: one name for the whole strip of days, and one for each week
/// of the prayer card (a day of another week comes in with its own week).
/// Under Reduce Motion every day has a name of its own, and nothing slides.
enum MyDayPillID {
    static func strip(dayKey: String, reduceMotion: Bool) -> String {
        reduceMotion ? "my-day-strip-pill-" + dayKey : "my-day-strip-pill"
    }

    static func week(dayKey: String, weekKey: String, reduceMotion: Bool) -> String {
        reduceMotion ? "my-day-week-pill-day-" + dayKey : "my-day-week-pill-" + weekKey
    }
}

extension View {
    /// The chosen day's capsule, matched by `id`; with no namespace it
    /// stands where it is.
    @ViewBuilder
    func myDayMatched(_ id: String, in namespace: Namespace.ID?) -> some View {
        if let namespace {
            matchedGeometryEffect(id: id, in: namespace)
        } else {
            self
        }
    }
}

// MARK: - From a card to its full page

extension View {
    /// The card a full page grows out of (iOS 18's zoom; before it, the
    /// usual push). Under Reduce Motion the system cross-fades instead.
    @ViewBuilder
    func myDayZoomSource(_ id: String, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) {
            matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
    }

    /// A full page that grows out of its card on My Day.
    @ViewBuilder
    func myDayZoomDestination(_ id: String, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) {
            navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            self
        }
    }
}
