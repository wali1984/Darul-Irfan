import Foundation
import Observation

@Observable
@MainActor
final class OfficialPlatformViewModel {
    private let feedService: any OfficialFeedServicing
    private let liveService: any LiveBroadcastServicing
    /// Whether this person is shown the full app; nil asks `AppPhase`.
    private let fullAppOverride: Bool?
    private var showsFullApp: Bool { fullAppOverride ?? AppPhase.shared.showsFullApp }
    private var generation = 0

    private(set) var bootstrap: AppBootstrap = .offline
    /// Every update read so far, in the feed's order.
    private var readItems: [OfficialFeedItem] = []
    /// The updates this person is listed: every one read in the full app; in
    /// Phase 1 all but the recordings of the daily online Zikr, which are for
    /// the Silsila's admins (`PhaseOneRoutes.updates`).
    var feedItems: [OfficialFeedItem] {
        let listed = PhaseOneRoutes.updates(readItems, fullApp: showsFullApp)
        #if DEBUG
        // A test run that asks for them lists the sample posts first.
        if let samples = PostsFixture.listed { return samples + listed }
        #endif
        return listed
    }
    private(set) var live: LiveBroadcast = .offline
    private(set) var nextCursor: String?
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    private(set) var isShowingCachedContent = false
    private(set) var errorMessage: String?

    var isOfficialFeedEnabled: Bool {
        bootstrap.generatedAt == .distantPast || bootstrap.featureFlags.officialFeed
    }

    var isLiveHubEnabled: Bool {
        bootstrap.generatedAt == .distantPast || bootstrap.featureFlags.liveHub
    }

    /// How many updates the first read looks for, and how many more pages a
    /// read goes on for, when Phase 1 left most of a page unlisted.
    private static let listedAtFirst = 8
    private static let pagesReadOn = 3

    init(
        feedService: any OfficialFeedServicing,
        liveService: any LiveBroadcastServicing,
        fullApp: Bool? = nil
    ) {
        self.feedService = feedService
        self.liveService = liveService
        self.fullAppOverride = fullApp
    }

    /// Whether more should be read before a list is shown: something read
    /// was left unlisted, and what is listed is less than a screenful. With
    /// nothing left unlisted (the full app, or a page with no recordings and,
    /// while posts are off, no posts) a read is exactly the one page it
    /// always was.
    private func needsMore(_ items: [OfficialFeedItem]) -> Bool {
        let listed = listable(items).count
        return listed < items.count && listed < Self.listedAtFirst
    }

    /// What Updates can list of `items`: all but what Phase 1 leaves out
    /// (`PhaseOneRoutes.updates`) and, while posts are off
    /// (`UpdatesFilter.showsPosts`), the posts.
    private func listable(_ items: [OfficialFeedItem]) -> [OfficialFeedItem] {
        PhaseOneRoutes.updates(items, fullApp: showsFullApp).filter { UpdatesFilter.showsPosts || !$0.isPost }
    }

    func load(forceRefresh: Bool = false) async {
        guard !isLoading else { return }
        isLoading = true
        generation += 1
        errorMessage = nil
        defer { isLoading = false }

        let loadedBootstrap = await feedService.bootstrap(forceRefresh: forceRefresh)
        guard !Task.isCancelled else { return }
        bootstrap = loadedBootstrap

        if isOfficialFeedEnabled {
            do {
                let page = try await feedService.feed(after: nil, forceRefresh: forceRefresh)
                try Task.checkCancellation()
                var items = Self.deduplicated(page.items)
                var cursor = page.nextCursor
                // The channel uploads the daily Zikr every day, so most of a
                // page can be recordings Phase 1 does not list (or posts,
                // while they are off): read on, a few pages at most, until
                // there is a screenful.
                var readOn = 0
                while !page.isFromCache, readOn < Self.pagesReadOn, let next = cursor, needsMore(items) {
                    guard let more = try? await feedService.feed(after: next, forceRefresh: forceRefresh) else { break }
                    items = Self.deduplicated(items + more.items)
                    cursor = more.nextCursor
                    readOn += 1
                }
                try Task.checkCancellation()
                readItems = items
                nextCursor = cursor
                isShowingCachedContent = page.isFromCache
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = String(localized: "Official updates could not be refreshed. Please check your connection and try again.")
            }
        } else {
            readItems = []
            nextCursor = nil
            isShowingCachedContent = false
        }

        if isLiveHubEnabled {
            let current = await liveService.currentLiveBroadcast(forceRefresh: forceRefresh)
            guard !Task.isCancelled else { return }
            live = current
        } else {
            live = .offline
        }
    }

    func loadMore() async {
        guard isOfficialFeedEnabled, !isLoading, !isLoadingMore, let cursor = nextCursor else { return }
        isLoadingMore = true
        let requestGeneration = generation
        defer { isLoadingMore = false }
        do {
            let page = try await feedService.feed(after: cursor, forceRefresh: true)
            try Task.checkCancellation()
            guard requestGeneration == generation else { return }
            var added = page.items
            var following = page.nextCursor
            // A page of nothing but recordings (or posts, while they are
            // off) adds nothing to the list: read on, a few pages at most,
            // until something is listed.
            var readOn = 0
            while readOn < Self.pagesReadOn, let next = following, !added.isEmpty,
                  listable(added).isEmpty {
                guard let more = try? await feedService.feed(after: next, forceRefresh: true) else { break }
                try Task.checkCancellation()
                guard requestGeneration == generation else { return }
                added += more.items
                following = more.nextCursor
                readOn += 1
            }
            try Task.checkCancellation()
            guard requestGeneration == generation else { return }
            if errorMessage == String(localized: "More updates could not be loaded.") { errorMessage = nil }
            readItems = Self.deduplicated(readItems + added)
            nextCursor = following
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, requestGeneration == generation else { return }
            errorMessage = String(localized: "More updates could not be loaded.")
        }
    }

    /// Resolve a notification without changing the visible feed or pagination cursor.
    /// A link to an update this person is not listed (a recording of the
    /// daily Zikr, in Phase 1) finds nothing, as a link to one that is gone.
    func findLinkedUpdate(id: String) async throws -> OfficialFeedItem? {
        if let item = readItems.first(where: { $0.id == id }) {
            return PhaseOneRoutes.updates([item], fullApp: showsFullApp).first
        }
        guard isOfficialFeedEnabled else { throw OfficialPlatformError.invalidResponse }
        var visited = Set<String?>()
        var cursor: String?
        while visited.insert(cursor).inserted {
            try Task.checkCancellation()
            let page = try await feedService.feed(after: cursor, forceRefresh: true)
            try Task.checkCancellation()
            if let item = page.items.first(where: { $0.id == id }) {
                return PhaseOneRoutes.updates([item], fullApp: showsFullApp).first
            }
            guard !page.isFromCache else { throw OfficialPlatformError.noCachedContent }
            guard let next = page.nextCursor else { return nil }
            cursor = next
        }
        throw OfficialPlatformError.invalidResponse
    }

    private static func deduplicated(_ items: [OfficialFeedItem]) -> [OfficialFeedItem] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }
}

// MARK: - Announcements and press

/// One entry of Updates' "Announcements and press".
enum UpdatesNewsEntry: Identifiable, Equatable {
    /// An announcement the official feed carries.
    case feed(OfficialFeedItem)
    /// A library announcement or press release, opened in its reader.
    case library(ContentItem)
    /// One of the app's own notes, such as its welcome note.
    case note(Announcement)

    var id: String {
        switch self {
        case .feed(let item): return "feed|\(item.id)"
        case .library(let item): return "library|\(item.id)"
        case .note(let note): return "note|\(note.id)"
        }
    }

    var date: Date? {
        switch self {
        case .feed(let item): return item.publishedAt
        case .library(let item): return item.publishedAt ?? item.updatedAt
        case .note(let note): return note.publishedAt
        }
    }
}

/// The Library's announcements and press releases, joined with the feed's
/// own announcements, for Updates. They used to sit under Library › News
/// and again under Events › Announcements.
enum UpdatesNews {
    /// Every entry once, newest first; undated ones last.
    static func merged(
        feed: [OfficialFeedItem],
        library: [ContentItem],
        notes: [Announcement]
    ) -> [UpdatesNewsEntry] {
        let libraryNews = library.filter { $0.type == .announcement || $0.type == .pressRelease }
        let libraryIDs = Set(libraryNews.map(\.id))
        let fromFeed: [UpdatesNewsEntry] = feed
            .filter { $0.source == .announcement }
            .map { UpdatesNewsEntry.feed($0) }
        let fromLibrary: [UpdatesNewsEntry] = libraryNews.map { UpdatesNewsEntry.library($0) }
        let fromNotes: [UpdatesNewsEntry] = notes
            .filter { !libraryIDs.contains($0.id) }
            .map { UpdatesNewsEntry.note($0) }
        var seen = Set<String>()
        let unique = (fromFeed + fromLibrary + fromNotes).filter { seen.insert($0.id).inserted }
        return unique.sorted { lhs, rhs in
            let left = lhs.date ?? .distantPast
            let right = rhs.date ?? .distantPast
            if left != right { return left > right }
            return lhs.id < rhs.id
        }
    }
}

/// The library side of "Announcements and press": the announcements and
/// press releases in the library, and the app's own notes.
@Observable
@MainActor
final class UpdatesNewsModel {
    private let contentRepository: any ContentRepositoryProtocol
    private let eventsRepository: any EventsRepositoryProtocol

    private(set) var library: [ContentItem] = []
    private(set) var notes: [Announcement] = []
    private(set) var isLoaded = false

    init(contentRepository: any ContentRepositoryProtocol, eventsRepository: any EventsRepositoryProtocol) {
        self.contentRepository = contentRepository
        self.eventsRepository = eventsRepository
    }

    func loadIfNeeded() async {
        guard !isLoaded else { return }
        await load()
    }

    private(set) var isLoading = false
    private(set) var loadFailed = false

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        loadFailed = false
        defer { isLoading = false }
        do {
            let announcements = try await contentRepository.items(
                category: nil, type: .announcement, language: nil, limit: 200
            )
            try Task.checkCancellation()
            let pressReleases = try await contentRepository.items(
                category: nil, type: .pressRelease, language: nil, limit: 200
            )
            try Task.checkCancellation()
            let loadedNotes = try await eventsRepository.announcements(limit: 20)
            try Task.checkCancellation()
            // Publish a complete snapshot only after all sources succeed.
            library = announcements + pressReleases
            notes = loadedNotes
            isLoaded = true
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            loadFailed = true
        }
    }

    /// The entries, with the feed's announcements among those loaded.
    func entries(feed: [OfficialFeedItem]) -> [UpdatesNewsEntry] {
        UpdatesNews.merged(feed: feed, library: library, notes: notes)
    }
}
