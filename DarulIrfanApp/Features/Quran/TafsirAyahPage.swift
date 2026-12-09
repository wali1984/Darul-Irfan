import Foundation

/// Where a printed tafsir volume opens for one ayah: in the one volume that
/// holds the ayah, at the page where the ayah's own printed block begins.
///
/// The pages come from the books' verse links (`book_links.json`), which
/// name the ayat each page quotes or explains. A commentary often quotes an
/// ayah before its own block, so the first page that names an ayah is not
/// always its place; the rule follows the order of the print instead:
///
/// 1. The volume: the only one, or - a surah over several Akram-ut-Tafaseer
///    parahs - the one whose parah holds the ayah by the IndoPak juz table.
/// 2. The volume's ayat: those of the surah that this volume holds.
/// 3. The window: from the page where the surah begins in the book to the
///    page where the next surah begins (that page counted), else to the end.
/// 4. The pages of the window that name each ayah ("q:S:A", or "q:S:X-Y"
///    with X <= A <= Y). Links to other surahs do not count.
/// 5. An ayah's first page: the first of them that looks like its printed
///    block (the page also names the ayah before or after it, the next page
///    names the ayah or the one after it, or the page before names the one
///    before it); with none such, the first page that names it.
/// 6. The longest run of first pages that never goes back a page, over the
///    volume's ayat in order: the ayat in it open at their first page.
/// 7. Any other named ayah: its first block-like page between the pages of
///    the ayat of the run around it.
/// 8. Otherwise the page of the nearest ayah of the run in its own ruku
///    before it, else after it; else that of the ayah of the run before it;
///    else the window's first page, where the surah begins.
///
/// The Android and desktop apps follow the same rule with the same ties,
/// held to it by the same test vectors.
enum TafsirAyahPage {
    /// How an ayah's page was found.
    enum How: String, Sendable, Equatable {
        /// The ayah's own block, in the order of the print.
        case holds
        /// Named out of order: its first block-like page between the pages
        /// of the ayat around it.
        case between
        /// Not named: the page of the ayah before it in its ruku.
        case rukuBefore = "ruku before"
        /// Not named: the page of the ayah after it in its ruku.
        case rukuAfter = "ruku after"
        /// Not named: the page of the ayah before it.
        case after
        /// Nothing to go by: where the surah begins in the volume.
        case start
    }

    /// A page of the volume and how it was found.
    struct Place: Equatable, Sendable {
        var page: Int
        var how: How
    }

    // MARK: - The volume

    /// The parah an Akram-ut-Tafaseer volume holds: N for
    /// `tafaseer-parah-N` and for its second part, `tafaseer-parah-N-part-2`.
    static func parah(ofBook id: String) -> Int? {
        let prefix = "tafaseer-parah-"
        guard id.hasPrefix(prefix) else { return nil }
        let parts = String(id.dropFirst(prefix.count)).components(separatedBy: "-part-")
        guard parts.count <= 2, let parah = wholeNumber(parts[0]) else { return nil }
        if parts.count == 2, wholeNumber(parts[1]) == nil { return nil }
        return parah
    }

    /// The volume that holds the ayah: the only one, or the one whose parah
    /// is the ayah's juz. Nil when none of several does.
    static func holdingVolume(_ volumes: [TafsirVolume], surah: Int, ayah: Int) -> TafsirVolume? {
        guard volumes.count > 1 else { return volumes.first }
        let juz = QuranDivisions.juz(surah: surah, ayah: ayah)
        return volumes.first { parah(ofBook: $0.bookID) == juz }
    }

    // MARK: - The page

    /// Where `volume` opens for the ayah. `volumes` are the work's volumes
    /// of the surah in the sheet's language, `volume` the one of them that
    /// holds the ayah, `nextSurahStart` the page where the next surah begins
    /// in the same book, and `links` the book's verse links by page. With no
    /// links it is the page where the surah begins, as before.
    static func place(
        surah: Int,
        ayah: Int,
        volumes: [TafsirVolume],
        volume: TafsirVolume,
        nextSurahStart: Int?,
        links: [Int: [BookLink]],
        rukuStarts: [[Int]] = QuranDivisions.rukuStarts
    ) -> Place {
        let start = Place(page: volume.page, how: .start)
        guard (1...QuranDivisions.ayahCounts.count).contains(surah) else { return start }
        let count = QuranDivisions.ayahCounts[surah - 1]
        let ayat = (1...count).filter { holdingVolume(volumes, surah: surah, ayah: $0)?.bookID == volume.bookID }
        let found = places(
            links: links, surah: surah, ayahCount: count, ayat: ayat,
            start: volume.page, end: nextSurahStart, rukuStarts: rukuStarts
        )
        return found[ayah] ?? start
    }

    /// The page of each of `ayat` (the volume's ayat of `surah`, which has
    /// `ayahCount` ayat) in the window from page `start` to page `end`, or to
    /// the end of the book when `end` is nil: steps 4 to 8.
    static func places(
        links: [Int: [BookLink]],
        surah: Int,
        ayahCount: Int,
        ayat: [Int],
        start: Int,
        end: Int?,
        rukuStarts: [[Int]] = QuranDivisions.rukuStarts
    ) -> [Int: Place] {
        let end = end ?? Int.max
        let naming = namingPages(links: links, surah: surah, ayahCount: ayahCount, start: start, end: end)
        let ascending = naming.mapValues { $0.sorted() }

        func names(_ ayah: Int, _ page: Int) -> Bool {
            naming[ayah]?.contains(page) ?? false
        }

        // The first page from `low` through `high` that names the ayah and
        // looks like its printed block; else the first that names it.
        func blockFirst(_ ayah: Int, from low: Int, through high: Int) -> Int? {
            let candidates = (ascending[ayah] ?? []).filter { $0 >= low && $0 <= high }
            for page in candidates {
                let before = page &- 1
                let next = page &+ 1
                if names(ayah - 1, page) || names(ayah + 1, page)
                    || names(ayah, next) || names(ayah + 1, next) || names(ayah - 1, before) {
                    return page
                }
            }
            return candidates.first
        }

        // Steps 5 and 6: each named ayah's first page, and the longest run of
        // them that never goes back a page.
        var first: [Int: Int] = [:]
        var named: [Int] = []
        for ayah in Set(ayat).sorted() where naming[ayah] != nil {
            guard let page = blockFirst(ayah, from: start, through: end) else { continue }
            first[ayah] = page
            named.append(ayah)
        }
        let order = longestRun(named.map { first[$0] ?? start }).map { named[$0] }
        let inOrder = Set(order)

        var result: [Int: Place] = [:]
        for ayah in ayat {
            if inOrder.contains(ayah), let page = first[ayah] {
                result[ayah] = Place(page: page, how: .holds)
                continue
            }
            let k = lowerBound(order, ayah)
            let low = k > 0 ? (first[order[k - 1]] ?? start) : start
            let high = k < order.count ? (first[order[k]] ?? end) : end
            if naming[ayah] != nil, let page = blockFirst(ayah, from: low, through: high) {
                result[ayah] = Place(page: page, how: .between)
                continue
            }
            if !rukuStarts.isEmpty {
                let ruku = rukuStart(of: ayah, surah: surah, in: rukuStarts)
                if k > 0, rukuStart(of: order[k - 1], surah: surah, in: rukuStarts) == ruku {
                    result[ayah] = Place(page: low, how: .rukuBefore)
                    continue
                }
                if k < order.count, rukuStart(of: order[k], surah: surah, in: rukuStarts) == ruku {
                    result[ayah] = Place(page: high, how: .rukuAfter)
                    continue
                }
            }
            result[ayah] = k > 0 ? Place(page: low, how: .after) : Place(page: start, how: .start)
        }
        return result
    }

    // MARK: - Parts of the rule

    /// Every page from `start` through `end` whose links name each ayah of
    /// the surah (step 4).
    static func namingPages(
        links: [Int: [BookLink]],
        surah: Int,
        ayahCount: Int,
        start: Int,
        end: Int
    ) -> [Int: Set<Int>] {
        var pages: [Int: Set<Int>] = [:]
        for (page, pageLinks) in links where page >= start && page <= end {
            for link in pageLinks {
                guard let named = verses(link.t), named.surah == surah,
                      named.first >= 1, named.last >= named.first, named.last <= ayahCount else { continue }
                for ayah in named.first...named.last {
                    pages[ayah, default: []].insert(page)
                }
            }
        }
        return pages
    }

    /// The ayat a verse link names: "q:S:A", or the range "q:S:X-Y", in
    /// Western digits. Nil for any other link.
    static func verses(_ target: String) -> (surah: Int, first: Int, last: Int)? {
        guard target.hasPrefix("q:") else { return nil }
        let parts = target.dropFirst(2).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let surah = wholeNumber(parts[0]) else { return nil }
        let range = parts[1].split(separator: "-", omittingEmptySubsequences: false)
        guard range.count <= 2, let first = wholeNumber(range[0]) else { return nil }
        guard range.count == 2 else { return (surah, first, first) }
        guard let last = wholeNumber(range[1]) else { return nil }
        return (surah, first, last)
    }

    /// The longest run of `pages` that never goes back a page, as the
    /// indices it keeps, in order. Patience sorting: each page goes on the
    /// first pile whose top is greater (an upper-bound search, so an equal
    /// page goes after its equal), and the run is rebuilt from the last pile
    /// through each page's predecessor. Every platform keeps the same run.
    static func longestRun(_ pages: [Int]) -> [Int] {
        var tails: [Int] = []
        var tailIndex: [Int] = []
        var previous = [Int](repeating: -1, count: pages.count)
        for (index, page) in pages.enumerated() {
            let k = upperBound(tails, page)
            if k == tails.count {
                tails.append(page)
                tailIndex.append(index)
            } else {
                tails[k] = page
                tailIndex[k] = index
            }
            previous[index] = k > 0 ? tailIndex[k - 1] : -1
        }
        var kept: [Int] = []
        var index = tailIndex.last ?? -1
        while index >= 0 {
            kept.append(index)
            index = previous[index]
        }
        return kept.reversed()
    }

    /// The first ayah of the ruku that holds the ayah; 1 when the table has
    /// no ruku of the surah that begins at or before it.
    static func rukuStart(of ayah: Int, surah: Int, in starts: [[Int]]) -> Int {
        var first = 1
        for start in starts where start.count >= 2 && start[0] == surah && start[1] <= ayah {
            first = start[1]
        }
        return first
    }

    /// The first index whose value is greater than `value` (bisect_right).
    private static func upperBound(_ sorted: [Int], _ value: Int) -> Int {
        var low = 0
        var high = sorted.count
        while low < high {
            let middle = (low + high) / 2
            if value < sorted[middle] {
                high = middle
            } else {
                low = middle + 1
            }
        }
        return low
    }

    /// The first index whose value is not less than `value` (bisect_left).
    private static func lowerBound(_ sorted: [Int], _ value: Int) -> Int {
        var low = 0
        var high = sorted.count
        while low < high {
            let middle = (low + high) / 2
            if sorted[middle] < value {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }

    /// A whole number in Western digits and nothing else.
    private static func wholeNumber<Text: StringProtocol>(_ text: Text) -> Int? {
        guard !text.isEmpty, text.unicodeScalars.allSatisfy({ (0x30...0x39).contains($0.value) }) else { return nil }
        return Int(text)
    }
}
