import SwiftUI
import Observation

/// Loads the last 7/30 days of prayer log entries and the streak summary
/// for the history screen.
@Observable
@MainActor
final class PrayerTrackerDetailViewModel {
    enum Window: Int, CaseIterable, Identifiable {
        case week = 7
        case month = 30

        var id: Int { rawValue }
    }

    struct DayRow: Identifiable, Equatable {
        /// Civil day key "yyyy-MM-dd" in the user's timezone.
        var id: String
        var date: Date
        var isToday: Bool
        var completions: [Prayer: PrayerCompletion]
    }

    private let trackerRepository: any TrackerRepositoryProtocol

    var window: Window = .week
    private(set) var rows: [DayRow] = []
    private(set) var summary: PrayerStreakSummary?
    private(set) var hasAnyEntries = false
    private(set) var isLoading = true
    private(set) var failed = false
    private(set) var loadedWindow: Window?
    private var generation = 0

    init(trackerRepository: any TrackerRepositoryProtocol) {
        self.trackerRepository = trackerRepository
    }

    init(dependencies: AppDependencies, appState: AppState) {
        self.trackerRepository = dependencies.trackerRepository
        // appState is not needed here: tracker day keys use the user's own
        // timezone (DayKey default), matching how entries are recorded.
        _ = appState
    }

    func reload() async {
        generation += 1
        let request = generation
        let selectedWindow = window
        isLoading = true
        failed = false
        defer { if generation == request { isLoading = false } }
        let now = Date()
        let todayKey = DayKey.make(from: now)
        let keys = DayKey.trailing(selectedWindow.rawValue, endingAt: now)
        do {
            let entries = try await trackerRepository.prayerLog(dayKeys: keys)
            var byDay: [String: [Prayer: PrayerCompletion]] = [:]
            for entry in entries {
                byDay[entry.dayKey, default: [:]][entry.prayer] = entry.completion
            }
            let calendar = Calendar.current
            let newestFirst = Array(keys.reversed())
            var builtRows: [DayRow] = []
            for (index, key) in newestFirst.enumerated() {
                guard let date = calendar.date(byAdding: .day, value: -index, to: now) else { continue }
                builtRows.append(
                    DayRow(
                        id: key,
                        date: date,
                        isToday: key == todayKey,
                        completions: byDay[key] ?? [:]
                    )
                )
            }
            let loadedSummary = try await trackerRepository.streakSummary(
                endingAt: todayKey,
                windowDays: selectedWindow.rawValue
            )
            try Task.checkCancellation()
            guard generation == request, selectedWindow == window else { return }
            rows = builtRows
            hasAnyEntries = entries.contains { $0.completion != .unmarked }
            summary = loadedSummary
            loadedWindow = selectedWindow
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, generation == request, selectedWindow == window else { return }
            failed = true
        }
    }
}

/// Pushed from the Prayer tab: the last 7/30 days of the prayer tracker as a
/// grid, plus a gentle streak summary. Marking prayers happens on the
/// dashboard; this screen is for reflection.
struct PrayerTrackerDetailView: View {
    private let dependencies: AppDependencies
    private let appState: AppState
    @State private var viewModel: PrayerTrackerDetailViewModel
    @State private var attempt = 0
    @Environment(\.layoutDirection) private var layoutDirection

    init(dependencies: AppDependencies, appState: AppState) {
        self.dependencies = dependencies
        self.appState = appState
        _viewModel = State(initialValue: PrayerTrackerDetailViewModel(dependencies: dependencies, appState: appState))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DISpacing.md) {
                DISegmentedControl(
                    items: PrayerTrackerDetailViewModel.Window.allCases,
                    title: { $0 == .week ? "Last 7 Days" : "Last 30 Days" },
                    selection: $viewModel.window
                )

                if viewModel.failed {
                    Text("The action could not be completed. Check your connection and try again.").diInterfaceFont(.callout)
                    Button("Retry") { attempt += 1 }
                        .buttonStyle(DISecondaryButtonStyle())
                        .disabled(viewModel.isLoading)
                }
                if viewModel.isLoading { ProgressView().frame(maxWidth: .infinity) }
                if viewModel.loadedWindow == viewModel.window {
                    if let summary = viewModel.summary { summaryCard(summary) }
                    if !viewModel.hasAnyEntries {
                        DIEmptyState(
                            systemImage: "circle.dashed",
                            titleKey: "No prayers marked yet",
                            messageKey: "Tap the circles on the Prayer tab to record each prayer \u{2014} gently, at your own pace."
                        )
                    } else { historyCard }
                }

                legendCard

                // The same record a year back, month by month, where several
                // days can be marked together (My Day's tracker).
                NavigationLink {
                    PrayerYearTrackerView(dependencies: dependencies, appState: appState)
                } label: {
                    TodayPill(titleKey: "The whole year", systemImage: "calendar", kind: .glass, expands: true)
                }
                .buttonStyle(DIPressableStyle())
                .accessibilityIdentifier("prayer-history-year")
            }
            .padding(DISpacing.md)
        }
        .diScreenBackground()
        .navigationTitle("Prayer History")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(viewModel.window.rawValue):\(attempt)") {
            await viewModel.reload()
        }
        // A mark made on the year's page shows here on the way back.
        .onReceive(NotificationCenter.default.publisher(for: .devotionalMarksChanged)) { _ in
            attempt += 1
        }
    }

    // MARK: - Summary

    private func summaryCard(_ summary: PrayerStreakSummary) -> some View {
        DICard {
            VStack(alignment: .leading, spacing: DISpacing.md) {
                HStack(spacing: DISpacing.sm) {
                    statBlock(
                        value: Text("\(summary.currentStreakDays)"),
                        label: Text("Current streak")
                    )
                    statBlock(
                        value: Text("\(summary.bestStreakDays)"),
                        label: Text("Best streak")
                    )
                    statBlock(
                        value: Text(summary.completionRate, format: .percent.precision(.fractionLength(0))),
                        label: Text("Prayers marked")
                    )
                }
                gentleLine(summary)
            }
        }
    }

    private func statBlock(value: Text, label: Text) -> some View {
        VStack(spacing: DISpacing.xs) {
            value
                .font(.title2.weight(.semibold).monospacedDigit())
                .foregroundStyle(DIColor.primary)
            label
                .diInterfaceFont(.caption)
                .foregroundStyle(DIColor.textMuted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func gentleLine(_ summary: PrayerStreakSummary) -> some View {
        if summary.currentStreakDays >= 2 {
            Text("MashaAllah — \(summary.currentStreakDays) days of consistent prayer.")
                .diInterfaceFont(.footnote)
                .foregroundStyle(DIColor.primary)
        } else if summary.currentStreakDays == 1 {
            Text("MashaAllah — a full day of prayer. Keep going gently.")
                .diInterfaceFont(.footnote)
                .foregroundStyle(DIColor.primary)
        } else {
            Text("Every prayer you mark is a fresh beginning.")
                .diInterfaceFont(.footnote)
                .foregroundStyle(DIColor.textMuted)
        }
    }

    // MARK: - History grid

    private var historyCard: some View {
        // The scroll view cuts at its own edge. In Urdu the first column's
        // words start at its leading (right) edge, and their first letters
        // reach past the line start: there the card's inset sits inside the
        // scroll view (`leadingRoom`). Every cell sits where it did, and the
        // scroll view cuts its trailing side where it did.
        DICard(padding: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(horizontalSpacing: DISpacing.sm, verticalSpacing: DISpacing.sm) {
                    GridRow {
                        Text("Day")
                            .diInterfaceFont(.caption2, weight: .semibold)
                            .foregroundStyle(DIColor.textMuted)
                            .gridColumnAlignment(.leading)
                        ForEach(Prayer.obligatory) { prayer in
                            Text(LocalizedStringKey(prayer.englishName))
                                .diInterfaceFont(.caption2, weight: .semibold)
                                .foregroundStyle(DIColor.textMuted)
                                .lineLimit(1)
                        }
                    }
                    Divider()
                        .overlay(DIColor.border)
                    ForEach(viewModel.rows) { row in
                        GridRow {
                            Text(row.date, format: dayLabelFormat)
                                .font(.caption.monospacedDigit().weight(row.isToday ? .bold : .regular))
                                .foregroundStyle(row.isToday ? DIColor.primary : DIColor.textPrimary)
                                .gridColumnAlignment(.leading)
                            ForEach(Prayer.obligatory) { prayer in
                                completionCell(
                                    prayer: prayer,
                                    completion: row.completions[prayer] ?? .unmarked
                                )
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

    private var dayLabelFormat: Date.FormatStyle {
        Date.FormatStyle().day(.twoDigits).weekday(.abbreviated)
    }

    private func completionCell(prayer: Prayer, completion: PrayerCompletion) -> some View {
        ZStack {
            Circle()
                .fill(PrayerTrackerPalette.fill(for: completion))
            Circle()
                .strokeBorder(PrayerTrackerPalette.stroke(for: completion), lineWidth: 1)
        }
        .frame(width: 18, height: 18)
        .accessibilityLabel(cellAccessibilityLabel(prayer: prayer, completion: completion))
    }

    private func cellAccessibilityLabel(prayer: Prayer, completion: PrayerCompletion) -> Text {
        // The name in the app's language: the English one was read out as is.
        let name = String(localized: String.LocalizationValue(prayer.englishName))
        switch completion {
        case .unmarked: return Text("\(name): not marked")
        case .prayed: return Text("\(name): prayed")
        case .jamaat: return Text("\(name): prayed in congregation")
        case .qaza: return Text("\(name): marked as Qaza")
        }
    }

    // MARK: - Legend

    private var legendCard: some View {
        DICard {
            VStack(alignment: .leading, spacing: DISpacing.sm) {
                legendRow(completion: .prayed, label: Text("Prayed"))
                legendRow(completion: .jamaat, label: Text("Prayed in congregation (Jamaat)"))
                legendRow(completion: .qaza, label: Text("Qaza — to make up later, in your own time"))
                legendRow(completion: .unmarked, label: Text("Not marked"))
            }
        }
    }

    private func legendRow(completion: PrayerCompletion, label: Text) -> some View {
        HStack(spacing: DISpacing.sm) {
            ZStack {
                Circle()
                    .fill(PrayerTrackerPalette.fill(for: completion))
                Circle()
                    .strokeBorder(PrayerTrackerPalette.stroke(for: completion), lineWidth: 1)
            }
            .frame(width: 14, height: 14)
            .accessibilityHidden(true)
            label
                .diInterfaceFont(.footnote)
                .foregroundStyle(DIColor.textPrimary)
        }
    }
}
