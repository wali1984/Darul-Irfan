import SwiftUI

// The head of My Day (owner, 8 December 2026: "Dont like the My Day layout and
// how its designed. Please make it better"): the chosen day, Gregorian and
// Hijri, beside one ring of three bands, the day's practices, its prayers
// and its fast, with how much of the day is marked at its centre. A legend
// beside the ring names each band with its count; a tap on one brings its
// card up. The bands draw from nothing when the page opens and move with
// every mark; under Reduce Motion they stand at their values. Over the day,
// the name the person gave under More > Name, when they gave one (owner,
// 9 December 2026: "display it in Main card where the date and summary is").

/// The parts of My Day the head's legend leads to, in the page's order.
enum MyDayPart: String, Hashable {
    case practices
    case prayers
    case fasting
}

/// The three bands' colours, shared by the ring and its legend.
enum MyDayBand {
    /// Practices: the gold of the redesign.
    static let practices = LinearGradient(
        colors: [Color(hex: 0xFFF1C2), Color(hex: 0xE8BD5E)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    /// Prayers: a light emerald that reads on the hero's deep emerald.
    static let prayers = LinearGradient(
        colors: [Color(hex: 0xC4F7E1), Color(hex: 0x62D9AA)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    /// The fast: cream.
    static let fast = LinearGradient(
        colors: [Color.white, Color(hex: 0xFFE9C4)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )

    static let practicesDot = Color(hex: 0xF1CB6E)
    static let prayersDot = Color(hex: 0x7FE3BA)
    static let fastDot = Color(hex: 0xFFF1D8)
}

struct MyDayHero: View {
    let day: Date
    /// The name given under More > Name (`PersonalProfile`), shown as typed
    /// over the weekday; nil when none was given.
    var name: String? = nil
    /// The Hijri date in the app's language, with the person's own
    /// adjustment; empty when there is none to show.
    let hijriText: String
    let practicesDone: Int
    let practicesTotal: Int
    let prayed: Int
    let fast: FastKind?
    let onOpen: (MyDayPart) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.locale) private var locale

    private static let paleGold = Color(hex: 0xFFE9A8)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        layout {
            VStack(alignment: .leading, spacing: 16) {
                dateBlock
                legend
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ring
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                DIHeroBackground(cornerRadius: 30)
                // The redesign's octagram, turning slowly at the far corner.
                TodayTurningOctagram(size: 170, color: Color.white.opacity(0.12), lineWidth: 1.2, period: 120)
                    .offset(x: layoutDirection == .rightToLeft ? -52 : 52, y: -58)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .clipShape(shape)
            }
        }
    }

    // MARK: The day

    private var dateBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            // The person's name, as typed, on one line: it runs the way its
            // own letters read, and is read with the date as one header.
            if let shownName {
                Text(verbatim: shownName)
                    .diInterfaceFont(.headline, weight: .bold)
                    .foregroundStyle(Self.paleGold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .environment(\.layoutDirection, nameReadsRightToLeft(shownName) ? .rightToLeft : .leftToRight)
            }
            Text(day, format: .dateTime.weekday(.wide))
                .diInterfaceFont(.title, weight: .heavy)
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(day, format: .dateTime.day().month(.wide).year())
                .diInterfaceFont(.subheadline, weight: .semibold)
                .foregroundStyle(Color.white.opacity(0.88))
            if !hijriText.isEmpty {
                Text(verbatim: hijriText)
                    .diInterfaceFont(.subheadline, weight: .bold)
                    .foregroundStyle(Self.paleGold)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("my-day-hero-date")
    }

    /// The name to show: nil when none was given or only spaces were.
    private var shownName: String? {
        name.flatMap(PersonalProfile.cleanName)
    }

    /// With no letters in the name, the app's own language decides.
    private func nameReadsRightToLeft(_ text: String) -> Bool {
        ScriptDirection.isRightToLeft(text, fallbackLanguage: locale.language.languageCode?.identifier)
    }

    // MARK: The legend

    private var legend: some View {
        VStack(alignment: .leading, spacing: 2) {
            legendRow(
                label: "Practices",
                detail: practicesTotal > 0 ? Text("\(practicesDone) of \(practicesTotal)") : Text("Not marked"),
                dot: MyDayBand.practicesDot,
                value: practicesDone,
                part: .practices,
                identifier: "my-day-ring-practices"
            )
            legendRow(
                label: "Prayers",
                detail: Text("\(prayed) of \(Prayer.obligatory.count)"),
                dot: MyDayBand.prayersDot,
                value: prayed,
                part: .prayers,
                identifier: "my-day-ring-prayers"
            )
            legendRow(
                label: "Fast",
                detail: fast.map { Text(LocalizedStringKey($0.title)) } ?? Text("Not recorded"),
                dot: MyDayBand.fastDot,
                value: fast == nil ? 0 : 1,
                part: .fasting,
                identifier: "my-day-ring-fast"
            )
        }
    }

    private func legendRow(
        label: LocalizedStringKey,
        detail: Text,
        dot: Color,
        value: Int,
        part: MyDayPart,
        identifier: String
    ) -> some View {
        Button {
            DIHaptics.soft()
            onOpen(part)
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(dot)
                    .frame(width: 9, height: 9)
                    .shadow(color: dot.opacity(0.6), radius: 3)
                    .accessibilityHidden(true)
                Text(label)
                    .diInterfaceFont(.footnote, weight: .bold)
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 6)
                MyDayRollingText(text: detail, value: value)
                    .diInterfaceFont(.footnote, weight: .semibold)
                    .foregroundStyle(Self.paleGold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(minHeight: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(label))
        .accessibilityValue(detail)
        .accessibilityIdentifier(identifier)
    }

    // MARK: The ring

    private var ring: some View {
        let practiceShare = practicesTotal > 0 ? Double(practicesDone) / Double(practicesTotal) : 0
        let done = MyDayProgress.done(prayed: prayed, practicesDone: practicesDone)
        let total = MyDayProgress.total(practices: practicesTotal)
        return MyDayTripleRing(
            practices: practiceShare,
            prayers: Double(prayed) / Double(Prayer.obligatory.count),
            fast: fast == nil ? 0 : 1,
            lineWidth: 9,
            gap: 3
        ) {
            // Within the innermost band's opening, 70 points across: fixed
            // sizes (the legend beside the ring carries the same counts in
            // the reader's own text size), and a second line no wider than
            // the opening is where it sits, in either language.
            VStack(spacing: -2) {
                MyDayRollingText(text: Text(verbatim: "\(done)"), value: done)
                    .font(.system(size: 26, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.white)
                Text("out of \(total)")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Self.paleGold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(width: 50)
            }
        }
        .frame(width: 136, height: 136)
        .accessibilityHidden(true)
    }
}

/// Text whose digits roll when the value under it changes (not under Reduce
/// Motion).
struct MyDayRollingText: View {
    let text: Text
    let value: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        text
            .contentTransition(.numericText())
            .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: value)
    }
}

/// One ring of three bands, the outer the practices, then the prayers, the
/// fast innermost, each over its own faint track.
struct MyDayTripleRing<Center: View>: View {
    /// Each from 0 to 1.
    let practices: Double
    let prayers: Double
    let fast: Double
    var lineWidth: CGFloat = 10
    var gap: CGFloat = 4
    @ViewBuilder var center: () -> Center

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let step = lineWidth + gap
            ZStack {
                MyDayArc(progress: practices, lineWidth: lineWidth, fill: MyDayBand.practices, glowColor: MyDayBand.practicesDot, delay: 0.15)
                    .frame(width: side, height: side)
                MyDayArc(progress: prayers, lineWidth: lineWidth, fill: MyDayBand.prayers, glowColor: MyDayBand.prayersDot, delay: 0.3)
                    .frame(width: side - 2 * step, height: side - 2 * step)
                MyDayArc(progress: fast, lineWidth: lineWidth, fill: MyDayBand.fast, glowColor: MyDayBand.fastDot, delay: 0.45)
                    .frame(width: side - 4 * step, height: side - 4 * step)
                center()
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// One band of a ring: it draws from nothing when it appears and moves with
/// a spring whenever its share changes; a full band glows.
struct MyDayArc: View {
    /// From 0 to 1.
    let progress: Double
    var lineWidth: CGFloat = 10
    let fill: LinearGradient
    var glowColor: Color = DIColor.goldGlow
    var track: Color = Color.white.opacity(0.14)
    var delay: Double = 0.2

    @State private var shown: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .stroke(track, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(1, max(0, shown)))
                .stroke(fill, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: shown >= 1 ? glowColor.opacity(0.55) : Color.clear, radius: 4)
        }
        .padding(lineWidth / 2)
        .onAppear { draw(to: progress, after: delay) }
        .onChange(of: progress) { _, value in draw(to: value, after: 0) }
        .onChange(of: reduceMotion) { _, _ in shown = progress }
        .accessibilityHidden(true)
    }

    private func draw(to value: Double, after wait: Double) {
        guard !reduceMotion else {
            shown = value
            return
        }
        withAnimation(.spring(response: 0.9, dampingFraction: 0.8).delay(wait)) {
            shown = value
        }
    }
}
