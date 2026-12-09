import SwiftUI

/// A private record of fasts - Ramadan, make-up and voluntary - with today's
/// suhoor and iftar times at the person's own place. Drawn as My Day is: the
/// redesign's glass, a month whose days take their fast's colour (weeks from
/// Saturday to Friday, as every calendar of My Day), and the year's totals
/// counting under it. A fast can be recorded or cleared for today and the 89
/// days before it; an older day is shown as it stands (`MyDayReach`).
@MainActor
struct FastingView: View {
    let dependencies: AppDependencies
    let appState: AppState
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var store = MyDayStore.shared
    @State private var saveFailed = false
    @State private var month = MyDayCalendar.monthStart(of: Date(), calendar: MyDayCalendar.calendar())
    @State private var choosingDay: Date?
    /// A day older than the reach was tapped.
    @State private var showsLocked = false

    /// Gregorian, Saturday first, in the phone's time zone.
    private var calendar: Calendar {
        MyDayCalendar.calendar(locale: locale)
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
        .alert("Only the last 90 days can be changed.", isPresented: $showsLocked) {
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

    private var isThisMonth: Bool {
        calendar.isDate(month, equalTo: Date(), toGranularity: .month)
    }

    /// Whether the month shown holds a day older than the reach.
    private var monthHasLockedDays: Bool {
        MyDayCalendar.cells(inMonth: month, calendar: calendar).contains { cell in
            guard let cell else { return false }
            return calendar.startOfDay(for: cell) < MyDayReach.firstEditableDay(today: Date(), calendar: calendar)
        }
    }

    private var monthGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: DISpacing.sm) {
                Text(month, format: .dateTime.month(.wide).year())
                    .diInterfaceFont(.title3, weight: .heavy)
                    .foregroundStyle(DIColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: DISpacing.sm)
                MyDayPageButton(systemImage: "chevron.backward", label: "Previous month") { shiftMonth(-1) }
                    .accessibilityIdentifier("fasting-previous")
                MyDayPageButton(systemImage: "chevron.forward", label: "Next month", enabled: !isThisMonth) { shiftMonth(1) }
                    .accessibilityIdentifier("fasting-next")
            }
            MyDayWeekdayRow(symbols: MyDayCalendar.weekdaySymbols(calendar: calendar))
            let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
            // A new identity for each month, so its days rise in afresh.
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(Array(MyDayCalendar.cells(inMonth: month, calendar: calendar).enumerated()), id: \.offset) { _, day in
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
            if monthHasLockedDays {
                MyDayLockedNote()
            }
        }
        .myDayCard()
    }

    private func dayCell(_ day: Date) -> some View {
        let kind = store.fast(on: day)
        let isToday = calendar.isDateInToday(day)
        let isAhead = calendar.startOfDay(for: day) > calendar.startOfDay(for: Date())
        let editable = MyDayReach.isEditable(day, today: Date(), calendar: calendar)
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return Button {
            DIHaptics.soft()
            if editable {
                choosingDay = day
            } else {
                showsLocked = true
            }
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
        .disabled(isAhead)
        .opacity(isAhead ? 0.35 : (editable ? 1 : 0.6))
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.7), value: kind)
        .accessibilityLabel(Text(day, format: .dateTime.day().month(.wide)))
        .accessibilityValue(kind.map { Text(LocalizedStringKey($0.title)) } ?? Text("No fast recorded"))
        .accessibilityIdentifier("fasting-day-" + DayKey.make(from: day))
    }

    /// Another month, never one after this.
    private func shiftMonth(_ delta: Int) {
        guard let next = calendar.date(byAdding: .month, value: delta, to: month), next <= Date() else { return }
        month = next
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
