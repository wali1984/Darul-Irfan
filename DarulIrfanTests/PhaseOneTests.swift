import Foundation
import XCTest
@testable import DarulIrfan

/// Phase 1 and the full app in one build (owner, 2026-12-07 and 12-08): the
/// app opens as Phase 1 for everyone, with the fifth tab named More and no
/// Halqah section; the full app is a switch offered only to the accounts the
/// Silsila's admins chose. Nothing is taken out of the app. Android
/// PhaseOneTest.
@MainActor
final class PhaseOneTests: XCTestCase {

    /// A phase kept in defaults of its own, removed after the test.
    private func withDefaults(_ body: (UserDefaults) throws -> Void) rethrows {
        let name = "PhaseOneTests." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: name) else { return XCTFail("No defaults") }
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    // MARK: - The gate

    func testEveryoneStartsInPhaseOne() {
        withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            XCTAssertFalse(phase.isOffered)
            XCTAssertFalse(phase.isChosen)
            XCTAssertFalse(phase.showsFullApp)
        }
    }

    /// The switch is for the accounts that are offered it. For anyone else
    /// it does nothing, and nothing is kept.
    func testTheSwitchTurnsOnOnlyForAnAccountThatIsOffered() {
        withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            phase.choose(true)
            XCTAssertFalse(phase.isChosen)
            XCTAssertFalse(phase.showsFullApp)
            XCTAssertFalse(defaults.bool(forKey: AppPhase.chosenKey))

            // A server that says nothing of the full app offers nothing.
            phase.heard(fullApp: nil)
            XCTAssertFalse(phase.isOffered)
            phase.heard(fullApp: false)
            XCTAssertFalse(phase.isOffered)

            phase.heard(fullApp: true)
            XCTAssertTrue(phase.isOffered)
            XCTAssertFalse(phase.showsFullApp, "Offered is not chosen: Phase 1 until the switch is turned on")
            phase.choose(true)
            XCTAssertTrue(phase.showsFullApp)
            phase.choose(false)
            XCTAssertFalse(phase.showsFullApp)
            XCTAssertTrue(phase.isOffered)
        }
    }

    /// The app opens the same way with no connection: both are read back.
    func testTheOfferAndTheChoiceAreKeptOnThePhone() {
        withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            phase.heard(fullApp: true)
            phase.choose(true)
            let reopened = AppPhase(defaults: defaults)
            XCTAssertTrue(reopened.isOffered)
            XCTAssertTrue(reopened.isChosen)
            XCTAssertTrue(reopened.showsFullApp)
        }
    }

    /// An account taken off the list goes back to Phase 1 at once; put back
    /// on it, it finds the switch as it left it.
    func testAnAccountTakenOffTheListSeesPhaseOne() {
        withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            phase.heard(fullApp: true)
            phase.choose(true)
            phase.heard(fullApp: false)
            XCTAssertFalse(phase.showsFullApp)
            XCTAssertFalse(AppPhase(defaults: defaults).showsFullApp)
            phase.heard(fullApp: true)
            XCTAssertTrue(phase.showsFullApp)
        }
    }

    /// Signing out forgets both: the next account starts in Phase 1 with
    /// the switch off, whoever used the phone before.
    func testSigningOutForgetsTheOfferAndTheChoice() {
        withDefaults { defaults in
            let phase = AppPhase(defaults: defaults)
            phase.heard(fullApp: true)
            phase.choose(true)
            phase.signedOut()
            XCTAssertFalse(phase.isOffered)
            XCTAssertFalse(phase.isChosen)
            XCTAssertFalse(defaults.bool(forKey: AppPhase.offeredKey))
            XCTAssertFalse(defaults.bool(forKey: AppPhase.chosenKey))
            phase.heard(fullApp: true)
            XCTAssertFalse(phase.showsFullApp, "The next account turns the switch on itself")
        }
    }

    /// The state the UI tests fix: no server answer and no sign-out changes
    /// it, and the switch itself still works.
    func testAFixedStateIsNotChangedByTheServer() {
        let phaseOne = AppPhase(offered: false, chosen: true)
        XCTAssertFalse(phaseOne.showsFullApp, "Chosen means nothing without the offer")
        phaseOne.heard(fullApp: true)
        XCTAssertFalse(phaseOne.isOffered)

        let fullApp = AppPhase(offered: true, chosen: true)
        fullApp.heard(fullApp: false)
        fullApp.signedOut()
        XCTAssertTrue(fullApp.showsFullApp)
        fullApp.choose(false)
        XCTAssertFalse(fullApp.showsFullApp)
        XCTAssertTrue(fullApp.isOffered)
    }

    /// The member's profile carries the offer; an older server sends none.
    func testTheProfileCarriesTheOffer() throws {
        let decoder = JSONDecoder()
        let offered = try decoder.decode(
            MemberProfile.self,
            from: Data(#"{"memberID":"0123456789abcdef0123456789abcdef","role":"member","displayName":"Ahmed","fullApp":true}"#.utf8)
        )
        XCTAssertEqual(offered.fullApp, true)
        let older = try decoder.decode(
            MemberProfile.self,
            from: Data(#"{"memberID":"0123456789abcdef0123456789abcdef","role":"member","displayName":"Ahmed"}"#.utf8)
        )
        XCTAssertNil(older.fullApp)
    }

    // MARK: - Links to a Halqah

    /// The full app opens the Halqah a link names, as it always has. Phase 1
    /// shows no Halqah but Our Sheikh's, which is joined on the Zikr tab's
    /// live stage; a link to any other lands on the More tab.
    func testAHalqahLinkGoesWhereThePhaseShowsIt() {
        XCTAssertEqual(PhaseOneRoutes.destination(forGroup: "usa", fullApp: true), .halqah)
        XCTAssertEqual(PhaseOneRoutes.destination(forGroup: HalqahStage.ourSheikhID, fullApp: true), .halqah)
        XCTAssertEqual(PhaseOneRoutes.destination(forGroup: HalqahStage.ourSheikhID, fullApp: false), .sheikhStage)
        XCTAssertEqual(PhaseOneRoutes.destination(forGroup: "usa", fullApp: false), .moreTab)
        XCTAssertEqual(PhaseOneRoutes.destination(forGroup: "silsila-markaz", fullApp: false), .moreTab)
    }

    /// "Halqah Zikr live now" on the Zikr tab: every live Halqah of the
    /// member's in the full app; in Phase 1 Our Sheikh's alone.
    func testPhaseOneListsOnlyOurSheikhAmongTheLiveHalqahs() {
        let sheikh = MemberGroup(id: HalqahStage.ourSheikhID, name: "Our Sheikh", isLive: true)
        let usa = MemberGroup(id: "usa", name: "USA", isLive: true)
        XCTAssertEqual(PhaseOneRoutes.liveHalqahs([sheikh, usa], fullApp: true).map(\.id), [HalqahStage.ourSheikhID, "usa"])
        XCTAssertEqual(PhaseOneRoutes.liveHalqahs([sheikh, usa], fullApp: false).map(\.id), [HalqahStage.ourSheikhID])
        XCTAssertTrue(PhaseOneRoutes.liveHalqahs([usa], fullApp: false).isEmpty)
    }

    // MARK: - Search

    /// Search offers the private groups only in the full app; every other
    /// page it finds is in both, and Self-accountability is found by name.
    func testSearchLeavesThePrivateGroupsOutOfPhaseOne() {
        let english: (SearchAppDestination) -> [String] = { $0.nameKeys }
        XCTAssertEqual(SearchAppDestination.matches(for: "groups", fullApp: true, names: english), [.privateGroups])
        XCTAssertTrue(SearchAppDestination.matches(for: "groups", fullApp: false, names: english).isEmpty)
        XCTAssertEqual(SearchAppDestination.matches(for: "accountability", fullApp: false, names: english), [.selfAccountability])
        XCTAssertEqual(SearchAppDestination.matches(for: "self-acc", fullApp: true, names: english), [.selfAccountability])

        let phaseOne = SearchAppDestination.allCases.filter { $0.isAvailable(fullApp: false) }
        XCTAssertEqual(Set(SearchAppDestination.allCases).subtracting(phaseOne), [.privateGroups],
                       "Phase 1 leaves out nothing but the Halqah section's own page")
        XCTAssertTrue(SearchAppDestination.allCases.allSatisfy { $0.isAvailable(fullApp: true) })
    }

    // MARK: - Self-accountability: the list

    /// The form's seven practices, in the form's order.
    func testTheListIsTheFormsSevenPractices() {
        let list = SelfAccountability.list(in: MyDayDocument())
        XCTAssertEqual(list.map(\.id), [
            "online-zikr", "tilawat", "tahajjud", "congregation", "istighfar", "durood", "personal-zikr",
        ])
        XCTAssertTrue(list.allSatisfy(\.isBuiltIn))
        XCTAssertEqual(Set(list.map(\.title)).count, 7)
    }

    /// A practice of the form can be taken off the person's own list, and
    /// their own practices follow the form's, in the order they were added.
    func testThePersonKeepsTheirOwnList() {
        var document = MyDayDocument()
        document.hiddenPractices = ["tahajjud"]
        let first = OwnPractice(title: "Reading a page of a book")
        let second = OwnPractice(title: "Visiting my parents")
        document.ownPractices = [first, second]
        let list = SelfAccountability.list(in: document)
        XCTAssertEqual(list.count, 8)
        XCTAssertFalse(list.contains { $0.id == "tahajjud" })
        XCTAssertEqual(list.suffix(2).map(\.id), [first.id.uuidString, second.id.uuidString])
        XCTAssertEqual(list.suffix(2).map(\.title), ["Reading a page of a book", "Visiting my parents"])
        XCTAssertTrue(list.suffix(2).allSatisfy { !$0.isBuiltIn })
    }

    /// A day is empty, part done or all done; a mark on a practice since
    /// taken off the list is kept but not counted.
    func testADayIsUnmarkedPartlyOrFullyMarked() {
        var document = MyDayDocument()
        let key = "2026-12-08"
        XCTAssertEqual(SelfAccountability.state(in: document, dayKey: key), .unmarked)
        document.practiceMarks[key] = ["online-zikr", "tahajjud"]
        XCTAssertEqual(SelfAccountability.state(in: document, dayKey: key), .partly)
        XCTAssertEqual(SelfAccountability.marked(in: document, dayKey: key).count, 2)

        document.hiddenPractices = ["tahajjud"]
        XCTAssertEqual(SelfAccountability.marked(in: document, dayKey: key), ["online-zikr"])
        XCTAssertEqual(document.practiceMarks[key]?.contains("tahajjud"), true, "The mark itself is kept")

        document.hiddenPractices = []
        document.practiceMarks[key] = Set(SelfAccountability.builtIn.map(\.id))
        XCTAssertEqual(SelfAccountability.state(in: document, dayKey: key), .full)

        // A list with nothing on it is never "all done".
        document.hiddenPractices = Set(SelfAccountability.builtIn.map(\.id))
        XCTAssertEqual(SelfAccountability.state(in: document, dayKey: key), .unmarked)
    }

    /// The month's count of one practice, as the form sums it.
    func testTheMonthsCountOfAPractice() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TestDates.karachi
        let day = TestDates.make(year: 2026, month: 2, day: 10, hour: 12, minute: 0, timeZone: TestDates.karachi)
        let keys = SelfAccountability.dayKeys(inMonthOf: day, calendar: calendar)
        XCTAssertEqual(keys.count, 28)
        XCTAssertEqual(keys.first, "2026-02-01")
        XCTAssertEqual(keys.last, "2026-02-28")

        var document = MyDayDocument()
        document.practiceMarks = [
            "2026-02-01": ["tilawat"], "2026-02-14": ["tilawat", "durood"], "2026-02-28": ["tilawat"],
            "2026-01-31": ["tilawat"], "2026-03-01": ["tilawat"],
        ]
        XCTAssertEqual(SelfAccountability.count(of: "tilawat", in: document, dayKeys: keys), 3)
        XCTAssertEqual(SelfAccountability.count(of: "durood", in: document, dayKeys: keys), 1)
        XCTAssertEqual(SelfAccountability.count(of: "tahajjud", in: document, dayKeys: keys), 0)
    }

    func testAPracticesNameIsOneTrimmedLineWithinTheLimit() {
        XCTAssertEqual(SelfAccountability.cleanTitle("  Two rakat nafl \n"), "Two rakat nafl")
        XCTAssertEqual(SelfAccountability.cleanTitle("Morning\nwalk"), "Morning walk")
        XCTAssertNil(SelfAccountability.cleanTitle("   \n "))
        XCTAssertEqual(SelfAccountability.cleanTitle(String(repeating: "a", count: 200))?.count, SelfAccountability.titleLimit)
    }

    // MARK: - Self-accountability: the store

    private func withStore(_ body: (MyDayStore, URL) throws -> Void) throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        let file = folder.appendingPathComponent("my_day.json")
        let store = MyDayStore(fileURL: file)
        store.loadIfNeeded()
        try body(store, file)
    }

    /// One tap marks a practice on a day, a second takes the mark off, and
    /// the marks are read back from the file.
    func testOneTapMarksAndASecondTakesTheMarkOff() throws {
        try withStore { store, file in
            let today = Date()
            let yesterday = today.addingTimeInterval(-86_400)
            XCTAssertEqual(store.practices.count, 7)
            XCTAssertEqual(store.markedCount(on: today), 0)

            XCTAssertTrue(store.toggleMark("online-zikr", on: today))
            XCTAssertTrue(store.toggleMark("tahajjud", on: today))
            XCTAssertTrue(store.toggleMark("tahajjud", on: yesterday))
            XCTAssertTrue(store.isMarked("online-zikr", on: today))
            XCTAssertEqual(store.markedCount(on: today), 2)
            XCTAssertEqual(store.markedCount(on: yesterday), 1)

            XCTAssertTrue(store.toggleMark("online-zikr", on: today))
            XCTAssertFalse(store.isMarked("online-zikr", on: today))
            XCTAssertEqual(store.markedCount(on: today), 1)

            // A day with no mark left keeps no entry.
            XCTAssertTrue(store.toggleMark("tahajjud", on: yesterday))
            XCTAssertNil(store.document.practiceMarks[DayKey.make(from: yesterday)])

            let reloaded = MyDayStore(fileURL: file)
            reloaded.loadIfNeeded()
            XCTAssertEqual(reloaded.document.practiceMarks, store.document.practiceMarks)
            XCTAssertTrue(reloaded.isMarked("tahajjud", on: today))
        }
    }

    /// The person adds practices of their own and removes them; a removed
    /// one takes its marks with it. One of the form's taken off the list
    /// keeps its marks and comes back with them.
    func testAddingRemovingAndHidingPractices() throws {
        try withStore { store, file in
            let today = Date()
            XCTAssertFalse(store.addPractice(titled: "   "))
            XCTAssertTrue(store.addPractice(titled: " Sadaqah "))
            let own = try XCTUnwrap(store.document.ownPractices.first)
            XCTAssertEqual(own.title, "Sadaqah")
            XCTAssertEqual(store.practices.count, 8)

            XCTAssertTrue(store.toggleMark(own.id.uuidString, on: today))
            XCTAssertTrue(store.toggleMark("durood", on: today))
            XCTAssertEqual(store.markedCount(on: today), 2)

            XCTAssertTrue(store.setPractice("durood", hidden: true))
            XCTAssertEqual(store.practices.count, 7)
            XCTAssertEqual(store.markedCount(on: today), 1)
            XCTAssertTrue(store.setPractice("durood", hidden: false))
            XCTAssertEqual(store.markedCount(on: today), 2, "Its marks came back with it")
            XCTAssertFalse(store.setPractice("not-a-practice", hidden: true))
            XCTAssertFalse(store.setPractice(own.id.uuidString, hidden: true), "Only the form's are switched off; one's own is removed")

            XCTAssertTrue(store.deletePractice(id: own.id))
            XCTAssertTrue(store.document.ownPractices.isEmpty)
            XCTAssertEqual(store.document.practiceMarks[DayKey.make(from: today)], ["durood"])

            let reloaded = MyDayStore(fileURL: file)
            reloaded.loadIfNeeded()
            XCTAssertEqual(reloaded.document, store.document)
        }
    }

    func testNoMoreThanTheLimitOfOwnPractices() throws {
        try withStore { store, _ in
            for index in 0..<SelfAccountability.ownLimit {
                XCTAssertTrue(store.addPractice(titled: "Practice \(index)"))
            }
            XCTAssertFalse(store.addPractice(titled: "One too many"))
            XCTAssertEqual(store.document.ownPractices.count, SelfAccountability.ownLimit)
        }
    }

    /// The marks share My Day's file with the tasks, notes and fasts: a file
    /// from before Phase 1 opens with an empty list of marks and loses
    /// nothing, and a damaged entry costs that entry alone.
    func testAnOlderFileOpensAndADamagedEntryCostsOnlyItself() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let older = #"{"version":1,"tasks":[],"notes":[],"fasts":{"2026-03-01":"ramadan"}}"#
        let opened = try decoder.decode(MyDayDocument.self, from: Data(older.utf8))
        XCTAssertEqual(opened.fasts, ["2026-03-01": .ramadan])
        XCTAssertTrue(opened.practiceMarks.isEmpty)
        XCTAssertTrue(opened.ownPractices.isEmpty)
        XCTAssertTrue(opened.hiddenPractices.isEmpty)

        let damaged = #"""
        {"version":1,"fasts":{"2026-03-01":"ramadan"},
         "practiceMarks":{"2026-12-07":["tahajjud","durood"],"2026-12-08":"oops","2026-12-09":[]},
         "ownPractices":[{"title":"Sadaqah"},{"id":"not-a-uuid","title":"Kept"},{"nothing":true}],
         "hiddenPractices":["istighfar"]}
        """#
        let read = try decoder.decode(MyDayDocument.self, from: Data(damaged.utf8))
        XCTAssertEqual(read.practiceMarks, ["2026-12-07": ["tahajjud", "durood"]])
        XCTAssertEqual(read.ownPractices.map(\.title), ["Sadaqah", "Kept"])
        XCTAssertEqual(read.hiddenPractices, ["istighfar"])
        XCTAssertEqual(read.fasts, ["2026-03-01": .ramadan])
    }
}
