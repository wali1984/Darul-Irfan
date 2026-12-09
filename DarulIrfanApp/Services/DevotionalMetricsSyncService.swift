import Foundation
import WidgetKit

/// Builds one compact on-device summary for widgets and Apple Watch.
/// Repositories remain the source of truth; this service never uploads data.
@MainActor
final class DevotionalMetricsSyncService {
    private let quranRepository: any QuranRepositoryProtocol
    private let trackerRepository: any TrackerRepositoryProtocol
    private let watchSync: WatchSyncService
    /// The Live Activity, told when the marks change so that it shows what
    /// Today's card shows (set by `AppDependencies`; nil in tests).
    var liveActivity: PrayerLiveActivityCoordinator?

    init(
        quranRepository: any QuranRepositoryProtocol,
        trackerRepository: any TrackerRepositoryProtocol,
        watchSync: WatchSyncService
    ) {
        self.quranRepository = quranRepository
        self.trackerRepository = trackerRepository
        self.watchSync = watchSync
    }

    func refresh(reference: Date = Date()) async {
        let dayKey = DayKey.make(from: reference)
        // Yesterday's marks too: its Isha is the prayer cards' prayer after
        // midnight until Fajr.
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: reference) ?? reference.addingTimeInterval(-86_400)
        let yesterdayKey = DayKey.make(from: yesterday)
        let markedRows = try? await trackerRepository.prayerLog(dayKeys: [yesterdayKey, dayKey])
        let prayerRows = (markedRows ?? []).filter { $0.dayKey == dayKey }
        let summary = try? await trackerRepository.streakSummary(endingAt: dayKey, windowDays: 30)
        let lastRead = try? await quranRepository.lastReadPosition()
        let counters = (try? await trackerRepository.tasbihCounters()) ?? []
        let zikrHabit = (try? await trackerRepository.zikrHabit(dayKeys: [dayKey]))?.first

        let completed = prayerRows.filter { $0.completion.countsAsPrayed }.count
        let activeCounter = counters.max { lhs, rhs in lhs.updatedAt < rhs.updatedAt }

        // Loaded only now, with nothing awaited before the save: a snapshot
        // the app wrote while the queries above ran (a new place or method)
        // must not be overwritten with the older one.
        guard var snapshot = PrayerWidgetSnapshot.load() else { return }
        snapshot.devotionalMetrics = WidgetDevotionalMetrics(
            prayersCompleted: min(completed, 5),
            prayerGoal: 5,
            prayerStreakDays: summary?.currentStreakDays ?? 0,
            prayerCompletionRate: min(max(summary?.completionRate ?? 0, 0), 1),
            quranSurahNumber: lastRead?.surahNumber,
            quranAyahNumber: lastRead?.ayahNumber,
            tasbihCounterID: activeCounter?.id,
            tasbihTitle: activeCounter.map { PracticeCounters.shownTitle(of: $0) },
            tasbihCount: activeCounter?.count ?? 0,
            tasbihTarget: activeCounter?.target,
            zikrCompletionsToday: zikrHabit?.completedCount ?? 0,
            updatedAt: reference,
            // Left out when the marks could not be read: the cards then go
            // by the time alone.
            prayerMarks: markedRows.map { Self.prayerMarks($0, days: [yesterdayKey, dayKey]) }
        )
        snapshot.save()
        watchSync.send(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
        await liveActivity?.marksChanged(in: snapshot)
    }

    /// The marks the prayer cards read, by day, then prayer: each marked
    /// prayer's mark. Every day asked for is there, one with no mark empty.
    static func prayerMarks(_ rows: [PrayerLogEntry], days: [String]) -> [String: [String: String]] {
        var marks: [String: [String: String]] = [:]
        for day in days { marks[day] = [:] }
        for row in rows where row.completion != .unmarked && marks[row.dayKey] != nil {
            marks[row.dayKey]?[row.prayer.rawValue] = row.completion.rawValue
        }
        return marks
    }
}
