import Foundation
import Observation

/// Phase 1 and the full app, in one build (owner, 2026-12-07 and 12-08).
///
/// The app opens as Phase 1 for everyone: the fifth tab is More, and the
/// Halqah section (My Halqahs) is not shown. Nothing is taken out of the app:
/// the full app, with the Halqah tab as it was, is a switch in Settings, and
/// only the people the Silsila's admins chose are offered it. The server says
/// who they are in the member's profile (`fullApp` of `GET /v1/members/me`,
/// true for the app's admins and for the people on the Markaz console's
/// list), so a person must be signed in with the chosen account; the way in
/// is More > Settings > About Darul Irfan App > Admin sign-in. Nobody else is
/// told the switch exists.
///
/// Two things are kept on the phone: what the server last said of this
/// account, so the app opens the same way with no connection, and the
/// person's own choice of the switch, which starts off. Signing out forgets
/// both. Android AppPhase.
///
/// The Halqah section's admins (owner, 9 December 2026: "all existing
/// admins works without any issue"): an account that runs Halqahs, or is
/// offered the full app, keeps the whole Halqah section in Phase 1 too,
/// behind the Full Halqah section button (`isHalqahAdmin`).
@MainActor
@Observable
final class AppPhase {
    static let shared = AppPhase.make()

    /// Whether the server offers this account the full app, as last heard.
    private(set) var isOffered: Bool
    /// The switch in Settings on this phone.
    private(set) var isChosen: Bool
    /// Whether this account runs Halqahs, as its groups list last said
    /// (`runsHalqahs(role:groups:)`).
    private(set) var runsHalqahs: Bool
    /// Where they are kept; nil for a state that is fixed (see `init(offered:chosen:runsHalqahs:)`).
    @ObservationIgnored private let defaults: UserDefaults?

    static let offeredKey = "appPhase.fullApp.offered"
    static let chosenKey = "appPhase.fullApp.chosen"
    static let runsHalqahsKey = "appPhase.halqahAdmin.runsHalqahs"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isOffered = defaults.bool(forKey: Self.offeredKey)
        isChosen = defaults.bool(forKey: Self.chosenKey)
        runsHalqahs = defaults.bool(forKey: Self.runsHalqahsKey)
    }

    /// A state of its own that no server answer changes and nothing keeps:
    /// for the UI tests, which cannot sign in. The switch itself still works.
    init(offered: Bool, chosen: Bool, runsHalqahs: Bool = false) {
        defaults = nil
        isOffered = offered
        isChosen = offered && chosen
        self.runsHalqahs = runsHalqahs
    }

    /// The full app is shown: offered to this account, and chosen here.
    var showsFullApp: Bool { isOffered && isChosen }

    /// What the member's profile says. A server that sends nothing offers
    /// nothing. The person's own choice is kept while the account stays
    /// signed in, so one taken off the list and put back finds the app as it
    /// left it.
    func heard(fullApp: Bool?) {
        guard let defaults else { return }
        let offered = fullApp == true
        guard offered != isOffered else { return }
        isOffered = offered
        defaults.set(offered, forKey: Self.offeredKey)
    }

    /// Nobody is signed in on this phone any more: Phase 1, and the next
    /// account starts with the switch off and is no admin of the Halqah
    /// section until its own groups say so.
    func signedOut() {
        guard let defaults else { return }
        if isOffered {
            isOffered = false
            defaults.set(false, forKey: Self.offeredKey)
        }
        if isChosen {
            isChosen = false
            defaults.set(false, forKey: Self.chosenKey)
        }
        if runsHalqahs {
            runsHalqahs = false
            defaults.set(false, forKey: Self.runsHalqahsKey)
        }
    }

    /// The switch. It turns on only for an account that is offered it.
    func choose(_ on: Bool) {
        let chosen = on && isOffered
        guard chosen != isChosen else { return }
        isChosen = chosen
        defaults?.set(chosen, forKey: Self.chosenKey)
    }

    /// Asks the server again, when the app opens and when it comes back to
    /// the front. With no answer the last one stands: a lost connection
    /// neither opens the full app nor closes it.
    func refresh(using service: MemberGroupService = MemberGroupService()) async {
        guard defaults != nil else { return }
        guard await service.isSignedIn else {
            signedOut()
            return
        }
        do {
            let profile = try await service.profile()
            heard(fullApp: profile.fullApp)
        } catch MemberGroupError.notSignedIn {
            signedOut()
        } catch {
            // Not reached, or refused for now: what was heard last stands.
        }
    }

    // MARK: - The Halqah section's admins (owner, 9 December 2026)

    /// Who is an admin of the Halqah section, the one place it is decided:
    /// someone signed in (an account the Our Sheikh visitor sign-in made
    /// counts like any other) who is the Super admin, an Admin or
    /// Administrator of at least one Halqah of their list (`canManage`), or
    /// offered the full app. Phase 1 gives them the Full Halqah section
    /// button and opens their Halqahs' links; nobody else sees either.
    nonisolated static func isHalqahAdmin(signedIn: Bool, role: MemberRole, groups: [MemberGroup], fullApp: Bool) -> Bool {
        signedIn && Self.admits(runsHalqahs: Self.runsHalqahs(role: role, groups: groups), offered: fullApp)
    }

    /// The part of the rule only the groups list tells: the Super admin, or
    /// `canManage` in at least one of its Halqahs. Only the Super admin's
    /// role counts by itself; an Administrator or Admin counts through a
    /// Halqah of the list they manage.
    nonisolated static func runsHalqahs(role: MemberRole, groups: [MemberGroup]) -> Bool {
        role == .superadmin || groups.contains { $0.canManage == true }
    }

    private nonisolated static func admits(runsHalqahs: Bool, offered: Bool) -> Bool {
        runsHalqahs || offered
    }

    /// The rule, from what the phone keeps (`runsHalqahs`, `isOffered`), so
    /// it is right at launch, before the network answers. Signing out forgets
    /// both, so it is never true on a phone nobody is signed in on.
    var isHalqahAdmin: Bool { Self.admits(runsHalqahs: runsHalqahs, offered: isOffered) }

    /// The Full Halqah section button, on More and on the Admin sign-in
    /// page: for an admin of the Halqah section in Phase 1. The full app has
    /// My Halqahs in its place.
    var showsHalqahSectionButton: Bool { isHalqahAdmin && !showsFullApp }

    /// What the signed-in account's groups list says (`GroupsModel.refresh`),
    /// kept for the next launch.
    func heard(role: MemberRole, groups: [MemberGroup]) {
        guard let defaults else { return }
        let runs = Self.runsHalqahs(role: role, groups: groups)
        guard runs != runsHalqahs else { return }
        runsHalqahs = runs
        defaults.set(runs, forKey: Self.runsHalqahsKey)
    }

    private static func make() -> AppPhase {
        #if DEBUG
        // A UI test run shows Phase 1, whatever the simulator's last run left
        // behind, unless it asks for the full app: `--uitesting-full-app`
        // (offered and on) or `--uitesting-full-app-offered` (offered, off).
        // `--uitesting-halqah-admin` stands for an account that runs Halqahs.
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains(where: { $0.hasPrefix("--uitesting") }) {
            let on = arguments.contains("--uitesting-full-app")
            return AppPhase(
                offered: on || arguments.contains("--uitesting-full-app-offered"),
                chosen: on,
                runsHalqahs: arguments.contains("--uitesting-halqah-admin")
            )
        }
        #endif
        return AppPhase()
    }
}
