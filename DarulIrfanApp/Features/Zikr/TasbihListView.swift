import SwiftUI

/// Personal tasbih counters plus the trailing-week daily zikr habit strip.
/// Reached from both the Zikr section and the Companion hub.
@MainActor
struct TasbihListView: View {
    @State private var viewModel: TasbihListViewModel
    @State private var isCreating = false
    @State private var editingCounter: TasbihCounter?
    @State private var counterPendingDeletion: TasbihCounter?
    @State private var deleteFailed = false
    private let trackerRepository: any TrackerRepositoryProtocol
    private let devotionalMetrics: DevotionalMetricsSyncService

    init(
        trackerRepository: any TrackerRepositoryProtocol,
        devotionalMetrics: DevotionalMetricsSyncService
    ) {
        self.trackerRepository = trackerRepository
        self.devotionalMetrics = devotionalMetrics
        _viewModel = State(initialValue: TasbihListViewModel(
            trackerRepository: trackerRepository,
            devotionalMetrics: devotionalMetrics
        ))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DISpacing.lg) {
                PersonalZikrLink()
                MethodOfZikrLink()
                DISectionHeader(titleKey: "Daily Habit", systemImage: "calendar")
                ZikrHabitStripCard(days: viewModel.habitDays)
                    .diAppear()

                DISectionHeader(titleKey: "Counters", systemImage: "hand.tap")
                if viewModel.loadFailed {
                    DICard {
                        VStack(alignment: .leading, spacing: DISpacing.sm) {
                            Text("Unable to load counters").diInterfaceFont(.headline)
                            Text("Please try again to read your saved counters.")
                                .diInterfaceFont(.footnote).foregroundStyle(DIColor.textMuted)
                            Button("Retry") { Task { await viewModel.load() } }
                                .buttonStyle(DISecondaryButtonStyle())
                        }
                    }
                }
                if !viewModel.isLoaded { ProgressView().frame(maxWidth: .infinity) }
                if viewModel.isLoaded && !viewModel.loadFailed && viewModel.counters.isEmpty {
                    DIElevatedCard {
                        DIEmptyState(
                            systemImage: "hand.tap",
                            titleKey: "No counters yet",
                            messageKey: "Create a tasbih counter to begin counting your personal zikr. Tap the plus button above to add one."
                        )
                        .diOctagramWatermark(size: 200, opacity: 0.06)
                    }
                    .diAppear(delay: 0.05)
                } else {
                    ForEach(Array(viewModel.counters.enumerated()), id: \.element.id) { index, counter in
                        DIElevatedCard {
                            HStack(spacing: DISpacing.sm) {
                                NavigationLink {
                                    TasbihCounterView(
                                        counter: counter,
                                        trackerRepository: trackerRepository,
                                        devotionalMetrics: devotionalMetrics
                                    )
                                } label: {
                                    TasbihCounterRow(counter: counter)
                                }
                                .buttonStyle(DIPressableStyle())
                                .contextMenu { counterActions(counter) }
                                Menu { counterActions(counter) } label: {
                                    Image(systemName: "ellipsis.circle")
                                        .diInterfaceFont(.title3)
                                        .foregroundStyle(DIColor.actionForeground)
                                        .frame(width: 44, height: 44)
                                        .background(DIColor.accent.opacity(0.12), in: Circle())
                                }
                                .accessibilityLabel(Text("Counter options: \(PracticeCounters.shownTitle(of: counter))"))
                            }
                        }
                        .diAppear(delay: 0.05 + 0.05 * Double(index))
                    }
                }
            }
            .padding(DISpacing.md)
            .diResponsiveWidth()
        }
        .navigationTitle("Tasbih")
        .diScreenBackground()
        .tint(DIColor.actionForeground)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isCreating = true
                } label: {
                    Image(systemName: "plus")
                        .foregroundStyle(DIColor.actionForeground)
                }
                .accessibilityLabel("New counter")
                .accessibilityIdentifier("tasbih-new-counter")
            }
        }
        .onAppear {
            Task { await viewModel.load() }
        }
        .sheet(isPresented: $isCreating) {
            TasbihEditorView(counter: nil) { newCounter in
                try await viewModel.save(newCounter)
            }
        }
        .sheet(item: $editingCounter) { counter in
            TasbihEditorView(counter: counter) { updated in
                try await viewModel.save(updated)
            }
        }
        .confirmationDialog(
            "Delete this counter?",
            isPresented: deletionDialogBinding,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let counter = counterPendingDeletion {
                    Task {
                        do { try await viewModel.delete(counter) }
                        catch { deleteFailed = true }
                    }
                }
                counterPendingDeletion = nil
            }
            Button("Keep", role: .cancel) {
                counterPendingDeletion = nil
            }
        } message: {
            Text("Its counts will be removed. This cannot be undone.")
        }
        .alert("Unable to delete counter", isPresented: $deleteFailed) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("The counter was not removed. Please try again.")
        }
    }

    @ViewBuilder private func counterActions(_ counter: TasbihCounter) -> some View {
        Button { editingCounter = counter } label: { Label("Edit", systemImage: "pencil") }
        Button(role: .destructive) { counterPendingDeletion = counter } label: { Label("Delete", systemImage: "trash") }
    }

    private var deletionDialogBinding: Binding<Bool> {
        Binding(
            get: { counterPendingDeletion != nil },
            set: { isPresented in
                if !isPresented { counterPendingDeletion = nil }
            }
        )
    }
}

// MARK: - Counter row

private struct TasbihCounterRow: View {
    let counter: TasbihCounter

    private var progress: Double {
        guard let target = counter.target, target > 0 else { return 0 }
        return min(1.0, Double(counter.count) / Double(target))
    }

    var body: some View {
        HStack(spacing: DISpacing.md) {
            countRing
            VStack(alignment: .leading, spacing: DISpacing.xs) {
                // A practice's own counter is named in the app's language.
                Text(verbatim: PracticeCounters.shownTitle(of: counter))
                    .diInterfaceFont(.headline, design: .serif)
                    .foregroundStyle(DIColor.textPrimary)
                if let target = counter.target {
                    DIPillBadge(text: String(localized: "Target \(target)"), color: DIColor.accent)
                } else {
                    DIPillBadge(text: String(localized: "Open-ended"))
                }
                Text("Lifetime: \(counter.lifetimeCount + counter.count)")
                    .diInterfaceFont(.caption)
                    .foregroundStyle(DIColor.textMuted)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward")
                .diInterfaceFont(.footnote)
                .foregroundStyle(DIColor.textMuted)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private var countRing: some View {
        ZStack {
            Circle()
                .stroke(DIColor.border.opacity(0.6), lineWidth: 4)
            if counter.target != nil {
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(
                        AngularGradient(colors: [DIColor.accent, DIColor.goldGlow, DIColor.accent], center: .center),
                        style: StrokeStyle(lineWidth: 4, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .environment(\.layoutDirection, .leftToRight)
            }
            Text("\(counter.count)")
                .font(.system(.title3, design: .rounded).weight(.medium).monospacedDigit())
                .foregroundStyle(DIColor.actionForeground)
        }
        .frame(width: 52, height: 52)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Current count: \(counter.count)"))
    }
}

// MARK: - Habit strip

private struct ZikrHabitStripCard: View {
    let days: [ZikrHabitDayItem]
    @Environment(\.locale) private var locale

    /// Trailing consecutive days (ending today) with at least one completion.
    private var currentStreak: Int {
        var streak = 0
        for day in days.reversed() {
            if day.completedCount > 0 { streak += 1 } else { break }
        }
        return streak
    }

    private var weekTotal: Int {
        days.reduce(0) { $0 + $1.completedCount }
    }

    var body: some View {
        DIElevatedCard(tint: DIColor.sandstone) {
            VStack(alignment: .leading, spacing: DISpacing.md) {
                HStack {
                    Text("Daily Zikr Habit")
                        .diInterfaceFont(.headline, design: .serif)
                        .foregroundStyle(DIColor.textPrimary)
                    Spacer(minLength: 0)
                    DIStatPill(icon: "flame.fill", value: "\(currentStreak)", label: "Day streak")
                }

                HStack(spacing: DISpacing.sm) {
                    ForEach(days) { day in
                        VStack(spacing: DISpacing.xs) {
                            Text(day.date.formatted(Date.FormatStyle(locale: locale).weekday(.abbreviated)))
                                .diInterfaceFont(.caption2)
                                .foregroundStyle(DIColor.textMuted)
                            ZStack {
                                Circle()
                                    .fill(day.completedCount > 0
                                          ? AnyShapeStyle(DIGradient.emerald)
                                          : AnyShapeStyle(DIColor.border.opacity(0.4)))
                                    .frame(width: 36, height: 36)
                                if day.completedCount > 0 {
                                    Circle()
                                        .strokeBorder(DIColor.accent.opacity(0.6), lineWidth: 1)
                                        .frame(width: 36, height: 36)
                                    Text("\(day.completedCount)")
                                        .diInterfaceFont(.caption, weight: .bold)
                                        .foregroundStyle(DIColor.onPrimary)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text("\(day.date.formatted(date: .abbreviated, time: .omitted)): \(day.completedCount) completed"))
                    }
                }

                Text("\(weekTotal) completed this week. Each time a counter reaches its target, that day is marked here.")
                    .diInterfaceFont(.caption)
                    .foregroundStyle(DIColor.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
