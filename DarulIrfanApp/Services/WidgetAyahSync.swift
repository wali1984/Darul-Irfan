import Foundation
import WidgetKit

/// Writes the Ayah of the Day for the phone's next days into the widget
/// snapshot, exactly as Today shows it (TodayDailyViewModel): the same day's
/// ayah for each day (`TodayDailyItems.ayah(on:)`: pool `today`'s, else the
/// bundled list's), the mushaf's own Arabic, the Silsila's Akram-ut-Tarajum
/// in the reading language and the full reference. The widgets cannot open
/// the Quran database themselves.
@MainActor
enum WidgetAyahSync {
    /// Days written ahead: the nine the prayer snapshot covers.
    static let days = 9

    /// - Parameters:
    ///   - rewrite: reads every day again, the ones already written too: the
    ///     text of a translation was replaced (`ContentUpdatesService`).
    ///   - pools: the Markaz's pools; the copy in use when nil.
    static func refresh(
        repository: any QuranRepositoryProtocol,
        language: String,
        reference: Date = Date(),
        phoneTimeZone: TimeZone = .autoupdatingCurrent,
        rewrite: Bool = false,
        pools: ContentPoolsDocument? = nil
    ) async {
        guard let existing = PrayerWidgetSnapshot.load() else { return }

        // Each day's own ayah, by the rule Today's card follows.
        let ahead = await TodayDailyItems.ayat(
            from: reference,
            days: days,
            urdu: language == "ur",
            pools: pools ?? ContentPoolsLibrary.shared.document,
            repository: repository,
            timeZone: phoneTimeZone
        )
        guard !ahead.isEmpty else { return }
        let wanted: [(key: String, ayah: DailyAyah)] = ahead.map { day in
            (key: PrayerWidgetSnapshot.dayKey(for: day.noon, in: phoneTimeZone), ayah: day.ayah)
        }

        // A day already written in this language with the ayah it is to
        // show is kept; only the rest are read from the database. A day
        // written with another ayah (the Markaz changed the pool) is read
        // again.
        let written: [String: WidgetDailyAyah] = rewrite ? [:] : (existing.dailyAyahs ?? [:])
        let kept = written.filter { key, value in
            wanted.contains { $0.key == key && keeps(value, for: $0.ayah, language: language) }
        }
        var resolved = kept
        let surahs = (try? await repository.allSurahs()) ?? []
        for (key, ayah) in wanted where resolved[key] == nil {
            resolved[key] = await resolve(ayah, language: language, repository: repository, surahs: surahs)
        }
        guard resolved != (existing.dailyAyahs ?? [:]) else { return }

        // Loaded again with nothing awaited before the save, so a snapshot
        // written meanwhile (a new place or method) is never overwritten.
        guard var snapshot = PrayerWidgetSnapshot.load() else { return }
        snapshot.dailyAyahs = resolved
        snapshot.save()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Whether what a day has written is the ayah it is to show, in the
    /// language asked for.
    nonisolated static func keeps(_ written: WidgetDailyAyah, for ayah: DailyAyah, language: String) -> Bool {
        written.languageCode == language
            && written.surah == ayah.surah
            && written.ayahStart == ayah.ayahStart
            && written.ayahEnd == max(ayah.ayahStart, ayah.ayahEnd)
    }

    private static func resolve(
        _ ayah: DailyAyah,
        language: String,
        repository: any QuranRepositoryProtocol,
        surahs: [QuranSurah]
    ) async -> WidgetDailyAyah {
        let range = ayah.ayahStart...max(ayah.ayahStart, ayah.ayahEnd)
        let mushaf = ((try? await repository.ayahs(inSurah: ayah.surah)) ?? [])
            .filter { range.contains($0.ayahNumber) }
            .sorted { $0.ayahNumber < $1.ayahNumber }
        let arabic = mushaf.isEmpty ? ayah.arabic : mushaf.map(\.textArabic).joined(separator: " ")
        let rows = ((try? await repository.translations(editionID: "akram-ut-tarajum-\(language)", surahNumber: ayah.surah)) ?? [])
            .filter { range.contains($0.ayahNumber) }
            .sorted { $0.ayahNumber < $1.ayahNumber }
        let translation = rows.isEmpty
            ? ayah.translation(for: language == "ur" ? .urdu : .english)
            : rows.map { row in range.count > 1 ? "\(row.text) (\(row.ayahNumber))" : row.text }.joined(separator: " ")
        let surah = surahs.first { $0.id == ayah.surah }
        let name = (language == "ur" ? surah?.nameArabic : surah?.nameTransliterated) ?? ""
        let verses = range.count > 1 ? "\(range.lowerBound)-\(range.upperBound)" : "\(range.lowerBound)"
        let reference = range.count > 1
            ? String(localized: "Surah \(name) (\(ayah.surah)), Ayat \(verses)")
            : String(localized: "Surah \(name) (\(ayah.surah)), Ayah \(verses)")
        return WidgetDailyAyah(
            surah: ayah.surah,
            ayahStart: range.lowerBound,
            ayahEnd: range.upperBound,
            arabic: arabic,
            translation: translation,
            reference: reference,
            languageCode: language
        )
    }
}
