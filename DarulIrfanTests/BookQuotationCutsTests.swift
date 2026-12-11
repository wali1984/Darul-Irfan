import XCTest
@testable import DarulIrfan

/// Quotations as the books print them (10 December 2026): a quotation cut
/// where the book leaves words out with a run of dots, each piece checked on
/// its own, the dots staying the book's; and a quotation beside its
/// translation whose words the mushaf confirms, set in the Qur'an face from
/// its first Arabic word to its citation. The same vectors hold on Android
/// (BookQuotationCutsTest) and on desktop.
final class BookQuotationCutsTests: XCTestCase {
    private static let tareeq = "uploads-books-tareeq-e-saluk-fi-adab-e-shayuk"
    private static let shipped: [BookPage] = SeedBundle.bookPages()

    private func laidOut(_ bookID: String, _ number: Int) throws -> BookPageFormatter.Page {
        let page = try XCTUnwrap(Self.shipped.first { $0.bookID == bookID && $0.page == number }, "\(bookID) p\(number)")
        return BookPageFormatter.format(page: page)
    }

    private func onePage(_ text: String, layout: String) -> BookPageFormatter.Page {
        BookPageFormatter.format(page: BookPage(bookID: "test", page: 1, text: text, blocks: 1, unresolvedBlocks: 0, layout: layout))
    }

    /// One Arabic quotation laid out on a page of its own.
    private func quotation(_ text: String) -> [String] {
        onePage(text, layout: "a").blocks.map(kind)
    }

    /// One table on a page of its own, its rows' cells parted by " | ".
    private func table(_ rows: String...) throws -> (rows: [[String]], quotes: [Range<Int>?]) {
        let page = onePage(rows.joined(separator: "\n"), layout: "t")
        XCTAssertEqual(page.blocks.count, 1)
        return (rows: try XCTUnwrap(tableRows(page.blocks.first)), quotes: page.quotes(ofTableAt: 0))
    }

    /// The tables of a page, each with its rows' quotations.
    private func tables(_ page: BookPageFormatter.Page) -> [(rows: [[String]], quotes: [Range<Int>?])] {
        page.blocks.indices.compactMap { index in
            tableRows(page.blocks[index]).map { (rows: $0, quotes: page.quotes(ofTableAt: index)) }
        }
    }

    private func tableRows(_ block: BookPageFormatter.Block?) -> [[String]]? {
        guard case .table(let rows)? = block else { return nil }
        return rows
    }

    private func quoted(_ cell: String, _ range: Range<Int>?) -> String? {
        guard let range else { return nil }
        return String(decoding: Array(cell.utf16)[range], as: UTF16.self)
    }

    /// The text without the white space the formatter parts words at.
    private func unspaced(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { !$0.properties.isWhitespace }))
    }

    private func kind(_ block: BookPageFormatter.Block) -> String {
        switch block {
        case .quran(let text): return "Quran: " + text
        case .arabic(let text): return "Arabic: " + text
        default: return "\(block)"
        }
    }

    // MARK: A quotation cut where the book leaves words out

    func testTheDotsBetweenTwoConfirmedPiecesStayTheBooks() throws {
        let expected = ["Quran: واذ قال موسیٰ لقومہٖ", "Arabic: .........", "Quran: فذبحوھا وما کادوا یفعلوٌن۔"]
        XCTAssertEqual(quotation("واذ قال موسیٰ لقومہٖ ......... فذبحوھا وما کادوا یفعلوٌن۔"), expected)
        // The shipped page is laid out the same.
        let shipped = try laidOut("asrar-2-ur", 61).blocks.map(kind)
        XCTAssertTrue(shipped.indices.contains { shipped[$0...].starts(with: expected) }, "\(shipped)")
    }

    func testAShortPieceAfterTheDotsStaysTheBooks() {
        // 3:15 ... 3:17: two words are too few for the mushaf to confirm.
        XCTAssertEqual(
            quotation("قل اؤنبّئکم بخیر من ذالکم ........ والمستغفرین بالاسحار"),
            ["Quran: قل اؤنبّئکم بخیر من ذالکم", "Arabic: ........ والمستغفرین بالاسحار"]
        )
    }

    func testACommentaryAfterTheDotsStaysTheBooks() {
        // Ibn Kathir's words after the ayah, and his citation, are not the Qur'an.
        XCTAssertEqual(
            quotation("قَالَ اجْعَلْنِی عَلٰی خَزَائِنِ الْاَرْضِ ....... مَدَحَ نَفْسَه، وَیَجُوْزُ لِلرَّجُلِ ذٰلِکَ اِذَا جَهِلَ اَمْرَه، لِلْحَاجَةِ. (تفسیر ابن کثیر ۲:۴۸۲)"),
            [
                "Quran: قَالَ اجْعَلْنِی عَلٰی خَزَائِنِ الْاَرْضِ",
                "Arabic: ....... مَدَحَ نَفْسَه، وَیَجُوْزُ لِلرَّجُلِ ذٰلِکَ اِذَا جَهِلَ اَمْرَه، لِلْحَاجَةِ. (تفسیر ابن کثیر ۲:۴۸۲)",
            ]
        )
        XCTAssertEqual(
            quotation("وَاُلْقِیَ السَّحَرَةُ سَاجِدِیْنَ ... الخ فَلَمَا رَفَعُوْا رُئُوْسَهُمْ حَتّٰی رَاَوْا الْجَنَّةَ وَالنَّارَ وَثَوَابَ اَهْلِهَا ..... الخ. (ابن کثیر ۲: ۲۳۷)"),
            [
                "Quran: وَاُلْقِیَ السَّحَرَةُ سَاجِدِیْنَ",
                "Arabic: ... الخ فَلَمَا رَفَعُوْا رُئُوْسَهُمْ حَتّٰی رَاَوْا الْجَنَّةَ وَالنَّارَ وَثَوَابَ اَهْلِهَا ..... الخ. (ابن کثیر ۲: ۲۳۷)",
            ]
        )
    }

    func testDotsTouchingAWordCutItThere() {
        XCTAssertEqual(
            quotation("مثلھم کمثل الذی استوقد نارًا........ لایرجعون۔"),
            ["Quran: مثلھم کمثل الذی استوقد نارًا", "Arabic: ........ لایرجعون۔"]
        )
        // The ellipsis sign and a row of Urdu full stops cut as dots do; two dots do not.
        XCTAssertTrue(quotation("مثلھم کمثل الذی استوقد نارًا … لایرجعون۔").first?.hasPrefix("Quran: ") == true)
        XCTAssertTrue(quotation("مثلھم کمثل الذی استوقد نارًا ۔۔۔ لایرجعون۔").first?.hasPrefix("Quran: ") == true)
        let twoDots = quotation("مثلھم کمثل الذی استوقد نارًا .. لایرجعون۔")
        XCTAssertEqual(twoDots.count, 1)
        XCTAssertTrue(twoDots.first?.hasPrefix("Arabic: ") == true)
    }

    func testNoWordOfAQuotationIsLostAndEachPieceKnowsItsPlace() throws {
        var quotations = 0
        var cut = 0
        for page in Self.shipped {
            var hidden = page
            hidden.text = BookPageFormatter.hidingUnreadable(page.text)
            guard let parts = BookPageFormatter.laidOutParts(of: hidden) else { continue }
            for part in parts where part.kind == .arabic {
                quotations += 1
                let laid = onePage(part.text, layout: "a")
                if laid.blocks.count > 1 { cut += 1 }
                var shown = ""
                for (index, block) in laid.blocks.enumerated() {
                    let text: String
                    switch block {
                    case .quran(let words), .arabic(let words): text = words
                    default:
                        XCTFail("\(page.bookID) p\(page.page): \(block)")
                        continue
                    }
                    shown += text
                    if let within = laid.cutQuotation(at: index) {
                        let whole = Array(within.whole.utf16)
                        let piece = Array(text.utf16)
                        XCTAssertTrue(within.start + piece.count <= whole.count
                                      && Array(whole[within.start..<within.start + piece.count]) == piece,
                                      "\(page.bookID) p\(page.page)")
                    }
                }
                XCTAssertEqual(unspaced(part.text), unspaced(shown), "\(page.bookID) p\(page.page)")
            }
        }
        XCTAssertGreaterThan(quotations, 10_000)
        XCTAssertGreaterThan(cut, 100)
    }

    // MARK: A quotation beside its translation

    func testAConfirmedPairStartsAtItsFirstArabicWordAndStopsBeforeItsCitation() throws {
        let cell = "1- ونحن اقرب الیہ من حبل الورید (ق : ۱۶)"
        let pair = try table("\(cell) | اور ہم تمہاری شہ رگ سے بھی زیادہ تمہارے قریب ہیں۔")
        XCTAssertTrue(BookPageFormatter.isTranslationPairs(pair.rows))
        XCTAssertEqual(pair.quotes.count, 1)
        XCTAssertEqual(quoted(cell, pair.quotes.first ?? nil), "ونحن اقرب الیہ من حبل الورید")
        // A list's mark in Latin letters is the cell's own too.
        let roman = "i- واللہ ولی المومنین"
        let romanPair = try table("\(roman) | اور اللہ مومنوں کا ولی ہے")
        XCTAssertEqual(romanPair.quotes.count, 1)
        XCTAssertEqual(quoted(roman, romanPair.quotes.first ?? nil), "واللہ ولی المومنین")
    }

    func testTheShippedPairsAreQuotedRowByRow() throws {
        let numbered = tables(try laidOut(Self.tareeq, 62))
        XCTAssertEqual(numbered.count, 2)
        guard numbered.count == 2 else { return }
        let first = numbered[0]
        XCTAssertEqual(first.quotes.count, first.rows.count)
        XCTAssertEqual(
            first.rows.indices.map { quoted(first.rows[$0][0], $0 < first.quotes.count ? first.quotes[$0] : nil) },
            ["ونحن اقرب الیہ من حبل الورید", "وھو معکم این ما کنتم", nil]
        )
        // A saying whose first words are an ayah's: not the Qur'an, nothing quoted.
        XCTAssertTrue(BookPageFormatter.isTranslationPairs(numbered[1].rows))
        XCTAssertEqual(numbered[1].quotes, [])

        let cited = tables(try laidOut(Self.tareeq, 16))
        XCTAssertTrue(cited.allSatisfy { $0.quotes.count == 1 })
        XCTAssertEqual(
            cited.map { quoted($0.rows[0][0], $0.quotes.first ?? nil) },
            ["واسبغ علیکم نعمه ظاهرة و باطنة", "اذ بعث فیهم رسولا من انفسهم یتلوا علیهم ایته ویزکّیهم و یعلمهم الکتاب والحکمة"]
        )
    }

    func testACitationIsLeftOutOnlyAtTheEnd() throws {
        XCTAssertEqual(try table("واسبغ علیکم نعمه (لقمان) ظاهرة و باطنة | اس نے اپنی تمام نعمتیں تمہارے اوپر پوری کیں").quotes, [])
        let cell = "واسبغ علیکم نعمه ظاهرة و باطنة (لقمان)"
        let pair = try table("\(cell) | اس نے اپنی تمام نعمتیں تمہارے اوپر پوری کیں")
        XCTAssertEqual(pair.quotes.count, 1)
        XCTAssertEqual(quoted(cell, pair.quotes.first ?? nil), "واسبغ علیکم نعمه ظاهرة و باطنة")
    }

    func testAPairTheMushafDoesNotConfirmStaysAsPrinted() throws {
        // 96:19 is two words: too few to confirm.
        XCTAssertEqual(try table("واسجدو اقترب | اسکے حضور پیشانی رکھ دے").quotes, [])
        // A hadith.
        XCTAssertEqual(try table("انما الاعمال بالنیات | اعمال کا دارومدار نیتوں پر ہے").quotes, [])
    }

    func testAContentsTableOrALessonIsNeverQuoted() throws {
        // A section named by an ayah's words, on a contents page.
        let contents = try laidOut("uploads-books-naqoosh-e-haq", 6)
        XCTAssertTrue(contents.isContents)
        XCTAssertTrue(BookPageFormatter.isQuranQuotation("بل وجدنا آباءنا کذلک یفعلون", check: .letters))
        XCTAssertTrue(tables(contents).allSatisfy { $0.quotes.isEmpty })
        // An Arabic lesson's sentences: one is the Qur'an's words (p204's own string), one not quite (لَکَ for لَكِ).
        for number in [204, 205] {
            let lesson = tables(try laidOut("book-ocr-hasht-roza-course", number))
            XCTAssertFalse(lesson.isEmpty, "p\(number)")
            XCTAssertTrue(lesson.allSatisfy { !BookPageFormatter.isTranslationPairs($0.rows) && $0.quotes.isEmpty }, "p\(number)")
        }
        XCTAssertTrue(BookPageFormatter.isQuranQuotation("وَهُوَ عَلٰى كُلِّ شَىْءٍ قَدِيْرٌ", check: .letters))
    }
}
