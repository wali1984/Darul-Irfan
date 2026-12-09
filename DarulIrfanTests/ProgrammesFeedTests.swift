import Foundation
import XCTest
@testable import DarulIrfan

/// The programmes feed (pw/PROGRAMMES_FEED_CONTRACT.md, section 2): how an
/// answer is read, which of its programmes the seed already holds, what the
/// regular programmes are given, where the last whole answer is kept, when a
/// check takes one, and what a merge does to the programmes list.
final class ProgrammesFeedTests: XCTestCase {

    private let site = "https://www.naqshbandiaowaisiah.org"
    private let monthlyLine = "Monthly Ijtema starts from Asr Prayer on First Saturday of every month"
    private var folder: URL!
    private var store: ProgrammesFeedStore!
    private var database: AppDatabase!
    private var eventsRepository: EventsRepository!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("programmes-feed-tests-\(UUID().uuidString)", isDirectory: true)
        store = ProgrammesFeedStore(fileURL: folder.appendingPathComponent("programmes.json"))
        database = try await AppDatabase.inMemory()
        eventsRepository = EventsRepository(database: database)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        eventsRepository = nil
        database = nil
        store = nil
        folder = nil
    }

    // MARK: - Fixtures

    /// A dated programme as the feed sends it: the keys a row of the seed has.
    private func row(
        _ section: String,
        _ number: Int,
        _ name: String,
        changing change: (inout [String: Any]) -> Void = { _ in }
    ) -> [String: Any] {
        var row: [String: Any] = [
            "id": "\(section)-\(number)-\(name)",
            "kind": section == "seminar" ? "other" : "monthlyIjtema",
            "title": "Programme \(number)",
            "titleUrdu": "پروگرام \(number)",
            "startDate": "2026-11-07T00:00:00Z",
            "datesAreApproximate": false,
            "venue": "Munara, Chakwal, Pakistan",
            "sourceUrl": "\(site)/\(section)/\(number)/\(name).html"
        ]
        change(&row)
        return row
    }

    private func answer(_ fields: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: fields)
    }

    private func whole(_ revision: Int, _ rows: [Any], standing: [Any] = []) throws -> Data {
        try answer(["revision": revision, "standing": standing, "items": rows])
    }

    /// The same programme as the app holds it.
    private func programme(
        _ section: String,
        _ number: Int,
        _ name: String,
        id: String? = nil,
        title: String? = nil
    ) -> CommunityEvent {
        CommunityEvent(
            id: id ?? "\(section)-\(number)-\(name)",
            kind: section == "seminar" ? .other : .monthlyIjtema,
            title: title ?? "Programme \(number)",
            titleUrdu: "پروگرام \(number)",
            details: nil,
            startDate: Date(timeIntervalSince1970: 1_794_009_600),
            endDate: nil,
            datesAreApproximate: false,
            venue: "Munara, Chakwal, Pakistan",
            sourceUrl: "\(site)/\(section)/\(number)/\(name).html",
            updatedAt: nil
        )
    }

    /// A regular programme as the seed holds it: no date, the seed's words.
    private func regular(_ id: String, _ title: String, kind: EventKind, details: String) -> CommunityEvent {
        CommunityEvent(
            id: id,
            kind: kind,
            title: title,
            titleUrdu: nil,
            details: details,
            startDate: nil,
            endDate: nil,
            datesAreApproximate: true,
            venue: "Dar-ul-Irfan, Munara, District Chakwal",
            sourceUrl: "\(site)/",
            updatedAt: nil
        )
    }

    private var monthly: CommunityEvent {
        regular("event-monthly-ijtema", "Monthly Ijtema", kind: .monthlyIjtema, details: "The seed's words for the month.")
    }

    private var salana: CommunityEvent {
        regular("event-salana-ijtema", "Salana Ijtema", kind: .salanaIjtema, details: "The seed's words for the year.")
    }

    private func listed() async throws -> [String: CommunityEvent] {
        var events: [String: CommunityEvent] = [:]
        for event in try await eventsRepository.events() { events[event.id] = event }
        return events
    }

    private func merger(seed: [CommunityEvent], index: CountingIndex? = nil) -> ProgrammesFeedMerger {
        ProgrammesFeedMerger(eventsRepository: eventsRepository, searchIndex: index, seed: { seed })
    }

    private func document(
        _ revision: Int,
        _ items: [CommunityEvent],
        standing: [ProgrammeStanding] = []
    ) -> ProgrammesFeedDocument {
        ProgrammesFeedDocument(revision: revision, standing: standing, items: items)
    }

    // MARK: - Reading an answer

    func testAWholeAnswerIsReadProgrammeByProgramme() throws {
        let data = try whole(493_110, [
            row("announcement", 4325, "2026-11-07-mahana-ijtima"),
            row("seminar", 4319, "2026-10-04-a-seminar") { $0["startDate"] = "2026-10-04T00:00:00Z" },
            row("seminar", 4400, "no-title") { $0["title"] = nil },
            row("seminar", 4401, "empty-title") { $0["title"] = "   " },
            row("seminar", 4402, "no-day") { $0["startDate"] = nil },
            row("seminar", 4403, "a-day-that-cannot-be-read") { $0["startDate"] = "next month" },
            row("seminar", 4404, "no-id") { $0["id"] = nil },
            row("announcement", 4405, "a-kind-this-build-does-not-know") { $0["kind"] = "retreat" },
            row("seminar", 4406, "the-fewest-keys") { row in
                row["kind"] = nil
                row["titleUrdu"] = nil
                row["venue"] = nil
                row["sourceUrl"] = nil
                row["datesAreApproximate"] = nil
            },
            "not a programme",
            7,
            row("announcement", 4325, "2026-11-07-mahana-ijtima")
        ])

        guard case .whole(let document)? = ProgrammesFeedAnswer.read(data) else {
            return XCTFail("A whole answer must be read")
        }
        XCTAssertEqual(document.revision, 493_110)
        XCTAssertEqual(document.items.map(\.id), [
            "announcement-4325-2026-11-07-mahana-ijtima",
            "seminar-4319-2026-10-04-a-seminar",
            "announcement-4405-a-kind-this-build-does-not-know",
            "seminar-4406-the-fewest-keys"
        ])
        let notice = try XCTUnwrap(document.items.first)
        XCTAssertEqual(notice.kind, .monthlyIjtema)
        XCTAssertEqual(notice.startDate, Date(timeIntervalSince1970: 1_794_009_600))
        XCTAssertEqual(notice.titleUrdu, "پروگرام 4325")
        XCTAssertEqual(notice.venue, "Munara, Chakwal, Pakistan")
        XCTAssertFalse(notice.datesAreApproximate)
        XCTAssertNil(notice.details)
        XCTAssertEqual(document.items[2].kind, .other, "A kind this build does not know is a programme all the same")
        XCTAssertEqual(document.items[3].kind, .other)
        XCTAssertNil(document.items[3].venue)
    }

    func testTheRegularProgrammesLinesAreReadOneByOne() throws {
        let data = try whole(12, [], standing: [
            ["id": "event-monthly-ijtema", "details": "  \(monthlyLine)  "],
            ["id": "event-salana-ijtema", "details": ""],
            ["id": "event-ramadan-aitekaaf", "details": String(repeating: "x", count: 301)],
            ["id": "event-monthly-ijtema", "details": "A second line for the same programme"],
            ["details": "A line for no programme"],
            ["id": "event-salana-ijtema", "details": 40] as [String: Any],
            "not a line"
        ])

        guard case .whole(let document)? = ProgrammesFeedAnswer.read(data) else {
            return XCTFail("A whole answer must be read")
        }
        XCTAssertEqual(document.standing, [ProgrammeStanding(id: "event-monthly-ijtema", details: monthlyLine)])
    }

    func testUnchangedAndNothingGatheredAreNotWholeAnswers() throws {
        XCTAssertEqual(ProgrammesFeedAnswer.read(try answer(["revision": 493_110, "unchanged": true])), .unchanged)
        XCTAssertEqual(ProgrammesFeedAnswer.read(try whole(0, [])), .unchanged, "Before the platform's first reading")
        XCTAssertEqual(
            ProgrammesFeedAnswer.read(try whole(12, [])),
            .whole(.init(revision: 12, standing: [], items: [])),
            "A feed with no programme in it is still the whole feed"
        )
        XCTAssertEqual(
            ProgrammesFeedAnswer.read(try answer(["revision": 12, "items": []])),
            .whole(.init(revision: 12, standing: [], items: [])),
            "An answer without the lines has none"
        )
    }

    func testAnAnswerThatCannotBeTakenIsNoAnswer() throws {
        XCTAssertNil(ProgrammesFeedAnswer.read(Data("not json".utf8)))
        XCTAssertNil(ProgrammesFeedAnswer.read(Data("[1, 2]".utf8)))
        XCTAssertNil(ProgrammesFeedAnswer.read(try answer(["items": []])), "No revision")
        XCTAssertNil(ProgrammesFeedAnswer.read(try answer(["revision": "7", "items": []])), "A revision in words")
        XCTAssertNil(ProgrammesFeedAnswer.read(try answer(["revision": 7.5, "items": []])), "Not a whole number")
        XCTAssertNil(ProgrammesFeedAnswer.read(try answer(["revision": -1, "items": []])), "Below 0")
        XCTAssertNil(ProgrammesFeedAnswer.read(try answer(["revision": 9])), "A revision without its list")
        XCTAssertNil(ProgrammesFeedAnswer.read(try answer(["revision": 9, "items": "none"])), "A list that is no list")
    }

    // MARK: - Which programme of the site, and what the seed holds

    func testAProgrammeIsKnownByItsSectionAndNumberOnTheSite() {
        XCTAssertEqual(ProgrammesFeed.place("\(site)/seminar/4283/2026-09-06-a-conference.html"), "seminar/4283")
        XCTAssertEqual(ProgrammesFeed.place("\(site)/announcement/4283/2026-09-06-a-notice.html"), "announcement/4283")
        XCTAssertEqual(ProgrammesFeed.place("\(site)/seminar/4283"), "seminar/4283")
        XCTAssertNil(ProgrammesFeed.place("\(site)/seminar/latest/a-page.html"))
        XCTAssertNil(ProgrammesFeed.place("\(site)/seminar/42a3/a-page.html"))
        XCTAssertNil(ProgrammesFeed.place("\(site)/lecture/4283/a-lecture.html"))
        XCTAssertNil(ProgrammesFeed.place("\(site)/"))
        XCTAssertNil(ProgrammesFeed.place(""))
        XCTAssertNil(ProgrammesFeed.place(nil))
    }

    func testOnlyProgrammesTheSeedDoesNotHoldAreAdded() {
        let seed = [
            monthly,
            programme("seminar", 4283, "2026-09-06-a-conference", id: "seminar-4283-a-conference"),
            programme("seminar", 4274, "2026-08-30-another")
        ]
        let renamed = programme("seminar", 4283, "2026-09-06-a-conference")
        let sameID = programme("seminar", 4274, "2026-08-30-another", title: "The site's later wording")
        let noticeOfTheSameNumber = programme("announcement", 4283, "2026-12-05-mahana-ijtima")
        let new = programme("seminar", 4319, "2026-10-04-a-seminar")
        var undated = programme("seminar", 4320, "no-day")
        undated.startDate = nil
        var asARegularOne = programme("seminar", 4321, "event-monthly-ijtema", id: monthly.id)
        asARegularOne.title = "A dated programme under a regular one's id"

        let added = ProgrammesFeed.added(
            by: [new, renamed, sameID, noticeOfTheSameNumber, undated, asARegularOne, new],
            seed: seed
        )

        XCTAssertEqual(added.map(\.id), [new.id, noticeOfTheSameNumber.id], "In the feed's order, each once")
        XCTAssertEqual(ProgrammesFeed.added(by: [new], seed: []).map(\.id), [new.id])
        XCTAssertTrue(ProgrammesFeed.added(by: [], seed: seed).isEmpty)
    }

    func testARegularProgrammeIsGivenTheSitesLineAndNothingElse() {
        let dated = programme("seminar", 4283, "2026-09-06-a-conference")
        let lines = [
            ProgrammeStanding(id: monthly.id, details: monthlyLine),
            ProgrammeStanding(id: dated.id, details: "A line for a dated programme"),
            ProgrammeStanding(id: "event-of-no-seed", details: "A line for a programme the seed does not have")
        ]

        let given = ProgrammesFeed.regular([monthly, dated, salana], standing: lines)

        XCTAssertEqual(given.map(\.id), [monthly.id, salana.id], "The seed's regular programmes, and no other")
        var expected = monthly
        expected.details = monthlyLine
        XCTAssertEqual(given.first, expected, "Its names, its kind and its place stay the seed's")
        XCTAssertEqual(given.last, salana, "Without a line it has the seed's own words")
    }

    func testWhatAnEarlierAnswerGaveGoesWhenNoOneHoldsIt() {
        let seedRow = programme("seminar", 4283, "2026-09-06-a-conference")
        let stays = programme("seminar", 4319, "2026-10-04-a-seminar")
        let leaves = programme("announcement", 4325, "2026-11-07-mahana-ijtima")

        let gone = ProgrammesFeed.removed(earlier: [stays, leaves, seedRow, leaves], added: [stays], seed: [seedRow])

        XCTAssertEqual(gone, [leaves.id])
    }

    func testTheFeedIsAskedWithTheRevisionHeld() throws {
        let base = try XCTUnwrap(URL(string: "https://platform.example"))
        let address = try XCTUnwrap(ProgrammesFeed.address(since: 493_110, baseURL: base))
        XCTAssertEqual(address.absoluteString, "https://platform.example/v1/content/programmes?since=493110")
    }

    // MARK: - The store

    func testTheStoreKeepsTheLastWholeAnswer() throws {
        XCTAssertEqual(store.held(), .empty, "Nothing is held before the first answer")

        try store.keep(try whole(20, [row("seminar", 4319, "a-seminar")]))
        XCTAssertEqual(store.held().revision, 20)
        XCTAssertEqual(store.held().items.map(\.id), ["seminar-4319-a-seminar"])

        try store.keep(try whole(
            21,
            [row("seminar", 4319, "a-seminar"), row("announcement", 4325, "mahana-ijtima")],
            standing: [["id": "event-monthly-ijtema", "details": monthlyLine]]
        ))
        XCTAssertEqual(store.held().revision, 21)
        XCTAssertEqual(store.held().items.count, 2)
        XCTAssertEqual(store.held().standing.map(\.details), [monthlyLine])
    }

    // MARK: - A check

    func testACheckSendsTheHeldRevisionMergesThenKeeps() async throws {
        try store.keep(try whole(20, [row("seminar", 4319, "a-seminar")]))
        let asked = Recorder()
        let next = try whole(21, [row("seminar", 4319, "a-seminar"), row("announcement", 4325, "mahana-ijtima")])
        let held = store!
        let service = ProgrammesFeedService(
            store: store,
            fetch: { since in
                await asked.note("asked \(since)")
                return next
            },
            merge: { document, earlier in
                // The answer is not yet the held copy while it is merged.
                await asked.note(
                    "merged \(document.revision) over \(earlier.revision), holding \(held.held().revision)"
                )
            },
            changed: { document in await asked.note("changed \(document.revision)") }
        )

        let outcome = await service.check()

        XCTAssertEqual(outcome, .kept)
        let notes = await asked.notes
        XCTAssertEqual(notes, ["asked 20", "merged 21 over 20, holding 20", "changed 21"])
        XCTAssertEqual(store.held().revision, 21)
    }

    func testUnchangedAndFailuresKeepWhatIsHeld() async throws {
        try store.keep(try whole(20, [row("seminar", 4319, "a-seminar")]))
        let merged = Recorder()
        let answers: [Data?] = [
            try answer(["revision": 20, "unchanged": true]),
            try whole(0, []),
            nil,
            Data("not json".utf8)
        ]
        var outcomes: [ProgrammesFeedOutcome] = []
        for data in answers {
            let service = ProgrammesFeedService(
                store: store,
                fetch: { _ in data },
                merge: { _, _ in await merged.note("merged") }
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
        let next = try whole(21, [row("announcement", 4325, "mahana-ijtima")])
        let service = ProgrammesFeedService(
            store: store,
            fetch: { since in
                await asked.note("asked \(since)")
                return next
            },
            merge: { _, _ in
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

    // MARK: - Into the programmes list

    func testFeedProgrammesJoinTheSeedsAndLeaveWithTheAnswer() async throws {
        let seed = [monthly, salana, programme("seminar", 4283, "2026-09-06-a-conference")]
        try await eventsRepository.upsertEvents(seed)
        let seminar = programme("seminar", 4319, "2026-10-04-a-seminar")
        let notice = programme("announcement", 4325, "2026-11-07-mahana-ijtima")

        let first = document(21, [notice, seminar])
        let added = try await merger(seed: seed).merge(first, replacing: .empty)
        XCTAssertEqual(added, 2)
        var now = try await listed()
        XCTAssertEqual(Set(now.keys), Set(seed.map(\.id)).union([seminar.id, notice.id]))
        let noticeListed = try XCTUnwrap(now[notice.id])
        XCTAssertEqual(noticeListed.kind, .monthlyIjtema)
        XCTAssertEqual(noticeListed.startDate, notice.startDate)

        // The site's wording of a programme changes: its copy is replaced.
        let reworded = programme("seminar", 4319, "2026-10-04-a-seminar", title: "Its title, put right on the site")
        let second = document(22, [notice, reworded])
        try await merger(seed: seed).merge(second, replacing: first)
        now = try await listed()
        XCTAssertEqual(now[seminar.id]?.title, "Its title, put right on the site")
        XCTAssertEqual(now.count, 5)

        // The answer no longer holds one: it is taken out. The seed's stay.
        let third = document(23, [reworded])
        try await merger(seed: seed).merge(third, replacing: second)
        now = try await listed()
        XCTAssertEqual(Set(now.keys), Set(seed.map(\.id)).union([seminar.id]))

        // With no programme in the answer, the list is the seed's again.
        try await merger(seed: seed).merge(document(24, []), replacing: third)
        now = try await listed()
        XCTAssertEqual(Set(now.keys), Set(seed.map(\.id)))
    }

    func testTheRegularProgrammesCarryTheSitesLinesAndGetTheSeedsWordsBack() async throws {
        let seed = [monthly, salana]
        try await eventsRepository.upsertEvents(seed)
        let lines = [ProgrammeStanding(id: monthly.id, details: monthlyLine)]

        let first = document(21, [], standing: lines)
        try await merger(seed: seed).merge(first, replacing: .empty)
        var now = try await listed()
        XCTAssertEqual(now[monthly.id]?.details, monthlyLine)
        XCTAssertEqual(now[monthly.id]?.title, "Monthly Ijtema")
        XCTAssertNil(now[monthly.id]?.startDate, "It is still a regular programme")
        XCTAssertEqual(now[salana.id]?.details, "The seed's words for the year.")

        // An import of the seed writes the seed's words; the held answer is
        // merged after it, as the content sync does, and the line stands.
        try await eventsRepository.upsertEvents(seed)
        try await merger(seed: seed).merge(first, replacing: first)
        now = try await listed()
        XCTAssertEqual(now[monthly.id]?.details, monthlyLine)

        // The answer has no line for it any more: the seed's words return.
        try await merger(seed: seed).merge(document(22, []), replacing: first)
        now = try await listed()
        XCTAssertEqual(now[monthly.id]?.details, "The seed's words for the month.")
    }

    func testAProgrammeTheSeedHoldsStaysAsTheSeedHasIt() async throws {
        let corrected = programme("seminar", 4283, "2026-09-06-a-conference", title: "The title as the seed spells it")
        let oldAddress = programme("seminar", 4274, "2026-08-30-another", id: "seminar-4274-another")
        let seed = [monthly, corrected, oldAddress]
        try await eventsRepository.upsertEvents(seed)

        let sitesWording = programme("seminar", 4283, "2026-09-06-a-conference", title: "The site's wording")
        let renamedPage = programme("seminar", 4274, "2026-08-30-another")
        let answer = document(21, [sitesWording, renamedPage])
        let added = try await merger(seed: seed).merge(answer, replacing: .empty)

        XCTAssertEqual(added, 0)
        let now = try await listed()
        XCTAssertEqual(now[corrected.id]?.title, "The title as the seed spells it")
        XCTAssertEqual(Set(now.keys), Set(seed.map(\.id)), "A renamed page is not a second programme")
    }

    func testTheFeedsCopyGivesWayWhenALaterSeedHoldsTheProgramme() async throws {
        let fromFeed = programme("seminar", 4319, "2026-10-04-a-seminar")
        let seed = [monthly]
        try await eventsRepository.upsertEvents(seed)
        let held = document(21, [fromFeed])
        try await merger(seed: seed).merge(held, replacing: .empty)

        // The next build's seed holds it, under the id its renamed page gives.
        let inSeed = programme("seminar", 4319, "a-seminar-as-the-seed-names-it")
        let laterSeed = seed + [inSeed]
        try await eventsRepository.upsertEvents(laterSeed)
        try await merger(seed: laterSeed).merge(held, replacing: held)

        let now = try await listed()
        XCTAssertEqual(Set(now.keys), [monthly.id, inSeed.id])
    }

    func testNothingIsChangedAgainstASeedThatCouldNotBeRead() async throws {
        let held = programme("seminar", 4319, "2026-10-04-a-seminar")
        try await eventsRepository.upsertEvents([held])

        let added = try await merger(seed: []).merge(document(22, []), replacing: document(21, [held]))

        XCTAssertEqual(added, 0)
        let now = try await listed()
        XCTAssertEqual(Set(now.keys), [held.id])
    }

    func testSearchIsToldWhenAnAnswerIsMerged() async throws {
        let seed = [monthly]
        try await eventsRepository.upsertEvents(seed)
        let index = CountingIndex()

        try await merger(seed: seed, index: index).merge(
            document(21, [programme("seminar", 4319, "2026-10-04-a-seminar")]),
            replacing: .empty
        )

        let asked = await index.asked
        XCTAssertEqual(asked, [[.events]])
    }

    /// The site's three lines are shown in Urdu through the string catalogue,
    /// in the words every platform shows (the contract, 2.6).
    func testTheSitesThreeLinesHaveTheirUrdu() throws {
        let path = Bundle.main.path(forResource: "ur", ofType: "lproj")
        try XCTSkipIf(path == nil, "The Urdu strings are not visible to this test host")
        let urdu = try XCTUnwrap(path.flatMap { Bundle(path: $0) })
        let lines = [
            monthlyLine: "ماہانہ اجتماع ہر مہینے کے پہلے ہفتے کے دن نمازِ عصر سے شروع ہوتا ہے",
            "Yearly 40 days Ijtema during summer holidays": "گرمیوں کی چھٹیوں میں 40 دن کا سالانہ اجتماع",
            "Ramadan Aitekaaf held on last 10 days of Holy month of Ramadan":
                "رمضان کا اعتکاف رمضان المبارک کے آخری 10 دنوں میں ہوتا ہے"
        ]
        for (line, expected) in lines {
            XCTAssertEqual(urdu.localizedString(forKey: line, value: nil, table: nil), expected, line)
        }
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
