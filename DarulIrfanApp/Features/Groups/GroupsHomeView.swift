import AuthenticationServices
import SwiftUI
import UIKit
import UserNotifications

/// Entry point for the silsila's private regional groups.
///
/// Signing in is not joining. The backend gives a new member no groups until an
/// admin places them, so a member who has just signed in correctly sees nothing
/// and is shown the identifier an admin needs in order to add them.
@MainActor
@Observable
final class GroupsModel {
    enum Phase: Equatable {
        case signedOut
        case loading
        case ready
        case failed(String)
    }

    /// The member's Halqah notices on this phone: on, off, or blocked in
    /// iOS Settings.
    typealias Notices = HalqahNoticesModel.Status

    let service: MemberGroupService
    /// The Halqah notices switch. The Halqah tab hands it to Settings >
    /// Notifications, so both show the same state.
    let noticesModel: HalqahNoticesModel
    var phase: Phase = .loading
    var groups: [MemberGroup] = []
    var role: MemberRole = .member
    /// Everyone who has signed in, for the Super admin's dashboard; the
    /// server sends it to no one else.
    var signedIn: Int?
    var memberID: String?
    var isDeleting = false
    var isRedeeming = false
    /// Shown under the code field only; a failed code is not a screen-level
    /// failure, and must not throw the member out of the sign-in card.
    var inviteError: String?

    /// Asked once, after joining, whether to show the Halqah's notices here.
    var offerNotices = false
    private static let askedKey = "halqah.notices.asked"

    /// The member's own name, as their Halqah's admins and the meeting room
    /// show it.
    var displayName: String?
    /// Signed in with an account the public Our Sheikh visitor sign-in made
    /// (see `isPlainVisitor`).
    var isVisitor = false
    var isSavingName = false
    var nameError: String?

    /// Whether the Halqah tab has shown the groups yet (see `appear`).
    @ObservationIgnored private var hasAppeared = false
    @ObservationIgnored private var refreshRevision = 0
    @ObservationIgnored private var nameRevision = 0
    @ObservationIgnored private var accountRevision = 0
    @ObservationIgnored private var endingSession = false

    /// Phase 1 or the full app: told what the member's profile says of this
    /// account, and when the account leaves this phone.
    @ObservationIgnored private let appPhase: AppPhase
    /// The phone's own record of the Our Sheikh visitor sign-in: the member
    /// it admitted as a guest (`SheikhVisitorStore.admittedGuestMemberID`).
    @ObservationIgnored private let admittedGuest: () -> String?

    init(
        service: MemberGroupService = MemberGroupService(), appPhase: AppPhase? = nil,
        admittedGuest: @escaping () -> String? = SheikhVisitorStore.admittedGuestMemberID
    ) {
        self.service = service
        self.appPhase = appPhase ?? .shared
        self.admittedGuest = admittedGuest
        noticesModel = HalqahNoticesModel(service: service)
    }

    /// The member's Halqah notices on this phone.
    var notices: Notices { noticesModel.status }
    var isChangingNotices: Bool { noticesModel.isChanging }

    /// Registers the phone for the notices; set by the page.
    var platform: OfficialPlatformService? {
        get { noticesModel.platform }
        set { noticesModel.platform = newValue }
    }

    /// Signed in on this phone as far as the page knows: the groups loaded,
    /// or failed to, which keeps the account's controls in reach.
    var showsAccount: Bool {
        switch phase {
        case .ready, .failed: return true
        case .signedOut, .loading: return false
        }
    }

    /// An admin of the Halqah section (`AppPhase.isHalqahAdmin`), from what
    /// this page loaded: the Super admin, or an Administrator or Admin of a
    /// Halqah. An account the Our Sheikh visitor sign-in made counts like any
    /// other; being offered the full app does not count.
    var isHalqahAdmin: Bool {
        AppPhase.isHalqahAdmin(signedIn: memberID != nil, role: role, groups: groups)
    }

    /// Signed in only as a public Our Sheikh visitor, with nothing to run and
    /// not chosen for the full app: offered Sign in with Apple for the
    /// invitation-only Halqahs. An account the visitor sign-in made that is
    /// an admin of the Halqah section, or is offered the full app, is not
    /// offered it, since signing in with Apple would make another account,
    /// without its Halqahs or its place on the full app's list.
    var isPlainVisitor: Bool { isVisitor && !isHalqahAdmin && !appPhase.isOffered }

    /// Whether Sign out asks first: only for an account the Our Sheikh
    /// visitor sign-in made, which has no other way to sign in, so nobody can
    /// open it again once it is signed out. The phone decides from what it
    /// already knows, so a profile that has not answered yet, or could not
    /// be read (the groups failed first), never skips the question: the
    /// profile's answer on this page (`isVisitor`), the phone's own record
    /// that its visitor sign-in admitted the member signed in (`memberID`)
    /// as a guest (`admittedGuestID`), or the profile's last answer kept on
    /// the phone for that member (`lastVisitorID`, `AppPhase.visitorMemberID`).
    /// An account signed in with Apple has none of them and signs out with
    /// no question.
    nonisolated static func asksBeforeSignOut(isVisitor: Bool, memberID: String?, admittedGuestID: String?, lastVisitorID: String?) -> Bool {
        if isVisitor { return true }
        guard let memberID else { return false }
        return memberID == admittedGuestID || memberID == lastVisitorID
    }

    /// The question before a visitor-made account signs out is on screen
    /// (`requestSignOut`, `View.signOutQuestion(for:)`).
    var isConfirmingSignOut = false

    /// Every Sign out button of the account: an account the visitor sign-in
    /// made is asked first and signs out only from the question's own Sign
    /// out; any other account signs out at once.
    func requestSignOut() async {
        guard !endingSession else { return }
        if Self.asksBeforeSignOut(
            isVisitor: isVisitor, memberID: service.memberID,
            admittedGuestID: admittedGuest(), lastVisitorID: appPhase.visitorMemberID
        ) {
            isConfirmingSignOut = true
            return
        }
        await signOut()
    }

    func start() async { await refresh() }

    /// For the Halqah tab, which shows the groups at its root. The first
    /// appearance loads them; each return checks again quietly, so the top
    /// of the tab neither empties nor jumps every time it is shown.
    func appear() async {
        guard hasAppeared else {
            hasAppeared = true
            await start()
            return
        }
        await checkAgain()
    }

    /// Checks again without emptying the page: signed out stays signed out
    /// with no spinner, and a loaded list stays while it is checked.
    func checkAgain() async { await refresh(quietly: true) }

    /// Loads the member's groups. `quietly` keeps a loaded list on screen
    /// while it is checked, and keeps it when the check fails; otherwise the
    /// page shows its spinner and any failure, as it always has.
    private func clearAccount() {
        groups = []
        signedIn = nil
        memberID = nil
        displayName = nil
        isVisitor = false
        isConfirmingSignOut = false
        role = .member
        offerNotices = false
        phase = .signedOut
        appPhase.signedOut()
    }

    func refresh(quietly: Bool = false) async {
        guard !endingSession else { return }
        refreshRevision += 1
        let revision = refreshRevision
        let keepsList = quietly && phase == .ready
        if !keepsList { phase = .loading }
        do {
            let currentMember = await service.memberID
            try Task.checkCancellation()
            guard revision == refreshRevision else { return }
            guard let currentMember else { clearAccount(); return }
            memberID = currentMember
            let list = try await service.groups()
            try Task.checkCancellation()
            guard revision == refreshRevision else { return }
            // Pin the verified existing Halqa by immutable ID, preserving all other server ordering.
            groups = list.groups.filter { $0.id == "our-sheikh" } +
                list.groups.filter { $0.id != "our-sheikh" }
            role = list.role ?? .member
            signedIn = list.signedIn
            appPhase.heard(role: role, groups: groups)
            phase = .ready
            let profileRevision = nameRevision
            do {
                let profile = try await service.profile()
                try Task.checkCancellation()
                guard revision == refreshRevision else { return }
                if profileRevision == nameRevision && !isSavingName { displayName = profile.displayName }
                isVisitor = profile.isVisitor == true
                appPhase.heard(fullApp: profile.fullApp)
                appPhase.heard(isVisitor: isVisitor, memberID: currentMember)
            } catch is CancellationError {
                return
            } catch MemberGroupError.notSignedIn {
                guard revision == refreshRevision else { return }
                clearAccount()
                return
            } catch {
                // An optional profile failure preserves the last known name.
            }
            guard !Task.isCancelled, revision == refreshRevision else { return }
            Task {
                guard revision == self.refreshRevision else { return }
                await self.noticesModel.follow()
            }
        } catch is CancellationError {
            return
        } catch MemberGroupError.notSignedIn {
            guard revision == refreshRevision else { return }
            clearAccount()
        } catch {
            guard !Task.isCancelled, revision == refreshRevision else { return }
            if !keepsList { phase = .failed(error.localizedDescription) }
        }
    }

    func completeSignIn(_ result: Result<ASAuthorization, Error>) async {
        switch result {
        case .failure:
            // A cancelled sign-in is not an error worth shouting about.
            let stillSignedIn = await service.isSignedIn
            phase = stillSignedIn ? .ready : .signedOut
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let token = credential.identityToken else {
                phase = .failed(MemberGroupError.signInRejected.localizedDescription)
                return
            }
            // Apple discloses the name only on the first authorisation, so it is
            // sent when offered and never demanded afterwards.
            let name = [credential.fullName?.givenName, credential.fullName?.familyName]
                .compactMap { $0 }
                .joined(separator: " ")
            phase = .loading
            do {
                memberID = try await service.signIn(identityToken: token, displayName: name.isEmpty ? nil : name)
                await refresh()
                await offerNoticesOnce()
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    /// Redeems an administrator's invitation code. On success the member is
    /// already in their group, so the list is simply reloaded. `name` is how
    /// a member who joins by code is known to their Halqah's admins.
    func redeemInvite(_ rawCode: String, name: String? = nil) async -> Bool {
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isRedeeming, !code.isEmpty else { return false }
        isRedeeming = true
        inviteError = nil
        defer { isRedeeming = false }
        do {
            let given = name?.trimmingCharacters(in: .whitespacesAndNewlines)
            memberID = try await service.redeemInvite(code: code, displayName: given?.isEmpty == false ? given : nil)
            await refresh()
            await offerNoticesOnce()
            return true
        } catch {
            inviteError = error.localizedDescription
            return false
        }
    }

    func signOut() async {
        guard !endingSession else { return }
        endingSession = true
        refreshRevision += 1
        accountRevision += 1
        defer { refreshRevision += 1; endingSession = false }
        guard await service.signOut() else { return }
        clearAccount()
        noticesModel.reset()
    }

    func rename(_ raw: String) async {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !endingSession, !isSavingName, !name.isEmpty, name != displayName else { return }
        let account = accountRevision
        nameRevision += 1
        isSavingName = true
        nameError = nil
        defer { nameRevision += 1; isSavingName = false }
        do {
            let profile = try await service.rename(to: name)
            try Task.checkCancellation()
            if account == accountRevision { displayName = profile.displayName }
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled, account == accountRevision { nameError = error.localizedDescription }
        }
    }

    // MARK: Halqah notices

    /// Turns the member's Halqah notices on or off on this phone. Off keeps
    /// them signed in and keeps any official alerts.
    func setNotices(_ on: Bool) async {
        await noticesModel.set(on)
    }

    /// After joining a Halqah: ask once whether to show its notices here.
    private func offerNoticesOnce() async {
        guard !groups.isEmpty, !HalqahNoticeChoice.isTurnedOff,
              !UserDefaults.standard.bool(forKey: Self.askedKey),
              await NotificationPermission.current() == .notAsked else { return }
        UserDefaults.standard.set(true, forKey: Self.askedKey)
        offerNotices = true
    }

    func deleteAccount() async {
        guard !endingSession else { return }
        endingSession = true
        refreshRevision += 1
        accountRevision += 1
        isDeleting = true
        defer { refreshRevision += 1; endingSession = false; isDeleting = false }
        do {
            try await service.deleteAccount()
            clearAccount()
            noticesModel.reset()
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            // The account and its sign-in are gone, and only the Our Sheikh
            // visitor's key could not be taken off the phone: nobody is
            // signed in here any more, so what the account left goes too.
            let stillSignedIn = await service.isSignedIn
            guard stillSignedIn else {
                clearAccount()
                noticesModel.reset()
                return
            }
            phase = .failed(error.localizedDescription)
        }
    }

}

/// The private groups on a page of their own: where a Halqah notification
/// lands when its Halqah cannot be shown (signed out, or no longer in it).
/// The Halqah tab shows the same sections at its root.
@MainActor
struct GroupsHomeView: View {
    var dependencies: AppDependencies? = nil
    @State private var model = GroupsModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DISpacing.lg) {
                MethodOfZikrLink(compact: true)
                MyHalqahsSection(model: model, dependencies: dependencies, explainsWhenJoined: true)
                if model.showsAccount {
                    HalqahAccountSection(model: model)
                }
            }
            .padding(DISpacing.md)
        }
        .diScreenBackground()
        .diPageHeading("Private groups")
        .task {
            model.platform = dependencies?.officialPlatform
            await model.start()
        }
        .refreshable { await model.checkAgain() }
    }
}
