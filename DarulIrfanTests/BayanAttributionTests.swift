import XCTest
@testable import DarulIrfan

/// The notes beside the ayat say whose tafsir a bayan is, by its recording
/// date (owner, 29 October 2026): up to December 2017 Hazrat Ameer Muhammad
/// Akram Awan (RA), after that Hazrat Ameer Abdul Qadeer Awan (MZA).
final class BayanAttributionTests: XCTestCase {

    private func link(_ mediaID: String) -> AyahBayanLink {
        AyahBayanLink(surah: 1, ayahStart: 1, ayahEnd: 7, mediaID: mediaID, title: "")
    }

    func testTheRecordingDateDecidesTheSheikh() {
        XCTAssertEqual(link("lecture-2437-2005-01-07-surah-al-fatihah-1-7").recordedYear, 2005)
        XCTAssertEqual(link("lecture-2437-2005-01-07-surah-al-fatihah-1-7").sheikh, .akramAwan)
        XCTAssertEqual(link("lecture-3300-2017-12-01-surah-al-baqarah-1-5").sheikh, .akramAwan)
        XCTAssertEqual(link("lecture-3400-2018-01-05-surah-al-baqarah-1-5").sheikh, .abdulQadeerAwan)
        XCTAssertEqual(link("lecture-2396-2024-03-29-ait-ul-kursi-ki-fazeelat").sheikh, .abdulQadeerAwan)
    }

    /// A link whose id carries no date would be filed under a sheikh by
    /// default, unnoticed: every bundled one has its date or names its
    /// sheikh, and a named sheikh agrees with the date where there is one.
    func testEveryBundledLinkCarriesItsRecordingDateOrItsSheikh() throws {
        try XCTSkipIf(SeedBundle.manifest() == nil, "SeedData resources are not visible to this test host")
        var unplaced: [String] = []
        var disagreeing: [String] = []
        for surah in 1...114 {
            for link in AyahBayanLinkProvider.shared.links(surah: surah) {
                if link.recordedYear == nil && link.sheikhName == nil { unplaced.append(link.mediaID) }
                if let year = link.recordedYear, link.sheikhName != nil,
                   link.sheikh != (year >= 2018 ? .abdulQadeerAwan : .akramAwan) {
                    disagreeing.append(link.mediaID)
                }
            }
        }
        XCTAssertTrue(unplaced.isEmpty, "Links with neither a recording date nor a sheikh: \(unplaced.prefix(5))")
        XCTAssertTrue(disagreeing.isEmpty, "Links whose sheikh contradicts their date: \(disagreeing.prefix(5))")
    }

    /// The later index names the sheikh, for lectures whose catalogue id has
    /// no date, and says where in the recording the ayah is taken up.
    func testANamedSheikhAndAStartAreRead() throws {
        let json = #"{"surah":6,"ayahStart":155,"ayahEnd":155,"mediaID":"lecture-3725-dawat-o-tabligh-ke-usool","title":"","sheikh":"abdulQadeerAwan","startSeconds":1804}"#
        let decoded = try JSONDecoder().decode(AyahBayanLink.self, from: Data(json.utf8))
        XCTAssertNil(decoded.recordedYear)
        XCTAssertEqual(decoded.sheikh, .abdulQadeerAwan)
        XCTAssertEqual(decoded.startSeconds, 1804)
        let plain = try JSONDecoder().decode(AyahBayanLink.self, from: Data(
            #"{"surah":1,"ayahStart":1,"ayahEnd":7,"mediaID":"lecture-2437-2005-01-07-surah-al-fatihah-1-7","title":""}"#.utf8))
        XCTAssertEqual(plain.sheikh, .akramAwan)
        XCTAssertNil(plain.startSeconds)
    }

    /// Hazrat Ameer Abdul Qadeer Awan (MZA)'s bayans are linked across the
    /// Qur'an from what they recite and translate (owner, 11 December 2026).
    func testHazratAbdulQadeerAwansBayansAreLinkedAcrossTheQuran() throws {
        try XCTSkipIf(SeedBundle.manifest() == nil, "SeedData resources are not visible to this test host")
        var surahs = Set<Int>()
        var links = 0
        for surah in 1...114 {
            for link in AyahBayanLinkProvider.shared.links(surah: surah) where link.sheikh == .abdulQadeerAwan {
                surahs.insert(surah); links += 1
            }
        }
        XCTAssertGreaterThan(links, 500)
        XCTAssertGreaterThan(surahs.count, 30)
    }

    /// Beyond his weekly lessons, whose titles name their ayat, Hazrat Ameer
    /// Akram Awan (RA)'s bayans are linked where he quotes or explains an
    /// ayah: in the 2:189-190 lesson he goes on to 2:191, at its time.
    func testHazratAkramAwansBayansAreLinkedWhereHeTakesAnAyahUp() throws {
        try XCTSkipIf(SeedBundle.manifest() == nil, "SeedData resources are not visible to this test host")
        var found = 0
        for surah in 1...114 {
            found += AyahBayanLinkProvider.shared.links(surah: surah)
                .filter { $0.sheikhName == BayanSheikh.akramAwan.rawValue }.count
        }
        XCTAssertGreaterThan(found, 180)
        let lesson = AyahBayanLinkProvider.shared.links(surah: 2, ayah: 191)
            .first { $0.mediaID == "lecture-2491-2005-12-02-surah-al-baqarah-189-190" }
        XCTAssertEqual(lesson?.sheikh, .akramAwan)
        XCTAssertGreaterThan(lesson?.startSeconds ?? 0, 0)
    }

    /// A bayan is linked only to the ayah it takes up. Words another ayah shares
    /// do not link it there: the An-Nisa 53-59 lesson quotes 4:55, not 2:253; the
    /// A'raf lessons quote 7:79, not 7:93; 2024's 1 April talk recites
    /// 21:94, not 20:112; and "all in the heavens and the earth is Allah's" is in
    /// many ayat, so it links none (owner, 12 December 2026).
    func testWordsAnotherAyahSharesDoNotLinkABayanThere() throws {
        try XCTSkipIf(SeedBundle.manifest() == nil, "SeedData resources are not visible to this test host")
        func ids(_ surah: Int, _ ayah: Int) -> [String] {
            AyahBayanLinkProvider.shared.links(surah: surah, ayah: ayah).map(\.mediaID)
        }
        XCTAssertFalse(ids(2, 253).contains("lecture-2676-2008-03-28-surah-an-nisa-53-to-59"))
        XCTAssertTrue(ids(2, 253).contains("lecture-2583-2006-05-19-al-baqarah-253"))
        XCTAssertFalse(ids(7, 93).contains { $0.hasPrefix("lecture-2817-") || $0.hasPrefix("lecture-2818-") })
        XCTAssertFalse(ids(20, 112).contains { $0.hasPrefix("lecture-2399-") })
        XCTAssertTrue(ids(21, 94).contains { $0.hasPrefix("lecture-2399-") })
        let shared = ["2510", "2961", "3035", "3330", "4140"]
        XCTAssertFalse(ids(4, 126).contains { id in shared.contains { id.hasPrefix("lecture-\($0)-") } })
    }

    /// A note opens its bayan where the Sheikh takes the ayah up: the 2:189-190
    /// lesson at its recitation after the khutba. A lesson on its own passage
    /// whose ayat were found only near its end (a recap) opens at the beginning.
    func testBayansOpenWhereTheSheikhTakesTheAyahUp() throws {
        try XCTSkipIf(SeedBundle.manifest() == nil, "SeedData resources are not visible to this test host")
        var timed = 0
        for surah in 1...114 {
            timed += AyahBayanLinkProvider.shared.links(surah: surah).filter { ($0.startSeconds ?? 0) > 0 }.count
        }
        XCTAssertGreaterThan(timed, 1300)
        let lesson = AyahBayanLinkProvider.shared.links(surah: 2, ayah: 189)
            .first { $0.mediaID == "lecture-2491-2005-12-02-surah-al-baqarah-189-190" }
        XCTAssertEqual(lesson?.startSeconds ?? 0, 133.6, accuracy: 0.01)
        let recap = AyahBayanLinkProvider.shared.links(surah: 2, ayah: 183)
            .first { $0.mediaID == "lecture-2489-2005-11-11-surah-al-baqarah-183-185" }
        XCTAssertNotNil(recap)
        XCTAssertNil(recap?.startSeconds)
    }

    /// Ayat al-Kursi has the 2024 bayans on its virtues.
    func testAyatAlKursiOffersHazratAbdulQadeerAwansTafsir() throws {
        try XCTSkipIf(SeedBundle.manifest() == nil, "SeedData resources are not visible to this test host")
        let sheikhs = Set(AyahBayanLinkProvider.shared.links(surah: 2, ayah: 255).map(\.sheikh))
        XCTAssertTrue(sheikhs.contains(.abdulQadeerAwan))
    }
}
