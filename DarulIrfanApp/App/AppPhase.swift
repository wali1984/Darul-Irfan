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
/// admins works without any issue"): the Super admin and the Halqahs'
/// Administrators and Admins keep the whole Halqah section in Phase 1 too
/// (`isHalqahAdmin`). Its only way in is the Full Halqah section button on
/// the Admin sign-in page, once they have signed in there; it is not on More,
/// and an account offered the full app is not shown it for that (owner,
/// 9 December 2026, 21:05).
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
    /// How many times an account has left this phone since the app opened
    /// (`signedOut`); not kept. A Halqah link left waiting on More for an
    /// account is dropped at each (`PhaseOneRoutes.awaitedGroup`).
    private(set) var signOuts = 0
    /// The account the member's profile last said the Our Sheikh visitor
    /// sign-in made (`isVisitor`), by its member id; nil for any other.
    /// Sign out asks first for it even when its profile cannot be read
    /// (`GroupsModel.asksBeforeSignOut`).
    private(set) var visitorMemberID: String?
    /// Where they are kept; nil for a state that is fixed (see `init(offered:chosen:runsHalqahs:)`).
    @ObservationIgnored private let defaults: UserDefaults?

    static let offeredKey = "appPhase.fullApp.offered"
    static let chosenKey = "appPhase.fullApp.chosen"
    static let runsHalqahsKey = "appPhase.halqahAdmin.runsHalqahs"
    static let visitorMemberIDKey = "appPhase.visitor.memberID"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isOffered = defaults.bool(forKey: Self.offeredKey)
        isChosen = defaults.bool(forKey: Self.chosenKey)
        runsHalqahs = defaults.bool(forKey: Self.runsHalqahsKey)
        visitorMemberID = defaults.string(forKey: Self.visitorMemberIDKey)
    }

    /// A state of its own that no server answer changes and nothing keeps:
    /// for the UI tests, which cannot sign in. The switch itself still works.
    init(offered: Bool, chosen: Bool, runsHalqahs: Bool = false) {
        defaults = nil
        isOffered = offered
        isChosen = offered && chosen
        self.runsHalqahs = runsHalqahs
        visitorMemberID = nil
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

    /// What the member's profile says of the account signed in on this
    /// phone, `memberID`: whether the Our Sheikh visitor sign-in made it.
    /// Kept for the next launch, with the account it is about.
    func heard(isVisitor: Bool, memberID: String) {
        guard let defaults else { return }
        let visitor = isVisitor ? memberID : nil
        guard visitor != visitorMemberID else { return }
        visitorMemberID = visitor
        if let visitor {
            defaults.set(visitor, forKey: Self.visitorMemberIDKey)
        } else {
            defaults.removeObject(forKey: Self.visitorMemberIDKey)
        }
    }

    /// Nobody is signed in on this phone any more: Phase 1, and the next
    /// account starts with the switch off and is no admin of the Halqah
    /// section until its own groups say so. Counted (`signOuts`), even for
    /// an account that changed nothing here.
    func signedOut() {
        guard let defaults else { return }
        signOuts += 1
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
        if visitorMemberID != nil {
            visitorMemberID = nil
            defaults.removeObject(forKey: Self.visitorMemberIDKey)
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
    /// the front: the profile (the full app) and the groups list (an admin of
    /// the Halqah section), side by side, so a link to a Halqah that arrives
    /// before any Halqah page has loaded still learns who runs Halqahs. With
    /// no answer the last one stands: a lost connection neither opens the
    /// full app nor closes it, and neither makes an admin nor forgets one. A
    /// refused session is signed out.
    func refresh(using service: MemberGroupService = MemberGroupService()) async {
        guard defaults != nil else { return }
        guard let member = service.memberID else {
            signedOut()
            return
        }
        async let profile = Self.answer { try await service.profile() }
        async let list = Self.answer { try await service.groups() }
        let (heardProfile, heardList) = await (profile, list)
        if Self.isRefused(heardProfile) || Self.isRefused(heardList) {
            signedOut()
            return
        }
        // Signed out, or another account signed in, while the answers came:
        // they are of an account no longer on this phone.
        guard service.memberID == member else { return }
        if case .success(let value) = heardProfile {
            heard(fullApp: value.fullApp)
            heard(isVisitor: value.isVisitor == true, memberID: member)
        }
        if case .success(let value) = heardList { heard(role: value.role ?? .member, groups: value.groups) }
    }

    private nonisolated static func answer<T: Sendable>(_ request: () async throws -> T) async -> Result<T, Error> {
        do {
            return .success(try await request())
        } catch {
            return .failure(error)
        }
    }

    /// The server no longer knows the session (`MemberGroupService` has
    /// already taken it off the phone).
    private nonisolated static func isRefused<T>(_ answer: Result<T, Error>) -> Bool {
        guard case .failure(let error) = answer else { return false }
        if case .notSignedIn? = error as? MemberGroupError { return true }
        return false
    }

    // MARK: - The Halqah section's admins (owner, 9 December 2026)

    /// Who is an admin of the Halqah section, the one place it is decided
    /// (owner, 9 December 2026, 21:05: only once signed in, and only for the
    /// Super admin, an Admin or an Administrator; any other account, signed
    /// in or not, is never shown it): someone signed in (an account the Our
    /// Sheikh visitor sign-in made counts like any other) whose role is one
    /// of those three, or who manages at least one Halqah of their list
    /// (`canManage`). Being offered the full app does not make an admin.
    /// Phase 1 gives them the Full Halqah section button on the Admin
    /// sign-in page and opens their Halqahs' links; nobody else gets either.
    nonisolated static func isHalqahAdmin(signedIn: Bool, role: MemberRole, groups: [MemberGroup]) -> Bool {
        signedIn && Self.runsHalqahs(role: role, groups: groups)
    }

    /// The part of the rule the groups list tells: the account's role (the
    /// Super admin, or an Administrator or Admin of a Halqah), or `canManage`
    /// in at least one of its Halqahs, for a server that sends no role.
    nonisolated static func runsHalqahs(role: MemberRole, groups: [MemberGroup]) -> Bool {
        switch role {
        case .superadmin, .administrator, .admin:
            return true
        case .member:
            return groups.contains { $0.canManage == true }
        }
    }

    /// The rule, from what the phone keeps (`runsHalqahs`), so it is right at
    /// launch, before the network answers. Signing out forgets it, so it is
    /// never true on a phone nobody is signed in on.
    var isHalqahAdmin: Bool { runsHalqahs }

    /// The Full Halqah section button on the Admin sign-in page, the only
    /// way into the Halqah section in Phase 1: for an admin of the Halqah
    /// section. The full app has its Halqah tab, with My Halqahs, instead.
    var showsHalqahSectionButton: Bool { isHalqahAdmin && !showsFullApp }

    /// What the signed-in account's groups list says (`refresh`, and
    /// `GroupsModel.refresh`), kept for the next launch.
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
        // `--uitesting-halqah-admin` stands for an account that runs Halqahs,
        // signed in on the Admin sign-in page (`HalqahAdminFixture`).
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
