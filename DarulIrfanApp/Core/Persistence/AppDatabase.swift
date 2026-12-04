import Foundation

/// Owns the app's single SQLite store: location, schema migrations, and the
/// connection used by all repositories.
final class AppDatabase: Sendable {
    let connection: SQLiteDatabase

    /// Current schema version. Bump alongside a new migration script.
    static let schemaVersion = 12

    /// User-owned tables that no content migration may ever disturb. Migration
    /// v4 asserts their row counts are identical before and after it runs; a
    /// test checks this list and that migration's SQL name the same tables, so
    /// adding one here without covering it there fails the build.
    static let userDataTables = [
        "key_value",              // settings, prayer preferences, sync state
        "quran_bookmarks",
        "quran_reading_progress",
        "content_reading_progress",
        "playback_progress",
        "media_bookmarks",
        "playlists",
        "downloaded_assets",
        "favorites",
        "prayer_log",
        "fasting_log",
        "tasbih_counters",
        "zikr_habit",
    ]

    /// Production store, in Application Support (backed up, not user-visible).
    static func liveURL() throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = support.appendingPathComponent("DarulIrfan", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("darul-irfan.sqlite")
    }

    /// Opens the store at `url` and migrates it to the current schema.
    /// Pass nil for an in-memory database (unit tests).
    init(url: URL?) async throws {
        connection = try SQLiteDatabase(url: url)
        try await migrate()
    }

    static func live() async throws -> AppDatabase {
        try await AppDatabase(url: liveURL())
    }

    static func inMemory() async throws -> AppDatabase {
        try await AppDatabase(url: nil)
    }

    /// Every step runs in one transaction with its `user_version` bump: a
    /// kill between v6's ALTERs and the bump once left the schema half
    /// applied, and every later launch failed on "duplicate column name".
    private func migrate() async throws {
        let version = try await connection.schemaVersion()
        if version < 1 {
            try await connection.migrate(to: 1, script: Self.migrationV1)
        }
        if version < 2 {
            try await connection.migrate(to: 2, script: Self.migrationV2)
        }
        if version < 3 {
            try await connection.migrate(to: 3, script: Self.migrationV3)
        }
        if version < 4 {
            try await connection.migrate(
                to: 4,
                script: Self.migrationV4,
                checks: Self.migrationV4Checks,
                cleanup: "DROP TABLE IF EXISTS _migration_v4_counts;"
            )
        }
        if version < 5 {
            try await connection.migrate(to: 5, script: Self.migrationV5)
        }
        if version < 6 {
            try await connection.migrate(to: 6, script: Self.migrationV6)
        }
        if version < 7 {
            try await connection.migrate(to: 7, script: Self.migrationV7)
        }
        if version < 8 {
            try await connection.migrate(to: 8, script: Self.migrationV8)
        }
        if version < 9 {
            // One transaction: a partly applied v9 (an ALTER that ran before
            // a crash) would otherwise fail on every launch.
            try await connection.migrate(to: 9, script: Self.migrationV9)
        }
        if version < 10 {
            // In a transaction for the same reason: an ADD COLUMN that ran
            // before a crash would fail on every later launch.
            try await connection.migrate(to: 10, script: Self.migrationV10)
        }
        if version < 11 {
            // Only clears what nothing reads, so it must not keep the app from
            // opening: on a full store it needs over 100 MB free while it
            // runs. If it fails it rolls back and is tried at the next launch.
            do {
                try await connection.migrate(to: 11, script: Self.migrationV11)
            } catch {
                AppLog.content("Schema v11 not applied, will retry: \(error)")
            }
            // Those megabytes are in the write-ahead log, which keeps its
            // size until it is truncated.
            try? await connection.executeScript("PRAGMA wal_checkpoint(TRUNCATE)")
        }
        if version < 12 {
            // Only once v11 is in place: a v11 that could not be written is
            // tried again at the next launch, and a version above it would
            // end those retries. Until then the app runs without the table,
            // and `ContentUpdatesStore` keeps nothing.
            if try await connection.schemaVersion() >= 11 {
                try await connection.migrate(to: 12, script: Self.migrationV12)
            }
        }
    }

    // MARK: - Schema v12 (published text updates the device holds)

    /// Adds `content_updates`: the text the platform published after this
    /// build's content was bundled (`GET /v1/content/updates`), one row per
    /// field of a unit, the newest only, with the revision it was published
    /// in. `ContentUpdatesStore` writes each into the table its text is read
    /// from, and again after the bundled content is imported over it.
    ///
    /// Its own table, which no import stage touches, so the updates outlast a
    /// re-import of the content they correct. The revision held is a
    /// `key_value` row. Not user-owned: every row can be fetched again.
    ///
    /// Additive only: one new table, no content table rewritten and nothing
    /// user-owned touched.
    static let migrationV12 = """
    CREATE TABLE IF NOT EXISTS content_updates (
        work TEXT NOT NULL,
        unit_key TEXT NOT NULL,
        field TEXT NOT NULL,
        text TEXT NOT NULL,
        layout TEXT,
        rev INTEGER NOT NULL,
        PRIMARY KEY (work, unit_key, field)
    );
    """

    // MARK: - Schema v11 (retired book page and hadith columns cleared)

    /// Clears five columns the app no longer reads: `review_state` and
    /// `validator` of the book pages, and the two review states and the Urdu
    /// source of the narrations.
    ///
    /// They are emptied rather than dropped or redefined: both tables' search
    /// indexes are keyed by rowid, which rebuilding a table could renumber.
    /// So `review_state` stays NOT NULL and is blanked, not nulled.
    ///
    /// No text is touched, and nothing user-owned.
    static let migrationV11 = """
    UPDATE book_pages SET review_state = '', validator = NULL
        WHERE review_state <> '' OR validator IS NOT NULL;
    UPDATE hadith_entries
        SET english_review_state = NULL, urdu_review_state = NULL, urdu_source = NULL
        WHERE english_review_state IS NOT NULL
           OR urdu_review_state IS NOT NULL
           OR urdu_source IS NOT NULL;
    """

    // MARK: - Schema v10 (the printed layout of book pages)

    /// Adds `book_pages.layout`: one letter per block of a page's text
    /// (heading, paragraph, verse, Arabic quotation, footnote, table,
    /// caption), so the reader sets the page out as it was printed instead of
    /// guessing from the plain text.
    ///
    /// Its own version rather than part of v9, so a store that ran v9 in
    /// any build still gets the column.
    ///
    /// Additive only: one nullable column, nothing user-owned touched. Rows
    /// already imported read NULL and keep the inferred layout until the
    /// book pages stage imports again, which it does when book_pages.json
    /// changes, as it does in the release that adds the layouts.
    static let migrationV10 = """
    ALTER TABLE book_pages ADD COLUMN layout TEXT;
    """

    // MARK: - Schema v9 (search that matches Arabic and Urdu as typed)

    /// Search tables that hold folded text: Arabic harakat and Qur'anic marks
    /// removed, and the Arabic and Urdu forms of one letter (ي/ی, ك/ک, ة/ہ, أ/ا)
    /// folded together, so a word typed without vowels, on an Arabic or an
    /// Urdu keyboard, finds the vowelled Qur'an, the hadith and the books.
    ///
    /// `search_fts` replaces v1's `search_index` for the Qur'an, library,
    /// media and events. Its folded columns are what is matched; the
    /// `display_` columns keep the original text, so a result never shows the
    /// folded form of the Qur'an. The old table stays until the new one has
    /// been built for every section, and is then dropped by the search index.
    ///
    /// The hadith, the book pages and the per-ayah tafsir are too large to
    /// keep twice, so their tables are contentless: they hold only the index,
    /// each row keyed by the rowid of the row whose text it indexes. They are
    /// built in the background whenever their content changes; the
    /// `search.fts.*` rows in key_value say whether each is in step.
    ///
    /// The three hadith columns are no longer read or written; v11 clears
    /// them.
    ///
    /// Additive only: new tables, new nullable columns and three sync-state
    /// rows; no content table rewritten and nothing user-owned touched.
    static let migrationV9 = """
    CREATE VIRTUAL TABLE IF NOT EXISTS search_fts USING fts5(
        domain UNINDEXED,
        item_id UNINDEXED,
        title,
        body,
        author,
        language UNINDEXED,
        display_title UNINDEXED,
        display_body UNINDEXED,
        tokenize = 'unicode61 remove_diacritics 2'
    );

    CREATE VIRTUAL TABLE IF NOT EXISTS hadith_fts USING fts5(
        body, content = '', tokenize = 'unicode61 remove_diacritics 2'
    );
    CREATE VIRTUAL TABLE IF NOT EXISTS book_page_fts USING fts5(
        body, content = '', tokenize = 'unicode61 remove_diacritics 2'
    );
    CREATE VIRTUAL TABLE IF NOT EXISTS tafsir_fts USING fts5(
        body, content = '', tokenize = 'unicode61 remove_diacritics 2'
    );

    INSERT INTO key_value (key, value, updated_at) VALUES
        ('search.fts.hadith_fts', 'stale:v9', strftime('%s', 'now')),
        ('search.fts.book_page_fts', 'stale:v9', strftime('%s', 'now')),
        ('search.fts.tafsir_fts', 'stale:v9', strftime('%s', 'now'))
    ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at;

    ALTER TABLE hadith_entries ADD COLUMN english_review_state TEXT;
    ALTER TABLE hadith_entries ADD COLUMN urdu_review_state TEXT;
    ALTER TABLE hadith_entries ADD COLUMN urdu_source TEXT;
    """

    // MARK: - Schema v8 (page-structured book text)

    /// Adds `book_pages`: the text of the Silsila's books, one row per
    /// printed page, keyed to a `library_items.json` id.
    ///
    /// Per page rather than per book deliberately. A whole book runs to
    /// hundreds of kilobytes of Urdu — Naqoosh-e-Haq alone is ~1.6 MB — and
    /// the library detail view renders paragraphs eagerly, which is the shape
    /// that crashed large surahs in v1.6.9. At one row per page the largest
    /// record is ~10 KB and the reader can page lazily.
    ///
    /// `(book_id, page)` is the identity. The generator verifies uniqueness on
    /// that pair before writing, so an upsert updates in place and cannot
    /// silently drop a page the way a colliding key would.
    ///
    /// `review_state` and `validator` are no longer read; v11 clears them.
    ///
    /// Purely additive: a new table only, nothing user-owned touched and no
    /// content table rewritten, so no row-count guard is needed.
    static let migrationV8 = """
    CREATE TABLE IF NOT EXISTS book_pages (
        book_id TEXT NOT NULL,
        page INTEGER NOT NULL,
        text TEXT NOT NULL,
        blocks INTEGER NOT NULL DEFAULT 0,
        unresolved_blocks INTEGER NOT NULL DEFAULT 0,
        review_state TEXT NOT NULL DEFAULT '',
        validator TEXT,
        PRIMARY KEY (book_id, page)
    );
    CREATE INDEX IF NOT EXISTS idx_book_pages_book
        ON book_pages (book_id, page);
    """

    // MARK: - Schema v7 (per-book numbering: display numbers may repeat)

    /// Replaces the UNIQUE index on (book_id, display_number) with a plain one.
    ///
    /// The uniqueness assumption was true of the original seven collections but
    /// not of their sources in general: Ibn Hibban, Bulugh al-Maram and Ibn
    /// Khuzayma restart or repeat printed numbers across books (61/43/8
    /// narrations respectively), and the exact printed number is the identity
    /// the app promises to preserve. Import of those packs violated the unique
    /// index and failed. `canonical_id` (book|display|sequence) remains the
    /// primary key guarding every record; the plain index keeps the
    /// number-lookup fast, and lookups order by source_sequence so the first
    /// printed occurrence wins deterministically.
    ///
    /// Index-only change: no table rewritten, nothing user-owned touched, no
    /// row-count guard needed.
    static let migrationV7 = """
    DROP INDEX IF EXISTS idx_hadith_entries_display_number;
    CREATE INDEX IF NOT EXISTS idx_hadith_entries_display_number
        ON hadith_entries (book_id, display_number);
    """

    // MARK: - Schema v6 (enriched hadith presentation + narrators)

    /// Adds the columns that hold a narration's typed Arabic segments, quoted
    /// Qur'an refs, split Urdu (isnad/matn), and bab chapter, plus a bundled
    /// narrator-biography table for the reader's tap-to-open bio.
    ///
    /// Purely additive: new nullable columns and a new table, no content table
    /// rewritten and nothing user-owned touched, so — like v5 — it needs no
    /// row-count guard. Packs without the enriched fields simply leave them
    /// null and the reader falls back to the plain Arabic/translation it always
    /// showed.
    static let migrationV6 = """
    ALTER TABLE hadith_entries ADD COLUMN arabic_segments_json TEXT;
    ALTER TABLE hadith_entries ADD COLUMN quran_refs_json TEXT;
    ALTER TABLE hadith_entries ADD COLUMN urdu_sanad TEXT;
    ALTER TABLE hadith_entries ADD COLUMN urdu_text TEXT;
    ALTER TABLE hadith_entries ADD COLUMN chapter_number INTEGER;
    ALTER TABLE hadith_entries ADD COLUMN chapter_title_en TEXT;
    ALTER TABLE hadith_entries ADD COLUMN chapter_title_ar TEXT;
    ALTER TABLE hadith_entries ADD COLUMN chapter_title_ur TEXT;

    -- One row per narrator referenced by the shipped collections. The whole
    -- biography is stored as JSON (HadithNarrator) rather than spread over many
    -- columns: it is always read whole for the bio sheet and never queried
    -- field-by-field.
    CREATE TABLE IF NOT EXISTS hadith_narrators (
        id INTEGER PRIMARY KEY,
        payload_json TEXT NOT NULL
    );
    """

    // MARK: - Schema v5 (hadith book/kitab structure)

    /// Adds the per-collection book (kitab) list to `hadith_books`.
    ///
    /// Each collection is divided into books (kutub) — Sahih al-Bukhari has 97,
    /// each with an English and an Arabic title — and the reader groups
    /// narrations under them. The list is stored as JSON on the catalogue row
    /// (a handful of collections, ~97 short entries each) rather than as its own
    /// table: it is read whole with the book and never queried piecewise.
    /// Purely additive — no content table is touched, so no row-count guard is
    /// needed; a nil column simply means the reader shows an unbroken listing.
    static let migrationV5 = """
    ALTER TABLE hadith_books ADD COLUMN sections_json TEXT;
    """

    // MARK: - Schema v4 (hadith identifiers)

    /// Re-keys `hadith_entries` on a textual canonical identifier.
    ///
    /// v3 keyed the table `(book_id, hadith_number INTEGER)`. Upstream prints
    /// sub-numbered narrations such as `402.2`, which truncated to `402` and
    /// collided with the real hadith 402 — the insert's `ON CONFLICT DO UPDATE`
    /// then overwrote one narration with the other. That silently destroyed 103
    /// narrations across 86 collision groups.
    ///
    /// `402.2` is an identifier, not a quantity, so the fix is textual: no
    /// `REAL`, no `Double`. The old rows are dropped rather than converted —
    /// the narrations they lost exist only in the regenerated seed packs, which
    /// re-import on the same launch via the manifest bump. Nothing user-owned
    /// lives in this table, and the checks below prove nothing else moved.
    static let migrationV4 = """
    -- Dropped first as well as last so a retry after a rolled-back attempt
    -- cannot trip over a leftover scratch table.
    DROP TABLE IF EXISTS _migration_v4_counts;

    -- Row counts for every user-owned table, captured before the drop.
    CREATE TEMP TABLE _migration_v4_counts AS
        SELECT 'key_value' AS table_name, COUNT(*) AS row_count FROM key_value
        UNION ALL SELECT 'quran_bookmarks', COUNT(*) FROM quran_bookmarks
        UNION ALL SELECT 'quran_reading_progress', COUNT(*) FROM quran_reading_progress
        UNION ALL SELECT 'content_reading_progress', COUNT(*) FROM content_reading_progress
        UNION ALL SELECT 'playback_progress', COUNT(*) FROM playback_progress
        UNION ALL SELECT 'media_bookmarks', COUNT(*) FROM media_bookmarks
        UNION ALL SELECT 'playlists', COUNT(*) FROM playlists
        UNION ALL SELECT 'downloaded_assets', COUNT(*) FROM downloaded_assets
        UNION ALL SELECT 'favorites', COUNT(*) FROM favorites
        UNION ALL SELECT 'prayer_log', COUNT(*) FROM prayer_log
        UNION ALL SELECT 'fasting_log', COUNT(*) FROM fasting_log
        UNION ALL SELECT 'tasbih_counters', COUNT(*) FROM tasbih_counters
        UNION ALL SELECT 'zikr_habit', COUNT(*) FROM zikr_habit;

    DROP INDEX IF EXISTS idx_hadith_entries_book;
    DROP TABLE IF EXISTS hadith_entries;

    CREATE TABLE hadith_entries (
        canonical_id TEXT PRIMARY KEY,     -- "bukhari|402.2|403"
        book_id TEXT NOT NULL,
        display_number TEXT NOT NULL,      -- exactly as the source prints it
        number_major INTEGER NOT NULL,
        number_minor INTEGER,              -- lookup only, never a sort key
        source_sequence INTEGER NOT NULL,  -- position in the source edition
        text_ar TEXT,
        text_en TEXT,
        text_ur TEXT,
        grades TEXT,
        source_book INTEGER,
        source_hadith INTEGER
    );

    -- Reading order is the source's own order: Tirmidhi prints 3604.02…3604.09
    -- then 3604.1 (meaning ten), and Malik uses .25/.5/.75 as insertion points,
    -- so neither the minor part nor a decimal reading sorts them correctly.
    CREATE INDEX IF NOT EXISTS idx_hadith_entries_reading_order
        ON hadith_entries (book_id, source_sequence);

    -- Deep links and cross-references resolve by printed number.
    CREATE INDEX IF NOT EXISTS idx_hadith_entries_display_number
        ON hadith_entries (book_id, display_number);

    -- Review state travels with each edition so the model round-trips through
    -- the store intact. Internal metadata only — never rendered in the reader.
    ALTER TABLE quran_editions ADD COLUMN review_state TEXT;
    """

    /// Each query selects violations; the migration commits only if all are empty.
    static let migrationV4Checks: [SQLiteDatabase.MigrationCheck] = [
        .init(
            sql: """
            SELECT table_name FROM _migration_v4_counts c
            WHERE c.row_count <> (
                CASE c.table_name
                    WHEN 'key_value' THEN (SELECT COUNT(*) FROM key_value)
                    WHEN 'quran_bookmarks' THEN (SELECT COUNT(*) FROM quran_bookmarks)
                    WHEN 'quran_reading_progress' THEN (SELECT COUNT(*) FROM quran_reading_progress)
                    WHEN 'content_reading_progress' THEN (SELECT COUNT(*) FROM content_reading_progress)
                    WHEN 'playback_progress' THEN (SELECT COUNT(*) FROM playback_progress)
                    WHEN 'media_bookmarks' THEN (SELECT COUNT(*) FROM media_bookmarks)
                    WHEN 'playlists' THEN (SELECT COUNT(*) FROM playlists)
                    WHEN 'downloaded_assets' THEN (SELECT COUNT(*) FROM downloaded_assets)
                    WHEN 'favorites' THEN (SELECT COUNT(*) FROM favorites)
                    WHEN 'prayer_log' THEN (SELECT COUNT(*) FROM prayer_log)
                    WHEN 'fasting_log' THEN (SELECT COUNT(*) FROM fasting_log)
                    WHEN 'tasbih_counters' THEN (SELECT COUNT(*) FROM tasbih_counters)
                    WHEN 'zikr_habit' THEN (SELECT COUNT(*) FROM zikr_habit)
                END
            )
            """,
            failure: "a user-data table lost or gained rows during the migration"
        ),
        .init(
            sql: """
            SELECT 1 WHERE NOT EXISTS (
                SELECT 1 FROM pragma_table_info('hadith_entries')
                WHERE name = 'canonical_id' AND pk = 1
            )
            """,
            failure: "hadith_entries.canonical_id is not the primary key"
        ),
        .init(
            sql: """
            SELECT name FROM pragma_table_info('hadith_entries')
            WHERE name = 'hadith_number'
            """,
            failure: "the old integer hadith_number column survived the migration"
        ),
        .init(
            sql: """
            SELECT canonical_id FROM hadith_entries
            GROUP BY canonical_id HAVING COUNT(*) > 1
            """,
            failure: "duplicate canonical IDs in hadith_entries"
        ),
    ]

    // MARK: - Schema v3 (hadith)

    /// Hadith collections and their entries. Each script lives in its own
    /// column so the reader can show one, two or all three.
    static let migrationV3 = """
    CREATE TABLE IF NOT EXISTS hadith_books (
        id TEXT PRIMARY KEY,
        title_english TEXT NOT NULL,
        title_urdu TEXT NOT NULL,
        hadith_count INTEGER NOT NULL DEFAULT 0,
        has_arabic INTEGER NOT NULL DEFAULT 0,
        has_english INTEGER NOT NULL DEFAULT 0,
        has_urdu INTEGER NOT NULL DEFAULT 0,
        section_count INTEGER NOT NULL DEFAULT 0
    );

    CREATE TABLE IF NOT EXISTS hadith_entries (
        book_id TEXT NOT NULL,
        hadith_number INTEGER NOT NULL,
        text_ar TEXT,
        text_en TEXT,
        text_ur TEXT,
        grades TEXT,
        ref_book INTEGER,
        ref_hadith INTEGER,
        PRIMARY KEY (book_id, hadith_number)
    );

    CREATE INDEX IF NOT EXISTS idx_hadith_entries_book
        ON hadith_entries (book_id, hadith_number);
    """

    // MARK: - Schema v1

    // Dates are stored as REAL (Unix seconds). Booleans as INTEGER 0/1.
    // JSON columns hold Codable payloads whose shape can evolve without
    // schema churn (settings, string arrays).
    static let migrationV1 = """
    -- Quran ------------------------------------------------------------
    CREATE TABLE IF NOT EXISTS quran_surahs (
        number INTEGER PRIMARY KEY,
        name_arabic TEXT NOT NULL,
        name_transliterated TEXT NOT NULL,
        name_english TEXT NOT NULL,
        name_urdu TEXT,
        ayah_count INTEGER NOT NULL,
        revelation_place TEXT NOT NULL
    );

    CREATE TABLE IF NOT EXISTS quran_ayahs (
        surah_number INTEGER NOT NULL,
        ayah_number INTEGER NOT NULL,
        text_arabic TEXT NOT NULL,
        PRIMARY KEY (surah_number, ayah_number)
    );

    CREATE TABLE IF NOT EXISTS quran_editions (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        kind TEXT NOT NULL,
        language TEXT NOT NULL,
        author TEXT,
        source_url TEXT,
        rights_status TEXT NOT NULL,
        is_available_offline INTEGER NOT NULL DEFAULT 0
    );

    CREATE TABLE IF NOT EXISTS quran_translations (
        edition_id TEXT NOT NULL,
        surah_number INTEGER NOT NULL,
        ayah_number INTEGER NOT NULL,
        text TEXT NOT NULL,
        PRIMARY KEY (edition_id, surah_number, ayah_number)
    );

    CREATE TABLE IF NOT EXISTS quran_tafsir (
        edition_id TEXT NOT NULL,
        surah_number INTEGER NOT NULL,
        ayah_start INTEGER NOT NULL,
        ayah_end INTEGER NOT NULL,
        text TEXT NOT NULL,
        source_url TEXT,
        PRIMARY KEY (edition_id, surah_number, ayah_start)
    );

    CREATE TABLE IF NOT EXISTS quran_bookmarks (
        id TEXT PRIMARY KEY,
        surah_number INTEGER NOT NULL,
        ayah_number INTEGER NOT NULL,
        note TEXT,
        created_at REAL NOT NULL
    );

    CREATE TABLE IF NOT EXISTS quran_reading_progress (
        surah_number INTEGER PRIMARY KEY,
        ayah_number INTEGER NOT NULL,
        updated_at REAL NOT NULL
    );

    -- Library content ----------------------------------------------------
    CREATE TABLE IF NOT EXISTS content_items (
        id TEXT PRIMARY KEY,
        source_url TEXT NOT NULL,
        type TEXT NOT NULL,
        title TEXT NOT NULL,
        title_urdu TEXT,
        language TEXT NOT NULL,
        author TEXT,
        category TEXT NOT NULL,
        body_html TEXT,
        body_plain_text TEXT,
        excerpt TEXT,
        published_at REAL,
        updated_at REAL,
        media_urls_json TEXT NOT NULL DEFAULT '[]',
        download_urls_json TEXT NOT NULL DEFAULT '[]',
        checksum TEXT,
        rights_status TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_content_items_category ON content_items (category);
    CREATE INDEX IF NOT EXISTS idx_content_items_language ON content_items (language);

    CREATE TABLE IF NOT EXISTS content_collections (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        category TEXT NOT NULL,
        item_ids_json TEXT NOT NULL DEFAULT '[]'
    );

    CREATE TABLE IF NOT EXISTS content_reading_progress (
        content_item_id TEXT PRIMARY KEY,
        fraction REAL NOT NULL,
        updated_at REAL NOT NULL
    );

    -- Media ----------------------------------------------------------------
    CREATE TABLE IF NOT EXISTS media_items (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        language TEXT NOT NULL,
        speaker TEXT,
        date REAL,
        duration_seconds REAL,
        media_type TEXT NOT NULL,
        source_url TEXT NOT NULL,
        stream_url TEXT,
        download_url TEXT,
        youtube_id TEXT,
        year INTEGER,
        month INTEGER,
        category TEXT NOT NULL,
        transcript_url TEXT,
        rights_status TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_media_items_year_month ON media_items (year, month);
    CREATE INDEX IF NOT EXISTS idx_media_items_category ON media_items (category);

    CREATE TABLE IF NOT EXISTS playback_progress (
        media_item_id TEXT PRIMARY KEY,
        position_seconds REAL NOT NULL,
        duration_seconds REAL NOT NULL,
        updated_at REAL NOT NULL
    );

    CREATE TABLE IF NOT EXISTS media_bookmarks (
        id TEXT PRIMARY KEY,
        media_item_id TEXT NOT NULL,
        position_seconds REAL NOT NULL,
        note TEXT,
        created_at REAL NOT NULL
    );

    CREATE TABLE IF NOT EXISTS playlists (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        media_item_ids_json TEXT NOT NULL DEFAULT '[]',
        created_at REAL NOT NULL,
        updated_at REAL NOT NULL
    );

    -- Downloads & favorites -------------------------------------------------
    CREATE TABLE IF NOT EXISTS downloaded_assets (
        id TEXT PRIMARY KEY,
        remote_url TEXT NOT NULL,
        relative_file_path TEXT NOT NULL,
        byte_size INTEGER NOT NULL,
        content_item_id TEXT,
        media_item_id TEXT,
        downloaded_at REAL NOT NULL
    );

    CREATE TABLE IF NOT EXISTS favorites (
        id TEXT PRIMARY KEY,
        content_item_id TEXT,
        media_item_id TEXT,
        created_at REAL NOT NULL
    );

    -- Trackers ---------------------------------------------------------------
    CREATE TABLE IF NOT EXISTS prayer_log (
        day_key TEXT NOT NULL,
        prayer TEXT NOT NULL,
        completion TEXT NOT NULL,
        updated_at REAL NOT NULL,
        PRIMARY KEY (day_key, prayer)
    );

    CREATE TABLE IF NOT EXISTS fasting_log (
        day_key TEXT PRIMARY KEY,
        fasted INTEGER NOT NULL,
        updated_at REAL NOT NULL
    );

    CREATE TABLE IF NOT EXISTS tasbih_counters (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        target INTEGER,
        count INTEGER NOT NULL DEFAULT 0,
        lifetime_count INTEGER NOT NULL DEFAULT 0,
        updated_at REAL NOT NULL
    );

    CREATE TABLE IF NOT EXISTS zikr_habit (
        day_key TEXT PRIMARY KEY,
        completed_count INTEGER NOT NULL DEFAULT 0,
        updated_at REAL NOT NULL
    );

    -- Events -------------------------------------------------------------
    CREATE TABLE IF NOT EXISTS events (
        id TEXT PRIMARY KEY,
        kind TEXT NOT NULL,
        title TEXT NOT NULL,
        title_urdu TEXT,
        details TEXT,
        start_date REAL,
        end_date REAL,
        dates_are_approximate INTEGER NOT NULL DEFAULT 0,
        venue TEXT,
        source_url TEXT,
        updated_at REAL
    );

    CREATE TABLE IF NOT EXISTS announcements (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        body TEXT,
        published_at REAL,
        source_url TEXT
    );

    -- Key-value store (settings, sync state) --------------------------------
    CREATE TABLE IF NOT EXISTS key_value (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        updated_at REAL NOT NULL
    );

    -- Full-text search --------------------------------------------------------
    -- External-content-free FTS tables kept in sync by SearchIndexService.
    CREATE VIRTUAL TABLE IF NOT EXISTS search_index USING fts5(
        domain,           -- 'quran' | 'library' | 'media' | 'events'
        item_id UNINDEXED,
        title,
        body,
        author,
        language UNINDEXED,
        tokenize = 'unicode61 remove_diacritics 2'
    );
    """

    // MARK: - Schema v2: official platform cache

    static let migrationV2 = """
    CREATE TABLE IF NOT EXISTS platform_cache (
        key TEXT PRIMARY KEY,
        payload_json TEXT NOT NULL,
        etag TEXT,
        updated_at REAL NOT NULL
    );

    CREATE TABLE IF NOT EXISTS official_feed_cache (
        id TEXT PRIMARY KEY,
        payload_json TEXT NOT NULL,
        published_at REAL NOT NULL,
        is_featured INTEGER NOT NULL DEFAULT 0,
        updated_at REAL NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_official_feed_cache_date
        ON official_feed_cache (is_featured DESC, published_at DESC);

    CREATE TABLE IF NOT EXISTS remote_zikr_schedule_cache (
        id TEXT PRIMARY KEY,
        payload_json TEXT NOT NULL,
        updated_at REAL NOT NULL
    );

    CREATE TABLE IF NOT EXISTS push_registration_state (
        installation_id TEXT PRIMARY KEY,
        token_hash TEXT,
        topics_json TEXT NOT NULL DEFAULT '[]',
        updated_at REAL NOT NULL
    );
    """
}
