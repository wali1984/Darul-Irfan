import Foundation

/// Recognises Qur'anic quotations inside book and tafsir text by finding them
/// in the mushaf the app ships (quran_ayahs.json).
///
/// The books quote hadith, du'as and Arabic sayings that look like a
/// quotation from the Qur'an, and some quote an ayah inexactly. Set in the
/// Qur'an face, all of it would read as scripture. So the face is kept for
/// Arabic whose every run of words is in the mushaf, in the same order; the
/// rest is shown as the book's own Arabic.
///
/// The books spell alif and the hamza in their own way: a full alif where the
/// mushaf has the small one (a vowel mark, so never compared), none where it
/// has one, a hamza on another seat or on none. So a book's words are compared
/// in three ways (`Way`), and a quotation is the Qur'an when any one of them
/// finds it. The desktop app's src/quran-quotation.js is the same test, and
/// the word lists of Fixtures/quran-quotation-vectors.json hold both to the
/// same answers.
enum QuranQuotation {
    /// How closely a quotation must follow the mushaf.
    enum Check: Sendable, Equatable {
        /// The same letters in the same order. Vowel marks are not compared,
        /// because the books and the mushaf write them differently. Every
        /// book page is compared this way, in each of the three `Way`s.
        case letters
        /// The same letters and the same vowel marks. For tafsir text whose
        /// letters can be right while a vowel is wrong.
        case exact
    }

    /// The three ways the `.letters` check compares words with the mushaf. A
    /// quotation is the Qur'an when any one of them finds it.
    enum Way: CaseIterable, Sendable {
        /// Letter for letter: the check as it was before the other two.
        case letters
        /// With no alif: every form of it (U+0627, U+0623, U+0625, U+0622,
        /// U+0671, U+0672, U+0673) is left out of the words.
        case withoutAlif
        /// With no alif, hamza or hamza seat: as `withoutAlif`, and U+0621,
        /// U+0626 and U+0624 are left out too.
        case withoutAlifOrHamza
    }

    /// The fewest keys compared, by either check and in every way: one or two
    /// words are too common to tell scripture from prose, and the index holds
    /// runs of three and of four keys.
    private static let fewestKeys = 3

    /// True when the words, in order, are found in the mushaf. Needs at least
    /// three words: one or two are too common to tell scripture from prose.
    ///
    /// The words are compared as written and once more with every one-letter
    /// word joined to the next (see `keys(of:check:joiningLetters:)`), so a
    /// quotation matches whether or not it divides the words as the mushaf
    /// does. The `.letters` check does this in each of the three `Way`s.
    static func isVerified<S: Sequence>(_ words: S, check: Check) -> Bool where S.Element == String {
        let list = Array(words)
        if check == .letters {
            return Way.allCases.contains { isFound(list, way: $0) }
        }
        return isKnown(keys(of: list, check: check, joiningLetters: false), check: check)
            || isKnown(keys(of: list, check: check, joiningLetters: true), check: check)
    }

    /// True when one way finds the words in the mushaf, as written or with
    /// every one-letter word joined to the next.
    static func isFound(_ words: [String], way: Way) -> Bool {
        // Asked before the mushaf index: no way gives more keys than the
        // words give letter for letter, as written, and fewer than
        // `fewestKeys` are never compared, so this refuses nothing a way
        // would find. A key is any word that holds a letter of category Lo,
        // and U+FDFA and U+FDFB are such letters. So Latin words and digits
        // give no key and build no index, but English with three or more of
        // those signs builds it here, as Urdu or Arabic of three words does.
        // That is why every caller warms the index up first, off the main
        // thread (`warmUp()`).
        let plainLetters = keys(of: words, check: .letters, joiningLetters: false)
        guard plainLetters.count >= fewestKeys else { return false }
        guard let own = wayIndex(for: way) else {
            return isKnown(plainLetters, check: .letters)
                || isKnown(keys(of: words, check: .letters, joiningLetters: true), check: .letters)
        }
        let plain = keys(of: words, leavingOut: way, alphabet: own.alphabet, joiningLetters: false)
        if isKnown(plain, way: way, own: own) { return true }
        let joined = keys(of: words, leavingOut: way, alphabet: own.alphabet, joiningLetters: true)
        return isKnown(joined, way: way, own: own)
    }

    /// True when every run of three or four keys is a run in the mushaf.
    private static func isKnown(_ compared: [String], check: Check) -> Bool {
        guard compared.count >= fewestKeys else { return false }
        let n = min(4, compared.count)
        let known = index.grams(n: n, check: check)
        guard !known.isEmpty else { return false }
        for start in 0...(compared.count - n) where !known.contains(hash(compared[start..<(start + n)])) {
            return false
        }
        return true
    }

    /// As `isKnown(_:check:)`, in a way without alif, against the runs that
    /// way holds. And where the way leaves the last key one letter, the last
    /// run must also close an ayah of the mushaf on a key of one letter:
    /// without alif the Urdu "un" or "us" after a quotation is one letter, as
    /// are some of the Qur'an's commonest words.
    private static func isKnown(_ compared: [String], way: Way, own: WayIndex) -> Bool {
        guard compared.count >= fewestKeys else { return false }
        let n = min(4, compared.count)
        let runs = n == 3 ? index.tolerant.runs3 : index.tolerant.runs4
        let tag = bit(of: way)
        for start in 0...(compared.count - n) where !holds(runs, hash(compared[start..<(start + n)]), bit: tag) {
            return false
        }
        guard let last = compared.last, last.unicodeScalars.count == 1 else { return true }
        let ends = n == 3 ? own.ayahEnds3 : own.ayahEnds4
        return ends.contains(hash(compared[(compared.count - n)...]))
    }

    /// Builds the mushaf index now, off the main thread, so the first page or
    /// tafsir entry laid out on the main thread does not pause for it.
    static func warmUp() {
        _ = index
    }

    // MARK: - Mushaf index

    private struct Index: Sendable {
        var letters3: Set<Int>
        var letters4: Set<Int>
        var exact3: Set<Int>
        var exact4: Set<Int>
        /// The two ways without alif.
        var tolerant: TolerantIndex

        func grams(n: Int, check: Check) -> Set<Int> {
            switch check {
            case .letters: return n == 3 ? letters3 : letters4
            case .exact: return n == 3 ? exact3 : exact4
            }
        }
    }

    /// Every run of three and of four consecutive words in the mushaf, across
    /// ayah ends (a quotation can span ayat). Built once, on first use.
    private static let index: Index = {
        let ayahs = SeedBundle.quranAyahs().sorted {
            ($0.surahNumber, $0.ayahNumber) < ($1.surahNumber, $1.ayahNumber)
        }
        // The ways without alif first: what they hold only while being built
        // is let go before the letters and the vowel marks are keyed.
        let tolerant = tolerantIndex(of: ayahs.map(\.textArabic))
        // Each ayah keyed on its own, as written and with its one-letter
        // words joined, so a quotation that starts or ends where an ayah
        // does lines up with it word for word.
        var letterKeys: [String] = []
        var joinedLetterKeys: [String] = []
        var exactKeys: [String] = []
        var joinedExactKeys: [String] = []
        for ayah in ayahs {
            let text = [ayah.textArabic]
            letterKeys.append(contentsOf: keys(of: text, check: .letters, joiningLetters: false))
            joinedLetterKeys.append(contentsOf: keys(of: text, check: .letters, joiningLetters: true))
            exactKeys.append(contentsOf: keys(of: text, check: .exact, joiningLetters: false))
            joinedExactKeys.append(contentsOf: keys(of: text, check: .exact, joiningLetters: true))
        }
        return Index(
            letters3: grams(letterKeys, 3).union(grams(joinedLetterKeys, 3)),
            letters4: grams(letterKeys, 4).union(grams(joinedLetterKeys, 4)),
            exact3: grams(exactKeys, 3).union(grams(joinedExactKeys, 3)),
            exact4: grams(exactKeys, 4).union(grams(joinedExactKeys, 4)),
            tolerant: tolerant
        )
    }()

    /// The words reduced to what is compared, in order.
    ///
    /// With `joiningLetters`, a word of a single letter is joined to the word
    /// after it. The bundled mushaf is divided for word-by-word reading and
    /// sometimes sets a letter apart ("وَ قُوْلُوا", "اَ يَّـتُهَا") where a book
    /// prints one word, and a book sometimes does the same where the mushaf
    /// does not; joined on both sides, the spacing no longer decides. A letter
    /// left over at the end belongs to a word the quotation stops before - the
    /// "وَ" of the next ayah, or a sign printed as a letter (ع for a ruku, ط for
    /// a pause) - and is not compared.
    private static func keys<S: Sequence>(of words: S, check: Check, joiningLetters: Bool) -> [String]
        where S.Element == String {
        var result: [String] = []
        var pending = ""
        for word in words {
            for part in parts(of: word) {
                let reduced = key(for: part, check: check)
                if reduced.key.isEmpty { continue }
                if joiningLetters && reduced.letters == 1 {
                    pending += reduced.key
                } else {
                    result.append(pending + reduced.key)
                    pending = ""
                }
            }
        }
        return result
    }

    /// Words split at spaces and at invisible separators: the mushaf text
    /// joins some words with a zero-width space.
    private static func parts(of text: String) -> [String] {
        var parts: [String] = []
        var current = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar.properties.isWhitespace || scalar.properties.generalCategory == .format {
                if !current.isEmpty { parts.append(String(current)); current = String.UnicodeScalarView() }
            } else {
                current.append(scalar)
            }
        }
        if !current.isEmpty { parts.append(String(current)) }
        return parts
    }

    /// A word reduced to what is compared, and how many letters it has: its
    /// letters, with the Arabic and Urdu forms of one letter folded together,
    /// and for `.exact` its vowel marks as well. Pause signs, ayah numbers
    /// and punctuation are dropped.
    private static func key(for word: String, check: Check) -> (key: String, letters: Int) {
        var view = String.UnicodeScalarView()
        var letters = 0
        for scalar in word.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .otherLetter:
                letters += 1
                view.append(folded(scalar))
            case .nonspacingMark where check == .exact:
                // The small pause signs are reading aids, not the word.
                if (0x06D6...0x06DC).contains(scalar.value) { continue }
                // The IndoPak jazm and the plain sukun are the same mark.
                view.append(scalar.value == 0x06E1 ? "\u{0652}" : scalar)
            case .modifierLetter where check == .exact && scalar.value != 0x0640:
                view.append(scalar)
            default:
                continue
            }
        }
        return (String(view), letters)
    }

    /// One letter for the forms the mushaf and the books write differently.
    /// The mushaf's IndoPak text seats a medial yeh, and a hamza on one, on a
    /// dotless letter (ٮ, U+066E: اُولٰٓٮِٕكَ, اَدۡرٰٮكَ) where the books write ئ
    /// or ی; without this, an ayah with such a word never matched a book.
    private static func folded(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
        if scalar.value == 0x066E { return "\u{06CC}" }
        return SearchNormalizer.foldedLetter(scalar)
    }

    private static func grams(_ keys: [String], _ n: Int) -> Set<Int> {
        guard keys.count >= n else { return [] }
        var result = Set<Int>(minimumCapacity: keys.count)
        for start in 0...(keys.count - n) {
            result.insert(hash(keys[start..<(start + n)]))
        }
        return result
    }

    private static func hash(_ keys: ArraySlice<String>) -> Int {
        var hasher = Hasher()
        for key in keys { hasher.combine(key) }
        return hasher.finalize()
    }

    // MARK: - The ways without alif

    /// What one way without alif compares with, besides its runs.
    fileprivate struct WayIndex: Sendable {
        /// The letters the mushaf writes in this way, folded.
        var alphabet: Set<UInt32>
        /// The hashes of the runs of three and of four keys that close an
        /// ayah on a key of one letter.
        var ayahEnds3: Set<Int>
        var ayahEnds4: Set<Int>
    }

    /// The two ways without alif, built with the rest of the index.
    ///
    /// Their runs share one sorted array for each length: each run's hash
    /// with its two lowest bits replaced by the bits of the ways that hold it
    /// (`bit(of:)`), once. The two ways share most of their runs, so the
    /// shipped mushaf takes 87,857 and 103,038 entries (1.5 MB), where a set
    /// of hashes for each way and length would take about 4.2 MB.
    fileprivate struct TolerantIndex: Sendable {
        var runs3: [Int]
        var runs4: [Int]
        var withoutAlif: WayIndex
        var withoutAlifOrHamza: WayIndex
    }

    /// The two lowest bits of an entry of `TolerantIndex`'s runs.
    private static let wayBits = 0b11

    /// The bit that stands for a way without alif in `TolerantIndex`'s runs.
    private static func bit(of way: Way) -> Int {
        switch way {
        case .letters: return 0
        case .withoutAlif: return 0b01
        case .withoutAlifOrHamza: return 0b10
        }
    }

    /// A way's own index; none for `.letters`, which has the runs above.
    private static func wayIndex(for way: Way) -> WayIndex? {
        switch way {
        case .letters: return nil
        case .withoutAlif: return index.tolerant.withoutAlif
        case .withoutAlifOrHamza: return index.tolerant.withoutAlifOrHamza
        }
    }

    /// Whether a way leaves this letter out. Asked before the letter is
    /// folded: without hamza, U+0626 and U+0624 are left out, while U+064A,
    /// U+06CC and U+0648, the letters they fold to, are kept.
    private static func leavesOut(_ scalar: Unicode.Scalar, way: Way) -> Bool {
        switch scalar.value {
        case 0x0627, 0x0623, 0x0625, 0x0622, 0x0671, 0x0672, 0x0673:
            return way != .letters
        case 0x0621, 0x0626, 0x0624:
            return way == .withoutAlifOrHamza
        default:
            return false
        }
    }

    /// The words reduced to their folded letters in a way without alif, less
    /// the letters it leaves out, as `keys(of:check:joiningLetters:)` reduces
    /// them for the letters, with two differences. A word none of whose
    /// letters the mushaf writes in this way (`alphabet`) - an Urdu letter
    /// standing alone, a sign printed as a letter - is passed over. And a
    /// letter left over at the end is a key of its own: without alif the Urdu
    /// "un" or "us" is one letter, which joined to nothing would end a
    /// quotation unseen.
    private static func keys(of words: [String], leavingOut way: Way, alphabet: Set<UInt32>,
                             joiningLetters: Bool) -> [String] {
        var result: [String] = []
        var pending = ""
        for word in words {
            for part in parts(of: word) {
                var view = String.UnicodeScalarView()
                var letters = 0
                var known = false
                for scalar in part.unicodeScalars {
                    guard scalar.properties.generalCategory == .otherLetter, !leavesOut(scalar, way: way) else { continue }
                    let letter = folded(scalar)
                    view.append(letter)
                    letters += 1
                    if alphabet.contains(letter.value) { known = true }
                }
                guard letters > 0, known else { continue }
                let key = String(view)
                if joiningLetters && letters == 1 {
                    pending += key
                } else {
                    result.append(pending + key)
                    pending = ""
                }
            }
        }
        if !pending.isEmpty { result.append(pending) }
        return result
    }

    /// The two ways without alif over the mushaf's ayat, in order.
    private static func tolerantIndex(of texts: [String]) -> TolerantIndex {
        var runs3: [Int] = []
        var runs4: [Int] = []
        let withoutAlif = buildWayIndex(.withoutAlif, over: texts, runs3: &runs3, runs4: &runs4)
        // Put together now, so the second way adds to half as many.
        runs3 = merged(runs3)
        runs4 = merged(runs4)
        let withoutAlifOrHamza = buildWayIndex(.withoutAlifOrHamza, over: texts, runs3: &runs3, runs4: &runs4)
        return TolerantIndex(runs3: merged(runs3), runs4: merged(runs4),
                             withoutAlif: withoutAlif, withoutAlifOrHamza: withoutAlifOrHamza)
    }

    /// One way without alif: the letters the mushaf writes in it, and its
    /// runs of three and of four keys, tagged with its bit and added to
    /// `runs3` and `runs4`. Each ayah is keyed on its own, as for the
    /// letters, so a letter left over at its end is a key of its own; where
    /// the keys so far end on such a key, the runs that end there are noted.
    private static func buildWayIndex(_ way: Way, over texts: [String],
                                      runs3: inout [Int], runs4: inout [Int]) -> WayIndex {
        var alphabet = Set<UInt32>()
        for text in texts {
            for scalar in text.unicodeScalars {
                guard scalar.properties.generalCategory == .otherLetter, !leavesOut(scalar, way: way) else { continue }
                alphabet.insert(folded(scalar).value)
            }
        }
        let tag = bit(of: way)
        var ends3 = Set<Int>()
        var ends4 = Set<Int>()
        for joining in [false, true] {
            var all: [String] = []
            for text in texts {
                all.append(contentsOf: keys(of: [text], leavingOut: way, alphabet: alphabet, joiningLetters: joining))
                guard let last = all.last, last.unicodeScalars.count == 1 else { continue }
                if all.count >= 3 { ends3.insert(hash(all[(all.count - 3)...])) }
                if all.count >= 4 { ends4.insert(hash(all[(all.count - 4)...])) }
            }
            runs3 += taggedRuns(all, 3, bit: tag)
            runs4 += taggedRuns(all, 4, bit: tag)
        }
        return WayIndex(alphabet: alphabet, ayahEnds3: ends3, ayahEnds4: ends4)
    }

    /// The hash of every run of `n` keys, each tagged with a way's bit.
    private static func taggedRuns(_ keys: [String], _ n: Int, bit: Int) -> [Int] {
        guard keys.count >= n else { return [] }
        return (0...(keys.count - n)).map { start in (hash(keys[start..<(start + n)]) & ~wayBits) | bit }
    }

    /// The tagged hashes in order, one entry for each run, carrying the bits
    /// of every way that holds it.
    private static func merged(_ tagged: [Int]) -> [Int] {
        let ordered = tagged.sorted()
        var count = 0
        for (offset, value) in ordered.enumerated() where offset == 0 || !isSameRun(ordered[offset - 1], value) {
            count += 1
        }
        var result: [Int] = []
        result.reserveCapacity(count)
        for value in ordered {
            if let last = result.last, isSameRun(last, value) {
                result[result.count - 1] = last | value
            } else {
                result.append(value)
            }
        }
        return result
    }

    /// Whether two tagged hashes are of the same run.
    private static func isSameRun(_ first: Int, _ second: Int) -> Bool {
        (first & ~wayBits) == (second & ~wayBits)
    }

    /// Whether `runs`, sorted as `TolerantIndex` holds them, have the run with
    /// this hash for the way with this bit. A binary search: at most 17 looks
    /// in the shipped mushaf's arrays.
    private static func holds(_ runs: [Int], _ value: Int, bit: Int) -> Bool {
        let wanted = value & ~wayBits
        var low = 0
        var high = runs.count
        while low < high {
            let middle = (low + high) / 2
            if (runs[middle] & ~wayBits) < wanted {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low < runs.count && isSameRun(runs[low], value) && (runs[low] & bit) != 0
    }

    // MARK: - For the tests

    /// How many runs of three and of four keys a way's index holds, both
    /// joining modes together, and how many of them close an ayah on a key
    /// of one letter.
    static func census(of way: Way) -> (runs3: Int, runs4: Int, ayahEnds3: Int, ayahEnds4: Int) {
        guard let own = wayIndex(for: way) else {
            return (index.letters3.count, index.letters4.count, 0, 0)
        }
        let tag = bit(of: way)
        return (index.tolerant.runs3.filter { ($0 & tag) != 0 }.count,
                index.tolerant.runs4.filter { ($0 & tag) != 0 }.count,
                own.ayahEnds3.count, own.ayahEnds4.count)
    }

    /// The letters a way without alif compares, folded: those the mushaf
    /// writes in it. None for `.letters`, which compares every letter.
    static func alphabet(of way: Way) -> Set<UInt32> {
        wayIndex(for: way)?.alphabet ?? []
    }
}
