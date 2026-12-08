import SwiftUI

// The Fasting record on My Day: today's fast recorded or cleared by one tap,
// the day's suhoor and iftar at the person's own place, the year's count,
// and the way to the whole record (`FastingView`). The record is the same
// one, in My Day's own file (`MyDayStore`).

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
    let today: Date
    let dependencies: AppDependencies
    let appState: AppState
    let zoom: Namespace.ID
    let onSaveFailed: () -> Void

    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let kind = store.fast(on: today)
        VStack(alignment: .leading, spacing: 14) {
            MyDayCardTitle(titleKey: "Fasting record", systemImage: "moon.haze", gold: kind != nil) {
                Group {
                    if let kind {
                        Text(LocalizedStringKey(kind.title))
                    } else {
                        Text("Not recorded")
                    }
                }
                .diInterfaceFont(.footnote, weight: .bold)
                .foregroundStyle(kind == nil ? DIColor.textMuted : TodayPalette.goldText)
                .lineLimit(1)
                .accessibilityIdentifier("my-day-fast-today")
            }
            times(fasting: kind != nil)
            kinds(chosen: kind)
            Text("Tap a fast to record it for today. Tap it again to clear it.")
                .diInterfaceFont(.caption)
                .foregroundStyle(DIColor.textMuted)
                .fixedSize(horizontal: false, vertical: true)
            yearRow
            NavigationLink {
                FastingView(dependencies: dependencies, appState: appState)
                    .myDayZoomDestination("fasting", in: zoom)
            } label: {
                MyDayLinkLabel(titleKey: "The whole record")
            }
            .buttonStyle(DIPressableStyle())
            .accessibilityIdentifier("my-day-fasting")
        }
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.85), value: kind)
        .myDayCard(finished: kind != nil)
        .myDayZoomSource("fasting", in: zoom)
    }

    // MARK: Suhoor and iftar

    /// The day's suhoor and iftar at the person's place, as the whole record
    /// shows them.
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
                    .diInterfaceFont(.caption)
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
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TodayPalette.chipFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    // MARK: Today's fast

    private func kinds(chosen: FastKind?) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 6))
            : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            ForEach(FastKind.allCases) { kind in
                chip(kind, on: kind == chosen)
            }
        }
    }

    private func chip(_ kind: FastKind, on: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            record(on ? nil : kind)
        } label: {
            HStack(spacing: 5) {
                if on {
                    Image(systemName: "checkmark")
                        .font(.caption2.weight(.heavy))
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityHidden(true)
                }
                Text(LocalizedStringKey(kind.title))
                    .diInterfaceFont(.footnote, weight: .bold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }
            .foregroundStyle(on ? FastKindStyle.ink(kind) : DIColor.textPrimary)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(on ? FastKindStyle.fill(kind) : FastKindStyle.fill(nil), in: shape)
            .overlay(shape.stroke(on ? TodayPalette.emerald : TodayPalette.tileEdge, lineWidth: on ? 1.5 : 1))
            .contentShape(shape)
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("my-day-fast-" + kind.rawValue)
    }

    private func record(_ kind: FastKind?) {
        guard store.setFast(kind, on: today) else {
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
        let count = store.fastCount(inYearOf: today)
        return HStack(spacing: DISpacing.sm) {
            Text("This year")
                .diInterfaceFont(.subheadline)
                .foregroundStyle(DIColor.textPrimary)
            Spacer(minLength: DISpacing.sm)
            MyDayCount(text: count == 1 ? Text("\(count) day") : Text("\(count) days"), value: count)
        }
        .accessibilityElement(children: .combine)
    }
}
