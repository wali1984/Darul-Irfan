import SwiftUI

/// Self-accountability: the Silsila's form as cards the person taps. On the
/// day shown, a practice's tick marks it done and takes the mark off again;
/// on today its card opens where it is done (`PracticePlace`). What the app
/// saw done it marks by itself (`PracticeAutoMarks`). There is nothing to
/// fill in, save or send.
///
/// The page is three cards (owner, 8 December 2026: "its too complicated";
/// "I shouold be able to see the last 7 days and 30 days summary"): the day,
/// with its week (Saturday to Friday, closing on Jumu'ah) in a row above its
/// practices; the last 7 or 30 days, each practice counted; and the month as
/// the form draws it (a day is full when every practice is marked, part full
/// when some are) with each practice's count of days under it. A tap on any
/// day of the month shows that day. Marks can be changed for today and the
/// 89 days before it; an older day is shown as it stands (`MyDayReach`).
/// Everything stays on this phone (`MyDayStore`).
@MainActor
struct SelfAccountabilityView: View {
    let dependencies: AppDependencies
    let appState: AppState

    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var store = MyDayStore.shared
    @State private var saveFailed = false
    /// The day whose marks are shown: today until another is chosen.
    @State private var day: Date
    @State private var month: Date
    @State private var isEditingList = false
    @State private var isSharingReport = false
    /// The summary's span: 7 or 30 days.
    @State private var summaryDays = 7

    private static let dayCardID = "self-accountability-day"

    /// Opens on `startDay` (My Day's chosen day), or on today.
    init(dependencies: AppDependencies, appState: AppState, startDay: Date? = nil) {
        self.dependencies = dependencies
        self.appState = appState
        let calendar = MyDayCalendar.calendar()
        let today = calendar.startOfDay(for: Date())
        let shown = startDay.map { min(calendar.startOfDay(for: $0), today) } ?? today
        _day = State(initialValue: shown)
        _month = State(initialValue: MyDayCalendar.monthStart(of: shown, calendar: calendar))
    }

    /// Gregorian, Saturday first, in the phone's time zone, as every
    /// calendar of My Day.
    private var calendar: Calendar {
        MyDayCalendar.calendar(locale: locale)
    }

    private var editable: Bool {
        MyDayReach.isEditable(day, today: Date(), calendar: calendar)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: DISpacing.md) {
                    dayCard
                        .id(Self.dayCardID)
                        .diAppear()
                    if !store.practices.isEmpty {
                        summaryCard
                            .myDayArrive(delay: 0.06)
                    }
                    monthCard(proxy)
                        .myDayArrive(delay: 0.1)
                    Text("Your marks stay on this phone. They are not part of any account and are never sent anywhere.")
                        .diInterfaceFont(.caption)
                        .foregroundStyle(DIColor.textMuted)
                        .padding(.horizontal, DISpacing.xs)
                }
                .padding(DISpacing.md)
                .diResponsiveWidth()
            }
        }
        .background { TodayPageGlow() }
        .myDayReadState(store)
        .diScreenBackground()
        .alert("Could not save. Please try again.", isPresented: $saveFailed) {
            Button("OK", role: .cancel) { }
        }
        .tint(DIColor.actionForeground)
        // Named in both languages, as My Day is: the day's card says only
        // "Today", and the page is reached from several places.
        .navigationTitle("Self-accountability")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // The report of a month, a quarter or a year.
            ToolbarItem(placement: .topBarTrailing) {
                MyDayReportToolbarButton(identifier: "self-accountability-share-report") { isSharingReport = true }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isEditingList = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .foregroundStyle(DIColor.actionForeground)
                }
                .accessibilityLabel("Edit list")
                .accessibilityIdentifier("self-accountability-edit")
            }
        }
        .sheet(isPresented: $isEditingList) {
            NavigationStack {
                SelfAccountabilityListEditor(store: store)
            }
        }
        .sheet(isPresented: $isSharingReport) {
            MyDayReportSheet(
                store: store,
                tracker: dependencies.trackerRepository,
                // Kept on this phone only (More > Name).
                name: appState.settings.profile.shownName
            )
        }
        .onAppear { store.loadIfNeeded() }
        // What the app can see without being told: the day's Personal Zikr
        // and the five prayers.
        .task { await PracticeAutoMarker.shared.refresh() }
    }

    // MARK: The day

    private var isToday: Bool { calendar.isDateInToday(day) }

    private var dayCard: some View {
        let practices = store.practices
        let done = store.markedCount(on: day)
        let complete = !practices.isEmpty && done >= practices.count
        return VStack(alignment: .leading, spacing: 12) {
            dayHeader(done: done, total: practices.count)
            weekStrip
            if practices.isEmpty {
                Text("Your list is empty. Add a practice with the button at the top.")
                    .diInterfaceFont(.subheadline)
                    .foregroundStyle(DIColor.textMuted)
            } else {
                MyDayProgressBar(progress: Double(done) / Double(practices.count))
                // A new identity for each day, so its cards rise in afresh
                // and no mark springs as if it had just been made.
                PracticeCardList(
                    store: store,
                    day: day,
                    isToday: isToday,
                    editable: editable,
                    rises: false,
                    context: PracticePlaceContext(dependencies: dependencies, appState: appState),
                    onSaveFailed: { saveFailed = true }
                )
                .diAppear()
                .id(DayKey.make(from: day))
                if complete && isToday {
                    MyDayDoneLine(text: Text("MashaAllah — every practice on your list today."))
                }
                if editable {
                    Text("Tap the circle on a practice when you have done it. Tap it again to take the mark off.")
                        .diInterfaceFont(.caption)
                        .foregroundStyle(DIColor.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    PracticeAutoMarksNote()
                } else {
                    MyDayLockedNote()
                }
            }
            if !isToday {
                Button {
                    showToday()
                } label: {
                    TodayPill(titleKey: "Back to today", systemImage: "arrow.uturn.backward", kind: .glass, expands: true)
                }
                .buttonStyle(DIPressableStyle())
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.85), value: complete)
        .myDayCard(finished: complete)
    }

    private func dayHeader(done: Int, total: Int) -> some View {
        HStack(alignment: .center, spacing: DISpacing.sm) {
            TodayOrbIcon(systemImage: "checkmark.seal", diameter: 34)
            Group {
                if isToday {
                    Text("Today")
                } else {
                    Text(day, format: .dateTime.weekday(.wide).day().month(.wide))
                }
            }
            .diInterfaceFont(.title3, weight: .heavy)
            .foregroundStyle(DIColor.textPrimary)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: DISpacing.sm)
            if total > 0 {
                MyDayCount(text: Text("\(done) of \(total)"), value: done)
                    .accessibilityIdentifier("self-accountability-count")
            }
        }
    }

    /// The shown day's week, Saturday to Friday: a tap shows that day's list.
    /// A day after today is shown and not chosen.
    private var weekStrip: some View {
        let today = calendar.startOfDay(for: Date())
        let days = MyDayCalendar.week(containing: day, calendar: calendar)
        return HStack(spacing: 4) {
            ForEach(days, id: \.self) { stripDay in
                let back = calendar.dateComponents([.day], from: calendar.startOfDay(for: stripDay), to: today).day ?? 0
                stripButton(stripDay)
                    // Named by how many days back it lies: 0 is today.
                    .accessibilityIdentifier("self-accountability-day-\(back)")
            }
        }
    }

    private func stripButton(_ stripDay: Date) -> some View {
        let selected = calendar.isDate(stripDay, inSameDayAs: day)
        let stripIsToday = calendar.isDateInToday(stripDay)
        let isAhead = calendar.startOfDay(for: stripDay) > calendar.startOfDay(for: Date())
        let jumuah = MyDayCalendar.isJumuah(stripDay, calendar: calendar)
        let total = store.practices.count
        let done = store.markedCount(on: stripDay)
        let share = total > 0 ? Double(done) / Double(total) : 0
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            DIHaptics.soft()
            show(stripDay)
        } label: {
            VStack(spacing: 4) {
                Group {
                    if stripIsToday {
                        Text("Today")
                    } else {
                        Text(stripDay, format: .dateTime.weekday(.abbreviated))
                    }
                }
                .diInterfaceFont(.caption2, weight: .bold, wholeInkEvenWhenShrinking: true)
                .foregroundStyle(jumuah && !selected ? TodayPalette.goldText : (selected ? Color.white : DIColor.textPrimary))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                Text(stripDay, format: .dateTime.day())
                    .font(.headline.weight(.heavy).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                MyDayShareDash(share: share, onDark: selected)
            }
            .foregroundStyle(selected ? Color.white : DIColor.textPrimary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                selected ? AnyShapeStyle(TodayGradients.emerald) : AnyShapeStyle(TodayPalette.chipFill),
                in: shape
            )
            .overlay(shape.stroke(stripIsToday && !selected ? TodayPalette.accent : Color.clear, lineWidth: 1.5))
            .contentShape(shape)
        }
        .buttonStyle(DIPressableStyle())
        .disabled(isAhead)
        .opacity(isAhead ? 0.35 : 1)
        .accessibilityLabel(Text(stripDay, format: .dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityValue(Text("\(done) of \(total)"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Shows a day, never one after today; the month follows it.
    private func show(_ newDay: Date) {
        let start = calendar.startOfDay(for: newDay)
        guard start <= calendar.startOfDay(for: Date()) else { return }
        day = start
        let shownMonth = MyDayCalendar.monthStart(of: start, calendar: calendar)
        if shownMonth != month { month = shownMonth }
    }

    private func showToday() {
        let today = calendar.startOfDay(for: Date())
        day = today
        month = calendar.date(from: calendar.dateComponents([.year, .month], from: today)) ?? today
    }

    // MARK: The last days

    /// The last 7 or 30 days, today among them: each practice (the person's
    /// own too) with on how many days it was marked.
    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: DISpacing.sm) {
                TodayOrbIcon(systemImage: "chart.bar", diameter: 34)
                Text("Summary")
                    .diInterfaceFont(.title3, weight: .heavy)
                    .foregroundStyle(DIColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            DISegmentedControl(
                items: SelfAccountability.summarySpans,
                title: { $0 <= 7 ? "7 days" : "30 days" },
                selection: $summaryDays,
                identifier: { "self-accountability-span-\($0)" }
            )
            .accessibilityLabel(Text("Show"))
            PracticeSummaryView(
                summary: SelfAccountability.summary(in: store.document, days: summaryDays, endingAt: Date()),
                endingAt: Date()
            )
            .diAppear()
            .id(summaryDays)
        }
        .myDayCard()
    }

    // MARK: The month

    private func monthCard(_ proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: DISpacing.sm) {
                Text(month, format: .dateTime.month(.wide).year())
                    .diInterfaceFont(.title3, weight: .heavy)
                    .foregroundStyle(DIColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: DISpacing.sm)
                MyDayPageButton(systemImage: "chevron.backward", label: "Previous month") { shiftMonth(-1) }
                    .accessibilityIdentifier("self-accountability-previous")
                MyDayPageButton(systemImage: "chevron.forward", label: "Next month", enabled: !isThisMonth) { shiftMonth(1) }
                    .accessibilityIdentifier("self-accountability-next")
            }
            MyDayWeekdayRow(symbols: MyDayCalendar.weekdaySymbols(calendar: calendar))
            monthGrid(proxy)
            Text("Tap a day to see or change its marks.")
                .diInterfaceFont(.caption)
                .foregroundStyle(DIColor.textMuted)
            monthCounts
        }
        .myDayCard()
    }

    private func monthGrid(_ proxy: ScrollViewProxy) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        return LazyVGrid(columns: columns, spacing: 6) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                if let cell {
                    dayCell(cell, proxy: proxy)
                } else {
                    Color.clear.frame(height: 44)
                }
            }
        }
    }

    private var isThisMonth: Bool {
        calendar.isDate(month, equalTo: Date(), toGranularity: .month)
    }

    private func dayCell(_ cell: Date, proxy: ScrollViewProxy) -> some View {
        let key = DayKey.make(from: cell)
        let state = SelfAccountability.state(in: store.document, dayKey: key)
        let isShown = calendar.isDate(cell, inSameDayAs: day)
        let cellIsToday = calendar.isDateInToday(cell)
        let isAhead = calendar.startOfDay(for: cell) > calendar.startOfDay(for: Date())
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return Button {
            DIHaptics.light()
            show(cell)
            if reduceMotion {
                proxy.scrollTo(Self.dayCardID, anchor: .top)
            } else {
                withAnimation(.easeInOut(duration: 0.35)) {
                    proxy.scrollTo(Self.dayCardID, anchor: .top)
                }
            }
        } label: {
            Text(verbatim: "\(calendar.component(.day, from: cell))")
                .font(.subheadline.weight(cellIsToday ? .heavy : .semibold).monospacedDigit())
                .foregroundStyle(state == .full ? Color.white : DIColor.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(dayFill(state), in: shape)
                .overlay(shape.strokeBorder(dayEdge(isShown: isShown, isToday: cellIsToday), lineWidth: isShown ? 2 : 1.5))
                .contentShape(shape)
        }
        .buttonStyle(DIPressableStyle())
        .disabled(isAhead)
        .opacity(isAhead ? 0.35 : 1)
        .accessibilityLabel(Text(cell, format: .dateTime.day().month(.wide)))
        .accessibilityValue(stateSpoken(state))
        .accessibilityAddTraits(isShown ? .isSelected : [])
        .accessibilityIdentifier("self-accountability-cell-" + key)
    }

    private func stateSpoken(_ state: SelfAccountability.DayState) -> Text {
        switch state {
        case .unmarked: return Text("Not marked")
        case .partly: return Text("Some practices marked")
        case .full: return Text("Every practice marked")
        }
    }

    /// A full day is filled, a part-full day tinted, as the form's sheet reads.
    private func dayFill(_ state: SelfAccountability.DayState) -> AnyShapeStyle {
        switch state {
        case .unmarked: return AnyShapeStyle(TodayPalette.chipFill)
        case .partly: return AnyShapeStyle(TodayPalette.emerald.opacity(0.22))
        case .full: return AnyShapeStyle(TodayGradients.emerald)
        }
    }

    /// The day shown is ringed in emerald, today in gold.
    private func dayEdge(isShown: Bool, isToday: Bool) -> Color {
        if isShown { return TodayPalette.emerald }
        if isToday { return TodayPalette.accent }
        return Color.clear
    }

    private var cells: [Date?] {
        MyDayCalendar.cells(inMonth: month, calendar: calendar)
    }

    /// Another month, never one after this.
    private func shiftMonth(_ delta: Int) {
        guard let next = calendar.date(byAdding: .month, value: delta, to: month), next <= Date() else { return }
        month = next
    }

    // MARK: The month's count

    /// The form's own sum: on how many days of the month each practice was
    /// marked, with a bar for its share of the month's days so far. A count,
    /// not a score: nothing is compared or sent.
    @ViewBuilder
    private var monthCounts: some View {
        let practices = store.practices
        let keys = SelfAccountability.dayKeys(inMonthOf: month, calendar: calendar)
        let span = daysSoFar(keys)
        if !practices.isEmpty {
            Rectangle()
                .fill(TodayPalette.rowEdge)
                .frame(height: 1)
                .accessibilityHidden(true)
            ForEach(practices) { practice in
                monthCount(practice, keys: keys, span: span)
            }
        }
    }

    private func monthCount(_ practice: AccountabilityPractice, keys: [String], span: Int) -> some View {
        let count = SelfAccountability.count(of: practice.id, in: store.document, dayKeys: keys)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Group {
                    if practice.isBuiltIn {
                        Text(LocalizedStringKey(practice.title))
                    } else {
                        Text(verbatim: practice.title)
                    }
                }
                .foregroundStyle(DIColor.textPrimary)
                .multilineTextAlignment(.leading)
                Spacer(minLength: DISpacing.sm)
                daysText(count)
                    .monospacedDigit()
                    .foregroundStyle(TodayPalette.goldText)
            }
            .diInterfaceFont(.subheadline)
            MyDayProgressBar(progress: span > 0 ? Double(count) / Double(span) : 0, height: 5)
        }
        .accessibilityElement(children: .combine)
    }

    /// The days of the month that have come: all of a past month, and the
    /// current one up to today.
    private func daysSoFar(_ keys: [String]) -> Int {
        let today = DayKey.make(from: Date(), timeZone: calendar.timeZone)
        return keys.filter { $0 <= today }.count
    }

    /// The days of the month a practice is marked on: "1 day", "3 days".
    private func daysText(_ count: Int) -> Text {
        if count == 1 {
            return Text("\(count) day")
        }
        return Text("\(count) days")
    }
}

/// A practice's name, and under it the form's own words for it.
struct SelfAccountabilityPracticeLabel: View {
    let practice: AccountabilityPractice

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Group {
                if practice.isBuiltIn {
                    Text(LocalizedStringKey(practice.title))
                } else {
                    Text(verbatim: practice.title)
                }
            }
            .diInterfaceFont(.body)
            .foregroundStyle(DIColor.textPrimary)
            if let detail = practice.detail {
                Text(LocalizedStringKey(detail))
                    .diInterfaceFont(.caption)
                    .foregroundStyle(DIColor.textMuted)
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - The list

/// The person's own list: which of the form's practices they keep, and the
/// practices they add themselves.
@MainActor
struct SelfAccountabilityListEditor: View {
    let store: MyDayStore
    @Environment(\.dismiss) private var dismiss
    @State private var newTitle = ""
    @State private var saveFailed = false
    @State private var removing: OwnPractice?
    @FocusState private var isAdding: Bool

    private var canAdd: Bool {
        SelfAccountability.cleanTitle(newTitle) != nil && store.document.ownPractices.count < SelfAccountability.ownLimit
    }

    var body: some View {
        List {
            Section {
                ForEach(SelfAccountability.builtIn) { practice in
                    Toggle(isOn: Binding(
                        get: { !store.document.hiddenPractices.contains(practice.id) },
                        set: { shown in
                            if !store.setPractice(practice.id, hidden: !shown) { saveFailed = true }
                        }
                    )) {
                        SelfAccountabilityPracticeLabel(practice: practice)
                    }
                    .tint(DIColor.primary)
                    .listRowBackground(DIColor.surface)
                }
            } header: {
                Text("From the Silsila's form")
            }

            Section {
                ForEach(store.document.ownPractices) { own in
                    HStack(spacing: DISpacing.sm) {
                        Text(verbatim: own.title)
                            .diInterfaceFont(.body)
                            .foregroundStyle(DIColor.textPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button(role: .destructive) {
                            removing = own
                        } label: {
                            Image(systemName: "trash")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Remove \(own.title)"))
                    }
                    .listRowBackground(DIColor.surface)
                }
                HStack(spacing: DISpacing.sm) {
                    TextField("New practice", text: $newTitle, prompt: Text("New practice").foregroundStyle(DIColor.textMuted))
                        .diInterfaceFont(.body)
                        .focused($isAdding)
                        .submitLabel(.done)
                        .onSubmit(add)
                        .accessibilityIdentifier("self-accountability-new")
                    Button("Add", action: add)
                        .buttonStyle(DICompactButtonStyle())
                        .disabled(!canAdd)
                        .accessibilityIdentifier("self-accountability-add")
                }
                .listRowBackground(DIColor.surface)
            } header: {
                Text("Your own")
            } footer: {
                Text("A practice you switch off keeps its marks. Removing one of your own removes its marks too.")
                    .foregroundStyle(DIColor.textMuted)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .diScreenBackground()
        .tint(DIColor.actionForeground)
        .navigationTitle("Edit list")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
                    .buttonStyle(DICompactButtonStyle())
            }
        }
        .alert("Could not save. Please try again.", isPresented: $saveFailed) {
            Button("OK", role: .cancel) { }
        }
        .confirmationDialog(
            "Remove this practice?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible,
            presenting: removing
        ) { own in
            Button("Remove", role: .destructive) {
                if !store.deletePractice(id: own.id) { saveFailed = true }
            }
        } message: { _ in
            Text("Its marks are removed with it.")
        }
    }

    private func add() {
        guard canAdd else { return }
        guard store.addPractice(titled: newTitle) else { saveFailed = true; return }
        newTitle = ""
        DIHaptics.light()
    }
}
