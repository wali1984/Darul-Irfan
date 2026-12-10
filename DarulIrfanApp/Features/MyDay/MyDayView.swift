import Combine
import SwiftUI

/// My Day: the person's own day in one page (owner, 8 December 2026: "too
/// static and plain needs to be fully redesigned ... The order should be Self
/// Accountablity ... , Fasting record", with the prayer tracker added; and
/// again: "Dont like the My Day layout and how its designed. Please make it
/// better", "we should have an option to modify all Self accountability and
/// other trackers for past 90 days manually").
///
/// At the top, a strip of days: today and the 89 before it (`MyDayReach`).
/// Everything under it shows the day chosen there, and changes it: the day
/// with one ring of three bands for what follows; Self-accountability as
/// cards that open each practice's place, or its last 7 or 30 days counted;
/// the prayer tracker as five beads with the day's week (Saturday to
/// Friday) and the streak; the Fasting record; the day's tasks; the way to
/// Private notes. Each part opens its full page from its card. A new day
/// slides in from the side time moves to (it fades under Reduce Motion).
/// Each time the page comes on the screen the head's ring draws afresh, and
/// the head drifts as the page scrolls past it (owner's list of 9 December
/// 2026, item 4: "My Day page over all is static and has no effects or
/// animations"). Works with no account and keeps everything on this device.
@MainActor
struct MyDayView: View {
    let dependencies: AppDependencies
    let appState: AppState

    @State private var store = MyDayStore.shared
    /// The prayer tracker's marks: the Prayer page's own record.
    @State private var prayers: MyDayPrayerModel
    @State private var today = Calendar.current.startOfDay(for: Date())
    /// The day the page shows and changes: today until another is chosen.
    @State private var chosenDay = Calendar.current.startOfDay(for: Date())
    /// Which way time moved with the last choice: 1 later, -1 earlier.
    @State private var direction = 1
    /// The parts rise in turn the first time the page opens, not again for
    /// each day chosen.
    @State private var introduced = false
    @State private var saveFailed = false
    @State private var editing: DayTask?
    @State private var isAdding = false
    @State private var showsSuggestions = false
    @State private var isSharingReport = false
    /// The page has been on the screen before: coming back, its head's ring
    /// draws afresh (owner's list of 9 December 2026, item 4).
    @State private var hasAppeared = false
    @State private var returns = 0
    /// The page is on the screen now.
    @State private var onScreen = false
    @Namespace private var zoom
    /// The chosen day's capsule in the prayer card's week, which slides from
    /// one day's card to the next.
    @Namespace private var weekPill
    @Environment(\.locale) private var locale
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(dependencies: AppDependencies, appState: AppState) {
        self.dependencies = dependencies
        self.appState = appState
        _prayers = State(initialValue: MyDayPrayerModel(dependencies: dependencies, appState: appState))
    }

    /// Gregorian, Saturday first, in the phone's time zone (the day keys').
    private var calendar: Calendar {
        MyDayCalendar.calendar(locale: locale)
    }

    private var isToday: Bool {
        calendar.isDate(chosenDay, inSameDayAs: today)
    }

    private var editable: Bool {
        MyDayReach.isEditable(chosenDay, today: today, calendar: calendar)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: DISpacing.md) {
                    strip
                        .diAppear()
                    // A new identity for each day, so the day chosen comes in
                    // as a whole: its rings draw afresh and no mark springs
                    // as if it had just been made.
                    ZStack(alignment: .top) {
                        dayContent(proxy)
                            .id(DayKey.make(from: chosenDay))
                            .transition(dayTransition)
                    }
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
        .alert(
            "Could not save. Please try again.",
            isPresented: Binding(get: { prayers.saveFailed }, set: { prayers.saveFailed = $0 })
        ) {
            Button("OK", role: .cancel) { }
        }
        .tint(DIColor.actionForeground)
        .navigationTitle("My Day")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // The report of a month, a quarter or a year, beside the plus.
            ToolbarItem(placement: .topBarTrailing) {
                MyDayReportToolbarButton(identifier: "my-day-share-report") { isSharingReport = true }
            }
            ToolbarItem(placement: .topBarTrailing) {
                MyDayAddGoalMenu(
                    identifier: "my-day-toolbar-add-goal",
                    onAddOwn: { isAdding = true },
                    onSuggest: { showsSuggestions = true }
                ) {
                    Image(systemName: "plus")
                        .foregroundStyle(DIColor.actionForeground)
                }
            }
        }
        .sheet(isPresented: $isAdding) {
            NavigationStack {
                DayTaskEditorView(task: nil, prayerSchedule: { prayerSchedule(on: $0) }) { task in save(task) }
            }
        }
        .sheet(isPresented: $showsSuggestions) {
            NavigationStack {
                GoalSuggestionsSheet(store: store, dependencies: dependencies, appState: appState) {
                    refreshReminders()
                }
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
        .sheet(item: $editing) { task in
            NavigationStack {
                DayTaskEditorView(task: task, prayerSchedule: { prayerSchedule(on: $0) }, onSave: { save($0) }, onDelete: {
                    guard store.delete(taskID: task.id) else { return false }
                    refreshReminders()
                    return true
                })
            }
        }
        .onAppear {
            store.loadIfNeeded()
            refreshToday()
            // Back after leaving the screen (not a second call on the way in).
            if hasAppeared && !onScreen { returns += 1 }
            hasAppeared = true
            onScreen = true
        }
        .onDisappear { onScreen = false }
        .task {
            await load()
            // From now on a day chosen comes in with its day, not in turns.
            introduced = true
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            refreshToday()
            Task { await load() }
        }
        // A mark made anywhere (the Prayer page, a notice's button, the app
        // itself) shows here without leaving the page. The practices' marks
        // are the store's own and need no reading again.
        .onReceive(NotificationCenter.default.publisher(for: .devotionalMarksChanged)) { _ in
            Task { await prayers.reload() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            refreshToday()
            Task { await load() }
        }
    }

    // MARK: The strip

    private var strip: some View {
        VStack(alignment: .leading, spacing: 6) {
            MyDayStripHeader(selected: chosenDay, isToday: isToday) {
                choose(today)
            }
            MyDayDayStrip(
                days: MyDayReach.days(today: today, calendar: calendar),
                selected: chosenDay,
                today: today,
                calendar: calendar,
                counts: { day in
                    (
                        done: MyDayProgress.done(prayed: prayers.prayedCount(on: day), practicesDone: store.markedCount(on: day)),
                        total: MyDayProgress.total(practices: store.practices.count)
                    )
                },
                inset: DISpacing.md,
                onSelect: { choose($0) }
            )
            // To the screen's edges, past the page's own margin.
            .padding(.horizontal, -DISpacing.md)
        }
    }

    /// Chooses a day within the reach. The way time moved is set first, on
    /// its own, so the day leaving goes out on the side the new one does not
    /// come in from.
    private func choose(_ day: Date) {
        let target = MyDayReach.clamped(day, today: today, calendar: calendar)
        guard !calendar.isDate(target, inSameDayAs: chosenDay) else { return }
        direction = target > chosenDay ? 1 : -1
        Task { @MainActor in
            if reduceMotion {
                withAnimation(.easeInOut(duration: 0.25)) { chosenDay = target }
            } else {
                withAnimation(.spring(response: 0.46, dampingFraction: 0.88)) { chosenDay = target }
            }
        }
    }

    /// A later day comes in from the trailing side and the one before leaves
    /// by the leading side; an earlier day the other way. Under Reduce Motion
    /// the days fade.
    private var dayTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        let trailing: CGFloat = layoutDirection == .rightToLeft ? -1 : 1
        let shift = 40 * trailing * CGFloat(direction)
        return .asymmetric(
            insertion: .offset(x: shift).combined(with: .opacity),
            removal: .offset(x: -shift).combined(with: .opacity)
        )
    }

    // MARK: The day

    private func dayContent(_ proxy: ScrollViewProxy) -> some View {
        let day = chosenDay
        let rises = !introduced
        return VStack(alignment: .leading, spacing: DISpacing.md) {
            hero(proxy)
                // Drifts and fades as the page scrolls past it.
                .diParallaxHero()
                .myDayArrive(delay: 0.04, rises: rises)
            MyDayPracticeCard(
                store: store,
                day: day,
                isToday: isToday,
                editable: editable,
                rises: rises,
                zoom: zoom,
                context: PracticePlaceContext(dependencies: dependencies, appState: appState, prayers: prayers),
                onSaveFailed: { saveFailed = true }
            )
            .id(MyDayPart.practices)
            .myDayArrive(delay: 0.1, rises: rises)
            MyDayPrayerCard(
                model: prayers,
                day: day,
                today: today,
                editable: editable,
                schedule: prayerSchedule(on: noon(of: day)),
                zoom: zoom,
                weekPill: weekPill,
                onSelect: { choose($0) }
            )
            .id(MyDayPart.prayers)
            .myDayArrive(delay: 0.16, rises: rises)
            MyDayFastingCard(
                store: store,
                day: day,
                isToday: isToday,
                editable: editable,
                dependencies: dependencies,
                appState: appState,
                zoom: zoom,
                onSaveFailed: { saveFailed = true }
            )
            .id(MyDayPart.fasting)
            .myDayArrive(delay: 0.22, rises: rises)
            MyDayTasksCard(
                store: store,
                day: day,
                isToday: isToday,
                schedule: { prayerSchedule(on: $0) },
                onAdd: { isAdding = true },
                onSuggest: { showsSuggestions = true },
                onOpen: { editing = $0 },
                onChanged: { refreshReminders() },
                onSaveFailed: { saveFailed = true }
            )
            .myDayArrive(delay: 0.28, rises: rises)
            MyDayNotesRow()
                .myDayArrive(delay: 0.32, rises: rises)
            Label {
                Text("Everything here stays on this phone.")
            } icon: {
                Image(systemName: "lock.fill")
            }
            .diInterfaceFont(.caption)
            .foregroundStyle(DIColor.textMuted)
            .frame(maxWidth: .infinity)
            .padding(.top, DISpacing.xs)
            .accessibilityElement(children: .combine)
        }
    }

    private func hero(_ proxy: ScrollViewProxy) -> some View {
        MyDayHero(
            day: chosenDay,
            // Kept on this phone only (More > Name).
            name: appState.settings.profile.name,
            hijriText: dependencies.hijri.hijriDateText(
                for: isToday ? Date() : noon(of: chosenDay),
                offsetDays: appState.settings.hijri.dayOffset,
                locale: locale,
                timeZone: appState.activePlace?.timeZone ?? .current
            ),
            practicesDone: store.markedCount(on: chosenDay),
            practicesTotal: store.practices.count,
            prayed: prayers.prayedCount(on: chosenDay),
            fast: store.fast(on: chosenDay),
            replay: returns,
            isOnScreen: onScreen,
            settled: introduced,
            onOpen: { part in
                if reduceMotion {
                    proxy.scrollTo(part, anchor: .top)
                } else {
                    withAnimation(.easeInOut(duration: 0.4)) {
                        proxy.scrollTo(part, anchor: .top)
                    }
                }
            }
        )
    }

    /// Noon of a day: far from either midnight, so the same date wherever
    /// the person's place is.
    private func noon(of day: Date) -> Date {
        calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
    }

    // MARK: Tasks

    private func save(_ task: DayTask) -> Bool {
        guard store.upsert(task) else { return false }
        refreshReminders()
        return true
    }

    private func prayerSchedule(on day: Date) -> PrayerDaySchedule? {
        MyDayPrayerTimes.schedule(on: day, dependencies: dependencies, appState: appState)
    }

    /// Reminders follow the prayer alerts' refresh, which schedules them in
    /// the right order within the 64-alert budget.
    private func refreshReminders() {
        Task { await appState.refreshScheduledNotificationsAndWidgets() }
    }

    // MARK: The day and its marks

    /// The page follows the day: left open over midnight, it shows the new
    /// day when the app comes forward again. A day chosen in the strip stays
    /// chosen while it is still within the reach.
    private func refreshToday() {
        let start = Calendar.current.startOfDay(for: Date())
        guard start != today else { return }
        let wasToday = calendar.isDate(chosenDay, inSameDayAs: today)
        today = start
        chosenDay = wasToday ? start : MyDayReach.clamped(chosenDay, today: start, calendar: calendar)
    }

    /// The prayer marks of every day in the strip (from the start of the
    /// oldest day's week, for the prayer card's week) and the streak, and
    /// what the app can see without being told (the day's Personal Zikr, the
    /// five prayers).
    private func load() async {
        let tracker = prayers.calendar
        let first = MyDayReach.firstEditableDay(today: today, calendar: tracker)
        var day = MyDayCalendar.weekStart(containing: first, calendar: tracker)
        var days: [Date] = []
        while day <= today {
            days.append(day)
            guard let next = tracker.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        await prayers.load(days: days)
        await prayers.readSummary()
        await PracticeAutoMarker.shared.refresh()
    }
}

// MARK: - Your Goals

/// Your Goals (owner's list of 9 December 2026, item 21): the chosen day's
/// goals, and on today those of the week ahead as well. Each has its tick,
/// its timing and its note; a tap opens it, and its menu (a long press) edits
/// or deletes it. A goal made from a suggestion with a passage of the Qur'an
/// opens that passage from its row. The + adds the person's own goal or one
/// of the suggested goals; the person's own are not limited in number.
@MainActor
struct MyDayTasksCard: View {
    enum Span: String, CaseIterable, Identifiable {
        /// The goals due on the chosen day, repeating ones among them.
        case daily = "Daily"
        /// The goals due on the seven days after today.
        case upcoming = "Upcoming"
        var id: String { rawValue }
    }

    let store: MyDayStore
    let day: Date
    let isToday: Bool
    let schedule: (Date) -> PrayerDaySchedule?
    /// A goal of the person's own, in the editor.
    let onAdd: () -> Void
    /// The suggested goals.
    let onSuggest: () -> Void
    let onOpen: (DayTask) -> Void
    /// A task was marked or deleted: its reminders follow.
    let onChanged: () -> Void
    let onSaveFailed: () -> Void

    @State private var span: Span = .daily
    @Environment(\.locale) private var locale

    var body: some View {
        let tasks = store.tasks(on: day)
        let done = tasks.filter { $0.isDone(on: day) }.count
        VStack(alignment: .leading, spacing: 12) {
            MyDayCardHeader(
                titleKey: "Your Goals",
                systemImage: "target",
                subtitle: tasks.isEmpty ? nil : Text("\(done) of \(tasks.count)"),
                value: done,
                subtitleIdentifier: "my-day-task-count"
            ) {
                MyDayAddGoalMenu(identifier: "my-day-add-task", onAddOwn: onAdd, onSuggest: onSuggest) {
                    MyDayRoundFace(systemImage: "plus")
                }
            }
            if isToday {
                DISegmentedControl(items: Span.allCases, title: { LocalizedStringKey($0.rawValue) }, selection: $span)
                    .accessibilityLabel(Text("Show"))
                    .accessibilityIdentifier("my-day-goal-span")
            }
            // A new identity for each span, so its list rises in afresh.
            lists
                .diAppear()
                .id(isToday ? span : .daily)
        }
        .myDayCard()
    }

    @ViewBuilder
    private var lists: some View {
        if isToday && span == .upcoming {
            upcomingList
        } else {
            dayList(day, header: nil, tasks: store.tasks(on: day))
        }
    }

    /// The week ahead: each goal under the first of the seven days after
    /// today it falls on.
    private var upcomingList: some View {
        let ahead = MyDayPlanner.upcoming(store.document.tasks, after: day)
        return VStack(alignment: .leading, spacing: 10) {
            if ahead.isEmpty {
                Text("Nothing planned.")
                    .diInterfaceFont(.subheadline)
                    .foregroundStyle(DIColor.textMuted)
                    .padding(.vertical, 4)
            }
            ForEach(ahead) { upcoming in
                dayList(
                    upcoming.day,
                    header: upcoming.day.formatted(.dateTime.weekday(.wide).day().month().locale(locale)),
                    tasks: upcoming.tasks
                )
            }
        }
    }

    private func dayList(_ listDay: Date, header: String?, tasks: [DayTask]) -> some View {
        let entries = MyDayPlanner.ordered(tasks, on: listDay, schedule: schedule(listDay))
        return VStack(alignment: .leading, spacing: 0) {
            if let header {
                Text(verbatim: header)
                    .diInterfaceFont(.caption, weight: .bold)
                    .foregroundStyle(TodayPalette.goldText)
                    .accessibilityAddTraits(.isHeader)
            }
            if entries.isEmpty {
                Group {
                    if header == nil && isToday {
                        Text("Nothing planned for today. Tap + to add a goal.")
                    } else {
                        Text("Nothing planned.")
                    }
                }
                .diInterfaceFont(.subheadline)
                .foregroundStyle(DIColor.textMuted)
                .padding(.vertical, 4)
            }
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                if index > 0 {
                    Rectangle()
                        .fill(TodayPalette.rowEdge)
                        .frame(height: 1)
                        .accessibilityHidden(true)
                }
                DayTaskRow(task: entry.task, time: entry.time, day: listDay) {
                    toggle(entry.task, on: listDay)
                } onOpen: {
                    onOpen(entry.task)
                }
                .contextMenu {
                    Button {
                        onOpen(entry.task)
                    } label: {
                        Label("Edit", systemImage: "pencil")
                    }
                    Button(role: .destructive) {
                        delete(entry.task)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
        }
    }

    private func toggle(_ task: DayTask, on taskDay: Date) {
        guard store.toggleDone(taskID: task.id, on: taskDay) else {
            onSaveFailed()
            return
        }
        DIHaptics.light()
        onChanged()
    }

    private func delete(_ task: DayTask) {
        guard store.delete(taskID: task.id) else {
            onSaveFailed()
            return
        }
        onChanged()
    }
}

/// One goal with its tick, timing and note. A goal made from a suggestion
/// with a passage of the Qur'an has the way to that passage at its end.
struct DayTaskRow: View {
    let task: DayTask
    let time: Date?
    let day: Date
    let onToggle: () -> Void
    let onOpen: () -> Void

    var body: some View {
        let done = task.isDone(on: day)
        HStack(spacing: DISpacing.sm) {
            Button(action: onToggle) {
                MyDayMarkCircle(marked: done, size: 26)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(DIPressableStyle())
            .accessibilityLabel(done ? Text("Mark as not done") : Text("Mark as done"))

            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: GoalSuggestions.shownTitle(of: task))
                        .diInterfaceFont(.body)
                        .strikethrough(done)
                        .foregroundStyle(done ? DIColor.textMuted : DIColor.textPrimary)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: DISpacing.xs) {
                        Text(verbatim: MyDayPlanner.timingText(task.timing, resolved: time))
                        if task.timing.prayer != nil, let time {
                            Text(verbatim: "· " + time.formatted(date: .omitted, time: .shortened))
                        }
                        if task.repeatRule != .never {
                            Image(systemName: "repeat")
                        }
                        if task.remind {
                            Image(systemName: "bell.fill")
                        }
                    }
                    .diInterfaceFont(.caption)
                    .foregroundStyle(DIColor.textMuted)
                }
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(DIPressableStyle())
            if let passage = GoalSuggestions.passage(of: task) {
                GoalPassageButton(passage: passage)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Private notes

/// The way to Private notes: one slim row. (Your Daily Personal Zikr lives in
/// the Zikr tab; the Personal Zikr practice leads there.)
struct MyDayNotesRow: View {
    var body: some View {
        NavigationLink {
            NotesView()
        } label: {
            HStack(spacing: DISpacing.sm) {
                TodayOrbIcon(systemImage: "note.text", diameter: 34)
                Text("Private notes")
                    .diInterfaceFont(.headline, weight: .bold)
                    .foregroundStyle(DIColor.textPrimary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: DISpacing.sm)
                Image(systemName: "chevron.forward")
                    .diInterfaceFont(.footnote, weight: .bold)
                    .foregroundStyle(TodayPalette.emerald)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .todayGlass(cornerRadius: 22)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityIdentifier("my-day-notes")
    }
}

/// The prayer times My Day reads for prayer-relative tasks: the person's own
/// place and calculation settings, so "after Fajr" means their Fajr.
enum MyDayPrayerTimes {
    @MainActor
    static func schedule(on day: Date, dependencies: AppDependencies, appState: AppState) -> PrayerDaySchedule? {
        guard let place = appState.activePlace else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = place.timeZone
        let components = calendar.dateComponents([.year, .month, .day], from: day)
        return dependencies.prayerCalculation.schedule(
            for: components,
            at: place,
            preferences: appState.settings.calculation
        )
    }
}
