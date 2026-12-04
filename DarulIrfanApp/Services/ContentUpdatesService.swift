import Foundation

// The platform publishes text that replaces what this build bundled
// (`GET /v1/content/updates`). The app asks for it where it asks for a newer
// build, keeps every update it is given, and writes each into the table its
// text is read from, so the readers, search, Today and the widgets show it
// with nothing said about it. What the app keeps goes back over the bundled
// text whenever that is imported again, and is dropped once a build's own
// bundle contains it (`SeedManifest.corrections`).

// MARK: - The feed

/// One published text update: the newest published text of one field of one
/// unit of a work.
struct ContentUpdate: Codable, Sendable, Equatable {
    /// "book:<id>", "translation:<edition>", "hadith:<collection>",
    /// "article:library" or "tafsir:<edition>".
    var work: String
    /// The unit within the work: a page number, "surah:ayah", a narration's
    /// canonical id, a library item's id, or "surah:first-last".
    var key: String
    var field: String
    var text: String
    /// A book page's layout, sent with its text when the page has one.
    var layout: String? = nil
    /// The revision the text was published in.
    var rev: Int
}

/// One answer of the feed.
struct ContentUpdatesPage: Codable, Sendable, Equatable {
    /// The newest revision the platform has published.
    var revision: Int
    var updates: [ContentUpdate]
    /// Present while more remain: the same question is asked again with it.
    var next: String? = nil
}

/// Asks the feed for the updates above revision `since`, from `after` on
/// when the last answer gave a `next`. Nil when the request failed.
typealias ContentUpdatesFetch = @Sendable (_ since: Int, _ after: String?) async -> ContentUpdatesPage?

enum ContentUpdatesFeed {
    static func address(
        since: Int,
        after: String?,
        baseURL: URL = OfficialPlatformConfiguration.baseURL
    ) -> URL? {
        let endpoint = baseURL.appendingPathComponent("v1/content/updates")
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
        var items: [URLQueryItem] = [URLQueryItem(name: "since", value: String(since))]
        if let after, !after.isEmpty {
            items.append(URLQueryItem(name: "after", value: after))
        }
        components?.queryItems = items
        return components?.url
    }

    /// One answer of the platform's feed, or nil when it could not be read.
    static func page(since: Int, after: String?) async -> ContentUpdatesPage? {
        guard let url = address(since: since, after: after) else { return nil }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(ContentUpdatesPage.self, from: result.0)
    }
}

// MARK: - What applying changed

/// What a round of updates changed in the content tables, by the part of
/// search that is built from each.
struct ContentUpdatesChange: Sendable, Equatable {
    var bookPages = false
    var hadith = false
    var tafsir = false
    var translations = false
    var library = false
    /// Rows whose text was replaced.
    var rows = 0

    /// Whether one of the large search tables is now out of step.
    var touchesLargeIndex: Bool { bookPages || hadith || tafsir }

    mutating func merge(_ other: ContentUpdatesChange) {
        bookPages = bookPages || other.bookPages
        hadith = hadith || other.hadith
        tafsir = tafsir || other.tafsir
        translations = translations || other.translations
        library = library || other.library
        rows += other.rows
    }
}

// MARK: - The store

/// Keeps the published updates in `content_updates` (schema v12) and writes
/// them into the content tables. No network: `ContentUpdatesService` asks
/// the platform, and the seed import calls in here after it has run.
///
/// An update is written with a plain `UPDATE` of the row it names, so the
/// row keeps its rowid and the search tables keyed by it stay right. A unit
/// this build does not have is left out and never created; a work or field
/// this build does not know is kept and otherwise ignored. Nothing but the
/// text an update names is written: the Qur'an's Arabic has no update.
struct ContentUpdatesStore: Sendable {
    let database: AppDatabase

    enum Keys {
        /// The revision of the feed the device holds.
        static let revision = "content.updates.revision"
        /// Present from before a seed import until the kept updates have
        /// gone back over what it wrote.
        static let restore = "content.updates.restore"
        /// The sections of `search_fts` to build again from corrected text.
        static let search = "content.updates.search"
    }

    private typealias Statement = (sql: String, parameters: [SQLValue])

    /// Kept updates read back at a time when they are laid over the tables.
    private static let chunkSize = 200

    // MARK: Revision

    /// The revision to ask the feed from: the one last recorded, and never
    /// below the one the bundled text already contains.
    func heldRevision(bundledCorrections: Int) async throws -> Int {
        let recorded = try await value(forKey: Keys.revision)
        let stored = recorded.flatMap { Int($0) } ?? 0
        return max(stored, bundledCorrections)
    }

    /// The platform answered with an earlier revision than the one held: its
    /// records went back to an earlier state. The recorded revision is
    /// forgotten, so the next check asks from the bundled one again. What is
    /// kept stays, and stays shown, until newer text replaces it.
    func startAgain() async throws {
        try await database.connection.execute(
            "DELETE FROM key_value WHERE key = ?",
            [.text(Keys.revision)]
        )
    }

    // MARK: Retire

    /// Drops the kept updates the bundled text already contains.
    func retire(bundledCorrections: Int) async throws {
        guard bundledCorrections > 0 else { return }
        try await database.connection.execute(
            "DELETE FROM content_updates WHERE rev <= ?",
            [.int(bundledCorrections)]
        )
    }

    // MARK: Keep and show

    /// Keeps `fetched` (the newest of each unit's field), writes each into
    /// the table its text is read from and records `revision` as held, all in
    /// one transaction: either the whole round lands or none of it.
    ///
    /// An update older than the one already kept for the same field is left
    /// out, so text the device holds is only ever replaced by newer text.
    @discardableResult
    func keep(_ fetched: [ContentUpdate], revision: Int) async throws -> ContentUpdatesChange {
        let newest: [ContentUpdate] = Self.newestPerUnitField(fetched)
        var keptRevisions: [UnitField: Int] = [:]
        if !newest.isEmpty {
            keptRevisions = try await revisionsKept()
        }

        var statements: [Statement] = []
        var change = ContentUpdatesChange()
        for update in newest {
            let unit = UnitField(work: update.work, key: update.key, field: update.field)
            if let kept = keptRevisions[unit], kept > update.rev { continue }
            statements.append(Self.keepStatement(update))
            let planned = try await plan(for: update)
            statements.append(contentsOf: planned.statements)
            Self.record(planned, in: &change)
        }
        let search = try await searchStatements(for: change)
        statements.append(contentsOf: search)
        statements.append(Self.setValueStatement(String(revision), forKey: Keys.revision))
        try await database.connection.executeBatch(statements)
        return change
    }

    /// Every update the device holds, oldest revision first.
    func keptUpdates() async throws -> [ContentUpdate] {
        let rows = try await database.connection.query(
            """
            SELECT work, unit_key, field, text, layout, rev
            FROM content_updates
            ORDER BY rev, work, unit_key, field
            """
        )
        return rows.compactMap { Self.update(from: $0) }
    }

    /// Lays every kept update over the content tables again. A row that
    /// already carries its update is left alone, so this costs one lookup per
    /// kept update and writes only where the bundled text came back.
    @discardableResult
    func restoreKept() async throws -> ContentUpdatesChange {
        var change = ContentUpdatesChange()
        var lastRowID: Int64 = 0
        while true {
            let rows = try await database.connection.query(
                """
                SELECT rowid AS rid, work, unit_key, field, text, layout, rev
                FROM content_updates WHERE rowid > ? ORDER BY rowid LIMIT ?
                """,
                [.integer(lastRowID), .int(Self.chunkSize)]
            )
            let rowIDs: [Int64] = rows.compactMap { $0.int64("rid") }
            guard let highest = rowIDs.max(), highest > lastRowID else { break }
            lastRowID = highest

            var statements: [Statement] = []
            var chunk = ContentUpdatesChange()
            for row in rows {
                guard let update = Self.update(from: row) else { continue }
                let planned = try await plan(for: update)
                statements.append(contentsOf: planned.statements)
                Self.record(planned, in: &chunk)
            }
            if !statements.isEmpty {
                let search = try await searchStatements(for: chunk)
                statements.append(contentsOf: search)
                try await database.connection.executeBatch(statements)
            }
            change.merge(chunk)
        }
        return change
    }

    // MARK: Seed import

    /// Called before the bundled content is imported again. A stage that
    /// imports writes the bundled text over the updates the device holds;
    /// the note made here outlasts an import that is cut short, so they go
    /// back at the next launch even then.
    func seedImportWillRun() async {
        do {
            try await database.connection.executeBatch([Self.setValueStatement("1", forKey: Keys.restore)])
        } catch {
            AppLog.content("Text updates: the import could not be noted: \(error)")
        }
    }

    /// Called at every launch once the seed import has run or was not
    /// needed: drops what the bundled text now contains, and lays the rest
    /// over the tables again when a stage imported (or an earlier import was
    /// cut short before this ran). Never throws: the import's own result
    /// stands, and a restore that failed is tried at the next launch.
    func seedImportDidRun(stagesRan: Bool, bundledCorrections: Int) async {
        do {
            try await retire(bundledCorrections: bundledCorrections)
            let noted = try await value(forKey: Keys.restore)
            guard stagesRan || noted != nil else { return }
            let change = try await restoreKept()
            try await database.connection.execute(
                "DELETE FROM key_value WHERE key = ?",
                [.text(Keys.restore)]
            )
            if change.touchesLargeIndex {
                SearchIndexService.scheduleLargeIndexBuild(database: database)
            }
        } catch {
            AppLog.content("Text updates not laid over the import, will retry: \(error)")
        }
    }

    // MARK: Search waiting to be built

    /// The sections of `search_fts` whose text was replaced since they were
    /// last built, with the marker to clear them by.
    func searchWaiting() async throws -> (domains: [SearchDomain], marker: String)? {
        guard let marker = try await value(forKey: Keys.search) else { return nil }
        let names = marker.split(separator: "|").first.map(String.init) ?? ""
        let domains: [SearchDomain] = names.split(separator: ",").compactMap { name in
            SearchDomain(rawValue: String(name))
        }
        return (domains: domains, marker: marker)
    }

    /// Clears the note read as `marker`, unless text was replaced again
    /// since it was read: that leaves a new marker, built at the next check.
    func searchWasBuilt(marker: String) async throws {
        try await database.connection.execute(
            "DELETE FROM key_value WHERE key = ? AND value = ?",
            [.text(Keys.search), .text(marker)]
        )
    }

    // MARK: - Where an update goes

    private struct UnitField: Hashable {
        let work: String
        let key: String
        let field: String
    }

    /// The row and column an update's text belongs in.
    private enum Target {
        case bookPage(bookID: String, page: Int)
        case translation(edition: String, surah: Int, ayah: Int)
        case tafsir(edition: String, surah: Int, first: Int, last: Int)
        case hadith(canonicalID: String, column: String)
        case libraryItem(id: String, column: String)
    }

    /// The part of search built from a row.
    private enum SearchPart {
        case bookPages, hadith, tafsir, translations, library
    }

    /// The statements that write one update, and the part of search they
    /// put out of step. Empty when there is nothing to write.
    private struct Plan {
        var statements: [Statement] = []
        var search: SearchPart? = nil
    }

    /// A narration's fields and the columns that hold them.
    private static let hadithColumns: [String: String] = [
        "text_ur": "text_ur",
        "urduSanad": "urdu_sanad",
        "urduText": "urdu_text",
        "chapterTitleUrdu": "chapter_title_ur",
    ]

    /// The narration columns `hadith_fts` is built from.
    private static let hadithIndexedColumns: Set<String> = ["text_ur", "urdu_sanad", "urdu_text"]

    /// A library item's fields and the columns that hold them.
    private static let libraryColumns: [String: String] = [
        "title": "title",
        "titleUrdu": "title_urdu",
        "bodyPlainText": "body_plain_text",
        "bodyHtml": "body_html",
        "excerpt": "excerpt",
    ]

    /// The library columns the search index is built from.
    private static let libraryIndexedColumns: Set<String> = ["title", "title_urdu", "body_plain_text", "excerpt"]

    /// Nil for a work, key or field this build does not know: such an update
    /// is kept and nothing else is done with it.
    private static func target(of update: ContentUpdate) -> Target? {
        let parts = update.work.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let kind = String(parts[0])
        let name = String(parts[1])
        guard !name.isEmpty else { return nil }

        switch kind {
        case "book":
            guard update.field == "text", let page = Int(update.key) else { return nil }
            return .bookPage(bookID: name, page: page)
        case "translation":
            guard update.field == "text" else { return nil }
            let numbers = update.key.split(separator: ":", omittingEmptySubsequences: false)
            guard numbers.count == 2, let surah = Int(numbers[0]), let ayah = Int(numbers[1]) else { return nil }
            return .translation(edition: name, surah: surah, ayah: ayah)
        case "tafsir":
            guard update.field == "text" else { return nil }
            let numbers = update.key.split(separator: ":", omittingEmptySubsequences: false)
            guard numbers.count == 2, let surah = Int(numbers[0]) else { return nil }
            let range = numbers[1].split(separator: "-", omittingEmptySubsequences: false)
            guard range.count == 2, let first = Int(range[0]), let last = Int(range[1]) else { return nil }
            return .tafsir(edition: name, surah: surah, first: first, last: last)
        case "hadith":
            guard !update.key.isEmpty, let column = hadithColumns[update.field] else { return nil }
            return .hadith(canonicalID: update.key, column: column)
        case "article":
            guard name == "library", !update.key.isEmpty, let column = libraryColumns[update.field] else { return nil }
            return .libraryItem(id: update.key, column: column)
        default:
            return nil
        }
    }

    /// What writing `update` takes. The row is asked whether it already
    /// carries the text (SQLite compares the stored characters exactly, where
    /// Swift's `==` would call two orders of the same marks equal), so a row
    /// that does is not written and its search table is not rebuilt.
    private func plan(for update: ContentUpdate) async throws -> Plan {
        guard let target = Self.target(of: update) else { return Plan() }
        let connection = database.connection

        switch target {
        case .bookPage(let bookID, let page):
            var layout: String? = update.layout
            if layout?.isEmpty == true { layout = nil }
            let rows = try await connection.query(
                """
                SELECT (text = ?) AS same_text, (layout IS ?) AS same_layout
                FROM book_pages WHERE book_id = ? AND page = ?
                """,
                [.text(update.text), .optionalText(layout), .text(bookID), .int(page)]
            )
            guard let row = rows.first else { return Plan() }
            let sameText = row.bool("same_text")
            // The pages' search table holds their text only.
            let part: SearchPart? = sameText ? nil : .bookPages
            if let layout {
                if sameText && row.bool("same_layout") { return Plan() }
                let statement: Statement = (
                    sql: "UPDATE book_pages SET text = ?, layout = ? WHERE book_id = ? AND page = ?",
                    parameters: [.text(update.text), .text(layout), .text(bookID), .int(page)]
                )
                return Plan(statements: [statement], search: part)
            }
            // No layout came with the text: the page's own stays as it is.
            if sameText { return Plan() }
            let statement: Statement = (
                sql: "UPDATE book_pages SET text = ? WHERE book_id = ? AND page = ?",
                parameters: [.text(update.text), .text(bookID), .int(page)]
            )
            return Plan(statements: [statement], search: part)

        case .translation(let edition, let surah, let ayah):
            let rows = try await connection.query(
                """
                SELECT (text = ?) AS same FROM quran_translations
                WHERE edition_id = ? AND surah_number = ? AND ayah_number = ?
                """,
                [.text(update.text), .text(edition), .int(surah), .int(ayah)]
            )
            guard let row = rows.first, !row.bool("same") else { return Plan() }
            let statement: Statement = (
                sql: """
                UPDATE quran_translations SET text = ?
                WHERE edition_id = ? AND surah_number = ? AND ayah_number = ?
                """,
                parameters: [.text(update.text), .text(edition), .int(surah), .int(ayah)]
            )
            return Plan(statements: [statement], search: .translations)

        case .tafsir(let edition, let surah, let first, let last):
            let rows = try await connection.query(
                """
                SELECT (text = ?) AS same FROM quran_tafsir
                WHERE edition_id = ? AND surah_number = ? AND ayah_start = ? AND ayah_end = ?
                """,
                [.text(update.text), .text(edition), .int(surah), .int(first), .int(last)]
            )
            guard let row = rows.first, !row.bool("same") else { return Plan() }
            let statement: Statement = (
                sql: """
                UPDATE quran_tafsir SET text = ?
                WHERE edition_id = ? AND surah_number = ? AND ayah_start = ? AND ayah_end = ?
                """,
                parameters: [.text(update.text), .text(edition), .int(surah), .int(first), .int(last)]
            )
            return Plan(statements: [statement], search: .tafsir)

        case .hadith(let canonicalID, let column):
            let part: SearchPart? = Self.hadithIndexedColumns.contains(column) ? .hadith : nil
            return try await columnPlan(
                table: "hadith_entries", column: column, keyColumn: "canonical_id",
                key: canonicalID, text: update.text, search: part
            )

        case .libraryItem(let id, let column):
            let part: SearchPart? = Self.libraryIndexedColumns.contains(column) ? .library : nil
            return try await columnPlan(
                table: "content_items", column: column, keyColumn: "id",
                key: id, text: update.text, search: part
            )
        }
    }

    /// One column of the row with a one-column key. `table`, `column` and
    /// `keyColumn` are this file's own names, never text from the feed.
    private func columnPlan(
        table: String,
        column: String,
        keyColumn: String,
        key: String,
        text: String,
        search: SearchPart?
    ) async throws -> Plan {
        let rows = try await database.connection.query(
            "SELECT (\(column) IS ?) AS same FROM \(table) WHERE \(keyColumn) = ?",
            [.text(text), .text(key)]
        )
        guard let row = rows.first, !row.bool("same") else { return Plan() }
        let statement: Statement = (
            sql: "UPDATE \(table) SET \(column) = ? WHERE \(keyColumn) = ?",
            parameters: [.text(text), .text(key)]
        )
        return Plan(statements: [statement], search: search)
    }

    private static func record(_ plan: Plan, in change: inout ContentUpdatesChange) {
        change.rows += plan.statements.count
        guard let part = plan.search else { return }
        switch part {
        case .bookPages: change.bookPages = true
        case .hadith: change.hadith = true
        case .tafsir: change.tafsir = true
        case .translations: change.translations = true
        case .library: change.library = true
        }
    }

    /// What goes into the same transaction as the text, so search follows
    /// it: the large tables are marked for their background build, and the
    /// sections of `search_fts` are noted for `ContentUpdatesService`.
    private func searchStatements(for change: ContentUpdatesChange) async throws -> [Statement] {
        var statements: [Statement] = []
        if change.bookPages { statements.append(SearchIndexState.markStale(.bookPages)) }
        if change.hadith { statements.append(SearchIndexState.markStale(.hadith)) }
        if change.tafsir { statements.append(SearchIndexState.markStale(.tafsir)) }

        var domains: [SearchDomain] = []
        if change.translations { domains.append(.quran) }
        if change.library { domains.append(.library) }
        guard !domains.isEmpty else { return statements }
        let waiting = try await searchWaiting()
        for domain in waiting?.domains ?? [] where !domains.contains(domain) {
            domains.append(domain)
        }
        // A new marker each time, so a build that began before this text
        // was written does not clear the note for it.
        let names = domains.map(\.rawValue).joined(separator: ",")
        statements.append(Self.setValueStatement(names + "|" + UUID().uuidString, forKey: Keys.search))
        return statements
    }

    // MARK: - Rows and statements

    /// The newest of each unit's field, in the order first met. A later one
    /// of the same revision wins.
    static func newestPerUnitField(_ updates: [ContentUpdate]) -> [ContentUpdate] {
        var newest: [UnitField: ContentUpdate] = [:]
        var order: [UnitField] = []
        for update in updates {
            let unit = UnitField(work: update.work, key: update.key, field: update.field)
            if let seen = newest[unit] {
                if update.rev >= seen.rev { newest[unit] = update }
            } else {
                newest[unit] = update
                order.append(unit)
            }
        }
        return order.compactMap { newest[$0] }
    }

    private func revisionsKept() async throws -> [UnitField: Int] {
        let rows = try await database.connection.query(
            "SELECT work, unit_key, field, rev FROM content_updates"
        )
        var revisions: [UnitField: Int] = [:]
        for row in rows {
            guard let work = row.text("work"), let key = row.text("unit_key"),
                  let field = row.text("field"), let rev = row.int("rev") else { continue }
            revisions[UnitField(work: work, key: key, field: field)] = rev
        }
        return revisions
    }

    private static func update(from row: SQLRow) -> ContentUpdate? {
        guard let work = row.text("work"), let key = row.text("unit_key"),
              let field = row.text("field"), let text = row.text("text"),
              let rev = row.int("rev") else { return nil }
        return ContentUpdate(work: work, key: key, field: field, text: text, layout: row.text("layout"), rev: rev)
    }

    /// Newest per unit field: a row is replaced only by one of the same or a
    /// later revision.
    private static func keepStatement(_ update: ContentUpdate) -> Statement {
        (
            sql: """
            INSERT INTO content_updates (work, unit_key, field, text, layout, rev)
            VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(work, unit_key, field) DO UPDATE SET
                text = excluded.text,
                layout = excluded.layout,
                rev = excluded.rev
            WHERE excluded.rev >= content_updates.rev
            """,
            parameters: [
                .text(update.work),
                .text(update.key),
                .text(update.field),
                .text(update.text),
                .optionalText(update.layout),
                .int(update.rev),
            ]
        )
    }

    private static func setValueStatement(_ value: String, forKey key: String) -> Statement {
        (
            sql: """
            INSERT INTO key_value (key, value, updated_at) VALUES (?, ?, ?)
            ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at
            """,
            parameters: [.text(key), .text(value), .date(Date())]
        )
    }

    private func value(forKey key: String) async throws -> String? {
        let rows = try await database.connection.query(
            "SELECT value FROM key_value WHERE key = ?",
            [.text(key)]
        )
        return rows.first?.text("value")
    }
}

// MARK: - The check

/// How a check of the feed ended.
enum ContentUpdatesOutcome: Sendable, Equatable {
    /// The feed was read to its end; what it gave is kept and shown.
    case upToDate
    /// A request failed (or the store could not be written): nothing
    /// changed, and the next check asks again.
    case failed
    /// The platform answered with an earlier revision than the one held:
    /// the next check asks from the bundled revision again.
    case startedAgain
    /// Another check was under way.
    case alreadyChecking
}

/// Asks the platform for published text updates and has the store keep and
/// show them. One check at a time; `AppUpdateChecker` starts one whenever it
/// checks for a newer build (at launch, on return to the front, and every
/// five minutes in front).
///
/// A round is all or nothing: every answer is read, following `next`, before
/// anything is written, so a request that fails part-way changes nothing.
actor ContentUpdatesService {
    private let store: ContentUpdatesStore
    private let searchIndex: any SearchIndexServicing
    private let fetch: ContentUpdatesFetch
    private let bundledCorrections: @Sendable () -> Int
    private let translationsChanged: (@Sendable () async -> Void)?
    private var isChecking = false

    /// More answers than any feed has; a guard against one that never ends.
    private static let mostPages = 5_000

    /// - Parameters:
    ///   - fetch: one answer of the feed; the platform's own by default.
    ///   - bundledCorrections: the revision the bundled text contains.
    ///   - translationsChanged: called after a check replaced the text of a
    ///     Qur'an translation, for what keeps a copy of one (the widgets).
    init(
        database: AppDatabase,
        searchIndex: any SearchIndexServicing,
        fetch: @escaping ContentUpdatesFetch = { since, after in
            await ContentUpdatesFeed.page(since: since, after: after)
        },
        bundledCorrections: @escaping @Sendable () -> Int = { SeedBundle.manifest()?.corrections ?? 0 },
        translationsChanged: (@Sendable () async -> Void)? = nil
    ) {
        self.store = ContentUpdatesStore(database: database)
        self.searchIndex = searchIndex
        self.fetch = fetch
        self.bundledCorrections = bundledCorrections
        self.translationsChanged = translationsChanged
    }

    @discardableResult
    func check() async -> ContentUpdatesOutcome {
        guard !isChecking else { return .alreadyChecking }
        isChecking = true
        defer { isChecking = false }
        do {
            return try await run()
        } catch {
            AppLog.content("Text updates not applied, will retry: \(error)")
            return .failed
        }
    }

    private func run() async throws -> ContentUpdatesOutcome {
        let bundled = max(0, bundledCorrections())
        try await store.retire(bundledCorrections: bundled)
        let held = try await store.heldRevision(bundledCorrections: bundled)

        var outcome = ContentUpdatesOutcome.failed
        var change = ContentUpdatesChange()
        switch await gather(since: held) {
        case .failed:
            outcome = .failed
        case .earlier:
            try await store.startAgain()
            outcome = .startedAgain
        case .read(let updates, let revision):
            // An answer with no updates and the same revision: nothing new,
            // and nothing written.
            if !updates.isEmpty || revision > held {
                change = try await store.keep(updates, revision: revision)
            }
            outcome = .upToDate
        }

        if change.touchesLargeIndex {
            SearchIndexService.scheduleLargeIndexBuild(database: store.database)
        }
        // Also what an earlier check, or the seed import, left waiting.
        do {
            try await buildSearchWaiting()
        } catch {
            AppLog.search("Search not rebuilt from the text updates, will retry: \(error)")
        }
        if change.translations, let changed = translationsChanged {
            await changed()
        }
        return outcome
    }

    private enum Round {
        case read(updates: [ContentUpdate], revision: Int)
        case failed
        /// An answer's revision was below the one held.
        case earlier
    }

    /// Every answer from `held` on, following `next` to the end.
    private func gather(since held: Int) async -> Round {
        var updates: [ContentUpdate] = []
        var revision = held
        var cursor: String? = nil
        var cursors: Set<String> = []
        while true {
            guard let page = await fetch(held, cursor) else { return .failed }
            if page.revision < held { return .earlier }
            updates.append(contentsOf: page.updates)
            revision = page.revision
            guard let next = page.next, !next.isEmpty else { break }
            // The same cursor twice would go round for ever.
            guard cursors.insert(next).inserted, cursors.count <= Self.mostPages else { return .failed }
            cursor = next
        }
        return .read(updates: updates, revision: revision)
    }

    /// Builds the sections of `search_fts` whose text was replaced: all of
    /// a section in one transaction, as the index always builds it.
    private func buildSearchWaiting() async throws {
        guard let waiting = try await store.searchWaiting() else { return }
        if !waiting.domains.isEmpty {
            try await searchIndex.reindex(domains: waiting.domains)
        }
        try await store.searchWasBuilt(marker: waiting.marker)
    }
}
