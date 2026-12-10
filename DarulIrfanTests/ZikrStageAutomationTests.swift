import AVFoundation
import CoreGraphics
import XCTest
@testable import DarulIrfan

/// The live stage run hands-free from Hazrat ji's voice (owner, 2026-11-04):
/// heard stages are never lost, recognition and the microphone come back by
/// themselves, and a Muraqaba added from the stage joins its buttons at once.
/// Everything here runs without a microphone.
final class ZikrStageAutomationTests: XCTestCase {
    private typealias Request = ZikrStageModel.StageRequest

    // MARK: - Heard stages wait their turn

    func testAStageHeardWhileAnotherIsOnItsWayWaits() {
        let waiting = ZikrStageModel.queue([], adding: Request(stageID: "latifa-1", fromVoice: true))
        XCTAssertEqual(waiting, [Request(stageID: "latifa-1", fromVoice: true)])
    }

    func testANewerVoiceDetectionReplacesAnOlderOneStillWaiting() {
        let waiting = [Request(stageID: "latifa-1", fromVoice: true)]
        let next = ZikrStageModel.queue(waiting, adding: Request(stageID: "latifa-2", fromVoice: true))
        XCTAssertEqual(next, [Request(stageID: "latifa-2", fromVoice: true)])
    }

    func testTapsKeepTheirOrderAndAreNeverReplacedByTheVoice() {
        var waiting = ZikrStageModel.queue([], adding: Request(stageID: "tasbih", fromVoice: false))
        waiting = ZikrStageModel.queue(waiting, adding: Request(stageID: "istighfar", fromVoice: false))
        waiting = ZikrStageModel.queue(waiting, adding: Request(stageID: "shahadah", fromVoice: true))
        XCTAssertEqual(waiting.map(\.stageID), ["tasbih", "istighfar", "shahadah"])
    }

    func testTheSameStageTwiceInARowIsAskedOnce() {
        let waiting = [Request(stageID: "raabta", fromVoice: false)]
        XCTAssertEqual(ZikrStageModel.queue(waiting, adding: Request(stageID: "raabta", fromVoice: false)), waiting)
    }

    // MARK: - Recognition starts again by itself

    func testOnlyTheLiveRecognitionRestartsWhenItEnds() {
        XCTAssertTrue(ZikrVoiceListener.restartsRecognition(endedGeneration: 4, currentGeneration: 4, isListening: true))
        // Replaced on purpose (the 50-second renewal) or stopped by the admin.
        XCTAssertFalse(ZikrVoiceListener.restartsRecognition(endedGeneration: 3, currentGeneration: 4, isListening: true))
        XCTAssertFalse(ZikrVoiceListener.restartsRecognition(endedGeneration: 4, currentGeneration: 4, isListening: false))
    }

    func testRestartsBackOffAfterSilentFailuresUpToHalfAMinute() {
        XCTAssertEqual(ZikrVoiceListener.restartDelay(quietEnds: 0), .milliseconds(500))
        XCTAssertEqual(ZikrVoiceListener.restartDelay(quietEnds: 1), .milliseconds(1_000))
        XCTAssertEqual(ZikrVoiceListener.restartDelay(quietEnds: 3), .milliseconds(4_000))
        XCTAssertEqual(ZikrVoiceListener.restartDelay(quietEnds: 50), .milliseconds(30_000))
    }

    func testTheWatchdogRestartsASilentOrStoppedMicrophone() {
        XCTAssertEqual(ZikrVoiceListener.watchdogAction(engineRunning: false, secondsSinceAudio: 1, secondsSinceBegin: 5, interrupted: false), .restartAudio)
        XCTAssertEqual(ZikrVoiceListener.watchdogAction(engineRunning: true, secondsSinceAudio: 9, secondsSinceBegin: 5, interrupted: false), .restartAudio)
        XCTAssertEqual(ZikrVoiceListener.watchdogAction(engineRunning: true, secondsSinceAudio: 0.1, secondsSinceBegin: 52, interrupted: false), .refreshRecognition)
        XCTAssertEqual(ZikrVoiceListener.watchdogAction(engineRunning: true, secondsSinceAudio: 0.1, secondsSinceBegin: 20, interrupted: false), WatchdogAction.none)
        // A phone call has the microphone: wait for it to end.
        XCTAssertEqual(ZikrVoiceListener.watchdogAction(engineRunning: false, secondsSinceAudio: 30, secondsSinceBegin: 90, interrupted: true), WatchdogAction.none)
    }

    private typealias WatchdogAction = ZikrVoiceListener.WatchdogAction

    // MARK: - Interruptions and route changes

    func testAnInterruptionPausesAndItsEndResumes() {
        let began: [AnyHashable: Any] = [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]
        let ended: [AnyHashable: Any] = [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue]
        XCTAssertEqual(ZikrVoiceListener.interruptionAction(began), .pause)
        XCTAssertEqual(ZikrVoiceListener.interruptionAction(ended), .resume)
        XCTAssertEqual(ZikrVoiceListener.interruptionAction(nil), .ignore)
    }

    func testAHeadsetComingOrGoingRestartsTheMicrophone() {
        func info(_ reason: AVAudioSession.RouteChangeReason) -> [AnyHashable: Any] {
            [AVAudioSessionRouteChangeReasonKey: reason.rawValue]
        }
        XCTAssertTrue(ZikrVoiceListener.recoversAfterRouteChange(info(.newDeviceAvailable)))
        XCTAssertTrue(ZikrVoiceListener.recoversAfterRouteChange(info(.oldDeviceUnavailable)))
        // The listener's own category setting must not restart it in a loop.
        XCTAssertFalse(ZikrVoiceListener.recoversAfterRouteChange(info(.categoryChange)))
        XCTAssertFalse(ZikrVoiceListener.recoversAfterRouteChange(nil))
    }

    // MARK: - What was heard

    func testTheSameCallOutHeardAgainSoonIsNotAnnouncedTwice() {
        let now = Date()
        XCTAssertTrue(ZikrVoiceListener.isRepeat("latifa-1", last: ("latifa-1", now.addingTimeInterval(-30)), now: now))
        XCTAssertFalse(ZikrVoiceListener.isRepeat("latifa-1", last: ("latifa-1", now.addingTimeInterval(-200)), now: now))
        XCTAssertFalse(ZikrVoiceListener.isRepeat("latifa-2", last: ("latifa-1", now.addingTimeInterval(-5)), now: now))
        XCTAssertFalse(ZikrVoiceListener.isRepeat("latifa-1", last: nil, now: now))
    }

    func testTheLiveIndicatorShowsTheLastFewWords() {
        XCTAssertEqual(ZikrVoiceListener.recentWords("اب سب لوگ توجہ کریں پہلا لطیفہ شروع کریں"), "توجہ کریں پہلا لطیفہ شروع کریں")
        XCTAssertEqual(ZikrVoiceListener.recentWords("  رابطہ  "), "رابطہ")
        XCTAssertEqual(ZikrVoiceListener.recentWords(""), "")
    }

    // MARK: - Adding a Muraqaba from the stage

    func testAMuraqabaAddedFromTheStageJoinsTheStagesAtOnce() {
        let stages = HalqaZikrStages(canBroadcast: true, stages: [
            HalqaZikrStage(id: "latifa-1", title: "Latifa 1", titleUr: nil, isCustom: false)
        ], recitations: [], presets: [])
        let added = HalqaZikrStage(id: "custom-abc", title: "Muraqaba Fana", titleUr: "مراقبہ فنا", isCustom: true)
        let after = ZikrStageModel.catalogue(stages, adding: added)
        XCTAssertEqual(after.stages.map(\.id), ["latifa-1", "custom-abc"])
        XCTAssertTrue(after.canBroadcast)
        // Already there (the server's list came back with it): not twice.
        XCTAssertEqual(ZikrStageModel.catalogue(after, adding: added).stages.count, 2)
    }

    // MARK: - Latifa 7 is a circle around the whole body

    func testLatifaSevenEnclosesTheWholeBodyAndPointsOneToSix() {
        let center = MethodLatifaDiagram.circleCenter
        let radius = MethodLatifaDiagram.circleRadius
        let insideBody = MethodLatifaDiagram.bodyPositions + MethodLatifaDiagram.bodyExtremes
        for point in insideBody {
            let mapped = MethodLatifaDiagram.onPicture(point)
            XCTAssertLessThan(hypot(mapped.x - center.x, mapped.y - center.y), radius, "\(point) must sit inside Latifa 7")
        }
        // The circle, and 7's number on its top edge, fit the picture.
        XCTAssertGreaterThanOrEqual(center.y - radius, 0.06)
        XCTAssertLessThanOrEqual(center.y + radius, 1)
        XCTAssertEqual(MethodLatifaDiagram.bodyPositions.count, 6)
    }

    func testLatifaOneToSixKeepTheirPlacesOnTheBody() {
        let expected: [CGPoint] = [CGPoint(x: 0.70, y: 0.77), CGPoint(x: 0.30, y: 0.77), CGPoint(x: 0.70, y: 0.53),
                                   CGPoint(x: 0.30, y: 0.53), CGPoint(x: 0.50, y: 0.65), CGPoint(x: 0.50, y: 0.24)]
        XCTAssertEqual(MethodLatifaDiagram.bodyPositions, expected)
    }

    // MARK: - Every Halqah has its stage (owner, 2026-11-04)

    func testOnlyOurSheikhsStageShowsHazratJisPhotograph() {
        let standard = URL(string: "https://i.ytimg.com/vi/abc/hqdefault.jpg")!
        let full = URL(string: "https://i.ytimg.com/vi/abc/maxresdefault.jpg")!
        XCTAssertEqual(HalqahStage.portraitURLs(groupID: "our-sheikh", pictureURL: standard, pictureHDURL: full), [full, standard])
        XCTAssertEqual(HalqahStage.portraitURLs(groupID: "our-sheikh", pictureURL: standard, pictureHDURL: nil), [standard])
        // Another Halqah shows the logo, even should the server send a picture.
        XCTAssertEqual(HalqahStage.portraitURLs(groupID: "usa", pictureURL: standard, pictureHDURL: full), [])
    }

    func testAPushNudgesOnlyTheStageOfItsOwnHalqah() {
        XCTAssertEqual(HalqahStage.groupID(fromPath: "groups/our-sheikh"), "our-sheikh")
        XCTAssertEqual(HalqahStage.groupID(fromPath: "/groups/usa"), "usa")
        XCTAssertEqual(HalqahStage.groupID(fromPath: "darulirfan://groups/uk-london?stage=1"), "uk-london")
        XCTAssertEqual(HalqahStage.groupID(fromPath: "groups/usa/"), "usa")
        XCTAssertNil(HalqahStage.groupID(fromPath: "live/official-live"))
        XCTAssertNil(HalqahStage.groupID(fromPath: "groups/"))
        XCTAssertNil(HalqahStage.groupID(fromPath: nil))
    }

    // MARK: - Our Sheikh's stage has no chat (owner, 2026-12-10)

    private func message(_ id: String, _ sequence: Int64) -> HalqaStageMessage {
        HalqaStageMessage(sequence: sequence, id: id, authorID: "author-\(sequence)", authorName: "Member", city: nil,
                          presetID: "ameen", text: "Ameen", textUr: nil,
                          createdAt: Date(timeIntervalSince1970: TimeInterval(sequence)))
    }

    func testOnlyOurSheikhsStageHasNoChat() {
        XCTAssertFalse(HalqahStage.hasChat(HalqahStage.ourSheikhID))
        XCTAssertTrue(HalqahStage.hasChat("usa"))
        XCTAssertTrue(HalqahStage.hasChat("uk-london"))
    }

    func testOurSheikhsStageKeepsNoneOfTheMessagesTheServerStillSends() {
        let sent = [message("m-1", 1), message("m-2", 2)]
        XCTAssertTrue(ZikrStageModel.stageMessages([], adding: sent, hidden: [], hasChat: false).isEmpty)
        XCTAssertTrue(ZikrStageModel.stageMessages(sent, adding: [message("m-3", 3)], hidden: [], hasChat: false).isEmpty)
    }

    func testEveryOtherHalqahsStageKeepsItsChat() {
        let shown = [message("m-1", 1), message("m-2", 2)]
        // A message already shown is not added twice; one an admin removed leaves.
        let after = ZikrStageModel.stageMessages(shown, adding: [message("m-2", 2), message("m-3", 3)],
                                                 hidden: ["m-1"], hasChat: true)
        XCTAssertEqual(after.map(\.id), ["m-2", "m-3"])
        // The last 150 only.
        let many = (1...160).map { message("m-\($0)", Int64($0)) }
        let kept = ZikrStageModel.stageMessages([], adding: many, hidden: [], hasChat: true)
        XCTAssertEqual(kept.count, 150)
        XCTAssertEqual(kept.first?.id, "m-11")
    }

    /// The stage itself on Our Sheikh's: it keeps none of the messages the
    /// platform still sends for older builds and sends none, and its chat
    /// cursor still moves on, so each poll brings only what is new.
    @MainActor
    func testOurSheikhsStageShowsNoMessageAndSendsNone() async {
        let transport = stageTransport()
        defer { transport.invalidateAndCancel() }
        StageChatTestProtocol.reset()
        let model = ZikrStageModel(groupID: HalqahStage.ourSheikhID, service: stageService(transport))
        XCTAssertFalse(model.hasChat)

        await model.poll()
        XCTAssertTrue(model.loaded, "The stage's answer must be read, or nothing here is proved")
        XCTAssertTrue(model.messages.isEmpty)
        XCTAssertTrue(model.shownMessages.isEmpty)
        let preset = await model.send(presetID: "ameen")
        let written = await model.send(text: "Assalamu alaikum")
        XCTAssertFalse(preset)
        XCTAssertFalse(written)
        await model.poll()
        XCTAssertTrue(model.messages.isEmpty)

        let seen = StageChatTestProtocol.requests()
        XCTAssertEqual(seen.map(\.method), ["GET", "GET"], "Nothing is sent to Our Sheikh's chat")
        // A member who cannot lead needs no stages list (it only fed the
        // ready-made messages and the leaders' buttons).
        XCTAssertEqual(seen.map(\.path), ["/v1/groups/our-sheikh/stage", "/v1/groups/our-sheikh/stage"])
        // Without the cursor every poll would bring the last hundred messages again.
        XCTAssertEqual(seen.last?.query["chat"], "1")
    }

    /// The same answer on another Halqah's stage: its chat keeps the message
    /// and sends a ready-made one, as before.
    @MainActor
    func testAnotherHalqahsStageStillShowsAndSendsItsChat() async {
        let transport = stageTransport()
        defer { transport.invalidateAndCancel() }
        StageChatTestProtocol.reset()
        let model = ZikrStageModel(groupID: "usa", service: stageService(transport))
        XCTAssertTrue(model.hasChat)

        await model.poll()
        XCTAssertTrue(model.loaded)
        XCTAssertEqual(model.messages.map(\.id), ["m-1"])
        let sent = await model.send(presetID: "ameen")
        XCTAssertTrue(sent)
        XCTAssertEqual(model.messages.map(\.id), ["m-1", "m-2"])
        let last = StageChatTestProtocol.requests().last
        XCTAssertEqual(last?.method, "POST")
        XCTAssertEqual(last?.path, "/v1/groups/usa/stage-chat")
    }

    private func stageTransport() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StageChatTestProtocol.self]
        return URLSession(configuration: config)
    }

    private func stageService(_ transport: URLSession) -> MemberGroupService {
        let store = StageChatTestSession()
        store.save(.init(token: "token", expiresAt: .distantFuture, memberID: "stage-chat-test-member"))
        return MemberGroupService(baseURL: URL(string: "https://api.stage-chat-test.invalid")!, session: transport,
                                  savedSession: store, onSessionInvalidated: {})
    }
}

private final class StageChatTestSession: MemberSessionStore, @unchecked Sendable {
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

/// The platform of these tests: a stage with no live Zikr whose answer
/// carries one member's ready-made message (as the platform still sends Our
/// Sheikh's for older builds), and every request it saw.
private final class StageChatTestProtocol: URLProtocol {
    struct Seen { let method: String; let path: String; let query: [String: String] }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var seen: [Seen] = []

    static func reset() { lock.lock(); defer { lock.unlock() }; seen = [] }
    static func requests() -> [Seen] { lock.lock(); defer { lock.unlock() }; return seen }

    private static func message(_ id: String, _ sequence: Int) -> String {
        #"{"sequence":\#(sequence),"id":"\#(id)","authorID":"another-member","authorName":"Member","#
            + #""presetID":"ameen","text":"Ameen","createdAt":"2026-12-10T20:00:00.000Z"}"#
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host?.hasSuffix(".stage-chat-test.invalid") == true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let method = request.httpMethod ?? "GET"
        let path = request.url?.path ?? ""
        var query: [String: String] = [:]
        let items = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        for item in items { query[item.name] = item.value ?? "" }
        Self.lock.lock()
        Self.seen.append(Seen(method: method, path: path, query: query))
        Self.lock.unlock()
        var status = 404
        var body = #"{"error":"Not found"}"#
        if method == "POST", path.hasSuffix("/stage-chat") {
            status = 201
            body = #"{"message":"# + Self.message("m-2", 2) + "}"
        } else if method == "GET", path.hasSuffix("/zikr-stages") {
            status = 200
            body = #"{"canBroadcast":false,"stages":[]}"#
        } else if method == "GET", path.hasSuffix("/stage") {
            status = 200
            body = #"{"live":null,"canLead":false,"canModerate":false,"cues":[],"nextCue":0,"messages":["#
                + Self.message("m-1", 1) + #"],"nextChat":1,"hidden":[]}"#
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { }
}
