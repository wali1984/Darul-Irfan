import Foundation
import Observation

// The lectures feed (pw/MEDIA_FEED_CONTRACT.md, section 2).
//
// The lecture lists (Discover > Bayans: Audio lectures, Video lectures,
// Browse by year) were read from the seed alone, so a lecture the Silsila's
// site added reached a reader only inside the next build. The platform now
// gathers the site's new lectures itself, and the app asks the platform:
// what the feed lists beyond the seed is put into the media list, and is
// listed, searched, played, downloaded and resumed exactly as a seed lecture
// is. The seed stays what a new install has offline.

// MARK: - The answer

/// The last whole answer of the lectures feed: the platform's revision and
/// the lectures it lists that this build can list and play, newest first.
struct LecturesFeedDocument: Sendable, Equatable {
    var revision: Int
    var items: [MediaItem]

    static let empty = LecturesFeedDocument(revision: 0, items: [])
}

/// What the feed answered.
enum LecturesFeedAnswer: Sendable, Equatable {
    /// The platform holds the revision that was sent, or has gathered
    /// nothing yet: what is held stays.
    case unchanged
    /// The whole list.
    case whole(LecturesFeedDocument)

    /// Reads an answer; nil when it cannot be taken (it does not parse, or
    /// its revision is not a whole number of 0 or more). One lecture this
    /// build cannot read is left out by itself and the rest stand.
    static func read(_ data: Data) -> LecturesFeedAnswer? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let answer = try? decoder.decode(ReadAnswer.self, from: data),
              let revision = answer.revision, revision >= 0 else { return nil }
        if answer.unchanged { return .unchanged }
        guard let read = answer.items else { return nil }
        guard revision > 0 else { return .unchanged }
        var seen = Set<String>()
        let lectures = read.compactMap(\.item).filter { item in
            LecturesFeed.canBeListed(item) && seen.insert(item.id).inserted
        }
        return .whole(LecturesFeedDocument(revision: revision, items: lectures))
    }

    private struct ReadAnswer: Decodable {
        let revision: Int?
        let unchanged: Bool
        let items: [ReadItem]?

        private enum CodingKeys: String, CodingKey { case revision, unchanged, items }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            revision = try? container.decode(Int.self, forKey: .revision)
            unchanged = (try? container.decode(Bool.self, forKey: .unchanged)) ?? false
            items = try? container.decode([ReadItem].self, forKey: .items)
        }
    }

    /// One lecture of the answer, or nothing where it could not be read.
    private struct ReadItem: Decodable {
        let item: MediaItem?

        init(from decoder: Decoder) throws {
            item = try? MediaItem(from: decoder)
        }
    }
}

// MARK: - The feed and its rules

/// Asks the feed for the lectures, saying which revision is held. The
/// answer's bytes, or nil when the request failed.
typealias LecturesFeedFetch = @Sendable (_ since: Int) async -> Data?

enum LecturesFeed {
    static func address(since: Int, baseURL: URL = OfficialPlatformConfiguration.baseURL) -> URL? {
        let endpoint = baseURL.appendingPathComponent("v1/content/media")
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "since", value: String(since))]
        return components?.url
    }

    /// The platform's answer as it came, or nil when it could not be had (a
    /// platform that does not have the feed yet answers 404).
    static func answer(since: Int) async -> Data? {
        guard let url = address(since: since) else { return nil }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return result.0
    }

    /// A lecture needs a name, a day and something to play. (Its category
    /// and kind are ones this build knows, or it would not have been read.)
    static func canBeListed(_ item: MediaItem) -> Bool {
        hasText(item.id) && hasText(item.title) && item.date != nil
            && (hasText(item.streamUrl) || hasText(item.youtubeId))
    }

    /// The lecture's number on the Silsila's site: the digits after
    /// `/lecture/` or `/lectures/` in its page's address. A lecture is known
    /// by this number and not by its id, which follows the page's address,
    /// and the site renames pages.
    static func siteNumber(_ address: String) -> String? {
        guard let parts = URL(string: address)?.pathComponents else { return nil }
        let digits: ClosedRange<Unicode.Scalar> = "0"..."9"
        for (index, part) in parts.enumerated()
        where (part == "lecture" || part == "lectures") && index + 1 < parts.count {
            let next = parts[index + 1]
            if !next.isEmpty, next.unicodeScalars.allSatisfy({ digits.contains($0) }) { return next }
        }
        return nil
    }

    /// The lectures of `answer` that go into the media list: those the seed
    /// does not hold, each once. The seed holds a lecture when it has a row
    /// with the same id, or a row for the same lecture of the site; such a
    /// lecture stays exactly as the seed has it (the seed carries the
    /// corrections made by hand).
    static func added(by answer: [MediaItem], seed: [MediaItem]) -> [MediaItem] {
        let seedIDs = Set(seed.map(\.id))
        let seedNumbers = Set(seed.compactMap { siteNumber($0.sourceUrl) })
        var seen = Set<String>()
        return answer.filter { item in
            guard !seedIDs.contains(item.id) else { return false }
            if let number = siteNumber(item.sourceUrl), seedNumbers.contains(number) { return false }
            return seen.insert(item.id).inserted
        }
    }

    private static func hasText(_ text: String?) -> Bool {
        guard let text else { return false }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

// MARK: - The store

/// Where the feed's last whole answer is on the device: one file, kept as it
/// came, beside the pools' document and not in the content database (a seed
/// import must not lose it). No build bundles a copy.
struct LecturesFeedStore: Sendable {
    let fileURL: URL

    /// The device's own store.
    static let live = LecturesFeedStore(fileURL: defaultFileURL)

    static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("LecturesFeed", isDirectory: true)
            .appendingPathComponent("lectures.json")
    }

    /// The last whole answer kept; empty when none is.
    func held() -> LecturesFeedDocument {
        guard let data = try? Data(contentsOf: fileURL), let answer = LecturesFeedAnswer.read(data),
              case .whole(let document) = answer else { return .empty }
        return document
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

// MARK: - Into the media list

/// Puts the feed's lectures into the media list beside the seed's, and takes
/// out what neither holds. Run whenever a new answer is taken, and after
/// every import of the seed's lectures (with the held answer), so that the
/// import's own pruning never takes out a lecture the feed gave.
struct LecturesFeedMerger: Sendable {
    let mediaRepository: any MediaRepositoryProtocol
    let database: AppDatabase
    /// Told that the lectures changed, so that search finds the new ones.
    /// Nil where the caller indexes everything itself afterwards.
    var searchIndex: (any SearchIndexServicing)?
    /// The seed's lectures; the bundled ones unless a caller has them.
    var seed: @Sendable () -> [MediaItem] = { SeedBundle.mediaItems() }

    /// Returns how many lectures the feed adds to the seed's.
    @discardableResult
    func merge(_ document: LecturesFeedDocument) async throws -> Int {
        let seedItems = seed()
        // Nothing is taken out against a seed that could not be read.
        guard !seedItems.isEmpty else { return 0 }
        let added = LecturesFeed.added(by: document.items, seed: seedItems)
        try await mediaRepository.upsertItems(added)
        try await SeedHousekeeping(database: database).pruneMedia(keeping: seedItems + added)
        try await searchIndex?.reindex(domains: [.media])
        return added.count
    }
}

// MARK: - The check

/// How a check of the feed ended.
enum LecturesFeedOutcome: Sendable, Equatable {
    /// A whole answer was taken: its lectures are in the media list and it
    /// is the held copy now.
    case kept
    /// The platform holds the revision held here, or has gathered nothing.
    case unchanged
    /// The request failed, or its answer could not be taken, merged or
    /// kept: what is held stays, and the next check asks again.
    case failed
    /// Another check was under way.
    case alreadyChecking
}

/// Asks the platform for the lectures and takes a whole answer. One check at
/// a time; it runs whenever the release is checked (at launch, on return to
/// the front, and every five minutes in front), beside the pools' check.
///
/// It sends the revision of the held copy (0 with none). `unchanged`, an
/// answer that nothing is gathered yet, and any failure keep what is held.
/// A whole answer goes into the media list first and is kept second: one
/// whose lectures could not be put there is asked for again.
actor LecturesFeedService {
    private let store: LecturesFeedStore
    private let fetch: LecturesFeedFetch
    private let merge: (@Sendable (LecturesFeedDocument) async throws -> Void)?
    private let changed: (@Sendable (LecturesFeedDocument) async -> Void)?
    private var isChecking = false

    /// - Parameters:
    ///   - fetch: the feed's answer; the platform's own by default.
    ///   - merge: puts a whole answer's lectures into the media list.
    ///   - changed: called after a whole answer was merged and kept, for
    ///     what lists the lectures.
    init(
        store: LecturesFeedStore = .live,
        fetch: @escaping LecturesFeedFetch = { since in
            await LecturesFeed.answer(since: since)
        },
        merge: (@Sendable (LecturesFeedDocument) async throws -> Void)? = nil,
        changed: (@Sendable (LecturesFeedDocument) async -> Void)? = nil
    ) {
        self.store = store
        self.fetch = fetch
        self.merge = merge
        self.changed = changed
    }

    @discardableResult
    func check() async -> LecturesFeedOutcome {
        guard !isChecking else { return .alreadyChecking }
        isChecking = true
        defer { isChecking = false }

        let since = store.held().revision
        guard let data = await fetch(since), let answer = LecturesFeedAnswer.read(data) else { return .failed }
        guard case .whole(let document) = answer else { return .unchanged }
        do {
            try await merge?(document)
            try store.keep(data)
        } catch {
            AppLog.content("Lectures from the feed not taken, will ask again: \(error)")
            return .failed
        }
        if let changed {
            await changed(document)
        }
        return .kept
    }
}

// MARK: - For the screens

/// Counts the answers taken since launch, so that a lecture list on screen
/// reads the media list again when the feed brought new lectures.
@Observable
@MainActor
final class LecturesFeedLibrary {
    static let shared = LecturesFeedLibrary()

    private(set) var answersTaken = 0

    func answerTaken() {
        answersTaken += 1
    }
}
