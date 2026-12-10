import SwiftUI

/// The Full Halqah section button (owner, 9 December 2026): on the Admin
/// sign-in page, under "Signed in as", once an admin of the Halqah section has
/// signed in there (`AdminAccessView.offersHalqahSection`). That page, reached
/// from About Darul Irfan App, is the only way into the Halqah section in
/// Phase 1; More does not have it (owner, 9 December 2026, 21:05). It opens
/// the Halqah section as the full app shows it, on a page of its own. Nobody
/// else is shown it, and the full app, whose Halqah tab has My Halqahs at the
/// top, never shows it.
@MainActor
struct FullHalqahSectionLink: View {
    /// The account's service: the Admin sign-in page's own.
    let service: MemberGroupService
    var dependencies: AppDependencies? = nil

    var body: some View {
        HalqahGlassList {
            NavigationLink {
                FullHalqahSectionView(service: service, dependencies: dependencies)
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
/// switch), then the account. It has its own groups, of the account signed
/// in on the Admin sign-in page, loaded when the page opens and checked again
/// quietly on each return. It closes by itself, back to the Admin sign-in
/// page, once the account is signed out, deleted or refused, or is no longer
/// an admin of the Halqah section (`staysOpen`).
@MainActor
struct FullHalqahSectionView: View {
    var dependencies: AppDependencies? = nil

    @State private var model: GroupsModel
    @Environment(\.dismiss) private var dismiss

    init(service: MemberGroupService, dependencies: AppDependencies? = nil) {
        self.dependencies = dependencies
        _model = State(initialValue: GroupsModel(service: service))
    }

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
        .onChange(of: Self.staysOpen(model, phase: AppPhase.shared)) { _, stays in
            if !stays { dismiss() }
        }
    }

    /// Whether the page stays open: while its account is loading, could not
    /// be read (its controls stay in reach), or is an admin of the Halqah
    /// section; never once it is signed out, deleted or refused here or
    /// anywhere else on the phone (`AppPhase.signedOut`), or is no longer an
    /// admin.
    static func staysOpen(_ model: GroupsModel, phase: AppPhase) -> Bool {
        guard phase.isHalqahAdmin else { return false }
        switch model.phase {
        case .signedOut: return false
        case .ready: return model.isHalqahAdmin
        case .loading, .failed: return true
        }
    }
}
