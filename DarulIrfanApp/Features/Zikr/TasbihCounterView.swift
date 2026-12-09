import SwiftUI

/// One tasbih counter — the delightful centerpiece of the Zikr section: a
/// large tap ring with a breathing gold glow, a spring "pop" on every count,
/// a gradient progress arc toward the optional target, and gentle haptics.
/// The counting logic and persistence live in the view model, untouched.
@MainActor
struct TasbihCounterView: View {
    private let showFullText: Bool
    /// A counter with no number set opens its editor once it is on the
    /// screen: Self-accountability's Istighfar and Durood Sharif, the first
    /// time (`PracticeCounters`).
    private let asksForTarget: Bool
    @State private var viewModel: TasbihCounterViewModel
    @State private var showResetDialog = false
    @State private var isEditing = false
    @State private var shortcutHelp = false
    @State private var isVisible = false
    @State private var askedForTarget = false
    @State private var countBump: CGFloat = 1.0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        counter: TasbihCounter,
        trackerRepository: any TrackerRepositoryProtocol,
        devotionalMetrics: DevotionalMetricsSyncService,
        showFullText: Bool = false,
        asksForTarget: Bool = false
    ) {
        self.showFullText = showFullText
        self.asksForTarget = asksForTarget
        _viewModel = State(initialValue: TasbihCounterViewModel(
            counter: counter,
            trackerRepository: trackerRepository,
            devotionalMetrics: devotionalMetrics
        ))
    }

    var body: some View {
        VStack(spacing: 0) {
            if viewModel.loadFailed {
                DIElevatedCard {
                    VStack(spacing: DISpacing.sm) {
                        Text("Unable to load counters").diInterfaceFont(.headline)
                        Button("Retry") { Task { await viewModel.refresh() } }
                            .buttonStyle(DISecondaryButtonStyle())
                    }
                }.padding(DISpacing.md)
            }
            if viewModel.saveFailed {
                DIElevatedCard {
                    VStack(alignment: .leading, spacing: DISpacing.sm) {
                        Text("Unable to save counter").diInterfaceFont(.headline)
                        Text("Your changes are still here. Please try saving again.")
                            .diInterfaceFont(.footnote).foregroundStyle(DIColor.textMuted)
                        Button("Retry") { Task { await viewModel.retrySave() } }
                            .buttonStyle(DISecondaryButtonStyle())
                            .disabled(viewModel.isRetryingSave)
                    }
                }
                .padding(DISpacing.md)
            }
            // Preserve the full-height tap target while allowing long preset
            // text and the ring to scroll above the fixed resource/control bar.
            GeometryReader { geometry in
                ScrollView {
                    Button {
                        viewModel.increment()
                    } label: {
                        VStack(spacing: DISpacing.lg) {
                            if showFullText {
                                Text.mushaf(verbatim: shownTitle, scale: 1)
                                    .foregroundStyle(DIColor.actionForeground)
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.horizontal, DISpacing.md)
                            }
                            if viewModel.saveFailed {
                                Text("\(viewModel.counter.count)")
                                    .font(.system(size: 44, weight: .light, design: .rounded).monospacedDigit())
                                    .foregroundStyle(DIColor.textPrimary)
                            } else {
                                countingRing
                            }
                            if viewModel.hasReachedTarget && !viewModel.saveFailed {
                                Label("Target reached — Alhamdulillah", systemImage: "sparkles")
                                    .diInterfaceFont(.subheadline, weight: .semibold)
                                    .foregroundStyle(DIColor.accent)
                                    .diGoldGlow(radius: 8, opacity: 0.4)
                                    .transition(reduceMotion ? .identity : .scale.combined(with: .opacity))
                            }
                            if !viewModel.saveFailed {
                                Text("Tap anywhere to count")
                                    .diInterfaceFont(.footnote)
                                    .foregroundStyle(DIColor.textMuted)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                        .contentShape(Rectangle())
                    }
                    .disabled(viewModel.loadFailed || viewModel.missing)
                    .buttonStyle(TasbihTapButtonStyle())
                    .accessibilityLabel("Add one count")
                    .accessibilityValue(Text("\(viewModel.counter.count)"))
                    .accessibilityIdentifier("tasbih-count")
                }
            }

            // No way to the Method of Zikr from a counter (owner, 9 December
            // 2026): the page is on the Zikr tab and under Discover.
            controlBar
                .padding(.top, DISpacing.sm)
                .disabled(viewModel.loadFailed || viewModel.missing)
        }
        .navigationTitle(showFullText ? String(localized: "Tasbih") : shownTitle)
        .navigationBarTitleDisplayMode(.inline)
        .diScreenBackground()
        .onChange(of: viewModel.counter.count) { _, _ in
            guard !reduceMotion else { return }
            withAnimation(.spring(response: 0.16, dampingFraction: 0.5)) { countBump = 1.10 }
            withAnimation(.spring(response: 0.34, dampingFraction: 0.6).delay(0.07)) { countBump = 1.0 }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.8), value: viewModel.hasReachedTarget)
        .onChange(of: reduceMotion) { _, reduced in
            if reduced {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { countBump = 1 }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { shortcutHelp = true } label: {
                    Label("Action button and Shortcuts", systemImage: "info.circle")
                }
                .buttonStyle(DICompactButtonStyle())
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") {
                    isEditing = true
                }
                .buttonStyle(DICompactButtonStyle())
                .disabled(viewModel.loadFailed || viewModel.missing)
                .accessibilityIdentifier("tasbih-counter-edit")
            }
        }
        .sheet(isPresented: $isEditing) {
            TasbihEditorView(counter: viewModel.counter) { updated in
                try await viewModel.apply(updated)
            }
        }
        .alert("Action button and Shortcuts", isPresented: $shortcutHelp) {
            Button("Done", role: .cancel) {}
        } message: {
            Text("In Shortcuts, create a shortcut using Darul Irfan's Add one Tasbih count action. On an iPhone with an Action button, choose that shortcut in Settings > Action Button > Shortcut. Keep this counter open, then press and hold the Action button to add one count. You can also run the shortcut without an Action button.")
        }
        .confirmationDialog(
            "Reset this counter?",
            isPresented: $showResetDialog,
            titleVisibility: .visible
        ) {
            Button("Reset") {
                Task { await viewModel.reset() }
            }
            Button("Keep counting", role: .cancel) {}
        } message: {
            Text("Your current count will be added to the lifetime total.")
        }
        .task { await viewModel.refresh() }
        .onChange(of: viewModel.missing) { _, missing in if missing { dismiss() } }
        .onAppear {
            isVisible = true
            if !isEditing && !showResetDialog && !shortcutHelp {
                TasbihShortcutTarget.install(viewModel)
            }
            askForTargetIfNeeded()
        }
        .onChange(of: isEditing || showResetDialog || shortcutHelp) { _, covered in
            if covered { TasbihShortcutTarget.remove(viewModel) }
            else if isVisible { TasbihShortcutTarget.install(viewModel) }
        }
        .onDisappear {
            isVisible = false
            TasbihShortcutTarget.remove(viewModel)
            viewModel.persistOnExit()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { viewModel.persistOnExit() }
            if phase == .active { Task { await viewModel.refresh() } }
        }
    }

    /// Once, a moment after the page is on the screen (so the sheet does not
    /// rise during the push): the editor, for a counter that has no number.
    private func askForTargetIfNeeded() {
        guard asksForTarget, !askedForTarget, viewModel.counter.target == nil else { return }
        askedForTarget = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard isVisible, !showResetDialog, !shortcutHelp, viewModel.counter.target == nil else { return }
            isEditing = true
        }
    }

    /// The counter's name: a practice's own counter follows the app's
    /// language until the person renames it (`PracticeCounters`).
    private var shownTitle: String {
        PracticeCounters.shownTitle(of: viewModel.counter)
    }

    // MARK: - Tap ring

    private var countingRing: some View {
        ZStack {
            // Soft aura that lifts the ring off the background.
            Circle()
                .fill(DIGradient.auraGold)
                .scaleEffect(0.96)
                .opacity(viewModel.hasReachedTarget ? 0.9 : 0.5)

            // Base track.
            Circle()
                .stroke(DIColor.border.opacity(0.7), lineWidth: 14)

            // Gradient progress arc toward the target.
            if viewModel.counter.target != nil {
                Circle()
                    .trim(from: 0, to: viewModel.progress)
                    .stroke(
                        AngularGradient(
                            colors: [Color(hex: 0xC6A253), Color(hex: 0xE9CE86), Color(hex: 0xFBCE54), Color(hex: 0xC6A253)],
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: 14, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .environment(\.layoutDirection, .leftToRight)
                    .diBreathingGlow(color: DIColor.goldGlow, maxRadius: 12)
                    .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.8), value: viewModel.progress)
            } else {
                // Open-ended: a quiet emerald ring so the surface still feels alive.
                Circle()
                    .stroke(DIColor.primary.opacity(0.35), lineWidth: 3)
                    .padding(9)
            }

            VStack(spacing: DISpacing.xs) {
                Text("\(viewModel.counter.count)")
                    .font(.system(size: 74, weight: .light, design: .rounded).monospacedDigit())
                    .foregroundStyle(DIColor.textPrimary)
                    .contentTransition(.numericText())
                    .scaleEffect(countBump)
                if let target = viewModel.counter.target {
                    Text("of \(target)")
                        .diInterfaceFont(.title3)
                        .foregroundStyle(DIColor.textMuted)
                } else {
                    Image(systemName: "circle.hexagongrid")
                        .diInterfaceFont(.subheadline)
                        .foregroundStyle(DIColor.accent.opacity(0.7))
                        .accessibilityHidden(true)
                }
            }
            .padding(DISpacing.lg)
        }
        .diBreathingGlow(color: viewModel.hasReachedTarget ? DIColor.goldGlow : DIColor.primary,
                         maxRadius: viewModel.hasReachedTarget ? 26 : 16)
        .padding(DISpacing.lg)
        .frame(maxWidth: 340)
        .aspectRatio(1, contentMode: .fit)
    }

    // MARK: - Controls

    private var controlBar: some View {
        HStack(spacing: DISpacing.md) {
            Button {
                viewModel.decrement()
            } label: {
                Image(systemName: "minus.circle")
                    .diInterfaceFont(.title2)
                    .foregroundStyle(DIColor.textMuted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Remove one count")
            .buttonStyle(DIPressableStyle())

            Spacer(minLength: 0)

            DIStatPill(icon: "infinity", value: "\(viewModel.lifetimeTotal)", label: "Lifetime")
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Lifetime total \(viewModel.lifetimeTotal)")

            Spacer(minLength: 0)

            Button {
                showResetDialog = true
            } label: {
                Image(systemName: "arrow.counterclockwise.circle")
                    .diInterfaceFont(.title2)
                    .foregroundStyle(DIColor.textMuted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Reset count")
            .buttonStyle(DIPressableStyle())
        }
        .padding(.horizontal, DISpacing.lg)
        .padding(.bottom, DISpacing.lg)
    }
}

// MARK: - Tap feedback style

private struct TasbihTapButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.55), value: configuration.isPressed)
    }
}
