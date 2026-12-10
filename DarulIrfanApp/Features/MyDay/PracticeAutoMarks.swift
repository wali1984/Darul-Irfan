import Foundation

// What Self-accountability marks by itself (owner, 8 December 2026: "must be
// integrated with other app features, e.g., if someone did zikr it auto
// marks, same with tilawat etc and prayer trackers etc").
//
// The app marks only what it saw done on this phone, on the day it was done:
//
//   Personal Zikr            the day's sessions of Your Daily Personal Zikr
//                            come to 30 minutes, the form's own measure
//   Online Zikr              ten minutes on Our Sheikh's stage while the
//                            Zikr is live
//   Tilawat                  five minutes of reading in the Qur'an reader
//   Five daily prayers       all five prayers of the day marked prayed on
//                            the prayer tracker, alone or in congregation
//                            (owner, 8 December 2026: "Prayer read and
//                            congressional both fill the requirement"); a
//                            prayer marked qaza is not one of them
//   Istighfar, Durood Sharif the practice's own Tasbih counter reaches the
//                            number the person set on it (`PracticeCounters`)
//
// Tahajjud and a person's own practices are marked by hand: nothing in the
// app records them.
//
// The hand has the last word. A mark the person takes off is not put back
// that day, and a mark the person made is never taken off. One mark follows
// its source: the app's own mark of the five prayers leaves when the
// tracker's five are no longer all prayed (a batch undone, a mark put right).
// Nothing is sent anywhere: the marks live in My Day's file, as before.
// Android PracticeAutoMarks.

/// A practice on a day: what a mark is.
struct PracticeDayMark: Hashable, Sendable {
    let practiceID: String
    let dayKey: String
}

enum PracticeAutoMarks {
    /// The practices the app can mark by itself, each by its practice id.
    enum Source: String, CaseIterable, Sendable {
        case onlineZikr = "online-zikr"
        case tilawat
        /// The five daily prayers, prayed alone or in congregation (the key
        /// the practice has always been kept under).
        case congregation
        case istighfar
        case durood
        case personalZikr = "personal-zikr"

        var practiceID: String { rawValue }
    }

    /// The form's measure for Personal Zikr: at least 30 minutes.
    static let personalZikrMeasure: TimeInterval = 30 * 60
    /// On Our Sheikh's stage while the Zikr is live: never a mere glance.
    static let stageMeasure: TimeInterval = 10 * 60
    /// Reading in the Qur'an reader.
    static let readingMeasure: TimeInterval = 5 * 60
    /// The stage answers every two seconds; a longer silence than this is
    /// the app away from it.
    static let stageGap: TimeInterval = 30
    /// The reader saves each new place; a longer pause than this between two
    /// places is not counted as reading.
    static let readingGap: TimeInterval = 180
    /// How far back the five prayers' practice is compared with the prayer
    /// tracker: the tracker's own reach in My Day, a year and today.
    static let fivePrayersReach = PrayerYearCalendar.reachDays

    static func source(of practiceID: String) -> Source? {
        Source(rawValue: practiceID)
    }

    // MARK: The hand and the app

    /// Whether the app may mark the practice on that day: one it can see,
    /// still on the person's list, not marked yet, and not taken off by hand
    /// that day.
    static func mayMark(_ practiceID: String, dayKey: String, in document: MyDayDocument) -> Bool {
        guard source(of: practiceID) != nil else { return false }
        if document.hiddenPractices.contains(practiceID) { return false }
        if document.practiceMarks[dayKey]?.contains(practiceID) == true { return false }
        if document.handCleared[dayKey]?.contains(practiceID) == true { return false }
        return true
    }

    /// The document after the app's own marks: `withdrawing` takes off only
    /// marks the app made, `adding` marks only where `mayMark` allows. Nil
    /// when nothing changes, so nothing is written.
    static func applying(
        adding: [PracticeDayMark],
        withdrawing: [PracticeDayMark] = [],
        to document: MyDayDocument
    ) -> MyDayDocument? {
        var candidate = document
        var changed = false
        for mark in withdrawing where candidate.autoMarks[mark.dayKey]?.contains(mark.practiceID) == true {
            remove(mark.practiceID, from: &candidate.autoMarks, dayKey: mark.dayKey)
            remove(mark.practiceID, from: &candidate.practiceMarks, dayKey: mark.dayKey)
            changed = true
        }
        for mark in adding where mayMark(mark.practiceID, dayKey: mark.dayKey, in: candidate) {
            candidate.practiceMarks[mark.dayKey, default: []].insert(mark.practiceID)
            candidate.autoMarks[mark.dayKey, default: []].insert(mark.practiceID)
            changed = true
        }
        return changed ? candidate : nil
    }

    /// The document after one tap by hand: the practice marked, or its mark
    /// taken off. Either way the mark is the person's own from then on, and
    /// one taken off is remembered, so the app does not put it back that day.
    static func toggledByHand(_ practiceID: String, dayKey: String, in document: MyDayDocument) -> MyDayDocument {
        var candidate = document
        if candidate.practiceMarks[dayKey]?.contains(practiceID) == true {
            remove(practiceID, from: &candidate.practiceMarks, dayKey: dayKey)
            if source(of: practiceID) != nil {
                candidate.handCleared[dayKey, default: []].insert(practiceID)
            }
        } else {
            candidate.practiceMarks[dayKey, default: []].insert(practiceID)
            remove(practiceID, from: &candidate.handCleared, dayKey: dayKey)
        }
        remove(practiceID, from: &candidate.autoMarks, dayKey: dayKey)
        return candidate
    }

    /// Whether that day's mark of the practice is one the app made.
    static func isByApp(_ practiceID: String, dayKey: String, in document: MyDayDocument) -> Bool {
        document.practiceMarks[dayKey]?.contains(practiceID) == true
            && document.autoMarks[dayKey]?.contains(practiceID) == true
    }

    private static func remove(_ practiceID: String, from marks: inout [String: Set<String>], dayKey: String) {
        guard var day = marks[dayKey] else { return }
        day.remove(practiceID)
        marks[dayKey] = day.isEmpty ? nil : day
    }

    // MARK: The rules

    /// The days on which the sessions of Your Daily Personal Zikr come to
    /// the practice's measure. A session counts on the day it ended.
    static func personalZikrDays(_ history: [PersonalZikrEntry], timeZone: TimeZone = .current) -> Set<String> {
        var totals: [String: TimeInterval] = [:]
        for entry in history where entry.duration > 0 {
            totals[DayKey.make(from: entry.endedAt, timeZone: timeZone), default: 0] += entry.duration
        }
        return Set(totals.filter { $0.value >= personalZikrMeasure }.keys)
    }

    /// Whether all five prayers of a day are marked prayed, alone or in
    /// congregation (`PrayerCompletion.countsAsPrayed`).
    static func isFivePrayersDay(_ marks: [Prayer: PrayerCompletion]) -> Bool {
        Prayer.obligatory.allSatisfy { marks[$0]?.countsAsPrayed == true }
    }

    /// What the prayer tracker's record asks of the five prayers' practice
    /// over `dayKeys`: a mark where the five are all prayed, and the app's
    /// own mark taken off where they no longer are.
    static func fivePrayersChanges(
        dayKeys: [String],
        tracker: [String: [Prayer: PrayerCompletion]],
        document: MyDayDocument
    ) -> (adding: [PracticeDayMark], withdrawing: [PracticeDayMark]) {
        let practiceID = Source.congregation.practiceID
        var adding: [PracticeDayMark] = []
        var withdrawing: [PracticeDayMark] = []
        for key in dayKeys {
            if isFivePrayersDay(tracker[key] ?? [:]) {
                if mayMark(practiceID, dayKey: key, in: document) {
                    adding.append(PracticeDayMark(practiceID: practiceID, dayKey: key))
                }
            } else if document.autoMarks[key]?.contains(practiceID) == true {
                withdrawing.append(PracticeDayMark(practiceID: practiceID, dayKey: key))
            }
        }
        return (adding, withdrawing)
    }
}

// MARK: - Presence

/// Time that counts only while it keeps coming: each sign of presence adds
/// the time since the one before it, unless that is longer than the gap
/// allowed (the app was away). A new day begins at nothing, and its first
/// sign adds nothing.
struct PresenceMeter: Equatable, Sendable {
    private(set) var dayKey: String
    private(set) var seconds: TimeInterval
    private(set) var lastSign: Date?

    init(dayKey: String = "", seconds: TimeInterval = 0) {
        self.dayKey = dayKey
        self.seconds = seconds
        self.lastSign = nil
    }

    /// Counts a sign of presence at `now` and returns the day's total.
    @discardableResult
    mutating func sign(at now: Date, dayKey: String, gap: TimeInterval) -> TimeInterval {
        if dayKey != self.dayKey {
            self.dayKey = dayKey
            seconds = 0
            lastSign = nil
        }
        if let last = lastSign {
            let since = now.timeIntervalSince(last)
            if since > 0, since <= gap { seconds += since }
        }
        lastSign = now
        return seconds
    }
}

// MARK: - The live marker

/// Where the app's features say what they saw, and where the prayer
/// tracker's record is compared with the five prayers' practice. One call
/// from each place a deed is recorded: Your Daily Personal Zikr
/// (`PersonalZikrStore`), Our Sheikh's stage (`ZikrStageModel.poll`), the
/// Qur'an reader (`SurahReaderViewModel`, and `SurahReaderView` for a surah's
/// end) and a Tasbih counter reaching its number (`TasbihCounterViewModel`,
/// told by notification). The reader also ticks the person's goals of
/// reciting a passage (`GoalTicks`).
@MainActor
final class PracticeAutoMarker {
    static let shared = PracticeAutoMarker()

    private static let stageKey = "myday.autoMarks.stagePresence"
    private static let readingKey = "myday.autoMarks.readingPresence"

    private let store: MyDayStore
    private let defaults: UserDefaults
    private var stage: PresenceMeter
    private var reading: PresenceMeter
    private var tracker: (any TrackerRepositoryProtocol)?
    private var observer: NSObjectProtocol?
    private var counterObserver: NSObjectProtocol?
    private var isComparing = false
    private var compareAgain = false

    init(
        store: MyDayStore = .shared,
        defaults: UserDefaults = .standard,
        tracker: (any TrackerRepositoryProtocol)? = nil
    ) {
        self.store = store
        self.defaults = defaults
        self.tracker = tracker
        stage = Self.restored(defaults, key: Self.stageKey)
        reading = Self.restored(defaults, key: Self.readingKey)
    }

    /// Given the prayer tracker once, at launch (`AppDependencies.live`):
    /// from then on every change of a mark compares the five prayers'
    /// practice with the tracker's record, and a Tasbih counter that
    /// reaches its number marks the practice it keeps.
    func attach(tracker: any TrackerRepositoryProtocol) {
        self.tracker = tracker
        if observer == nil {
            observer = NotificationCenter.default.addObserver(
                forName: .devotionalMarksChanged,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in await self?.compareFivePrayers() }
            }
        }
        if counterObserver == nil {
            counterObserver = NotificationCenter.default.addObserver(
                forName: .tasbihTargetReached,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard let counterID = note.userInfo?[PracticeCounters.counterIDKey] as? UUID else { return }
                Task { @MainActor in self?.tasbihTargetReached(counterID: counterID) }
            }
        }
        Task {
            #if DEBUG
            // The picture tour's sample day, in place before any page opens.
            await MyDaySample.seedIfAsked(store: store, tracker: tracker)
            #endif
            await refresh()
        }
    }

    /// Looks again at everything the app can see without being told: on
    /// launch, and when My Day or Self-accountability opens.
    func refresh() async {
        markPersonalZikr(PersonalZikrStore.shared.history)
        await compareFivePrayers()
    }

    // MARK: What the features report

    /// Your Daily Personal Zikr recorded a session. Deferred, because the
    /// store may be reporting from its own start-up.
    func personalZikrRecorded(_ history: [PersonalZikrEntry]) {
        Task { @MainActor [weak self] in self?.markPersonalZikr(history) }
    }

    /// Our Sheikh's stage answered while the app showed it.
    func stagePolled(groupID: String, live: HalqaStageUpdate.Live?, at now: Date = Date()) {
        guard HalqahStage.isOurSheikh(groupID), let live, live.isTest != true else { return }
        let dayKey = DayKey.make(from: now)
        let before = stage
        let total = stage.sign(at: now, dayKey: dayKey, gap: PracticeAutoMarks.stageGap)
        keep(stage, before: before, key: Self.stageKey)
        if total >= PracticeAutoMarks.stageMeasure {
            store.markByApp(PracticeAutoMarks.Source.onlineZikr.practiceID, dayKey: dayKey)
        }
    }

    /// The Qur'an reader saved a new place: `surah:ayah`, when it says which.
    /// Five minutes of reading mark Tilawat; a goal of reciting a passage
    /// that ends at that ayah is ticked for the day (`GoalTicks`).
    func readingMoved(at now: Date = Date(), surah: Int? = nil, ayah: Int? = nil) {
        let dayKey = DayKey.make(from: now)
        let before = reading
        let total = reading.sign(at: now, dayKey: dayKey, gap: PracticeAutoMarks.readingGap)
        keep(reading, before: before, key: Self.readingKey)
        if total >= PracticeAutoMarks.readingMeasure {
            store.markByApp(PracticeAutoMarks.Source.tilawat.practiceID, dayKey: dayKey)
        }
        if let surah, let ayah {
            store.tickGoalsByApp(at: now) { GoalTicks.placeReaches($0, surah: surah, ayah: ayah) }
        }
    }

    /// The Qur'an reader showed the end of a surah of `ayahCount` ayat after
    /// it had been scrolled into: a goal of reciting a passage that closes
    /// that surah is ticked for the day (`GoalTicks`).
    func readingReachedEnd(ofSurah surah: Int, ayahCount: Int, at now: Date = Date()) {
        store.tickGoalsByApp(at: now) { GoalTicks.surahEndReaches($0, surah: surah, ayahCount: ayahCount) }
    }

    /// A Tasbih counter reached the number the person set on it: when it is
    /// the counter kept for Istighfar or Durood Sharif (`PracticeCounters`),
    /// that practice is marked for the day, unless the person took its mark
    /// off that day.
    func tasbihTargetReached(counterID: UUID, at now: Date = Date()) {
        guard let practiceID = PracticeCounters.practiceID(forCounter: counterID, defaults: defaults) else { return }
        store.markByApp(practiceID, dayKey: DayKey.make(from: now))
    }

    /// Compares the five prayers' practice with the prayer tracker's record
    /// over the tracker's reach. Its own write tells the listeners again;
    /// that second look finds nothing left to change.
    func compareFivePrayers() async {
        guard let tracker else { return }
        if isComparing {
            compareAgain = true
            return
        }
        isComparing = true
        defer { isComparing = false }
        repeat {
            compareAgain = false
            store.loadIfNeeded()
            guard store.canRead else { return }
            let keys = DayKey.trailing(PracticeAutoMarks.fivePrayersReach, endingAt: Date())
            guard let entries = try? await tracker.prayerLog(dayKeys: keys) else { return }
            var byDay: [String: [Prayer: PrayerCompletion]] = [:]
            for entry in entries {
                byDay[entry.dayKey, default: [:]][entry.prayer] = entry.completion
            }
            let changes = PracticeAutoMarks.fivePrayersChanges(dayKeys: keys, tracker: byDay, document: store.document)
            store.applyAppMarks(adding: changes.adding, withdrawing: changes.withdrawing)
        } while compareAgain
    }

    // MARK: Private

    private func markPersonalZikr(_ history: [PersonalZikrEntry]) {
        let days = PracticeAutoMarks.personalZikrDays(history)
        guard !days.isEmpty else { return }
        let practiceID = PracticeAutoMarks.Source.personalZikr.practiceID
        store.applyAppMarks(adding: days.sorted().map { PracticeDayMark(practiceID: practiceID, dayKey: $0) })
    }

    /// Keeps a meter's day and total through a restart, written when the
    /// day changes and at each further half minute.
    private func keep(_ meter: PresenceMeter, before: PresenceMeter, key: String) {
        let step = Int(meter.seconds / 30)
        guard meter.dayKey != before.dayKey || step != Int(before.seconds / 30) else { return }
        defaults.set(["day": meter.dayKey, "seconds": meter.seconds], forKey: key)
    }

    private static func restored(_ defaults: UserDefaults, key: String) -> PresenceMeter {
        guard let saved = defaults.dictionary(forKey: key),
              let day = saved["day"] as? String,
              let seconds = saved["seconds"] as? Double,
              seconds.isFinite, seconds >= 0 else { return PresenceMeter() }
        return PresenceMeter(dayKey: day, seconds: seconds)
    }
}
