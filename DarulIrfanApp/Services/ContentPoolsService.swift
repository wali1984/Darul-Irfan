import Foundation
import Observation

// The Markaz keeps pools on the platform (`GET /v1/content/pools`): named
// lists of ayat, narrations and sayings of the Sheikh. An ayah and a
// narration come as references, shown from the app's own text; only a
// saying's words travel. The app asks for the pools where it asks for a newer
// build, keeps the last whole answer as one file on the device beside the
// copy this build bundles, and shows what a screen takes from them (the Zikr
// tab's head panel) with nothing said about it.

// MARK: - A pool

/// A saying of the Sheikh, whose words travel in the feed.
struct ContentPoolSaying: Sendable, Equatable {
    var urdu: String? = nil
    var english: String? = nil
    var attributionUrdu: String? = nil
    var attributionEnglish: String? = nil
    var link: String? = nil
}

/// One item of a pool.
struct ContentPoolItem: Sendable, Equatable {
    /// The kinds this build shows. An item of any other kind is skipped.
    enum Kind: String, Sendable, CaseIterable {
        case ayah
        case hadith
        case saying
    }

    enum Content: Sendable, Equatable {
        /// One ayah, or a run in one surah: a reference only.
        case ayah(surah: Int, from: Int, to: Int)
        /// A narration, by its canonical id: a reference only.
        case hadith(ref: String)
        case saying(ContentPoolSaying)
    }

    /// The longest run of ayat one item names.
    static let longestRun = 10

    var id: String
    var content: Content

    var kind: Kind {
        switch content {
        case .ayah: return .ayah
        case .hadith: return .hadith
        case .saying: return .saying
        }
    }
}

/// A named list the Markaz keeps, in its own order.
struct ContentPool: Sendable, Equatable {
    var id: String
    var title: String
    var titleUrdu: String? = nil
    var items: [ContentPoolItem]

    /// The items of one kind, in the pool's order.
    func items(of kind: ContentPoolItem.Kind) -> [ContentPoolItem] {
        items.filter { $0.kind == kind }
    }
}

/// Every pool, as one whole answer of the feed gave them.
struct ContentPoolsDocument: Sendable, Equatable {
    var revision: Int
    var pools: [ContentPool]

    /// What a device holds before any answer, in a build that bundles none.
    static let empty = ContentPoolsDocument(revision: 0, pools: [])

    func pool(_ id: String) -> ContentPool? {
        pools.first { $0.id == id }
    }
}

// MARK: - Reading an answer

/// What the feed answered.
enum ContentPoolsAnswer: Sendable, Equatable {
    /// The platform holds the revision asked from: what is held stays.
    case unchanged
    /// The whole of every pool.
    case whole(ContentPoolsDocument)

    /// Reads an answer of the feed, or the bundled file, which has the same
    /// shape. Nil when it cannot be taken: it does not parse, or it is a
    /// whole answer without a `revision` that is a whole number above 0, or
    /// without its `pools`.
    ///
    /// Inside a whole answer the reading is lenient. An item of a kind this
    /// build does not know is skipped, and an item that lacks what its kind
    /// needs is dropped by itself; the rest of its pool stands.
    static func read(_ data: Data) -> ContentPoolsAnswer? {
        guard let answer = try? JSONDecoder().decode(ReadAnswer.self, from: data) else { return nil }
        if answer.unchanged { return .unchanged }
        guard let revision = answer.revision, revision > 0, let pools = answer.pools else { return nil }
        return .whole(ContentPoolsDocument(revision: revision, pools: pools))
    }
}

/// The answer's own fields, each read by itself.
private struct ReadAnswer: Decodable {
    let revision: Int?
    let unchanged: Bool
    let pools: [ContentPool]?

    private enum Keys: String, CodingKey {
        case revision, unchanged, pools
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        revision = try? container.decode(Int.self, forKey: .revision)
        unchanged = (try? container.decode(Bool.self, forKey: .unchanged)) ?? false
        let read = try? container.decode([ReadPool].self, forKey: .pools)
        pools = read.map { list in list.compactMap(\.pool) }
    }
}

/// One element of `pools`. Reading it never fails the list it is in: a pool
/// that cannot be read is nil.
private struct ReadPool: Decodable {
    let pool: ContentPool?

    private enum Keys: String, CodingKey {
        case id, title, titleUrdu, items
    }

    init(from decoder: Decoder) throws {
        guard let container = try? decoder.container(keyedBy: Keys.self),
              let id = ReadText.given(try? container.decode(String.self, forKey: .id)) else {
            pool = nil
            return
        }
        let title = (try? container.decode(String.self, forKey: .title)) ?? ""
        let titleUrdu = ReadText.given(try? container.decode(String.self, forKey: .titleUrdu))
        let items = (try? container.decode([ReadItem].self, forKey: .items)) ?? []
        pool = ContentPool(id: id, title: title, titleUrdu: titleUrdu, items: items.compactMap(\.item))
    }
}

/// One element of `items`. Reading it never fails the list it is in: an item
/// of an unknown kind, or one that lacks what its kind needs, is nil.
private struct ReadItem: Decodable {
    let item: ContentPoolItem?

    private enum Keys: String, CodingKey {
        case id, kind, surah, from, to, ref, urdu, english, attributionUrdu, attributionEnglish, link
    }

    init(from decoder: Decoder) throws {
        guard let container = try? decoder.container(keyedBy: Keys.self),
              let name = try? container.decode(String.self, forKey: .kind),
              let kind = ContentPoolItem.Kind(rawValue: name) else {
            item = nil
            return
        }
        let id = (try? container.decode(String.self, forKey: .id)) ?? ""
        switch kind {
        case .ayah:
            // 1 <= surah <= 114 and 1 <= from <= to <= from + 9.
            guard let surah = try? container.decode(Int.self, forKey: .surah),
                  let from = try? container.decode(Int.self, forKey: .from),
                  let to = try? container.decode(Int.self, forKey: .to),
                  (1...114).contains(surah), from >= 1, to >= from,
                  to - from < ContentPoolItem.longestRun else {
                item = nil
                return
            }
            item = ContentPoolItem(id: id, content: .ayah(surah: surah, from: from, to: to))
        case .hadith:
            guard let ref = ReadText.given(try? container.decode(String.self, forKey: .ref)) else {
                item = nil
                return
            }
            item = ContentPoolItem(id: id, content: .hadith(ref: ref))
        case .saying:
            let saying = ContentPoolSaying(
                urdu: ReadText.given(try? container.decode(String.self, forKey: .urdu)),
                english: ReadText.given(try? container.decode(String.self, forKey: .english)),
                attributionUrdu: ReadText.given(try? container.decode(String.self, forKey: .attributionUrdu)),
                attributionEnglish: ReadText.given(try? container.decode(String.self, forKey: .attributionEnglish)),
                link: ReadText.given(try? container.decode(String.self, forKey: .link))
            )
            guard saying.urdu != nil || saying.english != nil else {
                item = nil
                return
            }
            item = ContentPoolItem(id: id, content: .saying(saying))
        }
    }
}

private enum ReadText {
    /// `text` without the space around it; nil when nothing is left.
    static func given(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

// MARK: - The day's item

/// Which item of a pool a day shows. Every platform counts the same way, so
/// each shows the same item on the same day.
enum ContentPoolDay {
    /// The whole days from 1 January 2026 to the calendar date `date` falls
    /// on in `timeZone`: counted on the date, not on the clock, so a day of
    /// 23 or 25 hours is one day like any other.
    static func number(for date: Date, timeZone: TimeZone = .autoupdatingCurrent) -> Int {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = timeZone
        let day = local.dateComponents([.year, .month, .day], from: date)
        // The two dates alone, in a calendar whose days are all 24 hours.
        var plain = Calendar(identifier: .gregorian)
        plain.timeZone = TimeZone(secondsFromGMT: 0) ?? timeZone
        guard let first = plain.date(from: DateComponents(year: 2026, month: 1, day: 1)),
              let today = plain.date(from: DateComponents(year: day.year, month: day.month, day: day.day)) else {
            return 0
        }
        return Int((today.timeIntervalSince(first) / 86_400).rounded())
    }

    /// Where a day begins in a list of `count`: `day mod count`, never
    /// negative.
    static func start(count: Int, day: Int) -> Int {
        guard count > 0 else { return 0 }
        return ((day % count) + count) % count
    }

    /// `items` in the order a day tries them: from the day's own, going
    /// forward and wrapping.
    static func order<Item>(_ items: [Item], day: Int) -> [Item] {
        guard !items.isEmpty else { return [] }
        let first = start(count: items.count, day: day)
        return Array(items[first...]) + Array(items[..<first])
    }

    /// The day's item: the first, in the day's order, that `shown` gives
    /// something for (it resolves, and has the reading language).
    static func item<Item, Shown>(of items: [Item], day: Int, shown: (Item) -> Shown?) -> Shown? {
        for item in order(items, day: day) {
            if let found = shown(item) { return found }
        }
        return nil
    }
}

// MARK: - The feed

/// Asks the feed for the pools, saying which revision is in use. The
/// answer's bytes, or nil when the request failed.
typealias ContentPoolsFetch = @Sendable (_ since: Int) async -> Data?

enum ContentPoolsFeed {
    static func address(since: Int, baseURL: URL = OfficialPlatformConfiguration.baseURL) -> URL? {
        let endpoint = baseURL.appendingPathComponent("v1/content/pools")
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "since", value: String(since))]
        return components?.url
    }

    /// The platform's answer as it came, or nil when it could not be had.
    static func answer(since: Int) async -> Data? {
        guard let url = address(since: since) else { return nil }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return result.0
    }
}

// MARK: - The store

/// Where the pools are on the device: the last whole answer of the feed, kept
/// as it came in one file outside the content database (a seed import must
/// not lose it), and the copy this build bundles (`pools.json` in the seed
/// folder, the same shape as an answer).
///
/// The answer is kept as it came, so an item of a kind this build skips is
/// still there for a later build that knows it.
struct ContentPoolsStore: Sendable {
    /// The file the last whole answer is kept in.
    let fileURL: URL
    /// The bundled copy's bytes; nil when the build has none, which is the
    /// same as an empty one.
    let bundled: @Sendable () -> Data?

    /// The device's own store.
    static let live = ContentPoolsStore(
        fileURL: defaultFileURL,
        bundled: { SeedBundle.poolsData() }
    )

    static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("ContentPools", isDirectory: true)
            .appendingPathComponent("pools.json")
    }

    /// The copy this build bundles; empty without one, or with one that
    /// cannot be read.
    func bundledDocument() -> ContentPoolsDocument {
        guard let data = bundled(), let answer = ContentPoolsAnswer.read(data),
              case .whole(let document) = answer else { return .empty }
        return document
    }

    /// The last whole answer kept; nil when none is.
    func heldDocument() -> ContentPoolsDocument? {
        guard let data = try? Data(contentsOf: fileURL), let answer = ContentPoolsAnswer.read(data),
              case .whole(let document) = answer else { return nil }
        return document
    }

    /// The copy in use.
    func inUse() -> ContentPoolsDocument {
        Self.inUse(held: heldDocument(), bundled: bundledDocument())
    }

    /// The held copy when there is one and its revision is not lower than
    /// the bundled copy's; otherwise the bundled one.
    static func inUse(held: ContentPoolsDocument?, bundled: ContentPoolsDocument) -> ContentPoolsDocument {
        if let held, held.revision >= bundled.revision { return held }
        return bundled
    }

    /// Replaces the held copy with `answer`, whole or not at all.
    func keep(_ answer: Data) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try answer.write(to: fileURL, options: .atomic)
    }
}

// MARK: - The check

/// How a check of the feed ended.
enum ContentPoolsOutcome: Sendable, Equatable {
    /// A whole answer was taken: it is the held copy now.
    case kept
    /// The platform holds the revision in use.
    case unchanged
    /// The request failed, or its answer could not be taken or kept: what
    /// is held stays, and the next check asks again.
    case failed
    /// Another check was under way.
    case alreadyChecking
}

/// Asks the platform for the pools and keeps a whole answer. One check at a
/// time; it runs whenever the release is checked (at launch, on return to the
/// front, and every five minutes in front), beside the text updates' check.
///
/// It sends the revision of the copy in use (0 with none). `unchanged` and
/// any failure keep what is held. A whole answer replaces the held copy even
/// when its revision is lower: the platform's records were restored.
actor ContentPoolsService {
    private let store: ContentPoolsStore
    private let fetch: ContentPoolsFetch
    private let changed: (@Sendable (ContentPoolsDocument) async -> Void)?
    private var isChecking = false

    /// - Parameters:
    ///   - fetch: the feed's answer; the platform's own by default.
    ///   - changed: called with the copy in use after a whole answer was
    ///     kept, for what shows a pool.
    init(
        store: ContentPoolsStore = .live,
        fetch: @escaping ContentPoolsFetch = { since in
            await ContentPoolsFeed.answer(since: since)
        },
        changed: (@Sendable (ContentPoolsDocument) async -> Void)? = nil
    ) {
        self.store = store
        self.fetch = fetch
        self.changed = changed
    }

    @discardableResult
    func check() async -> ContentPoolsOutcome {
        guard !isChecking else { return .alreadyChecking }
        isChecking = true
        defer { isChecking = false }

        let since = store.inUse().revision
        guard let data = await fetch(since), let answer = ContentPoolsAnswer.read(data) else { return .failed }
        guard case .whole = answer else { return .unchanged }
        do {
            try store.keep(data)
        } catch {
            AppLog.content("Pools not kept, will ask again: \(error)")
            return .failed
        }
        if let changed {
            await changed(store.inUse())
        }
        return .kept
    }
}

// MARK: - The copy in use, for the screens

/// The copy of the pools in use, for a screen that shows a pool. Read from
/// the device when first asked for, and replaced when a check of the feed
/// keeps a new answer. Nothing tells the reader of a change.
@Observable
@MainActor
final class ContentPoolsLibrary {
    static let shared = ContentPoolsLibrary()

    private(set) var document = ContentPoolsDocument.empty

    init(store: ContentPoolsStore = .live) {
        document = store.inUse()
    }

    init(document: ContentPoolsDocument) {
        self.document = document
    }

    func use(_ document: ContentPoolsDocument) {
        guard document != self.document else { return }
        self.document = document
    }
}
