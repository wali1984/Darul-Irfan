#if DEBUG
import Foundation

/// A sample of a person's days for the picture tour (`DI_SCREENSHOTS=myday`,
/// launch argument `--uitesting-my-day-sample`): three weeks of prayer marks
/// with all four marks among them, a month of practices with one practice of
/// the person's own among them (so the last 30 days have something to count),
/// a few fasts, two goals and one suggested goal (with its way to the
/// Qur'an), and a name for My Day's main card (`nameIfAsked`), so My Day,
/// Self-accountability, the prayer tracker and the Fasting record are
/// photographed as a person would see them.
///
/// Written through the real stores, and only where they hold nothing: a day
/// that carries a mark already is left as it is (but for yesterday's five
/// prayers), so the sample can be asked for at every launch of the tour and
/// whatever an earlier tour left on the simulator stays. The prayer marks go
/// to the tracker, so the congregation practice is then marked by the app's
/// own rule, and today's Personal Zikr and Tilawat go through the app's own
/// way of marking. Debug builds only; a build for people has none of this.
@MainActor
enum MyDaySample {
    static let argument = "--uitesting-my-day-sample"

    private static let readingTask = UUID(uuidString: "6D7944A1-5A4D-4C1B-9E55-000000000001")
    private static let callTask = UUID(uuidString: "6D7944A1-5A4D-4C1B-9E55-000000000002")
    private static let ownPractice = UUID(uuidString: "6D7944A1-5A4D-4C1B-9E55-000000000003")
    private static let suggestedGoal = UUID(uuidString: "6D7944A1-5A4D-4C1B-9E55-000000000004")

    static func seedIfAsked(store: MyDayStore, tracker: any TrackerRepositoryProtocol) async {
        guard ProcessInfo.processInfo.arguments.contains(argument) else { return }
        store.loadIfNeeded()
        guard store.canRead else { return }

        let calendar = PrayerTrackerCalendar.calendar()
        let now = Date()
        let today = calendar.startOfDay(for: now)
        func day(_ back: Int) -> Date {
            calendar.date(byAdding: .day, value: -back, to: today) ?? today
        }
        func key(_ back: Int) -> String {
            DayKey.make(from: day(back), timeZone: calendar.timeZone)
        }

        // The prayer tracker: each day of these three weeks that carries no
        // mark yet. Yesterday is written every time, all five in
        // congregation, so the tour can show what the app makes of such a day
        // on whichever day it is run.
        let span = 21
        if let stored = try? await tracker.prayerLog(dayKeys: (0..<span).map { key($0) }) {
            let marked = Set(stored.filter { $0.completion != .unmarked }.map(\.dayKey))
            var entries: [PrayerLogEntry] = []
            for back in 0..<span where back == 1 || !marked.contains(key(back)) {
                for (index, prayer) in Prayer.obligatory.enumerated() {
                    guard let mark = prayerMark(back: back, index: index) else { continue }
                    entries.append(PrayerLogEntry(dayKey: key(back), prayer: prayer, completion: mark, updatedAt: now))
                }
            }
            _ = try? await tracker.savePrayerLogs(entries)
        }

        // My Day's own file: a practice of the person's own (named in the
        // app's language), the days of this month back without a practice
        // marked, a few fasts where the last weeks hold none, and two tasks.
        let urdu = Locale.preferredLanguages.first?.hasPrefix("ur") == true
        let ownID = ownPractice ?? UUID()
        let handPractices = ["online-zikr", "tilawat", "tahajjud", "istighfar", "durood", "personal-zikr", ownID.uuidString]
        store.writeSample { sample in
            if let index = sample.ownPractices.firstIndex(where: { $0.id == ownID }) {
                sample.ownPractices[index].title = urdu ? "صدقہ" : "Sadaqah"
            } else if sample.ownPractices.count < SelfAccountability.ownLimit {
                sample.ownPractices.append(OwnPractice(id: ownID, title: urdu ? "صدقہ" : "Sadaqah"))
            }
            for back in 1...29 where sample.practiceMarks[key(back)] == nil {
                var marks: Set<String> = []
                for (index, practice) in handPractices.enumerated() where (back * 5 + index * 3) % 4 != 0 {
                    marks.insert(practice)
                }
                // Two full days besides, as the month draws them.
                if back == 2 || back == 6 {
                    marks.formUnion(handPractices)
                    marks.insert("congregation")
                }
                sample.practiceMarks[key(back)] = marks
            }
            if !(1...40).contains(where: { sample.fasts[key($0)] != nil }) {
                for back in 1...40 {
                    let weekday = calendar.component(.weekday, from: day(back))
                    if weekday == 2 || weekday == 5 {
                        sample.fasts[key(back)] = .voluntary
                    }
                }
                sample.fasts[key(9)] = .qada
            }
            place(
                DayTask(
                    id: readingTask ?? UUID(),
                    title: urdu ? "دس صفحات کا مطالعہ" : "Read ten pages",
                    startDay: today,
                    timing: .afterPrayer(.fajr, minutes: 0),
                    repeatRule: .daily,
                    completedDays: [key(0)]
                ),
                in: &sample
            )
            place(
                DayTask(
                    id: callTask ?? UUID(),
                    title: urdu ? "گھر والوں کو فون" : "Call home",
                    startDay: today,
                    timing: .clock(hour: 18, minute: 30),
                    repeatRule: .daily
                ),
                in: &sample
            )
            // One of Your Goals' suggestions, with its way to the Qur'an; its
            // name follows the app's language by itself.
            if let mulk = GoalSuggestions.suggestion(id: "al-mulk-before-sleeping") {
                var goal = GoalSuggestions.goal(from: mulk, now: now)
                goal.id = suggestedGoal ?? UUID()
                place(goal, in: &sample)
            }
        }
        // What the app saw today, marked the way the app marks.
        store.applyAppMarks(adding: [
            PracticeDayMark(practiceID: PracticeAutoMarks.Source.personalZikr.practiceID, dayKey: key(0)),
            PracticeDayMark(practiceID: PracticeAutoMarks.Source.tilawat.practiceID, dayKey: key(0)),
        ])
    }

    /// A name under More > Name, so My Day's main card is photographed with
    /// one: in the app's language, written only where no name is kept or the
    /// one kept is the sample's own.
    static func nameIfAsked(appState: AppState) async {
        guard ProcessInfo.processInfo.arguments.contains(argument) else { return }
        let urdu = Locale.preferredLanguages.first?.hasPrefix("ur") == true
        let samples = (english: "Ahmad", urdu: "احمد")
        let name = urdu ? samples.urdu : samples.english
        if let kept = appState.settings.profile.shownName,
           kept == name || (kept != samples.english && kept != samples.urdu) {
            return
        }
        await appState.updateSettings { $0.profile.name = name }
    }

    /// A sample task: added once, and afterwards only its name follows the
    /// app's language and the first is done again today.
    private static func place(_ task: DayTask, in sample: inout MyDayDocument) {
        if let index = sample.tasks.firstIndex(where: { $0.id == task.id }) {
            sample.tasks[index].title = task.title
            sample.tasks[index].completedDays.formUnion(task.completedDays)
        } else {
            sample.tasks.append(task)
        }
    }

    /// Today's first two prayers; yesterday and three days before it all in
    /// congregation; then days of every kind.
    private static func prayerMark(back: Int, index: Int) -> PrayerCompletion? {
        switch back {
        case 0:
            return index == 0 ? .jamaat : (index == 1 ? .prayed : nil)
        case 1, 4:
            return .jamaat
        case 2:
            return index % 2 == 0 ? .prayed : .jamaat
        case 3:
            return index == 0 ? .qaza : .prayed
        case 5:
            return index == 4 ? nil : .prayed
        case 6:
            return .prayed
        default:
            switch (back * 7 + index * 3) % 11 {
            case 0: return nil
            case 1: return .qaza
            case 2...6: return .prayed
            default: return .jamaat
            }
        }
    }
}
#endif
