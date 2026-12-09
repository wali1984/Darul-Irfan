import Foundation
import Observation

// The programmes feed (pw/PROGRAMMES_FEED_CONTRACT.md, section 2).
//
// The owner, 9 December 2026: "Under Discover->Silsila->Regular Programs are
// not synced with website. Fix it to get these feeds from
// naqshbnadiaowaisiah.org for now".
//
// The programmes of Discover > Silsila were read from the seed alone, so a
// programme the Silsila's site added reached a reader only inside the next
// build, and the three regular programmes carried words written for the app.
// The platform now gathers the site's programmes itself, and the app asks
// the platform: a dated programme the seed does not hold is put into the
// programmes list, and each regular programme is given the site's own line.
// The seed stays what a new install has offline.

// MARK: - The answer

/// The line the Silsila's site gives a regular programme (the Monthly
/// Ijtema, the Salana Ijtema, the Ramadan Aitekaaf), by the programme's id.
struct ProgrammeStanding: Sendable, Equatable {
    var id: String
    var details: String
}

/// The last whole answer of the programmes feed: the platform's revision,
/// the regular programmes' lines, and the dated programmes it lists that
/// this build can list, newest first.
struct ProgrammesFeedDocument: Sendable, Equatable {
    var revision: Int
    var standing: [ProgrammeStanding]
    var items: [CommunityEvent]

    static let empty = ProgrammesFeedDocument(revision: 0, standing: [], items: [])
}

/// What the feed answered.
enum ProgrammesFeedAnswer: Sendable, Equatable {
    /// The platform holds the revision that was sent, or has gathered
    /// nothing yet: what is held stays.
    case unchanged
    /// The whole feed.
    case whole(ProgrammesFeedDocument)

    /// Reads an answer; nil when it cannot be taken (it does not parse, or
    /// its revision is not a whole number of 0 or more). One programme or
    /// one line this build cannot read is left out by itself and the rest
    /// stand.
    static func read(_ data: Data) -> ProgrammesFeedAnswer? {
        guard let answer = try? JSONDecoder().decode(ReadAnswer.self, from: data),
              let revision = answer.revision, revision >= 0 else { return nil }
        if answer.unchanged { return .unchanged }
        guard let read = answer.items else { return nil }
        guard revision > 0 else { return .unchanged }
        var seen = Set<String>()
        let programmes = read.compactMap(\.item).filter { seen.insert($0.id).inserted }
        var named = Set<String>()
        let standing = (answer.standing ?? []).compactMap(\.entry).filter { named.insert($0.id).inserted }
        return .whole(ProgrammesFeedDocument(revision: revision, standing: standing, items: programmes))
    }

    private struct ReadAnswer: Decodable {
        let revision: Int?
        let unchanged: Bool
        let standing: [ReadStanding]?
        let items: [ReadItem]?

        private enum CodingKeys: String, CodingKey { case revision, unchanged, standing, items }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            revision = try? container.decode(Int.self, forKey: .revision)
            unchanged = (try? container.decode(Bool.self, forKey: .unchanged)) ?? false
            standing = try? container.decode([ReadStanding].self, forKey: .standing)
            items = try? container.decode([ReadItem].self, forKey: .items)
        }
    }

    /// One dated programme of the answer, or nothing where it could not be
    /// read. It needs an id, a name and a day; a kind this build does not
    /// know is `other`.
    private struct ReadItem: Decodable {
        let item: CommunityEvent?

        private enum CodingKeys: String, CodingKey {
            case id, kind, title, titleUrdu, startDate, endDate, datesAreApproximate, venue, sourceUrl
        }

        init(from decoder: Decoder) throws {
            guard let container = try? decoder.container(keyedBy: CodingKeys.self) else {
                item = nil
                return
            }
            func text(_ key: CodingKeys) -> String? {
                ProgrammesFeed.text(try? container.decode(String.self, forKey: key))
            }
            guard let id = text(.id), let title = text(.title),
                  let start = text(.startDate).flatMap(ProgrammesFeed.day) else {
                item = nil
                return
            }
            item = CommunityEvent(
                id: id,
                kind: text(.kind).flatMap(EventKind.init(rawValue:)) ?? .other,
                title: title,
                titleUrdu: text(.titleUrdu),
                details: nil,
                startDate: start,
                endDate: text(.endDate).flatMap(ProgrammesFeed.day),
                datesAreApproximate: (try? container.decode(Bool.self, forKey: .datesAreApproximate)) ?? false,
                venue: text(.venue),
                sourceUrl: text(.sourceUrl),
                updatedAt: nil
            )
        }
    }

    /// One regular programme's line, or nothing where it could not be read.
    private struct ReadStanding: Decodable {
        let entry: ProgrammeStanding?

        private enum CodingKeys: String, CodingKey { case id, details }

        init(from decoder: Decoder) throws {
            guard let container = try? decoder.container(keyedBy: CodingKeys.self),
                  let id = ProgrammesFeed.text(try? container.decode(String.self, forKey: .id)),
                  let details = ProgrammesFeed.text(try? container.decode(String.self, forKey: .details)),
                  details.count <= ProgrammesFeed.longestLine else {
                entry = nil
                return
            }
            entry = ProgrammeStanding(id: id, details: details)
        }
    }
}

// MARK: - The feed and its rules

/// Asks the feed for the programmes, saying which revision is held. The
/// answer's bytes, or nil when the request failed.
typealias ProgrammesFeedFetch = @Sendable (_ since: Int) async -> Data?

enum ProgrammesFeed {
    /// The longest line a regular programme is given.
    static let longestLine = 300

    static func address(since: Int, baseURL: URL = OfficialPlatformConfiguration.baseURL) -> URL? {
        let endpoint = baseURL.appendingPathComponent("v1/content/programmes")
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

    /// Text with something in it, trimmed; nil for none.
    static func text(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    /// A programme's day as the feed and the seed write it
    /// ("2026-11-07T00:00:00Z").
    static func day(_ text: String) -> Date? {
        ISO8601DateFormatter().date(from: text)
    }

    /// Which programme of the Silsila's site an address is the page of: its
    /// section and the number after it ("seminar/4283"). A programme is
    /// known by this and not by its id, which follows the page's address,
    /// and the site renames pages. A seminar and an announcement of the same
    /// number are two programmes.
    static func place(_ address: String?) -> String? {
        guard let address, let parts = URL(string: address)?.pathComponents else { return nil }
        let digits: ClosedRange<Unicode.Scalar> = "0"..."9"
        for (index, part) in parts.enumerated()
        where (part == "seminar" || part == "announcement") && index + 1 < parts.count {
            let next = parts[index + 1]
            if !next.isEmpty, next.unicodeScalars.allSatisfy({ digits.contains($0) }) { return "\(part)/\(next)" }
        }
        return nil
    }

    /// The dated programmes of `answer` that go into the programmes list:
    /// those the seed does not hold, each once. The seed holds a programme
    /// when it has a row with the same id, or a row for the same programme
    /// of the site; such a programme stays exactly as the seed has it.
    static func added(by answer: [CommunityEvent], seed: [CommunityEvent]) -> [CommunityEvent] {
        let seedIDs = Set(seed.map(\.id))
        let seedPlaces = Set(seed.compactMap { place($0.sourceUrl) })
        var seen = Set<String>()
        return answer.filter { item in
            guard item.startDate != nil, !seedIDs.contains(item.id) else { return false }
            if let place = place(item.sourceUrl), seedPlaces.contains(place) { return false }
            return seen.insert(item.id).inserted
        }
    }

    /// The seed's regular programmes (those with no date), each with the
    /// line the site gives it, or with the seed's own words where the answer
    /// has no line for it. Nothing else of a programme changes, and a line
    /// for anything but a regular programme of the seed is not used.
    static func regular(_ seed: [CommunityEvent], standing: [ProgrammeStanding]) -> [CommunityEvent] {
        var lines: [String: String] = [:]
        for entry in standing where lines[entry.id] == nil { lines[entry.id] = entry.details }
        return seed.filter { $0.startDate == nil }.map { programme in
            guard let line = lines[programme.id] else { return programme }
            var changed = programme
            changed.details = line
            return changed
        }
    }

    /// The programmes an earlier answer put into the list that go out of it
    /// again: those neither the seed nor this answer's additions hold.
    static func removed(
        earlier: [CommunityEvent],
        added: [CommunityEvent],
        seed: [CommunityEvent]
    ) -> [String] {
        let kept = Set(seed.map(\.id)).union(added.map(\.id))
        var seen = Set<String>()
        return earlier.map(\.id).filter { !kept.contains($0) && seen.insert($0).inserted }
    }
}

// MARK: - The store

/// Where the feed's last whole answer is on the device: one file, kept as it
/// came, beside the lectures' document and not in the content database (a
/// seed import must not lose it). No build bundles a copy.
struct ProgrammesFeedStore: Sendable {
    let fileURL: URL

    /// The device's own store.
    static let live = ProgrammesFeedStore(fileURL: defaultFileURL)

    static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("ProgrammesFeed", isDirectory: true)
            .appendingPathComponent("programmes.json")
    }

    /// The last whole answer kept; empty when none is.
    func held() -> ProgrammesFeedDocument {
        guard let data = try? Data(contentsOf: fileURL), let answer = ProgrammesFeedAnswer.read(data),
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

// MARK: - Into the programmes list

/// Puts the feed's programmes into the programmes list beside the seed's,
/// gives the regular programmes the site's lines, and takes out what an
/// earlier answer put there that neither the seed nor this answer holds.
/// Run whenever a new answer is taken, and after every import of the seed's
/// programmes (with the held answer), so that the import never undoes it.
struct ProgrammesFeedMerger: Sendable {
    let eventsRepository: any EventsRepositoryProtocol
    /// Told that the programmes changed, so that search finds the new ones.
    /// Nil where the caller indexes everything itself afterwards.
    var searchIndex: (any SearchIndexServicing)?
    /// The seed's programmes; the bundled ones unless a caller has them.
    var seed: @Sendable () -> [CommunityEvent] = { SeedBundle.events() }

    /// - Parameter earlier: the answer whose programmes are in the list now
    ///   (the held one; `document` itself after a seed import).
    /// - Returns: how many programmes the feed adds to the seed's.
    @discardableResult
    func merge(_ document: ProgrammesFeedDocument, replacing earlier: ProgrammesFeedDocument) async throws -> Int {
        let seedEvents = seed()
        // Nothing is changed against a seed that could not be read.
        guard !seedEvents.isEmpty else { return 0 }
        let added = ProgrammesFeed.added(by: document.items, seed: seedEvents)
        let gone = ProgrammesFeed.removed(earlier: earlier.items, added: added, seed: seedEvents)
        try await eventsRepository.deleteEvents(ids: gone)
        try await eventsRepository.upsertEvents(
            ProgrammesFeed.regular(seedEvents, standing: document.standing) + added
        )
        try await searchIndex?.reindex(domains: [.events])
        return added.count
    }
}

// MARK: - The check

/// How a check of the feed ended.
enum ProgrammesFeedOutcome: Sendable, Equatable {
    /// A whole answer was taken: its programmes are in the list and it is
    /// the held copy now.
    case kept
    /// The platform holds the revision held here, or has gathered nothing.
    case unchanged
    /// The request failed, or its answer could not be taken, merged or
    /// kept: what is held stays, and the next check asks again.
    case failed
    /// Another check was under way.
    case alreadyChecking
}

/// Asks the platform for the programmes and takes a whole answer. One check
/// at a time; it runs with the lectures' check (at launch, on return to the
/// front, and every five minutes in front).
///
/// It sends the revision of the held copy (0 with none). `unchanged`, an
/// answer that nothing is gathered yet, and any failure keep what is held.
/// A whole answer goes into the programmes list first and is kept second:
/// one whose programmes could not be put there is asked for again.
actor ProgrammesFeedService {
    private let store: ProgrammesFeedStore
    private let fetch: ProgrammesFeedFetch
    private let merge: (@Sendable (ProgrammesFeedDocument, ProgrammesFeedDocument) async throws -> Void)?
    private let changed: (@Sendable (ProgrammesFeedDocument) async -> Void)?
    private var isChecking = false

    /// - Parameters:
    ///   - fetch: the feed's answer; the platform's own by default.
    ///   - merge: puts a whole answer's programmes into the list, in place
    ///     of those of the answer held until now (its second argument).
    ///   - changed: called after a whole answer was merged and kept, for
    ///     what lists the programmes.
    init(
        store: ProgrammesFeedStore = .live,
        fetch: @escaping ProgrammesFeedFetch = { since in
            await ProgrammesFeed.answer(since: since)
        },
        merge: (@Sendable (ProgrammesFeedDocument, ProgrammesFeedDocument) async throws -> Void)? = nil,
        changed: (@Sendable (ProgrammesFeedDocument) async -> Void)? = nil
    ) {
        self.store = store
        self.fetch = fetch
        self.merge = merge
        self.changed = changed
    }

    @discardableResult
    func check() async -> ProgrammesFeedOutcome {
        guard !isChecking else { return .alreadyChecking }
        isChecking = true
        defer { isChecking = false }

        let held = store.held()
        guard let data = await fetch(held.revision), let answer = ProgrammesFeedAnswer.read(data) else {
            return .failed
        }
        guard case .whole(let document) = answer else { return .unchanged }
        do {
            try await merge?(document, held)
            try store.keep(data)
        } catch {
            AppLog.content("Programmes from the feed not taken, will ask again: \(error)")
            return .failed
        }
        if let changed {
            await changed(document)
        }
        return .kept
    }
}

// MARK: - For the screens

/// Counts the answers taken since launch, so that a list of programmes on
/// screen reads the programmes again when the feed brought new ones.
@Observable
@MainActor
final class ProgrammesFeedLibrary {
    static let shared = ProgrammesFeedLibrary()

    private(set) var answersTaken = 0

    func answerTaken() {
        answersTaken += 1
    }
}
