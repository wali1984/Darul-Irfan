import XCTest
@testable import DarulIrfan

@MainActor
final class TodayMediaStateTests: XCTestCase {
    private func item(_ id: String) throws -> DailyMediaItem {
        try JSONDecoder().decode(DailyMediaItem.self, from: Data("{\"id\":\"\(id)\",\"slot\":\"ayah\"}".utf8))
    }

    func testSameDayFailureRetainsPicturesAndEmptySuccessClearsThem() async throws {
        let state = TodayMediaState()
        let picture = try item("published")
        await state.load(day: "today") { _ in [picture] }
        await state.load(day: "today") { _ in throw URLError(.notConnectedToInternet) }
        XCTAssertEqual(state.items.map(\.id), ["published"])
        XCTAssertTrue(state.failed)
        XCTAssertFalse(state.loading)
        await state.load(day: "today") { _ in [] }
        XCTAssertTrue(state.items.isEmpty)
        XCTAssertFalse(state.failed)
    }

    func testRolloverDoesNotShowYesterdaysPicturesOnFailure() async throws {
        let state = TodayMediaState()
        let picture = try item("old")
        await state.load(day: "yesterday") { _ in [picture] }
        await state.load(day: "today") { _ in throw URLError(.notConnectedToInternet) }
        XCTAssertTrue(state.items.isEmpty)
        XCTAssertTrue(state.failed)
    }

    func testLateOlderRequestCannotOverwriteNewDay() async throws {
        let state = TodayMediaState()
        let old = try item("old")
        let new = try item("new")
        await state.load(day: "yesterday") { _ in
            await state.load(day: "today") { _ in [new] }
            return [old]
        }
        XCTAssertEqual(state.items.map(\.id), ["new"])
        XCTAssertFalse(state.failed)
        XCTAssertFalse(state.loading)
    }

    func testCancellationKeepsSnapshotWithoutFailure() async throws {
        let state = TodayMediaState()
        let picture = try item("kept")
        await state.load(day: "today") { _ in [picture] }
        await state.load(day: "today") { _ in throw CancellationError() }
        XCTAssertEqual(state.items.map(\.id), ["kept"])
        XCTAssertFalse(state.failed)
        XCTAssertFalse(state.loading)
    }

    private func decoded(_ json: String) throws -> DailyMediaItem {
        try JSONDecoder().decode(DailyMediaItem.self, from: Data(json.utf8))
    }

    /// The same rule as Android and the desktop: a card takes a picture; the
    /// saying's card also takes words alone, which are the day's saying.
    func testCardsTakePicturesAndTheSayingCardAlsoWordsAlone() throws {
        let items = try [
            decoded(#"{"id":"ayah-words","slot":"ayah","caption":"Words alone"}"#),
            decoded(#"{"id":"ayah-picture","slot":"ayah","imageURL":"https://pictures.example/ayah.png"}"#),
            decoded(#"{"id":"hadith-words","slot":"hadith","caption":"Words alone"}"#),
            decoded(#"{"id":"saying-blank","slot":"aqwal","caption":"   "}"#),
            decoded(#"{"id":"saying-words","slot":"aqwal","caption":"  The day's words  "}"#),
            decoded(#"{"id":"saying-picture","slot":"aqwal","imageURL":"https://pictures.example/saying.png"}"#),
        ]
        XCTAssertEqual(DailyMediaItem.cardItem(items, for: .ayah)?.id, "ayah-picture")
        XCTAssertNil(DailyMediaItem.cardItem(items, for: .hadith))
        let saying = DailyMediaItem.cardItem(items, for: .aqwal)
        XCTAssertEqual(saying?.id, "saying-words")
        XCTAssertEqual(saying?.words, "The day's words")
        XCTAssertNil(saying?.imageURL)
        XCTAssertEqual(DailyMediaItem.cardItem(Array(items.suffix(1)), for: .aqwal)?.id, "saying-picture")
        XCTAssertNil(DailyMediaItem.cardItem([], for: .aqwal))
    }
}
