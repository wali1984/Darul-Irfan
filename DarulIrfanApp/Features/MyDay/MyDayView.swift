import Combine
import SwiftUI

/// My Day: the person's own day in one page (owner, 8 December 2026: "too
/// static and plain needs to be fully redesigned ... The order should be Self
/// Accountablity ... , Fasting record", with the prayer tracker added).
///
/// From the top: the day and three rings for what follows; Self-accountability
/// (today's practices, marked by a tap or by the app itself); the prayer
/// tracker (today's five prayers, the last seven days, the year one tap away);
/// the Fasting record (today's fast, suhoor and iftar); then the day's tasks,
/// timed by the clock or by the prayers ("after Fajr"), and the ways to
/// Private notes and to Your Daily Personal Zikr. Each part shows its own
/// content here and opens its full page. Works with no account and keeps
/// everything on this device.
@MainActor
struct MyDayView: View {
    let dependencies: AppDependencies
    let appState: AppState

    @State private var store = MyDayStore.shared
    /// The prayer tracker's marks: the Prayer page's own record.
    @State private var prayers: MyDayPrayerModel
    @State private var today = Calendar.current.startOfDay(for: Date())
    @State private var saveFailed = false
    @State private var editing: DayTask?
    @State private var isAdding = false
    @Namespace private var zoom
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(dependencies: AppDependencies, appState: AppState) {
        self.dependencies = dependencies
        self.appState = appState
        _prayers = State(initialValue: MyDayPrayerModel(dependencies: dependencies, appState: appState))
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: DISpacing.md) {
                    hero(proxy)
                        .diAppear()
                    MyDayPracticeCard(store: store, day: today, zoom: zoom, onSaveFailed: { saveFailed = true })
                        .id(MyDayPart.practices)
                        .myDayArrive(delay: 0.07)
                    MyDayPrayerCard(model: prayers, today: today, zoom: zoom)
                        .id(MyDayPart.prayers)
                        .myDayArrive(delay: 0.14)
                    MyDayFastingCard(
                        store: store,
                        today: today,
                        dependencies: dependencies,
                        appState: appState,
                        zoom: zoom,
                        onSaveFailed: { saveFailed = true }
                    )
                    .id(MyDayPart.fasting)
                    .myDayArrive(delay: 0.21)
                    tasksCard
                        .myDayArrive(delay: 0.28)
                    MyDayLinkTiles(dependencies: dependencies, appState: appState)
                        .myDayArrive(delay: 0.35)
                    Text("Your tasks, notes and fasts stay on this phone. They are not part of any account and are never sent anywhere.")
                        .diInterfaceFont(.caption)
                        .foregroundStyle(DIColor.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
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
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isAdding = true
                } label: {
                    Image(systemName: "plus")
                        .foregroundStyle(DIColor.actionForeground)
                }
                .accessibilityLabel("Add a task")
            }
        }
        .sheet(isPresented: $isAdding) {
            NavigationStack {
                DayTaskEditorView(task: nil, prayerSchedule: { prayerSchedule(on: $0) }) { task in save(task) }
            }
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
        }
        .task { await load() }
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

    // MARK: The head

    private func hero(_ proxy: ScrollViewProxy) -> some View {
        MyDayHero(
            today: today,
            hijriText: dependencies.hijri.hijriDateText(
                for: Date(),
                offsetDays: appState.settings.hijri.dayOffset,
                locale: locale,
                timeZone: appState.activePlace?.timeZone ?? .current
            ),
            practicesDone: store.markedCount(on: today),
            practicesTotal: store.practices.count,
            prayed: prayers.prayedCount(on: today),
            fast: store.fast(on: today),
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

    // MARK: Tasks

    private var tasksCard: some View {
        MyDayTasksCard(
            store: store,
            today: today,
            schedule: { prayerSchedule(on: $0) },
            onAdd: { isAdding = true },
            onOpen: { editing = $0 },
            onChanged: { refreshReminders() },
            onSaveFailed: { saveFailed = true }
        )
    }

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
    /// day when the app comes forward again.
    private func refreshToday() {
        let start = Calendar.current.startOfDay(for: Date())
        if start != today { today = start }
    }

    /// The prayer marks of the last seven days and the streak, and what the
    /// app can see without being told (the day's Personal Zikr, the prayers
    /// in congregation).
    private func load() async {
        await prayers.load(days: prayers.recentDays(7))
        await prayers.readSummary()
        await PracticeAutoMarker.shared.refresh()
    }
}

// MARK: - Tasks

/// The day's tasks, or the week's, on My Day: each with its done mark, its
/// timing and its note, opened by a tap and deleted from its menu (a long
/// press) or its own page.
@MainActor
struct MyDayTasksCard: View {
    enum Span: String, CaseIterable, Identifiable {
        case today = "Today"
        case week = "This week"
        var id: String { rawValue }
    }

    let store: MyDayStore
    let today: Date
    let schedule: (Date) -> PrayerDaySchedule?
    let onAdd: () -> Void
    let onOpen: (DayTask) -> Void
    /// A task was marked or deleted: its reminders follow.
    let onChanged: () -> Void
    let onSaveFailed: () -> Void

    @State private var span: Span = .today
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MyDayCardTitle(titleKey: "Tasks", systemImage: "checklist") {
                Button {
                    DIHaptics.soft()
                    onAdd()
                } label: {
                    Image(systemName: "plus")
                        .diInterfaceFont(.subheadline, weight: .bold)
                        .foregroundStyle(TodayPalette.emerald)
                        .frame(width: 44, height: 44)
                        .background(TodayPalette.chipFill, in: Circle())
                        .overlay(Circle().stroke(TodayPalette.glassEdge, lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(DIPressableStyle())
                .accessibilityLabel(Text("Add a task"))
                .accessibilityIdentifier("my-day-add-task")
            }
            DISegmentedControl(items: Span.allCases, title: { LocalizedStringKey($0.rawValue) }, selection: $span)
                .accessibilityLabel(Text("Show"))
            // A new identity for each span, so its list rises in afresh.
            lists
                .diAppear()
                .id(span)
        }
        .myDayCard()
    }

    @ViewBuilder
    private var lists: some View {
        switch span {
        case .today:
            dayList(today, header: nil)
        case .week:
            VStack(alignment: .leading, spacing: 10) {
                ForEach(weekDays, id: \.self) { day in
                    dayList(day, header: day.formatted(.dateTime.weekday(.wide).day().month().locale(locale)))
                }
            }
        }
    }

    private var weekDays: [Date] {
        let calendar = Calendar.current
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
    }

    private func dayList(_ day: Date, header: String?) -> some View {
        let entries = MyDayPlanner.ordered(store.tasks(on: day), on: day, schedule: schedule(day))
        return VStack(alignment: .leading, spacing: 0) {
            if let header {
                Text(verbatim: header)
                    .diInterfaceFont(.caption, weight: .bold)
                    .foregroundStyle(TodayPalette.goldText)
                    .accessibilityAddTraits(.isHeader)
            }
            if entries.isEmpty {
                Group {
                    if header == nil {
                        Text("Nothing planned for today. Tap + to add a task.")
                    } else {
                        Text("Nothing planned.")
                    }
                }
                .diInterfaceFont(.subheadline)
                .foregroundStyle(DIColor.textMuted)
                .padding(.vertical, 6)
            }
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                if index > 0 {
                    Rectangle()
                        .fill(TodayPalette.rowEdge)
                        .frame(height: 1)
                        .accessibilityHidden(true)
                }
                DayTaskRow(task: entry.task, time: entry.time, day: day) {
                    toggle(entry.task, on: day)
                } onOpen: {
                    onOpen(entry.task)
                }
                .contextMenu {
                    Button(role: .destructive) {
                        delete(entry.task)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
        }
    }

    private func toggle(_ task: DayTask, on day: Date) {
        guard store.toggleDone(taskID: task.id, on: day) else {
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

/// One task with its done mark, timing and note.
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
                    Text(verbatim: task.title)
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
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Notes and Personal Zikr

/// The ways to Private notes and to Your Daily Personal Zikr, side by side.
@MainActor
struct MyDayLinkTiles: View {
    let dependencies: AppDependencies
    let appState: AppState

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: DISpacing.sm))
            : AnyLayout(HStackLayout(alignment: .top, spacing: DISpacing.sm))
        layout {
            NavigationLink {
                NotesView()
            } label: {
                tile("Private notes", systemImage: "note.text")
            }
            .buttonStyle(DIPressableStyle())
            .accessibilityIdentifier("my-day-notes")
            NavigationLink {
                FocusTimerView(dependencies: dependencies, appState: appState)
            } label: {
                tile("Your Daily Personal Zikr", systemImage: "timer")
            }
            .buttonStyle(DIPressableStyle())
            .accessibilityIdentifier("my-day-personal-zikr")
        }
    }

    private func tile(_ titleKey: LocalizedStringKey, systemImage: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TodayOrbIcon(systemImage: systemImage, diameter: 38)
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .diInterfaceFont(.caption, weight: .bold)
                    .foregroundStyle(TodayPalette.emerald)
                    .accessibilityHidden(true)
            }
            Text(titleKey)
                .diInterfaceFont(.subheadline, weight: .bold)
                .foregroundStyle(DIColor.textPrimary)
                .multilineTextAlignment(.leading)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
        .todayGlass(cornerRadius: 22)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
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
