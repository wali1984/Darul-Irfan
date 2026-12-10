import SwiftUI

// Your Goals' own pieces (owner's list of 9 December 2026, item 21): the way
// to add a goal, the suggested goals with what each rests on, and a goal's
// way straight to its passage in the Qur'an reader. Every reference opens in
// the app. Nothing here leaves the phone.

// MARK: - Adding

/// "Add a goal": a goal of the person's own, in the editor, or one of the
/// suggested goals.
struct MyDayAddGoalMenu<Face: View>: View {
    let identifier: String
    let onAddOwn: () -> Void
    let onSuggest: () -> Void
    @ViewBuilder let face: () -> Face

    var body: some View {
        Menu {
            Button {
                onAddOwn()
            } label: {
                Label("Your own goal", systemImage: "square.and.pencil")
            }
            .accessibilityIdentifier("my-day-add-own-goal")
            Button {
                onSuggest()
            } label: {
                Label("Suggested goals", systemImage: "lightbulb")
            }
            .accessibilityIdentifier("my-day-suggested-goals")
        } label: {
            face()
        }
        .accessibilityLabel(Text("Add a goal"))
        .accessibilityIdentifier(identifier)
    }
}

// MARK: - The way to the Qur'an

/// A goal's way straight to its passage in the Qur'an reader (owner, 9
/// December 2026: "with direct link to Quran"). VoiceOver names the passage.
struct GoalPassageButton: View {
    let passage: QuranPassage

    @Environment(\.locale) private var locale

    var body: some View {
        Button {
            DIHaptics.soft()
            GoalSuggestions.open(passage)
        } label: {
            MyDayRoundFace(systemImage: "book")
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityLabel(Text(verbatim: GoalSuggestions.openLabel(for: passage, urdu: DIBrand.readsUrdu(locale))))
        .accessibilityIdentifier("my-day-goal-quran-\(passage.surah)-\(passage.first)")
    }
}

// MARK: - The suggested goals

/// The suggested goals: up to five not on the person's list yet, each with
/// how often it falls, what it rests on (each opened in the app: a passage
/// in the Qur'an reader, a narration in its collection, a book at its page)
/// and Add. An added one leaves the list and the next takes its place.
@MainActor
struct GoalSuggestionsSheet: View {
    let store: MyDayStore
    let dependencies: AppDependencies
    let appState: AppState
    /// A goal was added: its reminders follow.
    let onAdded: () -> Void

    @State private var names = GoalReferenceNames.shared
    @State private var saveFailed = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let offered = GoalSuggestions.offered(in: store.document)
        ScrollView {
            VStack(alignment: .leading, spacing: DISpacing.md) {
                if !names.isLoaded {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, DISpacing.xl)
                } else if offered.isEmpty {
                    Text("Every suggested goal is on your list.")
                        .diInterfaceFont(.subheadline)
                        .foregroundStyle(DIColor.textMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("goal-suggestions-none")
                } else {
                    ForEach(offered) { suggestion in
                        GoalSuggestionRow(
                            suggestion: suggestion,
                            names: names,
                            dependencies: dependencies,
                            appState: appState,
                            openQuran: { open($0) },
                            onAdd: { add(suggestion) }
                        )
                        .transition(rowTransition)
                    }
                }
            }
            .padding(DISpacing.md)
            .diResponsiveWidth()
        }
        .diScreenBackground()
        .navigationTitle(Text("Suggested goals"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
                    .accessibilityIdentifier("goal-suggestions-done")
            }
        }
        .alert("Could not save. Please try again.", isPresented: $saveFailed) {
            Button("OK", role: .cancel) { }
        }
        .task { await names.load() }
    }

    /// An added suggestion steps out and the next comes up; under Reduce
    /// Motion they fade.
    private var rowTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .move(edge: .bottom).combined(with: .opacity),
            removal: .scale(scale: 0.96).combined(with: .opacity)
        )
    }

    private func add(_ suggestion: GoalSuggestion) {
        let goal = GoalSuggestions.goal(from: suggestion)
        let saved = withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.86)) {
            store.upsert(goal)
        }
        guard saved else {
            saveFailed = true
            return
        }
        DIHaptics.light()
        onAdded()
    }

    /// The reader is on the Read tab: the sheet goes first, so the tab's
    /// move is not hidden behind it.
    private func open(_ passage: QuranPassage) {
        DIHaptics.soft()
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            GoalSuggestions.open(passage)
        }
    }
}

/// One suggested goal: its name, how often it falls, what it rests on, and
/// Add.
@MainActor
struct GoalSuggestionRow: View {
    let suggestion: GoalSuggestion
    let names: GoalReferenceNames
    let dependencies: AppDependencies
    let appState: AppState
    let openQuran: (QuranPassage) -> Void
    let onAdd: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DISpacing.sm) {
            VStack(alignment: .leading, spacing: 4) {
                Text(LocalizedStringKey(suggestion.title))
                    .diInterfaceFont(.headline, weight: .bold)
                    .foregroundStyle(DIColor.textPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Label {
                    Text(LocalizedStringKey(suggestion.frequency.title))
                } icon: {
                    Image(systemName: "repeat")
                        .accessibilityHidden(true)
                }
                .diInterfaceFont(.caption, weight: .semibold)
                .foregroundStyle(TodayPalette.goldText)
            }
            GoalReferenceLine(
                suggestion: suggestion,
                names: names,
                dependencies: dependencies,
                appState: appState,
                openQuran: openQuran
            )
            HStack {
                Spacer(minLength: 0)
                Button(action: onAdd) {
                    Label("Add", systemImage: "plus")
                }
                .buttonStyle(DICompactButtonStyle())
                .accessibilityLabel(Text("Add") + Text(verbatim: ": ") + Text(LocalizedStringKey(suggestion.title)))
                .accessibilityIdentifier("goal-suggestion-add-\(suggestion.id)")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .todayGlass(cornerRadius: 22)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("goal-suggestion-\(suggestion.id)")
    }
}

/// What a suggestion rests on, the Qur'an first, as "Qur'an 2:261 · Sahih
/// Muslim 2588": on one line while it fits, otherwise one under another.
@MainActor
struct GoalReferenceLine: View {
    let suggestion: GoalSuggestion
    let names: GoalReferenceNames
    let dependencies: AppDependencies
    let appState: AppState
    let openQuran: (QuranPassage) -> Void

    @Environment(\.locale) private var locale

    /// A reference with the name it is shown by.
    private struct Shown: Identifiable {
        let reference: GoalReference
        let label: String
        var id: GoalReference { reference }
    }

    var body: some View {
        let shown: [Shown] = suggestion.references.compactMap { reference in
            guard let text = name(of: reference) else { return nil }
            return Shown(reference: reference, label: text)
        }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        Text(verbatim: "·")
                            .diInterfaceFont(.footnote, weight: .bold)
                            .foregroundStyle(DIColor.textMuted)
                            .accessibilityHidden(true)
                    }
                    link(item.reference, label: item.label)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(shown) { item in
                    link(item.reference, label: item.label)
                }
            }
        }
    }

    /// A reference as the app names it in the language in use; nil while
    /// the collection's or the book's name is not known.
    private func name(of reference: GoalReference) -> String? {
        let urdu = DIBrand.readsUrdu(locale)
        switch reference {
        case .quran(let passage):
            return passage.reference()
        case .hadith(let hadith):
            return hadith.reference(in: names.collections[hadith.bookID], urdu: urdu)
        case .book(let page):
            return page.reference(in: names.works[page.bookID], urdu: urdu)
        }
    }

    private func link(_ reference: GoalReference, label: String) -> some View {
        GoalReferenceLink(
            reference: reference,
            label: label,
            dependencies: dependencies,
            appState: appState,
            openQuran: openQuran
        )
    }
}

/// One reference, opened in the app: a passage in the Qur'an reader, a
/// narration in its collection, a book at its page.
@MainActor
struct GoalReferenceLink: View {
    let reference: GoalReference
    let label: String
    let dependencies: AppDependencies
    let appState: AppState
    let openQuran: (QuranPassage) -> Void

    var body: some View {
        switch reference {
        case .quran(let passage):
            Button {
                openQuran(passage)
            } label: {
                face
            }
            .buttonStyle(DIPressableStyle())
            .accessibilityIdentifier("goal-reference-quran-\(passage.surah)-\(passage.first)")
        case .hadith(let hadith):
            NavigationLink {
                SearchHadithDestination(canonicalID: hadith.canonicalID, dependencies: dependencies, appState: appState)
            } label: {
                face
            }
            .buttonStyle(DIPressableStyle())
            .accessibilityIdentifier("goal-reference-hadith-\(hadith.bookID)-\(hadith.number)")
        case .book(let page):
            NavigationLink {
                BookPageDestination(
                    bookID: page.bookID,
                    page: page.page,
                    dependencies: dependencies,
                    fontScale: appState.settings.readerFontScale.rawValue,
                    appState: appState
                )
            } label: {
                face
            }
            .buttonStyle(DIPressableStyle())
            .accessibilityIdentifier("goal-reference-book-\(page.bookID)-\(page.page)")
        }
    }

    private var face: some View {
        Text(verbatim: label)
            .diInterfaceFont(.footnote, weight: .semibold)
            .foregroundStyle(TodayPalette.emerald)
            .underline()
            .multilineTextAlignment(.leading)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}
