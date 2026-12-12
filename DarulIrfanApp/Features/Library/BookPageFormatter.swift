import Foundation

/// Turns one printed page into blocks a reader can follow: headings,
/// paragraphs, poetry, footnotes, and Qur'anic quotations set apart.
///
/// Most pages come with their own layout: `BookPage.layout` keeps one letter
/// per block (heading, paragraph, verse, Arabic quotation, footnote, table,
/// caption), in the order of the text's blank-line-separated parts. Such a
/// page is set out from that; the one thing still decided here is whether an
/// Arabic quotation is the Qur'an.
///
/// Text without a layout can have its lines broken wherever the printed
/// column ended, the two-column Asrar pages (Arabic beside its Urdu
/// translation) running straight across into one mixed line, contents pages
/// full of page numbers, and the calligraphic "اللہ" ornament standing as a
/// word. Its blocks are inferred from the text. Nothing here changes a word
/// of the text; it only decides how the words are grouped and styled.
///
/// Arabic is set as Qur'an only when the mushaf confirms it
/// (`QuranQuotation`). Vowelled Arabic that is not found there - a hadith, a
/// du'a, a saying, or an ayah the scan corrupted - is shown as the book's
/// own Arabic, never dressed as scripture.
enum BookPageFormatter {

    /// Articles already have deliberate paragraphs. Preserve them and their line
    /// breaks; do not apply scanned-page heading/noise/column heuristics.
    static func articleParagraph(_ text: String, itemID: String? = nil) -> Page {
        let words = writtenWords(of: text)
        let block: Block
        if isQuranQuotation(text, check: .letters) {
            block = .quran(text)
        } else if words.count >= 3 && markQuranic(words).allSatisfy({ $0 }) {
            block = .arabic(text)
        } else {
            block = .paragraph(proseRuns(text, check: .letters))
        }
        let citations = reviewedArticleReferences(itemID: itemID, text: text).flatMap { reference -> [Block] in
            let verses = (reference.start...reference.end).compactMap { ayah in
                articleArabic["\(reference.surah):\(ayah)"]
            }
            guard verses.count == reference.end - reference.start + 1,
                  verses.allSatisfy({ !$0.isEmpty }) else { return [] }
            let label = reference.start == reference.end ? "\(reference.surah):\(reference.start)" : "\(reference.surah):\(reference.start)-\(reference.end)"
            return [.quran(verses.joined(separator: "\n")), .caption(label)]
        }
        return Page(isContents: false, blocks: citations + [block])
    }

    /// One of an article's own headings, as its markup marks it.
    static func articleHeading(_ text: String) -> Page {
        Page(isContents: false, blocks: [.heading(text)])
    }

    private static let articleArabic = Dictionary(uniqueKeysWithValues: SeedBundle.quranAyahs().map {
        ("\($0.surahNumber):\($0.ayahNumber)", $0.textArabic)
    })

    struct ArticleReference: Equatable {
        let surah: Int
        let start: Int
        let end: Int
    }

    /// References reviewed against the official Silsila teaching articles.
    /// Numeric references elsewhere are not automatically treated as Quran.
    static func reviewedArticleReferences(itemID: String?, text: String) -> [ArticleReference] {
        guard let regex = try? NSRegularExpression(pattern: #"\b(\d{1,3})\s*:\s*(\d{1,3})(?:\s*[-–]\s*(\d{1,3}))?(?![\d:]|\s*[-–])"#) else { return [] }
        let reviewed: [ArticleReference]
        // An article's Urdu translation, "<id>-ur", cites the same verses.
        switch itemID.map({ $0.hasSuffix("-ur") ? String($0.dropLast(3)) : $0 }) {
        case "what-is-tasawwuf":
            reviewed = [ArticleReference(surah: 2,start: 137,end: 137),
            ArticleReference(surah: 49,start: 3,end: 3), ArticleReference(surah: 8,start: 4,end: 4),
            ArticleReference(surah: 9,start: 100,end: 100), ArticleReference(surah: 103,start: 1,end: 2),
            ArticleReference(surah: 103,start: 3,end: 3)]
        case "what-is-tazkiyah":
            reviewed = [ArticleReference(surah: 5,start: 32,end: 32), ArticleReference(surah: 33,start: 35,end: 35)]
        case "the-need-for-zikr":
            reviewed = [(13,28), (7,198), (15,42), (62,2), (9,100), (39,23), (73,8), (3,191), (18,24)].map {
                ArticleReference(surah: $0.0,start: $0.1,end: $0.1)
            }
        default: return []
        }
        let ns = text as NSString
        var result: [ArticleReference] = []
        for match in regex.matches(in: text, range: NSRange(location: 0,length: ns.length)) {
            guard let surah = Int(ns.substring(with: match.range(at: 1))),
                  let start = Int(ns.substring(with: match.range(at: 2))) else { continue }
            let end = match.range(at: 3).location == NSNotFound ? start : Int(ns.substring(with: match.range(at: 3))) ?? start
            let reference = ArticleReference(surah: surah,start: start,end: end)
            if reviewed.contains(reference) && !result.contains(reference) { result.append(reference) }
        }
        return result
    }

    struct Run: Equatable, Sendable {
        var text: String
        /// Qur'anic Arabic quoted inside the prose.
        var isQuranic: Bool
        /// Printed on a line of its own: a laid-out paragraph keeps the line
        /// breaks it was printed with (an address, a signature, a list).
        var startsLine = false
        /// Vowelled Arabic inside an article; this does not identify it as Quran.
        var isArabic = false
    }

    enum Block: Equatable, Sendable {
        case heading(String)
        case paragraph([Run])
        /// A quotation the mushaf confirms, standing on its own.
        case quran(String)
        /// An Arabic quotation the mushaf does not confirm - a hadith, a
        /// du'a, a saying - set apart as the book prints it, not as scripture.
        case arabic(String)
        /// A couplet or stanza, one printed line to a line.
        case verse(String)
        /// Rows of cells.
        case table([[String]])
        /// The words under a picture.
        case caption(String)
        /// The break between two sections, where the page printed a row of
        /// stars or a rule ("*****", "☆ ☆ ☆"); the printed signs are kept.
        case separator(String)

        /// A block of Arabic standing on its own, the Qur'an or not.
        var isQuotation: Bool {
            switch self {
            case .quran, .arabic: return true
            default: return false
            }
        }

        var isTable: Bool {
            if case .table = self { return true }
            return false
        }
    }

    /// Where the words that finish a page's last paragraph from the next
    /// page begin: in which run, and how far into it in UTF-16. They keep
    /// that page's links.
    struct Carried: Equatable, Sendable {
        var run: Int
        var offset: Int
    }

    /// The quotation a block was cut from, and where in it the block
    /// stands, in UTF-16: a link is found in the whole.
    struct CutQuotation: Equatable, Sendable {
        var whole: String
        var start: Int
    }

    struct Page: Equatable, Sendable {
        /// A contents (index) page: shown folded, not as reading text.
        var isContents: Bool
        var blocks: [Block]
        /// The page's footnotes, set after its text.
        var footnotes: [String] = []
        /// Set where the last paragraph takes words from the next page.
        var carried: Carried?
        /// One for each Qur'an or Arabic block, in their order: where it was
        /// cut from a longer quotation.
        var cutQuotations: [CutQuotation?] = []
        /// One for each table, in their order. In a quotation printed beside
        /// its translation (`isTranslationPairs`) the mushaf confirms, row by
        /// row, where the quotation's words lie in the row's first cell, in
        /// UTF-16 (nil for a row it does not confirm); empty for any other
        /// table.
        var pairQuotes: [[Range<Int>?]] = []
        /// Words the reading of the scan could not make out ("[؟]"), and all
        /// the page's words: a page with many shows a note pointing to the
        /// printed page (a handwritten letter, faint print).
        var unreadableWords = 0
        var wordCount = 0
        /// A book's front page - its title page, the page of its printing
        /// details, its dedication - set centred, as printed (`isTitlePage`).
        var isTitlePage = false

        /// Whether the block at `index` is set centred: every heading,
        /// paragraph and caption of a title page, and a poem's title, the
        /// heading standing straight above its verse.
        func centres(_ index: Int) -> Bool {
            guard blocks.indices.contains(index) else { return false }
            if isTitlePage { return true }
            guard case .heading = blocks[index], index + 1 < blocks.count,
                  case .verse = blocks[index + 1] else { return false }
            return true
        }

        /// Where the block at `index` was cut from a longer quotation.
        func cutQuotation(at index: Int) -> CutQuotation? {
            guard blocks.indices.contains(index), blocks[index].isQuotation else { return nil }
            let place = blocks[..<index].filter(\.isQuotation).count
            return place < cutQuotations.count ? cutQuotations[place] : nil
        }

        /// Where the quotations of the table at `index` lie in its rows'
        /// first cells (`pairQuotes`); empty when it quotes none.
        func quotes(ofTableAt index: Int) -> [Range<Int>?] {
            guard blocks.indices.contains(index), blocks[index].isTable else { return [] }
            let place = blocks[..<index].filter(\.isTable).count
            return place < pairQuotes.count ? pairQuotes[place] : []
        }

        var isPartlyUnreadable: Bool {
            unreadableWords >= 8 || (wordCount > 0 && Double(unreadableWords) / Double(wordCount) >= 0.1)
        }
    }

    // MARK: - Words the reading could not make out

    /// "[؟]" stands for a word the reading of the scan could not make out. A
    /// run of them is shown as one ellipsis, not a row of bracketed question
    /// marks (which right-to-left text also turned inside out, "[!]").
    static let unreadableMark = "[؟]"

    static func unreadableCount(_ text: String) -> Int {
        text.components(separatedBy: unreadableMark).count - 1
    }

    static func hidingUnreadable(_ text: String) -> String {
        guard text.contains(unreadableMark) else { return text }
        var result = ""
        var rest = Substring(text)
        while let range = rest.range(of: unreadableMark) {
            result += rest[..<range.lowerBound]
            var after = rest[range.upperBound...]
            // The marks that follow, with only spaces between them, join this one.
            while true {
                let trimmed = after.drop(while: { $0 == " " || $0 == "\t" })
                guard trimmed.hasPrefix(unreadableMark) else { break }
                after = trimmed.dropFirst(unreadableMark.count)
            }
            result += "…"
            rest = after
        }
        result += rest
        return result
    }

    // MARK: - Tables as printed

    /// How a table's columns share the width: a column of numbers (a serial
    /// number, a page number) as narrow as its widest number, a column of
    /// titles by the length of its text. Equal columns left a contents
    /// page's titles wrapping word by word beside two half-empty columns.
    struct TableLayout: Equatable, Sendable {
        var weights: [Double]
        /// The first row names the columns ("نمبر شمار | عنوانات | صفحہ نمبر").
        var hasHeaderRow: Bool
        /// Two columns or more of text that averages 40 characters or more:
        /// side by side they want `longColumnsWidth`.
        var hasLongTextColumns: Bool
    }

    /// The narrowest table in which two columns of long text stand side by side.
    static let longColumnsWidth = 480.0

    /// Each column's width in a table `available` wide: at least its longest
    /// word (`minimums`), with the rest shared by weight, so that no word is
    /// broken. Nil where each row is to be stacked instead, one cell under
    /// another.
    static func tableWidths(available: Double, spacing: Double, minimums: [Double], layout: TableLayout) -> [Double]? {
        let count = minimums.count
        guard count > 1 else { return [available] }
        if layout.hasLongTextColumns && available < longColumnsWidth { return nil }
        let spare = available - spacing * Double(count - 1) - minimums.reduce(0, +)
        guard spare >= 0 else { return nil }
        let shares = (0..<count).map { $0 < layout.weights.count ? max(layout.weights[$0], 0.5) : 1 }
        let sum = shares.reduce(0, +)
        return zip(minimums, shares).map { $0 + spare * $1 / sum }
    }

    static func tableLayout(_ rows: [[String]]) -> TableLayout {
        let columns = max(1, rows.map(\.count).max() ?? 1)
        let hasHeader = rows.count > 2
            && !rows[0].joined().contains(where: { digits.contains($0) })
            && rows.dropFirst().contains(where: { row in row.contains(where: isNumberCell) })
            && rows[0].filter({ !$0.isEmpty }).count >= 2
        var body: [[String]] = []
        for (index, row) in rows.enumerated() where !(hasHeader && index == 0) && !isSectionRow(row, columns: columns) {
            body.append(row)
        }
        var longTextColumns = 0
        let weights = (0..<columns).map { column -> Double in
            let cells = body.compactMap { column < $0.count ? $0[column] : nil }.filter { !$0.isEmpty }
            guard !cells.isEmpty else { return 2 }
            if cells.allSatisfy(isNumberCell) {
                return Double(min(8, max(3, cells.map(\.count).max() ?? 3)))
            }
            let mean = Double(cells.map(\.count).reduce(0, +)) / Double(cells.count)
            if mean >= 40 { longTextColumns += 1 }
            return min(40, max(8, mean))
        }
        return TableLayout(weights: weights, hasHeaderRow: hasHeader, hasLongTextColumns: longTextColumns >= 2)
    }

    /// A row naming a section of the table ("عقائد"): its one cell spans
    /// the width instead of sitting in the first column.
    static func isSectionRow(_ row: [String], columns: Int) -> Bool {
        let filled = row.filter { !$0.isEmpty }
        return columns >= 2 && filled.count == 1 && !isNumberCell(filled[0])
    }

    /// "12", "۴۵", "1.", "3-5": a serial or page number.
    static func isNumberCell(_ cell: String) -> Bool {
        !cell.isEmpty && cell.count <= 9 && cell.contains(where: { digits.contains($0) })
            && cell.allSatisfy { digits.contains($0) || " .,-–:()۔،".contains($0) }
    }

    /// The kinds of block a page's layout names, one letter each.
    enum Kind: Character, Sendable {
        case heading = "h"
        case paragraph = "p"
        case verse = "v"
        case arabic = "a"
        case footnote = "f"
        case table = "t"
        case caption = "c"
    }

    /// One block of a page that carries its layout.
    struct Part: Equatable, Sendable {
        var kind: Kind
        var text: String
    }

    /// - Parameter quranCheck: how closely Arabic must follow the mushaf to be
    ///   set as Qur'an. A book page is always compared by its letters; for a
    ///   tafsir entry see `SurahReaderViewModel.quranCheck(forTafsirEdition:)`.
    static func format(_ text: String, quranCheck: QuranQuotation.Check = .letters) -> Page {
        let normalized = hidingUnreadable(ayahMarks(text.replacingOccurrences(of: "\r\n", with: "\n")))
        if isContentsPage(normalized) {
            return Page(isContents: true, blocks: [.paragraph([Run(text: normalized, isQuranic: false)])])
        }
        var blocks: [Block] = []
        for chunk in normalized.components(separatedBy: "\n\n") {
            let lines = chunk
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !isNoise($0) }
            guard !lines.isEmpty else { continue }
            // A number or ○ printed apart ends the quotation before it.
            if lines.count == 1, isLoneMark(lines[0]), let last = blocks.last {
                switch last {
                case .quran(let quoted): blocks[blocks.count - 1] = .quran(quoted + " " + lines[0]); continue
                case .arabic(let quoted): blocks[blocks.count - 1] = .arabic(quoted + " " + lines[0]); continue
                case .paragraph(var runs) where runs.last?.isQuranic == true:
                    runs[runs.count - 1].text += " " + lines[0]
                    blocks[blocks.count - 1] = .paragraph(runs); continue
                default: break
                }
            }
            let made = self.blocks(for: lines, check: quranCheck)
            // The end of an ayah printed on a line of its own stays in the ayah's card.
            if case .quran(let quoted)? = blocks.last, made.count == 1,
               case .paragraph(let runs) = made[0], runs.count == 1, runs[0].isQuranic {
                blocks[blocks.count - 1] = .quran(quoted + " " + runs[0].text)
                continue
            }
            blocks.append(contentsOf: made)
        }
        return Page(isContents: false, blocks: blocks)
    }

    /// A circled number (①..⑳) the tafsir volumes print as an ayah's end,
    /// as the mushaf's own mark: ﴿۲﴾.
    static func ayahMarks(_ text: String) -> String {
        var result = ""
        result.unicodeScalars.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            guard (0x2460...0x2473).contains(scalar.value) else { result.unicodeScalars.append(scalar); continue }
            let digits = String(scalar.value - 0x245F).unicodeScalars.map { Character(Unicode.Scalar(0x06F0 + $0.value - 0x30)!) }
            result += "\u{FD3F}" + String(digits) + "\u{FD3E}"
        }
        return result
    }

    /// A tafsir volume's section line: "رکوع نمبر ۱ آیات ۱ تا ۷ ...".
    static func isRukuLine(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).range(of: #"^رکوع\s*نمبر"#, options: .regularExpression) != nil
    }

    /// A ruku line that runs on into the ayat it opens: the line's own words and the Arabic, or nil.
    static func rukuSplit(_ line: String) -> (line: String, arabic: String)? {
        let tokens = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard let first = tokens.firstIndex(where: { word in
            word.unicodeScalars.filter { (0x064B...0x0652).contains($0.value) || $0.value == 0x0670 }.count >= 2
        }), first >= 2, tokens.count - first >= 3 else { return nil }
        let head = tokens[..<first].joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ": "))
        return (head, tokens[first...].joined(separator: " "))
    }

    /// A line that is only an ayah's number or end mark.
    static func isLoneMark(_ line: String) -> Bool {
        line.range(of: #"^[\x{06D6}-\x{06ED}\x{200B}-\x{200F}\x{FD3E}\x{FD3F}\x{06DD}\x{25CB}\x{06F0}-\x{06F9}\x{0660}-\x{0669}0-9\s]+$"#, options: .regularExpression) != nil
    }

    /// A line of vowelled Arabic (verse, a du'a): most of its words carry two marks or more.
    static func isVowelledArabic(_ line: String) -> Bool {
        let all = line.split(whereSeparator: { $0.isWhitespace })
        guard all.count >= 3 else { return false }
        let vowelled = all.filter { word in
            word.unicodeScalars.filter { (0x064B...0x0652).contains($0.value) || $0.value == 0x0670 }.count >= 2
        }.count
        return Double(vowelled) / Double(all.count) > 0.6
    }

    /// One page: from its own layout when it has one that fits its text,
    /// otherwise from the text alone. Either way its Arabic is matched to
    /// the mushaf by its letters.
    static func format(page: BookPage) -> Page {
        let check = QuranQuotation.Check.letters
        var shown = page
        shown.text = hidingUnreadable(page.text)
        var result: Page
        if let parts = laidOutParts(of: shown) {
            result = format(parts: parts, text: shown.text, check: check)
            result.isTitlePage = isTitlePage(bookID: page.bookID, number: page.page, parts: parts, isContents: result.isContents)
        } else {
            result = format(shown.text, quranCheck: check)
        }
        result.unreadableWords = unreadableCount(page.text)
        result.wordCount = writtenWords(of: page.text).count
        return result
    }

    /// Formats a run of consecutive pages. When a printed page stops in the
    /// middle of a sentence, only the few words that finish it are carried
    /// back from the next page - never a whole paragraph, so every page keeps
    /// its own text under its own number and no page is left empty. A page's
    /// footnotes do not stand in the way: they are set after its text.
    static func format(pages: [BookPage]) -> [String: Page] {
        var result: [String: Page] = [:]
        var previous: BookPage?
        for page in pages {
            var formatted = format(page: page)
            if let before = previous, before.page + 1 == page.page,
               var earlier = result[before.id], !earlier.isContents, !formatted.isContents,
               case .paragraph(let tail)? = earlier.blocks.last, endsMidSentence(tail),
               case .paragraph(let head)? = formatted.blocks.first,
               case let (fragment, rest)? = finishingFragment(of: head),
               !(rest.isEmpty && formatted.blocks.count == 1) {
                let (runs, carried) = joining(fragment, to: tail)
                earlier.blocks[earlier.blocks.count - 1] = .paragraph(runs)
                earlier.carried = carried
                if rest.isEmpty {
                    formatted.blocks.removeFirst()
                } else {
                    formatted.blocks[0] = .paragraph(rest)
                }
                result[before.id] = earlier
            }
            result[page.id] = formatted
            previous = page
        }
        return result
    }

    /// The words at the start of a paragraph up to and including the end of
    /// its first sentence, with the quote, bracket or repeated stop that
    /// closes it, and what is left after them. Nil when the paragraph opens
    /// with a quotation or its sentence does not end within
    /// `maximumCarriedCharacters` (marks apart) on its first printed line.
    /// Nil also when that end is inside a word ("i.e.") or is the number of
    /// the next item ("10."): then nothing is carried across.
    private static func finishingFragment(of head: [Run]) -> (fragment: String, rest: [Run])? {
        guard let first = head.first, !first.isQuranic else { return nil }
        let scalars = Array(first.text.unicodeScalars)
        var end = 0
        var seen = 0
        var ended = false
        for scalar in scalars {
            let mark = isMark(scalar)
            // A mark on the sentence's sign belongs to it.
            if ended && !mark { break }
            if scalar == "\n" { return nil }
            if !mark {
                seen += 1
                if seen > maximumCarriedCharacters { break }
            }
            end += 1
            if sentenceEnds.contains(scalar) { ended = true }
        }
        guard ended else { return nil }
        while end < scalars.count, isMark(scalars[end]) || goesWithTheEnd.contains(scalars[end]) { end += 1 }
        if end < scalars.count, !scalars[end].properties.isWhitespace { return nil }
        let length = scalars[..<end].filter { !isMark($0) }.count
        guard length <= maximumCarriedCharacters else { return nil }

        let fragment = string(scalars[..<end]).trimmingCharacters(in: .whitespaces)
        guard !fragment.isEmpty, fragment.range(of: serialNumber, options: .regularExpression) == nil else { return nil }
        let remainder = string(scalars[end...]).trimmingCharacters(in: .whitespacesAndNewlines)
        var rest = Array(head.dropFirst())
        if !remainder.isEmpty {
            rest.insert(Run(text: remainder, isQuranic: false), at: 0)
        } else if !rest.isEmpty {
            rest[0].startsLine = false
        }
        return (fragment, rest)
    }

    // MARK: - Pages that carry their layout

    /// The page's text cut into the blocks its layout names, or nil when it
    /// has no layout or the layout does not fit the text - a letter this
    /// version does not know, or a different number of parts. Such a page is
    /// laid out from its text alone, as before.
    static func laidOutParts(of page: BookPage) -> [Part]? {
        guard let layout = page.layout, !layout.isEmpty else { return nil }
        var kinds: [Kind] = []
        for letter in layout {
            guard let kind = Kind(rawValue: letter) else { return nil }
            kinds.append(kind)
        }
        let texts = blankLineParts(of: page.text)
        guard texts.count == kinds.count else { return nil }
        return zip(kinds, texts).map { Part(kind: $0.0, text: $0.1) }
    }

    /// The text cut at every blank line ("\n\n"), compared scalar by scalar
    /// so that a mark or joiner after a line break can never hide a cut.
    private static func blankLineParts(of text: String) -> [String] {
        var pieces: [String] = []
        var current = String.UnicodeScalarView()
        var afterNewline = false
        for scalar in text.unicodeScalars {
            if scalar == "\n" && afterNewline {
                current.removeLast()
                pieces.append(String(current))
                current = String.UnicodeScalarView()
                afterNewline = false
            } else {
                current.append(scalar)
                afterNewline = scalar == "\n"
            }
        }
        pieces.append(String(current))
        return pieces
    }

    /// A page set out from its own layout. Its footnotes go after its text,
    /// where a printed page sets them, in whatever order they were read.
    private static func format(parts: [Part], text: String, check: QuranQuotation.Check) -> Page {
        var blocks: [Block] = []
        var footnotes: [String] = []
        var cuts: [CutQuotation?] = []
        for part in parts {
            // A row of stars or a rule set as a heading, a paragraph or a
            // caption is the break between sections it stands for.
            if part.kind == .heading || part.kind == .paragraph || part.kind == .caption, isSectionBreak(part.text) {
                blocks.append(.separator(part.text))
                continue
            }
            switch part.kind {
            case .heading:
                let words = writtenWords(of: part.text)
                let confirmed = QuranQuotation.isVerified(words, check: check)
                if let split = isRukuLine(part.text) ? rukuSplit(part.text) : nil {
                    let quoted = QuranQuotation.isVerified(writtenWords(of: split.arabic), check: check)
                    blocks.append(.heading(split.line))
                    blocks.append(quoted ? .quran(split.arabic) : .arabic(split.arabic))
                    cuts.append(nil)
                } else if !confirmed && isVowelledArabic(part.text) {
                    blocks.append(.arabic(part.text))
                    cuts.append(nil)
                } else {
                    blocks.append(confirmed ? .quran(part.text) : .heading(part.text))
                    if confirmed { cuts.append(nil) }
                }
            case .paragraph:
                if isContentsList(part.text) {
                    blocks.append(.table(tableRows(part.text)))
                } else {
                    let tokens = writtenWords(of: part.text)
                    if let cards = arabicCards(tokens, kinds: wordKinds(tokens, quranic: verifiedQuranic(tokens, check: check))) {
                        for card in cards { blocks.append(card); cuts.append(nil) }
                    } else {
                        blocks.append(.paragraph(proseRuns(part.text, check: check)))
                    }
                }
            case .verse:
                if part.text.split(separator: "\n").filter({ !$0.trimmingCharacters(in: .whitespaces).isEmpty }).allSatisfy({ isVowelledArabic(String($0)) }) {
                    blocks.append(.arabic(part.text))
                    cuts.append(nil)
                } else {
                    blocks.append(.verse(part.text))
                }
            case .arabic:
                for piece in arabicBlocks(part.text, check: check) {
                    blocks.append(piece.block)
                    cuts.append(piece.cut)
                }
            case .footnote:
                footnotes.append(part.text)
            case .table:
                blocks.append(.table(tableRows(part.text)))
            case .caption:
                blocks.append(.caption(part.text))
            }
        }
        var page = Page(isContents: isContentsPage(text), blocks: joiningTables(blocks), footnotes: footnotes)
        // Joining tables never takes a quotation away, so their order holds.
        page.cutQuotations = cuts
        // Pairs are told once the reading's pieces of a table are joined.
        page.pairQuotes = page.blocks.compactMap { block -> [Range<Int>?]? in
            guard case .table(let rows) = block else { return nil }
            return pairQuotes(of: rows, check: check)
        }
        return page
    }

    /// One table where the reading cut a printed table into pieces: a table
    /// straight after another, or after a short heading that itself follows
    /// a table (a section's name, "عقائد"), joins it, the heading becoming a
    /// row that spans the width. The column names alone then share the
    /// widths of the rows under them.
    static func joiningTables(_ blocks: [Block]) -> [Block] {
        var result: [Block] = []
        var index = 0
        while index < blocks.count {
            let block = blocks[index]
            if case .table(let rows) = block, case .table(let earlier)? = result.last {
                result[result.count - 1] = .table(earlier + rows)
            } else if case .heading(let name) = block, name.count <= 40,
                      case .table(let earlier)? = result.last,
                      index + 1 < blocks.count, case .table(let next) = blocks[index + 1] {
                result[result.count - 1] = .table(earlier + [[name]] + next)
                index += 1
            } else {
                result.append(block)
            }
            index += 1
        }
        return result
    }

    /// An Arabic quotation is the Qur'an when all of it, up to a short
    /// citation in brackets at its end ("(البقرۃ:۲۵۵)"), is found in the
    /// mushaf in the same order. It is compared whole, as printed: a
    /// hadith that quotes an ayah, or a formula made of Qur'anic phrases, must
    /// not pass piece by piece.
    static func isQuranQuotation(_ text: String, check: QuranQuotation.Check) -> Bool {
        let words = writtenWords(of: text)
        let end = trailingCitationStart(words) ?? words.count
        return QuranQuotation.isVerified(words[..<end], check: check)
    }

    /// An Arabic quotation, set as the Qur'an where the mushaf confirms it.
    /// Confirmed whole, it is one Qur'an block, its citation included.
    /// Otherwise it is cut after each printed ayah number and where the book
    /// leaves words out with a run of dots, and each run of whole pieces the
    /// mushaf confirms is set as the Qur'an, while the rest - an ayah the
    /// page spells differently, a hadith, a du'a, the dots among it - stays
    /// the book's own Arabic. A quotation with nothing confirmed stays one
    /// block.
    private static func arabicBlocks(_ text: String, check: QuranQuotation.Check) -> [(block: Block, cut: CutQuotation?)] {
        if isQuranQuotation(text, check: check) { return [(.quran(text), nil)] }
        let ayat = quotationPieces(in: text)
        guard ayat.count > 1 else { return [(.arabic(text), nil)] }
        func span(_ first: Int, _ last: Int) -> String {
            string(text.unicodeScalars[ayat[first].range.lowerBound..<ayat[last].range.upperBound])
        }
        func cut(_ first: Int) -> CutQuotation {
            CutQuotation(whole: text, start: text.utf16.distance(from: text.startIndex, to: ayat[first].range.lowerBound))
        }
        var result: [(block: Block, cut: CutQuotation?)] = []
        var confirmed = false
        var plainStart: Int?
        var start = 0
        while start < ayat.count {
            // The longest run of whole pieces from here that the mushaf
            // holds; the dots of a cut are never in one.
            var end = start
            while end < ayat.count, !ayat[end].isElision, isQuran(ayat[start...end], in: text, check: check) { end += 1 }
            if end > start {
                if let first = plainStart { result.append((.arabic(span(first, start - 1)), cut(first))) }
                plainStart = nil
                result.append((.quran(span(start, end - 1)), cut(start)))
                confirmed = true
                start = end
            } else {
                if plainStart == nil { plainStart = start }
                start += 1
            }
        }
        if let first = plainStart { result.append((.arabic(span(first, ayat.count - 1)), cut(first))) }
        return confirmed ? result : [(.arabic(text), nil)]
    }

    /// A piece of a quotation as printed: words, or the dots that stand for
    /// words left out (`isElision`).
    private struct QuotationPiece {
        var range: Range<String.Index>
        var isElision: Bool
    }

    /// Where each piece of a quotation lies, as printed: an ayah ends with
    /// its number (﴿۱۸﴾, ۝۱, ○), and a run of dots ("......", "…", "۔۔۔")
    /// that leaves words out is a piece of its own, cutting a word it
    /// touches. The text after the last cut is a piece too. Cut scalar by
    /// scalar, as `writtenWords(of:)` is.
    private static func quotationPieces(in text: String) -> [QuotationPiece] {
        let elisions = elisionRanges(in: text)
        var pieces: [QuotationPiece] = []
        var start: String.Index?
        var end = text.startIndex
        func close() {
            if let first = start { pieces.append(QuotationPiece(range: first..<end, isElision: false)) }
            start = nil
        }
        for word in text.unicodeScalars.split(whereSeparator: { $0.properties.isWhitespace }) {
            var from = word.startIndex
            // A run of dots lies inside one word: the words before and after
            // it are pieces apart.
            for dots in elisions where dots.upperBound > from && dots.lowerBound < word.endIndex {
                if dots.lowerBound > from {
                    if start == nil { start = from }
                    end = dots.lowerBound
                }
                close()
                pieces.append(QuotationPiece(range: dots, isElision: true))
                from = dots.upperBound
            }
            guard from < word.endIndex else { continue }
            if start == nil { start = from }
            end = word.endIndex
            if endsAyah(text.unicodeScalars[from..<word.endIndex]) { close() }
        }
        close()
        return pieces
    }

    /// The runs of dots that leave words of a quotation out (`elisionRuns`):
    /// each the longest run of one sign.
    private static func elisionRanges(in text: String) -> [Range<String.Index>] {
        let scalars = text.unicodeScalars
        var ranges: [Range<String.Index>] = []
        var index = scalars.startIndex
        while index < scalars.endIndex {
            let sign = scalars[index]
            var end = scalars.index(after: index)
            guard let fewest = elisionRuns[sign] else {
                index = end
                continue
            }
            var count = 1
            while end < scalars.endIndex, scalars[end] == sign {
                end = scalars.index(after: end)
                count += 1
            }
            if count >= fewest { ranges.append(index..<end) }
            index = end
        }
        return ranges
    }

    /// An ayah number, or the sign closing an ayah. Read scalar by scalar:
    /// ۝ joins the digits after it into one Character.
    private static func endsAyah(_ scalars: Substring.UnicodeScalarView) -> Bool {
        if scalars.contains("\u{06DD}") || scalars.contains("\u{25CB}") { return true }
        return scalars.last == "\u{FD3E}" && scalars.contains { $0.properties.numericType == .decimal }
    }

    private static func isQuran(_ ayat: ArraySlice<QuotationPiece>, in text: String,
                                check: QuranQuotation.Check) -> Bool {
        let words = ayat.flatMap { writtenWords(of: string(text.unicodeScalars[$0.range])) }
        return QuranQuotation.isVerified(words, check: check)
    }

    /// Where a short citation in brackets that closes a quotation begins:
    /// one to a few words after it, the first opening a bracket and the last
    /// closing one.
    private static func trailingCitationStart(_ words: [String]) -> Int? {
        guard words.count >= 2,
              let close = words[words.count - 1].trimmingCharacters(in: citationPunctuation).last,
              citationClosers.contains(close) else { return nil }
        let earliest = max(1, words.count - maximumCitationWords)
        for start in stride(from: words.count - 1, through: earliest, by: -1) {
            if let open = words[start].first, citationOpeners.contains(open) { return start }
        }
        return nil
    }

    /// A paragraph's words in runs, with a Qur'anic quotation the
    /// mushaf confirms marked for the Qur'an face. The quotation stays in the
    /// sentence, where the page printed it, and the paragraph keeps its
    /// printed line breaks.
    private static func proseRuns(_ text: String, check: QuranQuotation.Check) -> [Run] {
        var runs: [Run] = []
        for line in text.split(separator: "\n") {
            let tokens = writtenWords(of: String(line))
            guard !tokens.isEmpty else { continue }
            let quranic = verifiedQuranic(tokens, check: check)
            let kinds = wordKinds(tokens, quranic: quranic)
            var startsLine = !runs.isEmpty
            var index = 0
            while index < tokens.count {
                var end = index
                while end < tokens.count && kinds[end] == kinds[index] { end += 1 }
                runs.append(Run(
                    text: tokens[index..<end].joined(separator: " "),
                    isQuranic: quranic[index],
                    startsLine: startsLine,
                    isArabic: kinds[index] == "a"
                ))
                startsLine = false
                index = end
            }
        }
        return runs
    }

    /// A table's rows, one to a line, cut into cells at "|". A rule down
    /// either edge of the whole table ("| a | b |" on every row) does not
    /// make a cell. On some rows only, it closes an empty cell, which keeps
    /// its column: an entry without a serial number, a title without a page.
    private static func tableRows(_ text: String) -> [[String]] {
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let ruled = lines.filter { $0.contains("|") }
        let ruledAtStart = ruled.allSatisfy { $0.hasPrefix("|") }
        let ruledAtEnd = ruled.allSatisfy { $0.hasSuffix("|") }
        return lines.map { row -> [String] in
            if let entry = contentsEntry(row) { return entry }
            var cells = row.split(separator: "|", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            if cells.count > 1, ruledAtStart { cells.removeFirst() }
            if cells.count > 1, ruledAtEnd { cells.removeLast() }
            return cells
        }
    }

    /// A contents entry read as one line, "17. اسے تو ہم شرک سمجھتے ہی نہیں 15":
    /// its serial number, its title and its page number, as three cells.
    static func contentsEntry(_ line: String) -> [String]? {
        guard !line.contains("|"),
              let regex = try? NSRegularExpression(pattern: #"^([0-9٠-٩۰-۹]+[.)۔-]?)\s+(.+?)\s+([0-9٠-٩۰-۹]+)$"#) else { return nil }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        guard let match = regex.firstMatch(in: trimmed, range: range) else { return nil }
        return (1...3).compactMap { Range(match.range(at: $0), in: trimmed).map { String(trimmed[$0]) } }
    }

    /// A block most of whose lines are contents entries is a contents table, not prose.
    static func isContentsList(_ text: String) -> Bool {
        let lines = text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return lines.count >= 3 && Double(lines.filter { contentsEntry(String($0)) != nil }.count) >= Double(lines.count) * 0.6
    }

    // MARK: - Page kinds

    static func isContentsPage(_ text: String) -> Bool {
        let tokens = text.split(whereSeparator: \.isWhitespace)
        let numbers = tokens.filter { token in
            token.allSatisfy { noiseCharacters.contains($0) } && token.contains { digits.contains($0) }
        }
        let numberShare = tokens.isEmpty ? 0 : Double(numbers.count) / Double(tokens.count)
        // A page that names itself an index must still read like one - rows
        // ending in page numbers. Prose that mentions a list stays prose.
        let head = String(text.prefix(200))
        if head.contains("فہرست") || head.contains("نمبر شمار") { return numberShare >= 0.10 }
        guard tokens.count >= 40 else { return false }
        return numberShare >= 0.15
    }

    /// Page numbers, rules and the lone calligraphic "اللہ" ornament.
    private static func isNoise(_ line: String) -> Bool {
        line == "اللہ" || line.allSatisfy { noiseCharacters.contains($0) }
    }

    // MARK: - Blocks

    private static func blocks(for lines: [String], check: QuranQuotation.Check) -> [Block] {
        if lines.count == 1, isRukuLine(lines[0]) {
            guard let split = rukuSplit(lines[0]) else { return [.heading(lines[0])] }
            return [.heading(split.line)] + blocks(for: [split.arabic], check: check)
        }
        if let interlinear = interlinearBlocks(lines, check: check) { return interlinear }

        // Short lines are a title page or verse: kept as printed.
        let average = Double(lines.reduce(0) { $0 + $1.count }) / Double(lines.count)
        if lines.count > 1 && average < 30 {
            if lines.allSatisfy(isVowelledArabic) { return [.arabic(lines.joined(separator: "\n"))] }
            return [.paragraph(proseRuns(lines.joined(separator: "\n"), check: check))]
        }

        let joined = lines.joined(separator: " ")
        let tokens = writtenWords(of: joined)
        let quranic = verifiedQuranic(tokens, check: check)
        let kinds = wordKinds(tokens, quranic: quranic)
        if tokens.count <= 8, !quranic.contains(true), let last = joined.last,
           last == ":" || !(terminators.contains(last) || last == "،" || last == ",") {
            if isVowelledArabic(joined) || (tokens.count >= 3 && !kinds.contains("p")) { return [.arabic(joined)] }
            return [.heading(joined.trimmingCharacters(in: CharacterSet(charactersIn: ": ")))]
        }
        if let cards = arabicCards(tokens, kinds: kinds) { return cards }

        // Each word is the Qur'an (the mushaf confirms it), other Arabic (vowelled, as
        // `markQuranic` or `isArabicWord` finds it, or words the mushaf holds), or the
        // book's own words. Arabic is never left in the Urdu face.
        func kind(of run: Run) -> Character { run.isQuranic ? "q" : run.isArabic ? "a" : "p" }
        var result: [Block] = []
        var runs: [Run] = []
        var index = 0
        while index < tokens.count {
            var end = index
            while end < tokens.count && kinds[end] == kinds[index] { end += 1 }
            let text = tokens[index..<end].joined(separator: " ")
            let current = kinds[index]
            if current != "p" && end - index >= 6 {
                if !runs.isEmpty { result.append(.paragraph(runs)); runs = [] }
                result.append(current == "q" ? .quran(text) : .arabic(text))
            } else if let last = runs.last, kind(of: last) == current {
                runs[runs.count - 1].text += " " + text
            } else {
                runs.append(Run(text: text, isQuranic: current == "q", isArabic: current == "a"))
            }
            index = end
        }
        if !runs.isEmpty { result.append(.paragraph(runs)) }
        return result
    }

    /// One Arabic word inside Urdu: one the Urdu face cannot be trusted with. It carries
    /// the mushaf's own signs (maddah over a letter, the small high marks), or three vowel
    /// marks, or two with no letter only Urdu writes, a shadda and an izafat kasra not
    /// counted. "تعالیٰ", "الٰہی", "سُنّت" and "ربِّ" stay Urdu.
    static func isArabicWord(_ word: String) -> Bool {
        let scalars = word.unicodeScalars
        if scalars.contains(where: { $0.value == 0x0653 || ((0x06D6...0x06ED).contains($0.value) && $0.value != 0x06D4) }) { return true }
        if word.contains("\u{FD3F}") || word.contains("\u{FD3E}") { return true }
        // A shadda is not counted: Urdu writes it too ("سُنّت", "اُمّت"). Nor is the kasra
        // of the Urdu izafat ending a word ("عالَمِ", "ربِّ"), unless the word opens with
        // the Arabic article ("النَّاسِ").
        var vowels = scalars.filter { harakat.contains($0.value) && $0.value != 0x0651 }.count
        func isMark(_ v: UInt32) -> Bool { (0x064B...0x0652).contains(v) }
        var tail = Array(scalars)
        while let last = tail.last, !(isMark(last.value) || last.value == 0x0670 || CharacterSet.letters.contains(last)) { tail.removeLast() }
        let finalMarks = tail.reversed().prefix { isMark($0.value) }
        var opening = Substring(word)
        while let first = opening.first, "وفب".contains(first) { opening = opening.dropFirst() }
        if !opening.hasPrefix("ال") && finalMarks.contains(where: { $0.value == 0x0650 }) { vowels -= 1 }
        return vowels >= 3 || (vowels >= 2 && !hasUrduLetters(word))
    }

    /// Words the mushaf holds, four or more in a row, printed without its vowel
    /// marks: the Qur'an quoted as an Urdu book often writes it ("ختم اللّٰہ علی
    /// قلوبھم"). Words already `taken` are left alone. Not the kalima or the
    /// Prophet's name said in a sentence ("لا الہ الا اللہ", "محمد رسول اللہ ﷺ"),
    /// and no run with a word only Urdu writes (آپ، گا).
    static func mushafRuns(_ tokens: [String], taken: [Bool]? = nil) -> [Bool] {
        let taken = taken ?? Array(repeating: false, count: tokens.count)
        var marks = Array(repeating: false, count: tokens.count)
        func usable(_ at: Int) -> Bool {
            let word = tokens[at]
            return !taken[at] && !word.contains("\u{FDFA}")
                && word.unicodeScalars.contains(where: { (0x0621...0x064A).contains($0.value) || (0x0671...0x06D3).contains($0.value) })
                && !word.unicodeScalars.contains(where: { strictUrduLetters.contains($0.value) })
        }
        func found(_ from: Int, _ to: Int) -> Bool {
            (from..<to).allSatisfy(usable) && QuranQuotation.Way.allCases.contains { QuranQuotation.isFound(Array(tokens[from..<to]), way: $0) }
        }
        var index = 0
        while index + 4 <= tokens.count {
            guard found(index, index + 4) else { index += 1; continue }
            var end = index + 4
            while end < tokens.count && found(end - 3, end + 1) { end += 1 }
            if !(index..<end).allSatisfy({ commonWords.contains(lettersOf(tokens[$0])) }) {
                for at in index..<end { marks[at] = true }
            }
            index = end
        }
        return marks
    }

    private static func lettersOf(_ word: String) -> String {
        String(String.UnicodeScalarView(word.unicodeScalars.filter { (0x0621...0x064A).contains($0.value) || (0x0671...0x06D3).contains($0.value) }))
    }

    /// Words an Urdu sentence says in the kalima or the Prophet's name: never a quotation by themselves.
    private static let commonWords: Set<String> = ["لا", "الہ", "اله", "الا", "اللہ", "الله", "محمد", "رسول", "رسُول", "ان", "و", "ھو", "هو"]

    /// Letters only Urdu writes, even where an Urdu book prints the Qur'an (ی ک ہ ھ are not among them).
    private static let strictUrduLetters = Set("ٹڈڑںےۓگپچژ".unicodeScalars.map(\.value))

    /// Each word's kind: "q" the Qur'an the mushaf confirms (`quranic`), "a" other
    /// Arabic (vowelled the Arabic way, or four or more words the mushaf holds written
    /// plainly), "p" the book's own words.
    private static func wordKinds(_ tokens: [String], quranic: [Bool]) -> [Character] {
        let looks = markQuranic(tokens)
        let held = mushafRuns(tokens, taken: quranic)
        return tokens.indices.map { at in quranic[at] ? "q" : (looks[at] || held[at] || isArabicWord(tokens[at])) ? "a" : "p" }
    }

    /// A paragraph that is Arabic from end to end, three words or more: its cards,
    /// one to each run of the Qur'an or of other Arabic; a run of fewer than three
    /// words (an ayah's number, a pause mark) goes with the card before it. Nil when
    /// any word is the book's own.
    private static func arabicCards(_ tokens: [String], kinds: [Character]) -> [Block]? {
        guard tokens.count >= 3, !kinds.contains("p") else { return nil }
        var pieces: [(kind: Character, words: [String])] = []
        var index = 0
        while index < tokens.count {
            var end = index
            while end < tokens.count && kinds[end] == kinds[index] { end += 1 }
            let words = Array(tokens[index..<end])
            if let last = pieces.last, words.count < 3 || last.words.count < 3 {
                pieces[pieces.count - 1].words += words
            } else {
                pieces.append((kinds[index], words))
            }
            index = end
        }
        return pieces.map { $0.kind == "q" ? .quran($0.words.joined(separator: " ")) : .arabic($0.words.joined(separator: " ")) }
    }

    /// A translation's words as runs: the words that carry the mushaf's own signs (the
    /// letters that open a surah, "حٰمٓ", "الٓمّٓ") apart, to be set in the mushaf face.
    /// Only those: a translation's Urdu keeps its own vowel marks ("لُوْط", "اِشارۃً").
    static func mushafSignRuns(_ text: String) -> [(text: String, isArabic: Bool)] {
        var runs: [(text: String, isArabic: Bool)] = []
        for piece in text.split(separator: " ", omittingEmptySubsequences: false).map(String.init).enumerated() {
            let word = piece.element
            let arabic = word.unicodeScalars.contains { $0.value == 0x0653 || ((0x06D6...0x06ED).contains($0.value) && $0.value != 0x06D4) }
            let text = (piece.offset == 0 ? "" : " ") + word
            if let last = runs.last, last.isArabic == arabic { runs[runs.count - 1].text += text } else { runs.append((text, arabic)) }
        }
        return runs
    }

    /// A heading's words as runs: its Arabic words apart (`isArabicWord`, or words
    /// the mushaf holds), to be set in the Arabic face.
    static func headingRuns(_ text: String) -> [(text: String, isArabic: Bool)] {
        var runs: [(text: String, isArabic: Bool)] = []
        let quoted = mushafRuns(text.split(whereSeparator: \.isWhitespace).map(String.init))
        var count = 0
        var word = ""
        func close() {
            guard !word.isEmpty else { return }
            let arabic = isArabicWord(word) || (count < quoted.count && quoted[count])
            count += 1
            if let last = runs.last, last.isArabic == arabic { runs[runs.count - 1].text += word } else { runs.append((word, arabic)) }
            word = ""
        }
        for character in text {
            if character.isWhitespace {
                close()
                if runs.isEmpty { runs.append((String(character), false)) } else { runs[runs.count - 1].text.append(character) }
            } else {
                word.append(character)
            }
        }
        close()
        return runs
    }

    /// Two-column pages scanned straight across: most lines open with Arabic
    /// and end with its Urdu. The Arabic is gathered into one quotation and
    /// the Urdu into the paragraph after it. The quotation is set as Qur'an
    /// only when the mushaf confirms it.
    private static func interlinearBlocks(_ lines: [String], check: QuranQuotation.Check) -> [Block]? {
        guard lines.count >= 3 else { return nil }
        var arabic: [String] = []
        var urdu: [String] = []
        var hits = 0
        for line in lines {
            let tokens = writtenWords(of: line)
            let quranic = markQuranic(tokens)
            let split = quranic.firstIndex(of: false) ?? tokens.count
            if split >= 2 && split < tokens.count { hits += 1 }
            if split > 0 { arabic.append(tokens[..<split].joined(separator: " ")) }
            if split < tokens.count { urdu.append(tokens[split...].joined(separator: " ")) }
        }
        guard Double(hits) >= 0.6 * Double(lines.count) else { return nil }
        let arabicText = arabic.joined(separator: " ")
        let arabicTokens = writtenWords(of: arabicText)
        var result: [Block] = QuranQuotation.isVerified(arabicTokens, check: check)
            ? [.quran(arabicText)]
            : [.arabic(arabicText)]
        if !urdu.isEmpty {
            result.append(.paragraph([Run(text: urdu.joined(separator: " "), isQuranic: false)]))
        }
        return result
    }

    // MARK: - Quranic Arabic

    /// Which tokens belong to a Qur'anic quotation: voweled Arabic (Urdu
    /// prose carries a vowel mark only now and then), ayah markers, and an
    /// unmarked Arabic word between two of them. A run shorter than three
    /// words is ordinary Urdu with a vowel mark.
    static func markQuranic(_ tokens: [String]) -> [Bool] {
        var marks = tokens.map(isQuranicWord)
        if tokens.count > 2 {
            for index in 1..<(tokens.count - 1) where !marks[index] && marks[index - 1] && marks[index + 1] {
                let word = tokens[index]
                if (!hasUrduLetters(word) || hasVowel(word) || isPauseOnly(word) || isBareNumber(word)) && word.count <= 8 { marks[index] = true }
            }
        }
        // An ayah's number printed bare after its last word.
        if let final = tokens.indices.last, final > 0, !marks[final], marks[final - 1],
           isBareNumber(tokens[final]) || isPauseOnly(tokens[final]) {
            marks[final] = true
        }
        // A pause or section mark opening a line of the Qur'an.
        if tokens.count > 1, !marks[0], marks[1], isPauseOnly(tokens[0]) { marks[0] = true }
        // Pause marks printed apart, between words of the Qur'an or after its last.
        var start = 1
        while start < tokens.count {
            guard !marks[start], marks[start - 1], isPauseOnly(tokens[start]) else { start += 1; continue }
            var end = start
            while end < tokens.count, !marks[end], isPauseOnly(tokens[end]) { end += 1 }
            if end == tokens.count || marks[end] { for position in start..<end { marks[position] = true } }
            start = end + 1
        }
        var index = 0
        while index < tokens.count {
            guard marks[index] else { index += 1; continue }
            var end = index
            while end < tokens.count && marks[end] { end += 1 }
            if end - index < 3 && !tokens[index..<end].contains(where: isAyahMarker) {
                for position in index..<end { marks[position] = false }
            }
            index = end
        }
        return marks
    }

    /// `markQuranic`, keeping only the runs the mushaf confirms. Arabic that
    /// only looked like a quotation stays in the prose as ordinary text.
    static func verifiedQuranic(_ tokens: [String], check: QuranQuotation.Check) -> [Bool] {
        var marks = markQuranic(tokens)
        var index = 0
        while index < tokens.count {
            guard marks[index] else { index += 1; continue }
            var end = index
            while end < tokens.count && marks[end] { end += 1 }
            if !QuranQuotation.isVerified(tokens[index..<end], check: check) {
                for position in index..<end { marks[position] = false }
            }
            index = end
        }
        return marks
    }

    private static func isQuranicWord(_ word: String) -> Bool {
        if isAyahMarker(word) { return true }
        let vowels = word.unicodeScalars.filter { harakat.contains($0.value) }.count
        return vowels >= 2 || (vowels >= 1 && !hasUrduLetters(word))
    }

    private static func isAyahMarker(_ word: String) -> Bool {
        word.contains("﴿") || word.contains("﴾")
    }

    /// A token that is only the mushaf's pause or end marks (ؕ ۚ ۝ ...), printed apart from its words.
    private static func isPauseOnly(_ word: String) -> Bool {
        !word.isEmpty && word.unicodeScalars.allSatisfy { (0x06D6...0x06ED).contains($0.value) || (0x0610...0x061A).contains($0.value)
            || (0x200B...0x200F).contains($0.value) || (0x06F0...0x06F9).contains($0.value) }
    }

    private static func hasVowel(_ word: String) -> Bool {
        word.unicodeScalars.contains { harakat.contains($0.value) }
    }

    private static func isBareNumber(_ word: String) -> Bool {
        !word.isEmpty && word.unicodeScalars.allSatisfy { CharacterSet.decimalDigits.contains($0) || $0.value == 0x25CB || $0.value == 0x06DD }
    }

    private static func hasUrduLetters(_ word: String) -> Bool {
        word.unicodeScalars.contains { urduOnlyLetters.contains($0.value) }
    }

    // MARK: - Set as printed: section breaks, title pages, pairs, verse

    /// A part that is only an ornament - "*****", "☆ ☆ ☆", "O-----O-----O" -
    /// is the break between two sections it was printed as: three signs at
    /// least, every one an ornament, with a star or a ring among them, or a
    /// rule of five dashes. A row of dots alone stays as printed.
    static func isSectionBreak(_ text: String) -> Bool {
        let signs = text.unicodeScalars.filter { !$0.properties.isWhitespace }
        guard signs.count >= 3, signs.allSatisfy({ ornamentSigns.contains($0) }) else { return false }
        return signs.contains(where: { ornamentMarks.contains($0) })
            || signs.filter({ ornamentRules.contains($0) }).count >= 5
    }

    /// A book's front page - its title page, the page of its printing
    /// details, its dedication - is set centred, as printed. It is among the
    /// work's first eight pages (a dedication, "انتساب", among its first
    /// twenty); it holds no table or footnote, and verse only under a
    /// heading; it opens with a heading, with Arabic, or with a short line
    /// that is not a sentence; its other parts are short (160 letters, 90 to
    /// a line), none a contents list; and it is neither a list nor prose.
    /// The Asrar books open with their surah, not with a title page.
    static func isTitlePage(bookID: String, number: Int, parts: [Part], isContents: Bool) -> Bool {
        guard !isContents, !bookID.hasPrefix("asrar-"), let first = parts.first else { return false }
        let opening = first.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard number <= 8 || (number <= 20 && opening.hasPrefix("انتساب")) else { return false }
        if parts.contains(where: { $0.kind == .table || $0.kind == .footnote }) { return false }
        if parts.contains(where: { $0.kind == .verse }) && first.kind != .heading { return false }
        switch first.kind {
        case .heading, .arabic:
            break
        case .paragraph:
            if letterCount(opening) > 60 || endsSentence(opening) { return false }
        default:
            return false
        }
        let shown = parts.filter { !isSectionBreak($0.text) }
            .map { Part(kind: $0.kind, text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard shown.count >= 2 else { return false }
        for part in shown {
            if letterCount(part.text) > 160 || isContentsList(part.text) { return false }
            if part.text.split(separator: "\n").contains(where: { letterCount($0.trimmingCharacters(in: .whitespaces)) > 90 }) {
                return false
            }
        }
        let prose = shown.filter { $0.kind == .heading || $0.kind == .paragraph }.map(\.text)
        guard !prose.isEmpty else { return true }
        if prose.filter(startsListItem).count * 2 >= prose.count { return false }
        return prose.filter(endsSentence).count * 2 <= prose.count
    }

    /// A quotation printed beside its translation, one to a row ("Arabic |
    /// Urdu"), drawn as the quotation over its translation rather than as a
    /// table: one to three rows of two cells, each of two words or more and
    /// neither a number nor longer than 200 letters, the quotation without
    /// the letters only Urdu writes (ے ں ٹ ڈ ڑ) and its translation with one.
    static func isTranslationPairs(_ rows: [[String]]) -> Bool {
        guard (1...3).contains(rows.count) else { return false }
        return rows.allSatisfy { row in
            guard row.count == 2,
                  row.allSatisfy({ !$0.isEmpty && !isNumberCell($0) && writtenWords(of: $0).count >= 2 && letterCount($0) <= 200 })
            else { return false }
            return !row[0].unicodeScalars.contains(where: { urduMarkers.contains($0.value) })
                && row[1].unicodeScalars.contains(where: { urduMarkers.contains($0.value) })
        }
    }

    /// For a table of quotations beside their translations
    /// (`isTranslationPairs`), row by row, the words of its quotation the
    /// mushaf confirms (`pairQuote(in:check:)`); empty for any other table, a
    /// contents page's or a lesson's, and for pairs it confirms none of.
    private static func pairQuotes(of rows: [[String]], check: QuranQuotation.Check) -> [Range<Int>?] {
        guard isTranslationPairs(rows) else { return [] }
        let quotes = rows.map { pairQuote(in: $0[0], check: check) }
        return quotes.contains { $0 != nil } ? quotes : []
    }

    /// Where the quotation of a pair lies in its cell, in UTF-16, when the
    /// mushaf confirms it, or nil: from its first Arabic word to its last, or
    /// to the sign closing its ayah, before a short citation in brackets at
    /// the end. A list's mark before it ("1-", "i-") and the citation stay
    /// the cell's own.
    private static func pairQuote(in cell: String, check: QuranQuotation.Check) -> Range<Int>? {
        let ranges = cell.unicodeScalars.split(whereSeparator: { $0.properties.isWhitespace }).map { $0.startIndex..<$0.endIndex }
        let words = ranges.map { string(cell.unicodeScalars[$0]) }
        guard let first = words.firstIndex(where: holdsArabicLetter) else { return nil }
        var end = trailingCitationStart(words) ?? words.count
        while end > first, !holdsArabicLetter(words[end - 1]), !endsAyah(cell.unicodeScalars[ranges[end - 1]]) { end -= 1 }
        guard end > first, QuranQuotation.isVerified(words[first..<end], check: check) else { return nil }
        let lower = cell.utf16.distance(from: cell.startIndex, to: ranges[first].lowerBound)
        let upper = cell.utf16.distance(from: cell.startIndex, to: ranges[end - 1].upperBound)
        return lower..<upper
    }

    /// Whether `word` holds a letter of the Arabic script: a number, a sign
    /// or a Latin "i-" holds none.
    private static func holdsArabicLetter(_ word: String) -> Bool {
        word.unicodeScalars.contains { scalar in
            guard isLetter(scalar) else { return false }
            switch scalar.value {
            case 0x0600...0x06FF, 0x0750...0x077F, 0x08A0...0x08FF, 0xFB50...0xFDFF, 0xFE70...0xFEFF: return true
            default: return false
            }
        }
    }

    /// A printed line of verse too long for the width, cut in two at the
    /// space nearest its middle (by letters, marks apart; the first such
    /// space where two are as near), so that no word stands alone on a
    /// line. A line of one word stays whole.
    static func verseHalves(_ line: String) -> [String] {
        // Cut scalar by scalar, as on Android and desktop: a space with a
        // mark on it is one Character, and a cut by Character would miss it.
        let words = line.unicodeScalars.split(separator: " ").map { string($0) }
        guard words.count > 1 else { return [line] }
        let total = letterCount(words.joined(separator: " "))
        var best = Int.max
        var cut = 1
        for index in 1..<words.count {
            let gap = abs(total - 2 * letterCount(words[..<index].joined(separator: " ")))
            if gap < best {
                best = gap
                cut = index
            }
        }
        return [words[..<cut].joined(separator: " "), words[cut...].joined(separator: " ")]
    }

    /// The lines that credit an article's speech before its text: "Translated
    /// Speech of / His Eminence … / Shaikh …" in English, or in its Urdu
    /// translation a third line "کے خطاب کے انگریزی ترجمے کا اردو ترجمہ",
    /// with the short lines straight after them - the talk's title, place
    /// and date, three at most, each 60 letters or fewer and not ending in a
    /// sign that ends or continues a sentence. `rest` is the article without
    /// them, a paragraph they began keeping its other lines. An article that
    /// does not open so has no credit and is returned whole.
    static func articleCredit(_ paragraphs: [String]) -> (lines: [String], rest: [String]) {
        var lines: [(paragraph: Int, text: String)] = []
        for (index, paragraph) in paragraphs.enumerated() {
            for line in paragraph.components(separatedBy: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { lines.append((index, trimmed)) }
            }
        }
        let english = lines.first.map { $0.text.lowercased() == "translated speech of" } ?? false
        let urdu = lines.count > 2 && lines[2].text == "کے خطاب کے انگریزی ترجمے کا اردو ترجمہ"
        guard english || urdu, lines.count > 3 else { return ([], paragraphs) }
        var count = 3
        while count < 6, count + 1 < lines.count, letterCount(lines[count].text) <= 60,
              let last = lines[count].text.unicodeScalars.last(where: { !closers.contains($0) }),
              !creditStops.contains(last) {
            count += 1
        }
        let credit = lines[..<count].map(\.text)
        var rest: [String] = []
        for (index, paragraph) in paragraphs.enumerated() {
            let used = lines[..<count].filter { $0.paragraph == index }.count
            if used == 0 {
                rest.append(paragraph)
            } else {
                let left = lines[count...].filter { $0.paragraph == index }.map(\.text)
                if !left.isEmpty { rest.append(left.joined(separator: "\n")) }
            }
        }
        return (credit, rest)
    }

    /// An article's credit (`articleCredit`) as a page of its own, set
    /// centred: the three lines that credit the speech together, small; a
    /// title as a heading, a place or a date small; then a break before
    /// the text.
    static func articleCreditPage(_ lines: [String]) -> Page {
        guard lines.count >= 3 else { return Page(isContents: false, blocks: []) }
        var blocks: [Block] = [.caption(lines[..<3].joined(separator: "\n"))]
        for line in lines.dropFirst(3) {
            let dated = line.range(of: #"\p{Nd}{4}"#, options: .regularExpression) != nil
            blocks.append(dated || letterCount(line) <= 20 ? .caption(line) : .heading(line))
        }
        blocks.append(.separator(""))
        var page = Page(isContents: false, blocks: blocks)
        page.isTitlePage = true
        return page
    }

    /// Characters, marks apart: a letter with its vowel is one.
    static func letterCount(_ text: String) -> Int {
        text.unicodeScalars.filter { !isMark($0) }.count
    }

    /// Text that ends a sentence: its last sign, quotes and brackets that
    /// close it apart, is a full stop or a question or exclamation mark.
    private static func endsSentence(_ text: String) -> Bool {
        let signs = Array(text.unicodeScalars)
        guard let last = signs.last(where: { !closers.contains($0) && !$0.properties.isWhitespace }) else { return false }
        return sentenceEnds.contains(last)
    }

    /// A list's item: a number with its sign ("1.", "(2)", "۳۔"), a bullet
    /// ("☆", "•"), or a letter with its sign ("a.", "ب-").
    private static func startsListItem(_ text: String) -> Bool {
        text.range(of: #"^(?:\(?[0-9٠-٩۰-۹]+ *[).۔\-]|[☆★✿•○□◦✦❁]|[A-Za-z] *[.)] |[ا-ی] *[-۔.)] )"#, options: .regularExpression) != nil
    }

    // MARK: - Joining pages

    /// A paragraph of words that stops before its sentence does. One that
    /// ends in a question, or in a quote or bracket closing a sentence, has
    /// ended; a row of stars or a rule is no sentence.
    private static func endsMidSentence(_ runs: [Run]) -> Bool {
        guard let text = runs.last?.text.trimmingCharacters(in: .whitespaces) else { return false }
        let signs = Array(text.unicodeScalars).filter { !isMark($0) }
        guard let last = signs.last, !terminatorScalars.contains(last), !sentenceEnds.contains(last) else { return false }
        if let closed = signs.reversed().first(where: { !$0.properties.isWhitespace && !closers.contains($0) }),
           sentenceEnds.contains(closed) {
            return false
        }
        return runs.contains { run in run.text.unicodeScalars.contains(where: isLetter) }
    }

    /// `fragment` on the last printed line of `tail`, and where it begins.
    private static func joining(_ fragment: String, to tail: [Run]) -> (runs: [Run], carried: Carried) {
        guard let last = tail.last, !last.isQuranic else {
            return (tail + [Run(text: fragment, isQuranic: false)], Carried(run: tail.count, offset: 0))
        }
        var runs = tail
        runs[runs.count - 1].text += " " + fragment
        return (runs, Carried(run: runs.count - 1, offset: last.text.utf16.count + 1))
    }

    /// The words of a laid-out page, an article or a narration, cut at white
    /// space scalar by scalar. A space and a mark after it ("موسیٰ ؑ", a
    /// pause sign) are one Character, and it is white space: a split by
    /// Character drops the mark with the space.
    private static func writtenWords(of text: String) -> [String] {
        text.unicodeScalars.split(whereSeparator: { $0.properties.isWhitespace }).map { string($0) }
    }

    private static func string(_ scalars: some Sequence<Unicode.Scalar>) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: return true
        default: return false
        }
    }

    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: return true
        default: return false
        }
    }

    // MARK: - Character sets

    private static let harakat = Set<UInt32>(0x064B...0x0652).union([0x0670])
    /// Letters Urdu writes and Qur'anic Arabic does not (ک ی ہ are the Urdu
    /// forms of ك ي ه). Compared as scalars: a letter carrying a vowel mark
    /// is one Character with the mark.
    private static let urduOnlyLetters = Set("ٹڈڑںےۓھہکیگپچژ".unicodeScalars.map(\.value))
    private static let digits: Set<Character> = Set("0123456789٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹")
    private static let noiseCharacters: Set<Character> = digits.union(" .,:;-–—()[]/۔،*")
    private static let terminators: Set<Character> = Set("۔؟!.:”\"؛")
    /// The same signs as scalars: a sign with a mark on it is one Character.
    private static let terminatorScalars: Set<Unicode.Scalar> = Set("۔؟!.:”\"؛".unicodeScalars)
    /// Where a sentence carried across a page break may end.
    private static let sentenceEnds: Set<Unicode.Scalar> = Set("۔؟!.?".unicodeScalars)
    /// What may stand after the mark that ends a sentence, closing it.
    private static let closers: Set<Unicode.Scalar> = Set("'\"‘’“”)]»›".unicodeScalars)
    /// What is carried along with that mark.
    private static let goesWithTheEnd: Set<Unicode.Scalar> = Set("'\"‘’“”)]».۔؟!".unicodeScalars)
    /// The number of a list's next item or of a verse: "10.", "۲۔".
    private static let serialNumber = #"^[(\[]?\p{Nd}+[.۔)\]\s-]*$"#
    /// The most text carried back to the page before; longer than this, the
    /// sentence stays on its own page.
    private static let maximumCarriedCharacters = 240
    /// Brackets around a citation after a quotation: "(البقرۃ:۲۵۵)", "[الزمر: ٤٥]".
    private static let citationOpeners: Set<Character> = ["(", "["]
    private static let citationClosers: Set<Character> = [")", "]"]
    /// What may follow a citation's closing bracket.
    private static let citationPunctuation = CharacterSet(charactersIn: ".,،۔:;؛")
    /// The longest citation, in words: "(سورۃ آل عمران: ۱۴۴)" is four.
    private static let maximumCitationWords = 5
    /// The signs a run of which leaves words of a quotation out, and how many
    /// make one: three dots or more, "…", or three Urdu full stops or more.
    private static let elisionRuns: [Unicode.Scalar: Int] = [".": 3, "…": 1, "۔": 3]
    /// The signs a printed section break is made of (`isSectionBreak`)...
    private static let ornamentSigns: Set<Unicode.Scalar> = Set("*☆★✩✪✿❀❁۞○◦•·∙oO.-–—_=~ـ٭※⁂".unicodeScalars)
    /// ...the stars and rings one of which makes it a break...
    private static let ornamentMarks: Set<Unicode.Scalar> = Set("*☆★✩✪✿❀❁۞○◦•٭※⁂O".unicodeScalars)
    /// ...and the dashes five of which do.
    private static let ornamentRules: Set<Unicode.Scalar> = Set("-–—_=ـ".unicodeScalars)
    /// Letters Urdu writes and neither Arabic nor Persian does.
    private static let urduMarkers = Set("ےںٹڈڑ".unicodeScalars.map(\.value))
    /// What a credit's title, place or date does not end with.
    private static let creditStops: Set<Unicode.Scalar> = Set(".,;:!?۔،؛؟".unicodeScalars)
}
