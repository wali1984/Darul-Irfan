import SwiftUI

// The prayer tracker on My Day: the chosen day's five prayers as beads on a
// thread, that day's week (Saturday to Friday, closing on Jumu'ah) and the
// streak on the page itself, and the whole year one tap away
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
                    .diInterfaceFont(.caption, weight: .bold, wholeInkEvenWhenShrinking: true)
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
                .diInterfaceFont(.caption2, weight: .semibold, wholeInkEvenWhenShrinking: true)
                .foregroundStyle(DIColor.textMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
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
                .diInterfaceFont(.caption, wholeInkEvenWhenShrinking: true)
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

/// The prayer tracker on My Day: the chosen day's five prayers as beads, that
/// day's week under them and the streak. A tap on a bead moves its mark on,
/// as on the Prayer page; a tap on a day of the week chooses that day for the
/// whole page. The year, and several days marked at once, one tap away; what
/// the marks mean, behind the card's info button.
@MainActor
struct MyDayPrayerCard: View {
    let model: MyDayPrayerModel
    let day: Date
    let today: Date
    let editable: Bool
    /// The chosen day's prayer times at the person's place; nil with no place.
    let schedule: PrayerDaySchedule?
    let zoom: Namespace.ID
    /// The page's own: the week's capsule slides from this day's card to the
    /// next one's.
    var weekPill: Namespace.ID? = nil
    let onSelect: (Date) -> Void

    @State private var showsInfo = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let prayed = model.prayedCount(on: day)
        let complete = prayed == Prayer.obligatory.count
        let isToday = model.calendar.isDate(day, inSameDayAs: today)
        VStack(alignment: .leading, spacing: 16) {
            MyDayCardHeader(
                titleKey: "Prayer Tracker",
                systemImage: "sun.max",
                gold: complete,
                subtitle: Text("\(prayed) of 5 prayed"),
                value: prayed,
                subtitleIdentifier: "my-day-prayer-count",
                info: MyDayCardInfo(identifier: "my-day-prayer-info", open: { showsInfo = true })
            ) {
                NavigationLink {
                    PrayerYearTrackerView(model: model)
                        .myDayZoomDestination("prayer-year", in: zoom)
                } label: {
                    MyDayRoundFace(systemImage: "calendar")
                }
                .buttonStyle(DIPressableStyle())
                .accessibilityLabel(Text("The whole year"))
                .accessibilityIdentifier("my-day-prayer-year")
            }
            PrayerBeads(model: model, day: day, isToday: isToday, schedule: schedule, editable: editable)
            if complete && isToday {
                MyDayDoneLine(text: Text("MashaAllah — a full day of prayer. Keep going gently."))
            }
            MyDayPrayerWeek(model: model, day: day, today: today, pill: weekPill, onSelect: onSelect)
            if let summary = model.summary, summary.currentStreakDays > 0 {
                MyDayStreakChip(days: summary.currentStreakDays)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.85), value: complete)
        .myDayCard(finished: complete)
        .myDayZoomSource("prayer-year", in: zoom)
        .sheet(isPresented: $showsInfo) {
            NavigationStack {
                PrayerInfoSheet()
            }
            .presentationDetents([.medium, .large])
        }
    }
}

/// The chosen day's five prayers as beads on a thread: each its mark, large,
/// over its name and its time at the person's place. The thread between two
/// prayers both prayed turns gold. A tap moves a prayer's mark on (not marked,
/// prayed, in congregation, qaza, as on the Prayer page) and the bead springs;
/// a prayer of today whose time has not begun waits, dimmed, and the latest
/// one begun and not yet marked wears a gold ring. At the largest text sizes
/// the beads stand one under another.
@MainActor
struct PrayerBeads: View {
    let model: MyDayPrayerModel
    let day: Date
    let isToday: Bool
    let schedule: PrayerDaySchedule?
    let editable: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let beadSize: CGFloat = 46
    private static let beadTop: CGFloat = 6
    private static let spacing: CGFloat = 4

    var body: some View {
        let marks = Prayer.obligatory.map { model.completion(for: $0, on: day) }
        let current = currentPrayer
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 6) {
                ForEach(Prayer.obligatory) { prayer in
                    bead(prayer, emphasised: prayer == current, wide: true)
                }
            }
        } else {
            HStack(alignment: .top, spacing: Self.spacing) {
                ForEach(Prayer.obligatory) { prayer in
                    bead(prayer, emphasised: prayer == current, wide: false)
                }
            }
            .background(alignment: .top) {
                thread(marks)
            }
        }
    }

    /// On today, with the times known: the latest prayer whose time has
    /// begun, while it is not marked.
    private var currentPrayer: Prayer? {
        guard isToday, let schedule else { return nil }
        let now = model.now
        guard let begun = Prayer.obligatory.last(where: { (schedule.time(for: $0) ?? .distantFuture) <= now }) else {
            return nil
        }
        return model.completion(for: begun, on: day) == .unmarked ? begun : nil
    }

    private func timeText(_ prayer: Prayer) -> String? {
        guard let schedule, let time = schedule.time(for: prayer) else { return nil }
        let style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: schedule.location.timeZone)
        return time.formatted(style)
    }

    private func bead(_ prayer: Prayer, emphasised: Bool, wide: Bool) -> some View {
        let mark = model.completion(for: prayer, on: day)
        let open = editable && model.isLoaded(day) && model.canMark(prayer, on: day)
        let phases: [CGFloat] = reduceMotion ? [1] : [1, 1.2, 1]
        let time = timeText(prayer)
        let badge = PrayerMarkBadge(mark: mark, surface: .glass, size: wide ? 40 : Self.beadSize)
            .background {
                // The bead's own glass, so the thread passes behind it.
                Circle()
                    .fill(TodayPalette.glassFill)
                    .overlay(Circle().fill(mark == .unmarked ? TodayPalette.chipFill : Color.clear))
            }
            .overlay {
                // The prayer whose time it is, while it waits for its mark.
                if emphasised {
                    Circle()
                        .strokeBorder(TodayGradients.gold, lineWidth: 2.5)
                        .diBreathingGlow(color: DIColor.goldGlow, maxRadius: 8)
                        .transition(.opacity)
                }
            }
            .phaseAnimator(phases, trigger: mark) { content, scale in
                content.scaleEffect(scale)
            } animation: { _ in
                .spring(response: 0.26, dampingFraction: 0.55)
            }
        let name = Text(LocalizedStringKey(prayer.englishName))
            .diInterfaceFont(wide ? .body : .caption, weight: .bold, wholeInkEvenWhenShrinking: true)
            .foregroundStyle(DIColor.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        return Button {
            DIHaptics.soft()
            Task { await model.cycle(prayer, on: day) }
        } label: {
            Group {
                if wide {
                    HStack(spacing: DISpacing.sm) {
                        badge
                        name
                        Spacer(minLength: DISpacing.sm)
                        if let time {
                            Text(verbatim: time)
                                .diInterfaceFont(.body)
                                .monospacedDigit()
                                .foregroundStyle(DIColor.textMuted)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                    .background(TodayPalette.chipFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                } else {
                    VStack(spacing: 5) {
                        badge
                        name
                        if let time {
                            // A time alone: left to SwiftUI's drawing while it
                            // may shrink (WholeInkText.swift says why).
                            Text(verbatim: time)
                                .diInterfaceFont(.caption2, weight: .semibold)
                                .monospacedDigit()
                                .foregroundStyle(DIColor.textMuted)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                        }
                    }
                    .padding(.top, Self.beadTop)
                    .padding(.bottom, 4)
                    .frame(maxWidth: .infinity)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(DIPressableStyle())
        .disabled(!open)
        .opacity(open ? 1 : 0.45)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PrayerMarkText.accessibilityLabel(prayer: prayer, completion: mark))
        .accessibilityValue(time.map { Text(verbatim: $0) } ?? Text(verbatim: ""))
        .accessibilityHint(open ? Text("Double tap to change how this prayer is marked.") : Text("Its time has not begun."))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("my-day-prayer-" + prayer.rawValue)
    }

    /// The thread the beads hang on: a segment between each two neighbours,
    /// gold when both are prayed. Laid out as the beads are, so it follows
    /// them in Urdu too.
    private func thread(_ marks: [PrayerCompletion]) -> some View {
        GeometryReader { geometry in
            let count = CGFloat(marks.count)
            let column = max(0, (geometry.size.width - Self.spacing * (count - 1)) / count)
            HStack(spacing: 0) {
                Color.clear.frame(width: column / 2)
                ForEach(0..<max(0, marks.count - 1), id: \.self) { index in
                    let lit = marks[index].countsAsPrayed && marks[index + 1].countsAsPrayed
                    Capsule()
                        .fill(lit ? AnyShapeStyle(TodayGradients.gold) : AnyShapeStyle(TodayPalette.track))
                        .frame(width: column + Self.spacing, height: lit ? 3 : 2)
                        .shadow(color: lit ? DIColor.goldGlow.opacity(0.5) : Color.clear, radius: 3)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: lit)
                }
                Color.clear.frame(width: column / 2)
            }
            .frame(height: 3)
            .padding(.top, Self.beadTop + Self.beadSize / 2 - 1.5)
        }
        .accessibilityHidden(true)
    }
}

/// The chosen day's week, Saturday to Friday, closing on Jumu'ah: each day
/// with its date and its five prayers as dots, Fajr at the top. A tap chooses
/// that day for the whole page; a day after today, or older than the days
/// that can be changed (`MyDayReach`), is shown and not chosen. The chosen
/// day's emerald capsule slides to a day chosen in the same week (owner's
/// list of 9 December 2026, item 4); under Reduce Motion it does not move.
@MainActor
struct MyDayPrayerWeek: View {
    let model: MyDayPrayerModel
    let day: Date
    let today: Date
    /// What the capsule is matched in, from one day's card to the next; nil,
    /// it stands where it is.
    var pill: Namespace.ID? = nil
    let onSelect: (Date) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let calendar = model.calendar
        let pillID = MyDayPillID.week(
            dayKey: DayKey.make(from: day, timeZone: calendar.timeZone),
            weekKey: DayKey.make(from: MyDayCalendar.weekStart(containing: day, calendar: calendar), timeZone: calendar.timeZone),
            reduceMotion: reduceMotion
        )
        HStack(spacing: 4) {
            ForEach(MyDayCalendar.week(containing: day, calendar: calendar), id: \.self) { weekDay in
                column(weekDay, calendar: calendar, pillID: pillID)
            }
        }
    }

    private func column(_ weekDay: Date, calendar: Calendar, pillID: String) -> some View {
        let selected = calendar.isDate(weekDay, inSameDayAs: day)
        let isToday = calendar.isDate(weekDay, inSameDayAs: today)
        let open = MyDayReach.isEditable(weekDay, today: today, calendar: calendar)
        let jumuah = MyDayCalendar.isJumuah(weekDay, calendar: calendar)
        let back = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: weekDay), to: calendar.startOfDay(for: today)
        ).day ?? 0
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            DIHaptics.soft()
            onSelect(weekDay)
        } label: {
            VStack(spacing: 4) {
                Text(weekDay, format: .dateTime.weekday(.abbreviated))
                    .diInterfaceFont(.caption2, weight: .bold, wholeInkEvenWhenShrinking: true)
                    .foregroundStyle(selected ? Color.white.opacity(0.92) : (jumuah ? TodayPalette.goldText : DIColor.textMuted))
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                Text(weekDay, format: .dateTime.day())
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(selected ? Color.white : DIColor.textPrimary)
                VStack(spacing: 3) {
                    ForEach(Prayer.obligatory) { prayer in
                        Circle()
                            .fill(dot(model.completion(for: prayer, on: weekDay), selected: selected))
                            .frame(width: 6, height: 6)
                    }
                }
                .padding(.top, 1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background {
                if selected {
                    shape
                        .fill(TodayGradients.emerald)
                        .myDayMatched(pillID, in: pill)
                } else {
                    shape.fill(TodayPalette.chipFill)
                }
            }
            .overlay(shape.strokeBorder(isToday && !selected ? TodayPalette.accent : Color.clear, lineWidth: 1.5))
            .contentShape(shape)
        }
        .buttonStyle(DIPressableStyle())
        .disabled(!open)
        .opacity(open ? 1 : 0.4)
        .accessibilityLabel(Text(weekDay, format: .dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityValue(Text("\(model.prayedCount(on: weekDay)) of 5 prayed"))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("my-day-prayer-day-\(back)")
    }

    /// On the chosen day's emerald an empty dot is a pale one.
    private func dot(_ mark: PrayerCompletion, selected: Bool) -> Color {
        if selected && mark == .unmarked {
            return Color.white.opacity(0.35)
        }
        return PrayerMarkStyle.dot(mark)
    }
}

/// The current streak, as a small gold chip: shown while there is one,
/// never a count of what was missed.
struct MyDayStreakChip: View {
    let days: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "flame.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(TodayPalette.accent)
                .accessibilityHidden(true)
            Text("\(days)-day streak")
                .diInterfaceFont(.footnote, weight: .bold)
                .monospacedDigit()
                .foregroundStyle(TodayPalette.goldText)
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: days)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(TodayPalette.cardGlow.opacity(0.5), in: Capsule())
        .overlay(Capsule().stroke(TodayPalette.accent.opacity(0.45), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("my-day-prayer-streak")
    }
}

/// What the prayer card's marks mean, kept off the page: the four marks, how
/// a tap changes them, and that the record is the Prayer page's own.
struct PrayerInfoSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DISpacing.md) {
                Text("Tap a prayer to change its mark.")
                    .diInterfaceFont(.body)
                    .foregroundStyle(DIColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                PrayerMarksLegend()
                    .padding(16)
                    .todayGlass(cornerRadius: 22)
                VStack(alignment: .leading, spacing: 6) {
                    Text("A prayer marked here is marked everywhere in the app.")
                    Text("Every prayer you mark is a fresh beginning.")
                }
                .diInterfaceFont(.subheadline)
                .foregroundStyle(DIColor.textMuted)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(DISpacing.md)
        }
        .diScreenBackground()
        .navigationTitle("Prayer Tracker")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
                    .buttonStyle(DICompactButtonStyle())
                    .accessibilityIdentifier("prayer-info-done")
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

    /// Saturday first, as every calendar of My Day (`MyDayCalendar`).
    private var weekdaySymbols: [String] {
        var localized = calendar
        localized.locale = locale
        return MyDayCalendar.weekdaySymbols(calendar: localized)
    }

    private var monthGrid: some View {
        let cells = MyDayCalendar.cells(inMonth: shownMonth, calendar: calendar)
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
                .diInterfaceFont(.footnote, weight: .bold, wholeInkEvenWhenShrinking: true)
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
