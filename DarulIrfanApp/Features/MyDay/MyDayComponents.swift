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

/// The foot of a card: the way to the part's full page (a chevron), or
/// something the card opens over itself (its own glyph).
struct MyDayLinkLabel: View {
    let titleKey: LocalizedStringKey
    var systemImage = "chevron.forward"

    var body: some View {
        HStack(spacing: DISpacing.sm) {
            Text(titleKey)
                .diInterfaceFont(.subheadline, weight: .bold)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: systemImage)
                .diInterfaceFont(.caption, weight: .bold)
                .accessibilityHidden(true)
        }
        .foregroundStyle(TodayPalette.emerald)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .padding(.top, DISpacing.xs)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(TodayPalette.rowEdge)
                .frame(height: 1)
        }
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
                Text(verbatim: symbol)
                    .diInterfaceFont(.caption2, weight: .semibold)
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
private struct MyDayArrival: ViewModifier {
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        // Read here: the transition's own closure cannot read the environment.
        let still = reduceMotion
        content
            .diAppear(delay: delay)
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
    /// from above when scrolling back). Under Reduce Motion it simply stands
    /// where it is.
    func myDayArrive(delay: Double = 0) -> some View {
        modifier(MyDayArrival(delay: delay))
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
