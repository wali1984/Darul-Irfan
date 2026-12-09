import Foundation

// Check-ins and words of appreciation (owner, 2026-12-08: "notifications to be
// created for if anyone missed the prayer, zikr, congrats for completing
// streaks ... quoted with appreciation or motivations quoted from quran or
// hadith ... with interactive for users to stay engaged").
//
// Three kinds of notice, all planned on the phone from the person's own marks
// (the prayer tracker and Self-accountability), which never leave it:
//
// - A prayer check-in: a question ("Have you prayed Dhuhr?"), never a
//   reproach, asked while there is still time to pray and answered from the
//   notice itself. "Not marked" is not "not prayed", so nothing in it says
//   the prayer was missed.
// - A Zikr check-in in the evening, while the day has no Zikr marked.
// - A word of appreciation when a day's five prayers, its Zikr or every
//   practice on the list is marked: on the first such day, and when the run
//   of days reaches a mark. Not every day, so it stays a word worth reading.
//
// Each carries an ayah or a narration from a pool (`EncouragementQuotes`).
// This file is the rules alone, with no clock, store or notification centre
// in it, so each rule has a test. `EncouragementCenter` plans them for real.
// The other platforms follow `ENCOURAGEMENT_NOTICES_CONTRACT.md`.

// MARK: - The person's choices

/// Settings > Notifications > Encouragement. Each is on until switched off.
struct EncouragementPreferences: Codable, Sendable, Equatable {
    var prayerCheckIns = true
    var zikrCheckIn = true
    var appreciation = true
    /// The next morning, about a prayer or the Zikr that may have been
    /// missed the day before (owner, 2026-12-08). Each part comes only while
    /// its check-in is on.
    var makeUp = true

    init() {}

    private enum CodingKeys: String, CodingKey {
        case prayerCheckIns, zikrCheckIn, appreciation, makeUp
    }

    /// Read field by field, so a later build's extra choice never resets
    /// these.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        prayerCheckIns = try values.decodeIfPresent(Bool.self, forKey: .prayerCheckIns) ?? true
        zikrCheckIn = try values.decodeIfPresent(Bool.self, forKey: .zikrCheckIn) ?? true
        appreciation = try values.decodeIfPresent(Bool.self, forKey: .appreciation) ?? true
        makeUp = try values.decodeIfPresent(Bool.self, forKey: .makeUp) ?? true
    }
}

// MARK: - A notice

/// What is marked day by day, and so what a run of days is counted in.
enum EncouragementPractice: String, Sendable, Equatable, CaseIterable {
    /// All five prayers of a day marked prayed.
    case prayers
    /// A Zikr practice marked for the day.
    case zikr
    /// Every practice on the person's list marked for the day.
    case practices
}

/// What a notice is about.
enum EncouragementNoticeKind: Equatable, Sendable {
    /// "Have you prayed Dhuhr?"
    case prayerCheckIn(prayer: Prayer, dayKey: String)
    /// "Have you done your Zikr today?", with a mark for each of the two
    /// Zikr practices that is on the person's list.
    case zikrCheckIn(dayKey: String, online: Bool, personal: Bool)
    /// The first day of a run: the day's prayers, Zikr or practices are
    /// marked, and the day before's were not.
    case done(EncouragementPractice, dayKey: String)
    /// A run of days reached a mark.
    case run(EncouragementPractice, days: Int, dayKey: String)
    /// The next morning: the prayers of `dayKey` that were not prayed, those
    /// marked Qaza and those with no mark (`unmarked`, some of `prayers`),
    /// in the order of the day.
    case prayersToMakeUp(dayKey: String, prayers: [Prayer], unmarked: [Prayer])
    /// The next morning: `dayKey` had a Zikr practice on the list and none
    /// marked. Its buttons are the Zikr check-in's, for that day.
    case zikrToMakeUp(dayKey: String, online: Bool, personal: Bool)

    /// The notification's identifier: one notice of a kind for a day.
    var identifier: String {
        switch self {
        case .prayerCheckIn(let prayer, let dayKey):
            return "\(EncouragementRules.checkInPrefix)prayer|\(dayKey)|\(prayer.rawValue)"
        case .zikrCheckIn(let dayKey, _, _):
            return "\(EncouragementRules.checkInPrefix)zikr|\(dayKey)"
        case .prayersToMakeUp(let dayKey, _, _):
            return "\(EncouragementRules.checkInPrefix)\(EncouragementRules.prayersToMakeUp)|\(dayKey)"
        case .zikrToMakeUp(let dayKey, _, _):
            return "\(EncouragementRules.checkInPrefix)\(EncouragementRules.zikrToMakeUp)|\(dayKey)"
        case .done(let practice, let dayKey):
            return "\(EncouragementRules.appreciationPrefix)\(practice.rawValue)|\(dayKey)"
        case .run(let practice, let days, let dayKey):
            return "\(EncouragementRules.appreciationPrefix)\(practice.rawValue)-run|\(days)|\(dayKey)"
        }
    }

    /// The pool its ayah or narration is from.
    var pool: String {
        switch self {
        case .prayerCheckIn, .prayersToMakeUp: return EncouragementRules.Pool.salah
        case .zikrCheckIn, .zikrToMakeUp, .done(.zikr, _): return EncouragementRules.Pool.zikr
        case .done: return EncouragementRules.Pool.appreciation
        case .run: return EncouragementRules.Pool.steadfast
        }
    }

    /// How far on from the day's own item its turn in the pool starts, so
    /// two notices of one day do not carry the same words. A morning's
    /// reminder takes the turn of a notice that comes late in the evening.
    var turnOffset: Int {
        switch self {
        case .prayerCheckIn(let prayer, _): return Prayer.obligatory.firstIndex(of: prayer) ?? 0
        case .prayersToMakeUp: return 3
        case .zikrToMakeUp: return 2
        case .zikrCheckIn: return 0
        case .done(let practice, _), .run(let practice, _, _):
            switch practice {
            case .prayers: return 0
            case .zikr: return 1
            case .practices: return 2
            }
        }
    }

    /// Where it stands among words of appreciation that fall due together:
    /// the first of them is said, the others are not. A run before a day,
    /// and the wider practice before the narrower.
    var rank: Int {
        func place(_ practice: EncouragementPractice) -> Int {
            switch practice {
            case .practices: return 0
            case .prayers: return 1
            case .zikr: return 2
            }
        }
        switch self {
        case .run(let practice, _, _): return place(practice)
        case .done(let practice, _): return 3 + place(practice)
        case .prayerCheckIn, .zikrCheckIn, .prayersToMakeUp, .zikrToMakeUp: return 9
        }
    }
}

/// A notice with its time.
struct EncouragementNotice: Equatable, Sendable {
    var kind: EncouragementNoticeKind
    var fireDate: Date
    /// Which item of its pool it starts at (`ContentPoolDay.order`).
    var turn: Int
    /// A prayer check-in: when the prayer's time ends, which the notice
    /// names. Nil for Isha, asked about in the evening. A next-day reminder:
    /// the end of the day it comes on.
    var until: Date? = nil
    /// Comes without a sound: early in the morning or late at night.
    var quiet = false

    var identifier: String { kind.identifier }
}

// MARK: - The rules

enum EncouragementRules {
    /// Identifier prefix of every check-in.
    static let checkInPrefix = "nudge|"
    /// Identifier prefix of every word of appreciation.
    static let appreciationPrefix = "praise|"
    /// What follows `checkInPrefix` in a next-day reminder's identifier.
    static let prayersToMakeUp = "makeup-prayers"
    static let zikrToMakeUp = "makeup-zikr"

    enum Pool {
        static let salah = "notice-salah"
        static let zikr = "notice-zikr"
        static let appreciation = "notice-praise"
        static let steadfast = "notice-steadfast"
        static let all = [salah, zikr, appreciation, steadfast]
    }

    /// The two practices of Self-accountability that are Zikr.
    static let onlineZikr = "online-zikr"
    static let personalZikr = "personal-zikr"
    static let zikrPractices: Set<String> = [onlineZikr, personalZikr]

    /// A prayer is asked about this long before its time ends (the next
    /// prayer begins; for Fajr, the sun rises), or halfway through its time
    /// when that is nearer the end.
    static let beforeItsEnd: TimeInterval = 45 * 60
    /// Isha, whose time runs through the night, is asked about at this hour
    /// of the evening, or `beforeItsEnd` after it begins when that is later.
    static let ishaAskHour = 22

    /// A check-in before this hour of the morning, or after `quietAfter` at
    /// night, comes without a sound. The hours are the phone's own, which
    /// is where the person is, even when a city elsewhere is chosen.
    static let quietBeforeHour = 8
    static let quietAfter = (hour: 22, minute: 30)

    /// The Zikr check-in's hour; later when the Daily Zikr of that evening
    /// ends later (`afterDailyZikr` after its end), and never after
    /// `zikrLatest`.
    static let zikrAskHour = 21
    static let afterDailyZikr: TimeInterval = 30 * 60
    static let zikrLatest = (hour: 22, minute: 30)

    /// Prayer check-ins come while the record is kept: on the day of the
    /// last prayer marked and the two days after it. Then they rest until a
    /// prayer is marked again.
    static let prayerKeptDays = 3
    /// The Zikr check-in rests after a week without a Zikr mark.
    static let zikrKeptDays = 7

    /// A next-day reminder comes at this hour of the morning after, on the
    /// phone's clock: after the quiet hours, with the day ahead to make up
    /// what may have been missed in.
    static let makeUpHour = 9

    /// A word of appreciation is said this long after the mark that earned
    /// it, so a mark made by mistake and taken off again earns none.
    static let appreciationDelay: TimeInterval = 15
    /// How long the record of a word said is kept: long enough that it is
    /// never said twice for one day.
    static let saidKeptDays = 3
    /// A refresh no mark caused notes a word already earned without saying
    /// it. A mark this soon after still says it: that refresh may have read
    /// the mark just written before the mark's own refresh came.
    static let notedGrace: TimeInterval = 120

    /// The words due now, in their rank: those never said, and after a
    /// mark also those noted less than `notedGrace` before.
    static func fresh(
        _ earned: [EncouragementNoticeKind],
        said: [String: Double],
        noted: [String: Double],
        marked: Bool,
        now: Date
    ) -> [EncouragementNoticeKind] {
        earned.filter { kind in
            guard said[kind.identifier] != nil else { return true }
            guard marked, let at = noted[kind.identifier] else { return false }
            return now.timeIntervalSince1970 - at <= notedGrace
        }
    }

    /// A quote longer than this in the reading language is passed over: a
    /// notice shows a few lines.
    static let longestQuote = 170

    /// How far back a run of days is counted.
    static let longestRun = 400

    /// Runs of days that are marked: 3, 7, 14, 21, 30, 40, 50, 60, 75, 100,
    /// then every 50. A run longer than the days counted is beyond
    /// counting, and marks no day.
    static func isMilestone(_ days: Int) -> Bool {
        guard days <= longestRun else { return false }
        if [3, 7, 14, 21, 30, 40, 50, 60, 75, 100].contains(days) { return true }
        return days > 100 && days % 50 == 0
    }

    static func isCheckIn(_ identifier: String) -> Bool { identifier.hasPrefix(checkInPrefix) }
    static func isPrayerCheckIn(_ identifier: String) -> Bool { identifier.hasPrefix(checkInPrefix + "prayer|") }
    static func isZikrCheckIn(_ identifier: String) -> Bool { identifier.hasPrefix(checkInPrefix + "zikr|") }
    /// A next-day reminder about prayers, or about the Zikr. Both are
    /// check-ins too: they are planned, kept and taken away as those are.
    static func isPrayersToMakeUp(_ identifier: String) -> Bool {
        identifier.hasPrefix(checkInPrefix + prayersToMakeUp + "|")
    }
    static func isZikrToMakeUp(_ identifier: String) -> Bool { identifier.hasPrefix(checkInPrefix + zikrToMakeUp + "|") }
    static func isAppreciation(_ identifier: String) -> Bool { identifier.hasPrefix(appreciationPrefix) }

    /// Whether a word of appreciation's identifier is about `practice`: its
    /// day, or a run of it.
    static func isAppreciation(_ identifier: String, of practice: EncouragementPractice) -> Bool {
        identifier.hasPrefix(appreciationPrefix + practice.rawValue + "|")
            || identifier.hasPrefix(appreciationPrefix + practice.rawValue + "-run|")
    }

    /// A prayer counts as answered once it carries any mark: prayed, in
    /// congregation, or Qaza.
    static func isAnswered(_ completion: PrayerCompletion?) -> Bool {
        (completion ?? .unmarked) != .unmarked
    }

    /// All five prayers of a day are marked prayed, alone or in congregation.
    static func isComplete(_ marks: [Prayer: PrayerCompletion]?) -> Bool {
        guard let marks else { return false }
        return Prayer.obligatory.allSatisfy { marks[$0]?.countsAsPrayed == true }
    }

    /// How many days in a row, counting back from the first of `days`, are
    /// `marked`. `days` runs from the newest day to the oldest.
    static func run(over days: [String], marked: (String) -> Bool) -> Int {
        var count = 0
        for day in days {
            guard marked(day) else { break }
            count += 1
        }
        return count
    }

    /// Whether a time of day is one a check-in makes no sound at.
    static func isQuiet(_ date: Date, timeZone: TimeZone) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let hour = parts.hour ?? 12
        let minute = parts.minute ?? 0
        if hour < quietBeforeHour { return true }
        return hour > quietAfter.hour || (hour == quietAfter.hour && minute > quietAfter.minute)
    }
}

// MARK: - The check-ins

enum EncouragementPlan {
    /// When a prayer's time ends on `schedule`'s day: the next prayer's
    /// beginning, and sunrise for Fajr. Nil for Isha, whose time runs
    /// through the night.
    static func end(of prayer: Prayer, in schedule: PrayerDaySchedule) -> Date? {
        switch prayer {
        case .fajr: return schedule.time(for: .sunrise)
        case .dhuhr: return schedule.time(for: .asr)
        case .asr: return schedule.time(for: .maghrib)
        case .maghrib: return schedule.time(for: .isha)
        case .isha, .sunrise: return nil
        }
    }

    /// When a prayer of `schedule`'s day is asked about; nil when it is not
    /// asked about that day.
    ///
    /// While there is still time to pray it: three quarters of an hour
    /// before its time ends, or halfway through its time when that is
    /// nearer the end. Isha at the evening hour, or three quarters of an
    /// hour after it begins when that is later.
    static func checkInTime(for prayer: Prayer, in schedule: PrayerDaySchedule) -> Date? {
        guard prayer.isObligatory, let own = schedule.time(for: prayer) else { return nil }
        if prayer == .isha {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = schedule.location.timeZone
            guard let day = calendar.date(from: schedule.date),
                  let hour = calendar.date(bySettingHour: EncouragementRules.ishaAskHour, minute: 0, second: 0, of: day)
            else { return nil }
            return max(hour, own.addingTimeInterval(EncouragementRules.beforeItsEnd))
        }
        guard let end = end(of: prayer, in: schedule), end > own else { return nil }
        let lead = min(EncouragementRules.beforeItsEnd, end.timeIntervalSince(own) / 2)
        return end.addingTimeInterval(-lead)
    }

    /// The day a prayer's mark is kept under: the tracker's day, which is
    /// the day on the phone's own clock when the prayer's time begins. (The
    /// tracker keys its days by the phone's time zone, which is the place's
    /// for nearly everyone, and differs when a city elsewhere is chosen.)
    static func dayKey(of prayer: Prayer, in schedule: PrayerDaySchedule, keyZone: TimeZone) -> String? {
        guard let own = schedule.time(for: prayer) else { return nil }
        return DayKey.make(from: own, timeZone: keyZone)
    }

    /// The prayer check-ins still ahead on the days in `days` (the
    /// tracker's day keys, in `keyZone`, the phone's own time zone): one
    /// for each of the five prayers that carries no mark and is asked about
    /// after `now`.
    static func prayerCheckIns(
        schedules: [PrayerDaySchedule],
        marks: [String: [Prayer: PrayerCompletion]],
        days: Set<String>,
        now: Date,
        keyZone: TimeZone = .current
    ) -> [EncouragementNotice] {
        var planned: [EncouragementNotice] = []
        var seen: Set<String> = []
        for schedule in schedules {
            let timeZone = schedule.location.timeZone
            for prayer in Prayer.obligatory {
                guard let dayKey = dayKey(of: prayer, in: schedule, keyZone: keyZone), days.contains(dayKey),
                      !EncouragementRules.isAnswered(marks[dayKey]?[prayer]),
                      let time = checkInTime(for: prayer, in: schedule), time > now else { continue }
                let kind = EncouragementNoticeKind.prayerCheckIn(prayer: prayer, dayKey: dayKey)
                guard seen.insert(kind.identifier).inserted else { continue }
                planned.append(EncouragementNotice(
                    kind: kind,
                    fireDate: time,
                    turn: ContentPoolDay.number(for: time, timeZone: timeZone) + kind.turnOffset,
                    until: end(of: prayer, in: schedule),
                    quiet: EncouragementRules.isQuiet(time, timeZone: keyZone)
                ))
            }
        }
        return planned.sorted { $0.fireDate < $1.fireDate }
    }

    /// When the Zikr check-in of the day `day` falls in comes, in
    /// `timeZone`: the evening hour, or half an hour after that evening's
    /// Daily Zikr ends when that is later, and never after the latest time.
    static func zikrCheckInTime(on day: Date, dailyZikrEnds: [Date], timeZone: TimeZone) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let start = calendar.startOfDay(for: day)
        guard let hour = calendar.date(bySettingHour: EncouragementRules.zikrAskHour, minute: 0, second: 0, of: start),
              let latest = calendar.date(
                bySettingHour: EncouragementRules.zikrLatest.hour,
                minute: EncouragementRules.zikrLatest.minute, second: 0, of: start
              ) else { return nil }
        // The Daily Zikr of this evening: one that ends between the late
        // afternoon and midnight here.
        let evening = dailyZikrEnds.filter { end in
            calendar.isDate(end, inSameDayAs: start) && calendar.component(.hour, from: end) >= 17
        }
        let afterZikr = evening.max()?.addingTimeInterval(EncouragementRules.afterDailyZikr)
        return min(max(hour, afterZikr ?? hour), latest)
    }

    /// The Zikr check-ins still ahead on `days` (a time within each day):
    /// one for each day that has a Zikr practice on the list and none
    /// marked.
    static func zikrCheckIns(
        days: [Date],
        listed: Set<String>,
        practiceMarks: [String: Set<String>],
        dailyZikrEnds: [Date],
        timeZone: TimeZone,
        now: Date
    ) -> [EncouragementNotice] {
        let online = listed.contains(EncouragementRules.onlineZikr)
        let personal = listed.contains(EncouragementRules.personalZikr)
        guard online || personal else { return [] }
        var planned: [EncouragementNotice] = []
        for day in days {
            let dayKey = DayKey.make(from: day, timeZone: timeZone)
            let marked = practiceMarks[dayKey] ?? []
            guard marked.isDisjoint(with: EncouragementRules.zikrPractices),
                  let time = zikrCheckInTime(on: day, dailyZikrEnds: dailyZikrEnds, timeZone: timeZone),
                  time > now else { continue }
            let kind = EncouragementNoticeKind.zikrCheckIn(dayKey: dayKey, online: online, personal: personal)
            planned.append(EncouragementNotice(
                kind: kind,
                fireDate: time,
                turn: ContentPoolDay.number(for: time, timeZone: timeZone) + kind.turnOffset
            ))
        }
        return planned
    }

    /// Whether a record is being kept on the newest of `window` (day keys,
    /// the newest first): one of those days has a mark, or the check-ins
    /// were first switched on within them (`since`).
    static func recordKept(window: [String], since: String?, hasMark: (String) -> Bool) -> Bool {
        if let since, window.contains(since) { return true }
        return window.contains(where: hasMark)
    }

    // MARK: The next day

    /// When the reminder about `dayKey` comes: at `makeUpHour` the morning
    /// after, in `timeZone` (the phone's, which the tracker keys its days by).
    static func makeUpTime(after dayKey: String, timeZone: TimeZone) -> Date? {
        let parts = dayKey.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let day = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
        return calendar.date(bySettingHour: EncouragementRules.makeUpHour, minute: 0, second: 0, of: next)
    }

    /// The end of the day a next-day reminder comes on: after it,
    /// "yesterday" would name the wrong day, so Android does not show one
    /// whose alarm comes that late.
    static func makeUpEnd(of time: Date, timeZone: TimeZone) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: time))
    }

    /// The reminder about the prayers of `dayKey` that were not prayed:
    /// those marked Qaza, and those with no mark. Only about a day on which,
    /// or on the day before which, a prayer was marked: the record is being
    /// kept, so a prayer with no mark says something. Nil when all five
    /// were prayed, or when the morning after has passed.
    static func prayersToMakeUp(
        dayKey: String,
        marks: [Prayer: PrayerCompletion]?,
        dayBefore: [Prayer: PrayerCompletion]?,
        timeZone: TimeZone,
        now: Date
    ) -> EncouragementNotice? {
        let recorded = [marks, dayBefore].contains { day in
            Prayer.obligatory.contains { EncouragementRules.isAnswered(day?[$0]) }
        }
        let prayers = Prayer.obligatory.filter { marks?[$0]?.countsAsPrayed != true }
        guard recorded, !prayers.isEmpty,
              let time = makeUpTime(after: dayKey, timeZone: timeZone), time > now else { return nil }
        let unmarked = prayers.filter { !EncouragementRules.isAnswered(marks?[$0]) }
        let kind = EncouragementNoticeKind.prayersToMakeUp(dayKey: dayKey, prayers: prayers, unmarked: unmarked)
        return EncouragementNotice(
            kind: kind,
            fireDate: time,
            turn: ContentPoolDay.number(for: time, timeZone: timeZone) + kind.turnOffset,
            until: makeUpEnd(of: time, timeZone: timeZone),
            quiet: EncouragementRules.isQuiet(time, timeZone: timeZone)
        )
    }

    /// The reminder about the Zikr of `dayKey`: a Zikr practice is on the
    /// list, none was marked that day, and one was marked on a day of
    /// `week` (the days up to and including `dayKey`), so the Zikr is a
    /// practice being kept. Nil when the morning after has passed.
    static func zikrToMakeUp(
        dayKey: String,
        week: [String],
        listed: Set<String>,
        practiceMarks: [String: Set<String>],
        timeZone: TimeZone,
        now: Date
    ) -> EncouragementNotice? {
        let online = listed.contains(EncouragementRules.onlineZikr)
        let personal = listed.contains(EncouragementRules.personalZikr)
        guard online || personal, !zikrDone(marks: practiceMarks[dayKey]),
              week.contains(where: { zikrDone(marks: practiceMarks[$0]) }),
              let time = makeUpTime(after: dayKey, timeZone: timeZone), time > now else { return nil }
        let kind = EncouragementNoticeKind.zikrToMakeUp(dayKey: dayKey, online: online, personal: personal)
        return EncouragementNotice(
            kind: kind,
            fireDate: time,
            turn: ContentPoolDay.number(for: time, timeZone: timeZone) + kind.turnOffset,
            until: makeUpEnd(of: time, timeZone: timeZone),
            quiet: EncouragementRules.isQuiet(time, timeZone: timeZone)
        )
    }

    // MARK: Appreciation

    /// The word of appreciation a run of `days` ending on `dayKey` has
    /// earned: one on its first day, one when it reaches a mark, none on
    /// the days between.
    static func appreciation(for practice: EncouragementPractice, run days: Int, dayKey: String) -> EncouragementNoticeKind? {
        if days == 1 { return .done(practice, dayKey: dayKey) }
        if EncouragementRules.isMilestone(days) { return .run(practice, days: days, dayKey: dayKey) }
        return nil
    }

    /// The words of appreciation a day has earned, the highest in rank
    /// first. `runs` holds, for each practice, the days in a row it has
    /// been marked with this day the last of them (0 when this day is not
    /// marked).
    static func appreciation(dayKey: String, runs: [EncouragementPractice: Int]) -> [EncouragementNoticeKind] {
        EncouragementPractice.allCases
            .compactMap { practice in appreciation(for: practice, run: runs[practice] ?? 0, dayKey: dayKey) }
            .sorted { $0.rank < $1.rank }
    }

    /// Whether every practice of `listed` is marked in `marks`: a list of
    /// two or more, since one practice alone is not "every practice".
    static func practicesDone(listed: Set<String>, marks: Set<String>?) -> Bool {
        guard listed.count >= 2, let marks else { return false }
        return listed.isSubset(of: marks)
    }

    /// Whether a Zikr practice is marked in `marks`.
    static func zikrDone(marks: Set<String>?) -> Bool {
        guard let marks else { return false }
        return !marks.isDisjoint(with: EncouragementRules.zikrPractices)
    }
}
