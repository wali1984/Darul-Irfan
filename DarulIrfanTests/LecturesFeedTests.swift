import Foundation
import XCTest
@testable import DarulIrfan

/// The lectures feed (pw/MEDIA_FEED_CONTRACT.md, section 2): how an answer
/// is read, which of its lectures the seed already holds, where the last
/// whole answer is kept, when a check takes one, and what a merge does to
/// the media list.
final class LecturesFeedTests: XCTestCase {

    private let site = "https://www.naqshbandiaowaisiah.org"
    private var folder: URL!
    private var store: LecturesFeedStore!
    private var database: AppDatabase!
    private var mediaRepository: MediaRepository!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lectures-feed-tests-\(UUID().uuidString)", isDirectory: true)
        store = LecturesFeedStore(fileURL: folder.appendingPathComponent("lectures.json"))
        database = try await AppDatabase.inMemory()
        mediaRepository = MediaRepository(database: database)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        mediaRepository = nil
        database = nil
        store = nil
        folder = nil
    }

    // MARK: - Fixtures

    /// A lecture as the feed sends it: the keys a row of the seed has.
    private func row(
        _ number: Int,
        _ slug: String,
        changing change: (inout [String: Any]) -> Void = { _ in }
    ) -> [String: Any] {
        var row: [String: Any] = [
            "id": "lecture-\(number)-\(slug)",
            "title": "Lecture \(number)",
            "language": "ur",
            "speaker": "By Sheikh-e-Silsila Naqshbandia Owaisiah",
            "date": "2026-10-04T00:00:00Z",
            "mediaType": "audio",
            "sourceUrl": "\(site)/lecture/\(number)/\(slug).html",
            "streamUrl": "\(site)/uploads/\(number)/recording.mp3",
            "downloadUrl": "\(site)/uploads/\(number)/recording.mp3",
            "year": 2026,
            "month": 10,
            "category": "audioLectures",
            "checksum": "0f0f",
            "rightsStatus": "permissionConfirmed"
        ]
        change(&row)
        return row
    }

    private func answer(_ fields: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: fields)
    }

    private func whole(_ revision: Int, _ rows: [Any]) throws -> Data {
        try answer(["revision": revision, "items": rows])
    }

    /// The same lecture as the app holds it.
    private func lecture(_ number: Int, _ slug: String, id: String? = nil, title: String? = nil) -> MediaItem {
        MediaItem(
            id: id ?? "lecture-\(number)-\(slug)",
            title: title ?? "Lecture \(number)",
            language: "ur",
            speaker: "By Sheikh-e-Silsila Naqshbandia Owaisiah",
            date: Date(timeIntervalSince1970: 1_791_072_000),
            durationSeconds: nil,
            mediaType: .audio,
            sourceUrl: "\(site)/lecture/\(number)/\(slug).html",
            streamUrl: "\(site)/uploads/\(number)/recording.mp3",
            downloadUrl: "\(site)/uploads/\(number)/recording.mp3",
            youtubeId: nil,
            year: 2026,
            month: 10,
            category: .audioLectures,
            transcriptUrl: nil,
            rightsStatus: .permissionConfirmed
        )
    }

    private func listed() async throws -> [String: String] {
        let rows = try await database.connection.query("SELECT id, title FROM media_items")
        var titles: [String: String] = [:]
        for row in rows {
            if let id = row.text("id") { titles[id] = row.text("title") ?? "" }
        }
        return titles
    }

    private func merger(seed: [MediaItem], index: CountingIndex? = nil) -> LecturesFeedMerger {
        LecturesFeedMerger(mediaRepository: mediaRepository, database: database, searchIndex: index, seed: { seed })
    }

    // MARK: - Reading an answer

    func testAWholeAnswerIsReadLectureByLecture() throws {
        let video = row(4301, "a-video-lecture") { row in
            row["mediaType"] = "youtube"
            row["category"] = "videoLectures"
            row["youtubeId"] = "abcdefghijk"
            row["streamUrl"] = nil
            row["downloadUrl"] = nil
        }
        let data = try whole(492_345, [
            row(4300, "a-lecture"),
            row(4302, "no-title") { $0["title"] = nil },
            row(4303, "empty-title") { $0["title"] = "   " },
            row(4304, "a-category-this-build-does-not-know") { $0["category"] = "podcasts" },
            row(4305, "nothing-to-play") { $0["streamUrl"] = nil },
            row(4306, "no-day") { $0["date"] = nil },
            row(4307, "a-day-that-cannot-be-read") { $0["date"] = "yesterday" },
            row(4308, "a-kind-this-build-does-not-know") { $0["mediaType"] = "hologram" },
            "not a lecture",
            7,
            video,
            row(4300, "a-lecture")
        ])

        guard case .whole(let document)? = LecturesFeedAnswer.read(data) else {
            return XCTFail("A whole answer must be read")
        }
        XCTAssertEqual(document.revision, 492_345)
        XCTAssertEqual(document.items.map(\.id), ["lecture-4300-a-lecture", "lecture-4301-a-video-lecture"])
        XCTAssertEqual(document.items.first?.date, Date(timeIntervalSince1970: 1_791_072_000))
        XCTAssertEqual(document.items.last?.youtubeId, "abcdefghijk")
        XCTAssertNil(document.items.last?.streamUrl)
    }

    func testUnchangedAndNothingGatheredAreNotWholeAnswers() throws {
        XCTAssertEqual(LecturesFeedAnswer.read(try answer(["revision": 492_345, "unchanged": true])), .unchanged)
        XCTAssertEqual(LecturesFeedAnswer.read(try whole(0, [])), .unchanged, "Before the platform's first reading")
        XCTAssertEqual(
            LecturesFeedAnswer.read(try whole(12, [])),
            .whole(LecturesFeedDocument(revision: 12, items: [])),
            "A list with no lecture in it is still the whole list"
        )
    }

    func testAnAnswerThatCannotBeTakenIsNoAnswer() throws {
        XCTAssertNil(LecturesFeedAnswer.read(Data("not json".utf8)))
        XCTAssertNil(LecturesFeedAnswer.read(Data("[1, 2]".utf8)))
        XCTAssertNil(LecturesFeedAnswer.read(try answer(["items": [row(1, "a")]])), "No revision")
        XCTAssertNil(LecturesFeedAnswer.read(try answer(["revision": "7", "items": []])), "A revision in words")
        XCTAssertNil(LecturesFeedAnswer.read(try answer(["revision": 7.5, "items": []])), "Not a whole number")
        XCTAssertNil(LecturesFeedAnswer.read(try answer(["revision": -1, "items": []])), "Below 0")
        XCTAssertNil(LecturesFeedAnswer.read(try answer(["revision": 9])), "A revision without its list")
        XCTAssertNil(LecturesFeedAnswer.read(try answer(["revision": 9, "items": "none"])), "A list that is no list")
    }

    // MARK: - The lecture's number, and what the seed holds

    func testALectureIsKnownByItsNumberOnTheSite() {
        XCTAssertEqual(LecturesFeed.siteNumber("\(site)/lecture/3725/2026-01-02-dawat-o-tabligh-ke-usool.html"), "3725")
        XCTAssertEqual(LecturesFeed.siteNumber("\(site)/lectures/3725/dawat-o-tabligh-ke-usool.html"), "3725")
        XCTAssertEqual(LecturesFeed.siteNumber("\(site)/lecture/4287"), "4287")
        XCTAssertNil(LecturesFeed.siteNumber("\(site)/lecture/latest/a-page.html"))
        XCTAssertNil(LecturesFeed.siteNumber("\(site)/lecture/37a5/a-page.html"))
        XCTAssertNil(LecturesFeed.siteNumber("\(site)/uploads/3725/02-01-2026.mp3"))
        XCTAssertNil(LecturesFeed.siteNumber("\(site)/tv.html"))
        XCTAssertNil(LecturesFeed.siteNumber(""))
    }

    func testOnlyLecturesTheSeedDoesNotHoldAreAdded() {
        let seed = [
            lecture(3725, "2026-01-02-dawat-o-tabligh-ke-usool", id: "lecture-3725-dawat-o-tabligh-ke-usool"),
            lecture(4287, "aqalmand-log-kon-hain")
        ]
        let renamed = lecture(3725, "2026-01-02-dawat-o-tabligh-ke-usool")
        let sameID = lecture(4287, "aqalmand-log-kon-hain", title: "The site's later wording")
        let new = lecture(4328, "a-new-lecture")
        let other = lecture(4330, "another-new-lecture")

        let added = LecturesFeed.added(by: [other, renamed, sameID, new, other], seed: seed)

        XCTAssertEqual(added.map(\.id), [other.id, new.id], "In the feed's order, each once")
        XCTAssertEqual(LecturesFeed.added(by: [new], seed: []).map(\.id), [new.id])
        XCTAssertTrue(LecturesFeed.added(by: [], seed: seed).isEmpty)
    }

    func testTheFeedIsAskedWithTheRevisionHeld() throws {
        let base = try XCTUnwrap(URL(string: "https://platform.example"))
        let address = try XCTUnwrap(LecturesFeed.address(since: 492_345, baseURL: base))
        XCTAssertEqual(address.absoluteString, "https://platform.example/v1/content/media?since=492345")
    }

    // MARK: - The store

    func testTheStoreKeepsTheLastWholeAnswer() throws {
        XCTAssertEqual(store.held(), .empty, "Nothing is held before the first answer")

        try store.keep(try whole(20, [row(4300, "a-lecture")]))
        XCTAssertEqual(store.held().revision, 20)
        XCTAssertEqual(store.held().items.map(\.id), ["lecture-4300-a-lecture"])

        try store.keep(try whole(21, [row(4300, "a-lecture"), row(4301, "the-next")]))
        XCTAssertEqual(store.held().revision, 21)
        XCTAssertEqual(store.held().items.count, 2)
    }

    // MARK: - A check

    func testACheckSendsTheHeldRevisionMergesThenKeeps() async throws {
        try store.keep(try whole(20, [row(4300, "a-lecture")]))
        let asked = Recorder()
        let next = try whole(21, [row(4300, "a-lecture"), row(4301, "the-next")])
        let held = store!
        let service = LecturesFeedService(
            store: store,
            fetch: { since in
                await asked.note("asked \(since)")
                return next
            },
            merge: { document in
                // The answer is not yet the held copy while it is merged.
                await asked.note("merged \(document.revision), holding \(held.held().revision)")
            },
            changed: { document in await asked.note("changed \(document.revision)") }
        )

        let outcome = await service.check()

        XCTAssertEqual(outcome, .kept)
        let notes = await asked.notes
        XCTAssertEqual(notes, ["asked 20", "merged 21, holding 20", "changed 21"])
        XCTAssertEqual(store.held().revision, 21)
    }

    func testUnchangedAndFailuresKeepWhatIsHeld() async throws {
        try store.keep(try whole(20, [row(4300, "a-lecture")]))
        let merged = Recorder()
        let answers: [Data?] = [
            try answer(["revision": 20, "unchanged": true]),
            try whole(0, []),
            nil,
            Data("not json".utf8)
        ]
        var outcomes: [LecturesFeedOutcome] = []
        for data in answers {
            let service = LecturesFeedService(
                store: store,
                fetch: { _ in data },
                merge: { _ in await merged.note("merged") }
            )
            outcomes.append(await service.check())
        }

        XCTAssertEqual(outcomes, [.unchanged, .unchanged, .failed, .failed])
        let notes = await merged.notes
        XCTAssertTrue(notes.isEmpty, "Nothing is merged without a whole answer")
        XCTAssertEqual(store.held().revision, 20)
    }

    func testAnAnswerThatCouldNotBeMergedIsAskedForAgain() async throws {
        let asked = Recorder()
        let next = try whole(21, [row(4301, "the-next")])
        let service = LecturesFeedService(
            store: store,
            fetch: { since in
                await asked.note("asked \(since)")
                return next
            },
            merge: { _ in
                if await asked.notes.count < 2 { throw CocoaError(.fileWriteUnknown) }
            }
        )

        let first = await service.check()
        XCTAssertEqual(first, .failed)
        XCTAssertEqual(store.held(), .empty, "An answer that was not merged is not the held copy")

        let second = await service.check()
        XCTAssertEqual(second, .kept)
        let notes = await asked.notes
        XCTAssertEqual(notes, ["asked 0", "asked 0"], "The same revision is sent until the answer is taken")
        XCTAssertEqual(store.held().revision, 21)
    }

    // MARK: - Into the media list

    func testFeedLecturesJoinTheSeedsAndLeaveWithTheAnswer() async throws {
        let seed = [lecture(4287, "aqalmand-log-kon-hain"), lecture(4288, "a-seed-lecture")]
        try await mediaRepository.upsertItems(seed)
        let first = lecture(4328, "a-new-lecture")
        let second = lecture(4330, "another-new-lecture")

        let added = try await merger(seed: seed).merge(LecturesFeedDocument(revision: 21, items: [second, first]))
        XCTAssertEqual(added, 2)
        var ids = Set(try await listed().keys)
        XCTAssertEqual(ids, [seed[0].id, seed[1].id, first.id, second.id])

        // The site's wording of a lecture changes: its copy is replaced.
        let reworded = lecture(4328, "a-new-lecture", title: "Its title, put right on the site")
        try await merger(seed: seed).merge(LecturesFeedDocument(revision: 22, items: [second, reworded]))
        let titles = try await listed()
        XCTAssertEqual(titles[first.id], "Its title, put right on the site")
        XCTAssertEqual(titles.count, 4)

        // The answer no longer holds one: it is taken out. The seed's stay.
        try await merger(seed: seed).merge(LecturesFeedDocument(revision: 23, items: [reworded]))
        ids = Set(try await listed().keys)
        XCTAssertEqual(ids, [seed[0].id, seed[1].id, first.id])

        // With no answer held, the list is the seed's again.
        try await merger(seed: seed).merge(.empty)
        ids = Set(try await listed().keys)
        XCTAssertEqual(ids, [seed[0].id, seed[1].id])
    }

    func testALectureTheSeedHoldsStaysAsTheSeedHasIt() async throws {
        let corrected = lecture(4287, "aqalmand-log-kon-hain", title: "The title as corrected by hand")
        let oldAddress = lecture(
            3725, "2026-01-02-dawat-o-tabligh-ke-usool", id: "lecture-3725-dawat-o-tabligh-ke-usool"
        )
        let seed = [corrected, oldAddress]
        try await mediaRepository.upsertItems(seed)

        let sitesWording = lecture(4287, "aqalmand-log-kon-hain", title: "The site's wording")
        let renamedPage = lecture(3725, "2026-01-02-dawat-o-tabligh-ke-usool")
        let added = try await merger(seed: seed).merge(
            LecturesFeedDocument(revision: 21, items: [sitesWording, renamedPage])
        )

        XCTAssertEqual(added, 0)
        let titles = try await listed()
        XCTAssertEqual(titles[corrected.id], "The title as corrected by hand")
        XCTAssertEqual(Set(titles.keys), [corrected.id, oldAddress.id], "A renamed page is not a second lecture")
    }

    func testNothingIsTakenOutAgainstASeedThatCouldNotBeRead() async throws {
        let held = lecture(4328, "a-new-lecture")
        try await mediaRepository.upsertItems([held])

        let added = try await merger(seed: []).merge(LecturesFeedDocument(revision: 21, items: []))

        XCTAssertEqual(added, 0)
        let ids = Set(try await listed().keys)
        XCTAssertEqual(ids, [held.id])
    }

    func testAListeningPositionMovesWhenALaterSeedHoldsTheLecture() async throws {
        // The feed gave the lecture; the reader listened to some of it.
        let fromFeed = lecture(4328, "a-new-lecture")
        let seed = [lecture(4287, "aqalmand-log-kon-hain")]
        try await mediaRepository.upsertItems(seed)
        try await merger(seed: seed).merge(LecturesFeedDocument(revision: 21, items: [fromFeed]))
        let heard = Date(timeIntervalSince1970: 1_800_000_000)
        try await mediaRepository.savePlaybackProgress(
            PlaybackProgress(mediaItemID: fromFeed.id, positionSeconds: 900, durationSeconds: 3_000, updatedAt: heard)
        )

        // The next build's seed holds it, under the id its renamed page gives.
        let inSeed = lecture(4328, "2026-11-08-a-new-lecture")
        let laterSeed = seed + [inSeed]
        try await mediaRepository.upsertItems(laterSeed)
        try await merger(seed: laterSeed).merge(LecturesFeedDocument(revision: 21, items: [fromFeed]))

        let ids = Set(try await listed().keys)
        XCTAssertEqual(ids, [seed[0].id, inSeed.id], "The feed's copy gives way to the seed's")
        let progress = try await mediaRepository.playbackProgress(mediaItemID: inSeed.id)
        XCTAssertEqual(progress?.positionSeconds, 900, "The place in the recording moves to the seed's row")
    }

    func testSearchIsToldWhenAnAnswerIsMerged() async throws {
        let seed = [lecture(4287, "aqalmand-log-kon-hain")]
        try await mediaRepository.upsertItems(seed)
        let index = CountingIndex()

        try await merger(seed: seed, index: index).merge(
            LecturesFeedDocument(revision: 21, items: [lecture(4328, "a-new-lecture")])
        )

        let asked = await index.asked
        XCTAssertEqual(asked, [[.media]])
    }
}

/// Notes in the order they were made.
private actor Recorder {
    private(set) var notes: [String] = []

    func note(_ text: String) {
        notes.append(text)
    }
}

private actor CountingIndex: SearchIndexServicing {
    private(set) var asked: [[SearchDomain]] = []

    func reindex(domains: [SearchDomain]) async throws {
        asked.append(domains)
    }

    func search(_ query: String, domains: [SearchDomain], limit: Int) async throws -> [SearchResult] {
        []
    }
}
