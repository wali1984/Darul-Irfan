import SwiftUI

/// The Full Halqah section button (owner, 9 December 2026): for an admin of
/// the Halqah section in Phase 1 (`AppPhase.showsHalqahSectionButton`), at
/// the top of More under the brand header, and on the Admin sign-in page
/// under "Signed in as". It opens the Halqah section as the full app shows
/// it, on a page of its own. Nobody else is shown it, and the full app, whose
/// Halqah tab has My Halqahs at the top, never shows it.
@MainActor
struct FullHalqahSectionLink: View {
    var dependencies: AppDependencies? = nil

    var body: some View {
        HalqahGlassList {
            NavigationLink {
                FullHalqahSectionView(dependencies: dependencies)
            } label: {
                HalqahListRowLabel(titleKey: "Full Halqah section", systemImage: "person.3.fill", tint: .gold)
            }
            .buttonStyle(DIPressableStyle())
            .accessibilityIdentifier("full-halqah-section")
        }
    }
}

/// The Halqah section on a page of its own, as the full app's Halqah tab and
/// the private groups page compose it: My Halqahs with every tool the
/// account has (the Super admin's dashboard, each Halqah and what its
/// Administrators and Admins run there, invitation codes, the notifications
/// switch), then the account. It has its own groups, loaded when the page
/// opens and checked again quietly on each return.
@MainActor
struct FullHalqahSectionView: View {
    var dependencies: AppDependencies? = nil

    @State private var model = GroupsModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DISpacing.lg) {
                MyHalqahsSection(model: model, dependencies: dependencies)
                if model.showsAccount {
                    HalqahAccountSection(model: model)
                }
            }
            .padding(DISpacing.md)
            .diResponsiveWidth()
            .background { HalqahPageDecor() }
        }
        .diScreenBackground()
        .diPageHeading("Halqah")
        .task {
            model.platform = dependencies?.officialPlatform
            await model.appear()
        }
        .refreshable { await model.checkAgain() }
    }
}
