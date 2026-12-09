import Foundation
import XCTest
@testable import DarulIrfan

/// Where the tafsir sheet opens a printed volume for one ayah
/// (`TafsirAyahPage`). Held to `Fixtures/tafsir_page_vectors.json`, the same
/// file the Android and desktop apps are tested against: a made-up volume
/// that shows the rule step by step, and ayat of the bundled books checked
/// against the printed volumes.
final class TafsirAyahPageTests: XCTestCase {

    private struct Vectors: Decodable {
        var synthetic: Synthetic
        var seed: [SeedRow]
    }

    /// A made-up surah of ten ayat in three rukus, over pages 10 to 39.
    private struct Synthetic: Decodable {
        var surah: Int
        var ayahCount: Int
        var start: Int
        var end: Int
        var rukuStarts: [[Int]]
        var links: [String: [BookLink]]
        var expected: [String: Int]
    }

    /// An ayah of the bundled books: the volume that holds it, the page it
    /// opens at, and the page the sheet opened at before (the surah's start).
    private struct SeedRow: Decodable {
        var edition: String
        var surah: Int
        var ayah: Int
        var bookID: String
        var page: Int
        var today: Int
    }

    private static let works: [QuranContentMode] = [.akramTafaseer, .asrarTanzil]

    private func vectors() throws -> Vectors {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "tafsir_page_vectors", withExtension: "json"),
            "tafsir_page_vectors.json is not in the test bundle"
        )
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }

    private static func byPage(_ links: [String: [BookLink]]) -> [Int: [BookLink]] {
        var out: [Int: [BookLink]] = [:]
        for (page, pageLinks) in links {
            if let number = Int(page) { out[number] = pageLinks }
        }
        return out
    }

    /// Made-up links: the targets each page names.
    private static func links(_ pages: [Int: [String]]) -> [Int: [BookLink]] {
        pages.mapValues { targets in targets.map { BookLink(m: "", t: $0) } }
    }

    private static func at(_ page: Int, _ how: TafsirAyahPage.How) -> TafsirAyahPage.Place {
        TafsirAyahPage.Place(page: page, how: how)
    }

    /// The character with this code point.
    private static func character(_ point: UInt32) -> String {
        Unicode.Scalar(point).map { String(Character($0)) } ?? ""
    }

    /// The volumes the sheet lists for an edition's work and language.
    private static func volumes(edition: String, surah: Int) -> [TafsirVolume]? {
        guard let prefix = works.compactMap(\.tafsirEditionPrefix).first(where: { edition.hasPrefix($0) }) else {
            return nil
        }
        let language = TafsirVolume(edition: edition, bookID: "", page: 0).language
        return TafsirVolumeProvider.shared.volumes(surah: surah, editionPrefix: prefix, language: language)
    }

    private func syntheticPlaces(
        end: Int?,
        rukuStarts: [[Int]]? = nil,
        links: [Int: [BookLink]]? = nil
    ) throws -> [Int: TafsirAyahPage.Place] {
        let synthetic = try vectors().synthetic
        return TafsirAyahPage.places(
            links: links ?? Self.byPage(synthetic.links),
            surah: synthetic.surah,
            ayahCount: synthetic.ayahCount,
            ayat: Array(1...synthetic.ayahCount),
            start: synthetic.start,
            end: end,
            rukuStarts: rukuStarts ?? synthetic.rukuStarts
        )
    }

    // MARK: - The made-up volume

    /// Each ayah opens at its own block, not at the first page that quotes
    /// it: ayah 7 is quoted on page 11 before its block on page 13, ayah 2
    /// again on page 14. Ayah 9 is named nowhere and ayah 10 only past the
    /// window, so both open where ayah 8 does, in their ruku.
    func testSyntheticVolumeOpensEachAyahAtItsBlock() throws {
        let synthetic = try vectors().synthetic
        let found = try syntheticPlaces(end: synthetic.end)
        XCTAssertEqual(found.count, synthetic.ayahCount)
        XCTAssertEqual(synthetic.expected.count, synthetic.ayahCount)
        for (ayah, page) in synthetic.expected {
            XCTAssertEqual(found[Int(ayah) ?? 0]?.page, page, "ayah \(ayah)")
        }
        for ayah in 1...8 {
            XCTAssertEqual(found[ayah]?.how, .holds, "ayah \(ayah)")
        }
        XCTAssertEqual(found[9], Self.at(13, .rukuBefore))
        XCTAssertEqual(found[10], Self.at(13, .rukuBefore))
    }

    /// With no next surah in the book the window runs to the book's end, so
    /// page 40 is ayah 10's own.
    func testOpenWindowRunsToTheEndOfTheBook() throws {
        let found = try syntheticPlaces(end: nil)
        XCTAssertEqual(found[9], Self.at(13, .rukuBefore))
        XCTAssertEqual(found[10], Self.at(40, .holds))
    }

    /// Without the ruku table an ayah no page names opens where the ayah
    /// before it does.
    func testWithoutRukusAnUnnamedAyahOpensWithTheAyahBefore() throws {
        let synthetic = try vectors().synthetic
        let found = try syntheticPlaces(end: synthetic.end, rukuStarts: [])
        XCTAssertEqual(found[9], Self.at(13, .after))
        XCTAssertEqual(found[10], Self.at(13, .after))
    }

    /// With no links every ayah opens where the surah begins, as before.
    func testWithoutLinksEveryAyahOpensWhereTheSurahBegins() throws {
        let synthetic = try vectors().synthetic
        let found = try syntheticPlaces(end: synthetic.end, links: [:])
        XCTAssertEqual(found.count, synthetic.ayahCount)
        for ayah in 1...synthetic.ayahCount {
            XCTAssertEqual(found[ayah], Self.at(synthetic.start, .start), "ayah \(ayah)")
        }
        let volume = TafsirVolume(edition: "akram-ut-tafaseer-ur", bookID: "tafaseer-parah-25", page: 95)
        XCTAssertEqual(
            TafsirAyahPage.place(surah: 43, ayah: 20, volumes: [volume], volume: volume, nextSurahStart: 159, links: [:]),
            Self.at(95, .start)
        )
        XCTAssertEqual(
            TafsirAyahPage.place(surah: 115, ayah: 1, volumes: [volume], volume: volume, nextSurahStart: nil, links: [:]),
            Self.at(95, .start)
        )
    }

    /// Each way the rule finds a page, on small made-up volumes.
    func testEachWayOfFindingThePage() {
        // Ayah 3 is quoted as a block on page 10, before ayat 1 and 2 on
        // page 12: out of order, it opens at its block between them and 4.
        let between = TafsirAyahPage.places(
            links: Self.links([10: ["q:5:3"], 11: ["q:5:3"], 12: ["q:5:1", "q:5:2"], 13: ["q:5:3", "q:5:4"], 14: ["q:5:5"]]),
            surah: 5, ayahCount: 5, ayat: [1, 2, 3, 4, 5], start: 10, end: 39, rukuStarts: [[5, 1]]
        )
        XCTAssertEqual(between, [
            1: Self.at(12, .holds), 2: Self.at(12, .holds), 3: Self.at(13, .between),
            4: Self.at(13, .holds), 5: Self.at(14, .holds)
        ])
        // Ayah 3 begins a ruku and no page names it: the ayah after it in
        // its ruku.
        let rukuAfter = TafsirAyahPage.places(
            links: Self.links([10: ["q:5:1", "q:5:2"], 12: ["q:5:4", "q:5:5"]]),
            surah: 5, ayahCount: 5, ayat: [1, 2, 3, 4, 5], start: 10, end: 39, rukuStarts: [[5, 1], [5, 3]]
        )
        XCTAssertEqual(rukuAfter[3], Self.at(12, .rukuAfter))
        // Ayah 2 is a ruku of its own: the ayah before it.
        let after = TafsirAyahPage.places(
            links: Self.links([10: ["q:5:1"], 12: ["q:5:3"]]),
            surah: 5, ayahCount: 3, ayat: [1, 2, 3], start: 10, end: 39, rukuStarts: [[5, 1], [5, 2], [5, 3]]
        )
        XCTAssertEqual(after, [1: Self.at(10, .holds), 2: Self.at(10, .after), 3: Self.at(12, .holds)])
        // Nothing before ayah 1 to go by: where the surah begins.
        let start = TafsirAyahPage.places(
            links: Self.links([12: ["q:5:2", "q:5:3"]]),
            surah: 5, ayahCount: 3, ayat: [1, 2, 3], start: 10, end: 39, rukuStarts: [[5, 1], [5, 2]]
        )
        XCTAssertEqual(start, [1: Self.at(10, .start), 2: Self.at(12, .holds), 3: Self.at(12, .holds)])
    }

    /// Only links to the surah's own ayat, inside the window, name an ayah.
    func testOnlyTheSurahsOwnAyatInsideTheWindowAreNamed() {
        let links = Self.links([
            9: ["q:5:1"],
            10: ["q:5:0-2", "q:5:3-2", "q:5:9-11", "q:6:1", "q:5", "q:5:1-2-3", "h:5:1", "q:5:x"],
            11: ["q:5:2-3"],
            40: ["q:5:1"]
        ])
        XCTAssertEqual(
            TafsirAyahPage.namingPages(links: links, surah: 5, ayahCount: 10, start: 10, end: 39),
            [2: [11], 3: [11]]
        )
        let found = TafsirAyahPage.places(
            links: links, surah: 5, ayahCount: 10, ayat: [1, 2, 3], start: 10, end: 39, rukuStarts: [[5, 1]]
        )
        XCTAssertEqual(found, [1: Self.at(11, .rukuAfter), 2: Self.at(11, .holds), 3: Self.at(11, .holds)])
    }

    /// A verse link: "q:S:A" or "q:S:X-Y" in Western digits.
    func testVerseLinksInWesternDigitsNameAyat() {
        func named(_ target: String) -> [Int]? {
            TafsirAyahPage.verses(target).map { [$0.surah, $0.first, $0.last] }
        }
        XCTAssertEqual(named("q:5:4-6"), [5, 4, 6])
        XCTAssertEqual(named("q:5:7"), [5, 7, 7])
        XCTAssertEqual(named("q:5:3-2"), [5, 3, 2])
        XCTAssertNil(named("h:bukhari:1"))
        XCTAssertNil(named("n:12"))
        XCTAssertNil(named("q:5"))
        XCTAssertNil(named("q:5:"))
        XCTAssertNil(named("q:5:4-"))
        XCTAssertNil(named("q:5:1-2-3"))
        XCTAssertNil(named("q:5:6:7"))
        XCTAssertNil(named("q:+5:4"))
        XCTAssertNil(named("q:5:" + Self.character(0x0664)))
    }

    /// The longest run that never goes back a page keeps equal pages; of two
    /// runs as long it keeps the one the piles end with, as on every platform.
    func testTheLongestRunOfPages() {
        XCTAssertEqual(TafsirAyahPage.longestRun([5, 3, 4, 4, 1, 6]), [1, 2, 3, 5])
        XCTAssertEqual(TafsirAyahPage.longestRun([11, 11, 10, 10]), [2, 3])
        XCTAssertEqual(TafsirAyahPage.longestRun([10, 10, 12, 11]), [0, 1, 3])
        XCTAssertEqual(TafsirAyahPage.longestRun([7]), [0])
        XCTAssertEqual(TafsirAyahPage.longestRun([]), [])
    }

    /// An ayah's ruku begins at the last ruku start of its surah at or
    /// before it.
    func testTheRukuOfAnAyah() {
        let starts = [[4, 1], [5, 1], [5, 4], [5, 7], [6, 2]]
        XCTAssertEqual(TafsirAyahPage.rukuStart(of: 3, surah: 5, in: starts), 1)
        XCTAssertEqual(TafsirAyahPage.rukuStart(of: 4, surah: 5, in: starts), 4)
        XCTAssertEqual(TafsirAyahPage.rukuStart(of: 9, surah: 5, in: starts), 7)
        XCTAssertEqual(TafsirAyahPage.rukuStart(of: 1, surah: 6, in: starts), 1)
        XCTAssertEqual(TafsirAyahPage.rukuStart(of: 3, surah: 7, in: starts), 1)
    }

    // MARK: - The volume

    func testTheParahOfAnAkramVolume() {
        XCTAssertEqual(TafsirAyahPage.parah(ofBook: "tafaseer-parah-25"), 25)
        XCTAssertEqual(TafsirAyahPage.parah(ofBook: "tafaseer-parah-30-part-2"), 30)
        XCTAssertNil(TafsirAyahPage.parah(ofBook: "asrar-43-ur"))
        XCTAssertNil(TafsirAyahPage.parah(ofBook: "tafaseer-parah-"))
        XCTAssertNil(TafsirAyahPage.parah(ofBook: "tafaseer-parah-x"))
        XCTAssertNil(TafsirAyahPage.parah(ofBook: "tafaseer-parah-30-part-"))
        XCTAssertNil(TafsirAyahPage.parah(ofBook: "tafaseer-parah-30-part-2-part-3"))
    }

    /// A surah over several Akram-ut-Tafaseer parahs: the volume of the
    /// ayah's own parah by the IndoPak juz table holds it.
    func testTheVolumeOfTheAyahsParahHoldsIt() {
        let first = TafsirVolume(edition: "akram-ut-tafaseer-ur", bookID: "tafaseer-parah-1", page: 26)
        let second = TafsirVolume(edition: "akram-ut-tafaseer-ur", bookID: "tafaseer-parah-2", page: 21)
        let third = TafsirVolume(edition: "akram-ut-tafaseer-ur", bookID: "tafaseer-parah-3", page: 14)
        let volumes = [first, second, third]
        XCTAssertEqual(TafsirAyahPage.holdingVolume(volumes, surah: 2, ayah: 141), first)
        XCTAssertEqual(TafsirAyahPage.holdingVolume(volumes, surah: 2, ayah: 142), second)
        XCTAssertEqual(TafsirAyahPage.holdingVolume(volumes, surah: 2, ayah: 252), second)
        XCTAssertEqual(TafsirAyahPage.holdingVolume(volumes, surah: 2, ayah: 253), third)
        // The only volume holds every ayah; of several, none may.
        XCTAssertEqual(TafsirAyahPage.holdingVolume([second], surah: 2, ayah: 1), second)
        XCTAssertNil(TafsirAyahPage.holdingVolume([second, third], surah: 2, ayah: 1))
        XCTAssertNil(TafsirAyahPage.holdingVolume([], surah: 2, ayah: 1))
    }

    // MARK: - The sheet

    /// The sheet keeps the page it found by the volume and the ayah. Today
    /// puts a new day's ayah in place under an open sheet: 2:153 after 2:238,
    /// both in parah 2's volume. Kept by the volume alone, the button opened
    /// 2:238's page under 2:153; by the ayah too, 2:153's page is found.
    func testTheSheetKeepsAPageByItsVolumeAndItsAyah() throws {
        let volume = TafsirVolume(edition: "akram-ut-tafaseer-ur", bookID: "tafaseer-parah-2", page: 21)
        let other = TafsirVolume(edition: "akram-ut-tafaseer-ur", bookID: "tafaseer-parah-3", page: 14)
        let yesterday = try XCTUnwrap(AyahTafsirSheet.placeKey(volume: volume, surah: 2, ayah: 238))
        let today = try XCTUnwrap(AyahTafsirSheet.placeKey(volume: volume, surah: 2, ayah: 153))
        var placed: [String: TafsirVolume] = [:]
        placed[yesterday] = TafsirVolume(edition: volume.edition, bookID: volume.bookID, page: 120)
        XCTAssertNil(placed[today], "the new ayah's page is found again, not taken from the ayah before")
        XCTAssertEqual(today, AyahTafsirSheet.placeKey(volume: volume, surah: 2, ayah: 153))
        XCTAssertNotEqual(today, AyahTafsirSheet.placeKey(volume: other, surah: 2, ayah: 153))
        XCTAssertNotEqual(
            AyahTafsirSheet.placeKey(volume: volume, surah: 2, ayah: 15),
            AyahTafsirSheet.placeKey(volume: volume, surah: 21, ayah: 5)
        )
        XCTAssertNil(AyahTafsirSheet.placeKey(volume: nil, surah: 2, ayah: 153))
    }

    /// The work and language switches stay under the sheet's title unless,
    /// with the space above them, they would take more than a third of its
    /// height (the largest text sizes, a phone on its side): then they
    /// scroll with the commentary, as before. Until measured they stay.
    func testTheSwitchesStayUnderTheTitleUnlessTheyTakeAThird() {
        XCTAssertTrue(AyahTafsirSheet.pinsSwitches(height: 128, in: 700))
        XCTAssertFalse(AyahTafsirSheet.pinsSwitches(height: 128, in: 330))
        XCTAssertFalse(AyahTafsirSheet.pinsSwitches(height: 260, in: 700))
        XCTAssertTrue(AyahTafsirSheet.pinsSwitches(height: 84, in: 300))
        XCTAssertFalse(AyahTafsirSheet.pinsSwitches(height: 85, in: 300))
        XCTAssertTrue(AyahTafsirSheet.pinsSwitches(height: 0, in: 700))
        XCTAssertTrue(AyahTafsirSheet.pinsSwitches(height: 128, in: 0))
    }

    // MARK: - The bundled books

    /// The ayat checked against the printed volumes open at their own page
    /// in the one volume that holds them; before, all at the surah's start.
    /// 43:20 opens Akram-ut-Tafaseer's parah 25 at page 105, not 95.
    func testBundledAyatOpenAtTheirPrintedPages() throws {
        try XCTSkipIf(SeedBundle.manifest() == nil, "SeedData resources are not visible to this test host")
        let rows = try vectors().seed
        XCTAssertFalse(rows.isEmpty)
        XCTAssertEqual(TafsirVolumeProvider.shared.nextSurahStart(after: 43, bookID: "tafaseer-parah-25"), 159)
        for row in rows {
            let label = "\(row.edition) \(row.surah):\(row.ayah)"
            let volumes = try XCTUnwrap(Self.volumes(edition: row.edition, surah: row.surah), label)
            let holding = try XCTUnwrap(TafsirAyahPage.holdingVolume(volumes, surah: row.surah, ayah: row.ayah), label)
            XCTAssertEqual(holding.bookID, row.bookID, label)
            XCTAssertEqual(holding.page, row.today, label)
            let place = TafsirAyahPage.place(
                surah: row.surah, ayah: row.ayah, volumes: volumes, volume: holding,
                nextSurahStart: TafsirVolumeProvider.shared.nextSurahStart(after: row.surah, bookID: holding.bookID),
                links: BookLinkProvider.shared.links(bookID: holding.bookID)
            )
            XCTAssertEqual(place.page, row.page, label)
        }
    }

    /// Every ayah has a volume that holds it, in every work and language
    /// with volumes, and opens inside the surah's pages of that volume.
    func testEveryAyahOpensInsideItsSurahsPages() throws {
        try XCTSkipIf(SeedBundle.manifest() == nil, "SeedData resources are not visible to this test host")
        var bookLinks: [String: [Int: [BookLink]]] = [:]
        var checked: [String: Int] = [:]
        for work in Self.works {
            guard let prefix = work.tafsirEditionPrefix else { continue }
            for language in ["ur", "en"] {
                let edition = "\(prefix)-\(language)"
                for surah in 1...QuranDivisions.ayahCounts.count {
                    let volumes = TafsirVolumeProvider.shared.volumes(surah: surah, editionPrefix: prefix, language: language)
                    guard !volumes.isEmpty else { continue }
                    let count = QuranDivisions.ayahCounts[surah - 1]
                    var held: [String: (volume: TafsirVolume, ayat: [Int])] = [:]
                    for ayah in 1...count {
                        guard let holding = TafsirAyahPage.holdingVolume(volumes, surah: surah, ayah: ayah) else {
                            XCTFail("\(edition) \(surah):\(ayah) has no volume")
                            continue
                        }
                        held[holding.bookID, default: (holding, [])].ayat.append(ayah)
                    }
                    for (bookID, entry) in held {
                        if bookLinks[bookID] == nil { bookLinks[bookID] = BookLinkProvider.shared.links(bookID: bookID) }
                        let links = bookLinks[bookID] ?? [:]
                        let end = TafsirVolumeProvider.shared.nextSurahStart(after: surah, bookID: bookID)
                        let found = TafsirAyahPage.places(
                            links: links, surah: surah, ayahCount: count, ayat: entry.ayat,
                            start: entry.volume.page, end: end
                        )
                        XCTAssertEqual(Set(found.keys), Set(entry.ayat), "\(edition) \(surah) \(bookID)")
                        for ayah in entry.ayat {
                            guard let page = found[ayah]?.page else { continue }
                            XCTAssertGreaterThanOrEqual(page, entry.volume.page, "\(edition) \(surah):\(ayah)")
                            if let end { XCTAssertLessThanOrEqual(page, end, "\(edition) \(surah):\(ayah)") }
                            checked[edition, default: 0] += 1
                        }
                        // The sheet's own call agrees, at the volume's first
                        // and last ayah.
                        for ayah in Set([entry.ayat.first, entry.ayat.last].compactMap { $0 }) {
                            XCTAssertEqual(
                                TafsirAyahPage.place(
                                    surah: surah, ayah: ayah, volumes: volumes, volume: entry.volume,
                                    nextSurahStart: end, links: links
                                ),
                                found[ayah],
                                "\(edition) \(surah):\(ayah)"
                            )
                        }
                    }
                }
            }
        }
        let ayat = QuranDivisions.ayahCounts.reduce(0, +)
        XCTAssertEqual(ayat, 6_236)
        for edition in ["akram-ut-tafaseer-ur", "asrar-at-tanzil-ur", "asrar-at-tanzil-en"] {
            XCTAssertEqual(checked[edition], ayat, edition)
        }
    }
}
