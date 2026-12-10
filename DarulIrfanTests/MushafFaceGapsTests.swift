import CoreText
import SwiftUI
import XCTest
@testable import DarulIrfan

/// What the mushaf face leaves blank is given another face, and only that.
final class MushafFaceGapsTests: XCTestCase {
    private typealias FontKey = AttributeScopes.SwiftUIAttributes.FontAttribute

    /// The words given a face, in the order they stand, with that face.
    private func faced(_ text: String, showsSmallHighZero: Bool = false, stopsAtTheCarrier: Bool = false) -> [String] {
        let scalars = Array(text.unicodeScalars)
        let found = MushafFaceGaps.spans(
            in: scalars, showsSmallHighZero: showsSmallHighZero, stopsAtTheCarrier: stopsAtTheCarrier
        )
        return found.map { span in
            var words = String.UnicodeScalarView()
            words.append(contentsOf: scalars[span.range])
            switch span.face {
            case .signs: return "signs:" + String(words)
            case .marker: return "marker:" + String(words)
            case .smallHighZero: return "zero:" + String(words)
            case .urdu: return "urdu:" + String(words)
            }
        }
    }

    func testAyahNumbers() {
        XCTAssertEqual(faced("\u{FD3F}\u{0661}\u{0662}\u{FD3E}"), ["signs:\u{0661}\u{0662}"])
        XCTAssertEqual(faced("\u{FD3F}\u{0662}\u{0665}\u{0665}\u{FD3E}"), ["signs:\u{0662}\u{0665}\u{0665}"])
        // The mushaf face draws U+0660, and all of the Urdu digits.
        XCTAssertEqual(faced("\u{FD3F}\u{0661}\u{0660}\u{FD3E}"), ["signs:\u{0661}"])
        XCTAssertEqual(faced("\u{FD3F}\u{06F1}\u{06F2}\u{FD3E}"), [])
    }

    func testACircleTakesItsNumberWhole() {
        for number in ["\u{0665}", "\u{06F5}", "\u{0661}\u{0660}", "\u{06F1}\u{06F2}", "\u{06F2}\u{06F5}\u{06F5}"] {
            XCTAssertEqual(faced("قوم \u{06DD}" + number + " ثم"), ["marker:\u{06DD}" + number])
        }
        XCTAssertEqual(faced("قوم \u{06DD} ثم"), [])
    }

    func testCitationsAndDashes() {
        XCTAssertEqual(faced("(البقرۃ:255)"), ["signs:(", "signs:)"])
        XCTAssertEqual(faced("باب - الفصل \u{2013} \u{2014}"), ["signs:-", "signs:\u{2013}", "signs:\u{2014}"])
    }

    func testAWordWithAnUrduLetterIsTakenWhole() {
        XCTAssertEqual(faced("زَهْرَةٌ (پھول)"), ["signs:(", "urdu:پھول", "signs:)"])
        XCTAssertEqual(faced("پ\u{06F1}\u{06F3}-ع"), ["urdu:پ", "signs:-"])
        XCTAssertEqual(faced("قال ہونٹوں سے"), ["urdu:ہونٹوں"])
    }

    func testOldPauseSignsAndTheMushafsOwnMarkAreLeftAlone() {
        XCTAssertEqual(faced("\u{069A} \u{06BC} \u{067C} \u{06DF} \u{E022}"), [])
    }

    func testABooksWordWithTheSmallHighZeroKeepsItsLettersJoined() {
        let word = "\u{0648}\u{064E}\u{0645}\u{064E}\u{0644}\u{064E}\u{0627}\u{06DF}\u{0626}\u{0650}\u{06C1}\u{0656}"
        let plain = "\u{0648}\u{064E}\u{0645}\u{064E}\u{0644}\u{064E}\u{0627}\u{06DF}"
        XCTAssertEqual(faced("قال " + plain + " ثم", showsSmallHighZero: true), ["zero:" + plain])
        // Amiri Quran has no U+06C1: what follows the alif stays in the
        // mushaf face, where it joins.
        XCTAssertEqual(faced("قال " + word + " ثم", showsSmallHighZero: true), ["zero:" + plain])
        // Standing alone, the sign keeps the space it sits on.
        XCTAssertEqual(faced("قال \u{06DF}", showsSmallHighZero: true), ["zero: \u{06DF}"])
        // The circle comes first, and this rule before the Urdu letters'.
        XCTAssertEqual(faced("\u{06DD}\u{0661}\u{06DF}", showsSmallHighZero: true), ["marker:\u{06DD}\u{0661}", "zero:\u{06DF}"])
        XCTAssertEqual(faced("پ\u{06DF}", showsSmallHighZero: true), ["zero:پ\u{06DF}"])
        // Unasked, as on every other screen, nothing changes.
        XCTAssertEqual(faced(word), [])
    }

    func testInTheAyatAmiriStopsAtTheAlifThatCarriesTheSign() {
        // 3:144: Amiri sets the hamza below the seat under the line, so the
        // seat stays in the mushaf face; a book draws the word whole.
        let carrying = "\u{0627}\u{064E}\u{0641}\u{064E}\u{0627}\u{06DF}"
        let word = carrying + "\u{066E}\u{0655}\u{0650}\u{0646}\u{0652}"
        XCTAssertEqual(faced("قال " + word + " ثم", showsSmallHighZero: true), ["zero:" + word])
        XCTAssertEqual(faced("قال " + word + " ثم", showsSmallHighZero: true, stopsAtTheCarrier: true), ["zero:" + carrying])
        // A word that ends on the sign is drawn whole either way.
        XCTAssertEqual(faced("قال " + carrying, showsSmallHighZero: true, stopsAtTheCarrier: true), ["zero:" + carrying])
        // A sign on a letter that joins the next keeps its word whole.
        XCTAssertEqual(faced("\u{0628}\u{06DF}\u{0646}", showsSmallHighZero: true, stopsAtTheCarrier: true), ["zero:\u{0628}\u{06DF}\u{0646}"])
        // The sign standing alone still takes the space it sits on.
        XCTAssertEqual(faced("قال \u{06DF}", showsSmallHighZero: true, stopsAtTheCarrier: true), ["zero: \u{06DF}"])
        XCTAssertTrue(BookTextPlace.quranReader.stopsAtTheCarrier)
        XCTAssertTrue(BookTextPlace.article.stopsAtTheCarrier)
        XCTAssertFalse(BookTextPlace.book.stopsAtTheCarrier)
        XCTAssertFalse(BookTextPlace.hadith.stopsAtTheCarrier)
    }

    func testTheAyatAreNotTouched() {
        let ayat = SeedBundle.quranAyahs()
        XCTAssertEqual(ayat.count, 6236)
        let touched = ayat.filter { !MushafFaceGaps.spans(in: $0.textArabic.unicodeScalars).isEmpty }
        XCTAssertEqual(touched.map { "\($0.surahNumber):\($0.ayahNumber)" }, [])
    }

    // MARK: - U+06DF in the ayat and the tafsir (owner, 23 November 2026)

    /// The ayat of the mushaf that hold U+06DF, which the mushaf face leaves
    /// blank.
    private static let ayatWithTheSmallHighZero = [
        "3:144", "7:103", "10:83", "11:68", "11:97", "13:30", "18:38", "21:34", "23:46",
        "25:38", "27:21", "28:32", "29:38", "29:50", "30:39", "37:68", "38:70", "47:4",
        "47:31", "53:50", "53:51", "62:11", "76:4", "76:15", "76:16"
    ]

    /// Those whose word goes on after the alif that carries the sign: the
    /// letters after it stay in the mushaf face.
    private static let ayatWithLettersAfterTheSign = ["3:144", "7:103", "21:34", "23:46", "27:21", "28:32", "37:68"]

    private func signs(in text: String) -> Int {
        text.unicodeScalars.filter { $0.value == MushafFaceGaps.smallHighZero }.count
    }

    /// The face given to each scalar of `shown`, nil where it keeps the
    /// face of the whole text.
    private func faces(of shown: AttributedString) -> [Font?] {
        var given: [Font?] = []
        let scalars = shown.unicodeScalars
        var index = scalars.startIndex
        while index < scalars.endIndex {
            let next = scalars.index(after: index)
            given.append(shown[index..<next][FontKey.self])
            index = next
        }
        return given
    }

    /// The signs of `shown` drawn in `face`; each one not so drawn fails.
    private func signsIn(_ shown: AttributedString, face: Font, _ name: String) -> Int {
        let given = faces(of: shown)
        let scalars = Array(shown.unicodeScalars)
        var count = 0
        for index in scalars.indices where scalars[index].value == MushafFaceGaps.smallHighZero {
            XCTAssertEqual(given[index], face, "\(name): a sign left in a face that has no ink for it")
            if given[index] == face { count += 1 }
        }
        return count
    }

    func testTheSmallHighZeroShowsInEveryAyahThatHoldsIt() {
        let ayat = SeedBundle.quranAyahs()
        XCTAssertEqual(ayat.count, 6236)
        let holding = ayat.filter { MushafFaceGaps.holdsSmallHighZero($0.textArabic.unicodeScalars) }
        XCTAssertEqual(holding.map { "\($0.surahNumber):\($0.ayahNumber)" }, Self.ayatWithTheSmallHighZero)
        XCTAssertEqual(holding.map { signs(in: $0.textArabic) }.reduce(0, +), 25)

        let face = DIFont.mushafAmiriWord(scale: 1.15)
        var shownSigns = 0
        var lettersAfter: [String] = []
        for ayah in ayat {
            let name = "\(ayah.surahNumber):\(ayah.ayahNumber)"
            let text = ayah.textArabic
            // As `Text.ayah` draws it.
            let shown = MushafFaceGaps.showingSmallHighZero(AttributedString(text), in: face, stopsAtTheCarrier: true)
            // Drawing only: not a character added, removed or moved.
            XCTAssertEqual(Array(shown.unicodeScalars), Array(text.unicodeScalars), name)
            // The word that holds the sign is in Amiri Quran from its start to
            // the sign, which in every ayah sits on an alif: the letters after
            // that alif join nothing before them and stay in the mushaf face,
            // as does every other word.
            let scalars = Array(text.unicodeScalars)
            var expected = Array(repeating: false, count: scalars.count)
            var start = 0
            while start < scalars.count {
                var end = start
                while end < scalars.count, !scalars[end].properties.isWhitespace { end += 1 }
                if let sign = scalars[start..<end].firstIndex(where: { $0.value == MushafFaceGaps.smallHighZero }) {
                    XCTAssertEqual(scalars[sign - 1].value, 0x0627, name)
                    for index in start...sign { expected[index] = true }
                    if sign + 1 < end { lettersAfter.append(name) }
                }
                start = end + 1
            }
            let given = faces(of: shown)
            XCTAssertEqual(given.map { $0 != nil }, expected, name)
            XCTAssertTrue(given.allSatisfy { $0 == nil || $0 == face }, name)
            shownSigns += signsIn(shown, face: face, name)
        }
        XCTAssertEqual(shownSigns, 25)
        XCTAssertEqual(lettersAfter, Self.ayatWithLettersAfterTheSign)
        // The book helper, unasked, still leaves every ayah alone.
        XCTAssertTrue(ayat.allSatisfy { MushafFaceGaps.spans(in: $0.textArabic.unicodeScalars).isEmpty })
    }

    func testTheSmallHighZeroShowsInTheTafsirUnderAnAyah() {
        let place = BookTextPlace.quranReader
        XCTAssertTrue(place.showsSmallHighZero)
        XCTAssertFalse(place.followsBookRules)
        // A run that opens with the sign takes the space before it; the
        // tafsir's other marks are drawn as before.
        XCTAssertTrue(place.givesTheSpaceBefore("\u{06DF}"))
        XCTAssertFalse(place.givesTheSpaceBefore("\u{0615}"))
        XCTAssertFalse(place.givesTheSpaceBefore("\u{0627}"))
        XCTAssertTrue(BookTextPlace.book.givesTheSpaceBefore("\u{0615}"))
        XCTAssertTrue(BookTextPlace.hadith.givesTheSpaceBefore("\u{0615}"))
        XCTAssertFalse(BookTextPlace.other.givesTheSpaceBefore("\u{06DF}"))

        let entries = SeedBundle.quranTafsir().filter { MushafFaceGaps.holdsSmallHighZero($0.text.unicodeScalars) }
        XCTAssertEqual(entries.count, 75)
        XCTAssertEqual(entries.map { signs(in: $0.text) }.reduce(0, +), 95)
        var laidOut = 0
        var shownSigns = 0
        for entry in entries {
            let name = "\(entry.editionID) \(entry.surahNumber):\(entry.ayahStart)"
            let page = BookPageFormatter.format(
                entry.text,
                quranCheck: SurahReaderViewModel.quranCheck(forTafsirEdition: entry.editionID)
            )
            var mushaf: [String] = []
            var urdu: [String] = []
            for block in page.blocks {
                switch block {
                case .quran(let text), .arabic(let text):
                    mushaf.append(text)
                case .heading(let text), .verse(let text), .caption(let text), .separator(let text):
                    urdu.append(text)
                case .table(let rows):
                    urdu += rows.joined()
                case .paragraph(let runs):
                    for run in runs {
                        if (run.isQuranic || run.isArabic) && !page.isContents {
                            mushaf.append(run.text)
                        } else {
                            urdu.append(run.text)
                        }
                    }
                }
            }
            urdu += page.footnotes
            for text in mushaf where MushafFaceGaps.holdsSmallHighZero(text.unicodeScalars) {
                let shown = MushafFaceGaps.filling(
                    AttributedString(text), scale: 0.72,
                    showsSmallHighZero: place.showsSmallHighZero, stopsAtTheCarrier: place.stopsAtTheCarrier
                )
                XCTAssertEqual(Array(shown.unicodeScalars), Array(text.unicodeScalars), name)
                laidOut += signs(in: text)
                shownSigns += signsIn(shown, face: DIFont.mushafAmiriWord(scale: 0.72), name)
            }
            for text in urdu where MushafFaceGaps.holdsSmallHighZero(text.unicodeScalars) {
                XCTAssertTrue(BookTextDrawing.needsDressing(text, place: place), name)
                let shown = BookTextDrawing.dressing(AttributedString(text), place: place, scale: 1)
                XCTAssertEqual(Array(shown.unicodeScalars), Array(text.unicodeScalars), name)
                laidOut += signs(in: text)
                shownSigns += signsIn(shown, face: DIFont.urduAmiriWord(scale: 1), name)
            }
        }
        // Every sign of the tafsir is laid out, and drawn in a face that has it.
        XCTAssertEqual(laidOut, 95)
        XCTAssertEqual(shownSigns, laidOut)
    }

    func testFillingKeepsTheTextAndItsLinksAndChangesOnlyTheGaps() throws {
        // U+06DD and the digit after it are one character, and change face together.
        let original = "قوم \u{06DD}\u{0661}\u{0662} پھول (عند)"
        var linked = AttributedString(original)
        let url = try XCTUnwrap(URL(string: "book-link:3"))
        linked.link = url

        let filled = MushafFaceGaps.filling(linked, scale: 1)
        var text = String.UnicodeScalarView()
        text.append(contentsOf: filled.unicodeScalars)
        XCTAssertEqual(Array(text), Array(original.unicodeScalars))

        var signs = String.UnicodeScalarView()
        var urdu = String.UnicodeScalarView()
        let scalars = filled.unicodeScalars
        var index = scalars.startIndex
        while index < scalars.endIndex {
            let next = scalars.index(after: index)
            let part = filled[index..<next]
            XCTAssertEqual(part.link, url)
            if let face = part[FontKey.self] {
                if face == DIFont.mushafSigns(scale: 1) || face == DIFont.mushafMarker(scale: 1) {
                    signs.append(scalars[index])
                } else if face == DIFont.mushafUrduWord(scale: 1) {
                    urdu.append(scalars[index])
                } else {
                    XCTFail("an unexpected face")
                }
            }
            index = next
        }
        XCTAssertEqual(String(signs), "\u{06DD}\u{0661}\u{0662}()")
        XCTAssertEqual(String(urdu), "پھول")
    }

    /// The lists are what the bundled face really leaves blank.
    func testTheListsMatchTheBundledFace() {
        AppFonts.registerBundledFonts()
        let mushaf = CTFontCreateWithName(AppFonts.quranArabicName as CFString, 20, nil)
        let candidates = Array(UInt32(0x21)...0x7E) + Array(UInt32(0x600)...0x6FF) + Array(UInt32(0x2010)...0x2027)
        var blank = Set<UInt32>()
        for value in candidates {
            guard let scalar = Unicode.Scalar(value) else { continue }
            switch scalar.properties.generalCategory {
            case .format, .lineSeparator, .paragraphSeparator: continue
            default: break
            }
            var character = UniChar(value)
            var glyph = CGGlyph()
            guard CTFontGetGlyphsForCharacters(mushaf, &character, &glyph, 1) else { continue }
            if CTFontCreatePathForGlyph(mushaf, glyph, nil)?.isEmpty ?? true { blank.insert(value) }
        }
        let leftBlank: Set<UInt32> = [0x067C, 0x069A, 0x06BC, 0x06DF]
        XCTAssertEqual(blank, MushafFaceGaps.signs.union(MushafFaceGaps.letters).union(leftBlank))

        let amiri = CTFontCreateWithName(AppFonts.generalArabicName as CFString, 20, nil)
        for value in MushafFaceGaps.signs.subtracting([0x2010, 0x2011]) {
            var character = UniChar(value)
            var glyph = CGGlyph()
            XCTAssertTrue(CTFontGetGlyphsForCharacters(amiri, &character, &glyph, 1), String(value, radix: 16))
            XCTAssertFalse(CTFontCreatePathForGlyph(amiri, glyph, nil)?.isEmpty ?? true, String(value, radix: 16))
        }
    }
}
