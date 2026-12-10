import XCTest
@testable import DarulIrfan

/// Pages set as printed (10 December 2026): a book's front pages centred, a
/// poem's title over its verse, a row of stars as a section break, a
/// quotation over its translation, a verse line cut in two halves rather
/// than leaving a word alone, and an article's credit set apart. The same
/// rules hold on Android (BookFormattingPassTest) and on desktop
/// (scripts/book-formatting-pass.test.mjs).
final class BookFormattingPassTests: XCTestCase {
    private static let books: Set<String> = [
        "asrar-1-en",
        "book-ocr-bai-at-kiya-hai",
        "book-ocr-dil-darwaza",
        "book-ocr-hasht-roza-course",
        "tafaseer-parah-10",
        "uploads-books-rah-nawerd-e-shauk-2",
        "uploads-books-tareeq-e-saluk-fi-adab-e-shayuk",
    ]
    private static let shipped: [BookPage] = SeedBundle.bookPages().filter { books.contains($0.bookID) }

    private func page(_ bookID: String, _ number: Int) throws -> BookPage {
        try XCTUnwrap(Self.shipped.first { $0.bookID == bookID && $0.page == number }, "\(bookID) p\(number)")
    }

    private func laidOut(_ bookID: String, _ number: Int) throws -> BookPageFormatter.Page {
        BookPageFormatter.format(page: try page(bookID, number))
    }

    // MARK: Section breaks

    func testARowOfStarsOrARuleIsASectionBreak() {
        for text in ["*****", "*******", "* * *", "☆ ☆ ☆", "☆☆☆☆☆☆☆☆☆☆☆☆", "O-----O-----O", "O..........O..........O", "-----", "☆......☆......☆"] {
            XCTAssertTrue(BookPageFormatter.isSectionBreak(text), text)
        }
        for text in ["", "**", "----", ".....", "...", "1990", "*a*", "۔۔۔", "O", "(1)"] {
            XCTAssertFalse(BookPageFormatter.isSectionBreak(text), text)
        }
    }

    func testTheBreaksOfTheShippedBooksAreSeparatorsKeepingTheirSigns() throws {
        let fatihah = try laidOut("asrar-1-en", 1)
        XCTAssertTrue(fatihah.blocks.contains(.separator("*****")))
        XCTAssertFalse(fatihah.blocks.contains { block in
            if case .paragraph(let runs) = block { return runs.contains { $0.text.contains("*****") } }
            return false
        })
        let letter = try laidOut("uploads-books-rah-nawerd-e-shauk-2", 164)
        XCTAssertEqual(letter.blocks.last, .separator("O-----O-----O"))
    }

    // MARK: Title pages

    func testABooksFrontPagesAreTitlePages() throws {
        XCTAssertTrue(try laidOut("book-ocr-bai-at-kiya-hai", 2).isTitlePage, "title page")
        XCTAssertTrue(try laidOut("book-ocr-bai-at-kiya-hai", 3).isTitlePage, "printing details")
        XCTAssertTrue(try laidOut("uploads-books-tareeq-e-saluk-fi-adab-e-shayuk", 3).isTitlePage, "title page")
        XCTAssertTrue(try laidOut("tafaseer-parah-10", 3).isTitlePage, "printing details")
    }

    func testTextPagesAreNotTitlePages() throws {
        XCTAssertFalse(try laidOut("book-ocr-bai-at-kiya-hai", 5).isTitlePage, "the text begins")
        XCTAssertFalse(try laidOut("asrar-1-en", 1).isTitlePage, "an Asrar book opens with its surah")
        // The end of a foreword carried from the page before, a couplet and a signature.
        XCTAssertFalse(try laidOut("tafaseer-parah-10", 6).isTitlePage)
    }

    func testATitlePageCentresEveryBlock() throws {
        let title = try laidOut("book-ocr-bai-at-kiya-hai", 2)
        XCTAssertEqual(title.blocks.indices.filter { title.centres($0) }, Array(title.blocks.indices))
        let text = try laidOut("book-ocr-bai-at-kiya-hai", 5)
        XCTAssertTrue(text.blocks.indices.allSatisfy { !text.centres($0) })
    }

    func testAPoemsTitleIsCentredOverItsVerse() throws {
        let poem = try laidOut("book-ocr-dil-darwaza", 13)
        let headings = poem.blocks.indices.filter { index in
            if case .heading = poem.blocks[index], index + 1 < poem.blocks.count, case .verse = poem.blocks[index + 1] { return true }
            return false
        }
        XCTAssertFalse(headings.isEmpty)
        XCTAssertFalse(poem.isTitlePage)
        for index in headings { XCTAssertTrue(poem.centres(index)) }
        let page = BookPageFormatter.Page(isContents: false, blocks: [.heading("عنوان"), .paragraph([.init(text: "متن", isQuranic: false)])])
        XCTAssertFalse(page.centres(0), "a heading over prose stays where it begins")
    }

    // MARK: Translation pairs

    func testAQuotationBesideItsTranslationIsAPair() throws {
        XCTAssertTrue(BookPageFormatter.isTranslationPairs([["واسبغ علیکم نعمه ظاهرة و باطنة (لقمان)", "اس نے اپنی تمام نعمتیں تمہارے اوپر پوری کیں۔ ظاہری بھی اور باطنی بھی"]]))
        let page = try laidOut("uploads-books-tareeq-e-saluk-fi-adab-e-shayuk", 16)
        let tables = page.blocks.compactMap { block -> [[String]]? in
            if case .table(let rows) = block { return rows }
            return nil
        }
        XCTAssertEqual(tables.count, 2)
        XCTAssertTrue(tables.allSatisfy(BookPageFormatter.isTranslationPairs))
    }

    func testATableOfWordsOrNumbersIsNoPair() throws {
        // A lesson's words with their meanings, two to a row.
        XCTAssertFalse(BookPageFormatter.isTranslationPairs([["دَخَلَ وہ داخل ہوا", "شَرِبَ اُس نے پیا"], ["سَمِعَ اس نے سنا", "کَتَبَ اس نے لکھا"]]))
        let lesson = try laidOut("book-ocr-hasht-roza-course", 197)
        var tables = 0
        for case .table(let rows) in lesson.blocks {
            tables += 1
            XCTAssertFalse(BookPageFormatter.isTranslationPairs(rows), "\(rows)")
        }
        XCTAssertGreaterThan(tables, 0)
        XCTAssertFalse(BookPageFormatter.isTranslationPairs([["پیش لفظ", "15"], ["پس منظر", "21"]]))
        XCTAssertFalse(BookPageFormatter.isTranslationPairs([["ایک", "دو", "تین"]]))
        XCTAssertFalse(BookPageFormatter.isTranslationPairs(Array(repeating: ["وقل رب زدنی علما", "اے میرے رب میرے علم میں اضافہ کر"], count: 4)))
    }

    // MARK: Verse

    func testALongVerseLineIsCutAtTheSpaceNearestItsMiddle() {
        XCTAssertEqual(BookPageFormatter.verseHalves("aa bb cc dd"), ["aa bb", "cc dd"])
        XCTAssertEqual(BookPageFormatter.verseHalves("aaaa b c"), ["aaaa", "b c"])
        XCTAssertEqual(BookPageFormatter.verseHalves("word"), ["word"])
        let line = "لکھاں حمد خداوند تیری سوہنا جگ بنایا"
        let halves = BookPageFormatter.verseHalves(line)
        XCTAssertEqual(halves.count, 2)
        XCTAssertEqual(halves.joined(separator: " "), line, "no word is lost or moved")
        XCTAssertTrue(halves.allSatisfy { $0.contains(" ") }, "no word stands alone: \(halves)")
    }

    // MARK: Article credit

    func testATranslatedSpeechHasItsCreditSetApart() {
        let english = ["Translated Speech of", "His Eminence Ameer Muhammad Akram Awan", "Shaikh Silsilah Naqshbandiah Owaisiah",
                       "The Message of Incessant Endeavour in Practical Life", "Langar Makhdoom", "14 October 1987",
                       "We belong to a Sufi Order; therefore, most of our speeches and writings deal with the subject of Allah's Zikr."]
        let credit = BookPageFormatter.articleCredit(english)
        XCTAssertEqual(credit.lines, Array(english[..<6]))
        XCTAssertEqual(credit.rest, [english[6]])

        // One paragraph of lines, as an article's markup has it.
        let urdu = ["حضرت امیر محمد اکرم اعوان رحمۃ اللہ علیہ\nشیخ سلسلۂ نقشبندیہ اویسیہ\nکے خطاب کے انگریزی ترجمے کا اردو ترجمہ\n17 جولائی 2002\nاللہ تعالیٰ فرماتا ہے:\nبیعت کیا ہے؟", "دوسرا پیراگراف۔"]
        let urduCredit = BookPageFormatter.articleCredit(urdu)
        XCTAssertEqual(urduCredit.lines.count, 4, "the date, not the line that introduces a quotation")
        XCTAssertEqual(urduCredit.rest, ["اللہ تعالیٰ فرماتا ہے:\nبیعت کیا ہے؟", "دوسرا پیراگراف۔"])
    }

    func testAnArticleThatDoesNotOpenWithACreditIsWhole() {
        let text = ["History and Spiritual Tradition", "The Naqshbandia Order took shape in Bukhara."]
        let credit = BookPageFormatter.articleCredit(text)
        XCTAssertTrue(credit.lines.isEmpty)
        XCTAssertEqual(credit.rest, text)
        // An epigraph longer than a title stays in the text.
        let epigraph = ["Translated Speech of", "His Eminence Ameer Muhammad Akram Awan", "Shaikh Silsilah Naqshbandiah Owaisiah",
                        "Verily, in the remembrance of Allah, do hearts find rest (13: 28)", "Human beings have been blessed."]
        XCTAssertEqual(BookPageFormatter.articleCredit(epigraph).lines.count, 3)
    }

    func testTheCreditIsACentredPageOfItsOwn() {
        let page = BookPageFormatter.articleCreditPage(["Translated Speech of", "His Eminence Ameer Muhammad Akram Awan",
                                                       "Shaikh Silsilah Naqshbandiah Owaisiah", "...of the poor and the rich", "17th July 2002"])
        XCTAssertTrue(page.isTitlePage)
        XCTAssertEqual(page.blocks, [
            .caption("Translated Speech of\nHis Eminence Ameer Muhammad Akram Awan\nShaikh Silsilah Naqshbandiah Owaisiah"),
            .heading("...of the poor and the rich"),
            .caption("17th July 2002"),
            .separator(""),
        ])
    }
}
