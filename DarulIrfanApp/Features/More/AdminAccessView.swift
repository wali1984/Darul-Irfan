import AuthenticationServices
import SwiftUI

/// Admin sign-in: More > Settings > About Darul Irfan App > Admin sign-in.
///
/// Phase 1 (`AppPhase`) shows no Halqah section, so this is where the
/// Silsila's admins, and the people the admins chose, sign in: with Apple, or
/// with the invitation code an administrator gave them. It is the same
/// account and the same sign-in as My Halqahs uses in the full app; nothing
/// here is a second kind of account.
///
/// Signed in, the page says whether the account is offered the full app.
/// One that is offered it finds the switch here, and as the last row of
/// Settings; one that is not is told so plainly, and keeps Phase 1. The switch
/// starts off: Phase 1 is what everyone sees until they turn it on.
///
/// This page is the only way into the Halqah section in Phase 1 (owner,
/// 9 December 2026, 21:05). Once signed in here, an admin of the Halqah
/// section (the Super admin, an Administrator or an Admin; an account the Our
/// Sheikh visitor sign-in made included) finds the Full Halqah section button
/// under "Signed in as" (`offersHalqahSection`). Any other account, signed in
/// or not, never sees it, and signing out takes it away at once. Only a
/// plain visitor of Our Sheikh is offered the sign-in instead of the account.
@MainActor
struct AdminAccessView: View {
    var dependencies: AppDependencies? = nil

    @State private var model = GroupsModel(service: AdminAccessView.accountService())
    @State private var inviteCode = ""
    /// The name someone joining by code gives; an account that is already
    /// signed in keeps its own.
    @State private var joinName = ""
    @FocusState private var isCodeFocused: Bool
    @Environment(\.colorScheme) private var colorScheme
    /// The symbol circle beside the heading, grown with the text.
    @ScaledMetric(relativeTo: .headline) private var symbolBox: CGFloat = 38

    private var appPhase: AppPhase { .shared }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DISpacing.md) {
                introCard
                content
            }
            .padding(DISpacing.md)
            .diResponsiveWidth()
        }
        .diScreenBackground()
        .tint(DIColor.actionForeground)
        .navigationTitle("Admin sign-in")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            model.platform = dependencies?.officialPlatform
            // Loaded once; a return from the Full Halqah section checks again
            // without emptying the page.
            await model.appear()
        }
        .alert("Turn on Halqah notifications?", isPresented: $model.offerNotices) {
            Button("Turn on") { Task { await model.setNotices(true) } }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("Your Halqah's posts, zikr and meetings will be shown on this phone.")
        }
    }

    private var introCard: some View {
        VStack(alignment: .leading, spacing: DISpacing.sm) {
            HStack(spacing: DISpacing.md) {
                Image(systemName: "lock.shield.fill")
                    .diInterfaceFont(.headline)
                    .foregroundStyle(DIColor.onPrimary)
                    .frame(width: symbolBox, height: symbolBox)
                    .background(Circle().fill(DIGradient.emerald))
                    .accessibilityHidden(true)
                Text("Admin sign-in")
                    .diInterfaceFont(.headline)
                    .foregroundStyle(DIColor.textPrimary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Text("For the Silsila's admins and the people they have chosen. Sign in with the account they know you by.")
                .diInterfaceFont(.subheadline)
                .foregroundStyle(DIColor.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .adminAccessPanel()
    }

    /// The card the page shows for the account on this phone.
    enum Card: Equatable {
        case loading
        case signIn
        case account
        case failed(String)
    }

    static func card(for model: GroupsModel) -> Card {
        switch model.phase {
        case .loading: return .loading
        case .signedOut: return .signIn
        // A plain visitor of Our Sheikh has a place on the stage, not an
        // account: the full app is offered to accounts only. An account the
        // visitor sign-in made that runs Halqahs, or is offered the full
        // app, is shown like any other, and signing in with Apple would make
        // another account without its Halqahs or its place on the list.
        case .ready: return model.isPlainVisitor ? .signIn : .account
        case .failed(let message): return .failed(message)
        }
    }

    /// The Full Halqah section button under "Signed in as": only on the
    /// account card, so only once signed in here, and only for an admin of
    /// the Halqah section, as this page's own account says and as the phone
    /// last heard (`AppPhase`, which every sign-out, deletion or refusal
    /// clears at once). Never in the full app, whose Halqah tab is the
    /// Halqah section.
    static func offersHalqahSection(_ model: GroupsModel, phase: AppPhase) -> Bool {
        card(for: model) == .account && model.isHalqahAdmin && phase.showsHalqahSectionButton
    }

    /// The account's service: the app's own. A UI test run that stands for
    /// an admin of the Halqah section (`--uitesting-halqah-admin`) is signed
    /// in on a server that answers on the phone (`HalqahAdminFixture`).
    nonisolated static func accountService() -> MemberGroupService {
        #if DEBUG
        if let fixture = HalqahAdminFixture.service { return fixture }
        #endif
        return MemberGroupService()
    }

    @ViewBuilder
    private var content: some View {
        switch Self.card(for: model) {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, DISpacing.lg)
        case .signIn:
            signInCard
        case .account:
            accountCard
        case .failed(let message):
            failureCard(message)
        }
    }

    // MARK: Signing in

    private var signInCard: some View {
        VStack(alignment: .leading, spacing: DISpacing.sm) {
            if MemberGroupsFeature.appleSignInAvailable {
                SignInWithAppleButton(.signIn) { request in
                    // The email is how the server recognises its own admins
                    // and the people chosen by address.
                    request.requestedScopes = [.fullName, .email]
                } onCompletion: { result in
                    Task { await model.completeSignIn(result) }
                }
                .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                .frame(height: 48)
                .accessibilityLabel("Sign in with Apple")
                .accessibilityIdentifier("admin-sign-in-apple")
                Text("Or enter the invitation code an administrator gave you.")
                    .diInterfaceFont(.footnote)
                    .foregroundStyle(DIColor.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, DISpacing.xs)
            }
            if model.phase == .signedOut {
                TextField("Your name", text: $joinName, prompt: Text("Your name").foregroundStyle(DIColor.textMuted))
                    .textFieldStyle(DIFormFieldStyle())
                    .textContentType(.name)
                    .submitLabel(.next)
                    .onSubmit { isCodeFocused = true }
            }
            TextField("Invitation code", text: $inviteCode, prompt: Text("Invitation code").foregroundStyle(DIColor.textMuted))
                .textFieldStyle(DIFormFieldStyle())
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .focused($isCodeFocused)
                .submitLabel(.join)
                .onSubmit { redeem() }
                .disabled(model.isRedeeming)
                .accessibilityLabel("Invitation code")
                .accessibilityIdentifier("admin-sign-in-code")
            Button(action: redeem) {
                if model.isRedeeming { ProgressView() } else { Text("Join") }
            }
            .buttonStyle(DISecondaryButtonStyle())
            .disabled(inviteCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isRedeeming)
            if let inviteError = model.inviteError {
                Text(verbatim: inviteError)
                    .diInterfaceFont(.footnote)
                    .foregroundStyle(DIColor.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .adminAccessPanel()
    }

    private func redeem() {
        isCodeFocused = false
        DIHaptics.light()
        let code = inviteCode
        let name = model.phase == .signedOut ? joinName : nil
        Task {
            if await model.redeemInvite(code, name: name) { inviteCode = "" }
        }
    }

    // MARK: Signed in

    private var accountCard: some View {
        VStack(alignment: .leading, spacing: DISpacing.md) {
            VStack(alignment: .leading, spacing: DISpacing.sm) {
                if let name = model.displayName, !name.isEmpty {
                    Text("Signed in as \(name)")
                        .diInterfaceFont(.subheadline, weight: .semibold)
                        .foregroundStyle(DIColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("admin-signed-in")
                }
                Text(offerLine)
                    .diInterfaceFont(.subheadline)
                    .foregroundStyle(DIColor.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("admin-full-app-state")
            }
            .adminAccessPanel()

            // In Phase 1, the way to the Halqahs this account runs.
            if Self.offersHalqahSection(model, phase: appPhase) {
                FullHalqahSectionLink(service: model.service, dependencies: dependencies)
            }

            if appPhase.isOffered {
                HalqahGlassList {
                    FullAppSwitchRow()
                }
            }

            // An account the Our Sheikh visitor sign-in made is asked first.
            Button {
                Task { await model.requestSignOut() }
            } label: {
                Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(DISecondaryButtonStyle())
            .accessibilityIdentifier("admin-sign-out")
            .signOutQuestion(for: model)
        }
    }

    /// What the server last said of this account (`AppPhase.isOffered`), or,
    /// for an admin of the Halqah section who is not offered the full app,
    /// where their Halqahs are (the button under this line).
    private var offerLine: LocalizedStringKey {
        if appPhase.isOffered { return "The full app is open to this account." }
        if Self.offersHalqahSection(model, phase: appPhase) { return "Your Halqahs are in the full Halqah section." }
        return "This account sees the app as everyone does. The full app is opened for an account by the Silsila's admins."
    }

    private func failureCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: DISpacing.sm) {
            Text(verbatim: message)
                .diInterfaceFont(.subheadline)
                .foregroundStyle(DIColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Try again") {
                Task { await model.refresh() }
            }
            .buttonStyle(DISecondaryButtonStyle())
        }
        .adminAccessPanel()
    }
}

/// The switch between Phase 1 and the full app (`AppPhase`), as a row of a
/// glass list: here, and as the last row of Settings. Only an account that
/// is offered the full app is shown it.
@MainActor
struct FullAppSwitchRow: View {
    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 52
    private var appPhase: AppPhase { .shared }

    var body: some View {
        Toggle(isOn: Binding(
            get: { appPhase.isChosen },
            set: { on in
                appPhase.choose(on)
                DIHaptics.light()
            }
        )) {
            HStack(spacing: 12) {
                HalqahRowTile(systemImage: "person.3.fill", tint: .gold)
                VStack(alignment: .leading, spacing: 2) {
                    Text("The full app")
                        .diInterfaceFont(.subheadline, weight: .semibold)
                        .foregroundStyle(DIColor.textPrimary)
                    Text("Turn on to see the Halqah tab and My Halqahs.")
                        .diInterfaceFont(.caption)
                        .foregroundStyle(DIColor.textMuted)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(DIColor.primary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .accessibilityIdentifier("full-app-switch")
    }
}

private extension View {
    /// A card of the Admin sign-in page, on the same glass as My Halqahs.
    func adminAccessPanel() -> some View {
        self
            .padding(DISpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .diGlassPanel(cornerRadius: 24)
    }
}
