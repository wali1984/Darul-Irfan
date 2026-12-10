#if DEBUG
import Foundation

/// An admin of the Halqah section signed in on the Admin sign-in page, for the
/// UI tests that stand for one (`--uitesting-halqah-admin`): a test run cannot
/// sign in with Apple. The page, and the Full Halqah section it opens, use
/// this service, whose server answers on the phone: an Administrator of one
/// Halqah, signed in with Apple. Nothing is sent anywhere, and no released
/// build holds it.
enum HalqahAdminFixture {
    static let argument = "--uitesting-halqah-admin"

    /// The service, or nil in a run that did not ask for it. One for the
    /// whole run, so the page and the section it opens share the account.
    static let service: MemberGroupService? = make()

    private static func make() -> MemberGroupService? {
        guard ProcessInfo.processInfo.arguments.contains(argument),
              let server = URL(string: "https://halqah-admin-fixture.invalid") else { return nil }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HalqahAdminFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        return MemberGroupService(
            baseURL: server, session: session, uploads: session,
            savedSession: HalqahAdminFixtureSession(), onSessionInvalidated: {}
        )
    }
}

/// Signed in until the page signs out; nothing is kept.
private final class HalqahAdminFixtureSession: MemberSessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var session: MemberSession? = MemberSession(
        token: "halqah-admin-fixture", expiresAt: .distantFuture, memberID: "0123456789abcdef0123456789abcdef"
    )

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

/// The fixture's server: the groups list and the profile of an Administrator
/// of one Halqah; signing out and deleting the account answer 204, and
/// anything else 404. It never falls through to the network.
private final class HalqahAdminFixtureProtocol: URLProtocol {
    private static let groups = #"{"role":"administrator","groups":[{"id":"our-sheikh","name":"Our Sheikh","canManage":false,"myRole":"member"},{"id":"sample-halqah","name":"Sample Halqah","canManage":true,"myRole":"administrator"}]}"#
    private static let profile = #"{"memberID":"0123456789abcdef0123456789abcdef","role":"administrator","displayName":"Sample admin","isVisitor":false,"fullApp":false}"#

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        switch (request.httpMethod ?? "GET", request.url?.path ?? "") {
        case ("GET", "/v1/groups"): respond(200, Self.groups)
        case ("GET", "/v1/members/me"): respond(200, Self.profile)
        case ("POST", "/v1/members/signout"), ("DELETE", "/v1/members/me"): respond(204, "")
        default: respond(404, "{}")
        }
    }

    override func stopLoading() {}

    private func respond(_ status: Int, _ body: String) {
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
#endif
