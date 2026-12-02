import Foundation
import XCTest
@testable import DarulIrfan

/// Report and hide (pw/REPORT_BLOCK_CONTRACT.md): the report request the
/// server takes, a retry that sends the same report, the Markaz's Safety
/// reports as the server sends them, and the people a member hid on the
/// stage, kept per member on the phone.
final class CommunityReportTests: XCTestCase {

    // MARK: - The report request

    func testReportBodyCarriesTheContractFields() throws {
        let requestID = try XCTUnwrap(UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF"))
        let body = CommunityReport.payload(requestID: requestID, kind: .stageChat, targetID: "msg-1",
                                           reason: .inappropriate, details: "  Not for the stage.  ")
        XCTAssertEqual(body["requestID"] as? String, "6f9619ff-8b86-d011-b42d-00c04fc964ff")
        XCTAssertEqual(body["targetKind"] as? String, "stage-chat")
        XCTAssertEqual(body["targetID"] as? String, "msg-1")
        XCTAssertEqual(body["reason"] as? String, "inappropriate")
        XCTAssertEqual(body["details"] as? String, "Not for the stage.")
        XCTAssertEqual(body.count, 5)
    }

    func testEmptyDetailsAreLeftOutAndLongDetailsAreCut() {
        let empty = CommunityReport.payload(requestID: UUID(), kind: .post, targetID: "p1", reason: .spam, details: "   \n")
        XCTAssertNil(empty["details"])
        XCTAssertEqual(empty["targetKind"] as? String, "post")
        let none = CommunityReport.payload(requestID: UUID(), kind: .dua, targetID: "d1", reason: .other, details: nil)
        XCTAssertNil(none["details"])
        XCTAssertEqual(none["targetKind"] as? String, "dua")
        XCTAssertEqual(none["reason"] as? String, "other")
        let long = CommunityReport.payload(requestID: UUID(), kind: .post, targetID: "p1", reason: .privacy,
                                           details: String(repeating: "a", count: 2_500))
        XCTAssertEqual((long["details"] as? String)?.count, CommunityReport.detailsLimit)
    }

    func testTheReasonsAreTheServersFive() {
        XCTAssertEqual(CommunityReportReason.allCases.map(\.rawValue),
                       ["harassment", "inappropriate", "privacy", "spam", "other"])
    }

    func testARetryPostsTheSameReportToTheHalqah() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ReportTestProtocol.self]
        let transport = URLSession(configuration: config)
        defer { transport.invalidateAndCancel() }
        ReportTestProtocol.reset()
        let service = MemberGroupService(baseURL: URL(string: "https://report-test.invalid")!,
                                         session: transport, uploads: transport,
                                         savedSession: ReportTestSession(), onSessionInvalidated: {})
        let requestID = UUID()
        do {
            try await service.report(.post, targetID: "post-1", reason: .harassment, details: "Unkind",
                                     requestID: requestID, in: "usa")
            XCTFail("Expected the lost response")
        } catch is URLError { }
        try await service.report(.post, targetID: "post-1", reason: .harassment, details: "Unkind",
                                 requestID: requestID, in: "usa")
        let sent = ReportTestProtocol.requests()
        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(sent.map(\.path), ["/v1/groups/usa/reports", "/v1/groups/usa/reports"])
        XCTAssertEqual(sent.map(\.method), ["POST", "POST"])
        let first = try XCTUnwrap(try JSONSerialization.jsonObject(with: sent[0].body) as? NSDictionary)
        let second = try XCTUnwrap(try JSONSerialization.jsonObject(with: sent[1].body) as? NSDictionary)
        XCTAssertEqual(first, second)
        XCTAssertEqual(second["requestID"] as? String, requestID.uuidString.lowercased())
        XCTAssertEqual(second["targetKind"] as? String, "post")
        XCTAssertEqual(second["details"] as? String, "Unkind")
    }

    // MARK: - Safety reports

    func testModerationListDecodesTheContractAndSkipsUnreadableReports() throws {
        let json = """
        {"reports":[
          {"id":"r1","groupID":"usa","groupName":"North America","reporterName":"Ahmad","targetKind":"stage-chat",
           "targetID":"m1","reason":"harassment","details":"Rude","status":"open","createdAt":"2026-12-01T20:15:00Z",
           "resolvedAt":null,"reviewNote":null,"targetPreview":"Hello","targetUnavailable":false},
          {"id":"r2","groupID":"uk","groupName":"UK","reporterName":null,"targetKind":"post","targetID":"p9",
           "reason":"spam","details":null,"status":"resolved","createdAt":"2026-11-30T10:00:00.000Z",
           "resolvedAt":"2026-12-01T09:00:00Z","reviewNote":"Removed the post.","targetPreview":null,"targetUnavailable":true},
          {"groupID":"usa","reason":"other"}
        ]}
        """
        let list = try JSONDecoder.darulIrfanServer().decode(MarkazModerationList.self, from: Data(json.utf8))
        XCTAssertEqual(list.reports.map(\.id), ["r1", "r2"])
        let open = list.reports[0]
        XCTAssertEqual(open.groupName, "North America")
        XCTAssertEqual(open.reporterName, "Ahmad")
        XCTAssertEqual(open.targetKind, "stage-chat")
        XCTAssertEqual(open.reason, "harassment")
        XCTAssertEqual(open.details, "Rude")
        XCTAssertEqual(open.targetPreview, "Hello")
        XCTAssertFalse(open.targetUnavailable)
        XCTAssertNotNil(open.createdAt)
        XCTAssertNil(open.resolvedAt)
        let closed = list.reports[1]
        XCTAssertNil(closed.reporterName)
        XCTAssertNil(closed.details)
        XCTAssertEqual(closed.status, "resolved")
        XCTAssertEqual(closed.reviewNote, "Removed the post.")
        XCTAssertNil(closed.targetPreview)
        XCTAssertTrue(closed.targetUnavailable)
        XCTAssertNotNil(closed.createdAt)
        XCTAssertNotNil(closed.resolvedAt)
    }

    func testAnEmptyModerationAnswerIsAnEmptyList() throws {
        let list = try JSONDecoder.darulIrfanServer().decode(MarkazModerationList.self, from: Data("{}".utf8))
        XCTAssertTrue(list.reports.isEmpty)
    }

    // MARK: - Hidden people

    func testHiddenPeopleAreKeptPerMemberAndShownAgain() throws {
        let suite = "CommunityReportTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        HiddenStagePeople.hide("author-1", name: "Bilal", memberID: "me", defaults: defaults)
        HiddenStagePeople.hide("author-2", name: "Omar", memberID: "me", defaults: defaults)
        // Never oneself.
        HiddenStagePeople.hide("me", name: "Me", memberID: "me", defaults: defaults)
        XCTAssertEqual(HiddenStagePeople.load(memberID: "me", defaults: defaults).map(\.id), ["author-1", "author-2"])
        XCTAssertEqual(HiddenStagePeople.authorIDs(memberID: "me", defaults: defaults), ["author-1", "author-2"])
        // Another member signed in on the same phone hides no one.
        XCTAssertTrue(HiddenStagePeople.load(memberID: "someone-else", defaults: defaults).isEmpty)
        XCTAssertTrue(HiddenStagePeople.load(memberID: nil, defaults: defaults).isEmpty)

        HiddenStagePeople.rename("author-1", to: "Bilal Ahmad", memberID: "me", defaults: defaults)
        XCTAssertEqual(HiddenStagePeople.load(memberID: "me", defaults: defaults).first?.name, "Bilal Ahmad")

        HiddenStagePeople.showAgain("author-1", memberID: "me", defaults: defaults)
        XCTAssertEqual(HiddenStagePeople.load(memberID: "me", defaults: defaults).map(\.id), ["author-2"])
        HiddenStagePeople.showAgain("author-2", memberID: "me", defaults: defaults)
        XCTAssertTrue(HiddenStagePeople.load(memberID: "me", defaults: defaults).isEmpty)
        XCTAssertNil(defaults.data(forKey: HiddenStagePeople.key(memberID: "me")))
    }
}

private final class ReportTestSession: MemberSessionStore, @unchecked Sendable {
    func load() -> MemberSession? { .init(token: "fixture", expiresAt: .distantFuture, memberID: "fixture") }
    func save(_ value: MemberSession) { }
    func delete() { }
    func deleteIfCurrent(token: String) -> Bool { true }
}

/// Loses the first answer, then answers 201 as the server does.
private final class ReportTestProtocol: URLProtocol {
    struct Sent {
        let method: String
        let path: String
        let body: Data
    }

    private static let lock = NSLock()
    private static var captured: [Sent] = []

    static func reset() {
        lock.lock(); defer { lock.unlock() }
        captured = []
    }

    static func requests() -> [Sent] {
        lock.lock(); defer { lock.unlock() }
        return captured
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                body.append(contentsOf: buffer.prefix(count))
            }
        }
        let sent = Sent(method: request.httpMethod ?? "", path: request.url?.path ?? "", body: body)
        Self.lock.lock()
        Self.captured.append(sent)
        let first = Self.captured.count == 1
        Self.lock.unlock()
        if first {
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 201, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"ok":true,"id":"abc"}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() { }
}
