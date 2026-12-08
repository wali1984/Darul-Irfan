import SwiftUI

// The prayer tracker on My Day: today's five prayers, the last seven days
// and the streak on the page itself, and the whole year one tap away
// (`PrayerYearTrackerView`). The marks, their four colours and their order
// are the Prayer page's own (`PrayerTrackerStyle`, `PrayerTrackerCalendar`).

// MARK: - Shared pieces

/// One prayer of a day: its mark's badge over its name. A tap moves the mark
/// on (not marked, prayed, in congregation, qaza) and the badge springs; a
/// prayer whose time has not begun is dimmed and cannot be marked yet.
struct PrayerMarkTile: View {
    let model: MyDayPrayerModel
    let prayer: Prayer
    let day: Date
    var identifierPrefix = "my-day-prayer-"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let mark = model.completion(for: prayer, on: day)
        let open = model.isLoaded(day) && model.canMark(prayer, on: day)
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let phases: [CGFloat] = reduceMotion ? [1] : [1, 1.22, 1]
        Button {
            DIHaptics.soft()
            Task { await model.cycle(prayer, on: day) }
        } label: {
            VStack(spacing: 7) {
                PrayerMarkBadge(mark: mark, surface: .glass, size: 32)
                    .phaseAnimator(phases, trigger: mark) { badge, scale in
                        badge.scaleEffect(scale)
                    } animation: { _ in
                        .spring(response: 0.26, dampingFraction: 0.55)
                    }
                Text(LocalizedStringKey(prayer.englishName))
                    .diInterfaceFont(.caption, weight: .bold)
                    .foregroundStyle(DIColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 12)
            .padding(.bottom, 10)
            .background(mark == .unmarked ? TodayPalette.chipFill.opacity(0) : TodayPalette.chipFill, in: shape)
            .overlay(shape.stroke(TodayPalette.tileEdge, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(DIPressableStyle())
        .disabled(!open)
        .opacity(open ? 1 : 0.45)
        .accessibilityLabel(PrayerMarkText.accessibilityLabel(prayer: prayer, completion: mark))
        .accessibilityHint(open ? Text("Double tap to change how this prayer is marked.") : Text("Its time has not begun."))
        .accessibilityIdentifier(identifierPrefix + prayer.rawValue)
    }
}

/// The five tiles of a day, in a row, or one under another at the largest
/// text sizes.
struct PrayerDayTiles: View {
    let model: MyDayPrayerModel
    let day: Date
    var identifierPrefix = "my-day-prayer-"

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 6))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 6))
        layout {
            ForEach(Prayer.obligatory) { prayer in
                PrayerMarkTile(model: model, prayer: prayer, day: day, identifierPrefix: identifierPrefix)
            }
        }
    }
}

/// The four marks named, as on the Prayer page.
struct PrayerMarksLegend: View {
    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 14) {
                item(.prayed, label: Text("Prayed"))
                item(.jamaat, label: Text("In congregation"))
            }
            HStack(spacing: 14) {
                item(.qaza, label: Text("Qaza, to make up"))
                item(.unmarked, label: Text("Not marked"))
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func item(_ mark: PrayerCompletion, label: Text) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(mark == .unmarked ? Color.clear : PrayerMarkStyle.dot(mark))
                .overlay(Circle().strokeBorder(PrayerMarkStyle.edge(mark, on: .glass), lineWidth: 1.5))
                .frame(width: 9, height: 9)
                .accessibilityHidden(true)
            label
                .diInterfaceFont(.caption2, weight: .semibold)
                .foregroundStyle(DIColor.textMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

/// A day as a column: its name over five dots, Fajr at the top. A tap shows
/// that day's five prayers above, to be marked.
private struct PrayerDayColumn: View {
    let model: MyDayPrayerModel
    let day: Date
    let isToday: Bool
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button {
            DIHaptics.soft()
            action()
        } label: {
            VStack(spacing: 5) {
                Group {
                    if isToday {
                        Text("Today")
                    } else {
                        Text(day, format: .dateTime.weekday(.abbreviated))
                    }
                }
                .diInterfaceFont(.caption2, weight: .bold)
                .foregroundStyle(nameInk)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                ForEach(Prayer.obligatory) { prayer in
                    Circle()
                        .fill(dot(model.completion(for: prayer, on: day)))
                        .frame(width: 8, height: 8)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.vertical, 9)
            .background(selected ? AnyShapeStyle(TodayGradients.emerald) : AnyShapeStyle(TodayPalette.chipFill), in: shape)
            .overlay(shape.stroke(isToday && !selected ? TodayPalette.accent : Color.clear, lineWidth: 1.5))
            .contentShape(shape)
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityLabel(Text(day, format: .dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityValue(Text("\(model.prayedCount(on: day)) of 5 prayed"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var nameInk: Color {
        if selected { return Color.white }
        return isToday ? TodayPalette.goldText : DIColor.textMuted
    }

    /// On the chosen day's emerald an empty dot is a pale one.
    private func dot(_ mark: PrayerCompletion) -> Color {
        if selected && mark == .unmarked {
            return Color.white.opacity(0.35)
        }
        return PrayerMarkStyle.dot(mark)
    }
}

/// A streak as a number of days over its name.
private struct PrayerStreakTile: View {
    let days: Int
    let label: LocalizedStringKey

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 2) {
            Group {
                if days == 1 {
                    Text("\(days) day")
                } else {
                    Text("\(days) days")
                }
            }
            .diInterfaceFont(.headline, weight: .heavy)
            .monospacedDigit()
            .foregroundStyle(TodayPalette.emerald)
            .contentTransition(.numericText())
            .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: days)
            Text(label)
                .diInterfaceFont(.caption)
                .foregroundStyle(DIColor.textMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(TodayPalette.chipFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// The current and the best streak, side by side.
struct PrayerStreakRow: View {
    let summary: PrayerStreakSummary

    var body: some View {
        HStack(spacing: DISpacing.sm) {
            PrayerStreakTile(days: summary.currentStreakDays, label: "Current streak")
            PrayerStreakTile(days: summary.bestStreakDays, label: "Best streak")
        }
    }
}

// MARK: - On My Day

/// The prayer tracker on My Day: the five prayers of today, or of one of the
/// last seven days chosen from the row under them.
@MainActor
struct MyDayPrayerCard: View {
    let model: MyDayPrayerModel
    let today: Date
    let zoom: Namespace.ID

    /// A day chosen from the last seven; nil is today.
    @State private var chosenDay: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var day: Date { chosenDay ?? today }

    var body: some View {
        let prayed = model.prayedCount(on: day)
        // The gold light is for today's five, whichever day is shown.
        let complete = model.prayedCount(on: today) == Prayer.obligatory.count
        VStack(alignment: .leading, spacing: 14) {
            MyDayCardTitle(titleKey: "Prayer Tracker", systemImage: "sun.max") {
                MyDayCount(text: Text("\(prayed) of 5 prayed"), value: prayed)
                    .accessibilityIdentifier("my-day-prayer-count")
            }
            if chosenDay != nil {
                Text(day, format: .dateTime.weekday(.wide).day().month(.wide))
                    .diInterfaceFont(.subheadline, weight: .bold)
                    .foregroundStyle(TodayPalette.goldText)
                    .accessibilityAddTraits(.isHeader)
            }
            // A new identity for each day, so its prayers rise in afresh and
            // no mark springs as if it had just been made.
            PrayerDayTiles(model: model, day: day)
                .diAppear()
                .id(model.dayKey(day))
            if complete && chosenDay == nil {
                MyDayDoneLine(text: Text("MashaAllah — a full day of prayer. Keep going gently."))
            }
            recentDays
            if let summary = model.summary {
                PrayerStreakRow(summary: summary)
            }
            PrayerMarksLegend()
            NavigationLink {
                PrayerYearTrackerView(model: model)
                    .myDayZoomDestination("prayer-year", in: zoom)
            } label: {
                MyDayLinkLabel(titleKey: "The whole year")
            }
            .buttonStyle(DIPressableStyle())
            .accessibilityIdentifier("my-day-prayer-year")
        }
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.85), value: complete)
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.86), value: chosenDay)
        .myDayCard(finished: complete)
        .myDayZoomSource("prayer-year", in: zoom)
    }

    /// The last seven days, today last, each arriving a moment after the
    /// one before it. A tap shows that day's prayers above.
    private var recentDays: some View {
        let days = model.recentDays(7)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Last 7 Days")
                .diInterfaceFont(.caption, weight: .bold)
                .foregroundStyle(DIColor.textMuted)
            HStack(spacing: 4) {
                ForEach(Array(days.enumerated()), id: \.element) { index, recent in
                    let isToday = index == days.count - 1
                    PrayerDayColumn(
                        model: model,
                        day: recent,
                        isToday: isToday,
                        selected: model.dayKey(recent) == model.dayKey(day),
                        action: { chosenDay = isToday ? nil : recent }
                    )
                    .accessibilityIdentifier("my-day-prayer-day-\(days.count - 1 - index)")
                    .diAppear(delay: 0.05 * Double(index))
                }
            }
        }
    }
}

// MARK: - The whole year

/// The prayer tracker a year back, a month at a time: every day with its
/// five prayers as dots, a tap on a day to mark its prayers one by one, and
/// several days chosen and marked together, with that batch undone by one
/// tap. Opened from My Day and from the Prayer page's history.
@MainActor
struct PrayerYearTrackerView: View {
    /// What the page says after a batch.
    private enum Notice: Equatable {
        case changed(Int)
        case nothing
        case undone
    }

    @State private var model: MyDayPrayerModel
    /// 0 is this month, -12 the oldest.
    @State private var monthOffset = 0
    /// The day whose five prayers show under the month.
    @State private var shownDay = Date()
    @State private var selecting = false
    @State private var chosen: [String: Date] = [:]
    @State private var choosingMark = false
    @State private var batchPrayers: Set<Prayer> = Set(Prayer.obligatory)
    @State private var batchMark: PrayerCompletion = .prayed
    @State private var notice: Notice?
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// My Day's own marks, so the card shows what was changed here.
    init(model: MyDayPrayerModel) {
        _model = State(initialValue: model)
    }

    init(dependencies: AppDependencies, appState: AppState) {
        _model = State(initialValue: MyDayPrayerModel(dependencies: dependencies, appState: appState))
    }

    private var calendar: Calendar { model.calendar }

    private var shownMonth: Date {
        PrayerYearCalendar.month(offset: monthOffset, today: model.now, calendar: calendar)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DISpacing.md) {
                monthCard
                    .diAppear()
                if selecting {
                    selectingCard
                } else {
                    dayCard
                }
                aboutCard
                    .myDayArrive(delay: 0.1)
            }
            .padding(DISpacing.md)
            .diResponsiveWidth()
            .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.86), value: selecting)
        }
        .background { TodayPageGlow() }
        .diScreenBackground()
        .safeAreaInset(edge: .bottom) { bottomBar }
        .navigationTitle("Prayer Tracker")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    setSelecting(!selecting)
                } label: {
                    if selecting {
                        Text("Done")
                    } else {
                        Image(systemName: "checklist")
                    }
                }
                .foregroundStyle(DIColor.actionForeground)
                .accessibilityLabel(selecting ? Text("Done") : Text("Mark several days"))
                .accessibilityIdentifier("prayer-year-select")
            }
        }
        .sheet(isPresented: $choosingMark) {
            PrayerBatchSheet(
                dayCount: chosen.count,
                prayers: $batchPrayers,
                mark: $batchMark,
                isSaving: model.isSaving,
                onConfirm: applyBatch
            )
        }
        .alert(
            "Could not save. Please try again.",
            isPresented: Binding(get: { model.saveFailed }, set: { model.saveFailed = $0 })
        ) {
            Button("OK", role: .cancel) { }
        }
        .task(id: monthOffset) {
            await model.load(days: PrayerYearCalendar.days(inMonth: shownMonth, calendar: calendar))
            if model.summary == nil { await model.readSummary() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .devotionalMarksChanged)) { _ in
            Task { await model.reload() }
        }
    }

    // MARK: The month

    private var monthCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: DISpacing.sm) {
                Text(shownMonth, format: .dateTime.month(.wide).year())
                    .diInterfaceFont(.title3, weight: .heavy)
                    .foregroundStyle(DIColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("prayer-year-month")
                Spacer(minLength: DISpacing.sm)
                MyDayPageButton(
                    systemImage: "chevron.backward",
                    label: "Previous month",
                    enabled: monthOffset > -PrayerYearCalendar.monthsBack
                ) { page(-1) }
                .accessibilityIdentifier("prayer-year-previous")
                MyDayPageButton(systemImage: "chevron.forward", label: "Next month", enabled: monthOffset < 0) { page(1) }
                    .accessibilityIdentifier("prayer-year-next")
            }
            MyDayWeekdayRow(symbols: weekdaySymbols)
            // A new identity for each month, so its days rise in afresh.
            monthGrid
                .diAppear()
                .id(monthOffset)
            Group {
                if selecting {
                    Text("Tap each day you want to mark. Other months can be chosen too.")
                } else if monthOffset == -PrayerYearCalendar.monthsBack {
                    Text("The tracker reaches back one year.")
                } else {
                    Text("Tap a day to see its prayers.")
                }
            }
            .diInterfaceFont(.caption)
            .foregroundStyle(DIColor.textMuted)
            .fixedSize(horizontal: false, vertical: true)
            monthButtons
        }
        .myDayCard()
    }

    private var weekdaySymbols: [String] {
        var localized = calendar
        localized.locale = locale
        return PrayerYearCalendar.weekdaySymbols(calendar: localized)
    }

    private var monthGrid: some View {
        let cells = PrayerYearCalendar.cells(inMonth: shownMonth, calendar: calendar)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        return LazyVGrid(columns: columns, spacing: 6) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                if let cell {
                    dayCell(cell)
                } else {
                    Color.clear.frame(height: 50)
                }
            }
        }
    }

    private func dayCell(_ day: Date) -> some View {
        let key = model.dayKey(day)
        let now = model.now
        let inReach = PrayerYearCalendar.isWithinReach(day, today: now, calendar: calendar)
        let isToday = calendar.isDate(day, inSameDayAs: now)
        let lit = selecting ? chosen[key] != nil : key == model.dayKey(shownDay)
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return Button {
            DIHaptics.soft()
            tap(day, key: key)
        } label: {
            VStack(spacing: 4) {
                Text(verbatim: "\(calendar.component(.day, from: day))")
                    .font(.subheadline.weight(isToday ? .heavy : .semibold).monospacedDigit())
                    .foregroundStyle(lit ? Color.white : DIColor.textPrimary)
                HStack(spacing: 2) {
                    ForEach(Prayer.obligatory) { prayer in
                        Circle()
                            .fill(dotColor(model.completion(for: prayer, on: day), lit: lit))
                            .frame(width: 4.5, height: 4.5)
                    }
                }
                .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(lit ? AnyShapeStyle(TodayGradients.emerald) : AnyShapeStyle(TodayPalette.chipFill), in: shape)
            .overlay(shape.strokeBorder(isToday && !lit ? TodayPalette.accent : Color.clear, lineWidth: 1.5))
            .overlay(alignment: .topTrailing) {
                if selecting && lit {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color(hex: 0xFFE9A8))
                        .padding(3)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(DIPressableStyle())
        .disabled(!inReach)
        .opacity(inReach ? 1 : 0.3)
        .accessibilityLabel(Text(day, format: .dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityValue(Text("\(model.prayedCount(on: day)) of 5 prayed"))
        .accessibilityAddTraits(lit ? .isSelected : [])
        .accessibilityIdentifier("prayer-year-day-" + key)
    }

    private func dotColor(_ mark: PrayerCompletion, lit: Bool) -> Color {
        if lit && mark == .unmarked {
            return Color.white.opacity(0.35)
        }
        return PrayerMarkStyle.dot(mark)
    }

    @ViewBuilder
    private var monthButtons: some View {
        if selecting {
            HStack(spacing: DISpacing.sm) {
                Button {
                    chooseWholeMonth()
                } label: {
                    TodayPill(titleKey: "Whole month", systemImage: "calendar", kind: .glass, expands: true)
                }
                .buttonStyle(DIPressableStyle())
                .accessibilityIdentifier("prayer-year-whole-month")
                Button {
                    chosen = [:]
                } label: {
                    TodayPill(titleKey: "Clear selection", systemImage: "xmark", kind: .glass, expands: true)
                }
                .buttonStyle(DIPressableStyle())
                .disabled(chosen.isEmpty)
                .opacity(chosen.isEmpty ? 0.45 : 1)
            }
        } else {
            HStack(spacing: DISpacing.sm) {
                Button {
                    setSelecting(true)
                } label: {
                    TodayPill(titleKey: "Mark several days", systemImage: "checklist", kind: .emerald, expands: true)
                }
                .buttonStyle(DIPressableStyle())
                .accessibilityIdentifier("prayer-year-mark-several")
                if monthOffset != 0 {
                    Button {
                        showToday()
                    } label: {
                        TodayPill(titleKey: "Back to today", systemImage: "arrow.uturn.backward", kind: .glass, expands: true)
                    }
                    .buttonStyle(DIPressableStyle())
                }
            }
        }
    }

    // MARK: A day's prayers

    private var dayCard: some View {
        let day = shownDay
        let isToday = calendar.isDate(day, inSameDayAs: model.now)
        let dayAndMonth = day.formatted(Date.FormatStyle().day().month(.wide).locale(locale))
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: DISpacing.sm) {
                Group {
                    if isToday {
                        Text("Today, \(dayAndMonth)")
                    } else {
                        Text(day, format: .dateTime.weekday(.wide).day().month(.wide))
                    }
                }
                .diInterfaceFont(.headline, weight: .heavy)
                .foregroundStyle(DIColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
                Spacer(minLength: DISpacing.sm)
                MyDayCount(text: Text("\(model.prayedCount(on: day)) of 5 prayed"), value: model.prayedCount(on: day))
            }
            PrayerDayTiles(model: model, day: day, identifierPrefix: "prayer-year-prayer-")
        }
        .myDayCard()
        .diAppear()
        .id(model.dayKey(day))
    }

    /// While several days are being chosen: how many, in place of one day's
    /// prayers.
    private var selectingCard: some View {
        HStack(spacing: DISpacing.sm) {
            Image(systemName: "hand.tap")
                .diInterfaceFont(.headline, weight: .bold)
                .foregroundStyle(TodayPalette.accent)
                .accessibilityHidden(true)
            chosenCount
                .diInterfaceFont(.headline, weight: .heavy)
                .monospacedDigit()
                .foregroundStyle(DIColor.textPrimary)
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: chosen.count)
                .accessibilityIdentifier("prayer-year-chosen")
            Spacer(minLength: 0)
        }
        .myDayCard()
    }

    private var chosenCount: Text {
        if chosen.count == 1 {
            return Text("\(chosen.count) day chosen")
        }
        return Text("\(chosen.count) days chosen")
    }

    // MARK: The marks, the streak and the reach

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            PrayerMarksLegend()
            if let summary = model.summary {
                PrayerStreakRow(summary: summary)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("A prayer marked here is marked everywhere in the app.")
                Text("Every prayer you mark is a fresh beginning.")
            }
            .diInterfaceFont(.caption)
            .foregroundStyle(DIColor.textMuted)
            .fixedSize(horizontal: false, vertical: true)
        }
        .myDayCard()
    }

    // MARK: The bar at the foot

    @ViewBuilder
    private var bottomBar: some View {
        if selecting {
            HStack(spacing: DISpacing.sm) {
                Button {
                    setSelecting(false)
                } label: {
                    TodayPill(titleKey: "Cancel", kind: .glass)
                }
                .buttonStyle(DIPressableStyle())
                Button {
                    choosingMark = true
                } label: {
                    TodayPill(titleKey: "Choose the mark", systemImage: "checkmark.circle", kind: .emerald, expands: true)
                }
                .buttonStyle(DIPressableStyle())
                .disabled(chosen.isEmpty)
                .opacity(chosen.isEmpty ? 0.45 : 1)
                .accessibilityIdentifier("prayer-year-choose-mark")
            }
            .padding(12)
            .todayGlass(cornerRadius: 24)
            .padding(.horizontal, DISpacing.md)
            .padding(.bottom, DISpacing.sm)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if let notice {
            HStack(spacing: DISpacing.sm) {
                noticeText(notice)
                    .diInterfaceFont(.subheadline, weight: .semibold)
                    .foregroundStyle(DIColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("prayer-year-notice")
                Spacer(minLength: DISpacing.sm)
                if case .changed = notice, !model.lastBatch.isEmpty {
                    Button {
                        undoBatch()
                    } label: {
                        TodayPill(titleKey: "Undo", systemImage: "arrow.uturn.backward", kind: .gold)
                    }
                    .buttonStyle(DIPressableStyle())
                    .disabled(model.isSaving)
                    .accessibilityIdentifier("prayer-year-undo")
                }
                Button {
                    dismissNotice()
                } label: {
                    Image(systemName: "xmark")
                        .diInterfaceFont(.footnote, weight: .bold)
                        .foregroundStyle(DIColor.textMuted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DIPressableStyle())
                .accessibilityLabel(Text("Close"))
            }
            .padding(.leading, 16)
            .padding(.trailing, 6)
            .padding(.vertical, 6)
            .todayGlass(cornerRadius: 24)
            .padding(.horizontal, DISpacing.md)
            .padding(.bottom, DISpacing.sm)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func noticeText(_ notice: Notice) -> Text {
        switch notice {
        case .changed(let count):
            if count == 1 {
                return Text("\(count) mark changed.")
            }
            return Text("\(count) marks changed.")
        case .nothing:
            return Text("These prayers already carry this mark.")
        case .undone:
            return Text("The marks are as they were before.")
        }
    }

    // MARK: What the taps do

    private func tap(_ day: Date, key: String) {
        if selecting {
            if chosen[key] == nil {
                chosen[key] = day
            } else {
                chosen[key] = nil
            }
        } else {
            shownDay = day
        }
    }

    private func page(_ delta: Int) {
        let next = PrayerYearCalendar.clampedMonthOffset(monthOffset + delta)
        guard next != monthOffset else { return }
        monthOffset = next
        if !selecting {
            shownDay = defaultDay(monthOffset: next)
        }
    }

    /// Today in this month; a past month's last day.
    private func defaultDay(monthOffset offset: Int) -> Date {
        let now = model.now
        if offset == 0 { return calendar.startOfDay(for: now) }
        let month = PrayerYearCalendar.month(offset: offset, today: now, calendar: calendar)
        return PrayerYearCalendar.days(inMonth: month, calendar: calendar).last ?? month
    }

    private func showToday() {
        monthOffset = 0
        shownDay = calendar.startOfDay(for: model.now)
    }

    private func setSelecting(_ on: Bool) {
        selecting = on
        if on {
            notice = nil
            model.forgetLastBatch()
        } else {
            chosen = [:]
        }
    }

    /// Every day of the month shown that can be marked.
    private func chooseWholeMonth() {
        let now = model.now
        for day in PrayerYearCalendar.days(inMonth: shownMonth, calendar: calendar)
        where PrayerYearCalendar.isWithinReach(day, today: now, calendar: calendar) {
            chosen[model.dayKey(day)] = day
        }
        DIHaptics.light()
    }

    private func applyBatch() {
        let days = Array(chosen.values)
        Task {
            guard let changes = await model.applyBatch(days: days, prayers: batchPrayers, mark: batchMark) else {
                choosingMark = false
                return
            }
            choosingMark = false
            setSelecting(false)
            if changes.isEmpty {
                show(.nothing)
            } else {
                show(.changed(changes.count))
                DIHaptics.success()
            }
        }
    }

    private func undoBatch() {
        Task {
            if await model.undoLastBatch() {
                show(.undone)
                DIHaptics.light()
            }
        }
    }

    private func show(_ next: Notice) {
        if reduceMotion {
            notice = next
        } else {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { notice = next }
        }
    }

    private func dismissNotice() {
        model.forgetLastBatch()
        if reduceMotion {
            notice = nil
        } else {
            withAnimation(.easeInOut(duration: 0.25)) { notice = nil }
        }
    }
}

// MARK: - Choosing the mark

/// What several chosen days are marked with: which of the five prayers, and
/// one of the four marks. Its button is the confirmation: nothing is written
/// before it.
private struct PrayerBatchSheet: View {
    let dayCount: Int
    @Binding var prayers: Set<Prayer>
    @Binding var mark: PrayerCompletion
    let isSaving: Bool
    let onConfirm: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let marks: [PrayerCompletion] = [.prayed, .jamaat, .qaza, .unmarked]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DISpacing.md) {
                    Group {
                        if dayCount == 1 {
                            Text("\(dayCount) day chosen")
                        } else {
                            Text("\(dayCount) days chosen")
                        }
                    }
                    .diInterfaceFont(.subheadline, weight: .bold)
                    .foregroundStyle(TodayPalette.goldText)

                    TodaySectionTitle(titleKey: "Prayers", systemImage: "sun.max")
                    prayerChips

                    TodaySectionTitle(titleKey: "The mark", systemImage: "checkmark.circle")
                    VStack(spacing: 6) {
                        ForEach(Self.marks, id: \.self) { option in
                            markRow(option)
                        }
                    }

                    Text("Days after today and prayers whose time has not begun are left as they are.")
                        .diInterfaceFont(.caption)
                        .foregroundStyle(DIColor.textMuted)
                        .fixedSize(horizontal: false, vertical: true)

                    Button(action: onConfirm) {
                        TodayPill(titleKey: "Save", systemImage: "checkmark", kind: .emerald, expands: true)
                    }
                    .buttonStyle(DIPressableStyle())
                    .disabled(prayers.isEmpty || isSaving)
                    .opacity(prayers.isEmpty || isSaving ? 0.45 : 1)
                    .accessibilityIdentifier("prayer-batch-set")
                }
                .padding(DISpacing.md)
            }
            .diScreenBackground()
            .navigationTitle("Mark several days")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(DIColor.actionForeground)
                }
            }
        }
        .presentationDetents([.large])
    }

    private var prayerChips: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 6))
            : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            ForEach(Prayer.obligatory) { prayer in
                prayerChip(prayer)
            }
        }
    }

    private func prayerChip(_ prayer: Prayer) -> some View {
        let on = prayers.contains(prayer)
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            DIHaptics.soft()
            if on {
                prayers.remove(prayer)
            } else {
                prayers.insert(prayer)
            }
        } label: {
            Text(LocalizedStringKey(prayer.englishName))
                .diInterfaceFont(.footnote, weight: .bold)
                .foregroundStyle(on ? Color.white : DIColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(on ? AnyShapeStyle(TodayGradients.emerald) : AnyShapeStyle(TodayPalette.chipFill), in: shape)
                .overlay(shape.stroke(TodayPalette.tileEdge, lineWidth: 1))
                .contentShape(shape)
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("prayer-batch-prayer-" + prayer.rawValue)
    }

    private func markRow(_ option: PrayerCompletion) -> some View {
        let on = option == mark
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            DIHaptics.soft()
            mark = option
        } label: {
            HStack(spacing: DISpacing.sm) {
                PrayerMarkBadge(mark: option, surface: .glass, size: 30)
                markName(option)
                    .diInterfaceFont(.body, weight: .semibold)
                    .foregroundStyle(DIColor.textPrimary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: on ? "largecircle.fill.circle" : "circle")
                    .diInterfaceFont(.title3)
                    .foregroundStyle(on ? TodayPalette.emerald : TodayPalette.dotOff)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .background(TodayPalette.chipFill, in: shape)
            .overlay(shape.stroke(on ? TodayPalette.emerald : Color.clear, lineWidth: 1.5))
            .contentShape(shape)
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("prayer-batch-mark-" + option.rawValue)
    }

    private func markName(_ option: PrayerCompletion) -> Text {
        switch option {
        case .prayed: return Text("Prayed")
        case .jamaat: return Text("In congregation")
        case .qaza: return Text("Qaza, to make up")
        case .unmarked: return Text("Not marked")
        }
    }
}
