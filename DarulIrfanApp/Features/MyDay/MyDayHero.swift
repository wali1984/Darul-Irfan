import SwiftUI

// The head of My Day: the day and its date, and three gold rings for what
// the page holds under it (the day's practices, its five prayers, its fast).
// The rings fill as the day is marked and their numbers count; a tap on one
// brings its part of the page up. The emerald, the drifting light and the
// turning octagram are the redesign's own hero; all of it is still under
// Reduce Motion.

/// The parts of My Day the head's rings lead to, in the page's order.
enum MyDayPart: String, Hashable {
    case practices
    case prayers
    case fasting
}

struct MyDayHero: View {
    let today: Date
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let paleGold = Color(hex: 0xFFE9A8)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        VStack(alignment: .leading, spacing: 18) {
            dateBlock
            rings
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                DIHeroBackground(cornerRadius: 30)
                // The redesign's octagram, turning slowly at the far corner.
                TodayTurningOctagram(size: 150, color: Color.white.opacity(0.14), lineWidth: 1.2, period: 120)
                    .offset(x: layoutDirection == .rightToLeft ? -42 : 42, y: -46)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .clipShape(shape)
            }
        }
    }

    // MARK: The day

    private var dateBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(today, format: .dateTime.weekday(.wide))
                .diInterfaceFont(.title, weight: .heavy)
                .foregroundStyle(Color.white)
            Text(today, format: .dateTime.day().month(.wide).year())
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
    }

    // MARK: The three rings

    private var rings: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 14))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        return layout {
            practicesRing
            prayersRing
            fastRing
        }
    }

    private var practicesRing: some View {
        let share = practicesTotal > 0 ? Double(practicesDone) / Double(practicesTotal) : 0
        return MyDayHeroRing(
            label: "Practices",
            detail: practicesTotal > 0 ? Text("\(practicesDone) of \(practicesTotal)") : Text("Not marked"),
            progress: share,
            identifier: "my-day-ring-practices",
            action: { onOpen(.practices) },
            center: { number(practicesDone) }
        )
    }

    private var prayersRing: some View {
        let total = Prayer.obligatory.count
        return MyDayHeroRing(
            label: "Prayers",
            detail: Text("\(prayed) of \(total)"),
            progress: Double(prayed) / Double(total),
            identifier: "my-day-ring-prayers",
            action: { onOpen(.prayers) },
            center: { number(prayed) }
        )
    }

    private var fastRing: some View {
        MyDayHeroRing(
            label: "Fast",
            detail: fast.map { Text(LocalizedStringKey($0.title)) } ?? Text("Not recorded"),
            progress: fast == nil ? 0 : 1,
            identifier: "my-day-ring-fast",
            action: { onOpen(.fasting) },
            center: {
                Image(systemName: fast == nil ? "moon.haze" : "moon.haze.fill")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(fast == nil ? Color.white.opacity(0.85) : Self.paleGold)
            }
        )
    }

    /// A ring's count. Its size is the ring's, not the text size's: the same
    /// count is written under the ring, where it grows with the text.
    private func number(_ value: Int) -> some View {
        Text(verbatim: "\(value)")
            .font(.system(size: 24, weight: .heavy, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(Color.white)
            .contentTransition(.numericText())
            .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: value)
    }
}

/// One ring of the head with its name and its count under it. A tap brings
/// that part of the page up.
private struct MyDayHeroRing<Center: View>: View {
    let label: LocalizedStringKey
    let detail: Text
    /// From 0 to 1.
    let progress: Double
    let identifier: String
    let action: () -> Void
    @ViewBuilder var center: () -> Center

    var body: some View {
        Button {
            DIHaptics.soft()
            action()
        } label: {
            VStack(spacing: 5) {
                MyDayRing(progress: progress, lineWidth: 6, glows: progress >= 1, center: center)
                    .frame(width: 68, height: 68)
                Text(label)
                    .diInterfaceFont(.caption, weight: .bold)
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                detail
                    .diInterfaceFont(.caption2, weight: .semibold)
                    .monospacedDigit()
                    .foregroundStyle(Color(hex: 0xFFE9A8))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityLabel(Text(label))
        .accessibilityValue(detail)
        .accessibilityIdentifier(identifier)
    }
}
