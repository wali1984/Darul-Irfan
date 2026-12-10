import XCTest
@testable import DarulIrfan

/// Topics' related works show the search's snippet as plain text: the match
/// markers the search puts around matched words must not reach the screen.
/// The iOS twin of Android's TopicRules.withoutMarks.
final class SearchSnippetPlainTextTests: XCTestCase {
    private let open = String(Unicode.Scalar(UInt32(0x2039))!)
    private let close = String(Unicode.Scalar(UInt32(0x203A))!)

    func testASnippetFromTheSearchLosesItsMarkers() throws {
        let marked = try XCTUnwrap(SearchSnippet.make(from: "remembrance of the heart brings light", terms: ["heart"]))
        XCTAssertTrue(marked.contains(open), "the search marks its match")
        let plain = SearchSnippetFormatter.plainText(from: marked)
        XCTAssertFalse(plain.contains(open))
        XCTAssertFalse(plain.contains(close))
        XCTAssertEqual(plain, "remembrance of the heart brings light")
    }

    func testEveryMarkerGoesEvenWhenTheyDoNotPair() {
        let raw = "a " + open + "b" + close + " c " + open + "d " + close + close
        XCTAssertEqual(SearchSnippetFormatter.plainText(from: raw), "a b c d ")
    }

    func testOtherTextIsLeftExactlyAsItIs() {
        let raw = "a <b> c « d » e ..."
        XCTAssertEqual(SearchSnippetFormatter.plainText(from: raw), raw)
        XCTAssertEqual(SearchSnippetFormatter.plainText(from: ""), "")
    }
}
