import Foundation
import XCTest
@testable import DarulIrfan

/// The Halqah section's admins (owner, 9 December 2026: "all existing admins
/// works without any issue and Full Halqa section button shows up"). One
/// rule (`AppPhase.isHalqahAdmin`): signed in, and the Super admin, an Admin
/// or Administrator of a Halqah of their list (`canManage`), or offered the
/// full app; an account the Our Sheikh visitor sign-in made counts like any
/// other. In Phase 1 such an account finds the Full Halqah section button on
/// More and on the Admin sign-in page, and a link to a Halqah opens it.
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
    private func makeModel(groups: String, profile: String, signedIn: Bool = true, phase: AppPhase) -> (GroupsModel, AdminTestSession) {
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
        return (GroupsModel(service: service, appPhase: phase), store)
    }

    // MARK: - The rule

    func testTheSuperAdminIsAnAdminOfTheHalqahSection() {
        XCTAssertTrue(AppPhase.isHalqahAdmin(signedIn: true, role: .superadmin, groups: [], fullApp: false))
        XCTAssertTrue(AppPhase.isHalqahAdmin(signedIn: true, role: .superadmin, groups: [sheikh], fullApp: false))
    }

    func testRunningOneHalqahIsEnough() {
        XCTAssertTrue(AppPhase.isHalqahAdmin(signedIn: true, role: .administrator, groups: [sheikh, runs, joined], fullApp: false))
        // An older server sends no role in a Halqah, but says who manages it.
        let older = MemberGroup(id: "usa", name: "USA", canManage: true)
        XCTAssertTrue(AppPhase.isHalqahAdmin(signedIn: true, role: .member, groups: [older], fullApp: false))
    }

    func testAnAccountOfferedTheFullAppIsAnAdmin() {
        XCTAssertTrue(AppPhase.isHalqahAdmin(signedIn: true, role: .member, groups: [], fullApp: true))
        XCTAssertTrue(AppPhase.isHalqahAdmin(signedIn: true, role: .member, groups: [sheikh], fullApp: true))
    }

    func testAPlainMemberIsNoAdmin() {
        XCTAssertFalse(AppPhase.isHalqahAdmin(signedIn: true, role: .member, groups: [], fullApp: false))
        XCTAssertFalse(AppPhase.isHalqahAdmin(signedIn: true, role: .member, groups: [sheikh, joined], fullApp: false))
        // The list's role alone, with no Halqah the account manages, is not
        // enough: the rule asks for `canManage`.
        XCTAssertFalse(AppPhase.isHalqahAdmin(signedIn: true, role: .administrator, groups: [sheikh], fullApp: false))
    }

    func testNobodySignedInIsAnAdmin() {
        XCTAssertFalse(AppPhase.isHalqahAdmin(signedIn: false, role: .superadmin, groups: [runs], fullApp: true))
        XCTAssertFalse(AppPhase.isHalqahAdmin(signedIn: false, role: .member, groups: [], fullApp: false))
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

    // MARK: - The button on More

    func testMoreShowsTheButtonToAnAdminInPhaseOneAlone() {
        XCTAssertEqual(MoreTabView.top(AppPhase(offered: false, chosen: false)), .nothing, "Nobody else is shown it")
        XCTAssertEqual(MoreTabView.top(AppPhase(offered: false, chosen: false, runsHalqahs: true)), .halqahSectionButton)
        XCTAssertEqual(MoreTabView.top(AppPhase(offered: true, chosen: false)), .halqahSectionButton, "Offered, with the switch off")
        XCTAssertEqual(MoreTabView.top(AppPhase(offered: true, chosen: true)), .myHalqahs)
        XCTAssertEqual(MoreTabView.top(AppPhase(offered: true, chosen: true, runsHalqahs: true)), .myHalqahs, "Never in the full app")
        XCTAssertFalse(AppPhase(offered: true, chosen: true, runsHalqahs: true).showsHalqahSectionButton)
        XCTAssertTrue(AppPhase(offered: false, chosen: false, runsHalqahs: true).showsHalqahSectionButton)
    }

    /// An account offered the full app has the button in Phase 1, and loses
    /// it when it turns the full app on, which has My Halqahs instead.
    func testTheButtonGoesWhenTheFullAppIsTurnedOn() async {
        await withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            phase.heard(fullApp: true)
            XCTAssertTrue(phase.showsHalqahSectionButton)
            phase.choose(true)
            XCTAssertFalse(phase.showsHalqahSectionButton)
            XCTAssertEqual(MoreTabView.top(phase), .myHalqahs)
            phase.choose(false)
            XCTAssertEqual(MoreTabView.top(phase), .halqahSectionButton)
        }
    }

    // MARK: - The account on this phone

    /// An Administrator whose account the Our Sheikh visitor sign-in made is
    /// an admin like any other: the Admin sign-in page shows the account (the
    /// sign-in card's Apple sign-in would make another account, without the
    /// Halqah), More shows the button, and a link to the Halqah opens it.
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
            XCTAssertTrue(phase.isHalqahAdmin)
            XCTAssertFalse(phase.isOffered)
            XCTAssertTrue(phase.showsHalqahSectionButton)
            XCTAssertEqual(MoreTabView.top(phase), .halqahSectionButton)
            XCTAssertEqual(PhaseOneRoutes.destination(forGroup: "usa", fullApp: phase.showsFullApp, halqahAdmin: phase.isHalqahAdmin), .halqah)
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
            XCTAssertFalse(phase.isHalqahAdmin)
            XCTAssertEqual(MoreTabView.top(phase), .nothing)
        }
    }

    /// A member who runs no Halqah and is not offered the full app: their
    /// account on the Admin sign-in page, and Phase 1 as everyone sees it.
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
            XCTAssertFalse(phase.isHalqahAdmin)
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
            await model.signOut()
            XCTAssertNil(store.load())
            XCTAssertEqual(model.phase, .signedOut)
            XCTAssertFalse(model.isHalqahAdmin)
            XCTAssertFalse(phase.isHalqahAdmin)
            XCTAssertFalse(phase.isOffered)
            XCTAssertFalse(defaults.bool(forKey: AppPhase.runsHalqahsKey))
            XCTAssertEqual(AdminAccessView.card(for: model), .signIn)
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
            await model.deleteAccount()
            XCTAssertNil(store.load())
            XCTAssertEqual(model.phase, .signedOut)
            XCTAssertFalse(model.isHalqahAdmin)
            XCTAssertFalse(phase.isHalqahAdmin)
            XCTAssertFalse(defaults.bool(forKey: AppPhase.runsHalqahsKey))
            XCTAssertEqual(MoreTabView.top(phase), .nothing)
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
            XCTAssertEqual(MoreTabView.top(phase), .nothing)
        }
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
}

/// What the stub server answers.
private enum Fixture {
    static let visitorAdministratorGroups = #"{"role":"administrator","groups":[{"id":"our-sheikh","name":"Our Sheikh","canManage":false,"myRole":"member"},{"id":"usa","name":"USA","canManage":true,"myRole":"administrator"},{"id":"uk","name":"UK","canManage":false,"myRole":"member"}]}"#
    static let visitorAdministratorProfile = #"{"memberID":"0123456789abcdef0123456789abcdef","role":"administrator","displayName":"Ahmed","isVisitor":true,"fullApp":false}"#
    static let visitorGroups = #"{"role":"member","groups":[{"id":"our-sheikh","name":"Our Sheikh","canManage":false,"myRole":"member"}]}"#
    static let visitorProfile = #"{"memberID":"0123456789abcdef0123456789abcdef","role":"member","displayName":"Bilal","isVisitor":true,"fullApp":false}"#
    static let memberGroups = #"{"role":"member","groups":[{"id":"our-sheikh","name":"Our Sheikh","canManage":false,"myRole":"member"},{"id":"uk","name":"UK","canManage":false,"myRole":"member"}]}"#
    static let memberProfile = #"{"memberID":"0123456789abcdef0123456789abcdef","role":"member","displayName":"Bilal"}"#
    static let superAdminGroups = #"{"role":"superadmin","groups":[{"id":"our-sheikh","name":"Our Sheikh","canManage":true,"myRole":"superadmin"}],"signedIn":12}"#
    static let superAdminProfile = #"{"memberID":"0123456789abcdef0123456789abcdef","role":"superadmin","displayName":"Hamid","fullApp":true}"#
}

private final class AdminTestSession: MemberSessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var session: MemberSession?

    init(signedIn: Bool) {
        session = signedIn ? .init(token: "halqah-admin", expiresAt: .distantFuture, memberID: "0123456789abcdef0123456789abcdef") : nil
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

/// Answers the groups list and the profile it is given, signing out and
/// deleting the account with 204, and anything else with 404.
private final class AdminStubProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var groupsBody = #"{"groups":[]}"#
    private static var profileBody = "{}"

    static func serve(groups: String, profile: String) {
        lock.lock(); defer { lock.unlock() }
        groupsBody = groups
        profileBody = profile
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let groups = Self.groupsBody
        let profile = Self.profileBody
        Self.lock.unlock()
        let method = request.httpMethod ?? "GET"
        switch (method, request.url?.path ?? "") {
        case ("GET", "/v1/groups"): respond(200, groups)
        case ("GET", "/v1/members/me"): respond(200, profile)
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
