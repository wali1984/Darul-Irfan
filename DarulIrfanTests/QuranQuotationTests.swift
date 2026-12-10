import Foundation
import XCTest
@testable import DarulIrfan

/// Whether Arabic quoted in a book is the Qur'an (`QuranQuotation`), held to
/// `Fixtures/quran-quotation-vectors.json`: word lists taken from the packaged
/// books and mushaf, each with its answer, that the desktop app is tested on
/// too. Each rule is also shown on the mushaf's own words, found where they
/// stand. Every word here is read from the packaged files.
final class QuranQuotationTests: XCTestCase {

    private struct Vector: Decodable {
        var words: [String]
        var expect: Bool
        var kind: String
    }

    /// Every form of alif, and the hamza with the two letters that seat it.
    private static let alif: [UInt32] = [0x0627, 0x0623, 0x0625, 0x0622, 0x0671, 0x0672, 0x0673]
    private static let hamza: [UInt32] = [0x0621, 0x0626, 0x0624]

    /// The mushaf in reading order, and each of its ayat as its words.
    private static let ayat: [QuranAyah] = SeedBundle.quranAyahs().sorted {
        ($0.surahNumber, $0.ayahNumber) < ($1.surahNumber, $1.ayahNumber)
    }
    private static let ayahWords: [[String]] = ayat.map { ayah in
        ayah.textArabic.unicodeScalars
            .split(whereSeparator: { $0.properties.isWhitespace })
            .map { String(Substring($0)) }
    }

    // MARK: - The vectors

    func testEveryWordListOfTheVectorsGetsItsAnswer() throws {
        try requireMushaf()
        let vectors = try loadVectors()
        var wrong: [String] = []
        for vector in vectors where confirms(vector.words) != vector.expect {
            wrong.append("\(vector.kind): \(shown(vector.words))")
        }
        XCTAssertEqual(wrong, [])
    }

    func testTheVectorsHoldEachKindWithOneAnswer() throws {
        let vectors = try loadVectors()
        XCTAssertEqual(vectors.count, 4_802)
        var counts: [String: Int] = [:]
        var answers: [String: Set<Bool>] = [:]
        for vector in vectors {
            XCTAssertFalse(vector.words.isEmpty || vector.words.contains(""), vector.kind)
            counts[vector.kind, default: 0] += 1
            answers[vector.kind, default: []].insert(vector.expect)
        }
        let expected: [String: (count: Int, answer: Bool)] = [
            "current": (420, true), "newly": (2_670, true), "review": (263, true),
            "ending-rule-ayah-end": (9, true), "alif": (120, true), "small-alif": (80, true),
            "hamza-seat": (56, true), "drop-foreign": (60, true),
            "urdu-tail": (1, false), "ending-rule": (3, false), "ending-rule-mid-ayah": (200, false),
            "trailing": (120, false), "book-refused": (400, false), "urdu-prose": (200, false),
            "near-miss": (200, false),
        ]
        XCTAssertEqual(Set(counts.keys), Set(expected.keys))
        for (kind, entry) in expected {
            XCTAssertEqual(counts[kind], entry.count, kind)
            XCTAssertEqual(answers[kind], Set([entry.answer]), kind)
        }
        XCTAssertEqual(vectors.filter { $0.expect }.count, 3_678)
    }

    /// Letter for letter the check is the one the phones had; the three ways
    /// together are the check.
    func testLetterForLetterIsTheCheckAsBeforeAndTheThreeWaysTogetherAreTheCheck() throws {
        try requireMushaf()
        // The vectors were made with the earlier check's answers: it
        // confirmed the "current" kind only.
        let vectors = try loadVectors()
        var wrong: [String] = []
        for vector in vectors {
            let asBefore = found(vector.words, .letters)
            let anyWay = asBefore || found(vector.words, .withoutAlif) || found(vector.words, .withoutAlifOrHamza)
            if asBefore != (vector.kind == "current") || confirms(vector.words) != anyWay {
                wrong.append("\(vector.kind): \(shown(vector.words))")
            }
        }
        XCTAssertEqual(wrong, [])
        // Words of an ayah as written, and without their vowel marks.
        let six = passage(6) { isLong($0) }
        let words = try XCTUnwrap(six)
        XCTAssertTrue(found(words, .letters))
        XCTAssertTrue(found(words.map { withoutMarks($0) }, .letters))
        // Two words are never enough.
        XCTAssertFalse(confirms(Array(words.prefix(2))))
        // Three words that end on a word of one letter, as the mushaf divides
        // them, are compared as they stand.
        let three = passage(3) { run in
            letters(of: run[2]).count == 1 && run.prefix(2).allSatisfy { letters(of: $0).count >= 2 }
        }
        let short = try XCTUnwrap(three)
        XCTAssertTrue(found(short, .letters))
        // A leading waw written apart from its word is joined to it again.
        let four = passage(4) { run in isLong(run) && leadingWaw(run[1]) != nil }
        let apart = try XCTUnwrap(four)
        let split = try XCTUnwrap(leadingWaw(apart[1]))
        XCTAssertTrue(found([apart[0], split.waw, split.rest] + Array(apart[2...]), .letters))
    }

    // MARK: - The rules

    func testAnAlifTakenOutOrAddedIsComparedLetterForLetterOnly() throws {
        try requireMushaf()
        let five = passage(5) { run in isLong(run) && run.filter { has($0, 0x0627) }.count >= 2 }
        let words = try XCTUnwrap(five)
        XCTAssertTrue(found(words, .letters) && found(words, .withoutAlif) && found(words, .withoutAlifOrHamza))
        let bare = lacking(words, Self.alif)
        XCTAssertFalse(found(bare, .letters))
        XCTAssertTrue(found(bare, .withoutAlif) && found(bare, .withoutAlifOrHamza) && confirms(bare))
        // The exact check, for the tafsir, still compares letter for letter.
        XCTAssertTrue(QuranQuotation.isVerified(words, check: .exact))
        XCTAssertFalse(QuranQuotation.isVerified(bare, check: .exact))
        for form in Self.alif {
            let label = String(format: "U+%04X", form)
            let letter = try XCTUnwrap(Unicode.Scalar(form), label)
            var added = words
            added[2].unicodeScalars.append(letter)
            XCTAssertFalse(found(added, .letters), label)
            XCTAssertTrue(found(added, .withoutAlif) && found(added, .withoutAlifOrHamza) && confirms(added), label)
        }
    }

    func testTheSmallAlifIsAMarkNoWayComparesWrittenFullOnlyTheWaysWithoutAlifFindTheWords() throws {
        try requireMushaf()
        let five = passage(5) { run in isLong(run) && run.contains { has($0, 0x0670) } }
        let words = try XCTUnwrap(five)
        XCTAssertTrue(found(replacing(words, 0x0670, with: nil), .letters))
        let full = replacing(words, 0x0670, with: 0x0627)
        XCTAssertFalse(found(full, .letters))
        XCTAssertTrue(found(full, .withoutAlif) && found(full, .withoutAlifOrHamza) && confirms(full))
    }

    func testTheHamzaAndTheLettersThatSeatItAreLeftOutByTheThirdWayAlone() throws {
        try requireMushaf()
        // A seat written as the hamza on its own, and the hamza left out.
        let cases: [(seat: UInt32, written: UInt32?)] = [(0x0626, 0x0621), (0x0624, 0x0621), (0x0621, nil)]
        for (seat, written) in cases {
            let label = String(format: "U+%04X", seat)
            let five = passage(5) { run in isLong(run) && run.contains { has($0, seat) } }
            let words = try XCTUnwrap(five, label)
            let moved = replacing(words, seat, with: written)
            XCTAssertFalse(found(moved, .letters), label)
            XCTAssertFalse(found(moved, .withoutAlif), label)
            XCTAssertTrue(found(moved, .withoutAlifOrHamza) && confirms(moved), label)
        }
    }

    func testAWordOfLettersTheMushafNeverWritesIsPassedOverInTheWaysWithoutAlif() throws {
        try requireMushaf()
        // The commonest such word of the du'as: alif aside, Urdu's own letters only.
        var mushaf = Set<UInt32>()
        for ayah in Self.ayat {
            for scalar in ayah.textArabic.unicodeScalars { mushaf.insert(scalar.value) }
        }
        let folded: Set<UInt32> = [0x06CC, 0x06A9, 0x06C1, 0x0648]
        let url = try XCTUnwrap(SeedBundle.url(forFile: "duas"), "duas.json is not bundled")
        let text = try String(contentsOf: url, encoding: .utf8)
        var counts: [String: Int] = [:]
        var order: [String] = []
        let pieces = text.unicodeScalars.split(whereSeparator: { $0.properties.isWhitespace || $0.value == 0x22 })
        for piece in pieces {
            let word = String(Substring(piece))
            let own = letters(of: word, leaving: Self.alif)
            guard !own.isEmpty, own.allSatisfy({ !mushaf.contains($0) && !folded.contains($0) }) else { continue }
            if counts[word] == nil { order.append(word) }
            counts[word, default: 0] += 1
        }
        let commonest = order.max(by: { (counts[$0] ?? 0) < (counts[$1] ?? 0) })
        let foreign = try XCTUnwrap(commonest, "no such word in the du'as")
        let five = passage(5) { isLong($0) }
        let words = try XCTUnwrap(five)
        let within = Array(words[..<2]) + [foreign] + Array(words[2...])
        XCTAssertFalse(found(within, .letters))
        XCTAssertTrue(found(within, .withoutAlif) && found(within, .withoutAlifOrHamza) && confirms(within))
        // A word the mushaf's letters spell is compared: there it breaks the run.
        let spelled = Self.ayahWords.last?.first(where: { letters(of: $0, leaving: Self.alif + Self.hamza).count >= 3 })
        let other = try XCTUnwrap(spelled)
        XCTAssertFalse(confirms(Array(words[..<2]) + [other] + Array(words[2...])))
    }

    func testAOneLetterWordAtTheEndOfAQuotationIsComparedNotDropped() throws {
        try requireMushaf()
        // A word that the ways without alif leave one letter of, after words
        // the mushaf does not go on from with it.
        let inside = try XCTUnwrap(oneLetterInside())
        let letter = lacking([inside.words[inside.at]], Self.alif)[0]
        let four = passage(4) { isLong($0) }
        let unbroken = try XCTUnwrap(four)
        let elsewhere = lacking(unbroken, Self.alif)
        XCTAssertTrue(confirms(elsewhere))
        XCTAssertFalse(confirms(elsewhere + [letter]))
        // After an ayah that ends on such a word the two are joined into a key
        // of two letters, which is compared: dropped, the words before it
        // would pass as that ayah's end.
        let ending = try XCTUnwrap(Self.ayahWords.first(where: { endsOnOneLetter($0) }))
        let close = lacking(Array(ending.suffix(4)), Self.alif)
        XCTAssertTrue(confirms(close))
        XCTAssertFalse(confirms(close + [letter]))
    }

    func testWhereTheWaysWithoutAlifLeaveTheLastWordOneLetterTheQuotationEndsWhereAnAyahDoes() throws {
        try requireMushaf()
        // The ayat that end on such a word, whose closing runs the index
        // notes: their closing words are found.
        let endings = Self.ayahWords.indices.filter { endsOnOneLetter(Self.ayahWords[$0]) }
        XCTAssertEqual(endings.map { place(of: $0) }, ["19:83", "19:89", "55:44"])
        for index in endings {
            let close = lacking(Array(Self.ayahWords[index].suffix(4)), Self.alif)
            XCTAssertFalse(found(close, .letters), place(of: index))
            XCTAssertTrue(confirms(close), place(of: index))
        }
        // Inside an ayah, words that stop on one are refused; with the word
        // after it they are found.
        let inside = try XCTUnwrap(oneLetterInside())
        let words = inside.words
        let at = inside.at
        XCTAssertTrue(confirms(lacking(Array(words[(at - 3)..<at]), Self.alif)))
        XCTAssertFalse(confirms(lacking(Array(words[(at - 3)...at]), Self.alif)))
        XCTAssertTrue(confirms(lacking(Array(words[(at - 3)...(at + 1)]), Self.alif)))
        // Written as the mushaf writes them, letter for letter, they are the
        // Qur'an as before.
        XCTAssertTrue(found(Array(words[(at - 3)...at]), .letters))
    }

    // MARK: - The fewest keys

    /// Three keys are the fewest compared, in every way and by the exact
    /// check: three words of an ayah are found, the first two of them are
    /// not, and a word without a letter, such as a number, gives no key.
    func testThreeKeysAreTheFewestCompared() throws {
        try requireMushaf()
        // Each word is one key in every way: two letters or more without alif
        // and hamza, and no invisible separator to part it in two.
        let three = passage(3) { run in isLong(run) && !run.contains { hasFormat($0) } }
        let words = try XCTUnwrap(three)
        let two = Array(words.prefix(2))
        let number = String(Self.ayat[0].ayahNumber)
        for way in QuranQuotation.Way.allCases {
            let label = "\(way)"
            XCTAssertTrue(found(words, way), label)
            XCTAssertTrue(found(words + [number], way), label)
            XCTAssertFalse(found(two, way), label)
            XCTAssertFalse(found(two + [number], way), label)
        }
        XCTAssertTrue(QuranQuotation.isVerified(words, check: .exact))
        XCTAssertFalse(QuranQuotation.isVerified(two, check: .exact))
        XCTAssertFalse(QuranQuotation.isVerified(two + [number], check: .exact))
    }

    // MARK: - The index

    /// The distinct runs of the shipped mushaf each way holds, both joining
    /// modes together, as the desktop app counts them; and the runs that close
    /// 19:83, 19:89 and 55:44 on a key of one letter.
    func testTheIndexHoldsTheMushafsRunsInEachWay() throws {
        try requireMushaf()
        XCTAssertEqual(Self.ayat.count, 6_236)
        let expected: [(way: QuranQuotation.Way, runs3: Int, runs4: Int, ayahEnds: Int)] = [
            (.letters, 67_643, 74_550, 0),
            (.withoutAlif, 79_461, 90_606, 3),
            (.withoutAlifOrHamza, 79_793, 91_108, 3),
        ]
        for entry in expected {
            let census = QuranQuotation.census(of: entry.way)
            let label = "\(entry.way)"
            XCTAssertEqual(census.runs3, entry.runs3, label)
            XCTAssertEqual(census.runs4, entry.runs4, label)
            XCTAssertEqual(census.ayahEnds3, entry.ayahEnds, label)
            XCTAssertEqual(census.ayahEnds4, entry.ayahEnds, label)
        }
    }

    /// The letters the ways without alif compare: those the mushaf writes in
    /// them, folded.
    func testTheWaysWithoutAlifCompareTheLettersTheMushafWritesInThem() throws {
        try requireMushaf()
        let written: Set<UInt32> = [
            0x0621, 0x0628, 0x062A, 0x062B, 0x062C, 0x062D, 0x062E, 0x062F, 0x0630, 0x0631, 0x0632,
            0x0633, 0x0634, 0x0635, 0x0636, 0x0637, 0x0638, 0x0639, 0x063A, 0x0641, 0x0642, 0x0644,
            0x0645, 0x0646, 0x0648, 0x0674, 0x06A9, 0x06C1, 0x06CC, 0x06D2, 0xFE8E,
        ]
        XCTAssertEqual(written.count, 31)
        XCTAssertEqual(QuranQuotation.alphabet(of: .withoutAlif), written)
        var withoutHamza = written
        withoutHamza.remove(0x0621)
        XCTAssertEqual(QuranQuotation.alphabet(of: .withoutAlifOrHamza), withoutHamza)
        XCTAssertEqual(QuranQuotation.alphabet(of: .letters), [])
    }

    // MARK: - Helpers

    private func requireMushaf() throws {
        try XCTSkipIf(Self.ayat.isEmpty, "Arabic text pack not bundled in this configuration")
    }

    private func loadVectors() throws -> [Vector] {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "quran-quotation-vectors", withExtension: "json"),
            "quran-quotation-vectors.json is not in the test bundle"
        )
        return try JSONDecoder().decode([Vector].self, from: Data(contentsOf: url))
    }

    private func found(_ words: [String], _ way: QuranQuotation.Way) -> Bool {
        QuranQuotation.isFound(words, way: way)
    }

    private func confirms(_ words: [String]) -> Bool {
        QuranQuotation.isVerified(words, check: .letters)
    }

    private func shown(_ words: [String]) -> String {
        words.joined(separator: " ")
    }

    private func place(of index: Int) -> String {
        "\(Self.ayat[index].surahNumber):\(Self.ayat[index].ayahNumber)"
    }

    /// A word's letters, by value, less the `left` ones.
    private func letters(of word: String, leaving left: [UInt32] = []) -> [UInt32] {
        word.unicodeScalars
            .filter { $0.properties.generalCategory == .otherLetter && !left.contains($0.value) }
            .map { $0.value }
    }

    /// Whether a word holds the scalar with this value.
    private func has(_ word: String, _ value: UInt32) -> Bool {
        word.unicodeScalars.contains { $0.value == value }
    }

    /// Whether a word holds a format character, such as the zero-width space
    /// the mushaf joins some of its words with.
    private func hasFormat(_ word: String) -> Bool {
        word.unicodeScalars.contains { $0.properties.generalCategory == .format }
    }

    private func isMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: return true
        default: return false
        }
    }

    /// The words with the `taken` scalars taken out.
    private func lacking(_ words: [String], _ taken: [UInt32]) -> [String] {
        words.map { word -> String in
            var view = String.UnicodeScalarView()
            for scalar in word.unicodeScalars where !taken.contains(scalar.value) {
                view.append(scalar)
            }
            return String(view)
        }
    }

    /// The words with every `old` scalar written as `new`, or taken out
    /// where `new` is nil.
    private func replacing(_ words: [String], _ old: UInt32, with new: UInt32?) -> [String] {
        words.map { word -> String in
            var view = String.UnicodeScalarView()
            for scalar in word.unicodeScalars {
                if scalar.value != old {
                    view.append(scalar)
                } else if let code = new, let written = Unicode.Scalar(code) {
                    view.append(written)
                }
            }
            return String(view)
        }
    }

    /// A word without its marks.
    private func withoutMarks(_ word: String) -> String {
        var view = String.UnicodeScalarView()
        for scalar in word.unicodeScalars where !isMark(scalar) {
            view.append(scalar)
        }
        return String(view)
    }

    private func string(_ scalars: ArraySlice<Unicode.Scalar>) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    /// Each word keeps two letters or more without alif and hamza: no rule
    /// about one letter comes in.
    private func isLong(_ words: [String]) -> Bool {
        words.allSatisfy { letters(of: $0, leaving: Self.alif + Self.hamza).count >= 2 }
    }

    /// The first `size` words in a row, within one ayah, that `fits`.
    private func passage(_ size: Int, _ fits: ([String]) -> Bool) -> [String]? {
        for words in Self.ayahWords where words.count >= size {
            for start in 0...(words.count - size) {
                let run = Array(words[start..<(start + size)])
                if fits(run) { return run }
            }
        }
        return nil
    }

    /// Whether the ayah's last word that has letters keeps one letter
    /// without alif.
    private func endsOnOneLetter(_ words: [String]) -> Bool {
        guard let last = words.last(where: { !letters(of: $0).isEmpty }) else { return false }
        return letters(of: last, leaving: Self.alif).count == 1
    }

    /// The first ayah, and the place in it, of a word that the ways without
    /// alif leave one letter of (two or more as written), with three longer
    /// words before it and a longer one after it.
    private func oneLetterInside() -> (words: [String], at: Int)? {
        for words in Self.ayahWords where words.count >= 5 {
            for at in 3..<(words.count - 1) {
                guard letters(of: words[at]).count >= 2,
                      letters(of: words[at], leaving: Self.alif).count == 1,
                      isLong(Array(words[(at - 3)..<at])),
                      isLong([words[at + 1]]) else { continue }
                return (words, at)
            }
        }
        return nil
    }

    /// A word that is a waw with its marks, then two letters or more, each
    /// with only marks after it: the waw with its marks, and the rest.
    private func leadingWaw(_ word: String) -> (waw: String, rest: String)? {
        let scalars = Array(word.unicodeScalars)
        guard scalars.first?.value == 0x0648 else { return nil }
        var split = 1
        while split < scalars.count && isMark(scalars[split]) { split += 1 }
        let rest = scalars[split...]
        guard let first = rest.first, first.properties.generalCategory == .otherLetter,
              rest.allSatisfy({ $0.properties.generalCategory == .otherLetter || isMark($0) }),
              rest.filter({ $0.properties.generalCategory == .otherLetter }).count >= 2 else { return nil }
        return (string(scalars[..<split]), string(rest))
    }
}
