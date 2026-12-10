import Foundation
import XCTest
@testable import DarulIrfan

/// The Halqah section's admins (owner, 9 December 2026: "all existing admins
/// works without any issue and Full Halqa section button shows up"; at 21:05:
/// not on More, only behind the hidden Admin sign-in, only once signed in,
/// only for the Super admin, an Admin or an Administrator, and gone at once
/// on signing out). One rule (`AppPhase.isHalqahAdmin`): signed in, and the
/// Super admin, an Admin or an Administrator by the account's role, or the
/// manager of a Halqah of their list (`canManage`); being offered the full
/// app does not count, and an account the Our Sheikh visitor sign-in made
/// counts like any other. In Phase 1 such an account finds the Full Halqah
/// section button on the Admin sign-in page, and a link to a Halqah opens it.
@MainActor
final class HalqahSectionAdminTests: XCTestCase {

    private let sheikh = MemberGroup(id: HalqahStage.ourSheikhID, name: "Our Sheikh", canManage: false, myRole: .member)
    private let runs = MemberGroup(id: "usa", name: "USA", canManage: true, myRole: .administrator)
    private let joined = MemberGroup(id: "uk", name: "UK", canManage: false, myRole: .member)

    /// A phase kept in defaults of its own, removed after the test.
    private func withDefaults(_ body: (UserDefaults) async throws -> Void) async rethrows {
        let name = "HalqahSectionAdminTests." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: name) else { return XCTFail("No defaults") }
        defer { defaults.removePersistentDomain(forName: name) }
        try await body(defaults)
    }

    /// A model whose server answers with the given groups list and profile.
    /// `admittedGuest` stands for the phone's own record of the Our Sheikh
    /// visitor sign-in (the member it admitted as a guest), none by default:
    /// the test host's keychain is never read.
    private func makeModel(groups: String, profile: String, signedIn: Bool = true, phase: AppPhase, admittedGuest: String? = nil) -> (GroupsModel, AdminTestSession) {
        let (service, store) = makeService(groups: groups, profile: profile, signedIn: signedIn)
        return (GroupsModel(service: service, appPhase: phase, admittedGuest: { admittedGuest }), store)
    }

    /// A service whose server answers with the given groups list and profile.
    private func makeService(groups: String, profile: String, signedIn: Bool = true) -> (MemberGroupService, AdminTestSession) {
        AdminStubProtocol.serve(groups: groups, profile: profile)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AdminStubProtocol.self]
        // Left open: a finished refresh starts the Halqah notices check on its own
        // (GroupsModel.refresh), which may send its request after this test ends,
        // and a request on an invalidated session throws (NSGenericException).
        let transport = URLSession(configuration: config)
        let store = AdminTestSession(signedIn: signedIn)
        let service = MemberGroupService(baseURL: URL(string: "https://halqah-admin.invalid")!,
            session: transport, uploads: transport, savedSession: store,
            onSessionInvalidated: {})
        return (service, store)
    }

    // MARK: - The rule

    func testTheSuperAdminIsAnAdminOfTheHalqahSection() {
        XCTAssertTrue(AppPhase.isHalqahAdmin(signedIn: true, role: .superadmin, groups: []))
        XCTAssertTrue(AppPhase.isHalqahAdmin(signedIn: true, role: .superadmin, groups: [sheikh]))
    }

    func testRunningOneHalqahIsEnough() {
        XCTAssertTrue(AppPhase.isHalqahAdmin(signedIn: true, role: .administrator, groups: [sheikh, runs, joined]))
        // An older server sends no role in a Halqah, but says who manages it.
        let older = MemberGroup(id: "usa", name: "USA", canManage: true)
        XCTAssertTrue(AppPhase.isHalqahAdmin(signedIn: true, role: .member, groups: [older]))
    }

    /// The owner's words: a Super admin, an Admin or a manager (an
    /// Administrator) by role, whatever the list holds.
    func testTheRoleOfAnAdminOrAnAdministratorIsEnough() {
        XCTAssertTrue(AppPhase.isHalqahAdmin(signedIn: true, role: .admin, groups: []))
        XCTAssertTrue(AppPhase.isHalqahAdmin(signedIn: true, role: .admin, groups: [sheikh, joined]))
        XCTAssertTrue(AppPhase.isHalqahAdmin(signedIn: true, role: .administrator, groups: [sheikh]))
    }

    func testAPlainMemberIsNoAdmin() {
        XCTAssertFalse(AppPhase.isHalqahAdmin(signedIn: true, role: .member, groups: []))
        XCTAssertFalse(AppPhase.isHalqahAdmin(signedIn: true, role: .member, groups: [sheikh, joined]))
    }

    func testNobodySignedInIsAnAdmin() {
        XCTAssertFalse(AppPhase.isHalqahAdmin(signedIn: false, role: .superadmin, groups: [runs]))
        XCTAssertFalse(AppPhase.isHalqahAdmin(signedIn: false, role: .admin, groups: []))
        XCTAssertFalse(AppPhase.isHalqahAdmin(signedIn: false, role: .member, groups: []))
    }

    /// Being on the full app's list is not being an admin (owner, 21:05:
    /// regular users are not shown it even when signed in).
    func testBeingOfferedTheFullAppDoesNotMakeAnAdmin() async {
        XCTAssertFalse(AppPhase(offered: true, chosen: false).isHalqahAdmin)
        XCTAssertFalse(AppPhase(offered: true, chosen: false).showsHalqahSectionButton)
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            phase.heard(role: .member, groups: [sheikh, joined])
            phase.heard(fullApp: true)
            XCTAssertTrue(phase.isOffered)
            XCTAssertFalse(phase.isHalqahAdmin)
            XCTAssertFalse(phase.showsHalqahSectionButton)
        }
    }

    /// Kept on the phone like the offer, so the app opens the same way with
    /// no connection; signing out forgets it.
    func testTheRuleIsKeptOnThePhoneAndForgottenOnSignOut() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            XCTAssertFalse(phase.isHalqahAdmin, "Nobody is an admin until their groups say so")
            phase.heard(role: .member, groups: [sheikh, runs])
            XCTAssertTrue(phase.isHalqahAdmin)
            XCTAssertTrue(AppPhase(defaults: defaults).isHalqahAdmin, "Kept for the next launch")
            phase.heard(role: .member, groups: [sheikh, joined])
            XCTAssertFalse(phase.isHalqahAdmin, "No longer running a Halqah: no longer an admin")
            phase.heard(role: .admin, groups: [sheikh, joined])
            XCTAssertTrue(phase.isHalqahAdmin, "An Admin by role")

            phase.heard(role: .superadmin, groups: [])
            phase.heard(fullApp: true)
            XCTAssertTrue(phase.isHalqahAdmin)
            phase.signedOut()
            XCTAssertFalse(phase.isHalqahAdmin)
            XCTAssertFalse(defaults.bool(forKey: AppPhase.runsHalqahsKey))
            XCTAssertFalse(AppPhase(defaults: defaults).isHalqahAdmin)
        }
    }

    /// The fixed state of the UI tests is not changed by a server answer or a
    /// sign-out.
    func testAFixedAdminIsNotChangedByTheServer() {
        let admin = AppPhase(offered: false, chosen: false, runsHalqahs: true)
        admin.heard(role: .member, groups: [])
        admin.signedOut()
        XCTAssertTrue(admin.isHalqahAdmin)
        XCTAssertFalse(AppPhase(offered: false, chosen: false).isHalqahAdmin)
    }

    // MARK: - Where the button is

    /// More never has it, for anyone (owner, 21:05: "Halqa section
    /// shouoldnt be in More"); the full app keeps My Halqahs on its Halqah tab.
    func testMoreNeverShowsTheButton() {
        XCTAssertEqual(MoreTabView.top(AppPhase(offered: false, chosen: false)), .nothing)
        XCTAssertEqual(MoreTabView.top(AppPhase(offered: false, chosen: false, runsHalqahs: true)), .nothing, "Not for an admin either")
        XCTAssertEqual(MoreTabView.top(AppPhase(offered: true, chosen: false, runsHalqahs: true)), .nothing, "Offered, with the switch off")
        XCTAssertEqual(MoreTabView.top(AppPhase(offered: true, chosen: true)), .myHalqahs)
        XCTAssertEqual(MoreTabView.top(AppPhase(offered: true, chosen: true, runsHalqahs: true)), .myHalqahs)
    }

    /// An admin offered the full app has the button on the Admin sign-in
    /// page in Phase 1, and loses it when they turn the full app on, which
    /// has My Halqahs on its Halqah tab instead.
    func testTheButtonGoesWhenTheFullAppIsTurnedOn() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            phase.heard(role: .superadmin, groups: [])
            phase.heard(fullApp: true)
            XCTAssertTrue(phase.showsHalqahSectionButton)
            XCTAssertEqual(MoreTabView.top(phase), .nothing)
            phase.choose(true)
            XCTAssertFalse(phase.showsHalqahSectionButton)
            XCTAssertEqual(MoreTabView.top(phase), .myHalqahs)
            phase.choose(false)
            XCTAssertTrue(phase.showsHalqahSectionButton)
            XCTAssertEqual(MoreTabView.top(phase), .nothing)
        }
    }

    // MARK: - The account on this phone

    /// An Administrator whose account the Our Sheikh visitor sign-in made is
    /// an admin like any other: the Admin sign-in page shows the account (the
    /// sign-in card's Apple sign-in would make another account, without the
    /// Halqah) and the button, More does not, and a link to the Halqah opens it.
    func testAVisitorMadeAdministratorKeepsTheAccountAndTheHalqahs() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            let (model, _) = makeModel(groups: Fixture.visitorAdministratorGroups, profile: Fixture.visitorAdministratorProfile, phase: phase)
            await model.refresh()
            XCTAssertEqual(model.phase, .ready)
            XCTAssertTrue(model.isVisitor)
            XCTAssertTrue(model.isHalqahAdmin)
            XCTAssertFalse(model.isPlainVisitor)
            XCTAssertEqual(AdminAccessView.card(for: model), .account, "Signed in as, the button and Sign out; never the sign-in card")
            XCTAssertTrue(AdminAccessView.offersHalqahSection(model, phase: phase))
            XCTAssertTrue(phase.isHalqahAdmin)
            XCTAssertFalse(phase.isOffered)
            XCTAssertTrue(phase.showsHalqahSectionButton)
            XCTAssertEqual(MoreTabView.top(phase), .nothing)
            XCTAssertEqual(PhaseOneRoutes.destination(forGroup: "usa", fullApp: phase.showsFullApp, halqahAdmin: phase.isHalqahAdmin), .halqah)
        }
    }

    /// An Admin by the account's role is shown the button.
    func testAnAdminIsShownTheButton() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            let (model, _) = makeModel(groups: Fixture.adminGroups, profile: Fixture.adminProfile, phase: phase)
            await model.refresh()
            XCTAssertEqual(model.phase, .ready)
            XCTAssertEqual(model.role, .admin)
            XCTAssertTrue(model.isHalqahAdmin)
            XCTAssertTrue(phase.isHalqahAdmin)
            XCTAssertEqual(AdminAccessView.card(for: model), .account)
            XCTAssertTrue(AdminAccessView.offersHalqahSection(model, phase: phase))
            XCTAssertEqual(MoreTabView.top(phase), .nothing)
        }
    }

    /// A visitor of Our Sheikh with nothing to run keeps the sign-in card
    /// and Phase 1 as it is.
    func testAPlainVisitorKeepsTheSignInCard() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            let (model, _) = makeModel(groups: Fixture.visitorGroups, profile: Fixture.visitorProfile, phase: phase)
            await model.refresh()
            XCTAssertEqual(model.phase, .ready)
            XCTAssertTrue(model.isVisitor)
            XCTAssertFalse(model.isHalqahAdmin)
            XCTAssertTrue(model.isPlainVisitor)
            XCTAssertEqual(AdminAccessView.card(for: model), .signIn)
            XCTAssertFalse(AdminAccessView.offersHalqahSection(model, phase: phase))
            XCTAssertFalse(phase.isHalqahAdmin)
            XCTAssertEqual(MoreTabView.top(phase), .nothing)
        }
    }

    /// A member who runs no Halqah and is not offered the full app: their
    /// account on the Admin sign-in page, no button, and Phase 1 as everyone
    /// sees it.
    func testAPlainMemberSeesPhaseOneAsEveryoneDoes() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            let (model, _) = makeModel(groups: Fixture.memberGroups, profile: Fixture.memberProfile, phase: phase)
            await model.refresh()
            XCTAssertEqual(model.phase, .ready)
            XCTAssertFalse(model.isVisitor)
            XCTAssertFalse(model.isHalqahAdmin)
            XCTAssertFalse(model.isPlainVisitor)
            XCTAssertEqual(AdminAccessView.card(for: model), .account)
            XCTAssertFalse(AdminAccessView.offersHalqahSection(model, phase: phase))
            XCTAssertFalse(phase.isHalqahAdmin)
            XCTAssertEqual(MoreTabView.top(phase), .nothing)
            XCTAssertEqual(PhaseOneRoutes.destination(forGroup: "uk", fullApp: phase.showsFullApp, halqahAdmin: phase.isHalqahAdmin), .moreTab)
        }
    }

    /// A member the admins put on the full app's list, signed in: the switch
    /// to the full app, but no button, and their Halqah links land on More
    /// while the switch is off.
    func testAMemberOnTheFullAppListIsShownNoButton() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            let (model, _) = makeModel(groups: Fixture.memberGroups, profile: Fixture.chosenMemberProfile, phase: phase)
            await model.refresh()
            XCTAssertEqual(model.phase, .ready)
            XCTAssertTrue(phase.isOffered)
            XCTAssertFalse(model.isHalqahAdmin)
            XCTAssertFalse(phase.isHalqahAdmin)
            XCTAssertFalse(phase.showsHalqahSectionButton)
            XCTAssertEqual(AdminAccessView.card(for: model), .account)
            XCTAssertFalse(AdminAccessView.offersHalqahSection(model, phase: phase))
            XCTAssertEqual(MoreTabView.top(phase), .nothing)
            XCTAssertEqual(PhaseOneRoutes.destination(forGroup: "uk", fullApp: phase.showsFullApp, halqahAdmin: phase.isHalqahAdmin), .moreTab)
        }
    }

    func testSigningOutForgetsTheAdmin() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            let (model, store) = makeModel(groups: Fixture.superAdminGroups, profile: Fixture.superAdminProfile, phase: phase)
            await model.refresh()
            XCTAssertTrue(model.isHalqahAdmin)
            XCTAssertTrue(phase.isHalqahAdmin)
            XCTAssertTrue(phase.isOffered)
            XCTAssertTrue(AdminAccessView.offersHalqahSection(model, phase: phase))
            XCTAssertTrue(FullHalqahSectionView.staysOpen(model, phase: phase))
            await model.signOut()
            XCTAssertNil(store.load())
            XCTAssertEqual(model.phase, .signedOut)
            XCTAssertFalse(model.isHalqahAdmin)
            XCTAssertFalse(phase.isHalqahAdmin)
            XCTAssertFalse(phase.isOffered)
            XCTAssertFalse(defaults.bool(forKey: AppPhase.runsHalqahsKey))
            XCTAssertEqual(AdminAccessView.card(for: model), .signIn)
            XCTAssertFalse(AdminAccessView.offersHalqahSection(model, phase: phase), "Signing out takes the button away at once")
            XCTAssertFalse(FullHalqahSectionView.staysOpen(model, phase: phase), "and closes the Halqah section")
            XCTAssertEqual(MoreTabView.top(phase), .nothing)
        }
    }

    /// Also when the Our Sheikh visitor's key cannot be taken off the phone
    /// (the unsigned test host has no keychain): the account and its sign-in
    /// are gone all the same.
    func testDeletingTheAccountForgetsTheAdmin() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            let (model, store) = makeModel(groups: Fixture.visitorAdministratorGroups, profile: Fixture.visitorAdministratorProfile, phase: phase)
            await model.refresh()
            XCTAssertTrue(phase.isHalqahAdmin)
            XCTAssertTrue(AdminAccessView.offersHalqahSection(model, phase: phase))
            await model.deleteAccount()
            XCTAssertNil(store.load())
            XCTAssertEqual(model.phase, .signedOut)
            XCTAssertFalse(model.isHalqahAdmin)
            XCTAssertFalse(phase.isHalqahAdmin)
            XCTAssertFalse(defaults.bool(forKey: AppPhase.runsHalqahsKey))
            XCTAssertFalse(AdminAccessView.offersHalqahSection(model, phase: phase))
            XCTAssertFalse(FullHalqahSectionView.staysOpen(model, phase: phase))
            XCTAssertEqual(MoreTabView.top(phase), .nothing)
        }
    }

    /// The server no longer knows the session (signed out elsewhere, or it
    /// ran out): the next answer, a 401, takes the button away.
    func testARefusedSessionTakesTheButtonAway() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            let (model, store) = makeModel(groups: Fixture.visitorAdministratorGroups, profile: Fixture.visitorAdministratorProfile, phase: phase)
            await model.refresh()
            XCTAssertTrue(AdminAccessView.offersHalqahSection(model, phase: phase))
            AdminStubProtocol.serve(groups: "{}", profile: "{}", status: 401)
            await model.refresh(quietly: true)
            XCTAssertNil(store.load())
            XCTAssertEqual(model.phase, .signedOut)
            XCTAssertFalse(phase.isHalqahAdmin)
            XCTAssertFalse(AdminAccessView.offersHalqahSection(model, phase: phase))
            XCTAssertFalse(FullHalqahSectionView.staysOpen(model, phase: phase))
        }
    }

    /// The phone has no account (signed out elsewhere, or the session ran
    /// out): what an account left behind is forgotten.
    func testAPhoneWithNobodySignedInHasNoAdmin() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            phase.heard(role: .superadmin, groups: [])
            let (model, _) = makeModel(groups: Fixture.superAdminGroups, profile: Fixture.superAdminProfile, signedIn: false, phase: phase)
            await model.refresh()
            XCTAssertEqual(model.phase, .signedOut)
            XCTAssertFalse(model.isHalqahAdmin)
            XCTAssertFalse(phase.isHalqahAdmin)
            XCTAssertEqual(AdminAccessView.card(for: model), .signIn)
            XCTAssertFalse(AdminAccessView.offersHalqahSection(model, phase: phase))
            XCTAssertEqual(MoreTabView.top(phase), .nothing)
        }
    }

    /// The Full Halqah section stays open while its account loads, cannot be
    /// read, or is an admin, and closes once it is not, or once the phone has
    /// forgotten the admin.
    func testTheFullHalqahSectionStaysOnlyForAnAdmin() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            phase.heard(role: .administrator, groups: [sheikh, runs])
            let (admin, _) = makeModel(groups: Fixture.visitorAdministratorGroups, profile: Fixture.visitorAdministratorProfile, phase: phase)
            XCTAssertEqual(admin.phase, .loading)
            XCTAssertTrue(FullHalqahSectionView.staysOpen(admin, phase: phase), "Loading")
            await admin.refresh()
            XCTAssertTrue(FullHalqahSectionView.staysOpen(admin, phase: phase), "An admin")

            // A phase that still says admin: the page's own account decides.
            let stale = AppPhase(offered: false, chosen: false, runsHalqahs: true)
            let (member, _) = makeModel(groups: Fixture.memberGroups, profile: Fixture.memberProfile, phase: stale)
            await member.refresh()
            XCTAssertEqual(member.phase, .ready)
            XCTAssertFalse(FullHalqahSectionView.staysOpen(member, phase: stale), "No longer an admin")

            phase.signedOut()
            XCTAssertFalse(FullHalqahSectionView.staysOpen(admin, phase: phase), "Forgotten on the phone")
        }
    }

    // MARK: - Signing out an account the visitor sign-in made

    /// Only an account the Our Sheikh visitor sign-in made is asked: it has
    /// no other way to sign in. The phone knows it from the profile's answer,
    /// from its own record of the visitor sign-in, or from the profile's last
    /// answer kept for that member.
    func testOnlyAVisitorMadeAccountIsAskedBeforeSigningOut() {
        let member = Fixture.memberID
        XCTAssertTrue(GroupsModel.asksBeforeSignOut(isVisitor: true, memberID: member, admittedGuestID: nil, lastVisitorID: nil), "The profile says so")
        XCTAssertTrue(GroupsModel.asksBeforeSignOut(isVisitor: false, memberID: member, admittedGuestID: member, lastVisitorID: nil), "The phone's visitor sign-in admitted it as a guest")
        XCTAssertTrue(GroupsModel.asksBeforeSignOut(isVisitor: false, memberID: member, admittedGuestID: nil, lastVisitorID: member), "The profile said so before")
        XCTAssertFalse(GroupsModel.asksBeforeSignOut(isVisitor: false, memberID: member, admittedGuestID: nil, lastVisitorID: nil), "An account signed in with Apple")
        XCTAssertFalse(GroupsModel.asksBeforeSignOut(isVisitor: false, memberID: member, admittedGuestID: "another-member", lastVisitorID: "another-member"), "What the phone knows of another account")
        XCTAssertFalse(GroupsModel.asksBeforeSignOut(isVisitor: false, memberID: nil, admittedGuestID: member, lastVisitorID: member), "Nobody signed in")
    }

    /// The groups cannot be read: the page fails, keeps its Sign out in
    /// reach, and has read no profile. A visitor-made account is asked all
    /// the same, from what the phone knows: the profile's last answer kept
    /// on the phone, or the phone's own record of the visitor sign-in.
    func testAVisitorMadeAccountIsAskedWhenItsGroupsCannotBeRead() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            // The app opening heard the profile of this account.
            let (service, _) = makeService(groups: Fixture.visitorGroups, profile: Fixture.visitorProfile)
            await phase.refresh(using: service)
            XCTAssertEqual(phase.visitorMemberID, Fixture.memberID)
            let (model, store) = makeModel(groups: "{}", profile: Fixture.visitorProfile, phase: phase)
            AdminStubProtocol.serve(groups: "{}", profile: Fixture.visitorProfile, groupsStatus: 500)
            await model.refresh()
            guard case .failed = model.phase else { return XCTFail("The groups did not fail: \(model.phase)") }
            XCTAssertTrue(model.showsAccount, "Sign out stays in reach")
            XCTAssertFalse(model.isVisitor, "No profile was read")
            await model.requestSignOut()
            XCTAssertTrue(model.isConfirmingSignOut, "Asked first")
            XCTAssertNotNil(store.load(), "Nothing is signed out by the question")
        }
        await withDefaults { defaults in
            // A phone that has heard nothing, with its record of the visitor sign-in.
            let phase = AppPhase(defaults: defaults)
            let (model, store) = makeModel(groups: "{}", profile: Fixture.visitorProfile, phase: phase, admittedGuest: Fixture.memberID)
            AdminStubProtocol.serve(groups: "{}", profile: Fixture.visitorProfile, groupsStatus: 500)
            await model.refresh()
            guard case .failed = model.phase else { return XCTFail("The groups did not fail: \(model.phase)") }
            XCTAssertNil(phase.visitorMemberID)
            await model.requestSignOut()
            XCTAssertTrue(model.isConfirmingSignOut, "Asked first")
            XCTAssertNotNil(store.load())
        }
    }

    /// The profile has not answered yet (the page has only just opened), or
    /// did not answer after the groups loaded, when the Admin sign-in page
    /// already shows the account and its Sign out: a visitor-made account is
    /// asked.
    func testAVisitorMadeAccountIsAskedBeforeItsProfileAnswers() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            let (model, store) = makeModel(groups: Fixture.visitorGroups, profile: Fixture.visitorProfile, phase: phase, admittedGuest: Fixture.memberID)
            XCTAssertEqual(model.phase, .loading, "Nothing has answered")
            XCTAssertFalse(model.isVisitor)
            await model.requestSignOut()
            XCTAssertTrue(model.isConfirmingSignOut, "Asked first")
            XCTAssertNotNil(store.load())
        }
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            phase.heard(isVisitor: true, memberID: Fixture.memberID)
            let (model, store) = makeModel(groups: Fixture.visitorGroups, profile: Fixture.visitorProfile, phase: phase)
            AdminStubProtocol.serve(groups: Fixture.visitorGroups, profile: "{}", status: 500, groupsStatus: 200)
            await model.refresh()
            XCTAssertEqual(model.phase, .ready)
            XCTAssertFalse(model.isVisitor, "The profile did not answer")
            XCTAssertEqual(AdminAccessView.card(for: model), .account, "The account card, with its Sign out")
            await model.requestSignOut()
            XCTAssertTrue(model.isConfirmingSignOut, "Asked first")
            XCTAssertNotNil(store.load())
            XCTAssertEqual(phase.visitorMemberID, Fixture.memberID, "A profile that did not answer changes nothing kept")
        }
    }

    /// An account signed in with Apple signs out at once even when its groups
    /// cannot be read: the phone knows of no visitor sign-in for it, whatever
    /// it holds of another account.
    func testAnAppleAccountIsNotAskedWhenItsDetailsCannotBeRead() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            let (model, store) = makeModel(groups: Fixture.adminGroups, profile: Fixture.adminProfile, phase: phase, admittedGuest: "another-member")
            await model.refresh()
            XCTAssertFalse(model.isVisitor)
            XCTAssertNil(phase.visitorMemberID)
            phase.heard(isVisitor: true, memberID: "another-member")
            AdminStubProtocol.serve(groups: "{}", profile: Fixture.adminProfile, groupsStatus: 500)
            await model.refresh()
            guard case .failed = model.phase else { return XCTFail("The groups did not fail: \(model.phase)") }
            await model.requestSignOut()
            XCTAssertFalse(model.isConfirmingSignOut, "No question")
            XCTAssertNil(store.load(), "Signed out at once")
            XCTAssertEqual(model.phase, .signedOut)
        }
    }

    /// The profile's answer is kept on the phone with the account it is
    /// about, by the app opening and by any page that reads it; a later
    /// answer replaces it, and signing out or deleting the account forgets
    /// it. The fixed state of the UI tests keeps nothing.
    func testThePhoneKeepsTheProfilesVisitorAnswerForItsAccount() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            XCTAssertNil(phase.visitorMemberID)
            let (model, _) = makeModel(groups: Fixture.visitorAdministratorGroups, profile: Fixture.visitorAdministratorProfile, phase: phase)
            await model.refresh()
            XCTAssertEqual(phase.visitorMemberID, Fixture.memberID, "Heard by the page")
            XCTAssertEqual(AppPhase(defaults: defaults).visitorMemberID, Fixture.memberID, "Kept for the next launch")
            phase.heard(isVisitor: false, memberID: Fixture.memberID)
            XCTAssertNil(phase.visitorMemberID, "A later answer replaces it")
            XCTAssertNil(AppPhase(defaults: defaults).visitorMemberID)
            phase.heard(isVisitor: true, memberID: Fixture.memberID)
            await model.signOut()
            XCTAssertNil(phase.visitorMemberID, "Signing out forgets it")
            XCTAssertNil(defaults.string(forKey: AppPhase.visitorMemberIDKey))
        }
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            let (service, _) = makeService(groups: Fixture.visitorGroups, profile: Fixture.visitorProfile)
            await phase.refresh(using: service)
            XCTAssertEqual(phase.visitorMemberID, Fixture.memberID, "Heard when the app opens")
            let (model, _) = makeModel(groups: Fixture.visitorGroups, profile: Fixture.visitorProfile, phase: phase)
            await model.refresh()
            await model.deleteAccount()
            XCTAssertEqual(model.phase, .signedOut)
            XCTAssertNil(phase.visitorMemberID, "Deleting the account forgets it")
            XCTAssertNil(defaults.string(forKey: AppPhase.visitorMemberIDKey))
        }
        let fixed = AppPhase(offered: false, chosen: false)
        fixed.heard(isVisitor: true, memberID: Fixture.memberID)
        XCTAssertNil(fixed.visitorMemberID)
    }

    /// Sign out on a visitor-made admin's account asks first and signs
    /// nothing out; Cancel keeps it; the question's own Sign out signs out.
    func testAVisitorMadeAdminIsAskedAndStaysSignedInUntilTheySaySo() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            let (model, store) = makeModel(groups: Fixture.visitorAdministratorGroups, profile: Fixture.visitorAdministratorProfile, phase: phase)
            await model.refresh()
            XCTAssertTrue(model.isVisitor)
            await model.requestSignOut()
            XCTAssertTrue(model.isConfirmingSignOut, "Asked first")
            XCTAssertNotNil(store.load(), "Nothing is signed out by the question")
            XCTAssertEqual(model.phase, .ready)
            XCTAssertTrue(AdminAccessView.offersHalqahSection(model, phase: phase))

            model.isConfirmingSignOut = false // Cancel
            XCTAssertNotNil(store.load())
            XCTAssertTrue(phase.isHalqahAdmin)

            await model.requestSignOut()
            XCTAssertTrue(model.isConfirmingSignOut)
            await model.signOut() // the question's Sign out
            XCTAssertNil(store.load())
            XCTAssertEqual(model.phase, .signedOut)
            XCTAssertFalse(model.isConfirmingSignOut)
            XCTAssertFalse(phase.isHalqahAdmin)
        }
    }

    /// A plain visitor of Our Sheikh, signing out from More, is asked too.
    func testAPlainVisitorIsAskedBeforeSigningOut() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            let (model, store) = makeModel(groups: Fixture.visitorGroups, profile: Fixture.visitorProfile, phase: phase)
            await model.refresh()
            XCTAssertTrue(model.showsAccount, "More's account section, with its Sign out")
            await model.requestSignOut()
            XCTAssertTrue(model.isConfirmingSignOut)
            XCTAssertNotNil(store.load())
        }
    }

    /// An account signed in with Apple signs out at once, with no question.
    func testAnAppleAccountSignsOutWithNoQuestion() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            let (model, store) = makeModel(groups: Fixture.adminGroups, profile: Fixture.adminProfile, phase: phase)
            await model.refresh()
            XCTAssertFalse(model.isVisitor)
            XCTAssertTrue(phase.isHalqahAdmin)
            await model.requestSignOut()
            XCTAssertFalse(model.isConfirmingSignOut)
            XCTAssertNil(store.load())
            XCTAssertEqual(model.phase, .signedOut)
            XCTAssertFalse(phase.isHalqahAdmin)
        }
    }

    /// The question and its words are in Urdu too.
    func testTheQuestionHasItsUrdu() throws {
        let path = Bundle.main.path(forResource: "ur", ofType: "lproj")
        try XCTSkipIf(path == nil, "The Urdu strings are not visible to this test host")
        let urdu = try XCTUnwrap(path.flatMap { Bundle(path: $0) })
        let keys = [
            "Sign out of this account?",
            "This account was made when you joined Our Sheikh's Zikr on this phone. It has no other way to sign in, so after you sign out you cannot open it again.",
            "Sign out", "Cancel",
        ]
        let fullStop: UInt32 = 0x06D4
        for key in keys {
            let value = urdu.localizedString(forKey: key, value: nil, table: nil)
            XCTAssertNotEqual(value, key, "No Urdu for \(key)")
            XCTAssertEqual(value.unicodeScalars.last?.value == fullStop, key.hasSuffix("."), key)
        }
    }

    // MARK: - Learned when the app opens

    /// The app opening (`AppPhase.refresh`), before any Halqah page has
    /// loaded, learns that the account runs a Halqah, so a link to it opens
    /// it, and a link that landed on More before that opens now.
    func testTheAppOpeningAloneLearnsAnAdmin() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            let (service, _) = makeService(groups: Fixture.runsUSAGroups, profile: Fixture.runsUSAProfile)
            XCTAssertEqual(PhaseOneRoutes.destination(forGroup: "usa", fullApp: phase.showsFullApp, halqahAdmin: phase.isHalqahAdmin), .moreTab, "Before the app has heard: More")
            await phase.refresh(using: service)
            XCTAssertTrue(phase.isHalqahAdmin)
            XCTAssertFalse(phase.isOffered)
            XCTAssertTrue(AppPhase(defaults: defaults).isHalqahAdmin, "Kept for the next launch")
            XCTAssertEqual(PhaseOneRoutes.destination(forGroup: "usa", fullApp: phase.showsFullApp, halqahAdmin: phase.isHalqahAdmin), .halqah)
            let waiting = PhaseOneRoutes.AwaitedGroup(id: "usa", memberID: Fixture.memberID, signOuts: phase.signOuts)
            XCTAssertEqual(PhaseOneRoutes.awaitedGroup(waiting, memberID: service.memberID, signOuts: phase.signOuts, fullApp: phase.showsFullApp, halqahAdmin: phase.isHalqahAdmin), "usa", "The link left on More opens")
        }
    }

    /// The groups list not answering keeps what the phone knew; the profile
    /// that did answer is heard.
    func testAFailedGroupsListKeepsWhatThePhoneKnew() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            phase.heard(role: .administrator, groups: [sheikh, runs])
            let (service, store) = makeService(groups: "{}", profile: Fixture.chosenMemberProfile)
            AdminStubProtocol.serve(groups: "{}", profile: Fixture.chosenMemberProfile, groupsStatus: 500)
            await phase.refresh(using: service)
            XCTAssertNotNil(store.load())
            XCTAssertTrue(phase.isHalqahAdmin, "No answer: the last one stands")
            XCTAssertTrue(AppPhase(defaults: defaults).isHalqahAdmin)
            XCTAssertTrue(phase.isOffered)
        }
    }

    /// A refused session when the app opens forgets the admin and the offer.
    func testARefusedSessionWhenTheAppOpensForgetsTheAdmin() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            phase.heard(role: .superadmin, groups: [])
            phase.heard(fullApp: true)
            let (service, store) = makeService(groups: "{}", profile: "{}")
            AdminStubProtocol.serve(groups: "{}", profile: "{}", status: 401)
            await phase.refresh(using: service)
            XCTAssertNil(store.load())
            XCTAssertFalse(phase.isHalqahAdmin)
            XCTAssertFalse(phase.isOffered)
            XCTAssertFalse(defaults.bool(forKey: AppPhase.runsHalqahsKey))
        }
    }

    /// Nobody signed in when the app opens: no admin.
    func testNobodySignedInWhenTheAppOpensIsNoAdmin() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            phase.heard(role: .superadmin, groups: [])
            let (service, _) = makeService(groups: Fixture.superAdminGroups, profile: Fixture.superAdminProfile, signedIn: false)
            await phase.refresh(using: service)
            XCTAssertFalse(phase.isHalqahAdmin)
            XCTAssertFalse(defaults.bool(forKey: AppPhase.runsHalqahsKey))
        }
    }

    /// A link that landed on More while the phone did not yet know the
    /// account runs Halqahs opens its Halqah once the phone knows; for anyone
    /// else it stays on More.
    func testALinkLeftOnMoreOpensOnceThePhoneKnowsTheAdmin() {
        let member = Fixture.memberID
        let usa = PhaseOneRoutes.AwaitedGroup(id: "usa", memberID: member, signOuts: 0)
        XCTAssertEqual(PhaseOneRoutes.awaitedGroup(usa, memberID: member, signOuts: 0, fullApp: false, halqahAdmin: true), "usa")
        XCTAssertNil(PhaseOneRoutes.awaitedGroup(usa, memberID: member, signOuts: 0, fullApp: false, halqahAdmin: false), "Not an admin: More it stays")
        XCTAssertNil(PhaseOneRoutes.awaitedGroup(nil, memberID: member, signOuts: 0, fullApp: false, halqahAdmin: true), "Nothing waiting")
        let sheikhs = PhaseOneRoutes.AwaitedGroup(id: HalqahStage.ourSheikhID, memberID: member, signOuts: 0)
        XCTAssertNil(PhaseOneRoutes.awaitedGroup(sheikhs, memberID: member, signOuts: 0, fullApp: false, halqahAdmin: true), "Our Sheikh's goes to its stage and never waits")
    }

    /// A link left on More is kept with the account it came to: it opens for
    /// that account alone, and never once any account has signed out since,
    /// so a member's link does not open for the next admin to sign in.
    func testALinkLeftOnMoreOpensOnlyForTheAccountItCameTo() {
        let usa = PhaseOneRoutes.AwaitedGroup(id: "usa", memberID: "member-a", signOuts: 2)
        XCTAssertEqual(PhaseOneRoutes.awaitedGroup(usa, memberID: "member-a", signOuts: 2, fullApp: false, halqahAdmin: true), "usa")
        XCTAssertNil(PhaseOneRoutes.awaitedGroup(usa, memberID: "member-b", signOuts: 2, fullApp: false, halqahAdmin: true), "Another account")
        XCTAssertNil(PhaseOneRoutes.awaitedGroup(usa, memberID: "member-b", signOuts: 3, fullApp: false, halqahAdmin: true), "The next account, after a sign-out")
        XCTAssertNil(PhaseOneRoutes.awaitedGroup(usa, memberID: "member-a", signOuts: 3, fullApp: false, halqahAdmin: true), "Signed out since, even when the same account is back")
        XCTAssertNil(PhaseOneRoutes.awaitedGroup(usa, memberID: nil, signOuts: 2, fullApp: false, halqahAdmin: true), "Nobody signed in")
        let nobodys = PhaseOneRoutes.AwaitedGroup(id: "usa", memberID: nil, signOuts: 2)
        XCTAssertNil(PhaseOneRoutes.awaitedGroup(nobodys, memberID: "member-a", signOuts: 2, fullApp: false, halqahAdmin: true), "A link that came with nobody signed in")
    }

    /// Every sign-out on the phone is counted, a member's who runs nothing
    /// included (nothing else on the phone changes for it), so a link left
    /// waiting is dropped. The fixed state of the UI tests counts nothing.
    func testEverySignOutIsCounted() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            XCTAssertEqual(phase.signOuts, 0)
            let (model, _) = makeModel(groups: Fixture.memberGroups, profile: Fixture.memberProfile, phase: phase)
            await model.refresh()
            XCTAssertFalse(phase.isHalqahAdmin)
            let waiting = PhaseOneRoutes.AwaitedGroup(id: "uk", memberID: model.service.memberID, signOuts: phase.signOuts)
            XCTAssertEqual(waiting.memberID, Fixture.memberID)
            await model.signOut()
            XCTAssertEqual(phase.signOuts, 1)
            XCTAssertFalse(phase.isHalqahAdmin, "Nothing changed for the admin")
            // The next account to sign in on More is an admin of the Halqah section.
            phase.heard(role: .administrator, groups: [sheikh, runs])
            XCTAssertTrue(phase.isHalqahAdmin)
            XCTAssertNil(PhaseOneRoutes.awaitedGroup(waiting, memberID: "another-member", signOuts: phase.signOuts, fullApp: phase.showsFullApp, halqahAdmin: phase.isHalqahAdmin), "The member's link stays on More")
            XCTAssertNil(PhaseOneRoutes.awaitedGroup(waiting, memberID: Fixture.memberID, signOuts: phase.signOuts, fullApp: phase.showsFullApp, halqahAdmin: phase.isHalqahAdmin), "And for the member, back again")
            phase.signedOut()
            XCTAssertEqual(phase.signOuts, 2)
        }
        let fixed = AppPhase(offered: false, chosen: false)
        fixed.signedOut()
        XCTAssertEqual(fixed.signOuts, 0)
    }

    // MARK: - Links to a Halqah

    /// In Phase 1 an admin's Halqah links open the Halqah, as the full app
    /// does; everyone else's land on More. Our Sheikh's goes to its live
    /// stage on the Zikr tab for everyone, as before.
    func testAnAdminsHalqahLinkOpensTheHalqahInPhaseOne() {
        XCTAssertEqual(PhaseOneRoutes.destination(forGroup: "usa", fullApp: false, halqahAdmin: true), .halqah)
        XCTAssertEqual(PhaseOneRoutes.destination(forGroup: "silsila-markaz", fullApp: false, halqahAdmin: true), .halqah)
        XCTAssertEqual(PhaseOneRoutes.destination(forGroup: HalqahStage.ourSheikhID, fullApp: false, halqahAdmin: true), .sheikhStage)

        XCTAssertEqual(PhaseOneRoutes.destination(forGroup: "usa", fullApp: false, halqahAdmin: false), .moreTab)
        XCTAssertEqual(PhaseOneRoutes.destination(forGroup: HalqahStage.ourSheikhID, fullApp: false, halqahAdmin: false), .sheikhStage)

        XCTAssertEqual(PhaseOneRoutes.destination(forGroup: "usa", fullApp: true, halqahAdmin: false), .halqah)
        XCTAssertEqual(PhaseOneRoutes.destination(forGroup: HalqahStage.ourSheikhID, fullApp: true, halqahAdmin: true), .halqah)
    }

    /// A Halqah a link opened stays open in Phase 1 only while the phone
    /// holds an admin of the Halqah section; the full app keeps it.
    func testALinkedHalqahStaysOpenOnlyForAnAdminInPhaseOne() {
        XCTAssertTrue(PhaseOneRoutes.keepsLinkedGroup(fullApp: false, halqahAdmin: true))
        XCTAssertFalse(PhaseOneRoutes.keepsLinkedGroup(fullApp: false, halqahAdmin: false), "Phase 1, no admin: it closes")
        XCTAssertTrue(PhaseOneRoutes.keepsLinkedGroup(fullApp: true, halqahAdmin: false), "The full app keeps it")
        XCTAssertTrue(PhaseOneRoutes.keepsLinkedGroup(fullApp: true, halqahAdmin: true))
    }

    /// An admin's Halqah, opened by a link in Phase 1: signing out, deleting
    /// the account or a refused session closes it (the sheet would otherwise
    /// keep its Members-only sign-in, and My Halqahs after it, in Phase 1).
    func testLosingTheAdminClosesALinkedHalqahInPhaseOne() async {
        for ending in ["sign out", "delete", "refused"] {
            await withDefaults { defaults in
                let phase = AppPhase(defaults: defaults)
                let (model, _) = makeModel(groups: Fixture.visitorAdministratorGroups, profile: Fixture.visitorAdministratorProfile, phase: phase)
                await model.refresh()
                XCTAssertEqual(PhaseOneRoutes.destination(forGroup: "usa", fullApp: phase.showsFullApp, halqahAdmin: phase.isHalqahAdmin), .halqah, ending)
                XCTAssertTrue(PhaseOneRoutes.keepsLinkedGroup(fullApp: phase.showsFullApp, halqahAdmin: phase.isHalqahAdmin), ending)
                switch ending {
                case "sign out":
                    await model.signOut()
                case "delete":
                    await model.deleteAccount()
                default:
                    AdminStubProtocol.serve(groups: "{}", profile: "{}", status: 401)
                    await model.refresh(quietly: true)
                }
                XCTAssertEqual(model.phase, .signedOut, ending)
                XCTAssertFalse(PhaseOneRoutes.keepsLinkedGroup(fullApp: phase.showsFullApp, halqahAdmin: phase.isHalqahAdmin), ending)
            }
        }
    }

    /// The groups list saying the account runs nothing any more closes it in
    /// Phase 1, and so does the app opening with nobody signed in.
    func testAnAdminNoMoreClosesALinkedHalqahInPhaseOne() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            phase.heard(role: .administrator, groups: [sheikh, runs])
            XCTAssertTrue(PhaseOneRoutes.keepsLinkedGroup(fullApp: phase.showsFullApp, halqahAdmin: phase.isHalqahAdmin))
            let (model, _) = makeModel(groups: Fixture.memberGroups, profile: Fixture.memberProfile, phase: phase)
            await model.refresh()
            XCTAssertEqual(model.phase, .ready)
            XCTAssertFalse(PhaseOneRoutes.keepsLinkedGroup(fullApp: phase.showsFullApp, halqahAdmin: phase.isHalqahAdmin), "Runs nothing any more")
        }
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            phase.heard(role: .superadmin, groups: [])
            let (service, _) = makeService(groups: Fixture.superAdminGroups, profile: Fixture.superAdminProfile, signedIn: false)
            await phase.refresh(using: service)
            XCTAssertFalse(PhaseOneRoutes.keepsLinkedGroup(fullApp: phase.showsFullApp, halqahAdmin: phase.isHalqahAdmin), "Nobody signed in")
        }
    }

    /// In the full app a Halqah a link opened stays open when the account
    /// stops running Halqahs, as it always has; once signing out takes the
    /// full app away as well, it closes.
    func testALinkedHalqahStaysInTheFullApp() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            phase.heard(role: .administrator, groups: [sheikh, runs])
            phase.heard(fullApp: true)
            phase.choose(true)
            XCTAssertTrue(phase.showsFullApp)
            phase.heard(role: .member, groups: [sheikh, joined])
            XCTAssertFalse(phase.isHalqahAdmin)
            XCTAssertTrue(PhaseOneRoutes.keepsLinkedGroup(fullApp: phase.showsFullApp, halqahAdmin: phase.isHalqahAdmin), "The full app keeps it")
            phase.signedOut()
            XCTAssertFalse(phase.showsFullApp)
            XCTAssertFalse(PhaseOneRoutes.keepsLinkedGroup(fullApp: phase.showsFullApp, halqahAdmin: phase.isHalqahAdmin), "Signed out: Phase 1, and it closes")
        }
    }
}

/// What the stub server answers.
private enum Fixture {
    /// The member signed in on the test's phone (`AdminTestSession`).
    static let memberID = "0123456789abcdef0123456789abcdef"
    static let visitorAdministratorGroups = #"{"role":"administrator","groups":[{"id":"our-sheikh","name":"Our Sheikh","canManage":false,"myRole":"member"},{"id":"usa","name":"USA","canManage":true,"myRole":"administrator"},{"id":"uk","name":"UK","canManage":false,"myRole":"member"}]}"#
    static let visitorAdministratorProfile = #"{"memberID":"0123456789abcdef0123456789abcdef","role":"administrator","displayName":"Ahmed","isVisitor":true,"fullApp":false}"#
    static let adminGroups = #"{"role":"admin","groups":[{"id":"our-sheikh","name":"Our Sheikh","canManage":false,"myRole":"member"},{"id":"uk","name":"UK","canManage":true,"myRole":"admin"}]}"#
    static let adminProfile = #"{"memberID":"0123456789abcdef0123456789abcdef","role":"admin","displayName":"Usman","fullApp":false}"#
    static let visitorGroups = #"{"role":"member","groups":[{"id":"our-sheikh","name":"Our Sheikh","canManage":false,"myRole":"member"}]}"#
    static let visitorProfile = #"{"memberID":"0123456789abcdef0123456789abcdef","role":"member","displayName":"Bilal","isVisitor":true,"fullApp":false}"#
    static let memberGroups = #"{"role":"member","groups":[{"id":"our-sheikh","name":"Our Sheikh","canManage":false,"myRole":"member"},{"id":"uk","name":"UK","canManage":false,"myRole":"member"}]}"#
    static let memberProfile = #"{"memberID":"0123456789abcdef0123456789abcdef","role":"member","displayName":"Bilal"}"#
    static let chosenMemberProfile = #"{"memberID":"0123456789abcdef0123456789abcdef","role":"member","displayName":"Bilal","fullApp":true}"#
    /// An account that manages one Halqah, from a server that sends no role
    /// of its own, and is not offered the full app.
    static let runsUSAGroups = #"{"groups":[{"id":"our-sheikh","name":"Our Sheikh","canManage":false,"myRole":"member"},{"id":"usa","name":"USA","canManage":true,"myRole":"administrator"}]}"#
    static let runsUSAProfile = #"{"memberID":"0123456789abcdef0123456789abcdef","role":"administrator","displayName":"Yusuf","fullApp":false}"#
    static let superAdminGroups = #"{"role":"superadmin","groups":[{"id":"our-sheikh","name":"Our Sheikh","canManage":true,"myRole":"superadmin"}],"signedIn":12}"#
    static let superAdminProfile = #"{"memberID":"0123456789abcdef0123456789abcdef","role":"superadmin","displayName":"Hamid","fullApp":true}"#
}

private final class AdminTestSession: MemberSessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var session: MemberSession?

    init(signedIn: Bool) {
        session = signedIn ? .init(token: "halqah-admin", expiresAt: .distantFuture, memberID: Fixture.memberID) : nil
    }

    func load() -> MemberSession? { lock.lock(); defer { lock.unlock() }; return session }
    func save(_ value: MemberSession) { lock.lock(); defer { lock.unlock() }; session = value }
    func delete() { lock.lock(); defer { lock.unlock() }; session = nil }
    func deleteIfCurrent(token: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if let current = session, current.token != token { return false }
        session = nil
        return true
    }
}

/// Answers the groups list and the profile it is given (or the status it is
/// given for both, or for the groups list alone), signing out and deleting
/// the account with 204, and anything else with 404.
private final class AdminStubProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var groupsBody = #"{"groups":[]}"#
    private static var profileBody = "{}"
    private static var status = 200
    private static var groupsStatus: Int?

    static func serve(groups: String, profile: String, status: Int = 200, groupsStatus: Int? = nil) {
        lock.lock(); defer { lock.unlock() }
        groupsBody = groups
        profileBody = profile
        self.status = status
        self.groupsStatus = groupsStatus
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let groups = Self.groupsBody
        let profile = Self.profileBody
        let status = Self.status
        let groupsStatus = Self.groupsStatus ?? status
        Self.lock.unlock()
        let method = request.httpMethod ?? "GET"
        switch (method, request.url?.path ?? "") {
        case ("GET", "/v1/groups"): respond(groupsStatus, groups)
        case ("GET", "/v1/members/me"): respond(status, profile)
        case ("POST", "/v1/members/signout"), ("DELETE", "/v1/members/me"): respond(204, "")
        default: respond(404, "{}")
        }
    }

    override func stopLoading() { }

    private func respond(_ status: Int, _ body: String) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
