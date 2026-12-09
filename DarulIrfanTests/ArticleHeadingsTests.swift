import XCTest
@testable import DarulIrfan

/// A page's own headings (`<h2>`, `<h3>` in its markup) are drawn as
/// headings: the Silsila's biographies of 8 December 2026 have them, the
/// site's pages have none. Android has the same rule (LibraryHeadingsTest).
final class ArticleHeadingsTests: XCTestCase {
    func testHeadingsAreReadFromTheMarkup() {
        XCTAssertEqual(
            LibraryHTMLText.headings(fromHTML: "<h2>History &amp; Tradition</h2><p>x</p><h3 class=\"a\">A  <em>b</em>\n c</h3>"),
            ["History & Tradition", "A b c"]
        )
        XCTAssertEqual(LibraryHTMLText.headings(fromHTML: "<p>No heading</p>"), [])
        XCTAssertEqual(LibraryHTMLText.headings(fromHTML: nil), [])
        XCTAssertEqual(LibraryHTMLText.headingParagraphs(["One", "Text.", "Two"], html: "<h2>One</h2><p>Text.</p><h3>Two</h3>"), [0, 2])
        XCTAssertEqual(LibraryHTMLText.headingParagraphs(["One", "Two"], html: "<p>One</p><p>Two</p>"), [])
    }

    func testTheSilsilaPagesShowTheirHeadings() throws {
        let pages = [
            ("page-silsila-naqshbandia-owaisiah", "History and Spiritual Tradition", 10),
            ("page-hazrat-ameer-abdul-qadeer-awan", "Early Life and Education", 7),
            ("page-hazrat-ameer-muhammad-akram-awan", "Spiritual Training and Guidance", 5),
        ]
        for (id, first, count) in pages {
            let item = try XCTUnwrap(SeedBundle.libraryItem(id: id), id)
            let parts = LibraryHTMLText.articleParagraphs(plain: item.bodyPlainText, html: item.bodyHtml)
            let marked = LibraryHTMLText.headingParagraphs(parts, html: item.bodyHtml)
            XCTAssertEqual(marked.count, count, id)
            XCTAssertEqual(LibraryHTMLText.headings(fromHTML: item.bodyHtml).count, count, id)
            XCTAssertEqual(marked.min().map { parts[$0] }, first, id)
            if id == "page-silsila-naqshbandia-owaisiah" {
                // The book list stays one paragraph, a line to a book.
                XCTAssertTrue(parts.contains { part in
                    let lines = part.components(separatedBy: "\n")
                    return lines.count == 3 && lines.allSatisfy { $0.hasPrefix("\u{2022} ") }
                })
            }
        }
        // A page from the site has no headings.
        let site = try XCTUnwrap(SeedBundle.libraryItem(id: "what-is-tasawwuf"))
        let parts = LibraryHTMLText.articleParagraphs(plain: site.bodyPlainText, html: site.bodyHtml)
        XCTAssertEqual(LibraryHTMLText.headingParagraphs(parts, html: site.bodyHtml), [])
    }
}
