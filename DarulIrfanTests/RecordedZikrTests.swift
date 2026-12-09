import Foundation
import XCTest
@testable import DarulIrfan

/// The recorded Zikr is for the Silsila's admins (owner, 2026-12-08: "for
/// Zikr recordings this is only accessible to admins. general public shouldnt
/// have access to recorded zikr Youtube (both in Zikr page and Discover"):
/// the full app lists the channel's recordings of the daily online Zikr as it
/// always has, and Phase 1 leaves them out of every list and opens no link to
/// one. Android RecordedZikrTest.
@MainActor
final class RecordedZikrTests: XCTestCase {

    private static let recordingTitle = "Online Zikr with Sheikhul Mukarram Hazrat Ameer Abdul Qadeer Awan MZA"

    private static func recording(_ id: String) -> OfficialFeedItem {
        item(id, .youtube, recordingTitle, video: "v-" + id)
    }

    private static func bayan(_ id: String) -> OfficialFeedItem {
        item(id, .youtube, "Deen ki Tableegh | Surah Al Imran Ayat 186-188", video: "v-" + id)
    }

    private static func item(
        _ id: String, _ source: OfficialFeedSource, _ title: String, video: String? = nil
    ) -> OfficialFeedItem {
        OfficialFeedItem(
            id: id, source: source, kind: source == .youtube ? .video : .post, title: title, body: nil,
            sourceURL: URL(string: "https://example.org/" + id)!, imageURL: nil,
            videoID: video, publishedAt: .distantPast, isFeatured: false
        )
    }

    // MARK: - The rule

    /// A recording is a video with the title the channel gives the daily
    /// Zikr, in any capitals. A post that only names the online Zikr is not.
    func testARecordingIsAVideoOfTheDailyOnlineZikr() {
        XCTAssertTrue(PhaseOneRoutes.isRecordedZikr(Self.recording("a")))
        XCTAssertTrue(PhaseOneRoutes.isRecordedZikr(Self.item("b", .youtube, "ONLINE ZIKR 8 December", video: "v-b")))
        XCTAssertFalse(PhaseOneRoutes.isRecordedZikr(Self.bayan("c")))
        XCTAssertFalse(PhaseOneRoutes.isRecordedZikr(Self.item("d", .website, "Online Zikr timings")))
        XCTAssertFalse(PhaseOneRoutes.isRecordedZikr(Self.item("e", .facebook, "Mahana Ijtima")))
    }

    /// Phase 1 lists everything but the recordings, in the feed's order;
    /// the full app lists everything.
    func testPhaseOneLeavesTheRecordingsOutOfAList() {
        let items = [
            Self.recording("r1"), Self.bayan("b1"), Self.item("post", .facebook, "Mahana Ijtima"),
            Self.recording("r2"), Self.item("article", .website, "Online Zikr timings"),
        ]
        XCTAssertEqual(PhaseOneRoutes.updates(items, fullApp: false).map(\.id), ["b1", "post", "article"])
        XCTAssertEqual(PhaseOneRoutes.updates(items, fullApp: true).map(\.id), ["r1", "b1", "post", "r2", "article"])
        XCTAssertTrue(PhaseOneRoutes.updates([Self.recording("r1")], fullApp: false).isEmpty)
    }

    // MARK: - Discover's updates

    /// The channel uploads the daily Zikr every day, so a page can be
    /// nothing but recordings. Phase 1 reads on, a few pages at most, until
    /// there is something to list; the recordings are in no list.
    func testPhaseOneReadsOnPastPagesOfRecordings() async {
        let feed = PagedFeed(pages: [
            [Self.recording("r1"), Self.recording("r2")],
            [Self.recording("r3"), Self.bayan("b1")],
            [Self.recording("r4"), Self.bayan("b2")],
            [Self.bayan("b3")],
            [Self.bayan("b4")],
        ])
        let model = OfficialPlatformViewModel(feedService: feed, liveService: feed, fullApp: false)
        await model.load()

        // The first page and three more: no further.
        XCTAssertEqual(model.feedItems.map(\.id), ["b1", "b2", "b3"])
        XCTAssertEqual(model.nextCursor, "4")
        let asked = await feed.asked
        XCTAssertEqual(asked, [nil, "1", "2", "3"])

        await model.loadMore()
        XCTAssertEqual(model.feedItems.map(\.id), ["b1", "b2", "b3", "b4"])
        XCTAssertNil(model.nextCursor)
    }

    /// A page of recordings alone adds nothing to a Phase 1 list, so "more"
    /// reads on until something is listed.
    func testMoreReadsOnPastAPageOfRecordingsInPhaseOne() async {
        let feed = PagedFeed(pages: [
            (1...8).map { Self.bayan("b\($0)") },
            [Self.recording("r1")],
            [Self.recording("r2")],
            [Self.bayan("b9")],
        ])
        let model = OfficialPlatformViewModel(feedService: feed, liveService: feed, fullApp: false)
        await model.load()
        XCTAssertEqual(model.feedItems.count, 8)
        XCTAssertEqual(model.nextCursor, "1", "A page with nothing left out is read by itself")

        await model.loadMore()
        XCTAssertEqual(model.feedItems.last?.id, "b9")
        XCTAssertNil(model.nextCursor)
    }

    /// The full app reads one page at a time, as it always has, and lists
    /// the recordings.
    func testTheFullAppListsTheRecordingsAndReadsOnePage() async {
        let feed = PagedFeed(pages: [
            [Self.recording("r1"), Self.recording("r2")],
            [Self.recording("r3"), Self.bayan("b1")],
        ])
        let model = OfficialPlatformViewModel(feedService: feed, liveService: feed, fullApp: true)
        await model.load()
        XCTAssertEqual(model.feedItems.map(\.id), ["r1", "r2"])
        XCTAssertEqual(model.nextCursor, "1")
        let asked = await feed.asked
        XCTAssertEqual(asked, [nil])
    }

    /// A link to a recording opens nothing in Phase 1, exactly as a link to
    /// an update that is gone; the full app opens it.
    func testALinkToARecordingOpensOnlyInTheFullApp() async throws {
        // A recording among the updates already read.
        let read = OfficialPlatformViewModel(
            feedService: PagedFeed(pages: [[Self.bayan("b1"), Self.recording("r1")]]),
            liveService: PagedFeed(pages: []), fullApp: false
        )
        await read.load()
        let listed = try await read.findLinkedUpdate(id: "b1")
        XCTAssertEqual(listed?.id, "b1")
        let unlisted = try await read.findLinkedUpdate(id: "r1")
        XCTAssertNil(unlisted, "Read already, and not listed")

        // A recording on a page not read yet: the feed is looked through for it.
        let pages = [[Self.bayan("b1")], [Self.recording("r2"), Self.bayan("b2")]]
        let phaseOne = OfficialPlatformViewModel(
            feedService: PagedFeed(pages: pages), liveService: PagedFeed(pages: []), fullApp: false
        )
        await phaseOne.load()
        XCTAssertEqual(phaseOne.feedItems.map(\.id), ["b1"])
        let further = try await phaseOne.findLinkedUpdate(id: "r2")
        XCTAssertNil(further, "On a later page, and not listed")
        let bayan = try await phaseOne.findLinkedUpdate(id: "b2")
        XCTAssertEqual(bayan?.id, "b2")
        XCTAssertEqual(phaseOne.feedItems.map(\.id), ["b1"], "Looking for a link leaves the list as it was")

        let fullApp = OfficialPlatformViewModel(
            feedService: PagedFeed(pages: pages), liveService: PagedFeed(pages: []), fullApp: true
        )
        await fullApp.load()
        let recording = try await fullApp.findLinkedUpdate(id: "r2")
        XCTAssertEqual(recording?.id, "r2")
    }

    // MARK: - The Zikr page's list in the full app

    /// Since 8 December the public feed leaves the recordings out (platform
    /// e8436aee): the full app reads the member's own list, signed in, at
    /// `GET /v1/members/recorded-zikr`, in the feed's shape.
    func testTheRecordingsAreReadFromTheMembersOwnList() async throws {
        let store = RecordedTestSession()
        store.save(.init(token: "token", expiresAt: .distantFuture, memberID: "chosen"))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RecordedTestProtocol.self]
        let transport = URLSession(configuration: config)
        defer { transport.invalidateAndCancel() }
        let service = MemberGroupService(baseURL: URL(string: "https://api.recorded-test.invalid")!, session: transport,
                                         savedSession: store, onSessionInvalidated: {})
        RecordedTestProtocol.answer(200, #"""
        {"items":[
          {"id":"youtube:r2","source":"youtube","kind":"video","title":"Online Zikr with Sheikh-ul-Mukarram",
           "sourceURL":"https://www.youtube.com/watch?v=r2","imageURL":"https://i.ytimg.com/vi/r2/hqdefault.jpg",
           "videoID":"r2","publishedAt":"2026-12-08T22:00:00.000Z","isFeatured":false},
          {"id":"youtube:r1","source":"youtube","kind":"video","title":"ONLINE ZIKR with Sheikhul Mukarram",
           "sourceURL":"https://www.youtube.com/watch?v=r1","videoID":"r1","publishedAt":"2026-12-07T22:00:00Z","isFeatured":false}
        ]}
        """#)

        let items = try await service.recordedZikr()
        XCTAssertEqual(items.map(\.id), ["youtube:r2", "youtube:r1"])
        XCTAssertEqual(items.first?.videoID, "r2")
        XCTAssertEqual(items.first?.imageURL?.absoluteString, "https://i.ytimg.com/vi/r2/hqdefault.jpg")
        let seen = RecordedTestProtocol.requests()
        XCTAssertEqual(seen.map(\.path), ["/v1/members/recorded-zikr"])
        XCTAssertEqual(seen.first?.authorization, "Bearer token")

        // Anyone the server does not offer the full app is refused, and the
        // phone stays signed in.
        RecordedTestProtocol.answer(403, #"{"error":"Recordings are for the app's admins"}"#)
        do {
            _ = try await service.recordedZikr()
            XCTFail("A refusal is not a list")
        } catch {}
        XCTAssertNotNil(store.load())
    }

    /// The card lists the daily Zikr's recordings alone, newest first, ten
    /// at most, whatever order they come in.
    func testTheCardListsTheNewestTenRecordings() {
        var items = (1...12).map { number -> OfficialFeedItem in
            var item = Self.recording("r\(number)")
            item.publishedAt = Date(timeIntervalSince1970: TimeInterval(number) * 86_400)
            return item
        }
        items.append(Self.bayan("b1"))
        items.shuffle()
        XCTAssertEqual(ZikrHomeViewModel.listed(items).map(\.id), (3...12).reversed().map { "r\($0)" })
        XCTAssertTrue(ZikrHomeViewModel.listed([Self.bayan("b2")]).isEmpty)
    }
}

private final class RecordedTestSession: MemberSessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value: MemberSession?
    func load() -> MemberSession? { lock.lock(); defer { lock.unlock() }; return value }
    func save(_ session: MemberSession) { lock.lock(); defer { lock.unlock() }; value = session }
    func delete() { lock.lock(); defer { lock.unlock() }; value = nil }
    func deleteIfCurrent(token: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard value == nil || value?.token == token else { return false }
        value = nil
        return true
    }
}

/// The platform of these tests: one answer for every request, and what it saw.
private final class RecordedTestProtocol: URLProtocol {
    struct Seen { let path: String; let authorization: String? }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var seen: [Seen] = []
    nonisolated(unsafe) private static var status = 200
    nonisolated(unsafe) private static var body = Data()

    static func answer(_ code: Int, _ text: String) {
        lock.lock(); defer { lock.unlock() }
        seen = []; status = code; body = Data(text.utf8)
    }
    static func requests() -> [Seen] { lock.lock(); defer { lock.unlock() }; return seen }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host?.hasSuffix(".recorded-test.invalid") == true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock()
        Self.seen.append(Seen(path: request.url?.path ?? "", authorization: request.value(forHTTPHeaderField: "authorization")))
        let code = Self.status, data = Self.body
        Self.lock.unlock()
        let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// A feed of the tests' own, a page at a time: the cursor after page `n` is
/// "n+1", and the last page has none.
private actor PagedFeed: OfficialFeedServicing, LiveBroadcastServicing {
    private let pages: [[OfficialFeedItem]]
    /// The cursors asked for, in order (nil is the first page).
    private(set) var asked: [String?] = []

    init(pages: [[OfficialFeedItem]]) {
        self.pages = pages
    }

    func bootstrap(forceRefresh: Bool) async -> AppBootstrap { .offline }
    func currentLiveBroadcast(forceRefresh: Bool) async -> LiveBroadcast { .offline }

    func feed(after cursor: String?, forceRefresh: Bool) async throws -> OfficialFeedPage {
        asked.append(cursor)
        let index = cursor.flatMap { Int($0) } ?? 0
        guard pages.indices.contains(index) else { return OfficialFeedPage(items: [], nextCursor: nil) }
        let next = index + 1 < pages.count ? String(index + 1) : nil
        return OfficialFeedPage(items: pages[index], nextCursor: next)
    }
}
