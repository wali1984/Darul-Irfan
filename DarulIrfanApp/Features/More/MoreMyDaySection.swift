import SwiftUI

/// The fifth tab's first group in Phase 1 (`AppPhase`), where My Halqahs is
/// in the full app: the person's own practice, kept on this phone.
/// Self-accountability first, with today's count at a glance, then My Day,
/// Private notes and the Fasting record. Each row opens the page its own
/// button opens elsewhere (Today's orb, All tools, search).
@MainActor
struct MoreMyDaySection: View {
    let dependencies: AppDependencies
    let appState: AppState
    @State private var store = MyDayStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: DISpacing.sm) {
            HalqahSectionLabel(titleKey: "Your practice")
            HalqahGlassList {
                NavigationLink {
                    SelfAccountabilityView()
                } label: {
                    HalqahListRowLabel(
                        titleKey: "Self-accountability",
                        systemImage: "checkmark.seal.fill",
                        value: todayCount,
                        tint: .gold
                    )
                }
                .buttonStyle(DIPressableStyle())
                .accessibilityIdentifier("more-self-accountability")
                HalqahRowDivider()
                NavigationLink {
                    MyDayView(dependencies: dependencies, appState: appState)
                } label: {
                    HalqahListRowLabel(titleKey: "My Day", systemImage: "checklist")
                }
                .buttonStyle(DIPressableStyle())
                .accessibilityIdentifier("more-my-day")
                HalqahRowDivider()
                NavigationLink {
                    NotesView()
                } label: {
                    HalqahListRowLabel(titleKey: "Private notes", systemImage: "note.text")
                }
                .buttonStyle(DIPressableStyle())
                .accessibilityIdentifier("more-notes")
                HalqahRowDivider()
                NavigationLink {
                    FastingView(dependencies: dependencies, appState: appState)
                } label: {
                    HalqahListRowLabel(titleKey: "Fasting record", systemImage: "moon.haze.fill")
                }
                .buttonStyle(DIPressableStyle())
                .accessibilityIdentifier("more-fasting")
            }
        }
        .onAppear { store.loadIfNeeded() }
    }

    /// Today's marks out of the list, once the file has been read.
    private var todayCount: Text? {
        let total = store.practices.count
        guard store.canRead, total > 0 else { return nil }
        return Text("\(store.markedCount(on: Date())) of \(total)")
    }
}
