import SwiftUI

/// The Halqah tab: the community and you. At its root, top to bottom: the
/// brand header (the living Silsila seal, Darul Irfan, the site's tagline
/// and the Silsila's name); My Halqahs, so a Halqah is two taps from launch;
/// every setting, About Darul Irfan App first; and the account while signed
/// in. Search is in the toolbar. Owns its own NavigationStack per the app
/// navigation contract.
///
/// In Phase 1 (`AppPhase`) the tab is named More and My Halqahs is not
/// shown. Everything else on the page is the same, and the people who are
/// offered the full app turn it back on with the last row of Settings. An
/// admin of the Halqah section finds the Full Halqah section button in its
/// place, which opens My Halqahs and the account on a page of their own
/// (`FullHalqahSectionView`).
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
                    HalqahBrandHeader()
                        .diAppear()

                    switch Self.top(AppPhase.shared) {
                    case .myHalqahs:
                        MyHalqahsSection(model: groups, dependencies: dependencies)
                            .diAppear(delay: 0.05)
                    case .halqahSectionButton:
                        FullHalqahSectionLink(dependencies: dependencies)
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
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isSearchPresented = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .accessibilityLabel("Search")
                }
            }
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
        /// Phase 1, for an admin of the Halqah section: the Full Halqah
        /// section button (`AppPhase.showsHalqahSectionButton`).
        case halqahSectionButton
        /// Phase 1, for everyone else.
        case nothing
    }

    static func top(_ phase: AppPhase) -> Top {
        guard MemberGroupsFeature.isEnabled else { return .nothing }
        if phase.showsFullApp { return .myHalqahs }
        return phase.showsHalqahSectionButton ? .halqahSectionButton : .nothing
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
