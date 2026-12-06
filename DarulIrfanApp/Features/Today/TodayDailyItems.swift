import Foundation

// Today's Ayah of the Day, Hadith of the Day and Aqwal-e-Sheikh cards draw
// from pool `today`, which the Markaz keeps (owner, 2026-12-05: "yes they
// draw from pool"): the day's item of each kind by the pools' own day rule,
// which starts at day N of the list and goes forward to the first that can
// be shown to this reader. Nothing else chooses. When the pool gives nothing
// for a kind, that card shows what it showed before, from the bundled list
// and by its own rule, so the bundled lists stay.
//
// The Zikr tab's head panel reads pool `zikr`; the two are separate.

enum TodayDailyItems {
    /// The pool Today's three daily cards are drawn from.
    static let poolID = "today"

    // MARK: - The day's ayah

    /// The day's ayah for `date`: the one answer for everything that follows
    /// Today's ayah. Its card, the tafsir sheet, the bayan on the verses and
    /// the share card take it from `TodayDailyViewModel`, which asks here;
    /// the widgets ask here for each day they keep ahead (`WidgetAyahSync`).
    ///
    /// It is pool `today`'s ayah for the day when the pool has one this
    /// reader can be shown: the mushaf's Arabic and Akram-ut-Tarajum in the
    /// reading language, both read from the database. Otherwise it is the
    /// bundled list's, chosen as Today always chose it.
    ///
    /// - Parameters:
    ///   - timeZone: where the phone is; the day is its calendar date there.
    ///   - bundled: the bundled list, read only when the pool gives none.
    static func ayah(
        on date: Date,
        urdu: Bool,
        pools: ContentPoolsDocument,
        repository: (any QuranRepositoryProtocol)?,
        timeZone: TimeZone = .autoupdatingCurrent,
        bundled: @Sendable () -> [DailyAyah] = { SeedBundle.dailyAyat() }
    ) async -> DailyAyah? {
        if let pooled = await pooledAyah(on: date, urdu: urdu, pools: pools, repository: repository, timeZone: timeZone) {
            return pooled
        }
        return DailySelector.pick(bundled(), for: date, stream: .ayah, timeZone: timeZone)
    }

    /// Pool `today`'s ayah for the day, as Today's card takes one; nil when
    /// the pool gives none this reader can be shown.
    static func pooledAyah(
        on date: Date,
        urdu: Bool,
        pools: ContentPoolsDocument,
        repository: (any QuranRepositoryProtocol)?,
        timeZone: TimeZone = .autoupdatingCurrent
    ) async -> DailyAyah? {
        guard let repository, let items = pools.pool(poolID)?.items(of: .ayah), !items.isEmpty else { return nil }
        let day = ContentPoolDay.number(for: date, timeZone: timeZone)
        guard let found = await ZikrPoolResolver.ayah(in: items, day: day, urdu: urdu, repository: repository) else {
            return nil
        }
        return DailyAyah(pooled: found)
    }

    /// The day's ayah for each of the `days` days from `reference`'s own, in
    /// order, with the noon of the day it is for: the days the widgets keep
    /// ahead. Each is that day's own answer of `ayah(on:)`, so day N+1, N+2
    /// and on follow the same list by the same rule.
    static func ayat(
        from reference: Date,
        days: Int,
        urdu: Bool,
        pools: ContentPoolsDocument,
        repository: (any QuranRepositoryProtocol)?,
        timeZone: TimeZone = .autoupdatingCurrent,
        bundled: @Sendable () -> [DailyAyah] = { SeedBundle.dailyAyat() }
    ) async -> [(noon: Date, ayah: DailyAyah)] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = calendar.startOfDay(for: reference)
        // Read once, for whichever of the days the pool gives nothing.
        let list = bundled()
        var ahead: [(noon: Date, ayah: DailyAyah)] = []
        for offset in 0..<max(days, 0) {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) else { continue }
            let chosen = await ayah(
                on: noon, urdu: urdu, pools: pools, repository: repository, timeZone: timeZone, bundled: { list }
            )
            if let chosen {
                ahead.append((noon: noon, ayah: chosen))
            }
        }
        return ahead
    }

    // MARK: - The day's narration

    /// Pool `today`'s narration for the day, from its bundled collection;
    /// nil when the pool gives none this reader can be shown (an Urdu reader
    /// only one with Urdu, another reader only one with English), and the
    /// Hadith of the Day card then chooses among the topics' narrations as
    /// it did.
    static func pooledHadith(
        on date: Date,
        urdu: Bool,
        pools: ContentPoolsDocument,
        repository: (any HadithRepositoryProtocol)?,
        timeZone: TimeZone = .autoupdatingCurrent
    ) async -> ZikrPoolHadith? {
        guard let repository, let items = pools.pool(poolID)?.items(of: .hadith), !items.isEmpty else { return nil }
        let day = ContentPoolDay.number(for: date, timeZone: timeZone)
        return await ZikrPoolResolver.hadith(in: items, day: day, urdu: urdu, repository: repository)
    }

    // MARK: - The day's saying

    /// The day's saying: pool `today`'s, in the reading language with that
    /// language's attribution, when the pool has one with words in that
    /// language; otherwise the bundled Aqwal's, chosen as Today always chose
    /// it.
    ///
    /// - Parameter bundled: the bundled Aqwal in Urdu (`true`) or English,
    ///   read only when the pool gives none.
    static func saying(
        on date: Date,
        urdu: Bool,
        pools: ContentPoolsDocument,
        timeZone: TimeZone = .autoupdatingCurrent,
        bundled: (Bool) -> [DailyInspiration] = { SeedBundle.aqwalESheikh(urdu: $0) }
    ) -> DailyInspiration? {
        if let pooled = pooledSaying(on: date, urdu: urdu, pools: pools, timeZone: timeZone) {
            return pooled
        }
        return DailySelector.pick(bundled(urdu), for: date, stream: .aqwal, timeZone: timeZone)
    }

    /// Pool `today`'s saying for the day, as the Aqwal-e-Sheikh card takes
    /// one; nil when the pool has none with words in the reading language.
    static func pooledSaying(
        on date: Date,
        urdu: Bool,
        pools: ContentPoolsDocument,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> DailyInspiration? {
        guard let items = pools.pool(poolID)?.items(of: .saying), !items.isEmpty else { return nil }
        let day = ContentPoolDay.number(for: date, timeZone: timeZone)
        return ContentPoolDay.item(of: items, day: day) { item -> DailyInspiration? in
            guard case .saying(let saying) = item.content,
                  let shown = ZikrPoolSaying(saying, urdu: urdu) else { return nil }
            return DailyInspiration(
                id: item.id,
                kind: .aqwalESheikh,
                text: shown.words,
                attribution: shown.attribution ?? "",
                sourceUrl: shown.link?.absoluteString,
                rightsStatus: nil
            )
        }
    }
}

extension DailyAyah {
    /// A pool's ayah as Today's ayah card and the widgets take the day's
    /// ayah: the reference and id written as the bundled list writes them,
    /// the mushaf's Arabic joined as the card joins a run, and
    /// Akram-ut-Tarajum in the reading language, each ayah of a run followed
    /// by its number.
    init(pooled: ZikrPoolAyah) {
        let verses = pooled.from == pooled.to
            ? "\(pooled.surah):\(pooled.from)"
            : "\(pooled.surah):\(pooled.from)-\(pooled.to)"
        let translation = ZikrPoolRules.translation(of: pooled, first: pooled.translations.count)
        self.init(
            id: verses,
            surah: pooled.surah,
            ayahStart: pooled.from,
            ayahEnd: pooled.to,
            reference: "Qur'an \(verses)",
            arabic: ZikrPoolRules.arabic(of: pooled, first: pooled.arabic.count),
            english: pooled.isUrdu ? nil : translation,
            urdu: pooled.isUrdu ? translation : nil,
            theme: nil
        )
    }
}
