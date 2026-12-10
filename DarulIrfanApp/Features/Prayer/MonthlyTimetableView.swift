import SwiftUI
import Observation

/// Computes and holds one month of prayer times for the timetable screen.
@Observable
@MainActor
final class MonthlyTimetableViewModel {
    struct DayRow: Identifiable, Equatable {
        /// Civil day key "yyyy-MM-dd" in the place's timezone.
        var id: String
        var date: Date
        var isToday: Bool
        var times: [Prayer: Date]
    }

    private let prayerCalculation: any PrayerCalculationServicing
    private let appState: AppState

    /// Any instant inside the displayed month.
    private(set) var monthReference: Date = Date()
    private(set) var days: [DayRow] = []
    private(set) var monthTitle: String = ""
    private(set) var shareText: String = ""

    init(dependencies: AppDependencies, appState: AppState) {
        self.prayerCalculation = dependencies.prayerCalculation
        self.appState = appState
    }

    var hasPlace: Bool { appState.activePlace != nil }

    var timeFormat: Date.FormatStyle {
        Date.FormatStyle(date: .omitted, time: .shortened, locale: LanguageManager.locale(for: appState.settings.language), timeZone: placeTimeZone)
    }

    var dayLabelFormat: Date.FormatStyle {
        Date.FormatStyle(locale: LanguageManager.locale(for: appState.settings.language), timeZone: placeTimeZone).day(.twoDigits).weekday(.abbreviated)
    }

    var accessibleDateFormat: Date.FormatStyle {
        Date.FormatStyle(date: .complete, time: .omitted, locale: LanguageManager.locale(for: appState.settings.language), timeZone: placeTimeZone)
    }

    private var placeTimeZone: TimeZone {
        appState.activePlace?.timeZone ?? TimeZone.current
    }

    func load() {
        rebuild()
    }

    func goToPreviousMonth() {
        shiftMonth(by: -1)
    }

    func goToNextMonth() {
        shiftMonth(by: 1)
    }

    func goToCurrentMonth() {
        monthReference = Date()
        rebuild()
    }

    private func shiftMonth(by value: Int) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = placeTimeZone
        if let shifted = calendar.date(byAdding: .month, value: value, to: monthReference) {
            monthReference = shifted
            rebuild()
        }
    }

    private func rebuild() {
        guard let place = appState.activePlace else {
            days = []
            monthTitle = ""
            shareText = ""
            return
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = place.timeZone
        let components = calendar.dateComponents([.year, .month], from: monthReference)
        guard let monthStart = calendar.date(from: components),
              let dayRange = calendar.range(of: .day, in: .month, for: monthStart) else {
            days = []
            return
        }
        let schedules = prayerCalculation.schedules(
            forDaysStarting: monthStart,
            days: dayRange.count,
            at: place,
            preferences: appState.settings.calculation
        )
        let todayKey = DayKey.make(from: Date(), timeZone: place.timeZone)
        days = schedules.compactMap { schedule in
            guard let date = calendar.date(from: schedule.date) else { return nil }
            let key = DayKey.make(from: date, timeZone: place.timeZone)
            return DayRow(id: key, date: date, isToday: key == todayKey, times: schedule.times)
        }
        monthTitle = monthStart.formatted(
            Date.FormatStyle(locale: LanguageManager.locale(for: appState.settings.language), timeZone: place.timeZone).month(.wide).year()
        )
        shareText = buildShareText(place: place)
    }

    private func buildShareText(place: PlaceCoordinate) -> String {
        var lines: [String] = []
        lines.append(String(localized: "Darul Irfan — prayer times for \(monthTitle)"))
        lines.append(place.name)
        lines.append("")
        // Names in the app's language, as the screen shows them.
        lines.append(Prayer.allCases.map { String(localized: String.LocalizationValue($0.englishName)) }.joined(separator: " · "))
        for row in days {
            let dayLabel = row.date.formatted(dayLabelFormat)
            let times = Prayer.allCases.compactMap { prayer -> String? in
                guard let time = row.times[prayer] else { return nil }
                return time.formatted(timeFormat)
            }.joined(separator: " · ")
            lines.append("\(dayLabel): \(times)")
        }
        lines.append("")
        let method = String(localized: String.LocalizationValue(appState.settings.calculation.method.englishName))
        lines.append(String(localized: "Method: \(method)"))
        return lines.joined(separator: "\n")
    }
}

/// Pushed from the Prayer tab: the full month of prayer times for the active
/// place, with month navigation and share/export as text.
struct MonthlyTimetableView: View {
    @State private var viewModel: MonthlyTimetableViewModel
    @Environment(\.layoutDirection) private var layoutDirection

    init(dependencies: AppDependencies, appState: AppState) {
        _viewModel = State(initialValue: MonthlyTimetableViewModel(dependencies: dependencies, appState: appState))
    }

    var body: some View {
        Group {
            if viewModel.hasPlace {
                ScrollView {
                    VStack(spacing: DISpacing.md) {
                        monthSwitcher
                        timetableCard
                    }
                    .padding(DISpacing.md)
                }
            } else {
                DIEmptyState(
                    systemImage: "calendar.badge.exclamationmark",
                    titleKey: "No timetable yet",
                    messageKey: "Set a location on the Prayer tab and the monthly timetable will appear here."
                )
            }
        }
        .diScreenBackground()
        .tint(DIColor.actionForeground)
        .navigationTitle("Monthly Timetable")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if viewModel.hasPlace {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: viewModel.shareText) {
                        Image(systemName: "square.and.arrow.up")
                            .foregroundStyle(DIColor.actionForeground)
                    }
                    .accessibilityLabel(Text("Share this month's timetable"))
                }
            }
        }
        .onAppear {
            viewModel.load()
        }
    }

    // MARK: - Month navigation

    private var monthSwitcher: some View {
        VStack(spacing: DISpacing.sm) {
            Text(viewModel.monthTitle)
                .diInterfaceFont(.headline, design: .serif)
                .foregroundStyle(DIColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            HStack {
                Button(action: viewModel.goToPreviousMonth) {
                    Image(systemName: "chevron.backward")
                }
                .buttonStyle(DICompactButtonStyle())
                .accessibilityLabel(Text("Previous month"))
                Spacer(minLength: DISpacing.sm)
                Button("Today", action: viewModel.goToCurrentMonth)
                    .buttonStyle(DICompactButtonStyle())
                Spacer(minLength: DISpacing.sm)
                Button(action: viewModel.goToNextMonth) {
                    Image(systemName: "chevron.forward")
                }
                .buttonStyle(DICompactButtonStyle())
                .accessibilityLabel(Text("Next month"))
            }
        }
    }

    // MARK: - Timetable grid

    private var timetableCard: some View {
        // The scroll view cuts at its own edge. In Urdu the first column's
        // words start at its leading (right) edge, and their first letters
        // reach past the line start: there the card's inset sits inside the
        // scroll view (`leadingRoom`). Every cell sits where it did, and the
        // scroll view cuts its trailing side where it did.
        DICard(padding: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(horizontalSpacing: DISpacing.md, verticalSpacing: DISpacing.xs) {
                    GridRow {
                        Text("Date")
                            .diInterfaceFont(.caption, weight: .semibold)
                            .foregroundStyle(DIColor.textMuted)
                            .gridColumnAlignment(.leading)
                        ForEach(Prayer.allCases) { prayer in
                            Text(LocalizedStringKey(prayer.englishName))
                                .diInterfaceFont(.caption, weight: .semibold)
                                .foregroundStyle(DIColor.textMuted)
                        }
                    }
                    Divider()
                        .overlay(DIColor.border)
                    ForEach(viewModel.days) { row in
                        GridRow {
                            Text(verbatim: row.date.formatted(viewModel.dayLabelFormat))
                                .accessibilityIdentifier(row.id.hasSuffix("-01") ? "timetable-first-day" : "timetable-day-\(row.id)")
                                .font(.caption.monospacedDigit().weight(row.isToday ? .bold : .regular))
                                .foregroundStyle(row.isToday ? DIColor.actionForeground : DIColor.textPrimary)
                                .gridColumnAlignment(.leading)
                            ForEach(Prayer.allCases) { prayer in
                                timeCell(row: row, prayer: prayer)
                            }
                        }
                    }
                }
                .padding(.vertical, DISpacing.xs)
                .padding(.leading, leadingRoom)
            }
            .padding(.leading, DISpacing.sm - leadingRoom)
            .padding([.vertical, .trailing], DISpacing.sm)
        }
    }

    /// How much of the card's leading inset sits inside the scroll view: all
    /// of it in a right-to-left layout from iOS 18, which draws the first
    /// letters whole (WholeInkText.swift); none elsewhere, so English and
    /// iOS 17 are drawn exactly as before.
    private var leadingRoom: CGFloat {
        guard #available(iOS 18.0, *) else { return 0 }
        return layoutDirection == .rightToLeft ? DISpacing.sm : 0
    }

    private func timeCell(row: MonthlyTimetableViewModel.DayRow, prayer: Prayer) -> some View {
        Group {
            if let time = row.times[prayer] {
                Text(verbatim: time.formatted(viewModel.timeFormat))
                    .accessibilityIdentifier(row.id.hasSuffix("-01") && prayer == .fajr ? "timetable-first-fajr" : "timetable-\(row.id)-\(prayer.rawValue)")
            } else {
                Text(verbatim: "—")
            }
        }
        .font(.caption.monospacedDigit().weight(row.isToday ? .semibold : .regular))
        .foregroundStyle(row.isToday ? DIColor.actionForeground : DIColor.textPrimary)
        .accessibilityLabel(
            Text(verbatim: row.date.formatted(viewModel.accessibleDateFormat))
            + Text(verbatim: ", ")
            + Text(LocalizedStringKey(prayer.englishName))
            + Text(verbatim: ", ")
            + Text(verbatim: row.times[prayer].map { $0.formatted(viewModel.timeFormat) } ?? "—")
        )
    }
}
