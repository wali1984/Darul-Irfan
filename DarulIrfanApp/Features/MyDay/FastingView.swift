import SwiftUI

/// A private record of fasts - Ramadan, make-up and voluntary - with today's
/// suhoor and iftar times at the person's own place. Drawn as My Day is: the
/// redesign's glass, a month whose days take their fast's colour, and the
/// year's totals counting under it.
@MainActor
struct FastingView: View {
    let dependencies: AppDependencies
    let appState: AppState
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var store = MyDayStore.shared
    @State private var saveFailed = false
    @State private var month = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date())) ?? Date()
    @State private var choosingDay: Date?

    private var calendar: Calendar {
        var value = Calendar.current
        value.locale = locale
        return value
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DISpacing.md) {
                todayTimes
                    .diAppear()
                monthGrid
                    .myDayArrive(delay: 0.07)
                totals
                    .myDayArrive(delay: 0.14)
            }
            .padding(DISpacing.md)
            .diResponsiveWidth()
        }
        .background { TodayPageGlow() }
        .myDayReadState(store)
        .diScreenBackground()
        .alert("Could not save. Please try again.", isPresented: $saveFailed) {
            Button("OK", role: .cancel) { }
        }
        .tint(DIColor.actionForeground)
        .diPageHeading("Fasting record")
        .onAppear { store.loadIfNeeded() }
        .confirmationDialog(
            "Record a fast",
            isPresented: Binding(get: { choosingDay != nil }, set: { if !$0 { choosingDay = nil } }),
            titleVisibility: .visible
        ) {
            if let day = choosingDay {
                ForEach(FastKind.allCases) { kind in
                    Button(LocalizedStringKey(kind.title)) {
                        saveFailed = !store.setFast(kind, on: day)
                        DIHaptics.light()
                    }
                }
                if store.fast(on: day) != nil {
                    Button("Clear this day", role: .destructive) { saveFailed = !store.setFast(nil, on: day) }
                }
            }
        }
    }

    // MARK: Today

    @ViewBuilder
    private var todayTimes: some View {
        if let schedule = MyDayPrayerTimes.schedule(on: Date(), dependencies: dependencies, appState: appState),
           let fajr = schedule.time(for: .fajr),
           let maghrib = schedule.time(for: .maghrib) {
            let style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: schedule.location.timeZone)
            VStack(alignment: .leading, spacing: 12) {
                MyDayCardTitle(titleKey: "Today", systemImage: "sun.horizon")
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Suhoor ends")
                            .diInterfaceFont(.caption)
                            .foregroundStyle(DIColor.textMuted)
                        Text(verbatim: fajr.formatted(style))
                            .diInterfaceFont(.title3, weight: .heavy)
                            .monospacedDigit()
                            .foregroundStyle(DIColor.textPrimary)
                            .accessibilityIdentifier("fasting-suhoor")
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Iftar")
                            .diInterfaceFont(.caption)
                            .foregroundStyle(DIColor.textMuted)
                        Text(verbatim: maghrib.formatted(style))
                            .diInterfaceFont(.title3, weight: .heavy)
                            .monospacedDigit()
                            .foregroundStyle(DIColor.textPrimary)
                            .accessibilityIdentifier("fasting-iftar")
                    }
                }
                // The fasting day as a bar, from suhoor's end to iftar.
                TimelineView(.periodic(from: Date(), by: 60)) { context in
                    MyDayProgressBar(progress: FastingDay.share(at: context.date, suhoorEnds: fajr, iftar: maghrib))
                }
                Text("Suhoor ends at Fajr and iftar is at Maghrib, from your prayer settings.")
                    .diInterfaceFont(.caption)
                    .foregroundStyle(DIColor.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .myDayCard(finished: store.fast(on: Date()) != nil)
        }
    }

    // MARK: Month

    private var monthGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: DISpacing.sm) {
                Text(month, format: .dateTime.month(.wide).year())
                    .diInterfaceFont(.title3, weight: .heavy)
                    .foregroundStyle(DIColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: DISpacing.sm)
                MyDayPageButton(systemImage: "chevron.backward", label: "Previous month") { shiftMonth(-1) }
                MyDayPageButton(systemImage: "chevron.forward", label: "Next month") { shiftMonth(1) }
            }
            MyDayWeekdayRow(symbols: weekdaySymbols)
            let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
            // A new identity for each month, so its days rise in afresh.
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                    if let day {
                        dayCell(day)
                    } else {
                        Color.clear.frame(height: 46)
                    }
                }
            }
            .diAppear()
            .id(month)
            Text("Tap a day to record or clear a fast.")
                .diInterfaceFont(.caption)
                .foregroundStyle(DIColor.textMuted)
        }
        .myDayCard()
    }

    private var weekdaySymbols: [String] {
        let symbols = calendar.shortWeekdaySymbols
        guard symbols.count == 7 else { return symbols }
        return (0..<7).map { symbols[($0 + calendar.firstWeekday - 1) % 7] }
    }

    private func dayCell(_ day: Date) -> some View {
        let kind = store.fast(on: day)
        let isToday = calendar.isDateInToday(day)
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return Button {
            DIHaptics.soft()
            choosingDay = day
        } label: {
            Text(verbatim: "\(calendar.component(.day, from: day))")
                .font(.subheadline.weight(isToday ? .heavy : .semibold).monospacedDigit())
                .foregroundStyle(FastKindStyle.ink(kind))
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(FastKindStyle.fill(kind), in: shape)
                .overlay(shape.strokeBorder(isToday ? TodayPalette.accent : Color.clear, lineWidth: 1.5))
                .contentShape(shape)
        }
        .buttonStyle(DIPressableStyle())
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.7), value: kind)
        .accessibilityLabel(Text(day, format: .dateTime.day().month(.wide)))
        .accessibilityValue(kind.map { Text(LocalizedStringKey($0.title)) } ?? Text("No fast recorded"))
    }

    private var cells: [Date?] {
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let firstWeekday = calendar.component(.weekday, from: month)
        let leading = (firstWeekday - calendar.firstWeekday + 7) % 7
        let days = range.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: month) }
        return Array(repeating: nil, count: leading) + days.map { Optional($0) }
    }

    private func shiftMonth(_ delta: Int) {
        if let next = calendar.date(byAdding: .month, value: delta, to: month) { month = next }
    }

    // MARK: Totals

    private var totals: some View {
        VStack(alignment: .leading, spacing: 12) {
            MyDayCardTitle(titleKey: "This year", systemImage: "chart.bar")
            ForEach(FastKind.allCases) { kind in
                let count = store.fastCount(inYearOf: month, kind: kind)
                HStack(spacing: DISpacing.sm) {
                    Circle()
                        .fill(FastKindStyle.dot(kind))
                        .frame(width: 10, height: 10)
                        .accessibilityHidden(true)
                    Text(LocalizedStringKey(kind.title))
                        .foregroundStyle(DIColor.textPrimary)
                    Spacer()
                    Text(verbatim: "\(count)")
                        .monospacedDigit()
                        .foregroundStyle(TodayPalette.goldText)
                        .contentTransition(.numericText())
                        .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: count)
                }
                .diInterfaceFont(.subheadline)
                .accessibilityElement(children: .combine)
            }
            Text("This record is private and stays on this phone.")
                .diInterfaceFont(.caption)
                .foregroundStyle(DIColor.textMuted)
        }
        .myDayCard()
    }
}
