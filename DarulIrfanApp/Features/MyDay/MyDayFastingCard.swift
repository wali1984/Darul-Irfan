import SwiftUI

// The Fasting record on My Day: the chosen day's fast as one choice of four
// (none, Ramadan, qada, voluntary), on today the day's suhoor and iftar at
// the person's own place, the year's count, and the way to the whole record
// (`FastingView`). The record is the same one, in My Day's own file
// (`MyDayStore`).

/// How the three kinds of fast are drawn, here and in the whole record.
enum FastKindStyle {
    /// A day's fill in the month, and the chosen chip.
    static func fill(_ kind: FastKind?) -> AnyShapeStyle {
        switch kind {
        case .ramadan: return AnyShapeStyle(TodayGradients.emerald)
        case .qada: return AnyShapeStyle(TodayGradients.gold)
        case .voluntary: return AnyShapeStyle(TodayPalette.emerald.opacity(0.24))
        case nil: return AnyShapeStyle(TodayPalette.chipFill)
        }
    }

    /// What is written on that fill.
    static func ink(_ kind: FastKind?) -> Color {
        switch kind {
        case .ramadan: return Color.white
        case .qada: return TodayGradients.onGold
        case .voluntary, nil: return DIColor.textPrimary
        }
    }

    /// The kind's dot beside its name.
    static func dot(_ kind: FastKind) -> Color {
        switch kind {
        case .ramadan: return TodayPalette.emerald
        case .qada: return TodayPalette.accent
        case .voluntary: return TodayPalette.emerald.opacity(0.45)
        }
    }
}

/// The share of the fasting day gone by: nothing before suhoor ends, all of
/// it from iftar on.
enum FastingDay {
    static func share(at now: Date, suhoorEnds: Date, iftar: Date) -> Double {
        let length = iftar.timeIntervalSince(suhoorEnds)
        guard length > 0 else { return 0 }
        return min(1, max(0, now.timeIntervalSince(suhoorEnds) / length))
    }
}

@MainActor
struct MyDayFastingCard: View {
    let store: MyDayStore
    let day: Date
    let isToday: Bool
    let editable: Bool
    let dependencies: AppDependencies
    let appState: AppState
    let zoom: Namespace.ID
    let onSaveFailed: () -> Void

    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let kind = store.fast(on: day)
        VStack(alignment: .leading, spacing: 14) {
            MyDayCardHeader(
                titleKey: "Fasting record",
                systemImage: "moon.haze",
                gold: kind != nil,
                subtitle: kind.map { Text(LocalizedStringKey($0.title)) }
                    ?? Text("Not recorded").foregroundStyle(DIColor.textMuted),
                value: kind == nil ? 0 : 1,
                subtitleIdentifier: "my-day-fast-today"
            ) {
                NavigationLink {
                    FastingView(dependencies: dependencies, appState: appState)
                        .myDayZoomDestination("fasting", in: zoom)
                } label: {
                    MyDayRoundFace(systemImage: "calendar")
                }
                .buttonStyle(DIPressableStyle())
                .accessibilityLabel(Text("The whole record"))
                .accessibilityIdentifier("my-day-fasting")
            }
            MyDayFastChoice(chosen: kind, enabled: editable) { record($0) }
            if isToday {
                times(fasting: kind != nil)
            }
            yearRow
        }
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.85), value: kind)
        .myDayCard(finished: kind != nil)
        .myDayZoomSource("fasting", in: zoom)
    }

    // MARK: Suhoor and iftar

    /// Today's suhoor and iftar at the person's place, as the whole record
    /// shows them; while fasting, the day gone by as a bar between them.
    @ViewBuilder
    private func times(fasting: Bool) -> some View {
        if let schedule = MyDayPrayerTimes.schedule(on: Date(), dependencies: dependencies, appState: appState),
           let fajr = schedule.time(for: .fajr),
           let maghrib = schedule.time(for: .maghrib) {
            let style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: schedule.location.timeZone)
            VStack(spacing: 10) {
                HStack(alignment: .top, spacing: DISpacing.sm) {
                    time("Suhoor ends", value: fajr.formatted(style), systemImage: "sunrise", identifier: "my-day-suhoor")
                    time("Iftar", value: maghrib.formatted(style), systemImage: "sunset", identifier: "my-day-iftar")
                }
                if fasting {
                    // The fasting day as a bar, from suhoor's end to iftar.
                    TimelineView(.periodic(from: Date(), by: 60)) { context in
                        MyDayProgressBar(
                            progress: FastingDay.share(at: context.date, suhoorEnds: fajr, iftar: maghrib)
                        )
                    }
                    .transition(.opacity)
                }
            }
        }
    }

    private func time(_ label: LocalizedStringKey, value: String, systemImage: String, identifier: String) -> some View {
        HStack(spacing: DISpacing.sm) {
            Image(systemName: systemImage)
                .diInterfaceFont(.subheadline, weight: .bold)
                .foregroundStyle(TodayPalette.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .diInterfaceFont(.caption, wholeInkEvenWhenShrinking: true)
                    .foregroundStyle(DIColor.textMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(verbatim: value)
                    .diInterfaceFont(.headline, weight: .heavy)
                    .monospacedDigit()
                    .foregroundStyle(DIColor.textPrimary)
                    .accessibilityIdentifier(identifier)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TodayPalette.chipFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func record(_ kind: FastKind?) {
        guard editable else { return }
        guard store.setFast(kind, on: day) else {
            onSaveFailed()
            return
        }
        if kind == nil {
            DIHaptics.light()
        } else {
            DIHaptics.success()
        }
    }

    // MARK: The year

    private var yearRow: some View {
        let count = store.fastCount(inYearOf: day)
        return HStack(spacing: DISpacing.sm) {
            Text("This year")
                .diInterfaceFont(.subheadline)
                .foregroundStyle(DIColor.textMuted)
            Spacer(minLength: DISpacing.sm)
            MyDayCount(text: count == 1 ? Text("\(count) day") : Text("\(count) days"), value: count)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("my-day-fast-year")
    }
}

/// A day's fast as one choice of four: none, Ramadan, qada, voluntary. The
/// chosen one sits on its kind's colour, which slides from choice to choice
/// with a spring (it simply moves under Reduce Motion). At the largest text
/// sizes the four stand one under another.
struct MyDayFastChoice: View {
    let chosen: FastKind?
    let enabled: Bool
    let onChoose: (FastKind?) -> Void

    @Namespace private var slider
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let options: [FastKind?] = [nil, .ramadan, .qada, .voluntary]

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 4))
            : AnyLayout(HStackLayout(spacing: 4))
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        layout {
            ForEach(Self.options, id: \.self) { option in
                segment(option)
            }
        }
        .padding(4)
        .background(TodayPalette.chipFill, in: shape)
        .overlay(shape.stroke(TodayPalette.tileEdge, lineWidth: 1))
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.78), value: chosen)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Fast"))
    }

    private func segment(_ option: FastKind?) -> some View {
        let on = option == chosen
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            guard !on else { return }
            onChoose(option)
        } label: {
            title(option)
                .diInterfaceFont(.footnote, weight: .bold, wholeInkEvenWhenShrinking: true)
                .foregroundStyle(on ? ink(option) : DIColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background {
                    if on {
                        shape
                            .fill(fill(option))
                            .overlay(shape.strokeBorder(option == nil ? TodayPalette.emerald.opacity(0.6) : Color.clear, lineWidth: 1.5))
                            .shadow(color: option == nil ? Color.clear : Color(hex: 0x0B7250).opacity(0.25), radius: 5, y: 3)
                            .matchedGeometryEffect(id: "my-day-fast-choice", in: slider)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(DIPressableStyle())
        .disabled(!enabled)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("my-day-fast-" + (option?.rawValue ?? "none"))
    }

    private func title(_ option: FastKind?) -> Text {
        switch option {
        case nil: return Text("None")
        case .ramadan: return Text("Ramadan")
        case .qada: return Text("Qaza")
        case .voluntary: return Text("Voluntary")
        }
    }

    private func fill(_ option: FastKind?) -> AnyShapeStyle {
        option == nil ? AnyShapeStyle(TodayPalette.glassFill) : FastKindStyle.fill(option)
    }

    private func ink(_ option: FastKind?) -> Color {
        option == nil ? TodayPalette.emerald : FastKindStyle.ink(option)
    }
}
