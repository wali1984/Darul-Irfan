import SwiftUI

/// The Halqah tab: the community and you. At its root, top to bottom: the
/// brand header (the living Silsila seal, Darul Irfan, the site's tagline
/// and the Silsila's name); My Halqahs, so a Halqah is two taps from launch;
/// every setting, About Darul Irfan App first; and the account while signed
/// in. Search is on the brand card. Owns its own NavigationStack per the app
/// navigation contract.
///
/// In Phase 1 (`AppPhase`) the tab is named More and the Halqah section is
/// not on it (owner, 9 December 2026, 21:05): not My Halqahs, and not the
/// Full Halqah section button either, for anyone. Everything else on the
/// page is the same. The people who are offered the full app turn it back
/// on with the last row of Settings; the Halqah section's admins open it
/// from About Darul Irfan App > Admin sign-in, once signed in there
/// (`AdminAccessView`). The account (Sign out, Delete my account) stays
/// here while someone is signed in.
///
/// What left, on the owner's word of 2026-12-08: the Silsila's pages (to
/// Discover › Silsila), and the person's own practice, which Phase 1 listed
/// here (Self-accountability, My Day, Private notes and the Fasting record:
/// Today's My Day orb, All tools and search open them). Before that: Events
/// & Dar-ul-Irfan and Official Updates (in Discover), and All tools, Daily
/// Companion and Qibla (Tools and Qibla are on Today; Qibla also on the
/// Prayer times page). The language menu left the toolbar for Settings; it
/// stays on Today.
@MainActor
struct MoreTabView: View {
    private let dependencies: AppDependencies
    private let appState: AppState

    @State private var isSearchPresented = false
    @Environment(\.colorScheme) private var colorScheme
    @State private var isRefreshing = false
    /// The member's private groups, shown at the root.
    @State private var groups = GroupsModel()

    init(dependencies: AppDependencies, appState: AppState) {
        self.dependencies = dependencies
        self.appState = appState
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DISpacing.lg) {
                    // The brand card carries the painting of the Markaz for
                    // the prayer of the moment, and Search in its corner
                    // (the Markaz look).
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        HalqahBrandHeader(
                            period: PrayerTheme.scenePeriod(
                                at: AppClock.shifted(context.date),
                                place: appState.activePlace,
                                preferences: appState.settings.calculation,
                                dark: colorScheme == .dark
                            ),
                            onSearch: { isSearchPresented = true }
                        )
                    }
                    .diAppear()

                    switch Self.top(AppPhase.shared) {
                    case .myHalqahs:
                        MyHalqahsSection(model: groups, dependencies: dependencies)
                            .diAppear(delay: 0.05)
                    case .nothing:
                        EmptyView()
                    }

                    settingsSection
                        .diAppear(delay: 0.10)

                    if MemberGroupsFeature.isEnabled && groups.showsAccount {
                        HalqahAccountSection(model: groups)
                    }
                }
                .padding(DISpacing.md)
                .diResponsiveWidth()
                .background { HalqahPageDecor() }
            }
            .diScreenBackground()
            .navigationTitle("").navigationBarTitleDisplayMode(.inline)
            // Search is on the brand card; no empty bar above it.
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $isSearchPresented) {
                GlobalSearchView(dependencies: dependencies, appState: appState)
            }
            .task {
                groups.platform = dependencies.officialPlatform
                await groups.appear()
            }
            .refreshable {
                guard !isRefreshing else { return }
                isRefreshing = true
                defer { isRefreshing = false }
                await groups.checkAgain()
            }
        }
    }

    /// What sits under the brand header.
    enum Top: Equatable {
        /// The full app: My Halqahs.
        case myHalqahs
        /// Phase 1, for everyone, the Halqah section's admins included.
        case nothing
    }

    static func top(_ phase: AppPhase) -> Top {
        MemberGroupsFeature.isEnabled && phase.showsFullApp ? .myHalqahs : .nothing
    }

    /// Every setting, in one list: the Halqah notices in Notifications are
    /// the same switch as the one under My Halqahs.
    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: DISpacing.sm) {
            HalqahSectionLabel(titleKey: "Settings")
            SettingsList(dependencies: dependencies, appState: appState, halqahNotices: groups.noticesModel)
        }
    }
}
